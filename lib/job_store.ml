(* job rows, duck-db phase 13.

   No OCaml caller reads or writes this table yet (background
   jobs are in-memory only; only the sqlite schema and
   migrations mention job), so this module is the wiring point,
   like account_state in phase 4: insert/upsert/get/
   list_by_session/update/delete dispatch on the shared
   [--db duck|sqlite] backend.  Explicit sqlite behaviour is the
   plain SQL below; [--db duck] stores rows in the shared duck
   file.  The schema has no FK (session_id included), so
   nothing cascades on either path; remove_session still
   deletes duck job rows for the removed session explicitly.
   List order is defined here (no caller defines one):
   time_created ASC, notification_id ASC on both paths.

   Phase 133: classified twins throughout -- a corrupt
   job segment no longer reads as a silent None / [].
   Read shapes kept, write results keep their verbatim
   message. *)

type row = Duck_db.job_row

let columns =
  [ "notification_id"; "id"; "session_id"; "child_session_id";
    "kind"; "title"; "status"; "output"; "error"; "recovery";
    "time_created"; "time_updated" ]

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "job" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let duck_write (db : Sqlite_store.t) f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist "job" state;
            Ok v
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let duck_read (db : Sqlite_store.t) label f default =
  with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf "job duck backend: %s failed: %s\n%!"
              label e.Duck_db.message;
            default)

let row_of_sql = function
  | [ Some notification_id; Some id; Some session_id; child;
      Some kind; title; Some status; output; error; Some recovery;
      Some created; Some updated ] ->
      let num s = Option.value (Int64.of_string_opt s) ~default:0L in
      Some
        { Duck_db.jb_notification_id = notification_id; jb_id = id;
          jb_session_id = session_id; jb_child_session_id = child;
          jb_kind = kind; jb_title = title; jb_status = status;
          jb_output = output; jb_error = error;
          jb_recovery = recovery; jb_created = num created;
          jb_updated = num updated }
  | _ -> None

let values_sql r =
  String.concat ", "
    [ Sqlite_store.sql_text r.Duck_db.jb_notification_id;
      Sqlite_store.sql_text r.jb_id;
      Sqlite_store.sql_text r.jb_session_id;
      Sqlite_store.sql_text_opt r.jb_child_session_id;
      Sqlite_store.sql_text r.jb_kind;
      Sqlite_store.sql_text_opt r.jb_title;
      Sqlite_store.sql_text r.jb_status;
      Sqlite_store.sql_text_opt r.jb_output;
      Sqlite_store.sql_text_opt r.jb_error;
      Sqlite_store.sql_text r.jb_recovery;
      Int64.to_string r.jb_created; Int64.to_string r.jb_updated ]

let insert_sql r =
  "INSERT INTO job (notification_id, id, session_id, \
   child_session_id, kind, title, status, output, error, \
   recovery, time_created, time_updated) VALUES ("
  ^ values_sql r ^ ")"

(* Plain INSERT: duplicate notification_id errors, both paths. *)
let insert_embedded (db : Sqlite_store.t) row =
  duck_write db (fun duck -> Duck_db.job_insert_classified duck row)

(* ON CONFLICT(notification_id) DO UPDATE of every column
   except the PK and time_created (first write wins). *)
let upsert_embedded (db : Sqlite_store.t) row =
  duck_write db (fun duck -> Duck_db.job_upsert_classified duck row)

let get_embedded (db : Sqlite_store.t) notification_id =
  duck_read db "get"
    (fun duck -> Duck_db.job_get_classified duck notification_id)
    None

let list_by_session_embedded (db : Sqlite_store.t) session_id =
  duck_read db "list"
    (fun duck ->
      Duck_db.job_list_session_classified duck session_id)
    []

(* UPDATE status/output/error (+ time_updated = now); output
   and error are full new values, None clears.  Ok true iff a
   row matched. *)
let update_embedded (db : Sqlite_store.t) notification_id ~status ~output ~error =
  let now = Sqlite_store.now_ms () in
  duck_write db (fun duck ->
      Duck_db.job_update_classified duck notification_id ~status
        ~output ~error ~now_ms:now)

let delete_embedded (db : Sqlite_store.t) notification_id =
  duck_write db (fun duck ->
      Duck_db.job_delete_classified duck notification_id)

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
      Printf.eprintf "job duck daemon: %s failed: %s\n%!" label
        e.Duck_db.message;
      default

let daemon_rows call =
  Duck_client.rows call "job" Duck_db.job_columns
    Duck_db.job_row_of_cells

let insert db row =
  match Duck_client.socket () with
  | None -> insert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified (Duck_db.job_cells row)
          in
          let* rows = daemon_rows call in
          if
            List.exists
              (fun r ->
                r.Duck_db.jb_notification_id
                = row.jb_notification_id)
              rows
          then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: \
                   job.notification_id: "
                 ^ row.jb_notification_id))
          else
            Duck_client.apply call
              [ Duck_client.put_op "job" (Duck_db.job_cells row) ])

let upsert db row =
  match Duck_client.socket () with
  | None -> upsert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified (Duck_db.job_cells row)
          in
          let* rows = daemon_rows call in
          let row =
            match
              List.find_opt
                (fun r ->
                  r.Duck_db.jb_notification_id
                  = row.jb_notification_id)
                rows
            with
            | Some old -> { row with jb_created = old.jb_created }
            | None -> row
          in
          Duck_client.apply call
            [ Duck_client.replace_op "job" [ "notification_id" ]
                (Duck_db.job_cells row) ])

let get db notification_id =
  match Duck_client.socket () with
  | None -> get_embedded db notification_id
  | Some sock ->
      daemon_read db sock "get"
        (fun call ->
          Result.map
            (List.find_opt (fun r ->
                 r.Duck_db.jb_notification_id = notification_id))
            (daemon_rows call))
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
                     r.Duck_db.jb_session_id = session_id)
              |> List.sort (fun a b ->
                     match
                       Int64.compare a.Duck_db.jb_created
                         b.jb_created
                     with
                     | 0 ->
                         String.compare a.jb_notification_id
                           b.jb_notification_id
                     | n -> n))
            (daemon_rows call))
        []

let update db notification_id ~status ~output ~error =
  match Duck_client.socket () with
  | None -> update_embedded db notification_id ~status ~output ~error
  | Some sock ->
      let now = Sqlite_store.now_ms () in
      daemon_write db sock (fun call ->
          let probe =
            [ Duck_db.Text status;
              (match output with
               | Some s -> Duck_db.Text s
               | None -> Duck_db.Null);
              (match error with
               | Some s -> Duck_db.Text s
               | None -> Duck_db.Null) ]
          in
          let* () = Duck_db.check_cells_classified probe in
          let* rows = daemon_rows call in
          match
            List.find_opt
              (fun r ->
                r.Duck_db.jb_notification_id = notification_id)
              rows
          with
          | None -> Ok false
          | Some r ->
              let* () =
                Duck_client.apply call
                  [ Duck_client.replace_op "job"
                      [ "notification_id" ]
                      (Duck_db.job_cells
                         { r with jb_status = status;
                           jb_output = output; jb_error = error;
                           jb_updated = now }) ]
              in
              Ok true)

let delete db notification_id =
  match Duck_client.socket () with
  | None -> delete_embedded db notification_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ = daemon_rows call in
          Result.map (fun n -> n > 0)
            (Duck_client.apply_count call
               [ Duck_client.delete_keys_op "job"
                   [ ("notification_id",
                      Duck_db.Text notification_id) ] ]))
