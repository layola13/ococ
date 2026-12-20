(* split-view server part: no server hooks; present so plugin
   discovery/inventory sees a complete plugin directory. All
   behavior is in the tui part. *)

open Plugin_sdk

let () = serve_server (default_server ~id:"split-view")
