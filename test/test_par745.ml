(* par745: experimental.machine.file.{ticket,read,list} query
   decode parity. Original basis (read-only text): FileQuery in
   protocol/groups/machine.ts is { path: String } (required);
   FileReadQuery spreads FileQuery then adds optional ticket
   String (MACHINE_FILE_TICKET_QUERY = "ticket"). Schema field
   order is therefore path, then ticket (read only). Both fields
   are scalars on the wire, so a repeated or bracket key
   (path[]=, path[0]=, path[foo]=, plain+bracket mixes) decodes
   as an array/object and fails Expected string at its field,
   before the handler (machines gate, ticket verification,
   machine lookup). A wholly absent path still fails Missing
   key, ahead of any ticket error. Unknown keys are ignored,
   including a ticket key on ticket/list (not in FileQuery). *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name condition =
  incr total;
  if not condition then begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let call state method_ path =
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf
           "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
           method_ path)
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  Http_server.handle ~handler:(Server_gap.handler state) request

let query_error name response field =
  check (name ^ " status 400") (response.Http_server.status = 400);
  check (name ^ " Query kind")
    (contains response.Http_server.body "\"kind\":\"Query\"");
  check (name ^ " Expected string at " ^ field)
    (contains response.Http_server.body
       ("Expected string\\n  at [\\\"" ^ field ^ "\\\"]"))

let () =
  let state =
    Server_gap.make_state ~password:(Some "par745-password")
      ~machines_enabled:true ~directory:"/work" ()
  in
  let ticket = "/api/experimental/machine/file/ticket" in
  let read = "/api/experimental/machine/file/read" in
  let list = "/api/experimental/machine/file/list" in
  let good = "gpu%3A%2Fwork%2Fa.png" in
  (* legal forms reach the handler *)
  let ok = call state "POST" (ticket ^ "?path=" ^ good) in
  check "ticket legal 200" (ok.status = 200);
  let ok_unknown =
    call state "POST" (ticket ^ "?path=" ^ good ^ "&ticket=a&ticket=b&x=1&x=2")
  in
  check "ticket unknown dup keys ignored 200" (ok_unknown.status = 200);
  let bad_ticket = call state "GET" (read ^ "?path=" ^ good ^ "&ticket=nope") in
  check "read single bad ticket 401" (bad_ticket.status = 401);
  let empty_path = call state "POST" (ticket ^ "?path=") in
  check "ticket empty path handler 400" (empty_path.status = 400);
  check "ticket empty path not Query"
    (not (contains empty_path.body "\"kind\":\"Query\""));
  (* absent path: Missing key, ahead of ticket errors on read *)
  let missing = call state "POST" ticket in
  check "ticket missing path 400" (missing.status = 400);
  check "ticket missing path wording"
    (contains missing.body "Missing key\\n  at [\\\"path\\\"]");
  let missing_first =
    call state "GET" (read ^ "?ticket=a&ticket=b")
  in
  check "read missing path before ticket dup 400"
    (missing_first.status = 400);
  check "read missing path wording first"
    (contains missing_first.body "Missing key\\n  at [\\\"path\\\"]");
  (* repeated path (already decoded before this section) *)
  query_error "ticket dup path"
    (call state "POST" (ticket ^ "?path=a&path=b")) "path";
  (* bracket path forms on all three endpoints *)
  query_error "ticket bracket path[]"
    (call state "POST" (ticket ^ "?path[]=" ^ good)) "path";
  query_error "ticket bracket path[0]"
    (call state "POST" (ticket ^ "?path[0]=" ^ good)) "path";
  query_error "ticket bracket path[foo]"
    (call state "POST" (ticket ^ "?path[foo]=" ^ good)) "path";
  query_error "ticket plain+bracket path"
    (call state "POST" (ticket ^ "?path=" ^ good ^ "&path[]=x")) "path";
  query_error "list bracket path[]"
    (call state "GET" (list ^ "?path[]=" ^ good)) "path";
  query_error "list plain+bracket path"
    (call state "GET" (list ^ "?path=" ^ good ^ "&path[foo]=x")) "path";
  query_error "read bracket path[]"
    (call state "GET" (read ^ "?path[]=" ^ good)) "path";
  (* read ticket: repeated / bracket fails at ticket, after path *)
  query_error "read dup ticket"
    (call state "GET" (read ^ "?path=" ^ good ^ "&ticket=a&ticket=b"))
    "ticket";
  query_error "read bracket ticket[]"
    (call state "GET" (read ^ "?path=" ^ good ^ "&ticket[]=a")) "ticket";
  query_error "read plain+bracket ticket"
    (call state "GET" (read ^ "?path=" ^ good ^ "&ticket=a&ticket[0]=b"))
    "ticket";
  query_error "read path error before ticket error"
    (call state "GET" (read ^ "?path[]=x&ticket=a&ticket=b")) "path";
  (* bad query decodes before the machines gate; legal gated 403 *)
  let disabled = Server_gap.make_state () in
  query_error "disabled bracket path before gate"
    (call disabled "POST" (ticket ^ "?path[]=" ^ good)) "path";
  query_error "disabled dup ticket before gate"
    (call disabled "GET" (read ^ "?path=" ^ good ^ "&ticket=a&ticket=b"))
    "ticket";
  let gated = call disabled "POST" (ticket ^ "?path=" ^ good) in
  check "disabled legal path gated 403" (gated.status = 403);
  Printf.printf "par745: %d/%d passed\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
