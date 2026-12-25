(* account / control_account rows, duck-db phase 14.

   No OCaml SQL caller reads or writes either table yet (only
   the schema/migrations and account_state's FK mention them),
   so this module is the wiring point, like job in phase 13:
   insert/upsert/get/list/delete (+ control set_active)
   dispatch on the shared [--db duck|sqlite] backend.  Default
   sqlite behaviour is the plain SQL below; [--db duck] stores
   rows in the shared duck file.

   Both tables carry access/refresh tokens.  The credential /
   env_secret caveat applies: on the duck path tokens live in
   the duck file (0600, atomic save) and the original binary
   cannot read them (same-library inter-read unmet).  Wiring
   follows the phase-14 assignment; merging still needs the
   inter-read gate.  account_state's ON DELETE SET NULL is
   not enforced on the duck side.  List order is defined here:
   account time_created ASC, id ASC; control_account email
   ASC, url ASC -- same ORDER BY on both paths.

   Phase 133: classified twins throughout -- a corrupt
   account/control_account segment no longer reads as a
   silent None / [], and account_delete preflights
   account_state and propagates the clear_active result
   instead of ignoring it, so a corrupt account_state
   segment refuses the delete whole (zero writes) rather
   than persisting it with a stale active pointer.  Read
   shapes kept, write results keep their verbatim
   message.

   Phase 188: thin-client dispatch under
   OPENCODE_DUCK_DAEMON (whole-table reads, composite
   writes incl. account_delete's clear-active and
   control_set_active in one daemon transaction);
   unreachable/wrong-db keeps None / [] / Error Invalid
   shapes, never a silent embedded fallback. *)

type account_row = Duck_db.account_row
type control_row = Duck_db.control_account_row

let account_columns = Duck_db.account_columns
let control_columns = Duck_db.control_account_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "account" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let num s = Option.value (Int64.of_string_opt s) ~default:0L
let num_opt = Option.map num

let account_of_sql = function
  | [ Some id; Some email; Some url; Some access; Some refresh;
      expiry; Some created; Some updated ] ->
      Some
        { Duck_db.ac_id = id; ac_email = email; ac_url = url;
          ac_access_token = access; ac_refresh_token = refresh;
          ac_token_expiry = num_opt expiry; ac_created = num created;
          ac_updated = num updated }
  | _ -> None

let control_of_sql = function
  | [ Some email; Some url; Some access; Some refresh; expiry;
      Some active; Some created; Some updated ] ->
      Some
        { Duck_db.ca_email = email; ca_url = url;
          ca_access_token = access; ca_refresh_token = refresh;
          ca_token_expiry = num_opt expiry; ca_active = num active;
          ca_created = num created; ca_updated = num updated }
  | _ -> None

let int64_opt_sql = function
  | Some n -> Int64.to_string n
  | None -> "NULL"

let account_values r =
  String.concat ", "
    [ Sqlite_store.sql_text r.Duck_db.ac_id;
      Sqlite_store.sql_text r.ac_email;
      Sqlite_store.sql_text r.ac_url;
      Sqlite_store.sql_text r.ac_access_token;
      Sqlite_store.sql_text r.ac_refresh_token;
      int64_opt_sql r.ac_token_expiry;
      Int64.to_string r.ac_created; Int64.to_string r.ac_updated ]

let account_insert_sql r =
  "INSERT INTO account (id, email, url, access_token, \
   refresh_token, token_expiry, time_created, time_updated) \
   VALUES (" ^ account_values r ^ ")"

let control_values r =
  String.concat ", "
    [ Sqlite_store.sql_text r.Duck_db.ca_email;
      Sqlite_store.sql_text r.ca_url;
      Sqlite_store.sql_text r.ca_access_token;
      Sqlite_store.sql_text r.ca_refresh_token;
      int64_opt_sql r.ca_token_expiry;
      Int64.to_string r.ca_active;
      Int64.to_string r.ca_created; Int64.to_string r.ca_updated ]

let control_insert_sql r =
  "INSERT INTO control_account (email, url, access_token, \
   refresh_token, token_expiry, active, time_created, \
   time_updated) VALUES (" ^ control_values r ^ ")"

let duck_write (db : Sqlite_store.t) label f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist label state;
            Ok v
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let duck_read (db : Sqlite_store.t) family label f default =
  with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf "%s duck backend: %s failed: %s\n%!" family
              label e.Duck_db.message;
            default)

