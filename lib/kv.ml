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

type backend = Duck_backend.backend = Sqlite | Duck

let set_backend = Duck_backend.set_backend
let extract_db_arg = Duck_backend.extract_db_arg
let duck_enabled = Duck_backend.enabled

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "kv" db.Sqlite_store.path
    db.Sqlite_store.duck_token f
let duck_persist state = Duck_backend.persist "kv" state

let get (db : Sqlite_store.t) ?on_invalid key =
  if duck_enabled () then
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

let set (db : Sqlite_store.t) key value =
  if duck_enabled () then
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
  | _ ->
      if duck_enabled () then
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
                    (List.length pairs) e.Duck_db.message)
      else
        let now = Sqlite_store.now_ms () in
        let insert (key, value) =
          "INSERT INTO kv (key, value, time_created, time_updated) \
           VALUES ("
          ^ String.concat ", "
              [
                Sqlite_store.sql_text key;
                Sqlite_store.sql_text (Json.to_string value);
                Int64.to_string now;
                Int64.to_string now;
              ]
          ^ ") ON CONFLICT(key) DO UPDATE SET value = \
             excluded.value, time_updated = excluded.time_updated;\n"
        in
        ignore
          (Sqlite_store.exec db
             ("BEGIN IMMEDIATE;\n"
             ^ String.concat "" (List.map insert pairs)
             ^ "COMMIT;"))

let remove (db : Sqlite_store.t) key =
  if duck_enabled () then
    with_duck db (fun state ->
        if state.broken = None then
          match Duck_db.kv_delete_classified state.duck key with
          | Ok _ -> duck_persist state
          | Error e ->
              Printf.eprintf "kv duck backend: remove %S dropped: %s\n%!"
                key e.Duck_db.message)
  else
    ignore
      (Sqlite_store.exec db
         ("DELETE FROM kv WHERE key = " ^ Sqlite_store.sql_text key ^ ";"))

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
  | _ ->
      if duck_enabled () then
        with_duck db (fun state ->
            if state.broken = None then
              match Duck_db.kv_delete_many_classified state.duck keys with
              | Ok _ -> duck_persist state
              | Error e ->
                  Printf.eprintf
                    "kv duck backend: remove_many of %d dropped: %s\n%!"
                    (List.length keys) e.Duck_db.message)
      else
        ignore
          (Sqlite_store.exec db
             ("BEGIN IMMEDIATE;\n"
             ^ String.concat ""
                 (List.map
                    (fun key ->
                      "DELETE FROM kv WHERE key = "
                      ^ Sqlite_store.sql_text key ^ ";\n")
                    keys)
             ^ "COMMIT;"))

let scan (db : Sqlite_store.t) ~prefix ?after ?limit () =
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
            (match Duck_db.kv_scan_prefix_classified state.duck "" with
             | Ok rows -> rows
             | Error e ->
                 Printf.eprintf
                   "kv duck backend: scan %S failed: %s\n%!" prefix
                   e.Duck_db.message;
                 [])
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
    else
      ignore
        (Sqlite_store.exec lease.db
           ("DELETE FROM kv WHERE key = "
           ^ Sqlite_store.sql_text lease.key
           ^ " AND json_extract(value, '$.owner') = "
           ^ Sqlite_store.sql_text lease.owner ^ ";"))
end
