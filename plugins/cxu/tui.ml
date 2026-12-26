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

(* /cxu-relay-<cli> on|off|status (user 2026-12-26): one
   command per CLI the original cxu supports (opencode
   itself is /cxu-replay, no duplicate). on writes that
   CLI's config pointing at the cxu gateway + current
   relay, off restores the original, status explains.
   Info-bar icon per client while on. *)

(* relay on with nothing usable guides into the replay
   panel instead of a dead-end error dialog *)
let relay_guide message =
  let prefix = "cxu-guide: " in
  if
    String.length message >= String.length prefix
    && String.sub message 0 (String.length prefix) = prefix
  then begin
    dialog_toast ~title:"cxu relay"
      (String.sub message (String.length prefix)
         (String.length message - String.length prefix));
    ignore (Cxu_panels.replay_panel ());
    true
  end
  else false

let relay_client_command (client : Cxu_common.relay_client) =
  let slash = "cxu-relay-" ^ client.rc_id in
  {
    (default_tui_command ~key:slash) with
    id = Some slash;
    title = Some (client.rc_icon ^ " cxu relay " ^ client.rc_label);
    description =
      Some
        (client.rc_icon ^ " " ^ client.rc_label
       ^ " via cxu gateway: on|off|status");
    slash_name = Some slash;
    slash_arguments = true;
    run =
      (fun input ->
        try
          let args =
            String.split_on_char ' '
              (String.trim (Option.value input ~default:""))
            |> List.filter (fun part -> part <> "")
          in
          let action, rest =
            match args with
            | [] -> ("status", [])
            | action :: rest -> (action, rest)
          in
          (match
             dialog_loading
               ~title:("/" ^ slash ^ " " ^ action)
               (fun () ->
                 Cxu_common.exec_args "cxu-relay-client"
                   (client.rc_id :: action :: rest))
           with
           | Some (Ok lines) ->
               let message = String.concat "\n" lines in
               if action = "status" || String.length message > 160
               then
                 dialog_alert
                   ~title:(client.rc_icon ^ " " ^ client.rc_label)
                   ~message ()
               else
                 dialog_toast
                   ~title:(client.rc_icon ^ " " ^ client.rc_label)
                   message
           | Some (Error message) ->
               if not (relay_guide message) then
                 dialog_alert
                   ~title:(client.rc_icon ^ " " ^ client.rc_label)
                   ~message ()
           | None -> ());
          Ok []
        with exn ->
          dialog_alert ~title:(slash ^ " failed")
            ~message:(Printexc.to_string exn) ();
          Ok []);
  }

let relay_client_commands () =
  Cxu_common.relay_clients
  |> List.filter (fun (client : Cxu_common.relay_client) ->
         not
           (String.length client.rc_id > 8
           && String.sub client.rc_id 0 8 = "generic-"))
  |> List.map relay_client_command


(* /cxu-relay-setall on|off|status: one shot over all
   14 named CLIs (opencode excluded, it is /cxu-replay);
   per-client ok/skip/fail summary dialog. *)
let relay_setall_command () =
  let slash = "cxu-relay-setall" in
  {
    (default_tui_command ~key:slash) with
    id = Some slash;
    title = Some "cxu relay setall (all CLIs)";
    description =
      Some "All 14 CLIs via cxu gateway: on|off|status (opencode excluded)";
    slash_name = Some slash;
    slash_arguments = true;
    run =
      (fun input ->
        try
          let args =
            String.split_on_char ' '
              (String.trim (Option.value input ~default:""))
            |> List.filter (fun part -> part <> "")
          in
          let action, rest =
            match args with
            | [] -> ("status", [])
            | action :: rest -> (action, rest)
          in
          (match
             dialog_loading
               ~title:("/" ^ slash ^ " " ^ action)
               (fun () ->
                 Cxu_common.exec_args "cxu-relay-client"
                   ("setall" :: action :: rest))
           with
           | Some (Ok lines) ->
               dialog_alert ~title:"cxu relay setall"
                 ~message:(String.concat "\n" lines) ()
           | Some (Error message) ->
               if not (relay_guide message) then
                 dialog_alert ~title:"cxu relay setall"
                   ~message ()
           | None -> ());
          Ok []
        with exn ->
          dialog_alert ~title:(slash ^ " failed")
            ~message:(Printexc.to_string exn) ();
          Ok []);
  }

(* /cxu-logo on|off|status|set TEXT|diy TEXT (user
   2026-12-26): home first-screen wordmark. on = OPENFAST
   (or the DIY text when set), off = opencode, set/diy TEXT
   = custom wordmark in the original glyph geometry
   (1-10 chars A-Z 0-9 - _ . !). Persists cli.json "logo"
   + "logo_text"; core reads it live (mtime cache), so the
   home logo swaps without restart and first frame never
   waits on this plugin. *)
