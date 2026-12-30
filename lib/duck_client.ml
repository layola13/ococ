(* Thin-client routing over the duck daemon (phase 182
   kv, phase 183 blob + credential/env_secret, phase 184
   instruction + session_v2, phase 185 session
   child-table + job, phase 186 codemode + project +
   save_session journal batch, phase 187 stats scan +
   session_search + v1_migration + automation_rewake +
   worktree_list/find + exists workspace, phase 188
   worktree_create/remove + workspace_store +
   event/event_sequence remainder + account/control/
   account_state + artifact/automation, phase 189
   space + permission + machine (+ kv invitations) +
   mcp prune / video finish direct kv touches +
   transaction wrapper / open_store legacy import,
   phase 190 auto-start: the special env value [auto]
   derives the socket [<duck file>.sock] beside the
   duck file, reuses a live daemon there after the
   identify check, and otherwise spawns one
   ([<exe> duck serve <duck file> <socket>], or the
   injected test hook) under a spawn lock file so
   concurrent processes start exactly one, then polls
   connect/hello/identify until a bounded deadline
   (OPENCODE_DUCK_DAEMON_AUTO_TIMEOUT_MS, default
   5000) instead of failing the first call on the
   startup race.  A daemon this process spawned is
   SIGTERMed at exit (best effort: kill -9 of the
   parent leaves it serving, and the next auto client
   simply reuses it after identify); a reused daemon
   is never killed.  Explicit socket paths keep the
   phase 182-189 semantics exactly: unreachable is an
   explicit error, no spawn, no retry, no fallback.
   Unset/empty then still meant embedded (auto was
   opt-in; phase 192 flips that default).

   Phase 191 rehearses the defaulting flip without
   flipping it: [OPENCODE_DUCK_DAEMON_DEFAULT=1] makes
   an unset/empty [OPENCODE_DUCK_DAEMON] behave as
   [auto]; [OPENCODE_DUCK_DAEMON=off] forces embedded
   even under DEFAULT=1 (the escape hatch the flip
   will need); an explicit socket/[auto] wins over
   DEFAULT; any DEFAULT value other than exactly [1]
   does not enable (no error, simply inert).  With no
   env at all the behaviour was still embedded, byte
   for byte (phase 192 flips it).  [stop_daemon]/[stop_daemon_file] (CLI:
   [ococ duck stop <duck file>]) is the explicit
   cleanup path for an orphaned auto daemon: connect
   to the derived socket, hello + identify must name
   exactly this duck file, only then send the
   [shutdown] op -- a daemon serving another file is
   refused and left untouched, and no daemon at all
   is an explicit error, never a silent success).

   Phase 192 flips the default: unset/empty
   [OPENCODE_DUCK_DAEMON] now means [auto] -- the
   auto-start daemon is the default path for every
   wired family, no env needed.  [off] is the embedded
   escape hatch; an explicit socket keeps the phase
   182-191 semantics (unreachable = explicit error, no
   spawn, no fallback) and wins over the default;
   explicit [auto] is unchanged.  The phase-191
   rehearsal switch [OPENCODE_DUCK_DAEMON_DEFAULT] is
   superseded and inert: 1/0/yes/empty all leave the
   new default in place (kept only so launch scripts
   still setting it do not break; it is still cleared
   from spawned daemon env, which also pins
   [OPENCODE_DUCK_DAEMON=off] against recursion).
   Auto spawn assumes the executable implements
   [duck serve] (the ococ CLI), or
   [OPENCODE_DUCK_DAEMON_EXE] points at one that does;
   embedders/test binaries that do not must pin [off]
   (or inject the spawn hook).  Resolution stays in
   [socket] below, one place for every family.

   Phase 198 ships the daemon as its own binary
   ([duck], bin/duck_main.ml, same Duck_cli/Duck_serve
   semantics, no second implementation): auto spawn
   now prefers a standalone [duck] ([duck.exe] on
   Windows) sitting beside this executable -- the
   release stage layout [package/bin/{opencode,duck,
   sqrequest}] -- and only when no such sibling exists
   falls back to this executable's own [duck serve].
   The choice is never silent: spawn_default writes
   which executable (and, on fallback, that the
   standalone was not found) into [<duck
   file>.daemon.log] before exec, and the hello +
   identify check still decides whether the spawned
   daemon may be used, so a wrong sibling cannot
   silently serve the wrong database.
   [OPENCODE_DUCK_DAEMON_EXE] still wins over both
   (argv shape [<exe> duck serve ...] as before; the
   standalone [duck] accepts that leading [duck] token
   too, so pointing the override at it works).

   [OPENCODE_DUCK_DAEMON=<socket>] routes the wired
   families through the phase-178 frame protocol to a
   [ococ duck serve] daemon; [off] keeps the embedded
   path, byte for byte.  The env is read per
   call (phase-37 precedent), so a process can be
   reconfigured without restart.  One connection is
   cached per (socket, expected duck file) and
   serialised behind a mutex -- concurrent callers of
   every wired family share it safely; an IO failure
   drops the cache so the next call reconnects (daemon
   restart recovery).  On connect the daemon must
   [identify] as serving this store's duck file: a
   socket serving a different database is refused,
   never written to.  A set but unreachable/refusing
   daemon is an explicit classified error and the
   callers keep their embedded shapes (miss / dropped
   write / Error) with NO silent fallback to the
   embedded file -- falling back would split a family
   across two writers while the daemon holds its
   in-memory state.  Classified errors from the daemon
   pass through with kind and message intact.

   Composite family operations (read-modify-write:
   credential activate, env_secret preserving set,
   blob_v2_remove, ...) run inside a phase-181 daemon
   transaction ([with_txn]): the daemon write lock is
   held across the reads and the one batch frame of
   writes, so atomicity matches the embedded lock hold.
   Reads of a whole table ride [row_list]; a missing
   table is created with the family's known columns
   first (the embedded init_tables shape), a corrupt
   one surfaces its classified error untouched.
   Phase 194: single-row and few-key reads ride
   [row_get] / [row_get_many] (see [get_row] /
   [get_rows_many] / [get] / [get_many]) with the same
   missing-table creation parity; a missing key is
   absent, never a fabricated row.  Whole-table
   [row_list] remains for genuine list/scan/cascade
   semantics.

   Phase 210: attach/detach thin-client helpers
   ([attach]/[detach]/[attached]/[save_schema] and
   the qualified row ops -- phase 211 completes them
   with get/replace/delete) over the daemon ops of the
   same names, with [*_embedded] twins over the
   phase-165 embedded entries -- one semantics,
   sqlite error shapes verbatim on both paths.
   [attach] absolutizes a relative path against the
   client's cwd before sending, because the daemon
   would otherwise interpret it against its own;
   the embedded twin takes the path as given (same
   process).  Mounts are daemon-global (see
   Duck_serve header), so a mount made through one
   client is visible to every client of that daemon. *)

let auto_value = "auto"

let off_value = "off"

(* Switch resolution (phase 192, the flip), read per
   call: [off] forces embedded; an explicit socket or
   [auto] is taken as-is; unset/empty means [auto] --
   the daemon is the default.  The phase-191 rehearsal
   switch OPENCODE_DUCK_DAEMON_DEFAULT no longer gates
   anything (superseded; any value leaves the default
   in place). *)
let socket () =
  match Sys.getenv_opt "OPENCODE_DUCK_DAEMON" with
  | Some sock -> (
      match
        String.lowercase_ascii (String.trim sock)
      with
      | "off" -> None
      | "" | "auto" -> Some auto_value
      | _ -> Some sock)
  | None -> Some auto_value

(* A daemon/reader that died or idle-closed between
   calls must surface as EPIPE, not SIGPIPE death of
   the host (same discipline as Http_engine/Mcp). *)
let () = Sys.set_signal Sys.sigpipe Sys.Signal_ignore

(* Phase 298: derived log names ([<db>.daemon.log],
   [<db>.reader.log]) are append-opened at spawn/route
   time; a planted FIFO there blocked the spawn forever
   and a device swallowed or errored the log.  Logs are
   best-effort: anything but a regular file falls back
   to the null device, never a hang. *)
let open_log_append path =
  let null_fd () =
    Unix.openfile
      (if Sys.win32 then "NUL" else "/dev/null")
      [ Unix.O_CLOEXEC; Unix.O_WRONLY ] 0
  in
  match
    try
      Ok
        (Unix.openfile path
           ([ Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT;
              Unix.O_APPEND ]
            @ Duck_db.nonblock_flag)
           0o600)
    with Unix.Unix_error _ -> Error ()
  with
  | Error () -> null_fd ()
  | Ok fd -> (
      match (Unix.fstat fd).Unix.st_kind with
      | Unix.S_REG ->
          if not Sys.win32 then Unix.clear_nonblock fd;
          fd
      | _ ->
          Unix.close fd;
          null_fd ()
      | exception Unix.Unix_error _ ->
          Unix.close fd;
          null_fd ())

let mutex = Mutex.create ()

let conn : (string * string option * Duck_serve.client) option ref =
  ref None

let drop_locked () =
  match !conn with
  | None -> ()
  | Some (_, _, client) ->
      conn := None;
      (try Duck_serve.close_client client
       with Unix.Unix_error _ -> ())

(* Phase 228: the reader worker lives below [call];
   it registers its stop here so [disconnect] drops
   both connections. *)
let reader_disconnect_hook : (unit -> unit) ref = ref (fun () -> ())

let disconnect () =
  Mutex.lock mutex;
  drop_locked ();
  !reader_disconnect_hook ();
  Mutex.unlock mutex

(* Phase 222: canon/connect_tagged moved to Duck_serve
   (see there); aliases keep the call sites below
   unchanged. *)
type connect_result = Duck_serve.connect_result =
  | Connected of Duck_serve.client
  | Wrong_db of Duck_db.classified_error
  | Connect_failed of Duck_db.classified_error

let connect_tagged = Duck_serve.connect_tagged

let connect sock expected =
  match connect_tagged sock expected with
  | Connected client -> Ok client
  | Wrong_db e | Connect_failed e -> Error e

(* ---- phase 190: OPENCODE_DUCK_DAEMON=auto ---- *)

let is_auto sock = sock = auto_value

