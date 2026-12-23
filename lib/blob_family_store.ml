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
   Explicit sqlite behaviour is the plain SQL below. *)

type blob_row = Duck_db.blob_row
type blob_ref_row = Duck_db.blob_ref_row
type blob_v2_row = Duck_db.blob_v2_row
type blob_ref_v2_row = Duck_db.blob_ref_v2_row

let blob_columns = Duck_db.blob_columns
let blob_ref_columns = Duck_db.blob_ref_columns
let blob_v2_columns = Duck_db.blob_v2_columns
let blob_ref_v2_columns = Duck_db.blob_ref_v2_columns

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "blob_family" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let duck_write (db : Sqlite_store.t) label f =
  with_duck db (fun state ->
      if state.broken <> None then
        Error (Sqlite_store.Invalid "duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist label state;
            Ok v
        | Error msg -> Error (Sqlite_store.Invalid msg))

let duck_read (db : Sqlite_store.t) f =
  with_duck db (fun state ->
      if state.broken <> None then None else f state.duck)

let exec_ok (db : Sqlite_store.t) sql =
  match Sqlite_store.exec db sql with
  | Ok _ -> Ok ()
  | Error _ as e -> e

let num s = Option.value (Int64.of_string_opt s) ~default:0L
let num_opt = Option.map num

let values_sql int_cols cells =
  cells
  |> List.mapi (fun i cell ->
         match cell with
         | None -> "NULL"
         | Some v when List.mem i int_cols -> v
         | Some v -> Sqlite_store.sql_text v)
  |> String.concat ", "

let insert_sql verb table columns int_cols cells =
  verb ^ " INTO " ^ table ^ " (" ^ String.concat ", " columns
  ^ ") VALUES (" ^ values_sql int_cols cells ^ ");"

let delete_sql (db : Sqlite_store.t) table where =
  exec_ok db ("DELETE FROM " ^ table ^ " WHERE " ^ where ^ ";")

let query_rows (db : Sqlite_store.t) columns rest of_cells =
  match Sqlite_store.query db columns rest with
  | Ok rows -> List.filter_map of_cells rows
  | Error _ -> []

let query_one_row (db : Sqlite_store.t) columns rest of_cells =
  match Sqlite_store.query_one db columns rest with
  | Ok (Some cells) -> of_cells cells
  | _ -> None

(* ---- blob (legacy) ---- *)

let blob_cells r : string option list =
  let i64 n = Some (Int64.to_string n) in
  [ Some r.Duck_db.blo_hash; Some r.blo_mime; i64 r.blo_bytes;
    Option.map Int64.to_string r.blo_width;
    Option.map Int64.to_string r.blo_height; Some r.blo_data;
    i64 r.blo_created ]

let blob_of_cells = function
  | [ Some hash; Some mime; Some bytes; width; height; Some data;
      Some created ] ->
      Some
        { Duck_db.blo_hash = hash; blo_mime = mime;
          blo_bytes = num bytes; blo_width = num_opt width;
          blo_height = num_opt height; blo_data = data;
          blo_created = num created }
  | _ -> None

let blob_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "blob" (fun duck -> Duck_db.blob_put duck row)
  else
    exec_ok db
      (insert_sql "INSERT OR REPLACE" "blob" blob_columns
         [ 2; 3; 4; 6 ] (blob_cells row))

let blob_get (db : Sqlite_store.t) hash =
  if Duck_backend.enabled () then
    duck_read db (fun duck -> Duck_db.blob_get duck hash)
  else
    query_one_row db blob_columns
      ("FROM blob WHERE hash = " ^ Sqlite_store.sql_text hash)
      blob_of_cells

let blob_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else Duck_db.blob_list state.duck)
  else
    query_rows db blob_columns
      "FROM blob ORDER BY time_created ASC, hash ASC" blob_of_cells

let blob_delete (db : Sqlite_store.t) hash =
  if Duck_backend.enabled () then
    duck_write db "blob" (fun duck ->
        (* FK ON DELETE CASCADE compensation (phase 20):
           blob_ref rows naming this hash go with it *)
        match Duck_db.blob_delete duck hash with
        | Ok matched ->
            ignore (Duck_db.blob_ref_delete_hash duck hash);
            Ok matched
        | Error _ as e -> e)
  else
    let matched = blob_get db hash <> None in
    match
      delete_sql db "blob"
        ("hash = " ^ Sqlite_store.sql_text hash)
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