let logo_command () =
  let cli_path =
    Filename.concat (Cxu_common.config_dir ()) "cli.json"
  in
  let read_cli () =
    Option.value (Cxu_common.read_json_file cli_path)
      ~default:(Json.Object [])
  in
  let current () =
    let cli = read_cli () in
    let mode =
      match Json.find "logo" cli with
      | Some (Json.String m) -> m
      | _ -> "opencode"
    in
    let text =
      match Json.find "logo_text" cli with
      | Some (Json.String t) when t <> "" -> Some t
      | _ -> None
    in
    (mode, text)
  in
  let apply mode text =
    let cli = read_cli () in
    let cli = Cxu_common.set_field "logo" (Json.String mode) cli in
    let cli =
      match text with
      | Some t -> Cxu_common.set_field "logo_text" (Json.String t) cli
      | None -> cli
    in
    Cxu_common.write_file ~perm:0o644 cli_path
      (Json.to_string_pretty cli ^ "\n")
  in
  let valid text =
    let n = String.length text in
    n >= 1 && n <= 10
    && String.for_all
         (fun c ->
           (c >= 'A' && c <= 'Z')
           || (c >= '0' && c <= '9')
           || c = '-' || c = '_' || c = '.' || c = '!')
         text
  in
  let usage =
    "usage: /cxu-logo on|off|status|set TEXT (DIY logo, \
     1-10 chars A-Z 0-9 - _ . !)"
  in
  {
    (default_tui_command ~key:"cxu-logo") with
    id = Some "cxu-logo";
    title = Some "cxu logo";
    description =
      Some "Home logo OPENFAST/DIY on|off|status|set TEXT";
    slash_name = Some "cxu-logo";
    slash_arguments = true;
    run =
      (fun input ->
        try
          let raw = String.trim (Option.value input ~default:"") in
          let word, rest =
            match String.index_opt raw ' ' with
            | Some i ->
                ( String.lowercase_ascii (String.sub raw 0 i),
                  String.trim
                    (String.sub raw (i + 1)
                       (String.length raw - i - 1)) )
            | None -> (String.lowercase_ascii raw, "")
          in
          match word with
          | "on" -> (
              match current () with
              | _, Some text ->
                  apply "custom" (Some text);
                  Ok [ "logo: " ^ text ^ " (DIY, home first screen)" ]
              | _, None ->
                  apply "openfast" None;
                  Ok [ "logo: OPENFAST (home first screen)" ])
          | "off" ->
              apply "opencode" None;
              Ok [ "logo: opencode (home first screen)" ]
          | "set" | "diy" ->
              let text = String.uppercase_ascii rest in
              if text = "" then Error usage
              else if not (valid text) then
                Error
                  ("logo text must be 1-10 chars A-Z 0-9 - _ . ! \
                    (got '" ^ rest ^ "')")
              else begin
                apply "custom" (Some text);
                Ok
                  [
                    "logo: " ^ text
                    ^ " (DIY, home first screen; /cxu-logo off \
                       to restore)";
                  ]
              end
          | "clear" ->
              apply "openfast" (Some "");
              Ok [ "logo: OPENFAST (DIY text cleared)" ]
          | "" | "status" ->
              let mode, text = current () in
              Ok
                [
                  (match (mode, text) with
                   | "custom", Some t ->
                       "logo: " ^ t
                       ^ " DIY on (/cxu-logo set TEXT to change, \
                          off to restore)"
                   | "openfast", _ ->
                       "logo: OPENFAST on (/cxu-logo set TEXT for \
                          DIY, off to restore)"
                   | _, Some t ->
                       "logo: opencode off (DIY " ^ t
                       ^ " saved; /cxu-logo on to use it)"
                   | _, None ->
                       "logo: opencode off (/cxu-logo on for \
                          OPENFAST, set TEXT for DIY)");
                ]
          | other -> Error (usage ^ " (got '" ^ other ^ "')")
        with exn ->
          Error ("cxu-logo failed: " ^ Printexc.to_string exn));
  }

(* /cxu-tips on|off|status (user 2026-12-26, T3 Code prompt
   prediction): composer ghost-text suggestion from prompt
   history + common phrases, Tab accepts. Persists cli.json
   "tips"; core reads it live, first frame never waits. *)
let tips_command () =
  let cli_path =
    Filename.concat (Cxu_common.config_dir ()) "cli.json"
  in
  let current () =
    match Cxu_common.read_json_file cli_path with
    | Some json -> Json.find "tips" json = Some (Json.Bool true)
    | None -> false
  in
  let apply on =
    let cli =
      Option.value (Cxu_common.read_json_file cli_path)
        ~default:(Json.Object [])
    in
    Cxu_common.write_file ~perm:0o644 cli_path
      (Json.to_string_pretty
         (Cxu_common.set_field "tips" (Json.Bool on) cli)
      ^ "\n")
  in
  {
    (default_tui_command ~key:"cxu-tips") with
    id = Some "cxu-tips";
    title = Some "cxu tips";
    description =
      Some "Prompt prediction ghost text on|off|status";
    slash_name = Some "cxu-tips";
    slash_arguments = true;
    run =
      (fun input ->
        try
          let arg =
            String.trim (Option.value input ~default:"")
            |> String.lowercase_ascii
          in
          match arg with
          | "on" ->
              apply true;
              Ok [ "tips: on (ghost suggestion, Tab accepts)" ]
          | "off" ->
              apply false;
              Ok [ "tips: off" ]
          | "" | "status" ->
              Ok
                [
                  (if current () then
                     "tips: on (/cxu-tips off to disable)"
                   else "tips: off (/cxu-tips on to enable)");
                ]
          | other ->
              Error
                ("usage: /cxu-tips on|off|status (got '" ^ other
               ^ "')");
        with exn ->
          Error ("cxu-tips failed: " ^ Printexc.to_string exn));
  }

let share_command_entry () =
  {
    (default_tui_command ~key:"cxu-share") with
    id = Some "cxu-share";
    title = Some "cxu share";
    description =
      Some
        "分享中转站: /cxu-share 生成/导入, /cxu-share <串> 密码导入 (paste in composer also works)";
    slash_name = Some "cxu-share";
    slash_arguments = true;
    prompt_prefix = Some Cxu_share_common.prefix;
    run =
      (fun input ->
        try Cxu_panels.share_command input
        with exn ->
          dialog_alert ~title:"cxu share failed"
            ~message:(Printexc.to_string exn) ();
          Ok []);
  }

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
  @ [ logo_command (); tips_command (); share_command_entry () ]
  @ relay_client_commands ()
  @ [ relay_setall_command () ]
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
