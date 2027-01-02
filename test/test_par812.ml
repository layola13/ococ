(* par812: serve request header-line whitespace exactness.

   Duplicate merging, case folding and value trimming already
   match the original's llhttp parse (par165 dual-serve vs
   clone v2.5.1: drop-list first wins, cookie joins "; ",
   the rest join ", ", names lowercased, value OWS trimmed).
   What still diverged: whitespace inside the header line
   itself. parse_headers trimmed the field name, so
   "x-custom : v" (space/tab before the colon), a line
   starting with SP/HTAB, and an obs-fold continuation line
   that happens to contain a colon were all accepted and
   routed as ordinary headers -- "host : x" even satisfied
   the HTTP/1.1 Host requirement and "content-length : 5"
   framed the body. llhttp in strict mode answers a bare
   400 for whitespace before the colon and for obs-fold
   (RFC 9112 5.2: a recipient must reject a field line with
   whitespace between field name and colon, and must reject
   or unfold obs-fold -- never reinterpret it as a new
   field). Not dual-serve this round; basis is the par165
   llhttp evidence plus RFC 9112. Failures are collected
   so the red count shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

let parse raw = Http_server.parse_request raw

let is_error raw =
  match parse raw with Error _ -> true | Ok _ -> false

let header_of raw name =
  match parse raw with
  | Ok request -> Http_server.header request name
  | Error _ -> None

let () =
  (* Guards: the aligned surface stays aligned. *)
  check "ordinary header"
    (header_of "GET / HTTP/1.1\r\nhost: x\r\nx-custom: v\r\n\r\n"
       "x-custom"
     = Some "v");
  check "no space after colon"
    (header_of "GET / HTTP/1.1\r\nhost:x\r\n\r\n" "host" = Some "x");
  check "tab after colon trimmed"
    (header_of "GET / HTTP/1.1\r\nhost:\tx\r\n\r\n" "host" = Some "x");
  check "value trailing whitespace trimmed"
    (header_of "GET / HTTP/1.1\r\nhost: x \t \r\n\r\n" "host"
     = Some "x");
  check "empty value kept"
    (header_of "GET / HTTP/1.1\r\nhost: x\r\nx-empty:\r\n\r\n"
       "x-empty"
     = Some "");
  check "duplicate joins comma"
    (header_of
       "GET / HTTP/1.1\r\nhost: x\r\nx-a: 1\r\nX-A: 2\r\n\r\n" "x-a"
     = Some "1, 2");
  check "duplicate cookie joins semicolon"
    (header_of
       "GET / HTTP/1.1\r\nhost: x\r\ncookie: a=1\r\ncookie: b=2\r\n\r\n"
       "cookie"
     = Some "a=1; b=2");
  check "duplicate authorization first wins"
    (header_of
       "GET / HTTP/1.1\r\nhost: x\r\nauthorization: one\r\n\
        authorization: two\r\n\r\n"
       "authorization"
     = Some "one");
  check "interior tab in value kept"
    (header_of "GET / HTTP/1.1\r\nhost: x\r\nx-a: 1\t2\r\n\r\n" "x-a"
     = Some "1\t2");
  check "obs-text value kept"
    (header_of "GET / HTTP/1.1\r\nhost: x\r\nx-a: caf\xc3\xa9\r\n\r\n"
       "x-a"
     = Some "caf\xc3\xa9");
  check "empty header name rejected"
    (is_error "GET / HTTP/1.1\r\nhost: x\r\n: v\r\n\r\n");
  check "space inside header name rejected"
    (is_error "GET / HTTP/1.1\r\nhost: x\r\nx custom: v\r\n\r\n");
  (* The gap: whitespace in the field line itself is a 400,
     never trimmed into a valid header. *)
  check "space before colon rejected"
    (is_error "GET / HTTP/1.1\r\nhost: x\r\nx-custom : v\r\n\r\n");
  check "tab before colon rejected"
    (is_error "GET / HTTP/1.1\r\nhost: x\r\nx-custom\t: v\r\n\r\n");
  check "leading space header line rejected"
    (is_error "GET / HTTP/1.1\r\nhost: x\r\n x-custom: v\r\n\r\n");
  check "leading tab header line rejected"
    (is_error "GET / HTTP/1.1\r\nhost: x\r\n\tx-custom: v\r\n\r\n");
  check "obs-fold continuation with colon rejected"
    (is_error
       "GET / HTTP/1.1\r\nhost: x\r\nx-a: 1\r\n folded: 2\r\n\r\n");
  check "obs-fold continuation without colon rejected"
    (is_error
       "GET / HTTP/1.1\r\nhost: x\r\nx-a: 1\r\n folded\r\n\r\n");
  check "spaced host does not satisfy host requirement"
    (is_error "GET / HTTP/1.1\r\nhost : x\r\n\r\n");
  check "spaced content-length rejected"
    (is_error
       "POST / HTTP/1.1\r\nhost: x\r\ncontent-length : 5\r\n\r\nhello");
  check "spaced pseudo header rejected not dropped"
    (is_error
       "GET / HTTP/1.1\r\nhost: x\r\nx-no-compress : 1\r\n\r\n");
  if !failures = [] then
    Printf.printf "test_par812 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par812 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
