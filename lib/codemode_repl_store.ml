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
   next persist.
   Phase 186: OPENCODE_DUCK_DAEMON routes the whole family
   through the daemon (generic row ops + one transaction
   for composites, FK pre-check with the embedded message,
   GC computed from the listed ref/blob rows); unset/empty
   keeps the embedded bodies below byte for byte, and an
   unreachable/wrong-db daemon keeps the embedded shapes
   with no silent fallback. *)

type blob_row = Duck_domain.codemode_repl_blob_row
type blob_ref_row = Duck_domain.codemode_repl_blob_ref_row
type session_row = Duck_domain.codemode_repl_session_row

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
  match Duck_domain.session_v2_exists_classified duck id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified table "session_id" "session_v2"
  | Error _ as e -> e

(* composites preflight every table they touch, so a
   refusal writes nothing and leaves no partial deletion
   in memory for the next successful persist *)
let preflight_classified duck =
  let ( let* ) = Result.bind in
  let* _ = Duck_domain.codemode_repl_session_all_classified duck in
  let* _ = Duck_domain.codemode_repl_blob_all_classified duck in
  let* _ = Duck_domain.codemode_repl_blob_ref_all_classified duck in
  Ok ()

let num s = Option.value (Int64.of_string_opt s) ~default:0L

(* ---- codemode_repl_session ---- *)

let session_columns = Duck_db.codemode_repl_session_columns

let session_of_cells = function
  | [ Some session_id; Some visible_seq; Some root_blob;
      Some bytes; metadata; Some updated ] ->
      Some
        { Duck_domain.crs_session_id = session_id;
          crs_visible_seq = num visible_seq;
          crs_root_blob = root_blob; crs_bytes = num bytes;
          crs_metadata = metadata; crs_updated = num updated }
  | _ -> None

let session_get_embedded (db : Sqlite_store.t) session_id =
  duck_read_classified db "session_get"
    (fun duck ->
      Duck_domain.codemode_repl_session_get_classified duck session_id)
    None

let session_list_embedded (db : Sqlite_store.t) =
  duck_read_classified db "session_list"
    (fun duck -> Duck_domain.codemode_repl_session_list_classified duck)
    []

(* repl commit: visible_seq never moves backwards *)
let session_commit_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "codemode_repl_session" (fun duck ->
      Result.bind
        (fk_session_classified duck "codemode_repl_session"
           row.Duck_domain.crs_session_id)
        (fun () ->
          Duck_domain.codemode_repl_session_commit_classified duck row))

let session_put_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "codemode_repl_session" (fun duck ->
      Result.bind
        (fk_session_classified duck "codemode_repl_session"
           row.Duck_domain.crs_session_id)
        (fun () ->
          Duck_domain.codemode_repl_session_put_classified duck row))

let session_delete_embedded (db : Sqlite_store.t) session_id =
  duck_write_classified db "codemode_repl_session" (fun duck ->
      Duck_domain.codemode_repl_session_delete_classified duck
        session_id)

(* ---- codemode_repl_blob / blob_ref ---- *)

let blob_columns = Duck_db.codemode_repl_blob_columns
let blob_ref_columns = Duck_db.codemode_repl_blob_ref_columns

let blob_of_cells = function
  | [ Some hash; Some bytes; Some data ] ->
      Some
        { Duck_domain.crb_hash = hash; crb_bytes = num bytes;
          crb_data = data }
  | _ -> None

let blob_put_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "codemode_repl_blob" (fun duck ->
      Duck_domain.codemode_repl_blob_put_classified duck row)

let blob_get_embedded (db : Sqlite_store.t) hash =
  duck_read_classified db "blob_get"
    (fun duck -> Duck_domain.codemode_repl_blob_get_classified duck hash)
    None

let blob_list_embedded (db : Sqlite_store.t) =
  duck_read_classified db "blob_list"
    (fun duck -> Duck_domain.codemode_repl_blob_list_classified duck)
    []

let blob_delete_embedded (db : Sqlite_store.t) hash =
  duck_write_classified db "codemode_repl_blob" (fun duck ->
      Duck_domain.codemode_repl_blob_delete_classified duck hash)

let blob_ref_of_cells = function
  | [ Some session_id; Some hash ] ->
      Some
        { Duck_domain.crr_session_id = session_id; crr_hash = hash }
  | _ -> None

(* INSERT OR IGNORE by (session_id, hash) *)
let blob_ref_put_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "codemode_repl_blob_ref" (fun duck ->
      Result.bind
        (fk_session_classified duck "codemode_repl_blob_ref"
           row.Duck_domain.crr_session_id)
        (fun () ->
          Duck_domain.codemode_repl_blob_ref_put_classified duck row))

