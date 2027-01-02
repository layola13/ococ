(* par179: event/subscribe dual-serve vs original v2.5.1
   (fresh HOME + git project per side, Basic auth, raw sockets,
   127.0.0.1 probes only; ~190 cases over six probe rounds plus
   a live-event round):
   - Already matched: types matrix (empty/comma/encoded/NUL/
     rpc forms/dup), location/directory scoping (global feed),
     case-insensitive static segment, double slash, HEAD,
     auth variants, origin, accept-encoding, last-event-id,
     HTTP/1.0 stream, live create/patch/delete filtering with
     two subscribers.
     Remaining diffs are known: legacy Web bundle fidelity,
     Node bare-404/OPTIONS chunked framing, header case/order.
   - Diff fixed: Connection: close on the event stream echoes
     connection: close with chunked framing (was keep-alive);
     same for the session.log follow head.
   - Diff fixed: Expect semantics. A non-100-continue Expect on
     HTTP/1.1 is a bare 417 before routing/auth (HEAD gets no
     chunked body); token boundaries matter (x100-continuex is
     not valid, "x, 100-continue" is). For 100-continue the
     body is only pulled (100 sent) when the route declares a
     payload and auth/content-type pass; other requests answer
     from the head alone with connection: close. HTTP/1.0
     Expect never gets 100/417 but still answers head-only.
   - Residuals: no-Expect withheld body on non-payload routes
     (original answers immediately and drains), pre-body
     handler validations (unknown session prompt), heap-dump. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par179: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let request_of ?(version = "HTTP/1.1") ?(expect_unread = false) method_
    path headers =
  match
    Http_server.parse_request ~expect_unread
      (Printf.sprintf "%s %s %s\r\nhost: localhost\r\n%s\r\n" method_ path
         version headers)
  with
  | Ok request -> request
  | Error message -> failwith message

let () =
  (* stream head connection disposition *)
  let head_close =
    Server_sse.response_head_for
      (request_of "GET" "/api/event" "connection: close\r\n")
  in
  check "close echoes close" (contains head_close "Connection: close");
  check "close still chunked"
    (contains head_close "Transfer-Encoding: chunked");
  let head_mixed =
    Server_sse.response_head_for
      (request_of "GET" "/api/event" "connection: keep-alive, close\r\n")
  in
  check "mixed close wins" (contains head_mixed "Connection: close");
  let head_alive =
    Server_sse.response_head_for
      (request_of "GET" "/api/event" "connection: keep-alive\r\n")
  in
  check "keep-alive echoes"
    (contains head_alive "Connection: keep-alive");
  (* unread Expect body forces close *)
  let unread = request_of ~expect_unread:true "GET" "/api/event" "" in
  check "unread not keep-alive"
    (not (Http_server.keep_alive_of_request unread));
  let unread_head = Server_sse.response_head_for unread in
  check "unread stream close" (contains unread_head "connection: close");
  check "unread stream chunked"
    (contains unread_head "Transfer-Encoding: chunked");
  (* head-only parse skips body-length check *)
  (match
     Http_server.parse_request ~expect_unread:true
       "POST /api/session HTTP/1.1\r\nhost: localhost\r\n\
        content-length: 2\r\n\r\n"
   with
   | Ok request -> check "unread body empty" (request.body = "")
   | Error message -> failwith message);
  (* 417 rendering *)
  let r417 = Http_server.expectation_failed_response true false in
  check "417 status" (contains r417 "417 Expectation Failed");
  check "417 keep-alive" (contains r417 "Connection: keep-alive");
  check "417 chunked empty"
    (contains r417 "Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n");
  let r417_close = Http_server.expectation_failed_response false false in
  check "417 close" (contains r417_close "Connection: close");
  let r417_head = Http_server.expectation_failed_response true true in
  check "417 head no chunked" (not (contains r417_head "chunked"));
  (* payload classification *)
  List.iter
    (fun (operation, expected) ->
      check
        ("payload " ^ operation)
        (Http_server.route_has_payload operation = expected))
    [
      ("session.create", true);
      ("experimental.config.update", true);
      ("experimental.fs.write", true);
      ("session.form.create", true);
      ("experimental.generate.text", true);
      ("experimental.integration.oauth.complete", true);
      (* machine.file.ticket declares query only, no payload
         (protocol/groups/machine.ts); instructions.entry.put
         declares payload { value } (groups/session.ts). *)
      ("experimental.machine.file.ticket", false);
      ("experimental.session.instructions.entry.put", true);
      ("event.subscribe", false);
      ("location.reload", false);
      ("credential.activate", false);
      ("session.interrupt", false);
    ]
