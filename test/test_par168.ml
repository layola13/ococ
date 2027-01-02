(* par168: event/subscribe dual-serve vs original v2.5.1
   (fresh HOME, Basic auth, 120-case matrix + compression
   negotiation / qvalue / live filter / heartbeat rounds,
   127.0.0.1 probes only):
   - Already matched: types matrix (rpc forms, dup, comma,
     encoding, NUL, long), methods, path variants, accept,
     last-event-id, x-opencode-directory, auth variants incl
     auth_token dup, HEAD, live session.created filter delivery,
     immediate + 15s heartbeat.
     Remaining diffs are known: legacy Web bundle fidelity,
     Node bare-404/OPTIONS chunked framing, brotli, gzip
     byte-level compression differences.
   - Diff fixed: an empty Origin header echoes back as an empty
     access-control-allow-origin (stream, info and preflight);
     a missing Origin still gets no header.
   - Diff fixed: deflate is served when gzip is refused/absent
     but deflate is accepted (original preference br > gzip >
     deflate); the zlib body is derived from the gzip stream.
   - Diff fixed: Accept-Encoding qvalues are strict -- only
     "name" or "name;q=<0[.ddd]|1[.000]>" with q > 0 counts;
     q=abc, q=2, q=.5, unknown/extra parameters do not accept.
   - Diff fixed: an HTTP/1.0 event stream is close-delimited
     raw frames with Connection: close and no chunked encoding,
     even with Connection: keep-alive. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par168: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let request_of ?(version = "HTTP/1.1") method_ path headers =
  match
    Http_server.parse_request
      (Printf.sprintf "%s %s %s\r\nhost: localhost\r\n%s\r\n" method_ path
         version headers)
  with
  | Ok request -> request
  | Error message -> failwith message

let () =
  (* empty Origin echoes empty; missing Origin gets nothing *)
  let empty_origin =
    request_of "GET" "/api/event" "origin: \r\n"
  in
  check "empty origin echo"
    (Http_server.cors_headers empty_origin
    = [
        ("access-control-allow-origin", "");
        ("access-control-expose-headers", "etag, vary");
      ]);
  let no_origin = request_of "GET" "/api/event" "" in
  check "no origin no header" (Http_server.cors_headers no_origin = []);
  let evil_origin =
    request_of "GET" "/api/event" "origin: https://example.com\r\n"
  in
  check "evil origin no header"
    (Http_server.cors_headers evil_origin = []);
  (* strict qvalues *)
  let accepts value =
    Http_server.accepts_encoding
      (request_of "GET" "/api/event"
         ("accept-encoding: " ^ value ^ "\r\n"))
      "gzip"
  in
  List.iter
    (fun (value, expected) ->
      check ("accepts " ^ value) (accepts value = expected))
    [
      ("gzip", true);
      ("GZIP", true);
      ("gzip;q=0.5", true);
      ("gzip;q=1.000", true);
      ("gzip; q=0", false);
      ("gzip;q=abc", false);
      ("gzip;q=2", false);
      ("gzip;q=.5", false);
      ("gzip;q=0.0000", false);
      ("gzip;q=", false);
      ("gzip;x=1", false);
      ("gzip;q=0;x=1", false);
      ("gzip;q=00", false);
      ("deflate", false);
      ("br, gzip", true);
    ];
  (* deflate served when gzip refused; zlib wrapper shape *)
  let body = String.make 2000 'a' in
  let response =
    {
      Http_server.status = 400;
      headers = [ ("content-type", "application/json") ];
      body;
    }
  in
  let deflated =
    Http_server.compress_response
      (request_of "GET" "/api/event"
         "accept-encoding: gzip;q=0, deflate\r\n")
      response
  in
  check "deflate encoding"
    (List.assoc_opt "content-encoding" deflated.headers = Some "deflate");
  check "deflate zlib header"
    (String.length deflated.body > 6
    && deflated.body.[0] = '\x78'
    && deflated.body.[1] = '\x9c');
  check "deflate smaller" (String.length deflated.body < String.length body);
  let gzipped =
    Http_server.compress_response
      (request_of "GET" "/api/event"
         "accept-encoding: deflate, gzip\r\n")
      response
  in
  check "gzip preferred over deflate"
    (List.assoc_opt "content-encoding" gzipped.headers = Some "gzip");
  let identity =
    Http_server.compress_response
      (request_of "GET" "/api/event" "accept-encoding: br\r\n")
      response
  in
  (* par803: br is served now (server preference br first) *)
  check "br only served br"
    (List.assoc_opt "content-encoding" identity.headers = Some "br");
  (* HTTP/1.0 stream head: close-delimited, no chunked *)
  let head10 =
    Server_sse.response_head_for
      (request_of ~version:"HTTP/1.0" "GET" "/api/event" "")
  in
  check "http10 no chunked" (not (contains head10 "chunked"));
  check "http10 connection close" (contains head10 "Connection: close");
  check "http10 not chunked_of"
    (not
       (Server_sse.chunked_of_request
          (request_of ~version:"HTTP/1.0" "GET" "/api/event"
             "Connection: keep-alive\r\n")));
  let head11 =
    Server_sse.response_head_for (request_of "GET" "/api/event" "")
  in
  check "http11 chunked" (contains head11 "Transfer-Encoding: chunked");
  check "frame_for raw"
    (Server_sse.frame_for false "data: x\n\n" = "data: x\n\n");
  check "frame_for chunked"
    (Server_sse.frame_for true "data: x\n\n" = "9\r\ndata: x\n\n\r\n")
