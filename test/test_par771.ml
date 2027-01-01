(* par771: serve permission.saved.update across projects.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): handlers/permission.ts saved.update has no
   location/project scoping; core/permission/saved.ts update reads
   the row by id alone from the permission table, merges
   action/resource over it (null/absent keeps current), and the
   (project_id, action, resource) unique index turns a duplicate
   edit into ConflictError resource=<id> "A saved permission
   already allows <action> for <resource>"; unknown id is
   PermissionSavedNotFoundError. Response is PermissionSaved.Info
   {id, projectID, action, resource, time{created, updated}}.
   The true gap: ococ only pulled the serve project's rows into
   its cache before lookup, so a saved row belonging to another
   project (listable via ?projectID=) answered 404 on PATCH, a
   duplicate living only in the table was missed when the edited
   row was cached, and a stale cached row shadowed the table.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let index_of haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    if i + n > h then -1
    else if String.sub haystack i n = needle then i
    else go (i + 1)
  in
  go 0

let () =
  let dir = Filename.temp_file "par771" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let db =
    match Sqlite_store.open_store (Filename.concat dir "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let exec sql = ignore (Sqlite_store.exec db sql) in
  List.iter
    (fun project_id ->
      exec
        (Printf.sprintf
           "INSERT OR IGNORE INTO project (id, worktree, sandboxes, \
            time_created, time_updated) VALUES (%s, %s, '[]', 1, 1);"
           (Sqlite_store.sql_text project_id)
           (Sqlite_store.sql_text dir)))
    [ "proj_771"; "proj_other771" ];
  List.iter
    (fun (id, project_id, action, resource) ->
      exec
        (Printf.sprintf
           "INSERT INTO permission (id, project_id, action, resource, \
            time_created, time_updated) VALUES (%s, %s, %s, %s, 1000, \
            1000);"
           (Sqlite_store.sql_text id)
           (Sqlite_store.sql_text project_id)
           (Sqlite_store.sql_text action)
           (Sqlite_store.sql_text resource)))
    [
      ("psv_other771", "proj_other771", "shell", "cmd-a");
      ("psv_dup771", "proj_other771", "edit", "file-b");
      ("psv_own771", "proj_771", "shell", "own-cmd");
    ];
  Server_gap.default_state.Server_gap.directory <- dir;
  Server_gap.default_state.Server_gap.project_id <- "proj_771";
  Server_gap.attach_db Server_gap.default_state db;
  Server_gap.seed Server_gap.default_state "permission_saved" [];
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_771"
      ~version:"2.6.6" store
  in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  (* A row from another project updates by id alone; payload
     excess keys are stripped, Info field order is canonical. *)
  let r =
    call "PATCH" "/api/permission/saved/psv_other771"
      ~body:{|{"resource":"cmd-b","excess":1}|} ()
  in
  check
    (Printf.sprintf "cross-project patch 200 (got %d %s)" r.status r.body)
    (r.status = 200);
  check "cross-project patch Info shape"
    (contains r.body
       {|"data":{"id":"psv_other771","projectID":"proj_other771","action":"shell","resource":"cmd-b","time":{"created":1000,"updated":|}
     && not (contains r.body "excess"));
  (* The other project's list reflects the edit, action-sorted. *)
  let r = call "GET" "/api/permission/saved?projectID=proj_other771" () in
  check "other list reflects patch"
    (r.status = 200 && contains r.body {|"resource":"cmd-b"|}
     && index_of r.body "psv_dup771" < index_of r.body "psv_other771"
     && index_of r.body "psv_dup771" >= 0);
  (* Editing into a duplicate in that project conflicts. *)
  let r =
    call "PATCH" "/api/permission/saved/psv_other771"
      ~body:{|{"action":"edit","resource":"file-b"}|} ()
  in
  check
    (Printf.sprintf "cross-project conflict 409 (got %d %s)" r.status r.body)
    (r.status = 409 && contains r.body {|"_tag":"ConflictError"|}
     && contains r.body {|"resource":"psv_other771"|}
     && contains r.body
          "A saved permission already allows edit for file-b");
  let r = call "GET" "/api/permission/saved?projectID=proj_other771" () in
  check "conflict left row unchanged"
    (contains r.body {|"action":"shell","resource":"cmd-b"|});
  (* Null action keeps the current value (Schema.optional). *)
  let r =
    call "PATCH" "/api/permission/saved/psv_own771"
      ~body:{|{"action":null,"resource":"own2"}|} ()
  in
  check "null action keeps current"
    (r.status = 200
     && contains r.body {|"action":"shell","resource":"own2"|});
  (* Unknown id keeps the tagged 404. *)
  let r =
    call "PATCH" "/api/permission/saved/psv_nope771"
      ~body:{|{"action":"edit"}|} ()
  in
  check "unknown id 404"
    (r.status = 404
     && contains r.body {|"_tag":"PermissionSavedNotFoundError"|}
     && contains r.body "Saved permission not found: psv_nope771");
  (* A cached-only row still updates, but its duplicate check
     sees table rows that were never cached. *)
  Server_gap.seed Server_gap.default_state "permission_saved"
    [
      Json.Object
        [
          ("id", Json.String "psv_cache771");
          ("projectID", Json.String "proj_other771");
          ("action", Json.String "shell");
          ("resource", Json.String "cache-cmd");
          ( "time",
            Json.Object
              [ ("created", Json.Number "1000");
                ("updated", Json.Number "1000") ] );
        ];
    ];
  let r =
    call "PATCH" "/api/permission/saved/psv_cache771"
      ~body:{|{"action":"edit","resource":"file-b"}|} ()
  in
  check
    (Printf.sprintf "cached row vs table duplicate 409 (got %d %s)" r.status
       r.body)
    (r.status = 409 && contains r.body {|"_tag":"ConflictError"|});
  let r =
    call "PATCH" "/api/permission/saved/psv_cache771"
      ~body:{|{"resource":"cache2"}|} ()
  in
  check "cached-only row updates"
    (r.status = 200 && contains r.body {|"resource":"cache2"|});
  (* A stale cached copy must not shadow the table row. *)
  Server_gap.seed Server_gap.default_state "permission_saved"
    [
      Json.Object
        [
          ("id", Json.String "psv_other771");
          ("projectID", Json.String "proj_other771");
          ("action", Json.String "stale");
          ("resource", Json.String "stale-cmd");
          ( "time",
            Json.Object
              [ ("created", Json.Number "1000");
                ("updated", Json.Number "1000") ] );
        ];
    ];
  let r = call "PATCH" "/api/permission/saved/psv_other771" ~body:"{}" () in
  check
    (Printf.sprintf "stale cache reads table (got %d %s)" r.status r.body)
    (r.status = 200
     && contains r.body {|"action":"shell","resource":"cmd-b"|});
  (* Remove stays idempotent and reaches other projects. *)
  let r = call "DELETE" "/api/permission/saved/psv_dup771" () in
  check "cross-project remove 204" (r.status = 204);
  let r = call "GET" "/api/permission/saved?projectID=proj_other771" () in
  check "removed row gone from list"
    (r.status = 200 && not (contains r.body "psv_dup771"));
  if !failures <> [] then begin
    Printf.eprintf "test_par771: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par771 ok (%d checks)\n" !total
