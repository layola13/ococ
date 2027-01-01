(* Alias so plugin sources copied into the test tree
   (cxu web back-end: web_host/web_price/web_backend/
   web_api) resolve Json to the host library's Json with
   identical types, exactly as their plugin build copies
   lib/json.ml beside them. *)
include Ocaml_opencode_lib.Json