(* Socket convention: [<duck file>.sock] beside the duck
   file itself (so [<db>.duck.sock] for the default
   layout, and the OPENCODE_KV_DUCK_PATH override is
   followed automatically).  A [:memory:] store has no
   file to serve: explicit error, no embedded fallback,
   matching the set-but-unreachable rule. *)
let auto_socket db_path =
  match Duck_backend.file_of db_path with
  | None ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "OPENCODE_DUCK_DAEMON=auto needs a file-backed \
            store (no embedded fallback)")
  | Some file ->
      let sock = file ^ ".sock" in
      if String.length sock > 100 then
        Error
          (Duck_db.classified Duck_db.Other_error
             (Printf.sprintf
                "auto daemon socket path too long for a unix \
                 socket: %s (no embedded fallback)"
                sock))
      else
        (* phase 217: the derived socket, spawn lock and
           daemon log all hang off this file name *)
        match Duck_db.validate_write_path ~headroom:40 file with
        | Error e ->
            Error
              { e with
                Duck_db.message =
                  e.Duck_db.message ^ " (no embedded fallback)" }
        | Ok () -> Ok (file, sock)

(* Spawn hook for tests: given the duck file and socket,
   start a daemon and return its pid when known.  The
   default spawns this executable's [duck serve]. *)
let auto_spawn_hook :
    (string -> string -> (int option, string) result) option ref =
  ref None

let set_auto_spawn_hook hook = auto_spawn_hook := hook

(* Daemons this process spawned: (socket, pid).  Reused
   daemons are not recorded and never killed. *)
let spawned : (string * int) list ref = ref []

(* Bounded wait for a killed child, escalating to
   SIGKILL: a zombie left behind would keep [kill pid 0]
   succeeding and the socket file looking owned. *)
let reap pid =
  let deadline = Duck_db.monotonic_now () +. 2.0 in
  let rec go escalated =
    match Unix.waitpid [ Unix.WNOHANG ] pid with
    | 0, _ ->
        if Duck_db.monotonic_now () >= deadline then begin
          if not escalated then begin
            (try Unix.kill pid Sys.sigkill
             with Unix.Unix_error _ -> ());
            go true
          end
        end
        else begin
          Unix.sleepf 0.01;
          go escalated
        end
    | _ -> ()
    | exception Unix.Unix_error _ -> ()
  in
  go false

(* Phase 311: reap a spawned daemon/reader whenever
   it exits (idle exit is the normal path), not only
   when this process next stops or reuses it.  Before
   this, an idle-exited auto daemon stayed a zombie
   child of the client for the client's whole life,
   one per respawn, and [spawned] kept its pid --
   [stop_auto_daemons] would later SIGTERM a pid the
   OS may have reused.  The cleanup runs under
   [mutex] after the wait, so it cannot race a call
   in flight on the child; a concurrent [reap] /
   [child_exited] waitpid race resolves as ECHILD
   on one side, which both treat as already-dead. *)
let reap_async pid cleanup =
  (* Phase 313: reaper-thread creation can fail under
     task limits; uncaught it would escape into the
     spawn path and fail the client op raw, after the
     child already started.  Degrade to the pre-311
     shape instead: the child stays registered, a
     zombie is reaped by the next dead-check
     ([reader_worker_dead] / [child_exited] waitpid)
     or by [stop_auto_daemons] / at-exit, and the
     cleanup bookkeeping runs then or not at all --
     stated bound, never a raw [Sys_error] into the
     host. *)
  try
    ignore
      (Thread.create
         (fun () ->
           (try ignore (Unix.waitpid [] pid)
            with Unix.Unix_error _ -> ());
           Mutex.lock mutex;
           Fun.protect
             ~finally:(fun () -> Mutex.unlock mutex)
             cleanup)
         ())
  with _ -> ()

let stop_auto_daemons () =
  let pids = !spawned in
  spawned := [];
  List.iter
    (fun (_sock, pid) ->
      (try Unix.kill pid Sys.sigterm with Unix.Unix_error _ -> ());
      reap pid)
    pids

let () = at_exit stop_auto_daemons

(* Environment for an auto-spawned daemon: the
   caller's environment with the daemon-routing
   switches pinned (see spawn_default), everything
   else passed through -- in particular the phase-197
   sealed-mode variables (OPENCODE_DUCK_SEALED_MODE,
   OPENCODE_DUCK_KEY, OPENCODE_DUCK_KEY_FILE,
   DUCK_MACHINE_ID), so an auto-started daemon can
   open a sealed file with the factors the client
   process was given.  Factors travel by environment
   (or by key-file path), never argv: the spawn argv
   is exactly [exe; "serve"; file; sock] for the
   standalone [duck] (phase 198) or
   [exe; "duck"; "serve"; file; sock] for the
   self/override shapes, and /proc/<pid>/cmdline is
   world-readable while
   /proc/<pid>/environ is same-user/root only.  The
   daemon scrubs OPENCODE_DUCK_KEY from its own
   environment once read and never logs it. *)
let spawn_env () =
  let starts_with prefix s =
    String.length s >= String.length prefix
    && String.sub s 0 (String.length prefix) = prefix
  in
  let environ = Array.to_list (Unix.environment ()) in
  (* Phase 229: an auto-spawned daemon is on-demand,
     not resident: inject a 60s idle-exit default
     unless the operator configured
     OPENCODE_DUCK_DAEMON_IDLE_MS themselves (0 =
     never, passed through).  An explicit [duck serve]
     without the variable keeps serving until stopped.
     The reader worker shares this env and ignores the
     variable (its own idle bound is
     OPENCODE_DUCK_READER_IDLE_MS, default 60s). *)
  let idle_default =
    if
      List.exists
        (starts_with "OPENCODE_DUCK_DAEMON_IDLE_MS=")
        environ
    then []
    else [ "OPENCODE_DUCK_DAEMON_IDLE_MS=60000" ]
  in
  environ
  |> List.filter (fun kv ->
         not
           (starts_with "OPENCODE_DUCK_DAEMON=" kv
           || starts_with "OPENCODE_DUCK_DAEMON_DEFAULT=" kv))
  |> fun kept ->
  Array.of_list
    ("OPENCODE_DUCK_DAEMON=off"
    :: "OPENCODE_DUCK_DAEMON_DEFAULT=" :: idle_default @ kept)

(* Phase 198: which executable serves an auto-spawned
   daemon.  [Env_exe]: OPENCODE_DUCK_DAEMON_EXE override
   (argv [<exe> duck serve ...], the phase-190 shape;
   the standalone [duck] accepts the leading [duck]
   token, so the override may point at it too).
   [Standalone_sibling]: a [duck] ([duck.exe] on
   Windows) beside this executable -- the release
   stage layout -- spawned as [<duck> serve ...].
   [Self_fallback]: no standalone sibling, this
   executable's own [duck serve] (argv [<self> duck
   serve ...]); recorded in the daemon log by
   spawn_default, never silent.  A sibling that is not
   a regular executable file does not count. *)
type daemon_exe_source =
  | Env_exe
  | Standalone_sibling
  | Self_fallback

let daemon_exe_source_to_string = function
  | Env_exe -> "env-exe"
  | Standalone_sibling -> "standalone-sibling"
  | Self_fallback -> "self-fallback"

let standalone_duck_name = if Sys.win32 then "duck.exe" else "duck"

let is_executable_file path =
  try
    (Unix.stat path).Unix.st_kind = Unix.S_REG
    &&
    (Unix.access path [ Unix.X_OK ];
     true)
  with Unix.Unix_error _ -> false

(* Pure apart from the sibling existence probe, so
   tests can inject [self] and [env_exe].  Returns the
   executable, the argv prefix up to [serve], and the
   source tag. *)
let resolve_daemon_exe_for ~self ~env_exe =
  match env_exe with
  | Some path when path <> "" -> (path, [ path; "duck"; "serve" ], Env_exe)
  | _ ->
      let sibling =
        Filename.concat (Filename.dirname self) standalone_duck_name
      in
      if is_executable_file sibling then
        (sibling, [ sibling; "serve" ], Standalone_sibling)
      else (self, [ self; "duck"; "serve" ], Self_fallback)

let resolve_daemon_exe () =
  resolve_daemon_exe_for ~self:Sys.executable_name
    ~env_exe:(Sys.getenv_opt "OPENCODE_DUCK_DAEMON_EXE")

(* Phase 227: slim read-only reader routing.  The
   reader (bin/duck_reader_main.ml) serves snapshot
   reads (hello/stats/row_get/row_list_stream) at a
   materially lower resident peak than the full
   daemon because it does not link serve/fts/sealed/
   cli.  Resolution mirrors the daemon's: an explicit
   OPENCODE_DUCK_READER_EXE wins, else a [duck-reader]
   sibling of the running executable (the release
   stage layout).  Absence is [None], not an error:
   the caller falls back to the full duck daemon and
   records that it did -- reads stay correct either
   way, only the peak differs.  Writes never route
   here, and a reader snapshot does not see writes
   landed after it opened, so only callers that accept
   snapshot reads may use it. *)
let standalone_reader_name =
  if Sys.win32 then "duck-reader.exe" else "duck-reader"

let resolve_reader_exe_for ~self ~env_exe =
  match env_exe with
  | Some path when path <> "" -> Some path
  | _ ->
      let sibling =
        Filename.concat (Filename.dirname self)
          standalone_reader_name
      in
      if is_executable_file sibling then Some sibling else None

let resolve_reader_exe () =
  resolve_reader_exe_for ~self:Sys.executable_name
    ~env_exe:(Sys.getenv_opt "OPENCODE_DUCK_READER_EXE")

