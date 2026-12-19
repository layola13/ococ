(* KV service (core/src/kv.ts + kv/lease.ts): JSON values in the kv
   table, invalid JSON is a miss, prefix scans page in key order. *)

type entry = { key : string; value : Json.t }
type scan_result = { entries : entry list; next : string option }

let prefix_end prefix =
  (* code points of prefix *)
  let points = ref [] in
  let i = ref 0 in
  let n = String.length prefix in
  while !i < n do
    let b = Char.code prefix.[!i] in
    let len, cp =
      if b < 0x80 then (1, b)
      else if b < 0xe0 then
        (2, ((b land 0x1f) lsl 6) lor (Char.code prefix.[!i + 1] land 0x3f))
      else if b < 0xf0 then
        ( 3,
          ((b land 0x0f) lsl 12)
          lor ((Char.code prefix.[!i + 1] land 0x3f) lsl 6)
          lor (Char.code prefix.[!i + 2] land 0x3f) )
      else
        ( 4,
          ((b land 0x07) lsl 18)
          lor ((Char.code prefix.[!i + 1] land 0x3f) lsl 12)
          lor ((Char.code prefix.[!i + 2] land 0x3f) lsl 6)
          lor (Char.code prefix.[!i + 3] land 0x3f) )
    in
    points := (!i, len, cp) :: !points;
    i := !i + len
  done;
  let points = List.rev !points in
  let rec find_last = function
    | [] -> None
    | (pos, _len, cp) :: rest ->
        if cp < 0x10ffff then
          match find_last rest with Some _ as later -> later | None -> Some (pos, cp)
        else find_last rest
  in
  match find_last points with
  | None -> None
  | Some (pos, cp) ->
      let buf = Buffer.create 8 in
      Buffer.add_substring buf prefix 0 pos;
      let cp = cp + 1 in
      if cp < 0x80 then Buffer.add_char buf (Char.chr cp)
      else if cp < 0x800 then (
        Buffer.add_char buf (Char.chr (0xc0 lor (cp lsr 6)));
        Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3f))))
      else if cp < 0x10000 then (
        Buffer.add_char buf (Char.chr (0xe0 lor (cp lsr 12)));
        Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
        Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3f))))
      else (
        Buffer.add_char buf (Char.chr (0xf0 lor (cp lsr 18)));
        Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 12) land 0x3f)));
        Buffer.add_char buf (Char.chr (0x80 lor ((cp lsr 6) land 0x3f)));
        Buffer.add_char buf (Char.chr (0x80 lor (cp land 0x3f))));
      Some (Buffer.contents buf)

(* ---- Duck backend (duck-db branch, phase 3) ----

   Opt-in trial backend (API-level experiment, not a merge-ready
   replacement): with the startup parameter [--db duck] (or
   OPENCODE_KV_BACKEND=duck), the Kv get/set/remove/scan and
   Leader_lease operations below run on Duck_db instead of the
   sqlite kv table, so every existing caller (cli, server_gap,
   mcp_wiring, tool_namespace_wire, video_generation, ...) exercises
   the duck engine unchanged.  [--db sqlite] forces the sqlite
   path; without either, the sqlite path is taken exactly as
   before and default behaviour does not change.  Only kv moves:
   every other table stays in opencode.db, and the duck file is
   our own format, not readable by sqlite (same-library
   inter-read is a known unmet gate; see docs/DUCK-DB.md).

   The duck file defaults to [<db path>.duck] next to opencode.db
   (OPENCODE_KV_DUCK_PATH overrides); a [:memory:] store gets an
   in-memory duck db.  Mutations persist by atomic whole-file save
   (Duck_db.save).  A corrupt existing duck file is never silently
   emptied or overwritten: the state is marked broken, reads miss,
   writes are dropped, and the reason goes to stderr once.
   File-backed operations hold an advisory lock on [<file>.lock]
   and reload the file under it, so Leader_lease claim keeps its
   atomic upsert semantics across duck processes (not across a
   sqlite process and a duck process: they hold different kv
   stores).  Duck_db bounds apply (4096 keys, 64 KiB values;
   over-bound sets are dropped with a stderr note). *)

type backend = Sqlite | Duck

let backend_override : backend option ref = ref None

let set_backend backend = backend_override := backend

(* Extract the global startup parameter [--db duck|sqlite] (also
   [--db=duck]) from [args], stopping at [--].  Returns the
   remaining args and the requested backend, if any; the last
   occurrence wins.  Cli.run applies this before dispatch, so
   [--db duck serve] and [serve --db duck] both work. *)
