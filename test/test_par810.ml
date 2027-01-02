(* par810: client-supplied x-http-version copy must not survive
   parse, and no internal pseudo header may render on the wire.

   Original (read-only text, local clone): no x-http-version (or
   any of the replica's pseudo headers) exists in packages/; the
   HTTP version is connection state (req.httpVersion), never a
   header a client can also supply. The replica carries it as a
   pseudo header prepended in parse_request, and keep-alive /
   SSE disposition read it first-wins, so a forged copy could
   not flip disposition (par808/par809 dropped the other
   client copies: x-original-method, x-expect-unread,
   x-raw-path, x-ococ-remote-loopback). But the client copy of
   x-http-version itself was never filtered: it stayed in
   request.headers as a duplicate behind the real value, so any
   header-list consumer saw the forged value too -- notably
   Plugin_web_proxy.forward_headers, which forwards the list
   verbatim to the plugin upstream (two x-http-version lines,
   joined by a Node upstream into "HTTP/1.1, HTTP/1.0").

   Response side, render_response strips a pseudo list, but it
   missed four internal markers (x-expect-unread, x-raw-path,
   x-ococ-remote-loopback, x-plugin-web-spliced): a response
   carrying any of them rendered it on the wire, where the
   original never emits such a header. Failures are collected
   so the red count shows. *)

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

let parse raw =
  match Http_server.parse_request raw with
  | Ok request -> request
  | Error message -> failwith message

let count name headers =
  List.length (List.filter (fun (n, _) -> n = name) headers)

let () =
  (* Guards: real version still recorded, disposition unchanged. *)
  let plain = parse "GET /api/health HTTP/1.1\r\nhost: localhost\r\n\r\n" in
  check "plain version" (Http_server.header plain "x-http-version" = Some "HTTP/1.1");
  check "plain single version" (count "x-http-version" plain.headers = 1);
  check "plain keep-alive" (Http_server.keep_alive_of_request plain);
  let plain10 = parse "GET /api/health HTTP/1.0\r\n\r\n" in
  check "plain10 version"
    (Http_server.header plain10 "x-http-version" = Some "HTTP/1.0");
  check "plain10 no keep-alive"
    (not (Http_server.keep_alive_of_request plain10));
  (* The spoof: forged copy on an HTTP/1.1 request. Exactly one
     x-http-version, the real one, may remain. *)
  let spoof =
    parse
      "GET /api/health HTTP/1.1\r\nhost: localhost\r\n\
       x-http-version: HTTP/1.0\r\n\r\n"
  in
  check "spoof version is real"
    (Http_server.header spoof "x-http-version" = Some "HTTP/1.1");
  check "spoof single version" (count "x-http-version" spoof.headers = 1);
  check "spoof no forged value"
    (not (List.mem ("x-http-version", "HTTP/1.0") spoof.headers));
  check "spoof keep-alive" (Http_server.keep_alive_of_request spoof);
  (* Case variant and empty value forge the duplicate too. *)
  let spoof_case =
    parse
      "GET /api/health HTTP/1.1\r\nhost: localhost\r\n\
       X-Http-Version:\r\n\r\n"
  in
  check "spoof case single version"
    (count "x-http-version" spoof_case.headers = 1);
  (* HTTP/1.0 request claiming 1.1: still closes, single copy. *)
  let spoof10 =
    parse "GET /api/health HTTP/1.0\r\nx-http-version: HTTP/1.1\r\n\r\n"
  in
  check "spoof10 version is real"
    (Http_server.header spoof10 "x-http-version" = Some "HTTP/1.0");
  check "spoof10 single version" (count "x-http-version" spoof10.headers = 1);
  check "spoof10 no keep-alive"
    (not (Http_server.keep_alive_of_request spoof10));
  (* Ordinary client headers are untouched. *)
  let ordinary =
    parse
      "GET /api/health HTTP/1.1\r\nhost: localhost\r\n\
       x-custom: keep\r\nx-http-version: HTTP/1.0\r\n\r\n"
  in
  check "ordinary header kept"
    (Http_server.header ordinary "x-custom" = Some "keep");
  (* Response side: no internal pseudo header renders on the
     wire, whichever marker a response carries. *)
  List.iter
    (fun marker ->
      let wire =
        Http_server.render_response
          {
            Http_server.status = 200;
            headers =
              [ ("content-type", "text/plain"); (marker, "1") ];
            body = "ok";
          }
      in
      check ("wire drops " ^ marker) (not (contains wire marker));
      check ("wire keeps body with " ^ marker) (contains wire "ok"))
    [
      "x-http-version";
      "x-original-method";
      "x-expect-unread";
      "x-raw-path";
      "x-ococ-remote-loopback";
      "x-plugin-web-spliced";
      "x-no-content-length";
      "x-no-compress";
      "x-chunked";
      "x-preflight";
      "x-connection-close-first";
    ];
  if !failures = [] then
    Printf.printf "test_par810 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par810 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
