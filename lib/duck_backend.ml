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
   sqlite.  [--db sqlite] (or OPENCODE_KV_BACKEND=sqlite)
   forces the sqlite path exactly as before; an explicit
   [--db] wins over the environment.  On the first duck start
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
   process and a duck process: they hold different stores). *)

type backend = Sqlite | Duck

let backend_override : backend option ref = ref None

let set_backend backend = backend_override := backend

let override () = !backend_override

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

(* Phase 26: duck is the default.  An explicit [--db] (the
   override) wins; otherwise OPENCODE_KV_BACKEND=sqlite forces
   the legacy sqlite path and anything else (unset, "duck", or
   an unrecognised value) takes duck. *)
let enabled () =
  match !backend_override with
  | Some Duck -> true
  | Some Sqlite -> false
  | None -> (
      match Sys.getenv_opt "OPENCODE_KV_BACKEND" with
      | Some "sqlite" -> false
      | _ -> true)

type state = {
  mutable duck : Duck_db.db;
  file : string option;
  mutex : Mutex.t;
  mutable broken : string option;
  mutable known_stat : (int * int * float) option;
}

let stat_key path =
  match try Some (Unix.stat path) with Unix.Unix_error _ -> None with
  | Some st -> Some (st.Unix.st_ino, st.Unix.st_size, st.Unix.st_mtime)
  | None -> None

let init_tables duck =
  let ( let* ) = Result.bind in
  let* () = Duck_db.kv_init duck in
  let* () = Duck_db.machine_init duck in
  let* () = Duck_db.account_state_init duck in
  let* () = Duck_db.permission_init duck in
  let* () = Duck_db.event_sequence_init duck in
  let* () = Duck_db.session_message_init duck in
  let* () = Duck_db.session_v2_init duck in
  let* () = Duck_db.project_init duck in
  let* () = Duck_db.workspace_init duck in
  let* () = Duck_db.project_directory_init duck in
  let* () = Duck_db.worktree_init duck in
  let* () = Duck_db.space_init duck in
  let* () = Duck_db.instruction_entry_init duck in
  let* () = Duck_db.instruction_state_init duck in
  let* () = Duck_db.session_inbox_init duck in
  let* () = Duck_db.instruction_blob_init duck in
  let* () = Duck_db.job_init duck in
  let* () = Duck_db.account_init duck in
  let* () = Duck_db.control_account_init duck in
  let* () = Duck_db.event_init duck in
  let* () = Duck_db.session_asset_init duck in
  let* () = Duck_db.artifact_init duck in
  let* () = Duck_db.automation_init duck in
  let* () = Duck_db.blob_init duck in
  let* () = Duck_db.blob_ref_init duck in
  let* () = Duck_db.blob_v2_init duck in
  let* () = Duck_db.blob_ref_v2_init duck in
  let* () = Duck_db.codemode_repl_blob_init duck in
  let* () = Duck_db.codemode_repl_blob_ref_init duck in
  let* () = Duck_db.codemode_repl_session_init duck in
  let* () = Duck_db.session_part_init duck in
  let* () = Duck_db.credential_init duck in
  let* () = Duck_db.env_secret_init duck in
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

let make_state label file =
  let loaded =
    match file with
    | None -> init_tables (Duck_db.open_db ())
    | Some path -> Result.bind (Duck_db.open_file path) init_tables
  in
  match loaded with
  | Ok duck ->
      { duck; file; mutex = Mutex.create (); broken = None;
        known_stat =
          (match file with Some path -> stat_key path | None -> None) }
  | Error msg ->
      Printf.eprintf
        "%s duck backend: %s; reads will miss and writes are \
         dropped (file left untouched)\n\
         %!"
        label msg;
      {
        duck = Duck_db.open_db ();
        file;
        mutex = Mutex.create ();
        broken = Some msg;
        known_stat = None;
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
  match (state.file, state.broken) with
  | Some path, None -> (
      match Duck_db.save state.duck path with
      | Ok () -> state.known_stat <- stat_key path
      | Error msg ->
          Printf.eprintf "%s duck backend: persist failed: %s\n%!" label
            msg)
  | _ -> ()

let reload label state =
  match state.file with
  | Some path when state.broken = None
                   && stat_key path <> state.known_stat -> (
      match Result.bind (Duck_db.open_file path) init_tables with
      | Ok duck ->
          state.duck <- duck;
          state.known_stat <- stat_key path
      | Error msg ->
          Printf.eprintf
            "%s duck backend: %s; reads will miss and writes are \
             dropped (file left untouched)\n\
             %!"
            label msg;
          state.broken <- Some msg)
  | _ -> ()

(* File-backed: hold the advisory lock and reload under it, so a
   read-modify-write is atomic across duck processes and never
   clobbers another process's committed rows with a stale
   whole-file save. *)
let with_duck label db_path token f =
  let state = state_of label db_path token in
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
              Ok (Unix.openfile lock_path [ Unix.O_CREAT; Unix.O_RDWR ] 0o600)
            with Unix.Unix_error (e, _, _) -> Error e
          with
          | Error e ->
              Printf.eprintf "%s duck backend: lock %s failed: %s\n%!"
                label lock_path (Unix.error_message e);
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
                       "%s duck backend: lockf %s failed: %s\n%!" label
                       lock_path (Unix.error_message e));
                  reload label state;
                  f state)))
