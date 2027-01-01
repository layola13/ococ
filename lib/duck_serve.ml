(* Phase 252: group commit for concurrent single
   write ops (see [group_write] at dispatch): writes
   already queued when a commit runs share one
   save-before-ack fsync (a 2ms gather pause arms
   only under proven concurrency, never for a lone
   writer), and a checkpoint snapshot owed by a
   group commit is deferred past the ack to a
   sustained idle point (hard bound 4x the
   checkpoint threshold).  Phase 212:
   sealed attached databases.  [attach] of a
   sealed (DUCKDB8) file -- or of a missing file while
   main is sealed / a sealed mode is declared -- gives
   the mount its own sealed session (Duck_sealed
   .attach_mount): factors follow main (a sealed main
   pins the mount to the main mode with the main
   factors; a plaintext main uses the operator config
   read once at startup, mount header authoritative,
   declared mode required to match), wrong factor /
   mode mismatch / tampering is the unified corrupt
   refusal with no half-mounted schema, and every flush
   (commit, save-before-ack, save_schema, detach) saves
   the mount work file and seals the commit before ack.
   Reload drops the old mounts' work dirs and
   re-attaches from the acked files; shutdown and
   signal cleanup drop them too; rollback and
   disconnect never land an uncommitted mount write.
   Phase 211: qualified get/replace/delete ops
   ([row_get_qualified] / [row_replace_qualified] /
   [row_delete_keys_qualified] / [row_delete_qualified]),
   completing the qualified row face phase 210 left at
   create/put/list.  Frame shapes mirror the unqualified
   ops; semantics and validation live in the Duck_db
   qualified entries (see apply_op), so embedded and
   daemon messages are byte-identical, readonly mounts
   refuse writes with sqlite's message, and the writes
   are batchable, idem-wrappable and transaction-usable
   exactly as [row_put_qualified].  Phase 210:
   attach/detach ops + cross-schema
   transactions over the daemon.  [attach name path
   [ro|rw]] / [detach name] / [attached] /
   [save_schema name] and the qualified row ops
   [create_table_qualified] / [row_put_qualified] /
   [row_list_qualified] are thin calls into the
   phase-165/209 embedded entries, so sqlite error
   shapes pass through verbatim (already-in-use,
   no-such-database, detach-of-written locked,
   readonly write).  Mounts live on the daemon's one
   shared db value -- daemon-global, visible to every
   client, exactly as the daemon's tables are; sqlite
   mounts are per-connection, and that is the honest
   bound of the single-db daemon model.  Attach and
   detach are lifecycle ops (not batchable, not
   idem-wrappable): outside a transaction they take
   the exclusive write lock, inside one they ride the
   session's held lock and the phase-209 semantics
   (attach survives rollback, detach of a written
   schema is locked, save_schema refuses
   mid-transaction).  Save-before-ack and commit save
   every mounted writable schema file (attached
   first, then main) as well as main, so a
   cross-schema commit ack means every file landed;
   there is still no cross-file two-phase commit --
   a crash between the attached save and the main
   save can leave one new and one old, the same
   bound phase 209 documented for explicit saves.
   [reload] (batch/write failure resync) re-attaches
   the mounts from their files, so a refused frame
   never silently unmounts a schema; a mount whose
   file vanished externally is an explicit io error,
   never recreated empty.  Attach paths are
   interpreted in the daemon process (the thin
   client absolutizes before sending); attaching the
   served main file itself refuses even before the
   first main save, when the embedded base-path check
   cannot see it yet.  Phase 197: sealed (encrypted) files -- when
   [db_path] is a DUCKDB8 sealed file (or a new file
   with a sealed mode configured), the daemon
   unseals it into a private temp work file (0700
   dir, 0600 file, /dev/shm preferred), serves from
   there, and seals every commit before the ack
   exactly as plaintext writes are saved before it.
   Phase 201: a commit appends one encrypted journal
   frame to the sealed file (fsync before ack);
   whole reseal is only the compaction path (see
   Duck_sealed).  Factors come from the environment /
   key file only (Duck_sealed.config_of_env), never
   argv; wrong key / wrong machine / missing factor
   refuse startup with the unified not-a-database
   error and no socket.  Plaintext files serve
   exactly as before.  The FTS sidecar follows the
   work file into the private dir, so no plaintext
   posting index lands beside a sealed file.
   Phase 196: batch existence / row-hash read ops
   row_exists_many / lookup_many / list_key_hashes
   (see Duck_lookup).  Phase 195: persistent FTS
   posting index + bm25
   ops fts_bm25 / fts_stats (see Duck_fts).
   Phase 194: keyed read ops row_get / row_get_many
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

(* Phase 306: request-side field-count bound.  Frame
   and field lengths were bounded, but a 256MiB frame
   of empty fields is 67M fields: decoding it built a
   multi-GB field list (probe: 8M empty fields in a
   32MiB frame took daemon RSS 5MiB -> 381MiB and
   7s), an OOM kill of the daemon from one frame.
   Requests are capped at 1M fields (a 2000-row import
   batch is ~6000 fields; 1M still admits ~150k-op
   batches) in the validation walk, before any field
   string is allocated.  The reply direction is NOT
   capped here: a row_list reply legitimately carries
   rows x columns fields (262144 rows x 37 cols is
   ~9.7M), and the client decode path
   ([read_frame]/[decode_payload]) keeps its existing
   frame/field length bounds only. *)
let max_request_fields = 1_000_000

(* Phase 306: request ids are echoed in the reply;
   real clients send small decimal ids.  An unbounded
   id field (up to the 16MiB field bound) was echoed
   whole.  Cap the echoable id; longer ids refuse
   classified with id [0] and the connection stays
   usable. *)
let max_request_id_bytes = 256

(* Phase 306: error messages echo client-supplied
   fields (bad cell, unknown op, bad counts); a
   16MiB field was echoed whole in the err frame.
   Bound the echo at the source for the hot sites
   and cap the wire message as a backstop for every
   other echo site. *)
let bounded_echo s =
  if String.length s <= 128 then s
  else
    String.sub s 0 128
    ^ Printf.sprintf "...(%d bytes)" (String.length s)

let bounded_wire_message s =
  if String.length s <= 8192 then s
  else
    String.sub s 0 8192
    ^ Printf.sprintf "...(%d bytes)" (String.length s)

let err kind message = Error (D.classified kind message)
let other message = err D.Other_error message

(* Phase 312: memory pressure.  Before this phase an
   [Out_of_memory] (or [Stack_overflow]) escaping a
   dispatch killed the handler thread uncaught: the
   client saw a dropped connection, possibly after a
   partial reply frame, with no classified error, and
   a failed resync [reload] could leave unacked
   mutations in memory for the next commit to persist
   silently.  Now allocation failure at the daemon
   boundary is a classified [out-of-memory] error
   frame (sqlite [SQLITE_NOMEM] shape), the connection
   closes, and the daemon either resyncs to the last
   acked file state or poisons itself (db ops refused
   classified, ping/identify/shutdown still served)
   until a resync succeeds or it is restarted.  Acked
   writes are already fsynced before their ack, so
   they survive; the failed op follows the unacked
   contract. *)
let memory_failure_result exn context =
  match exn with
  | Out_of_memory ->
      err D.Out_of_memory_error
        ("out of memory during " ^ context)
  | Stack_overflow ->
      other ("stack overflow during " ^ context)
  | _ -> other ("failure during " ^ context)

(* ---- frame codec ---- *)

let put_u32 buf n =
  Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff))

(* Phase 220 memory: the codec used to copy a frame
   three times on each side (payload buffer, frame
   buffer, [Bytes.of_string] on write; payload bytes,
   [Bytes.to_string], per-field substrings on read).
   A 2000-row batch frame is about 400 KiB, so the
   copies were megabytes of heap churn per import
   batch.  Encode now sizes one buffer exactly, write
   passes the string's bytes without copying (Unix.write
   never mutates its buffer), and decode slices fields
   straight out of the payload bytes. *)
let fields_payload_len fields =
  List.fold_left (fun acc f -> acc + 4 + String.length f) 0 fields

let encode_fields fields =
  let payload = Buffer.create (fields_payload_len fields) in
  List.iter
    (fun f ->
      put_u32 payload (String.length f);
      Buffer.add_string payload f)
    fields;
  Buffer.contents payload

(* Phase 348: FFI+C fourth knife.  Row_list
   measure+encode was the largest warm CPU block
   left on synthetic 20000 rows (measure fold
   ~2.1ms + encode fold ~6.9ms; checkpoint snapshot
   ~4.0ms total, keyed lookup ~5.9us internal under
   the IPC floor).  Batches of rows are measured
   and encoded in C (lib/duck_stubs.c, zero OCaml
   allocation, shapes validated, -1 on any mismatch
   or insufficient capacity) into a bounded reusable
   Bytes; the exact per-cell OCaml path below is
   the fallback and the OPENCODE_DUCK_ROWLIST_C=off
   rollback.  Wire bytes are identical either way. *)
external measure_cells_batch_c : D.cell list list -> int
  = "ocaml_duck_measure_cells_batch"

external encode_cells_batch_c :
  D.cell list list -> Bytes.t -> int -> int
  = "ocaml_duck_encode_cells_batch"

external encode_fields_c : string list -> Bytes.t -> int -> int
  = "ocaml_duck_encode_fields"

let rowlist_c_enabled () =
  not (D.env_is_off "OPENCODE_DUCK_ROWLIST_C")

let encode_frame fields =
  let payload_len = fields_payload_len fields in
  if rowlist_c_enabled () then begin
    let frame = Bytes.create (payload_len + 4) in
    Bytes.set_int32_be frame 0 (Int32.of_int payload_len);
    if encode_fields_c fields frame 4 = payload_len then
      Bytes.unsafe_to_string frame
    else begin
      let buf = Buffer.create (payload_len + 4) in
      put_u32 buf payload_len;
      List.iter
        (fun f ->
          put_u32 buf (String.length f);
          Buffer.add_string buf f)
        fields;
      Buffer.contents buf
    end
  end
  else begin
    let frame = Buffer.create (payload_len + 4) in
    put_u32 frame payload_len;
    List.iter
      (fun f ->
        put_u32 frame (String.length f);
        Buffer.add_string frame f)
      fields;
    Buffer.contents frame
  end

let u32_at payload i =
  (Char.code (Bytes.get payload i) lsl 24)
  lor (Char.code (Bytes.get payload (i + 1)) lsl 16)
  lor (Char.code (Bytes.get payload (i + 2)) lsl 8)
  lor Char.code (Bytes.get payload (i + 3))

(* Phase 221 memory: length-bounded decode over a
   reusable frame buffer (the buffer may be larger
   than the frame), plus a bounds-only validation walk
   with identical errors that allocates no field
   strings -- the batch fast path parses row_put
   sub-ops straight out of the payload bytes instead
   of materialising a 2000-row batch's whole field
   list (about 6000 strings and list cells, each body
   then copied a second time by [cell_of_field]). *)
let decode_payload_bytes_len payload n =
  let rec go i acc =
    if i = n then Ok (List.rev acc)
    else if i + 4 > n then other "truncated frame field header"
    else
      let len = u32_at payload i in
      if len < 0 || len > max_field_bytes then
        other "frame field over size bound"
      else if i + 4 + len > n then other "truncated frame field"
      else
        go (i + 4 + len)
          (Bytes.sub_string payload (i + 4) len :: acc)
  in
  go 0 []

let decode_payload_bytes payload =
  decode_payload_bytes_len payload (Bytes.length payload)

let validate_payload_fields payload n =
  let rec go i count =
    if i = n then Ok ()
    else if count >= max_request_fields then
      other "frame field count over bound"
    else if i + 4 > n then other "truncated frame field header"
    else
      let len = u32_at payload i in
      if len < 0 || len > max_field_bytes then
        other "frame field over size bound"
      else if i + 4 + len > n then other "truncated frame field"
      else go (i + 4 + len) (count + 1)
  in
  go 0 0

let decode_payload payload =
  decode_payload_bytes (Bytes.unsafe_of_string payload)

let write_all_bytes fd bytes len =
  let snd_timeout =
    try Unix.getsockopt_float fd Unix.SO_SNDTIMEO
    with Unix.Unix_error _ -> 0.0
  in
  let rec go off =
    if off < len then begin
      let want = len - off in
      let t0 = D.monotonic_now () in
      let written = Unix.write fd bytes off want in
      (* Phase 311: SO_SNDTIMEO expiry on a unix
         socket returns a partial count (the bytes
         that fit the buffer), not EAGAIN, and the
         next write would stall a second full bound
         before EAGAIN.  A partial write that itself
         consumed ~the whole send bound is a stalled
         peer: drop now instead of retrying (probe:
         64MiB reply to a non-reading client, conn
         bound 1.5s, slot pinned past 3s and a reader
         resuming inside the second bound revived
         it).  Zero progress is the same stall. *)
      if
        written = 0
        || (written < want && snd_timeout > 0.0
            && D.monotonic_now () -. t0 >= snd_timeout *. 0.9)
      then raise (Unix.Unix_error (Unix.EAGAIN, "write", ""))
      else go (off + written)
    end
  in
  go 0

let write_all fd s =
  write_all_bytes fd (Bytes.unsafe_of_string s) (String.length s)

(* [None] on clean EOF at a frame boundary.  Phase
   221: the payload lands in a caller-owned reusable
   buffer (grown to the largest frame seen on the
   connection), so a bulk import's 400 KiB batch
   frames stop churning a fresh major-heap block per
   batch.  The returned length bounds the frame; the
   buffer is only valid until the next read on it. *)
