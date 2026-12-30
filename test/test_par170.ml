(* par170: mcp endpoint dual-serve vs original v2.5.1 (fresh
   HOME, Basic auth, 127.0.0.1 probes only; 154-case
   list/catalog/app/clientToken/lifecycle/name/location matrix
   with a real stdio server + 22 remote HTTP/401/403/env cases
   + 63 client-mcp/app-session/rich-catalog/init-failure cases
   + events/server-death round).
   Already matched: list/catalog shapes and ordering, add/
   connect/disconnect/remove lifecycle incl. replace, disabled,
   failing and startup-timeout servers, name segment edges,
   per-location registries, app/resource+app/call with a real
   session, remote needs_auth/403, env/codemode/pool/protocol,
   init-error/garbage/EOF servers, no mcp events on either
   side for add/connect/disconnect/remove.
   Diffs fixed:
   - client-mcp name decode order: a duplicate name query now
     answers 400 Expected string (Query) on token and client
     instead of the 403 gate / bare 400; the client socket
     path validates missing/duplicate/RegExp name after auth
     (when no ticket) and before origin/ticket/upgrade, like
     the original, instead of origin-first bare 403/400.
   - app/resource and app/call sessionID strings not starting
     with "ses" now answer the 400 Payload decode
     (Expected a string starting with "ses") before the
     apps-enabled gate; non-strings keep Expected Session.ID.
   - a local MCP server process that exits under a live
     connection now flips every holder still bound to that
     client to failed with "Connection closed: MCP server
     process exited" (pool slot dropped); ours kept reporting
     connected. Disconnect/reconnect/handshake exits are
     identity-checked so they keep their own paths.
   Cold list/catalog activation timing (original empty/pending
   until activation lands, ours full) and legacy Web bundle
   fidelity remain known gaps. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par170: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let dying_server =
  {|
import json, os, sys, threading
def die():
    os._exit(0)
for line in sys.stdin:
    line = line.strip()
    if not line: continue
    try: msg = json.loads(line)
    except: continue
    mid = msg.get("id"); method = msg.get("method", "")
    if mid is None: continue
    if method == "initialize":
        res = {"protocolVersion": (msg.get("params") or {}).get("protocolVersion", "2025-03-26"),
               "capabilities": {"tools": {}, "resources": {}, "prompts": {}},
               "serverInfo": {"name": "dying", "version": "1.0"}}
    elif method == "tools/list":
        res = {"tools": [{"name": "echo", "description": "e",
                          "inputSchema": {"type": "object"}}]}
        threading.Timer(0.5, die).start()
    elif method == "resources/list": res = {"resources": []}
    elif method == "resources/templates/list": res = {"resourceTemplates": []}
    elif method == "prompts/list": res = {"prompts": []}
    elif method == "ping": res = {}
    else:
        print(json.dumps({"jsonrpc": "2.0", "id": mid,
                          "error": {"code": -32601, "message": "nope"}}), flush=True)
        continue
    print(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}), flush=True)
|}

