(* Standalone test for instruction_blob/job duck wiring
   (phase 13).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/instruction_store.ml lib/job_store.ml \
       test/test_duck_blob_job.ml -o .tmp-build/test_duck_blob_job
   Run: .tmp-build/test_duck_blob_job

   Covers: explicit sqlite blob put/replace/NULL/missing and job
   insert/duplicate-error/upsert-keeps-created/list order/
   update/delete (via stub); duck equivalents, over-bound blob
   drop, shared file coexistence with kv, persistence across
   processes, --db sqlite forcing. *)

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let tmpdir =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("duck_blob_job_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let job_row nid sid created =
  { Duck_db.jb_notification_id = nid; jb_id = "job_" ^ nid;
    jb_session_id = sid; jb_child_session_id = None;
    jb_kind = "background"; jb_title = None; jb_status = "running";
    jb_output = None; jb_error = None; jb_recovery = "none";
    jb_created = created; jb_updated = created }

let exercise label db =
  (* instruction_blob *)
  check (label ^ " blob missing")
    (Instruction_store.blob_get db "h1" = None);
  Instruction_store.blob_put db "h1" (Some "{\"a\":1}");
  check (label ^ " blob put/get")
    (Instruction_store.blob_get db "h1" = Some "{\"a\":1}");
  Instruction_store.blob_put db "h1" (Some "{\"a\":2}");
  check (label ^ " blob replace")
    (Instruction_store.blob_get db "h1" = Some "{\"a\":2}");
  Instruction_store.blob_put db "h1" None;
  check (label ^ " blob replace NULL")
    (Instruction_store.blob_get db "h1" = None);
  Instruction_store.blob_put db "h1" (Some "{\"a\":3}");
  check (label ^ " blob replace after NULL")
    (Instruction_store.blob_get db "h1" = Some "{\"a\":3}");
  (* job *)
  check (label ^ " job insert")
    (Job_store.insert db (job_row "n2" "s1" 2000L) = Ok ());
  check (label ^ " job insert dup errors")
    (match Job_store.insert db (job_row "n2" "s1" 2000L) with
     | Error _ -> true
     | Ok () -> false);
  ignore (Job_store.insert db (job_row "n1" "s1" 1000L));
  ignore (Job_store.insert db (job_row "n3" "s2" 500L));
  check (label ^ " job get fields")
    (match Job_store.get db "n1" with
     | Some r ->
         r.jb_id = "job_n1" && r.jb_session_id = "s1"
         && r.jb_child_session_id = None && r.jb_title = None
         && r.jb_status = "running" && r.jb_output = None
         && r.jb_error = None && r.jb_recovery = "none"
         && r.jb_created = 1000L
     | None -> false);
  check (label ^ " job list session order")
    (List.map
       (fun r -> r.Duck_db.jb_notification_id)
       (Job_store.list_by_session db "s1")
    = [ "n1"; "n2" ]);
  (* upsert: every column but PK/time_created *)
  let up =
    { (job_row "n1" "s1" 9999L) with
      Duck_db.jb_title = Some "t"; jb_status = "done";
      jb_output = Some "out"; jb_updated = 3000L }
  in
  check (label ^ " job upsert") (Job_store.upsert db up = Ok ());
  check (label ^ " job upsert keeps created")
    (match Job_store.get db "n1" with
     | Some r ->
         r.jb_created = 1000L && r.jb_updated = 3000L
         && r.jb_title = Some "t" && r.jb_status = "done"
         && r.jb_output = Some "out"
     | None -> false);
  check (label ^ " job upsert inserts new")
    (Job_store.upsert db (job_row "n4" "s1" 4000L) = Ok ()
    && Job_store.get db "n4" <> None);
  (* update status/output/error *)
  check (label ^ " job update")
    (Job_store.update db "n2" ~status:"failed" ~output:None
       ~error:(Some "boom")
    = Ok true);
  check (label ^ " job update fields")
    (match Job_store.get db "n2" with
     | Some r ->
         r.jb_status = "failed" && r.jb_error = Some "boom"
         && r.jb_output = None && r.jb_updated > 2000L
         && r.jb_created = 2000L
     | None -> false);
  check (label ^ " job update missing")
    (Job_store.update db "nope" ~status:"done" ~output:None
       ~error:None
    = Ok false);
  check (label ^ " job delete")
    (Job_store.delete db "n4" = Ok true
    && Job_store.get db "n4" = None);
  check (label ^ " job delete missing")
    (Job_store.delete db "n4" = Ok false)

let verify_mode db_path =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  let blob = Instruction_store.blob_get db "h1" in
  let job = Job_store.get db "n1" in
  let jobs = Job_store.list_by_session db "s1" in
  let kv = Kv.get db "shared" in
  match (blob, job, jobs, kv) with
  | ( Some "{\"a\":3}",
      Some { Duck_db.jb_status = "done"; jb_created = 1000L; _ },
      [ { Duck_db.jb_notification_id = "n1"; _ };
        { Duck_db.jb_notification_id = "n2"; _ } ],
      Some _ ) ->
      print_endline "verify-ok";
      0
  | _ ->
      print_endline "verify-mismatch";
      3

let () =
  match Array.to_list Sys.argv with
  | [ _; "verify"; db_path ] -> exit (verify_mode db_path)
  | _ ->
      let db_path = Filename.concat tmpdir "opencode.db" in
      let db = Sqlite_store.make db_path in
      Kv.set_backend (Some Kv.Sqlite);
      exercise "sqlite" db;
      check "sqlite no duck file"
        (not (Sys.file_exists (db_path ^ ".duck")));
      (* duck on a fresh store path *)
      let duck_path = Filename.concat tmpdir "duck.db" in
      let ddb = Sqlite_store.make duck_path in
      Kv.set_backend (Some Kv.Duck);
      ignore (Kv.set ddb "shared" (Json.String "v"));
      exercise "duck" ddb;
      check "duck shared kv coexists" (Kv.get ddb "shared" <> None);
      (* over-bound blob value (cell bound 16 MiB (phase 35)) dropped, old
         value kept *)
      Instruction_store.blob_put ddb "h1"
        (Some (String.make (Duck_db.max_cell_bytes + 1) 'x'));
      check "duck blob over-bound dropped"
        (Instruction_store.blob_get ddb "h1" = Some "{\"a\":3}");
      check "duck job over-bound upsert errors"
        (match
           Job_store.upsert ddb
             { (job_row "n1" "s1" 1000L) with
               Duck_db.jb_output =
                 Some (String.make (Duck_db.max_cell_bytes + 1) 'y') }
         with
         | Error _ -> true
         | Ok () -> false);
      (* cross-process persistence *)
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote duck_path)
      in
      check "duck cross-process reopen" (Sys.command cmd = 0);
      (* --db sqlite forces sqlite even after duck *)
      Kv.set_backend (Some Kv.Sqlite);
      let sdb = Sqlite_store.make duck_path in
      check "sqlite forced sees no duck rows"
        (Instruction_store.blob_get sdb "h1" = None
        && Job_store.get sdb "n1" = None
        && Job_store.list_by_session sdb "s1" = []);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
