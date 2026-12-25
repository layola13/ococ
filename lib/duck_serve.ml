(* Phase 194: keyed read ops row_get / row_get_many
   (see row_get_op) so single-row thin-client reads no
   longer ride whole-table row_list.  Phase 183:
   generic row_replace / row_delete_keys ops
   (see apply_op) for thin-client families whose put /
   composite-key delete cannot ride row_put + row_delete
   (a delete of a parent row cascades to children, so
   delete-then-reinsert is not a replace).  Phase 181:
   transactions + idempotency keys (see
   dispatch); phase 178: daemon serve wiring; phase 180: domain
   ops (lease/claim/FTS, see apply_op); phase 179:
   multi-client concurrency (thread per connection,
   read/write lock over the shared db, simultaneous-
   connection cap with queueing -- see serve). -- [ococ duck serve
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

let encode_fields fields =
  let payload = Buffer.create 256 in
  List.iter
    (fun f ->
      put_u32 payload (String.length f);
      Buffer.add_string payload f)
    fields;
  Buffer.contents payload

let encode_frame fields =
  let payload = encode_fields fields in
  let frame = Buffer.create (String.length payload + 4) in
  put_u32 frame (String.length payload);
  Buffer.add_string frame payload;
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

(* Phase 179 lock discipline.  [srv.db] is mutable
   shared state and [reload] replaces the reference,
   [dirty] is shared: every op that touches the db
   runs under this read/write lock.  Read ops
   (kv_get / row_list / row_get / row_get_many / stats)
   hold the shared lock
   and may enter concurrently; write ops and every
   [batch] frame (even a read-only one, so a batch
   reader never observes a torn pair) hold the
   exclusive lock for apply + save/reload, so batch
   atomicity and save-before-ack are never broken by
   a concurrent op, and [dirty] is always false when
   the exclusive lock is released.  The reply frame
   is written after the lock is released, so a slow
   reader never holds the lock.  Writer preference:
   new readers queue behind a waiting writer, so a
   read stream cannot starve writes.  OCaml 4.14
   systhreads share the runtime lock, so CPU-bound
   sections still interleave rather than run truly
   in parallel; the win is connection IO and lock
   waits overlapping, not multicore speedup. *)
type rwlock = {
  m : Mutex.t;
  c : Condition.t;
  mutable readers : int;
  mutable writer : bool;
  mutable writers_waiting : int;
}

let rw_create () =
  { m = Mutex.create (); c = Condition.create (); readers = 0;
    writer = false; writers_waiting = 0 }

let rw_lock_read rw =
  Mutex.lock rw.m;
  while rw.writer || rw.writers_waiting > 0 do
    Condition.wait rw.c rw.m
  done;
  rw.readers <- rw.readers + 1;
  Mutex.unlock rw.m

let rw_unlock_read rw =
  Mutex.lock rw.m;
  rw.readers <- rw.readers - 1;
  if rw.readers = 0 then Condition.broadcast rw.c;
  Mutex.unlock rw.m

let rw_lock_write rw =
  Mutex.lock rw.m;
  rw.writers_waiting <- rw.writers_waiting + 1;
  while rw.writer || rw.readers > 0 do
    Condition.wait rw.c rw.m
  done;
  rw.writers_waiting <- rw.writers_waiting - 1;
  rw.writer <- true;
  Mutex.unlock rw.m

let rw_unlock_write rw =
  Mutex.lock rw.m;
  rw.writer <- false;
  Condition.broadcast rw.c;
  Mutex.unlock rw.m

let with_read rw f =
  rw_lock_read rw;
  Fun.protect ~finally:(fun () -> rw_unlock_read rw) f

let with_write rw f =
  rw_lock_write rw;
  Fun.protect ~finally:(fun () -> rw_unlock_write rw) f

type server = {
  db_path : string;
  socket_path : string;
  (* Phase 191: [shutdown] op exits the process, so it
     is enabled only for a real daemon process (CLI
     serve / auto-spawned, i.e. install_signal_handlers),
     never for an in-process test server. *)
  allow_shutdown : bool;
  mutable db : D.db;
  mutable dirty : bool;
  rw : rwlock;
  mutable txn_counter : int;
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


(* ---- phase 180 domain ops: lease / claim / FTS ----
   Atomic domain ops that cannot be decomposed into
   row ops by the client (standalone PROTOCOL.md):
   they run inside the server write lock as
   read-modify-writes and save before ack, exactly
   like the generic writes.  [dirty] is set only on
   an actual write, so a refused lease/claim neither
   saves nor poisons a batch. *)

type lease_state = Lease_absent | Lease_invalid | Lease of string * int64

let lease_state db key =
  match D.kv_get_classified db key with
  | Error _ as e -> e
  | Ok None -> Ok Lease_absent
  | Ok (Some raw) -> (
      match Json.parse raw with
      | Ok (Json.Object fields) -> (
          match
            ( List.assoc_opt "owner" fields,
              List.assoc_opt "until" fields )
          with
          | Some (Json.String owner), Some (Json.Number until) -> (
              match Int64.of_string_opt until with
              | Some until -> Ok (Lease (owner, until))
              | None -> Ok Lease_invalid)
          | _ -> Ok Lease_invalid)
      | _ -> Ok Lease_invalid)

let lease_write srv key owner until =
  let value =
    Json.to_string
      (Json.Object
         [ ("owner", Json.String owner);
           ("until", Json.Number (Int64.to_string until)) ])
  in
  srv.dirty <- true;
  Result.map (fun () -> [ "1" ])
    (D.kv_set_classified srv.db ~now_ms:(now_ms ()) key value)

let lease_op srv renew key owner ttl now =
  match lease_state srv.db key with
  | Error _ as e -> e
  | Ok state ->
      let allowed =
        match state with
        | Lease_absent -> not renew
        | Lease_invalid -> false
        | Lease (current, until) ->
            current = owner || ((not renew) && until <= now)
      in
      if allowed then lease_write srv key owner (Int64.add now ttl)
      else Ok [ "0" ]

let claim_init srv =
  if D.table_columns srv.db "event_sequence" <> None then Ok ()
  else
    match D.event_sequence_init srv.db with
    | Ok () ->
        srv.dirty <- true;
        Ok ()
    | Error message -> other message

let bool_field b = [ if b then "1" else "0" ]

(* FTS: registry table [_duck_fts] (name, src_table,
   src_column), FTS5-create analogue.  Search scans
   the source table in the same read snapshot and
   builds tokens on the fly: AND terms, [term*]
   prefix, ["phrase"]; tf-idf shaped score, ties in
   row order.  Honest bound (standalone protocol):
   O(source table) per query, not bm25, ASCII folding
   tokenization (bytes >= 128 stay in-token, so CJK
   runs are one token), no stemming/diacritics.  A
   persistent posting index is a later sub-step. *)
let fts_registry = "_duck_fts"

let fts_defs srv =
  if D.table_columns srv.db fts_registry = None then Ok []
  else
    Result.map
      (List.filter_map (function
        | [ D.Text name; D.Text table; D.Text column ] ->
            Some (name, table, column)
        | _ -> None))
      (D.select_all_classified srv.db fts_registry)

let fts_tokenize text =
  let tokens = ref [] in
  let current = Buffer.create 16 in
  let flush () =
    if Buffer.length current > 0 then begin
      tokens := Buffer.contents current :: !tokens;
      Buffer.clear current
    end
  in
  String.iter
    (fun ch ->
      let code = Char.code ch in
      if code >= 128 then Buffer.add_char current ch
      else if ch >= 'A' && ch <= 'Z' then
        Buffer.add_char current (Char.chr (code + 32))
      else if (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
      then Buffer.add_char current ch
      else flush ())
    text;
  flush ();
  List.rev !tokens

type fts_term = Term of string | Prefix of string | Phrase of string list

let fts_parse_query query =
  let n = String.length query in
  let rec go i acc =
    if i >= n then Ok (List.rev acc)
    else if query.[i] = ' ' || query.[i] = '\t' then go (i + 1) acc
    else if query.[i] = '"' then
      match String.index_from_opt query (i + 1) '"' with
      | None -> other "unterminated fts phrase"
      | Some j -> (
          match
            fts_tokenize (String.sub query (i + 1) (j - i - 1))
          with
          | [] -> other "empty fts phrase"
          | tokens -> go (j + 1) (Phrase tokens :: acc))
    else
      let j =
        let rec scan k =
          if k < n && query.[k] <> ' ' && query.[k] <> '\t' then
            scan (k + 1)
          else k
        in
        scan i
      in
      let word = String.sub query i (j - i) in
      let prefix =
        String.length word > 1 && word.[String.length word - 1] = '*'
      in
      let word =
        if prefix then String.sub word 0 (String.length word - 1)
        else word
      in
      (match fts_tokenize word with
       | [] -> go j acc
       | tokens ->
           let rec add acc = function
             | [ last ] ->
                 (if prefix then Prefix last else Term last) :: acc
             | t :: rest -> add (Term t :: acc) rest
             | [] -> acc
           in
           go j (add acc tokens))
  in
  match go 0 [] with
  | Ok [] -> other "empty fts query"
  | result -> result

let fts_tf term tokens =
  match term with
  | Term t -> List.length (List.filter (fun x -> x = t) tokens)
  | Prefix p ->
      List.length
        (List.filter
           (fun x ->
             String.length x >= String.length p
             && String.sub x 0 (String.length p) = p)
           tokens)
  | Phrase phrase ->
      let plen = List.length phrase in
      let arr = Array.of_list tokens in
      let count = ref 0 in
      for i = 0 to Array.length arr - plen do
        let rec matches k =
          k = plen || (arr.(i + k) = List.nth phrase k && matches (k + 1))
        in
        if matches 0 then incr count
      done;
      !count

let fts_search srv name query limit =
  match fts_defs srv with
  | Error _ as e -> e
  | Ok defs -> (
      match
        List.find_opt (fun (n, _, _) -> n = name) defs
      with
      | None -> other ("unknown fts index: " ^ name)
      | Some (_, table, column) -> (
          match fts_parse_query query with
          | Error _ as e -> e
          | Ok terms -> (
              match D.table_columns srv.db table with
              | None -> other ("no such table: " ^ table)
              | Some columns -> (
                  match
                    let rec find i = function
                      | [] -> None
                      | c :: _ when c = column -> Some i
                      | _ :: rest -> find (i + 1) rest
                    in
                    find 0 columns
                  with
                  | None -> other ("no such column: " ^ column)
                  | Some col_idx -> (
                      match D.select_all_classified srv.db table with
                      | Error _ as e -> e
                      | Ok rows ->
                          let docs =
                            List.map
                              (fun row ->
                                let text =
                                  match List.nth_opt row col_idx with
                                  | Some (D.Text s) -> s
                                  | Some (D.Int i) ->
                                      Int64.to_string i
                                  | _ -> ""
                                in
                                (row, fts_tokenize text))
                              rows
                          in
                          let total = List.length docs in
                          let dfs =
                            List.map
                              (fun term ->
                                List.length
                                  (List.filter
                                     (fun (_, tokens) ->
                                       fts_tf term tokens > 0)
                                     docs))
                              terms
                          in
                          let hits =
                            List.filter_map
                              (fun (row, tokens) ->
                                let tfs =
                                  List.map
                                    (fun term -> fts_tf term tokens)
                                    terms
                                in
                                if List.exists (fun tf -> tf = 0) tfs
                                then None
                                else
                                  let score =
                                    List.fold_left2
                                      (fun acc tf df ->
                                        acc
                                        +. (1.0
                                            +. log (float_of_int tf))
                                           *. log
                                                (1.0
                                                 +. float_of_int total
                                                    /. float_of_int
                                                         (max 1 df)))
                                      0.0 tfs dfs
                                  in
                                  Some (score, row))
                              docs
                          in
                          let hits =
                            List.stable_sort
                              (fun (a, _) (b, _) -> compare b a)
                              hits
                          in
                          let hits =
                            let rec take n acc = function
                              | [] -> List.rev acc
                              | _ when n = 0 -> List.rev acc
                              | x :: rest -> take (n - 1) (x :: acc) rest
                            in
                            take (max 0 limit) [] hits
                          in
                          let ncols = List.length columns in
                          Ok
                            (string_of_int (List.length hits)
                             :: string_of_int ncols
                             :: List.concat_map
                                  (fun (score, row) ->
                                    Printf.sprintf "%.6g" score
                                    :: List.map cell_to_field row)
                                  hits))))))

(* Phase 194 keyed reads.  [row_get table nkeys
   (col cell)...] answers ["0"] when no row matches
   every pair (absent, never a fabricated row) or
   ["1"; ncols; cells...] for the first match in row
   order -- the [List.find_opt] shape thin clients
   used to compute over a whole-table [row_list].
   [row_get_many table nkeys col... ntuples
   (cell... per tuple)] answers [ntuples; ncols; per
   tuple "0" | "1" cells...] in request order,
   duplicates preserved.  The first key column rides
   [lookup_by_classified] (declared-index fetch when
   one exists, scan otherwise -- either way only the
   matching row crosses the wire); remaining pairs
   filter those candidates.  Unknown table/column
   keep the existing [other] messages verbatim. *)
let keyed_columns db table key_cols =
  match D.table_columns db table with
  | None -> other ("no such table: " ^ table)
  | Some columns -> (
      let index_of col =
        let rec go i = function
          | [] -> None
          | c :: _ when c = col -> Some i
          | _ :: cs -> go (i + 1) cs
        in
        go 0 columns
      in
      match List.find_opt (fun c -> index_of c = None) key_cols with
      | Some col -> other ("no such column: " ^ col)
      | None ->
          Ok
            ( List.length columns,
              List.map (fun c -> Option.get (index_of c)) key_cols ))

let keyed_first db table key_cols key_idx cells =
  match (key_cols, cells) with
  | first_col :: _, first_cell :: _ -> (
      match D.lookup_by_classified db table first_col first_cell with
      | Error _ as e -> e
      | Ok rows ->
          Ok
            (List.find_opt
               (fun row ->
                 List.for_all2
                   (fun i cell -> List.nth_opt row i = Some cell)
                   key_idx cells)
               rows))
  | _ -> other "keyed read needs at least one key column"

let row_get_op db table nkeys_s rest =
  match int_of_string_opt nkeys_s with
  | None -> other ("bad row_get nkeys: " ^ nkeys_s)
  | Some nkeys ->
      if nkeys < 1 || List.length rest <> 2 * nkeys then
        other "row_get needs nkeys col/cell pairs"
      else
        let rec pairs acc = function
          | [] -> Ok (List.rev acc)
          | col :: cell :: tl -> (
              match cell_of_field cell with
              | Ok cell -> pairs ((col, cell) :: acc) tl
              | Error _ as e -> e)
          | _ -> other "row_get needs col/cell pairs"
        in
        (match pairs [] rest with
         | Error _ as e -> e
         | Ok pairs -> (
             let key_cols = List.map fst pairs in
             match keyed_columns db table key_cols with
             | Error _ as e -> e
             | Ok (ncols, key_idx) -> (
                 match
                   keyed_first db table key_cols key_idx
                     (List.map snd pairs)
                 with
                 | Error _ as e -> e
                 | Ok None -> Ok [ "0" ]
                 | Ok (Some row) ->
                     Ok
                       ("1" :: string_of_int ncols
                       :: List.map cell_to_field row))))

let row_get_many_op db table nkeys_s rest =
  match int_of_string_opt nkeys_s with
  | None -> other ("bad row_get_many nkeys: " ^ nkeys_s)
  | Some nkeys ->
      if nkeys < 1 || List.length rest < nkeys + 1 then
        other "row_get_many needs nkeys cols then ntuples"
      else
        let rec take n acc = function
          | [] -> (List.rev acc, [])
          | x :: xs ->
              if n = 0 then (List.rev acc, x :: xs)
              else take (n - 1) (x :: acc) xs
        in
        let key_cols, rest = take nkeys [] rest in
        (match rest with
         | [] -> other "row_get_many needs ntuples"
         | ntuples_s :: cell_fields -> (
             match int_of_string_opt ntuples_s with
             | None ->
                 other ("bad row_get_many ntuples: " ^ ntuples_s)
             | Some ntuples ->
                 if
                   ntuples < 0
                   || List.length cell_fields <> ntuples * nkeys
                 then other "row_get_many tuple count mismatch"
                 else
                   match cells_of_fields cell_fields with
                   | Error _ as e -> e
                   | Ok cells -> (
                       match keyed_columns db table key_cols with
                       | Error _ as e -> e
                       | Ok (ncols, key_idx) ->
                           let rec tuples acc cells =
                             if cells = [] then Ok (List.rev acc)
                             else
                               let tuple, rest =
                                 take nkeys [] cells
                               in
                               tuples (tuple :: acc) rest
                           in
                           (match tuples [] cells with
                            | Error _ as e -> e
                            | Ok tuples ->
                                (* With a declared index on the
                                   first key column each tuple
                                   probes it; without one a
                                   per-tuple scan would be
                                   O(tuples * rows), so scan
                                   once and hash by the full
                                   key tuple (first match
                                   wins, as [keyed_first]). *)
                                let found =
                                  match key_cols with
                                  | first_col :: _
                                    when D.find_index db table
                                           first_col
                                         = None -> (
                                      match
                                        D.select_all_classified
                                          db table
                                      with
                                      | Error _ as e -> e
                                      | Ok rows ->
                                          let tbl =
                                            Hashtbl.create 256
                                          in
                                          List.iter
                                            (fun row ->
                                              let key =
                                                encode_fields
                                                  (List.map
                                                     (fun i ->
                                                       match
                                                         List.nth_opt
                                                           row i
                                                       with
                                                       | Some cell ->
                                                           cell_to_field
                                                             cell
                                                       | None ->
                                                           "\x00missing")
                                                     key_idx)
                                              in
                                              if
                                                not
                                                  (Hashtbl.mem tbl
                                                     key)
                                              then
                                                Hashtbl.add tbl key
                                                  row)
                                            rows;
                                          Ok
                                            (List.map
                                               (fun tuple ->
                                                 Hashtbl.find_opt
                                                   tbl
                                                   (encode_fields
                                                      (List.map
                                                         cell_to_field
                                                         tuple)))
                                               tuples))
                                  | _ ->
                                      let rec go acc = function
                                        | [] -> Ok (List.rev acc)
                                        | tuple :: tl -> (
                                            match
                                              keyed_first db table
                                                key_cols key_idx
                                                tuple
                                            with
                                            | Error _ as e -> e
                                            | Ok row ->
                                                go (row :: acc) tl)
                                      in
                                      go [] tuples
                                in
                                (match found with
                                 | Error _ as e -> e
                                 | Ok rows ->
                                     Ok
                                       (string_of_int ntuples
                                        :: string_of_int ncols
                                        :: List.concat_map
                                             (function
                                               | None -> [ "0" ]
                                               | Some row ->
                                                   "1"
                                                   :: List.map
                                                        cell_to_field
                                                        row)
                                             rows))))))

(* One generic-layer op against the in-memory db.
   Returns payload fields; writes only mark [dirty] --
   the caller decides when to save (single op: now;
   batch: once at frame end). *)
let apply_op srv op args =
  let db = srv.db in
  match (op, args) with
  | "ping", [] -> Ok [ "pong" ]
  | "identify", [] -> Ok [ srv.db_path ]
  | "kv_scan", [ prefix ] -> (
      match D.kv_scan_prefix_classified db prefix with
      | Error _ as e -> e
      | Ok rows ->
          Ok
            (string_of_int (List.length rows)
             :: List.concat_map (fun (k, v) -> [ k; v ]) rows))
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
  | "row_get", table :: nkeys_s :: rest ->
      row_get_op db table nkeys_s rest
  | "row_get_many", table :: nkeys_s :: rest ->
      row_get_many_op db table nkeys_s rest
  | "row_delete", [ table; key_column; key ] -> (
      match cell_of_field key with
      | Error _ as e -> e
      | Ok key ->
          srv.dirty <- true;
          Result.map (fun n -> [ string_of_int n ])
            (D.delete_by_key_classified db table key_column key))
  (* Phase 183 generic ops.  [row_replace table nkeys
     col... cells...]: replace every row matching the
     key columns' values in [cells] (the embedded
     p15_put shape: FK checks on insert and on changed
     FK cells, parent key unchanged so no cascade), or
     insert when none matches.  [row_delete_keys table
     nkeys (col cell)...]: delete rows matching all
     pairs (composite keys), FK cascade as row_delete.
     Both validate table/columns/cell count up front so
     a malformed frame writes nothing. *)
  | "row_replace", table :: nkeys_s :: rest -> (
      match (D.table_columns db table, int_of_string_opt nkeys_s) with
      | None, _ -> other ("no such table: " ^ table)
      | Some _, None -> other ("bad row_replace nkeys: " ^ nkeys_s)
      | Some columns, Some nkeys ->
          if nkeys < 1 || List.length rest < nkeys then
            other "row_replace needs at least one key column"
          else
            let key_cols, cell_fields =
              let rec take n acc = function
                | [] -> (List.rev acc, [])
                | x :: xs ->
                    if n = 0 then (List.rev acc, x :: xs)
                    else take (n - 1) (x :: acc) xs
              in
              take nkeys [] rest
            in
            let index_of col =
              let rec go i = function
                | [] -> None
                | c :: _ when c = col -> Some i
                | _ :: cs -> go (i + 1) cs
              in
              go 0 columns
            in
            let key_idx = List.map index_of key_cols in
            if List.exists Option.is_none key_idx then
              other
                ("no such column: "
                ^ List.find
                    (fun c -> index_of c = None)
                    key_cols)
            else if List.length cell_fields <> List.length columns
            then other "column count mismatch"
            else
              match cells_of_fields cell_fields with
              | Error _ as e -> e
              | Ok cells ->
                  let key_idx = List.map Option.get key_idx in
                  srv.dirty <- true;
                  Result.map
                    (fun () -> [])
                    (D.p15_put_classified db table cells
                       (fun row ->
                         List.for_all
                           (fun i ->
                             List.nth_opt row i
                             = List.nth_opt cells i)
                           key_idx)))
  | "row_delete_keys", table :: nkeys_s :: rest -> (
      match (D.table_columns db table, int_of_string_opt nkeys_s) with
      | None, _ -> other ("no such table: " ^ table)
      | Some _, None ->
          other ("bad row_delete_keys nkeys: " ^ nkeys_s)
      | Some columns, Some nkeys ->
          if nkeys < 1 || List.length rest <> 2 * nkeys then
            other "row_delete_keys needs nkeys col/cell pairs"
          else
            let rec pairs acc = function
              | [] -> Ok (List.rev acc)
              | col :: cell :: tl -> (
                  match cell_of_field cell with
                  | Ok cell -> pairs ((col, cell) :: acc) tl
                  | Error _ as e -> e)
              | _ -> other "row_delete_keys needs col/cell pairs"
            in
            (match pairs [] rest with
             | Error _ as e -> e
             | Ok pairs ->
                 let index_of col =
                   let rec go i = function
                     | [] -> None
                     | c :: _ when c = col -> Some i
                     | _ :: cs -> go (i + 1) cs
                   in
                   go 0 columns
                 in
                 if
                   List.exists
                     (fun (col, _) -> index_of col = None)
                     pairs
                 then
                   other
                     ("no such column: "
                     ^ fst
                         (List.find
                            (fun (col, _) -> index_of col = None)
                            pairs))
                 else
                   let pairs =
                     List.map
                       (fun (col, cell) ->
                         (Option.get (index_of col), cell))
                       pairs
                   in
                   srv.dirty <- true;
                   Result.map
                     (fun n -> [ string_of_int n ])
                     (D.delete_where_classified db table
                        (fun row ->
                          List.for_all
                            (fun (i, cell) ->
                              List.nth_opt row i = Some cell)
                            pairs))))
  | ("lease_acquire" | "lease_renew"), [ key; owner; ttl; now ] -> (
      match (Int64.of_string_opt ttl, Int64.of_string_opt now) with
      | Some ttl, Some now ->
          lease_op srv (op = "lease_renew") key owner ttl now
      | _ -> other "bad lease ttl/now")
  | ("lease_acquire" | "lease_renew"), [ key; owner; ttl ] -> (
      match Int64.of_string_opt ttl with
      | Some ttl -> lease_op srv (op = "lease_renew") key owner ttl (now_ms ())
      | None -> other "bad lease ttl")
  | "lease_release", [ key; owner ] -> (
      match lease_state db key with
      | Error _ as e -> e
      | Ok (Lease (current, _)) when current = owner ->
          srv.dirty <- true;
          Result.map
            (fun n -> bool_field (n > 0))
            (D.kv_delete_classified db key)
      | Ok _ -> Ok [ "0" ])
  | "lease_get", [ key ] -> (
      match lease_state db key with
      | Error _ as e -> e
      | Ok (Lease (owner, until)) ->
          Ok [ "1"; owner; Int64.to_string until ]
      | Ok _ -> Ok [ "0" ])
  | "claim", [ aggregate; owner ] -> (
      match claim_init srv with
      | Error _ as e -> e
      | Ok () ->
          srv.dirty <- true;
          Result.map bool_field
            (D.event_sequence_claim_classified db aggregate owner))
  | "claim_release", [ aggregate; owner ] ->
      if D.table_columns db "event_sequence" = None then Ok [ "0" ]
      else begin
        srv.dirty <- true;
        Result.map bool_field
          (D.event_sequence_release_classified db aggregate owner)
      end
  | "claim_append", [ aggregate ] -> (
      match claim_init srv with
      | Error _ as e -> e
      | Ok () ->
          srv.dirty <- true;
          Result.map
            (fun seq -> [ string_of_int seq ])
            (D.event_sequence_append_classified db aggregate None))
  | "claim_append", [ aggregate; owner ] -> (
      match claim_init srv with
      | Error _ as e -> e
      | Ok () ->
          srv.dirty <- true;
          Result.map
            (fun seq -> [ string_of_int seq ])
            (D.event_sequence_append_classified db aggregate (Some owner)))
  | "claim_get", [ aggregate ] ->
      if D.table_columns db "event_sequence" = None then Ok [ "0" ]
      else
        Result.map
          (function
            | None -> [ "0" ]
            | Some (seq, owner) ->
                [ "1"; string_of_int seq;
                  cell_to_field
                    (match owner with
                     | Some o -> D.Text o
                     | None -> D.Null) ])
          (D.event_sequence_get_classified db aggregate)
  | "fts_create", [ name; table; column ] -> (
      match D.table_columns db table with
      | None -> other ("no such table: " ^ table)
      | Some columns when not (List.mem column columns) ->
          other ("no such column: " ^ column)
      | Some _ -> (
          match fts_defs srv with
          | Error _ as e -> e
          | Ok defs -> (
              match List.find_opt (fun (n, _, _) -> n = name) defs with
              | Some (_, t, c) when t = table && c = column -> Ok []
              | Some _ ->
                  other
                    ("fts index exists with different definition: "
                     ^ name)
              | None ->
                  let ensure =
                    if D.table_columns db fts_registry <> None then
                      Ok ()
                    else
                      D.create_table_classified db fts_registry
                        [ "name"; "src_table"; "src_column" ]
                  in
                  (match ensure with
                   | Error _ as e -> e
                   | Ok () ->
                       srv.dirty <- true;
                       Result.map
                         (fun () -> [])
                         (D.insert_classified db fts_registry
                            [ D.Text name; D.Text table;
                              D.Text column ])))))
  | "fts_drop", [ name ] ->
      if D.table_columns db fts_registry = None then Ok [ "0" ]
      else begin
        srv.dirty <- true;
        Result.map
          (fun n -> [ string_of_int n ])
          (D.delete_where_classified db fts_registry (function
             | D.Text n :: _ -> n = name
             | _ -> false))
      end
  | "fts_list", [] ->
      Result.map
        (fun defs ->
          string_of_int (List.length defs)
          :: List.concat_map (fun (n, t, c) -> [ n; t; c ]) defs)
        (fts_defs srv)
  | "fts_search", [ name; query ] -> fts_search srv name query 1000
  | "fts_search", [ name; query; limit ] -> (
      match int_of_string_opt limit with
      | Some limit -> fts_search srv name query limit
      | None -> other ("bad fts limit: " ^ limit))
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
  | "kv_get" | "kv_set" | "kv_delete" | "kv_scan" | "identify"
  | "create_table" | "row_put" | "row_replace" | "row_delete_keys"
  | "row_list" | "row_get" | "row_get_many" | "row_delete" | "stats"
  | "ping" | "lease_acquire"
  | "lease_renew" | "lease_release" | "lease_get" | "claim"
  | "claim_release" | "claim_append" | "claim_get" | "fts_create"
  | "fts_drop" | "fts_list" | "fts_search" ->
      true
  | _ -> false

(* [batch n (op argc args...)...] -> [n (len payload...)...].
   Atomic: sub-ops run in memory, one save at the end;
   any failure reloads the last acked state and the file
   is byte-identical to before the frame.  Inside a
   transaction (phase 181) failure instead rolls back
   to a pre-batch savepoint -- reloading would destroy
   the transaction -- and [save] is false: the commit
   frame saves once.  [save] is also false under [idem],
   so the dedup record lands in the same save. *)
let fresh_internal_name srv tag =
  srv.txn_counter <- srv.txn_counter + 1;
  "\x00duck-" ^ tag ^ "-" ^ string_of_int srv.txn_counter

let apply_batch srv ~in_txn ~save args =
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
                let guard =
                  if in_txn then begin
                    let name = fresh_internal_name srv "batch" in
                    ignore (D.savepoint_classified srv.db name);
                    Some (name, srv.dirty)
                  end
                  else None
                in
                (match run [] ops with
                 | Error _ as e ->
                     (match guard with
                      | Some (name, dirty_before) ->
                          ignore
                            (D.rollback_to_classified srv.db name);
                          ignore (D.release_classified srv.db name);
                          srv.dirty <- dirty_before
                      | None -> ignore (reload srv));
                     e
                 | Ok payloads ->
                     (match guard with
                      | Some (name, _) ->
                          ignore (D.release_classified srv.db name)
                      | None -> ());
                     let body =
                       string_of_int n
                       :: List.concat_map
                            (fun p ->
                              string_of_int (List.length p) :: p)
                            payloads
                     in
                     if save && srv.dirty then
                       write_op srv (Ok body)
                     else Ok body)))

let is_write_op = function
  | "kv_set" | "kv_delete" | "create_table" | "row_put"
  | "row_replace" | "row_delete_keys"
  | "row_delete" | "lease_acquire" | "lease_renew" | "lease_release"
  | "claim" | "claim_release" | "claim_append" | "fts_create"
  | "fts_drop" ->
      true
  | _ -> false

let is_read_op = function
  | "kv_get" | "kv_scan" | "identify" | "row_list" | "row_get"
  | "row_get_many" | "stats"
  | "lease_get" | "claim_get"
  | "fts_list" | "fts_search" ->
      true
  | _ -> false

(* ---- phase 181: transactions + idempotency keys ----

   A connection session may hold one transaction.
   [begin [deferred|immediate|exclusive]] acquires the
   exclusive write lock and keeps it across frames
   until [commit] / [rollback] / disconnect, pushing an
   internal savepoint (phase 166 semantics underneath):
   other clients' reads and writes queue behind the
   lock, so nobody observes uncommitted state, and
   [ping] still flows.  Honest bound: every mode is
   served exclusive -- a deferred transaction that
   only reads still blocks foreign writers, where
   sqlite would not; the lock is also held with no
   timeout, so an idle open transaction stalls the
   daemon (sqlite busy_timeout would error instead).
   Writes inside the transaction only mark [dirty];
   [commit] releases the savepoint stack and saves
   once before ack, [rollback] restores the savepoint
   and saves nothing, and disconnect (clean [close]
   or abrupt) with a transaction open rolls back and
   releases the lock.  Nested [savepoint] /
   [rollback_to] / [release] ride the same stack with
   sqlite naming rules; [savepoint] outside a
   transaction auto-begins, and releasing the
   outermost savepoint commits and persists.
   A failing write/batch inside a transaction rolls
   back to a pre-op guard savepoint only -- the
   transaction and its earlier writes survive.

   [idem key op args...] wraps a write op or [batch]:
   the dedup record (key, exact request fields,
   response payload) is inserted into [_duck_idem]
   and saved atomically with the write, so a client
   that crashes after the save but before the ack
   replays the same frame and gets the stored
   response without re-applying (claim_append does
   not advance twice, row_put does not duplicate).
   The same key with a different request is refused
   [other].  Inside a transaction the record rolls
   back with the transaction, so replay after
   rollback applies for real.  Honest bounds: lookup
   scans [_duck_idem] (O(records)) and records are
   never pruned -- key lifetime is the client's
   problem, as with most idempotency-key stores. *)

type session = { mutable txn : string option }

let with_guard srv f =
  let name = fresh_internal_name srv "guard" in
  let dirty_before = srv.dirty in
  ignore (D.savepoint_classified srv.db name);
  let rollback () =
    ignore (D.rollback_to_classified srv.db name);
    ignore (D.release_classified srv.db name);
    srv.dirty <- dirty_before
  in
  match f () with
  | Ok _ as ok ->
      ignore (D.release_classified srv.db name);
      ok
  | Error _ as e ->
      rollback ();
      e
  | exception exn ->
      rollback ();
      raise exn

let idem_table = "_duck_idem"

let idem_lookup srv key =
  if D.table_columns srv.db idem_table = None then Ok None
  else
    Result.map
      (fun rows ->
        List.find_map
          (function
            | [ D.Text k; D.Text req; D.Text resp ] when k = key ->
                Some (req, resp)
            | _ -> None)
          rows)
      (D.select_all_classified srv.db idem_table)

let idem_record srv key req resp =
  let ensure =
    if D.table_columns srv.db idem_table <> None then Ok ()
    else
      D.create_table_classified srv.db idem_table
        [ "key"; "request"; "response" ]
  in
  match ensure with
  | Error _ as e -> e
  | Ok () ->
      srv.dirty <- true;
      D.insert_classified srv.db idem_table
        [ D.Text key; D.Text req; D.Text resp ]

let apply_idem srv ~in_txn key op args =
  if key = "" then other "idem key must not be empty"
  else if not (is_write_op op || op = "batch") then
    other ("idem only wraps write ops and batch: " ^ op)
  else
    let req = encode_fields (op :: args) in
    match idem_lookup srv key with
    | Error _ as e -> e
    | Ok (Some (req', resp)) ->
        if req' = req then decode_payload resp
        else
          other
            ("idempotency key reused with different request: "
             ^ key)
    | Ok None -> (
        let result =
          if op = "batch" then
            apply_batch srv ~in_txn ~save:false args
          else apply_op srv op args
        in
        match result with
        | Error _ as e -> e
        | Ok payload -> (
            match
              idem_record srv key req (encode_fields payload)
            with
            | Ok () -> Ok payload
            | Error _ as e -> e))

let txn_begin srv session mode =
  match mode with
  | [] | [ "deferred" ] | [ "immediate" ] | [ "exclusive" ] ->
      if session.txn <> None then
        other "cannot start a transaction within a transaction"
      else begin
        rw_lock_write srv.rw;
        let name = fresh_internal_name srv "txn" in
        match D.savepoint_classified srv.db name with
        | Ok () ->
            session.txn <- Some name;
            Ok []
        | Error _ as e ->
            rw_unlock_write srv.rw;
            e
      end
  | _ -> other "bad begin mode (deferred|immediate|exclusive)"

let txn_end srv session =
  session.txn <- None;
  rw_unlock_write srv.rw

let txn_commit srv session =
  match session.txn with
  | None -> other "cannot commit - no transaction is active"
  | Some name ->
      Fun.protect
        ~finally:(fun () -> txn_end srv session)
        (fun () ->
          match D.release_classified srv.db name with
          | Error _ as e -> e
          | Ok () ->
              if srv.dirty then commit srv |> Result.map (fun () -> [])
              else Ok [])

let txn_rollback srv session =
  match session.txn with
  | None -> other "cannot rollback - no transaction is active"
  | Some name ->
      Fun.protect
        ~finally:(fun () -> txn_end srv session)
        (fun () ->
          ignore (D.rollback_to_classified srv.db name);
          ignore (D.release_classified srv.db name);
          srv.dirty <- false;
          Ok [])

let session_cleanup srv session =
  match session.txn with
  | None -> ()
  | Some _ -> ignore (txn_rollback srv session)

(* Run one frame's op under the lock discipline above
   and return the reply payload; the caller writes the
   frame after this returns (lock released, except a
   session holding an open transaction).  An
   unexpected exception mid-write resyncs memory to
   the last acked state before propagating to the
   connection handler, which then drops only that
   connection (rolling its transaction back). *)
let dispatch srv session op args =
  match (op, args) with
  | "begin", mode -> txn_begin srv session mode
  | "commit", [] -> txn_commit srv session
  | "rollback", [] -> txn_rollback srv session
  | "savepoint", [ name ] ->
      if name = "" then other "savepoint name must not be empty"
      else if session.txn <> None then
        Result.map (fun () -> [])
          (D.savepoint_classified srv.db name)
      else begin
        rw_lock_write srv.rw;
        match D.savepoint_classified srv.db name with
        | Ok () ->
            session.txn <- Some name;
            Ok []
        | Error _ as e ->
            rw_unlock_write srv.rw;
            e
      end
  | "rollback_to", [ name ] ->
      if session.txn = None then
        other ("no such savepoint: " ^ name)
      else
        Result.map (fun () -> [])
          (D.rollback_to_classified srv.db name)
  | "release", [ name ] ->
      if session.txn = None then
        other ("no such savepoint: " ^ name)
      else
        (match D.release_classified srv.db name with
         | Error _ as e -> e
         | Ok () ->
             if D.in_transaction srv.db then Ok []
             else
               (* outermost released: commit + persist *)
               Fun.protect
                 ~finally:(fun () -> txn_end srv session)
                 (fun () ->
                   if srv.dirty then
                     commit srv |> Result.map (fun () -> [])
                   else Ok []))
  | _ when session.txn <> None ->
      (* write lock already held by this session *)
      if op = "batch" then
        apply_batch srv ~in_txn:true ~save:false args
      else if op = "idem" then
        (match args with
         | key :: inner :: inner_args ->
             with_guard srv (fun () ->
                 apply_idem srv ~in_txn:true key inner inner_args)
         | _ -> other "idem needs key and op")
      else if is_write_op op then
        with_guard srv (fun () -> apply_op srv op args)
      else apply_op srv op args
  | "batch", _ ->
      with_write srv.rw (fun () ->
          try apply_batch srv ~in_txn:false ~save:true args
          with exn ->
            ignore (reload srv);
            raise exn)
  | "idem", key :: inner :: inner_args ->
      with_write srv.rw (fun () ->
          try
            let result =
              apply_idem srv ~in_txn:false key inner inner_args
            in
            if srv.dirty then write_op srv result else result
          with exn ->
            ignore (reload srv);
            raise exn)
  | _ when is_write_op op ->
      with_write srv.rw (fun () ->
          try
            let result = apply_op srv op args in
            if srv.dirty then write_op srv result else result
          with exn ->
            ignore (reload srv);
            raise exn)
  | _ when is_read_op op ->
      with_read srv.rw (fun () -> apply_op srv op args)
  | _ -> apply_op srv op args (* ping: touches no db state *)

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
  let session = { txn = None } in
  let rec loop () =
    match read_frame fd with
    | Error e ->
        write_frame fd
          [ "0"; "err"; D.error_kind_to_string e.kind; e.message ]
    | Ok None -> ()
    | Ok (Some fields) -> (
        match fields with
        | id :: op :: args ->
            let reply, keep, shutdown =
              if not !greeted then
                if op = "hello" then
                  match args with
                  | [ v ] when int_of_string_opt v = Some proto_version ->
                      greeted := true;
                      (Ok [ "duck-daemon/1"; "proto=1" ], true, false)
                  | _ ->
                      ( err D.Unsupported_file
                          "unsupported protocol version (want 1)",
                        true, false )
                else
                  ( err D.Unsupported_file
                      "hello required before other ops",
                    true, false )
              else if op = "hello" then
                (other "already greeted", true, false)
              else if op = "close" && args = [] then
                (Ok [], false, false)
              else if op = "shutdown" && args = [] then
                (* Phase 191 orphan cleanup: ack, unlink
                   the socket, exit the daemon process.
                   Acked writes are already saved
                   (save-before-ack); an uncommitted
                   transaction on another connection is
                   discarded, exactly as under SIGTERM.
                   The client side identify-checks before
                   sending this, so a wrong-db daemon is
                   never shut down by mistake; anyone who
                   can connect to the socket could already
                   write/delete, so this grants no new
                   trust. *)
                if srv.allow_shutdown then
                  (Ok [ "shutting down" ], false, true)
                else
                  ( other
                      "shutdown is only enabled for a daemon \
                       process (ococ duck serve), not an \
                       in-process server",
                    true, false )
              else if
                op = "batch" || op = "begin" || op = "commit"
                || op = "rollback" || op = "savepoint"
                || op = "rollback_to" || op = "release"
                || op = "idem" || batchable op
              then (dispatch srv session op args, true, false)
              else (other ("unknown op: " ^ op), true, false)
            in
            (match reply with
             | Ok payload -> write_frame fd (id :: "ok" :: payload)
             | Error e ->
                 write_frame fd
                   [ id; "err"; D.error_kind_to_string e.kind;
                     e.message ]);
            if shutdown then begin
              (try Unix.unlink srv.socket_path
               with Unix.Unix_error _ -> ());
              exit 0
            end
            else if keep then loop ()
        | _ ->
            write_frame fd
              [ "0"; "err"; "other"; "malformed request frame" ];
            loop ())
  in
  (* A client that vanishes mid-frame or before its
     ack (EPIPE / ECONNRESET) drops only its own
     connection; the thread exits and serve reclaims
     the slot. *)
  (try
     Fun.protect
       ~finally:(fun () -> session_cleanup srv session)
       loop
   with Unix.Unix_error _ | End_of_file -> ())

(* [max_clients] keeps its phase 178 meaning: the
   total number of connections served before [serve]
   returns (the CLI passes [max_int], i.e. serve
   forever).  [max_concurrent] (phase 179, default
   128, clamped to >= 1) caps simultaneous
   connections: one thread per admitted connection,
   and excess connections queue in the listen backlog
   -- they are not accepted, hence get no hello reply,
   until a slot frees; they are never refused with an
   error frame.  [serve] returns only after
   [max_clients] connections have been admitted and
   every handler thread has finished, so the socket
   and the single-instance lock are never torn down
   under a live handler.  A slow client (connected,
   partial frame, never reads) occupies only its own
   thread and slot; it blocks neither accept nor
   other clients' ops. *)
let serve ~db_path ~socket_path ~busy_timeout_ms ~max_clients
    ?(max_concurrent = 128) ?(install_signal_handlers = false) () =
  (* Phase 193: explicit socket paths get the same
     length guard the auto-derived socket has had since
     phase 190 (sun_path is 108 bytes on Linux/Windows
     AF_UNIX, 104 on macOS; 100 leaves margin).  Before,
     an over-long path died inside [Unix.bind] as a raw
     ENAMETOOLONG exception escaping [serve]. *)
  if String.length socket_path > 100 then
    err D.Other_error
      (Printf.sprintf
         "daemon socket path too long for a unix socket: %s"
         socket_path)
  else begin
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  match acquire ~db_path ~busy_timeout_ms with
  | Error _ as e -> e
  | Ok lock_fd ->
      Fun.protect
        ~finally:(fun () -> release db_path lock_fd)
        (fun () ->
          let srv =
            { db_path; socket_path;
              allow_shutdown = install_signal_handlers;
              db = D.open_db (); dirty = false;
              rw = rw_create (); txn_counter = 0 }
          in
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
                  Unix.listen listen_fd 128;
                  (* Phase 190: a daemon process (CLI serve /
                     auto-spawned) unlinks its socket on
                     SIGTERM/SIGINT instead of leaving a stale
                     file the next client must race past.
                     Off by default so in-process test servers
                     never hijack the host process signals. *)
                  if install_signal_handlers then begin
                    let on_signal _ =
                      (try Unix.unlink socket_path
                       with Unix.Unix_error _ -> ());
                      exit 0
                    in
                    Sys.set_signal Sys.sigterm
                      (Sys.Signal_handle on_signal);
                    Sys.set_signal Sys.sigint
                      (Sys.Signal_handle on_signal)
                  end;
                  let cap = max 1 max_concurrent in
                  let m = Mutex.create () in
                  let c = Condition.create () in
                  let active = ref 0 in
                  let accepted = ref 0 in
                  let slot_freed () =
                    Mutex.lock m;
                    decr active;
                    Condition.broadcast c;
                    Mutex.unlock m
                  in
                  let rec accept_loop () =
                    Mutex.lock m;
                    while
                      !accepted < max_clients && !active >= cap
                    do
                      Condition.wait c m
                    done;
                    let admit = !accepted < max_clients in
                    Mutex.unlock m;
                    if admit then begin
                      match Unix.accept listen_fd with
                      | exception
                          Unix.Unix_error (Unix.EINTR, _, _) ->
                          accept_loop ()
                      | client_fd, _ ->
                          Mutex.lock m;
                          incr accepted;
                          incr active;
                          Mutex.unlock m;
                          (match
                             Thread.create
                               (fun () ->
                                 Fun.protect
                                   ~finally:(fun () ->
                                     (try Unix.close client_fd
                                      with Unix.Unix_error _ ->
                                        ());
                                     slot_freed ())
                                   (fun () ->
                                     handle_client srv client_fd))
                               ()
                           with
                           | _thread -> ()
                           | exception _ ->
                               (try Unix.close client_fd
                                with Unix.Unix_error _ -> ());
                               slot_freed ());
                          accept_loop ()
                    end
                    else begin
                      Mutex.lock m;
                      while !active > 0 do
                        Condition.wait c m
                      done;
                      Mutex.unlock m;
                      Ok ()
                    end
                  in
                  accept_loop ())))
  end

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
