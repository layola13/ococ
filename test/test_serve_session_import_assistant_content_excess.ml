(* serve experimental.session.import assistant content /
   tool-state nested excess. Original (read-only text,
   ~/workspace/opencode, clone 2.5.1 vs aligned 2.6.6):
   ImportedMessages decodes to Array(PublicSessionMessage)
   (protocol/src/groups/session.ts, message.ts); the assistant
   variant is SessionMessage.Assistant
   (schema/src/session-message.ts): model Model.Ref { id,
   providerID, variant? }, content Array(AssistantContent) where
   AssistantText = { type: "text", text, native? },
   AssistantReasoning = { type: "reasoning", text, native?,
   time?: { created, completed? } }, AssistantTool = { type:
   "tool", id, name, executed?, native?, state: ToolState,
   time: { created, ran?, completed? } }; ToolStateStreaming =
   { status: "streaming", input }, ToolStateRunning = { status:
   "running", input, metadata, data? }, ToolStateCompleted =
   { status: "completed", input, content, metadata? },
   ToolStateError = { status: "error", input, error, content?,
   metadata? }; tool content (schema/src/tool.ts) TextContent =
   { type: "text", text }, FileContent = { type: "file", uri,
   mime, name? }; snapshot { start?, end?, files? }, tokens
   TokenUsage.Info { input, output, reasoning, cache: { read,
   write } }, retry { attempt, at, error }, error
   SessionError.Error { type, message, status?, response?:
   { body }, retryAfterMs? } (schema/src/session-error.ts).
   No onExcessProperty:"error" is configured for HttpApi payload
   decode, so Effect Schema strips excess keys inside these
   nested Structs whatever their type; transfer.ts stores
   encodeMessage(decoded message). Record/Json fields keep
   arbitrary keys legally: native (Record), tool-state input
   (Record), tool-state metadata (Record), running data (Json).
   PublicLocationSwitched (protocol/src/groups/message.ts)
   replaces location/previous.location with Location.PublicRef
   (schema/src/location.ts: Ref minus workspaceID), so a
   workspaceID inside an imported location-switched location is
   excess too. Failures are collected so the red-probe count
   shows. *)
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
  let dir = Filename.temp_file "serveq43" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  Unix.putenv "HOME" dir;
  let store = Session_store.create_store () in
  let ctx =
    Server_handlers.make_context ~directory:dir ~project_id:"proj_1"
      ~version:"2.6.6" store
  in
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
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let exported_messages body =
    match Json.parse body with
    | Ok json -> (
        match Json.find "data" json with
        | Some data -> (
            match Json.find "messages" data with
            | Some messages -> Json.to_string messages
            | None -> "<none>")
        | None -> "<none>")
    | Error _ -> "<unparseable>"
  in
  let import_body id messages =
    Printf.sprintf
      {|{"info":{"id":%S,"projectID":"global","cost":0,"tokens":{"input":0,"output":0,"reasoning":0,"cache":{"read":0,"write":0}},"time":{"created":1700000000000,"updated":1700000001000},"location":{"directory":%S}},"messages":%s}|}
      id dir messages
  in
  let expect_export name id expected =
    let e =
      call "GET" ("/api/experimental/session/" ^ id ^ "/export") ()
    in
    check
      (Printf.sprintf "%s (export %d %s)" name e.status e.body)
      (e.status = 200 && exported_messages e.body = expected)
  in
  let expect_no_markers name id =
    let m = call "GET" ("/api/session/" ^ id ^ "/message") () in
    check
      (Printf.sprintf "%s (messages %d %s)" name m.status m.body)
      (m.status = 200 && not (contains m.body "EXCESS")
      && not (contains m.body "bogus"))
  in
  (* Text/reasoning content excess of every JSON type, sibling
     fields (text item with state, reasoning item with id),
     reasoning time excess, model excess, snapshot/tokens/cache
     excess, retry and error/response excess, message time
     excess: stripped on export; native Record keys kept. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q43asst000000000000001"
           {|[{"id":"msg_q43asst0000000000001","type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1","variant":"v1","bogus":"MODELEXCESS"},"content":[{"type":"text","text":"yo","native":{"keep":1,"any":"thing"},"bogus":"TEXTEXCESS","num":42,"flag":true,"nil":null,"nested":{"a":1},"arr":[1],"state":{}},{"type":"reasoning","text":"thinking","native":{"sig":"abc"},"time":{"created":1700000000000,"completed":1700000000500,"bogus":1},"bogus":"REASONEXCESS","id":"call_1"}],"snapshot":{"start":"snap_1","end":"snap_2","files":["a.txt"],"bogus":1},"finish":"stop","native":{"step":"keep"},"cost":0.5,"tokens":{"input":10,"output":5,"reasoning":2,"cache":{"read":3,"write":1,"bogus":1},"bogus":1},"error":{"type":"provider.unknown","message":"boom","status":500,"response":{"body":"raw","bogus":"RESPEXCESS"},"retryAfterMs":100,"bogus":1},"retry":{"attempt":2,"at":1700000000600,"error":{"type":"provider.unknown","message":"again","bogus":1},"bogus":"RETRYEXCESS"},"time":{"created":1700000000000,"firstToken":1700000000100,"streamed":1700000000900,"completed":1700000001000,"bogus":1}}]|})
      ()
  in
  check
    (Printf.sprintf "import assistant nested excess accepted (got %d %s)"
       r.status r.body)
    (r.status = 200);
  expect_export "export assistant nested excess stripped"
    "ses_q43asst000000000000001"
    {|[{"id":"msg_q43asst0000000000001","time":{"created":1700000000000,"firstToken":1700000000100,"streamed":1700000000900,"completed":1700000001000},"type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1","variant":"v1"},"content":[{"type":"text","text":"yo","native":{"keep":1,"any":"thing"}},{"type":"reasoning","text":"thinking","native":{"sig":"abc"},"time":{"created":1700000000000,"completed":1700000000500}}],"snapshot":{"start":"snap_1","end":"snap_2","files":["a.txt"]},"finish":"stop","native":{"step":"keep"},"cost":0.5,"tokens":{"input":10,"output":5,"reasoning":2,"cache":{"read":3,"write":1}},"error":{"type":"provider.unknown","message":"boom","status":500,"response":{"body":"raw"},"retryAfterMs":100},"retry":{"attempt":2,"at":1700000000600,"error":{"type":"provider.unknown","message":"again"}}}]|};
  expect_no_markers "messages assistant nested excess stripped"
    "ses_q43asst000000000000001";
  (* All four tool states with excess in the tool item, its
     time, the state, and tool content items (incl. sibling
     fields: text content with uri, file content with text);
     input/metadata Record keys and running data Json kept. *)
  let tool_message msg_id state =
    Printf.sprintf
      {|[{"id":%S,"type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1"},"content":[{"type":"tool","id":"call_1","name":"read","executed":true,"native":{"keep":1},"state":%s,"time":{"created":1700000000000,"ran":1700000000100,"completed":1700000000200,"bogus":1},"bogus":"TOOLEXCESS","text":"nope"}],"time":{"created":1700000000000,"completed":1700000001000}}]|}
      msg_id state
  in
  let import_tool name id msg_id state expected_state =
    let r =
      call "POST" "/api/experimental/session/import"
        ~body:(import_body id (tool_message msg_id state)) ()
    in
    check
      (Printf.sprintf "import tool %s excess accepted (got %d %s)" name
         r.status r.body)
      (r.status = 200);
    expect_export ("export tool " ^ name ^ " excess stripped") id
      (Printf.sprintf
         {|[{"id":%S,"time":{"created":1700000000000,"completed":1700000001000},"type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1"},"content":[{"type":"tool","id":"call_1","name":"read","executed":true,"native":{"keep":1},"state":%s,"time":{"created":1700000000000,"ran":1700000000100,"completed":1700000000200}}]}]|}
         msg_id expected_state);
    expect_no_markers ("messages tool " ^ name ^ " excess stripped") id
  in
  import_tool "streaming" "ses_q43stream0000000000001" "msg_q43streaming0000000000001"
    {|{"status":"streaming","input":"{\"path\":","bogus":"STATEEXCESS","metadata":{}}|}
    {|{"status":"streaming","input":"{\"path\":"}|};
  import_tool "running" "ses_q43running000000000001" "msg_q43running0000000000001"
    {|{"status":"running","input":{"path":"a.txt","any":1},"metadata":{"title":"Read","any":2},"data":{"durable":true,"any":3},"bogus":"STATEEXCESS","content":[]}|}
    {|{"status":"running","input":{"path":"a.txt","any":1},"metadata":{"title":"Read","any":2},"data":{"durable":true,"any":3}}|};
  import_tool "completed" "ses_q43done000000000000001" "msg_q43completed0000000000001"
    {|{"status":"completed","input":{"path":"a.txt"},"content":[{"type":"text","text":"contents","bogus":"CONTENTEXCESS","uri":"file:///x"},{"type":"file","uri":"file:///a.txt","mime":"text/plain","name":"a.txt","bogus":1,"text":"nope"}],"metadata":{"truncated":false},"bogus":"STATEEXCESS","error":{}}|}
    {|{"status":"completed","input":{"path":"a.txt"},"content":[{"type":"text","text":"contents"},{"type":"file","uri":"file:///a.txt","mime":"text/plain","name":"a.txt"}],"metadata":{"truncated":false}}|};
  import_tool "error" "ses_q43error00000000000001" "msg_q43error0000000000001"
    {|{"status":"error","input":{"path":"a.txt"},"error":{"type":"tool.unknown","message":"failed","response":{"body":"raw","bogus":1},"bogus":"ERROREXCESS"},"content":[{"type":"text","text":"partial","bogus":1}],"metadata":{"any":1},"bogus":"STATEEXCESS"}|}
    {|{"status":"error","input":{"path":"a.txt"},"error":{"type":"tool.unknown","message":"failed","response":{"body":"raw"}},"content":[{"type":"text","text":"partial"}],"metadata":{"any":1}}|};
  (* Location-switched: PublicRef omits workspaceID, so it is
     excess inside location and previous.location (and inside
     previous itself), while directory/projectID/subpath stay. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q43loc0000000000000001"
           {|[{"id":"msg_q43loc00000000000001","type":"location-switched","location":{"directory":"/work/b","workspaceID":"ws_1","bogus":"LOCEXCESS"},"projectID":"proj_2","subpath":"sub","previous":{"location":{"directory":"/work/a","workspaceID":"ws_0","bogus":1},"projectID":"proj_1","subpath":"old","bogus":1},"time":{"created":1700000000000}}]|})
      ()
  in
  check
    (Printf.sprintf "import location-switched excess accepted (got %d %s)"
       r.status r.body)
    (r.status = 200);
  expect_export "export location-switched excess stripped"
    "ses_q43loc0000000000000001"
    {|[{"id":"msg_q43loc00000000000001","time":{"created":1700000000000},"type":"location-switched","location":{"directory":"/work/b"},"projectID":"proj_2","subpath":"sub","previous":{"location":{"directory":"/work/a"},"projectID":"proj_1","subpath":"old"}}]|};
  expect_no_markers "messages location-switched excess stripped"
    "ses_q43loc0000000000000001";
  (* Shared CLI import path (Session_cmd.import_into) strips too. *)
  let store2 = Session_store.create_store () in
  (match
     Session_cmd.import_into store2
       (import_body "ses_q43cli0000000000000001"
          {|[{"id":"msg_q43cli00000000000001","type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1"},"content":[{"type":"text","text":"yo","bogus":"CLIEXCESS"}],"time":{"created":1700000000000,"completed":1700000001000}},{"id":"msg_q43cli00000000000002","type":"location-switched","location":{"directory":"/work/b","workspaceID":"ws_1"},"time":{"created":1700000002000}}]|})
   with
  | Ok (Session_cmd.Imported _) -> (
      match
        Session_cmd.export_by_id store2 ~project_id:"proj_1" ~directory:dir
          "ses_q43cli0000000000000001"
      with
      | Ok exported ->
          check
            (Printf.sprintf "cli import nested excess stripped (export %s)"
               exported)
            (not (contains exported "CLIEXCESS")
            && not (contains exported "bogus")
            && not (contains exported "workspaceID"))
      | Error message -> check ("cli import export: " ^ message) false)
  | Ok Session_cmd.Already_exists -> check "cli import already exists" false
  | Error message -> check ("cli import: " ^ message) false);
  (* Stored-row raw preservation is not import: Message_json
     round trip still carries a location workspaceID (the stored
     Location.Ref shape) verbatim. *)
  (match
     Message_json.of_json
       (Message.Object
          [
            ("id", Message.String "msg_q43row000000000000001");
            ("type", Message.String "location-switched");
            ( "location",
              Message.Object
                [
                  ("directory", Message.String "/work/b");
                  ("workspaceID", Message.String "ws_1");
                ] );
            ("time", Message.Object [ ("created", Message.Int 1700000000) ]);
          ])
   with
  | Ok message ->
      let encoded =
        Session_cmd.json_of_message_json (Message_json.to_json message)
        |> Json.to_string
      in
      check
        (Printf.sprintf "stored row workspaceID preserved (got %s)" encoded)
        (contains encoded "workspaceID")
  | Error message -> check ("stored row decode: " ^ message) false);
  (* Decode failures still reject, nested excess present or not,
     and a rejected import leaves no session behind. *)
  let r =
    call "POST" "/api/experimental/session/import"
      ~body:
        (import_body "ses_q43badcontent000000001"
           {|[{"id":"msg_q43badcontent0000001","type":"assistant","agent":"build","model":{"id":"m1","providerID":"p1"},"content":[{"type":"nope","bogus":1}],"time":{"created":1700000000000,"completed":1700000001000}}]|})
      ()
  in
  check
    (Printf.sprintf "import unknown content type rejected (got %d %s)"
       r.status r.body)
    (r.status = 400 && contains r.body "Payload");
  let g = call "GET" "/api/session/ses_q43badcontent000000001" () in
  check
    (Printf.sprintf "rejected import leaves no session (get %d %s)" g.status
       g.body)
    (g.status = 404);
  if !failures <> [] then (
    Printf.printf
      "test_serve_session_import_assistant_content_excess: %d/%d failed: %s\n"
      (List.length !failures) !total
      (String.concat "; " (List.rev !failures));
    exit 1)
  else
    Printf.printf
      "test_serve_session_import_assistant_content_excess ok (%d checks)\n"
      !total
