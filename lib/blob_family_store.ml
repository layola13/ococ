(* blob family rows, duck-db phase 15.

   blob/blob_ref (legacy): no OCaml SQL caller left, this
   module is the wiring point (put/get/list/delete), like
   account in phase 14.  blob.data is unbounded in sqlite;
   on duck it is a Text cell under the 1MiB cell bound --
   over-bound puts error honestly and keep the old row.
   blob_v2/blob_ref_v2: blob_store dispatches here for its
   catalog row operations (bytes stay files under
   <data>/blobs/<hash>).  sqlite_store's blob_refs_sql
   message-append scripts still write sqlite, so duck
   blob_store reads miss session-media rows and remove_session
   cleanup likewise (known cross-backend gap, same shape as
   session_asset phase 14).  FK CASCADEs are not enforced on
   duck; delete_session/delete_hash are the compensations.
   Explicit sqlite behaviour is the plain SQL below.
   Phase 108: every duck call below goes through the
   classified twins (phases 88/92/105), never the plain
   swallowing forms -- a corrupt blob_ref_v2 index must not
   read as "not referenced" in [blob_v2_remove] (Blob_store
   then unlinks the file), nor a corrupt blob_v2 hash index
   as [Ok false] in [blob_v2_hash_exists_result] (reclaim
   then unlinks a live file).  Read shapes (option/list/
   bool) are kept, failures log to stderr; write shapes keep
   their result form with the verbatim message; composite
   deletes preflight every table they touch so a refusal
   writes nothing. *)

type blob_row = Duck_domain.blob_row
type blob_ref_row = Duck_domain.blob_ref_row
type blob_v2_row = Duck_domain.blob_v2_row
type blob_ref_v2_row = Duck_domain.blob_ref_v2_row

let blob_columns = Duck_db.blob_columns
let blob_ref_columns = Duck_db.blob_ref_columns
let blob_v2_columns = Duck_db.blob_v2_columns
let blob_ref_v2_columns = Duck_db.blob_ref_v2_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "blob_family" db.Sqlite_store.path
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

(* read shapes are kept (option/list/bool); a classified
   failure is no longer silent *)
let duck_read_classified (db : Sqlite_store.t) label f default =
  with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf "blob_family duck backend: %s failed: %s\n%!"
              label e.Duck_db.message;
            default)

(* classified FK parent checks: a corrupt parent table
   reports its corruption, a truly missing parent keeps the
   historical FK message verbatim *)
let fk_session_classified duck table id =
  match Duck_domain.session_v2_exists_classified duck id with
  | Ok true -> Ok ()
  | Ok false -> Duck_db.fk_error_classified table "session_id" "session_v2"
  | Error _ as e -> e

let fk_blob_classified duck table hash =
  match Duck_domain.blob_get_classified duck hash with
  | Ok (Some _) -> Ok ()
  | Ok None -> Duck_db.fk_error_classified table "hash" "blob"
  | Error _ as e -> e

let fk_blob_v2_classified duck table id =
  match Duck_domain.blob_v2_get_classified duck id with
  | Ok (Some _) -> Ok ()
  | Ok None -> Duck_db.fk_error_classified table "blob_id" "blob_v2"
  | Error _ as e -> e

let num s = Option.value (Int64.of_string_opt s) ~default:0L
let num_opt = Option.map num

(* ---- blob (legacy) ---- *)

let blob_cells r : string option list =
  let i64 n = Some (Int64.to_string n) in
  [ Some r.Duck_domain.blo_hash; Some r.blo_mime; i64 r.blo_bytes;
    Option.map Int64.to_string r.blo_width;
    Option.map Int64.to_string r.blo_height; Some r.blo_data;
    i64 r.blo_created ]

let blob_of_cells = function
  | [ Some hash; Some mime; Some bytes; width; height; Some data;
      Some created ] ->
      Some
        { Duck_domain.blo_hash = hash; blo_mime = mime;
          blo_bytes = num bytes; blo_width = num_opt width;
          blo_height = num_opt height; blo_data = data;
          blo_created = num created }
  | _ -> None

let blob_put_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "blob" (fun duck ->
      Duck_domain.blob_put_classified duck row)

let blob_get_embedded (db : Sqlite_store.t) hash =
  duck_read_classified db "blob_get"
    (fun duck -> Duck_domain.blob_get_classified duck hash)
    None

