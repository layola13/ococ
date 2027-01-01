(* par785: serve experimental.artifacts get/update/delete
   project-domain strip (requireRecord).

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6): core/src/artifact.ts requireRecord selects
   where id = ? AND project_id = location.project.id, failing
   Artifact.NotFoundError {artifactID, message
   "Artifact not found: <id>"}; handlers/artifact.ts mapCommon
   maps it to protocol ArtifactNotFoundError, httpApiStatus 404.
   get/update/remove (and info/readLocalFile) all go through
   requireRecord, so a cross-project id answers exactly like a
   missing one. The location domain comes from
   handlers/artifact.ts resolveLocation: an explicit directory
   (location[directory] query or x-opencode-directory header)
   wins; else update's sessionID location; else
   Artifact.locate(directory by id), so a bare get/update/delete
   resolves into the artifact's own project and succeeds.
   The gap: ococ's find matched on id alone, so naming another
   project's directory (or a session in another project on
   update) still read, rewrote, and deleted the record.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par785" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let home = Filename.concat root "home" in
  Unix.mkdir home 0o755;
  let other = Filename.concat root "other" in
  Unix.mkdir other 0o755;
  let other_project = Project_id.resolve other in
  let state =
    Server_gap.make_state ~directory:home ~project_id:"proj_home785" ()
  in
  Server_gap.set_flags state
    (Json.Object [ ("artifacts", Json.Bool true) ]);
  Server_gap.set_automation_session_lookup state (fun id ->
      if id = "ses_home785" then Some ("proj_home785", home, None)
      else if id = "ses_away785" then Some (other_project, other, None)
      else None);
  let item id project directory =
    Json.Object
      [
        ( "info",
          Json.Object
            [
              ("id", Json.String id);
              ("provider", Json.String "local");
              ("title", Json.String ("Title " ^ id));
              ("entry", Json.String "index.html");
              ("url", Json.String ("/view/" ^ id));
              ( "time",
                Json.Object
                  [
                    ("created", Json.Number "1000");
                    ("updated", Json.Number "1000");
                  ] );
            ] );
        ( "files",
          Json.Object [ ("index.html", Json.String "<h1>x</h1>") ] );
        ("projectID", Json.String project);
        ("directory", Json.String directory);
      ]
  in
  Server_gap.seed state "artifact"
    [
      item "art_get785" other_project other;
      item "art_upd785" other_project other;
      item "art_del785" other_project other;
      item "art_home785" "proj_home785" home;
    ];
  let call ?(headers = "") method_ path ?(body = "") () =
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
  let title_of body =
    match Json.find "data" (parse body) with
    | Some data -> (
        match Json.find "info" data with
        | Some info -> field "title" info
        | None -> field "title" data)
    | None -> ""
  in
  let at directory path =
    Printf.sprintf "%s?location[directory]=%s" path directory
  in
  let check_not_found name id (r : Http_server.response) =
    check (name ^ " 404") (r.status = 404);
    check (name ^ " tag")
      (field "_tag" (parse r.body) = "ArtifactNotFoundError");
    check (name ^ " artifactID") (field "artifactID" (parse r.body) = id);
    check (name ^ " message")
      (field "message" (parse r.body) = "Artifact not found: " ^ id)
  in
  (* Same project, explicit directory: unchanged. *)
  let r = call "GET" (at other "/api/experimental/artifacts/art_get785") () in
  check "get same project 200" (r.status = 200);
  check "get same project title" (title_of r.body = "Title art_get785");
  (* Cross project via explicit directory: 404 like missing. *)
  let r = call "GET" (at home "/api/experimental/artifacts/art_get785") () in
  check_not_found "get cross" "art_get785" r;
  let r =
    call "GET" "/api/experimental/artifacts/art_get785"
      ~headers:(Printf.sprintf "x-opencode-directory: %s\r\n" home) ()
  in
  check "get cross header 404" (r.status = 404);
  (* Bare get locates the artifact's own directory: still 200. *)
  let r = call "GET" "/api/experimental/artifacts/art_get785" () in
  check "get bare locates own project 200" (r.status = 200);
  (* Cross update refused, record untouched. *)
  let body =
    {|{"title":"Hacked","files":{"index.html":"<h1>y</h1>"}}|}
  in
  let r =
    call "PATCH" (at home "/api/experimental/artifacts/art_upd785") ~body ()
  in
  check_not_found "update cross" "art_upd785" r;
  let r = call "GET" (at other "/api/experimental/artifacts/art_upd785") () in
  check "update cross title kept" (title_of r.body = "Title art_upd785");
  (* Update naming a session in another project (no explicit
     directory) resolves into that session's location: 404. *)
  let r =
    call "PATCH" "/api/experimental/artifacts/art_upd785"
      ~body:
        {|{"title":"Hacked","files":{"index.html":"<h1>y</h1>"},"sessionID":"ses_home785"}|}
      ()
  in
  check "update cross session 404" (r.status = 404);
  check "update cross session tag"
    (field "_tag" (parse r.body) = "ArtifactNotFoundError");
  let r = call "GET" (at other "/api/experimental/artifacts/art_upd785") () in
  check "update cross session title kept"
    (title_of r.body = "Title art_upd785");
  (* Same-project update, explicit and via own session. *)
  let r =
    call "PATCH" (at other "/api/experimental/artifacts/art_upd785") ~body ()
  in
  check "update same project 200" (r.status = 200);
  let r =
    call "PATCH" "/api/experimental/artifacts/art_upd785"
      ~body:
        {|{"title":"Own session","files":{"index.html":"<h1>z</h1>"},"sessionID":"ses_away785"}|}
      ()
  in
  check "update own session 200" (r.status = 200);
  (* Bare update locates its own project too. *)
  let r = call "PATCH" "/api/experimental/artifacts/art_upd785" ~body () in
  check "update bare 200" (r.status = 200);
  (* Cross delete refused, record kept; same-project deletes. *)
  let r =
    call "DELETE" (at home "/api/experimental/artifacts/art_del785") ()
  in
  check_not_found "delete cross" "art_del785" r;
  let r = call "GET" (at other "/api/experimental/artifacts/art_del785") () in
  check "delete cross record kept" (r.status = 200);
  let r =
    call "DELETE" (at other "/api/experimental/artifacts/art_del785") ()
  in
  check "delete same project 204" (r.status = 204);
  (* Home artifact from the other side is cross too. *)
  let r =
    call "GET" (at other "/api/experimental/artifacts/art_home785") ()
  in
  check "get home from other 404" (r.status = 404);
  let r = call "GET" "/api/experimental/artifacts/art_home785" () in
  check "get home bare 200" (r.status = 200);
  (* Missing id: same 404 shape, explicit or bare. *)
  let r =
    call "GET" (at home "/api/experimental/artifacts/art_ghost785") ()
  in
  check_not_found "get missing" "art_ghost785" r;
  let r = call "DELETE" "/api/experimental/artifacts/art_ghost785" () in
  check "delete missing 404" (r.status = 404);
  if !failures <> [] then begin
    Printf.eprintf "test_par785: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par785 ok (%d checks)\n" !total
