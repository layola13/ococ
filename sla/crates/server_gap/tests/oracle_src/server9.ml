(* Face for Server9: follow record and race_guard verbatim from
   lib/server9.ml; Stage A uses make_guard only. *)

let retry_after_ms = 30_000

type follow_event = { ev_type : string; ev_data : Json.t; ev_seq : int }

type follow = {
  mutable unchecked : string list;
  mutable retry_at : int;
  mutable seq : int option;
  pending : follow_event Queue.t;
  mutable draining : bool;
  queue_mutex : Mutex.t;
  queue_cond : Condition.t;
}

let make_follow () =
  {
    unchecked = [];
    retry_at = 0;
    seq = None;
    pending = Queue.create ();
    draining = false;
    queue_mutex = Mutex.create ();
    queue_cond = Condition.create ();
  }

(* Enqueue; returns true when the caller must start the drain
   worker (original: push, fork drain unless already draining). *)
let follow_enqueue follow event =
  Mutex.lock follow.queue_mutex;
  Queue.add event follow.pending;
  let start = not follow.draining in
  if start then follow.draining <- true;
  Mutex.unlock follow.queue_mutex;
  start

(* Worker step: next event, or None with draining cleared. *)
let follow_dequeue follow =
  Mutex.lock follow.queue_mutex;
  let event =
    if Queue.is_empty follow.pending then begin
      follow.draining <- false;
      Condition.broadcast follow.queue_cond;
      None
    end
    else Some (Queue.take follow.pending)
  in
  Mutex.unlock follow.queue_mutex;
  event

let follow_pending_length follow =
  Mutex.lock follow.queue_mutex;
  let n = Queue.length follow.pending in
  Mutex.unlock follow.queue_mutex;
  n

let follow_peek follow =
  Mutex.lock follow.queue_mutex;
  let event =
    if Queue.is_empty follow.pending then None
    else Some (Queue.peek follow.pending)
  in
  Mutex.unlock follow.queue_mutex;
  event

(* Drop the head only if it is still [event] (sync reader). *)
let follow_drop_head follow event =
  Mutex.lock follow.queue_mutex;
  (if
     (not (Queue.is_empty follow.pending))
     && Queue.peek follow.pending == event
   then ignore (Queue.take follow.pending));
  Condition.broadcast follow.queue_cond;
  Mutex.unlock follow.queue_mutex

let follow_clear follow =
  Mutex.lock follow.queue_mutex;
  Queue.clear follow.pending;
  Condition.broadcast follow.queue_cond;
  Mutex.unlock follow.queue_mutex

(* Wait until the queue is empty and no worker is draining. *)
let follow_wait_idle follow =
  Mutex.lock follow.queue_mutex;
  while follow.draining || not (Queue.is_empty follow.pending) do
    Condition.wait follow.queue_cond follow.queue_mutex
  done;
  Mutex.unlock follow.queue_mutex

(* backOff: environment answering + unchecked remain -> retry
   after RETRY_AFTER; cold environment -> retry right away. *)
let back_off follow ~environment_ready ~unchecked_count ~now_ms =
  if environment_ready && unchecked_count > 0 then
    follow.retry_at <- now_ms + retry_after_ms

let retry_due follow ~now_ms =
  follow.unchecked <> [] && now_ms >= follow.retry_at

let reindex_result follow ~message_ids ~unchecked =
  List.iter
    (fun id ->
      if List.mem id unchecked then begin
        if not (List.mem id follow.unchecked) then
          follow.unchecked <- id :: follow.unchecked
      end
      else follow.unchecked <- List.filter (fun x -> x <> id) follow.unchecked)
    message_ids

(* catchUp current check *)
let catch_up_needed follow ~latest =
  match follow.seq with
  | Some seq when seq >= latest -> follow.unchecked <> []
  | _ -> true

let follow_seq follow = follow.seq
let set_follow_seq follow seq = follow.seq <- Some seq
let unchecked_ids follow = follow.unchecked

(* automation race: demote during in-flight run must not start
   new runs; tick generation guard. *)

type race_guard = { mutable generation : int; mutable leading : bool }

let make_guard () = { generation = 0; leading = false }
let promote g = g.leading <- true; g.generation <- g.generation + 1; g.generation
let demote g = g.leading <- false; g.generation <- g.generation + 1
let may_run g gen = g.leading && gen = g.generation
let guard_generation g = g.generation
let guard_leading g = g.leading
