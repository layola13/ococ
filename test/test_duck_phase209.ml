(* Phase 209: cross-schema atomic transactions +
   BEGIN/COMMIT/ROLLBACK entry points.

   Before this phase a savepoint snapshotted the main
   db only (phase 166 documented scope): qualified
   writes to ATTACHed schemas (phase 165) were not
   rolled back, [save_schema] flushed an attached
   file mid-transaction, and there was no explicit
   BEGIN/COMMIT/ROLLBACK API at all (phase 166's
   unverified list).  sqlite 3.45.1 semantics probed
   on the test side and pinned here:

   - writes and DDL in main and every attached schema
     roll back together under ROLLBACK TO / ROLLBACK,
     nested savepoints included, repeatably;
   - ATTACH inside a transaction survives rollback
     (the schema stays mounted) but its writes roll
     back to the attach-time state;
   - DETACH inside a transaction succeeds only when
     that schema was not written in the transaction
     (sqlite: "database <name> is locked" otherwise)
     and is not undone by rollback;
   - BEGIN inside a transaction (explicit or
     savepoint-opened) refuses with sqlite's "cannot
     start a transaction within a transaction";
     COMMIT / ROLLBACK with no transaction refuse
     with sqlite's messages; COMMIT / ROLLBACK with
     savepoints open end the whole transaction;
   - the journal-overflow state (16MiB cap, phase
     166 unverified) rolls back with the rest: after
     rollback the pending journal is the pre-
     transaction one and a later save replays none
     of the rolled-back writes.

   Persist interaction keeps the phase-166 explicit-
   save mapping, now for attached files too:
   [save_schema] for an attached schema refuses
   while a savepoint transaction is active, COMMIT
   ends the transaction in memory and does not
   persist; durability is the explicit [save] /
   [save_schema] / [detach_db] after commit.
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

let msg_is needle = function
  | Error e -> e.D.message = needle
  | Ok _ -> false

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

let ids rows =
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    rows

let main_ids db table = ids (die (D.select_all db table))

let qual_ids db qualified =
  ids (die_c (D.select_all_qualified_classified db qualified))

let seed_file path table rows =
  let db = D.open_db () in
  die (D.create_table db table [ "id"; "body" ]);
  List.iter
    (fun n ->
      die
        (D.insert db table
           [ D.Int (Int64.of_int n);
             D.Text ("seed" ^ string_of_int n) ]))
    rows;
  die (D.save db path)

let file_ids path table =
  let db = die (D.load path) in
  main_ids db table

let () =
  let dir = temp_dir "duck_phase209" in
  let main_path = Filename.concat dir "main.duck" in
  let aux_path = Filename.concat dir "aux.duck" in
  let aux2_path = Filename.concat dir "aux2.duck" in
  seed_file aux_path "notes" [ 1 ];
  seed_file aux2_path "items" [ 10 ];
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "body" ]);
  die (D.insert db "t" [ D.Int 1L; D.Text "main-seed" ]);
  die (D.save db main_path);
  die_c (D.attach_db_classified db ~name:"aux" ~path:aux_path ());
  die_c
    (D.attach_db_classified db ~name:"aux2" ~path:aux2_path ());

  (* ---- cross-schema savepoint rollback ---- *)
  die (D.savepoint db "s");
  die (D.insert db "t" [ D.Int 2L; D.Text "main-tx" ]);
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 2L; D.Text "aux-tx" ]);
  die_c
    (D.insert_qualified_classified db "aux2.items"
       [ D.Int 11L; D.Text "aux2-tx" ]);
  die_c
    (D.create_table_qualified_classified db "aux.extra"
       [ "id"; "body" ]);
  ignore
    (die_c
       (D.delete_where_qualified_classified db "aux2.items"
       (fun row -> row = [ D.Int 10L; D.Text "seed10" ])));
  check "tx writes visible in all schemas before rollback"
    (main_ids db "t" = [ 1; 2 ] && qual_ids db "aux.notes" = [ 1; 2 ]
    && qual_ids db "aux2.items" = [ 11 ]);
  die (D.rollback_to db "s");
  check "rollback_to undoes main write" (main_ids db "t" = [ 1 ]);
  check "rollback_to undoes attached write"
    (qual_ids db "aux.notes" = [ 1 ]);
  check "rollback_to undoes second attached write+delete"
    (qual_ids db "aux2.items" = [ 10 ]);
  check "rollback_to undoes attached DDL"
    (match
       D.select_all_qualified_classified db "aux.extra"
     with
     | Error _ -> true
     | Ok _ -> false);
  (* repeatable: write again, roll back again *)
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 3L; D.Text "aux-tx2" ]);
  die (D.rollback_to db "s");
  check "cross-schema rollback is repeatable"
    (qual_ids db "aux.notes" = [ 1 ]);
  die (D.release db "s");
  check "release outermost ends transaction"
    (not (D.in_transaction db));

  (* ---- nested savepoints across schemas ---- *)
  die (D.savepoint db "outer");
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 2L; D.Text "outer" ]);
  die (D.savepoint db "inner");
  die (D.insert db "t" [ D.Int 2L; D.Text "inner-main" ]);
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 3L; D.Text "inner-aux" ]);
  die (D.rollback_to db "inner");
  check "inner rollback keeps outer attached write"
    (qual_ids db "aux.notes" = [ 1; 2 ] && main_ids db "t" = [ 1 ]);
  die (D.release db "inner");
  die (D.rollback_to db "outer");
  check "outer rollback undoes outer attached write"
    (qual_ids db "aux.notes" = [ 1 ]);
  die (D.release db "outer");

  (* ---- save_schema refused mid-transaction ---- *)
  die (D.savepoint db "s");
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 2L; D.Text "uncommitted" ]);
  check "save_schema attached refused during savepoint"
    (msg_has "cannot persist while a savepoint transaction"
       (D.save_schema_classified db ~name:"aux"));
  check "attached file untouched by refused save_schema"
    (file_ids aux_path "notes" = [ 1 ]);
  die (D.release db "s");
  die_c (D.save_schema_classified db ~name:"aux");
  check "save_schema after release persists attached write"
    (file_ids aux_path "notes" = [ 1; 2 ]);
  (* undo that seed change for later sections *)
  ignore
    (die_c
       (D.delete_where_qualified_classified db "aux.notes"
       (fun row -> row = [ D.Int 2L; D.Text "uncommitted" ])));
  die_c (D.save_schema_classified db ~name:"aux");

  (* ---- detach inside transaction ---- *)
  die (D.begin_transaction db ());
  die (D.insert db "t" [ D.Int 5L; D.Text "main-only" ]);
  die_c (D.detach_db_classified db ~name:"aux2");
  check "detach untouched schema inside txn succeeds"
    (List.map
       (fun a -> a.D.att_name)
       (D.attached_databases db)
     = [ "aux" ]);
  die (D.rollback_transaction db);
  check "rollback does not reattach detached schema"
    (List.map
       (fun a -> a.D.att_name)
       (D.attached_databases db)
     = [ "aux" ]
    && main_ids db "t" = [ 1 ]);
  die_c
    (D.attach_db_classified db ~name:"aux2" ~path:aux2_path ());
  die (D.begin_transaction db ());
  die_c
    (D.insert_qualified_classified db "aux2.items"
       [ D.Int 11L; D.Text "written" ]);
  check "detach written schema inside txn is locked"
    (msg_is "database aux2 is locked"
       (D.detach_db_classified db ~name:"aux2"));
  check "locked detach keeps schema attached"
    (qual_ids db "aux2.items" = [ 10; 11 ]);
  die (D.rollback_transaction db);
  check "rollback undoes written schema rows"
    (qual_ids db "aux2.items" = [ 10 ]);
  die_c (D.detach_db_classified db ~name:"aux2");
  check "detach after rollback succeeds and file is clean"
    (file_ids aux2_path "items" = [ 10 ]);

  (* ---- attach inside transaction ---- *)
  let aux3_path = Filename.concat dir "aux3.duck" in
  die (D.begin_transaction db ());
  die_c
    (D.attach_db_classified db ~name:"aux3" ~path:aux3_path ());
  die_c
    (D.create_table_qualified_classified db "aux3.w"
       [ "id"; "body" ]);
  die_c
    (D.insert_qualified_classified db "aux3.w"
       [ D.Int 7L; D.Text "tx" ]);
  die (D.rollback_transaction db);
  check "attach inside txn survives rollback"
    (List.mem "aux3"
       (List.map
          (fun a -> a.D.att_name)
          (D.attached_databases db)));
  check "writes to txn-attached schema roll back to attach state"
    (match D.select_all_qualified_classified db "aux3.w" with
     | Error _ -> true
     | Ok _ -> false);
  die_c
    (D.create_table_qualified_classified db "aux3.w"
       [ "id"; "body" ]);
  die_c
    (D.insert_qualified_classified db "aux3.w"
       [ D.Int 7L; D.Text "committed" ]);
  die_c (D.save_schema_classified db ~name:"aux3");
  check "txn-attached schema usable after rollback"
    (file_ids aux3_path "w" = [ 7 ]);
  die_c (D.detach_db_classified db ~name:"aux3");
  (* attach of an existing file inside a savepoint *)
  die (D.savepoint db "s");
  die_c
    (D.attach_db_classified db ~name:"aux2" ~path:aux2_path ());
  die_c
    (D.insert_qualified_classified db "aux2.items"
       [ D.Int 11L; D.Text "tx" ]);
  die (D.rollback_to db "s");
  check "existing file attached in savepoint rolls back writes"
    (qual_ids db "aux2.items" = [ 10 ]);
  die (D.release db "s");
  die_c (D.detach_db_classified db ~name:"aux2");

  (* ---- BEGIN / COMMIT / ROLLBACK entry points ---- *)
  check "commit with no transaction refuses (sqlite message)"
    (msg_is "cannot commit - no transaction is active"
       (D.commit_transaction_classified db));
  check "rollback with no transaction refuses (sqlite message)"
    (msg_is "cannot rollback - no transaction is active"
       (D.rollback_transaction_classified db));
  die (D.begin_transaction db ~mode:D.Immediate ());
  check "begin opens transaction, no user savepoints listed"
    (D.in_transaction db && D.savepoint_names db = []);
  check "nested begin refuses (sqlite message)"
    (msg_is "cannot start a transaction within a transaction"
       (D.begin_transaction_classified db ()));
  die (D.insert db "t" [ D.Int 2L; D.Text "begin-tx" ]);
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 2L; D.Text "begin-aux" ]);
  die (D.savepoint db "inner");
  die (D.insert db "t" [ D.Int 3L; D.Text "inner" ]);
  die (D.commit_transaction db);
  check "commit with savepoint open commits whole txn"
    (not (D.in_transaction db) && main_ids db "t" = [ 1; 2; 3 ]
    && qual_ids db "aux.notes" = [ 1; 2 ]);
  check "commit does not persist (explicit save model)"
    (file_ids main_path "t" = [ 1 ]
    && file_ids aux_path "notes" = [ 1 ]);
  die (D.save db main_path);
  die_c (D.save_schema_classified db ~name:"aux");
  check "explicit saves after commit persist both schemas"
    (file_ids main_path "t" = [ 1; 2; 3 ]
    && file_ids aux_path "notes" = [ 1; 2 ]);
  die (D.savepoint db "only");
  check "begin inside savepoint-opened txn refuses"
    (msg_is "cannot start a transaction within a transaction"
       (D.begin_transaction_classified db ()));
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 9L; D.Text "sp-tx" ]);
  die (D.rollback_transaction db);
  check "rollback ends savepoint-opened txn cross-schema"
    (not (D.in_transaction db)
    && qual_ids db "aux.notes" = [ 1; 2 ]);
  die (D.begin_transaction db ~mode:D.Exclusive ());
  die (D.insert db "t" [ D.Int 4L; D.Text "exclusive" ]);
  die (D.rollback_transaction db);
  check "exclusive mode accepted and rolls back"
    (main_ids db "t" = [ 1; 2; 3 ]);
  die (D.begin_transaction db ~mode:D.Deferred ());
  die (D.commit_transaction db);
  check "deferred mode accepted, empty commit ok"
    (not (D.in_transaction db));
  check "string wrappers report sqlite messages"
    (match D.commit_transaction db with
     | Error e -> e = "cannot commit - no transaction is active"
     | Ok () -> false);

  (* ---- journal overflow rolls back (phase 166 gap) ---- *)
  let big = String.make (1024 * 1024) 'x' in
  let _, bytes_before = D.journal_stats db in
  die (D.begin_transaction db ());
  for i = 1 to 18 do
    die
      (D.insert db "t"
         [ D.Int (Int64.of_int (100 + i)); D.Text big ])
  done;
  let _, bytes_overflow = D.journal_stats db in
  check "journal bytes cross the 16MiB cap"
    (bytes_overflow > 16 * 1024 * 1024);
  die
    (D.insert db "t" [ D.Int 200L; D.Text big ]);
  let _, bytes_after = D.journal_stats db in
  check "overflow journal stops accumulating (cap tripped)"
    (bytes_after = bytes_overflow);
  die_c
    (D.insert_qualified_classified db "aux.notes"
       [ D.Int 50L; D.Text "overflow-tx" ]);
  die (D.rollback_transaction db);
  let _, bytes_rolled = D.journal_stats db in
  check "overflow rollback restores pending journal accounting"
    (bytes_rolled = bytes_before);
  check "overflow rollback undoes big main writes"
    (main_ids db "t" = [ 1; 2; 3 ]);
  check "overflow rollback undoes attached write"
    (qual_ids db "aux.notes" = [ 1; 2 ]);
  die (D.save db main_path);
  die_c (D.save_schema_classified db ~name:"aux");
  check "save after overflow rollback replays nothing rolled back"
    (file_ids main_path "t" = [ 1; 2; 3 ]
    && file_ids aux_path "notes" = [ 1; 2 ]);
  (* and the db still transacts normally afterwards *)
  die (D.begin_transaction db ());
  die (D.insert db "t" [ D.Int 4L; D.Text "after" ]);
  die (D.commit_transaction db);
  die (D.save db main_path);
  check "normal txn works after overflow rollback"
    (file_ids main_path "t" = [ 1; 2; 3; 4 ]);

  (* ---- with_lock reentrancy ---- *)
  D.with_lock db (fun () ->
      die (D.begin_transaction db ());
      die_c
        (D.insert_qualified_classified db "aux.notes"
           [ D.Int 60L; D.Text "locked" ]);
      die (D.rollback_transaction db));
  check "begin/rollback reentrant under with_lock"
    (qual_ids db "aux.notes" = [ 1; 2 ]
    && not (D.in_transaction db));

  Printf.printf "phase209: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
