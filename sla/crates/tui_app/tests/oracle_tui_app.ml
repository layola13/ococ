(* AJ2 S1 oracle: Tui_app construction + setters differential. *)
let p fmt = Printf.printf (fmt ^^ "\n%!")

let b01 = function true -> 1 | false -> 0
let sopt = function Some s -> s | None -> "-"
let iopt = function Some i -> string_of_int i | None -> "-"

let mode_name = function Tui_theme.Light -> "light" | Tui_theme.Dark -> "dark"

let tab_id_name = function
  | Tui_sidebar.Subagents -> "subagents"
  | Tui_sidebar.Shell -> "shell"
  | Tui_sidebar.Scripts -> "scripts"
  | Tui_sidebar.Terminals -> "terminals"

let dump_layout st =
  let l = Tui_app.layout st in
  p "layout.content %d" l.Tui_app.content_width;
  p "layout.sidebar %d" l.Tui_app.sidebar_width;
  p "layout.tabs_width %d" l.Tui_app.tabs_width;
  p "layout.tabs_horizontal %d" (b01 l.Tui_app.tabs_horizontal)

let dump_common st =
  p "width %d" (Tui_app.width st);
  p "height %d" (Tui_app.height st);
  dump_layout st;
  p "input.width %d" st.Tui_app.input.Tui_input.width;
  p "input.text %s" st.Tui_app.input.Tui_input.text;
  p "sidebar.title %s" st.Tui_app.sidebar.Tui_sidebar.title;
  p "sidebar.visible %d" (b01 st.Tui_app.sidebar.Tui_sidebar.visible);
  p "tabs.active %s" st.Tui_app.tabs.Tui_sidebar.active;
  p "tabs.count %d" (List.length st.Tui_app.tabs.Tui_sidebar.tabs);
  p "composer.open %d" (b01 st.Tui_app.composer.Tui_sidebar.open_);
  p "composer.registered %s"
    (String.concat ","
       (List.map tab_id_name st.Tui_app.composer.Tui_sidebar.registered));
  p "composer.active %s" (tab_id_name st.Tui_app.composer.Tui_sidebar.active_tab);
  p "theme_name %s" st.Tui_app.theme_name;
  p "theme_mode %s" (mode_name st.Tui_app.theme_mode);
  p "theme_error %s" (sopt st.Tui_app.theme_error);
  p "diff_view %s" st.Tui_app.diff_view;
  p "plugin_disabled %s" (String.concat "," st.Tui_app.plugin_disabled);
  let t = Tui_app.tui st in
  p "tui.agent %s" t.Tui.agent;
  p "tui.model %s" t.Tui.model;
  p "tui.provider %s" t.Tui.provider;
  p "tui.model_label %s" t.Tui.model_label;
  p "tui.provider_label %s" t.Tui.provider_label;
  p "tui.context_limit %s" (iopt t.Tui.context_limit);
  p "tui.agent_color %s" (sopt t.Tui.agent_color_override);
  p "tui.agent_index %d" t.Tui.agent_index;
  p "tui.thinking %d" (b01 t.Tui.thinking_show);
  p "tui.verbosity %s" t.Tui.session_verbosity

let mk_session id title agent model msgs =
  let s =
    Session.create ?title ?agent ?model
      ~location:{ Session.directory = "/work"; workspaceID = None }
      id
  in
  s.Session.messages_rev <- List.rev msgs;
  s

