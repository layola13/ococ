(* TUI dialogs beyond the select family, 1:1 opencode:
   ui/dialog-help.tsx, component/dialog-config.tsx (Settings),
   dialog-status.tsx, dialog-debug.tsx, dialog-variant.tsx,
   dialog-mcp.tsx, dialog-skill.tsx, dialog-session-rename.tsx,
   component/usage.tsx. Select-shaped dialogs reuse Tui_dialog;
   info panels render with the ui/dialog.tsx layout constants
   (width 60/88, top gap height/4, list inset 4, esc header).
   Pure state/step/render; effects (config save, mcp toggle,
   rename submit, clipboard) return as actions for the caller. *)

type mcp_server = {
  name : string;
  status : string; (* connected|failed|disabled|needs_auth|pending *)
  error : string option;
  integration_id : string option;
}

(* Rich panel line segment (dialog-status.tsx: colored bullet,
   bold name, muted detail). fg None = theme text.base. *)
type panel_segment = {
  seg_text : string;
  seg_fg : Tui_theme.color option;
  seg_bold : bool;
}

let segment ?fg ?(bold = false) seg_text = { seg_text; seg_fg = fg; seg_bold = bold }

(* Word-wrap rich segments to [width] cells (wrapMode="word"):
   greedy words, hard-break overlong words, explicit newlines
   break. A leading segment ending in a space (the status
   bullet "• ") sets the hanging indent for wrapped lines, so
   continuations align under the name, not the bullet
   (dialog-status.tsx row gap=1, bullet flexShrink=0). *)
let wrap_panel_segments ~width segments =
  if width <= 0 then [ segments ]
  else
    let hang =
      match segments with
      | first :: _
        when String.length first.seg_text > 0
             && first.seg_text.[String.length first.seg_text - 1] = ' ' ->
          Tui.text_width first.seg_text
      | _ -> 0
    in
    (* tokens: `Word seg | `Break *)
    let tokens =
      segments
      |> List.concat_map (fun seg ->
             seg.seg_text |> String.split_on_char '
'
             |> List.mapi (fun i part -> (i, part))
             |> List.concat_map (fun (i, part) ->
                    (if i > 0 then [ `Break ] else [])
                    @ (part |> String.split_on_char ' '
                       |> List.filter (( <> ) "")
                       |> List.map (fun word ->
                              `Word { seg with seg_text = word }))))
    in
    let rec hard_break word limit acc =
      if Tui.text_width word.seg_text <= limit then List.rev (word :: acc)
      else
        let head = Tui.truncate limit word.seg_text in
        (* a first glyph wider than the row lands whole; a byte
           split would corrupt its UTF-8 *)
        let head =
          if head <> "" then head
          else
            let decode = String.get_utf_8_uchar word.seg_text 0 in
            String.sub word.seg_text 0
              (max 1 (Uchar.utf_decode_length decode))
        in
        let rest =
          String.sub word.seg_text (String.length head)
            (String.length word.seg_text - String.length head)
        in
        if rest = "" then List.rev ({ word with seg_text = head } :: acc)
        else
          hard_break { word with seg_text = rest } (max 1 (width - hang))
            ({ word with seg_text = head } :: acc)
    in
    let lines, current, _ =
      List.fold_left
        (fun (lines, current, used) token ->
          match token with
          | `Break -> (List.rev current :: lines, [], hang)
          | `Word word ->
              let word_width = Tui.text_width word.seg_text in
              let space = if current = [] then 0 else 1 in
              if used + space + word_width <= width then
                let word =
                  if space = 1 then
                    { word with seg_text = " " ^ word.seg_text }
                  else word
                in
                (lines, word :: current, used + space + word_width)
              else if word_width <= width - hang then
                ( List.rev current :: lines,
                  [ word ],
                  hang + word_width )
              else
                (* overlong word: fill the current line's rest is
                   not word-wrap; break to a fresh line and
                   hard-break there *)
                let lines =
                  if current = [] then lines
                  else List.rev current :: lines
                in
                let pieces = hard_break word (max 1 (width - hang)) [] in
                let rec emit lines = function
                  | [] -> (lines, [], hang)
                  | [ last ] ->
                      ( lines,
                        [ last ],
                        hang + Tui.text_width last.seg_text )
                  | piece :: rest -> emit ([ piece ] :: lines) rest
                in
                emit lines pieces)
        ([], [], 0) tokens
    in
    let lines = List.rev (List.rev current :: lines) in
    (* hanging indent on continuation lines *)
    List.mapi
      (fun i line ->
        if i = 0 || hang = 0 || line = [] then line
        else segment (String.make hang ' ') :: line)
      lines

(* --- DialogHelp --- *)

let help_title = "Help"
let help_close_label = "esc/enter"

let help_text palette_shortcut =
  "Press " ^ palette_shortcut
  ^ " to see all available actions and commands in any context."

(* return/escape close; footer primary ok/enter *)
let help_step = function
  | Tui_dialog.Enter | Tui_dialog.Escape | Tui_dialog.Ctrl_c -> `Close
  | _ -> `Continue

(* --- DialogStatus --- *)

let status_title = "Status"

(* dialog-status.tsx detail Switch: connected / failed error /
   disabled / needs_auth error, fallback the raw status *)
let status_detail (server : mcp_server) =
  match server.status with
  | "connected" -> I18n.tr "Connected"
  | "failed" -> Option.value server.error ~default:""
  | "disabled" -> "Disabled in configuration"
  | "needs_auth" ->
      "Needs authentication: " ^ Option.value server.error ~default:""
  | other -> other

let status_header servers =
  Printf.sprintf "%d MCP server%s" (List.length servers)
    (if List.length servers = 1 then "" else "s")

let status_lines servers =
  match servers with
  | [] -> [ "No MCP servers" ]
  | _ ->
      status_header servers
      :: List.map
           (fun (server : mcp_server) ->
             "• " ^ server.name ^ " " ^ status_detail server)
           servers

(* dialog-status.tsx colors: bullet success/error/warning/muted
   by status, name bold text.base, detail text.muted *)
