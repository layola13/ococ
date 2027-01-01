(* par786: serve experimental.artifacts.view project-domain
   strip (requireRecord), the q86 residual.

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6): handlers/artifact.ts view resolves the
   location like get/remove (explicit directory wins, else
   Artifact.locate into the artifact's own project), the bare
   /view redirect first calls artifacts.info, and the file read
   goes through readLocalFile; both info and readLocalFile call
   requireRecord (id AND project_id = location.project.id)
   before the provider and file checks. So naming another
   project's directory answers ArtifactNotFoundError 404
   exactly like a missing id -- no redirect, no provider
   complaint, no file -- while a bare view locates its own
   project and serves. The gap: ococ's view matched on id
   alone (find), so an explicit cross-project directory still
   read the file. Failures are collected so the red count
   shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par786" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let home = Filename.concat root "home" in
  Unix.mkdir home 0o755;
  let other = Filename.concat root "other" in
  Unix.mkdir other 0o755;
  let other_project = Project_id.resolve other in
  let state =
    Server_gap.make_state ~directory:home ~project_id:"proj_home786" ()
  in
  Server_gap.set_flags state
    (Json.Object [ ("artifacts", Json.Bool true) ]);
  let item id provider project directory =
    Json.Object
      [
        ( "info",
          Json.Object
            [
              ("id", Json.String id);
              ("provider", Json.String provider);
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
      item "art_view786" "local" other_project other;
      item "art_home786" "local" "proj_home786" home;
      item "art_remote786" "remote786" other_project other;
    ];
  let call ?(headers = "") path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\n%scontent-length: \
              0\r\n\r\n"
             path headers)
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
  let at directory path =
    Printf.sprintf "%s?location[directory]=%s" path directory
  in
  let view id = "/api/experimental/artifacts/" ^ id ^ "/view/" in
  let check_not_found name id (r : Http_server.response) =
    check (name ^ " 404") (r.status = 404);
    check (name ^ " tag")
      (field "_tag" (parse r.body) = "ArtifactNotFoundError");
    check (name ^ " artifactID") (field "artifactID" (parse r.body) = id);
    check (name ^ " message")
      (field "message" (parse r.body) = "Artifact not found: " ^ id)
  in
  (* Same project, explicit directory: file served. *)
  let r = call (at other (view "art_view786")) in
  check "view same project 200" (r.status = 200);
  check "view same project body" (r.body = "<h1>x</h1>");
  (* Cross project via explicit directory: 404 like missing. *)
  let r = call (at home (view "art_view786")) in
  check_not_found "view cross" "art_view786" r;
  let r =
    call (view "art_view786")
      ~headers:(Printf.sprintf "x-opencode-directory: %s\r\n" home)
  in
  check "view cross header 404" (r.status = 404);
  (* Bare view locates the artifact's own directory: still 200. *)
  let r = call (view "art_view786") in
  check "view bare locates own project 200" (r.status = 200);
  check "view bare body" (r.body = "<h1>x</h1>");
  (* Redirect leg runs info/requireRecord first: cross is 404,
     same-project and bare still 308. *)
  let r = call (at home "/api/experimental/artifacts/art_view786/view") in
  check_not_found "view redirect cross" "art_view786" r;
  let r = call (at other "/api/experimental/artifacts/art_view786/view") in
  check "view redirect same project 308" (r.status = 308);
  let r = call "/api/experimental/artifacts/art_view786/view" in
  check "view redirect bare 308" (r.status = 308);
  (* Home artifact from the other side is cross too. *)
  let r = call (at other (view "art_home786")) in
  check "view home from other 404" (r.status = 404);
  let r = call (view "art_home786") in
  check "view home bare 200" (r.status = 200);
  (* requireRecord precedes the provider check: cross non-local
     is 404, same-project non-local keeps the invalid error. *)
  let r = call (at home (view "art_remote786")) in
  check_not_found "view cross remote" "art_remote786" r;
  let r = call (at other (view "art_remote786")) in
  check "view same remote invalid" (r.status <> 200 && r.status <> 404);
  (* requireRecord precedes the file check too. *)
  let r = call (at home (view "art_view786" ^ "missing.js")) in
  check_not_found "view cross missing file" "art_view786" r;
  let r = call (at other (view "art_view786" ^ "missing.js")) in
  check "view same missing file 404" (r.status = 404);
  check "view same missing file tag"
    (field "_tag" (parse r.body) = "FileNotFoundError");
  (* Missing id: same 404 shape, explicit or bare. *)
  let r = call (at home (view "art_ghost786")) in
  check_not_found "view missing" "art_ghost786" r;
  let r = call (view "art_ghost786") in
  check "view missing bare 404" (r.status = 404);
  if !failures <> [] then begin
    Printf.eprintf "test_par786: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par786 ok (%d checks)\n" !total
