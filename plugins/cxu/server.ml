(* cxu server part: same five panel commands. Panels need the
   TUI dialog surface, so serve/API callers get a pointer to
   the slash command instead of a fake result. No hooks: cxu
   never touches the system prompt or tool surface. *)
open Plugin_sdk

let panel_names =
  [
    ("cxu-replay", "Relay panel (open /cxu-replay in the TUI)");
    ("cxu-git", "Git panel (open /cxu-git in the TUI)");
    ("cxu-explorer", "Explorer panel (open /cxu-explorer in the TUI)");
    ("cxu-theme", "Theme panel (open /cxu-theme in the TUI)");
    ("cxu-lang", "Language panel (open /cxu-lang in the TUI)");
    ("cxu-splitview", "Split panel (open /cxu-splitview in the TUI)");
  ]

let () =
  serve_server
    {
      (default_server ~id:"cxu") with
      commands =
        List.map
          (fun (name, description) ->
            {
              name;
              description = Some description;
              run =
                (fun _ ->
                  Error
                    ("cxu is a TUI panel plugin: run /" ^ name
                   ^ " in the TUI"));
            })
          panel_names;
    }
