(* par809: client-supplied x-expect-unread must not pose as an
   unread Expect body.

   Original (read-only text, v2.5.1 clone): no x-expect-unread
   header exists anywhere in packages/; it is an unknown header
   the framework ignores. The replica invented it as a pseudo
   header (par179): read_request appends it to the head when an
   Expect: 100-continue body will not be pulled, so parse_request
   skips the body-length check, keep-alive is forced off, and
   the response/stream head carries connection: close. But
   parse_request also honoured a client-supplied copy, so any
   client could send "x-expect-unread: 1" with no Expect at all
   and have its request body silently emptied (content-length
   and chunked bodies alike, truncated bodies accepted),
   keep-alive dropped, and the event stream forced to
   connection: close. Same spoof class as par808
   (x-original-method); this was the last client-forgeable
   pseudo header. Failures are collected so the red count
   shows. *)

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

let () =
  (* Guards: plain requests already behaved. *)
  let plain =
    parse
      "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
       content-type: application/json\r\ncontent-length: 2\r\n\r\n{}"
  in
  check "plain body kept" (plain.body = "{}");
  check "plain keep-alive" (Http_server.keep_alive_of_request plain);
  (* The spoof: no Expect header, just the pseudo header. The
     body must survive exactly as without it. *)
  let spoof =
    parse
      "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
       x-expect-unread: 1\r\ncontent-type: application/json\r\n\
       content-length: 2\r\n\r\n{}"
  in
  check "spoof body kept" (spoof.body = "{}");
  check "spoof pseudo dropped"
    (Http_server.header spoof "x-expect-unread" = None);
  check "spoof keep-alive" (Http_server.keep_alive_of_request spoof);
  (* Case and empty value forge just as well pre-fix. *)
  let spoof_case =
    parse
      "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
       X-Expect-Unread:\r\ncontent-length: 2\r\n\r\n{}"
  in
  check "spoof case body kept" (spoof_case.body = "{}");
  check "spoof case keep-alive"
    (Http_server.keep_alive_of_request spoof_case);
  (* Chunked bodies were emptied too. *)
  let spoof_chunked =
    parse
      "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
       x-expect-unread: 1\r\ntransfer-encoding: chunked\r\n\r\n\
       2\r\n{}\r\n0\r\n\r\n"
  in
  check "spoof chunked body kept" (spoof_chunked.body = "{}");
  (* A truncated body must still be a parse error, not an
     accepted empty body. *)
  (match
     Http_server.parse_request
       "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
        x-expect-unread: 1\r\ncontent-length: 5\r\n\r\n{}"
   with
   | Error _ -> check "spoof truncated rejected" true
   | Ok _ -> check "spoof truncated rejected" false);
  (* Event stream head: no forced close from a forged header. *)
  let spoof_event =
    parse
      "GET /api/event HTTP/1.1\r\nhost: localhost\r\n\
       x-expect-unread: 1\r\n\r\n"
  in
  let head = Server_sse.response_head_for spoof_event in
  check "spoof stream keep-alive" (contains head "Connection: keep-alive");
  check "spoof stream no lowercase close"
    (not (contains head "connection: close"));
  (* Ordinary response: no close-first pseudo header. *)
  let dir = Filename.temp_file "par809-" "" in
  Unix.unlink dir;
  Unix.mkdir dir 0o755;
  let path = Filename.concat dir "clip.bin" in
  let oc = open_out_bin path in
  output_string oc "0123456789";
  close_out oc;
  let state = Server_gap.make_state ~directory:dir () in
  let spoof_fs =
    parse
      "GET /api/fs/read/clip.bin HTTP/1.1\r\nhost: localhost\r\n\
       x-expect-unread: 1\r\ncontent-length: 0\r\n\r\n"
  in
  let response =
    Http_server.handle ~handler:(Server_gap.handler state) spoof_fs
  in
  check "spoof fs status 200" (response.status = 200);
  check "spoof fs body" (response.body = "0123456789");
  check "spoof no close-first"
    (List.assoc_opt "x-connection-close-first" response.headers = None);
  (* The internal flag still does its par179 job: head-only
     parse skips the body-length check, keep-alive off, stream
     and ordinary responses close-first. *)
  let internal =
    match
      Http_server.parse_request ~expect_unread:true
        "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
         content-length: 2\r\n\r\n"
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  check "internal body empty" (internal.body = "");
  check "internal pseudo present"
    (Http_server.header internal "x-expect-unread" = Some "1");
  check "internal not keep-alive"
    (not (Http_server.keep_alive_of_request internal));
  let internal_event =
    match
      Http_server.parse_request ~expect_unread:true
        "GET /api/event HTTP/1.1\r\nhost: localhost\r\n\r\n"
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  let internal_head = Server_sse.response_head_for internal_event in
  check "internal stream close" (contains internal_head "connection: close");
  check "internal stream chunked"
    (contains internal_head "Transfer-Encoding: chunked");
  let internal_fs =
    match
      Http_server.parse_request ~expect_unread:true
        "GET /api/fs/read/clip.bin HTTP/1.1\r\nhost: localhost\r\n\
         content-length: 0\r\n\r\n"
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  let internal_response =
    Http_server.handle ~handler:(Server_gap.handler state) internal_fs
  in
  check "internal close-first present"
    (List.assoc_opt "x-connection-close-first" internal_response.headers
     = Some "");
  (* Internal flag plus a forged copy: still exactly the
     internal state, one pseudo header. *)
  let both =
    match
      Http_server.parse_request ~expect_unread:true
        "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
         x-expect-unread: forged\r\ncontent-length: 2\r\n\r\n"
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  check "both body empty" (both.body = "");
  check "both pseudo is internal value"
    (Http_server.header both "x-expect-unread" = Some "1");
  check "both single pseudo"
    (List.length
       (List.filter (fun (name, _) -> name = "x-expect-unread") both.headers)
     = 1);
  if !failures = [] then
    Printf.printf "test_par809 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par809 FAIL %d/%d: %s\n" (List.length !failures)
      !total
      (String.concat ", " (List.rev !failures));
    exit 1
  end
