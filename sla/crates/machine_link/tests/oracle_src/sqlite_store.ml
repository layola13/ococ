(* Face for Sqlite_store: hex/sql literal helpers verbatim from
   lib/sqlite_store.ml; the store is a scripted in-memory face
   (machine rows in insertion order, kv rows, exec log, failure
   injection) interpreting exactly the SQL shapes machine_link
   emits. The SLA port mirrors this face (MlDb) exactly.
   Driver-only helpers (create, seed, exec_log, set_fail) are
   face API used by the oracle driver to seed and inspect. *)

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
let sql_int64 v = Int64.to_string v
let sql_int v = string_of_int v
let sql_bool v = if v then "1" else "0"

type t = {
  mutable machines : (string * string option) list;
  mutable kv : (string * string) list;
  mutable log : string list;
  mutable fail_exec : bool;
  mutable fail_query : bool;
}

let create () =
  { machines = []; kv = []; log = []; fail_exec = false; fail_query = false }

let seed_machine store id key = store.machines <- store.machines @ [ (id, key) ]

let seed_kv store key value =
  store.kv <- List.filter (fun (k, _) -> k <> key) store.kv @ [ (key, value) ]

let exec_log store = List.rev store.log
let set_fail_exec store value = store.fail_exec <- value
let set_fail_query store value = store.fail_query <- value

(* Extract the CAST(x'..' AS TEXT) literals of a script, in order. *)
let cast_literals script =
  let marker = "CAST(x'" in
  let n = String.length script and m = String.length marker in
  let rec find i =
    if i + m > n then None
    else if String.sub script i m = marker then Some (i + m)
    else find (i + 1)
  in
  let rec go i acc =
    match find i with
    | None -> List.rev acc
    | Some start -> (
        match String.index_from_opt script start '\'' with
        | None -> List.rev acc
        | Some stop ->
            go (stop + 1)
              (hex_decode (String.sub script start (stop - start)) :: acc))
  in
  go 0 []

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let apply_exec store script =
  let lits = cast_literals script in
  if starts_with "INSERT INTO machine" script then
    match lits with
    | [ id ] ->
        if not (List.mem_assoc id store.machines) then
          store.machines <- store.machines @ [ (id, None) ]
    | _ -> ()
  else if starts_with "INSERT INTO kv" script then
    match lits with
    | [ key; value ] -> seed_kv store key value
    | _ -> ()
  else if starts_with "DELETE FROM kv" script then
    match lits with
    | [ key ] -> store.kv <- List.filter (fun (k, _) -> k <> key) store.kv
    | _ -> ()
  else if starts_with "UPDATE machine" script then
    match lits with
    | [ key; id ] ->
        store.machines <-
          List.map
            (fun (name, old) -> if name = id then (name, Some key) else (name, old))
            store.machines
    | _ -> ()
  else if starts_with "DELETE FROM machine" script then
    match lits with
    | [ id ] ->
        store.machines <- List.filter (fun (name, _) -> name <> id) store.machines
    | _ -> ()

let exec store script =
  store.log <- script :: store.log;
  if store.fail_exec then Error (Sqlite_error "scripted exec failure")
  else begin
    apply_exec store script;
    Ok []
  end

let query store _columns rest =
  if store.fail_query then Error (Sqlite_error "scripted query failure")
  else if starts_with "FROM machine" rest then
    Ok
      (List.map
         (fun (id, key) -> [ Some id; key ])
         store.machines)
  else if starts_with "FROM kv" rest then
    match cast_literals rest with
    | [ low; high ] ->
        let rows =
          List.filter (fun (k, _) -> k >= low && k < high) store.kv
          |> List.sort (fun (a, _) (b, _) -> String.compare a b)
        in
        Ok (List.map (fun (k, v) -> [ Some k; Some v ]) rows)
    | _ -> Ok []
  else Ok []
