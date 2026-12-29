(* Shared duck backend state (duck-db branch, phases 3-4;
   default backend since phase 26).

   Duck is the default backend: with no [--db] parameter and no
   OPENCODE_KV_BACKEND, or with [--db duck] /
   OPENCODE_KV_BACKEND=duck, the kv, machine, account_state,
   permission, event_sequence, session_message, session_v2,
   project, workspace, project_directory, worktree, space,
   instruction_entry, instruction_state, session_inbox,
   instruction_blob, job, account, control_account, event,
   session_asset, artifact, automation, blob, blob_ref,
   blob_v2, blob_ref_v2, codemode_repl_blob,
   codemode_repl_blob_ref, codemode_repl_session,
   session_part, credential and env_secret tables (all 33
   schema tables since phase 19) run on Duck_db instead of
   sqlite.  Phase 175 deleted the sqlite fallback: [--db
   sqlite] is refused by [extract_db_arg] and
   OPENCODE_KV_BACKEND=sqlite by [env_error], both with
   guidance to duck.  Phase 176 deleted the dead sqlite
   else branches behind the old always-true [enabled]
   dispatch, the [Sqlite] constructor and [enabled]
   itself: duck is the only backend value left.  An
   explicit [--db duck] wins over the
   environment.  On the first duck start
   beside an existing opencode.db, its rows are imported
   one-way read-only (phase 19, Sqlite_store.maybe_import_legacy)
   and the sqlite file is thereafter only a legacy source:
   stock import, v1/opencode-next.db migration sources, all
   opened read-only under duck.  The duck file is our own
   format, not readable by sqlite (same-library inter-read is
   a known unmet gate; see docs/DUCK-DB.md phase 26).

   One state per duck file, shared by every table wired to it in
   this process: every wired table must share one in-memory db
   or they would clobber each other's rows on save.  Phase 7:
   Duck_db.save appends journaled ops to the DUCKDB2 log instead
   of rewriting the whole file, and reload under the lock is
   skipped when the file's (inode, size, mtime) is unchanged
   since this state last loaded/saved it, so a one-row append
   on a full table no longer pays a full serialize or parse.  The file defaults to
   [<db path>.duck] next to opencode.db (OPENCODE_KV_DUCK_PATH
   overrides); a [:memory:] store gets an in-memory duck db.
   Mutations persist by atomic whole-file save.  A corrupt
   existing duck file is never silently emptied or overwritten:
   the state is marked broken, reads miss, writes are dropped,
   and the reason goes to stderr once.  File-backed operations
   hold an advisory lock on [<file>.lock] and reload the file
   under it, so read-modify-write (Leader_lease claim above all)
   stays atomic across duck processes (not across a sqlite
   process and a duck process: they hold different stores).
   Phase 36 (multi-process semantics, measured): the lock is
   held per operation, not for the process lifetime, so a
   resident daemon and cold CLI processes on one file
   serialise operation by operation -- a contender blocks in
   lockf (no timeout, like sqlite busy_timeout without a
   cap) and then reloads, so it reads the other process's
   committed rows, never a stale snapshot and never a torn
   one; a holder killed mid-operation releases the lock via
   the OS and the next operation proceeds on the last
   committed state.  The initial load also runs under the
   lock (before phase 36 it raced a concurrent append: a
   torn-tail load followed by a post-commit stat could pin
   known_stat to the new file while holding old rows,
   serving stale reads until the next change).  If the lock
   itself cannot be taken (open/lockf error), the operation
   is refused -- reads miss, writes drop, reason on stderr
   -- instead of running unlocked.  Phase 37: the wait is
   configurable via OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS
   (positive integer milliseconds; unset, empty, invalid
   or non-positive keeps the phase-36 default of waiting
   indefinitely).  With a timeout set, a holder that stays
   alive but stuck no longer blocks contenders forever:
   after the deadline the operation is refused with the
   same read-miss / write-drop / stderr semantics, and
   the next operation after the holder releases proceeds
   normally (the timeout bricks nothing).  The initial
   load follows the same deadline; on timeout it falls
   back to an unlocked load with known_stat unset, so
   reads may serve the last committed state while every
   locked operation still refuses until the lock frees.
   Phase 71: open/save/lock failures are discriminable
   without matching message text.  [state.broken] keeps
   its historical string form; [broken_error state]
   returns the same failure as a [Duck_db.classified_error]
   (corrupt / lock-timeout / io / unsupported / other)
   while the state is broken, and [last_error state]
   keeps the most recent classified open/save/lock
   failure after [broken] clears (e.g. a lock timeout
   that refused one operation, or the initial-load lock
   fallback below).  A torn journal tail is not a
   failure (phase 42): it loads, drops, and is reported
   by [Duck_db.tail_status state.duck].
   Direct Duck_db users
   bypassing this module get none of this: concurrent
   Duck_db.save from two processes on one file is still
   unsupported (last writer wins, updates are lost), but
   since phase 82 it cannot corrupt the file: snapshot
   temps are unique per writer, and a journal append
   re-verifies inode/size on the opened fd and takes a
   non-blocking lock on the data file, refusing with the
   journal retained instead of writing into a replaced
   snapshot or interleaving frames. *)