let status_segments theme servers =
  match servers with
  | [] -> [ [ segment "No MCP servers" ] ]
  | _ ->
      [ segment (status_header servers) ]
      :: List.map
           (fun (server : mcp_server) ->
             let bullet_fg =
               match server.status with
               | "connected" -> theme.Tui_theme.text_feedback_success.base
               | "failed" -> theme.Tui_theme.text_feedback_error.base
               | "needs_auth" -> theme.Tui_theme.text_feedback_warning.base
               | _ -> theme.Tui_theme.text_muted
             in
             [
               segment ~fg:bullet_fg "• ";
               segment ~bold:true server.name;
               segment ~fg:theme.Tui_theme.text_muted
                 (" " ^ status_detail server);
             ])
           servers

(* --- DialogDebug --- *)

let debug_title = "Debug"
let debug_description = "Share this when reporting an issue"
let debug_copied_toast = "Debug info copied to clipboard"
(* dialogs/{debug,message,error_details,execute}.rs copy():
   a failed clipboard write toasts this error and the copied
   mark never sticks *)
let copy_failed_toast = "Failed to copy to clipboard"

type debug_entry = { label : string; value : string }

let debug_entries ~version ~channel ~date ~os ~terminal ~session_id ~model =
  [
    { label = "Version"; value = version ^ " (" ^ channel ^ ")" };
    { label = "Date"; value = date };
    { label = "OS"; value = os };
    { label = "Terminal"; value = terminal };
    { label = "Session ID"; value = Option.value session_id ~default:"n/a" };
    { label = "Model"; value = Option.value model ~default:"n/a" };
  ]

(* dialog-debug.tsx entries(): Date is new Date().toISOString()
   at open, Session ID the route session (n/a on home), Model
   local.model.current() as provider/model (n/a unselected).
   The snapshot rows (Version/OS/Terminal) come from the data
   feed; these three refresh when the dialog opens, so a model
   switch or a tab move since the last refresh still reads
   current. *)
let debug_iso_of_ms ms =
  (* whole milliseconds first: float seconds lose the last
     millisecond to truncation at current epoch magnitudes *)
  let total = Int64.of_float (floor ms) in
  let seconds = Int64.to_float (Int64.div total 1000L) in
  let millis = Int64.to_int (Int64.rem total 1000L) in
  let tm = Unix.gmtime seconds in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ"
    (tm.Unix.tm_year + 1900) (tm.Unix.tm_mon + 1) tm.Unix.tm_mday
    tm.Unix.tm_hour tm.Unix.tm_min tm.Unix.tm_sec millis

let debug_entries_live entries ~date ~session_id ~model =
  List.map
    (fun entry ->
      match entry.label with
      | "Date" -> { entry with value = date }
      | "Session ID" ->
          { entry with value = Option.value session_id ~default:"n/a" }
      | "Model" ->
          { entry with value = Option.value model ~default:"n/a" }
      | _ -> entry)
    entries

let debug_copy_text entries =
  entries
  |> List.map (fun entry -> entry.label ^ ": " ^ entry.value)
  |> String.concat "\n"

let debug_lines entries =
  List.map
    (fun entry ->
      let label =
        entry.label ^ String.make (max 0 (10 - String.length entry.label)) ' '
      in
      label ^ " " ^ entry.value)
    entries

(* new-designs: c copies; legacy: return copies. The copied
   mark only ever sets (dialogs/debug.rs copied.set(true));
   copying again does not toggle it back off. *)
let debug_step ~new_designs _copied = function
  | Tui_dialog.Escape | Tui_dialog.Ctrl_c -> `Close
  | Tui_dialog.Char "c" when new_designs -> `Copy true
  | Tui_dialog.Enter when not new_designs -> `Copy true
  | _ -> `Continue

let debug_footer_action ~new_designs ~copied =
  ( (if copied then "✓ copied" else "copy"),
    if new_designs then "c" else "enter" )

(* --- DialogVariant --- *)

let variant_dialog ?theme ?color_enabled ?current ?(new_designs = true) variants =
  ignore new_designs;
  let options =
    Tui_dialog.make_item ~value:"default" ~title:"Default" ()
    :: (variants
       |> List.filter (fun variant -> variant <> "default")
       |> List.map (fun variant ->
              Tui_dialog.make_item ~value:variant ~title:variant ()))
  in
  Tui_dialog.create ?theme ?color_enabled
    ~current:(Option.value current ~default:"default")
    ~kind:Tui_dialog.Commands ~title:"Select variant"
    ~title_placeholder:"Search" ~flat:true
    (* dialogs/variant.rs render_filter = false *)
    ~render_filter:false options

(* variant.set(undefined) for default *)
let variant_value = function "default" -> None | variant -> Some variant

(* --- DialogSkill --- *)

type skill = { id : string; skill_name : string; description : string option }

type skill_load = Loading | Loaded of skill list | Failed of string

(* dialogs/skill.rs description split_whitespace().join(" "):
   Rust char::is_whitespace -- space, tab, LF, VT, FF, CR, NEL
   (U+0085) and the Unicode spaces, but not U+FEFF (JS \\s had
   it the other way round) *)
let collapse_ws text =
  let buffer = Buffer.create (String.length text) in
  let pending_space = ref false in
  let unicode_spaces =
    [
      "\xc2\xa0";
      "\xe1\x9a\x80";
      "\xe2\x80\x80";
      "\xe2\x80\x81";
      "\xe2\x80\x82";
      "\xe2\x80\x83";
      "\xe2\x80\x84";
      "\xe2\x80\x85";
      "\xe2\x80\x86";
      "\xe2\x80\x87";
      "\xe2\x80\x88";
      "\xe2\x80\x89";
      "\xe2\x80\x8a";
      "\xe2\x80\xa8";
      "\xe2\x80\xa9";
      "\xe2\x80\xaf";
      "\xe2\x81\x9f";
      "\xe3\x80\x80";
      "\xc2\x85";
    ]
  in
  let rec go i =
    if i < String.length text then
      let char = text.[i] in
      if
        List.mem char [ ' '; '\t'; '\n'; '\011'; '\012'; '\r' ]
      then begin
        pending_space := Buffer.length buffer > 0;
        go (i + 1)
      end
      else
        match
          List.find_opt
            (fun space ->
              i + String.length space <= String.length text
              && String.sub text i (String.length space) = space)
            unicode_spaces
        with
        | Some space ->
            pending_space := Buffer.length buffer > 0;
            go (i + String.length space)
        | None ->
            if !pending_space then Buffer.add_char buffer ' ';
            pending_space := false;
            Buffer.add_char buffer char;
            go (i + 1)
  in
  go 0;
  Buffer.contents buffer