let read_frame_raw_into fd buf =
  let header = Bytes.create 4 in
  let rec read_exact b off len =
    if len = 0 then `Full
    else
      match Unix.read fd b off len with
      | 0 -> if off = 0 then `Eof else `Truncated
      | r -> read_exact b (off + r) (len - r)
  in
  match read_exact header 0 4 with
  | `Eof -> Ok None
  | `Truncated -> other "truncated frame header"
  | `Full ->
      let len = u32_at header 0 in
      if len < 0 || len > max_frame_bytes then
        other "frame over size bound"
      else begin
        if Bytes.length !buf < len then
          buf := Bytes.create len;
        match read_exact !buf 0 len with
        | `Full -> Ok (Some (!buf, len))
        | _ -> other "truncated frame payload"
      end

let read_frame fd =
  match read_frame_raw_into fd (ref (Bytes.create 0)) with
  | Ok None -> Ok None
  | Ok (Some (payload, len)) -> (
      match decode_payload_bytes_len payload len with
      | Ok fields -> Ok (Some fields)
      | Error _ as e -> e)
  | Error _ as e -> e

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
    | None -> other ("bad int cell: " ^ bounded_echo f)
  else if String.length f >= 1 && f.[0] = 'T' then
    Ok (D.Text (String.sub f 1 (String.length f - 1)))
  else other ("bad cell field: " ^ bounded_echo f)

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
   (kv_get / row_list / row_get / row_get_many /
   row_exists_many / lookup_many / list_key_hashes /
   stats)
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
  (* Phase 252: readers queued behind a writer, so the
     group-commit leader can yield between batches
     instead of starving them for a whole write run
     (mixed-workload reader max was the whole run). *)
  mutable readers_waiting : int;
}

let rw_create () =
  { m = Mutex.create (); c = Condition.create (); readers = 0;
    writer = false; writers_waiting = 0; readers_waiting = 0 }

let rw_lock_read rw =
  Mutex.lock rw.m;
  rw.readers_waiting <- rw.readers_waiting + 1;
  while rw.writer || rw.writers_waiting > 0 do
    Condition.wait rw.c rw.m
  done;
  rw.readers_waiting <- rw.readers_waiting - 1;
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

(* Phase 252 group-commit request: one queued single
   write op awaiting the batch commit that acks it. *)
type gc_request = {
  gc_op : string;
  gc_args : string list;
  mutable gc_result :
    (string list, D.classified_error) result option;
}

(* Phase 255: one snapshot generation in the read
   pool (see [snapshot_read]). *)
type snap_generation = {
  mutable gen_db : D.db option;
  gen_m : Mutex.t;
}

type server = {
  db_path : string;
  socket_path : string;
  (* Phase 302: the held [<db>.serve.lock] fd, so a
     write can verify the lock path still names the
     inode this daemon locked.  Deleting the lock
     file under a live daemon split the lock domain:
     a second daemon created a fresh lock inode,
     acquired it, and both served the same database
     (probe-measured; [stale_base] refused the second
     writer's save, but reads served stale state and
     the socket could be stolen).  [None] only where
     no lock was taken. *)
  lock_fd : Unix.file_descr option;
  (* Phase 191: [shutdown] op exits the process, so it
     is enabled only for a real daemon process (CLI
     serve / auto-spawned, i.e. install_signal_handlers),
     never for an in-process test server. *)
  allow_shutdown : bool;
  (* Phase 197: [Some] when serving a sealed file;
     [db] then lives on the session work file and
     [db_path] only ever holds sealed bytes. *)
  sealed : Duck_sealed.session option;
  (* Phase 212: factor source for sealed mounts -- the
     main session's factors when main is sealed, else
     the operator config read once at startup (before
     the environment key is scrubbed), so attach never
     re-reads the environment. *)
  mount_factors : Duck_sealed.factors;
  mutable db : D.db;
  mutable dirty : bool;
  fts : Duck_fts.manager;
  rw : rwlock;
  mutable txn_counter : int;
  (* Phase 229: daemon idle exit.  [Some seconds] when
     OPENCODE_DUCK_DAEMON_IDLE_MS > 0 in this process;
     auto-spawn injects a 60s default (Duck_client
     spawn_env), an explicit [duck serve] without the
     variable never idle-exits.  A connection idle for
     the bound (and not holding a transaction) is
     closed with an [idle-close] frame proving any
     racing request was not processed; the daemon
     process exits once no connection is open, no
     schema is attached, and the bound has elapsed
     since the last accept/disconnect. *)
  daemon_idle_s : float option;
  (* Phase 311: per-connection bound in seconds
     (OPENCODE_DUCK_CONN_TIMEOUT_MS, default 60,
     0 disables, capped 600): the hello frame must
     complete within min(this, idle bound if set)
     of accept, any later frame within this of its
     first byte, and a reply write may stall at
     most this per write syscall (SO_SNDTIMEO).
     Before this, the idle bound applied only
     between frames: 128 slow-drip connections
     (2 header bytes, then silence -- probe) filled
     the concurrent cap forever and a legitimate
     client never got a hello reply, even with an
     idle bound set; a non-reading client likewise
     pinned its slot on a large reply write.
     Between-frame idle semantics (incl. the
     transaction pin) are unchanged. *)
  conn_timeout_s : float;
  (* Phase 229: committed plaintext length at the
     last checkpoint eviction, so residency eviction can
     run at the plain checkpoint threshold without
     forcing a whole reseal (see [commit]). *)
  mutable sealed_evict_mark : int;
  (* Phase 229: set at checkpoint eviction; the actual
     Gc.compact runs at the handler loop head, where
     the old resident db is no longer reachable from
     dispatch stack frames (compacting inside commit
     could not free it). *)
  mutable compact_pending : bool;
  (* Phase 252 group commit: queued single writes and
     the leader flag (exactly one handler thread drains
     the queue in batches; see [group_write]).  The
     counters back the [commit_stats] op: successful
     save-before-ack commits (all paths), group writes
     processed, largest group batch, checkpoint
     snapshots/evictions run. *)
  gc_m : Mutex.t;
  gc_c : Condition.t;
  gc_queue : gc_request Queue.t;
  mutable gc_leader : bool;
  mutable stat_commits : int;
  mutable stat_gc_writes : int;
  mutable stat_gc_max_batch : int;
  mutable stat_checkpoints : int;
  mutable stat_gc_apply_ms : int;
  mutable stat_gc_commit_ms : int;
  (* Phase 252: size of the last group batch; the
     gather pause below only arms when it exceeded
     one, i.e. concurrent writers are proven, so a
     lone sequential writer never pays it. *)
  mutable gc_last_batch : int;
  (* Phase 266: wall time until which write
     contention is considered proven (a write
     queued behind an active leader).  The gather
     pause arms on this too: with two sequential
     writers the phase-252 [gc_last_batch > 1]
     arm never fired (every batch drained one,
     the other writer arriving during the fsync),
     so mixed writer p50 was two fsyncs (~52ms
     at a ~27ms fsync) and [commit_stats] max
     batch stayed 1.  Guarded by [gc_m]. *)
  mutable gc_contended_until : float;
  (* Phase 252: single-flight flag for the deferred
     checkpoint thread (guarded by [gc_m]). *)
  mutable gc_checkpoint_running : bool;
  mutable stat_checkpoint_ms : int;
  (* Phase 253: journal tail size at the last
     deferred checkpoint action (reload-evict or
     snapshot); the checkpoint thread acts again
     only after the tail grows a threshold past
     it, so a reload-evicted tail does not retrigger
     eviction on every commit.  Only the
     single-flight checkpoint thread writes it. *)
  mutable gc_evict_mark : int;
  (* Phase 254/255: snapshot-generation read pool
     -- lazy loads of the acked file state, advanced
     incrementally by journal refresh.  Phase 254
     kept one generation, so concurrent readers
     serialized on its per-db lock (4 readers, no
     writers: p50 0.22-0.31ms against 0.053ms
     single-reader); the pool grows to
     [snap_pool_cap] generations only under
     contention (a reader that finds every
     generation busy), each with its own lock, and
     trims back before FTS ops so the FTS peak does
     not carry idle generations.  [snap_m] guards
     the pool list only, never a read. *)
  snap_m : Mutex.t;
  mutable snap_pool : snap_generation list;
  (* Phase 264: mount registry mirror for snapshot
     attached reads.  The live registry lives on
     [srv.db] behind its db lock (a commit holds
     that lock through fsync, so reading it there
     would queue the very reads this unqueues);
     attach/detach success updates this copy under
     [mounts_m], and a snapshot attached read
     copies it briefly and mirrors the files into
     its generation ([D.sync_snapshot_attachments]).
     Reload re-attaches the same set, so it needs
     no update; a mount a failed reload dropped
     fails the mirror sync and the read falls back
     to the locked path's exact error. *)
  mounts_m : Mutex.t;
  mutable mounts : D.attached_database list;
  (* Phase 256: FTS helper process delegation
     (see [fts_helper_call]).  [fts_helper_m]
     serializes helper use (one connection, the
     manager mutex in the helper serializes sync
     anyway); the fd/id are the live connection,
     [None] when no helper is connected. *)
  fts_helper_m : Mutex.t;
  mutable fts_helper_fd : Unix.file_descr option;
  mutable fts_helper_next_id : int;
  (* Phase 266: a prewarmed helper was spawned but
     not yet connected (see [fts_helper_call]'s
     [fts_prewarm]); until this wall time the next
     delegated op polls for its bind instead of
     spawning a second helper. *)
  mutable fts_helper_prewarm_until : float;
  (* Phase 268: frame id of an overlapped
     [fts_build] sent to the helper whose reply
     has not been read yet (the registry commit
     runs while the helper builds); the matching
     wait op drains it before the refresh reply.
     Guarded by [fts_helper_m] like the fd. *)
  mutable fts_build_pending : int option;
  (* Phase 269: indexes built in-process inside a
     transaction/batch/idem frame since the last
     commit.  Their sidecar persist carried no
     trust stat (the registry row was not acked
     file state), so the helper's first search
     re-synced the whole index (measured helper
     VmHWM ~49.7MiB on the 20k shape, two index
     generations live) on top of the daemon's own
     build peak.  [commit_gen] re-persists each
     with the post-commit trust stat
     ([Duck_fts.refresh], forced persist) after a
     successful commit; rollback/reload clears
     the list. *)
  mutable fts_built_inprocess : string list;
  (* Phase 277: [fts_create] inside a transaction /
     batch / idem frame no longer builds the index
     in-process (daemon VmHWM 26-29MiB on the 20k
     shape, phase 276).  The registry row is
     created in-frame exactly as before (source
     table/columns/tokenizer validated there), the
     refresh is recorded in [fts_pending_refresh]
     and delegated to the FTS helper at the ack
     point ([commit_gen] success, after the
     fsync), when the registry is acked file state
     the helper can load.  An in-frame search on a
     pending index builds in-process as before
     (read-your-writes on unacked rows) and moves
     the name to [fts_built_inprocess]; rollback /
     reload / batch failure clear or restore the
     list, and the flush re-checks the registry
     so a savepoint-rolled-back create is skipped.
     [fts_defer_refresh] is set only while the
     write lock is held by a transaction session
     or a batch/idem frame, so no other session's
     apply can observe it.  Refresh at the ack
     point is best-effort cache building: the
     registry is already durable, a failed build
     (e.g. source dropped later in the same
     frame) surfaces on first search exactly as a
     stale sidecar does, and must not misreport
     the durable write as failed.
     OPENCODE_DUCK_FTS_DEFER=off restores the
     in-process build (A/B / rollback). *)
  mutable fts_pending_refresh : string list;
  mutable fts_defer_refresh : bool;
  (* Phase 312: [Some msg] when a memory failure left
     in-memory state that could not be resynced to
     the acked file state; db ops are refused
     classified instead of serving or committing
     possibly-unacked mutations (see
     [recover_after_memory_failure]). *)
  mutable poisoned : string option;
}

let daemon_idle_timeout_s () =
  match Sys.getenv_opt "OPENCODE_DUCK_DAEMON_IDLE_MS" with
  | Some raw -> (
      match int_of_string_opt (String.trim raw) with
      | Some ms when ms > 0 ->
          Some (float_of_int (min ms 86_400_000) /. 1000.0)
      | _ -> None)
  | None -> None

(* Phase 311: see [conn_timeout_s] on the server
   record.  Invalid values keep the 60s default
   (phase 308 knob discipline); 0 is the explicit
   operator escape that restores unbounded
   frame/send waits. *)
let conn_timeout_s () =
  match Sys.getenv_opt "OPENCODE_DUCK_CONN_TIMEOUT_MS" with
  | Some raw -> (
      match int_of_string_opt (String.trim raw) with
      | Some 0 -> 0.0
      | Some ms when ms > 0 ->
          float_of_int (min ms 600_000) /. 1000.0
      | _ -> 60.0)
  | None -> 60.0

(* Exact classified message for the idle-close frame:
   the request that raced the close was never read by
   the handler, so retrying it once on a fresh
   connection/daemon cannot double-apply a write. *)
let idle_close_message =
  "daemon idle-close (request not processed; safe to retry)" 

let now_ms () = Int64.of_float (Unix.gettimeofday () *. 1000.0) (* phase 310: kv timestamps / lease expiry stay wall-clock; intervals use D.monotonic_now *)

(* Phase 302: does [<db>.serve.lock] still name the
   inode this daemon holds locked?  A deleted or
   replaced lock path means another daemon may now
   hold a fresh lock inode on the same database;
   writes refuse classified instead of acking into
   a split-brain (reads/ping still serve, restart
   the daemon to re-acquire). *)
let serve_lock_intact srv =
  match srv.lock_fd with
  | None -> true
  | Some fd -> (
      match Unix.stat (srv.db_path ^ ".serve.lock") with
      | st ->
          let held = Unix.fstat fd in
          st.Unix.st_ino = held.Unix.st_ino
          && st.Unix.st_dev = held.Unix.st_dev
      | exception Unix.Unix_error _ -> false)

let reload_core srv =
  match srv.sealed with
  | Some session ->
      if Sys.file_exists srv.db_path then
        match Duck_sealed.reload_work session srv.db_path with
        | Error _ as e -> e
        | Ok () -> (
            match
              D.load_classified
                (Duck_sealed.session_work_path session)
            with
            | Ok db ->
                srv.db <- db;
                srv.dirty <- false;
                Ok ()
            | Error _ as e -> e)
      else begin
        srv.db <- D.open_db ();
        ignore (D.kv_init srv.db);
        srv.dirty <- false;
        Ok ()
      end
  | None ->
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

(* Phase 210: [reload] resyncs memory to the last
   acked file state after a refused frame; mounts are
   part of that state, so re-attach them from their
   files (outside a transaction every acked attached
   write is already saved, so the files are the acked
   state).  A vanished mount file is an explicit io
   error and the mount is dropped visibly, never
   recreated as an empty database. *)
let reload_with srv core =
  srv.fts_built_inprocess <- [];
  srv.fts_pending_refresh <- [];
  let mounts = D.attached_databases srv.db in
  (* phase 212: the old db value is discarded below;
     drop its mounts first so sealed mounts' private
     work dirs are cleaned, then re-attach fresh
     sessions from the acked files *)
  D.drop_attachments srv.db;
  let result = match core srv with
  | Error _ as e -> e
  | Ok () ->
      let rec go = function
        | [] -> Ok ()
        | mount :: rest ->
            if not (Sys.file_exists mount.D.att_path) then
              err D.Io_error
                ("attached database file vanished: "
                 ^ mount.D.att_path)
            else
              (match
                 Duck_sealed.attach_mount srv.db
                   ~factors:srv.mount_factors
                   ~name:mount.D.att_name ~path:mount.D.att_path
                   ~read_only:mount.D.att_read_only ()
               with
               | Ok () -> go rest
               | Error _ as e -> e)
      in
      go mounts
  in
  (* Phase 280: re-attached sealed mounts live on new
     work files; refresh the mirror or snapshot reads
     would stat/load the dropped session's path *)
  let mounts = D.attached_databases srv.db in
  Mutex.lock srv.mounts_m;
  srv.mounts <- mounts;
  Mutex.unlock srv.mounts_m;
  result

(* Phase 301: a database file deleted / moved away
   under a live daemon must not reset memory to an
   empty database.  [reload_core]'s missing-file arm
   is the fresh-daemon start (no base established
   yet, nothing acked); once a base is established
   (plaintext [base_vanished], or a sealed session
   with a base) the same arm silently wiped every
   acked table
   from memory after the first refused write, so
   later ops answered [no such table] and a fresh
   create could ack an empty database over the
   loss.  Refuse the reload instead and keep serving
   the retained state: writes refuse classified at
   [save] (plaintext) or reseal from the work file
   (sealed, phase 286), and restoring the file lets
   the retry land.  Checked here, before
   [reload_with] drops attachments, so a vanished
   main file drops nothing. *)
let reload srv =
  let vanished =
    match srv.sealed with
    | Some session ->
        (* a fresh pinned-mode session has no base yet:
           the file legitimately does not exist until
           the first commit seals it *)
        Duck_sealed.session_has_base session
        && not (Sys.file_exists srv.db_path)
    | None -> D.base_vanished srv.db srv.db_path
  in
  (* Phase 302: same retention for an externally
     truncated/shrunk plaintext base.  Adopting the
     truncated file reset memory to an older state
     (acked journal rows gone, later writes acked
     on the truncated base) or failed corrupt with
     the refused op left in the journal (restore +
     retry duplicated it).  An external compaction
     also shrinks; indistinguishable by size, so
     adopting one is by daemon restart (stated
     bound).  Sealed keeps its contract: the work
     file carries the full state and a shrunk
     envelope fails authentication on reload. *)
  let shrunk =
    match srv.sealed with
    | Some _ -> false
    | None -> D.base_shrunk srv.db srv.db_path
  in
  if vanished then
    err D.Io_error
      ("database file vanished under the daemon: "
       ^ srv.db_path
       ^ "; in-memory state retained, restore the file \
          and retry")
  else if shrunk then
    err D.Io_error
      ("database file truncated/shrunk under the \
        daemon: "
       ^ srv.db_path
       ^ "; in-memory state retained, restore the file \
          and retry")
  else reload_with srv reload_core

(* Phase 229: sealed checkpoint eviction without
   reseal.  The work file already holds every acked
   byte (commit saved it and sealed the journal frame
   before this runs), so replacing the resident db
   with a fresh lazy load of the work file drops
   resident rows exactly like a plain checkpoint
   eviction, while the sealed file, its journal and
   the reseal threshold are untouched -- no unseal,
   no whole-file reseal, no write amplification.
   Mounts re-attach from their acked files, as in
   [reload].  Best effort at the call site: on error
   the caller keeps serving (the next commit retries;
   a failed re-attach is the same visible state
   [reload] would leave after a refused write). *)
let sealed_evict_reload srv session =
  reload_with srv (fun srv ->
      match
        D.load_classified
          (Duck_sealed.session_work_path session)
      with
      | Ok db ->
          srv.db <- db;
          srv.dirty <- false;
          Ok ()
      | Error _ as e -> e)

(* Phase 226: checkpoint threshold knob for the
   import peak/time sweep.  Default 256 KiB (phase
   225); OPENCODE_DUCK_CHECKPOINT_BYTES overrides
   within [16 KiB, 64 MiB], anything else keeps the
   default.  Read per commit so a sweep needs no
   restart; the value only moves when resident rows
   evict, never durability (ack still waits for the
   flush either way). *)
let checkpoint_threshold_bytes () =
  match Sys.getenv_opt "OPENCODE_DUCK_CHECKPOINT_BYTES" with
  | Some s -> (
      match int_of_string_opt s with
      | Some n when n >= 16 * 1024 && n <= 64 * 1024 * 1024 -> n
      | _ -> 256 * 1024)
  | None -> 256 * 1024

(* Phase 278: snapshot tail bound as a multiple of
   the checkpoint threshold (phase 253: reload-evict
   at 4x, snapshot rewrite at the bound; phase 255:
   the rewrite runs in the background, writers block
   only for the tail copy + fsyncs + reload, so the
   bound now prices crash-replay work and overlay
   residency against background snapshot frequency,
   not ack latency directly).  Default 16 pending
   the phase-278 A/B; OPENCODE_DUCK_CKPT_TAIL_MULT
   overrides within [4, 16] for the sweep. *)
let checkpoint_tail_mult () =
  match Sys.getenv_opt "OPENCODE_DUCK_CKPT_TAIL_MULT" with
  | Some s -> (
      match int_of_string_opt (String.trim s) with
      | Some n when n >= 4 && n <= 16 -> n
      | _ -> 16)
  | None -> 16

(* Phase 256: delegation body lives in Duck_cli
   (cold text pages in the daemon; idle VmHWM
   budget) and registers here at module init.
   [None] hook = in-process path.  Phase 277
   moved the ref above [commit_gen] so the ack
   point can flush deferred [fts_create]
   refreshes through the helper. *)
let fts_helper_hook :
    (server ->
     string ->
     string list ->
     (string list, D.classified_error) result option)
    ref =
  ref (fun _srv _op _args -> None)

(* Phase 277: flush deferred [fts_create]
   refreshes at an ack point (registry durable,
   [dirty] false, write lock held by the caller).
   Delegated to the helper; helper refusal /
   failure falls back to the in-process refresh
   + demote, and any build error is ignored --
   the index is a cache over the durable
   registry and first search re-syncs or
   surfaces the same error (see the server
   field comment).  Names whose registry row
   did not survive (savepoint rollback, drop in
   the same frame) are skipped. *)
let flush_fts_pending srv =
  match srv.fts_pending_refresh with
  | [] -> ()
  | names ->
      srv.fts_pending_refresh <- [];
      let live =
        match Duck_fts.defs srv.db with
        | Ok defs -> List.map (fun (n, _, _) -> n) defs
        | Error _ -> []
      in
      List.iter
        (fun name ->
          if List.mem name live then
            match !fts_helper_hook srv "fts_refresh" [ name ] with
            | Some (Ok _) -> ()
            | Some (Error _) | None ->
                ignore (Duck_fts.refresh srv.fts srv.db name);
                if Duck_fts.demote_materialized srv.fts then
                  srv.compact_pending <- true)
        names

(* Save-before-ack for writes; on save failure reload the
   last acked state so memory never diverges from disk.
   Phase 210: mounted writable schemas save first,
   then main.  Phase 214: the whole save is one
   cross-file two-phase commit ([D.save_all_classified])
   -- with two or more dirty files an intent log makes
   the commit atomic across files, so a crash mid-save
   recovers to all-old or all-new on reopen, never one
   of each; a failed participant save leaves the intent
   prepared and the reload below recovers it before
   re-attaching mounts.  The sealed main flush saves
   the plaintext work file then seals the commit; the
   ack still waits for the commit marker. *)
(* Phase 252: [commit_gen ~defer_checkpoint] is the
   group-commit form.  With [defer_checkpoint] on a
   plaintext main the ack path is the journal append +
   fsync alone (the write is durable at that point,
   exactly as an append below the checkpoint threshold
   always was); a checkpoint snapshot the tail now owes
   is reported as the second component instead of
   running inside the ack, and a background thread
   runs it after delivery, at a sustained idle point
   or the 4x tail bound (phase 253: reload-evict
   there, snapshot at 16x; see [group_write]).
   Sealed mains
   keep the existing in-commit eviction/reseal rhythm
   and never report a deferred checkpoint.  Every
   other caller uses [commit], unchanged. *)
let commit_gen_body srv ~defer_checkpoint =
  (* Phase 225 memory: checkpoint threshold 256 KiB of
     journal (was 1 MiB), with the checkpoint folded
     into the save itself (one fsync, see
     Duck_db.save_checkpoint_evict_classified), so a
     bulk import evicts resident rows every 256 KiB
     instead of every 1 MiB without paying a second
     data flush per checkpoint.  [checkpointed]
     records that the main flush already evicted, so
     the post-save checkpoint below is only the sealed
     path and a retry for a tail the flush left. *)
  let checkpointed = ref false in
  let checkpoint_due = ref false in
  let main_flush () =
    match srv.sealed with
    | None when defer_checkpoint ->
        D.save_classified srv.db srv.db_path
    | None -> (
        match
          D.save_checkpoint_evict_classified srv.db
            srv.db_path ~threshold_bytes:(checkpoint_threshold_bytes ())
        with
        | Ok did ->
            checkpointed := did;
            if did then
              srv.stat_checkpoints <-
                srv.stat_checkpoints + 1;
            Ok ()
        | Error _ as e -> e)
    | Some session -> (
        match
          D.save_classified srv.db
            (Duck_sealed.session_work_path session)
        with
        | Error _ as e -> e
        | Ok () -> Duck_sealed.commit_work session srv.db_path)
  in
  (* Phase 277: prewarm the helper while the
     commit fsync runs, so the deferred refresh
     flush below does not pay exec+bind serially
     (same overlap as the plain fts_create path;
     the build itself still starts post-commit,
     from acked state). *)
  if srv.fts_pending_refresh <> [] then
    ignore (!fts_helper_hook srv "fts_prewarm" []);
  let saved =
    D.save_all_classified srv.db ~main_path:srv.db_path
      ~main_opaque:(srv.sealed <> None) ~main_flush
  in
  match saved with
  | Ok () ->
      srv.dirty <- false;
      srv.stat_commits <- srv.stat_commits + 1;
      (* Phase 219: bound bulk-write residency.  Once the
         journal tail crosses 1 MiB, compact it into the
         snapshot and evict resident rows before the ack,
         so a long import's daemon peak is one journal
         chunk, not the whole table (sqlite's WAL
         checkpoint analogue).  Best effort: the write is
         already durable, so a checkpoint failure must not
         misreport it as failed -- the next commit retries.
         Phase 220: sealed mains evicted only at the
         sealed journal's reseal threshold.  Phase 229
         decouples the two: residency eviction runs at
         the plain checkpoint threshold by lazy reload
         of the work file (no reseal), and the reseal
         threshold governs whole reseals alone. *)
      let compact_heap () =
        (* Eviction freed the resident rows but the major
           heap keeps the pages; compact so a long-lived
           daemon's idle RSS falls back toward baseline.
           Phase 229: only mark pending here -- inside
           commit the old db is still reachable from
           dispatch frames, so compacting now cannot
           return its pages (sealed eviction measured
           13.8MiB plateau); handle_client compacts at
           the loop head on a shallow stack. *)
        srv.compact_pending <- true
      in
      (match srv.sealed with
       | Some session ->
           let frames, bytes =
             Duck_sealed.session_journal_stats session
           in
           let max_frames, max_bytes =
             Duck_sealed.journal_compaction_limits session
           in
           let committed =
             Duck_sealed.session_committed_len session
           in
           if committed < srv.sealed_evict_mark then
             (* work file shrank (snapshot rewrite) *)
             srv.sealed_evict_mark <- committed;
           if frames >= max_frames || bytes >= max_bytes then begin
             srv.sealed_evict_mark <- committed;
             (match
                D.checkpoint_evict_classified srv.db
                  (Duck_sealed.session_work_path session)
                  ~threshold_bytes:0
              with
              | Ok true -> (
                  match
                    Duck_sealed.commit_work session srv.db_path
                  with
                  | Ok () ->
                      srv.stat_checkpoints <-
                        srv.stat_checkpoints + 1;
                      compact_heap ()
                  | Error _ -> ())
              | _ -> ())
           end
           else if
             committed - srv.sealed_evict_mark
             >= checkpoint_threshold_bytes ()
           then begin
             (* Phase 229 decoupling: evict residency at
                the plain checkpoint threshold (default
                256 KiB of sealed journal) by lazy
                reload of the work file; the reseal
                threshold above (default 8 MiB / 1024
                frames) still governs whole reseals
                alone.  Before this, a sealed daemon
                held up to one reseal-threshold of
                written rows between reseals. *)
             srv.sealed_evict_mark <- committed;
             match sealed_evict_reload srv session with
             | Ok () ->
                 srv.stat_checkpoints <-
                   srv.stat_checkpoints + 1;
                 compact_heap ()
             | Error _ -> ()
           end
       | None ->
           if !checkpointed then compact_heap ()
           else if defer_checkpoint then begin
             (* ack first; the checkpoint thread runs
                at a sustained idle point / hard bound
                after delivery *)
             let _frames, tail_bytes = D.journal_stats srv.db in
             if tail_bytes >= checkpoint_threshold_bytes ()
             then checkpoint_due := true
           end
           else
             match
               D.checkpoint_evict_classified srv.db
                 srv.db_path ~threshold_bytes:(checkpoint_threshold_bytes ())
             with
             | Ok true ->
                 srv.stat_checkpoints <-
                   srv.stat_checkpoints + 1;
                 compact_heap ()
             | _ -> ());
      (* phase 269: indexes built in-process in a
         txn/batch/idem frame re-persist with the
         post-commit trust stat so the helper
         trusts the sidecar instead of re-syncing
         the whole index on first search.  Best
         effort: the write is already durable and
         a failed re-persist only costs the helper
         its old re-sync. *)
      (match srv.fts_built_inprocess with
       | [] -> ()
       | names ->
           srv.fts_built_inprocess <- [];
           List.iter
             (fun name ->
               ignore
                 (Duck_fts.refresh srv.fts srv.db name))
             names;
           (* phase 270: the daemon's materialized
              copy demotes to the lazy sidecar
              form now that the trust re-persist
              landed; searches delegate to the
              helper, and an in-process fallback
              re-decodes lazily instead of
              retaining the build peak (daemon
              Pss ~22.4MiB on the 20k shape).
              Compact at the handler loop head,
              where the index is unreachable. *)
           if Duck_fts.demote_materialized srv.fts then
             srv.compact_pending <- true);
      (* Phase 277: deferred txn/batch/idem
         fts_create refreshes delegate now that
         the registry is acked file state. *)
      flush_fts_pending srv;
      (Ok (), !checkpoint_due)
  | Error _ as e ->
      ignore (reload srv);
      (e, false)

(* Phase 302: a transaction/batch frame applied
   before the serve lock was deleted/replaced
   reaches commit without the dispatch pre-check;
   refuse here too rather than ack into a possible
   split-brain.  No reload: memory is retained for
   a restart to sort out, exactly as the dispatch
   refusal leaves it. *)
let commit_gen srv ~defer_checkpoint =
  if not (serve_lock_intact srv) then
    ( err D.Other_error
        "save: serve lock vanished/replaced under us \
         (lock file deleted or replaced; another \
         daemon may be serving); journal retained, \
         restart the daemon and retry",
      false )
  else commit_gen_body srv ~defer_checkpoint

let commit srv = fst (commit_gen srv ~defer_checkpoint:false)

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

(* Phase 224 memory: the lease value was the standalone
   duck binary's only [Json] use (236 frame
   descriptors plus the module's code/frametable
   pages).  This is a hand parser for exactly the
   lease shape with [Json.parse]'s JSONC semantics
   preserved: BOM, // and /* */ comments, trailing
   commas, string escapes including \u surrogate
   pairs (lone surrogates become U+FFFD), the number
   grammar, duplicate keys last-wins, the 512 nesting
   cap, and trailing-content refusal.  The whole
   document is validated; only the top-level [owner]
   string and [until] number are captured.  Anything
   else is [Lease_invalid], as before. *)
exception Lease_parse_error

let lease_parse raw =
  let len = String.length raw in
  let pos = ref 0 in
  let fail () = raise Lease_parse_error in
  let peek_is c = !pos < len && raw.[!pos] = c in
  let rec skip () =
    if
      !pos = 0 && len >= 3 && raw.[0] = '\xef' && raw.[1] = '\xbb'
      && raw.[2] = '\xbf'
    then begin
      pos := 3;
      skip ()
    end
    else if peek_is ' ' || peek_is '\t' || peek_is '\n' || peek_is '\r'
    then begin
      incr pos;
      skip ()
    end
    else if peek_is '/' && !pos + 1 < len && raw.[!pos + 1] = '/' then begin
      while !pos < len && raw.[!pos] <> '\n' do
        incr pos
      done;
      skip ()
    end
    else if peek_is '/' && !pos + 1 < len && raw.[!pos + 1] = '*' then begin
      pos := !pos + 2;
      let rec scan () =
        if !pos + 1 >= len then fail ()
        else if raw.[!pos] = '*' && raw.[!pos + 1] = '/' then
          pos := !pos + 2
        else begin
          incr pos;
          scan ()
        end
      in
      scan ();
      skip ()
    end
  in
  let expect c =
    if peek_is c then incr pos else fail ()
  in
  let utf8_encode buf code =
    if code < 0x80 then Buffer.add_char buf (Char.chr code)
    else if code < 0x800 then begin
      Buffer.add_char buf (Char.chr (0xC0 lor (code lsr 6)));
      Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3F)))
    end
    else if code < 0x10000 then begin
      Buffer.add_char buf (Char.chr (0xE0 lor (code lsr 12)));
      Buffer.add_char buf
        (Char.chr (0x80 lor ((code lsr 6) land 0x3F)));
      Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3F)))
    end
    else begin
      Buffer.add_char buf (Char.chr (0xF0 lor (code lsr 18)));
      Buffer.add_char buf
        (Char.chr (0x80 lor ((code lsr 12) land 0x3F)));
      Buffer.add_char buf
        (Char.chr (0x80 lor ((code lsr 6) land 0x3F)));
      Buffer.add_char buf (Char.chr (0x80 lor (code land 0x3F)))
    end
  in
  let parse_hex4 () =
    if !pos + 4 > len then fail ();
    let value = ref 0 in
    for i = 0 to 3 do
      let digit =
        match raw.[!pos + i] with
        | '0' .. '9' -> Char.code raw.[!pos + i] - Char.code '0'
        | 'a' .. 'f' -> Char.code raw.[!pos + i] - Char.code 'a' + 10
        | 'A' .. 'F' -> Char.code raw.[!pos + i] - Char.code 'A' + 10
        | _ -> fail ()
      in
      value := (!value * 16) + digit
    done;
    pos := !pos + 4;
    !value
  in
  let parse_string () =
    expect '"';
    let buf = Buffer.create 32 in
    let rec loop () =
      let start = !pos in
      while
        !pos < len
        &&
        let c = raw.[!pos] in
        c <> '"' && c <> '\\' && Char.code c >= 0x20
      do
        incr pos
      done;
      if !pos > start then
        Buffer.add_substring buf raw start (!pos - start);
      if !pos >= len then fail ()
      else
        match raw.[!pos] with
        | '"' ->
            incr pos;
            Buffer.contents buf
        | '\\' ->
            incr pos;
            if !pos >= len then fail ();
            let esc = raw.[!pos] in
            incr pos;
            (match esc with
             | '"' -> Buffer.add_char buf '"'
             | '\\' -> Buffer.add_char buf '\\'
             | '/' -> Buffer.add_char buf '/'
             | 'b' -> Buffer.add_char buf '\b'
             | 'f' -> Buffer.add_char buf '\012'
             | 'n' -> Buffer.add_char buf '\n'
             | 'r' -> Buffer.add_char buf '\r'
             | 't' -> Buffer.add_char buf '\t'
             | 'u' ->
                 let code = parse_hex4 () in
                 if code >= 0xD800 && code <= 0xDBFF then begin
                   if
                     !pos + 1 < len && raw.[!pos] = '\\'
                     && raw.[!pos + 1] = 'u'
                   then begin
                     pos := !pos + 2;
                     let low = parse_hex4 () in
                     if low >= 0xDC00 && low <= 0xDFFF then
                       utf8_encode buf
                         (0x10000 + ((code - 0xD800) lsl 10)
                          + (low - 0xDC00))
                     else utf8_encode buf 0xFFFD
                   end
                   else utf8_encode buf 0xFFFD
                 end
                 else if code >= 0xDC00 && code <= 0xDFFF then
                   utf8_encode buf 0xFFFD
                 else utf8_encode buf code
             | _ -> fail ());
            loop ()
        | _ -> fail ()
    in
    loop ()
  in
  let parse_number () =
    let start = !pos in
    let digit_at i = i < len && raw.[i] >= '0' && raw.[i] <= '9' in
    if peek_is '-' then incr pos;
    (if !pos >= len then fail ()
     else
       match raw.[!pos] with
       | '0' -> incr pos
       | '1' .. '9' ->
           while digit_at !pos do
             incr pos
           done
       | _ -> fail ());
    if peek_is '.' then begin
      incr pos;
      if not (digit_at !pos) then fail ();
      while digit_at !pos do
        incr pos
      done
    end;
    (match if !pos >= len then '\000' else raw.[!pos] with
     | 'e' | 'E' ->
         incr pos;
         if peek_is '+' || peek_is '-' then incr pos;
         if not (digit_at !pos) then fail ();
         while digit_at !pos do
           incr pos
         done
     | _ -> ());
    String.sub raw start (!pos - start)
  in
  let parse_literal word =
    if
      !pos + String.length word <= len
      && String.sub raw !pos (String.length word) = word
    then pos := !pos + String.length word
    else fail ()
  in
  (* captured top-level fields; [None] = absent or the
     wrong JSON type, exactly the old assoc outcome *)
  let owner = ref None in
  let until = ref None in
  let rec value depth top =
    if depth > 512 then fail ();
    skip ();
    if !pos >= len then fail ()
    else
      match raw.[!pos] with
      | '{' -> object_ depth top
      | '[' -> array depth
      | '"' -> `Str (parse_string ())
      | 't' ->
          parse_literal "true";
          `Other
      | 'f' ->
          parse_literal "false";
          `Other
      | 'n' ->
          parse_literal "null";
          `Other
      | '-' | '0' .. '9' -> `Num (parse_number ())
      | _ -> fail ()
  and array depth =
    expect '[';
    skip ();
    if peek_is ']' then begin
      incr pos;
      `Other
    end
    else begin
      let rec items () =
        ignore (value (depth + 1) false);
        skip ();
        if !pos >= len then fail ()
        else
          match raw.[!pos] with
          | ',' ->
              incr pos;
              skip ();
              if peek_is ']' then incr pos else items ()
          | ']' -> incr pos
          | _ -> fail ()
      in
      items ();
      `Other
    end
  and object_ depth top =
    expect '{';
    skip ();
    if peek_is '}' then begin
      incr pos;
      `Other
    end
    else begin
      let rec fields () =
        skip ();
        let key =
          if peek_is '"' then parse_string () else fail ()
        in
        skip ();
        expect ':';
        let v = value (depth + 1) false in
        if top then begin
          if key = "owner" then
            owner :=
              (match v with `Str s -> Some s | _ -> None);
          if key = "until" then
            until :=
              (match v with `Num n -> Some n | _ -> None)
        end;
        skip ();
        if !pos >= len then fail ()
        else
          match raw.[!pos] with
          | ',' ->
              incr pos;
              skip ();
              if peek_is '}' then incr pos else fields ()
          | '}' -> incr pos
          | _ -> fail ()
      in
      fields ();
      `Other
    end
  in
  try
    skip ();
    let top_object = peek_is '{' in
    ignore (value 0 top_object);
    skip ();
    if !pos <> len then fail ();
    if not top_object then None
    else
      match (!owner, !until) with
      | Some owner, Some until -> (
          match Int64.of_string_opt until with
          | Some until -> Some (owner, until)
          | None -> None)
      | _ -> None
  with Lease_parse_error -> None

let lease_state db key =
  match D.kv_get_classified db key with
  | Error _ as e -> e
  | Ok None -> Ok Lease_absent
  | Ok (Some raw) -> (
      match lease_parse raw with
      | Some (owner, until) -> Ok (Lease (owner, until))
      | None -> Ok Lease_invalid)

let lease_write srv key owner until =
  (* byte-identical to the old [Json.to_string] of the
     two-field object, escape rules included *)
  let buf = Buffer.create 64 in
  Buffer.add_string buf "{\"owner\":";
  Buffer.add_char buf '"';
  String.iter
    (fun c ->
      match c with
      | '"' -> Buffer.add_string buf "\\\""
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | '\b' -> Buffer.add_string buf "\\b"
      | '\012' -> Buffer.add_string buf "\\f"
      | c when Char.code c < 0x20 ->
          Buffer.add_string buf
            (Printf.sprintf "\\u%04x" (Char.code c))
      | c -> Buffer.add_char buf c)
    owner;
  Buffer.add_string buf "\",\"until\":";
  Buffer.add_string buf (Int64.to_string until);
  Buffer.add_char buf '}';
  let value = Buffer.contents buf in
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

(* FTS (phase 195): registry table [_duck_fts]
   (name, src_table, src_column), FTS5-create
   analogue, backed by Duck_fts: a persistent
   posting index in the [<db>.ftsidx] sidecar
   (fingerprint-checked, rebuilt when corrupt or
   stale), incrementally diffed against the live
   source rows on every use, ranked with FTS5 bm25.
   [fts_search] keeps the phase-180 payload shape
   with positive bm25-magnitude scores in bm25
   order; [fts_bm25] returns the sqlite-signed
   bm25 score itself; [fts_stats] reports
   [docs; terms; last_added; last_removed; source;
   persisted] so clients can see incremental sync
   vs sidecar load vs rebuild.  Search runs under
   the shared read lock; the manager mutex
   serializes index sync/persist between readers,
   and the exclusive write lock keeps the source
   snapshot stable.  Phase 203: the registry column
   may be a comma-separated list (multi-column
   index) and [fts_search]/[fts_bm25] take an
   optional fifth weights argument (comma-separated
   per-column bm25 weights); the query grammar is
   the FTS5 shape (AND/OR/NOT/NEAR/parentheses).
   Phase 206: [fts_create] takes an optional
   fourth tokenizer argument ([porter] /
   [unicode61] specs; phase 207 adds [ascii] /
   [trigram] specs, phase 208 unicode61
   options) and [fts_stats] appends the
   tokenizer as a trailing field.  Phase 215:
   a new bare registration (three-argument or
   bare [unicode61]/[porter] fourth argument)
   is sqlite's rd1 default, while a pre-215
   legacy index keeps rd2 (its [fts_stats]
   trailing field reads the explicit rd2 spec)
   until drop + recreate.  Honest bounds in
   Duck_fts: sidecar persist best-effort. *)
let fts_weights_of_string spec =
  if spec = "" then Ok []
  else
    let parts = String.split_on_char ',' spec in
    let rec go acc = function
      | [] -> Ok (List.rev acc)
      | part :: rest -> (
          match float_of_string_opt part with
          | Some w
            when classify_float w <> FP_nan
                 && classify_float w <> FP_infinite ->
              go (w :: acc) rest
          | _ -> other ("bad fts weights: " ^ spec))
    in
    go [] parts

let fts_payload_mgr mgr db name query limit signed weights =
  match
    Duck_fts.search_weighted mgr db name query limit weights
  with
  | Error _ as e -> e
  | Ok (ncols, hits) ->
      Ok
        (string_of_int (List.length hits)
         :: string_of_int ncols
         :: List.concat_map
              (fun (score, row) ->
                Printf.sprintf "%.10g"
                  (if signed then score else -.score)
                :: List.map cell_to_field row)
              hits)

(* Phase 205: snippet/highlight payloads share the
   fts_bm25 shape plus a trailing text field per
   hit: [count; ncols; (score; cells...; text)...],
   sqlite-signed scores in bm25 order. *)
let fts_text_payload result =
  match result with
  | Error _ as e -> e
  | Ok (ncols, hits) ->
      Ok
        (string_of_int (List.length hits)
         :: string_of_int ncols
         :: List.concat_map
              (fun (score, row, text) ->
                Printf.sprintf "%.10g" score
                :: (List.map cell_to_field row @ [ text ]))
              hits)

let fts_stats_payload_mgr mgr db name =
  match Duck_fts.stats mgr db name with
  | Error _ as e -> e
  | Ok s ->
      Ok
        [ string_of_int s.Duck_fts.docs;
          string_of_int s.Duck_fts.terms;
          string_of_int s.Duck_fts.last_added;
          string_of_int s.Duck_fts.last_removed;
          s.Duck_fts.source;
          (if s.Duck_fts.persisted then "1" else "0");
          Duck_fts.string_of_tokenizer s.Duck_fts.tokenizer ]

let fts_payload srv name query limit signed weights =
  fts_payload_mgr srv.fts srv.db name query limit signed weights

let fts_stats_payload srv name =
  fts_stats_payload_mgr srv.fts srv.db name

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
                                      (* phase 218: streamed
                                         scan, only wanted
                                         first matches kept *)
                                      let wanted =
                                        Hashtbl.create 256
                                      in
                                      List.iter
                                        (fun tuple ->
                                          Hashtbl.replace wanted
                                            (encode_fields
                                               (List.map
                                                  cell_to_field
                                                  tuple))
                                            ())
                                        tuples;
                                      let tbl =
                                        Hashtbl.create 256
                                      in
                                      match
                                        D.fold_rows_classified db
                                          table ()
                                          (fun () row ->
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
                                              Hashtbl.mem wanted
                                                key
                                              && not
                                                   (Hashtbl.mem
                                                      tbl key)
                                            then
                                              Hashtbl.add tbl key
                                                row)
                                      with
                                      | Error _ as e -> e
                                      | Ok () ->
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

(* Phase 196 batch existence / row-hash reads (core
   in Duck_lookup, shared with the embedded twin).
   [row_exists_many table nkeys col... ntuples
   (cell... per tuple)] -> [ntuples; "0"/"1"...];
   [lookup_many] same args -> [ntuples; per tuple
   "0" | "1" hash] (MD5 hex of the canonical cell
   encoding, see Duck_lookup); [list_key_hashes table
   nkeys col... [offset limit]] -> [total; returned;
   nkeys; per row keycells... hash] in row order,
   duplicate keys kept, default page offset 0 /
   limit Duck_lookup.max_page.  Absent keys never
   fabricate a row/hash; request order and duplicates
   preserved; unknown table/column keep the existing
   [other] messages verbatim; zero key columns, bad
   cells, truncated frames and over-cap tuple/page
   counts are refused [other].  All read ops (shared
   lock), batchable, transaction-usable. *)
let batch_lookup_args op table nkeys_s rest =
  match int_of_string_opt nkeys_s with
  | None -> other ("bad " ^ op ^ " nkeys: " ^ nkeys_s)
  | Some nkeys ->
      if nkeys < 1 || List.length rest < nkeys + 1 then
        other (op ^ " needs nkeys cols then ntuples")
      else
        let rec take n acc = function
          | [] -> (List.rev acc, [])
          | x :: xs ->
              if n = 0 then (List.rev acc, x :: xs)
              else take (n - 1) (x :: acc) xs
        in
        let key_cols, rest = take nkeys [] rest in
        (match rest with
         | [] -> other (op ^ " needs ntuples")
         | ntuples_s :: cell_fields -> (
             match int_of_string_opt ntuples_s with
             | None -> other ("bad " ^ op ^ " ntuples: " ^ ntuples_s)
             | Some ntuples ->
                 if
                   ntuples < 0
                   || ntuples > Duck_lookup.max_tuples
                   || List.length cell_fields <> ntuples * nkeys
                 then other (op ^ " tuple count mismatch or over cap")
                 else
                   match cells_of_fields cell_fields with
                   | Error _ as e -> e
                   | Ok cells ->
                       let rec tuples acc cells =
                         if cells = [] then List.rev acc
                         else
                           let tuple, rest = take nkeys [] cells in
                           tuples (tuple :: acc) rest
                       in
                       Ok (table, key_cols, tuples [] cells)))

let exists_many_op db table nkeys_s rest =
  match batch_lookup_args "row_exists_many" table nkeys_s rest with
  | Error _ as e -> e
  | Ok (table, key_cols, tuples) ->
      Result.map
        (fun flags ->
          string_of_int (List.length flags)
          :: List.map (fun b -> if b then "1" else "0") flags)
        (Duck_lookup.exists_many db table key_cols tuples)

let lookup_many_op db table nkeys_s rest =
  match batch_lookup_args "lookup_many" table nkeys_s rest with
  | Error _ as e -> e
  | Ok (table, key_cols, tuples) ->
      Result.map
        (fun hashes ->
          string_of_int (List.length hashes)
          :: List.concat_map
               (function
                 | None -> [ "0" ]
                 | Some hash -> [ "1"; hash ])
               hashes)
        (Duck_lookup.lookup_many db table key_cols tuples)

let list_key_hashes_op db table nkeys_s rest =
  match int_of_string_opt nkeys_s with
  | None -> other ("bad list_key_hashes nkeys: " ^ nkeys_s)
  | Some nkeys ->
      if nkeys < 1 || List.length rest < nkeys then
        other "list_key_hashes needs nkeys cols"
      else
        let rec take n acc = function
          | [] -> (List.rev acc, [])
          | x :: xs ->
              if n = 0 then (List.rev acc, x :: xs)
              else take (n - 1) (x :: acc) xs
        in
        let key_cols, rest = take nkeys [] rest in
        let page =
          match rest with
          | [] -> Ok (0, Duck_lookup.max_page)
          | [ offset_s; limit_s ] -> (
              match
                (int_of_string_opt offset_s, int_of_string_opt limit_s)
              with
              | Some offset, Some limit -> Ok (offset, limit)
              | _ -> other "bad list_key_hashes offset/limit")
          | _ -> other "list_key_hashes page needs offset and limit"
        in
        (match page with
         | Error _ as e -> e
         | Ok (offset, limit) ->
             Result.map
               (fun (total, entries) ->
                 string_of_int total
                 :: string_of_int (List.length entries)
                 :: string_of_int nkeys
                 :: List.concat_map
                      (fun (key_cells, hash) ->
                        List.map cell_to_field key_cells @ [ hash ])
                      entries)
               (Duck_lookup.list_key_hashes db table key_cols ~offset
                  ~limit))

(* Phase 210 attach guard: canonical form for the
   served-main-file comparison (the embedded
   base-path check only fires once main has been
   saved/loaded from that path). *)
let canon_path path =
  match Unix.realpath path with
  | real -> real
  | exception Unix.Unix_error _ -> (
      let dir = Filename.dirname path in
      match Unix.realpath dir with
      | real -> Filename.concat real (Filename.basename path)
      | exception Unix.Unix_error _ -> path)

let apply_op_attach srv name path read_only =
  let served =
    srv.db_path
    :: (match srv.sealed with
        | Some session -> [ Duck_sealed.session_work_path session ]
        | None -> [])
  in
  if
    List.exists
      (fun p ->
        canon_path p = canon_path path
        || D.windows_path_key (canon_path p)
           = D.windows_path_key (canon_path path))
      served
  then other ("database file already attached: " ^ path)
  else
    Result.map
      (fun () -> [])
      (Duck_sealed.attach_mount srv.db
         ~factors:srv.mount_factors ~name ~path ~read_only ())

(* One generic-layer op against the in-memory db.
   Returns payload fields; writes only mark [dirty] --
   the caller decides when to save (single op: now;
   batch: once at frame end). *)
(* Phase 251: the daemon binary runs with RSS-first
   GC tuning (minor heap 2k words, space_overhead 7;
   see bin/duck_main.ml), which makes allocation-
   heavy FTS evaluation several times slower than
   the embedded path (about 40ms vs 8ms per phrase
   search on the 20k-doc bench shape; s=32k/o=20
   measured about 14ms, host-default GC about 8ms).
   The FTS index resident set already dwarfs the
   GC headroom, so on the first fts_* op -- and
   only when the process still carries the daemon
   tuning signature, never in a host process with
   its own GC settings -- raise the minor heap and
   space overhead once.  Non-FTS daemon RSS and
   the idle/point budgets are untouched.
   Phase 261: 32k/20 -> 64k/30.  Measured on the
   20k-doc delegated-create shape: 32k/20 create
   ~410-440ms, tree ~28.6MB after idle compact,
   helper peak ~34.8MB; 64k/30 create ~370-400ms,
   tree ~29.3MB, helper peak ~35.9MB, ryw back
   under 2ms; 128k/40 create ~325-355ms but tree
   ~31.9MB and helper peak ~40.6MB; host-default
   256k/80 create ~276-293ms but tree ~40MB.
   64k/30 is the point where build gains stop
   paying for themselves in burst RSS.
   Phase 263: 64k/30 -> 64k/20.  The build
   allocation cuts (streaming segment fold,
   seen arena, digest framing, posting growth
   estimate) moved the tradeoff: at 64k/30 the
   compacted heap target (live x 1.3) kept the
   helper steady RSS about 4MB over the phase-
   262 shape, while 64k/20 measured create
   ~230-256ms, tree ~27.4MB, helper peak
   ~28.0-28.2MB on the same shape; 64k/15 and
   64k/25 peaks were higher in the same A/B.
   Phase 265: 64k/20 -> 64k/40.  After the
   phase-264/265 allocation cuts, interleaved
   A/B on the delegated-create shape measured
   64k/40 create median ~194ms vs 64k/20 ~219ms
   and 64k/30 ~213ms, peak tree ~31.0-31.3MB
   vs ~32.0-32.2MB at 64k/20 (the tighter
   overhead compacts more often and its
   transient sets the peak), at the cost of
   steady tree ~30.0MB vs ~29.1MB.  Build and
   peak are the lagging items; steady pays. *)
let fts_gc_bumped = ref false

let maybe_bump_fts_gc op =
  if
    (not !fts_gc_bumped)
    && String.length op >= 4
    && String.sub op 0 4 = "fts_"
  then begin
    fts_gc_bumped := true;
    let gc = Gc.get () in
    if gc.Gc.minor_heap_size <= 4096 && gc.Gc.space_overhead <= 10
    then begin
      (* Phase 264: operator A/B knob for the
         helper GC point (default 64k/40 since
         phase 265).  Out-of-range values keep
         the default. *)
      let knob name lo hi default =
        match Sys.getenv_opt name with
        | Some raw -> (
            match int_of_string_opt (String.trim raw) with
            | Some n when n >= lo && n <= hi -> n
            | _ -> default)
        | None -> default
      in
      Gc.set
        { gc with
          Gc.minor_heap_size =
            knob "OPENCODE_DUCK_FTS_GC_MINOR" 4096 1048576
              65536;
          Gc.space_overhead =
            knob "OPENCODE_DUCK_FTS_GC_OVERHEAD" 5 200 40 }
    end
  end

(* Phase 257: [fts_create] split into registry
   create and index refresh so [dispatch] can
   save the registry (fsync, the ack durability
   point) and then delegate the refresh build
   to the FTS helper instead of building a large
   index in the daemon.  [~refresh:false] returns
   [(changed, name)]; phase 277 reuses it for
   transaction/batch/idem frames, whose refresh
   defers to the ack point. *)
let fts_create_apply srv db args ~refresh =
  let created =
    match args with
    | [ name; table; column ] ->
        Result.map
          (fun changed -> (changed, name))
          (Duck_fts.create db name table column)
    | [ name; table; column; tokenizer ] ->
        Result.map
          (fun changed -> (changed, name))
          (Duck_fts.create_with_tokenizer db name table
             column tokenizer)
    | _ -> other "bad fts_create arguments"
  in
  match created with
  | Error _ as e -> e
  | Ok (changed, name) ->
      if changed then srv.dirty <- true;
      if not refresh then Ok (changed, name)
      else
        Result.map
          (fun () -> (changed, name))
          (Duck_fts.refresh srv.fts db name)

(* Phase 277: an in-frame search-class op on a
   pending (deferred-refresh) index builds it
   in-process via the ordinary ensure path --
   read-your-writes on unacked rows cannot
   delegate -- so move the name to the
   built-in-process list (post-commit trust
   re-persist) and off the pending list.  Only
   the live db value carries pending names;
   snapshot generations never see them. *)
let note_fts_use srv db name =
  if db == srv.db && List.mem name srv.fts_pending_refresh
  then begin
    srv.fts_pending_refresh <-
      List.filter (fun n -> n <> name) srv.fts_pending_refresh;
    if not (List.mem name srv.fts_built_inprocess) then
      srv.fts_built_inprocess <-
        name :: srv.fts_built_inprocess
  end

(* Phase 254: [db] is explicit so snapshot-generation
   reads (see [dispatch]) can run the same op code
   against a cached lazy load of the acked file state
   instead of [srv.db].  Write ops are only ever
   called with [srv.db] under the write lock; the
   snapshot path admits read ops only, so [srv.dirty]
   is never touched through a snapshot. *)
let apply_op_db srv db op args =
  maybe_bump_fts_gc op;
  (match (op, args) with
   | ( "fts_search" | "fts_bm25" | "fts_snippet"
     | "fts_highlight" | "fts_stats" ),
     name :: _ ->
       note_fts_use srv db name
   | _ -> ());
  match (op, args) with
  | "ping", [] -> Ok [ "pong" ]
  | "commit_stats", [] ->
      (* Phase 252 observability: [commits; group writes;
         max group batch; checkpoints; apply_ms;
         commit_ms; checkpoint_ms] since serve start.
         Commits count every successful save-before-ack
         (all paths); the group counters only count
         [group_write] batches, so a concurrent-write
         segment's commits-vs-writes ratio is the group
         commit evidence. *)
      Ok
        [ string_of_int srv.stat_commits;
          string_of_int srv.stat_gc_writes;
          string_of_int srv.stat_gc_max_batch;
          string_of_int srv.stat_checkpoints;
          string_of_int srv.stat_gc_apply_ms;
          string_of_int srv.stat_gc_commit_ms;
          string_of_int srv.stat_checkpoint_ms ]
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
  | "row_exists_many", table :: nkeys_s :: rest ->
      exists_many_op db table nkeys_s rest
  | "lookup_many", table :: nkeys_s :: rest ->
      lookup_many_op db table nkeys_s rest
  | "list_key_hashes", table :: nkeys_s :: rest ->
      list_key_hashes_op db table nkeys_s rest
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
  | "fts_create", ([ _; _; _ ] | [ _; _; _; _ ])
    when srv.fts_defer_refresh && db == srv.db
         && not (D.env_is_off "OPENCODE_DUCK_FTS_DEFER") ->
      (* Phase 277: transaction / batch / idem
         frame -- registry only in-frame, refresh
         deferred to the ack point and delegated
         (see [flush_fts_pending]). *)
      (match fts_create_apply srv db args ~refresh:false with
       | Ok (_, name) ->
           if not (List.mem name srv.fts_pending_refresh)
           then
             srv.fts_pending_refresh <-
               name :: srv.fts_pending_refresh;
           Ok []
       | Error _ as e -> e)
  | "fts_create", ([ _; _; _ ] | [ _; _; _; _ ]) ->
      (* in-process create+refresh (deferral off;
         the plain write path delegates the
         refresh, see [dispatch]) *)
      (match fts_create_apply srv db args ~refresh:true with
       | Ok _ ->
           (match args with
            | name :: _ ->
                if
                  not
                    (List.mem name srv.fts_built_inprocess)
                then
                  srv.fts_built_inprocess <-
                    name :: srv.fts_built_inprocess
            | [] -> ());
           if (Gc.quick_stat ()).Gc.heap_words > 1_048_576
           then srv.compact_pending <- true;
           Ok []
       | Error _ as e -> e)
  | "fts_drop", [ name ] -> (
      match Duck_fts.drop db name with
      | Error _ as e -> e
      | Ok n ->
          if n > 0 then srv.dirty <- true;
          if db == srv.db then
            srv.fts_pending_refresh <-
              List.filter
                (fun pending -> pending <> name)
                srv.fts_pending_refresh;
          Duck_fts.forget srv.fts name;
          Ok [ string_of_int n ])
  | "fts_list", [] ->
      Result.map
        (fun defs ->
          string_of_int (List.length defs)
          :: List.concat_map (fun (n, t, c) -> [ n; t; c ]) defs)
        (Duck_fts.defs db)
  | "fts_search", [ name; query ] ->
      fts_payload srv name query 1000 false []
  | "fts_search", [ name; query; limit ] -> (
      match int_of_string_opt limit with
      | Some limit -> fts_payload srv name query limit false []
      | None -> other ("bad fts limit: " ^ limit))
  | "fts_search", [ name; query; limit; weights ] -> (
      match
        (int_of_string_opt limit, fts_weights_of_string weights)
      with
      | Some limit, Ok weights ->
          fts_payload srv name query limit false weights
      | None, _ -> other ("bad fts limit: " ^ limit)
      | _, (Error _ as e) -> e)
  | "fts_bm25", [ name; query ] ->
      fts_payload srv name query 1000 true []
  | "fts_bm25", [ name; query; limit ] -> (
      match int_of_string_opt limit with
      | Some limit -> fts_payload srv name query limit true []
      | None -> other ("bad fts limit: " ^ limit))
  | "fts_bm25", [ name; query; limit; weights ] -> (
      match
        (int_of_string_opt limit, fts_weights_of_string weights)
      with
      | Some limit, Ok weights ->
          fts_payload srv name query limit true weights
      | None, _ -> other ("bad fts limit: " ^ limit)
      | _, (Error _ as e) -> e)
  | "fts_snippet",
    [ name; query; limit; col; open_mark; close_mark; ellipsis;
      tokens ] -> (
      match
        ( int_of_string_opt limit, int_of_string_opt col,
          int_of_string_opt tokens )
      with
      | Some limit, Some col, Some tokens ->
          fts_text_payload
            (Duck_fts.snippet srv.fts srv.db name query limit col
               open_mark close_mark ellipsis tokens)
      | _ -> other "bad fts snippet arguments")
  | "fts_highlight", [ name; query; limit; col; open_mark; close_mark ]
    -> (
      match (int_of_string_opt limit, int_of_string_opt col) with
      | Some limit, Some col ->
          fts_text_payload
            (Duck_fts.highlight srv.fts srv.db name query limit col
               open_mark close_mark)
      | _ -> other "bad fts highlight arguments")
  | "fts_stats", [ name ] -> fts_stats_payload srv name
  (* Phase 210: attach/detach/attached/save_schema
     and qualified row ops, thin over the embedded
     phase-165 entries (see header). *)
  | "attach", [ name; path ] ->
      let result = apply_op_attach srv name path false in
      (match result with
       | Ok _ when db == srv.db ->
           (* Phase 280: mirror from the live registry
              so a sealed mount's work-file snapshot
              source rides along *)
           let mounts = D.attached_databases srv.db in
           Mutex.lock srv.mounts_m;
           srv.mounts <- mounts;
           Mutex.unlock srv.mounts_m
       | _ -> ());
      result
  | "attach", [ name; path; mode ] -> (
      match mode with
      | "ro" | "rw" ->
          let read_only = mode = "ro" in
          let result = apply_op_attach srv name path read_only in
          (match result with
           | Ok _ when db == srv.db ->
               let mounts = D.attached_databases srv.db in
               Mutex.lock srv.mounts_m;
               srv.mounts <- mounts;
               Mutex.unlock srv.mounts_m
           | _ -> ());
          result
      | _ -> other ("bad attach mode (ro|rw): " ^ mode))
  | "detach", [ name ] ->
      let result =
        Result.map (fun () -> [])
          (D.detach_db_classified db ~name)
      in
      (match result with
       | Ok _ when db == srv.db ->
           Mutex.lock srv.mounts_m;
           srv.mounts <-
             List.filter
               (fun m ->
                 String.lowercase_ascii m.D.att_name
                 <> String.lowercase_ascii name)
               srv.mounts;
           Mutex.unlock srv.mounts_m
       | _ -> ());
      result
  | "attached", [] ->
      let mounts = D.attached_databases db in
      Ok
        (string_of_int (List.length mounts)
         :: List.concat_map
              (fun m ->
                [ m.D.att_name; m.D.att_path;
                  if m.D.att_read_only then "1" else "0" ])
              mounts)
  | "save_schema", [ name ] ->
      srv.dirty <- true;
      Result.map
        (fun () -> [])
        (D.save_schema_classified db ~name)
  | "create_table_qualified", qualified :: columns ->
      srv.dirty <- true;
      Result.map
        (fun () -> [])
        (D.create_table_qualified_classified db qualified columns)
  | "row_put_qualified", qualified :: cells -> (
      match cells_of_fields cells with
      | Error _ as e -> e
      | Ok cells ->
          srv.dirty <- true;
          Result.map
            (fun () -> [])
            (D.insert_qualified_classified db qualified cells))
  | "row_list_qualified", [ qualified ] -> (
      match D.select_all_qualified_classified db qualified with
      | Error _ as e -> e
      | Ok rows ->
          let ncols =
            match rows with [] -> 0 | r :: _ -> List.length r
          in
          Ok
            (string_of_int (List.length rows)
             :: string_of_int ncols
             :: List.concat_map (List.map cell_to_field) rows))
  (* Phase 211: qualified get/replace/delete, completing
     the row face.  Frame shapes mirror the unqualified
     ops with [qualified] in place of [table]:
     [row_get_qualified qualified nkeys (col cell)...]
     answers the row_get shape (["0"] absent, never a
     fabricated row); [row_replace_qualified qualified
     nkeys col... cells...] answers []; the two deletes
     answer [count].  All validation and semantics live
     in the Duck_db qualified entries, so daemon and
     embedded messages are byte-identical; only frame
     shape (nkeys parsing, cell decoding) is checked
     here, before any write. *)
  | "row_get_qualified", qualified :: nkeys_s :: rest -> (
      match int_of_string_opt nkeys_s with
      | None -> other ("bad row_get_qualified nkeys: " ^ nkeys_s)
      | Some nkeys ->
          if nkeys < 1 || List.length rest <> 2 * nkeys then
            other "row_get_qualified needs nkeys col/cell pairs"
          else
            let rec pairs acc = function
              | [] -> Ok (List.rev acc)
              | col :: cell :: tl -> (
                  match cell_of_field cell with
                  | Ok cell -> pairs ((col, cell) :: acc) tl
                  | Error _ as e -> e)
              | _ -> other "row_get_qualified needs col/cell pairs"
            in
            (match pairs [] rest with
             | Error _ as e -> e
             | Ok pairs -> (
                 match
                   D.get_row_qualified_classified db qualified pairs
                 with
                 | Error _ as e -> e
                 | Ok None -> Ok [ "0" ]
                 | Ok (Some row) ->
                     Ok
                       ("1" :: string_of_int (List.length row)
                       :: List.map cell_to_field row))))
  | "row_replace_qualified", qualified :: nkeys_s :: rest -> (
      match int_of_string_opt nkeys_s with
      | None ->
          other ("bad row_replace_qualified nkeys: " ^ nkeys_s)
      | Some nkeys ->
          if nkeys < 1 || List.length rest < nkeys then
            other
              "row_replace_qualified needs at least one key column"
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
            (match cells_of_fields cell_fields with
             | Error _ as e -> e
             | Ok cells ->
                 srv.dirty <- true;
                 Result.map
                   (fun () -> [])
                   (D.replace_qualified_classified db qualified
                      key_cols cells)))
  | "row_delete_keys_qualified", qualified :: nkeys_s :: rest -> (
      match int_of_string_opt nkeys_s with
      | None ->
          other ("bad row_delete_keys_qualified nkeys: " ^ nkeys_s)
      | Some nkeys ->
          if nkeys < 1 || List.length rest <> 2 * nkeys then
            other
              "row_delete_keys_qualified needs nkeys col/cell pairs"
          else
            let rec pairs acc = function
              | [] -> Ok (List.rev acc)
              | col :: cell :: tl -> (
                  match cell_of_field cell with
                  | Ok cell -> pairs ((col, cell) :: acc) tl
                  | Error _ as e -> e)
              | _ ->
                  other "row_delete_keys_qualified needs col/cell pairs"
            in
            (match pairs [] rest with
             | Error _ as e -> e
             | Ok pairs ->
                 srv.dirty <- true;
                 Result.map
                   (fun n -> [ string_of_int n ])
                   (D.delete_keys_qualified_classified db qualified
                      pairs)))
  | "row_delete_qualified", [ qualified; key_column; key ] -> (
      match cell_of_field key with
      | Error _ as e -> e
      | Ok key ->
          srv.dirty <- true;
          Result.map
            (fun n -> [ string_of_int n ])
            (D.delete_by_key_qualified_classified db qualified
               key_column key))
  | "stats", [] ->
      let tables = D.table_names db in
      Ok
        (string_of_int (List.length tables)
         :: List.concat_map
              (fun name ->
                [ name;
                  string_of_int (D.table_row_count db name) ])
              tables)
  | _ -> other ("unknown op or wrong arguments: " ^ bounded_echo op)

let apply_op srv op args = apply_op_db srv srv.db op args

let batchable = function
  | "kv_get" | "kv_set" | "kv_delete" | "kv_scan" | "identify"
  | "create_table" | "row_put" | "row_replace" | "row_delete_keys"
  | "row_list" | "row_get" | "row_get_many" | "row_exists_many"
  | "lookup_many" | "list_key_hashes" | "row_delete" | "stats"
  | "ping" | "lease_acquire"
  | "lease_renew" | "lease_release" | "lease_get" | "claim"
  | "claim_release" | "claim_append" | "claim_get" | "fts_create"
  | "fts_drop" | "fts_list" | "fts_search" | "fts_bm25"
  | "fts_snippet" | "fts_highlight" | "fts_stats"
  | "create_table_qualified" | "row_put_qualified"
  | "row_list_qualified" | "attached" | "row_get_qualified"
  | "row_replace_qualified" | "row_delete_keys_qualified"
  | "row_delete_qualified" | "commit_stats" ->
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

let batch_parse_int s =
  match int_of_string_opt s with
  | Some n when n >= 0 -> Ok n
  | _ -> other ("bad batch count: " ^ bounded_echo s)

(* Shared batch tail: guard savepoint inside a
   transaction, reload on failure outside one, reply
   body shape and save-before-ack.  [run] executes the
   sub-ops and returns their payloads in order. *)
let finish_batch srv ~in_txn ~save n run =
  (* Phase 277: pending deferred refreshes from
     before this batch survive a failed batch
     (in-transaction guard rollback); ones the
     batch itself added do not.  Outside a
     transaction the error path reloads, which
     clears the list outright. *)
  let pending_before = srv.fts_pending_refresh in
  let guard =
    if in_txn then begin
      let name = fresh_internal_name srv "batch" in
      ignore (D.savepoint_classified srv.db name);
      Some (name, srv.dirty)
    end
    else None
  in
  match run () with
  | Error _ as e ->
      (match guard with
       | Some (name, dirty_before) ->
           ignore (D.rollback_to_classified srv.db name);
           ignore (D.release_classified srv.db name);
           srv.dirty <- dirty_before;
           srv.fts_pending_refresh <- pending_before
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
             (fun p -> string_of_int (List.length p) :: p)
             payloads
      in
      if save && srv.dirty then write_op srv (Ok body)
      else begin
        (* Phase 277: a batch whose only fts_create
           was an unchanged re-create is not dirty
           and never reaches [commit_gen]; flush
           its deferred refresh here (the registry
           is already acked state).  In-transaction
           batches ([save] false) keep pending
           until the transaction commits. *)
        if save then flush_fts_pending srv;
        Ok body
      end

let apply_batch srv ~in_txn ~save args =
  let parse_int = batch_parse_int in
  (* Phase 220 memory: two passes over the field list
     instead of materialising an [(op, args)] list.
     The old parse copied every list spine twice
     (per-op [take] reversal plus the ops list) and
     kept all sub-op argument lists alive for the
     whole batch; a 2000-row import batch is 6000
     fields.  Pass 1 validates structure, count and
     batchability in the historical error order
     (structural, then count mismatch, then
     not-batchable) allocating nothing; pass 2
     re-walks and builds only one sub-op's argument
     list at a time. *)
  let rec skip n rest =
    if n = 0 then Some rest
    else
      match rest with
      | [] -> None
      | _ :: rest -> skip (n - 1) rest
  in
  let rec validate count bad rest =
    match rest with
    | [] -> Ok (count, bad)
    | op :: argc_s :: rest -> (
        match parse_int argc_s with
        | Error _ as e -> e
        | Ok argc -> (
            match skip argc rest with
            | None -> other "truncated batch frame"
            | Some rest ->
                validate (count + 1)
                  (bad || not (batchable op))
                  rest))
    | _ -> other "truncated batch frame"
  in
  let rec take n acc rest =
    if n = 0 then (List.rev acc, rest)
    else
      match rest with
      | x :: rest -> take (n - 1) (x :: acc) rest
      | [] -> (List.rev acc, [])
  in
  match args with
  | [] -> other "empty batch frame"
  | n_s :: rest -> (
      match parse_int n_s with
      | Error _ as e -> e
      | Ok n -> (
          match validate 0 false rest with
          | Error _ as e -> e
          | Ok (count, bad) ->
              if count <> n then
                other "batch count mismatch"
              else if bad then
                other
                  "batch sub-op not allowed (lifecycle/batch)"
              else
                let rec run acc = function
                  | [] -> Ok (List.rev acc)
                  | op :: argc_s :: rest ->
                      let argc =
                        match parse_int argc_s with
                        | Ok argc -> argc
                        | Error _ -> 0
                      in
                      let op_args, rest = take argc [] rest in
                      (match apply_op srv op op_args with
                       | Ok payload -> run (payload :: acc) rest
                       | Error _ as e -> e)
                  | _ -> other "truncated batch frame"
                in
                finish_batch srv ~in_txn ~save n (fun () ->
                    run [] rest)))


(* Phase 221 memory: batch execution straight out of
   the frame payload bytes.  The field-list path above
   materialises every field of a 2000-row import batch
   as a string plus a list cell (about 6000 of each),
   and [cell_of_field] then copies each body a second
   time dropping its [T] tag; the field list and the
   payload are both live for the whole batch.  Here
   the payload is walked by cursor three times
   (field-bounds validation by the caller, batch
   structure validation, execution) and [row_put] /
   [row_put_qualified] cells are built directly from
   their payload slice -- one copy, into the resident
   row.  Other sub-ops materialise only their own
   argument list, exactly as the field-list path.
   Error order and messages are the historical ones:
   field bounds, then structural, then count
   mismatch, then not-batchable, then per-op.  The
   payload must already have passed
   [validate_payload_fields]; [args_pos] is the
   offset of the batch count field. *)
(* Phase 224 memory: a batch frame's bytes behind a
   small random-access source.  Small frames live in
   the connection buffer as before; a large [batch]
   frame is spooled to an anonymous temp file as it
   arrives and walked through a 64 KiB window, so a
   2000-row import batch no longer pins its whole
   ~440 KiB frame in the heap beside the arena it is
   filling.  Protocol, frame format, validation and
   error order are unchanged -- the spool is only
   where the bytes wait. *)
type batch_source = {
  bs_len : int;
  bs_u32 : int -> int;
  bs_byte : int -> char;
  bs_slice : int -> int -> string;
  bs_blit : Bytes.t -> int -> int -> int -> unit;
}

let batch_source_of_bytes payload payload_len =
  { bs_len = payload_len;
    bs_u32 = (fun pos -> u32_at payload pos);
    bs_byte = (fun pos -> Bytes.get payload pos);
    bs_slice = (fun off len -> Bytes.sub_string payload off len);
    bs_blit =
      (fun dst dst_pos off len ->
        Bytes.blit payload off dst dst_pos len) }

let batch_source_of_spool fd payload_len =
  let window = Bytes.create (64 * 1024) in
  let win_start = ref (-1) in
  let win_len = ref 0 in
  let refill pos =
    ignore (Unix.lseek fd pos Unix.SEEK_SET);
    let rec go got =
      if got < Bytes.length window then begin
        let r = Unix.read fd window got (Bytes.length window - got) in
        if r = 0 then got else go (got + r)
      end
      else got
    in
    win_start := pos;
    win_len := go 0
  in
  let ensure pos len =
    if
      pos < !win_start
      || pos + len > !win_start + !win_len
    then refill pos
  in
  let read_exact off len =
    let buf = Bytes.create len in
    ignore (Unix.lseek fd off Unix.SEEK_SET);
    let rec go got =
      if got < len then begin
        let r = Unix.read fd buf got (len - got) in
        if r = 0 then failwith "spool truncated";
        go (got + r)
      end
    in
    go 0;
    buf
  in
  { bs_len = payload_len;
    bs_u32 =
      (fun pos ->
        ensure pos 4;
        u32_at window (pos - !win_start));
    bs_byte =
      (fun pos ->
        ensure pos 1;
        Bytes.get window (pos - !win_start));
    bs_slice =
      (fun off len ->
        if len <= Bytes.length window then begin
          ensure off len;
          Bytes.sub_string window (off - !win_start) len
        end
        else Bytes.to_string (read_exact off len));
    bs_blit =
      (fun dst dst_pos off len ->
        let rec go done_ =
          if done_ < len then begin
            ensure (off + done_) 1;
            let avail =
              min (len - done_)
                (!win_start + !win_len - (off + done_))
            in
            Bytes.blit window (off + done_ - !win_start) dst
              (dst_pos + done_) avail;
            go (done_ + avail)
          end
        in
        go 0) }

(* Field-bounds validation over a batch source, same
   errors as [validate_payload_fields]. *)
let validate_source_fields src =
  let rec go i count =
    if i = src.bs_len then Ok ()
    else if count >= max_request_fields then
      other "frame field count over bound"
    else if i + 4 > src.bs_len then
      other "truncated frame field header"
    else
      let len = src.bs_u32 i in
      if len < 0 || len > max_field_bytes then
        other "frame field over size bound"
      else if i + 4 + len > src.bs_len then
        other "truncated frame field"
      else go (i + 4 + len) (count + 1)
  in
  go 0 0

let apply_batch_raw srv ~in_txn ~save src args_pos =
  let payload_len = src.bs_len in
  let field_at pos =
    let len = src.bs_u32 pos in
    (pos + 4, len, pos + 4 + len)
  in
  let slice_string off len = src.bs_slice off len in
  let slice_eq off len s =
    len = String.length s
    &&
    let rec go i =
      i = len || (src.bs_byte (off + i) = s.[i] && go (i + 1))
    in
    go 0
  in
  let cell_of_slice off len =
    if len = 1 && src.bs_byte off = 'N' then Ok D.Null
    else if len > 1 && src.bs_byte off = 'I' then
      match
        Int64.of_string_opt (slice_string (off + 1) (len - 1))
      with
      | Some i -> Ok (D.Int i)
      | None -> other ("bad int cell: " ^ bounded_echo (slice_string off len))
    else if len >= 1 && src.bs_byte off = 'T' then
      Ok (D.Text (slice_string (off + 1) (len - 1)))
    else other ("bad cell field: " ^ bounded_echo (slice_string off len))
  in
  if args_pos >= payload_len then other "empty batch frame"
  else
    let count_off, count_len, rest_pos = field_at args_pos in
    match
      batch_parse_int (slice_string count_off count_len)
    with
    | Error _ as e -> e
    | Ok n ->
        let rec skip_fields k pos =
          if k = 0 then Some pos
          else if pos >= payload_len then None
          else
            let _, _, next = field_at pos in
            skip_fields (k - 1) next
        in
        let rec validate count bad pos =
          if pos >= payload_len then Ok (count, bad)
          else
            let op_off, op_len, pos = field_at pos in
            if pos >= payload_len then
              other "truncated batch frame"
            else
              let argc_off, argc_len, pos = field_at pos in
              match
                batch_parse_int
                  (slice_string argc_off argc_len)
              with
              | Error _ as e -> e
              | Ok argc -> (
                  match skip_fields argc pos with
                  | None -> other "truncated batch frame"
                  | Some pos ->
                      validate (count + 1)
                        (bad
                        || not
                             (batchable
                                (slice_string op_off op_len)))
                        pos)
        in
        (match validate 0 false rest_pos with
         | Error _ as e -> e
         | Ok (count, bad) ->
             if count <> n then other "batch count mismatch"
             else if bad then
               other
                 "batch sub-op not allowed (lifecycle/batch)"
             else
               let last_table = ref "" in
               let table_of_slice off len =
                 if slice_eq off len !last_table then
                   !last_table
                 else begin
                   last_table := slice_string off len;
                   !last_table
                 end
               in
               let run_row_put qualified argc pos =
                 (* [pos] at the table field; [argc] >= 1
                    checked by the caller.  Cells validate
                    before [dirty] is set, mirroring
                    [apply_op].  Phase 224 zero-intermediate:
                    validation walks the slices computing
                    encoded/journal lengths from slice
                    lengths only -- no body string, no cell
                    list -- and the packed insert writes
                    field slices straight into the arena.
                    Only the [Packed_fallback] shapes
                    (live/change-feed/FK/cached-index
                    tables, decided in Duck_db) decode
                    cells, exactly as before. *)
                 let table_off, table_len, pos =
                   field_at pos
                 in
                 let n_cells = argc - 1 in
                 let spans = Array.make (2 * n_cells) 0 in
                 let cell_len = ref 0 in
                 let journal_bytes = ref 0 in
                 let over_bound = ref false in
                 let rec validate k pos =
                   if k = n_cells then Ok pos
                   else
                     let off, len, pos = field_at pos in
                     spans.(2 * k) <- off;
                     spans.((2 * k) + 1) <- len;
                     let tag =
                       if len >= 1 then src.bs_byte off
                       else '\000'
                     in
                     if len = 1 && tag = 'N' then begin
                       cell_len := !cell_len + 1;
                       journal_bytes := !journal_bytes + 9;
                       validate (k + 1) pos
                     end
                     else if len > 1 && tag = 'I' then
                       match
                         Int64.of_string_opt
                           (slice_string (off + 1) (len - 1))
                       with
                       | Some _ ->
                           cell_len := !cell_len + 9;
                           journal_bytes := !journal_bytes + 9;
                           validate (k + 1) pos
                       | None ->
                           other
                             ("bad int cell: "
                              ^ bounded_echo (slice_string off len))
                     else if len >= 1 && tag = 'T' then begin
                       let body_len = len - 1 in
                       if body_len > D.max_cell_bytes then
                         over_bound := true;
                       cell_len := !cell_len + 5 + body_len;
                       journal_bytes :=
                         !journal_bytes + body_len + 8;
                       validate (k + 1) pos
                     end
                     else
                       other
                         ("bad cell field: "
                          ^ bounded_echo (slice_string off len))
                 in
                 match validate 0 pos with
                 | Error _ as e -> e
                 | Ok pos ->
                     srv.dirty <- true;
                     let table =
                       table_of_slice table_off table_len
                     in
                     let write dst dst_pos =
                       let p = ref dst_pos in
                       for k = 0 to n_cells - 1 do
                         let off = spans.(2 * k) in
                         let len = spans.((2 * k) + 1) in
                         match src.bs_byte off with
                         | 'N' ->
                             Bytes.set dst !p '\000';
                             incr p
                         | 'I' ->
                             let v =
                               match
                                 Int64.of_string_opt
                                   (slice_string (off + 1)
                                      (len - 1))
                               with
                               | Some v -> v
                               | None -> 0L
                             in
                             Bytes.set dst !p '\001';
                             Bytes.set_int64_be dst (!p + 1) v;
                             p := !p + 9
                         | _ ->
                             let body_len = len - 1 in
                             Bytes.set dst !p '\002';
                             Bytes.set_int32_be dst (!p + 1)
                               (Int32.of_int body_len);
                             src.bs_blit dst (!p + 5) (off + 1)
                               body_len;
                             p := !p + 5 + body_len
                       done
                     in
                     (match
                        if qualified then
                          D.insert_packed_qualified_classified
                            srv.db table ~n_cells
                            ~cell_len:!cell_len
                            ~journal_bytes:!journal_bytes
                            ~over_bound:!over_bound ~write
                        else
                          D.insert_packed_classified srv.db
                            table ~n_cells
                            ~cell_len:!cell_len
                            ~journal_bytes:!journal_bytes
                            ~over_bound:!over_bound ~write
                      with
                      | Ok D.Packed_inserted -> Ok ([], pos)
                      | Ok D.Packed_fallback ->
                          let rec cells acc k =
                            if k = n_cells then
                              Ok (List.rev acc)
                            else
                              match
                                cell_of_slice spans.(2 * k)
                                  spans.((2 * k) + 1)
                              with
                              | Ok cell ->
                                  cells (cell :: acc) (k + 1)
                              | Error _ as e -> e
                          in
                          (match cells [] 0 with
                           | Error _ as e -> e
                           | Ok cells -> (
                               match
                                 if qualified then
                                   D.insert_qualified_classified
                                     srv.db table cells
                                 else
                                   D.insert_classified srv.db
                                     table cells
                               with
                               | Ok () -> Ok ([], pos)
                               | Error _ as e -> e))
                      | Error _ as e -> e)
               in
               let rec run acc pos =
                 if pos >= payload_len then Ok (List.rev acc)
                 else
                   let op_off, op_len, pos = field_at pos in
                   let argc_off, argc_len, pos =
                     field_at pos
                   in
                   let argc =
                     match
                       batch_parse_int
                         (slice_string argc_off argc_len)
                     with
                     | Ok argc -> argc
                     | Error _ -> 0
                   in
                   let op = slice_string op_off op_len in
                   if
                     (op = "row_put"
                     || op = "row_put_qualified")
                     && argc >= 1
                   then
                     match
                       run_row_put
                         (op = "row_put_qualified")
                         argc pos
                     with
                     | Ok (payload, pos) ->
                         run (payload :: acc) pos
                     | Error _ as e -> e
                   else
                     let rec args acc k pos =
                       if k = 0 then (List.rev acc, pos)
                       else
                         let off, len, pos = field_at pos in
                         args
                           (slice_string off len :: acc)
                           (k - 1) pos
                     in
                     let op_args, pos = args [] argc pos in
                     (match apply_op srv op op_args with
                      | Ok payload -> run (payload :: acc) pos
                      | Error _ as e -> e)
               in
               finish_batch srv ~in_txn ~save n (fun () ->
                   run [] rest_pos))
let is_write_op = function
  | "kv_set" | "kv_delete" | "create_table" | "row_put"
  | "row_replace" | "row_delete_keys"
  | "row_delete" | "lease_acquire" | "lease_renew" | "lease_release"
  | "claim" | "claim_release" | "claim_append" | "fts_create"
  | "fts_drop" | "create_table_qualified" | "row_put_qualified"
  | "save_schema" | "row_replace_qualified"
  | "row_delete_keys_qualified" | "row_delete_qualified" ->
      true
  | _ -> false

let is_read_op = function
  | "kv_get" | "kv_scan" | "identify" | "row_list" | "row_get"
  | "row_get_many" | "row_exists_many" | "lookup_many"
  | "list_key_hashes" | "stats"
  | "lease_get" | "claim_get"
  | "fts_list" | "fts_search" | "fts_bm25" | "fts_snippet"
  | "fts_highlight" | "fts_stats" | "row_list_qualified"
  | "row_list_stream" | "row_list_qualified_stream"
  | "attached" | "row_get_qualified" | "commit_stats" ->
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
    other ("idem only wraps write ops and batch: " ^ bounded_echo op)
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
            srv.fts_defer_refresh <- true;
            Ok []
        | Error _ as e ->
            rw_unlock_write srv.rw;
            e
      end
  | _ -> other "bad begin mode (deferred|immediate|exclusive)"

let txn_end srv session =
  session.txn <- None;
  (* Phase 277: commit flushed pending refreshes
     and rollback cleared them; anything left is
     stale (failed commit reloads) and must not
     leak into the next frame. *)
  srv.fts_defer_refresh <- false;
  srv.fts_pending_refresh <- [];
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
              else begin
                (* Phase 277: unchanged re-create
                   only -- registry already acked,
                   flush its deferred refresh. *)
                flush_fts_pending srv;
                Ok []
              end)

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
          srv.fts_built_inprocess <- [];
          srv.fts_pending_refresh <- [];
          Ok [])

