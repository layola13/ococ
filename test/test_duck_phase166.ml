(* Phase 166: Duck_db SAVEPOINT / RELEASE / ROLLBACK TO
   API -- sqlite transaction semantics over the in-memory
   db.  Before this phase there was no transaction API at
   all: writes mutated memory and journaled, [save]
   persisted whenever called.  [savepoint db name] opens
   a (possibly nested) savepoint -- the outermost one
   opens the transaction -- [rollback_to db name]
   restores the main db to that savepoint (keeping it and
   everything outside it, discarding inner savepoints),
   and [release db name] merges that savepoint and all
   inner ones into the outer scope, ending the
   transaction when the outermost is released.  Names
   are case-insensitive and the nearest same-named
   savepoint wins, exactly as sqlite; unknown names
   refuse with sqlite's "no such savepoint: <name>".
   Persist interaction (this library's explicit-save
   model, pinned here): while any savepoint is active
   the main file writers (save / compact / vacuum /
   checkpoint / backup) refuse, so a rollback can never
   have to un-write disk and the pending journal a later
   save appends never replays rolled-back writes;
   releasing the outermost savepoint ends the
   transaction in memory and does NOT persist --
   durability stays the explicit [save] it always was.
   Scope was the main db only until phase 209 made
   savepoints cross-schema atomic: attached writes
   roll back with main writes and [save_schema]
   refuses mid-transaction (pinned below).
   Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die = function Ok x -> x | Error e -> failwith e

let die_c = function
  | Ok x -> x
  | Error e -> failwith e.D.message

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let msg_has needle = function
  | Error e ->
      let s = e.D.message in
      let rec find i =
        i + String.length needle <= String.length s
        && (String.sub s i (String.length needle) = needle
           || find (i + 1))
      in
      find 0
  | Ok _ -> false

let kind_of = function
  | Error e -> Some e.D.kind
  | Ok _ -> None

let ids db table =
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    (die (D.select_all db table))

let () =
  let dir = temp_dir "duck_phase166" in
  let path = Filename.concat dir "main.duck" in
  let aux_path = Filename.concat dir "aux.duck" in
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "body" ]);
  die (D.insert db "t" [ D.Int 1L; D.Text "one" ]);
  die (D.save db path);
  check "not in transaction initially"
    (not (D.in_transaction db));
  check "no savepoints initially" (D.savepoint_names db = []);
  check "rollback_to unknown refused (sqlite shape)"
    (msg_has "no such savepoint: nope"
       (D.rollback_to_classified db "nope")
    && kind_of (D.rollback_to_classified db "nope")
       = Some D.Other_error);
  check "release unknown refused (sqlite shape)"
    (msg_has "no such savepoint: nope"
       (D.release_classified db "nope"));
  check "string twins carry the same message"
    (D.rollback_to db "nope"
     = Error "no such savepoint: nope"
    && D.release db "nope" = Error "no such savepoint: nope");
  check "empty savepoint name refused"
    (match D.savepoint_classified db "" with
     | Error _ -> true
     | Ok () -> false);
  check "empty rollback/release name refused"
    (match
       ( D.rollback_to_classified db "",
         D.release_classified db "" )
     with
     | Error _, Error _ -> true
     | _ -> false);
  check "refused names open no transaction"
    (not (D.in_transaction db));
  (* ---- basic savepoint / rollback / release ---- *)
  die_c (D.savepoint_classified db "s");
  check "outermost savepoint opens transaction"
    (D.in_transaction db && D.savepoint_names db = [ "s" ]);
  die (D.insert db "t" [ D.Int 2L; D.Text "two" ]);
  check "write visible inside savepoint" (ids db "t" = [ 1; 2 ]);
  die_c (D.rollback_to_classified db "s");
  check "rollback_to restores rows" (ids db "t" = [ 1 ]);
  check "rollback_to keeps the savepoint and transaction"
    (D.in_transaction db && D.savepoint_names db = [ "s" ]);
  die (D.insert db "t" [ D.Int 3L; D.Text "three" ]);
  die (D.rollback_to db "s");
  check "rollback_to is repeatable" (ids db "t" = [ 1 ]);
  die (D.release db "s");
  check "releasing outermost ends transaction"
    (not (D.in_transaction db) && D.savepoint_names db = []);
  die (D.save db path);
  let db2 = die (D.load path) in
  check "rolled-back writes never reach disk (journal clean)"
    (ids db2 "t" = [ 1 ]);
  (* ---- nesting, inner release merges, outer rollback ---- *)
  die (D.savepoint db "a");
  die (D.insert db "t" [ D.Int 2L; D.Text "two" ]);
  die (D.savepoint db "b");
  check "savepoint_names outermost first"
    (D.savepoint_names db = [ "a"; "b" ]);
  die (D.insert db "t" [ D.Int 3L; D.Text "three" ]);
  die (D.rollback_to db "b");
  check "inner rollback keeps outer writes" (ids db "t" = [ 1; 2 ]);
  die (D.release db "b");
  die (D.insert db "t" [ D.Int 4L; D.Text "four" ]);
  die (D.rollback_to db "a");
  check "outer rollback undoes released inner work too"
    (ids db "t" = [ 1 ]);
  die (D.release db "a");
  die (D.savepoint db "a");
  die (D.insert db "t" [ D.Int 2L; D.Text "two" ]);
  die (D.savepoint db "b");
  die (D.insert db "t" [ D.Int 3L; D.Text "three" ]);
  die (D.release db "a");
  check "releasing outer releases inner and ends transaction"
    (not (D.in_transaction db) && ids db "t" = [ 1; 2; 3 ]);
  check "inner savepoint gone after outer release"
    (msg_has "no such savepoint: b"
       (D.rollback_to_classified db "b"));
  die (D.savepoint db "a");
  die (D.savepoint db "b");
  die (D.rollback_to db "a");
  check "rollback_to outer discards inner savepoints"
    (D.savepoint_names db = [ "a" ]
    && msg_has "no such savepoint: b"
         (D.release_classified db "b"));
  die (D.release db "a");
  die (D.save db path);
  (* ---- same-name shadowing + case-insensitivity ---- *)
  die (D.savepoint db "s");
  die (D.insert db "t" [ D.Int 4L; D.Text "four" ]);
  die (D.savepoint db "s");
  die (D.insert db "t" [ D.Int 5L; D.Text "five" ]);
  die (D.rollback_to db "s");
  check "rollback hits nearest same-named savepoint"
    (ids db "t" = [ 1; 2; 3; 4 ]);
  die (D.release db "s");
  die (D.rollback_to db "s");
  check "older same-named savepoint visible again"
    (ids db "t" = [ 1; 2; 3 ]);
  die (D.release db "s");
  die (D.savepoint db "Foo");
  die (D.insert db "t" [ D.Int 9L; D.Text "nine" ]);
  die (D.rollback_to db "FOO");
  check "savepoint names case-insensitive (sqlite)"
    (ids db "t" = [ 1; 2; 3 ]);
  die (D.release db "fOo");
  check "case-insensitive release ends transaction"
    (not (D.in_transaction db));
  (* ---- DDL, delete, kv, index, user_version rollback ---- *)
  die (D.savepoint db "ddl");
  die (D.create_table db "u" [ "k" ]);
  die (D.insert db "u" [ D.Text "v" ]);
  die (D.rollback_to db "ddl");
  check "table created in savepoint rolled back"
    (match D.select_all db "u" with
     | Error _ -> true
     | Ok _ -> false);
  let removed =
    die (D.delete_where db "t" (fun _ -> true))
  in
  check "delete-all inside savepoint" (removed = 3 && ids db "t" = []);
  die (D.rollback_to db "ddl");
  check "delete rolled back" (ids db "t" = [ 1; 2; 3 ]);
  die (D.release db "ddl");
  die (D.kv_init db);
  die (D.kv_set db ~now_ms:1L "k" "v1");
  die (D.savepoint db "kv");
  die (D.kv_set db ~now_ms:2L "k" "v2");
  die (D.kv_set db ~now_ms:2L "k2" "new");
  die (D.rollback_to db "kv");
  check "kv update rolled back"
    (D.kv_get db "k" = Some "v1");
  check "kv insert rolled back" (D.kv_get db "k2" = None);
  die (D.release db "kv");
  die (D.create_index db "t" "id");
  die (D.save db path);
  let db3 = die (D.load path) in
  die (D.savepoint db3 "ix");
  die (D.insert db3 "t" [ D.Int 7L; D.Text "seven" ]);
  check "indexed lookup sees in-transaction insert"
    (List.length (die (D.lookup_by db3 "t" "id" (D.Int 7L))) = 1);
  die (D.rollback_to db3 "ix");
  check "indexed lookup no longer sees rolled-back insert"
    (die (D.lookup_by db3 "t" "id" (D.Int 7L)) = []);
  check "indexed lookup still sees snapshot rows after rollback"
    (List.length (die (D.lookup_by db3 "t" "id" (D.Int 2L))) = 1);
  check "lazy table rows intact after rollback"
    (ids db3 "t" = [ 1; 2; 3 ]);
  die (D.release db3 "ix");
  die (D.savepoint db3 "lz");
  let lz_removed =
    die
      (D.delete_where db3 "t" (function
        | [ D.Int 2L; _ ] -> true
        | _ -> false))
  in
  check "lazy-table delete inside savepoint"
    (lz_removed = 1 && ids db3 "t" = [ 1; 3 ]);
  die (D.rollback_to db3 "lz");
  check "lazy-table delete rolled back (overlay restored)"
    (ids db3 "t" = [ 1; 2; 3 ]
    && List.length (die (D.lookup_by db3 "t" "id" (D.Int 2L)))
       = 1);
  die (D.release db3 "lz");
  let before_indexes = D.declared_indexes db3 in
  die (D.savepoint db3 "ix2");
  die (D.create_index db3 "t" "body");
  die (D.rollback_to db3 "ix2");
  check "index created in savepoint rolled back"
    (D.declared_indexes db3 = before_indexes);
  die (D.release db3 "ix2");
  die_c (D.pragma db3 "user_version" (Some "7") |> Result.map ignore);
  die (D.save db3 path);
  die (D.savepoint db3 "uv");
  die_c (D.pragma db3 "user_version" (Some "9") |> Result.map ignore);
  die (D.rollback_to db3 "uv");
  check "user_version rolled back"
    (die_c (D.pragma db3 "user_version" None)
     = [ D.Pragma_int 7 ]);
  die (D.release db3 "uv");
  die (D.save db3 path);
  let db4 = die (D.load path) in
  check "user_version on disk still 7 after save"
    (die_c (D.pragma db4 "user_version" None)
     = [ D.Pragma_int 7 ]);
  (* ---- persist interaction: writers refuse, release
     does not persist ---- *)
  die (D.savepoint db4 "p");
  die (D.insert db4 "t" [ D.Int 8L; D.Text "eight" ]);
  check "save refused during savepoint"
    (msg_has "savepoint" (D.save_classified db4 path)
    && kind_of (D.save_classified db4 path) = Some D.Other_error);
  check "compact refused during savepoint"
    (match D.compact db4 path with
     | Error _ -> true
     | Ok () -> false);
  check "vacuum refused during savepoint"
    (match D.vacuum_db db4 path with
     | Error _ -> true
     | Ok _ -> false);
  check "checkpoint refused during savepoint"
    (match D.checkpoint_db db4 path D.Full with
     | Error _ -> true
     | Ok _ -> false);
  check "backup refused during savepoint"
    (match
       D.backup_db db4 (Filename.concat dir "bak.duck")
     with
     | Error _ -> true
     | Ok _ -> false);
  let db5 = die (D.load path) in
  check "file untouched while savepoint active"
    (ids db5 "t" = [ 1; 2; 3 ]);
  die (D.savepoint db4 "inner");
  die (D.release db4 "inner");
  check "save still refused after inner release"
    (match D.save db4 path with
     | Error _ -> true
     | Ok () -> false);
  die (D.release db4 "p");
  let db6 = die (D.load path) in
  check "outermost release does not persist (explicit save)"
    (ids db6 "t" = [ 1; 2; 3 ]);
  die (D.save db4 path);
  let db7 = die (D.load path) in
  check "explicit save after release persists"
    (ids db7 "t" = [ 1; 2; 3; 8 ]);
  (* journal pending state restored exactly *)
  let stats_before = D.journal_stats db7 in
  die (D.savepoint db7 "j");
  die (D.insert db7 "t" [ D.Int 10L; D.Text "ten" ]);
  die (D.insert db7 "t" [ D.Int 11L; D.Text "eleven" ]);
  die (D.rollback_to db7 "j");
  check "pending journal restored by rollback"
    (D.journal_stats db7 = stats_before);
  die (D.release db7 "j");
  die (D.save db7 path);
  let db8 = die (D.load path) in
  check "save after journal rollback replays nothing extra"
    (ids db8 "t" = [ 1; 2; 3; 8 ]);
  (* ---- change feed: rollback forces consumer rebuild ---- *)
  let fdb = D.open_db () in
  die (D.create_table fdb "session_v2" [ "id" ]);
  die (D.insert fdb "session_v2" [ D.Text "a" ]);
  let seq0 = D.change_seq fdb in
  die (D.savepoint fdb "f");
  die (D.insert fdb "session_v2" [ D.Text "b" ]);
  check "feed advanced inside savepoint"
    (D.change_seq fdb > seq0);
  die (D.rollback_to fdb "f");
  check "feed watermark behind rollback must rebuild"
    (D.changes_since fdb seq0 = Error ());
  check "feed seq stays monotonic across rollback"
    (D.change_seq fdb > seq0
    && D.changes_since fdb (D.change_seq fdb) = Ok []);
  die (D.release fdb "f");
  let seq1 = D.change_seq fdb in
  die (D.savepoint fdb "f2");
  die (D.rollback_to fdb "f2");
  check "rollback with no feed change keeps watermark valid"
    (D.change_seq fdb = seq1
    && D.changes_since fdb seq1 = Ok []);
  die (D.release fdb "f2");
  (* ---- attach scope: cross-schema since phase 209 ---- *)
  let aux = D.open_db () in
  die (D.create_table aux "notes" [ "id"; "body" ]);
  die (D.insert aux "notes" [ D.Int 1L; D.Text "seed" ]);
  die (D.save aux aux_path);
  die_c (D.attach_db_classified db8 ~name:"aux" ~path:aux_path ());
  die (D.savepoint db8 "m");
  die (D.insert db8 "t" [ D.Int 20L; D.Text "main-tx" ]);
  die_c
    (D.insert_qualified_classified db8 "aux.notes"
       [ D.Int 2L; D.Text "aux-tx" ]);
  check "save_schema refuses attached during savepoint (209)"
    (match D.save_schema_classified db8 ~name:"aux" with
     | Error _ -> true
     | Ok () -> false);
  die (D.rollback_to db8 "m");
  check "main write rolled back" (ids db8 "t" = [ 1; 2; 3; 8 ]);
  check "attached write rolled back too (phase 209)"
    (List.length
       (die_c (D.select_all_qualified_classified db8 "aux.notes"))
     = 1);
  die (D.release db8 "m");
  die_c (D.detach_db_classified db8 ~name:"aux");
  let aux2 = die (D.load aux_path) in
  check "rolled-back attached row never persisted"
    (List.length (die (D.select_all aux2 "notes")) = 1);
  (* ---- lock reentrancy ---- *)
  D.with_lock db8 (fun () ->
      die (D.savepoint db8 "lk");
      die (D.insert db8 "t" [ D.Int 30L; D.Text "locked" ]);
      die (D.rollback_to db8 "lk");
      die (D.release db8 "lk"));
  check "savepoint trio reentrant under with_lock"
    (ids db8 "t" = [ 1; 2; 3; 8 ]
    && not (D.in_transaction db8));
  Printf.printf "phase166: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
