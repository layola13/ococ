(* par775: serve scratch session projectID.
   Original (read-only text, ~/workspace/opencode):
   core/src/project.ts Project.resolve checks the scratch shape
   before any git/directory resolution -- when the resolved
   directory's dirname is <global.data>/scratch and its basename
   is a uuid4, the project id is scratch-<uuid> with
   canonical = the directory itself, regardless of the
   no_project flag (previously created sessions must still
   resolve when it is off). project/sql.ts visibleProject
   excludes scratch-% rows from project.list/update, and
   Project.activate is a no-op for scratch ids.
   server/test/scratch.test.ts walks the journey: scratch
   location -> POST /api/session {location} answers
   data.projectID starting scratch-, location echoing the
   scratch directory; a second scratch session is independent;
   neither appears in /api/project?archived=true; moving the
   first session to a real directory re-resolves projectID
   away from scratch- and lists the target project, while the
   second session keeps its scratch location.
   The true gap: ococ Project_id.resolve has no scratch case,
   so a scratch session carried the directory-hash id (or the
   serve project id when the scratch dir sits under the serve
   directory), location.get reported the hash, and activation
   could persist a visible hash-id project row for the scratch
   directory.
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

let mkdir_p dir =
  let rec go path =
    if path <> "/" && path <> "." && path <> ""
       && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      Unix.mkdir path 0o755
    end
  in
  go dir

let () =
  let root = Filename.temp_file "par775" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  (* Align the two data-dir sources ococ has: Platform.Paths
     data ($XDG_DATA_HOME/opencode, the original global.data)
     and Server_gap.data_dir (dirname of the attached db). *)
  let xdg = Filename.concat root "xdg" in
  let data = Filename.concat xdg "opencode" in
  mkdir_p data;
  Unix.putenv "XDG_DATA_HOME" xdg;
  let db =
    match Sqlite_store.open_store (Filename.concat data "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  (* Serve directory is an ancestor of the scratch root, so the
     same-project prefix shortcut must not swallow scratch. *)
  Server_gap.default_state.Server_gap.directory <- root;
  Server_gap.default_state.Server_gap.project_id <- "proj_775";
  Server_gap.attach_db Server_gap.default_state db;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:root ~project_id:"proj_775"
      ~version:"2.6.6" store
  in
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
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let set_flag enabled =
    Server_gap.set_flags Server_gap.default_state
      (Json.Object [ ("no_project", Json.Bool enabled) ])
  in
  let json_of body =
    match Json.parse body with Ok value -> Some value | Error _ -> None
  in
  let field body name =
    match json_of body with
    | Some value -> (
        match Json.find name value with
        | Some (Json.String text) -> Some text
        | _ -> None)
    | None -> None
  in
  let data_field body name =
    match json_of body with
    | Some value -> (
        match Json.find "data" value with
        | Some data -> (
            match Json.find name data with
            | Some (Json.String text) -> Some text
            | _ -> None)
        | None -> None)
    | None -> None
  in
  let data_location_directory body =
    match json_of body with
    | Some value -> (
        match Json.find "data" value with
        | Some data -> (
            match Json.find "location" data with
            | Some location -> (
                match Json.find "directory" location with
                | Some (Json.String text) -> Some text
                | _ -> None)
            | None -> None)
        | None -> None)
    | None -> None
  in
  let create_scratch_session () =
    let r = call "POST" "/api/experimental/location/scratch" () in
    let directory = field r.body "directory" in
    let session =
      match directory with
      | Some directory ->
          call "POST" "/api/session"
            ~body:
              (Json.to_string
                 (Json.Object
                    [
                      ( "location",
                        Json.Object
                          [ ("directory", Json.String directory) ] );
                    ]))
            ()
      | None -> r
    in
    (directory, session)
  in
  set_flag true;
  let first_dir, first = create_scratch_session () in
  let first_id = data_field first.body "id" in
  let first_project = data_field first.body "projectID" in
  check
    (Printf.sprintf "scratch session create 200 (got %d %s)" first.status
       first.body)
    (first.status = 200 && first_id <> None);
  check
    (Printf.sprintf "scratch projectID is scratch-<uuid> (got %s)"
       (Option.value first_project ~default:"<none>"))
    (match (first_dir, first_project) with
     | Some directory, Some project ->
         project = "scratch-" ^ Filename.basename directory
     | _ -> false);
  check "scratch location echoes, no subpath"
    (data_location_directory first.body = first_dir
     && not (contains first.body "\"subpath\""));
  let second_dir, second = create_scratch_session () in
  let second_id = data_field second.body "id" in
  let second_project = data_field second.body "projectID" in
  check "second scratch independent projectID"
    (second.status = 200 && second_dir <> first_dir
     && second_project <> first_project
     && match (second_dir, second_project) with
        | Some directory, Some project ->
            project = "scratch-" ^ Filename.basename directory
        | _ -> false);
  (* Excess keys never reach the row: a client-sent projectID is
     not a create field, location.workspaceID is excess. *)
  let excess =
    match second_dir with
    | Some directory ->
        call "POST" "/api/session"
          ~body:
            (Json.to_string
               (Json.Object
                  [
                    ("projectID", Json.String "bogus");
                    ( "location",
                      Json.Object
                        [
                          ("directory", Json.String directory);
                          ("workspaceID", Json.String "ws_bogus");
                          ("extra", Json.Number "1");
                        ] );
                  ]))
          ()
    | None -> second
  in
  check "excess projectID/workspaceID stripped, scratch id kept"
    (excess.status = 200
     && data_field excess.body "projectID" = second_project
     && not (contains excess.body "bogus"));
  (* Child inherits the parent scratch project. *)
  let child =
    match second_id with
    | Some parent ->
        call "POST" "/api/session"
          ~body:
            (Json.to_string
               (Json.Object [ ("parentID", Json.String parent) ]))
          ()
    | None -> second
  in
  check "child inherits scratch projectID"
    (child.status = 200
     && data_field child.body "projectID" = second_project
     && data_location_directory child.body = second_dir);
  (* GET echoes the stored scratch projectID. *)
  let fetched =
    match first_id with
    | Some id -> call "GET" ("/api/session/" ^ id) ()
    | None -> first
  in
  check "session get echoes scratch projectID"
    (fetched.status = 200
     && data_field fetched.body "projectID" = first_project
     && data_location_directory fetched.body = first_dir);
  (* location.get resolves the scratch project, canonical=self. *)
  let location =
    match first_dir with
    | Some directory ->
        call "GET" ("/api/location?location[directory]=" ^ directory) ()
    | None -> first
  in
  let location_project_id =
    match json_of location.body with
    | Some value -> (
        match Json.find "project" value with
        | Some project -> (
            match Json.find "id" project with
            | Some (Json.String text) -> Some text
            | _ -> None)
        | None -> None)
    | None -> None
  in
  let location_canonical =
    match json_of location.body with
    | Some value -> (
        match Json.find "project" value with
        | Some project -> (
            match Json.find "canonical" project with
            | Some (Json.String text) -> Some text
            | _ -> None)
        | None -> None)
    | None -> None
  in
  check
    (Printf.sprintf "location.get scratch project (got %d %s)"
       location.status location.body)
    (location.status = 200 && location_project_id = first_project
     && location_canonical = first_dir);
  (* Neither scratch project lists, even archived=true, after the
     location activation above persisted its project row. *)
  let projects = call "GET" "/api/project?archived=true" () in
  check
    (Printf.sprintf "project list excludes scratch (got %d %s)"
       projects.status projects.body)
    (projects.status = 200
     && (match first_project with
         | Some project -> not (contains projects.body project)
         | None -> false)
     && match second_project with
        | Some project -> not (contains projects.body project)
        | None -> false);
  (* Flag off: a previously created scratch location still
     resolves to its scratch project on session create. *)
  set_flag false;
  let after_off =
    match second_dir with
    | Some directory ->
        call "POST" "/api/session"
          ~body:
            (Json.to_string
               (Json.Object
                  [
                    ( "location",
                      Json.Object
                        [ ("directory", Json.String directory) ] );
                  ]))
          ()
    | None -> second
  in
  check "flag off scratch session still scratch projectID"
    (after_off.status = 200
     && data_field after_off.body "projectID" = second_project);
  (* Move the first session to a real directory: projectID
     re-resolves away from scratch-, target lists as a project,
     the second session is untouched. *)
  let target = Filename.concat root "target" in
  Unix.mkdir target 0o755;
  let moved =
    match first_id with
    | Some id ->
        call "POST" ("/api/session/" ^ id ^ "/move")
          ~body:
            (Json.to_string
               (Json.Object [ ("directory", Json.String target) ]))
          ()
    | None -> first
  in
  check
    (Printf.sprintf "move scratch session 204 (got %d %s)" moved.status
       moved.body)
    (moved.status = 204);
  let after_move =
    match first_id with
    | Some id -> call "GET" ("/api/session/" ^ id) ()
    | None -> first
  in
  check "moved session projectID re-resolved, location target"
    (after_move.status = 200
     && data_location_directory after_move.body = Some target
     && match data_field after_move.body "projectID" with
        | Some project ->
            project <> Option.value first_project ~default:""
            && not (String.starts_with ~prefix:"scratch-" project)
        | None -> false);
  let second_after =
    match second_id with
    | Some id -> call "GET" ("/api/session/" ^ id) ()
    | None -> second
  in
  check "second session untouched by move"
    (second_after.status = 200
     && data_field second_after.body "projectID" = second_project
     && data_location_directory second_after.body = second_dir);
  let projects = call "GET" "/api/project" () in
  check "target project listed after move"
    (projects.status = 200 && contains projects.body target);
  (* Moving into a scratch directory resolves scratch- too. *)
  let move_back =
    match (first_id, first_dir) with
    | Some id, Some directory ->
        call "POST" ("/api/session/" ^ id ^ "/move")
          ~body:
            (Json.to_string
               (Json.Object [ ("directory", Json.String directory) ]))
          ()
    | _ -> first
  in
  let back =
    match first_id with
    | Some id -> call "GET" ("/api/session/" ^ id) ()
    | None -> first
  in
  check "move into scratch resolves scratch projectID"
    (move_back.status = 204 && back.status = 200
     && data_field back.body "projectID" = first_project);
  (* Negatives: uuid4 elsewhere, non-uuid under scratch root,
     and a nested directory under a scratch folder are not
     scratch projects. *)
  let elsewhere_uuid =
    Filename.concat target "123e4567-e89b-42d3-a456-426614174000"
  in
  Unix.mkdir elsewhere_uuid 0o755;
  let not_uuid = Filename.concat (Filename.concat data "scratch") "plain" in
  Unix.mkdir not_uuid 0o755;
  let nested =
    match second_dir with
    | Some directory -> Filename.concat directory "sub"
    | None -> target
  in
  Unix.mkdir nested 0o755;
  let session_at directory =
    call "POST" "/api/session"
      ~body:
        (Json.to_string
           (Json.Object
              [
                ( "location",
                  Json.Object [ ("directory", Json.String directory) ] );
              ]))
      ()
  in
  let r = session_at elsewhere_uuid in
  check "uuid4 outside scratch root is not scratch project"
    (r.status = 200
     && match data_field r.body "projectID" with
        | Some project -> not (String.starts_with ~prefix:"scratch-" project)
        | None -> false);
  let r = session_at not_uuid in
  check "non-uuid under scratch root is not scratch project"
    (r.status = 200
     && match data_field r.body "projectID" with
        | Some project -> not (String.starts_with ~prefix:"scratch-" project)
        | None -> false);
  let r = session_at nested in
  check "nested under scratch folder is not scratch project"
    (r.status = 200
     && match data_field r.body "projectID" with
        | Some project -> not (String.starts_with ~prefix:"scratch-" project)
        | None -> false);
  if !failures <> [] then begin
    Printf.eprintf "test_par775: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par775 ok (%d checks)\n" !total
