(* Remaining TUI screens, 1:1 opencode (pure state/step/render;
   effects return as actions for the caller, as in Tui_dialogs):
   component/dialog-open.tsx, dialog-workspaces.tsx (semantics in
   Worktree, rendering here), dialog-highlights.tsx, dialog-pair.tsx,
   dialog-update.tsx, dialog-experiments.tsx, dialog-stash.tsx,
   dialog-image-preview.tsx, dialog-shell-output.tsx,
   dialog-error-details.tsx, ui/toast.tsx. *)

(* ---------- shared text helpers ---------- *)

(* Node path.basename / Rust Flavor::basename: every trailing
   separator drops, so "/a/b//" reads "b" and "/" reads ""; the
   native flavour on Windows also splits on backslashes and
   drops a drive prefix (Tui_dialog.basename_of_path) *)
let basename path =
  Tui_dialog.basename_of_path ~windows:Platform.is_windows path

(* util/locale.ts truncate: JS string length/slice count UTF-16
   code units (an astral character counts 2), the ellipsis counts
   inside the budget; a slice splitting a surrogate pair drops
   the split character. A non-positive budget slices from the
   end, as JS slice(0, len - 1) does. *)
let truncate_locale max_length text =
  let codepoints = Fuzzy.codepoints text in
  let units cp = if cp >= 0x10000 then 2 else 1 in
  let len = List.fold_left (fun acc cp -> acc + units cp) 0 codepoints in
  if len <= max_length then text
  else
    let budget = if max_length > 0 then max_length - 1 else len + max_length - 1 in
    let buffer = Buffer.create (String.length text) in
    let rec take used = function
      | [] -> ()
      | cp :: rest ->
          if used + units cp <= budget then begin
            Fuzzy.encode_cp buffer cp;
            take (used + units cp) rest
          end
    in
    take 0 codepoints;
    Buffer.contents buffer ^ "…"

(* Rust str::trim: Unicode whitespace on both ends *)
let trim_unicode text =
  let whitespace cp =
    List.mem cp
      [
        0x09; 0x0a; 0x0b; 0x0c; 0x0d; 0x20; 0x85; 0xa0; 0x1680; 0x2000;
        0x2001; 0x2002; 0x2003; 0x2004; 0x2005; 0x2006; 0x2007; 0x2008;
        0x2009; 0x200a; 0x2028; 0x2029; 0x202f; 0x205f; 0x3000;
      ]
  in
  let rec drop = function
    | cp :: rest when whitespace cp -> drop rest
    | codepoints -> codepoints
  in
  let codepoints =
    Fuzzy.codepoints text |> drop |> List.rev |> drop |> List.rev
  in
  let buffer = Buffer.create (String.length text) in
  List.iter (Fuzzy.encode_cp buffer) codepoints;
  Buffer.contents buffer

(* ui/file-path.tsx truncateFilePath (segment-aware compaction,
   Tui_util.truncate_file_path) *)
let truncate_file_path max_length text =
  Tui_util.truncate_file_path text max_length

let wrap_words width text =
  if width <= 0 then [ text ]
  else
    text |> String.split_on_char '\n'
    |> List.concat_map (fun paragraph ->
           let words =
             String.split_on_char ' ' paragraph |> List.filter (( <> ) "")
           in
           match words with
           | [] -> [ "" ]
           | _ ->
               let lines, current =
                 List.fold_left
                   (fun (lines, current) word ->
                     let word =
                       if Tui.text_width word > width then
                         Tui.truncate width word
                       else word
                     in
                     if current = "" then (lines, word)
                     else if Tui.text_width current + 1 + Tui.text_width word <= width
                     then (lines, current ^ " " ^ word)
                     else (lines @ [ current ], word))
                   ([], "") words
               in
               lines @ [ current ])

let scroll_window ~max_height ~offset lines =
  let total = List.length lines in
  let max_offset = max 0 (total - max_height) in
  let offset = max 0 (min offset max_offset) in
  ( offset,
    lines |> List.filteri (fun i _ -> i >= offset && i < offset + max_height) )

(* scroll keys shared by highlights/shell-output/error-details:
   up/k down/j pageup/pagedown home/end (error-details: no j/k,
   page step 20) *)
let scroll_step ~page ~vim_keys offset total max_height = function
  | Tui_dialog.Up -> Some (offset - 1)
  | Tui_dialog.Down -> Some (offset + 1)
  | Tui_dialog.Char "k" when vim_keys -> Some (offset - 1)
  | Tui_dialog.Char "j" when vim_keys -> Some (offset + 1)
  | Tui_dialog.Page_up -> Some (offset - page)
  | Tui_dialog.Page_down -> Some (offset + page)
  | Tui_dialog.Home -> Some 0
  | Tui_dialog.End -> Some total
  | _ -> None
  |> Option.map (fun next -> max 0 (min next (max 0 (total - max_height))))

(* ---------- DialogOpen ---------- *)

type open_session = {
  session_id : string;
  title : string;
  directory : string;
  project_name : string option;
  project_canonical : string option;
  updated_ms : float;
  attention : bool;
  running : bool;
  in_tab : bool;
  parent_id : string option;
  archived : bool;
}

type open_project = {
  project_id : string option;
  canonical : string;
  name : string option;
  vcs_git : bool;
}

type open_target =
  | Open_session of string
  | Open_project of { directory : string; project_id : string option }

let open_recent_limit = 8
let open_title = "Open"
let open_placeholder = "Search sessions and projects…"
let open_worktrees_placeholder = "Search worktrees…"
let open_empty = "No recent sessions or projects"
let open_loading_worktrees = "Loading worktrees…"
let open_refreshing = "Refreshing sessions and projects…"
let open_searching = "Searching sessions and projects…"
let open_no_matching_worktrees = "No matching worktrees"
let open_new_worktree_placeholder = "Worktree name (optional)"
let open_new_worktree_description = "Leave blank for a random name."
let open_creating_worktree = "Creating worktree…"
let open_loading_worktrees_failed_title = "Loading worktrees failed"
let open_creating_worktree_failed_title = "Creating worktree failed"

let open_refresh_failed ~sessions_failed ~projects_failed =
  "Could not refresh "
  ^ (if sessions_failed then
       if projects_failed then "sessions and projects" else "sessions"
     else "projects")
  ^ "."

let open_no_matches ~session_list_shortcut =
  match session_list_shortcut with
  | Some shortcut -> "No matches · search all sessions with " ^ shortcut
  | None -> "No matches"

(* dialogs/open.rs time_ago: minutes is
   ((now - timestamp) / 60_000).floor() as i64 -- floored, NaN
   reading 0 and a span past the i64 range saturating, where
   int_of_float truncated and wrapped a far-past update back to
   "now" *)
let open_time_ago ~now_ms timestamp_ms =
  let minutes_f = Float.floor ((now_ms -. timestamp_ms) /. 60_000.0) in
  let minutes =
    if Float.is_nan minutes_f then 0L
    else if minutes_f >= 9223372036854775808. then Int64.max_int
    else if minutes_f <= -9223372036854775809. then Int64.min_int
    else Int64.of_float minutes_f
  in
  if minutes < 1L then "now"
  else if minutes < 60L then Int64.to_string minutes ^ "m"
  else
    let hours = Int64.div minutes 60L in
    if hours < 24L then Int64.to_string hours ^ "h"
    else
      let days = Int64.div hours 24L in
      if days < 30L then Int64.to_string days ^ "d"
      else
        let months = Int64.div days 30L in
        if months < 12L then Int64.to_string months ^ "mo"
        else Int64.to_string (Int64.div days 365L) ^ "y"

let open_encode_target = function
  | Open_session id -> "session:" ^ id
  | Open_project { directory; project_id } ->
      "project:" ^ Option.value project_id ~default:"" ^ "\n" ^ directory

let open_decode_target value =
  let starts prefix =
    String.length value >= String.length prefix
    && String.sub value 0 (String.length prefix) = prefix
  in
  if starts "session:" then
    Some (Open_session (String.sub value 8 (String.length value - 8)))
  else if starts "project:" then
    let rest = String.sub value 8 (String.length value - 8) in
    match String.index_opt rest '\n' with
    | Some index ->
        let project_id = String.sub rest 0 index in
        Some
          (Open_project
             {
               directory =
                 String.sub rest (index + 1) (String.length rest - index - 1);
               project_id = (if project_id = "" then None else Some project_id);
             })
    | None -> None
  else None

(* util/session-mention.ts parseSessionID: a raw ses_ id longer
   than 20 chars with no whitespace, or an exact
   @session:ses_<26 alnum> mention. Anything else is a search
   string, not a session lookup. JS trim / \s / UTF-16 length,
   shared with the command palette. *)
let open_parse_session_id text = Tui_dialog.parse_session_id text

(* dialog-open.tsx matched resource / dialogs/open.rs matched:
   an exact session id in the filter is looked up and appended
   to the pool, exempt from the child/archived drop below, even
   when it is outside the recent-50 root list the pool is built
   from. ococ only exempted a matched id already in the pool
   (open_matched_id was never fed), so typing the id of a child,
   archived, or older session showed no row for it. The lookup
   here reads the loaded session entries (state.sessions); a
   session outside that snapshot still needs the remote
   session.get the palette already runs. An id already in the
   pool is not duplicated (the original dedupes, first wins). *)
let open_pool_with_matched ~filter sessions
    (entries : Tui_dialog.session_entry list) projects =
  match open_parse_session_id filter with
  | None -> (sessions, None)
  | Some id ->
      if
        List.exists
          (fun (session : open_session) -> session.session_id = id)
          sessions
      then (sessions, Some id)
      else
        match
          List.find_opt
            (fun (entry : Tui_dialog.session_entry) -> entry.id = id)
            entries
        with
        | None -> (sessions, None)
        | Some entry ->
            let project =
              List.find_opt
                (fun (project : open_project) ->
                  project.project_id = Some entry.project_id)
                projects
            in
            let matched : open_session =
              {
                session_id = entry.id;
                title = entry.title;
                directory = entry.directory;
                project_name =
                  Option.bind project (fun project -> project.name);
                project_canonical =
                  Option.map
                    (fun (project : open_project) -> project.canonical)
                    project;
                updated_ms = Int64.to_float entry.updated_ms;
                attention = false;
                running = false;
                in_tab = false;
                parent_id = entry.parent_id;
                archived = entry.archived;
              }
            in
            (sessions @ [ matched ], Some id)

(* sessions(): dedupe, drop child/archived (matched id exempt),
   attention first then updated desc. Empty filter: recents exclude
   open tabs unless attention (the current session's own tab never
   re-enters recents), capped max(8, attentionCount); typing
   widens to every session. *)
let open_visible_sessions ?current_id ~filter ~matched_id sessions =
  let seen = ref [] in
  let list =
    sessions
    |> List.filter (fun session ->
           if List.mem session.session_id !seen then false
           else if
             (* dialog-open.tsx !session.parentID: an empty parent
                id is falsy, so the session counts as a root row,
                as in the session list (session_is_root) *)
             (match session.parent_id with
              | None | Some "" -> false
              | Some _ -> true)
             && Some session.session_id <> matched_id
           then false
           else if session.archived && Some session.session_id <> matched_id
           then false
           else begin
             seen := session.session_id :: !seen;
             true
           end)
    |> List.stable_sort (fun a b ->
           if a.attention <> b.attention then if a.attention then -1 else 1
           else compare b.updated_ms a.updated_ms)
  in
  (* dialogs/open.rs: state.filter.trim() is Rust whitespace, so
     a lone NEL filter is empty (recents) and a lone U+FEFF
     filter is a search, the reverse of JS trim *)
  if Fuzzy.trim_rust filter <> "" then list
  else
    let candidates =
      List.filter
        (fun session ->
          (not session.in_tab)
          || (session.attention && Some session.session_id <> current_id))
        list
    in
    let attention_count =
      List.length (List.filter (fun session -> session.attention) candidates)
    in
    let limit = max open_recent_limit attention_count in
    List.filteri (fun i _ -> i < limit) candidates

(* dialogs/session_list.rs session_label: the name/basename
   comparison lowercases Unicode (to_lowercase), so "CAFÉ" over a
   "café" directory labels with the name alone, as the palette's
   session row already does *)
let open_session_label session =
  let base = basename session.directory in
  match session.project_name with
  | Some name
    when name <> ""
         && Some session.directory <> session.project_canonical
         && Fuzzy.lowercase_string name <> Fuzzy.lowercase_string base ->
      name ^ " · " ^ base
  (* session_list.rs session_label: an empty project name labels
     the row with the directory basename alone, never " · base" *)
  | Some name when name <> "" -> name
  | _ -> base

(* dialog-open.tsx / dialogs/open.rs: the project and worktree
   footers are truncateFilePath'd to the row's spare content width
   (dialogSelectContentWidth of the large dialog capped at
   terminal - 2), not left for the row clip to cut the tail off *)
let open_content_width terminal_width =
  min (Tui_dialog.dialog_width Tui_dialog.Large)
    (max 0 (terminal_width - 2))
  - 12

let open_dialog ?theme ?color_enabled ?(gutters = []) ?session_list_shortcut
    ?current_project_canonical ?(terminal_width = 90) ~now_ms ~home
    ~current_directory ~current_session_id ~filter ~matched_id sessions
    projects =
  let session_items =
    open_visible_sessions ?current_id:current_session_id ~filter ~matched_id
      sessions
    |> List.map (fun session ->
           let label = open_session_label session in
           (* dialogs/open.rs: select::truncate(&label, 30)
              counts characters, not UTF-16 units *)
           let footer =
             (if label = "" then "" else Tui_dialog.truncate_chars 30 label ^ " · ")
             ^ open_time_ago ~now_ms session.updated_ms
           in
           (* dialog-session-list.tsx sessionStatusGutter:
              attention (! permission / ? question, the caller
              refines the glyph through [gutters]) over the
              running spinner over the open-tab ▪ *)
           let gutter =
             match List.assoc_opt session.session_id gutters with
             | Some _ as glyph -> glyph
             | None ->
                 if session.attention then Some "!"
                 else if session.running then Some "◐"
                 else if session.in_tab then Some "▪"
                 else None
           in
           Tui_dialog.make_item
             ~value:(open_encode_target (Open_session session.session_id))
             ~title:session.title ~category:(I18n.tr "Sessions") ~footer
             ~search_text:(session.session_id ^ " " ^ session.directory)
             ~current:(Some session.session_id = current_session_id)
             ?gutter ())
  in
  let seen = ref [] in
  let project_items =
    projects
    |> List.filter (fun project ->
           project.canonical <> "/"
           && not (List.mem project.canonical !seen)
           &&
           (seen := project.canonical :: !seen;
            true))
    |> List.map (fun project ->
           (* util/project.ts projectName: name || basename, an
              empty stored name falls back too *)
           let title =
             match project.name with
             | Some name when name <> "" -> name
             | _ -> basename project.canonical
           in
           let footer =
             Lite_stub.Worktree.abbreviate_home ~home project.canonical
           in
           (* the git arrow takes its two cells out of the path
              budget; search still reads the whole footer *)
           let budget =
             open_content_width terminal_width - Tui.text_width title
             - if project.vcs_git then 2 else 0
           in
           Tui_dialog.make_item
             ~value:
               (open_encode_target
                  (Open_project
                     {
                       directory = project.canonical;
                       project_id =
                         (if project.vcs_git then project.project_id else None);
                     }))
             ~title ~category:"Projects"
             ~footer:
               (truncate_file_path budget footer
               ^ if project.vcs_git then " →" else "")
             ~search_text:(footer ^ " " ^ title)
             (* dialog-open.tsx: the current project row carries a
                ● gutter (directory or project canonical match),
                not the DialogSelect current ▪ marker *)
             ?gutter:
               (if
                  project.canonical = current_directory
                  || Some project.canonical = current_project_canonical
                then Some "●"
                else None)
             ())
  in
  (* dialog-open.tsx: sectionNavigation (alt+up/down),
     focusCurrent=false until a worktree restore, current is the
     open session target; empty/no-match views are its own, not
     the DialogSelect defaults *)
  Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
    ~size:Tui_dialog.Large ~title:open_title ~section_navigation:true
    ~focus_current:false
    ?current:
      (Option.map
         (fun id -> open_encode_target (Open_session id))
         current_session_id)
    ~empty_view:open_empty
    ~no_match_view:(open_no_matches ~session_list_shortcut)
    ~title_placeholder:open_placeholder (session_items @ project_items)

(* worktreeOptions(): canonical first, then current, deduped.
   The canonical row's title is projectName: a stored name, else
   the canonical basename (an empty name falls back too, and a
   "/" canonical has no name); the header falls back to "Project"
   only when projectName itself is missing. Footers truncate to
   the spare width left by the widest title and pad back out to
   it, so the paths line up. *)
