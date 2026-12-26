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
   duck on first duck start; phase 175 removed the
   [--db sqlite] rollback (the sqlite file is never
   written by the import and stays a read-only source).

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
   nothing.

   Phase 183: with OPENCODE_DUCK_DAEMON=<socket> every
   entry point routes through the daemon instead
   (Duck_client; preserving/full set computed inside a
   daemon transaction from the listed rows, FK project
   pre-check with the same message, classified errors
   passed through, no embedded fallback -- an
   unreachable daemon keeps the Ok [] read shape with a
   stderr line and refuses writes).  Unset/empty keeps
   the embedded bodies byte for byte. *)

type row = Duck_domain.env_secret_row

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
  match Duck_domain.project_get_classified duck id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "env_secret" "project_id" "project"
  | Error _ as e -> e

let put_with_fk duck (r : row) =
  match r.es_project_id with
  | None -> Duck_domain.env_secret_put_classified duck r
  | Some project_id ->
      Result.bind (fk_project_classified duck project_id) (fun () ->
          Duck_domain.env_secret_put_classified duck r)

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

let num s = Option.value (Int64.of_string_opt s) ~default:0L

let row_of_cells = function
  | [ Some id; Some name; Some scope; Some scope_key; project_id;
      Some value; Some created; Some updated ] ->
      Some
        { Duck_domain.es_id = id; es_name = name; es_scope = scope;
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
let list_all_embedded (db : Sqlite_store.t) =
  Ok
    (with_duck db (fun state ->
         if state.broken <> None then []
         else
           match Duck_domain.env_secret_all_classified state.duck with
           | Ok rows -> sort_rows rows
           | Error e ->
               Printf.eprintf
                 "env_secret duck backend: list_all failed: %s\n%!"
                 e.Duck_db.message;
               []))

(* cli read: scope = 'global' OR project_id = ?, same order. *)
let list_for_project_embedded (db : Sqlite_store.t) project_id =
  match list_all_embedded db with
  | Ok rows ->
      Ok
        (List.filter
           (fun (r : row) ->
             r.es_scope = "global"
             || r.es_project_id = Some project_id)
           rows)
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
let set_preserving_embedded (db : Sqlite_store.t) (r : row) =
  duck_write db (fun duck ->
      Result.bind
        (Duck_domain.env_secret_get_key_classified duck r.es_scope_key
           r.es_name)
        (fun old ->
          let row =
            match old with
            | Some old ->
                { old with
                  Duck_domain.es_value = r.es_value;
                  es_updated = r.es_updated }
            | None -> r
          in
          Result.bind (Duck_domain.env_secret_all_classified duck)
            (fun rows ->
              if pk_conflict rows row then
                Error
                  (Duck_db.classified Duck_db.Other_error
                     ("UNIQUE constraint failed: env_secret.id: "
                     ^ row.es_id))
              else put_with_fk duck row)))

(* server_gap persist: ON CONFLICT(scope_key, name) DO UPDATE
   SET id, scope, project_id, value, time_created,
   time_updated (name/scope_key are the conflict key). *)
let set_full_embedded (db : Sqlite_store.t) (r : row) =
  duck_write db (fun duck ->
      Result.bind (Duck_domain.env_secret_all_classified duck)
        (fun rows ->
          if pk_conflict rows r then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: env_secret.id: "
                 ^ r.es_id))
          else put_with_fk duck r))

(* Returns whether a row was deleted. *)
let remove_embedded (db : Sqlite_store.t) ~scope_key ~name =
  duck_write db (fun duck ->
      Duck_domain.env_secret_delete_classified duck scope_key name)

(* FK CASCADE compensation (duck) / plain delete (sqlite). *)
let delete_project_embedded (db : Sqlite_store.t) project_id =
  duck_write db (fun duck ->
      Duck_domain.env_secret_delete_project_classified duck project_id)

