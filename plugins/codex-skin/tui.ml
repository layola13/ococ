(* codex-skin tui part: /codex-skin enters the Codex CLI TUI
   layout (dispatch_result mode "codex" + layout.frontend
   descriptor + Codex theme), /codex-off restores the theme and
   returns to the original opencode frontend, /codex-prompt
   toggles the shared prompt state the server part reads.
   Inside the Codex layout frontend, /opencode, /codex-skin and
   /codex-off leave back (descriptor exitSlashes). *)

open Plugin_sdk

let enter_skin _input =
  let state = Codex_skin_common.read_state () in
  Codex_skin_common.write_state { state with skin = true };
  Ok [ "Codex skin on" ]

let leave_skin _input =
  let state = Codex_skin_common.read_state () in
  Codex_skin_common.write_state { state with skin = false };
  Ok [ "Codex skin off" ]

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

let skin_layout _input =
  let state = Codex_skin_common.read_state () in
  if state.skin then
    Some
      (Json.Object
         [ ("frontend", Codex_skin_common.layout_descriptor) ])
  else None

let skin_mode _input =
  let state = Codex_skin_common.read_state () in
  Some (if state.skin then "codex" else "opencode")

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
            title = Some "Codex skin";
            description =
              Some "Switch the TUI to the Codex CLI layout";
            slash_name = Some "codex-skin";
            run = enter_skin;
            run_theme = skin_theme;
            run_layout = skin_layout;
            run_mode = skin_mode;
          };
          {
            (default_tui_command ~key:"codex-skin.off") with
            id = Some "codex-skin.off";
            title = Some "Codex skin off";
            description =
              Some "Restore the original opencode frontend";
            slash_name = Some "codex-off";
            run = leave_skin;
            run_theme = skin_theme;
            run_mode = skin_mode;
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
        [
          ( "append",
            "sidebar.content",
            "codex-skin: /codex-skin /codex-off /codex-prompt" );
        ];
      on_cleanup = (fun () -> ());
    }