let open_worktrees_dialog ?theme ?color_enabled ?(terminal_width = 90) ~home
    ~project_name ~canonical ~current_directory directories =
  let directories =
    canonical :: directories
    |> List.fold_left
         (fun acc directory ->
           if List.mem directory acc then acc else acc @ [ directory ])
         []
    |> List.stable_sort (fun a b ->
           if a = canonical then -1
           else if b = canonical then 1
           else if a = current_directory then -1
           else if b = current_directory then 1
           else 0)
  in
  let title_of directory =
    if directory = canonical then
      match project_name with
      | Some name when name <> "" && canonical <> "/" -> name
      | _ -> basename directory
    else basename directory
  in
  let widest =
    List.fold_left
      (fun acc directory -> max acc (Tui.text_width (title_of directory)))
      0 directories
  in
  let budget = max 0 (open_content_width terminal_width - widest) in
  let items =
    directories
    |> List.map (fun directory ->
           let footer =
             truncate_file_path budget
               (Lite_stub.Worktree.abbreviate_home ~home directory)
           in
           let pad = max 0 (budget - Tui.text_width footer) in
           Tui_dialog.make_item
             ~value:
               (open_encode_target
                  (Open_project { directory; project_id = None }))
             ~title:(title_of directory)
             ~footer:(footer ^ String.make pad ' ')
             (* worktreeOptions gutter: ● on the current directory *)
             ?gutter:
               (if directory = current_directory then Some "●" else None)
             ())
  in
  let header_name =
    match project_name with
    | Some name when name <> "" && canonical <> "/" -> name
    | _ -> if canonical = "/" then "Project" else basename canonical
  in
  Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
    ~size:Tui_dialog.Large
    ~title:(header_name ^ " / Worktrees")
    ~title_placeholder:open_worktrees_placeholder ~section_navigation:true
    ~footer_actions:[ ("new worktree", "ctrl+n") ] ~footer_secondary:1
    ~empty_view:open_empty ~no_match_view:open_no_matching_worktrees items

let open_new_worktree_title project_name =
  Option.value project_name ~default:"Project" ^ " / New worktree"

(* dialogs/open.rs create_worktree: the name is value.trim()
   (Rust whitespace) and a blank name sends no name at all, so
   the server picks a random one *)
let open_new_worktree_name value =
  match Fuzzy.trim_rust value with "" -> None | name -> Some name

(* ---------- DialogWorkspaces rendering ---------- *)

type workspace_load =
  | Workspaces_loading
  | Workspaces_failed of string
  | Workspaces_loaded

let workspaces_empty_lines = function
  | Workspaces_failed message ->
      [
        Lite_stub.Worktree.dialog_error_title;
        message;
        Lite_stub.Worktree.dialog_error_hint;
      ]
  | Workspaces_loading -> [ Lite_stub.Worktree.dialog_empty_loading ]
  | Workspaces_loaded -> [ Lite_stub.Worktree.dialog_empty_none ]

