(* par791: codemode snapshot resume on restart (q92,
   following q91 restart sweep recovery).

   Original (read-only text, ~/workspace/opencode, clone
   2.5.1 vs aligned 2.6.6): with full_codemode every execute
   call is a job whose run ID is the job ID; a planned
   handoff suspends the run and writes its snapshot under
   <cache>/codemode/<runID>.snapshot (snapshot-file.ts:
   MAGIC + version + header JSON + state bytes). On boot,
   restart.ts recoverCodeModeJob resumes a running codemode
   row when the session and its execute call (running part
   with state.data.runID, or completed part with
   metadata.jobID) are found and the execute tool can wait
   on the saved run again (full_codemode on, snapshot
   readable for this build/session/run): the job keeps its
   ID and notification row, the call is marked backgrounded,
   and the settled result arrives as the normal background
   notice (codemode/job.ts resume + deliver). Only when
   resume is refused (terminal row, session/call gone, flag
   off, no usable snapshot) does failJob discard the saved
   run and replay the cancelled "Interrupted by server
   restart." notice -- the q91 path. A foreground execute
   call with no job row resumes through recoverCodeModeCalls
   instead (not this section).

   The gap: ococ writes snapshots on handoff and has
   Codemode_exec.resume_job, but nothing calls it: the q91
   sweep reports every running codemode row cancelled even
   when a usable snapshot sits beside it, and resume_job's
   settle path never delivers the background notice or
   deletes the durable row. Failures are collected so the
   red count shows. *)
open Ocaml_opencode_lib

module CE = Codemode_exec

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

type latch = { mutex : Mutex.t; cond : Condition.t; mutable open_ : bool }

let latch () =
  { mutex = Mutex.create (); cond = Condition.create (); open_ = false }

let open_latch latch =
  Mutex.lock latch.mutex;
  latch.open_ <- true;
  Condition.broadcast latch.cond;
  Mutex.unlock latch.mutex

let wait_latch latch =
  Mutex.lock latch.mutex;
  while not latch.open_ do
    Condition.wait latch.cond latch.mutex
  done;
  Mutex.unlock latch.mutex

let wait_until ?(timeout_s = 15.) label predicate =
  let deadline = Unix.gettimeofday () +. timeout_s in
  while not (predicate ()) do
    if Unix.gettimeofday () > deadline then failwith ("timeout: " ^ label);
    Thread.delay 0.005
  done

let entry path =
  {
    CE.path;
    description = path;
    signature = "";
    freeform = false;
    parameters = [];
    namespace_description = [];
    input_schema = None;
    output_schema = None;
    pinned = false;
  }

