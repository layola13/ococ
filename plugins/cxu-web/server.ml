(* cxu-web compatibility shim server part: no tools, no
   hooks, no commands. The web front-end, back-end and
   /cxu-web command live in the cxu plugin package (user
   2027-01-01); this package only overwrites pre-move
   installs. *)
open Plugin_sdk

let () =
  serve_server
    { (default_server ~id:"cxu-web") with
      needs_state = false;
      hooks = [];
      tools = [] }
