(* cxu save call limit (user 2026-12-29): a provider caps
   cumulative calls per model per session (100 measured;
   switching model continues, in-place compaction continues,
   a fresh upstream session id resets the provider tally).
   This is the host-side per-session state: the limit switch
   and value, the rotate-upstream-id switch, per-model call
   counts, the rotated upstream id, and a failure block.
   Memory only -- never persisted; a new session (or restart)
   starts off with zero counts.

   Counting caliber: one count per chat step (each step is
   one provider call; retries of a step are not recounted),
   plus one per compaction summary call against the summary
   model. Title/probe/generate calls are not counted. The
   trigger fires at a turn boundary when the current model's
   count reaches limit-2, leaving room for the summary call
   itself plus one spare before the cap. *)

type state = {
  mutable limit : int option;
  (* 到达上限新开 session id: rotate the upstream session id
     after compaction (UI session/conversation unchanged).
     Default off: compact in place, same upstream id. *)
  mutable rotate : bool;
  counts : (string, int) Hashtbl.t;
  (* The rotated upstream session id itself lives in the
     generic Upstream_session registry, not here. *)
  (* A failed limit compaction blocks re-triggering (no
     summary-call burn every turn) until a setting changes. *)
  mutable blocked : bool;
}

let default_limit = 80

let create () =
  {
    limit = None;
    rotate = false;
    counts = Hashtbl.create 4;
    blocked = false;
  }

let threshold limit = limit - 2

let valid_limit n = n >= 3 && n <= 10000

let model_key provider_id model_id = provider_id ^ "/" ^ model_id

let count_of state key = Option.value (Hashtbl.find_opt state.counts key) ~default:0

let incr state key =
  Hashtbl.replace state.counts key (count_of state key + 1)

let due state key =
  match state.limit with
  | Some limit -> (not state.blocked) && count_of state key >= threshold limit
  | None -> false

let reset_model state key = Hashtbl.remove state.counts key

let reset_all state = Hashtbl.clear state.counts