let blob_ref_list_session_embedded (db : Sqlite_store.t) session_id =
  duck_read_classified db "blob_ref_list_session"
    (fun duck ->
      Duck_domain.codemode_repl_blob_ref_list_session_classified duck
        session_id)
    []

let blob_ref_delete_session_embedded (db : Sqlite_store.t) session_id =
  duck_write_classified db "codemode_repl_blob_ref" (fun duck ->
      Duck_domain.codemode_repl_blob_ref_delete_session_classified duck
        session_id)

(* ---- composite caller shapes ---- *)

(* delete persisted state for one session + GC unreferenced
   blobs, one backend operation on duck *)
let delete_persisted_embedded (db : Sqlite_store.t) ~session_id =
  (match
     duck_write_classified db "codemode_repl" (fun duck ->
         let ( let* ) = Result.bind in
         let* () = preflight_classified duck in
         let* _ =
           Duck_domain.codemode_repl_session_delete_classified duck
             session_id
         in
         let* _ =
           Duck_domain.codemode_repl_blob_ref_delete_session_classified
             duck session_id
         in
         let* _ =
           Duck_domain.codemode_repl_blob_delete_unreferenced_classified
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

(* fork: share source snapshot + blob refs with target when
   forked at or after its latest cell *)
let fork_embedded (db : Sqlite_store.t) ~source_id ~target_id ~through_seq =
  if source_id <> target_id then
    match session_get_embedded db source_id with
    | Some row
      when row.Duck_domain.crs_visible_seq <= Int64.of_int through_seq
      ->
        ((match
           duck_write_classified db "codemode_repl" (fun duck ->
               let ( let* ) = Result.bind in
               let* () = preflight_classified duck in
               let* _ =
                 Duck_domain.codemode_repl_session_delete_classified
                   duck target_id
               in
               let* _ =
                 Duck_domain.codemode_repl_blob_ref_delete_session_classified
                   duck target_id
               in
               let* _ =
                 Duck_domain.codemode_repl_blob_delete_unreferenced_classified
                   duck
               in
               let* () =
                 Duck_domain.codemode_repl_session_put_classified duck
                   { row with crs_session_id = target_id }
               in
               Duck_domain.codemode_repl_blob_ref_copy_session_classified
                 duck ~source_id ~target_id)
         with
         | Ok () -> ()
         | Error (Sqlite_store.Invalid msg) ->
             Printf.eprintf
               "codemode_repl duck backend: fork dropped: %s\n%!"
               msg
         | Error _ -> ()))
    | _ -> ()

(* releaseFrom: drop persisted state whose latest cell is at
   or after [seq]; returns whether it dropped *)
let release_from_embedded (db : Sqlite_store.t) ~session_id ~seq =
  match session_get_embedded db session_id with
  | Some row when row.Duck_domain.crs_visible_seq >= Int64.of_int seq
    ->
      delete_persisted_embedded db ~session_id;
      true
  | _ -> false

(* ---- Phase 186: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_write (db : Sqlite_store.t) sock f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok v -> Ok v
  | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message)

let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "codemode_repl duck daemon: %s failed: %s\n%!"
        label e.Duck_db.message;
      default

let daemon_session_rows call =
  Duck_client.rows call "codemode_repl_session"
    Duck_db.codemode_repl_session_columns
    Duck_domain.codemode_repl_session_row_of_cells

let daemon_blob_rows call =
  Duck_client.rows call "codemode_repl_blob"
    Duck_db.codemode_repl_blob_columns
    Duck_domain.codemode_repl_blob_row_of_cells

let daemon_ref_rows call =
  Duck_client.rows call "codemode_repl_blob_ref"
    Duck_db.codemode_repl_blob_ref_columns
    Duck_domain.codemode_repl_blob_ref_row_of_cells

(* Phase 194: single-row reads ride row_get. *)
let daemon_session_get call session_id =
  Duck_client.get call "codemode_repl_session"
    Duck_db.codemode_repl_session_columns
    [ ("session_id", Duck_db.Text session_id) ]
    Duck_domain.codemode_repl_session_row_of_cells

let daemon_blob_get call hash =
  Duck_client.get call "codemode_repl_blob"
    Duck_db.codemode_repl_blob_columns
    [ ("hash", Duck_db.Text hash) ]
    Duck_domain.codemode_repl_blob_row_of_cells

let daemon_ref_get call session_id hash =
  Duck_client.get call "codemode_repl_blob_ref"
    Duck_db.codemode_repl_blob_ref_columns
    [ ("session_id", Duck_db.Text session_id);
      ("hash", Duck_db.Text hash) ]
    Duck_domain.codemode_repl_blob_ref_row_of_cells

let daemon_fk_session call table session_id =
  Duck_client.fk call ~table ~column:"session_id"
    ~parent:"session_v2" ~parent_columns:Duck_db.session_v2_columns
    session_id

(* preflight all three tables, like the embedded composite *)
let daemon_preflight call =
  let* sessions = daemon_session_rows call in
  let* blobs = daemon_blob_rows call in
  let* refs = daemon_ref_rows call in
  Ok (sessions, blobs, refs)

(* GC ops: blob rows no surviving ref names *)
let daemon_gc_ops blobs refs_left =
  let referenced =
    List.map (fun r -> r.Duck_domain.crr_hash) refs_left
  in
  blobs
  |> List.filter (fun b ->
         not (List.mem b.Duck_domain.crb_hash referenced))
  |> List.map (fun b ->
         Duck_client.delete_keys_op "codemode_repl_blob"
           [ ("hash", Duck_db.Text b.Duck_domain.crb_hash) ])

let session_get db session_id =
  match Duck_client.socket () with
  | None -> session_get_embedded db session_id
  | Some sock ->
      daemon_read db sock "session_get"
        (fun call -> daemon_session_get call session_id)
        None

let session_list db =
  match Duck_client.socket () with
  | None -> session_list_embedded db
  | Some sock ->
      daemon_read db sock "session_list"
        (fun call ->
          Result.map
            (List.sort (fun a b ->
                 String.compare a.Duck_domain.crs_session_id
                   b.crs_session_id))
            (daemon_session_rows call))
        []

let session_commit db row =
  match Duck_client.socket () with
  | None -> session_commit_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.codemode_repl_session_cells row)
          in
          let* () =
            daemon_fk_session call "codemode_repl_session"
              row.Duck_domain.crs_session_id
          in
          let* old =
            daemon_session_get call row.Duck_domain.crs_session_id
          in
          let row =
            match old with
            | Some old
              when old.Duck_domain.crs_visible_seq > row.Duck_domain.crs_visible_seq ->
                { row with crs_visible_seq = old.Duck_domain.crs_visible_seq }
            | _ -> row
          in
          Duck_client.apply call
            [ Duck_client.replace_op "codemode_repl_session"
                [ "session_id" ]
                (Duck_domain.codemode_repl_session_cells row) ])