(* Phase 199: the backend-selection mechanism is gone
   (no backend type, no set_backend/override).  Its one
   live semantic -- an explicit [--db duck] beats
   OPENCODE_KV_BACKEND=sqlite in [env_error] -- is this
   narrow flag: [extract_db_arg] reports it, Cli records
   it via [note_explicit_duck], [env_error] reads it.
   Duck is not selectable; it is the only backend. *)
let explicit_duck = ref false

let note_explicit_duck explicit = explicit_duck := explicit

(* Extract the global startup parameter [--db duck|sqlite] (also
   [--db=duck]) from [args], stopping at [--].  Returns the
   remaining args and whether [--db duck] was given explicitly
   (phase 199: a bool, not a backend value); the last
   occurrence wins.  Cli.run applies this before dispatch, so
   [--db duck serve] and [serve --db duck] both work. *)
let removed_sqlite_guidance =
  "the sqlite backend was removed; use duck (the default, \
   --db duck): a stock opencode.db is imported read-only \
   on first duck start"

let extract_db_arg args =
  let rec loop acc explicit = function
    | [] -> Ok (List.rev acc, explicit)
    | "--" :: rest -> Ok (List.rev acc @ ("--" :: rest), explicit)
    | "--db" :: value :: rest -> (
        match value with
        | "duck" -> loop acc true rest
        | "sqlite" ->
            Error
              ("Invalid value for flag --db: \"sqlite\": "
               ^ removed_sqlite_guidance)
        | _ ->
            Error
              (Printf.sprintf
                 "Invalid value for flag --db: %S. Expected: duck"
                 value))
    | [ "--db" ] -> Error "Missing value for flag --db. Expected: duck"
    | arg :: rest
      when String.length arg > 5 && String.sub arg 0 5 = "--db=" -> (
        match String.sub arg 5 (String.length arg - 5) with
        | "duck" -> loop acc true rest
        | "sqlite" ->
            Error
              ("Invalid value for flag --db: \"sqlite\": "
               ^ removed_sqlite_guidance)
        | value ->
            Error
              (Printf.sprintf
                 "Invalid value for flag --db: %S. Expected: duck"
                 value))
    | arg :: rest -> loop (arg :: acc) explicit rest
  in
  loop [] false args

(* Phase 175/176: duck is the only backend.
   OPENCODE_KV_BACKEND=sqlite selects no sqlite path; it
   is refused at startup by [env_error] below (an explicit
   [--db duck] override wins over the environment, as
   before). *)
let env_error () =
  if !explicit_duck then None
  else (
      match Duck_db.env_keyword "OPENCODE_KV_BACKEND" with
      | Some "sqlite" ->
          Some
            ("OPENCODE_KV_BACKEND=sqlite: "
             ^ removed_sqlite_guidance
             ^ "; unset it or set OPENCODE_KV_BACKEND=duck")
      | Some ("" | "duck") | None -> None
      | Some other ->
          Some
            (Printf.sprintf
               "OPENCODE_KV_BACKEND=%s: unknown backend;                 duck is the only backend, unset it or set                 OPENCODE_KV_BACKEND=duck"
               other))

