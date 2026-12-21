(* Narrow face of lib/session_execution.ml: per-session
   interrupt registry, scripted by the oracle driver. *)

let interrupted_sessions : (string, unit) Hashtbl.t = Hashtbl.create 4

let mark_interrupted session_id =
  Hashtbl.replace interrupted_sessions session_id ()

let clear_interrupted () = Hashtbl.clear interrupted_sessions

let is_interrupted session_id = Hashtbl.mem interrupted_sessions session_id
