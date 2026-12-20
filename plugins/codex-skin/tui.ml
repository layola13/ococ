(* codex-skin tui part: /codex-skin toggles the Codex theme
   (dispatch_result theme request), /codex-prompt toggles the
   shared prompt state the server part reads. *)

open Plugin_sdk

let toggle_skin _input =
  let state = Codex_skin_common.read_state () in
  let skin = not state.skin in
  Codex_skin_common.write_state { state with skin };
  Ok
    [
      (if skin then "Codex skin on" else "Codex skin off");
    ]

let skin_theme _input =
  let state = Codex_skin_common.read_state () in
  if state.skin then
    Some
      (Json.Object
         [
           ("name", Json.String "codex");
           ("document", Codex_skin_common.theme_document);
         ])
  else Some (Json.Object [ ("restore", Json.Bool true) ])

let toggle_prompt _input =
  let state = Codex_skin_common.read_state () in
  let prompt = not state.prompt in
  Codex_skin_common.write_state { state with prompt };
  Ok
    [
      (if prompt then "Codex prompt on (next turn)"
       else "Codex prompt off (next turn)");
    ]

let () =
  serve_tui
    {
      id = "codex-skin.tui";
      commands =
        [
          {
            (default_tui_command ~key:"codex-skin.toggle") with
            id = Some "codex-skin.toggle";
            title = Some "Toggle Codex skin";
            description = Some "Switch the TUI to the Codex theme";
            slash_name = Some "codex-skin";
            run = toggle_skin;
            run_theme = skin_theme;
          };
          {
            (default_tui_command ~key:"codex-skin.prompt") with
            id = Some "codex-skin.prompt";
            title = Some "Toggle Codex prompt";
            description =
              Some "Switch system/tool prompt assembly to Codex style";
            slash_name = Some "codex-prompt";
            run = toggle_prompt;
          };
        ];
      toasts = [];
      slots = [ "append:sidebar.content" ];
      slot_texts =
        [ ("append", "sidebar.content", "codex-skin: /codex-skin /codex-prompt") ];
      on_cleanup = (fun () -> ());
    }
