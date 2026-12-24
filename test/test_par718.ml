(* par718: editor context vs opencode v2.6.6 context/editor.ts +
   component/prompt/index.tsx (text only). Probe pins for the pure
   slice, then the dismiss/clear + composer-label wiring leg:
   store state machine, palette gating, prompt.footer.file label,
   prompt.editor_context.clear dispatch. Transport (websocket
   MCP / Zed polling) and submit admission remain unwired. *)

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
  print_endline "par718 ok"