let () =
  let dir = Filename.temp_file "par170" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  let state = Server_gap.make_state ~directory:dir () in
  let call method_ path ?(body = "") () =
    match
      Http_server.parse_request
        (Printf.sprintf
           "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-type: \
            application/json\r\ncontent-length: %d\r\n\r\n%s"
           method_ path (String.length body) body)
    with
    | Ok request ->
        Http_server.handle ~handler:(Server_gap.handler state) request
    | Error message -> failwith message
  in
  (* token duplicate name: decode before the gate *)
  let response =
    call "POST" "/api/experimental/client-mcp/token?name=x&name=y"
      ~body:"{}" ()
  in
  check "token dup status" (response.status = 400);
  check "token dup wording"
    (contains response.body "Expected string"
    && contains response.body {|"kind":"Query"|});
  let response =
    call "POST" "/api/experimental/client-mcp/token?name=" ~body:"{}" ()
  in
  check "token empty status" (response.status = 400);
  check "token empty wording"
    (contains response.body
       "Expected a string matching the RegExp ^[a-zA-Z0-9_-]+$");
  (* query decode: name/ticket are scalars (protocol/groups/
     mcp.ts McpClientQuery), so bracket keys and plain+bracket
     mixes fail Expected string like a repeated key, on token
     and client alike; ticket only exists in the client schema,
     so a repeated ticket stays an ignored unknown key on
     token. Bracket-only name is not Missing key. *)
  List.iter
    (fun (label, method_, path) ->
      let response = call method_ path ~body:"{}" () in
      check (label ^ " status") (response.status = 400);
      check (label ^ " wording")
        (contains response.body "Expected string"
        && contains response.body {|"kind":"Query"|}
        && not (contains response.body "Missing key")))
    [
      ("token name[]", "POST", "/api/experimental/client-mcp/token?name[]=x");
      ( "token name[foo]",
        "POST",
        "/api/experimental/client-mcp/token?name[foo]=x" );
      ( "token name[a][b]",
        "POST",
        "/api/experimental/client-mcp/token?name[a][b]=x" );
      ( "token plain+bracket",
        "POST",
        "/api/experimental/client-mcp/token?name=demo&name[]=x" );
      ( "token pct bracket",
        "POST",
        "/api/experimental/client-mcp/token?name%5B%5D=x" );
      ("client name[]", "GET", "/api/experimental/client-mcp?name[]=x");
      ( "client plain+bracket",
        "GET",
        "/api/experimental/client-mcp?name=demo&name[]=x" );
      ( "client dup ticket",
        "GET",
        "/api/experimental/client-mcp?name=demo&ticket=a&ticket=b" );
      ( "client ticket[]",
        "GET",
        "/api/experimental/client-mcp?name=demo&ticket[]=a" );
      ( "client ticket plain+bracket",
        "GET",
        "/api/experimental/client-mcp?name=demo&ticket=a&ticket[]=b" );
    ];
  (* name decodes before ticket: bracket name beats dup ticket *)
  let response =
    call "GET" "/api/experimental/client-mcp?name[]=x&ticket=a&ticket=b" ()
  in
  check "client name before ticket"
    (response.status = 400 && contains response.body {|\"name\"|});
  (* ticket unknown on token: repeated ticket does not fail
     decode (the 403 gate answers instead, no ticket header) *)
  let response =
    call "POST" "/api/experimental/client-mcp/token?name=demo&ticket=a&ticket=b"
      ~body:"{}" ()
  in
  check "token dup ticket ignored" (response.status = 403);
  (* app sessionID prefix decode before the apps gate *)
  List.iter
    (fun (label, path, body) ->
      let response = call "POST" path ~body () in
      check (label ^ " status") (response.status = 400);
      check (label ^ " wording")
        (contains response.body "Expected a string starting with"
        && contains response.body {|"kind":"Payload"|}))
    [
      ( "app resource bad sess",
        "/api/experimental/mcp/zz/app/resource",
        {|{"sessionID":"xyz","uri":"ui://echo"}|} );
      ( "app call empty sess",
        "/api/experimental/mcp/zz/app/call",
        {|{"sessionID":"","name":"echo","arguments":{}}|} );
    ];
  let response =
    call "POST" "/api/experimental/mcp/zz/app/resource"
      ~body:{|{"sessionID":3,"uri":"ui://echo"}|} ()
  in
  check "app num sess status" (response.status = 400);
  check "app num sess wording"
    (contains response.body "Expected Session.ID");
  let response =
    call "POST" "/api/experimental/mcp/zz/app/resource"
      ~body:{|{"sessionID":"ses_00000000000000000000000000","uri":"ui://echo"}|}
      ()
  in
  check "app ses prefix passes decode" (response.status <> 400);
  (* local process death flips status to failed *)
  let script = Filename.concat dir "dying_server.py" in
  let oc = open_out script in
  output_string oc dying_server;
  close_out oc;
  let config : Mcp.config =
    {
      timeout = None;
      servers =
        [
          ( "dying",
            Mcp.Local
              {
                command = [ "python3"; script ];
                cwd = Some dir;
                environment = None;
                disabled = None;
                codemode = None;
                timeout = None;
                protocol = None;
                pool = None;
              } );
        ];
    }
  in
  let registry =
    Mcp_wiring.create ~directory:dir ~version:"2.5.1"
      ~credentials:(Credential.create_store ()) config
  in
  ignore (Mcp_wiring.connect_all registry);
  let status () = (List.hd (Mcp_wiring.statuses registry)).status in
  check "dying connected first" (status () = Mcp.Connected);
  let deadline = Unix.gettimeofday () +. 10.0 in
  let rec wait () =
    match status () with
    | Mcp.Failed _ -> ()
    | _ ->
        if Unix.gettimeofday () > deadline then
          failwith "par170: death not noticed"
        else begin
          Thread.delay 0.02;
          wait ()
        end
  in
  wait ();
  (match status () with
   | Mcp.Failed message ->
       check "death message"
         (contains message "Connection closed: MCP server process exited")
   | _ -> check "death failed" false);
  check "death event recorded"
    (List.mem ("mcp.status.changed", "dying") registry.changed_events);
  print_endline "par170 ok"
