(* par789: serve job creation-side durable rows for
   subagent/codemode/image (q90, following q89 job.list
   durable read).

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6 -- derived from clone text, not a
   dual-serve capture): job.ts persistBackground upserts a
   [job] row for every backgrounded job with a recovery
   record before its run forks (create with background:true,
   or markBackground for a foreground job), settle re-upserts
   terminal status/output/error (cancelled settle excepted:
   caller-cancel persists the cancelled row, quiet-cancel
   deletes it), and completeBackground deletes the row once
   the notice is admitted or wait claimed the result inline.
   Creation sites: image-generate.ts jobs.start background
   with recovery {kind:image, sessionID, path:stem, model}
   and an explicit notificationID (row title = path);
   codemode/job.ts jobs.start foreground with recovery
   {kind:codemode, sessionID, jobID} -- no row until
   jobs.background/backgroundAll (row title "Code Mode
   script"); subagent-job.ts jobs.start background with
   recovery {kind:subagent, parentSessionID, childSessionID,
   agent, description}, id = childSessionID (row title =
   description, session_id = parent, child_session_id =
   child).

   The gap: ococ shell/video creation persists rows, but
   image registration carries no recovery and the persist
   hook ignores it, codemode jobs never write a row, and
   subagent jobs carry no notification id -- so all three
   vanish from job.list on restart. Failures are collected
   so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par789" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let db_path = Filename.concat root "test.db" in
  let open_db () =
    match Sqlite_store.open_store db_path with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let db = open_db () in
  Job_recovery.attach (Some db);
  Background_jobs.clear ();
  Server_gap.extra_job_items := (fun () -> []);
  (* Row lookup by job id: (notification_id, session_id,
     child_session_id, kind, title, status, output, error,
     recovery). *)
  let row_of id =
    match
      Sqlite_store.query db
        [ "notification_id"; "session_id"; "child_session_id"; "kind";
          "title"; "status"; "output"; "error"; "recovery" ]
        ("FROM job WHERE id = " ^ Sqlite_store.sql_text id)
    with
    | Ok (row :: _) -> Some row
    | _ -> None
  in
  let recovery_field row name =
    match row with
    | Some [ _; _; _; _; _; _; _; _; Some raw ] -> (
        match Json.parse raw with
        | Ok json -> (
            match Json.find name json with
            | Some (Json.String value) -> Some value
            | _ -> None)
        | Error _ -> None)
    | _ -> None
  in
  (* --- image: background from creation, row before run --- *)
  let image =
    Background_jobs.register ~session_id:"ses_789"
      ~kind:Background_jobs.Image ~id:"image_789" ~path:"/tmp/cat789"
      ~model:"img-model" ~notification_id:"msg_789img"
      ~recovery:
        (Json.Object
           [ ("kind", Json.String "image");
             ("sessionID", Json.String "ses_789");
             ("path", Json.String "/tmp/cat789");
             ("model", Json.String "img-model") ])
      ()
  in
  (match row_of "image_789" with
   | Some [ Some notification_id; Some session_id; child; Some kind;
            Some title; Some status; _; _; _ ] ->
       check "image row notification id" (notification_id = "msg_789img");
       check "image row session" (session_id = "ses_789");
       check "image row no child" (child = None);
       check "image row kind" (kind = "image");
       check "image row title = path" (title = "/tmp/cat789");
       check "image row running" (status = "running")
   | _ -> check "image row persisted at creation" false);
  check "image recovery path"
    (recovery_field (row_of "image_789") "path" = Some "/tmp/cat789");
  check "image recovery model"
    (recovery_field (row_of "image_789") "model" = Some "img-model");
  Background_jobs.settle image Background_jobs.Completed "saved cat";
  (match row_of "image_789" with
   | Some [ _; _; _; _; _; Some status; Some output; _; _ ] ->
       check "image settle status" (status = "completed");
       check "image settle output" (output = "saved cat")
   | _ -> check "image settle re-upserts row" false);
  (* Caller cancel persists the cancelled row; quiet cancel
     deletes it. *)
  let image2 =
    Background_jobs.register ~session_id:"ses_789"
      ~kind:Background_jobs.Image ~id:"image_789b" ~path:"/tmp/dog789"
      ~model:"img-model" ~notification_id:"msg_789imgb"
      ~recovery:
        (Json.Object
           [ ("kind", Json.String "image");
             ("sessionID", Json.String "ses_789");
             ("path", Json.String "/tmp/dog789");
             ("model", Json.String "img-model") ])
      ()
  in
  ignore image2;
  ignore (Background_jobs.cancel ~quiet:false "ses_789" "image_789b");
  (match row_of "image_789b" with
   | Some [ _; _; _; _; _; Some status; _; _; _ ] ->
       check "image caller-cancel row cancelled" (status = "cancelled")
   | _ -> check "image caller-cancel row kept" false);
  let image3 =
    Background_jobs.register ~session_id:"ses_789"
      ~kind:Background_jobs.Image ~id:"image_789c" ~path:"/tmp/fox789"
      ~model:"img-model" ~notification_id:"msg_789imgc"
      ~recovery:
        (Json.Object
           [ ("kind", Json.String "image");
             ("sessionID", Json.String "ses_789");
             ("path", Json.String "/tmp/fox789");
             ("model", Json.String "img-model") ])
      ()
  in
  ignore image3;
  ignore (Background_jobs.cancel ~quiet:true "ses_789" "image_789c");
  check "image quiet-cancel deletes row" (row_of "image_789c" = None);
  (* --- codemode: foreground creates no row, background does --- *)
  let context = Tool_loop.make_context ~cwd:root ~session_id:"ses_789" () in
  let host =
    Codemode_exec.spawn
      ~entries:(Codemode_exec.registry_entries ())
      ~handler:(Codemode_exec.registry_handler context)
      ()
  in
  let full_mode = { Codemode.plain_mode with full = true } in
  let codemode_rows () =
    match
      Sqlite_store.query db [ "id" ] "FROM job WHERE kind = 'codemode'"
    with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  let before = codemode_rows () in
  (match
     Codemode_exec.execute_tool host ~session_id:"ses_789" ~mode:full_mode
       (Message.Object [ ("code", Message.String "let x = 5 in return x") ])
   with
   | Ok _ -> check "codemode foreground settles inline" true
   | Error _ -> check "codemode foreground settles inline" false);
  check "codemode foreground writes no row" (codemode_rows () = before);
  let code_id =
    match
      Codemode_exec.execute_tool host ~session_id:"ses_789" ~mode:full_mode
        (Message.Object
           [ ("code", Message.String "let x = 9 in return x");
             ("background", Message.Bool true) ])
    with
    | Ok (_, Some job_id, _) -> job_id
    | _ -> ""
  in
  check "codemode background job id" (code_id <> "");
  ignore (Codemode_exec.wait_job code_id);
  (* The worker thread settles + persists just after wait. *)
  let rec await_row attempts =
    match row_of code_id with
    | Some [ _; _; _; _; _; Some "completed"; _; _; _ ] -> true
    | _ ->
        if attempts <= 0 then false
        else begin
          Thread.delay 0.05;
          await_row (attempts - 1)
        end
  in
  check "codemode row persisted and settled" (await_row 40);
  (match row_of code_id with
   | Some [ Some _; Some session_id; child; Some kind; Some title;
            Some status; _; _; _ ] ->
       check "codemode row session" (session_id = "ses_789");
       check "codemode row no child" (child = None);
       check "codemode row kind" (kind = "codemode");
       check "codemode row title" (title = "Code Mode script");
       check "codemode row completed" (status = "completed")
   | _ -> check "codemode row shape" false);
  check "codemode recovery jobID"
    (recovery_field (row_of code_id) "jobID" = Some code_id);
  check "codemode recovery sessionID"
    (recovery_field (row_of code_id) "sessionID" = Some "ses_789");
  (* --- subagent: background from creation (the cli registry
     calls this same persist entry at start_job, settle, and
     caller-cancel; deliver completes the row) --- *)
  Job_recovery.persist_subagent_row ~notification_id:"msg_789sub"
    ~parent_session_id:"ses_789" ~child_session_id:"ses_child789"
    ~agent:"explore" ~description:"scan the tree"
    ~status:Job_recovery.Running ~output:None ~error:None
    ~started_ms:1_700_000_000_000;
  (match row_of "ses_child789" with
   | Some [ Some notification_id; Some session_id; Some child; Some kind;
            Some title; Some status; _; _; _ ] ->
       check "subagent row notification id" (notification_id = "msg_789sub");
       check "subagent row session = parent" (session_id = "ses_789");
       check "subagent row child" (child = "ses_child789");
       check "subagent row kind" (kind = "subagent");
       check "subagent row title = description" (title = "scan the tree");
       check "subagent row running" (status = "running")
   | _ -> check "subagent row persisted at creation" false);
  check "subagent recovery parent"
    (recovery_field (row_of "ses_child789") "parentSessionID"
    = Some "ses_789");
  check "subagent recovery agent"
    (recovery_field (row_of "ses_child789") "agent" = Some "explore");
  Job_recovery.persist_subagent_row ~notification_id:"msg_789sub"
    ~parent_session_id:"ses_789" ~child_session_id:"ses_child789"
    ~agent:"explore" ~description:"scan the tree"
    ~status:Job_recovery.Completed ~output:(Some "report body")
    ~error:None ~started_ms:1_700_000_000_000;
  (match row_of "ses_child789" with
   | Some [ _; _; _; _; _; Some status; Some output; _; _ ] ->
       check "subagent settle status" (status = "completed");
       check "subagent settle output" (output = "report body")
   | _ -> check "subagent settle re-upserts row" false);
  (* --- restart: live registries gone, rows list --- *)
  Background_jobs.clear ();
  let state = Server_gap.make_state ~directory:root () in
  Server_gap.attach_db state db;
  let request =
    match
      Http_server.parse_request
        "GET /api/experimental/job HTTP/1.1\r\nhost: localhost\r\n\r\n"
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  let resp = Http_server.handle ~handler:(Server_gap.handler state) request in
  let jobs =
    match Json.parse resp.Http_server.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array jobs) -> jobs
        | _ -> [])
    | Error _ -> []
  in
  let ids =
    List.filter_map
      (fun job ->
        match Json.find "id" job with
        | Some (Json.String id) -> Some id
        | _ -> None)
      jobs
  in
  check "restart lists created image row" (List.mem "image_789" ids);
  check "restart lists created codemode row" (List.mem code_id ids);
  check "restart lists cancelled image row" (List.mem "image_789b" ids);
  check "restart omits quiet-cancelled image" (not (List.mem "image_789c" ids));
  check "restart lists created subagent row" (List.mem "ses_child789" ids);
  (* --- claim (wait inline / notice admitted) deletes rows --- *)
  Background_jobs.claim image;
  check "image claim deletes row" (row_of "image_789" = None);
  ignore (Codemode_exec.claim_job code_id);
  check "codemode claim deletes row" (row_of code_id = None);
  Job_recovery.delete_row "msg_789sub";
  check "subagent complete deletes row" (row_of "ses_child789" = None);
  Codemode_exec.shutdown host;
  Sqlite_store.close db;
  if !failures <> [] then begin
    Printf.eprintf "test_par789: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par789 ok (%d checks)\n" !total
