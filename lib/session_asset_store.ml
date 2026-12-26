(* session_asset rows, duck-db phase 14.

   Real readers exist (Sqlite_store.list_session_assets /
   all_session_assets, which now dispatch here on the duck
   path); the asset_rows_sql write scripts inside sqlite_store
   still run against sqlite (they resolve blob_id/bytes via
   blob_v2 subqueries), so duck rows are written through this
   wiring point (put = INSERT OR REPLACE by id, like those
   scripts) and sqlite-written rows are invisible on the duck
   read path -- known cross-backend gap, same shape as
   phase 12/13.  FK session_id -> session_v2 CASCADE and
   blob_id -> blob_v2 SET NULL are not enforced on the duck
   side; remove_session deletes duck asset rows explicitly.
   List order: seq ASC, position ASC, id ASC (the sqlite
   readers order by seq, position; id breaks ties).

   Phase 133: classified twins throughout -- a corrupt
   session_asset segment no longer reads as a silent
   None / [], and corrupt FK parents report as
   corruption, not missing parents.  Read shapes kept,
   write results keep their verbatim message. *)

type row = Duck_domain.session_asset_row

let columns = Duck_db.session_asset_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "session_asset" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let row_of_sql = function
  | [ Some id; Some session_id; Some message_id; Some seq;
      Some position; call_id; Some source; Some type_; Some mime;
      name; Some key; blob_id; path; environment_id; bytes; width;
      height; duration_ms; text; Some created; Some updated ] ->
      let num s = Option.value (Int64.of_string_opt s) ~default:0L in
      Some
        { Duck_domain.sa_id = id; sa_session_id = session_id;
          sa_message_id = message_id; sa_seq = num seq;
          sa_position = num position; sa_call_id = call_id;
          sa_source = source; sa_type = type_; sa_mime = mime;
          sa_name = name; sa_key = key; sa_blob_id = blob_id;
          sa_path = path; sa_environment_id = environment_id;
          sa_bytes = Option.map num bytes;
          sa_width = Option.map num width;
          sa_height = Option.map num height;
          sa_duration_ms = Option.map num duration_ms;
          sa_text = text; sa_created = num created;
          sa_updated = num updated }
  | _ -> None

let int64_opt_sql = function
  | Some n -> Int64.to_string n
  | None -> "NULL"

let put_sql r =
  "INSERT OR REPLACE INTO session_asset (id, session_id, \
   message_id, seq, position, call_id, source, type, mime, \
   name, key, blob_id, path, environment_id, bytes, width, \
   height, duration_ms, text, time_created, time_updated) \
   VALUES ("
  ^ String.concat ", "
      [ Sqlite_store.sql_text r.Duck_domain.sa_id;
        Sqlite_store.sql_text r.sa_session_id;
        Sqlite_store.sql_text r.sa_message_id;
        Int64.to_string r.sa_seq; Int64.to_string r.sa_position;
        Sqlite_store.sql_text_opt r.sa_call_id;
        Sqlite_store.sql_text r.sa_source;
        Sqlite_store.sql_text r.sa_type;
        Sqlite_store.sql_text r.sa_mime;
        Sqlite_store.sql_text_opt r.sa_name;
        Sqlite_store.sql_text r.sa_key;
        Sqlite_store.sql_text_opt r.sa_blob_id;
        Sqlite_store.sql_text_opt r.sa_path;
        Sqlite_store.sql_text_opt r.sa_environment_id;
        int64_opt_sql r.sa_bytes; int64_opt_sql r.sa_width;
        int64_opt_sql r.sa_height;
        int64_opt_sql r.sa_duration_ms;
        Sqlite_store.sql_text_opt r.sa_text;
        Int64.to_string r.sa_created;
        Int64.to_string r.sa_updated ]
  ^ ")"

let duck_write (db : Sqlite_store.t) f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist "session_asset" state;
            Ok v
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let duck_read (db : Sqlite_store.t) label f default =
  with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf
              "session_asset duck backend: %s failed: %s\n%!" label
              e.Duck_db.message;
            default)

(* classified FK parent checks *)
let fk_session_classified duck session_id =
  match Duck_domain.session_v2_exists_classified duck session_id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified "session_asset" "session_id"
        "session_v2"
  | Error _ as e -> e

let fk_blob_v2_classified duck blob_id =
  match Duck_domain.blob_v2_get_classified duck blob_id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "session_asset" "blob_id" "blob_v2"
  | Error _ as e -> e

