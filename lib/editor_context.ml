(* par718 probe: editor context (packages/tui/src/context/editor.ts
   + component/prompt/index.tsx in opencode v2.6.6, source read as
   text only). Pure slice: selection model, selection key, range /
   file labels, the hidden system-update text admitted before the
   user prompt, label state, env port resolution, and JSON decoding
   of selection_changed params (both the ranges form and the legacy
   single-range form), plus the store state machine the TUI wires
   (selection / selectionSent / dismissed key, dismiss/clear, the
   composer footer label). Transport (websocket MCP client to
   CLAUDE_CODE_SSE_PORT / OPENCODE_EDITOR_SSE_PORT, Zed polling)
   lives in editor_transport.ml; submit-time admission (hidden
   synthetic before the user prompt, markSelectionSent, queue
   rejection, preserve-from-new-session) is wired in tui_app.ml. *)

type position = { line : int; character : int }

type range = { text : string; start : position; end_ : position }

type selection = { file_path : string; source : string option; ranges : range list }

type label_state = Pending | Sent | None_state

(* editor.ts: port from CLAUDE_CODE_SSE_PORT || OPENCODE_EDITOR_SSE_PORT,
   parseInt base 10, kept only when integer in 1..65535. *)
let parse_port value =
  match value with
  | None -> None
  | Some raw ->
      let trimmed = String.trim raw in
      (match int_of_string_opt trimmed with
       | Some port when port > 0 && port <= 65535 -> Some port
       | _ -> None)

let env_port getenv =
  match getenv "CLAUDE_CODE_SSE_PORT" with
  | Some _ as value -> parse_port value
  | None -> parse_port (getenv "OPENCODE_EDITOR_SSE_PORT")

(* editor.ts editorSelectionKey: filePath + per-range
   start.line/start.character/end.line/end.character/text joined
   by NUL; empty string for no selection. *)
let selection_key = function
  | None -> ""
  | Some selection ->
      let parts =
        selection.file_path
        :: List.concat_map
             (fun range ->
               [
                 string_of_int range.start.line;
                 string_of_int range.start.character;
                 string_of_int range.end_.line;
                 string_of_int range.end_.character;
                 range.text;
               ])
             selection.ranges
      in
      String.concat "\000" parts

(* prompt/index.tsx hasEditorRangeSelection *)
let has_range_selection range =
  range.start.line <> range.end_.line
  || range.start.character <> range.end_.character

(* prompt/index.tsx getEditorRangeLabel *)
let range_label range =
  if not (has_range_selection range) then None
  else if range.start.line = range.end_.line then
    Some (Printf.sprintf "#%d" range.start.line)
  else Some (Printf.sprintf "#%d-%d" range.start.line range.end_.line)

(* prompt/index.tsx formatEditorContext: hidden system-update text
   admitted before the corresponding user prompt. *)
let format_context selection =
  let selected = List.filter has_range_selection selection.ranges in
  match selected with
  | [] ->
      Printf.sprintf
        "<system-update>Note: The user opened the file \"%s\". This may or may not be relevant to the current task.</system-update>\n"
        selection.file_path
  | _ ->
      let multi = List.length selected > 1 in
      let ranges =
        List.mapi
          (fun index range ->
            let prefix =
              if multi then Printf.sprintf "Selection %d: " (index + 1) else ""
            in
            let label = Option.value (range_label range) ~default:"" in
            Printf.sprintf "Note: The user selected %s%s from \"%s\". ```%s```\n\n"
              prefix label selection.file_path range.text)
          selected
      in
      Printf.sprintf
        "<system-update>%s This may or may not be relevant to the current task.</system-update>\n"
        (String.concat "\n" ranges)

(* prompt/index.tsx editorSelectionLabel + editorFileLabel:
   basename, index.* keeps parent dir, first selected range label,
   +N for extra ranges. *)
let selection_label selection =
  match selection.ranges with
  | [] -> None
  | ranges ->
      let first =
        match List.find_opt has_range_selection ranges with
        | Some range -> range
        | None -> List.hd ranges
      in
      let parts =
        List.filter_map
          (fun part -> part)
          [
            range_label first;
            (if List.length ranges > 1 then
               Some (Printf.sprintf "+%d" (List.length ranges - 1))
             else None);
          ]
      in
      (match parts with [] -> None | _ -> Some (String.concat " " parts))

let file_label selection =
  let filename = Filename.basename selection.file_path in
  let is_index =
    String.length filename > 6
    && String.sub filename 0 6 = "index."
    && not (String.contains_from filename 6 '.')
    && not (String.contains_from filename 6 '/')
  in
  let file =
    if is_index then
      let parent = Filename.basename (Filename.dirname selection.file_path) in
      if parent = "" || parent = "." then filename else parent ^ "/" ^ filename
    else filename
  in
  file ^ Option.value (selection_label selection) ~default:""

