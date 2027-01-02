(* Root TUI wiring: the terminal loop and real-data feeding that
   switch the root command from the Tui_live shell to the Tui_app
   integrated state machine (sidebar/input/dialog/themes/live),
   interface 1:1 opencode. Tui_app stays pure; this module owns
   the notty terminal, snapshot builders from the real catalog /
   agent registry / session store / filesystem, and the effects
   Tui_app returns as actions (submit drive, shell command,
   session activation, model/agent/theme selection, editor).

   The cli root command keeps its context loading (config, store,
   catalog, credentials, runner transport) and hands the pieces
   here: [data_of] builds the snapshots, [run] is a drop-in for
   Tui_live.run with the same transport shape. *)

let timing_log = Tui_util.timing_log

(* app.exit requested mid-turn: deferred until the turn settles,
   then unwinds the loop *)
exception Exit_loop

(* Generic plugin frontend-mode request (dispatch_result mode):
   "mini" | "muse" | "opencode" | a plugin layout mode. Set when
   a plugin command asks to switch frontend; the run loop exits
   and the host re-enters the requested frontend on the same
   session. The optional descriptor is the layout.frontend
   object the plugin supplied with the mode request. *)
let pending_mode : (string * Json.t option) option ref = ref None

let take_pending_mode () =
  let mode = !pending_mode in
  pending_mode := None;
  mode

(* context/epilogue.tsx + app.tsx: what the banner printed after
   the TUI closes mentions. Set by [run] on exit (session route
   active and/or a local update installed); the host prints
   Tui.epilogue_text after [run] returns. *)
let epilogue_result :
    ((string * string) option * string option) option ref =
  ref None

let take_epilogue () =
  let result = !epilogue_result in
  epilogue_result := None;
  result

(* update-notification.tsx updater.apply: the cli upgrade section
   installs the real installer (method detection + upgrade
   commands) at module load; [Error message] is the dialog's
   failed state wording. *)
let update_apply_hook :
    (string -> (unit, string) result) option ref =
  ref None

(* --- snapshot data fed to Tui_app --- *)

type data = {
  models : Tui_dialog.model_entry list;
  models_loading : bool;
      (* catalog/plugin models still landing in the background;
         the picker shows cached/free rows now and updates in
         place, an empty list reads Loading models… *)
  model_pref_lists : (string * string) list * (string * string) list;
  provider_integrations : (string * string) list;
  agents : (string * string option) list;
  primary_agents : string list;
  agent_colors : (string * string option) list;
  agent_models : (string * Model_ref.t option) list;
  config_model : Model_ref.t option;
  sessions : Tui_dialog.session_entry list;
  (* persisted history by session id, for the Token usage
     Subagents detail (user 2027-01-01); None when unknown.
     Callers cache per child, this loader itself is a store
     cache hit or one session load. *)
  session_history : string -> Message.t list option;
  session_all_projects : bool;
  session_pinned : string list;
  session_tabs_enabled : bool;
  candidates : Tui_input.candidates;
  commands : Tui_dialog.command list;
  themes : Tui_themes.registry;
  theme_name : string;
  theme_mode : Tui_theme.mode;
  screens : Tui_screens.data;
  usage_lines : string list;
  usage_view : Tui_dialogs.usage_view;
  settings_stored : Tui_dialogs.setting -> Tui_dialogs.setting_value option;
  integrations : Connect.integration list;
  mcp_servers : Tui_dialogs.mcp_server list;
  plugin_failed : int;
  skills : Tui_dialogs.skill_load;
  debug_entries : Tui_dialogs.debug_entry list;
  model_variants : (string * string list) list;
  context_limits : (string * int) list;
  cache_support : (string * bool) list;
  plugin_commands : Tui_plugin_js.command list;
  workspace_name : string option;
  (* default model (provider, id) once the catalog has landed;
     fills an empty first-frame selection on refresh *)
  default_model : (string * string) option;
  goal : Tui_screens.goal_view option;
  (* snapshot build start (models overlay: catalog read time);
     a slow full build landing after a fresher models refresh
     must not clobber the model list with its stale catalog *)
  built_at : float;
}

let empty_data =
  {
    models = [];
    models_loading = false;
    model_pref_lists = ([], []);
    provider_integrations = [];
    agents = [];
    primary_agents = [];
    agent_colors = [];
    agent_models = [];
    config_model = None;
    sessions = [];
    session_history = (fun _ -> None);
    session_all_projects = false;
    session_pinned = [];
    session_tabs_enabled = true;
    candidates = Tui_input.no_candidates;
    commands = Tui_dialog.default_commands;
    themes = Tui_themes.empty_registry;
    theme_name = "opencode";
    theme_mode = Tui_theme.Dark;
    screens = Tui_screens.default_data;
    usage_lines = [];
    usage_view = Tui_dialogs.Usage_lines_view [];
    settings_stored = (fun _ -> None);
    integrations = [];
    mcp_servers = [];
    plugin_failed = 0;
    skills = Tui_dialogs.Loaded [];
    debug_entries = [];
    model_variants = [];
    context_limits = [];
    cache_support = [];
    plugin_commands = [];
    workspace_name = None;
    default_model = None;
    goal = None;
    built_at = 0.;
  }

(* dialog-model.tsx entries from the usable catalog: enabled chat
   models, free = every cost tier input 0 (the opencode free
   models when signed out). Provider name is the category. *)
(* model-options.tsx ModelDetail: input modalities, context
   window, Reasoning when variants exist (price omitted in the
   free dialog, shown as Free/price in the connected one) *)
(* dialogs/model.rs tokens: (value / 100k).round() / 10, so a
   whole million reads "1M", not "1.0M"; the scaled value prints
   with Rust f64 Display, keeping every digit of a huge context
   instead of wrapping through int *)
let model_tokens value =
  if value >= 1_000_000 then
    Connect.form_number_text
      (Float.round (float_of_int value /. 100_000.) /. 10.)
    ^ "M"
  else if value >= 1_000 then
    Connect.form_number_text
      (Float.round (float_of_int value /. 1000.))
    ^ "K"
  else string_of_int value

let model_detail (model : Models_catalog.model_info) =
  let tokens = model_tokens in
  (* dialogs/model.rs modality: "pdf" reads PDF, else the first
     character uppercases with Rust char::to_uppercase (Unicode,
     expanding: sharp s reads SS), the rest untouched *)
  let modality value =
    if value = "pdf" then "PDF"
    else
      match Fuzzy.codepoints value with
      | [] -> ""
      | first :: rest ->
          let buf = Buffer.create (String.length value) in
          List.iter (Fuzzy.encode_cp buf)
            (Fuzzy.uppercase_cp first @ rest);
          Buffer.contents buf
  in
  let facts =
    List.filter
      (fun fact -> fact <> "")
      [
        String.concat ", " (List.map modality model.capabilities.input);
        tokens model.limit_context;
        (if model.variants <> [] then "Reasoning" else "");
      ]
  in
  match facts with [] -> None | _ -> Some (String.concat " · " facts)

(* dialogs/model.rs facts: the line under the connected model
   list for the highlighted model, each part only when the model
   has it: context window, price per 1M tokens or Free, release
   month (UTC), beta/alpha status. *)
let model_facts (model : Models_catalog.model_info) =
  let tokens = model_tokens in
  let free =
    model.cost <> []
    && List.for_all
         (fun (cost : Models_catalog.cost) -> cost.input = 0.)
         model.cost
  in
  (* dialogs/model.rs dollars: format!("{}", (value * 100.0)
     .round() / 100.0) -- Rust f64 Display, so inf reads "inf"
     and a huge price keeps every digit, never an exponent *)
  let dollars value =
    Connect.form_number_text (Float.round (value *. 100.) /. 100.)
  in
  let context =
    if model.limit_context > 0 then
      Some (tokens model.limit_context ^ " context")
    else None
  in
  let price =
    if free then Some "Free"
    else
      match model.cost with
      | cost :: _ ->
          Some
            (Printf.sprintf "$%s/$%s per 1M tokens" (dollars cost.input)
               (dollars cost.output))
      | [] -> None
  in
  let released =
    (* dialogs/model.rs facts: released as i64 (truncating, and
       saturating past the i64 range, NaN reading 0), shown only
       when that is positive -- a sub-millisecond release shows
       nothing -- and the month from Date::from_days(released
       div_euclid 86_400_000), arithmetic in UTC however far
       out the date sits *)
    let released_ms =
      if Float.is_nan model.released then 0L
      else if model.released >= 9223372036854775808. then Int64.max_int
      else if model.released <= -9223372036854775809. then Int64.min_int
      else Int64.of_float model.released
    in
    if released_ms > 0L then
      let days =
        Int64.to_int (Int64.div released_ms 86_400_000L)
      in
      (* util/time.rs Date::from_days (Hinnant civil-from-days) *)
      let shifted = days + 719_468 in
      let era =
        if shifted >= 0 then shifted / 146_097
        else (shifted - 146_096) / 146_097
      in
      let day_of_era = shifted - (era * 146_097) in
      let year_of_era =
        (day_of_era - (day_of_era / 1460) + (day_of_era / 36_524)
       - (day_of_era / 146_096))
        / 365
      in
      let day_of_year =
        day_of_era
        - ((365 * year_of_era) + (year_of_era / 4)
          - (year_of_era / 100))
      in
      let month_shifted = ((5 * day_of_year) + 2) / 153 in
      let month =
        if month_shifted < 10 then month_shifted + 3
        else month_shifted - 9
      in
      let year =
        year_of_era + (era * 400) + if month <= 2 then 1 else 0
      in
      let month_name =
        [|
          "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep";
          "Oct"; "Nov"; "Dec";
        |].(month - 1)
      in
      Some (Printf.sprintf "%s %d" month_name year)
    else None
  in
  let tag =
    match model.status with
    | "beta" -> Some "beta"
    | "alpha" -> Some "alpha"
    | _ -> None
  in
  [ context; price; released; tag ]
  |> List.filter_map (fun part -> part)
  |> String.concat " · "

(* dialogs/model.rs serves(): every available provider stands
   in the list, zero-model ones included -- a provider without
   an integration_id maps to itself, so existence alone answers
   whether some provider serves an integration *)
let provider_integrations_of (catalog : Models_catalog.catalog) =
  List.map
    (fun (snapshot : Models_catalog.snapshot) ->
      ( snapshot.provider.id,
        Option.value snapshot.provider.integration_id
          ~default:snapshot.provider.id ))
    catalog

(* The decoded model.json lists themselves, duplicates included:
   dialogs/model.rs Favorites/Recent sections map them directly *)
let model_pref_lists () =
  let preference = Model_preference.load () in
  let identities models =
    List.map
      (fun (model : Model_preference.model) ->
        (model.provider_id, model.model_id))
      models
  in
  (identities preference.favorite, identities preference.recent)

let models_of_catalog ?workspace_name (catalog : Models_catalog.catalog) =
  let preference = Model_preference.load () in
  let favorite_rank provider_id model_id =
    let rec go index = function
      | [] -> None
      | (item : Model_preference.model) :: rest ->
          if item.provider_id = provider_id && item.model_id = model_id
          then Some index
          else go (index + 1) rest
    in
    go 0 preference.favorite
  in
  let recent_rank provider_id model_id =
    let rec go index = function
      | [] -> None
      | (item : Model_preference.model) :: rest ->
          if item.provider_id = provider_id && item.model_id = model_id
          then Some index
          else go (index + 1) rest
    in
    go 0 preference.recent
  in
  (* Model.available order: enabled chat models, newest release
     first (preferred free first when only free models are
     available); dialog-model drops deprecated models. The catalog
     here is already restricted to available providers by the
     caller (build_data), like the server's model.list. *)
  let provider_name_of provider_id =
    match
      List.find_opt
        (fun (snapshot : Models_catalog.snapshot) ->
          snapshot.provider.id = provider_id)
        catalog
    with
    | Some snapshot -> (
        match workspace_name with
        | Some workspace
          when snapshot.provider.id = "opencode"
               && snapshot.provider.name = "OpenCode" && workspace <> "" ->
            workspace ^ " / OpenCode"
        | _ -> snapshot.provider.name)
    | None -> provider_id
  in
  (* model.list is Model.available: deprecated models stay in
     the list -- only the picker rows drop them (dialogs/model.rs
     Catalog, dialog-model.tsx). isModelValid, the sign-in
     preset, and the current model's label/variants read the
     full list, so a deprecated model keeps its entry here
     whether or not it is favorited or recent. *)
  Models_catalog.available_models catalog
  |> List.map (fun (model : Models_catalog.model_info) ->
             {
               Tui_dialog.provider_id = model.provider_id;
               provider_name = provider_name_of model.provider_id;
               model_id = model.model_id;
               name = model.name;
               favorite =
                 favorite_rank model.provider_id model.model_id <> None;
               favorite_rank =
                 favorite_rank model.provider_id model.model_id;
               detail_text = model_detail model;
               recent_rank = recent_rank model.provider_id model.model_id;
               free =
                 model.cost <> []
                 && List.for_all
                      (fun (cost : Models_catalog.cost) -> cost.input = 0.)
                      model.cost;
               family = model.family;
               variants =
                 List.map
                   (fun (variant : Models_catalog.variant) -> variant.id)
                   model.variants;
               facts_text = model_facts model;
               deprecated = model.status = "deprecated";
             })

(* Agent dialog / cycle list: selectable agents only (primary,
   not hidden), selected default first (Agent.list order). *)
let agents_of_registry registry =
  Agent.list registry
  |> List.filter_map (fun (agent : Agent.info) ->
         match Agent.selectable (Some agent) with
         | None -> None
         | Some agent -> Some (agent.id, agent.description))

(* local.rs primary(): mode is not Subagent, hidden included;
   agent() keeps a hidden primary in use outside the list *)
let primary_agents_of_registry registry =
  Agent.list registry
  |> List.filter_map (fun (agent : Agent.info) ->
         if agent.mode = Agent.Subagent then None else Some agent.id)

(* context/local.tsx visible agents (!hidden, subagents included)
   with config color overrides; color index is into this list *)
let agent_colors_of_registry registry =
  Agent.list registry
  |> List.filter_map (fun (agent : Agent.info) ->
         if agent.hidden then None else Some (agent.id, agent.color))

(* context/local.tsx preferredSelection: every agent's configured
   model (agent.current() may be a hidden primary) *)
let agent_models_of_registry registry =
  Agent.list registry
  |> List.map (fun (agent : Agent.info) -> (agent.id, agent.model))

(* autocomplete.tsx @agent candidates: subagent + all agents
   (!hidden && mode !== "primary"), shown as @id, no description *)
let mention_agents_of_registry registry =
  Agent.list registry
  |> List.filter_map (fun (agent : Agent.info) ->
         if agent.hidden || agent.mode = Agent.Primary then None
         else Some (agent.id, None))

(* util/session-title-fallback withTimestampedFallback: the one
   implementation lives in Session (empty parentID reads as a
   root, empty title is kept). *)
let session_title_fallback (session : Session.t) =
  Session.with_timestamped_fallback session

(* Session info cost (client data.ts session.cost source):
   assistant step costs plus compaction request costs, matching
   the server usage aggregation; the stored column can lag a
   live session, so take the larger of the two. *)
let cost_of_session (session : Session.t) =
  let summed =
    List.fold_left
      (fun acc message ->
        acc
        +. (match message with
            | Message.Assistant { cost; _ } ->
                Option.value cost ~default:0.
            | Message.Compaction
                {
                  status =
                    Message.Compaction_completed { cost; _ }
                    | Message.Compaction_failed { cost; _ };
                  _;
                } ->
                Option.value cost ~default:0.
            | _ -> 0.))
      0. (Session.history session)
  in
  max session.cost summed

(* dialog-session-list.tsx snapshot: every session the picker can
   reach (scoped list, global pins, exact-id lookup); the dialog
   applies scope/search/order/limit. Footer (dialog-session-list
   .tsx option / session_list.rs footer): root is the session
   directory resolved up its subpath, relative is
   path.relative(project.canonical, root), and the footer is
   Locale.truncate(basename(relative), 25) only when relative
   starts with ".." or is absolute -- a cross-project session at
   its own canonical root carries no footer, a linked-worktree
   session carries the worktree basename even from inside it,
   and a session with no project row carries none. Without a
   project lookup (hand-built snapshots) the old current-
   directory approximation stands. *)
let session_entry_of ?directory ?project_info (session : Session.t) =
  let footer =
    match directory with
    | Some current when session.location.directory <> "" ->
        let root =
          match session.subpath with
          | Some subpath when subpath <> "" ->
              (* path.resolve(directory, ...subpath.split("/")
                 .map(() => "..")): every segment, empty or "."
                 included, climbs one level *)
              let ups =
                List.map
                  (fun _ -> "..")
                  (String.split_on_char '/' subpath)
              in
              Codemode_path.resolve Codemode_path.Posix ~base:current
                (session.location.directory :: ups)
          | _ -> session.location.directory
        in
        (match project_info with
         | Some lookup -> (
             match lookup session.projectID with
             | None -> None
             | Some (_, canonical) ->
                 let relative =
                   Codemode_path.relative Codemode_path.Posix
                     ~base:current canonical root
                 in
                 if
                   (String.length relative >= 2
                    && String.sub relative 0 2 = "..")
                   || Codemode_path.is_absolute Codemode_path.Posix
                        relative
                 then
                   (* Locale.truncate counts UTF-16 units; a byte
                      cut split CJK basenames mid-character *)
                   Some
                     (Tui_dialog.truncate_chars 25
                        (Codemode_path.basename Codemode_path.Posix
                           relative))
                 else None)
         | None ->
             let within ancestor path =
               path = ancestor
               || (String.length path > String.length ancestor
                   && String.sub path 0 (String.length ancestor + 1)
                      = ancestor ^ "/")
             in
             if within root current || within current root then None
             else
               Some
                 (Tui_dialog.truncate_chars 25 (Filename.basename root)))
    | _ -> None
  in
  let gutter =
    if
      List.exists
        (fun request -> request.Permission.session_id = session.id)
        (Permission.pending_requests ())
    then Some "!"
    else if Session_execution.is_active session.id then Some "◐"
    else None
  in
  Tui_dialog.make_session_entry ~id:session.id
    ~title:(session_title_fallback session)
    ~directory:session.location.directory ~project_id:session.projectID
    ?subpath:session.subpath ?parent_id:session.parentID
    ~archived:(session.time_archived <> None)
    ~created_ms:session.time_created ~updated_ms:session.time_updated
    ?footer ?gutter ~cost:(cost_of_session session)
    ?idle_ms:session.time_idle ?viewed_ms:session.time_viewed
    ?outcome:session.outcome ?agent:session.agent ()

(* context/local.tsx syncs every pinned id on its own (tabs
   disabled only) and dialog-session-list.tsx adds pins back from
   that global set: "Pins are global, even when the current
   directory or page excludes them." The snapshot page alone
   (newest [limit]) would drop an old pin, so pinned sessions the
   page misses are fetched by id (metadata only, no history) and
   appended; the dialog still excludes child/archived pins and
   applies search. Unknown ids stay absent, as a failed sync
   leaves them missing in the original. *)
let sessions_of_store ?directory ?project_info ?(limit = 500) ?(pinned = [])
    store =
  let listed = Session_store.list store ~limit () in
  let listed_ids = List.map (fun (s : Session.t) -> s.id) listed in
  let seen = ref listed_ids in
  let pinned_sessions =
    pinned
    |> List.filter_map (fun id ->
           if List.mem id !seen then None
           else begin
             seen := id :: !seen;
             Session_store.get_metadata store id
           end)
  in
  List.map
    (session_entry_of ?directory ?project_info)
    (listed @ pinned_sessions)

(* context/storage.tsx session-list prefs + context/local.tsx
   pinned sessions: state/latest/tui/session-list.json
   {"allProjects":bool}, state/session.json {"pinned":[...]} *)
let session_list_path () =
  Filename.concat
    (Platform.Paths.current ()).state
    "latest/tui/session-list.json"

let pinned_path () =
  Filename.concat (Platform.Paths.current ()).state "session.json"

let read_json_file path =
  try
    let channel = open_in_bin path in
    let text = really_input_string channel (in_channel_length channel) in
    close_in channel;
    (match Json.parse text with Ok json -> Some json | Error _ -> None)
  with _ -> None

let write_json_file path json =
  try
    let dir = Filename.dirname path in
    let rec mkdir_p dir =
      if dir <> "" && dir <> "." && not (Sys.file_exists dir) then begin
        mkdir_p (Filename.dirname dir);
        try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ()
      end
    in
    mkdir_p dir;
    let tmp = path ^ ".tmp" in
    let channel = open_out_bin tmp in
    output_string channel (Json.to_string json);
    close_out channel;
    Sys.rename tmp path
  with _ -> ()

let load_session_all_projects ~tabs_scope =
  match read_json_file (session_list_path ()) with
  | Some json -> (
      match Json.find "allProjects" json with
      | Some (Json.Bool value) -> value
      | _ -> tabs_scope <> "cwd")
  | None -> tabs_scope <> "cwd"

let save_session_all_projects value =
  write_json_file (session_list_path ())
    (Json.Object [ ("allProjects", Json.Bool value) ])

let load_pinned () =
  match read_json_file (pinned_path ()) with
  | Some json -> (
      match Json.find "pinned" json with
      | Some (Json.Array items) ->
          List.filter_map
            (function Json.String id -> Some id | _ -> None)
            items
      | _ -> [])
  | None -> []

let save_pinned pinned =
  write_json_file (pinned_path ())
    (Json.Object
       [
         ( "pinned",
           Json.Array (List.map (fun id -> Json.String id) pinned) );
       ])

(* prompt/directory-recents.ts over context/storage.tsx:
   state/latest/tui/directory-recents.json
   {"projects":{projectID:[{"directory","usedAt"}]}}; list is
   most-recent-first, touch dedups and caps at 10. The stored
   value is edited in place (autocomplete/mod.rs update_recents):
   entries the list cannot read -- no string directory, a
   missing or non-number usedAt (read as 0), extra fields --
   survive a touch/remove of another directory, as do other
   projects, extra top-level fields, and key order. *)
let directory_recents_path () =
  Filename.concat
    (Platform.Paths.current ()).state
    "latest/tui/directory-recents.json"

let directory_recents_root () =
  match read_json_file (directory_recents_path ()) with
  | Some (Json.Object fields) -> fields
  | _ -> []

let directory_recents_items project_id =
  match List.assoc_opt "projects" (directory_recents_root ()) with
  | Some (Json.Object projects) -> (
      match List.assoc_opt project_id projects with
      | Some (Json.Array items) -> items
      | _ -> [])
  | _ -> []

let directory_recents_list project_id =
  directory_recents_items project_id
  |> List.filter_map (fun item ->
         match Json.find "directory" item with
         | Some (Json.String directory) ->
             let used_at =
               match Json.find "usedAt" item with
               | Some (Json.Number text) ->
                   float_of_string_opt text |> Option.value ~default:0.
               | _ -> 0.
             in
             Some (directory, used_at)
         | _ -> None)
  |> List.stable_sort (fun (_, a) (_, b) -> compare b a)
  |> List.map fst

let directory_recents_write project_id items =
  let replace key value fields =
    if List.mem_assoc key fields then
      List.map
        (fun (name, old) -> if name = key then (name, value) else (name, old))
        fields
    else fields @ [ (key, value) ]
  in
  let root = directory_recents_root () in
  let projects =
    match List.assoc_opt "projects" root with
    | Some (Json.Object projects) -> projects
    | _ -> []
  in
  let projects = replace project_id (Json.Array items) projects in
  write_json_file (directory_recents_path ())
    (Json.Object (replace "projects" (Json.Object projects) root))

let directory_recents_touch project_id directory =
  let now = Unix.gettimeofday () *. 1000. in
  let items =
    Json.Object
      [
        ("directory", Json.String directory);
        ("usedAt", Json.Number (Printf.sprintf "%.0f" now));
      ]
    :: List.filter
         (fun item ->
           Json.find "directory" item <> Some (Json.String directory))
         (directory_recents_items project_id)
  in
  directory_recents_write project_id
    (List.filteri (fun i _ -> i < 10) items)

let directory_recents_remove project_id directory =
  directory_recents_write project_id
    (List.filter
       (fun item ->
         Json.find "directory" item <> Some (Json.String directory))
       (directory_recents_items project_id))

let tabs_enabled_of settings_stored =
  match
    List.find_opt
      (fun (setting : Tui_dialogs.setting) ->
        setting.path = [ "tabs"; "mode" ])
      Tui_dialogs.settings
  with
  | Some setting -> (
      match settings_stored setting with
      | Some (Tui_dialogs.SString "off") -> false
      | _ -> true)
  | None -> true

(* @file candidates: walk the project directory, skipping VCS and
   dependency trees, capped so a huge tree cannot stall startup.
   Ranking stays with Tui_input's fuzzy filter over these. *)
let file_candidates ?(cap = 2000) ?(prefix = "") ?(kind = Tui_input.OFile) directory =
  let skip = [ ".git"; "node_modules"; "_build"; ".opencode" ] in
  let found = ref [] in
  let count = ref 0 in
  (* Slow mounts (WSL /mnt) can make each stat tens of ms; bound
     the walk so @file completion degrades to a partial list
     instead of pinning the startup thread for tens of seconds. *)
  let deadline = Unix.gettimeofday () +. 2. in
  let expired () = Unix.gettimeofday () > deadline in
  let rec walk depth relative =
    if !count < cap && depth <= 8 && not (expired ()) then begin
      let absolute =
        if relative = "" then directory
        else Filename.concat directory relative
      in
      match Sys.readdir absolute with
      | exception Sys_error _ -> ()
      | entries ->
          Array.sort String.compare entries;
          Array.iter
            (fun entry ->
              if
                !count < cap && not (List.mem entry skip)
                && (!count land 63 <> 0 || not (expired ()))
              
              then begin
                let rel =
                  if relative = "" then entry else relative ^ "/" ^ entry
                in
                let path = Filename.concat directory rel in
                let is_dir =
                  try Sys.is_directory path with Sys_error _ -> false
                in
                (* reference-completion.ts listReferenceEntries:
                   /api/fs/list omits symlink directories, so a
                   reference walk never descends through one into
                   files outside the referenced root. *)
                let symlink_dir =
                  kind = Tui_input.OReference && is_dir
                  &&
                  try (Unix.lstat path).Unix.st_kind = Unix.S_LNK
                  with Unix.Unix_error _ -> false
                in
                if symlink_dir then ()
                else if is_dir then begin
                  (* file.find entries include directories (value
                     with trailing slash); tab expands them *)
                  incr count;
                  found :=
                    {
                      Tui_input.display = prefix ^ rel ^ "/";
                      value = prefix ^ rel ^ "/";
                      description = None;
                      kind;
                      is_directory = true;
                      aliases = [];
                      queueable = false;
                      takes_arguments = false;
                      command_id = None;
                      plugin_owner = None;
                      server_path =
                        (if kind = Tui_input.OReference then
                           Some
                             (Filename.concat directory rel ^ "/")
                         else None);
                    }
                    :: !found;
                  walk (depth + 1) rel
                end
                else begin
                  incr count;
                  found :=
                    {
                      Tui_input.display = prefix ^ rel;
                      value = prefix ^ rel;
                      description = None;
                      kind;
                      is_directory = false;
                      aliases = [];
                      queueable = false;
                      takes_arguments = false;
                      command_id = None;
                      plugin_owner = None;
                      server_path =
                        (if kind = Tui_input.OReference then
                           Some (Filename.concat directory rel)
                         else None);
                    }
                    :: !found
                end
              end)
            entries
    end
  in
  walk 0 "";
  List.rev !found

(* reference.list entries for @ completion: (name, path,
   description shown after a space, hidden) *)
type reference_candidate = {
  ref_name : string;
  ref_path : string;
  ref_description : string option;
  ref_hidden : bool;
}

let candidates_of ?(files = true) ?(skills = []) ?(references = [])
    ?(server_commands = []) ?(goal_enabled = true)
    ?(automation_enabled = true) ?project_id ?(frecency = [])
    ~plugin_commands ~directory ~agents ~commands () =
  ignore commands;
  {
    Tui_input.directory_root = directory;
    directory_recents =
      (match project_id with
       | Some project_id -> directory_recents_list project_id
       | None -> []);
    frecency;
    (* The @file walk stats the whole tree (seconds on a large
       home directory or a slow WSL mount); the original searches
       files on demand, so the light first-frame build skips it
       and the startup-thread full build fills it in. *)
    Tui_input.files =
      (if files then
         file_candidates directory
         @ List.concat_map
             (fun reference ->
               if reference.ref_hidden then []
               else
                 file_candidates ~cap:500
                   ~prefix:(reference.ref_name ^ "/")
                   ~kind:Tui_input.OReference reference.ref_path)
             references
       else []);
    agents =
      List.map
        (fun (id, description) ->
          {
            Tui_input.display = "@" ^ id;
            value = id;
            description;
            kind = Tui_input.OAgent;
            is_directory = false;
            aliases = [];
            queueable = false;
            takes_arguments = false;
            command_id = None;
            plugin_owner = None;
            server_path = None;
          })
        agents;
    skills =
      List.map
        (fun (skill : Tui_dialogs.skill) ->
          {
            Tui_input.display = "@" ^ skill.id;
            value = skill.id;
            description = skill.description;
            kind = Tui_input.OSkill;
            is_directory = false;
            aliases = [];
            queueable = false;
            takes_arguments = false;
            command_id = None;
            plugin_owner = None;
            server_path = None;
          })
        skills;
    references =
      references
      |> List.filter (fun reference -> not reference.ref_hidden)
      |> List.map (fun reference ->
             {
               Tui_input.display = "@" ^ reference.ref_name;
               value = reference.ref_name;
               description = reference.ref_description;
               kind = Tui_input.OReference;
               is_directory = true;
               aliases = [];
               queueable = false;
               takes_arguments = false;
               command_id = None;
               plugin_owner = None;
               server_path = Some reference.ref_path;
             });
    commands =
      (* slash completion candidates are the Tui_slash registry
         (display "/name", padded, aliases, argument commands
         insert); palette-only commands have no slash entry.
         [commands] still drives the command palette. *)
      Tui_slash.completion_options ~goal_enabled ~automation_enabled
        ~highlights:true ~update:true ~restart:true ~find:true
        ~redo:true
        ~server:
          (List.map
             (fun (name, description) ->
               {
                 Tui_slash.server_name = name;
                 server_description = description;
               })
             server_commands)
        ~plugin:
          (List.filter_map
             (fun (c : Tui_plugin_js.command) ->
               match (c.id, c.slash_name) with
               | Some id, Some name ->
                   Some
                     {
                       Tui_slash.plugin_id = id;
                       plugin_owner = c.owner;
                       plugin_name = name;
                       plugin_aliases = c.slash_aliases;
                       plugin_description =
                         (match c.description with
                          | Some _ as d -> d
                          | None -> c.title);
                       plugin_arguments = c.slash_arguments;
                     }
               | _ -> None)
             plugin_commands)
        ();
  }

(* Sidebar usage from the session history: last assistant tokens
   and summed cost (routes/session/sidebar context section).
   contextUsage (util/session.ts): last assistant with usage,
   tokens <= 0 hides, percent from that assistant's model limit. *)
(* Token usage detail aggregate (user 2026-12-30): every
   assistant step in this session, totals + per-model,
   sorted by cost then tokens. None when no usage yet. *)
let usage_detail_of_history ?prices history =
  (* hand-set token prices (user 2026-12-31) override the
     catalog cost per model, computed per step so the
     context tier judges each step's own context; models
     without a hand-set price keep their catalog cost (USD).
     The store is mtime-cached, so the tick refresh does not
     re-read the file. *)
  let prices =
    Option.value prices ~default:(Token_price.load_cached ())
  in
  let models = Hashtbl.create 8 in
  let totals = ref (0., 0., 0., 0., 0.) in
  let cost_totals = ref [] in
  let add_cost currency amount =
    let prev =
      Option.value (List.assoc_opt currency !cost_totals) ~default:0.
    in
    cost_totals :=
      (currency, prev +. amount)
      :: List.remove_assoc currency !cost_totals
  in
  (* activity counts ride this same history pass (user
     2026-12-31): no extra scan, same refresh rhythm as the
     token detail. Own session only, like the detail totals
     (family/subagent cost is separate). Turns are user
     messages; synthetic/system/compaction rows are not. *)
  let thoughts = ref 0 and tools = ref 0 in
  let edits = ref 0 and turns = ref 0 in
  (* compaction history rides this same pass (user
     2026-12-31): completed entries prepended, so the list
     is newest-first; only the last 3 are kept for the
     sidebar, summaries included for the copy click *)
  let compactions = ref [] in
  List.iter
    (function
      | Message.User _ -> incr turns
      | Message.Compaction
          {
            base;
            status =
              Message.Compaction_completed { summary; tokens; _ };
            _;
          } ->
          let time_ms =
            match
              Option.bind base.Message.metadata
                (List.assoc_opt "completedAt")
            with
            | Some (Message.Int ms) -> Int64.of_int ms
            | Some (Message.Float ms) -> Int64.of_float ms
            | _ -> base.Message.time_created
          in
          let input, output =
            match tokens with
            | Some t ->
                ( t.Message.input +. t.cache_read +. t.cache_write,
                  t.output +. t.reasoning )
            | None -> (0., 0.)
          in
          compactions :=
            {
              Tui_sidebar.comp_id = base.Message.id;
              comp_time_ms = time_ms;
              comp_input = input;
              comp_output = output;
              comp_summary = summary;
            }
            :: !compactions
      | Message.Assistant { content; tokens; cost = c; model; _ } ->
          List.iter
            (function
              | Message.Reasoning _ -> incr thoughts
              | Message.Tool { name; _ } ->
                  incr tools;
                  (* edit-class tools that change files
                     (tool_edit.ml edit/write/patch, plus the
                     apply_patch alias); read/grep/glob/shell
                     do not count *)
                  if
                    List.mem name
                      [ "edit"; "write"; "patch"; "apply_patch" ]
                  then incr edits
              | Message.Text _ | Message.Compaction_part _ -> ())
            content;
          (match tokens with
           | None -> ()
           | Some t ->
               let key = model.Message.providerID ^ "/" ^ model.id in
               let currency, step_cost, priced =
                 match Token_price.find_for_model prices key with
                 | Some price ->
                     ( price.Token_price.currency,
                       Token_price.step_cost price ~input:t.Message.input
                         ~output:t.output ~reasoning:t.reasoning
                         ~cache_read:t.cache_read
                         ~cache_write:t.cache_write,
                       true )
                 | None ->
                     (Token_price.USD, Option.value c ~default:0., false)
               in
               add_cost currency step_cost;
               let i, o, r, cr, cw = !totals in
               totals :=
                 ( i +. t.Message.input, o +. t.output,
                   r +. t.reasoning, cr +. t.cache_read,
                   cw +. t.cache_write );
               let prev =
                 Option.value (Hashtbl.find_opt models key)
                   ~default:
                     {
                       Tui_sidebar.model_name = key;
                       steps = 0;
                       model_cost = 0.;
                       model_currency = currency;
                       model_priced = priced;
                       m_input = 0.;
                       m_output = 0.;
                       m_reasoning = 0.;
                       m_cache_read = 0.;
                       m_cache_write = 0.;
                     }
               in
               Hashtbl.replace models key
                 {
                   prev with
                   Tui_sidebar.steps = prev.steps + 1;
                   model_cost = prev.model_cost +. step_cost;
                   model_currency = currency;
                   model_priced = priced;
                   m_input = prev.m_input +. t.input;
                   m_output = prev.m_output +. t.output;
                   m_reasoning = prev.m_reasoning +. t.reasoning;
                   m_cache_read = prev.m_cache_read +. t.cache_read;
                   m_cache_write = prev.m_cache_write +. t.cache_write;
                 })
      | _ -> ())
    history;
  let i, o, r, cr, cw = !totals in
  let usd_cost =
    Option.value (List.assoc_opt Token_price.USD !cost_totals)
      ~default:0.
  in
  if
    i +. o +. r +. cr +. cw <= 0.
    && List.for_all (fun (_, amount) -> amount <= 0.) !cost_totals
    && !compactions = []
  then None
  else
    Some
      {
        Tui_sidebar.u_thoughts = !thoughts;
        u_tools = !tools;
        u_edits = !edits;
        u_turns = !turns;
        u_input = i;
        u_output = o;
        u_reasoning = r;
        u_cache_read = cr;
        u_cache_write = cw;
        u_cost = usd_cost;
        u_costs = !cost_totals;
        u_models =
          Hashtbl.fold (fun _ m acc -> m :: acc) models []
          |> List.sort (fun a b ->
                 let by_cost =
                   compare b.Tui_sidebar.model_cost a.model_cost
                 in
                 if by_cost <> 0 then by_cost
                 else
                   compare
                     (b.m_input +. b.m_output)
                     (a.m_input +. a.m_output));
        u_subagents = [];
        u_compactions =
          (match !compactions with
           | a :: b :: c :: _ -> [ a; b; c ]
           | entries -> entries);
      }

let usage_of_session_raw ?(cache_support = []) session =
  let cost = ref 0. in
  List.iter
    (function
      | Message.Assistant { cost = c; _ } ->
          cost := !cost +. Option.value c ~default:0.
      | Message.Compaction
          {
            status =
              Message.Compaction_completed { cost = c; _ }
              | Message.Compaction_failed { cost = c; _ };
            _;
          } ->
          cost := !cost +. Option.value c ~default:0.
      | _ -> ())
    (Session.history session);
  (* util/session.ts contextUsage: last assistant with usage after
     the last completed compaction, before the revert boundary;
     cache support from message history or the model's cost tiers
     pricing cache ([cache_support] from the catalog) *)
  let usage =
    Context_usage.of_messages
      ?boundary:
        (Option.map
           (fun (revert : Session.revert) -> revert.messageID)
           session.revert)
      ~cache_support (Session.history session)
  in
  let detail = usage_detail_of_history (Session.history session) in
  match usage with
  | None -> (None, !cost, None, None, false, detail)
  | Some usage ->
      ( Some (usage.Context_usage.tokens, usage.raw_tokens),
        !cost,
        Some usage.model,
        usage.cached_percent,
        usage.cold_start,
        detail )

(* Display-count form of [usage_of_session_raw] for callers that
   only show the rounded token count. *)
let usage_of_session ?cache_support session =
  let tokens, cost, model, cached, cold, _detail =
    usage_of_session_raw ?cache_support session
  in
  (Option.map fst tokens, cost, model, cached, cold)

(* client data.ts session.cost(sessionID) (2.6.6): a child
   session reports its own cost; a root reports the family sum
   (itself plus every descendant). Sidebar/footer subagent cost
   is family minus own, root only. [own_cost] is the live
   session's summed cost (fresher than its snapshot entry);
   descendants come from the sessions snapshot entries. *)
let family_costs ~(sessions : Tui_dialog.session_entry list)
    (session : Session.t) ~own_cost =
  (* client solid/data.ts cost(): session.parentID is falsy when
     empty, so such a session still reports the family sum; the
     sum is the raw descendant costs (a negative entry lowers
     it), each family id counted once, and the sidebar/footer
     subagent share is max(0, family - own) *)
  match session.parentID with
  | Some parent when parent <> "" -> (own_cost, 0.)
  | _ ->
      let parent_of id =
        match
          List.find_opt
            (fun (e : Tui_dialog.session_entry) -> e.id = id)
            sessions
        with
        | Some entry -> (
            match entry.parent_id with
            | Some "" -> None
            | parent -> parent)
        | None -> None
      in
      let rec in_family seen id =
        if id = session.id then true
        else if List.mem id seen then false
        else
          match parent_of id with
          | Some parent -> in_family (id :: seen) parent
          | None -> false
      in
      let _, descendants =
        List.fold_left
          (fun (seen, acc) (entry : Tui_dialog.session_entry) ->
            if
              entry.id <> session.id
              && (not (List.mem entry.id seen))
              && in_family [] entry.id
            then (entry.id :: seen, acc +. entry.cost)
            else (seen, acc))
          ([], 0.) sessions
      in
      (own_cost +. descendants, max 0. descendants)

(* Token usage Subagents detail (user 2027-01-01): every
   descendant session's own usage, from its persisted
   history (assistant tokens/cost already land there per
   step, so this is aggregation, not new accounting), same
   price book as the Models rows. Nested descendants are
   separate rows; a parent agent row never includes its
   children, so own Cost + all rows = Family cost.
   The sidebar tick calls this often, so each child is
   cached on (updated_ms, cost, title, price book): an
   unchanged child costs one hash lookup, a running child
   recomputes at most every 2s, a settled child only when
   its snapshot stamp moves. *)
let subagent_usage_cache :
    ( string,
      int64 * float * string * int * float
      * Tui_sidebar.usage_agent option )
    Hashtbl.t =
  Hashtbl.create 32

let attach_subagent_usage ~(sessions : Tui_dialog.session_entry list)
    ~session_history (session : Session.t) detail =
  (* fast path: most sessions never dispatch, one scan and
     no map building on the tick *)
  if
    not
      (List.exists
         (fun (entry : Tui_dialog.session_entry) ->
           entry.parent_id = Some session.id)
         sessions)
  then detail
  else
  let children = Hashtbl.create 32 in
  List.iter
    (fun (entry : Tui_dialog.session_entry) ->
      match entry.parent_id with
      | Some parent when parent <> "" ->
          let prev =
            Option.value (Hashtbl.find_opt children parent)
              ~default:[]
          in
          Hashtbl.replace children parent (entry :: prev)
      | _ -> ())
    sessions;
  let rec collect depth seen acc id =
    let kids =
      Option.value (Hashtbl.find_opt children id) ~default:[]
    in
    List.fold_left
      (fun (seen, acc) (entry : Tui_dialog.session_entry) ->
        if List.mem entry.id seen then (seen, acc)
        else
          collect (depth + 1) (entry.id :: seen)
            ((depth, entry) :: acc) entry.id)
      (seen, acc) kids
  in
  let _, descendants = collect 1 [ session.id ] [] session.id in
  if descendants = [] then detail
  else
    let prices = Token_price.load_cached () in
    let prices_key = Hashtbl.hash prices in
    let now = Unix.gettimeofday () in
    let agent_of (depth, (entry : Tui_dialog.session_entry)) =
      let label =
        String.make (2 * (depth - 1)) ' '
        ^ (match entry.agent with
           | Some agent when agent <> "" -> agent ^ ": "
           | _ -> "")
        ^ entry.title
      in
      let cached =
        match Hashtbl.find_opt subagent_usage_cache entry.id with
        | Some (updated, cost, title, key, at, agent)
          when updated = entry.updated_ms && cost = entry.cost
               && title = label && key = prices_key
               && (not (Session_execution.is_active entry.id)
                   || now -. at < 2.) ->
            Some agent
        | _ -> None
      in
      match cached with
      | Some agent -> agent
      | None ->
          let agent =
            match session_history entry.id with
            | None -> None
            | Some history -> (
                match usage_detail_of_history ~prices history with
                | None -> None
                | Some d ->
                    let steps =
                      List.fold_left
                        (fun acc (m : Tui_sidebar.usage_model) ->
                          acc + m.steps)
                        0 d.u_models
                    in
                    if steps = 0 then None
                    else
                      Some
                        {
                          Tui_sidebar.agent_id = entry.id;
                          agent_label = label;
                          agent_steps = steps;
                          agent_costs = d.u_costs;
                          a_input = d.u_input;
                          a_output = d.u_output;
                          a_reasoning = d.u_reasoning;
                          a_cache_read = d.u_cache_read;
                          a_cache_write = d.u_cache_write;
                        })
          in
          if Hashtbl.length subagent_usage_cache > 512 then
            Hashtbl.clear subagent_usage_cache;
          Hashtbl.replace subagent_usage_cache entry.id
            ( entry.updated_ms, entry.cost, label, prices_key, now,
              agent );
          agent
    in
    let agents =
      List.filter_map agent_of descendants
      |> List.sort (fun a b ->
             let cost (x : Tui_sidebar.usage_agent) =
               List.fold_left
                 (fun acc (_, amount) -> acc +. amount)
                 0. x.agent_costs
             in
             let by_cost = compare (cost b) (cost a) in
             if by_cost <> 0 then by_cost
             else
               compare
                 (b.a_input +. b.a_output)
                 (a.a_input +. a.a_output))
    in
    match (detail, agents) with
    | _, [] -> detail
    | Some d, _ -> Some { d with Tui_sidebar.u_subagents = agents }
    | None, _ ->
        (* root dispatched but has no own step yet: the
           section still shows, own rows zero *)
        Some
          {
            Tui_sidebar.u_thoughts = 0;
            u_tools = 0;
            u_edits = 0;
            u_turns = 0;
            u_input = 0.;
            u_output = 0.;
            u_reasoning = 0.;
            u_cache_read = 0.;
            u_cache_write = 0.;
            u_cost = 0.;
            u_costs = [];
            u_models = [];
            u_subagents = agents;
            u_compactions = [];
          }

(* util/todo.ts sessionTodos + parseTodos: the input of the
   latest completed todowrite before the revert boundary (a
   boundary id absent from history slices nothing); a latest
   call whose todos is not an array clears the list, and items
   without non-empty string content are dropped. *)
let todos_of_session session =
  let history = Session.history session in
  let boundary =
    match session.revert with
    (* util/todo.ts: an empty boundary id is falsy, no slice *)
    | None | Some { Session.messageID = ""; _ } -> None
    | Some revert ->
        let rec go index = function
          | [] -> None
          | message :: rest ->
              if Message.id message = revert.messageID then Some index
              else go (index + 1) rest
        in
        go 0 history
  in
  let found = ref [] in
  List.iteri
    (fun index message ->
      if boundary <> None && index >= Option.get boundary then ()
      else
        match message with
        | Message.Assistant { content; _ } ->
            List.iter
              (function
                | Message.Tool
                    {
                      name = "todowrite";
                      state = Message.Completed { input; _ };
                      _;
                    } -> (
                    match List.assoc_opt "todos" input with
                    | Some (Message.Array items) ->
                        found :=
                          List.filter_map
                            (fun item ->
                              let field name =
                                match item with
                                | Message.Object fields ->
                                    List.assoc_opt name fields
                                | _ -> None
                              in
                              match (field "content", field "status") with
                              | Some (Message.String content), status
                                when content <> "" ->
                                  Some
                                    {
                                      Tui_sidebar.content;
                                      status =
                                        (match status with
                                         | Some
                                             (Message.String "in_progress") ->
                                             Tui_sidebar.In_progress
                                         | Some
                                             (Message.String "completed") ->
                                             Tui_sidebar.Completed
                                         | Some
                                             (Message.String "cancelled") ->
                                             Tui_sidebar.Cancelled
                                         | _ -> Tui_sidebar.Pending);
                                    }
                              | _ -> None)
                            items
                    (* util/todo.ts sessionTodos + parseTodos: the
                       latest completed call supplies the list, so
                       a missing "todos" key (parseTodos of
                       undefined) or a non-array value clears it.
                       cli-rs sidebar_todo.rs skips a missing key;
                       TS is the shipped surface and wins. *)
                    | Some _ | None -> found := [])
                | _ -> ())
              content
        | _ -> ())
    history;
  !found

(* feature-plugins/sidebar/limit.tsx: workspace limit row for the
   selected model from the usage snapshot ("$X left" footer). *)
let limit_of_usage usage_view provider model =
  match usage_view with
  | Tui_dialogs.Usage_limits_view { rows; _ } ->
      let value = provider ^ "/" ^ model in
      List.find_map
        (fun (row : Tui_dialogs.usage_row) ->
          if row.usage_value <> value then None
          else
            match row.usage_left with
            | Some left -> Some (left, row.usage_footer_danger)
            | None -> (
                (* rows built without the exact amount: parse the
                   formatDollars footer ("$5 left", "$1,234.50
                   left", "<$0.01 left") *)
                match row.usage_footer with
                | Some footer
                  when String.length footer > 6
                       && String.sub footer (String.length footer - 5) 5
                          = " left" ->
                    let amount =
                      String.sub footer 0 (String.length footer - 5)
                    in
                    let amount =
                      if amount = "<$0.01" then Some 0.005
                      else if
                        String.length amount > 1 && amount.[0] = '$'
                      then
                        float_of_string_opt
                          (String.concat ""
                             (String.split_on_char ','
                                (String.sub amount 1
                                   (String.length amount - 1))))
                      else None
                    in
                    Option.map
                      (fun left -> (left, row.usage_footer_danger))
                      amount
                | _ -> None))
        rows
  | _ -> None

(* component/prompt/index.tsx limit: limitLabel for the selected
   model from the usage snapshot rows (computed with the row, so
   plenty/unlimited models carry no label) *)
let limit_label_of_usage usage_view provider model =
  match usage_view with
  | Tui_dialogs.Usage_limits_view { rows; _ } ->
      let value = provider ^ "/" ^ model in
      List.find_map
        (fun (row : Tui_dialogs.usage_row) ->
          if row.usage_value = value then row.usage_label else None)
        rows
  | _ -> None

let sidebar_title = session_title_fallback

let sidebar_of ?context_limit ?(context_limits = [])
    ?(cache_support = []) ?usage_view
    ?provider ?model ?previous ?(mcp_servers = [])
    ?(onboarding = false) ?(sessions = [])
    ?(session_history = fun _ -> None) ~directory ~theme
    ~color_enabled session =
  let tokens, own_cost, last_model, cached_percent, cold_start,
      usage_detail =
    usage_of_session_raw ~cache_support session
  in
  let raw_tokens = Option.map snd tokens in
  let tokens = Option.map fst tokens in
  let cost, subagent_cost =
    family_costs ~sessions session ~own_cost
  in
  let usage_detail =
    attach_subagent_usage ~sessions ~session_history session
      usage_detail
  in
  let limit =
    match last_model with
    | Some m ->
        List.assoc_opt (m.Message.providerID ^ "/" ^ m.Message.id)
          context_limits
    | None -> None
  in
  (* [context_limit] (the selected model's) is not a fallback:
     util/session.ts contextUsage looks the last assistant's
     model up and yields no percent when it is not listed *)
  ignore context_limit;
  let percent =
    match (raw_tokens, limit) with
    | Some raw_tokens, Some limit ->
        Context_usage.percent_of ~raw_tokens ~limit
    | _ -> None
  in
  let mcp =
    List.map
      (fun (server : Tui_dialogs.mcp_server) ->
        {
          Tui_sidebar.name = server.name;
          status =
            (match server.status with
             | "connected" -> Tui_sidebar.Connected
             | "failed" -> Tui_sidebar.Failed
             | "disabled" -> Tui_sidebar.Disabled
             | "needs_auth" -> Tui_sidebar.Needs_auth
             | "pending" -> Tui_sidebar.Pending_mcp
             (* sidebar/mcp.tsx Switch fallback shows the raw
                status of a server this build does not know *)
             | status -> Tui_sidebar.Other_mcp status);
        })
      mcp_servers
  in
  let limit_left, limit_danger =
    match (usage_view, provider, model) with
    | Some view, Some provider, Some model -> (
        match limit_of_usage view provider model with
        | Some (left, danger) -> (Some left, danger)
        | None -> (None, false))
    | _ -> (None, false)
  in
  (* current model for the Models fold default (user
     2027-01-02): the selected model when it has usage rows,
     else the most recently used, else the first row *)
  let current_model =
    let names =
      match usage_detail with
      | Some d ->
          List.map
            (fun (m : Tui_sidebar.usage_model) -> m.model_name)
            d.u_models
      | None -> []
    in
    let selected =
      match (provider, model) with
      | Some provider, Some model -> Some (provider ^ "/" ^ model)
      | _ -> None
    in
    let recent =
      Option.map
        (fun (m : Message.model_ref) -> m.providerID ^ "/" ^ m.id)
        last_model
    in
    match
      List.find_opt
        (fun candidate ->
          match candidate with
          | Some name -> List.mem name names
          | None -> false)
        [ selected; recent ]
    with
    | Some (Some _ as found) -> found
    | _ -> ( match names with first :: _ -> Some first | [] -> None)
  in
  let visible, open_, locked, animations, mcp_open, todo_open,
      usage_open, usage_model_open, usage_subagents_open,
      compaction_open, host_open, host_rows, scroll, subagents,
      subagents_open, subagent_frame =
    match previous with
    | Some (prev : Tui_sidebar.sidebar) ->
        (* host_open/locked/host_rows ride along like the other
           fold states: dropping host_open here re-expanded the
           Host section on the next refresh_data rebuild, so a
           header click appeared to fold then spring back
           (user 2026-12-31) *)
        ( prev.visible, prev.open_, prev.locked, prev.animations,
          prev.mcp_open, prev.todo_open, prev.usage_open,
          (* model fold overrides are session-local: carry only
             within the same session *)
          (if prev.session_id = Some session.id then
             prev.usage_model_open
           else []),
          prev.usage_subagents_open, prev.compaction_open,
          prev.host_open, prev.host_rows, prev.scroll, prev.subagents,
          prev.subagents_open, prev.subagent_frame )
    | None ->
        ( true, false, false, true, Tui_sidebar.load_mcp_open (),
          Tui_sidebar.load_todo_open (),
          Tui_sidebar.load_usage_open (), [],
          Tui_sidebar.load_usage_subagents_open (),
          Tui_sidebar.load_compaction_open (), true, [], 0, [],
          Tui_sidebar.load_subagents_open (), 0 )
  in
  Tui_sidebar.create_sidebar ~visible ~open_ ~locked ~animations
    ~mcp_open ~todo_open ~usage_open ~usage_model_open
    ?current_model ~usage_subagents_open
    ~compaction_open ~host_open
    ~host_rows ~subagents ~subagents_open ~subagent_frame
    ?usage_detail ~session_id:session.id
    ~scroll
    ~title:(sidebar_title session)
    ~title_pending:(session.title = None) ?tokens ?raw_tokens ?percent
    ?cached_percent
    ~cold_start
    ~cost ~subagent_cost
    ?limit_left ~limit_danger ~mcp ~todos:(todos_of_session session)
    ~onboarding
    ~directory:
      (let shown =
         (* sidebar directory abbreviates against paths.home
            (Global.Path.home), not $HOME alone *)
         Tui_util.abbreviate_home
           ~home:(Platform.Paths.current ()).Platform.Paths.home
           directory
       in
       match Tui.git_branch directory with
       | Some branch -> shown ^ ":" ^ branch
       | None -> shown)
    ~theme ~color_enabled ()

(* command-palette.tsx: named palette commands from every
   keymap layer, plugin commands included; title falls back to
   id, category is the command group. *)
let palette_commands plugin_commands =
  Tui_dialog.default_commands
  @ List.map
      (fun (c : Tui_plugin_js.command) ->
        (* inline commands (bind only, no id) dispatch by key;
           palette commands require an id in the original *)
        let id = Option.value c.id ~default:("plugin.command:" ^ c.key) in
        Tui_dialog.make_command ~id
          ~title:(Option.value c.title ~default:id)
          ~group:(Option.value c.group ~default:"")
          ?description:c.description
          ~shortcut:(Option.value c.bind ~default:"")
          ~suggested:c.suggested
          ~palette:(c.palette && c.id <> None)
          ~enabled:c.enabled ~bind_disabled:c.bind_disabled
          ~layer_mode:c.layer_mode ~layer_priority:c.layer_priority
          ~layer_enabled:c.layer_enabled
          ~layer_target_active:c.layer_target_active
          ~key_only:(String.length c.key >= 8 && String.sub c.key 0 8 = "binding:")
          ())
      plugin_commands

let tabs_scope_of settings_stored =
  match
    List.find_opt
      (fun (setting : Tui_dialogs.setting) ->
        setting.path = [ "tabs"; "scope" ])
      Tui_dialogs.settings
  with
  | Some setting -> (
      match settings_stored setting with
      | Some (Tui_dialogs.SString "global") -> "global"
      | _ -> "cwd")
  | None -> "cwd"

let data_of ?commands ?(plugin_commands = []) ?(server_commands = [])
    ?(goal_enabled = true) ?(automation_enabled = true)
    ?(plugin_slot_texts = []) ?plugin_panel
    ?default_model ?config_model ?goal
    ?workspace_name
    ?themes ?theme_name ?theme_mode ?screens
    ?(usage_lines = []) ?usage_view
    ?(settings_stored = fun _ -> None) ?(integrations = [])
    ?(mcp_servers = []) ?plugin_failed ?(skills = Tui_dialogs.Loaded [])
    ?(references = [])
    ?(debug_entries = []) ?(light = false) ?project_id ?project_info
    ?(models_loading = false) ?built_at
    ~directory ~catalog
    ~agents ~store () =
  (* context/theme.tsx: active theme is config.theme.name or
     "opencode"; mode is config.theme.mode when dark/light. The
     settings store carries the same cli.json values, so a theme
     picked in /themes (or set for the original) is the theme
     rendered here -- default opencode (assets/v2/opencode.json). *)
  let setting_string path =
    match
      List.find_opt
        (fun (setting : Tui_dialogs.setting) -> setting.path = path)
        Tui_dialogs.settings
    with
    | Some setting -> (
        match settings_stored setting with
        | Some (Tui_dialogs.SString value) when value <> "" -> Some value
        | _ -> None)
    | None -> None
  in
  (* context/theme.tsx onMount syncCustomThemes:
     discoverThemes(configDirectories(config, cwd)) feeds
     setCustomThemes; on failure the active theme falls back
     to opencode. Explicit [themes] (tests) skips discovery. *)
  let themes, theme_discovery_ok =
    match themes with
    | Some themes -> (themes, true)
    | None ->
        Tui_themes.discover_registry
          ~config:(Platform.Paths.current ()).config ~cwd:directory
  in
  let theme_name =
    if not theme_discovery_ok then "opencode"
    else
      match theme_name with
      | Some name -> name
      | None ->
          Option.value (setting_string [ "theme"; "name" ])
            ~default:"opencode"
  in
  let theme_mode =
    match theme_mode with
    | Some mode -> mode
    | None -> (
        (* context/theme.tsx init: lock ?? renderer.themeMode ??
           props.mode; props.mode is waitForThemeMode(1000) ??
           "dark" (app.tsx). The ?997 reply usually lands after
           data_of, so system/absent starts from the last report
           or dark and the live ColorScheme event corrects it. *)
        match setting_string [ "theme"; "mode" ] with
        | Some "light" -> Tui_theme.Light
        | Some "dark" -> Tui_theme.Dark
        | _ -> (
            match Tui_notty.color_scheme_mode () with
            | Some `Light -> Tui_theme.Light
            | Some `Dark | None -> Tui_theme.Dark))
  in
  let t_models = Unix.gettimeofday () in
  let models = models_of_catalog ?workspace_name catalog in
  timing_log "data_of.models" t_models;
  let t_sessions = Unix.gettimeofday () in
  let session_pinned = load_pinned () in
  let session_tabs_enabled = tabs_enabled_of settings_stored in
  (* context/local.tsx: pinned ids sync individually only while
     session tabs are disabled *)
  let sessions =
    sessions_of_store ~directory ?project_info
      ~pinned:(if session_tabs_enabled then [] else session_pinned)
      store
  in
  timing_log "data_of.sessions" t_sessions;
  let agent_list = agents_of_registry agents in
  let commands =
    Option.value commands ~default:(palette_commands plugin_commands)
  in
  {
    models;
    models_loading;
    model_pref_lists = model_pref_lists ();
    provider_integrations = provider_integrations_of catalog;
    agents = agent_list;
    primary_agents = primary_agents_of_registry agents;
    agent_colors = agent_colors_of_registry agents;
    agent_models = agent_models_of_registry agents;
    config_model;
    sessions;
    session_history =
      (fun id ->
        Option.map Session.history (Session_store.get store id));
    session_all_projects =
      load_session_all_projects ~tabs_scope:(tabs_scope_of settings_stored);
    session_pinned;
    session_tabs_enabled;
    candidates =
      (let t = Unix.gettimeofday () in
       let result =
         candidates_of ~files:(not light) ~plugin_commands
           ~server_commands ~goal_enabled ~automation_enabled ?project_id
           (* FrecencyProvider mounts beside prompt history: load
              state/frecency.jsonl (rewriting the retained lines)
              so reference-alias ranking sees it *)
           ~frecency:
             (Prompt_attach.load_frecency
                (Platform.Paths.current ()).Platform.Paths.state
             |> List.map
                  (fun (entry : Prompt_attach.frecency_entry) ->
                    ( entry.frecency_path,
                      entry.frequency,
                      entry.last_open )))
           ~directory
           ~skills:
             (match skills with
              | Tui_dialogs.Loaded loaded -> loaded
              | Tui_dialogs.Loading | Tui_dialogs.Failed _ -> [])
           ~references
           ~agents:(mention_agents_of_registry agents) ~commands ()
       in
       timing_log "data_of.candidates" t;
       result);
    commands;
    themes;
    theme_name;
    theme_mode;
    screens =
      {
        (Option.value screens ~default:Tui_screens.default_data) with
        Tui_screens.plugin_slot_texts;
        plugin_panel;
      };
    usage_lines;
    usage_view =
      Option.value usage_view
        ~default:(Tui_dialogs.Usage_lines_view usage_lines);
    settings_stored;
    integrations;
    mcp_servers;
    plugin_failed =
      (match plugin_failed with
       | Some count -> count
       | None ->
           (* home/footer.tsx Plugins: failed TUI + failed server *)
           (match screens with
            | Some screens ->
                List.length
                  (List.filter
                     (fun (e : Tui_feature.plugin_entry) ->
                       e.status = "failed")
                     screens.Tui_screens.plugin_entries)
            | None -> 0));
    skills;
    debug_entries;
    context_limits =
      List.concat_map
        (fun (snapshot : Models_catalog.snapshot) ->
          List.map
            (fun (model : Models_catalog.model_info) ->
              ( model.provider_id ^ "/" ^ model.model_id,
                model.limit_context ))
            snapshot.models)
        catalog;
    cache_support =
      List.concat_map
        (fun (snapshot : Models_catalog.snapshot) ->
          List.map
            (fun (model : Models_catalog.model_info) ->
              ( model.provider_id ^ "/" ^ model.model_id,
                Context_usage.cost_tiers_price_cache model.cost ))
            snapshot.models)
        catalog;
    model_variants =
      List.concat_map
        (fun (snapshot : Models_catalog.snapshot) ->
          List.filter_map
            (fun (model : Models_catalog.model_info) ->
              if model.variants = [] then None
              else
                Some
                  ( model.provider_id ^ "/" ^ model.model_id,
                    List.map
                      (fun (v : Models_catalog.variant) -> v.id)
                      model.variants ))
            snapshot.models)
        catalog;
    plugin_commands;
    workspace_name;
    default_model;
    goal;
    built_at = Option.value built_at ~default:(Unix.gettimeofday ());
  }

(* sidebar/footer.tsx: getting-started card while no provider is
   connected (free models alone do not count) *)
let onboarding_of data =
  (not (Tui_sidebar.onboarding_dismissed ()))
  && not
       (Tui_sidebar.has_connected_provider
          ~connections:
            (List.map
               (fun (item : Connect.integration) ->
                 List.length item.connections)
               data.integrations)
          (List.map
             (fun (model : Tui_dialog.model_entry) ->
               (model.provider_id, model.deprecated))
             data.models))

(* --- state construction --- *)

let plugin_menu_items_of data =
  List.filter_map
    (fun (c : Tui_plugin_js.command) ->
      match (c.context_menu, c.id) with
      | Some title, Some id -> Some (title, id)
      | _ -> None)
    data.plugin_commands

let create_state ?width ?height ?agent ?model ?provider ?variant
    ?color_enabled ?(auto = false) ?initial_input ~directory ~data session =
  let variant =
    match (variant, provider, model) with
    | Some _, _, _ -> variant
    | None, Some provider_id, Some model_id ->
        (* context/local.tsx preferredSelection for the opening
           selection: saved variant, else the opening agent's
           configured variant, else the config model's *)
        let agent_id =
          Option.value agent
            ~default:
              (match data.agents with (id, _) :: _ -> id | [] -> "build")
        in
        Model_preference.preferred_variant (Model_preference.load ())
          ~agent_model:
            (Option.value (List.assoc_opt agent_id data.agent_models)
               ~default:None)
          ~config_model:data.config_model
          { Model_preference.provider_id; model_id }
    | None, _, _ -> None
  in
  let theme =
    match
      Tui_themes.resolve
        ~new_designs:
          (List.assoc_opt "new-designs" data.screens.experiments_config
          <> Some false)
        data.themes data.theme_name data.theme_mode
    with
    | Ok theme -> theme
    | Error _ -> Tui_theme.opencode data.theme_mode
  in
  (* promptDisplay labels from the catalog (context/local.tsx
     parsed): model/provider display names for the metadata row *)
  let entry =
    match (provider, model) with
    | Some provider_id, Some model_id ->
        List.find_opt
          (fun (e : Tui_dialog.model_entry) ->
            e.provider_id = provider_id && e.model_id = model_id)
          data.models
    | _ -> None
  in
  (* context/local.tsx parsed(): a selection the catalog does not
     carry reads "<modelID> (unavailable)"; the provider reads its
     display name when the provider is known (any catalog entry
     for it), else the provider id *)
  let model_label, provider_label =
    match (entry, provider, model) with
    | Some e, _, _ -> (Some e.Tui_dialog.name, Some e.provider_name)
    | None, Some provider_id, Some model_id ->
        let provider_name =
          match
            List.find_opt
              (fun (e : Tui_dialog.model_entry) ->
                e.provider_id = provider_id)
              data.models
          with
          | Some e -> e.provider_name
          | None -> provider_id
        in
        (* empty model list = catalog not loaded yet (lazy
           catalog): absence is not proof of unavailability, so
           the bare id shows until the catalog lands *)
        ( Some
            (if data.models = [] then model_id
             else model_id ^ " (unavailable)"),
          Some provider_name )
    | _ -> (None, None)
  in
  (* context/local.tsx current(): no explicit choice falls back
     to agents().at(0), i.e. the selected default (default_agent
     config / build / first selectable), list order puts it first *)
  let agent_id =
    Option.value agent
      ~default:
        (match data.agents with (id, _) :: _ -> id | [] -> "build")
  in
  let agent_index =
    let rec go i = function
      | [] -> 0
      | (id, _) :: _ when id = agent_id -> i
      | _ :: rest -> go (i + 1) rest
    in
    go 0 data.agent_colors
  in
  let tui =
    Tui.create ~agent:agent_id ?model ?provider
      ?agent_color_override:
        (Option.value (List.assoc_opt agent_id data.agent_colors)
           ~default:None)
      ~agent_index ~agent_colors:data.agent_colors
      ?model_label ?provider_label
      ?variant ~directory ~theme ?color_enabled ~auto
      ?context_limit:
        (match (provider, model) with
         | Some provider_id, Some model_id ->
             List.assoc_opt (provider_id ^ "/" ^ model_id)
               data.context_limits
         | _ -> None)
      ~thinking_show:data.screens.session_thinking_show
      ~session_grouping_auto:data.screens.session_grouping_auto
      ~session_verbosity:data.screens.session_verbosity
      ~session_markdown_source:data.screens.session_markdown_source
      ~compaction_fold:
        (List.assoc_opt "compaction_fold"
           data.screens.experiments_config
         = Some true)
      ~context_limits:data.context_limits
      ~cache_support_models:data.cache_support
      ?limit_label:
        (match (provider, model) with
         | Some provider, Some model ->
             limit_label_of_usage data.usage_view provider model
         | _ -> None)
      ~tps_show:data.screens.session_tps
      ~debug_turn_tokens:data.screens.debug_turn_tokens
      ~animations:
        (match
           List.find_opt
             (fun (setting : Tui_dialogs.setting) ->
               setting.path = [ "animations" ])
             Tui_dialogs.settings
         with
         | Some setting -> (
             match data.settings_stored setting with
             | Some (Tui_dialogs.SBool value) -> value
             | _ -> true)
         | None -> true)
      session
  in
  let sidebar =
    sidebar_of ~sessions:data.sessions
      ~session_history:data.session_history
      ?context_limit:tui.context_limit ~context_limits:data.context_limits
      ~cache_support:data.cache_support
      ~usage_view:data.usage_view ?provider ?model
      ~mcp_servers:data.mcp_servers
      ~onboarding:(onboarding_of data) ~directory ~theme
      ~color_enabled:tui.color_enabled session
  in
  let tabs =
    let stored =
      Tui_sidebar.load_stored_tabs
        ~scope:(tabs_scope_of data.settings_stored) ~directory ()
    in
    let session_id = Session.id session in
    let tabs =
      if
        List.exists
          (fun (tab : Tui_sidebar.tab) -> tab.session_id = session_id)
          stored
      then stored
      else if Session.history session = [] then
        stored
        @ [
            Tui_sidebar.make_tab ~title:Tui_sidebar.new_session_tab_title
              ~draft:true session_id;
          ]
      else
        stored
        @ [ Tui_sidebar.make_tab ?title:session.Session.title session_id ]
    in
    Tui_sidebar.create_tabs ~theme ~color_enabled:tui.color_enabled tabs
      session_id
  in
  Tui_app.create ?width ?height ~sidebar ~tabs ~candidates:data.candidates
    ~commands:data.commands ~models:data.models ~agents:data.agents
    ~primary_agents:data.primary_agents
    ~agent_colors:data.agent_colors
    ~agent_models:data.agent_models ?config_model:data.config_model
    ~sessions:data.sessions
    ~session_all_projects:data.session_all_projects
    ~session_pinned:data.session_pinned
    ~session_tabs_enabled:data.session_tabs_enabled
    ~integrations:data.integrations
    ~mcp_servers:data.mcp_servers ~plugin_failed:data.plugin_failed ~skills:data.skills
    ~settings_stored:data.settings_stored ~usage_lines:data.usage_lines
    ~usage_view:data.usage_view
    ~debug_entries:data.debug_entries ~screens:data.screens
    ~variants:
      (match (provider, model) with
       | Some provider_id, Some model_id ->
           Option.value
             (List.assoc_opt (provider_id ^ "/" ^ model_id)
                data.model_variants)
             ~default:[]
       | _ -> [])
    ?variant_current:variant ~model_variants:data.model_variants
    ~themes:data.themes
    ~theme_name:data.theme_name ~theme_mode:data.theme_mode
    ~layout:(Tui_sidebar.load_layout ()) tui
  |> fun state ->
  let state = Tui_app.set_plugin_menu_items state (plugin_menu_items_of data) in
  (* startup prompt (args.tsx takePrompt): fills the first composer,
     cursor at the end; auto-submit is the run loop's job *)
  match initial_input with
  | None | Some "" -> state
  | Some text ->
      {
        state with
        Tui_app.input =
          { state.Tui_app.input with text; cursor = String.length text };
      }

(* Sidebar Context is reactive in the original (context.tsx memo
   over the message list): each step finish lands usage on the
   assistant message and the tokens/percent/cost rows update
   mid-turn, not only when the turn settles. The drive ticker
   calls this on its tick; unchanged usage returns the same
   state so the draw skip still applies. *)
let refresh_sidebar_usage state data =
  let tui = Tui_app.tui state in
  let tokens, own_cost, last_model, cached_percent, cold_start,
      usage_detail =
    usage_of_session_raw ~cache_support:data.cache_support tui.Tui.session
  in
  let raw_tokens = Option.map snd tokens in
  let tokens = Option.map fst tokens in
  let cost, subagent_cost =
    family_costs ~sessions:data.sessions tui.Tui.session ~own_cost
  in
  let usage_detail =
    attach_subagent_usage ~sessions:data.sessions
      ~session_history:data.session_history tui.Tui.session
      usage_detail
  in
  let limit =
    match last_model with
    | Some m ->
        List.assoc_opt (m.Message.providerID ^ "/" ^ m.Message.id)
          data.context_limits
    | None -> None
  in
  (* no selected-model fallback, as in sidebar_of *)
  let percent =
    match (raw_tokens, limit) with
    | Some raw_tokens, Some limit ->
        Context_usage.percent_of ~raw_tokens ~limit
    | _ -> None
  in
  let sidebar = state.Tui_app.sidebar in
  if sidebar.Tui_sidebar.tokens = tokens
     && sidebar.Tui_sidebar.raw_tokens = raw_tokens
     && sidebar.Tui_sidebar.percent = percent
     && sidebar.Tui_sidebar.cached_percent = cached_percent
     && sidebar.Tui_sidebar.cold_start = cold_start
     && sidebar.Tui_sidebar.cost = cost
     && sidebar.Tui_sidebar.subagent_cost = subagent_cost
     && sidebar.Tui_sidebar.usage_detail = usage_detail
     && sidebar.Tui_sidebar.session_id = Some tui.Tui.session.id
  then state
  else
    {
      state with
      Tui_app.sidebar =
        { sidebar with
          Tui_sidebar.tokens; raw_tokens; percent; cached_percent;
          cold_start; cost; subagent_cost; usage_detail;
          session_id = Some tui.Tui.session.id };
    }

(* component/usage.tsx useUsageAlerts: the warned set is module
   state in the original (once per model while OpenCode runs,
   however many sessions use it). The effect re-runs when the
   selected model or the loaded limits change; here both land
   through refresh_data (turn end reloads limits, dialog/model
   beats re-feed the snapshot), so the check rides the refresh.
   The row already carries limitLabel's verdict: no label is
   plenty (or unlimited), "Limit reached" is reached, a "$X left"
   label is low/out. *)
let usage_warned : string list ref = ref []

let usage_alert_state state =
  let tui = Tui_app.tui state in
  let provider_id = tui.Tui.provider and model_id = tui.Tui.model in
  match state.Tui_app.usage_view with
  | Tui_dialogs.Usage_limits_view { rows; _ } -> (
      let value = provider_id ^ "/" ^ model_id in
      match
        List.find_opt
          (fun (row : Tui_dialogs.usage_row) -> row.usage_value = value)
          rows
      with
      | Some row -> (
          match (row.usage_label, row.usage_detail) with
          | Some (text, danger),
            Some
              {
                Tui_dialogs.left = Some left;
                resets = Some resets;
                _;
              } ->
              let level =
                if text = "Limit reached" then Tui_screens.Usage_reached
                else if danger then Tui_screens.Usage_out
                else Tui_screens.Usage_low
              in
              let warned, toast =
                Tui_screens.usage_alert ~warned:!usage_warned ~provider_id
                  ~model_id ~model_name:row.usage_title ~level ~left ~resets
              in
              usage_warned := warned;
              (match toast with
               | Some toast -> Tui_app.show_toast state toast
               | None -> state)
          | _ -> state)
      | None -> state)
  | _ -> state

(* Refresh the caller-fed snapshots in place (catalog/store may
   have changed under a running turn); dialog and input survive.
   The diff viewer's session-local picks (base/source/detail and
   its loaded files) survive a refresh whose snapshot carries no
   diff of its own, and an open panel is rebuilt from the fresh
   data (open_panel's guards keep diff expansion, plugin
   selection and stats scroll). *)
let refresh_data state data =
  let old_update_state = state.Tui_app.screens.Tui_screens.update_state in
  let screens =
    let fresh = data.screens and old = state.Tui_app.screens in
    {
      fresh with
      Tui_screens.diff_base =
        (match fresh.Tui_screens.diff_base with
         | Some _ as base -> base
         | None -> old.Tui_screens.diff_base);
      (* diff-viewer.tsx memory.source: a source the user
         switched to is remembered over the config-seeded
         fresh snapshot, so only a same-source fresh load
         replaces the shown files *)
      diff_source =
        (if
           fresh.Tui_screens.diff_files = []
           || old.Tui_screens.diff_source
              <> fresh.Tui_screens.diff_source
         then old.Tui_screens.diff_source
         else fresh.Tui_screens.diff_source);
      diff_source_detail =
        (if
           fresh.Tui_screens.diff_files = []
           || old.Tui_screens.diff_source
              <> fresh.Tui_screens.diff_source
         then old.Tui_screens.diff_source_detail
         else fresh.Tui_screens.diff_source_detail);
      diff_files =
        (if
           fresh.Tui_screens.diff_files = []
           || old.Tui_screens.diff_source
              <> fresh.Tui_screens.diff_source
         then old.Tui_screens.diff_files
         else fresh.Tui_screens.diff_files);
      diff_loading =
        fresh.Tui_screens.diff_loading
        && old.Tui_screens.diff_files = [];
      (* stats land on their own lane; a full refresh carries no
         stats scan and must not blank the landed poster *)
      stats_input =
        (match fresh.Tui_screens.stats_input with
         | Some _ as input -> input
         | None -> old.Tui_screens.stats_input);
      stats_lines =
        (if fresh.Tui_screens.stats_lines = [] then
           old.Tui_screens.stats_lines
         else fresh.Tui_screens.stats_lines);
      (* an install in flight / finished / failed in the dialog
         is not clobbered by the async check landing again *)
      update_state =
        (match old.Tui_screens.update_state with
         | Tui_screens.Update_installing _
         | Tui_screens.Update_installed
         | Tui_screens.Update_installed_version _
         | Tui_screens.Update_failed _ ->
             old.Tui_screens.update_state
         | _ -> fresh.Tui_screens.update_state);
    }
  in
  let state =
    let tui = Tui_app.tui state in
    let provider, model =
      if tui.Tui.model <> "" then (tui.Tui.provider, tui.Tui.model)
      else
        match data.default_model with
        | Some (provider, model) -> (provider, model)
        | None -> (tui.Tui.provider, tui.Tui.model)
    in
    match
      List.find_opt
        (fun (e : Tui_dialog.model_entry) ->
          e.provider_id = provider && e.model_id = model)
        data.models
    with
    | Some entry ->
        Tui_app.set_model_labels state ~provider ~model
          ~model_label:entry.Tui_dialog.name
          ~provider_label:entry.Tui_dialog.provider_name
          ~context_limit:
            (List.assoc_opt (provider ^ "/" ^ model) data.context_limits)
    | None -> state
  in
  let state =
    state
    |> fun s ->
    (* a stale/empty snapshot landing while the catalog is
       still loading never clobbers rows already shown
       (cached/free seed); the landed catalog replaces them *)
    Tui_app.set_models s
      (if data.models = [] && data.models_loading then s.Tui_app.models
       else data.models)
    |> fun s -> Tui_app.set_models_loading s data.models_loading
    |> fun s ->
    Tui_app.set_model_pref_lists s (fst data.model_pref_lists)
      (snd data.model_pref_lists)
    |> fun s ->
    Tui_app.set_provider_integrations s data.provider_integrations
    |> fun s -> Tui_app.set_agents s data.agents
    |> fun s -> Tui_app.set_primary_agents s data.primary_agents
    |> fun s -> Tui_app.set_agent_colors s data.agent_colors
    |> fun s ->
    Tui_app.set_preferred_models s ~agent_models:data.agent_models
      ~config_model:data.config_model
    |> fun s -> Tui_app.set_sessions s data.sessions
    |> fun s ->
    Tui_app.set_session_prefs s ~pinned:data.session_pinned
      ~tabs_enabled:data.session_tabs_enabled
    |> fun s -> Tui_app.set_candidates s data.candidates
    |> fun s -> Tui_app.set_commands s data.commands
    |> fun s -> Tui_app.set_themes s data.themes
    |> fun s -> Tui_app.set_screens s screens
    |> fun s -> Tui_app.set_usage_lines s data.usage_lines
    |> fun s -> Tui_app.set_usage_view s data.usage_view
    |> fun s ->
    (* frame/mod.rs follow_sidebar_setting: an external config
       edit landing in this refresh clears the toggle's layout
       override (and closes the explicit open), exactly as a
       settings-dialog change does *)
    let s, cleared =
      Tui_app.follow_sidebar_setting s data.settings_stored
    in
    if cleared then Tui_sidebar.save_layout_value "sidebar" Json.Null;
    Tui_app.set_settings_stored s data.settings_stored
    |> fun s -> Tui_app.set_integrations s data.integrations
    |> fun s -> Tui_app.set_mcp_servers s data.mcp_servers
    |> fun s -> Tui_app.set_plugin_failed s data.plugin_failed
    |> fun s -> Tui_app.set_skills s data.skills
    |> fun s -> Tui_app.set_debug_entries s data.debug_entries
    |> fun s -> Tui_app.set_goal s data.goal
    |> fun s ->
    Tui_app.set_context_catalog s ~context_limits:data.context_limits
      ~cache_support_models:data.cache_support
    |> fun s ->
    Tui_app.set_plugin_menu_items s (plugin_menu_items_of data)
    |> fun s ->
    (* catalog landing after first frame must also sync the
       current model's variant list, or ctrl+t stays a no-op
       while the palette already shows Switch model variant *)
    let tui = Tui_app.tui s in
    let variants =
      Option.value
        (List.assoc_opt (tui.Tui.provider ^ "/" ^ tui.Tui.model)
           data.model_variants)
        ~default:[]
    in
    Tui_app.set_variants
      { s with Tui_app.model_variants = data.model_variants }
      variants tui.Tui.variant
    |> fun s ->
    let tui = Tui_app.tui s in
    (* session tab follows the live session: draft becomes real
       once it has history, title tracks title generation *)
    let session = tui.Tui.session in
    let session_id = Session.id session in
    let has_history = Session.history session <> [] in
    let tabs =
      List.map
        (fun (tab : Tui_sidebar.tab) ->
          if tab.session_id <> session_id then tab
          else if has_history then
            {
              tab with
              Tui_sidebar.draft = false;
              title =
                (match session.Session.title with
                 | Some _ as title -> title
                 | None -> if tab.draft then None else tab.title);
            }
          else tab)
        s.Tui_app.tabs.Tui_sidebar.tabs
    in
    let tabs =
      if
        has_history
        && not
             (List.exists
                (fun (tab : Tui_sidebar.tab) ->
                  tab.session_id = session_id)
                tabs)
      then
        tabs
        @ [ Tui_sidebar.make_tab ?title:session.Session.title session_id ]
      else tabs
    in
    let tabs = Tui_sidebar.dedupe_tabs tabs in
    Tui_sidebar.save_stored_tabs
      ~scope:(tabs_scope_of data.settings_stored)
      ~directory:tui.Tui.directory tabs;
    let s =
      let tui = Tui_app.tui s in
      let tui =
        {
          tui with
          Tui.limit_label =
            limit_label_of_usage data.usage_view tui.Tui.provider
              tui.Tui.model;
        }
      in
      { s with Tui_app.live = { s.Tui_app.live with app = { s.Tui_app.live.app with tui } } }
    in
    {
      s with
      Tui_app.tabs = { s.Tui_app.tabs with Tui_sidebar.tabs };
      Tui_app.sidebar =
        sidebar_of ~sessions:data.sessions
      ~session_history:data.session_history
          ?context_limit:tui.Tui.context_limit
          ~context_limits:data.context_limits
          ~cache_support:data.cache_support ~usage_view:data.usage_view
          ~provider:tui.Tui.provider ~model:tui.Tui.model
          ~previous:s.Tui_app.sidebar ~mcp_servers:data.mcp_servers
          ~onboarding:(onboarding_of data) ~directory:tui.Tui.directory
          ~theme:tui.Tui.theme ~color_enabled:tui.Tui.color_enabled
          tui.Tui.session;
    }
  in
  let state =
    match state.Tui_app.panel with
    | Some (kind, _) -> Tui_app.open_panel state kind
    | None -> (
        (* reactive DialogModel/DialogIntegration: fresh model and
           integration snapshots rebuild the open dialog in place
           (ui/select.rs options_changed, see
           Tui_app.refresh_model_connect_dialog) *)
      match state.Tui_app.dialog with
      | Some (Tui_app.Palette, _) -> Tui_app.rebuild_palette_dialog state
      | Some (Tui_app.Models, _) | Some (Tui_app.Connect, _) ->
          Tui_app.refresh_model_connect_dialog state
      | _ -> (
          (* build_manage subscribes even though the accounts view
             replaced the connect list (dialog is None here) *)
          match state.Tui_app.connect_view with
          | Some (Tui_app.Connect_accounts _) ->
              Tui_app.refresh_model_connect_dialog state
          | _ -> state))
  in
  (* dialogs/update.rs draw(): a check landing under the open
     update dialog rebuilds the button row on its last button *)
  let state =
    {
      state with
      Tui_app.update_active =
        Tui_screens.update_active_on_change ~old_state:old_update_state
          ~new_state:screens.Tui_screens.update_state
          state.Tui_app.update_active;
    }
  in
  usage_alert_state state

(* --- terminal run loop --- *)

type hooks = {
  on_command : string -> bool;
  (* app.tsx service.restart / location.reload: async client
     calls; the wiring shows the info toast, runs these off the
     render path, then success/error toast + refresh. *)
  on_service_restart : unit -> (unit, string) result;
  on_location_reload : unit -> (unit, string) result;
  (* tab/session activation: receives the current state so the
     outgoing session can be persisted before the switch -- a
     fresh/new session lives only in state until its first turn
     lands in the store, and activating its tab used to find
     nothing and silently stay on the old session *)
  on_activate_session : Tui_app.state -> string -> Session.t option;
  (* command-palette.tsx remote session.get for an exact id the
     local snapshot misses *)
  on_session_lookup : string -> Tui_dialog.session_entry option;
  (* live session replaced (session.new/session.clear, tab or
     list activation, fork): host-side state keyed to the current
     session (usage, goal target, exit persist) must follow *)
  on_session_changed : Session.t -> unit;
  on_model_selected : string -> unit;
  on_agent_selected : string -> unit;
  on_theme_selected : string -> unit;
  on_shell : string -> (unit, string) result;
  on_connect_selected : Tui_app.state -> string -> Tui_app.state;
  on_connect_prompt_warning : Tui_app.state -> Tui_app.state;
  (* Connect executor: performs the action and returns the next
     state (attempt fed in, toast, dialog closed, model picker);
     on_connect_poll is the 500ms attempt poll tick, returning
     whether to keep waking. *)
  on_connect_action : Tui_app.state -> Tui_app.action -> Tui_app.state;
  on_connect_poll : Tui_app.state -> Tui_app.state * bool;
  (* (error, revert lookup): config.update rejection toasts and
     the stored value reverts (dialog-config.tsx) *)
  on_setting_changed :
    string ->
    Tui_dialogs.setting_value ->
    string option
    * (Tui_dialogs.setting -> Tui_dialogs.setting_value option) option;
  (* dialogs/mcp.rs toggle: the connect/disconnect call is
     async; [done] fires when it settles, with the error to
     toast (call.catch(toast.error)) or None. Until then the
     server stays in the loading set (Connecting …, toggle
     is a no-op). *)
  on_mcp_toggle : string -> (string option -> unit) -> unit;
  on_mcp_sign_in : Tui_app.state -> string -> string -> Tui_app.state;
  on_debug_copy : string -> bool;
  on_rename_submit : string -> string -> (unit, string) result;
  on_session_delete : string -> (unit, string) result;
  on_session_pin_toggle : string -> unit;
  on_session_all_projects : bool -> unit;
  on_secret_submit : string -> string -> (unit, string) result;
  on_secret_remove : string -> (unit, string) result;
  on_open_selected : Tui_screens.open_target -> Session.t option;
  (* dialog-open ctrl+n: create worktree, navigate home there *)
  on_open_new_worktree :
    string -> string option -> (Session.t, string) result;
  on_experiment_changed : string -> bool -> unit;
  (* PromptStash (prompt/stash.tsx): every operation re-reads under
     the flock and returns the retained list; selected/delete take
     the caller's current entries so removal matches the exact row
     by deep equality. reload is the watch poll: Some when another
     terminal changed the file. *)
  on_stash_push :
    Tui_input.history_entry -> Tui_screens.stash_entry list;
  on_stash_pop :
    unit -> Tui_input.history_entry option * Tui_screens.stash_entry list;
  on_stash_selected :
    string ->
    Tui_screens.stash_entry list ->
    Tui_input.history_entry option * Tui_screens.stash_entry list;
  on_stash_delete :
    string ->
    Tui_screens.stash_entry list ->
    Tui_screens.stash_entry list;
  on_stash_reload :
    Tui_screens.stash_entry list -> Tui_screens.stash_entry list option;
  on_stash_loaded : unit -> Tui_screens.stash_entry list;
  on_session_metadata : string -> Session.t option;
  (* reactive tab attention: fresh idle/viewed/outcome for the
     open tabs (data.session.get is event-fed in the original;
     here the idle tick re-reads the session rows, merging the
     cached copy with the fresh row so foreign completions and
     foreign session.view acks both land) *)
  on_tab_attention :
    string list -> (string * Session_view.attention) list;
  (* session.view acknowledgement (session-tabs.tsx): post the
     viewed watermark for the root session being read; Error
     drives the retry backoff *)
  on_session_view : Session.t -> int64 -> (unit, string) result;
  on_update_action : Tui_screens.update_action -> unit;
  (* component/migration-overlay.tsx status poll:
     experimental.migration.v1.status, transient = transport/5xx *)
  on_migration_status :
    unit ->
    [ `Status of Tui_screens.migration_status
    | `Transient of string
    | `Fatal of string ];
  on_workspace_delete : string -> unit;
  on_workspace_refresh : unit -> unit;
  (* DialogWorkspaces onSelect / ctrl+m: recovery and move go
     through session.move, ordinary Enter navigates to a session
     at the location; Ok session is switched to *)
  on_workspace_move :
    Tui_app.state ->
    [ `Select | `Move ] ->
    Worktree.selection ->
    (Session.t, string) result;
  (* prompt/index.tsx session.cd: move the session (or the home
     location) to the typed directory; Ok session is switched
     to, Error toasts "Failed to change directory" *)
  on_cd_directory : Tui_app.state -> string -> (Session.t, string) result;
  (* autocomplete destructive remove of a recent directory *)
  on_directory_recent_remove : string -> unit;
  (* dialog-fork/dialog-message effects: fork returns the new
     session plus restored prompt; revert returns the restored
     prompt once staged; copy writes the message text *)
  on_fork :
    Tui_app.state ->
    string option ->
    (Session.t * string option * Tui_input.history_entry option, string) result;
  on_revert :
    Tui_app.state ->
    bool ->
    string ->
    (string option * Tui_input.history_entry option, string) result;
  on_copy_message : Tui_app.state -> string -> bool;
  (* plugins.tsx toggle/update/check *)
  on_plugin_action :
    string -> (Tui_feature.plugin_entry list option, string) result;
  (* external TUI plugin keymap command dispatch: id -> input ->
     toast messages shown by the host run *)
  on_plugin_command :
    (Tui_plugin_js.dialog_request -> Json.t) ->
    (Tui_plugin_js.toast -> unit) ->
    string ->
    string option ->
    string ->
    Tui_plugin_js.toast list * Json.t option * Json.t option
    * string option * string option * string option
    * string option;
  (* toasts, theme request, layout request, mode request,
     permission-mode request ("prompt" | "autoaccept"),
     model-switch request ("providerID/modelID") *)
  on_permission_mode : string -> unit;
  (* generic plugin permission-mode request applied live *)
  on_plugin_panel_close : unit -> unit;
  (* slot re-render with the real panel-host input; returns
     fresh claim texts + focus/close/toggle events *)
  on_plugin_slots :
    Tui_plugin_js.slot_input ->
    (string * string * string) list * Tui_plugin_js.panel_event list;
  (* diff-viewer source switch: files + source detail *)
  on_diff_source :
    Tui_app.state -> string -> Tui_feature.diff_file list * string option;
  (* DiffBaseDialog onSelect: reload current source vs chosen base *)
  on_diff_base :
    Tui_app.state -> string -> Tui_feature.diff_file list * string option;
  (* Panel/dialog data is a startup snapshot in the original's
     reactive stores; the loop re-feeds it after a turn, a shell
     command, and whenever a panel/dialog opens. None keeps the
     snapshot (tests, static data). *)
  (* `Models: targeted model/connect snapshot (catalog ensure +
     model fields over the last snapshot); it must not run the
     full build (git diff/stats/skills scans), which held the
     first /models list fill for seconds -- in a repo with many
     untracked files, minutes -- while the dialog sat empty. *)
  on_refresh_data : [ `Full | `Models | `Diff | `Stats ] -> data option;
  (* lazy catalog (memory): the models.dev catalog decode is
     deferred past startup until first use; opening the model or
     connect dialog is such a use. The host marks the catalog
     wanted and the refresh that follows the dialog open decodes
     it off the render path. First prompt send ensures it in the
     transport instead. *)
  on_catalog_needed : unit -> unit;
  (* startup async loads (MCP connect, TUI plugin activation,
     update check) land after the first frame; idle tick polls *)
  on_startup_data : unit -> data option;
  (* setup-time ui.dialog requests queued by plugin hosts *)
  on_plugin_pending_dialogs :
    (Tui_plugin_js.dialog_request -> Json.t) ->
    bool * Tui_plugin_js.toast list;
  (* mid-turn prompt admission (steer/queue) into the session
     inbox, and delivery change / cancel *)
  (* turn settled (final assistant message in session): host
     persists immediately, not only at exit *)
  on_turn_settled : Session.t -> unit;
  (* cross-process ownership: persist + durable claim at turn
     start, release at settle; reload a session another process
     appended to; resume prompt for a stale claim (owner process
     died mid-turn: close terminal, crash) *)
  on_turn_started : Session.t -> unit;
  on_turn_released : Session.t -> unit;
  on_reload_session : string -> Session.t option;
  (* own-process background drain (idle /compact) activity:
     the idle loop watches the active -> inactive edge to
     reload the settled compaction at once (user 2026-12-31:
     sidebar history waited for the next turn) *)
  on_session_active : string -> bool;
  on_resume_prompt : Session.t -> string option;
  on_pending_admit : Tui_app.pending_prompt -> unit;
  on_pending_update :
    string -> string -> [ `Steer | `Queue | `Cancel ] -> unit;
  (* dialogs/automations/mod.rs: list fetch for a directory
     (rows or error, creatable) and pause/resume/run/delete;
     both async, [done] fires on settle (run executes inline
     server-side and can block) *)
  on_automations_fetch :
    string ->
    ((Tui_automations.row list, string) result * bool -> unit) ->
    unit;
  on_automation_action :
    string ->
    [ `Pause | `Resume | `Run | `Delete ] ->
    (Tui_automations.row option * string option -> unit) ->
    unit;
}

let default_hooks =
  {
    on_command = (fun _ -> true);
    on_service_restart = (fun () -> Ok ());
    on_location_reload = (fun () -> Ok ());
    on_activate_session = (fun _ _ -> None);
    on_session_lookup = (fun _ -> None);
    on_session_changed = (fun _ -> ());
    on_model_selected = (fun _ -> ());
    on_agent_selected = (fun _ -> ());
    on_theme_selected = (fun _ -> ());
    on_shell = (fun _ -> Ok ());
    on_connect_selected = (fun state _ -> state);
    on_connect_prompt_warning = (fun state -> state);
    on_connect_action = (fun state _ -> state);
    on_connect_poll = (fun state -> (state, false));
    on_setting_changed = (fun _ _ -> (None, None));
    on_mcp_toggle = (fun _ done_ -> done_ None);
    on_mcp_sign_in = (fun state _ _ -> state);
    on_debug_copy = (fun text -> Tui_effects.copy_to_clipboard text);
    on_rename_submit = (fun _ _ -> Ok ());
    on_session_delete = (fun _ -> Ok ());
    on_session_pin_toggle = (fun _ -> ());
    on_session_all_projects = (fun _ -> ());
    on_secret_submit = (fun _ _ -> Ok ());
    on_secret_remove = (fun _ -> Ok ());
    on_open_selected = (fun _ -> None);
    on_open_new_worktree = (fun _ _ -> Error "Worktrees unavailable");
    on_experiment_changed = (fun _ _ -> ());
    on_stash_push = (fun _ -> []);
    on_stash_pop = (fun () -> (None, []));
    on_stash_selected = (fun _ entries -> (None, entries));
    on_stash_delete = (fun _ entries -> entries);
    on_stash_reload = (fun _ -> None);
    on_stash_loaded = (fun () -> []);
    on_session_metadata = (fun _ -> None);
    on_tab_attention = (fun _ -> []);
    on_session_view =
      (fun session idle ->
        Session_view.apply_view session ~idle;
        Ok ());
    on_update_action = (fun _ -> ());
    on_migration_status = (fun () -> `Status Tui_screens.Migration_completed);
    on_workspace_delete = (fun _ -> ());
    on_workspace_refresh = (fun () -> ());
    on_workspace_move = (fun _ _ _ -> Error "Workspaces unavailable");
    on_cd_directory = (fun _ _ -> Error "Directory change unavailable");
    on_directory_recent_remove = (fun _ -> ());
    on_fork = (fun _ _ -> Error "Fork unavailable");
    on_revert = (fun _ _ _ -> Error "Revert unavailable");
    on_copy_message =
      (fun state message_id ->
        match Tui_app.message_by_id state message_id with
        | Some message ->
            Tui_effects.copy_to_clipboard
              (Tui_feature.message_copy_text message)
        | None -> false);
    on_plugin_action = (fun _ -> Ok None);
    on_plugin_command =
      (fun _ _ _ _ _ -> ([], None, None, None, None, None, None));
    on_permission_mode = (fun _ -> ());
    on_plugin_panel_close = (fun () -> ());
    on_plugin_slots = (fun _ -> ([], []));
    on_diff_source = (fun _ _ -> ([], None));
    on_diff_base = (fun _ _ -> ([], None));
    on_refresh_data = (fun _ -> None);
    on_catalog_needed = (fun () -> ());
    on_startup_data = (fun () -> None);
    on_plugin_pending_dialogs = (fun _ -> (false, []));
    on_turn_settled = (fun _ -> ());
    on_turn_started = (fun _ -> ());
    on_turn_released = (fun _ -> ());
    on_reload_session = (fun _ -> None);
    on_session_active = (fun _ -> false);
    on_resume_prompt = (fun _ -> None);
    on_pending_admit = (fun _ -> ());
    on_pending_update = (fun _ _ _ -> ());
    on_automations_fetch =
      (fun _ done_ -> done_ (Error "Automations unavailable", false));
    on_automation_action =
      (fun _ _ done_ -> done_ (None, Some "Automations unavailable"));
  }

(* Real hooks over a Tui_data.env: settings/experiments persist to
   the TUI config, stash reads/writes prompt-stash.jsonl, rename
   updates the store, open activates the stored session. *)
let hooks_of_env (env : Tui_data.env) =
  let config_path = Tui_data.tui_config_path env.paths in
  let config = ref (Tui_effects.load_config config_path) in
  Tui_app.apply_config_show_fps
    (match Tui_effects.get_path !config [ "debug"; "show_fps" ] with
     | Some (Json.Bool value) -> Some value
     | _ -> None);
  let stash_file = Tui_data.stash_path env.paths in
  let stash_watcher = Tui_data.stash_watcher_create ~path:stash_file in
  (* promptServer(client.url): the server origin a server file is
     recorded under, "" when there is none *)
  let prompt_server =
    Prompt_attach.prompt_server
      (match env.server_urls with [] -> None | url :: _ -> Some url)
  in
  let stash_entry_of_prompt (entry : Tui_screens.stash_entry) =
    match Prompt_attach.entry_of_json entry.prompt with
    | Some prompt -> prompt
    | None ->
        {
          Tui_input.text = entry.text;
          mode = Tui_input.Normal;
          pasted = [];
          mentions = [];
          files = [];
          raw = None;
        }
  in
  let stash_remove_by_id stash_id current =
    match
      List.find_opt
        (fun (entry : Tui_screens.stash_entry) -> entry.stash_id = stash_id)
        current
    with
    | Some target -> Tui_data.stash_remove_entry ~path:stash_file target
    | None ->
        (None, Tui_data.stash_remove ~path:stash_file stash_id)
  in
  {
    default_hooks with
    on_migration_status =
      (let cached_db = ref None in
       fun () ->
        (* experimental.migration.v1.status over the real database;
           a missing db is completed, sqlite contention while the
           migration fork writes is the transient 503 case. The
           store is opened once and reused across polls. *)
        let db_path = env.paths.db in
        if db_path = ":memory:" || not (Sys.file_exists db_path) then
          `Status Tui_screens.Migration_completed
        else
          let opened =
            match !cached_db with
            | Some db -> Ok db
            | None -> (
                match Sqlite_store.open_store ~schema:false db_path with
                | Ok db ->
                    cached_db := Some db;
                    Ok db
                | Error _ as error -> error)
          in
          match opened with
          | Error error -> `Transient (Sqlite_store.error_to_string error)
          | Ok db -> (
              match V1_migration.status db with
              | Ok status ->
                  if status = V1_migration.Completed then begin
                    Sqlite_store.close db;
                    cached_db := None
                  end;
                  `Status
                    (Tui_screens.migration_status_of_json
                       (V1_migration.status_to_json status))
              | Error error ->
                  `Transient (Sqlite_store.error_to_string error)));
    on_session_delete =
      (fun id ->
        match Session_store.remove env.store id with
        | Ok () ->
            save_pinned
              (List.filter (fun pinned -> pinned <> id) (load_pinned ()));
            Ok ()
        | Error (Session_store.Not_found id) ->
            Error ("Session not found: " ^ id));
    on_session_pin_toggle =
      (fun id ->
        let pinned = load_pinned () in
        save_pinned
          (if List.mem id pinned then
             List.filter (fun pinned -> pinned <> id) pinned
           else pinned @ [ id ]));
    on_session_all_projects = save_session_all_projects;
    on_turn_started =
      (fun session ->
        (* persist session + admitted user message and record
           the durable claim before the turn runs: another
           terminal switching here sees the active turn, and a
           dead owner leaves a resumable claim behind *)
        ignore (Session_store.put env.store session);
        match Option.bind env.deep Session_deep.db_of with
        | Some db ->
            ignore (Sqlite_store.save_session db session);
            ignore (Sqlite_store.claim_session db (Session.id session))
        | None -> ());
    on_turn_released =
      (fun session ->
        match Option.bind env.deep Session_deep.db_of with
        | Some db ->
            ignore
              (Sqlite_store.release_session_claim db (Session.id session))
        | None -> ());
    on_reload_session = (fun id -> Session_store.reload env.store id);
    on_session_active =
      (fun id ->
        match env.deep with
        | Some deep -> Session_deep.is_active deep id
        | None -> false);
    on_resume_prompt =
      (fun session ->
        let id = Session.id session in
        if Session_claim.foreign_active id then None
        else
          match Option.bind env.deep Session_deep.db_of with
          | None -> None
          | Some db -> (
              match Sqlite_store.session_claimed db id with
              | Ok true -> (
                  (* stale claim: the owning process died mid-turn
                     (terminal closed, crash). Resume from the
                     last user prompt; it is already in history,
                     so driving it does not duplicate it. A
                     completed assistant tail means the turn had
                     settled and only the release was lost. *)
                  (* our copy may predate the dead owner's last
                     turn; reload before judging the tail *)
                  let session =
                    Option.value (Session_store.reload env.store id)
                      ~default:session
                  in
                  let history = Session.history session in
                  let last_user =
                    List.rev history
                    |> List.find_opt (fun message ->
                           Message.type_name message = "user")
                  in
                  match (List.rev history, last_user) with
                  | Message.Assistant { time_completed = Some _; _ } :: _, _
                    ->
                      ignore (Sqlite_store.release_session_claim db id);
                      None
                  | _, Some user ->
                      ignore (Sqlite_store.count_session_resume db id);
                      Some (Message.text_of user)
                  | _ -> None)
              | _ -> None));
    on_activate_session =
      (fun state id ->
        (* persist the outgoing session first (it may exist only
           in state: initial session, /new draft), then load the
           target fresh from the store (another terminal may
           have appended turns); a target tab whose session
           never reached the store materializes as a fresh
           session under its id so the click always switches --
           unless another process is driving it, where
           materializing would overwrite its live history *)
        let current = (Tui_app.tui state).Tui.session in
        if Session.id current = id then Some current
        else begin
          ignore (Session_store.put env.store current);
          match Session_store.reload env.store id with
          | Some _ as found -> found
          | None ->
              if Session_claim.foreign_active id then None
              else
                let session =
                  Session.create
                    ~location:
                      { Session.directory = env.directory; workspaceID = None }
                    id
                in
                ignore (Session_store.put env.store session);
                Some session
        end);
    on_session_lookup =
      (fun id ->
        Option.map
          (session_entry_of ~directory:env.directory
             ?project_info:env.project_info)
          (Session_store.get_metadata env.store id));
    on_open_selected =
      (function
       | Tui_screens.Open_session id -> Session_store.get env.store id
       | Tui_screens.Open_project _ -> None);
    on_setting_changed =
      (fun id value ->
        match Tui_effects.find_setting id with
        | Some setting ->
            let next, error =
              Tui_effects.save_setting_result ~path:config_path !config
                setting value
            in
            config := next;
            ( error,
              if error = None then None
              else Some (Tui_effects.stored_lookup !config) )
        | None -> (None, None));
    (* context/theme.tsx set(): a confirmed /theme pick persists
       theme.name in cli.json (config.update), so the last theme
       chosen anywhere wins at startup -- including over a plugin
       theme (cxu writes the same entry). Preview moves and esc
       restore never reach this hook. save_setting re-reads the
       file, so external writes (cxu) are not clobbered. *)
    on_theme_selected =
      (fun name ->
        match
          List.find_opt
            (fun (setting : Tui_dialogs.setting) ->
              setting.path = [ "theme"; "name" ])
            Tui_dialogs.settings
        with
        | Some setting ->
            let next, _error =
              Tui_effects.save_setting_result ~path:config_path !config
                setting (Tui_dialogs.SString name)
            in
            config := next
        | None -> ());
    on_experiment_changed =
      (fun id next ->
        config := Tui_data.save_experiment ~path:config_path !config id next);
    on_stash_push =
      (fun entry ->
        (* persistablePrompt: media bytes become kept files, server
           files record their origin; mode rides explicitly *)
        let entry =
          Prompt_attach.persistable_entry ~server:prompt_server
            env.paths.state entry
        in
        let prompt =
          match Prompt_attach.entry_to_json entry with
          | Json.Object fields ->
              let fields =
                List.filter (fun (key, _) -> key <> "mode") fields
                @ List.filter_map
                    (fun key ->
                      if List.mem_assoc key fields then None
                      else Some (key, Json.Array []))
                    [ "files"; "agents"; "skills" ]
                @ [
                    ( "mode",
                      Json.String
                        (match entry.mode with
                         | Tui_input.Shell -> "shell"
                         | Tui_input.Normal -> "normal") );
                  ]
              in
              Json.Object fields
          | other -> other
        in
        Tui_data.stash_push_prompt ~path:stash_file
          ~now_ms:(Unix.gettimeofday () *. 1000.)
          prompt);
    on_stash_pop =
      (fun () ->
        let entry, entries = Tui_data.stash_pop ~path:stash_file in
        (Option.map stash_entry_of_prompt entry, entries));
    on_stash_selected =
      (fun stash_id current ->
        (* DialogStash onSelect removes the entry, then restores it;
           a row another terminal already took restores nothing *)
        let entry, entries = stash_remove_by_id stash_id current in
        (Option.map stash_entry_of_prompt entry, entries));
    on_stash_delete =
      (fun stash_id current ->
        snd (stash_remove_by_id stash_id current));
    on_stash_reload =
      (fun current -> Tui_data.stash_watch_poll stash_watcher ~current);
    on_stash_loaded = (fun () -> Tui_data.stash_loaded ~path:stash_file);
    on_session_metadata =
      (fun id -> Session_store.get_metadata env.store id);
    on_tab_attention =
      (fun ids ->
        List.filter_map
          (fun id ->
            let cached =
              Option.map Session_view.attention_of_session
                (Session_store.get_metadata env.store id)
            in
            let fresh =
              Option.map Session_view.attention_of_session
                (Session_store.fresh_metadata env.store id)
            in
            match (cached, fresh) with
            | Some cached, Some fresh ->
                Some (id, Session_view.merge_attention cached fresh)
            | Some attention, None | None, Some attention ->
                Some (id, attention)
            | None, None -> None)
          ids);
    on_session_view =
      (fun session idle ->
        Session_view.apply_view session ~idle;
        match
          (Option.bind env.deep Session_deep.db_of, session.time_viewed)
        with
        | Some db, Some viewed -> (
            match
              Sqlite_store.mark_session_viewed db (Session.id session)
                ~viewed
            with
            | Ok () -> Ok ()
            | Error _ -> Error "session.view persist failed")
        | _ -> Ok ());
    on_rename_submit =
      (fun session_id title ->
        match Session_store.get env.store session_id with
        | Some session ->
            (* an empty title is the regenerate request
               (title.generate); never store it as the title *)
            if title <> "" then begin
              session.title <- Some title;
              Session.touch session
            end;
            Ok ()
        | None -> Error ("Session not found: " ^ session_id));
    on_fork =
      (fun state before ->
        let session = (Tui_app.tui state).Tui.session in
        (* fork reads the server's history in the original: a
           foreign owner's appends land first; the live session
           may not be in the store yet *)
        let session =
          match Session_store.reload env.store (Session.id session) with
          | Some reloaded -> reloaded
          | None ->
              ignore (Session_store.put env.store session);
              session
        in
        let blob_dir = Filename.concat env.paths.data "blobs" in
        (* dialog-fork.tsx: the prompt is restored before the
           fork, allowMissing:false -- a gone blob rejects and
           no fork is made *)
        let missing =
          match before with
          | Some message_id -> (
              match Tui_app.message_by_id state message_id with
              | Some message ->
                  Prompt_attach.restored_media_missing ~blob_dir message
              | None -> [])
          | None -> []
        in
        match missing with
        | hash :: _ -> Error ("Media blob not found: " ^ hash)
        | [] ->
        let restored, entry =
          match before with
          | Some message_id -> (
              match Tui_app.message_by_id state message_id with
              | Some message ->
                  ( Tui_feature.restored_prompt_text message,
                    Prompt_attach.restored_prompt_entry ~blob_dir message )
              | None -> (None, None))
          | None -> (None, None)
        in
        let deep =
          Option.value env.deep ~default:(Session_deep.make_state ())
        in
        match
          Session_deep.fork deep env.store
            ~session_id:(Session.id session) ~before
            ~default_location:
              {
                Session_deep.directory = env.directory;
                workspace_id = None;
                project_id = Project_id.resolve env.directory;
                subpath = None;
              }
        with
        | Ok forked -> Ok (forked, restored, entry)
        | Error `Session_not_found -> Error "Session not found"
        | Error (`Fork (Session_deep.Fork_message_not_found id)) ->
            Error ("Message not found: " ^ id)
        | Error (`Fork Session_deep.Fork_empty) ->
            Error "Cannot fork an empty session");
    on_revert =
      (fun state files message_id ->
        let session = (Tui_app.tui state).Tui.session in
        let session =
          match Session_store.reload env.store (Session.id session) with
          | Some reloaded -> reloaded
          | None ->
              ignore (Session_store.put env.store session);
              session
        in
        let restored, entry =
          match Tui_app.message_by_id state message_id with
          | Some message ->
              ( Tui_feature.restored_prompt_text message,
                Prompt_attach.restored_prompt_entry
                  ~blob_dir:(Filename.concat env.paths.data "blobs")
                  message )
          | None -> (None, None)
        in
        let deep =
          Option.value env.deep ~default:(Session_deep.make_state ())
        in
        if env.deep = None then
          Session_deep.attach_snapshot deep
          (Snapshot.create ~directory:env.directory
             ~project_directory:env.directory
             ~data:(Platform.Paths.current ()).data
             ~project_id:(Project_id.resolve env.directory)
             ~vcs_git:(System_prompt.is_git_directory env.directory)
             ());
        match
          Session_deep.stage_revert deep env.store
            ~session_id:(Session.id session) ~message_id ~files ()
        with
        | Ok _ -> Ok (restored, entry)
        | Error Session_deep.Revert_busy -> Error "Session is busy"
        | Error (Session_deep.Revert_message_not_found id) ->
            Error ("Message not found: " ^ id));
    on_diff_source =
      (fun state mode ->
        if mode = "turn" then
          (* diffs/load.rs: session.diff of the shown session *)
          let session = (Tui_app.tui state).Tui.session in
          let deep =
            Option.value env.deep ~default:(Session_deep.make_state ())
          in
          if env.deep = None then
            Session_deep.attach_snapshot deep
              (Snapshot.create ~directory:env.directory
                 ~project_directory:env.directory
                 ~data:(Platform.Paths.current ()).data
                 ~project_id:(Project_id.resolve env.directory)
                 ~vcs_git:(System_prompt.is_git_directory env.directory)
                 ());
          Tui_data.turn_diff_files
            ~history:(Session.history session)
            ~active:
              (Session_deep.is_active deep (Session.id session)
              || Tui_app.is_running state)
            ~snapshot:(Session_deep.snapshot_of deep) ()
        else
          Tui_data.diff_files_of_source ~directory:env.directory ~mode
            ?base:state.screens.diff_base ());
    on_diff_base =
      (fun state base ->
        let mode = state.screens.diff_source in
        let mode =
          if mode = "branch" || mode = "committed" then mode else "branch"
        in
        Tui_data.diff_files_of_source ~directory:env.directory ~mode
          ~base ());
  }

(* Drop-in for Tui_live.run: same transport, same non-tty line
   mode, but the tty loop drives Tui_app (dialogs, sidebar, tabs,
   composer, input editing, themes) instead of the bare shell. *)
(* [initial_prompt] is (text, auto_submit) from Startup_target:
   the startup prompt fills the first composer; auto-submit fires
   once a model is selected and the composer still holds the exact
   text (home.tsx / session index.tsx startup effects), while a
   --continue that resolved to home leaves it unsent. *)
let rec run ?agent ?model ?provider ?variant ?directory ?color_enabled
    ?(auto = false) ?(data = empty_data) ?(hooks = default_hooks)
    ?initial_prompt ~transport session =
  Tui_app.set_pending_hooks ~admit:hooks.on_pending_admit
    ~update:hooks.on_pending_update;
  (* terminal settlement releases the durable claim;
     shutdown/crash never reaches it, preserving the claim for
     resume on next start *)
  Tui_app.set_claim_hooks ~started:hooks.on_turn_started
    ~settled:hooks.on_turn_released ~reload:hooks.on_reload_session;
  let directory =
    match directory with Some d -> d | None -> Sys.getcwd ()
  in
  if not (Unix.isatty Unix.stdin) then begin
    let state =
      ref
        (create_state ?agent ?model ?provider ?variant ?color_enabled
           ~auto ?initial_input:(Option.map fst initial_prompt) ~directory
           ~data session)
    in
    (match initial_prompt with
     | Some (text, true) ->
         let next, action = Tui_app.submit_prompt !state text in
         state := next;
         (match action with
          | Tui_app.Submit prompt ->
              let next, _ =
                Tui_app.drive ~on_settle:hooks.on_turn_settled ~transport
                  !state prompt
              in
              state := next
          | _ -> ())
     | _ -> ());
    let rec lines () =
      match input_line stdin with
      | exception End_of_file -> 0
      | line ->
          let text = String.trim line in
          if text = "" then lines ()
          else
            (* same admission as the tty loop: slash commands
               dispatch (session.clear/new switch the live
               session) and prompts are admitted to the CURRENT
               session, never the startup-captured one *)
            let next, action = Tui_app.submit_prompt !state text in
            state := next;
            match action with
            | Tui_app.Exit -> 0
            | Tui_app.Submit prompt ->
                let next, _ =
                  Tui_app.drive ~on_settle:hooks.on_turn_settled ~transport
                    !state prompt
                in
                state := next;
                lines ()
            | Tui_app.Activate_session session_id -> (
                (match hooks.on_activate_session !state session_id with
                 | Some session ->
                     state := Tui_app.switch_session !state session
                 | None ->
                     state :=
                       Tui_app.activation_failed !state session_id);
                lines ())
            | Tui_app.Command command ->
                if hooks.on_command command then lines () else 0
            | Tui_app.Cd_directory directory -> (
                match hooks.on_cd_directory !state directory with
                | Ok session ->
                    state := Tui_app.switch_session !state session;
                    lines ()
                | Error _ -> lines ())
            | Tui_app.Directory_recent_remove directory ->
                hooks.on_directory_recent_remove directory;
                lines ()
            | _ -> lines ()
    in
    lines ()
  end
  else begin
    (* renderer.console capture: seed the overlay with lines
       logged before mount, then feed live log entries into it
       instead of stderr (which would corrupt the frame) *)
    List.iter Tui_app.console_log (Logging.recent ());
    Logging.set_sink (Some Tui_app.console_log);
    Debug_log.log "tui run: creating term";
    let term = ref (Tui_notty.create_term ~mouse:data.screens.Tui_screens.mouse_enabled ()) in
    let width, height = Notty_unix.Term.size !term in
    Debug_log.logf "tui run: term size %dx%d stdin_tty=%b stdout_tty=%b"
      width height (Unix.isatty Unix.stdin) (Unix.isatty Unix.stdout);
    let state =
      ref
        (create_state ~width ~height ?agent ?model ?provider ?variant
           ?color_enabled ~auto
           ?initial_input:(Option.map fst initial_prompt) ~directory ~data
           session)
    in
    (* Full redraw on the frames where stale cells are most visible
       (placeholder replaced by typed text, submit entering the
       transcript, resize): notty diffing alone can leave ghost
       placeholder text on terminals that mishandle its sequences. *)
    let prev_input_empty = ref true in
    let prev_size = ref (width, height) in
    let frame_diff = Tui_notty.create_frame_diff () in
    let graphics_shown = ref false in
    (* Spinner animation runs on a 40ms ticker: the knight-rider
       blocks (ui/spinner.ts interval 40) advance every tick,
       braille frames (spinner-frames.ts 80ms) every other tick *)
    (* runs
       on a ticker thread while a turn drives synchronously, so
       the glyph keeps moving between stream events; draw is
       mutex-guarded against the drive thread's on_render.
       Streaming renders are throttled to ~60fps (opentui frame
       coalescing): at 100 tok/s a 30fps cap merged 3-4 tokens
       per frame and the typewriter effect read as chunky;
       frames cost ~0.1ms since the width-table fix, so 60fps
       keeps per-token growth visible without repaint churn.
       Forced draws always paint. *)
    let draw_mutex = Mutex.create () in
    let last_draw_at = ref 0. in
    let fps_ema = ref 0. in
    let last_stats_at = ref 0. in
    let write_blocked_until = ref 0. in
    (* Last state actually painted. The streaming ticker calls
       draw every 16ms and the idle loop on every animation
       wake; re-rendering an unchanged state (full transcript
       cache walk + notty frame) saturated slow machines
       (Cloud Shell) and starved input/stream threads through
       the runtime lock, reading as a freeze at low fps. An
       unchanged state paints nothing new: skip the render.
       The console overlay changes without a state change, so
       it bypasses; the fps label is quantized to 4Hz below,
       so it no longer forces a full re-render of an
       unchanged state at frame cadence (the overlay was
       measuring its own load: 40fps at 8ms on a long
       session, user 2026-12-29). Cleared when the frame
       diff is invalidated outside draw (terminal resume). *)
    let last_drawn_state : Tui_app.state option ref = ref None in
    (* Self-heal for diff desync: if the terminal cleared
       itself (web-terminal paste/SSE reconnect, resize the
       app never saw) prev_rows still claims the transcript
       is painted and only changed composer/sidebar rows
       repaint -- waterfall black, composer alive (user
       screenshot 2026-12-30). A full repaint every few
       seconds of drawing bounds that to seconds; the row
       diff makes the steady-state cost one frame. *)
    let last_full_repaint_at = ref 0. in
    (* Caller holds draw_mutex. [force] bypasses the 60fps stream
       throttle only; a full Term.refresh (whole-screen repaint)
       happens solely on the placeholder<->typed transition, not
       on every spinner tick. *)
    let draw_locked ?(force = false) () =
      (* Unfocused (mode 1004 reported focus-out): painting a
         hidden terminal only queues frames the terminal must
         chew through on refocus, which reads as lag after
         switching back -- every platform, web terminals worst.
         Skip paint until focus-in (which flags a full repaint)
         or a key/mouse/paste proves focus.  State still steps. *)
      if
        Tui_notty.terminal_focused_value () = Some false
        || Unix.gettimeofday () < !write_blocked_until
      then ()
      else begin
      if Tui_notty.take_focus_repaint () then begin
        Tui_notty.invalidate_frame frame_diff;
        last_drawn_state := None
      end;
      let now = Unix.gettimeofday () in
      if now -. !last_full_repaint_at >= 5. then begin
        last_full_repaint_at := now;
        Tui_notty.invalidate_frame frame_diff;
        last_drawn_state := None
      end;
      if
        (match !last_drawn_state with
         | Some drawn -> drawn == !state
         | None -> false)
        && not (Tui_app.console_is_open ())
        && not
             (Tui_app.debug_fps_is_enabled ()
             && now -. !last_stats_at >= 0.25)
      then ()
      else if (not force) && now -. !last_draw_at < 0.008 then ()
      else begin
      last_drawn_state := Some !state;
      let interval = now -. !last_draw_at in
      last_draw_at := now;
      let t0 = Unix.gettimeofday () in
      (* Row-diff frame in one synchronized write; Term.image is a
         whole-screen repaint whose per-row erase-to-EOL shows as
         ghost bands on VTE (native Ubuntu) and drags fps down at
         wide sizes, while Windows Terminal/WSL hides it. *)
      let size = (Tui_app.width !state, Tui_app.height !state) in
      let empty = !state.Tui_app.input.Tui_input.text = "" in
      if empty <> !prev_input_empty || size <> !prev_size then
        Tui_notty.invalidate_frame frame_diff;
      prev_input_empty := empty;
      prev_size := size;
      let t_img = Unix.gettimeofday () in
      let img = Tui_app.image_of_state !state in
      timing_log "frame.image" t_img;
      let t_diff = Unix.gettimeofday () in
      let out =
        Tui_notty.diff_frame_output
          ?cursor_style:(Tui_app.cursor_style_param !state)
          frame_diff ~width:(fst size) ~height:(snd size) img
          ~cursor:(Tui_app.cursor_of_state !state)
      in
      timing_log "frame.diff" t_diff;
      let t_write = Unix.gettimeofday () in
      let wrote = Tui_notty.write_frame out in
      timing_log "frame.write" t_write;
      if not wrote then begin
        (* truncated frame: prev_rows already committed to it, so
           force a full repaint of the same state next draw.
           Nonblocking stdout (WSL/ConPTY selection pause):
           back off 100ms instead of full-repaint churn against
           a full pipe; state keeps stepping meanwhile. *)
        Tui_notty.invalidate_frame frame_diff;
        last_drawn_state := None;
        write_blocked_until := Unix.gettimeofday () +. 0.1
      end;
      (* Kitty/Sixel image preview rides over the cell frame; the
         Kitty image is deleted when the preview closes. *)
      (match Tui_app.graphics_overlay !state with
      | Some escape ->
          output_string stdout escape;
          flush stdout;
          graphics_shown := true
      | None ->
          if !graphics_shown then begin
            output_string stdout
              (Tui_graphics.kitty_delete ~id:Tui_pixel.kitty_image_id);
            flush stdout;
            graphics_shown := false
          end);
      let frame_ms = (Unix.gettimeofday () -. t0) *. 1000. in
      timing_log
        (Printf.sprintf "frame.miss%d.dyn%d.bytes%d.wrote%b"
           !Tui_message.dbg_miss !Tui_message.dbg_dynamic
           (String.length out) wrote)
        t0;
      Tui_message.dbg_miss := 0;
      Tui_message.dbg_dynamic := 0;
      if frame_ms > 20. then begin
        let n, b, _ = Tui_message.cache_stats Tui_message.message_cache in
        timing_log
          (Printf.sprintf "%.3f draw miss=%d dyn=%d missb=%d cache=%d/%d" t0
             !Tui_message.dbg_miss !Tui_message.dbg_dynamic
             !Tui_message.dbg_miss_bytes n b)
          t0;
        Tui_message.dbg_miss := 0; Tui_message.dbg_dynamic := 0;
        Tui_message.dbg_miss_bytes := 0
      end;
      (* FPS overlay measures frame cadence while frames are
         being produced; an idle poll gap (500ms home-screen
         wait) is not a 2fps render rate and must not drag the
         average down -- frame_ms beside it is the render cost *)
      if interval > 0. && interval < 0.25 then begin
        let fps = 1. /. interval in
        fps_ema :=
          if !fps_ema = 0. then fps else (!fps_ema *. 0.8) +. (fps *. 0.2)
      end;
      if frame_ms > 30. then
        Debug_log.logf "slow input draw ms=%.0f" frame_ms;
      (* label quantized to 4Hz: a per-frame label change
         defeated the unchanged-state skip above *)
      if now -. !last_stats_at >= 0.25 then begin
        last_stats_at := now;
        Tui_app.set_frame_stats ~fps:!fps_ema ~frame_ms
      end
      end
      end
    in
    (* draw_mutex only: since upstream b43c007 the drive registry has
       its own leaf mutex, so the render path no longer takes the
       state lock (the old ABBA was ticker: state -> draw_mutex vs
       draw: draw_mutex -> state). Wrapping the whole render in the
       state lock would only serialize state updates behind a frame. *)
    let draw ?force () =
      Mutex.lock draw_mutex;
      Fun.protect
        ~finally:(fun () -> Mutex.unlock draw_mutex)
        (fun () -> draw_locked ?force ())
    in
    Debug_log.log "tui run: creating input reader";
    let reader = ref (Tui_notty.create_input_reader !term) in
    Debug_log.log "tui run: input reader ready";

    (* Drive ui endpoint (simulation/frontend): when OPENCODE_DRIVE
       is set the TUI also serves the ui websocket; actions inject
       terminal events into this loop, capture/state/snapshot read
       the live frame. *)
    let drive_queue : Tui_notty.term_event list ref = ref [] in
    let drive_mutex = Mutex.create () in
    let drive_consumed = ref false in
    let drive_active = ref false in
    let drive_enqueue events =
      Mutex.lock drive_mutex;
      drive_queue := !drive_queue @ events;
      Mutex.unlock drive_mutex;
      let deadline = Unix.gettimeofday () +. 10. in
      let rec wait () =
        Mutex.lock drive_mutex;
        let done_ = !drive_queue = [] && !drive_consumed in
        Mutex.unlock drive_mutex;
        if done_ || Unix.gettimeofday () > deadline then ()
        else begin
          Thread.delay 0.01;
          wait ()
        end
      in
      wait ();
      Mutex.lock drive_mutex;
      drive_consumed := false;
      Mutex.unlock drive_mutex
    in
    let drive_frame_lines () =
      Tui_app.render_lines ~color:true
        ~width:(Tui_app.width !state) ~height:(Tui_app.height !state)
        !state
    in
    let drive_spans line =
      (* ANSI SGR -> CapturedSpan {text, fg, bg, attributes, width} *)
      let fg = ref None and bg = ref None and attrs = ref [] in
      let spans = ref [] in
      let text = Buffer.create 64 in
      let flush () =
        if Buffer.length text > 0 then begin
          let value = Buffer.contents text in
          Buffer.clear text;
          spans :=
            Json.Object
              ([
                 ("text", Json.String value);
                 ( "attributes",
                   Json.Number (string_of_int (List.length !attrs)) );
                 ( "width",
                   Json.Number
                     (string_of_int (Tui_util.string_width value)) );
               ]
              @ (match !fg with
                 | Some value -> [ ("fg", Json.String value) ]
                 | None -> [])
              @
              match !bg with
              | Some value -> [ ("bg", Json.String value) ]
              | None -> [])
            :: !spans
        end
      in
      let i = ref 0 in
      let n = String.length line in
      while !i < n do
        if line.[!i] = '\027' && !i + 1 < n && line.[!i + 1] = '[' then begin
          flush ();
          let j = ref (!i + 2) in
          while !j < n && not (line.[!j] >= '@' && line.[!j] <= '~') do
            incr j
          done;
          if !j < n && line.[!j] = 'm' then begin
            let params =
              String.sub line (!i + 2) (!j - !i - 2)
              |> String.split_on_char ';'
              |> List.map (fun part ->
                     Option.value (int_of_string_opt part) ~default:0)
            in
            let rec apply = function
              | [] -> ()
              | 0 :: rest ->
                  fg := None;
                  bg := None;
                  attrs := [];
                  apply rest
              | 38 :: 2 :: r :: g :: b :: rest ->
                  fg :=
                    Some (Printf.sprintf "#%02x%02x%02x" r g b);
                  apply rest
              | 48 :: 2 :: r :: g :: b :: rest ->
                  bg :=
                    Some (Printf.sprintf "#%02x%02x%02x" r g b);
                  apply rest
              | code :: rest ->
                  attrs := code :: !attrs;
                  apply rest
            in
            apply params
          end;
          i := !j + 1
        end
        else begin
          Buffer.add_char text line.[!i];
          incr i
        end
      done;
      flush ();
      Json.Array (List.rev !spans)
    in
    let drive_state () =
      let width = Tui_app.width !state and height = Tui_app.height !state in
      let cursor = Tui_app.cursor_of_state !state in
      let editor =
        Json.Object
          [
            ("num", Json.Number "1");
            ("x", Json.Number "0");
            ( "y",
              Json.Number
                (string_of_int
                   (match cursor with Some (_, y) -> y | None -> height - 1))
            );
            ("width", Json.Number (string_of_int width));
            ("height", Json.Number "1");
            ("focusable", Json.Bool true);
            ("focused", Json.Bool true);
            ("clickable", Json.Bool true);
            ("editor", Json.Bool true);
          ]
      in
      Json.Object
        [
          ( "focused",
            Json.Object
              [
                ("renderable", Json.Number "1");
                ("editor", Json.Bool true);
              ] );
          ("elements", Json.Array [ editor ]);
        ]
    in
    let drive_harness : Drive_ui.harness =
      {
        capture =
          (fun () ->
            Json.Object
              [
                ("cols", Json.Number (string_of_int (Tui_app.width !state)));
                ( "rows",
                  Json.Number (string_of_int (Tui_app.height !state)) );
                ( "cursor",
                  Json.Array
                    (match Tui_app.cursor_of_state !state with
                    | Some (x, y) ->
                        [
                          Json.Number (string_of_int x);
                          Json.Number (string_of_int y);
                        ]
                    | None -> [ Json.Number "0"; Json.Number "0" ]) );
                ( "lines",
                  Json.Array (List.map drive_spans (drive_frame_lines ())) );
              ]);
        state = drive_state;
        snapshot =
          (fun () ->
            Json.Object
              [
                ("format", Json.String "opencode-ui-snapshot-v1");
                ( "nodes",
                  Json.Array
                    (if Tui_live.awaiting_permission !state.Tui_app.live
                     then
                       [
                         Json.Object
                           [
                             ("id", Json.String "session.permission");
                             ("element", Json.Number "2");
                             ("role", Json.String "dialog");
                             ( "label",
                               Json.String "Permission required" );
                             ("actions", Json.Array [ Json.String "click" ]);
                           ];
                       ]
                     else []) );
              ]);
        matches =
          (fun text ->
            List.exists
              (fun line ->
                let plain = Tui_util.strip_ansi line in
                let rec contains i =
                  i + String.length text <= String.length plain
                  && (String.sub plain i (String.length text) = text
                      || contains (i + 1))
                in
                text = "" || contains 0)
              (drive_frame_lines ()));
        execute =
          (fun method_ params ->
            let field name =
              match Json.find name params with
              | Some (Json.String value) -> value
              | _ -> ""
            in
            let int_field name =
              match Json.find name params with
              | Some (Json.Number raw) ->
                  Option.value (int_of_string_opt raw) ~default:0
              | _ -> 0
            in
            let key_events text =
              let events = ref [] in
              let i = ref 0 in
              while !i < String.length text do
                let codepoint, len = Tui_util.decode text !i in
                events :=
                  `Key (`Uchar (Uchar.of_int codepoint), []) :: !events;
                i := !i + len
              done;
              List.rev !events
            in
            let width = Tui_app.width !state
            and height = Tui_app.height !state in
            match method_ with
            | "ui.type" ->
                drive_enqueue (key_events (field "text"));
                Ok (drive_state ())
            | "ui.enter" ->
                drive_enqueue [ `Key (`Enter, []) ];
                Ok (drive_state ())
            | "ui.press" -> (
                let key = String.lowercase_ascii (field "key") in
                let event =
                  match key with
                  | "enter" | "return" -> Some (`Key (`Enter, []))
                  | "escape" | "esc" -> Some (`Key (`Escape, []))
                  | "tab" -> Some (`Key (`Tab, []))
                  | "backspace" -> Some (`Key (`Backspace, []))
                  | "up" -> Some (`Key (`Arrow `Up, []))
                  | "down" -> Some (`Key (`Arrow `Down, []))
                  | "left" -> Some (`Key (`Arrow `Left, []))
                  | "right" -> Some (`Key (`Arrow `Right, []))
                  | _ -> None
                in
                match event with
                | Some event ->
                    drive_enqueue [ event ];
                    Ok (drive_state ())
                | None ->
                    drive_enqueue (key_events (field "key"));
                    Ok (drive_state ()))
            | "ui.arrow" ->
                let direction =
                  match String.lowercase_ascii (field "direction") with
                  | "up" -> `Up
                  | "down" -> `Down
                  | "left" -> `Left
                  | _ -> `Right
                in
                drive_enqueue [ `Key (`Arrow direction, []) ];
                Ok (drive_state ())
            | "ui.resize" ->
                let cols = int_field "cols" and rows = int_field "rows" in
                if cols <= 0 || rows <= 0 then
                  Error "resize cols and rows must be positive integers"
                else begin
                  drive_enqueue [ `Resize (cols, rows) ];
                  Ok (drive_state ())
                end
            | "ui.mouse" ->
                let x = int_field "x" and y = int_field "y" in
                if x < 0 || y < 0 || x >= width || y >= height then
                  Error "mouse position must be within the terminal viewport"
                else begin
                  drive_enqueue
                    [
                      `Mouse (`Press `Left, (x, y), []);
                      `Mouse (`Release, (x, y), []);
                    ];
                  Ok (drive_state ())
                end
            | "ui.click" -> (
                match Json.find "target" params with
                | Some (Json.Number raw) when int_of_string_opt raw = Some 1 ->
                    let x = int_field "x" and y = int_field "y" in
                    if x < 0 || y < 0 || x >= width || y >= height then
                      Error "click position must be within the target element"
                    else begin
                      drive_enqueue
                        [
                          `Mouse (`Press `Left, (x, y), []);
                          `Mouse (`Release, (x, y), []);
                        ];
                      Ok (drive_state ())
                    end
                | Some (Json.String id) ->
                    Error
                      ("semantic click target is stale or unavailable: " ^ id)
                | Some (Json.Number raw) ->
                    Error ("click target is stale or unavailable: " ^ raw)
                | _ -> Error "click target is stale or unavailable: ")
            | "ui.focus" -> (
                match Json.find "target" params with
                | Some (Json.Number raw) when int_of_string_opt raw = Some 1 ->
                    Ok (drive_state ())
                | Some (Json.Number raw) ->
                    Error ("click target is stale or unavailable: " ^ raw)
                | _ -> Ok (drive_state ()))
            | other -> Error ("Unknown simulation method: " ^ other));
      }
    in
    (match Sys.getenv_opt "OPENCODE_DRIVE" with
    | Some value when value <> "" && value <> "0" -> (
        try
          let manifest =
            match Drive_manifest.resolve () with
            | Ok manifest -> manifest
            | Error _ -> failwith "drive manifest"
          in
          let server =
            Drive_ui.start ~endpoint:manifest.Drive_manifest.ui
              ~version:"2.6.6" drive_harness
          in
          drive_active := true;
          Printf.eprintf "opencode drive ui websocket: %s\n%!"
            (Drive_ui.url server)
        with _ -> ())
    | _ -> ());
    (* embedded terminal pane: pty registry + output buffer fed
       into the app VT screen on the loop tick *)
    let pty_registry = Pty.make_registry ~directory () in
    (* terminals-tab.tsx rows: foregroundProcess ?? title *)
    let running_terminal_entries () =
      Pty.list pty_registry
      |> List.filter (fun (i : Pty.info) -> i.status = "running")
      |> List.map (fun (i : Pty.info) ->
             ( i.id,
               Option.value
                 (Pty.foreground_process_of pty_registry i.id)
                 ~default:i.title ))
    in
    let pty_output = Buffer.create 8192 in
    let pty_current : string option ref = ref None in
    let pty_attachments : (string, Pty.attachment) Hashtbl.t =
      Hashtbl.create 4
    in
    (* OSC 7501 program status (context/program-status.ts +
       session-tabs.tsx): root summary + per-session records for
       tabs visited in this terminal. Done/error report unread
       results only under the terminal-results experiment. *)
    let program_visited : string list ref = ref [] in
    let program_sent : (string * Tui_program_status.record) list ref =
      ref []
    in
    let program_queried = ref false in
    let program_last_sync = ref 0. in
    (* sync runs on the idle loop and on the drive ticker (a turn
       drives synchronously, so working/blocked transitions would
       otherwise wait for settle) *)
    let program_mutex = Mutex.create () in
    let write_program records =
      if records <> [] then begin
        Mutex.lock draw_mutex;
        Fun.protect
          ~finally:(fun () -> Mutex.unlock draw_mutex)
          (fun () ->
            List.iter
              (fun record ->
                Tui_notty.write_stdout (Tui_program_status.encode record))
              records)
      end
    in
    (* app.tsx terminal title: the window title follows the route
       (home / session title) while terminal.title is on (default
       true); turning it off leaves the last title standing, as
       the original effect returns early. Sync rides the idle
       loop and the drive ticker (a generated title lands
       mid-turn); only a changed title is sent. *)
    let window_title_sent : string option ref = ref None in
    let write_window_title escape =
      Mutex.lock draw_mutex;
      Fun.protect
        ~finally:(fun () -> Mutex.unlock draw_mutex)
        (fun () ->
          if !window_title_sent <> Some escape then begin
            window_title_sent := Some escape;
            Tui_notty.write_stdout escape
          end)
    in
    let sync_window_title () =
      let st = !state in
      let enabled =
        match
          List.find_opt
            (fun (setting : Tui_dialogs.setting) ->
              setting.path = [ "terminal"; "title" ])
            Tui_dialogs.settings
        with
        | Some setting -> (
            match st.Tui_app.settings_stored setting with
            | Some (Tui_dialogs.SBool value) -> value
            | _ -> true)
        | None -> true
      in
      if enabled then
        write_window_title
          (Tui_screens.terminal_title_escape
             (Tui_screens.window_title
                (if Tui_app.is_home st then `Home
                 else
                   `Session (Tui_app.tui st).Tui.session.Session.title)))
    in
    (* util/renderer.ts destroyRenderer: the title clears on exit
       whatever terminal.title says *)
    let clear_window_title () =
      write_window_title (Tui_screens.terminal_title_escape "")
    in
    (* feature-plugins/system/notifications.ts over the poll:
       permission/question appearance and busy->idle transitions
       of the visited sessions become the plugin's events;
       attention.ts decides notification/sound by config+focus.
       The first snapshot only seeds (existing pending input at
       startup emits no event in the original). *)
    let attention_prev :
        (string * (Tui_program_status.kind option * bool)) list ref =
      ref []
    in
    let attention_seeded = ref false in
    let notifications_state = ref Tui_attention.notifications_empty in
    let attention_counter = ref 0 in
    let attention_config () =
      let config = (!state).Tui_app.screens.Tui_screens.attention in
      let stored path =
        match
          List.find_opt
            (fun (setting : Tui_dialogs.setting) -> setting.path = path)
            Tui_dialogs.settings
        with
        | Some setting -> (!state).Tui_app.settings_stored setting
        | None -> None
      in
      let config =
        match stored [ "attention"; "notifications" ] with
        | Some (Tui_dialogs.SBool value) ->
            { config with Tui_attention.notifications = value }
        | _ -> config
      in
      let config =
        match stored [ "attention"; "sound" ] with
        | Some (Tui_dialogs.SBool value) ->
            { config with Tui_attention.sound = value }
        | _ -> config
      in
      match stored [ "attention"; "volume" ] with
      | Some (Tui_dialogs.SNumber value) ->
          { config with Tui_attention.volume = value }
      | _ -> config
    in
    let sync_attention (statuses : Tui_program_status.session_status list) =
      let config = attention_config () in
      if config.Tui_attention.notifications || config.Tui_attention.sound
      then begin
        let session_of id =
          match hooks.on_session_metadata id with
          | Some session ->
              Some
                {
                  Tui_attention.title = session.Session.title;
                  parent_id = session.Session.parentID;
                }
          | None ->
              if id = Session.id (Tui_app.tui !state).Tui.session then
                let session = (Tui_app.tui !state).Tui.session in
                Some
                  {
                    Tui_attention.title = session.Session.title;
                    parent_id = session.Session.parentID;
                  }
              else None
        in
        let has_running_child id =
          List.exists
            (fun (status : Tui_program_status.session_status) ->
              status.busy && status.status_id <> id
              &&
              match session_of status.status_id with
              | Some info -> info.Tui_attention.parent_id = Some id
              | None -> false)
            statuses
        in
        let emit event =
          let next, emission =
            Tui_attention.notifications_step !notifications_state ~session_of
              ~has_running_child event
          in
          notifications_state := next;
          (* opencode.notifications deactivated: the tracker
             still steps, nothing is emitted *)
          if
            List.mem "opencode.notifications"
              (!state).Tui_app.plugin_disabled
          then ()
          else begin
          List.iter
            (fun request ->
              ignore
                (Tui_attention.notify ~config
                   ~focus:
                     (match Tui_notty.terminal_focused_value () with
                      | Some true -> Tui_attention.Focused
                      | Some false -> Tui_attention.Blurred
                      | None -> Tui_attention.Unknown)
                   ~trigger:(fun message title ->
                     Mutex.lock draw_mutex;
                     Fun.protect
                       ~finally:(fun () -> Mutex.unlock draw_mutex)
                       (fun () ->
                         Tui_attention.trigger_notification ~message ~title))
                   ~play:(fun name volume ->
                     Tui_attention.play_sound ~config name volume)
                   request))
            emission.Tui_attention.requests;
          match emission.Tui_attention.toast with
          | Some (title, message, _session_id) ->
              Tui_app.with_state_lock (fun () ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make ~title
                         ~variant:Tui_screens.Toast_error message))
          | None -> ()
          end
        in
        List.iter
          (fun (status : Tui_program_status.session_status) ->
            let id = status.status_id in
            let prev_attention, prev_busy =
              Option.value (List.assoc_opt id !attention_prev)
                ~default:(status.attention, status.busy)
            in
            if !attention_seeded then begin
              if prev_busy && not status.busy then begin
                (* execution.started clears terminal/errored *)
                emit (Tui_attention.Execution_started id);
                match status.outcome with
                | Some "failed" ->
                    let error_type, message =
                      let session =
                        if id = Session.id (Tui_app.tui !state).Tui.session
                        then Some (Tui_app.tui !state).Tui.session
                        else hooks.on_session_metadata id
                      in
                      match session with
                      | Some session -> (
                          match List.rev (Session.history session) with
                          | Message.Assistant { error = Some error; _ } :: _ ->
                              (error.Message.type_, error.Message.message)
                          | _ -> ("", "Session failed"))
                      | None -> ("", "Session failed")
                    in
                    emit
                      (Tui_attention.Execution_failed
                         { session_id = id; error_type; message })
                | Some "interrupted" ->
                    emit (Tui_attention.Execution_interrupted id)
                | _ -> emit (Tui_attention.Execution_succeeded id)
              end;
              (match (prev_attention, status.attention) with
               | Some Tui_program_status.Permission, Some Tui_program_status.Permission
               | Some Tui_program_status.Question, Some Tui_program_status.Question ->
                   ()
               | _, Some Tui_program_status.Permission ->
                   incr attention_counter;
                   emit
                     (Tui_attention.Permission_asked
                        {
                          id = id ^ ":permission:"
                               ^ string_of_int !attention_counter;
                          session_id = id;
                        })
               | _, Some Tui_program_status.Question ->
                   incr attention_counter;
                   emit
                     (Tui_attention.Form_created
                        {
                          id = id ^ ":form:" ^ string_of_int !attention_counter;
                          session_id = id;
                          title =
                            Option.value status.status_title ~default:"";
                        })
               | Some Tui_program_status.Permission, _ ->
                   notifications_state :=
                     {
                       !notifications_state with
                       Tui_attention.permissions =
                         List.filter
                           (fun item ->
                             not
                               (String.length item > String.length id
                               && String.sub item 0 (String.length id) = id))
                           !notifications_state.Tui_attention.permissions;
                     }
               | Some Tui_program_status.Question, _ ->
                   notifications_state :=
                     {
                       !notifications_state with
                       Tui_attention.forms =
                         List.filter
                           (fun item ->
                             not
                               (String.length item > String.length id
                               && String.sub item 0 (String.length id) = id))
                           !notifications_state.Tui_attention.forms;
                     }
               | None, None -> ())
            end)
          statuses;
        attention_seeded := true;
        attention_prev :=
          List.map
            (fun (status : Tui_program_status.session_status) ->
              (status.status_id, (status.attention, status.busy)))
            statuses
      end
    in
    (* component/startup-loading.tsx + migration-overlay.tsx +
       update-notification history, on the idle/drive cadence *)
    let startup_landings = ref 0 in
    let startup_started_at = Unix.gettimeofday () in
    (* service.restart in flight since (ms): app.tsx connection
       status reconnecting + client.restart = managed overlay *)
    let service_restart_since_ms : float option ref = ref None in
    let migration_failures = ref 0 in
    let migration_next_poll = ref 0. in
    let migration_done = ref false in
    let update_versions : string list option ref = ref None in
    (* epilogue.updatedVersion: set by a local install *)
    let epilogue_updated_version : string option ref = ref None in
    let update_notifications_path () =
      Filename.concat
        (Platform.Paths.current ()).state
        "latest/tui/update-notifications.json"
    in
    let load_update_versions () =
      match !update_versions with
      | Some versions -> versions
      | None ->
          let versions =
            match read_json_file (update_notifications_path ()) with
            | Some json -> Tui_screens.update_versions_of_json json
            | None -> []
          in
          update_versions := Some versions;
          versions
    in
    let persist_update_dismiss () =
      let st = !state in
      let notice =
        Tui_screens.update_notification_of_state
          ~remote:st.Tui_app.screens.Tui_screens.update_remote
          st.Tui_app.screens.Tui_screens.update_state
      in
      match notice with
      | None -> ()
      | Some notice ->
          let state' =
            Tui_screens.update_dismiss
              {
                Tui_screens.notification =
                  Some
                    {
                      Tui_screens.notice_kind = notice.Tui_feature.kind;
                      notice_version = notice.Tui_feature.version;
                      notice_source =
                        (if notice.Tui_feature.remote then `Server
                         else `Client);
                      notice_remote = notice.Tui_feature.remote;
                    };
                versions = load_update_versions ();
                epilogue_version = None;
              }
          in
          update_versions := Some state'.Tui_screens.versions;
          write_json_file (update_notifications_path ())
            (Tui_screens.update_versions_to_json state'.Tui_screens.versions)
    in
    let sync_status_overlays () =
      let now = Unix.gettimeofday () in
      let now_ms = now *. 1000. in
      let st = !state in
      (* startup-loading: ready once plugins landed (first
         startup snapshot). The session itself is resolved before
         the TUI enters, so waiting for the second (full) snapshot
         tied "Loading session…" to the whole build_data scan --
         git diff over many untracked files held it for 40s+ in a
         large repo while the session was already usable. A 15s
         cap covers a hung plugin load: the chip must never
         outlive startup. OPENCODE_FAST_BOOT skips it entirely. *)
      let fast_boot = Sys.getenv_opt "OPENCODE_FAST_BOOT" <> None in
      let ready =
        !startup_landings >= 1 || now -. startup_started_at >= 15.
      in
      let label =
        Tui_screens.startup_loading_label
          ~plugins_ready:(!startup_landings >= 1)
      in
      let loading =
        if fast_boot then Tui_screens.startup_loading_empty
        else
          Tui_screens.startup_loading_step st.Tui_app.startup_loading ~ready
            ~now_ms
      in
      (* migration-overlay: first poll after one interval *)
      let migration_progress = ref st.Tui_app.migration_progress in
      if not !migration_done then begin
        if !migration_next_poll = 0. then
          migration_next_poll :=
            now +. (float_of_int Tui_screens.migration_interval_ms /. 1000.)
        else if now >= !migration_next_poll then begin
          migration_next_poll :=
            now +. (float_of_int Tui_screens.migration_interval_ms /. 1000.);
          match
            Tui_screens.migration_poll_step ~failures:!migration_failures
              (hooks.on_migration_status ())
          with
          | Tui_screens.Migration_show progress ->
              migration_failures := 0;
              migration_progress := progress
          | Tui_screens.Migration_done ->
              migration_done := true;
              migration_progress := None
          | Tui_screens.Migration_retry failures ->
              migration_failures := failures
          | Tui_screens.Migration_failed message ->
              migration_done := true;
              migration_progress := None;
              Tui_app.with_state_lock (fun () ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~title:Tui_screens.migration_error_title
                         ~duration_ms:Tui_screens.migration_error_duration_ms
                         ~variant:Tui_screens.Toast_error message))
        end
      end;
      (* update-notification: a version dismissed in an earlier
         run never shows again *)
      let update_dismissed =
        if st.Tui_app.update_dismissed then true
        else
          match
            Tui_screens.update_notification_of_state
              ~remote:st.Tui_app.screens.Tui_screens.update_remote
              st.Tui_app.screens.Tui_screens.update_state
          with
          | None -> false
          | Some notice ->
              let versions = load_update_versions () in
              let source =
                if notice.Tui_feature.remote then "server" else "client"
              in
              List.mem (source ^ ":" ^ notice.Tui_feature.version) versions
              || ((not notice.Tui_feature.remote)
                 && List.mem notice.Tui_feature.version versions)
      in
      let reconnecting =
        match !service_restart_since_ms with
        | Some since_ms
          when Tui_screens.reconnecting_visible
                 ~status:Tui_screens.Reconnecting_status ~since_ms ~now_ms ->
            Some true
        | _ -> None
      in
      if
        loading <> st.Tui_app.startup_loading
        || ready <> st.Tui_app.startup_ready
        || label <> st.Tui_app.startup_label
        || !migration_progress <> st.Tui_app.migration_progress
        || update_dismissed <> st.Tui_app.update_dismissed
        || reconnecting <> st.Tui_app.reconnecting
      then
        Tui_app.with_state_lock (fun () ->
            state :=
              {
                !state with
                Tui_app.startup_loading = loading;
                startup_ready = ready;
                startup_label = label;
                migration_progress = !migration_progress;
                update_dismissed;
                reconnecting;
              })
    in
    let sync_program_status ?(force = false) () =
      Mutex.lock program_mutex;
      Fun.protect
        ~finally:(fun () -> Mutex.unlock program_mutex)
        (fun () ->
          let now = Unix.gettimeofday () in
          if force || now -. !program_last_sync >= 0.2 then begin
          program_last_sync := now;
          if not !program_queried then begin
            program_queried := true;
            Mutex.lock draw_mutex;
            Fun.protect
              ~finally:(fun () -> Mutex.unlock draw_mutex)
              (fun () -> Tui_notty.write_stdout Tui_program_status.query)
          end;
          let st = !state in
          let current = (Tui_app.tui st).Tui.session in
          let current_id = Session.id current in
          let viewed =
            if Tui_app.is_home st then None else Some current_id
          in
          let tab_ids =
            st.Tui_app.tabs.Tui_sidebar.tabs
            |> List.filter (fun (tab : Tui_sidebar.tab) -> not tab.draft)
            |> List.map (fun (tab : Tui_sidebar.tab) -> tab.session_id)
          in
          program_visited :=
            Tui_program_status.local_sessions
              ~tabs_enabled:st.Tui_app.session_tabs_enabled ~tab_ids
              ~viewed ~previous:!program_visited;
          let terminal_results =
            List.assoc_opt "terminal-results"
              st.Tui_app.screens.Tui_screens.experiments_config
            = Some true
          in
          let tabs_status =
            (Tui_app.tabs_with_status st st.Tui_app.tabs).Tui_sidebar.tabs
          in
          let statuses =
            List.map
              (fun id ->
                let tab =
                  List.find_opt
                    (fun (tab : Tui_sidebar.tab) -> tab.session_id = id)
                    tabs_status
                in
                let attention =
                  match tab with
                  | Some tab -> (
                      match tab.Tui_sidebar.attention with
                      | Some Tui_sidebar.Attention_permission ->
                          Some Tui_program_status.Permission
                      | Some Tui_sidebar.Attention_question ->
                          Some Tui_program_status.Question
                      | None -> None)
                  | None ->
                      if
                        st.Tui_app.permission_owner = Some id
                        && st.Tui_app.live.Tui_live.permission <> None
                      then Some Tui_program_status.Permission
                      else if
                        st.Tui_app.form_owner = Some id
                        && st.Tui_app.form_prompt <> None
                      then Some Tui_program_status.Question
                      else None
                in
                let busy =
                  (match tab with
                   | Some tab -> tab.Tui_sidebar.busy
                   | None -> false)
                  || (id = current_id && Tui_app.is_running st)
                  || Tui_app.drive_running id
                  || Session_claim.foreign_active id
                  || List.exists
                       (fun (entry : Tui_app.pending_prompt) ->
                         entry.pending_session_id = id)
                       st.Tui_app.queued
                in
                let tab_title =
                  Option.bind tab (fun tab -> tab.Tui_sidebar.title)
                in
                (* metadata only when a result/title needs it: the
                   common working/blocked path stays off the store *)
                let metadata =
                  if id = current_id then Some current
                  else if terminal_results || tab_title = None then
                    hooks.on_session_metadata id
                  else None
                in
                let title =
                  match
                    Option.bind metadata (fun session -> session.Session.title)
                  with
                  | Some _ as title -> title
                  | None -> (
                      match tab_title with
                      | Some _ as title -> title
                      | None ->
                          Option.map
                            (fun session ->
                              Printf.sprintf "%s session - %s"
                                (if (match session.Session.parentID with Some p -> p <> "" | None -> false) then
                                   "Child"
                                 else "New")
                                (Tui_data.flock_iso_of_ms
                                   (Int64.to_float session.Session.time_created)))
                            metadata)
                in
                let unread, outcome =
                  match List.assoc_opt id st.Tui_app.tab_attention with
                  | Some attention when id <> current_id ->
                      ( Session_view.unread attention,
                        attention.Session_view.outcome )
                  | _ -> (
                  match metadata with
                  | Some session ->
                      ( (match session.Session.time_idle with
                         | Some idle ->
                             session.Session.time_viewed = None
                             || Option.value session.Session.time_viewed
                                  ~default:0L
                                < idle
                         | None -> false),
                        session.Session.outcome )
                  | None -> (false, None))
                in
                let has_jobs =
                  Background_jobs.list id
                  |> List.exists (fun (job : Background_jobs.job) ->
                         job.status = Background_jobs.Running)
                  || Codemode_exec.running_jobs id <> []
                in
                {
                  Tui_program_status.status_id = id;
                  status_title = title;
                  attention;
                  busy;
                  unread;
                  outcome;
                  has_jobs;
                })
              !program_visited
          in
          (try sync_attention statuses with _ -> ());
          let pending =
            Tui_program_status.pending_of ~terminal_results
              ~focused:(Tui_notty.terminal_focused_value ())
              ~viewed statuses
          in
          let records = ref [] in
          program_sent :=
            Tui_program_status.sync ~sent:!program_sent pending
              (fun record ->
                records := record :: !records;
                true);
          write_program (List.rev !records)
        end)
    in
    (* reactive other-tab unread: poll the open tabs' session
       rows on the idle/drive cadence (throttled; the original
       is event-fed, this bounds the badge lag to one tick) *)
    let tab_attention_last = ref 0. in
    let sync_tab_attention () =
      let now = Unix.gettimeofday () in
      if now -. !tab_attention_last >= 0.5 then begin
        tab_attention_last := now;
        let st = !state in
        let ids =
          st.Tui_app.tabs.Tui_sidebar.tabs
          |> List.filter (fun (tab : Tui_sidebar.tab) -> not tab.draft)
          |> List.map (fun (tab : Tui_sidebar.tab) -> tab.session_id)
        in
        if ids <> [] then begin
          let updates = hooks.on_tab_attention ids in
          if updates <> [] then
            Tui_app.with_state_lock (fun () ->
                state := Tui_app.apply_tab_attention !state updates)
        end
      end
    in
    (* session.view acknowledgement (session-tabs.tsx): the
       viewed watermark is server-global, so ack even with tabs
       disabled. Rides the same idle/drive cadence as program
       status; the state machine records the watermark before
       posting and retries failures with backoff. *)
    let view_ack = ref Session_view.ack_empty in
    let sync_session_view () =
      let st = !state in
      if not (Tui_app.is_home st) then begin
        let current = (Tui_app.tui st).Tui.session in
        (* ack the root: background subagent completions wake the
           parent, whose idle transition carries the signal *)
        let rec root depth (session : Session.t) =
          match session.parentID with
          | Some parent when depth < 16 -> (
              match hooks.on_session_metadata parent with
              | Some parent_session -> root (depth + 1) parent_session
              | None -> session)
          | _ -> session
        in
        let session = root 0 current in
        let now = Unix.gettimeofday () in
        let next, post =
          Session_view.ack_due !view_ack ~now
            ~focused:(Tui_notty.terminal_focused_value () = Some true)
            ~session_id:(Session.id session) ~idle:session.time_idle
            ~viewed:session.time_viewed
        in
        view_ack := next;
        match post with
        | None -> ()
        | Some idle -> (
            match hooks.on_session_view session idle with
            | Ok () -> view_ack := Session_view.ack_succeeded !view_ack
            | Error _ ->
                view_ack :=
                  Session_view.ack_failed !view_ack ~now
                    ~session_id:(Session.id session) ~idle)
      end
    in
    let clear_program_status () =
      if !program_queried then begin
        let records = ref [] in
        program_sent :=
          Tui_program_status.clear_root ~sent:!program_sent
            (fun record ->
              records := record :: !records;
              true);
        write_program (List.rev !records)
      end
    in
    let cleaned = ref false in
    let crash_restart : Session.t option ref = ref None in
    let cleanup () =
      if not !cleaned then begin
        cleaned := true;
        (* clear the OSC 7501 root before releasing the terminal *)
        (try clear_program_status () with _ -> ());
        (try clear_window_title () with _ -> ());
        Logging.set_sink None;
        Form_present.presenter := None;
        Tui_notty.release_input_reader !reader;
        Pty.shutdown pty_registry;
        Tui_notty.release_term !term
      end
    in
    (* External editor suspend/resume: release only the terminal
       + input reader, never the pty registry; resume recreates
       both and forces a full repaint, so input (CR submit, kitty
       keys, SIGWINCH) works after the editor exits. The old path
       suspended through [cleanup], permanently killing the
       reader/pty and refreshing a released term. *)
    (* component/error-component.tsx: a render/loop crash keeps
       the terminal and shows the crash screen (copy report /
       restart / quit) instead of dying with a bare stack. *)
    let crash_screen exn backtrace =
      let message =
        match exn with
        | Failure message -> message
        | Invalid_argument message -> message
        | _ -> Printexc.to_string exn
      in
      let version =
        let version = (!state).Tui_app.screens.Tui_screens.highlights_version in
        if version = "" then Build_version.ui_version else version
      in
      let issue_url =
        Tui_screens.crash_issue_url ~message
          ~stack:(Tui_screens.crash_stack backtrace) ~version
          ~os:
            (Tui_screens.describe_os
               ~platform:
                 (match Platform.os with
                  | Platform.Darwin -> "darwin"
                  | Platform.Windows -> "win32"
                  | Platform.Linux -> "linux"
                  | Platform.Cygwin -> "cygwin"
                  | Platform.Other_unix -> "unix")
               ~release:(Platform.uname_field 2)
               ~arch:Platform.arch
               ~processor_identifier:(Sys.getenv_opt "PROCESSOR_IDENTIFIER"))
          ~terminal:(Tui_screens.describe_terminal ~env:Sys.getenv_opt)
      in
      let selected = ref 0 in
      let copy_state = ref Tui_screens.Crash_idle in
      let scroll = ref 0 in
      let paint () =
        let width, height = Notty_unix.Term.size !term in
        let lines =
          Tui_screens.crash_lines ~width ~height ~message ~stack:backtrace
            ~version ~selected:!selected ~copy_state:!copy_state
            ~scroll:!scroll
        in
        (* a crash mid synchronized frame leaves ?2026h
           pending and the terminal holds this paint too:
           close sync output before painting raw *)
        Tui_notty.write_stdout
          ("\027[?2026l\027[2J\027[H" ^ String.concat "\r\n" lines)
      in
      let rec wait () =
        paint ();
        match Tui_notty.reader_event !reader !term with
        | None | Some `End -> `Quit
        | Some (`Resize _) -> wait ()
        | Some event -> (
            let key =
              match event with
              | #Notty.Unescape.event as event ->
                  Tui_app.event_key_string event
              | _ -> None
            in
            match key with
            | None -> wait ()
            | Some key ->
                let ctrl, name =
                  if key = "ctrl+c" then (true, "c") else (false, key)
                in
                let action =
                  Tui_screens.crash_key ~selected:!selected ~ctrl name
                in
                let action =
                  match action with
                  | Tui_screens.Crash_activate ->
                      Tui_screens.crash_activate !selected
                  | action -> action
                in
                (match action with
                 | Tui_screens.Crash_quit -> `Quit
                 | Tui_screens.Crash_restart -> `Restart
                 | Tui_screens.Crash_copy ->
                     copy_state :=
                       (if Tui_effects.copy_to_clipboard issue_url then
                          Tui_screens.Crash_copied
                        else Tui_screens.Crash_copy_failed);
                     wait ()
                 | Tui_screens.Crash_move next ->
                     selected := next;
                     wait ()
                 | Tui_screens.Crash_scroll delta ->
                     scroll := max 0 (!scroll + delta);
                     wait ()
                 | Tui_screens.Crash_scroll_page delta ->
                     let _, height = Notty_unix.Term.size !term in
                     scroll := max 0 (!scroll + (delta * height));
                     wait ()
                 | Tui_screens.Crash_scroll_home ->
                     scroll := 0;
                     wait ()
                 | Tui_screens.Crash_scroll_end ->
                     scroll := max_int;
                     wait ()
                 | Tui_screens.Crash_activate | Tui_screens.Crash_none ->
                     wait ()))
      in
      wait ()
    in
    let suspend_term () =
      Tui_notty.release_input_reader !reader;
      Tui_notty.release_term !term
    in
    let resume_term () =
      term := Tui_notty.create_term ~mouse:(!state).Tui_app.screens.Tui_screens.mouse_enabled ();
      reader := Tui_notty.create_input_reader !term;
      prev_input_empty := not (!state.Tui_app.input.Tui_input.text = "");
      Tui_notty.invalidate_frame frame_diff;
      last_drawn_state := None;
      last_draw_at := 0.;
      (* the terminal was released for the editor: re-query and
         re-report program status from scratch *)
      program_sent := [];
      program_queried := false;
      program_last_sync := 0.;
      (* suspending cleared the title and the other program may
         have set its own: send ours again on the next sync *)
      window_title_sent := None
    in
    (* GoalDialog pause/resume/clear via session.command;
       failure toast Failed to update the goal. Shared by the
       idle loop, the busy pending-action path and ask/form
       navigation: every surface that can show the dialog must
       execute the command, never drop it. *)
    let execute_goal_command text =
      (match !Tui_app.goal_command_hook with
       | Some hook -> (
           match
             hook
               ~session_id:(Session.id (Tui_app.tui !state).Tui.session)
               ~text ~files:[] ~mentions:[] ~delivery:`Steer
           with
           | Ok _ -> ()
           | Error message ->
               state :=
                 Tui_app.show_toast !state
                   (Tui_screens.toast_make
                      ~title:"Failed to update the goal"
                      ~variant:Tui_screens.Toast_error message))
       | None -> ());
      match hooks.on_refresh_data `Full with
      | Some data -> state := refresh_data !state data
      | None -> ()
    in
    (* The shared action executor is defined just before the idle
       loop (it needs drive/refresh/connect polling/plugin dialog);
       the busy pending path, permission ask and form navigation
       below call it through this ref. It is assigned before the
       loop starts, and drive/ask/form only run from the loop, so
       the placeholder is never observed. Actions that must wait
       for idle (external editor) queue here. *)
    let execute_action_ref :
        (idle:bool -> Tui_app.action -> bool) ref =
      ref (fun ~idle:_ _ -> true)
    in
    let idle_action_queue : Tui_app.action list ref = ref [] in
    (* a plugin panel dispatch running on its own thread
       while a turn streams (mid-turn /swarm): one at a time,
       the dialog presenter owns terminal input meanwhile *)
    let plugin_command_busy = ref false in
    (* check-and-set must be atomic: execute_action is reached
       from the drive poller, the permission/form presenters and
       the idle loop on different threads; two spawns would run
       two panel dispatches and the first finisher would clear
       the flag under the second. *)
    let plugin_command_mutex = Mutex.create () in
    let plugin_command_try_acquire () =
      Mutex.lock plugin_command_mutex;
      let acquired = not !plugin_command_busy in
      if acquired then plugin_command_busy := true;
      Mutex.unlock plugin_command_mutex;
      acquired
    in
    let plugin_command_release () =
      Mutex.lock plugin_command_mutex;
      plugin_command_busy := false;
      Mutex.unlock plugin_command_mutex
    in
    let plugin_command_running () =
      Mutex.lock plugin_command_mutex;
      let running = !plugin_command_busy in
      Mutex.unlock plugin_command_mutex;
      running
    in
    (* bracketed paste CRLF split across reads/batches: a CR
       already landed as newline, the LF half is dropped.
       Shared by the idle loop and the mid-turn drive poller:
       a paste can start in one and end in the other when the
       turn settles mid-paste. *)
    let paste_prev_cr = ref false in
    (* Unbracketed paste: terminals that never send ESC[200~
       (or lost ?2004) deliver a paste as a flood of plain key
       events. Stepping those one by one -- insert copies the
       composer string, a frame renders every 128 keys, Enter
       submits each line -- froze the UI for minutes on a
       40KB paste (measured 77s, user black screen 3min).
       A run of >=32 plain text/tab/newline keys already
       queued when the loop wakes is a paste, not typing:
       collect it whole and land it through the bracketed
       paste path (folded chip, no per-line submit). Shorter
       runs step as ordinary keys in order. *)
    let burst_text_of_event event =
      if Tui_notty.is_return event then Some "\n"
      else if Tui_notty.is_newline event then Some "\n"
      else
        match event with
        | `Key (`Tab, mods)
          when not (Tui_notty.has_mod mods `Ctrl)
               && not (Tui_notty.has_mod mods `Meta)
               && not (Tui_notty.has_mod mods `Shift) ->
            Some "\t"
        | _ -> Tui_notty.text_of_event event
    in
    let collect_burst first =
      match burst_text_of_event first with
      | None -> `Events ([ first ], None)
      | Some _ ->
          let events = ref [ first ] in
          let buf = Buffer.create 4096 in
          let prev_cr = ref false in
          let add event =
            if Tui_notty.is_return event then begin
              Buffer.add_char buf '\n';
              prev_cr := true
            end
            else if Tui_notty.is_newline event then begin
              if not !prev_cr then Buffer.add_char buf '\n';
              prev_cr := false
            end
            else begin
              prev_cr := false;
              match burst_text_of_event event with
              | Some text -> Buffer.add_string buf text
              | None -> ()
            end
          in
          add first;
          let other = ref None in
          let rec drain () =
            if Buffer.length buf >= 4_000_000 then ()
            else
              match Tui_notty.reader_event ~timeout:0. !reader !term with
              | Some event when burst_text_of_event event <> None ->
                  events := event :: !events;
                  add event;
                  drain ()
              | Some event -> other := Some event
              | None -> ()
          in
          drain ();
          if Buffer.length buf >= 32 then
            `Burst (Buffer.contents buf, !other)
          else `Events (List.rev !events, !other)
    in
    let drive prompt =
      (* mid-turn terminal events step the drive state itself:
         typing, queueing, dialogs and tab clicks survive stream
         renders; surface-moving actions are deferred by
         Tui_app.drive and applied below once the turn settles *)
      (* tui.* external events (schema/tui-event.ts) land
         mid-turn too: apply the whole mailbox at once, hand
         the drive one action per poll and stash the rest for
         the following polls (50ms cadence). *)
      let tui_event_actions : Tui_app.action list ref = ref [] in
      let poll_event drive_state =
        if !tui_event_actions = [] && Tui_app.tui_events_pending ()
        then begin
          let next, actions = Tui_app.apply_tui_events drive_state in
          Mutex.lock draw_mutex;
          state := next;
          Mutex.unlock draw_mutex;
          tui_event_actions := actions;
          match actions with
          | action :: rest ->
              tui_event_actions := rest;
              (next, action)
          | [] -> (next, Tui_app.Continue)
        end
        else
          match !tui_event_actions with
          | action :: rest ->
              tui_event_actions := rest;
              (drive_state, action)
          | [] ->
              if Tui_notty.reader_pending !reader then begin
                (* Bounded read, never next_event: reader_pending
                   also fires for bytes the decoder consumes
                   without an event (mode 1004 focus in/out CSI
                   I/O, caps replies). A blocking read then waits
                   for the next key while holding the state lock
                   (poll_locked), so stream renders queue behind
                   it and the turn stops consuming deltas until a
                   keypress -- backgrounding the terminal froze
                   the turn for as long as it stayed unfocused
                   (user 2026-12-29, since ?1004 was enabled in
                   0.1.187). No event within the slice = Continue;
                   the poller re-checks in 50ms. *)
                match
                  Tui_notty.reader_event ~timeout:0.01 !reader !term
                with
                | None -> (drive_state, Tui_app.Continue)
                | Some first ->
                    (* Batch like the idle loop (user 2026-12-30:
                       idle paste fast, paste while the model runs
                       froze minutes). The poller cadence is 50ms
                       and this used to step ONE event per poll:
                       a 40-line / 3.2KB bracketed paste needed
                       ~160s of polls, one ticker frame per char.
                       Drain everything already queued in this
                       poll instead: bracketed paste whole (literal
                       text accumulates in one chunk, landed via
                       append_paste_chunk, no frame between chars),
                       plain keys while the action stays Continue
                       (unbracketed paste / key repeat), bounded by
                       a time slice so a key flood cannot hold the
                       state lock against stream renders/spinner
                       for long -- the rest lands next poll. A
                       non-Continue action (submit, interrupt,
                       paste end, ...) stops the batch and is the
                       one returned, so no action is swallowed;
                       events behind it stay queued in order. *)
                    let current = ref drive_state in
                    let result = ref Tui_app.Continue in
                    let paste_chunk = Buffer.create 4096 in
                    let flush_paste_chunk () =
                      if Buffer.length paste_chunk > 0 then begin
                        let text = Buffer.contents paste_chunk in
                        Buffer.clear paste_chunk;
                        current :=
                          Tui_app.append_paste_chunk !current text
                      end
                    in
                    let step event =
                      let pasting_now =
                        !current.Tui_app.live.Tui_live.app
                          .Tui_notty.pasting
                      in
                      let paste_text =
                        if not pasting_now then begin
                          paste_prev_cr := false;
                          None
                        end
                        else if Tui_notty.is_return event then begin
                          paste_prev_cr := true;
                          Some "\n"
                        end
                        else if Tui_notty.is_newline event then
                          if !paste_prev_cr then begin
                            paste_prev_cr := false;
                            Some ""
                          end
                          else Some "\n"
                        else begin
                          paste_prev_cr := false;
                          Tui_notty.text_of_event event
                        end
                      in
                      match paste_text with
                      | Some text ->
                          Buffer.add_string paste_chunk text;
                          Tui_app.Continue
                      | None ->
                          flush_paste_chunk ();
                          let next, action =
                            Tui_app.step_term_event !current event
                          in
                          current := next;
                          action
                    in
                    let deadline = Unix.gettimeofday () +. 0.025 in
                    let rec drain event plain_left =
                      let action = step event in
                      result := action;
                      let pasting =
                        !current.Tui_app.live.Tui_live.app
                          .Tui_notty.pasting
                      in
                      match action with
                      | Tui_app.Continue
                        when pasting
                             || (match event with
                                 | `Key _ -> plain_left > 0
                                 | _ -> false) -> (
                          (* plain-key slice check every 64 keys:
                             gettimeofday per key is noise, but the
                             check itself must not become the cost *)
                          let plain_left =
                            if pasting then plain_left
                            else plain_left - 1
                          in
                          if
                            (not pasting)
                            && plain_left mod 64 = 0
                            && Unix.gettimeofday () > deadline
                          then ()
                          else if !pre_events <> [] then begin
                            let queued = List.hd !pre_events in
                            pre_events := List.tl !pre_events;
                            drain queued plain_left
                          end
                          else
                            match
                              Tui_notty.reader_event ~timeout:0.
                                !reader !term
                            with
                            | Some (`Key _ as queued) ->
                                drain queued plain_left
                            | Some (`Paste `End as queued)
                              when pasting ->
                                drain queued plain_left
                            | Some (`Paste `Start as queued)
                              when not pasting ->
                                drain queued plain_left
                            | Some other ->
                                (* mouse/resize/end behind the
                                   batch: step it in order and
                                   return its action rather than
                                   stashing it for a later poll *)
                                result := step other
                            | None -> ())
                      | _ -> ()
                    and pre_events = ref [] in
                    (* unbracketed-paste burst mid-turn: same
                       coalescing as the idle loop, lands whole
                       through the paste path, no per-line
                       steer submits, no frame per char *)
                    if
                      !current.Tui_app.live.Tui_live.app
                        .Tui_notty.pasting
                    then drain first 8192
                    else
                      (match collect_burst first with
                       | `Burst (text, other) ->
                           ignore (step (`Paste `Start));
                           current :=
                             Tui_app.append_paste_chunk !current
                               text;
                           result := step (`Paste `End);
                           (match other with
                            | Some other ->
                                let action = step other in
                                if action <> Tui_app.Continue then
                                  result := action
                            | None -> ())
                       | `Events (events, other) ->
                           (match events with
                            | [] -> ()
                            | head :: rest ->
                                pre_events :=
                                  rest
                                  @ (match other with
                                     | Some other -> [ other ]
                                     | None -> []);
                                drain head 8192));
                    flush_paste_chunk ();
                    Mutex.lock draw_mutex;
                    state := !current;
                    Mutex.unlock draw_mutex;
                    (!current, !result)
              end
              else (drive_state, Tui_app.Continue)
      in
      let on_pending_action action pending_state =
        state := pending_state;
        ignore (!execute_action_ref ~idle:false action);
        !state
      in
      (* Permission footer: the transport blocks in [ask] while
         the footer is up; drive terminal events here until the
         user replies (once/always/reject), exactly as the
         original replaces the prompt footer with the blocker. *)
      let ask (request : Permission.request) =
        (* Own the terminal like the form/plugin presenters:
           without this the drive poller kept reading events
           alongside this loop, and a mid-turn panel spawned
           from here (sidebar click / slash) presented its
           dialog on another thread while this loop also read
           keys -- Esc and answers split between them. The
           panel thread now waits in begin_terminal_ask until
           the permission is answered. *)
        Tui_app.begin_terminal_ask ();
        Fun.protect ~finally:Tui_app.end_terminal_ask (fun () ->
        (* pending per session like the form: tab switches and
           dialogs stay live while the ask blocks, switching
           away hides the footer and returning re-shows it;
           view/setting actions execute, submits park as steer
           for their session's drive *)
        state :=
          Tui_app.set_permission_owner !state (Some request.session_id);
        let rec wait () =
          (* no frame per pasted char: the paste lands whole at
             Paste End, which repaints (same freeze class as the
             drive poller, user 2026-12-30) *)
          if
            not
              (!state).Tui_app.live.Tui_live.app.Tui_notty.pasting
          then draw ~force:true ();
          (* Bounded slice so a focus-in (consumed by the
             decoder, no event) still repaints the footer on
             refocus instead of waiting for a keypress. *)
          match
            Tui_notty.reader_event ~timeout:0.25 !reader !term
          with
          | None -> wait ()
          | Some event ->
          (* step under the state lock like the main loop and the
             drive poller: an unlocked read-modify-write here
             raced the poller/ticker and could resurrect the
             composer text a submit had just cleared, sending
             the same prompt twice *)
          let action =
            Tui_app.with_state_lock (fun () ->
                let next, action =
                  Tui_app.step_term_event !state event
                in
                state := next;
                action)
          in
          match action with
          | Tui_app.Permission_reply reply ->
              state := Tui_app.set_permission_owner !state None;
              (reply.Mini_service.decision, reply.Mini_service.message)
          | Tui_app.Submit text ->
              state := Tui_app.queue_submitted !state text;
              wait ()
          | action ->
              ignore (!execute_action_ref ~idle:false action);
              wait ()
        in
        wait ())
      in
      let animating = ref true in
      let ticker =
        Thread.create
          (fun () ->
            (* Renderer cadence is 125fps while streaming (8ms ticker +
               8ms draw throttle; user 2026-12-29 asked to unlock
               the ~60fps cap, cxu Electron runs 161fps on the
               same display): token-driven on_render draws alone
               cap the visible rate at the token rate (~20fps)
               and the throttle drops frames with no trailing
               paint. Unchanged states still skip the render, so
               idle does not spin. The ticker paints the latest
               state every 8ms
               (frame coalescing); the spinner animation still
               steps on its 40ms interval (ui/spinner.ts), gated
               by elapsed time so glyph speed is unchanged. *)
            let last_slot_poll_at = ref 0. in
            let last_usage_at = ref 0. in
            (* OpenRouter price auto-refresh (user
               2026-12-31): once, a couple of seconds after
               the ticker (first frame) starts, background-
               check cache age; stale (>24h/missing) fetches
               on its own thread, failure silent + backoff.
               Never blocks the first frame. *)
            let price_refresh_checked = ref false in
            let ticker_started_at = Unix.gettimeofday () in
            while !animating do
              (* Sleep to the next 40ms animation boundary (capped
                 at the 8ms stream-paint cadence): a flat 16ms
                 poll quantized the 40ms knight-rider step to
                 48-50ms, so the YOYO visibly limped even idle.
                 The frame itself is wall-clock derived
                 (Tui_live.animation_frame), so a late wake
                 catches up instead of slow-motioning. *)
              let now = Unix.gettimeofday () in
              let to_boundary =
                0.04 -. mod_float now 0.04 +. 0.001
              in
              Thread.delay (min 0.008 to_boundary);
              if !animating then begin
                (* tick+draw atomically under the draw mutex: an
                   unlocked tick could overwrite a fresher stream
                   state with tick(stale), freezing the spinner
                   and dropping tokens until the next event *)
                Tui_app.with_state_lock (fun () ->
                    Mutex.lock draw_mutex;
                    Fun.protect
                      ~finally:(fun () -> Mutex.unlock draw_mutex)
                      (fun () ->
                        state := Tui_app.apply_goal_changed !state;
                        state := Tui_app.apply_btw_results !state;
                        (* usage refresh walks the whole history;
                           at 60fps under the draw lock it starved
                           the spinner on long transcripts. The
                           numbers only need 4Hz. *)
                        let now = Unix.gettimeofday () in
                        if now -. !last_usage_at >= 0.25 then begin
                          last_usage_at := now;
                          state := refresh_sidebar_usage !state data
                        end;
                        state := Tui_app.tick !state;
                        draw_locked ~force:true ()));
                if
                  (not !price_refresh_checked)
                  && Unix.gettimeofday () -. ticker_started_at >= 2.
                then begin
                  price_refresh_checked := true;
                  ignore (Token_price.maybe_auto_refresh ())
                end;
                (try sync_tab_attention () with _ -> ());
                (try sync_program_status () with _ -> ());
                (try sync_status_overlays () with _ -> ());
                (try sync_session_view () with _ -> ());
                (try sync_window_title () with _ -> ());
                (* Plugin slots refresh on the idle tick only, so
                   during a stream the swarm footer spinner and
                   sidebar counts froze at their pre-turn frame.
                   Poll here throttled (125ms while the spinner
                   shows, else 1s), outside the state/draw locks;
                   a plugin with a panel dispatch in flight serves
                   cached texts via try-lock, never blocking. *)
                let now = Unix.gettimeofday () in
                let spinner_showing =
                  List.exists
                    (fun (_, path, text) ->
                      path = "prompt.footer.indicator"
                      &&
                      let needle = "swarm " in
                      let rec contains i =
                        i + String.length needle
                        <= String.length text
                        && (String.sub text i (String.length needle)
                            = needle
                            || contains (i + 1))
                      in
                      contains 0)
                    (!state).Tui_app.screens
                      .Tui_screens.plugin_slot_texts
                in
                if
                  now -. !last_slot_poll_at
                  >= (if spinner_showing then 0.125 else 1.0)
                then begin
                  last_slot_poll_at := now;
                  try
                    let input = Tui_app.plugin_slot_input !state in
                    let texts, events = hooks.on_plugin_slots input in
                    if
                      texts
                      <> (!state).Tui_app.screens
                           .Tui_screens.plugin_slot_texts
                      || events <> []
                    then
                      Tui_app.with_state_lock (fun () ->
                          (* the poll can take a plugin round-trip
                             per host; a session switch landing
                             meanwhile (tab click, panel
                             open-session) must not be overwritten
                             with the previous session's slot
                             texts (swarm workers of the old
                             coordinator). Panel events are not
                             session-scoped and still apply; the
                             next poll re-renders texts. *)
                          let texts =
                            if
                              (Tui_app.tui !state).Tui.session
                                .Session.id
                              = input.Tui_plugin_js.session_id
                            then texts
                            else
                              (!state).Tui_app.screens
                                .Tui_screens.plugin_slot_texts
                          in
                          state :=
                            Tui_app.apply_plugin_slots !state texts
                              events)
                  with _ -> ()
                end
              end
            done)
          ()
      in
      Fun.protect
        ~finally:(fun () ->
          animating := false;
          Thread.join ticker)
        (fun () ->
          let rec drive_loop prompt =
            let next, result =
              Tui_app.drive ~shared_state:state
                ~on_render:(fun _ -> draw ())
                ~ask ~poll_event ~on_pending_action
                ~on_settle:hooks.on_turn_settled ~transport !state
                prompt
            in
            state := next;
            (* a submit parked during an ask for the now-current
               session (no drive of its own) starts here *)
            let current_id =
              Session.id (Tui_app.tui !state).Tui.session
            in
            if Tui_app.drive_running current_id then ()
            else
              match
                Tui_app.dequeue
                  ~hold_queue:
                    (match result with Error _ -> true | Ok () -> false)
                  !state
              with
              | next, Tui_app.Submit text ->
                  state := next;
                  drive_loop text
              | next, _ -> state := next
          in
          drive_loop prompt)
    in
    (* Connect attempt polling: while the executor reports an
       attempt in flight, wake every 500ms (OAuthAuto /
       CommandPending poll interval) even without terminal input. *)
    let connect_polling = ref false in
    (* service.restart / location.reload in flight: (success
       message, result slot) landed on idle ticks *)
    let async_command_mutex = Mutex.create () in
    let async_commands :
        (string * (unit, string) result option ref) list ref =
      ref []
    in
    (* MCP toggle calls in flight: (server, error slot) landed
       on idle ticks, like async_commands *)
    let mcp_toggle_mutex = Mutex.create () in
    let mcp_toggles : (string * string option option ref) list ref =
      ref []
    in
    (* rename submits in flight: error slots landed on idle
       ticks, like mcp_toggles. The persist queues behind the
       store/persist mutexes (swarm workers settling), so it must
       not run on the TUI loop; the title already shows
       optimistically (Tui_app.rename_optimistic). *)
    let rename_mutex = Mutex.create () in
    let rename_results : (string option option ref) list ref =
      ref []
    in
    (* automations fetch/action calls in flight, landed on idle
       ticks like mcp_toggles *)
    let automations_mutex = Mutex.create () in
    let automations_fetches :
        ((Tui_automations.row list, string) result * bool) option ref
        list ref =
      ref []
    in
    let automations_actions :
        (string
        * (Tui_automations.row option * string option) option ref)
        list ref =
      ref []
    in
    let start_automations_fetch directory =
      let slot = ref None in
      Mutex.lock automations_mutex;
      automations_fetches := !automations_fetches @ [ slot ];
      Mutex.unlock automations_mutex;
      hooks.on_automations_fetch directory (fun result ->
          slot := Some result)
    in
    let run_async_command ?(managed = false) ~info ~success action =
      state :=
        Tui_app.show_toast !state
          (Tui_screens.toast_make ~variant:Tui_screens.Toast_info
             ~duration_ms:30000 info);
      draw ~force:true ();
      let slot = ref None in
      Mutex.lock async_command_mutex;
      async_commands := !async_commands @ [ (success, slot) ];
      Mutex.unlock async_command_mutex;
      if managed then
        service_restart_since_ms := Some (Unix.gettimeofday () *. 1000.);
      ignore
        (Thread.create
           (fun () ->
             slot :=
               Some
                 (try action ()
                  with e -> Error (Printexc.to_string e));
             if managed then service_restart_since_ms := None)
           ())
    in
    (* Data refresh runs off the render path: building the full
       snapshot (git diff/branches, catalog projections, plugin
       hooks) took hundreds of ms synchronously before the first
       paint of every dialog/panel a slash command opened. The
       dialog paints with the data already in state, the refresh
       lands on an idle tick like the original's reactive stores.
       Requests coalesce: one build in flight, one rerun queued. *)
    let plugin_theme_previous : string option ref = ref None in
    let refresh_mutex = Mutex.create () in
    let refresh_running = ref false in
    let refresh_queued = ref false in
    let refresh_pending : data option ref = ref None in
    (* Models lane: opening /models or /connect must not queue
       behind a full build (startup git diff over many untracked
       files ran for minutes; the dialog sat on "No items
       available" and keys starved). It runs its own thread and
       lands through the same pending slot; built_at ordering
       below drops whichever snapshot is staler. *)
    let models_refresh_running = ref false in
    let models_refresh_queued = ref false in
    let applied_built_at = ref 0. in
    let apply_data data =
      if data.built_at >= !applied_built_at then begin
        applied_built_at := data.built_at;
        Tui_app.with_state_lock (fun () ->
            state := refresh_data !state data)
      end
    in
    (* command-palette.tsx matched resource result slot *)
    let palette_lookup_slot :
        (string * Tui_dialog.session_entry option) option ref =
      ref None
    in
    let last_discover_refresh = ref 0. in
    let apply_palette_lookup () =
      match !palette_lookup_slot with
      | Some (id, entry) ->
          palette_lookup_slot := None;
          Tui_app.with_state_lock (fun () ->
              state := Tui_app.apply_palette_lookup !state id entry)
      | None -> ()
    in
    (* diff source/base load slot: the git scan runs off-thread
       behind "Loading diff…" (Esc closes the panel meanwhile);
       a generation counter drops stale loads when the user
       switches source again or closes and reopens *)
    let diff_load_generation = ref 0 in
    let diff_load_slot :
        (int * Tui_feature.diff_file list * string option) option ref =
      ref None
    in
    let apply_diff_load () =
      match !diff_load_slot with
      | Some (generation, files, detail) ->
          diff_load_slot := None;
          if generation = !diff_load_generation then
            Tui_app.with_state_lock (fun () ->
                let panel_open =
                  match !state.Tui_app.panel with
                  | Some (Tui_app.Diff, _) -> true
                  | _ -> false
                in
                state :=
                  {
                    !state with
                    Tui_app.screens =
                      {
                        !state.Tui_app.screens with
                        Tui_screens.diff_files = files;
                        diff_source_detail = detail;
                        diff_loading = false;
                      };
                  };
                (* viewer.rs loaded() reset only while the viewer
                   is still open; a load landing after Esc just
                   feeds the next open *)
                if panel_open then begin
                  state := Tui_app.diff_reset_loaded !state;
                  state := Tui_app.open_panel !state Tui_app.Diff
                end)
      | None -> ()
    in
    (* session-link.ts data.session.sync: render queues unknown
       mentioned ids; drain them into one lookup thread (sync
       dedupes in-flight/finished in the label resolver), a miss
       marks the id missing so it stays a plain ID. *)
    let session_link_slot :
        (string * Tui_dialog.session_entry option) list option ref =
      ref None
    in
    let apply_session_link_sync () =
      (match !session_link_slot with
       | Some results ->
           session_link_slot := None;
           Tui_app.with_state_lock (fun () ->
               state := Tui_app.apply_session_link_sync !state results)
       | None -> ());
      let queue = !(!state.Tui_app.session_link_queue) in
      if queue <> [] then begin
        !state.Tui_app.session_link_queue := [];
        let ids =
          List.filter
            (fun id ->
              not (List.mem id !state.Tui_app.session_link_inflight))
            queue
        in
        if ids <> [] then begin
          Tui_app.with_state_lock (fun () ->
              state :=
                {
                  !state with
                  Tui_app.session_link_inflight =
                    ids @ !state.Tui_app.session_link_inflight;
                });
          ignore
            (Thread.create
               (fun () ->
                 session_link_slot :=
                   Some
                     (List.map
                        (fun id ->
                          ( id,
                            try hooks.on_session_lookup id
                            with _ -> None ))
                        ids))
               ())
        end
      end
    in
    (* Targeted lanes (models/diff/stats): opening those panels
       must not queue behind a full build (startup git diff over
       many untracked files ran for minutes; /diff and /stats sat
       empty and keys starved). Each lane runs its own thread,
       computes only its panel's data over the last snapshot, and
       lands through the same pending slot; built_at ordering
       drops whichever snapshot is staler. *)
    let diff_refresh_running = ref false in
    let diff_refresh_queued = ref false in
    let stats_refresh_running = ref false in
    let stats_refresh_queued = ref false in
    let rec refresh_lane kind label running queued () =
      Mutex.lock refresh_mutex;
      if !running then begin
        queued := true;
        Mutex.unlock refresh_mutex
      end
      else begin
        running := true;
        Mutex.unlock refresh_mutex;
        ignore
          (Thread.create
             (fun () ->
               let started = Unix.gettimeofday () in
               let data =
                 try hooks.on_refresh_data kind with _ -> None
               in
               timing_log label started;
               Mutex.lock refresh_mutex;
               (match data with
                | Some data -> (
                    match !refresh_pending with
                    | Some pending when pending.built_at > data.built_at ->
                        ()
                    | _ -> refresh_pending := Some data)
                | None -> ());
               running := false;
               let rerun = !queued in
               queued := false;
               Mutex.unlock refresh_mutex;
               if rerun then refresh_lane kind label running queued ())
             ())
      end
    in
    let refresh_models () =
      refresh_lane `Models "refresh.models" models_refresh_running
        models_refresh_queued ()
    in
    let refresh_diff () =
      refresh_lane `Diff "refresh.diff" diff_refresh_running
        diff_refresh_queued ()
    in
    let refresh_stats () =
      refresh_lane `Stats "refresh.stats" stats_refresh_running
        stats_refresh_queued ()
    in
    let refresh () =
      (* an open diff/stats panel stays current across a turn:
         the full build no longer carries their scans *)
      (match !state.Tui_app.panel with
       | Some (Tui_app.Diff, _) -> refresh_diff ()
       | Some (Tui_app.Stats, _) -> refresh_stats ()
       | _ -> ());
      refresh_lane `Full "refresh" refresh_running refresh_queued ()
    in
    let refresh_busy () =
      Mutex.lock refresh_mutex;
      let busy =
        !refresh_running || !models_refresh_running
        || !diff_refresh_running || !stats_refresh_running
        || !refresh_pending <> None
      in
      Mutex.unlock refresh_mutex;
      busy
    in
    let apply_pending_refresh () =
      Mutex.lock refresh_mutex;
      let data = !refresh_pending in
      refresh_pending := None;
      Mutex.unlock refresh_mutex;
      match data with Some data -> apply_data data | None -> ()
    in
    let apply_async_commands () =
      Mutex.lock async_command_mutex;
      let pending = !async_commands in
      let done_, waiting =
        List.partition (fun (_, slot) -> !slot <> None) pending
      in
      async_commands := waiting;
      Mutex.unlock async_command_mutex;
      List.iter
        (fun (success, slot) ->
          match !slot with
          | Some (Ok ()) ->
              Tui_app.with_state_lock (fun () ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~variant:Tui_screens.Toast_success success));
              refresh ()
          | Some (Error message) ->
              Tui_app.with_state_lock (fun () ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_error message))
          | None -> ())
        done_
    in
    (* dialogs/mcp.rs toggle finally: clear the loading mark,
       toast a failed call, and re-feed statuses *)
    let apply_mcp_toggles () =
      Mutex.lock mcp_toggle_mutex;
      let pending = !mcp_toggles in
      let done_, waiting =
        List.partition (fun (_, slot) -> !slot <> None) pending
      in
      mcp_toggles := waiting;
      Mutex.unlock mcp_toggle_mutex;
      List.iter
        (fun (name, slot) ->
          match !slot with
          | Some error ->
              Tui_app.with_state_lock (fun () ->
                  state := Tui_app.mcp_settled !state name;
                  match error with
                  | Some message ->
                      state :=
                        Tui_app.show_toast !state
                          (Tui_screens.toast_error message)
                  | None -> ());
              refresh ()
          | None -> ())
        done_
    in
    (* bare /rename generation lands on the title thread with no
       TUI event; watch the current session title on idle ticks
       and refresh the snapshot (sidebar/list) when it changes *)
    let title_seen : (string * string option) option ref = ref None in
    let apply_title_change () =
      let session = (Tui_app.tui !state).Tui.session in
      let current = (session.Session.id, session.Session.title) in
      match !title_seen with
      | Some previous when previous = current -> ()
      | Some (id, _) when id = fst current ->
          title_seen := Some current;
          refresh ()
      | _ -> title_seen := Some current
    in
    let apply_rename_results () =
      Mutex.lock rename_mutex;
      let pending = !rename_results in
      let done_, waiting =
        List.partition (fun slot -> !slot <> None) pending
      in
      rename_results := waiting;
      Mutex.unlock rename_mutex;
      List.iter
        (fun slot ->
          match !slot with
          | Some (Some message) ->
              Tui_app.with_state_lock (fun () ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~variant:Tui_screens.Toast_error
                         ~duration_ms:5000
                         (Tui_dialogs.rename_error message)));
              refresh ()
          | Some None -> refresh ()
          | None -> ())
        done_
    in
    (* automations/mod.rs arrived()/acted(): fetch lands in the
       list (order kept), an action settles its row then the
       list refetches *)
    let apply_automations () =
      Mutex.lock automations_mutex;
      let fetches = !automations_fetches in
      let done_fetches, waiting_fetches =
        List.partition (fun slot -> !slot <> None) fetches
      in
      automations_fetches := waiting_fetches;
      let actions = !automations_actions in
      let done_actions, waiting_actions =
        List.partition (fun (_, slot) -> !slot <> None) actions
      in
      automations_actions := waiting_actions;
      Mutex.unlock automations_mutex;
      List.iter
        (fun slot ->
          match !slot with
          | Some (result, creatable) ->
              Tui_app.with_state_lock (fun () ->
                  state :=
                    Tui_app.set_automations_result !state result
                      creatable)
          | None -> ())
        done_fetches;
      List.iter
        (fun (id, slot) ->
          match !slot with
          | Some (info, error) ->
              Tui_app.with_state_lock (fun () ->
                  state :=
                    Tui_app.set_automation_acted !state id info error);
              (match (!state).Tui_app.automations with
               | Some view ->
                   start_automations_fetch view.Tui_app.av_directory
               | None -> ())
          | None -> ())
        done_actions
    in
    let surface_of state =
      ( Option.map fst state.Tui_app.panel,
        Option.map fst state.Tui_app.dialog )
    in
    let prev_surface = ref (surface_of !state) in
    (* ui.toast.show (plugin/api.tsx toastApi + ui/toast.tsx):
       variant defaults to info, duration to 5000; with a
       sessionID whose family is not open, the title defaults
       to the session title and the toast offers Open. *)
    let show_plugin_toast (toast : Tui_plugin_js.toast) =
      let variant =
        match toast.variant with
        | Some "success" -> Tui_screens.Toast_success
        | Some "warning" -> Tui_screens.Toast_warning
        | Some "error" -> Tui_screens.Toast_error
        | _ -> Tui_screens.Toast_info
      in
      let root_of session_id =
        let rec go seen id =
          if List.mem id seen || List.length seen >= 64 then id
          else
            match
              try hooks.on_session_lookup id with _ -> None
            with
            | Some entry -> (
                match entry.Tui_dialog.parent_id with
                | Some parent when parent <> "" -> go (id :: seen) parent
                | _ -> id)
            | None -> id
        in
        go [] session_id
      in
      let title, action_label, action_session =
        match toast.session_id with
        | None -> (toast.title, None, None)
        | Some session_id ->
            let current =
              Session.id (Tui_app.tui !state).Tui.session
            in
            if root_of current = root_of session_id then
              (toast.title, None, None)
            else
              let title =
                match toast.title with
                | Some _ as title -> title
                | None -> (
                    match
                      try hooks.on_session_lookup session_id
                      with _ -> None
                    with
                    | Some entry when entry.Tui_dialog.title <> "" ->
                        Some entry.Tui_dialog.title
                    | _ -> None)
              in
              (title, Some "Open", Some session_id)
      in
      state :=
        Tui_app.show_toast_plugin !state
          (Tui_screens.toast_make ?title
             ?duration_ms:toast.duration_ms ?action_label
             ?action_session ~variant toast.message)
    in
    (* ui.dialog round-trip (plugin/api.tsx createDialogApi):
       alert/confirm/prompt/select presented with the
       original DialogAlert/DialogConfirm/DialogPrompt/
       DialogSelect semantics, blocking on keys until answered;
       show is queued by the host and presented here too *)
    let plugin_dialog_answer (request : Tui_plugin_js.dialog_request) =
      (* Whole presenter under the ask: an exception while
         building/opening the dialog must not leak ask ownership
         (the drive poller would stay paused forever). *)
      Tui_app.begin_terminal_ask ();
      Fun.protect ~finally:Tui_app.end_terminal_ask (fun () ->
      let theme = (!state).live.app.tui.Tui.theme in
      let color_enabled = (!state).live.app.tui.Tui.color_enabled in
      let size =
        match request.size with
        | "large" -> Tui_dialog.Large
        | "xlarge" -> Tui_dialog.Xlarge
        | _ -> Tui_dialog.Medium
      in
      (* util/locale.ts titlecase: every word-boundary letter *)
      let titlecase = Tui.titlecase in
      let new_designs = Tui_app.new_designs !state in
      (* array once: List.nth_opt per index made building a
         large plugin select (13.5k git entries) O(n^2) on
         the host main thread, freezing the TUI with no
         panel and Esc queued behind it *)
      let options_array = Array.of_list request.options in
      let select_items indices =
        List.filter_map
          (fun i ->
            match
              if i >= 0 && i < Array.length options_array then
                Some options_array.(i)
              else None
            with
            | None -> None
            | Some option ->
                Some
                  (Tui_dialog.make_item ~value:(string_of_int i)
                     ~title:option.option_title
                     ?description:option.option_description
                     ?footer:option.option_footer
                     ?category:option.option_category
                     ~disabled:option.option_disabled
                     ~current:(request.current_index = Some i) ()))
          indices
      in
      let all_indices =
        List.init (List.length request.options) (fun i -> i)
      in
      let dialog =
        match request.kind with
        | "confirm" ->
            (* DialogConfirm: buttons [cancel, confirm] titlecased,
               message muted. Cancel is active by default (danger
               confirm): Enter never destroys by reflex; only an
               explicit danger=false makes Confirm active. *)
            {
              (Tui_dialog.create ~theme ~color_enabled ~size ~new_designs ~centered:request.centered
                 ~kind:Tui_dialog.Commands ~title:request.title
                 ~title_placeholder:"" ?description:request.message
                 ~render_filter:false ~hide_list:true
                 ~buttons:
                   [
                     titlecase
                       (Option.value request.cancel_label ~default:"cancel");
                     titlecase
                       (Option.value request.confirm_label
                          ~default:"confirm");
                   ]
                 [])
              with
              Tui_dialog.selected =
                (if request.danger then 0 else 1);
            }
        | "prompt" ->
            (* DialogPrompt: description, textarea placeholder
               "Enter text", Submit button *)
            {
              (Tui_dialog.create ~theme ~color_enabled ~size ~new_designs ~centered:request.centered
                 ~kind:Tui_dialog.Commands ~title:request.title
                 ~title_placeholder:
                   (Option.value request.placeholder
                      ~default:"Enter text")
                 ?description:request.description ~hide_list:true
                 ~mask_filter:request.secret
                 ~multiline_filter:request.multiline
                 ~buttons:[ (I18n.tr "Submit") ] [])
              with
              Tui_dialog.filter = Option.value request.value ~default:"";
              filter_cursor =
                String.length
                  (Option.value request.value ~default:"");
            }
        | "select" ->
            let indices =
              match request.search_fn with
              | Some search -> (
                  match search "" with
                  | Some indices -> indices
                  | None -> all_indices)
              | None -> all_indices
            in
            let footer_actions =
              List.map
                (fun (action : Tui_plugin_js.dialog_action) ->
                  ( action.action_title,
                    Option.value action.action_bind ~default:"" ))
                request.actions
            in
            let dialog =
              Tui_dialog.create ~theme ~color_enabled ~size ~new_designs ~centered:request.centered
                ~kind:Tui_dialog.Commands ~title:request.title
                ~title_placeholder:
                  (Option.value request.placeholder ~default:(I18n.tr "Search"))
                ~skip_filter:(request.search_fn <> None)
                ~footer_actions
                ?current:
                  (Option.map string_of_int request.current_index)
                (select_items indices)
            in
            (* preset search text (toggle loops keep the filter):
               selection follows the current option into the
               filtered list *)
            (match request.filter with
             | None | Some "" -> dialog
             | Some filter ->
                 let dialog =
                   {
                     dialog with
                     Tui_dialog.filter;
                     filter_cursor = String.length filter;
                   }
                 in
                 let visible = Tui_dialog.visible_options dialog in
                 let selected =
                   match request.current_index with
                   | None -> 0
                   | Some current ->
                       let rec find index = function
                         | [] -> 0
                         | (item : Tui_dialog.item) :: rest ->
                             if item.value = string_of_int current
                             then index
                             else find (index + 1) rest
                       in
                       find 0 visible
                 in
                 { dialog with Tui_dialog.selected })
        | "alert" when new_designs ->
            (* DialogAlert new designs: footer primary ok/enter *)
            Tui_dialog.create ~theme ~color_enabled ~size ~new_designs
              ~centered:request.centered ~kind:Tui_dialog.Commands
              ~title:request.title ~title_placeholder:""
              ?description:request.message ~render_filter:false
              ~hide_list:true ~footer_actions:[ ("ok", "enter") ] []
        | "alert" ->
            (* DialogAlert legacy: right-aligned ok, padding 3 *)
            Tui_dialog.create ~theme ~color_enabled ~size ~new_designs
              ~centered:request.centered ~kind:Tui_dialog.Commands
              ~title:request.title ~title_placeholder:""
              ?description:request.message ~render_filter:false
              ~hide_list:true ~buttons:[ "  ok  " ] []
        | _ ->
            (* dialog.show fallback: message muted, ok button *)
            Tui_dialog.create ~theme ~color_enabled ~size ~new_designs ~centered:request.centered
              ~kind:Tui_dialog.Commands ~title:request.title
              ~title_placeholder:"" ?description:request.message
              ~render_filter:false ~hide_list:true ~buttons:[ "ok" ] []
      in
      Tui_app.with_state_lock (fun () ->
          state := Tui_app.open_plugin_dialog !state dialog);
      let selected_index dialog =
        match Tui_dialog.selected_option dialog with
        | Some item -> int_of_string_opt item.Tui_dialog.value
        | None -> None
      in
      (* bracketed paste: text between Paste Start/End is
         inserted literally at the filter cursor -- a pasted
         newline must not submit the prompt or select *)
      let pasting = ref false in
      let prompt_pristine =
        ref
          (request.kind = "prompt"
           && Option.value request.value ~default:"" <> "")
      in
      let paste_buffer = Buffer.create 256 in
      let insert_paste dialog text =
        let text =
          if request.kind = "prompt" then
            String.concat ""
              (String.split_on_char '\r' text)
          else
            String.map
              (fun c ->
                if c = '\n' || c = '\r' || c = '\t' then ' '
                else c)
              text
        in
        let cursor =
          max 0
            (min (String.length dialog.Tui_dialog.filter)
               dialog.Tui_dialog.filter_cursor)
        in
        let filter =
          String.sub dialog.Tui_dialog.filter 0 cursor
          ^ text
          ^ String.sub dialog.Tui_dialog.filter cursor
              (String.length dialog.Tui_dialog.filter - cursor)
        in
        let dialog =
          {
            dialog with
            Tui_dialog.filter;
            filter_cursor = cursor + String.length text;
            selected = 0;
          }
        in
        match (request.kind, request.search_fn) with
        | "select", Some search -> (
            match search filter with
            | Some indices ->
                {
                  dialog with
                  Tui_dialog.options = select_items indices;
                }
            | None -> dialog)
        | _ -> dialog
      in
      let shown_dialog = ref None in
      let rec wait dialog =
        (* Rebuilding state every poll defeated draw's
           unchanged-state skip: a full frame render every
           100ms (and per hover event) for the whole panel
           session. Only re-open/redraw on a real change. *)
        (match !shown_dialog with
         | Some shown
           when shown == dialog
                && (match (!state).Tui_app.dialog with
                    | Some (Tui_app.Plugin_dialog, current) ->
                        current == dialog
                    | _ -> false) ->
             ()
         | _ ->
             (* also re-open after a nested dialog closed over
                this one: shown still matches, but state no
                longer holds this dialog *)
             shown_dialog := Some dialog;
             Tui_app.with_state_lock (fun () ->
                 state := Tui_app.open_plugin_dialog !state dialog);
             draw ~force:true ());
        (* ui.dialog.clear/set are live while open (dialog.tsx):
           poll the host between terminal events *)
        match request.clear_poll () with
        | `Clear -> Json.Null
        | `Set (size, centered) ->
            wait
              {
                dialog with
                Tui_dialog.size =
                  (match size with
                   | "large" -> Tui_dialog.Large
                   | "xlarge" -> Tui_dialog.Xlarge
                   | _ -> Tui_dialog.Medium);
                centered;
              }
        | `None -> (
            match Tui_notty.reader_event ~timeout:0.1 !reader !term with
            | None ->
                (* running rows animate (user 2026-12-26:
                   static panel rows look stopped): cycle a
                   spinner glyph on [running] option titles *)
                let frames =
                  [| "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧";
                     "⠇"; "⠏" |]
                in
                let glyph =
                  frames.(
                    int_of_float (Unix.gettimeofday () *. 8.)
                    mod Array.length frames)
                in
                let strip_spinner title =
                  let rec go = function
                    | [] -> title
                    | frame :: rest ->
                        let prefix = frame ^ " " in
                        if String.starts_with ~prefix title then
                          String.sub title (String.length prefix)
                            (String.length title
                             - String.length prefix)
                        else go rest
                  in
                  go (Array.to_list frames)
                in
                let animated =
                  List.map
                    (fun (item : Tui_dialog.item) ->
                      let base = strip_spinner item.title in
                      if
                        let needle = "[running]" in
                        let rec contains i =
                          i + String.length needle
                          <= String.length base
                          && (String.sub base i
                                (String.length needle)
                              = needle
                              || contains (i + 1))
                        in
                        contains 0
                      then
                        { item with title = glyph ^ " " ^ base }
                      else item)
                    dialog.options
                in
                if animated = dialog.options then wait dialog
                else wait { dialog with options = animated }
            | Some event -> (
        match event with
        | `End -> Json.Null
        | `ColorScheme _ as event ->
            Tui_app.with_state_lock (fun () ->
                let next, _ = Tui_app.step_term_event !state event in
                state := Tui_app.open_plugin_dialog next dialog);
            shown_dialog := None;
            wait dialog
        | `Paste `Start ->
            pasting := true;
            Buffer.clear paste_buffer;
            wait dialog
        | `Paste `End ->
            pasting := false;
            let text = Buffer.contents paste_buffer in
            Buffer.clear paste_buffer;
            if text = "" then wait dialog
            else wait (insert_paste dialog text)
        | `Resize _ as event ->
            Tui_app.with_state_lock (fun () ->
                let next, _ = Tui_app.step_term_event !state event in
                state := Tui_app.open_plugin_dialog next dialog);
            shown_dialog := None;
            wait dialog
        | `Hover (x, y) -> (
            let dialog, action =
              Tui_dialog.mouse_step ~width:(Tui_app.width !state)
                ~height:(Tui_app.height !state) dialog
                Tui_dialog.Mouse_move ~x ~y
            in
            match action with
            | Tui_dialog.Mouse_continue -> wait dialog
            | _ -> wait dialog)
        | `Mouse (`Press (`Scroll direction), _, _) ->
            wait
              (Tui_dialog.wheel_step
                 ~width:(Tui_app.width !state)
                 ~height:(Tui_app.height !state) dialog
                 (match direction with `Down -> 3 | `Up -> -3))
        | `Mouse (kind, (x, y), _) -> (
            let mouse_kind =
              match kind with
              | `Drag -> Some Tui_dialog.Mouse_move
              | `Press `Left -> Some Tui_dialog.Mouse_down
              | `Release -> Some Tui_dialog.Mouse_up
              | _ -> None
            in
            match mouse_kind with
            | None -> wait dialog
            | Some mouse_kind -> (
                let dialog, action =
                  Tui_dialog.mouse_step ~width:(Tui_app.width !state)
                    ~height:(Tui_app.height !state) dialog mouse_kind ~x ~y
                in
                match action with
                | Tui_dialog.Mouse_continue -> wait dialog
                | Tui_dialog.Mouse_close -> Json.Null
                | Tui_dialog.Mouse_footer index ->
                    if request.kind = "alert" then Json.Null
                    else begin
                      trigger_action dialog index;
                      wait dialog
                    end
                | Tui_dialog.Mouse_button index -> (
                    (* DialogButtons onMouseUp runs the button *)
                    match request.kind with
                    | "confirm" -> Json.Bool (index = 1)
                    | "prompt" -> Json.String dialog.filter
                    | _ -> Json.Null)
                | Tui_dialog.Mouse_select value -> answer dialog value))
        | #Notty.Unescape.event as event when !pasting -> (
            (match event with
             | `Key (`ASCII c, _) ->
                 Buffer.add_char paste_buffer c
             | `Key (`Uchar u, _) ->
                 let buf = Buffer.create 4 in
                 Buffer.add_utf_8_uchar buf u;
                 Buffer.add_buffer paste_buffer buf
             | `Key (`Enter, _) ->
                 Buffer.add_char paste_buffer '\n'
             | `Key (`Tab, _) ->
                 Buffer.add_char paste_buffer '\t'
             | _ -> ());
            wait dialog)
        | #Notty.Unescape.event as event -> (
            let key =
              (* unbracketed paste sends LF per line: in a
                 multiline textbox that is a new line, not a
                 swallowed key (lines would concatenate) *)
              if request.multiline && Tui_notty.is_newline event
              then Tui_dialog.Enter
              else Tui_notty.dialog_key_of_event event
            in
            (* DialogSelect actions: bound keys trigger without
               closing; selection-required needs a selection *)
            let action_index =
              match Tui_app.event_key_string event with
              | None -> None
              | Some key_string ->
                  List.fold_left
                    (fun acc (index, action) ->
                      match acc with
                      | Some _ -> acc
                      | None ->
                          let action : Tui_plugin_js.dialog_action =
                            action
                          in
                          (match action.action_bind with
                           | Some bind
                             when Tui_keybind.key_equal bind key_string ->
                               Some index
                           | _ -> None))
                    None
                    (List.mapi
                       (fun index action -> (index, action))
                       request.actions)
            in
            match (request.kind, key, action_index) with
            | "select", _, Some index ->
                trigger_action dialog index;
                wait dialog
            | "confirm", (Tui_dialog.Left | Tui_dialog.Right | Tui_dialog.Tab),
              _ ->
                wait
                  {
                    dialog with
                    Tui_dialog.selected =
                      (if dialog.selected = 1 then 0 else 1);
                  }
            | "confirm", Tui_dialog.Escape, _ ->
                (* DialogConfirm binds escape to cancel only under
                   new designs; legacy escape is the generic dialog
                   close, settling undefined *)
                if Tui_app.new_designs !state then Json.Bool false
                else Json.Null
            | "confirm", Tui_dialog.Enter, _ ->
                Json.Bool (dialog.selected = 1)
            | "confirm", Tui_dialog.Char ("y" | "Y"), _ ->
                Json.Bool true
            | "confirm", Tui_dialog.Char ("n" | "N"), _ ->
                Json.Bool false
            | "prompt", Tui_dialog.Ctrl_s, _
              when request.multiline ->
                Json.String dialog.filter
            | "prompt", Tui_dialog.Enter, _
              when request.multiline ->
                (* Enter adds a line in the multiline textbox;
                   Ctrl+S (or clicking Submit) submits *)
                let cursor =
                  max 0
                    (min
                       (String.length dialog.Tui_dialog.filter)
                       dialog.Tui_dialog.filter_cursor)
                in
                wait
                  {
                    dialog with
                    Tui_dialog.filter =
                      String.sub dialog.Tui_dialog.filter 0
                        cursor
                      ^ "\n"
                      ^ String.sub dialog.Tui_dialog.filter
                          cursor
                          (String.length
                             dialog.Tui_dialog.filter
                          - cursor);
                    filter_cursor = cursor + 1;
                  }
            | "prompt", Tui_dialog.Enter, _ -> Json.String dialog.filter
            | ("alert" | "show"), Tui_dialog.Enter, _ -> Json.Null
            | _, Tui_dialog.Ctrl_c, _
              when dialog.Tui_dialog.filter <> "" ->
                wait
                  {
                    dialog with
                    Tui_dialog.filter = "";
                    filter_cursor = 0;
                    selected = 0;
                  }
            | _, (Tui_dialog.Escape | Tui_dialog.Ctrl_c), _ ->
                if request.kind = "select" && request.return_filter
                then
                  Json.Object
                    [
                      ("index", Json.Null);
                      ("filter", Json.String dialog.filter);
                    ]
                else Json.Null
            | _ ->
                let dialog =
                  match key with
                  | Tui_dialog.Char _ when !prompt_pristine ->
                      prompt_pristine := false;
                      { dialog with Tui_dialog.filter = ""; filter_cursor = 0 }
                  | _ ->
                      prompt_pristine := false;
                      dialog
                in
                let dialog, action =
                  Tui_dialog.step_bound (!state).screens.keybinds
                    (Tui_app.event_key_string event) dialog key
                in
                match action with
                | Tui_dialog.Close -> Json.Null
                | Tui_dialog.Select value -> answer dialog value
                | Tui_dialog.Continue ->
                    (* custom search re-runs on every filter change *)
                    let dialog =
                      match (request.kind, request.search_fn) with
                      | "select", Some search -> (
                          match search dialog.filter with
                          | Some indices ->
                              {
                                dialog with
                                Tui_dialog.options = select_items indices;
                                selected = 0;
                              }
                          | None -> dialog)
                      | _ -> dialog
                    in
                    wait dialog)))
      and trigger_action dialog index =
        match
          ( List.nth_opt request.actions index,
            request.action_fn )
        with
        | Some action, Some trigger ->
            if
              action.action_selection = "none"
              || selected_index dialog <> None
            then trigger index (selected_index dialog)
        | _ -> ()
      and answer _dialog value =
        match request.kind with
        | "select" when request.return_filter ->
            Json.Object
              [
                ( "index",
                  Json.Number
                    (string_of_int
                       (int_of_string_opt value
                        |> Option.value ~default:0)) );
                ("filter", Json.String _dialog.filter);
              ]
        | "select" ->
            Json.Number
              (string_of_int
                 (int_of_string_opt value |> Option.value ~default:0))
        | "prompt" -> Json.String _dialog.filter
        | _ -> Json.Null
      in
      let close_shown () =
        Tui_app.with_state_lock (fun () ->
            state :=
              Tui_app.close_plugin_dialog_if !state !shown_dialog)
      in
      let answer =
        try wait dialog
        with exn ->
          close_shown ();
          raise exn
      in
      (* Close before the ask is released (outer protect), so
         the resumed poller never steps keys against a dialog
         whose presenter has already gone. *)
      close_shown ();
      draw ~force:true ();
      answer)
    in
    (* Token price settings panel (user 2026-12-31): clicking
       the Token usage title or a model row lands here. Rows
       are a select dialog; numeric rows open a prompt;
       Esc discards the draft, Save persists every edited
       model to token-prices.json and the sidebar recomputes
       at once. Presenting rides plugin_dialog_answer, so
       the panel is immediate, Esc-cancellable, and safe
       mid-turn exactly like plugin panels. *)
    let token_price_panel preselected =
      (* opening the panel also triggers the daily
         auto-refresh when the cache is stale *)
      ignore (Token_price.maybe_auto_refresh ());
      let detail = (!state).Tui_app.sidebar.Tui_sidebar.usage_detail in
      let models =
        match detail with
        | None -> []
        | Some detail ->
            List.map
              (fun (m : Tui_sidebar.usage_model) -> m.model_name)
              detail.u_models
      in
      match models with
      | [] -> ()
      | _ ->
          let store = ref (Token_price.load ()) in
          (* OpenRouter top-100 list: cached copy only on
             open (never fetch unasked); Fetch refreshes it *)
          let or_entries =
            ref
              (match Token_price.load_openrouter_cache () with
               | Some (fetched_at, entries) -> Some (fetched_at, entries)
               | None -> None)
          in
          let drafts = Hashtbl.create 4 in
          let edited = Hashtbl.create 4 in
          let draft_of model =
            match Hashtbl.find_opt drafts model with
            | Some price -> price
            | None ->
                let price =
                  Option.value (Token_price.find !store model)
                    ~default:Token_price.default_price
                in
                Hashtbl.replace drafts model price;
                price
          in
          let current =
            ref
              (match preselected with
               | Some model when List.mem model models -> model
               | _ -> List.hd models)
          in
          let request kind title =
            {
              Tui_plugin_js.seq = 0;
              kind;
              title;
              message = None;
              description = None;
              placeholder = None;
              value = None;
              secret = false;
              multiline = false;
              confirm_label = None;
              cancel_label = None;
              danger = false;
              filter = None;
              return_filter = false;
              options = [];
              current_index = None;
              actions = [];
              size = "medium";
              centered = false;
              search_fn = None;
              action_fn = None;
              clear_poll = (fun () -> `None);
            }
          in
          let option title description =
            {
              Tui_plugin_js.option_title = title;
              option_description = description;
              option_footer = None;
              option_category = None;
              option_disabled = false;
            }
          in
          let select ~title ?description ~current_index options =
            match
              plugin_dialog_answer
                {
                  (request "select" title) with
                  Tui_plugin_js.description;
                  options;
                  current_index;
                }
            with
            | Json.Number text -> int_of_string_opt text
            | _ -> None
          in
          let prompt ~title ~description ~value =
            match
              plugin_dialog_answer
                {
                  (request "prompt" title) with
                  Tui_plugin_js.description = Some description;
                  placeholder = Some "0";
                  value = Some value;
                }
            with
            | Json.String text -> Some text
            | _ -> None
          in
          (* exact session-cost preview at the draft prices:
             re-aggregate the history with the draft store, so
             the tier judges each step like the sidebar will *)
          let preview model price =
            let prices = Token_price.set !store model price in
            let session = (Tui_app.tui !state).Tui.session in
            match
              usage_detail_of_history ~prices (Session.history session)
            with
            | None -> Token_price.format_money price.currency 0.
            | Some detail -> (
                match
                  List.find_opt
                    (fun (m : Tui_sidebar.usage_model) ->
                      m.model_name = model)
                    detail.u_models
                with
                | Some m ->
                    Token_price.format_money m.model_currency m.model_cost
                | None -> Token_price.format_money price.currency 0.)
          in
          let edit_amount ~title ~description ~value ~allow_empty apply =
            let rec ask value error =
              let description =
                match error with
                | None -> description
                | Some error -> error ^ " " ^ description
              in
              match prompt ~title ~description ~value with
              | None -> () (* Esc: keep the draft value *)
              | Some text ->
                  if allow_empty && String.trim text = "" then apply None
                  else
                    (match Token_price.parse_amount text with
                     | Some amount -> apply (Some amount)
                     | None ->
                         ask text
                           (Some
                              "Enter a non-negative number (per \
                               million tokens)."))
            in
            ask value None
          in
          let rec loop selected =
            let model = !current in
            let price = draft_of model in
            let symbol = Token_price.currency_symbol price.currency in
            let per_m = " " ^ symbol ^ "/M" in
            let amount value = Token_price.amount_text value in
            let tier_threshold, tier_rates =
              match price.tier with
              | Some (threshold, rates) -> (Some threshold, rates)
              | None -> (None, price.base)
            in
            let priced = Token_price.find !store model <> None in
            let rows =
              [
                option
                  ((I18n.tr "Model") ^ ": " ^ model)
                  (Some "Enter to switch model");
                option
                  ((I18n.tr "Currency") ^ ": " ^ symbol ^ " "
                  ^ Token_price.currency_code price.currency)
                  (Some "Enter to toggle ¥ / $");
                option
                  ((I18n.tr "Input") ^ per_m ^ ": " ^ amount price.base.input)
                  None;
                option
                  ((I18n.tr "Output") ^ per_m ^ ": " ^ amount price.base.output)
                  None;
                option
                  ((I18n.tr "Cache read") ^ per_m ^ ": "
                  ^ amount price.base.cache_read)
                  None;
                option
                  ((I18n.tr "Cache write") ^ per_m ^ ": "
                  ^ amount price.base.cache_write)
                  None;
                option
                  ((I18n.tr "Tier threshold tokens") ^ ": "
                  ^ (match tier_threshold with
                     | None -> "(off)"
                     | Some threshold -> amount threshold))
                  (Some
                     "Step context above this uses tier prices; \
                      empty turns the tier off");
                option
                  ((I18n.tr "Tier input") ^ per_m ^ ": " ^ amount tier_rates.input)
                  None;
                option
                  ((I18n.tr "Tier output") ^ per_m ^ ": "
                  ^ amount tier_rates.output)
                  None;
                option
                  ((I18n.tr "Tier cache read") ^ per_m ^ ": "
                  ^ amount tier_rates.cache_read)
                  None;
                option
                  ((I18n.tr "Tier cache write") ^ per_m ^ ": "
                  ^ amount tier_rates.cache_write)
                  None;
                option
                  (I18n.tr "Fetch OpenRouter prices")
                  (Some
                     (let refresh_state =
                        Token_price.load_refresh_state ()
                      in
                      match !or_entries with
                      | Some (fetched_at, entries) ->
                          Printf.sprintf
                            "Top %d popular models, fetched %s; \
                             auto-refreshes daily. Enter refetches \
                             now. Manual prices are kept%s"
                            (List.length entries)
                            (Token_price.format_fetched_at fetched_at)
                            (match refresh_state.last_error with
                             | Some error ->
                                 ". Last auto-refresh failed: " ^ error
                             | None -> "")
                      | None ->
                          "Top 100 popular models (USD), \
                           auto-refreshes daily; manual prices are \
                           kept"
                          ^ (match refresh_state.last_error with
                             | Some error ->
                                 ". Last auto-refresh failed: " ^ error
                             | None -> "")));
                option
                  (I18n.tr "Apply OpenRouter price")
                  (Some
                     (match !or_entries with
                      | Some (_, entries) ->
                          Printf.sprintf
                            "Search %d fetched models and copy one's \
                             prices into this draft"
                            (List.length entries)
                      | None -> "Fetch OpenRouter prices first"));
                option (I18n.tr "Save") (Some "Persist and recompute Cost");
              ]
              @ (if priced then
                   [
                     option
                       (I18n.tr
                          (match price.source with
                           | Token_price.Manual -> "Clear hand-set price"
                           | Token_price.Openrouter ->
                               "Clear fetched price"))
                       (Some "Restore the catalog cost for this model");
                   ]
                 else [])
            in
            let source_note =
              match (price.source, price.fetched_at) with
              | Token_price.Openrouter, Some fetched_at ->
                  Printf.sprintf " Source: OpenRouter, fetched %s."
                    (Token_price.format_fetched_at fetched_at)
              | Token_price.Openrouter, None -> " Source: OpenRouter."
              | Token_price.Manual, _ ->
                  if priced then " Source: hand-set." else ""
            in
            let description =
              Printf.sprintf
                "Prices per million tokens. Session cost for %s at \
                 these prices: %s.%s Input is non-cached input; \
                 reasoning bills at the output rate; the tier \
                 judges each step's context (input + cache). \
                 OpenRouter top 100 = popularity approximation \
                 over all models (vendor prominence, recency, \
                 intelligence index; big vendors guaranteed), \
                 not an official ranking. Esc discards edits."
                model (preview model price) source_note
            in
            match
              select ~title:(I18n.tr "Token prices") ~description
                ~current_index:(Some selected) rows
            with
            | None -> () (* Esc: discard draft *)
            | Some index ->
                let update price =
                  Hashtbl.replace drafts model price;
                  Hashtbl.replace edited model ()
                in
                let edit_rate title value set =
                  edit_amount ~title
                    ~description:
                      ("Price per million tokens in "
                      ^ Token_price.currency_code price.currency ^ ".")
                    ~value:(amount value) ~allow_empty:false
                    (function
                      | Some amount -> update (set amount)
                      | None -> ())
                in
                (match index with
                 | 0 ->
                     (match
                        select ~title:(I18n.tr "Model")
                          ~current_index:
                            (Some
                               (let rec find i = function
                                  | [] -> 0
                                  | name :: _ when name = model -> i
                                  | _ :: rest -> find (i + 1) rest
                                in
                                find 0 models))
                          (List.map
                             (fun name ->
                               option name
                                 (if
                                    Token_price.find !store name
                                    <> None
                                  then Some "hand-set price"
                                  else None))
                             models)
                      with
                      | Some picked ->
                          current := List.nth models picked
                      | None -> ());
                     loop 0
                 | 1 ->
                     update
                       {
                         price with
                         currency =
                           (match price.currency with
                            | Token_price.CNY -> Token_price.USD
                            | Token_price.USD -> Token_price.CNY);
                       };
                     loop index
                 | 2 ->
                     edit_rate "Input price" price.base.input (fun v ->
                         { price with base = { price.base with input = v } });
                     loop index
                 | 3 ->
                     edit_rate "Output price" price.base.output (fun v ->
                         {
                           price with
                           base = { price.base with output = v };
                         });
                     loop index
                 | 4 ->
                     edit_rate "Cache read price" price.base.cache_read
                       (fun v ->
                         {
                           price with
                           base = { price.base with cache_read = v };
                         });
                     loop index
                 | 5 ->
                     edit_rate "Cache write price" price.base.cache_write
                       (fun v ->
                         {
                           price with
                           base = { price.base with cache_write = v };
                         });
                     loop index
                 | 6 ->
                     edit_amount ~title:"Tier threshold tokens"
                       ~description:
                         "Step context (input + cache read + cache \
                          write) above this many tokens uses the tier \
                          prices. Empty turns the tier off."
                       ~value:
                         (match tier_threshold with
                          | None -> ""
                          | Some threshold -> amount threshold)
                       ~allow_empty:true (function
                         | None -> update { price with tier = None }
                         | Some threshold ->
                             update
                               {
                                 price with
                                 tier = Some (threshold, tier_rates);
                               });
                     loop index
                 | 7 | 8 | 9 | 10 ->
                     let title, value, set =
                       match index with
                       | 7 ->
                           ( "Tier input price",
                             tier_rates.input,
                             fun v -> { tier_rates with input = v } )
                       | 8 ->
                           ( "Tier output price",
                             tier_rates.output,
                             fun v -> { tier_rates with output = v } )
                       | 9 ->
                           ( "Tier cache read price",
                             tier_rates.cache_read,
                             fun v ->
                               { tier_rates with cache_read = v } )
                       | _ ->
                           ( "Tier cache write price",
                             tier_rates.cache_write,
                             fun v ->
                               { tier_rates with cache_write = v } )
                     in
                     edit_rate title value (fun v ->
                         {
                           price with
                           tier =
                             Some
                               ( Option.value tier_threshold
                                   ~default:272000.,
                                 set v );
                         });
                     loop index
                 | 11 ->
                     (* fetch OpenRouter top-100 prices on a
                        worker thread; the loading dialog polls
                        completion and Esc cancels (the result is
                        then discarded, nothing is written) *)
                     let result = ref None in
                     let _thread =
                       Thread.create
                         (fun () ->
                           result :=
                             Some
                               (try Token_price.fetch_openrouter ()
                                with exn ->
                                  Error (Printexc.to_string exn)))
                         ()
                     in
                     let _ =
                       plugin_dialog_answer
                         {
                           (request "select"
                              (I18n.tr "Fetch OpenRouter prices"))
                           with
                           Tui_plugin_js.description =
                             Some
                               "Fetching https://openrouter.ai/api/v1/models \
                                ... Esc cancels.";
                           options =
                             [
                               option
                                 "[running] Fetching OpenRouter prices"
                                 None;
                             ];
                           current_index = Some 0;
                           clear_poll =
                             (fun () ->
                               if !result <> None then `Clear else `None);
                         }
                     in
                     (match !result with
                      | None ->
                          state :=
                            Tui_app.show_toast !state
                              (Tui_screens.toast_make
                                 ~variant:Tui_screens.Toast_info
                                 "OpenRouter fetch cancelled")
                      | Some (Error message) ->
                          state :=
                            Tui_app.show_toast !state
                              (Tui_screens.toast_make
                                 ~variant:Tui_screens.Toast_error
                                 ("OpenRouter fetch failed: " ^ message
                                 ^ (match !or_entries with
                                    | Some (fetched_at, _) ->
                                        "; using cached list from "
                                        ^ Token_price.format_fetched_at
                                            fetched_at
                                    | None -> "")))
                      | Some (Ok (total, fetched_at, entries)) -> (
                          or_entries := Some (fetched_at, entries);
                          let merged, added, skipped =
                            Token_price.merge_openrouter !store entries
                          in
                          store := merged;
                          (try
                             Token_price.save !store;
                             Token_price.save_openrouter_cache ~fetched_at
                               entries;
                             Token_price.invalidate_cache ();
                             (* unedited drafts follow the fresh
                                prices at once *)
                             Hashtbl.iter
                               (fun name _ ->
                                 if not (Hashtbl.mem edited name) then
                                   Hashtbl.remove drafts name)
                               drafts;
                             state := refresh_sidebar_usage !state data;
                             state :=
                               Tui_app.show_toast !state
                                 (Tui_screens.toast_make
                                    ~variant:Tui_screens.Toast_success
                                    (Printf.sprintf
                                       "OpenRouter prices fetched: %d of \
                                        %d models set (%d manual kept)"
                                       added total skipped))
                           with exn ->
                             state :=
                               Tui_app.show_toast !state
                                 (Tui_screens.toast_make
                                    ~variant:Tui_screens.Toast_error
                                    ("Failed to save OpenRouter prices: "
                                    ^ Printexc.to_string exn)))));
                     loop index
                 | 12 ->
                     (* apply one fetched model's prices to this
                        draft; Save then makes it hand-set *)
                     (match !or_entries with
                      | None ->
                          state :=
                            Tui_app.show_toast !state
                              (Tui_screens.toast_make
                                 ~variant:Tui_screens.Toast_info
                                 "Fetch OpenRouter prices first")
                      | Some (_, entries) -> (
                          match
                            select
                              ~title:(I18n.tr "Apply OpenRouter price")
                              ~description:
                                "Type to search. Copies USD prices \
                                 (incl. tier) into the draft; edit \
                                 freely, then Save."
                              ~current_index:(Some 0)
                              (List.map
                                 (fun (entry : Token_price.openrouter_entry) ->
                                   let p = entry.or_price in
                                   option entry.or_id
                                     (Some
                                        (Printf.sprintf
                                           "%s · $%s in / $%s out per M%s"
                                           entry.or_name
                                           (Token_price.amount_text
                                              p.base.input)
                                           (Token_price.amount_text
                                              p.base.output)
                                           (match p.tier with
                                            | Some (threshold, _) ->
                                                " · tier >"
                                                ^ Token_price.amount_text
                                                    threshold
                                            | None -> ""))))
                                 entries)
                          with
                          | Some picked -> (
                              match List.nth_opt entries picked with
                              | Some entry -> update entry.or_price
                              | None -> ())
                          | None -> ()));
                     loop index
                 | 13 ->
                     (* save every edited model, then recompute *)
                     Hashtbl.iter
                       (fun name () ->
                         (* saving an edited/fetched price makes
                            it hand-set: later fetches keep it *)
                         store :=
                           Token_price.set !store name
                             {
                               (draft_of name) with
                               Token_price.source = Token_price.Manual;
                               fetched_at = None;
                             })
                       edited;
                     (try
                        Token_price.save !store;
                        Token_price.invalidate_cache ();
                        state := refresh_sidebar_usage !state data;
                        state :=
                          Tui_app.show_toast !state
                            (Tui_screens.toast_make
                               ~variant:Tui_screens.Toast_success
                               ("Token prices saved for " ^ model
                               ^ " · session cost "
                               ^ preview model (draft_of model)))
                      with exn ->
                        state :=
                          Tui_app.show_toast !state
                            (Tui_screens.toast_make
                               ~variant:Tui_screens.Toast_error
                               ("Failed to save token prices: "
                               ^ Printexc.to_string exn)))
                 | 14 ->
                     store := Token_price.remove !store model;
                     (try
                        Token_price.save !store;
                        Token_price.invalidate_cache ();
                        state := refresh_sidebar_usage !state data;
                        state :=
                          Tui_app.show_toast !state
                            (Tui_screens.toast_make
                               ~variant:Tui_screens.Toast_success
                               ("Hand-set price cleared for " ^ model
                               ^ "; catalog cost restored"))
                      with exn ->
                        state :=
                          Tui_app.show_toast !state
                            (Tui_screens.toast_make
                               ~variant:Tui_screens.Toast_error
                               ("Failed to clear token price: "
                               ^ Printexc.to_string exn)))
                 | _ -> loop index)
          in
          loop 2
    in
    (* Form.ask presenter (routes/session/form.tsx FormPrompt):
       a blocking form from a tool (websearch provider selection,
       question) renders over the session instead of falling
       through to a cooked-terminal prompt that notty raw input
       starves. Fields present sequentially; esc cancels the
       whole form; [timeout_ms] bounds the wait (websearch
       provider selection: 1 minute) via the dialog clear poll. *)
    let form_presenter ~session_id ~title ~message ~fields ~timeout_ms =
      Tui_app.begin_terminal_ask ();
      Fun.protect ~finally:Tui_app.end_terminal_ask (fun () ->
      (* FormPrompt replaces the prompt (form.tsx); the view
         state machine lives in Form_present, this loop only
         feeds terminal events and bounds the wait *)
      let deadline =
        Option.map
          (fun ms -> Unix.gettimeofday () +. (float_of_int ms /. 1000.))
          timeout_ms
      in
      let view =
        ref
          {
            (Form_present.create_view ~title ~fields) with
            Form_present.view_message = message;
          }
      in
      let pasting = ref false in
      let paste_buffer = Buffer.create 256 in
      state := Tui_app.set_form_prompt !state (Some !view);
      (* Pending per session: navigation (tab switch, leader
         dialogs) stays live while the form waits; switching
         away hides it, returning re-shows it. The presenter
         used to swallow every non-form event, so the options
         were unreachable after switching interface. *)
      let owner =
        Option.value session_id
          ~default:(Session.id (Tui_app.tui !state).Tui.session)
      in
      state := Tui_app.set_form_owner !state (Some owner);
      (* form.rs SessionForms: the form shows (and takes keys)
         in the asker's session and every ancestor of it *)
      let in_owner () = Tui_app.form_visible_for !state owner in
      let overlay_open () =
        !state.dialog <> None || !state.panel <> None
        || !state.connect_view <> None
      in
      let navigate event =
        let next, action = Tui_app.step_term_event !state event in
        state := next;
        (* every dialog/panel action executes through the shared
           executor while the asking tool blocks; submits park as
           steer for their session's drive *)
        match action with
        | Tui_app.Submit text ->
            state := Tui_app.queue_submitted !state text
        | action -> ignore (!execute_action_ref ~idle:false action)
      in
      let mouse_outside_form x y =
        let layout =
          Tui_app.layout_of ~width:(Tui_app.width !state) !state
        in
        let strip = if layout.tabs_horizontal then 1 else 0 in
        let pad =
          if Tui_app.is_home !state then 2
          else if layout.content_width < 44 then 1
          else 2
        in
        let inner = max 1 (layout.content_width - (2 * pad)) in
        let form_len =
          List.length
            (Tui_app.form_lines ~color:false
               ~height:(Tui_app.height !state) ~width:inner !state !view)
        in
        let form_top =
          strip + (Tui_app.height !state - strip) - 1 - form_len
        in
        y < form_top || x < layout.tabs_width
        || x >= layout.tabs_width + layout.content_width
      in
      let finish outcome =
        state := Tui_app.set_form_prompt !state None;
        (* The form replaced the composer for its whole life;
           a diff frame that is dropped, truncated or skipped
           (write-blocked / focus-out at the submit instant)
           leaves the panel painted as residue over the
           transcript (user 2027-01-02: custom answer submitted,
           Questions panel remained). Invalidate the row diff
           so this draw -- or the next one after a skip --
           repaints in full and the panel cannot ghost. *)
        Tui_notty.invalidate_frame frame_diff;
        last_drawn_state := None;
        draw ~force:true ();
        Some outcome
      in
      (* form.tsx openExternal/copyExternal side effects: ready
         only on success; open failure shows the copy-manually
         error, copy success toasts, copy failure toasts error *)
      let run_effect () =
        match !view.effect with
        | None -> ()
        | Some (`Open_external url) ->
            let key =
              match Form_present.external_field !view with
              | Some field -> field.key
              | None -> ""
            in
            view :=
              if Tui_effects.open_url url then
                Form_present.external_opened !view key
              else Form_present.external_failed !view
        | Some (`Copy_external url) ->
            let key =
              match Form_present.external_field !view with
              | Some field -> field.key
              | None -> ""
            in
            if Tui_effects.copy_to_clipboard url then begin
              view := Form_present.external_copied !view key;
              state :=
                Tui_app.show_toast !state
                  (Tui_screens.toast_make ~variant:Tui_screens.Toast_info
                     "Copied URL to clipboard")
            end
            else begin
              view := { !view with effect = None };
              state :=
                Tui_app.show_toast !state
                  (Tui_screens.toast_make
                     ~variant:Tui_screens.Toast_error
                     "Could not copy URL to clipboard")
            end
      in
      let rec wait () =
        run_effect ();
        state := Tui_app.set_form_prompt !state (Some !view);
        (* no frame per pasted char (see permission ask) *)
        if not !pasting then draw ~force:true ();
        if
          match deadline with
          | Some deadline -> Unix.gettimeofday () >= deadline
          | None -> false
        then finish Form_present.Cancelled
        else
          match Tui_notty.reader_event ~timeout:0.1 !reader !term with
          | None -> wait ()
          | Some `End -> finish Form_present.Cancelled
          | Some (`Resize _ as event) ->
              let next, _ = Tui_app.step_term_event !state event in
              state := next;
              wait ()
          | Some (`ColorScheme _ as event) ->
              let next, _ = Tui_app.step_term_event !state event in
              state := next;
              wait ()
          | Some (`Hover (x, y) as event)
            when (not (in_owner ())) || overlay_open ()
                 || mouse_outside_form x y ->
              navigate event;
              wait ()
          | Some (`Hover (x, y)) ->
              let next, outcome, _action =
                Tui_app.form_mouse_step_action !state `Drag ~x ~y
              in
              state := next;
              (match Tui_app.form_prompt_of !state with
               | Some current -> view := current
               | None -> ());
              (match outcome with
               | Some outcome -> finish outcome
               | None -> wait ())
          | Some (`Mouse (_, (x, y), _) as event)
            when (not (in_owner ())) || overlay_open ()
                 || mouse_outside_form x y ->
              navigate event;
              wait ()
          | Some (`Mouse (kind, (x, y), _)) ->
              (* form.tsx mouse: option hover/down selects, up
                 confirms; tab up switches (see
                 Tui_app.form_mouse_step) *)
              let next, outcome, action =
                Tui_app.form_mouse_step_action !state kind ~x ~y
              in
              state := next;
              (match action with
               | Some action ->
                   ignore (!execute_action_ref ~idle:false action)
               | None -> ());
              (match Tui_app.form_prompt_of !state with
               | Some current -> view := current
               | None -> ());
              (match outcome with
               | Some outcome -> finish outcome
               | None -> wait ())
          | Some (`Paste `Start) when in_owner () && not (overlay_open ()) ->
              pasting := true;
              Buffer.clear paste_buffer;
              wait ()
          | Some (`Paste `End) when !pasting ->
              pasting := false;
              let text = Buffer.contents paste_buffer in
              Buffer.clear paste_buffer;
              if text = "" then wait ()
              else
                let next, outcome = Form_present.paste_view !view text in
                view := next;
                (match outcome with
                 | Some outcome -> finish outcome
                 | None -> wait ())
          | Some (#Notty.Unescape.event as event) when !pasting -> (
              (* literal paste text: a newline inside the paste
                 must not submit the form mid-paste *)
              (match event with
               | `Paste _ -> ()
               | _ ->
                   let text =
                     if
                       Tui_notty.is_return event
                       || Tui_notty.is_newline event
                     then Some "\n"
                     else Tui_notty.text_of_event event
                   in
                   match text with
                   | Some text -> Buffer.add_string paste_buffer text
                   | None -> ());
              wait ())
          | Some (#Notty.Unescape.event as event)
            when in_owner () && not (overlay_open ())
                 && Tui_app.leader_pending !state
                 &&
                 let key =
                   match Tui_notty.text_of_event event with
                   | Some _ as text -> text
                   | None -> Tui_app.event_key_string event
                 in
                 (match key with
                  | Some key ->
                      List.mem "app.exit"
                        (Tui_keybind.leader_commands
                           !state.screens.keybinds key)
                  | None -> false)
                 && not !view.editing
                 && not
                      (match Form_present.current_field !view with
                       | Some field -> Form_present.textual field
                       | None -> false) ->
              (* form.rs plain layer app.exit dismisses the form;
                 <leader>q must not exit the app under it *)
              state := Tui_app.clear_leader !state;
              finish Form_present.Cancelled
          | Some (#Notty.Unescape.event as event)
            when in_owner () && not (overlay_open ())
                 && Tui_app.bound !state "prompt.paste" event
                 && not (Form_present.confirm !view) ->
              (* form.rs prompt.paste: clipboard text into the
                 textarea/custom row, never a pick *)
              (match Prompt_attach.read_clipboard_result () with
               | Prompt_attach.Clipboard_content
                   (Prompt_attach.Text text) ->
                   let text =
                     (* strip_ansi + \r\n/\r -> \n (form.rs) *)
                     let text = Tui_util.strip_ansi text in
                     let buf = Buffer.create (String.length text) in
                     let rec go i =
                       if i < String.length text then
                         if text.[i] = '\r' then (
                           Buffer.add_char buf '\n';
                           go
                             (if
                                i + 1 < String.length text
                                && text.[i + 1] = '\n'
                              then i + 2
                              else i + 1))
                         else (
                           Buffer.add_char buf text.[i];
                           go (i + 1))
                     in
                     go 0;
                     Buffer.contents buf
                   in
                   let next, outcome =
                     Form_present.paste_view !view text
                   in
                   view := next;
                   (match outcome with
                    | Some outcome -> finish outcome
                    | None -> wait ())
               | _ -> wait ())
          | Some (#Notty.Unescape.event as event)
            when (not (in_owner ())) || overlay_open ()
                 || Tui_app.form_navigation_key !state event ->
              navigate event;
              wait ()
          | Some (#Notty.Unescape.event as event) ->
              (* form.rs layers through the keybind config:
                 prompt.clear (ctrl+c) owns the editing/textual
                 layer, app.exit (ctrl+c/ctrl+d) the plain layer;
                 rebound/none stops the defaults working *)
              let textual =
                match Form_present.current_field !view with
                | Some field -> Form_present.textual field
                | None -> false
              in
              let key =
                if
                  (!view.editing || textual)
                  && Tui_app.bound !state "prompt.clear" event
                then Form_present.Ctrl_c_key
                else if
                  (not !view.editing) && not textual
                  && Tui_app.bound !state "app.exit" event
                then Form_present.Ctrl_d_key
                else if
                  Tui_notty.is_ctrl 'c' event
                  || Tui_notty.is_ctrl 'd' event
                then Form_present.Char_key ""
                else if Tui_app.event_key_string event = Some "shift+tab"
                then Form_present.Shift_tab_key
                else
                  match Tui_notty.dialog_key_of_event event with
                  | Tui_dialog.Tab -> Form_present.Tab_key
                  | Tui_dialog.Up -> Form_present.Up_key
                  | Tui_dialog.Down -> Form_present.Down_key
                  | Tui_dialog.Enter -> Form_present.Enter_key
                  | Tui_dialog.Escape -> Form_present.Escape_key
                  | Tui_dialog.Backspace -> Form_present.Backspace_key
                  | Tui_dialog.Left -> Form_present.Left_key
                  | Tui_dialog.Right -> Form_present.Right_key
                  | Tui_dialog.Ctrl_c -> Form_present.Ctrl_c_key
                  | Tui_dialog.Ctrl_d -> Form_present.Ctrl_d_key
                  | Tui_dialog.Char " " -> Form_present.Space_key
                  | Tui_dialog.Char text -> Form_present.Char_key text
                  | _ -> Form_present.Char_key ""
              in
              if key = Form_present.Char_key "" then wait ()
              else
                let next, outcome = Form_present.step_view !view key in
                (* the review scrollbox clamps scrollBy at its
                   content end; clamp the stored offset so a
                   down-overshoot does not swallow the next up
                   keys (the paint clamp alone remembers it) *)
                view := Tui_app.clamp_form_review_scroll !state next;
                (match outcome with
                | Some outcome -> finish outcome
                | None -> wait ())
      in
      wait ())
    in
    Form_present.presenter := Some form_presenter;
    (try
       let last_session_id =
         ref (Session.id (Tui_app.tui !state).Tui.session)
       in
       let notify_session_changed () =
         let session = (Tui_app.tui !state).Tui.session in
         if Session.id session <> !last_session_id then begin
           last_session_id := Session.id session;
           (* goal.tsx createEffect on sessionID: clear, then load;
              the refresh below is the load, so the previous
              session's goal never shows on the new one *)
           state := Tui_app.set_goal !state None;
           hooks.on_session_changed session;
           refresh ()
         end
       in
       let needs_draw = ref true in
       (* goal.tsx rpc changed subscription: apply the current
          session's change at once, ignore other sessions' *)
       let apply_goal_changed () =
         let before = !state in
         state := Tui_app.apply_goal_changed !state;
         (* btw.tsx: a landed side-question answer opens its
            dialog (or toasts the error) on the same tick *)
         state := Tui_app.apply_btw_results !state;
         if !state != before then needs_draw := true
       in
       (* Idle CPU: only paint when something changed. The old
          loop force-drew the full frame on every 500ms poll;
          with a long transcript that alone was ~5% CPU at rest
          (official idles ~1%). Events, animation, toast expiry,
          terminal output and landed async data mark dirty. *)
       (* one-event stash for motion coalescing below *)
       let pending_event = ref None in
       (* last input event or busy tick: idle compaction
          (Gc_policy.idle_tick) only runs once this is old enough,
          so its stop-the-world pause never lands on a keypress or
          a streaming frame *)
       let last_activity = ref (Unix.gettimeofday ()) in
       let resume_attempted : (string, unit) Hashtbl.t = Hashtbl.create 8 in
       let last_foreign_check = ref 0. in
       (* background-work completion: the notice + wake turn
          land in the store from another thread, often inside
          one foreign-check interval, so the foreign reload
          below never saw the claim active and the transcript
          stayed stale (footer pill gone, no Shell finished
          row).  After background work ends, reload the
          current session for a short window to catch the
          synthetic notice and its wake turn. *)
       let bg_was_active = ref false in
       let drain_was_active = ref false in
       let bg_reload_until = ref 0. in
      (* Single action executor for every surface that can produce
         a dialog/panel action: the idle loop, the busy drive's
         pending queue (applied at settle, some immediately), the
         permission ask wait and the form/question presenter
         navigation. Each surface used to keep its own partial
         match with a catch-all drop, so actions that worked idle
         silently died busy or behind a blocker (goal r/x was the
         reported case; export/workspace/secret/stash/connect/
         composer-interrupt and friends were the same class).
         Returns false only when the caller should stop looping
         (on_command declined). [idle] gates the two actions that
         must not run mid-turn/behind a blocker: goal resume
         drives a turn only from idle (elsewhere the synthetic
         steers the running turn), and the external editor
         suspends the terminal, so non-idle it queues for the
         idle loop instead of fighting the drive ticker. *)
      let execute_action ~idle action =
        match action with
        | Tui_app.Exit -> raise Exit_loop
        | Tui_app.Continue | Tui_app.Permission_reply _ -> true
        | Tui_app.Interrupt ->
            let sent =
              Tui_app.drive_interrupt
                (Session.id (Tui_app.tui !state).Tui.session)
            in
            state :=
              Tui_app.show_toast !state
                (Tui_screens.toast_make
                   ~variant:Tui_screens.Toast_info ~duration_ms:5000
                   (if sent then "Interrupt requested."
                    else
                      "Interrupt could not be delivered — the \
                       other terminal may have already finished."));
            needs_draw := true;
            true
        | Tui_app.Background ->
            let current_id =
              Session.id (Tui_app.tui !state).Tui.session
            in
            let backgrounded =
              Background_jobs.background_all current_id
            in
            if backgrounded <> [] then
              state :=
                {
                  !state with
                  queued =
                    !state.queued
                    @ [
                        {
                          Tui_app.pending_session_id = current_id;
                          pending_id =
                            "msg_" ^ Message.Identifier.ascending ();
                          pending_text =
                            Background_jobs.background_synthetic_text
                              backgrounded;
                          pending_files = [];
                          pending_mentions = [];
                          pending_delivery = Tui_app.Steer;
                          pending_admitted_at = Message.now_ms ();
                        };
                      ];
                };
            true
        | Tui_app.Submit text ->
            state := Tui_app.queue_submitted !state text;
            true
        | Tui_app.Goal_command "resume" when not idle ->
            execute_goal_command "resume";
            true
        | Tui_app.Open_editor _ when not idle ->
            idle_action_queue := !idle_action_queue @ [ action ];
            state :=
              Tui_app.show_toast !state
                (Tui_screens.toast_make
                   ~variant:Tui_screens.Toast_info ~duration_ms:5000
                   "Editor queued \xe2\x80\x94 opens when this turn \
                    finishes");
            true
         | Shell_command command ->
             ignore (hooks.on_shell command);
             refresh ();
             true
         | Terminal_input bytes ->
             (match !pty_current with
              | Some id -> ignore (Pty.write pty_registry id bytes)
              | None -> ());
             true
         | Terminal_resize (cols, rows) ->
             (match !pty_current with
              | Some id ->
                  ignore
                    (Pty.update pty_registry id ~title:None
                       ~size:(Some (cols, rows)))
              | None -> ());
             true
         | Command command ->
             let starts prefix =
               String.length command > String.length prefix
               && String.sub command 0 (String.length prefix) = prefix
             in
             let arg prefix =
               String.sub command (String.length prefix)
                 (String.length command - String.length prefix)
             in
             if starts "plugin.command:" && not idle then begin
               (* panel opens immediately mid-turn on its own
                  thread; streaming/ticker keep running, the
                  dialog presenter pauses the drive poller via
                  terminal-ask. Duplicate opens while one panel
                  runs are dropped, not queued behind settle. *)
               if plugin_command_try_acquire () then
                 (try
                    ignore
                      (Thread.create
                      (fun () ->
                        Fun.protect
                          ~finally:plugin_command_release
                          (fun () ->
                            try
                              ignore
                                (!execute_action_ref ~idle:true
                                   action)
                            with
                            | Exit_loop ->
                                (* frontend-mode request: pending_mode
                                   is set; the idle loop exits on it
                                   once this thread releases (below),
                                   instead of the request being lost
                                   or firing stale on a later quit *)
                                ()
                            | exn ->
                                Tui_app.with_state_lock (fun () ->
                                    state :=
                                      Tui_app.show_toast !state
                                        (Tui_screens.toast_make
                                           ~variant:
                                             Tui_screens.Toast_error
                                           ("Plugin command failed: "
                                            ^ Printexc.to_string exn)));
                                draw ~force:true ()))
                      ())
                  with exn ->
                    (* spawn failed: never leave busy stuck --
                       the idle loop now waits on it *)
                    plugin_command_release ();
                    raise exn)
               else
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_info
                        ~duration_ms:5000
                        "Plugin panel already open");
               true
             end
             else if starts "model.favorite:" then begin
              (* the command carries the provider/model pair
                 (dialogs/model.rs toggle_favorite) *)
              (match Tui_app.parse_model_favorite_command command with
               | Some (provider_id, model_id) ->
                   let enabled =
                     Model_preference.toggle_favorite
                       { Model_preference.provider_id; model_id }
                   in
                   (* new designs: marker updates in place, the
                      list does not reorder until reopened *)
                   state :=
                     Tui_app.model_favorite_toggled_identity !state
                       (provider_id, model_id) enabled
               | None -> ());
              draw ~force:true ();
              true
            end
            else if command = "session.fork" || starts "session.fork:" then begin
               draw ~force:true ();
               let before =
                 if command = "session.fork" then None
                 else Some (arg "session.fork:")
               in
               (match hooks.on_fork !state before with
                | Ok (forked, restored, entry) ->
                    state :=
                      Tui_app.fork_settled !state forked
                        ?restored_entry:entry ~restored_prompt:restored
                | Error message ->
                    state := Tui_app.fork_failed !state message);
               draw ~force:true ();
               true
             end
             else if
              starts "session.revert:" || starts "session.revert-keep-files:"
            then begin
               let keep_files = starts "session.revert-keep-files:" in
               let target =
                 if keep_files then arg "session.revert-keep-files:"
                 else arg "session.revert:"
               in
               let missing =
                 match Tui_app.message_by_id !state target with
                 | Some message ->
                     List.length
                       (Prompt_attach.restored_media_missing message)
                 | None -> 0
               in
               (match hooks.on_revert !state (not keep_files) target with
                | Ok (restored, entry) ->
                    state :=
                      Tui_app.revert_settled !state ?restored_entry:entry
                        ~restored_prompt:restored;
                    (match Prompt_attach.missing_media_warning missing with
                     | Some warning ->
                         state :=
                           Tui_app.show_toast !state
                             (Tui_screens.toast_make
                                ~variant:Tui_screens.Toast_warning warning)
                     | None -> ())
                | Error message ->
                    state :=
                      Tui_app.show_toast !state
                        (Tui_screens.toast_make
                           ~variant:Tui_screens.Toast_error
                           ~duration_ms:5000 message));
               true
             end
             else if starts "message.copy:" then begin
               (* dialogs/message.rs copy(): a failed write toasts
                  the clipboard error and the dialog stays open *)
               if not (hooks.on_copy_message !state (arg "message.copy:"))
               then
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_error
                        Tui_dialogs.copy_failed_toast);
               true
             end
             else if
               starts "plugins.toggle:" || starts "dialog.plugins.update:"
               || command = "dialog.plugins.check"
             then begin
               (match hooks.on_plugin_action command with
                | Ok entries ->
                    (* toggle/update changed the live plugin
                       set: rebuild the data snapshot so slash
                       completion, palette and slot sections
                       follow (a snapshot built while the
                       plugin was off carries none of its
                       commands, so re-enable needs this;
                       the owner gate in candidates_for covers
                       the off direction until it lands) *)
                    if
                      starts "plugins.toggle:"
                      || starts "dialog.plugins.update:"
                    then refresh ();
                    (match entries with
                     | Some entries ->
                         (* fresh backend entries are
                            authoritative: reseed the
                            optimistic toggle lists from them
                            (toggle, check and update alike),
                            and rebuild the open dialog from
                            them: leaving the pre-toggle dialog
                            snapshot up showed the Server row
                            one toggle behind (the next press
                            rebuilt from the new entries, so it
                            read inverted against the TUI row) *)
                         state :=
                           Tui_app.set_plugin_entries !state
                             (Tui_feature.sort_plugin_entries entries);
                         (match !state.Tui_app.dialog with
                          | Some (Tui_app.Plugins_list, dialog) ->
                              state :=
                                Tui_app.rebuild_plugins_dialog !state
                                  dialog
                          | _ -> ())
                     | None -> ())
                | Error message ->
                    if starts "plugins.toggle:" then
                      state :=
                        Tui_app.plugin_toggle_revert !state
                          (arg "plugins.toggle:");
                    let message =
                      if starts "plugins.toggle:" then
                        "Failed to update plugin " ^ arg "plugins.toggle:"
                      else message
                    in
                    state :=
                      Tui_app.show_toast !state
                        (Tui_screens.toast_make
                           ~variant:Tui_screens.Toast_error message));
               state := Tui_app.set_plugin_checking !state false;
               state := Tui_app.set_plugin_updating !state [];
               true
             end
             else if starts "diff.source:" || starts "diff.base:" then begin
               (* async load: a synchronous git scan here froze
                  input (no Esc) for the whole untracked walk in
                  a large repo. Paint Loading diff…, land on the
                  idle tick via apply_diff_load. *)
               incr diff_load_generation;
               let generation = !diff_load_generation in
               let snapshot = !state in
               let is_base = starts "diff.base:" in
               let value = arg (if is_base then "diff.base:" else "diff.source:") in
               state :=
                 {
                   !state with
                   screens =
                     { !state.screens with diff_loading = true };
                 };
               state := Tui_app.open_panel !state Tui_app.Diff;
               ignore
                 (Thread.create
                    (fun () ->
                      let files, detail =
                        try
                          if is_base then hooks.on_diff_base snapshot value
                          else hooks.on_diff_source snapshot value
                        with _ -> ([], Some "Diff unavailable")
                      in
                      diff_load_slot := Some (generation, files, detail))
                    ());
               true
             end
             else if
               command = "session.terminal"
               || starts "session.terminal:"
               || command = "terminal.toggle"
             then begin
               let running_entries = running_terminal_entries in
               let existing =
                 if starts "session.terminal:" then
                   Pty.get pty_registry (arg "session.terminal:")
                 else if command = "terminal.toggle" then
                   (* toggle selects the last terminal; a new one
                      is created only when none is running *)
                   Pty.list pty_registry
                   |> List.filter (fun (i : Pty.info) ->
                          i.status = "running")
                   |> List.rev
                   |> (function [] -> None | last :: _ -> Some last)
                 else None
               in
               let info =
                 match existing with
                 | Some info -> Ok info
                 | None ->
                     Pty.create pty_registry
                       {
                         Pty.command = None;
                         args = [];
                         cwd = Some directory;
                         title = Some "Terminal";
                         env = [];
                       }
               in
               (match info with
                | Ok info ->
                    pty_current := Some info.Pty.id;
                    let attach_failed = ref false in
                    if not (Hashtbl.mem pty_attachments info.Pty.id) then
                      (match
                         Pty.attach pty_registry info.Pty.id ~cursor:(Some 0)
                           ~on_data:(fun data _cursor ->
                             Buffer.add_string pty_output data)
                           ~on_end:(fun exit_code ->
                             if !pty_current = Some info.Pty.id then
                               match exit_code with
                               | Some _ ->
                                   (* exited visible terminal is
                                      removed and the pane closes,
                                      focus back on the session *)
                                   pty_current := None;
                                   state :=
                                     Tui_app.set_terminal_entries
                                       (Tui_app.close_terminal_pane
                                          !state)
                                       (running_entries ())
                               | None ->
                                   state :=
                                     Tui_app.set_terminal_failure !state
                                       "Terminal disconnected")
                       with
                       | Ok attachment ->
                           Hashtbl.replace pty_attachments info.Pty.id
                             attachment;
                           Buffer.add_string pty_output attachment.replay;
                           attachment.activate ()
                       | Error _ -> attach_failed := true);
                    let cols, rows =
                      Tui_app.terminal_pane_size !state
                    in
                    state :=
                      Tui_app.open_terminal_pane ~id:info.Pty.id !state
                        ~title:info.Pty.title ~cols:(cols + 2) ~rows;
                    if !attach_failed then
                      state :=
                        Tui_app.set_terminal_failure !state
                          "Terminal disconnected";
                    (* claim the pane size at once: the child must
                       not keep its 80x24 spawn size until the
                       outer window happens to resize *)
                    ignore
                      (Pty.update pty_registry info.Pty.id ~title:None
                         ~size:(Some (cols, rows)));
                    state :=
                      Tui_app.set_terminal_entries !state
                        (running_entries ());
                    Pty.poll pty_registry;
                    if Buffer.length pty_output > 0 then begin
                      let output = Buffer.contents pty_output in
                      Buffer.clear pty_output;
                      state := Tui_app.feed_terminal !state output;
                      let responses =
                        Tui_app.drain_terminal_responses !state
                      in
                      if responses <> "" then
                        ignore
                          (Pty.write pty_registry info.Pty.id responses)
                    end
                | Error _message ->
                    state :=
                      Tui_app.set_toast !state
                        (Some "Unable to load terminal"));
               draw ~force:true ();
               true
             end
             else if starts "plugin.command:" then begin
               (* Hold terminal ownership for the whole dispatch,
                  not just each dialog: before the first dialog
                  opens (plugin fetching) and between dialogs, an
                  Esc must stay buffered for the panel instead of
                  reaching the drive poller as a turn interrupt,
                  and a permission/form ask must wait its turn.
                  Nested dialogs re-enter on this thread. *)
               Tui_app.begin_terminal_ask ();
               Fun.protect ~finally:Tui_app.end_terminal_ask (fun () ->
               let rest = arg "plugin.command:" in
               let id, input =
                 match String.index_opt rest '\n' with
                 | Some i ->
                     ( String.sub rest 0 i,
                       Some
                         (String.sub rest (i + 1)
                            (String.length rest - i - 1)) )
                 | None -> (rest, None)
               in
               let on_dialog = plugin_dialog_answer in
               let ( toasts,
                     theme_request,
                     layout_request,
                     mode_request,
                     permission_request,
                     model_request,
                     open_session_request ) =
                 hooks.on_plugin_command on_dialog
                   (fun toast ->
                     Tui_app.with_state_lock (fun () ->
                         show_plugin_toast toast);
                     draw ~force:true ())
                   id input
                   (Tui_app.tui !state).Tui.session.Session.id
               in
               (* Post-dispatch application runs on the panel
                  thread mid-turn: every state read-modify-write
                  below must hold the state lock or a stream merge
                  / ticker tick landing between read and write is
                  silently overwritten with the stale state. *)
               Tui_app.with_state_lock (fun () ->
               (* Generic plugin layout request (dispatch_result
                  layout): {"split": ...} splits/closes/focuses a
                  second session pane (focus swaps through
                  Activate_session, and a failed activation
                  restores the pane); {"frontend": {...}} is a
                  layout descriptor carried with a mode request
                  below, not a pane request. *)
               let frontend_descriptor =
                 match layout_request with
                 | Some (Json.Object fields) -> (
                     match
                       ( List.assoc_opt "frontend" fields,
                         List.assoc_opt "frontendRenderer" fields,
                         List.assoc_opt "split" fields )
                     with
                     | Some descriptor, _, _ -> Some descriptor
                     | None, Some _, None ->
                         (* plugin frontend renderer: whole layout
                            object carries the renderer path *)
                         Some (Json.Object fields)
                     | _ ->
                         (* pane layout request ({"split": ...},
                            optionally with its layout renderer
                            path): apply generically *)
                         let next, action =
                           Tui_app.apply_layout_request !state
                             (Json.Object fields)
                         in
                         state := next;
                         (match action with
                          | Tui_app.Activate_session session_id -> (
                              match
                                hooks.on_activate_session !state
                                  session_id
                              with
                              | Some session ->
                                  state :=
                                    Tui_app.switch_session !state
                                      session
                              | None ->
                                  state :=
                                    Tui_app.activation_failed !state
                                      session_id)
                          | _ -> ());
                         None)
                 | _ -> None
               in
               (* Generic plugin theme request (dispatch_result
                  theme): register+apply a v1 theme document, or
                  restore the theme active before a plugin applied
                  one. *)
               (match theme_request with
                | Some (Json.Object fields) -> (
                    match
                      ( List.assoc_opt "name" fields,
                        List.assoc_opt "document" fields,
                        List.assoc_opt "restore" fields,
                        List.assoc_opt "terminalMode" fields )
                    with
                    | _, _, _, Some (Json.String _mode) ->
                        (* cxu terminalMode: the store already
                           carries the new mode; re-apply the
                           embedded-terminal palette (cli fixed
                           colours / web follows the theme) *)
                        state :=
                          Tui_app.refresh_terminal_palette !state
                    | Some (Json.String name), Some document,
                      Some (Json.Bool true), _ ->
                        (* restore to a named cxu theme: register
                           its document, then apply it -- screen
                           and the plugin's cli.json agree *)
                        plugin_theme_previous := None;
                        state :=
                          Tui_app.set_themes !state
                            (Tui_themes.register_custom_theme
                               !state.Tui_app.themes name document);
                        let next, _ = Tui_app.set_theme !state name in
                        state := next
                    | Some (Json.String name), _,
                      Some (Json.Bool true), _ ->
                        plugin_theme_previous := None;
                        let next, _ = Tui_app.set_theme !state name in
                        state := next
                    | Some (Json.String name), Some document, _, _ ->
                        if !plugin_theme_previous = None then
                          plugin_theme_previous :=
                            Some !state.Tui_app.theme_name;
                        state :=
                          Tui_app.set_themes !state
                            (Tui_themes.register_custom_theme
                               !state.Tui_app.themes name document);
                        let next, _ = Tui_app.set_theme !state name in
                        state := next
                    | Some (Json.String name), None, _, _ ->
                        if !plugin_theme_previous = None then
                          plugin_theme_previous :=
                            Some !state.Tui_app.theme_name;
                        let next, _ = Tui_app.set_theme !state name in
                        state := next
                    | _, _, Some (Json.Bool true), _ -> (
                        match !plugin_theme_previous with
                        | Some previous ->
                            plugin_theme_previous := None;
                            let next, _ =
                              Tui_app.set_theme !state previous
                            in
                            state := next
                        | None -> ())
                    | _ -> ())
                | _ -> ());
               (* Generic plugin permission-mode request
                  (dispatch_result permission): "autoaccept"
                  is full access -- non-required asks are
                  auto-approved once, explicit denies and
                  required requests still prompt; "prompt"
                  asks per action. Applies live. *)
               (match permission_request with
                | Some ("prompt" | "autoaccept" as permission) ->
                    hooks.on_permission_mode permission;
                    state :=
                      Tui_app.set_auto !state
                        (permission = "autoaccept")
                | _ -> ());
               refresh ();
               (* Generic plugin model-switch request
                  (dispatch_result model): applied after the
                  refresh so a provider the plugin just synced
                  into config is in the catalog the selection
                  reads labels/variants from. *)
               (match model_request with
                | Some value -> (
                    match String.index_opt value '/' with
                    | Some i when i > 0 && i + 1 < String.length value ->
                        state :=
                          Tui_app.switch_model !state
                            ~provider:(String.sub value 0 i)
                            ~model:
                              (String.sub value (i + 1)
                                 (String.length value - i - 1))
                    | _ -> ())
                | None -> ());
               List.iter show_plugin_toast toasts;
               (* generic open-session request: switch to that
                  session's main waterfall (swarm worker live
                  view), same renderer as the coordinator *)
               (match open_session_request with
                | Some session_id -> (
                    (* on_activate_session materializes a fresh
                       session under an unknown id (tab clicks);
                       a plugin open-session names a session
                       that must already exist (a swarm worker),
                       so check existence first or a deleted
                       worker opens as a blank session instead
                       of the not-found toast *)
                    let exists =
                      session_id
                      = (Tui_app.tui !state).Tui.session.Session.id
                      || (try hooks.on_session_lookup session_id
                          with _ -> None)
                         <> None
                    in
                    match
                      if exists then
                        hooks.on_activate_session !state session_id
                      else None
                    with
                    | Some session ->
                        state :=
                          Tui_app.switch_session !state session
                    | None ->
                        (* deleted worker etc.: never silent *)
                        state :=
                          Tui_app.show_toast
                            (Tui_app.activation_failed !state
                               session_id)
                            (Tui_screens.toast_make
                               ~variant:Tui_screens.Toast_error
                               "Session not found"))
                | None -> ());
               draw ~force:true ();
               (* Generic plugin frontend-mode request: exit the
                  TUI loop; the host re-enters the requested
                  frontend (with the layout descriptor, if any)
                  on the same session. *)
               (match mode_request with
                | Some mode ->
                    pending_mode := Some (mode, frontend_descriptor);
                    raise Exit_loop
                | None -> ());
               true))
             end
             else if command = "terminal.suspend" then begin
               (* app.tsx terminal.suspend (ctrl+z, non-Windows):
                  renderer.suspend, SIGTSTP the process group,
                  resume on SIGCONT *)
               suspend_term ();
               (try Platform.Process.kill 0 Platform.Process.Tstp with Unix.Unix_error _ -> ());
               resume_term ();
               draw ~force:true ();
               true
             end
             else if command = "service.restart" then begin
               state := Tui_app.close_dialog !state;
               run_async_command ~managed:true
                 ~info:"Restarting service\xe2\x80\xa6"
                 ~success:"Service restarted" hooks.on_service_restart;
               true
             end
             else if command = "location.reload" then begin
               state := Tui_app.close_dialog !state;
               run_async_command ~info:"Reloading configuration\xe2\x80\xa6"
                 ~success:"Configuration reloaded"
                 hooks.on_location_reload;
               true
             end
             else if starts "btw:" then begin
               (* btw.tsx: pending spinner already in state; the
                  caller runs session.generate off-thread and the
                  result mailbox opens the Answer dialog -- no
                  command toast for the side question itself *)
               draw ~force:true ();
               hooks.on_command command
             end
             else begin
               (* visible feedback for commands handled by the caller
                  (compact/undo/redo/reload/restart/custom): toast
                  the command title *)
               let title =
                 match
                   List.find_opt
                     (fun c -> c.Tui_slash.id = command)
                     Tui_slash.registry
                 with
                 | Some c -> (Tui_slash.localized c).Tui_slash.title
                 | None -> command
               in
               (* routes/session session.compact: no success
                  toast, only the queued compaction row (errors
                  toast from the compact call itself) *)
               if
                 command <> "session.compact"
                 && not
                      (String.starts_with
                         ~prefix:"session.tab.closed:" command)
               then
                 state := Tui_app.set_toast !state (Some title);
               draw ~force:true ();
               hooks.on_command command
             end
         | Activate_session session_id ->
             (match hooks.on_activate_session !state session_id with
              | Some session ->
                  state := Tui_app.switch_session !state session
              | None ->
                  state :=
                    Tui_app.activation_failed !state session_id);
             true
         | Palette_session_lookup session_id ->
             draw ~force:true ();
             ignore
               (Thread.create
                  (fun () ->
                    palette_lookup_slot :=
                      Some
                        ( session_id,
                          try hooks.on_session_lookup session_id
                          with _ -> None ))
                  ());
             true
         | Model_selected value ->
             (* local.model.set(..., { recent: true }) /
                cycleFavorite: persist + in-memory recent rank.
                The pair is the state's selected provider/model:
                the joined value alone cannot split "a/b"+"c"
                from "a"+"b/c" *)
             let tui = Tui_app.tui !state in
             if tui.Tui.provider ^ "/" ^ tui.Tui.model = value then begin
               Model_preference.add_recent
                 {
                   Model_preference.provider_id = tui.Tui.provider;
                   model_id = tui.Tui.model;
                 };
               state :=
                 Tui_app.with_recent_model_identity !state
                   (tui.Tui.provider, tui.Tui.model)
             end;
             hooks.on_model_selected value;
             true
         | Model_selected_variant (value, variant) ->
             (* dialogs/model.rs choose_variant: recent entry, the
                variant saved under the model's own key, then the
                model selection hook *)
             let tui = Tui_app.tui !state in
             if tui.Tui.provider ^ "/" ^ tui.Tui.model = value then begin
               let model =
                 {
                   Model_preference.provider_id = tui.Tui.provider;
                   model_id = tui.Tui.model;
                 }
               in
               Model_preference.add_recent model;
               Model_preference.save_variant model (Some variant);
               state :=
                 Tui_app.with_recent_model_identity !state
                   (tui.Tui.provider, tui.Tui.model)
             end;
             hooks.on_model_selected value;
             true
         | Model_cycled value ->
             hooks.on_model_selected value;
             true
         | Agent_selected value ->
             hooks.on_agent_selected value;
             true
         | Theme_selected value ->
             hooks.on_theme_selected value;
             true
         | Connect_selected value ->
             state := hooks.on_connect_selected !state value;
             true
         | Connect_prompt_warning ->
             state := hooks.on_connect_prompt_warning !state;
             true
         | ( Connect_method_selected _ | Connect_key_submit _
           | Connect_account_activate _ | Connect_account_rename _
           | Connect_account_delete _ | Connect_oauth_open _
           | Connect_oauth_copy _ | Connect_oauth_complete _
           | Connect_form_answer _ ) as action ->
             draw ~force:true ();
             state := hooks.on_connect_action !state action;
             let next, active = hooks.on_connect_poll !state in
             state := next;
             connect_polling := active;
             true
         | Composer_select (tab, index) ->
             (* Only Subagents entries are sessions; Shell output /
                Jobs select are handled in the tab components
                (shell-tab.tsx DialogShellOutput) -- never activate
                a job id as a session. *)
             (match tab with
              | Tui_sidebar.Subagents -> (
                  match
                    List.nth_opt
                      (Option.value
                         (List.assoc_opt tab (!state).composer.entry_ids)
                         ~default:[])
                      index
                  with
                  | Some session_id -> (
                      match hooks.on_activate_session !state session_id with
                      | Some session ->
                          state := Tui_app.switch_session !state session
                      | None ->
                          state :=
                            Tui_app.activation_failed !state session_id)
                  | None -> ())
              | _ -> ());
             true
         | Composer_interrupt (tab, index) ->
             (match
                List.nth_opt
                  (Option.value
                     (List.assoc_opt tab (!state).composer.entry_ids)
                     ~default:[])
                  index
              with
              | Some id -> (
                  match tab with
                  | Tui_sidebar.Subagents ->
                      (* subagents-tab.tsx interrupt: interrupt the
                         session and cancel every owned job in its
                         tree (descendant subagent drives, shell /
                         media jobs, codemode scripts) *)
                      List.iter
                        (fun member ->
                          ignore (Session_execution.interrupt member);
                          List.iter
                            (fun (job : Background_jobs.job) ->
                              if job.status = Background_jobs.Running then
                                ignore
                                  (Background_jobs.cancel_any ~quiet:false
                                     job.id))
                            (Background_jobs.list member);
                          List.iter
                            (fun (job : Codemode_exec.job_info) ->
                              ignore
                                (Codemode_exec.cancel_job ~quiet:false
                                   job.id))
                            (Codemode_exec.running_jobs member))
                        (Tui_app.subagent_subtree_ids !state id)
                  | Tui_sidebar.Shell ->
                      ignore (Background_jobs.cancel_any ~quiet:false id)
                  | Tui_sidebar.Jobs ->
                      (* jobs-tab.tsx cancel: experimental.job.cancel
                         covers codemode and media jobs alike; a
                         user cancel is not quiet, the cancelled
                         notice still arrives *)
                      if not (Codemode_exec.cancel_job ~quiet:false id) then
                        ignore (Background_jobs.cancel_any ~quiet:false id)
                  | Tui_sidebar.Terminals -> ())
              | None -> ());
             true
         | Variant_selected variant ->
             let tui = (!state).live.app.tui in
             if tui.Tui.provider <> "" && tui.Tui.model <> "" then
               Model_preference.save_variant
                 {
                   Model_preference.provider_id = tui.Tui.provider;
                   model_id = tui.Tui.model;
                 }
                 variant;
             true
         | Mcp_selected _ | Skill_selected _
         | Setting_open_picker _ -> true
         | Setting_changed (id, value) -> (
             (* frame/mod.rs follow_sidebar_setting: a config
                change clears the toggle's layout override *)
             if id = "session.sidebar" then
               Tui_sidebar.save_layout_value "sidebar" Json.Null;
             match hooks.on_setting_changed id value with
             | Some message, Some revert ->
                 state :=
                   Tui_app.setting_save_failed !state revert message
             | Some message, None ->
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_error message)
             | None, _ -> ());
             true
         | Mcp_toggle name ->
             (* the loading mark (added by the toggle step) stays
                until the call settles on an idle tick *)
             let slot = ref None in
             Mutex.lock mcp_toggle_mutex;
             mcp_toggles := !mcp_toggles @ [ (name, slot) ];
             Mutex.unlock mcp_toggle_mutex;
             hooks.on_mcp_toggle name (fun error -> slot := Some error);
             true
         | Mcp_sign_in (integration, server) ->
             state := hooks.on_mcp_sign_in !state integration server;
             let next, active = hooks.on_connect_poll !state in
             state := next;
             connect_polling := active;
             true
         | Debug_copy text ->
             if not (hooks.on_debug_copy text) then
               state := Tui_app.debug_copy_failed !state;
             true
         | Rename_submit (session_id, title) ->
             (* routes/session rename run is a void async client
                call in the original; ours persisted synchronously
                on the loop, queueing behind swarm settles, and
                bare /rename gave no sign while the title model
                ran (user 2026-12-26: rename works, just slow).
                Named titles already show optimistically; bare
                says it is generating; both settle off-loop. *)
             if title = "" then
               state :=
                 Tui_app.show_toast !state
                   (Tui_screens.toast_make
                      ~variant:Tui_screens.Toast_info
                      ~duration_ms:30000 "Generating title…");
             let slot = ref None in
             Mutex.lock rename_mutex;
             rename_results := !rename_results @ [ slot ];
             Mutex.unlock rename_mutex;
             ignore
               (Thread.create
                  (fun () ->
                    slot :=
                      Some
                        (match
                           hooks.on_rename_submit session_id title
                         with
                         | Ok () -> None
                         | Error message -> Some message
                         | exception e ->
                             Some (Printexc.to_string e)))
                  ());
             true
         | Session_delete session_id ->
             (match hooks.on_session_delete session_id with
              | Ok () -> ()
              | Error message ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~variant:Tui_screens.Toast_error ~duration_ms:5000
                         ("Failed to delete session: " ^ message)));
             true
         | Session_pin_toggle session_id ->
             hooks.on_session_pin_toggle session_id;
             true
         | Session_all_projects all_projects ->
             hooks.on_session_all_projects all_projects;
             true
         | Secret_submit (name, value) ->
             (match hooks.on_secret_submit name value with
              | Ok () ->
                  state :=
                    Tui_app.set_toast !state
                      (Some (name ^ " is now set"))
              | Error message ->
                  state := Tui_app.set_toast !state (Some message));
             true
         | Secret_remove name ->
             (match hooks.on_secret_remove name with
              | Ok () ->
                  state :=
                    Tui_app.set_toast !state (Some (name ^ " removed"))
              | Error message ->
                  state := Tui_app.set_toast !state (Some message));
             true
         | Open_selected target ->
             (match hooks.on_open_selected target with
              | Some session ->
                  state := Tui_app.switch_session !state session
              | None -> ());
             true
         | Open_new_worktree (project_id, name) ->
             (match hooks.on_open_new_worktree project_id name with
              | Ok session ->
                  state := Tui_app.switch_session !state session
              | Error message ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~title:
                           Tui_screens.open_creating_worktree_failed_title
                         ~variant:Tui_screens.Toast_error message));
             true
         | Experiment_changed (id, next) ->
             hooks.on_experiment_changed id next;
             true
         | Stash_push entry -> (
             match hooks.on_stash_push entry with
             | entries ->
                 (* resetComposer + mode normal, once the push lands *)
                 state :=
                   Tui_app.apply_stash_entries
                     {
                       !state with
                       input =
                         Tui_input.fresh !state.Tui_app.input;
                     }
                     entries;
                 true
             | exception Failure message ->
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_error message);
                 true)
         | Stash_pop -> (
             match hooks.on_stash_pop () with
             | entry, entries ->
                 state := Tui_app.apply_stash_entries !state entries;
                 (match entry with
                  | Some entry ->
                      state := Tui_app.restore_stash_prompt !state entry
                  | None -> ());
                 true
             | exception Failure message ->
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_error message);
                 true)
         | Stash_selected stash_id -> (
             match
               hooks.on_stash_selected stash_id
                 !state.Tui_app.screens.Tui_screens.stash_entries
             with
             | entry, entries ->
                 state := Tui_app.apply_stash_entries !state entries;
                 (match entry with
                  | Some entry ->
                      state := Tui_app.restore_stash_prompt !state entry
                  | None -> ());
                 true
             | exception Failure message ->
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_error message);
                 true)
         | Stash_delete stash_id -> (
             match
               hooks.on_stash_delete stash_id
                 !state.Tui_app.screens.Tui_screens.stash_entries
             with
             | entries ->
                 state := Tui_app.apply_stash_entries !state entries;
                 true
             | exception Failure message ->
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_error message);
                 true)
         | Update_action action ->
             (match action with
              | Tui_screens.Update_skip ->
                  (* context/update-notification.tsx dismiss():
                     history persists, the home slot hides *)
                  persist_update_dismiss ();
                  state := { !state with Tui_app.update_dismissed = true }
              | Tui_screens.Update_install -> (
                  (* install(): installing state, updater.apply off
                     the UI thread, then installed (epilogue armed)
                     or failed with the error message *)
                  match
                    Tui_screens.update_install_start
                      !state.Tui_app.screens.Tui_screens.update_state
                  with
                  | None -> ()
                  | Some installing ->
                      let version =
                        match installing with
                        | Tui_screens.Update_installing version -> version
                        | _ -> ""
                      in
                      let set_update update_state =
                        Tui_app.with_state_lock (fun () ->
                            state :=
                              {
                                !state with
                                Tui_app.update_active =
                                  Tui_screens.update_active_on_change
                                    ~old_state:
                                      !state.Tui_app.screens
                                        .Tui_screens.update_state
                                    ~new_state:update_state
                                    !state.Tui_app.update_active;
                                Tui_app.screens =
                                  {
                                    !state.Tui_app.screens with
                                    Tui_screens.update_state;
                                  };
                              })
                      in
                      set_update installing;
                      ignore
                        (Thread.create
                           (fun () ->
                             let result =
                               match !update_apply_hook with
                               | Some apply -> (
                                   try apply version
                                   with exn ->
                                     Error (Printexc.to_string exn))
                               | None ->
                                   Error
                                     "Could not detect the installation \
                                      method. Update with your package \
                                      manager or download the latest \
                                      release."
                             in
                             match result with
                             | Ok () ->
                                 epilogue_updated_version :=
                                   Some version;
                                 set_update
                                   (Tui_screens.update_install_done
                                      version)
                             | Error message ->
                                 set_update
                                   (Tui_screens.update_install_failed
                                      message))
                           ()))
              | Tui_screens.Update_restart ->
                  (* restart(): exit only; the epilogue tells the
                     user to run opencode for the new version *)
                  if
                    Tui_screens.update_restart
                      !state.Tui_app.screens.Tui_screens.update_state
                  then raise Exit_loop
              | Tui_screens.Update_none -> ());
             hooks.on_update_action action;
             true
         | Workspace_delete directory ->
             hooks.on_workspace_delete directory;
             (match hooks.on_refresh_data `Full with
              | Some data -> state := refresh_data !state data
              | None -> ());
             state :=
               {
                 !state with
                 Tui_app.workspace_removing = None;
                 workspace_to_delete = None;
               };
             state := Tui_app.open_dialog !state Tui_app.Workspaces;
             true
         | Workspace_refresh ->
             hooks.on_workspace_refresh ();
             (match hooks.on_refresh_data `Full with
              | Some data -> state := refresh_data !state data
              | None -> ());
             state := Tui_app.open_dialog !state Tui_app.Workspaces;
             true
         | Workspace_selected selection ->
             (* prompt/move.tsx selectWorkspace: paint the
                creating progress before the synchronous
                creation; finishSubmit clears the staged
                destination and progress either way *)
             if (!state).Tui_app.move_progress <> None then
               draw ~force:true ();
             (match hooks.on_workspace_move !state `Select selection with
              | Ok session ->
                  state :=
                    Tui_app.switch_session
                      {
                        !state with
                        Tui_app.workspace_recovery = false;
                        move_destination = None;
                        move_progress = None;
                        move_progress_since = None;
                      }
                      session
              | Error message ->
                  let title =
                    match selection with
                    | Worktree.New _ -> "Creating workspace failed"
                    | Worktree.Directory _ -> "Failed to move session"
                  in
                  state :=
                    Tui_app.show_toast
                      {
                        !state with
                        Tui_app.move_destination = None;
                        move_progress = None;
                        move_progress_since = None;
                      }
                      (Tui_screens.toast_make ~title
                         ~variant:Tui_screens.Toast_error message));
             true
         | Workspace_staged_submit staged ->
             (* prompt/index.tsx submitInner getDirectory: paint
                "Creating worktree..." before the synchronous
                creation, then "Creating session..." while the
                entry replays in the fresh session; failure
                restores the entry unrecorded *)
             draw ~force:true ();
             (match
                hooks.on_workspace_move !state `Select
                  staged.Tui_app.staged_selection
              with
              | Ok session ->
                  state :=
                    Tui_app.switch_session
                      { !state with Tui_app.workspace_recovery = false }
                      session;
                  state :=
                    {
                      !state with
                      Tui_app.move_progress =
                        Some Worktree.move_progress_creating_session;
                    };
                  draw ~force:true ();
                  (* move.tsx startSubmit: shell/ordinary entries
                     paint "Submitting prompt" before the replay;
                     a server command keeps "Creating session" *)
                  let started =
                    Tui_app.staged_submit_start !state staged
                  in
                  if
                    started.Tui_app.move_progress
                    <> (!state).Tui_app.move_progress
                  then begin
                    state := started;
                    draw ~force:true ()
                  end;
                  let next, action =
                    Tui_app.complete_staged_submit !state staged
                  in
                  state := next;
                  ignore (!execute_action_ref ~idle:false action)
              | Error message ->
                  state := Tui_app.fail_staged_submit !state staged message);
             true
         | Workspace_move directory ->
             (match
                hooks.on_workspace_move !state `Move
                  (Worktree.Directory
                     { directory; subdirectory = false })
              with
              | Ok session ->
                  state :=
                    Tui_app.switch_session
                      { !state with Tui_app.workspace_recovery = false }
                      session
              | Error message ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~title:"Failed to move session"
                         ~variant:Tui_screens.Toast_error message));
             true
         | Cd_directory directory -> (
             (* prompt/index.tsx pendingDirectory: paint the
                pending label before the (synchronous) change *)
             if (!state).Tui_app.pending_directory <> None then
               draw ~force:true ();
             match hooks.on_cd_directory !state directory with
             | Ok session ->
                 state :=
                   Tui_app.switch_session
                     (Tui_app.clear_pending_directory !state) session;
                 (match hooks.on_refresh_data `Full with
                  | Some data -> state := refresh_data !state data
                  | None -> ());
                 true
             | Error message ->
                 state :=
                   Tui_app.show_toast
                     (Tui_app.clear_pending_directory !state)
                     (Tui_screens.toast_make
                        ~title:"Failed to change directory"
                        ~variant:Tui_screens.Toast_error message);
                 true)
         | Automations_fetch directory ->
             start_automations_fetch directory;
             true
         | Automation_action (id, act) ->
             let act =
               match act with
               | Tui_app.Automation_run -> `Run
               | Tui_app.Automation_delete -> `Delete
               | Tui_app.Automation_toggle -> (
                   match (!state).Tui_app.automations with
                   | Some view -> (
                       match
                         Tui_automations.row_by_id view.av_list id
                       with
                       | Some row
                         when row.Tui_automations.status
                              = Tui_automations.Paused ->
                           `Resume
                       | _ -> `Pause)
                   | None -> `Pause)
             in
             let slot = ref None in
             Mutex.lock automations_mutex;
             automations_actions :=
               !automations_actions @ [ (id, slot) ];
             Mutex.unlock automations_mutex;
             hooks.on_automation_action id act (fun result ->
                 slot := Some result);
             true
         | Working_directory_copy directory ->
             state :=
               Tui_app.set_working_directory_copy_result !state
                 (Tui_effects.copy_to_clipboard directory);
             true
         | Working_directory_reveal directory ->
             (* working_directory.rs: close first, spawn failure
                toasts the error *)
             if not (Tui_effects.open_url directory) then
               state :=
                 Tui_app.show_toast !state
                   (Tui_screens.toast_make
                      ~variant:Tui_screens.Toast_error
                      ("Failed to open " ^ directory));
             true
         | Directory_recent_remove directory ->
             hooks.on_directory_recent_remove directory;
             true
         | Onboarding_dismiss ->
             Tui_sidebar.dismiss_onboarding ();
             true
         | Sidebar_mcp_open_changed open_ ->
             Tui_sidebar.save_mcp_open open_;
             true
         | Sidebar_todo_open_changed open_ ->
             Tui_sidebar.save_todo_open open_;
             true
         | Sidebar_usage_open_changed open_ ->
             Tui_sidebar.save_usage_open open_;
             true
         | Sidebar_usage_subagents_open_changed open_ ->
             Tui_sidebar.save_usage_subagents_open open_;
             true
         | Sidebar_compaction_open_changed open_ ->
             Tui_sidebar.save_compaction_open open_;
             true
         | Sidebar_subagents_open_changed open_ ->
             Tui_sidebar.save_subagents_open open_;
             true
         | Token_price_open model ->
             token_price_panel model;
             true
         | Layout_changed writes ->
             List.iter
               (fun (key, value) -> Tui_sidebar.save_layout_value key value)
               writes;
             true
         | Plugin_panel_close_layout writes ->
             hooks.on_plugin_panel_close ();
             List.iter
               (fun (key, value) -> Tui_sidebar.save_layout_value key value)
               writes;
             true
         | Plugin_panel_close ->
             hooks.on_plugin_panel_close ();
             true
         | Plugin_panel_close_setting (id, value) -> (
             hooks.on_plugin_panel_close ();
             match hooks.on_setting_changed id value with
             | Some message, Some revert ->
                 state :=
                   Tui_app.setting_save_failed !state revert message
             | Some message, None ->
                 state :=
                   Tui_app.show_toast !state
                     (Tui_screens.toast_make
                        ~variant:Tui_screens.Toast_error message)
             | None, _ -> ());
             true
         | Toast_open_session session_id ->
             (match hooks.on_activate_session !state session_id with
              | Some session ->
                  state := Tui_app.switch_session !state session
              | None ->
                  state :=
                    Tui_app.activation_failed !state session_id);
             true
         | Workspace_new | Error_back | Toast_action _ -> true
         | Shell_copy (_, text) | Error_copy text ->
             ignore (Tui_effects.copy_to_clipboard text);
             true
         | Open_url url ->
             ignore (Tui_effects.open_url url);
             true
         | Go_connect_open url ->
             (* dialogs/go_upsell.rs open() / dialog-go-upsell.tsx
                open(): a failed browser open toasts, unlike the
                subscribe link above, whose failure is ignored *)
             if not (Tui_effects.open_url url) then
               state :=
                 Tui_app.show_toast !state
                   (Tui_screens.toast_make
                      ~variant:Tui_screens.Toast_error
                      Connect.could_not_open_browser);
             true
         | Go_upsell_action "subscribe" ->
             ignore (Tui_effects.open_url Tui_screens.go_url);
             (* dialogs/go_upsell.rs connect(): the device
                sign-in starts beside the subscribe link *)
             draw ~force:true ();
             state :=
               hooks.on_connect_action !state
                 (Tui_app.Go_upsell_action "subscribe");
             let next, active = hooks.on_connect_poll !state in
             state := next;
             connect_polling := active;
             true
         | Go_connect_cancel ->
             state :=
               hooks.on_connect_action !state Tui_app.Go_connect_cancel;
             true
         | Go_connect_copy text ->
             (* dialogs/go_upsell.rs copy() via integration
                copy_oauth: "Copied to clipboard" (info) on
                success, its own failure wording on error *)
             let ok = Tui_effects.copy_to_clipboard text in
             state :=
               Tui_app.show_toast !state
                 (Tui_screens.toast_make
                    ~variant:
                      (if ok then Tui_screens.Toast_info
                       else Tui_screens.Toast_error)
                    (if ok then Connect.copied_to_clipboard
                     else Connect.go_copy_failed));
             true
         | Btw_copy text | Execute_copy (_, text) ->
             ignore (Tui_effects.copy_to_clipboard text);
             true
         | Copy_selection text ->
             (* features/selection.ts write(): a failed clipboard
                write toasts the error instead of the optimistic
                "Copied to clipboard" (toast_show replaces it) *)
             if Tui_effects.copy_to_clipboard text then true
             else begin
               state :=
                 Tui_app.show_toast !state
                   (Tui_screens.toast_make
                      ~variant:Tui_screens.Toast_error
                      "Clipboard write failed");
               true
             end
         | Export_result_copy text ->
             (* dialog-export-result.tsx copy(): the copied check
                only sticks once the clipboard write resolves; a
                failure toasts the error and stays "copy path" *)
             if Tui_effects.copy_to_clipboard text then true
             else begin
               state :=
                 Tui_app.show_toast
                   (Tui_app.set_export_copied !state false)
                   (Tui_screens.toast_make
                      ~variant:Tui_screens.Toast_error
                      "Failed to copy to clipboard");
               true
             end
         | Copy_with_toast (text, success, failure) ->
             (* routes/session copy commands toast success only
                after the clipboard write resolves *)
             let ok = Tui_effects.copy_to_clipboard text in
             state :=
               Tui_app.show_toast !state
                 (Tui_screens.toast_make
                    ~variant:
                      (if ok then Tui_screens.Toast_success
                       else Tui_screens.Toast_error)
                    (if ok then success else failure));
             true
         | Paste_clipboard ->
             (* ctrl+v prompt.paste: bounded clipboard read, image
                chip or text paste; never blocks past the timeout *)
             (match Prompt_attach.read_clipboard_result () with
              | Prompt_attach.Clipboard_content content ->
                  let next, _ = Tui_app.apply_clipboard !state content in
                  state := next
              | result -> (
                  (* clipboard.ts read() throws timed-out /
                     unsupported / limit-exceeded; the paste
                     command surfaces it as an error toast *)
                  match Prompt_attach.clipboard_read_error result with
                  | Some message ->
                      state :=
                        Tui_app.show_toast !state
                          (Tui_screens.toast_make
                             ~variant:Tui_screens.Toast_error message)
                  | None -> ()));
             true
         | Go_upsell_action "don't show again" ->
             (try
                let path =
                  Filename.concat
                    (try Sys.getenv "HOME" with Not_found -> ".")
                    ".local/state/opencode/go-upsell.json"
                in
                (* dialogs/go_upsell.rs dont_show_again: the draft
                   only gains dontShow; lastSeenAt (and any other
                   stored field) is left as it was *)
                let stored =
                  try
                    let ic = open_in path in
                    let text =
                      really_input_string ic (in_channel_length ic)
                    in
                    close_in ic;
                    match Json.parse text with
                    | Ok json -> json
                    | Error _ -> Json.Object []
                  with _ -> Json.Object []
                in
                ignore
                  (Sys.command
                     ("mkdir -p " ^ Filename.quote (Filename.dirname path)));
                let oc = open_out path in
                output_string oc
                  (Json.to_string
                     (Tui_screens.go_upsell_dont_show_json stored));
                close_out oc
              with _ -> ());
             true
         | Export_confirm (options, action) ->
             (* routes/session session.export: markdown is
                formatSessionTranscript(thinking, tools), json is
                the export payload (sanitize option); copy writes
                the clipboard, export writes
                session-<uuid>.<md|json> under temp/project and
                shows DialogExportResult *)
             let session = (Tui_app.tui !state).Tui.session in
             (try
                let content =
                  match options.Tui_screens.export_format with
                  | Tui_screens.Export_markdown ->
                      Session_cmd.format_session_transcript
                        ~thinking:options.export_thinking
                        ~tools:options.export_tools session
                        (Session.history session)
                  | Tui_screens.Export_json ->
                      Session_cmd.export
                        {
                          Session_cmd.session;
                          project_id = session.Session.projectID;
                          directory;
                        }
                        ~sanitize:options.export_sanitize ()
                in
                if action = "copy" then begin
                  (* routes/session session.export copy: a failed
                     clipboard write lands in the catch ("Failed
                     to export session"), never the success toast *)
                  if not (Tui_effects.copy_to_clipboard content) then
                    failwith "clipboard";
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~variant:Tui_screens.Toast_success
                         (I18n.tr "Copied to clipboard"))
                end
                else begin
                  let dir =
                    match options.export_location with
                    | Tui_screens.Export_temp -> Filename.get_temp_dir_name ()
                    | Tui_screens.Export_project -> directory
                  in
                  let ext =
                    match options.export_format with
                    | Tui_screens.Export_markdown -> "md"
                    | Tui_screens.Export_json -> "json"
                  in
                  let path =
                    Filename.concat dir
                      (Printf.sprintf "session-%s.%s"
                         (Service.random_uuid ()) ext)
                  in
                  (* writeExport: mkdir(dirname, recursive) first *)
                  let rec mkdir_p path =
                    if
                      path <> "/" && path <> "." && path <> ""
                      && not (Sys.file_exists path)
                    then begin
                      mkdir_p (Filename.dirname path);
                      try Unix.mkdir path 0o755
                      with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
                    end
                  in
                  mkdir_p dir;
                  let oc = open_out_bin path in
                  output_string oc content;
                  close_out oc;
                  state := Tui_app.open_export_result !state path
                end
              with _ ->
                state :=
                  Tui_app.show_toast !state
                    (Tui_screens.toast_make
                       ~variant:Tui_screens.Toast_error
                       "Failed to export session"));
             true
         | Goal_command "resume" -> (
             (* Idle resume must drive a turn: executing the hook
                alone admitted the resume synthetic and flipped
                the goal Active, but nothing woke a drive, so the
                dialog showed Active and the session never
                continued. Route through the typed /goal path,
                whose transport executes the command and drives
                the kickoff synthetic. *)
             let next, action =
               Tui_app.submit_prompt !state "/goal resume"
             in
             state := next;
             (match action with
              | Tui_app.Submit prompt ->
                  draw ~force:true ();
                  drive prompt;
                  refresh ()
              | _ -> execute_goal_command "resume");
             draw ~force:true ();
             true)
         | Goal_command text -> (
             execute_goal_command text;
             draw ~force:true ();
             true)
         | Go_upsell_action _
         | Alert_confirm | Export_result_close
         | Workspace_changes_choice _ | Workspace_changes_cancel ->
             true
         | Error_investigate prompt ->
             state :=
               {
                 !state with
                 input =
                   {
                     (Tui_input.fresh !state.input) with
                     text = prompt;
                     cursor = String.length prompt;
                   };
               };
             true
         | Open_editor text ->
             let result =
               Tui_input.open_editor ~cwd:directory ~suspend:suspend_term
                 ~resume:resume_term text
             in
             (match result with
              | Ok content ->
                  let input =
                    Tui_input.apply_editor_result !state.input content
                  in
                  state :=
                    {
                      !state with
                      input =
                        (* restoreExtmarksFromPrompt after the
                           editor result realigns the chips *)
                        {
                          input with
                          Tui_input.files =
                            Tui_app.restore_prompt_files input.files;
                        };
                    }
              | Error message ->
                  state :=
                    Tui_app.show_toast !state
                      (Tui_screens.toast_make
                         ~title:"Failed to open editor"
                         ~variant:Tui_screens.Toast_error message));
             true
      in
      execute_action_ref := execute_action;
       (* PromptStashProvider loaded: self-heal under the flock and
          prune kept media once, before the first frame settles;
          a failure only logs (original .catch(console.error)) *)
       (match hooks.on_stash_loaded () with
        | entries -> state := Tui_app.apply_stash_entries !state entries
        | exception Failure message ->
            Logging.error ("stash load failed: " ^ message));
       (* startup prompt auto-submit, once: waits for a current
          agent and model (catalogReady/model.current in the
          original) and fires only while the composer still holds
          the exact startup text, through the composer's own
          submit (Tui_app.startup_auto_submit) *)
       let startup_prompt_pending =
         ref
           (match initial_prompt with
            | Some (text, true) -> Some text
            | _ -> None)
       in
       let stash_watch_last = ref 0. in
       let last_idle_slot_poll_at = ref 0. in
       (* context/editor.ts EditorContextProvider onMount: the
          websocket MCP / Zed poll transport starts with the TUI;
          events drain on the idle tick below *)
       let editor_transport =
         Editor_transport.start ~directory:(Sys.getcwd ())
           ~getenv:Sys.getenv_opt
           ~home:(Platform.Paths.current ()).Platform.Paths.home
       in
       Tui_app.set_editor_hooks
         ~preserve:(fun () ->
           Editor_transport.preserve_selection_from_new_session
             editor_transport)
         ~clear:(fun () -> Editor_transport.clear_selection editor_transport);
       (* routes/home.tsx onMount clearSelection +
          routes/session/index.tsx editor.reconnect(directory) on
          session mount: tracked as route transitions on the idle
          tick. A home submit preserves the selection first
          (preserveSelectionFromNewSession), so the reconnect into
          the fresh session keeps it; any other session entry
          clears it, and returning home clears it too. *)
       let editor_was_home = ref (Tui_app.is_home !state) in
       let editor_session_id =
         ref (Session.id (Tui_app.tui !state).Tui.session)
       in
       if !editor_was_home then
         Editor_transport.clear_selection editor_transport;
       let apply_editor_transport () =
         List.iter
           (fun event ->
             match event with
             | Editor_transport.Selection_changed selection ->
                 state := Tui_app.set_editor_selection !state selection;
                 needs_draw := true
             | Editor_transport.Mention mention ->
                 state :=
                   Tui_app.insert_editor_mention !state
                     ~directory:(Sys.getcwd ()) mention;
                 needs_draw := true
             | Editor_transport.Server _ | Editor_transport.Status _ -> ())
           (Editor_transport.drain editor_transport);
         let home = Tui_app.is_home !state in
         let session_id = Session.id (Tui_app.tui !state).Tui.session in
         if home && not !editor_was_home then begin
           state := Tui_app.set_editor_selection !state None;
           Editor_transport.clear_selection editor_transport;
           needs_draw := true
         end
         else if
           (not home)
           && (!editor_was_home || session_id <> !editor_session_id)
         then
           Editor_transport.reconnect editor_transport
             ~directory:(Tui_app.tui !state).Tui.directory;
         editor_was_home := home;
         editor_session_id := session_id
       in
       let rec loop () =
         (* A mid-turn panel dispatch still owns the terminal
            after the turn settles: the idle loop must not
            resume reading events (Esc/keys would split
            between this loop and the dialog presenter), run
            queued actions, or drive a startup prompt until
            the panel thread finishes. *)
         while plugin_command_running () do
           Thread.delay 0.05
         done;
         (* A frontend-mode request raised on the mid-turn panel
            thread lands here after the turn settles / the panel
            closes: exit so the host re-enters that frontend. *)
         if !pending_mode <> None then raise Exit_loop;
         (* Input priority (first-key lag, gate warmup 372ms vs
            2ms steady): periodic/startup work at the loop top
            (stash reload, foreign-session check, resume probe,
            refresh apply, surface refresh) must not sit between
            a queued key and its frame.  When input is already
            pending, skip straight to the event wait; the skipped
            work runs on the next idle turn. *)
         let input_pending =
           try Tui_notty.reader_pending !reader with _ -> false
         in
         if not input_pending then begin
         apply_editor_transport ();
         (* OSC 7501 sync + stash watch poll: both ride the idle
            loop cadence (<=1s idle, faster while animating) *)
         (try sync_tab_attention () with _ -> ());
         (try sync_program_status () with _ -> ());
         (try sync_status_overlays () with _ -> ());
         (try sync_session_view () with _ -> ());
         (try sync_window_title () with _ -> ());
         let watch_now = Unix.gettimeofday () in
         if watch_now -. !stash_watch_last >= 0.5 then begin
           stash_watch_last := watch_now;
           match
             hooks.on_stash_reload
               !state.Tui_app.screens.Tui_screens.stash_entries
           with
           | Some entries ->
               state := Tui_app.apply_stash_entries !state entries;
               draw ~force:true ()
           | None -> ()
           | exception _ -> ()
         end;
         (match !startup_prompt_pending with
          | Some text -> (
              match Tui_app.startup_auto_submit !state text with
              | None -> ()
              | Some (next, action) ->
                  startup_prompt_pending := None;
                  state := next;
                  (match action with
                   | Tui_app.Submit prompt ->
                       draw ~force:true ();
                       drive prompt;
                       refresh ()
                   | action -> ignore (execute_action ~idle:true action));
                  draw ~force:true ())
          | None -> ());
         (match !idle_action_queue with
          | [] -> ()
          | queued ->
              idle_action_queue := [];
              List.iter
                (fun action ->
                  ignore (execute_action ~idle:true action))
                queued);
         (* Multi-terminal / status restoration: viewing a
            session another terminal drives refreshes its
            persisted history about once a second (busy tab,
            turns appear as they settle); a stale claim with no
            live owner (terminal closed mid-turn, crash) resumes
            the interrupted turn here, once per session. *)
         let current_session = (Tui_app.tui !state).Tui.session in
         let current_id = Session.id current_session in
         let now = Unix.gettimeofday () in
         if now -. !last_foreign_check >= 1.0 then begin
           last_foreign_check := now;
           let bg_active = Tui_app.background_work_active !state in
           if !bg_was_active && not bg_active then
             bg_reload_until := now +. 15.0;
           bg_was_active := bg_active;
           (* idle compaction runs on its own thread in this
              process: no foreign claim, no turn settle, so
              nothing reloaded the settled row and the sidebar
              compaction history lagged until the next turn.
              The drain active -> inactive edge reloads now. *)
           let drain_active = hooks.on_session_active current_id in
           let drain_settled = !drain_was_active && not drain_active in
           drain_was_active := drain_active;
           if
             Session_claim.foreign_active current_id
             || now < !bg_reload_until || drain_settled
           then begin
             ignore (hooks.on_reload_session current_id);
             (* sidebar usage/compaction history ride the
                reloaded history, not the next turn *)
             state := refresh_sidebar_usage !state data;
             needs_draw := true
           end;
           (* An undo / esc take-back armed against the foreign
              turn lands once ownership frees (the original's
              session.wait), before the resume probe below can
              re-drive the interrupted prompt. Persist the
              staged/truncated session like a local settle. *)
           let settled_state, persist =
             Tui_app.settle_foreign_interrupt_revert !state
           in
           if settled_state != !state then begin
             state := settled_state;
             needs_draw := true
           end;
           (match persist with
            | Some session -> hooks.on_turn_settled session
            | None -> ())
         end;
         (match
            if
              Hashtbl.mem resume_attempted current_id
              || Tui_app.drive_running current_id
              || Session_claim.foreign_active current_id
            then None
            else
              try hooks.on_resume_prompt current_session with _ -> None
          with
          | Some prompt ->
              Hashtbl.replace resume_attempted current_id ();
              draw ~force:true ();
              drive prompt;
              refresh ()
          | None -> ());
         notify_session_changed ();
         apply_goal_changed ();
         (* tui.* external events: append/toast land in state,
            command/session actions run through the shared
            executor like a keypress produced them *)
         if Tui_app.tui_events_pending () then begin
           let next, actions = Tui_app.apply_tui_events !state in
           state := next;
           needs_draw := true;
           List.iter
             (fun action -> ignore (execute_action ~idle:true action))
             actions
         end;
         let before_refresh = !state in
         apply_pending_refresh ();
         if !state != before_refresh then needs_draw := true;
         (* a panel/dialog that just opened re-feeds its data
            off the render path; it paints first with the data
            already in state, like the original's reactive read *)
         let surface = surface_of !state in
         if surface <> !prev_surface then begin
           prev_surface := surface;
           (match surface with
            | _, Some (Tui_app.Models | Tui_app.Connect) ->
                hooks.on_catalog_needed ()
            | _ -> ());
           match surface with
           | None, None -> ()
           | _, Some (Tui_app.Models | Tui_app.Connect) ->
               refresh_models ()
           | Some Tui_app.Diff, _ ->
               (* paint "Loading diff…" instead of a false empty
                  state while the diff lane runs; Esc closes the
                  panel meanwhile (the load is off-thread) *)
               if !state.Tui_app.screens.Tui_screens.diff_files = [] then
                 Tui_app.with_state_lock (fun () ->
                     state :=
                       {
                         !state with
                         Tui_app.screens =
                           {
                             !state.Tui_app.screens with
                             Tui_screens.diff_loading = true;
                           };
                       });
               refresh_diff ()
           | Some Tui_app.Stats, _ -> refresh_stats ()
           | _ -> refresh ()
         end;
         (* Animation/toast only set the wake cadence below:
            their tick changes state, which marks needs_draw.
            Force-drawing on animation_active alone repainted
            the full frame every loop turn (hovered tab after a
            click, toast on screen) even when nothing changed. *)
         if
           !needs_draw || Tui_app.debug_fps_is_enabled ()
           || Tui_app.console_is_open ()
         then begin
           draw ~force:true ();
           needs_draw := false
         end;
         end;
         let timeout =
           match Tui_app.diff_base_timeout !state with
           | Some due -> Some (min 0.5 due)
           | None ->
               if Tui_app.debug_fps_is_enabled () then
                 (* debug overlay on: run the frame loop at
                    renderer cadence (~60fps with frame cost) so
                    fps/frame_ms measure the real frame cost
                    instead of the idle poll *)
                 Some 0.008
               else if
                 !state.Tui_app.terminal_active || refresh_busy ()
               then Some 0.05
               else if Tui_app.animation_active !state then
                 (* tab marquee steps every 80ms
                    (session-tabs.tsx MARQUEE_INTERVAL); plugin
                    slots re-render on the same tick *)
                 Some 0.08
               else if Tui_app.tui_events_pending () then Some 0.05
               else if Tui_app.toast_active !state then Some 0.5
               else Some 1.0
         in
         Mutex.lock drive_mutex;
         if !drive_queue = [] then drive_consumed := true;
         Mutex.unlock drive_mutex;
         let timeout =
           if !drive_active then Some 0.05
           else if
             Tui_notty.terminal_focused_value () = Some false
             && not !state.Tui_app.terminal_active
           then
             (* Unfocused: animation/toast cadence buys nothing
                on a hidden terminal; tick at idle rate so no
                frame debt accumulates for the refocus. *)
             Some (max 1.0 (Option.value timeout ~default:1.0))
           else timeout
         in
         let event =
           let raw =
             match !pending_event with
             | Some event ->
                 pending_event := None;
                 Some event
             | None -> (
                 Mutex.lock drive_mutex;
                 let queued =
                   match !drive_queue with
                   | event :: rest ->
                       drive_queue := rest;
                       Some event
                   | [] -> None
                 in
                 Mutex.unlock drive_mutex;
                 match queued with
                 | Some event -> Some event
                 | None -> Tui_notty.reader_event ?timeout !reader !term)
           in
           (* Motion coalescing: any-event tracking reports far
              faster than frames; stepping+painting every report
              is a repaint storm (web terminals fragment the
              frames into flicker). Keep only the latest of a
              consecutive Hover/Drag run already queued. *)
           let motion_kind = function
             | `Hover _ -> Some `Hover
             | `Mouse (`Drag, _, _) -> Some `Drag
             | _ -> None
           in
           match raw with
           | Some event when motion_kind event <> None ->
               let kind = motion_kind event in
               let rec drain latest =
                 match
                   Tui_notty.reader_event ~timeout:0. !reader !term
                 with
                 | Some next when motion_kind next = kind ->
                     drain next
                 | Some next ->
                     pending_event := Some next;
                     latest
                 | None -> latest
               in
               Some (drain event)
           | other -> other
         in
         match event with
         | None
           when (try Tui_notty.reader_pending !reader with _ -> false) ->
             loop ()
         | None ->
             let tick_started = Unix.gettimeofday () in
             let before_tick = !state in
             state := Tui_app.tick !state;
             if !state != before_tick then needs_draw := true;
             (* session-terminals refresh: the terminals tab label
                is foregroundProcess ?? title, so entries track
                exits/foreground changes whenever a terminal
                exists -- not only while the pane or composer is
                open, or terminal.select preselects from a stale
                list and the tab shows the old process *)
             if
               !state.Tui_app.terminal_active
               || !state.Tui_app.composer.Tui_sidebar.open_
               || !state.Tui_app.terminal_entries <> []
             then begin
               let entries = running_terminal_entries () in
               if entries <> !state.Tui_app.terminal_entries then begin
                 state := Tui_app.set_terminal_entries !state entries;
                 needs_draw := true
               end
             end;
             if !state.Tui_app.terminal_active then begin
               Pty.poll pty_registry;
               if Buffer.length pty_output > 0 then begin
                 let output = Buffer.contents pty_output in
                 Buffer.clear pty_output;
                 state := Tui_app.feed_terminal !state output;
                 let responses =
                   Tui_app.drain_terminal_responses !state
                 in
                 if responses <> "" then
                   (match !pty_current with
                    | Some id ->
                        ignore (Pty.write pty_registry id responses)
                    | None -> ());
                 draw ()
               end
             end;
             if !connect_polling then begin
               let next, active = hooks.on_connect_poll !state in
               state := next;
               connect_polling := active
             end;
             (* dialogs/go_upsell.rs finish() onSubscribe: the
                restored prompt resends on the Go model *)
             (match !state.Tui_app.go_resend with
              | Some (value, prompt) ->
                  state := { !state with Tui_app.go_resend = None };
                  hooks.on_model_selected value;
                  let next, action =
                    Tui_app.submit_prompt !state prompt
                  in
                  state := next;
                  (match action with
                   | Tui_app.Submit prompt ->
                       draw ~force:true ();
                       drive prompt;
                       refresh ()
                   | _ -> ());
                  needs_draw := true
              | None -> ());
             (* title generation lands beside the turn; pick it up
                when it arrives instead of waiting for a keypress *)
             apply_pending_refresh ();
             apply_palette_lookup ();
             apply_diff_load ();
             apply_session_link_sync ();
             (* dialog-model.tsx discovering: model options are
                reactive in the original, so while the 10s window
                runs, re-feed data on the idle tick and the open
                dialog rebuilds as discovery lands *)
             (match (!state.Tui_app.dialog, !state.Tui_app.model_discover_until) with
              | Some (Tui_app.Models, _), Some _
                when Unix.gettimeofday () -. !last_discover_refresh >= 1. ->
                  last_discover_refresh := Unix.gettimeofday ();
                  refresh_models ()
              | _ -> ());
             apply_async_commands ();
             apply_mcp_toggles ();
             apply_rename_results ();
             apply_title_change ();
             apply_automations ();
             (match hooks.on_startup_data () with
              | Some data ->
                  incr startup_landings;
                  apply_data data
              | None -> ());
             let _presented, setup_toasts =
               hooks.on_plugin_pending_dialogs plugin_dialog_answer
             in
             List.iter show_plugin_toast setup_toasts;
             (* reactive slot re-render: panel input getters and
                signal reads stay current on the idle tick. Poll
                unconditionally (not gated on existing
                panel/texts, or a plugin that finished loading
                after the first frame was never picked up), but
                throttled like the drive ticker (125ms while a
                panel/spinner shows, else 1s): the idle loop
                runs at frame cadence while animating or with
                the fps overlay on, and an unthrottled poll
                RPC'd every plugin host per frame (sidebar
                plugin sections, 2026-12-26) -- the frame
                interval, hence the fps overlay, paid for it. *)
             begin
               let now = Unix.gettimeofday () in
               let fast =
                 !state.Tui_app.screens.plugin_panel <> None
                 || Tui_app.animation_active !state
               in
               if
                 now -. !last_idle_slot_poll_at
                 >= (if fast then 0.125 else 1.0)
               then begin
                 last_idle_slot_poll_at := now;
                 let texts, events =
                   hooks.on_plugin_slots
                     (Tui_app.plugin_slot_input !state)
                 in
                 if
                   texts <> !state.Tui_app.screens.plugin_slot_texts
                   || events <> []
                 then
                   state :=
                     Tui_app.apply_plugin_slots !state texts events
               end
             end;
             (let session = (Tui_app.tui !state).Tui.session in
              match session.Session.title with
              | Some title
                when title <> !state.Tui_app.sidebar.Tui_sidebar.title ->
                  refresh ()
              | _ -> ());
             if !state != before_tick then needs_draw := true;
             (* a running turn / animation / terminal pane / data
                refresh counts as activity (frames are being made);
                the idle tick's own repaint does not -- tick
                returns a fresh state every second *)
             if
               Tui_app.animation_active !state
               || !state.Tui_app.terminal_active || refresh_busy ()
             then last_activity := Unix.gettimeofday ()
             else
               Gc_policy.idle_tick
                 ~idle_for:(Unix.gettimeofday () -. !last_activity);
             let tick_ms =
               (Unix.gettimeofday () -. tick_started) *. 1000.
             in
             if tick_ms > 30. then
               Debug_log.logf "slow input tick ms=%.0f" tick_ms;
             loop ()
         | Some event ->
         last_activity := Unix.gettimeofday ();
         (* Input batching (Windows input lag, 2026-12-22): keys
            already queued in the decoder -- fast typing, key
            repeat (backspace hold) -- step together and paint
            once, instead of one full frame render+console write
            per key.  Only plain key events coalesce, only while
            the action stays Continue, capped at 128.
            Bracketed paste is different (user 2026-12-29:
            Ctrl+Shift+V 20-40 lines froze minutes): the paste
            is one logical insert, so drain it whole -- every
            queued key plus the Paste End -- with no frame
            between, however large; painting progressively per
            128 chars made a long paste pay hundreds of full
            frames.  Iterative, not recursive: the old batch
            recursion was one stack frame per key. *)
         let step_started = Unix.gettimeofday () in
         let before_event = !state in
         let next, action =
           let budget = ref 128 in
           let current = ref event in
           let result = ref None in
           let continue = ref true in
           (* literal paste text accumulates here and lands as
              one chunk before Paste End / any non-text event:
              stepping every pasted character through the full
              event path was the remaining per-char cost *)
           let paste_chunk = Buffer.create 4096 in
           let flush_paste_chunk () =
             if Buffer.length paste_chunk > 0 then begin
               let text = Buffer.contents paste_chunk in
               Buffer.clear paste_chunk;
               Tui_app.with_state_lock (fun () ->
                   state := Tui_app.append_paste_chunk !state text)
             end
           in
           (* unbracketed-paste burst: pre-collect the queued
              plain-text run; a burst lands through the paste
              path whole, a short run steps key by key below *)
           let pre_events = ref [] in
           (if
              not
                !state.Tui_app.live.Tui_live.app.Tui_notty.pasting
            then
              match collect_burst event with
              | `Burst (text, other) ->
                  (match other with
                   | Some other -> pending_event := Some other
                   | None -> ());
                  let next, action =
                    Tui_app.with_state_lock (fun () ->
                        let st, _ =
                          Tui_app.step_term_event !state
                            (`Paste `Start)
                        in
                        let st =
                          Tui_app.append_paste_chunk st text
                        in
                        let next, action =
                          Tui_app.step_term_event st (`Paste `End)
                        in
                        state := next;
                        (next, action))
                  in
                  result := Some (next, action);
                  continue := false
              | `Events (events, other) ->
                  (match other with
                   | Some other -> pending_event := Some other
                   | None -> ());
                  (match events with
                   | first :: rest ->
                       current := first;
                       pre_events := rest
                   | [] -> ()));
           while !continue do
             let pasting_now =
               !state.Tui_app.live.Tui_live.app.Tui_notty.pasting
             in
             let paste_text =
               if not pasting_now then begin
                 paste_prev_cr := false;
                 None
               end
               else if Tui_notty.is_return !current then begin
                 paste_prev_cr := true;
                 Some "\n"
               end
               else if Tui_notty.is_newline !current then
                 if !paste_prev_cr then begin
                   paste_prev_cr := false;
                   Some ""
                 end
                 else Some "\n"
               else begin
                 paste_prev_cr := false;
                 Tui_notty.text_of_event !current
               end
             in
             let next, action =
               match paste_text with
               | Some text ->
                   Buffer.add_string paste_chunk text;
                   (!state, Tui_app.Continue)
               | None ->
                   flush_paste_chunk ();
                   Tui_app.with_state_lock (fun () ->
                       let next, action =
                         Tui_app.step_term_event !state !current
                       in
                       state := next;
                       (next, action))
             in
             result := Some (next, action);
             let pasting =
               !state.Tui_app.live.Tui_live.app.Tui_notty.pasting
             in
             match action with
             | Tui_app.Continue
               when pasting
                    || (match !current with
                        | `Key _ -> !budget > 0
                        | _ -> false) -> (
                 if not pasting then decr budget;
                 match !pre_events with
                 | queued :: rest ->
                     pre_events := rest;
                     current := queued
                 | [] -> (
                     match
                       Tui_notty.reader_event ~timeout:0. !reader
                         !term
                     with
                     | Some (`Key _ as queued) -> current := queued
                     | Some (`Paste `End as queued) when pasting ->
                         current := queued
                     | Some other ->
                         pending_event := Some other;
                         continue := false
                     | None -> continue := false))
             | _ -> continue := false
           done;
           flush_paste_chunk ();
           Option.get !result
         in
         let step_ms = (Unix.gettimeofday () -. step_started) *. 1000. in
         if step_ms > 30. then
           Debug_log.logf "slow input step ms=%.0f" step_ms;
         (* hover that changed nothing visible returns the same
            state physically; do not repaint for it.  A paste
            still in flight (terminal dripping chunks) paints
            nothing until Paste End lands the insert. *)
         if
           (not !state.Tui_app.live.Tui_live.app.Tui_notty.pasting)
           && (match event with
               | `Hover _ -> next != before_event
               | _ -> true)
         then needs_draw := true;
         notify_session_changed ();
         (match event with
          | `Resize (_width, _height) when !state.Tui_app.terminal_active -> (
              match !pty_current with
              | Some id ->
                  ignore
                    (Pty.update pty_registry id ~title:None
                       ~size:(Some (Tui_app.terminal_pane_size !state)))
              | None -> ())
          | _ -> ());
         match action with
         | Tui_app.Exit -> ()
         | Submit prompt ->
             (* user message enters the transcript waterfall before
                the (blocking) transport drive starts *)
             draw ~force:true ();
             drive prompt;
             refresh ();
             (let history =
                Session.history (Tui_app.tui !state).Tui.session
              in
              match List.rev history with
              | Message.Assistant { error = Some e; _ } :: _
                when List.mem e.type_
                       [ "provider.free-limit"; "provider.go-limit";
                         "provider.go-access" ] ->
                  let path =
                    Filename.concat
                      (try Sys.getenv "HOME" with Not_found -> ".")
                      ".local/state/opencode/go-upsell.json"
                  in
                  let store_json, store =
                    try
                      let ic = open_in path in
                      let text =
                        really_input_string ic (in_channel_length ic)
                      in
                      close_in ic;
                      (match Json.parse text with
                       | Ok json ->
                           (json, Tui_screens.go_upsell_store_of_json json)
                       | Error _ ->
                           ( Json.Object [],
                             {
                               Tui_screens.last_seen_at = None;
                               dont_show = false;
                             } ))
                    with _ ->
                      ( Json.Object [],
                        { Tui_screens.last_seen_at = None; dont_show = false } )
                  in
                  let now_ms = Unix.gettimeofday () *. 1000. in
                  let input = !state.Tui_app.input in
                  let decision =
                    Tui_screens.limit_restore_decision
                      ~error_type:e.type_
                      ~input_empty:
                        (String.trim input.Tui_input.text = ""
                        && input.Tui_input.pasted = []
                        && input.Tui_input.mentions = [])
                      ~mode_normal:(input.Tui_input.mode = Tui_input.Normal)
                      ~dialog_open:
                        (!state.panel <> None || !state.dialog <> None)
                      ~now_ms store
                  in
                  (match decision with
                   | Tui_screens.Skip -> ()
                   | Restore_only | Restore_and_offer ->
                       (* restorePrompt: recalled user text back into
                          the empty prompt *)
                       state :=
                         {
                           !state with
                           Tui_app.input =
                             {
                               input with
                               Tui_input.text = prompt;
                               cursor = String.length prompt;
                               anchor = None;
                             };
                         };
                       if decision = Restore_and_offer then begin
                         (try
                            ignore
                              (Sys.command
                                 ("mkdir -p "
                                 ^ Filename.quote (Filename.dirname path)));
                            let oc = open_out path in
                            (* dialogs/go_upsell.rs claim: only
                               lastSeenAt is set on the stored
                               object *)
                            output_string oc
                              (Json.to_string
                                 (Tui_screens.go_upsell_claim_json ~now_ms
                                    store_json));
                            close_out oc
                          with _ -> ());
                         state :=
                           Tui_app.open_go_upsell
                             ?reset:
                               (Option.map
                                  (fun retry ->
                                    Tui_screens.format_reset_time
                                      (now_ms +. float_of_int retry))
                                  e.retryAfterMs)
                             !state
                       end)
              | _ -> ());
             draw ~force:true ();
             loop ()
         | action ->
             if execute_action ~idle:true action then loop ()
       in
       loop ()
     with
     | Exit_loop -> ()
     | Sys.Break -> ()
     | e ->
         let backtrace = Printexc.get_backtrace () in
         (match
            (try crash_screen e backtrace
             with _ ->
               cleanup ();
               raise e)
          with
          | `Restart ->
              crash_restart := Some (Tui_app.tui !state).Tui.session
          | `Quit -> ()));
    cleanup ();
    (match !crash_restart with
     | Some _ -> ()
     | None ->
         (* app.tsx epilogue: session route title (truncated to
            50) + continue id, unless home; updated version from
            a local install or an installed notice *)
         let session =
           if Tui_app.is_home !state then None
           else
             let current = (Tui_app.tui !state).Tui.session in
             let title =
               Option.value current.Session.title ~default:""
             in
             let title =
               let chars = Tui_util.codepoints title in
               if List.length chars <= 50 then title
               else
                 String.concat ""
                   (List.map snd
                      (List.filteri (fun i _ -> i < 49) chars))
                 ^ "\u{2026}"
             in
             Some (title, Session.id current)
         in
         let updated_version =
           match !epilogue_updated_version with
           | Some _ as version -> version
           | None -> (
               match
                 !state.Tui_app.screens.Tui_screens.update_state
               with
               | Tui_screens.Update_installed_version version
                 when not
                        !state.Tui_app.screens.Tui_screens.update_remote ->
                   Some version
               | _ -> None)
         in
         epilogue_result := Some (session, updated_version));
    match !crash_restart with
    | Some session ->
        (* ErrorComponent reset: re-enter the TUI on the same
           session instead of exiting *)
        run ?agent ?model ?provider ?variant ~directory ?color_enabled
          ~auto ~data ~hooks ~transport session
    | None -> 0
  end