(* JS String.length / padEnd count UTF-16 code units *)
let utf16_length text =
  let rec go i acc =
    if i >= String.length text then acc
    else
      let byte = Char.code text.[i] in
      if byte < 0x80 then go (i + 1) (acc + 1)
      else if byte < 0xe0 then go (i + 2) (acc + 1)
      else if byte < 0xf0 then go (i + 3) (acc + 1)
      else go (i + 4) (acc + 2)
  in
  go 0 0

let skill_dialog ?theme ?color_enabled load =
  let options =
    match load with
    | Loaded skills ->
        (* dialogs/skill.rs pads titles to the widest name in
           characters (format {:<width$}), not UTF-16 units *)
        let char_length text = List.length (Fuzzy.codepoints text) in
        let max_width =
          List.fold_left
            (fun acc skill -> max acc (char_length skill.skill_name))
            0 skills
        in
        skills
        |> List.map (fun skill ->
               let title =
                 skill.skill_name
                 ^ String.make
                     (max_width - char_length skill.skill_name)
                     ' '
               in
               let description =
                 match skill.description with
                 | Some text ->
                     let text = collapse_ws text in
                     if text = "" then None else Some text
                 | None -> None
               in
               Tui_dialog.make_item ~value:skill.id ~title ?description ())
    | Loading | Failed _ -> []
  in
  (* dialog-skill.tsx: no placeholder (default "Search"),
     renderFilter off while loading/error, empty/noMatch views *)
  let empty_view, render_filter =
    match load with
    | Loading -> ("Loading skills\xe2\x80\xa6", false)
    | Failed message ->
        ( "Could not load skills\n" ^ message
          ^ "\nClose and reopen Skills to try again.",
          false )
    | Loaded _ -> ("No skills available", true)
  in
  Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
    ~title:(I18n.tr "Skills") ~title_placeholder:(I18n.tr "Search")
    ~size:Tui_dialog.Large ~empty_view
    ~no_match_view:"No skills found" ~render_filter
    ~locked:(match load with Loaded _ -> false | Loading | Failed _ -> true)
    (* dialogs/skill.rs sets no option detail and ui/select.rs has
       no clipped-description detail: a long description clips on
       the row, with no reserved area below the list *)
    options

let skill_empty_lines = function
  | Loading -> [ "Loading skills…" ]
  | Failed message ->
      [
        "Could not load skills";
        message;
        "Close and reopen Skills to try again.";
      ]
  | Loaded [] -> [ "No skills available" ]
  | Loaded _ -> []

let skill_no_match = "No skills found"

(* --- DialogMcp --- *)

let mcp_status_label ~loading (server : mcp_server) =
  if loading || server.status = "pending" then "Connecting …"
  else
    match server.status with
    | "connected" -> "Connected ✓"
    | "failed" -> "Failed !"
    | "needs_auth" -> "Sign in required →"
    | _ -> "Disabled ○"

let mcp_toggle_title (server : mcp_server option) =
  match server with
  | Some { status = "connected"; _ } -> "disconnect"
  | Some { status = "failed"; _ } -> "retry"
  | Some { status = "needs_auth"; _ } -> "sign in"
  | _ -> "connect"

(* dialog-mcp.tsx actions/footerHints: toggle (dialog.mcp.toggle,
   primary, title by focused status) then view error enter when
   the focused server has an error. dialog-select.tsx
   visibleActions drops an action whose shortcut label is empty
   (unbound), keeping only the footer hints. *)
let mcp_footer_actions ?(toggle_key = Some "space")
    (servers : mcp_server list) focused =
  (* dialogs/mcp.rs focused(): the selected row only; with no
     selection the toggle reads "connect" and no view-error hint
     shows (toggle_title(None) / dynamic_hints). A focused name
     that is no longer listed (the initial server after a
     sign-in return, a removed server on refresh) leaves the
     select on its first row, so the footer follows that row:
     servers() sorts by name. *)
  let server =
    match focused with
    | Some name -> (
        match List.find_opt (fun s -> s.name = name) servers with
        | Some _ as found -> found
        | None ->
            List.stable_sort
              (fun (a : mcp_server) (b : mcp_server) ->
                String.compare a.name b.name)
              servers
            |> (function server :: _ -> Some server | [] -> None))
    | None -> None
  in
  (match toggle_key with
   | Some key -> [ (mcp_toggle_title server, key) ]
   | None -> [])
  @ (match server with
     (* dialogs/mcp.rs focused_error/status_error: a failed or
        needs_auth server always carries an error to view (the
        detail falls back to "Unknown MCP connection error"), so
        the hint does not wait on the error text being present;
        enter starts sign-in for auth-gated integrations instead
        of showing the auth reason *)
     | Some { status = "failed"; _ }
     | Some { status = "needs_auth"; integration_id = None; _ } ->
         [ ("view error", "enter") ]
     | _ -> [])

let mcp_dialog ?theme ?color_enabled ?initial ?(loading = [])
    ?(new_designs = true) ?toggle_key (servers : mcp_server list) =
  let servers =
    List.stable_sort (fun (a : mcp_server) (b : mcp_server) -> compare a.name b.name) servers
  in
  let options =
    servers
    |> List.map (fun (server : mcp_server) ->
           (* dialogs/mcp.rs footer_color: pending/loading muted,
              connected success, failed error, needs_auth warning;
              the footer text itself is never bold *)
           let pending =
             List.mem server.name loading || server.status = "pending"
           in
           Tui_dialog.make_item ~value:server.name ~title:server.name
             ~footer:(mcp_status_label ~loading:(List.mem server.name loading) server)
             ~footer_success:(not pending && server.status = "connected")
             ~footer_danger:(not pending && server.status = "failed")
             ~footer_warning:(not pending && server.status = "needs_auth")
             ())
  in
  (* focusTarget=initialServer, no current marker; the footer
     follows the row focused on open (initial, else the first
     server in sorted order) *)
  let focused =
    match initial with
    | Some _ as name -> name
    | None -> (
        match servers with
        | server :: _ -> Some server.name
        | [] -> None)
  in
  (* dialogs/mcp.rs: no focusTarget/current -- the initial
     server is move_to'd after the select is built (selected and
     centered on open), so clearing a filter preserves the
     filtered row instead of reselecting the initial server *)
  let dialog =
    Tui_dialog.create ?theme ?color_enabled ~new_designs
      ~preserve_selection:true
      ~kind:Tui_dialog.Commands ~title:(I18n.tr "MCP servers")
      ~title_placeholder:"Search MCP servers" ~search_in_title:true
      ~footer_actions:(mcp_footer_actions ?toggle_key servers focused)
      options
  in
  match initial with
  | None -> dialog
  | Some name -> (
      let rec find index = function
        | [] -> None
        | (item : Tui_dialog.item) :: rest ->
            if item.value = name then Some index else find (index + 1) rest
      in
      match find 0 options with
      | Some index ->
          {
            dialog with
            Tui_dialog.selected = index;
            navigated = true;
            scroll_reveal = true;
            scroll_center = true;
          }
      | None -> dialog)

