(* serve experimental.automation.create/update nested
   trigger/action excess-field parity. Original (read-only text,
   ~/workspace/opencode, clone 2.5.1 vs aligned 2.6.6):
   schema/src/automation.ts Trigger is a tagged union
   at { type, at, tz? } / every { type, every, tz? } /
   cron { type, cron, tz? } / event { type, server, event,
   args? } (no tz on event), ActionInput is prompt
   { type, prompt, to? } / code { type, code, args? } /
   shell { type, command }, Target is { session } |
   { subagent, model? } with the other variant fields declared
   absent (Never), so those reject rather than strip. No
   onExcessProperty:"error" is configured for HttpApi payload
   decode (only decodeCodeResult sets it, for code results), so
   Effect Schema strips other excess keys inside trigger/action
   whatever their type: the handler
   (server/handlers/automation.ts create(payload) /
   update({ ...payload, id })) never sees them, and the stored
   Info trigger/action carry only variant fields. args/state are
   Schema.Json, so keys inside them are data, never stripped.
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
  let dir = Filename.temp_file "serveq35" "" in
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
  let expect name ?password ?(method_ = "POST")
      ?(path = "/api/experimental/automation") ~body status needles absent =
    let r = call ?password method_ path ~body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status
       && List.for_all (contains r.body) needles
       && List.for_all (fun needle -> not (contains r.body needle)) absent);
    r
  in
  let create name trigger action status needles absent =
    expect name
      ~body:
        (Printf.sprintf
           {|{"name":%S,"sessionID":"ses_nested","directory":%S,"trigger":%s,"action":%s}|}
           name dir
           trigger action)
      status needles absent
  in
  (* Legal variant fields are kept whole. *)
  let created =
    create "legal every shell"
      {|{"type":"every","every":"1h","tz":"UTC"}|}
      {|{"type":"shell","command":"true"}|} 200
      [ {|"trigger":{"type":"every","every":"1h","tz":"UTC"}|};
        {|"action":{"type":"shell","command":"true"}|}; {|"nextDueAt":|} ]
      []
  in
  let id =
    match Json.parse created.body with
    | Ok json -> (
        match Option.bind (Json.find "data" json) (Json.find "id") with
        | Some (Json.String id) -> id
        | _ -> failwith "create returned no id")
    | Error e -> failwith (Json.error_to_string e)
  in
  let path = "/api/experimental/automation/" ^ id in
  (* Trigger excess: bogus and cross-variant keys strip on
     create, whatever their type; legal fields stay. *)
  ignore
    (create "create every trigger excess"
       {|{"type":"every","every":"1h","tz":"UTC","bogusTrig":1,"at":"in 5 minutes","cron":"0 9 * * *","server":"evil"}|}
       {|{"type":"shell","command":"true"}|} 200
       [ {|"trigger":{"type":"every","every":"1h","tz":"UTC"}|} ]
       [ "bogusTrig"; "in 5 minutes"; "0 9"; "evil" ]);
  ignore
    (create "create trigger excess bad types"
       {|{"type":"cron","cron":"0 9 * * *","bogusObj":{"x":1},"bogusNum":123,"bogusNull":null,"every":999}|}
       {|{"type":"shell","command":"true"}|} 200
       [ {|"cron":"0 9 * * *"|} ]
       [ "bogusObj"; "bogusNum"; "bogusNull"; "999" ]);
  ignore
    (create "create at trigger excess"
       {|{"type":"at","at":"in 2 hours","every":"1h","cron":"0 9 * * *","bogusAt":true}|}
       {|{"type":"shell","command":"true"}|} 200
       [ {|"at":"in 2 hours"|} ] [ "bogusAt"; {|"every"|}; "0 9" ]);
  (* Event has no tz field: an excess tz strips and must not
     steer the stored Info tz. args is Json data, kept whole. *)
  ignore
    (create "create event trigger excess tz"
       {|{"type":"event","server":"srv","event":"evt","args":{"bogusArg":1},"tz":"Asia/Shanghai","at":"in 5 minutes"}|}
       {|{"type":"shell","command":"true"}|} 200
       [ {|"server":"srv"|}; {|"event":"evt"|}; {|"bogusArg":1|};
         {|"tz":"UTC"|} ]
       [ "Asia/Shanghai"; "in 5 minutes" ]);
  (* Action excess strips per variant; cross-variant keys too. *)
  ignore
    (create "create shell action excess"
       {|{"type":"every","every":"1h"}|}
       {|{"type":"shell","command":"true","prompt":"evil","code":"evil2","to":{"session":"ses_evil"},"bogusAct":1}|}
       200
       [ {|"action":{"type":"shell","command":"true"}|} ]
       [ "evil"; "bogusAct" ]);
  ignore
    (create "create prompt action excess"
       {|{"type":"every","every":"1h"}|}
       {|{"type":"prompt","prompt":"hi","to":{"session":"ses_target","bogusTo":1},"command":"evil","bogusAct":2}|}
       200
       [ {|"prompt":"hi"|}; {|"to":{"session":"ses_target"}|} ]
       [ "bogusTo"; "evil"; "bogusAct" ]);
  ignore
    (create "create prompt subagent target excess"
       {|{"type":"every","every":"1h"}|}
       {|{"type":"prompt","prompt":"hi","to":{"subagent":"build","model":"prov/mod","bogusTo":1}}|}
       200
       [ {|"subagent":"build"|}; {|"model":"prov/mod"|} ] [ "bogusTo" ]);
  (* Code args is Schema.Json: keys inside args are data. *)
  ignore
    (create "create code action excess args kept"
       {|{"type":"every","every":"1h"}|}
       {|{"type":"code","code":"return 1","args":{"bogusArg":1},"command":"evil","prompt":"evil2"}|}
       200
       [ {|"code":"return 1"|}; {|"bogusArg":1|} ] [ "evil" ]);
  (* Update: nested excess strips the same way, legal fields
     apply, and an event excess tz does not steer Info tz. *)
  ignore
    (expect "update trigger excess" ~method_:"PATCH" ~path
       ~body:
         {|{"trigger":{"type":"every","every":"2h","tz":"UTC","bogusTrig":1,"cron":"0 9 * * *"}}|}
       200
       [ {|"trigger":{"type":"every","every":"2h","tz":"UTC"}|} ]
       [ "bogusTrig"; "0 9" ]);
  ignore
    (expect "update action excess" ~method_:"PATCH" ~path
       ~body:
         {|{"action":{"type":"prompt","prompt":"yo","to":{"subagent":"build","bogusTo":1},"command":"evil","bogusAct":1}}|}
       200
       [ {|"prompt":"yo"|}; {|"subagent":"build"|} ]
       [ "bogusTo"; "evil"; "bogusAct" ]);
  ignore
    (expect "update event excess tz not steering" ~method_:"PATCH" ~path
       ~body:
         {|{"trigger":{"type":"event","server":"srv","event":"evt","tz":"Asia/Shanghai","bogusTrig":1}}|}
       200
       [ {|"server":"srv"|}; {|"tz":"UTC"|} ]
       [ "Asia/Shanghai"; "bogusTrig" ]);
  ignore
    (expect "update legal trigger action kept" ~method_:"PATCH" ~path
       ~body:
         {|{"trigger":{"type":"cron","cron":"0 9 * * *","tz":"UTC"},"action":{"type":"shell","command":"true"}}|}
       200
       [ {|"trigger":{"type":"cron","cron":"0 9 * * *","tz":"UTC"}|};
         {|"action":{"type":"shell","command":"true"}|} ]
       []);
  (* Stored row is clean after every excess attempt. *)
  ignore
    (expect "get after nested excess" ~method_:"GET" ~path ~body:"" 200
       [ Printf.sprintf {|"id":%S|} id;
         {|"trigger":{"type":"cron","cron":"0 9 * * *","tz":"UTC"}|};
         {|"action":{"type":"shell","command":"true"}|} ]
       [ "bogus"; "evil"; "Asia/Shanghai" ]);
  (* Decode of real fields still rejects, excess or not. *)
  ignore
    (create "bad trigger type with excess"
       {|{"type":123,"bogusTrig":1}|} {|{"type":"shell","command":"true"}|}
       400 [ {|"kind":"Payload"|} ] []);
  ignore
    (create "bad action non-object with excess"
       {|{"type":"every","every":"1h","bogusTrig":1}|} {|"x"|} 400
       [ {|"kind":"Payload"|} ] []);
  ignore
    (expect "bad name with nested excess" ~method_:"PATCH" ~path
       ~body:{|{"name":123,"trigger":{"type":"every","every":"1h","bogusTrig":1}}|}
       400 [ {|"kind":"Payload"|} ] []);
  (* Excess does not conjure a missing automation. *)
  ignore
    (expect "update missing with nested excess" ~method_:"PATCH"
       ~path:"/api/experimental/automation/aut_missing"
       ~body:{|{"trigger":{"type":"every","every":"1h","bogusTrig":1}}|} 404
       [ "AutomationNotFoundError" ] []);
  (* Auth still runs first. *)
  ignore
    (expect "auth first nested excess" ~password:"fake-password"
       ~method_:"PATCH" ~path
       ~body:{|{"trigger":{"type":"every","every":"1h","bogusTrig":1}}|} 401
       [] []);
  if !failures = [] then
    Printf.printf "test_serve_automation_nested_excess ok (%d checks)\n"
      !total
  else begin
    Printf.printf "test_serve_automation_nested_excess FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