let session_cleanup srv session =
  match session.txn with
  | None -> ()
  | Some _ -> ignore (txn_rollback srv session)

(* Phase 312: resync after a memory failure.  Drops
   the snapshot generations and the materialized FTS
   index and compacts, freeing what the failed op
   bloated; rolls back the failing session's
   transaction if it held one; then, if memory may
   carry unacked mutations ([dirty]), reloads the
   acked file state under the write lock (rechecked
   inside the lock: a concurrent transaction that
   committed or rolled back meanwhile leaves [dirty]
   false and nothing to resync).  [`Recovered] means
   memory is exactly the acked state again and the
   daemon keeps serving.  [`Poisoned msg] means the
   reload itself failed: the daemon refuses db ops
   classified rather than serve possibly-unacked
   state or let the next commit persist it; a later
   op retries the resync (memory may have freed as
   connections closed), and [shutdown]/restart always
   recovers from the acked file.  Total: never raises. *)
let recover_after_memory_failure srv session_opt =
  (try
     Mutex.lock srv.snap_m;
     Fun.protect
       ~finally:(fun () -> Mutex.unlock srv.snap_m)
       (fun () -> srv.snap_pool <- [])
   with _ -> ());
  (try ignore (Duck_fts.demote_materialized srv.fts)
   with _ -> ());
  (try
     Gc.compact ();
     ignore (D.malloc_trim ())
   with _ -> ());
  (match session_opt with
   | Some session when session.txn <> None -> (
       try session_cleanup srv session with _ -> ())
   | _ -> ());
  if not srv.dirty then begin
    srv.poisoned <- None;
    `Recovered
  end
  else
    let result =
      try
        with_write srv.rw (fun () ->
            if not srv.dirty then Ok () else reload srv)
      with exn -> memory_failure_result exn "resync reload"
    in
    match result with
    | Ok () ->
        srv.poisoned <- None;
        `Recovered
    | Error e ->
        srv.poisoned <- Some e.D.message;
        `Poisoned e.D.message

let poisoned_refusal srv =
  match srv.poisoned with
  | None -> None
  | Some _ -> (
      match recover_after_memory_failure srv None with
      | `Recovered -> None
      | `Poisoned msg ->
          Some
            (err D.Out_of_memory_error
               ("daemon state could not be resynced after                  out of memory (" ^ msg
                ^ "); restart the daemon")))

(* ---- phase 252: group commit ----
   Concurrent single write ops used to serialise on the
   rw write lock, each paying its own save-before-ack
   journal append + fsync (8 clients x50 row_put on the
   20k shape: wall ~7.4-9.3s, put p50 ~100ms of pure
   queueing; sqlite WAL synchronous=FULL same shape
   wall ~9.9s with a starved writer).  Now a write op
   outside a transaction enqueues itself; the first
   arrival becomes leader and drains whatever is
   already queued into one batch: apply each op under
   its own guard savepoint (a refused op rolls back
   alone, concurrent valid writes in the batch still
   land -- previously a refusal reloaded the whole db),
   then ONE commit (journal append + fsync) and only
   then deliver every ack.  Durability is unchanged:
   no ack is delivered before the fsync that covers
   its write, and there is no delay window for a lone
   writer -- a single write is a batch of one and
   commits immediately, so single-write latency does
   not regress.  Under proven concurrency (previous
   batch larger than one) the leader pauses up to 2ms
   before draining the next batch to collect writes
   whose clients were acked in the previous batch and
   are still on the socket round trip; measured
   without it, batches averaged under 3 of 8 clients
   because the leader drained before the acked
   clients' next writes arrived, wasting fsyncs.  The
   pause never arms after a batch of one, so
   sequential single-write latency is untouched
   (phase252 test pins both).  Batch frames, idem
   and transactions keep their existing paths (a batch
   already saves once; a transaction holds the lock
   across frames); lease/claim/fts/save_schema writes
   also stay on the old path (sidecar / read-modify-
   write / attached-file save shapes).  A checkpoint
   snapshot owed by a group commit is deferred past
   the ack (commit_gen) to a single-flight background
   thread that acts only when the queue and
   the rw waiters are empty, or when the journal tail
   reaches 4x the checkpoint threshold (phase 253:
   reload-evict at that point, snapshot rewrite only
   at 16x), so sustained write load does not pay
   snapshot rewrites in ack latency while residency
   stays bounded by that hard tail; the batch/import
   path keeps its in-ack
   checkpoint rhythm (phase 225 RSS bound).  Between
   batches the leader yields until queued readers or
   non-group writers have drained (phase 253, bounded
   25ms), so writer preference cannot starve readers
   for a whole write run, and
   leadership rotates after 2 batches (phase 253:
   16 made the leader's own ack wait out its tenure)
   so the leader's
   own client is not starved by an endless tenure
   (its ack frame is written only when its handler
   returns). *)

let is_group_write_op = function
  | "kv_set" | "kv_delete" | "create_table" | "row_put"
  | "row_replace" | "row_delete_keys" | "row_delete"
  | "create_table_qualified" | "row_put_qualified"
  | "row_replace_qualified" | "row_delete_keys_qualified"
  | "row_delete_qualified" ->
      true
  | _ -> false

let group_write srv op args =
  let own = { gc_op = op; gc_args = args; gc_result = None } in
  let deliver batch results =
    Mutex.lock srv.gc_m;
    List.iter2
      (fun req result -> req.gc_result <- Some result)
      batch results;
    Condition.broadcast srv.gc_c;
    Mutex.unlock srv.gc_m
  in
  (* Deferred checkpoint thread: waits for a sustained
     idle point (no queued group writes and no rw
     waiters for 500ms -- a momentary gap between two
     sequential writes must not let the checkpoint
     land in the next write's latency) or the 4x tail
     bound, then acts under the write lock -- phase
     253: reload-evict until the 16x snapshot bound
     (see [act] below).  Single-flight via
     [gc_checkpoint_running]; a checkpoint failure is
     best-effort exactly as in [commit] (the write is
     already durable, the next due commit respawns). *)
  let maybe_spawn_checkpoint () =
    Mutex.lock srv.gc_m;
    let spawn = not srv.gc_checkpoint_running in
    if spawn then srv.gc_checkpoint_running <- true;
    Mutex.unlock srv.gc_m;
    if spawn then
      (* Phase 313: thread creation can fail under
         RLIMIT_NPROC / cgroup pids pressure
         ([Sys_error "Thread.create: Resource
         temporarily unavailable"], probe: sleeper-filled
         task table).  Uncaught, it escaped into the
         group-commit leader after delivery (queued
         writers errored) and left
         [gc_checkpoint_running] set forever -- no
         checkpoint thread ever respawned for the
         daemon's life (probe: checkpoints stayed 0
         after slots freed, vs 1 in the control).
         Reset the flag so the next due commit retries;
         the acked writes are already durable. *)
      (try
         ignore
           (Thread.create
              (fun () ->
             (* Phase 253: the deferred action is a
                reload-evict, not a snapshot rewrite,
                until the tail reaches 16x the
                threshold.  A snapshot checkpoint on
                the 20k shape costs 156-291ms under
                the write lock (whole-file copy +
                temp fsync + rename + directory
                fsync), and every writer queued
                behind it pays that; reloading the
                acked file state (directory + journal
                replay of the tail) costs ~3ms at a
                92KiB tail, ~10ms at 369KiB, ~31ms
                at 1.1MiB, drops materialized rows
                and index caches exactly as eviction
                does, and writes nothing -- the
                journal tail is already durable, so
                durability is untouched.  Tradeoff,
                stated plainly: the tail (and with it
                crash-replay work and overlay
                residency) is now bounded by 16x the
                threshold instead of 4x, and the
                snapshot rewrite still runs -- under
                the write lock -- when that bound is
                reached.  The batch/import path keeps
                its in-ack snapshot rhythm (phase 225
                RSS bound).  Reload-evict is plain
                main only, no attachments, memory
                clean ([dirty] false under the write
                lock means memory is exactly the
                acked file state; a transaction holds
                the lock, so this thread cannot run
                mid-transaction); anything else takes
                the snapshot path unchanged.  A failed
                reload keeps the old db value and
                falls back to the snapshot. *)
             (* Phase 255 background snapshot: at the
                16x bound the snapshot rewrite no
                longer runs under the write lock
                (156-291ms on the 20k shape, every
                queued writer paying it).  A clean
                generation load captures the acked
                file prefix [0, base_len) of one
                inode; the snapshot serializes from
                that generation to a temp file
                outside the lock while writers keep
                appending journal frames past
                [base_len] (segment bytes and overlay
                refs inside the prefix are immutable
                under append); then, under the write
                lock, the frames appended since the
                capture are copied onto the temp
                snapshot, it is fsynced, renamed over
                the db file, the directory fsynced,
                and [srv.db] reloads -- writers block
                only for that tail copy + fsyncs +
                reload.  Durability: every acked
                frame is either inside the captured
                prefix or in the copied tail (the
                copy runs under the write lock, so no
                ack is in flight past the copied
                size); a crash before the rename
                keeps the old file, after it the new
                file carries snapshot + tail exactly
                as a load would replay.  Any doubt
                (sealed, attachments, dirty memory,
                inode moved, serialize/swap failure)
                unlinks the temp and falls back to
                the locked snapshot below.  Plain
                main only. *)
             let ckpt_counter = ref 0 in
             let background_snapshot threshold =
               ignore threshold;
               if
                 D.env_is_off
                   "OPENCODE_DUCK_BG_CHECKPOINT"
                 || srv.sealed <> None
                 || D.attached_databases srv.db <> []
               then false
               else
                 match D.load_classified srv.db_path with
                 | Error _ -> false
                 | Ok gen -> (
                     match
                       D.snapshot_capture_info gen
                         srv.db_path
                     with
                     | None -> false
                     | Some (ino, base_len) ->
                         incr ckpt_counter;
                         (* phase 297: temp beside the
                            resolved target and rename over
                            it, so a symlinked db path keeps
                            its link (ELOOP falls back) *)
                         let write_path =
                           try
                             Some
                               (D.resolve_symlink_path
                                  srv.db_path)
                           with Unix.Unix_error _ -> None
                         in
                         let tmp =
                           Printf.sprintf "%s.ckpt.%d.%d"
                             (Option.value write_path
                                ~default:srv.db_path)
                             (Unix.getpid ()) !ckpt_counter
                         in
                         let cleanup () =
                           try Unix.unlink tmp
                           with Unix.Unix_error _ -> ()
                         in
                         (match
                            D.save_snapshot gen tmp
                          with
                          | Error _ ->
                              cleanup ();
                              false
                          | Ok () ->
                              rw_lock_write srv.rw;
                              let swap_t0 =
                                D.monotonic_now ()
                              in
                              let swapped =
                                Fun.protect
                                  ~finally:(fun () ->
                                    srv.stat_checkpoint_ms <-
                                      srv.stat_checkpoint_ms
                                      + int_of_float
                                          ((D.monotonic_now ()
                                            -. swap_t0)
                                           *. 1000.0);
                                    rw_unlock_write srv.rw)
                                  (fun () ->
                                    try
                                      if
                                        write_path = None
                                        || srv.dirty
                                        || srv.sealed <> None
                                        || D.attached_databases
                                             srv.db
                                           <> []
                                      then false
                                      else
                                        match
                                          Unix.stat
                                            srv.db_path
                                        with
                                        | st
                                          when st.Unix.st_ino
                                               = ino
                                               && st.Unix
                                                    .st_size
                                                  >= base_len
                                               (* phase 286:
                                                  inode+size
                                                  alone let a
                                                  same-size
                                                  flip inside
                                                  the captured
                                                  base region
                                                  be renamed
                                                  over; the
                                                  retained
                                                  prefix digest
                                                  must still
                                                  match (tail
                                                  past base_len
                                                  is copied
                                                  below, as
                                                  before) *)
                                               && D.base_prefix_matches
                                                    gen
                                                    srv.db_path
                                          ->
                                            (* copy tail
                                               [base_len, size)
                                               onto temp *)
                                            let src =
                                              D.open_read_regular
                                                srv.db_path
                                            in
                                            Fun.protect
                                              ~finally:(fun () ->
                                                Unix.close
                                                  src)
                                              (fun () ->
                                                let dst =
                                                  Unix.openfile
                                                    tmp
                                                    [ Unix.O_CLOEXEC; Unix
                                                      .O_WRONLY;
                                                      Unix
                                                      .O_APPEND ]
                                                    0o600
                                                in
                                                Fun.protect
                                                  ~finally:
                                                    (fun () ->
                                                      Unix.close
                                                        dst)
                                                  (fun () ->
                                                    ignore
                                                      (Unix.lseek
                                                         src
                                                         base_len
                                                         Unix
                                                         .SEEK_SET);
                                                    let buf =
                                                      Bytes.create
                                                        65536
                                                    in
                                                    let remaining =
                                                      ref
                                                        (st.Unix
                                                           .st_size
                                                         - base_len)
                                                    in
                                                    while
                                                      !remaining
                                                      > 0
                                                    do
                                                      let want =
                                                        min
                                                          (Bytes
                                                             .length
                                                             buf)
                                                          !remaining
                                                      in
                                                      let r =
                                                        Unix.read
                                                          src buf
                                                          0 want
                                                      in
                                                      if r = 0
                                                      then
                                                        raise
                                                          Exit;
                                                      let rec
                                                        write_all
                                                          off =
                                                        if off < r
                                                        then begin
                                                          let n =
                                                            Unix
                                                            .write
                                                              dst
                                                              buf
                                                              off
                                                              (r
                                                               - off)
                                                          in
                                                          (* phase
                                                             296:
                                                             zero
                                                             write
                                                             fails
                                                             the
                                                             swap,
                                                             never
                                                             spins *)
                                                          if n = 0
                                                          then
                                                            raise
                                                              Exit;
                                                          write_all
                                                            (off
                                                             + n)
                                                        end
                                                      in
                                                      write_all
                                                        0;
                                                      remaining :=
                                                        !remaining
                                                        - r
                                                    done;
                                                    Unix.fsync
                                                      dst));
                                            (match
                                               Result.bind
                                                 (D.check_rename_target
                                                    (Option.value
                                                       write_path
                                                       ~default:
                                                         srv.db_path))
                                                 (fun () ->
                                                   D.check_rename_writable
                                                     (Option.value
                                                        write_path
                                                        ~default:
                                                          srv.db_path))
                                             with
                                             | Ok () -> ()
                                             | Error _ ->
                                                 raise Exit);
                                            (* phase 299: swap
                                               preserves the db
                                               file's bits *)
                                            (try
                                               let tfd =
                                                 Unix.openfile tmp
                                                   [ Unix.O_CLOEXEC;
                                                     Unix.O_RDONLY ]
                                                   0
                                               in
                                               Fun.protect
                                                 ~finally:(fun () ->
                                                   Unix.close tfd)
                                                 (fun () ->
                                                   D.apply_preserved_perm
                                                     tfd
                                                     (Option.value
                                                        write_path
                                                        ~default:
                                                          srv.db_path))
                                             with _ -> ());
                                            Unix.rename tmp
                                              (Option.value
                                                 write_path
                                                 ~default:
                                                   srv.db_path);
                                            (try
                                               let dir =
                                                 Filename
                                                   .dirname
                                                   (Option.value
                                                      write_path
                                                      ~default:
                                                        srv
                                                          .db_path)
                                               in
                                               let fd =
                                                 Unix.openfile
                                                   dir
                                                   [ Unix.O_CLOEXEC; Unix
                                                     .O_RDONLY ]
                                                   0
                                               in
                                               Fun.protect
                                                 ~finally:
                                                   (fun () ->
                                                     Unix.close
                                                       fd)
                                                 (fun () ->
                                                   Unix.fsync
                                                     fd)
                                             with _ -> ());
                                            (match
                                               D.load_classified
                                                 srv.db_path
                                             with
                                             | Ok db ->
                                                 srv.db <- db;
                                                 srv.dirty <-
                                                   false;
                                                 srv
                                                   .stat_checkpoints <-
                                                   srv
                                                     .stat_checkpoints
                                                   + 1;
                                                 srv
                                                   .compact_pending <-
                                                   true;
                                                 srv.gc_evict_mark <-
                                                   snd
                                                     (D.journal_stats
                                                        srv.db);
                                                 true
                                             | Error _ -> true)
                                        | _ -> false
                                        | exception
                                            Unix.Unix_error _ ->
                                            false
                                    with _ -> false)
                              in
                              if not swapped then cleanup ();
                              swapped))
             in
             let act ~snapshot threshold =
               if snapshot && background_snapshot threshold
               then ()
               else begin
               rw_lock_write srv.rw;
               let ckpt_t0 = D.monotonic_now () in
               Fun.protect
                 ~finally:(fun () ->
                   srv.stat_checkpoint_ms <-
                     srv.stat_checkpoint_ms
                     + int_of_float
                         ((D.monotonic_now () -. ckpt_t0)
                          *. 1000.0);
                   rw_unlock_write srv.rw)
                 (fun () ->
                   let snapshot_checkpoint () =
                     match
                       D.checkpoint_evict_classified srv.db
                         srv.db_path
                         ~threshold_bytes:threshold
                     with
                     | Ok true ->
                         srv.stat_checkpoints <-
                           srv.stat_checkpoints + 1;
                         srv.compact_pending <- true;
                         srv.gc_evict_mark <-
                           snd (D.journal_stats srv.db)
                     | _ -> ()
                   in
                   if snapshot then snapshot_checkpoint ()
                   else if
                     srv.sealed = None && not srv.dirty
                     && D.attached_databases srv.db = []
                   then
                     match D.load_classified srv.db_path with
                     | Ok db ->
                         srv.db <- db;
                         srv.dirty <- false;
                         srv.stat_checkpoints <-
                           srv.stat_checkpoints + 1;
                         srv.compact_pending <- true;
                         srv.gc_evict_mark <-
                           snd (D.journal_stats srv.db)
                     | Error _ -> snapshot_checkpoint ()
                   else snapshot_checkpoint ())
               end
             in
             let rec poll idle_polls =
               let threshold =
                 checkpoint_threshold_bytes ()
               in
               let _frames, tail_bytes =
                 D.journal_stats srv.db
               in
               if tail_bytes < srv.gc_evict_mark then
                 (* another path checkpointed the tail
                    away; the mark describes a tail
                    that no longer exists *)
                 srv.gc_evict_mark <- tail_bytes;
               Mutex.lock srv.gc_m;
               let queue_empty =
                 Queue.is_empty srv.gc_queue
               in
               Mutex.unlock srv.gc_m;
               Mutex.lock srv.rw.m;
               let waiters =
                 srv.rw.readers_waiting
                 + srv.rw.writers_waiting
                 + (if srv.rw.writer then 1 else 0)
               in
               Mutex.unlock srv.rw.m;
               let grew =
                 tail_bytes - srv.gc_evict_mark >= threshold
               in
               if tail_bytes < threshold then
                 (* already checkpointed elsewhere *)
                 ()
               else if
                 tail_bytes >= checkpoint_tail_mult () * threshold
               then act ~snapshot:true threshold
               else if tail_bytes >= 4 * threshold && grew
               then act ~snapshot:false threshold
               else if
                 queue_empty && waiters = 0
                 && idle_polls >= 100
               then begin
                 (* sustained idle: evict if the tail
                    grew since the last action; if it
                    did not, this tail is already
                    evicted and the snapshot waits for
                    the 16x bound or further growth *)
                 if grew then act ~snapshot:false threshold
               end
               else begin
                 Thread.delay 0.005;
                 poll
                   (if queue_empty && waiters = 0 then
                      idle_polls + 1
                    else 0)
               end
             in
             (try poll 0 with _ -> ());
             Mutex.lock srv.gc_m;
             srv.gc_checkpoint_running <- false;
             Mutex.unlock srv.gc_m)
              ())
       with _ ->
         Mutex.lock srv.gc_m;
         srv.gc_checkpoint_running <- false;
         Mutex.unlock srv.gc_m)
  in
  let run_batch batch =
    rw_lock_write srv.rw;
    Fun.protect
      ~finally:(fun () -> rw_unlock_write srv.rw)
      (fun () ->
        let apply_t0 = D.monotonic_now () in
        let memory_failed = ref false in
        let applied =
          List.map
            (fun req ->
              let result =
                try
                  with_guard srv (fun () ->
                      apply_op srv req.gc_op req.gc_args)
                with exn ->
                  (match exn with
                   | Out_of_memory | Stack_overflow ->
                       memory_failed := true
                   | _ -> ());
                  (match exn with
                   | Out_of_memory | Stack_overflow ->
                       memory_failure_result exn
                         "group commit apply"
                   | _ ->
                       err D.Other_error
                         ("group commit apply failed: "
                          ^ Printexc.to_string exn))
              in
              (req, result))
            batch
        in
        srv.stat_gc_apply_ms <-
          srv.stat_gc_apply_ms
          + int_of_float
              ((D.monotonic_now () -. apply_t0) *. 1000.0);
        let commit_t0 = D.monotonic_now () in
        let results, checkpoint_due =
          if !memory_failed && srv.dirty then begin
            (* Phase 312: an apply that ran out of
               memory may have left partial mutations
               its guard rollback could not undo;
               committing now would persist them under
               the other writers' acks.  Reload the
               acked state instead: applied-ok writes
               in this batch did not land and error
               classified, refused ops keep their own
               error.  A failed reload poisons the
               daemon (see [recover_after_memory_failure];
               the write lock is already held here, so
               reload directly). *)
            let reload_result =
              try reload srv
              with exn ->
                memory_failure_result exn "resync reload"
            in
            (match reload_result with
             | Ok () -> srv.poisoned <- None
             | Error e -> srv.poisoned <- Some e.D.message);
            ( List.map
                (fun (_req, result) ->
                  match result with
                  | Ok _ ->
                      err D.Out_of_memory_error
                        "out of memory in group commit; \
                         batch not committed"
                  | Error _ as refused -> refused)
                applied,
              false )
          end
          else if srv.dirty then begin
            let commit_result, due =
              try commit_gen srv ~defer_checkpoint:true
              with exn ->
                let reload_result =
                  try reload srv
                  with rex ->
                    memory_failure_result rex "resync reload"
                in
                (match reload_result with
                 | Ok () -> srv.poisoned <- None
                 | Error e ->
                     srv.poisoned <- Some e.D.message);
                ( (match exn with
                   | Out_of_memory | Stack_overflow ->
                       memory_failure_result exn
                         "group commit save"
                   | _ ->
                       err D.Other_error
                         ("group commit save failed: "
                          ^ Printexc.to_string exn)),
                  false )
            in
            match commit_result with
            | Ok () -> (List.map snd applied, due)
            | Error _ as e ->
                (* commit already reloaded the acked
                   state; applied-ok writes did not land
                   and must not ack, refused ops keep
                   their own error *)
                ( List.map
                    (fun (_req, result) ->
                      match result with
                      | Ok _ -> e
                      | Error _ as refused -> refused)
                    applied,
                  false )
          end
          else (List.map snd applied, false)
        in
        srv.stat_gc_commit_ms <-
          srv.stat_gc_commit_ms
          + int_of_float
              ((D.monotonic_now () -. commit_t0) *. 1000.0);
        srv.stat_gc_writes <-
          srv.stat_gc_writes + List.length batch;
        srv.gc_last_batch <- List.length batch;
        if List.length batch > srv.stat_gc_max_batch then
          srv.stat_gc_max_batch <- List.length batch;
        deliver batch results;
        if checkpoint_due then maybe_spawn_checkpoint ())
  in
  (* Phase 253: between batches, wait until queued
     readers / non-group writers have actually
     drained (acquired the rw lock), not a fixed
     2ms.  The fixed yield was shorter than the
     wakeup latency of several reader handler
     threads on a loaded box, so readers queued
     behind multiple fsync batches (mixed reader
     p95 35-39ms against a ~23ms single fsync).
     Bounded at 25ms so a continuous reader stream
     cannot starve writes; only paid when waiters
     exist and more batches are queued. *)
  let yield_to_waiters () =
    let waiters () =
      Mutex.lock srv.rw.m;
      let n =
        srv.rw.readers_waiting + srv.rw.writers_waiting
      in
      Mutex.unlock srv.rw.m;
      n
    in
    if waiters () > 0 then begin
      let deadline = D.monotonic_now () +. 0.025 in
      let rec poll () =
        if waiters () > 0 && D.monotonic_now () < deadline
        then begin
          Thread.delay 0.0005;
          poll ()
        end
      in
      poll ()
    end
  in
  let drain () =
    Mutex.lock srv.gc_m;
    let batch = ref [] in
    while not (Queue.is_empty srv.gc_queue) do
      batch := Queue.pop srv.gc_queue :: !batch
    done;
    Mutex.unlock srv.gc_m;
    List.rev !batch
  in
  (* Lead for at most 2 batches, then hand off so the
     leader's own handler can write its ack frame and
     take its next request; a queued waiter takes over
     (see [wait_or_lead]).  Phase 253: the phase-252
     tenure of 16 batches made the leader's own ack
     wait out its whole tenure -- mixed-workload
     writer max was 569-635ms (16 fsync batches)
     while concurrent-write max stayed ~125ms.
     The leader's own request is in its first batch,
     so a tenure of 2 bounds its ack delay to about
     two batch commits; handoff cost is one
     condition wakeup against a ~20ms fsync, and
     the gather pause still collects the next batch
     after rotation. *)
  let lead () =
    let rec loop batches_done =
      Mutex.lock srv.gc_m;
      let empty = Queue.is_empty srv.gc_queue in
      if empty || batches_done >= 2 then begin
        srv.gc_leader <- false;
        Condition.broadcast srv.gc_c
      end;
      Mutex.unlock srv.gc_m;
      if empty || batches_done >= 2 then ()
      else begin
        let batch = drain () in
        let batch =
          if
            List.length batch < 16
            && (srv.gc_last_batch > 1
                || D.monotonic_now ()
                   < srv.gc_contended_until)
          then begin
            (* gather pause: concurrent writers proven,
               collect the acked clients' next writes
               still on the round trip (see header).
               Phase 266: also armed by recent
               contention (see [gc_contended_until]);
               the pause is the operator knob
               OPENCODE_DUCK_GC_GATHER_MS (default
               1.5ms, 0 disables, cap 10ms) so the
               batching/latency trade is A/B-able
               without a rebuild.  A lone writer
               inside the contention window pays the
               pause once per write; the window is
               500ms past the last queued arrival. *)
            let gather_s =
              match
                Sys.getenv_opt "OPENCODE_DUCK_GC_GATHER_MS"
              with
              | Some raw -> (
                  match float_of_string_opt (String.trim raw) with
                  | Some ms when ms >= 0.0 && ms <= 10.0 ->
                      ms /. 1000.0
                  | _ -> 0.0015)
              | None -> 0.0015
            in
            if gather_s > 0.0 then begin
              Thread.delay gather_s;
              batch @ drain ()
            end
            else batch
          end
          else batch
        in
        run_batch batch;
        Mutex.lock srv.gc_m;
        let more_queued =
          not (Queue.is_empty srv.gc_queue)
        in
        Mutex.unlock srv.gc_m;
        if more_queued then yield_to_waiters ();
        loop (batches_done + 1)
      end
    in
    try loop 0
    with exn ->
      (* Never strand queued writers: hand leadership
         back and error everything still queued that
         has no result yet. *)
      Mutex.lock srv.gc_m;
      srv.gc_leader <- false;
      let stranded = ref [] in
      while not (Queue.is_empty srv.gc_queue) do
        stranded := Queue.pop srv.gc_queue :: !stranded
      done;
      let stranded_result =
        match exn with
        | Out_of_memory | Stack_overflow ->
            memory_failure_result exn "group commit leader"
        | _ ->
            err D.Other_error
              ("group commit leader failed: "
               ^ Printexc.to_string exn)
      in
      List.iter
        (fun req ->
          if req.gc_result = None then
            req.gc_result <- Some stranded_result)
        !stranded;
      if own.gc_result = None then
        own.gc_result <- Some stranded_result;
      Condition.broadcast srv.gc_c;
      Mutex.unlock srv.gc_m
  in
  Mutex.lock srv.gc_m;
  Queue.add own srv.gc_queue;
  (* Phase 266: queueing behind an active leader
     proves concurrent writers even when every
     batch so far drained one (see
     [gc_contended_until]). *)
  if srv.gc_leader then
    srv.gc_contended_until <-
      D.monotonic_now () +. 0.5;
  let rec wait_or_lead () =
    match own.gc_result with
    | Some result ->
        Mutex.unlock srv.gc_m;
        result
    | None ->
        if srv.gc_leader then begin
          Condition.wait srv.gc_c srv.gc_m;
          wait_or_lead ()
        end
        else begin
          srv.gc_leader <- true;
          Mutex.unlock srv.gc_m;
          lead ();
          Mutex.lock srv.gc_m;
          wait_or_lead ()
        end
  in
  wait_or_lead ()

(* Run one frame's op under the lock discipline above
   and return the reply payload; the caller writes the
   frame after this returns (lock released, except a
   session holding an open transaction).  An
   unexpected exception mid-write resyncs memory to
   the last acked state before propagating to the
   connection handler, which then drops only that
   connection (rolling its transaction back). *)

(* Phase 254: snapshot-generation reads.  A point
   read used to queue behind the rw write lock for
   a whole group-commit fsync (mixed-workload reader
   p95 19-44ms against sqlite WAL's ~0.2ms, where
   readers read the last committed WAL snapshot
   without waiting for the writer).  For plain-main
   daemons, eligible point reads now run against a
   cached lazy load of the acked file state -- the
   file itself is the snapshot generation: journal
   appends land past the snapshot end and never
   mutate bytes a loaded generation points into, a
   torn tail frame drops on load exactly as crash
   recovery drops it, and a complete frame whose
   fsync is still in flight is visible the same way
   a WAL commit frame is visible to a fresh reader
   before the writer's ack.  An acked write grows
   the file (or a checkpoint renames over it), so
   read-your-writes holds by refreshing the cached
   generation with the appended frames before
   serving.  A checkpoint rename during
   a read changes the inode: the result is discarded
   and retried on the new generation (bounded, then
   the locked path), so a reader never answers from
   offsets into a replaced file.  Phase 279 admits
   sealed mains on the session work file (see
   [snapshot_read]); FTS ops (manager sync
   is keyed to the live db value), list streams,
   batch frames and transaction sessions keep the
   locked path unchanged.  Concurrent snapshot
   readers share the one cached db value and
   serialize on its per-db lock, as embedded
   readers of one db value do. *)
let is_snapshot_read_op = function
  | "kv_get" | "kv_scan" | "row_get" | "row_get_many"
  | "row_exists_many" | "lookup_many" | "list_key_hashes"
  | "stats" | "lease_get" | "claim_get"
  (* Phase 256: [fts_list] reads only the registry
     table, so it is snapshot-safe as-is.  [row_list]
     joins under a row-count gate in
     [snapshot_read]: [select_all] materializes the
     table inside the generation, so an unbounded
     list would pin a whole table per pool
     generation in daemon RSS; past the gate the
     locked path serves it exactly as before.
     Attached-schema qualified reads joined in
     phase 264 (mounts mirror, see below) and
     FTS search stays
     locked (manager sync + sidecar persist are
     keyed to the live db value; a per-generation
     manager would race the shared sidecar). *)
  | "fts_list" | "row_list"
  (* Phase 262: qualified reads whose schema is
     [main] (or a bare table name, which resolves
     to main) are snapshot-safe: [resolve_qualified]
     on a snapshot generation answers them from
     the generation itself, exactly as the locked
     path answers from the live db, and the
     generation refresh gives read-your-writes.
     [snapshot_read] gates on the schema before
     picking a generation.  Phase 264 admits
     attached-schema qualified reads too: the
     server keeps a mounts mirror (the live
     registry sits behind the db lock, held
     through commit fsync) and the generation
     mirrors each mount file; sealed mounts,
     intent-pending mounts and unknown schemas
     fall back to the locked path, as do
     [attached] itself and the qualified stream.
     [row_list_qualified] carries the same
     row-count gate as [row_list]. *)
  | "row_get_qualified" | "row_list_qualified" ->
      true
  | _ -> false

(* [Some table] when [qualified] names a main
   table (bare or [main.table], case-insensitive
   schema, mirroring [D.resolve_qualified]);
   [None] for an attached schema or a malformed
   name, whose exact error the locked path owns. *)
let qualified_main_table qualified =
  match String.index_opt qualified '.' with
  | None -> if qualified = "" then None else Some qualified
  | Some i ->
      let schema = String.sub qualified 0 i in
      let table =
        String.sub qualified (i + 1)
          (String.length qualified - i - 1)
      in
      if
        schema <> "" && table <> ""
        && String.lowercase_ascii schema = "main"
      then Some table
      else None

let snap_row_list_max_rows = 8192

let snap_pool_cap () =
  match Sys.getenv_opt "OPENCODE_DUCK_SNAP_POOL" with
  | Some raw -> (
      match int_of_string_opt (String.trim raw) with
      | Some n when n >= 1 && n <= 16 -> n
      | _ -> 4)
  | None -> 4

(* Drop idle generations past the first (FTS peak
   hygiene); busy ones stay until their read ends
   and a later trim collects them. *)
let trim_snap_pool srv =
  Mutex.lock srv.snap_m;
  (match srv.snap_pool with
   | [] | [ _ ] -> ()
   | first :: rest ->
       srv.snap_pool <-
         first
         :: List.filter
              (fun gen ->
                if Mutex.try_lock gen.gen_m then begin
                  Mutex.unlock gen.gen_m;
                  false
                end
                else true)
              rest);
  Mutex.unlock srv.snap_m

(* [Some result] when the snapshot path served the
   read, [None] to fall back to the locked path.
   Each pool generation advances incrementally
   ([D.refresh_snapshot_classified] replays only the
   journal frames appended since it was loaded), so
   a read after an acked write pays the new frame,
   not a fresh directory parse and whole-tail
   replay per generation.  Phase 255: readers pick
   a free generation by try-lock and the pool grows
   (to [snap_pool_cap]) only when every generation
   is busy, so concurrent point reads run in
   parallel instead of serializing on one
   generation's lock; a lone reader keeps exactly
   one generation resident.  The op runs under the
   generation's own mutex (refresh cannot advance
   it mid-op), and the pre-read stat is handed to
   refresh so a read stats twice, not three times.
   Semantics per generation are the phase-254 ones:
   read-your-writes by refresh, rename under the
   read discards and retries bounded, then the
   locked path.

   Phase 279: a sealed main reads its session work
   file -- the plaintext file inside the session's
   0700 private directory -- exactly as a plain main
   reads [db_path].  The work file is the acked
   state by construction: an open transaction lives
   only in memory and never touches it, so a reader
   racing a transaction holder answers the pre-txn
   acked state instead of queueing behind the write
   lock (phase 278 measured that queue at a 443ms
   median under a 400ms hold); commit saves the work
   file first and seals + fsyncs before the ack, so
   refresh after the ack gives read-your-writes, and
   rollback / savepoint rollback write nothing the
   snapshot could see.  One honest window, the same
   terms the plain path already states above: while
   a commit is in flight the work file may already
   carry the appended frame before the sealed fsync
   lands, so a snapshot read can observe a complete
   but not yet acked frame, WAL-like; it can never
   observe an uncommitted transaction row, because
   those bytes do not exist in the file until the
   commit save.  Work-file renames -- snapshot
   rewrite at checkpoint evict / reseal, unseal
   rename on reload -- change the inode and ride
   the same stat discipline as a plain checkpoint
   rename: refresh refuses the stale generation,
   the post-read stat discards a result read across
   the rename, bounded retries re-read the new
   generation, then the locked path; a reader never
   answers from the wrong generation.  Attached
   qualified reads mirror mounts as in phase 264
   (a plain mount under a sealed main joins; a
   sealed mount's file is sealed bytes, its mirror
   load fails and the read falls back to the locked
   path, as does a pending cross-file intent beside
   any mount).  A sealed main whose work file does
   not exist yet (fresh file, nothing acked) stats
   as missing and keeps the locked path, exactly
   like a missing plain file.  OPENCODE_DUCK_SEALED_SNAP=off
   restores the pre-279 locked path for sealed
   mains (A/B / rollback). *)
(* Phase 280 helpers shared by [snapshot_read] and
   the list snapshot spool ([dispatch_list]): pick or
   grow a pool generation (returned locked), the
   mount snapshot source, and the sealed residency
   drop. *)
let pick_snap_gen srv =
  Mutex.lock srv.snap_m;
  let gen =
    let rec pick = function
      | [] -> None
      | gen :: rest ->
          if Mutex.try_lock gen.gen_m then Some gen
          else pick rest
    in
    match pick srv.snap_pool with
    | Some gen -> Some gen
    | None ->
        if List.length srv.snap_pool < snap_pool_cap ()
        then begin
          let gen =
            { gen_db = None; gen_m = Mutex.create () }
          in
          Mutex.lock gen.gen_m;
          srv.snap_pool <- srv.snap_pool @ [ gen ];
          Some gen
        end
        else
          (* pool full and all busy: queue on the
             first generation *)
          match srv.snap_pool with
          | first :: _ ->
              Mutex.unlock srv.snap_m;
              Mutex.lock first.gen_m;
              Mutex.lock srv.snap_m;
              Some first
          | [] -> None
  in
  Mutex.unlock srv.snap_m;
  gen

let mount_snap_source mount =
  Option.value mount.D.att_snap_path
    ~default:mount.D.att_path

let sealed_snap_off () =
  D.env_is_off "OPENCODE_DUCK_SEALED_SNAP"

(* A generation that mirrored sealed state (sealed
   main, or a sealed mount under any main) drops
   after the read for the phase-279 residency bound;
   plain generations keep phase-254 retention. *)
let drop_gen_if_sealed srv gen attached =
  let sealed_mount =
    match attached with
    | `Attached (_, mount) -> mount.D.att_snap_path <> None
    | `Main -> false
  in
  if srv.sealed <> None || sealed_mount then begin
    Mutex.lock gen.gen_m;
    gen.gen_db <- None;
    Mutex.unlock gen.gen_m;
    srv.compact_pending <- true
  end

let snapshot_read srv op args =
  let snap_path =
    match srv.sealed with
    | None -> Some srv.db_path
    | Some session ->
        if
          D.env_is_off "OPENCODE_DUCK_SEALED_SNAP"
        then None
        else Some (Duck_sealed.session_work_path session)
  in
  match snap_path with
  | None -> None
  | Some snap_path ->
    (* Phase 264: attached-schema qualified reads
       join the snapshot path.  The schema resolves
       against the mount registry mirror (brief
       copy under [mounts_m]); an unknown or
       malformed schema keeps the locked path's
       exact error.  Inside the attempt the
       generation mirrors the mount files
       ([D.sync_snapshot_attachments]: lazy loads
       advanced by journal refresh, read-your-writes
       for acked attached writes, sealed mounts and
       prepared cross-file commits refused to the
       locked path), and the mount file gets the
       same rename-under-read stat discipline as
       the main file. *)
    let attached =
      if op = "row_get_qualified" || op = "row_list_qualified"
      then
        match args with
        | qualified :: _ -> (
            match String.index_opt qualified '.' with
            | None ->
                if qualified = "" then `Fallback else `Main
            | Some i ->
                let schema = String.sub qualified 0 i in
                let table =
                  String.sub qualified (i + 1)
                    (String.length qualified - i - 1)
                in
                if schema = "" || table = "" then `Fallback
                else if
                  String.lowercase_ascii schema = "main"
                then `Main
                else begin
                  Mutex.lock srv.mounts_m;
                  let mounts = srv.mounts in
                  Mutex.unlock srv.mounts_m;
                  match
                    List.find_opt
                      (fun m ->
                        String.lowercase_ascii m.D.att_name
                        = String.lowercase_ascii schema)
                      mounts
                  with
                  | Some mount
                    when mount.D.att_snap_path <> None
                         && sealed_snap_off () ->
                      (* phase 280: the off arm restores
                         the locked path for sealed
                         mounts too *)
                      `Fallback
                  | Some mount -> `Attached (mounts, mount)
                  | None -> `Fallback
                end)
        | [] -> `Fallback
      else `Main
    in
    match attached with
    | `Fallback -> None
    | (`Main | `Attached _) as attached ->
    let rec attempt retries =
      match Unix.stat snap_path with
      | exception Unix.Unix_error _ -> None
      | st -> (
          let ino = st.Unix.st_ino in
          let size = st.Unix.st_size in
          let mount_stat =
            match attached with
            | `Main -> Some None
            | `Attached (_, mount) -> (
                match Unix.stat (mount_snap_source mount) with
                | mst ->
                    Some
                      (Some
                         (mst.Unix.st_ino, mst.Unix.st_size))
                | exception Unix.Unix_error _ -> None)
          in
          match mount_stat with
          | None -> None
          | Some mount_stat ->
          (match pick_snap_gen srv with
           | None -> None
           | Some gen ->
               (* Phase 279: a rename-under-read retry
                  runs after this generation's lock is
                  released, not nested inside it -- the
                  nested form grew the pool by one
                  generation per retry and, with
                  OPENCODE_DUCK_SNAP_POOL=1, queued the
                  retry on the very generation its own
                  attempt held.  Sealed work-file
                  renames (reseal / reload) make the
                  retry path hotter than plain
                  checkpoint renames did. *)
               let outcome =
                 Fun.protect
                   ~finally:(fun () -> Mutex.unlock gen.gen_m)
                   (fun () ->
                   let db =
                     let fresh () =
                       match D.load_classified snap_path with
                       | Ok db ->
                           gen.gen_db <- Some db;
                           Some db
                       | Error _ ->
                           gen.gen_db <- None;
                           None
                     in
                     match gen.gen_db with
                     | Some db -> (
                         match
                           D.refresh_snapshot_classified
                             ~stat:st db snap_path
                         with
                         | Ok true -> Some db
                         | Ok false | Error _ -> fresh ())
                     | None -> fresh ()
                   in
                   let db =
                     match (db, attached) with
                     | Some db, `Attached (mounts, _) ->
                         if
                           D.sync_snapshot_attachments db
                             mounts
                         then Some db
                         else None
                     | db, `Main -> db
                     | None, `Attached _ -> None
                   in
                   match db with
                   | None -> `Done None
                   | Some db
                     when (op = "row_list"
                           || op = "row_list_qualified")
                          && (match args with
                              | [ name ] -> (
                                  let count =
                                    if op = "row_list" then
                                      Some
                                        (D.table_row_count db
                                           name)
                                    else
                                      D.qualified_table_row_count
                                        db name
                                  in
                                  match count with
                                  | Some count ->
                                      count
                                      > snap_row_list_max_rows
                                  | None -> true)
                              | _ -> true) ->
                       (* over the gate (or malformed
                          args, whose error shape the
                          locked path owns): fall back *)
                       `Done None
                   | Some db ->
                       let result =
                         try
                           Some
                             (D.with_db_lock db (fun () ->
                                  apply_op_db srv db op args))
                         with _ -> None
                       in
                       let main_ok =
                         match Unix.stat snap_path with
                         | st' ->
                             st'.Unix.st_ino = ino
                             && st'.Unix.st_size >= size
                         | exception Unix.Unix_error _ -> false
                       in
                       let mount_ok =
                         match (attached, mount_stat) with
                         | `Main, _ -> true
                         | `Attached (_, mount), Some (mino, msize) -> (
                             match Unix.stat (mount_snap_source mount) with
                             | mst ->
                                 mst.Unix.st_ino = mino
                                 && mst.Unix.st_size >= msize
                             | exception Unix.Unix_error _ ->
                                 false)
                         | `Attached _, None -> false
                       in
                       if main_ok && mount_ok then
                         `Done result
                       else if retries > 0 then `Retry
                       else `Done None)
               in
               (* Phase 279: a retained sealed
                  generation is resident cache the
                  phase-229 checkpoint-eviction RSS
                  budget did not carry (60k-row sealed
                  daemon 12596KiB before, 15308KiB
                  with the generation retained, budget
                  <14336KiB; a heap-words threshold
                  did not trigger, the resident excess
                  is not all major heap).  A sealed
                  generation therefore drops after
                  every snapshot read and dispatch
                  compacts before the reply, so sealed
                  residency stays eviction-bounded;
                  the next sealed read fresh-loads the
                  work file (phase-279 reader median
                  still ~12ms against the ~440ms
                  locked queue).  Plain mains keep
                  the phase-254 retention. *)
               drop_gen_if_sealed srv gen attached;
               match outcome with
               | `Done result -> result
               | `Retry -> attempt (retries - 1)))
    in
    attempt 3