type mcp_select =
  | Mcp_sign_in of string (* integrationID *)
  | Mcp_detail of mcp_server
  | Mcp_nothing

let mcp_select (servers : mcp_server list) name =
  match List.find_opt (fun server -> server.name = name) servers with
  | None -> Mcp_nothing
  | Some server -> (
      match (server.status, server.integration_id) with
      | "needs_auth", Some integration -> Mcp_sign_in integration
      (* dialogs/mcp.rs select: status_error is Some for every
         failed/needs_auth server, error text or not *)
      | ("failed" | "needs_auth"), _ -> Mcp_detail server
      | _ -> Mcp_nothing)

(* --- DialogConfig (Settings) --- *)

type setting_value = SBool of bool | SString of string | SNumber of float

type setting = {
  title : string;
  category : string;
  path : string list;
  description : string;
  default : setting_value;
  rich_media_default : setting_value option;
  values : setting_value list option;
  labels : string list option;
  step : float option;
  min_value : float option;
  max_value : float option;
  format : (setting_value -> string) option;
  keywords : string list;
  opens_picker : bool; (* theme.name opens DialogThemeList *)
}

let setting ?rich_media_default ?values ?labels ?step ?min_value ?max_value
    ?format ?(keywords = []) ?(opens_picker = false) ~title ~category ~path
    ~description ~default () =
  {
    title;
    category;
    path;
    description;
    default;
    rich_media_default;
    values;
    labels;
    step;
    min_value;
    max_value;
    format;
    keywords;
    opens_picker;
  }

(* dialog-config.tsx Copy behavior default: win32 manual, else select *)
let copy_behavior_default ~windows =
  SString (if windows then "manual" else "select")

let bool_values = [ SBool false; SBool true ]
let bool_labels = [ "off"; "on" ]
let strings values = List.map (fun value -> SString value) values

(* JS String(number): NaN/Infinity spelled out, else the shortest
   round-trip decimal (number_to_string). *)
let js_number value =
  if Float.is_nan value then "NaN"
  else if value = Float.infinity then "Infinity"
  else if value = Float.neg_infinity then "-Infinity"
  else Json.js_number_text value

