(* par802: serve compression compressible content-type list.
   Original basis (read-only text): server/src/process.ts wraps
   dispatch in HttpMiddleware.compression() (default options);
   Effect's defaultCompressible normalizes the content type
   (lowercase, trim, drop parameters) and accepts text/*,
   application/json, application/javascript, application/xml,
   image/svg+xml, application/wasm, and any type ending in
   +json or +xml. Everything else (octet-stream, png, zip,
   pdf, ...) returns from the middleware untouched, before
   Vary: Accept-Encoding is set, so CORS leaves Vary: Origin.
   The replica compressed any >=1024-byte body carrying some
   content-type -- binary fs/machine/artifact downloads went
   out gzipped -- and put Accept-Encoding in their Vary.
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

let response headers =
  { Http_server.status = 200; headers; body = big }

let untouched name request ctype =
  let out =
    Http_server.compress_response request
      (response [ ("content-type", ctype) ])
  in
  check (name ^ " body") (out.Http_server.body = big);
  check (name ^ " no encoding")
    (List.assoc_opt "content-encoding" out.Http_server.headers = None)

let compressed name ctype =
  let out =
    Http_server.compress_response gzip_request
      (response [ ("content-type", ctype) ])
  in
  check (name ^ " gzip header")
    (List.assoc_opt "content-encoding" out.Http_server.headers
    = Some "gzip");
  check (name ^ " gzip body") (out.Http_server.body <> big)

let () =
  (* non-compressible types are never compressed *)
  List.iter
    (fun ctype -> untouched ("skip " ^ ctype) gzip_request ctype)
    [
      "application/octet-stream";
      "image/png";
      "image/jpeg";
      "image/gif";
      "application/zip";
      "application/pdf";
      "application/gzip";
      "application/x-tar";
      "audio/mpeg";
      "video/mp4";
      "font/woff2";
      "multipart/form-data; boundary=abc";
      "application/x-json";
      "application/jsonx";
      "text";
    ];
  untouched "skip octet deflate" deflate_request
    "application/octet-stream";
  (* compressible types still compress, normalized as original *)
  List.iter
    (fun ctype -> compressed ("take " ^ ctype) ctype)
    [
      "text/plain";
      "text/plain; charset=utf-8";
      "TEXT/HTML";
      "text/event-stream";
      "application/json";
      "application/json; charset=utf-8";
      " application/json ; charset=utf-8";
      "application/javascript";
      "application/xml";
      "image/svg+xml";
      "image/svg+xml; charset=utf-8";
      "application/wasm";
      "application/vnd.api+json";
      "application/atom+xml";
    ];
  (* handle level: skipped types keep Vary: Origin only *)
  let served ctype =
    let handler _request _route _params =
      Some
        (response
           (match ctype with
            | None -> []
            | Some value -> [ ("content-type", value) ]))
    in
    Http_server.handle ~handler gzip_request
  in
  let octet = served (Some "application/octet-stream") in
  check "handle octet body" (octet.Http_server.body = big);
  check "handle octet no encoding"
    (List.assoc_opt "content-encoding" octet.Http_server.headers
    = None);
  check "handle octet vary"
    (List.assoc_opt "vary" octet.Http_server.headers = Some "Origin");
  let png = served (Some "image/png") in
  check "handle png vary"
    (List.assoc_opt "vary" png.Http_server.headers = Some "Origin");
  let absent = served None in
  check "handle absent vary"
    (List.assoc_opt "vary" absent.Http_server.headers = Some "Origin");
  let json = served (Some "application/json") in
  check "handle json encoding"
    (List.assoc_opt "content-encoding" json.Http_server.headers
    = Some "gzip");
  check "handle json vary"
    (List.assoc_opt "vary" json.Http_server.headers
    = Some "Origin, Accept-Encoding");
  if !failures <> [] then
    failwith
      (Printf.sprintf "par802: %d/%d failed: %s"
         (List.length !failures) !total
         (String.concat ", " (List.rev !failures)));
  Printf.printf "par802 ok (%d checks)\n" !total