type state = {
  mutable duck : Duck_db.db;
  file : string option;
  mutex : Mutex.t;
  mutable broken : string option;
  (* phase 71: classified form of [broken], kept in sync
     at every assignment below; [last_classified_error]
     is the most recent classified open/save/lock
     failure even after [broken] clears *)
  mutable broken_classified : Duck_db.classified_error option;
  mutable last_classified_error : Duck_db.classified_error option;
  mutable known_stat : (int * int * float) option;
  (* phase 171: [with_duck] is recursive for the owning
     thread, so a transaction can hold the state (and the
     file lock) across nested backend operations instead
     of deadlocking on its own mutex; [txn_depth] > 0
     defers [persist] to the transaction commit *)
  mutable lock_owner : int option;
  mutable lock_depth : int;
  mutable txn_depth : int;
  mutable txn_dirty : bool;
}

let broken_error state = state.broken_classified

let last_error state = state.last_classified_error

let stat_key path =
  match try Some (Unix.stat path) with Unix.Unix_error _ -> None with
  | Some st -> Some (st.Unix.st_ino, st.Unix.st_size, st.Unix.st_mtime)
  | None -> None

let init_tables duck =
  let ( let* ) = Result.bind in
  let* () = Duck_db.kv_init duck in
  let* () = Duck_domain.machine_init duck in
  let* () = Duck_domain.account_state_init duck in
  let* () = Duck_domain.permission_init duck in
  let* () = Duck_db.event_sequence_init duck in
  let* () = Duck_domain.session_message_init duck in
  let* () = Duck_domain.session_v2_init duck in
  let* () = Duck_domain.project_init duck in
  let* () = Duck_domain.workspace_init duck in
  let* () = Duck_domain.project_directory_init duck in
  let* () = Duck_domain.worktree_init duck in
  let* () = Duck_domain.space_init duck in
  let* () = Duck_domain.instruction_entry_init duck in
  let* () = Duck_domain.instruction_state_init duck in
  let* () = Duck_domain.session_inbox_init duck in
  let* () = Duck_domain.instruction_blob_init duck in
  let* () = Duck_domain.job_init duck in
  let* () = Duck_domain.account_init duck in
  let* () = Duck_domain.control_account_init duck in
  let* () = Duck_domain.event_init duck in
  let* () = Duck_domain.session_asset_init duck in
  let* () = Duck_domain.artifact_init duck in
  let* () = Duck_domain.automation_init duck in
  let* () = Duck_domain.blob_init duck in
  let* () = Duck_domain.blob_ref_init duck in
  let* () = Duck_domain.blob_v2_init duck in
  let* () = Duck_domain.blob_ref_v2_init duck in
  let* () = Duck_domain.codemode_repl_blob_init duck in
  let* () = Duck_domain.codemode_repl_blob_ref_init duck in
  let* () = Duck_domain.codemode_repl_session_init duck in
  let* () = Duck_domain.session_part_init duck in
  let* () = Duck_domain.credential_init duck in
  let* () = Duck_domain.env_secret_init duck in
  (* phase 42: declare the domain key indexes so typed
     getters/list-by-key probe persisted segments instead
     of materializing whole tables; duplicate declaration
     on reload is a no-op *)
  let* () = Duck_db.init_domain_indexes duck in
  Ok duck

(* Path-based (phase 6): this module must not reference
   Sqlite_store, because Sqlite_store itself now dispatches
   session_message here and a cycle would not compile.  Callers
   pass the store path plus a per-store identity token (for
   [:memory:] isolation). *)
let file_of db_path =
  match Sys.getenv_opt "OPENCODE_KV_DUCK_PATH" with
  | Some path when path <> "" -> Some path
  | _ ->
      if db_path = ":memory:" || db_path = "" then None
      else Some (db_path ^ ".duck")

(* Phase 37 lock wait bound: positive integer milliseconds
   from OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS, [None] (wait
   indefinitely, the phase-36 default) when unset, empty,
   invalid or non-positive.  Read per operation so a
   process can be reconfigured without a restart. *)
