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

(* ---- Duck backend (duck-db branch, phases 3-4) ----

   Shared state, --db extraction and locking live in
   Duck_backend (kv, machine and account_state share one duck
   file); see that module and docs/DUCK-DB.md for the trial
   boundaries.  Duck_db bounds apply (4096 keys, 64 KiB values;
   over-bound sets are dropped with a stderr note).
   Phase 107: every duck call below goes through the
   classified twins (phases 87/95), never the plain
   swallowing forms -- a corrupt kv segment must not read
   as a miss that Leader_lease.claim steals, nor let
   Kv.set blind-insert a duplicate key row.  Read shapes
   (option/list) are kept, failures log to stderr;
   write shapes (dropped + stderr note, verbatim
   message) are kept. *)

type backend = Duck_backend.backend = Duck

let set_backend = Duck_backend.set_backend
let extract_db_arg = Duck_backend.extract_db_arg

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "kv" db.Sqlite_store.path
    db.Sqlite_store.duck_token f
let duck_persist state = Duck_backend.persist "kv" state

(* ---- Phase 182: thin-client routing over the daemon ----

   [OPENCODE_DUCK_DAEMON=<socket>] routes this whole
   module (get/set/set_many/remove/remove_many/scan/
   Leader_lease) through the phase-178 frame protocol
   to a [ococ duck serve] daemon; unset or empty keeps
   the embedded path above, byte for byte.  The env is
   read per call (phase-37 precedent), so a process can
   be reconfigured without restart.  One connection is
   cached per (socket, expected duck file) and
   serialised behind a mutex -- concurrent Kv callers
   share it safely; an IO failure drops the cache so
   the next call reconnects (daemon restart recovery).
   On connect the daemon must [identify] as serving
   this store's duck file: a socket serving a different
   database is refused, never written to.  A set but
   unreachable/refusing daemon is an explicit stderr
   error with the embedded shapes kept (get miss,
   write dropped, lease refused) and NO silent
   fallback to the embedded file -- falling back would
   split kv across two writers while the daemon holds
   its in-memory state.  Classified errors from the
   daemon pass through with kind and message intact.
   Other families (session, credential, ...) still call
   Duck_db embedded in this phase; do not run them
   against the same file while a daemon serves it. *)

let daemon_socket () =
  match Sys.getenv_opt "OPENCODE_DUCK_DAEMON" with
  | Some sock when sock <> "" -> Some sock
  | _ -> None

let daemon_mutex = Mutex.create ()

let daemon_conn :
    (string * string option * Duck_serve.client) option ref =
  ref None

let daemon_drop_locked () =
  match !daemon_conn with
  | None -> ()
  | Some (_, _, client) ->
      daemon_conn := None;
      (try Duck_serve.close_client client
       with Unix.Unix_error _ -> ())

let daemon_disconnect () =
  Mutex.lock daemon_mutex;
  daemon_drop_locked ();
  Mutex.unlock daemon_mutex

let daemon_canon path =
  let dir = Filename.dirname path in
  let base = Filename.basename path in
  match Unix.realpath dir with
  | real -> Filename.concat real base
  | exception Unix.Unix_error _ -> path

let daemon_connect sock expected =
  let io_error msg =
    Error (Duck_db.classified Duck_db.Io_error msg)
  in
  try
    let client = Duck_serve.connect sock in
    match Duck_serve.call client "hello" [ "1" ] with
    | Error _ as e ->
        (try Duck_serve.close_client client
         with Unix.Unix_error _ -> ());
        e
    | Ok _ -> (
        match (expected, Duck_serve.call client "identify" []) with
        | None, _ -> Ok client
        | Some want, Ok [ served ] ->
            if daemon_canon served = daemon_canon want then
              Ok client
            else begin
              (try Duck_serve.close_client client
               with Unix.Unix_error _ -> ());
              Error
                (Duck_db.classified Duck_db.Other_error
                   (Printf.sprintf
                      "daemon at %s serves %s, expected %s; \
                       refusing (no embedded fallback)"
                      sock served want))
            end
        | Some _, Ok _ ->
            (try Duck_serve.close_client client
             with Unix.Unix_error _ -> ());
            io_error
              ("daemon at " ^ sock
             ^ " gave malformed identify reply")
        | Some _, (Error _ as e) ->
            (try Duck_serve.close_client client
             with Unix.Unix_error _ -> ());
            e)
  with
  | Unix.Unix_error (e, _, _) ->
      io_error
        (Printf.sprintf
           "daemon at %s unreachable: %s (no embedded fallback)"
           sock (Unix.error_message e))

