(* Lite: desktop notifications and attention sounds are not
   included. Config shape is retained so settings load unchanged;
   notify/play are explicit no-ops in this build. *)
type focus = Unknown | Focused | Blurred
type when_ = Always | When_focused | When_blurred
type sound_name = Default | Question | Permission | Error | Done | Subagent_done

type config = {
  notifications : bool;
  sound : bool;
  volume : float;
  sound_pack : string;
  sounds : (string * string) list;
}

let default_config =
  { notifications = false; sound = false; volume = 0.4; sound_pack = "opencode.default"; sounds = [] }

let config_of_json _json = default_config

type request = {
  title : string option;
  message : string;
  notification : (bool * when_) option;
  sound : (bool * when_ * string option * float option) option;
}

let request ?title ?notification ?sound message = { title; message; notification; sound }

type skip_reason =
  | Attention_disabled
  | Renderer_destroyed
  | Empty_message
  | Focus_unknown
  | Focused
  | Blurred

type result = {
  ok : bool;
  notification : bool;
  sound : bool;
  skipped : skip_reason option;
}

let notify ?disposed:_ ~config:(_ : config) ~(focus : focus) ~trigger:_ ~play:_ _request =
  ignore focus;
  { ok = false; notification = false; sound = false; skipped = Some Attention_disabled }

let trigger_notification ~message:_ ~title:_ = false
let play_sound ~config:_ _name _volume = false

type session_info = { title : string option; parent_id : string option }

type event =
  | Form_created of { id : string; session_id : string; title : string }
  | Form_replied of string
  | Form_cancelled of string
  | Permission_asked of { id : string; session_id : string }
  | Permission_replied of string
  | Execution_started of string
  | Execution_succeeded of string
  | Execution_interrupted of string
  | Execution_failed of { session_id : string; error_type : string; message : string }

type notifications_state = {
  errored : string list;
  terminal : string list;
  forms : string list;
  permissions : string list;
}

let notifications_empty = { errored = []; terminal = []; forms = []; permissions = [] }

type emission = { requests : request list; toast : (string * string * string) option }

let notifications_step state ~session_of:_ ~has_running_child:_ _event =
  (state, { requests = []; toast = None })