let blob_list_embedded (db : Sqlite_store.t) =
  duck_read_classified db "blob_list"
    (fun duck -> Duck_domain.blob_list_classified duck)
    []

let blob_delete_embedded (db : Sqlite_store.t) hash =
  duck_write_classified db "blob" (fun duck ->
      (* FK ON DELETE CASCADE compensation (phase 20):
         blob_ref rows naming this hash go with it.
         Preflight the ref table so a corrupt ref segment
         refuses before the blob row is touched. *)
      Result.bind (Duck_domain.blob_ref_all_classified duck)
        (fun _ ->
          match Duck_domain.blob_delete_classified duck hash with
          | Ok matched ->
              Result.map
                (fun _ -> matched)
                (Duck_domain.blob_ref_delete_hash_classified duck hash)
          | Error _ as e -> e))

(* ---- blob_ref (legacy) ---- *)

let blob_ref_cells r : string option list =
  [ Some r.Duck_domain.bref_session_id; Some r.bref_message_id;
    Some r.bref_hash; Some (Int64.to_string r.bref_seq) ]

let blob_ref_of_cells = function
  | [ Some session_id; Some message_id; Some hash; Some seq ] ->
      Some
        { Duck_domain.bref_session_id = session_id;
          bref_message_id = message_id; bref_hash = hash;
          bref_seq = num seq }
  | _ -> None

let blob_ref_put_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "blob_ref" (fun duck ->
      Result.bind
        (fk_session_classified duck "blob_ref"
           row.Duck_domain.bref_session_id)
        (fun () ->
          Result.bind (fk_blob_classified duck "blob_ref" row.bref_hash)
            (fun () -> Duck_domain.blob_ref_put_classified duck row)))

let blob_ref_list_session_embedded (db : Sqlite_store.t) session_id =
  duck_read_classified db "blob_ref_list_session"
    (fun duck ->
      Duck_domain.blob_ref_list_session_classified duck session_id)
    []

let blob_ref_delete_embedded (db : Sqlite_store.t) session_id message_id hash =
  duck_write_classified db "blob_ref" (fun duck ->
      Duck_domain.blob_ref_delete_classified duck session_id message_id
        hash)

let blob_ref_delete_session_embedded (db : Sqlite_store.t) session_id =
  duck_write_classified db "blob_ref" (fun duck ->
      Duck_domain.blob_ref_delete_session_classified duck session_id)

let blob_ref_delete_hash_embedded (db : Sqlite_store.t) hash =
  duck_write_classified db "blob_ref" (fun duck ->
      Duck_domain.blob_ref_delete_hash_classified duck hash)

(* ---- blob_v2 ---- *)

let blob_v2_cells r : string option list =
  let i64 n = Some (Int64.to_string n) in
  [ Some r.Duck_domain.bv2_id; r.bv2_session_id; Some r.bv2_hash;
    Some r.bv2_mime; i64 r.bv2_bytes; r.bv2_name;
    Option.map Int64.to_string r.bv2_width;
    Option.map Int64.to_string r.bv2_height;
    Option.map Int64.to_string r.bv2_duration_ms; r.bv2_metadata;
    i64 r.bv2_created; i64 r.bv2_updated ]

let blob_v2_of_cells = function
  | [ Some id; session_id; Some hash; Some mime; Some bytes; name;
      width; height; duration_ms; metadata; Some created;
      Some updated ] ->
      Some
        { Duck_domain.bv2_id = id; bv2_session_id = session_id;
          bv2_hash = hash; bv2_mime = mime; bv2_bytes = num bytes;
          bv2_name = name; bv2_width = num_opt width;
          bv2_height = num_opt height;
          bv2_duration_ms = num_opt duration_ms;
          bv2_metadata = metadata; bv2_created = num created;
          bv2_updated = num updated }
  | _ -> None

let blob_v2_insert_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "blob_v2" (fun duck ->
      Duck_domain.blob_v2_insert_classified duck row)

let blob_v2_put_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "blob_v2" (fun duck ->
      Duck_domain.blob_v2_put_classified duck row)

let blob_v2_get_embedded (db : Sqlite_store.t) id =
  duck_read_classified db "blob_v2_get"
    (fun duck -> Duck_domain.blob_v2_get_classified duck id)
    None

