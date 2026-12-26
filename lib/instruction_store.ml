(* Instruction entry/state/blob rows, duck-db phases 12-13.

   Row-level dispatch point for callers/tests outside
   Sqlite_store.  The bodies live in Sqlite_store (the
   inlined instruction_*_row family): this module used to
   carry a hand-synced copy, and phase 184 replaced the
   copy with delegation so the two cannot drift -- the
   embedded classified behaviour (phases 90/96/111: read
   shapes kept with stderr on failure, write shapes with
   the verbatim message, FK to session_v2 enforced on
   insert, instruction_blob content-addressed and never
   deleted by remove_session) and the phase-184 daemon
   dispatch (OPENCODE_DUCK_DAEMON) are Sqlite_store's,
   exactly. *)

type entry_row = Duck_domain.instruction_entry_row
type state_row = Duck_domain.instruction_state_row

let entries (db : Sqlite_store.t) session_id =
  Sqlite_store.instruction_entry_rows db session_id

let entry_put (db : Sqlite_store.t) session_id key value =
  Sqlite_store.instruction_entry_put_row db session_id key value

let entries_copy (db : Sqlite_store.t) ~parent_id ~child_id =
  Sqlite_store.instruction_entries_copy_rows db ~parent_id
    ~child_id

let state_get (db : Sqlite_store.t) session_id =
  Sqlite_store.instruction_state_get_row db session_id

let state_save_current (db : Sqlite_store.t) session_id current =
  Sqlite_store.instruction_state_save_current_row db session_id
    current

let state_advance (db : Sqlite_store.t) session_id epoch_start =
  Sqlite_store.instruction_state_advance_row db session_id
    epoch_start

let state_insert_ignore (db : Sqlite_store.t) row =
  Sqlite_store.instruction_state_insert_ignore_row db row

let blob_get (db : Sqlite_store.t) hash =
  Sqlite_store.instruction_blob_get_row db hash

let blob_put (db : Sqlite_store.t) hash value =
  Sqlite_store.instruction_blob_put_row db hash value
