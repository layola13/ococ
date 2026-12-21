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
  let transport_result : (unit, string) result ref = ref (Ok ()) in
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
            { Tui_dialog.provider_id = "google-ai-plan";
              provider_name = "Google AI Plan"; model_id = "gemini-4-hydrogen";
              name = "Gemini 4 Hydrogen"; favorite = false; free = false;
              detail_text = None; recent_rank = None; favorite_rank = None };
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
        model_variants =
          [ ("prov/mod1", [ "high"; "low" ]);
            ("google-ai-plan/gemini-4-hydrogen", [ "high"; "low" ]) ];
        mcp_servers =
          [ { Tui_dialogs.name = "srv1"; status = "connected"; error = None;
              integration_id = None };
            { Tui_dialogs.name = "srv2"; status = "pending"; error = None;
              integration_id = Some "int1" } ];
        mcp_loading = [ "srv2" ];
        integrations =
          [ Connect.integration ~id:"int1" ~name:"Integration One"
              ~methods:[] ~connections:[] ();
            Connect.integration ~id:"int2" ~name:"Integration Two"
              ~methods:
                [ Auth_login.Key_method { label = None; form = None };
                  Auth_login.OAuth_method
                    { id = "oauth1"; label = "OAuth One";
                      form =
                        Some
                          [ Auth_login.form_field ~title:"Region"
                              ~options:[ ("us", "US"); ("eu", "EU") ]
                              ~key:"region" "string";
                            Auth_login.form_field ~hidden:true
                              ~default:(Json.String "sekrit") ~key:"token" "string" ] };
                  Auth_login.Command_method
                    { id = "cmd1"; label = "Run Cmd"; command = [ "true" ] } ]
              ~connections:
                [ Auth_models.Credential_connection
                    { id = "cred1"; label = "Cred One"; method_name = "key";
                      status = None; identity = None } ]
              ();
            Connect.integration ~id:"int3" ~name:"Integration Three"
              ~methods:
                [ Auth_login.Key_method
                    { label = None;
                      form =
                        Some
                          [ Auth_login.form_field ~hidden:true
                              ~default:(Json.String "dv") ~key:"hidden1" "string" ] } ]
              ~connections:[] ();
            Connect.integration ~id:"google-ai-plan" ~name:"Google AI Plan"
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
  ;
  (* ---- S2b panels + openers ---- *)
  let dump_panel st =
    match st.Tui_app.panel with
    | None -> p "panel none"
    | Some (kind, panel) ->
        p "panel.kind %s"
          (match kind with
           | Tui_app.Help -> "help" | Tui_app.Status -> "status"
           | Tui_app.Debug -> "debug" | Tui_app.Usage -> "usage"
           | Tui_app.Rename -> "rename" | Tui_app.Mcp_detail -> "mcp_detail"
           | Tui_app.Highlights -> "highlights" | Tui_app.Pair -> "pair"
           | Tui_app.Update -> "update" | Tui_app.Image_preview -> "image_preview"
           | Tui_app.Shell_output -> "shell_output" | Tui_app.Error_details -> "error_details"
           | Tui_app.Usage_model -> "usage_model" | Tui_app.Secret -> "secret"
           | Tui_app.Go_upsell -> "go_upsell" | Tui_app.Go_upsell_connect -> "go_upsell_connect"
           | Tui_app.Btw -> "btw" | Tui_app.Btw_prompt -> "btw_prompt"
           | Tui_app.Worktree_name -> "worktree_name" | Tui_app.Goal_panel -> "goal_panel"
           | Tui_app.Execute_panel -> "execute_panel" | Tui_app.Alert -> "alert"
           | Tui_app.Export_options -> "export_options" | Tui_app.Export_result -> "export_result"
           | Tui_app.Workspace_changes -> "workspace_changes" | Tui_app.Compact -> "compact"
           | Tui_app.Diff -> "diff" | Tui_app.Plugins -> "plugins"
           | Tui_app.Stats -> "stats" | Tui_app.Terminal -> "terminal"
           | Tui_app.Open_new_worktree -> "open_new_worktree");
        p "panel.title %s" (esc panel.Tui_dialogs.title);
        p "panel.size %d"
          (match panel.Tui_dialogs.size with
           | Tui_dialog.Medium -> 0 | Tui_dialog.Large -> 1 | Tui_dialog.Xlarge -> 2);
        p "panel.new_designs %d" (b01 panel.Tui_dialogs.new_designs);
        p "panel.footer_secondary %d" panel.Tui_dialogs.footer_secondary;
        List.iter (fun (a, b) -> p "panel.action %s|%s" a b) panel.Tui_dialogs.footer_actions;
        List.iter (fun i -> p "panel.muted %d" i) panel.Tui_dialogs.muted_lines;
        List.iter (fun line -> p "panel.line %s" (esc line)) panel.Tui_dialogs.lines
  in
  let open_panel_and_dump kind =
    upd (fun s -> Tui_app.open_panel s kind);
    dump_panel !st
  in
  p "case panel_setup";
  upd (fun s ->
      {
        s with
        Tui_app.rename_text = "new name";
        secret_name = "API_KEY";
        screens =
          {
            s.Tui_app.screens with
            highlights_version = "2.5.1";
            highlights_items =
              [
                { Tui_screens.highlight_title = "Faster startup";
                  body = "The `tui` now starts in half the time for large projects everywhere" };
                { Tui_screens.highlight_title = "New themes"; body = "Try `opencode` light" };
              ];
            pair_load =
              Tui_screens.Pair_loaded
                (Tui_screens.pair_info_of
                   ~urls:[ "http://192.168.1.5:4096/"; "http://localhost:4096" ]
                   ~code:"abc123" ~expires_in:600);
            update_state = Tui_screens.Update_available_version "2.6.0";
            images =
              [
                { Tui_screens.uri = "file:///tmp/a.png"; mention = Some "@a.png" };
                { Tui_screens.uri = "file:///tmp/b.png"; mention = None };
              ];
            shell_view =
              Some
                {
                  Tui_screens.shell_command = "make build";
                  shell_status = Tui_screens.Shell_exited (Some 2);
                  shell_output = Some "line one\n\027[31mred\027[0m text\r\nlast";
                  shell_omitted = true;
                  shell_error = None;
                };
            error_details =
              Some
                {
                  Tui_screens.error_title = "Plugin failed";
                  source = Some "/home/u/.config/opencode/plugin.ts";
                  error = "boom happened\nsecond line here";
                  context = Some "Plugin: demo";
                  diagnostic_ref = Some "ref-123";
                };
            diff_lines = [ "src/a.ml | 2 +-"; " 1 file changed" ];
            diff_files =
              [
                { Tui_feature.file = "src/a.ml"; patch = ""; additions = 1; deletions = 1; status = "modified" };
                { Tui_feature.file = "src/sub/b.ml"; patch = ""; additions = 3; deletions = 0; status = "added" };
              ];
            plugin_lines = [ "demo-plugin active" ];
            stats_lines = [ "tokens 1234" ];
            terminal_lines = [ "term one" ];
            plugin_entries =
              [
                { Tui_feature.key = "demo"; runtime = `Tui; internal = false;
                  id = Some "demo"; target = "/home/u/plugins/demo"; status = "active";
                  error = None; error_ref = None; version = Some "1.0"; outdated = false;
                  updating = false; local = true; package_target = None };
                { Tui_feature.key = "srv"; runtime = `Server; internal = false;
                  id = None; target = "npm:srv-pkg"; status = "failed";
                  error = Some "load failed"; error_ref = Some "err-9"; version = None;
                  outdated = true; updating = false; local = false;
                  package_target = Some "srv-pkg@2" };
                { Tui_feature.key = "core"; runtime = `Tui; internal = true;
                  id = Some "core"; target = "builtin"; status = "inactive";
                  error = None; error_ref = None; version = None; outdated = false;
                  updating = false; local = false; package_target = None };
              ];
          };
      });
  p "case panel_help"; open_panel_and_dump Tui_app.Help;
  p "case panel_status"; open_panel_and_dump Tui_app.Status;
  p "case panel_debug"; open_panel_and_dump Tui_app.Debug;
  p "case panel_usage"; open_panel_and_dump Tui_app.Usage;
  p "case panel_rename"; open_panel_and_dump Tui_app.Rename;
  p "case panel_secret"; open_panel_and_dump Tui_app.Secret;
  p "case panel_mcp_detail"; open_panel_and_dump Tui_app.Mcp_detail;
  p "case panel_highlights"; open_panel_and_dump Tui_app.Highlights;
  p "case panel_pair"; open_panel_and_dump Tui_app.Pair;
  p "case panel_update"; open_panel_and_dump Tui_app.Update;
  p "case panel_image"; open_panel_and_dump Tui_app.Image_preview;
  p "case panel_shell"; open_panel_and_dump Tui_app.Shell_output;
  p "case panel_error"; open_panel_and_dump Tui_app.Error_details;
  p "case panel_usage_model"; open_panel_and_dump Tui_app.Usage_model;
  p "case panel_diff"; open_panel_and_dump Tui_app.Diff;
  p "diff_expanded %s"
    (String.concat "," (List.map string_of_int !st.Tui_app.diff_expanded));
  p "case panel_plugins"; open_panel_and_dump Tui_app.Plugins;
  p "case panel_stats"; open_panel_and_dump Tui_app.Stats;
  p "case panel_terminal"; open_panel_and_dump Tui_app.Terminal;
  p "case panel_compact"; open_panel_and_dump Tui_app.Compact;
  p "case open_go_upsell";
  upd (fun s -> Tui_app.open_go_upsell s);
  dump_panel !st;
  p "go_selected %s" !st.Tui_app.go_selected;
  p "case open_go_connect";
  upd (fun s -> Tui_app.open_go_upsell_connect s);
  dump_panel !st;
  upd (fun s -> Tui_app.set_go_attempt s (Some { Tui_screens.go_url = "https://x"; go_instructions = None }));
  open_panel_and_dump Tui_app.Go_upsell_connect;
  p "case open_btw";
  upd (fun s -> Tui_app.open_btw s ~question:"why?" ~answer:"because\nreasons");
  dump_panel !st;
  p "case open_btw_prompt";
  upd (fun s -> Tui_app.open_btw_prompt s);
  dump_panel !st;
  p "case open_goal_none";
  upd (fun s -> Tui_app.open_goal s None);
  dump_panel !st;
  dump_toast ();
  p "case open_goal";
  upd (fun s ->
      Tui_app.open_goal s
        (Some { Tui_screens.goal_objective = "ship it"; goal_status = Tui_screens.Goal_paused; goal_reason = None }));
  dump_panel !st;
  p "case open_execute";
  upd (fun s -> Tui_app.open_execute s { Tui_screens.execute_code = None; execute_output = None; execute_status = "running step 2"; execute_failed = false; execute_completed = false });
  dump_panel !st;
  p "case open_alert";
  upd (fun s -> Tui_app.open_alert s ~title:"Heads up" ~message:"something happened");
  dump_panel !st;
  p "case open_export";
  upd (fun s -> Tui_app.open_export s);
  dump_panel !st;
  p "export_row %s" !st.Tui_app.export_row;
  p "case open_export_result";
  upd (fun s -> Tui_app.open_export_result s "/tmp/out.md");
  dump_panel !st;
  p "case open_workspace_changes";
  upd (fun s ->
      Tui_app.open_workspace_changes s
        [ { Tui_screens.change_file = "a.ml"; change_status = "modified"; change_additions = 2; change_deletions = 1 } ]);
  dump_panel !st;
  p "wc_active %s" !st.Tui_app.workspace_changes_active;
  p "case open_usage";
  upd (fun s -> Tui_app.open_usage s);
  dump_panel !st;
  p "case panel_worktree_name"; open_panel_and_dump Tui_app.Worktree_name;
  p "case panel_open_new_worktree";
  upd (fun s -> { s with Tui_app.open_view_project = Some "proj1" });
  open_panel_and_dump Tui_app.Open_new_worktree;
  p "case cycle_agent";
  upd (fun s ->
      { s with Tui_app.agents = [ ("build", None); ("plan", None); ("explore", None) ] });
  let cycle_dump label direction =
    let st', effect = Tui_app.cycle_agent_dir !st direction in
    st := st';
    p "%s %s" label
      (match effect with
       | Tui_app.Agent_selected a -> "agent:" ^ a
       | Tui_app.Continue -> "continue"
       | Tui_app.Variant_selected _ -> "variant")
  in
  cycle_dump "cycle1" 1;
  cycle_dump "cycle2" 1;
  cycle_dump "cycle3" 1;
  cycle_dump "cycle_rev" (-1);
  upd (fun s ->
      let tui = Tui_app.tui s in
      { s with live = { s.Tui_app.live with app = { s.Tui_app.live.app with tui = { tui with Tui.agent = "hidden" } } } });
  cycle_dump "cycle_hidden" 1;
  cycle_dump "cycle_hidden_rev" (-1);
  p "case cycle_variant";
  upd (fun s -> { s with Tui_app.variants = [ "default"; "low"; "high" ]; variant_current = None });
  let variant_dump label =
    let st', effect = Tui_app.cycle_variant !st in
    st := st';
    p "%s %s" label
      (match effect with
       | Tui_app.Variant_selected v -> "variant:" ^ sopt v
       | _ -> "other")
  in
  variant_dump "var1";
  variant_dump "var2";
  variant_dump "var3";
  p "case fork_settled";
  upd (fun s -> Tui_app.set_fork_pending s true);
  p "fork_pending %d" (b01 !st.Tui_app.fork_pending);
  upd (fun s -> Tui_app.fork_settled s ses2 ~restored_prompt:(Some "restored text"));
  p "fork_pending %d" (b01 !st.Tui_app.fork_pending);
  p "input.text %s" (esc !st.Tui_app.input.Tui_input.text);
  p "input.cursor %d" !st.Tui_app.input.Tui_input.cursor;
  dump_toast ();
  p "case fork_failed";
  upd (fun s -> Tui_app.fork_failed s "fork exploded");
  dump_toast ();
  p "case revert_settled";
  upd (fun s -> { s with Tui_app.input = { s.Tui_app.input with Tui_input.text = "draft" } });
  upd (fun s -> Tui_app.revert_settled s ~restored_prompt:(Some "old prompt"));
  p "input.text %s" (esc !st.Tui_app.input.Tui_input.text);
  p "input.mode %s"
    (match !st.Tui_app.input.Tui_input.mode with Tui_input.Normal -> "normal" | _ -> "other");
  p "case terminal_pane";
  upd (fun s -> Tui_app.open_terminal_pane s ~title:"shell" ~cols:40 ~rows:10);
  p "terminal_active %d" (b01 !st.Tui_app.terminal_active);
  p "terminal_title %s" !st.Tui_app.terminal_title;
  upd (fun s -> Tui_app.feed_terminal s "hello \027]0;my title\007world");
  p "terminal_title %s" !st.Tui_app.terminal_title;
  upd (fun s -> Tui_app.resize_terminal s ~cols:30 ~rows:8);
  p "terminal_responses %s" (esc (Tui_app.drain_terminal_responses !st));
  upd (fun s -> Tui_app.set_terminal_failure s "pty died");
  p "terminal_failure %s" (sopt !st.Tui_app.terminal_failure);
  upd (fun s -> Tui_app.close_terminal_pane s);
  p "terminal_active %d" (b01 !st.Tui_app.terminal_active);
  p "case plugins_dialog";
  upd (fun s -> Tui_app.open_plugins_dialog s);
  dump_dialog !st;
  p "plugin_selected %d" !st.Tui_app.plugin_selected;
  p "case plugins_entries";
  List.iter
    (fun (e : Tui_feature.plugin_entry) ->
      p "plugin %s|%s|%s|%d" e.key e.status (match e.id with Some i -> i | None -> "-") (b01 e.updating))
    (Tui_app.plugin_entries !st);
  p "case plugins_rebuild";
  upd (fun s -> Tui_app.set_plugin_updating s [ "srv" ]);
  upd (fun s ->
      match s.Tui_app.dialog with
      | Some (_, d) -> Tui_app.rebuild_plugins_dialog s d
      | None -> s);
  dump_dialog !st;
  p "case plugin_detail";
  let srv_entry =
    List.find (fun (e : Tui_feature.plugin_entry) -> e.key = "srv") (Tui_app.plugin_entries !st)
  in
  upd (fun s -> Tui_app.open_plugin_detail s srv_entry 1);
  dump_panel !st;
  p "case plugin_toggle_revert";
  upd (fun s -> Tui_app.plugin_toggle_revert s "demo");
  List.iter
    (fun (e : Tui_feature.plugin_entry) -> p "plugin %s|%s" e.key e.status)
    (Tui_app.plugin_entries !st);
  p "case shell_output_job";
  let fixture_path =
    Filename.concat
      (Option.value (Sys.getenv_opt "EVIDENCE")
         ~default:"/home/hatch/workspace/goals/goal/hidden_files/ococ-port-aj2-evidence")
      "shell_fixture.txt"
  in
  let oc = open_out fixture_path in
  output_string oc "fixture line\nsecond line";
  close_out oc;
  let session_id = (Tui_app.tui !st).Tui.session.Session.id in
  let job =
    Background_jobs.register ~session_id ~kind:Background_jobs.Shell
      ~command:"cat fixture" ~path:fixture_path ~id:"job1" ()
  in
  job.Background_jobs.status <- Background_jobs.Completed;
  job.Background_jobs.notice_metadata := [ ("exit", Json.Number "3") ];
  upd (fun s -> Tui_app.open_shell_output s "job1");
  dump_panel !st;
  upd (fun s -> Tui_app.open_shell_output s "missing-job");
  dump_panel !st;
  p "case metrics";
  let (total, view, max_offset, offset) = Tui_app.transcript_metrics !st in
  p "metrics.total %d" (total);
  p "metrics.view %d" (view);
  p "metrics.max %d" (max_offset);
  p "metrics.offset %d" (offset);
  p "inner_width %d" ((Tui_app.transcript_inner_width !st));
  p "bottom_height %d" (Tui_app.transcript_bottom_height ~width:(Tui_app.transcript_inner_width !st) ~height:24 !st);
  p "case move_transcript";
  st := Tui_app.move_transcript !st 2;
  p "offset %d" ((Option.value !st.Tui_app.transcript_offset ~default:(-1)));
  st := Tui_app.move_transcript !st (-5);
  p "offset %d" ((Option.value !st.Tui_app.transcript_offset ~default:(-1)));
  st := Tui_app.transcript_last !st;
  p "offset %d" ((Option.value !st.Tui_app.transcript_offset ~default:(-1)));
  st := Tui_app.transcript_first !st;
  p "offset %d" ((Option.value !st.Tui_app.transcript_offset ~default:(-1)));
  st := Tui_app.set_transcript_offset !st 999;
  p "offset %d" ((Option.value !st.Tui_app.transcript_offset ~default:(-1)));
  p "case jump";
  (match Tui_app.message_line_offset !st "msg_2" with
   | Some o -> p "offset.msg2 %d" o
   | None -> p "offset.msg2 none");
  (match Tui_app.message_line_offset !st "nope" with
   | Some o -> p "offset.nope %d" o
   | None -> p "offset.nope none");
  st := Tui_app.jump_to_message !st "msg_2";
  p "offset %d" ((Option.value !st.Tui_app.transcript_offset ~default:(-1)));
  p "case on_move_models";
  st := Tui_app.open_dialog !st Models;
  (match !st.Tui_app.dialog with Some (k, d) -> st := Tui_app.dialog_on_move !st k d | None -> ());
  dump_dialog !st;
  p "case on_move_settings";
  st := Tui_app.open_dialog !st Settings;
  (match !st.Tui_app.dialog with Some (k, d) -> st := Tui_app.dialog_on_move !st k d | None -> ());
  dump_dialog !st;
  p "case on_move_mcps";
  st := Tui_app.open_dialog !st Mcps;
  (match !st.Tui_app.dialog with Some (k, d) -> st := Tui_app.dialog_on_move !st k d | None -> ());
  dump_dialog !st;
  p "case on_move_themes";
  st := Tui_app.open_dialog !st Themes;
  (match !st.Tui_app.dialog with Some (k, d) -> st := Tui_app.dialog_on_move !st k d | None -> ());
  p "theme %s" (!st.Tui_app.theme_name);
  dump_dialog !st;
  p "case on_move_timeline";
  st := Tui_app.open_dialog !st Timeline;
  (match !st.Tui_app.dialog with Some (k, d) -> st := Tui_app.dialog_on_move !st k d | None -> ());
  p "offset %d" ((Option.value !st.Tui_app.transcript_offset ~default:(-1)));
  let dump_action act =
    match act with
    | Tui_app.Model_selected v -> p "action model_selected %s" v
    | Tui_app.Continue -> p "action continue"
    | Tui_app.Command c -> p "action command %s" (esc c)
    | Tui_app.Activate_session id -> p "action activate %s" id
    | Tui_app.Agent_selected a -> p "action agent %s" a
    | Tui_app.Variant_selected v ->
        p "action variant %s" (Option.value v ~default:"none")
    | Tui_app.Connect_selected id -> p "action connect_selected %s" id
    | Tui_app.Connect_method_selected (id, m) ->
        p "action connect_method %s %s" id (esc m)
    | Tui_app.Connect_form_answer (id, m, answers) ->
        p "action form_answer %s %s %s" id (esc m)
          (String.concat ","
             (List.map
                (fun (k, v) -> k ^ "=" ^ Json.to_string v)
                answers))
    | Tui_app.Submit t -> p "action submit %s" (esc t)
    | Tui_app.Shell_command t -> p "action shell %s" (esc t)
    | Tui_app.Copy_selection t -> p "action copy_selection %s" t
    | Tui_app.Exit -> p "action exit"
    | Tui_app.Secret_remove n -> p "action secret_remove %s" n
    | Tui_app.Connect_prompt_warning -> p "action connect_prompt_warning"
    | Tui_app.Rename_submit (id, title) ->
        p "action rename_submit %s %s"
          (if id = Session.id (Tui_app.tui !st).Tui.session then "CUR" else id)
          (esc title)
    | Tui_app.Mcp_sign_in id -> p "action mcp_sign_in %s" id
    | Tui_app.Skill_selected s -> p "action skill %s" s
    | Tui_app.Stash_selected s -> p "action stash %s" s
    | Tui_app.Experiment_changed (id, on) ->
        p "action experiment %s %d" id (b01 on)
    | Tui_app.Open_selected target ->
        (match target with
         | Tui_screens.Open_session id -> p "action open_session %s" id
         | Tui_screens.Open_project { directory; project_id } ->
             p "action open_project %s %s" (esc directory)
               (Option.value project_id ~default:"none"))
    | Tui_app.Workspace_selected sel ->
        (match sel with
         | Worktree.Directory { directory; subdirectory } ->
             p "action workspace %s %d" (esc directory) (b01 subdirectory)
         | _ -> p "action workspace other")
    | _ -> p "action other"
  in
  let dump_connect st =
    match st.Tui_app.connect_view with
    | None -> p "connect none"
    | Some view ->
        (match view with
         | Tui_app.Connect_accounts { integration_id = integration; dialog; deleting } ->
             p "connect accounts %s del=%s items=%d sel=%s title=%s" integration
               (Option.value deleting ~default:"none")
               (List.length (Tui_dialog.visible_options dialog))
               (match Tui_dialog.selected_option dialog with
                | Some item -> item.Tui_dialog.value
                | None -> "add")
               (esc dialog.Tui_dialog.title)
         | Tui_app.Connect_methods { integration_id = integration; dialog } ->
             p "connect methods %s items=%d sel=%s title=%s" integration
               (List.length (Tui_dialog.visible_options dialog))
               (match Tui_dialog.selected_option dialog with
                | Some item -> item.Tui_dialog.value
                | None -> "add")
               (esc dialog.Tui_dialog.title)
         | Tui_app.Connect_key prompt ->
             p "connect key %s title=%s err=%s text=%s cur=%d"
               prompt.Tui_app.cp_integration
               (esc prompt.Tui_app.cp_title)
               (Option.value prompt.Tui_app.cp_error ~default:"none")
               (esc prompt.Tui_app.cp_text) prompt.Tui_app.cp_cursor
         | Tui_app.Connect_oauth { integration_id = integration; title; attempt; message } ->
             p "connect oauth %s title=%s msg=%s attempt=%s" integration
               (esc title) (esc message)
               (match attempt with None -> "none" | Some a -> a.Connect.attempt_id)
         | Tui_app.Connect_oauth_code (prompt, attempt) ->
             p "connect oauth_code %s title=%s att=%s text=%s cur=%d"
               prompt.Tui_app.cp_integration
               (esc prompt.Tui_app.cp_title) attempt.Connect.attempt_id
               (esc prompt.Tui_app.cp_text) prompt.Tui_app.cp_cursor
         | Tui_app.Connect_oauth_paste (prompt, attempt) ->
             p "connect oauth_paste %s title=%s att=%s text=%s cur=%d"
               prompt.Tui_app.cp_integration
               (esc prompt.Tui_app.cp_title) attempt.Connect.attempt_id
               (esc prompt.Tui_app.cp_text) prompt.Tui_app.cp_cursor
         | Tui_app.Connect_command { integration_id = integration; title; output; message } ->
             p "connect command %s title=%s out=%s msg=%s" integration
               (esc title) (esc output) (esc message)
         | Tui_app.Connect_rename_account
             { integration_id; credential_id; text; cursor } ->
             p "connect rename %s cred=%s text=%s cur=%d" integration_id
               credential_id (esc text) cursor
         | Tui_app.Connect_form form ->
             p "connect form %s %s title=%s fields=%d sel=%d text=%s cur=%d"
               form.Tui_app.cf_integration form.Tui_app.cf_method
               (esc form.Tui_app.cf_title)
               (List.length form.Tui_app.cf_fields)
               form.Tui_app.cf_selected (esc form.Tui_app.cf_text)
               form.Tui_app.cf_cursor;
             p "formx ed=%d err=%s multi=%s filter=%s opened=%d opening=%d ans=%s done=%s cur=%s"
               (b01 form.Tui_app.cf_editing)
               (Option.value form.Tui_app.cf_error ~default:"none")
               (String.concat "|" form.Tui_app.cf_multi)
               (esc form.Tui_app.cf_filter)
               (b01 form.Tui_app.cf_opened) (b01 form.Tui_app.cf_opening)
               (String.concat ","
                  (List.map
                     (fun (k, v) -> k ^ "=" ^ Json.to_string v)
                     form.Tui_app.cf_answers))
               (String.concat "|" form.Tui_app.cf_done)
               (match Tui_app.connect_form_current form with
                | Some field -> field.Auth_login.key
                | None -> "-")
         | _ -> p "connect other")
  in
  p "case goal_text";
  p "goal %d" (b01 (Tui_app.is_goal_command_text "/goal"));
  p "goal %d" (b01 (Tui_app.is_goal_command_text "/goal run it"));
  p "goal %d" (b01 (Tui_app.is_goal_command_text "/goal\tx"));
  p "goal %d" (b01 (Tui_app.is_goal_command_text "/goalx"));
  p "goal %d" (b01 (Tui_app.is_goal_command_text "  /goal  "));
  p "case admit_user";
  Tui_app.admit_user ~id:"m_new" ~time_created:1767225600000L !st "hello again";
  Tui_app.admit_user ~id:"m_new" ~time_created:1767225600000L !st "duplicate";
  p "history %s"
    (String.concat ","
       (List.map (fun m -> esc (Message.text_of m))
          (Session.history (Tui_app.tui !st).Tui.session)));
  p "case admit_pending";
  st := Tui_app.admit_pending !st ~delivery:Tui_app.Steer ~text:"steer text" ~files:[];
  p "queued %d" (List.length !st.Tui_app.queued);
  (match !st.Tui_app.queued with
   | e :: _ ->
       p "pending.text %s" (esc e.Tui_app.pending_text);
       p "pending.session %s" e.Tui_app.pending_session_id;
       p "pending.delivery %s"
         (match e.Tui_app.pending_delivery with
          | Tui_app.Steer -> "steer" | Tui_app.Queue -> "queue")
   | [] -> p "pending none");
  p "offset %d" (Option.value !st.Tui_app.transcript_offset ~default:(-1));
  p "history %s"
    (String.concat ","
       (List.map (fun m -> esc (Message.text_of m))
          (Session.history (Tui_app.tui !st).Tui.session)));
  st :=
    Tui_app.set_model_labels !st ~provider:"prov2" ~model:"mod2"
      ~model_label:"Model Two" ~provider_label:"Provider Two"
      ~context_limit:None;
  st := Tui_app.admit_pending !st ~delivery:Tui_app.Queue ~text:"queued text" ~files:[];
  p "history %s"
    (String.concat ","
       (List.map (fun m -> esc (Message.text_of m))
          (Session.history (Tui_app.tui !st).Tui.session)));
  p "case subagents_composer";
  st :=
    { !st with
      sessions =
        [ Tui_dialog.make_session_entry ~id:"ses_aaa" ~title:"First"
            ~directory:"/work" ~project_id:"proj1" ~created_ms:1700000000000L
            ~updated_ms:1700003600000L ();
          Tui_dialog.make_session_entry ~id:"ses_bbb" ~title:"Second"
            ~directory:"/work" ~project_id:"proj1" ~created_ms:1700000001000L
            ~updated_ms:1700007200000L ();
          Tui_dialog.make_session_entry ~id:"ses_child" ~title:"Child One"
            ~directory:"/work" ~project_id:"proj1" ~parent_id:"ses_bbb"
            ~gutter:"*" ~created_ms:1700000002000L
            ~updated_ms:1700007200000L ();
          Tui_dialog.make_session_entry ~id:"ses_grand" ~title:"Grand"
            ~directory:"/work" ~project_id:"proj1" ~parent_id:"ses_child"
            ~created_ms:1700000003000L ~updated_ms:1700007200000L ();
          Tui_dialog.make_session_entry ~id:"ses_ccc" ~title:"Old"
            ~directory:"/other" ~project_id:"proj2" ~archived:true
            ~parent_id:"ses_bbb" ~created_ms:1690000000000L
            ~updated_ms:1690003600000L () ] };
  let st2, act = Tui_app.open_subagents_composer !st in
  st := st2;
  p "composer.open %d" (b01 !st.Tui_app.composer.Tui_sidebar.open_);
  p "composer.tab %s"
    (Tui_sidebar.composer_tab_label !st.Tui_app.composer.Tui_sidebar.active_tab);
  p "composer.selected %d" !st.Tui_app.composer.Tui_sidebar.selected;
  List.iter
    (fun (tab, labels) ->
      p "composer.entries %s %s" (Tui_sidebar.composer_tab_label tab)
        (String.concat "|" labels))
    !st.Tui_app.composer.Tui_sidebar.entries;
  List.iter
    (fun (tab, ids) ->
      p "composer.ids %s %s" (Tui_sidebar.composer_tab_label tab)
        (String.concat "|" ids))
    !st.Tui_app.composer.Tui_sidebar.entry_ids;
  let st2, _ = Tui_app.open_subagents_composer !st in
  st := st2;
  p "composer.open %d" (b01 !st.Tui_app.composer.Tui_sidebar.open_);
  p "case media_draft";
  st :=
    { !st with
      input =
        { !st.Tui_app.input with
          files =
            [ { Tui_input.uri = "data:image/png;base64,AAA"; name = Some "a.png";
                path = None; label = "img1"; start = 0; stop = 1 };
              { Tui_input.uri = "data:image/png;base64,AAA"; name = Some "a.png";
                path = None; label = "img1"; start = 0; stop = 1 };
              { Tui_input.uri = "data:video/mp4;base64,BBB"; name = Some "v.mp4";
                path = None; label = "vid1"; start = 0; stop = 1 };
              { Tui_input.uri = "data:text/plain;base64,CCC"; name = Some "n.txt";
                path = None; label = "txt1"; start = 0; stop = 1 } ] } };
  List.iter
    (fun (i : Tui_screens.image_item) ->
      p "draft_image %s %s" (esc i.Tui_screens.uri)
        (Option.value i.Tui_screens.mention ~default:"-"))
    (Tui_app.draft_images !st);
  List.iter
    (fun (i : Tui_screens.media_item) ->
      p "draft_media %s %s %s" i.Tui_screens.media_id i.Tui_screens.mime
        (match i.Tui_screens.kind with
         | Tui_screens.Media_image -> "image"
         | Tui_screens.Media_video -> "video"
         | Tui_screens.Media_other -> "other"))
    (Tui_app.draft_media !st);
  p "case open_prompt_images";
  let st2, _ = Tui_app.open_prompt_images !st in
  st := st2;
  dump_panel !st;
  p "case session_gallery";
  st :=
    { !st with
      screens =
        { !st.Tui_app.screens with
          experiments_flag_enabled = (fun f -> f = "rich_media") } };
  ignore
    (Session.add_message (Tui_app.tui !st).Tui.session
       (Message.assistant ~id:"m_vid" ~agent:"build"
          ~model:{ Message.id = "mod1"; providerID = "prov"; variant = None }
          ~time_completed:1700000005000L
          [ Message.Text
              { text =
                  "see /home/hatch/workspace/goals/goal/hidden_files/ococ-port-aj2-evidence/clip.mp4 now";
                native = None };
            Message.Tool
              { id = "tool1"; name = "shot"; executed = None; native = None;
                state =
                  Message.Completed
                    { input = [];
                      content =
                        [ Message.ToolFile
                            { uri = "data:image/png;base64,ZZZ";
                              mime = "image/png"; name = Some "shot.png" } ];
                      metadata = None };
                time_created = 1700000004000L; time_ran = None;
                time_completed = Some 1700000005000L } ]));
  List.iter
    (fun (i : Tui_screens.media_item) ->
      p "gallery %s %s %s" i.Tui_screens.media_id i.Tui_screens.mime
        (Option.value i.Tui_screens.name ~default:"-"))
    (Tui_app.session_gallery !st);
  p "case open_session_media";
  let st2, _ = Tui_app.open_session_media !st in
  st := st2;
  p "media_viewer %d" (b01 !st.Tui_app.media_viewer);
  p "media_items %d" (List.length !st.Tui_app.media_items);
  p "image_index %d" !st.Tui_app.image_index;
  dump_panel !st;
  p "case media_pip";
  let st2, _ = Tui_app.media_to_pip !st in
  st := st2;
  p "pip %d" (b01 (!st.Tui_app.pip_item <> None));
  p "media_viewer %d" (b01 !st.Tui_app.media_viewer);
  let st2, _ = Tui_app.pip_expand !st in
  st := st2;
  p "pip %d" (b01 (!st.Tui_app.pip_item <> None));
  p "media_viewer %d" (b01 !st.Tui_app.media_viewer);
  p "case cycle_model";
  let st2, act = Tui_app.cycle_model !st ~favorite:false 1 in
  st := st2;
  dump_action act;
  p "tui.model %s/%s" (Tui_app.tui !st).Tui.provider (Tui_app.tui !st).Tui.model;
  let st2, act = Tui_app.cycle_model !st ~favorite:false (-1) in
  st := st2;
  dump_action act;
  p "tui.model %s/%s" (Tui_app.tui !st).Tui.provider (Tui_app.tui !st).Tui.model;
  let st2, act = Tui_app.cycle_model !st ~favorite:true 1 in
  st := st2;
  dump_action act;
  p "tui.model %s/%s" (Tui_app.tui !st).Tui.provider (Tui_app.tui !st).Tui.model;
  p "case dispatch";
  let mask_copy t =
    String.split_on_char '\n' t
    |> List.map (fun line ->
           if String.length line >= 12 && String.sub line 0 12 = "**Created:**" then
             "**Created:** DATE"
           else if String.length line >= 12 && String.sub line 0 12 = "**Updated:**" then
             "**Updated:** DATE"
           else if String.length line >= 2 && String.sub line 0 2 = "# "
                   && (let rec has i =
                         i + 10 <= String.length line
                         && (String.sub line i 10 = "session - " || has (i + 1))
                       in
                       has 0)
           then "# TITLE"
           else line)
    |> String.concat "\n"
  in
  let effect_name act =
    match act with
    | Tui_app.Continue -> "continue"
    | Tui_app.Exit -> "exit"
    | Tui_app.Command c -> "command:" ^ c
    | Tui_app.Activate_session id -> "activate:" ^ id
    | Tui_app.Open_url u -> "url:" ^ u
    | Tui_app.Copy_selection t -> "copy:" ^ esc (mask_copy t)
    | Tui_app.Setting_changed (id, v) ->
        "setting:" ^ id ^ "="
        ^ (match v with
           | Tui_dialogs.SBool b -> "bool:" ^ (if b then "true" else "false")
           | Tui_dialogs.SString s -> "str:" ^ s
           | Tui_dialogs.SNumber f -> "num:" ^ string_of_int (Int64.to_int (Int64.bits_of_float f)))
    | Tui_app.Setting_open_picker id -> "picker:" ^ id
    | Tui_app.Plugin_panel_close -> "plugin_panel_close"
    | Tui_app.Submit t -> "submit:" ^ esc t
    | Tui_app.Open_editor t -> "editor:" ^ esc t
    | Tui_app.Connect_selected id -> "connect:" ^ id
    | Tui_app.Model_selected v -> "model:" ^ v
    | Tui_app.Agent_selected a -> "agent:" ^ a
    | Tui_app.Variant_selected v -> "variant:" ^ sopt v
    | _ -> "other"
  in
  let sid_name id =
    if id = "ses_aaa" || id = "ses_bbb" then id else "NEW"
  in
  let dump_dispatch () =
    p "session %s" (sid_name (Session.id (Tui_app.tui !st).Tui.session));
    p "history %s"
      (String.concat ","
         (List.map (fun m -> esc (Message.text_of m))
            (Session.history (Tui_app.tui !st).Tui.session)));
    p "queued %d" (List.length !st.Tui_app.queued);
    p "input.text %s" (esc !st.Tui_app.input.Tui_input.text);
    p "tabs %s"
      (String.concat ","
         (List.map
            (fun (t : Tui_sidebar.tab) -> sid_name t.Tui_sidebar.session_id)
            !st.Tui_app.tabs.Tui_sidebar.tabs));
    p "tabs.active %s" (sid_name !st.Tui_app.tabs.Tui_sidebar.active);
    dump_dialog !st;
    dump_panel !st;
    dump_toast ()
  in
  let dispatch cmd =
    let st2, act = Tui_app.dispatch_command !st cmd in
    st := st2;
    p "effect %s" (effect_name act);
    dump_dispatch ()
  in
  dispatch "app.exit";
  dispatch "app.debug";
  p "debug_fps %d" (b01 !Tui_app.debug_fps_enabled);
  dispatch "app.console";
  dispatch "docs.open";
  dispatch "service.restart";
  dispatch "location.reload";
  dispatch "terminal.suspend";
  dispatch "unknown.command";
  dispatch "plugin.command:custom";
  dispatch "setting:theme.name";
  p "settings_current %s" (sopt !st.Tui_app.settings_current);
  dispatch "session.timeline";
  dispatch "session.fork";
  dispatch "session.compact";
  dispatch "session.compact";
  dispatch "session.undo";
  dispatch "session.undo";
  dispatch "session.redo";
  dispatch "session.redo";
  dispatch "messages.copy";
  dispatch "session.copy.id";
  dispatch "session.copy";
  dispatch "session.messages_last_user";
  dispatch "session.find";
  st :=
    { !st with
      screens =
        { !st.Tui_app.screens with
          experiments_flag_enabled = (fun f -> f = "session-find") } };
  dispatch "session.find";
  dispatch "command.palette.show";
  dispatch "model.list";
  dispatch "agent.list";
  dispatch "session.list";
  dispatch "theme.switch";
  dispatch "provider.connect";
  dispatch "session.aside";
  dispatch "variant.list";
  dispatch "mcp.list";
  dispatch "prompt.skills";
  dispatch "opencode.settings";
  dispatch "open.menu";
  dispatch "session.move";
  dispatch "opencode.highlights";
  dispatch "opencode.update";
  dispatch "server.pair";
  dispatch "help.show";
  dispatch "opencode.status";
  dispatch "opencode.debug";
  dispatch "usage.show";
  dispatch "session.export";
  dispatch "session.rename";
  p "rename_text %s" (esc !st.Tui_app.rename_text);
  dispatch "theme.mode";
  p "theme_mode %s" (mode_name !st.Tui_app.theme_mode);
  dispatch "session.sidebar.toggle";
  p "sidebar.visible %d" (b01 !st.Tui_app.sidebar.Tui_sidebar.visible);
  dispatch "pane.focus.right";
  p "plugin_panel_focused %d" (b01 !st.Tui_app.plugin_panel_focused);
  dispatch "pane.focus.left";
  dispatch "composer.toggle";
  p "composer.open %d" (b01 !st.Tui_app.composer.Tui_sidebar.open_);
  dispatch "session.child.first";
  dispatch "session.parent";
  dispatch "prompt.editor";
  dispatch "app.toggle.diffwrap";
  dispatch "app.toggle.diffwrap";
  dispatch "session.toggle.scrollbar";
  p "scrollbar %d" (b01 !st.Tui_app.screens.session_scrollbar);
  dispatch "session.toggle.thinking";
  dispatch "session.toggle.exploration_grouping";
  dispatch "session.verbosity.cycle";
  dispatch "session.verbosity.cycle";
  dispatch "session.page.up";
  p "offset %s" (iopt !st.Tui_app.transcript_offset);
  dispatch "session.page.down";
  p "offset %s" (iopt !st.Tui_app.transcript_offset);
  dispatch "session.line.up";
  p "offset %s" (iopt !st.Tui_app.transcript_offset);
  dispatch "session.first";
  p "offset %s" (iopt !st.Tui_app.transcript_offset);
  dispatch "session.last";
  p "offset %s" (iopt !st.Tui_app.transcript_offset);
  dispatch "model.cycle_recent";
  dispatch "agent.cycle";
  dispatch "agent.cycle.reverse";
  dispatch "variant.cycle";
  dispatch "session.terminal";
  dispatch "terminal.toggle";
  dispatch "terminal.toggle";
  dispatch "terminal.close";
  dispatch "terminal.select";
  dispatch "diff.open";
  st := { !st with plugin_disabled = [ "opencode.diff" ] };
  dispatch "diff.open";
  dispatch "stats.open";
  dispatch "plugins.list";
  dispatch "session.queued_prompts";
  dispatch "session.media.view";
  dispatch "prompt.images.view";
  dispatch "media.pip.toggle";
  dispatch "media.pip.close";
  dispatch "session.tab.close";
  dispatch "session.tab.reopen";
  p "case dispatch_queue";
  st :=
    { !st with
      input =
        Tui_input.create ~width:!st.Tui_app.input.Tui_input.width () };
  dispatch "prompt.queue";
  st :=
    { !st with
      input =
        { !st.Tui_app.input with text = "exit"; cursor = 4 } };
  dispatch "prompt.queue";
  st :=
    { !st with
      input =
        { !st.Tui_app.input with text = "/rename x"; cursor = 9 } };
  dispatch "prompt.queue";
  st :=
    { !st with
      input =
        { !st.Tui_app.input with text = "queued prompt"; cursor = 13 } };
  dispatch "prompt.queue";
  p "running %d" (b01 (Tui_app.is_running !st));
  st :=
    { !st with
      input =
        { !st.Tui_app.input with text = "second queue"; cursor = 12 } };
  dispatch "prompt.queue";
  Tui_app.server_command_hook :=
    (fun ~session_id:_ ~name:_ ~args:_ -> Some (Ok (Some "expanded text")));
  st :=
    { !st with
      input =
        { !st.Tui_app.input with text = "/custom arg"; cursor = 11 } };
  dispatch "prompt.queue";
  Tui_app.server_command_hook :=
    (fun ~session_id:_ ~name:_ ~args:_ -> Some (Error "boom"));
  st :=
    { !st with
      input =
        { !st.Tui_app.input with text = "/custom arg"; cursor = 11 } };
  dispatch "prompt.queue";
  Tui_app.server_command_hook :=
    (fun ~session_id:_ ~name:_ ~args:_ -> None);
  p "case dispatch_slash";
  let slash name =
    let st2, act = Tui_app.dispatch_slash !st name in
    st := st2;
    p "effect %s" (effect_name act);
    dump_dispatch ()
  in
  slash "rename";
  slash "login";
  slash "nosuchcmd";
  p "case dispatch_new";
  dispatch "session.new";
  dispatch "session.aside";
  p "case change_setting";
  let setting_index id =
    let rec go i = function
      | [] -> -1
      | (s : Tui_dialogs.setting) :: rest ->
          if Tui_dialogs.setting_id s = id then i else go (i + 1) rest
    in
    go 0 Tui_dialogs.settings
  in
  let change id direction =
    st := Tui_app.open_dialog !st Tui_app.Settings;
    let dialog =
      { (snd (Option.get !st.Tui_app.dialog)) with
        Tui_dialog.selected = 0;
        filter = "" }
    in
    let items = Tui_dialog.visible_options dialog in
    let rec find_sel i = function
      | [] -> 0
      | (it : Tui_dialog.item) :: rest ->
          if it.Tui_dialog.value = string_of_int (setting_index id) then i
          else find_sel (i + 1) rest
    in
    let dialog = { dialog with Tui_dialog.selected = find_sel 0 items } in
    let st2, act = Tui_app.change_setting !st dialog direction in
    st := st2;
    p "effect %s" (effect_name act);
    p "screens.thinking %d" (b01 !st.Tui_app.screens.session_thinking_show);
    p "screens.tps %d" (b01 !st.Tui_app.screens.session_tps);
    p "screens.verbosity %s" !st.Tui_app.screens.session_verbosity;
    dump_dispatch ()
  in
  change "session.thinking" 1;
  change "session.thinking" 1;
  change "session.tps" 1;
  change "session.verbosity" 1;
  change "theme.name" 0;
  change "tabs.scope" 1;
  p "case commit_staged_revert";
  let session = (Tui_app.tui !st).Tui.session in
  Session.add_message session (Message.user "first");
  Session.add_message session (Message.user "second");
  Session.add_message session (Message.user "third");
  let second_id =
    match Session.history session with
    | _ :: m :: _ -> Message.id m
    | _ -> ""
  in
  session.Session.revert <-
    Some
      {
        Session.messageID = second_id;
        partID = None;
        snapshot = None;
        files = None;
      };
  Tui_app.commit_staged_revert session;
  p "history %s"
    (String.concat ","
       (List.map (fun m -> esc (Message.text_of m)) (Session.history session)));
  p "revert %d" (b01 (session.Session.revert <> None));
  p "case connect_integration";
  st := { !st with dialog = None };
  let st2, act = Tui_app.open_connect_integration !st "int2" in
  st := st2;
  dump_action act;
  dump_connect !st;
  p "case connect_accounts_select";
  let int2 =
    List.find (fun i -> i.Connect.id = "int2") !st.Tui_app.integrations
  in
  let st2, act = Tui_app.open_connect_methods !st int2 in
  st := st2;
  dump_action act;
  dump_connect !st;
  p "case connect_method_key";
  let choice =
    List.hd
      (Connect.choices
         (List.filter (fun i -> i.Connect.id = "int2") !st.Tui_app.integrations))
  in
  let st2, act = Tui_app.open_connect_method !st choice in
  st := st2;
  dump_action act;
  dump_connect !st;
  p "case connect_method_oauth_form";
  let choices =
    Connect.choices
      (List.filter (fun i -> i.Connect.id = "int2") !st.Tui_app.integrations)
  in
  let oauth_choice = List.nth choices 1 in
  let st2, act = Tui_app.open_connect_method !st oauth_choice in
  st := st2;
  dump_action act;
  dump_connect !st;
  p "case connect_method_command";
  let cmd_choice = List.nth choices 2 in
  let st2, act = Tui_app.open_connect_method !st cmd_choice in
  st := st2;
  dump_action act;
  dump_connect !st;
  st := Tui_app.set_connect_command_output !st ~output:"cmd out" ~message:"cmd msg";
  dump_connect !st;
  p "case connect_instant_form";
  let st2, act = Tui_app.open_connect_integration !st "int3" in
  st := st2;
  dump_action act;
  dump_connect !st;
  p "case connect_missing";
  let st2, act = Tui_app.open_connect_integration !st "nope" in
  st := st2;
  dump_action act;
  p "case connect_attempt";
  let oauth_direct = List.nth choices 1 in
  let st2, act = Tui_app.open_connect_method_direct !st oauth_direct in
  st := st2;
  dump_action act;
  dump_connect !st;
  let attempt =
    { Connect.attempt_id = "att1"; url = "https://x"; instructions = "do it";
      notice = None; mode = `Auto; paste = false; expires_ms = 0 }
  in
  st := Tui_app.set_connect_attempt !st attempt;
  dump_connect !st;
  let attempt_code = { attempt with Connect.mode = `Code; attempt_id = "att2" } in
  st := Tui_app.set_connect_attempt !st attempt_code;
  dump_connect !st;
  st := Tui_app.set_connect_error !st "bad code";
  dump_connect !st;
  p "case select_dialog";
  let sel kind value =
    let st2, act = Tui_app.select_dialog !st kind value in
    st := st2;
    dump_action act;
    dump_dialog !st;
    (match !st.Tui_app.panel with
     | None -> p "panel none"
     | Some (_, panel) -> p "panel %s" (esc panel.Tui_dialogs.title));
    dump_connect !st
  in
  st := Tui_app.open_dialog !st Tui_app.Palette;
  sel Tui_app.Palette "session:ses_aaa";
  st := Tui_app.open_dialog !st Tui_app.Palette;
  sel Tui_app.Palette "session.new";
  st := Tui_app.open_dialog !st Tui_app.Models;
  sel Tui_app.Models "prov/mod1";
  p "tui.model %s/%s var=%s label=%s" (Tui_app.tui !st).Tui.provider
    (Tui_app.tui !st).Tui.model
    (Option.value (Tui_app.tui !st).Tui.variant ~default:"none")
    (esc (Tui_app.tui !st).Tui.model_label);
  sel Tui_app.Variants "high";
  st := Tui_app.open_dialog !st Tui_app.Agents;
  sel Tui_app.Agents "build";
  st := Tui_app.open_dialog !st Tui_app.Sessions;
  sel Tui_app.Sessions "ses_bbb";
  st := Tui_app.open_dialog !st Tui_app.Timeline;
  sel Tui_app.Timeline "m2";
  sel Tui_app.Message_actions "message.copy";
  st := Tui_app.open_dialog !st Tui_app.Fork;
  sel Tui_app.Fork "m1";
  st := Tui_app.open_dialog !st Tui_app.Diff_base;
  sel Tui_app.Diff_base "main";
  p "diff.base %s" (Option.value !st.Tui_app.screens.Tui_screens.diff_base ~default:"none");
  st := Tui_app.open_dialog !st Tui_app.Diff_source;
  sel Tui_app.Diff_source "base";
  st := Tui_app.open_dialog !st Tui_app.Diff_source;
  sel Tui_app.Diff_source "working";
  st := Tui_app.open_dialog !st Tui_app.Themes;
  sel Tui_app.Themes "tokyonight";
  st := Tui_app.open_dialog !st Tui_app.Connect;
  sel Tui_app.Connect "int2";
  st := Tui_app.open_dialog !st Tui_app.Mcps;
  sel Tui_app.Mcps "srv1";
  sel Tui_app.Mcps "srv2";
  st := Tui_app.open_dialog !st Tui_app.Skills;
  sel Tui_app.Skills "skill1";
  st := Tui_app.open_dialog !st Tui_app.Open;
  sel Tui_app.Open "session:ses_ddd";
  sel Tui_app.Open "project:proj1
/work";
  sel Tui_app.Open "bogus";
  st := Tui_app.open_dialog !st Tui_app.Workspaces;
  sel Tui_app.Workspaces "/work/sub
sub";
  sel Tui_app.Workspaces "nonsense";
  st := Tui_app.open_dialog !st Tui_app.Experiments;
  sel Tui_app.Experiments "new-designs";
  p "exp.config %s"
    (String.concat ","
       (List.map (fun (k, v) -> k ^ "=" ^ string_of_bool v)
          !st.Tui_app.screens.Tui_screens.experiments_config));
  sel Tui_app.Experiments "rich_media";
  st := Tui_app.open_dialog !st Tui_app.Stash;
  sel Tui_app.Stash "stash1";
  st := Tui_app.open_dialog !st Tui_app.Usage_select;
  sel Tui_app.Usage_select "go:plan";
  sel Tui_app.Usage_select "mod-x";
  st := Tui_app.open_dialog !st Tui_app.Settings;
  sel Tui_app.Settings "1";
  p "case select_queued";
  st :=
    Tui_app.admit_pending !st ~delivery:Tui_app.Queue ~text:"queued one"
      ~files:[];
  st :=
    Tui_app.admit_pending !st ~delivery:Tui_app.Queue ~text:"queued two"
      ~files:[];
  st := Tui_app.open_dialog !st Tui_app.Queued_prompts;
  sel Tui_app.Queued_prompts "1";
  p "queued deliveries %s"
    (String.concat ","
       (List.map
          (fun e ->
            match e.Tui_app.pending_delivery with
            | Tui_app.Steer -> "steer"
            | Tui_app.Queue -> "queue")
          !st.Tui_app.queued));
  p "case select_pending_steer";
  let target_id =
    match !st.Tui_app.queued with e :: _ -> e.Tui_app.pending_id | [] -> ""
  in
  st := { !st with pending_steer_target = Some target_id };
  sel Tui_app.Pending_steer "queue";
  st := { !st with pending_steer_target = Some target_id };
  sel Tui_app.Pending_steer "cancel";
  p "queued %d" (List.length !st.Tui_app.queued);
  st := { !st with pending_steer_target = None };
  sel Tui_app.Pending_steer "cancel";
  p "case select_plugins";
  st :=
    { !st with
      screens =
        { !st.Tui_app.screens with
          Tui_screens.plugin_entries =
            [ { Tui_feature.key = "plug1"; runtime = `Tui; internal = false;
                id = Some "plug1"; target = "plug1"; status = "active";
                error = None; error_ref = None; version = Some "1.0";
                outdated = false; updating = false; local = false;
                package_target = None };
              { Tui_feature.key = "plug2"; runtime = `Server;
                internal = false; id = None; target = "plug2";
                status = "failed"; error = Some "boom"; error_ref = None;
                version = None; outdated = false; updating = false;
                local = false; package_target = None } ] } };
  st := Tui_app.open_dialog !st Tui_app.Plugins_list;
  sel Tui_app.Plugins_list "plug1";
  p "plugin.disabled %s" (String.concat "," !st.Tui_app.plugin_disabled);
  st := Tui_app.open_dialog !st Tui_app.Plugins_list;
  sel Tui_app.Plugins_list "plug2";
  p "case open_after_sign_in";
  st := Tui_app.open_after_sign_in !st "google-ai-plan";
  p "tui.model %s/%s var=%s" (Tui_app.tui !st).Tui.provider
    (Tui_app.tui !st).Tui.model
    (Option.value (Tui_app.tui !st).Tui.variant ~default:"none");
  dump_dialog !st;
  st := Tui_app.open_after_sign_in !st "int2";
  dump_dialog !st;
  p "discover %d"
    (match !st.Tui_app.model_discover_until with
     | Some _ -> 1
     | None -> 0);
  p "case submit_secret";
  let submit text =
    let st2, act = Tui_app.submit_prompt !st text in
    st := st2;
    dump_action act;
    (match !st.Tui_app.panel with
     | None -> p "panel none"
     | Some (_, panel) -> p "panel %s" (esc panel.Tui_dialogs.title));
    p "toast %s" (Option.value !st.Tui_app.toast ~default:"none");
    p "history %s"
      (String.concat ","
         (List.map (fun m -> esc (Message.text_of m))
            (Session.history (Tui_app.tui !st).Tui.session)));
    p "queued %d" (List.length !st.Tui_app.queued)
  in
  submit "/secret MY_KEY";
  submit "/secret remove MY_KEY";
  submit "/secret bad-name";
  submit "/secret";
  submit "/secret 1ABC";
  p "case submit_no_model";
  st := Tui_app.set_model_labels !st ~provider:"" ~model:"" ~model_label:""
      ~provider_label:"" ~context_limit:None;
  submit "hello no model";
  st := { !st with integrations = [] };
  st :=
    { !st with
      models =
        [ { Tui_dialog.provider_id = "opencode"; provider_name = "OpenCode";
            model_id = "free-1"; name = "Free One"; favorite = false;
            free = true; detail_text = None; recent_rank = None;
            favorite_rank = None } ] };
  submit "hello no model 2";
  dump_dialog !st;
  p "case submit_normal";
  st := Tui_app.set_model_labels !st ~provider:"prov" ~model:"mod1"
      ~model_label:"Model One" ~provider_label:"Provider" ~context_limit:None;
  submit "plain prompt";
  p "running %d" (b01 (Tui_app.is_running !st));
  submit "steer while running";
  p "case submit_slash";
  st := Tui_app.interrupt_turn !st |> fst;
  submit "/rename New Title";
  submit "/rename";
  submit "/cd";
  submit "/cd /tmp/work";
  submit "/btw";
  submit "/btw why this";
  submit "/unknowncmd arg";
  submit "/models";
  p "case submit_plugin_command";
  st :=
    { !st with
      candidates =
        { !st.Tui_app.candidates with
          Tui_input.commands =
            [ { Tui_input.display = "plugcmd"; value = "plugcmd";
                description = None; kind = Tui_input.OCommand;
                is_directory = false; aliases = [ "pc" ]; queueable = false;
                takes_arguments = true; command_id = Some "plug.cmd" } ] } };
  submit "/plugcmd hello args";
  submit "/pc";
  p "case submit_server_hook";
  Tui_app.server_command_hook :=
    (fun ~session_id:_ ~name:_ ~args:_ -> Some (Ok (Some "expanded prompt")));
  submit "/servercmd x";
  Tui_app.server_command_hook :=
    (fun ~session_id:_ ~name:_ ~args:_ -> Some (Ok None));
  submit "/servercmd x";
  Tui_app.server_command_hook :=
    (fun ~session_id:_ ~name:_ ~args:_ -> Some (Error "hook failed"));
  submit "/servercmd x";
  Tui_app.server_command_hook :=
    (fun ~session_id:_ ~name:_ ~args:_ -> None);
  p "case submit_goal";
  submit "/goal ship it";
  submit "after goal";
  submit "/goal pause";
  p "case dequeue_finish";
  let st2, act = Tui_app.finish_turn !st in
  st := st2;
  dump_action act;
  p "history %s"
    (String.concat ","
       (List.map (fun m -> esc (Message.text_of m))
          (Session.history (Tui_app.tui !st).Tui.session)));
  let st2, act = Tui_app.fail_turn !st "boom" in
  st := st2;
  dump_action act;
  let st2, act = Tui_app.interrupt_turn !st in
  st := st2;
  dump_action act;
  p "queued %d" (List.length !st.Tui_app.queued);
  p "case queue_submitted";
  st := Tui_app.queue_submitted !st "plain prompt";
  p "queued %d" (List.length !st.Tui_app.queued);
  st := Tui_app.queue_submitted !st "plain prompt";
  p "queued %d" (List.length !st.Tui_app.queued);
  st := Tui_app.queue_submitted !st "never admitted";
  p "queued %d" (List.length !st.Tui_app.queued);
  (match List.rev !st.Tui_app.queued with
   | e :: _ -> p "pending.text %s" (esc e.Tui_app.pending_text)
   | [] -> p "pending none");
  p "case next_pending";
  let st2, entry = Tui_app.next_pending !st "ses_aaa" in
  st := st2;
  (match entry with
   | Some e -> p "next %s" (esc e.Tui_app.pending_text)
   | None -> p "next none");
  let st2, entry = Tui_app.next_pending !st "ses_bbb" in
  st := st2;
  (match entry with
   | Some e -> p "next %s" (esc e.Tui_app.pending_text)
   | None -> p "next none");
  p "case drive_registry";
  p "running %d" (b01 (Tui_app.drive_running "ses_aaa"));
  (match Tui_app.drive_claim "ses_aaa" with
   | Some flag -> p "claim some %d" (b01 !flag)
   | None -> p "claim none");
  p "running %d" (b01 (Tui_app.drive_running "ses_aaa"));
  Tui_app.drive_interrupt "ses_aaa";
  (match Tui_app.drive_claim "ses_aaa" with
   | Some flag -> p "claim2 some %d" (b01 !flag)
   | None -> p "claim2 none");
  Tui_app.drive_release "ses_aaa";
  p "running %d" (b01 (Tui_app.drive_running "ses_aaa"));
  Tui_app.drive_release "ses_aaa";
  p "running %d" (b01 (Tui_app.drive_running "ses_aaa"));
  p "ask %d" (b01 (Tui_app.terminal_ask_active ()));
  Tui_app.begin_terminal_ask ();
  p "ask %d" (b01 (Tui_app.terminal_ask_active ()));
  Tui_app.end_terminal_ask ();
  p "ask %d" (b01 (Tui_app.terminal_ask_active ()));
  p "case tick_toast";
  let now = Unix.gettimeofday () in
  st := Tui_app.show_toast !st (Tui_screens.toast_make ~variant:Tui_screens.Toast_info "tick toast");
  p "toast %s" (Option.value !st.Tui_app.toast ~default:"none");
  st := Tui_app.tick ~now:(now +. 1.0) !st;
  p "toast %s" (Option.value !st.Tui_app.toast ~default:"none");
  st := Tui_app.tick ~now:(now +. 10.0) !st;
  p "toast %s" (Option.value !st.Tui_app.toast ~default:"none");
  p "case tick_media";
  st :=
    { !st with
      media_viewer = true; media_playing = true; media_position = 5.0;
      media_duration = 10.0; media_loop = false; media_tick_at = now };
  st := Tui_app.tick ~now:(now +. 0.5) !st;
  p "media %d %.2f" (b01 !st.Tui_app.media_playing) !st.Tui_app.media_position;
  st := Tui_app.tick ~now:(now +. 1.0) !st;
  p "media %d %.2f" (b01 !st.Tui_app.media_playing) !st.Tui_app.media_position;
  st :=
    { !st with
      media_position = 9.8; media_tick_at = now +. 1.0; media_loop = true };
  st := Tui_app.tick ~now:(now +. 1.5) !st;
  p "media %d %.2f" (b01 !st.Tui_app.media_playing) !st.Tui_app.media_position;
  st :=
    { !st with
      media_position = 9.8; media_tick_at = now +. 1.5; media_loop = false };
  st := Tui_app.tick ~now:(now +. 2.0) !st;
  p "media %d %.2f" (b01 !st.Tui_app.media_playing) !st.Tui_app.media_position;
  p "case tick_leader_marquee";
  st := { !st with tab_marquee_offset = 3; tab_marquee_at = now };
  st := Tui_app.tick ~now:(now +. 0.05) !st;
  p "marquee %d" !st.Tui_app.tab_marquee_offset;
  st := Tui_app.tick ~now:(now +. 0.2) !st;
  p "marquee %d" !st.Tui_app.tab_marquee_offset;
  p "case tick_diff_base";
  st :=
    { !st with
      screens =
        { !st.Tui_app.screens with
          Tui_screens.diff_branch_search =
            (fun q ->
              if q = "ma" then Ok [ "main"; "master" ]
              else Error "no branches") } };
  st := Tui_app.open_dialog !st Tui_app.Diff_base;
  st := { !st with diff_base_due = Some (now +. 0.5, "ma", false) };
  st := Tui_app.tick ~now:(now +. 0.6) !st;
  p "diff.status %s"
    (match !st.Tui_app.diff_base_status with
     | `Idle -> "idle" | `Loading -> "loading" | `Error -> "error");
  st := Tui_app.tick ~now:(now +. 0.7) !st;
  p "diff.status %s"
    (match !st.Tui_app.diff_base_status with
     | `Idle -> "idle" | `Loading -> "loading" | `Error -> "error");
  dump_dialog !st;
  p "case tick_search_discover";
  st := Tui_app.open_dialog !st Tui_app.Sessions;
  st := { !st with session_search_due = Some (now +. 0.5) };
  st := Tui_app.tick ~now:(now +. 0.6) !st;
  p "search_due %d"
    (match !st.Tui_app.session_search_due with Some _ -> 1 | None -> 0);
  st := Tui_app.open_dialog !st Tui_app.Models;
  st :=
    { !st with
      model_integration = Some "int2";
      model_discover_until = Some (now +. 0.5) };
  st := Tui_app.tick ~now:(now +. 0.6) !st;
  p "integration %s" (Option.value !st.Tui_app.model_integration ~default:"none");
  dump_dialog !st;
  p "case diff_base_timeout";
  st := { !st with diff_base_due = None; session_search_due = None;
          model_discover_until = None };
  p "timeout %s"
    (match Tui_app.diff_base_timeout !st with
     | None -> "none"
     | Some t -> if t <= 0.011 then "min" else "some");
  st := { !st with session_search_due = Some (Unix.gettimeofday () -. 1.0) };
  p "timeout %s"
    (match Tui_app.diff_base_timeout !st with
     | None -> "none"
     | Some t -> if t <= 0.011 then "min" else "some");
  p "case tick_shell";
  st := { !st with panel = Some (Tui_app.Shell_output,
      Tui_dialogs.make_panel ~title:"Shell" []) };
  st := { !st with shell_job = Some ("job_missing", now) };
  st := Tui_app.tick ~now:(now +. 0.5) !st;
  p "shell.error %s"
    (match !st.Tui_app.screens.Tui_screens.shell_view with
     | Some v -> Option.value v.Tui_screens.shell_error ~default:"none"
     | None -> "noview");
  st := Tui_app.tick ~now:(now +. 1.5) !st;
  p "shell.error %s"
    (match !st.Tui_app.screens.Tui_screens.shell_view with
     | Some v -> Option.value v.Tui_screens.shell_error ~default:"none"
     | None -> "noview");
  p "case tick_titles";
  let session = (Tui_app.tui !st).Tui.session in
  session.Session.title <- Some "Generated Title";
  st := Tui_app.tick ~now:(now +. 2.0) !st;
  p "tabs %s"
    (String.concat ","
       (List.map
          (fun (tab : Tui_sidebar.tab) ->
            Option.value tab.title ~default:"none")
          !st.Tui_app.tabs.Tui_sidebar.tabs));
  ;
    let history_texts () =
    String.concat ","
      (List.map (fun m -> esc (Message.text_of m))
         (Session.history (Tui_app.tui !st).Tui.session))
  in
  p "case drive_basic";
    let renders = ref 0 in
    let settles = ref 0 in
    let mk_transport events result _req on_event _ask =
      List.iter on_event events;
      result
    in
    let evs =
      [
        Turn.Text_delta { id = "t1"; text = "hello "; native = None };
        Turn.Text_delta { id = "t1"; text = "world"; native = None };
      ]
    in
    let poll_list = ref [] in
    let poll_interrupt _live =
      match !poll_list with
      | [] -> false
      | b :: rest ->
          poll_list := rest;
          b
    in
    let do_drive ?poll_event prompt =
      let next, result =
        Tui_app.drive
          ~on_render:(fun _ -> incr renders)
          ~on_settle:(fun _ -> incr settles)
          ~poll_interrupt ?poll_event
          ~transport:(mk_transport evs !transport_result)
          !st prompt
      in
      st := next;
      result
    in
    transport_result := Ok ();
    renders := 0;
    settles := 0;
    (match do_drive "drive prompt" with
     | Ok () -> p "drive.ok 1"
     | Error e -> p "drive.ok 0\ndrive.err %s" (esc e));
    p "drive.renders %d" !renders;
    p "drive.settles %d" !settles;
    p "history %s" (history_texts ());
    p "running %d" (if Tui_app.is_running !st then 1 else 0);
    p "case drive_interrupt";
    poll_list := [ true ];
    (match do_drive "drive prompt 2" with
     | Ok () -> p "drive.ok 1"
     | Error e -> p "drive.ok 0\ndrive.err %s" (esc e));
    p "history %s" (history_texts ());
    p "case drive_error";
    transport_result := Error "boom";
    poll_list := [];
    (match do_drive "drive prompt 3" with
     | Ok () -> p "drive.ok 1"
     | Error e -> p "drive.ok 0\ndrive.err %s" (esc e));
    p "history %s" (history_texts ());
    p "case drive_poll_submit";
    transport_result := Ok ();
    let poll_actions = ref [ Tui_app.Submit "queued via poll"; Tui_app.Interrupt ] in
    let armed = ref true in
    let poll_event state =
      if !armed then (
        armed := false;
        match !poll_actions with
        | [] -> (state, Tui_app.Continue)
        | a :: rest ->
            poll_actions := rest;
            armed := true;
            (state, a))
      else (state, Tui_app.Continue)
    in
    (match do_drive ~poll_event "drive prompt 4" with
     | Ok () -> p "drive.ok 1"
     | Error e -> p "drive.ok 0\ndrive.err %s" (esc e));
    p "history %s" (history_texts ());
    p "queued %d" (List.length !st.queued);
    p "case drive_drain";
    (match do_drive ~poll_event "drive prompt 5" with
     | Ok () -> p "drive.ok 1"
     | Error e -> p "drive.ok 0\ndrive.err %s" (esc e));
    p "history %s" (history_texts ());
    p "queued %d" (List.length !st.queued);
    p "case drive_poll_activate";
    let applied = ref 0 in
    let poll_actions2 = ref [ Tui_app.Activate_session "ses_aaa" ] in
    let armed2 = ref true in
    let poll_event2 state =
      if !armed2 then (
        armed2 := false;
        match !poll_actions2 with
        | [] -> (state, Tui_app.Continue)
        | a :: rest ->
            poll_actions2 := rest;
            armed2 := true;
            (state, a))
      else (state, Tui_app.Continue)
    in
    let on_pending_action action state =
      incr applied;
      match action with
      | Tui_app.Activate_session id ->
          if id = "ses_aaa" then Tui_app.switch_session state ses1
          else if id = "ses_bbb" then Tui_app.switch_session state ses2
          else state
      | _ -> state
    in
    let next, result =
      Tui_app.drive
        ~on_render:(fun _ -> incr renders)
        ~on_settle:(fun _ -> incr settles)
        ~poll_interrupt ~poll_event:poll_event2 ~on_pending_action
        ~transport:(mk_transport evs !transport_result)
        !st "drive prompt 6"
    in
    st := next;
    (match result with
     | Ok () -> p "drive.ok 1"
     | Error e -> p "drive.ok 0\ndrive.err %s" (esc e));
    p "session %s" (Session.id (Tui_app.tui !st).Tui.session);
    p "applied %d" !applied;
    p "history %s" (history_texts ());
    p "case drive_claimed";
    let claim = Tui_app.drive_claim (Session.id (Tui_app.tui !st).Tui.session) in
    (match do_drive "drive prompt 7" with
     | Ok () -> p "drive.ok 1"
     | Error e -> p "drive.ok 0\ndrive.err %s" (esc e));
    (match claim with
     | Some _ -> Tui_app.drive_release (Session.id (Tui_app.tui !st).Tui.session)
     | None -> ());
    p "history %s" (history_texts ())
    ;
    (* ---- S5a: input step / key mapping / tabs / step_input ---- *)
    let s5_opt ?desc ?(dir = false) ?(aliases = []) ?(queueable = false)
        ?(takes = false) ?cmdid kind display value =
      Tui_input.completion_option ?description:desc ~is_directory:dir ~aliases
        ~queueable ~takes_arguments:takes ?command_id:cmdid ~kind ~display
        value
    in
    let s5_cands =
      {
        Tui_input.commands =
          [
            s5_opt ~desc:"show help" ~aliases:[ "h" ] Tui_input.OCommand
              "/help" "help";
            s5_opt ~desc:"list sessions" Tui_input.OCommand "/sessions"
              "sessions";
            s5_opt ~cmdid:"session.compact" Tui_input.OCommand "/compact"
              "compact";
            s5_opt ~queueable:true Tui_input.OCommand "/share" "share";
            s5_opt ~takes:true Tui_input.OCommand "/review" "review";
          ];
        files =
          [
            s5_opt Tui_input.OFile "src/main.ml" "src/main.ml";
            s5_opt Tui_input.OFile "src/util.ml" "src/util.ml";
            s5_opt Tui_input.OFile "README.md" "README.md";
            s5_opt ~dir:true Tui_input.OFile "docs" "docs";
            s5_opt Tui_input.OFile "docs/guide.md" "docs/guide.md";
            s5_opt Tui_input.OReference "handbook/intro.md"
              "handbook/intro.md";
            s5_opt ~dir:true Tui_input.OReference "handbook/deep"
              "handbook/deep";
            s5_opt Tui_input.OReference "handbook/deep/nested.md"
              "handbook/deep/nested.md";
            s5_opt Tui_input.OReference "handbook/deep/other.txt"
              "handbook/deep/other.txt";
          ];
        agents =
          [
            s5_opt Tui_input.OAgent "@build" "build";
            s5_opt Tui_input.OAgent "@plan" "plan";
          ];
        skills = [ s5_opt Tui_input.OSkill "@deploy" "deploy" ];
        references =
          [
            s5_opt Tui_input.OReference "@handbook" "handbook";
            s5_opt Tui_input.OReference "@api" "api";
          ];
      }
    in
    let s5_mode = function
      | Tui_input.Normal -> "normal"
      | Tui_input.Shell -> "shell"
    in
    let s5_dump inp =
      p "in.text %s" (esc inp.Tui_input.text);
      p "in.cursor %d" inp.Tui_input.cursor;
      p "in.anchor %s" (iopt inp.Tui_input.anchor);
      p "in.mode %s" (s5_mode inp.Tui_input.mode);
      p "in.hist_idx %d" inp.Tui_input.history_index;
      p "in.hist %d %s" (List.length inp.Tui_input.history)
        (String.concat "|"
           (List.map
              (fun (e : Tui_input.history_entry) -> esc e.text)
              inp.Tui_input.history));
      p "in.pasted %d %s" (List.length inp.Tui_input.pasted)
        (String.concat "|"
           (List.map (fun (x : Tui_input.pasted) -> x.label)
              inp.Tui_input.pasted));
      p "in.mentions %d %s" (List.length inp.Tui_input.mentions)
        (String.concat "|"
           (List.map
              (fun (m : Tui_input.mention) ->
                Printf.sprintf "%s:%d-%d" m.name m.start m.stop)
              inp.Tui_input.mentions));
      p "in.files %d %s" (List.length inp.Tui_input.files)
        (String.concat "|"
           (List.map
              (fun (f : Tui_input.file_chip) ->
                f.label ^ "(" ^ Option.value f.name ~default:"-" ^ ")")
              inp.Tui_input.files));
      p "in.undo %d" (List.length inp.Tui_input.undo);
      p "in.redo %d" (List.length inp.Tui_input.redo);
      p "in.ac %s"
        (match inp.Tui_input.autocomplete with
         | None -> "none"
         | Some ac ->
             (match ac.Tui_input.mode with
              | Tui_input.Command -> "command"
              | Tui_input.Reference -> "reference")
             ^ "/" ^ esc ac.Tui_input.query ^ "/"
             ^ string_of_int ac.Tui_input.selected ^ "/"
             ^ String.concat "|"
                 (List.map
                    (fun (o : Tui_input.completion_option) -> o.display)
                    ac.Tui_input.options))
    in
    let s5_tia = function
      | Tui_input.Continue -> p "tia continue"
      | Tui_input.Exit -> p "tia exit"
      | Tui_input.Open_editor t -> p "tia editor %s" (esc t)
      | Tui_input.Run_command n -> p "tia run %s" n
      | Tui_input.Submit { text; mode; files } ->
          p "tia submit %s %s %d" (esc text) (s5_mode mode)
            (List.length files)
    in
    let s5_do inp key =
      let next, act = Tui_input.step_with_candidates !inp s5_cands key in
      inp := next;
      s5_tia act;
      s5_dump !inp
    in
    p "case s5_edit";
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "hello");
    s5_do inp (Tui_input.Char " world");
    s5_do inp Tui_input.Left;
    s5_do inp Tui_input.Word_backward;
    s5_do inp Tui_input.Select_word_forward;
    s5_do inp Tui_input.Backspace;
    s5_do inp Tui_input.Undo;
    s5_do inp Tui_input.Redo;
    s5_do inp Tui_input.Line_home;
    s5_do inp Tui_input.Delete_to_line_end;
    s5_do inp Tui_input.Undo;
    s5_do inp Tui_input.Buffer_end;
    s5_do inp Tui_input.Newline;
    s5_do inp (Tui_input.Char "second line");
    s5_do inp Tui_input.Newline;
    s5_do inp (Tui_input.Char "third");
    s5_do inp Tui_input.Up;
    s5_do inp Tui_input.Select_up;
    s5_do inp Tui_input.Delete_line;
    s5_do inp Tui_input.Select_all;
    s5_do inp (Tui_input.Char "x");
    s5_do inp Tui_input.Editor;
    p "case s5_paste";
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Paste "a\nb\nc\nd");
    s5_do inp (Tui_input.Paste "a\nb\nc\nd");
    s5_do inp Tui_input.Enter;
    s5_do inp (Tui_input.Char "!");
    s5_do inp (Tui_input.Char "ls -la");
    s5_do inp Tui_input.Enter;
    s5_do inp (Tui_input.Char "exit");
    s5_do inp Tui_input.Enter;
    s5_do inp (Tui_input.Char "a long prompt text here");
    s5_do inp Tui_input.Ctrl_c;
    p "case s5_history";
    let s5_entry text : Tui_input.history_entry =
      { text; mode = Tui_input.Normal; pasted = []; mentions = []; files = [] }
    in
    let inp =
      ref
        (Tui_input.create ~width:20
           ~history:[ s5_entry "first"; s5_entry "second" ] ())
    in
    s5_do inp Tui_input.Up;
    s5_do inp Tui_input.Up;
    s5_do inp Tui_input.Down;
    s5_do inp Tui_input.Down;
    s5_do inp Tui_input.Down;
    s5_do inp (Tui_input.Char "draftx");
    s5_do inp Tui_input.Up;
    s5_do inp Tui_input.Up;
    s5_do inp Tui_input.Down;
    s5_do inp Tui_input.Down;
    p "case s5_ac_command";
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "/");
    s5_do inp (Tui_input.Char "h");
    s5_do inp Tui_input.Down;
    s5_do inp Tui_input.Enter;
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "/sh");
    s5_do inp Tui_input.Enter;
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "/rev");
    s5_do inp Tui_input.Enter;
    p "case s5_ac_reference";
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "@");
    s5_do inp (Tui_input.Char "dep");
    s5_do inp Tui_input.Enter;
    s5_do inp (Tui_input.Char "@");
    s5_do inp (Tui_input.Char "dep");
    s5_do inp Tui_input.Enter;
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "@handbook");
    s5_do inp (Tui_input.Char "/");
    s5_do inp Tui_input.Enter;
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "@handbook/");
    s5_do inp Tui_input.Down;
    s5_do inp Tui_input.Tab;
    s5_do inp (Tui_input.Char "n");
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "@main#3");
    s5_do inp Tui_input.Escape;
    s5_do inp (Tui_input.Char "x");
    let inp = ref (Tui_input.create ~width:20 ()) in
    s5_do inp (Tui_input.Char "/he");
    s5_do inp Tui_input.Ctrl_c;
    p "case s5_keys";
    let s5_tikey_name = function
      | Tui_input.Char s -> "char:" ^ esc s
      | Tui_input.Paste s -> "paste:" ^ esc s
      | Tui_input.Enter -> "enter"
      | Tui_input.Newline -> "newline"
      | Tui_input.Left -> "left"
      | Tui_input.Right -> "right"
      | Tui_input.Up -> "up"
      | Tui_input.Down -> "down"
      | Tui_input.Select_left -> "select_left"
      | Tui_input.Select_right -> "select_right"
      | Tui_input.Select_up -> "select_up"
      | Tui_input.Select_down -> "select_down"
      | Tui_input.Line_home -> "line_home"
      | Tui_input.Line_end -> "line_end"
      | Tui_input.Select_line_home -> "select_line_home"
      | Tui_input.Select_line_end -> "select_line_end"
      | Tui_input.Visual_line_home -> "visual_line_home"
      | Tui_input.Visual_line_end -> "visual_line_end"
      | Tui_input.Select_visual_line_home -> "select_visual_line_home"
      | Tui_input.Select_visual_line_end -> "select_visual_line_end"
      | Tui_input.Buffer_home -> "buffer_home"
      | Tui_input.Buffer_end -> "buffer_end"
      | Tui_input.Select_buffer_home -> "select_buffer_home"
      | Tui_input.Select_buffer_end -> "select_buffer_end"
      | Tui_input.Select_all -> "select_all"
      | Tui_input.Word_forward -> "word_forward"
      | Tui_input.Word_backward -> "word_backward"
      | Tui_input.Select_word_forward -> "select_word_forward"
      | Tui_input.Select_word_backward -> "select_word_backward"
      | Tui_input.Backspace -> "backspace"
      | Tui_input.Delete -> "delete"
      | Tui_input.Delete_line -> "delete_line"
      | Tui_input.Delete_to_line_end -> "delete_to_line_end"
      | Tui_input.Delete_to_line_start -> "delete_to_line_start"
      | Tui_input.Delete_word_forward -> "delete_word_forward"
      | Tui_input.Delete_word_backward -> "delete_word_backward"
      | Tui_input.Undo -> "undo"
      | Tui_input.Redo -> "redo"
      | Tui_input.Tab -> "tab"
      | Tui_input.Ctrl_p -> "ctrl_p"
      | Tui_input.Ctrl_n -> "ctrl_n"
      | Tui_input.Escape -> "escape"
      | Tui_input.Ctrl_c -> "ctrl_c"
      | Tui_input.Editor -> "editor"
      | Tui_input.Other -> "other"
    in
    let s5_comp_name = function
      | Tui_sidebar.Left -> "left"
      | Tui_sidebar.Right -> "right"
      | Tui_sidebar.Up -> "up"
      | Tui_sidebar.Down -> "down"
      | Tui_sidebar.Return -> "return"
      | Tui_sidebar.Ctrl_d -> "ctrl_d"
      | Tui_sidebar.Composer_escape -> "escape"
      | Tui_sidebar.Composer_ctrl_c -> "ctrl_c"
      | Tui_sidebar.Other_composer_key -> "other"
    in
    let s5_tab_name = function
      | None -> "none"
      | Some k ->
          (match k with
           | Tui_sidebar.Leader_b -> "leader_b"
           | Tui_sidebar.Leader_w -> "leader_w"
           | Tui_sidebar.Leader_digit n -> "digit" ^ string_of_int n
           | Tui_sidebar.Ctrl_tab -> "ctrl_tab"
           | Tui_sidebar.Ctrl_shift_tab -> "ctrl_shift_tab"
           | Tui_sidebar.Alt_down -> "alt_down"
           | Tui_sidebar.Alt_up -> "alt_up"
           | Tui_sidebar.Alt_shift_down -> "alt_shift_down"
           | Tui_sidebar.Alt_shift_up -> "alt_shift_up"
           | Tui_sidebar.Ctrl_shift_t -> "ctrl_shift_t"
           | Tui_sidebar.Ctrl_i -> "ctrl_i"
           | Tui_sidebar.Escape -> "escape"
           | Tui_sidebar.Ctrl_c -> "ctrl_c"
           | Tui_sidebar.Other_key -> "other")
    in
    let s5_ev label ev =
      p "ev %s key=%s comp=%s tab=%s str=%s" label
        (s5_tikey_name (Tui_app.input_key_of_event ev))
        (s5_comp_name (Tui_app.composer_key_of_event ev))
        (s5_tab_name (Tui_app.tab_key_of_event ev))
        (sopt (Tui_app.event_key_string ev))
    in
    s5_ev "a_ctrl_shift" (`Key (`ASCII 'a', [ `Ctrl; `Shift ]));
    s5_ev "f_meta" (`Key (`ASCII 'f', [ `Meta ]));
    s5_ev "minus_ctrl" (`Key (`ASCII '-', [ `Ctrl ]));
    s5_ev "m_ctrl" (`Key (`ASCII 'm', [ `Ctrl ]));
    s5_ev "enter" (`Key (`Enter, []));
    s5_ev "escape" (`Key (`Escape, []));
    s5_ev "escape_shift" (`Key (`Escape, [ `Shift ]));
    s5_ev "backspace_meta" (`Key (`Backspace, [ `Meta ]));
    s5_ev "left_meta_shift" (`Key (`Arrow `Left, [ `Meta; `Shift ]));
    s5_ev "up" (`Key (`Arrow `Up, []));
    s5_ev "tab_ctrl" (`Key (`Tab, [ `Ctrl ]));
    s5_ev "digit3_ctrl" (`Key (`ASCII '3', [ `Ctrl ]));
    s5_ev "i_ctrl" (`Key (`ASCII 'i', [ `Ctrl ]));
    s5_ev "t_ctrl_shift" (`Key (`ASCII 't', [ `Ctrl; `Shift ]));
    s5_ev "uchar233" (`Key (`Uchar (Uchar.of_int 233), []));
    s5_ev "space" (`Key (`ASCII ' ', []));
    s5_ev "A_shift" (`Key (`ASCII 'A', [ `Shift ]));
    s5_ev "f5" (`Key (`Function 5, []));
    s5_ev "pagedown" (`Key (`Page `Down, []));
    s5_ev "home_shift" (`Key (`Home, [ `Shift ]));
    s5_ev "delete_ctrl" (`Key (`Delete, [ `Ctrl ]));
    s5_ev "ctrl_d" (`Key (`ASCII 'd', [ `Ctrl ]));
    s5_ev "ctrl_c" (`Key (`ASCII 'c', [ `Ctrl ]));
    p "case s5_bound";
    let evp = `Key (`ASCII 'p', [ `Ctrl ]) in
    p "bound.palette %d" (b01 (Tui_app.bound !st "command.palette.show" evp));
    p "formnav.ctrlp %d" (b01 (Tui_app.form_navigation_key !st evp));
    let evx = `Key (`ASCII 'x', [ `Ctrl ]) in
    p "bound.leader %d" (b01 (Tui_app.bound !st "leader" evx));
    p "formnav.ctrlx %d" (b01 (Tui_app.form_navigation_key !st evx));
    let evg = `Key (`ASCII 'g', [ `Ctrl ]) in
    let s5_plugin_dump ev =
      p "mode %s" (Tui_app.current_input_mode !st);
      p "plugin %s"
        (match Tui_app.plugin_command_for_key !st ev with
         | Some c -> c.Tui_dialog.id
         | None -> "-")
    in
    s5_plugin_dump evg;
    let s5_plugin id mode prio : Tui_dialog.command =
      {
        Tui_dialog.id;
        title = "Plugin";
        group = "Plugin";
        description = None;
        shortcut = "ctrl+g";
        suggested = false;
        palette = false;
        enabled = true;
        bind_disabled = false;
        layer_mode = mode;
        layer_priority = prio;
        layer_enabled = true;
        layer_target_active = true;
        key_only = false;
      }
    in
    st :=
      {
        !st with
        commands =
          !st.Tui_app.commands
          @ [
              s5_plugin "plugin.act" "global" 5;
              s5_plugin "plugin.base" "base" 9;
              s5_plugin "plugin.modal" "modal" 20;
              s5_plugin "plugin.ac" "autocomplete" 30;
            ];
      };
    s5_plugin_dump evg;
    st := Tui_app.open_dialog !st Tui_app.Palette;
    s5_plugin_dump evg;
    st := Tui_app.close_dialog !st;
    st :=
      {
        !st with
        input =
          {
            !st.Tui_app.input with
            autocomplete =
              Some
                {
                  Tui_input.mode = Tui_input.Reference;
                  index = 0;
                  query = "";
                  options = [];
                  selected = 0;
                };
          };
      };
    s5_plugin_dump evg;
    st :=
      { !st with input = { !st.Tui_app.input with autocomplete = None } };
    p "case s5_tabs";
    let s5_tabs_dump () =
      p "tabs %s"
        (String.concat "|"
           (List.map
              (fun (t : Tui_sidebar.tab) -> t.session_id)
              !st.Tui_app.tabs.Tui_sidebar.tabs));
      p "tabs.active %s" !st.Tui_app.tabs.Tui_sidebar.active;
      p "tabs.closed %s"
        (String.concat "|"
           (List.map
              (fun (e : Tui_sidebar.closed_tab) -> e.tab.session_id)
              !st.Tui_app.tabs.Tui_sidebar.closed));
      p "tabs.hist %s"
        (String.concat "|" !st.Tui_app.tabs.Tui_sidebar.history.entries);
      p "tabs.hist_idx %d" !st.Tui_app.tabs.Tui_sidebar.history.index
    in
    let s5_tabkey key =
      let next, act = Tui_app.step_tabs_key !st key in
      st := next;
      dump_action act;
      s5_tabs_dump ()
    in
    let s5_ts =
      {
        (Tui_sidebar.create_tabs
           [
             Tui_sidebar.make_tab ~title:"First" "ses_aaa";
             Tui_sidebar.make_tab ~title:"Second" "ses_bbb";
             Tui_sidebar.make_tab ~title:"Third"
               ~unread:Tui_sidebar.Activity "ses_ccc";
           ]
           "ses_aaa")
        with
        closed =
          [
            {
              Tui_sidebar.tab =
                Tui_sidebar.make_tab ~title:"Old" "ses_old";
              index = 0;
            };
          ];
        history = { Tui_sidebar.entries = [ "ses_aaa" ]; index = 0 };
      }
    in
    st := { !st with tabs = s5_ts };
    s5_tabkey Tui_sidebar.Ctrl_tab;
    s5_tabkey Tui_sidebar.Alt_shift_down;
    s5_tabkey (Tui_sidebar.Leader_digit 1);
    s5_tabkey Tui_sidebar.Leader_w;
    s5_tabkey Tui_sidebar.Ctrl_shift_t;
    s5_tabkey Tui_sidebar.Ctrl_i;
    s5_tabkey Tui_sidebar.Ctrl_shift_tab;
    p "case s5_tab_menu";
    let s5_menu_run index =
      let next, act = Tui_app.run_tab_menu_action !st index in
      st := next;
      dump_action act
    in
    st :=
      {
        !st with
        tab_menu = Some (0, 0, Some "ses_bbb", Some "Second", None);
      };
    s5_menu_run 1;
    p "panel.has %d" (b01 (!st.Tui_app.panel <> None));
    p "rename.text %s" !st.Tui_app.rename_text;
    p "rename.cursor %d" !st.Tui_app.rename_cursor;
    st := Tui_app.close_dialog !st;
    st :=
      {
        !st with
        tab_menu = Some (0, 0, Some "ses_bbb", Some "Second", None);
      };
    s5_menu_run 2;
    dump_toast ();
    st :=
      {
        !st with
        tab_menu = Some (0, 0, Some "ses_bbb", Some "Second", None);
      };
    s5_menu_run 3;
    s5_tabs_dump ();
    st :=
      {
        !st with
        tab_menu = Some (0, 0, Some "ses_aaa", Some "First", None);
      };
    s5_menu_run 0;
    p "dialog.has %d" (b01 (!st.Tui_app.dialog <> None));
    st := Tui_app.close_dialog !st;
    let s5_ts2 =
      {
        (Tui_sidebar.create_tabs
           [
             Tui_sidebar.make_tab ~title:"First" "ses_aaa";
             Tui_sidebar.make_tab ~title:"Second" "ses_bbb";
           ]
           "ses_aaa")
        with
        closed =
          [
            {
              Tui_sidebar.tab =
                Tui_sidebar.make_tab ~title:"Old1" "ses_old1";
              index = 0;
            };
            {
              Tui_sidebar.tab =
                Tui_sidebar.make_tab ~title:"Old2" "ses_old2";
              index = 1;
            };
          ];
      }
    in
    st := { !st with tabs = s5_ts2; tab_menu = Some (0, 0, None, None, None) };
    s5_menu_run 1;
    s5_tabs_dump ();
    st := { !st with tab_menu = Some (0, 0, None, None, None) };
    s5_menu_run 5;
    s5_tabs_dump ();
    p "case s5_step_input";
    upd (fun s ->
        Tui_app.set_model_labels s ~provider:"prov" ~model:"mod1"
          ~model_label:"Model One" ~provider_label:"Provider"
          ~context_limit:None);
    upd (fun s -> Tui_app.set_candidates s s5_cands);
    st := { !st with input = Tui_input.create ~width:77 () };
    let s5_si key =
      let next, act = Tui_app.step_input !st key in
      st := next;
      dump_action act;
      s5_dump !st.Tui_app.input
    in
    s5_si (Tui_input.Paste "plain paste");
    s5_si (Tui_input.Char " hello submit");
    s5_si Tui_input.Enter;
    p "history %s" (history_texts ());
    s5_si (Tui_input.Char "!");
    s5_si (Tui_input.Char "ls");
    s5_si Tui_input.Enter;
    s5_si (Tui_input.Char "/compact");
    s5_si Tui_input.Enter;
    p "case s5_steer";
    let next, act = Tui_app.interrupt_turn !st in
    st := next;
    dump_action act;
    st := { !st with input = Tui_input.create ~width:77 () };
    let updates = ref [] in
    Tui_app.pending_update_hook :=
      (fun sid pid d ->
        updates :=
          !updates
          @ [
              Printf.sprintf "CUR|%s|%s" pid
                (match d with
                 | `Steer -> "steer"
                 | `Queue -> "queue"
                 | `Cancel -> "cancel");
            ]);
    st :=
      {
        !st with
        queued =
          !st.Tui_app.queued
          @ [
              {
                Tui_app.pending_session_id =
                  Session.id (Tui_app.tui !st).Tui.session;
                pending_id = "pend1";
                pending_text = "queued prompt";
                pending_files = [];
                pending_mentions = [];
                pending_delivery = Tui_app.Queue;
                pending_admitted_at = 0L;
              };
            ];
      };
    s5_si Tui_input.Enter;
    p "queued.count %d" (List.length !st.Tui_app.queued);
    p "queued.delivery %s"
      (match
         (List.nth !st.Tui_app.queued (List.length !st.Tui_app.queued - 1))
           .Tui_app.pending_delivery
       with
       | Tui_app.Steer -> "steer"
       | Tui_app.Queue -> "queue");
    p "pending.updates %s" (String.concat "|" !updates);
    p "case s5_clipboard";
    st := { !st with input = Tui_input.create ~width:77 () };
    let next, act =
      Tui_app.apply_clipboard !st (Prompt_attach.Image ("image/png", "aGVsbG8="))
    in
    st := next;
    dump_action act;
    s5_dump !st.Tui_app.input;
    let write_file name content =
      let oc = open_out_bin name in
      output_string oc content;
      close_out oc
    in
    write_file "s5pic.png" "PNGDATA";
    write_file "icon.svg" "<svg>hi</svg>";
    s5_si (Tui_input.Paste (Sys.getcwd () ^ "/s5pic.png"));
    s5_si (Tui_input.Paste (Sys.getcwd () ^ "/icon.svg"));
    upd (fun s ->
        Tui_app.set_screens s
          {
            !st.Tui_app.screens with
            experiments_flag_enabled = (fun n -> n = "rich_media");
          });
    let fd =
      Unix.openfile "big.mp4" [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o644
    in
    Unix.ftruncate fd 40000000;
    Unix.close fd;
    s5_si (Tui_input.Paste (Sys.getcwd () ^ "/big.mp4"));
    dump_toast ()
    ;
    (* ---- S5b: connect form/view step + mouse + feature steps ---- *)
    let s5b_key key =
      match !st.Tui_app.connect_view with
      | Some view ->
          let next, act = Tui_app.step_connect_view !st view key in
          st := next;
          dump_action act;
          dump_connect !st
      | None -> p "connect none"
    in
    let s5b_mouse kind x y =
      match !st.Tui_app.connect_view with
      | Some view ->
          let next, act =
            Tui_app.step_connect_mouse !st view kind ~x ~y
          in
          st := next;
          dump_action act;
          dump_connect !st;
          p "footer_hover %s" (iopt !st.Tui_app.footer_hover)
      | None -> p "connect none"
    in
    let s5b_fdialog () =
      match !st.Tui_app.connect_view with
      | Some (Tui_app.Connect_form form) -> (
          match Tui_app.connect_form_current form with
          | None -> p "fdialog none"
          | Some field -> (
              match Tui_app.connect_form_dialog !st form field with
              | None -> p "fdialog none"
              | Some dialog ->
                  p "fdialog title=%s sel=%d filter=%s items=%s"
                    (esc dialog.Tui_dialog.title)
                    dialog.Tui_dialog.selected
                    (esc dialog.Tui_dialog.filter)
                    (String.concat ";"
                       (List.map
                          (fun (item : Tui_dialog.item) ->
                            item.title ^ ":"
                            ^ Option.value item.description ~default:"none"
                            ^ ":"
                            ^ string_of_int (b01 item.disabled))
                          dialog.Tui_dialog.options))))
      | _ -> p "fdialog none"
    in
    let s5b_fields =
      [
        Auth_login.form_field ~title:"Agree" ~required:true ~key:"agree"
          "boolean";
        Auth_login.form_field ~title:"Tags" ~custom:true ~min_items:1
          ~max_items:2
          ~options:[ ("a", "Alpha"); ("b", "Beta"); ("c", "Gamma") ]
          ~key:"tags" "multiselect";
        Auth_login.form_field ~title:"Verify" ~required:true
          ~url:"https://example.com/verify" ~description:"Open the link"
          ~key:"verify" "external";
        Auth_login.form_field ~title:"Count" ~required:true ~minimum:0.0
          ~maximum:10.0 ~key:"count" "number";
        Auth_login.form_field ~title:"Color" ~custom:true ~min_length:2
          ~options:[ ("x", "Xray"); ("y", "Yankee") ]
          ~option_descriptions:[ ("x", "Ex desc") ] ~key:"color" "string";
        Auth_login.form_field ~title:"Name" ~required:true ~min_length:3
          ~key:"name" "string";
      ]
    in
    let s5b_form_open () =
      let form =
        Tui_app.connect_form_init
          {
            Tui_app.cf_integration = "int2";
            cf_method = "oauth1";
            cf_title = "OAuth One";
            cf_fields = s5b_fields;
            cf_answers = [];
            cf_done = [];
            cf_selected = 0;
            cf_editing = false;
            cf_text = "";
            cf_cursor = 0;
            cf_error = None;
            cf_opened = false;
            cf_opening = false;
            cf_multi = [];
            cf_filter = "";
          }
      in
      st := { !st with connect_view = Some (Tui_app.Connect_form form) };
      dump_connect !st
    in
    st :=
      {
        !st with
        integrations =
          [
            Connect.integration ~id:"int1" ~name:"Integration One"
              ~methods:[] ~connections:[] ();
            Connect.integration ~id:"int2" ~name:"Integration Two"
              ~methods:
                [
                  Auth_login.Key_method { label = None; form = None };
                  Auth_login.OAuth_method
                    {
                      id = "oauth1";
                      label = "OAuth One";
                      form =
                        Some
                          [
                            Auth_login.form_field ~title:"Region"
                              ~options:[ ("us", "US"); ("eu", "EU") ]
                              ~key:"region" "string";
                            Auth_login.form_field ~hidden:true
                              ~default:(Json.String "sekrit") ~key:"token"
                              "string";
                          ];
                    };
                  Auth_login.Command_method
                    { id = "cmd1"; label = "Run Cmd"; command = [ "true" ] };
                ]
              ~connections:
                [
                  Auth_models.Credential_connection
                    {
                      id = "cred1";
                      label = "Cred One";
                      method_name = "key";
                      status = None;
                      identity = None;
                    };
                ]
              ();
            Connect.integration ~id:"int3" ~name:"Integration Three"
              ~methods:
                [
                  Auth_login.Key_method
                    {
                      label = None;
                      form =
                        Some
                          [
                            Auth_login.form_field ~hidden:true
                              ~default:(Json.String "dv") ~key:"hidden1"
                              "string";
                          ];
                    };
                ]
              ~connections:[] ();
            Connect.integration ~id:"google-ai-plan" ~name:"Google AI Plan"
              ~methods:[] ~connections:[] ();
          ];
      };
    p "case s5b_form";
    s5b_form_open ();
    s5b_fdialog ();
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Up;
    s5b_key (Tui_dialog.Char "n");
    s5b_fdialog ();
    s5b_key Tui_dialog.Enter;
    s5b_fdialog ();
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Up;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "alp");
    s5b_key Tui_dialog.Backspace;
    s5b_key Tui_dialog.Backspace;
    s5b_key Tui_dialog.Backspace;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "delta");
    s5b_key Tui_dialog.Escape;
    s5b_form_open ();
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "delta");
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_fdialog ();
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Enter;
    st := Tui_app.set_connect_external_opened !st true;
    dump_connect !st;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "abc");
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Backspace;
    s5b_key Tui_dialog.Backspace;
    s5b_key Tui_dialog.Backspace;
    s5b_key (Tui_dialog.Char "3");
    s5b_key (Tui_dialog.Char ".5");
    s5b_key Tui_dialog.Enter;
    s5b_fdialog ();
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "z");
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "z");
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "ab");
    s5b_key (Tui_dialog.Char "c");
    s5b_key Tui_dialog.Enter;
    s5b_form_open ();
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Enter;
    st := Tui_app.set_connect_external_opened !st true;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "5");
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Escape;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Escape;
    s5b_key Tui_dialog.Up;
    s5b_key Tui_dialog.Up;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "abc");
    s5b_key Tui_dialog.Enter;
    let s5b_choices2 =
      Connect.choices
        (List.filter
           (fun (i : Connect.integration) -> i.id = "int2")
           !st.Tui_app.integrations)
    in
    let next, act = Tui_app.open_connect_method !st (List.nth s5b_choices2 1) in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_fdialog ();
    s5b_key Tui_dialog.Down;
    s5b_key (Tui_dialog.Char "e");
    s5b_key Tui_dialog.Enter;
    let next, act = Tui_app.open_connect_method !st (List.nth s5b_choices2 1) in
    st := next;
    dump_action act;
    s5b_key Tui_dialog.Escape;
    p "case s5b_accounts";
    let next, act = Tui_app.open_connect_integration !st "int2" in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_key Tui_dialog.Ctrl_d;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Ctrl_d;
    s5b_key Tui_dialog.Up;
    s5b_key Tui_dialog.Ctrl_d;
    let next, act = Tui_app.open_connect_integration !st "int2" in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_key Tui_dialog.Ctrl_r;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Ctrl_r;
    s5b_key (Tui_dialog.Char "X");
    s5b_key Tui_dialog.Enter;
    let next, act = Tui_app.open_connect_integration !st "int2" in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Escape;
    let s5b_int2 =
      List.find
        (fun (i : Connect.integration) -> i.id = "int2")
        !st.Tui_app.integrations
    in
    let next, act = Tui_app.open_connect_methods !st s5b_int2 in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "x");
    s5b_key Tui_dialog.Escape;
    let next, act = Tui_app.open_connect_methods !st s5b_int2 in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "sk-123");
    s5b_key Tui_dialog.Left;
    s5b_key Tui_dialog.Backspace;
    s5b_key Tui_dialog.Enter;
    let next, act = Tui_app.open_connect_methods !st s5b_int2 in
    st := next;
    dump_action act;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "  spaced  ");
    s5b_key Tui_dialog.Enter;
    p "case s5b_oauth";
    let s5b_oauth_open () =
      let next, act =
        Tui_app.open_connect_method_direct !st (List.nth s5b_choices2 1)
      in
      st := next;
      dump_action act;
      dump_connect !st
    in
    s5b_oauth_open ();
    s5b_key (Tui_dialog.Char "c");
    let s5b_attempt id mode paste : Connect.attempt =
      {
        Connect.attempt_id = id;
        url = "https://x";
        instructions = "do it";
        notice = None;
        mode;
        paste;
        expires_ms = 0;
      }
    in
    st := Tui_app.set_connect_attempt !st (s5b_attempt "att1" `Auto false);
    dump_connect !st;
    s5b_key (Tui_dialog.Char "c");
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "o");
    upd (fun s ->
        Tui_app.set_screens s
          {
            !st.Tui_app.screens with
            experiments_config = [ ("new-designs", false) ];
          });
    s5b_key (Tui_dialog.Char "o");
    s5b_key Tui_dialog.Enter;
    upd (fun s ->
        Tui_app.set_screens s
          { !st.Tui_app.screens with experiments_config = [] });
    s5b_oauth_open ();
    st := Tui_app.set_connect_attempt !st (s5b_attempt "att2" `Code false);
    dump_connect !st;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "123456");
    s5b_key Tui_dialog.Enter;
    s5b_oauth_open ();
    st := Tui_app.set_connect_attempt !st (s5b_attempt "att3" `Auto true);
    dump_connect !st;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "code9");
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Tab;
    s5b_key Tui_dialog.Escape;
    p "case s5b_mouse";
    let s5b_row_y dialog visible_index =
      let lay = Tui_dialog.layout ~width:80 ~height:24 dialog in
      let rec walk y = function
        | [] -> y
        | Tui_dialog.Option_row (index, _) :: _ when index = visible_index ->
            y
        | entry :: rest -> walk (y + Tui_dialog.entry_height entry) rest
      in
      walk lay.Tui_dialog.list_y (Tui_dialog.entries dialog)
    in
    let s5b_row_x dialog =
      let lay = Tui_dialog.layout ~width:80 ~height:24 dialog in
      lay.Tui_dialog.box_x + Tui_dialog.dialog_inset + 1
    in
    let s5b_dialog () =
      match !st.Tui_app.connect_view with
      | Some (Tui_app.Connect_accounts { dialog; _ }) -> dialog
      | Some (Tui_app.Connect_methods { dialog; _ }) -> dialog
      | _ -> Tui_dialog.create ~kind:Tui_dialog.Commands ~title:"" ~title_placeholder:"" []
    in
    let next, act = Tui_app.open_connect_integration !st "int2" in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_mouse `Release (s5b_row_x (s5b_dialog ())) (s5b_row_y (s5b_dialog ()) 1);
    let next, act = Tui_app.open_connect_integration !st "int2" in
    st := next;
    dump_action act;
    dump_connect !st;
    s5b_mouse `Release (s5b_row_x (s5b_dialog ())) (s5b_row_y (s5b_dialog ()) 0);
    s5b_mouse (`Press (`Scroll `Down)) 40 12;
    s5b_mouse `Release 0 0;
    let next, act = Tui_app.open_connect_methods !st s5b_int2 in
    st := next;
    dump_action act;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "abc");
    let s5b_lay = Tui_pixel.prompt_layout ~width:80 ~height:24 () in
    s5b_mouse `Release (s5b_lay.Tui_pixel.prompt_button_x + 1)
      s5b_lay.Tui_pixel.prompt_button_y;
    let next, act = Tui_app.open_connect_methods !st s5b_int2 in
    st := next;
    dump_action act;
    s5b_key Tui_dialog.Enter;
    s5b_mouse `Release 0 0;
    s5b_form_open ();
    let s5b_form_dialog () =
      match !st.Tui_app.connect_view with
      | Some (Tui_app.Connect_form form) -> (
          match Tui_app.connect_form_current form with
          | Some field -> (
              match Tui_app.connect_form_dialog !st form field with
              | Some dialog -> dialog
              | None -> s5b_dialog ())
          | None -> s5b_dialog ())
      | _ -> s5b_dialog ()
    in
    s5b_mouse `Release
      (s5b_row_x (s5b_form_dialog ()))
      (s5b_row_y (s5b_form_dialog ()) 1);
    s5b_mouse `Release
      (s5b_row_x (s5b_form_dialog ()))
      (s5b_row_y (s5b_form_dialog ()) 0);
    s5b_mouse (`Press (`Scroll `Down)) 40 12;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key Tui_dialog.Enter;
    st := Tui_app.set_connect_external_opened !st true;
    s5b_key Tui_dialog.Down;
    s5b_key Tui_dialog.Enter;
    s5b_key (Tui_dialog.Char "5");
    s5b_key Tui_dialog.Enter;
    s5b_mouse `Release 14 12;
    s5b_mouse `Release 14 9;
    s5b_mouse `Release 14 11;
    s5b_oauth_open ();
    let s5b_att = s5b_attempt "att1" `Auto false in
    st := Tui_app.set_connect_attempt !st s5b_att;
    dump_connect !st;
    let ( s5b_box_x,
          _s5b_box_y,
          _s5b_bw,
          s5b_footer_x,
          s5b_footer_y,
          s5b_widths,
          s5b_link_y,
          _s5b_link_rows ) =
      Tui_pixel.connect_oauth_geometry
        ~theme:(Tui_app.tui !st).Tui.theme ~width:80 ~height:24
        ~attempt:s5b_att
        ~message:
          (match !st.Tui_app.connect_view with
           | Some (Tui_app.Connect_oauth { message; _ }) -> message
           | _ -> "")
    in
    s5b_mouse `Release (s5b_footer_x + 1) s5b_footer_y;
    s5b_mouse `Release
      (s5b_footer_x + List.nth s5b_widths 0 + 2)
      s5b_footer_y;
    s5b_mouse `Release
      (s5b_box_x + Tui_dialog.dialog_inset + 1)
      s5b_link_y;
    s5b_mouse `Release 0 0;
    p "case s5b_feature";
    p "upsell.subscribe+1 %s" (Tui_app.go_upsell_step_selected "subscribe" 1);
    p "upsell.dismiss-1 %s" (Tui_app.go_upsell_step_selected "dismiss" (-1));
    p "upsell.unknown+0 %s" (Tui_app.go_upsell_step_selected "unknown" 0);
    let next, act = Tui_app.go_upsell_run !st "subscribe" in
    st := next;
    dump_action act;
    p "panel.has %d" (b01 (!st.Tui_app.panel <> None));
    p "panel.title %s"
      (esc
         (match !st.Tui_app.panel with
          | Some (_, panel) -> panel.Tui_dialogs.title
          | None -> ""));
    let next, act = Tui_app.go_upsell_run !st "dismiss" in
    st := next;
    dump_action act;
    p "dialog.has %d" (b01 (!st.Tui_app.dialog <> None));
    let next, act = Tui_app.go_upsell_run !st "don't show again" in
    st := next;
    dump_action act;
    let s5b_copy id instructions =
      p "copy%d %s" id
        (Tui_app.go_connect_copy_value
           { Tui_screens.go_url = "https://go"; go_instructions = instructions })
    in
    s5b_copy 1 (Some "Use code ABCD-12345 now");
    s5b_copy 2 (Some "no code here");
    s5b_copy 3 (Some "ABC-1234 then WXYZ-98765");
    s5b_copy 4 (Some "ABCD-123456");
    s5b_copy 5 None;
    let s5b_options =
      ref
        {
          Tui_screens.export_format = Tui_screens.Export_markdown;
          export_location = Tui_screens.Export_project;
          export_thinking = true;
          export_tools = false;
          export_sanitize = false;
          export_active = "";
        }
    in
    p "rows.md %s" (String.concat "|" (Tui_app.export_rows !s5b_options));
    p "legacy.md %s"
      (String.concat "|" (Tui_app.export_legacy_order !s5b_options));
    s5b_options := Tui_app.export_change !s5b_options "format";
    p "rows.json %s" (String.concat "|" (Tui_app.export_rows !s5b_options));
    p "legacy.json %s"
      (String.concat "|" (Tui_app.export_legacy_order !s5b_options));
    s5b_options := Tui_app.export_change !s5b_options "location";
    s5b_options := Tui_app.export_change !s5b_options "sanitize";
    s5b_options := Tui_app.export_change !s5b_options "thinking";
    p "loc.temp %d"
      (b01 (!s5b_options.Tui_screens.export_location = Tui_screens.Export_temp));
    p "sanitize %d" (b01 !s5b_options.Tui_screens.export_sanitize);
    p "thinking %d" (b01 !s5b_options.Tui_screens.export_thinking);
    p "cycle.b+1 %s" (Tui_app.cycle_in [ "a"; "b"; "c" ] "b" 1);
    p "cycle.c+1 %s" (Tui_app.cycle_in [ "a"; "b"; "c" ] "c" 1);
    p "cycle.x+0 %s" (Tui_app.cycle_in [ "a"; "b"; "c" ] "x" 0);
    p "cycle.empty %s" (Tui_app.cycle_in [] "z" 1);
    let s5b_scroll vim key =
      let next, act =
        Tui_app.panel_scroll !st Tui_app.Highlights ~total:50
          ~max_height:10 ~vim_keys:vim key
      in
      st := next;
      act
    in
    dump_action (s5b_scroll true Tui_dialog.Down);
    p "scroll %d" !st.Tui_app.screen_scroll;
    p "panel.has %d" (b01 (!st.Tui_app.panel <> None));
    ignore (s5b_scroll true (Tui_dialog.Char "j"));
    p "scroll %d" !st.Tui_app.screen_scroll;
    ignore (s5b_scroll true Tui_dialog.Page_down);
    p "scroll %d" !st.Tui_app.screen_scroll;
    ignore (s5b_scroll true Tui_dialog.End);
    p "scroll %d" !st.Tui_app.screen_scroll;
    ignore (s5b_scroll true Tui_dialog.Home);
    p "scroll %d" !st.Tui_app.screen_scroll;
    ignore (s5b_scroll true Tui_dialog.Up);
    p "scroll %d" !st.Tui_app.screen_scroll;
    ignore (s5b_scroll false (Tui_dialog.Char "j"));
    p "scroll %d" !st.Tui_app.screen_scroll;
    ignore (s5b_scroll true (Tui_dialog.Char "x"));
    p "scroll %d" !st.Tui_app.screen_scroll
    ;
    (* ---- S5c: rendered lines ---- *)
    let esc2 s =
      let buf = Buffer.create (String.length s) in
      String.iter
        (fun c ->
          match c with
          | '\n' -> Buffer.add_string buf "\\n"
          | '\027' -> Buffer.add_string buf "\\e"
          | c when Char.code c < 32 || Char.code c = 127 ->
              Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c))
          | c -> Buffer.add_char buf c)
        s;
      Buffer.contents buf
    in
    let dump_lines tag lines =
      p "%s.count %d" tag (List.length lines);
      List.iteri (fun i line -> p "%s[%d] %s" tag i (esc2 line)) lines
    in
    p "case s5c_ac";
    let s5c_option display description kind : Tui_input.completion_option =
      {
        Tui_input.display;
        value = display;
        description;
        kind;
        is_directory = false;
        aliases = [];
        queueable = false;
        takes_arguments = false;
        command_id = None;
      }
    in
    let s5c_set_ac mode query options selected =
      st :=
        {
          !st with
          input =
            {
              !st.Tui_app.input with
              Tui_input.autocomplete =
                Some
                  {
                    Tui_input.mode;
                    index = 0;
                    query;
                    options;
                    selected;
                  };
            };
        }
    in
    s5c_set_ac Tui_input.Command "h"
      [
        s5c_option "/help" (Some "Show  help   text") Tui_input.OCommand;
        s5c_option "/sessions" None Tui_input.OCommand;
        s5c_option "@deploy" (Some "Deploy it") Tui_input.OSkill;
        s5c_option "src/main.ml" None Tui_input.OFile;
      ]
      1;
    dump_lines "ac" (Tui_app.autocomplete_lines ~width:40 !st);
    dump_lines "ac.nc"
      (Tui_app.autocomplete_lines ~color:false ~width:40 !st);
    s5c_set_ac Tui_input.Reference "o"
      (List.init 12 (fun i ->
           s5c_option ("opt" ^ string_of_int i) None Tui_input.OFile))
      11;
    dump_lines "ac.many"
      (Tui_app.autocomplete_lines ~color:false ~width:30 !st);
    s5c_set_ac Tui_input.Reference "z" [] 0;
    dump_lines "ac.empty"
      (Tui_app.autocomplete_lines ~color:false ~width:40 !st);
    st :=
      {
        !st with
        input = { !st.Tui_app.input with Tui_input.autocomplete = None };
      };
    dump_lines "ac.none"
      (Tui_app.autocomplete_lines ~color:false ~width:40 !st);
    p "case s5c_prompt";
    let s5c_set_input text mode =
      st :=
        Tui_app.sync_input
          {
            !st with
            input =
              {
                !st.Tui_app.input with
                Tui_input.text;
                cursor = String.length text;
                mode;
              };
          }
    in
    s5c_set_input "" Tui_input.Normal;
    dump_lines "prompt.empty" (Tui_app.prompt_lines ~width:40 ~height:24 !st);
    s5c_set_input
      "hello world this is a long prompt text that wraps around the inner width nicely"
      Tui_input.Normal;
    dump_lines "prompt.wrap" (Tui_app.prompt_lines ~width:40 ~height:24 !st);
    dump_lines "prompt.nc"
      (Tui_app.prompt_lines ~color:false ~width:40 ~height:24 !st);
    s5c_set_input
      "hello world this is a long prompt text that wraps around the inner width nicely"
      Tui_input.Shell;
    dump_lines "prompt.shell" (Tui_app.prompt_lines ~width:40 ~height:24 !st);
    s5c_set_input
      "hello world this is a long prompt text that wraps around the inner width nicely"
      Tui_input.Normal;
    dump_lines "prompt.narrow"
      (Tui_app.prompt_lines ~color:false ~width:20 ~height:24 !st);
    s5c_set_input "line one\nline two is here" Tui_input.Normal;
    dump_lines "prompt.multi"
      (Tui_app.prompt_lines ~color:false ~width:40 ~height:24 !st);
    p "case s5c_slots";
    st :=
      {
        !st with
        screens =
          {
            !st.Tui_app.screens with
            Tui_screens.plugin_slot_texts =
              [
                ("append", "home.footer", "FOOT-APPEND");
                ("before", "home.footer", "FOOT-BEFORE");
                ("replace", "prompt.footer.status", "STATUS-REPLACED");
                ("append", "prompt.footer.status.inner", "SWALLOWED");
                ("append", "nope.deep", "NOWHERE");
              ];
          };
      };
    dump_lines "slot.home"
      (Tui_app.slot_compose !st "home.footer" [ "child1"; "child2" ]);
    dump_lines "slot.status"
      (Tui_app.slot_compose !st "prompt.footer.status" [ "status-child" ]);
    p "slot.inline %s"
      (esc2 (Tui_app.slot_compose_inline !st "home.footer" [ "x" ]));
    let dump_slot_input () =
      let input = Tui_app.plugin_slot_input !st in
      p "slotinput name=%s pres=%s width=%d focused=%d" (esc input.name)
        input.presentation input.width (b01 input.focused)
    in
    st :=
      {
        !st with
        screens =
          { !st.Tui_app.screens with Tui_screens.plugin_panel = None };
        plugin_panel_focused = false;
      };
    dump_slot_input ();
    st :=
      {
        !st with
        screens =
          {
            !st.Tui_app.screens with
            Tui_screens.plugin_panel = Some ("p1", "Panel One", "modal");
          };
        plugin_panel_focused = true;
      };
    dump_slot_input ();
    st :=
      Tui_app.apply_plugin_slots !st
        [ ("append", "app", "APP") ]
        [ Tui_plugin_js.Panel_toggle "drawer" ];
    dump_slot_input ();
    st :=
      Tui_app.apply_plugin_slots !st []
        [ Tui_plugin_js.Panel_close; Tui_plugin_js.Panel_focus ];
    dump_slot_input ();
    p "slottexts %d"
      (List.length !st.Tui_app.screens.Tui_screens.plugin_slot_texts);
    dump_lines "overlay"
      (Tui_app.overlay_autocomplete ~prompt_start:5 [ "A"; "B" ]
         (List.init 8 (fun i -> "L" ^ string_of_int i)));
    dump_lines "overlay.big"
      (Tui_app.overlay_autocomplete ~prompt_start:1 [ "A"; "B" ]
         (List.init 8 (fun i -> "L" ^ string_of_int i)));
    p "case s5c_form";
    let s5c_field key title type_ required custom : Form_present.field =
      {
        Form_present.key;
        title = Some title;
        description = None;
        type_;
        required;
        custom;
        default = None;
        options = [];
      }
    in
    let s5c_fields =
      [
        {
          (s5c_field "name" "Name" "string" true false) with
          Form_present.description = Some "Your name";
        };
        {
          (s5c_field "color" "Color" "string" false true) with
          Form_present.options =
            [ ("x", "Xray", Some "Ex desc"); ("y", "Yankee", None) ];
        };
        {
          (s5c_field "tags" "Tags" "multiselect" false false) with
          Form_present.options =
            [ ("a", "Alpha", None); ("b", "Beta", Some "Bee") ];
        };
        s5c_field "agree" "Agree" "boolean" true false;
      ]
    in
    let s5c_view = ref (Form_present.create_view ~title:"Survey" ~fields:s5c_fields) in
    dump_lines "form.t0"
      (Tui_app.form_lines ~color:true ~width:50 !st !s5c_view);
    dump_lines "form.t0nc"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    s5c_view := { !s5c_view with tab = 1; selected = 1; text = "zz" };
    dump_lines "form.t1"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    s5c_view := Form_present.set_answer !s5c_view "color" (Json.String "zz");
    dump_lines "form.t1picked"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    s5c_view := { !s5c_view with tab = 2; selected = 0 };
    s5c_view :=
      Form_present.set_answer !s5c_view "tags"
        (Json.Array [ Json.String "a" ]);
    dump_lines "form.t2"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    s5c_view := { !s5c_view with tab = 3; selected = 0 };
    dump_lines "form.t3"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    s5c_view := Form_present.set_answer !s5c_view "name" (Json.String "Al");
    s5c_view :=
      Form_present.set_answer !s5c_view "tags"
        (Json.Array [ Json.String "a"; Json.String "b" ]);
    s5c_view := Form_present.set_answer !s5c_view "color" (Json.String "x");
    s5c_view := { !s5c_view with tab = 4 };
    dump_lines "form.review"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    s5c_view := Form_present.set_answer !s5c_view "agree" (Json.Bool true);
    dump_lines "form.review2"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    s5c_view := { !s5c_view with tab = 1; error = "Bad value" };
    dump_lines "form.err"
      (Tui_app.form_lines ~color:false ~width:50 !st !s5c_view);
    dump_lines "form.narrow"
      (Tui_app.form_lines ~color:false ~width:30 !st !s5c_view);
    dump_lines "form.single"
      (Tui_app.form_lines ~color:false ~width:50 !st
         (Form_present.create_view ~title:""
            ~fields:[ s5c_field "agree" "Agree" "boolean" true false ]));
    p "case s5c_form_mouse";
    let s5c_mview =
      Form_present.create_view ~title:"Survey" ~fields:s5c_fields
    in
    st := { !st with form_prompt = Some s5c_mview; form_owner = None };
    let s5c_layout = Tui_app.layout_of ~width:(Tui_app.width !st) !st in
    let s5c_pad = if s5c_layout.Tui_app.content_width < 44 then 1 else 2 in
    let s5c_inner = max 1 (s5c_layout.Tui_app.content_width - (2 * s5c_pad)) in
    let s5c_form_len =
      List.length
        (Tui_app.form_lines ~color:false ~width:s5c_inner !st s5c_mview)
    in
    let s5c_strip = if s5c_layout.Tui_app.tabs_horizontal then 1 else 0 in
    let s5c_form_top =
      s5c_strip + (Tui_app.height !st - s5c_strip) - 1 - s5c_form_len
    in
    let s5c_x0 = s5c_layout.Tui_app.tabs_width + s5c_pad in
    let dump_form_mouse kind x y =
      let next, outcome = Tui_app.form_mouse_step !st kind ~x ~y in
      st := next;
      (match outcome with
       | None -> p "formmouse none"
       | Some (Form_present.Answered answers) ->
           p "formmouse kind=1 ans=%s"
             (String.concat ","
                (List.map
                   (fun (k, v) -> k ^ "=" ^ Json.to_string v)
                   answers))
       | Some Form_present.Cancelled -> p "formmouse kind=2 ans=");
      match !st.Tui_app.form_prompt with
      | Some view ->
          p "formview tab=%d sel=%d text=%s err=%s ed=%d" view.tab
            view.selected (esc view.text) (esc view.error)
            (b01 view.editing)
      | None -> p "formview none"
    in
    dump_form_mouse `Release (s5c_x0 + 10) (s5c_form_top + 3);
    dump_form_mouse `Drag (s5c_x0 + 5) (s5c_form_top + 8);
    dump_form_mouse `Release (s5c_x0 + 5) (s5c_form_top + 8);
    dump_form_mouse `Release 0 0;
    dump_form_mouse (`Press (`Scroll `Down)) (s5c_x0 + 5) (s5c_form_top + 8);
    st := { !st with form_prompt = None; form_owner = None };
    p "case s5c_dock";
    let s5c_sid = Session.id (Tui_app.tui !st).Tui.session in
    let s5c_pend id text delivery files : Tui_app.pending_prompt =
      {
        Tui_app.pending_id = id;
        pending_session_id = s5c_sid;
        pending_text = text;
        pending_files = files;
        pending_mentions = [];
        pending_delivery = delivery;
        pending_admitted_at = 1767225600000L;
      }
    in
    st := { !st with queued = [] };
    dump_lines "dock.empty"
      (Tui_app.queued_dock_lines ~color:false ~width:40 !st);
    st :=
      {
        !st with
        queued =
          [
            s5c_pend "q1" "first\nline here" Tui_app.Queue [];
            s5c_pend "q2" "second prompt" Tui_app.Queue [];
          ];
      };
    dump_lines "dock" (Tui_app.queued_dock_lines ~width:40 !st);
    dump_lines "dock.nc"
      (Tui_app.queued_dock_lines ~color:false ~width:40 !st);
    dump_lines "steer.none"
      (Tui_app.steer_pending_lines ~color:false ~width:40 !st);
    let s5c_files : Tui_input.file_chip list =
      [
        {
          Tui_input.uri = "data:image/png;base64,AAAA";
          name = Some "pic.png";
          path = None;
          label = "[Image 1]";
          start = 0;
          stop = 9;
        };
      ]
    in
    st :=
      {
        !st with
        queued =
          !st.Tui_app.queued
          @ [
              s5c_pend "s1" "steer this please and wrap the words around"
                Tui_app.Steer s5c_files;
              s5c_pend "s2" "" Tui_app.Steer [];
            ];
      };
    dump_lines "steer" (Tui_app.steer_pending_lines ~width:40 !st);
    dump_lines "steer.nc"
      (Tui_app.steer_pending_lines ~color:false ~width:40 !st);
    st := { !st with queued = [] };
    p "case s5c_misc";
    dump_lines "loc"
      (Tui_app.location_missing_lines ~width:50 !st
         "/home/u/projects/very/long/path/that/keeps/going/and/going/deeper/still/more");
    dump_lines "loc.nc"
      (Tui_app.location_missing_lines ~color:false ~width:50 !st "/other/dir");
    dump_lines "loc.narrow"
      (Tui_app.location_missing_lines ~color:false ~width:20 !st "/home/u/x");
    dump_lines "comp.none"
      (Tui_app.compaction_queued_lines ~color:false ~width:40 !st);
    st := { !st with compaction_queued = Some (s5c_sid, 0) };
    dump_lines "comp" (Tui_app.compaction_queued_lines ~width:40 !st);
    dump_lines "comp.nc"
      (Tui_app.compaction_queued_lines ~color:false ~width:40 !st);
    st := { !st with compaction_queued = None }