(* editor.ts labelState *)
let label_state ~selection ~sent =
  match selection with None -> None_state | Some _ -> if sent then Sent else Pending

(* editor.ts EditorSelectionSchema decode: ranges form requires
   minLength 1; legacy form carries text+selection at top level. *)
let position_of_json json =
  match (Json.find "line" json, Json.find "character" json) with
  | Some line, Some character -> (
      match (Json.as_int line, Json.as_int character) with
      | Some line, Some character -> Some { line; character }
      | _ -> None)
  | _ -> None

let range_of_json json =
  match
    ( Json.find "text" json,
      Json.find "selection" json )
  with
  | Some text, Some sel -> (
      match
        ( Json.as_string text,
          Option.bind (Json.find "start" sel) position_of_json,
          Option.bind (Json.find "end" sel) position_of_json )
      with
      | Some text, Some start, Some end_ -> Some { text; start; end_ }
      | _ -> None)
  | _ -> None

let selection_of_json json =
  let source =
    match Option.bind (Json.find "source" json) Json.as_string with
    | Some ("websocket" | "zed" as value) -> Some value
    | _ -> None
  in
  match Option.bind (Json.find "filePath" json) Json.as_string with
  | None -> None
  | Some file_path -> (
      match Option.bind (Json.find "ranges" json) Json.as_array with
      | Some items when items <> [] ->
          let ranges = List.filter_map range_of_json items in
          if List.length ranges = List.length items then
            Some { file_path; source; ranges }
          else None
      | _ -> (
          match range_of_json json with
          | Some range -> Some { file_path; source; ranges = [ range ] }
          | None -> None))

(* --- store state machine (context/editor.ts store +
   component/prompt/index.tsx dismissedEditorSelectionKey) --- *)

type store = {
  selection : selection option;
  selection_sent : bool;
  dismissed_key : string option;
}

let empty_store = { selection = None; selection_sent = false; dismissed_key = None }

(* editor.ts setSelection: a changed selection key resets
   selectionSent; re-delivering the same selection keeps it. *)
let set_selection store selection =
  let changed =
    selection_key selection <> selection_key store.selection
  in
  {
    store with
    selection;
    selection_sent = (if changed then false else store.selection_sent);
  }

(* editor.ts clearSelection (the Zed poll keys it also resets are
   transport state, not store state). *)
let clear_selection store = set_selection store None

(* prompt/index.tsx editorContext memo: config.prompt.editor off
   hides the context, and a dismissed selection key stays hidden
   until a different selection arrives. *)
let visible_selection store ~enabled =
  if not enabled then None
  else
    match store.selection with
    | None -> None
    | Some selection ->
        if store.dismissed_key = Some (selection_key (Some selection))
        then None
        else Some selection

(* prompt/index.tsx dismissEditorContext: remember the visible
   selection's key ("" when none is visible), then clear. *)
let dismiss store ~enabled =
  let dismissed_key = selection_key (visible_selection store ~enabled) in
  clear_selection { store with dismissed_key = Some dismissed_key }

(* editor.ts markSelectionSent: no-op without a selection. *)
let mark_selection_sent store =
  if store.selection = None then store
  else { store with selection_sent = true }

(* editor.ts labelState reads the raw store selection, not the
   dismissed/config-filtered one. *)
let store_label_state store =
  label_state ~selection:store.selection ~sent:store.selection_sent

(* prompt/index.tsx submitInner pendingEditorSelection: the
   visible (config gate + dismissed key applied) selection, but
   only while labelState is "pending" -- an already-sent or
   dismissed selection admits nothing on the next submit, and a
   pending selection blocks queue delivery. *)
let pending_selection store ~enabled =
  if store_label_state store <> Pending then None
  else visible_selection store ~enabled

(* prompt/index.tsx editorFileLabelDisplay budget:
   max(12, min(48, floor(terminal width / 3))). *)
let label_max_width terminal_width =
  max 12 (min 48 (terminal_width / 3))

(* prompt/index.tsx prompt.footer.file default content: shown
   only while labelState is not "none", text is the visible
   selection's file label (undefined when dismissed or the
   config gate is off, which hides it), pending paints accent,
   sent paints muted -- the caller truncates to label_max_width
   and styles by the returned state. *)
let label_display store ~enabled =
  if store_label_state store = None_state then None
  else
    match visible_selection store ~enabled with
    | None -> None
    | Some selection ->
        Some (file_label selection, store_label_state store)
