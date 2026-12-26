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
   verbatim stderr message.

   Phase 188: thin-client dispatch under
   OPENCODE_DUCK_DAEMON (FK pre-check with the embedded
   message); unreachable/wrong-db keeps None / dropped
   write shapes, never a silent embedded fallback. *)

type t = { active_account_id : string option; active_org_id : string option }

let get_embedded (db : Sqlite_store.t) =
  Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken <> None then None
      else
        match Duck_domain.account_state_get_classified state.duck with
        | Ok (Some (account, org)) ->
            Some { active_account_id = account; active_org_id = org }
        | Ok None -> None
        | Error e ->
            Printf.eprintf
              "account_state duck backend: get failed: %s\n%!"
              e.Duck_db.message;
            None)

let set_embedded (db : Sqlite_store.t) state_value =
  Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken = None then
        match
          Result.bind
            (match state_value.active_account_id with
             | None -> Ok ()
             | Some account_id -> (
                 match
                   Duck_domain.account_get_classified state.duck
                     account_id
                 with
                 | Ok (Some _) -> Ok ()
                 | Ok None ->
                     Duck_db.fk_error_classified "account_state"
                       "active_account_id" "account"
                 | Error _ as e -> e))
            (fun () ->
              Duck_domain.account_state_set_classified state.duck
                state_value.active_account_id
                state_value.active_org_id)
        with
        | Ok () -> Duck_backend.persist "account_state" state
        | Error e ->
            Printf.eprintf
              "account_state duck backend: set dropped: %s\n%!"
              e.Duck_db.message)

let clear_embedded (db : Sqlite_store.t) =
  Duck_backend.with_duck "account_state" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken = None then
        match Duck_domain.account_state_clear_classified state.duck with
        | Ok _ -> Duck_backend.persist "account_state" state
        | Error e ->
            Printf.eprintf
              "account_state duck backend: clear dropped: %s\n%!"
              e.Duck_db.message)

(* ---- Phase 188: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_state_rows call =
  Duck_client.list_rows call "account_state"
    Duck_db.account_state_columns

(* Phase 194: the singleton row (id=1) rides row_get. *)
let daemon_state_get call =
  Duck_client.get_row call "account_state"
    Duck_db.account_state_columns [ ("id", Duck_db.Int 1L) ]

let get db =
  match Duck_client.socket () with
  | None -> get_embedded db
  | Some sock -> (
      let call = Duck_client.call db.Sqlite_store.path sock in
      match daemon_state_get call with
      | Ok (Some [ Duck_db.Int 1L; account; org ]) ->
          let text = function
            | Duck_db.Text s -> Some s
            | _ -> None
          in
          Some
            { active_account_id = text account;
              active_org_id = text org }
      | Ok _ -> None
      | Error e ->
          Printf.eprintf
            "account_state duck daemon: get failed: %s\n%!"
            e.Duck_db.message;
          None)

let set db state_value =
  match Duck_client.socket () with
  | None -> set_embedded db state_value
  | Some sock -> (
      match
        Duck_client.with_txn db.Sqlite_store.path sock
          (fun call ->
            let cell = function
              | Some s -> Duck_db.Text s
              | None -> Duck_db.Null
            in
            let* () =
              match state_value.active_account_id with
              | None -> Ok ()
              | Some account_id ->
                  Duck_client.fk call ~table:"account_state"
                    ~column:"active_account_id"
                    ~parent:"account"
                    ~parent_columns:Duck_db.account_columns
                    account_id
            in
            let* () =
              Duck_db.check_cells_classified
                [ cell state_value.active_account_id;
                  cell state_value.active_org_id ]
            in
            let* _ = daemon_state_get call in
            Duck_client.apply call
              [ Duck_client.replace_op "account_state" [ "id" ]
                  [ Duck_db.Int 1L;
                    cell state_value.active_account_id;
                    cell state_value.active_org_id ] ])
      with
      | Ok () -> ()
      | Error e ->
          Printf.eprintf
            "account_state duck daemon: set dropped: %s\n%!"
            e.Duck_db.message)

let clear db =
  match Duck_client.socket () with
  | None -> clear_embedded db
  | Some sock -> (
      match
        Duck_client.with_txn db.Sqlite_store.path sock
          (fun call ->
            let* rows = daemon_state_rows call in
            let ops =
              List.filter_map
                (function
                  | id :: _ ->
                      Some
                        (Duck_client.delete_keys_op
                           "account_state" [ ("id", id) ])
                  | [] -> None)
                rows
            in
            Duck_client.apply call ops)
      with
      | Ok () -> ()
      | Error e ->
          Printf.eprintf
            "account_state duck daemon: clear dropped: %s\n%!"
            e.Duck_db.message)
