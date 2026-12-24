(* Lite feature surfaces: message copy / prompt restore and the
   home update notification are retained. The diff viewer, plugin
   inventory and embedded terminal pane are not included in this
   lite build; their entry points keep the retained TUI state
   shapes and report the lite limitation explicitly. *)

let message_copy_text (message : Message.t) =
  match message with
  | Message.User m -> m.text
  | Message.Assistant m ->
      m.content
      |> List.filter_map (function Message.Text { text; _ } -> Some text | _ -> None)
      |> String.concat "\n"
  | Message.System m -> m.text
  | Message.Synthetic m -> m.text
  | Message.Skill m -> m.text
  | _ -> ""

let restored_prompt_text (message : Message.t) =
  match message with Message.User m -> Some m.text | _ -> None

let append_prompt draft restored =
  if draft = "" then restored else draft ^ "\n\n" ^ restored

type diff_file = {
  file : string;
  patch : string;
  additions : int;
  deletions : int;
  status : string;
}

let diff_sources =
  [
    ("branch", "All", "Branch + local changes");
    ("committed", "Committed", "Branch commits only");
    ("working", "Uncommitted", "Local changes only");
    ("turn", "Last turn", "Latest session turn");
  ]

let diff_source_label mode =
  match List.find_opt (fun (id, _, _) -> id = mode) diff_sources with
  | Some (_, label, _) -> label
  | None -> mode

let diff_initial_source ?explicit ?memory ?config ~has_session () =
  let initial =
    match explicit with
    | Some _ as value -> value
    | None -> (match memory with Some _ as value -> value | None -> config)
  in
  let sources =
    if has_session then [ "branch"; "committed"; "working"; "turn" ]
    else [ "branch"; "committed"; "working" ]
  in
  match initial with Some mode when List.mem mode sources -> mode | _ -> "branch"

let parse_patch _text : diff_file list = []

type diff_preview =
  | Diff_preview_loading
  | Diff_preview_failed
  | Diff_preview_undecodable
  | Diff_preview_ready of int * int

let diff_previewed ~mode:_ _file = false
let diff_image_height ~terminal_height = max 3 (min 8 (terminal_height / 4))
let diff_image_body_lines ~terminal_height:_ _preview =
  [ Lite_stub.unavailable "the diff viewer" ]
let diff_menu_width ~terminal_width = min 19 terminal_width
let diff_menu_label ~reviewed = if reviewed then "Mark incomplete" else "Mark complete"
let diff_file_fallback ~mode:_ _file = Some (Lite_stub.unavailable "the diff viewer")

type tree_node = {
  id : int;
  name : string;
  parent : int option;
  mutable children : int list;
  depth : int;
  kind : [ `Directory | `File ];
  file_index : int option;
}

type file_tree = { roots : int list; nodes : tree_node array }

type tree_row = {
  row_id : int;
  row_depth : int;
  row_kind : [ `Directory | `File ];
  row_name : string;
  row_file_index : int option;
}

let build_file_tree _files : file_tree = { roots = []; nodes = [||] }
let flatten_file_tree ?expanded:_ _tree : tree_row list = []
let all_expanded_directories _tree = []
let toggle_directory _tree expanded _selected = expanded
let file_parent_directories _tree _file_index = []
let patch_file_indexes _files = []

let single_patch_file_index selected current first =
  match selected with
  | Some _ -> selected
  | None -> (match current with Some _ -> current | None -> first)

let move_patch_file_index indexes current offset =
  match indexes with
  | [] -> None
  | _ ->
      let position =
        match current with
        | None -> -1
        | Some current ->
            let rec find i = function
              | [] -> -1
              | x :: _ when x = current -> i
              | _ :: rest -> find (i + 1) rest
            in
            find 0 indexes
      in
      if position = -1 then Some (List.hd indexes)
      else
        Some (List.nth indexes (max 0 (min (List.length indexes - 1) (position + offset))))

let show_file_tree _enabled _file_count = false
let diff_tree_visible_rows ~height ~help = max 0 (height - if help then 7 else 4)
let truncate_file_path = Tui_util.truncate_file_path
let truncate_directory_chain name _max_width = name
let diff_heading_line ~width:_ ~compact:_ ~reviewed:_ (file : diff_file) = file.file
let tree_row_status _files _row ~reviewed:_ = ""
let diff_compact width = width < 88
let diff_file_tree_width width = max 30 (min 40 (width / 4))

