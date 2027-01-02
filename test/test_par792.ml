(* par792: serve fs containment, true original semantics.

   Original (read-only text, ~/workspace/opencode, clone 2.5.1
   vs aligned 2.6.6):
   - protocol/src/groups/fs.ts: fs.list lists "an absolute path
     or a path relative to the requested location, including
     parents and siblings outside its directory"; fs.write
     writes "an absolute path or a path relative to the
     requested location... Unlike read, the target is not
     confined to the location"; fs.read streams "one file
     relative to the requested location"; fs.watch "Paths
     follow read confinement".
   - core/src/filesystem.ts: read resolves against the
     location, rejects lexical escape (FSUtil.contains) and,
     for local environments, realpath escape (symlinks), both
     as NotFoundError (404 FileNotFoundError); NUL in the path
     is NotFoundError too. list resolves the same way but has
     no containment check at all (navigation may leave the
     cwd); entry paths stay relative to the location. write
     resolves and creates parents, explicitly not confined
     (clients stage files in /tmp). find searches only the
     location index.
   - core/src/environment/local.ts: only ENOENT/ENOTDIR map to
     NotFound; every other I/O failure (EACCES, ELOOP, ...)
     is Environment.Failed, which filesystem.ts mapMissing
     dies on -- a 500 UnknownError defect, not a 404. Wrong
     kind (list a file, read/watch a directory) is NotFound.
   - server/src/handlers/fs.ts: watch runs the same fs.read
     confinement probe before watching; unwatch resolves and
     removes with no confinement and always answers 204.
     Query path values decode as URL query strings
     (%2e%2e%2f is ../, + is a space).

   So there is no list/write containment to add (the old
   324025da gate was local hardening, NOT 1:1, abandoned).
   The true gaps this probe pins: fs.watch checked only
   lexical containment, so a symlink inside the location
   pointing outside could be watched (and NUL / symlink-loop
   paths were misclassified), and fs.list collapsed every
   readdir failure to 404 Directory not found instead of
   dying 500 on non-missing failures like ELOOP/EACCES.
   Failures are collected so the red count shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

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

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let text = really_input_string ic (in_channel_length ic) in
  close_in ic;
  text

let () =
  let root = Filename.temp_file "par792" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let project = Filename.concat root "project" in
  let outside = Filename.concat root "outside" in
  Unix.mkdir project 0o755;
  Unix.mkdir outside 0o755;
  Unix.mkdir (Filename.concat project "nested") 0o755;
  write_file (Filename.concat project "a.txt") "inside\n";
  write_file (Filename.concat outside "secret.txt") "secret\n";
  Unix.symlink outside (Filename.concat project "escape-link");
  Unix.symlink
    (Filename.concat outside "secret.txt")
    (Filename.concat project "link-file");
  Unix.symlink "loop" (Filename.concat project "loop");
  Server_gap.default_state.Server_gap.directory <- project;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:project ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let bus = Server_sse.create_bus () in
  let producer = Server_events.of_context ctx bus in
  let call method_ path ?(body = "") ?(content_type = "") () =
    Http_server.handle ~handler:(Server_events.handler ctx producer)
      (request_of method_ path ~body ~content_type ())
  in
  let status name expected response =
    check
      (Printf.sprintf "%s status %d (got %d)" name expected
         response.Http_server.status)
      (response.Http_server.status = expected)
  in
  (* fs.list is NOT confined: parents, siblings, absolute paths
     and symlinked directories outside the location list fine,
     entry paths relative to the location. *)
  let r = call "GET" "/api/fs/list?path=../outside" () in
  status "list parent sibling" 200 r;
  check "list parent sibling entry"
    (contains r.Http_server.body "\"../outside/secret.txt\"");
  let r = call "GET" ("/api/fs/list?path=" ^ outside) () in
  status "list absolute outside" 200 r;
  check "list absolute outside entry"
    (contains r.Http_server.body "\"../outside/secret.txt\"");
  let r = call "GET" "/api/fs/list?path=%2e%2e%2foutside" () in
  status "list encoded dotdot" 200 r;
  let r = call "GET" "/api/fs/list?path=escape-link" () in
  status "list symlink dir outside" 200 r;
  check "list symlink dir entry"
    (contains r.Http_server.body "\"escape-link/secret.txt\"");
  let r = call "GET" "/api/fs/list?path=missing" () in
  status "list missing" 404 r;
  check "list missing body"
    (contains r.Http_server.body "Directory not found: missing");
  let r = call "GET" "/api/fs/list?path=a.txt" () in
  status "list file" 404 r;
  check "list file body"
    (contains r.Http_server.body "Directory not found: a.txt");
  let r = call "GET" "/api/fs/list?path=a.txt/sub" () in
  status "list through file" 404 r;
  (* Non-missing I/O failure (symlink loop here; EACCES takes
     the same Environment.Failed path) dies 500, not 404. *)
  let r = call "GET" "/api/fs/list?path=loop" () in
  status "list symlink loop" 500 r;
  check "list symlink loop body"
    (contains r.Http_server.body "UnknownError");
  (* fs.write is NOT confined either; parents are created. *)
  let r =
    call "POST" "/api/experimental/fs/write?path=../outside/new.txt"
      ~body:"staged" ~content_type:"application/octet-stream" ()
  in
  status "write parent sibling" 200 r;
  check "write parent sibling file"
    (read_file (Filename.concat outside "new.txt") = "staged");
  check "write returns resolved path"
    (contains r.Http_server.body
       (Filename.concat outside "new.txt"));
  let abs_target = Filename.concat outside "deep/deeper/abs.txt" in
  let r =
    call "POST"
      ("/api/experimental/fs/write?path=" ^ abs_target)
      ~body:"abs" ~content_type:"application/octet-stream" ()
  in
  status "write absolute outside" 200 r;
  check "write absolute outside file" (read_file abs_target = "abs");
  let r =
    call "POST"
      "/api/experimental/fs/write?path=escape-link/via-link.txt"
      ~body:"via" ~content_type:"application/octet-stream" ()
  in
  status "write via symlink dir" 200 r;
  check "write via symlink dir file"
    (read_file (Filename.concat outside "via-link.txt") = "via");
  let r =
    call "POST" "/api/experimental/fs/write?path=x%00.txt" ~body:"nul"
      ~content_type:"application/octet-stream" ()
  in
  status "write nul path" 500 r;
  check "write nul path body"
    (contains r.Http_server.body "UnknownError");
  (* fs.read IS confined, lexically and through symlinks. *)
  let r = call "GET" "/api/fs/read/a.txt" () in
  status "read inside" 200 r;
  check "read inside body" (r.Http_server.body = "inside\n");
  let r = call "GET" "/api/fs/read/..%2Foutside%2Fsecret.txt" () in
  status "read dotdot escape" 404 r;
  check "read dotdot escape body"
    (contains r.Http_server.body "FileNotFoundError");
  let r = call "GET" "/api/fs/read/escape-link/secret.txt" () in
  status "read symlink dir escape" 404 r;
  let r = call "GET" "/api/fs/read/link-file" () in
  status "read symlink file escape" 404 r;
  let r = call "GET" "/api/fs/read/loop" () in
  status "read symlink loop" 500 r;
  (* fs.watch follows read confinement; unwatch does not. *)
  let watch method_ path =
    call method_ "/api/experimental/fs/watch"
      ~body:(Printf.sprintf "{\"path\":%s}" (Json.to_string (Json.String path)))
      ~content_type:"application/json" ()
  in
  let r = watch "POST" "a.txt" in
  status "watch inside" 204 r;
  let r = watch "POST" "../outside/secret.txt" in
  status "watch dotdot escape" 404 r;
  check "watch dotdot escape body"
    (contains r.Http_server.body "FileNotFoundError");
  let r = watch "POST" "missing.txt" in
  status "watch missing" 404 r;
  let r = watch "POST" "nested" in
  status "watch directory" 404 r;
  let r = watch "POST" "escape-link/secret.txt" in
  status "watch symlink dir escape" 404 r;
  check "watch symlink dir escape body"
    (contains r.Http_server.body "FileNotFoundError");
  let r = watch "POST" "link-file" in
  status "watch symlink file escape" 404 r;
  let r = watch "POST" "a\000.txt" in
  status "watch nul path" 404 r;
  check "watch nul path body"
    (contains r.Http_server.body "FileNotFoundError");
  let r = watch "POST" "loop" in
  status "watch symlink loop" 500 r;
  check "watch symlink loop body"
    (contains r.Http_server.body "UnknownError");
  let r = watch "DELETE" "../outside/secret.txt" in
  status "unwatch outside" 204 r;
  if !failures <> [] then begin
    Printf.eprintf "par792: %d/%d checks failed:\n" (List.length !failures)
      !total;
    List.iter (Printf.eprintf "  - %s\n") (List.rev !failures);
    exit 1
  end;
  Printf.printf "par792 ok (%d checks)\n" !total
