(* Substitute stub for lib/compaction.ml, slice24.
   Extracted subset: buffer/settings (15-22), limit (184),
   estimate (236), entry (313; Compaction payload projected
   to its id string), trigger_reason (1697), split
   (1175-1180), plan (1710-1717) field shapes.
   estimate_prompt/plan bodies are scriptable harness
   doubles (defaults derive only from argument shapes);
   the real bodies are not under test in this slice. *)
type buffer = Percent of float | Tokens of int

type settings = {
  auto : bool;
  buffer : buffer option;
  keep : int;
  background : bool;
}

type limit = { context : int; input : int; output : int }
type estimate = { measured : int; estimated : int }
type entry = Message of Message.t | Compaction of string
type trigger_reason = Auto_trigger | Overflow_trigger | Manual_trigger

type split = { keep_id : string option; kept_text : string }

type plan =
  | Skipped
  | Proceed of {
      budget : int;
      split : split option;
      prompt : string;
      update : bool;
    }

let reason_name = function
  | Auto_trigger -> "auto_trigger"
  | Overflow_trigger -> "overflow_trigger"
  | Manual_trigger -> "manual_trigger"

let entries_name entries =
  String.concat ","
    (List.map
       (function
         | Message m -> "msg:" ^ m.Message.id | Compaction id -> "cmp:" ^ id)
       entries)

let estimate_script :
    (model:Message.model_ref -> entry list -> estimate) option ref =
  ref None

let plan_script :
    (settings:settings ->
    limit:limit ->
    model:Message.model_ref ->
    reason:trigger_reason ->
    estimate:estimate ->
    entry list ->
    plan)
    option ref =
  ref None

let estimate_prompt ?(system = []) ?(tools = []) ~(model : Message.model_ref) entries =
  ignore (system, tools);
  Message.log_add
    (Printf.sprintf "estimate_prompt model=%s/%s/%s entries=[%s]" model.id
       model.providerID
       (Option.value model.variant ~default:"-")
       (entries_name entries));
  match !estimate_script with
  | Some f -> f ~model entries
  | None -> { measured = List.length entries; estimated = 100 }

let plan ?(jobs = false) ~settings ~limit ~(model : Message.model_ref) ~reason ~estimate entries =
  ignore jobs;
  Message.log_add
    (Printf.sprintf
       "plan auto=%b keep=%d bg=%b buffer=%s limit=%d/%d/%d model=%s/%s \
        reason=%s estimate=%d+%d entries=[%s]"
       settings.auto settings.keep settings.background
       (match settings.buffer with
       | None -> "none"
       | Some (Percent p) -> Printf.sprintf "pct%g" p
       | Some (Tokens n) -> Printf.sprintf "tok%d" n)
       limit.context limit.input limit.output model.id model.providerID
       (reason_name reason) estimate.measured estimate.estimated
       (entries_name entries));
  match !plan_script with
  | Some f -> f ~settings ~limit ~model ~reason ~estimate entries
  | None -> Skipped
