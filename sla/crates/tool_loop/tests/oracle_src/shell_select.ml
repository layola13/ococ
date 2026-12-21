(* Narrow face of lib/shell_select.ml: the service record and
   resolve_service, scripted to the configured shell name. *)

type priority = Config | Compat

type t = { shell : string }

let create shell = { shell }

let resolve_service t priority =
  ignore priority;
  t.shell
