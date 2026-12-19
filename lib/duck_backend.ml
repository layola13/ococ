(* Shared duck backend state (duck-db branch, phases 3-4).

   Opt-in trial backend (API-level experiment, not a merge-ready
   replacement): with the startup parameter [--db duck] (or
   OPENCODE_KV_BACKEND=duck), the kv, machine, account_state, permission and
   event_sequence tables run on Duck_db instead of sqlite; [--db sqlite] forces
   the sqlite path and without either the sqlite path is taken
   exactly as before.  Every other table stays in opencode.db and
   the duck file is our own format, not readable by sqlite
   (same-library inter-read is a known unmet gate; see
   docs/DUCK-DB.md).

   One state per duck file, shared by every table wired to it in
   this process: Duck_db.save rewrites the whole file, so every wired table must share one in-memory db or they
   would clobber each other's rows on save.  The file defaults to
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

let enabled () =
  match !backend_override with
  | Some Duck -> true
  | Some Sqlite -> false
  | None -> (
      match Sys.getenv_opt "OPENCODE_KV_BACKEND" with
      | Some "duck" -> true
      | _ -> false)

type state = {
  mutable duck : Duck_db.db;
  file : string option;
  mutex : Mutex.t;
  mutable broken : string option;
}

let init_tables duck =
  Result.bind (Duck_db.kv_init duck) (fun () ->
      Result.bind (Duck_db.machine_init duck) (fun () ->
          Result.bind (Duck_db.account_state_init duck) (fun () ->
              Result.bind (Duck_db.permission_init duck) (fun () ->
                  Result.map (fun () -> duck)
                    (Duck_db.event_sequence_init duck)))))

let file_of db =
  match Sys.getenv_opt "OPENCODE_KV_DUCK_PATH" with
  | Some path when path <> "" -> Some path
  | _ ->
      if db.Sqlite_store.path = ":memory:" || db.Sqlite_store.path = ""
      then None
      else Some (db.Sqlite_store.path ^ ".duck")

let make_state label file =
  let loaded =
    match file with
    | None -> init_tables (Duck_db.open_db ())
    | Some path -> Result.bind (Duck_db.open_file path) init_tables
  in
  match loaded with
  | Ok duck -> { duck; file; mutex = Mutex.create (); broken = None }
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
      }

(* One state per duck file (shared by every store and table on
   that file in this process); [:memory:] stores each get their
   own. *)
let file_states : (string * state) list ref = ref []
let memory_states : (Sqlite_store.t * state) list ref = ref []
let states_mutex = Mutex.create ()

let state_of label db =
  Mutex.lock states_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock states_mutex)
    (fun () ->
      match file_of db with
      | Some path -> (
          match List.assoc_opt path !file_states with
          | Some state -> state
          | None ->
              let state = make_state label (Some path) in
              file_states := (path, state) :: !file_states;
              state)
      | None -> (
          match
            List.find_opt (fun (store, _) -> store == db) !memory_states
          with
          | Some (_, state) -> state
          | None ->
              let state = make_state label None in
              memory_states := (db, state) :: !memory_states;
              state))

let persist label state =
  match (state.file, state.broken) with
  | Some path, None -> (
      match Duck_db.save state.duck path with
      | Ok () -> ()
      | Error msg ->
          Printf.eprintf "%s duck backend: persist failed: %s\n%!" label
            msg)
  | _ -> ()

let reload label state =
  match state.file with
  | Some path when state.broken = None -> (
      match Result.bind (Duck_db.open_file path) init_tables with
      | Ok duck -> state.duck <- duck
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
let with_duck label db f =
  let state = state_of label db in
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