(* Phase 256: FTS helper process isolation.
   Daemon FTS after writes peaked at 65-67MB
   VmHWM (phase255 write-first shape): the index
   sync/build materializes docs + postings in the
   daemon, and the manager retains them, so both
   the peak and the steady RSS carry the index
   for the daemon's life -- against a sqlite
   process that never builds an in-memory index.
   Sidecar mmap would not fix that (the sidecar
   is ~2.3MB; the peak is the decoded/built
   index), so FTS search-class ops delegate to a
   long-lived helper process ([duck fts-serve],
   same binary) that owns the manager and exits
   after an idle bound, returning its pages to
   the OS.  The daemon's VmHWM then never carries
   the index build; total process-tree RSS during
   an FTS burst is daemon + helper, honestly
   higher than in-process, and steady state after
   the idle bound is the daemon alone.

   Semantics: the helper loads the acked file
   state and reloads when its stat moves, exactly
   the snapshot-generation terms point reads use
   (read-your-writes for acked writes; a search
   racing an unacked writer sees the last acked
   generation, WAL-like, where the locked path
   queued behind the writer).  Delegation is
   refused -- in-process path unchanged -- for
   a dirty (unacked) daemon state, transaction
   sessions and batch frames (dispatch never
   routes those here), and when
   OPENCODE_DUCK_FTS_HELPER=off.  (Sealed mains
   delegate on the session work file since
   phase 269; attached schemas delegate since
   phase 270, the FTS registry/source being
   main-schema only.)
   Any helper spawn/connect/protocol failure
   falls back to the in-process path for that
   op; the helper never writes the db file (the
   sidecar cache persist is the same atomic
   temp+rename the daemon manager did, and its
   trust-stat checks guard cross-generation
   races).  [fts_drop] forget is daemon-local
   and the helper re-checks definitions per
   query.
   Phase 257: [fts_create] on the plain write
   path saves the registry first (the same
   fsync-before-ack commit, just ordered before
   the refresh instead of after it), then
   delegates the refresh build to the helper
   ([fts_refresh] arm); helper refusal/failure
   falls back to the in-process refresh, and a
   refresh error after a changed create rolls
   the registry row back with a second commit,
   preserving the old all-or-nothing ack.
   Transaction/batch/idem [fts_create] built
   in-process until phase 277, which defers
   the refresh to the ack point and delegates
   it like the plain path (in-frame searches
   still build in-process for
   read-your-writes). *)

