(* Face for Server_media: attach_db records calls on default_state
   for the Stage A differential. *)

type state = { mutable attach_calls : int; mutable last_db : int }

let default_state = { attach_calls = 0; last_db = -1 }

let attach_db state db =
  state.attach_calls <- state.attach_calls + 1;
  state.last_db <- db.Sqlite_store.token
