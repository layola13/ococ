(* Workspace rows (workspace table), duck-db phase 10.

   No OCaml caller reads or writes this table yet (only the
   sqlite schema and migrations mention it), so this module is
   the wiring point, like account_state in phase 4:
   [get]/[all]/[upsert]/[touch]/[remove] dispatch on the shared
   [--db duck|sqlite] backend.  Explicit sqlite behaviour is the
   plain SQL below; [--db duck] stores rows in the shared duck
   file.  The current workspace schema has no FK; session_v2
   workspace_id is a plain text column with no REFERENCES, so
   nothing cascades either way (docs/DUCK-DB.md).

   Phase 133: classified twins throughout -- a corrupt
   workspace segment no longer reads as a silent None /
   []; read shapes kept, failures log to stderr, write
   drops keep their verbatim message.

   Phase 188: thin-client dispatch -- under
   OPENCODE_DUCK_DAEMON every entry rides the daemon
   frame protocol (whole-table row_list reads, composite
   writes in one daemon transaction); unset keeps the
   embedded path.  Unreachable/wrong-db keeps the
   embedded shapes (None / [] / dropped write) with an
   explicit stderr line, never a silent embedded
   fallback. *)

type row = Duck_db.workspace_row

let with_workspace (db : Sqlite_store.t) f =
  Duck_backend.with_duck "workspace" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let row_of_sql = function
  | [ Some ws_id; Some ws_provider; ws_binding; created; last_used ] ->
      let int64_0 = function
        | Some s -> Option.value (Int64.of_string_opt s) ~default:0L
        | None -> 0L
      in
      Some
        { Duck_db.ws_id; ws_provider; ws_binding;
          ws_created_at = int64_0 created;
          ws_last_used_at = int64_0 last_used }
  | _ -> None

let columns =
  [ "id"; "provider"; "binding"; "created_at"; "last_used_at" ]

let get_embedded (db : Sqlite_store.t) id =
  with_workspace db (fun state ->
      if state.broken <> None then None
      else
        match Duck_db.workspace_get_classified state.duck id with
        | Ok row -> row
        | Error e ->
            Printf.eprintf
              "workspace duck backend: get failed: %s\n%!"
              e.Duck_db.message;
            None)

let all_embedded (db : Sqlite_store.t) =
  with_workspace db (fun state ->
      if state.broken <> None then []
      else
        match Duck_db.workspace_all_classified state.duck with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "workspace duck backend: all failed: %s\n%!"
              e.Duck_db.message;
            [])

(* Insert or update by id; created_at of an existing row is
   kept on both paths. *)
let upsert_embedded (db : Sqlite_store.t) row =
  with_workspace db (fun state ->
      if state.broken = None then
        match Duck_db.workspace_upsert_classified state.duck row with
        | Ok () -> Duck_backend.persist "workspace" state
        | Error e ->
            Printf.eprintf
              "workspace duck backend: upsert dropped: %s\n%!"
              e.Duck_db.message)

let touch_embedded (db : Sqlite_store.t) id =
  let now_ms = Int64.of_float (Unix.gettimeofday () *. 1000.) in
  with_workspace db (fun state ->
      if state.broken = None then
        match
          Duck_db.workspace_touch_classified state.duck id now_ms
        with
        | Ok _ -> Duck_backend.persist "workspace" state
        | Error e ->
            Printf.eprintf
              "workspace duck backend: touch dropped: %s\n%!"
              e.Duck_db.message)

let remove_embedded (db : Sqlite_store.t) id =
  with_workspace db (fun state ->
      if state.broken = None then
        match Duck_db.workspace_delete_classified state.duck id with
        | Ok _ -> Duck_backend.persist "workspace" state
        | Error e ->
            Printf.eprintf
              "workspace duck backend: delete dropped: %s\n%!"
              e.Duck_db.message)

(* ---- Phase 188: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_rows call =
  Duck_client.rows call "workspace" Duck_db.workspace_columns
    Duck_db.workspace_row_of_cells

let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "workspace duck daemon: %s failed: %s\n%!"
        label e.Duck_db.message;
      default

let daemon_drop (db : Sqlite_store.t) sock label f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok () -> ()
  | Error e ->
      Printf.eprintf "workspace duck daemon: %s dropped: %s\n%!"
        label e.Duck_db.message

let get db id =
  match Duck_client.socket () with
  | None -> get_embedded db id
  | Some sock ->
      daemon_read db sock "get"
        (fun call ->
          Result.map
            (List.find_opt (fun r -> r.Duck_db.ws_id = id))
            (daemon_rows call))
        None

let all db =
  match Duck_client.socket () with
  | None -> all_embedded db
  | Some sock -> daemon_read db sock "all" daemon_rows []

let upsert db row =
  match Duck_client.socket () with
  | None -> upsert_embedded db row
  | Some sock ->
      daemon_drop db sock "upsert" (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_db.workspace_cells row)
          in
          let* rows = daemon_rows call in
          let row =
            match
              List.find_opt
                (fun r -> r.Duck_db.ws_id = row.ws_id)
                rows
            with
            | Some old ->
                { row with ws_created_at = old.ws_created_at }
            | None -> row
          in
          Duck_client.apply call
            [ Duck_client.replace_op "workspace" [ "id" ]
                (Duck_db.workspace_cells row) ])

let touch db id =
  match Duck_client.socket () with
  | None -> touch_embedded db id
  | Some sock ->
      let now_ms =
        Int64.of_float (Unix.gettimeofday () *. 1000.)
      in
      daemon_drop db sock "touch" (fun call ->
          let* rows = daemon_rows call in
          match
            List.find_opt (fun r -> r.Duck_db.ws_id = id) rows
          with
          | None -> Ok ()
          | Some row ->
              Duck_client.apply call
                [ Duck_client.replace_op "workspace" [ "id" ]
                    (Duck_db.workspace_cells
                       { row with ws_last_used_at = now_ms }) ])

let remove db id =
  match Duck_client.socket () with
  | None -> remove_embedded db id
  | Some sock ->
      daemon_drop db sock "delete" (fun call ->
          let* _ = daemon_rows call in
          Duck_client.apply call
            [ Duck_client.delete_keys_op "workspace"
                [ ("id", Duck_db.Text id) ] ])