let daemon_call (db : Sqlite_store.t) sock op args =
  let expected = Duck_backend.file_of db.Sqlite_store.path in
  Mutex.lock daemon_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock daemon_mutex)
    (fun () ->
      let client =
        match !daemon_conn with
        | Some (s, e, client) when s = sock && e = expected ->
            Ok client
        | _ ->
            daemon_drop_locked ();
            (match daemon_connect sock expected with
             | Ok client ->
                 daemon_conn := Some (sock, expected, client);
                 Ok client
             | Error _ as e -> e)
      in
      match client with
      | Error _ as e -> e
      | Ok client -> (
          match
            try Duck_serve.call client op args
            with Unix.Unix_error (e, _, _) ->
              Error
                (Duck_db.classified Duck_db.Io_error
                   (Printf.sprintf
                      "daemon at %s connection lost: %s (no \
                       embedded fallback)"
                      sock (Unix.error_message e)))
          with
          | Error e when e.Duck_db.kind = Duck_db.Io_error ->
              daemon_drop_locked ();
              Error e
          | result -> result))

let daemon_batch db sock ops =
  let fields =
    string_of_int (List.length ops)
    :: List.concat_map
         (fun (op, args) ->
           op :: string_of_int (List.length args) :: args)
         ops
  in
  daemon_call db sock "batch" fields

let get (db : Sqlite_store.t) ?on_invalid key =
  match daemon_socket () with
  | Some sock -> (
      match daemon_call db sock "kv_get" [ key ] with
      | Ok [ "1"; raw ] -> (
          match Json.parse raw with
          | Ok value -> Some value
          | Error _ -> on_invalid)
      | Ok [ "0" ] -> None
      | Ok _ ->
          Printf.eprintf
            "kv duck daemon: get %S failed: malformed reply\n%!"
            key;
          None
      | Error e ->
          Printf.eprintf "kv duck daemon: get %S failed: %s\n%!"
            key e.Duck_db.message;
          None)
  | None ->
  with_duck db (fun state ->
      if state.broken <> None then None
      else
        match Duck_db.kv_get_classified state.duck key with
        | Ok (Some raw) -> (
            match Json.parse raw with
            | Ok value -> Some value
            | Error _ -> on_invalid)
        | Ok None -> None
        | Error e ->
            Printf.eprintf "kv duck backend: get %S failed: %s\n%!"
              key e.Duck_db.message;
            None)

let set (db : Sqlite_store.t) key value =
  match daemon_socket () with
  | Some sock -> (
      match
        daemon_call db sock "kv_set"
          [ key; Json.to_string value;
            Int64.to_string (Sqlite_store.now_ms ()) ]
      with
      | Ok _ -> ()
      | Error e ->
          Printf.eprintf "kv duck daemon: set %S dropped: %s\n%!"
            key e.Duck_db.message)
  | None ->
  with_duck db (fun state ->
      if state.broken = None then
        match
          Duck_db.kv_set_classified state.duck
            ~now_ms:(Sqlite_store.now_ms ()) key
            (Json.to_string value)
        with
        | Ok () -> duck_persist state
        | Error e ->
            Printf.eprintf "kv duck backend: set %S dropped: %s\n%!"
              key e.Duck_db.message)

(* Phase 49: explicit batch set for callers that already hold
   the whole batch (mcp saved-listing keys, push persist).
   Duck: one lock hold, one [Duck_db.kv_set_many], one persist
   (one journal append + fsync) for the batch; a rejected
   batch applies none of it and is dropped whole with a
   stderr note, like a dropped [set].  Sqlite: one
   BEGIN IMMEDIATE..COMMIT script.  Per-key semantics are
   each backend's [set] applied in list order (duplicate keys
   last-wins); an empty batch is a no-op.  Sequential [set]
   calls keep their per-call durability acknowledgement --
   this entry point exists precisely so batching never has
   to weaken it (phase 48). *)
