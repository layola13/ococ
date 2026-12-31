(* Cross-process execution ownership for a session.

   The original runs execution in one background server process:
   every TUI is a client, so two terminals opening the same
   session share one execution and closing a terminal does not
   interrupt it. This replica drives turns in the TUI process
   itself, so ownership has to be explicit across processes:

   - While a turn drives, the owning process holds an flock on
     state/session-locks/<session>.lock. The lock dies with the
     process (close terminal, crash, SIGKILL), which is exactly
     the signal that distinguishes a live foreign turn from a
     stale claim left by a dead process.
   - The durable claim itself is session_v2.time_suspended, as in
     the original store.claim/release: set when execution starts,
     released by terminal settlement, preserved across shutdown
     so the next start resumes the interrupted turn.

   A second terminal switching to a foreign-owned session must
   not drive it concurrently (two drivers persist divergent
   histories under colliding message seqs and silently lose
   turns) and must not materialize a fresh session over it. It
   views the persisted history, shows busy, refreshes while the
   owner runs, and queues prompts until ownership frees. *)

let mutex = Mutex.create ()
let held : (string, Unix.file_descr * int ref) Hashtbl.t = Hashtbl.create 8

let lock_dir () =
  Filename.concat (Platform.Paths.current ()).Platform.Paths.state
    "session-locks"

let sanitize id =
  String.map
    (fun c ->
      if
        (c >= 'a' && c <= 'z')
        || (c >= 'A' && c <= 'Z')
        || (c >= '0' && c <= '9')
        || c = '_' || c = '-'
      then c
      else '_')
    id

let lock_path id = Filename.concat (lock_dir ()) (sanitize id ^ ".lock")

(* Cross-process interrupt request flag: SIGUSR1 alone proved
   unreliable in the field (owner main thread blocked in select/
   read defers the OCaml handler; Windows has no SIGUSR1 at all),
   so the requester also drops this file and the owner polls it
   from its drive poller. Content: "<requester-pid> <unix-time>". *)
let interrupt_path id =
  Filename.concat (lock_dir ()) (sanitize id ^ ".interrupt")

(* Kill-current-session request flag (user addition 2026-12-31
   /kill-currentsession): like the interrupt flag, plus the
   requester escalates to TERM if the owner does not release. *)
let kill_path id =
  Filename.concat (lock_dir ()) (sanitize id ^ ".kill")

let clear_interrupt id =
  try Unix.unlink (interrupt_path id) with _ -> ()

let clear_kill id = try Unix.unlink (kill_path id) with _ -> ()

(* Process start time (clock ticks since boot, /proc/<pid>/stat
   field 22) so a recycled pid is never mistaken for the lock
   owner. None on Windows / unreadable /proc: identity then
   degrades to pid-only, and TERM escalation still requires the
   pid to hold the lock at signal time. *)
let process_start_time pid =
  try
    let ic = open_in (Printf.sprintf "/proc/%d/stat" pid) in
    (* /proc files report length 0: read a line, not a length *)
    let text = try input_line ic with _ -> "" in
    close_in ic;
    (* comm may contain spaces/parens: fields after the last ')' *)
    match String.rindex_opt text ')' with
    | None -> None
    | Some close ->
        let rest =
          String.sub text (close + 1) (String.length text - close - 1)
        in
        let fields =
          String.split_on_char ' ' (String.trim rest)
          |> List.filter (fun s -> s <> "")
        in
        (* rest starts at field 3 (state); starttime is field 22 *)
        (match List.nth_opt fields (22 - 3) with
         | Some value -> int_of_string_opt value
         | None -> None)
  with _ -> None

let interrupt_requested id ~since =
  try
    let ic = open_in (interrupt_path id) in
    let text =
      try really_input_string ic (in_channel_length ic) with _ -> ""
    in
    close_in ic;
    match String.split_on_char ' ' (String.trim text) with
    | [ _pid; at ] -> (
        match float_of_string_opt at with
        | Some at -> at >= since -. 1.
        | None -> true)
    | _ -> true
  with _ -> false

