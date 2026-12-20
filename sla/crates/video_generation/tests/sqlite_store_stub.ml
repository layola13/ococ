(* Sqlite_store stub face for the video_generation differential:
   the kv table (raw JSON text), blob rows, scripted
   Blob_store.write outcomes, exec failure scripting, and the
   shared call log. sql_text/hex_encode are verbatim from
   lib/sqlite_store.ml:50-68. exec implements the observable
   semantics of the one statement video_generation issues
   (finish's conditional UPDATE ... RETURNING) over the kv
   table, parsing the hex literals back out of the SQL so the
   generated statement itself is what gets verified. *)

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"

type blob_entry = {
  id : string;
  hash : string;
  info : Json.t;
  content : string;
}

type write_outcome =
  | Write_ok of Json.t * string * bool (* info, hash, create file *)
  | Write_err of int * string (* Blob_store.error kind, payload *)

type t = {
  kv : (string, string) Hashtbl.t;
  mutable blobs : blob_entry list;
  mutable write_script : write_outcome list;
  mutable exec_error : bool;
  mutable exec_blank_lines : bool;
  log : string list ref;
  log_mutex : Mutex.t;
}

let make () =
  {
    kv = Hashtbl.create 16;
    blobs = [];
    write_script = [];
    exec_error = false;
    exec_blank_lines = false;
    log = ref [];
    log_mutex = Mutex.create ();
  }

let log_line db line =
  Mutex.lock db.log_mutex;
  db.log := !(db.log) @ [ line ];
  Mutex.unlock db.log_mutex

let seed db key raw = Hashtbl.replace db.kv key raw

let hex_decode s =
  let digit c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> invalid_arg "bad hex"
  in
  String.init (String.length s / 2) (fun i ->
      Char.chr ((digit s.[2 * i] * 16) + digit s.[(2 * i) + 1]))

(* The CAST(x'..' AS TEXT) literals of a statement, in order. *)
let sql_literals sql =
  let marker = "CAST(x'" in
  let mlen = String.length marker in
  let n = String.length sql in
  let rec find from =
    if from + mlen > n then None
    else if String.sub sql from mlen = marker then Some from
    else find (from + 1)
  in
  let rec go from acc =
    match find from with
    | None -> List.rev acc
    | Some at ->
        let start = at + mlen in
        let stop = String.index_from sql start '\'' in
        go (stop + 1) (hex_decode (String.sub sql start (stop - start)) :: acc)
  in
  go 0 []

type error = Stub_error

let exec db sql =
  if db.exec_error then begin
    log_line db ("sql_exec " ^ sql ^ " -> error");
    Error Stub_error
  end
  else
    match sql_literals sql with
    | [ new_raw; key ] -> (
        match Hashtbl.find_opt db.kv key with
        | None ->
            log_line db ("sql_exec " ^ sql ^ " -> []");
            Ok []
        | Some raw -> (
            match Json.parse raw with
            | Error _ ->
                (* json_extract on malformed JSON raises in
                   SQLite, surfacing as an exec error. *)
                log_line db ("sql_exec " ^ sql ^ " -> error");
                Error Stub_error
            | Ok existing ->
                let running =
                  match Json.find "status" existing with
                  | Some (Json.String "running") -> true
                  | _ -> false
                in
                if not running then begin
                  log_line db ("sql_exec " ^ sql ^ " -> []");
                  Ok []
                end
                else begin
                  Hashtbl.replace db.kv key new_raw;
                  if db.exec_blank_lines then begin
                    log_line db ("sql_exec " ^ sql ^ " -> [blank]");
                    Ok [ "  " ]
                  end
                  else begin
                    log_line db ("sql_exec " ^ sql ^ " -> [" ^ key ^ "]");
                    Ok [ key ]
                  end
                end))
    | _ ->
        log_line db ("sql_exec " ^ sql ^ " -> error");
        Error Stub_error