let lock_timeout_ms () =
  Duck_db.env_ms_capped "OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS"
    ~cap:3_600_000

(* Take the advisory lock on [fd], honouring the timeout:
   F_TLOCK retry with a short sleep until the deadline,
   then [Error] with the reason.  Without a timeout this
   is the phase-36 blocking F_LOCK. *)
let take_lock lock_path fd =
  match lock_timeout_ms () with
  | None -> (
      try
        Unix.lockf fd Unix.F_LOCK 0;
        Ok ()
      with Unix.Unix_error (e, _, _) ->
        Error
          (Duck_db.classified Duck_db.Io_error
             (Printf.sprintf "lock %s failed: %s" lock_path
                (Unix.error_message e))))
  | Some timeout_ms ->
      let deadline =
        Duck_db.monotonic_now () +. (float_of_int timeout_ms /. 1000.0)
      in
      let rec attempt () =
        match
          try
            Unix.lockf fd Unix.F_TLOCK 0;
            Ok ()
          with Unix.Unix_error (e, _, _) -> Error e
        with
        | Ok () -> Ok ()
        | Error (Unix.EAGAIN | Unix.EACCES) ->
            let remaining = deadline -. Duck_db.monotonic_now () in
            if remaining <= 0.0 then
              Error
                (Duck_db.classified Duck_db.Lock_timeout
                   (Printf.sprintf
                      "lock %s timed out after %d ms                     (OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS)"
                      lock_path timeout_ms))
            else begin
              ignore
                (Unix.select [] [] [] (min 0.005 remaining));
              attempt ()
            end
        | Error e ->
            Error
              (Duck_db.classified Duck_db.Io_error
                 (Printf.sprintf "lock %s failed: %s" lock_path
                    (Unix.error_message e)))
      in
      attempt ()

(* Hold the advisory lock on [<path>.lock] for [f]; [Error]
   with the reason if the lock file cannot be opened, lockf
   fails, or the configured timeout expires (a contender
   within the deadline is not an error: it waits, then
   reloads under the lock). *)
let with_file_lock path f =
  let lock_path = path ^ ".lock" in
  (* Phase 302: if the lock file is deleted/replaced
     between open and lockf (or while waiting on
     F_LOCK), the acquired lock sits on an unlinked
     inode and another process can lock the fresh
     path inode concurrently.  Verify the path still
     names the held inode after taking the lock and
     retry against the current path on mismatch
     (bounded; a contender on the real inode then
     queues/times out as before).  Deletion during
     [f] itself remains backstopped by [stale_base]
     on the data file. *)
  let rec attempt retries_left =
  match
    try
      let fd =
        Unix.openfile lock_path
          [ Unix.O_CLOEXEC; Unix.O_CREAT; Unix.O_RDWR ] 0o600
      in
      (* phase 298: lockf on a FIFO/device lock name
         fails unclassified-as-busy; name it instead *)
      match (Unix.fstat fd).Unix.st_kind with
      | Unix.S_REG -> Ok fd
      | kind ->
          Unix.close fd;
          Error (Duck_db.not_regular_error lock_path kind)
    with Unix.Unix_error (e, _, _) ->
      Error
        (Duck_db.classified Duck_db.Io_error
           (Printf.sprintf "lock %s failed: %s" lock_path
              (Unix.error_message e)))
  with
  | Error e -> Error e
  | Ok fd ->
      Fun.protect
        ~finally:(fun () ->
          (try Unix.lockf fd Unix.F_ULOCK 0 with Unix.Unix_error _ -> ());
          Unix.close fd)
        (fun () ->
          match take_lock lock_path fd with
          | Error e -> Error e
          | Ok () ->
              let path_names_held =
                match Unix.stat lock_path with
                | st ->
                    let held = Unix.fstat fd in
                    st.Unix.st_ino = held.Unix.st_ino
                    && st.Unix.st_dev = held.Unix.st_dev
                | exception Unix.Unix_error _ -> false
              in
              if path_names_held then Ok (f ())
              else if retries_left > 0 then attempt (retries_left - 1)
              else
                Error
                  (Duck_db.classified Duck_db.Io_error
                     (Printf.sprintf
                        "lock %s replaced under us repeatedly"
                        lock_path)))
  in
  attempt 100