let session_put db row =
  match Duck_client.socket () with
  | None -> session_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.codemode_repl_session_cells row)
          in
          let* () =
            daemon_fk_session call "codemode_repl_session"
              row.Duck_domain.crs_session_id
          in
          let* _ =
            daemon_session_get call row.Duck_domain.crs_session_id
          in
          Duck_client.apply call
            [ Duck_client.replace_op "codemode_repl_session"
                [ "session_id" ]
                (Duck_domain.codemode_repl_session_cells row) ])

let session_delete db session_id =
  match Duck_client.socket () with
  | None -> session_delete_embedded db session_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ = daemon_session_get call session_id in
          Result.map (fun n -> n > 0)
            (Duck_client.apply_count call
               [ Duck_client.delete_keys_op "codemode_repl_session"
                   [ ("session_id", Duck_db.Text session_id) ] ]))

let blob_put db row =
  match Duck_client.socket () with
  | None -> blob_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.codemode_repl_blob_cells row)
          in
          let* _ = daemon_blob_get call row.Duck_domain.crb_hash in
          Duck_client.apply call
            [ Duck_client.replace_op "codemode_repl_blob" [ "hash" ]
                (Duck_domain.codemode_repl_blob_cells row) ])

let blob_get db hash =
  match Duck_client.socket () with
  | None -> blob_get_embedded db hash
  | Some sock ->
      daemon_read db sock "blob_get"
        (fun call -> daemon_blob_get call hash)
        None

let blob_list db =
  match Duck_client.socket () with
  | None -> blob_list_embedded db
  | Some sock ->
      daemon_read db sock "blob_list"
        (fun call ->
          Result.map
            (List.sort (fun a b ->
                 String.compare a.Duck_domain.crb_hash b.crb_hash))
            (daemon_blob_rows call))
        []

let blob_delete db hash =
  match Duck_client.socket () with
  | None -> blob_delete_embedded db hash
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ = daemon_blob_get call hash in
          Result.map (fun n -> n > 0)
            (Duck_client.apply_count call
               [ Duck_client.delete_keys_op "codemode_repl_blob"
                   [ ("hash", Duck_db.Text hash) ] ]))

let blob_ref_put db row =
  match Duck_client.socket () with
  | None -> blob_ref_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.codemode_repl_blob_ref_cells row)
          in
          let* () =
            daemon_fk_session call "codemode_repl_blob_ref"
              row.Duck_domain.crr_session_id
          in
          let* existing =
            daemon_ref_get call row.Duck_domain.crr_session_id
              row.Duck_domain.crr_hash
          in
          if existing <> None then Ok ()
          else
            Duck_client.apply call
              [ Duck_client.put_op "codemode_repl_blob_ref"
                  (Duck_domain.codemode_repl_blob_ref_cells row) ])

