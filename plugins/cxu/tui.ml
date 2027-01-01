(* cxu tui part: ONE plugin, panel slash commands, each a real
   in-TUI panel flow. No per-action commands. *)
open Plugin_sdk

let command ~slash ~title ~description ?run_theme ?run_layout ?run_model ?run_permission ?run_compaction_model run =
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
    run_compaction_model =
      Option.value run_compaction_model ~default:(fun _ -> None);
  }

(* /cxu-save on [provider/model]|off|status (user 2026-12-29):
   cheap compaction model for this session only, default off,
   never persisted; custom provider/model is a first-class
   entry and enabling is probe-gated in the panel. *)
let save_command_entry () =
  {
    (default_tui_command ~key:"cxu-save") with
    id = Some "cxu-save";
    title = Some "cxu save";
    description =
      Some
        "Save mode: cheap compaction model + call limit （对话次数上限） on|off|status|limit|rotate (custom provider/model, probe-gated, per session)";
    slash_name = Some "cxu-save";
    slash_arguments = true;
    run =
      (fun input ->
        try Cxu_panels.save_command input
        with exn ->
          dialog_alert ~title:"cxu save failed"
            ~message:(Printexc.to_string exn) ();
          Ok []);
    run_compaction_model =
      (fun _ ->
        let request = !Cxu_panels.pending_compaction_request in
        Cxu_panels.pending_compaction_request := None;
        request);
    run_call_limit =
      (fun _ ->
        let request = !Cxu_panels.pending_call_limit_request in
        Cxu_panels.pending_call_limit_request := None;
        request);
    run_rotate_upstream =
      (fun _ ->
        let request = !Cxu_panels.pending_rotate_request in
        Cxu_panels.pending_rotate_request := None;
        request);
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
    dialog_toast ~title:"cxu relay" ~variant:"warning"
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

(* /cxu-relay-restart (user 2026-12-28): kill the gateway
   process, clear state, restart, rebind every on relay
   to the current active group (pinned keep their pin),
   self-check catalog budgets. *)
let relay_restart_command () =
  let slash = "cxu-relay-restart" in
  {
    (default_tui_command ~key:slash) with
    id = Some slash;
    title = Some "cxu relay restart (gateway + rebind)";
    description =
      Some
        "Restart cxu gateway and rebind on relays to the active group";
    slash_name = Some slash;
    slash_arguments = true;
    run =
      (fun _input ->
        try
          (match
             dialog_loading ~title:("/" ^ slash) (fun () ->
                 Cxu_common.exec_args "cxu-relay-client"
                   [ "restart" ])
           with
           | Some (Ok lines) ->
               dialog_alert ~title:"cxu relay restart"
                 ~message:(String.concat "\n" lines) ()
           | Some (Error message) ->
               if not (relay_guide message) then
                 dialog_alert ~title:"cxu relay restart"
                   ~message ()
           | None -> ());
          Ok []
        with exn ->
          dialog_alert ~title:(slash ^ " failed")
            ~message:(Printexc.to_string exn) ();
          Ok []);
  }

(* /cxu-logo on|off|status|set TEXT|badge TEXT (user
   2026-12-26, words+badge 2027-01-01): home first-screen
   wordmark. on = OPENFAST (or the DIY text when set),
   off = opencode, set/diy TEXT = custom wordmark in the
   original glyph geometry, up to 12 glyphs A-Z 0-9 _ . !;
   space, '-' and '|' separate words (not counted), words
   render with a one-glyph gap and alternate muted/bold
   (e.g. set OPEN ULTRA, set codex-ultra). badge TEXT =
   small red script badge at top-right, up to 15 non-space
   chars (e.g. badge base on opencode); badge with no
   text hides it, badge default restores "fast". Quotes
   around TEXT are accepted. Persists cli.json "logo" +
   "logo_text" + "logo_badge"; core reads it live (mtime
   cache), so the home logo swaps without restart and
   first frame never waits on this plugin. *)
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
    let badge =
      match Json.find "logo_badge" cli with
      | Some (Json.String b) -> Some b
      | _ -> None
    in
    let badge_pos =
      match Json.find "logo_badge_pos" cli with
      | Some (Json.String pos) -> pos
      | _ -> "last"
    in
    (mode, text, badge, badge_pos)
  in
  (* badge: None = keep, Some None = remove (default fast),
     Some (Some b) = set ("" hides) *)
  let apply mode text badge badge_pos =
    let cli = read_cli () in
    let cli = Cxu_common.set_field "logo" (Json.String mode) cli in
    let cli =
      match text with
      | Some t -> Cxu_common.set_field "logo_text" (Json.String t) cli
      | None -> cli
    in
    let cli =
      match badge with
      | None -> cli
      | Some None -> Cxu_common.remove_field "logo_badge" cli
      | Some (Some b) ->
          Cxu_common.set_field "logo_badge" (Json.String b) cli
    in
    let cli =
      match badge_pos with
      | None -> cli
      | Some pos ->
          Cxu_common.set_field "logo_badge_pos" (Json.String pos) cli
    in
    Cxu_common.write_file ~perm:0o644 cli_path
      (Json.to_string_pretty cli ^ "\n")
  in
  let unquote text =
    let text = String.trim text in
    let n = String.length text in
    if
      n >= 2
      && ((text.[0] = '"' && text.[n - 1] = '"')
          || (text.[0] = '\'' && text.[n - 1] = '\''))
    then String.trim (String.sub text 1 (n - 2))
    else text
  in
  let is_separator c = c = ' ' || c = '-' || c = '|' in
  (* collapse separator runs to the first separator char,
     trim separator ends: "open  ultra" -> "OPEN ULTRA",
     "codex-ultra" stays "CODEX-ULTRA" *)
  let normalize text =
    let buf = Buffer.create (String.length text) in
    let pending = ref None in
    String.iter
      (fun c ->
        if is_separator c then begin
          if Buffer.length buf > 0 && !pending = None then
            pending := Some c
        end
        else begin
          (match !pending with
           | Some sep ->
               Buffer.add_char buf sep;
               pending := None
           | None -> ());
          Buffer.add_char buf c
        end)
      text;
    Buffer.contents buf
  in
  let valid text =
    let glyphs =
      String.fold_left
        (fun n c -> if is_separator c then n else n + 1)
        0 text
    in
    glyphs >= 1 && glyphs <= 12 && String.length text <= 24
    && String.for_all
         (fun c ->
           (c >= 'A' && c <= 'Z')
           || (c >= '0' && c <= '9')
           || c = '_' || c = '.' || c = '!' || is_separator c)
         text
  in
  let badge_valid text =
    let letters =
      String.fold_left (fun n c -> if c = ' ' then n else n + 1) 0 text
    in
    letters <= 15 && String.length text <= 20
    && String.for_all
         (fun c ->
           (c >= 'A' && c <= 'Z')
           || (c >= 'a' && c <= 'z')
           || (c >= '0' && c <= '9')
           || c = ' ' || c = '-' || c = '_' || c = '.' || c = '!')
         text
  in
  let usage =
    "usage: /cxu-logo on|off|status|set TEXT|badge TEXT      (set: up to 12 glyphs A-Z 0-9 _ . !, space or -      separates words, e.g. set OPEN ULTRA / set      codex-ultra; badge: small red script, up to 15      chars, e.g. badge base on opencode, badge alone      hides it, badge default = fast; badge-pos      last|middle|first|bottom, default last)"
  in
  let badge_note badge pos =
    (match badge with
     | None -> "badge fast"
     | Some "" -> "badge hidden"
     | Some b -> "badge '" ^ b ^ "'")
    ^ " at " ^ pos
  in
  {
    (default_tui_command ~key:"cxu-logo") with
    id = Some "cxu-logo";
    title = Some "cxu logo";
    description =
      Some
        "Home logo OPENFAST/DIY on|off|status|set TEXT|badge          TEXT (space/- separates words)";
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
              | _, Some text, _, _ ->
                  apply "custom" (Some text) None None;
                  Ok [ "logo: " ^ text ^ " (DIY, home first screen)" ]
              | _, None, _, _ ->
                  apply "openfast" None None None;
                  Ok [ "logo: OPENFAST (home first screen)" ])
          | "off" ->
              apply "opencode" None None None;
              Ok [ "logo: opencode (home first screen)" ]
          | "set" | "diy" ->
              let text =
                normalize (String.uppercase_ascii (unquote rest))
              in
              if text = "" then Error usage
              else if not (valid text) then
                Error
                  ("logo text must be up to 12 glyphs A-Z 0-9                     _ . ! with space or - between words, e.g.                     /cxu-logo set OPEN ULTRA or set                     codex-ultra (got '" ^ rest ^ "')")
              else begin
                apply "custom" (Some text) None None;
                Ok
                  [
                    "logo: " ^ text
                    ^ " (DIY, home first screen; /cxu-logo off                        to restore)";
                  ]
              end
          | "badge" ->
              let text = normalize (unquote rest) in
              if text = "" then begin
                let mode, _, _, _ = current () in
                apply mode None (Some (Some "")) None;
                Ok [ "logo badge hidden (/cxu-logo badge default                       to restore fast)" ]
              end
              else if String.lowercase_ascii text = "default" then begin
                let mode, _, _, _ = current () in
                apply mode None (Some None) None;
                Ok [ "logo badge: fast (default)" ]
              end
              else if not (badge_valid text) then
                Error
                  ("logo badge must be up to 15 chars A-Z a-z                     0-9 space - _ . !, e.g. /cxu-logo badge                     base on opencode (got '" ^ rest ^ "')")
              else begin
                let mode, _, _, _ = current () in
                apply mode None (Some (Some text)) None;
                Ok [ "logo badge: " ^ text ]
              end
          | "badge-pos" ->
              let pos = String.lowercase_ascii (unquote rest) in
              if
                List.mem pos [ "last"; "middle"; "first"; "bottom" ]
              then begin
                let mode, _, _, _ = current () in
                apply mode None None (Some pos);
                Ok
                  [
                    "logo badge position: " ^ pos
                    ^ (match pos with
                       | "last" -> " (top-right, over last letter)"
                       | "middle" -> " (top center)"
                       | "first" -> " (top-left, title start)"
                       | _ -> " (bottom row, at the end)");
                  ]
              end
              else
                Error
                  ("usage: /cxu-logo badge-pos                     last|middle|first|bottom (got '" ^ rest ^ "')")
          | "clear" ->
              apply "openfast" (Some "") None None;
              Ok [ "logo: OPENFAST (DIY text cleared)" ]
          | "" | "status" ->
              let mode, text, badge, badge_pos = current () in
              Ok
                [
                  (match (mode, text) with
                   | "custom", Some t ->
                       "logo: " ^ t
                       ^ " DIY on (/cxu-logo set TEXT to change,                           off to restore), " ^ badge_note badge badge_pos
                   | "openfast", _ ->
                       "logo: OPENFAST on (/cxu-logo set TEXT for                           DIY, off to restore), " ^ badge_note badge badge_pos
                   | _, Some t ->
                       "logo: opencode off (DIY " ^ t
                       ^ " saved; /cxu-logo on to use it), "
                       ^ badge_note badge badge_pos
                   | _, None ->
                       "logo: opencode off (/cxu-logo on for                           OPENFAST, set TEXT for DIY), "
                       ^ badge_note badge badge_pos);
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

(* /cxu-web on|off|status|url [port] (user 2026-12-28;
   2027-01-01 the command, front-end and back-end all live
   in this cxu package -- the old cxu-web package is a
   no-command shim so upgraded installs do not double
   register). on: state file + plugin web backend process
   + host serve, auto-open with token; off: state off,
   backend stopped, registration removed (route 404, zero
   presence). *)
let web_show_status () =
  dialog_alert ~title:"cxu-web status"
    ~message:(String.concat "\n" (Cxu_web_common.status_lines ()))
    ();
  Ok []

let web_turn_on port =
  let previous = Cxu_web_common.load () in
  let state =
    {
      Cxu_web_common.enabled = true;
      port;
      token = Some (Cxu_web_common.fresh_token ());
    }
  in
  match Cxu_web_common.save state with
  | Error message -> Error message
  | Ok () -> (
      match Cxu_web_common.ensure_serve port with
      | Error message ->
          ignore
            (Cxu_web_common.save
               { previous with Cxu_web_common.enabled = false });
          Cxu_web_common.stop_web ();
          dialog_toast ~title:"cxu-web" ~variant:"warning"
            "未开启：serve 启动失败，见提示修复后重试 (not on: serve failed, see details)";
          Error
            ("cxu-web NOT turned on: serve failed to start\n"
            ^ message
            ^ "\nfix the above, then /cxu-web on again")
      | Ok note ->
          let url = Cxu_web_common.url port in
          let opened = Cxu_web_common.open_browser url in
          let rec show () =
            match
              dialog_select ~title:"cxu-web"
                [
                  dialog_option
                    ~description:
                      (note
                      ^ if opened then
                          " · browser open attempted"
                        else " · click to open browser")
                    url;
                  dialog_option
                    ~description:"copy the full URL (with token)"
                    "Copy URL";
                ]
            with
            | Some 0 ->
                ignore (Cxu_web_common.open_browser url);
                show ()
            | Some 1 ->
                if Cxu_web_common.copy_to_clipboard url then
                  dialog_toast ~title:"cxu-web" "URL copied"
                else
                  dialog_toast ~title:"cxu-web" ~variant:"warning"
                    "no clipboard tool (wl-copy/xclip/pbcopy)";
                show ()
            | _ -> ()
          in
          show ();
          Ok [])

let web_command args =
  let args = String.trim args in
  let lower = String.lowercase_ascii args in
  let state = Cxu_web_common.load () in
  if lower = "" || lower = "status" then web_show_status ()
  else if lower = "url" then
    if not state.enabled then
      Error "cxu-web is off; turn on first: /cxu-web on"
    else
      match Cxu_web_common.ensure_serve state.port with
      | Ok _ -> Ok [ Cxu_web_common.url state.port ]
      | Error message ->
          Error
            ("serve is down and restart failed: " ^ message
            ^ "\nrecover: /cxu-web on (retry) or /cxu-web off")
  else if lower = "off" then
    match Cxu_web_common.save { state with enabled = false } with
    | Ok () ->
        Cxu_web_common.stop_web ();
        Ok [ "cxu-web: off (route 404, zero presence)" ]
    | Error message -> Error message
  else if lower = "on" then web_turn_on state.port
  else if
    String.length lower > 3 && String.sub lower 0 3 = "on "
  then
    match
      int_of_string_opt
        (String.trim (String.sub args 3 (String.length args - 3)))
    with
    | Some port when port > 0 && port < 65536 -> web_turn_on port
    | _ -> Error "usage: /cxu-web on [port]"
  else Error "usage: /cxu-web on [port]|off|status|url"

let web_command_entry () =
  {
    (default_tui_command ~key:"cxu-web") with
    id = Some "cxu-web";
    title = Some "cxu-web";
    description =
      Some "cxu web UI on ococ serve: on [port]|off|status|url";
    slash_name = Some "cxu-web";
    slash_arguments = true;
    run =
      (fun input ->
        try
          match input with
          | None | Some "" -> web_show_status ()
          | Some args -> web_command args
        with exn -> Error (Printexc.to_string exn));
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
  @ [ save_command_entry (); logo_command (); tips_command (); share_command_entry (); web_command_entry () ]
  @ relay_client_commands ()
  @ [ relay_setall_command (); relay_restart_command () ]
  @ split_context_menu ()

(* slot_render polls this per render (80-125ms while the
   host animates): cache the parsed list for 1s like the
   relay text below, a sidebar.json edit lands next tick *)
let sidebar_plugins_cache : (float * string list option) option ref =
  ref None

let sidebar_plugin_enabled name =
  let now = Unix.gettimeofday () in
  let listed =
    match !sidebar_plugins_cache with
    | Some (at, listed) when now -. at < 1. -> listed
    | _ ->
        let listed =
          try
            (* unified config resolution, same file the host
               and swarm read/write -- not a hardcoded
               $HOME/.config path (breaks on native Windows
               and custom XDG_CONFIG_HOME) *)
            let path =
              Filename.concat (Cxu_common.config_dir ())
                "sidebar.json"
            in
            if not (Sys.file_exists path) then None
            else
              let ic = open_in path in
              let text =
                Fun.protect ~finally:(fun () -> close_in ic) (fun () ->
                    really_input_string ic (in_channel_length ic))
              in
              match Json.parse text with
              | Ok (Json.Object fields) -> (
                  match List.assoc_opt "plugins" fields with
                  | Some (Json.Array items) ->
                      Some
                        (List.filter_map
                           (function Json.String n -> Some n | _ -> None)
                           items)
                  | _ -> None)
              | _ -> None
          with _ -> None
        in
        sidebar_plugins_cache := Some (now, listed);
        listed
  in
  match listed with None -> true | Some names -> List.mem name names

(* Relay sidebar section. slot_render can arrive every
   80ms while the host animates (200ms RPC timeout), and
   load_store reads+parses the whole cxu store (keys,
   models) with no cache -- cache the composed text for
   1s; panel edits show up on the next tick after that.
   Header keeps the literal "Relay": the host matches it
   for click-to-open and section ordering. *)
let relay_sidebar_cache : (float * (string * string * string) list) option ref =
  ref None

let sanitize_sidebar_text text =
  String.map
    (fun c -> if Char.code c < 0x20 || Char.code c = 0x7f then ' ' else c)
    text

let compute_relay_sidebar_text () =
  if not (sidebar_plugin_enabled "cxu-relay") then []
  else
    try
      let providers =
        Cxu_common.active_providers (Cxu_common.load_store ())
        |> List.filter (fun provider ->
               Cxu_common.provider_id provider <> "")
      in
      if providers = [] then []
      else
        let rows =
          List.filteri (fun i _ -> i < 6) providers
          |> List.map (fun provider ->
                 let groups =
                   match Cxu_common.get "groups" provider with
                   | Some (Json.Array items) -> List.length items
                   | _ -> 0
                 in
                 Printf.sprintf "  ● %s · %d %s"
                   (sanitize_sidebar_text
                      (Cxu_common.provider_id provider))
                   groups
                   (tr "cxu.sidebar.groups"
                      (if groups = 1 then "group" else "groups")))
          |> fun rows ->
          if List.length providers > 6 then
            rows
            @ [
                Printf.sprintf "  +%d more (/cxu-replay)"
                  (List.length providers - 6);
              ]
          else rows
        in
        [
          ( "append",
            "sidebar.content",
            String.concat "\n"
              (Printf.sprintf "\027[1mRelay\027[0m ▼  %d %s"
                 (List.length providers)
                 (tr "cxu.sidebar.relays"
                    (if List.length providers = 1 then "relay"
                     else "relays"))
               :: rows) );
        ]
    with _ -> []

let relay_sidebar_text () =
  let now = Unix.gettimeofday () in
  match !relay_sidebar_cache with
  | Some (at, texts) when now -. at < 1. -> texts
  | _ ->
      let texts = compute_relay_sidebar_text () in
      relay_sidebar_cache := Some (now, texts);
      texts

let () =
  (* live slot text + command descriptions: a language
     switch re-renders the sidebar slot and slash menu
     instead of freezing startup values *)
  set_slot_texts_provider (fun () ->
      relay_sidebar_text ()
      @ (if sidebar_plugin_enabled "cxu-lang" then
           [ ("append", "sidebar.content", Cxu_lang_common.slot_text ()) ]
         else [])
      @ [
        ( "append",
          "prompt.footer.indicator",
          Cxu_panels.access_indicator ()
          ^ (match Cxu_panels.save_indicator () with
             | "" -> ""
             | icon -> " " ^ icon) );
      ]);
  set_indicator_meta_provider (fun () ->
      let current = Cxu_panels.access_current () in
      let tier icon id name meaning =
        {
          icon;
          name;
          meaning;
          command = "/cxu-access";
          state = (if current = id then "on" else "off");
        }
      in
      [
        tier "🔒" "readonlyAsk" "access: readonly"
          "Permission preset: read-only, writes ask";
        tier "⌂" "workspaceAsk" "access: workspace"
          "Permission preset: workspace writes allowed, commands ask";
        tier "🔓" "fullAsk" "access: full"
          "Permission preset: full access, sensitive actions ask";
        tier "⚠" "dangerBypass" "access: bypass"
          "Permission preset: bypass approvals (safeguards remain)";
      ]
      @ [
          {
            icon = "$";
            name = "cxu save";
            meaning =
              "Save mode: compaction summaries can use a cheap \
               custom model ($), and the dialogue call limit \
               （对话次数上限 x/limit, per model) compacts in place \
               at limit-2, optionally rotating the upstream \
               session id （到达上限新开 session id); per session, \
               off by default";
            command = "/cxu-save";
            state =
              (match
                 ( Cxu_panels.save_current (),
                   Cxu_panels.save_limit_current () )
               with
               | Some model, Some limit ->
                   Printf.sprintf "on · %s · %d/%d%s" model
                     (Cxu_panels.save_count_current ()) limit
                     (if Cxu_panels.save_rotate_current () then
                        " · rotate"
                      else "")
               | Some model, None -> "on · " ^ model
               | None, Some limit ->
                   Printf.sprintf "limit %d/%d%s"
                     (Cxu_panels.save_count_current ()) limit
                     (if Cxu_panels.save_rotate_current () then
                        " · rotate"
                      else "")
               | None, None -> "off");
          };
        ]
      @ List.map
          (fun client ->
            let on =
              match Cxu_common.relay_client_state client.Cxu_common.rc_id with
              | Some entry ->
                  Cxu_common.get_bool "on" entry = Some true
              | None -> false
            in
            {
              icon = client.Cxu_common.rc_icon;
              name = "relay: " ^ client.Cxu_common.rc_label;
              meaning =
                "External CLI routed through the cxu relay gateway";
              command = "/cxu-relay-" ^ client.Cxu_common.rc_id ^ " on|off";
              state = (if on then "on" else "off");
            })
          Cxu_common.relay_clients
      @ [
          {
            icon = "⟳";
            name = "relay restart";
            meaning =
              "Restart cxu gateway and rebind on relays to the active group";
            command = "/cxu-relay-restart";
            state =
              (match Cxu_common.gateway_alive () with
               | Some _ -> "gateway running"
               | None -> "gateway off");
          };
          {
            icon = "🌐";
            name = "cxu-web";
            meaning = "cxu web front-end on ococ serve (/cxu-web)";
            command = "/cxu-web on|off|status|url";
            state =
              (if (Cxu_web_common.load ()).enabled then "on"
               else "off");
          };
        ]);
  set_commands_provider panel_commands;
  serve_tui
    {
      id = "cxu";
      commands = panel_commands ();
      toasts = [];
      slots = [ "append:sidebar.content"; "append:prompt.footer.indicator" ];
      slot_texts =
        relay_sidebar_text ()
        @ (if sidebar_plugin_enabled "cxu-lang" then
             [
               ( "append",
                 "sidebar.content",
                 Cxu_lang_common.slot_text () );
             ]
           else [])
        @ [
          ( "append",
            "prompt.footer.indicator",
            Cxu_panels.access_indicator ()
          ^ (match Cxu_panels.save_indicator () with
             | "" -> ""
             | icon -> " " ^ icon) );
        ];
      on_cleanup = (fun () -> ());
    }
