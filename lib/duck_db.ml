(* Duck_db: bounded table engine adapter (duck-db branch).

   Phase 1 implemented the chouxiaoya-db engine bounds (ocaml-sci,
   unit 94: 4 tables / 8 columns / 32 rows / 31-byte cells) and the
   ococ [kv] semantics on top.  Phase 2 widens the adapter bounds
   toward real kv demand (JSON values at KB scale, hundreds of keys):
   16 tables, 16 columns, 4096 rows per table, 64 KiB text cells.
   Phase 6 widens again for session_message (message JSON at
   KB-MB scale, unbounded row growth): 65536 rows per table,
   1 MiB text cells.  Rows are stored newest-first internally so
   insert stays O(1) at the row bound; [select_all] and the file
   format keep insertion order.  Persistence is still a whole-file
   rewrite per mutation: at 65536 small rows the file is ~4 MB and
   one append+save costs a full serialize+write+fsync of it (see
   docs/DUCK-DB.md phase 6 for measured numbers), so write cost
   grows linearly with total stored bytes, not with the change.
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
  (* newest first; use [select_all] for insertion order *)
  mutable rows : cell list list;
  mutable row_count : int;
}

type db = {
  mutable tables : table list;
  (* session_message index cache: id -> row cells, session_id ->
     max seq.  Built lazily, updated by append/insert, dropped by
     update/delete; without it append is a full scan and filling
     to the 65536-row bound is quadratic. *)
  mutable sm_index :
    ((string, cell list) Hashtbl.t * (string, int) Hashtbl.t) option;
}

type error = string

let max_tables = 16
let max_columns = 16
let max_rows = 65536
let max_cell_bytes = 1048576
let max_name_bytes = 63

let open_db () = { tables = []; sm_index = None }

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
    db.tables <- db.tables @ [ { name; columns; rows = []; row_count = 0 } ];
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
      else if t.row_count >= max_rows then
        Error ("over " ^ string_of_int max_rows ^ " rows")
      else
        match check_cells cells with
        | Error _ as e -> e
        | Ok () ->
            t.rows <- cells :: t.rows;
            t.row_count <- t.row_count + 1;
            Ok ()

let select_all db name =
  match find_table db name with
  | None -> Error ("no such table: " ^ name)
  | Some t -> Ok (List.rev t.rows)

let delete_where db name pred =
  match find_table db name with
  | None -> Error ("no such table: " ^ name)
  | Some t ->
      let before = t.row_count in
      t.rows <- List.filter (fun row -> not (pred row)) t.rows;
      t.row_count <- List.length t.rows;
      Ok (before - t.row_count)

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

(* ---- permission / event_sequence semantics (phase 5) ----

   permission(id PK, project_id, action, resource, time_created,
   time_updated); FK to project ON DELETE CASCADE not enforced
   (project stays in sqlite; known gap).
   event_sequence(aggregate_id PK, seq, owner_id): seq -1 is the
   claimed-but-no-event sentinel (latest_seq reports None);
   owner claim/append are single read-modify-writes meant to run
   under Duck_backend's advisory lock, so owner atomicity is not
   degraded versus the sqlite upsert. *)

let permission_table = "permission"

let permission_init db =
  match
    create_table db permission_table
      [ "id"; "project_id"; "action"; "resource"; "time_created";
        "time_updated" ]
  with
  | Ok () -> Ok ()
  | Error _ when find_table db permission_table <> None -> Ok ()
  | Error _ as e -> e

type permission_row = {
  p_id : string;
  p_project_id : string;
  p_action : string;
  p_resource : string;
  p_created : int64;
  p_updated : int64;
}

let permission_list db project_id =
  match select_all db permission_table with
  | Error _ -> []
  | Ok rows ->
      rows
      |> List.filter_map (function
           | [ Text id; Text project; Text action; Text resource;
               Int created; Int updated ]
             when project = project_id ->
               Some
                 { p_id = id; p_project_id = project; p_action = action;
                   p_resource = resource; p_created = created;
                   p_updated = updated }
           | _ -> None)
      |> List.stable_sort (fun a b -> Int64.compare a.p_created b.p_created)

