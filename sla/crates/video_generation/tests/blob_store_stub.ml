(* Blob_store stub face for the video_generation differential:
   error/error_message/is_hash verbatim from lib/blob_store.ml
   (lines 12-28); write/get/find_row/content/remove over the
   stub store's blob rows plus the real blob_dir files (so
   Sys.file_exists in blob_info observes real files), with
   every call logged in the same form the SLA port logs.
   write outcomes are scripted through the store. *)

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

type row = { hash : string }

let find_entry db id =
  List.find_opt (fun e -> e.Sqlite_store.id = id) db.Sqlite_store.blobs

let write db dir ?session_id ?name ?mime bytes =
  Sqlite_store.log_line db
    ("blob_write session=" ^ Option.value session_id ~default:"-"
    ^ " name=" ^ Option.value name ~default:"-"
    ^ " mime=" ^ Option.value mime ~default:"-"
    ^ " bytes=" ^ Json.to_string (Json.String bytes));
  let outcome =
    match db.Sqlite_store.write_script with
    | head :: rest ->
        db.Sqlite_store.write_script <- rest;
        head
    | [] -> Sqlite_store.Write_err (3, "no write script")
  in
  match outcome with
  | Sqlite_store.Write_ok (info, hash, create_file) ->
      (match Json.find "id" info with
      | Some (Json.String id) ->
          let entry =
            { Sqlite_store.id; hash; info; content = bytes }
          in
          db.Sqlite_store.blobs <-
            entry
            :: List.filter
                 (fun e -> e.Sqlite_store.id <> id)
                 db.Sqlite_store.blobs;
          if create_file && hash <> "" then begin
            let oc = open_out_bin (Filename.concat dir hash) in
            output_string oc bytes;
            close_out oc
          end
      | _ -> ());
      Ok info
  | Sqlite_store.Write_err (kind, payload) ->
      Error
        (match kind with
        | 0 -> Not_found payload
        | 1 -> In_use payload
        | 2 -> Invalid_cursor
        | _ -> Unavailable payload)

let get db id =
  Sqlite_store.log_line db ("blob_get " ^ id);
  match find_entry db id with
  | Some entry -> Ok entry.Sqlite_store.info
  | None -> Error (Not_found id)

let find_row db id =
  Sqlite_store.log_line db ("blob_find_row " ^ id);
  match find_entry db id with
  | Some entry -> Some { hash = entry.Sqlite_store.hash }
  | None -> None

let content db dir id ?range:_ () =
  Sqlite_store.log_line db ("blob_content " ^ id);
  match find_entry db id with
  | None -> Error (Not_found id)
  | Some entry ->
      if not (is_hash entry.Sqlite_store.hash) then Error (Not_found id)
      else if not (Sys.file_exists (Filename.concat dir entry.Sqlite_store.hash))
      then Error (Not_found id)
      else Ok ({ hash = entry.Sqlite_store.hash }, entry.Sqlite_store.content)

let remove db dir id =
  Sqlite_store.log_line db ("blob_remove " ^ id);
  match find_entry db id with
  | None -> Error (Not_found id)
  | Some entry ->
      db.Sqlite_store.blobs <-
        List.filter (fun e -> e.Sqlite_store.id <> id) db.Sqlite_store.blobs;
      let still =
        List.exists
          (fun e -> e.Sqlite_store.hash = entry.Sqlite_store.hash)
          db.Sqlite_store.blobs
      in
      if (not still) && is_hash entry.Sqlite_store.hash then
        (try Sys.remove (Filename.concat dir entry.Sqlite_store.hash)
         with _ -> ());
      Ok ()
