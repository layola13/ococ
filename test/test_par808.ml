(* par808: client-supplied x-original-method must not suppress
   fs Range (fs.read through serve_file_bytes).

   Original (read-only text): handlers/fs.ts serveFile reads
   the range only for GET (request.method === "GET"); there is
   no x-original-method header in the original at all, so a GET
   carrying one is an ordinary GET and its Range applies
   (206, or 416 when unsatisfiable, per server/src/range.ts).

   The replica routes HEAD as GET and rides the original
   method along in a pseudo header x-original-method so
   serve_file_bytes can tell a real HEAD (range ignored,
   whole-body length, empty body) from a GET. But
   parse_request kept a client-supplied x-original-method, so
   a plain GET with "x-original-method: HEAD" was mistaken
   for a HEAD and its Range silently dropped to a 200 whole
   body. The other pseudo headers are already guarded this
   way (x-raw-path and x-ococ-remote-loopback are dropped at
   parse, x-http-version is prepended over any client copy);
   x-original-method was the one left spoofable. It also
   gates the buffered /api/event gzip fallback (= None
   check), so any client copy, even empty, suppressed that.
   Failures are collected so the red count shows. *)

open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name condition =
  incr total;
  if not condition then failures := name :: !failures

let () =
  let dir = Filename.temp_file "par808-" "" in
  Unix.unlink dir;
  Unix.mkdir dir 0o755;
  let path = Filename.concat dir "clip.bin" in
  let oc = open_out_bin path in
  output_string oc "0123456789";
  close_out oc;
  let state = Server_gap.make_state ~directory:dir () in
  let call method_ headers =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s /api/fs/read/clip.bin HTTP/1.1\r\nhost: \
              localhost\r\n%scontent-length: 0\r\n\r\n"
             method_ headers)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let header (r : Http_server.response) name = List.assoc_opt name r.headers in
  let expect_range name headers body content_range =
    let r = call "GET" headers in
    check (name ^ " status 206") (r.status = 206);
    check (name ^ " body") (r.body = body);
    check (name ^ " content-range")
      (header r "content-range" = Some content_range)
  in
  (* Guards: plain GET ranges already worked. *)
  expect_range "plain range" "range: bytes=2-5\r\n" "2345" "bytes 2-5/10";
  (* The spoof: a client x-original-method on a GET is not a
     HEAD, so the range applies exactly as without it. *)
  expect_range "spoof HEAD range"
    "x-original-method: HEAD\r\nrange: bytes=2-5\r\n" "2345" "bytes 2-5/10";
  expect_range "spoof HEAD suffix"
    "x-original-method: HEAD\r\nrange: bytes=-3\r\n" "789" "bytes 7-9/10";
  expect_range "spoof HEAD open-ended"
    "x-original-method: HEAD\r\nrange: bytes=8-\r\n" "89" "bytes 8-9/10";
  expect_range "spoof empty range"
    "x-original-method:\r\nrange: bytes=0-0\r\n" "0" "bytes 0-0/10";
  let unsat =
    call "GET" "x-original-method: HEAD\r\nrange: bytes=20-30\r\n"
  in
  check "spoof HEAD unsatisfiable status 416" (unsat.status = 416);
  check "spoof HEAD unsatisfiable content-range"
    (header unsat "content-range" = Some "bytes */10");
  check "spoof HEAD unsatisfiable empty body" (unsat.body = "");
  (* A real HEAD still ignores Range: whole-body length, no
     body, no content-range. *)
  let head = call "HEAD" "range: bytes=2-5\r\n" in
  check "real HEAD status 200" (head.status = 200);
  check "real HEAD empty body" (head.body = "");
  check "real HEAD content-length whole"
    (header head "content-length" = Some "10");
  check "real HEAD no content-range" (header head "content-range" = None);
  let head_plain = call "HEAD" "" in
  check "real HEAD plain status 200" (head_plain.status = 200);
  check "real HEAD plain content-length"
    (header head_plain "content-length" = Some "10");
  if !failures = [] then
    Printf.printf "test_par808 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par808 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
