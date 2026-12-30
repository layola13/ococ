(* cxu-savmtool tui part: independent plugin (split from
   cxu by user decision 2026-12-25; cxu itself keeps its
   six commands untouched). Two commands:
   /cxu-savmtool on|off|status and /cxu-savmtool-config. *)
open Plugin_sdk

let opt ?description ?category ?(disabled = false) title =
  dialog_option ?description ?category ~disabled title

(* ---------- /cxu-savmtool + /cxu-savmtool-config ----------
   SA-VM tool replacement (vm.tools.* semantics): switches
   default off, native tools stay open; enabling a category
   replaces it with sa_vm_run sandbox actions. The server
   part registers sa_vm_run only when enabled at plugin
   load, so turning ON applies after plugin reload/restart
   (prompt shape unchanged while off); turning OFF applies
   immediately via the execute.before hook config check. *)

let savmtool_reload_note =
  "sa_vm_run registers on plugin reload: toggle \
   cxu-savmtool in /plugins or restart opencode for ON to \
   take effect. OFF stops blocking/executing immediately; \
   the registered tool leaves the tool surface on reload."

(* Multi-line status via dialog_alert: each Ok line becomes
   its own host toast, so only the last line (engine-missing
   warning / reload note) was visible and on/off state was
   not (pty scan 2026-12-26). *)
let show_lines title lines =
  dialog_alert ~title ~message:(String.concat "\n" lines) ();
  Ok []

let savmtool_command args =
  let cfg = Savm_config.load_config () in
  match String.trim (String.lowercase_ascii args) with
  | "" | "status" ->
      show_lines "cxu-savmtool status"
        (Savm_config.status_lines cfg)
  | "on" -> (
      match Savm_config.save_config { cfg with enabled = true } with
      | Error message ->
          dialog_toast ~title:"cxu-savmtool" ~variant:"warning"
            "未开启：保存失败，见提示 (not on: save failed)";
          Error message
      | Ok () ->
      let on_off b = if b then "on" else "off" in
      show_lines "cxu-savmtool"
        [
          "cxu-savmtool: on (saved to "
          ^ Savm_config.config_path () ^ ")";
          Printf.sprintf
            "replace switches: read=%s write=%s patch=%s exec=%s%s"
            (on_off cfg.replace_read) (on_off cfg.replace_write)
            (on_off cfg.replace_apply_patch) (on_off cfg.replace_exec)
            (if
               cfg.replace_read || cfg.replace_write
               || cfg.replace_apply_patch || cfg.replace_exec
             then ""
             else
               " (all off: sa_vm_run is added, native tools stay \
                open; set categories in /cxu-savmtool-config)");
          savmtool_reload_note;
        ])
  | "off" -> (
      match Savm_config.save_config { cfg with enabled = false } with
      | Error message -> Error message
      | Ok () ->
          Ok
            [ "cxu-savmtool: off (native tools open, applies immediately)" ])
  | other ->
      Error
        ("usage: /cxu-savmtool on|off|status (got '" ^ other ^ "')")