let spawn_default duck_file sock =
  let exe, argv_prefix, source = resolve_daemon_exe () in
  try
    let devnull =
      (* phase 193: Windows has no /dev/null; its null
         device is NUL.  (Untested on Windows -- see
         docs/DUCK-DB.md phase 193 assumption list.) *)
      Unix.openfile
        (if Sys.win32 then "NUL" else "/dev/null")
        [ Unix.O_CLOEXEC; Unix.O_RDONLY ] 0
    in
    let log = open_log_append (duck_file ^ ".daemon.log") in
    (* Phase 198: record the executable choice in the
       daemon log before exec -- in particular a
       self-fallback (no standalone [duck] beside this
       executable) is explicit, never a silent
       substitution.  The hello + identify check in
       wait_ready still gates use of whatever spawned. *)
    let note =
      match source with
      | Self_fallback ->
          Printf.sprintf
            "duck daemon: standalone %s not found beside %s; \
             falling back to self duck serve (%s)\n"
            standalone_duck_name Sys.executable_name exe
      | Standalone_sibling ->
          Printf.sprintf "duck daemon: standalone %s (%s)\n" exe
            (daemon_exe_source_to_string source)
      | Env_exe ->
          Printf.sprintf
            "duck daemon: OPENCODE_DUCK_DAEMON_EXE %s (%s)\n" exe
            (daemon_exe_source_to_string source)
    in
    ignore (Unix.write_substring log note 0 (String.length note));
    (* The daemon process must never route as a client
       of itself: pin DAEMON=off (phase 192: unset now
       means auto, so this pin is what keeps the daemon
       embedded, no recursion) and clear the superseded
       phase-191 rehearsal default in its environment
       (the old
       prefix filter compared 22 chars against the
       21-char [OPENCODE_DUCK_DAEMON=] and never
       matched; only the prepended empty value kept the
       child embedded, and DEFAULT=1 would have undone
       that). *)
    let env = spawn_env () in
    let pid =
      Unix.create_process_env exe
        (Array.of_list (argv_prefix @ [ duck_file; sock ]))
        env devnull log log
    in
    Unix.close devnull;
    Unix.close log;
    Ok (Some pid)
  with Unix.Unix_error (e, _, _) ->
    Error
      (Printf.sprintf "cannot spawn daemon %s: %s" exe
         (Unix.error_message e))

let auto_timeout_ms () =
  match
    Duck_db.env_ms_capped
      "OPENCODE_DUCK_DAEMON_AUTO_TIMEOUT_MS" ~cap:600_000
  with
  | Some n -> n
  | None -> 5000

let child_exited pid =
  match Unix.waitpid [ Unix.WNOHANG ] pid with
  | 0, _ -> false
  | _ -> true
  | exception Unix.Unix_error _ ->
      (* ECHILD: the phase-311 reaper (or an earlier
         check) already reaped it -- dead, not alive,
         same rule as [reader_worker_dead] *)
      true

(* Poll connect/hello/identify until [deadline]; a
   wrong-db daemon appearing meanwhile (another racer
   won with a different file) is refused, not waited
   out.  A spawned child that exits early fails fast. *)
let wait_ready sock expected pid_opt deadline =
  let rec go () =
    match connect_tagged sock expected with
    | Connected client -> Ok client
    | Wrong_db e -> Error e
    | Connect_failed e ->
        let exited =
          match pid_opt with
          | Some pid -> child_exited pid
          | None -> false
        in
        if exited then
          Error
            (Duck_db.classified Duck_db.Io_error
               (Printf.sprintf
                  "auto daemon for %s exited during startup \
                   (see %s.daemon.log; no embedded fallback)"
                  sock
                  (match expected with
                   | Some file -> file
                   | None -> sock)))
        else if Duck_db.monotonic_now () >= deadline then
          Error
            (Duck_db.classified Duck_db.Io_error
               (Printf.sprintf
                  "auto daemon at %s not ready within %d ms: \
                   %s (no embedded fallback)"
                  sock (auto_timeout_ms ()) e.Duck_db.message))
        else begin
          Unix.sleepf 0.01;
          go ()
        end
  in
  go ()

(* Caller holds [mutex].  Reuse a live daemon; else take
   the spawn lock ([<socket>.spawn.lock], bounded wait),
   re-check under it (a concurrent process may have
   spawned while we waited), spawn exactly one, and
   wait for readiness still under the lock so no second
   spawner can race the half-started daemon. *)
let ensure_auto db_path =
  match auto_socket db_path with
  | Error _ as e -> e
  | Ok (duck_file, sock) -> (
      let expected = Some duck_file in
      match connect_tagged sock expected with
      | Connected client -> Ok (sock, client)
      | Wrong_db e -> Error e
      | Connect_failed _ -> (
          let lock_path = sock ^ ".spawn.lock" in
          let lock_fd =
            try
              let fd =
                Unix.openfile lock_path
                  [ Unix.O_CLOEXEC; Unix.O_RDWR; Unix.O_CREAT ] 0o600
              in
              (* phase 298: a FIFO/device spawn lock would
                 fail lockf forever as "busy"; refuse it as
                 unopenable instead *)
              if (Unix.fstat fd).Unix.st_kind = Unix.S_REG then
                Some fd
              else begin
                Unix.close fd;
                None
              end
            with Unix.Unix_error _ -> None
          in
          match lock_fd with
          | None ->
              Error
                (Duck_db.classified Duck_db.Io_error
                   (Printf.sprintf
                      "cannot open auto daemon spawn lock %s \
                       (no embedded fallback)"
                      lock_path))
          | Some fd ->
              Fun.protect
                ~finally:(fun () ->
                  (try Unix.lockf fd Unix.F_ULOCK 0
                   with Unix.Unix_error _ -> ());
                  Unix.close fd)
                (fun () ->
                  let deadline =
                    Duck_db.monotonic_now ()
                    +. (float_of_int (auto_timeout_ms ()) /. 1000.0)
                    +. 5.0
                  in
                  let rec take_lock () =
                    match Unix.lockf fd Unix.F_TLOCK 0 with
                    | () -> true
                    | exception Unix.Unix_error _ ->
                        if Duck_db.monotonic_now () >= deadline then
                          false
                        else begin
                          Unix.sleepf 0.01;
                          take_lock ()
                        end
                  in
                  if not (take_lock ()) then
                    (* Lock wait timed out; the holder may
                       still have brought the daemon up, so
                       one last connect decides. *)
                    match connect sock expected with
                    | Ok client -> Ok (sock, client)
                    | Error e -> Error e
                  else
                    match connect_tagged sock expected with
                    | Connected client -> Ok (sock, client)
                    | Wrong_db e -> Error e
                    | Connect_failed _ -> (
                        let spawn =
                          match !auto_spawn_hook with
                          | Some hook -> hook duck_file sock
                          | None -> spawn_default duck_file sock
                        in
                        match spawn with
                        | Error msg ->
                            Error
                              (Duck_db.classified
                                 Duck_db.Io_error
                                 (msg
                                ^ " (no embedded fallback)"))
                        | Ok pid_opt ->
                            (match pid_opt with
                             | Some pid ->
                                 spawned := (sock, pid) :: !spawned;
                                 reap_async pid (fun () ->
                                     spawned :=
                                       List.filter
                                         (fun (_, p) -> p <> pid)
                                         !spawned)
                             | None -> ());
                            let ready_deadline =
                              Duck_db.monotonic_now ()
                              +. (float_of_int (auto_timeout_ms ())
                                  /. 1000.0)
                            in
                            (match
                               wait_ready sock expected pid_opt
                                 ready_deadline
                             with
                             | Ok client -> Ok (sock, client)
                             | Error _ as e ->
                                 (* Do not leave a half-started
                                    daemon we spawned behind. *)
                                 (match pid_opt with
                                  | Some pid ->
                                      spawned :=
                                        List.filter
                                          (fun (_, p) -> p <> pid)
                                          !spawned;
                                      (try
                                         Unix.kill pid Sys.sigterm
                                       with Unix.Unix_error _ -> ());
                                      reap pid
                                  | None -> ());
                                 e)))))

(* Caller holds [mutex].  Resolve/connect the cached
   daemon client and run [f] on it; an [io] classified
   error drops the cache so the next call reconnects. *)
let with_client_locked db_path raw_sock f =
  let expected = Duck_backend.file_of db_path in
  let auto = is_auto raw_sock in
  let resolved =
    if auto then
      match auto_socket db_path with
      | Ok (_file, derived) -> Ok derived
      | Error _ as e -> e
    else if
      String.length raw_sock <= 100
      && Duck_db.validate_write_path raw_sock <> Ok ()
    then
      match Duck_db.validate_write_path raw_sock with
      | Error e ->
          Error
            { e with
              Duck_db.message =
                e.Duck_db.message ^ " (no embedded fallback)" }
      | Ok () -> assert false
    else if String.length raw_sock > 100 then
      (* phase 193: explicit sockets get the auto
         socket's length guard (sun_path bound), as a
         classified error instead of a generic
         unreachable/ENAMETOOLONG; still no fallback *)
      Error
        (Duck_db.classified Duck_db.Other_error
           (Printf.sprintf
              "daemon socket path too long for a unix \
               socket: %s (no embedded fallback)"
              raw_sock))
    else Ok raw_sock
  in
  match resolved with
  | Error _ as e -> e
  | Ok sock ->
      (* Phase 229: one retry on idle-close.  The frame
         proves the request was never read by the old
         daemon (see Duck_serve.handle_client), so
         resending on a fresh connection -- respawning
         the auto daemon if it exited -- cannot
         double-apply a write, and a streamed fold has
         folded zero rows.  Every other io error keeps
         the historical no-retry semantics (the write
         may be durable with its ack lost). *)
      let rec attempt retried =
        let client =
          match !conn with
          | Some (s, e, client) when s = sock && e = expected ->
              Ok client
          | _ ->
              drop_locked ();
              let fresh =
                if auto then
                  match ensure_auto db_path with
                  | Ok (_sock, client) -> Ok client
                  | Error _ as e -> e
                else connect sock expected
              in
              (match fresh with
               | Ok client ->
                   conn := Some (sock, expected, client);
                   Ok client
               | Error _ as e -> e)
        in
        match client with
        | Error _ as e -> e
        | Ok client -> (
            match
              try f client
              with
              | Out_of_memory ->
                  Error
                    (Duck_db.classified
                       Duck_db.Out_of_memory_error
                       "out of memory in client call")
              | Stack_overflow ->
                  Error
                    (Duck_db.classified Duck_db.Other_error
                       "stack overflow in client call")
              | Unix.Unix_error (e, _, _) ->
                Error
                  (Duck_db.classified Duck_db.Io_error
                     (Printf.sprintf
                        "daemon at %s connection lost: %s (no embedded fallback)"
                        sock (Unix.error_message e)))
            with
            | Error e
              when e.Duck_db.kind = Duck_db.Io_error
                   && e.Duck_db.message
                      = Duck_serve.idle_close_message
                   && not retried ->
                drop_locked ();
                attempt true
            | Error e when e.Duck_db.kind = Duck_db.Io_error ->
                drop_locked ();
                Error e
            | Error e
              when e.Duck_db.kind
                   = Duck_db.Out_of_memory_error ->
                (* Phase 312: the daemon closes the
                   connection after an out-of-memory
                   error frame, and a client-side
                   allocation failure may have
                   desynchronised it; never reuse it.
                   No retry: a write may have landed
                   (unacked contract). *)
                drop_locked ();
                Error e
            | result -> result)
      in
      attempt false

