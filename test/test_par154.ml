(* par154: file/find/vcs dual-serve vs original v2.5.1
   (fresh HOME, Basic auth, git project, 122+54 cases,
   127.0.0.1 probes only):
   - Already matched: fs.list/read/find, fs.write/watch,
     vcs get/base/status/branch/diff/init matrices (methods,
     trailing slash, noauth, bad/file/missing location, plain
     directory, payload/content-type, traversal/encoding).
   - Diff fixed: fs.find with a duplicated limit query and
     experimental fs.write with a duplicated path query
     answered 200; the original decodes the query and answers
     400 Expected string at ["limit"] / ["path"] (kind Query).
   - Diff fixed: vcs.diff with a duplicated mode query
     answered 200; the original answers 400 Expected Vcs.Mode
     at ["mode"] (kind Query).
   - Diff fixed: fs.list with a NUL in path answered 404
     FileNotFoundError; the original's readdir throws a defect,
     500 UnknownError with ref.
   - Residual (known): fs.find fff score ordering / loose tail,
     legacy Web bundle fidelity. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par154: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let request_of method_ path ?(body = "") ?(content_type = "") () =
  match
    Http_server.parse_request
      (Printf.sprintf
         "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: %d\r\n%s\r\n%s"
         method_ path (String.length body)
         (if content_type = "" then ""
          else "content-type: " ^ content_type ^ "\r\n")
         body)
  with
  | Ok request -> request
  | Error message -> failwith message

let () =
  let dir = Filename.temp_file "par154" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let oc = open_out (Filename.concat dir "a.txt") in
  output_string oc "hello\n";
  close_out oc;
  Server_gap.default_state.Server_gap.directory <- dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let call method_ path ?(body = "") ?(content_type = "") () =
    Http_server.handle ~handler:(Server_events.handler ctx producer)
      (request_of method_ path ~body ~content_type ())
  in
  let r = call "GET" "/api/fs/find?query=a&limit=1&limit=2" () in
  check "find dup limit status" (r.Http_server.status = 400);
  check "find dup limit body"
    (contains r.Http_server.body "Expected string\\n  at [\\\"limit\\\"]");
  let r = call "GET" "/api/fs/find?query=a&limit=1" () in
  check "find single limit ok" (r.Http_server.status = 200);
  let r =
    call "POST" "/api/experimental/fs/write?path=w2.txt&path=w3.txt"
      ~body:"data" ~content_type:"application/octet-stream" ()
  in
  check "write dup path status" (r.Http_server.status = 400);
  check "write dup path body"
    (contains r.Http_server.body "Expected string\\n  at [\\\"path\\\"]");
  check "write dup path no file"
    (not (Sys.file_exists (Filename.concat dir "w2.txt")));
  let r = call "GET" "/api/vcs/diff?mode=working&mode=staged" () in
  check "vcs dup mode status" (r.Http_server.status = 400);
  check "vcs dup mode body"
    (contains r.Http_server.body "Expected Vcs.Mode\\n  at [\\\"mode\\\"]");
  let r = call "GET" "/api/fs/list?path=%00" () in
  check "list nul status" (r.Http_server.status = 500);
  check "list nul body" (contains r.Http_server.body "UnknownError");
  let r = call "GET" "/api/fs/list?path=x%00" () in
  check "list nul suffix status" (r.Http_server.status = 500);
  let r = call "GET" "/api/fs/list" () in
  check "list ok" (r.Http_server.status = 200);
  (* fs.list ListQuery decode: path is an optional String scalar
     after location, so bracket keys fail Expected string at
     ["path"] like a repeated key; a scalar location error
     (earlier field) beats the path error. Legal single path,
     location[directory] and unknown keys still list. *)
  List.iter
    (fun path ->
      let r = call "GET" path () in
      check ("list bracket path status " ^ path)
        (r.Http_server.status = 400);
      check ("list bracket path body " ^ path)
        (contains r.Http_server.body
           "Expected string\\n  at [\\\"path\\\"]"))
    [ "/api/fs/list?path[]=.";
      "/api/fs/list?path[0]=.";
      "/api/fs/list?path[foo]=.";
      "/api/fs/list?path=.&path[]=x";
      "/api/fs/list?path[]=x&path=.";
      "/api/fs/list?path%5B%5D=.";
      "/api/fs/list?path%5Bfoo%5D=.";
      "/api/fs/list?path[a][b]=.";
      "/api/fs/list?path[]=a&path[]=b" ];
  let r = call "GET" "/api/fs/list?location=/tmp&path[]=x" () in
  check "list location beats path status" (r.Http_server.status = 400);
  check "list location beats path body"
    (contains r.Http_server.body "Expected object\\n  at [\\\"location\\\"]");
  let r = call "GET" "/api/fs/list?path=." () in
  check "list single path ok" (r.Http_server.status = 200);
  let r =
    call "GET"
      ("/api/fs/list?location[directory]=" ^ dir ^ "&path=.")
      ()
  in
  check "list location+path ok" (r.Http_server.status = 200);
  let r = call "GET" "/api/fs/list?foo[]=bar" () in
  check "list unknown bracket ok" (r.Http_server.status = 200);
  (* fs.write WriteQuery decode: location (optional object) then
     path required String scalar, so bracket keys fail Expected
     string at ["path"] like a repeated key -- not Missing key,
     and plain+bracket mixes must not write the plain path. A
     scalar location error (earlier field) beats the path error,
     and query decode beats the payload content-type 415. Legal
     single path, location[directory] and unknown keys write. *)
  List.iter
    (fun path ->
      let r =
        call "POST" path ~body:"data"
          ~content_type:"application/octet-stream" ()
      in
      check ("write bracket path status " ^ path)
        (r.Http_server.status = 400);
      check ("write bracket path body " ^ path)
        (contains r.Http_server.body
           "Expected string\\n  at [\\\"path\\\"]"))
    [ "/api/experimental/fs/write?path[]=x.txt";
      "/api/experimental/fs/write?path[0]=x.txt";
      "/api/experimental/fs/write?path[foo]=x.txt";
      "/api/experimental/fs/write?path=plain.txt&path[]=x.txt";
      "/api/experimental/fs/write?path[]=x.txt&path=plain.txt";
      "/api/experimental/fs/write?path%5B%5D=x.txt";
      "/api/experimental/fs/write?path%5Bfoo%5D=x.txt";
      "/api/experimental/fs/write?path[a][b]=x.txt";
      "/api/experimental/fs/write?path[]=a.txt&path[]=b.txt" ];
  check "write bracket no plain file"
    (not (Sys.file_exists (Filename.concat dir "plain.txt")));
  check "write bracket no bracket file"
    (not (Sys.file_exists (Filename.concat dir "x.txt")));
  let r =
    call "POST" "/api/experimental/fs/write?location=/tmp&path[]=x.txt"
      ~body:"data" ~content_type:"application/octet-stream" ()
  in
  check "write location beats path status" (r.Http_server.status = 400);
  check "write location beats path body"
    (contains r.Http_server.body "Expected object\\n  at [\\\"location\\\"]");
  let r =
    call "POST" "/api/experimental/fs/write?location=/tmp" ~body:"data"
      ~content_type:"application/octet-stream" ()
  in
  check "write location beats missing status" (r.Http_server.status = 400);
  check "write location beats missing body"
    (contains r.Http_server.body "Expected object\\n  at [\\\"location\\\"]");
  let r =
    call "POST" "/api/experimental/fs/write" ~body:"data"
      ~content_type:"application/octet-stream" ()
  in
  check "write missing path status" (r.Http_server.status = 400);
  check "write missing path body"
    (contains r.Http_server.body "Missing key\\n  at [\\\"path\\\"]");
  let r =
    call "POST" "/api/experimental/fs/write" ~body:"data"
      ~content_type:"text/plain" ()
  in
  check "write missing beats 415 status" (r.Http_server.status = 400);
  check "write missing beats 415 body"
    (contains r.Http_server.body "Missing key\\n  at [\\\"path\\\"]");
  let r =
    call "POST" "/api/experimental/fs/write?path[]=x.txt" ~body:"data"
      ~content_type:"text/plain" ()
  in
  check "write bracket beats 415 status" (r.Http_server.status = 400);
  check "write bracket beats 415 body"
    (contains r.Http_server.body "Expected string\\n  at [\\\"path\\\"]");
  let r =
    call "POST" "/api/experimental/fs/write?path=ok.txt" ~body:"data"
      ~content_type:"application/octet-stream" ()
  in
  check "write single path ok" (r.Http_server.status = 200);
  check "write single path written"
    (Sys.file_exists (Filename.concat dir "ok.txt"));
  let r =
    call "POST"
      ("/api/experimental/fs/write?location[directory]=" ^ dir
     ^ "&path=loc.txt")
      ~body:"data" ~content_type:"application/octet-stream" ()
  in
  check "write location+path ok" (r.Http_server.status = 200);
  check "write location+path written"
    (Sys.file_exists (Filename.concat dir "loc.txt"));
  let r =
    call "POST" "/api/experimental/fs/write?foo[]=bar&path=unk.txt"
      ~body:"data" ~content_type:"application/octet-stream" ()
  in
  check "write unknown bracket ok" (r.Http_server.status = 200);
  check "write unknown bracket written"
    (Sys.file_exists (Filename.concat dir "unk.txt"));
  print_endline "par154 ok"
