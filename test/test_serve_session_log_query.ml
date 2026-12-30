(* serve experimental.session.log query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts session.log query Struct in
   field order after (optional NumberFromString decodeTo
   Event.Seq = Int >= 0), follow (optional BooleanFromString =
   Literals ["true"; "false"]). Query decode runs before the
   handler, so a bad query beats SessionNotFoundError, and a
   scalar field given repeated or bracket keys (field[]=,
   field[0]=, field[foo]=, plain+bracket) decodes as an
   array/object and fails at that field: Expected string for
   the number field (same convention as session.asset limit /
   session.diff context), Expected "true" | "false" for the
   boolean field (same convention as session.asset
   counts/distinct and the existing duplicate-boolean wording).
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
      "ses_logq"
  in
  ignore (Session_store.put store session);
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
  let log = "/api/experimental/session/ses_logq/log" in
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
  expect "log no query" log 200 "log.synced";
  expect "log after 0" (log ^ "?after=0") 200 "log.synced";
  expect "log after large" (log ^ "?after=999999") 200 "log.synced";
  expect "log after+follow false" (log ^ "?after=3&follow=false") 200
    "log.synced";
  expect "log follow true" (log ^ "?follow=true") 200 "log.synced";
  expect "log follow false" (log ^ "?follow=false") 200 "log.synced";
  (* NumberFromString is JS Number(): hex and exponent forms
     decode, surrounding space is trimmed, empty is 0 *)
  expect "log after hex" (log ^ "?after=0x10") 200 "log.synced";
  expect "log after exponent" (log ^ "?after=1e2") 200 "log.synced";
  expect "log after spaced" (log ^ "?after=%2012%20") 200 "log.synced";
  expect "log after empty" (log ^ "?after=") 200 "log.synced";
  expect "log unknown keys ignored" (log ^ "?foo=bar&foo[]=bar") 200
    "log.synced";
  expect "log legal unknown session"
    "/api/experimental/session/ses_nope/log?after=3&follow=false" 404
    "SessionNotFoundError";
  (* single bad values already decode-fail *)
  expect "after negative" (log ^ "?after=-1") 400
    "Expected a value greater than or equal to 0\\n  at [\\\"after\\\"]";
  expect "after fractional" (log ^ "?after=1.5") 400
    "Expected an integer\\n  at [\\\"after\\\"]";
  expect "after word" (log ^ "?after=abc") 400
    "Expected an integer\\n  at [\\\"after\\\"]";
  expect "after underscore" (log ^ "?after=1_000") 400
    "Expected an integer\\n  at [\\\"after\\\"]";
  expect "after Infinity" (log ^ "?after=Infinity") 400
    "Expected an integer\\n  at [\\\"after\\\"]";
  expect "follow yes" (log ^ "?follow=yes") 400 (q_bool "follow");
  expect "follow empty" (log ^ "?follow=") 400 (q_bool "follow");
  expect "follow True" (log ^ "?follow=True") 400 (q_bool "follow");
  (* repeated / bracket scalar keys fail at the field *)
  expect "after dup" (log ^ "?after=1&after=2") 400 (q_string "after");
  expect "after dup second bad" (log ^ "?after=1&after=-1") 400
    (q_string "after");
  expect "after dup first bad" (log ^ "?after=-1&after=1") 400
    (q_string "after");
  expect "after bracket empty" (log ^ "?after[]=12") 400 (q_string "after");
  expect "after bracket index" (log ^ "?after[0]=12") 400 (q_string "after");
  expect "after bracket key" (log ^ "?after[foo]=12") 400 (q_string "after");
  expect "after plain+bracket" (log ^ "?after=12&after[]=13") 400
    (q_string "after");
  expect "after bracket repeated" (log ^ "?after[]=12&after[]=13") 400
    (q_string "after");
  expect "after encoded bracket" (log ^ "?after%5B%5D=12") 400
    (q_string "after");
  expect "follow dup" (log ^ "?follow=true&follow=false") 400
    (q_bool "follow");
  expect "follow bracket empty" (log ^ "?follow[]=true") 400 (q_bool "follow");
  expect "follow bracket index" (log ^ "?follow[0]=true") 400
    (q_bool "follow");
  expect "follow bracket key" (log ^ "?follow[foo]=true") 400
    (q_bool "follow");
  expect "follow plain+bracket" (log ^ "?follow=true&follow[]=false") 400
    (q_bool "follow");
  expect "follow encoded bracket" (log ^ "?follow%5B%5D=true") 400
    (q_bool "follow");
  (* schema field order after, follow *)
  expect "order after dup beats follow bad"
    (log ^ "?after=1&after=2&follow=yes") 400 (q_string "after");
  expect "order after bad beats follow bracket"
    (log ^ "?after=-1&follow[]=true") 400
    "Expected a value greater than or equal to 0\\n  at [\\\"after\\\"]";
  expect "order after bracket beats follow bad"
    (log ^ "?after[]=12&follow=yes") 400 (q_string "after");
  expect "order follow bracket after legal after"
    (log ^ "?after=12&follow[]=true") 400 (q_bool "follow");
  (* decode before handler: bad query on unknown session is 400 *)
  expect "bad after bracket beats unknown session"
    "/api/experimental/session/ses_nope/log?after[]=12" 400 (q_string "after");
  expect "bad after dup beats unknown session"
    "/api/experimental/session/ses_nope/log?after=1&after=2" 400
    (q_string "after");
  expect "bad follow bracket beats unknown session"
    "/api/experimental/session/ses_nope/log?follow[]=true" 400
    (q_bool "follow");
  (match !failures with
   | [] ->
       Printf.printf "test_serve_session_log_query ok (%d checks)\n" !total
   | failures ->
       Printf.printf "test_serve_session_log_query RED %d/%d:\n"
         (List.length failures) !total;
       List.iter (Printf.printf "  FAIL %s\n") (List.rev failures);
       exit 1)
