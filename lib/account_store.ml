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
   message. *)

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

let exec_ok (db : Sqlite_store.t) sql =
  match Sqlite_store.exec db sql with
  | Ok _ -> Ok ()
  | Error _ as e -> e

(* ---- account ---- *)

let account_insert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "account" (fun duck ->
        Duck_db.account_insert_classified duck row)
  else exec_ok db (account_insert_sql row ^ ";")

let account_upsert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "account" (fun duck ->
        Duck_db.account_upsert_classified duck row)
  else
    exec_ok db
      (account_insert_sql row
      ^ " ON CONFLICT(id) DO UPDATE SET email = excluded.email, \
         url = excluded.url, access_token = \
         excluded.access_token, refresh_token = \
         excluded.refresh_token, token_expiry = \
         excluded.token_expiry, time_updated = \
         excluded.time_updated;")

let account_get (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_read db "account" "get"
      (fun duck -> Duck_db.account_get_classified duck id)
      None
  else
    match
      Sqlite_store.query_one db account_columns
        ("FROM account WHERE id = " ^ Sqlite_store.sql_text id)
    with
    | Ok (Some cells) -> account_of_sql cells
    | _ -> None

let account_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    duck_read db "account" "list"
      (fun duck -> Duck_db.account_list_classified duck)
      []
  else
    match
      Sqlite_store.query db account_columns
        "FROM account ORDER BY time_created ASC, id ASC"
    with
    | Ok rows -> List.filter_map account_of_sql rows
    | Error _ -> []

let account_delete (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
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
  else
    let matched = account_get db id <> None in
    match
      exec_ok db
        ("DELETE FROM account WHERE id = "
        ^ Sqlite_store.sql_text id ^ ";")
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

(* ---- control_account ---- *)

let control_insert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "control_account" (fun duck ->
        Duck_db.control_account_insert_classified duck row)
  else exec_ok db (control_insert_sql row ^ ";")

let control_upsert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "control_account" (fun duck ->
        Duck_db.control_account_upsert_classified duck row)
  else
    exec_ok db
      (control_insert_sql row
      ^ " ON CONFLICT(email, url) DO UPDATE SET access_token = \
         excluded.access_token, refresh_token = \
         excluded.refresh_token, token_expiry = \
         excluded.token_expiry, active = excluded.active, \
         time_updated = excluded.time_updated;")

let control_get (db : Sqlite_store.t) email url =
  if Duck_backend.enabled () then
    duck_read db "control_account" "get"
      (fun duck ->
        Duck_db.control_account_get_classified duck email url)
      None
  else
    match
      Sqlite_store.query_one db control_columns
        ("FROM control_account WHERE email = "
        ^ Sqlite_store.sql_text email ^ " AND url = "
        ^ Sqlite_store.sql_text url)
    with
    | Ok (Some cells) -> control_of_sql cells
    | _ -> None

let control_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    duck_read db "control_account" "list"
      (fun duck -> Duck_db.control_account_list_classified duck)
      []
  else
    match
      Sqlite_store.query db control_columns
        "FROM control_account ORDER BY email ASC, url ASC"
    with
    | Ok rows -> List.filter_map control_of_sql rows
    | Error _ -> []

(* Exactly one active row on both paths. *)
let control_set_active (db : Sqlite_store.t) email url =
  if Duck_backend.enabled () then
    duck_write db "control_account" (fun duck ->
        Duck_db.control_account_set_active_classified duck email url)
  else
    let matched = control_get db email url <> None in
    if not matched then Ok false
    else
      match
        exec_ok db "UPDATE control_account SET active = 0;"
      with
      | Error _ as e -> e
      | Ok () -> (
          match
            exec_ok db
              ("UPDATE control_account SET active = 1 WHERE email \
                = " ^ Sqlite_store.sql_text email
              ^ " AND url = " ^ Sqlite_store.sql_text url ^ ";")
          with
          | Ok () -> Ok true
          | Error _ as e -> e)

let control_delete (db : Sqlite_store.t) email url =
  if Duck_backend.enabled () then
    duck_write db "control_account" (fun duck ->
        Duck_db.control_account_delete_classified duck email url)
  else
    let matched = control_get db email url <> None in
    match
      exec_ok db
        ("DELETE FROM control_account WHERE email = "
        ^ Sqlite_store.sql_text email ^ " AND url = "
        ^ Sqlite_store.sql_text url ^ ";")
    with
    | Ok () -> Ok matched
    | Error _ as e -> e