let blob_v2_list_embedded (db : Sqlite_store.t) =
  duck_read_classified db "blob_v2_list"
    (fun duck -> Duck_domain.blob_v2_list_classified duck)
    []

let blob_v2_update_embedded (db : Sqlite_store.t) id ~name ~metadata ~updated =
  duck_write_classified db "blob_v2" (fun duck ->
      Duck_domain.blob_v2_update_classified duck id ~name ~metadata
        ~updated)

let blob_v2_delete_embedded (db : Sqlite_store.t) id =
  duck_write_classified db "blob_v2" (fun duck ->
      (* FK compensation (phase 20): blob_ref_v2 CASCADE,
         session_asset.blob_id SET NULL.  Preflight both
         tables so a corrupt segment refuses before the
         catalog row is touched. *)
      let ( let* ) = Result.bind in
      let* _ = Duck_domain.blob_ref_v2_all_classified duck in
      let* _ = Duck_domain.session_asset_all_classified duck in
      match Duck_domain.blob_v2_delete_classified duck id with
      | Ok matched ->
          let* _ =
            Duck_domain.blob_ref_v2_delete_blob_classified duck id
          in
          let* _ =
            Duck_domain.session_asset_clear_blob_classified duck id
          in
          Ok matched
      | Error _ as e -> e)

(* Error stays visible so reclaim can retry instead of
   unlinking a file whose row may still exist. *)
let blob_v2_hash_exists_result_embedded (db : Sqlite_store.t) hash =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match Duck_domain.blob_v2_hash_exists_classified state.duck hash with
        | Ok exists -> Ok exists
        | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let blob_v2_hash_exists_embedded (db : Sqlite_store.t) hash =
  match blob_v2_hash_exists_result_embedded db hash with
  | Ok exists -> exists
  | Error e ->
      Printf.eprintf
        "blob_family duck backend: blob_v2_hash_exists failed: %s\n%!"
        (Sqlite_store.error_to_string e);
      false

(* ---- blob_ref_v2 ---- *)

let blob_ref_v2_cells r : string option list =
  [ Some r.Duck_domain.br2_session_id; Some r.br2_message_id;
    Some r.br2_blob_id; Some (Int64.to_string r.br2_seq) ]

let blob_ref_v2_of_cells = function
  | [ Some session_id; Some message_id; Some blob_id; Some seq ] ->
      Some
        { Duck_domain.br2_session_id = session_id;
          br2_message_id = message_id; br2_blob_id = blob_id;
          br2_seq = num seq }
  | _ -> None

let blob_ref_v2_put_embedded (db : Sqlite_store.t) row =
  duck_write_classified db "blob_ref_v2" (fun duck ->
      Result.bind
        (fk_session_classified duck "blob_ref_v2"
           row.Duck_domain.br2_session_id)
        (fun () ->
          Result.bind
            (fk_blob_v2_classified duck "blob_ref_v2" row.br2_blob_id)
            (fun () -> Duck_domain.blob_ref_v2_put_classified duck row)))

let blob_ref_v2_list_session_embedded (db : Sqlite_store.t) session_id =
  duck_read_classified db "blob_ref_v2_list_session"
    (fun duck ->
      Duck_domain.blob_ref_v2_list_session_classified duck session_id)
    []

let blob_ref_v2_exists_blob_embedded (db : Sqlite_store.t) blob_id =
  duck_read_classified db "blob_ref_v2_exists_blob"
    (fun duck ->
      Duck_domain.blob_ref_v2_exists_blob_classified duck blob_id)
    false

let blob_ref_v2_delete_embedded (db : Sqlite_store.t) session_id message_id blob_id =
  duck_write_classified db "blob_ref_v2" (fun duck ->
      Duck_domain.blob_ref_v2_delete_classified duck session_id message_id
        blob_id)

let blob_ref_v2_delete_session_embedded (db : Sqlite_store.t) session_id =
  duck_write_classified db "blob_ref_v2" (fun duck ->
      Duck_domain.blob_ref_v2_delete_session_classified duck session_id)

let blob_ref_v2_delete_blob_embedded (db : Sqlite_store.t) blob_id =
  duck_write_classified db "blob_ref_v2" (fun duck ->
      Duck_domain.blob_ref_v2_delete_blob_classified duck blob_id)