let is_fts_helper_op = function
  | "fts_search" | "fts_bm25" | "fts_snippet"
  | "fts_highlight" | "fts_stats" ->
      true
  | _ -> false

(* [fts_helper_hook] is defined above [commit_gen] (phase 277). *)


(* Phase 301: refuse a write frame before applying it
   when the plaintext base file has vanished.  The
   commit-time [save] refusal alone left the refused
   op in the retained journal, so the client's
   natural retry after restoring the file applied it
   a second time (duplicate row from one acked
   retry).  Pre-checking here keeps the refused
   frame out of memory entirely; reads, ping and
   transaction control still run, and the sealed
   daemon is exempt (missing envelope reseals).
   A transaction that already holds applied writes
   when the file vanishes still refuses at commit
   with the journal retained (embedded contract);
   retrying its ops after restore can duplicate,
   stated in docs. *)
let vanished_write_refusal srv =
  if not (serve_lock_intact srv) then
    Some
      (err D.Other_error
         "save: serve lock vanished/replaced under us \
          (lock file deleted or replaced; another \
          daemon may be serving); journal retained, \
          restart the daemon and retry")
  else
    match srv.sealed with
    | Some _ -> None
    | None ->
        if D.base_vanished srv.db srv.db_path then
          Some
            (err D.Other_error
               "save: base file vanished under us (deleted \
                or moved away); journal retained, restore \
                the file or reload and retry")
        else if D.base_shrunk srv.db srv.db_path then
          (* phase 302: pre-check shrink exactly like
             vanish, so the refused frame never enters
             the journal and restore + retry cannot
             duplicate it *)
          Some
            (err D.Other_error
               "save: base file truncated/shrunk under us \
                (external truncation); journal retained, \
                restore the file or reload and retry")
        else None

