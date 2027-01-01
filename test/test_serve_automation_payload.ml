(* serve experimental.automation create/update payload decode parity.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1):
   schema/src/automation.ts CreateInput is { sessionID?, directory?,
   name: String minLength 1, trigger: Trigger, action: ActionInput,
   expires?, timeout?, state? } and Update is the same name/trigger/
   action fields all optional with expires/timeout String|false.
   Trigger is a tagged union: at { at: String, tz? },
   every { every: Automation.Duration, tz? }, cron { cron: String,
   tz? }, event { server: NonEmptyString, event: NonEmptyString,
   args?: Record<String, Json> }. ActionInput is a tagged union:
   prompt { prompt: String minLength 1, to?: Target },
   code { code: String minLength 1, args?: Json },
   shell { command: NonEmptyString }. Target is
   { session: Session.ID } | { subagent: Agent.ID, model? } with the
   other variant's fields declared absent, model matching
   ^[^/#]+/[^#]+(#[^#]+)?$. The optional() helper fields reject null.
   Payload decode runs in schema field order before the handler, so
   name/trigger/action variant fields must be checked there, not
   stored verbatim or answered by the handler's own errors (or, on
   update, by the not-found lookup). Failures are collected so the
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
  let dir = Filename.temp_file "serveq32" "" in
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
  let create = "/api/experimental/automation" in
  let unknown = create ^ "/aut_fake0000000000000000000" in
  let payload_error at =
    [ {|"kind":"Payload"|}; Printf.sprintf {|at [%s]|} at ]
  in
  let expect name method_ path ?body status needles =
    let r = call method_ path ?body () in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = status && List.for_all (contains r.body) needles);
    r
  in
  let shell = {|{"type":"shell","command":"echo hi"}|} in
  let every = {|{"type":"every","every":"1 hour"}|} in
  let body ?(name = {|"nightly"|}) ?(trigger = every) ?(action = shell)
      ?(extra = "") () =
    Printf.sprintf
      {|{"name":%s,"sessionID":"ses_payload","trigger":%s,"action":%s%s}|}
      name trigger
      action extra
  in
  (* Legal payloads reach the handler. *)
  let created =
    expect "create every+shell legal" "POST" create ~body:(body ()) 200
      [ {|"name":"nightly"|} ]
  in
  let automation_id =
    let marker = {|"id":"|} in
    let rec find i =
      if i + String.length marker > String.length created.body then
        "aut_missing"
      else if String.sub created.body i (String.length marker) = marker then
        let start = i + String.length marker in
        let stop = String.index_from created.body start '"' in
        String.sub created.body start (stop - start)
      else find (i + 1)
    in
    find 0
  in
  let existing = create ^ "/" ^ automation_id in
  ignore
    (expect "create at+prompt subagent legal" "POST" create
       ~body:
         (body
            ~trigger:{|{"type":"at","at":"in 10 minutes","tz":"UTC"}|}
            ~action:
              {|{"type":"prompt","prompt":"hi","to":{"subagent":"build","model":"prov/mod#fast"}}|}
            ())
       200 [ {|"type":"at"|} ]);
  ignore
    (expect "create cron+code legal" "POST" create
       ~body:
         (body ~trigger:{|{"type":"cron","cron":"0 9 * * 1-5"}|}
            ~action:{|{"type":"code","code":"return 1","args":{"k":1}}|} ())
       200 [ {|"type":"cron"|} ]);
  ignore
    (expect "create event+prompt session legal" "POST" create
       ~body:
         (body
            ~trigger:
              {|{"type":"event","server":"srv","event":"ping","args":{"k":1}}|}
            ~action:
              {|{"type":"prompt","prompt":"hi","to":{"session":"ses_1"}}|}
            ())
       200 [ {|"type":"event"|} ]);
  ignore
    (expect "create state null expires timeout legal" "POST" create
       ~body:(body ~extra:{|,"expires":"in 8 hours","timeout":"10 minutes","state":null|} ())
       200 [ {|"name":"nightly"|} ]);
  ignore
    (expect "update legal" "PATCH" existing
       ~body:{|{"name":"renamed","expires":false,"timeout":false}|} 200
       [ {|"name":"renamed"|} ]);
  ignore
    (expect "update unknown legal" "PATCH" unknown
       ~body:{|{"name":"renamed"}|} 404 [ "AutomationNotFoundError" ]);
  (* Name: String minLength 1, before trigger/action. *)
  ignore
    (expect "create name empty" "POST" create ~body:(body ~name:{|""|} ())
       400
       ([ "Expected a value with a length of at least 1" ]
        @ payload_error {|\"name\"|}));
  ignore
    (expect "update unknown name empty payload first" "PATCH" unknown
       ~body:{|{"name":""}|} 400
       ([ "Expected a value with a length of at least 1" ]
        @ payload_error {|\"name\"|}));
  ignore
    (expect "create name empty before trigger" "POST" create
       ~body:(body ~name:{|""|} ~trigger:{|{"type":"every"}|} ()) 400
       (payload_error {|\"name\"|}));
  (* Trigger tagged union variant fields. *)
  ignore
    (expect "trigger unknown type" "POST" create
       ~body:(body ~trigger:{|{"type":"weekly","every":"1 hour"}|} ()) 400
       ([ "Expected Automation.Trigger" ] @ payload_error {|\"trigger\"|}));
  ignore
    (expect "trigger missing type" "POST" create
       ~body:(body ~trigger:{|{"every":"1 hour"}|} ()) 400
       ([ "Expected Automation.Trigger" ] @ payload_error {|\"trigger\"|}));
  ignore
    (expect "trigger at missing at" "POST" create
       ~body:(body ~trigger:{|{"type":"at"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"trigger\"][\"at\"|}));
  ignore
    (expect "trigger at number" "POST" create
       ~body:(body ~trigger:{|{"type":"at","at":123}|} ()) 400
       ([ "Expected string" ] @ payload_error {|\"trigger\"][\"at\"|}));
  ignore
    (expect "trigger at tz number" "POST" create
       ~body:(body ~trigger:{|{"type":"at","at":"in 10 minutes","tz":123}|} ())
       400
       ([ "Expected string" ] @ payload_error {|\"trigger\"][\"tz\"|}));
  ignore
    (expect "trigger every tz null" "POST" create
       ~body:(body ~trigger:{|{"type":"every","every":"1 hour","tz":null}|} ())
       400
       ([ "Expected string" ] @ payload_error {|\"trigger\"][\"tz\"|}));
  ignore
    (expect "trigger every missing every" "POST" create
       ~body:(body ~trigger:{|{"type":"every"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"trigger\"][\"every\"|}));
  ignore
    (expect "trigger every number" "POST" create
       ~body:(body ~trigger:{|{"type":"every","every":123}|} ()) 400
       ([ "Expected Automation.Duration" ]
        @ payload_error {|\"trigger\"][\"every\"|}));
  ignore
    (expect "trigger cron missing cron" "POST" create
       ~body:(body ~trigger:{|{"type":"cron"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"trigger\"][\"cron\"|}));
  ignore
    (expect "trigger cron null" "POST" create
       ~body:(body ~trigger:{|{"type":"cron","cron":null}|} ()) 400
       ([ "Expected string" ] @ payload_error {|\"trigger\"][\"cron\"|}));
  ignore
    (expect "trigger event missing server" "POST" create
       ~body:(body ~trigger:{|{"type":"event","event":"ping"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"trigger\"][\"server\"|}));
  ignore
    (expect "trigger event server empty" "POST" create
       ~body:(body ~trigger:{|{"type":"event","server":"","event":"ping"}|} ())
       400
       ([ "Expected a value with a length of at least 1" ]
        @ payload_error {|\"trigger\"][\"server\"|}));
  ignore
    (expect "trigger event missing event" "POST" create
       ~body:(body ~trigger:{|{"type":"event","server":"srv"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"trigger\"][\"event\"|}));
  ignore
    (expect "trigger event event empty" "POST" create
       ~body:(body ~trigger:{|{"type":"event","server":"srv","event":""}|} ())
       400
       ([ "Expected a value with a length of at least 1" ]
        @ payload_error {|\"trigger\"][\"event\"|}));
  ignore
    (expect "trigger event args array" "POST" create
       ~body:
         (body
            ~trigger:{|{"type":"event","server":"srv","event":"ping","args":[]}|}
            ())
       400
       ([ "Expected object" ] @ payload_error {|\"trigger\"][\"args\"|}));
  ignore
    (expect "trigger bad before action bad" "POST" create
       ~body:(body ~trigger:{|{"type":"every"}|} ~action:{|{"type":"shell"}|} ())
       400 (payload_error {|\"trigger\"][\"every\"|}));
  (* Action tagged union variant fields. *)
  ignore
    (expect "action unknown type" "POST" create
       ~body:(body ~action:{|{"type":"webhook","url":"https://x"}|} ()) 400
       ([ "Expected Automation.Action" ] @ payload_error {|\"action\"|}));
  ignore
    (expect "action missing type" "POST" create
       ~body:(body ~action:{|{"command":"echo hi"}|} ()) 400
       ([ "Expected Automation.Action" ] @ payload_error {|\"action\"|}));
  ignore
    (expect "action prompt missing prompt" "POST" create
       ~body:(body ~action:{|{"type":"prompt"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"action\"][\"prompt\"|}));
  ignore
    (expect "action prompt empty" "POST" create
       ~body:(body ~action:{|{"type":"prompt","prompt":""}|} ()) 400
       ([ "Expected a value with a length of at least 1" ]
        @ payload_error {|\"action\"][\"prompt\"|}));
  ignore
    (expect "action prompt number" "POST" create
       ~body:(body ~action:{|{"type":"prompt","prompt":123}|} ()) 400
       ([ "Expected string" ] @ payload_error {|\"action\"][\"prompt\"|}));
  ignore
    (expect "action prompt to null" "POST" create
       ~body:(body ~action:{|{"type":"prompt","prompt":"hi","to":null}|} ())
       400
       ([ "Expected Automation.Target" ]
        @ payload_error {|\"action\"][\"to\"|}));
  ignore
    (expect "action prompt to empty" "POST" create
       ~body:(body ~action:{|{"type":"prompt","prompt":"hi","to":{}}|} ()) 400
       ([ "Expected Automation.Target" ]
        @ payload_error {|\"action\"][\"to\"|}));
  ignore
    (expect "action prompt to session bad" "POST" create
       ~body:
         (body
            ~action:{|{"type":"prompt","prompt":"hi","to":{"session":"nope"}}|}
            ())
       400
       ([ "Expected Session.ID" ]
        @ payload_error {|\"action\"][\"to\"][\"session\"|}));
  ignore
    (expect "action prompt to both variants" "POST" create
       ~body:
         (body
            ~action:
              {|{"type":"prompt","prompt":"hi","to":{"session":"ses_1","subagent":"build"}}|}
            ())
       400
       ([ "Expected Automation.Target" ]
        @ payload_error {|\"action\"][\"to\"|}));
  ignore
    (expect "action prompt to subagent number" "POST" create
       ~body:
         (body
            ~action:{|{"type":"prompt","prompt":"hi","to":{"subagent":123}}|}
            ())
       400
       ([ "Expected Agent.ID" ]
        @ payload_error {|\"action\"][\"to\"][\"subagent\"|}));
  ignore
    (expect "action prompt to model pattern" "POST" create
       ~body:
         (body
            ~action:
              {|{"type":"prompt","prompt":"hi","to":{"subagent":"build","model":"noslash"}}|}
            ())
       400
       ([ "matching the RegExp" ]
        @ payload_error {|\"action\"][\"to\"][\"model\"|}));
  ignore
    (expect "action prompt to model number" "POST" create
       ~body:
         (body
            ~action:
              {|{"type":"prompt","prompt":"hi","to":{"subagent":"build","model":123}}|}
            ())
       400
       ([ "Expected string" ]
        @ payload_error {|\"action\"][\"to\"][\"model\"|}));
  ignore
    (expect "action code missing code" "POST" create
       ~body:(body ~action:{|{"type":"code"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"action\"][\"code\"|}));
  ignore
    (expect "action code empty" "POST" create
       ~body:(body ~action:{|{"type":"code","code":""}|} ()) 400
       ([ "Expected a value with a length of at least 1" ]
        @ payload_error {|\"action\"][\"code\"|}));
  ignore
    (expect "action shell missing command" "POST" create
       ~body:(body ~action:{|{"type":"shell"}|} ()) 400
       ([ "Missing key" ] @ payload_error {|\"action\"][\"command\"|}));
  ignore
    (expect "action shell command empty" "POST" create
       ~body:(body ~action:{|{"type":"shell","command":""}|} ()) 400
       ([ "Expected a value with a length of at least 1" ]
        @ payload_error {|\"action\"][\"command\"|}));
  ignore
    (expect "action shell command number" "POST" create
       ~body:(body ~action:{|{"type":"shell","command":123}|} ()) 400
       ([ "Expected string" ] @ payload_error {|\"action\"][\"command\"|}));
  ignore
    (expect "action bad before expires bad" "POST" create
       ~body:(body ~action:{|{"type":"shell"}|} ~extra:{|,"expires":123|} ())
       400 (payload_error {|\"action\"][\"command\"|}));
  ignore
    (expect "update unknown bad action payload first" "PATCH" unknown
       ~body:{|{"action":{"type":"shell"}}|} 400
       ([ "Missing key" ] @ payload_error {|\"action\"][\"command\"|}));
  ignore
    (expect "update trigger unknown type" "PATCH" existing
       ~body:{|{"trigger":{"type":"weekly"}}|} 400
       ([ "Expected Automation.Trigger" ] @ payload_error {|\"trigger\"|}));
  (* Auth still runs first. *)
  let r =
    call ~password:"fake-password" "POST" create
      ~body:(body ~name:{|""|} ()) ()
  in
  check
    (Printf.sprintf "auth first bad name (got %d)" r.status)
    (r.status = 401);
  if !failures = [] then
    Printf.printf "test_serve_automation_payload ok (%d checks)\n" !total
  else begin
    Printf.printf "test_serve_automation_payload FAIL %d/%d\n"
      (List.length !failures) !total;
    List.iter (fun name -> Printf.printf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end
