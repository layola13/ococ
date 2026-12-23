(* Project rows beyond Sqlite_store.upsert_project/get_project
   (duck-db phase 10): parent-row ensures before FK writes
   (cli env_secret, server_gap ensure_project/persist_secret),
   the commands column read (cli_wire worktree start command),
   and the v1_migration project inserts/list.

   Dispatches on the shared [--db duck|sqlite] backend like
   permission_saved/event_sequence: explicit sqlite SQL
   unchanged, [--db duck] stores rows in the shared duck file.
   FK referrers (permission/project_directory/session_v2/
   worktree/env_secret ON DELETE CASCADE) are not enforced on
   the duck path, and a duck write inside a sqlite transaction
   (v1_migration) is not rolled back with it -- cross-backend
   non-atomic, same known gap as the event_sequence seq
   (docs/DUCK-DB.md). *)

type row = Duck_db.project_row

let with_project (db : Sqlite_store.t) f =
  Duck_backend.with_duck "project" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let now_ms () = Int64.of_float (Unix.gettimeofday () *. 1000.)

(* INSERT OR IGNORE (id, worktree, sandboxes, time_created,
   time_updated): ensure the parent row exists. *)
let ensure_result (db : Sqlite_store.t) ~id ~worktree =
  if Duck_backend.enabled () then
    with_project db (fun state ->
        if state.broken <> None then
          Error "project duck backend broken"
        else
          match
            Duck_db.project_ensure state.duck ~id ~worktree
              ~now_ms:(now_ms ())
          with
          | Ok () ->
              Duck_backend.persist "project" state;
              Ok ()
          | Error msg -> Error msg)
  else
    let now = Int64.to_string (now_ms ()) in
    Sqlite_store.exec db
      ("INSERT OR IGNORE INTO project (id, worktree, sandboxes, \
        time_created, time_updated) VALUES ("
      ^ Sqlite_store.sql_text id ^ ", "
      ^ Sqlite_store.sql_text worktree ^ ", '[]', " ^ now ^ ", " ^ now
      ^ ");")
    |> Result.map ignore
    |> Result.map_error Sqlite_store.error_to_string

let ensure (db : Sqlite_store.t) ~id ~worktree = ignore (ensure_result db ~id ~worktree)

(* v1_migration global project: INSERT OR IGNORE with
   time_active = now as well. *)
let ensure_global (db : Sqlite_store.t) ~id ~worktree ~now =
  if Duck_backend.enabled () then
    with_project db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Sqlite_error "project duck backend broken")
        else
          match
            Duck_db.project_insert_ignore state.duck
              { Duck_db.pr_id = id; pr_worktree = worktree;
                pr_vcs = None; pr_name = None; pr_icon_url = None;
                pr_icon_url_override = None; pr_icon_color = None;
                pr_created = Int64.of_int now;
                pr_updated = Int64.of_int now; pr_initialized = None;
                pr_active = Int64.of_int now; pr_archived = None;
                pr_sandboxes = "[]"; pr_commands = None }
          with
          | Ok () ->
              Duck_backend.persist "project" state;
              Ok ()
          | Error msg -> Error (Sqlite_store.Sqlite_error msg))
  else
    Sqlite_store.exec db
      (Printf.sprintf
         "INSERT OR IGNORE INTO project (id, worktree, time_created, \
          time_updated, time_active, sandboxes) VALUES (%s, %s, %d, \
          %d, %d, '[]');"
         (Sqlite_store.sql_text id)
         (Sqlite_store.sql_text worktree) now now now)
    |> Result.map ignore

(* v1_migration owner project: INSERT ... ON CONFLICT DO NOTHING
   with vcs and time_active.  The sqlite shape omits the NOT NULL
   time_created/time_updated columns; the duck row fills them
   with the same timestamp instead of failing (noted divergence,
   docs/DUCK-DB.md). *)
