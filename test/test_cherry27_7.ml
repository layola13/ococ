open Ocaml_opencode_lib

(* Cherry 2.7 #7 red probe: ACP fix pack + MCP polling/recovery.
   Each item prints PASS/FAIL and the probe exits 1 while any fail,
   so a pre-fix run itemizes the gaps instead of stopping at one. *)

let failures = ref 0

let probe name condition =
  if condition then Printf.printf "PASS %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let parse text =
  match Json.parse text with
  | Ok value -> value
  | Error e -> failwith (Json.error_to_string e)

let field name json = Json.find name json
let str_field name json = Option.bind (field name json) Json.as_string

let write_temp suffix text =
  let path = Filename.temp_file "cherry27-7-" suffix in
  let oc = open_out path in
  output_string oc text;
  close_out oc;
  path

let () =
  (* --- ACP slash-command argument whitespace (#69012) --- *)
  (match
     Acp.prepare_prompt
       [ parse {|{"type":"text","text":"/compact  keep   spacing\tand\nlines"}|} ]
   with
   | Ok prepared ->
       probe "acp slash args verbatim"
         (prepared.Acp.slash
          = Some ("compact", "keep   spacing\tand\nlines"))
   | Error _ -> probe "acp slash args verbatim" false);
  (match
     Acp.prepare_prompt
       [ parse {|{"type":"text","text":"/compact\n  indented  args"}|} ]
   with
   | Ok prepared ->
       probe "acp slash newline separator"
         (prepared.Acp.slash = Some ("compact", "  indented  args"))
   | Error _ -> probe "acp slash newline separator" false);

  (* --- ACP user-only image/resource blocks dropped --- *)
  (match
     Acp.prepare_prompt
       [
         parse {|{"type":"text","text":"hi"}|};
         parse
           {|{"type":"image","mimeType":"image/png","data":"AAAA","annotations":{"audience":["user"]}}|};
         parse
           {|{"type":"resource","annotations":{"audience":["user"]},"resource":{"uri":"file:///tmp/x.txt","text":"secret"}}|};
       ]
   with
   | Ok prepared ->
       probe "acp user-only blocks dropped"
         (prepared.Acp.text = "hi" && prepared.Acp.files = [])
   | Error _ -> probe "acp user-only blocks dropped" false);

  (* --- ACP unique id per assistant text part (replay, #76172) --- *)
  let message =
    Message.Assistant
      {
        base = Message.base ~id:"msg_1" ();
        agent = "build";
        model =
          {
            Message.providerID = "prov";
            id = "model";
            variant = None;
          };
        credentialID = None;
        content =
          [
            Message.Text { text = "first"; native = None };
            Message.Reasoning
              {
                text = "think";
                native = None;
                time_created = None;
                time_completed = None;
              };
            Message.Text { text = "second"; native = None };
          ];
        snapshot = None;
        finish = Some "stop";
        rawFinish = None;
        native = None;
        cost = None;
        tokens = None;
        error = None;
        retry = None;
        time_first_token = None;
        time_streamed = None;
        time_completed = None;
      }
  in
  let updates = Acp.replay_updates ~cwd:"/tmp" message in
  let text_ids =
    List.filter_map
      (fun update ->
        if str_field "sessionUpdate" update = Some "agent_message_chunk"
        then str_field "messageId" update
        else None)
      updates
  in
  probe "acp replay text part ids unique"
    (match text_ids with [ a; b ] -> a <> b | _ -> false);

  (* --- ACP legacy modes + pinned default variant (#68550/#71015) --- *)
  let catalog : Acp.catalog =
    {
      Acp.empty_catalog with
      models =
        [
          {
            Acp.provider_id = "prov";
            provider_name = "Prov";
            model_id = "model";
            model_name = "Model";
            variants = [ "low"; "high" ];
          };
        ];
      modes =
        [
          {
            Acp.mode_id = "build";
            mode_name = "Build";
            mode_description = Some "Build agent";
          };
          {
            Acp.mode_id = "plan";
            mode_name = "Plan";
            mode_description = None;
          };
        ];
      default_model = Some ("prov", "model");
      default_variant = Some "high";
      default_mode = Some "plan";
    }
  in
  let turn ~session_id:_ ~prompt:_ ~emit:_ =
    Ok (Acp.prompt_response ~terminal:Acp.Succeeded ())
  in
  let server =
    Acp.create_server ~turn ~catalog_for:(fun ~cwd:_ -> Ok catalog) ()
  in
  let responses =
    Acp.handle_line server
      {|{"jsonrpc":"2.0","id":1,"method":"session/new","params":{"cwd":"/tmp","mcpServers":[]}}|}
  in
  let result =
    match responses with
    | response :: _ -> Option.get (field "result" response)
    | [] -> failwith "session/new no response"
  in
  (match field "modes" result with
   | Some modes ->
       probe "acp legacy modes current"
         (str_field "currentModeId" modes = Some "plan");
       probe "acp legacy modes available"
         (match field "availableModes" modes with
          | Some (Json.Array [ build; plan ]) ->
              str_field "id" build = Some "build"
              && str_field "name" build = Some "Build"
              && str_field "description" build = Some "Build agent"
              && str_field "id" plan = Some "plan"
          | _ -> false)
   | None ->
       probe "acp legacy modes current" false;
       probe "acp legacy modes available" false);
  probe "acp pinned default variant reported"
    (match field "configOptions" result with
     | Some (Json.Array options) ->
         List.exists
           (fun option ->
             str_field "id" option = Some "effort"
             && str_field "currentValue" option = Some "high")
           options
     | _ -> false);

  (* --- ACP live part translation: unique ids + end events --- *)
  let translator = Acp.create_part_translator ~assistant_id:"msg_9" in
  let chunk_text update =
    match field "content" update with
    | Some content -> str_field "text" content
    | None -> None
  in
  let emitted =
    List.concat_map (Acp.translate_part_event translator)
      [
        Turn.Text_delta { id = "p1"; text = "hel"; native = None };
        Turn.Text_delta { id = "p2"; text = "other"; native = None };
        Turn.Text_end { id = "p1"; text = Some "hello"; native = None };
        Turn.Reasoning_end
          { id = "r1"; text = Some "thought"; native = None };
        Turn.Text_end { id = "p2"; text = Some "rewritten"; native = None };
      ]
  in
  probe "acp live end-event suffix + full + rewrite"
    (List.map chunk_text emitted
     = [ Some "hel"; Some "other"; Some "lo"; Some "thought" ]);
  probe "acp live text part ids unique"
    (match
       List.filter_map
         (fun update ->
           if str_field "sessionUpdate" update = Some "agent_message_chunk"
           then str_field "messageId" update
           else None)
         emitted
     with
     | [ a; b; c ] -> a = c && a <> b
     | _ -> false);

  (* --- ACP mcpServers register on attach, remove on close --- *)
  let mcp_calls = ref [] in
  let mcp_server =
    Acp.create_server ~turn ~catalog_for:(fun ~cwd:_ -> Ok catalog) ()
  in
  mcp_server.Acp.mcp_add <-
    Some
      (fun session_id servers ->
        mcp_calls :=
          ("add", session_id, List.length servers) :: !mcp_calls);
  mcp_server.Acp.mcp_remove <-
    Some
      (fun session_id servers ->
        mcp_calls :=
          ("remove", session_id, List.length servers) :: !mcp_calls);
  let mcp_responses =
    Acp.handle_line mcp_server
      {|{"jsonrpc":"2.0","id":1,"method":"session/new","params":{"cwd":"/tmp","mcpServers":[{"name":"fs","command":"mcp-fs","args":[],"env":[]},{"type":"http","name":"web","url":"http://127.0.0.1:9/mcp","headers":[]}]}}|}
  in
  let mcp_session_id =
    match mcp_responses with
    | response :: _ ->
        Option.get (str_field "sessionId" (Option.get (field "result" response)))
    | [] -> failwith "mcp session/new no response"
  in
  ignore
    (Acp.handle_line mcp_server
       (Printf.sprintf
          {|{"jsonrpc":"2.0","id":2,"method":"session/close","params":{"sessionId":%S}}|}
          mcp_session_id));
  probe "acp mcp servers add then remove on close"
    (List.rev !mcp_calls
     = [ ("add", mcp_session_id, 2); ("remove", mcp_session_id, 2) ]);

  (* --- OAuth invalid_client refresh rejection (#76199) --- *)
  let credential =
    Credential.OAuth
      {
        method_id = "m";
        refresh = "refresh-token";
        access = "access-token";
        expires = 0;
        metadata = None;
      }
  in
  (match
     Oauth_refresh.refresh_via_endpoint ~url:"http://127.0.0.1/token"
       ~client_id:"cid"
       ~send:(fun _ ->
         Ok
           ( 400,
             {|{"error":"invalid_client","error_description":"registration gone"}|}
           ))
       ~now_ms:0 credential
   with
   | Error code ->
       probe "oauth invalid_client surfaces code" (code = "invalid_client");
       probe "oauth invalid_client signs out"
         (Mcp_remote.unauthorized_outcome ~has_refresh:true
            ~refresh_result:(Error code)
          = Mcp_remote.Sign_out_and_needs_auth)
   | Ok _ ->
       probe "oauth invalid_client surfaces code" false;
       probe "oauth invalid_client signs out" false);

  (* --- MCP stdio negotiation recovery (#70483): probe poisons the
     first process for initialize; a fresh process must be used. --- *)
  let dir = Filename.temp_file "cherry27-7-dir-" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let spawns = Filename.concat dir "spawns" in
  let stdio_script =
    write_temp ".py"
      (Printf.sprintf
         {|
import json, sys, os
spawns = %S
n = 0
if os.path.exists(spawns):
    n = len(open(spawns).readlines())
with open(spawns, "a") as f: f.write("spawn\n")
first = n == 0
def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n"); sys.stdout.flush()
for line in sys.stdin:
    line = line.strip()
    if not line: continue
    msg = json.loads(line)
    method, mid = msg.get("method"), msg.get("id")
    if method == "server/discover":
        send({"jsonrpc":"2.0","id":mid,"error":{"code":-32601,"message":"Method not found"}})
    elif method == "initialize":
        if first:
            send({"jsonrpc":"2.0","id":mid,"error":{"code":-32600,"message":"connection is serving the 2026-07-28 protocol; the initialize handshake is not accepted; the server supports 2026-07-28"}})
        else:
            send({"jsonrpc":"2.0","id":mid,"result":{
                "protocolVersion": msg["params"]["protocolVersion"],
                "capabilities": {"tools": {}},
                "serverInfo": {"name":"mock","version":"1.0"}}})
    elif method == "notifications/initialized":
        pass
    elif mid is not None:
        send({"jsonrpc":"2.0","id":mid,"error":{"code":-32601,"message":"Method not found"}})
|}
         spawns)
  in
  let local : Mcp.local =
    {
      command = [ "python3"; stdio_script ];
      cwd = None;
      environment = None;
      disabled = None;
      codemode = None;
      timeout = None;
      protocol = None;
      pool = None;
    }
  in
  (match
     Mcp.connect_local ~directory:"/tmp" ~name:"negotiate"
       ~global_timeout:None local
   with
   | Ok client ->
       probe "mcp stdio negotiation respawn" true;
       Mcp.close client
   | Error message ->
       Printf.printf "  negotiation error: %s\n%!" message;
       probe "mcp stdio negotiation respawn" false);

  probe "mcp delivery preference push over poll"
    (Mcp.delivery_mode [ "poll"; "push" ] = Some Mcp.Push
    && Mcp.delivery_mode [ "poll" ] = Some Mcp.Poll
    && Mcp.delivery_mode [ "webhook" ] = None);

  (* --- MCP polling fallback (#75813): poll-only event type on a
     127.0.0.1 remote server; first poll drops (503), then a batch
     with hasMore, then the tail. Cursor checkpoints at batch end. --- *)
  let poll_server =
    {|
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
state = {"polls": 0, "cursors": []}
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, code, body=b""):
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        self.reply(405)
    def do_DELETE(self):
        self.reply(200)
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        msg = json.loads(raw)
        method, mid = msg.get("method"), msg.get("id")
        def ok(result):
            self.reply(200, json.dumps({"jsonrpc":"2.0","id":mid,"result":result}).encode())
        if method == "server/discover":
            ok({"supportedVersions":["2026-07-28"],
                "capabilities":{"tools":{},"extensions":{"io.modelcontextprotocol/events":{}}},
                "_meta":{"io.modelcontextprotocol/serverInfo":{"name":"pollmock","version":"1.0"}}})
        elif method == "subscriptions/listen":
            ok({"resultType":"complete"})
        elif method == "events/list":
            ok({"events":[
                {"name":"thing.happened","delivery":["poll"],
                 "inputSchema":{"type":"object","properties":{}},
                 "payloadSchema":{"type":"object","properties":{"n":{"type":"number"}}}},
                {"name":"thing.webhook","delivery":["webhook"],
                 "inputSchema":{"type":"object","properties":{}},
                 "payloadSchema":{"type":"object","properties":{}}} ]})
        elif method == "events/poll":
            state["polls"] += 1
            state["cursors"].append(msg["params"].get("cursor"))
            n = state["polls"]
            if n == 1:
                self.reply(503, b"temporarily unavailable")
            elif n == 2:
                ok({"events":[
                      {"eventId":"e1","name":"thing.happened","timestamp":"2026-12-29T00:00:00Z","data":{"n":1}},
                      {"eventId":"e2","name":"thing.happened","timestamp":"2026-12-29T00:00:01Z","data":{"n":2}}],
                    "cursor":"c2","truncated":False,"hasMore":True,"nextPollMs":60000})
            elif n == 3:
                ok({"events":[
                      {"eventId":"e3","name":"thing.happened","timestamp":"2026-12-29T00:00:02Z","data":{"n":3}}],
                    "cursor":"c3","truncated":False,"hasMore":False,"nextPollMs":10})
            else:
                ok({"events":[],"cursor":"c3","truncated":False,"hasMore":False,"nextPollMs":10})
        elif method == "events/stream":
            self.reply(200, json.dumps({"jsonrpc":"2.0","id":mid,"error":{"code":-32023,"message":"no push"}}).encode())
        else:
            self.reply(200, json.dumps({"jsonrpc":"2.0","id":mid,"error":{"code":-32601,"message":"Method not found"}}).encode())
server = HTTPServer(("127.0.0.1", 0), H)
print(server.server_address[1], flush=True)
server.serve_forever()
|}
  in
  let poll_path = write_temp ".py" poll_server in
  let out_r, out_w = Unix.pipe () in
  let pid =
    Unix.create_process "python3" [| "python3"; poll_path |] Unix.stdin out_w
      Unix.stderr
  in
  Unix.close out_w;
  let ic = Unix.in_channel_of_descr out_r in
  let port = int_of_string (String.trim (input_line ic)) in
  let url = Printf.sprintf "http://127.0.0.1:%d/mcp" port in
  let remote : Mcp.remote =
    {
      url;
      headers = None;
      oauth = Mcp.Oauth_default;
      identity = None;
      disabled = None;
      codemode = None;
      timeout = None;
      protocol = None;
      pool = None;
    }
  in
  (match
     Mcp_remote.connect_remote ~directory:"/tmp" ~name:"pollmock"
       ~global_timeout:None remote
   with
   | Error error ->
       Printf.printf "  poll connect error: %s\n%!"
         (Mcp_remote.error_to_string error);
       probe "mcp polling fallback delivers" false
   | Ok client ->
       let seen = ref [] in
       let checkpoints = ref [] in
       let started = Unix.gettimeofday () in
       let outcome =
         Mcp_remote.events_stream ~timeout_ms:10_000 client
           ~name:"thing.happened" ~cursor:(Some "c0")
           ~on_message:(fun message ->
             (match message with
              | Mcp.Event_event { event_id; cursor; _ } ->
                  seen := (event_id, cursor) :: !seen
              | Mcp.Event_active { cursor; _ }
              | Mcp.Event_heartbeat { cursor } ->
                  checkpoints := cursor :: !checkpoints
              | Mcp.Event_error_message _ -> ());
             not
               (List.exists (fun (id, _) -> id = "e3") !seen
               && List.mem (Some "c3") !checkpoints))
           ()
       in
       let elapsed = Unix.gettimeofday () -. started in
       (match outcome with
        | Ok () -> ()
        | Error error ->
            Printf.printf "  poll outcome error: %s\n%!"
              (Mcp.event_stream_error_to_string error));
       probe "mcp polling fallback delivers"
         (List.rev_map fst !seen = [ "e1"; "e2"; "e3" ]);
       probe "mcp polling cursor checkpoint at batch end"
         (List.mem (Some "c2") !checkpoints
         && List.mem (Some "c3") !checkpoints
         && List.for_all (fun (_, cursor) -> cursor = None) !seen);
       probe "mcp polling hasMore drains without nextPoll wait"
         (elapsed < 20.0);
       (* webhook-only stays unsupported *)
       (match
          Mcp_remote.events_stream ~timeout_ms:5_000 client
            ~name:"thing.webhook" ~on_message:(fun _ -> true) ()
        with
        | Error (Mcp.Event_rejected { code = -32023; _ }) ->
            probe "mcp webhook-only rejected" true
        | _ -> probe "mcp webhook-only rejected" false);
       Mcp_remote.close client);
  (try Unix.kill pid Sys.sigterm with _ -> ());
  ignore (Unix.waitpid [] pid);


  (* --- MCP polling fallback on local stdio + pooled refresh --- *)
  let local_poll_script =
    write_temp ".py"
      {|
import json, sys
def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n"); sys.stdout.flush()
polls = 0
for line in sys.stdin:
    line = line.strip()
    if not line: continue
    msg = json.loads(line)
    method, mid = msg.get("method"), msg.get("id")
    if method == "server/discover":
        send({"jsonrpc":"2.0","id":mid,"result":{
            "supportedVersions":["2026-07-28"],
            "capabilities":{"tools":{},"extensions":{"io.modelcontextprotocol/events":{}}},
            "_meta":{"io.modelcontextprotocol/serverInfo":{"name":"lp","version":"1.0"}}}})
    elif method == "events/list":
        send({"jsonrpc":"2.0","id":mid,"result":{"events":[
            {"name":"tick","delivery":["poll"],
             "inputSchema":{"type":"object","properties":{}},
             "payloadSchema":{"type":"object","properties":{}}}]}})
    elif method == "events/poll":
        polls += 1
        if polls == 1:
            send({"jsonrpc":"2.0","id":mid,"result":{"events":[
                {"eventId":"l1","name":"tick","timestamp":"2026-12-29T00:00:00Z","data":{}}],
                "cursor":"lc1","truncated":False,"hasMore":False,"nextPollMs":10}})
        else:
            send({"jsonrpc":"2.0","id":mid,"error":{"code":-32023,"message":"gone"}})
    elif mid is not None:
        send({"jsonrpc":"2.0","id":mid,"error":{"code":-32601,"message":"Method not found"}})
|}
  in
  (match
     Mcp.connect_local ~directory:"/tmp" ~name:"localpoll"
       ~global_timeout:None
       { local with command = [ "python3"; local_poll_script ] }
   with
   | Error message ->
       Printf.printf "  local poll connect: %s\n%!" message;
       probe "mcp local polling fallback" false
   | Ok client ->
       let seen = ref [] in
       let outcome =
         Mcp.events_stream ~timeout_ms:10_000 client ~name:"tick"
           ~cursor:None
           ~on_message:(fun message ->
             (match message with
              | Mcp.Event_event { event_id; _ } -> seen := event_id :: !seen
              | _ -> ());
             true)
           ()
       in
       probe "mcp local polling fallback"
         (!seen = [ "l1" ]
         && (match outcome with
             | Error (Mcp.Event_rejected { code = -32023; _ }) -> true
             | _ -> false));
       Mcp.close client);

  (* pooled catalog refresh on reconnect (#76647) *)
  let tool_name_file = Filename.concat dir "tool-name" in
  let write_tool_name name =
    let oc = open_out tool_name_file in
    output_string oc name;
    close_out oc
  in
  write_tool_name "alpha";
  let pooled_script =
    write_temp ".py"
      (Printf.sprintf
         {|
import json, sys
tool_file = %S
def send(obj):
    sys.stdout.write(json.dumps(obj) + "\n"); sys.stdout.flush()
for line in sys.stdin:
    line = line.strip()
    if not line: continue
    msg = json.loads(line)
    method, mid = msg.get("method"), msg.get("id")
    if method == "server/discover":
        send({"jsonrpc":"2.0","id":mid,"result":{
            "supportedVersions":["2026-07-28"],
            "capabilities":{"tools":{}},
            "_meta":{"io.modelcontextprotocol/serverInfo":{"name":"pool","version":"1.0"}}}})
    elif method == "tools/list":
        name = open(tool_file).read().strip()
        send({"jsonrpc":"2.0","id":mid,"result":{"tools":[
            {"name":name,"inputSchema":{"type":"object","properties":{}}}]}})
    elif mid is not None:
        send({"jsonrpc":"2.0","id":mid,"error":{"code":-32601,"message":"Method not found"}})
|}
         tool_name_file)
  in
  let pooled_config : Mcp.config =
    {
      timeout = None;
      servers =
        [
          ( "pool",
            Mcp.Local
              {
                command = [ "python3"; pooled_script ];
                cwd = Some dir;
                environment = None;
                disabled = None;
                codemode = None;
                timeout = None;
                protocol = None;
                pool = Some true;
              } );
        ];
    }
  in
  let make_registry () =
    Mcp_wiring.create ~directory:dir ~version:"2.6.6"
      ~credentials:(Credential.create_store ()) pooled_config
  in
  let tool_names registry =
    List.map (fun (tool : Mcp.tool) -> tool.name) (Mcp_wiring.all_tools registry)
  in
  let registry_a = make_registry () in
  let registry_b = make_registry () in
  ignore (Mcp_wiring.connect_all registry_a);
  ignore (Mcp_wiring.connect_all registry_b);
  probe "mcp pooled initial catalog"
    (tool_names registry_a = [ "alpha" ] && tool_names registry_b = [ "alpha" ]);
  write_tool_name "beta";
  Mcp_wiring.close_all registry_b;
  ignore (Mcp_wiring.connect_all registry_b);
  probe "mcp pooled catalog refresh on reconnect"
    (tool_names registry_b = [ "beta" ] && tool_names registry_a = [ "beta" ]);
  Mcp_wiring.close_all registry_a;
  Mcp_wiring.close_all registry_b;

  if !failures > 0 then begin
    Printf.printf "test_cherry27_7: %d failing\n%!" !failures;
    exit 1
  end
  else print_endline "test_cherry27_7 ok"
