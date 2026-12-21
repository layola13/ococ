(* Oracle face for Sqlite_store: in-memory kv table + exec log.
   sql_text/hex_encode verbatim from lib/sqlite_store.ml. The DELETE
   prune statement issued by Mcp_resilience.prune is applied to the
   in-memory table with the same condition. *)

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let hex_decode s =
  let digit c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> invalid_arg "bad hex"
  in
  if String.length s mod 2 <> 0 then invalid_arg "bad hex";
  String.init (String.length s / 2) (fun i ->
      Char.chr ((digit s.[2 * i] * 16) + digit s.[(2 * i) + 1]))

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
let sql_text_opt = function None -> "NULL" | Some s -> sql_text s

type t = {
  path : string;
  kv : (string, Json.t * int) Hashtbl.t;
  mutable exec_log : string list;
}

let create path = { path; kv = Hashtbl.create 16; exec_log = [] }

let now_ref = ref 1700000000000

let script_set_now ms = now_ref := ms

let now_ms () = Int64.of_int !now_ref

let starts_with prefix text =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

let exec db sql =
  db.exec_log <- db.exec_log @ [ sql ];
  if starts_with "DELETE FROM kv" sql then begin
    let now = !now_ref in
    let doomed =
      Hashtbl.fold
        (fun key (value, time_updated) acc ->
          let updated_missing =
            match value with
            | Json.Object fields -> List.assoc_opt "updated" fields = None
            | _ -> true
          in
          if
            key >= "mcp/tools/" && key < "mcp/tools0"
            && time_updated <= now
            && (time_updated < now - 2592000000 || updated_missing)
          then key :: acc
          else acc)
        db.kv []
    in
    List.iter (Hashtbl.remove db.kv) doomed
  end

let script_exec_log db = db.exec_log

let script_kv_dump db =
  Hashtbl.fold (fun key (value, time_updated) acc -> (key, value, time_updated) :: acc)
    db.kv []
  |> List.sort (fun (a, _, _) (b, _, _) -> String.compare a b)