let ensure_owner (db : Sqlite_store.t) ~id ~worktree ~vcs ~time_active =
  if Duck_backend.enabled () then
    with_project db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Sqlite_error "project duck backend broken")
        else
          let ts =
            Option.value (Int64.of_string_opt time_active) ~default:0L
          in
          match
            Duck_db.project_insert_ignore state.duck
              { Duck_db.pr_id = id; pr_worktree = worktree;
                pr_vcs = vcs; pr_name = None; pr_icon_url = None;
                pr_icon_url_override = None; pr_icon_color = None;
                pr_created = ts; pr_updated = ts;
                pr_initialized = None; pr_active = ts;
                pr_archived = None; pr_sandboxes = "[]";
                pr_commands = None }
          with
          | Ok () ->
              Duck_backend.persist "project" state;
              Ok ()
          | Error msg -> Error (Sqlite_store.Sqlite_error msg))
  else
    Sqlite_store.exec db
      (Printf.sprintf
         "INSERT INTO project (id, worktree, vcs, sandboxes, \
          time_active) VALUES (%s, %s, %s, '[]', %s) ON \
          CONFLICT(id) DO NOTHING;"
         (Sqlite_store.sql_text id)
         (Sqlite_store.sql_text worktree)
         (Sqlite_store.sql_text_opt vcs) time_active)
    |> Result.map ignore

(* v1_migration next-database import: full-row INSERT OR IGNORE
   (13 of 14 columns; time_archived not carried).  Values arrive
   as text options from the source query; unparseable integers
   become 0/None rather than failing the import. *)
let insert_ignore_full (db : Sqlite_store.t) ~id ~worktree ~vcs ~name ~icon_url
    ~icon_url_override ~icon_color ~time_created ~time_updated
    ~time_initialized ~time_active ~sandboxes ~commands =
  if Duck_backend.enabled () then
    with_project db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Sqlite_error "project duck backend broken")
        else
          let int64_opt = function
            | Some s -> Int64.of_string_opt s
            | None -> None
          in
          let int64_0 v = Option.value (int64_opt v) ~default:0L in
          match (id, worktree) with
          | Some id, Some worktree -> (
              match
                Duck_db.project_insert_ignore state.duck
                  { Duck_db.pr_id = id; pr_worktree = worktree;
                    pr_vcs = vcs; pr_name = name;
                    pr_icon_url = icon_url;
                    pr_icon_url_override = icon_url_override;
                    pr_icon_color = icon_color;
                    pr_created = int64_0 time_created;
                    pr_updated = int64_0 time_updated;
                    pr_initialized = int64_opt time_initialized;
                    pr_active = int64_0 time_active;
                    pr_archived = None;
                    pr_sandboxes =
                      Option.value sandboxes ~default:"[]";
                    pr_commands = commands }
              with
              | Ok () ->
                  Duck_backend.persist "project" state;
                  Ok ()
              | Error msg -> Error (Sqlite_store.Sqlite_error msg))
          | _ -> Ok ())
  else
    let sql_opt = Sqlite_store.sql_text_opt in
    Sqlite_store.exec db
      (Printf.sprintf
         "INSERT OR IGNORE INTO project (id, worktree, vcs, name, \
          icon_url, icon_url_override, icon_color, time_created, \
          time_updated, time_initialized, time_active, sandboxes, \
          commands) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, \
          %s, %s, %s);"
         (sql_opt id) (sql_opt worktree) (sql_opt vcs) (sql_opt name)
         (sql_opt icon_url) (sql_opt icon_url_override)
         (sql_opt icon_color) (sql_opt time_created)
         (sql_opt time_updated) (sql_opt time_initialized)
         (sql_opt time_active) (sql_opt sandboxes) (sql_opt commands))
    |> Result.map ignore