let () =
  let root = Filename.temp_file "par791" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.putenv "XDG_CACHE_HOME" (Filename.concat root "cache");
  Unix.mkdir (Filename.concat root "cache") 0o755;
  Unix.mkdir
    (Filename.concat (Filename.concat root "cache") "opencode")
    0o755;
  Unix.putenv "HOME" root;
  let db_path = Filename.concat root "test.db" in
  let db =
    match Sqlite_store.open_store db_path with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  Job_recovery.attach (Some db);
  let seed ~notification_id ~id ~session_id ~status ~created =
    let sql =
      "INSERT INTO job (notification_id, id, session_id, \
       child_session_id, kind, title, status, output, error, \
       recovery, time_created, time_updated) VALUES ("
      ^ String.concat ", "
          [ Sqlite_store.sql_text notification_id;
            Sqlite_store.sql_text id;
            Sqlite_store.sql_text session_id;
            Sqlite_store.sql_text_opt None;
            Sqlite_store.sql_text "codemode";
            Sqlite_store.sql_text_opt (Some "Code Mode script");
            Sqlite_store.sql_text status;
            Sqlite_store.sql_text_opt None;
            Sqlite_store.sql_text_opt None;
            Sqlite_store.sql_text
              (Json.to_string
                 (Job_recovery.codemode_recovery_json ~session_id
                    ~job_id:id));
            Sqlite_store.sql_int64 (Int64.of_int created);
            Sqlite_store.sql_int64 (Int64.of_int created) ]
      ^ ");"
    in
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let row_exists id =
    match
      Sqlite_store.query db [ "id" ]
        ("FROM job WHERE id = " ^ Sqlite_store.sql_text id)
    with
    | Ok (_ :: _) -> true
    | _ -> false
  in
  (* A suspended full-mode run, saved the way a handoff leaves
     it: snapshot file beside a running durable row. The
     script blocks in tools.read, suspends, and on resume
     returns 20 + 22. *)
  let gate = latch () in
  let gate_b = latch () in
  let attempts = ref 0 in
  let handler : CE.handler =
    {
      call_tool =
        (fun _path input ->
          incr attempts;
          let value =
            match input with
            | Message.Object fields -> (
                match List.assoc_opt "value" fields with
                | Some (Message.Int n) -> n
                | _ -> 0)
            | _ -> 0
          in
          if !attempts = 1 then wait_latch gate;
          if value = 99 then wait_latch gate_b;
          Ok (Message.Object [ ("value", Message.Int value) ]));
      agents = None;
    }
  in
  let entries = [ entry "read" ] in
  let full_mode = { Codemode.plain_mode with full = true } in
  let code =
    "let a = tools.read { value = 20 } in let b = tools.read \
     { value = 22 } in return (a.value + b.value)"
  in
  let program =
    CE.make_program ~entries ~handler ~mode:full_mode
      ~session_id:"ses_791" ~run_id:"cm_par791" code
  in
  let result = ref None in
  let _thread =
    Thread.create (fun () -> result := Some (CE.run_program program)) ()
  in
  wait_until "read called" (fun () -> !attempts = 1);
  let state =
    match CE.suspend_program program with
    | Ok (CE.Suspended state) -> state
    | _ -> failwith "expected suspended"
  in
  wait_until "suspended run ends" (fun () -> !result <> None);
  (match CE.write_snapshot state with
   | Ok () -> ()
   | Error message -> failwith message);
  open_latch gate;
  seed ~notification_id:(CE.notice_id "cm_par791") ~id:"cm_par791"
    ~session_id:"ses_791" ~status:"running" ~created:1000;
  (* A running row with no snapshot: the q91 failJob path. *)
  seed ~notification_id:"msg_nosnap791" ~id:"cm_nosnap791"
    ~session_id:"ses_791" ~status:"running" ~created:1001;
  (* Settled-result notices from resumed jobs. *)
  let notices = ref [] in
  CE.set_notice_handler
    (fun ~session_id ~job_id ~status ~output ~error ->
      notices := (session_id, job_id, status, output, error) :: !notices);
  let host = CE.spawn ~entries ~handler () in
  (* The boot sweep: resume what can resume, report the rest. *)
  let delivered = ref [] in
  Job_recovery.sweep_generic ~db:(Some db)
    {
      Job_recovery.deliver_generic =
        (fun record ~state ~body ->
          delivered :=
            (record.Job_recovery.g_id, state, body) :: !delivered;
          `Delivered);
      subagent_valid = (fun _ -> false);
      live_running =
        (fun record ->
          CE.job_status record.Job_recovery.g_id = Some "running");
      rehydrate_subagent = (fun _ -> ());
      resume_codemode =
        (fun record ->
          match
            CE.resume_job host
              ~session_id:record.Job_recovery.g_session_id
              ~notification_id:
                (Some record.Job_recovery.g_notification_id)
              ~job_id:record.Job_recovery.g_id
          with
          | Some _ -> true
          | None -> false);
    };
  check "resumable row not reported cancelled"
    (List.find_opt (fun (id, _, _) -> id = "cm_par791") !delivered
    = None);
  check "snapshot-less row reported cancelled"
    (List.find_opt (fun (id, _, _) -> id = "cm_nosnap791") !delivered
    = Some ("cm_nosnap791", "cancelled", "Interrupted by server restart."));
  check "snapshot-less row deleted" (not (row_exists "cm_nosnap791"));
  (* The resumed script runs to completion under its old ID,
     delivers the normal background notice, and its durable
     row is deleted once admitted. *)
  wait_until "resumed job settles"
    (fun () -> CE.job_status "cm_par791" = Some "completed");
  wait_until "notice delivered" (fun () -> !notices <> []);
  (match !notices with
   | [ (session_id, job_id, status, output, error) ] ->
       check "notice session/job/status"
         (session_id = "ses_791" && job_id = "cm_par791"
         && status = "completed" && error = None);
       check "notice output carries result"
         (match output with
          | Some text ->
              let needle = "42" in
              let rec find i =
                i + String.length needle <= String.length text
                && (String.sub text i (String.length needle) = needle
                   || find (i + 1))
              in
              find 0
          | None -> false)
   | _ -> check "exactly one notice" false);
  wait_until "resumed row deleted" (fun () ->
      not (row_exists "cm_par791"));
  check "resumed row deleted after notice"
    (not (row_exists "cm_par791"));
  check "snapshot consumed"
    (not (Sys.file_exists (CE.snapshot_file "cm_par791")));
  (* Another session's snapshot is left for its own caller:
     neither resumed under the wrong session nor discarded. *)
  let program_b =
    CE.make_program ~entries ~handler ~mode:full_mode
      ~session_id:"ses_other791" ~run_id:"cm_par791b"
      "let a = tools.read { value = 99 } in return a.value"
  in
  let result_b = ref None in
  let _thread_b =
    Thread.create
      (fun () -> result_b := Some (CE.run_program program_b))
      ()
  in
  wait_until "second read called" (fun () -> !attempts >= 4);
  let state_b =
    match CE.suspend_program program_b with
    | Ok (CE.Suspended state) -> state
    | _ -> failwith "expected suspended (b)"
  in
  wait_until "second suspended run ends" (fun () -> !result_b <> None);
  (match CE.write_snapshot state_b with
   | Ok () -> ()
   | Error message -> failwith message);
  open_latch gate_b;
  check "foreign snapshot not resumed"
    (CE.resume_job host ~session_id:"ses_791" ~notification_id:None
      ~job_id:"cm_par791b"
    = None);
  CE.discard_snapshot ~session_id:"ses_791" ~job_id:"cm_par791b";
  check "foreign snapshot not discarded"
    (Sys.file_exists (CE.snapshot_file "cm_par791b"));
  CE.discard_snapshot ~session_id:"ses_other791" ~job_id:"cm_par791b";
  check "own snapshot discarded"
    (not (Sys.file_exists (CE.snapshot_file "cm_par791b")));
  CE.shutdown host;
  Sqlite_store.close db;
  if !failures <> [] then begin
    Printf.eprintf "test_par791: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par791 ok (%d checks)\n" !total
