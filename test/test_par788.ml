(* par788: serve experimental.job.list durable rows after restart.

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6 -- derived from clone text, not a
   dual-serve capture): job.ts persistBackground upserts a
   [job] table row (notification_id PK, id, session_id,
   child_session_id, kind, title, status, output, error,
   recovery JSON, time_created = started_at, time_updated)
   for every backgrounded job with a recovery record (shell /
   image / video / codemode / subagent), before its run
   forks; settle re-upserts terminal status (cancelled
   excepted), completeBackground deletes the row once the
   notice is admitted. job/list.ts read answers from the
   table first -- every row ordered asc(time_created),
   asc(notification_id), undecodable recovery skipped --
   then live-only backgrounded jobs. A row with no live
   same-generation job (the restart case) lists with the
   row's status (running stays running), title, started =
   time_created, completed = time_updated when the row is
   terminal, no progress, and the kind fields decoded from
   recovery (shellID/command/persistent, childSessionID/
   agent/description, path, path/model). A live job whose
   notificationID matches the row is the same generation:
   listed once, live status/title/progress/completed win,
   started stays the row time_created.

   The gap: ococ job.list reads only the three live
   registries, so durable rows vanish from the list on
   restart even though shell/video rows persist in the same
   sqlite [job] table. Failures are collected so the red
   count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par788" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let db_path = Filename.concat root "test.db" in
  let open_db () =
    match Sqlite_store.open_store db_path with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let db = open_db () in
  let exec sql =
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let seed ~notification_id ~id ~session_id ~child ~kind ~title ~status
      ~recovery ~created ~updated =
    let text value = "'" ^ value ^ "'" in
    let opt = function None -> "NULL" | Some value -> text value in
    exec
      (Printf.sprintf
         "INSERT INTO job (notification_id, id, session_id, \
          child_session_id, kind, title, status, output, error, \
          recovery, time_created, time_updated) VALUES (%s, %s, %s, \
          %s, %s, %s, %s, NULL, NULL, %s, %d, %d);"
         (text notification_id) (text id) (text session_id) (opt child)
         (text kind) (opt title) (text status) (text recovery) created
         updated)
  in
  (* Durable rows as a previous server left them. *)
  seed ~notification_id:"msg_788a" ~id:"job_shell788"
    ~session_id:"ses_788" ~child:None ~kind:"shell"
    ~title:(Some "sleep 100") ~status:"running"
    ~recovery:
      {|{"kind":"shell","sessionID":"ses_788","shellID":"job_shell788","command":"sleep 100","persistent":true}|}
    ~created:1000 ~updated:1000;
  seed ~notification_id:"msg_788b" ~id:"ses_child788"
    ~session_id:"ses_788" ~child:(Some "ses_child788") ~kind:"subagent"
    ~title:(Some "scan the tree") ~status:"completed"
    ~recovery:
      {|{"kind":"subagent","parentSessionID":"ses_788","childSessionID":"ses_child788","agent":"explore","description":"scan the tree"}|}
    ~created:2000 ~updated:2500;
  seed ~notification_id:"msg_788c" ~id:"job_code788"
    ~session_id:"ses_788" ~child:None ~kind:"codemode"
    ~title:(Some "Code Mode script") ~status:"running"
    ~recovery:
      {|{"kind":"codemode","sessionID":"ses_788","jobID":"job_code788"}|}
    ~created:3000 ~updated:3000;
  seed ~notification_id:"msg_788d" ~id:"job_img788"
    ~session_id:"ses_788" ~child:None ~kind:"image"
    ~title:(Some "/tmp/cat.png") ~status:"error"
    ~recovery:
      {|{"kind":"image","sessionID":"ses_788","path":"/tmp/cat.png","model":"img-model"}|}
    ~created:4000 ~updated:4500;
  seed ~notification_id:"msg_788e" ~id:"job_vid788"
    ~session_id:"ses_788" ~child:None ~kind:"video"
    ~title:(Some "/tmp/clip.mp4") ~status:"cancelled"
    ~recovery:
      {|{"kind":"video","sessionID":"ses_788","path":"/tmp/clip.mp4","videoID":"job_vid788"}|}
    ~created:5000 ~updated:5500;
  (* Undecodable recovery: skipped, row left in place. *)
  seed ~notification_id:"msg_788f" ~id:"job_bad788"
    ~session_id:"ses_788" ~child:None ~kind:"shell" ~title:None
    ~status:"running" ~recovery:{|{"kind":"shell"}|} ~created:6000
    ~updated:6000;
  let call state path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let jobs_of resp =
    match Json.parse resp.Http_server.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array jobs) -> jobs
        | _ -> [])
    | Error _ -> []
  in
  let field name job =
    match Json.find name job with
    | Some (Json.String value) -> Some value
    | _ -> None
  in
  let ids jobs = List.filter_map (field "id") jobs in
  let find id jobs = List.find_opt (fun job -> field "id" job = Some id) jobs in
  let time_field name job =
    match Json.find "time" job with
    | Some time -> (
        match Json.find name time with
        | Some (Json.Number value) -> Some value
        | _ -> None)
    | None -> None
  in
  (* --- restart: live registries empty, fresh state, same db --- *)
  Background_jobs.clear ();
  Server_gap.extra_job_items := (fun () -> []);
  Sqlite_store.close db;
  let db2 = open_db () in
  let state = Server_gap.make_state ~directory:root () in
  Server_gap.attach_db state db2;
  let resp = call state "/api/experimental/job" in
  check "restart list 200" (resp.status = 200);
  let jobs = jobs_of resp in
  check "durable rows listed after restart, creation order"
    (ids jobs
    = [
        "job_shell788";
        "ses_child788";
        "job_code788";
        "job_img788";
        "job_vid788";
      ]);
  (match find "job_shell788" jobs with
   | Some job ->
       check "shell row kind" (field "kind" job = Some "shell");
       check "shell row session" (field "sessionID" job = Some "ses_788");
       check "shell running stays running"
         (field "status" job = Some "running");
       check "shell row title" (field "title" job = Some "sleep 100");
       check "shell row shellID" (field "shellID" job = Some "job_shell788");
       check "shell row command" (field "command" job = Some "sleep 100");
       check "shell row persistent"
         (Json.find "persistent" job = Some (Json.Bool true));
       check "shell row started = time_created"
         (time_field "started" job = Some "1000");
       check "shell row no completed" (time_field "completed" job = None);
       check "shell row no progress" (Json.find "progress" job = None)
   | None -> check "shell row present" false);
  (match find "ses_child788" jobs with
   | Some job ->
       check "subagent row kind" (field "kind" job = Some "subagent");
       check "subagent row parent session"
         (field "sessionID" job = Some "ses_788");
       check "subagent row child"
         (field "childSessionID" job = Some "ses_child788");
       check "subagent row agent" (field "agent" job = Some "explore");
       check "subagent row description"
         (field "description" job = Some "scan the tree");
       check "subagent row completed = time_updated"
         (time_field "completed" job = Some "2500")
   | None -> check "subagent row present" false);
  (match find "job_code788" jobs with
   | Some job ->
       check "codemode row kind" (field "kind" job = Some "codemode");
       check "codemode row title"
         (field "title" job = Some "Code Mode script")
   | None -> check "codemode row present" false);
  (match find "job_img788" jobs with
   | Some job ->
       check "image row path" (field "path" job = Some "/tmp/cat.png");
       check "image row model" (field "model" job = Some "img-model");
       check "image row status" (field "status" job = Some "error")
   | None -> check "image row present" false);
  (match find "job_vid788" jobs with
   | Some job ->
       check "video row path" (field "path" job = Some "/tmp/clip.mp4");
       check "video row status" (field "status" job = Some "cancelled")
   | None -> check "video row present" false);
  (* Filters apply to durable rows too. *)
  let resp = call state "/api/experimental/job?kind=shell" in
  check "kind filter over rows" (ids (jobs_of resp) = [ "job_shell788" ]);
  let resp = call state "/api/experimental/job?status=running" in
  check "status filter over rows"
    (ids (jobs_of resp) = [ "job_shell788"; "job_code788" ]);
  (* --- same generation live: listed once, live fields win --- *)
  let live =
    Background_jobs.register ~session_id:"ses_788"
      ~kind:Background_jobs.Shell ~id:"job_shell788"
      ~command:"sleep 100" ~notification_id:"msg_788a"
      ~recovery:
        (Json.Object
           [
             ("kind", Json.String "shell");
             ("sessionID", Json.String "ses_788");
             ("shellID", Json.String "job_shell788");
             ("command", Json.String "sleep 100");
           ])
      ()
  in
  Background_jobs.settle live Background_jobs.Completed "done";
  let resp = call state "/api/experimental/job?kind=shell" in
  let jobs = jobs_of resp in
  check "same-generation listed once" (ids jobs = [ "job_shell788" ]);
  (match jobs with
   | [ job ] ->
       check "same-generation live status wins"
         (field "status" job = Some "completed");
       check "same-generation started stays row time_created"
         (time_field "started" job = Some "1000");
       check "same-generation completed present"
         (time_field "completed" job <> None)
   | _ -> check "same-generation single shell job" false);
  Background_jobs.clear ();
  Sqlite_store.close db2;
  if !failures <> [] then begin
    Printf.eprintf "test_par788: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par788 ok (%d checks)\n" !total