let put_embedded (db : Sqlite_store.t) row =
  duck_write db (fun duck ->
      Result.bind
        (fk_session_classified duck row.Duck_domain.sa_session_id)
        (fun () ->
          match row.sa_blob_id with
          | None -> Duck_domain.session_asset_put_classified duck row
          | Some blob_id ->
              Result.bind (fk_blob_v2_classified duck blob_id)
                (fun () ->
                  Duck_domain.session_asset_put_classified duck row)))

let get_embedded (db : Sqlite_store.t) id =
  duck_read db "get"
    (fun duck -> Duck_domain.session_asset_get_classified duck id)
    None

let list_by_session_embedded (db : Sqlite_store.t) session_id =
  duck_read db "list"
    (fun duck ->
      Duck_domain.session_asset_list_session_classified duck session_id)
    []

let delete_embedded (db : Sqlite_store.t) id =
  duck_write db (fun duck ->
      Duck_domain.session_asset_delete_classified duck id)

let delete_session_embedded (db : Sqlite_store.t) session_id =
  duck_write db (fun duck ->
      Duck_domain.session_asset_delete_session_classified duck
        session_id)

let delete_message_embedded (db : Sqlite_store.t) message_id =
  duck_write db (fun duck ->
      Duck_domain.session_asset_delete_message_classified duck
        message_id)

(* ---- Phase 185: thin-client dispatch (see
   session_part_store for the shared shape) ---- *)

let ( let* ) = Result.bind

let daemon_write (db : Sqlite_store.t) sock f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok v -> Ok v
  | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message)

let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "session_asset duck daemon: %s failed: %s\n%!"
        label e.Duck_db.message;
      default

let daemon_rows call =
  Duck_client.rows call "session_asset" columns
    Duck_domain.session_asset_row_of_cells

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call id =
  Duck_client.get call "session_asset" columns
    [ ("id", Duck_db.Text id) ] Duck_domain.session_asset_row_of_cells

let put db row =
  match Duck_client.socket () with
  | None -> put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_client.fk call ~table:"session_asset"
              ~column:"session_id" ~parent:"session_v2"
              ~parent_columns:Duck_db.session_v2_columns
              row.Duck_domain.sa_session_id
          in
          let* () =
            match row.sa_blob_id with
            | None -> Ok ()
            | Some blob_id ->
                Duck_client.fk call ~table:"session_asset"
                  ~column:"blob_id" ~parent:"blob_v2"
                  ~parent_columns:Duck_db.blob_v2_columns blob_id
          in
          let* _ = daemon_get call row.Duck_domain.sa_id in
          Duck_client.apply call
            [ Duck_client.replace_op "session_asset" [ "id" ]
                (Duck_domain.session_asset_cells row) ])

let get db id =
  match Duck_client.socket () with
  | None -> get_embedded db id
  | Some sock ->
      daemon_read db sock "get" (fun call -> daemon_get call id)
        None

let list_by_session db session_id =
  match Duck_client.socket () with
  | None -> list_by_session_embedded db session_id
  | Some sock ->
      daemon_read db sock "list"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter (fun r ->
                     r.Duck_domain.sa_session_id = session_id)
              |> List.sort (fun a b ->
                     match
                       Int64.compare a.Duck_domain.sa_seq b.sa_seq
                     with
                     | 0 -> (
                         match
                           Int64.compare a.sa_position
                             b.sa_position
                         with
                         | 0 -> String.compare a.sa_id b.sa_id
                         | n -> n)
                     | n -> n))
            (daemon_rows call))
        []

let daemon_delete_count db sock pairs =
  daemon_write db sock (fun call ->
      let* _ = Duck_client.get_row call "session_asset" columns pairs in
      Duck_client.apply_count call
        [ Duck_client.delete_keys_op "session_asset" pairs ])

let delete db id =
  match Duck_client.socket () with
  | None -> delete_embedded db id
  | Some sock ->
      Result.map (fun n -> n > 0)
        (daemon_delete_count db sock [ ("id", Duck_db.Text id) ])

let delete_session db session_id =
  match Duck_client.socket () with
  | None -> delete_session_embedded db session_id
  | Some sock ->
      daemon_delete_count db sock
        [ ("session_id", Duck_db.Text session_id) ]

let delete_message db message_id =
  match Duck_client.socket () with
  | None -> delete_message_embedded db message_id
  | Some sock ->
      daemon_delete_count db sock
        [ ("message_id", Duck_db.Text message_id) ]
