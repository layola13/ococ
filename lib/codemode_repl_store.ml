(* codemode_repl family rows, duck-db phase 16.

   codemode_repl_session/blob_ref/blob: real callers are
   codemode_exec (commit/load/delete/release/fork/is_empty),
   session_deep (fork/release_from/delete) and sqlite_store
   remove_session cleanup; they dispatch here.  Explicit sqlite
   behaviour is the plain SQL below, byte-identical to the
   statements those callers emitted before.  --db duck keeps
   the rows in the shared duck file.  root_blob/data are
   unbounded blob in sqlite; on duck they are Text cells under
   the 1MiB cell bound -- over-bound commits error honestly
   and keep the old row (callers already treat save failure
   as dirty-retry).  FK CASCADE to session_v2 is not enforced
   on duck; delete_persisted/remove_session delete explicitly
   and unreferenced blobs are GC'd like the sqlite script.
   Table bound widened 32 -> 40 this phase: 30 tables wired
   after this family, full schema is 33.
   Phase 110: every duck call below goes through the
   classified twins (phases 93/94), never the plain
   swallowing forms -- a corrupt blob_ref table must not
   read as "no references" in the GC (it deleted every
   live blob), nor let [blob_ref_put] insert a duplicate
   or [fork] copy nothing.  Read shapes (option/list) are
   kept, failures log to stderr; write shapes keep their
   result form with the verbatim message; the composite
   delete_persisted/fork preflight all three tables so a
   refusal mutates nothing, not even in memory for the
   next persist. *)

type blob_row = Duck_db.codemode_repl_blob_row
type blob_ref_row = Duck_db.codemode_repl_blob_ref_row
type session_row = Duck_db.codemode_repl_session_row

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "codemode_repl" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let duck_write_classified (db : Sqlite_store.t) label f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist label state;
            Ok v
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

(* read shapes are kept (option/list); a classified
   failure is no longer silent *)
let duck_read_classified (db : Sqlite_store.t) label f default =
  with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf
              "codemode_repl duck backend: %s failed: %s\n%!" label
              e.Duck_db.message;
            default)

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_session_classified duck table id =
  match Duck_db.session_v2_exists_classified duck id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified table "session_id" "session_v2"
  | Error _ as e -> e

(* composites preflight every table they touch, so a
   refusal writes nothing and leaves no partial deletion
   in memory for the next successful persist *)
let preflight_classified duck =
  let ( let* ) = Result.bind in
  let* _ = Duck_db.codemode_repl_session_all_classified duck in
  let* _ = Duck_db.codemode_repl_blob_all_classified duck in
  let* _ = Duck_db.codemode_repl_blob_ref_all_classified duck in
  Ok ()

let exec_ok (db : Sqlite_store.t) sql =
  match Sqlite_store.exec db sql with
  | Ok _ -> Ok ()
  | Error _ as e -> e

let num s = Option.value (Int64.of_string_opt s) ~default:0L

(* ---- codemode_repl_session ---- *)

let session_columns = Duck_db.codemode_repl_session_columns

let session_of_cells = function
  | [ Some session_id; Some visible_seq; Some root_blob;
      Some bytes; metadata; Some updated ] ->
      Some
        { Duck_db.crs_session_id = session_id;
          crs_visible_seq = num visible_seq;
          crs_root_blob = root_blob; crs_bytes = num bytes;
          crs_metadata = metadata; crs_updated = num updated }
  | _ -> None

