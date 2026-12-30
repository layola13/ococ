(* serve session.export query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts session.export
   GET /api/experimental/session/:sessionID/export query
   { sanitize: optional BooleanFromString } -- the only
   query field, no location. sanitize is a scalar on the
   wire, so a repeated or bracket key (sanitize[]=,
   sanitize[0]=, sanitize[foo]=, plain+bracket mixes,
   percent-encoded brackets) decodes as an array/object
   and fails at its field -- Expected "true" | "false",
   kind Query -- before the handler, the same wording as
   a decoded non-boolean value. Params decode (sessionID
   ses prefix) still runs first. A query that decodes
   reaches the handler: with a fake ses id that is
   SessionNotFoundError 404, never an export of a real
   session. Unknown keys (and a scalar location, which
   this operation does not declare) are ignored.
   Failures are collected so the red-probe count is
   visible. *)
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
  let ctx =
    Server_handlers.make_context ~directory:"/tmp" ~project_id:"proj_1"
      ~version:"2.6.6" store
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
  let base = "/api/experimental/session/ses_fake123/export" in
  let expect name query status needle =
    let r = call (base ^ query) in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = status && contains r.body needle)
  in
  let sanitize_expected =
    {|Expected \"true\" | \"false\"\n  at [\"sanitize\"]|}
  in
  (* Decoded queries reach the handler (fake id: 404). *)
  expect "no query" "" 404 "SessionNotFoundError";
  expect "sanitize true" "?sanitize=true" 404 "SessionNotFoundError";
  expect "sanitize false" "?sanitize=false" 404 "SessionNotFoundError";
  expect "unknown keys ignored"
    "?bogus=1&bogus=2&bogus[]=3&sanitize=true" 404 "SessionNotFoundError";
  expect "scalar location ignored" "?location=foo&sanitize=true" 404
    "SessionNotFoundError";
  (* Decoded non-boolean values already fail Query. *)
  expect "sanitize yes" "?sanitize=yes" 400 sanitize_expected;
  expect "sanitize empty" "?sanitize=" 400 sanitize_expected;
  expect "sanitize TRUE" "?sanitize=TRUE" 400 sanitize_expected;
  expect "sanitize 1" "?sanitize=1" 400 sanitize_expected;
  (* Repeated sanitize fails the same way, whichever value
     comes first -- it must not export on the first. *)
  expect "dup sanitize true false" "?sanitize=true&sanitize=false" 400
    sanitize_expected;
  expect "dup sanitize false true" "?sanitize=false&sanitize=true" 400
    sanitize_expected;
  expect "dup sanitize true true" "?sanitize=true&sanitize=true" 400
    sanitize_expected;
  expect "dup sanitize bad first" "?sanitize=yes&sanitize=true" 400
    sanitize_expected;
  (* Bracket sanitize fails the same way, bracket-only
     included (it must not be ignored into a plain,
     unsanitized export). *)
  expect "bracket sanitize" "?sanitize[]=true" 400 sanitize_expected;
  expect "bracket index sanitize" "?sanitize[0]=true" 400 sanitize_expected;
  expect "bracket key sanitize" "?sanitize[foo]=true" 400 sanitize_expected;
  expect "encoded bracket sanitize" "?sanitize%5B%5D=true" 400
    sanitize_expected;
  expect "encoded bracket index sanitize" "?sanitize%5B0%5D=true" 400
    sanitize_expected;
  expect "plain+bracket sanitize" "?sanitize=true&sanitize[]=false" 400
    sanitize_expected;
  expect "bracket+plain sanitize" "?sanitize[]=true&sanitize=false" 400
    sanitize_expected;
  expect "scalar beats bad plain+bracket" "?sanitize=yes&sanitize[]=true"
    400 sanitize_expected;
  expect "dup bracket sanitize" "?sanitize[]=true&sanitize[]=false" 400
    sanitize_expected;
  expect "bracket sanitize empty value" "?sanitize[]=" 400 sanitize_expected;
  expect "kind Query" "?sanitize[]=true" 400 "\"kind\":\"Query\"";
  (* Params decode still runs ahead of query decode. *)
  let r = call "/api/experimental/session/xxx/export?sanitize[]=true" in
  check
    (Printf.sprintf "params beats bracket sanitize (got %d %s)" r.status
       (String.sub r.body 0 (min 200 (String.length r.body))))
    (r.status = 400
    && contains r.body {|Expected a string starting with \"ses\"|}
    && contains r.body "\"kind\":\"Params\"");
  if !failures = [] then
    Printf.printf "test_serve_export_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_export_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
