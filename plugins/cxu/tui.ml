(* cxu tui part: ONE plugin, panel slash commands, each a real
   in-TUI panel flow. No per-action commands. *)
open Plugin_sdk

let command ~slash ~title ~description ?run_theme ?run_layout ?run_model ?run_permission run =
  {
    (default_tui_command ~key:slash) with
    id = Some slash;
    title = Some title;
    description = Some description;
    slash_name = Some slash;
    slash_arguments = false;
    run =
      (fun _ ->
        (* a panel exception must surface in-panel, never kill
           the plugin process / vanish silently *)
        try run ()
        with exn ->
          dialog_alert ~title:(title ^ " failed")
            ~message:(Printexc.to_string exn) ();
          Ok []);
    run_theme =
      Option.value run_theme ~default:(fun _ -> None);
    run_layout =
      Option.value run_layout ~default:(fun _ -> None);
    run_model =
      Option.value run_model ~default:(fun _ -> None);
    run_permission =
      Option.value run_permission ~default:(fun _ -> None);
  }

let tr key fallback =
  let text = Cxu_lang_common.t key in
  if text = key then fallback else text

(* tab right-click split entries (context menu, not slash
   commands): cxu pane menu order. Titles re-translate on
   every provider read; the label rides the layout request
   so the host toasts only when the layout really changed
   (no fake success toast from run). *)
let split_context_menu () =
  List.map
    (fun (key, title_key, title, value) ->
      let title = tr title_key title in
      {
        (default_tui_command ~key) with
        id = Some key;
        title = Some title;
        description =
          Some
            (tr "cxu.command.split"
               "Split the current session into two panes");
        context_menu = Some title;
        run = (fun _ -> Ok []);
        run_layout =
          (fun input ->
            Cxu_panels.split_layout ~label:title value;
            let request = !Cxu_panels.pending_layout_request in
            Cxu_panels.pending_layout_request := None;
            match (request, input) with
            | Some (Json.Object fields), Some session
              when session <> "" ->
                Some
                  (Json.Object
                     (fields
                     @ [ ("session", Json.String session) ]))
            | _ -> request);
      })
    [
      ("cxu.split-left", "splitView.splitLeft", "Split left", "pick-left");
      ("cxu.split-right", "splitView.splitRight", "Split right", "pick-right");
      ("cxu.split-up", "splitView.splitUp", "Split up", "pick-up");
      ("cxu.split-down", "splitView.splitDown", "Split down", "pick-down");
      ("cxu.split-maximize", "splitView.maximizePane", "Maximize pane", "maximize");
      ("cxu.split-restore", "splitView.restorePane", "Restore pane", "restore");
      ("cxu.split-close-pane", "splitView.closePane", "Close pane", "close-live");
      ("cxu.split-reverse", "splitView.reverse", "Reverse Views", "reverse");
      ("cxu.split-close-left", "splitView.closeLeft", "Close Left View", "close-left");
      ("cxu.split-close-right", "splitView.closeRight", "Close Right View", "close-right");
      ("cxu.split-columns", "splitView.presetColumns", "Two columns", "preset-columns");
      ("cxu.split-rows", "splitView.presetRows", "Two rows", "preset-rows");
      ("cxu.split-focus", "splitView.focusOther", "Focus other pane", "focus");
      ("cxu.split-close", "splitView.separate", "Separate View", "close");
      ("cxu.split-grow", "splitView.growMain", "Grow main pane", "resize-grow");
      ("cxu.split-shrink", "splitView.shrinkMain", "Shrink main pane", "resize-shrink");
      ("cxu.split-scroll-up", "splitView.scrollUp", "Scroll other pane up", "scroll-up");
      ("cxu.split-scroll-down", "splitView.scrollDown", "Scroll other pane down", "scroll-down");
    ]

let panel_commands () =
  [
    command ~slash:"cxu-replay" ~title:"cxu replay"
      ~description:
        (tr "cxu.command.replay"
           "Relay panel: providers, groups, keys, models")
      ~run_model:(fun _ ->
        let request = !Cxu_panels.pending_model_request in
        Cxu_panels.pending_model_request := None;
        request)
      Cxu_panels.replay_panel;
    command ~slash:"cxu-git" ~title:"cxu git"
      ~description:
        (tr "cxu.command.git"
           "Git panel: changes, commit, branches, history, stash")
      Cxu_panels.git_panel;
    command ~slash:"cxu-explorer" ~title:"cxu explorer"
      ~description:(tr "cxu.command.explorer" "File explorer panel")
      Cxu_panels.explorer_panel;
    command ~slash:"cxu-theme" ~title:"cxu theme"
      ~description:(tr "cxu.command.theme" "Theme panel")
            ~run_theme:(fun _ ->
              let request = !Cxu_panels.pending_theme_request in
              Cxu_panels.pending_theme_request := None;
              request)
      Cxu_panels.theme_panel;
    command ~slash:"cxu-lang" ~title:"cxu lang"
      ~description:(tr "cxu.command.lang" "UI language panel")
      Cxu_panels.lang_panel;
    command ~slash:"cxu-splitview" ~title:"cxu splitview"
      ~description:(tr "cxu.command.splitview" "Split view panel")
            ~run_layout:(fun _ ->
              let request = !Cxu_panels.pending_layout_request in
              Cxu_panels.pending_layout_request := None;
              request)
      Cxu_panels.splitview_panel;
    command ~slash:"cxu-access" ~title:"cxu access"
      ~description:"Permission preset panel"
      ~run_permission:(fun _ ->
        let request = !Cxu_panels.pending_permission_request in
        Cxu_panels.pending_permission_request := None;
        request)
      Cxu_panels.access_panel;
  ]
  @ split_context_menu ()

let () =
  (* live slot text + command descriptions: a language
     switch re-renders the sidebar slot and slash menu
     instead of freezing startup values *)
  set_slot_texts_provider (fun () ->
      [
        ("append", "sidebar.content", Cxu_lang_common.slot_text ());
        ( "append",
          "prompt.footer.indicator",
          Cxu_panels.access_indicator () );
      ]);
  set_commands_provider panel_commands;
  serve_tui
    {
      id = "cxu";
      commands = panel_commands ();
      toasts = [];
      slots = [ "append:sidebar.content"; "append:prompt.footer.indicator" ];
      slot_texts =
        [
          ( "append",
            "sidebar.content",
            Cxu_lang_common.slot_text () );
          ( "append",
            "prompt.footer.indicator",
            Cxu_panels.access_indicator () );
        ];
      on_cleanup = (fun () -> ());
    }
