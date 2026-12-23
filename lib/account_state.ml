(* account_state singleton (id=1: active_account_id,
   active_org_id), duck-db phase 4.

   No OCaml caller reads or writes this table yet (only the
   sqlite schema and migrations mention it), so this module is
   the wiring point: [get]/[set]/[clear] dispatch on the same
   [--db duck|sqlite] backend as kv/machine.  Explicit sqlite
   behaviour is the plain SQL below; [--db duck] stores the row
   in the shared duck file.  The FK to account(id) ON DELETE SET
   NULL is not enforced on the duck path (account stays in
   sqlite; known gap, see docs/DUCK-DB.md). *)

type t = { active_account_id : string option; active_org_id : string option }

let get (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken <> None then None
        else
          match Duck_db.account_state_get state.duck with
          | Some (account, org) ->
              Some { active_account_id = account; active_org_id = org }
          | None -> None)
  else
    match
      Sqlite_store.query_one db
        [ "active_account_id"; "active_org_id" ]
        "FROM account_state WHERE id = 1"
    with
    | Ok (Some [ account; org ]) ->
        Some { active_account_id = account; active_org_id = org }
    | _ -> None

let set (db : Sqlite_store.t) state_value =
  if Duck_backend.enabled () then
    Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken = None then
          match
            Result.bind
              (match state_value.active_account_id with
               | None -> Ok ()
               | Some account_id ->
                   Duck_db.fk_account state.duck account_id)
              (fun () ->
                Duck_db.account_state_set state.duck
                  state_value.active_account_id
                  state_value.active_org_id)
          with
          | Ok () -> Duck_backend.persist "account_state" state
          | Error msg ->
              Printf.eprintf
                "account_state duck backend: set dropped: %s\n%!" msg)
  else
    let text = function
      | Some s -> Sqlite_store.sql_text s
      | None -> "NULL"
    in
    ignore
      (Sqlite_store.exec db
         ("INSERT INTO account_state (id, active_account_id, \
           active_org_id) VALUES (1, "
         ^ text state_value.active_account_id
         ^ ", "
         ^ text state_value.active_org_id
         ^ ") ON CONFLICT(id) DO UPDATE SET active_account_id = \
            excluded.active_account_id, active_org_id = \
            excluded.active_org_id;"))

let clear (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken = None then
          match Duck_db.account_state_clear state.duck with
          | Ok _ -> Duck_backend.persist "account_state" state
          | Error msg ->
              Printf.eprintf
                "account_state duck backend: clear dropped: %s\n%!" msg)
  else
    ignore (Sqlite_store.exec db "DELETE FROM account_state WHERE id = 1;")
