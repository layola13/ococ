(* muse-mode tui part: /muse-mode enters the muse frontend (one
   global conversation ses_muse, dialogue settings, MEMORY/USER
   summaries injected); /muse-status /muse-memory /muse-remember
   /muse-help work in the opencode TUI too; /opencode switches
   back. Host mode hook does the frontend switch. *)
open Plugin_sdk

let command ~key ~title ~description ~slash ?(arguments = false)
    ?run_mode ?run_layout run =
  {
    (default_tui_command ~key) with
    id = Some key;
    title = Some title;
    description = Some description;
    slash_name = Some slash;
    slash_arguments = arguments;
    run;
    run_mode = Option.value run_mode ~default:(fun _ -> None);
    run_layout = Option.value run_layout ~default:(fun _ -> None);
  }

let () =
  serve_tui
    {
      id = "muse-mode.tui";
      commands =
        [
          command ~key:"muse-mode.enter" ~title:"Muse mode"
            ~description:"One global conversation, dialogue settings"
            ~slash:"muse-mode"
            ~run_mode:(fun _ -> Some "muse")
            ~run_layout:(fun _ -> Some (frontend_layout_json ()))
            (fun _ ->
              Muse_common.write_on true;
              Ok [ Muse_common.status_text () ]);
          command ~key:"muse-mode.leave" ~title:"Back to opencode"
            ~description:"Return to the original opencode frontend"
            ~slash:"opencode"
            ~run_mode:(fun _ -> Some "opencode")
            (fun _ ->
              Muse_common.write_on false;
              Ok [ "opencode mode" ]);
          command ~key:"muse-mode.status" ~title:"Muse status"
            ~description:"Global conversation and memory state"
            ~slash:"muse-status"
            (fun _ -> Ok [ Muse_common.status_text () ]);
          command ~key:"muse-mode.memory" ~title:"Muse memory"
            ~description:"MEMORY.md / USER.md summaries"
            ~slash:"muse-memory"
            (fun _ ->
              Ok
                [
                  Muse_common.memory_text
                    (Muse_common.load_memory ());
                ]);
          command ~key:"muse-mode.remember" ~title:"Muse remember"
            ~description:"Save a note to MEMORY.md"
            ~slash:"muse-remember" ~arguments:true
            (fun input ->
              match input with
              | Some text when String.trim text <> "" -> (
                  match Muse_common.remember text with
                  | Ok path -> Ok [ "已记入记忆：" ^ path ]
                  | Error message -> Error message)
              | _ -> Ok [ "用法：/muse-remember <内容>" ]);
          command ~key:"muse-mode.help" ~title:"Muse help"
            ~description:"Muse commands" ~slash:"muse-help"
            (fun _ -> Ok [ Muse_common.help_text ]);
        ];
      toasts = [];
      slots = [ "append:sidebar.content" ];
      slot_texts =
        [
          ( "append",
            "sidebar.content",
            "Muse · 单一全局对话 · /muse-mode /muse-status /muse-memory" );
        ];
      on_cleanup = (fun () -> ());
    }
