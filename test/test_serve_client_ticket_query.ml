(* serve mcp.client ticket query decode parity.
   Original (read-only text, ~/workspace/opencode, clone
   version 2.5.1): protocol/src/groups/mcp.ts mcp.client
   GET /api/experimental/client-mcp query =
   { ...McpClientQuery.fields, ticket: optional String }
   (PTY_CONNECT_TICKET_QUERY = "ticket", groups/pty.ts) --
   location first, then required name, then optional
   ticket, no default. ticket is a scalar on the wire, so
   a repeated or bracket key (ticket[]=, ticket[0]=,
   ticket[foo]=, plain+bracket mixes, percent-encoded
   brackets) decodes as an array/object and fails at its
   field -- Expected string, kind Query -- before the
   handler / origin / ticket-consume / upgrade, the same
   wording the duplicate-name case already answers
   (par170 dual-serve). Bracket-only must not be ignored
   (plain-half attach / auth-shape change), and a dup
   must not consume the first value. Field order is the
   schema's, not the wire's: scalar location and name
   (missing / duplicate / RegExp) report before ticket.
   mcp.clientToken has no ticket field, so ticket keys
   there stay unknown keys and are ignored. On the live
   socket path a plain ticket stands in for auth
   (searchParams.get), so a dup ticket reaches decode
   without credentials, while a bracket-only ticket
   presents no plain ticket and auth still comes first.
   Fake ticket values only; response bodies carrying a
   real issued ticket are never printed. Failures are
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

let () =
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:"/tmp" ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
  let call ?(ticket_header = false) method_ path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n%scontent-length: \
              0\r\n\r\n"
             method_ path
             (if ticket_header then "x-opencode-ticket: 1\r\n" else ""))
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let token = "/api/experimental/client-mcp/token" in
  let client = "/api/experimental/client-mcp" in
  let expect name ?ticket_header method_ path status needle =
    let r = call ?ticket_header method_ path in
    check
      (Printf.sprintf "%s (got %d)" name r.status)
      (r.status = status && contains r.body needle)
  in
  let expect_status name method_ path status =
    let r = call method_ path in
    check (Printf.sprintf "%s (got %d)" name r.status) (r.status = status)
  in
  let ticket_expected = {|Expected string\n  at [\"ticket\"]|} in
  let name_expected = {|Expected string\n  at [\"name\"]|} in
  let name_regexp =
    {|Expected a string matching the RegExp ^[a-zA-Z0-9_-]+$\n  at [\"name\"]|}
  in
  let name_missing = {|Missing key\n  at [\"name\"]|} in
  (* Decoded queries reach the plain handler's bare 403. *)
  expect_status "client legal no ticket" "GET" (client ^ "?name=client1")
    403;
  expect_status "client legal single ticket" "GET"
    (client ^ "?name=client1&ticket=fake1") 403;
  expect_status "client empty ticket" "GET" (client ^ "?name=client1&ticket=")
    403;
  expect_status "client unknown dup bracket ignored" "GET"
    (client ^ "?name=client1&bogus=1&bogus=2&bogus[]=3") 403;
  expect_status "client location and ticket legal" "GET"
    (client ^ "?location[directory]=/tmp&name=client1&ticket=fake1") 403;
  (* Repeated ticket fails Expected string, whichever
     value comes first -- it must not use the first. *)
  expect "dup ticket" "GET" (client ^ "?name=client1&ticket=a&ticket=b") 400
    ticket_expected;
  expect "dup ticket same" "GET" (client ^ "?name=client1&ticket=a&ticket=a")
    400 ticket_expected;
  expect "dup ticket empty first" "GET"
    (client ^ "?name=client1&ticket=&ticket=a") 400 ticket_expected;
  expect "dup ticket wire first" "GET"
    (client ^ "?ticket=a&ticket=b&name=client1") 400 ticket_expected;
  (* Bracket ticket fails the same way, bracket-only
     included (not ignored, no plain-half handler). *)
  expect "bracket ticket" "GET" (client ^ "?name=client1&ticket[]=a") 400
    ticket_expected;
  expect "bracket index ticket" "GET" (client ^ "?name=client1&ticket[0]=a")
    400 ticket_expected;
  expect "bracket key ticket" "GET" (client ^ "?name=client1&ticket[foo]=a")
    400 ticket_expected;
  expect "encoded bracket ticket" "GET"
    (client ^ "?name=client1&ticket%5B%5D=a") 400 ticket_expected;
  expect "encoded bracket index ticket" "GET"
    (client ^ "?name=client1&ticket%5B0%5D=a") 400 ticket_expected;
  expect "bracket ticket empty value" "GET"
    (client ^ "?name=client1&ticket[]=") 400 ticket_expected;
  expect "dup bracket ticket" "GET"
    (client ^ "?name=client1&ticket[]=a&ticket[]=b") 400 ticket_expected;
  expect "plain+bracket ticket" "GET"
    (client ^ "?name=client1&ticket=a&ticket[]=b") 400 ticket_expected;
  expect "bracket+plain ticket" "GET"
    (client ^ "?name=client1&ticket[]=b&ticket=a") 400 ticket_expected;
  expect "kind Query" "GET" (client ^ "?name=client1&ticket=a&ticket=b") 400
    "\"kind\":\"Query\"";
  (* Schema field order: location, then name, then
     ticket -- wire order does not matter. *)
  expect "missing name beats dup ticket" "GET"
    (client ^ "?ticket=a&ticket=b") 400 name_missing;
  expect "bad name beats dup ticket" "GET"
    (client ^ "?ticket=a&ticket=b&name=a.b") 400 name_regexp;
  expect "dup name beats dup ticket" "GET"
    (client ^ "?name=x&name=y&ticket=a&ticket=b") 400 name_expected;
  expect "scalar location beats dup ticket" "GET"
    (client ^ "?location=foo&name=client1&ticket=a&ticket=b") 400
    {|Expected object\n  at [\"location\"]|};
  (* mcp.clientToken has no ticket field: ticket keys
     are unknown there and stay ignored. *)
  expect "token dup ticket ignored gate" "POST"
    (token ^ "?name=client1&ticket=a&ticket=b") 403
    "Invalid client MCP connect token request";
  expect "token bracket ticket ignored issue" ~ticket_header:true "POST"
    (token ^ "?name=client1&ticket[]=a") 200 "\"ticket\"";
  expect "token plain+bracket ticket ignored issue" ~ticket_header:true
    "POST"
    (token ^ "?name=client1&ticket=a&ticket[]=b")
    200 "\"ticket\"";
  (* The live socket path (connect_mcp_client) decodes
     ticket itself ahead of origin/consume/upgrade;
     error paths return before touching the fd. *)
  let gap_state = Server_gap.make_state ~directory:"/tmp" () in
  let fd = Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0o600 in
  let socket_expect ?(password = None) name query status needle =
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
    match Server_gap.connect_mcp_client gap_state ~password request fd with
    | Error r ->
        check
          (Printf.sprintf "%s (got %d)" name r.status)
          (r.status = status && contains r.body needle)
    | Ok _ -> check (name ^ " (upgraded)") false
  in
  socket_expect "socket single fake ticket consume fails"
    "?name=client1&ticket=fake1" 403 "";
  socket_expect "socket dup ticket" "?name=client1&ticket=a&ticket=b" 400
    ticket_expected;
  socket_expect "socket bracket ticket" "?name=client1&ticket[]=a" 400
    ticket_expected;
  socket_expect "socket encoded bracket ticket"
    "?name=client1&ticket%5B%5D=a" 400 ticket_expected;
  socket_expect "socket plain+bracket ticket"
    "?name=client1&ticket=a&ticket[]=b" 400 ticket_expected;
  socket_expect "socket bracket+plain ticket"
    "?name=client1&ticket[]=b&ticket=a" 400 ticket_expected;
  socket_expect "socket missing name beats dup ticket" "?ticket=a&ticket=b"
    400 name_missing;
  socket_expect "socket bad name beats bracket ticket"
    "?name=a.b&ticket[]=a" 400 name_regexp;
  socket_expect "socket dup name beats dup ticket"
    "?name=x&name=y&ticket=a&ticket=b" 400 name_expected;
  (* A plain ticket stands in for auth, so a dup ticket
     reaches decode without credentials; a bracket-only
     ticket presents no plain ticket, auth first. *)
  socket_expect ~password:(Some "fake-password")
    "socket dup ticket no credentials" "?name=client1&ticket=a&ticket=b"
    400 ticket_expected;
  socket_expect ~password:(Some "fake-password")
    "socket bracket ticket auth first" "?name=client1&ticket[]=a" 401 "";
  Unix.close fd;
  if !failures = [] then
    Printf.printf "test_serve_client_ticket_query ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_client_ticket_query FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
