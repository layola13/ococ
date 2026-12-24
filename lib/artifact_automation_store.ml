(* artifact / automation rows, duck-db phase 15.

   Real callers are server_gap persist/delete/load (INSERT OR
   REPLACE write-through, load list order artifact
   time_updated DESC, id ASC / automation time_created ASC,
   id ASC); those now dispatch here.  Explicit sqlite
   behaviour is the plain SQL below; [--db duck] stores rows
   in the shared duck file.  automation_rewake's JOIN over
   automation/session_inbox/session_v2 dispatches to a duck
   in-memory join since phase 19.  Artifact snapshot files and
   automation runtime state are untouched.  Over-bound cells
   (manifest/receipt/trigger/action/state JSON over the 1MiB
   duck cell bound) error on the duck path and keep the old
   row; callers log and drop, never truncate.

   Phase 117: every duck call goes through the classified
   twins (phases 92/105) -- a corrupt artifact/automation
   segment no longer lists as a silent [] (artifacts and
   automations with their run state vanishing with no
   trace).  Read shape kept ([]), write results keep their
   verbatim message, failures log to stderr, a classified
   refusal persists nothing. *)

type artifact_row = Duck_db.artifact_row
type automation_row = Duck_db.automation_row

let artifact_columns = Duck_db.artifact_columns
let automation_columns = Duck_db.automation_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "artifact_automation" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let duck_write (db : Sqlite_store.t) label f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist label state;
            Ok v
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let exec_ok (db : Sqlite_store.t) sql =
  match Sqlite_store.exec db sql with
  | Ok _ -> Ok ()
  | Error _ as e -> e

let num s = Option.value (Int64.of_string_opt s) ~default:0L
let num_opt = Option.map num

(* VALUES list from string-option cells; [int_cols] render bare *)
let values_sql int_cols cells =
  cells
  |> List.mapi (fun i cell ->
         match cell with
         | None -> "NULL"
         | Some v when List.mem i int_cols -> v
         | Some v -> Sqlite_store.sql_text v)
  |> String.concat ", "

let insert_replace_sql table columns int_cols cells =
  "INSERT OR REPLACE INTO " ^ table ^ " ("
  ^ String.concat ", " columns
  ^ ") VALUES (" ^ values_sql int_cols cells ^ ");"

(* ---- artifact ---- *)

let artifact_cells r : string option list =
  let i64 n = Some (Int64.to_string n) in
  [ Some r.Duck_db.art_id; Some r.art_project_id; r.art_session_id;
    Some r.art_directory; Some r.art_provider; Some r.art_title;
    Some r.art_entry; Some r.art_url; r.art_visibility;
    r.art_destination; r.art_manifest; r.art_receipt;
    i64 r.art_created; i64 r.art_updated ]

let artifact_of_cells = function
  | [ Some id; Some project_id; session_id; Some directory;
      Some provider; Some title; Some entry; Some url; visibility;
      destination; manifest; receipt; Some created; Some updated ] ->
      Some
        { Duck_db.art_id = id; art_project_id = project_id;
          art_session_id = session_id; art_directory = directory;
          art_provider = provider; art_title = title;
          art_entry = entry; art_url = url;
          art_visibility = visibility; art_destination = destination;
          art_manifest = manifest; art_receipt = receipt;
          art_created = num created; art_updated = num updated }
  | _ -> None

let artifact_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "artifact" (fun duck ->
        Duck_db.artifact_put_classified duck row)
  else
    exec_ok db
      (insert_replace_sql "artifact" artifact_columns [ 12; 13 ]
         (artifact_cells row))

