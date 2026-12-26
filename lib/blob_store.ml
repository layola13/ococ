(* Generic blob store, aligned with opencode
   packages/core/src/blob-store.ts: every blob is a file under
   <data>/blobs/<sha256>, shared by blobs with the same bytes and
   read-only (0o400); blob_v2 holds one row per blob. Writes land
   in <id>.part (0o600), fsync, then publish by rename inside the
   same transaction as the row insert; a failed write leaves no
   blob and no file. Remove checks blob_ref_v2 in the same write
   transaction (InUse), list paginates by (time_created, id)
   anchor cursors carrying their filter, and released hashes are
   reclaimed only once no row names them.

   Duck-db phase 15: catalog row operations dispatch through
   Blob_family_store ([--db duck] rows in the shared duck file,
   bytes still files); explicit sqlite behaviour unchanged.
   sqlite_store's blob_refs_sql message-append scripts still
   write sqlite, so duck reads miss session-media rows (known
   cross-backend gap). *)

type error =
  | Not_found of string
  | In_use of string
  | Invalid_cursor
  | Unavailable of string

let error_message = function
  | Not_found id -> "Blob not found: " ^ id
  | In_use id -> "Blob " ^ id ^ " is still referenced by a session"
  | Invalid_cursor -> "Invalid cursor"
  | Unavailable message -> message

