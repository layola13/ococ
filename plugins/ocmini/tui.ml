(* ocmini plugin tui part: /mini-mode enters the waterfall
   frontend (formerly the standalone ocmini program, now a
   plugin; no separate binary is shipped). /opencode returns. *)
open Plugin_sdk
let () =
  serve_tui
    {
      id = "ocmini.tui";
      commands =
        [
          {
            (default_tui_command ~key:"ocmini.enter") with
            id = Some "ocmini.enter";
            title = Some "Mini mode";
            description = Some "Waterfall frontend, one global conversation";
            slash_name = Some "mini-mode";
            run = (fun _ -> Ok [ "Mini mode" ]);
            run_mode = (fun _ -> Some "mini");
            run_layout = (fun _ -> Some (frontend_layout_json ()));
          };
          {
            (default_tui_command ~key:"ocmini.leave") with
            id = Some "ocmini.leave";
            title = Some "Back to opencode";
            description = Some "Return to the original opencode frontend";
            slash_name = Some "opencode";
            run = (fun _ -> Ok [ "opencode mode" ]);
            run_mode = (fun _ -> Some "opencode");
          };
        ];
      toasts = [];
      slots = [ "append:sidebar.content" ];
      slot_texts = [ ("append", "sidebar.content", "ocmini: /mini-mode /opencode") ];
      on_cleanup = (fun () -> ());
    }
