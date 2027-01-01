(* cxu server part: no commands. The six panel names
   (/cxu-replay /cxu-git /cxu-explorer /cxu-theme /cxu-lang
   /cxu-splitview) are registered once, by the TUI part;
   registering them here too double-registered every panel
   in the host. Panels need the TUI dialog surface, so the
   server part only claims the plugin id. No hooks: cxu
   never touches the system prompt or tool surface.

   One startup job: if relays are synced but the loopback
   gateway died with the previous host, restart it (and
   re-sync the new port) in a background thread so cxu
   models work after a restart without opening a panel.
   Async: plugin load never blocks on it. *)
open Plugin_sdk

let () =
  ignore
    (Thread.create Cxu_common.ensure_gateway_on_startup ());
  (* cxu-web state left on: bring the plugin web backend
     up so a manually started serve has an upstream to
     proxy to; off stays zero presence. Async like the
     gateway restart. *)
  ignore (Thread.create Cxu_web_common.ensure_web_on_startup ());
  serve_server { (default_server ~id:"cxu") with needs_state = false }
