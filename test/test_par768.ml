(* par767: serve experimental.artifacts list/create/update
   unknown-session resolution.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): handlers/artifact.ts resolveLocation resolves
   a named sessionID (list query, create/update payload) through
   sessions.get before the Location service runs, unless an
   explicit directory was named (location[directory] query or
   x-opencode-directory header); core artifact.ts then runs
   requireEnabled before checkSession in list/create/update, and
   update checks the session before requireRecord, create before
   the title check. Session.NotFoundError maps via
   handlers/session-error.ts missingSession to a 404
   SessionNotFoundError {sessionID, message
   "Session not found: <id>"}; protocol/groups/artifact.ts
   declares it on list/create/update. So: unknown session with
   no explicit directory is a 404 even when artifacts are
   disabled; with an explicit directory the disabled 403 wins,
   and when enabled the core check still 404s. Query/payload
   decode still fails first on a malformed sessionID.
   Adjacent faces inventoried: artifacts payload decode
   (test_serve_artifacts_payload), list query decode
   (test_serve_artifactslist_query), job.list/automation session
   resolution (par766/par765, whose fed lookup hook and
   attached-db fallback this reuses); project.list is parked
   and secret.* awaits user release, both untouched.
   The true gap: ococ artifact_handler ran the disabled gate
   first for every operation and never resolved the named
   session, answering 200/empty-list (or creating the artifact)
   for a session that does not exist. Sessions here are real
   sqlite rows; failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let get_ok = function Ok value -> value | Error _ -> failwith "get_ok"

