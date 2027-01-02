(* cxu-web stage 2 adapter: boot HTTP shapes, WS envelope
   RPC mapping onto ococ dispatch, event -> notification
   translation, credential gate, panel stubs. Mock dispatch
   stands in for ococ handlers; live serve is verified
   separately. *)
open Ocaml_opencode_lib

let assert_true name cond =
  if not cond then failwith ("assert failed: " ^ name)

let contains haystack needle =
  let lh = String.length haystack and ln = String.length needle in
  let rec go i =
    i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1))
  in
  ln = 0 || go 0

let calls = ref []

let dispatch ~method_ ~path ~query:_ ~body =
  calls := (method_, path, body) :: !calls;
  let json text =
    match Json.parse text with Ok json -> json | Error _ -> Json.Null
  in
  match (method_, path) with
  | "GET", "/api/info" -> Some (200, json {|{"version":"2.6.6"}|})
  | "GET", "/api/model" ->
      Some
        ( 200,
          json
            {|{"location":{"directory":"/tmp"},"data":[{"id":"iceman","providerID":"opencode","name":"Iceman","settings":{"apiKey":"CATALOG-SECRET","baseURL":"https://example.invalid"}},{"id":"m1","providerID":"cxu-6-relay1-g1","name":"m1"}]}|} )
  | "GET", "/api/provider" ->
      Some
        ( 200,
          json
            {|{"data":[{"id":"opencode","name":"OpenCode"}]}|} )
  | "POST", "/api/session" ->
      Some
        ( 200,
          json
            {|{"data":{"id":"ses_1","title":null,"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":"/tmp"}}}|} )
  | "GET", "/api/session" ->
      Some
        ( 200,
          json
            {|{"data":[{"id":"ses_1","title":"hi","model":{"id":"m1","providerID":"cxu-6-relay1-g1","variant":"high"},"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":"/tmp"}}],"cursor":{"next":null}}|} )
  | "GET", "/api/session/ses_1" ->
      Some
        ( 200,
          json
            {|{"data":{"id":"ses_1","title":"hi","model":{"id":"m1","providerID":"cxu-6-relay1-g1","variant":"high"},"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":"/tmp"}}}|} )
  | "GET", "/api/session/ses_1/message" ->
      Some
        ( 200,
          json
            {|{"data":[{"id":"msg_1","type":"user","text":"hello","files":[{"data":"iVBORw0KGgo=","mime":"image/png","name":"cat.png"},{"data":"AAAA","mime":"video/mp4","name":"clip.mp4"},{"mime":"application/pdf","name":"spec.pdf","uri":"file:///tmp/spec.pdf"}],"time":{"created":1700000000000}},{"id":"msg_2","type":"assistant","parentID":"msg_1","model":{"providerID":"relay1/g1","id":"m1"},"tokens":{"input":100,"output":50,"reasoning":10,"cache":{"read":1000,"write":20}},"cost":0,"content":[{"type":"tool","id":"t0","name":"todowrite","state":{"status":"completed","input":{"todos":[{"content":"step one","status":"completed"},{"content":"step two","status":"in_progress"}]},"content":[{"type":"text","text":"ok"}]}},{"type":"tool","id":"t9","name":"subagent","state":{"status":"completed","input":{"agent":"general","description":"explore","prompt":"look around"},"metadata":{"sessionID":"ses_child"},"content":[{"type":"text","text":"child report"}]}},{"type":"text","text":"world"},{"type":"tool","id":"t1","name":"bash","state":{"status":"completed","input":{"command":"ls"},"content":[{"type":"text","text":"out"}]}}],"time":{"created":1700000001000,"completed":1700000002000}},{"id":"msg_3","type":"user","text":"again","time":{"created":1700000003000}},{"id":"msg_4","type":"assistant","parentID":"msg_3","model":{"providerID":"other","id":"free1"},"tokens":{"input":200,"output":20,"reasoning":0,"cache":{"read":0,"write":0}},"cost":0,"content":[{"type":"text","text":"second"}],"time":{"created":1700000004000,"completed":1700000005000}}],"cursor":{"next":null}}|} )
  | "POST", "/api/session/ses_1/prompt" ->
      Some (200, json {|{"data":{"id":"x","type":"user"}}|})
  | "POST", "/api/session/ses_1/model" -> Some (204, Json.Null)
  | "POST", "/api/session/ses_1/interrupt" -> Some (204, Json.Null)
  | "PATCH", "/api/session/ses_1" -> Some (204, Json.Null)
  | "DELETE", "/api/session/ses_1" -> Some (204, Json.Null)
  | "POST", "/api/session/ses_1/compact" -> Some (204, Json.Null)
  | "POST", "/api/session/ses_1/move" -> Some (204, Json.Null)
  | "POST", "/api/session/ses_1/agent" -> Some (204, Json.Null)
  | "GET", "/api/agent" ->
      Some
        ( 200,
          json
            {|{"data":[{"id":"build"},{"id":"plan"}]}|} )
  | "POST", "/api/session/ses_1/fork" ->
      Some (200, json {|{"data":{"id":"ses_fork"}}|})
  | "POST", "/api/session/ses_1/revert/stage" ->
      Some (200, json {|{"data":{}}|})
  | "DELETE", "/api/session/ses_1/revert" -> Some (204, Json.Null)
  | "GET", "/api/session/ses_1/diff" ->
      Some
        ( 200,
          json
            {|{"data":[{"file":"a.ml","patch":"@@","additions":3,"deletions":1,"status":"modified"}]}|} )
  | "GET", "/api/experimental/session/ses_1/export" ->
      Some
        ( 200,
          json
            {|{"data":{"info":{"id":"ses_1"},"messages":[{"id":"msg_1"}]}}|} )
  | "POST", "/api/session/ses_1/command" ->
      if contains body {|"name":"nosuchcmd"|} then
        Some
          ( 404,
            json
              {|{"name":"CommandNotFoundError","message":"Command not found: nosuchcmd"}|} )
      else Some (204, Json.Null)
  | "GET", "/api/config" -> Some (200, json {|{"data":[]}|})
  | "GET", "/api/permission/request" ->
      Some
        ( 200,
          json
            {|{"data":[{"id":"per_9","sessionID":"ses_1","action":"shell","resources":["ls"]}]}|} )
  | "POST", path
    when contains path "/permission/" && contains path "/reply" ->
      Some (200, json {|{"data":true}|})
  | _ -> None

let rpc_ok name state method_ params =
  match Web_api.rpc dispatch state ~method_ ~params with
  | Ok result -> result
  | Error message -> failwith (name ^ " rpc error: " ^ message)

let parse text =
  match Json.parse text with
  | Ok json -> json
  | Error _ -> failwith ("bad json in test: " ^ text)

let () =
  let dir = Filename.temp_file "cxu-web-api-test" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "OPENCODE_CONFIG_DIR" dir;
  (* enable + token *)
  let oc = open_out_bin (Filename.concat dir "cxu-web.json") in
  output_string oc {|{"enabled":true,"token":"test-token-1234567890"}|};
  close_out oc;
  (* relay store with a secret that must never project *)
  let oc = open_out_bin (Filename.concat dir "cxu.json") in
  output_string oc
    {|{"providers":[{"id":"relay1","name":"Relay","baseUrl":"https://example.invalid","apiKey":"SECRET-KEY","groups":[{"id":"g1","name":"G1","models":["m1"],"keys":["SECRET-KEY"]}]}]}|};
  close_out oc;

  (* credential gate *)
  assert_true "header credential"
    (Web_api.credential_ok
       ~headers:[ ("x-codex-ui-token", "test-token-1234567890") ]
       ~query:[]);
  assert_true "cookie credential"
    (Web_api.credential_ok
       ~headers:
         [ ("cookie", "other=1; cxu_web_token=test-token-1234567890") ]
       ~query:[]);
  assert_true "no credential rejected"
    (not (Web_api.credential_ok ~headers:[] ~query:[]));
  assert_true "wrong credential rejected"
    (not
       (Web_api.credential_ok
          ~headers:[ ("x-codex-ui-token", "nope-nope-nope-nope") ]
          ~query:[]));

  (* asset candidates: beside the web-backend executable
     first (same cxu package), then installed cxu plugin,
     fallback cxu-web shim asset *)
  Unix.putenv "CXU_WEB_ASSET" "";
  let candidates = Web_backend.asset_candidates () in
  assert_true "asset candidate order"
    (match candidates with
     | first :: second :: third :: _ ->
         contains first "web/assets/index.html"
         && contains second "plugins/cxu/web/assets/index.html"
         && contains third "plugins/cxu-web/assets/index.html"
     | _ -> false);

  (* boot HTTP *)
  let http method_ path ?(query = []) ?(body = "") () =
    match
      Web_api.handle_http dispatch ~headers:[] ~method_ ~path
        ~query ~body
    with
    | Some (status, json) -> (status, Json.to_string json)
    | None -> failwith ("no http handler " ^ method_ ^ " " ^ path)
  in
  let status, body = http "GET" "/api/session" () in
  assert_true "session 200" (status = 200);
  assert_true "session authenticated+token+ws path"
    (contains body {|"authenticated":true|}
    && contains body "test-token-1234567890"
    && contains body {|"path":"/cxu-web/ws"|});
  let _, body = http "POST" "/api/engine/start" () in
  assert_true "engine ready" (contains body {|"phase":"ready"|});
  let _, body = http "GET" "/api/providers" () in
  assert_true "providers projected, secret stripped"
    (contains body "relay1" && contains body {|"keys":[]|}
    && not (contains body "SECRET-KEY"));
  (* composer sync: catalog (free) provider merged beside
     relay channels, catalog settings never project, relay
     sync entry not duplicated *)
  assert_true "catalog provider merged for composer"
    (contains body {|"id":"opencode"|}
    && contains body "iceman" && contains body "OpenCode"
    && not (contains body "CATALOG-SECRET")
    && not (contains body "cxu-6-relay1-g1"));
  let _, body = http "PATCH" "/api/preferences" ~body:{|{"themeMode":"dark"}|} () in
  assert_true "preferences patch echo" (contains body "dark");
  let _, body = http "GET" "/api/preferences" () in
  assert_true "preferences persisted" (contains body "dark");
  let _, body = http "GET" "/api/workspace/roots" () in
  assert_true "roots cwd" (contains body {|"roots"|});
  let _, body =
    http "PUT" "/api/thread-runtime"
      ~body:{|{"threadId":"ses_1","model":"m1"}|} ()
  in
  assert_true "thread-runtime echo+stamps"
    (contains body "ses_1" && contains body "createdAt");
  let _, body =
    http "GET" "/api/thread-runtime" ~query:[ ("threadId", "ses_1") ] ()
  in
  assert_true "thread-runtime get" (contains body "m1");
  (* session model truth overlays persisted selection:
     TUI switch shows in web composer on reopen *)
  assert_true "thread-runtime session truth overlay"
    (contains body {|"providerId":"relay1"|}
    && contains body {|"groupId":"g1"|}
    && contains body {|"reasoningEffort":"high"|});
  let _, body = http "GET" "/api/codex/settings/opencode-cli" () in
  assert_true "opencode settings enabled"
    (contains body {|"enabled":true|});
  let _, body = http "GET" "/api/codex/settings/claude-cli" () in
  assert_true "external cli settings disabled"
    (contains body {|"enabled":false|});
  let status, body = http "GET" "/api/projects" () in
  assert_true "panel stub empty not 500"
    (status = 200 && contains body {|"data":[]|});
  let _, body = http "GET" "/api/version" () in
  assert_true "version" (contains body "2.6.6");
  assert_true "native path not cxu"
    (not
       (Web_api.is_cxu_http_path ~method_:"POST"
          ~path:"/api/session"));
  assert_true "session GET is cxu when credentialed"
    (Web_api.is_cxu_http_path ~method_:"GET" ~path:"/api/session");

  (* RPC *)
  let state = Web_api.make_conn_state () in
  let result = rpc_ok "account" state "account/read" (parse "{}") in
  assert_true "account null" (result = Json.Null);
  let result = rpc_ok "config" state "config/read" (parse "{}") in
  assert_true "config shape"
    (contains (Json.to_string result) {|"config"|});
  let result = rpc_ok "model" state "model/list" (parse "{}") in
  assert_true "model projected"
    (contains (Json.to_string result) "opencode/iceman");
  let result =
    rpc_ok "thread/start" state "thread/start"
      (parse
         {|{"cwd":"/tmp","cliBackend":"mini","providerId":"relay1","groupId":"g1","model":"m1","dynamicTools":[{"name":"x"}],"developerInstructions":"SECRET PROMPT"}|})
  in
  assert_true "thread id"
    (contains (Json.to_string result) "ses_1");
  let create_body =
    List.find_map
      (fun (m, p, b) ->
        if m = "POST" && p = "/api/session" then Some b else None)
      !calls
  in
  assert_true "developerInstructions swallowed"
    (match create_body with
     | Some body ->
         (not (contains body "SECRET PROMPT"))
         && contains body "cxu-6-relay1-g1"
     | None -> false);
  let result =
    rpc_ok "turn/start" state "turn/start"
      (parse
         {|{"threadId":"ses_1","input":[{"type":"text","text":"hello"}],"developerInstructions":"SECRET PROMPT"}|})
  in
  assert_true "turn id minted"
    (contains (Json.to_string result) "msg_cxu");
  let prompt_body =
    List.find_map
      (fun (m, p, b) ->
        if m = "POST" && p = "/api/session/ses_1/prompt" then Some b
        else None)
      !calls
  in
  assert_true "prompt text only"
    (match prompt_body with
     | Some body ->
         contains body "hello"
         && not (contains body "SECRET PROMPT")
     | None -> false);
  let result =
    rpc_ok "thread/read" state "thread/read"
      (parse {|{"threadId":"ses_1","includeTurns":true}|})
  in
  let text = Json.to_string result in
  assert_true "history turns projected"
    (contains text "userMessage" && contains text "agentMessage"
    && contains text "commandExecution" && contains text "world");
  (* waterfall order A-B-A-B (user 2026-12-31): user row
     before its assistant items, second user after them;
     completedAt present so the snapshot settles the live
     turn instead of leaving the composer row waiting *)
  let index_of needle =
    let lh = String.length text and ln = String.length needle in
    let rec go i =
      if i + ln > lh then -1
      else if String.sub text i ln = needle then i
      else go (i + 1)
    in
    go 0
  in
  assert_true "history A-B-A-B order"
    (index_of "hello" < index_of "world"
    && index_of "world" < index_of "again"
    && index_of "again" < index_of "second");
  assert_true "history turn completedAt + threadId"
    (contains text {|"completedAt":1700000002|}
    && contains text {|"threadId":"ses_1"|});
  (* chat-history search media (user 2027-01-01): user
     attachments project as images/files, not dropped *)
  assert_true "user attachments projected for search"
    (contains text {|"images":[{"url":"data:image/png;base64,iVBORw0KGgo=","name":"cat.png"}]|}
    && contains text {|"name":"clip.mp4","mediaType":"video/mp4"|}
    && contains text {|"name":"spec.pdf","mediaType":"application/pdf","url":"file:///tmp/spec.pdf"|});
  assert_true "todowrite projects as plan card"
    (contains text {|"type":"plan"|}
    && contains text {|"step":"step one"|}
    && contains text {|"status":"inProgress"|}
    && contains text "- [x] step one");
  assert_true "subagent projects as collab card"
    (contains text {|"type":"collabAgentToolCall"|}
    && contains text {|"receiverThreadIds":["ses_child"]|}
    && not (contains text {|"agentThreadId":"ses_child"|})
    && contains text {|"prompt":"look around"|});
  let result =
    rpc_ok "thread/list" state "thread/list" (parse {|{"limit":10}|})
  in
  assert_true "thread list"
    (contains (Json.to_string result) "ses_1");
  let text = Json.to_string result in
  assert_true "thread list cliBackend+relay decode"
    (contains text {|"cliBackend":"mini"|}
    && contains text {|"providerId":"relay1"|}
    && contains text {|"groupId":"g1"|});
  (* history scoped to the OpenCode tab labels ococ sessions
     opencode, not mini (user 2026-12-31: Conversations read
     "No sessions for this CLI" right after chatting) *)
  let result =
    rpc_ok "thread/list opencode" state "thread/list"
      (parse {|{"limit":10,"cliBackend":"opencode"}|})
  in
  let text = Json.to_string result in
  assert_true "thread list opencode label"
    (contains text "ses_1"
    && contains text {|"cliBackend":"opencode"|}
    && not (contains text {|"cliBackend":"mini"|}));
  (* external CLI tabs scan the CLI's own session store
     read-only (user 2027-01-01): seed fake claude + codex
     stores under an isolated HOME *)
  let ext_home = Filename.concat dir "ext-home" in
  Unix.mkdir ext_home 0o755;
  Unix.putenv "HOME" ext_home;
  Unix.putenv "CLAUDE_CONFIG_DIR" "";
  Unix.putenv "CODEX_HOME" "";
  let mkdir_p path =
    let rec go dir =
      if dir <> "" && dir <> "/" && not (Sys.file_exists dir)
      then (
        go (Filename.dirname dir);
        Unix.mkdir dir 0o755)
    in
    go path
  in
  let write_file path text =
    mkdir_p (Filename.dirname path);
    let oc = open_out_bin path in
    output_string oc text;
    close_out oc
  in
  write_file
    (Filename.concat ext_home
       ".claude/projects/-tmp-proj/claude-sess-1.jsonl")
    ({|{"type":"user","sessionId":"claude-sess-1","cwd":"/tmp/proj","timestamp":"2026-12-31T10:00:00.000Z","message":{"role":"user","content":"fix the parser please"}}
|}
    ^ {|{"type":"assistant","sessionId":"claude-sess-1","cwd":"/tmp/proj","timestamp":"2026-12-31T10:00:05.000Z","message":{"role":"assistant","model":"claude-test-1","content":[{"type":"text","text":"parser fixed"}]}}
|});
  write_file
    (Filename.concat ext_home
       ".codex/sessions/2026/12/31/rollout-2026-12-31-codex-sess-1.jsonl")
    ({|{"timestamp":"2026-12-31T11:00:00.000Z","type":"session_meta","payload":{"id":"codex-sess-1","cwd":"/tmp/codexproj","timestamp":"2026-12-31T11:00:00.000Z"}}
|}
    ^ {|{"timestamp":"2026-12-31T11:00:01.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>noise</environment_context>"}]}}