(* dialog-config.tsx settings registry, verbatim order *)
let settings =
  [
    setting ~title:"Theme" ~category:"Appearance" ~path:[ "theme"; "name" ]
      ~description:"Color theme used across the interface"
      ~default:(SString "opencode") ~keywords:[ "color scheme"; "colors" ]
      ~opens_picker:true ();
    setting ~title:"Color mode" ~category:"Appearance"
      ~path:[ "theme"; "mode" ]
      ~description:"Dark or light variant, or follow the system"
      ~default:(SString "system") ~values:(strings [ "system"; "dark"; "light" ])
      ~keywords:[ "dark mode"; "light mode"; "system theme" ] ();
    setting ~title:"Animations" ~category:"Appearance" ~path:[ "animations" ]
      ~description:"Whether spinners and transitions animate"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "motion"; "effects" ] ();
    setting ~title:"Sidebar" ~category:"Session" ~path:[ "session"; "sidebar" ]
      ~description:"Whether the sidebar shows when there is room"
      ~default:(SString "auto") ~values:(strings [ "hide"; "auto" ])
      ~keywords:[ "side panel" ] ();
    setting ~title:"Scrollbar" ~category:"Session"
      ~path:[ "session"; "scrollbar" ]
      ~description:"Whether a scrollbar is shown next to the chat"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "scroll bar" ] ();
    setting ~title:"Scroll on send" ~category:"Session"
      ~path:[ "session"; "submit_scroll" ]
      ~description:"Whether sending a prompt jumps to the latest message"
      ~default:(SString "bottom") ~values:(strings [ "bottom"; "keep" ])
      ~labels:[ "jump to latest"; "keep position" ]
      ~keywords:[ "submit"; "scroll position"; "jump to latest"; "follow" ] ();
    setting ~title:"Thinking" ~category:"Session"
      ~path:[ "session"; "thinking" ]
      ~description:"Whether model thinking is shown in the chat"
      ~default:(SString "hide") ~values:(strings [ "hide"; "show" ])
      ~keywords:[ "reasoning"; "chain of thought" ] ();
    setting ~title:"Markdown" ~category:"Session"
      ~path:[ "session"; "markdown" ]
      ~description:"Whether chat markdown is rendered or shown as source"
      ~default:(SString "rendered") ~values:(strings [ "source"; "rendered" ])
      ~keywords:[ "syntax"; "concealment"; "rendering" ] ();
    setting ~title:"Tool grouping" ~category:"Session"
      ~path:[ "session"; "grouping" ]
      ~description:"Whether consecutive reads and searches are grouped"
      ~default:(SString "auto") ~values:(strings [ "none"; "auto" ])
      ~keywords:[ "transcript"; "messages"; "reads"; "searches" ] ();
    setting ~title:"Verbosity" ~category:"Session"
      ~path:[ "session"; "verbosity" ]
      ~description:"How much tool activity is shown in the chat"
      ~default:(SString "low") ~values:(strings [ "low"; "medium"; "high" ])
      ~keywords:[ "detail"; "activity"; "summary"; "transcript" ] ();
    setting ~title:"Transcript images" ~category:"Session"
      ~path:[ "session"; "image_preview" ]
      ~description:"Whether images are shown in the chat"
      ~default:(SBool false) ~rich_media_default:(SBool true)
      ~values:bool_values ~labels:bool_labels
      ~keywords:[ "attachments"; "images"; "tool output" ] ();
    setting ~title:"TPS" ~category:"Session" ~path:[ "session"; "tps" ]
      ~description:"Whether tokens per second are shown for responses"
      ~default:(SBool true) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "tokens per second"; "throughput" ] ();
    setting ~title:"Session cost" ~category:"Session"
      ~path:[ "session"; "footer_cost" ]
      ~description:"Whether the session's cost is shown in the footer"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "spend"; "cost"; "price"; "footer"; "money" ] ();
    setting ~title:"New session location" ~category:"Session"
      ~path:[ "session"; "new_location" ]
      ~description:"Directory new sessions start in"
      ~default:(SString "launch") ~values:(strings [ "launch"; "inherit" ])
      ~labels:[ "launch directory"; "active session" ]
      ~keywords:[ "directory"; "cwd"; "inherit" ] ();
    setting ~title:"Permissions" ~category:"Session"
      ~path:[ "session"; "permissions" ]
      ~description:"Whether permission requests ask you or auto accept"
      ~default:(SString "prompt") ~values:(strings [ "prompt"; "autoaccept" ])
      ~labels:[ "prompt"; "auto accept" ]
      ~keywords:[ "approve"; "accept"; "permission requests" ] ();
    setting ~title:"Mode" ~category:"Tabs" ~path:[ "tabs"; "mode" ]
      ~description:"Whether sessions open in tabs" ~default:(SString "auto")
      ~values:(strings [ "off"; "on"; "auto" ]) ();
    setting ~title:"Scope" ~category:"Tabs" ~path:[ "tabs"; "scope" ]
      ~description:"Whether tabs are per directory or shared everywhere"
      ~default:(SString "cwd") ~values:(strings [ "cwd"; "global" ])
      ~labels:[ "current directory"; "global" ] ();
    setting ~title:"Layout" ~category:"Tabs" ~path:[ "tabs"; "layout" ]
      ~description:"Whether tabs run along the top or down the side"
      ~default:(SString "horizontal")
      ~values:(strings [ "horizontal"; "vertical" ])
      ~keywords:[ "sidebar"; "orientation"; "left" ] ();
    setting ~title:"Indicators" ~category:"Tabs" ~path:[ "tabs"; "indicators" ]
      ~description:"Whether tabs show status icons or always numbers"
      ~default:(SString "status") ~values:(strings [ "status"; "numbers" ])
      ~labels:[ "status icons"; "always show numbers" ]
      ~keywords:[ "tab numbers"; "number mode"; "status icons" ] ();
    setting ~title:"Layout" ~category:"Diffs" ~path:[ "diffs"; "view" ]
      ~description:"Whether diffs are side by side or in one column"
      ~default:(SString "auto") ~values:(strings [ "auto"; "split"; "unified" ])
      ~keywords:[ "diff layout"; "split diff"; "unified diff" ] ();
    setting ~title:"Wrapping" ~category:"Diffs" ~path:[ "diffs"; "wrap" ]
      ~description:"Whether long lines in diffs wrap"
      ~default:(SString "word") ~values:(strings [ "none"; "word" ])
      ~keywords:[ "diff wrap"; "word wrap"; "line wrap" ] ();
    setting ~title:"File tree" ~category:"Diffs" ~path:[ "diffs"; "tree" ]
      ~description:"Whether a file tree is shown next to diffs"
      ~default:(SBool true) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "diff files" ] ();
    setting ~title:"Single patch" ~category:"Diffs" ~path:[ "diffs"; "single" ]
      ~description:"Whether diffs show one file at a time"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "one file"; "selected file" ] ();
    setting ~title:"Scroll speed" ~category:"Input" ~path:[ "scroll"; "speed" ]
      ~description:"How far each scroll step moves" ~default:(SNumber 3.0)
      ~step:0.25 ~min_value:0.25 ~max_value:10.0
      ~format:(function
        | SNumber value when Float.is_nan value -> "NaN"
        | SNumber value -> Printf.sprintf "%.2f" value
        | _ -> "NaN")
      ~keywords:[ "scrolling" ] ();
    setting ~title:"Acceleration" ~category:"Input"
      ~path:[ "scroll"; "acceleration" ]
      ~description:"Whether scrolling speeds up the faster you scroll"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "scroll acceleration" ] ();
    setting ~title:"Mouse" ~category:"Input" ~path:[ "mouse" ]
      ~description:"Whether the interface responds to the mouse"
      ~default:(SBool true) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "mouse capture" ] ();
    setting ~title:"Editor context" ~category:"Input"
      ~path:[ "prompt"; "editor" ]
      ~description:"Whether your editor's selection is added to prompts"
      ~default:(SBool true) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "file context"; "prompt context"; "editor selection" ] ();
    setting ~title:"Large pastes" ~category:"Input" ~path:[ "prompt"; "paste" ]
      ~description:"Whether large pastes are summarized or shown in full"
      ~default:(SString "compact") ~values:(strings [ "compact"; "full" ])
      ~keywords:[ "paste summary"; "clipboard"; "pasted content" ] ();
    setting ~title:"Image previews" ~category:"Input"
      ~path:[ "prompt"; "image_preview" ]
      ~description:"Whether attached images are previewed in the prompt"
      ~default:(SBool false) ~rich_media_default:(SBool true)
      ~values:bool_values ~labels:bool_labels
      ~keywords:[ "attachments"; "clipboard"; "images"; "prompt" ] ();
    setting ~title:"Shortcut hints" ~category:"Input"
      ~path:[ "prompt"; "hints" ]
      ~description:"Whether agent and command shortcuts are shown under the prompt"
      ~default:(SBool true) ~values:bool_values ~labels:bool_labels
      ~keywords:
        [ "footer hints"; "keybind hints"; "tab agents"; "ctrl+p commands";
          "prompt" ]
      ();
    setting ~title:"Leader timeout" ~category:"Input"
      ~path:[ "leader"; "timeout" ]
      ~description:"How long the leader key waits for the next key"
      ~default:(SNumber 2000.0) ~step:250.0 ~min_value:250.0
      ~max_value:10000.0
      ~format:(function
        | SNumber value -> js_number value ^ " ms"
        | _ -> "NaN ms")
      ~keywords:[ "leader key"; "shortcut timeout" ] ();
    setting ~title:"Notifications" ~category:"Alerts"
      ~path:[ "attention"; "notifications" ]
      ~description:"Whether to notify when a session needs attention"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "system notifications"; "desktop notifications"; "alerts" ]
      ();
    setting ~title:"Sounds" ~category:"Alerts" ~path:[ "attention"; "sound" ]
      ~description:"Whether a sound plays when a session needs attention"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "audio"; "sound effects"; "alerts" ] ();
    setting ~title:"Volume" ~category:"Alerts" ~path:[ "attention"; "volume" ]
      ~description:"Volume of alert sounds" ~default:(SNumber 0.4) ~step:0.1
      ~min_value:0.0 ~max_value:1.0
      ~format:(function
        | SNumber value when Float.is_nan value -> "NaN%"
        | SNumber value when value = Float.infinity -> "inf%"
        | SNumber value when value = Float.neg_infinity -> "-inf%"
        | SNumber value ->
            (* dialogs/settings.rs: format!("{}%", (value * 100.0
               + 0.5).floor()) -- Math.round halves up, and the
               f64 Display of the integral result, which keeps
               every digit past int range instead of wrapping *)
            Printf.sprintf "%.0f%%"
              (Float.floor ((value *. 100.0) +. 0.5))
        | _ -> "NaN%")
      ~keywords:[ "sound volume"; "audio volume" ] ();
    setting ~title:"Release highlights" ~category:"Alerts"
      ~path:[ "highlights" ]
      ~description:"Whether release highlights are shown after an update"
      ~default:(SBool true) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "what's new"; "changelog"; "release notes" ] ();
    setting ~title:"Window title" ~category:"Terminal"
      ~path:[ "terminal"; "title" ]
      ~description:"Whether the window title shows the current session"
      ~default:(SBool true) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "terminal title"; "tab title" ] ();
    setting ~title:"Copy behavior" ~category:"Terminal"
      ~path:[ "terminal"; "copy" ]
      ~description:"Whether selecting text copies it"
      ~default:(copy_behavior_default ~windows:Platform.is_windows)
      ~values:(strings [ "manual"; "select" ])
      ~keywords:[ "selection"; "clipboard" ] ();
    setting ~title:"Developer tools" ~category:"Debug"
      ~path:[ "debug"; "devtools" ]
      ~description:"Whether the developer tools bar is shown"
      ~default:(SBool false) ~values:bool_values ~labels:bool_labels
      ~keywords:[ "debug bar"; "developer tools" ] ();
  ]

