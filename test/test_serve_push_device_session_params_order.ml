(* serve experimental.push.device.session.set/remove params
   field-order parity.
   Original (read-only text, ~/workspace/opencode, clone
   2.5.1): protocol/src/groups/push.ts declares
   push.device.session.set/remove params
   { deviceID: Push.DeviceID, sessionID: Session.ID } --
   deviceID first, the only checked params pair whose schema
   order is not sessionID first. schema/src/push.ts DeviceID
   is the lowercase UUID pattern; schema/src/session-id.ts
   SessionID is isStartingWith "ses". Params decode runs in
   schema field order before the handler and before payload
   decode, so when both params are bad the 400
   InvalidRequestError kind Params must report ["deviceID"],
   not ["sessionID"]. A legal deviceID with a bad sessionID
   still reports ["sessionID"], params still beat the
   unknown-device 404 and payload decode, and other
   session-first routes keep reporting ["sessionID"] first.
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
  let dir = Filename.temp_file "serveq28" "" in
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
  let device = "123e4567-e89b-12d3-a456-426614174000" in
  let unknown_device = "123e4567-e89b-12d3-a456-426614174001" in
  let bell device_id session_id =
    "/api/experimental/push/device/" ^ device_id ^ "/session/" ^ session_id
  in
  let device_error =
    [ {|"kind":"Params"|};
      {|Expected a string matching the RegExp ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$\n  at [\"deviceID\"]|}
    ]
  in
  let session_error =
    [ {|"kind":"Params"|};
      {|Expected a string starting with \"ses\"\n  at [\"sessionID\"]|} ]
  in
  let expect name method_ path ?body status needles =
    let r = call method_ path ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  (* Legal device + legal session reach the handler. *)
  expect "register device" "PUT"
    ("/api/experimental/push/device/" ^ device)
    ~body:
      {|{"callbackURL":"https://example.com/cb","expiresAt":9999999999999,"publicKey":"BGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfU=","platform":"ios","name":"phone"}|}
    200 [ {|"publicKey"|} ];
  expect "set legal bell" "PUT" (bell device "ses_1")
    ~body:{|{"level":"attention"}|} 200 [ {|"level":"attention"|} ];
  expect "remove legal bell" "DELETE" (bell device "ses_1") 204 [];
  (* Both params bad: schema order reports deviceID first. *)
  List.iter
    (fun bad_device ->
      expect ("set both bad " ^ bad_device) "PUT" (bell bad_device "nope")
        ~body:{|{"level":"all"}|} 400 device_error)
    [ "notuuid";
      "123E4567-E89B-12D3-A456-426614174000";
      "123e4567-e89b-12d3-a456" ];
  List.iter
    (fun bad_device ->
      expect ("remove both bad " ^ bad_device) "DELETE"
        (bell bad_device "nope") 400 device_error)
    [ "notuuid"; "123E4567-E89B-12D3-A456-426614174000" ];
  (* One bad param reports that param. *)
  expect "set bad device legal session" "PUT" (bell "notuuid" "ses_1")
    ~body:{|{"level":"all"}|} 400 device_error;
  expect "set legal device bad session" "PUT" (bell device "nope")
    ~body:{|{"level":"all"}|} 400 session_error;
  expect "remove legal device bad session" "DELETE" (bell device "nope")
    400 session_error;
  expect "remove bad device legal session" "DELETE"
    (bell "notuuid" "ses_1") 400 device_error;
  (* Params decode beats the unknown-device 404. *)
  expect "unknown device bad session" "PUT"
    (bell unknown_device "nope") ~body:{|{"level":"all"}|} 400
    session_error;
  expect "unknown device legal session" "PUT"
    (bell unknown_device "ses_1") ~body:{|{"level":"all"}|} 404
    [ "PushDeviceNotFoundError" ];
  expect "unknown device remove legal session" "DELETE"
    (bell unknown_device "ses_1") 404 [ "PushDeviceNotFoundError" ];
  (* Params decode beats payload decode, in field order. *)
  expect "both bad bad payload" "PUT" (bell "notuuid" "nope") ~body:"{}"
    400 device_error;
  expect "legal device bad session bad payload" "PUT" (bell device "nope")
    ~body:"{}" 400 session_error;
  expect "legal params bad payload" "PUT" (bell device "ses_1") ~body:"{}"
    400 [ {|"kind":"Payload"|} ];
  (* Neighbouring routes keep their own order: push.session.set
     has only sessionID, session.message is sessionID first. *)
  expect "push session set bad session" "PUT"
    "/api/experimental/push/session/nope" ~body:{|{"level":"all"}|} 400
    session_error;
  expect "session message both bad" "GET"
    "/api/session/nope/message/nope" 400 session_error;
  (* Auth still runs first. *)
  let r =
    call ~password:"fake-password" "PUT" (bell "notuuid" "nope")
      ~body:{|{"level":"all"}|} ()
  in
  check
    (Printf.sprintf "auth first both bad (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf
      "test_serve_push_device_session_params_order ok (%d checks)\n" !total
  else begin
    Printf.printf
      "test_serve_push_device_session_params_order FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
