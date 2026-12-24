(* par718: editor context vs opencode v2.6.6 context/editor.ts +
   component/prompt/index.tsx (text only). Probe pins for the pure
   slice, then the dismiss/clear + composer-label wiring leg
   (store state machine, palette gating, prompt.footer.file
   label, prompt.editor_context.clear dispatch), the transport
   leg (websocket MCP / Zed polling), and the submit-admission
   leg (hidden synthetic before the user prompt,
   markSelectionSent, queue rejection, preserve-from-new-session). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par718: " ^ name)

let pos line character : Editor_context.position = { line; character }

let range text sl sc el ec : Editor_context.range =
  { text; start = pos sl sc; end_ = pos el ec }

let () =
  (* env port: CLAUDE_CODE_SSE_PORT wins, 1..65535 only *)
  check "port claude wins"
    (Editor_context.env_port (function
       | "CLAUDE_CODE_SSE_PORT" -> Some "1234"
       | _ -> Some "9999")
     = Some 1234);
  check "port fallback"
    (Editor_context.env_port (function
       | "OPENCODE_EDITOR_SSE_PORT" -> Some "4321"
       | _ -> None)
     = Some 4321);
  check "port invalid"
    (Editor_context.parse_port (Some "0") = None
    && Editor_context.parse_port (Some "65536") = None
    && Editor_context.parse_port (Some "abc") = None
    && Editor_context.parse_port None = None);
  (* selection key *)
  check "key none" (Editor_context.selection_key None = "");
  let sel : Editor_context.selection =
    {
      file_path = "/a/b.ml";
      source = Some "websocket";
      ranges = [ range "let x = 1" 3 0 3 9 ];
    }
  in
  check "key shape"
    (Editor_context.selection_key (Some sel) = "/a/b.ml\0003\0000\0003\0009\000let x = 1");
  (* labels *)
  check "range label same line"
    (Editor_context.range_label (range "x" 3 0 3 9) = Some "#3");
  check "range label span"
    (Editor_context.range_label (range "x" 3 0 5 1) = Some "#3-5");
  check "range label empty"
    (Editor_context.range_label (range "" 3 2 3 2) = None);
  check "file label" (Editor_context.file_label sel = "b.ml#3");
  let index_sel : Editor_context.selection =
    {
      file_path = "/a/prompt/index.tsx";
      source = None;
      ranges = [ range "x" 10 0 12 0; range "y" 20 0 20 5 ];
    }
  in
  check "file label index +N"
    (Editor_context.file_label index_sel = "prompt/index.tsx#10-12 +1");
  (* format: opened-file form *)
  let opened : Editor_context.selection =
    { file_path = "/a/b.ml"; source = None; ranges = [ range "" 3 2 3 2 ] }
  in
  check "format opened"
    (Editor_context.format_context opened
     = "<system-update>Note: The user opened the file \"/a/b.ml\". This may or may not be relevant to the current task.</system-update>\n");
  check "format single"
    (Editor_context.format_context sel
     = "<system-update>Note: The user selected #3 from \"/a/b.ml\". ```let x = 1```\n\n This may or may not be relevant to the current task.</system-update>\n");
  check "format multi prefix"
    (let text = Editor_context.format_context index_sel in
     String.length text > 0
     && (let needle = "Selection 1: #10-12" in
         let rec go i =
           i + String.length needle <= String.length text
           && (String.sub text i (String.length needle) = needle || go (i + 1))
         in
         go 0));
  (* label state *)
  check "label none"
    (Editor_context.label_state ~selection:None ~sent:false
     = Editor_context.None_state);
  check "label pending"
    (Editor_context.label_state ~selection:(Some sel) ~sent:false
     = Editor_context.Pending);
  check "label sent"
    (Editor_context.label_state ~selection:(Some sel) ~sent:true
     = Editor_context.Sent);
  (* JSON decode: ranges form, legacy form, rejects *)
  let decode text = Editor_context.selection_of_json (Json.parse_exn text) in
  (match
     decode
       {|{"filePath":"/a/b.ml","source":"zed","ranges":[{"text":"x","selection":{"start":{"line":1,"character":0},"end":{"line":1,"character":1}}}]}|}
   with
   | Some decoded ->
       check "decode ranges"
         (decoded.file_path = "/a/b.ml" && decoded.source = Some "zed"
         && List.length decoded.ranges = 1)
   | None -> check "decode ranges" false);
  (match
     decode
       {|{"filePath":"/a/b.ml","text":"x","selection":{"start":{"line":1,"character":0},"end":{"line":2,"character":0}}}|}
   with
   | Some decoded -> check "decode legacy" (List.length decoded.ranges = 1)
   | None -> check "decode legacy" false);
  check "decode rejects empty ranges"
    (decode {|{"filePath":"/a/b.ml","ranges":[]}|} = None);
  check "decode rejects no path" (decode {|{"ranges":[]}|} = None);

  (* --- store state machine (editor.ts + dismissed key) --- *)
  let store = Editor_context.empty_store in
  check "store empty label none"
    (Editor_context.store_label_state store = Editor_context.None_state);
  check "mark sent without selection is a no-op"
    (Editor_context.mark_selection_sent store = store);
  let store = Editor_context.set_selection store (Some sel) in
  check "store pending"
    (Editor_context.store_label_state store = Editor_context.Pending);
  check "visible when enabled"
    (Editor_context.visible_selection store ~enabled:true = Some sel);
  check "hidden when config gate off"
    (Editor_context.visible_selection store ~enabled:false = None);
  check "label display pending"
    (Editor_context.label_display store ~enabled:true
     = Some ("b.ml#3", Editor_context.Pending));
  check "label display hidden when gate off, state still pending"
    (Editor_context.label_display store ~enabled:false = None
    && Editor_context.store_label_state store = Editor_context.Pending);
  let store = Editor_context.mark_selection_sent store in
  check "store sent"
    (Editor_context.store_label_state store = Editor_context.Sent);
  let store = Editor_context.set_selection store (Some sel) in
  check "same selection keeps sent"
    (Editor_context.store_label_state store = Editor_context.Sent);
  let other : Editor_context.selection =
    { sel with ranges = [ range "let y = 2" 4 0 4 9 ] }
  in
  let store = Editor_context.set_selection store (Some other) in
  check "changed selection resets sent"
    (Editor_context.store_label_state store = Editor_context.Pending);
  let dismissed = Editor_context.dismiss store ~enabled:true in
  check "dismiss clears selection"
    (dismissed.selection = None
    && Editor_context.store_label_state dismissed
       = Editor_context.None_state);
  let redelivered = Editor_context.set_selection dismissed (Some other) in
  check "dismissed selection stays hidden on redelivery"
    (Editor_context.visible_selection redelivered ~enabled:true = None
    && Editor_context.label_display redelivered ~enabled:true = None);
  let fresh = Editor_context.set_selection redelivered (Some sel) in
  check "different selection shows again"
    (Editor_context.visible_selection fresh ~enabled:true = Some sel);
  check "label width budget"
    (Editor_context.label_max_width 30 = 12
    && Editor_context.label_max_width 90 = 30
    && Editor_context.label_max_width 200 = 48);

  (* --- TUI wiring: palette gate, footer label, clear command --- *)
  let contains haystack needle =
    let n = String.length needle and h = String.length haystack in
    let rec go i =
      i + n <= h && (String.sub haystack i n = needle || go (i + 1))
    in
    n = 0 || go 0
  in
  let session = Session.create_new ~title:"par718" () in
  Session.add_user session "go718";
  let tui =
    Tui.create ~model:"mod718" ~provider:"prov718"
      ~directory:"/tmp/proj718" session
  in
  let state = Tui_app.create ~width:140 ~height:40 tui in
  let palette_has_clear state =
    Tui_app.palette_dialog_of state ()
    |> Tui_dialog.visible_options
    |> List.exists (fun (item : Tui_dialog.item) ->
           item.value = "prompt.editor_context.clear")
  in
  let render state =
    Tui_app.render_lines ~color:false ~width:140 ~height:40 state
    |> String.concat "\n"
  in
  check "palette hides clear without context"
    (not (palette_has_clear state));
  check "footer has no editor label without context"
    (not (contains (render state) "b.ml#3"));
  let state = Tui_app.set_editor_selection state (Some sel) in
  check "palette shows clear with context" (palette_has_clear state);
  check "footer shows editor label" (contains (render state) "b.ml#3");
  let state, _ =
    Tui_app.dispatch_command state "prompt.editor_context.clear"
  in
  check "clear command dismisses context"
    (Tui_app.editor_context_visible state = None);
  check "palette hides clear after dismiss"
    (not (palette_has_clear state));
  check "footer label gone after dismiss"
    (not (contains (render state) "b.ml#3"));
  let state = Tui_app.set_editor_selection state (Some sel) in
  check "same selection stays dismissed in app"
    (Tui_app.editor_context_visible state = None
    && not (palette_has_clear state));
  (* config.prompt.editor = false hides label and palette row *)
  let settings_stored (setting : Tui_dialogs.setting) =
    if setting.path = [ "prompt"; "editor" ] then
      Some (Tui_dialogs.SBool false)
    else None
  in
  let gated =
    Tui_app.create ~width:140 ~height:40 ~settings_stored tui
    |> fun state -> Tui_app.set_editor_selection state (Some sel)
  in
  check "config gate hides context in app"
    (Tui_app.editor_context_visible gated = None
    && not (palette_has_clear gated)
    && not (contains (render gated) "b.ml#3"));
  (* --- leg 3: submit admission (prompt/index.tsx submitInner) --- *)
  check "pending selection pure"
    (Editor_context.pending_selection
       (Editor_context.set_selection Editor_context.empty_store (Some sel))
       ~enabled:true
     = Some sel
    && Editor_context.pending_selection
         (Editor_context.mark_selection_sent
            (Editor_context.set_selection Editor_context.empty_store
               (Some sel)))
         ~enabled:true
       = None
    && Editor_context.pending_selection
         (Editor_context.set_selection Editor_context.empty_store (Some sel))
         ~enabled:false
       = None);
  let history_types session =
    Session.history session |> List.map Message.type_name
  in
  let synthetic_texts session =
    Session.history session
    |> List.filter_map (function
         | Message.Synthetic { text; description; _ } ->
             Some (text, description)
         | _ -> None)
  in
  (* idle submit in a session: hidden synthetic lands before the
     user prompt, label flips to sent, a second submit admits no
     second synthetic *)
  let session3 = Session.create_new ~title:"par718-leg3" () in
  Session.add_user session3 "earlier718";
  let tui3 =
    Tui.create ~model:"mod718" ~provider:"prov718"
      ~directory:"/tmp/proj718" session3
  in
  let state3 =
    Tui_app.create ~width:140 ~height:40 tui3
    |> fun state -> Tui_app.set_editor_selection state (Some sel)
  in
  let state3, action3 = Tui_app.submit_prompt state3 "hello718" in
  check "submit action" (action3 = Tui_app.Submit "hello718");
  check "synthetic before user"
    (history_types session3 = [ "user"; "synthetic"; "user" ]
    || history_types session3
       = [ "user"; "synthetic"; "model-switched"; "user" ]);
  check "synthetic hidden system-update"
    (synthetic_texts session3
     = [ (Editor_context.format_context sel, None) ]);
  check "label sent after submit"
    (contains (render state3) "b.ml#3"
    && Tui_app.editor_pending_selection state3 = None);
  let state3, _ = Tui_app.submit_prompt state3 "again718" in
  check "second submit no second synthetic"
    (List.length (synthetic_texts session3) = 1
    && Tui_app.editor_pending_selection state3 = None);
  (* dismissed selection admits nothing *)
  let session4 = Session.create_new ~title:"par718-dismissed" () in
  Session.add_user session4 "earlier718";
  let tui4 =
    Tui.create ~model:"mod718" ~provider:"prov718"
      ~directory:"/tmp/proj718" session4
  in
  let state4 =
    Tui_app.create ~width:140 ~height:40 tui4
    |> fun state -> Tui_app.set_editor_selection state (Some sel)
    |> fun state ->
    fst (Tui_app.dispatch_command state "prompt.editor_context.clear")
  in
  let _state4, _ = Tui_app.submit_prompt state4 "hello718" in
  check "dismissed admits nothing" (synthetic_texts session4 = []);
  (* queue delivery with a pending selection is rejected, draft kept *)
  let session5 = Session.create_new ~title:"par718-queue" () in
  Session.add_user session5 "earlier718";
  let tui5 =
    Tui.create ~model:"mod718" ~provider:"prov718"
      ~directory:"/tmp/proj718" session5
  in
  let state5 =
    Tui_app.create ~width:140 ~height:40 tui5
    |> fun state -> Tui_app.set_editor_selection state (Some sel)
  in
  let state5 = { state5 with input = Tui_input.of_text "queue718" } in
  let state5, _ = Tui_app.dispatch_command state5 "prompt.queue" in
  check "queue rejected with pending editor context"
    (state5.Tui_app.queued = []
    && state5.Tui_app.input.Tui_input.text = "queue718"
    && synthetic_texts session5 = []
    && Tui_app.editor_pending_selection state5 = Some sel);
  (* home submit preserves the selection across the session
     reconnect, synthetic still first *)
  let preserved = ref 0 in
  let cleared = ref 0 in
  Tui_app.set_editor_hooks
    ~preserve:(fun () -> incr preserved)
    ~clear:(fun () -> incr cleared);
  let session6 = Session.create_new () in
  let tui6 =
    Tui.create ~model:"mod718" ~provider:"prov718"
      ~directory:"/tmp/proj718" session6
  in
  let state6 =
    Tui_app.create ~width:140 ~height:40 tui6
    |> fun state -> Tui_app.set_editor_selection state (Some sel)
  in
  let _state6, _ = Tui_app.submit_prompt state6 "home718" in
  check "home submit preserves" (!preserved = 1);
  check "home synthetic admitted"
    (synthetic_texts session6
     = [ (Editor_context.format_context sel, None) ]);
  check "home synthetic first"
    (match history_types session6 with
     | "synthetic" :: _ -> true
     | _ -> false);
  Tui_app.set_editor_hooks ~preserve:(fun () -> ()) ~clear:(fun () -> ());
  (* --- leg 2: transport (context/editor.ts + editor.ts +
     editor-zed.ts) --- *)
  check "backoff 1s..10s"
    (List.map Editor_transport.reconnect_delay_ms [ 1; 2; 3; 4; 5; 9 ]
     = [ 1000; 2000; 4000; 8000; 10000; 10000 ]);
  check "zed terminal env"
    (Editor_transport.zed_terminal (function "ZED_TERM" -> Some "true" | _ -> None)
     && Editor_transport.zed_terminal
          (function "TERM_PROGRAM" -> Some "Zed" | _ -> None)
     && not
          (Editor_transport.zed_terminal
             (function "TERM_PROGRAM" -> Some "iTerm.app" | _ -> None)));
  check "mention filename relative + range"
    (Editor_transport.mention_filename ~directory:"/work/proj"
       { Editor_transport.file_path = "/work/proj/lib/a.ml"; line_start = 3; line_end = 5 }
     = "lib/a.ml#3-5"
     && Editor_transport.mention_filename ~directory:"/work/proj"
          { Editor_transport.file_path = "/else/b.ml"; line_start = 3; line_end = 3 }
        = "/else/b.ml#3");
  (* lock discovery: longest containing workspace wins, transport
     gate, auth token carried *)
  let home = Filename.temp_file "par718-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  Unix.mkdir (home ^ "/.claude") 0o755;
  Unix.mkdir (home ^ "/.claude/ide") 0o755;
  let write path text =
    let channel = open_out_bin path in
    output_string channel text;
    close_out channel
  in
  write (home ^ "/.claude/ide/1111.lock")
    "{\"transport\":\"ws\",\"workspaceFolders\":[\"/work\"],\"authToken\":\"tok-a\"}";
  write (home ^ "/.claude/ide/2222.lock")
    "{\"workspaceFolders\":[\"/work/proj\"],\"authToken\":\"tok-b\"}";
  write (home ^ "/.claude/ide/3333.lock")
    "{\"transport\":\"sse\",\"workspaceFolders\":[\"/work/proj/sub\"]}";
  write (home ^ "/.claude/ide/4444.lock")
    "{\"workspaceFolders\":[\"/elsewhere\"]}";
  (match
     Editor_transport.resolve_connection ~home ~directory:"/work/proj/sub"
       ~port:None
   with
   | Some connection ->
       check "lock discovery picks longest workspace"
         (connection.Editor_transport.port = 2222
          && connection.auth_token = Some "tok-b"
          && connection.source = "lock:2222"
          && connection.url = "ws://127.0.0.1:2222")
   | None -> check "lock discovery picks longest workspace" false);
  (match
     Editor_transport.resolve_connection ~home ~directory:"/work/proj/sub"
       ~port:(Some 9999)
   with
   | Some connection ->
       check "env port beats lock discovery"
         (connection.port = 9999 && connection.source = "env:9999"
          && connection.auth_token = None)
   | None -> check "env port beats lock discovery" false);
  check "no lock for outside directory"
    (Editor_transport.resolve_connection ~home ~directory:"/other" ~port:None
     = None);
  (* MCP message dispatch *)
  let client = Editor_transport.make_client () in
  let init = Editor_transport.initialize_payload client in
  check "initialize payload"
    (contains init "\"method\":\"initialize\""
     && contains init "\"protocolVersion\":\"2025-11-25\""
     && contains init "\"name\":\"opencode\"");
  let events, reply =
    Editor_transport.handle_message client
      "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"protocolVersion\":\"2025-11-25\",\"serverInfo\":{\"name\":\"ide\",\"version\":\"1.2\"}}}"
  in
  check "initialize result -> server + initialized reply"
    (match (events, reply) with
     | [ Editor_transport.Server info ], Some payload ->
         info.Editor_transport.server_name = Some "ide"
         && contains payload "notifications/initialized"
     | _ -> false);
  let events, _ =
    Editor_transport.handle_message client
      "{\"jsonrpc\":\"2.0\",\"method\":\"selection_changed\",\"params\":{\"filePath\":\"/a/b.ml\",\"text\":\"let x\",\"selection\":{\"start\":{\"line\":3,\"character\":0},\"end\":{\"line\":3,\"character\":5}}}}"
  in
  check "selection_changed legacy form, source forced websocket"
    (match events with
     | [ Editor_transport.Selection_changed (Some selection) ] ->
         selection.Editor_context.source = Some "websocket"
         && Editor_context.file_label selection = "b.ml#3"
     | _ -> false);
  let events, _ =
    Editor_transport.handle_message client
      "{\"jsonrpc\":\"2.0\",\"method\":\"at_mentioned\",\"params\":{\"filePath\":\"/a/b.ml\",\"lineStart\":3,\"lineEnd\":5}}"
  in
  check "at_mentioned"
    (match events with
     | [ Editor_transport.Mention mention ] ->
         mention.Editor_transport.line_start = 3 && mention.line_end = 5
     | _ -> false);
  check "malformed messages dropped"
    (Editor_transport.handle_message client "not json" = ([], None)
     && Editor_transport.handle_message client "{\"id\":{},\"method\":\"x\"}"
        = ([], None)
     && Editor_transport.handle_message client
          "{\"method\":\"selection_changed\",\"params\":{\"bad\":1}}"
        = ([], None));
  (* websocket client codec: masked encode parses on the server
     side; server frames parse unmasked, masked rejected *)
  let masked =
    Websocket.encode_client_frame ~mask:"\x01\x02\x03\x04" Websocket.Text "hello"
  in
  (match Websocket.feed (Websocket.make_parser ()) masked with
   | Websocket.Frames [ frame ] ->
       check "client frame masked roundtrip" (frame.Websocket.payload = "hello")
   | _ -> check "client frame masked roundtrip" false);
  (match
     Websocket.feed_client (Websocket.make_parser ())
       (Websocket.text_frame "world")
   with
   | Websocket.Frames [ frame ] ->
       check "server frame unmasked" (frame.payload = "world")
   | _ -> check "server frame unmasked" false);
  check "masked server frame rejected"
    (match Websocket.feed_client (Websocket.make_parser ()) masked with
     | Websocket.Protocol_error _ -> true
     | _ -> false);
  (* Zed pure slice *)
  check "zed workspace paths json + newline"
    (Editor_transport.zed_workspace_paths (Some "[\"/a\",\"/b\"]") = [ "/a"; "/b" ]
     && Editor_transport.zed_workspace_paths (Some "/a\r\n/b\n") = [ "/a"; "/b" ]
     && Editor_transport.zed_workspace_paths None = []);
  check "zed workspace score"
    (Editor_transport.score_zed_workspace
       ~workspace_paths:(Some "[\"/work\",\"/work/proj\"]") ~cwd:"/work/proj/sub"
     = String.length "/work/proj"
     && Editor_transport.score_zed_workspace
          ~workspace_paths:(Some "[\"/else\"]") ~cwd:"/work/proj"
        = 0);
  let zed_sel =
    Editor_transport.zed_selection_of ~file_path:"/a/b.ml"
      ~contents:"ab\nc\xc3\xa9d\n" ~byte_ranges:[ (6, 3) ]
  in
  check "zed selection byte range -> text + position"
    (match zed_sel.Editor_context.ranges with
     | [ range ] ->
         range.Editor_context.text = "c\xc3\xa9"
         && range.start = pos 2 1 && range.end_ = pos 2 3
         && zed_sel.source = Some "zed"
     | _ -> false);
  (* live websocket MCP session against a local IDE stand-in *)
  let server = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt server Unix.SO_REUSEADDR true;
  Unix.bind server (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen server 1;
  let port =
    match Unix.getsockname server with
    | Unix.ADDR_INET (_, port) -> port
    | _ -> failwith "par718: no port"
  in
  let server_thread =
    Thread.create
      (fun () ->
        let fd, _ = Unix.accept server in
        let chunk = Bytes.create 4096 in
        let received = Unix.recv fd chunk 0 (Bytes.length chunk) [] in
        let request = Bytes.sub_string chunk 0 received in
        let key =
          let marker = "Sec-WebSocket-Key: " in
          let start =
            let rec find index =
              if String.sub request index (String.length marker) = marker
              then index + String.length marker
              else find (index + 1)
            in
            find 0
          in
          let stop = String.index_from request start '\r' in
          String.sub request start (stop - start)
        in
        let response =
          "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\
           Connection: Upgrade\r\nSec-WebSocket-Accept: "
          ^ Websocket.accept_key key ^ "\r\n\r\n"
        in
        ignore (Unix.send fd (Bytes.of_string response) 0 (String.length response) []);
        (* read the initialize frame, answer it, push a selection *)
        let parser = Websocket.make_parser () in
        let rec read_frame () =
          let received = Unix.recv fd chunk 0 (Bytes.length chunk) [] in
          match
            Websocket.feed parser (Bytes.sub_string chunk 0 received)
          with
          | Websocket.Frames (frame :: _) -> frame.Websocket.payload
          | _ -> read_frame ()
        in
        let initialize = read_frame () in
        if not (contains initialize "initialize") then
          failwith "par718: expected initialize";
        let send_text text =
          let frame = Websocket.text_frame text in
          ignore (Unix.send fd (Bytes.of_string frame) 0 (String.length frame) [])
        in
        send_text
          "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"protocolVersion\":\"2025-11-25\",\"serverInfo\":{\"name\":\"fake-ide\",\"version\":\"0.1\"}}}";
        let initialized = read_frame () in
        if not (contains initialized "notifications/initialized") then
          failwith "par718: expected notifications/initialized";
        send_text
          "{\"jsonrpc\":\"2.0\",\"method\":\"selection_changed\",\"params\":{\"filePath\":\"/work/proj/lib/a.ml\",\"ranges\":[{\"text\":\"let x = 1\",\"selection\":{\"start\":{\"line\":7,\"character\":0},\"end\":{\"line\":7,\"character\":9}}}]}}";
        Thread.delay 0.5;
        Unix.close fd)
      ()
  in
  let handle =
    Editor_transport.start ~directory:"/work/proj"
      ~getenv:(function
        | "CLAUDE_CODE_SSE_PORT" -> Some (string_of_int port)
        | _ -> None)
      ~home
  in
  let deadline = Unix.gettimeofday () +. 10. in
  let rec collect acc =
    if Unix.gettimeofday () > deadline then acc
    else
      let events = Editor_transport.drain handle in
      let acc = acc @ events in
      if
        List.exists
          (function
            | Editor_transport.Selection_changed (Some _) -> true | _ -> false)
          acc
      then acc
      else begin
        Thread.delay 0.05;
        collect acc
      end
  in
  let events = collect [] in
  Editor_transport.stop handle;
  Thread.join server_thread;
  Unix.close server;
  check "live session: connected + server + selection"
    (List.exists
       (function Editor_transport.Status Editor_transport.Connected -> true | _ -> false)
       events
     && List.exists
          (function
            | Editor_transport.Server info ->
                info.Editor_transport.server_name = Some "fake-ide"
            | _ -> false)
          events
     && List.exists
          (function
            | Editor_transport.Selection_changed (Some selection) ->
                Editor_context.file_label selection = "a.ml#7"
            | _ -> false)
          events);
  (* Zed sqlite read against a fixture db *)
  let db_path = home ^ "/zed.sqlite" in
  let sql =
    "create table workspaces(workspace_id integer, paths text, timestamp text);"
    ^ "create table panes(pane_id integer, workspace_id integer, active integer);"
    ^ "create table items(item_id integer, pane_id integer, workspace_id integer, kind text, active integer);"
    ^ "create table editors(item_id integer, workspace_id integer, buffer_path text, contents text);"
    ^ "create table editor_selections(editor_id integer, workspace_id integer, start integer, end integer);"
    ^ "insert into workspaces values(1,'[\"/work/proj\"]','2026-12-24');"
    ^ "insert into panes values(1,1,1);"
    ^ "insert into items values(10,1,1,'Editor',1);"
    ^ "insert into editors values(10,1,'/work/proj/lib/a.ml','one\ntwo three\n');"
    ^ "insert into editor_selections values(10,1,4,7);"
  in
  check "zed fixture db created"
    (Sys.command
       (Printf.sprintf "sqlite3 %s %s" (Filename.quote db_path)
          (Filename.quote sql))
     = 0);
  (match Editor_transport.resolve_zed_selection ~db_path ~cwd:"/work/proj/sub" with
   | Editor_transport.Zed_selection selection ->
       check "zed sqlite selection"
         (selection.Editor_context.file_path = "/work/proj/lib/a.ml"
          && (match selection.ranges with
              | [ range ] ->
                  range.Editor_context.text = "two"
                  && range.start = pos 2 1 && range.end_ = pos 2 4
              | _ -> false))
   | _ -> check "zed sqlite selection" false);
  check "zed outside workspace empty"
    (Editor_transport.resolve_zed_selection ~db_path ~cwd:"/elsewhere"
     = Editor_transport.Zed_empty);
  check "zed missing db unavailable"
    (Editor_transport.resolve_zed_selection ~db_path:"" ~cwd:"/work/proj"
     = Editor_transport.Zed_unavailable);
  print_endline "par718 ok"