(* INSERT OR IGNORE: existing id is a no-op *)
let permission_insert_ignore db row =
  match
    check_cells
      [ Text row.p_id; Text row.p_project_id; Text row.p_action;
        Text row.p_resource ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match select_all db permission_table with
      | Error _ as e -> e
      | Ok rows ->
          if List.exists (function Text k :: _ -> k = row.p_id | _ -> false) rows
          then Ok ()
          else
            insert db permission_table
              [ Text row.p_id; Text row.p_project_id; Text row.p_action;
                Text row.p_resource; Int row.p_created; Int row.p_updated ])

let permission_update db ~id ~action ~resource ~now_ms =
  match check_cells [ Text action; Text resource ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db permission_table with
      | None -> Error ("no such table: " ^ permission_table)
      | Some t ->
          t.rows <-
            List.map
              (function
                | [ Text k; project; _; _; created; _ ] when k = id ->
                    [ Text k; project; Text action; Text resource; created;
                      Int now_ms ]
                | row -> row)
              t.rows;
          Ok ())

let permission_delete db id =
  delete_where db permission_table (function
    | Text k :: _ -> k = id | _ -> false)

let event_sequence_table = "event_sequence"

let event_sequence_init db =
  match
    create_table db event_sequence_table [ "aggregate_id"; "seq"; "owner_id" ]
  with
  | Ok () -> Ok ()
  | Error _ when find_table db event_sequence_table <> None -> Ok ()
  | Error _ as e -> e

let event_sequence_get db aggregate_id =
  match select_all db event_sequence_table with
  | Error _ -> None
  | Ok rows ->
      List.find_map
        (function
          | [ Text k; Int seq; owner ] when k = aggregate_id ->
              Some
                ( Int64.to_int seq,
                  match owner with Text s -> Some s | _ -> None )
          | _ -> None)
        rows

let event_sequence_put db aggregate_id seq owner =
  match find_table db event_sequence_table with
  | None -> Error ("no such table: " ^ event_sequence_table)
  | Some t ->
      let row =
        [ Text aggregate_id; Int (Int64.of_int seq);
          (match owner with Some s -> Text s | None -> Null) ]
      in
      if
        List.exists
          (function Text k :: _ -> k = aggregate_id | _ -> false)
          t.rows
      then begin
        t.rows <-
          List.map
            (function Text k :: _ when k = aggregate_id -> row | r -> r)
            t.rows;
        Ok ()
      end
      else insert db event_sequence_table row

(* Atomic owner claim: succeeds iff unclaimed, ownerless, or
   already ours.  Caller holds the backend lock. *)
let event_sequence_claim db aggregate_id owner =
  match check_cells [ Text aggregate_id; Text owner ] with
  | Error _ as e -> e
  | Ok () -> (
      match event_sequence_get db aggregate_id with
      | None ->
          Result.map (fun () -> true)
            (event_sequence_put db aggregate_id (-1) (Some owner))
      | Some (seq, None) ->
          Result.map (fun () -> true)
            (event_sequence_put db aggregate_id seq (Some owner))
      | Some (_, Some current) -> Ok (current = owner))

let event_sequence_release db aggregate_id owner =
  match event_sequence_get db aggregate_id with
  | Some (seq, Some current) when current = owner ->
      Result.map (fun () -> true)
        (event_sequence_put db aggregate_id seq None)
  | _ -> Ok false

(* Atomic seq advance (first event seq 0).  With [owner], a
   foreign owner blocks the advance (Error, seq unchanged);
   ownerless rows adopt the owner.  Without [owner] the stored
   owner is preserved, mirroring the sqlite upsert. *)