(* ---- account ---- *)

let account_insert_embedded (db : Sqlite_store.t) row =
  duck_write db "account" (fun duck ->
      Duck_db.account_insert_classified duck row)

let account_upsert_embedded (db : Sqlite_store.t) row =
  duck_write db "account" (fun duck ->
      Duck_db.account_upsert_classified duck row)

let account_get_embedded (db : Sqlite_store.t) id =
  duck_read db "account" "get"
    (fun duck -> Duck_db.account_get_classified duck id)
    None

let account_list_embedded (db : Sqlite_store.t) =
  duck_read db "account" "list"
    (fun duck -> Duck_db.account_list_classified duck)
    []

let account_delete_embedded (db : Sqlite_store.t) id =
  duck_write db "account" (fun duck ->
      (* FK ON DELETE SET NULL compensation (phase 20);
         phase 133: preflight account_state and propagate
         clear_active, never persist a delete whose
         active-pointer clearing failed *)
      let ( let* ) = Result.bind in
      let* _ = Duck_db.account_state_get_classified duck in
      let* matched = Duck_db.account_delete_classified duck id in
      let* _ =
        Duck_db.account_state_clear_active_classified duck id
      in
      Ok matched)

(* ---- control_account ---- *)

let control_insert_embedded (db : Sqlite_store.t) row =
  duck_write db "control_account" (fun duck ->
      Duck_db.control_account_insert_classified duck row)

let control_upsert_embedded (db : Sqlite_store.t) row =
  duck_write db "control_account" (fun duck ->
      Duck_db.control_account_upsert_classified duck row)

let control_get_embedded (db : Sqlite_store.t) email url =
  duck_read db "control_account" "get"
    (fun duck ->
      Duck_db.control_account_get_classified duck email url)
    None

let control_list_embedded (db : Sqlite_store.t) =
  duck_read db "control_account" "list"
    (fun duck -> Duck_db.control_account_list_classified duck)
    []

(* Exactly one active row on both paths. *)
let control_set_active_embedded (db : Sqlite_store.t) email url =
  duck_write db "control_account" (fun duck ->
      Duck_db.control_account_set_active_classified duck email url)

let control_delete_embedded (db : Sqlite_store.t) email url =
  duck_write db "control_account" (fun duck ->
      Duck_db.control_account_delete_classified duck email url)

(* ---- Phase 188: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_account_rows call =
  Duck_client.rows call "account" Duck_db.account_columns
    Duck_db.account_row_of_cells

let daemon_control_rows call =
  Duck_client.rows call "control_account"
    Duck_db.control_account_columns
    Duck_db.control_account_row_of_cells

let daemon_write (db : Sqlite_store.t) sock f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok v -> Ok v
  | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message)

let daemon_read (db : Sqlite_store.t) sock family label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "%s duck daemon: %s failed: %s\n%!" family
        label e.Duck_db.message;
      default

let account_insert db row =
  match Duck_client.socket () with
  | None -> account_insert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_db.account_cells row)
          in
          let* rows = daemon_account_rows call in
          if
            List.exists
              (fun r -> r.Duck_db.ac_id = row.ac_id)
              rows
          then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: account.id: "
                 ^ row.ac_id))
          else
            Duck_client.apply call
              [ Duck_client.put_op "account"
                  (Duck_db.account_cells row) ])

let account_upsert db row =
  match Duck_client.socket () with
  | None -> account_upsert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_db.account_cells row)
          in
          let* rows = daemon_account_rows call in
          let row =
            match
              List.find_opt
                (fun r -> r.Duck_db.ac_id = row.ac_id)
                rows
            with
            | Some old -> { row with ac_created = old.ac_created }
            | None -> row
          in
          Duck_client.apply call
            [ Duck_client.replace_op "account" [ "id" ]
                (Duck_db.account_cells row) ])

let account_get db id =
  match Duck_client.socket () with
  | None -> account_get_embedded db id
  | Some sock ->
      daemon_read db sock "account" "get"
        (fun call ->
          Result.map
            (List.find_opt (fun r -> r.Duck_db.ac_id = id))
            (daemon_account_rows call))
        None

let account_list db =
  match Duck_client.socket () with
  | None -> account_list_embedded db
  | Some sock ->
      daemon_read db sock "account" "list"
        (fun call ->
          Result.map
            (List.sort (fun a b ->
                 match
                   Int64.compare a.Duck_db.ac_created
                     b.ac_created
                 with
                 | 0 -> String.compare a.ac_id b.ac_id
                 | n -> n))
            (daemon_account_rows call))
        []