let extract_db_arg args =
  let rec loop acc backend = function
    | [] -> Ok (List.rev acc, backend)
    | "--" :: rest -> Ok (List.rev acc @ ("--" :: rest), backend)
    | "--db" :: value :: rest -> (
        match value with
        | "duck" -> loop acc (Some Duck) rest
        | "sqlite" -> loop acc (Some Sqlite) rest
        | _ ->
            Error
              (Printf.sprintf
                 "Invalid value for flag --db: %S. Expected: duck | \
                  sqlite"
                 value))
    | [ "--db" ] ->
        Error "Missing value for flag --db. Expected: duck | sqlite"
    | arg :: rest
      when String.length arg > 5 && String.sub arg 0 5 = "--db=" -> (
        match String.sub arg 5 (String.length arg - 5) with
        | "duck" -> loop acc (Some Duck) rest
        | "sqlite" -> loop acc (Some Sqlite) rest
        | value ->
            Error
              (Printf.sprintf
                 "Invalid value for flag --db: %S. Expected: duck | \
                  sqlite"
                 value))
    | arg :: rest -> loop (arg :: acc) backend rest
  in
  loop [] None args

let duck_enabled () =
  match !backend_override with
  | Some Duck -> true
  | Some Sqlite -> false
  | None -> (
      match Sys.getenv_opt "OPENCODE_KV_BACKEND" with
      | Some "duck" -> true
      | _ -> false)

type duck_state = {
  mutable duck : Duck_db.db;
  file : string option;
  mutex : Mutex.t;
  mutable broken : string option;
}

let duck_file_of db =
  match Sys.getenv_opt "OPENCODE_KV_DUCK_PATH" with
  | Some path when path <> "" -> Some path
  | _ ->
      if db.Sqlite_store.path = ":memory:" || db.Sqlite_store.path = ""
      then None
      else Some (db.Sqlite_store.path ^ ".duck")

let duck_make_state file =
  let loaded =
    match file with
    | None ->
        let duck = Duck_db.open_db () in
        Result.map (fun () -> duck) (Duck_db.kv_init duck)
    | Some path ->
        Result.bind (Duck_db.open_file path) (fun duck ->
            Result.map (fun () -> duck) (Duck_db.kv_init duck))
  in
  match loaded with
  | Ok duck -> { duck; file; mutex = Mutex.create (); broken = None }
  | Error msg ->
      Printf.eprintf
        "kv duck backend: %s; kv reads will miss and writes are \
         dropped (file left untouched)\n\
         %!"
        msg;
      {
        duck = Duck_db.open_db ();
        file;
        mutex = Mutex.create ();
        broken = Some msg;
      }

(* One state per duck file (shared by every store on that file in
   this process); [:memory:] stores each get their own. *)
let duck_file_states : (string * duck_state) list ref = ref []
let duck_memory_states : (Sqlite_store.t * duck_state) list ref = ref []
let duck_states_mutex = Mutex.create ()

let duck_state_of db =
  Mutex.lock duck_states_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock duck_states_mutex)
    (fun () ->
      match duck_file_of db with
      | Some path -> (
          match List.assoc_opt path !duck_file_states with
          | Some state -> state
          | None ->
              let state = duck_make_state (Some path) in
              duck_file_states := (path, state) :: !duck_file_states;
              state)
      | None -> (
          match
            List.find_opt (fun (store, _) -> store == db)
              !duck_memory_states
          with
          | Some (_, state) -> state
          | None ->
              let state = duck_make_state None in
              duck_memory_states := (db, state) :: !duck_memory_states;
              state))

let duck_persist state =
  match (state.file, state.broken) with
  | Some path, None -> (
      match Duck_db.save state.duck path with
      | Ok () -> ()
      | Error msg ->
          Printf.eprintf "kv duck backend: persist failed: %s\n%!" msg)
  | _ -> ()

let duck_reload state =
  match state.file with
  | Some path when state.broken = None -> (
      match
        Result.bind (Duck_db.open_file path) (fun duck ->
            Result.map (fun () -> duck) (Duck_db.kv_init duck))
      with
      | Ok duck -> state.duck <- duck
      | Error msg ->
          Printf.eprintf
            "kv duck backend: %s; kv reads will miss and writes are \
             dropped (file left untouched)\n\
             %!"
            msg;
          state.broken <- Some msg)
  | _ -> ()

(* File-backed: hold the advisory lock and reload under it, so a
   read-modify-write (Leader_lease claim above all) is atomic
   across duck processes and never clobbers another process's
   committed kv rows with a stale whole-file save. *)
