(* serve experimental.automation.list query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/automation.ts ListQuery { sessionID:
   optional Session.ID, directory: optional String } in that
   schema field order. Both fields are scalar strings on the
   wire, so a repeated or bracket key (sessionID[]=,
   directory[0]=, directory[foo]=, plain+bracket mixes,
   percent-encoded brackets) decodes as an array/object and
   fails at its field -- Expected string, kind Query -- before
   the handler, ahead of the sessionID ses-prefix check for
   sessionID itself and in schema field order regardless of
   URL order. A query that decodes reaches the handler (200
   with an empty data array here: no automations behind the
   state). Unknown keys are ignored. Failures are collected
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
  let state = Server_gap.make_state ~directory:"/tmp" () in
  let call query =
    let path = "/api/experimental/automation" ^ query in
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let expect name query status needle =
    let r = call query in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = status && contains r.body needle)
  in
  (* Decoded queries reach the handler: empty list, 200. *)
  expect "no query" "" 200 {|"data":[]|};
  expect "sessionID" "?sessionID=ses_abc" 200 {|"data":[]|};
  expect "directory" "?directory=/tmp" 200 {|"data":[]|};
  expect "directory empty" "?directory=" 200 {|"data":[]|};
  expect "sessionID+directory" "?sessionID=ses_abc&directory=/tmp" 200
    {|"data":[]|};
  expect "unknown keys ignored" "?bogus=1&bogus=2&bogus[]=3&directory=/tmp"
    200 {|"data":[]|};
  (* Existing dup/format checks keep wording/status/order. *)
  expect "dup sessionID" "?sessionID=ses_a&sessionID=ses_b" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "dup directory" "?directory=/a&directory=/b" 400
    {|Expected string\n  at [\"directory\"]|};
  expect "sessionID bad" "?sessionID=bad" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  expect "sessionID empty" "?sessionID=" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  expect "dup sessionID beats directory dup reversed url"
    "?directory=/a&directory=/b&sessionID=ses_a&sessionID=ses_b" 400
    {|Expected string\n  at [\"sessionID\"]|};
  (* Bracket sessionID fails the same way, bracket-only included. *)
  expect "bracket sessionID" "?sessionID[]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket index sessionID" "?sessionID[0]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket key sessionID" "?sessionID[foo]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "encoded bracket sessionID" "?sessionID%5B%5D=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "plain+bracket sessionID" "?sessionID=ses_a&sessionID[]=ses_b" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket+plain sessionID" "?sessionID[]=ses_a&sessionID=ses_b" 400
    {|Expected string\n  at [\"sessionID\"]|};
  (* Bracket directory likewise. *)
  expect "bracket directory" "?directory[]=/tmp" 400
    {|Expected string\n  at [\"directory\"]|};
  expect "bracket index directory" "?directory[0]=/tmp" 400
    {|Expected string\n  at [\"directory\"]|};
  expect "bracket key directory" "?directory[foo]=/tmp" 400
    {|Expected string\n  at [\"directory\"]|};
  expect "encoded bracket directory" "?directory%5B0%5D=/tmp" 400
    {|Expected string\n  at [\"directory\"]|};
  expect "plain+bracket directory" "?directory=/a&directory[]=/b" 400
    {|Expected string\n  at [\"directory\"]|};
  expect "bracket+plain directory" "?directory[]=/a&directory=/b" 400
    {|Expected string\n  at [\"directory\"]|};
  (* Scalar shape beats the ses-format check; schema field
     order (sessionID before directory) beats URL order. *)
  expect "bracket sessionID beats format" "?sessionID=bad&sessionID[]=ses_a"
    400 {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket sessionID beats bracket directory"
    "?directory[]=/tmp&sessionID[]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "sessionID format beats bracket directory"
    "?directory[]=/tmp&sessionID=bad" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  (* kind Query on the scalar rejection. *)
  expect "kind Query" "?directory[]=/tmp" 400 "\"kind\":\"Query\"";
  if !failures = [] then
    Printf.printf "test_serve_automationlist_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_automationlist_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
