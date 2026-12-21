(* oracle_src agent.ml  *)
type mode = Subagent | Primary | All

let mode_to_string = function
  | Subagent -> "subagent"
  | Primary -> "primary"
  | All -> "all"

type instructions =
  | Text of string
  | Selected_unselected of { selected : string; unselected : string }

(* Provider.Request: settings/headers/body. Sampling fields such as
   temperature live in settings/body as provider options; there is no
   top-level temperature field on Agent.Info. *)

type request = {
  settings : Json.t;
  headers : (string * string) list;
  body : Json.t;
}

let empty_request =
  { settings = Json.Object []; headers = []; body = Json.Object [] }

type info = {
  id : string;
  name : string;
  model : Model_ref.t option;
  request : request;
  system : string option;
  instructions : instructions option;
  description : string option;
  mode : mode;
  hidden : bool;
  color : string option;
  steps : int option;
  permissions : Permission.ruleset;
}
