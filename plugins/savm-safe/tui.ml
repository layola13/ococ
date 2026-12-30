(* savm-safe tui part: /savm-safe on|off|status and
   /savm-safe-config checkbox panel. Categories are NOT
   checked by default, except persistence/autostart/
   trojan (highest priority, checked by default, can be
   unchecked). Info-bar shield icon while on. *)
open Plugin_sdk

let opt ?description ?category ?(disabled = false) title =
  dialog_option ?description ?category ~disabled title

(* Multi-line status via dialog_alert: each Ok line becomes
   its own host toast, so only the last line was visible
   (pty scan 2026-12-26). *)
let show_status lines =
  dialog_alert ~title:"savm-safe status"
    ~message:(String.concat "\n" lines) ();
  Ok []

let savm_safe_command args =
  let cfg = Safe_common.load_config () in
  match String.trim (String.lowercase_ascii args) with
  | "" | "status" -> show_status (Safe_common.status_lines cfg)
  | "on" -> (
      match Safe_common.save_config { cfg with enabled = true } with
      | Error message ->
          dialog_toast ~title:"savm-safe" ~variant:"warning"
            "未开启：保存失败，见提示 (not on: save failed)";
          Error message
      | Ok () ->
          show_status
            (Safe_common.status_lines { cfg with enabled = true }
            @ [
                "checked categories block immediately; \
                 manage them in /savm-safe-config";
              ]))
  | "off" -> (
      match Safe_common.save_config { cfg with enabled = false } with
      | Error message -> Error message
      | Ok () -> Ok [ "savm-safe: off (applies immediately)" ])
  | other ->
      Error ("usage: /savm-safe on|off|status (got '" ^ other ^ "')")

let savm_safe_config_panel () =
  let rec loop ?current () =
    let cfg = Safe_common.load_config () in
    let platform =
      Safe_common.platform_name (Safe_common.platform ())
    in
    let master =
      ( (if cfg.enabled then "[x] " else "[ ] ")
        ^ "savm-safe master switch",
        "platform: " ^ platform
        ^ " -- current-platform rules apply; off = zero impact" )
    in
    let category_rows =
      List.map
        (fun (c : Safe_common.category) ->
          ( (if Safe_common.is_checked cfg c.id then "[x] " else "[ ] ")
            ^ c.title,
            c.detail ))
        Safe_common.categories
    in
    let rows =
      master :: category_rows
      @ [ ("Status", Safe_common.config_path ()); ("Back", "") ]
    in
    match
      dialog_select ?current
        ~title:("savm-safe config (" ^ platform ^ ")")
        (List.map (fun (title, desc) -> opt ~description:desc title) rows)
    with
    | None -> Ok []
    | Some index ->
        let save cfg =
          (match Safe_common.save_config cfg with
           | Ok () -> dialog_toast "saved (applies immediately)"
           | Error message ->
               dialog_alert ~title:"savm-safe-config" ~message ());
          loop ~current:index ()
        in
        if index = 0 then save { cfg with enabled = not cfg.enabled }
        else if index <= List.length Safe_common.categories then
          let category =
            List.nth Safe_common.categories (index - 1)
          in
          let checked =
            List.map
              (fun (id, value) ->
                if id = category.id then (id, not value)
                else (id, value))
              cfg.checked
          in
          save { cfg with checked }
        else if index = List.length Safe_common.categories + 1 then begin
          dialog_alert ~title:"savm-safe status"
            ~message:
              (String.concat "\n" (Safe_common.status_lines cfg))
            ();
          loop ~current:index ()
        end
        else Ok []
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

(* shield icon only while on, like memory/savmtool *)
let indicator_slot_texts () =
  if (Safe_common.load_config_cached ()).enabled then
    [ ("append", "prompt.footer.indicator", "🛡") ]
  else []

let () =
  set_slot_texts_provider indicator_slot_texts;
  set_indicator_meta_provider (fun () ->
      [
        {
          icon = "🛡";
          name = "savm-safe";
          meaning = "Dangerous-operation guard is on";
          command = "/savm-safe on|off|status";
          state =
            (if (Safe_common.load_config_cached ()).enabled then "on"
             else "off");
        };
      ]);
  serve_tui
    {
      id = "savm-safe";
      commands =
        [
          command_args ~slash:"savm-safe" ~title:"savm-safe"
            ~description:"Dangerous-operation guard: on|off|status"
            savm_safe_command;
          command_panel ~slash:"savm-safe-config"
            ~title:"savm-safe config"
            ~description:"Prohibition category checkboxes"
            savm_safe_config_panel;
        ];
      toasts = [];
      slots = [ "append:prompt.footer.indicator" ];
      slot_texts = indicator_slot_texts ();
      on_cleanup = (fun () -> ());
    }
