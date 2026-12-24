(* cxu server part: no commands. The six panel names
   (/cxu-replay /cxu-git /cxu-explorer /cxu-theme /cxu-lang
   /cxu-splitview) are registered once, by the TUI part;
   registering them here too double-registered every panel
   in the host. Panels need the TUI dialog surface, so the
   server part only claims the plugin id. No hooks: cxu
   never touches the system prompt or tool surface. *)
open Plugin_sdk

let () = serve_server (default_server ~id:"cxu")
