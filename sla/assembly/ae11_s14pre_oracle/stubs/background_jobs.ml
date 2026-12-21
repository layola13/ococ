(* AE11-S14-PRE oracle stub: Background_jobs job/status shapes
   from lib/background_jobs.ml at e5af7620; register builds an
   in-memory job, settle flips status. No shell/event side
   effects (oracle rows avoid depending on them). *)

type kind = Shell | Image | Video

type status = Running | Completed | Error_status | Cancelled

type job = {
  id : string;
  session_id : string;
  kind : kind;
  command : string option;
  path : string option;
  model : string option;
  persistent : bool;
  notification_id : string option;
  mutable status : status;
  mutable body : string;
  mutable quiet_cancelled : bool;
  mutable claimed : bool;
  started_at : float;
  mutable completed_at : float option;
  cancel : unit -> unit;
  poll : unit -> (status * string) option;
  notice_metadata : (string * Json.t) list ref;
}

let counter = ref 0

let register ~session_id ~kind ?command ?path ?model ?id ?notification_id
    ?(persistent = false) ?(cancel = fun () -> ()) ?(poll = fun () -> None)
    ?(notice_metadata = ref []) () =
  incr counter;
  {
    id = Option.value id ~default:("job_" ^ string_of_int !counter);
    session_id;
    kind;
    command;
    path;
    model;
    persistent;
    notification_id;
    status = Running;
    body = "";
    quiet_cancelled = false;
    claimed = false;
    started_at = 0.;
    completed_at = None;
    cancel;
    poll;
    notice_metadata;
  }

let settle job status body =
  if job.status = Running then begin
    job.status <- status;
    job.body <- body;
    job.completed_at <- Some 0.;
    true
  end
  else false
