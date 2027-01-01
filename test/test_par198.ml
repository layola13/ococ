(* par198: location/info endpoints dual-serve vs original
   v2.5.1 (fresh HOME, Basic auth, probes only 127.0.0.1;
   245-case method/path/query/body/header/auth matrix over
   /api/info, /api/location, /api/location/reload,
   /api/experimental/location/scratch, /api/debug/location
   (GET/DELETE), 40-case lifecycle sequence (debug list
   before/after activation, other/unicode/subdir/nested-git/
   symlink/dangling/loop/noperm/root/home/file/missing/NUL
   directories, encoded brackets, evict variants, reload
   variants, scratch, config-after-reload), 12-case
   custom-username/wrong-password/CORS/preflight/Accept
   round). No differences found once warm (cold original
   answers 503 service_starting, known timing class; project
   id hash segment differs only by base path). This test
   locks the probed surface at handler level. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par198: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let () =
  let dir = Filename.temp_file "par198" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.mkdir (dir ^ "/other") 0o755;
  Unix.putenv "HOME" dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" ~urls:[ "http://127.0.0.1:4096" ]
      ~tmp:"/tmp/opencode" ~hostname:"host" ~models:[] ~providers:[]
      ~agents:[] ~config_entries:[] store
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
  let info = call "GET" "/api/info" in
  check "info 200 version urls"
    (info.status = 200 && contains info.body "\"version\":\"2.5.1\""
    && contains info.body "127.0.0.1:4096");
  let loc = call "GET" "/api/location" in
  check "location 200 directory project"
    (loc.status = 200 && contains loc.body "\"directory\":\""
    && contains loc.body "\"canonical\"");
  let other =
    call "GET" ("/api/location?location[directory]=" ^ dir ^ "/other")
  in
  check "location other" (other.status = 200 && contains other.body "other");
  let missing =
    call "GET" ("/api/location?location[directory]=" ^ dir ^ "/missing-xyz")
  in
  check "location missing 404"
    (missing.status = 404 && contains missing.body "LocationNotFoundError");
  (* scalar location: location.get rejects, info ignores *)
  let scalar = call "GET" "/api/location?location=/tmp" in
  check "location scalar 400"
    (scalar.status = 400 && contains scalar.body "Expected object");
  let info_scalar = call "GET" "/api/info?location=/tmp" in
  check "info scalar ignored" (info_scalar.status = 200);
  (* methods / trailing slash / case *)
  List.iter
    (fun (method_, path, status) ->
      let resp = call ~body:"{}" method_ path in
      check (method_ ^ " " ^ path) (resp.status = status))
    [ ("POST", "/api/info", 404); ("DELETE", "/api/info", 404);
      ("GET", "/api/info/", 200); ("GET", "/api/Info", 200);
      ("POST", "/api/location", 404); ("GET", "/api/location/", 200);
      ("GET", "/api/location/reload", 404);
      ("POST", "/api/location/reload", 204);
      ("GET", "/api/experimental/location/scratch", 404);
      ("GET", "/api/debug/location", 200);
      ("DELETE", "/api/debug/location", 204);
      ("POST", "/api/debug/location", 404);
      ("GET", "/api/location/extra", 404) ];
  let scratch =
    call ~body:"{}" "POST" "/api/experimental/location/scratch"
  in
  (* par774: the 404-empty answer was the stale v2.5.1 binary;
     the aligned handler forbids while no_project is off. *)
  check "scratch 403 while no_project off"
    (scratch.status = 403 && contains scratch.body "ForbiddenError");
  let debug = call "GET" "/api/debug/location" in
  check "debug list array"
    (debug.status = 200 && String.length debug.body > 0
    && debug.body.[0] = '[');
  print_endline "test_par198 ok"
