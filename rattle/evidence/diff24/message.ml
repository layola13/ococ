(* Substitute stub for lib/message.ml, slice24 runner_multistep.
   Extracted subset: model_ref (lib/message.ml:74) and error
   (105-110) verbatim field shapes; Message.t projected to
   {id;kind} (runner_multistep only passes it through
   Session_runner.Assistant_message / Compaction.Message).
   Harness addition: one shared call log so cross-module call
   order is observable; not part of the oracle module. *)
type model_ref = { id : string; providerID : string; variant : string option }

type error = {
  type_ : string;
  message : string;
  status : int option;
  retryAfterMs : int option;
}

type t = { id : string; kind : string }

let log : string list ref = ref []
let log_add s = log := !log @ [ s ]
let log_clear () = log := []
let log_take () =
  let entries = !log in
  log := [];
  entries
