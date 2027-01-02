(* par121: project/worktree dual-serve vs original v2.5.1
   (fresh HOME, git project, session-created row):
   - project.list/update/worktree list/create/remove/refresh
     shapes mostly matched already.
   - Diffs fixed: project.update 404'd every real id (list was
     synthesized from opened locations, update looked in an empty
     collection) and project.list ignored DB metadata/archived;
     now both read/write ProjectTable like project.ts (name/icon
     override+color only, url ignored, empty clears, commands.start,
     canonical, time_updated bump, project.updated event without
     location). Relative canonical is the original's 500
     UnknownError+ref. Dup archived query 400s, dup worktree
     projectID says Expected Project.ID, commands.start and
     icon.override are payload-validated, and WorktreeError carries
     _tag plus forceRequired:null when absent. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par121: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let request_of method_ path ?(body = "") () =
  match
    Http_server.parse_request
      (Printf.sprintf
         "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: %d\r\n\r\n%s"
         method_ path (String.length body) body)
  with
  | Ok request -> request
  | Error message -> failwith message

let () =
  let dir = Filename.temp_file "par121" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let db =
    match Sqlite_store.open_store (Filename.concat dir "test.db") with
    | Ok db -> db
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  let exec sql =
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, vcs, sandboxes, \
        time_created, time_updated, time_active) VALUES \
        ('proj_1', %s, 'git', '[]', 100, 100, 100);"
       (Sqlite_store.sql_text dir));
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, vcs, sandboxes, \
        time_created, time_updated, time_active, time_archived) \
        VALUES ('proj_old', %s, 'git', '[]', 50, 50, 50, 60);"
       (Sqlite_store.sql_text dir));
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, sandboxes, time_created, \
        time_updated, time_active) VALUES ('scratch-x', %s, '[]', \
        70, 70, 70);"
       (Sqlite_store.sql_text dir));
  Server_gap.attach_db Server_gap.default_state db;
  Server_gap.default_state.Server_gap.project_id <- "proj_1";
  Server_gap.default_state.Server_gap.directory <- dir;
  ignore (Server_gap.drain_events Server_gap.default_state);
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let call method_ path ?(body = "") () =
    Http_server.handle ~handler:(Server_events.handler ctx producer)
      (request_of method_ path ~body ())
  in
  (* list: archived excluded by default, scratch hidden *)
  let response = call "GET" "/api/project" () in
  check "list status" (response.status = 200);
  check "list has proj_1" (contains response.body "\"id\":\"proj_1\"");
  check "list excludes archived"
    (not (contains response.body "proj_old"));
  check "list excludes scratch"
    (not (contains response.body "scratch-x"));
  let response = call "GET" "/api/project?archived=true" () in
  check "list archived=true includes"
    (contains response.body "proj_old");
  check "list archived=true time"
    (contains response.body "\"archived\":60");
  let response =
    call "GET" "/api/project?archived=true&archived=false" ()
  in
  check "dup archived 400" (response.status = 400);
  check "dup archived wording"
    (contains response.body "Expected \\\"true\\\" | \\\"false\\\"");
  (* archived query decode (q93): BooleanFromString is the only
     field (protocol/groups/project.ts), so a repeated or bracket
     key decodes as an array/object and fails like a bad value;
     legal and unknown forms still list. Counted so a red run
     reports how many cases diverge, not just the first. *)
  let archived_failures = ref [] in
  let archived_case label path expect_status =
    let response = call "GET" path () in
    let wording_ok =
      expect_status <> 400
      || (contains response.body "Expected \\\"true\\\" | \\\"false\\\""
          && contains response.body "at [\\\"archived\\\"]")
    in
    if response.status <> expect_status || not wording_ok then
      archived_failures :=
        Printf.sprintf "%s (got %d, want %d)" label response.status
          expect_status
        :: !archived_failures
  in
  List.iter
    (fun (label, path) -> archived_case label path 400)
    [
      ("bracket", "/api/project?archived[]=true");
      ("bracket0", "/api/project?archived[0]=true");
      ("bracketfoo", "/api/project?archived[foo]=true");
      ("encoded bracket", "/api/project?archived%5B%5D=true");
      ("nested bracket", "/api/project?archived[a][b]=true");
      ( "repeated bracket",
        "/api/project?archived[]=true&archived[]=false" );
      ("plain+bracket", "/api/project?archived=true&archived[]=false");
      ("bracket+plain", "/api/project?archived[]=true&archived=false");
      ("bad", "/api/project?archived=yes");
      ("empty", "/api/project?archived=");
      ("no value", "/api/project?archived");
      ("uppercase", "/api/project?archived=TRUE");
      ("numeric", "/api/project?archived=1");
    ];
  List.iter
    (fun (label, path) -> archived_case label path 200)
    [
      ("unknown", "/api/project?unknown=1");
      ("unknown bracket", "/api/project?unknown[]=1");
      ("true+unknown", "/api/project?archived=true&unknown=1");
    ];
  check
    (Printf.sprintf "archived decode cases (%d red: %s)"
       (List.length !archived_failures)
       (String.concat ", " (List.rev !archived_failures)))
    (!archived_failures = []);
  let response = call "GET" "/api/project?archived=false" () in
  check "archived=false 200" (response.status = 200);
  check "archived=false excludes"
    (not (contains response.body "proj_old"));
  (* update real id: name/icon/commands, url ignored *)
  let response =
    call "PATCH" "/api/project/proj_1"
      ~body:
        {|{"name":"renamed","icon":{"url":"https://x/y.png","color":"red"},"commands":{"start":"echo hi"},"bogus":1}|}
      ()
  in
  check "update status" (response.status = 200);
  check "update name" (contains response.body "\"name\":\"renamed\"");
  check "update icon color only"
    (contains response.body "\"icon\":{\"color\":\"red\"}");
  check "update commands"
    (contains response.body "\"commands\":{\"start\":\"echo hi\"}");
  check "update ignores unknown"
    (not (contains response.body "bogus"));
  let events = Server_gap.drain_events Server_gap.default_state in
  check "project.updated event"
    (List.exists
       (fun (type_, data) ->
         type_ = "project.updated"
         && contains (Json.to_string data) "\"name\":\"renamed\"")
       events);
  (* list reflects the update *)
  let response = call "GET" "/api/project" () in
  check "list after update" (contains response.body "renamed");
  (* empty name/commands clear *)
  let response =
    call "PATCH" "/api/project/proj_1"
      ~body:{|{"name":"","commands":{"start":""}}|} ()
  in
  check "clear status" (response.status = 200);
  check "name cleared" (not (contains response.body "\"name\""));
  check "commands cleared"
    (not (contains response.body "\"commands\""));
  ignore (Server_gap.drain_events Server_gap.default_state);
  (* icon override stored, url still ignored *)
  let response =
    call "PATCH" "/api/project/proj_1"
      ~body:{|{"icon":{"override":"data:x","url":"https://x"}}|} ()
  in
  check "icon override"
    (contains response.body "\"override\":\"data:x\"");
  ignore (Server_gap.drain_events Server_gap.default_state);
  (* validation *)
  let response =
    call "PATCH" "/api/project/proj_1"
      ~body:{|{"commands":{"start":123}}|} ()
  in
  check "commands bad type 400" (response.status = 400);
  check "commands bad type wording"
    (contains response.body "[\\\"commands\\\"][\\\"start\\\"]");
  let response =
    call "PATCH" "/api/project/proj_1"
      ~body:{|{"icon":{"override":123}}|} ()
  in
  check "icon override bad type 400" (response.status = 400);
  (* relative canonical: original 500 UnknownError + ref *)
  let response =
    call "PATCH" "/api/project/proj_1"
      ~body:{|{"canonical":"relative/path"}|} ()
  in
  check "relative canonical 500" (response.status = 500);
  check "relative canonical tag"
    (contains response.body "\"_tag\":\"UnknownError\"");
  check "relative canonical ref" (contains response.body "\"ref\":\"err_");
  (* unknown id with relative canonical: the AbsolutePath decode
     dies before the row lookup, so 500 like the original
     (par183; this assertion previously encoded the wrong 404) *)
  let response =
    call "PATCH" "/api/project/nope"
      ~body:{|{"canonical":"relative/path"}|} ()
  in
  check "unknown id relative canonical 500" (response.status = 500);
  check "unknown id relative canonical tag"
    (contains response.body "\"_tag\":\"UnknownError\"");
  (* worktree dup projectID wording *)
  let response =
    call "GET" "/api/worktree?projectID=a&projectID=b" ()
  in
  check "worktree dup 400" (response.status = 400);
  check "worktree dup wording"
    (contains response.body "Expected Project.ID");
  (* WorktreeError envelope *)
  let json =
    Worktree.error_to_json (Worktree.Invalid_directory "/tmp/x")
    |> Json.to_string
  in
  check "worktree error tag"
    (contains json "\"_tag\":\"WorktreeError\"");
  check "worktree error forceRequired null"
    (contains json "\"forceRequired\":null");
  print_endline "par121 ok"
