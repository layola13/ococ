(* par763: serve experimental.secret.set unknown-project strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): core/src/env-secret.ts set validates scope,
   reserved name and value, then for a project-scoped secret looks
   the projectID up in ProjectTable and fails EnvSecret.InvalidError
   {field:"projectID", message:"Unknown project: <id>"} when no row
   exists (handlers/env-secret.ts maps it to InvalidRequestError
   kind env_secret_invalid). The lookup is raw existence: an
   archived project row still counts. remove has no existence
   check, only validateScope. ococ secret.set never checked: it
   stored the secret for any projectID and persist_secret even
   INSERT OR IGNOREd a fabricated project row (worktree = serve
   directory), so a typo'd projectID silently created a project.
   Failures are collected so the red-probe count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let get_ok = function Ok value -> value | Error _ -> failwith "get_ok"

let () =
  let dir = Filename.temp_file "serveq64" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let db = get_ok (Sqlite_store.open_store (Filename.concat dir "test.db")) in
  get_ok (Sqlite_store.upsert_project db ~id:"proj_763" ~worktree:dir ());
  get_ok (Sqlite_store.upsert_project db ~id:"proj_arch" ~worktree:dir ());
  ignore
    (get_ok
       (Sqlite_store.exec db
          "UPDATE project SET time_archived = 1 WHERE id = 'proj_arch';"));
  let state =
    Server_gap.make_state ~directory:dir ~project_id:"proj_763" ()
  in
  Server_gap.attach_db state db;
  Server_gap.set_flags state
    (Json.Object [ ("env_secrets", Json.Bool true) ]);
  let call method_ path ?(body = "") () =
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
  let json_of response =
    match Json.parse response.Http_server.body with
    | Ok value -> value
    | Error e -> failwith (Json.error_to_string e)
  in
  let field name json =
    match Json.find name json with Some (Json.String s) -> s | _ -> ""
  in
  let set_secret body = call "PUT" "/api/experimental/secret" ~body () in
  (* Unknown project: rejected, nothing stored, no project row
     fabricated. *)
  let response =
    set_secret
      {|{"name":"Q64_KEY","value":"v","scope":"project","projectID":"proj_nope"}|}
  in
  check "unknown project 400" (response.Http_server.status = 400);
  let body = json_of response in
  check "unknown project tag" (field "_tag" body = "InvalidRequestError");
  check "unknown project kind" (field "kind" body = "env_secret_invalid");
  check "unknown project field" (field "field" body = "projectID");
  check "unknown project message"
    (field "message" body = "Unknown project: proj_nope");
  let response = call "GET" "/api/experimental/secret?scope=project" () in
  check "rejected secret not listed"
    (match Json.find "data" (json_of response) with
     | Some (Json.Array items) ->
         not
           (List.exists (fun item -> field "name" item = "Q64_KEY") items)
     | _ -> false);
  check "no fabricated project row"
    (get_ok (Sqlite_store.exists db "project" "proj_nope") = false);
  (* Order guards: scope mismatch and reserved name fail before
     the project lookup, as in the original set. *)
  let response =
    set_secret
      {|{"name":"Q64_KEY","value":"v","scope":"global","projectID":"proj_nope"}|}
  in
  check "global with projectID scope error first"
    (response.Http_server.status = 400
    && field "message" (json_of response)
       = "projectID must be omitted for global secrets");
  let response =
    set_secret
      {|{"name":"PATH","value":"v","scope":"project","projectID":"proj_nope"}|}
  in
  check "reserved name before unknown project"
    (response.Http_server.status = 400
    && field "message" (json_of response)
       = "Environment variable name is reserved: PATH");
  (* Known and archived projects accept; summary carries no value. *)
  let response =
    set_secret
      {|{"name":"Q64_KEY","value":"v1","scope":"project","projectID":"proj_763"}|}
  in
  check "known project 200" (response.Http_server.status = 200);
  let data =
    match Json.find "data" (json_of response) with
    | Some data -> data
    | None -> Json.Object []
  in
  check "known project summary projectID" (field "projectID" data = "proj_763");
  check "known project summary no value" (Json.find "value" data = None);
  let first_id = field "id" data in
  let response =
    set_secret
      {|{"name":"Q64_KEY","value":"v2","scope":"project","projectID":"proj_763"}|}
  in
  let data =
    match Json.find "data" (json_of response) with
    | Some data -> data
    | None -> Json.Object []
  in
  check "rotate keeps id" (field "id" data = first_id && first_id <> "");
  let response =
    set_secret
      {|{"name":"Q64_ARCH","value":"v","scope":"project","projectID":"proj_arch"}|}
  in
  check "archived project still known" (response.Http_server.status = 200);
  (* Global set unaffected; remove of an unknown-project secret is
     a quiet 204 (original remove checks scope only). *)
  let response =
    set_secret {|{"name":"Q64_GLOBAL","value":"v","scope":"global"}|}
  in
  check "global set 200" (response.Http_server.status = 200);
  let response =
    call "DELETE"
      "/api/experimental/secret?name=Q64_KEY&scope=project&projectID=proj_nope"
      ()
  in
  check "remove unknown project 204" (response.Http_server.status = 204);
  (* No-db state: the project collection is the mirror, so a
     seeded project accepts and an unseeded one is unknown. *)
  let mem_state = Server_gap.make_state ~directory:dir () in
  Server_gap.set_flags mem_state
    (Json.Object [ ("env_secrets", Json.Bool true) ]);
  Server_gap.seed mem_state "project"
    [ Json.Object [ ("id", Json.String "proj_mem") ] ];
  let mem_call body =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "PUT /api/experimental/secret HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler mem_state) request
  in
  let response =
    mem_call
      {|{"name":"Q64_MEM","value":"v","scope":"project","projectID":"proj_mem"}|}
  in
  check "no-db seeded project 200" (response.Http_server.status = 200);
  let response =
    mem_call
      {|{"name":"Q64_MEM","value":"v","scope":"project","projectID":"proj_ghost"}|}
  in
  check "no-db unseeded project 400 unknown"
    (response.Http_server.status = 400
    && field "message" (json_of response) = "Unknown project: proj_ghost");
  (* The serve directory's own project is known even before a
     project row/collection entry exists: the original flag gate
     resolves the request location, activating it (and its project
     row) before set runs. *)
  let serve_state =
    Server_gap.make_state ~directory:dir ~project_id:"proj_serve" ()
  in
  Server_gap.set_flags serve_state
    (Json.Object [ ("env_secrets", Json.Bool true) ]);
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf
           "PUT /api/experimental/secret HTTP/1.1\r\nhost: localhost\r\n\
            content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
           (String.length
              {|{"name":"Q64_SERVE","value":"v","scope":"project","projectID":"proj_serve"}|})
           {|{"name":"Q64_SERVE","value":"v","scope":"project","projectID":"proj_serve"}|})
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  let response =
    Http_server.handle ~handler:(Server_gap.handler serve_state) request
  in
  check "serve project known pre-row" (response.Http_server.status = 200);
  if !failures <> [] then begin
    Printf.printf "par763: %d/%d failed: %s\n" (List.length !failures) !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end;
  Printf.printf "par763: %d checks ok\n" !total