let diff_patch_pane_width ~width ~tree =
  let inset = if diff_compact width then 0 else 2 in
  width - (if tree then diff_file_tree_width width else 0) - (inset * 2)

let diff_split_available ~width:_ ~tree:_ = false
let diff_needs_base mode = mode = "branch" || mode = "committed"
let diff_detail_error ?reported:_ () = Lite_stub.unavailable "the diff viewer"

let diff_base_short reference =
  let strip prefix =
    if String.starts_with ~prefix reference then
      Some (String.sub reference (String.length prefix) (String.length reference - String.length prefix))
    else None
  in
  match strip "refs/heads/" with
  | Some short -> short
  | None -> (match strip "refs/remotes/" with Some short -> short | None -> reference)

let diff_detail_reported _detail = None
let diff_detail_display detail = detail

type diff_body_state =
  | Diff_loading
  | Diff_error of string
  | Diff_unavailable
  | Diff_empty
  | Diff_files

let diff_body_state ~loading:_ ~mode:_ ~detail:_ ~file_count:_ =
  Diff_error (Lite_stub.unavailable "the diff viewer")

let diff_body_state_text = function
  | Diff_loading -> Some "Loading diff…"
  | Diff_error text -> Some text
  | Diff_unavailable | Diff_empty -> Some (Lite_stub.unavailable "the diff viewer")
  | Diff_files -> None

let diff_source_detail ~loading:_ ~mode:_ ~detail:_ =
  Some (Lite_stub.unavailable "the diff viewer")

type diff_help_row = {
  help_ids : string list;
  help_all_bindings : bool;
  help_literal : string option;
  help_label : string;
}

let diff_help_groups ~single:_ ~tree:_ ~fullscreen:_ =
  [
    ( "Diff viewer",
      [
        {
          help_ids = [];
          help_all_bindings = false;
          help_literal = Some (Lite_stub.unavailable "the diff viewer");
          help_label = "";
        };
      ] );
  ]

let diff_help_height ~terminal_height _groups = max 1 (min (terminal_height - 6) 3)
let jump_hunk ~anchors:_ ~selected:_ ~scroll_top:_ _offset = None

type plugin_entry = {
  key : string;
  runtime : [ `Tui | `Server ];
  internal : bool;
  id : string option;
  target : string;
  status : string;
  error : string option;
  error_ref : string option;
  version : string option;
  outdated : bool;
  updating : bool;
  local : bool;
  package_target : string option;
}

let plugin_label entry = match entry.id with Some id -> id | None -> entry.target
let plugin_footer _entry = Some (Lite_stub.unavailable "plugins")
let plugin_updatable _entry = false
let sort_plugin_entries (entries : plugin_entry list) = entries
let visible_plugin_entries ~show_internal:_ _entries : plugin_entry list = []
let plugin_entries_of_infos _infos : plugin_entry list = []
let builtin_tui_plugins : string list = []
let builtin_plugin_entries ~active:_ : plugin_entry list = []

type stats_input = unit

type update_notification = {
  kind : [ `Available | `Installed ];
  version : string;
  remote : bool;
}

let update_notification_text notification =
  if notification.remote then
    match notification.kind with
    | `Available -> Some "remote server update available"
    | `Installed -> None
  else
    Some
      (match notification.kind with
       | `Available -> "/update to install v" ^ notification.version
       | `Installed -> "/exit restart to use v" ^ notification.version)

type vt = { mutable cols : int; mutable rows : int }

let vt_create ~cols ~rows = { cols; rows }
let vt_resize vt ~cols ~rows = vt.cols <- cols; vt.rows <- rows
let vt_feed _vt _input = ()
let vt_drain_responses _vt = ""
let vt_apply_theme_palette _vt _theme = ()
let vt_palette _vt = None
let vt_scroll_view _vt _delta = ()
let vt_scroll_to_bottom _vt = ()
let vt_title _vt = Some (Lite_stub.unavailable "the embedded terminal")
let vt_styled_lines_palette _palette _fg _bg _vt =
  [ Lite_stub.unavailable "the embedded terminal" ]
let vt_cursor _vt = (0, 0)
let vt_cursor_visible _vt = false
let vt_bracketed_paste _vt = false
let vt_mouse_mode _vt = 0
let vt_alt_screen _vt = false
let vt_alt_scroll _vt = false
let key_to_bytes ?app_cursor:_ _event = ""
let vt_key_to_bytes _vt _event = ""
let vt_mouse_bytes _vt _kind ~col:_ ~row:_ ~mods:_ = ""
