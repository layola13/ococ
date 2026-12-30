(* serve shell.output query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/shell.ts shell.output query Struct
   { ...LocationQuery.fields, ...Shell.OutputInput.fields },
   schema/src/shell.ts OutputInput { cursor: optional
   NonNegativeInt, limit: optional NonNegativeInt }
   (NonNegativeInt = Int >= 0, schema/src/schema.ts; on the
   wire each is a number-from-string scalar). A repeated or
   bracket key (cursor[]=, limit[0]=, cursor[foo]=,
   plain+bracket mixes, percent-encoded brackets) decodes
   as an array/object and fails at its field -- Expected
   string, kind Query -- before the handler, in schema
   field order (location, cursor, limit; the scalar check
   beats the number-pattern/range checks of its own field
   and every later field). A query that decodes reaches
   the handler (404 ShellNotFoundError for an unknown id).
   Unknown keys are ignored. Failures are collected so
   the red-probe count is visible. *)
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
  let dir = Filename.temp_file "shellq" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Server_gap.default_state.Server_gap.directory <- dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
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
  let expect name path status needle =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status
         (String.sub r.body 0 (min 200 (String.length r.body))))
      (r.status = status && contains r.body needle)
  in
  let output query = "/api/shell/sh_nope/output" ^ query in
  (* Decoded queries reach the handler: unknown shell 404. *)
  expect "no query" (output "") 404 "ShellNotFoundError";
  expect "cursor and limit" (output "?cursor=0&limit=10") 404
    "ShellNotFoundError";
  expect "unknown keys ignored"
    (output "?bogus=1&bogus=2&bogus[]=3&cursor=0") 404
    "ShellNotFoundError";
  (* Existing value checks keep their wording/status. *)
  expect "cursor pattern" (output "?cursor=abc") 400
    {|Expected a string representing a finite number\n  at [\"cursor\"]|};
  expect "cursor integer" (output "?cursor=5.5") 400
    {|Expected an integer\n  at [\"cursor\"]|};
  expect "cursor negative" (output "?cursor=-5") 400
    {|Expected a value greater than or equal to 0\n  at [\"cursor\"]|};
  expect "limit pattern" (output "?limit=abc") 400
    {|Expected a string representing a finite number\n  at [\"limit\"]|};
  expect "limit negative" (output "?limit=-1") 400
    {|Expected a value greater than or equal to 0\n  at [\"limit\"]|};
  (* Repeated keys fail at their field. *)
  expect "dup cursor" (output "?cursor=0&cursor=1") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "dup limit" (output "?limit=10&limit=20") 400
    {|Expected string\n  at [\"limit\"]|};
  (* Bracket keys fail the same way, bracket-only included. *)
  expect "bracket cursor" (output "?cursor[]=0") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "bracket index limit" (output "?limit[0]=10") 400
    {|Expected string\n  at [\"limit\"]|};
  expect "bracket key cursor" (output "?cursor[foo]=0") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "bracket limit" (output "?limit[]=10") 400
    {|Expected string\n  at [\"limit\"]|};
  expect "encoded bracket cursor" (output "?cursor%5B%5D=0") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "encoded bracket limit" (output "?limit%5B0%5D=10") 400
    {|Expected string\n  at [\"limit\"]|};
  (* Plain+bracket mixes, both orders. *)
  expect "plain+bracket cursor" (output "?cursor=0&cursor[]=1") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "bracket+plain cursor" (output "?cursor[]=0&cursor=1") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "plain+bracket limit" (output "?limit=10&limit[]=20") 400
    {|Expected string\n  at [\"limit\"]|};
  expect "bracket+plain limit" (output "?limit[]=10&limit=20") 400
    {|Expected string\n  at [\"limit\"]|};
  (* Scalar shape beats its own field's value checks. *)
  expect "dup cursor beats pattern" (output "?cursor=abc&cursor=0") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "bracket cursor beats pattern" (output "?cursor[]=abc&cursor=0")
    400 {|Expected string\n  at [\"cursor\"]|};
  expect "plain+bracket limit beats pattern"
    (output "?limit=abc&limit[]=1") 400
    {|Expected string\n  at [\"limit\"]|};
  (* Schema field order beats query order and later fields. *)
  expect "cursor before limit bracket"
    (output "?limit[]=10&cursor[]=0") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "cursor bracket before limit pattern"
    (output "?limit=abc&cursor[]=0") 400
    {|Expected string\n  at [\"cursor\"]|};
  expect "cursor pattern before limit bracket"
    (output "?limit[]=10&cursor=abc") 400
    {|Expected a string representing a finite number\n  at [\"cursor\"]|};
  expect "cursor pattern before limit dup"
    (output "?limit=10&limit=20&cursor=abc") 400
    {|Expected a string representing a finite number\n  at [\"cursor\"]|};
  (* kind Query on the scalar rejection. *)
  expect "kind Query" (output "?cursor[]=0") 400 "\"kind\":\"Query\"";
  if !failures = [] then
    Printf.printf "test_serve_shelloutput_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_shelloutput_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
