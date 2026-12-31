(* par761: serve experimental.push rejectSubagent strip.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): server/src/handlers/push.ts rejectSubagent
   looks the session up (sessions.get, Option: an unknown session
   is not rejected) and fails InvalidRequestError "Set the bell
   on the top-level session, not on a subagent" when the session
   has a parentID. It runs first in setDeviceBell (before
   requireDevice / checkBell in list.setDeviceBell) and in
   setSessionBell (before checkBell); removeDeviceBell and
   removeSessionBell do not reject. Payload decode still runs
   before the handler, so a malformed bell beats the rejection.
   ococ push_handler set both bells for any session id.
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

let info id parent_id : Push_sender.session_info =
  {
    Push_sender.id;
    parent_id;
    title = "";
    directory = "";
    last_text = None;
    last_message_id = None;
    background = [];
    subagent_running = false;
  }

let () =
  let dir = Filename.temp_file "serveq62" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let state = Server_gap.make_state ~directory:dir () in
  Server_gap.set_push_session_lookup state (fun session_id ->
      match session_id with
      | "ses_child" -> Some (info session_id (Some "ses_parent"))
      | "ses_top" -> Some (info session_id None)
      | "ses_emptyparent" -> Some (info session_id (Some ""))
      | _ -> None);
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
  let reject_needles =
    [
      {|"_tag":"InvalidRequestError"|};
      {|"message":"Set the bell on the top-level session, not on a subagent"|};
    ]
  in
  let device = "123e4567-e89b-12d3-a456-426614174000" in
  let device_path = "/api/experimental/push/device/" ^ device in
  let key =
    "BGsX0fLhLEJH+Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT+NC4v4af5uO5+tKfA+eFivOM1drMV7Oy7ZAaDe/UfU="
  in
  ignore
    (expect "register" ~method_:"PUT" ~path:device_path
       ~body:
         (Printf.sprintf
            {|{"callbackURL":"https://example.com/cb","expiresAt":9999999999999,"publicKey":%S,"platform":"ios","name":"phone"}|}
            key)
       200 [ {|"publicKey":|} ] []);
  (* Subagent bells are rejected on both set faces, and nothing
     is stored. *)
  ignore
    (expect "session bell subagent" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_child"
       ~body:{|{"level":"all"}|} 400 reject_needles []);
  ignore
    (expect "device bell subagent" ~method_:"PUT"
       ~path:(device_path ^ "/session/ses_child")
       ~body:{|{"level":"attention"}|} 400 reject_needles []);
  ignore
    (expect "get after rejects" ~method_:"GET"
       ~path:"/api/experimental/push" ~body:"" 200 [] [ "ses_child" ]);
  (* Rejection precedes requireDevice and checkBell: unknown
     device and past until still answer the subagent error. *)
  ignore
    (expect "device bell subagent unknown device" ~method_:"PUT"
       ~path:
         "/api/experimental/push/device/123e4567-e89b-12d3-a456-426614174999/session/ses_child"
       ~body:{|{"level":"all"}|} 400 reject_needles
       [ "PushDeviceNotFoundError" ]);
  ignore
    (expect "session bell subagent past until" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_child"
       ~body:{|{"level":"all","until":1}|} 400 reject_needles
       [ "until must be in the future" ]);
  (* Payload decode precedes the handler: a bad level answers
     the payload error, not the subagent rejection. *)
  let r =
    call "PUT" "/api/experimental/push/session/ses_child"
      ~body:{|{"level":"loud"}|} ()
  in
  check "bad level beats reject"
    (r.status = 400
     && not (contains r.body "top-level session"));
  (* Top-level, unknown and empty-parent sessions still set. *)
  ignore
    (expect "session bell top" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_top"
       ~body:{|{"level":"all"}|} 200 [ {|"level":"all"|} ] []);
  ignore
    (expect "session bell unknown" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_unknown"
       ~body:{|{"level":"none"}|} 200 [ {|"level":"none"|} ] []);
  ignore
    (expect "device bell top" ~method_:"PUT"
       ~path:(device_path ^ "/session/ses_top")
       ~body:{|{"level":"attention"}|} 200 [ {|"level":"attention"|} ] []);
  ignore
    (expect "session bell empty parent" ~method_:"PUT"
       ~path:"/api/experimental/push/session/ses_emptyparent"
       ~body:{|{"level":"all"}|} 200 [ {|"level":"all"|} ] []);
  (* Removes do not reject: a subagent bell seeded before the
     session became a child can still be cleared. *)
  ignore
    (expect "remove session bell subagent" ~method_:"DELETE"
       ~path:"/api/experimental/push/session/ses_child" ~body:"" 204 [] []);
  ignore
    (expect "remove device bell subagent" ~method_:"DELETE"
       ~path:(device_path ^ "/session/ses_child") ~body:"" 204 [] []);
  if !failures = [] then
    Printf.printf "test_par761 ok %d/%d\n" !total !total
  else begin
    Printf.printf "test_par761 FAIL %d/%d\n" (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