let dispatch_body srv session op args =
  (* Phase 255: FTS ops carry the daemon's memory
     peak; idle snapshot generations past the first
     are dropped before one runs. *)
  (match op with
   | "fts_search" | "fts_bm25" | "fts_snippet"
   | "fts_highlight" | "fts_stats" ->
       trim_snap_pool srv
   | _ -> ());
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
            srv.fts_defer_refresh <- true;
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
                   else begin
                     flush_fts_pending srv;
                     Ok []
                   end))
  | ("attach" | "detach"), _ when session.txn <> None ->
      (* write lock already held by this session;
         phase-209 semantics inside the transaction *)
      apply_op srv op args
  | ("attach" | "detach"), _ ->
      (* lifecycle ops: exclusive lock, no main save --
         attach creates the attached file itself and
         detach flushes it (embedded semantics) *)
      with_write srv.rw (fun () ->
          try apply_op srv op args
          with exn ->
            ignore (reload srv);
            raise exn)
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
          srv.fts_defer_refresh <- true;
          Fun.protect
            ~finally:(fun () -> srv.fts_defer_refresh <- false)
            (fun () ->
              try apply_batch srv ~in_txn:false ~save:true args
              with exn ->
                ignore (reload srv);
                raise exn))
  | "idem", key :: inner :: inner_args ->
      with_write srv.rw (fun () ->
          srv.fts_defer_refresh <- true;
          Fun.protect
            ~finally:(fun () -> srv.fts_defer_refresh <- false)
            (fun () ->
              try
                let result =
                  apply_idem srv ~in_txn:false key inner
                    inner_args
                in
                if srv.dirty then write_op srv result
                else result
              with exn ->
                ignore (reload srv);
                raise exn))
  | "fts_create", _ when session.txn = None ->
      (* phase 257: registry save, then delegated
         refresh (see the phase-256 comment above) *)
      with_write srv.rw (fun () ->
          try
            match
              fts_create_apply srv srv.db args ~refresh:false
            with
            | Error _ as e -> write_op srv e
            | Ok (changed, name) -> (
                (* Phase 268: overlapped build.  For a
                   newly created index, send the helper
                   the explicit-definition build frame
                   before the registry commit so the
                   build (~115ms) overlaps the commit
                   fsync (~25ms); the helper syncs from
                   the acked source rows with the
                   sidecar persist suppressed, and the
                   post-commit deferred refresh
                   persists with the post-commit trust
                   stat.  The ack still waits for both
                   the fsync and the build+persist, so
                   durability and the all-or-nothing
                   rollback below are unchanged; a
                   refused/failed begin falls back to
                   the phase-266 prewarm +
                   commit-then-refresh shape. *)
                let begun =
                  changed
                  &&
                  match args with
                  | [ _; table; column ] ->
                      !fts_helper_hook srv "fts_build_begin"
                        [ name; table; column; "unicode61" ]
                      = Some (Ok [])
                  | [ _; table; column; tokenizer ] ->
                      !fts_helper_hook srv "fts_build_begin"
                        [ name; table; column; tokenizer ]
                      = Some (Ok [])
                  | _ -> false
                in
                if not begun then
                  ignore
                    (!fts_helper_hook srv "fts_prewarm" []);
                let commit_result =
                  try
                    if srv.dirty then commit srv else Ok ()
                  with exn ->
                    if begun then
                      ignore
                        (!fts_helper_hook srv
                           "fts_build_wait" [ name ]);
                    raise exn
                in
                match commit_result with
                | Error _ as e ->
                    if begun then
                      ignore
                        (!fts_helper_hook srv
                           "fts_build_wait" [ name ]);
                    e
                | Ok () -> (
                    let refreshed =
                      match
                        !fts_helper_hook srv
                          (if begun then "fts_build_wait"
                           else "fts_refresh")
                          [ name ]
                      with
                      | Some (Ok _) -> Ok ()
                      | Some (Error _ as e) -> e
                      | None ->
                          let r =
                            Duck_fts.refresh srv.fts srv.db
                              name
                          in
                          (* phase 270: helper refused;
                             demote the in-process build
                             to lazy form (next search
                             re-decodes) instead of
                             retaining it in the daemon *)
                          ignore
                            (Duck_fts.demote_materialized
                               srv.fts);
                          if
                            (Gc.quick_stat ()).Gc.heap_words
                            > 1_048_576
                          then srv.compact_pending <- true;
                          r
                    in
                    match refreshed with
                    | Ok () -> Ok []
                    | Error _ as e ->
                        if changed then begin
                          (* roll the registry back so a
                             failed create acks nothing,
                             as before phase 257 *)
                          ignore
                            (Duck_fts.drop srv.db name);
                          Duck_fts.forget srv.fts name;
                          srv.dirty <- true;
                          ignore (commit srv)
                        end;
                        e))
          with exn ->
            ignore (reload srv);
            raise exn)
  | _ when is_group_write_op op -> group_write srv op args
  | _ when is_write_op op ->
      with_write srv.rw (fun () ->
          try
            let result = apply_op srv op args in
            if srv.dirty then write_op srv result else result
          with exn ->
            ignore (reload srv);
            raise exn)
  | _ when is_fts_helper_op op -> (
      (* phase 256: helper isolation, in-process
         fallback (see [fts_helper_call]) *)
      match !fts_helper_hook srv op args with
      | Some result -> result
      | None ->
          with_read srv.rw (fun () -> apply_op srv op args))
  | _ when is_snapshot_read_op op -> (
      match snapshot_read srv op args with
      | Some result ->
          (* Phase 279: a sealed snapshot read that
             dropped its generation for residency
             (see [snapshot_read]) compacts before
             the reply, not at the handler loop
             head, so the RSS bound holds when the
             client observes the answer. *)
          if srv.compact_pending then begin
            srv.compact_pending <- false;
            if
              srv.allow_shutdown
              || (Gc.stat ()).Gc.heap_words < 4_194_304
            then begin
              Gc.compact ();
              ignore (D.malloc_trim ())
            end
          end;
          result
      | None ->
          with_read srv.rw (fun () -> apply_op srv op args))
  (* Phase 279: [identify] answers the immutable
     [db_path] and touches no db state, like [ping];
     as a read op it queued behind a transaction
     holder, so a fresh connection's point read
     still waited out the hold on the connect-time
     identify check even with snapshot reads
     bypassing (the phase-278 fork-connect shape).
     Lock-free here; the batch sub-op and in-txn
     forms keep the apply_op answer, byte-identical. *)
  | "identify", [] -> Ok [ srv.db_path ]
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
  if held then `Busy
  else
    let lock_path = db_path ^ ".serve.lock" in
    match
      Unix.openfile lock_path [ Unix.O_CLOEXEC; Unix.O_CREAT; Unix.O_RDWR ] 0o600
    with
    | exception Unix.Unix_error (_, _, _) ->
        Mutex.lock registry_mutex;
        Hashtbl.remove registry db_path;
        Mutex.unlock registry_mutex;
        `Busy
    | fd -> (
        (* phase 298: a FIFO/device serve.lock fails
           lockf as if busy until the timeout; refuse
           classified at once instead *)
        match (Unix.fstat fd).Unix.st_kind with
        | Unix.S_REG -> (
        (* phase 277 comment below *)
        (* Phase 277: the FTS helper is spawned from
           the daemon and inherited this fd, so after
           a kill-9 the lock stayed held by the
           helper until its idle exit and a restarted
           daemon queued on busy-timeout (measured:
           sealed restart connect reset past 5s).
           Close-on-exec keeps the lock the daemon's
           alone; listen/accept fds below likewise. *)
        Unix.set_close_on_exec fd;
        match Unix.lockf fd Unix.F_TLOCK 0 with
        | () ->
            (* Phase 302: the lock path may have been
               deleted/replaced between open and lockf,
               leaving this daemon holding a lock on an
               unlinked inode while another daemon locks
               the fresh path inode.  Verify the path
               still names the held inode; on mismatch
               report busy so [acquire] retries against
               the current path (and queues on the real
               holder).  Deletion after acquire is caught
               per-write by [serve_lock_intact]. *)
            let path_names_held =
              match Unix.stat lock_path with
              | st ->
                  let held = Unix.fstat fd in
                  st.Unix.st_ino = held.Unix.st_ino
                  && st.Unix.st_dev = held.Unix.st_dev
              | exception Unix.Unix_error _ -> false
            in
            if path_names_held then `Acquired fd
            else begin
              (try Unix.lockf fd Unix.F_ULOCK 0
               with Unix.Unix_error _ -> ());
              Unix.close fd;
              Mutex.lock registry_mutex;
              Hashtbl.remove registry db_path;
              Mutex.unlock registry_mutex;
              `Busy
            end
        | exception Unix.Unix_error _ ->
            Unix.close fd;
            Mutex.lock registry_mutex;
            Hashtbl.remove registry db_path;
            Mutex.unlock registry_mutex;
            `Busy)
        | kind ->
            Unix.close fd;
            Mutex.lock registry_mutex;
            Hashtbl.remove registry db_path;
            Mutex.unlock registry_mutex;
            `Refused (D.not_regular_error lock_path kind))

let release db_path fd =
  (try Unix.lockf fd Unix.F_ULOCK 0 with Unix.Unix_error _ -> ());
  Unix.close fd;
  Mutex.lock registry_mutex;
  Hashtbl.remove registry db_path;
  Mutex.unlock registry_mutex

let acquire ~db_path ~busy_timeout_ms =
  let deadline =
    D.monotonic_now ()
    +. (float_of_int (max 0 busy_timeout_ms) /. 1000.0)
  in
  let rec go () =
    match try_acquire db_path with
    | `Acquired fd -> Ok fd
    | `Refused e -> Error e
    | `Busy ->
        if D.monotonic_now () >= deadline then
          err D.Lock_timeout "database is locked"
        else begin
          Unix.sleepf 0.005;
          go ()
        end
  in
  go ()

(* ---- phase 219: streaming list replies ----

   [row_list] / [row_list_qualified] keep their exact
   single-frame wire shape, but the daemon no longer
   materializes the table or the frame: pass 1 folds the
   table streamed (validating every segment and measuring
   the payload), pass 2 folds again writing fields
   piecewise through a bounded buffer.  An error in pass 1
   is the ordinary [err] frame with nothing sent, exactly
   as before; an error in pass 2 (the file changed under
   the fold) cannot be framed honestly, so the connection
   drops -- the client sees a lost connection, never a
   truncated ok frame.

   [row_list_stream] / [row_list_qualified_stream] are
   the one-pass form for fold consumers: zero or more
   [id, "chunk", nrows, ncols, cells...] frames (bounded
   rows/bytes per chunk), then [id, "ok", total, ncols],
   or [id, "err", kind, message] -- possibly after some
   chunks, when a later segment is corrupt; the consumer
   has then seen a prefix, exactly as sqlite stepping
   surfaces an error mid-scan.  Additive ops on protocol
   1: an old daemon answers [unknown op], which the thin
   client treats as the negotiation signal to fall back
   to [row_list].  Not batchable and not idem-wrappable:
   a batch sub-op [row_list] keeps the whole-frame reply
   inside the batch frame.  The stream runs under the
   read lock (or the session's transaction lock), so a
   slow reader stalls writers for the stream's duration;
   chunks are bounded so a reading client drains fast. *)

let stream_chunk_rows = 512
let stream_spool_counter = ref 0
let stream_chunk_bytes = 256 * 1024

let cell_field_len = function
  | D.Null -> 1
  | D.Int i -> 1 + String.length (Int64.to_string i)
  | D.Text s -> 1 + String.length s

let fold_table_db db qualified name init f =
  if qualified then
    D.fold_rows_qualified_classified db name init f
  else D.fold_rows_classified db name init f

let fold_table srv qualified name init f =
  fold_table_db srv.db qualified name init f

let stream_ncols_db db qualified name =
  if qualified then 0
  else
    match D.table_columns db name with
    | Some columns -> List.length columns
    | None -> 0

let stream_ncols srv qualified name =
  stream_ncols_db srv.db qualified name

(* Phase 348 batch helpers: rows accumulate 512 at a
   time (bounded, ~100KiB on the 20k shape) and are
   measured/encoded in C into a bounded 256KiB
   reusable Bytes; a batch that does not fit (a
   single huge cell) or any C -1 takes the exact
   per-cell OCaml encode for that batch. *)
let rowlist_batch_rows = 512
let rowlist_buf_bytes = 256 * 1024

let measure_batch_ocaml batch =
  List.fold_left
    (fun acc row ->
      acc
      + List.fold_left
          (fun a cell -> a + 4 + cell_field_len cell)
          0 row)
    0 batch

let measure_batch batch =
  if rowlist_c_enabled () then begin
    let n = measure_cells_batch_c batch in
    if n >= 0 then n else measure_batch_ocaml batch
  end
  else measure_batch_ocaml batch

(* Write one [row_list] reply frame streamed; returns
   [false] when an [err] frame was written instead. *)
let write_row_list_frame_db db fd id qualified name =
  let measured =
    let batch = ref [] in
    let batch_n = ref 0 in
    let bytes = ref 0 in
    let flush_batch () =
      if !batch_n > 0 then begin
        bytes := !bytes + measure_batch (List.rev !batch);
        batch := [];
        batch_n := 0
      end
    in
    let result =
      fold_table_db db qualified name (0, 0)
        (fun (rows, _ncols) row ->
          batch := row :: !batch;
          incr batch_n;
          if !batch_n >= rowlist_batch_rows then flush_batch ();
          (rows + 1, List.length row))
    in
    match result with
    | Ok (rows, ncols) ->
        flush_batch ();
        Ok (rows, ncols, !bytes)
    | Error _ as e -> e
  in
  match measured with
  | Error e ->
      write_frame fd
        [ id; "err"; D.error_kind_to_string e.kind; e.message ];
      false
  | Ok (total, row_ncols, cells_bytes) ->
      let ncols = if total = 0 then 0 else row_ncols in
      let header_fields =
        [ id; "ok"; string_of_int total; string_of_int ncols ]
      in
      let payload_len =
        List.fold_left
          (fun acc f -> acc + 4 + String.length f)
          cells_bytes header_fields
      in
      let buf = Buffer.create 65536 in
      let flush () =
        if Buffer.length buf > 0 then begin
          write_all fd (Buffer.contents buf);
          Buffer.clear buf
        end
      in
      let put_field f =
        put_u32 buf (String.length f);
        Buffer.add_string buf f;
        if Buffer.length buf >= 65536 then flush ()
      in
      put_u32 buf payload_len;
      List.iter put_field header_fields;
      let cbuf = Bytes.create rowlist_buf_bytes in
      let batch = ref [] in
      let batch_n = ref 0 in
      let encode_batch_ocaml rows_batch =
        List.iter
          (fun row ->
            List.iter
              (fun cell -> put_field (cell_to_field cell))
              row)
          rows_batch
      in
      let flush_batch () =
        if !batch_n > 0 then begin
          let rows_batch = List.rev !batch in
          batch := [];
          batch_n := 0;
          let done_c =
            rowlist_c_enabled ()
            &&
            let n = encode_cells_batch_c rows_batch cbuf 0 in
            if n >= 0 then begin
              flush ();
              write_all_bytes fd cbuf n;
              true
            end
            else false
          in
          if not done_c then encode_batch_ocaml rows_batch
        end
      in
      let written =
        fold_table_db db qualified name 0 (fun rows row ->
            batch := row :: !batch;
            incr batch_n;
            if !batch_n >= rowlist_batch_rows then flush_batch ();
            rows + 1)
      in
      (match written with Ok _ -> flush_batch () | Error _ -> ());
      (match written with
       | Ok rows when rows = total -> flush ()
       | _ ->
           (* pass 2 diverged: the frame is already partly
              written, so drop the connection rather than
              frame a lie *)
           raise (Unix.Unix_error (Unix.EPIPE, "row_list", "")));
      true

(* Write one [row_list_stream] reply: chunk frames then
   the ok/err terminator. *)
let write_row_list_stream_db db fd id qualified name =
  let chunk = ref [] in
  let chunk_rows = ref 0 in
  let chunk_bytes = ref 0 in
  let ncols = ref (stream_ncols_db db qualified name) in
  let flush_chunk () =
    if !chunk_rows > 0 then begin
      let rows_batch = List.rev !chunk in
      let header =
        [ id; "chunk"; string_of_int !chunk_rows;
          string_of_int !ncols ]
      in
      let done_c =
        rowlist_c_enabled ()
        &&
        let cells_len = measure_cells_batch_c rows_batch in
        if cells_len < 0 then false
        else begin
          let header_len = fields_payload_len header in
          let frame = Bytes.create (4 + header_len + cells_len) in
          Bytes.set_int32_be frame 0
            (Int32.of_int (header_len + cells_len));
          encode_fields_c header frame 4 = header_len
          && encode_cells_batch_c rows_batch frame (4 + header_len)
             = cells_len
          &&
          (write_all_bytes fd frame (Bytes.length frame);
           true)
        end
      in
      if not done_c then
        write_frame fd
          (header
           @ List.concat_map (List.map cell_to_field) rows_batch);
      chunk := [];
      chunk_rows := 0;
      chunk_bytes := 0
    end
  in
  let result =
    fold_table_db db qualified name 0 (fun total row ->
        if !ncols = 0 then ncols := List.length row;
        chunk := row :: !chunk;
        incr chunk_rows;
        (* exact old chunk_bytes accounting: sum of
           field lengths, via C measure minus the
           per-field u32 headers when available *)
        let row_field_bytes =
          if rowlist_c_enabled () then begin
            let n = measure_cells_batch_c [ row ] in
            if n >= 0 then n - (4 * List.length row)
            else
              List.fold_left
                (fun acc cell -> acc + cell_field_len cell)
                0 row
          end
          else
            List.fold_left
              (fun acc cell -> acc + cell_field_len cell)
              0 row
        in
        chunk_bytes := !chunk_bytes + row_field_bytes;
        if
          !chunk_rows >= stream_chunk_rows
          || !chunk_bytes >= stream_chunk_bytes
        then flush_chunk ();
        total + 1)
  in
  match result with
  | Ok total ->
      flush_chunk ();
      write_frame fd
        [ id; "ok"; string_of_int total; string_of_int !ncols ]
  | Error e ->
      flush_chunk ();
      write_frame fd
        [ id; "err"; D.error_kind_to_string e.kind; e.message ]

let write_row_list_frame srv fd id qualified name =
  write_row_list_frame_db srv.db fd id qualified name

let write_row_list_stream srv fd id qualified name =
  write_row_list_stream_db srv.db fd id qualified name

(* Phase 280: list snapshot spool.  [row_list] /
   [row_list_stream] (and qualified forms) used to
   queue behind the rw lock for a whole transaction
   hold on plain and sealed mains alike (phase 279
   pinned that parity): the wire fold ran on the
   live db under the read lock.  Now a non-transaction
   list folds a snapshot generation -- the same
   acked file / sealed work file point reads use --
   into an anonymous spool under the generation lock,
   verifies the main/mount stat discipline, drops a
   sealed generation for residency, and only then
   copies the spool to the socket, so a transaction
   holder neither queues the list nor is stalled by
   a slow list reader, and the list answers the
   pre-txn acked state exactly as a point read does.
   Bounds/fallbacks, stated: at most [D.max_rows]
   rows (the phase-278 spool bound, tied to the table
   row cap in phase 281: no table can hold more rows
   than the cap, so no list can exceed the bound and
   the over-bound locked fallback is unreachable
   while the cap stands -- widening the cap widens
   this bound with it), unknown schema /
   malformed name / missing main file / sealed mount
   with OPENCODE_DUCK_SEALED_SNAP=off keep the locked
   path's exact errors, a spool create failure falls
   back, and OPENCODE_DUCK_LIST_SNAP=off restores the
   pre-280 locked path (A/B / rollback).  A table
   absent from the acked generation answers the
   generation's exact error frame (pre-txn semantics,
   as point reads).  Returns [Some spool_fd] ready to
   copy, [None] to fall back. *)
let snapshot_list_spool srv id stream qualified name =
  if D.env_is_off "OPENCODE_DUCK_LIST_SNAP"
  then None
  else
    let snap_path =
      match srv.sealed with
      | None -> Some srv.db_path
      | Some session ->
          if sealed_snap_off () then None
          else Some (Duck_sealed.session_work_path session)
    in
    match snap_path with
    | None -> None
    | Some snap_path ->
        let attached =
          if not qualified then `Main
          else
            match String.index_opt name '.' with
            | None -> if name = "" then `Fallback else `Main
            | Some i ->
                let schema = String.sub name 0 i in
                let table =
                  String.sub name (i + 1)
                    (String.length name - i - 1)
                in
                if schema = "" || table = "" then `Fallback
                else if
                  String.lowercase_ascii schema = "main"
                then `Main
                else begin
                  Mutex.lock srv.mounts_m;
                  let mounts = srv.mounts in
                  Mutex.unlock srv.mounts_m;
                  match
                    List.find_opt
                      (fun m ->
                        String.lowercase_ascii m.D.att_name
                        = String.lowercase_ascii schema)
                      mounts
                  with
                  | Some mount
                    when mount.D.att_snap_path <> None
                         && sealed_snap_off () ->
                      `Fallback
                  | Some mount -> `Attached (mounts, mount)
                  | None -> `Fallback
                end
        in
        (match attached with
         | `Fallback -> None
         | (`Main | `Attached _) as attached ->
             let rec attempt retries =
               match Unix.stat snap_path with
               | exception Unix.Unix_error _ -> None
               | st -> (
                   let ino = st.Unix.st_ino in
                   let size = st.Unix.st_size in
                   let mount_stat =
                     match attached with
                     | `Main -> Some None
                     | `Attached (_, mount) -> (
                         match
                           Unix.stat (mount_snap_source mount)
                         with
                         | mst ->
                             Some
                               (Some
                                  ( mst.Unix.st_ino,
                                    mst.Unix.st_size ))
                         | exception Unix.Unix_error _ -> None)
                   in
                   match mount_stat with
                   | None -> None
                   | Some mount_stat -> (
                       match pick_snap_gen srv with
                       | None -> None
                       | Some gen ->
                           let outcome =
                             Fun.protect
                               ~finally:(fun () ->
                                 Mutex.unlock gen.gen_m)
                               (fun () ->
                                 let db =
                                   let fresh () =
                                     match
                                       D.load_classified
                                         snap_path
                                     with
                                     | Ok db ->
                                         gen.gen_db <- Some db;
                                         Some db
                                     | Error _ ->
                                         gen.gen_db <- None;
                                         None
                                   in
                                   match gen.gen_db with
                                   | Some db -> (
                                       match
                                         D.refresh_snapshot_classified
                                           ~stat:st db snap_path
                                       with
                                       | Ok true -> Some db
                                       | Ok false | Error _ ->
                                           fresh ())
                                   | None -> fresh ()
                                 in
                                 let db =
                                   match (db, attached) with
                                   | Some db, `Attached (mounts, _)
                                     ->
                                       if
                                         D.sync_snapshot_attachments
                                           db mounts
                                       then Some db
                                       else None
                                   | db, `Main -> db
                                   | None, `Attached _ -> None
                                 in
                                 match db with
                                 | None -> `Done None
                                 | Some db ->
                                     let count =
                                       if qualified then
                                         D.qualified_table_row_count
                                           db name
                                       else
                                         match
                                           D.table_columns db name
                                         with
                                         | Some _ ->
                                             Some
                                               (D.table_row_count
                                                  db name)
                                         | None -> None
                                     in
                                     (match count with
                                      | Some n when n > D.max_rows ->
                                          `Done None
                                      | _ -> (
                                          let path =
                                            Filename.concat
                                              (Filename.get_temp_dir_name
                                                 ())
                                              (incr
                                                 stream_spool_counter;
                                               Printf.sprintf
                                                 "duck-list-snap-%d-%d"
                                                 (Unix.getpid ())
                                                 !stream_spool_counter)
                                          in
                                          match
                                            Unix.openfile path
                                              [ Unix.O_CLOEXEC;
                                                Unix.O_RDWR;
                                                Unix.O_CREAT;
                                                Unix.O_EXCL ]
                                              0o600
                                          with
                                          | exception
                                              Unix.Unix_error _ ->
                                              `Done None
                                          | spool_fd ->
                                              (try Unix.unlink path
                                               with
                                               | Unix.Unix_error _
                                                 ->
                                                 ());
                                              let folded =
                                                try
                                                  D.with_db_lock db
                                                    (fun () ->
                                                      if stream then
                                                        write_row_list_stream_db
                                                          db spool_fd
                                                          id qualified
                                                          name
                                                      else
                                                        ignore
                                                          (write_row_list_frame_db
                                                             db spool_fd
                                                             id
                                                             qualified
                                                             name));
                                                  true
                                                with _ -> false
                                              in
                                              let main_ok =
                                                match
                                                  Unix.stat snap_path
                                                with
                                                | st' ->
                                                    st'.Unix.st_ino
                                                    = ino
                                                    && st'.Unix.st_size
                                                       >= size
                                                | exception
                                                    Unix.Unix_error _
                                                  ->
                                                  false
                                              in
                                              let mount_ok =
                                                match
                                                  ( attached,
                                                    mount_stat )
                                                with
                                                | `Main, _ -> true
                                                | ( `Attached
                                                      (_, mount),
                                                    Some
                                                      (mino, msize) )
                                                  -> (
                                                    match
                                                      Unix.stat
                                                        (mount_snap_source
                                                           mount)
                                                    with
                                                    | mst ->
                                                        mst.Unix.st_ino
                                                        = mino
                                                        && mst.Unix.st_size
                                                           >= msize
                                                    | exception
                                                        Unix.Unix_error
                                                          _ ->
                                                        false)
                                                | `Attached _, None ->
                                                    false
                                              in
                                              if
                                                folded && main_ok
                                                && mount_ok
                                              then
                                                `Done (Some spool_fd)
                                              else begin
                                                (try
                                                   Unix.close spool_fd
                                                 with
                                                 | Unix.Unix_error _
                                                   ->
                                                   ());
                                                if
                                                  (not folded)
                                                  || retries <= 0
                                                then `Done None
                                                else `Retry
                                              end)))
                           in
                           drop_gen_if_sealed srv gen attached;
                           match outcome with
                           | `Done result -> result
                           | `Retry -> attempt (retries - 1)))
             in
             attempt 3)