(* All (id, worktree) pairs, insertion order (v1_migration). *)
let all_id_worktree (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    with_project db (fun state ->
        if state.broken <> None then []
        else
          List.map
            (fun r -> (r.Duck_db.pr_id, r.Duck_db.pr_worktree))
            (Duck_db.project_all state.duck))
  else
    match Sqlite_store.query db [ "id"; "worktree" ] "FROM project" with
    | Ok rows ->
        List.filter_map
          (function
            | [ Some id; Some worktree ] -> Some (id, worktree)
            | _ -> None)
          rows
    | Error _ -> []

let get (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    with_project db (fun state ->
        if state.broken <> None then None
        else Duck_db.project_get state.duck id)
  else
    match
      Sqlite_store.query_one db
        [ "id"; "worktree"; "vcs"; "name"; "icon_url";
          "icon_url_override"; "icon_color"; "time_created";
          "time_updated"; "time_initialized"; "time_active";
          "time_archived"; "sandboxes"; "commands" ]
        ("FROM project WHERE id = " ^ Sqlite_store.sql_text id)
    with
    | Ok
        (Some
           [ Some pr_id; Some pr_worktree; pr_vcs; pr_name;
             pr_icon_url; pr_icon_url_override; pr_icon_color;
             created; updated; initialized; active; archived;
             sandboxes; pr_commands ]) ->
        let int64_opt = function
          | Some s -> Int64.of_string_opt s
          | None -> None
        in
        let int64_0 v = Option.value (int64_opt v) ~default:0L in
        Some
          { Duck_db.pr_id; pr_worktree; pr_vcs; pr_name; pr_icon_url;
            pr_icon_url_override; pr_icon_color;
            pr_created = int64_0 created; pr_updated = int64_0 updated;
            pr_initialized = int64_opt initialized;
            pr_active = int64_0 active;
            pr_archived = int64_opt archived;
            pr_sandboxes = Option.value sandboxes ~default:"[]";
            pr_commands }
    | _ -> None

(* commands JSON text (cli_wire worktree start command). *)
let commands (db : Sqlite_store.t) id =
  match get db id with Some r -> r.Duck_db.pr_commands | None -> None

let remove (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then begin
    (* FK ON DELETE CASCADE compensation (phase 19): sessions
       of this project go first (each with its own cascade),
       then permission/project_directory/worktree/env_secret
       rows, then the project row -- the sqlite DELETE below
       cascades all of these in one statement. *)
    let session_ids =
      with_project db (fun state ->
          if state.broken <> None then []
          else
            Duck_db.session_v2_all state.duck
            |> List.filter_map (fun cells ->
                   match (List.nth_opt cells 0, List.nth_opt cells 1) with
                   | Some (Duck_db.Text sid), Some (Duck_db.Text pid)
                     when pid = id ->
                       Some sid
                   | _ -> None))
    in
    List.iter
      (fun sid -> ignore (Sqlite_store.remove_session db sid))
      session_ids;
    with_project db (fun state ->
        if state.broken = None then
          match Duck_db.project_delete state.duck id with
          | Ok _ ->
              List.iter
                (fun (r : Duck_db.permission_row) ->
                  ignore (Duck_db.permission_delete state.duck r.p_id))
                (Duck_db.permission_list state.duck id);
              List.iter
                (fun (r : Duck_db.project_directory_row) ->
                  ignore
                    (Duck_db.project_directory_delete state.duck id
                       r.pd_directory))
                (Duck_db.project_directory_list state.duck id);
              List.iter
                (fun (r : Duck_db.worktree_row) ->
                  ignore
                    (Duck_db.worktree_delete state.duck id
                       r.wt_directory))
                (Duck_db.worktree_list state.duck id);
              ignore
                (Duck_db.env_secret_delete_project state.duck id);
              Duck_backend.persist "project" state
          | Error msg ->
              Printf.eprintf "project duck backend: delete dropped: %s\n%!"
                msg)
  end
  else
    ignore
      (Sqlite_store.exec db
         ("DELETE FROM project WHERE id = " ^ Sqlite_store.sql_text id
        ^ ";"))
