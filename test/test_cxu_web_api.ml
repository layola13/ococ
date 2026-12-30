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
            {|{"location":{"directory":"/tmp"},"data":[{"id":"iceman","providerID":"opencode","name":"Iceman"}]}|} )
  | "POST", "/api/session" ->
      Some
        ( 200,
          json
            {|{"data":{"id":"ses_1","title":null,"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":"/tmp"}}}|} )
  | "GET", "/api/session" ->
      Some
        ( 200,
          json
            {|{"data":[{"id":"ses_1","title":"hi","time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":"/tmp"}}],"cursor":{"next":null}}|} )
  | "GET", "/api/session/ses_1" ->
      Some
        ( 200,
          json
            {|{"data":{"id":"ses_1","title":"hi","time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":"/tmp"}}}|} )
  | "GET", "/api/session/ses_1/message" ->
      Some
        ( 200,
          json
            {|{"data":[{"id":"msg_1","type":"user","text":"hello","time":{"created":1700000000000}},{"id":"msg_2","type":"assistant","content":[{"type":"text","text":"world"},{"type":"tool","id":"t1","name":"bash","state":{"status":"completed","input":{"command":"ls"},"content":[{"type":"text","text":"out"}]}}],"time":{"created":1700000001000}}],"cursor":{"next":null}}|} )
  | "POST", "/api/session/ses_1/prompt" ->
      Some (200, json {|{"data":{"id":"x","type":"user"}}|})
  | "POST", "/api/session/ses_1/model" -> Some (204, Json.Null)
  | "POST", "/api/session/ses_1/interrupt" -> Some (204, Json.Null)
  | "PATCH", "/api/session/ses_1" -> Some (204, Json.Null)
  | "DELETE", "/api/session/ses_1" -> Some (204, Json.Null)
  | "POST", "/api/session/ses_1/compact" -> Some (204, Json.Null)
  | "GET", "/api/config" -> Some (200, json {|{"data":[]}|})
  | _ -> None

let rpc_ok name state method_ params =
  match Cxu_web_api.rpc dispatch state ~method_ ~params with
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
    (Cxu_web_api.credential_ok
       ~headers:[ ("x-codex-ui-token", "test-token-1234567890") ]
       ~query:[]);
  assert_true "cookie credential"
    (Cxu_web_api.credential_ok
       ~headers:
         [ ("cookie", "other=1; cxu_web_token=test-token-1234567890") ]
       ~query:[]);
  assert_true "no credential rejected"
    (not (Cxu_web_api.credential_ok ~headers:[] ~query:[]));
  assert_true "wrong credential rejected"
    (not
       (Cxu_web_api.credential_ok
          ~headers:[ ("x-codex-ui-token", "nope-nope-nope-nope") ]
          ~query:[]));

  (* asset candidates prefer cxu plugin, fallback cxu-web *)
  Unix.putenv "CXU_WEB_ASSET" "";
  let candidates = Cxu_web.asset_candidates () in
  assert_true "asset candidate order"
    (match candidates with
     | first :: second :: _ ->
         contains first "plugins/cxu/web/assets/index.html"
         && contains second "plugins/cxu-web/assets/index.html"
     | _ -> false);

  (* boot HTTP *)
  let http method_ path ?(query = []) ?(body = "") () =
    match
      Cxu_web_api.handle_http dispatch ~method_ ~path ~query ~body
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
       (Cxu_web_api.is_cxu_http_path ~method_:"POST"
          ~path:"/api/session"));
  assert_true "session GET is cxu when credentialed"
    (Cxu_web_api.is_cxu_http_path ~method_:"GET" ~path:"/api/session");

  (* RPC *)
  let state = Cxu_web_api.make_conn_state () in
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
  let result =
    rpc_ok "thread/list" state "thread/list" (parse {|{"limit":10}|})
  in
  assert_true "thread list"
    (contains (Json.to_string result) "ses_1");
  (match
     Cxu_web_api.rpc dispatch state ~method_:"nope/method"
       ~params:(parse "{}")
   with
   | Error message ->
       assert_true "unknown rpc explicit error"
         (contains message "unsupported cxu rpc method")
   | Ok _ -> failwith "unknown rpc must error");

  (* WS envelope *)
  let sent = ref [] in
  let send envelope = sent := Json.to_string envelope :: !sent in
  Cxu_web_api.handle_ws_message dispatch state ~send
    {|{"type":"rpc","id":"ui-1","method":"account/read","params":{}}|};
  assert_true "rpc.result envelope"
    (List.exists (fun t -> contains t "rpc.result") !sent);
  Cxu_web_api.handle_ws_message dispatch state ~send
    {|{"type":"provider.activate","id":"ui-2","providerId":"relay1","groupId":"g1","model":"m1"}|};
  assert_true "provider.activated"
    (List.exists (fun t -> contains t "provider.activated") !sent);
  Cxu_web_api.handle_ws_message dispatch state ~send
    {|{"type":"heartbeat.ping","id":7,"sentAt":1}|};
  assert_true "heartbeat pong"
    (List.exists (fun t -> contains t "heartbeat.pong") !sent);

  (* event translation *)
  let event text = parse text in
  let notes =
    Cxu_web_api.translate_event state
      (event
         {|{"type":"session.execution.started","data":{"sessionID":"ses_1"}}|})
  in
  assert_true "turn/started"
    (List.exists
       (fun n -> contains (Json.to_string n) "turn/started")
       notes);
  let notes =
    Cxu_web_api.translate_event state
      (event
         {|{"type":"session.text.delta","data":{"sessionID":"ses_1","assistantMessageID":"msg_2","ordinal":0,"delta":"wor"}}|})
  in
  assert_true "agentMessage delta"
    (List.exists
       (fun n ->
         contains (Json.to_string n) "item/agentMessage/delta")
       notes);
  let notes =
    Cxu_web_api.translate_event state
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
    Cxu_web_api.translate_event state
      (event
         {|{"type":"session.execution.succeeded","data":{"sessionID":"ses_1"}}|})
  in
  assert_true "turn completed with completedAt"
    (List.exists
       (fun n ->
         let t = Json.to_string n in
         contains t "turn/completed" && contains t "completedAt")
       notes);
  print_endline "test_cxu_web_api ok"
