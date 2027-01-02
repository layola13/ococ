(* par798: serve compression eligibility exactness.
   Original basis (read-only text): server/src/process.ts wraps
   dispatch in HttpMiddleware.compression() (default options);
   Effect HttpMiddleware.compression transform skips responses
   whose status is 1xx, 204, 206 or 304, responses already
   carrying Content-Encoding, Cache-Control: no-transform, an
   absent or non-compressible content type, a known body below
   minSize (1024), or an empty body. A response carrying
   Content-Encoding: identity (trimmed, case-insensitive) opts
   out and has the header stripped before sending. Because the
   compression middleware returns a 206 untouched, no
   Accept-Encoding enters its Vary; CORS leaves Vary: Origin.
   The replica compressed any >=1024-byte body without a
   content-encoding header -- including fs/blob 206 Range
   slices (content-range kept, body gzipped) and bodies with
   no content-type at all -- kept an identity content-encoding
   header on the wire, and put Accept-Encoding in a 206 Vary.
   Failures are collected so the red count is visible. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let request_of headers =
  match
    Http_server.parse_request
      (Printf.sprintf "GET /api/info HTTP/1.1\r\nhost: localhost\r\n%s\r\n"
         headers)
  with
  | Ok request -> request
  | Error message -> failwith message

let gzip_request = request_of "accept-encoding: gzip\r\n"
let deflate_request = request_of "accept-encoding: deflate\r\n"

let big = String.make 4096 'a'

let response ~status ~headers =
  { Http_server.status; headers; body = big }

let untouched name request resp =
  let out = Http_server.compress_response request resp in
  check (name ^ " body") (out.Http_server.body = big);
  check (name ^ " no encoding")
    (List.assoc_opt "content-encoding" out.Http_server.headers = None)

let () =
  (* 206 Range slices are never compressed *)
  untouched "206 gzip" gzip_request
    (response ~status:206
       ~headers:
         [
           ("content-type", "text/plain");
           ("content-range", "bytes 0-4095/8192");
         ]);
  untouched "206 deflate" deflate_request
    (response ~status:206 ~headers:[ ("content-type", "text/plain") ]);
  (* 1xx is never compressed *)
  untouched "101 gzip" gzip_request
    (response ~status:101 ~headers:[ ("content-type", "text/plain") ]);
  untouched "199 gzip" gzip_request
    (response ~status:199 ~headers:[ ("content-type", "text/plain") ]);
  (* absent content-type is not compressible *)
  untouched "200 no ctype" gzip_request (response ~status:200 ~headers:[]);
  (* identity content-encoding opts out and is stripped *)
  let identity =
    Http_server.compress_response gzip_request
      (response ~status:200
         ~headers:
           [
             ("content-type", "application/json");
             ("content-encoding", "identity");
           ])
  in
  check "identity body" (identity.Http_server.body = big);
  check "identity stripped"
    (List.assoc_opt "content-encoding" identity.Http_server.headers = None);
  check "identity keeps ctype"
    (List.assoc_opt "content-type" identity.Http_server.headers
    = Some "application/json");
  let identity_case =
    Http_server.compress_response gzip_request
      (response ~status:200
         ~headers:
           [
             ("content-type", "application/json");
             ("content-encoding", " Identity ");
           ])
  in
  check "identity case body" (identity_case.Http_server.body = big);
  check "identity case stripped"
    (List.assoc_opt "content-encoding" identity_case.Http_server.headers
    = None);
  (* controls: already-correct eligibility stays *)
  untouched "204 gzip" gzip_request
    (response ~status:204 ~headers:[ ("content-type", "text/plain") ]);
  untouched "304 gzip" gzip_request
    (response ~status:304 ~headers:[ ("content-type", "text/plain") ]);
  let already =
    Http_server.compress_response gzip_request
      (response ~status:200
         ~headers:
           [
             ("content-type", "application/json");
             ("content-encoding", "gzip");
           ])
  in
  check "already encoded body" (already.Http_server.body = big);
  check "already encoded kept"
    (List.assoc_opt "content-encoding" already.Http_server.headers
    = Some "gzip");
  let compressed =
    Http_server.compress_response gzip_request
      (response ~status:200
         ~headers:[ ("content-type", "application/json") ])
  in
  check "200 json gzip header"
    (List.assoc_opt "content-encoding" compressed.Http_server.headers
    = Some "gzip");
  check "200 json gzip body" (compressed.Http_server.body <> big);
  let range_unsatisfiable =
    Http_server.compress_response gzip_request
      (response ~status:416
         ~headers:[ ("content-type", "text/plain") ])
  in
  check "416 still eligible"
    (List.assoc_opt "content-encoding" range_unsatisfiable.Http_server.headers
    = Some "gzip");
  (* handle level: a 206 keeps Vary: Origin only, body raw *)
  let handler _request _route _params =
    Some
      (response ~status:206
         ~headers:
           [
             ("content-type", "text/plain");
             ("content-range", "bytes 0-4095/8192");
           ])
  in
  let served = Http_server.handle ~handler gzip_request in
  check "handle 206 status" (served.Http_server.status = 206);
  check "handle 206 body" (served.Http_server.body = big);
  check "handle 206 no encoding"
    (List.assoc_opt "content-encoding" served.Http_server.headers = None);
  check "handle 206 vary"
    (List.assoc_opt "vary" served.Http_server.headers = Some "Origin");
  if !failures <> [] then
    failwith
      (Printf.sprintf "par798: %d/%d failed: %s"
         (List.length !failures) !total
         (String.concat ", " (List.rev !failures)));
  Printf.printf "par798 ok (%d checks)\n" !total