let () =
  let root = Filename.temp_file "par767root" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.putenv "HOME" root;
  Unix.putenv "OPENCODE_FLAGS" "";
  let db = get_ok (Sqlite_store.open_store (Filename.concat root "test.db")) in
  get_ok (Sqlite_store.upsert_project db ~id:"proj_767" ~worktree:root ());
  let session =
    Session.create ~projectID:"proj_767"
      ~location:{ Session.directory = root; workspaceID = None }
      "ses_owner767"
  in
  ignore
    (get_ok
       (Sqlite_store.save_session db
          ~location:
            {
              Sqlite_store.project_id = "proj_767";
              directory = root;
              slug = "ses_owner767";
              version = "2.6.6";
              workspace_id = None;
              path = None;
            }
          session));
  let enabled = Server_gap.make_state ~directory:root () in
  Server_gap.attach_db enabled db;
  Server_gap.set_flags enabled
    (Json.Object [ ("artifacts", Json.Bool true) ]);
  let disabled = Server_gap.make_state ~directory:root () in
  Server_gap.attach_db disabled db;
  let call state ?(headers = "") method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n%scontent-type: \
              application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path headers (String.length body) body)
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
  let files = {|"files":{"index.html":"<h1>hi</h1>"}|} in
  let create_body session_id =
    Printf.sprintf {|{"title":"Demo",%s,"sessionID":"%s"}|} files session_id
  in
  (* Enabled: unknown session 404s on list/create/update. *)
  let resp =
    call enabled "GET" "/api/experimental/artifacts?sessionID=ses_ghost767" ()
  in
  check "list unknown 404" (resp.status = 404);
  check "list unknown tag"
    (field "_tag" (parse resp.body) = "SessionNotFoundError");
  check "list unknown sessionID"
    (field "sessionID" (parse resp.body) = "ses_ghost767");
  check "list unknown message"
    (field "message" (parse resp.body) = "Session not found: ses_ghost767");
  let resp =
    call enabled "GET" "/api/experimental/artifacts?sessionID=ses_owner767" ()
  in
  check "list known 200" (resp.status = 200);
  let resp = call enabled "GET" "/api/experimental/artifacts" () in
  check "list no session 200" (resp.status = 200);
  let resp =
    call enabled "POST" "/api/experimental/artifacts"
      ~body:(create_body "ses_ghost767") ()
  in
  check "create unknown 404" (resp.status = 404);
  check "create unknown tag"
    (field "_tag" (parse resp.body) = "SessionNotFoundError");
  (* Session check precedes the title check in create. *)
  let resp =
    call enabled "POST" "/api/experimental/artifacts"
      ~body:
        (Printf.sprintf {|{"title":"",%s,"sessionID":"ses_ghost767"}|} files)
      ()
  in
  check "create unknown before title 404" (resp.status = 404);
  check "create unknown before title tag"
    (field "_tag" (parse resp.body) = "SessionNotFoundError");
  let resp =
    call enabled "POST" "/api/experimental/artifacts"
      ~body:(create_body "ses_owner767") ()
  in
  check "create known 200" (resp.status = 200);
  (* Update: session check precedes the artifact record check. *)
  let resp =
    call enabled "PATCH" "/api/experimental/artifacts/art_ghost767"
      ~body:(Printf.sprintf {|{%s,"sessionID":"ses_ghost767"}|} files) ()
  in
  check "update unknown session 404" (resp.status = 404);
  check "update unknown session tag"
    (field "_tag" (parse resp.body) = "SessionNotFoundError");
  let resp =
    call enabled "PATCH" "/api/experimental/artifacts/art_ghost767"
      ~body:(Printf.sprintf {|{%s,"sessionID":"ses_owner767"}|} files) ()
  in
  check "update unknown artifact 404" (resp.status = 404);
  check "update unknown artifact tag"
    (field "_tag" (parse resp.body) = "ArtifactNotFoundError");
  (* Explicit directory skips handler resolution but the core
     check still 404s when enabled. *)
  let resp =
    call enabled "GET"
      (Printf.sprintf
         "/api/experimental/artifacts?sessionID=ses_ghost767&location[directory]=%s"
         root)
      ()
  in
  check "list unknown explicit dir 404" (resp.status = 404);
  (* Disabled: no explicit directory still resolves the session
     first (404); an explicit directory reaches the disabled
     gate first (403). *)
  let resp =
    call disabled "GET" "/api/experimental/artifacts?sessionID=ses_ghost767" ()
  in
  check "disabled list unknown 404" (resp.status = 404);
  check "disabled list unknown tag"
    (field "_tag" (parse resp.body) = "SessionNotFoundError");
  let resp =
    call disabled "GET"
      (Printf.sprintf
         "/api/experimental/artifacts?sessionID=ses_ghost767&location[directory]=%s"
         root)
      ()
  in
  check "disabled list unknown explicit dir 403" (resp.status = 403);
  let resp =
    call disabled "GET" "/api/experimental/artifacts?sessionID=ses_ghost767"
      ~headers:(Printf.sprintf "x-opencode-directory: %s\r\n" root) ()
  in
  check "disabled list unknown header dir 403" (resp.status = 403);
  let resp =
    call disabled "GET" "/api/experimental/artifacts?sessionID=ses_owner767" ()
  in
  check "disabled list known 403" (resp.status = 403);
  let resp =
    call disabled "POST"
      (Printf.sprintf "/api/experimental/artifacts?location[directory]=%s" root)
      ~body:(create_body "ses_ghost767") ()
  in
  check "disabled create unknown explicit dir 403" (resp.status = 403);
  let resp =
    call disabled "POST" "/api/experimental/artifacts"
      ~body:(create_body "ses_ghost767") ()
  in
  check "disabled create unknown 404" (resp.status = 404);
  (* Query decode still precedes the handler. *)
  let resp =
    call enabled "GET" "/api/experimental/artifacts?sessionID=bad" ()
  in
  check "bad prefix 400" (resp.status = 400);
  (* A state with neither lookup hook nor db cannot verify
     existence and rides as before. *)
  let bare = Server_gap.make_state ~directory:root () in
  Server_gap.set_flags bare (Json.Object [ ("artifacts", Json.Bool true) ]);
  let resp =
    call bare "GET" "/api/experimental/artifacts?sessionID=ses_ghost767" ()
  in
  check "unverifiable list rides 200" (resp.status = 200);
  let resp =
    call bare "POST" "/api/experimental/artifacts"
      ~body:(create_body "ses_ghost767") ()
  in
  check "unverifiable create rides 200" (resp.status = 200);
  (* The fed lookup hook resolves the same way without a db. *)
  let hooked = Server_gap.make_state ~directory:root () in
  Server_gap.set_flags hooked
    (Json.Object [ ("artifacts", Json.Bool true) ]);
  Server_gap.set_automation_session_lookup hooked (fun id ->
      if id = "ses_owner767" then Some ("proj_767", root, None) else None);
  let resp =
    call hooked "GET" "/api/experimental/artifacts?sessionID=ses_ghost767" ()
  in
  check "hook unknown 404" (resp.status = 404);
  let resp =
    call hooked "GET" "/api/experimental/artifacts?sessionID=ses_owner767" ()
  in
  check "hook known 200" (resp.status = 200);
  (match !failures with
   | [] -> Printf.printf "test_par767 ok (%d checks)\n" !total
   | failures ->
       Printf.printf "test_par767 FAIL %d/%d: %s\n" (List.length failures)
         !total
         (String.concat ", " (List.rev failures));
       exit 1)
