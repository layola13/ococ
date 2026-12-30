(* serve experimental.artifacts.list query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/artifact.ts ListQuery { ...LocationQuery,
   sessionID: optional Session.ID, provider: optional
   Artifact.ProviderID } in that schema field order. sessionID
   and provider are scalar strings on the wire, so a repeated
   or bracket key (sessionID[]=, provider[0]=, provider[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes as
   an array/object and fails at its field -- Expected string,
   kind Query -- before the handler, ahead of the sessionID
   ses-prefix / provider Trim-isNonEmpty checks for that field
   itself and in schema field order regardless of URL order.
   A query that decodes reaches the handler (403 here:
   artifacts stay gated behind experimental.artifacts in this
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
    let path = "/api/experimental/artifacts" ^ query in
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
  (* Decoded queries reach the handler: gated, 403. *)
  expect "no query" "" 403 "Artifacts are disabled";
  expect "sessionID" "?sessionID=ses_abc" 403 "Artifacts are disabled";
  expect "provider" "?provider=local" 403 "Artifacts are disabled";
  expect "provider trimmed" "?provider=%20local%20" 403
    "Artifacts are disabled";
  expect "sessionID+provider" "?sessionID=ses_abc&provider=local" 403
    "Artifacts are disabled";
  expect "unknown keys ignored" "?bogus=1&bogus=2&bogus[]=3&provider=local"
    403 "Artifacts are disabled";
  (* Existing dup/format checks keep wording/status/order. *)
  expect "dup sessionID" "?sessionID=ses_a&sessionID=ses_b" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "dup provider" "?provider=a&provider=b" 400
    {|Expected string\n  at [\"provider\"]|};
  expect "sessionID bad" "?sessionID=bad" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  expect "sessionID empty" "?sessionID=" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  expect "provider empty" "?provider=" 400
    {|Expected a value with a length of at least 1\n  at [\"provider\"]|};
  expect "provider blank" "?provider=%20%20" 400
    {|Expected a value with a length of at least 1\n  at [\"provider\"]|};
  expect "dup sessionID beats provider dup reversed url"
    "?provider=a&provider=b&sessionID=ses_a&sessionID=ses_b" 400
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
  (* Bracket provider likewise. *)
  expect "bracket provider" "?provider[]=local" 400
    {|Expected string\n  at [\"provider\"]|};
  expect "bracket index provider" "?provider[0]=local" 400
    {|Expected string\n  at [\"provider\"]|};
  expect "bracket key provider" "?provider[foo]=local" 400
    {|Expected string\n  at [\"provider\"]|};
  expect "encoded bracket provider" "?provider%5B0%5D=local" 400
    {|Expected string\n  at [\"provider\"]|};
  expect "plain+bracket provider" "?provider=a&provider[]=b" 400
    {|Expected string\n  at [\"provider\"]|};
  expect "bracket+plain provider" "?provider[]=a&provider=b" 400
    {|Expected string\n  at [\"provider\"]|};
  (* Scalar shape beats the format checks; schema field order
     (sessionID before provider) beats URL order. *)
  expect "bracket sessionID beats format" "?sessionID=bad&sessionID[]=ses_a"
    400 {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket provider beats nonempty" "?provider=&provider[]=local" 400
    {|Expected string\n  at [\"provider\"]|};
  expect "bracket sessionID beats bracket provider"
    "?provider[]=local&sessionID[]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "sessionID format beats bracket provider"
    "?provider[]=local&sessionID=bad" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  (* kind Query on the scalar rejection. *)
  expect "kind Query" "?provider[]=local" 400 "\"kind\":\"Query\"";
  if !failures = [] then
    Printf.printf "test_serve_artifactslist_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_artifactslist_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
