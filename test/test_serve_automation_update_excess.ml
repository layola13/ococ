(* serve experimental.automation.update excess-field parity.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1):
   protocol/groups/automation.ts update payload is
   Automation.UpdatePayload = schema/src/automation.ts Update
   { name?, trigger?, action?, expires?, timeout?, state? } --
   sessionID/directory exist only on CreateInput. No
   onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys: the handler
   (server/handlers/automation.ts update({ ...payload, id }))
   never sees them, whatever their type, and the per-directory
   automations gate resolves from the existing automation.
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
  let dir = Filename.temp_file "serveq34" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let state = Server_gap.make_state ~directory:dir () in
  Server_gap.set_flags state
    (Json.Object [ ("automations", Json.Bool true) ]);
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
  let create_body extra =
    Printf.sprintf
      {|{"name":"nightly","sessionID":"ses_original","directory":%S,"trigger":{"type":"every","every":"1h"},"action":{"type":"shell","command":"true"}%s}|}
      dir extra
  in
  let created = call "POST" "/api/experimental/automation"
      ~body:(create_body {|,"bogusCreate":7|}) () in
  check
    (Printf.sprintf "create legal, excess stripped (got %d %s)"
       created.status created.body)
    (created.status = 200
     && contains created.body {|"sessionID":"ses_original"|}
     && not (contains created.body "bogusCreate"));
  let id =
    match Json.parse created.body with
    | Ok json -> (
        match Option.bind (Json.find "data" json) (Json.find "id") with
        | Some (Json.String id) -> id
        | _ -> failwith "create returned no id")
    | Error e -> failwith (Json.error_to_string e)
  in
  let path = "/api/experimental/automation/" ^ id in
  let dir_field = Printf.sprintf {|"directory":%S|} dir in
  let expect name ?password ?(method_ = "PATCH") ?(path = path) ~body status
      needles absent =
    let r = call ?password method_ path ~body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status
       && List.for_all (contains r.body) needles
       && List.for_all (fun needle -> not (contains r.body needle)) absent)
  in
  (* Allowed Update fields still apply. *)
  expect "legal rename" ~body:{|{"name":"renamed"}|} 200
    [ {|"name":"renamed"|}; {|"sessionID":"ses_original"|}; dir_field ] [];
  expect "legal state" ~body:{|{"state":{"x":1}}|} 200
    [ {|"state":{"x":1}|} ] [];
  expect "legal expires false" ~body:{|{"expires":false}|} 200
    [ {|"name":"renamed"|} ] [];
  expect "legal timeout" ~body:{|{"timeout":"5 minutes"}|} 200
    [ {|"timeout":"5 minutes"|} ] [];
  (* Excess sessionID/directory: stripped, never stored, and
     their type is never decoded. *)
  expect "excess sessionID other" ~body:{|{"sessionID":"ses_evil"}|} 200
    [ {|"sessionID":"ses_original"|} ] [ "ses_evil" ];
  expect "excess sessionID number" ~body:{|{"sessionID":123}|} 200
    [ {|"sessionID":"ses_original"|} ] [];
  expect "excess sessionID bad string" ~body:{|{"sessionID":"nope"}|} 200
    [ {|"sessionID":"ses_original"|} ] [ "nope" ];
  expect "excess sessionID null" ~body:{|{"sessionID":null}|} 200
    [ {|"sessionID":"ses_original"|} ] [];
  expect "excess directory other" ~body:{|{"directory":"/tmp"}|} 200
    [ dir_field ] [ {|"directory":"/tmp"|} ];
  expect "excess directory number" ~body:{|{"directory":123}|} 200
    [ dir_field ] [];
  expect "excess directory relative" ~body:{|{"directory":"relative"}|} 200
    [ dir_field ] [ "relative" ];
  expect "excess directory null" ~body:{|{"directory":null}|} 200
    [ dir_field ] [];
  (* Other excess keys cannot overwrite stored Info fields. *)
  expect "excess bogus" ~body:{|{"bogus":123}|} 200
    [ {|"name":"renamed"|} ] [ "bogus" ];
  expect "excess id" ~body:{|{"id":"aut_evil"}|} 200
    [ Printf.sprintf {|"id":%S|} id ] [ "aut_evil" ];
  expect "excess status" ~body:{|{"status":"paused"}|} 200
    [ {|"status":"active"|} ] [ {|"status":"paused"|} ];
  expect "excess runCount" ~body:{|{"runCount":99}|} 200
    [ {|"runCount":0|} ] [ {|"runCount":99|} ];
  expect "excess projectID" ~body:{|{"projectID":"prj_evil"}|} 200
    [] [ "prj_evil" ];
  expect "excess time" ~body:{|{"time":{"created":1,"updated":1}}|} 200
    [] [ {|"created":1,|} ];
  expect "excess plus legal rename"
    ~body:{|{"name":"renamed2","bogus":true,"sessionID":"ses_evil"}|} 200
    [ {|"name":"renamed2"|}; {|"sessionID":"ses_original"|} ]
    [ "bogus"; "ses_evil" ];
  (* Decode of real Update fields still rejects, excess or not. *)
  expect "bad name type with excess"
    ~body:{|{"name":123,"bogus":1}|} 400
    [ {|"kind":"Payload"|}; "Expected string" ] [];
  expect "bad expires type with excess"
    ~body:{|{"expires":123,"sessionID":"ses_evil"}|} 400
    [ {|"kind":"Payload"|} ] [];
  expect "bad trigger type" ~body:{|{"trigger":"x"}|} 400
    [ {|"kind":"Payload"|} ] [];
  (* Create still decodes sessionID/directory (CreateInput). *)
  expect "create bad sessionID" ~method_:"POST"
    ~path:"/api/experimental/automation"
    ~body:
      (Printf.sprintf
         {|{"name":"x","sessionID":"nope","directory":%S,"trigger":{"type":"every","every":"1h"},"action":{"type":"shell","command":"true"}}|}
         dir)
    400 [ {|"kind":"Payload"|}; "Session.ID" ] [];
  expect "create directory number" ~method_:"POST"
    ~path:"/api/experimental/automation"
    ~body:
      {|{"name":"x","directory":123,"trigger":{"type":"every","every":"1h"},"action":{"type":"shell","command":"true"}}|}
    400 [ {|"kind":"Payload"|} ] [];
  (* Excess does not conjure a missing automation, and decode
     still runs before the not-found handler answer. *)
  expect "update missing with excess"
    ~path:"/api/experimental/automation/aut_missing"
    ~body:{|{"sessionID":"ses_evil","bogus":1}|} 404
    [ "AutomationNotFoundError" ] [];
  expect "update missing bad name"
    ~path:"/api/experimental/automation/aut_missing"
    ~body:{|{"name":123}|} 400 [ {|"kind":"Payload"|} ] [];
  (* The automations gate reads the existing automation's
     directory, not an excess payload directory: neither a
     disabled excess directory blocks, nor an enabled excess
     directory bypasses a disabled home directory. *)
  Server_gap.set_automation_directory_config state (fun d ->
      Some (d <> "/tmp"));
  expect "gate ignores disabled excess directory"
    ~body:{|{"directory":"/tmp","name":"renamed3"}|} 200
    [ {|"name":"renamed3"|}; dir_field ] [];
  Server_gap.set_automation_directory_config state (fun d ->
      Some (d <> dir));
  expect "gate not bypassed by excess directory"
    ~body:{|{"directory":"/tmp","name":"bypassed"}|} 403
    [ "Automations are disabled" ] [ "bypassed" ];
  Server_gap.set_automation_directory_config state (fun _ -> Some true);
  (* Stored row is clean after every excess attempt. *)
  expect "get after excess" ~method_:"GET" ~body:"" 200
    [ Printf.sprintf {|"id":%S|} id; {|"name":"renamed3"|};
      {|"sessionID":"ses_original"|}; dir_field; {|"status":"active"|};
      {|"runCount":0|} ]
    [ "bogus"; "ses_evil"; "aut_evil"; "prj_evil"; "bypassed" ];
  (* Auth still runs first. *)
  expect "auth first excess" ~password:"fake-password"
    ~body:{|{"sessionID":"ses_evil"}|} 401 [] [];
  if !failures = [] then
    Printf.printf "test_serve_automation_update_excess ok (%d checks)\n"
      !total
  else begin
    Printf.printf "test_serve_automation_update_excess FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
