(* env_secret rows, duck-db phase 19.

   Real callers: cli env_secret_rows/set/remove (scope='global'
   OR project_id=?, ORDER BY name, scope; upsert on
   (scope_key, name) updating only value/time_updated, keeping
   id/time_created) and server_gap persist_secret/delete_secret/
   load_secrets (same conflict key but updating id/scope/
   project_id/value/time_created/time_updated; load ORDER BY
   name, scope).  Those now dispatch here; explicit sqlite
   behaviour is the plain SQL below, [--db duck] stores rows
   in the shared duck file.

   Secret-data caveats (docs/DUCK-DB.md phase 19): the duck
   file is 0600 with atomic saves, same as opencode.db; the
   value cell is bounded by the 1MiB duck cell bound -- an
   over-bound set errors honestly and keeps the old row,
   never truncates or silently drops a secret.  FK
   project_id -> project ON DELETE CASCADE is not enforced
   duck-side; [delete_project] is the explicit compensation
   for callers that delete a project.  With the phase-19
   legacy import, pre-existing sqlite rows are copied into
   duck on first [--db duck] start; rollback is deleting the
   duck file and starting with [--db sqlite] (the sqlite file
   is never written by the import). *)

type row = Duck_db.env_secret_row

let columns = Duck_db.env_secret_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "env_secret" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let duck_write (db : Sqlite_store.t) f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "env_secret duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist "env_secret" state;
            Ok v
        | Error msg -> Error (Sqlite_store.Invalid msg))

let exec_ok (db : Sqlite_store.t) sql =
  match Sqlite_store.exec db sql with
  | Ok _ -> Ok ()
  | Error _ as e -> e

let num s = Option.value (Int64.of_string_opt s) ~default:0L

let row_of_cells = function
  | [ Some id; Some name; Some scope; Some scope_key; project_id;
      Some value; Some created; Some updated ] ->
      Some
        { Duck_db.es_id = id; es_name = name; es_scope = scope;
          es_scope_key = scope_key; es_project_id = project_id;
          es_value = value; es_created = num created;
          es_updated = num updated }
  | _ -> None

let sort_rows rows =
  List.sort
    (fun (a : row) (b : row) ->
      match String.compare a.es_name b.es_name with
      | 0 -> String.compare a.es_scope b.es_scope
      | n -> n)
    rows