let call_locked db_path raw_sock op args =
  with_client_locked db_path raw_sock (fun client ->
      Duck_serve.call client op args)

type call =
  string -> string list -> (string list, Duck_db.classified_error) result

let call_daemon db_path sock op args =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () -> call_locked db_path sock op args)

(* ---- phase 228: internal snapshot reads route to the
   slim reader worker ----

   Facade classification (lion ruling): pure snapshot
   reads ride the long-lived [duck-reader] worker;
   everything else -- writes, transactions (structural:
   [with_txn]'s inner call is [call_locked], never this
   routing [call]), FTS, sealed files, qualified/
   attached tables, multi-key and bulk-lookup ops, and
   every domain-semantics op (session_search, stats
   scans with domain shape, worktree find, ...) --
   stays on the full daemon.  The whitelist below is
   the whole classification: [row_get] with exactly one
   key pair, [row_list] (rides [row_list_stream] in
   Duck_serve.call), and [stats] (the open check).
   [fold_rows] streams through the same worker.
   [identify] deliberately does NOT route: transaction
   probes and daemon liveness checks must reach the
   daemon itself.

   Consistency is min-generation (the file-granularity
   LSN): the daemon saves before it acks a write
   (journal append grows the file, snapshot rewrite
   renames over it), so every acked commit changes the
   file generation token [(inode,size,mtime,ctime)].
   A write through this client bumps [write_generation]
   and records the post-write token as the minimum a
   later read may see; a snapshot read requires the
   worker's snapshot token to equal the file's current
   token, restarting the worker once when it lags
   (that restart is the "wait" for a fresh snapshot)
   and falling back to the daemon when the restart
   cannot catch up.  Read-your-writes therefore holds:
   an acked write is on disk before the read starts,
   the token differs from the old snapshot, and the
   restarted worker loads the post-write file.  A
   write acked concurrently while a read is in flight
   may or may not be in that read's snapshot (the read
   linearises at its token check); a torn row is never
   served (the loader drops a torn journal tail).
   Uncommitted daemon transaction state is invisible
   to the reader, as it should be.

   The worker is long-lived per client process (spawn
   on first snapshot read, never per query), restarts
   once after a crash/idle-exit, and exits itself after
   OPENCODE_DUCK_READER_IDLE_MS idle (default 60s, in
   the reader).  Missing reader, handshake failure,
   sealed file (DUCKDB8 magic checked before spawn, so
   a sealed file never reaches the reader), explicit
   (non-auto) socket, [OPENCODE_DUCK_READER=off], or a
   non-file store all fall back to the daemon with the
   reason recorded ([reader_route_state] in memory,
   transitions appended to [<duck file>.reader.log]);
   reads stay correct, only the peak differs.  Explicit
   sockets never route: the local file beside this
   process is not proof the pinned daemon serves it,
   and routing would bypass the wrong-db refusal. *)

let write_generation_counter = ref 0

let write_generation () = !write_generation_counter

(* Phase 229 generation token, strengthened toward
   an in-format LSN without a format change: stat
   fields plus a digest of the first and last 64
   bytes.  Journal appends move size+tail, snapshot
   rewrites move inode+head, and an in-place
   same-size rewrite touching head or tail is now
   visible even inside one mtime/ctime tick.  Honest
   bound: an in-place same-size rewrite confined to
   the middle, inside one timestamp tick, is still
   invisible -- no current write path does that
   (append or rename only, sealed never routes), and
   a true format-internal LSN would need a format
   revision with old-reader compat, assessed and
   deferred in docs phase 229.  A torn read during a
   concurrent append only causes a spurious reload,
   never a stale serve. *)
let file_generation file =
  match try Some (Unix.stat file) with Unix.Unix_error _ -> None with
  | None -> "absent"
  | Some st ->
      let digest =
        try
          let fd = Duck_db.open_read_regular file in
          Fun.protect
            ~finally:(fun () -> Unix.close fd)
            (fun () ->
              let read_at off len =
                ignore (Unix.lseek fd off Unix.SEEK_SET);
                let buf = Bytes.create len in
                let rec go got =
                  if got = len then got
                  else
                    match Unix.read fd buf got (len - got) with
                    | 0 -> got
                    | r -> go (got + r)
                in
                Bytes.sub_string buf 0 (go 0)
              in
              let size = st.Unix.st_size in
              let head = read_at 0 (min 64 size) in
              let tail =
                if size <= 64 then ""
                else read_at (size - 64) 64
              in
              Digest.to_hex (Digest.string (head ^ tail)))
        with Unix.Unix_error _ | Duck_db.Classified_error _ -> "unreadable"
      in
      (* ctime deliberately excluded: reading head/tail
         can bump atime under relatime, which bumps
         ctime and would make the token self-unstable;
         mtime + digest carry the detection *)
      Printf.sprintf "%d:%d:%.6f:%s" st.Unix.st_ino
        st.Unix.st_size st.Unix.st_mtime digest

let current_generation db_path =
  match Duck_backend.file_of db_path with
  | None -> "memory"
  | Some file -> file_generation file

type reader_worker = {
  rw_file : string;
  rw_sock : string;
  rw_pid : int;
  rw_client : Duck_serve.client;
  mutable rw_generation : string;
}

let reader_worker : reader_worker option ref = ref None

let reader_disabled : (string * string * string) option ref =
  ref None
(* (file, exe, generation) whose spawn/handshake failed;
   retried when any of the three changes *)

let reader_route_record : string ref = ref "undecided"

let reader_route_state () = !reader_route_record

let reader_snapshot_generation () =
  match !reader_worker with
  | None -> None
  | Some w -> Some w.rw_generation

let reader_worker_pid () =
  match !reader_worker with
  | None -> None
  | Some w -> Some w.rw_pid

let record_reader_route file decision =
  if !reader_route_record <> decision then begin
    reader_route_record := decision;
    (try
       let fd = open_log_append (file ^ ".reader.log") in
       let line =
         Printf.sprintf "duck reader route: %s\n" decision
       in
       ignore (Unix.write_substring fd line 0 (String.length line));
       Unix.close fd
     with Unix.Unix_error _ -> ())
  end

let stop_reader_worker_locked () =
  match !reader_worker with
  | None -> ()
  | Some w ->
      reader_worker := None;
      (try Duck_serve.close_client w.rw_client
       with Unix.Unix_error _ -> ());
      (try Unix.kill w.rw_pid Sys.sigterm
       with Unix.Unix_error _ -> ());
      reap w.rw_pid;
      ignore (Duck_db.unlink_stale_socket w.rw_sock)

let () = at_exit (fun () -> stop_reader_worker_locked ())

let () =
  reader_disconnect_hook :=
    fun () ->
      stop_reader_worker_locked ();
      reader_disabled := None;
      reader_route_record := "undecided"

let reader_worker_dead w =
  match Unix.waitpid [ Unix.WNOHANG ] w.rw_pid with
  | 0, _ -> false
  | _ -> true
  | exception Unix.Unix_error _ ->
      (* ECHILD: an earlier dead-check already reaped
         it (phase 229 reload guard checks twice) --
         that is dead, not alive; treating it as alive
         sent a reload frame into a dead socket. *)
      true

let file_is_sealed file =
  try
    let fd = Duck_db.open_read_regular file in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        let buf = Bytes.create 8 in
        let rec go got =
          if got = 8 then got
          else
            match Unix.read fd buf got (8 - got) with
            | 0 -> got
            | r -> go (got + r)
        in
        go 0 = 8 && Bytes.to_string buf = "DUCKDB8\n")
  with Unix.Unix_error _ | Duck_db.Classified_error _ -> false

(* Caller holds [mutex].  Spawn (or reuse) the worker
   for [file] at the current generation; [Error reason]
   is a fallback decision, never a read failure. *)
let rec ensure_reader_locked file =
  let generation = file_generation file in
  match !reader_worker with
  | Some w
    when w.rw_file = file && w.rw_generation = generation
         && not (reader_worker_dead w) ->
      Ok w
  | Some w
    when w.rw_file = file && not (reader_worker_dead w)
         && not (Duck_db.env_is_off "OPENCODE_DUCK_READER")
         && not (file_is_sealed file) -> (
      (* Phase 229 write-after-read cost cut: ask the
         live worker to reload its snapshot in place
         instead of kill+spawn+link+ctor.  The reload
         still loads the directory lazily; what is
         saved is process startup.  An old reader
         without the op, a transport failure, or a
         classified reload refusal (corrupt tail the
         daemon must judge) falls through to the
         restart/fallback path below exactly as
         before.  Generation is sampled before the
         reload: a write landing during it leaves the
         stored token behind the file, so the next
         read reloads again -- never a stale serve. *)
      match
        try Duck_serve.call w.rw_client "reload" []
        with Unix.Unix_error (e, _, _) ->
          Error
            (Duck_db.classified Duck_db.Io_error
               (Unix.error_message e))
      with
      | Ok _ ->
          w.rw_generation <- generation;
          reader_disabled := None;
          record_reader_route file
            (Printf.sprintf
               "reader (pid %d reloaded, generation %s)"
               w.rw_pid generation);
          Ok w
      | Error _ -> ensure_reader_spawn_locked file generation)
  | _ -> ensure_reader_spawn_locked file generation