let setting_id setting = String.concat "." setting.path

let setting_value ?(rich_media = false) stored setting =
  match stored with
  | Some value -> value
  | None -> (
      match (rich_media, setting.rich_media_default) with
      | true, Some value -> value
      | _ -> setting.default)

let setting_display ?(rich_media = false) stored setting =
  let current = setting_value ~rich_media stored setting in
  match setting.format with
  | Some format -> format current
  | None -> (
      match setting.values with
      | None -> (
          match current with
          | SBool value -> string_of_bool value
          | SString value -> value
          | SNumber value -> js_number value)
      | Some values -> (
          let rec index_of index = function
            | [] -> None
            | value :: rest ->
                if value = current then Some index
                else index_of (index + 1) rest
          in
          match index_of 0 values with
          | None -> (
              match current with
              | SBool value -> string_of_bool value
              | SString value -> value
              | SNumber value -> js_number value)
          | Some index -> (
              match setting.labels with
              | Some labels when index < List.length labels ->
                  List.nth labels index
              | _ -> (
                  match current with
                  | SBool value -> string_of_bool value
                  | SString value -> value
                  | SNumber value -> js_number value))))

(* change(direction): cycle values with wrap, or step clamped;
   None when unchanged (saving/no-op in the original) *)
let setting_change ?theme_names ?(rich_media = false) stored setting
    direction =
  let current = setting_value ~rich_media stored setting in
  let choices =
    if setting_id setting = "theme.name" then
      Option.map
        (fun names ->
          (* dialogs/settings.rs values(): sort_by_key(lowercase),
             as in the theme list *)
          names |> Fuzzy.sort_lowercase |> strings)
        theme_names
    else setting.values
  in
  match choices with
  | Some choices ->
      let count = List.length choices in
      if count = 0 then None
      else
        let rec index_of index = function
          | [] -> -1
          | value :: rest ->
              if value = current then index else index_of (index + 1) rest
        in
        let next =
          List.nth choices
            (((index_of 0 choices + direction) mod count + count) mod count)
        in
        if next = current then None else Some next
  | None -> (
      match (setting.step, setting.min_value, setting.max_value) with
      | Some step, Some min_value, Some max_value ->
          (* dialogs/settings.rs change: a non-number stored value
             reads as NaN (as_f64), and Rust f64::max/min drop the
             NaN, so the step lands on the range minimum instead
             of doing nothing or writing NaN *)
          let value =
            match current with SNumber value -> value | _ -> Float.nan
          in
          let stepped = value +. (float_of_int direction *. step) in
          let next =
            if Float.is_nan stepped then min_value
            else Float.min max_value (Float.max min_value stepped)
          in
          if next = value then None else Some (SNumber next)
      | _ -> None)