(* All rows, ORDER BY name ASC, scope ASC (server_gap load). *)
let list_all (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    Ok
      (with_duck db (fun state ->
           if state.broken <> None then []
           else sort_rows (Duck_db.env_secret_all state.duck)))
  else
    match
      Sqlite_store.query db columns
        "FROM env_secret ORDER BY name ASC, scope ASC"
    with
    | Ok rows -> Ok (List.filter_map row_of_cells rows)
    | Error _ as e -> e

(* cli read: scope = 'global' OR project_id = ?, same order. *)
let list_for_project (db : Sqlite_store.t) project_id =
  if Duck_backend.enabled () then
    match list_all db with
    | Ok rows ->
        Ok
          (List.filter
             (fun (r : row) ->
               r.es_scope = "global"
               || r.es_project_id = Some project_id)
             rows)
    | Error _ as e -> e
  else
    match
      Sqlite_store.query db columns
        ("FROM env_secret WHERE scope = 'global' OR project_id = "
        ^ Sqlite_store.sql_text project_id
        ^ " ORDER BY name ASC, scope ASC")
    with
    | Ok rows -> Ok (List.filter_map row_of_cells rows)
    | Error _ as e -> e

let values_sql (r : row) =
  String.concat ", "
    [ Sqlite_store.sql_text r.es_id; Sqlite_store.sql_text r.es_name;
      Sqlite_store.sql_text r.es_scope;
      Sqlite_store.sql_text r.es_scope_key;
      Sqlite_store.sql_text_opt r.es_project_id;
      Sqlite_store.sql_text r.es_value; Int64.to_string r.es_created;
      Int64.to_string r.es_updated ]

(* cli set: ON CONFLICT(scope_key, name) DO UPDATE SET value,
   time_updated -- id/time_created/scope/project_id of the
   existing row are kept. *)
let set_preserving (db : Sqlite_store.t) (r : row) =
  if Duck_backend.enabled () then
    duck_write db (fun duck ->
        let row =
          match Duck_db.env_secret_get_key duck r.es_scope_key r.es_name with
          | Some old ->
              { old with
                Duck_db.es_value = r.es_value;
                es_updated = r.es_updated }
          | None -> r
        in
        (* a different row already holding this id is a PK
           conflict in sqlite; report it instead of replacing *)
        match
          List.find_opt
            (fun (o : row) ->
              o.es_id = row.es_id
              && not
                   (o.es_scope_key = row.es_scope_key
                   && o.es_name = row.es_name))
            (Duck_db.env_secret_all duck)
        with
        | Some _ ->
            Error ("UNIQUE constraint failed: env_secret.id: " ^ row.es_id)
        | None -> (
            match row.es_project_id with
            | None -> Duck_db.env_secret_put duck row
            | Some project_id ->
                Result.bind
                  (Duck_db.fk_project duck "env_secret" project_id)
                  (fun () -> Duck_db.env_secret_put duck row)))
  else
    exec_ok db
      ("INSERT INTO env_secret (id, name, scope, scope_key, \
        project_id, value, time_created, time_updated) VALUES ("
      ^ values_sql r
      ^ ") ON CONFLICT(scope_key, name) DO UPDATE SET \
         value = excluded.value, time_updated = excluded.time_updated;")

(* server_gap persist: ON CONFLICT(scope_key, name) DO UPDATE
   SET id, scope, project_id, value, time_created,
   time_updated (name/scope_key are the conflict key). *)
let set_full (db : Sqlite_store.t) (r : row) =
  if Duck_backend.enabled () then
    duck_write db (fun duck ->
        match
          List.find_opt
            (fun (o : row) ->
              o.es_id = r.es_id
              && not
                   (o.es_scope_key = r.es_scope_key
                   && o.es_name = r.es_name))
            (Duck_db.env_secret_all duck)
        with
        | Some _ ->
            Error ("UNIQUE constraint failed: env_secret.id: " ^ r.es_id)
        | None -> (
            match r.es_project_id with
            | None -> Duck_db.env_secret_put duck r
            | Some project_id ->
                Result.bind
                  (Duck_db.fk_project duck "env_secret" project_id)
                  (fun () -> Duck_db.env_secret_put duck r)))
  else
    exec_ok db
      ("INSERT INTO env_secret (id, name, scope, scope_key, \
        project_id, value, time_created, time_updated) VALUES ("
      ^ values_sql r
      ^ ") ON CONFLICT(scope_key, name) DO UPDATE SET id = \
         excluded.id, scope = excluded.scope, project_id = \
         excluded.project_id, value = excluded.value, \
         time_created = excluded.time_created, time_updated = \
         excluded.time_updated;")

(* Returns whether a row was deleted. *)
let remove (db : Sqlite_store.t) ~scope_key ~name =
  if Duck_backend.enabled () then
    duck_write db (fun duck ->
        Duck_db.env_secret_delete duck scope_key name)
  else
    let matched =
      match
        Sqlite_store.query_one db [ "id" ]
          ("FROM env_secret WHERE scope_key = "
          ^ Sqlite_store.sql_text scope_key ^ " AND name = "
          ^ Sqlite_store.sql_text name)
      with
      | Ok (Some _) -> true
      | _ -> false
    in
    match
      exec_ok db
        ("DELETE FROM env_secret WHERE scope_key = "
        ^ Sqlite_store.sql_text scope_key ^ " AND name = "
        ^ Sqlite_store.sql_text name ^ ";")
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

(* FK CASCADE compensation (duck) / plain delete (sqlite). *)
let delete_project (db : Sqlite_store.t) project_id =
  if Duck_backend.enabled () then
    duck_write db (fun duck ->
        Duck_db.env_secret_delete_project duck project_id)
  else
    match
      exec_ok db
        ("DELETE FROM env_secret WHERE project_id = "
        ^ Sqlite_store.sql_text project_id ^ ";")
    with
    | Ok () -> Ok true
    | Error _ as e -> e