(* blob_store remove, one backend operation: reference check,
   row delete and hash-still-used check under the duck lock /
   sqlite write transaction, so a same-bytes write cannot land
   between them and lose its file.  Returns the removed row
   and whether another row still names its hash. *)
type remove_outcome =
  | Removed of blob_v2_row * bool
  | Remove_not_found
  | Remove_in_use

let blob_v2_remove_embedded (db : Sqlite_store.t) id =
  duck_write_classified db "blob_v2" (fun duck ->
      (* unreadable is not "unreferenced": a classified
         failure at any step refuses with zero writes, so
         Blob_store.remove never unlinks on a guess.  The
         hash-exists and session_asset preflights run
         before the row delete for the same reason. *)
      let ( let* ) = Result.bind in
      let* in_use =
        Duck_domain.blob_ref_v2_exists_blob_classified duck id
      in
      if in_use then Ok Remove_in_use
      else
        let* row = Duck_domain.blob_v2_get_classified duck id in
        match row with
        | None -> Ok Remove_not_found
        | Some row ->
            let* _ = Duck_domain.session_asset_all_classified duck in
            let* _ =
              Duck_domain.blob_v2_hash_exists_classified duck
                row.Duck_domain.bv2_hash
            in
            let* _ = Duck_domain.blob_v2_delete_classified duck id in
            (* FK SET NULL compensation (phase 20) *)
            let* _ =
              Duck_domain.session_asset_clear_blob_classified duck id
            in
            let* still_used =
              Duck_domain.blob_v2_hash_exists_classified duck
                row.Duck_domain.bv2_hash
            in
            Ok (Removed (row, still_used)))

(* ---- Phase 183: thin-client dispatch ---- *)

let ( let* ) = Result.bind

(* Writes: one daemon transaction; classified errors keep
   the embedded write shape (Invalid, message verbatim). *)
let daemon_write (db : Sqlite_store.t) sock f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok v -> Ok v
  | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message)

(* Reads: embedded read shapes kept, failure logs. *)
let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "blob_family duck daemon: %s failed: %s\n%!"
        label e.Duck_db.message;
      default

let daemon_rows call table columns parse =
  Result.map (List.filter_map parse)
    (Duck_client.list_rows call table columns)

(* FK parent pre-check, same message as the embedded
   dispatch checks; a corrupt parent table surfaces its
   classified error from the list. *)
(* Phase 194: FK parent probe rides row_get via the
   shared helper. *)
let daemon_fk call ~table ~column ~parent ~parent_columns id =
  Duck_client.fk call ~table ~column ~parent ~parent_columns id

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call table columns pairs parse =
  Duck_client.get call table columns pairs parse

let daemon_ensure call table columns pairs =
  Duck_client.get_row call table columns pairs

let daemon_fk_session call table id =
  daemon_fk call ~table ~column:"session_id" ~parent:"session_v2"
    ~parent_columns:Duck_db.session_v2_columns id

let daemon_apply call ops =
  Result.map (fun _ -> ()) (Duck_client.apply_ops call ops)

let daemon_apply_count call ops =
  let* payloads = Duck_client.apply_ops call ops in
  match payloads with
  | [ payload ] -> (
      match Duck_client.count_of_payload payload with
      | Some n -> Ok n
      | None ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed delete reply"))
  | _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed delete reply")

let text cell = Duck_db.Text cell

let blob_put db row =
  match Duck_client.socket () with
  | None -> blob_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob" blob_columns
              [ ("hash", text row.Duck_domain.blo_hash) ]
          in
          daemon_apply call
            [ Duck_client.replace_op "blob" [ "hash" ]
                (Duck_domain.blob_cells row) ])

let blob_get db hash =
  match Duck_client.socket () with
  | None -> blob_get_embedded db hash
  | Some sock ->
      daemon_read db sock "blob_get"
        (fun call ->
          daemon_get call "blob" blob_columns
            [ ("hash", text hash) ] Duck_domain.blob_row_of_cells)
        None

let blob_list db =
  match Duck_client.socket () with
  | None -> blob_list_embedded db
  | Some sock ->
      daemon_read db sock "blob_list"
        (fun call ->
          daemon_rows call "blob" blob_columns
            Duck_domain.blob_row_of_cells)
        []