let config_dialog ?theme ?color_enabled ?current ?selected_id
    ?(new_designs = true) ?(rich_media = false) ?theme_name ~stored () =
  (* value(): theme.name names themes.selected (alias-resolved),
     not the raw stored config value *)
  let stored setting =
    match (setting_id setting, theme_name) with
    | "theme.name", Some name -> Some (SString name)
    | _ -> stored setting
  in
  (* dialog-config.tsx: new designs show the selected setting
     description in the detail area and a DialogSelectChoice
     footer (selected: \xe2\x80\xb9 value \xe2\x80\xba, theme: value \xe2\x86\xb5;
     unselected padded), no current marker, no footer hints.
     Legacy: current marker + change \xe2\x86\x90/\xe2\x86\x92 hint. *)
  (* dialog-config.tsx current index is
     max(0, findIndex(id)) and dialogs/settings.rs show() is
     position(...).unwrap_or(0): an absent or unknown current
     id opens on the first setting, focused (and marked
     current in the legacy design), and clearing the filter
     reselects it. The selected signal starts there too, so
     its choice footer is active on open, before any move. *)
  let current_index =
    let rec find index = function
      | [] -> 0
      | setting :: rest ->
          if Some (setting_id setting) = current then index
          else find (index + 1) rest
    in
    find 0 settings
  in
  let selected_id =
    match selected_id with
    | Some _ as value -> value
    | None -> Some (setting_id (List.nth settings current_index))
  in
  let options =
    settings
    |> List.mapi (fun index setting ->
           let value =
             I18n.tr
               (setting_display ~rich_media (stored setting)
                  setting)
           in
           (* DialogSelectChoice: active open "  value \xe2\x86\xb5",
              active cycle "\xe2\x80\xb9 value \xe2\x80\xba", inactive padded;
              footerOverhang 2 under new designs *)
           let footer =
             if not new_designs then value
             else if selected_id = Some (setting_id setting) then
               if setting.opens_picker then "  " ^ value ^ " \xe2\x86\xb5"
               else "\xe2\x80\xb9 " ^ value ^ " \xe2\x80\xba"
             else "  " ^ value ^ "  "
           in
           Tui_dialog.make_item
             ~value:(string_of_int index)
             ~title:(I18n.tr setting.title)
             ~category:(I18n.tr setting.category)
             ~search_text:(String.concat " " setting.keywords)
             ~footer ~choice_footer:new_designs
             ~footer_overhang:(if new_designs then 2 else 0)
             ?detail:
               (if new_designs then Some (I18n.tr setting.description)
                else None)
             ())
  in
  (* focusTarget=current in both designs, centered on open:
     create selects it in grouped order and navigated stays
     false, so the layout centers it like scrollAfterLayout *)
  Tui_dialog.create ?theme ?color_enabled ~new_designs
    ?current:
      (if new_designs then None else Some (string_of_int current_index))
    ~focus_target:(string_of_int current_index) ~preserve_selection:true
    ~kind:Tui_dialog.Commands ~title:(I18n.tr "Settings")
    ~title_placeholder:(I18n.tr "Search settings")
    ~filter_threshold:0.7
    ~search_in_title:true
    ~footer_actions:
      (if new_designs then []
       else [ (I18n.tr "change", "\xe2\x86\x90/\xe2\x86\x92") ])
    options

(* --- DialogSessionRename (ui/dialog-prompt) --- *)

let rename_title = "Rename session"
let rename_placeholder = "Session title"

let rename_confirm value =
  (* dialogs/rename.rs: value.trim() is Rust whitespace *)
  let title = Fuzzy.trim_rust value in
  if title = "" then None else Some title

let rename_error message = "Failed to rename session: " ^ message

(* --- DialogUsage --- *)

let usage_title = "Usage"
let usage_loading = "Loading…"

let usage_no_limits model_name = "No limits apply to " ^ model_name ^ "."


(* Structured DialogUsage rows (component/usage.tsx): Go windows
   first under "OpenCode Go" (description resets..., footer percent
   used, error-colored when limited), then model rows under
   (I18n.tr "Console limits") when Go exists; a model row's "$X left" footer
   shows only while selected and is error-colored at out/reached.
   Selecting a model row opens DialogUsageModel. *)
(* DialogUsageModel: every limit on one model, the binding one
   marked. [limits] are (spent, budget, scope) preformatted. *)
type usage_model_detail = {
  model_name : string;
  left : string option; (* "$X" *)
  resets : string option;
  short : bool; (* out / reached: remaining in error color *)
  reached : bool;
  limits : (string * string * string) list;
}

type usage_row = {
  usage_value : string; (* go:<window> or provider/model *)
  usage_title : string;
  usage_category : string option;
  usage_description : string option;
  usage_footer : string option;
  (* exact remaining dollars behind the "$X left" footer, so the
     sidebar Limit row need not re-parse the formatted text
     (formatDollars drops cents/grouping/sub-cent detail) *)
  usage_left : float option;
  usage_footer_danger : bool;
  usage_footer_selected_only : bool;
  (* prompt metadata limitLabel (component/usage.tsx): text and
     danger, present only once the model runs low; the sidebar
     shows [usage_left] whenever a limit applies, the prompt row
     only this label *)
  usage_label : (string * bool) option;
  (* DialogUsageModel payload for a model row *)
  usage_detail : usage_model_detail option;
}

let usage_row ?category ?description ?footer ?left ?(footer_danger = false)
    ?(footer_selected_only = false) ?label ?detail ~value ~title () =
  {
    usage_value = value;
    usage_title = title;
    usage_category = category;
    usage_description = description;
    usage_footer = footer;
    usage_left = left;
    usage_footer_danger = footer_danger;
    usage_footer_selected_only = footer_selected_only;
    usage_label = label;
    usage_detail = detail;
  }

type usage_view =
  | Usage_loading_view
  | Usage_signed_out_view
  | Usage_limits_view of { description : string; rows : usage_row list }
  | Usage_lines_view of string list

let usage_signed_out_text =
  "Sign in to OpenCode Console with /connect to see your workspace's \
   usage limits."

let usage_empty_text =
  "No limits apply to your models. Paid models stop only if the \
   workspace runs out of credits."

let usage_dialog ?theme ?color_enabled ~description rows =
  let options =
    rows
    |> List.map (fun row ->
           Tui_dialog.make_item ~value:row.usage_value
             ~title:row.usage_title ?category:row.usage_category
             ?description:row.usage_description ?footer:row.usage_footer
             ~footer_danger:row.usage_footer_danger
             ~footer_selected_only:row.usage_footer_selected_only ())
  in
  Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
    ~title:usage_title ~title_placeholder:"Search models"
    ?description:(if description = "" then None else Some description)
    ~empty_view:usage_empty_text options

(* --- info panel rendering (ui/dialog.tsx DialogLayout) --- *)

type panel = {
  title : string;
  title_prefix : string option;
      (* muted title lead-in (automations detail breadcrumb) *)
  footer_action_colors : (string * Tui_theme.color) list;
      (* footer action color by key label (armed delete) *)
  close_label : string;
  lines : string list;
  rich_lines : panel_segment list list option;
  muted_lines : int list; (* line indices in muted color *)
  footer_actions : (string * string) list;
  footer_secondary : int; (* leading actions on the left *)
  size : Tui_dialog.size;
  new_designs : bool;
  theme : Tui_theme.t;
  color_enabled : bool;
}

let make_panel ?(close_label = "esc") ?(footer_actions = [])
    ?(footer_secondary = 0) ?(muted_lines = []) ?rich_lines ?title_prefix
    ?(footer_action_colors = [])
    ?(size = Tui_dialog.Medium) ?(new_designs = true)
    ?(theme = Tui_theme.default) ?(color_enabled = true) ~title lines =
  {
    title;
    title_prefix;
    footer_action_colors;
    close_label;
    lines;
    rich_lines;
    muted_lines;
    footer_actions;
    footer_secondary;
    size;
    new_designs;
    theme;
    color_enabled;
  }

