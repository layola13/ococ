(* serve session.form.cancel query decode parity.
   Original (read-only text, ~/workspace/opencode):
   protocol/src/groups/session.ts session.form.cancel query
   Struct with one field, message (optional String); params
   sessionID String, formID Form.ID (frm_ prefix). The
   form-location middleware (server/src/middleware/
   form-location.ts) resolves the session before the wrapped
   decode+handler effect runs, so an unknown session answers
   SessionNotFoundError ahead of a bad query; params decode
   (formID prefix) also precedes the query check in the
   existing chain. Inside the query, a scalar message given
   repeated or bracket keys (message[]=, message[0]=,
   message[foo]=, plain+bracket, percent-encoded brackets)
   decodes as an array/object and fails Expected string at
   ["message"] (kind Query) -- the repeated form is par150
   dual-serve verified. Unknown keys are ignored. A bad
   query must not settle a pending form.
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
  let dir = Filename.temp_file "serveq7" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.5.1" store
  in
  let call method_ path ?(body = "") () =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: %d\r\n\r\n%s"
             method_ path (String.length body) body)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let sid = "ses_serveq7" in
  let response =
    call "POST" "/api/session"
      ~body:(Printf.sprintf {|{"id":"%s"}|} sid)
      ()
  in
  check "create session" (response.status < 300);
  let form = "/api/session/" ^ sid ^ "/form" in
  let cancel = form ^ "/frm_nope" in
  let expect name path status needle =
    let r = call "DELETE" path () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && contains r.body needle)
  in
  let q_message = {|Expected string\n  at [\"message\"]|} in
  (* legal forms reach the handler: missing form 404 *)
  expect "cancel no query" cancel 404 "FormNotFoundError";
  expect "cancel message" (cancel ^ "?message=bye") 404
    "FormNotFoundError";
  expect "cancel empty message" (cancel ^ "?message=") 404
    "FormNotFoundError";
  expect "cancel unknown key ignored" (cancel ^ "?bogus=1&message=bye")
    404 "FormNotFoundError";
  expect "cancel unknown bracket ignored" (cancel ^ "?bogus[]=1") 404
    "FormNotFoundError";
  (* repeated message already fails decode (par150) *)
  expect "cancel dup message" (cancel ^ "?message=a&message=b") 400
    q_message;
  (* bracket message forms decode as array/object *)
  expect "cancel message[]" (cancel ^ "?message[]=bye") 400 q_message;
  expect "cancel message[0]" (cancel ^ "?message[0]=bye") 400 q_message;
  expect "cancel message[foo]" (cancel ^ "?message[foo]=bye") 400
    q_message;
  expect "cancel plain+bracket" (cancel ^ "?message=bye&message[]=x") 400
    q_message;
  expect "cancel bracket+plain" (cancel ^ "?message[]=x&message=bye") 400
    q_message;
  expect "cancel encoded bracket" (cancel ^ "?message%5B%5D=bye") 400
    q_message;
  expect "cancel encoded bracket plain mix"
    (cancel ^ "?message=bye&message%5Bfoo%5D=x") 400 q_message;
  let r = call "DELETE" (cancel ^ "?message[]=bye") () in
  check "cancel bracket kind Query"
    (contains r.body {|"kind":"Query"|});
  (* middleware resolves the session first: unknown session
     beats a bad query *)
  let unknown = "/api/session/ses_unknown7/form/frm_nope" in
  expect "unknown session legal query" (unknown ^ "?message=bye") 404
    "SessionNotFoundError";
  expect "unknown session dup message" (unknown ^ "?message=a&message=b")
    404 "SessionNotFoundError";
  expect "unknown session bracket message" (unknown ^ "?message[]=bye")
    404 "SessionNotFoundError";
  (* params decode precedes query: bad formID prefix wins *)
  expect "bad formID + bracket message"
    (form ^ "/nope?message[]=bye") 400 {|at [\"formID\"]|};
  expect "bad formID + dup message" (form ^ "/nope?message=a&message=b")
    400 {|at [\"formID\"]|};
  (* stateful journey: a bad-query cancel must not settle a
     pending form; the legal cancel then succeeds, and a
     repeat cancel reports already settled *)
  let response =
    call "POST" form
      ~body:
        {|{"id":"frm_serveq7","title":"T","fields":[{"key":"k","type":"string"}]}|}
      ()
  in
  check "create form" (response.status < 300);
  let pending = form ^ "/frm_serveq7" in
  expect "pending bracket cancel rejected" (pending ^ "?message[]=bye")
    400 q_message;
  expect "pending plain+bracket cancel rejected"
    (pending ^ "?message=bye&message[0]=x") 400 q_message;
  let r = call "GET" pending () in
  check "form still pending after bad cancels" (r.status = 200);
  let r = call "DELETE" (pending ^ "?message=bye") () in
  check "legal cancel 204" (r.status = 204);
  expect "repeat cancel settled" (pending ^ "?message=bye") 409
    "FormAlreadySettledError";
  expect "settled bracket cancel still decode 400"
    (pending ^ "?message[]=bye") 400 q_message;
  if !failures <> [] then begin
    Printf.eprintf "serve_form_cancel_query: %d/%d FAILED:\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.eprintf "  - %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "serve_form_cancel_query: %d/%d ok\n" !total !total
