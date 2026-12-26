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
   (docs/DUCK-DB.md).  Phase 113: every duck call below goes
   through the classified twins (phase 99), never the plain
   swallowing forms -- a corrupt project segment must not
   read as "no such project" (ensure/upsert would blind-
   insert a duplicate id), and [remove] preflights every
   table its cascade touches (session_v2/project/permission/
   project_directory/worktree/env_secret, plus phase 114:
   every table the per-session remove_session cascade
   touches transitively) so a corrupt
   child segment refuses the whole cascade instead of
   deleting the project and orphaning the children.  Read
   shapes are kept, failures log to stderr; write shapes
   keep their result form with the verbatim message. *)

type row = Duck_domain.project_row

let with_project (db : Sqlite_store.t) f =
  Duck_backend.with_duck "project" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let now_ms () = Int64.of_float (Unix.gettimeofday () *. 1000.)

(* INSERT OR IGNORE (id, worktree, sandboxes, time_created,
   time_updated): ensure the parent row exists. *)
let ensure_result_embedded (db : Sqlite_store.t) ~id ~worktree =
  with_project db (fun state ->
      if state.broken <> None then
        Error "project duck backend broken"
      else
        match
          Duck_domain.project_ensure_classified state.duck ~id
            ~worktree ~now_ms:(now_ms ())
        with
        | Ok () ->
            Duck_backend.persist "project" state;
            Ok ()
        | Error e -> Error e.Duck_db.message)

let ensure_embedded (db : Sqlite_store.t) ~id ~worktree = ignore (ensure_result_embedded db ~id ~worktree)

(* v1_migration global project: INSERT OR IGNORE with
   time_active = now as well. *)
let ensure_global_embedded (db : Sqlite_store.t) ~id ~worktree ~now =
  with_project db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Sqlite_error "project duck backend broken")
      else
        match
          Duck_domain.project_insert_ignore_classified state.duck
            { Duck_domain.pr_id = id; pr_worktree = worktree;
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
        | Error e ->
            Error (Sqlite_store.Sqlite_error e.Duck_db.message))

(* v1_migration owner project: INSERT ... ON CONFLICT DO NOTHING
   with vcs and time_active.  The sqlite shape omits the NOT NULL
   time_created/time_updated columns; the duck row fills them
   with the same timestamp instead of failing (noted divergence,
   docs/DUCK-DB.md). *)
let ensure_owner_embedded (db : Sqlite_store.t) ~id ~worktree ~vcs ~time_active =
  with_project db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Sqlite_error "project duck backend broken")
      else
        let ts =
          Option.value (Int64.of_string_opt time_active) ~default:0L
        in
        match
          Duck_domain.project_insert_ignore_classified state.duck
            { Duck_domain.pr_id = id; pr_worktree = worktree;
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
        | Error e ->
            Error (Sqlite_store.Sqlite_error e.Duck_db.message))

(* v1_migration next-database import: full-row INSERT OR IGNORE
   (13 of 14 columns; time_archived not carried).  Values arrive
   as text options from the source query; unparseable integers
   become 0/None rather than failing the import. *)
let insert_ignore_full_embedded (db : Sqlite_store.t) ~id ~worktree ~vcs ~name ~icon_url
    ~icon_url_override ~icon_color ~time_created ~time_updated
    ~time_initialized ~time_active ~sandboxes ~commands =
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
              Duck_domain.project_insert_ignore_classified state.duck
                { Duck_domain.pr_id = id; pr_worktree = worktree;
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
            | Error e ->
            Error (Sqlite_store.Sqlite_error e.Duck_db.message))
        | _ -> Ok ())

