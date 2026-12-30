(* serve session.interrupt query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts session.interrupt query
   { resume: optional BooleanFromString } -- the only query
   field, no location. resume is a scalar on the wire, so a
   repeated or bracket key (resume[]=, resume[0]=,
   resume[foo]=, plain+bracket mixes, percent-encoded
   brackets) decodes as an array/object and fails at its
   field -- Expected "true" | "false", kind Query -- before
   the handler, the same wording as a decoded non-boolean
   value. Params decode (sessionID ses prefix) still runs
   first. A query that decodes reaches the handler: with a
   fake ses id that is SessionNotFoundError 404, never an
   interrupt of a real session. Unknown keys (and a scalar
   location, which this operation does not declare) are
   ignored. Failures are collected so the red-probe count
   is visible. *)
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
             "POST %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let base = "/api/session/ses_fake123/interrupt" in
  let expect name query status needle =
    let r = call (base ^ query) in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = status && contains r.body needle)
  in
  let resume_expected = {|Expected \"true\" | \"false\"\n  at [\"resume\"]|} in
  (* Decoded queries reach the handler (fake id: 404). *)
  expect "no query" "" 404 "SessionNotFoundError";
  expect "resume true" "?resume=true" 404 "SessionNotFoundError";
  expect "resume false" "?resume=false" 404 "SessionNotFoundError";
  expect "unknown keys ignored"
    "?bogus=1&bogus=2&bogus[]=3&resume=true" 404 "SessionNotFoundError";
  expect "scalar location ignored" "?location=foo&resume=true" 404
    "SessionNotFoundError";
  (* Decoded non-boolean values already fail Query. *)
  expect "resume yes" "?resume=yes" 400 resume_expected;
  expect "resume empty" "?resume=" 400 resume_expected;
  expect "resume TRUE" "?resume=TRUE" 400 resume_expected;
  expect "resume 1" "?resume=1" 400 resume_expected;
  (* Repeated resume fails the same way, whichever value
     comes first -- it must not interrupt on the first. *)
  expect "dup resume true false" "?resume=true&resume=false" 400
    resume_expected;
  expect "dup resume false true" "?resume=false&resume=true" 400
    resume_expected;
  expect "dup resume true true" "?resume=true&resume=true" 400
    resume_expected;
  expect "dup resume bad first" "?resume=yes&resume=true" 400
    resume_expected;
  (* Bracket resume fails the same way, bracket-only
     included (it must not be ignored into a plain
     interrupt). *)
  expect "bracket resume" "?resume[]=true" 400 resume_expected;
  expect "bracket index resume" "?resume[0]=true" 400 resume_expected;
  expect "bracket key resume" "?resume[foo]=true" 400 resume_expected;
  expect "encoded bracket resume" "?resume%5B%5D=true" 400
    resume_expected;
  expect "encoded bracket index resume" "?resume%5B0%5D=true" 400
    resume_expected;
  expect "plain+bracket resume" "?resume=true&resume[]=false" 400
    resume_expected;
  expect "bracket+plain resume" "?resume[]=true&resume=false" 400
    resume_expected;
  expect "scalar beats bad plain+bracket" "?resume=yes&resume[]=true"
    400 resume_expected;
  expect "dup bracket resume" "?resume[]=true&resume[]=false" 400
    resume_expected;
  expect "bracket resume empty value" "?resume[]=" 400 resume_expected;
  expect "kind Query" "?resume[]=true" 400 "\"kind\":\"Query\"";
  (* Params decode still runs ahead of query decode. *)
  let r = call "/api/session/xxx/interrupt?resume[]=true" in
  check
    (Printf.sprintf "params beats bracket resume (got %d %s)" r.status
       (String.sub r.body 0 (min 200 (String.length r.body))))
    (r.status = 400
    && contains r.body {|Expected a string starting with \"ses\"|}
    && contains r.body "\"kind\":\"Params\"");
  if !failures = [] then
    Printf.printf "test_serve_interrupt_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_interrupt_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