(* Phase 71: init_tables failures are in-memory schema
   setup on an already-loaded db -- [Other_error], never
   guessed corrupt/io from the message. *)
let init_classified duck =
  match init_tables duck with
  | Ok duck -> Ok duck
  | Error msg -> Error (Duck_db.classified Duck_db.Other_error msg)

let load_and_init path =
  Result.bind (Duck_db.open_file_classified path) init_classified

let make_state label file =
  (* Phase 36: the initial load runs under the advisory
     lock, so known_stat always describes the bytes actually
     loaded.  If the lock cannot be taken the load still
     runs (reads may serve), but known_stat stays [None] so
     the first locked operation reloads.  Phase 71: that
     lock failure is kept in [last_classified_error] (kind
     [Lock_timeout] or [Io_error]) even though the state
     itself is not broken. *)
  let loaded, known_stat, lock_error =
    match file with
    | None -> (init_classified (Duck_db.open_db ()), None, None)
    | Some path -> (
        let load () = (load_and_init path, stat_key path) in
        match with_file_lock path load with
        | Ok (result, stat) -> (result, stat, None)
        | Error e -> (load_and_init path, None, Some e))
  in
  match loaded with
  | Ok duck ->
      {
        duck;
        file;
        mutex = Mutex.create ();
        broken = None;
        broken_classified = None;
        last_classified_error = lock_error;
        known_stat;
        lock_owner = None;
        lock_depth = 0;
        txn_depth = 0;
        txn_dirty = false;
      }
  | Error e ->
      Printf.eprintf
        "%s duck backend: %s; reads will miss and writes are \
         dropped (file left untouched)\n\
         %!"
        label e.Duck_db.message;
      {
        duck = Duck_db.open_db ();
        file;
        mutex = Mutex.create ();
        broken = Some e.Duck_db.message;
        broken_classified = Some e;
        last_classified_error = Some e;
        known_stat = None;
        lock_owner = None;
        lock_depth = 0;
        txn_depth = 0;
        txn_dirty = false;
      }

(* One state per duck file (shared by every store and table on
   that file in this process); [:memory:] stores each get their
   own. *)
let file_states : (string * state) list ref = ref []
let memory_states : (unit ref * state) list ref = ref []
let states_mutex = Mutex.create ()

let state_of label db_path token =
  Mutex.lock states_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock states_mutex)
    (fun () ->
      match file_of db_path with
      | Some path -> (
          match List.assoc_opt path !file_states with
          | Some state -> state
          | None ->
              let state = make_state label (Some path) in
              file_states := (path, state) :: !file_states;
              state)
      | None -> (
          match
            List.find_opt (fun (tok, _) -> tok == token) !memory_states
          with
          | Some (_, state) -> state
          | None ->
              let state = make_state label None in
              memory_states := (token, state) :: !memory_states;
              state))

let persist label state =
  if state.txn_depth > 0 then
    (* phase 171: inside a transaction nothing reaches
       disk until commit (the phase-166 savepoint would
       refuse the save anyway); remember a write landed
       so commit persists exactly once *)
    state.txn_dirty <- true
  else
  match (state.file, state.broken) with
  | Some path, None -> (
      match Duck_db.save_classified state.duck path with
      | Ok () ->
          state.known_stat <- stat_key path;
          state.last_classified_error <- None
      | Error e ->
          state.last_classified_error <- Some e;
          Printf.eprintf "%s duck backend: persist failed: %s\n%!"
            label e.Duck_db.message)
  | _ -> ()

let reload label state =
  match state.file with
  | Some path when state.broken = None
                   && stat_key path <> state.known_stat -> (
      match load_and_init path with
      | Ok duck ->
          state.duck <- duck;
          state.known_stat <- stat_key path;
          state.last_classified_error <- None
      | Error e ->
          Printf.eprintf
            "%s duck backend: %s; reads will miss and writes are \
             dropped (file left untouched)\n\
             %!"
            label e.Duck_db.message;
          state.broken <- Some e.Duck_db.message;
          state.broken_classified <- Some e;
          state.last_classified_error <- Some e)
  | _ -> ()