let savmtool_config_panel () =
  (* functional switches only; security/policy fields keep
     their config shape but are not edited/enforced yet *)
  let rec loop ?current () =
    let cfg = Savm_config.load_config () in
    let on_off b = if b then "on" else "off" in
    let rows =
      [
        ( "Master enabled: " ^ on_off cfg.enabled,
          "All switches off by default (native tools stay open)" );
        ( "Replace read tools: " ^ on_off cfg.replace_read,
          "Force SA-VM reads (vm-read)" );
        ( "Replace write tools: " ^ on_off cfg.replace_write,
          "Force SA-VM writes (vm-write)" );
        ( "Replace apply_patch: " ^ on_off cfg.replace_apply_patch,
          "Force SA-VM diff patch engine" );
        ( "Replace exec/shell: " ^ on_off cfg.replace_exec,
          "Block host shell; computation via sa_vm_run" );
        ( "timeoutMs: " ^ string_of_int cfg.timeout_ms,
          "run_host/http/git timeout budget" );
        ("Status", Savm_config.config_path ());
        ("Back", "");
      ]
    in
    match
      dialog_select ?current
        ~title:("cxu SA-VM tool config")
        (List.map (fun (title, desc) -> opt ~description:desc title) rows)
    with
    | None -> Ok []
    | Some index -> (
        let save cfg =
          (match Savm_config.save_config cfg with
           | Ok () ->
               dialog_toast
                 "saved; category switches apply to a running server \
                  immediately, sa_vm_run registration needs reload"
           | Error message ->
               dialog_alert ~title:"cxu-savmtool-config"
                 ~message ());
          loop ~current:index ()
        in
        match index with
        | 0 ->
            let cfg = { cfg with enabled = not cfg.enabled } in
            (match Savm_config.save_config cfg with
             | Ok () ->
                 dialog_toast
                   (if cfg.enabled then
                      "cxu-savmtool on. " ^ savmtool_reload_note
                    else "cxu-savmtool off (applies immediately)")
             | Error message ->
                 dialog_alert ~title:"cxu-savmtool-config"
                   ~message ());
            loop ~current:index ()
        | 1 -> save { cfg with replace_read = not cfg.replace_read }
        | 2 -> save { cfg with replace_write = not cfg.replace_write }
        | 3 ->
            save
              { cfg with replace_apply_patch = not cfg.replace_apply_patch }
        | 4 -> save { cfg with replace_exec = not cfg.replace_exec }
        | 5 -> (
            match
              dialog_prompt ~title:"timeoutMs"
                ~value:(string_of_int cfg.timeout_ms) ()
            with
            | None -> loop ~current:index ()
            | Some text -> (
                match int_of_string_opt (String.trim text) with
                | Some ms when ms > 0 && ms <= 3600000 ->
                      save { cfg with timeout_ms = ms }
                | _ ->
                    dialog_alert ~title:"cxu-savmtool-config"
                      ~message:"timeoutMs must be an integer in 1..3600000" ();
                    loop ~current:index ()))
        | 6 ->
            dialog_alert ~title:"cxu-savmtool status"
              ~message:
                (String.concat "\n" (Savm_config.status_lines cfg))
              ();
            loop ~current:index ()
        | _ -> Ok [])
  in
  loop ()


let command_args ~slash ~title ~description run =
  {
    (default_tui_command ~key:slash) with
    id = Some slash;
    title = Some title;
    description = Some description;
    slash_name = Some slash;
    slash_arguments = true;
    run =
      (fun input ->
        try run (Option.value input ~default:"")
        with exn -> Error (Printexc.to_string exn));
  }

let command_panel ~slash ~title ~description run =
  {
    (default_tui_command ~key:slash) with
    id = Some slash;
    title = Some title;
    description = Some description;
    slash_name = Some slash;
    slash_arguments = false;
    run =
      (fun _ ->
        try run ()
        with exn ->
          dialog_alert ~title:(title ^ " failed")
            ~message:(Printexc.to_string exn) ();
          Ok []);
  }

(* Info-bar indicator (user 2026-12-25, like /memory):
   icon only, no text. While savmtool is on, the composer
   info bar carries 🛠 via the prompt.footer.indicator slot;
   off shows nothing (presence = on). Computed fresh from
   the stat-cached config on every slot poll, so on/off,
   the config panel master toggle and a restart all agree
   with /cxu-savmtool status without extra wiring. *)
let indicator_slot_texts () =
  if (Savm_config.load_config_cached ()).enabled then
    [ ("append", "prompt.footer.indicator", "🛠") ]
  else []

let () =
  set_slot_texts_provider indicator_slot_texts;
  set_indicator_meta_provider (fun () ->
      [
        {
          icon = "🛠";
          name = "savmtool";
          meaning = "SA-VM tool replacement is on";
          command = "/cxu-savmtool on|off|status";
          state =
            (if (Savm_config.load_config_cached ()).enabled then "on"
             else "off");
        };
      ]);
  serve_tui
    {
      id = "cxu-savmtool";
      commands =
        [
          command_args ~slash:"cxu-savmtool" ~title:"cxu savmtool"
            ~description:"SA-VM tool replacement: on|off|status"
            savmtool_command;
          command_panel ~slash:"cxu-savmtool-config"
            ~title:"cxu savmtool config"
            ~description:"SA-VM tool config panel"
            savmtool_config_panel;
        ];
      toasts = [];
      slots = [ "append:prompt.footer.indicator" ];
      slot_texts = indicator_slot_texts ();
      on_cleanup = (fun () -> ());
    }
