(* Lite: /goal is not included. Types retained for wiring; execute
   fails explicitly, idle/context/event hooks are no-ops, stored
   goal state remains readable for display. *)
type storage = {
  get : string -> Json.t option;
  set : string -> Json.t -> unit;
  remove : string -> unit;
  scan : string -> (string * Json.t) list;
}

type prompt_input = {
  text : string;
  files : Json.t list;
  agents : Json.t list;
  skills : Json.t list;
  delivery : Session_runner.delivery;
}

type ops = {
  storage : storage;
  emit_changed : session_id:string -> Goal.state option -> unit;
  synthetic :
    session_id:string ->
    text:string ->
    description:string option ->
    metadata:(string * Message.json) list ->
    delivery:Session_runner.delivery ->
    unit;
  prompt :
    session_id:string ->
    input:prompt_input ->
    text:string ->
    metadata:(string * Message.json) list ->
    unit;
  generate : session_id:string -> prompt:string -> (string, string) result;
  compact : session_id:string -> unit;
  get_session : string -> Session.t option;
  update_title : session_id:string -> title:string -> unit;
  history : session_id:string -> Message.t list;
  now_ms : unit -> float;
  new_id : unit -> string;
  boot : string;
  arm_timer : session_id:string -> delay_ms:int -> (unit -> unit) -> unit;
  disarm_timer : session_id:string -> unit;
  has_timer : session_id:string -> bool;
  log_warning : string -> unit;
}

type t = { ops : ops }

let current : t option ref = ref None
let create ops = let t = { ops } in current := Some t; t
let clear_current t =
  match !current with Some current_t when current_t == t -> current := None | _ -> ()
let set_current t = current := Some t

let rpc_get t session_id =
  Option.bind (t.ops.storage.get (Goal.storage_key session_id)) Goal.state_of_json

type execution_event =
  [ `Deleted
  | `Step_started
  | `Step_ended
  | `Execution_started
  | `Execution_succeeded
  | `Execution_interrupted of string
  | `Execution_failed of string ]

let on_event _t ~session_id:_ _event = ()
let idle _t ~session_id:_ ~background:_ = ()
let context _t ~session_id:_ messages = messages
let sweep _t = ()

let execute_outcome _t ~session_id:_ _input =
  Error (Lite_stub.unavailable "/goal")

let execute t ~session_id input =
  Result.map (fun _ -> ()) (execute_outcome t ~session_id input)

let notify_deleted _session_id = ()

let execute_server_command ~session_id:_ ~name ~text:_ ~payload:_ =
  if name = Goal.command_name then
    Some (Error (Lite_stub.unavailable "/goal"))
  else None
