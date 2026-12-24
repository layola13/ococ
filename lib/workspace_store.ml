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
   drops keep their verbatim message. *)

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

let get (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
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
  else
    match
      Sqlite_store.query_one db columns
        ("FROM workspace WHERE id = " ^ Sqlite_store.sql_text id)
    with
    | Ok (Some row) -> row_of_sql row
    | _ -> None

let all (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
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
  else
    match Sqlite_store.query db columns "FROM workspace" with
    | Ok rows -> List.filter_map row_of_sql rows
    | Error _ -> []

(* Insert or update by id; created_at of an existing row is
   kept on both paths. *)
let upsert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    with_workspace db (fun state ->
        if state.broken = None then
          match Duck_db.workspace_upsert_classified state.duck row with
          | Ok () -> Duck_backend.persist "workspace" state
          | Error e ->
              Printf.eprintf
                "workspace duck backend: upsert dropped: %s\n%!"
                e.Duck_db.message)
  else
    ignore
      (Sqlite_store.exec db
         (Printf.sprintf
            "INSERT INTO workspace (id, provider, binding, \
             created_at, last_used_at) VALUES (%s, %s, %s, %Ld, \
             %Ld) ON CONFLICT(id) DO UPDATE SET provider = \
             excluded.provider, binding = excluded.binding, \
             last_used_at = excluded.last_used_at;"
            (Sqlite_store.sql_text row.Duck_db.ws_id)
            (Sqlite_store.sql_text row.ws_provider)
            (Sqlite_store.sql_text_opt row.ws_binding)
            row.ws_created_at row.ws_last_used_at))

let touch (db : Sqlite_store.t) id =
  let now_ms = Int64.of_float (Unix.gettimeofday () *. 1000.) in
  if Duck_backend.enabled () then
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
  else
    ignore
      (Sqlite_store.exec db
         (Printf.sprintf
            "UPDATE workspace SET last_used_at = %Ld WHERE id = %s;"
            now_ms (Sqlite_store.sql_text id)))

let remove (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    with_workspace db (fun state ->
        if state.broken = None then
          match Duck_db.workspace_delete_classified state.duck id with
          | Ok _ -> Duck_backend.persist "workspace" state
          | Error e ->
              Printf.eprintf
                "workspace duck backend: delete dropped: %s\n%!"
                e.Duck_db.message)
  else
    ignore
      (Sqlite_store.exec db
         ("DELETE FROM workspace WHERE id = "
         ^ Sqlite_store.sql_text id ^ ";"))
