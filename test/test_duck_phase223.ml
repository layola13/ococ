(* Phase 223: memory -- descriptor threshold and packed
   import residency.  The ococ domain semantics moved
   verbatim from Duck_db to Duck_domain so the standalone
   duck binary no longer links them (frame descriptors
   17367 -> under the 16383 hash-halving threshold);
   live overlay rows are packed in a chunked Bytes arena
   instead of cell lists, fresh tables start lazy over
   zero segments so inserts pack from the first row, and
   insert journal ops reference the packed slice instead
   of retaining cell lists until save.  These fixtures
   pin the semantics that must not move: domain round
   trips through the new module name, kv/event_sequence
   staying in Duck_db, packed overlay order/content
   across save/load/checkpoint/savepoint, keyed
   update/delete of packed rows, a row larger than one
   arena chunk, and the session_message change feed.
   Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db
module Dom = Duck_domain

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let must = function
  | Ok () -> ()
  | Error e -> failwith e.D.message

let diec = function Ok x -> x | Error e -> failwith e.D.message

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck223-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let body = String.make 190 'x'
let key i = Printf.sprintf "k%08d" i
let row i = [ D.Text (key i); D.Text body; D.Int (Int64.of_int i) ]

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  (* ---- domain semantics through Duck_domain ---- *)
  let db = D.open_db () in
  check "machine init" (Dom.machine_init db = Ok ());
  check "machine insert" (Dom.machine_insert_ignore db ~now_ms:1000L "m1" = Ok ());
  check "domain machine round trip"
    (Dom.machine_all db = [ ("m1", None) ]);
  check "session_v2 init" (Dom.session_v2_init db = Ok ());
  check "domain session_v2 empty"
    (Dom.session_v2_all db = []);
  check "project init" (Dom.project_init db = Ok ());
  check "domain project empty" (Dom.project_all db = []);
  (* kv and event_sequence stay in Duck_db (daemon ops) *)
  check "kv init" (D.kv_init db = Ok ());
  must (D.kv_set_classified db ~now_ms:1000L "k" "v");
  check "kv stays in Duck_db"
    (diec (D.kv_get_classified db "k") = Some "v");
  check "event_sequence init" (D.event_sequence_init db = Ok ());
  check "event_sequence stays in Duck_db"
    (diec (D.event_sequence_get_classified db "agg") = None);
  (* ---- fresh table: packed overlay from row one ---- *)
  let path = Filename.concat dir "t.db" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  check "fresh table counts materialized"
    (D.table_materialized db "t");
  for i = 0 to 4999 do
    must (D.insert_classified db "t" (row i))
  done;
  check "packed overlay count" (D.table_row_count db "t" = 5000);
  check "packed overlay order and content"
    (diec (D.select_all_classified db "t")
     = List.init 5000 row);
  check "packed overlay fold equals select"
    (List.rev
       (diec
          (D.fold_rows_classified db "t" [] (fun acc r -> r :: acc)))
     = List.init 5000 row);
  (* mixed cells and a row larger than one arena chunk *)
  must (D.create_table_classified db "mix" [ "a"; "b"; "c" ]);
  let big = String.make (300 * 1024) 'y' in
  must
    (D.insert_classified db "mix"
       [ D.Null; D.Int (-42L); D.Text "" ]);
  must
    (D.insert_classified db "mix"
       [ D.Text big; D.Null; D.Int Int64.max_int ]);
  must
    (D.insert_classified db "mix"
       [ D.Text "tail"; D.Int 7L; D.Null ]);
  check "mixed and over-chunk packed rows"
    (diec (D.select_all_classified db "mix")
     = [ [ D.Null; D.Int (-42L); D.Text "" ];
         [ D.Text big; D.Null; D.Int Int64.max_int ];
         [ D.Text "tail"; D.Int 7L; D.Null ] ]);
  (* save (journal packed slices) and reload *)
  must (D.save_classified db path);
  let db2 = diec (D.load_classified path) in
  check "packed journal reload count"
    (D.table_row_count db2 "t" = 5000);
  check "packed journal reload content"
    (diec (D.select_all_classified db2 "t")
     = List.init 5000 row);
  check "over-chunk row survives reload"
    (match diec (D.select_all_classified db2 "mix") with
     | [ _; [ D.Text s; _; _ ]; _ ] -> s = big
     | _ -> false);
  (* insert more on the loaded (lazy) table, checkpoint
     evict, insert again, save, reload *)
  for i = 5000 to 7999 do
    must (D.insert_classified db2 "t" (row i))
  done;
  must (D.save_classified db2 path);
  check "checkpoint evict runs"
    (diec
       (D.checkpoint_evict_classified db2 path
          ~threshold_bytes:0));
  check "evicted table is lazy"
    (not (D.table_materialized db2 "t"));
  for i = 8000 to 8999 do
    must (D.insert_classified db2 "t" (row i))
  done;
  check "overlay after evict reads in order"
    (diec (D.select_all_classified db2 "t")
     = List.init 9000 row);
  must (D.save_classified db2 path);
  let db3 = diec (D.load_classified path) in
  check "reload after evict plus overlay"
    (diec (D.select_all_classified db3 "t")
     = List.init 9000 row);
  (* keyed delete/update against packed overlay rows *)
  let db4 = D.open_db () in
  must (D.create_table_classified db4 "u" [ "id"; "v" ]);
  for i = 0 to 99 do
    must
      (D.insert_classified db4 "u"
         [ D.Text (key i); D.Int (Int64.of_int i) ])
  done;
  check "index over packed overlay"
    (D.create_index db4 "u" "id" = Ok ());
  check "delete packed overlay row"
    (diec
       (D.delete_by_key_classified db4 "u" "id"
          (D.Text (key 50)))
     = 1
    && D.table_row_count db4 "u" = 99);
  check "packed overlay after delete"
    (diec (D.lookup_by_classified db4 "u" "id" (D.Text (key 50)))
     = []
    && diec (D.lookup_by_classified db4 "u" "id" (D.Text (key 51)))
       = [ [ D.Text (key 51); D.Int 51L ] ]);
  (* savepoint rollback over packed rows *)
  must (D.savepoint_classified db4 "sp");
  must
    (D.insert_classified db4 "u" [ D.Text "extra"; D.Int 1L ]);
  must (D.rollback_to_classified db4 "sp");
  must (D.release_classified db4 "sp");
  check "savepoint rollback drops packed row"
    (D.table_row_count db4 "u" = 99
    && diec (D.lookup_by_classified db4 "u" "id" (D.Text "extra"))
       = []);
  (* change feed still sees session_message inserts *)
  let db5 = D.open_db () in
  check "session_message init" (Dom.session_message_init db5 = Ok ());
  check "session_v2 init for fk" (Dom.session_v2_init db5 = Ok ());
  check "project init for fk" (Dom.project_init db5 = Ok ());
  (match
     Dom.project_ensure db5 ~id:"proj1" ~worktree:"/work"
       ~now_ms:1L
   with
   | Ok () -> ()
   | Error e -> Printf.printf "project_ensure %s\n%!" e);
  (match
     Dom.session_v2_upsert db5
       (List.mapi
          (fun i _ ->
            match i with
            | 0 -> D.Text "ses1"
            | 1 -> D.Text "proj1"
            | _ -> D.Null)
          D.session_v2_columns)
   with
   | Ok () -> ()
   | Error e -> Printf.printf "session_v2_upsert %s\n%!" e);
  let seq0 = D.change_seq db5 in
  (match
     Dom.session_message_append db5 ~id:"msg1"
       ~session_id:"ses1" ~type_:"user" ~created:1000L
       ~data:"{}"
   with
   | Ok 0 -> check "session_message append" true
   | Ok n ->
       Printf.printf "append seq %d\n%!" n;
       check "session_message append" false
   | Error e ->
       Printf.printf "append error %s\n%!" e;
       check "session_message append" false);
  check "change feed records session_message insert"
    (D.change_seq db5 > seq0
    && (match D.changes_since db5 seq0 with
        | Ok (_ :: _) -> true
        | _ -> false));
  check "session_message reads back"
    (match Dom.session_message_get db5 "msg1" with
     | Some r -> r.D.sm_session_id = "ses1"
     | None -> false);
  Printf.printf "phase223: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
