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
   kept, write results keep their verbatim message.

   Phase 188: thin-client dispatch under
   OPENCODE_DUCK_DAEMON (FK pre-check with the embedded
   message, duplicate-id UNIQUE refusal, composite
   writes in one daemon transaction); unreachable/
   wrong-db keeps None / [] / Error Invalid shapes,
   never a silent embedded fallback. *)

type row = Duck_domain.event_row

let columns = Duck_db.event_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "event" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let row_of_sql = function
  | [ Some id; Some aggregate; Some seq; Some created; Some type_;
      Some data ] ->
      let num s = Option.value (Int64.of_string_opt s) ~default:0L in
      Some
        { Duck_domain.ev_id = id; ev_aggregate_id = aggregate;
          ev_seq = num seq; ev_created = num created;
          ev_type = type_; ev_data = data }
  | _ -> None

let insert_sql r =
  "INSERT INTO event (id, aggregate_id, seq, created, type, \
   data) VALUES ("
  ^ String.concat ", "
      [ Sqlite_store.sql_text r.Duck_domain.ev_id;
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

let insert_embedded (db : Sqlite_store.t) row =
  duck_write db (fun duck ->
      Result.bind
        (fk_event_sequence_classified duck
           row.Duck_domain.ev_aggregate_id)
        (fun () -> Duck_domain.event_insert_classified duck row))

let get_embedded (db : Sqlite_store.t) id =
  duck_read db "get"
    (fun duck -> Duck_domain.event_get_classified duck id)
    None

let list_by_aggregate_embedded (db : Sqlite_store.t) aggregate_id =
  duck_read db "list"
    (fun duck ->
      Duck_domain.event_list_aggregate_classified duck aggregate_id)
    []

let delete_embedded (db : Sqlite_store.t) id =
  duck_write db (fun duck ->
      Duck_domain.event_delete_classified duck id)

let delete_aggregate_embedded (db : Sqlite_store.t) aggregate_id =
  duck_write db (fun duck ->
      Duck_domain.event_delete_aggregate_classified duck aggregate_id)

(* ---- Phase 188: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_rows call =
  Duck_client.rows call "event" Duck_db.event_columns
    Duck_domain.event_row_of_cells

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call id =
  Duck_client.get call "event" Duck_db.event_columns
    [ ("id", Duck_db.Text id) ] Duck_domain.event_row_of_cells

let daemon_write (db : Sqlite_store.t) sock f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok v -> Ok v
  | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message)

let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "event duck daemon: %s failed: %s\n%!" label
        e.Duck_db.message;
      default

let insert db row =
  match Duck_client.socket () with
  | None -> insert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_client.fk call ~table:"event"
              ~column:"aggregate_id" ~parent:"event_sequence"
              ~parent_columns:Duck_db.event_sequence_columns
              row.Duck_domain.ev_aggregate_id
          in
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.event_cells row)
          in
          let* existing = daemon_get call row.ev_id in
          if existing <> None then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: event.id: "
                 ^ row.ev_id))
          else
            Duck_client.apply call
              [ Duck_client.put_op "event"
                  (Duck_domain.event_cells row) ])

let get db id =
  match Duck_client.socket () with
  | None -> get_embedded db id
  | Some sock ->
      daemon_read db sock "get" (fun call -> daemon_get call id)
        None

let list_by_aggregate db aggregate_id =
  match Duck_client.socket () with
  | None -> list_by_aggregate_embedded db aggregate_id
  | Some sock ->
      daemon_read db sock "list"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter
                   (fun r ->
                     r.Duck_domain.ev_aggregate_id = aggregate_id)
              |> List.sort (fun a b ->
                     match
                       Int64.compare a.Duck_domain.ev_seq b.ev_seq
                     with
                     | 0 -> String.compare a.ev_id b.ev_id
                     | n -> n))
            (daemon_rows call))
        []

let delete db id =
  match Duck_client.socket () with
  | None -> delete_embedded db id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ = daemon_get call id in
          Result.map (fun n -> n > 0)
            (Duck_client.apply_count call
               [ Duck_client.delete_keys_op "event"
                   [ ("id", Duck_db.Text id) ] ]))

let delete_aggregate db aggregate_id =
  match Duck_client.socket () with
  | None -> delete_aggregate_embedded db aggregate_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            Duck_client.get_row call "event" Duck_db.event_columns
              [ ("aggregate_id", Duck_db.Text aggregate_id) ]
          in
          Duck_client.apply_count call
            [ Duck_client.delete_keys_op "event"
                [ ("aggregate_id", Duck_db.Text aggregate_id) ] ])