|}
    ^ {|{"timestamp":"2026-12-31T11:00:02.000Z","type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"ship the widget"}]}}
|}
    ^ {|{"timestamp":"2026-12-31T11:00:09.000Z","type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"widget shipped"}]}}
|});
  let result =
    rpc_ok "thread/list claude" state "thread/list"
      (parse {|{"limit":10,"cliBackend":"claude"}|})
  in
  let text = Json.to_string result in
  assert_true "thread list claude store"
    (contains text {|"id":"ext:claude:claude-sess-1"|}
    && contains text "fix the parser please"
    && contains text {|"cwd":"/tmp/proj"|}
    && contains text {|"cliBackend":"claude"|}
    && contains text {|"model":"claude-test-1"|});
  let result =
    rpc_ok "thread/list claude search" state "thread/list"
      (parse
         {|{"limit":10,"cliBackend":"claude","searchTerm":"nomatch-xyz"}|})
  in
  assert_true "thread list claude search filters"
    (contains (Json.to_string result) {|"data":[]|});
  let result =
    rpc_ok "thread/list codex" state "thread/list"
      (parse {|{"limit":10,"cliBackend":"codex"}|})
  in
  let text = Json.to_string result in
  assert_true "thread list codex store"
    (contains text {|"id":"ext:codex:codex-sess-1"|}
    && contains text "ship the widget"
    && contains text {|"cwd":"/tmp/codexproj"|});
  (* unsupported store format stays honestly empty *)
  let result =
    rpc_ok "thread/list grok" state "thread/list"
      (parse {|{"limit":10,"cliBackend":"grok"}|})
  in
  assert_true "thread list unsupported empty"
    (contains (Json.to_string result) {|"data":[]|});
  (* opening an external thread reads its turns A-B *)
  let result =
    rpc_ok "thread/read external" state "thread/read"
      (parse {|{"threadId":"ext:claude:claude-sess-1"}|})
  in
  let text = Json.to_string result in
  assert_true "thread read external turns"
    (contains text "fix the parser please"
    && contains text "parser fixed"
    && contains text {|"type":"userMessage"|}
    && contains text {|"type":"agentMessage"|});
  (* web turns on external history are read-only, explicit *)
  (match
     Web_api.rpc dispatch state ~method_:"turn/start"
       ~params:
         (parse
            {|{"threadId":"ext:claude:claude-sess-1","input":[{"type":"text","text":"continue"}]}|})
   with
   | Error message ->
       assert_true "external turn read-only"
         (contains message "read-only")
   | Ok _ -> failwith "external turn must error");
  Unix.putenv "HOME" dir;
  (* read carries no cliBackend so opening a thread does not
     relabel it away from its history tab *)
  let result =
    rpc_ok "thread/read label" state "thread/read"
      (parse {|{"threadId":"ses_1","includeTurns":false}|})
  in
  assert_true "thread read omits cliBackend"
    (not (contains (Json.to_string result) "cliBackend"));
  (* CLI installations: opencode is this binary (always
     present); a PATH binary and a relay-enabled CLI count,
     the rest report empty so the tab row can hide them *)
  let bindir = Filename.concat dir "bin" in
  Unix.mkdir bindir 0o755;
  let oc = open_out_bin (Filename.concat bindir "claude") in
  output_string oc "#!/bin/sh\n";
  close_out oc;
  Unix.chmod (Filename.concat bindir "claude") 0o755;
  Unix.putenv "PATH" bindir;
  Unix.putenv "HOME" dir;
  let oc =
    open_out_bin (Filename.concat dir "cxu-relay-clients.json")
  in
  output_string oc {|{"agy":{"enabled":true}}|};
  close_out oc;
  let text =
    Json.to_string (Web_api.cli_installations_json ())
  in
  assert_true "installations opencode embedded"
    (contains text {|"opencode":{"installations":[{"path":|}
    && contains text {|"embedded":true|});
  assert_true "installations claude on path"
    (contains text
       (Printf.sprintf {|"claude":{"installations":[{"path":"%s"|}
          (Filename.concat bindir "claude")));
  assert_true "installations agy relay enabled"
    (contains text {|"agy":{"installations":[{"path":|}
    && contains text {|"source":"relay"|});
  assert_true "installations codex absent"
    (contains text {|"codex":{"installations":[]|});
  (* catalog provider selection routes directly, not via a
     relay entry id *)
  calls := [];
  let _ =
    rpc_ok "turn/start catalog" state "turn/start"
      (parse
         {|{"threadId":"ses_1","input":[{"type":"text","text":"hi"}],"providerId":"opencode","groupId":"opencode","model":"iceman","effort":"high"}|})
  in
  let model_body =
    List.find_map
      (fun (m, p, b) ->
        if m = "POST" && p = "/api/session/ses_1/model" then Some b
        else None)
      !calls
  in
  assert_true "catalog model switch direct provider"
    (match model_body with
     | Some body ->
         contains body {|"providerID":"opencode"|}
         && contains body {|"variant":"high"|}
         && not (contains body "cxu-")
     | None -> false);
  (match
     Web_api.rpc dispatch state ~method_:"nope/method"
       ~params:(parse "{}")
   with
   | Error message ->
       assert_true "unknown rpc explicit error"
         (contains message "unsupported cxu rpc method")
   | Ok _ -> failwith "unknown rpc must error");

  (* WS envelope *)
  let sent = ref [] in
  let send envelope = sent := Json.to_string envelope :: !sent in
  Web_api.handle_ws_message dispatch state ~send
    {|{"type":"rpc","id":"ui-1","method":"account/read","params":{}}|};
  assert_true "rpc.result envelope"
    (List.exists (fun t -> contains t "rpc.result") !sent);
  Web_api.handle_ws_message dispatch state ~send
    {|{"type":"provider.activate","id":"ui-2","providerId":"relay1","groupId":"g1","model":"m1"}|};
  assert_true "provider.activated"
    (List.exists (fun t -> contains t "provider.activated") !sent);
  Web_api.handle_ws_message dispatch state ~send
    {|{"type":"heartbeat.ping","id":7,"sentAt":1}|};
  assert_true "heartbeat pong"
    (List.exists (fun t -> contains t "heartbeat.pong") !sent);

  (* event translation *)
  let event text = parse text in
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.execution.started","data":{"sessionID":"ses_1"}}|})
  in
  assert_true "turn/started"
    (List.exists
       (fun n -> contains (Json.to_string n) "turn/started")
       notes);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.text.delta","data":{"sessionID":"ses_1","assistantMessageID":"msg_2","ordinal":0,"delta":"wor"}}|})
  in
  assert_true "agentMessage delta"
    (List.exists
       (fun n ->
         contains (Json.to_string n) "item/agentMessage/delta")
       notes);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.text.ended","data":{"sessionID":"ses_1","assistantMessageID":"msg_2","ordinal":0,"text":"world"}}|})
  in
  assert_true "item completed full text"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t "item/completed" && contains t "world")
       notes);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.execution.succeeded","data":{"sessionID":"ses_1"}}|})
  in
  assert_true "turn completed with completedAt"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t "turn/completed" && contains t "completedAt")
       notes);
  (* live userMessage echo (user 2026-12-31 AAAA---BBBB):
     turn/start emits item/completed userMessage before the
     rpc.result, same id as the turn, so the pending
     composer row reconciles in place instead of stacking
     waiting rows after the assistant *)
  sent := [];
  Web_api.handle_ws_message dispatch state ~send
    {|{"type":"rpc","id":"ui-9","method":"turn/start","params":{"threadId":"ses_1","input":[{"type":"text","text":"echo me"}]}}|};
  let sent_in_order = List.rev !sent in
  assert_true "userMessage echo before rpc.result"
    (match sent_in_order with
     | first :: second :: _ ->
         contains first "item/completed"
         && contains first "userMessage"
         && contains first "echo me"
         && contains second "rpc.result"
         && contains second "userMessage"
     | _ -> false);
  (* live todowrite: name only on input.started, plan card
     + turn/plan/updated on called/completed *)
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.tool.input.started","data":{"sessionID":"ses_1","assistantMessageID":"msg_5","id":"tt1","name":"todowrite"}}|})
  in
  assert_true "todowrite input.started no empty plan card"
    (notes = []);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.tool.called","data":{"sessionID":"ses_1","assistantMessageID":"msg_5","id":"tt1","input":{"todos":[{"content":"live step","status":"in_progress"}]},"executed":true}}|})
  in
  assert_true "todowrite called plan + plan/updated"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t {|"type":"plan"|} && contains t "live step")
       notes
    && List.exists
         (fun n -> contains (Json.to_string n) "turn/plan/updated")
         notes);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.tool.success","data":{"sessionID":"ses_1","assistantMessageID":"msg_5","id":"tt1","content":[{"type":"text","text":"ok"}],"executed":true}}|})
  in
  assert_true "todowrite success keeps plan type + input"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t {|"type":"plan"|} && contains t "live step")
       notes);
  (* live subagent: collab card, child id from progress
     metadata while running, report on completion *)
  ignore
    (Web_api.translate_event state
       (event
          {|{"type":"session.tool.input.started","data":{"sessionID":"ses_1","assistantMessageID":"msg_5","id":"ts1","name":"subagent"}}|}));
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.tool.called","data":{"sessionID":"ses_1","assistantMessageID":"msg_5","id":"ts1","input":{"agent":"general","description":"explore","prompt":"look"},"executed":true}}|})
  in
  assert_true "subagent called collab card with brief"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t "collabAgentToolCall"
         && contains t {|"prompt":"look"|})
       notes);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.tool.progress","data":{"sessionID":"ses_1","assistantMessageID":"msg_5","id":"ts1","metadata":{"sessionID":"ses_kid"}}}|})
  in
  assert_true "subagent progress child thread openable"
    (List.exists
       (fun n ->
         contains (Json.to_string n)
           {|"receiverThreadIds":["ses_kid"]|})
       notes);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.tool.success","data":{"sessionID":"ses_1","assistantMessageID":"msg_5","id":"ts1","content":[{"type":"text","text":"kid report"}],"metadata":{"sessionID":"ses_kid"},"executed":true}}|})
  in
  assert_true "subagent completed collab + report"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t "collabAgentToolCall"
         && contains t "kid report"
         && contains t {|"agentStatus":"completed"|})
       notes);
  let notes =
    Web_api.translate_event state
      (event
         {|{"type":"session.created","data":{"sessionID":"ses_kid","parentID":"ses_1","agent":"general","title":"explore"}}|})
  in
  assert_true "child thread/started carries parent"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t "thread/started"
         && contains t {|"parentThreadId":"ses_1"|})
       notes);
  (* workspace file routes (user 2026-12-31 Create Full
     Auto Chat 404): write/read round-trip, ensure-agents,
     list-directory, error shapes *)
  let ws_dir = Filename.concat dir "wsproj" in
  Unix.mkdir ws_dir 0o755;
  let ws_extra = Filename.concat dir "wsextra" in
  Unix.mkdir ws_extra 0o755;
  assert_true "workspace write route is cxu"
    (Web_api.is_cxu_http_path ~method_:"POST"
       ~path:"/api/workspace/code-workspace/write");
  let status, _body =
    http "POST" "/api/workspace/code-workspace/write"
      ~body:
        (Printf.sprintf
           {|{"path":%S,"cwd":%S,"additionalRoots":[%S]}|}
           (Filename.concat ws_dir "cxu.code-workspace") ws_dir ws_extra)
      ()
  in
  assert_true "code-workspace write 200" (status = 200);
  assert_true "code-workspace file on disk"
    (Sys.file_exists (Filename.concat ws_dir "cxu.code-workspace"));
  let status, body =
    http "POST" "/api/workspace/code-workspace/read"
      ~body:
        (Printf.sprintf {|{"path":%S}|}
           (Filename.concat ws_dir "cxu.code-workspace"))
      ()
  in
  assert_true "code-workspace read round-trip"
    (status = 200 && contains body ws_dir && contains body ws_extra);
  let status, body =
    http "POST" "/api/workspace/code-workspace/write"
      ~body:
        (Printf.sprintf {|{"path":%S,"cwd":"/nonexistent-ococ-ws","additionalRoots":[]}|}
           (Filename.concat ws_dir "cxu.code-workspace"))
      ()
  in
  assert_true "code-workspace write bad cwd 400"
    (status = 400 && contains body "existing directory");
  let status, body =
    http "POST" "/api/workspace/ensure-agents"
      ~body:(Printf.sprintf {|{"path":%S}|} ws_dir) ()
  in
  assert_true "ensure-agents creates"
    (status = 200 && contains body {|"created":true|}
    && Sys.file_exists (Filename.concat ws_dir "AGENTS.md"));
  let status, body =
    http "POST" "/api/workspace/ensure-agents"
      ~body:(Printf.sprintf {|{"path":%S}|} ws_dir) ()
  in
  assert_true "ensure-agents idempotent"
    (status = 200 && contains body {|"created":false|}
    && contains body {|"updated":false|});
  let status, body =
    http "POST" "/api/workspace/list-directory"
      ~body:(Printf.sprintf {|{"path":%S}|} dir) ()
  in
  assert_true "list-directory entries"
    (status = 200 && contains body "wsproj"
    && contains body {|"isDirectory":true|});

  (* relay channels: same cxu.json as TUI (user
     2026-12-31 All 0 bug) *)
  let status, body = http "GET" "/api/codex/relay-settings" () in
  assert_true "relay list reads store"
    (status = 200 && contains body "relay1"
    && contains body {|"groupCount":1|}
    && contains body {|"apiKeyConfigured":true|}
    && not (contains body "SECRET-KEY"));
  let status, body =
    http "GET" "/api/provider/details"
      ~query:[ ("providerId", "relay1") ] ()
  in
  (* details = original admin full ProviderConfig: edit
     prefill and share export encrypt this object, so the
     keys must be present (user 2027-01-01); the list
     above stays masked *)
  assert_true "relay details full for share export"
    (status = 200 && contains body "m1"
    && contains body "apiKeyPreview"
    && contains body "SECRET-KEY");
  let status, _ =
    http "GET" "/api/provider/details"
      ~query:[ ("providerId", "nope") ] ()
  in
  assert_true "relay details 404" (status = 404);
  (* fake cxu sync binary so web saves sync like TUI *)
  let plugin_dir = Filename.concat dir "plugins/cxu" in
  Unix.mkdir (Filename.concat dir "plugins") 0o755;
  Unix.mkdir plugin_dir 0o755;
  let oc = open_out_bin (Filename.concat plugin_dir "cxu") in
  output_string oc "#!/bin/sh\necho 'cxu synced: test'\n";
  close_out oc;
  Unix.chmod (Filename.concat plugin_dir "cxu") 0o755;
  let status, body =
    http "POST" "/api/codex/relay-settings"
      ~body:
        {|{"providerName":"WebRelay","baseUrl":"https://example.invalid/v1","groups":[{"groupName":"default","apiKey":"sk-web-1234567890","models":["wm1"],"responseProtocol":"openai"}]}|}
      ()
  in
  assert_true "relay create 201"
    (status = 201 && contains body "WebRelay"
    && not (contains body "sk-web-1234567890"));
  let _, body = http "GET" "/api/codex/relay-settings" () in
  assert_true "relay list sees web-created"
    (contains body "WebRelay" && contains body "relay1");
  let store_text =
    let ic = open_in_bin (Filename.concat dir "cxu.json") in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    text
  in
  assert_true "web relay persisted with key for TUI"
    (contains store_text "WebRelay"
    && contains store_text "sk-web-1234567890"
    && contains store_text "SECRET-KEY");
  (* share receive: frontend decrypts cxu-niumao- then
     posts the provider as a relay-config bundle
     (sharedImport stamped, same-id copy already renamed
     by the frontend); it must land in cxu.json with its
     keys and sync, response stays masked *)
  let status, body =
    http "POST" "/api/relay-config/import"
      ~body:
        {|{"schema":"codex-react-ui.relay-config.v1","exportedAt":1,"includesSecrets":true,"providers":[{"id":"shared1","name":"SharedRelay","kind":"responsesRelay","baseUrl":"https://example.invalid/v1","nativeModels":["sm1"],"modelAliases":[],"sharedImport":{"source":"codex-ultra-share","importedAt":1},"groups":[{"id":"default","name":"default","kind":"text","status":"enabled","groupRatio":1,"keys":["sk-shared-1234567890"],"models":["sm1"],"responseProtocol":"openai"}],"createdAt":1,"updatedAt":1}]}|}
      ()
  in
  assert_true "share import bundle 200 masked response"
    (status = 200 && contains body "SharedRelay"
    && contains body {|"importedProviders":1|}
    && not (contains body "sk-shared-1234567890"));
  let store_text =
    let ic = open_in_bin (Filename.concat dir "cxu.json") in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    text
  in
  assert_true "share import persisted with key + sharedImport"
    (contains store_text "shared1"
    && contains store_text "sk-shared-1234567890"
    && contains store_text "codex-ultra-share");
  let status, body =
    http "GET" "/api/provider/details"
      ~query:[ ("providerId", "shared1") ] ()
  in
  assert_true "share import details re-exportable"
    (status = 200 && contains body "sk-shared-1234567890");

  (* relay fetch-models/test/catalog/free imports against
     a 127.0.0.1 mock upstream (section 5): no real relay,
     keys must reach the mock but never come back. The
     probe shells out to curl, so restore a system PATH
     (an earlier section narrowed it to a fake bin dir). *)
  Unix.putenv "PATH"
    (Sys.getenv "PATH"
     ^ (if Sys.os_type = "Win32" then ";" else ":")
     ^ "/usr/bin:/bin");
  let mock_requests = ref [] in
  let mock_mutex = Mutex.create () in
  let mock_sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt mock_sock Unix.SO_REUSEADDR true;
  Unix.bind mock_sock
    (Unix.ADDR_INET (Unix.inet_addr_of_string "127.0.0.1", 0));
  Unix.listen mock_sock 16;
  let mock_port =
    match Unix.getsockname mock_sock with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> failwith "mock addr"
  in
  let mock_base = Printf.sprintf "http://127.0.0.1:%d" mock_port in
  let mock_respond fd status body =
    let response =
      Printf.sprintf
        "HTTP/1.1 %d X\r\nContent-Type: application/json\r\n\
         Content-Length: %d\r\nConnection: close\r\n\r\n%s"
        status (String.length body) body
    in
    ignore (Unix.write_substring fd response 0 (String.length response))
  in
  let mock_handle fd =
    try
      let buf = Buffer.create 4096 in
      let chunk = Bytes.create 4096 in
      let rec read_more () =
        let count = Unix.read fd chunk 0 4096 in
        if count > 0 then begin
          Buffer.add_subbytes buf chunk 0 count;
          let text = Buffer.contents buf in
          (* headers + content-length body complete? *)
          match
            let rec find i =
              if i + 4 > String.length text then None
              else if String.sub text i 4 = "\r\n\r\n" then Some i
              else find (i + 1)
            in
            find 0
          with
          | None -> read_more ()
          | Some split ->
              let head = String.sub text 0 split in
              let length =
                String.split_on_char '\n' head
                |> List.find_map (fun line ->
                       let line = String.lowercase_ascii (String.trim line) in
                       if
                         String.length line > 15
                         && String.sub line 0 15 = "content-length:"
                       then
                         int_of_string_opt
                           (String.trim
                              (String.sub line 15
                                 (String.length line - 15)))
                       else None)
                |> Option.value ~default:0
              in
              if String.length text - (split + 4) < length then
                read_more ()
        end
      in
      read_more ();
      let text = Buffer.contents buf in
      Mutex.lock mock_mutex;
      mock_requests := text :: !mock_requests;
      Mutex.unlock mock_mutex;
      let first_line =
        match String.split_on_char '\n' text with
        | line :: _ -> String.trim line
        | [] -> ""
      in
      let path =
        match String.split_on_char ' ' first_line with
        | _ :: path :: _ -> path
        | _ -> ""
      in
      (match path with
       | "/v1/models" ->
           mock_respond fd 200
             {|{"data":[{"id":"m2"},{"id":"m1"},{"id":"m1"}]}|}
       | "/bad/v1/models" ->
           mock_respond fd 401
             {|{"error":{"message":"bad key MOCK-SECRET-KEY"}}|}
       | "/v1/chat/completions" ->
           mock_respond fd 200
             {|{"choices":[{"message":{"role":"assistant","content":"pong"}}]}|}
       | "/v1/responses" ->
           mock_respond fd 200 {|{"output_text":"pong"}|}
       | "/anthropic/v1/models" ->
           mock_respond fd 200 {|{"data":[{"id":"claude-x"}]}|}
       | "/v1/messages" ->
           mock_respond fd 200
             {|{"content":[{"type":"text","text":"pong"}]}|}
       | "/v1beta/models" ->
           mock_respond fd 200
             {|{"models":[{"name":"models/gemini-x"}]}|}
       | "/v1beta/models/gemini-x:generateContent" ->
           mock_respond fd 200
             {|{"candidates":[{"content":{"parts":[{"text":"pong"}]}}]}|}
       | "/api/pricing" ->
           mock_respond fd 200
             {|{"success":true,"auto_groups":["default"],"data":[{"model_name":"cm1","quota_type":0,"enable_groups":["default","claude"],"supported_endpoint_types":["openai","anthropic"]},{"model_name":"cm2","quota_type":0,"enable_groups":["default"],"supported_endpoint_types":["openai"]}],"group_ratio":{"default":1,"claude":2},"usable_group":{"default":"Default group","claude":"Claude group"},"supported_endpoint":{"openai":{"path":"/v1/chat/completions","method":"POST"}},"vendors":[{"id":1,"name":"V"}]}|}
       | "/free-ollama.json" ->
           mock_respond fd 200
             (Printf.sprintf
                {|{"minimumTps":10,"servers":[{"name":"fast","url":"%s/ollama1","tps":50},{"name":"slow","url":"%s/ollama2","tps":2},{"name":"listed","url":"%s/ollama3","tps":20,"models":["lm1"]}]}|}
                mock_base mock_base mock_base)
       | "/ollama1/v1/models" ->
           mock_respond fd 200 {|{"data":[{"id":"om1"},{"id":"om2"}]}|}
       | "/d2api/v1/models" ->
           mock_respond fd 200 {|{"data":[{"id":"gpt-6-luna"}]}|}
       | "/omni/v1/models" ->
           mock_respond fd 200 {|{"data":[{"id":"free1"}]}|}
       | _ -> mock_respond fd 404 {|{"error":"nope"}|});
      Unix.close fd
    with _ -> (try Unix.close fd with _ -> ())
  in
  let _mock_thread =
    Thread.create
      (fun () ->
        while true do
          let fd, _ = Unix.accept mock_sock in
          ignore (Thread.create mock_handle fd)
        done)
      ()
  in
  assert_true "fetch-models route is cxu"
    (Web_api.is_cxu_http_path ~method_:"POST"
       ~path:"/api/provider/fetch-models");
  assert_true "catalog preview route is cxu"
    (Web_api.is_cxu_http_path ~method_:"POST"
       ~path:"/api/provider/catalog/preview");
  let status, body =
    http "POST" "/api/provider/fetch-models"
      ~body:
        (Printf.sprintf
           {|{"baseUrl":"%s/v1","apiKey":"MOCK-SECRET-KEY","kind":"openai","protocol":"openai"}|}
           mock_base)
      ()
  in
  assert_true "fetch-models sorted dedup, key not echoed"
    (status = 200 && contains body {|{"id":"m1"}|}
    && contains body {|{"id":"m2"}|}
    && contains body {|"endpoint":"http://127.0.0.1:|}
    && not (contains body "MOCK-SECRET-KEY"));
  assert_true "fetch-models sent bearer to mock"
    (List.exists
       (fun request ->
         contains request "GET /v1/models"
         && contains request "Authorization: Bearer MOCK-SECRET-KEY")
       !mock_requests);
  let status, body =
    http "POST" "/api/provider/fetch-models"
      ~body:
        (Printf.sprintf
           {|{"baseUrl":"%s/bad/v1","apiKey":"MOCK-SECRET-KEY","protocol":"openai"}|}
           mock_base)
      ()
  in
  assert_true "fetch-models upstream 401 scrubbed"
    (status = 502 && contains body "HTTP 401"
    && not (contains body "MOCK-SECRET-KEY"));
  let status, body =
    http "POST" "/api/provider/fetch-models" ~body:{|{}|} ()
  in
  assert_true "fetch-models missing baseUrl 400"
    (status = 400 && contains body "Base URL is required");
  (* saved channel test: no key/baseUrl in the request,
     stored relay1 points at example.invalid so first
     repoint it at the mock through the settings API *)
  let status, _ =
    http "PUT" "/api/codex/relay-settings/relay1"
      ~body:
        (Printf.sprintf
           {|{"providerName":"Relay","baseUrl":"%s/v1","groups":[{"groupId":"g1","groupName":"G1","models":["m1"],"responseProtocol":"openai"}]}|}
           mock_base)
      ()
  in
  assert_true "relay repointed at mock" (status = 200);
  let status, body =
    http "POST" "/api/provider/test"
      ~body:
        {|{"baseUrl":"","kind":"responsesRelay","providerId":"relay1","groupId":"g1","protocol":"openai","model":"m1"}|}
      ()
  in
  assert_true "test chat pong via stored key"
    (status = 200 && contains body {|"ok":true|}
    && contains body {|"model":"m1"|}
    && contains body "pong"
    && not (contains body "SECRET-KEY"));
  assert_true "test sent stored bearer + pong prompt"
    (List.exists
       (fun request ->
         contains request "POST /v1/chat/completions"
         && contains request "Authorization: Bearer SECRET-KEY"
         && contains request "Reply with exactly: pong")
       !mock_requests);
  let status, body =
    http "POST" "/api/provider/test-chat"
      ~body:
        (Printf.sprintf
           {|{"baseUrl":"%s/v1","apiKey":"MOCK-SECRET-KEY","protocol":"openai-response","model":"m2"}|}
           mock_base)
      ()
  in
  assert_true "test-chat alias responses pong"
    (status = 200 && contains body {|"ok":true|}
    && contains body "Responses");
  let status, body =
    http "POST" "/api/provider/fetch-models"
      ~body:
        (Printf.sprintf
           {|{"baseUrl":"%s/anthropic/v1","apiKey":"MOCK-SECRET-KEY","protocol":"anthropic"}|}
           mock_base)
      ()
  in
  assert_true "fetch-models anthropic endpoint+headers"
    (status = 200 && contains body "claude-x"
    && List.exists
         (fun request ->
           contains request "GET /anthropic/v1/models"
           && contains request "x-api-key: MOCK-SECRET-KEY"
           && contains request "anthropic-version: 2023-06-01")
         !mock_requests);
  let status, body =
    http "POST" "/api/provider/test"
      ~body:
        (Printf.sprintf
           {|{"baseUrl":"%s","apiKey":"MOCK-SECRET-KEY","protocol":"anthropic","model":"claude-x"}|}
           mock_base)
      ()
  in
  assert_true "test anthropic messages pong"
    (status = 200 && contains body {|"ok":true|}
    && contains body "Anthropic Messages");
  let status, body =
    http "POST" "/api/provider/fetch-models"
      ~body:
        (Printf.sprintf
           {|{"baseUrl":"%s","apiKey":"MOCK-SECRET-KEY","protocol":"gemini"}|}
           mock_base)
      ()
  in
  assert_true "fetch-models gemini v1beta + models/ strip"
    (status = 200 && contains body {|{"id":"gemini-x"}|}
    && List.exists
         (fun request ->
           contains request "GET /v1beta/models"
           && contains request "x-goog-api-key: MOCK-SECRET-KEY")
         !mock_requests);
  let status, body =
    http "POST" "/api/provider/test"
      ~body:
        (Printf.sprintf
           {|{"baseUrl":"%s","apiKey":"MOCK-SECRET-KEY","protocol":"gemini","model":"gemini-x"}|}
           mock_base)
      ()
  in
  assert_true "test gemini generateContent pong"
    (status = 200 && contains body {|"ok":true|}
    && contains body "Gemini generateContent");
  (* catalog preview by URL (public fetch, no auth) then
     import merge onto relay1 *)
  let status, body =
    http "POST" "/api/provider/catalog/preview"
      ~body:
        (Printf.sprintf
           {|{"provider_id":"relay1","catalog_url":"%s/api/pricing"}|}
           mock_base)
      ()
  in
  assert_true "catalog preview counts/changes/groups"
    (status = 200 && contains body {|"models":2|}
    && contains body {|"groups":2|} && contains body {|"add":2|}
    && contains body "catalog:default"
    && contains body "catalog:claude"
    && contains body "codex-react-ui.relay-catalog.v1");
  assert_true "catalog fetch sent no authorization"
    (List.exists
       (fun request ->
         contains request "GET /api/pricing"
         && not (contains request "Authorization"))
       !mock_requests);
  let status, body =
    http "POST" "/api/provider/catalog/import"
      ~body:
        (Printf.sprintf
           {|{"provider_id":"relay1","catalog_url":"%s/api/pricing","mode":"merge"}|}
           mock_base)
      ()
  in
  assert_true "catalog import merge provider projection"
    (status = 200 && contains body {|"mode":"merge"|}
    && contains body "catalog:default"
    && not (contains body "SECRET-KEY"));
  let store_text =
    let ic = open_in_bin (Filename.concat dir "cxu.json") in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    text
  in
  assert_true "catalog import persisted catalog+groups, key kept"
    (contains store_text "capabilityCatalog"
    && contains store_text "catalog:claude"
    && contains store_text "SECRET-KEY");
  let status, body =
    http "POST" "/api/provider/catalog/preview"
      ~body:{|{"provider_id":null,"catalog":{"success":false,"data":[]}}|}
      ()
  in
  assert_true "catalog success=false rejected"
    (status = 400 && contains body "success must be true");
  (* free-ollama: no source configured yet in this store
     is an explicit 501; explicit sourceUrl imports *)
  let status, body =
    http "POST" "/api/codex/relay-settings/free-ollama/import"
      ~body:{|{}|} ()
  in
  assert_true "free-ollama unconfigured explicit 501"
    (status = 501 && contains body "not configured");
  let status, body =
    http "POST" "/api/codex/relay-settings/free-ollama/import"
      ~body:
        (Printf.sprintf {|{"sourceUrl":"%s/free-ollama.json"}|} mock_base)
      ()
  in
  assert_true "free-ollama import counts"
    (status = 200 && contains body {|"totalServers":3|}
    && contains body {|"eligibleServers":2|}
    && contains body {|"filteredServers":1|}
    && contains body {|"importedGroups":2|}
    && contains body {|"importedModels":3|});
  let status, body =
    http "POST" "/api/codex/relay-settings/free-ollama/import"
      ~body:{|{}|} ()
  in
  assert_true "free-ollama re-sync reuses stored sourceUrl"
    (status = 200 && contains body {|"importedGroups":2|});
  (* omniroute: explicit 501 before any stored relay,
     d2api import creates it, then sync refreshes *)
  let status, body =
    http "POST" "/api/codex/relay-settings/omniroute-free/import" ()
  in
  assert_true "omniroute unconfigured explicit 501"
    (status = 501 && contains body "not configured");
  let status, body =
    http "POST" "/api/codex/relay-settings/d2api/import"
      ~body:{|{}|} ()
  in
  assert_true "d2api unconfigured explicit 501"
    (status = 501 && contains body "not configured");
  let status, body =
    http "POST" "/api/codex/relay-settings/omniroute-free/import"
      ~body:
        (Printf.sprintf {|{"upstream":"%s/omni/v1","protocol":"openai"}|}
           mock_base)
      ()
  in
  assert_true "omniroute explicit upstream import"
    (status = 200 && contains body {|"importedGroups":1|}
    && contains body "free1");
  let status, body =
    http "POST" "/api/codex/relay-settings/d2api/import"
      ~body:
        (Printf.sprintf {|{"baseUrl":"%s/d2api/v1","protocol":"openai"}|}
           mock_base)
      ()
  in
  assert_true "d2api import adds group to omniroute-free"
    (status = 200 && contains body {|"groupId":"d2api"|}
    && contains body "gpt-6-luna" && contains body "free1");
  let status, body =
    http "POST" "/api/codex/relay-settings/omniroute-free/import" ()
  in
  assert_true "omniroute sync refreshes stored groups"
    (status = 200 && contains body {|"fetchedModels":2|}
    && contains body {|"importedGroups":2|}
    && contains body "gpt-6-luna");
  let status, body =
    http "POST" "/api/codex/relay-settings/omniroute-free/import"
      ~body:
        (Printf.sprintf
           {|{"groups":[{"id":"opencode-free","name":"opencode-free","baseUrl":"%s/omni/v1","protocol":"openai"},{"id":"d2api","name":"d2api","baseUrl":"%s/d2api/v1","protocol":"openai"}]}|}
           mock_base mock_base)
      ()
  in
  assert_true "omniroute explicit groups import"
    (status = 200 && contains body {|"importedGroups":2|}
    && contains body "free1" && contains body "gpt-6-luna");

  (* gateway stats: same cxu-requests.jsonl + price book *)
  let oc =
    open_out_bin (Filename.concat dir "token-prices.json")
  in
  output_string oc
    {|{"models":{"relay1/g1/m1":{"currency":"USD","source":"manual","input":10,"output":20,"cacheRead":1,"cacheWrite":2}}}|};
  close_out oc;
  (* price book now lives host-side; stand in for the
     generic token-prices / normalize queries *)
  Web_host.dispatch_override :=
    Some
      (fun ~method_ ~path ~query:_ ~body ->
        match (method_, path) with
        | "GET", "/__plugin-web/token-prices" ->
            Some
              ( 200,
                match
                  Json.parse
                    {|{"entries":[{"key":"relay1/g1/m1","normalized":"relay1g1m1","normalizedSuffix":"m1","currency":"USD","base":{"input":10,"output":20,"cacheRead":1,"cacheWrite":2},"tier":null,"source":"manual"}]}|}
                with
                | Ok json -> json
                | Error _ -> Json.Null )
        | "POST", "/__plugin-web/normalize" -> (
            match Json.parse body with
            | Ok json ->
                let names =
                  match Json.find "names" json with
                  | Some (Json.Array items) ->
                      List.filter_map
                        (function
                          | Json.String name -> Some name
                          | _ -> None)
                        items
                  | _ -> []
                in
                Some
                  ( 200,
                    Json.Object
                      [
                        ( "normalized",
                          Json.Array
                            (List.map
                               (fun name ->
                                 Json.String
                                   (String.lowercase_ascii name
                                   |> String.split_on_char '/'
                                   |> String.concat ""))
                               names) );
                      ] )
            | Error _ -> Some (400, Json.Object []))
        | _ -> None);
  let now_ms = Unix.gettimeofday () *. 1000. in
  let oc = open_out_bin (Filename.concat dir "cxu-requests.jsonl") in
  Printf.fprintf oc
    {|{"at":%.0f,"provider":"relay1","group":"g1","model":"m1","key":"sk-...","status":200,"ms":100,"inputTokens":1100,"cachedInputTokens":1000,"cacheWriteInputTokens":0,"outputTokens":50,"costUsd":9.99}|}
    now_ms;
  output_string oc "\n";
  Printf.fprintf oc
    {|{"at":%.0f,"provider":"relay1","group":"g1","model":"m1","key":"sk-...","status":500,"ms":200,"inputTokens":100,"cachedInputTokens":0,"cacheWriteInputTokens":0,"outputTokens":0}|}
    now_ms;
  output_string oc "\n";
  close_out oc;
  Unix.putenv "CXU_STATS" (Filename.concat dir "cxu-requests.jsonl");
  let status, body = http "GET" "/api/gateway/overview" () in
  assert_true "gateway overview counts"
    (status = 200 && contains body {|"total":2|}
    && contains body {|"okCount":1|} && contains body {|"failCount":1|});
  let status, body = http "GET" "/api/gateway/tokens/summary" () in
  (* price book: step1 input 100*10 + cache 1000*1 + out 50*20
     = 3000/1e6; step2 input 100*10 = 1000/1e6; total 0.004 *)
  assert_true "gateway tokens price-book cost"
    (status = 200 && contains body {|"input":1200|}
    && contains body {|"cachedRead":1000|}
    && contains body "0.004");
  let status, body =
    http "GET" "/api/thread-usage" ~query:[ ("threadId", "ses_1") ] ()
  in
  (* turnId is the user prompt id (frontend turn id), priced
     step carries costUsd + breakdown, unpriced step omits
     costUsd instead of faking $0 *)
  assert_true "thread usage records"
    (status = 200 && contains body {|"turnId":"msg_1"|}
    && contains body {|"turnId":"msg_3"|}
    && contains body {|"costUsd":0.00324|}
    && contains body {|"costBreakdownUsd"|}
    && contains body {|"cachedInput":0.001|}
    && contains body {|"priced":false|});
  let status, body =
    http "GET" "/api/project-usage" ~query:[ ("threadId", "ses_1") ] ()
  in
  (* thread: total 1400, input(normalized) 1320, cache read
     1000, cost 0.00324, 1 unpriced; last turn unpriced *)
  assert_true "project usage aggregate"
    (status = 200 && contains body {|"projectThreads":1|}
    && contains body {|"totalTokens":1400|}
    && contains body {|"inputTokens":1320|}
    && contains body {|"cachedInputTokens":1000|}
    && contains body {|"estimatedCostUsd":0.00324|}
    && contains body {|"unpricedCount":1|}
    && contains body {|"turns":2|});
  (* composer entries: memory/savm-safe toggles share the
     TUI stores; priten/cxu-save are command entries *)
  let status, body = http "GET" "/api/composer/entries" () in
  assert_true "composer entries list"
    (status = 200 && contains body {|"id":"memory"|}
    && contains body {|"id":"savm-safe"|}
    && contains body {|"id":"priten"|}
    && contains body {|"id":"cxu-save"|}
    && contains body {|"id":"icon-mean"|});
  let status, body =
    http "POST" "/api/composer/entries"
      ~body:{|{"id":"memory","enabled":true}|} ()
  in
  assert_true "composer memory on"
    (status = 200 && contains body {|"id":"memory"|}
    && contains body {|"enabled":true|});
  let config_text =
    let ic = open_in_bin (Filename.concat dir "opencode.json") in
    let text = really_input_string ic (in_channel_length ic) in
    close_in ic;
    text
  in
  assert_true "memory persisted to global config"
    (contains config_text "home_memory");
  let status, _ =
    http "POST" "/api/composer/entries"
      ~body:{|{"id":"savm-safe","enabled":true}|} ()
  in
  assert_true "composer savm-safe on" (status = 200);
  let status, _ =
    http "POST" "/api/composer/entries"
      ~body:{|{"id":"priten","enabled":true}|} ()
  in
  assert_true "priten is not a fake toggle" (status = 400);

  (* working directory switch (user 2027-01-01): picker cwd
     must move the session, invalid dirs fail explicitly *)
  let move_calls () =
    List.filter
      (fun (m, path, _) -> m = "POST" && path = "/api/session/ses_1/move")
      !calls
  in
  let prompt_calls () =
    List.filter
      (fun (m, path, _) -> m = "POST" && path = "/api/session/ses_1/prompt")
      !calls
    |> List.length
  in
  calls := [];
  let _ =
    rpc_ok "thread/start cwd" state "thread/start"
      (parse {|{"cwd":"/tmp"}|})
  in
  assert_true "thread/start binds cwd as location"
    (List.exists
       (fun (m, path, body) ->
         m = "POST" && path = "/api/session"
         && contains body {|"directory":"/tmp"|})
       !calls);
  (match
     Web_api.rpc dispatch state ~method_:"thread/start"
       ~params:(parse {|{"cwd":"/nonexistent-cxu-dir-xyz"}|})
   with
   | Error message ->
       assert_true "thread/start invalid cwd explicit"
         (contains message "Directory does not exist")
   | Ok _ -> failwith "thread/start invalid cwd accepted");
  calls := [];
  let _ =
    rpc_ok "turn/start same cwd" state "turn/start"
      (parse
         {|{"threadId":"ses_1","cwd":"/tmp/","input":[{"type":"text","text":"hi"}]}|})
  in
  assert_true "turn/start same cwd no move" (move_calls () = []);
  calls := [];
  let _ =
    rpc_ok "turn/start new cwd" state "turn/start"
      (parse
         {|{"threadId":"ses_1","cwd":"/","input":[{"type":"text","text":"hi"}]}|})
  in
  assert_true "turn/start new cwd moves session"
    (match move_calls () with
     | [ (_, _, body) ] -> contains body {|"directory":"/"|}
     | _ -> false);
  let prompts_before = prompt_calls () in
  (match
     Web_api.rpc dispatch state ~method_:"turn/start"
       ~params:
         (parse
            {|{"threadId":"ses_1","cwd":"/nonexistent-cxu-dir-xyz","input":[{"type":"text","text":"hi"}]}|})
   with
   | Error message ->
       assert_true "turn/start invalid cwd explicit"
         (contains message "Directory does not exist")
   | Ok _ -> failwith "turn/start invalid cwd accepted");
  assert_true "turn/start invalid cwd no prompt admitted"
    (prompt_calls () = prompts_before);
  calls := [];
  let status, _ =
    http "PATCH" "/api/thread-runtime"
      ~body:
        {|{"threadId":"ses_1","cwd":"/","additionalRoots":[],"workspaceFilePath":"/cxu.code-workspace"}|}
      ()
  in
  assert_true "thread-runtime picker cwd moves session"
    (status = 200 && List.length (move_calls ()) = 1);
  let status, body =
    http "PATCH" "/api/thread-runtime"
      ~body:
        {|{"threadId":"ses_1","cwd":"/nonexistent-cxu-dir-xyz","additionalRoots":[],"workspaceFilePath":"/cxu.code-workspace"}|}
      ()
  in
  assert_true "thread-runtime invalid local cwd 400"
    (status = 400 && contains body "Directory does not exist");
  let status, _ =
    http "PATCH" "/api/thread-runtime"
      ~body:
        {|{"threadId":"ses_1","cwd":"/remote/only/path","additionalRoots":[],"workspaceFilePath":""}|}
      ()
  in
  assert_true "thread-runtime ssh remote cwd passes" (status = 200);
  (* composer slash dispatch (user 2027-01-01): every
     existing command executes, answers where it lives, or
     errors explicitly -- never reaches the model as text *)
  let slash text =
    calls := [];
    let result =
      rpc_ok ("slash " ^ text) state "turn/start"
        (parse
           (Printf.sprintf
              {|{"threadId":"ses_1","input":[{"type":"text","text":%S}]}|}
              text))
    in
    Json.to_string result
  in
  let prompted () =
    List.exists
      (fun (m, p, _) -> m = "POST" && p = "/api/session/ses_1/prompt")
      !calls
  in
  let body = slash "/help" in
  assert_true "slash help lists catalog, no prompt"
    (contains body "/cxu-replay" && contains body "/kill-currentsession"
    && contains body {|"status":"completed"|} && not (prompted ()));
  let body = slash "/model opencode/iceman" in
  assert_true "slash model switch exec"
    (contains body "Model switched to"
    && List.exists
         (fun (m, p, b) ->
           m = "POST" && p = "/api/session/ses_1/model"
           && contains b {|"providerID":"opencode"|})
         !calls
    && not (prompted ()));
  let body = slash "/models" in
  assert_true "slash models list current"
    (contains body "Current model" && contains body "opencode/iceman");
  let body = slash "/agent plan" in
  assert_true "slash agent switch exec"
    (contains body "Agent switched to"
    && List.exists
         (fun (m, p, b) ->
           m = "POST" && p = "/api/session/ses_1/agent"
           && contains b {|"agent":"plan"|})
         !calls);
  let body = slash "/agents" in
  assert_true "slash agents list" (contains body "`build`");
  let body = slash "/variants high" in
  assert_true "slash variant switch exec"
    (contains body "Variant switched to"
    && List.exists
         (fun (m, p, b) ->
           m = "POST" && p = "/api/session/ses_1/model"
           && contains b {|"variant":"high"|})
         !calls);
  let body = slash "/compact" in
  assert_true "slash compact exec"
    (contains body "Compaction started"
    && List.exists
         (fun (m, p, _) ->
           m = "POST" && p = "/api/session/ses_1/compact")
         !calls);
  let body = slash "/rename My Title" in
  assert_true "slash rename exec" (contains body "Renamed to");
  let body = slash "/fork" in
  assert_true "slash fork exec" (contains body "ses_fork");
  let body = slash "/undo" in
  assert_true "slash undo stages revert on last user"
    (contains body "Undid the last message"
    && List.exists
         (fun (m, p, b) ->
           m = "POST" && p = "/api/session/ses_1/revert/stage"
           && contains b {|"messageID":"msg_3"|})
         !calls);
  let body = slash "/redo" in
  assert_true "slash redo clears revert"
    (contains body "Redo done"
    && List.exists
         (fun (m, p, _) -> m = "DELETE" && p = "/api/session/ses_1/revert")
         !calls);
  let body = slash "/cd /tmp" in
  assert_true "slash cd exec"
    (contains body "Working directory"
    && List.exists
         (fun (m, p, b) ->
           m = "POST" && p = "/api/session/ses_1/move"
           && contains b {|"directory":"/tmp"|})
         !calls);
  let body = slash "/diff" in
  assert_true "slash diff exec"
    (contains body "a.ml" && contains body "+3");
  let body = slash "/export" in
  assert_true "slash export exec" (contains body "Exported 1 messages");
  let body = slash "/sessions" in
  assert_true "slash sessions list" (contains body "ses_1");
  let body = slash "/status" in
  assert_true "slash status exec" (contains body "Session `ses_1`");
  let body = slash "/goal ship it" in
  assert_true "slash goal server command"
    (contains body "accepted"
    && List.exists
         (fun (m, p, b) ->
           m = "POST" && p = "/api/session/ses_1/command"
           && contains b {|"name":"goal"|})
         !calls
    && not (prompted ()));
  let body = slash "/cxu-replay" in
  assert_true "slash panel says where, no prompt"
    (contains body "TUI panel command"
    && contains body "Settings > Relay" && not (prompted ()));
  let body = slash "/cxu-relay-claude on" in
  assert_true "slash cxu-relay family panel"
    (contains body "TUI panel command" && not (prompted ()));
  let body = slash "/nosuchcmd" in
  assert_true "slash unknown explicit, no prompt"
    (contains body "Unknown command" && not (prompted ()));
  let _ = slash "/mnt/e/projects please look" in
  assert_true "pasted path stays a prompt" (prompted ());
  (* terminals: real PTY over the rpc surface (user
     2027-01-01 thread/tui/start unsupported) *)
  let term_state = Web_api.make_conn_state () in
  let term_sent = ref [] in
  let term_send envelope =
    term_sent := Json.to_string envelope :: !term_sent
  in
  Web_api.handle_ws_message dispatch term_state ~send:term_send
    {|{"type":"heartbeat.ping","id":1,"sentAt":1}|};
  let term_id =
    match
      Web_api.rpc dispatch term_state ~method_:"terminal/create"
        ~params:
          (parse
             {|{"cwd":"/tmp","cols":100,"rows":30,"command":["/bin/sh","-c","printf 'hello-term\\n'; printf '\\033[?1003;1006h'; sleep 30"]}|})
    with
    | Ok result -> (
        match Json.find "id" result with
        | Some (Json.String id) -> id
        | _ -> failwith "terminal/create id")
    | Error message -> failwith ("terminal/create: " ^ message)
  in
  let rec wait_tail attempts =
    Web_api.poll_terminals ();
    match
      Web_api.rpc dispatch term_state ~method_:"terminal/read"
        ~params:
          (Json.Object
             [ ("terminalId", Json.String term_id);
               ("limitBytes", Json.Number "65536") ])
    with
    | Ok result
      when contains (Json.to_string result) "hello-term" ->
        result
    | _ ->
        if attempts <= 0 then failwith "terminal tail never arrived";
        Thread.delay 0.1;
        wait_tail (attempts - 1)
  in
  let tail_result = wait_tail 50 in
  assert_true "terminal mouse mode tracked"
    (contains (Json.to_string tail_result) "1003;1006");
  assert_true "terminal/data pushed base64"
    (List.exists (fun t -> contains t "terminal/data") !term_sent);
  (match
     Web_api.rpc dispatch term_state ~method_:"terminal/list"
       ~params:(parse "{}")
   with
   | Ok (Json.Array entries) ->
       assert_true "terminal/list has running shell"
         (List.exists
            (fun e -> contains (Json.to_string e) term_id)
            entries)
   | _ -> failwith "terminal/list shape");
  (match
     Web_api.rpc dispatch term_state
       ~method_:"thread/tui/start"
       ~params:
         (parse
            {|{"threadId":"ses_missing","cliBackend":"opencode","cwd":"/tmp","resumeOnly":true,"cols":120,"rows":36}|})
   with
   | Ok result ->
       assert_true "resumeOnly missing session"
         (contains (Json.to_string result) "resumeUnavailable")
   | Error message -> failwith ("resumeOnly: " ^ message));
  (match
     Web_api.rpc dispatch term_state
       ~method_:"thread/tui/start"
       ~params:
         (parse
            {|{"threadId":"ses_1","cliBackend":"nope-cli","cwd":"/tmp","cols":120,"rows":36}|})
   with
   | Error message ->
       assert_true "unknown backend plain error"
         (contains message "unknown CLI backend")
   | Ok _ -> failwith "unknown backend must error");
  ignore
    (Web_api.rpc dispatch term_state ~method_:"terminal/resize"
       ~params:
         (Json.Object
            [ ("terminalId", Json.String term_id);
              ("cols", Json.Number "80"); ("rows", Json.Number "24") ]));
  (* page close: last connection leaves, grace reaps *)
  Unix.putenv "OCOC_CXUWEB_TERM_GRACE_S" "0";
  Web_api.conn_closed term_state;
  Web_api.poll_terminals ();
  (match
     Web_api.rpc dispatch term_state ~method_:"terminal/list"
       ~params:(parse "{}")
   with
   | Ok (Json.Array entries) ->
       assert_true "grace reaped orphan terminal"
         (not
            (List.exists
               (fun e -> contains (Json.to_string e) term_id)
               entries))
   | _ -> failwith "terminal/list after reap");
  Unix.putenv "OCOC_CXUWEB_TERM_GRACE_S" "30";
  (* terminal exit notifies the host to refresh its cached
     session copy (Switch to WEB must not read the pre-TUI
     snapshot): thread-bound PTY exits -> generic host query
     POST /__plugin-web/session/refresh with the thread id *)
  let refresh_calls = ref [] in
  let previous_override = !Web_host.dispatch_override in
  Web_host.dispatch_override :=
    Some
      (fun ~method_ ~path ~query ~body ->
        if path = "/__plugin-web/session/refresh" then begin
          refresh_calls := (method_, body) :: !refresh_calls;
          Some
            ( 200,
              Json.Object
                [ ("outcome", Json.String "forgotten") ] )
        end
        else
          match previous_override with
          | Some override -> override ~method_ ~path ~query ~body
          | None -> None);
  let refresh_term_id =
    match
      Web_api.rpc dispatch term_state ~method_:"terminal/create"
        ~params:
          (parse
             {|{"cwd":"/tmp","cols":80,"rows":24,"threadId":"ses_refresh","command":["/bin/sh","-c","exit 0"]}|})
    with
    | Ok result -> (
        match Json.find "id" result with
        | Some (Json.String id) -> id
        | _ -> failwith "refresh terminal/create id")
    | Error message -> failwith ("refresh terminal/create: " ^ message)
  in
  let rec wait_refresh attempts =
    Web_api.poll_terminals ();
    if !refresh_calls <> [] then ()
    else if attempts <= 0 then
      failwith "terminal exit never notified session refresh"
    else begin
      Thread.delay 0.1;
      wait_refresh (attempts - 1)
    end
  in
  wait_refresh 50;
  assert_true "exit refresh notice shape"
    (match !refresh_calls with
     | [ ("POST", body) ] -> contains body {|"sessionID":"ses_refresh"|}
     | _ -> false);
  ignore
    (Web_api.rpc dispatch term_state ~method_:"terminal/forget"
       ~params:
         (Json.Object [ ("terminalId", Json.String refresh_term_id) ]));
  Web_host.dispatch_override := previous_override;
  (* right panel: git/fs/orchestration/group/settings real *)
  Unix.putenv "PATH" "/usr/bin:/bin";
  let repo = Filename.concat dir "repo" in
  Unix.mkdir repo 0o755;
  let sh command =
    let code = Sys.command command in
    assert_true ("shell: " ^ command) (code = 0)
  in
  sh (Printf.sprintf "cd %s && git init -q && git config user.email t@t && git config user.name t && echo hello > a.txt" repo);
  let git_http method_ params =
    http "POST" "/api/workspace/git"
      ~body:(Printf.sprintf {|{"method":%S,"params":%s}|} method_ params) ()
  in
  let status, body = git_http "ui/git/status" (Printf.sprintf {|{"cwd":%S}|} repo) in
  assert_true "git status untracked" (status = 200 && contains body {|"isRepository":true|} && contains body "a.txt");
  let status, _ = git_http "ui/git/stage-all" (Printf.sprintf {|{"cwd":%S}|} repo) in
  assert_true "git stage-all" (status = 200);
  let status, body = git_http "ui/git/commit" (Printf.sprintf {|{"cwd":%S,"message":"init"}|} repo) in
  assert_true ("git commit: " ^ string_of_int status ^ " " ^ body) (status = 200);
  let status, body = git_http "ui/git/history" (Printf.sprintf {|{"cwd":%S,"limit":5}|} repo) in
  assert_true "git history" (status = 200 && contains body "init");
  let status, body =
    http "POST" "/api/workspace/read-file"
      ~body:(Printf.sprintf {|{"path":%S}|} (Filename.concat repo "a.txt")) ()
  in
  assert_true "explorer read-file" (status = 200 && contains body "aGVsbG8K");
  let status, _ =
    http "POST" "/api/workspace/write-file"
      ~body:(Printf.sprintf {|{"path":%S,"dataBase64":"d29ybGQK"}|} (Filename.concat repo "a.txt")) ()
  in
  assert_true "explorer write-file" (status = 200);
  let ic = open_in_bin (Filename.concat repo "a.txt") in
  let text = really_input_string ic (in_channel_length ic) in
  close_in ic;
  assert_true "explorer write landed" (text = "world\n");
  (* Explorer whole-workspace search (section 7): name +
     content, .gitignore with negation, hidden gate, binary
     skip, symlink confinement, bounded results *)
  assert_true "workspace search route is cxu"
    (Web_api.is_cxu_http_path ~method_:"POST"
       ~path:"/api/workspace/search");
  let write_text path text =
    let oc = open_out_bin path in
    output_string oc text;
    close_out oc
  in
  let mkdir path = try Unix.mkdir path 0o755 with _ -> () in
  mkdir (Filename.concat repo "src");
  mkdir (Filename.concat repo "docs");
  mkdir (Filename.concat repo "ignored");
  mkdir (Filename.concat repo "build");
  write_text (Filename.concat repo ".gitignore")
    "ignored/\n*.log\nbuild/*\n!build/keep.txt\n";
  write_text (Filename.concat repo "src/main.ml")
    "let needle = 1\nsecond NEEDLE line\n";
  write_text (Filename.concat repo "src/util.txt") "nothing here\n";
  write_text (Filename.concat repo "docs/needle-guide.md") "guide\n";
  write_text (Filename.concat repo "ignored/secret.txt")
    "needle secret\n";
  write_text (Filename.concat repo "debug.log") "needle log\n";
  write_text (Filename.concat repo "build/keep.txt") "needle keep\n";
  write_text (Filename.concat repo "build/drop.txt") "needle drop\n";
  write_text (Filename.concat repo ".hidden.txt") "needle hidden\n";
  write_text (Filename.concat repo "binary.bin") "a\000needle binary\n";
  write_text (Filename.concat dir "outside.txt") "needle outside\n";
  (try
     Unix.symlink (Filename.concat dir "outside.txt")
       (Filename.concat repo "link-out.txt")
   with _ -> ());
  let search_http body = http "POST" "/api/workspace/search" ~body () in
  let status, body =
    search_http
      (Printf.sprintf {|{"cwd":%S,"query":"needle"}|} repo)
  in
  assert_true "search 200" (status = 200);
  assert_true "search name hit"
    (contains body {|"relativePath":"docs/needle-guide.md"|}
    && contains body {|"kind":"name"|});
  assert_true "search content hit with line/column"
    (contains body {|"relativePath":"src/main.ml"|}
    && contains body {|"kind":"content"|}
    && contains body {|"line":1|} && contains body {|"column":5|}
    && contains body {|"line":2|});
  assert_true "search negation re-includes keep"
    (contains body {|"relativePath":"build/keep.txt"|});
  assert_true "search gitignore excludes dir/log/drop"
    (not (contains body "ignored/secret.txt")
    && not (contains body "debug.log")
    && not (contains body "build/drop.txt"));
  assert_true "search hidden excluded by default"
    (not (contains body ".hidden.txt"));
  assert_true "search binary content skipped"
    (not (contains body "binary.bin"));
  assert_true "search symlink outside not read"
    (not (contains body "link-out.txt")
    && not (contains body "needle outside"));
  assert_true "search stats present"
    (contains body {|"scannedFiles"|} && contains body {|"truncated":false|});
  let status, body =
    search_http
      (Printf.sprintf
         {|{"cwd":%S,"query":"needle","includeHidden":true}|} repo)
  in
  assert_true "search includeHidden finds dotfile"
    (status = 200 && contains body ".hidden.txt");
  let status, body =
    search_http (Printf.sprintf {|{"cwd":%S,"query":"MAIN"}|} repo)
  in
  assert_true "search name case-insensitive"
    (status = 200 && contains body {|"relativePath":"src/main.ml"|});
  let status, body =
    search_http
      (Printf.sprintf {|{"cwd":%S,"query":"needle","limit":1}|} repo)
  in
  assert_true "search limit truncates"
    (status = 200 && contains body {|"truncated":true|});
  let status, _ =
    search_http (Printf.sprintf {|{"cwd":%S,"query":"  "}|} repo)
  in
  assert_true "search empty query 400" (status = 400);
  let status, _ = search_http {|{"query":"needle"}|} in
  assert_true "search missing cwd 400" (status = 400);
  let status, _ =
    search_http {|{"cwd":"/nonexistent-ococ-search","query":"x"}|}
  in
  assert_true "search bad cwd 400" (status = 400);
  let status, body = http "GET" "/api/codex/orchestration/status" () in
  assert_true "orchestration status shape" (status = 200 && contains body "dispatches" && contains body "boardDigest");
  let status, _ =
    http "POST" "/api/codex/orchestration/board"
      ~body:{|{"authorBackend":"test","kind":"note","title":"t1","body":"b1"}|} ()
  in
  assert_true "board write" (status = 200);
  let _, body = http "GET" "/api/codex/orchestration/status" () in
  assert_true "board read back" (contains body "t1");
  let status, body =
    http "POST" "/api/codex/command-center/group/members"
      ~body:{|{"threadId":"ses_1","name":"甲","cwd":"/tmp","model":"m1","cliBackend":"mini"}|} ()
  in
  assert_true "group add member" (status = 200 && contains body "ses_1");
  let status, body =
    http "POST" "/api/codex/command-center/group/messages"
      ~body:{|{"requestId":"r1","text":"@甲 你好"}|} ()
  in
  assert_true "group message" (status = 200 && contains body "sequence");
  (* Command Center residuals: canBroadcast server gate,
     requestId idempotency, groupUpdated push. 甲 is the
     only member here and starts without canBroadcast. *)
  let group_json () =
    let _, body =
      http "GET" "/api/codex/command-center/group" ()
    in
    match Json.find "data" (parse body) with
    | Some data -> data
    | None -> failwith "group snapshot has no data"
  in
  let group_member_id name =
    match Json.find "members" (group_json ()) with
    | Some (Json.Array members) -> (
        match
          List.find_opt
            (fun member ->
              Json.find "name" member
              = Some (Json.String name))
            members
        with
        | Some member -> (
            match Json.find "id" member with
            | Some (Json.String id) -> id
            | _ -> failwith "group member has no id")
        | None -> failwith ("group member missing: " ^ name))
    | _ -> failwith "group snapshot has no members"
  in
  let group_message_count () =
    match Json.find "messages" (group_json ()) with
    | Some (Json.Array messages) -> List.length messages
    | _ -> failwith "group snapshot has no messages"
  in
  let post_group_message body =
    http "POST" "/api/codex/command-center/group/messages"
      ~body ()
  in
  (* let the @甲 delivery reply land before counting *)
  let rec wait_member_reply attempts =
    let _, body =
      http "GET" "/api/codex/command-center/group" ()
    in
    if contains body {|"senderName":"甲"|} then ()
    else if attempts <= 0 then
      failwith "group member reply never landed"
    else begin
      Thread.delay 0.2;
      wait_member_reply (attempts - 1)
    end
  in
  wait_member_reply 25;
  let jia_id = group_member_id "甲" in
  let from_jia text =
    Printf.sprintf {|{"senderMemberId":%S,"text":"%s"}|}
      jia_id text
  in
  let status, body = post_group_message (from_jia "@all 开会") in
  assert_true "unauthorized member @all 403"
    (status = 403
    && contains body "not allowed to broadcast with @all/@steer");
  let status, _ = post_group_message (from_jia "@ALL 开会") in
  assert_true "unauthorized member @ALL 403" (status = 403);
  let status, _ = post_group_message (from_jia "@steer 开会") in
  assert_true "unauthorized member @steer 403" (status = 403);
  let status, _ =
    post_group_message
      (Printf.sprintf
         {|{"senderMemberId":%S,"broadcast":true,"text":"开会"}|}
         jia_id)
  in
  assert_true "unauthorized member broadcast flag 403"
    (status = 403);
  let status, body = post_group_message (from_jia "大家好") in
  assert_true "unauthorized member no mention 403"
    (status = 403
    && contains body
         "not allowed to address the whole group");
  let status, body =
    post_group_message
      {|{"senderMemberId":"member-nope","text":"@甲 你好"}|}
  in
  assert_true "unknown sender 404"
    (status = 404
    && contains body "Sender is not a group member");
  let status, body =
    post_group_message {|{"text":"@nobody 你好"}|}
  in
  assert_true "unknown @name 400"
    (status = 400
    && contains body "One or more @names are not group members");
  let status, _ = post_group_message {|{"text":"@allx 你好"}|} in
  assert_true "@allx is not @all" (status = 400);
  let status, _ =
    post_group_message
      (Printf.sprintf {|{"text":%S}|}
         (String.make 20001 'a'))
  in
  assert_true "group text over 20000 rejected" (status = 400);
  (* @name targeted from a member passes; the sender is
     excluded from recipients, so this delivers nowhere *)
  let status, _ = post_group_message (from_jia "@甲 自言自语") in
  assert_true "member @name targeted 200" (status = 200);
  (* canBroadcast member may @all *)
  let status, _ =
    http "PATCH"
      ("/api/codex/command-center/group/members/" ^ jia_id)
      ~body:{|{"canBroadcast":true}|} ()
  in
  assert_true "grant canBroadcast" (status = 200);
  let status, _ = post_group_message (from_jia "@all 开会") in
  assert_true "canBroadcast member @all 200" (status = 200);
  let status, _ =
    http "PATCH"
      ("/api/codex/command-center/group/members/" ^ jia_id)
      ~body:{|{"canBroadcast":false}|} ()
  in
  assert_true "revoke canBroadcast" (status = 200);
  (* requestId idempotency: replay returns the same
     message id and appends/delivers nothing new *)
  let dup_body =
    Printf.sprintf
      {|{"requestId":"dup-1","senderMemberId":%S,"text":"@甲 第一次"}|}
      jia_id
  in
  let status, body = post_group_message dup_body in
  assert_true "requestId becomes message id"
    (status = 200 && contains body {|"id":"dup-1"|});
  let count_after_first = group_message_count () in
  let status, body = post_group_message dup_body in
  assert_true "requestId replay same id"
    (status = 200 && contains body {|"id":"dup-1"|});
  assert_true "requestId replay appends nothing"
    (group_message_count () = count_after_first);
  (* groupUpdated push: 300ms trailing coalesce, one
     envelope for a burst of member updates, then a
     message creation pushes again *)
  let group_state = Web_api.make_conn_state () in
  let group_envelopes = ref [] in
  Web_api.handle_ws_message dispatch group_state
    ~send:(fun envelope ->
      group_envelopes :=
        Json.to_string envelope :: !group_envelopes)
    {|{"type":"ping"}|};
  Thread.delay 0.45;
  group_envelopes := [];
  for _ = 1 to 3 do
    ignore
      (http "PATCH"
         ("/api/codex/command-center/group/members/" ^ jia_id)
         ~body:{|{"name":"甲"}|} ())
  done;
  Thread.delay 0.7;
  let group_updates () =
    List.filter
      (fun envelope ->
        contains envelope "thread/commandCenter/groupUpdated")
      !group_envelopes
  in
  assert_true "groupUpdated coalesced to one"
    (List.length (group_updates ()) = 1
    && contains (List.hd (group_updates ()))
         {|"ownerId":"local"|});
  let status, _ =
    post_group_message {|{"text":"@甲 通知测试"}|}
  in
  assert_true "group notify message 200" (status = 200);
  let rec wait_group_update attempts =
    if List.length (group_updates ()) >= 2 then ()
    else if attempts <= 0 then
      failwith "groupUpdated not pushed on message creation"
    else begin
      Thread.delay 0.2;
      wait_group_update (attempts - 1)
    end
  in
  wait_group_update 25;
  Web_api.conn_closed group_state;
  let status, _ = http "PATCH" "/api/codex/settings/codex-cli" ~body:{|{"enabled":true}|} () in
  assert_true "toggle cli patch" (status = 200);
  let _, body = http "GET" "/api/codex/settings/codex-cli" () in
  assert_true "toggle cli read back" (contains body {|"enabled":true|});
  assert_true "assistant route registered"
    (Web_api.is_cxu_http_path ~method_:"POST"
       ~path:"/api/codex/setting-assistant/chat");
  let status, _ =
    http "POST" "/api/codex/setting-assistant/chat"
      ~body:{|{"messages":[]}|} ()
  in
  assert_true "assistant empty messages 400" (status = 400);

  (* Command Center external CLI dispatch: mock binaries
     on PATH, real subprocess, board/inbox return *)
  let mockbin = Filename.concat dir "mockbin" in
  Unix.mkdir mockbin 0o755;
  let write_exe name text =
    let path = Filename.concat mockbin name in
    let oc = open_out_bin path in
    output_string oc text;
    close_out oc;
    Unix.chmod path 0o755;
    path
  in
  ignore
    (write_exe "codex"
       "#!/bin/sh\necho \"mock-codex cwd=$(pwd) args=$*\"\n");
  ignore
    (write_exe "claude"
       "#!/bin/sh\necho mock-claude-out\necho mock-claude-err >&2\nexit 3\n");
  Unix.putenv "PATH" (mockbin ^ ":/usr/bin:/bin");
  assert_true "external installed probe"
    (Web_panel.external_cli_installed "codex"
    && not (Web_panel.external_cli_installed "agy"));
  (match
     Web_panel.dispatch_external ~backend:"codex"
       ~model:(Some "m1") ~cwd:(Some repo)
       ~prompt:"do the thing" ~kind:"create" ()
   with
   | Error message -> failwith ("codex dispatch: " ^ message)
   | Ok (thread_id, dispatch_id) ->
       let done_, output =
         Web_panel.wait_external thread_id 30
       in
       assert_true "codex mock completed" done_;
       assert_true "codex argv exec+model+prompt"
         (contains output "args=exec -m m1 do the thing");
       assert_true "codex cwd honoured"
         (contains output ("cwd=" ^ repo));
       let _, body =
         http "GET" "/api/codex/orchestration/status" ()
       in
       assert_true "dispatch completed in status"
         (contains body dispatch_id
         && contains body {|"status":"completed"|});
       assert_true "result returned to board"
         (contains body "mock-codex"
         && contains body {|"authorBackend":"codex"|});
       assert_true "result returned to inbox"
         (contains body "mock-codex"
         && contains body "inboxPeek");
       (* follow-up on same thread id *)
       (match
          Web_panel.dispatch_external ~thread_id
            ~backend:"codex" ~model:(Some "m1")
            ~cwd:(Some repo) ~prompt:"again" ~kind:"send" ()
        with
        | Error message -> failwith ("codex send: " ^ message)
        | Ok (thread_id2, _) ->
            assert_true "send reuses thread"
              (thread_id2 = thread_id);
            let done_, output =
              Web_panel.wait_external thread_id 30
            in
            assert_true "codex send completed"
              (done_ && contains output "again")));
  (* not installed: explicit error, no fake dispatch *)
  (match
     Web_panel.dispatch_external ~backend:"agy" ~model:None
       ~cwd:(Some repo) ~prompt:"hi" ~kind:"create" ()
   with
   | Ok _ -> failwith "agy must error when not installed"
   | Error message ->
       assert_true "agy not-installed explicit"
         (contains message "not installed"));
  (match
     Web_panel.dispatch_external ~backend:"nope" ~model:None
       ~cwd:(Some repo) ~prompt:"hi" ~kind:"create" ()
   with
   | Ok _ -> failwith "unknown backend must error"
   | Error message ->
       assert_true "unknown backend explicit"
         (contains message "unknown CLI backend"));
  (match
     Web_panel.dispatch_external ~backend:"codex" ~model:None
       ~cwd:(Some "/nonexistent-dir-xyz") ~prompt:"hi"
       ~kind:"create" ()
   with
   | Ok _ -> failwith "bad cwd must error"
   | Error message ->
       assert_true "bad cwd explicit" (contains message "cwd"));
  (* failing CLI: status failed, stderr in board/inbox *)
  (match
     Web_panel.dispatch_external ~backend:"claude"
       ~model:None ~cwd:(Some repo) ~prompt:"boom"
       ~kind:"create" ()
   with
   | Error message -> failwith ("claude dispatch: " ^ message)
   | Ok (thread_id, _) ->
       let done_, output =
         Web_panel.wait_external thread_id 30
       in
       assert_true "claude mock failed" (not done_);
       assert_true "claude exit+stderr surfaced"
         (contains output "exited with code 3"
         && contains output "mock-claude-err");
       (match Web_panel.external_status thread_id with
        | Some ("failed", _) -> ()
        | _ -> failwith "claude status failed");
       let _, body =
         http "GET" "/api/codex/orchestration/status" ()
       in
       assert_true "failure returned to board"
         (contains body {|"authorBackend":"claude"|}
         && contains body "mock-claude-err"));
  (* cxu-relay coordination: relay launcher wins over the
     bare binary when relay is on for that CLI *)
  let wrapper =
    write_exe "codex-launch"
      "#!/bin/sh\necho \"relay-wrapper args=$*\"\n"
  in
  let oc =
    open_out_bin
      (Filename.concat dir "cxu-relay-clients.json")
  in
  output_string oc
    (Printf.sprintf {|{"codex":{"wrapper":%S}}|} wrapper);
  close_out oc;
  (match
     Web_panel.dispatch_external ~backend:"codex"
       ~model:None ~cwd:(Some repo) ~prompt:"via relay"
       ~kind:"create" ()
   with
   | Error message -> failwith ("relay dispatch: " ^ message)
   | Ok (thread_id, _) ->
       let done_, output =
         Web_panel.wait_external thread_id 30
       in
       assert_true "relay wrapper used"
         (done_ && contains output "relay-wrapper"
         && contains output "exec via relay"));
  Sys.remove (Filename.concat dir "cxu-relay-clients.json");
  (* group member on an external CLI: reply in timeline *)
  let status, _ =
    http "POST" "/api/codex/command-center/group/members"
      ~body:
        (Printf.sprintf
           {|{"threadId":"","name":"乙","cwd":%S,"model":"m1","cliBackend":"codex"}|}
           repo)
      ()
  in
  assert_true "group add external member" (status = 200);
  let status, body =
    http "POST" "/api/codex/command-center/group/messages"
      ~body:{|{"text":"@乙 干活"}|} ()
  in
  assert_true "group external message accepted" (status = 200);
  (* deliveries: creation seeds one queued entry per
     recipient in the original shape *)
  assert_true "group message deliveries seeded queued"
    (contains body {|"deliveries":[{|}
    && contains body {|"memberId":|}
    && contains body {|"status":"queued"|}
    && contains body {|"turnId":null|}
    && contains body {|"error":null|});
  let rec poll_group attempts =
    let _, body =
      http "GET" "/api/codex/command-center/group" ()
    in
    if
      contains body "mock-codex"
      && not (contains body {|"status":"running"|})
      && not (contains body {|"status":"queued"|})
    then body
    else if attempts <= 0 then
      failwith ("group external reply missing: " ^ body)
    else begin
      Thread.delay 0.2;
      poll_group (attempts - 1)
    end
  in
  let body = poll_group 50 in
  assert_true "group delivery completed with turnId"
    (contains body {|"deliveries":[{|}
    && contains body {|"status":"completed"|}
    && contains body {|"turnId":"ext-codex|});
  (* group member on an uninstalled CLI: explicit in
     timeline, not silent *)
  let status, _ =
    http "POST" "/api/codex/command-center/group/members"
      ~body:
        (Printf.sprintf
           {|{"threadId":"ext-agy-1","name":"丙","cwd":%S,"model":"","cliBackend":"agy"}|}
           repo)
      ()
  in
  assert_true "group add uninstalled member" (status = 200);
  let status, _ =
    http "POST" "/api/codex/command-center/group/messages"
      ~body:{|{"text":"@丙 干活"}|} ()
  in
  assert_true "group uninstalled message accepted"
    (status = 200);
  let rec poll_group_error attempts =
    let _, body =
      http "GET" "/api/codex/command-center/group" ()
    in
    if
      contains body "not installed"
      && contains body {|"status":"failed"|}
      && not (contains body {|"status":"running"|})
      && not (contains body {|"status":"queued"|})
    then body
    else if attempts <= 0 then
      failwith ("group uninstalled error missing: " ^ body)
    else begin
      Thread.delay 0.2;
      poll_group_error (attempts - 1)
    end
  in
  let body = poll_group_error 50 in
  assert_true "group delivery failed with error text"
    (contains body {|"deliveries":[{|}
    && contains body {|"status":"failed"|}
    && contains body {|"error":"|}
    && contains body "not installed");
  (* setting-assistant actions dispatch to external CLIs *)
  let action text =
    Json.to_string
      (Web_api.execute_assistant_action dispatch (parse text))
  in
  let body =
    action
      (Printf.sprintf
         {|{"action":"create_thread","cliBackend":"codex","model":"m1","cwd":%S,"prompt":"assistant job"}|}
         repo)
  in
  assert_true "assistant create_thread codex ok"
    (contains body {|"status":"ok"|} && contains body "thread=ext-codex");
  let body =
    action
      (Printf.sprintf
         {|{"action":"race_threads","prompt":"race job","timeoutSec":30,"candidates":[{"cliBackend":"codex","cwd":%S},{"cliBackend":"agy","cwd":%S}]}|}
         repo repo)
  in
  assert_true "assistant race codex completes, agy explicit"
    (contains body "completed thread=ext-codex"
    && contains body "failed:"
    && contains body "not installed");
  let body =
    action
      (Printf.sprintf
         {|{"action":"split_threads","timeoutSec":30,"parts":[{"cliBackend":"codex","cwd":%S,"prompt":"part one"}]}|}
         repo)
  in
  assert_true "assistant split codex completes"
    (contains body "completed thread=ext-codex"
    && contains body "part one");
  (* read/send on the external thread from create *)
  let _, status_body =
    http "GET" "/api/codex/orchestration/status" ()
  in
  assert_true "assistant dispatch in orchestration"
    (contains status_body "ext-codex");
  (* --- Command Center section 3: schedule_task /
     cancel_schedule / chain_threads / open_preview /
     cancel_watch (original settingAssistant contract) --- *)
  let prompts_sent = ref [] in
  let session_counter = ref 0 in
  let messages_by_session = Hashtbl.create 8 in
  let assistant_msg id text =
    parse
      (Printf.sprintf
         {|{"id":%S,"type":"assistant","content":[{"type":"text","text":%S}],"time":{"created":1700000001000,"completed":1700000002000}}|}
         id text)
  in
  let user_msg id text =
    parse
      (Printf.sprintf {|{"id":%S,"type":"user","text":%S}|} id text)
  in
  Hashtbl.replace messages_by_session "ses_a"
    [ user_msg "msg_u1" "first"; assistant_msg "msg_a1" "upstream v1" ];
  Hashtbl.replace messages_by_session "ses_b" [];
  Hashtbl.replace messages_by_session "ses_c"
    [ user_msg "msg_uc" "task"; assistant_msg "msg_c1" "stopped here" ];
  let dispatch2 ~method_ ~path ~query:_ ~body =
    let json text =
      match Json.parse text with
      | Ok json -> json
      | Error _ -> Json.Null
    in
    match (method_, path) with
    | "POST", "/api/session" ->
        incr session_counter;
        Some
          ( 200,
            json
              (Printf.sprintf
                 {|{"data":{"id":"ses_new%d","title":null,"location":{"directory":"/tmp"}}}|}
                 !session_counter) )
    | "GET", "/api/model" -> Some (200, json {|{"data":[]}|})
    | _ -> (
        let prefix = "/api/session/" in
        if
          String.length path > String.length prefix
          && String.sub path 0 (String.length prefix) = prefix
        then
          let rest =
            String.sub path (String.length prefix)
              (String.length path - String.length prefix)
          in
          match String.split_on_char '/' rest with
          | [ session_id; "prompt" ] when method_ = "POST" ->
              prompts_sent := (session_id, body) :: !prompts_sent;
              Some (200, json {|{"data":{}}|})
          | [ session_id; "message" ] when method_ = "GET" ->
              let messages =
                Option.value
                  (Hashtbl.find_opt messages_by_session session_id)
                  ~default:
                    [ assistant_msg "msg_new" "scheduled done" ]
              in
              Some
                ( 200,
                  Json.Object
                    [ ("data", Json.Array messages);
                      ( "cursor",
                        Json.Object [ ("next", Json.Null) ] ) ] )
          | [ session_id ] when method_ = "GET" ->
              if Hashtbl.mem messages_by_session session_id then
                Some
                  ( 200,
                    json
                      (Printf.sprintf
                         {|{"data":{"id":%S,"model":{"providerID":"relay1","id":"m1"},"location":{"directory":"/tmp"}}}|}
                         session_id) )
              else Some (404, json {|{"error":"not found"}|})
          | _ -> Some (404, json {|{"error":"not found"}|})
        else Some (404, json {|{"error":"not found"}|}))
  in
  let act text =
    Json.to_string
      (Web_api.execute_assistant_action dispatch2 (parse text))
  in
  let wait_until label predicate =
    let deadline = Unix.gettimeofday () +. 16. in
    let rec loop () =
      if predicate () then ()
      else if Unix.gettimeofday () > deadline then
        failwith ("timeout waiting: " ^ label)
      else begin
        Thread.delay 0.2;
        loop ()
      end
    in
    loop ()
  in
  assert_true "iso Z parse"
    (Web_api.parse_iso_ms "2027-01-01T12:00:00Z"
     = Some 1798804800000.);
  assert_true "iso offset parse"
    (Web_api.parse_iso_ms "2027-01-01T20:00:00+08:00"
     = Some 1798804800000.);
  assert_true "iso garbage rejected"
    (Web_api.parse_iso_ms "tomorrow" = None);
  (match Web_api.cron_next "* * * * *" (Unix.gettimeofday ()) with
   | Ok epoch ->
       assert_true "cron every minute soon"
         (epoch > Unix.gettimeofday ()
          && epoch <= Unix.gettimeofday () +. 120.)
   | Error message -> failwith ("cron every minute: " ^ message));
  (match Web_api.cron_next "0 9 * * MON" (Unix.gettimeofday ()) with
   | Ok epoch ->
       let tm = Unix.localtime epoch in
       assert_true "cron weekday name + hour"
         (tm.Unix.tm_wday = 1 && tm.Unix.tm_hour = 9
          && tm.Unix.tm_min = 0)
   | Error message -> failwith ("cron MON: " ^ message));
  assert_true "cron impossible rejected"
    (match Web_api.cron_next "0 0 31 2 *" (Unix.gettimeofday ()) with
     | Error _ -> true
     | Ok _ -> false);
  Web_api.conn_closed state;
  (* open_preview: no live client is an explicit error,
     never a fake ok; with a client the original
     thread/settingAssistant/openPreview envelope goes out *)
  let result = act {|{"action":"open_preview","path":"/tmp/report.md"}|} in
  assert_true "open_preview no client errors"
    (contains result {|"status":"error"|}
    && contains result "no live web client");
  let preview_state = Web_api.make_conn_state () in
  let envelopes = ref [] in
  Web_api.handle_ws_message dispatch2 preview_state
    ~send:(fun envelope ->
      envelopes := Json.to_string envelope :: !envelopes)
    {|{"type":"ping"}|};
  let result = act {|{"action":"open_preview","path":"/tmp/report.md"}|} in
  assert_true "open_preview ok with client"
    (contains result {|"status":"ok"|}
    && contains result "/tmp/report.md");
  assert_true "open_preview envelope pushed"
    (List.exists
       (fun envelope ->
         contains envelope "thread/settingAssistant/openPreview"
         && contains envelope "/tmp/report.md")
       !envelopes);
  let result = act {|{"action":"open_preview","path":"/tmp/x.txt"}|} in
  assert_true "open_preview rejects txt"
    (contains result "unsupported preview format");
  Web_api.conn_closed preview_state;
  let result = act {|{"action":"open_preview","path":"/tmp/report.pdf"}|} in
  assert_true "open_preview after disconnect errors"
    (contains result "no live web client");
  (* schedule_task validation (original spellings + limits) *)
  let result =
    act {|{"action":"schedule_task","name":"x","prompt":"p","everySec":30}|}
  in
  assert_true "schedule everySec floor"
    (contains result "everySec must be at least 60");
  let result =
    act {|{"action":"schedule_task","name":"x","prompt":"p","cron":"99 * * * *"}|}
  in
  assert_true "schedule cron validated"
    (contains result {|"status":"error"|});
  let result =
    act
      {|{"action":"schedule_task","name":"x","prompt":"p","cron":"0 9 * * *","timezone":"Asia/Shanghai"}|}
  in
  assert_true "schedule timezone explicit"
    (contains result "not supported yet");
  let result =
    act
      {|{"action":"schedule_task","name":"x","prompt":"p","everySec":3600,"route":{"cliBackend":"codex","providerId":"r","model":"m"}}|}
  in
  assert_true "schedule external route rejected"
    (contains result "no execution path");
  (* schedule_task one-shot fires for real: fresh session,
     prompt delivered, run history + lastStatus persisted *)
  let result =
    act
      {|{"action":"schedule_task","name":"remind","prompt":"do the thing","delaySeconds":1}|}
  in
  assert_true "schedule created"
    (contains result "scheduleTask=schedule-"
    && contains result "nextRunAt=");
  let store_path = Filename.concat dir "command-schedules.json" in
  assert_true "schedule persisted"
    (Sys.file_exists store_path
    && contains
         (let ic = open_in_bin store_path in
          let text = really_input_string ic (in_channel_length ic) in
          close_in ic;
          text)
         "do the thing");
  wait_until "schedule fired prompt"
    (fun () ->
      List.exists
        (fun (_session, body) -> contains body "do the thing")
        !prompts_sent);
  wait_until "schedule run recorded"
    (fun () ->
      let ic = open_in_bin store_path in
      let text = really_input_string ic (in_channel_length ic) in
      close_in ic;
      contains text {|"runCount":1|}
      && contains text {|"lastStatus":"success"|});
  (* cron schedule + cancel_schedule both detail forms *)
  let result =
    act
      {|{"action":"schedule_task","name":"daily","prompt":"daily job","cron":"0 9 * * *"}|}
  in
  assert_true "cron schedule created" (contains result "scheduleTask=");
  let cron_id =
    let marker = "scheduleTask=" in
    let start =
      let rec find index =
        if String.sub result index (String.length marker) = marker
        then index + String.length marker
        else find (index + 1)
      in
      find 0
    in
    let stop =
      let rec find index =
        if result.[index] = ' ' || result.[index] = '"' then index
        else find (index + 1)
      in
      find start
    in
    String.sub result start (stop - start)
  in
  let result =
    act
      (Printf.sprintf {|{"action":"cancel_schedule","taskId":%S}|}
         cron_id)
  in
  assert_true "cancel_schedule ok"
    (contains result ("schedule cancelled: " ^ cron_id));
  let result =
    act
      (Printf.sprintf {|{"action":"cancel_schedule","taskId":%S}|}
         cron_id)
  in
  assert_true "cancel_schedule not found detail"
    (contains result ("schedule not found: " ^ cron_id)
    && contains result {|"status":"ok"|});
  (* chain_threads: baseline first, new completed turn on
     the source delivers templated output to the target *)
  let result =
    act
      {|{"action":"chain_threads","fromThreadId":"ses_a","toThreadId":"ses_b","promptTemplate":"continue: {output}","intervalSec":10}|}
  in
  assert_true "chain created"
    (contains result "chain ses_a -> ses_b");
  Thread.delay 0.5;
  assert_true "chain does not fire on stale output"
    (not
       (List.exists
          (fun (session, _body) -> session = "ses_b")
          !prompts_sent));
  Hashtbl.replace messages_by_session "ses_a"
    [ user_msg "msg_u1" "first"; assistant_msg "msg_a1" "upstream v1";
      user_msg "msg_u2" "second";
      assistant_msg "msg_a2" "upstream v2 result" ];
  wait_until "chain delivered"
    (fun () ->
      List.exists
        (fun (session, body) ->
          session = "ses_b"
          && contains body "continue: upstream v2 result")
        !prompts_sent);
  (* cancel_watch: live watch cancelled, then no-active form *)
  let result =
    act
      {|{"action":"watch_thread","threadId":"ses_c","intervalSec":30,"maxChecks":5}|}
  in
  assert_true "watch created" (contains result "thread=ses_c every=30s");
  let result = act {|{"action":"cancel_watch","threadId":"ses_c"}|} in
  assert_true "cancel_watch ok"
    (contains result "watch cancelled for ses_c");
  let result = act {|{"action":"cancel_watch","threadId":"ses_c"}|} in
  assert_true "cancel_watch no active"
    (contains result "no active watch for ses_c"
    && contains result {|"status":"ok"|});
  (* watch nudge + stall stop, driven tick by tick *)
  let watch =
    Web_api.start_nudge_watch dispatch2 ~thread_id:"ses_c"
      ~interval_sec:(Some 30) ~prompt:None ~max_checks:(Some 20)
  in
  Web_api.watch_tick dispatch2 watch;
  assert_true "watch nudges idle thread"
    (List.exists
       (fun (session, body) ->
         session = "ses_c" && contains body "继续完成未完成的任务")
       !prompts_sent);
  Web_api.watch_tick dispatch2 watch;
  Web_api.watch_tick dispatch2 watch;
  let result = act {|{"action":"cancel_watch","threadId":"ses_c"}|} in
  assert_true "watch stalled and stopped itself"
    (contains result "no active watch for ses_c");
  (* list_tasks surfaces schedules + watches *)
  let result = act {|{"action":"list_tasks"}|} in
  assert_true "list_tasks schedules section"
    (contains result "schedules:" && contains result "remind");
  (* --- 节4: attachment upload route --- *)
  assert_true "attachments upload is cxu path"
    (Web_api.is_cxu_http_path ~method_:"POST"
       ~path:"/api/attachments/upload");
  let boundary = "----testboundary42" in
  let upload_body =
    "--" ^ boundary
    ^ "\r\nContent-Disposition: form-data; name=\"file\"; \
       filename=\"clipboard.png\"\r\nContent-Type: \
       image/png\r\n\r\nPNGDATA\r\n--"
    ^ boundary ^ "--\r\n"
  in
  let status, body =
    match
      Web_api.handle_http dispatch
        ~headers:
          [ ( "content-type",
              "multipart/form-data; boundary=" ^ boundary ) ]
        ~method_:"POST" ~path:"/api/attachments/upload"
        ~query:[] ~body:upload_body
    with
    | Some (status, json) -> (status, Json.to_string json)
    | None -> failwith "upload route missing"
  in
  assert_true "upload route 200 with path"
    (status = 200 && contains body "cxu-web-uploads"
    && contains body "clipboard.png"
    && contains body {|"mediaType":"image/png"|});

  (* --- 节4: permission preset mapping on turn/start --- *)
  calls := [];
  let preset_state = Web_api.make_conn_state () in
  let _ =
    rpc_ok "turn preset" preset_state "turn/start"
      (parse
         {|{"threadId":"ses_1","approvalPolicy":"on-request","sandboxPolicy":{"type":"workspaceWrite","writableRoots":["/tmp"]},"input":[{"type":"text","text":"hi"}]}|})
  in
  assert_true "workspaceAsk preset PATCHes session rules"
    (List.exists
       (fun (method_, path, body) ->
         method_ = "PATCH" && path = "/api/session/ses_1"
         && contains body {|"action":"shell"|}
         && contains body {|"effect":"ask"|})
       !calls);
  (* same preset again: no second PATCH *)
  calls := [];
  let _ =
    rpc_ok "turn preset again" preset_state "turn/start"
      (parse
         {|{"threadId":"ses_1","approvalPolicy":"on-request","sandboxPolicy":{"type":"workspaceWrite"},"input":[{"type":"text","text":"hi2"}]}|})
  in
  assert_true "unchanged preset does not re-PATCH"
    (not
       (List.exists
          (fun (method_, _, _) -> method_ = "PATCH")
          !calls));
  (* dangerBypass switch PATCHes allow rules *)
  calls := [];
  let _ =
    rpc_ok "turn bypass" preset_state "turn/start"
      (parse
         {|{"threadId":"ses_1","approvalPolicy":"never","sandboxPolicy":{"type":"dangerFullAccess"},"input":[{"type":"text","text":"hi3"}]}|})
  in
  assert_true "dangerBypass preset PATCHes allow rules"
    (List.exists
       (fun (method_, path, body) ->
         method_ = "PATCH" && path = "/api/session/ses_1"
         && contains body {|"effect":"allow"|})
       !calls);

  (* --- 节4: permission.asked -> approval card -> reply --- *)
  let perm_state = Web_api.make_conn_state () in
  let envelopes =
    Web_api.translate_event perm_state
      (parse
         {|{"type":"permission.asked","data":{"id":"per_1","sessionID":"ses_1","action":"shell","resources":["rm -rf build"],"message":"run shell"}}|})
  in
  let card = Json.to_string (Json.Array envelopes) in
  assert_true "ask projects to serverRequest card"
    (contains card {|"type":"codex.serverRequest"|}
    && contains card "item/commandExecution/requestApproval"
    && contains card "rm -rf build"
    && contains card {|"threadId":"ses_1"|});
  calls := [];
  let sent = ref [] in
  Web_api.handle_ws_message dispatch perm_state
    ~send:(fun e -> sent := e :: !sent)
    {|{"type":"serverResponse","requestId":"per_1","result":{"decision":"accept"}}|};
  assert_true "accept replies once to ococ route"
    (List.exists
       (fun (method_, path, body) ->
         method_ = "POST"
         && path = "/api/session/ses_1/permission/per_1/reply"
         && contains body {|"decision":"once"|})
       !calls);
  (* decline -> reject with feedback; edit ask is fileChange *)
  let envelopes =
    Web_api.translate_event perm_state
      (parse
         {|{"type":"permission.asked","data":{"id":"per_2","sessionID":"ses_1","action":"edit","resources":["/tmp/a.txt"]}}|})
  in
  assert_true "edit ask is fileChange card"
    (contains (Json.to_string (Json.Array envelopes))
       "item/fileChange/requestApproval");
  calls := [];
  Web_api.handle_ws_message dispatch perm_state
    ~send:(fun e -> sent := e :: !sent)
    {|{"type":"serverResponse","requestId":"per_2","result":{"decision":"decline"}}|};
  assert_true "decline replies reject"
    (List.exists
       (fun (_, path, body) ->
         path = "/api/session/ses_1/permission/per_2/reply"
         && contains body {|"decision":"reject"|})
       !calls);
  (* acceptForSession -> always; unknown id resolves via
     the host pending list (reconnect case) *)
  calls := [];
  Web_api.handle_ws_message dispatch perm_state
    ~send:(fun e -> sent := e :: !sent)
    {|{"type":"serverResponse","requestId":"per_9","result":{"decision":"acceptForSession"}}|};
  assert_true "acceptForSession replies always via list lookup"
    (List.exists
       (fun (_, path, body) ->
         path = "/api/session/ses_1/permission/per_9/reply"
         && contains body {|"decision":"always"|})
       !calls);
  (* replied event clears the card *)
  let envelopes =
    Web_api.translate_event perm_state
      (parse
         {|{"type":"permission.replied","data":{"sessionID":"ses_1","requestID":"per_1","reply":"once"}}|})
  in
  assert_true "replied projects to serverRequest/resolved"
    (contains (Json.to_string (Json.Array envelopes))
       "serverRequest/resolved");
  print_endline "test_cxu_web_api ok"
