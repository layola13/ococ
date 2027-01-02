(* par790: serve job restart sweep recovery for
   subagent/codemode/image (q91, following q89 job.list
   durable read + q90 creation-side rows).

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6 -- derived from clone text, not a
   dual-serve capture): session/execution/restart.ts sweeps
   pendingBackground rows on boot. Image rows go through
   recoverToolJob: a running row reports cancelled ("Image
   request for <path> was cancelled because the server
   restarted."), terminal rows replay stored output/error
   with restartMessage defaults; the notice is admitted
   resume:false under the notification id and the row is
   deleted only once admitted (Session.NotFound acknowledges,
   SyntheticConflict retains). Codemode rows go through
   recoverCodeModeJob: a job already running in this process
   is left alone; a row this boot cannot resume (terminal,
   session/call gone, no snapshot) is reported through
   CodeModeJob.notice (running -> state cancelled, body
   "Interrupted by server restart.") and deleted on admit.
   Subagent rows go through recoverSubagent: child missing /
   parent mismatch / parent missing deletes the row silently;
   a terminal row replays its report to the parent
   (subagent-completion.ts deliver defaults) and deletes on
   admit; a running row is resumed or rehydrated as held --
   never reported cancelled.

   The gap: ococ sweeps only video/shell rows at boot
   (sweep_video_recovery / sweep_shell_recovery), so the
   three kinds q90 started persisting sit in the job table
   forever: terminal notices never replay, running image /
   codemode rows keep listing as running, and invalid
   subagent rows are never cleaned. Failures are collected
   so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par790" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let db_path = Filename.concat root "test.db" in
  let db =
    match Sqlite_store.open_store db_path with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  Job_recovery.attach (Some db);
  (* Seed one durable row per case, oldest first. *)
  let seed ~notification_id ~id ~session_id ?child_session_id ~kind ~title
      ~status ?output ?error ~recovery ~created () =
    let sql =
      "INSERT INTO job (notification_id, id, session_id, \
       child_session_id, kind, title, status, output, error, \
       recovery, time_created, time_updated) VALUES ("
      ^ String.concat ", "
          [ Sqlite_store.sql_text notification_id;
            Sqlite_store.sql_text id;
            Sqlite_store.sql_text session_id;
            Sqlite_store.sql_text_opt child_session_id;
            Sqlite_store.sql_text kind;
            Sqlite_store.sql_text_opt (Some title);
            Sqlite_store.sql_text status;
            Sqlite_store.sql_text_opt output;
            Sqlite_store.sql_text_opt error;
            Sqlite_store.sql_text (Json.to_string recovery);
            Sqlite_store.sql_int64 (Int64.of_int created);
            Sqlite_store.sql_int64 (Int64.of_int created) ]
      ^ ");"
    in
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let image_recovery path =
    Job_recovery.image_recovery_json ~session_id:"ses_790" ~path
      ~model:"img-model"
  in
  seed ~notification_id:"msg_img_run" ~id:"image_run" ~session_id:"ses_790"
    ~kind:"image" ~title:"/tmp/run790" ~status:"running"
    ~recovery:(image_recovery "/tmp/run790") ~created:1000 ();
  seed ~notification_id:"msg_img_done" ~id:"image_done"
    ~session_id:"ses_790" ~kind:"image" ~title:"/tmp/done790"
    ~status:"completed" ~output:"saved done790"
    ~recovery:(image_recovery "/tmp/done790") ~created:1001 ();
  seed ~notification_id:"msg_img_err" ~id:"image_err" ~session_id:"ses_790"
    ~kind:"image" ~title:"/tmp/err790" ~status:"error"
    ~recovery:(image_recovery "/tmp/err790") ~created:1002 ();
  seed ~notification_id:"msg_img_conflict" ~id:"image_conflict"
    ~session_id:"ses_790" ~kind:"image" ~title:"/tmp/conf790"
    ~status:"completed" ~output:"saved conf790"
    ~recovery:(image_recovery "/tmp/conf790") ~created:1003 ();
  seed ~notification_id:"msg_img_gone" ~id:"image_gone"
    ~session_id:"ses_gone790" ~kind:"image" ~title:"/tmp/gone790"
    ~status:"completed" ~output:"saved gone790"
    ~recovery:
      (Job_recovery.image_recovery_json ~session_id:"ses_gone790"
         ~path:"/tmp/gone790" ~model:"img-model")
    ~created:1004 ();
  let codemode_recovery id =
    Job_recovery.codemode_recovery_json ~session_id:"ses_790" ~job_id:id
  in
  seed ~notification_id:"msg_code_run" ~id:"code_run" ~session_id:"ses_790"
    ~kind:"codemode" ~title:"Code Mode script" ~status:"running"
    ~recovery:(codemode_recovery "code_run") ~created:1005 ();
  seed ~notification_id:"msg_code_done" ~id:"code_done"
    ~session_id:"ses_790" ~kind:"codemode" ~title:"Code Mode script"
    ~status:"completed" ~output:"script result"
    ~recovery:(codemode_recovery "code_done") ~created:1006 ();
  seed ~notification_id:"msg_code_live" ~id:"code_live"
    ~session_id:"ses_790" ~kind:"codemode" ~title:"Code Mode script"
    ~status:"running" ~recovery:(codemode_recovery "code_live")
    ~created:1007 ();
  let subagent_recovery child =
    Job_recovery.subagent_recovery_json ~parent_session_id:"ses_790"
      ~child_session_id:child ~agent:"explore" ~description:"scan 790"
  in
  seed ~notification_id:"msg_sub_done" ~id:"ses_child_done"
    ~session_id:"ses_790" ~child_session_id:"ses_child_done"
    ~kind:"subagent" ~title:"scan 790" ~status:"completed"
    ~output:"child report" ~recovery:(subagent_recovery "ses_child_done")
    ~created:1008 ();
  seed ~notification_id:"msg_sub_cancel" ~id:"ses_child_cancel"
    ~session_id:"ses_790" ~child_session_id:"ses_child_cancel"
    ~kind:"subagent" ~title:"scan 790" ~status:"cancelled"
    ~recovery:(subagent_recovery "ses_child_cancel") ~created:1009 ();
  seed ~notification_id:"msg_sub_run" ~id:"ses_child_run"
    ~session_id:"ses_790" ~child_session_id:"ses_child_run"
    ~kind:"subagent" ~title:"scan 790" ~status:"running"
    ~recovery:(subagent_recovery "ses_child_run") ~created:1010 ();
  seed ~notification_id:"msg_sub_bad" ~id:"ses_child_bad"
    ~session_id:"ses_790" ~child_session_id:"ses_child_bad"
    ~kind:"subagent" ~title:"scan 790" ~status:"running"
    ~recovery:(subagent_recovery "ses_child_bad") ~created:1011 ();
  seed ~notification_id:"msg_sub_baddone" ~id:"ses_child_baddone"
    ~session_id:"ses_790" ~child_session_id:"ses_child_baddone"
    ~kind:"subagent" ~title:"scan 790" ~status:"completed"
    ~output:"orphan report" ~recovery:(subagent_recovery "ses_child_baddone")
    ~created:1012 ();
  seed ~notification_id:"msg_bad_recovery" ~id:"image_bad"
    ~session_id:"ses_790" ~kind:"image" ~title:"/tmp/bad790"
    ~status:"running"
    ~recovery:(Json.Object [ ("kind", Json.String "image") ])
    ~created:1013 ();
  let row_exists id =
    match
      Sqlite_store.query db [ "id" ]
        ("FROM job WHERE id = " ^ Sqlite_store.sql_text id)
    with
    | Ok (_ :: _) -> true
    | _ -> false
  in
  (* Sweep with recording ops: conflict for image_conflict,
     session-gone for ses_gone790, code_live already running
     in this process, subagent children valid except *_bad*. *)
  let delivered = ref [] in
  let rehydrated = ref [] in
  Job_recovery.sweep_generic ~db:(Some db)
    {
      Job_recovery.deliver_generic =
        (fun record ~state ~body ->
          delivered :=
            (record.Job_recovery.g_id, record.Job_recovery.g_kind, state, body)
            :: !delivered;
          if record.Job_recovery.g_id = "image_conflict" then `Conflict
          else if record.Job_recovery.g_session_id = "ses_gone790" then
            `Session_gone
          else `Delivered);
      subagent_valid =
        (fun record ->
          match record.Job_recovery.g_child_session_id with
          | Some child ->
              child <> "ses_child_bad" && child <> "ses_child_baddone"
          | None -> false);
      live_running =
        (fun record -> record.Job_recovery.g_id = "code_live");
      rehydrate_subagent =
        (fun record ->
          rehydrated := record.Job_recovery.g_id :: !rehydrated);
      (* No snapshot resume in this section's sweep: every
         running codemode row takes the failJob path. *)
      resume_codemode = (fun _ -> false);
    };
  let delivered = List.rev !delivered in
  let find id = List.find_opt (fun (job_id, _, _, _) -> job_id = id) delivered in
  let expect id kind state body =
    check
      ("sweep delivers " ^ id)
      (find id = Some (id, kind, state, body))
  in
  expect "image_run" "image" "cancelled"
    "Image request for /tmp/run790 was cancelled because the server \
     restarted.";
  check "image running row deleted" (not (row_exists "image_run"));
  expect "image_done" "image" "completed" "saved done790";
  check "image completed row deleted" (not (row_exists "image_done"));
  expect "image_err" "image" "error"
    "Image request failed for /tmp/err790.";
  check "image error row deleted" (not (row_exists "image_err"));
  check "image conflict row retained" (row_exists "image_conflict");
  check "image session-gone row deleted" (not (row_exists "image_gone"));
  expect "code_run" "codemode" "cancelled" "Interrupted by server restart.";
  check "codemode running row deleted" (not (row_exists "code_run"));
  expect "code_done" "codemode" "completed" "script result";
  check "codemode completed row deleted" (not (row_exists "code_done"));
  check "codemode live row untouched"
    (row_exists "code_live" && find "code_live" = None);
  expect "ses_child_done" "subagent" "completed" "child report";
  check "subagent completed row deleted"
    (not (row_exists "ses_child_done"));
  expect "ses_child_cancel" "subagent" "cancelled" "Subagent cancelled";
  check "subagent cancelled row deleted"
    (not (row_exists "ses_child_cancel"));
  check "subagent running rehydrated, not delivered"
    (!rehydrated = [ "ses_child_run" ] && find "ses_child_run" = None);
  check "subagent running row retained" (row_exists "ses_child_run");
  check "subagent invalid running row deleted, silent"
    (not (row_exists "ses_child_bad") && find "ses_child_bad" = None);
  check "subagent invalid terminal row deleted, silent"
    (not (row_exists "ses_child_baddone")
    && find "ses_child_baddone" = None);
  check "undecodable row retained, silent"
    (row_exists "image_bad" && find "image_bad" = None);
  (* Oldest-first delivery order (pendingBackground). *)
  check "sweep order oldest first"
    (List.map (fun (id, _, _, _) -> id) delivered
    = [ "image_run"; "image_done"; "image_err"; "image_conflict";
        "image_gone"; "code_run"; "code_done"; "ses_child_done";
        "ses_child_cancel" ]);
  Sqlite_store.close db;
  if !failures <> [] then begin
    Printf.eprintf "test_par790: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par790 ok (%d checks)\n" !total
