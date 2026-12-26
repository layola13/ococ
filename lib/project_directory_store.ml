(* Project_directory rows (project_directory table), duck-db
   phase 11.

   No OCaml caller reads or writes this table yet (only the
   sqlite schema and migrations mention it; the worktree table
   was migrated out of it), so this module is the wiring point,
   like workspace/account_state before it:
   [list]/[get]/[upsert]/[insert_ignore]/[remove] dispatch on
   the shared [--db duck|sqlite] backend.  Explicit sqlite
   behaviour is the plain SQL below; [--db duck] stores rows in
   the shared duck file.  FK to project ON DELETE CASCADE is
   not enforced on the duck path (a duck project delete does
   not cascade here), and sqlite FK parent checks cannot see a
   duck project row, so a sqlite-path insert here can be
   refused while the project lives in duck (docs/DUCK-DB.md).

   Semantics (both paths): [list] is time_created DESC,
   directory ASC (same order as worktree ops.list); [upsert]
   inserts or, on PK (project_id, directory) conflict, updates
   type+strategy only, keeping the first time_created;
   [insert_ignore] is INSERT OR IGNORE by PK; [remove]
   returns whether a row was deleted.

   Phase 133: classified twins throughout -- a corrupt
   project_directory segment no longer reads as a silent
   None / [], and a corrupt project parent is reported
   as corruption, not a missing FK parent.  Read shapes
   kept, write drops keep their verbatim message.
   Phase 186: OPENCODE_DUCK_DAEMON routes the family
   through the daemon (project FK pre-check with the
   embedded message); phase 192: unset/empty means
   auto, [off] keeps the embedded bodies, unreachable/wrong-db keeps the embedded
   shapes with no silent fallback. *)

type row = Duck_domain.project_directory_row

let with_pd (db : Sqlite_store.t) f =
  Duck_backend.with_duck "project_directory" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let columns =
  [ "project_id"; "directory"; "type"; "strategy"; "time_created" ]

