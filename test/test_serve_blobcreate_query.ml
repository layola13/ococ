(* serve experimental.blob.create query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/blob.ts CreateQuery { name: optional
   String, sessionID: optional Session.ID } in that schema
   field order. Both fields are scalar strings on the wire, so
   a repeated or bracket key (name[]=, name[0]=, name[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes as
   an array/object and fails at its field -- Expected string,
   kind Query -- before the handler, ahead of the sessionID
   ses-prefix check and in schema field order regardless of
   URL order. A query that decodes reaches the handler (503
   ServiceUnavailableError here: no database behind the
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
    let path = "/api/experimental/blob" ^ query in
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "POST %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: \
              1\r\n\r\nx"
             path)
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
  (* Decoded queries reach the handler: no database, 503. *)
  expect "no query" "" 503 "ServiceUnavailableError";
  expect "name" "?name=a.txt" 503 "ServiceUnavailableError";
  expect "name empty" "?name=" 503 "ServiceUnavailableError";
  expect "sessionID" "?sessionID=ses_abc" 503 "ServiceUnavailableError";
  expect "name+sessionID" "?name=a.txt&sessionID=ses_abc" 503
    "ServiceUnavailableError";
  expect "unknown keys ignored" "?bogus=1&bogus=2&bogus[]=3&name=a.txt" 503
    "ServiceUnavailableError";
  (* Existing dup/format checks keep wording/status/order. *)
  expect "dup name" "?name=a&name=b" 400
    {|Expected string\n  at [\"name\"]|};
  expect "dup sessionID" "?sessionID=ses_a&sessionID=ses_b" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "sessionID bad" "?sessionID=bad" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  expect "sessionID empty" "?sessionID=" 400
    {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|};
  expect "dup name beats sessionID format"
    "?name=a&name=b&sessionID=bad" 400
    {|Expected string\n  at [\"name\"]|};
  expect "dup name beats sessionID format reversed url"
    "?sessionID=bad&name=a&name=b" 400
    {|Expected string\n  at [\"name\"]|};
  (* Bracket name fails the same way, bracket-only included. *)
  expect "bracket name" "?name[]=a" 400
    {|Expected string\n  at [\"name\"]|};
  expect "bracket index name" "?name[0]=a" 400
    {|Expected string\n  at [\"name\"]|};
  expect "bracket key name" "?name[foo]=a" 400
    {|Expected string\n  at [\"name\"]|};
  expect "encoded bracket name" "?name%5B%5D=a" 400
    {|Expected string\n  at [\"name\"]|};
  expect "plain+bracket name" "?name=a&name[]=b" 400
    {|Expected string\n  at [\"name\"]|};
  expect "bracket+plain name" "?name[]=a&name=b" 400
    {|Expected string\n  at [\"name\"]|};
  (* Bracket sessionID likewise. *)
  expect "bracket sessionID" "?sessionID[]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket index sessionID" "?sessionID[0]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket key sessionID" "?sessionID[foo]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "encoded bracket sessionID" "?sessionID%5B0%5D=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "plain+bracket sessionID" "?sessionID=ses_a&sessionID[]=ses_b"
    400 {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket+plain sessionID" "?sessionID[]=ses_a&sessionID=ses_b"
    400 {|Expected string\n  at [\"sessionID\"]|};
  (* Scalar shape beats the ses-format check; schema field
     order (name before sessionID) beats URL order. *)
  expect "bracket sessionID beats format"
    "?sessionID=bad&sessionID[]=ses_a" 400
    {|Expected string\n  at [\"sessionID\"]|};
  expect "bracket name beats sessionID format"
    "?name[]=a&sessionID=bad" 400 {|Expected string\n  at [\"name\"]|};
  expect "bracket name beats sessionID format reversed url"
    "?sessionID=bad&name[]=a" 400 {|Expected string\n  at [\"name\"]|};
  expect "bracket name beats bracket sessionID"
    "?sessionID[]=ses_a&name[]=a" 400
    {|Expected string\n  at [\"name\"]|};
  (* kind Query on the scalar rejection. *)
  expect "kind Query" "?name[]=a" 400 "\"kind\":\"Query\"";
  if !failures = [] then
    Printf.printf "test_serve_blobcreate_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_blobcreate_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
