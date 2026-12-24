(* event rows, duck-db phase 14.

   No OCaml SQL caller reads or writes the event table yet
   (durable events go through event_sequence append; only the
   schema/migrations mention event), so this module is the
   wiring point, like job in phase 13: insert/get/
   list_by_aggregate/delete/delete_aggregate dispatch on the
   shared [--db duck|sqlite] backend.  The FK aggregate_id ->
   event_sequence ON DELETE CASCADE is not enforced on the
   duck side; delete_aggregate is the explicit compensation.
   List order is defined here: seq ASC, id ASC on both paths.

   Phase 133: classified twins throughout -- a corrupt
   event segment no longer reads as a silent None / [],
   and a corrupt event_sequence parent is reported as
   corruption, not a missing FK parent.  Read shapes
   kept, write results keep their verbatim message. *)

type row = Duck_db.event_row

let columns = Duck_db.event_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "event" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let row_of_sql = function
  | [ Some id; Some aggregate; Some seq; Some created; Some type_;
      Some data ] ->
      let num s = Option.value (Int64.of_string_opt s) ~default:0L in
      Some
        { Duck_db.ev_id = id; ev_aggregate_id = aggregate;
          ev_seq = num seq; ev_created = num created;
          ev_type = type_; ev_data = data }
  | _ -> None

let insert_sql r =
  "INSERT INTO event (id, aggregate_id, seq, created, type, \
   data) VALUES ("
  ^ String.concat ", "
      [ Sqlite_store.sql_text r.Duck_db.ev_id;
        Sqlite_store.sql_text r.ev_aggregate_id;
        Int64.to_string r.ev_seq; Int64.to_string r.ev_created;
        Sqlite_store.sql_text r.ev_type;
        Sqlite_store.sql_text r.ev_data ]
  ^ ")"

let duck_write (db : Sqlite_store.t) f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist "event" state;
            Ok v
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let duck_read (db : Sqlite_store.t) label f default =
  with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf "event duck backend: %s failed: %s\n%!"
              label e.Duck_db.message;
            default)

(* classified FK parent check *)
let fk_event_sequence_classified duck aggregate_id =
  match Duck_db.event_sequence_get_classified duck aggregate_id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "event" "aggregate_id"
        "event_sequence"
  | Error _ as e -> e

let insert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db (fun duck ->
        Result.bind
          (fk_event_sequence_classified duck
             row.Duck_db.ev_aggregate_id)
          (fun () -> Duck_db.event_insert_classified duck row))
  else
    match Sqlite_store.exec db (insert_sql row ^ ";") with
    | Ok _ -> Ok ()
    | Error _ as e -> e

let get (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_read db "get"
      (fun duck -> Duck_db.event_get_classified duck id)
      None
  else
    match
      Sqlite_store.query_one db columns
        ("FROM event WHERE id = " ^ Sqlite_store.sql_text id)
    with
    | Ok (Some cells) -> row_of_sql cells
    | _ -> None

let list_by_aggregate (db : Sqlite_store.t) aggregate_id =
  if Duck_backend.enabled () then
    duck_read db "list"
      (fun duck ->
        Duck_db.event_list_aggregate_classified duck aggregate_id)
      []
  else
    match
      Sqlite_store.query db columns
        ("FROM event WHERE aggregate_id = "
        ^ Sqlite_store.sql_text aggregate_id
        ^ " ORDER BY seq ASC, id ASC")
    with
    | Ok rows -> List.filter_map row_of_sql rows
    | Error _ -> []

let delete (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_write db (fun duck ->
        Duck_db.event_delete_classified duck id)
  else
    let matched = get db id <> None in
    match
      Sqlite_store.exec db
        ("DELETE FROM event WHERE id = "
        ^ Sqlite_store.sql_text id ^ ";")
    with
    | Ok _ -> Ok matched
    | Error _ as e -> e

let delete_aggregate (db : Sqlite_store.t) aggregate_id =
  if Duck_backend.enabled () then
    duck_write db (fun duck ->
        Duck_db.event_delete_aggregate_classified duck aggregate_id)
  else
    let matched =
      List.length (list_by_aggregate db aggregate_id)
    in
    match
      Sqlite_store.exec db
        ("DELETE FROM event WHERE aggregate_id = "
        ^ Sqlite_store.sql_text aggregate_id ^ ";")
    with
    | Ok _ -> Ok matched
    | Error _ as e -> e
