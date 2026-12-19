(* Duck_db: bounded table engine adapter (duck-db branch, phase 1).

   Implements the chouxiaoya-db engine bounds (ocaml-sci, unit 94):
   at most 4 tables per db, at most 8 columns and 32 rows per table,
   text cells at most 31 bytes.  Out-of-bound operations fail honestly
   with [Error] instead of truncating or fabricating rows.

   Phase 1 target is the ococ [kv] table shape (key/value/time_created/
   time_updated, 4 columns): get/set/delete/prefix-scan semantics match
   lib/kv.ml when keys and JSON values fit the cell bound.  Persistence,
   foreign keys, FTS and the full 33-table opencode.db schema are known
   gaps; see docs/DUCK-DB.md. *)

type cell = Null | Int of int64 | Text of string

type table = {
  name : string;
  columns : string list;
  mutable rows : cell list list;
}

type db = { mutable tables : table list }

type error = string

let max_tables = 4
let max_columns = 8
let max_rows = 32
let max_cell_bytes = 31
let max_name_bytes = 15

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
  match kv_get db key with
  | Some _ ->
      (* upsert: delete then insert, preserving kv.ml replace semantics *)
      let _ =
        delete_where db kv_table (function
          | Text k :: _ -> k = key | _ -> false)
      in
      insert db kv_table
        [ Text key; Text value; Int now_ms; Int now_ms ]
  | None ->
      insert db kv_table [ Text key; Text value; Int now_ms; Int now_ms ]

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
