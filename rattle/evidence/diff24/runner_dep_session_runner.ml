(* Substitute stub for lib/session_runner.ml, slice24.
   Extracted subset: delivery (28), inbox_item (38-45),
   event (73-90), outcome (91-97) field shapes; create /
   admit / drain / interrupt / is_active / pending
   signatures as called from runner_multistep.ml (create's
   shell_select and provider/agent/tool types projected to
   strings; admit delivery default Steer and drain
   reach_queue default true verbatim).
   Bodies are scriptable harness doubles: create captures
   the on_event/ask callbacks so scenarios can drive runner
   events and permission asks; admit/drain/etc. log and
   consult script refs. *)
type delivery = Steer | Queue

type inbox_item = {
  id : string;
  session_id : string;
  text : string;
  mutable delivery : delivery;
  seq : int;
  time_created : int64;
}

type event =
  | Prompt_admitted of inbox_item
  | Prompt_promoted of inbox_item
  | Step_started of { session_id : string; step : int; attempt : int }
  | Retry_scheduled of {
      session_id : string;
      attempt : int;
      delay_ms : int;
      error : Message.error;
    }
  | Assistant_message of { session_id : string; message : Message.t }
  | Title_generated of { session_id : string; title : string }
  | Idle of {
      session_id : string;
      outcome : string;
      error : Message.error option;
    }

type outcome =
  | Succeeded
  | Failed of Message.error
  | Interrupted
  | Declined
  | Busy
  | No_work

type t = {
  id : int;
  on_event : event -> unit;
  ask : Permission.request -> Permission.reply * string option;
}

let next_id = ref 0
let last_created : t option ref = ref None

let admit_script :
    (session_id:string ->
    id:string option ->
    delivery:delivery ->
    string ->
    (inbox_item, string) result)
    option ref =
  ref None

let drain_script :
    (session_id:string -> reach_queue:bool -> (outcome, string) result)
    option ref =
  ref None

let interrupt_script : (string -> bool) option ref = ref None
let is_active_script : (string -> bool) option ref = ref None
let pending_script : (string -> inbox_item list) option ref = ref None

let delivery_name = function Steer -> "steer" | Queue -> "queue"

let create ~store ~agents ~cwd ~provider ?title_provider ?sleep_ms
    ?(on_event = fun _ -> ())
    ?(ask =
      fun _ -> (Permission.Reject, Some Permission.permission_rejected_feedback))
    ?formatter ?tool_output ?tool_hooks () =
  ignore (store, sleep_ms);
  incr next_id;
  Message.log_add
    (Printf.sprintf
       "runner_create id=%d agents=[%s] cwd=%s provider=%s title=%s \
        formatter=%s tool_output=%s tool_hooks=%s"
       !next_id (String.concat "," agents) cwd provider
       (Option.value title_provider ~default:"-")
       (Option.value formatter ~default:"-")
       (Option.value tool_output ~default:"-")
       (Option.value tool_hooks ~default:"-"));
  let runner = { id = !next_id; on_event; ask } in
  last_created := Some runner;
  runner

let admit runner ~session_id ?id ?(delivery = Steer) text =
  Message.log_add
    (Printf.sprintf "admit runner=%d session=%s id=%s delivery=%s text=%s"
       runner.id session_id
       (Option.value id ~default:"-")
       (delivery_name delivery) text);
  match !admit_script with
  | Some f -> f ~session_id ~id ~delivery text
  | None ->
      Ok
        {
          id = Option.value id ~default:"msg_auto";
          session_id;
          text;
          delivery;
          seq = 1;
          time_created = 42L;
        }

let drain runner ~session_id ?(reach_queue = true) () =
  Message.log_add
    (Printf.sprintf "drain runner=%d session=%s reach_queue=%b" runner.id
       session_id reach_queue);
  match !drain_script with
  | Some f -> f ~session_id ~reach_queue
  | None -> Ok Succeeded

let interrupt runner session_id =
  Message.log_add
    (Printf.sprintf "interrupt runner=%d session=%s" runner.id session_id);
  match !interrupt_script with Some f -> f session_id | None -> false

let is_active runner session_id =
  Message.log_add
    (Printf.sprintf "is_active runner=%d session=%s" runner.id session_id);
  match !is_active_script with Some f -> f session_id | None -> false

let pending runner session_id =
  Message.log_add
    (Printf.sprintf "pending runner=%d session=%s" runner.id session_id);
  match !pending_script with Some f -> f session_id | None -> []
