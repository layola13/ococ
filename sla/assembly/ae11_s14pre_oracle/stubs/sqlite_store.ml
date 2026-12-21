(* AE11-S14-PRE oracle stub: Sqlite_store sql literal helpers
   copied from lib/sqlite_store.ml at e5af7620; exec/query always
   Error (no sqlite3 subprocess; oracle rows use the in-memory
   paths of job_recovery, never a real db). *)

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
let sql_text_opt = function None -> "NULL" | Some s -> sql_text s
let sql_int64 v = Int64.to_string v

type t = { path : string }

type error = Stub_error of string

let exec _store _script : (string list, error) result =
  Error (Stub_error "s14pre stub: no db")

let query _store _columns _rest : (string option list list, error) result =
  Error (Stub_error "s14pre stub: no db")