let help_panel ?theme ?color_enabled palette_shortcut =
  make_panel ?theme ?color_enabled ~title:help_title
    ~close_label:help_close_label
    ~footer_actions:[ ("ok", "enter") ]
    [ help_text palette_shortcut ]

let status_panel ?theme ?color_enabled ?(new_designs = true) servers =
  let theme_value = Option.value theme ~default:Tui_theme.default in
  make_panel ?theme ?color_enabled ~new_designs ~title:status_title
    ~rich_lines:(status_segments theme_value servers)
    (status_lines servers)

let debug_panel ?theme ?color_enabled ~new_designs ~copied entries =
  make_panel ?theme ?color_enabled ~title:debug_title
    ~size:Tui_dialog.Large
    ~footer_actions:[ debug_footer_action ~new_designs ~copied ]
    (debug_lines entries)

let usage_panel ?theme ?color_enabled lines =
  make_panel ?theme ?color_enabled ~title:usage_title lines

let render_panel_lines ~width ~height (panel : panel) =
  let theme = panel.theme in
  let width = max 1 width and height = max 1 height in
  let box_width =
    min (Tui_dialog.dialog_width panel.size) (max 1 (width - 2))
  in
  let left = max 0 ((width - box_width) / 2) in
  let top = int_of_float (Float.ceil (float_of_int height /. 4.0)) in
  let bg = theme.dialog_background_base in
  let styled = Tui_theme.style ~enabled:panel.color_enabled in
  let blank = String.make width ' ' in
  let dialog_line segments =
    let rendered = String.concat "" (List.map snd segments) in
    let visible = List.fold_left (fun acc (w, _) -> acc + w) 0 segments in
    String.make left ' ' ^ rendered
    ^ styled ~bg (String.make (max 0 (box_width - visible)) ' ')
    ^ String.make (max 0 (width - left - box_width)) ' '
  in
  let inset = Tui_dialog.dialog_inset in
  let header =
    let inner = box_width - (inset * 2) in
    let prefix = Option.value panel.title_prefix ~default:"" in
    let shown =
      Tui.truncate
        (max 0
           (inner - String.length panel.close_label - 1
           - Tui.text_width prefix))
        panel.title
    in
    let gap =
      max 1
        (inner - Tui.text_width prefix - Tui.text_width shown
        - String.length panel.close_label)
    in
    dialog_line
      [
        (inset, styled ~bg (String.make inset ' '));
        ( Tui.text_width prefix,
          styled ~fg:theme.text_muted ~bg prefix );
        ( Tui.text_width shown,
          styled ~fg:theme.text_base ~bg ~bold:(not panel.new_designs) shown );
        (gap, styled ~bg (String.make gap ' '));
        ( String.length panel.close_label,
          styled ~fg:theme.text_muted ~bg panel.close_label );
      ]
  in
  let body =
    match panel.rich_lines with
    | Some rich ->
        rich
        |> List.concat_map (fun segments ->
               wrap_panel_segments
                 ~width:(max 1 (box_width - (inset * 2)))
                 segments)
        |> List.map (fun segments ->
               dialog_line
                 ((inset, styled ~bg (String.make inset ' '))
                  :: List.map
                       (fun seg ->
                         ( Tui.text_width seg.seg_text,
                           styled
                             ~fg:(Option.value seg.seg_fg ~default:theme.text_base)
                             ~bg ~bold:seg.seg_bold seg.seg_text ))
                       segments))
    | None ->
        panel.lines
        |> List.mapi (fun index line ->
               let visible = Tui.truncate (box_width - (inset * 2)) line in
               let fg =
                 if List.mem index panel.muted_lines then theme.text_muted
                 else theme.text_base
               in
               dialog_line
                 [
                   (inset, styled ~bg (String.make inset ' '));
                   (Tui.text_width visible, styled ~fg ~bg visible);
                 ])
  in
  let footer =
    match panel.footer_actions with
    | [] -> []
    | actions ->
        let band_bg =
          if panel.new_designs then theme.dialog_background_raised_high
          else bg
        in
        let cells =
          Tui_dialog.footer_cells ~new_designs:panel.new_designs ~inset:0
            ~box_width ~width ~secondary:panel.footer_secondary actions
        in
        let rows =
          List.fold_left (fun acc (_, row, _, _) -> max acc (row + 1)) 1 cells
        in
        let pad = if panel.new_designs then 1 else 0 in
        let render_row row =
          let row_cells =
            cells
            |> List.filter (fun (_, r, _, _) -> r = row)
            |> List.sort (fun (_, _, a, _) (_, _, b, _) -> compare a b)
          in
          let segments, _ =
            List.fold_left
              (fun (segments, cursor) (index, _, cx, w) ->
                let title, key = List.nth actions index in
                let gap = max 0 (cx - cursor) in
                let action_color =
                  List.assoc_opt key panel.footer_action_colors
                in
                let label =
                  styled ~bg:band_bg (String.make pad ' ')
                  ^ styled
                      ~fg:(Option.value action_color ~default:theme.text_base)
                      ~bg:band_bg title
                  ^ (if key = "" then ""
                     else
                       styled
                         ~fg:
                           (Option.value action_color
                              ~default:theme.text_muted)
                         ~bg:band_bg (" " ^ key))
                  ^ styled ~bg:band_bg (String.make pad ' ')
                in
                ( segments
                  @ [
                      (gap, styled ~bg:band_bg (String.make gap ' '));
                      (w, label);
                    ],
                  cx + w ))
              ([], 0) row_cells
          in
          String.make left ' '
          ^ String.concat "" (List.map snd segments)
          ^ styled ~bg:band_bg
              (String.make
                 (max 0
                    (box_width
                    - List.fold_left (fun acc (w, _) -> acc + w) 0 segments))
                 ' ')
          ^ String.make (max 0 (width - left - box_width)) ' '
        in
        dialog_line [] :: List.init rows render_row
  in
  let dialog =
    [ dialog_line []; header; dialog_line [] ] @ body @ footer
    @ [ dialog_line [] ]
  in
  let lines = List.init top (fun _ -> blank) @ dialog in
  if List.length lines > height then
    List.filteri (fun i _ -> i < height) lines
  else lines @ List.init (height - List.length lines) (fun _ -> blank)
