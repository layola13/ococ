(* Instruction entry/state rows, duck-db phase 12.

   Dispatches on the shared [--db duck|sqlite] backend like
   permission/event_sequence: default sqlite SQL unchanged,
   [--db duck] stores instruction_entry and instruction_state
   rows in the shared duck file.  instruction_blob (hash ->
   JSON value) is NOT wired this phase and stays in sqlite, so
   a duck instruction_state row dereferences through sqlite
   blobs (cross-backend, known gap, docs/DUCK-DB.md).  FK to
   session_v2 ON DELETE CASCADE is not enforced on the duck
   path; remove_session deletes duck rows explicitly. *)

type entry_row = Duck_db.instruction_entry_row
type state_row = Duck_db.instruction_state_row

let with_duck db f =
  Duck_backend.with_duck "instruction" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let entries db session_id =
  if Duck_backend.enabled () then
    Ok
      (with_duck db (fun state ->
           if state.broken <> None then []
           else Duck_db.instruction_entry_list state.duck session_id))
  else
    match
      Sqlite_store.query db
        [ "session_id"; "key"; "value"; "removed"; "time_created";
          "time_updated" ]
        ("FROM instruction_entry WHERE session_id = "
        ^ Sqlite_store.sql_text session_id)
    with
    | Ok rows ->
        Ok
          (List.filter_map
             (function
               | [ Some sid; Some key; value; Some removed;
                   Some created; Some updated ] ->
                   let num s =
                     Option.value (Int64.of_string_opt s) ~default:0L
                   in
                   Some
                     { Duck_db.ie_session_id = sid; ie_key = key;
                       ie_value = value;
                       ie_removed = removed = "1";
                       ie_created = num created;
                       ie_updated = num updated }
               | _ -> None)
             rows)
    | Error _ as e -> e

let entry_put db session_id key value =
  let now = Sqlite_store.now_ms () in
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Invalid "duck backend broken")
        else
          let row =
            { Duck_db.ie_session_id = session_id; ie_key = key;
              ie_value = value; ie_removed = value = None;
              ie_created = now; ie_updated = now }
          in
          match Duck_db.instruction_entry_upsert state.duck row with
          | Ok () ->
              Duck_backend.persist "instruction" state;
              Ok ()
          | Error msg -> Error (Sqlite_store.Invalid msg))
  else
    let value_sql, removed =
      match value with
      | Some text -> (Sqlite_store.sql_text text, "0")
      | None -> ("NULL", "1")
    in
    match
      Sqlite_store.exec db
        (Printf.sprintf
           "INSERT INTO instruction_entry (session_id, key, value, removed, time_created, time_updated) VALUES (%s, %s, %s, %s, %Ld, %Ld) ON CONFLICT(session_id, key) DO UPDATE SET value = excluded.value, removed = excluded.removed, time_updated = excluded.time_updated;"
           (Sqlite_store.sql_text session_id)
           (Sqlite_store.sql_text key) value_sql removed now now)
    with
    | Ok _ -> Ok ()
    | Error _ as e -> e

let entries_copy db ~parent_id ~child_id =
  let now = Sqlite_store.now_ms () in
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken = None then
          match
            Duck_db.instruction_entry_copy_session state.duck
              ~parent_id ~child_id ~now_ms:now
          with
          | Ok () -> Duck_backend.persist "instruction" state
          | Error msg ->
              Printf.eprintf
                "instruction duck backend: fork copy dropped: %s\n%!"
                msg)
  else
    ignore
      (Sqlite_store.exec db
         (Printf.sprintf
            "INSERT OR IGNORE INTO instruction_entry (session_id, key, value, removed, time_created, time_updated) SELECT %s, key, value, removed, %Ld, %Ld FROM instruction_entry WHERE session_id = %s;"
            (Sqlite_store.sql_text child_id) now now
            (Sqlite_store.sql_text parent_id)))

let state_get db session_id =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then None
        else Duck_db.instruction_state_get state.duck session_id)
  else
    match
      Sqlite_store.query_one db
        [ "epoch_start"; "through_seq"; "initial_values";
          "current_values" ]
        ("FROM instruction_state WHERE session_id = "
        ^ Sqlite_store.sql_text session_id)
    with
    | Ok (Some [ Some epoch; Some through; Some initial; Some current ])
      ->
        Some
          { Duck_db.is_session_id = session_id;
            is_epoch_start =
              Option.value (int_of_string_opt epoch) ~default:0;
            is_through_seq =
              Option.value (int_of_string_opt through) ~default:0;
            is_initial = initial; is_current = current }
    | _ -> None

let state_save_current db session_id current =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken = None then
          match
            Duck_db.instruction_state_save_current state.duck
              session_id current
          with
          | Ok () -> Duck_backend.persist "instruction" state
          | Error msg ->
              Printf.eprintf
                "instruction duck backend: state save dropped: %s\n%!"
                msg)
  else
    ignore
      (Sqlite_store.exec db
         ("INSERT INTO instruction_state (session_id, epoch_start, \
           through_seq, initial_values, current_values) VALUES ("
         ^ Sqlite_store.sql_text session_id ^ ", 0, 0, "
         ^ Sqlite_store.sql_text current ^ ", "
         ^ Sqlite_store.sql_text current
         ^ ") ON CONFLICT(session_id) DO UPDATE SET current_values = \
            excluded.current_values;"))

let state_advance db session_id epoch_start =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken = None then
          match
            Duck_db.instruction_state_advance state.duck session_id
              epoch_start
          with
          | Ok () -> Duck_backend.persist "instruction" state
          | Error msg ->
              Printf.eprintf
                "instruction duck backend: advance dropped: %s\n%!"
                msg)
  else
    ignore
      (Sqlite_store.exec db
         ("UPDATE instruction_state SET epoch_start = "
         ^ string_of_int epoch_start ^ ", through_seq = "
         ^ string_of_int epoch_start
         ^ ", initial_values = current_values WHERE session_id = "
         ^ Sqlite_store.sql_text session_id ^ ";"))

let state_insert_ignore db row =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken = None then
          match
            Duck_db.instruction_state_insert_ignore state.duck row
          with
          | Ok () -> Duck_backend.persist "instruction" state
          | Error msg ->
              Printf.eprintf
                "instruction duck backend: fork seed dropped: %s\n%!"
                msg)
  else
    ignore
      (Sqlite_store.exec db
         (Printf.sprintf
            "INSERT OR IGNORE INTO instruction_state (session_id, epoch_start, through_seq, initial_values, current_values) VALUES (%s, %d, %d, %s, %s);"
            (Sqlite_store.sql_text row.Duck_db.is_session_id)
            row.is_epoch_start row.is_through_seq
            (Sqlite_store.sql_text row.is_initial)
            (Sqlite_store.sql_text row.is_current)))