(* ---- Phase 183: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_rows call =
  Result.map
    (List.filter_map Duck_domain.env_secret_row_of_cells)
    (Duck_client.list_rows call "env_secret" columns)

let daemon_fk_project call (r : row) =
  match r.es_project_id with
  | None -> Ok ()
  | Some project_id ->
      Duck_client.fk call ~table:"env_secret"
        ~column:"project_id" ~parent:"project"
        ~parent_columns:Duck_db.project_columns project_id

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call pairs =
  Duck_client.get call "env_secret" columns pairs
    Duck_domain.env_secret_row_of_cells

let daemon_pk_conflict call (row : row) =
  Result.map
    (function
      | Some (o : row) ->
          not
            (o.es_scope_key = row.es_scope_key
            && o.es_name = row.es_name)
      | None -> false)
    (daemon_get call [ ("id", Duck_db.Text row.es_id) ])

let daemon_write (db : Sqlite_store.t) sock f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok v -> Ok v
  | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message)

let daemon_put call row =
  Duck_client.apply_ops call
    [ Duck_client.replace_op "env_secret" [ "scope_key"; "name" ]
        (Duck_domain.env_secret_cells row) ]
  |> Result.map (fun _ -> ())

let list_all (db : Sqlite_store.t) =
  match Duck_client.socket () with
  | None -> list_all_embedded db
  | Some sock ->
      let call = Duck_client.call db.Sqlite_store.path sock in
      (match daemon_rows call with
       | Ok rows -> Ok (sort_rows rows)
       | Error e ->
           Printf.eprintf
             "env_secret duck daemon: list_all failed: %s\n%!"
             e.Duck_db.message;
           Ok [])

let list_for_project db project_id =
  match list_all db with
  | Ok rows ->
      Ok
        (List.filter
           (fun (r : row) ->
             r.es_scope = "global"
             || r.es_project_id = Some project_id)
           rows)
  | Error _ as e -> e

let set_preserving db (r : row) =
  match Duck_client.socket () with
  | None -> set_preserving_embedded db r
  | Some sock ->
      daemon_write db sock (fun call ->
          let* old =
            daemon_get call
              [ ("scope_key", Duck_db.Text r.es_scope_key);
                ("name", Duck_db.Text r.es_name) ]
          in
          let row =
            match old with
            | Some old ->
                { old with
                  Duck_domain.es_value = r.es_value;
                  es_updated = r.es_updated }
            | None -> r
          in
          let* conflict = daemon_pk_conflict call row in
          if conflict then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: env_secret.id: "
                 ^ row.es_id))
          else
            let* () = daemon_fk_project call row in
            daemon_put call row)

let set_full db (r : row) =
  match Duck_client.socket () with
  | None -> set_full_embedded db r
  | Some sock ->
      daemon_write db sock (fun call ->
          let* conflict = daemon_pk_conflict call r in
          if conflict then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: env_secret.id: "
                 ^ r.es_id))
          else
            let* () = daemon_fk_project call r in
            daemon_put call r)

let remove db ~scope_key ~name =
  match Duck_client.socket () with
  | None -> remove_embedded db ~scope_key ~name
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_get call
              [ ("scope_key", Duck_db.Text scope_key);
                ("name", Duck_db.Text name) ]
          in
          let* payloads =
            Duck_client.apply_ops call
              [ Duck_client.delete_keys_op "env_secret"
                  [ ("scope_key", Duck_db.Text scope_key);
                    ("name", Duck_db.Text name) ] ]
          in
          match payloads with
          | [ payload ] -> (
              match Duck_client.count_of_payload payload with
              | Some n -> Ok (n > 0)
              | None ->
                  Error
                    (Duck_db.classified Duck_db.Other_error
                       "malformed delete reply"))
          | _ ->
              Error
                (Duck_db.classified Duck_db.Other_error
                   "malformed delete reply"))

let delete_project db project_id =
  match Duck_client.socket () with
  | None -> delete_project_embedded db project_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_get call
              [ ("project_id", Duck_db.Text project_id) ]
          in
          let* payloads =
            Duck_client.apply_ops call
              [ Duck_client.delete_keys_op "env_secret"
                  [ ("project_id", Duck_db.Text project_id) ] ]
          in
          match payloads with
          | [ payload ] -> (
              match Duck_client.count_of_payload payload with
              | Some n -> Ok (n > 0)
              | None ->
                  Error
                    (Duck_db.classified Duck_db.Other_error
                       "malformed delete reply"))
          | _ ->
              Error
                (Duck_db.classified Duck_db.Other_error
                   "malformed delete reply"))
