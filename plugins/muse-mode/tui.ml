(* muse-mode tui part: /muse-mode enters the muse frontend
   (one global conversation, dialogue settings); /opencode
   switches back. Host mode hook does the frontend switch. *)
open Plugin_sdk

let enter _ =
  Muse_common.write_on true;
  Ok [ "Muse mode" ]

let leave _ =
  Muse_common.write_on false;
  Ok [ "opencode mode" ]

let () =
  serve_tui
    {
      id = "muse-mode.tui";
      commands =
        [
          {
            (default_tui_command ~key:"muse-mode.enter") with
            id = Some "muse-mode.enter";
            title = Some "Muse mode";
            description = Some "One global conversation, dialogue settings";
            slash_name = Some "muse-mode";
            run = enter;
            run_mode = (fun _ -> Some "muse");
          };
          {
            (default_tui_command ~key:"muse-mode.leave") with
            id = Some "muse-mode.leave";
            title = Some "Back to opencode";
            description = Some "Return to the original opencode frontend";
            slash_name = Some "opencode";
            run = leave;
            run_mode = (fun _ -> Some "opencode");
          };
        ];
      toasts = [];
      slots = [ "append:sidebar.content" ];
      slot_texts = [ ("append", "sidebar.content", "muse-mode: /muse-mode /opencode") ];
      on_cleanup = (fun () -> ());
    }
