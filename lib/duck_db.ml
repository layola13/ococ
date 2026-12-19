(* Duck_db: bounded table engine adapter (duck-db branch).

   Phase 1 implemented the chouxiaoya-db engine bounds (ocaml-sci,
   unit 94: 4 tables / 8 columns / 32 rows / 31-byte cells) and the
   ococ [kv] semantics on top.  Phase 2 widens the adapter bounds
   toward real kv demand (JSON values at KB scale, hundreds of keys):
   16 tables, 16 columns, 4096 rows per table, 64 KiB text cells.
   This is an adapter-level widening, ahead of the sci engine bounds;
   out-of-bound operations still fail honestly with [Error] instead
   of truncating or fabricating rows.

   Phase 2 also adds persistence: [save]/[load]/[open_file] use an
   own binary format (magic + length-prefixed tables/rows/cells +
   MD5 checksum), written atomically (temp file in the same
   directory, fsync, rename, mode 0600).  Corrupt or truncated files
   are rejected whole; nothing is partially loaded.  Foreign keys,
   FTS and the full 33-table opencode.db schema remain known gaps;
   see docs/DUCK-DB.md. *)

type cell = Null | Int of int64 | Text of string

type table = {
  name : string;
  columns : string list;
  mutable rows : cell list list;
}

type db = { mutable tables : table list }

type error = string

let max_tables = 16
let max_columns = 16
let max_rows = 4096
let max_cell_bytes = 65536
let max_name_bytes = 63

let open_db () = { tables = [] }

let find_table db name = List.find_opt (fun t -> t.name = name) db.tables

let create_table db name columns =
  if String.length name > max_name_bytes then
    Error ("table name over " ^ string_of_int max_name_bytes ^ " bytes")
  else if List.length columns > max_columns then
    Error ("over " ^ string_of_int max_columns ^ " columns")
  else if find_table db name <> None then Error ("table exists: " ^ name)
  else if List.length db.tables >= max_tables then
    Error ("over " ^ string_of_int max_tables ^ " tables")
  else begin
    db.tables <- db.tables @ [ { name; columns; rows = [] } ];
    Ok ()
  end

let check_cells cells =
  List.fold_left
    (fun acc cell ->
      match (acc, cell) with
      | Error _, _ -> acc
      | Ok (), Text s when String.length s > max_cell_bytes ->
          Error ("cell over " ^ string_of_int max_cell_bytes ^ " bytes")
      | Ok (), _ -> Ok ())
    (Ok ()) cells

let insert db name cells =
  match find_table db name with
  | None -> Error ("no such table: " ^ name)
  | Some t ->
      if List.length cells <> List.length t.columns then
        Error "column count mismatch"
      else if List.length t.rows >= max_rows then
        Error ("over " ^ string_of_int max_rows ^ " rows")
      else
        match check_cells cells with
        | Error _ as e -> e
        | Ok () ->
            t.rows <- t.rows @ [ cells ];
            Ok ()

let select_all db name =
  match find_table db name with
  | None -> Error ("no such table: " ^ name)
  | Some t -> Ok t.rows

let delete_where db name pred =
  match find_table db name with
  | None -> Error ("no such table: " ^ name)
  | Some t ->
      let before = List.length t.rows in
      t.rows <- List.filter (fun row -> not (pred row)) t.rows;
      Ok (before - List.length t.rows)

(* ---- kv semantics on top (lib/kv.ml shape) ---- *)

let kv_table = "kv"

let kv_init db =
  match
    create_table db kv_table
      [ "key"; "value"; "time_created"; "time_updated" ]
  with
  | Ok () -> Ok ()
  | Error _ when find_table db kv_table <> None -> Ok ()
  | Error _ as e -> e

let kv_get db key =
  match select_all db kv_table with
  | Error _ -> None
  | Ok rows ->
      List.find_map
        (function
          | [ Text k; Text v; _; _ ] when k = key -> Some v | _ -> None)
        rows

let kv_set db ~now_ms key value =
  (* validate first: a rejected replace must not lose the old row *)
  match check_cells [ Text key; Text value ] with
  | Error _ as e -> e
  | Ok () -> (
      match kv_get db key with
      | Some _ ->
          let _ =
            delete_where db kv_table (function
              | Text k :: _ -> k = key | _ -> false)
          in
          insert db kv_table
            [ Text key; Text value; Int now_ms; Int now_ms ]
      | None ->
          insert db kv_table
            [ Text key; Text value; Int now_ms; Int now_ms ])

let kv_delete db key =
  delete_where db kv_table (function Text k :: _ -> k = key | _ -> false)