and ensure_reader_spawn_locked file generation = (
      stop_reader_worker_locked ();
      if Duck_db.env_is_off "OPENCODE_DUCK_READER" then begin
        record_reader_route file "daemon (OPENCODE_DUCK_READER=off)";
        Error "reader disabled by env"
      end
      else if file_is_sealed file then begin
        record_reader_route file
          "daemon (sealed file never routes to reader)";
        Error "sealed file"
      end
      else
        match resolve_reader_exe () with
        | None ->
            record_reader_route file
              "daemon (duck-reader not found; fallback)";
            Error "reader missing"
        | Some exe -> (
            match !reader_disabled with
            | Some (f, e, g)
              when f = file && e = exe && g = generation ->
                Error "reader spawn previously failed"
            | _ -> (
                let sock =
                  let beside =
                    Printf.sprintf "%s.reader.%d.sock" file
                      (Unix.getpid ())
                  in
                  if String.length beside <= 100 then beside
                  else
                    (* deep install paths overflow sun_path;
                       the worker socket is per-process
                       scratch, so it can live in the temp
                       dir keyed by pid + file hash *)
                    Filename.concat
                      (Filename.get_temp_dir_name ())
                      (Printf.sprintf "duck-reader-%d-%s.sock"
                         (Unix.getpid ())
                         (Digest.to_hex (Digest.string file)))
                in
                if String.length sock > 100 then begin
                  record_reader_route file
                    "daemon (reader socket path too long; \
                     fallback)";
                  Error "reader socket path too long"
                end
                else
                  let spawned =
                    try
                      ignore (Duck_db.unlink_stale_socket sock);
                      let devnull =
                        Unix.openfile
                          (if Sys.win32 then "NUL"
                           else "/dev/null")
                          [ Unix.O_CLOEXEC; Unix.O_RDONLY ] 0
                      in
                      let log = open_log_append (file ^ ".reader.log") in
                      let pid =
                        Unix.create_process_env exe
                          [| exe; "serve"; file; sock |]
                          (spawn_env ()) devnull log log
                      in
                      Unix.close devnull;
                      Unix.close log;
                      Ok pid
                    with Unix.Unix_error (e, _, _) ->
                      Error (Unix.error_message e)
                  in
                  match spawned with
                  | Error msg ->
                      reader_disabled :=
                        Some (file, exe, generation);
                      record_reader_route file
                        (Printf.sprintf
                           "daemon (reader spawn failed: %s; \
                            fallback)"
                           msg);
                      Error "reader spawn failed"
                  | Ok pid -> (
                      (* phase 311: reap on exit (idle
                         exit included) and drop the
                         worker record + client fd, so
                         no zombie/fd lingers until the
                         next snapshot read *)
                      reap_async pid (fun () ->
                          match !reader_worker with
                          | Some w when w.rw_pid = pid ->
                              reader_worker := None;
                              (try
                                 Duck_serve.close_client
                                   w.rw_client
                               with Unix.Unix_error _ -> ())
                          | _ -> ());
                      let deadline =
                        Duck_db.monotonic_now () +. 5.0
                      in
                      let rec wait () =
                        match
                          connect_tagged sock (Some file)
                        with
                        | Connected client ->
                            let w =
                              { rw_file = file;
                                rw_sock = sock;
                                rw_pid = pid;
                                rw_client = client;
                                rw_generation = generation }
                            in
                            reader_worker := Some w;
                            reader_disabled := None;
                            record_reader_route file
                              (Printf.sprintf
                                 "reader (%s, generation %s)"
                                 exe generation);
                            Ok w
                        | Wrong_db e ->
                            Error e.Duck_db.message
                        | Connect_failed e ->
                            if child_exited pid then
                              Error
                                ("reader exited during \
                                  startup: "
                                ^ e.Duck_db.message)
                            else if
                              Duck_db.monotonic_now () >= deadline
                            then
                              Error
                                ("reader not ready: "
                                ^ e.Duck_db.message)
                            else begin
                              Unix.sleepf 0.01;
                              wait ()
                            end
                      in
                      match wait () with
                      | Ok w -> Ok w
                      | Error msg ->
                          (try Unix.kill pid Sys.sigterm
                           with Unix.Unix_error _ -> ());
                          reap pid;
                          ignore (Duck_db.unlink_stale_socket sock);
                          reader_disabled :=
                            Some (file, exe, generation);
                          record_reader_route file
                            (Printf.sprintf
                               "daemon (reader handshake \
                                failed: %s; fallback)"
                               msg);
                          Error "reader handshake failed"))))

(* Pure snapshot reads, the whole whitelist. *)
let snapshot_op op args =
  match (op, args) with
  | "row_get", _table :: "1" :: _ -> true
  | "row_list", [ _table ] -> true
  | "stats", [] -> true
  | _ -> false

(* Caller holds [mutex].  [None] = not routable here
   (daemon decides, with its own errors); [Some result]
   = the reader answered.  A classified error from the
   reader (no such table, corrupt segment) is the
   answer, exactly as the daemon would give it --
   missing-table creation then rides the daemon write
   path and the next read restarts the worker at the
   new generation.  Only transport failure (crash /
   idle exit) retries: restart once, then fall back. *)
let reader_call_locked db_path sock op args =
  if not (is_auto sock) then begin
    (match Duck_backend.file_of db_path with
     | Some file ->
         record_reader_route file
           "daemon (explicit socket never routes to reader)"
     | None -> ());
    None
  end
  else
    match Duck_backend.file_of db_path with
    | None -> None
    | Some file -> (
        let attempt () =
          match ensure_reader_locked file with
          | Error _ -> `Fallback
          | Ok w -> (
              match
                try Duck_serve.call w.rw_client op args
                with Unix.Unix_error (e, _, _) ->
                  Error
                    (Duck_db.classified Duck_db.Io_error
                       (Unix.error_message e))
              with
              | Error e when e.Duck_db.kind = Duck_db.Io_error ->
                  stop_reader_worker_locked ();
                  `Crashed
              | result -> `Answered result)
        in
        match attempt () with
        | `Answered (Error e)
          when String.length e.Duck_db.message >= 15
               && String.sub e.Duck_db.message 0 15
                  = "no such table: " ->
            (* Schema init is write-side domain semantics:
               the daemon creates the known tables on open,
               a fresh-file reader snapshot has none, and
               the caller's create_table would then fail
               [table exists] against the daemon.  Fall
               back for this read; the daemon's init save
               bumps the generation and the next read
               restarts the worker onto the table. *)
            stop_reader_worker_locked ();
            (match resolve_reader_exe () with
             | Some exe ->
                 reader_disabled :=
                   Some (file, exe, file_generation file)
             | None -> ());
            record_reader_route file
              "daemon (missing table; schema init is \
               daemon-side, reader retries at next \
               generation)";
            None
        | `Answered result -> Some result
        | `Fallback -> None
        | `Crashed -> (
            record_reader_route file
              "reader worker lost (crash or idle exit); \
               restarting once";
            match attempt () with
            | `Answered result -> Some result
            | `Fallback -> None
            | `Crashed ->
                record_reader_route file
                  "daemon (reader worker crashed twice; \
                   fallback)";
                None))

let note_write db_path =
  incr write_generation_counter;
  ignore db_path

let call db_path sock op args =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      if snapshot_op op args then
        match reader_call_locked db_path sock op args with
        | Some result -> result
        | None -> call_locked db_path sock op args
      else
        let result = call_locked db_path sock op args in
        (match result with
         | Ok _ -> note_write db_path
         | Error _ -> ());
        result)

(* Phase 191 explicit cleanup for an auto daemon
   (typically an orphan whose spawning parent died):
   connect to the derived socket and send [shutdown]
   only after hello + identify prove the daemon serves
   exactly [duck_file].  A wrong-db daemon is refused
   and left running; no daemon is an explicit error.
   Success means the socket file is gone (bounded
   wait), not merely that the op was acked. *)
let stop_daemon_file duck_file =
  (* Phase 222: core in Duck_serve; this wrapper keeps
     the client cache/spawned bookkeeping under the
     client mutex, exactly as the phase-191 original. *)
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      Duck_serve.stop_daemon_file_core
        ~before:(fun () -> drop_locked ())
        ~after:(fun sock ->
          spawned :=
            List.filter (fun (s, _) -> s <> sock) !spawned)
        duck_file)

let stop_daemon db_path =
  match Duck_backend.file_of db_path with
  | None ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "no file-backed store, no auto daemon to stop")
  | Some duck_file -> stop_daemon_file duck_file

let batch_fields ops =
  string_of_int (List.length ops)
  :: List.concat_map
       (fun (op, args) ->
         op :: string_of_int (List.length args) :: args)
       ops

let batch db_path sock ops =
  let result = call_daemon db_path sock "batch" (batch_fields ops) in
  (match result with Ok _ -> note_write db_path | Error _ -> ());
  result

(* Run [f] inside a daemon transaction on the cached
   connection: [begin immediate] holds the daemon write
   lock across [f]'s reads and writes; [Ok] commits
   (one save before ack), [Error] or an exception rolls
   back.  The client mutex is held throughout, so no
   other family call can interleave a frame into the
   transaction on the shared connection. *)
let with_txn db_path sock f =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      let call op args = call_locked db_path sock op args in
      match call "begin" [ "immediate" ] with
      | Error _ as e -> e
      | Ok _ -> (
          match
            try f call
            with exn ->
              ignore (call "rollback" []);
              raise exn
          with
          | Ok v -> (
              match call "commit" [] with
              | Ok _ ->
                  note_write db_path;
                  Ok v
              | Error _ as e -> e)
          | Error _ as e ->
              ignore (call "rollback" []);
              e))

(* ---- generic row helpers over a [call] ---- *)

let rows_of_payload = function
  | n :: ncols :: rest -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols
        when n >= 0 && ncols >= 0
             && List.length rest = n * ncols ->
          let rec take k acc fields =
            if k = 0 then (List.rev acc, fields)
            else
              match fields with
              | [] -> (List.rev acc, [])
              | f :: fs -> take (k - 1) (f :: acc) fs
          in
          let rec rows acc fields =
            if fields = [] then Ok (List.rev acc)
            else
              let fields_row, rest = take ncols [] fields in
              match Duck_serve.cells_of_fields fields_row with
              | Ok cells -> rows (cells :: acc) rest
              | Error _ as e -> e
          in
          rows [] rest
      | _ ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed row_list reply"))
  | _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed row_list reply")

