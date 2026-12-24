(* cxu tui part: ONE plugin, panel slash commands, each a real
   in-TUI panel flow. No per-action commands. *)
open Plugin_sdk

let command ~slash ~title ~description ?run_theme ?run_layout run =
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
  }

(* tab right-click split entries (context menu, not slash
   commands): cxu pane menu order *)
let split_context_menu =
  List.map
    (fun (key, title, value) ->
      {
        (default_tui_command ~key) with
        id = Some key;
        title = Some title;
        description = Some "Split the current session into two panes";
        context_menu = Some title;
        run = (fun _ -> Ok [ title ]);
        run_layout =
          (fun input ->
            Cxu_panels.split_layout value;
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
      ("cxu.split-left", "Split left", "pick-left");
      ("cxu.split-right", "Split right", "pick-right");
      ("cxu.split-up", "Split up", "pick-up");
      ("cxu.split-down", "Split down", "pick-down");
      ("cxu.split-maximize", "Maximize pane", "maximize");
      ("cxu.split-restore", "Restore pane", "restore");
      ("cxu.split-close-pane", "Close pane", "close-live");
      ("cxu.split-reverse", "Reverse Views", "reverse");
      ("cxu.split-close-left", "Close Left View", "close-left");
      ("cxu.split-close-right", "Close Right View", "close-right");
      ("cxu.split-columns", "Two columns", "preset-columns");
      ("cxu.split-rows", "Two rows", "preset-rows");
      ("cxu.split-focus", "Focus other pane", "focus");
      ("cxu.split-close", "Separate View", "close");
      ("cxu.split-grow", "Grow main pane", "resize-grow");
      ("cxu.split-shrink", "Shrink main pane", "resize-shrink");
      ("cxu.split-scroll-up", "Scroll other pane up", "scroll-up");
      ("cxu.split-scroll-down", "Scroll other pane down", "scroll-down");
    ]

let () =
  serve_tui
    {
      id = "cxu";
      commands =
        [
          command ~slash:"cxu-replay" ~title:"cxu replay"
            ~description:
              "Relay （中转站） panel: providers, groups, keys, models"
            Cxu_panels.replay_panel;
          command ~slash:"cxu-git" ~title:"cxu git"
            ~description:
              "Git panel: changes, commit, branches, history, stash"
            Cxu_panels.git_panel;
          command ~slash:"cxu-explorer" ~title:"cxu explorer"
            ~description:"File explorer panel"
            Cxu_panels.explorer_panel;
          command ~slash:"cxu-theme" ~title:"cxu theme"
            ~description:"Theme panel"
            ~run_theme:(fun _ ->
              let request = !Cxu_panels.pending_theme_request in
              Cxu_panels.pending_theme_request := None;
              request)
            Cxu_panels.theme_panel;
          command ~slash:"cxu-lang" ~title:"cxu lang"
            ~description:"UI language panel" Cxu_panels.lang_panel;
          command ~slash:"cxu-splitview" ~title:"cxu splitview"
            ~description:"Split view panel"
            ~run_layout:(fun _ ->
              let request = !Cxu_panels.pending_layout_request in
              Cxu_panels.pending_layout_request := None;
              request)
            Cxu_panels.splitview_panel;
        ]
        @ split_context_menu;
      toasts = [];
      slots = [ "append:sidebar.content" ];
      slot_texts =
        [
          ( "append",
            "sidebar.content",
            Cxu_lang_common.slot_text () );
        ];
      on_cleanup = (fun () -> ());
    }