let kill_requested id ~since =
  try
    let ic = open_in (kill_path id) in
    let text =
      try really_input_string ic (in_channel_length ic) with _ -> ""
    in
    close_in ic;
    match String.split_on_char ' ' (String.trim text) with
    | [ _pid; at ] -> (
        match float_of_string_opt at with
        | Some at -> at >= since -. 1.
        | None -> true)
    | _ -> true
  with _ -> false

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "." || Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755
      with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go dir

let open_lock id =
  mkdir_p (lock_dir ());
  Unix.openfile (lock_path id)
    [ Unix.O_CREAT; Unix.O_RDWR; Unix.O_CLOEXEC ]
    0o600

let try_lock fd =
  try
    Unix.lockf fd Unix.F_TLOCK 0;
    true
  with Unix.Unix_error ((Unix.EACCES | Unix.EAGAIN), _, _) -> false

(* Acquire ownership for this process. [false] means another
   process is driving the session right now. Re-entrant for
   nested drives of the same session in this process. *)
let acquire id =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      match Hashtbl.find_opt held id with
      | Some (_, depth) ->
          incr depth;
          true
      | None -> (
          try
            let fd = open_lock id in
            if try_lock fd then begin
              (try
                 ignore (Unix.lseek fd 0 Unix.SEEK_SET);
                 ignore (Unix.ftruncate fd 0);
                 let pid = Unix.getpid () in
                 let identity =
                   match process_start_time pid with
                   | Some start -> Printf.sprintf "%d %d" pid start
                   | None -> string_of_int pid
                 in
                 ignore
                   (Unix.write_substring fd identity 0
                      (String.length identity))
               with _ -> ());
              clear_interrupt id;
              clear_kill id;
              Hashtbl.replace held id (fd, ref 1);
              true
            end
            else begin
              Unix.close fd;
              false
            end
          with _ ->
            (* Locking unavailable (read-only state dir, exotic
               fs): fall back to process-local ownership rather
               than refusing to run at all. *)
            true))

let release id =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      match Hashtbl.find_opt held id with
      | Some (fd, depth) ->
          decr depth;
          if !depth <= 0 then begin
            Hashtbl.remove held id;
            (try Unix.lockf fd Unix.F_ULOCK 0 with _ -> ());
            (try Unix.close fd with _ -> ())
          end
      | None -> ())

let owned_by_self id =
  Mutex.lock mutex;
  let owned = Hashtbl.mem held id in
  Mutex.unlock mutex;
  owned

let foreign_cache : (string, float * bool) Hashtbl.t = Hashtbl.create 8

(* Another process is driving this session right now. Cached
   briefly: tab status asks per frame. *)
let rec foreign_active id =
  if owned_by_self id then false
  else
    let now = Unix.gettimeofday () in
    match Hashtbl.find_opt foreign_cache id with
    | Some (at, value) when now -. at < 0.5 -> value
    | _ ->
        let value = foreign_active_uncached id in
        Hashtbl.replace foreign_cache id (now, value);
        value

and foreign_active_uncached id =
    try
      let fd = open_lock id in
      if try_lock fd then begin
        (try Unix.lockf fd Unix.F_ULOCK 0 with _ -> ());
        Unix.close fd;
        false
      end
      else begin
        Unix.close fd;
        true
      end
    with _ -> false

(* The identity the owner wrote into the lock file at acquire
   time: "<pid> <starttime>", or bare "<pid>" from older builds
   and on Windows. *)
let owner_identity id =
  try
    let ic = open_in (lock_path id) in
    let text =
      try really_input_string ic (in_channel_length ic)
      with _ -> ""
    in
    close_in ic;
    match
      String.split_on_char ' ' (String.trim text)
      |> List.filter (fun s -> s <> "")
    with
    | pid :: rest -> (
        match int_of_string_opt pid with
        | Some pid when pid > 1 ->
            let start =
              match rest with
              | value :: _ -> int_of_string_opt value
              | [] -> None
            in
            Some (pid, start)
        | _ -> None)
    | [] -> None
  with _ -> None

let owner_pid id = Option.map fst (owner_identity id)

(* The recorded owner is still the same process instance:
   pid alive with the same start time (when recorded). A
   recycled pid fails this and must never be signalled. *)