let blob_delete db hash =
  match Duck_client.socket () with
  | None -> blob_delete_embedded db hash
  | Some sock ->
      daemon_write db sock (fun call ->
          let* existing =
            daemon_get call "blob" blob_columns
              [ ("hash", text hash) ] Duck_domain.blob_row_of_cells
          in
          let* _ =
            daemon_ensure call "blob_ref" blob_ref_columns
              [ ("hash", text hash) ]
          in
          let matched = existing <> None in
          (* the blob delete cascades blob_ref rows; the
             explicit ref delete mirrors the embedded
             compensation for orphan refs *)
          let* () =
            daemon_apply call
              [ Duck_client.delete_keys_op "blob"
                  [ ("hash", text hash) ];
                Duck_client.delete_keys_op "blob_ref"
                  [ ("hash", text hash) ] ]
          in
          Ok matched)

let blob_ref_put db row =
  match Duck_client.socket () with
  | None -> blob_ref_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            daemon_fk_session call "blob_ref"
              row.Duck_domain.bref_session_id
          in
          let* () =
            daemon_fk call ~table:"blob_ref" ~column:"hash"
              ~parent:"blob" ~parent_columns:blob_columns
              row.bref_hash
          in
          let* _ =
            daemon_ensure call "blob_ref" blob_ref_columns
              [ ("session_id", text row.Duck_domain.bref_session_id);
                ("message_id", text row.bref_message_id);
                ("hash", text row.bref_hash) ]
          in
          daemon_apply call
            [ Duck_client.replace_op "blob_ref"
                [ "session_id"; "message_id"; "hash" ]
                (Duck_domain.blob_ref_cells row) ])

let blob_ref_list_session db session_id =
  match Duck_client.socket () with
  | None -> blob_ref_list_session_embedded db session_id
  | Some sock ->
      daemon_read db sock "blob_ref_list_session"
        (fun call ->
          Result.map
            (List.filter
               (fun r -> r.Duck_domain.bref_session_id = session_id))
            (daemon_rows call "blob_ref" blob_ref_columns
               Duck_domain.blob_ref_row_of_cells))
        []

let blob_ref_delete db session_id message_id hash =
  match Duck_client.socket () with
  | None -> blob_ref_delete_embedded db session_id message_id hash
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob_ref" blob_ref_columns
              [ ("session_id", text session_id);
                ("message_id", text message_id);
                ("hash", text hash) ]
          in
          Result.map (fun n -> n > 0)
            (daemon_apply_count call
               [ Duck_client.delete_keys_op "blob_ref"
                   [ ("session_id", text session_id);
                     ("message_id", text message_id);
                     ("hash", text hash) ] ]))

let blob_ref_delete_session db session_id =
  match Duck_client.socket () with
  | None -> blob_ref_delete_session_embedded db session_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob_ref" blob_ref_columns
              [ ("session_id", text session_id) ]
          in
          daemon_apply_count call
               [ Duck_client.delete_keys_op "blob_ref"
                   [ ("session_id", text session_id) ] ])

let blob_ref_delete_hash db hash =
  match Duck_client.socket () with
  | None -> blob_ref_delete_hash_embedded db hash
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob_ref" blob_ref_columns
              [ ("hash", text hash) ]
          in
          daemon_apply_count call
               [ Duck_client.delete_keys_op "blob_ref"
                   [ ("hash", text hash) ] ])

let blob_v2_insert db row =
  match Duck_client.socket () with
  | None -> blob_v2_insert_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* existing =
            daemon_get call "blob_v2" blob_v2_columns
              [ ("id", text row.Duck_domain.bv2_id) ]
              Duck_domain.blob_v2_row_of_cells
          in
          if existing <> None then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("UNIQUE constraint failed: blob_v2.id: "
                 ^ row.bv2_id))
          else
            daemon_apply call
              [ Duck_client.put_op "blob_v2"
                  (Duck_domain.blob_v2_cells row) ])

let blob_v2_put db row =
  match Duck_client.socket () with
  | None -> blob_v2_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob_v2" blob_v2_columns
              [ ("id", text row.Duck_domain.bv2_id) ]
          in
          daemon_apply call
            [ Duck_client.replace_op "blob_v2" [ "id" ]
                (Duck_domain.blob_v2_cells row) ])

let blob_v2_get db id =
  match Duck_client.socket () with
  | None -> blob_v2_get_embedded db id
  | Some sock ->
      daemon_read db sock "blob_v2_get"
        (fun call ->
          daemon_get call "blob_v2" blob_v2_columns
            [ ("id", text id) ] Duck_domain.blob_v2_row_of_cells)
        None

