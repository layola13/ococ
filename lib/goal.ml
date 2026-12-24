(* Lite: the /goal plugin is not included. Stored goal state shape
   is retained so existing sessions load; creating/resuming a goal
   fails explicitly in Goal_wire. *)

let max_objective = 4_000
let max_rounds = 50
let max_stalls = 3
let wait_limit_minutes = 30
let wait_limit_ms = wait_limit_minutes * 60 * 1000
let plugin_id = "opencode.goal"
let command_name = "goal"
let command_description =
  "keep working until an objective is met [pause|resume|clear]"
let usage = "Usage: /goal <objective> | pause | resume | clear"
let storage_prefix = "session:"
let storage_key session_id = storage_prefix ^ session_id

type status = Active | Paused | Complete

let status_to_string = function
  | Active -> "active"
  | Paused -> "paused"
  | Complete -> "complete"

let status_of_string = function
  | "active" -> Some Active
  | "paused" -> Some Paused
  | "complete" -> Some Complete
  | _ -> None

type state = {
  id : string;
  objective : string;
  status : status;
  reason : string option;
  rounds : int;
  max_rounds : int;
  stalls : int option;
  boot : string;
  updated_at : float;
}

let state_to_json s =
  Json.Object
    ([
       ("id", Json.String s.id);
       ("objective", Json.String s.objective);
       ("status", Json.String (status_to_string s.status));
     ]
    @ (match s.reason with
       | Some r -> [ ("reason", Json.String r) ]
       | None -> [])
    @ [
        ("rounds", Json.Number (string_of_int s.rounds));
        ("maxRounds", Json.Number (string_of_int s.max_rounds));
      ]
    @ (match s.stalls with
       | Some n -> [ ("stalls", Json.Number (string_of_int n)) ]
       | None -> [])
    @ [
        ("boot", Json.String s.boot);
        ("updatedAt", Json.Number (Printf.sprintf "%.0f" s.updated_at));
      ])

let state_of_json json =
  let str k = Option.bind (Json.find k json) Json.as_string in
  let num k = Option.bind (Json.find k json) Json.as_float in
  let int k = Option.bind (Json.find k json) Json.as_int in
  match
    ( str "id", str "objective",
      Option.bind (str "status") status_of_string,
      int "rounds", int "maxRounds", str "boot", num "updatedAt" )
  with
  | Some id, Some objective, Some status, Some rounds, Some max_rounds,
    Some boot, Some updated_at ->
      Some
        {
          id;
          objective;
          status;
          reason = str "reason";
          rounds;
          max_rounds;
          stalls = int "stalls";
          boot;
          updated_at;
        }
  | _ -> None


type background_kind = Subagent | Image | Video | Codemode | Shell
type background = { kind : background_kind; session_id : string; command : string }