let () =
  let ses1 = mk_session "ses_aaa" (Some "First") (Some "build") None [] in
  let tui = Tui.create ~agent:"build" ~directory:"/work" ses1 in
  let st = ref (Tui_app.create ~width:80 ~height:24 tui) in
  let upd f = st := f !st in
  p "case create_default";
  dump_common !st;
  p "candidates %d"
    (List.length (Tui_app.candidates_for !st).Tui_input.commands);
  (* theme ops *)
  p "case theme_ops";
  upd (fun s -> fst (Tui_app.set_theme s "opencode"));
  dump_common !st;
  upd (fun s -> fst (Tui_app.set_theme s "nope-theme"));
  p "theme_error %s" (sopt !st.Tui_app.theme_error);
  p "theme_name %s" !st.Tui_app.theme_name;
  upd (fun s -> fst (Tui_app.set_theme_mode s Tui_theme.Light));
  p "theme_mode %s" (mode_name !st.Tui_app.theme_mode);
  p "theme_name %s" !st.Tui_app.theme_name;
  upd (fun s -> fst (Tui_app.toggle_theme_mode s));
  p "theme_mode %s" (mode_name !st.Tui_app.theme_mode);
  (* model labels *)
  p "case model_labels";
  upd (fun s ->
      Tui_app.set_model_labels s ~provider:"prov" ~model:"mod1"
        ~model_label:"Model One" ~provider_label:"Provider"
        ~context_limit:(Some 200000));
  dump_common !st;
  upd (fun s ->
      Tui_app.set_model_labels s ~provider:"prov" ~model:"mod1"
        ~model_label:"mod1" ~provider_label:"" ~context_limit:None);
  dump_common !st;
  upd (fun s ->
      Tui_app.set_model_labels s ~provider:"prov2" ~model:"mod2"
        ~model_label:"" ~provider_label:"prov2" ~context_limit:None);
  dump_common !st;
  (* agent colors *)
  p "case agent_color";
  upd (fun s ->
      Tui_app.set_agent_colors s [ ("build", Some "#ff0000"); ("plan", None) ]);
  dump_common !st;
  (* candidates home filter *)
  p "case candidates_home";
  let cmd value queueable command_id =
    {
      Tui_input.display = value;
      value;
      description = None;
      kind = Tui_input.OCommand;
      is_directory = false;
      aliases = [];
      queueable;
      takes_arguments = false;
      command_id;
    }
  in
  let cands =
    {
      Tui_input.commands =
        [
          cmd "help" false None;
          cmd "sessions" false None;
          cmd "compact" false (Some "session.compact");
          cmd "share" true None;
        ];
      files = [];
      agents = [];
      references = [];
      skills = [];
    }
  in
  upd (fun s -> Tui_app.set_candidates s cands);
  p "home %d" (b01 (Tui_app.is_home !st));
  p "filtered %s"
    (String.concat ","
       (List.map
          (fun (o : Tui_input.completion_option) -> o.value)
          (Tui_app.candidates_for !st).Tui_input.commands));
  (* screens sync *)
  p "case screens_sync";
  let screens =
    {
      Tui_screens.default_data with
      session_thinking_show = true;
      session_verbosity = "high";
      session_markdown_source = true;
      session_grouping_auto = false;
    }
  in
  upd (fun s -> Tui_app.set_screens s screens);
  dump_common !st;
  (* toast *)
  p "case toast";
  let dump_toast () =
    let tq = !st.Tui_app.toast_queue in
    p "toast.current %s"
      (match tq.Tui_screens.current with
       | Some t -> t.Tui_screens.message
       | None -> "-");
    p "toast.remaining %d" tq.Tui_screens.remaining_ms;
    p "toast.queue %d" (List.length tq.Tui_screens.queue)
  in
  let toast1 =
    Tui_screens.toast_make ~duration_ms:4000 ~variant:Tui_screens.Toast_info "hello"
  in
  upd (fun s -> Tui_app.show_toast ~now:1000. s toast1);
  dump_toast ();
  p "toast.started %d"
    (int_of_float !st.Tui_app.toast_queue.Tui_screens.started_at_ms);
  let toast2 =
    Tui_screens.toast_make ~duration_ms:2000 ~variant:Tui_screens.Toast_error "boom"
  in
  upd (fun s -> Tui_app.show_toast ~now:1500. s toast2);
  dump_toast ();
  upd (fun s -> Tui_app.show_toast ~now:2000. s toast1);
  dump_toast ();
  p "toast.started %d"
    (int_of_float !st.Tui_app.toast_queue.Tui_screens.started_at_ms);
  upd (fun s -> Tui_app.set_toast s None);
  dump_toast ();
  (* switch session *)
  p "case switch_session";
  upd (fun s ->
      { s with Tui_app.input = { s.Tui_app.input with Tui_input.text = "draft1" } });
  let model_ref : Message.model_ref =
    { providerID = "prov"; id = "mod1"; variant = Some "high" }
  in
  let msg1 =
    Message.user ~id:"msg_1" ~time_created:1700000000000L "hello\nworld"
  in
  let msg2 =
    Message.user ~id:"msg_2" ~time_created:1700003600000L "second prompt"
  in
  let ses2 =
    mk_session "ses_bbb" (Some "Second") (Some "plan") (Some model_ref)
      [ msg1; msg2 ]
  in
  upd (fun s -> Tui_app.switch_session s ses2);
  dump_common !st;
  p "home %d" (b01 (Tui_app.is_home !st));
  p "filtered %s"
    (String.concat ","
       (List.map
          (fun (o : Tui_input.completion_option) -> o.value)
          (Tui_app.candidates_for !st).Tui_input.commands));
  upd (fun s ->
      { s with Tui_app.input = { s.Tui_app.input with Tui_input.text = "draft2" } });
  upd (fun s -> Tui_app.switch_session s ses1);
  p "input.text %s" !st.Tui_app.input.Tui_input.text;
  p "tabs.active %s" !st.Tui_app.tabs.Tui_sidebar.active;
  p "tabs.count %d" (List.length !st.Tui_app.tabs.Tui_sidebar.tabs);
  upd (fun s -> Tui_app.switch_session s ses2);
  p "input.text %s" !st.Tui_app.input.Tui_input.text;
  p "tabs.active %s" !st.Tui_app.tabs.Tui_sidebar.active;
  (* user message options *)
  p "case user_options";
  List.iter
    (fun (it : Tui_dialog.item) ->
      p "item %s|%s|%s" it.value it.title (sopt it.footer))
    (Tui_app.user_message_options !st);
  (* diff base *)
  p "case diff_base";
  List.iter
    (fun (it : Tui_dialog.item) -> p "item %s current %d" it.value (b01 it.current))
    (Tui_app.diff_base_items !st [ "main"; "dev"; "feature/x" ]);
  let d = Tui_app.diff_base_dialog !st ~status:`Loading [ "main" ] in
  p "dialog.title %s" d.Tui_dialog.title;
  p "dialog.empty %s" (sopt d.Tui_dialog.empty_view);
  p "dialog.footer %s" (sopt d.Tui_dialog.footer_text);
  p "dialog.items %d" (List.length d.Tui_dialog.options);
  let d2 = Tui_app.diff_base_dialog !st ~status:`Error [] in
  p "dialog.empty %s" (sopt d2.Tui_dialog.empty_view);
  p "dialog.empty_error %d" (b01 d2.Tui_dialog.empty_error);
  (* pending *)
  p "case pending";
  let pend id delivery =
    {
      Tui_app.pending_id = id;
      pending_session_id = "ses_bbb";
      pending_text = "t-" ^ id;
      pending_files = [];
      pending_mentions = [];
      pending_delivery = delivery;
      pending_admitted_at = 0L;
    }
  in
  upd (fun s ->
      {
        s with
        Tui_app.queued =
          [ pend "msg_1" Tui_app.Queue; pend "p2" Tui_app.Queue; pend "p3" Tui_app.Steer ];
      });
  p "pending %s"
    (String.concat ","
       (List.map
          (fun (i, e) -> string_of_int i ^ ":" ^ e.Tui_app.pending_id)
          (Tui_app.pending_for_current !st)));
  p "queued %s"
    (String.concat ","
       (List.map
          (fun (i, e) -> string_of_int i ^ ":" ^ e.Tui_app.pending_id)
          (Tui_app.queued_for_current !st)));
  (* tab menu *)
  p "case tab_menu";
  upd (fun s ->
      { s with Tui_app.tab_menu = Some (10, 1, Some "ses_aaa", None, Some 1) });
  List.iter
    (fun (a : Tui_app.tab_menu_action) ->
      p "action %s run %d" a.menu_title (b01 a.menu_run))
    (Tui_app.tab_menu_actions !st);
  (match Tui_app.tab_menu_geometry !st with
   | Some (left, top, w, h, _, _) -> p "geometry %d %d %d %d" left top w h
   | None -> p "geometry none");
  upd (fun s -> { s with Tui_app.tab_menu = Some (70, 1, None, None, None) });
  List.iter
    (fun (a : Tui_app.tab_menu_action) ->
      p "action %s run %d" a.menu_title (b01 a.menu_run))
    (Tui_app.tab_menu_actions !st);
  (match Tui_app.tab_menu_geometry !st with
   | Some (left, top, w, h, _, _) -> p "geometry %d %d %d %d" left top w h
   | None -> p "geometry none");
  (* composer jobs *)
  p "case composer_jobs";
  ignore
    (Background_jobs.register ~session_id:"ses_bbb" ~kind:Background_jobs.Shell
       ~command:"sleep 10\necho hi" ~id:"job_1" ());
  upd (fun s ->
      { s with Tui_app.composer = { s.Tui_app.composer with Tui_sidebar.open_ = true } });
  let comp = Tui_app.composer_with_live_jobs !st in
  p "registered %s"
    (String.concat "," (List.map tab_id_name comp.Tui_sidebar.registered));
  p "active %s" (tab_id_name comp.Tui_sidebar.active_tab);
  List.iter
    (fun (tab, entries) ->
      p "entries %s %s" (tab_id_name tab) (String.concat "|" entries))
    comp.Tui_sidebar.entries;
  List.iter
    (fun (tab, entries) ->
      p "ids %s %s" (tab_id_name tab) (String.concat "|" entries))
    comp.Tui_sidebar.entry_ids
  ;
  (* ---- S2 dialogs ---- *)
  let esc s =
    String.concat "\\n" (String.split_on_char '\n' s)
  in
  let kind_name = function
    | Tui_app.Palette -> "palette" | Tui_app.Models -> "models"
    | Tui_app.Agents -> "agents" | Tui_app.Sessions -> "sessions"
    | Tui_app.Themes -> "themes" | Tui_app.Connect -> "connect"
    | Tui_app.Variants -> "variants" | Tui_app.Mcps -> "mcps"
    | Tui_app.Skills -> "skills" | Tui_app.Settings -> "settings"
    | Tui_app.Open -> "open" | Tui_app.Workspaces -> "workspaces"
    | Tui_app.Experiments -> "experiments" | Tui_app.Stash -> "stash"
    | Tui_app.Usage_select -> "usage_select" | Tui_app.Timeline -> "timeline"
    | Tui_app.Fork -> "fork" | Tui_app.Message_actions -> "message_actions"
    | Tui_app.Diff_source -> "diff_source" | Tui_app.Diff_base -> "diff_base"
    | Tui_app.Queued_prompts -> "queued" | Tui_app.Pending_steer -> "pending_steer"
    | Tui_app.Plugin_dialog -> "plugin_dialog" | Tui_app.Plugins_list -> "plugins_list"
  in
  let size_name = function
    | Tui_dialog.Medium -> 0 | Tui_dialog.Large -> 1 | Tui_dialog.Xlarge -> 2
  in
  let dump_dialog st =
    match st.Tui_app.dialog with
    | None -> p "dialog none"
    | Some (kind, d) ->
        p "dialog.kind %s" (kind_name kind);
        p "dialog.title %s" (esc d.Tui_dialog.title);
        p "dialog.placeholder %s" (esc d.Tui_dialog.title_placeholder);
        p "dialog.selected %d" d.Tui_dialog.selected;
        p "dialog.filter %s" (esc d.Tui_dialog.filter);
        p "dialog.size %d" (size_name d.Tui_dialog.size);
        p "dialog.flat %d" (b01 d.Tui_dialog.flat);
        p "dialog.search_in_title %d" (b01 d.Tui_dialog.search_in_title);
        p "dialog.footer_actions %s"
          (String.concat "," (List.map (fun (a, b) -> a ^ ":" ^ b) d.Tui_dialog.footer_actions));
        p "dialog.footer_secondary %d" d.Tui_dialog.footer_secondary;
        p "dialog.empty_view %s" (sopt (Option.map esc d.Tui_dialog.empty_view));
        p "dialog.no_match_view %s" (sopt (Option.map esc d.Tui_dialog.no_match_view));
        p "dialog.render_filter %d" (b01 d.Tui_dialog.render_filter);
        p "dialog.current %s" (sopt d.Tui_dialog.current);
        p "dialog.options %d" (List.length d.Tui_dialog.options);
        List.iter
          (fun (it : Tui_dialog.item) ->
            p "item %s|%s|%s|%s|%s|%d|%d" (esc it.value) (esc it.title)
              (sopt (Option.map esc it.description)) (sopt (Option.map esc it.footer))
              (sopt it.category) (b01 it.current) (b01 it.disabled))
          d.Tui_dialog.options
  in
  let now_ms = Unix.gettimeofday () *. 1000.0 in
  p "case dialog_setup";
  upd (fun s ->
      { s with
        Tui_app.models =
          [ { Tui_dialog.provider_id = "opencode"; provider_name = "OpenCode";
              model_id = "free-1"; name = "Free One"; favorite = false;
              free = true; detail_text = None; recent_rank = None;
              favorite_rank = None };
            { Tui_dialog.provider_id = "prov"; provider_name = "Provider";
              model_id = "mod1"; name = "Model One"; favorite = true;
              free = false; detail_text = Some "200k ctx"; recent_rank = Some 0;
              favorite_rank = Some 0 };
            { Tui_dialog.provider_id = "opencode-go"; provider_name = "OpenCode Go";
              model_id = "go-1"; name = "Go One"; favorite = false;
              free = false; detail_text = None; recent_rank = Some 1;
              favorite_rank = None } ];
        agents = [ ("build", Some "Build agent"); ("plan", None) ];
        sessions =
          [ Tui_dialog.make_session_entry ~id:"ses_aaa" ~title:"First"
              ~directory:"/work" ~project_id:"proj1" ~created_ms:1700000000000L
              ~updated_ms:1700003600000L ();
            Tui_dialog.make_session_entry ~id:"ses_bbb" ~title:"Second"
              ~directory:"/work" ~project_id:"proj1" ~created_ms:1700000001000L
              ~updated_ms:1700007200000L ();
            Tui_dialog.make_session_entry ~id:"ses_ccc" ~title:"Old"
              ~directory:"/other" ~project_id:"proj2" ~archived:true
              ~created_ms:1690000000000L ~updated_ms:1690003600000L () ];
        variants = [ "high"; "low" ];
        variant_current = Some "high";
        model_variants = [ ("prov/mod1", [ "high"; "low" ]) ];
        mcp_servers =
          [ { Tui_dialogs.name = "srv1"; status = "connected"; error = None;
              integration_id = None };
            { Tui_dialogs.name = "srv2"; status = "pending"; error = None;
              integration_id = Some "int1" } ];
        mcp_loading = [ "srv2" ];
        integrations =
          [ Connect.integration ~id:"int1" ~name:"Integration One"
              ~methods:[] ~connections:[] () ];
        usage_view =
          Tui_dialogs.Usage_limits_view
            { description = "Limits"; rows = [] };
        screens =
          { s.Tui_app.screens with
            Tui_screens.home = "/home/u";
            open_sessions =
              [ { Tui_screens.session_id = "ses_bbb"; title = "Second";
                  directory = "/work"; project_name = Some "Proj";
                  project_canonical = Some "/work";
                  updated_ms = now_ms -. 1800000.0; attention = true;
                  running = false; in_tab = true; parent_id = None;
                  archived = false };
                { Tui_screens.session_id = "ses_aaa"; title = "First";
                  directory = "/work/sub"; project_name = Some "Proj";
                  project_canonical = Some "/work";
                  updated_ms = now_ms -. 18000000.0; attention = false;
                  running = false; in_tab = false; parent_id = None;
                  archived = false };
                { Tui_screens.session_id = "ses_ddd"; title = "Child";
                  directory = "/work"; project_name = None;
                  project_canonical = None;
                  updated_ms = now_ms -. 259200000.0; attention = false;
                  running = false; in_tab = false;
                  parent_id = Some "ses_bbb"; archived = false } ];
            open_projects =
              [ { Tui_screens.project_id = Some "proj1"; canonical = "/work";
                  name = Some "Proj"; vcs_git = true };
                { Tui_screens.project_id = None; canonical = "/home/u/docs";
                  name = None; vcs_git = false } ];
            open_worktrees = [ ("proj1", [ "/work/wt1"; "/work" ]) ];
            workspace_roots =
              [ { Worktree.directory = "/work"; strategy = None } ];
            workspace_sessions = [];
            workspace_project_id = "proj1";
            workspace_current_directory = Some "/work";
            experiments_config = [ ("session-find", true) ];
            stash_entries =
              [ { Tui_screens.stash_id = "stash1"; text = "old note";
                  timestamp_ms = now_ms -. 300000.0 };
                { Tui_screens.stash_id = "stash2";
                  text = "multi\nline\nnote";
                  timestamp_ms = now_ms -. 7200000.0 } ] } });
  let open_and_dump kind =
    upd (fun s -> Tui_app.open_dialog s kind);
    dump_dialog !st
  in
  p "case dialog_palette"; open_and_dump Tui_app.Palette;
  p "case dialog_models"; open_and_dump Tui_app.Models;
  p "case dialog_agents"; open_and_dump Tui_app.Agents;
  p "case dialog_sessions"; open_and_dump Tui_app.Sessions;
  p "diff_base_due %d" (b01 (!st.Tui_app.session_search_due <> None));
  p "case dialog_themes"; open_and_dump Tui_app.Themes;
  p "case dialog_connect"; open_and_dump Tui_app.Connect;
  p "case dialog_variants"; open_and_dump Tui_app.Variants;
  p "case dialog_mcps"; open_and_dump Tui_app.Mcps;
  p "case dialog_skills"; open_and_dump Tui_app.Skills;
  p "case dialog_settings"; open_and_dump Tui_app.Settings;
  p "case dialog_open"; open_and_dump Tui_app.Open;
  upd (fun s -> { s with Tui_app.open_view_project = Some "proj1" });
  p "case dialog_open_worktrees"; open_and_dump Tui_app.Open;
  upd (fun s -> { s with Tui_app.open_view_project = None });
  p "case dialog_workspaces"; open_and_dump Tui_app.Workspaces;
  p "case dialog_experiments"; open_and_dump Tui_app.Experiments;
  p "case dialog_stash"; open_and_dump Tui_app.Stash;
  p "case dialog_usage"; open_and_dump Tui_app.Usage_select;
  p "case dialog_timeline"; open_and_dump Tui_app.Timeline;
  p "case dialog_fork"; open_and_dump Tui_app.Fork;
  p "case dialog_diff_source"; open_and_dump Tui_app.Diff_source;
  p "case dialog_queued"; open_and_dump Tui_app.Queued_prompts;
  p "case dialog_pending_steer"; open_and_dump Tui_app.Pending_steer;
  p "case dialog_diff_base"; open_and_dump Tui_app.Diff_base;
  p "diff_base_status %s"
    (match !st.Tui_app.diff_base_status with
     | `Idle -> "idle" | `Loading -> "loading" | `Error -> "error");
  p "case dialog_message_actions"; open_and_dump Tui_app.Message_actions;
  p "case dialog_plugins_list"; open_and_dump Tui_app.Plugins_list;
  p "case dialog_plugin_dialog"; open_and_dump Tui_app.Plugin_dialog;
  p "case dialog_reopen";
  upd (fun s -> Tui_app.open_dialog s Tui_app.Sessions);
  upd (fun s ->
      match s.Tui_app.dialog with
      | Some (k, d) ->
          { s with Tui_app.dialog = Some (k, { d with Tui_dialog.filter = "sec"; selected = 0; navigated = true }) }
      | None -> s);
  upd (fun s -> Tui_app.reopen_dialog s Tui_app.Sessions);
  dump_dialog !st;
  p "case dialog_rebuild_sessions";
  upd (fun s -> Tui_app.rebuild_sessions_dialog s);
  dump_dialog !st;
  p "case dialog_rebuild_palette";
  upd (fun s -> Tui_app.open_dialog s Tui_app.Palette);
  upd (fun s ->
      match s.Tui_app.dialog with
      | Some (k, d) ->
          { s with Tui_app.dialog = Some (k, { d with Tui_dialog.filter = "ses_zzz" }) }
      | None -> s);
  upd (fun s -> Tui_app.rebuild_palette_dialog s);
  dump_dialog !st;
  p "palette_lookup %s"
    (match !st.Tui_app.palette_lookup with
     | Some (id, `Loading) -> id ^ " loading"
     | Some (id, `Found _) -> id ^ " found"
     | Some (id, `Missing) -> id ^ " missing"
     | None -> "none");
  p "palette_pending %d" (b01 !st.Tui_app.palette_lookup_pending);
  p "case dialog_apply_lookup";
  upd (fun s ->
      Tui_app.apply_palette_lookup s "ses_zzz"
        (Some
           (Tui_dialog.make_session_entry ~id:"ses_zzz" ~title:"Remote"
              ~directory:"/work" ~project_id:"proj1" ())));
  dump_dialog !st;
  p "palette_lookup %s"
    (match !st.Tui_app.palette_lookup with
     | Some (id, `Loading) -> id ^ " loading"
     | Some (id, `Found _) -> id ^ " found"
     | Some (id, `Missing) -> id ^ " missing"
     | None -> "none");
  p "case dialog_close";
  upd (fun s -> Tui_app.close_dialog s);
  dump_dialog !st;
  p "panel %d" (b01 (!st.Tui_app.panel <> None))
