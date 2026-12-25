(* Instruction entry/state/blob rows, duck-db phases 12-13.

   Dispatches on the shared [--db duck|sqlite] backend like
   permission/event_sequence: explicit sqlite SQL unchanged,
   [--db duck] stores instruction_entry, instruction_state and
   (phase 13) instruction_blob rows in the shared duck file, so
   a duck instruction_state row now dereferences through duck
   blobs (the phase-12 cross-backend gap is closed; blobs
   written to sqlite before the switch are not migrated and
   miss on the duck path).  FK to session_v2 is enforced on
   insert since phase 20 (fk_session below), so callers must
   persist the session row first -- the live catalog path does
   so via Store_wiring.ensure_session_row (phase 72); this
   module is the row-level dispatch for tests/other callers
   and cannot ensure the parent from a bare session_id.
   remove_session deletes
   duck entry/state rows explicitly.  instruction_blob has no
   FK and no session scope (content-addressed, shared), so
   remove_session never deletes blobs, same as sqlite.
   Phase 111: every duck call below goes through the
   classified twins (phases 90/96), never the plain
   swallowing forms -- a corrupt entry table must not read
   as "no instructions" in the fork copy (it copied 0 and
   reported Ok), nor let upsert / state save / blob put
   insert a duplicate row.  Read shapes (option/list) are
   kept, failures log to stderr; write shapes keep their
   result/unit form with the verbatim message. *)

type entry_row = Duck_db.instruction_entry_row
type state_row = Duck_db.instruction_state_row

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "instruction" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

(* read shapes are kept (option/list); a classified
   failure is no longer silent *)
let duck_read_classified (db : Sqlite_store.t) label f default =
  with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf
              "instruction duck backend: %s failed: %s\n%!" label
              e.Duck_db.message;
            default)

(* unit writes keep their historical dropped-message
   wording; a classified refusal persists nothing *)
let duck_unit_classified (db : Sqlite_store.t) label f =
  with_duck db (fun state ->
      if state.broken = None then
        match f state.duck with
        | Ok () -> Duck_backend.persist "instruction" state
        | Error e ->
            Printf.eprintf
              "instruction duck backend: %s dropped: %s\n%!" label
              e.Duck_db.message)

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_session_classified duck table id =
  match Duck_db.session_v2_exists_classified duck id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified table "session_id" "session_v2"
  | Error _ as e -> e

let entries (db : Sqlite_store.t) session_id =
  Ok
    (duck_read_classified db "entries"
       (fun duck ->
         Duck_db.instruction_entry_list_classified duck session_id)
       [])

let entry_put (db : Sqlite_store.t) session_id key value =
  let now = Sqlite_store.now_ms () in
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        let row =
          { Duck_db.ie_session_id = session_id; ie_key = key;
            ie_value = value; ie_removed = value = None;
            ie_created = now; ie_updated = now }
        in
        match
          Result.bind
            (fk_session_classified state.duck "instruction_entry"
               session_id)
            (fun () ->
              Duck_db.instruction_entry_upsert_classified state.duck
                row)
        with
        | Ok () ->
            Duck_backend.persist "instruction" state;
            Ok ()
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let entries_copy (db : Sqlite_store.t) ~parent_id ~child_id =
  let now = Sqlite_store.now_ms () in
  (* preflight the whole entry table: the keyed parent
     list can succeed via the index while another chunk
     is corrupt, and a partial copy must not report Ok *)
  duck_unit_classified db "fork copy" (fun duck ->
      Result.bind
        (Result.map ignore
           (Duck_db.instruction_entry_all_classified duck))
        (fun () ->
          Result.bind
            (fk_session_classified duck "instruction_entry" child_id)
            (fun () ->
              Duck_db.instruction_entry_copy_session_classified duck
                ~parent_id ~child_id ~now_ms:now)))

let state_get (db : Sqlite_store.t) session_id =
  duck_read_classified db "state_get"
    (fun duck ->
      Duck_db.instruction_state_get_classified duck session_id)
    None

let state_save_current (db : Sqlite_store.t) session_id current =
  duck_unit_classified db "state save" (fun duck ->
      Result.bind
        (fk_session_classified duck "instruction_state" session_id)
        (fun () ->
          Duck_db.instruction_state_save_current_classified duck
            session_id current))

let state_advance (db : Sqlite_store.t) session_id epoch_start =
  duck_unit_classified db "advance" (fun duck ->
      Duck_db.instruction_state_advance_classified duck session_id
        epoch_start)

let state_insert_ignore (db : Sqlite_store.t) row =
  duck_unit_classified db "fork seed" (fun duck ->
      Result.bind
        (fk_session_classified duck "instruction_state"
           row.Duck_db.is_session_id)
        (fun () ->
          Duck_db.instruction_state_insert_ignore_classified duck
            row))

(* instruction_blob (phase 13): hash -> JSON value, value
   nullable.  [blob_get] returns the value; a missing row and a
   NULL value both read as None, as the sqlite caller treated
   them.  [blob_put] is INSERT OR REPLACE; an over-bound duck
   write is dropped with a stderr note (honest bound, same as
   state_save_current), never truncated. *)
let blob_get (db : Sqlite_store.t) hash =
  match
    duck_read_classified db "blob_get"
      (fun duck -> Duck_db.instruction_blob_get_classified duck hash)
      None
  with
  | Some row -> row.Duck_db.ib_value
  | None -> None

let blob_put (db : Sqlite_store.t) hash value =
  duck_unit_classified db "blob put" (fun duck ->
      Duck_db.instruction_blob_put_classified duck
        { Duck_db.ib_hash = hash; ib_value = value })
