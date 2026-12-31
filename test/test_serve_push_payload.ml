(* serve experimental.push payload decode parity.
   Original (read-only text, ~/workspace/opencode, clone
   2.5.1): schema/src/push.ts Register is
   { callbackURL: String, expiresAt: Time, publicKey: String,
     platform: Platform, name: String,
     settings?: DeviceSettings { default: Level } },
   DevicePatch is { paused?: Boolean, settings?: DeviceSettings },
   Bell is { level: Level, until?: Time } and Settings is
   { paused: Boolean, until?: Time }, where Time is
   NonNegativeInt (schema/src/schema.ts Schema.Int >= 0) and
   Level is "all" | "attention" | "none". The optional()
   helper fields reject null. Payload decode runs in schema
   field order before the handler, so expiresAt/settings/until
   must be checked there, not silently stored or answered by
   the handler's own errors. Failures are collected so the
   red-probe count is visible. *)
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
  let dir = Filename.temp_file "serveq31" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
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
  let register = "/api/experimental/push/device/" ^ device in
  let bell =
    "/api/experimental/push/device/" ^ device ^ "/session/ses_1"
  in
  let unknown_bell =
    "/api/experimental/push/device/" ^ unknown_device ^ "/session/ses_1"
  in
  let payload_error at =
    [ {|"kind":"Payload"|}; Printf.sprintf {|at [%s]|} at ]
  in
  let expect name method_ path ?body status needles =
    let r = call method_ path ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && List.for_all (contains r.body) needles)
  in
  let key =
    "BGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfU="
  in
  let legal_register settings =
    Printf.sprintf
      {|{"callbackURL":"https://example.com/cb","expiresAt":9999999999999,"publicKey":"%s","platform":"ios","name":"phone"%s}|}
      key settings
  in
  (* Legal payloads reach the handler. *)
  expect "register legal" "PUT" register ~body:(legal_register "")
    200 [ {|"publicKey"|} ];
  expect "register legal settings" "PUT" register
    ~body:(legal_register {|,"settings":{"default":"attention"}|}) 200
    [ {|"publicKey"|} ];
  expect "update legal" "PATCH" register
    ~body:{|{"paused":true,"settings":{"default":"none"}}|} 200
    [ {|"default":"none"|} ];
  expect "update unknown legal" "PATCH"
    ("/api/experimental/push/device/" ^ unknown_device)
    ~body:{|{"paused":true}|} 404 [ "PushDeviceNotFoundError" ];
  expect "bell legal until" "PUT" bell
    ~body:{|{"level":"attention","until":9999999999999}|} 200
    [ {|"until":9999999999999|} ];
  (* until must be in the future (checkBell, par759); 0 rejects. *)
  expect "session bell legal" "PUT"
    "/api/experimental/push/session/ses_1"
    ~body:{|{"level":"all","until":9999999999999}|} 200
    [ {|"level":"all"|} ];
  expect "settings legal until" "PUT"
    "/api/experimental/push/settings"
    ~body:{|{"paused":true,"until":9999999999999}|} 200
    [ {|"paused":true|} ];
  (* Register expiresAt: required NonNegativeInt, second field. *)
  expect "register expiresAt missing" "PUT" register
    ~body:
      (Printf.sprintf
         {|{"callbackURL":"https://example.com/cb","publicKey":"%s","platform":"ios","name":"phone"}|}
         key)
    400
    ([ {|"kind":"Payload"|}; "Missing key" ]
     @ payload_error {|\"expiresAt\"|});
  expect "register expiresAt string" "PUT" register
    ~body:
      (Printf.sprintf
         {|{"callbackURL":"https://example.com/cb","expiresAt":"soon","publicKey":"%s","platform":"ios","name":"phone"}|}
         key)
    400
    ([ "Expected number" ] @ payload_error {|\"expiresAt\"|});
  expect "register expiresAt fraction" "PUT" register
    ~body:
      (Printf.sprintf
         {|{"callbackURL":"https://example.com/cb","expiresAt":1.5,"publicKey":"%s","platform":"ios","name":"phone"}|}
         key)
    400
    ([ "Expected an integer" ] @ payload_error {|\"expiresAt\"|});
  expect "register expiresAt negative" "PUT" register
    ~body:
      (Printf.sprintf
         {|{"callbackURL":"https://example.com/cb","expiresAt":-1,"publicKey":"%s","platform":"ios","name":"phone"}|}
         key)
    400
    ([ "Expected a value greater than or equal to 0" ]
     @ payload_error {|\"expiresAt\"|});
  expect "register expiresAt null" "PUT" register
    ~body:
      (Printf.sprintf
         {|{"callbackURL":"https://example.com/cb","expiresAt":null,"publicKey":"%s","platform":"ios","name":"phone"}|}
         key)
    400
    ([ "Expected number" ] @ payload_error {|\"expiresAt\"|});
  (* Field order: expiresAt beats a later missing publicKey,
     callbackURL beats a missing expiresAt, name beats settings. *)
  expect "register expiresAt before publicKey" "PUT" register
    ~body:
      {|{"callbackURL":"https://example.com/cb","expiresAt":"soon","platform":"ios","name":"phone"}|}
    400 (payload_error {|\"expiresAt\"|});
  expect "register callbackURL first" "PUT" register
    ~body:{|{"callbackURL":1,"platform":"ios","name":"phone"}|} 400
    (payload_error {|\"callbackURL\"|});
  expect "register name before settings" "PUT" register
    ~body:
      (Printf.sprintf
         {|{"callbackURL":"https://example.com/cb","expiresAt":9999999999999,"publicKey":"%s","platform":"ios","settings":{}}|}
         key)
    400 (payload_error {|\"name\"|});
  (* Register settings: DeviceSettings { default: Level }. *)
  expect "register settings empty" "PUT" register
    ~body:(legal_register {|,"settings":{}|}) 400
    ([ "Missing key" ]
     @ payload_error {|\"settings\"][\"default\"|});
  expect "register settings bad default" "PUT" register
    ~body:(legal_register {|,"settings":{"default":"loud"}|}) 400
    ([ "Expected Push.Level" ]
     @ payload_error {|\"settings\"][\"default\"|});
  expect "register settings null" "PUT" register
    ~body:(legal_register {|,"settings":null|}) 400
    ([ "Expected Push.DeviceSettings" ]
     @ payload_error {|\"settings\"|});
  expect "register settings string" "PUT" register
    ~body:(legal_register {|,"settings":"all"|}) 400
    ([ "Expected Push.DeviceSettings" ]
     @ payload_error {|\"settings\"|});
  (* DevicePatch settings, checked before the unknown-device 404. *)
  expect "update settings empty" "PATCH" register
    ~body:{|{"settings":{}}|} 400
    ([ "Missing key" ]
     @ payload_error {|\"settings\"][\"default\"|});
  expect "update settings bad default" "PATCH" register
    ~body:{|{"settings":{"default":1}}|} 400
    ([ "Expected Push.Level" ]
     @ payload_error {|\"settings\"][\"default\"|});
  expect "update settings null" "PATCH" register
    ~body:{|{"settings":null}|} 400
    ([ "Expected Push.DeviceSettings" ]
     @ payload_error {|\"settings\"|});
  expect "update unknown bad settings" "PATCH"
    ("/api/experimental/push/device/" ^ unknown_device)
    ~body:{|{"settings":{}}|} 400
    (payload_error {|\"settings\"][\"default\"|});
  expect "update paused null" "PATCH" register
    ~body:{|{"paused":null}|} 400
    ([ "Expected boolean" ] @ payload_error {|\"paused\"|});
  (* Bell until: optional NonNegativeInt, after level. *)
  expect "bell until string" "PUT" bell
    ~body:{|{"level":"all","until":"soon"}|} 400
    ([ "Expected number" ] @ payload_error {|\"until\"|});
  expect "bell until fraction" "PUT" bell
    ~body:{|{"level":"all","until":1.5}|} 400
    ([ "Expected an integer" ] @ payload_error {|\"until\"|});
  expect "bell until negative" "PUT" bell
    ~body:{|{"level":"all","until":-1}|} 400
    ([ "Expected a value greater than or equal to 0" ]
     @ payload_error {|\"until\"|});
  expect "bell until null" "PUT" bell
    ~body:{|{"level":"all","until":null}|} 400
    ([ "Expected number" ] @ payload_error {|\"until\"|});
  expect "bell level before until" "PUT" bell
    ~body:{|{"level":"loud","until":"soon"}|} 400
    ([ "Expected Push.Level" ] @ payload_error {|\"level\"|});
  expect "bell unknown bad until" "PUT" unknown_bell
    ~body:{|{"level":"all","until":"soon"}|} 400
    (payload_error {|\"until\"|});
  expect "session bell until string" "PUT"
    "/api/experimental/push/session/ses_1"
    ~body:{|{"level":"all","until":"soon"}|} 400
    (payload_error {|\"until\"|});
  (* Settings until, after paused. *)
  expect "settings until string" "PUT"
    "/api/experimental/push/settings"
    ~body:{|{"paused":true,"until":"soon"}|} 400
    ([ "Expected number" ] @ payload_error {|\"until\"|});
  expect "settings until negative" "PUT"
    "/api/experimental/push/settings"
    ~body:{|{"paused":true,"until":-1}|} 400
    ([ "Expected a value greater than or equal to 0" ]
     @ payload_error {|\"until\"|});
  expect "settings until null" "PUT" "/api/experimental/push/settings"
    ~body:{|{"paused":true,"until":null}|} 400
    ([ "Expected number" ] @ payload_error {|\"until\"|});
  expect "settings paused before until" "PUT"
    "/api/experimental/push/settings"
    ~body:{|{"until":"soon"}|} 400 (payload_error {|\"paused\"|});
  (* Auth still runs first. *)
  let r =
    call ~password:"fake-password" "PUT"
      "/api/experimental/push/settings"
      ~body:{|{"paused":true,"until":"soon"}|} ()
  in
  check
    (Printf.sprintf "auth first bad until (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_push_payload ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_push_payload FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