(* ---- blob_ref (legacy) ---- *)

let blob_ref_cells r : string option list =
  [ Some r.Duck_db.bref_session_id; Some r.bref_message_id;
    Some r.bref_hash; Some (Int64.to_string r.bref_seq) ]

let blob_ref_of_cells = function
  | [ Some session_id; Some message_id; Some hash; Some seq ] ->
      Some
        { Duck_db.bref_session_id = session_id;
          bref_message_id = message_id; bref_hash = hash;
          bref_seq = num seq }
  | _ -> None

let blob_ref_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "blob_ref" (fun duck ->
        Result.bind
          (Duck_db.fk_session duck "blob_ref" row.Duck_db.bref_session_id)
          (fun () ->
            Result.bind (Duck_db.fk_blob duck "blob_ref" row.bref_hash)
              (fun () -> Duck_db.blob_ref_put duck row)))
  else
    exec_ok db
      (insert_sql "INSERT OR REPLACE" "blob_ref" blob_ref_columns
         [ 3 ] (blob_ref_cells row))

let blob_ref_list_session (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else Duck_db.blob_ref_list_session state.duck session_id)
  else
    query_rows db blob_ref_columns
      ("FROM blob_ref WHERE session_id = "
      ^ Sqlite_store.sql_text session_id
      ^ " ORDER BY seq ASC, message_id ASC, hash ASC")
      blob_ref_of_cells

let blob_ref_delete (db : Sqlite_store.t) session_id message_id hash =
  if Duck_backend.enabled () then
    duck_write db "blob_ref" (fun duck ->
        Duck_db.blob_ref_delete duck session_id message_id hash)
  else
    let matched =
      List.exists
        (fun r ->
          r.Duck_db.bref_message_id = message_id
          && r.bref_hash = hash)
        (blob_ref_list_session db session_id)
    in
    match
      delete_sql db "blob_ref"
        ("session_id = " ^ Sqlite_store.sql_text session_id
        ^ " AND message_id = " ^ Sqlite_store.sql_text message_id
        ^ " AND hash = " ^ Sqlite_store.sql_text hash)
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

