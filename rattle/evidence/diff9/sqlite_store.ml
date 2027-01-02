type error = Fake_error of string
type t = { mutable exec_responses : (string list, error) result list;
  mutable query_responses : (string option list list, error) result list;
  mutable log : string list; mutable now : int64 }
let make () = { exec_responses = []; query_responses = []; log = []; now = 1000L }
let hex_encode s =
  let b = Buffer.create (String.length s * 2) in
  String.iter (fun c -> Buffer.add_string b (Printf.sprintf "%02x" (Char.code c))) s;
  Buffer.contents b
let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
let now_ms_of t = t.now
let now_ms () = 424242L
let exec t script =
  t.log <- t.log @ [ "exec:" ^ script ];
  match t.exec_responses with r :: rest -> t.exec_responses <- rest; r | [] -> Ok []
let query t columns rest =
  t.log <- t.log @ [ "query:" ^ String.concat "," columns ^ ":" ^ rest ];
  match t.query_responses with r :: rest -> t.query_responses <- rest; r | [] -> Ok []
let query_one t columns rest =
  match query t columns rest with
  | Ok (row :: _) -> Ok (Some row) | Ok [] -> Ok None | Error e -> Error e