let is_hash value =
  String.length value = 64
  && String.for_all
       (fun c -> (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
       value

(* BlobStore.ID: blob_ + 12 hex + 14 alphanumerics. *)
let is_id value =
  String.length value = 5 + 12 + 14
  && String.sub value 0 5 = "blob_"
  && String.for_all
       (fun c -> (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))
       (String.sub value 5 12)
  &&
  let alnum c =
    (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
  in
  String.for_all alnum (String.sub value 17 14)

let create_id () = "blob_" ^ Message.Identifier.descending ()

let mkdir_p dir =
  let rec go path =
    if path <> "/" && path <> "." && path <> "" && not (Sys.file_exists path)
    then begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go dir

let path dir hash = Filename.concat dir hash

(* Stored files are read-only; Windows won't delete or replace a
   read-only file, so it is made writable again first. *)
let unlink target =
  (try Unix.chmod target 0o600 with _ -> ());
  try Sys.remove target with _ -> ()

(* A file already there has the same bytes, so the new one is
   dropped rather than renamed over it; that includes losing a
   race to another write of the same bytes. *)
let publish dir part hash =
  let target = path dir hash in
  if Sys.file_exists target then begin
    unlink part;
    Ok ()
  end
  else begin
    (try Unix.chmod part 0o400 with _ -> ());
    try
      Unix.rename part target;
      (* phase 193: fsync the directory so the publish
         rename is durable, not just the .part bytes *)
      (try
         let dfd = Unix.openfile dir [ Unix.O_RDONLY ] 0 in
         Fun.protect
           ~finally:(fun () -> Unix.close dfd)
           (fun () -> Unix.fsync dfd)
       with Unix.Unix_error _ -> ());
      Ok ()
    with Unix.Unix_error (_, message, _) ->
      if Sys.file_exists target then begin
        unlink part;
        Ok ()
      end
      else Error message
  end

(* Write [bytes] to [part] (0o600, exclusive) and fsync before
   returning, mirroring handle.writeAll + handle.sync. *)
let write_part part bytes =
  let fd =
    Unix.openfile part [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ] 0o600
  in
  Fun.protect
    ~finally:(fun () -> try Unix.close fd with _ -> ())
    (fun () ->
      let rec loop offset =
        if offset < String.length bytes then
          let written =
            Unix.write_substring fd bytes offset (String.length bytes - offset)
          in
          loop (offset + written)
      in
      loop 0;
      Unix.fsync fd)

let unavailable id cause =
  Unavailable (Printf.sprintf "Could not store blob %s: %s" id cause)

(* BlobStore.stage: make sure the bytes are on disk under their
   hash, without adding a blob row. *)
let stage dir bytes =
  let hash = Provider_bedrock.sha256_hex bytes in
  try
    mkdir_p dir;
    let target = path dir hash in
    if Sys.file_exists target then begin
      (* Files stored before they were made read-only become so
         here, before a session hands their path out. *)
      (try Unix.chmod target 0o400 with _ -> ());
      Ok hash
    end
    else begin
      let part = Filename.concat dir (create_id () ^ ".part") in
      (match
         try
           write_part part bytes;
           publish dir part hash
         with
         | Unix.Unix_error (_, message, _) -> Error message
         | Sys_error message -> Error message
       with
      | Ok () -> Ok hash
      | Error message ->
          unlink part;
          Error
            (Unavailable
               (Printf.sprintf "Could not store blob bytes %s: %s" hash
                  message)))
    end
  with
  | Unix.Unix_error (_, message, _) ->
      Error
        (Unavailable
           (Printf.sprintf "Could not store blob bytes %s: %s" hash message))
  | Sys_error message ->
      Error
        (Unavailable
           (Printf.sprintf "Could not store blob bytes %s: %s" hash message))

(* --- rows / Info --- *)

type row = {
  id : string;
  session_id : string option;
  hash : string;
  mime : string;
  bytes : string;
  name : string option;
  width : string option;
  height : string option;
  duration_ms : string option;
  metadata : string option;
  created : string;
  updated : string;
}

let kind_of_mime mime =
  let starts prefix =
    String.length mime >= String.length prefix
    && String.sub mime 0 (String.length prefix) = prefix
  in
  if starts "image/" then "image"
  else if starts "video/" then "video"
  else if starts "audio/" then "audio"
  else "file"

(* toInfo: which facts a blob has depends on its type. *)
let info_of_row row =
  let base =
    [ ("id", Json.String row.id) ]
    @ (match row.session_id with
      | Some session_id -> [ ("sessionID", Json.String session_id) ]
      | None -> [])
    @ [ ("mime", Json.String row.mime); ("bytes", Json.Number row.bytes) ]
    @ (match row.name with
      | Some name -> [ ("name", Json.String name) ]
      | None -> [])
    @ (match row.metadata with
      | Some raw -> (
          match Json.parse raw with
          | Ok value -> [ ("metadata", value) ]
          | Error _ -> [])
      | None -> [])
    @ [
        ( "time",
          Json.Object
            [
              ("created", Json.Number row.created);
              ("updated", Json.Number row.updated);
            ] );
      ]
  in
  let size =
    match (row.width, row.height) with
    | Some width, Some height ->
        [
          ( "size",
            Json.Object
              [ ("width", Json.Number width); ("height", Json.Number height) ]
          );
        ]
    | _ -> []
  in
  let duration =
    match row.duration_ms with
    | Some duration -> [ ("durationMs", Json.Number duration) ]
    | None -> []
  in
  let kind = kind_of_mime row.mime in
  let extra =
    match kind with
    | "image" -> size
    | "video" -> size @ duration
    | "audio" -> duration
    | _ -> []
  in
  Json.Object ((("type", Json.String kind) :: base) @ extra)

let row_of_duck (r : Duck_domain.blob_v2_row) =
  let i64o = Option.map Int64.to_string in
  { id = r.bv2_id; session_id = r.bv2_session_id; hash = r.bv2_hash;
    mime = r.bv2_mime; bytes = Int64.to_string r.bv2_bytes;
    name = r.bv2_name; width = i64o r.bv2_width;
    height = i64o r.bv2_height;
    duration_ms = i64o r.bv2_duration_ms; metadata = r.bv2_metadata;
    created = Int64.to_string r.bv2_created;
    updated = Int64.to_string r.bv2_updated }

let find_row db id =
  Option.map row_of_duck (Blob_family_store.blob_v2_get db id)

let get db id =
  match find_row db id with
  | Some row -> Ok (info_of_row row)
  | None -> Error (Not_found id)

(* --- write --- *)

let write db dir ?session_id ?name ?mime bytes =
  let id = create_id () in
  let part = Filename.concat dir (id ^ ".part") in
  let cleanup () = unlink part in
  try
    mkdir_p dir;
    write_part part bytes;
    let hash = Provider_bedrock.sha256_hex bytes in
    let head =
      String.sub bytes 0 (min 64 (String.length bytes))
    in
    (* The type read from the first bytes wins over the claimed. *)
    let mime =
      match Mime.detect_media_type head with
      | Some detected -> detected
      | None -> Option.value mime ~default:"application/octet-stream"
    in
    let now = Int64.to_int (Sqlite_store.now_ms ()) in
    let row =
      {
        id;
        session_id;
        hash;
        mime;
        bytes = string_of_int (String.length bytes);
        name;
        width = None;
        height = None;
        duration_ms = None;
        metadata = None;
        created = string_of_int now;
        updated = string_of_int now;
      }
    in
    (* The row and the file land together: insert first, and
       a failed publish removes the row again. *)
    let duck_row =
      { Duck_domain.bv2_id = id; bv2_session_id = session_id;
        bv2_hash = hash; bv2_mime = mime;
        bv2_bytes = Int64.of_int (String.length bytes);
        bv2_name = name; bv2_width = None; bv2_height = None;
        bv2_duration_ms = None; bv2_metadata = None;
        bv2_created = Int64.of_int now;
        bv2_updated = Int64.of_int now }
    in
    match Blob_family_store.blob_v2_insert db duck_row with
    | Error error ->
        cleanup ();
        Error (unavailable id (Sqlite_store.error_to_string error))
    | Ok () -> (
        match publish dir part hash with
        | Ok () -> Ok (info_of_row row)
        | Error message ->
            ignore (Blob_family_store.blob_v2_delete db id);
            cleanup ();
            Error (unavailable id message))
  with
  | Unix.Unix_error (_, message, _) ->
      cleanup ();
      Error (unavailable id message)
  | Sys_error message ->
      cleanup ();
      Error (unavailable id message)

(* --- list with anchor cursors --- *)

let base64url_encode s =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
  in
  let buf = Buffer.create ((String.length s + 2) / 3 * 4) in
  let rec go i =
    if i < String.length s then begin
      let a = Char.code s.[i] in
      let b = if i + 1 < String.length s then Char.code s.[i + 1] else 0 in
      let c = if i + 2 < String.length s then Char.code s.[i + 2] else 0 in
      Buffer.add_char buf alphabet.[a lsr 2];
      Buffer.add_char buf alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      if i + 1 < String.length s then
        Buffer.add_char buf alphabet.[((b land 15) lsl 2) lor (c lsr 6)];
      if i + 2 < String.length s then Buffer.add_char buf alphabet.[c land 63];
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents buf

let base64url_decode s =
  let value c =
    match c with
    | 'A' .. 'Z' -> Char.code c - Char.code 'A'
    | 'a' .. 'z' -> Char.code c - Char.code 'a' + 26
    | '0' .. '9' -> Char.code c - Char.code '0' + 52
    | '-' -> 62
    | '_' -> 63
    | _ -> -1
  in
  let n = String.length s in
  if n = 0 || n mod 4 = 1 then None
  else
    let buf = Buffer.create (n * 3 / 4) in
    let rec go i acc bits =
      if i = n then Some (Buffer.contents buf)
      else
        let v = value s.[i] in
        if v < 0 then None
        else
          let acc = (acc lsl 6) lor v and bits = bits + 6 in
          if bits >= 8 then begin
            Buffer.add_char buf (Char.chr ((acc lsr (bits - 8)) land 0xff));
            go (i + 1) acc (bits - 8)
          end
          else go (i + 1) acc bits
    in
    go 0 0 0

type anchor = {
  session_id : string option;
  mime : string option;
  time : string;
  id : string;
  previous : bool;
}

(* ListCursor: base64url of JSON {sessionID?,mime?,time,id,
   direction}; a cursor carries its filter. *)
let cursor_of_anchor anchor =
  let fields =
    (match anchor.session_id with
    | Some session_id -> [ ("sessionID", Json.String session_id) ]
    | None -> [])
    @ (match anchor.mime with
      | Some mime -> [ ("mime", Json.String mime) ]
      | None -> [])
    @ [
        ("time", Json.Number anchor.time);
        ("id", Json.String anchor.id);
        ( "direction",
          Json.String (if anchor.previous then "previous" else "next") );
      ]
  in
  base64url_encode (Json.to_string (Json.Object fields))

let anchor_of_cursor cursor =
  match base64url_decode cursor with
  | None -> Error Invalid_cursor
  | Some text -> (
      match Json.parse text with
      | Error _ -> Error Invalid_cursor
      | Ok json -> (
          let string_field name =
            match Json.find name json with
            | Some (Json.String value) -> Some value
            | _ -> None
          in
          let time =
            match Json.find "time" json with
            | Some (Json.Number value) -> Some value
            | _ -> None
          in
          match (time, string_field "id", string_field "direction") with
          | Some time, Some id, Some direction
            when is_id id
                 && (direction = "previous" || direction = "next")
                 && int_of_string_opt time <> None ->
              Ok
                {
                  session_id = string_field "sessionID";
                  mime = string_field "mime";
                  time;
                  id;
                  previous = direction = "previous";
                }
          | _ -> Error Invalid_cursor))

let list db ?session_id ?mime ?limit ?cursor () =
  let limit = Option.value limit ~default:50 in
  let anchor_result =
    match cursor with
    | None -> Ok None
    | Some cursor -> (
        match anchor_of_cursor cursor with
        | Ok anchor -> Ok (Some anchor)
        | Error _ as error -> error)
  in
  match anchor_result with
  | Error _ as error -> error
  | Ok anchor ->
      let session_id, mime =
        match anchor with
        | Some anchor -> (anchor.session_id, anchor.mime)
        | None -> (session_id, mime)
      in
      let previous =
        match anchor with Some anchor -> anchor.previous | None -> false
      in
      let has_prefix prefix s =
        String.length s >= String.length prefix
        && String.sub s 0 (String.length prefix) = prefix
      in
      let anchor_time =
        match anchor with
        | Some anchor ->
            Option.value (int_of_string_opt anchor.time) ~default:0
        | None -> 0
      in
      let rows =
        Blob_family_store.blob_v2_list db
        |> List.map row_of_duck
        |> List.filter (fun (row : row) ->
               (match session_id with
                | Some sid -> row.session_id = Some sid
                | None -> true)
               && (match mime with
                   | Some prefix -> has_prefix prefix row.mime
                   | None -> true)
               &&
               match anchor with
               | None -> true
               | Some anchor ->
                   let created =
                     Option.value (int_of_string_opt row.created)
                       ~default:0
                   in
                   if previous then
                     created > anchor_time
                     || (created = anchor_time && row.id < anchor.id)
                   else
                     created < anchor_time
                     || (created = anchor_time && row.id > anchor.id))
        |> List.sort (fun (a : row) (b : row) ->
               let ca =
                 Option.value (int_of_string_opt a.created) ~default:0
               and cb =
                 Option.value (int_of_string_opt b.created) ~default:0
               in
               if previous then
                 match compare ca cb with
                 | 0 -> String.compare b.id a.id
                 | n -> n
               else
                 match compare cb ca with
                 | 0 -> String.compare a.id b.id
                 | n -> n)
        |> List.filteri (fun i _ -> i < limit)
      in
      match Ok rows with
      | Error error -> Error (Unavailable error)
      | Ok rows ->
          let rows = if previous then List.rev rows else rows in
          let cursor_for direction (row : row) =
            cursor_of_anchor
              {
                session_id;
                mime;
                time = row.created;
                id = row.id;
                previous = direction;
              }
          in
          let previous_cursor =
            match rows with
            | first :: _ -> Some (cursor_for true first)
            | [] -> None
          in
          let next_cursor =
            match List.rev rows with
            | last :: _ -> Some (cursor_for false last)
            | [] -> None
          in
          Ok (List.map info_of_row rows, previous_cursor, next_cursor)

(* --- content --- *)

(* The bytes, or the given range of them. A missing file is
   NotFound even though the row (and get/list) still answer. *)
let content db dir id ?range () =
  match find_row db id with
  | None -> Error (Not_found id)
  | Some row ->
      if not (is_hash row.hash) then Error (Not_found id)
      else
        let target = path dir row.hash in
        if not (Sys.file_exists target) then Error (Not_found id)
        else
          let offset, length =
            match range with
            | Some (offset, length) -> (offset, length)
            | None -> (0, int_of_string row.bytes)
          in
          try
            let fd = Unix.openfile target [ Unix.O_RDONLY ] 0 in
            Fun.protect
              ~finally:(fun () -> try Unix.close fd with _ -> ())
              (fun () ->
                ignore (Unix.lseek fd offset Unix.SEEK_SET);
                let buf = Bytes.create length in
                let rec loop filled =
                  if filled >= length then filled
                  else
                    let read = Unix.read fd buf filled (length - filled) in
                    if read = 0 then filled else loop (filled + read)
                in
                let filled = loop 0 in
                Ok (row, Bytes.sub_string buf 0 filled))
          with Unix.Unix_error _ -> Error (Not_found id)

(* --- update / remove --- *)

let update db id ?name ?metadata () =
  if name = None && metadata = None then get db id
  else
    match find_row db id with
    | None -> Error (Not_found id)
    | Some _ ->
        let now = Int64.to_int (Sqlite_store.now_ms ()) in
        (match
           Blob_family_store.blob_v2_update db id ~name
             ~metadata:
               (Option.map Json.to_string metadata)
             ~updated:(Int64.of_int now)
         with
        | Ok _ -> get db id
        | Error error ->
            Error (Unavailable (Sqlite_store.error_to_string error)))

(* Reference check, row delete and hash-still-used check in
   one backend operation (Blob_family_store.blob_v2_remove),
   so a write of the same bytes can't land between them and
   lose its file. *)
let remove db dir id =
  match Blob_family_store.blob_v2_remove db id with
  | Ok Blob_family_store.Remove_in_use -> Error (In_use id)
  | Ok Blob_family_store.Remove_not_found -> Error (Not_found id)
  | Ok (Blob_family_store.Removed (row, hash_still_used)) ->
      if (not hash_still_used) && is_hash row.Duck_domain.bv2_hash then
        unlink (path dir row.bv2_hash);
      Ok ()
  | Error error ->
      Error (Unavailable (Sqlite_store.error_to_string error))

(* --- release / reclaim --- *)

let released : (string, unit) Hashtbl.t = Hashtbl.create 16
let released_mutex = Mutex.create ()
let reclaim_thread_started = ref false

let reclaim db dir =
  Mutex.lock released_mutex;
  let hashes = Hashtbl.fold (fun hash () acc -> hash :: acc) released [] in
  Hashtbl.clear released;
  Mutex.unlock released_mutex;
  List.iter
    (fun hash ->
      if is_hash hash then
        match Blob_family_store.blob_v2_hash_exists_result db hash with
        | Ok true -> ()
        | Ok false -> unlink (path dir hash)
        | Error _ ->
            (* Tried again on the next pass, such as when the
               database was busy. *)
            Mutex.lock released_mutex;
            Hashtbl.replace released hash ();
            Mutex.unlock released_mutex)
    hashes

(* Hashes whose rows were deleted inside a transaction that may
   still roll back: each file goes shortly after (5s reclaim
   pass), once a fresh transaction finds no row with its hash.
   Only hashes released here are touched, never the whole folder. *)
let release db dir hashes =
  Mutex.lock released_mutex;
  List.iter (fun hash -> Hashtbl.replace released hash ()) hashes;
  let start = not !reclaim_thread_started in
  if start then reclaim_thread_started := true;
  Mutex.unlock released_mutex;
  if start then
    ignore
      (Thread.create
         (fun () ->
           while true do
             Thread.delay 5.0;
             try reclaim db dir with _ -> ()
           done)
         ())

let flush_released db dir = reclaim db dir