(* classified FK parent check: a corrupt project segment
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_project_classified duck project_id =
  match Duck_domain.project_get_classified duck project_id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "project_directory" "project_id"
        "project"
  | Error _ as e -> e

let row_of_sql = function
  | [ Some project_id; Some directory; type_; strategy; created ] ->
      Some
        { Duck_domain.pd_project_id = project_id;
          pd_directory = directory; pd_type = type_;
          pd_strategy = strategy;
          pd_created =
            Option.value
              (Option.bind created Int64.of_string_opt)
              ~default:0L }
  | _ -> None

let list_embedded (db : Sqlite_store.t) project_id =
  with_pd db (fun state ->
      if state.broken <> None then []
      else
        match
          Duck_domain.project_directory_list_classified state.duck
            project_id
        with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "project_directory duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

let get_embedded (db : Sqlite_store.t) project_id directory =
  with_pd db (fun state ->
      if state.broken <> None then None
      else
        match
          Duck_domain.project_directory_get_classified state.duck
            project_id directory
        with
        | Ok row -> row
        | Error e ->
            Printf.eprintf
              "project_directory duck backend: get failed: %s\n%!"
              e.Duck_db.message;
            None)

let upsert_embedded (db : Sqlite_store.t) row =
  with_pd db (fun state ->
      if state.broken = None then
        match
          Result.bind
            (fk_project_classified state.duck
               row.Duck_domain.pd_project_id)
            (fun () ->
              Duck_domain.project_directory_upsert_classified state.duck
                row)
        with
        | Ok () ->
            Duck_backend.persist "project_directory" state
        | Error e ->
            Printf.eprintf
              "project_directory duck backend: upsert dropped: \
               %s\n\
               %!"
              e.Duck_db.message)

let insert_ignore_embedded (db : Sqlite_store.t) row =
  with_pd db (fun state ->
      if state.broken = None then
        match
          Result.bind
            (fk_project_classified state.duck
               row.Duck_domain.pd_project_id)
            (fun () ->
              Duck_domain.project_directory_insert_ignore_classified
                state.duck row)
        with
        | Ok () ->
            Duck_backend.persist "project_directory" state
        | Error e ->
            Printf.eprintf
              "project_directory duck backend: insert dropped: \
               %s\n\
               %!"
              e.Duck_db.message)

let remove_embedded (db : Sqlite_store.t) project_id directory =
  with_pd db (fun state ->
      if state.broken <> None then false
      else
        match
          Duck_domain.project_directory_delete_classified state.duck
            project_id directory
        with
        | Ok deleted ->
            Duck_backend.persist "project_directory" state;
            deleted
        | Error e ->
            Printf.eprintf
              "project_directory duck backend: delete dropped: \
               %s\n\
               %!"
              e.Duck_db.message;
            false)

(* ---- Phase 186: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_rows call =
  Duck_client.rows call "project_directory"
    Duck_db.project_directory_columns
    Duck_domain.project_directory_row_of_cells

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call project_id directory =
  Duck_client.get call "project_directory"
    Duck_db.project_directory_columns
    [ ("project_id", Duck_db.Text project_id);
      ("directory", Duck_db.Text directory) ]
    Duck_domain.project_directory_row_of_cells

let daemon_fk_project call project_id =
  Duck_client.fk call ~table:"project_directory"
    ~column:"project_id" ~parent:"project"
    ~parent_columns:Duck_db.project_columns project_id

let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf
        "project_directory duck daemon: %s failed: %s\n%!" label
        e.Duck_db.message;
      default

let list db project_id =
  match Duck_client.socket () with
  | None -> list_embedded db project_id
  | Some sock ->
      daemon_read db sock "list"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter (fun r ->
                     r.Duck_domain.pd_project_id = project_id)
              |> List.sort (fun a b ->
                     match
                       Int64.compare b.Duck_domain.pd_created
                         a.pd_created
                     with
                     | 0 ->
                         String.compare a.pd_directory
                           b.pd_directory
                     | n -> n))
            (daemon_rows call))
        []

let get db project_id directory =
  match Duck_client.socket () with
  | None -> get_embedded db project_id directory
  | Some sock ->
      daemon_read db sock "get"
        (fun call -> daemon_get call project_id directory)
        None

let daemon_write_unit (db : Sqlite_store.t) sock label f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok () -> ()
  | Error e ->
      Printf.eprintf
        "project_directory duck daemon: %s dropped: %s\n%!" label
        e.Duck_db.message

let upsert db row =
  match Duck_client.socket () with
  | None -> upsert_embedded db row
  | Some sock ->
      daemon_write_unit db sock "upsert" (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.project_directory_cells row)
          in
          let* () =
            daemon_fk_project call row.Duck_domain.pd_project_id
          in
          let* old =
            daemon_get call row.Duck_domain.pd_project_id
              row.Duck_domain.pd_directory
          in
          let row =
            match old with
            | Some old -> { row with pd_created = old.Duck_domain.pd_created }
            | None -> row
          in
          Duck_client.apply call
            [ Duck_client.replace_op "project_directory"
                [ "project_id"; "directory" ]
                (Duck_domain.project_directory_cells row) ])

let insert_ignore db row =
  match Duck_client.socket () with
  | None -> insert_ignore_embedded db row
  | Some sock ->
      daemon_write_unit db sock "insert" (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.project_directory_cells row)
          in
          let* () =
            daemon_fk_project call row.Duck_domain.pd_project_id
          in
          let* existing =
            daemon_get call row.Duck_domain.pd_project_id
              row.Duck_domain.pd_directory
          in
          if existing <> None then Ok ()
          else
            Duck_client.apply call
              [ Duck_client.put_op "project_directory"
                  (Duck_domain.project_directory_cells row) ])

let remove db project_id directory =
  match Duck_client.socket () with
  | None -> remove_embedded db project_id directory
  | Some sock -> (
      match
        Duck_client.with_txn db.Sqlite_store.path sock (fun call ->
            let* _ = daemon_get call project_id directory in
            Result.map (fun n -> n > 0)
              (Duck_client.apply_count call
                 [ Duck_client.delete_keys_op "project_directory"
                     [ ("project_id", Duck_db.Text project_id);
                       ("directory", Duck_db.Text directory) ] ]))
      with
      | Ok deleted -> deleted
      | Error e ->
          Printf.eprintf
            "project_directory duck daemon: delete dropped: %s\n%!"
            e.Duck_db.message;
          false)