let with_duck db f =
  let state = duck_state_of db in
  Mutex.lock state.mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock state.mutex)
    (fun () ->
      match state.file with
      | None -> f state
      | Some path -> (
          let lock_path = path ^ ".lock" in
          match
            try
              Ok
                (Unix.openfile lock_path
                   [ Unix.O_CREAT; Unix.O_RDWR ] 0o600)
            with Unix.Unix_error (e, _, _) -> Error e
          with
          | Error e ->
              Printf.eprintf "kv duck backend: lock %s failed: %s\n%!"
                lock_path (Unix.error_message e);
              f state
          | Ok fd ->
              Fun.protect
                ~finally:(fun () ->
                  (try Unix.lockf fd Unix.F_ULOCK 0
                   with Unix.Unix_error _ -> ());
                  Unix.close fd)
                (fun () ->
                  (try Unix.lockf fd Unix.F_LOCK 0
                   with Unix.Unix_error (e, _, _) ->
                     Printf.eprintf
                       "kv duck backend: lockf %s failed: %s\n%!"
                       lock_path (Unix.error_message e));
                  duck_reload state;
                  f state)))

let get db ?on_invalid key =
  if duck_enabled () then
    with_duck db (fun state ->
        if state.broken <> None then None
        else
          match Duck_db.kv_get state.duck key with
          | Some raw -> (
              match Json.parse raw with
              | Ok value -> Some value
              | Error _ -> on_invalid)
          | None -> None)
  else
  match
    Sqlite_store.query_one db [ "value" ]
      ("FROM kv WHERE key = " ^ Sqlite_store.sql_text key)
  with
  | Ok (Some [ Some raw ]) -> (
      match Json.parse raw with
      | Ok value -> Some value
      | Error _ -> on_invalid)
  | _ -> None

let set db key value =
  if duck_enabled () then
    with_duck db (fun state ->
        if state.broken = None then
          match
            Duck_db.kv_set state.duck ~now_ms:(Sqlite_store.now_ms ())
              key (Json.to_string value)
          with
          | Ok () -> duck_persist state
          | Error msg ->
              Printf.eprintf "kv duck backend: set %S dropped: %s\n%!"
                key msg)
  else
  let now = Sqlite_store.now_ms () in
  ignore
    (Sqlite_store.exec db
       ("INSERT INTO kv (key, value, time_created, time_updated) VALUES ("
       ^ String.concat ", "
           [
             Sqlite_store.sql_text key;
             Sqlite_store.sql_text (Json.to_string value);
             Int64.to_string now;
             Int64.to_string now;
           ]
       ^ ") ON CONFLICT(key) DO UPDATE SET value = excluded.value, \
          time_updated = excluded.time_updated;"))

let remove db key =
  if duck_enabled () then
    with_duck db (fun state ->
        if state.broken = None then
          match Duck_db.kv_delete state.duck key with
          | Ok _ -> duck_persist state
          | Error msg ->
              Printf.eprintf "kv duck backend: remove %S dropped: %s\n%!"
                key msg)
  else
    ignore
      (Sqlite_store.exec db
         ("DELETE FROM kv WHERE key = " ^ Sqlite_store.sql_text key ^ ";"))

let scan db ~prefix ?after ?limit () =
  let limit =
    match limit with
    | Some f when Float.is_nan f -> 100
    | Some f -> min (max (int_of_float (Float.floor f)) 1) 1000
    | None -> 100
  in
  (* rows: (key, raw value) in key order, at most limit + 1 of them;
     both backends feed the same paging below *)
  let rows =
    if duck_enabled () then
      with_duck db (fun state ->
          if state.broken <> None then []
          else
            let end_ = prefix_end prefix in
            Duck_db.kv_scan_prefix state.duck ""
            |> List.filter (fun (key, _) ->
                   (prefix = "" || key >= prefix)
                   && (match end_ with
                       | Some end_ -> key < end_
                       | None -> true)
                   && match after with
                      | Some after -> key > after
                      | None -> true)
            |> List.filteri (fun i _ -> i < limit + 1))
    else
      let conditions = ref [] in
      if prefix <> "" then
        conditions :=
          ("key >= " ^ Sqlite_store.sql_text prefix) :: !conditions;
      (match prefix_end prefix with
      | Some end_ ->
          conditions :=
            ("key < " ^ Sqlite_store.sql_text end_) :: !conditions
      | None -> ());
      (match after with
      | Some after ->
          conditions :=
            ("key > " ^ Sqlite_store.sql_text after) :: !conditions
      | None -> ());
      let where =
        match !conditions with
        | [] -> ""
        | cs -> "WHERE " ^ String.concat " AND " (List.rev cs) ^ " "
      in
      match
        Sqlite_store.query db [ "key"; "value" ]
          ("FROM kv " ^ where ^ "ORDER BY key ASC LIMIT "
          ^ string_of_int (limit + 1))
      with
      | Ok rows ->
          List.filter_map
            (function
              | [ Some key; Some raw ] -> Some (key, raw)
              | [ Some key; None ] -> Some (key, "")
              | _ -> None)
            rows
      | Error _ -> []
  in
  let page = List.filteri (fun i _ -> i < limit) rows in
  let entries =
    List.filter_map
      (fun (key, raw) ->
        match Json.parse raw with
        | Ok value -> Some { key; value }
        | Error _ -> None)
      page
  in
  if List.length rows <= limit then { entries; next = None }
  else
    let next =
      match (if limit < 1 then None else List.nth_opt page (limit - 1)) with
      | Some (key, _) -> Some key
      | None -> None
    in
    { entries; next }

