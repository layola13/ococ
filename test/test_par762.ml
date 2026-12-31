(* par762: serve experimental.push sender targets expiry strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): core/src/push/sender.ts deliver/clear read
   list.targets() (core/src/push/list.ts), which prunes before
   deciding: readSettings drops an expired-until settings row to
   {paused:false}, readDevices removes expired devices and
   expired per-device bells (persisting the cleaned row), and
   readSessionBells removes expired session bells. So an expired
   pause no longer suppresses, an expired bell no longer sets the
   level (resolution falls through device bell -> session bell ->
   device default), and an expired device is never posted to,
   including on clear. ococ push_sender_env read the raw state
   tables, so between push.get calls the sender acted on expired
   pause/bells/devices. Expiry is seeded by moving stored times
   into the past, which is what the passage of time does to a
   live row; delivery is observed on a local callback listener.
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

(* Local callback listener: counts POSTs, answers 200. *)
let hits = ref 0

let start_listener () =
  let socket = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt socket Unix.SO_REUSEADDR true;
  Unix.bind socket (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen socket 16;
  let port =
    match Unix.getsockname socket with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> failwith "listener port"
  in
  let rec serve () =
    (match Unix.accept socket with
     | client, _ ->
         let buffer = Bytes.create 8192 in
         let rec drain () =
           match Unix.recv client buffer 0 (Bytes.length buffer) [] with
           | 0 -> ()
           | n ->
               if contains (Bytes.sub_string buffer 0 n) "\r\n\r\n" then ()
               else drain ()
         in
         (try drain () with Unix.Unix_error _ -> ());
         incr hits;
         let reply =
           "HTTP/1.1 200 OK\r\ncontent-length: 2\r\nconnection: close\r\n\r\n{}"
         in
         ignore (Unix.send client (Bytes.of_string reply) 0 (String.length reply) []);
         Unix.close client
     | exception Unix.Unix_error _ -> ());
    serve ()
  in
  ignore (Thread.create serve ());
  port

let device_id = "123e4567-e89b-12d3-a456-426614174000"
let key =
  "BGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfU="

let future = 9999999999999

let bell level until =
  Json.Object
    ([ ("level", Json.String level) ]
    @ match until with
      | Some until -> [ ("until", Json.Number (string_of_int until)) ]
      | None -> [])

let notification id : Push_sender.notification =
  {
    Push_sender.id;
    type_ = "turn";
    session_id = "ses_1";
    directory = "";
    time = 1;
    title = "t";
    body = "Finished";
    data = Json.Object [];
    attention = true;
  }

let () =
  let dir = Filename.temp_file "serveq63" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let port = start_listener () in
  (* Fresh state with one registered device whose callback is
     pointed at the local listener after registration. *)
  let fresh ?(default_level = "all") () =
    let state = Server_gap.make_state ~directory:dir () in
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "PUT /api/experimental/push/device/%s HTTP/1.1\r\n\
              host: localhost\r\ncontent-type: application/json\r\n\
              content-length: %d\r\n\r\n%s"
             device_id
             (String.length
                (Printf.sprintf
                   {|{"callbackURL":"https://example.com/cb","expiresAt":%d,"publicKey":%S,"platform":"ios","name":"phone","settings":{"default":%S}}|}
                   future key default_level))
             (Printf.sprintf
                {|{"callbackURL":"https://example.com/cb","expiresAt":%d,"publicKey":%S,"platform":"ios","name":"phone","settings":{"default":%S}}|}
                future key default_level))
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    let response = Http_server.handle ~handler:(Server_gap.handler state) request in
    if response.status <> 200 then
      failwith ("register failed: " ^ response.body);
    let device = Hashtbl.find state.Server_gap.push_devices device_id in
    Hashtbl.replace state.Server_gap.push_devices device_id
      {
        device with
        Server_gap.callback_url =
          Printf.sprintf "http://127.0.0.1:%d/cb" port;
      };
    state
  in
  let sent state id = Hashtbl.mem state.Server_gap.push_sent ("push:sent:" ^ id) in
  (* Expired device: never a target, no sent record. *)
  let state = fresh () in
  let device = Hashtbl.find state.Server_gap.push_devices device_id in
  Hashtbl.replace state.Server_gap.push_devices device_id
    { device with Server_gap.expires_at = 1 };
  let before = !hits in
  Server_gap.push_send state (notification "n-expired-device");
  check "expired device not posted" (!hits = before);
  check "expired device no sent record" (not (sent state "n-expired-device"));
  check "expired device pruned"
    (not (Hashtbl.mem state.Server_gap.push_devices device_id));
  (* Expired global pause: delivery resumes. *)
  let state = fresh () in
  state.Server_gap.push_settings <-
    Json.Object
      [ ("paused", Json.Bool true); ("until", Json.Number "1") ];
  let before = !hits in
  Server_gap.push_send state (notification "n-expired-pause");
  check "expired pause delivers" (!hits = before + 1);
  check "expired pause sent record" (sent state "n-expired-pause");
  check "expired pause settings reset"
    (state.Server_gap.push_settings
     = Json.Object [ ("paused", Json.Bool false) ]);
  (* Live global pause still suppresses. *)
  let state = fresh () in
  state.Server_gap.push_settings <-
    Json.Object
      [
        ("paused", Json.Bool true);
        ("until", Json.Number (string_of_int future));
      ];
  let before = !hits in
  Server_gap.push_send state (notification "n-live-pause");
  check "live pause suppresses" (!hits = before && not (sent state "n-live-pause"));
  (* Expired session bell none: falls through to device default. *)
  let state = fresh () in
  Hashtbl.replace state.Server_gap.push_session_bells "ses_1" (bell "none" (Some 1));
  let before = !hits in
  Server_gap.push_send state (notification "n-expired-session-bell");
  check "expired session bell delivers" (!hits = before + 1);
  check "expired session bell pruned"
    (not (Hashtbl.mem state.Server_gap.push_session_bells "ses_1"));
  (* Live session bell none still suppresses. *)
  let state = fresh () in
  Hashtbl.replace state.Server_gap.push_session_bells "ses_1"
    (bell "none" (Some future));
  let before = !hits in
  Server_gap.push_send state (notification "n-live-session-bell");
  check "live session bell suppresses"
    (!hits = before && not (sent state "n-live-session-bell"));
  (* Expired device bell none: falls through to default. *)
  let state = fresh () in
  let device = Hashtbl.find state.Server_gap.push_devices device_id in
  device.Server_gap.sessions <- [ ("ses_1", bell "none" (Some 1)) ];
  let before = !hits in
  Server_gap.push_send state (notification "n-expired-device-bell");
  check "expired device bell delivers" (!hits = before + 1);
  check "expired device bell pruned" (device.Server_gap.sessions = []);
  (* Expired device bell attention over a live session bell none:
     resolution falls to the session bell and suppresses. *)
  let state = fresh () in
  let device = Hashtbl.find state.Server_gap.push_devices device_id in
  device.Server_gap.sessions <- [ ("ses_1", bell "attention" (Some 1)) ];
  Hashtbl.replace state.Server_gap.push_session_bells "ses_1"
    (bell "none" (Some future));
  let before = !hits in
  Server_gap.push_send state (notification "n-expired-device-over-session");
  check "expired device bell falls to session bell"
    (!hits = before && not (sent state "n-expired-device-over-session"));
  (* Expired session bell all over a device default none:
     resolution falls to the default and suppresses. *)
  let state = fresh ~default_level:"none" () in
  Hashtbl.replace state.Server_gap.push_session_bells "ses_1" (bell "all" (Some 1));
  let before = !hits in
  Server_gap.push_send state (notification "n-expired-session-over-default");
  check "expired session bell falls to default"
    (!hits = before && not (sent state "n-expired-session-over-default"));
  (* Clear to an expired device posts nothing; clear to a live
     device still posts. *)
  let state = fresh () in
  let device = Hashtbl.find state.Server_gap.push_devices device_id in
  Hashtbl.replace state.Server_gap.push_devices device_id
    { device with Server_gap.expires_at = 1 };
  Hashtbl.replace state.Server_gap.push_sent "push:sent:n-clear-expired"
    (Json.Object
       [
         ("sessionID", Json.String "ses_1");
         ("devices", Json.Array [ Json.String device_id ]);
       ]);
  let before = !hits in
  Server_gap.push_clear state ~ids:[ "n-clear-expired" ] ~time:2;
  check "clear expired device not posted" (!hits = before);
  let state = fresh () in
  Hashtbl.replace state.Server_gap.push_sent "push:sent:n-clear-live"
    (Json.Object
       [
         ("sessionID", Json.String "ses_1");
         ("devices", Json.Array [ Json.String device_id ]);
       ]);
  let before = !hits in
  Server_gap.push_clear state ~ids:[ "n-clear-live" ] ~time:2;
  check "clear live device posted" (!hits = before + 1);
  (* Stored settings with an expired until are reset even when
     paused is false (readSettings removes the row whole), so
     push.get never echoes the stale until. *)
  let state = fresh () in
  state.Server_gap.push_settings <-
    Json.Object
      [ ("paused", Json.Bool false); ("until", Json.Number "1") ];
  let request =
    match
      Http_server.parse_request
        "GET /api/experimental/push HTTP/1.1\r\nhost: localhost\r\n\r\n"
    with
    | Ok request -> request
    | Error message -> failwith message
  in
  let response = Http_server.handle ~handler:(Server_gap.handler state) request in
  check "get resets expired-until unpaused settings"
    (response.status = 200
     && contains response.body {|"settings":{"paused":false}|}
     && not (contains response.body {|"until":1|}));
  if !failures = [] then
    Printf.printf "test_par762 ok %d/%d\n" !total !total
  else begin
    Printf.printf "test_par762 FAIL %d/%d\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
