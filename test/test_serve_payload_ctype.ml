(* serve payload content-type gate: exact payload-route set.
   Original basis (read-only text, ~/workspace/opencode):
   - session.instructions.entry.put (protocol/groups/session.ts)
     declares payload { value: Schema.Json }, so a non-JSON
     content-type is the plain-text 415 every payload route
     answers, before the handler stores anything.
   - experimental.machine.file.ticket (protocol/groups/machine.ts)
     declares only query FileQuery { path } and no payload, so
     like other bodyless routes (credential.activate,
     session.interrupt) the content-type header is ignored and
     a legal path still mints a ticket; a bad query still fails
     query decode, not 415.
   Failures are collected so the red-probe count is visible. *)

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

let call_with handler ?password ?ctype method_ path ?(body = "") () =
  let ctype_line =
    match ctype with
    | Some ctype -> "content-type: " ^ ctype ^ "\r\n"
    | None -> ""
  in
  let request =
    match
      Http_server.parse_request
        (Printf.sprintf
           "%s %s HTTP/1.1\r\nhost: localhost\r\n%scontent-length: %d\r\n\r\n%s"
           method_ path ctype_line (String.length body) body)
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  Http_server.handle ?password ~handler request

let () =
  (* --- instructions.entry.put: payload route --- *)
  let dir = Filename.temp_file "servectype" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let call = call_with (Server_handlers.handler ctx) in
  let sid = "ses_servectype" in
  let response =
    call ~ctype:"application/json" "POST" "/api/session"
      ~body:(Printf.sprintf {|{"id":"%s"}|} sid)
      ()
  in
  check "create session" (response.status < 300);
  let entries =
    "/api/experimental/session/" ^ sid ^ "/instructions/entries"
  in
  let entry = entries ^ "/good-key" in
  let r =
    call ~ctype:"text/plain" "PUT" entry ~body:{|{"value":1}|} ()
  in
  check
    (Printf.sprintf "put text/plain 415 (got %d %s)" r.status r.body)
    (r.status = 415 && r.body = "Unsupported content-type: text/plain");
  let r =
    call ~ctype:"application/x-www-form-urlencoded" "PUT" entry ()
  in
  check
    (Printf.sprintf "put form empty 415 (got %d %s)" r.status r.body)
    (r.status = 415
    && r.body
       = "Unsupported content-type: application/x-www-form-urlencoded");
  let r = call "GET" entries () in
  check "rejected puts not stored"
    (r.status = 200 && not (contains r.body "good-key"));
  let r =
    call ~ctype:"application/json" "PUT" entry ~body:{|{"value":1}|} ()
  in
  check "put json 204" (r.status = 204);
  let r = call "GET" entries () in
  check "json put stored" (r.status = 200 && contains r.body "good-key");
  (* Auth still runs before the content-type gate. *)
  let r =
    call ~password:"fake-password" ~ctype:"text/plain" "PUT" entry
      ~body:{|{"value":2}|} ()
  in
  check
    (Printf.sprintf "put auth before 415 (got %d)" r.status)
    (r.status = 401);
  (* --- machine.file.ticket: bodyless route --- *)
  let state =
    Server_gap.make_state ~password:(Some "ctype-password")
      ~machines_enabled:true ~directory:"/work" ()
  in
  let tcall = call_with (Server_gap.handler state) in
  let ticket = "/api/experimental/machine/file/ticket" in
  let good = ticket ^ "?path=gpu%3A%2Fwork%2Fa.png" in
  let r = tcall ~ctype:"text/plain" "POST" good () in
  check
    (Printf.sprintf "ticket text/plain 200 (got %d %s)" r.status r.body)
    (r.status = 200 && contains r.body "\"url\"");
  let r =
    tcall ~ctype:"application/x-www-form-urlencoded" "POST" good
      ~body:"junk=1" ()
  in
  check
    (Printf.sprintf "ticket form body ignored 200 (got %d %s)" r.status
       r.body)
    (r.status = 200 && contains r.body "\"url\"");
  let r = tcall ~ctype:"application/json" "POST" good ~body:"{}" () in
  check "ticket json 200" (r.status = 200);
  let r =
    tcall ~ctype:"text/plain" "POST" (ticket ^ "?path[]=x") ()
  in
  check
    (Printf.sprintf "ticket bad query 400 not 415 (got %d %s)" r.status
       r.body)
    (r.status = 400 && contains r.body "\"kind\":\"Query\"");
  (* --- classification table matches the declared payloads --- *)
  check "instructions put has payload"
    (Http_server.route_has_payload
       "experimental.session.instructions.entry.put");
  check "machine file ticket has no payload"
    (not
       (Http_server.route_has_payload "experimental.machine.file.ticket"));
  if !failures = [] then
    Printf.printf "test_serve_payload_ctype ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_payload_ctype FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