let blob_v2_list db =
  match Duck_client.socket () with
  | None -> blob_v2_list_embedded db
  | Some sock ->
      daemon_read db sock "blob_v2_list"
        (fun call ->
          daemon_rows call "blob_v2" blob_v2_columns
            Duck_domain.blob_v2_row_of_cells)
        []

let blob_v2_update db id ~name ~metadata ~updated =
  match Duck_client.socket () with
  | None -> blob_v2_update_embedded db id ~name ~metadata ~updated
  | Some sock ->
      daemon_write db sock (fun call ->
          let* old =
            daemon_get call "blob_v2" blob_v2_columns
              [ ("id", text id) ] Duck_domain.blob_v2_row_of_cells
          in
          match old with
          | None -> Ok false
          | Some old ->
              let row =
                { old with
                  Duck_domain.bv2_name =
                    (match name with
                     | Some _ -> name
                     | None -> old.bv2_name);
                  bv2_metadata =
                    (match metadata with
                     | Some _ -> metadata
                     | None -> old.bv2_metadata);
                  bv2_updated = updated }
              in
              Result.map (fun () -> true)
                (daemon_apply call
                   [ Duck_client.replace_op "blob_v2" [ "id" ]
                       (Duck_domain.blob_v2_cells row) ]))

let blob_v2_delete db id =
  match Duck_client.socket () with
  | None -> blob_v2_delete_embedded db id
  | Some sock ->
      daemon_write db sock (fun call ->
          (* preflight every table the cascade touches, as
             embedded: a corrupt segment refuses first *)
          let* _ =
            daemon_ensure call "blob_ref_v2" blob_ref_v2_columns
              [ ("blob_id", text id) ]
          in
          let* _ =
            daemon_ensure call "session_asset"
              Duck_db.session_asset_columns
              [ ("blob_id", text id) ]
          in
          let* _ =
            daemon_ensure call "blob_v2" blob_v2_columns
              [ ("id", text id) ]
          in
          Result.map (fun n -> n > 0)
            (daemon_apply_count call
               [ Duck_client.delete_keys_op "blob_v2"
                   [ ("id", text id) ] ]))

let blob_v2_hash_exists_result (db : Sqlite_store.t) hash =
  match Duck_client.socket () with
  | None -> blob_v2_hash_exists_result_embedded db hash
  | Some sock ->
      (* Error stays visible so reclaim retries instead of
         unlinking on a guess (unreachable included) *)
      let call = Duck_client.call db.Sqlite_store.path sock in
      (match
         daemon_ensure call "blob_v2" blob_v2_columns
           [ ("hash", text hash) ]
       with
       | Ok existing -> Ok (existing <> None)
       | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))

let blob_v2_hash_exists db hash =
  match blob_v2_hash_exists_result db hash with
  | Ok exists -> exists
  | Error e ->
      Printf.eprintf
        "blob_family duck backend: blob_v2_hash_exists failed: %s\n%!"
        (Sqlite_store.error_to_string e);
      false

let blob_ref_v2_put db row =
  match Duck_client.socket () with
  | None -> blob_ref_v2_put_embedded db row
  | Some sock ->
      daemon_write db sock (fun call ->
          let* () =
            daemon_fk_session call "blob_ref_v2"
              row.Duck_domain.br2_session_id
          in
          let* () =
            daemon_fk call ~table:"blob_ref_v2" ~column:"blob_id"
              ~parent:"blob_v2" ~parent_columns:blob_v2_columns
              row.br2_blob_id
          in
          let* _ =
            daemon_ensure call "blob_ref_v2" blob_ref_v2_columns
              [ ("session_id", text row.Duck_domain.br2_session_id);
                ("message_id", text row.br2_message_id);
                ("blob_id", text row.br2_blob_id) ]
          in
          daemon_apply call
            [ Duck_client.replace_op "blob_ref_v2"
                [ "session_id"; "message_id"; "blob_id" ]
                (Duck_domain.blob_ref_v2_cells row) ])