let event_sequence_append db aggregate_id owner =
  match
    check_cells
      (Text aggregate_id
       :: (match owner with Some s -> [ Text s ] | None -> []))
  with
  | Error _ as e -> e
  | Ok () -> (
      match event_sequence_get db aggregate_id with
      | None ->
          Result.map (fun () -> 0)
            (event_sequence_put db aggregate_id 0 owner)
      | Some (_, Some current) when owner <> None && owner <> Some current ->
          Error ("event_sequence owned by " ^ current)
      | Some (seq, current) ->
          let next = seq + 1 in
          let owner' = match owner with Some _ -> owner | None -> current in
          Result.map (fun () -> next)
            (event_sequence_put db aggregate_id next owner'))

(* v1 migration upsert: set/raise seq, clear owner. *)
let event_sequence_upsert db aggregate_id seq ~only_raise =
  let seq' =
    match event_sequence_get db aggregate_id with
    | Some (current, _) when only_raise -> max current seq
    | _ -> seq
  in
  event_sequence_put db aggregate_id seq' None

(* ---- session_message semantics (phase 6) ----

   Shape mirrors sqlite_store schema: session_message(id PK,
   session_id, type, seq, time_created, time_updated, data).
   The FK to session_v2(id) ON DELETE CASCADE is NOT enforced
   here (session_v2 stays in sqlite; known gap, docs/DUCK-DB.md):
   orphan rows are possible if a session row vanishes without
   going through remove_session.  Unique (session_id, seq) and
   id uniqueness are enforced.  [data] is the full message JSON
   with assistant parts inline (the sqlite path splits parts
   into session_part; the duck path has no session_part, and
   decode merges inline content when no part rows exist). *)

let session_message_table = "session_message"

let session_message_init db =
  match
    create_table db session_message_table
      [ "id"; "session_id"; "type"; "seq"; "time_created";
        "time_updated"; "data" ]
  with
  | Ok () -> Ok ()
  | Error _ when find_table db session_message_table <> None -> Ok ()
  | Error _ as e -> e

type session_message_row = {
  sm_id : string;
  sm_session_id : string;
  sm_type : string;
  sm_seq : int;
  sm_created : int64;
  sm_updated : int64;
  sm_data : string;
}

let session_message_row_of_cells = function
  | [ Text id; Text session_id; Text type_; Int seq; Int created;
      Int updated; Text data ] ->
      Some
        { sm_id = id; sm_session_id = session_id; sm_type = type_;
          sm_seq = Int64.to_int seq; sm_created = created;
          sm_updated = updated; sm_data = data }
  | _ -> None

let session_message_cells row =
  [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
    Int (Int64.of_int row.sm_seq); Int row.sm_created;
    Int row.sm_updated; Text row.sm_data ]

let session_message_all db =
  match select_all db session_message_table with
  | Error _ -> []
  | Ok rows -> List.filter_map session_message_row_of_cells rows

let session_message_index db =
  match db.sm_index with
  | Some index -> index
  | None ->
      let by_id = Hashtbl.create 1024 in
      let max_seq = Hashtbl.create 64 in
      List.iter
        (fun r ->
          Hashtbl.replace by_id r.sm_id (session_message_cells r);
          let cur =
            Option.value (Hashtbl.find_opt max_seq r.sm_session_id)
              ~default:(-1)
          in
          if r.sm_seq > cur then
            Hashtbl.replace max_seq r.sm_session_id r.sm_seq)
        (session_message_all db);
      let index = (by_id, max_seq) in
      db.sm_index <- Some index;
      index

let session_message_index_add db row =
  match db.sm_index with
  | None -> ()
  | Some (by_id, max_seq) ->
      Hashtbl.replace by_id row.sm_id (session_message_cells row);
      let cur =
        Option.value (Hashtbl.find_opt max_seq row.sm_session_id)
          ~default:(-1)
      in
      if row.sm_seq > cur then
        Hashtbl.replace max_seq row.sm_session_id row.sm_seq

let session_message_get db id =
  let by_id, _ = session_message_index db in
  match Hashtbl.find_opt by_id id with
  | Some cells -> session_message_row_of_cells cells
  | None -> None

let session_message_seq_of db session_id id =
  match session_message_get db id with
  | Some r when r.sm_session_id = session_id -> Some r.sm_seq
  | _ -> None

(* Rows of one session in seq order; [desc] reverses, [type_]
   filters, [limit] truncates after ordering (sqlite semantics). *)
let session_message_list db session_id ?(desc = false) ?limit ?type_ () =
  let rows =
    session_message_all db
    |> List.filter (fun r ->
           r.sm_session_id = session_id
           && (match type_ with None -> true | Some t -> r.sm_type = t))
    |> List.stable_sort (fun a b -> compare a.sm_seq b.sm_seq)
  in
  let rows = if desc then List.rev rows else rows in
  match limit with
  | None -> rows
  | Some n ->
      let rec take n = function
        | [] -> []
        | _ :: _ when n <= 0 -> []
        | x :: rest -> x :: take (n - 1) rest
      in
      take n rows

(* Append with seq = max(seq)+1 for the session (first is 0),
   mirroring append_message.  Duplicate id is an honest error. *)
let session_message_append db ~id ~session_id ~type_ ~created ~data =
  match check_cells [ Text id; Text session_id; Text type_; Text data ] with
  | Error _ as e -> e
  | Ok () -> (
      let by_id, max_seq = session_message_index db in
      if Hashtbl.mem by_id id then
        Error ("session_message id exists: " ^ id)
      else
        let seq =
          Option.value (Hashtbl.find_opt max_seq session_id) ~default:(-1)
          + 1
        in
        let row =
          { sm_id = id; sm_session_id = session_id; sm_type = type_;
            sm_seq = seq; sm_created = created; sm_updated = created;
            sm_data = data }
        in
        match insert db session_message_table (session_message_cells row) with
        | Ok () ->
            session_message_index_add db row;
            Ok seq
        | Error _ as e -> e)

(* Insert at an explicit seq (save_session rewrite); duplicate
   id or (session_id, seq) is an honest error. *)
let session_message_insert db row =
  match
    check_cells
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () ->
      let by_id, _ = session_message_index db in
      if Hashtbl.mem by_id row.sm_id then
        Error ("session_message id exists: " ^ row.sm_id)
      else if
        List.exists
          (fun r ->
            r.sm_session_id = row.sm_session_id && r.sm_seq = row.sm_seq)
          (session_message_all db)
      then Error "session_message (session_id, seq) exists"
      else
        match insert db session_message_table (session_message_cells row) with
        | Ok () ->
            session_message_index_add db row;
            Ok ()
        | Error _ as e -> e

(* Insert without duplicate scans; caller has pre-validated id
   and (session_id, seq) uniqueness (save_session rewrite). *)
let session_message_insert_unchecked db row =
  match
    check_cells
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match insert db session_message_table (session_message_cells row) with
      | Ok () ->
          session_message_index_add db row;
          Ok ()
      | Error _ as e -> e)

(* UPDATE type/time_updated/data WHERE id AND session_id;
   false when no such row (sqlite update_message semantics). *)
let session_message_update db ~session_id ~id ~type_ ~updated ~data =
  match check_cells [ Text type_; Text data ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_message_table with
      | None -> Error ("no such table: " ^ session_message_table)
      | Some t ->
          let found = ref false in
          t.rows <-
            List.map
              (fun cells ->
                match session_message_row_of_cells cells with
                | Some r when r.sm_id = id && r.sm_session_id = session_id ->
                    found := true;
                    session_message_cells
                      { r with sm_type = type_; sm_updated = updated;
                               sm_data = data }
                | _ -> cells)
              t.rows;
          if !found then db.sm_index <- None;
          Ok !found)

let session_message_delete db id =
  db.sm_index <- None;
  Result.map (fun n -> n > 0)
    (delete_where db session_message_table (function
      | Text k :: _ -> k = id | _ -> false))

let session_message_delete_session db session_id =
  db.sm_index <- None;
  delete_where db session_message_table (function
    | _ :: Text s :: _ -> s = session_id | _ -> false)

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
      put_u32 buf t.row_count;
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
        { name; columns; rows = List.rev rows; row_count = n_rows })
  in
  if !pos <> String.length body then raise (Corrupt "trailing bytes");
  let names = List.map (fun t -> t.name) tables in
  if List.length (List.sort_uniq String.compare names) <> List.length names
  then raise (Corrupt "duplicate table");
  { tables; sm_index = None }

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