(* All (id, worktree) pairs, insertion order (v1_migration). *)
let all_id_worktree_embedded (db : Sqlite_store.t) =
  with_project db (fun state ->
      if state.broken <> None then []
      else
        match Duck_domain.project_all_classified state.duck with
        | Ok rows ->
            List.map
              (fun r -> (r.Duck_domain.pr_id, r.Duck_domain.pr_worktree))
              rows
        | Error e ->
            Printf.eprintf
              "project duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

let get_embedded (db : Sqlite_store.t) id =
  with_project db (fun state ->
      if state.broken <> None then None
      else
        match Duck_domain.project_get_classified state.duck id with
        | Ok row -> row
        | Error e ->
            Printf.eprintf
              "project duck backend: get failed: %s\n%!"
              e.Duck_db.message;
            None)

(* commands JSON text (cli_wire worktree start command). *)
let commands_embedded (db : Sqlite_store.t) id =
  match get_embedded db id with Some r -> r.Duck_domain.pr_commands | None -> None

let remove_embedded (db : Sqlite_store.t) id =
  begin
    (* FK ON DELETE CASCADE compensation (phase 19): sessions
       of this project go first (each with its own cascade),
       then permission/project_directory/worktree/env_secret
       rows, then the project row -- the sqlite DELETE below
       cascades all of these in one statement.  Phase 113:
       preflight every table the cascade touches through the
       classified full scans before mutating anything; a
       corrupt segment anywhere refuses the whole cascade
       (stderr, zero writes) instead of reading as "no
       children" and orphaning rows, or removing the
       sessions before discovering the project segment is
       corrupt.  A broken backend keeps the historical
       silent no-op. *)
    let session_ids =
      with_project db (fun state ->
          if state.broken <> None then None
          else
            (* phase 114: the preflight also covers every
               table the per-session remove_session cascade
               touches transitively, so a corrupt child
               segment refuses here instead of letting
               remove_session refuse (zero writes) while
               the project row is deleted over the surviving
               sessions *)
            let checks =
              [ Result.map ignore
                  (Duck_domain.session_v2_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.project_all_classified state.duck);
                Result.map ignore
                  (Duck_db.select_all_classified state.duck
                     "permission");
                Result.map ignore
                  (Duck_domain.project_directory_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.worktree_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.env_secret_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.session_message_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.session_part_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.session_asset_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.job_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.session_inbox_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.instruction_entry_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.instruction_state_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.blob_ref_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.blob_ref_v2_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.blob_v2_all_classified state.duck);
                Result.map ignore
                  (Duck_domain.codemode_repl_session_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.codemode_repl_blob_ref_all_classified
                     state.duck);
                Result.map ignore
                  (Duck_domain.codemode_repl_blob_all_classified
                     state.duck) ]
            in
            match
              List.find_map
                (function Error e -> Some e | Ok () -> None)
                checks
            with
            | Some e ->
                Printf.eprintf
                  "project duck backend: remove refused: %s\n%!"
                  e.Duck_db.message;
                None
            | None ->
                Some
                  (match
                     Duck_domain.session_v2_all_classified state.duck
                   with
                   | Ok rows ->
                       rows
                       |> List.filter_map (fun cells ->
                              match
                                ( List.nth_opt cells 0,
                                  List.nth_opt cells 1 )
                              with
                              | Some (Duck_db.Text sid),
                                Some (Duck_db.Text pid)
                                when pid = id ->
                                  Some sid
                              | _ -> None)
                   | Error _ -> []))
    in
    match session_ids with
    | None -> ()
    | Some session_ids ->
        List.iter
          (fun sid -> ignore (Sqlite_store.remove_session db sid))
          session_ids;
        with_project db (fun state ->
            if state.broken = None then
              let log label = function
                | Ok _ -> ()
                | Error e ->
                    Printf.eprintf
                      "project duck backend: %s dropped: %s\n%!"
                      label e.Duck_db.message
              in
              match
                Duck_domain.project_delete_classified state.duck id
              with
              | Ok _ ->
                  (match
                     Duck_domain.permission_list_classified state.duck id
                   with
                   | Ok rows ->
                       List.iter
                         (fun (r : Duck_domain.permission_row) ->
                           log "permission delete"
                             (Duck_domain.permission_delete_classified
                                state.duck r.p_id))
                         rows
                   | Error e -> log "permission list" (Error e));
                  (match
                     Duck_domain.project_directory_list_classified
                       state.duck id
                   with
                   | Ok rows ->
                       List.iter
                         (fun (r : Duck_domain.project_directory_row) ->
                           log "project_directory delete"
                             (Duck_domain
                              .project_directory_delete_classified
                                state.duck id r.Duck_domain.pd_directory))
                         rows
                   | Error e ->
                       log "project_directory list" (Error e));
                  (match
                     Duck_domain.worktree_list_classified state.duck id
                   with
                   | Ok rows ->
                       List.iter
                         (fun (r : Duck_domain.worktree_row) ->
                           log "worktree delete"
                             (Duck_domain.worktree_delete_classified
                                state.duck id r.wt_directory))
                         rows
                   | Error e -> log "worktree list" (Error e));
                  log "env_secret delete"
                    (Duck_domain.env_secret_delete_project_classified
                       state.duck id);
                  Duck_backend.persist "project" state
              | Error e -> log "delete" (Error e))
  end

(* ---- Phase 186: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_rows call =
  Duck_client.rows call "project" Duck_db.project_columns
    Duck_domain.project_row_of_cells

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call id =
  Duck_client.get call "project" Duck_db.project_columns
    [ ("id", Duck_db.Text id) ] Duck_domain.project_row_of_cells

let daemon_insert_ignore (db : Sqlite_store.t) sock row =
  Duck_client.with_txn db.Sqlite_store.path sock (fun call ->
      let* () =
        Duck_db.check_cells_classified (Duck_domain.project_cells row)
      in
      let* existing = daemon_get call row.Duck_domain.pr_id in
      if existing <> None then Ok ()
      else
        Duck_client.apply call
          [ Duck_client.put_op "project"
              (Duck_domain.project_cells row) ])

let ensure_result db ~id ~worktree =
  match Duck_client.socket () with
  | None -> ensure_result_embedded db ~id ~worktree
  | Some sock -> (
      match
        daemon_insert_ignore db sock
          { Duck_domain.pr_id = id; pr_worktree = worktree;
            pr_vcs = None; pr_name = None; pr_icon_url = None;
            pr_icon_url_override = None; pr_icon_color = None;
            pr_created = now_ms (); pr_updated = now_ms ();
            pr_initialized = None; pr_active = 0L;
            pr_archived = None; pr_sandboxes = "[]";
            pr_commands = None }
      with
      | Ok () -> Ok ()
      | Error e -> Error e.Duck_db.message)

let ensure db ~id ~worktree = ignore (ensure_result db ~id ~worktree)

let ensure_global db ~id ~worktree ~now =
  match Duck_client.socket () with
  | None -> ensure_global_embedded db ~id ~worktree ~now
  | Some sock -> (
      match
        daemon_insert_ignore db sock
          { Duck_domain.pr_id = id; pr_worktree = worktree;
            pr_vcs = None; pr_name = None; pr_icon_url = None;
            pr_icon_url_override = None; pr_icon_color = None;
            pr_created = Int64.of_int now;
            pr_updated = Int64.of_int now; pr_initialized = None;
            pr_active = Int64.of_int now; pr_archived = None;
            pr_sandboxes = "[]"; pr_commands = None }
      with
      | Ok () -> Ok ()
      | Error e -> Error (Sqlite_store.Sqlite_error e.Duck_db.message))

let ensure_owner db ~id ~worktree ~vcs ~time_active =
  match Duck_client.socket () with
  | None -> ensure_owner_embedded db ~id ~worktree ~vcs ~time_active
  | Some sock ->
      let ts =
        Option.value (Int64.of_string_opt time_active) ~default:0L
      in
      (match
         daemon_insert_ignore db sock
           { Duck_domain.pr_id = id; pr_worktree = worktree;
             pr_vcs = vcs; pr_name = None; pr_icon_url = None;
             pr_icon_url_override = None; pr_icon_color = None;
             pr_created = ts; pr_updated = ts;
             pr_initialized = None; pr_active = ts;
             pr_archived = None; pr_sandboxes = "[]";
             pr_commands = None }
       with
       | Ok () -> Ok ()
       | Error e ->
           Error (Sqlite_store.Sqlite_error e.Duck_db.message))

let insert_ignore_full db ~id ~worktree ~vcs ~name ~icon_url
    ~icon_url_override ~icon_color ~time_created ~time_updated
    ~time_initialized ~time_active ~sandboxes ~commands =
  match Duck_client.socket () with
  | None ->
      insert_ignore_full_embedded db ~id ~worktree ~vcs ~name
        ~icon_url ~icon_url_override ~icon_color ~time_created
        ~time_updated ~time_initialized ~time_active ~sandboxes
        ~commands
  | Some sock -> (
      let int64_opt = function
        | Some s -> Int64.of_string_opt s
        | None -> None
      in
      let int64_0 v = Option.value (int64_opt v) ~default:0L in
      match (id, worktree) with
      | Some id, Some worktree -> (
          match
            daemon_insert_ignore db sock
              { Duck_domain.pr_id = id; pr_worktree = worktree;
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
          | Ok () -> Ok ()
          | Error e ->
              Error (Sqlite_store.Sqlite_error e.Duck_db.message))
      | _ -> Ok ())

let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "project duck daemon: %s failed: %s\n%!" label
        e.Duck_db.message;
      default

let all_id_worktree db =
  match Duck_client.socket () with
  | None -> all_id_worktree_embedded db
  | Some sock ->
      daemon_read db sock "list"
        (fun call ->
          Result.map
            (List.map (fun r ->
                 (r.Duck_domain.pr_id, r.Duck_domain.pr_worktree)))
            (daemon_rows call))
        []

let get db id =
  match Duck_client.socket () with
  | None -> get_embedded db id
  | Some sock ->
      daemon_read db sock "get" (fun call -> daemon_get call id)
        None

let commands db id =
  match get db id with Some r -> r.Duck_domain.pr_commands | None -> None

(* cascade preflight tables, same set as the embedded remove *)
let daemon_remove_tables =
  [ ("session_v2", Duck_db.session_v2_columns);
    ("project", Duck_db.project_columns);
    ("permission", Duck_db.permission_columns);
    ("project_directory", Duck_db.project_directory_columns);
    ("worktree", Duck_db.worktree_columns);
    ("env_secret", Duck_db.env_secret_columns);
    ("session_message", Duck_db.session_message_columns);
    ("session_part", Duck_db.session_part_columns);
    ("session_asset", Duck_db.session_asset_columns);
    ("job", Duck_db.job_columns);
    ("session_inbox", Duck_db.session_inbox_columns);
    ("instruction_entry", Duck_db.instruction_entry_columns);
    ("instruction_state", Duck_db.instruction_state_columns);
    ("blob_ref", Duck_db.blob_ref_columns);
    ("blob_ref_v2", Duck_db.blob_ref_v2_columns);
    ("blob_v2", Duck_db.blob_v2_columns);
    ("codemode_repl_session",
     Duck_db.codemode_repl_session_columns);
    ("codemode_repl_blob_ref",
     Duck_db.codemode_repl_blob_ref_columns);
    ("codemode_repl_blob", Duck_db.codemode_repl_blob_columns) ]

let remove db id =
  match Duck_client.socket () with
  | None -> remove_embedded db id
  | Some sock -> (
      let call = Duck_client.call db.Sqlite_store.path sock in
      let preflight =
        List.fold_left
          (fun acc (table, columns) ->
            Result.bind acc (fun rows ->
                Result.map
                  (fun listed -> (table, listed) :: rows)
                  (Duck_client.list_rows call table columns)))
          (Ok []) daemon_remove_tables
      in
      match preflight with
      | Error e ->
          Printf.eprintf
            "project duck daemon: remove refused: %s\n%!"
            e.Duck_db.message
      | Ok tables ->
          let rows_of table =
            Option.value (List.assoc_opt table tables) ~default:[]
          in
          let text row i =
            match List.nth_opt row i with
            | Some (Duck_db.Text v) -> Some v
            | _ -> None
          in
          let session_ids =
            rows_of "session_v2"
            |> List.filter_map (fun row ->
                   match (text row 0, text row 1) with
                   | Some sid, Some pid when pid = id -> Some sid
                   | _ -> None)
          in
          List.iter
            (fun sid -> ignore (Sqlite_store.remove_session db sid))
            session_ids;
          (* child rows + project row in one batch; the
             preflight listing is re-read inside the
             transaction so the deletes match current rows *)
          (match
             Duck_client.with_txn db.Sqlite_store.path sock
               (fun call ->
                 let* permission =
                   Duck_client.list_rows call "permission"
                     Duck_db.permission_columns
                 in
                 let* pd =
                   Duck_client.rows call "project_directory"
                     Duck_db.project_directory_columns
                     Duck_domain.project_directory_row_of_cells
                 in
                 let* worktrees =
                   Duck_client.rows call "worktree"
                     Duck_db.worktree_columns
                     Duck_domain.worktree_row_of_cells
                 in
                 let* envs =
                   Duck_client.rows call "env_secret"
                     Duck_db.env_secret_columns
                     Duck_domain.env_secret_row_of_cells
                 in
                 let* _ = daemon_rows call in
                 let ops =
                   (permission
                   |> List.filter (fun row -> text row 1 = Some id)
                   |> List.filter_map (fun row ->
                          match text row 0 with
                          | Some pid ->
                              Some
                                (Duck_client.delete_keys_op
                                   "permission"
                                   [ ("id", Duck_db.Text pid) ])
                          | None -> None))
                   @ (pd
                     |> List.filter (fun r ->
                            r.Duck_domain.pd_project_id = id)
                     |> List.map (fun r ->
                            Duck_client.delete_keys_op
                              "project_directory"
                              [ ("project_id", Duck_db.Text id);
                                ("directory",
                                 Duck_db.Text r.Duck_domain.pd_directory) ]))
                   @ (worktrees
                     |> List.filter (fun r ->
                            r.Duck_domain.wt_project_id = id)
                     |> List.map (fun r ->
                            Duck_client.delete_keys_op "worktree"
                              [ ("project_id", Duck_db.Text id);
                                ("directory",
                                 Duck_db.Text r.Duck_domain.wt_directory) ]))
                   @ (envs
                     |> List.filter (fun r ->
                            r.Duck_domain.es_project_id = Some id)
                     |> List.map (fun r ->
                            Duck_client.delete_keys_op "env_secret"
                              [ ("id", Duck_db.Text r.Duck_domain.es_id) ]))
                   @ [ Duck_client.delete_keys_op "project"
                         [ ("id", Duck_db.Text id) ] ]
                 in
                 Duck_client.apply call ops)
           with
           | Ok () -> ()
           | Error e ->
               Printf.eprintf
                 "project duck daemon: delete dropped: %s\n%!"
                 e.Duck_db.message))