let blob_ref_v2_list_session db session_id =
  match Duck_client.socket () with
  | None -> blob_ref_v2_list_session_embedded db session_id
  | Some sock ->
      daemon_read db sock "blob_ref_v2_list_session"
        (fun call ->
          Result.map
            (List.filter
               (fun r -> r.Duck_domain.br2_session_id = session_id))
            (daemon_rows call "blob_ref_v2" blob_ref_v2_columns
               Duck_domain.blob_ref_v2_row_of_cells))
        []

let blob_ref_v2_exists_blob db blob_id =
  match Duck_client.socket () with
  | None -> blob_ref_v2_exists_blob_embedded db blob_id
  | Some sock ->
      daemon_read db sock "blob_ref_v2_exists_blob"
        (fun call ->
          Result.map Option.is_some
            (daemon_ensure call "blob_ref_v2" blob_ref_v2_columns
               [ ("blob_id", text blob_id) ]))
        false

let blob_ref_v2_delete db session_id message_id blob_id =
  match Duck_client.socket () with
  | None ->
      blob_ref_v2_delete_embedded db session_id message_id blob_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob_ref_v2" blob_ref_v2_columns
              [ ("session_id", text session_id);
                ("message_id", text message_id);
                ("blob_id", text blob_id) ]
          in
          Result.map (fun n -> n > 0)
            (daemon_apply_count call
               [ Duck_client.delete_keys_op "blob_ref_v2"
                   [ ("session_id", text session_id);
                     ("message_id", text message_id);
                     ("blob_id", text blob_id) ] ]))

let blob_ref_v2_delete_session db session_id =
  match Duck_client.socket () with
  | None -> blob_ref_v2_delete_session_embedded db session_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob_ref_v2" blob_ref_v2_columns
              [ ("session_id", text session_id) ]
          in
          daemon_apply_count call
               [ Duck_client.delete_keys_op "blob_ref_v2"
                   [ ("session_id", text session_id) ] ])

let blob_ref_v2_delete_blob db blob_id =
  match Duck_client.socket () with
  | None -> blob_ref_v2_delete_blob_embedded db blob_id
  | Some sock ->
      daemon_write db sock (fun call ->
          let* _ =
            daemon_ensure call "blob_ref_v2" blob_ref_v2_columns
              [ ("blob_id", text blob_id) ]
          in
          daemon_apply_count call
               [ Duck_client.delete_keys_op "blob_ref_v2"
                   [ ("blob_id", text blob_id) ] ])

let blob_v2_remove db id =
  match Duck_client.socket () with
  | None -> blob_v2_remove_embedded db id
  | Some sock ->
      daemon_write db sock (fun call ->
          (* unreadable is not "unreferenced": every table
             the decision touches is read inside the
             transaction before any write, so Blob_store
             never unlinks on a guess *)
          let* ref_existing =
            daemon_ensure call "blob_ref_v2" blob_ref_v2_columns
              [ ("blob_id", text id) ]
          in
          if ref_existing <> None then Ok Remove_in_use
          else
            let* old =
              daemon_get call "blob_v2" blob_v2_columns
                [ ("id", text id) ] Duck_domain.blob_v2_row_of_cells
            in
            match old with
            | None -> Ok Remove_not_found
            | Some row ->
                let* _ =
                  daemon_ensure call "session_asset"
                    Duck_db.session_asset_columns
                    [ ("blob_id", text id) ]
                in
                (* still_used: another row with same hash.
                   row_get returns the first hash match; if
                   that is a different id, or a second match
                   exists beyond this row, it is still used.
                   The first-match check alone misses the
                   case where this row is first and a later
                   duplicate exists, so probe by hash and,
                   when the first match is this row, fall
                   back to the whole-table check only then. *)
                let* still_used =
                  let* first =
                    daemon_get call "blob_v2" blob_v2_columns
                      [ ("hash", text row.bv2_hash) ]
                      Duck_domain.blob_v2_row_of_cells
                  in
                  match first with
                  | Some r when r.Duck_domain.bv2_id <> id -> Ok true
                  | _ ->
                      Result.map
                        (List.exists
                           (fun r ->
                             r.Duck_domain.bv2_id <> id
                             && r.bv2_hash = row.bv2_hash))
                        (daemon_rows call "blob_v2" blob_v2_columns
                           Duck_domain.blob_v2_row_of_cells)
                in
                let* () =
                  daemon_apply call
                    [ Duck_client.delete_keys_op "blob_v2"
                        [ ("id", text id) ] ]
                in
                Ok (Removed (row, still_used)))
