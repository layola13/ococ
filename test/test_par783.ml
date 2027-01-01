(* par783: serve experimental.artifacts.list project-domain strip.

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6): core/src/artifact.ts Artifact.list
   filters eq(ArtifactTable.project_id, location.project.id)
   before the session/provider filters, and create stamps the
   row with location.project.id. The gap: ococ's list returned
   every project's artifacts whatever location was named, and
   create stamped the serve directory's project even when the
   request named another location -- so a second project's
   artifacts leaked into the first project's list, and one
   created elsewhere never listed where it was made.
   Failures are collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let () =
  let root = Filename.temp_file "par783" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let other = Filename.concat root "other" in
  Unix.mkdir other 0o755;
  let home = Filename.concat root "home" in
  Unix.mkdir home 0o755;
  let other_project = Project_id.resolve other in
  let state =
    Server_gap.make_state ~directory:home ~project_id:"proj_home783" ()
  in
  Server_gap.set_flags state
    (Json.Object [ ("artifacts", Json.Bool true) ]);
  let item id project updated =
    Json.Object
      [
        ( "info",
          Json.Object
            [
              ("id", Json.String id);
              ("provider", Json.String "local");
              ("title", Json.String id);
              ("entry", Json.String "index.html");
              ("url", Json.String ("/view/" ^ id));
              ( "time",
                Json.Object
                  [
                    ("created", Json.Number "1000");
                    ("updated", Json.Number (string_of_int updated));
                  ] );
            ] );
        ("files", Json.Object []);
        ("projectID", Json.String project);
        ("directory", Json.String home);
      ]
  in
  Server_gap.seed state "artifact"
    [
      item "art_home" "proj_home783" 1000;
      item "art_away" "proj_away783" 3000;
      item "art_other" other_project 2000;
    ];
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-type: \
              application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let ids body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some (Json.Array rows) ->
            List.filter_map
              (fun row ->
                match Json.find "id" row with
                | Some (Json.String id) -> Some id
                | _ -> None)
              rows
        | _ -> [])
    | Error _ -> []
  in
  let r = call "GET" "/api/experimental/artifacts" () in
  check "list home 200" (r.status = 200);
  check "list home only own project" (ids r.body = [ "art_home" ]);
  let r =
    call "GET"
      (Printf.sprintf
         "/api/experimental/artifacts?location[directory]=%s" other)
      ()
  in
  check "list other only its project" (ids r.body = [ "art_other" ]);
  (* Create naming the other location stamps that project, so
     it lists there and not at home. *)
  let r =
    call "POST"
      (Printf.sprintf
         "/api/experimental/artifacts?location[directory]=%s" other)
      ~body:{|{"title":"Made away","files":{"index.html":"<h1>x</h1>"}}|}
      ()
  in
  check "create other 200" (r.status = 200);
  let created_id =
    match Json.parse r.body with
    | Ok json -> (
        match Json.find "data" json with
        | Some data -> (
            match Json.find "id" data with
            | Some (Json.String id) -> id
            | _ -> "")
        | None -> "")
    | Error _ -> ""
  in
  check "create other id" (created_id <> "");
  let r =
    call "GET"
      (Printf.sprintf
         "/api/experimental/artifacts?location[directory]=%s" other)
      ()
  in
  check "created lists where made"
    (List.mem created_id (ids r.body)
    && List.mem "art_other" (ids r.body)
    && not (List.mem "art_home" (ids r.body)));
  let r = call "GET" "/api/experimental/artifacts" () in
  check "created does not leak home"
    (ids r.body = [ "art_home" ]);
  if !failures <> [] then begin
    Printf.eprintf "test_par783: %d/%d failed\n"
      (List.length !failures) !total;
    List.iter
      (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par783 ok (%d checks)\n" !total
