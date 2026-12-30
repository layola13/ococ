(* serve mcp.clientToken name query decode parity.
   Original (read-only text, ~/workspace/opencode, clone
   version 2.5.1): protocol/src/groups/mcp.ts
   McpClientQuery = { ...LocationQuery.fields, name:
   Schema.String pattern ^[a-zA-Z0-9_-]+$ } -- location
   first, then required name, no default.
   mcp.clientToken POST /api/experimental/client-mcp/token
   and mcp.client GET /api/experimental/client-mcp share
   that query (client adds optional ticket after name).
   name is a scalar on the wire, so a repeated or bracket
   key (name[]=, name[0]=, name[foo]=, plain+bracket
   mixes, percent-encoded brackets) decodes as an
   array/object and fails at its field -- Expected string,
   kind Query -- before the handler, the same wording the
   duplicate-key case already answers (par170 dual-serve).
   Bracket-only must not misreport Missing key, and a
   plain+bracket mix must not reach token issuance on the
   plain value. A wholly absent name still fails Missing
   key; a decoded value outside the pattern still fails
   the RegExp wording. Scalar location (generic layer,
   field order ahead of name) still reports first.
   A query that decodes reaches the handler: without the
   x-opencode-ticket header that is the 403 gate; with it
   a local ticket is issued in-process (fake name only,
   no external MCP connection). Response bodies are never
   printed here -- a decoded legal request carries a
   ticket value. Failures are collected so the red-probe
   count is visible. *)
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
  let call ?(ticket = false) method_ path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n%scontent-length: \
              0\r\n\r\n"
             method_ path
             (if ticket then "x-opencode-ticket: 1\r\n" else ""))
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let token = "/api/experimental/client-mcp/token" in
  let client = "/api/experimental/client-mcp" in
  let expect name ?ticket method_ path status needle =
    let r = call ?ticket method_ path in
    check
      (Printf.sprintf "%s (got %d)" name r.status)
      (r.status = status && contains r.body needle)
  in
  let name_expected = {|Expected string\n  at [\"name\"]|} in
  let name_regexp =
    {|Expected a string matching the RegExp ^[a-zA-Z0-9_-]+$\n  at [\"name\"]|}
  in
  let name_missing = {|Missing key\n  at [\"name\"]|} in
  (* Decoded queries reach the handler (403 gate without
     the ticket header, local ticket with it). *)
  expect "legal name gate" "POST" (token ^ "?name=client1") 403
    "Invalid client MCP connect token request";
  expect "legal name ticket" ~ticket:true "POST" (token ^ "?name=client1")
    200 "\"ticket\"";
  expect "legal name charset" "POST" (token ^ "?name=a_B-9") 403
    "Invalid client MCP connect token request";
  expect "location directory legal" "POST"
    (token ^ "?location[directory]=/tmp&name=client1") 403
    "Invalid client MCP connect token request";
  expect "unknown keys ignored" "POST"
    (token ^ "?bogus=1&bogus=2&bogus[]=3&name=client1") 403
    "Invalid client MCP connect token request";
  (* Absent and pattern-violating decoded values. *)
  expect "missing name" "POST" token 400 name_missing;
  expect "empty name" "POST" (token ^ "?name=") 400 name_regexp;
  expect "dot name" "POST" (token ^ "?name=a.b") 400 name_regexp;
  expect "space name" "POST" (token ^ "?name=a%20b") 400 name_regexp;
  expect "slash name" "POST" (token ^ "?name=%2F") 400 name_regexp;
  (* Repeated name fails Expected string, whichever value
     comes first -- it must not issue on the first. *)
  expect "dup name x y" ~ticket:true "POST" (token ^ "?name=x&name=y") 400
    name_expected;
  expect "dup name y x" "POST" (token ^ "?name=y&name=x") 400 name_expected;
  expect "dup name same" "POST" (token ^ "?name=x&name=x") 400 name_expected;
  expect "dup name bad first" "POST" (token ^ "?name=a.b&name=x") 400
    name_expected;
  (* Bracket name fails the same way, bracket-only
     included (not Missing key, not ignored). *)
  expect "bracket name" "POST" (token ^ "?name[]=client1") 400 name_expected;
  expect "bracket index name" "POST" (token ^ "?name[0]=client1") 400
    name_expected;
  expect "bracket key name" "POST" (token ^ "?name[foo]=client1") 400
    name_expected;
  expect "encoded bracket name" "POST" (token ^ "?name%5B%5D=client1") 400
    name_expected;
  expect "encoded bracket index name" "POST" (token ^ "?name%5B0%5D=client1")
    400 name_expected;
  expect "bracket name empty value" "POST" (token ^ "?name[]=") 400
    name_expected;
  expect "dup bracket name" "POST" (token ^ "?name[]=x&name[]=y") 400
    name_expected;
  (* Plain+bracket mixes must not issue a ticket on the
     plain value, in either order. *)
  expect "plain+bracket name ticket" ~ticket:true "POST"
    (token ^ "?name=client1&name[]=other") 400 name_expected;
  expect "bracket+plain name ticket" ~ticket:true "POST"
    (token ^ "?name[]=other&name=client1") 400 name_expected;
  expect "plain+bracket name gate" "POST"
    (token ^ "?name=client1&name[0]=other") 400 name_expected;
  expect "kind Query" "POST" (token ^ "?name[]=client1") 400
    "\"kind\":\"Query\"";
  (* Scalar location is ahead of name in field order. *)
  expect "scalar location beats bracket name" "POST"
    (token ^ "?location=foo&name[]=client1") 400
    {|Expected object\n  at [\"location\"]|};
  (* mcp.client shares McpClientQuery: same name decode,
     plain request then hits the bare 403. *)
  let r = call "GET" (client ^ "?name=client1") in
  check
    (Printf.sprintf "client legal name (got %d)" r.status)
    (r.status = 403);
  expect "client missing name" "GET" client 400 name_missing;
  expect "client bracket name" "GET" (client ^ "?name[]=client1") 400
    name_expected;
  expect "client plain+bracket name" "GET"
    (client ^ "?name=client1&name[]=other") 400 name_expected;
  (* The live socket path (connect_mcp_client) decodes name
     itself ahead of origin/ticket/upgrade; error paths
     return before touching the fd. *)
  let gap_state = Server_gap.make_state ~directory:"/tmp" () in
  let fd = Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0o600 in
  let socket_expect name query status needle =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s%s HTTP/1.1\r\nhost: localhost\r\ncontent-length: \
              0\r\n\r\n"
             client query)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    match
      Server_gap.connect_mcp_client gap_state ~password:None request fd
    with
    | Error r ->
        check
          (Printf.sprintf "%s (got %d)" name r.status)
          (r.status = status && contains r.body needle)
    | Ok _ -> check (name ^ " (upgraded)") false
  in
  socket_expect "socket missing name" "" 400 name_missing;
  socket_expect "socket bracket name" "?name[]=client1" 400 name_expected;
  socket_expect "socket encoded bracket name" "?name%5B%5D=client1" 400
    name_expected;
  socket_expect "socket plain+bracket name" "?name=client1&name[]=other" 400
    name_expected;
  socket_expect "socket dup name" "?name=x&name=y" 400 name_expected;
  Unix.close fd;
  if !failures = [] then
    Printf.printf "test_serve_client_token_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_client_token_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
