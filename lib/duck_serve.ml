(* Phase 178: daemon serve wiring -- [ococ duck serve
   <db> <socket>] exposes one Duck_db file over a unix
   socket speaking the standalone-daemon frame protocol
   (duck-standalone PROTOCOL.md): 4-byte big-endian
   length-prefixed frames whose payload is a sequence of
   length-prefixed binary-safe fields.  Requests are
   [id, op, args...], responses [id, ok, payload...] or
   [id, err, kind, message] with kind the classified
   six-kind label verbatim (corrupt / incomplete-tail /
   lock-timeout / io / unsupported / other), so a client
   rebuilds the same classified_error the embedded API
   would have returned.  The first frame must be
   [hello 1]; any other version is refused
   [unsupported] -- no silent downgrade, matching the
   no-fallback direction.  Write ops save (journal
   append + fsync inside Duck_db) before the ack; a
   [batch] frame runs its sub-ops against the in-memory
   db and saves once, and on any sub-op failure reloads
   the last acked file state, so the frame is atomic.
   A second serve on the same file waits up to
   busy_timeout_ms (sqlite busy_timeout shape, default
   0) and then fails [lock-timeout] with message
   [database is locked] (SQLITE_BUSY wording).
   No new storage semantics: every op is a thin call
   into Duck_db classified entries. *)

module D = Duck_db

let proto_version = 1
let max_frame_bytes = 256 * 1024 * 1024
let max_field_bytes = 16 * 1024 * 1024 + 64

let err kind message = Error (D.classified kind message)
let other message = err D.Other_error message

(* ---- frame codec ---- *)

let put_u32 buf n =
  Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff))

let encode_frame fields =
  let payload = Buffer.create 256 in
  List.iter
    (fun f ->
      put_u32 payload (String.length f);
      Buffer.add_string payload f)
    fields;
  let frame = Buffer.create (Buffer.length payload + 4) in
  put_u32 frame (Buffer.length payload);
  Buffer.add_buffer frame payload;
  Buffer.contents frame

let decode_payload payload =
  let n = String.length payload in
  let u32 i =
    (Char.code payload.[i] lsl 24)
    lor (Char.code payload.[i + 1] lsl 16)
    lor (Char.code payload.[i + 2] lsl 8)
    lor Char.code payload.[i + 3]
  in
  let rec go i acc =
    if i = n then Ok (List.rev acc)
    else if i + 4 > n then other "truncated frame field header"
    else
      let len = u32 i in
      if len < 0 || len > max_field_bytes then
        other "frame field over size bound"
      else if i + 4 + len > n then other "truncated frame field"
      else go (i + 4 + len) (String.sub payload (i + 4) len :: acc)
  in
  go 0 []

let write_all fd s =
  let bytes = Bytes.of_string s in
  let rec go off =
    if off < Bytes.length bytes then
      let written = Unix.write fd bytes off (Bytes.length bytes - off) in
      go (off + written)
  in
  go 0

