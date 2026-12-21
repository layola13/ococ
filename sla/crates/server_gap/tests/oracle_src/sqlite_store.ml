(* Face for Sqlite_store: token+path handle, the error type with
   error_to_string and the SQL literal encoding verbatim from
   lib/sqlite_store.ml, and scripted exec/query outcomes with
   call logs (the real store lands with the persistence stage).
   exec returns the scripted error or Ok []; query returns the
   scripted rows or the scripted error. *)

type t = { token : int; path : string }

type asset_row = { asset_id : string }

type error =
  | Sqlite_error of string
  | Not_found of string
  | Decode_error of string
  | Invalid of string

let error_to_string = function
  | Sqlite_error message -> message
  | Not_found id -> "not found: " ^ id
  | Decode_error message -> message
  | Invalid message -> message

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
let sql_text_opt = function None -> "NULL" | Some s -> sql_text s

let exec_log : string list ref = ref []
let exec_error : error option ref = ref None

let exec _store script =
  exec_log := !exec_log @ [ script ];
  match !exec_error with None -> Ok [] | Some e -> Error e

let query_log : (string list * string) list ref = ref []
let query_rows : string option list list ref = ref []
let query_error : error option ref = ref None

let query _store columns rest =
  query_log := !query_log @ [ (columns, rest) ];
  match !query_error with Some e -> Error e | None -> Ok !query_rows
