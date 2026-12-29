(* cxu-web server part: no tools, no hooks. The web surface
   rides the ococ serve backend (/api/* plus /cxu-web route);
   this part exists so the package shape matches the other
   official plugins and the host lists it. Prompt/tool
   surface unchanged with the plugin present or absent. *)
open Plugin_sdk

let () =
  serve_server
    { (default_server ~id:"cxu-web") with
      needs_state = false;
      hooks = [];
      tools = [] }