let kv_scan_prefix db prefix =
  match select_all db kv_table with
  | Error _ -> []
  | Ok rows ->
      rows
      |> List.filter_map (function
           | [ Text k; Text v; _; _ ]
             when String.length k >= String.length prefix
                  && String.sub k 0 (String.length prefix) = prefix ->
               Some (k, v)
           | _ -> None)
      |> List.sort (fun (a, _) (b, _) -> String.compare a b)

(* ---- machine / account_state semantics (phase 4) ----

   Shapes mirror sqlite_store schema: machine(id text PK, key text
   NULL until joined, time_created integer); account_state(id
   integer PK, active_account_id text, active_org_id text) as a
   singleton row id=1.  The account_state FK to account(id) ON
   DELETE SET NULL is not enforced here (account stays in sqlite;
   known gap, see docs/DUCK-DB.md). *)

let machine_table = "machine"

let machine_init db =
  match create_table db machine_table [ "id"; "key"; "time_created" ] with
  | Ok () -> Ok ()
  | Error _ when find_table db machine_table <> None -> Ok ()
  | Error _ as e -> e

(* INSERT ... ON CONFLICT(id) DO NOTHING *)
let machine_insert_ignore db ~now_ms id =
  match check_cells [ Text id ] with
  | Error _ as e -> e
  | Ok () -> (
      match select_all db machine_table with
      | Error _ as e -> e
      | Ok rows ->
          if
            List.exists
              (function Text k :: _ -> k = id | _ -> false)
              rows
          then Ok ()
          else insert db machine_table [ Text id; Null; Int now_ms ])

(* UPDATE machine SET key = ? WHERE id = ? (no row: no-op, as SQL) *)
let machine_set_key db id key =
  match check_cells [ Text id; Text key ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db machine_table with
      | None -> Error ("no such table: " ^ machine_table)
      | Some t ->
          t.rows <-
            List.map
              (function
                | [ Text k; _; created ] when k = id ->
                    [ Text k; Text key; created ]
                | row -> row)
              t.rows;
          Ok ())

let machine_delete db id =
  delete_where db machine_table (function
    | Text k :: _ -> k = id | _ -> false)

(* (id, key option) rows in insertion order *)
let machine_all db =
  match select_all db machine_table with
  | Error _ -> []
  | Ok rows ->
      List.filter_map
        (function
          | [ Text id; Null; _ ] -> Some (id, None)
          | [ Text id; Text key; _ ] -> Some (id, Some key)
          | _ -> None)
        rows

let account_state_table = "account_state"

let account_state_init db =
  match
    create_table db account_state_table
      [ "id"; "active_account_id"; "active_org_id" ]
  with
  | Ok () -> Ok ()
  | Error _ when find_table db account_state_table <> None -> Ok ()
  | Error _ as e -> e

let account_state_get db =
  match select_all db account_state_table with
  | Error _ -> None
  | Ok rows ->
      List.find_map
        (function
          | [ Int 1L; account; org ] ->
              let text = function Text s -> Some s | _ -> None in
              Some (text account, text org)
          | _ -> None)
        rows

let account_state_set db account org =
  let cell = function Some s -> Text s | None -> Null in
  match check_cells [ cell account; cell org ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db account_state_table with
      | None -> Error ("no such table: " ^ account_state_table)
      | Some t ->
          let row = [ Int 1L; cell account; cell org ] in
          if
            List.exists
              (function Int 1L :: _ -> true | _ -> false)
              t.rows
          then begin
            t.rows <-
              List.map
                (function Int 1L :: _ -> row | r -> r)
                t.rows;
            Ok ()
          end
          else insert db account_state_table row)

let account_state_clear db =
  delete_where db account_state_table (fun _ -> true)

(* ---- persistence (phase 2): own format, atomic write ----

   Layout: magic "DUCKDB1\n", then u32be table count; per table:
   u32be name len + name, u32be column count, per column u32be len +
   bytes, u32be row count; per row per cell: tag byte (0 null,
   1 int64be, 2 text u32be len + bytes).  Trailer: 16-byte MD5 of
   everything before it.  Load revalidates all bounds and rejects
   trailing bytes; a corrupt file loads nothing. *)

let magic = "DUCKDB1\n"

let put_u32 buf n =
  Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff))

let put_str buf s =
  put_u32 buf (String.length s);
  Buffer.add_string buf s