let artifact_delete (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_write db "artifact" (fun duck ->
        Duck_db.artifact_delete_classified duck id)
  else
    let matched =
      match
        Sqlite_store.query_one db [ "id" ]
          ("FROM artifact WHERE id = " ^ Sqlite_store.sql_text id)
      with
      | Ok (Some _) -> true
      | _ -> false
    in
    match
      exec_ok db
        ("DELETE FROM artifact WHERE id = "
        ^ Sqlite_store.sql_text id ^ ";")
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

let artifact_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else
          match Duck_db.artifact_list_classified state.duck with
          | Ok rows -> rows
          | Error e ->
              Printf.eprintf
                "artifact duck backend: list failed: %s\n%!"
                e.Duck_db.message;
              [])
  else
    match
      Sqlite_store.query db artifact_columns
        "FROM artifact ORDER BY time_updated DESC, id ASC"
    with
    | Ok rows -> List.filter_map artifact_of_cells rows
    | Error _ -> []

(* ---- automation ---- *)

let automation_cells r : string option list =
  let i64 n = Some (Int64.to_string n) in
  let i64o = Option.map Int64.to_string in
  [ Some r.Duck_db.aut_id; Some r.aut_project_id; r.aut_session_id;
    Some r.aut_directory; Some r.aut_name; r.aut_trigger;
    Some r.aut_tz; r.aut_action; Some r.aut_status;
    i64o r.aut_next_due_at; i64o r.aut_expires_at;
    i64 r.aut_run_count; i64 r.aut_failures;
    i64o r.aut_last_run_at; r.aut_last_message_id;
    r.aut_last_outcome; r.aut_last_output; r.aut_timeout;
    i64o r.aut_retry_at; r.aut_state; r.aut_event_position;
    i64 r.aut_created; i64 r.aut_updated ]

let automation_of_cells = function
  | [ Some id; Some project_id; session_id; Some directory;
      Some name; trigger; Some tz; action; Some status; next_due_at;
      expires_at; Some run_count; failures; last_run_at;
      last_message_id; last_outcome; last_output; timeout; retry_at;
      state; event_position; Some created; Some updated ] ->
      Some
        { Duck_db.aut_id = id; aut_project_id = project_id;
          aut_session_id = session_id; aut_directory = directory;
          aut_name = name; aut_trigger = trigger; aut_tz = tz;
          aut_action = action; aut_status = status;
          aut_next_due_at = num_opt next_due_at;
          aut_expires_at = num_opt expires_at;
          aut_run_count = num run_count;
          aut_failures =
            (match failures with Some f -> num f | None -> 0L);
          aut_last_run_at = num_opt last_run_at;
          aut_last_message_id = last_message_id;
          aut_last_outcome = last_outcome;
          aut_last_output = last_output; aut_timeout = timeout;
          aut_retry_at = num_opt retry_at; aut_state = state;
          aut_event_position = event_position;
          aut_created = num created; aut_updated = num updated }
  | _ -> None

let automation_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "automation" (fun duck ->
        Duck_db.automation_put_classified duck row)
  else
    exec_ok db
      (insert_replace_sql "automation" automation_columns
         [ 9; 10; 11; 12; 13; 18; 21; 22 ]
         (automation_cells row))

let automation_delete (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_write db "automation" (fun duck ->
        Duck_db.automation_delete_classified duck id)
  else
    let matched =
      match
        Sqlite_store.query_one db [ "id" ]
          ("FROM automation WHERE id = " ^ Sqlite_store.sql_text id)
      with
      | Ok (Some _) -> true
      | _ -> false
    in
    match
      exec_ok db
        ("DELETE FROM automation WHERE id = "
        ^ Sqlite_store.sql_text id ^ ";")
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

let automation_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else
          match Duck_db.automation_list_classified state.duck with
          | Ok rows -> rows
          | Error e ->
              Printf.eprintf
                "automation duck backend: list failed: %s\n%!"
                e.Duck_db.message;
              [])
  else
    match
      Sqlite_store.query db automation_columns
        "FROM automation ORDER BY time_created ASC, id ASC"
    with
    | Ok rows -> List.filter_map automation_of_cells rows
    | Error _ -> []
