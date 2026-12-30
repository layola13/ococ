(* serve event.subscribe types query decode parity.
   Original (read-only text, ~/workspace/opencode, clone
   version 2.5.1): protocol/src/groups/event.ts
   EventSubscribeQuery = { types: optional ArrayEnsure(
   Union [Literals (definition types), rpc. TemplateLiteral]) }
   on GET /api/event -- the only query field. ArrayEnsure
   means a repeated plain key is the array form (already
   handled), and the bracket forms ParsedSearchParams nests
   decode the same way as the model.list types / session
   asset type family: types[]=v and types[0]=v are array
   elements in request order, while types[foo]=v decodes
   types as an object and fails query decode. Bracket keys
   must not be ignored: a valid bracket filter dropped on
   the floor subscribes to every event instead of the
   named types, and a bogus bracket value must answer the
   same 400 Query expected-union error a plain bogus value
   answers, not open an unfiltered stream. The excluded
   types (server.connected et al., par201) stay invalid in
   bracket form too. Unknown keys stay ignored. Auth still
   comes first on the plain handle path. Failures are
   collected so the red-probe count is visible. *)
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

let request_of path =
  match
    Http_server.parse_request
      (Printf.sprintf "GET %s HTTP/1.1\r\nhost: localhost\r\n\r\n" path)
  with
  | Ok request -> request
  | Error message -> failwith message

let () =
  let call ?password path =
    Http_server.handle ?password ~handler:(fun _ _ _ -> None)
      (request_of path)
  in
  let expect name path status needle =
    let r = call path in
    check
      (Printf.sprintf "%s (got %d)" name r.status)
      (r.status = status && contains r.body needle)
  in
  let expect_types name path expected =
    check name
      (Server_sse.types_of_request (request_of path) = expected)
  in
  let connected = "server.connected" in
  let query_kind = {|"kind":"Query"|} in
  let union_prefix = {|Expected \"location.shutdown\"|} in
  (* Decoded queries open the stream (200 + connected frame). *)
  expect "no types" "/api/event" 200 connected;
  expect "single plain" "/api/event?types=session.created" 200 connected;
  expect "dup plain array form"
    "/api/event?types=session.created&types=session.deleted" 200 connected;
  expect "plain rpc" "/api/event?types=rpc.x" 200 connected;
  expect "unknown dup bracket ignored"
    "/api/event?bogus=1&bogus=2&bogus[]=3&types=session.created" 200
    connected;
  expect "bracket empty valid" "/api/event?types[]=session.created" 200
    connected;
  expect "bracket index valid" "/api/event?types[0]=session.created" 200
    connected;
  expect "bracket index 1 valid" "/api/event?types[1]=session.created" 200
    connected;
  expect "encoded bracket valid"
    "/api/event?types%5B%5D=session.created" 200 connected;
  expect "plain+bracket valid"
    "/api/event?types=session.deleted&types[]=session.created" 200 connected;
  expect "bracket+plain valid"
    "/api/event?types[]=session.created&types=session.deleted" 200 connected;
  expect "bracket rpc valid" "/api/event?types[]=rpc.x" 200 connected;
  expect "dup bracket valid"
    "/api/event?types[]=session.created&types[]=session.deleted" 200
    connected;
  (* The decoded filter itself: bracket elements are elements,
     in request order, not dropped to an unfiltered stream. *)
  expect_types "types_of no types" "/api/event" None;
  expect_types "types_of plain" "/api/event?types=session.created"
    (Some [ "session.created" ]);
  expect_types "types_of bracket empty"
    "/api/event?types[]=session.created" (Some [ "session.created" ]);
  expect_types "types_of bracket index"
    "/api/event?types[0]=session.created" (Some [ "session.created" ]);
  expect_types "types_of encoded bracket"
    "/api/event?types%5B%5D=session.created" (Some [ "session.created" ]);
  expect_types "types_of plain+bracket order"
    "/api/event?types=session.deleted&types[]=session.created"
    (Some [ "session.deleted"; "session.created" ]);
  expect_types "types_of bracket+plain order"
    "/api/event?types[]=session.created&types=session.deleted"
    (Some [ "session.created"; "session.deleted" ]);
  expect_types "types_of dup bracket"
    "/api/event?types[]=session.created&types[]=session.deleted"
    (Some [ "session.created"; "session.deleted" ]);
  (* Invalid values: 400 Query expected-union, plain and bracket. *)
  expect "plain bogus" "/api/event?types=bogus" 400 query_kind;
  expect "plain bogus union" "/api/event?types=bogus" 400 union_prefix;
  expect "plain bogus long suffix" "/api/event?types=bogus" 400
    "(4061 more chars)";
  expect "dup plain bogus short suffix"
    "/api/event?types=bogus&types=session.created" 400 "(1521 more chars)";
  expect "plain excluded" "/api/event?types=server.connected" 400 query_kind;
  expect "bracket bogus" "/api/event?types[]=bogus" 400 query_kind;
  expect "bracket bogus union" "/api/event?types[]=bogus" 400 union_prefix;
  expect "bracket index bogus" "/api/event?types[0]=bogus" 400 query_kind;
  expect "encoded bracket bogus" "/api/event?types%5B%5D=bogus" 400
    query_kind;
  expect "plain valid + bracket bogus"
    "/api/event?types=session.created&types[]=bogus" 400 query_kind;
  expect "bracket bogus + plain valid"
    "/api/event?types[]=bogus&types=session.created" 400 query_kind;
  expect "bracket excluded" "/api/event?types[]=server.connected" 400
    query_kind;
  expect "bracket empty value" "/api/event?types[]=" 400 query_kind;
  (* Object bracket form fails decode even with a valid value. *)
  expect "object bracket valid value"
    "/api/event?types[foo]=session.created" 400 query_kind;
  expect "object bracket bogus" "/api/event?types[foo]=bogus" 400 query_kind;
  expect "plain + object bracket"
    "/api/event?types=session.created&types[foo]=session.deleted" 400
    query_kind;
  expect "object bracket + plain"
    "/api/event?types[foo]=session.deleted&types=session.created" 400
    query_kind;
  expect "bracket array + object"
    "/api/event?types[]=session.created&types[foo]=session.deleted" 400
    query_kind;
  expect "nested object bracket"
    "/api/event?types[foo][bar]=session.created" 400 query_kind;
  (* The direct-stream error path answers the same for bracket. *)
  let direct name path =
    let r = Server_sse.invalid_types_response (request_of path) in
    check
      (Printf.sprintf "%s (got %d)" name r.status)
      (r.status = 400 && contains r.body query_kind
      && contains r.body union_prefix)
  in
  direct "direct bracket bogus" "/api/event?types[]=bogus";
  direct "direct object bracket" "/api/event?types[foo]=session.created";
  (* Auth first: no credentials, bracket bogus still 401. *)
  let r = call ~password:"fake-password" "/api/event?types[]=bogus" in
  check
    (Printf.sprintf "auth first bracket bogus (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_event_types_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_event_types_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