let session_get (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    duck_read_classified db "session_get"
      (fun duck ->
        Duck_db.codemode_repl_session_get_classified duck session_id)
      None
  else
    match
      Sqlite_store.query_one db session_columns
        ("FROM codemode_repl_session WHERE session_id = "
        ^ Sqlite_store.sql_text session_id)
    with
    | Ok (Some cells) -> session_of_cells cells
    | _ -> None

let session_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    duck_read_classified db "session_list"
      (fun duck -> Duck_db.codemode_repl_session_list_classified duck)
      []
  else
    match
      Sqlite_store.query db session_columns
        "FROM codemode_repl_session ORDER BY session_id ASC"
    with
    | Ok rows -> List.filter_map session_of_cells rows
    | Error _ -> []

(* repl commit: visible_seq never moves backwards *)
let session_commit (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write_classified db "codemode_repl_session" (fun duck ->
        Result.bind
          (fk_session_classified duck "codemode_repl_session"
             row.Duck_db.crs_session_id)
          (fun () ->
            Duck_db.codemode_repl_session_commit_classified duck row))
  else
    exec_ok db
      (Printf.sprintf
         "INSERT INTO codemode_repl_session (session_id, visible_seq, root_blob, bytes, metadata, time_updated) VALUES (%s, %Ld, %s, %Ld, %s, %Ld) ON CONFLICT(session_id) DO UPDATE SET visible_seq = MAX(visible_seq, excluded.visible_seq), root_blob = excluded.root_blob, bytes = excluded.bytes, metadata = excluded.metadata, time_updated = excluded.time_updated;"
         (Sqlite_store.sql_text row.Duck_db.crs_session_id)
         row.crs_visible_seq
         (Sqlite_store.sql_text row.crs_root_blob)
         row.crs_bytes
         (match row.crs_metadata with
          | Some m -> Sqlite_store.sql_text m
          | None -> "NULL")
         row.crs_updated)

let session_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write_classified db "codemode_repl_session" (fun duck ->
        Result.bind
          (fk_session_classified duck "codemode_repl_session"
             row.Duck_db.crs_session_id)
          (fun () ->
            Duck_db.codemode_repl_session_put_classified duck row))
  else
    exec_ok db
      (Printf.sprintf
         "INSERT INTO codemode_repl_session (session_id, visible_seq, root_blob, bytes, metadata, time_updated) VALUES (%s, %Ld, %s, %Ld, %s, %Ld) ON CONFLICT(session_id) DO UPDATE SET visible_seq = excluded.visible_seq, root_blob = excluded.root_blob, bytes = excluded.bytes, metadata = excluded.metadata, time_updated = excluded.time_updated;"
         (Sqlite_store.sql_text row.Duck_db.crs_session_id)
         row.crs_visible_seq
         (Sqlite_store.sql_text row.crs_root_blob)
         row.crs_bytes
         (match row.crs_metadata with
          | Some m -> Sqlite_store.sql_text m
          | None -> "NULL")
         row.crs_updated)

let session_delete (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    duck_write_classified db "codemode_repl_session" (fun duck ->
        Duck_db.codemode_repl_session_delete_classified duck
          session_id)
  else
    let matched = session_get db session_id <> None in
    match
      exec_ok db
        ("DELETE FROM codemode_repl_session WHERE session_id = "
        ^ Sqlite_store.sql_text session_id ^ ";")
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

(* ---- codemode_repl_blob / blob_ref ---- *)

let blob_columns = Duck_db.codemode_repl_blob_columns
let blob_ref_columns = Duck_db.codemode_repl_blob_ref_columns

let blob_of_cells = function
  | [ Some hash; Some bytes; Some data ] ->
      Some
        { Duck_db.crb_hash = hash; crb_bytes = num bytes;
          crb_data = data }
  | _ -> None

let blob_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write_classified db "codemode_repl_blob" (fun duck ->
        Duck_db.codemode_repl_blob_put_classified duck row)
  else
    exec_ok db
      (Printf.sprintf
         "INSERT OR REPLACE INTO codemode_repl_blob (hash, bytes, data) VALUES (%s, %Ld, %s);"
         (Sqlite_store.sql_text row.Duck_db.crb_hash)
         row.crb_bytes
         (Sqlite_store.sql_text row.crb_data))

let blob_get (db : Sqlite_store.t) hash =
  if Duck_backend.enabled () then
    duck_read_classified db "blob_get"
      (fun duck -> Duck_db.codemode_repl_blob_get_classified duck hash)
      None
  else
    match
      Sqlite_store.query_one db blob_columns
        ("FROM codemode_repl_blob WHERE hash = "
        ^ Sqlite_store.sql_text hash)
    with
    | Ok (Some cells) -> blob_of_cells cells
    | _ -> None

let blob_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    duck_read_classified db "blob_list"
      (fun duck -> Duck_db.codemode_repl_blob_list_classified duck)
      []
  else
    match
      Sqlite_store.query db blob_columns
        "FROM codemode_repl_blob ORDER BY hash ASC"
    with
    | Ok rows -> List.filter_map blob_of_cells rows
    | Error _ -> []

let blob_delete (db : Sqlite_store.t) hash =
  if Duck_backend.enabled () then
    duck_write_classified db "codemode_repl_blob" (fun duck ->
        Duck_db.codemode_repl_blob_delete_classified duck hash)
  else
    let matched = blob_get db hash <> None in
    match
      exec_ok db
        ("DELETE FROM codemode_repl_blob WHERE hash = "
        ^ Sqlite_store.sql_text hash ^ ";")
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

let blob_ref_of_cells = function
  | [ Some session_id; Some hash ] ->
      Some
        { Duck_db.crr_session_id = session_id; crr_hash = hash }
  | _ -> None

(* INSERT OR IGNORE by (session_id, hash) *)
let blob_ref_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write_classified db "codemode_repl_blob_ref" (fun duck ->
        Result.bind
          (fk_session_classified duck "codemode_repl_blob_ref"
             row.Duck_db.crr_session_id)
          (fun () ->
            Duck_db.codemode_repl_blob_ref_put_classified duck row))
  else
    exec_ok db
      (Printf.sprintf
         "INSERT OR IGNORE INTO codemode_repl_blob_ref (session_id, hash) VALUES (%s, %s);"
         (Sqlite_store.sql_text row.Duck_db.crr_session_id)
         (Sqlite_store.sql_text row.crr_hash))

let blob_ref_list_session (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    duck_read_classified db "blob_ref_list_session"
      (fun duck ->
        Duck_db.codemode_repl_blob_ref_list_session_classified duck
          session_id)
      []
  else
    match
      Sqlite_store.query db blob_ref_columns
        ("FROM codemode_repl_blob_ref WHERE session_id = "
        ^ Sqlite_store.sql_text session_id
        ^ " ORDER BY hash ASC")
    with
    | Ok rows -> List.filter_map blob_ref_of_cells rows
    | Error _ -> []

let blob_ref_delete_session (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    duck_write_classified db "codemode_repl_blob_ref" (fun duck ->
        Duck_db.codemode_repl_blob_ref_delete_session_classified duck
          session_id)
  else
    let n = List.length (blob_ref_list_session db session_id) in
    match
      exec_ok db
        ("DELETE FROM codemode_repl_blob_ref WHERE session_id = "
        ^ Sqlite_store.sql_text session_id ^ ";")
    with
    | Ok () -> Ok n
    | Error _ as e -> e

(* ---- composite caller shapes ---- *)

(* delete persisted state for one session + GC unreferenced
   blobs, one backend operation on duck *)
let delete_persisted (db : Sqlite_store.t) ~session_id =
  if Duck_backend.enabled () then
    (match
       duck_write_classified db "codemode_repl" (fun duck ->
           let ( let* ) = Result.bind in
           let* () = preflight_classified duck in
           let* _ =
             Duck_db.codemode_repl_session_delete_classified duck
               session_id
           in
           let* _ =
             Duck_db.codemode_repl_blob_ref_delete_session_classified
               duck session_id
           in
           let* _ =
             Duck_db.codemode_repl_blob_delete_unreferenced_classified
               duck
           in
           Ok ())
     with
     | Ok () -> ()
     | Error (Sqlite_store.Invalid msg) ->
         Printf.eprintf
           "codemode_repl duck backend: delete_persisted dropped: \
            %s\n%!"
           msg
     | Error _ -> ())
  else begin
    ignore
      (Sqlite_store.exec db
         ("DELETE FROM codemode_repl_session WHERE session_id = "
         ^ Sqlite_store.sql_text session_id ^ ";"));
    ignore
      (Sqlite_store.exec db
         ("DELETE FROM codemode_repl_blob_ref WHERE session_id = "
         ^ Sqlite_store.sql_text session_id ^ ";"));
    ignore
      (Sqlite_store.exec db
         "DELETE FROM codemode_repl_blob WHERE hash NOT IN (SELECT hash FROM codemode_repl_blob_ref);")
  end

(* fork: share source snapshot + blob refs with target when
   forked at or after its latest cell *)
let fork (db : Sqlite_store.t) ~source_id ~target_id ~through_seq =
  if source_id <> target_id then
    match session_get db source_id with
    | Some row
      when row.Duck_db.crs_visible_seq <= Int64.of_int through_seq
      ->
        if Duck_backend.enabled () then
          (match
             duck_write_classified db "codemode_repl" (fun duck ->
                 let ( let* ) = Result.bind in
                 let* () = preflight_classified duck in
                 let* _ =
                   Duck_db.codemode_repl_session_delete_classified
                     duck target_id
                 in
                 let* _ =
                   Duck_db.codemode_repl_blob_ref_delete_session_classified
                     duck target_id
                 in
                 let* _ =
                   Duck_db.codemode_repl_blob_delete_unreferenced_classified
                     duck
                 in
                 let* () =
                   Duck_db.codemode_repl_session_put_classified duck
                     { row with crs_session_id = target_id }
                 in
                 Duck_db.codemode_repl_blob_ref_copy_session_classified
                   duck ~source_id ~target_id)
           with
           | Ok () -> ()
           | Error (Sqlite_store.Invalid msg) ->
               Printf.eprintf
                 "codemode_repl duck backend: fork dropped: %s\n%!"
                 msg
           | Error _ -> ())
        else begin
          delete_persisted db ~session_id:target_id;
          ignore
            (Sqlite_store.exec db
               (Printf.sprintf
                  "INSERT INTO codemode_repl_session (session_id, visible_seq, root_blob, bytes, metadata, time_updated) SELECT %s, visible_seq, root_blob, bytes, metadata, time_updated FROM codemode_repl_session WHERE session_id = %s ON CONFLICT(session_id) DO UPDATE SET visible_seq = excluded.visible_seq, root_blob = excluded.root_blob, bytes = excluded.bytes, metadata = excluded.metadata, time_updated = excluded.time_updated;"
                  (Sqlite_store.sql_text target_id)
                  (Sqlite_store.sql_text source_id)));
          ignore
            (Sqlite_store.exec db
               (Printf.sprintf
                  "INSERT OR IGNORE INTO codemode_repl_blob_ref (session_id, hash) SELECT %s, hash FROM codemode_repl_blob_ref WHERE session_id = %s;"
                  (Sqlite_store.sql_text target_id)
                  (Sqlite_store.sql_text source_id)))
        end
    | _ -> ()

(* releaseFrom: drop persisted state whose latest cell is at
   or after [seq]; returns whether it dropped *)
let release_from (db : Sqlite_store.t) ~session_id ~seq =
  match session_get db session_id with
  | Some row when row.Duck_db.crs_visible_seq >= Int64.of_int seq
    ->
      delete_persisted db ~session_id;
      true
  | _ -> false
