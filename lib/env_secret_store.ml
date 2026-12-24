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
   is never written by the import).

   Phase 116: every duck call goes through the classified
   twins (phases 89/105) -- a corrupt env_secret segment no
   longer reads as a silent Ok [] (secrets vanishing from
   the resolved environment with no trace), the
   set_preserving/set_full probes (get_key/all) refuse on a
   failed read instead of swallowing it and leaning on the
   put's materialize backstop, and the FK probe is a
   classified parent check, so a corrupt project segment
   reports its corruption instead of a plain FK failure.
   Shapes kept (Ok [] / result with verbatim message),
   failures log to stderr, a classified refusal persists
   nothing. *)

type row = Duck_db.env_secret_row

let columns = Duck_db.env_secret_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "env_secret" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

(* [f] returns a classified result; the caller-facing
   shape keeps the historical [Invalid msg] with the
   message verbatim *)
let duck_write (db : Sqlite_store.t) f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "env_secret duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist "env_secret" state;
            Ok v
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_project_classified duck id =
  match Duck_db.project_get_classified duck id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "env_secret" "project_id" "project"
  | Error _ as e -> e

let put_with_fk duck (r : row) =
  match r.es_project_id with
  | None -> Duck_db.env_secret_put_classified duck r
  | Some project_id ->
      Result.bind (fk_project_classified duck project_id) (fun () ->
          Duck_db.env_secret_put_classified duck r)

(* a different row already holding this id is a PK conflict
   in sqlite; report it instead of replacing *)
let pk_conflict rows (row : row) =
  List.exists
    (fun (o : row) ->
      o.es_id = row.es_id
      && not
           (o.es_scope_key = row.es_scope_key
           && o.es_name = row.es_name))
    rows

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
           else
             match Duck_db.env_secret_all_classified state.duck with
             | Ok rows -> sort_rows rows
             | Error e ->
                 Printf.eprintf
                   "env_secret duck backend: list_all failed: %s\n%!"
                   e.Duck_db.message;
                 []))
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
        Result.bind
          (Duck_db.env_secret_get_key_classified duck r.es_scope_key
             r.es_name)
          (fun old ->
            let row =
              match old with
              | Some old ->
                  { old with
                    Duck_db.es_value = r.es_value;
                    es_updated = r.es_updated }
              | None -> r
            in
            Result.bind (Duck_db.env_secret_all_classified duck)
              (fun rows ->
                if pk_conflict rows row then
                  Error
                    (Duck_db.classified Duck_db.Other_error
                       ("UNIQUE constraint failed: env_secret.id: "
                       ^ row.es_id))
                else put_with_fk duck row)))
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
        Result.bind (Duck_db.env_secret_all_classified duck)
          (fun rows ->
            if pk_conflict rows r then
              Error
                (Duck_db.classified Duck_db.Other_error
                   ("UNIQUE constraint failed: env_secret.id: "
                   ^ r.es_id))
            else put_with_fk duck r))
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
        Duck_db.env_secret_delete_classified duck scope_key name)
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
        Duck_db.env_secret_delete_project_classified duck project_id)
  else
    match
      exec_ok db
        ("DELETE FROM env_secret WHERE project_id = "
        ^ Sqlite_store.sql_text project_id ^ ";")
    with
    | Ok () -> Ok true
    | Error _ as e -> e
