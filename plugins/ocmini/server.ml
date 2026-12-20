(* ocmini plugin server part: no server hooks; the waterfall
   frontend is a host frontend entered via the mode hook. *)
open Plugin_sdk
let () = serve_server (default_server ~id:"ocmini")