let dispatch srv session op args =
  (* Phase 312: a poisoned daemon (memory failure,
     resync reload failed) refuses db ops classified
     until a resync succeeds; ping/identify stay up
     so liveness and shutdown remain reachable. *)
  match
    if op = "ping" || op = "identify" then None
    else poisoned_refusal srv
  with
  | Some e -> e
  | None ->
      if
        op = "batch" || op = "idem" || is_write_op op
        || is_group_write_op op
      then
        match vanished_write_refusal srv with
        | Some e -> e
        | None -> dispatch_body srv session op args
      else dispatch_body srv session op args

(* Dispatch one list op straight to the socket under the
   lock discipline; [true] when the op was a list op and
   the reply is fully written. *)
let dispatch_list srv session fd id op args =
  let shape =
    match (op, args) with
    | "row_list", [ name ] -> Some (false, false, name)
    | "row_list_qualified", [ name ] -> Some (false, true, name)
    | "row_list_stream", [ name ] -> Some (true, false, name)
    | "row_list_qualified_stream", [ name ] ->
        Some (true, true, name)
    | _ -> None
  in
  match shape with
  | None -> false
  | Some (stream, qualified, name) -> (
      match poisoned_refusal srv with
      | Some (Error e) ->
          write_frame fd
            [ id; "err"; D.error_kind_to_string e.kind;
              bounded_wire_message e.message ];
          true
      | _ ->
      (* Phase 269: stream/list replies run under
         the read lock, so a reader that stops
         draining stalls every writer for the
         stream's duration (measured: writer
         blocked past 1s behind a non-reading
         20k-row stream, unbounded).  Bound each
         socket write's idle time
         (OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS,
         default 5000, 0 disables): a progressing
         reader never trips it (the timeout is
         per write syscall, not per stream), a
         dead one drops the connection -- the
         same honest failure as a pass-2
         divergence -- and the lock releases.
         Restored after the reply so the
         connection's other ops keep blocking
         semantics. *)
      let timeout_s =
        match
          Sys.getenv_opt
            "OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS"
        with
        | Some raw -> (
            match int_of_string_opt (String.trim raw) with
            | Some ms when ms > 0 ->
                float_of_int (min ms 600_000) /. 1000.0
            | Some 0 -> 0.0
            | _ -> 5.0)
        | None -> 5.0
      in
      let run_to out_fd =
        if stream then
          write_row_list_stream srv out_fd id qualified name
        else
          ignore
            (write_row_list_frame srv out_fd id qualified name)
      in
      (* Phase 278: spool large list replies.  The
         fold reads segment bytes by path offset, so
         the read lock cannot simply drop mid-stream
         (a checkpoint rename would fault the fold);
         instead a large reply is folded under the
         lock into an anonymous temp file (unlinked,
         0600, O_CLOEXEC) and copied to the socket
         after the lock releases, so a slow reader
         stalls only its own connection, never
         writers (phase 277: writer median 958ms
         behind a non-reading qualified stream at a
         300ms send timeout).  Bounds, stated: spool
         only above 4096 rows (small replies drain
         inside socket buffers) and at most
         [D.max_rows] rows (phase 281: the table row
         cap itself, so every existing table's list
         spools; temp space is bounded by the cap and
         the per-cell bound); a transaction session
         keeps the
         direct path (its lock is the session's, and
         uncommitted rows must not spool).  A spool
         create failure falls back to direct; a
         mid-fold spool write failure drops the
         connection with nothing sent, the same
         honest failure as a pass-2 divergence.
         OPENCODE_DUCK_STREAM_SPOOL=off is the A/B /
         rollback arm. *)
      let spool_rows =
        if
          session.txn <> None
          || D.env_is_off "OPENCODE_DUCK_STREAM_SPOOL"
        then None
        else
          let rows =
            if qualified then
              D.qualified_table_row_count srv.db name
            else
              match D.table_columns srv.db name with
              | Some _ -> Some (D.table_row_count srv.db name)
              | None -> None
          in
          match rows with
          | Some n when n > 4096 && n <= D.max_rows -> Some n
          | _ -> None
      in
      let run_spooled () =
        let path =
          Filename.concat (Filename.get_temp_dir_name ())
            (incr stream_spool_counter;
             Printf.sprintf "duck-stream-spool-%d-%d"
               (Unix.getpid ()) !stream_spool_counter)
        in
        match
          Unix.openfile path
            [ Unix.O_CLOEXEC; Unix.O_RDWR; Unix.O_CREAT;
              Unix.O_EXCL ]
            0o600
        with
        | exception Unix.Unix_error _ ->
            with_read srv.rw (fun () -> run_to fd)
        | spool_fd ->
            (try Unix.unlink path with Unix.Unix_error _ -> ());
            Fun.protect
              ~finally:(fun () ->
                try Unix.close spool_fd
                with Unix.Unix_error _ -> ())
              (fun () ->
                with_read srv.rw (fun () -> run_to spool_fd);
                ignore (Unix.lseek spool_fd 0 Unix.SEEK_SET);
                let buf = Bytes.create 262144 in
                let rec copy () =
                  match Unix.read spool_fd buf 0 (Bytes.length buf) with
                  | 0 -> ()
                  | r ->
                      write_all fd (Bytes.sub_string buf 0 r);
                      copy ()
                in
                copy ())
      in
      Fun.protect
        ~finally:(fun () ->
          (* phase 311: restore the per-connection send
             bound, not unbounded *)
          try
            Unix.setsockopt_float fd Unix.SO_SNDTIMEO
              srv.conn_timeout_s
          with Unix.Unix_error _ -> ())
        (fun () ->
          (try
             Unix.setsockopt_float fd Unix.SO_SNDTIMEO
               timeout_s
           with Unix.Unix_error _ -> ());
          if session.txn <> None then run_to fd
          else
            (* Phase 280: snapshot generation fold first
               (no rw lock, pre-txn acked state); the
               locked spool/direct path is the fallback *)
            match
              snapshot_list_spool srv id stream qualified name
            with
            | Some spool_fd ->
                Fun.protect
                  ~finally:(fun () ->
                    try Unix.close spool_fd
                    with Unix.Unix_error _ -> ())
                  (fun () ->
                    if srv.compact_pending then begin
                      srv.compact_pending <- false;
                      if
                        srv.allow_shutdown
                        || (Gc.stat ()).Gc.heap_words
                           < 4_194_304
                      then begin
                        Gc.compact ();
                        ignore (D.malloc_trim ())
                      end
                    end;
                    ignore (Unix.lseek spool_fd 0 Unix.SEEK_SET);
                    let buf = Bytes.create 262144 in
                    let rec copy () =
                      match
                        Unix.read spool_fd buf 0
                          (Bytes.length buf)
                      with
                      | 0 -> ()
                      | r ->
                          write_all fd
                            (Bytes.sub_string buf 0 r);
                          copy ()
                    in
                    copy ())
            | None -> (
                match spool_rows with
                | Some _ -> run_spooled ()
                | None ->
                    with_read srv.rw (fun () -> run_to fd)));
      true)

(* ---- connection handling ---- *)

exception Frame_timeout

let handle_client srv fd =
  let greeted = ref false in
  let session = { txn = None } in
  (* Phase 311: connection bound (see the server
     record).  [frame_deadline] is [Some t] while a
     frame is in flight: armed at accept for the
     hello frame (bound = min(conn, idle if set)),
     re-armed at the first byte of every later
     frame, cleared between frames so idle/txn
     semantics are untouched.  Expiry drops the
     connection with the frame unprocessed (it
     never completed, so no op ran; unlike the
     between-frame idle-close there is no proof
     frame -- a mid-send client cannot be relied
     on to read one -- so a write retry after a
     mid-frame drop follows the usual unacked-op
     contract).  The send bound is per write
     syscall, so a progressing reader never trips
     it. *)
  (try
     Unix.setsockopt_float fd Unix.SO_SNDTIMEO
       srv.conn_timeout_s
   with Unix.Unix_error _ -> ());
  let hello_bound =
    match (srv.conn_timeout_s, srv.daemon_idle_s) with
    | 0.0, Some idle -> idle
    | conn, Some idle when conn > 0.0 -> min conn idle
    | conn, _ -> conn
  in
  let frame_deadline =
    ref
      (if hello_bound > 0.0 then
         Some (D.monotonic_now () +. hello_bound)
       else None)
  in
  (* Phase 221: one reusable frame buffer per
     connection; [batch] frames execute straight out
     of it ([apply_batch_raw]) under the same lock
     discipline [dispatch] applies to the field-list
     path, every other frame decodes as before.
     Phase 224: a large [batch] frame instead spools
     to an anonymous temp file in 64 KiB chunks and
     executes through a windowed source, so the frame
     buffer stays bounded however large the batch;
     the connection buffer cap for other frames is
     the existing [max_frame_bytes] bound. *)
  let frame_buf = ref (Bytes.create 0) in
  (* Phase 312: preallocated before memory pressure,
     so draining a frame whose buffer allocation
     failed needs no new allocation. *)
  let drain_buf = Bytes.create 8192 in
  let spool_fd = ref None in
  let spool_counter = ref 0 in
  let get_spool () =
    match !spool_fd with
    | Some sfd ->
        Unix.ftruncate sfd 0;
        ignore (Unix.lseek sfd 0 Unix.SEEK_SET);
        Some sfd
    | None -> (
        try
          incr spool_counter;
          let path =
            Filename.concat (Filename.get_temp_dir_name ())
              (Printf.sprintf "duck-spool-%d-%d" (Unix.getpid ())
                 !spool_counter)
          in
          let sfd =
            Unix.openfile path
              [ Unix.O_CLOEXEC; Unix.O_RDWR; Unix.O_CREAT; Unix.O_EXCL ]
              0o600
          in
          (try Unix.unlink path with Unix.Unix_error _ -> ());
          spool_fd := Some sfd;
          Some sfd
        with Unix.Unix_error _ -> None)
  in
  let read_exact_into buf off len =
    let rec go got =
      if got = len then `Full
      else begin
        (match !frame_deadline with
         | Some deadline ->
             let remaining = deadline -. D.monotonic_now () in
             if remaining <= 0.0 then raise Frame_timeout;
             (match Unix.select [ fd ] [] [] remaining with
              | [], _, _ -> raise Frame_timeout
              | _ -> ()
              | exception Unix.Unix_error _ -> ())
         | None -> ());
        match Unix.read fd buf (off + got) (len - got) with
        | 0 -> if got = 0 then `Eof else `Truncated
        | r ->
            (* first byte of a post-hello frame arms
               its completion deadline *)
            if
              got = 0 && !greeted && !frame_deadline = None
              && srv.conn_timeout_s > 0.0
            then
              frame_deadline :=
                Some (D.monotonic_now () +. srv.conn_timeout_s);
            go (got + r)
      end
    in
    go 0
  in
  (* Phase 312: best-effort request id from a payload
     whose full decode may have run out of memory, so
     the classified error frame can carry it. *)
  let id_of_payload payload payload_len =
    if payload_len < 4 then "0"
    else
      let id_len = u32_at payload 0 in
      if
        id_len < 0 || id_len > max_request_id_bytes
        || 4 + id_len > payload_len
      then "0"
      else
        try Bytes.sub_string payload 4 id_len
        with _ -> "0"
  in
  let run_batch id src args_pos =
    let reply =
      match poisoned_refusal srv with
      | Some e -> e
      | None ->
      if session.txn <> None then
        apply_batch_raw srv ~in_txn:true ~save:false src
          args_pos
      else
        with_write srv.rw (fun () ->
            srv.fts_defer_refresh <- true;
            Fun.protect
              ~finally:(fun () ->
                srv.fts_defer_refresh <- false)
              (fun () ->
                try
                  apply_batch_raw srv ~in_txn:false
                    ~save:true src args_pos
                with exn ->
                  ignore (reload srv);
                  raise exn))
    in
    (match reply with
     | Ok payload -> write_frame fd (id :: "ok" :: payload)
     | Error e ->
         write_frame fd
           [ id; "err"; D.error_kind_to_string e.kind;
             bounded_wire_message e.message ]);
    `Batch_done
  in
  let process_payload payload payload_len =
    match
      try validate_payload_fields payload payload_len
      with (Out_of_memory | Stack_overflow) as exn ->
        memory_failure_result exn "frame validation"
    with
    | Error e -> `Err (id_of_payload payload payload_len, e)
    | Ok () ->
        let batch_args_pos =
          if
            (not !greeted) || payload_len = 0
            || (payload_len >= 4
               && u32_at payload 0 > max_request_id_bytes)
          then None
          else
            let op_pos = 4 + u32_at payload 0 in
            if op_pos >= payload_len then None
            else if
              u32_at payload op_pos = 5
              && Bytes.sub_string payload (op_pos + 4) 5
                 = "batch"
            then Some (op_pos + 9)
            else None
        in
        (match batch_args_pos with
         | Some args_pos ->
             let id =
               Bytes.sub_string payload 4 (u32_at payload 0)
             in
             (try
                run_batch id
                  (batch_source_of_bytes payload payload_len)
                  args_pos
              with (Out_of_memory | Stack_overflow) as exn ->
                (* Phase 312: batch apply/save/reply ran
                   out of memory; resync or poison, then
                   a classified error frame for this id
                   and the connection closes (the batch
                   outcome is the unacked contract). *)
                ignore
                  (recover_after_memory_failure srv
                     (Some session));
                (match
                   memory_failure_result exn "batch"
                 with
                 | Error e -> `Err (id, e)
                 | Ok _ -> assert false))
         | None -> (
             match
               try
                 decode_payload_bytes_len payload payload_len
               with (Out_of_memory | Stack_overflow) as exn ->
                 memory_failure_result exn "frame decode"
             with
             | Ok fields -> `Fields fields
             | Error e ->
                 `Err (id_of_payload payload payload_len, e)))
  in
  (* Phase 229: idle-close.  Between frames (never
     mid-frame, never with an open transaction) wait
     at most the idle bound for the next frame; on
     expiry send [idle-close] and drop the connection.
     This handler is the only reader of the socket, so
     a request frame the client raced into the socket
     buffer after the timeout fired was never read --
     the idle-close frame proves it was not processed
     and the client may retry it once safely. *)
  let idle_expired () =
    (* phase 311: pre-hello waits are governed by
       the hello deadline in [read_exact_into], not
       the idle-close path (no request can have
       been processed, so no proof frame is owed) *)
    if not !greeted then false
    else
      match srv.daemon_idle_s with
      | None -> false
      | Some _ when session.txn <> None -> false
    | Some bound -> (
        match Unix.select [ fd ] [] [] bound with
        | [], _, _ -> true
        | _ -> false
        | exception Unix.Unix_error _ -> false)
  in
  (* Phase 312: a frame buffer allocation that runs
     out of memory must not kill the handler thread
     or leave the client hanging: drain the frame
     payload in small chunks (bounded by the phase-311
     frame deadline in [read_exact_into]), discarding
     it unprocessed, and recover the request id from
     its head so the classified error frame can carry
     it.  [already_read] payload bytes are already off
     the socket; [head] is their first bytes. *)
  let drain_frame_id total_len already_read head =
    let head = ref head in
    let remaining = ref (total_len - already_read) in
    (try
       while !remaining > 0 do
         let want = min !remaining 8192 in
         match read_exact_into drain_buf 0 want with
         | `Full ->
             if String.length !head < 260 then
               head :=
                 !head
                 ^ Bytes.sub_string drain_buf 0
                     (min want (260 - String.length !head));
             remaining := !remaining - want
         | _ -> remaining := 0
       done
     with Out_of_memory | Stack_overflow -> ());
    if String.length !head < 4 then "0"
    else
      let id_len =
        (Char.code !head.[0] lsl 24)
        lor (Char.code !head.[1] lsl 16)
        lor (Char.code !head.[2] lsl 8)
        lor Char.code !head.[3]
      in
      if
        id_len < 0 || id_len > max_request_id_bytes
        || 4 + id_len > String.length !head
      then "0"
      else String.sub !head 4 id_len
  in
  let frame_oom_err id =
    match
      err D.Out_of_memory_error
        "out of memory reading frame; request not processed"
    with
    | Error e -> `Err (id, e)
    | Ok _ -> assert false
  in
  let rec loop () =
    (* phase 311: between frames no frame deadline
       runs (idle/txn semantics govern); the next
       frame's first byte re-arms it *)
    if !greeted then frame_deadline := None;
    (* Phase 306: the reusable frame buffer grows to
       the largest frame on the connection and was
       retained for its whole life -- one 256MiB frame
       pinned 256MiB per connection.  Drop an oversize
       buffer back to a small one between frames
       (batch import frames are ~440KiB, far under the
       retain bound, so the hot path never churns). *)
    if Bytes.length !frame_buf > 4 * 1024 * 1024 then
      frame_buf := Bytes.create 65536;
    if srv.compact_pending then begin
      srv.compact_pending <- false;
      if
        srv.allow_shutdown
        || (Gc.stat ()).Gc.heap_words < 4_194_304
      then begin
        Gc.compact ();
        ignore (D.malloc_trim ())
      end
    end;
    if idle_expired () then begin
      write_frame fd
        [ "0"; "idle-close"; idle_close_message ];
      (* Half-close and drain briefly: closing with a
         racing request unread in the socket buffer
         would RST and could discard the idle-close
         frame before the client reads its proof.
         Drained bytes are discarded unprocessed --
         that is exactly what the frame asserts. *)
      (try Unix.shutdown fd Unix.SHUTDOWN_SEND
       with Unix.Unix_error _ -> ());
      let buf = Bytes.create 8192 in
      let deadline = D.monotonic_now () +. 0.5 in
      let rec drain () =
        if D.monotonic_now () < deadline then
          match Unix.select [ fd ] [] [] 0.1 with
          | [], _, _ -> ()
          | _ -> (
              match Unix.read fd buf 0 (Bytes.length buf) with
              | 0 -> ()
              | _ -> drain ()
              | exception Unix.Unix_error _ -> ())
          | exception Unix.Unix_error _ -> ()
      in
      drain ()
    end
    else
    let frame =
      let header = Bytes.create 4 in
      match read_exact_into header 0 4 with
      | `Eof -> `Eof
      | `Truncated ->
          (match other "truncated frame header" with
           | Error e -> `Err ("0", e)
           | Ok () -> assert false)
      | `Full ->
          let len = u32_at header 0 in
          if len < 0 || len > max_frame_bytes then
            match other "frame over size bound" with
            | Error e -> `Err ("0", e)
            | Ok () -> assert false
          else if len <= 128 * 1024 || not !greeted then begin
            match
              try
                if Bytes.length !frame_buf < len then
                  frame_buf := Bytes.create len;
                `Ok
              with Out_of_memory -> `Oom
            with
            | `Oom -> frame_oom_err (drain_frame_id len 0 "")
            | `Ok ->
            match read_exact_into !frame_buf 0 len with
            | `Full -> process_payload !frame_buf len
            | _ ->
                (match other "truncated frame payload" with
                 | Error e -> `Err ("0", e)
                 | Ok () -> assert false)
          end
          else begin
            (* peek the id/op fields in the first chunk;
               only a [batch] frame spools, anything else
               reads whole exactly as before *)
            let chunk = min len (64 * 1024) in
            match
              try
                if Bytes.length !frame_buf < chunk then
                  frame_buf := Bytes.create chunk;
                `Ok
              with Out_of_memory -> `Oom
            with
            | `Oom -> frame_oom_err (drain_frame_id len 0 "")
            | `Ok ->
            match read_exact_into !frame_buf 0 chunk with
            | `Full -> (
                let id_len =
                  if chunk >= 4 then u32_at !frame_buf 0
                  else -1
                in
                let op_pos = 4 + id_len in
                let is_batch =
                  id_len >= 0
                  && id_len <= max_request_id_bytes
                  && op_pos + 9 <= chunk
                  && u32_at !frame_buf op_pos = 5
                  && Bytes.sub_string !frame_buf (op_pos + 4) 5
                     = "batch"
                in
                if not is_batch then begin
                  match
                    try
                      if Bytes.length !frame_buf < len then begin
                      let bigger = Bytes.create len in
                      Bytes.blit !frame_buf 0 bigger 0 chunk;
                      frame_buf := bigger
                      end;
                      `Ok
                    with Out_of_memory -> `Oom
                  with
                  | `Oom ->
                      frame_oom_err
                        (drain_frame_id len chunk
                           (try
                              Bytes.sub_string !frame_buf 0
                                (min chunk 260)
                            with _ -> ""))
                  | `Ok ->
                  match
                    read_exact_into !frame_buf chunk
                      (len - chunk)
                  with
                  | `Full -> process_payload !frame_buf len
                  | _ ->
                      (match other "truncated frame payload" with
                       | Error e -> `Err ("0", e)
                       | Ok () -> assert false)
                end
                else
                  match get_spool () with
                  | None -> (
                      (* no spool available: whole-frame
                         fallback, same semantics *)
                      match
                        try
                          if Bytes.length !frame_buf < len then begin
                          let bigger = Bytes.create len in
                          Bytes.blit !frame_buf 0 bigger 0 chunk;
                          frame_buf := bigger
                          end;
                          `Ok
                        with Out_of_memory -> `Oom
                      with
                      | `Oom ->
                          frame_oom_err
                            (drain_frame_id len chunk
                               (try
                                  Bytes.sub_string !frame_buf 0
                                    (min chunk 260)
                                with _ -> ""))
                      | `Ok ->
                      (match
                         read_exact_into !frame_buf chunk
                           (len - chunk)
                       with
                       | `Full -> process_payload !frame_buf len
                       | _ ->
                           (match
                              other "truncated frame payload"
                            with
                            | Error e -> `Err ("0", e)
                            | Ok () -> assert false)))
                  | Some sfd ->
                      let id =
                        Bytes.sub_string !frame_buf 4 id_len
                      in
                      let write_spool buf off n =
                        let rec go done_ =
                          if done_ < n then
                            go
                              (done_
                               + Unix.write sfd buf (off + done_)
                                   (n - done_))
                        in
                        go 0
                      in
                      write_spool !frame_buf 0 chunk;
                      let remaining = ref (len - chunk) in
                      let truncated = ref false in
                      while !remaining > 0 && not !truncated do
                        let want =
                          min !remaining (Bytes.length !frame_buf)
                        in
                        match
                          read_exact_into !frame_buf 0 want
                        with
                        | `Full ->
                            write_spool !frame_buf 0 want;
                            remaining := !remaining - want
                        | _ -> truncated := true
                      done;
                      if !truncated then
                        match other "truncated frame payload" with
                        | Error e -> `Err ("0", e)
                        | Ok () -> assert false
                      else
                        let src =
                          batch_source_of_spool sfd len
                        in
                        (try
                           match validate_source_fields src with
                           | Error e -> `Err (id, e)
                           | Ok () ->
                               run_batch id src (op_pos + 9)
                         with
                           (Out_of_memory | Stack_overflow)
                           as exn ->
                           ignore
                             (recover_after_memory_failure
                                srv (Some session));
                           (match
                              memory_failure_result exn
                                "batch"
                            with
                            | Error e -> `Err (id, e)
                            | Ok _ -> assert false)))
            | _ ->
                (match other "truncated frame payload" with
                 | Error e -> `Err ("0", e)
                 | Ok () -> assert false)
          end
    in
    match frame with
    | `Err (err_id, e) ->
        (try
           write_frame fd
             [ err_id; "err";
               D.error_kind_to_string e.kind;
               bounded_wire_message e.message ]
         with Out_of_memory | Stack_overflow -> ());
        (* Phase 312: half-close and drain briefly, as
           idle-close does -- closing with an undrained
           frame payload unread would RST and could
           discard the error frame before the client
           reads it. *)
        (try Unix.shutdown fd Unix.SHUTDOWN_SEND
         with Unix.Unix_error _ -> ());
        let deadline = D.monotonic_now () +. 0.5 in
        let rec drain () =
          if D.monotonic_now () < deadline then
            match Unix.select [ fd ] [] [] 0.1 with
            | [], _, _ -> ()
            | _ -> (
                match
                  Unix.read fd drain_buf 0
                    (Bytes.length drain_buf)
                with
                | 0 -> ()
                | _ -> drain ()
                | exception Unix.Unix_error _ -> ())
            | exception Unix.Unix_error _ -> ()
        in
        drain ()
    | `Eof -> ()
    | `Batch_done -> loop ()
    | `Fields fields -> (
        match fields with
        | id :: op :: args ->
            let reply, keep, shutdown =
              (* Phase 312: a memory failure anywhere in
                 dispatch (apply, commit, list streaming,
                 snapshot load, FTS delegation) is a
                 classified error frame for this id, not
                 a dead handler thread and a dropped
                 connection.  The daemon resyncs to the
                 acked state or poisons itself (see
                 [recover_after_memory_failure]); this
                 connection closes either way, freeing
                 its frame buffer, and the failed op
                 follows the unacked contract.  A list
                 reply that already streamed a partial
                 frame cannot be reframed: the error
                 frame follows the truncated frame and
                 the client sees the connection drop,
                 exactly the pass-2 divergence shape. *)
              try
              if String.length id > max_request_id_bytes then
                ( Some (other "request id over size bound"),
                  true, false )
              else if not !greeted then
                if op = "hello" then
                  match args with
                  | [ v ] when v = string_of_int proto_version ->
                      greeted := true;
                      (Some (Ok [ "duck-daemon/1"; "proto=1" ]), true, false)
                  | _ ->
                      ( Some
                          (err D.Unsupported_file
                             "unsupported protocol version (want 1)"),
                        true, false )
                else
                  ( Some
                      (err D.Unsupported_file
                         "hello required before other ops"),
                    true, false )
              else if op = "hello" then
                (Some (other "already greeted"), true, false)
              else if op = "close" && args = [] then
                (Some (Ok []), false, false)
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
                  (Some (Ok [ "shutting down" ]), false, true)
                else
                  ( Some
                      (other
                         "shutdown is only enabled for a daemon \
                          process (ococ duck serve), not an \
                          in-process server"),
                    true, false )
              else if
                op = "row_list_stream"
                || op = "row_list_qualified_stream"
                || op = "row_list" || op = "row_list_qualified"
              then
                (* phase 219: list replies stream straight
                   to the socket; a malformed shape falls
                   through to the ordinary dispatch error *)
                if dispatch_list srv session fd id op args then
                  (None, true, false)
                else
                  (Some (dispatch srv session op args), true, false)
              else if
                op = "batch" || op = "begin" || op = "commit"
                || op = "rollback" || op = "savepoint"
                || op = "rollback_to" || op = "release"
                || op = "idem" || op = "attach" || op = "detach"
                || op = "save_schema" || batchable op
              then (Some (dispatch srv session op args), true, false)
              else (Some (other ("unknown op: " ^ bounded_echo op)), true, false)
              with (Out_of_memory | Stack_overflow) as exn ->
                ignore
                  (recover_after_memory_failure srv
                     (Some session));
                ( Some
                    (memory_failure_result exn
                       ("op " ^ bounded_echo op)),
                  false, false )
            in
            (* [None] means a list reply was already
               written streamed (phase 219) *)
            let reply_id =
              if String.length id > max_request_id_bytes then "0"
              else id
            in
            (try
               match reply with
               | None -> ()
               | Some (Ok payload) ->
                   write_frame fd (reply_id :: "ok" :: payload)
               | Some (Error e) ->
                   write_frame fd
                     [ reply_id; "err";
                       D.error_kind_to_string e.kind;
                       bounded_wire_message e.message ]
             with (Out_of_memory | Stack_overflow) as exn ->
               (* Phase 312: reply encoding ran out of
                  memory before (encode precedes write)
                  any byte of this frame; answer with
                  the small classified error frame
                  instead and close.  For a write op the
                  outcome is the unacked contract. *)
               ignore
                 (recover_after_memory_failure srv
                    (Some session));
               (try
                  match
                    memory_failure_result exn "reply encode"
                  with
                  | Error e ->
                      write_frame fd
                        [ reply_id; "err";
                          D.error_kind_to_string e.kind;
                          bounded_wire_message e.message ]
                  | Ok _ -> ()
                with _ -> ());
               (* close: do not loop on a bloated heap *)
               raise Frame_timeout);
            if shutdown then begin
              ignore (D.unlink_stale_socket srv.socket_path);
              D.drop_attachments srv.db;
              (match srv.sealed with
               | Some session ->
                   Duck_sealed.cleanup_session session
               | None -> ());
              exit 0
            end
            else if keep then loop ()
        | _ ->
            (try
               write_frame fd
                 [ "0"; "err"; "other";
                   "malformed request frame" ]
             with Out_of_memory | Stack_overflow -> ());
            loop ())
  in
  (* A client that vanishes mid-frame or before its
     ack (EPIPE / ECONNRESET) drops only its own
     connection; the thread exits and serve reclaims
     the slot.  Phase 312: a memory failure escaping
     the per-op handling above (loop-head compaction,
     idle drain, session cleanup) likewise drops only
     this connection after a resync attempt, with a
     classified log line -- never an uncaught
     [Out_of_memory] killing the handler thread. *)
  (try
     Fun.protect
       ~finally:(fun () ->
         (match !spool_fd with
          | Some sfd ->
              (try Unix.close sfd with Unix.Unix_error _ -> ())
          | None -> ());
         session_cleanup srv session)
       loop
   with
   | Unix.Unix_error _ | End_of_file | Frame_timeout -> ()
   | (Out_of_memory | Stack_overflow) as exn ->
       ignore (recover_after_memory_failure srv None);
       (try
          prerr_endline
            ("duck daemon: "
             ^ (match exn with
                | Out_of_memory -> "out of memory"
                | _ -> "stack overflow")
             ^ "; connection dropped, daemon resynced or \
                poisoned")
        with _ -> ()))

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
   thread and slot, and only up to the phase-311
   connection bound (hello/frame completion and
   per-write send stall); it blocks neither accept
   nor other clients' ops.  Accept resource errors
   (EMFILE/ENFILE/ENOBUFS/ENOMEM) back off and retry
   instead of killing the daemon. *)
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
  else if
    (* phase 217 Windows path guard (socket headroom
       covers the derived .spawn.lock name) *)
    D.validate_write_path ~headroom:40 db_path <> Ok ()
  then
    match D.validate_write_path ~headroom:40 db_path with
    | Error _ as e -> e
    | Ok () -> assert false
  else if D.validate_write_path ~headroom:11 socket_path <> Ok ()
  then
    match D.validate_write_path ~headroom:11 socket_path with
    | Error _ as e -> e
    | Ok () -> assert false
  else begin
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  match acquire ~db_path ~busy_timeout_ms with
  | Error _ as e -> e
  | Ok lock_fd ->
      Fun.protect
        ~finally:(fun () -> release db_path lock_fd)
        (fun () ->
          (* Phase 197: decide sealed vs plaintext and
             verify factors before any socket exists;
             a factor failure is the unified
             not-a-database refusal.  A real daemon
             process then scrubs the key from its
             environment so spawned children do not
             inherit it. *)
          match Duck_sealed.config_of_env () with
          | Error _ as e -> e
          | Ok cfg -> (
          match
            Duck_sealed.open_session_with
              (Duck_sealed.factors_of_config cfg)
              ~read_only:false db_path
          with
          | Error _ as e -> e
          | Ok sealed ->
          if install_signal_handlers then begin
            Duck_sealed.scrub_env_key ();
            (* phase 309: reclaim plaintext work dirs of
               sealed daemons killed before cleanup,
               even when this daemon serves plaintext *)
            Duck_sealed.sweep_stale_tmp ()
          end;
          Fun.protect
            ~finally:(fun () ->
              match sealed with
              | Some session ->
                  Duck_sealed.cleanup_session session
              | None -> ())
            (fun () ->
          let srv =
            { db_path; socket_path;
              lock_fd = Some lock_fd;
              allow_shutdown = install_signal_handlers;
              sealed;
              mount_factors =
                (match sealed with
                 | Some session ->
                     Duck_sealed.factors_of_session session
                 | None -> Duck_sealed.factors_of_config cfg);
              db = D.open_db (); dirty = false;
              fts =
                Duck_fts.create_manager
                  (match sealed with
                   | Some session ->
                       Duck_sealed.session_work_path session
                   | None -> db_path);
              rw = rw_create (); txn_counter = 0;
              daemon_idle_s = daemon_idle_timeout_s ();
              conn_timeout_s = conn_timeout_s ();
              sealed_evict_mark = 0; compact_pending = false;
              gc_m = Mutex.create ();
              gc_c = Condition.create ();
              gc_queue = Queue.create (); gc_leader = false;
              stat_commits = 0; stat_gc_writes = 0;
              stat_gc_max_batch = 0; stat_checkpoints = 0;
              stat_gc_apply_ms = 0; stat_gc_commit_ms = 0;
              gc_last_batch = 0; gc_contended_until = 0.0;
              gc_checkpoint_running = false;
              stat_checkpoint_ms = 0; gc_evict_mark = 0;
              snap_m = Mutex.create (); snap_pool = [];
              mounts_m = Mutex.create (); mounts = [];
              fts_helper_m = Mutex.create ();
              fts_helper_fd = None; fts_helper_next_id = 1;
              fts_helper_prewarm_until = 0.0;
              fts_build_pending = None;
              fts_built_inprocess = [];
              fts_pending_refresh = [];
              fts_defer_refresh = false; poisoned = None }
          in
          srv.fts.Duck_fts.drop_doc_rows <- true;
          match reload srv with
          | Error _ as e -> e
          | Ok () -> (
              (* Phase 220: opening (sealed unseal stream,
                 journal replay) leaves transient buffers
                 in the major heap; return the pages once
                 before serving.  Daemon-sized heaps only,
                 as in [commit]. *)
              if (Gc.stat ()).Gc.heap_words < 4_194_304 then
                Gc.compact ();
              match D.unlink_stale_socket socket_path with
              | Error _ as e -> e
              | Ok () ->
              let listen_fd =
                Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0
              in
              Unix.set_close_on_exec listen_fd;
              Fun.protect
                ~finally:(fun () ->
                  Unix.close listen_fd;
                  ignore (D.unlink_stale_socket socket_path))
                (fun () ->
                  Unix.bind listen_fd (Unix.ADDR_UNIX socket_path);
                  (* phase 299: the socket is full database
                     access; bind leaves it at umask mode
                     (srwxr-xr-x under umask 022), so settle
                     it private before listening *)
                  (try Unix.chmod socket_path 0o600
                   with Unix.Unix_error _ -> ());
                  Unix.listen listen_fd 128;
                  (* Phase 190: a daemon process (CLI serve /
                     auto-spawned) unlinks its socket on
                     SIGTERM/SIGINT instead of leaving a stale
                     file the next client must race past.
                     Off by default so in-process test servers
                     never hijack the host process signals.
                     Phase 309: SIGHUP/SIGQUIT take the same
                     clean exit.  The daemon is spawned with
                     no setsid, so a terminal close HUPs it;
                     the default disposition killed it
                     leaving a stale socket and, for a sealed
                     db, the decrypted plaintext work file
                     in its private tmp dir indefinitely.
                     SIGQUIT additionally core-dumped (key and
                     plaintext in the image).  Mid-commit the
                     handler still races worker threads and
                     exits without acking the in-flight op;
                     acked writes are already fsynced, the
                     unacked op may or may not be present
                     after respawn, integrity holds (the
                     kill-9 ack contract). *)
                  if install_signal_handlers then begin
                    let on_signal _ =
                      ignore (D.unlink_stale_socket socket_path);
                      D.drop_attachments srv.db;
                      (match sealed with
                       | Some session ->
                           Duck_sealed.cleanup_session session
                       | None -> ());
                      exit 0
                    in
                    Sys.set_signal Sys.sigterm
                      (Sys.Signal_handle on_signal);
                    Sys.set_signal Sys.sigint
                      (Sys.Signal_handle on_signal);
                    Sys.set_signal Sys.sighup
                      (Sys.Signal_handle on_signal);
                    Sys.set_signal Sys.sigquit
                      (Sys.Signal_handle on_signal);
                    (* Phase 313: RLIMIT_CPU soft expiry
                       raises SIGXCPU (repeatedly, until
                       the hard limit SIGKILLs).  The
                       default disposition killed the
                       daemon like pre-309 HUP/QUIT --
                       stale socket, sealed plaintext
                       work file left in /dev/shm (probe:
                       kill -XCPU and a real 1s CPU limit
                       under hammering both rc=-24 with
                       both left behind).  Take the same
                       clean exit on the first SIGXCPU:
                       the limit is the operator's stop
                       order, and continuing only trades
                       it for an unclean hard-limit
                       SIGKILL.  An auto daemon respawns
                       on the next call with fresh CPU
                       accounting; the in-flight op
                       follows the unacked contract.
                       Embedded hosts keep their own
                       SIGXCPU disposition -- only a real
                       daemon process installs this. *)
                    Sys.set_signal Sys.sigxcpu
                      (Sys.Signal_handle on_signal)
                  end;
                  let cap = max 1 max_concurrent in
                  let accept_thread_failure_logged =
                    ref false
                  in
                  let m = Mutex.create () in
                  let c = Condition.create () in
                  let active = ref 0 in
                  let accepted = ref 0 in
                  (* Phase 229 idle exit: last accept or
                     disconnect; the process exits only
                     with no open connection and no
                     attached schema (attachments are
                     server state a respawn would lose,
                     so they pin the daemon, visibly in
                     docs; transactions pin their
                     connection in handle_client). *)
                  let last_activity =
                    ref (D.monotonic_now ())
                  in
                  let slot_freed () =
                    Mutex.lock m;
                    decr active;
                    last_activity := D.monotonic_now ();
                    Condition.broadcast c;
                    Mutex.unlock m
                  in
                  let idle_exit_due () =
                    match srv.daemon_idle_s with
                    | None -> false
                    | Some bound ->
                        !active = 0
                        && D.attached_databases srv.db = []
                        && D.monotonic_now ()
                           -. !last_activity >= bound
                  in
                  (* [`Ready] = accept may proceed (blocking
                     when idle exit is off; 0.25s poll when
                     on, so a disconnect can start the
                     exit clock); [`Idle_exit] = bound
                     elapsed with nothing pinning us. *)
                  let rec wait_accept () =
                    match srv.daemon_idle_s with
                    | None -> `Ready
                    | Some _ -> (
                        if idle_exit_due () then `Idle_exit
                        else
                          match
                            Unix.select [ listen_fd ] [] []
                              0.25
                          with
                          | [], _, _ -> wait_accept ()
                          | _ -> `Ready
                          | exception Unix.Unix_error _ ->
                              `Ready)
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
                      match wait_accept () with
                      | `Idle_exit -> Ok ()
                      | `Ready -> (
                      match Unix.accept ~cloexec:true listen_fd with
                      | exception
                          Unix.Unix_error (Unix.EINTR, _, _)
                      | exception
                          Unix.Unix_error
                            (Unix.ECONNABORTED, _, _) ->
                          accept_loop ()
                      | exception
                          Unix.Unix_error
                            ( ( Unix.EMFILE | Unix.ENFILE
                              | Unix.ENOBUFS | Unix.ENOMEM ),
                              _, _ ) ->
                          (* Phase 311: fd/memory pressure
                             at accept killed the daemon
                             outright (probe: RLIMIT_NOFILE
                             64 + 80 connections, daemon
                             exited rc=1 "Too many open
                             files", every established
                             client dropped).  Resource
                             exhaustion is transient here:
                             established connections keep
                             serving, new ones queue in the
                             backlog, and slots/fds free as
                             connections end or hit the
                             connection bound.  Back off
                             and retry; idle exit still
                             fires if nothing pins us. *)
                          Unix.sleepf 0.1;
                          if idle_exit_due () then Ok ()
                          else accept_loop ()
                      | exception Unix.Unix_error (e, _, _) ->
                          err D.Io_error
                            (Printf.sprintf
                               "daemon accept failed: %s"
                               (Unix.error_message e))
                      | client_fd, _ ->
                          Unix.set_close_on_exec client_fd;
                          Mutex.lock m;
                          incr accepted;
                          incr active;
                          last_activity :=
                            D.monotonic_now ();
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
                           | exception exn ->
                               (* Phase 313: handler-thread
                                  creation failure (task
                                  limit) drops this
                                  connection; the daemon
                                  stays up and established
                                  clients keep serving.
                                  Log the first failure only
                                  -- a connection flood at
                                  the cap must not fill the
                                  daemon log. *)
                               if not !accept_thread_failure_logged
                               then begin
                                 accept_thread_failure_logged :=
                                   true;
                                 Printf.eprintf
                                   "duck daemon: handler \
                                    thread creation failed \
                                    (%s); dropping \
                                    connection\n%!"
                                   (Printexc.to_string exn)
                               end;
                               (try Unix.close client_fd
                                with Unix.Unix_error _ -> ());
                               slot_freed ());
                          accept_loop ())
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
                  let result = accept_loop () in
                  (* phase 212: serving is over; sealed
                     mounts' work dirs go with the main
                     session cleanup in the protect above *)
                  D.drop_attachments srv.db;
                  result)))))
  end