let set_many (db : Sqlite_store.t) pairs =
  match pairs with
  | [] -> ()
  | _ -> (
      match daemon_socket () with
      | Some sock -> (
          let now = Int64.to_string (Sqlite_store.now_ms ()) in
          match
            daemon_batch db sock
              (List.map
                 (fun (key, value) ->
                   ("kv_set", [ key; Json.to_string value; now ]))
                 pairs)
          with
          | Ok _ -> ()
          | Error e ->
              Printf.eprintf
                "kv duck daemon: set_many of %d dropped: %s\n%!"
                (List.length pairs) e.Duck_db.message)
      | None ->
      with_duck db (fun state ->
          if state.broken = None then
            match
              Duck_db.kv_set_many_classified state.duck
                ~now_ms:(Sqlite_store.now_ms ())
                (List.map
                   (fun (key, value) -> (key, Json.to_string value))
                   pairs)
            with
            | Ok () -> duck_persist state
            | Error e ->
                Printf.eprintf
                  "kv duck backend: set_many of %d dropped: %s\n%!"
                  (List.length pairs) e.Duck_db.message))

let remove (db : Sqlite_store.t) key =
  match daemon_socket () with
  | Some sock -> (
      match daemon_call db sock "kv_delete" [ key ] with
      | Ok _ -> ()
      | Error e ->
          Printf.eprintf
            "kv duck daemon: remove %S dropped: %s\n%!" key
            e.Duck_db.message)
  | None ->
  with_duck db (fun state ->
      if state.broken = None then
        match Duck_db.kv_delete_classified state.duck key with
        | Ok _ -> duck_persist state
        | Error e ->
            Printf.eprintf "kv duck backend: remove %S dropped: %s\n%!"
              key e.Duck_db.message)

(* Phase 50: explicit batch remove, mirror of [set_many]
   (phase 49) for callers holding the whole stale-key list
   (push persist, mcp remove_saved, video tick expiry).
   Duck: one lock hold, one [Duck_db.kv_delete_many], one
   persist; a rejected batch drops whole with a stderr
   note, like a dropped [remove].  Sqlite: one
   BEGIN IMMEDIATE..COMMIT script.  Missing keys no-op,
   duplicates delete once; empty batch no-op.  Sequential
   [remove] calls keep per-call durability (phase 48). *)
let remove_many (db : Sqlite_store.t) keys =
  match keys with
  | [] -> ()
  | _ -> (
      match daemon_socket () with
      | Some sock -> (
          match
            daemon_batch db sock
              (List.map (fun key -> ("kv_delete", [ key ])) keys)
          with
          | Ok _ -> ()
          | Error e ->
              Printf.eprintf
                "kv duck daemon: remove_many of %d dropped: %s\n%!"
                (List.length keys) e.Duck_db.message)
      | None ->
      with_duck db (fun state ->
          if state.broken = None then
            match Duck_db.kv_delete_many_classified state.duck keys with
            | Ok _ -> duck_persist state
            | Error e ->
                Printf.eprintf
                  "kv duck backend: remove_many of %d dropped: %s\n%!"
                  (List.length keys) e.Duck_db.message))

