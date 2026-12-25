(* account_state singleton (id=1: active_account_id,
   active_org_id), duck-db phase 4.

   No OCaml caller reads or writes this table yet (only the
   sqlite schema and migrations mention it), so this module is
   the wiring point: [get]/[set]/[clear] dispatch on the same
   [--db duck|sqlite] backend as kv/machine.  Explicit sqlite
   behaviour is the plain SQL below; [--db duck] stores the row
   in the shared duck file.  The FK to account(id) ON DELETE SET
   NULL is not enforced on the duck path (account stays in
   sqlite; known gap, see docs/DUCK-DB.md).

   Phase 133: every duck call goes through the classified
   twins -- a corrupt account_state segment no longer
   reads as a silent None, and a corrupt account parent
   is reported as corruption, not a missing FK parent.
   Read shape kept (option), write drops keep their
   verbatim stderr message. *)

type t = { active_account_id : string option; active_org_id : string option }

let get (db : Sqlite_store.t) =
  Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken <> None then None
      else
        match Duck_db.account_state_get_classified state.duck with
        | Ok (Some (account, org)) ->
            Some { active_account_id = account; active_org_id = org }
        | Ok None -> None
        | Error e ->
            Printf.eprintf
              "account_state duck backend: get failed: %s\n%!"
              e.Duck_db.message;
            None)

let set (db : Sqlite_store.t) state_value =
  Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken = None then
        match
          Result.bind
            (match state_value.active_account_id with
             | None -> Ok ()
             | Some account_id -> (
                 match
                   Duck_db.account_get_classified state.duck
                     account_id
                 with
                 | Ok (Some _) -> Ok ()
                 | Ok None ->
                     Duck_db.fk_error_classified "account_state"
                       "active_account_id" "account"
                 | Error _ as e -> e))
            (fun () ->
              Duck_db.account_state_set_classified state.duck
                state_value.active_account_id
                state_value.active_org_id)
        with
        | Ok () -> Duck_backend.persist "account_state" state
        | Error e ->
            Printf.eprintf
              "account_state duck backend: set dropped: %s\n%!"
              e.Duck_db.message)

let clear (db : Sqlite_store.t) =
  Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken = None then
        match Duck_db.account_state_clear_classified state.duck with
        | Ok _ -> Duck_backend.persist "account_state" state
        | Error e ->
            Printf.eprintf
              "account_state duck backend: clear dropped: %s\n%!"
              e.Duck_db.message)
