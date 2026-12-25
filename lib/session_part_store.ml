(* session_part rows, duck-db phase 17.

   session_part(message_id, session_id, ordinal, type, call_id,
   time_created, time_updated, data), PK (message_id, ordinal),
   FKs to session_message/session_v2 ON DELETE CASCADE.
   Real SQL callers are sqlite_store's message paths
   (append/update/save split assistant parts into rows with
   the envelope keeping content: [], decode merges rows ahead
   of inline content, delete/remove clean up), stats_tools'
   tool union and session_search's FTS view/triggers.  The
   message paths dispatch inside sqlite_store itself (this
   module depends on Sqlite_store, so it cannot be called
   from there without a cycle -- same shape as
   session_asset in phase 14); this module is the row-level
   dispatch point for every other caller and for tests.
   Explicit sqlite behaviour is the plain SQL below, same
   column order and statement shapes sqlite_store emits.
   --db duck keeps the rows in the shared duck file.
   Pre-phase-17 duck message rows carry assistant parts
   inline in session_message.data with no part rows; decode
   merges part rows ahead of inline content, so both shapes
   read back, and update/save rewrite inline rows split.
   data is unbounded text in sqlite; on duck it is a Text
   cell under the 1MiB cell bound -- over-bound writes error
   honestly and keep the old rows, never truncate.  FK
   CASCADE is not enforced on duck; delete_message /
   delete_session are the explicit compensations.
   stats_tools dispatches to a duck scan since phase 19; the
   FTS view/triggers still read sqlite (known gap; the duck
   degraded search scan reads part rows directly).

   Phase 133: classified twins throughout -- a corrupt
   session_part segment no longer reads as a silent
   None / [], and corrupt FK parents report as
   corruption, not missing parents.  Read shapes kept,
   write results keep their verbatim message. *)

type row = Duck_db.session_part_row

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "session_part" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let duck_write (db : Sqlite_store.t) f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist "session_part" state;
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
              "session_part duck backend: %s failed: %s\n%!" label
              e.Duck_db.message;
            default)

(* classified FK parent checks *)
let fk_message_classified duck message_id =
  match Duck_db.session_message_get_classified duck message_id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "session_part" "message_id"
        "session_message"
  | Error _ as e -> e

let fk_session_classified duck session_id =
  match Duck_db.session_v2_exists_classified duck session_id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified "session_part" "session_id"
        "session_v2"
  | Error _ as e -> e

let num s = Option.value (Int64.of_string_opt s) ~default:0L

let columns = Duck_db.session_part_columns

let row_of_cells = function
  | [ Some message_id; Some session_id; Some ordinal; Some type_;
      call_id; Some created; Some updated; Some data ] ->
      Some
        { Duck_db.sp_message_id = message_id;
          sp_session_id = session_id;
          sp_ordinal = Int64.to_int (num ordinal);
          sp_type = type_; sp_call_id = call_id;
          sp_created = num created; sp_updated = num updated;
          sp_data = data }
  | _ -> None

let values_sql row =
  String.concat ", "
    [
      Sqlite_store.sql_text row.Duck_db.sp_message_id;
      Sqlite_store.sql_text row.sp_session_id;
      Sqlite_store.sql_int row.sp_ordinal;
      Sqlite_store.sql_text row.sp_type;
      Sqlite_store.sql_text_opt row.sp_call_id;
      Sqlite_store.sql_int64 row.sp_created;
      Sqlite_store.sql_int64 row.sp_updated;
      Sqlite_store.sql_text row.sp_data;
    ]

let insert_sql verb row =
  verb
  ^ " INTO session_part (message_id, session_id, ordinal, type, \
     call_id, time_created, time_updated, data) VALUES ("
  ^ values_sql row ^ ");"

(* plain INSERT, as part_insert_sql: duplicate PK errors *)
let insert (db : Sqlite_store.t) row =
  duck_write db (fun duck ->
      Result.bind
        (fk_message_classified duck row.Duck_db.sp_message_id)
        (fun () ->
          Result.bind
            (fk_session_classified duck row.sp_session_id)
            (fun () ->
              Duck_db.session_part_insert_classified duck row)))

(* INSERT OR REPLACE by (message_id, ordinal) *)
let put (db : Sqlite_store.t) row =
  duck_write db (fun duck ->
      Result.bind
        (fk_message_classified duck row.Duck_db.sp_message_id)
        (fun () ->
          Result.bind
            (fk_session_classified duck row.sp_session_id)
            (fun () ->
              Duck_db.session_part_put_classified duck row)))

let get (db : Sqlite_store.t) message_id ordinal =
  duck_read db "get"
    (fun duck ->
      Duck_db.session_part_get_classified duck message_id ordinal)
    None

let list_message (db : Sqlite_store.t) message_id =
  duck_read db "list"
    (fun duck ->
      Duck_db.session_part_list_message_classified duck message_id)
    []

let list_session (db : Sqlite_store.t) session_id =
  duck_read db "list"
    (fun duck ->
      Duck_db.session_part_list_session_classified duck session_id)
    []

let list (db : Sqlite_store.t) =
  duck_read db "list"
    (fun duck -> Duck_db.session_part_list_classified duck)
    []

let delete (db : Sqlite_store.t) message_id ordinal =
  duck_write db (fun duck ->
      Duck_db.session_part_delete_classified duck message_id
        ordinal)

(* FK CASCADE compensation: message delete, returns row count *)
let delete_message (db : Sqlite_store.t) message_id =
  duck_write db (fun duck ->
      Duck_db.session_part_delete_message_classified duck
        message_id)

(* FK CASCADE compensation: session delete, returns row count *)
let delete_session (db : Sqlite_store.t) session_id =
  duck_write db (fun duck ->
      Duck_db.session_part_delete_session_classified duck
        session_id)

(* update_message shape: replace every part row of one message
   in one backend operation; a rejected (over-bound) replace
   keeps the old rows whole on duck. *)
let replace_message (db : Sqlite_store.t) ~message_id rows =
  duck_write db (fun duck ->
      Duck_db.session_part_replace_message_classified duck
        ~message_id rows)
