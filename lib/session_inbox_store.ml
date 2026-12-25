(* Pending inbox rows (session_inbox), duck-db phase 12.

   Dispatches on the shared [--db duck|sqlite] backend like
   permission/event_sequence: explicit sqlite SQL unchanged,
   [--db duck] stores rows in the shared duck file.  FK to
   session_v2 ON DELETE CASCADE is not enforced on the duck
   path; remove_session deletes duck rows explicitly.  The
   automation rewake join (server_gap) reads the duck rows
   since phase 19.  Phase 112: every duck call below goes
   through the classified twins (phase 102), never the
   plain swallowing forms -- a corrupt inbox must not read
   as "no pending rows" (attach_db would load nothing and
   reset next_seq) nor let insert_ignore blind-insert a
   duplicate id / (session_id, enqueued_seq) pair.  Read
   shapes (list) are kept, failures log to stderr; unit
   writes keep their dropped-message wording verbatim. *)

type row = Duck_db.session_inbox_row

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "session_inbox" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

(* unit writes keep their historical dropped-message
   wording; a classified refusal persists nothing *)
let write (db : Sqlite_store.t) label op =
  with_duck db (fun state ->
      if state.broken = None then
        match op state.duck with
        | Ok _ -> Duck_backend.persist "session_inbox" state
        | Error e ->
            Printf.eprintf "session_inbox duck backend: %s dropped: %s\n%!"
              label e.Duck_db.message)

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_session_classified duck id =
  match Duck_db.session_v2_exists_classified duck id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified "session_inbox" "session_id"
        "session_v2"
  | Error _ as e -> e

let list_all (db : Sqlite_store.t) =
  with_duck db (fun state ->
      if state.broken <> None then []
      else
        match Duck_db.session_inbox_list_classified state.duck with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "session_inbox duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

let insert_ignore (db : Sqlite_store.t) row =
  write db "insert" (fun duck ->
      Result.bind
        (fk_session_classified duck row.Duck_db.si_session_id)
        (fun () ->
          Duck_db.session_inbox_insert_ignore_classified duck row))

let delete (db : Sqlite_store.t) id =
  write db "delete" (fun duck -> Duck_db.session_inbox_delete_classified duck id)

let set_delivery (db : Sqlite_store.t) id delivery =
  write db "delivery" (fun duck ->
      Duck_db.session_inbox_set_delivery_classified duck id delivery)

let set_wake (db : Sqlite_store.t) ~session_id ~id =
  write db "wake" (fun duck ->
      Duck_db.session_inbox_set_wake_classified duck ~session_id ~id)
