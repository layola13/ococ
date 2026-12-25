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
   kept, write drops keep their verbatim message. *)

type row = Duck_db.project_directory_row

let with_pd (db : Sqlite_store.t) f =
  Duck_backend.with_duck "project_directory" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let columns =
  [ "project_id"; "directory"; "type"; "strategy"; "time_created" ]

(* classified FK parent check: a corrupt project segment
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_project_classified duck project_id =
  match Duck_db.project_get_classified duck project_id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "project_directory" "project_id"
        "project"
  | Error _ as e -> e

let row_of_sql = function
  | [ Some project_id; Some directory; type_; strategy; created ] ->
      Some
        { Duck_db.pd_project_id = project_id;
          pd_directory = directory; pd_type = type_;
          pd_strategy = strategy;
          pd_created =
            Option.value
              (Option.bind created Int64.of_string_opt)
              ~default:0L }
  | _ -> None

let list (db : Sqlite_store.t) project_id =
  with_pd db (fun state ->
      if state.broken <> None then []
      else
        match
          Duck_db.project_directory_list_classified state.duck
            project_id
        with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "project_directory duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

let get (db : Sqlite_store.t) project_id directory =
  with_pd db (fun state ->
      if state.broken <> None then None
      else
        match
          Duck_db.project_directory_get_classified state.duck
            project_id directory
        with
        | Ok row -> row
        | Error e ->
            Printf.eprintf
              "project_directory duck backend: get failed: %s\n%!"
              e.Duck_db.message;
            None)

let upsert (db : Sqlite_store.t) row =
  with_pd db (fun state ->
      if state.broken = None then
        match
          Result.bind
            (fk_project_classified state.duck
               row.Duck_db.pd_project_id)
            (fun () ->
              Duck_db.project_directory_upsert_classified state.duck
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

let insert_ignore (db : Sqlite_store.t) row =
  with_pd db (fun state ->
      if state.broken = None then
        match
          Result.bind
            (fk_project_classified state.duck
               row.Duck_db.pd_project_id)
            (fun () ->
              Duck_db.project_directory_insert_ignore_classified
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

let remove (db : Sqlite_store.t) project_id directory =
  with_pd db (fun state ->
      if state.broken <> None then false
      else
        match
          Duck_db.project_directory_delete_classified state.duck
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
