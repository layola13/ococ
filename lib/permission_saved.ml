(* Saved permission rules (permission table), duck-db phase 5.

   Dispatches on the shared [--db duck|sqlite] backend like
   kv/machine/account_state: explicit sqlite SQL unchanged,
   [--db duck] stores rows in the shared duck file.

   Phase 116: every duck call goes through the classified
   twins (phases 91/101) -- a corrupt permission segment no
   longer reads as a silent [] (saved permissions
   re-prompting with no trace) and the FK probe is a
   classified parent check, so a corrupt project segment
   reports its corruption instead of a plain FK failure.
   Read shape kept ([]), unit writes keep their historical
   dropped-message wording, failures log to stderr, a
   classified refusal persists nothing. *)

type row = Duck_db.permission_row

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_project_classified duck id =
  match Duck_db.project_get_classified duck id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "permission" "project_id" "project"
  | Error _ as e -> e

let list (db : Sqlite_store.t) project_id =
  if Duck_backend.enabled () then
    Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken <> None then []
        else
          match
            Duck_db.permission_list_classified state.duck project_id
          with
          | Ok rows -> rows
          | Error e ->
              Printf.eprintf
                "permission duck backend: list failed: %s\n%!"
                e.Duck_db.message;
              [])
  else
    match
      Sqlite_store.query db
        [ "id"; "project_id"; "action"; "resource"; "time_created";
          "time_updated" ]
        (Printf.sprintf
           "FROM permission WHERE project_id = %s ORDER BY \
            time_created ASC"
           (Sqlite_store.sql_text project_id))
    with
    | Ok rows ->
        List.filter_map
          (function
            | [ Some id; Some project; Some action; Some resource;
                created; updated ] ->
                let num = function
                  | Some s -> Option.value (Int64.of_string_opt s) ~default:0L
                  | None -> 0L
                in
                Some
                  { Duck_db.p_id = id; p_project_id = project;
                    p_action = action; p_resource = resource;
                    p_created = num created; p_updated = num updated }
            | _ -> None)
          rows
    | Error _ -> []

let insert_ignore (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken = None then
          match
            Result.bind
              (fk_project_classified state.duck
                 row.Duck_db.p_project_id)
              (fun () ->
                Duck_db.permission_insert_ignore_classified state.duck
                  row)
          with
          | Ok () -> Duck_backend.persist "permission" state
          | Error e ->
              Printf.eprintf "permission duck backend: insert dropped: %s\n%!"
                e.Duck_db.message)
  else
    ignore
      (Sqlite_store.exec db
         (Printf.sprintf
            "INSERT OR IGNORE INTO permission (id, project_id, action, \
             resource, time_created, time_updated) VALUES (%s, %s, %s, \
             %s, %Ld, %Ld);"
            (Sqlite_store.sql_text row.Duck_db.p_id)
            (Sqlite_store.sql_text row.p_project_id)
            (Sqlite_store.sql_text row.p_action)
            (Sqlite_store.sql_text row.p_resource) row.p_created
            row.p_updated))

let update (db : Sqlite_store.t) ~id ~action ~resource =
  let now_ms = Int64.of_float (Unix.gettimeofday () *. 1000.) in
  if Duck_backend.enabled () then
    Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken = None then
          match
            Duck_db.permission_update_classified state.duck ~id ~action
              ~resource ~now_ms
          with
          | Ok () -> Duck_backend.persist "permission" state
          | Error e ->
              Printf.eprintf "permission duck backend: update dropped: %s\n%!"
                e.Duck_db.message)
  else
    ignore
      (Sqlite_store.exec db
         (Printf.sprintf
            "UPDATE permission SET action = %s, resource = %s, \
             time_updated = %Ld WHERE id = %s;"
            (Sqlite_store.sql_text action)
            (Sqlite_store.sql_text resource) now_ms
            (Sqlite_store.sql_text id)))

let remove (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken = None then
          match Duck_db.permission_delete_classified state.duck id with
          | Ok _ -> Duck_backend.persist "permission" state
          | Error e ->
              Printf.eprintf "permission duck backend: delete dropped: %s\n%!"
                e.Duck_db.message)
  else
    ignore
      (Sqlite_store.exec db
         (Printf.sprintf "DELETE FROM permission WHERE id = %s;"
            (Sqlite_store.sql_text id)))