let blob_ref_list_session db session_id =
  match Duck_client.socket () with
  | None -> blob_ref_list_session_embedded db session_id
  | Some sock ->
      daemon_read db sock "blob_ref_list_session"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter (fun r ->
                     r.Duck_domain.crr_session_id = session_id)
              |> List.sort (fun a b ->
                     String.compare a.Duck_domain.crr_hash b.crr_hash))
            (daemon_ref_rows call))
        []

let blob_ref_delete_session db session_id =
  match Duck_client.socket () with
  | None -> blob_ref_delete_session_embedded db session_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            Duck_client.get_row call "codemode_repl_blob_ref"
              Duck_db.codemode_repl_blob_ref_columns
              [ ("session_id", Duck_db.Text session_id) ]
          in
          Duck_client.apply_count call
            [ Duck_client.delete_keys_op "codemode_repl_blob_ref"
                [ ("session_id", Duck_db.Text session_id) ] ])

let delete_persisted db ~session_id =
  match Duck_client.socket () with
  | None -> delete_persisted_embedded db ~session_id
  | Some sock -> (
      match
        daemon_write db sock (fun call ->
            let* (_sessions, blobs, refs) = daemon_preflight call in
            let refs_left =
              List.filter
                (fun r -> r.Duck_domain.crr_session_id <> session_id)
                refs
            in
            Duck_client.apply call
              ([ Duck_client.delete_keys_op
                   "codemode_repl_session"
                   [ ("session_id", Duck_db.Text session_id) ];
                 Duck_client.delete_keys_op
                   "codemode_repl_blob_ref"
                   [ ("session_id", Duck_db.Text session_id) ] ]
              @ daemon_gc_ops blobs refs_left))
      with
      | Ok () -> ()
      | Error (Sqlite_store.Invalid msg) ->
          Printf.eprintf
            "codemode_repl duck daemon: delete_persisted \
             dropped: %s\n%!"
            msg
      | Error _ -> ())

let fork db ~source_id ~target_id ~through_seq =
  match Duck_client.socket () with
  | None -> fork_embedded db ~source_id ~target_id ~through_seq
  | Some sock ->
      if source_id <> target_id then
        match session_get db source_id with
        | Some row
          when row.Duck_domain.crs_visible_seq
               <= Int64.of_int through_seq -> (
            match
              daemon_write db sock (fun call ->
                  let* (_sessions, blobs, refs) =
                    daemon_preflight call
                  in
                  let refs_left =
                    List.filter
                      (fun r ->
                        r.Duck_domain.crr_session_id <> target_id)
                      refs
                  in
                  let copied =
                    refs
                    |> List.filter (fun r ->
                           r.Duck_domain.crr_session_id = source_id)
                    |> List.filter (fun r ->
                           not
                             (List.exists
                                (fun x ->
                                  x.Duck_domain.crr_session_id
                                  = target_id
                                  && x.Duck_domain.crr_hash = r.Duck_domain.crr_hash)
                                refs_left))
                    |> List.map (fun r ->
                           Duck_client.put_op
                             "codemode_repl_blob_ref"
                             (Duck_domain.codemode_repl_blob_ref_cells
                                { Duck_domain.crr_session_id =
                                    target_id;
                                  crr_hash = r.Duck_domain.crr_hash }))
                  in
                  Duck_client.apply call
                    ([ Duck_client.delete_keys_op
                         "codemode_repl_session"
                         [ ("session_id",
                            Duck_db.Text target_id) ];
                       Duck_client.delete_keys_op
                         "codemode_repl_blob_ref"
                         [ ("session_id",
                            Duck_db.Text target_id) ] ]
                    @ daemon_gc_ops blobs refs_left
                    @ [ Duck_client.replace_op
                          "codemode_repl_session" [ "session_id" ]
                          (Duck_domain.codemode_repl_session_cells
                             { row with
                               crs_session_id = target_id }) ]
                    @ copied))
            with
            | Ok () -> ()
            | Error (Sqlite_store.Invalid msg) ->
                Printf.eprintf
                  "codemode_repl duck daemon: fork dropped: %s\n%!"
                  msg
            | Error _ -> ())
        | _ -> ()

let release_from db ~session_id ~seq =
  match Duck_client.socket () with
  | None -> release_from_embedded db ~session_id ~seq
  | Some _ -> (
      match session_get db session_id with
      | Some row
        when row.Duck_domain.crs_visible_seq >= Int64.of_int seq ->
          delete_persisted db ~session_id;
          true
      | _ -> false)