let scan_all db ?limit prefix =
  let rec loop after acc =
    let page = scan db ~prefix ?after ?limit () in
    let acc = acc @ page.entries in
    match page.next with None -> acc | Some next -> loop (Some next) acc
  in
  loop None []

module Leader_lease = struct
  type t = { db : Sqlite_store.t; key : string; owner : string; ttl : int }

  let make db ~key ~owner ~ttl = { db; key; owner; ttl }

  let lease_owner raw =
    match Json.parse raw with
    | Ok (Json.Object fields) -> (
        match List.assoc_opt "owner" fields with
        | Some (Json.String owner) -> Some owner
        | _ -> None)
    | _ -> None

  let claim lease now =
    let value =
      Json.to_string
        (Json.Object
           [
             ("owner", Json.String lease.owner);
             ("until", Json.Number (string_of_int (now + lease.ttl)));
           ])
    in
    if duck_enabled () then
      with_duck lease.db (fun state ->
          if state.broken <> None then false
          else
            (* same condition as the sqlite upsert below: fresh key,
               same owner, or expired; invalid JSON never claims.
               Atomic across duck processes via with_duck's file
               lock + reload; a sqlite process holds a different
               kv store and is not coordinated. *)
            let allowed =
              match Duck_db.kv_get state.duck lease.key with
              | None -> true
              | Some raw -> (
                  match Json.parse raw with
                  | Ok (Json.Object fields) ->
                      lease_owner raw = Some lease.owner
                      ||
                      (match List.assoc_opt "until" fields with
                       | Some (Json.Number until) -> (
                           match int_of_string_opt until with
                           | Some until -> until <= now
                           | None -> false)
                       | _ -> false)
                  | _ -> false)
            in
            if not allowed then false
            else
              match
                Duck_db.kv_set state.duck
                  ~now_ms:(Int64.of_int now) lease.key value
              with
              | Ok () ->
                  duck_persist state;
                  true
              | Error msg ->
                  Printf.eprintf
                    "kv duck backend: lease claim dropped: %s\n%!" msg;
                  false)
    else
    match
      Sqlite_store.exec lease.db
        ("INSERT INTO kv (key, value, time_created, time_updated) VALUES ("
        ^ String.concat ", "
            [
              Sqlite_store.sql_text lease.key;
              Sqlite_store.sql_text value;
              string_of_int now;
              string_of_int now;
            ]
        ^ ") ON CONFLICT(key) DO UPDATE SET value = excluded.value, \
           time_updated = excluded.time_updated WHERE \
           json_extract(kv.value, '$.owner') = "
        ^ Sqlite_store.sql_text lease.owner
        ^ " OR json_extract(kv.value, '$.until') <= " ^ string_of_int now
        ^ " RETURNING key;")
    with
    | Ok lines -> List.exists (fun line -> String.trim line <> "") lines
    | Error _ -> false

  let release lease =
    if duck_enabled () then
      with_duck lease.db (fun state ->
          if state.broken = None then
            match Duck_db.kv_get state.duck lease.key with
            | Some raw when lease_owner raw = Some lease.owner -> (
                match Duck_db.kv_delete state.duck lease.key with
                | Ok _ -> duck_persist state
                | Error _ -> ())
            | _ -> ())
    else
      ignore
        (Sqlite_store.exec lease.db
           ("DELETE FROM kv WHERE key = "
           ^ Sqlite_store.sql_text lease.key
           ^ " AND json_extract(value, '$.owner') = "
           ^ Sqlite_store.sql_text lease.owner ^ ";"))
end