let owner_identity_valid (pid, start) =
  match start with
  | None -> true (* pid-only identity: lock-hold check gates *)
  | Some start -> process_start_time pid = Some start

(* Ask the foreign owner to interrupt its turn, the replica
   equivalent of the original's shared-server session.interrupt
   from any terminal: without it a reopened terminal queues
   prompts behind a stuck/long foreign turn forever and esc does
   nothing (the local live phase is Idle), which reads as
   "session cannot continue". The owner installs a SIGUSR1
   handler that sets its drive interrupt flags. Only signal a
   pid that still holds the lock (foreign_active) and is not us. *)
let request_interrupt id =
  if owned_by_self id || not (foreign_active id) then false
  else
    match owner_pid id with
    | Some pid when pid <> Unix.getpid () ->
        let wrote =
          try
            mkdir_p (lock_dir ());
            let oc = open_out (interrupt_path id) in
            Printf.fprintf oc "%d %.3f" (Unix.getpid ())
              (Unix.gettimeofday ());
            close_out oc;
            true
          with _ -> false
        in
        (try Platform.Process.kill pid Platform.Process.Usr1 with _ -> ());
        wrote
    | _ -> false

type kill_result =
  | No_foreign (* nobody else drives it; nothing to kill *)
  | Owned_by_self (* this process drives it *)
  | Released_cooperative of int (* owner pid stopped on request *)
  | Released_term of int (* owner pid needed TERM *)
  | Failed of string

(* /kill-currentsession (user addition 2026-12-31): the user
   switched away in one terminal and reopened the session in
   another; the foreign owner keeps driving (or is stuck) and
   double-esc cannot reclaim it. Stop the foreign driver and
   free the claim so this terminal can continue; history is
   untouched. Cooperative first (kill + interrupt flags +
   SIGUSR1: the owner stops its turn at the next boundary and
   releases), TERM only after [cooperative_timeout] and only
   while the recorded pid+starttime still holds the lock and
   is not us -- a recycled pid is never signalled. Blocks the
   caller while polling; run it off the UI thread. *)
let kill_foreign ?(cooperative_timeout = 3.) ?(term_timeout = 3.) id =
  if owned_by_self id then Owned_by_self
  else if not (foreign_active_uncached id) then No_foreign
  else
    match owner_identity id with
    | None -> Failed "session is busy but its owner pid is unknown"
    | Some (pid, _) when pid = Unix.getpid () -> Owned_by_self
    | Some ((pid, _) as identity) ->
        if not (owner_identity_valid identity) then
          Failed
            (Printf.sprintf
               "owner pid %d was recycled; refusing to signal it" pid)
        else begin
          let write_flag path =
            try
              mkdir_p (lock_dir ());
              let oc = open_out path in
              Printf.fprintf oc "%d %.3f" (Unix.getpid ())
                (Unix.gettimeofday ());
              close_out oc
            with _ -> ()
          in
          write_flag (kill_path id);
          write_flag (interrupt_path id);
          (try Platform.Process.kill pid Platform.Process.Usr1
           with _ -> ());
          let wait_release timeout =
            let deadline = Unix.gettimeofday () +. timeout in
            let rec poll () =
              if not (foreign_active_uncached id) then true
              else if Unix.gettimeofday () >= deadline then false
              else begin
                Thread.delay 0.05;
                poll ()
              end
            in
            poll ()
          in
          let finish result =
            Hashtbl.remove foreign_cache id;
            clear_kill id;
            result
          in
          if wait_release cooperative_timeout then
            finish (Released_cooperative pid)
          else if
            (* Re-validate immediately before TERM: same process
               instance, still holding the lock, not us. *)
            owner_identity id = Some identity
            && owner_identity_valid identity
            && foreign_active_uncached id
          then begin
            (try Platform.Process.kill pid Platform.Process.Term
             with _ -> ());
            if wait_release term_timeout then
              finish (Released_term pid)
            else
              finish
                (Failed
                   (Printf.sprintf
                      "owner pid %d did not release the session" pid))
          end
          else if not (foreign_active_uncached id) then
            finish (Released_cooperative pid)
          else
            finish
              (Failed
                 (Printf.sprintf
                    "owner changed while stopping pid %d" pid))
        end
