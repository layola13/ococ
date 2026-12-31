(* par759: serve experimental.push expiry semantics.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): core/src/push/list.ts checkBell rejects a bell
   whose until is not in the future with InvalidError "until must
   be in the future" (handlers/push.ts maps it to
   InvalidRequestError), for both device and session bells, after
   requireDevice for the device bell. setSettings rejects a paused
   settings whose until is not in the future the same way, and
   saves { paused: false } dropping until when not paused.
   readDevices/readSettings/readSessionBells prune expired
   devices, device session bells, session bells and paused
   settings on read, so push.get (list.info over targets) never
   shows them; requireDevice treats an expired device as not
   found for update/device-bell set/remove, and register treats
   an expired existing device as absent (paused/sessions/created
   reset). Payload decode of until as optional Time landed
   earlier (test_serve_push_nested_payload, which pinned the
   paused:false until echo this strip corrects).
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

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.)

let () =
  let dir = Filename.temp_file "serveq60" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let state = Server_gap.make_state ~directory:dir () in
  let call method_ path ?(body = "") () =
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
    Http_server.handle ~handler:(Server_gap.handler state) request
  in
  let expect name ~method_ ~path ~body status needles absent =
    let r = call method_ path ~body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status
       && List.for_all (contains r.body) needles
       && List.for_all (fun needle -> not (contains r.body needle)) absent);
    r
  in
  let key =
    "BGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfU="
  in
  let register device expires =
    Printf.sprintf
      {|{"callbackURL":"https://example.com/cb","expiresAt":%d,"publicKey":%S,"platform":"ios","name":"phone"}|}
      expires key
    |> fun body ->
    expect "register" ~method_:"PUT"
      ~path:("/api/experimental/push/device/" ^ device) ~body 200
      [ {|"publicKey":|} ] []
  in
  let device = "123e4567-e89b-12d3-a456-426614174000" in
  let device_path = "/api/experimental/push/device/" ^ device in
  ignore (register device 9999999999999);
  (* Past-until bells are rejected and not stored. *)
  ignore
    (expect "session bell past until" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_past"
       ~body:{|{"level":"all","until":1}|} 400
       [ {|"_tag":"InvalidRequestError"|};
         {|"message":"until must be in the future"|} ]
       []);
  ignore
    (expect "device bell past until" ~method_:"PUT"
       ~path:(device_path ^ "/session/ses_past")
       ~body:{|{"level":"none","until":1}|} 400
       [ {|"message":"until must be in the future"|} ] []);
  ignore
    (expect "past bells not stored" ~method_:"GET"
       ~path:"/api/experimental/push" ~body:"" 200 [] [ "ses_past" ]);
  (* Future-until bell still rides. *)
  ignore
    (expect "session bell future until" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_future"
       ~body:{|{"level":"attention","until":9999999999999}|} 200
       [ {|"level":"attention","until":9999999999999|} ] []);
  (* Settings: paused past until rejected; unpaused drops until. *)
  ignore
    (expect "settings paused past until" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:{|{"paused":true,"until":1}|} 400
       [ {|"message":"until must be in the future"|} ] []);
  ignore
    (expect "settings unpaused drops until" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:{|{"paused":false,"until":9999999999999}|} 200
       [ {|{"data":{"paused":false}}|} ] [ "until" ]);
  ignore
    (expect "settings paused future until kept" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:{|{"paused":true,"until":9999999999999}|} 200
       [ {|"paused":true,"until":9999999999999|} ] []);
  (* Short-lived device/bell/settings expire and prune on read. *)
  let short = "123e4567-e89b-12d3-a456-426614174001" in
  let short_path = "/api/experimental/push/device/" ^ short in
  ignore (register short (now_ms () + 100));
  ignore
    (expect "short device paused" ~method_:"PATCH" ~path:short_path
       ~body:{|{"paused":true}|} 200 [ {|"paused":true|} ] []);
  ignore
    (expect "short device bell" ~method_:"PUT"
       ~path:(short_path ^ "/session/ses_device")
       ~body:{|{"level":"all","until":9999999999999}|} 200 [] []);
  ignore
    (expect "short session bell" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_short"
       ~body:(Printf.sprintf {|{"level":"all","until":%d}|} (now_ms () + 100))
       200 [] []);
  ignore
    (expect "short settings" ~method_:"PUT"
       ~path:"/api/experimental/push/settings"
       ~body:(Printf.sprintf {|{"paused":true,"until":%d}|} (now_ms () + 100))
       200 [] []);
  Unix.sleepf 0.35;
  ignore
    (expect "get prunes expired" ~method_:"GET"
       ~path:"/api/experimental/push" ~body:"" 200
       [ {|"settings":{"paused":false}|}; "ses_future"; device ]
       [ short; "ses_short" ]);
  (* Expired device is not found for update and device bells;
     the not-found wins over the past-until check. *)
  ignore
    (expect "update expired device" ~method_:"PATCH" ~path:short_path
       ~body:{|{"paused":false}|} 404
       [ {|"_tag":"PushDeviceNotFoundError"|} ] []);
  ignore
    (expect "device bell expired device" ~method_:"PUT"
       ~path:(short_path ^ "/session/ses_x")
       ~body:{|{"level":"all","until":1}|} 404
       [ {|"_tag":"PushDeviceNotFoundError"|} ]
       [ "until must be in the future" ]);
  ignore
    (expect "device bell remove expired device" ~method_:"DELETE"
       ~path:(short_path ^ "/session/ses_device") ~body:"" 404
       [ {|"_tag":"PushDeviceNotFoundError"|} ] []);
  (* Re-registering an expired device starts fresh. *)
  ignore (register short 9999999999999);
  ignore
    (expect "re-registered device fresh" ~method_:"GET"
       ~path:"/api/experimental/push" ~body:"" 200
       [ short; {|"sessions":{}|} ] [ "ses_device" ]);
  if !failures = [] then
    Printf.printf "test_par759 ok (%d checks)\n" !total
  else begin
    Printf.printf "test_par759 FAIL %d/%d\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
