(* par813: serve request-line / body-framing exactness.

   Adjacent to par812's header-line whitespace: the request
   line itself and the Content-Length / Transfer-Encoding
   framing fields. parse_request trimmed the request line,
   so a leading SP/HTAB before the method and trailing
   SP/HTAB after the version were accepted and routed;
   llhttp in strict mode answers a bare 400 (the request
   line is exactly method SP target SP HTTP/x.y, RFC 9112
   3). Transfer-Encoding: chunked together with a
   Content-Length was accepted with chunked silently
   winning; llhttp rejects the pair outright
   (HPE_UNEXPECTED_CONTENT_LENGTH, the request-smuggling
   shape RFC 9112 6.3 tells recipients to reject). And the
   merged duplicate form "content-length: 5, 5" -- which
   llhttp parses as a list and accepts when every value
   agrees (RFC 9110 8.6) -- was rejected, while non-digit
   forms OCaml's int_of_string happens to accept ("+5",
   "0x5", "5_0") framed the body. Not dual-serve this
   round; basis is the par165 llhttp evidence plus RFC
   9112/9110. Failures are collected so the red count
   shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

let parse raw = Http_server.parse_request raw

let is_error raw =
  match parse raw with Error _ -> true | Ok _ -> false

let body_of raw =
  match parse raw with
  | Ok request -> Some request.Http_server.body
  | Error _ -> None

let post headers body =
  "POST / HTTP/1.1\r\nhost: x\r\n" ^ headers ^ "\r\n" ^ body

let () =
  (* Guards: the aligned surface stays aligned. *)
  check "ordinary get"
    (body_of "GET / HTTP/1.1\r\nhost: x\r\n\r\n" = Some "");
  check "http 1.0 without host"
    (body_of "GET / HTTP/1.0\r\n\r\n" = Some "");
  check "double space in request line rejected"
    (is_error "GET  / HTTP/1.1\r\nhost: x\r\n\r\n");
  check "tab separators in request line rejected"
    (is_error "GET\t/\tHTTP/1.1\r\nhost: x\r\n\r\n");
  check "unsupported version rejected"
    (is_error "GET / HTTP/1.2\r\nhost: x\r\n\r\n");
  check "content-length frames body"
    (body_of (post "content-length: 5\r\n" "helloEXTRA")
     = Some "hello");
  check "content-length leading zeros"
    (body_of (post "content-length: 005\r\n" "hello") = Some "hello");
  check "duplicate content-length agreeing"
    (body_of
       (post "content-length: 5\r\ncontent-length: 5\r\n" "hello")
     = Some "hello");
  check "duplicate content-length disagreeing rejected"
    (is_error
       (post "content-length: 5\r\ncontent-length: 6\r\n" "hello!"));
  check "content-length merged disagreeing rejected"
    (is_error (post "content-length: 5, 6\r\n" "hello!"));
  check "content-length non-numeric rejected"
    (is_error (post "content-length: five\r\n" "hello"));
  check "content-length interior space rejected"
    (is_error (post "content-length: 5 5\r\n" "hello"));
  check "chunked alone dechunks"
    (body_of
       (post "transfer-encoding: chunked\r\n" "5\r\nhello\r\n0\r\n\r\n")
     = Some "hello");
  check "gzip then chunked dechunks"
    (body_of
       (post "transfer-encoding: gzip, chunked\r\n"
          "5\r\nhello\r\n0\r\n\r\n")
     = Some "hello");
  (* The gaps. *)
  check "leading space request line rejected"
    (is_error " GET / HTTP/1.1\r\nhost: x\r\n\r\n");
  check "leading tab request line rejected"
    (is_error "\tGET / HTTP/1.1\r\nhost: x\r\n\r\n");
  check "trailing space after version rejected"
    (is_error "GET / HTTP/1.1 \r\nhost: x\r\n\r\n");
  check "trailing tab after version rejected"
    (is_error "GET / HTTP/1.1\t\r\nhost: x\r\n\r\n");
  check "chunked with content-length rejected te first"
    (is_error
       (post
          "transfer-encoding: chunked\r\ncontent-length: 5\r\n"
          "5\r\nhello\r\n0\r\n\r\n"));
  check "chunked with content-length rejected cl first"
    (is_error
       (post
          "content-length: 5\r\ntransfer-encoding: chunked\r\n"
          "5\r\nhello\r\n0\r\n\r\n"));
  check "content-length merged agreeing accepted"
    (body_of (post "content-length: 5, 5\r\n" "helloEXTRA")
     = Some "hello");
  check "content-length merged tight accepted"
    (body_of (post "content-length: 5,5\r\n" "hello") = Some "hello");
  check "content-length merged plus duplicate accepted"
    (body_of
       (post "content-length: 5, 5\r\ncontent-length: 5\r\n" "hello")
     = Some "hello");
  check "content-length plus sign rejected"
    (is_error (post "content-length: +5\r\n" "hello"));
  check "content-length hex rejected"
    (is_error (post "content-length: 0x5\r\n" "hello"));
  check "content-length underscore rejected"
    (is_error (post "content-length: 5_0\r\n" (String.make 50 'x')));
  if !failures = [] then
    Printf.printf "test_par813 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par813 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