(* ---- thin client (ococ side seed) ---- *)

type client = { fd : Unix.file_descr; mutable next_id : int }

let connect socket_path =
  let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  (* phase 278: clients spawn daemons/readers;
     the connection fd is not theirs to inherit *)
  Unix.set_close_on_exec fd;
  Unix.connect fd (Unix.ADDR_UNIX socket_path);
  { fd; next_id = 1 }

let kind_of_string = function
  | "corrupt" -> D.Corrupt_file
  | "incomplete-tail" -> D.Incomplete_tail
  | "lock-timeout" -> D.Lock_timeout
  | "io" -> D.Io_error
  | "unsupported" -> D.Unsupported_file
  | "out-of-memory" -> D.Out_of_memory_error
  | _ -> D.Other_error

(* Phase 229: before sending on a reused connection,
   an already-queued idle-close frame (or clean EOF)
   proves this request -- not yet sent -- was not
   processed, so the caller may retry it once on a
   fresh connection.  Sequential clients consume
   every reply, so unsolicited readable data here can
   only be idle-close/EOF. *)
let pending_idle_close client =
  match Unix.select [ client.fd ] [] [] 0.0 with
  | [], _, _ -> false
  | _ -> (
      match read_frame client.fd with
      | Ok None -> true
      | Ok (Some ("0" :: "idle-close" :: _)) -> true
      | _ -> false)
  | exception Unix.Unix_error _ -> false

let call_plain_body client op args =
  let id = string_of_int client.next_id in
  client.next_id <- client.next_id + 1;
  if pending_idle_close client then
    err D.Io_error idle_close_message
  else
  match
    (try Ok (write_frame client.fd (id :: op :: args))
     with Unix.Unix_error (e, _, _) ->
       if pending_idle_close client then
         err D.Io_error idle_close_message
       else
         err D.Io_error
           ("daemon connection lost: " ^ Unix.error_message e))
  with
  | Error _ as e -> e
  | Ok () -> (
  match read_frame client.fd with
  | Error _ as e -> e
  | Ok None -> err D.Io_error "daemon closed connection"
  | Ok (Some ("0" :: "idle-close" :: _)) ->
      err D.Io_error idle_close_message
  | Ok (Some (rid :: "ok" :: payload)) when rid = id -> Ok payload
  | Ok (Some (rid :: "err" :: kind :: message :: _)) when rid = id ->
      err (kind_of_string kind) message
  | Ok (Some _) -> other "malformed response frame")

(* Phase 219 streaming fold over [row_list_stream] /
   [row_list_qualified_stream]: rows are decoded chunk by
   chunk and folded, never retained whole.  An [err]
   terminator after chunks returns that classified error
   with [f] already applied to the prefix (sqlite
   mid-scan error shape).  A malformed frame mid-stream
   cannot be resynchronised, so it is [io] and the caller
   must drop the connection. *)
let call_stream_body client op args init f =
  let id = string_of_int client.next_id in
  client.next_id <- client.next_id + 1;
  if pending_idle_close client then
    err D.Io_error idle_close_message
  else
  match
    (try Ok (write_frame client.fd (id :: op :: args))
     with Unix.Unix_error (e, _, _) ->
       if pending_idle_close client then
         err D.Io_error idle_close_message
       else
         err D.Io_error
           ("daemon connection lost: " ^ Unix.error_message e))
  with
  | Error _ as e -> e
  | Ok () ->
  let malformed () =
    err D.Io_error
      "malformed row_list_stream reply (connection dropped)"
  in
  let rec loop acc seen ncols =
    match read_frame client.fd with
    | Error _ as e -> e
    | Ok None -> err D.Io_error "daemon closed connection"
    | Ok (Some ("0" :: "idle-close" :: _)) when seen = 0 ->
        err D.Io_error idle_close_message
    | Ok (Some (rid :: "chunk" :: n_s :: ncols_s :: cells))
      when rid = id -> (
        match (int_of_string_opt n_s, int_of_string_opt ncols_s) with
        | Some n, Some nc
          when n >= 0 && nc >= 0
               && List.length cells = n * nc
               && (ncols = 0 || nc = ncols || n = 0) ->
            let rec rows acc fields k =
              if k = 0 then Ok acc
              else
                let rec take m acc fields =
                  if m = 0 then (List.rev acc, fields)
                  else
                    match fields with
                    | [] -> (List.rev acc, [])
                    | x :: xs -> take (m - 1) (x :: acc) xs
                in
                let row_fields, rest = take nc [] fields in
                match cells_of_fields row_fields with
                | Ok row -> rows (f acc row) rest (k - 1)
                | Error _ as e -> e
            in
            (match rows acc cells n with
             | Ok acc -> loop acc (seen + n) (max ncols nc)
             | Error _ as e -> e)
        | _ -> malformed ())
    | Ok (Some (rid :: "ok" :: total_s :: _ncols_s :: _))
      when rid = id -> (
        match int_of_string_opt total_s with
        | Some total when total = seen -> Ok acc
        | _ -> malformed ())
    | Ok (Some (rid :: "err" :: kind :: message :: _))
      when rid = id ->
        err (kind_of_string kind) message
    | Ok (Some _) -> malformed ()
  in
  loop init 0 0

(* Phase 219: [row_list] / [row_list_qualified] ride the
   streaming transport and assemble the historical
   payload shape, so neither side materializes a giant
   frame (the caller still gets the whole list it asked
   for).  An old daemon's [unknown op] refusal is the
   negotiation signal to retry the plain op once; an
   error after chunks discards the assembled prefix and
   returns the error, preserving all-or-nothing. *)
(* Phase 312: client-side allocation failure (frame
   encode, reply decode, list assembly) is a
   classified [out-of-memory] result, not an uncaught
   exception in the host process.  The connection may
   be desynchronised (the request may have been sent,
   the reply partly read): callers must drop it --
   Duck_client drops its cached connection on this
   kind, and a write follows the unacked contract. *)
(* Phase 313: a daemon that exits mid-call (CPU
   limit clean exit, kill, crash) with the request
   still unread closes with RST, and the reply read
   raises [Unix_error ECONNRESET] raw -- the write
   side was classified, the read side was not
   (probe: hammering a 1s-CPU-limit daemon raised
   [Fatal error] in the client instead of a
   classified result).  Classify read-side transport
   failure as [io] here, the unacked-op contract
   applies to a write in flight. *)
let call_plain client op args =
  try call_plain_body client op args
  with
  | (Out_of_memory | Stack_overflow) as exn ->
      memory_failure_result exn ("client call " ^ op)
  | Unix.Unix_error (e, _, _) ->
      err D.Io_error
        ("daemon connection lost: " ^ Unix.error_message e)

let call_stream client op args init f =
  try call_stream_body client op args init f
  with
  | (Out_of_memory | Stack_overflow) as exn ->
      memory_failure_result exn ("client stream " ^ op)
  | Unix.Unix_error (e, _, _) ->
      err D.Io_error
        ("daemon connection lost: " ^ Unix.error_message e)

let call client op args =
  try
  let stream_op =
    match op with
    | "row_list" -> Some "row_list_stream"
    | "row_list_qualified" -> Some "row_list_qualified_stream"
    | _ -> None
  in
  match stream_op with
  | None -> call_plain client op args
  | Some stream_op -> (
      let assembled =
        call_stream client stream_op args (0, 0, [])
          (fun (n, _ncols, fields) row ->
            ( n + 1,
              List.length row,
              List.rev_append (List.map cell_to_field row)
                fields ))
      in
      match assembled with
      | Ok (n, ncols, fields_rev) ->
          Ok
            (string_of_int n
             :: string_of_int (if n = 0 then 0 else ncols)
             :: List.rev fields_rev)
      | Error e
        when e.D.message = "unknown op: " ^ stream_op ->
          call_plain client op args
      | Error _ as e -> e)
  with (Out_of_memory | Stack_overflow) as exn ->
    memory_failure_result exn ("client call " ^ op)

let close_client client = Unix.close client.fd

(* Phase 222 memory: the identify-checked connect and
   the explicit daemon-stop core live here, with the
   protocol, instead of in Duck_client.  Duck_cli's
   [stop] command was the standalone duck binary's
   only reference to Duck_client, and that one call
   pulled the whole thin-client module (and
   Duck_backend behind it) into duck -- about 889
   frame descriptors and 70 KiB of symbols for a
   command the daemon binary rarely runs.  The core
   below is the phase-191 stop verbatim (hello +
   identify must name exactly [duck_file], shutdown,
   bounded wait for the socket to vanish); the
   [before]/[after] hooks let Duck_client keep its
   cache/spawned bookkeeping around it, and the hook
   registry lets Duck_cli reach the client's wrapped
   version in a process that links Duck_client
   (embedded ococ, where the cache exists) while the
   standalone duck binary, which links no client,
   runs the core directly.  One semantics either
   way; the registry is set once at Duck_client
   module initialisation. *)

let canon_path path =
  let dir = Filename.dirname path in
  let base = Filename.basename path in
  match Unix.realpath dir with
  | real -> Filename.concat real base
  | exception Unix.Unix_error _ -> path

(* [Wrong_db] is kept apart from a plain connect
   failure: auto-start must refuse a live daemon
   serving another file, never spawn over it or kill
   it. *)
type connect_result =
  | Connected of client
  | Wrong_db of D.classified_error
  | Connect_failed of D.classified_error

let connect_tagged sock expected =
  let io_error msg =
    Connect_failed (D.classified D.Io_error msg)
  in
  try
    let client = connect sock in
    match call client "hello" [ "1" ] with
    | Error e ->
        (try close_client client with Unix.Unix_error _ -> ());
        Connect_failed e
    | Ok _ -> (
        match (expected, call client "identify" []) with
        | None, _ -> Connected client
        | Some want, Ok [ served ] ->
            if canon_path served = canon_path want then
              Connected client
            else begin
              (try close_client client
               with Unix.Unix_error _ -> ());
              Wrong_db
                (D.classified D.Other_error
                   (Printf.sprintf
                      "daemon at %s serves %s, expected %s; \
                       refusing (no embedded fallback)"
                      sock served want))
            end
        | Some _, Ok _ ->
            (try close_client client
             with Unix.Unix_error _ -> ());
            io_error
              ("daemon at " ^ sock
             ^ " gave malformed identify reply")
        | Some _, Error e ->
            (try close_client client
             with Unix.Unix_error _ -> ());
            Connect_failed e)
  with
  | Unix.Unix_error (e, _, _) ->
      io_error
        (Printf.sprintf
           "daemon at %s unreachable: %s (no embedded fallback)"
           sock (Unix.error_message e))

let stop_daemon_file_core ?(before = fun () -> ())
    ?(after = fun _sock -> ()) duck_file =
  let sock = duck_file ^ ".sock" in
  if D.validate_write_path ~headroom:40 duck_file <> Ok ()
  then
    match D.validate_write_path ~headroom:40 duck_file with
    | Error _ as e -> e
    | Ok () -> assert false
  else if String.length sock > 100 then
    Error
      (D.classified D.Other_error
         (Printf.sprintf
            "daemon socket path too long for a unix socket: %s"
            sock))
  else begin
    before ();
    match connect_tagged sock (Some duck_file) with
    | Wrong_db e -> Error e
    | Connect_failed e -> Error e
    | Connected client ->
        let reply = call client "shutdown" [] in
        (try close_client client with Unix.Unix_error _ -> ());
        after sock;
        let deadline = D.monotonic_now () +. 2.0 in
        let rec wait_gone () =
          if not (Sys.file_exists sock) then Ok ()
          else if D.monotonic_now () >= deadline then
            Error
              (D.classified D.Io_error
                 (Printf.sprintf
                    "daemon at %s did not stop within 2 s%s"
                    sock
                    (match reply with
                     | Ok _ -> ""
                     | Error e -> ": " ^ e.D.message)))
          else begin
            Unix.sleepf 0.01;
            wait_gone ()
          end
        in
        wait_gone ()
  end

let stop_daemon_hook :
    (string -> (unit, D.classified_error) result) option ref =
  ref None

let stop_daemon_file duck_file =
  match !stop_daemon_hook with
  | Some wrapped -> wrapped duck_file
  | None -> stop_daemon_file_core duck_file
