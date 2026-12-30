(* serve experimental.session.instructions.entry.put/remove key
   params decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts
   session.instructions.entry.put/remove params
   { sessionID: Session.ID, key: InstructionEntry.Key };
   schema/src/instruction-entry.ts Key is
   Schema.String.check(isPattern(/^[a-z0-9][a-z0-9._-]*$/u)).
   Params decode runs before the handler, so a key outside the
   pattern fails 400 InvalidRequestError kind Params with the
   RegExp wording at ["key"] -- ahead of the unknown-session
   404 and ahead of payload decode -- instead of being stored
   by put or silently no-oping remove. Field order is
   sessionID first, so a bad-prefix sessionID still reports
   ["sessionID"]. Legal keys (lowercase/digit start, then
   [a-z0-9._-]) still put/list/remove as before, and the
   entry list route carries no key param.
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

let () =
  let dir = Filename.temp_file "serveq27" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let call ?password method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\n\
              content-type: application/json\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ?password ~handler:(Server_handlers.handler ctx)
      request
  in
  let sid = "ses_serveq27" in
  let response =
    call "POST" "/api/session"
      ~body:(Printf.sprintf {|{"id":"%s"}|} sid)
      ()
  in
  check "create session" (response.status < 300);
  let entries =
    "/api/experimental/session/" ^ sid ^ "/instructions/entries"
  in
  let entry key = entries ^ "/" ^ key in
  let key_error =
    [ {|"kind":"Params"|};
      {|Expected a string matching the RegExp ^[a-z0-9][a-z0-9._-]*$\n  at [\"key\"]|}
    ]
  in
  let expect name method_ path ?body status needles =
    let r = call method_ path ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  (* Legal keys reach the handler: put, list, remove. *)
  expect "put legal key" "PUT" (entry "good-key_1.x")
    ~body:{|{"value":1}|} 204 [];
  expect "put single char key" "PUT" (entry "a") ~body:{|{"value":2}|}
    204 [];
  expect "put digit start key" "PUT" (entry "9lives")
    ~body:{|{"value":3}|} 204 [];
  expect "list legal keys" "GET" entries 200
    [ {|"key":"9lives"|}; {|"key":"a"|}; {|"key":"good-key_1.x"|} ];
  expect "remove legal key" "DELETE" (entry "a") 204 [];
  expect "remove absent legal key" "DELETE" (entry "absent") 204 [];
  (* Keys outside the pattern fail params decode on put. *)
  List.iter
    (fun key ->
      expect ("put bad key " ^ key) "PUT" (entry key)
        ~body:{|{"value":1}|} 400 key_error)
    [ "BadKey"; "BAD"; "-bad"; ".bad"; "_bad"; "bad%20key"; "bad%2Fkey";
      "bad%2Bkey"; "bad%40key"; "%C3%A9clair" ];
  (* A rejected put must not store the entry. *)
  expect "list has no bad keys" "GET" entries 200
    [ {|"key":"9lives"|}; {|"key":"good-key_1.x"|} ];
  let r = call "GET" entries () in
  check "bad keys not stored"
    (not (contains r.body "BadKey") && not (contains r.body "-bad"));
  (* ... and on remove, instead of a silent 204. *)
  List.iter
    (fun key ->
      expect ("remove bad key " ^ key) "DELETE" (entry key) 400
        key_error)
    [ "BadKey"; "-bad"; ".bad"; "_bad"; "bad%20key" ];
  (* Params decode beats the unknown-session 404. *)
  expect "unknown session bad key" "PUT"
    "/api/experimental/session/ses_fake/instructions/entries/BadKey"
    ~body:{|{"value":1}|} 400 key_error;
  expect "unknown session legal key" "PUT"
    "/api/experimental/session/ses_fake/instructions/entries/good"
    ~body:{|{"value":1}|} 404 [ "SessionNotFoundError" ];
  (* Params decode beats payload decode. *)
  expect "bad key bad payload" "PUT" (entry "BadKey") ~body:"{}" 400
    key_error;
  expect "legal key bad payload" "PUT" (entry "good") ~body:"{}" 400
    [ {|"kind":"Payload"|} ];
  (* Field order: sessionID before key. *)
  expect "bad sessionID bad key" "PUT"
    "/api/experimental/session/nope/instructions/entries/BadKey"
    ~body:{|{"value":1}|} 400
    [ {|"kind":"Params"|}; {|at [\"sessionID\"]|} ];
  (* Auth still runs first. *)
  let r =
    call ~password:"fake-password" "PUT" (entry "BadKey")
      ~body:{|{"value":1}|} ()
  in
  check
    (Printf.sprintf "auth first bad key (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_instructions_key_params ok (%d checks)\n"
      !total
  else begin
    Printf.printf "test_serve_instructions_key_params FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