(* [None] on clean EOF at a frame boundary. *)
let read_frame fd =
  let header = Bytes.create 4 in
  let rec read_exact buf off len =
    if len = 0 then `Full
    else
      match Unix.read fd buf off len with
      | 0 -> if off = 0 then `Eof else `Truncated
      | r -> read_exact buf (off + r) (len - r)
  in
  match read_exact header 0 4 with
  | `Eof -> Ok None
  | `Truncated -> other "truncated frame header"
  | `Full ->
      let len =
        (Char.code (Bytes.get header 0) lsl 24)
        lor (Char.code (Bytes.get header 1) lsl 16)
        lor (Char.code (Bytes.get header 2) lsl 8)
        lor Char.code (Bytes.get header 3)
      in
      if len < 0 || len > max_frame_bytes then
        other "frame over size bound"
      else
        let payload = Bytes.create len in
        (match read_exact payload 0 len with
         | `Full -> (
             match decode_payload (Bytes.to_string payload) with
             | Ok fields -> Ok (Some fields)
             | Error _ as e -> e)
         | _ -> other "truncated frame payload")

let write_frame fd fields = write_all fd (encode_frame fields)

(* ---- cell codec: N / I<decimal> / T<text> ---- *)

let cell_to_field = function
  | D.Null -> "N"
  | D.Int i -> "I" ^ Int64.to_string i
  | D.Text s -> "T" ^ s

let cell_of_field f =
  if f = "N" then Ok D.Null
  else if String.length f > 1 && f.[0] = 'I' then
    match Int64.of_string_opt (String.sub f 1 (String.length f - 1)) with
    | Some i -> Ok (D.Int i)
    | None -> other ("bad int cell: " ^ f)
  else if String.length f >= 1 && f.[0] = 'T' then
    Ok (D.Text (String.sub f 1 (String.length f - 1)))
  else other ("bad cell field: " ^ f)

let cells_of_fields fields =
  let rec go acc = function
    | [] -> Ok (List.rev acc)
    | f :: rest -> (
        match cell_of_field f with
        | Ok c -> go (c :: acc) rest
        | Error _ as e -> e)
  in
  go [] fields

(* ---- server state ---- *)

type server = {
  db_path : string;
  mutable db : D.db;
  mutable dirty : bool;
}

let now_ms () = Int64.of_float (Unix.gettimeofday () *. 1000.0)

let reload srv =
  if Sys.file_exists srv.db_path then
    match D.load_classified srv.db_path with
    | Ok db ->
        srv.db <- db;
        srv.dirty <- false;
        Ok ()
    | Error _ as e -> e
  else begin
    srv.db <- D.open_db ();
    ignore (D.kv_init srv.db);
    srv.dirty <- false;
    Ok ()
  end

(* Save-before-ack for writes; on save failure reload the
   last acked state so memory never diverges from disk. *)
let commit srv =
  match D.save_classified srv.db srv.db_path with
  | Ok () ->
      srv.dirty <- false;
      Ok ()
  | Error _ as e ->
      ignore (reload srv);
      e

let write_op srv result =
  match result with
  | Error _ as e ->
      (* a refused write may have touched memory before
         refusing (shape checks run first in Duck_db, but
         do not rely on it): resync to the acked state *)
      if srv.dirty then ignore (reload srv);
      e
  | Ok payload -> (
      match commit srv with
      | Ok () -> Ok payload
      | Error _ as e -> e)

(* One generic-layer op against the in-memory db.
   Returns payload fields; writes only mark [dirty] --
   the caller decides when to save (single op: now;
   batch: once at frame end). *)
let apply_op srv op args =
  let db = srv.db in
  match (op, args) with
  | "ping", [] -> Ok [ "pong" ]
  | "kv_get", [ key ] -> (
      match D.kv_get_classified db key with
      | Ok (Some v) -> Ok [ "1"; v ]
      | Ok None -> Ok [ "0" ]
      | Error _ as e -> e)
  | "kv_set", [ key; value ] ->
      srv.dirty <- true;
      Result.map
        (fun () -> [])
        (D.kv_set_classified db ~now_ms:(now_ms ()) key value)
  | "kv_set", [ key; value; now ] -> (
      match Int64.of_string_opt now with
      | None -> other ("bad now_ms: " ^ now)
      | Some now_ms ->
          srv.dirty <- true;
          Result.map (fun () -> [])
            (D.kv_set_classified db ~now_ms key value))
  | "kv_delete", [ key ] ->
      srv.dirty <- true;
      Result.map (fun n -> [ string_of_int n ]) (D.kv_delete_classified db key)
  | "create_table", name :: columns ->
      srv.dirty <- true;
      Result.map (fun () -> [])
        (D.create_table_classified db name columns)
  | "row_put", table :: cells -> (
      match cells_of_fields cells with
      | Error _ as e -> e
      | Ok cells ->
          srv.dirty <- true;
          Result.map (fun () -> [])
            (D.insert_classified db table cells))
  | "row_list", [ table ] -> (
      match D.select_all_classified db table with
      | Error _ as e -> e
      | Ok rows ->
          let ncols =
            match rows with [] -> 0 | r :: _ -> List.length r
          in
          Ok
            (string_of_int (List.length rows)
             :: string_of_int ncols
             :: List.concat_map (List.map cell_to_field) rows))
  | "row_delete", [ table; key_column; key ] -> (
      match cell_of_field key with
      | Error _ as e -> e
      | Ok key ->
          srv.dirty <- true;
          Result.map (fun n -> [ string_of_int n ])
            (D.delete_by_key_classified db table key_column key))
  | "stats", [] ->
      let tables = D.table_names db in
      Ok
        (string_of_int (List.length tables)
         :: List.concat_map
              (fun name ->
                [ name;
                  string_of_int (D.table_row_count db name) ])
              tables)
  | _ -> other ("unknown op or wrong arguments: " ^ op)

let batchable = function
  | "kv_get" | "kv_set" | "kv_delete" | "create_table" | "row_put"
  | "row_list" | "row_delete" | "stats" | "ping" ->
      true
  | _ -> false

(* [batch n (op argc args...)...] -> [n (len payload...)...].
   Atomic: sub-ops run in memory, one save at the end;
   any failure reloads the last acked state and the file
   is byte-identical to before the frame. *)
let apply_batch srv args =
  let parse_int s =
    match int_of_string_opt s with
    | Some n when n >= 0 -> Ok n
    | _ -> other ("bad batch count: " ^ s)
  in
  let rec take n acc rest =
    if n = 0 then Ok (List.rev acc, rest)
    else
      match rest with
      | [] -> other "truncated batch frame"
      | x :: rest -> take (n - 1) (x :: acc) rest
  in
  let rec parse acc rest =
    match rest with
    | [] -> Ok (List.rev acc)
    | op :: argc_s :: rest -> (
        match parse_int argc_s with
        | Error _ as e -> e
        | Ok argc -> (
            match take argc [] rest with
            | Error _ as e -> e
            | Ok (op_args, rest) -> parse ((op, op_args) :: acc) rest))
    | _ -> other "truncated batch frame"
  in
  match args with
  | [] -> other "empty batch frame"
  | n_s :: rest -> (
      match parse_int n_s with
      | Error _ as e -> e
      | Ok n -> (
          match parse [] rest with
          | Error _ as e -> e
          | Ok ops ->
              if List.length ops <> n then
                other "batch count mismatch"
              else if
                List.exists (fun (op, _) -> not (batchable op)) ops
              then
                other
                  "batch sub-op not allowed (lifecycle/batch)"
              else
                let rec run acc = function
                  | [] -> Ok (List.rev acc)
                  | (op, op_args) :: rest -> (
                      match apply_op srv op op_args with
                      | Ok payload -> run (payload :: acc) rest
                      | Error _ as e -> e)
                in
                (match run [] ops with
                 | Error _ as e ->
                     ignore (reload srv);
                     e
                 | Ok payloads ->
                     let body =
                       string_of_int n
                       :: List.concat_map
                            (fun p ->
                              string_of_int (List.length p) :: p)
                            payloads
                     in
                     if srv.dirty then write_op srv (Ok body)
                     else Ok body)))

(* ---- single-instance lock (busy semantics) ---- *)

(* In-process registry plus an advisory lockf on
   [<db>.serve.lock] for cross-process exclusion; the
   lock file is never deleted (deleting it would split
   the lock domain, sqlite -wal/-shm precedent). *)
let registry_mutex = Mutex.create ()
let registry : (string, unit) Hashtbl.t = Hashtbl.create 4

let try_acquire db_path =
  Mutex.lock registry_mutex;
  let held = Hashtbl.mem registry db_path in
  if not held then Hashtbl.add registry db_path ();
  Mutex.unlock registry_mutex;
  if held then None
  else
    let lock_path = db_path ^ ".serve.lock" in
    match
      Unix.openfile lock_path [ Unix.O_CREAT; Unix.O_RDWR ] 0o644
    with
    | exception Unix.Unix_error (_, _, _) ->
        Mutex.lock registry_mutex;
        Hashtbl.remove registry db_path;
        Mutex.unlock registry_mutex;
        None
    | fd -> (
        match Unix.lockf fd Unix.F_TLOCK 0 with
        | () -> Some fd
        | exception Unix.Unix_error _ ->
            Unix.close fd;
            Mutex.lock registry_mutex;
            Hashtbl.remove registry db_path;
            Mutex.unlock registry_mutex;
            None)

let release db_path fd =
  (try Unix.lockf fd Unix.F_ULOCK 0 with Unix.Unix_error _ -> ());
  Unix.close fd;
  Mutex.lock registry_mutex;
  Hashtbl.remove registry db_path;
  Mutex.unlock registry_mutex

let acquire ~db_path ~busy_timeout_ms =
  let deadline =
    Unix.gettimeofday ()
    +. (float_of_int (max 0 busy_timeout_ms) /. 1000.0)
  in
  let rec go () =
    match try_acquire db_path with
    | Some fd -> Ok fd
    | None ->
        if Unix.gettimeofday () >= deadline then
          err D.Lock_timeout "database is locked"
        else begin
          Unix.sleepf 0.005;
          go ()
        end
  in
  go ()

(* ---- connection handling ---- *)

let handle_client srv fd =
  let greeted = ref false in
  let rec loop () =
    match read_frame fd with
    | Error e ->
        write_frame fd
          [ "0"; "err"; D.error_kind_to_string e.kind; e.message ]
    | Ok None -> ()
    | Ok (Some fields) -> (
        match fields with
        | id :: op :: args ->
            let reply, keep =
              if not !greeted then
                if op = "hello" then
                  match args with
                  | [ v ] when int_of_string_opt v = Some proto_version ->
                      greeted := true;
                      (Ok [ "duck-daemon/1"; "proto=1" ], true)
                  | _ ->
                      ( err D.Unsupported_file
                          "unsupported protocol version (want 1)",
                        true )
                else
                  ( err D.Unsupported_file
                      "hello required before other ops",
                    true )
              else if op = "hello" then
                (other "already greeted", true)
              else if op = "close" && args = [] then (Ok [], false)
              else if op = "batch" then (apply_batch srv args, true)
              else if batchable op then
                let result = apply_op srv op args in
                let result =
                  if srv.dirty then write_op srv result else result
                in
                (result, true)
              else (other ("unknown op: " ^ op), true)
            in
            (match reply with
             | Ok payload -> write_frame fd (id :: "ok" :: payload)
             | Error e ->
                 write_frame fd
                   [ id; "err"; D.error_kind_to_string e.kind;
                     e.message ]);
            if keep then loop ()
        | _ ->
            write_frame fd
              [ "0"; "err"; "other"; "malformed request frame" ];
            loop ())
  in
  loop ()

let serve ~db_path ~socket_path ~busy_timeout_ms ~max_clients () =
  match acquire ~db_path ~busy_timeout_ms with
  | Error _ as e -> e
  | Ok lock_fd ->
      Fun.protect
        ~finally:(fun () -> release db_path lock_fd)
        (fun () ->
          let srv = { db_path; db = D.open_db (); dirty = false } in
          match reload srv with
          | Error _ as e -> e
          | Ok () -> (
              if Sys.file_exists socket_path then
                Unix.unlink socket_path;
              let listen_fd =
                Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0
              in
              Fun.protect
                ~finally:(fun () ->
                  Unix.close listen_fd;
                  if Sys.file_exists socket_path then
                    Unix.unlink socket_path)
                (fun () ->
                  Unix.bind listen_fd (Unix.ADDR_UNIX socket_path);
                  Unix.listen listen_fd 4;
                  let rec accept_loop remaining =
                    if remaining = 0 then Ok ()
                    else
                      let client_fd, _ = Unix.accept listen_fd in
                      Fun.protect
                        ~finally:(fun () -> Unix.close client_fd)
                        (fun () -> handle_client srv client_fd);
                      accept_loop (remaining - 1)
                  in
                  accept_loop max_clients)))

(* ---- thin client (ococ side seed) ---- *)

type client = { fd : Unix.file_descr; mutable next_id : int }

let connect socket_path =
  let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Unix.connect fd (Unix.ADDR_UNIX socket_path);
  { fd; next_id = 1 }

let kind_of_string = function
  | "corrupt" -> D.Corrupt_file
  | "incomplete-tail" -> D.Incomplete_tail
  | "lock-timeout" -> D.Lock_timeout
  | "io" -> D.Io_error
  | "unsupported" -> D.Unsupported_file
  | _ -> D.Other_error

let call client op args =
  let id = string_of_int client.next_id in
  client.next_id <- client.next_id + 1;
  write_frame client.fd (id :: op :: args);
  match read_frame client.fd with
  | Error _ as e -> e
  | Ok None -> err D.Io_error "daemon closed connection"
  | Ok (Some (rid :: "ok" :: payload)) when rid = id -> Ok payload
  | Ok (Some (rid :: "err" :: kind :: message :: _)) when rid = id ->
      err (kind_of_string kind) message
  | Ok (Some _) -> other "malformed response frame"

let close_client client = Unix.close client.fd