(* Whole table, creating it with [columns] first when
   the daemon file does not have it yet (embedded
   init_tables parity).  Only the exact no-such-table
   refusal triggers creation; corrupt/io kinds pass
   through.  Inside [with_txn] the create is part of
   the transaction; outside, it is its own write op. *)
let list_rows (call : call) table columns =
  match call "row_list" [ table ] with
  | Ok payload -> rows_of_payload payload
  | Error e when e.Duck_db.message = "no such table: " ^ table -> (
      match call "create_table" (table :: columns) with
      | Ok _ -> (
          match call "row_list" [ table ] with
          | Ok payload -> rows_of_payload payload
          | Error _ as e -> e)
      | Error _ as e -> e)
  | Error _ as e -> e

(* Phase 194 keyed reads: one row / a few key tuples
   instead of the whole table.  Same missing-table
   creation parity as [list_rows]; a missing key is
   [Ok None], never a fabricated row. *)
let get_row (call : call) table columns pairs =
  let args =
    table :: string_of_int (List.length pairs)
    :: List.concat_map
         (fun (col, cell) ->
           [ col; Duck_serve.cell_to_field cell ])
         pairs
  in
  let decode = function
    | [ "0" ] -> Ok None
    | "1" :: ncols :: cells -> (
        match int_of_string_opt ncols with
        | Some ncols when ncols >= 0 && List.length cells = ncols ->
            Result.map Option.some
              (Duck_serve.cells_of_fields cells)
        | _ ->
            Error
              (Duck_db.classified Duck_db.Other_error
                 "malformed row_get reply"))
    | _ ->
        Error
          (Duck_db.classified Duck_db.Other_error
             "malformed row_get reply")
  in
  match call "row_get" args with
  | Ok payload -> decode payload
  | Error e when e.Duck_db.message = "no such table: " ^ table -> (
      match call "create_table" (table :: columns) with
      | Ok _ -> (
          match call "row_get" args with
          | Ok payload -> decode payload
          | Error _ as e -> e)
      | Error _ as e -> e)
  | Error _ as e -> e

let get_rows_many (call : call) table columns key_cols tuples =
  let args =
    table :: string_of_int (List.length key_cols)
    :: key_cols
    @ string_of_int (List.length tuples)
      :: List.concat_map (List.map Duck_serve.cell_to_field) tuples
  in
  let malformed =
    Error
      (Duck_db.classified Duck_db.Other_error
         "malformed row_get_many reply")
  in
  let decode = function
    | n :: ncols :: rest -> (
        match (int_of_string_opt n, int_of_string_opt ncols) with
        | Some n, Some ncols
          when n = List.length tuples && ncols >= 0 ->
            let rec go acc fields k =
              if k = 0 then
                if fields = [] then Ok (List.rev acc)
                else malformed
              else
                match fields with
                | "0" :: fields -> go (None :: acc) fields (k - 1)
                | "1" :: fields ->
                    let rec take j acc = function
                      | [] -> (List.rev acc, [])
                      | x :: xs ->
                          if j = 0 then (List.rev acc, x :: xs)
                          else take (j - 1) (x :: acc) xs
                    in
                    let cells, fields = take ncols [] fields in
                    if List.length cells <> ncols then malformed
                    else
                      (match Duck_serve.cells_of_fields cells with
                       | Ok cells ->
                           go (Some cells :: acc) fields (k - 1)
                       | Error _ as e -> e)
                | _ -> malformed
            in
            go [] rest n
        | _ -> malformed)
    | _ -> malformed
  in
  match call "row_get_many" args with
  | Ok payload -> decode payload
  | Error e when e.Duck_db.message = "no such table: " ^ table -> (
      match call "create_table" (table :: columns) with
      | Ok _ -> (
          match call "row_get_many" args with
          | Ok payload -> decode payload
          | Error _ as e -> e)
      | Error _ as e -> e)
  | Error _ as e -> e

let replace_op table key_cols cells =
  ( "row_replace",
    table :: string_of_int (List.length key_cols) :: key_cols
    @ List.map Duck_serve.cell_to_field cells )

let put_op table cells =
  ("row_put", table :: List.map Duck_serve.cell_to_field cells)

let delete_keys_op table pairs =
  ( "row_delete_keys",
    table :: string_of_int (List.length pairs)
    :: List.concat_map
         (fun (col, cell) -> [ col; Duck_serve.cell_to_field cell ])
         pairs )

(* One batch frame; returns each sub-op's payload. *)
let apply_ops (call : call) ops =
  match ops with
  | [] -> Ok []
  | _ -> (
      match call "batch" (batch_fields ops) with
      | Error _ as e -> e
      | Ok payload -> (
          match payload with
          | n :: rest when int_of_string_opt n = Some (List.length ops)
            ->
              let rec go acc = function
                | [] -> Ok (List.rev acc)
                | len :: fields -> (
                    match int_of_string_opt len with
                    | Some len when len >= 0
                                    && List.length fields >= len ->
                        let rec take k acc = function
                          | [] -> (List.rev acc, [])
                          | x :: xs ->
                              if k = 0 then (List.rev acc, x :: xs)
                              else take (k - 1) (x :: acc) xs
                        in
                        let payload, rest = take len [] fields in
                        go (payload :: acc) rest
                    | _ ->
                        Error
                          (Duck_db.classified Duck_db.Other_error
                             "malformed batch reply"))
              in
              go [] rest
          | _ ->
              Error
                (Duck_db.classified Duck_db.Other_error
                   "malformed batch reply")))

let count_of_payload = function
  | [ n ] -> int_of_string_opt n
  | _ -> None

(* Phase 185 shared family helpers: parsed whole-table
   rows, the FK parent pre-check (embedded message, a
   corrupt parent surfaces its classified error from the
   list), and one-batch application. *)
let rows (call : call) table columns parse =
  Result.map (List.filter_map parse) (list_rows call table columns)

(* Phase 194: parsed single-row / few-key reads.  A
   present row that fails [parse] reads as absent,
   matching the old rows+find_opt shape (filter_map
   dropped it before the find). *)
let get (call : call) table columns pairs parse =
  Result.map
    (function Some cells -> parse cells | None -> None)
    (get_row call table columns pairs)

let get_many (call : call) table columns key_cols tuples parse =
  Result.map
    (List.map (function Some cells -> parse cells | None -> None))
    (get_rows_many call table columns key_cols tuples)

(* Phase 194: the FK parent pre-check is a single-key
   read on the parent's first column (the column the
   old whole-table scan compared), so it rides
   [row_get]; embedded message and corrupt-parent
   classified passthrough unchanged. *)
let fk (call : call) ~table ~column ~parent ~parent_columns id =
  match parent_columns with
  | [] -> Duck_db.fk_error_classified table column parent
  | key_col :: _ -> (
      match
        get_row call parent parent_columns
          [ (key_col, Duck_db.Text id) ]
      with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None -> Duck_db.fk_error_classified table column parent)

let apply (call : call) ops =
  Result.map (fun _ -> ()) (apply_ops call ops)