let serialize db =
  let buf = Buffer.create 4096 in
  Buffer.add_string buf magic;
  put_u32 buf (List.length db.tables);
  List.iter
    (fun t ->
      put_str buf t.name;
      put_u32 buf (List.length t.columns);
      List.iter (put_str buf) t.columns;
      put_u32 buf (List.length t.rows);
      List.iter
        (List.iter (function
          | Null -> Buffer.add_char buf '\000'
          | Int i ->
              Buffer.add_char buf '\001';
              for shift = 56 downto 0 do
                if shift mod 8 = 0 then
                  Buffer.add_char buf
                    (Char.chr
                       (Int64.to_int
                          (Int64.logand
                             (Int64.shift_right_logical i shift)
                             0xffL)))
              done
          | Text s ->
              Buffer.add_char buf '\002';
              put_str buf s))
        t.rows)
    db.tables;
  let body = Buffer.contents buf in
  body ^ Digest.string body

exception Corrupt of string

let deserialize data =
  let len = String.length data in
  if len < String.length magic + 16 then raise (Corrupt "file too short");
  let body = String.sub data 0 (len - 16) in
  let checksum = String.sub data (len - 16) 16 in
  if Digest.string body <> checksum then raise (Corrupt "checksum mismatch");
  let pos = ref 0 in
  let need n =
    if !pos + n > String.length body then raise (Corrupt "truncated")
  in
  let get_u32 () =
    need 4;
    let v =
      (Char.code body.[!pos] lsl 24)
      lor (Char.code body.[!pos + 1] lsl 16)
      lor (Char.code body.[!pos + 2] lsl 8)
      lor Char.code body.[!pos + 3]
    in
    pos := !pos + 4;
    if v < 0 then raise (Corrupt "length overflow");
    v
  in
  let get_str () =
    let n = get_u32 () in
    need n;
    let s = String.sub body !pos n in
    pos := !pos + n;
    s
  in
  need (String.length magic);
  if String.sub body 0 (String.length magic) <> magic then
    raise (Corrupt "bad magic");
  pos := String.length magic;
  let n_tables = get_u32 () in
  if n_tables > max_tables then raise (Corrupt "too many tables");
  let tables =
    List.init n_tables (fun _ ->
        let name = get_str () in
        if String.length name > max_name_bytes then
          raise (Corrupt "table name over bound");
        let n_cols = get_u32 () in
        if n_cols > max_columns then raise (Corrupt "too many columns");
        let columns = List.init n_cols (fun _ -> get_str ()) in
        let n_rows = get_u32 () in
        if n_rows > max_rows then raise (Corrupt "too many rows");
        let rows =
          List.init n_rows (fun _ ->
              List.init n_cols (fun _ ->
                  need 1;
                  let tag = body.[!pos] in
                  incr pos;
                  match tag with
                  | '\000' -> Null
                  | '\001' ->
                      need 8;
                      let v = ref 0L in
                      for i = 0 to 7 do
                        v :=
                          Int64.logor (Int64.shift_left !v 8)
                            (Int64.of_int (Char.code body.[!pos + i]))
                      done;
                      pos := !pos + 8;
                      Int !v
                  | '\002' ->
                      let s = get_str () in
                      if String.length s > max_cell_bytes then
                        raise (Corrupt "cell over bound");
                      Text s
                  | _ -> raise (Corrupt "bad cell tag")))
        in
        { name; columns; rows })
  in
  if !pos <> String.length body then raise (Corrupt "trailing bytes");
  let names = List.map (fun t -> t.name) tables in
  if List.length (List.sort_uniq String.compare names) <> List.length names
  then raise (Corrupt "duplicate table");
  { tables }

let save db path =
  let data = serialize db in
  let tmp = path ^ ".tmp" in
  try
    let fd =
      Unix.openfile tmp [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
    in
    let written = ref 0 in
    while !written < String.length data do
      let n =
        Unix.write_substring fd data !written
          (String.length data - !written)
      in
      if n = 0 then raise (Corrupt "short write");
      written := !written + n
    done;
    Unix.fsync fd;
    Unix.close fd;
    Unix.rename tmp path;
    (try Unix.chmod path 0o600 with Unix.Unix_error _ -> ());
    Ok ()
  with
  | Unix.Unix_error (e, _, _) ->
      (try Unix.unlink tmp with Unix.Unix_error _ -> ());
      Error ("save: " ^ Unix.error_message e)
  | Corrupt msg ->
      (try Unix.unlink tmp with Unix.Unix_error _ -> ());
      Error ("save: " ^ msg)

let load path =
  try
    let ic = open_in_bin path in
    let data =
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () -> In_channel.input_all ic)
    in
    Ok (deserialize data)
  with
  | Corrupt msg -> Error ("corrupt db file: " ^ msg)
  | Sys_error msg -> Error ("load: " ^ msg)

(* Open [path]: load if it exists, otherwise a fresh db with the kv
   table.  A corrupt existing file is an honest error, never a
   silently emptied db. *)
let open_file path =
  if Sys.file_exists path then load path
  else
    let db = open_db () in
    match kv_init db with Ok () -> Ok db | Error _ as e -> e
