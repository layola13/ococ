(* par196: provider/model/agent/command endpoints dual-serve vs
   original v2.5.1 (fresh HOME, Basic auth, probes only
   127.0.0.1; 129-case matrix: list/get/default, custom
   provider/model/agent/command config + file agent/command,
   disabled provider/agent, hidden agent, methods, case,
   trailing slash, location forms; plus all-route scalar
   location sweep).
   Already matched: list/get/default bodies (custom config
   converged), agent/command file discovery, disabled/hidden
   handling, 404 shapes, methods/HEAD/OPTIONS, location
   directory forms (empty/missing/relative/NUL/repeated).
   Catalog snapshot model set/order and cold location
   activation timing aside (known).
   Diff fixed (par195 residual): a bare scalar location query
   (location=/tmp, location, location={...}) was ignored
   outside integration; the original query schema has
   location as an object on every location-bearing operation
   (provider/model/agent/command, skill, reference, form,
   permission.request, config.get, location.get, mcp,
   plugin, vcs, fs, pty, shell, websearch, artifacts, flag,
   usage, rpc, debug.location.evict) and rejects it 400
   InvalidRequestError kind Query. Params decode wins over
   it (pty/shell/artifacts id patterns); it beats
   missing-query-key (fs.find, plugin.gui) and payload
   errors. Operations without a location query (credential,
   session, project, worktree, config.shells/update,
   location.reload, permission.saved, debug.location get,
   pty.connect, server.info) ignore it, as before.
   Bracket extension (LocationQuery in
   protocol/groups/location.ts: location optional struct,
   directory its only field, optional String): location[] /
   location[0] decode location as an array and fail Expected
   object at ["location"]; location[directory][] /
   location[directory][x] and plain+bracket mixes decode
   directory as an array/object and fail Expected string at
   ["location"]["directory"], on every location-bearing
   operation, after Params and before missing-query-key /
   later-field errors. Repeated plain location[directory]
   stays first-wins; unknown subkeys (workspaceID, bracket or
   not) are excess properties and still pass; operations
   without a location query ignore the bracket forms too. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par196: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let () =
  let dir = Filename.temp_file "par196" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" ~urls:[ "http://127.0.0.1:4096" ]
      ~tmp:"/tmp/opencode" ~hostname:"host"
      ~models:
        [ Json.Object
            [ ("id", Json.String "mymodel");
              ("providerID", Json.String "myprov");
              ("type", Json.String "chat") ] ]
      ~providers:
        [ Json.Object
            [ ("id", Json.String "myprov"); ("name", Json.String "My Prov") ] ]
      ~agents:
        [ Json.Object
            [ ("id", Json.String "build"); ("name", Json.String "Build") ] ]
      ~config_entries:[] store
  in
  let call ?(body = "") method_ path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\n\
              content-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let scalar_rejected method_ path body =
    let resp = call ~body method_ path in
    check
      ("scalar location 400 " ^ path)
      (resp.status = 400
      && contains resp.body "Expected object"
      && contains resp.body "\\\"location\\\""
      && contains resp.body "\"kind\":\"Query\"")
  in
  List.iter
    (fun (method_, path, body) -> scalar_rejected method_ path body)
    [ ("GET", "/api/provider?location=/tmp", "");
      ("GET", "/api/provider/myprov?location", "");
      ("GET", "/api/model?location=%7B%7D", "");
      ("GET", "/api/model/default?location=/tmp", "");
      ("GET", "/api/agent?location=/tmp", "");
      ("GET", "/api/agent/build?location=/tmp", "");
      ("GET", "/api/command?location=/tmp", "");
      ("GET", "/api/skill?location=/tmp", "");
      ("GET", "/api/reference?location=/tmp", "");
      ("GET", "/api/form?location=/tmp", "");
      ("GET", "/api/permission/request?location=/tmp", "");
      ("GET", "/api/config?location=/tmp", "");
      ("GET", "/api/location?location=/tmp", "");
      ("GET", "/api/mcp?location=/tmp", "");
      ("GET", "/api/mcp/resource?location=/tmp", "");
      ("GET", "/api/plugin?location=/tmp", "");
      ("POST", "/api/plugin/check?location=/tmp", "{}");
      ("GET", "/api/vcs?location=/tmp", "");
      ("GET", "/api/vcs/status?location=/tmp", "");
      ("GET", "/api/fs/list?location=/tmp", "");
      ("GET", "/api/fs/find?location=/tmp", "");
      ("GET", "/api/plugin/gui?location=/tmp", "");
      ("GET", "/api/pty?location=/tmp", "");
      ("GET", "/api/pty/pty_abc?location=/tmp", "");
      ("GET", "/api/shell?location=/tmp", "");
      ("GET", "/api/shell/sh_abc?location=/tmp", "");
      ("GET", "/api/websearch/provider?location=/tmp", "");
      ("GET", "/api/experimental/flag?location=/tmp", "");
      ("GET", "/api/experimental/usage/limits?location=/tmp", "");
      ("DELETE", "/api/debug/location?location=/tmp", "");
      ("GET", "/api/experimental/artifacts/art_abc?location=/tmp", "");
      ("GET", "/api/model?location[directory]=/tmp&location=/x", "") ];
  (* params decode wins over scalar location *)
  let pty = call "GET" "/api/pty/x-par196?location=/tmp" in
  check "pty params first"
    (pty.status = 400 && contains pty.body "ptyID"
    && contains pty.body "\"kind\":\"Params\"");
  (* object location and no-location operations still pass *)
  let ok = call "GET" "/api/provider?location[directory]=" in
  check "object location ok" (ok.status = 200);
  List.iter
    (fun path ->
      let resp = call "GET" path in
      check ("scalar ignored " ^ path) (resp.status = 200))
    [ "/api/credential?location=/tmp";
      "/api/config/shell?location=/tmp";
      "/api/permission/saved?location=/tmp";
      "/api/debug/location?location=/tmp";
      "/api/info?location=/tmp";
      "/api/project?location=/tmp" ];
  let reload = call ~body:"{}" "POST" "/api/location/reload?location=/tmp" in
  check "reload scalar ignored" (reload.status = 204);
  (* bracket forms of the generic location layer *)
  let rejected wording path =
    let resp = call "GET" path in
    check
      ("bracket location 400 " ^ path)
      (resp.status = 400 && contains resp.body wording
      && contains resp.body "\"kind\":\"Query\"")
  in
  let object_wording = "Expected object\\n  at [\\\"location\\\"]" in
  let directory_wording =
    "Expected string\\n  at [\\\"location\\\"][\\\"directory\\\"]"
  in
  List.iter
    (fun path -> rejected object_wording path)
    [ "/api/fs/list?location[]=/tmp";
      "/api/model?location[0]=/tmp";
      "/api/vcs?location[]=/tmp";
      "/api/provider?location[1]=/tmp";
      "/api/location?location[]=/tmp";
      "/api/config?location[0]=/tmp";
      (* outer array shape beats the nested directory error *)
      "/api/fs/list?location[]=/tmp&location[directory][]=/tmp";
      (* beats missing query key *)
      "/api/fs/find?location[]=/tmp" ];
  List.iter
    (fun path -> rejected directory_wording path)
    [ "/api/fs/list?location[directory][]=/tmp";
      "/api/model?location[directory][x]=/tmp";
      "/api/vcs?location[directory][0]=/tmp";
      "/api/provider?location[directory]=/tmp&location[directory][]=/etc";
      "/api/location?location[directory][]=/tmp";
      "/api/config?location[directory][x]=/tmp";
      (* encoded brackets decode to the same key *)
      "/api/fs/list?location%5Bdirectory%5D%5B%5D=/tmp";
      (* location field order beats the later path field *)
      "/api/fs/list?location[directory][]=/tmp&path[]=x" ];
  (* params decode still wins over the bracket location error *)
  let pty =
    call "GET" "/api/pty/x-par196?location[directory][]=/tmp"
  in
  check "pty params first bracket"
    (pty.status = 400 && contains pty.body "ptyID"
    && contains pty.body "\"kind\":\"Params\"");
  (* plain, repeated-plain and unknown-subkey forms still pass *)
  List.iter
    (fun path ->
      let resp = call "GET" path in
      check ("bracket location ok " ^ path) (resp.status = 200))
    [ "/api/fs/list?location[directory]=" ^ dir;
      "/api/fs/list?location[directory]=" ^ dir
      ^ "&location[directory]=/etc";
      "/api/fs/list?location[workspaceID]=ws1";
      "/api/fs/list?location[workspaceID][]=ws1";
      "/api/fs/list?location[unknown][x]=1";
      (* no-location operations ignore bracket forms *)
      "/api/project?location[directory][]=/tmp";
      "/api/credential?location[]=/tmp";
      "/api/info?location[directory][x]=/tmp" ];
  print_endline "test_par196 ok"