(* File-backed: hold the advisory lock and reload under it, so a
   read-modify-write is atomic across duck processes and never
   clobbers another process's committed rows with a stale
   whole-file save. *)
let with_duck label db_path token f =
  let state = state_of label db_path token in
  let me = Thread.id (Thread.self ()) in
  if state.lock_owner = Some me then begin
    (* phase 171 re-entry: the outer call already holds
       the state mutex and, file-backed, the advisory
       lock with a fresh reload; re-taking either would
       deadlock (mutex) or block on our own lockf *)
    state.lock_depth <- state.lock_depth + 1;
    Fun.protect
      ~finally:(fun () -> state.lock_depth <- state.lock_depth - 1)
      (fun () -> f state)
  end
  else begin
  Mutex.lock state.mutex;
  state.lock_owner <- Some me;
  state.lock_depth <- 1;
  Fun.protect
    ~finally:(fun () ->
      state.lock_owner <- None;
      state.lock_depth <- 0;
      Mutex.unlock state.mutex)
    (fun () ->
      match state.file with
      | None -> f state
      | Some path -> (
          match
            with_file_lock path (fun () ->
                reload label state;
                f state)
          with
          | Ok result -> result
          | Error e ->
              (* Phase 36: refuse rather than run unlocked --
                 a read-modify-write without the lock can
                 clobber another process's committed rows.
                 The state is marked broken for this call
                 only (callers' broken checks turn it into
                 read-miss / write-drop; persist also checks),
                 so a transient lock failure does not brick
                 the process. *)
              Printf.eprintf
                "%s duck backend: %s; operation refused\n%!" label
                e.Duck_db.message;
              state.last_classified_error <- Some e;
              let saved_broken = state.broken in
              let saved_classified = state.broken_classified in
              if saved_broken = None then begin
                state.broken <- Some e.Duck_db.message;
                state.broken_classified <- Some e
              end;
              Fun.protect
                ~finally:(fun () ->
                  state.broken <- saved_broken;
                  state.broken_classified <- saved_classified)
                (fun () -> f state)))
  end

(* Phase 171: db.transaction on the duck backend.
   The whole callback runs inside one [with_duck], so
   the state mutex and the advisory file lock are held
   across it and nested backend operations re-enter
   (above) instead of reloading or re-locking: no other
   thread or duck process interleaves, exactly the
   isolation BEGIN IMMEDIATE gave the sqlite path.
   Atomicity is the phase-166 savepoint: writes inside
   [f] persist deferred ([persist] only marks dirty),
   commit releases the savepoint and persists once,
   an exception rolls back to the savepoint and
   re-raises with nothing written to disk.  A nested
   transaction joins the open one, mirroring
   Sqlite_store.transaction: an inner exception caught
   by the outer callback does not roll the inner
   writes back, an uncaught one rolls everything back.
   Callback contract: backend operations on this same
   duck file only; a callback that blocks waiting for
   another thread or process needing this file
   deadlocks, as with any lock held across a callback. *)
let transaction_savepoint = "__duck_backend_transaction__"

let transaction label db_path token f =
  with_duck label db_path token (fun state ->
      if state.txn_depth > 0 then Ok (f ())
      else
        match
          Duck_db.savepoint_classified state.duck
            transaction_savepoint
        with
        | Error _ as e -> e
        | Ok () -> (
            state.txn_depth <- 1;
            state.txn_dirty <- false;
            match f () with
            | result ->
                let released =
                  Duck_db.release_classified state.duck
                    transaction_savepoint
                in
                let dirty = state.txn_dirty in
                state.txn_depth <- 0;
                state.txn_dirty <- false;
                (match released with
                 | Ok () ->
                     if dirty then persist label state;
                     Ok result
                 | Error _ as e -> e)
            | exception exn ->
                ignore
                  (Duck_db.rollback_to_classified state.duck
                     transaction_savepoint);
                ignore
                  (Duck_db.release_classified state.duck
                     transaction_savepoint);
                state.txn_depth <- 0;
                state.txn_dirty <- false;
                raise exn))