let account_delete db id =
  match Duck_client.socket () with
  | None -> account_delete_embedded db id
  | Some sock ->
      daemon_write db sock (fun call ->
          (* preflight account_state whole, as embedded *)
          let* state_rows =
            Duck_client.list_rows call "account_state"
              Duck_db.account_state_columns
          in
          let* _ = daemon_account_rows call in
          let* matched =
            Result.map (fun n -> n > 0)
              (Duck_client.apply_count call
                 [ Duck_client.delete_keys_op "account"
                     [ ("id", Duck_db.Text id) ] ])
          in
          let clear =
            List.find_map
              (function
                | [ Duck_db.Int 1L; Duck_db.Text active; org ]
                  when active = id ->
                    Some
                      (match org with
                       | Duck_db.Text _ -> org
                       | _ -> Duck_db.Null)
                | _ -> None)
              state_rows
          in
          match clear with
          | None -> Ok matched
          | Some org ->
              let* () =
                Duck_client.apply call
                  [ Duck_client.replace_op "account_state"
                      [ "id" ]
                      [ Duck_db.Int 1L; Duck_db.Null; org ] ]
              in
              Ok matched)

let control_insert db row =
  match Duck_client.socket () with
  | None -> control_insert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_db.control_account_cells row)
          in
          let* rows = daemon_control_rows call in
          if
            List.exists
              (fun r ->
                r.Duck_db.ca_email = row.ca_email
                && r.ca_url = row.ca_url)
              rows
          then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: \
                   control_account.email, \
                   control_account.url: " ^ row.ca_email))
          else
            Duck_client.apply call
              [ Duck_client.put_op "control_account"
                  (Duck_db.control_account_cells row) ])

let control_upsert db row =
  match Duck_client.socket () with
  | None -> control_upsert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_db.control_account_cells row)
          in
          let* rows = daemon_control_rows call in
          let row =
            match
              List.find_opt
                (fun r ->
                  r.Duck_db.ca_email = row.ca_email
                  && r.ca_url = row.ca_url)
                rows
            with
            | Some old -> { row with ca_created = old.ca_created }
            | None -> row
          in
          Duck_client.apply call
            [ Duck_client.replace_op "control_account"
                [ "email"; "url" ]
                (Duck_db.control_account_cells row) ])

let control_get db email url =
  match Duck_client.socket () with
  | None -> control_get_embedded db email url
  | Some sock ->
      daemon_read db sock "control_account" "get"
        (fun call ->
          Result.map
            (List.find_opt
               (fun r ->
                 r.Duck_db.ca_email = email
                 && r.ca_url = url))
            (daemon_control_rows call))
        None

let control_list db =
  match Duck_client.socket () with
  | None -> control_list_embedded db
  | Some sock ->
      daemon_read db sock "control_account" "list"
        (fun call ->
          Result.map
            (List.sort (fun a b ->
                 match
                   String.compare a.Duck_db.ca_email
                     b.ca_email
                 with
                 | 0 -> String.compare a.ca_url b.ca_url
                 | n -> n))
            (daemon_control_rows call))
        []

let control_set_active db email url =
  match Duck_client.socket () with
  | None -> control_set_active_embedded db email url
  | Some sock ->
      daemon_write db sock (fun call ->
          let* rows = daemon_control_rows call in
          if
            not
              (List.exists
                 (fun r ->
                   r.Duck_db.ca_email = email
                   && r.ca_url = url)
                 rows)
          then Ok false
          else
            let ops =
              List.map
                (fun r ->
                  Duck_client.replace_op "control_account"
                    [ "email"; "url" ]
                    (Duck_db.control_account_cells
                       { r with
                         ca_active =
                           (if
                              r.Duck_db.ca_email = email
                              && r.ca_url = url
                            then 1L
                            else 0L) }))
                rows
            in
            let* () = Duck_client.apply call ops in
            Ok true)

let control_delete db email url =
  match Duck_client.socket () with
  | None -> control_delete_embedded db email url
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ = daemon_control_rows call in
          Result.map (fun n -> n > 0)
            (Duck_client.apply_count call
               [ Duck_client.delete_keys_op "control_account"
                   [ ("email", Duck_db.Text email);
                     ("url", Duck_db.Text url) ] ]))