let blob_ref_delete_session (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    duck_write db "blob_ref" (fun duck ->
        Duck_db.blob_ref_delete_session duck session_id)
  else
    let n = List.length (blob_ref_list_session db session_id) in
    match
      delete_sql db "blob_ref"
        ("session_id = " ^ Sqlite_store.sql_text session_id)
    with
    | Ok () -> Ok n
    | Error _ as e -> e

let blob_ref_delete_hash (db : Sqlite_store.t) hash =
  if Duck_backend.enabled () then
    duck_write db "blob_ref" (fun duck ->
        Duck_db.blob_ref_delete_hash duck hash)
  else
    let n =
      List.length
        (query_rows db blob_ref_columns
           ("FROM blob_ref WHERE hash = "
           ^ Sqlite_store.sql_text hash)
           blob_ref_of_cells)
    in
    match
      delete_sql db "blob_ref"
        ("hash = " ^ Sqlite_store.sql_text hash)
    with
    | Ok () -> Ok n
    | Error _ as e -> e

(* ---- blob_v2 ---- *)

let blob_v2_cells r : string option list =
  let i64 n = Some (Int64.to_string n) in
  [ Some r.Duck_db.bv2_id; r.bv2_session_id; Some r.bv2_hash;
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
        { Duck_db.bv2_id = id; bv2_session_id = session_id;
          bv2_hash = hash; bv2_mime = mime; bv2_bytes = num bytes;
          bv2_name = name; bv2_width = num_opt width;
          bv2_height = num_opt height;
          bv2_duration_ms = num_opt duration_ms;
          bv2_metadata = metadata; bv2_created = num created;
          bv2_updated = num updated }
  | _ -> None

let blob_v2_insert (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "blob_v2" (fun duck ->
        Duck_db.blob_v2_insert duck row)
  else
    exec_ok db
      (insert_sql "INSERT" "blob_v2" blob_v2_columns
         [ 4; 6; 7; 8; 10; 11 ] (blob_v2_cells row))

let blob_v2_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "blob_v2" (fun duck ->
        Duck_db.blob_v2_put duck row)
  else
    exec_ok db
      (insert_sql "INSERT OR REPLACE" "blob_v2" blob_v2_columns
         [ 4; 6; 7; 8; 10; 11 ] (blob_v2_cells row))

let blob_v2_get (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_read db (fun duck -> Duck_db.blob_v2_get duck id)
  else
    query_one_row db blob_v2_columns
      ("FROM blob_v2 WHERE id = " ^ Sqlite_store.sql_text id)
      blob_v2_of_cells

let blob_v2_list (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else Duck_db.blob_v2_list state.duck)
  else
    query_rows db blob_v2_columns
      "FROM blob_v2 ORDER BY time_created DESC, id ASC"
      blob_v2_of_cells

let blob_v2_update (db : Sqlite_store.t) id ~name ~metadata ~updated =
  if Duck_backend.enabled () then
    duck_write db "blob_v2" (fun duck ->
        Duck_db.blob_v2_update duck id ~name ~metadata ~updated)
  else if blob_v2_get db id = None then Ok false
  else
    let assignments =
      (match name with
       | Some name -> [ "name = " ^ Sqlite_store.sql_text name ]
       | None -> [])
      @ (match metadata with
         | Some metadata ->
             [ "metadata = " ^ Sqlite_store.sql_text metadata ]
         | None -> [])
      @ [ "time_updated = " ^ Int64.to_string updated ]
    in
    match
      exec_ok db
        ("UPDATE blob_v2 SET " ^ String.concat ", " assignments
        ^ " WHERE id = " ^ Sqlite_store.sql_text id ^ ";")
    with
    | Ok () -> Ok true
    | Error _ as e -> e

let blob_v2_delete (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_write db "blob_v2" (fun duck ->
        (* FK compensation (phase 20): blob_ref_v2 CASCADE,
           session_asset.blob_id SET NULL *)
        match Duck_db.blob_v2_delete duck id with
        | Ok matched ->
            ignore (Duck_db.blob_ref_v2_delete_blob duck id);
            ignore (Duck_db.session_asset_clear_blob duck id);
            Ok matched
        | Error _ as e -> e)
  else
    let matched = blob_v2_get db id <> None in
    match
      delete_sql db "blob_v2" ("id = " ^ Sqlite_store.sql_text id)
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

(* Error stays visible so reclaim can retry instead of
   unlinking a file whose row may still exist. *)
let blob_v2_hash_exists_result (db : Sqlite_store.t) hash =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then
          Error (Sqlite_store.Invalid "duck backend broken")
        else Ok (Duck_db.blob_v2_hash_exists state.duck hash))
  else
    match
      Sqlite_store.query_one db [ "id" ]
        ("FROM blob_v2 WHERE hash = " ^ Sqlite_store.sql_text hash
        ^ " LIMIT 1")
    with
    | Ok (Some _) -> Ok true
    | Ok None -> Ok false
    | Error _ as e -> e

let blob_v2_hash_exists (db : Sqlite_store.t) hash =
  match blob_v2_hash_exists_result db hash with
  | Ok exists -> exists
  | Error _ -> false

(* ---- blob_ref_v2 ---- *)

let blob_ref_v2_cells r : string option list =
  [ Some r.Duck_db.br2_session_id; Some r.br2_message_id;
    Some r.br2_blob_id; Some (Int64.to_string r.br2_seq) ]

let blob_ref_v2_of_cells = function
  | [ Some session_id; Some message_id; Some blob_id; Some seq ] ->
      Some
        { Duck_db.br2_session_id = session_id;
          br2_message_id = message_id; br2_blob_id = blob_id;
          br2_seq = num seq }
  | _ -> None

let blob_ref_v2_put (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    duck_write db "blob_ref_v2" (fun duck ->
        Result.bind
          (Duck_db.fk_session duck "blob_ref_v2" row.Duck_db.br2_session_id)
          (fun () ->
            Result.bind
              (Duck_db.fk_blob_v2 duck "blob_ref_v2" row.br2_blob_id)
              (fun () -> Duck_db.blob_ref_v2_put duck row)))
  else
    exec_ok db
      (insert_sql "INSERT OR REPLACE" "blob_ref_v2"
         blob_ref_v2_columns [ 3 ] (blob_ref_v2_cells row))

let blob_ref_v2_list_session (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else Duck_db.blob_ref_v2_list_session state.duck session_id)
  else
    query_rows db blob_ref_v2_columns
      ("FROM blob_ref_v2 WHERE session_id = "
      ^ Sqlite_store.sql_text session_id
      ^ " ORDER BY seq ASC, message_id ASC, blob_id ASC")
      blob_ref_v2_of_cells

let blob_ref_v2_exists_blob (db : Sqlite_store.t) blob_id =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        state.broken = None
        && Duck_db.blob_ref_v2_exists_blob state.duck blob_id)
  else
    match
      Sqlite_store.query_one db [ "blob_id" ]
        ("FROM blob_ref_v2 WHERE blob_id = "
        ^ Sqlite_store.sql_text blob_id ^ " LIMIT 1")
    with
    | Ok (Some _) -> true
    | _ -> false

let blob_ref_v2_delete (db : Sqlite_store.t) session_id message_id blob_id =
  if Duck_backend.enabled () then
    duck_write db "blob_ref_v2" (fun duck ->
        Duck_db.blob_ref_v2_delete duck session_id message_id blob_id)
  else
    let matched =
      List.exists
        (fun r ->
          r.Duck_db.br2_message_id = message_id
          && r.br2_blob_id = blob_id)
        (blob_ref_v2_list_session db session_id)
    in
    match
      delete_sql db "blob_ref_v2"
        ("session_id = " ^ Sqlite_store.sql_text session_id
        ^ " AND message_id = " ^ Sqlite_store.sql_text message_id
        ^ " AND blob_id = " ^ Sqlite_store.sql_text blob_id)
    with
    | Ok () -> Ok matched
    | Error _ as e -> e

let blob_ref_v2_delete_session (db : Sqlite_store.t) session_id =
  if Duck_backend.enabled () then
    duck_write db "blob_ref_v2" (fun duck ->
        Duck_db.blob_ref_v2_delete_session duck session_id)
  else
    let n = List.length (blob_ref_v2_list_session db session_id) in
    match
      delete_sql db "blob_ref_v2"
        ("session_id = " ^ Sqlite_store.sql_text session_id)
    with
    | Ok () -> Ok n
    | Error _ as e -> e

let blob_ref_v2_delete_blob (db : Sqlite_store.t) blob_id =
  if Duck_backend.enabled () then
    duck_write db "blob_ref_v2" (fun duck ->
        Duck_db.blob_ref_v2_delete_blob duck blob_id)
  else
    let n =
      List.length
        (query_rows db blob_ref_v2_columns
           ("FROM blob_ref_v2 WHERE blob_id = "
           ^ Sqlite_store.sql_text blob_id)
           blob_ref_v2_of_cells)
    in
    match
      delete_sql db "blob_ref_v2"
        ("blob_id = " ^ Sqlite_store.sql_text blob_id)
    with
    | Ok () -> Ok n
    | Error _ as e -> e

(* blob_store remove, one backend operation: reference check,
   row delete and hash-still-used check under the duck lock /
   sqlite write transaction, so a same-bytes write cannot land
   between them and lose its file.  Returns the removed row
   and whether another row still names its hash. *)
type remove_outcome =
  | Removed of blob_v2_row * bool
  | Remove_not_found
  | Remove_in_use

let blob_v2_remove (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    duck_write db "blob_v2" (fun duck ->
        if Duck_db.blob_ref_v2_exists_blob duck id then
          Ok Remove_in_use
        else
          match Duck_db.blob_v2_get duck id with
          | None -> Ok Remove_not_found
          | Some row -> (
              match Duck_db.blob_v2_delete duck id with
              | Ok _ ->
                  (* FK SET NULL compensation (phase 20) *)
                  ignore (Duck_db.session_asset_clear_blob duck id);
                  Ok
                    (Removed
                       ( row,
                         Duck_db.blob_v2_hash_exists duck
                           row.Duck_db.bv2_hash ))
              | Error _ as e -> e))
  else
    let outcome = ref (Ok Remove_not_found) in
    let result =
      Sqlite_store.transaction db (fun () ->
          if blob_ref_v2_exists_blob db id then
            outcome := Ok Remove_in_use
          else
            match blob_v2_get db id with
            | None -> outcome := Ok Remove_not_found
            | Some row -> (
                match blob_v2_delete db id with
                | Ok _ ->
                    outcome :=
                      Ok
                        (Removed
                           ( row,
                             blob_v2_hash_exists db
                               row.Duck_db.bv2_hash ))
                | Error _ as e -> outcome := e))
    in
    match result with Ok () -> !outcome | Error _ as e -> e
