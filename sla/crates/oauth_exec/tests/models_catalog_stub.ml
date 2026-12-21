(* Models_catalog type face used by lib/provider_plugins.ml
   Attribution: provider_info + activation shapes verbatim
   from lib/models_catalog.ml (the catalog engine itself is
   not an oauth_exec dependency). *)

type activation = Auto | Enabled | Disabled

type provider_info = {
  id : string;
  canonical : string option;
  integration_id : string option;
  name : string;
  activation : activation;
  package : string;
  settings : Json.t option;
  headers : (string * string) list option;
  body : Json.t option;
  identity : string option;
}
