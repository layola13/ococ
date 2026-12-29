(* Generic per-session upstream session id override hook
   (user 2026-12-29): a plugin (or a host feature such as
   the cxu save call limit) may replace the session id sent
   upstream -- identity headers, session affinity and
   prompt_cache_key -- while the UI session and conversation
   stay exactly the same. Providers that cap cumulative
   calls per model per session tally against this id, so
   rotating it after a compaction starts a fresh provider
   tally without opening a new UI session.

   Memory only, never persisted; clearing (or closing /
   deleting the session) returns requests to the real
   session id. This registry is the single core mechanism:
   the SDK set/clear/rotate reverse RPC and host-side
   features share it. *)

type t = {
  overrides : (string, string) Hashtbl.t;
  mutex : Mutex.t;
}

let create () = { overrides = Hashtbl.create 8; mutex = Mutex.create () }

let with_lock t run =
  Mutex.lock t.mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock t.mutex) run

let get t session_id =
  with_lock t (fun () -> Hashtbl.find_opt t.overrides session_id)

let set t ~session_id ~upstream_id =
  if session_id <> "" && upstream_id <> "" then
    with_lock t (fun () ->
        Hashtbl.replace t.overrides session_id upstream_id)

let clear t session_id =
  with_lock t (fun () -> Hashtbl.remove t.overrides session_id)

(* Mint a fresh upstream session id for [session_id] and
   return it. The id has the same shape as a real session
   id, so upstream shape checks see no difference. *)
let rotate t session_id =
  let upstream_id = Message.create_session_id () in
  set t ~session_id ~upstream_id;
  upstream_id
