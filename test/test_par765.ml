(* par765: serve experimental.automation session resolution.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6; messages identical except the workspace wording,
   which takes the v2.6.6 "Create or update" form): core
   automation.ts prepare resolves the creating Session first
   (sessions.get, Session.NotFoundError mapped by
   handlers/automation.ts missingSession), rejects a workspace
   session, takes directory/projectID from the owner (payload
   directory only when sessionless), and resolveAction checks a
   prompt target Session exists and is in the same project, a
   subagent target needs the owner as parent, and shell/code
   actions need a session. list resolves its sessionID the same
   way. Adjacent faces inventoried: automation payload/nested/
   update excess strips, list query decode, Info shaping par757,
   prompt default target par758; project.list is parked and
   secret.* awaits user release, both untouched.
   The true gap: ococ create stored any sessionID verbatim, took
   directory from the payload and projectID from the serve state,
   and accepted unknown/other-project prompt targets and
   sessionless subagent/shell/code actions. Sessions here are
   real sqlite rows; failures are collected so the red count
   shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let get_ok = function Ok value -> value | Error _ -> failwith "get_ok"

let () =
  let root = Filename.temp_file "par765root" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.putenv "HOME" root;
  let owner_dir = Filename.concat root "owner" in
  Unix.mkdir owner_dir 0o755;
  let db = get_ok (Sqlite_store.open_store (Filename.concat root "test.db")) in
  let save id ~project_id ~directory ?workspace_id () =
    get_ok
      (Sqlite_store.upsert_project db ~id:project_id ~worktree:directory ());
    let session =
      Session.create ~projectID:project_id
        ~location:{ Session.directory; workspaceID = workspace_id }
        id
    in
    ignore
      (get_ok
         (Sqlite_store.save_session db
            ~location:
              {
                Sqlite_store.project_id;
                directory;
                slug = id;
                version = "2.6.6";
                workspace_id;
                path = None;
              }
            session))
  in
  (* The owner's project is the one its directory resolves to, as
     a real Session row would carry. *)
  let owner_project = Project_id.resolve owner_dir in
  save "ses_owner765" ~project_id:owner_project ~directory:owner_dir ();
  save "ses_peer765" ~project_id:owner_project ~directory:owner_dir ();
  save "ses_other765" ~project_id:"proj_other765" ~directory:root ();
  save "ses_ws765" ~project_id:owner_project ~directory:owner_dir
    ~workspace_id:"wrk_765" ();
  let state =
    Server_gap.make_state ~directory:root ~project_id:"proj_serve765" ()
  in
  Server_gap.attach_db state db;
  let call state method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let parse body =
    match Json.parse body with Ok json -> json | Error _ -> Json.Object []
  in
  let field name json =
    match Json.find name json with Some (Json.String s) -> s | _ -> ""
  in
  let data resp =
    match Json.find "data" (parse resp.Http_server.body) with
    | Some item -> item
    | None -> Json.Object []
  in
  let create ?(state = state) body =
    call state "POST" "/api/experimental/automation" ~body ()
  in
  let every = {|"trigger":{"type":"every","every":"1 hour"}|} in
  let prompt_to target =
    Printf.sprintf
      {|{"type":"prompt","prompt":"hi","to":%s}|} target
  in
  let stored name =
    List.exists
      (fun item -> field "name" item = name)
      !(Server_gap.collection state "automation")
  in
  (* Unknown creating Session: 404 SessionNotFoundError, and it
     beats a relative payload directory (owner resolves first). *)
  let resp =
    create
      (Printf.sprintf
         {|{"name":"ghost","sessionID":"ses_ghost765","directory":"relative",%s,"action":%s}|}
         every (prompt_to {|{"session":"ses_peer765"}|}))
  in
  check "unknown owner 404" (resp.status = 404);
  check "unknown owner tag"
    (field "_tag" (parse resp.body) = "SessionNotFoundError");
  check "unknown owner sessionID"
    (field "sessionID" (parse resp.body) = "ses_ghost765");
  check "unknown owner message"
    (field "message" (parse resp.body) = "Session not found: ses_ghost765");
  check "unknown owner not stored" (not (stored "ghost"));
  (* Owner wins over payload directory and serve project. *)
  let resp =
    create
      (Printf.sprintf
         {|{"name":"owned","sessionID":"ses_owner765","directory":%s,%s,"action":%s}|}
         (Json.to_string (Json.String root)) every
         (prompt_to {|{"session":"ses_peer765"}|}))
  in
  check "owner create 200" (resp.status = 200);
  check "owner directory wins" (field "directory" (data resp) = owner_dir);
  check "owner project wins"
    (field "projectID" (data resp) = owner_project);
  (* Workspace session may not create. *)
  let resp =
    create
      (Printf.sprintf
         {|{"name":"ws","sessionID":"ses_ws765",%s,"action":%s}|} every
         (prompt_to {|{"session":"ses_peer765"}|}))
  in
  check "workspace owner 400" (resp.status = 400);
  check "workspace owner kind"
    (field "kind" (parse resp.body) = "automation");
  check "workspace owner message"
    (field "message" (parse resp.body)
     = "Create or update an automation from a local session, not one in a \
        workspace environment");
  check "workspace owner not stored" (not (stored "ws"));
  (* Prompt target: unknown 404, other project 400. *)
  let resp =
    create
      (Printf.sprintf
         {|{"name":"badtarget","sessionID":"ses_owner765",%s,"action":%s}|}
         every (prompt_to {|{"session":"ses_ghost765"}|}))
  in
  check "unknown target 404" (resp.status = 404);
  check "unknown target sessionID"
    (field "sessionID" (parse resp.body) = "ses_ghost765");
  check "unknown target not stored" (not (stored "badtarget"));
  let resp =
    create
      (Printf.sprintf
         {|{"name":"xproj","sessionID":"ses_owner765",%s,"action":%s}|} every
         (prompt_to {|{"session":"ses_other765"}|}))
  in
  check "other-project target 400" (resp.status = 400);
  check "other-project target message"
    (field "message" (parse resp.body)
     = "Session ses_other765 is in another project");
  check "other-project target not stored" (not (stored "xproj"));
  (* Sessionless subagent/shell/code actions fail; sessionless
     prompt to a known same-project target still works. *)
  let resp =
    create
      (Printf.sprintf
         {|{"name":"subless","directory":%s,%s,"action":%s}|}
         (Json.to_string (Json.String owner_dir)) every
         (prompt_to {|{"subagent":"build"}|}))
  in
  check "sessionless subagent 400" (resp.status = 400);
  check "sessionless subagent message"
    (field "message" (parse resp.body)
     = "A prompt to a subagent needs a session to be its parent");
  let resp =
    create
      (Printf.sprintf
         {|{"name":"shellless","directory":%s,%s,"action":{"type":"shell","command":"true"}}|}
         (Json.to_string (Json.String owner_dir)) every)
  in
  check "sessionless shell 400" (resp.status = 400);
  check "sessionless shell message"
    (field "message" (parse resp.body) = "A shell action needs a session");
  let resp =
    create
      (Printf.sprintf
         {|{"name":"codeless","directory":%s,%s,"action":{"type":"code","code":"return 1"}}|}
         (Json.to_string (Json.String owner_dir)) every)
  in
  check "sessionless code 400" (resp.status = 400);
  check "sessionless code message"
    (field "message" (parse resp.body) = "A code action needs a session");
  let resp =
    create
      (Printf.sprintf
         {|{"name":"anon","directory":%s,%s,"action":%s}|}
         (Json.to_string (Json.String owner_dir)) every
         (prompt_to {|{"session":"ses_peer765"}|}))
  in
  check "sessionless prompt to peer 200" (resp.status = 200);
  check "sessionless project from directory"
    (field "projectID" (data resp) <> "");
  (* Disabled automations: owner resolution still first. *)
  let disabled_state =
    Server_gap.make_state ~directory:root ~project_id:"proj_serve765" ()
  in
  Server_gap.attach_db disabled_state db;
  Server_gap.set_flags disabled_state
    (Json.Object [ ("automations", Json.Bool false) ]);
  let resp =
    create ~state:disabled_state
      (Printf.sprintf
         {|{"name":"ghost2","sessionID":"ses_ghost765",%s,"action":%s}|} every
         (prompt_to {|{"session":"ses_peer765"}|}))
  in
  check "unknown owner beats disabled" (resp.status = 404);
  (* list resolves sessionID. *)
  let resp =
    call state "GET" "/api/experimental/automation?sessionID=ses_ghost765" ()
  in
  check "list unknown session 404" (resp.status = 404);
  check "list unknown sessionID"
    (field "sessionID" (parse resp.body) = "ses_ghost765");
  let resp =
    call state "GET" "/api/experimental/automation?sessionID=ses_owner765" ()
  in
  check "list owner 200" (resp.status = 200);
  (* Update: supplied action re-resolves against stored owner;
     retained action is not re-resolved. *)
  let num n = Json.Number (string_of_int n) in
  Server_gap.seed state "automation"
    [
      Json.Object
        [
          ("id", Json.String "aut_seed765");
          ("name", Json.String "seed765");
          ("projectID", Json.String owner_project);
          ("sessionID", Json.String "ses_owner765");
          ("directory", Json.String owner_dir);
          ( "trigger",
            Json.Object
              [
                ("type", Json.String "every");
                ("every", Json.String "1 hour");
              ] );
          ("tz", Json.String "UTC");
          ( "action",
            Json.Object
              [
                ("type", Json.String "prompt");
                ("prompt", Json.String "old");
                ( "to",
                  Json.Object [ ("session", Json.String "ses_peer765") ] );
              ] );
          ("status", Json.String "active");
          ("runCount", num 0);
          ( "time",
            Json.Object [ ("created", num 1000); ("updated", num 1000) ] );
        ];
      Json.Object
        [
          ("id", Json.String "aut_anon765");
          ("name", Json.String "anon765");
          ("projectID", Json.String owner_project);
          ("directory", Json.String owner_dir);
          ( "trigger",
            Json.Object
              [
                ("type", Json.String "every");
                ("every", Json.String "1 hour");
              ] );
          ("tz", Json.String "UTC");
          ( "action",
            Json.Object
              [
                ("type", Json.String "prompt");
                ("prompt", Json.String "old");
                ( "to",
                  Json.Object [ ("session", Json.String "ses_peer765") ] );
              ] );
          ("status", Json.String "active");
          ("runCount", num 0);
          ( "time",
            Json.Object [ ("created", num 1000); ("updated", num 1000) ] );
        ];
    ];
  let resp =
    call state "PATCH" "/api/experimental/automation/aut_seed765"
      ~body:
        (Printf.sprintf {|{"action":%s}|}
           (prompt_to {|{"session":"ses_ghost765"}|}))
      ()
  in
  check "update unknown target 404" (resp.status = 404);
  let resp =
    call state "PATCH" "/api/experimental/automation/aut_anon765"
      ~body:{|{"action":{"type":"shell","command":"true"}}|} ()
  in
  check "update sessionless shell 400" (resp.status = 400);
  check "update sessionless shell message"
    (field "message" (parse resp.body) = "A shell action needs a session");
  let resp =
    call state "PATCH" "/api/experimental/automation/aut_seed765"
      ~body:{|{"name":"renamed765"}|} ()
  in
  check "update retained action 200" (resp.status = 200);
  if !failures <> [] then begin
    Printf.printf "FAIL %d/%d: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "ok %d checks\n" !total