let apply_count (call : call) ops =
  match apply_ops call ops with
  | Error _ as e -> e
  | Ok [ payload ] -> (
      match count_of_payload payload with
      | Some n -> Ok n
      | None ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed delete reply"))
  | Ok _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed delete reply")

(* Phase 195: FTS thin-client helpers over the daemon
   ops (Duck_fts is the embedded twin with identical
   bm25 semantics).  [fts_search] scores are positive
   bm25 magnitudes, [fts_bm25] sqlite-signed bm25;
   both in bm25 order. *)
let fts_hits_of_payload = function
  | n :: ncols :: rest -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols
        when n >= 0 && ncols >= 0
             && List.length rest = n * (ncols + 1) ->
          let rec go acc = function
            | [] -> Ok (List.rev acc)
            | score :: fields -> (
                let rec take k acc rest =
                  if k = 0 then (List.rev acc, rest)
                  else
                    match rest with
                    | [] -> (List.rev acc, [])
                    | f :: fs -> take (k - 1) (f :: acc) fs
                in
                let row_fields, rest = take ncols [] fields in
                match
                  ( float_of_string_opt score,
                    Duck_serve.cells_of_fields row_fields )
                with
                | Some score, Ok cells ->
                    go ((score, cells) :: acc) rest
                | _ ->
                    Error
                      (Duck_db.classified Duck_db.Other_error
                         "malformed fts reply"))
          in
          go [] rest
      | _ ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed fts reply"))
  | _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed fts reply")

let fts_search (call : call) name query limit =
  match call "fts_search" [ name; query; string_of_int limit ] with
  | Error _ as e -> e
  | Ok payload -> fts_hits_of_payload payload

let fts_bm25 (call : call) name query limit =
  match call "fts_bm25" [ name; query; string_of_int limit ] with
  | Error _ as e -> e
  | Ok payload -> fts_hits_of_payload payload

let fts_create (call : call) name table column =
  Result.map (fun _ -> ()) (call "fts_create" [ name; table; column ])

(* Phase 203: multi-column registration and weighted
   bm25 over the same daemon ops. *)
let fts_create_columns (call : call) name table columns =
  fts_create call name table (String.concat "," columns)

(* Phase 206: tokenizer-selecting registration over
   the [fts_create] fourth argument ([porter] /
   [unicode61] specs, phase 207 [ascii] /
   [trigram], phase 208 unicode61 options
   ([remove_diacritics 0] / [categories 'L*'] /
   [tokenchars '-'] and combinations) too; the
   tokenizer-less helpers
   keep an existing index's tokenizer).  Phase
   215: bare [unicode61] / [porter] specs (and a
   tokenizer-less create of a new index) are
   sqlite's rd1 default; a pre-215 legacy index
   keeps rd2 and reports it explicitly in
   [fts_stats]. *)
let fts_create_tokenizer (call : call) name table column tokenizer =
  Result.map
    (fun _ -> ())
    (call "fts_create" [ name; table; column; tokenizer ])

let fts_create_columns_tokenizer (call : call) name table columns
    tokenizer =
  fts_create_tokenizer call name table
    (String.concat "," columns) tokenizer

let fts_weights_arg weights =
  String.concat "," (List.map (Printf.sprintf "%.17g") weights)

let fts_search_weights (call : call) name query limit weights =
  match
    call "fts_search"
      [ name; query; string_of_int limit; fts_weights_arg weights ]
  with
  | Error _ as e -> e
  | Ok payload -> fts_hits_of_payload payload

let fts_bm25_weights (call : call) name query limit weights =
  match
    call "fts_bm25"
      [ name; query; string_of_int limit; fts_weights_arg weights ]
  with
  | Error _ as e -> e
  | Ok payload -> fts_hits_of_payload payload

(* Phase 205: snippet/highlight helpers over the
   daemon ops; hits are (sqlite-signed score, row,
   text) in bm25 order, column indexes are
   indexed-column indexes (negative snippet column
   picks the best column, out-of-range highlight
   column yields empty text). *)
let fts_text_hits_of_payload = function
  | n :: ncols :: rest -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols
        when n >= 0 && ncols >= 0
             && List.length rest = n * (ncols + 2) ->
          let rec go acc = function
            | [] -> Ok (List.rev acc)
            | score :: fields -> (
                let rec take k acc rest =
                  if k = 0 then (List.rev acc, rest)
                  else
                    match rest with
                    | [] -> (List.rev acc, [])
                    | f :: fs -> take (k - 1) (f :: acc) fs
                in
                let row_fields, rest = take ncols [] fields in
                match rest with
                | text :: rest -> (
                    match
                      ( float_of_string_opt score,
                        Duck_serve.cells_of_fields row_fields )
                    with
                    | Some score, Ok cells ->
                        go ((score, cells, text) :: acc) rest
                    | _ ->
                        Error
                          (Duck_db.classified Duck_db.Other_error
                             "malformed fts reply"))
                | [] ->
                    Error
                      (Duck_db.classified Duck_db.Other_error
                         "malformed fts reply"))
          in
          go [] rest
      | _ ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed fts reply"))
  | _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed fts reply")

let fts_snippet (call : call) name query limit col open_mark
    close_mark ellipsis tokens =
  match
    call "fts_snippet"
      [ name; query; string_of_int limit; string_of_int col;
        open_mark; close_mark; ellipsis; string_of_int tokens ]
  with
  | Error _ as e -> e
  | Ok payload -> fts_text_hits_of_payload payload

let fts_highlight (call : call) name query limit col open_mark
    close_mark =
  match
    call "fts_highlight"
      [ name; query; string_of_int limit; string_of_int col;
        open_mark; close_mark ]
  with
  | Error _ as e -> e
  | Ok payload -> fts_text_hits_of_payload payload

let fts_drop (call : call) name =
  match call "fts_drop" [ name ] with
  | Ok [ n ] -> (
      match int_of_string_opt n with
      | Some n -> Ok n
      | None ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed fts reply"))
  | Ok _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed fts reply")
  | Error _ as e -> e

let fts_list (call : call) =
  match call "fts_list" [] with
  | Error _ as e -> e
  | Ok (n :: rest) -> (
      match int_of_string_opt n with
      | Some n when List.length rest = n * 3 ->
          let rec go acc = function
            | name :: table :: column :: rest ->
                go ((name, table, column) :: acc) rest
            | _ -> List.rev acc
          in
          Ok (go [] rest)
      | _ ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed fts reply"))
  | Ok [] ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed fts reply")

let fts_stats (call : call) name =
  match call "fts_stats" [ name ] with
  | Error _ as e -> e
  | Ok
      (docs :: terms :: added :: removed :: source :: persisted
       :: rest) -> (
      (* phase 206 appends the tokenizer; the old
         six-field payload comes from a pre-206
         daemon whose only tokenizer was the bare
         rd2 default, so it reads as the legacy
         explicit-rd2 form (phase 215), not the
         new bare rd1 [Unicode61] *)
      let tokenizer =
        match rest with
        | [] -> Ok Duck_fts.legacy_unicode61
        | [ spec ] -> Duck_fts.tokenizer_of_string spec
        | _ ->
            Error
              (Duck_db.classified Duck_db.Other_error
                 "malformed fts reply")
      in
      match
        ( int_of_string_opt docs, int_of_string_opt terms,
          int_of_string_opt added, int_of_string_opt removed,
          tokenizer )
      with
      | ( Some docs, Some terms, Some last_added,
          Some last_removed, Ok tokenizer ) ->
          Ok
            { Duck_fts.tokenizer; docs; terms; last_added;
              last_removed; source;
              persisted = persisted = "1" }
      | _ ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed fts reply"))
  | Ok _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed fts reply")

(* Phase 196: batch existence / row-hash helpers over
   the daemon ops [row_exists_many] / [lookup_many] /
   [list_key_hashes] (core semantics in Duck_lookup),
   with the same missing-table creation parity as
   [get_rows_many]: only the exact no-such-table
   refusal creates the table with [columns] and
   retries, so a fresh table reads all-absent / total
   0 instead of erroring; corrupt/io kinds pass
   through.  The [*_embedded] twins run the same
   Duck_lookup core directly on an embedded db (off
   mode) with the same missing-table creation, so
   both paths answer identically; the caller owns
   saving the embedded db. *)
let malformed_lookup =
  Error
    (Duck_db.classified Duck_db.Other_error "malformed lookup reply")

let with_table_creation (call : call) table columns run =
  match run () with
  | Error e when e.Duck_db.message = "no such table: " ^ table -> (
      match call "create_table" (table :: columns) with
      | Ok _ -> run ()
      | Error _ as e -> e)
  | result -> result

let lookup_args table key_cols tuples =
  table :: string_of_int (List.length key_cols)
  :: key_cols
  @ string_of_int (List.length tuples)
    :: List.concat_map (List.map Duck_serve.cell_to_field) tuples

let exists_many (call : call) table columns key_cols tuples =
  let decode = function
    | n :: flags
      when int_of_string_opt n = Some (List.length tuples)
           && List.length flags = List.length tuples
           && List.for_all (fun f -> f = "0" || f = "1") flags ->
        Ok (List.map (fun f -> f = "1") flags)
    | _ -> malformed_lookup
  in
  with_table_creation call table columns (fun () ->
      match
        call "row_exists_many" (lookup_args table key_cols tuples)
      with
      | Ok payload -> decode payload
      | Error _ as e -> e)

let lookup_many (call : call) table columns key_cols tuples =
  let decode = function
    | n :: rest when int_of_string_opt n = Some (List.length tuples) ->
        let rec go acc fields k =
          if k = 0 then
            if fields = [] then Ok (List.rev acc)
            else malformed_lookup
          else
            match fields with
            | "0" :: fields -> go (None :: acc) fields (k - 1)
            | "1" :: hash :: fields ->
                go (Some hash :: acc) fields (k - 1)
            | _ -> malformed_lookup
        in
        go [] rest (List.length tuples)
    | _ -> malformed_lookup
  in
  with_table_creation call table columns (fun () ->
      match call "lookup_many" (lookup_args table key_cols tuples) with
      | Ok payload -> decode payload
      | Error _ as e -> e)

let list_key_hashes (call : call) table columns key_cols
    ?(offset = 0) ?(limit = Duck_lookup.max_page) () =
  let args =
    table :: string_of_int (List.length key_cols)
    :: key_cols
    @ [ string_of_int offset; string_of_int limit ]
  in
  let decode = function
    | total :: returned :: nkeys :: rest -> (
        match
          ( int_of_string_opt total, int_of_string_opt returned,
            int_of_string_opt nkeys )
        with
        | Some total, Some returned, Some nkeys
          when total >= 0 && returned >= 0
               && nkeys = List.length key_cols
               && List.length rest = returned * (nkeys + 1) ->
            let rec go acc fields k =
              if k = 0 then Ok (total, List.rev acc)
              else
                let rec take j acc = function
                  | [] -> (List.rev acc, [])
                  | x :: xs ->
                      if j = 0 then (List.rev acc, x :: xs)
                      else take (j - 1) (x :: acc) xs
                in
                let key_fields, rest = take nkeys [] fields in
                (match rest with
                 | hash :: rest -> (
                     match
                       Duck_serve.cells_of_fields key_fields
                     with
                     | Ok key_cells ->
                         go ((key_cells, hash) :: acc) rest (k - 1)
                     | Error _ as e -> e)
                 | [] -> malformed_lookup)
            in
            go [] rest returned
        | _ -> malformed_lookup)
    | _ -> malformed_lookup
  in
  with_table_creation call table columns (fun () ->
      match call "list_key_hashes" args with
      | Ok payload -> decode payload
      | Error _ as e -> e)

let ensure_table_embedded db table columns =
  if Duck_db.table_columns db table <> None then Ok ()
  else Duck_db.create_table_classified db table columns

let exists_many_embedded db table columns key_cols tuples =
  match ensure_table_embedded db table columns with
  | Error _ as e -> e
  | Ok () -> Duck_lookup.exists_many db table key_cols tuples

let lookup_many_embedded db table columns key_cols tuples =
  match ensure_table_embedded db table columns with
  | Error _ as e -> e
  | Ok () -> Duck_lookup.lookup_many db table key_cols tuples

let list_key_hashes_embedded db table columns key_cols
    ?(offset = 0) ?(limit = Duck_lookup.max_page) () =
  match ensure_table_embedded db table columns with
  | Error _ as e -> e
  | Ok () ->
      Duck_lookup.list_key_hashes db table key_cols ~offset ~limit

(* Phase 210: attach/detach helpers (see header).
   Payloads: attach/detach/save_schema/qualified
   writes answer []; [attached] answers
   [n; (name; path; ro01)...]; [row_list_qualified]
   answers the row_list shape.  Malformed replies are
   [other], classified daemon errors pass through. *)
let malformed_attach =
  Error
    (Duck_db.classified Duck_db.Other_error
       "malformed attach reply")

let attach (call : call) ~name ~path ?(read_only = false) () =
  let path =
    if Filename.is_relative path then
      Filename.concat (Sys.getcwd ()) path
    else path
  in
  match
    call "attach"
      [ name; path; if read_only then "ro" else "rw" ]
  with
  | Ok [] -> Ok ()
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let detach (call : call) ~name =
  match call "detach" [ name ] with
  | Ok [] -> Ok ()
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let attached (call : call) =
  match call "attached" [] with
  | Ok (n :: rest) -> (
      match int_of_string_opt n with
      | Some n when n >= 0 && List.length rest = n * 3 ->
          let rec go acc = function
            | name :: path :: ro :: tl ->
                go ((name, path, ro = "1") :: acc) tl
            | _ -> List.rev acc
          in
          Ok (go [] rest)
      | _ -> malformed_attach)
  | Ok [] -> malformed_attach
  | Error _ as e -> e

let save_schema (call : call) ~name =
  match call "save_schema" [ name ] with
  | Ok [] -> Ok ()
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let create_table_qualified (call : call) qualified columns =
  match call "create_table_qualified" (qualified :: columns) with
  | Ok [] -> Ok ()
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let put_qualified_op qualified cells =
  ( "row_put_qualified",
    qualified :: List.map Duck_serve.cell_to_field cells )

let row_put_qualified (call : call) qualified cells =
  let op, args = put_qualified_op qualified cells in
  match call op args with
  | Ok [] -> Ok ()
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let list_rows_qualified (call : call) qualified =
  match call "row_list_qualified" [ qualified ] with
  | Ok payload -> rows_of_payload payload
  | Error _ as e -> e

(* Phase 211: qualified get/replace/delete helpers.
   [get_row_qualified] answers [Ok None] for an absent
   row, never a fabricated one; the deletes answer the
   removed-row count.  Op constructors ride [apply] /
   batch exactly as [replace_op] / [delete_keys_op]. *)
(* Phase 219 streaming whole-table fold over the daemon:
   rows arrive in bounded chunk frames and are folded one
   at a time, so neither daemon nor client retains the
   table (the [list_rows] list is only built when a caller
   asks for it).  Missing-table creation parity with
   [list_rows].  An old daemon without the stream op
   answers [unknown op] before any chunk; that is the
   negotiation signal to fall back to [list_rows] and fold
   the list (same semantics, old residency).  A classified
   error after some chunks (corrupt later segment) returns
   that error with [f] already applied to the prefix --
   sqlite mid-scan shape; callers needing all-or-nothing
   keep [list_rows]. *)
(* Phase 228: [fold_rows] is a pure snapshot list, so
   it streams from the reader worker when routable.
   Transport failure before any row was folded restarts
   the worker once / falls back to the daemon; failure
   after rows were folded returns the error with the
   prefix applied (never re-folded, so [f] side
   effects cannot double). *)
let reader_fold_locked db_path sock table init f =
  if not (is_auto sock) then None
  else
    match Duck_backend.file_of db_path with
    | None -> None
    | Some file -> (
        let attempt () =
          match ensure_reader_locked file with
          | Error _ -> `Fallback
          | Ok w ->
              let folded = ref 0 in
              let f' acc row =
                incr folded;
                f acc row
              in
              (match
                 try
                   Duck_serve.call_stream w.rw_client
                     "row_list_stream" [ table ] init f'
                 with Unix.Unix_error (e, _, _) ->
                   Error
                     (Duck_db.classified Duck_db.Io_error
                        (Unix.error_message e))
               with
               | Error e
                 when e.Duck_db.kind = Duck_db.Io_error
                      && !folded = 0 ->
                   stop_reader_worker_locked ();
                   `Crashed
               | result -> `Answered result)
        in
        match attempt () with
        | `Answered (Error e)
          when String.length e.Duck_db.message >= 15
               && String.sub e.Duck_db.message 0 15
                  = "no such table: " ->
            stop_reader_worker_locked ();
            (match resolve_reader_exe () with
             | Some exe ->
                 reader_disabled :=
                   Some (file, exe, file_generation file)
             | None -> ());
            record_reader_route file
              "daemon (missing table fold; schema init is \
               daemon-side, reader retries at next \
               generation)";
            None
        | `Answered result -> Some result
        | `Fallback -> None
        | `Crashed -> (
            record_reader_route file
              "reader worker lost during fold; restarting once";
            match attempt () with
            | `Answered result -> Some result
            | `Fallback -> None
            | `Crashed ->
                record_reader_route file
                  "daemon (reader worker crashed twice during \
                   fold; fallback)";
                None))

let fold_rows db_path sock table columns init f =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      let stream () =
        match reader_fold_locked db_path sock table init f with
        | Some result -> result
        | None ->
            with_client_locked db_path sock (fun client ->
                Duck_serve.call_stream client "row_list_stream"
                  [ table ] init f)
      in
      match stream () with
      | Error e
        when e.Duck_db.message = "no such table: " ^ table -> (
          match
            call_locked db_path sock "create_table"
              (table :: columns)
          with
          | Ok _ -> stream ()
          | Error _ as e -> e)
      | Error e
        when e.Duck_db.message = "unknown op: row_list_stream" ->
          Result.map
            (fun rows -> List.fold_left f init rows)
            (list_rows (call_locked db_path sock) table columns)
      | result -> result)

let fold_rows_qualified db_path sock qualified init f =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      match
        with_client_locked db_path sock (fun client ->
            Duck_serve.call_stream client
              "row_list_qualified_stream" [ qualified ] init f)
      with
      | Error e
        when e.Duck_db.message
             = "unknown op: row_list_qualified_stream" ->
          Result.map
            (fun rows -> List.fold_left f init rows)
            (list_rows_qualified (call_locked db_path sock)
               qualified)
      | result -> result)

(* Embedded twins (off mode): same fold over the embedded
   db, table created first when missing. *)
let fold_rows_embedded db table columns init f =
  match
    if Duck_db.table_columns db table <> None then Ok ()
    else Duck_db.create_table_classified db table columns
  with
  | Error _ as e -> e
  | Ok () -> Duck_db.fold_rows_classified db table init f

let fold_rows_qualified_embedded db qualified init f =
  Duck_db.fold_rows_qualified_classified db qualified init f

let get_row_qualified (call : call) qualified pairs =
  let args =
    qualified :: string_of_int (List.length pairs)
    :: List.concat_map
         (fun (col, cell) ->
           [ col; Duck_serve.cell_to_field cell ])
         pairs
  in
  match call "row_get_qualified" args with
  | Ok [ "0" ] -> Ok None
  | Ok ("1" :: ncols :: cells) -> (
      match int_of_string_opt ncols with
      | Some ncols when ncols >= 0 && List.length cells = ncols ->
          Result.map Option.some (Duck_serve.cells_of_fields cells)
      | _ -> malformed_attach)
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let replace_qualified_op qualified key_cols cells =
  ( "row_replace_qualified",
    qualified :: string_of_int (List.length key_cols) :: key_cols
    @ List.map Duck_serve.cell_to_field cells )

let row_replace_qualified (call : call) qualified key_cols cells =
  let op, args = replace_qualified_op qualified key_cols cells in
  match call op args with
  | Ok [] -> Ok ()
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let delete_keys_qualified_op qualified pairs =
  ( "row_delete_keys_qualified",
    qualified :: string_of_int (List.length pairs)
    :: List.concat_map
         (fun (col, cell) -> [ col; Duck_serve.cell_to_field cell ])
         pairs )

let count_reply = function
  | Ok [ n ] -> (
      match int_of_string_opt n with
      | Some n -> Ok n
      | None -> malformed_attach)
  | Ok _ -> malformed_attach
  | Error _ as e -> e

let row_delete_keys_qualified (call : call) qualified pairs =
  let op, args = delete_keys_qualified_op qualified pairs in
  count_reply (call op args)

let delete_qualified_op qualified key_column key =
  ( "row_delete_qualified",
    [ qualified; key_column; Duck_serve.cell_to_field key ] )

let row_delete_qualified (call : call) qualified key_column key =
  let op, args = delete_qualified_op qualified key_column key in
  count_reply (call op args)

(* Embedded twins: same semantics directly on an
   embedded db (off mode); the caller owns saving
   main, attached files save at [save_schema_embedded]
   / [detach_embedded] exactly as embedded.  Phase 212:
   attach is sealed-aware exactly as the daemon op --
   the embedded main has no sealed session, so the
   factor source is the operator environment / key file
   read at attach time (the daemon reads its config
   once at startup instead), the mount header is
   authoritative, and a declared mode must match it. *)
let attach_embedded db ~name ~path ?read_only () =
  match Duck_sealed.factors_of_env () with
  | Error _ as e -> e
  | Ok factors ->
      Duck_sealed.attach_mount db ~factors ~name ~path ?read_only ()

let detach_embedded db ~name =
  Duck_db.detach_db_classified db ~name

let attached_embedded db =
  List.map
    (fun m ->
      ( m.Duck_db.att_name, m.Duck_db.att_path,
        m.Duck_db.att_read_only ))
    (Duck_db.attached_databases db)

let save_schema_embedded db ~name =
  Duck_db.save_schema_classified db ~name

(* Phase 214: embedded twin of the daemon commit -- main
   plus every writable mount saved as one cross-file
   two-phase commit (intent log + recovery on reopen),
   exactly the daemon's save-before-ack.  The embedded
   main is plaintext here (a sealed main lives behind
   the daemon / Duck_sealed session), mounts may be
   sealed through [attach_embedded]. *)
let save_all_embedded db ~main_path =
  Duck_db.save_all_classified db ~main_path ~main_opaque:false
    ~main_flush:(fun () -> Duck_db.save_classified db main_path)

let create_table_qualified_embedded db qualified columns =
  Duck_db.create_table_qualified_classified db qualified columns

let row_put_qualified_embedded db qualified cells =
  Duck_db.insert_qualified_classified db qualified cells

let list_rows_qualified_embedded db qualified =
  Duck_db.select_all_qualified_classified db qualified

let get_row_qualified_embedded db qualified pairs =
  Duck_db.get_row_qualified_classified db qualified pairs

let row_replace_qualified_embedded db qualified key_cols cells =
  Duck_db.replace_qualified_classified db qualified key_cols cells

let row_delete_keys_qualified_embedded db qualified pairs =
  Duck_db.delete_keys_qualified_classified db qualified pairs

let row_delete_qualified_embedded db qualified key_column key =
  Duck_db.delete_by_key_qualified_classified db qualified key_column
    key

(* Phase 222: register the wrapped stop so Duck_cli
   reaches it in processes that link the client
   (embedded ococ); the standalone duck binary links
   no client and Duck_serve runs the core directly. *)
let () = Duck_serve.stop_daemon_hook := Some stop_daemon_file
