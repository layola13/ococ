(* serve experimental.push.* payload remaining-field decode
   parity. Original (read-only text, ~/workspace/opencode,
   clone 2.5.1 vs aligned 2.6.6): schema/src/push.ts Register is
   { callbackURL, expiresAt: Time, publicKey, platform, name,
   settings?: DeviceSettings }, DevicePatch is { paused?,
   settings?: DeviceSettings }, DeviceSettings is
   { default: Level }, Bell is { level, until?: Time },
   Settings is { paused, until?: Time }; Time is NonNegativeInt
   (schema/src/schema.ts Schema.Int >= 0) and Level is
   "all" | "attention" | "none". protocol/src/groups/push.ts
   wires those schemas as the endpoint payloads, so payload
   decode rejects a missing/bad expiresAt, a bad
   settings.default, and a bad until before the handler, in
   schema field order. Excess keys strip at decode (no
   onExcessProperty:"error" for HttpApi payloads).
   Failures are collected so the red-probe count shows. *)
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
  let dir = Filename.temp_file "serveq36" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let state = Server_gap.make_state ~directory:dir () in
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
    Http_server.handle ?password ~handler:(Server_gap.handler state) request
  in
  let expect name ?password ~method_ ~path ~body status needles absent =
    let r = call ?password method_ path ~body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status
       && List.for_all (contains r.body) needles
       && List.for_all (fun needle -> not (contains r.body needle)) absent);
    r
  in
  let device = "123e4567-e89b-12d3-a456-426614174000" in
  let device_path = "/api/experimental/push/device/" ^ device in
  let key =
    "BGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfU="
  in
  let register ?(expires = "9999999999999") ?(extra = "") () =
    Printf.sprintf
      {|{"callbackURL":"https://example.com/cb","expiresAt":%s,"publicKey":%S,"platform":"ios","name":"phone"%s}|}
      expires key extra
  in
  let payload_error_at field =
    [ {|"kind":"Payload"|}; Printf.sprintf {|at [\"%s\"]|} field ]
  in
  (* Legal register with nested settings; excess keys strip. *)
  ignore
    (expect "register legal settings excess" ~method_:"PUT" ~path:device_path
       ~body:
         (register
            ~extra:{|,"settings":{"default":"attention","bogusSet":1},"bogusTop":2|}
            ())
       200 [ {|"publicKey":|} ] [ "bogusSet"; "bogusTop" ]);
  ignore
    (expect "get after register" ~method_:"GET"
       ~path:"/api/experimental/push" ~body:"" 200
       [ {|"settings":{"default":"attention"}|} ] [ "bogus" ]);
  (* expiresAt is required Time, decoded second (after
     callbackURL, before publicKey/platform/name/settings). *)
  ignore
    (expect "register expiresAt missing" ~method_:"PUT" ~path:device_path
       ~body:
         (Printf.sprintf
            {|{"callbackURL":"https://example.com/cb","publicKey":%S,"platform":"ios","name":"phone"}|}
            key)
       400
       [ {|"kind":"Payload"|}; {|Missing key\n  at [\"expiresAt\"]|} ]
       []);
  ignore
    (expect "register expiresAt string" ~method_:"PUT" ~path:device_path
       ~body:(register ~expires:{|"soon"|} ()) 400
       ([ {|Expected number\n  at [\"expiresAt\"]|} ]
        @ payload_error_at "expiresAt")
       []);
  ignore
    (expect "register expiresAt fractional" ~method_:"PUT" ~path:device_path
       ~body:(register ~expires:"1.5" ()) 400
       [ {|Expected an integer\n  at [\"expiresAt\"]|} ] []);
  ignore
    (expect "register expiresAt negative" ~method_:"PUT" ~path:device_path
       ~body:(register ~expires:"-1" ()) 400
       [ {|Expected a value greater than or equal to 0\n  at [\"expiresAt\"]|} ]
       []);
  ignore
    (expect "register expiresAt null" ~method_:"PUT" ~path:device_path
       ~body:(register ~expires:"null" ()) 400
       [ {|Expected number\n  at [\"expiresAt\"]|} ] []);
  (* Field order: callbackURL before expiresAt, expiresAt
     before publicKey and before settings. *)
  ignore
    (expect "register callbackURL before expiresAt" ~method_:"PUT"
       ~path:device_path
       ~body:{|{"callbackURL":123,"expiresAt":"soon"}|} 400
       [ {|at [\"callbackURL\"]|} ] [ "expiresAt" ]);
  ignore
    (expect "register expiresAt before publicKey" ~method_:"PUT"
       ~path:device_path
       ~body:{|{"callbackURL":"https://example.com/cb","expiresAt":"soon"}|}
       400 [ {|at [\"expiresAt\"]|} ] [ "publicKey" ]);
  ignore
    (expect "register name before settings" ~method_:"PUT" ~path:device_path
       ~body:
         (Printf.sprintf
            {|{"callbackURL":"https://example.com/cb","expiresAt":9999999999999,"publicKey":%S,"platform":"ios","name":123,"settings":{"default":"bogus"}}|}
            key)
       400 [ {|at [\"name\"]|} ] [ "settings" ]);
  (* settings is DeviceSettings { default: Level }. *)
  ignore
    (expect "register settings default bogus" ~method_:"PUT"
       ~path:device_path
       ~body:(register ~extra:{|,"settings":{"default":"bogus"}|} ()) 400
       [ {|Expected Push.Level\n  at [\"settings\"][\"default\"]|} ] []);
  ignore
    (expect "register settings default missing" ~method_:"PUT"
       ~path:device_path ~body:(register ~extra:{|,"settings":{}|} ()) 400
       [ {|Missing key\n  at [\"settings\"][\"default\"]|} ] []);
  ignore
    (expect "register settings non-object" ~method_:"PUT" ~path:device_path
       ~body:(register ~extra:{|,"settings":"all"|} ()) 400
       [ {|Expected Push.DeviceSettings\n  at [\"settings\"]|} ] []);
  ignore
    (expect "register settings null" ~method_:"PUT" ~path:device_path
       ~body:(register ~extra:{|,"settings":null|} ()) 400
       [ {|Expected Push.DeviceSettings\n  at [\"settings\"]|} ] []);
  (* A past-but-valid expiresAt still reaches the handler. *)
  ignore
    (expect "register expiresAt past handler" ~method_:"PUT"
       ~path:device_path ~body:(register ~expires:"1" ()) 400
       [ "expiresAt must be in the future" ] [ {|"kind":"Payload"|} ]);
  (* DevicePatch settings decode, paused first; decode runs
     before the missing-device handler answer. *)
  ignore
    (expect "update settings default bogus" ~method_:"PATCH"
       ~path:device_path ~body:{|{"settings":{"default":"bogus"}}|} 400
       [ {|Expected Push.Level\n  at [\"settings\"][\"default\"]|} ] []);
  ignore
    (expect "update settings default missing" ~method_:"PATCH"
       ~path:device_path ~body:{|{"settings":{}}|} 400
       [ {|Missing key\n  at [\"settings\"][\"default\"]|} ] []);
  ignore
    (expect "update paused before settings" ~method_:"PATCH"
       ~path:device_path
       ~body:{|{"paused":"yes","settings":{"default":"bogus"}}|} 400
       [ {|at [\"paused\"]|} ] [ "settings" ]);
  ignore
    (expect "update legal settings excess" ~method_:"PATCH"
       ~path:device_path
       ~body:{|{"settings":{"default":"none","bogusSet":1},"bogusTop":2}|}
       200 [ {|"settings":{"default":"none"}|} ] [ "bogus" ]);
  ignore
    (expect "update missing device bad settings decode first"
       ~method_:"PATCH"
       ~path:"/api/experimental/push/device/123e4567-e89b-12d3-a456-426614174001"
       ~body:{|{"settings":{"default":"bogus"}}|} 400
       [ {|"kind":"Payload"|} ] [ "PushDeviceNotFoundError" ]);
  ignore
    (expect "update missing device legal 404" ~method_:"PATCH"
       ~path:"/api/experimental/push/device/123e4567-e89b-12d3-a456-426614174001"
       ~body:{|{"settings":{"default":"all"}}|} 404
       [ "PushDeviceNotFoundError" ] []);
  (* Bell until is optional Time, after level, on both bell
     endpoints; excess strips. *)
  ignore
    (expect "session bell until string" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_1"
       ~body:{|{"level":"all","until":"soon"}|} 400
       [ {|Expected number\n  at [\"until\"]|} ] []);
  ignore
    (expect "session bell until negative" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_1"
       ~body:{|{"level":"all","until":-5}|} 400
       [ {|Expected a value greater than or equal to 0\n  at [\"until\"]|} ]
       []);
  ignore
    (expect "session bell level before until" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_1"
       ~body:{|{"level":"bogus","until":"soon"}|} 400
       [ {|at [\"level\"]|} ] [ "until" ]);
  ignore
    (expect "session bell legal until excess" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_1"
       ~body:{|{"level":"attention","until":9999999999999,"bogusBell":1}|} 200
       [ {|"level":"attention","until":9999999999999|} ] [ "bogusBell" ]);
  ignore
    (expect "device bell until fractional" ~method_:"PUT"
       ~path:(device_path ^ "/session/ses_1")
       ~body:{|{"level":"all","until":1.5}|} 400
       [ {|Expected an integer\n  at [\"until\"]|} ] []);
  (* Settings until is optional Time, after paused. *)
  ignore
    (expect "settings until string" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:{|{"paused":true,"until":"soon"}|} 400
       [ {|Expected number\n  at [\"until\"]|} ] []);
  ignore
    (expect "settings until null" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:{|{"paused":true,"until":null}|} 400
       [ {|Expected number\n  at [\"until\"]|} ] []);
  ignore
    (expect "settings paused before until" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:{|{"paused":"yes","until":"soon"}|} 400
       [ {|at [\"paused\"]|} ] [ "until" ]);
  (* Unpaused settings drop until (setSettings, par759). *)
  ignore
    (expect "settings legal until excess" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:{|{"paused":false,"until":9999999999999,"bogusSet":1}|} 200
       [ {|{"data":{"paused":false}}|} ] [ "bogusSet"; "until" ]);
  (* Auth still runs first. *)
  ignore
    (expect "auth first bad settings" ~password:"fake-password"
       ~method_:"PATCH" ~path:device_path
       ~body:{|{"settings":{"default":"bogus"}}|} 401 [] []);
  if !failures = [] then
    Printf.printf "test_serve_push_nested_payload ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_push_nested_payload FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
