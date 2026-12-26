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
   refusal persists nothing.

   Phase 188: thin-client dispatch under
   OPENCODE_DUCK_DAEMON (server_gap persist/load ride
   this module, so they route too); unreachable/wrong-db
   keeps [] / Error Invalid shapes, never a silent
   embedded fallback. *)

type artifact_row = Duck_domain.artifact_row
type automation_row = Duck_domain.automation_row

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
  [ Some r.Duck_domain.art_id; Some r.art_project_id; r.art_session_id;
    Some r.art_directory; Some r.art_provider; Some r.art_title;
    Some r.art_entry; Some r.art_url; r.art_visibility;
    r.art_destination; r.art_manifest; r.art_receipt;
    i64 r.art_created; i64 r.art_updated ]

let artifact_of_cells = function
  | [ Some id; Some project_id; session_id; Some directory;
      Some provider; Some title; Some entry; Some url; visibility;
      destination; manifest; receipt; Some created; Some updated ] ->
      Some
        { Duck_domain.art_id = id; art_project_id = project_id;
          art_session_id = session_id; art_directory = directory;
          art_provider = provider; art_title = title;
          art_entry = entry; art_url = url;
          art_visibility = visibility; art_destination = destination;
          art_manifest = manifest; art_receipt = receipt;
          art_created = num created; art_updated = num updated }
  | _ -> None

let artifact_put_embedded (db : Sqlite_store.t) row =
  duck_write db "artifact" (fun duck ->
      Duck_domain.artifact_put_classified duck row)

let artifact_delete_embedded (db : Sqlite_store.t) id =
  duck_write db "artifact" (fun duck ->
      Duck_domain.artifact_delete_classified duck id)

let artifact_list_embedded (db : Sqlite_store.t) =
  with_duck db (fun state ->
      if state.broken <> None then []
      else
        match Duck_domain.artifact_list_classified state.duck with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "artifact duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

(* ---- automation ---- *)

let automation_cells r : string option list =
  let i64 n = Some (Int64.to_string n) in
  let i64o = Option.map Int64.to_string in
  [ Some r.Duck_domain.aut_id; Some r.aut_project_id; r.aut_session_id;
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
        { Duck_domain.aut_id = id; aut_project_id = project_id;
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

let automation_put_embedded (db : Sqlite_store.t) row =
  duck_write db "automation" (fun duck ->
      Duck_domain.automation_put_classified duck row)

let automation_delete_embedded (db : Sqlite_store.t) id =
  duck_write db "automation" (fun duck ->
      Duck_domain.automation_delete_classified duck id)

let automation_list_embedded (db : Sqlite_store.t) =
  with_duck db (fun state ->
      if state.broken <> None then []
      else
        match Duck_domain.automation_list_classified state.duck with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "automation duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

(* ---- Phase 188: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_artifact_rows call =
  Duck_client.rows call "artifact" Duck_db.artifact_columns
    Duck_domain.artifact_row_of_cells

let daemon_automation_rows call =
  Duck_client.rows call "automation" Duck_db.automation_columns
    Duck_domain.automation_row_of_cells

let daemon_write (db : Sqlite_store.t) sock f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok v -> Ok v
  | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message)

let daemon_list (db : Sqlite_store.t) sock family f =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok rows -> rows
  | Error e ->
      Printf.eprintf "%s duck daemon: list failed: %s\n%!" family
        e.Duck_db.message;
      []

let artifact_put db row =
  match Duck_client.socket () with
  | None -> artifact_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.artifact_cells row)
          in
          let* _ =
            Duck_client.get_row call "artifact"
              Duck_db.artifact_columns
              [ ("id", Duck_db.Text row.Duck_domain.art_id) ]
          in
          Duck_client.apply call
            [ Duck_client.replace_op "artifact" [ "id" ]
                (Duck_domain.artifact_cells row) ])

let artifact_delete db id =
  match Duck_client.socket () with
  | None -> artifact_delete_embedded db id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            Duck_client.get_row call "artifact"
              Duck_db.artifact_columns [ ("id", Duck_db.Text id) ]
          in
          Result.map (fun n -> n > 0)
            (Duck_client.apply_count call
               [ Duck_client.delete_keys_op "artifact"
                   [ ("id", Duck_db.Text id) ] ]))

let artifact_list db =
  match Duck_client.socket () with
  | None -> artifact_list_embedded db
  | Some sock ->
      daemon_list db sock "artifact" (fun call ->
          Result.map
            (List.sort (fun a b ->
                 match
                   Int64.compare b.Duck_domain.art_updated
                     a.art_updated
                 with
                 | 0 -> String.compare a.art_id b.art_id
                 | n -> n))
            (daemon_artifact_rows call))

let automation_put db row =
  match Duck_client.socket () with
  | None -> automation_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.automation_cells row)
          in
          let* _ =
            Duck_client.get_row call "automation"
              Duck_db.automation_columns
              [ ("id", Duck_db.Text row.Duck_domain.aut_id) ]
          in
          Duck_client.apply call
            [ Duck_client.replace_op "automation" [ "id" ]
                (Duck_domain.automation_cells row) ])

let automation_delete db id =
  match Duck_client.socket () with
  | None -> automation_delete_embedded db id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            Duck_client.get_row call "automation"
              Duck_db.automation_columns [ ("id", Duck_db.Text id) ]
          in
          Result.map (fun n -> n > 0)
            (Duck_client.apply_count call
               [ Duck_client.delete_keys_op "automation"
                   [ ("id", Duck_db.Text id) ] ]))

let automation_list db =
  match Duck_client.socket () with
  | None -> automation_list_embedded db
  | Some sock ->
      daemon_list db sock "automation" (fun call ->
          Result.map
            (List.sort (fun a b ->
                 match
                   Int64.compare a.Duck_domain.aut_created
                     b.aut_created
                 with
                 | 0 -> String.compare a.aut_id b.aut_id
                 | n -> n))
            (daemon_automation_rows call))
