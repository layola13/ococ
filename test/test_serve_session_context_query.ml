(* serve experimental.session.contextUsage/contextRaw query
   decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts session.contextUsage query
   Struct in field order topItems (optional NumberFromString
   check isInt, >= 1, <= 50), includeText (optional
   BooleanFromString = Literals ["true"; "false"]); and
   session.contextRaw query Struct includePrompt (optional
   BooleanFromString). Query decode runs before the handler, so
   a bad query beats SessionNotFoundError, and a scalar field
   given repeated or bracket keys (field[]=, field[0]=,
   field[foo]=, plain+bracket) decodes as an array/object and
   fails at that field: Expected string for the number field
   (same convention as session.asset limit / session.diff
   context), Expected "true" | "false" for the boolean fields
   (same convention as session.asset counts/distinct and the
   existing duplicate-boolean wording). Failures are collected
   so the red-probe count is visible. *)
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
      "ses_ctxq"
  in
  ignore (Session_store.put store session);
  ignore (Session.add_message session (Message.user ~id:"msg_user1" "hi"));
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
  let usage = "/api/experimental/session/ses_ctxq/context/usage" in
  let raw = "/api/experimental/session/ses_ctxq/context/raw" in
  let expect name path status needle =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && contains r.body needle)
  in
  let q_string field =
    Printf.sprintf "Expected string\\n  at [\\\"%s\\\"]" field
  in
  let q_bool field =
    Printf.sprintf
      "Expected \\\"true\\\" | \\\"false\\\"\\n  at [\\\"%s\\\"]" field
  in
  (* legal forms reach the handler *)
  expect "usage no query" usage 200 "\"data\"";
  expect "usage topItems 1" (usage ^ "?topItems=1") 200 "\"data\"";
  expect "usage topItems 50" (usage ^ "?topItems=50") 200 "\"data\"";
  expect "usage topItems+includeText true"
    (usage ^ "?topItems=12&includeText=true") 200 "\"data\"";
  expect "usage includeText false" (usage ^ "?includeText=false") 200
    "\"data\"";
  (* NumberFromString is JS Number(): hex and exponent forms
     decode, surrounding space is trimmed *)
  expect "usage topItems hex" (usage ^ "?topItems=0x10") 200 "\"data\"";
  expect "usage topItems exponent" (usage ^ "?topItems=1e1") 200 "\"data\"";
  expect "usage topItems spaced" (usage ^ "?topItems=%2012%20") 200 "\"data\"";
  expect "usage unknown keys ignored" (usage ^ "?foo=bar&foo[]=bar") 200
    "\"data\"";
  expect "usage legal unknown session"
    "/api/experimental/session/ses_nope/context/usage?topItems=12" 404
    "SessionNotFoundError";
  expect "raw no query" raw 200 "\"data\"";
  expect "raw includePrompt true" (raw ^ "?includePrompt=true") 200 "\"data\"";
  expect "raw includePrompt false" (raw ^ "?includePrompt=false") 200
    "\"data\"";
  expect "raw unknown keys ignored" (raw ^ "?foo[]=bar") 200 "\"data\"";
  expect "raw legal unknown session"
    "/api/experimental/session/ses_nope/context/raw?includePrompt=true" 404
    "SessionNotFoundError";
  (* single bad values already decode-fail *)
  expect "topItems 0" (usage ^ "?topItems=0") 400
    "Expected a value greater than or equal to 1\\n  at [\\\"topItems\\\"]";
  expect "topItems 51" (usage ^ "?topItems=51") 400
    "Expected a value less than or equal to 50\\n  at [\\\"topItems\\\"]";
  expect "topItems negative" (usage ^ "?topItems=-1") 400
    "Expected a value greater than or equal to 1\\n  at [\\\"topItems\\\"]";
  (* empty is JS Number("") = 0, below the range *)
  expect "topItems empty" (usage ^ "?topItems=") 400
    "Expected a value greater than or equal to 1\\n  at [\\\"topItems\\\"]";
  expect "topItems fractional" (usage ^ "?topItems=1.5") 400
    "Expected an integer\\n  at [\\\"topItems\\\"]";
  expect "topItems word" (usage ^ "?topItems=abc") 400
    "Expected an integer\\n  at [\\\"topItems\\\"]";
  expect "topItems underscore" (usage ^ "?topItems=1_000") 400
    "Expected an integer\\n  at [\\\"topItems\\\"]";
  expect "topItems Infinity" (usage ^ "?topItems=Infinity") 400
    "Expected an integer\\n  at [\\\"topItems\\\"]";
  expect "includeText yes" (usage ^ "?includeText=yes") 400
    (q_bool "includeText");
  expect "includeText empty" (usage ^ "?includeText=") 400
    (q_bool "includeText");
  expect "includeText True" (usage ^ "?includeText=True") 400
    (q_bool "includeText");
  expect "includePrompt yes" (raw ^ "?includePrompt=yes") 400
    (q_bool "includePrompt");
  expect "includePrompt empty" (raw ^ "?includePrompt=") 400
    (q_bool "includePrompt");
  (* repeated / bracket scalar keys fail at the field *)
  expect "topItems dup" (usage ^ "?topItems=1&topItems=2") 400
    (q_string "topItems");
  expect "topItems dup second bad" (usage ^ "?topItems=1&topItems=51") 400
    (q_string "topItems");
  expect "topItems dup first bad" (usage ^ "?topItems=51&topItems=1") 400
    (q_string "topItems");
  expect "topItems bracket empty" (usage ^ "?topItems[]=12") 400
    (q_string "topItems");
  expect "topItems bracket index" (usage ^ "?topItems[0]=12") 400
    (q_string "topItems");
  expect "topItems bracket key" (usage ^ "?topItems[foo]=12") 400
    (q_string "topItems");
  expect "topItems plain+bracket" (usage ^ "?topItems=12&topItems[]=13") 400
    (q_string "topItems");
  expect "topItems bracket repeated"
    (usage ^ "?topItems[]=12&topItems[]=13") 400 (q_string "topItems");
  expect "topItems encoded bracket" (usage ^ "?topItems%5B%5D=12") 400
    (q_string "topItems");
  expect "includeText dup" (usage ^ "?includeText=true&includeText=false")
    400 (q_bool "includeText");
  expect "includeText bracket empty" (usage ^ "?includeText[]=true") 400
    (q_bool "includeText");
  expect "includeText bracket index" (usage ^ "?includeText[0]=true") 400
    (q_bool "includeText");
  expect "includeText bracket key" (usage ^ "?includeText[foo]=true") 400
    (q_bool "includeText");
  expect "includeText plain+bracket"
    (usage ^ "?includeText=true&includeText[]=false") 400
    (q_bool "includeText");
  expect "includeText encoded bracket" (usage ^ "?includeText%5B%5D=true")
    400 (q_bool "includeText");
  expect "includePrompt dup" (raw ^ "?includePrompt=true&includePrompt=false")
    400 (q_bool "includePrompt");
  expect "includePrompt bracket empty" (raw ^ "?includePrompt[]=true") 400
    (q_bool "includePrompt");
  expect "includePrompt bracket index" (raw ^ "?includePrompt[0]=true") 400
    (q_bool "includePrompt");
  expect "includePrompt bracket key" (raw ^ "?includePrompt[foo]=true") 400
    (q_bool "includePrompt");
  expect "includePrompt plain+bracket"
    (raw ^ "?includePrompt=true&includePrompt[]=false") 400
    (q_bool "includePrompt");
  expect "includePrompt encoded bracket" (raw ^ "?includePrompt%5B%5D=true")
    400 (q_bool "includePrompt");
  (* schema field order topItems, includeText *)
  expect "order topItems dup beats includeText bad"
    (usage ^ "?topItems=1&topItems=2&includeText=yes") 400
    (q_string "topItems");
  expect "order topItems bad beats includeText bracket"
    (usage ^ "?topItems=0&includeText[]=true") 400
    "Expected a value greater than or equal to 1\\n  at [\\\"topItems\\\"]";
  expect "order topItems bracket beats includeText bad"
    (usage ^ "?topItems[]=12&includeText=yes") 400 (q_string "topItems");
  expect "order includeText bracket after legal topItems"
    (usage ^ "?topItems=12&includeText[]=true") 400 (q_bool "includeText");
  (* decode before handler: bad query on unknown session is 400 *)
  expect "bad topItems bracket beats unknown session"
    "/api/experimental/session/ses_nope/context/usage?topItems[]=12" 400
    (q_string "topItems");
  expect "bad topItems dup beats unknown session"
    "/api/experimental/session/ses_nope/context/usage?topItems=1&topItems=2"
    400 (q_string "topItems");
  expect "bad includeText bracket beats unknown session"
    "/api/experimental/session/ses_nope/context/usage?includeText[]=true"
    400 (q_bool "includeText");
  expect "bad includePrompt bracket beats unknown session"
    "/api/experimental/session/ses_nope/context/raw?includePrompt[]=true"
    400 (q_bool "includePrompt");
  (match !failures with
   | [] ->
       Printf.printf "test_serve_session_context_query ok (%d checks)\n" !total
   | failures ->
       Printf.printf "test_serve_session_context_query RED %d/%d:\n"
         (List.length failures) !total;
       List.iter (Printf.printf "  FAIL %s\n") (List.rev failures);
       exit 1)
