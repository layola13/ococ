(* savm-safe server part: hook only, no tools registered
   ever, so the model tool surface and prompt shape are
   identical with the plugin present or absent, on or off
   (free-model gateway safe). The execute.before hook
   re-reads the config (stat-cached) per call, so on/off
   and category checks apply immediately, no reload.

   This plugin never adds autostart/cron/systemd/registry
   or any resident mechanism and never phones home; it
   only answers hook calls in-process. *)
open Plugin_sdk

let execute_before_hook =
  {
    domain = "tool";
    name = "execute.before";
    provider_id = None;
    run =
      (fun event ->
        let cfg = Safe_common.load_config_cached () in
        if not cfg.enabled then Ok event
        else
          let tool =
            match Json.find "tool" event with
            | Some (Json.String name) -> name
            | _ -> ""
          in
          let input =
            Option.value (Json.find "input" event)
              ~default:(Json.Object [])
          in
          match Safe_common.check cfg ~tool ~input with
          | None -> Ok event
          | Some found ->
              Error (Safe_common.block_message found tool));
  }

let () =
  serve_server
    {
      (default_server ~id:"savm-safe") with
      needs_state = false;
      hooks = [ execute_before_hook ];
      tools = [];
    }
