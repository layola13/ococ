(* serve session.diff query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts session.diff query Struct in
   field order from (optional SessionMessage.ID), to (optional
   SessionMessage.ID), context (optional NumberFromString ->
   NonNegativeInt); schema/session-message.ts ID is
   String.check(isStartingWith "msg_"). Query decode runs before
   the handler, so a bad query beats SessionNotFoundError /
   MessageNotFoundError, and a scalar field given repeated or
   bracket keys (from[]=, from[0]=, from[foo]=, plain+bracket)
   decodes as an array/object and fails Expected string at that
   field, same convention as session.asset messageID/limit.
   Failures are collected so the red-probe count is visible. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let () =
  let store = Session_store.create_store () in
  let session =
    Session.create
      ~location:{ Session.directory = "/work"; workspaceID = None }
      "ses_diffq"
  in
  ignore (Session_store.put store session);
  ignore (Session.add_message session (Message.user ~id:"msg_user1" "hi"));
  ignore (Session.add_message session (Message.user ~id:"msg_user2" "again"));
  let ctx =
    Server_handlers.make_context ~directory:"/work" ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let call path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let base = "/api/session/ses_diffq/diff" in
  let expect name path status needle =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && contains r.body needle)
  in
  let q_string field =
    Printf.sprintf "Expected string\\n  at [\\\"%s\\\"]" field
  in
  let q_prefix field =
    Printf.sprintf
      "Expected a string starting with \\\"msg_\\\"\\n  at [\\\"%s\\\"]" field
  in
  (* legal forms reach the handler *)
  expect "no query" base 200 "\"data\"";
  expect "from" (base ^ "?from=msg_user1") 200 "\"data\"";
  expect "to" (base ^ "?to=msg_user2") 200 "\"data\"";
  expect "from+to+context"
    (base ^ "?from=msg_user1&to=msg_user2&context=3") 200 "\"data\"";
  expect "context 0" (base ^ "?context=0") 200 "\"data\"";
  (* NumberFromString is JS Number(): empty is 0, hex and
     exponent forms decode, surrounding space is trimmed *)
  expect "context empty" (base ^ "?context=") 200 "\"data\"";
  expect "context hex" (base ^ "?context=0x10") 200 "\"data\"";
  expect "context exponent" (base ^ "?context=1e2") 200 "\"data\"";
  expect "context spaced" (base ^ "?context=%203%20") 200 "\"data\"";
  expect "unknown keys ignored" (base ^ "?foo=bar&foo[]=bar") 200 "\"data\"";
  (* msg_ alone decodes; the handler reports it missing *)
  expect "from msg_ only" (base ^ "?from=msg_") 404 "MessageNotFoundError";
  expect "legal unknown session" "/api/session/ses_nope/diff?context=1" 404
    "SessionNotFoundError";
  (* single bad values already decode-fail *)
  expect "from bad prefix" (base ^ "?from=bad") 400 (q_prefix "from");
  expect "from empty" (base ^ "?from=") 400 (q_prefix "from");
  expect "to bad prefix" (base ^ "?to=bad") 400 (q_prefix "to");
  expect "context negative" (base ^ "?context=-1") 400
    "Expected a value greater than or equal to 0\\n  at [\\\"context\\\"]";
  expect "context fractional" (base ^ "?context=1.5") 400
    "Expected an integer\\n  at [\\\"context\\\"]";
  expect "context word" (base ^ "?context=abc") 400
    "Expected an integer\\n  at [\\\"context\\\"]";
  expect "context underscore" (base ^ "?context=1_000") 400
    "Expected an integer\\n  at [\\\"context\\\"]";
  expect "context Infinity" (base ^ "?context=Infinity") 400
    "Expected an integer\\n  at [\\\"context\\\"]";
  (* repeated / bracket scalar keys fail Expected string *)
  expect "from dup" (base ^ "?from=msg_user1&from=msg_user2") 400
    (q_string "from");
  expect "from dup second bad" (base ^ "?from=msg_user1&from=bad") 400
    (q_string "from");
  expect "from dup first bad" (base ^ "?from=bad&from=msg_user1") 400
    (q_string "from");
  expect "from bracket empty" (base ^ "?from[]=msg_user1") 400
    (q_string "from");
  expect "from bracket index" (base ^ "?from[0]=msg_user1") 400
    (q_string "from");
  expect "from bracket key" (base ^ "?from[foo]=msg_user1") 400
    (q_string "from");
  expect "from plain+bracket" (base ^ "?from=msg_user1&from[]=msg_user2")
    400 (q_string "from");
  expect "from bracket repeated" (base ^ "?from[]=msg_user1&from[]=msg_user2")
    400 (q_string "from");
  expect "from encoded bracket" (base ^ "?from%5B%5D=msg_user1") 400
    (q_string "from");
  expect "to dup" (base ^ "?to=msg_user1&to=msg_user2") 400 (q_string "to");
  expect "to bracket empty" (base ^ "?to[]=msg_user2") 400 (q_string "to");
  expect "to bracket key" (base ^ "?to[foo]=msg_user2") 400 (q_string "to");
  expect "to plain+bracket" (base ^ "?to=msg_user2&to[0]=msg_user1") 400
    (q_string "to");
  expect "context dup" (base ^ "?context=1&context=2") 400
    (q_string "context");
  expect "context dup second bad" (base ^ "?context=1&context=-1") 400
    (q_string "context");
  expect "context bracket empty" (base ^ "?context[]=3") 400
    (q_string "context");
  expect "context bracket key" (base ^ "?context[foo]=3") 400
    (q_string "context");
  expect "context plain+bracket" (base ^ "?context=3&context[]=4") 400
    (q_string "context");
  (* schema field order from, to, context *)
  expect "order from dup beats to bad"
    (base ^ "?from=msg_user1&from=msg_user2&to=bad") 400 (q_string "from");
  expect "order from bad beats to dup"
    (base ^ "?from=bad&to=msg_user1&to=msg_user2") 400 (q_prefix "from");
  expect "order to dup beats context bad"
    (base ^ "?to=msg_user1&to=msg_user2&context=-1") 400 (q_string "to");
  expect "order to bad beats context dup"
    (base ^ "?to=bad&context=1&context=2") 400 (q_prefix "to");
  expect "order from bracket beats context bad"
    (base ^ "?from[]=msg_user1&context=abc") 400 (q_string "from");
  (* decode before handler: bad query on unknown session is 400 *)
  expect "bad query beats unknown session"
    "/api/session/ses_nope/diff?from[]=msg_user1" 400 (q_string "from");
  expect "bad context beats unknown session"
    "/api/session/ses_nope/diff?context[]=3" 400 (q_string "context");
  (match !failures with
   | [] -> Printf.printf "test_serve_session_diff_query ok (%d checks)\n" !total
   | failures ->
       Printf.printf "test_serve_session_diff_query RED %d/%d:\n"
         (List.length failures) !total;
       List.iter (Printf.printf "  FAIL %s\n") (List.rev failures);
       exit 1)
