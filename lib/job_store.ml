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
   time_created ASC, notification_id ASC on both paths. *)

type row = Duck_db.job_row

let columns =
  [ "notification_id"; "id"; "session_id"; "child_session_id";
    "kind"; "title"; "status"; "output"; "error"; "recovery";
    "time_created"; "time_updated" ]

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "job" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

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
let insert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Invalid "duck backend broken")
        else
          match Duck_db.job_insert state.duck row with
          | Ok () ->
              Duck_backend.persist "job" state;
              Ok ()
          | Error msg -> Error (Sqlite_store.Invalid msg))
  else
    match Sqlite_store.exec db (insert_sql row ^ ";") with
    | Ok _ -> Ok ()
    | Error _ as e -> e

(* ON CONFLICT(notification_id) DO UPDATE of every column
   except the PK and time_created (first write wins). *)
let upsert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Invalid "duck backend broken")
        else
          match Duck_db.job_upsert state.duck row with
          | Ok () ->
              Duck_backend.persist "job" state;
              Ok ()
          | Error msg -> Error (Sqlite_store.Invalid msg))
  else
    match
      Sqlite_store.exec db
        (insert_sql row
        ^ " ON CONFLICT(notification_id) DO UPDATE SET id = \
           excluded.id, session_id = excluded.session_id, \
           child_session_id = excluded.child_session_id, kind = \
           excluded.kind, title = excluded.title, status = \
           excluded.status, output = excluded.output, error = \
           excluded.error, recovery = excluded.recovery, \
           time_updated = excluded.time_updated;")
    with
    | Ok _ -> Ok ()
    | Error _ as e -> e

let get (db : Sqlite_store.t) notification_id =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then None
        else Duck_db.job_get state.duck notification_id)
  else
    match
      Sqlite_store.query_one db columns
        ("FROM job WHERE notification_id = "
        ^ Sqlite_store.sql_text notification_id)
    with
    | Ok (Some cells) -> row_of_sql cells
    | _ -> None

let list_by_session (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else Duck_db.job_list_session state.duck session_id)
  else
    match
      Sqlite_store.query db columns
        ("FROM job WHERE session_id = "
        ^ Sqlite_store.sql_text session_id
        ^ " ORDER BY time_created ASC, notification_id ASC")
    with
    | Ok rows -> List.filter_map row_of_sql rows
    | Error _ -> []

(* UPDATE status/output/error (+ time_updated = now); output
   and error are full new values, None clears.  Ok true iff a
   row matched. *)
let update (db : Sqlite_store.t) notification_id ~status ~output ~error =
  let now = Sqlite_store.now_ms () in
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Invalid "duck backend broken")
        else
          match
            Duck_db.job_update state.duck notification_id ~status
              ~output ~error ~now_ms:now
          with
          | Ok matched ->
              Duck_backend.persist "job" state;
              Ok matched
          | Error msg -> Error (Sqlite_store.Invalid msg))
  else
    let matched = get db notification_id <> None in
    match
      Sqlite_store.exec db
        ("UPDATE job SET status = " ^ Sqlite_store.sql_text status
        ^ ", output = " ^ Sqlite_store.sql_text_opt output
        ^ ", error = " ^ Sqlite_store.sql_text_opt error
        ^ ", time_updated = " ^ Int64.to_string now
        ^ " WHERE notification_id = "
        ^ Sqlite_store.sql_text notification_id ^ ";")
    with
    | Ok _ -> Ok matched
    | Error _ as e -> e

let delete (db : Sqlite_store.t) notification_id =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Invalid "duck backend broken")
        else
          match Duck_db.job_delete state.duck notification_id with
          | Ok matched ->
              Duck_backend.persist "job" state;
              Ok matched
          | Error msg -> Error (Sqlite_store.Invalid msg))
  else
    let matched = get db notification_id <> None in
    match
      Sqlite_store.exec db
        ("DELETE FROM job WHERE notification_id = "
        ^ Sqlite_store.sql_text notification_id ^ ";")
    with
    | Ok _ -> Ok matched
    | Error _ as e -> e