let scan (db : Sqlite_store.t) ~prefix ?after ?limit () =
  let limit =
    match limit with
    | Some f when Float.is_nan f -> 100
    | Some f -> min (max (int_of_float (Float.floor f)) 1) 1000
    | None -> 100
  in
  (* rows: (key, raw value) in key order, at most limit + 1 of them;
     both backends feed the same paging below *)
  let raw_rows =
    match daemon_socket () with
    | Some sock -> (
        match daemon_call db sock "kv_scan" [ prefix ] with
        | Ok (n :: rest) -> (
            match int_of_string_opt n with
            | Some n when List.length rest = 2 * n ->
                let rec pairs acc = function
                  | k :: v :: tl -> pairs ((k, v) :: acc) tl
                  | _ -> List.rev acc
                in
                pairs [] rest
            | _ ->
                Printf.eprintf
                  "kv duck daemon: scan %S failed: malformed \
                   reply\n%!"
                  prefix;
                [])
        | Ok [] ->
            Printf.eprintf
              "kv duck daemon: scan %S failed: malformed reply\n%!"
              prefix;
            []
        | Error e ->
            Printf.eprintf "kv duck daemon: scan %S failed: %s\n%!"
              prefix e.Duck_db.message;
            [])
    | None ->
        with_duck db (fun state ->
            if state.broken <> None then []
            else
              match
                Duck_db.kv_scan_prefix_classified state.duck ""
              with
              | Ok rows -> rows
              | Error e ->
                  Printf.eprintf
                    "kv duck backend: scan %S failed: %s\n%!"
                    prefix e.Duck_db.message;
                  [])
  in
  let rows =
    let end_ = prefix_end prefix in
    raw_rows
          |> List.filter (fun (key, _) ->
                 (prefix = "" || key >= prefix)
                 && (match end_ with
                     | Some end_ -> key < end_
                     | None -> true)
                 && match after with
                    | Some after -> key > after
                    | None -> true)
          |> List.filteri (fun i _ -> i < limit + 1)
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

let scan_all (db : Sqlite_store.t) ?limit prefix =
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
    match daemon_socket () with
    | Some sock -> (
        (* ttl/now pass through in the caller's units, so
           until = now + ttl exactly as embedded *)
        match
          daemon_call lease.db sock "lease_acquire"
            [ lease.key; lease.owner; string_of_int lease.ttl;
              string_of_int now ]
        with
        | Ok [ "1" ] -> true
        | Ok [ "0" ] -> false
        | Ok _ ->
            Printf.eprintf
              "kv duck daemon: lease claim refused: malformed \
               reply\n%!";
            false
        | Error e ->
            Printf.eprintf
              "kv duck daemon: lease claim refused: %s\n%!"
              e.Duck_db.message;
            false)
    | None ->
    let value =
      Json.to_string
        (Json.Object
           [
             ("owner", Json.String lease.owner);
             ("until", Json.Number (string_of_int (now + lease.ttl)));
           ])
    in
    with_duck lease.db (fun state ->
        if state.broken <> None then false
        else
          (* same condition as the sqlite upsert below: fresh key,
             same owner, or expired; invalid JSON never claims.
             Atomic across duck processes via with_duck's file
             lock + reload; a sqlite process holds a different
             kv store and is not coordinated. *)
          let allowed =
            match Duck_db.kv_get_classified state.duck lease.key with
            | Error e ->
                (* unreadable is not "no lease": never steal *)
                Printf.eprintf
                  "kv duck backend: lease claim refused: %s\n%!"
                  e.Duck_db.message;
                false
            | Ok None -> true
            | Ok (Some raw) -> (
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
              Duck_db.kv_set_classified state.duck
                ~now_ms:(Int64.of_int now) lease.key value
            with
            | Ok () ->
                duck_persist state;
                true
            | Error e ->
                Printf.eprintf
                  "kv duck backend: lease claim dropped: %s\n%!"
                  e.Duck_db.message;
                false)

  let release lease =
    match daemon_socket () with
    | Some sock -> (
        match
          daemon_call lease.db sock "lease_release"
            [ lease.key; lease.owner ]
        with
        | Ok _ -> ()
        | Error e ->
            Printf.eprintf
              "kv duck daemon: lease release refused: %s\n%!"
              e.Duck_db.message)
    | None ->
    with_duck lease.db (fun state ->
        if state.broken = None then
          match Duck_db.kv_get_classified state.duck lease.key with
          | Ok (Some raw) when lease_owner raw = Some lease.owner -> (
              match Duck_db.kv_delete_classified state.duck lease.key with
              | Ok _ -> duck_persist state
              | Error e ->
                  Printf.eprintf
                    "kv duck backend: lease release dropped: %s\n%!"
                    e.Duck_db.message)
          | Error e ->
              Printf.eprintf
                "kv duck backend: lease release refused: %s\n%!"
                e.Duck_db.message
          | _ -> ())
end
