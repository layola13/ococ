(* serve worktree.list / permission.saved.list query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/worktree.ts worktree.list query Struct
   { projectID: Project.ID } (required);
   protocol/src/groups/permission.ts permission.saved.list query
   Struct { projectID: Project.ID optional }.
   A scalar projectID given repeated or bracket keys
   (projectID[]=, projectID[0]=, projectID[foo]=, plain+bracket
   mixes, percent-encoded brackets) decodes as an array/object
   and fails Expected Project.ID at ["projectID"] (kind Query)
   -- the repeated form is already pinned (par121 worktree,
   par150 saved). A wholly absent projectID on worktree.list
   still fails Missing key; bracket-only is a present-but-wrong
   shape, not missing. Unknown keys are ignored.
   Failures are collected so the red-probe count is visible. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let () =
  let dir = Filename.temp_file "serveq8" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let expect name path status needle =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && contains r.body needle)
  in
  let q_project = {|Expected Project.ID\n  at [\"projectID\"]|} in
  let q_kind = {|"kind":"Query"|} in
  (* worktree.list: legal forms reach the handler *)
  expect "worktree projectID" "/api/worktree?projectID=proj_1" 200 "data";
  expect "worktree unknown key ignored"
    "/api/worktree?bogus[]=1&projectID=proj_1" 200 "data";
  expect "worktree missing projectID" "/api/worktree" 400
    {|Missing key\n  at [\"projectID\"]|};
  (* worktree.list: repeated / bracket projectID fails decode *)
  List.iter
    (fun (name, query) ->
      expect ("worktree " ^ name) ("/api/worktree?" ^ query) 400 q_project;
      expect ("worktree " ^ name ^ " kind") ("/api/worktree?" ^ query) 400
        q_kind)
    [
      ("dup", "projectID=a&projectID=b");
      ("bracket empty", "projectID[]=proj_1");
      ("bracket index", "projectID[0]=proj_1");
      ("bracket key", "projectID[foo]=proj_1");
      ("plain+bracket", "projectID=proj_1&projectID[]=x");
      ("bracket+plain", "projectID[]=x&projectID=proj_1");
      ("encoded bracket", "projectID%5B%5D=proj_1");
    ];
  (* permission.saved.list: legal forms reach the handler *)
  expect "saved no query" "/api/permission/saved" 200 "data";
  expect "saved projectID" "/api/permission/saved?projectID=proj_1" 200
    "data";
  expect "saved unknown key ignored"
    "/api/permission/saved?bogus[]=1" 200 "data";
  (* permission.saved.list: repeated / bracket projectID fails *)
  List.iter
    (fun (name, query) ->
      expect ("saved " ^ name)
        ("/api/permission/saved?" ^ query)
        400 q_project;
      expect ("saved " ^ name ^ " kind")
        ("/api/permission/saved?" ^ query)
        400 q_kind)
    [
      ("dup", "projectID=a&projectID=b");
      ("bracket empty", "projectID[]=proj_1");
      ("bracket index", "projectID[0]=proj_1");
      ("bracket key", "projectID[foo]=proj_1");
      ("plain+bracket", "projectID=proj_1&projectID[]=x");
      ("bracket+plain", "projectID[]=x&projectID=proj_1");
      ("encoded bracket", "projectID%5B%5D=proj_1");
    ];
  if !failures <> [] then begin
    Printf.eprintf "serve_projectid_query: %d/%d FAILED:\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  - %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "serve_projectid_query: %d/%d ok\n" !total !total
