(* par766: serve experimental.job.list unknown-session resolution.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): handlers/job.ts list resolves a supplied
   sessionID through sessions.get first and maps
   Session.NotFoundError via handlers/session-error.ts
   missingSession to a 404 SessionNotFoundError {sessionID,
   message "Session not found: <id>"} (protocol/groups/job.ts
   declares the error; protocol/errors.ts httpApiStatus 404),
   before SessionBackground.list filtering -- kind/status/
   descendants filters do not bypass it, and the ListQuery decode
   still fails first on a malformed sessionID. Adjacent faces
   inventoried: job.list query decode and job.cancel quiet
   (par91/par212c), descendants listing (par213c), automation
   session resolution (par765, whose fed lookup hook and
   attached-db fallback this reuses); project.list is parked and
   secret.* awaits user release, both untouched.
   The true gap: ococ job.list filtered by any sessionID verbatim
   and answered 200 with an empty list for a session that does
   not exist. Sessions here are real sqlite rows; failures are
   collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let get_ok = function Ok value -> value | Error _ -> failwith "get_ok"

let () =
  let root = Filename.temp_file "par766root" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  Unix.putenv "HOME" root;
  let db = get_ok (Sqlite_store.open_store (Filename.concat root "test.db")) in
  let save id ?parent_id () =
    get_ok
      (Sqlite_store.upsert_project db ~id:"proj_766" ~worktree:root ());
    let session =
      Session.create ?parentID:parent_id ~projectID:"proj_766"
        ~location:{ Session.directory = root; workspaceID = None }
        id
    in
    ignore
      (get_ok
         (Sqlite_store.save_session db
            ~location:
              {
                Sqlite_store.project_id = "proj_766";
                directory = root;
                slug = id;
                version = "2.6.6";
                workspace_id = None;
                path = None;
              }
            session))
  in
  save "ses_owner766" ();
  save "ses_child766" ~parent_id:"ses_owner766" ();
  Background_jobs.clear ();
  ignore
    (Background_jobs.register ~session_id:"ses_owner766"
       ~kind:Background_jobs.Shell ~id:"job_owner766" ~command:"sleep 100" ());
  ignore
    (Background_jobs.register ~session_id:"ses_child766"
       ~kind:Background_jobs.Shell ~id:"job_child766" ~command:"sleep 100" ());
  let state = Server_gap.make_state ~directory:root () in
  Server_gap.attach_db state db;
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
  let parse body =
    match Json.parse body with Ok json -> json | Error _ -> Json.Object []
  in
  let field name json =
    match Json.find name json with Some (Json.String s) -> s | _ -> ""
  in
  let ids resp =
    match Json.find "data" (parse resp.Http_server.body) with
    | Some (Json.Array jobs) ->
        List.filter_map
          (fun job ->
            match Json.find "id" job with
            | Some (Json.String id) -> Some id
            | _ -> None)
          jobs
    | _ -> []
  in
  (* Unknown session: 404 SessionNotFoundError, whatever the
     other filters say. *)
  let resp = call state "/api/experimental/job?sessionID=ses_ghost766" in
  check "unknown session 404" (resp.status = 404);
  check "unknown session tag"
    (field "_tag" (parse resp.body) = "SessionNotFoundError");
  check "unknown session sessionID"
    (field "sessionID" (parse resp.body) = "ses_ghost766");
  check "unknown session message"
    (field "message" (parse resp.body) = "Session not found: ses_ghost766");
  let resp =
    call state
      "/api/experimental/job?sessionID=ses_ghost766&descendants=true"
  in
  check "unknown descendants 404" (resp.status = 404);
  let resp =
    call state "/api/experimental/job?sessionID=ses_ghost766&kind=shell"
  in
  check "unknown kind filter 404" (resp.status = 404);
  let resp =
    call state "/api/experimental/job?sessionID=ses_ghost766&status=running"
  in
  check "unknown status filter 404" (resp.status = 404);
  (* Known session: exact listing, descendants widen, no filter
     lists all. *)
  let resp = call state "/api/experimental/job?sessionID=ses_owner766" in
  check "known session 200" (resp.status = 200);
  check "known session own job" (ids resp = [ "job_owner766" ]);
  let resp =
    call state
      "/api/experimental/job?sessionID=ses_owner766&descendants=true"
  in
  check "descendants includes child"
    (List.mem "job_owner766" (ids resp)
    && List.mem "job_child766" (ids resp));
  let resp = call state "/api/experimental/job" in
  check "no filter 200" (resp.status = 200);
  check "no filter lists both"
    (List.mem "job_owner766" (ids resp)
    && List.mem "job_child766" (ids resp));
  (* Query decode still precedes the handler: a malformed
     sessionID is a 400, not a 404. *)
  let resp = call state "/api/experimental/job?sessionID=bad" in
  check "bad prefix 400" (resp.status = 400);
  (* A state with neither lookup hook nor db cannot verify
     existence and rides as before. *)
  let bare = Server_gap.make_state ~directory:root () in
  let resp = call bare "/api/experimental/job?sessionID=ses_ghost766" in
  check "unverifiable rides 200" (resp.status = 200);
  (* The fed lookup hook (cli wires Session_store) resolves the
     same way without a db. *)
  let hooked = Server_gap.make_state ~directory:root () in
  Server_gap.set_automation_session_lookup hooked (fun id ->
      if id = "ses_owner766" then Some ("proj_766", root, None) else None);
  let resp = call hooked "/api/experimental/job?sessionID=ses_ghost766" in
  check "hook unknown 404" (resp.status = 404);
  let resp = call hooked "/api/experimental/job?sessionID=ses_owner766" in
  check "hook known 200" (resp.status = 200);
  Background_jobs.clear ();
  (match !failures with
   | [] -> Printf.printf "test_par766 ok (%d checks)\n" !total
   | failures ->
       Printf.printf "test_par766 FAIL %d/%d: %s\n" (List.length failures)
         !total
         (String.concat ", " (List.rev failures));
       exit 1)