let workspaces_dialog ?theme ?color_enabled ?(load = Workspaces_loaded)
    ?(session_route = true) ?(keybinds = []) ?(terminal_width = 80)
    ~roots ~current_directory ~sessions ~project_id ~home ~to_delete
    ~removing () =
  (* dialogs/worktrees.rs: path titles cut from the left to the
     xlarge dialog's content width at this terminal width *)
  let title_width =
    max 1
      (min (max 0 (terminal_width - 2)) (Tui_dialog.dialog_width Xlarge)
       - (2 * Tui_dialog.dialog_list_inset) - 4)
  in
  (* dialog-workspaces.tsx actions resolve through the
     dialog.move_session.* keybind registry, not fixed keys *)
  let shortcut name default =
    match Tui_keybind.keys_for keybinds name with
    | key :: _ -> key
    | [] -> default
  in
  let options =
    Lite_stub.Worktree.dialog_options ~roots ~current_directory ~sessions ~project_id
      ~home ~to_delete ~removing
      ~delete_shortcut:(shortcut "dialog.move_session.delete" "ctrl+d")
  in
  let items =
    options
    |> List.map (fun (option : Lite_stub.Worktree.dialog_option) ->
           let directory, subdirectory =
             match option.value with
             | Lite_stub.Worktree.Directory { directory; subdirectory } ->
                 (directory, subdirectory)
             | Lite_stub.Worktree.New _ -> (option.title, false)
           in
           (* dialogs/worktrees.rs: removing/deleting rows and
              subdirectory rows carry title spans, which option_row
              draws uncut in their own colors; the deleting row
              also takes the destructive background *)
           let theme = Option.value theme ~default:Tui_theme.default in
           let title_spans, row_bg =
             match option.title_view with
             | Some view when option.removing ->
                 ( Some [ (view, Some theme.Tui_theme.text_feedback_error.base) ],
                   None )
             | Some view ->
                 ( Some
                     [
                       ( view,
                         Some theme.Tui_theme.text_action_destructive.base );
                     ],
                   Some theme.Tui_theme.background_action_destructive.base )
             | None -> (
                 match option.title_suffix with
                 | Some suffix ->
                     let visible =
                       Tui_dialog.truncate_left_chars title_width option.title
                     in
                     let visible_chars = Fuzzy.codepoints visible in
                     let split =
                       max 0
                         (List.length visible_chars
                         - List.length (Fuzzy.codepoints suffix))
                     in
                     let rec take count = function
                       | [] -> []
                       | _ when count <= 0 -> []
                       | cp :: rest -> cp :: take (count - 1) rest
                     in
                     let rec drop count = function
                       | [] -> []
                       | rest when count <= 0 -> rest
                       | _ :: rest -> drop (count - 1) rest
                     in
                     let encode codepoints =
                       let buffer = Buffer.create 32 in
                       List.iter (Fuzzy.encode_cp buffer) codepoints;
                       Buffer.contents buffer
                     in
                     ( Some
                         [
                           (encode (take split visible_chars), None);
                           ( encode (drop split visible_chars),
                             Some theme.Tui_theme.text_muted );
                         ],
                       None )
                 | None -> (None, None))
           in
           Tui_dialog.make_item
             ~value:
               (directory ^ if subdirectory then "\nsub" else "\nroot")
             ~title:(Option.value option.title_view ~default:option.title)
             ~category:option.category
             ~current:(Some directory = current_directory)
             ~title_width ~truncate_left:true ?title_spans ?row_bg ())
  in
  (* dialog-workspaces.tsx: default placeholder; actions
     move(session route)/new/delete/refresh grouped
     secondary(new,refresh) then primary(move,delete);
     empty/noMatch views by load state *)
  let secondary =
    [
      ("new", shortcut "dialog.move_session.new" "ctrl+a");
      ("refresh", shortcut "dialog.move_session.refresh" "ctrl+r");
    ]
  in
  let primary =
    (if session_route then
       [ ("move", shortcut "dialog.move_session.move" "ctrl+m") ]
     else [])
    @ [ ("delete", shortcut "dialog.move_session.delete" "ctrl+d") ]
  in
  (* dialogs/worktrees.rs show_error/locked: the locked error
     view (no filter, no actions) shows only when a failed read
     left nothing to display; a failed refresh keeps the list,
     its filter and its actions. Loading and removing lock the
     select (no move/submit/filter/action) but keep the filter
     row and the footer actions. *)
  let show_error =
    match load with Workspaces_failed _ -> roots = [] | _ -> false
  in
  let locked =
    show_error
    || (match load with Workspaces_loading -> true | _ -> false)
    || removing <> None
  in
  Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
    ~size:Tui_dialog.Xlarge ~flat:true ~title:Lite_stub.Worktree.dialog_title
    ~title_placeholder:(I18n.tr "Search") ~locked
    ~footer_actions:(if show_error then [] else secondary @ primary)
    ~footer_secondary:(if show_error then 0 else List.length secondary)
    ~empty_view:(String.concat "\n" (workspaces_empty_lines load))
    ~no_match_view:"No worktrees found" ~render_filter:(not show_error)
    items

let workspace_decode value =
  match String.rindex_opt value '\n' with
  | Some index ->
      let directory = String.sub value 0 index in
      let kind =
        String.sub value (index + 1) (String.length value - index - 1)
      in
      Some
        (Lite_stub.Worktree.Directory { directory; subdirectory = kind = "sub" })
  | None -> None

(* ---------- DialogHighlights ---------- *)

(* Lite: What's-new highlights and Pair are not included. *)
type highlight = { highlight_title : string; body : string }
let highlights_title version = "What's new in " ^ version
let highlights_max_height ~terminal_height = max 6 (terminal_height * 60 / 100 - 2)
let highlight_body_lines ~width:_ _body = [ Lite_stub.unavailable "What's new" ]
let highlights_lines ~width:_ _items = [ Lite_stub.unavailable "What's new" ]
let highlights_panel ?theme ?color_enabled ~version ~width:_ ~max_height:_ ~offset:_ _items =
  Tui_dialogs.make_panel ?theme ?color_enabled ~title:(highlights_title version)
    ~footer_actions:[ ("ok", "enter") ] [ Lite_stub.unavailable "What's new" ]

type pair_info = { links : string list; localhost : string option; minutes : int; loopback : bool }
type pair_load = Pair_loading | Pair_failed of string | Pair_loaded of pair_info
let pair_title = "Pair"
let pair_loading = Lite_stub.unavailable "pairing / the background service"
let pair_error_title = "Could not load server information"
let pair_error_hint = Lite_stub.unavailable "pairing / the background service"
let pair_loopback_hint = Lite_stub.unavailable "pairing / the background service"
let pair_lines ~width:_ _load = [ Lite_stub.unavailable "pairing / the background service" ]
let pair_panel ?theme ?color_enabled ~width load =
  Tui_dialogs.make_panel ?theme ?color_enabled ~title:pair_title
    ~size:Tui_dialog.Large (pair_lines ~width load)

(* ---------- DialogUpdate ---------- *)

type update_state =
  | Update_checking
  | Update_available
  | Update_available_version of string
  | Update_installing of string (* version *)
  | Update_installed
  | Update_installed_version of string
  | Update_current
  | Update_unavailable of string
  | Update_failed of string
  | Update_check_failed of string

let update_title = function
  | Update_installing _ -> "Updating OpenCode"
  | Update_available | Update_available_version _ | Update_failed _ ->
      "Update available"
  | _ -> (I18n.tr "Update")

let update_lines = function
  | Update_checking -> [ "Checking for updates…" ]
  | Update_available | Update_available_version _ ->
      [
        "An update is available. After installing, you'll be prompted to restart OpenCode.";
      ]
  | Update_installing version -> [ "Installing OpenCode " ^ version ^ "…" ]
  | Update_installed | Update_installed_version _ ->
      [
        "Update successful! Restart closes OpenCode, then run opencode to use the new version.";
      ]
  | Update_current -> [ "OpenCode is already up to date." ]
  | Update_unavailable message -> [ message ]
  | Update_failed message | Update_check_failed message -> [ message ]

(* buttons(): installing none; Skip always, then Update/Restart *)
let update_buttons = function
  | Update_installing _ -> []
  | Update_available | Update_available_version _ -> [ "Skip"; (I18n.tr "Update") ]
  | Update_installed | Update_installed_version _ -> [ "Skip"; "Restart" ]
  | _ -> [ "Skip" ]

type update_action = Update_skip | Update_install | Update_restart | Update_none

(* dialogs/update.rs buttons(): Skip first, then Update or
   Restart; the run is by button, not by label -- the Update
   label is localized, so matching its English text would make
   Enter a no-op in every other locale. *)
let update_confirm state active =
  match (state, active) with
  | Update_installing _, _ -> Update_none
  | _, 0 -> Update_skip
  | (Update_available | Update_available_version _), 1 -> Update_install
  | (Update_installed | Update_installed_version _), 1 -> Update_restart
  | _ -> Update_none

let update_move state active step =
  let count = List.length (update_buttons state) in
  if count = 0 then active else (active + step + count) mod count

(* dialogs/update.rs draw(): every redraw builds a fresh button
   row starting on its last button, so a state change under the
   open dialog (checking lands as available, installing ends
   installed/failed) refocuses the last button -- Enter after
   the check must hit Update, not the Skip that was alone while
   checking. An unchanged state keeps the reader's step. *)
let update_active_initial state =
  max 0 (List.length (update_buttons state) - 1)

let update_active_on_change ~old_state ~new_state active =
  if old_state = new_state then active
  else update_active_initial new_state

(* routes/home.tsx UpdateNotification state from the update
   check: available/installed with version; remote flag is set
   by the caller for server-sourced updates. *)
let update_notification_of_state ?(remote = false) = function
  | Update_available_version version ->
      Some { Tui_feature.kind = `Available; version; remote }
  | Update_installed_version version ->
      Some { Tui_feature.kind = `Installed; version; remote }
  | _ -> None

let update_panel ?theme ?color_enabled ~active state =
  let buttons =
    update_buttons state
    |> List.mapi (fun i label ->
           if i = active then "[" ^ label ^ "]" else label)
  in
  Tui_dialogs.make_panel ?theme ?color_enabled ~title:(update_title state)
    (update_lines state
    @ (if buttons = [] then [] else [ ""; String.concat "  " buttons ]))

(* ---------- context/update-notification.tsx ---------- *)

(* Notice = ClientNotice & (client | server+remote). The home
   slot shows [notification]; [versions] is the persisted
   update-notifications storage ({versions:[...]}), entries
   "source:version" plus legacy bare client versions. *)
type update_notice = {
  notice_kind : [ `Available | `Installed ];
  notice_version : string;
  notice_source : [ `Client | `Server ];
  notice_remote : bool;
}

type update_notification_state = {
  notification : update_notice option;
  versions : string list;
  (* epilogue.updatedVersion: set on every local install path *)
  epilogue_version : string option;
}

let update_notification_empty =
  { notification = None; versions = []; epilogue_version = None }

let update_versions_of_json json =
  match Json.find "versions" json with
  | Some (Json.Array items) ->
      List.filter_map
        (function Json.String version -> Some version | _ -> None)
        items
  | _ -> []

let update_versions_to_json versions =
  Json.Object
    [ ("versions", Json.Array (List.map (fun v -> Json.String v) versions)) ]

(* notify(): installed (unless remote server) arms the epilogue
   even when the notice itself was already dismissed; a notice
   whose source:version (or legacy bare client version) is in
   history never shows; a server notice never replaces a client
   one. No updater = no notifications at all. *)
let update_notify ~has_updater state notice =
  if not has_updater then state
  else
    let state =
      if
        notice.notice_kind = `Installed
        && not (notice.notice_source = `Server && notice.notice_remote)
      then { state with epilogue_version = Some notice.notice_version }
      else state
    in
    let source =
      match notice.notice_source with `Client -> "client" | `Server -> "server"
    in
    if
      List.mem (source ^ ":" ^ notice.notice_version) state.versions
      || (notice.notice_source = `Client
         && List.mem notice.notice_version state.versions)
    then state
    else
      match state.notification with
      | Some current
        when notice.notice_source = `Server
             && current.notice_source = `Client ->
          state
      | _ -> { state with notification = Some notice }

(* dismiss(): only interactions with the automatic notification
   update its history; history keeps the last 100 entries. *)
let update_dismiss state =
  match state.notification with
  | None -> state
  | Some current ->
      let source =
        match current.notice_source with
        | `Client -> "client"
        | `Server -> "server"
      in
      let versions = state.versions @ [ source ^ ":" ^ current.notice_version ] in
      let versions =
        let excess = List.length versions - 100 in
        if excess <= 0 then versions
        else List.filteri (fun i _ -> i >= excess) versions
      in
      { state with notification = None; versions }

(* open(origin): from the notification, a remote server notice
   does not open the dialog; a known notice re-seeds the dialog
   state unless an install of it is running/finished; check runs
   only when state is undefined/failed. Returns
   (dialog_state, run_check) or None when it does not open. *)
let update_open ~has_updater ~origin state dialog_state =
  if not has_updater then None
  else
    let known =
      match state.notification with
      | Some notice
        when notice.notice_source = `Client || not notice.notice_remote ->
          Some notice
      | _ -> None
    in
    if origin = `Notification && known = None then None
    else
      let dialog_state =
        match known with
        | Some notice -> (
            match dialog_state with
            | Update_installing _ -> dialog_state
            | Update_installed_version version
              when version = notice.notice_version ->
                dialog_state
            | _ -> (
                match notice.notice_kind with
                | `Available -> Update_available_version notice.notice_version
                | `Installed -> Update_installed_version notice.notice_version))
        | None -> dialog_state
      in
      let run_check =
        match dialog_state with
        | Update_checking | Update_failed _ | Update_check_failed _ -> true
        | _ -> false
      in
      Some (dialog_state, run_check)

(* install()/check()/restart() state transitions *)
let update_install_start = function
  | Update_available_version version -> Some (Update_installing version)
  | _ -> None

let update_install_done version = Update_installed_version version
let update_install_failed message = Update_failed message

(* check(): an installing state left over when check settles is
   cleared; unavailable carries its message; installed arms the
   epilogue. *)
let update_check_settled state result =
  let state =
    match state with Update_installing _ -> Update_current | state -> state
  in
  match result with
  | `Unavailable message -> (Update_unavailable message, Some message, None)
  | `Notice notice ->
      let epilogue =
        if notice.notice_kind = `Installed then Some notice.notice_version
        else None
      in
      let dialog =
        match notice.notice_kind with
        | `Available -> Update_available_version notice.notice_version
        | `Installed -> Update_installed_version notice.notice_version
      in
      (dialog, None, epilogue)
  | `None -> (state, None, None)

let update_restart = function
  | Update_installed | Update_installed_version _ -> true
  | _ -> false

(* ---------- app.tsx terminal title + util/renderer.ts ---------- *)

(* util/session-title-fallback.ts isFallbackTitle: no title, or
   exactly "New|Child session - <ISO8601 UTC with millis>". A user
   title merely starting with that prefix is a real title. *)
let is_fallback_title = function
  | None -> true
  | Some title ->
      let stamp =
        if String.starts_with ~prefix:"New session - " title then
          Some (String.sub title 14 (String.length title - 14))
        else if String.starts_with ~prefix:"Child session - " title then
          Some (String.sub title 16 (String.length title - 16))
        else None
      in
      (match stamp with
       | None -> false
       | Some stamp ->
           let shape = "dddd-dd-ddTdd:dd:dd.dddZ" in
           String.length stamp = String.length shape
           &&
           let rec go i =
             i = String.length shape
             ||
             let expected = shape.[i] and actual = stamp.[i] in
             (if expected = 'd' then actual >= '0' && actual <= '9'
              else actual = expected)
             && go (i + 1)
           in
           go 0)

(* app.tsx: home and a session without a real title read
   "OpenCode"; a titled session and a plugin route read
   "OC | <title>", the session title cut at 40 UTF-16 units
   (slice(0, 37) + "…" past that). An empty title is no title
   (!title in the original). *)
let window_title = function
  | `Home -> "OpenCode"
  | `Plugin name -> "OC | " ^ name
  | `Session title -> (
      match title with
      | None | Some "" -> "OpenCode"
      | Some title when is_fallback_title (Some title) -> "OpenCode"
      | Some title ->
          let codepoints = Fuzzy.codepoints title in
          let units cp = if cp > 0xFFFF then 2 else 1 in
          let total =
            List.fold_left (fun acc cp -> acc + units cp) 0 codepoints
          in
          if total <= 40 then "OC | " ^ title
          else
            let buffer = Buffer.create 64 in
            let rec take used = function
              | [] -> ()
              | cp :: rest ->
                  if used + units cp <= 37 then begin
                    Fuzzy.encode_cp buffer cp;
                    take (used + units cp) rest
                  end
            in
            take 0 codepoints;
            "OC | " ^ Buffer.contents buffer ^ "…")

(* util/renderer.ts setTerminalTitle: each run of C0/C1 controls
   collapses to one space, so a title with a newline cannot break
   the escape sequence. OpenTUI sends ESC ] 0 ; <title> BEL and
   takes at most 4091 title bytes (its 4096-byte sequence cap),
   cut on a character boundary. *)
let terminal_title_text title =
  let buffer = Buffer.create (String.length title) in
  let control = ref false in
  List.iter
    (fun cp ->
      let is_control = cp <= 0x1F || (cp >= 0x7F && cp <= 0x9F) in
      if is_control && not !control then Buffer.add_char buffer ' ';
      if not is_control then Fuzzy.encode_cp buffer cp;
      control := is_control)
    (Fuzzy.codepoints title);
  let text = Buffer.contents buffer in
  if String.length text <= 4091 then text
  else
    let rec boundary i =
      if i = 0 || Char.code text.[i] land 0xC0 <> 0x80 then i
      else boundary (i - 1)
    in
    String.sub text 0 (boundary 4091)

let terminal_title_escape title =
  "\x1b]0;" ^ terminal_title_text title ^ "\x07"

(* ---------- component/reconnecting.tsx + app.tsx grace ---------- *)

(* app.tsx: connected hides at once; "reconnecting" surfaces
   after 1000ms, any other non-connected status after 5000ms.
   A status change restarts the timer. *)
type connection_status = Connected | Reconnecting_status | Connecting

let reconnect_grace_ms = function
  | Connected -> None
  | Reconnecting_status -> Some 1000
  | Connecting -> Some 5000

let reconnecting_visible ~status ~since_ms ~now_ms =
  match reconnect_grace_ms status with
  | None -> false
  | Some grace -> now_ms -. since_ms >= float_of_int grace

let reconnecting_lines ~managed =
  if managed then
    [ "Restarting service…"; "Your session will resume automatically." ]
  else
    [ "Connection lost…"; "Reconnecting to the server automatically." ]

(* Centered 48-wide (max 90%) box over a dimmed screen. *)
let reconnecting_box_width ~width = min 48 (width * 90 / 100)

(* ---------- component/startup-loading.tsx ---------- *)

(* Show only if startup takes >500ms; once shown, hold at least
   3000ms from when it appeared ("Finishing startup…" while
   holding). ready flips back to not-ready cancel the hold. *)
type startup_loading = {
  startup_show : bool;
  startup_stamp_ms : float; (* when shown *)
  startup_wait_since_ms : float option; (* not-ready since *)
}

let startup_loading_empty =
  { startup_show = false; startup_stamp_ms = 0.; startup_wait_since_ms = None }

let startup_loading_step state ~ready ~now_ms =
  if ready then
    if not state.startup_show then
      { state with startup_wait_since_ms = None }
    else if now_ms -. state.startup_stamp_ms >= 3000. then
      { startup_loading_empty with startup_stamp_ms = state.startup_stamp_ms }
    else { state with startup_wait_since_ms = None }
  else if state.startup_show then state
  else
    match state.startup_wait_since_ms with
    | None -> { state with startup_wait_since_ms = Some now_ms }
    | Some since ->
        if now_ms -. since >= 500. then
          {
            startup_show = true;
            startup_stamp_ms = now_ms;
            startup_wait_since_ms = None;
          }
        else state

let startup_loading_text ~ready ~label =
  if ready then "Finishing startup…"
  else Option.value label ~default:"Loading plugins…"

(* app.tsx label: plugins ready but session resolving *)
let startup_loading_label ~plugins_ready =
  if plugins_ready then "Loading session…" else "Loading plugins…"

(* ---------- component/migration-overlay.tsx ---------- *)

type migration_progress = {
  migration_label : string;
  migration_numerator : int option;
  migration_denominator : int option;
}

type migration_status =
  | Migration_running of migration_progress
  | Migration_completed
  | Migration_required
  | Migration_error of string

let migration_status_of_json json =
  match Json.find "status" json with
  | Some (Json.String "running") ->
      let progress =
        match Json.find "progress" json with
        | Some (Json.Object _ as value) -> value
        | _ -> Json.Object []
      in
      let int_field name =
        match Json.find name progress with
        | Some (Json.Number raw) -> int_of_string_opt raw
        | _ -> None
      in
      Migration_running
        {
          migration_label =
            (match Json.find "label" progress with
             | Some (Json.String label) -> label
             | _ -> "");
          migration_numerator = int_field "numerator";
          migration_denominator = int_field "denominator";
        }
  | Some (Json.String "completed") -> Migration_completed
  | Some (Json.String "error") ->
      Migration_error
        (match Json.find "error" json with
         | Some (Json.String error) -> error
         | _ -> "")
  | _ -> Migration_required

(* count(): " n" / " n/d" suffix *)
let migration_count progress =
  match (progress.migration_numerator, progress.migration_denominator) with
  | None, _ -> ""
  | Some numerator, None -> " " ^ string_of_int numerator
  | Some numerator, Some denominator ->
      " " ^ string_of_int numerator ^ "/" ^ string_of_int denominator

let migration_line progress = progress.migration_label ^ migration_count progress

(* Poll loop: first poll after one interval (1000ms default),
   then every interval; transient failures (transport or
   HTTP >= 500) retry about 30 polls, then the error toast
   "Data migration failed" for 10s. A successful poll resets
   the failure count; completed stops; error status throws. *)
let migration_interval_ms = 1000
let migration_retries = 30
let migration_error_title = "Data migration failed"
let migration_error_duration_ms = 10_000

let migration_transient ~transport ~status =
  transport || (match status with Some code -> code >= 500 | None -> false)

type migration_poll =
  | Migration_show of migration_progress option
  | Migration_done
  | Migration_retry of int (* failures so far *)
  | Migration_failed of string

let migration_poll_step ~failures = function
  | `Status (Migration_running progress) -> Migration_show (Some progress)
  | `Status Migration_completed -> Migration_done
  | `Status Migration_required -> Migration_show None
  | `Status (Migration_error error) -> Migration_failed error
  | `Transient message ->
      if failures + 1 > migration_retries then Migration_failed message
      else Migration_retry (failures + 1)
  | `Fatal message -> Migration_failed message

(* ---------- component/error-component.tsx ---------- *)

type crash_palette = {
  crash_bg : string;
  crash_element : string;
  crash_border_subtle : string;
  crash_text : string;
  crash_muted : string;
  crash_primary : string;
  crash_on_primary : string;
  crash_error : string;
  crash_success : string;
}

(* Safe fallback palette per mode (mirrors theme opencode.json) *)
let crash_palette ~light =
  if light then
    {
      crash_bg = "#ffffff";
      crash_element = "#f5f5f5";
      crash_border_subtle = "#d4d4d4";
      crash_text = "#1a1a1a";
      crash_muted = "#8a8a8a";
      crash_primary = "#3b7dd8";
      crash_on_primary = "#ffffff";
      crash_error = "#d1383d";
      crash_success = "#3d9a57";
    }
  else
    {
      crash_bg = "#0a0a0a";
      crash_element = "#1e1e1e";
      crash_border_subtle = "#3c3c3c";
      crash_text = "#eeeeee";
      crash_muted = "#808080";
      crash_primary = "#fab283";
      crash_on_primary = "#0a0a0a";
      crash_error = "#e06c75";
      crash_success = "#7fd88f";
    }

let crash_message message =
  if message = "" then "An unknown error occurred." else message

let crash_stack stack =
  if stack = "" then "No stack trace available." else stack

type crash_copy_state = Crash_idle | Crash_copied | Crash_copy_failed

let crash_action_labels copy_state =
  [
    ( "c",
      match copy_state with
      | Crash_idle -> "Copy report"
      | Crash_copied -> "✓ Copied"
      | Crash_copy_failed -> "Copy failed" );
    ("r", "Restart");
    ("q", "Quit");
  ]

let crash_move selected delta =
  let count = 3 in
  (selected + delta + count) mod count

type crash_key_action =
  | Crash_copy
  | Crash_restart
  | Crash_quit
  | Crash_move of int
  | Crash_scroll of int (* lines; page/home/end resolved by caller *)
  | Crash_scroll_page of int
  | Crash_scroll_home
  | Crash_scroll_end
  | Crash_activate
  | Crash_none

(* useKeyboard: ctrl+c quit, return activates, left/right/tab
   move between buttons, vertical keys scroll the stack,
   q/c/r direct. *)
let crash_key ~selected ~ctrl name =
  if ctrl && name = "c" then Crash_quit
  else
    match name with
    | "return" -> Crash_activate
    | "left" -> Crash_move (crash_move selected (-1))
    | "right" -> Crash_move (crash_move selected 1)
    | "tab" -> Crash_move (crash_move selected 1)
    | "shift+tab" -> Crash_move (crash_move selected (-1))
    | "up" -> Crash_scroll (-1)
    | "down" -> Crash_scroll 1
    | "pageup" -> Crash_scroll_page (-1)
    | "pagedown" -> Crash_scroll_page 1
    | "home" -> Crash_scroll_home
    | "end" -> Crash_scroll_end
    | "q" -> Crash_quit
    | "c" -> Crash_copy
    | "r" -> Crash_restart
    | _ -> Crash_none

let crash_activate selected =
  match selected with 0 -> Crash_copy | 1 -> Crash_restart | _ -> Crash_quit

(* Responsive thresholds *)
let crash_content_width ~width = min 84 (max 24 (width - 4))
let crash_show_subtext ~height = height >= 18
let crash_show_footer ~height = height >= 20

let crash_footer_lines copy_state version =
  [
    (match copy_state with
     | Crash_copied -> "Report copied — paste it into a new GitHub issue."
     | Crash_copy_failed ->
         "Clipboard write failed. Try again or report the crash manually."
     | Crash_idle -> "Copy the report and open a GitHub issue to help us fix this.");
    "OpenCode " ^ version;
  ]

let describe_os ~platform ~release:_ ~arch:_ ~processor_identifier:_ = platform
let describe_terminal ~env:_ = "unknown"
let crash_issue_url ~message:_ ~stack:_ ~version:_ ~os:_ ~terminal:_ =
  "https://github.com/anomalyco/opencode/issues/new"
let crash_lines ~width ~height:_ ~message ~stack ~version ~selected:_ ~copy_state ~scroll:_ =
  wrap_words (max 1 width) (crash_message message)
  @ [ ""; "OpenCode " ^ version ]
  @ crash_footer_lines copy_state version
  @ [ "" ]
  @ wrap_words (max 1 width) (crash_stack stack)

type experiment = {
  experiment_id : string;
  experiment_title : string;
  experiment_description : string;
  experiment_default : bool;
  experiment_flag : string option;
}

(* dialog-experiments.tsx registry, verbatim order *)
let experiments : experiment list = []

let experiments_title = "Experiments"
let experiments_empty = "No experiments available"

let experiment_enabled ~config ~flag_enabled experiment =
  match experiment.experiment_flag with
  | Some flag -> flag_enabled flag
  | None -> (
      match List.assoc_opt experiment.experiment_id config with
      | Some value -> value
      | None -> experiment.experiment_default)

let experiment_env_locked_message experiment =
  "OPENCODE_FLAGS sets " ^ experiment.experiment_title
  ^ ", so this setting cannot change it"

type experiment_change =
  | Experiment_toggle of string * bool (* id, next *)
  | Experiment_env_locked of string (* toast message *)
  | Experiment_saving

let experiment_change ~config ~flag_enabled ~flag_source_env ~saving experiment =
  if saving then Experiment_saving
  else if
    experiment.experiment_flag <> None
    && flag_source_env (Option.get experiment.experiment_flag)
  then Experiment_env_locked (experiment_env_locked_message experiment)
  else
    Experiment_toggle
      ( experiment.experiment_id,
        not (experiment_enabled ~config ~flag_enabled experiment) )

let experiments_dialog ?theme ?color_enabled ?(new_designs = true) ~config
    ~flag_enabled () =
  let items =
    experiments
    |> List.map (fun experiment ->
           Tui_dialog.make_item ~value:experiment.experiment_id
             ~title:experiment.experiment_title
             ~search_text:experiment.experiment_description
             ~footer:
               (if experiment_enabled ~config ~flag_enabled experiment then "on"
                else "off")
             ())
  in
  (* dialog-experiments.tsx: footerHints change ←/→ only while
     new designs are off; renderFilter on (registry non-empty) *)
  Tui_dialog.create ?theme ?color_enabled ~new_designs
    ~kind:Tui_dialog.Commands ~title:experiments_title
    ~title_placeholder:(I18n.tr "Search")
    ~footer_actions:
      (if new_designs then [] else [ ("change", "←/→") ])
    items

(* ---------- DialogStash ---------- *)

(* prompt is the full PromptInfo JSON as stored (text/files/agents/
   skills/pasted/mode): another terminal's entry must survive a
   rewrite here byte-semantically, and remove() matches by deep
   equality on {prompt, timestamp} (prompt/stash.tsx). *)
type stash_entry = {
  stash_id : string;
  text : string;
  timestamp_ms : float;
  prompt : Json.t;
}

let stash_title = "Stash"
let stash_delete_shortcut = "ctrl+d"

(* getRelativeTime; >= 7d falls back to Locale.datetime (caller text) *)
(* JS numbers throughout: a timestamp past the int range (a
   JSON 1e999 parses to Infinity) still compares, where
   int_of_float saturated and read as "just now" *)
let stash_relative_time ~now_ms ~datetime timestamp_ms =
  let diff = now_ms -. timestamp_ms in
  let seconds = floor (diff /. 1000.0) in
  let minutes = floor (seconds /. 60.0) in
  let hours = floor (minutes /. 60.0) in
  let days = floor (hours /. 24.0) in
  if seconds < 60.0 then "just now"
  else if minutes < 60.0 then
    string_of_int (int_of_float minutes) ^ "m ago"
  else if hours < 24.0 then string_of_int (int_of_float hours) ^ "h ago"
  else if days < 7.0 then string_of_int (int_of_float days) ^ "d ago"
  else datetime timestamp_ms

let stash_preview ?(max_length = 50) text =
  let first_line =
    match String.index_opt text '\n' with
    | Some index -> String.sub text 0 index
    | None -> text
  in
  (* dialogs/stash.rs preview: Rust trim (U+0085 NEL goes,
     U+FEFF stays) and select::truncate counting characters,
     not Locale.truncate UTF-16 units -- an astral character
     counts once toward the 50 *)
  Tui_dialog.truncate_chars max_length (Fuzzy.trim_rust first_line)

let stash_line_count text =
  List.length (String.split_on_char '\n' text)

(* most recent first; deleting row asks for the second press *)
let stash_dialog ?theme ?color_enabled
    ?(shortcut = stash_delete_shortcut) ~now_ms ~datetime ~to_delete entries =
  let items =
    entries |> List.rev
    |> List.map (fun entry ->
           let deleting = to_delete = Some entry.stash_id in
           let lines = stash_line_count entry.text in
           (* dialog-stash.tsx: the armed row draws in the
              destructive focused colors *)
           let row_bg, row_fg =
             if deleting then
               let theme =
                 Option.value theme ~default:Tui_theme.default
               in
               ( Some theme.Tui_theme.background_action_destructive.focused,
                 Some theme.Tui_theme.text_action_destructive.focused )
             else (None, None)
           in
           Tui_dialog.make_item ~value:entry.stash_id ?row_bg ?row_fg
             ~title:
               (if deleting then
                  "Press " ^ shortcut ^ " again to confirm"
                else stash_preview entry.text)
             ~description:
               (stash_relative_time ~now_ms ~datetime entry.timestamp_ms)
             ?footer:
               (if lines > 1 then Some ("~" ^ string_of_int lines ^ " lines")
                else None)
             ())
  in
  (* dialog-stash.tsx: default placeholder, delete footer action *)
  Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
    ~title:stash_title ~title_placeholder:(I18n.tr "Search")
    ~footer_actions:[ ("delete", shortcut) ] items

type stash_delete_step = Stash_arm of string | Stash_delete_now of string

let stash_delete_step ~to_delete entry_id =
  if to_delete = Some entry_id then Stash_delete_now entry_id
  else Stash_arm entry_id

(* ---------- DialogImagePreview ---------- *)

type image_item = { uri : string; mention : string option }

let image_title ~index ~count =
  Printf.sprintf "Image %d of %d" (index + 1) count

let image_height ~terminal_height = max 3 (terminal_height - 8)

let image_clamp_index ~count initial =
  max 0 (min (count - 1) initial)

let image_move ~count index direction =
  if count < 2 then index else (index + direction + count) mod count

let image_footer_label ~failed ~index item =
  if failed then (I18n.tr "No preview")
  else Option.value item.mention ~default:("Image " ^ string_of_int (index + 1))

let image_panel ?theme ?color_enabled ~failed ~index images =
  let count = List.length images in
  let index = image_clamp_index ~count index in
  let item = List.nth_opt images index in
  let label =
    match item with
    | Some item -> image_footer_label ~failed ~index item
    | None -> (I18n.tr "No preview")
  in
  let footer =
    if count > 1 then [ ("previous", "←"); ("next", "→") ] else []
  in
  Tui_dialogs.make_panel ?theme ?color_enabled
    ~title:(image_title ~index ~count) ~size:Tui_dialog.Xlarge
    ~footer_actions:footer
    [ (match item with Some item -> item.uri | None -> ""); label ]

(* DialogImagePreview mouse: xlarge centered box (pad/header/pad,
   image max(3,h-8), footer gap + band under new designs, legacy
   footer row between pads); footer previous/next are clickable,
   the esc label and backdrop close, other inside clicks do
   nothing (dialog.tsx backdrop onMouseUp, content stops it). *)
type image_hit = Image_prev | Image_next | Image_close | Image_inside

let image_hit ~width ~height ~count ~new_designs ~x ~y =
  let bw = min (Tui_dialog.dialog_width Tui_dialog.Xlarge) (max 1 (width - 2)) in
  let box_x = max 0 ((width - bw) / 2) in
  let img_h = image_height ~terminal_height:height in
  let box_h = if new_designs then img_h + 7 else img_h + 6 in
  let box_y = max 0 ((height - box_h) / 2) in
  if x < box_x || x >= box_x + bw || y < box_y || y >= box_y + box_h then
    Image_close
  else if
    y = box_y + 1
    && x >= box_x + bw - Tui_dialog.dialog_inset - 3
    && x < box_x + bw - Tui_dialog.dialog_inset
  then Image_close
  else if count < 2 then Image_inside
  else if new_designs then
    (* primary band items right-aligned, band inset 2:
       " previous \xe2\x86\x90 " (12) gap 1 " next \xe2\x86\x92 " (8) *)
    if y <> box_y + img_h + 5 then Image_inside
    else
      let right = box_x + bw - 2 in
      if x >= right - 8 && x < right then Image_next
      else if x >= right - 21 && x < right - 9 then Image_prev
      else Image_inside
  else if y <> box_y + img_h + 4 then Image_inside
  else if x >= box_x + 3 && x < box_x + 13 then Image_prev
  else if x >= box_x + bw - 9 && x < box_x + bw - 3 then Image_next
  else Image_inside

(* ---------- rich media: component/media/{model,viewer,pip,
   seek-bar}.tsx + context/media.tsx (rich_media flag) ---------- *)

type media_kind = Media_image | Media_video | Media_other

type media_item = {
  media_id : string;
  kind : media_kind;
  mime : string;
  uri : string;
  name : string option;
  path : string option; (* absolute path on this terminal's machine *)
  source : string option; (* file:// the sent copy was read from *)
  mention : string option;
}

let media_make ?name ?path ?source ?mention ~id ~kind ~mime uri =
  { media_id = id; kind; mime; uri; name; path; source; mention }

(* model.ts pathFlavor: a server's paths follow its own OS,
   judged from one of its absolute paths (drive or UNC = win32) *)
let media_path_flavor directory =
  let n = String.length directory in
  let drive =
    n >= 3
    && ((directory.[0] >= 'a' && directory.[0] <= 'z')
       || (directory.[0] >= 'A' && directory.[0] <= 'Z'))
    && directory.[1] = ':'
    && (directory.[2] = '\\' || directory.[2] = '/')
  in
  let unc = n >= 2 && directory.[0] = '\\' && directory.[1] = '\\' in
  if drive || unc then Codemode_path.Win32 else Codemode_path.Posix

(* model.ts mediaMime: MEDIA_EXTENSIONS by extname (a dotfile
   like ".png" has no extension; note .bmp/.svg/.avif absent).
   The default flavor is this host's path module. *)
let media_mime_of_name ?flavor name =
  let flavor =
    Option.value flavor
      ~default:
        (if Sys.os_type = "Win32" then Codemode_path.Win32
         else Codemode_path.Posix)
  in
  let ext =
    Tui_input.lowercase_unicode (Codemode_path.extname flavor name)
  in
  List.assoc_opt ext
    [
      (".gif", "image/gif");
      (".jpeg", "image/jpeg");
      (".jpg", "image/jpeg");
      (".png", "image/png");
      (".webp", "image/webp");
      (".mp4", "video/mp4");
      (".mov", "video/quicktime");
      (".m4v", "video/x-m4v");
    ]

(* client mediaHashFromUri: only media:<64 lowercase hex> is a ref *)
let media_hash_of_uri uri =
  if
    String.length uri = 6 + 64
    && String.sub uri 0 6 = "media:"
    && String.for_all
         (fun c ->
           (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
         (String.sub uri 6 64)
  then Some (String.sub uri 6 64)
  else None

(* model.ts mediaKind: mime wins; a missing/generic mime sniffs the
   name's extension; any other concrete mime is "other" *)
let media_kind_of ~mime ?name () =
  let type_ = Tui_input.lowercase_unicode mime in
  let starts prefix =
    String.length type_ >= String.length prefix
    && String.sub type_ 0 (String.length prefix) = prefix
  in
  if starts "image/" then Media_image
  else if starts "video/" then Media_video
  else if type_ <> "" && type_ <> "application/octet-stream" then Media_other
  else
    match Option.bind name media_mime_of_name with
    | Some sniffed ->
        if String.sub sniffed 0 6 = "image/" then Media_image else Media_video
    | None -> Media_other

let media_playable_mimes = [ "video/mp4"; "video/quicktime"; "video/x-m4v" ]

(* model.ts isPlayableVideo: container only, codec unknown till open *)
let media_is_playable item =
  item.kind = Media_video
  && List.exists
       (fun mime -> List.mem mime media_playable_mimes)
       (Tui_input.lowercase_unicode item.mime
       :: (match media_mime_of_name (Option.value item.path ~default:(Option.value item.name ~default:"")) with
           | Some mime -> [ mime ]
           | None -> []))

(* model.ts mediaName's basename: a backslash separates only in
   a Windows path (pathFlavor of the name itself); trailing
   separators drop, as Node's basename does *)
let media_basename name =
  Codemode_path.basename (media_path_flavor name) name

let media_name item =
  match item.name with
  | Some name when media_basename name <> "" -> media_basename name
  | _ -> (
      match item.kind with
      | Media_image -> "Image"
      | Media_video -> "Video"
      | Media_other -> "File")

let media_percent_decode text =
  let hex c =
    if c >= '0' && c <= '9' then Some (Char.code c - Char.code '0')
    else if c >= 'a' && c <= 'f' then Some (Char.code c - Char.code 'a' + 10)
    else if c >= 'A' && c <= 'F' then Some (Char.code c - Char.code 'A' + 10)
    else None
  in
  let buffer = Buffer.create (String.length text) in
  let rec go i =
    if i < String.length text then
      if
        text.[i] = '%' && i + 2 < String.length text
        && hex text.[i + 1] <> None && hex text.[i + 2] <> None
      then begin
        Buffer.add_char buffer
          (Char.chr
             ((Option.get (hex text.[i + 1]) * 16)
             + Option.get (hex text.[i + 2])));
        go (i + 3)
      end
      else begin
        Buffer.add_char buffer text.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buffer

(* model.ts decode(): decodeURIComponent, which rejects a
   malformed escape or invalid UTF-8 instead of passing it by *)
let media_percent_decode_opt text =
  let hex c =
    if c >= '0' && c <= '9' then Some (Char.code c - Char.code '0')
    else if c >= 'a' && c <= 'f' then Some (Char.code c - Char.code 'a' + 10)
    else if c >= 'A' && c <= 'F' then Some (Char.code c - Char.code 'A' + 10)
    else None
  in
  let buffer = Buffer.create (String.length text) in
  let rec go i =
    if i >= String.length text then Some (Buffer.contents buffer)
    else if text.[i] = '%' then
      if i + 2 < String.length text then
        match (hex text.[i + 1], hex text.[i + 2]) with
        | Some hi, Some lo ->
            Buffer.add_char buffer (Char.chr ((hi * 16) + lo));
            go (i + 3)
        | _ -> None
      else None
    else begin
      Buffer.add_char buffer text.[i];
      go (i + 1)
    end
  in
  match go 0 with
  | None -> None
  | Some bytes ->
      (* decodeURIComponent also rejects invalid UTF-8 *)
      let n = String.length bytes in
      let rec valid i =
        if i >= n then true
        else
          let c = Char.code bytes.[i] in
          let len, min =
            if c < 0x80 then (1, 0)
            else if c >= 0xC2 && c <= 0xDF then (2, 0x80)
            else if c >= 0xE0 && c <= 0xEF then (3, 0x800)
            else if c >= 0xF0 && c <= 0xF4 then (4, 0x10000)
            else (0, 0)
          in
          if len = 0 || i + len > n then false
          else
            let rec cont j acc =
              if j = len then acc
              else
                let cc = Char.code bytes.[i + j] in
                if cc < 0x80 || cc > 0xBF then -1
                else cont (j + 1) ((acc lsl 6) lor (cc land 0x3F))
            in
            let cp = cont 1 (c land (0x7F lsr len)) in
            cp >= min && cp <= 0x10FFFF
            && not (cp >= 0xD800 && cp <= 0xDFFF)
            && valid (i + len)
      in
      if valid 0 then Some bytes else None

(* WHATWG URL path normalization for an absolute pathname, as
   URL.parse and the pathname setter both run it: "." segments
   drop (a trailing one leaves the slash), ".." segments pop
   the previous segment -- except a lone Windows drive letter,
   which ".." cannot pop ("/C:/../a" is "/C:/a", not "/a") --
   and empty segments stay ("/a//b" keeps its double slash;
   only a ".." pops an empty segment).  Dot segments include
   their %2e spellings. *)
let media_url_normalize_path pathname =
  let is_dot segment =
    let lower = String.lowercase_ascii segment in
    lower = "." || lower = "%2e"
  in
  let is_dotdot segment =
    let lower = String.lowercase_ascii segment in
    lower = ".." || lower = ".%2e" || lower = "%2e."
    || lower = "%2e%2e"
  in
  let is_drive segment =
    String.length segment = 2
    && ((segment.[0] >= 'a' && segment.[0] <= 'z')
       || (segment.[0] >= 'A' && segment.[0] <= 'Z'))
    && (segment.[1] = ':' || segment.[1] = '|')
  in
  let segments =
    match String.split_on_char '/' pathname with
    | "" :: rest -> rest
    | segments -> segments
  in
  let count = List.length segments in
  let stack =
    List.fold_left
      (fun (index, stack) segment ->
        let last = index = count - 1 in
        let stack =
          if is_dotdot segment then
            let stack =
              match stack with
              | [ drive ] when is_drive drive -> stack
              | _ :: rest -> rest
              | [] -> []
            in
            if last then "" :: stack else stack
          else if is_dot segment then
            if last then "" :: stack else stack
          else segment :: stack
        in
        (index + 1, stack))
      (0, []) segments
    |> snd
  in
  "/" ^ String.concat "/" (List.rev stack)

(* A leading Windows drive segment, spelled "C:" or "C|", is
   normalized to "C:" and a bare one gains its slash
   (file:///c: is /c:/); a longer first segment such as
   "/c|a.png" is no drive and stays verbatim. *)
let media_url_drive_path pathname =
  let len = String.length pathname in
  if
    len >= 3 && pathname.[0] = '/'
    && ((pathname.[1] >= 'a' && pathname.[1] <= 'z')
       || (pathname.[1] >= 'A' && pathname.[1] <= 'Z'))
    && (pathname.[2] = ':' || pathname.[2] = '|')
    && (len = 3 || pathname.[3] = '/')
  then
    String.sub pathname 0 2 ^ ":"
    ^ String.sub pathname 3 (len - 3)
    ^ if len = 3 then "/" else ""
  else pathname

(* A file: URL as URL.parse reads it: (host, pathname), the
   pathname absolute with dot segments resolved and backslashes
   as separators (a special scheme), localhost as no host, and
   query/fragment dropped. None when it is not a file: URL. *)
let media_file_url_parts url =
  let lower = String.lowercase_ascii url in
  if not (String.length lower >= 5 && String.sub lower 0 5 = "file:") then
    None
  else
    let rest = String.sub url 5 (String.length url - 5) in
    let rest =
      let cut =
        [ String.index_opt rest '#'; String.index_opt rest '?' ]
        |> List.filter_map Fun.id
        |> List.fold_left min (String.length rest)
      in
      String.sub rest 0 cut
    in
    let rest = String.map (fun c -> if c = '\\' then '/' else c) rest in
    let host, pathname =
      if String.length rest >= 2 && String.sub rest 0 2 = "//" then
        let after = String.sub rest 2 (String.length rest - 2) in
        let authority, path =
          match String.index_opt after '/' with
          | Some i ->
              ( String.sub after 0 i,
                String.sub after i (String.length after - i) )
          | None -> (after, "/")
        in
        let host = String.lowercase_ascii authority in
        ((if host = "localhost" then "" else host), path)
      else ("", if rest = "" then "/" else rest)
    in
    if
      String.contains host '@'
      || (String.contains host ':'
         && not
              (String.length host >= 2 && host.[0] = '['
              && host.[String.length host - 1] = ']'))
    then None
    else
      let pathname =
        if pathname <> "" && pathname.[0] = '/' then pathname
        else "/" ^ pathname
      in
      let pathname =
        media_url_drive_path (media_url_normalize_path pathname)
      in
      Some (host, pathname)

(* model.ts fileURL: the file:// URL of a POSIX or Windows
   server path; % and (on POSIX) backslash are escaped first,
   then the result is assigned to a fresh file:/// URL's
   pathname, so the pathname setter's own reading applies:
   dot segments resolve ("/tmp/../etc/a.mp4" names
   file:///etc/a.mp4, a drive letter cannot be popped), a
   leading "//" names a host (a UNC path, or a POSIX
   "//server/share" generated image, is file://server/share,
   and "//localhost/..." is hostless), and a host the setter
   rejects (a port, credentials, a forbidden domain code
   point such as the space in "//my server/...", escaped to
   %20 before the assignment) leaves the URL untouched at
   file:///. *)
let media_file_url file =
  let windows = media_path_flavor file = Codemode_path.Win32 in
  let buffer = Buffer.create (String.length file + 8) in
  String.iter
    (fun c ->
      let code = Char.code c in
      if c = '%' then Buffer.add_string buffer "%25"
      else if c = '\\' then
        Buffer.add_string buffer (if windows then "/" else "%5C")
      else if
        code <= 0x20 || code >= 0x7F
        || List.mem c [ '"'; '#'; '<'; '>'; '?'; '^'; '`'; '{'; '}' ]
      then Buffer.add_string buffer (Printf.sprintf "%%%02X" code)
      else Buffer.add_char buffer c)
    file;
  let assigned = Buffer.contents buffer in
  let starts_with prefix =
    String.length assigned >= String.length prefix
    && String.sub assigned 0 (String.length prefix) = prefix
  in
  if starts_with "//" then
    let after =
      String.sub assigned 2 (String.length assigned - 2)
    in
    let authority, path =
      match String.index_opt after '/' with
      | Some i ->
          ( String.sub after 0 i,
            String.sub after i (String.length after - i) )
      | None -> (after, "/")
    in
    let bracketed =
      String.length authority >= 2
      && authority.[0] = '['
      && authority.[String.length authority - 1] = ']'
    in
    if
      String.contains authority '%'
      || String.contains authority '@'
      || String.contains authority '|'
      || (String.contains authority ':' && not bracketed)
      || ((String.contains authority '['
          || String.contains authority ']')
         && not bracketed)
    then "file:///"
    else
      let host = String.lowercase_ascii authority in
      let host = if host = "localhost" then "" else host in
      "file://" ^ host ^ media_url_drive_path (media_url_normalize_path path)
  else
    let path =
      if starts_with "/" then assigned else "/" ^ assigned
    in
    "file://" ^ media_url_drive_path (media_url_normalize_path path)

(* model.ts mediaPath: local path, else the file: URL's path
   (uri first, then source); a Windows drive or UNC host keeps
   its backslashes; a malformed escape stays raw *)
let media_path item =
  match item.path with
  | Some _ as path -> path
  | None ->
      let lower = String.lowercase_ascii item.uri in
      let url =
        if String.length lower >= 5 && String.sub lower 0 5 = "file:" then
          Some item.uri
        else item.source
      in
      (match Option.bind url media_file_url_parts with
       | None -> None
       | Some (host, pathname) ->
           let pathname =
             Option.value (media_percent_decode_opt pathname)
               ~default:pathname
           in
           let backslashed =
             String.map (fun c -> if c = '/' then '\\' else c) pathname
           in
           if host <> "" then Some ("\\\\" ^ host ^ backslashed)
           else if
             String.length pathname >= 4
             && pathname.[0] = '/'
             && ((pathname.[1] >= 'a' && pathname.[1] <= 'z')
                || (pathname.[1] >= 'A' && pathname.[1] <= 'Z'))
             && pathname.[2] = ':' && pathname.[3] = '/'
           then
             Some
               (String.map
                  (fun c -> if c = '/' then '\\' else c)
                  (String.sub pathname 1 (String.length pathname - 1)))
           else Some pathname)

(* model.ts mediaFileKey: mediaPath spelled one way for every
   spelling of the file (a Windows drive upper-cased) *)
let media_file_key item =
  Option.map
    (fun path ->
      if
        String.length path >= 2
        && path.[1] = ':'
        && path.[0] >= 'a' && path.[0] <= 'z'
      then
        String.make 1 (Char.uppercase_ascii path.[0])
        ^ String.sub path 1 (String.length path - 1)
      else path)
    (media_path item)

(* model.ts mediaSource: a file: URL, or the source a copy was
   read from, names the file whatever local path the item also
   carries; other URIs name their content *)
let media_source_key item =
  match media_file_key { item with path = None } with
  | Some key -> key
  | None -> item.uri

(* model.ts locationPath: the /-separated path of a server file
   inside [directory]; on a POSIX server a backslash is part of
   a name *)
let media_location_path ~file ~directory =
  let flavor = media_path_flavor directory in
  let relative =
    Codemode_path.relative flavor ~base:directory directory file
  in
  let sep = Codemode_path.sep flavor in
  if
    relative = "" || relative = ".."
    || (String.length relative > 3
       && String.sub relative 0 3 = ".." ^ sep)
    || Codemode_path.is_absolute flavor relative
  then None
  else
    Some
      (if sep = "/" then relative
       else String.map (fun c -> if c = '\\' then '/' else c) relative)

(* model.ts mentionedVideos: the playable videos a reply's text
   names, deduplicated first-mention-first, as server paths in
   the flavor of [directory]. A span in backticks, quotes or a
   link target may hold spaces; a link's label is skipped; a
   quote inside a word opens no span. Only lines naming a
   playable extension are tokenized. *)
let media_mentioned_videos ~directory ?home text =
  let flavor = media_path_flavor directory in
  (* UTF-8 codepoints with byte offsets; invalid bytes stand
     alone, as a lone surrogate would *)
  let decode_utf8 text =
    let n = String.length text in
    let rec go i acc =
      if i >= n then Array.of_list (List.rev acc)
      else
        let c = Char.code text.[i] in
        let len =
          if c < 0x80 then 1
          else if c >= 0xC2 && c <= 0xDF then 2
          else if c >= 0xE0 && c <= 0xEF then 3
          else if c >= 0xF0 && c <= 0xF4 then 4
          else 1
        in
        if len = 1 || i + len > n then go (i + 1) ((c, i, 1) :: acc)
        else
          let rec cont j acc_cp =
            if j = len then acc_cp
            else
              let cc = Char.code text.[i + j] in
              if cc < 0x80 || cc > 0xBF then -1
              else cont (j + 1) ((acc_cp lsl 6) lor (cc land 0x3F))
          in
          let cp = cont 1 (c land (0x7F lsr len)) in
          if cp < 0 then go (i + 1) ((c, i, 1) :: acc)
          else go (i + len) ((cp, i, len) :: acc)
    in
    go 0 []
  in
  let is_space cp =
    List.mem cp
      [
        0x09; 0x0A; 0x0B; 0x0C; 0x0D; 0x20; 0xA0; 0x1680; 0x2000; 0x2001;
        0x2002; 0x2003; 0x2004; 0x2005; 0x2006; 0x2007; 0x2008; 0x2009;
        0x200A; 0x2028; 0x2029; 0x202F; 0x205F; 0x3000; 0xFEFF;
      ]
  in
  (* \p{L} / \p{N}: the span guards are
     (?<![\p{L}\p{N}_]) / (?![\p{L}\p{N}_]), so a symbol, emoji,
     combining mark or unassigned code point flanking a quote
     still lets the span open -- the former "everything from
     U+00AA up" approximation counted those as letters and a
     spaced quoted file after one was never collected *)
  let is_letter_digit = Unicode_norm.is_letter_or_number in
  let trim text =
    let points = decode_utf8 text in
    let count = Array.length points in
    let first = ref 0 and last = ref (count - 1) in
    while !first < count && is_space (let cp, _, _ = points.(!first) in cp) do
      incr first
    done;
    while !last >= !first && is_space (let cp, _, _ = points.(!last) in cp) do
      decr last
    done;
    if !first > !last then ""
    else
      let _, start, _ = points.(!first) in
      let _, stop, len = points.(!last) in
      String.sub text start (stop + len - start)
  in
  (* word(): sentence punctuation and emphasis stars drop, and a
     key=value flag names its value; a lone * stays a glob *)
  let word text =
    let points = decode_utf8 text in
    let count = Array.length points in
    let cp_at i = let cp, _, _ = points.(i) in cp in
    let byte_start i = let _, start, _ = points.(i) in start in
    let byte_end i = let _, start, len = points.(i) in start + len in
    let slice first last =
      if first > last then ""
      else String.sub text (byte_start first) (byte_end last - byte_start first)
    in
    let punct cp =
      List.mem cp
        [
          0x2E; 0x2C; 0x3B; 0x3A; 0x21; 0x3F; 0x3002; 0x3001; 0xFF0C;
          0xFF0E; 0xFF1B; 0xFF1A; 0xFF01; 0xFF1F; 0x2026;
        ]
    in
    let last = ref (count - 1) in
    while !last >= 0 && punct (cp_at !last) do
      decr last
    done;
    while !last >= 0 && cp_at !last = 0x2A do
      decr last
    done;
    let first = ref 0 in
    if !last >= 0 && cp_at 0 = 0x2A then begin
      let stars = ref 0 in
      while !stars <= !last && cp_at !stars = 0x2A do
        incr stars
      done;
      if
        !stars <= !last
        && not (List.mem (cp_at !stars) [ 0x2A; 0x2F; 0x2E; 0x5C ])
      then first := !stars
    end;
    let bare = slice !first !last in
    (* ^[\w-]+= *)
    match String.index_opt bare '=' with
    | Some i
      when i > 0
           && String.for_all
                (fun c ->
                  (c >= 'a' && c <= 'z')
                  || (c >= 'A' && c <= 'Z')
                  || (c >= '0' && c <= '9')
                  || c = '_' || c = '-')
                (String.sub bare 0 i) ->
        String.sub bare (i + 1) (String.length bare - i - 1)
    | _ -> bare
  in
  (* One MENTION match at codepoint [i] of [line]: the end index
     and groups 1-6 (spans, link targets, word). With
     [word_only], only the WORD alternative, as a span's words
     are read. *)
  let match_at ~word_only line points i =
    let count = Array.length points in
    let cp_at j = if j < count then let cp, _, _ = points.(j) in cp else -1 in
    let slice first last =
      if first > last then ""
      else
        let _, start, _ = points.(first) in
        let _, stop, len = points.(last) in
        String.sub line start (stop + len - start)
    in
    let groups = Array.make 7 None in
    let word_match () =
      let word_char cp =
        not
          (is_space cp
          || List.mem cp [ 0x60; 0x22; 0x27; 0x28; 0x29; 0x5B; 0x5D; 0x3C; 0x3E ])
      in
      let units_from start =
        let rec go j units =
          if j < count && word_char (cp_at j) then go (j + 1) (units + 1)
          else if j < count && cp_at j = 0x28 then
            let rec inner k =
              if k < count && word_char (cp_at k) then inner (k + 1) else k
            in
            let k = inner (j + 1) in
            if k < count && cp_at k = 0x29 then go (k + 1) (units + 1)
            else (j, units)
          else (j, units)
        in
        go start 0
      in
      (* \(? units \)?, the opening paren tried first *)
      let attempt start =
        let stop, units = units_from start in
        if units = 0 then None
        else
          Some
            (if stop < count && cp_at stop = 0x29 then stop + 1 else stop)
      in
      let result =
        if i < count && cp_at i = 0x28 then
          match attempt (i + 1) with
          | Some _ as found -> found
          | None -> attempt i
        else attempt i
      in
      match result with
      | None -> None
      | Some stop ->
          (* group 6 is the units alone, without outer parens *)
          let start =
            if i < count && cp_at i = 0x28 && snd (units_from (i + 1)) > 0
            then i + 1
            else i
          in
          let units_end, _ = units_from start in
          groups.(6) <- Some (slice start (units_end - 1));
          Some (stop, groups)
    in
    if word_only then word_match ()
    else if i < count && cp_at i = 0x60 then
      (* `span` *)
      let rec find j =
        if j >= count then None
        else if cp_at j = 0x60 then
          if j > i + 1 then begin
            groups.(1) <- Some (slice (i + 1) (j - 1));
            Some (j + 1, groups)
          end
          else None
        else find (j + 1)
      in
      match find (i + 1) with Some _ as found -> found | None -> word_match ()
    else if i < count && (cp_at i = 0x22 || cp_at i = 0x27) then
      let quote = cp_at i in
      let before_ok =
        i = 0 || not (is_letter_digit (cp_at (i - 1)) || cp_at (i - 1) = 0x5F)
      in
      let rec find j =
        if j >= count then None
        else if cp_at j = quote then
          if
            j > i + 1 && before_ok
            && (j + 1 >= count
               || not (is_letter_digit (cp_at (j + 1)) || cp_at (j + 1) = 0x5F))
          then begin
            groups.(if quote = 0x22 then 2 else 3) <- Some (slice (i + 1) (j - 1));
            Some (j + 1, groups)
          end
          else None
        else find (j + 1)
      in
      match find (i + 1) with Some _ as found -> found | None -> word_match ()
    else if i < count && cp_at i = 0x5B then
      (* [label](target) *)
      let rec label j =
        if j >= count then None
        else if cp_at j = 0x5D then Some j
        else if cp_at j = 0x5B then None
        else label (j + 1)
      in
      let link =
        match label (i + 1) with
        | Some close when close + 1 < count && cp_at (close + 1) = 0x28 ->
            let start = close + 2 in
            let angle =
              if start < count && cp_at start = 0x3C then
                let rec find j =
                  if j >= count then None
                  else if cp_at j = 0x3E then
                    if j > start + 1 && j + 1 < count && cp_at (j + 1) = 0x29
                    then Some (j + 2, slice (start + 1) (j - 1))
                    else None
                  else if cp_at j = 0x3C then None
                  else find (j + 1)
                in
                find (start + 1)
              else None
            in
            (match angle with
             | Some (stop, target) ->
                 groups.(4) <- Some target;
                 Some (stop, groups)
             | None ->
                 (* [^()]* ( \( [^()]* \) [^()]* )* then \) *)
                 let rec plain j =
                   if j < count && cp_at j <> 0x28 && cp_at j <> 0x29 then
                     plain (j + 1)
                   else j
                 in
                 let rec iterations j =
                   if j < count && cp_at j = 0x28 then
                     let inner = plain (j + 1) in
                     if inner < count && cp_at inner = 0x29 then
                       iterations (plain (inner + 1))
                     else j
                   else j
                 in
                 let stop = iterations (plain start) in
                 if stop < count && cp_at stop = 0x29 then begin
                   groups.(5) <- Some (slice start (stop - 1));
                   Some (stop + 1, groups)
                 end
                 else None)
        | _ -> None
      in
      match link with Some _ as found -> found | None -> word_match ()
    else word_match ()
  in
  let matches ~word_only line =
    let points = decode_utf8 line in
    let count = Array.length points in
    let rec go i acc =
      if i >= count then List.rev acc
      else
        match match_at ~word_only line points i with
        | Some (stop, groups) -> go (max stop (i + 1)) (groups :: acc)
        | None -> go (i + 1) acc
    in
    go 0 []
  in
  let mentions line =
    matches ~word_only:false line
    |> List.concat_map (fun groups ->
           let target =
             match groups.(4) with
             | Some _ as target -> target
             | None ->
                 Option.map
                   (fun target ->
                     (* a quoted title may follow the target:
                        the title strip's separator is the full JS
                        whitespace set, so a NBSP or ideographic
                        space before the title also separates it,
                        and the cut is before that codepoint,
                        not its last byte *)
                     let n = String.length target in
                     if n >= 2 && target.[n - 1] = '"' then
                       match String.rindex_from_opt target (n - 2) '"' with
                       | Some open_quote when open_quote > 0 -> (
                           let points = decode_utf8 target in
                           let before =
                             Array.fold_left
                               (fun acc (cp, start, len) ->
                                 if start + len = open_quote then
                                   Some (cp, start)
                                 else acc)
                               None points
                           in
                           match before with
                           | Some (cp, start) when is_space cp ->
                               String.sub target 0 start
                           | _ -> target)
                       | _ -> target
                     else target)
                   groups.(5)
           in
           match target with
           | Some target ->
               let target = trim target in
               let lower = String.lowercase_ascii target in
               [
                 (if
                    String.length lower >= 5
                    && String.sub lower 0 5 = "file:"
                  then target
                  else Option.value (media_percent_decode_opt target) ~default:target);
               ]
           | None ->
               let span =
                 trim
                   (Option.value
                      (match groups.(1) with
                       | Some _ as span -> span
                       | None -> (
                           match groups.(2) with
                           | Some _ as span -> span
                           | None -> (
                               match groups.(3) with
                               | Some _ as span -> span
                               | None -> groups.(6))))
                      ~default:"")
               in
               let points = decode_utf8 span in
               if
                 not
                   (Array.exists
                      (fun (cp, _, _) -> is_space cp)
                      points)
               then [ word span ]
               else
                 span
                 :: (matches ~word_only:true span
                     |> List.filter_map (fun groups ->
                            Option.map word groups.(6))))
  in
  let mention_path mention =
    let lower = String.lowercase_ascii mention in
    let file =
      if String.contains mention '*' || String.contains mention '?' then None
      else if
        String.length lower >= 5 && String.sub lower 0 5 = "file:"
      then
        (* a fragment names no file; another host neither.  Only
           a non-empty fragment rejects (url.hash): a trailing
           bare "#" still names the file *)
        if
          let n = String.length mention in
          let rec fragment i =
            i < n - 1 && (mention.[i] = '#' || fragment (i + 1))
          in
          fragment 0
        then None
        else
          match media_file_url_parts mention with
          | Some ("", pathname) ->
              Option.map
                (fun pathname ->
                  (* decode(pathname).replace(/^\/(?=[a-z]:\/)/i,
                     ""): only a drive path loses its leading
                     slash; "/C/..." stays rooted *)
                  if
                    String.length pathname >= 4
                    && pathname.[0] = '/'
                    && ((pathname.[1] >= 'a' && pathname.[1] <= 'z')
                       || (pathname.[1] >= 'A' && pathname.[1] <= 'Z'))
                    && pathname.[2] = ':' && pathname.[3] = '/'
                  then
                    String.sub pathname 1 (String.length pathname - 1)
                  else pathname)
                (media_percent_decode_opt pathname)
          | _ -> None
      else Some mention
    in
    match file with
    | None | Some "" -> None
    | Some file ->
        let n = String.length file in
        if
          n >= 2
          && (file.[0] = '\\' || file.[0] = '/')
          && (file.[1] = '\\' || file.[1] = '/')
        then None
        else if
          n >= 3
          && ((file.[0] >= 'a' && file.[0] <= 'z')
             || (file.[0] >= 'A' && file.[0] <= 'Z'))
          && file.[1] = ':' && (file.[2] = '\\' || file.[2] = '/')
        then
          if flavor = Codemode_path.Win32 then Some file else None
        else if
          (* another scheme names no server file *)
          n >= 2
          && ((file.[0] >= 'a' && file.[0] <= 'z')
             || (file.[0] >= 'A' && file.[0] <= 'Z'))
          &&
          let rec scheme i =
            if i >= n then false
            else if file.[i] = ':' then true
            else if
              (file.[i] >= 'a' && file.[i] <= 'z')
              || (file.[i] >= 'A' && file.[i] <= 'Z')
              || (file.[i] >= '0' && file.[i] <= '9')
              || file.[i] = '+' || file.[i] = '-' || file.[i] = '.'
            then scheme (i + 1)
            else false
          in
          scheme 1
        then None
        else if n >= 2 && file.[0] = '~' && (file.[1] = '\\' || file.[1] = '/')
        then
          Option.map
            (fun home ->
              Codemode_path.join flavor
                [ home; String.sub file 2 (n - 2) ])
            home
        else Some file
  in
  let playable_extension line =
    let lower = String.lowercase_ascii line in
    List.exists
      (fun ext ->
        let rec find i =
          i + String.length ext <= String.length lower
          && (String.sub lower i (String.length ext) = ext || find (i + 1))
        in
        find 0)
      [ ".mp4"; ".mov"; ".m4v" ]
  in
  let files =
    text |> String.split_on_char '\n'
    |> List.filter playable_extension
    |> List.concat_map mentions
    |> List.filter_map (fun mention ->
           Option.map
             (fun file -> Codemode_path.resolve flavor ~base:directory [ file ])
             (mention_path mention))
  in
  let seen = ref [] in
  files
  |> List.filter (fun file ->
         if List.mem file !seen then false
         else begin
           seen := file :: !seen;
           true
         end)
  |> List.filter_map (fun file ->
         match media_mime_of_name ~flavor file with
         | Some mime
           when List.mem mime media_playable_mimes
                && not
                     (String.length file >= 2
                     && file.[0] = '\\' && file.[1] = '\\') ->
             Some (file, mime)
         | _ -> None)

(* model.ts viewerMedia: each file once at first appearance; the
   index is [item]'s file, or the last item without one *)
let media_viewer_items ?item items =
  let seen = ref [] in
  let unique =
    List.filter
      (fun entry ->
        let key = media_source_key entry in
        if List.mem_assoc key !seen then false
        else begin
          seen := (key, List.length !seen) :: !seen;
          true
        end)
      items
  in
  let index =
    match item with
    | Some item -> Option.value (List.assoc_opt (media_source_key item) !seen) ~default:0
    | None -> List.length unique - 1
  in
  (unique, max 0 index)

(* viewer.tsx unsupported() *)
let media_playable_hint =
  "The viewer plays MP4, MOV and M4V files with H.264 video and AAC audio."

let media_unsupported item =
  match item.kind with
  | Media_other -> Some [ "No preview for this file"; item.mime ]
  | Media_video when not (media_is_playable item) ->
      Some
        [
          "Can't play " ^ (if item.mime = "" then "this video" else item.mime);
          media_playable_hint;
        ]
  | _ -> None

(* tile.tsx formatDuration / seek-bar.tsx formatTimecode *)
let media_format_duration seconds =
  let total = max 0 (int_of_float (Float.round seconds)) in
  let minutes = total / 60 in
  let clock = Printf.sprintf "%d:%02d" (minutes mod 60) (total mod 60) in
  if total >= 3600 then
    Printf.sprintf "%d:%s" (total / 3600)
      (if String.length clock < 5 then "0" ^ clock else clock)
  else clock

let media_format_timecode seconds =
  media_format_duration (Float.floor (max 0. seconds))

(* viewer.tsx geometry: roomy at height >= 22 (header/stage/
   controls gain a margin row), filmstrip over 1 item at
   height >= 24 (CARD_HEIGHT 4 + name row, marginTop 1) *)
let media_roomy ~height = height >= 22
let media_filmstrip ~height ~count = count > 1 && height >= 24

(* viewer.tsx strip(): cards share the width evenly within
   [12,18], the window keeps the current item near its middle *)
let media_strip ~width ~count ~index =
  if count <= 0 then (12, 0, 0)
  else
    let room = width - 4 + 2 in
    let card = max 12 (min 18 (room / count - 2)) in
    let shown = max 1 (min count (room / (card + 2))) in
    let first = max 0 (min (count - shown) (index - (shown / 2))) in
    (card, first, shown)

(* pip.tsx geometry: width clamp(round(w/3), min(24,w), 48);
   video height from aspect (16/9 until metadata), at most half
   the terminal; until dragged it sits right, above the prompt
   (top = h - videoHeight - 10), clamped on screen *)
let media_pip_width ~width = max (min 24 width) (min 48 ((width + 1) / 3))

let media_pip_video_height ~width ~height ?aspect () =
  let aspect = Option.value aspect ~default:(16. /. 9.) in
  (* cellAspect defaults to 2 without a pixel resolution *)
  max 2 (min (int_of_float (Float.round (float_of_int width /. (aspect *. 2.)))) (height / 2))

let media_pip_place ~width ~height ~pip_width ~video_height ?moved () =
  let left, top =
    match moved with
    | Some place -> place
    | None -> (width - pip_width - 2, height - video_height - 10)
  in
  ( max 0 (min (width - pip_width) left),
    max 0 (min (height - video_height - 2) top) )

(* seek-bar.tsx TransportControls: the total goes before the bar
   would shrink below 10 cells (gap 2 viewer / 1 pip) *)
let media_show_total ~bar_width ~total ~gap ~shown =
  bar_width >= 10 + (if shown then 0 else String.length total + gap)

(* seek-bar.tsx SeekBar head column *)
let media_seek_head ~width ~position ~duration =
  if duration > 0. && width > 1 then
    int_of_float
      (Float.round (min duration position /. duration *. float_of_int (width - 1)))
  else 0

(* viewer.tsx KEYS panel content *)
let media_keys_groups =
  [
    ( "Playback",
      [
        ("space", "Play or pause");
        ("⇧← ⇧→", "Seek 5 seconds");
        (", .", "Step one frame");
        ("0–9", "Jump to 0–90%");
        ("↑ ↓", "Volume");
        ("m", "Mute");
        ("l", "Loop");
      ] );
    ("Navigate", [ ("← →", "Previous or next"); ("p", "Picture-in-picture"); ("esc", (I18n.tr "Close")) ]);
    ( "View",
      [
        ("+ -", "Zoom");
        ("f", "Fit, fill, actual size");
        ("r", "Reset zoom");
        ("⇧← ⇧→", "Pan a zoomed picture");
        ("drag", "Pan a zoomed picture");
        ("i", "Details");
        ("c", "Copy path");
        ("?", "Keys");
      ] );
  ]


(* tile.tsx posterTime: 10% in, past the opening fade, at most
   30 s; a clip under 3 s posters at its start *)
let media_poster_time duration =
  if duration < 3. then 0. else min (duration *. 0.1) 30.

(* strip.tsx stripTiles: the tile widths a strip shows in
   [width] cells — all that fit, beside "+N more" while some
   are hidden (square images, 16:9 videos, cells twice as tall
   as wide, a one-cell gap after each) *)
let media_strip_tiles items ~width ~height =
  let widths =
    List.map
      (fun item ->
        int_of_float
          (Float.round
             (float_of_int height
             *. if item.kind = Media_video then 32. /. 9. else 2.)))
      items
  in
  let ends, used =
    List.fold_left
      (fun (ends, used) tile ->
        let used = used + tile + 1 in
        (ends @ [ used ], used))
      ([], -1) widths
  in
  if used <= width then widths
  else
    let reserve =
      String.length ("+" ^ string_of_int (List.length items) ^ " more") + 3
    in
    let hidden =
      let rec find index = function
        | [] -> List.length ends
        | end_ :: rest ->
            if end_ + reserve > width then index else find (index + 1) rest
      in
      find 0 ends
    in
    (* at least one shows; a lone tile that does not fit shrinks
       to the space beside the "+N more" tile *)
    let count = max 1 hidden in
    let room =
      max 4 (width - if count < List.length items then reserve else 0)
    in
    widths
    |> List.filteri (fun index _ -> index < count)
    |> List.map (fun tile -> min room tile)

(* strip.tsx keepMediaItems: [next] reusing the item in
   [previous] with the same id and file, so a strip keeps its
   mounted tiles when its items are collected again. Location
   is not carried by ococ items (the server is this machine). *)
let media_keep_items previous next =
  let kept =
    List.map
      (fun item ->
        match
          List.find_opt (fun old -> old.media_id = item.media_id) previous
        with
        | Some old
          when (match old.path with
                | Some path -> Some path = item.path
                | None -> old.uri = item.uri) ->
            old
        | _ -> item)
      next
  in
  if
    List.length kept = List.length previous
    && List.for_all2 (fun a b -> a == b) kept previous
  then previous
  else kept

(* media/zoom.ts: zoom 1 fits the whole source in the stage;
   x/y are the source pixel at the center of the view. The crop
   is whole source pixels, the rect the cells it covers. *)
type media_size = { media_w : float; media_h : float }
type media_region = {
  region_left : float;
  region_top : float;
  region_w : float;
  region_h : float;
}

type media_zoom_view = { zoom : float; zoom_x : float; zoom_y : float }

type media_zoom_layout = {
  layout_view : media_zoom_view;
  crop : media_region;
  rect : media_region;
  scale : float;
}

let media_max_zoom = 32.

let media_initial_view source =
  { zoom = 1.; zoom_x = source.media_w /. 2.; zoom_y = source.media_h /. 2. }

let media_clamp value low high = min high (max low value)

let media_fit_scale ~source ~stage ~cell_aspect =
  min (stage.media_w /. source.media_w)
    (stage.media_h *. cell_aspect /. source.media_h)

let media_layout_view ~source ~stage ~cell_aspect view =
  let zoom = media_clamp view.zoom 1. media_max_zoom in
  let scale = media_fit_scale ~source ~stage ~cell_aspect *. zoom in
  let exact_w = min source.media_w (stage.media_w /. scale) in
  let exact_h =
    min source.media_h (stage.media_h *. cell_aspect /. scale)
  in
  let x =
    media_clamp view.zoom_x (exact_w /. 2.) (source.media_w -. (exact_w /. 2.))
  in
  let y =
    media_clamp view.zoom_y (exact_h /. 2.) (source.media_h -. (exact_h /. 2.))
  in
  let width = media_clamp (Float.round exact_w) 1. source.media_w in
  let height = media_clamp (Float.round exact_h) 1. source.media_h in
  let crop =
    {
      region_left =
        media_clamp
          (Float.round (x -. (width /. 2.)))
          0. (source.media_w -. width);
      region_top =
        media_clamp
          (Float.round (y -. (height /. 2.)))
          0. (source.media_h -. height);
      region_w = width;
      region_h = height;
    }
  in
  (* fittedRect: as fit="fit" sizes and centers the crop *)
  let aspect = crop.region_w /. crop.region_h *. cell_aspect in
  let rows = min (stage.media_w /. aspect) stage.media_h in
  let rect_w = max 1. (Float.round (aspect *. rows)) in
  let rect_h = max 1. (Float.round rows) in
  let rect =
    {
      region_left = Float.floor ((stage.media_w -. rect_w) /. 2.);
      region_top = Float.floor ((stage.media_h -. rect_h) /. 2.);
      region_w = rect_w;
      region_h = rect_h;
    }
  in
  { layout_view = { zoom; zoom_x = x; zoom_y = y }; crop; rect; scale }

let media_source_point layout ~source ~x ~y =
  let rect = layout.rect and crop = layout.crop in
  ( media_clamp
      (crop.region_left
      +. ((x +. 0.5 -. rect.region_left) /. rect.region_w *. crop.region_w))
      0. source.media_w,
    media_clamp
      (crop.region_top
      +. ((y +. 0.5 -. rect.region_top) /. rect.region_h *. crop.region_h))
      0. source.media_h )

(* zoomAt: multiply the zoom, keeping the source pixel under
   the point (stage cells, default its center) where it is; a
   product within rounding of 1 snaps to the fit *)
let media_zoom_at ~source ~stage ~cell_aspect view factor ?point () =
  let current = media_layout_view ~source ~stage ~cell_aspect view in
  let point_x, point_y =
    Option.value point ~default:(stage.media_w /. 2., stage.media_h /. 2.)
  in
  let anchor_x, anchor_y =
    media_source_point current ~source ~x:point_x ~y:point_y
  in
  let product = current.layout_view.zoom *. factor in
  let zoom =
    media_clamp
      (if abs_float (product -. 1.) < 1e-9 then 1. else product)
      1. media_max_zoom
  in
  let scale = media_fit_scale ~source ~stage ~cell_aspect *. zoom in
  let x = anchor_x -. ((point_x +. 0.5 -. (stage.media_w /. 2.)) /. scale) in
  let y =
    anchor_y
    -. ((point_y +. 0.5 -. (stage.media_h /. 2.)) *. cell_aspect /. scale)
  in
  (media_layout_view ~source ~stage ~cell_aspect { zoom; zoom_x = x; zoom_y = y })
    .layout_view

(* panBy: move the image by whole cells, as dragging does *)
let media_pan_by ~source ~stage ~cell_aspect view dx dy =
  let current = media_layout_view ~source ~stage ~cell_aspect view in
  (media_layout_view ~source ~stage ~cell_aspect
     {
       zoom = current.layout_view.zoom;
       zoom_x = current.layout_view.zoom_x -. (dx /. current.scale);
       zoom_y =
         current.layout_view.zoom_y -. (dy *. cell_aspect /. current.scale);
     })
    .layout_view

(* fillZoom: the zoom at which the source covers the stage;
   actualZoom: one source pixel per terminal pixel *)
let media_fill_zoom ~source ~stage ~cell_aspect =
  let columns = stage.media_w /. source.media_w in
  let rows = stage.media_h *. cell_aspect /. source.media_h in
  media_clamp (max columns rows /. min columns rows) 1. media_max_zoom

let media_actual_zoom ~source ~stage ~cell_aspect ~cell_pixels =
  media_clamp
    (1. /. cell_pixels /. media_fit_scale ~source ~stage ~cell_aspect)
    1. media_max_zoom

(* media/file.ts pruneMediaFiles selection: unused past the
   limit goes, then least recently used until the rest fit in
   the byte budget; a temporary file past its limit is a
   leftover. [files] are (name, size, used_ms), newest first
   after sorting here as the original sorts. *)
let media_file_limits =
  (7 * 24 * 60 * 60 * 1000, 2 * 1024 * 1024 * 1024, 24 * 60 * 60 * 1000)

let media_prune_selection ?(limits = media_file_limits) ~now_ms files =
  let unused_ms, byte_limit, temporary_ms = limits in
  let sorted =
    List.sort (fun (_, _, a) (_, _, b) -> compare b a) files
  in
  let total = ref 0 in
  List.filter_map
    (fun (name, size, used) ->
      let temporary =
        String.length name >= 4
        && String.sub name (String.length name - 4) 4 = ".tmp"
      in
      if temporary then
        if now_ms - used > temporary_ms then Some name else None
      else if now_ms - used > unused_ms then Some name
      else begin
        total := !total + size;
        if !total > byte_limit then Some name else None
      end)
    sorted

(* seek-bar.tsx createSeekThrottle: at most one seek per
   interval — 120 ms, or twice the last call's cost — never
   twice in a row with the same time. Pure state; the caller
   supplies the clock and runs the returned seek. *)
type media_seek_throttle = {
  seek_pending : float option;
  seek_last : float option;
  seek_next_ms : float;
  seek_timer : bool;
}

let media_seek_throttle_init =
  {
    seek_pending = None;
    seek_last = None;
    seek_next_ms = neg_infinity;
    seek_timer = false;
  }

let media_seek_interval_ms = 120.

(* flush: run now (unless a repeat), dropping a pending call.
   Returns the state and the time to seek to, if any; the
   caller reports the run's cost via [media_seek_ran]. *)
let media_seek_flush throttle time =
  let throttle = { throttle with seek_pending = None; seek_timer = false } in
  if throttle.seek_last = Some time then (throttle, None)
  else ({ throttle with seek_last = Some time }, Some time)

let media_seek_ran throttle ~started_ms ~finished_ms =
  {
    throttle with
    seek_next_ms =
      started_ms
      +. max media_seek_interval_ms (2. *. (finished_ms -. started_ms));
  }

(* push: seek now if the interval has passed, else schedule;
   a scheduled call runs with the latest pushed time *)
let media_seek_push throttle ~now_ms time =
  let throttle = { throttle with seek_pending = Some time } in
  if throttle.seek_timer then (throttle, None, None)
  else
    let wait = throttle.seek_next_ms -. now_ms in
    if wait <= 0. then
      let throttle, run = media_seek_flush throttle time in
      (throttle, run, None)
    else ({ throttle with seek_timer = true }, None, Some wait)

let media_seek_timer_fired throttle =
  match throttle.seek_pending with
  | Some time -> media_seek_flush throttle time
  | None -> ({ throttle with seek_timer = false }, None)

let media_seek_reset throttle = { throttle with seek_last = None }


(* context/media.tsx: the PiP draws below the viewer, both
   below dialogs (3000); thumbnail frame rates by protocol
   (block/sixel frames redraw or re-encode every cell); each
   poster player holds a decoder, so few keep one, and a tile
   that drops out keeps its player through the grace *)
let media_pip_z_index = 2000
let media_viewer_z_index = 2500
let media_poster_limit = 4
let media_poster_grace_ms = 2_000
let media_hover_rest_ms = 300

let media_thumbnail_fps = function
  | "kitty" -> 15
  | "sixel" -> 10
  | _ -> 12

(* cellAspect: how many times taller than wide a cell is, from
   the pixel resolution; twice as tall without one. cellPixels:
   terminal pixels across a cell (blocks draw two; a pixel
   protocol without a resolution guesses 10). *)
let media_cell_geometry ~protocol ~resolution ~width ~height =
  let cell_width =
    match resolution with
    | Some (pixel_w, pixel_h) when pixel_w > 0 && pixel_h > 0 && width > 0 ->
        float_of_int pixel_w /. float_of_int width
    | _ -> 0.
  in
  let cell_aspect =
    match resolution with
    | Some (_, pixel_h) when cell_width > 0. && height > 0 ->
        float_of_int pixel_h /. float_of_int height /. cell_width
    | _ -> 2.
  in
  let cell_pixels =
    if protocol = "blocks" then 2.
    else if cell_width > 0. then cell_width
    else 10.
  in
  (cell_aspect, cell_pixels)

(* ---------- DialogShellOutput ---------- *)

type shell_status =
  | Shell_running
  | Shell_timeout
  | Shell_killed
  | Shell_exited of int option

let shell_page_bytes = 64 * 1024
let shell_poll_interval_ms = 1000
let shell_title = "Shell output"
let shell_omitted = "Earlier output omitted · showing recent output"
let shell_loading = "Loading output…"
let shell_no_output =
  "No captured output. Output redirected to files is not shown here."
let shell_missing = "Shell output is no longer available."
let shell_retrying = "Unable to read shell output. Retrying…"
let shell_height ~terminal_height =
  max 3 (terminal_height * 60 / 100 - 6)

let shell_status_label = function
  | Shell_running -> (I18n.tr "Running")
  | Shell_timeout -> "Timed out"
  | Shell_killed -> "Killed"
  | Shell_exited None -> "Exited"
  | Shell_exited (Some code) -> "Exited · code " ^ string_of_int code

(* stripAnsi + CRLF normalization (text memo): the full
   strip_ansi_sequences (OSC hyperlinks, DCS/APC strings, C1
   introducers, charset escapes), not CSI alone *)
let shell_text output =
  Tui_input.normalize_newlines (Tui_input.strip_ansi output)

(* TextBoundary.tail(next, PAGE_BYTES): the budget counts UTF-16
   units and never splits a character, so a multibyte tail keeps
   more than PAGE_BYTES bytes and an astral character counts
   two. Omitted when the head was skipped. *)
let shell_tail output =
  let n = String.length output in
  (* (byte offset, UTF-16 units) per character, forward *)
  let chars = Array.make (n + 1) (0, 0) in
  let count = ref 0 in
  let i = ref 0 in
  while !i < n do
    let decode = String.get_utf_8_uchar output !i in
    let step = max 1 (Uchar.utf_decode_length decode) in
    let units =
      if
        Uchar.utf_decode_is_valid decode
        && Uchar.to_int (Uchar.utf_decode_uchar decode) >= 0x10000
      then 2
      else 1
    in
    chars.(!count) <- (!i, units);
    incr count;
    i := !i + step
  done;
  let units = ref 0 in
  let first = ref !count in
  while !first > 0 && !units + snd chars.(!first - 1) <= shell_page_bytes do
    units := !units + snd chars.(!first - 1);
    decr first
  done;
  if !first = 0 then (output, false)
  else
    let start = fst chars.(!first) in
    (String.sub output start (n - start), true)

type shell_copy = Shell_copy_command | Shell_copy_output

let shell_copy_action ~copied kind =
  let name = match kind with Shell_copy_command -> "command" | Shell_copy_output -> "output" in
  if copied = Some kind then ("✓ copied", "")
  else ("copy " ^ name, match kind with Shell_copy_command -> "c" | Shell_copy_output -> "o")

let shell_panel ?theme ?color_enabled ~command ~status ~output ~omitted ~error
    ~copied ~width ~max_height ~offset () =
  let body =
    match output with
    | None -> [ shell_loading ]
    | Some raw ->
        let text = shell_text raw in
        if text = "" then [ shell_no_output ]
        else
          text |> String.split_on_char '\n'
          |> List.concat_map (wrap_words (max 1 (width - 8)))
  in
  let _, shown = scroll_window ~max_height ~offset body in
  let lines =
    wrap_words (max 1 (width - 8)) command
    @ (if omitted then [ shell_omitted ] else [])
    @ shown
    @ (match error with Some message -> [ message ] | None -> [])
  in
  Tui_dialogs.make_panel ?theme ?color_enabled
    ~title:(shell_title ^ "  " ^ shell_status_label status)
    ~size:Tui_dialog.Xlarge
    ~footer_actions:
      [
        ("follow", "end");
        shell_copy_action ~copied Shell_copy_command;
        shell_copy_action ~copied Shell_copy_output;
      ]
    lines

(* ---------- DialogErrorDetails ---------- *)

type error_details = {
  error_title : string;
  source : string option;
  error : string;
  context : string option;
  diagnostic_ref : string option;
}

(* dialogs/error_details.rs details(): context and
   diagnostic_ref are Options, so a present-but-empty value
   still contributes its line (a blank context line, a bare
   "Reference: "), where the TS util/error-details.ts read
   them as falsy and omitted them; the pixel renderer
   already kept the empty reference/source lines *)
let error_details_text details =
  [ details.error_title ]
  @ (match details.context with Some context -> [ context ] | None -> [])
  @ [ "Error: " ^ details.error ]
  @ (match details.diagnostic_ref with
     | Some ref_ -> [ "Reference: " ^ ref_ ]
     | None -> [])
  |> String.concat "\n"

let error_details_prompt details =
  [
    "Investigate why this OpenCode component failed in the current project.";
    error_details_text details;
  ]
  @ (match details.diagnostic_ref with
     | Some ref_ ->
         [
           "Find the server log entry matching reference " ^ ref_
           ^ " and inspect its original cause. If the server logs are not accessible from this session, say so and ask for the matching log entry; do not infer the cause from the reference alone.";
         ]
     | _ -> [])
  @ [
      "Inspect the relevant project and global OpenCode configuration, startup or loading behavior, required environment variables or credentials, dependencies, and logs. Identify the root cause and recommend a fix. Do not expose credentials.";
    ]
  |> String.concat "\n\n"

let error_max_height = 20

(* DialogErrorDetails: same large dialog as the list it came
   from; source is a muted FilePath line under the header,
   error scrolls in a maxHeight-20 box, Reference muted below.
   New designs: primary investigate/copy. Legacy footer:
   secondary investigate/copy, primary scroll ↑/↓. *)
let error_panel ?theme ?color_enabled ?(new_designs = true)
    ?(size = Tui_dialog.Large) ~copied ~width ~offset details =
  let box_width = min (Tui_dialog.dialog_width size) (max 1 (width - 2)) in
  let inner = max 1 (box_width - (2 * Tui_dialog.dialog_inset)) in
  let body =
    details.error |> String.split_on_char '\n'
    |> List.concat_map (wrap_words inner)
  in
  let _, shown = scroll_window ~max_height:error_max_height ~offset body in
  let source_lines =
    match details.source with
    (* dialogs/error_details.rs view(): a present source
       draws its (possibly empty) muted line under the
       header, segment-aware truncation, as the pixel
       renderer already does *)
    | Some source -> [ truncate_file_path inner source ]
    | None -> []
  in
  let reference_lines =
    match details.diagnostic_ref with
    | Some ref_ -> [ "Reference: " ^ ref_ ]
    | None -> []
  in
  let lines = source_lines @ shown @ reference_lines in
  let muted_lines =
    (if source_lines = [] then [] else [ 0 ])
    @ (if reference_lines = [] then []
       else [ List.length lines - 1 ])
  in
  let copy_action =
    if copied then ("✓ copied", "") else ("copy details", "c")
  in
  let footer_actions, footer_secondary =
    if new_designs then ([ ("investigate", "i"); copy_action ], 0)
    else ([ ("investigate", "i"); copy_action; ("scroll", "↑/↓") ], 2)
  in
  Tui_dialogs.make_panel ?theme ?color_enabled ~title:details.error_title
    ~size ~new_designs ~muted_lines ~footer_actions
    ~footer_secondary lines

(* ---------- DialogGoUpsell (component/dialog-go-upsell.tsx) ---------- *)

(* Lite: Go upsell and Console usage-limit notices are not
   included. Free-limit errors still surface as the provider
   error itself; no upsell dialog is offered. *)
let go_url = "https://opencode.ai/go"
let go_upsell_title = "Free limit reached"
let go_upsell_body = [ Lite_stub.unavailable "the Go upsell" ]
let format_reset_time _ms = ""
let go_upsell_body_with_reset _reset = go_upsell_body
let go_upsell_actions = [ "dismiss" ]
type go_upsell_store = { last_seen_at : float option; dont_show : bool }
let go_upsell_should_show ~now_ms:_ _store = false
let go_upsell_store_of_json _json = { last_seen_at = None; dont_show = true }
let go_upsell_store_to_json _store = Json.Object []
let go_upsell_claim_json ~now_ms:_ json = json
let go_upsell_dont_show_json json = json

type limit_restore = Skip | Restore_only | Restore_and_offer
let limit_restore_decision ~error_type ~input_empty ~mode_normal
    ~dialog_open:_ ~now_ms:_ _store =
  if
    (error_type = "provider.free-limit"
     || error_type = "provider.go-limit"
     || error_type = "provider.go-access")
    && input_empty && mode_normal
  then Restore_only
  else Skip

type go_upsell_attempt = { go_url : string; go_instructions : string option }
let go_upsell_code _instructions = None
let go_upsell_has_code _instructions = false

type limit_notice = {
  notice_title : string;
  notice_body : string;
  notice_key : string option;
  notice_links : (string * string) list;
}
type limited_model = {
  limited_id : string;
  limited_provider_id : string;
  limited_cost_input : float list;
  limited_context : int;
}
type model_limit = {
  limit_budget : Lite_stub.Usage_limits.budget;
  limit_spent : float;
  limit_left : float;
}
type model_usage = {
  usage_left : float;
  usage_reached : bool;
  usage_resets_at : int;
  usage_limits : model_limit list;
}
type usage_level = Usage_plenty | Usage_low | Usage_out | Usage_reached
let served_by_console _provider = false
let model_usage_of (_info : Lite_stub.Usage_limits.info) _model _provider : model_usage option = None
let usage_level_of _usage _model = Usage_plenty
let limit_label _usage _model = None
let limit_scope (_budget : Lite_stub.Usage_limits.budget) _workspace = ""
let format_reset ?now_ms:_ _ms = ""
let limit_notice ?now_ms:_ ?workspace_name:_ ?from_console:_ ?served:_ ?key:_ ~model_name:_ ~base_ms:_ _error : limit_notice option = None

type workspace_file_change = {
  change_file : string;
  change_status : string; (* added / deleted / modified *)
  change_additions : int;
  change_deletions : int;
}

let workspace_file_changes_title = "File Changes Found"
let workspace_file_changes_message =
  "Do you want to move these changes with the session?"

let workspace_change_status_label = function
  | "added" -> "A"
  | "deleted" -> "D"
  | _ -> "M"

(* ---------- /btw Answer (feature-plugins/prompt/btw.tsx) ---------- *)

let btw_title = "/btw"
let btw_max_height ~terminal_height =
  max 8 (terminal_height * 60 / 100)

(* ---------- GoalDialog (feature-plugins/prompt/goal.tsx) ---------- *)

type goal_status = Goal_active | Goal_paused | Goal_complete

type goal_view = {
  goal_objective : string;
  goal_status : goal_status;
  goal_reason : string option;
}

let goal_title = "Goal"

(* footer.tsx GoalStatus label *)
let goal_footer_label = function
  | Goal_active -> "◎ goal"
  | Goal_paused -> "◎ goal paused"
  | Goal_complete -> "◎ goal met"

let goal_status_label = function
  | Goal_active -> "Active"
  | Goal_paused -> "Paused"
  | Goal_complete -> "Met"

(* actions(): pause/resume by status, clear always *)
let goal_actions = function
  | Goal_active -> [ ("pause", "p"); ("clear", "x") ]
  | Goal_paused -> [ ("resume", "r"); ("clear", "x") ]
  | Goal_complete -> [ ("clear", "x") ]

let goal_max_height ~terminal_height =
  max 3
    (min (terminal_height * 60 / 100)
       (terminal_height
        - int_of_float (Float.ceil (float_of_int terminal_height /. 4.0))
        - 8))

(* ---------- DialogExecute (routes/session/dialog-execute.tsx) ---------- *)

type execute_copy = Execute_copy_code | Execute_copy_output

type execute_view = {
  execute_code : string option;
  execute_output : string option;
  execute_status : string;
  execute_failed : bool;
  execute_completed : bool;
}

let execute_title = "execute"

(* dialog-execute.tsx: Math.max(3, Math.floor(height * 0.7) - 6).
   The 0.7 double sits just below 7/10, so at heights 90, 170 and
   180 the product lands just under the integer (62.999...) and
   floors one below height * 70 / 100; integer arithmetic gave
   the execute dialog one row too many there. *)
let execute_max_height ~terminal_height =
  max 3
    (int_of_float (Float.floor (float_of_int terminal_height *. 0.7))
    - 6)

(* util/execute-output.ts formatExecuteOutput: a JSON result
   (compact, first line) comes back indented as [json], the
   optional Warnings:/Logs: sections after a blank line as
   [rest]; anything else has no json.  DialogExecute gutters
   the json, indents the rest under it, and shows a non-JSON
   output as plain wrapped text with no gutter. *)
let format_execute_output output = (None, Some output)
let execute_wrapped_rows text width =
  match text with
  | None | Some "" -> 0
  | Some text ->
      String.split_on_char '\n' text
      |> List.fold_left
           (fun acc line -> acc + max 1 ((String.length line + width - 1) / width))
           0
let execute_dialog_height ~terminal_width ~terminal_height ~digits:_ ~code ~output =
  let width = max 20 (terminal_width - 4) in
  min (execute_max_height ~terminal_height)
    (max 1 (execute_wrapped_rows code width)
     + max 1 (execute_wrapped_rows output width) + 5)

let execute_copy_action ?(label = "Code") ~copied kind =
  let name =
    match kind with
    | Execute_copy_code -> String.lowercase_ascii label
    | Execute_copy_output -> "output"
  in
  if copied = Some kind then ("✓ copied", "")
  else
    ( "copy " ^ name,
      match kind with Execute_copy_code -> "c" | Execute_copy_output -> "o" )

(* ---------- DialogAlert / export (ui/dialog-alert.tsx,
   ui/dialog-export-options.tsx, ui/dialog-export-result.tsx) ---------- *)

type export_format = Export_markdown | Export_json
type export_location = Export_project | Export_temp

type export_options = {
  export_format : export_format;
  export_location : export_location;
  export_thinking : bool;
  export_tools : bool;
  export_sanitize : bool;
  (* legacy focus: markdown/json/thinking/tools/sanitize/copy/export *)
  export_active : string;
}

let export_title = "Export session"
let export_result_title = "Session exported"

(* ui/dialog-export-options.tsx DialogExportOptionsList: a
   DialogSelect (renderFilter off) whose rows are Format /
   Location, then Thinking+Tools (markdown) or Sanitize (json)
   under Options; the selected row's DialogSelectChoice reads
   [‹ value ›], the rest pad the value to the same width.
   Enter saves to file and c copies (footer primary), so the
   generic select navigation (prev/next/page/home/end, mouse
   move/down/up) applies to the rows. *)
let export_rows options =
  [ "format"; "location" ]
  @
  match options.export_format with
  | Export_markdown -> [ "thinking"; "tools" ]
  | Export_json -> [ "sanitize" ]

let export_change options row =
  match row with
  | "format" ->
      {
        options with
        export_format =
          (match options.export_format with
           | Export_markdown -> Export_json
           | Export_json -> Export_markdown);
      }
  | "location" ->
      {
        options with
        export_location =
          (match options.export_location with
           | Export_project -> Export_temp
           | Export_temp -> Export_project);
      }
  | "thinking" ->
      { options with export_thinking = not options.export_thinking }
  | "tools" -> { options with export_tools = not options.export_tools }
  | "sanitize" ->
      { options with export_sanitize = not options.export_sanitize }
  | _ -> options

let export_dialog ?theme ?color_enabled ~selected_row options =
  let include_label value = if value then "include" else "exclude" in
  let rows =
    [
      ( "format",
        "Format",
        None,
        match options.export_format with
        | Export_markdown -> "markdown"
        | Export_json -> "json" );
      ( "location",
        "Location",
        None,
        match options.export_location with
        | Export_project -> "project"
        | Export_temp -> "temp" );
    ]
    @ (match options.export_format with
       | Export_markdown ->
           [
             ( "thinking",
               I18n.tr "Thinking",
               Some "Options",
               include_label options.export_thinking );
             ( "tools",
               I18n.tr "Tools",
               Some "Options",
               include_label options.export_tools );
           ]
       | Export_json ->
           [
             ( "sanitize",
               "Sanitize",
               Some "Options",
               if options.export_sanitize then "on" else "off" );
           ])
  in
  let items =
    List.map
      (fun (value, title, category, choice) ->
        Tui_dialog.make_item ~value ~title ?category
          ~footer:
            (if value = selected_row then "‹ " ^ choice ^ " ›"
             else "  " ^ choice ^ "  ")
          ~choice_footer:true ~footer_overhang:2 ())
      rows
  in
  let selected =
    let rec find index = function
      | [] -> 0
      | (value, _, _, _) :: _ when value = selected_row -> index
      | _ :: rest -> find (index + 1) rest
    in
    find 0 rows
  in
  let dialog =
    Tui_dialog.create ?theme ?color_enabled ~kind:Tui_dialog.Commands
      ~title:export_title ~title_placeholder:"Search"
      ~render_filter:false
      ~footer_actions:[ ("copy", "c"); ("save to file", "enter") ]
      items
  in
  { dialog with Tui_dialog.selected; navigated = true }

(* ---------- Toast (ui/toast.tsx) ---------- *)

type toast_variant = Toast_info | Toast_success | Toast_warning | Toast_error

type toast = {
  toast_title : string option;
  message : string;
  variant : toast_variant;
  duration_ms : int;
  action_label : string option;
  (* ui/toast.tsx action.run for a host toast: the keymap command
     the action dispatches (usage alerts: model.list / usage.show).
     Plugin toasts carry no command; their callback is not
     representable here. *)
  action_command : string option;
  (* plugin/api.tsx toast sessionID adaptation: the Open
     action navigates to this session *)
  action_session : string option;
  (* ui/toast.rs keep: a host notice stays for its full
     duration; a plugin toast waits behind it *)
  keep : bool;
}

let toast_make ?title ?(duration_ms = 5000) ?action_label ?action_command
    ?action_session ?(keep = false) ~variant message =
  {
    toast_title = title;
    message;
    variant;
    duration_ms;
    action_label;
    action_command;
    action_session;
    keep;
  }

(* component/usage.tsx useUsageAlerts: each warning shows once per
   model while OpenCode runs, however many sessions use the model.
   [warned] is that process-lifetime set (keys
   "provider/model:low" and "provider/model:reached"); the caller
   threads the returned set back in. Plenty never warns and never
   marks; low and out share the one "low" warning, reached is its
   own. [left] and [resets] arrive formatted the way the usage
   rows format them (formatDollars / formatReset). *)
let usage_alert ~warned ~provider_id ~model_id ~model_name ~level ~left
    ~resets =
  match level with
  | Usage_plenty -> (warned, None)
  | Usage_reached ->
      let key = provider_id ^ "/" ^ model_id ^ ":reached" in
      if List.mem key warned then (warned, None)
      else
        ( key :: warned,
          Some
            (toast_make ~variant:Toast_error
               ~title:(model_name ^ " limit reached")
               ~action_label:"Switch model" ~action_command:"model.list"
               ("Resets " ^ resets)) )
  | Usage_low | Usage_out ->
      let key = provider_id ^ "/" ^ model_id ^ ":low" in
      if List.mem key warned then (warned, None)
      else
        ( key :: warned,
          Some
            (toast_make ~variant:Toast_warning
               ~title:("Running low on " ^ model_name)
               ~action_label:"View usage" ~action_command:"usage.show"
               (left ^ " left \u{00b7} resets " ^ resets)) )

(* ---------- component/theme-error-toast.tsx ---------- *)

let theme_error_toast ~name ~message =
  toast_make ~variant:Toast_error ~title:("Failed to load theme: " ^ name)
    message


let toast_error message = toast_make ~variant:Toast_error message

type toast_queue = {
  current : toast option;
  (* the host's queue: shown while one is paused *)
  queue : toast list;
  (* plugin toasts waiting behind a kept host notice, behind
     every host toast; at most plugin_waiting, oldest dropped *)
  waiting : toast list;
  paused : bool;
  remaining_ms : int;
  started_at_ms : float;
}

let plugin_waiting = 4

let toast_empty =
  {
    current = None;
    queue = [];
    waiting = [];
    paused = false;
    remaining_ms = 0;
    started_at_ms = 0.0;
  }

let toast_present ~now_ms state toast =
  {
    state with
    current = Some toast;
    remaining_ms = toast.duration_ms;
    started_at_ms = now_ms;
  }

(* ui/toast.rs show(): replace current unless paused or a queue
   already formed; identical toasts are not coalesced *)
let toast_show ~now_ms state toast =
  match state.current with
  | Some _ when state.paused || state.queue <> [] ->
      { state with queue = state.queue @ [ toast ] }
  | _ -> toast_present ~now_ms state toast

(* ui/toast.rs show_behind_kept(): a plugin toast waits while
   the toast on screen is kept, or while others wait (paused,
   host queue, or plugin waiting), behind every host toast *)
let toast_show_plugin ~now_ms state toast =
  let held =
    state.paused || state.queue <> [] || state.waiting <> []
  in
  match state.current with
  | Some current when current.keep || held ->
      let waiting =
        if List.length state.waiting = plugin_waiting then
          match state.waiting with _ :: rest -> rest | [] -> []
        else state.waiting
      in
      { state with waiting = waiting @ [ toast ] }
  | _ -> toast_present ~now_ms state toast

(* dismiss(): the host's next first, then the plugins' *)
let toast_dismiss ~now_ms state =
  let next, queue, waiting =
    match state.queue with
    | next :: rest -> (Some next, rest, state.waiting)
    | [] -> (
        match state.waiting with
        | next :: rest -> (Some next, [], rest)
        | [] -> (None, [], []))
  in
  match next with
  | None -> { toast_empty with paused = false }
  | Some next ->
      {
        current = Some next;
        queue;
        waiting;
        paused = state.paused;
        remaining_ms = next.duration_ms;
        started_at_ms = now_ms;
      }

(* activate(): dismiss first, then run the action *)
let toast_activate ~now_ms state =
  let action =
    Option.bind state.current (fun toast -> toast.action_label)
  in
  let session =
    Option.bind state.current (fun toast -> toast.action_session)
  in
  (toast_dismiss ~now_ms state, action, session)

let toast_pause ~now_ms state =
  match state.current with
  | None -> state
  | Some _ when state.paused -> state
  | Some _ ->
      {
        state with
        paused = true;
        remaining_ms =
          max 0 (state.remaining_ms - int_of_float (now_ms -. state.started_at_ms));
      }

let toast_resume ~now_ms state =
  match state.current with
  | None -> state
  | Some _ when not state.paused -> state
  | Some _ -> { state with paused = false; started_at_ms = now_ms }

(* timer expiry check for the caller's loop *)
let toast_expired ~now_ms state =
  match state.current with
  | None -> false
  | Some _ ->
      (not state.paused)
      && now_ms -. state.started_at_ms >= float_of_int state.remaining_ms

let toast_pending state =
  List.length state.queue + List.length state.waiting

let toast_variant_color theme = function
  | Toast_info -> theme.Tui_theme.text_feedback_info.base
  | Toast_success -> theme.Tui_theme.text_feedback_success.base
  | Toast_warning -> theme.Tui_theme.text_feedback_warning.base
  | Toast_error -> theme.Tui_theme.text_feedback_error.base

(* ToastSurface: absolute top=1 right=2, maxWidth min(60, width-6)
   but shrink-to-content, SplitBorder ┃ both sides in the variant
   color, padding 2/1 on background.raised.high, title row with
   marginBottom 1, pending with marginTop 1, affordance › label or
   x at marginLeft 2 (muted; hovered action.primary, bold only with
   an action). An empty title is falsy in the original <Show>, so
   it renders the no-title form. Same geometry as
   Tui_pixel.toast_image. Returns (row, col, lines), or None. *)
let toast_overlay ?(theme = Tui_theme.default) ?(color_enabled = true)
    ?(hovered = false) ~width state =
  match state.current with
  | None -> None
  | Some toast ->
      let max_width = min 60 (width - 6) in
      if max_width < 8 then None
      else
        let title =
          match toast.toast_title with Some "" -> None | title -> title
        in
        let affordance =
          match toast.action_label with
          | Some label -> "› " ^ label
          | None -> "x"
        in
        let affordance_w = Tui.text_width affordance in
        let max_inner = max_width - 6 (* borders + padding *) in
        let message_lines =
          wrap_words
            (match title with
             | Some _ -> max_inner
             | None -> max 1 (max_inner - affordance_w - 2))
            toast.message
        in
        let title_w =
          match title with
          | Some title -> Tui.text_width title + 2 + affordance_w
          | None -> 0
        in
        let message_w =
          message_lines |> List.map Tui.text_width |> List.fold_left max 0
        in
        let inner =
          min max_inner
            (max title_w
               (match title with
                | Some _ -> message_w
                | None -> message_w + 2 + affordance_w))
        in
        let inner = max inner (min max_inner (affordance_w + 2)) in
        let styled = Tui_theme.style ~enabled:color_enabled in
        let bg = theme.background_raised_high in
        let border =
          styled ~fg:(toast_variant_color theme toast.variant) ~bg "┃"
        in
        let affordance_styled =
          styled
            ~fg:
              (if hovered then theme.text_action_primary.base
               else theme.text_muted)
            ~bg ~bold:(hovered && toast.action_label <> None) affordance
        in
        let row segments =
          let visible =
            List.fold_left (fun acc (w, _) -> acc + w) 0 segments
          in
          border ^ styled ~bg "  "
          ^ String.concat "" (List.map snd segments)
          ^ styled ~bg (String.make (max 0 (inner - visible)) ' ')
          ^ styled ~bg "  " ^ border
        in
        let text_row text fg bold =
          let visible = Tui.truncate inner text in
          row [ (Tui.text_width visible, styled ~fg ~bg ~bold visible) ]
        in
        let blank = row [] in
        let content_row left left_w fg bold =
          let gap = max 2 (inner - left_w - affordance_w) in
          row
            [
              (left_w, styled ~fg ~bg ~bold left);
              (gap, styled ~bg (String.make gap ' '));
              (affordance_w, affordance_styled);
            ]
        in
        let body =
          match title with
          | Some title ->
              let shown =
                Tui.truncate (max 0 (inner - affordance_w - 2)) title
              in
              content_row shown (Tui.text_width shown) theme.text_base true
              :: blank
              :: List.map
                   (fun line -> text_row line theme.text_base false)
                   message_lines
          | None -> (
              match message_lines with
              | [] -> [ content_row "" 0 theme.text_base false ]
              | first :: rest ->
                  content_row first (Tui.text_width first) theme.text_base
                    false
                  :: List.map
                       (fun line -> text_row line theme.text_base false)
                       rest)
        in
        let pending =
          let count = toast_pending state in
          if count > 0 then
            [
              blank;
              text_row
                ("+" ^ string_of_int count ^ " more")
                theme.text_muted false;
            ]
          else []
        in
        let lines = blank :: body @ pending @ [ blank ] in
        let box_width = inner + 6 in
        Some (1, max 0 (width - 2 - box_width), lines)

(* overlay toast lines onto rendered screen lines (z 2600: above
   content, below dialogs — caller skips it while a dialog is open) *)
let overlay_toast ?theme ?color_enabled ?hovered ~width state lines =
  match toast_overlay ?theme ?color_enabled ?hovered ~width state with
  | None -> lines
  | Some (row, col, toast_lines) ->
      lines
      |> List.mapi (fun i line ->
             let index = i - row in
             if index < 0 || index >= List.length toast_lines then line
             else
               let toast_line = List.nth toast_lines index in
               (* plain-text splice; ANSI in the base line is dropped
                  only inside the toast box span *)
               let plain = Tui.truncate col line in
               let plain =
                 plain ^ String.make (max 0 (col - Tui.text_width plain)) ' '
               in
               plain ^ toast_line)

(* ---------- caller-fed screen data (one snapshot record) ---------- *)

type shell_view = {
  shell_command : string;
  shell_status : shell_status;
  shell_output : string option;
  shell_omitted : bool;
  shell_error : string option;
}

type data = {
  home : string;
  open_sessions : open_session list;
  open_projects : open_project list;
  (* dialog-open worktrees subview: project id -> directories *)
  open_worktrees : (string * string list) list;
  open_matched_id : string option;
  workspace_roots : Lite_stub.Worktree.directory_entry list;
  workspace_sessions : Lite_stub.Worktree.session_binding list;
  workspace_project_id : string;
  workspace_current_directory : string option;
  workspace_load : workspace_load;
  highlights_version : string;
  highlights_items : highlight list;
  pair_load : pair_load;
  update_state : update_state;
  experiments_config : (string * bool) list;
  session_scrollbar : bool; (* config session.scrollbar, default false *)
  mouse_enabled : bool; (* config mouse, default true *)
  session_thinking_show : bool; (* config session.thinking, default hide *)
  session_grouping_auto : bool; (* config session.grouping, default auto *)
  session_verbosity : string; (* config session.verbosity, default low *)
  session_markdown_source : bool; (* config session.markdown, default rendered *)
  session_tps : bool; (* config session.tps, default true *)
  debug_turn_tokens : string; (* config debug.turn_tokens: off|on|verbose *)
  (* config session.new_location: "launch" (default) | "inherit"
     (config/new-session-location.ts) + the launch directory *)
  session_new_location : string;
  launch_directory : string;
  experiments_flag_enabled : string -> bool;
  experiments_flag_source_env : string -> bool;
  stash_entries : stash_entry list;
  images : image_item list;
  shell_view : shell_view option;
  error_details : error_details option;
  (* feature-plugin panels (diff-viewer/plugins/stats) and the
     terminal pane: caller-fed rendered lines, empty = empty state *)
  diff_lines : string list;
  plugin_lines : string list;
  stats_lines : string list;
  terminal_lines : string list;
  (* structured feature-plugin data (diff-viewer/plugins/stats):
     caller-fed, empty = empty state / lines fallback *)
  diff_files : Tui_feature.diff_file list;
  diff_source : string;
  diff_source_detail : string option;
  (* diff resource still resolving (light first frame) *)
  diff_loading : bool;
  plugin_entries : Tui_feature.plugin_entry list;
  stats_input : Tui_feature.stats_input option;
  update_remote : bool;
  (* config attention resolved (config/index.tsx resolve) *)
  attention : Tui_attention.config;
  (* config keybinds resolved (config/keybind.ts): name -> keys *)
  keybinds : (string * string list) list;
  leader_timeout_ms : int; (* config leader.timeout, default 2000 *)
  (* config cursor.style/blinking (config/index.tsx resolve):
     default block + blinking *)
  cursor_style : string;
  cursor_blinking : bool;
  (* diff-viewer base picker (DiffBaseDialog): branch names,
     selected base ref remembered until the TUI exits *)
  diff_branches : string list;
  (* DiffBaseDialog onFilter: debounced (150ms) vcs.branch.list
     search (substring, limit 100); Error drives the picker's
     "Could not load branches" empty view *)
  diff_branch_search : string -> (string list, string) result;
  (* external JS TUI plugin slot claims with extracted text
     (placement, path, text); JSX render approximated as text *)
  plugin_slot_texts : (string * string * string) list;
  (* ui.panel.open target (plugin, name, presentation);
     context/panel.tsx PanelTarget + presentation *)
  plugin_panel : (string * string * string) option;
  diff_base : string option;
}

let default_data =
  {
    home = "";
    open_sessions = [];
    open_projects = [];
    open_worktrees = [];
    open_matched_id = None;
    workspace_roots = [];
    workspace_sessions = [];
    workspace_project_id = "";
    workspace_current_directory = None;
    workspace_load = Workspaces_loaded;
    highlights_version = "";
    highlights_items = [];
    pair_load = Pair_loading;
    update_state = Update_checking;
    experiments_config = [];
    session_scrollbar = false;
    mouse_enabled = true;
    session_thinking_show = false;
    session_grouping_auto = true;
    session_verbosity = "low";
    session_markdown_source = false;
    session_tps = true;
    debug_turn_tokens = "off";
    session_new_location = "launch";
    launch_directory = "";
    experiments_flag_enabled = (fun _ -> false);
    experiments_flag_source_env = (fun _ -> false);
    stash_entries = [];
    images = [];
    shell_view = None;
    error_details = None;
    diff_lines = [];
    plugin_lines = [];
    stats_lines = [];
    terminal_lines = [];
    diff_files = [];
    diff_source = "branch";
    diff_source_detail = None;
    diff_loading = false;
    plugin_entries = [];
    stats_input = None;
    update_remote = false;
    attention = Tui_attention.default_config;
    keybinds = Tui_keybind.resolve (Json.Object []);
    leader_timeout_ms = 2000;
    cursor_style = "block";
    cursor_blinking = true;
    diff_branches = [];
    diff_branch_search = (fun _ -> Ok []);
    plugin_slot_texts = [];
    plugin_panel = None;
    diff_base = None;
  }
