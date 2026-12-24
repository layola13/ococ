(* PTY sessions, 1:1 semantic replica of opencode.
   Mirrors packages/core/src/pty.ts (location-scoped terminals),
   packages/core/src/pty/protocol.ts (websocket wire protocol),
   packages/core/src/pty/ticket.ts (connect tickets),
   packages/core/src/persistent-pty/index.ts (session terminals) and
   schema/src/{pty,persistent-pty,pty-ticket}.ts.

   The original spawns through bun-pty / @lydell/node-pty and runs
   persistent terminals in the external opencode-pty daemon so they
   survive a server restart. Here a small C stub (pty_stubs.c,
   forkpty) is the native binding, and the daemon is this same code
   forked into its own process (or the real opencode-pty binary when
   OPENCODE_PTY_BIN names one or one is on PATH): the wire protocol
   (v9), registration, ownership, handoff ticket and pipe processes
   are the original's (persistent-pty/daemon.ts + index.ts), so a
   prepared restart hands the daemon to the next server and its
   terminals keep running. The server is single-threaded, so
   registries poll their masters on each operation and on every
   socket-loop tick instead of receiving native data callbacks; the
   daemon polls on its own thread. *)

external spawn_native :
  string array -> string array -> string -> int -> int -> int * Unix.file_descr
  = "ocaml_pty_spawn"

external resize_native : Unix.file_descr -> int -> int -> unit
  = "ocaml_pty_resize"

(* Windows ConPTY (stage 4): two pipes plus HPCON/process/job
   handles instead of one master fd.  The externs exist on Unix
   too (ENOSYS/no-op stubs) so this file links everywhere; they
   are only called when [Platform.is_windows]. *)
(* The ConPTY pipe ends cross as nativeint HANDLEs, not
   Unix.file_descr: a Win32 file_descr is not a bare HANDLE
   value, and OCaml Unix operations on a fabricated one crash.
   Pipe I/O goes through the three stubs below instead. *)
external spawn_conpty_native :
  string array ->
  string array ->
  string ->
  int ->
  int ->
  int * nativeint * nativeint * nativeint * nativeint * nativeint
  = "ocaml_pty_spawn_conpty"

external write_pipe_native : nativeint -> bytes -> int -> int -> int
  = "ocaml_pty_write_pipe"

external read_pipe_native : nativeint -> bytes -> int -> int -> int
  = "ocaml_pty_read_pipe"

external pipe_available_native : nativeint -> bool
  = "ocaml_pty_pipe_available"

external resize_conpty_native : nativeint -> int -> int -> unit
  = "ocaml_pty_resize_conpty"

external close_conpty_native : nativeint -> unit = "ocaml_pty_close_conpty"

external wait_conpty_native : nativeint -> int option
  = "ocaml_pty_wait_conpty"

external kill_conpty_native : nativeint -> nativeint -> unit
  = "ocaml_pty_kill_conpty"

external close_handle_conpty_native : nativeint -> unit
  = "ocaml_pty_close_handle_conpty"

external unsetenv : string -> unit = "ocaml_unsetenv"

let buffer_limit = 1024 * 1024 * 2

(* OPENCODE_PTY_DEBUG stage markers (CI diagnosis; test_spawn
   sets it, the shipped binary stays quiet without it). *)
let pty_debug = lazy (Sys.getenv_opt "OPENCODE_PTY_DEBUG" <> None)
let debug_log format =
  if Lazy.force pty_debug then Printf.eprintf ("conpty: " ^^ format ^^ "\n%!")
  else Printf.ifprintf stderr format
let debug_poll_count = ref 0
let exited_limit = 25
let replay_chunk = 64 * 1024

let now_ms () = int_of_float (Unix.gettimeofday () *. 1000.)

let random_uuid () =
  let hex = "0123456789abcdef" in
  String.init 36 (fun i ->
      match i with
      | 8 | 13 | 18 | 23 -> '-'
      | 14 -> '4'
      | 19 -> hex.[8 + Random.int 4]
      | _ -> hex.[Random.int 16])

(* --- shell selection (shell/select.ts) --- *)

let shell_name file =
  Filename.basename file |> String.lowercase_ascii
  |> fun name ->
  if Filename.check_suffix name ".exe" then Filename.chop_suffix name ".exe"
  else name

let login_shell file =
  List.mem (shell_name file) [ "bash"; "dash"; "fish"; "ksh"; "sh"; "zsh" ]

let default_command () = Tool_bash.select_shell ()

let environment_with overrides =
  let base =
    Unix.environment ()
    |> Array.to_list
    |> List.filter_map (fun entry ->
           match String.index_opt entry '=' with
           | Some i ->
               Some
                 ( String.sub entry 0 i,
                   String.sub entry (i + 1)
                     (String.length entry - i - 1) )
           | None -> None)
  in
  let merged =
    List.fold_left
      (fun acc (key, value) ->
        (key, value) :: List.filter (fun (k, _) -> k <> key) acc)
      base overrides
  in
  let merged =
    List.fold_left
      (fun acc (key, value) ->
        (key, value) :: List.filter (fun (k, _) -> k <> key) acc)
      merged
      [ ("TERM", "xterm-256color"); ("OPENCODE_TERMINAL", "1") ]
  in
  List.map (fun (key, value) -> key ^ "=" ^ value) merged

(* --- process engine --- *)

type proc = {
  pid : int;
  (* Output side: the forkpty master on Unix, the ConPTY output
     pipe on Windows.  [input] is the write side: the same master
     on Unix, the ConPTY input pipe on Windows. *)
  master : Unix.file_descr;
  input : Unix.file_descr;
  (* Windows ConPTY pipe HANDLEs (0n on Unix).  [master]/[input]
     above are the forkpty master on Unix and unused dummies on
     Windows, where all pipe I/O uses these handles through the
     native stubs. *)
  master_handle : nativeint;
  input_handle : nativeint;
  (* Windows handles (0n on Unix / once closed): the HPCON for
     resize/close, the process handle for wait/kill (the pid is
     not in the runtime's create_process table, so Unix.waitpid
     cannot reap it), and the job object kill terminates. *)
  mutable conpty : nativeint;
  mutable process_handle : nativeint;
  mutable job_handle : nativeint;
  mutable buffer : string;
  mutable cursor : int;
  mutable exit_code : int option;
  (* [on_exit] delivery is deferred on Windows until the output
     pipe reaches EOF after ClosePseudoConsole, so the final
     frame is delivered as data before the exit event. *)
  mutable exit_notified : bool;
  mutable exit_since : float;
  mutable eof : bool;
  mutable closed : bool;
}

let spawn ~command ~args ~cwd ~env ~cols ~rows =
  if Platform.is_windows then begin
    (* CreateProcess does not search lpCurrentDirectory, so a
       relative command containing a separator is made absolute
       against the spawn cwd; a bare name is left for its PATH
       search (which also appends .exe). *)
    let command =
      if
        Filename.is_relative command
        && (String.contains command '/' || String.contains command '\\')
      then Filename.concat cwd command
      else command
    in
    let argv = Array.of_list (command :: args) in
    (* Environment names are case-insensitive on Windows and a
       duplicate in the CreateProcess block is undefined;
       environment_with puts overrides first, so keep the first
       of each name. *)
    let seen = Hashtbl.create 32 in
    let env =
      environment_with env
      |> List.filter (fun entry ->
             match String.index_opt entry '=' with
             | Some i ->
                 let name =
                   String.lowercase_ascii (String.sub entry 0 i)
                 in
                 if Hashtbl.mem seen name then false
                 else begin
                   Hashtbl.add seen name ();
                   true
                 end
             | None -> false)
      |> Array.of_list
    in
    let debug = Sys.getenv_opt "OPENCODE_PTY_DEBUG" <> None in
    if debug then
      Printf.eprintf "conpty: ocaml spawn command=%s cwd=%s env=%d\n%!"
        command cwd (Array.length env);
    let pid, input_handle, master_handle, conpty, process_handle, job_handle =
      spawn_conpty_native argv env cwd cols rows
    in
    if debug then
      Printf.eprintf
        "conpty: ocaml spawn returned pid=%d input=%nd master=%nd conpty=%nd process=%nd job=%nd\n%!"
        pid input_handle master_handle conpty process_handle job_handle;
    (* No set_nonblock: Windows pipes have no non-blocking mode in
       the OCaml Unix library; poll_proc checks readiness with
       Platform.Process.select (PeekNamedPipe) before reading instead.  No
       set_close_on_exec either: the pipe ends are created
       non-inheritable in the stub (NULL security attributes),
       so there is nothing to clear, and CI died between the
       native spawn returning and Pty.create returning with
       those calls as the only native calls in between. *)
    let proc = {
      pid;
      master = Unix.stdin;
      input = Unix.stdin;
      master_handle;
      input_handle;
      conpty;
      process_handle;
      job_handle;
      buffer = "";
      cursor = 0;
      exit_code = None;
      exit_notified = false;
      exit_since = 0.;
      eof = false;
      closed = false;
    } in
    if debug then Printf.eprintf "conpty: ocaml proc built pid=%d\n%!" pid;
    proc
  end
  else begin
    let argv = Array.of_list (command :: args) in
    let env = Array.of_list (environment_with env) in
    let pid, master = spawn_native argv env cwd cols rows in
    Unix.set_nonblock master;
    Unix.set_close_on_exec master;
    {
      pid;
      master;
      input = master;
      master_handle = 0n;
      input_handle = 0n;
      conpty = 0n;
      process_handle = 0n;
      job_handle = 0n;
      buffer = "";
      cursor = 0;
      exit_code = None;
      exit_notified = false;
      exit_since = 0.;
      eof = false;
      closed = false;
    }
  end

let kill_proc proc =
  if proc.exit_code = None then
    if Platform.is_windows then
      (* ConPTY: terminate the job object, so the whole tree dies
         (stage 4) instead of taskkill-ing the root's tree. *)
      try kill_conpty_native proc.process_handle proc.job_handle with _ -> ()
    else Platform.Process.kill_tree proc.pid Platform.Process.Hup

(* Closing the HPCON is what makes the output pipe reach EOF once
   the child has exited (conhost holds its write end until then);
   it runs on a thread in the stub because ClosePseudoConsole can
   block until the pipe is drained.  Idempotent. *)
let close_conpty proc =
  if proc.conpty <> 0n then begin
    (try close_conpty_native proc.conpty with _ -> ());
    proc.conpty <- 0n
  end

let close_proc proc =
  if not proc.closed then begin
    proc.closed <- true;
    if Platform.is_windows then begin
      (* Closing the master alone does not hang up a ConPTY
         session the way it does a Unix pty, so terminate first
         when the child is still running (callers normally kill
         before close; this keeps close alone from leaking). *)
      if proc.exit_code = None then kill_proc proc;
      (try close_handle_conpty_native proc.input_handle with _ -> ());
      close_conpty proc;
      (try close_handle_conpty_native proc.master_handle with _ -> ());
      (try close_handle_conpty_native proc.job_handle with _ -> ());
      proc.job_handle <- 0n;
      (try close_handle_conpty_native proc.process_handle with _ -> ());
      proc.process_handle <- 0n
    end
    else try Unix.close proc.master with _ -> ()
  end

let write_proc proc data =
  debug_log "write_proc pid=%d len=%d exit=%s closed=%b" proc.pid
    (String.length data)
    (match proc.exit_code with Some c -> string_of_int c | None -> "none")
    proc.closed;
  if proc.exit_code = None && not proc.closed then
    try
      let bytes = Bytes.of_string data in
      let rec go offset =
        if offset < Bytes.length bytes then
          match
            (if Platform.is_windows then
               write_pipe_native proc.input_handle bytes offset
                 (Bytes.length bytes - offset)
             else
               Unix.write proc.input bytes offset
                 (Bytes.length bytes - offset))
          with
          | n ->
              debug_log "write_proc wrote %d at %d" n offset;
              go (offset + n)
          | exception Unix.Unix_error (Unix.EAGAIN, _, _) ->
              (* Platform.Process.select is Platform.Process.select on Unix and pipe-safe
                 on Windows, where Platform.Process.select raises on pipes.
                 The Windows input pipe itself is blocking, so a
                 write larger than its buffer to a child that is
                 not reading can block here; keystroke-sized
                 writes (the terminal input path) do not. *)
              if not Platform.is_windows then begin
                let _, writable, _ =
                  Platform.Process.select [] [ proc.input ] [] 1.0
                in
                if writable <> [] then go offset
              end
      in
      go 0;
      debug_log "write_proc done pid=%d" proc.pid
    with exn -> debug_log "write_proc exn %s" (Printexc.to_string exn)

let resize_proc proc ~cols ~rows =
  if not proc.closed then
    try
      if Platform.is_windows then resize_conpty_native proc.conpty cols rows
      else resize_native proc.master cols rows
    with _ -> ()

(* Drain available output and reap exit. [on_data] fires per chunk
   before the buffer grows (the original notifies subscribers, then
   retains); [on_exit] fires once with the exit code. *)
let poll_proc proc ~on_data ~on_exit =
  incr debug_poll_count;
  let verbose = !debug_poll_count <= 30 in
  if verbose then
    debug_log "poll_proc #%d pid=%d eof=%b closed=%b" !debug_poll_count
      proc.pid proc.eof proc.closed;
  if not proc.closed then begin
    let chunk = Bytes.create 65536 in
    let rec drain () =
      (* The Windows output pipe is blocking and Platform.Process.select
         raises on pipes, so readiness is PeekNamedPipe via
         Platform.Process.select: only read when bytes (or EOF) are pending.
         On Unix the master is non-blocking and this is skipped,
         keeping the historical drain exactly. *)
      let ready =
        if Platform.is_windows then
          try pipe_available_native proc.master_handle with _ -> true
        else true
      in
      if verbose then debug_log "poll drain ready=%b" ready;
      if ready then
        match
          (if Platform.is_windows then
             read_pipe_native proc.master_handle chunk 0
               (Bytes.length chunk)
           else Unix.read proc.master chunk 0 (Bytes.length chunk))
        with
        | 0 ->
            if verbose then debug_log "poll read eof";
            proc.eof <- true
        | n ->
            if verbose then debug_log "poll read n=%d" n;
            let data = Bytes.sub_string chunk 0 n in
            let start = proc.cursor in
            proc.cursor <- proc.cursor + n;
            on_data ~start ~end_:proc.cursor data;
            proc.buffer <- proc.buffer ^ data;
            if String.length proc.buffer > buffer_limit then
              proc.buffer <-
                String.sub proc.buffer
                  (String.length proc.buffer - buffer_limit)
                  buffer_limit;
            drain ()
        | exception Unix.Unix_error (Unix.EAGAIN, _, _) -> ()
        | exception Unix.Unix_error (Unix.EWOULDBLOCK, _, _) -> ()
        | exception Unix.Unix_error (Unix.EIO, _, _) -> proc.eof <- true
        | exception _ -> proc.eof <- true
    in
    let note_exit code =
      debug_log "poll note_exit code=%d pid=%d" code proc.pid;
      proc.exit_code <- Some code;
      proc.exit_since <- Unix.gettimeofday ();
      if Platform.is_windows then begin
        (* conhost holds the output pipe open past the child's
           exit; closing the HPCON flushes the final frame and
           lets the pipe reach EOF.  [on_exit] then fires from
           the check below once that EOF (or a grace period) is
           seen, so subscribers get the final data first. *)
        close_conpty proc;
        if not proc.eof then drain ()
      end
      else begin
        if not proc.eof then drain ();
        proc.exit_notified <- true;
        on_exit code
      end
    in
    if not proc.eof then drain ();
    if proc.exit_code = None then begin
      if Platform.is_windows then
        match wait_conpty_native proc.process_handle with
        | Some code -> note_exit code
        | None -> if verbose then debug_log "poll wait running"
        | exception exn ->
            debug_log "poll wait exn %s" (Printexc.to_string exn)
      else
        match Unix.waitpid [ Unix.WNOHANG ] proc.pid with
        | 0, _ -> ()
        | _, Unix.WEXITED code -> note_exit code
        | _, Unix.WSIGNALED signal -> note_exit (128 + signal)
        | _, Unix.WSTOPPED _ -> ()
        | exception Unix.Unix_error (Unix.ECHILD, _, _) ->
            if proc.eof then note_exit 0
        | exception _ -> ()
    end;
    (* Deferred Windows exit notification (see note_exit). *)
    (match proc.exit_code with
     | Some code when not proc.exit_notified ->
         if proc.eof || Unix.gettimeofday () -. proc.exit_since > 1.0 then begin
           proc.exit_notified <- true;
           on_exit code
         end
     | _ -> ())
  end

let replay_from proc cursor =
  let end_ = proc.cursor in
  let from =
    match cursor with
    | Some (-1) -> end_
    | Some value when value >= 0 -> value
    | Some _ -> 0
    | None -> 0
  in
  let buffer_start = end_ - String.length proc.buffer in
  let offset = max 0 (from - buffer_start) in
  ( String.sub proc.buffer offset (String.length proc.buffer - offset),
    end_,
    max from buffer_start )

(* --- wire protocol (pty/protocol.ts) --- *)

let meta_frame cursor =
  "\x00" ^ Json.to_string (Json.Object [ ("cursor", Json.Number (string_of_int cursor)) ])

let chunks data =
  let rec go offset acc =
    if offset >= String.length data then List.rev acc
    else
      let take = min replay_chunk (String.length data - offset) in
      go (offset + take) (String.sub data offset take :: acc)
  in
  go 0 []

let valid_utf8 s =
  let len = String.length s in
  let rec go i =
    if i >= len then true
    else
      let c = Char.code s.[i] in
      if c < 0x80 then go (i + 1)
      else
        let width, min_value =
          if c >= 0xc2 && c <= 0xdf then (2, 0x80)
          else if c >= 0xe0 && c <= 0xef then (3, 0x800)
          else if c >= 0xf0 && c <= 0xf4 then (4, 0x10000)
          else (0, 0)
        in
        if width = 0 || i + width > len then false
        else
          let value = ref (c land (0x7f lsr width)) in
          let ok = ref true in
          for j = 1 to width - 1 do
            let cc = Char.code s.[i + j] in
            if cc land 0xc0 <> 0x80 then ok := false;
            value := (!value lsl 6) lor (cc land 0x3f)
          done;
          !ok && !value >= min_value && !value <= 0x10ffff
          && not (!value >= 0xd800 && !value <= 0xdfff)
          && go (i + width)
  in
  go 0

(* Inbound client frames are UTF-8 text or binary; invalid UTF-8
   input is dropped. *)
let decode_input data = if valid_utf8 data then Some data else None

(* --- connect tickets (pty/ticket.ts) --- *)

module Ticket = struct
  type scope = {
    pty_id : string option;
    mcp_client : string option;
    directory : string option;
    workspace_id : string option;
  }

  let scope ?directory ?workspace_id pty_id =
    { pty_id = Some pty_id; mcp_client = None; directory; workspace_id }

  type stored = { scope : scope; expires : float }

  type t = {
    tickets : (string, stored) Hashtbl.t;
    ttl_seconds : float;
    capacity : int;
  }

  let make ?(ttl_seconds = 60.) () =
    { tickets = Hashtbl.create 64; ttl_seconds; capacity = 10_000 }

  let issue t scope =
    if Hashtbl.length t.tickets >= t.capacity then begin
      let now = Unix.gettimeofday () in
      Hashtbl.filter_map_inplace
        (fun _ stored -> if stored.expires > now then Some stored else None)
        t.tickets
    end;
    let ticket = random_uuid () in
    Hashtbl.replace t.tickets ticket
      { scope; expires = Unix.gettimeofday () +. t.ttl_seconds };
    (ticket, max 1 (int_of_float (Float.round t.ttl_seconds)))

  let consume t scope ticket =
    match Hashtbl.find_opt t.tickets ticket with
    | Some stored
      when stored.scope = scope && stored.expires > Unix.gettimeofday () ->
        Hashtbl.remove t.tickets ticket;
        true
    | _ -> false

  let json (ticket, expires_in) =
    Json.Object
      [
        ("ticket", Json.String ticket);
        ("expires_in", Json.Number (string_of_int expires_in));
      ]
end

(* --- ordinary PTY registry (core/src/pty.ts) --- *)

type info = {
  id : string;
  mutable title : string;
  command : string;
  args : string list;
  cwd : string;
  mutable status : string;
  pid : int;
  mutable exit_code : int option;
}

let info_json info =
  Json.Object
    ([
       ("id", Json.String info.id);
       ("title", Json.String info.title);
       ("command", Json.String info.command);
       ("args", Json.Array (List.map (fun arg -> Json.String arg) info.args));
       ("cwd", Json.String info.cwd);
       ("status", Json.String info.status);
       ("pid", Json.Number (string_of_int info.pid));
     ]
    @
    match info.exit_code with
    | Some code -> [ ("exitCode", Json.Number (string_of_int code)) ]
    | None -> [])

type subscriber = {
  on_data : string -> unit;
  on_end : int option -> unit;
  mutable active : bool;
  mutable detached : bool;
  mutable pending : string list;
  mutable ended : int option option;
}

type session = {
  info : info;
  proc : proc;
  subscribers : (int, subscriber) Hashtbl.t;
  mutable next_token : int;
}

type attachment = {
  replay : string;
  cursor : int;
  write : string -> unit;
  activate : unit -> unit;
  detach : unit -> unit;
}

type registry = {
  mutable sessions : session list;
  mutable exit_order : string list;
  on_event : string -> Json.t -> unit;
  directory : string;
}

let make_registry ?(on_event = fun _ _ -> ()) ~directory () =
  { sessions = []; exit_order = []; on_event; directory }

let find_session registry id =
  List.find_opt (fun session -> session.info.id = id) registry.sessions

let notify_end session event =
  Hashtbl.iter
    (fun _ subscriber ->
      if not subscriber.active then subscriber.ended <- Some event
      else try subscriber.on_end event with _ -> ())
    session.subscribers;
  Hashtbl.clear session.subscribers

let teardown session =
  if session.info.status = "running" then kill_proc session.proc;
  notify_end session None

let remove_session registry id =
  match find_session registry id with
  | None -> ()
  | Some session ->
      registry.sessions <-
        List.filter (fun candidate -> candidate.info.id <> id) registry.sessions;
      registry.exit_order <-
        List.filter (fun candidate -> candidate <> id) registry.exit_order;
      teardown session;
      close_proc session.proc;
      registry.on_event "pty.deleted"
        (Json.Object [ ("id", Json.String id) ])

let poll_session registry session =
  poll_proc session.proc
    ~on_data:(fun ~start:_ ~end_:_ chunk ->
      let dead = ref [] in
      Hashtbl.iter
        (fun token subscriber ->
          if not subscriber.active then
            subscriber.pending <- subscriber.pending @ [ chunk ]
          else
            try subscriber.on_data chunk
            with _ -> dead := token :: !dead)
        session.subscribers;
      List.iter (Hashtbl.remove session.subscribers) !dead)
    ~on_exit:(fun code ->
      if session.info.status <> "exited" then begin
        session.info.status <- "exited";
        session.info.exit_code <- Some code;
        notify_end session (Some code);
        registry.exit_order <- registry.exit_order @ [ session.info.id ];
        registry.on_event "pty.exited"
          (Json.Object
             [
               ("id", Json.String session.info.id);
               ("exitCode", Json.Number (string_of_int code));
             ]);
        while List.length registry.exit_order > exited_limit do
          match registry.exit_order with
          | oldest :: _ -> remove_session registry oldest
          | [] -> ()
        done
      end)

let poll registry = List.iter (poll_session registry) registry.sessions

let list registry =
  poll registry;
  List.map (fun session -> session.info) registry.sessions

let get registry id =
  poll registry;
  Option.map (fun session -> session.info) (find_session registry id)

(* PersistentPtyInfo.foregroundProcess: the tty foreground
   process group leader's comm, for the terminals tab label
   (foregroundProcess ?? title). *)
let foreground_process_of registry id =
  match find_session registry id with
  | None -> None
  | Some session ->
      if session.info.status <> "running" then None
      else
        let read path =
          try
            let ic = open_in_bin path in
            let buffer = Buffer.create 256 in
            let chunk = Bytes.create 256 in
            let rec go () =
              match input ic chunk 0 (Bytes.length chunk) with
              | 0 -> ()
              | n ->
                  Buffer.add_subbytes buffer chunk 0 n;
                  go ()
            in
            (try go () with _ -> ());
            close_in ic;
            Some (Buffer.contents buffer)
          with _ -> None
        in
        (match read (Printf.sprintf "/proc/%d/stat" session.proc.pid) with
         | None -> None
         | Some stat -> (
             match String.rindex_opt stat ')' with
             | None -> None
             | Some close_paren ->
                 let rest =
                   String.sub stat (close_paren + 2)
                     (String.length stat - close_paren - 2)
                   |> String.split_on_char ' '
                 in
                 (match rest with
                  | _ :: _ :: _ :: _ :: _ :: tpgid :: _ -> (
                      match int_of_string_opt tpgid with
                      | Some group when group > 0 -> (
                          match
                            read (Printf.sprintf "/proc/%d/comm" group)
                          with
                          | Some comm ->
                              let comm = String.trim comm in
                              if comm = "" then None else Some comm
                          | None -> None)
                      | _ -> None)
                  | _ -> None)))

type create_input = {
  command : string option;
  args : string list;
  cwd : string option;
  title : string option;
  env : (string * string) list;
}

let create registry input =
  let id = "pty_" ^ Message.Identifier.ascending () in
  let command =
    match input.command with
    | Some command when command <> "" -> command
    | _ -> default_command ()
  in
  (* bun-pty passes the command as a C string: everything from
     the first NUL is truncated for resolution and spawn, while
     info keeps the request value (dual-serve v2.5.1, par167). *)
  let spawn_command =
    match String.index_opt command '\000' with
    | Some index -> String.sub command 0 index
    | None -> command
  in
  let args =
    if login_shell spawn_command then input.args @ [ "-l" ]
    else input.args
  in
  let cwd =
    match input.cwd with
    | Some cwd when cwd <> "" -> cwd
    | _ -> registry.directory
  in
  (* An invalid cwd does not fail the spawn (pty.ts): the process
     starts in the location directory, info keeps the request. *)
  let spawn_cwd =
    try if Sys.is_directory cwd then cwd else registry.directory
    with _ -> registry.directory
  in
  (* bun-pty spawn validates the command before forking; a miss
     throws, surfacing as a defect. An absolute slash path must be
     executable (a non-executable absolute file throws), while a
     relative slash path (checked against cwd) and a bare name
     (searched in the env PATH) need only exist: a
     resolvable-but-unexecable file (directory, bad interpreter,
     non-executable relative/bare path) still spawns and exits 1
     in the child (dual-serve v2.5.1, par177). *)
  let accessible mode path =
    try Unix.access path [ mode ]; true with _ -> false
  in
  let resolvable =
    if
      String.contains spawn_command '/'
      || (Platform.is_windows && String.contains spawn_command '\\')
    then
      if Filename.is_relative spawn_command then
        accessible Unix.F_OK (Filename.concat spawn_cwd spawn_command)
      else accessible Unix.X_OK spawn_command
    else
      let path =
        match List.assoc_opt "PATH" input.env with
        | Some path -> path
        | None -> Option.value (Sys.getenv_opt "PATH") ~default:""
      in
      (* Windows PATH is ';'-separated and CreateProcess appends
         .exe to a bare name, so "powershell" resolves there. *)
      String.split_on_char (if Platform.is_windows then ';' else ':') path
      |> List.exists (fun dir ->
             let dir = if dir = "" then spawn_cwd else dir in
             let candidate = Filename.concat dir spawn_command in
             accessible Unix.F_OK candidate
             || (Platform.is_windows && accessible Unix.F_OK (candidate ^ ".exe")))
  in
  if not resolvable then Error ("spawn " ^ command ^ " ENOENT")
  else
  try
    let proc =
      spawn ~command:spawn_command ~args ~cwd:spawn_cwd ~env:input.env ~cols:80 ~rows:24
    in
    if Sys.getenv_opt "OPENCODE_PTY_DEBUG" <> None then
      Printf.eprintf "conpty: create spawn done pid=%d\n%!" proc.pid;
    let title =
      match input.title with
      | Some title when title <> "" -> title
      | _ ->
          "Terminal "
          ^ String.sub id (String.length id - 4) 4
    in
    let info =
      {
        id;
        title;
        command;
        args;
        cwd;
        status = "running";
        pid = proc.pid;
        exit_code = None;
      }
    in
    let session =
      { info; proc; subscribers = Hashtbl.create 4; next_token = 0 }
    in
    registry.sessions <- registry.sessions @ [ session ];
    registry.on_event "pty.created"
      (Json.Object [ ("info", info_json info) ]);
    if Sys.getenv_opt "OPENCODE_PTY_DEBUG" <> None then
      Printf.eprintf "conpty: create ok id=%s\n%!" id;
    Ok info
  with Unix.Unix_error (error, _, _) ->
    Error (Unix.error_message error)

let update registry id ~title ~size =
  poll registry;
  match find_session registry id with
  | None -> None
  | Some session ->
      (match title with
       | Some title when title <> "" -> session.info.title <- title
       | _ -> ());
      (match size with
       | Some (cols, rows) when session.info.status = "running" ->
           resize_proc session.proc ~cols ~rows
       | _ -> ());
      registry.on_event "pty.updated"
        (Json.Object [ ("info", info_json session.info) ]);
      Some session.info

let remove registry id =
  poll registry;
  if find_session registry id = None then false
  else begin
    remove_session registry id;
    true
  end

let write registry id data =
  poll registry;
  match find_session registry id with
  | None -> false
  | Some session ->
      if session.info.status = "running" then write_proc session.proc data;
      true

let attach registry id ~cursor ~on_data ~on_end =
  poll registry;
  match find_session registry id with
  | None -> Error `Not_found
  | Some session ->
      if session.info.status <> "running" then Error `Exited
      else begin
        let token = session.next_token in
        session.next_token <- token + 1;
        let subscriber =
          {
            on_data;
            on_end;
            active = false;
            detached = false;
            pending = [];
            ended = None;
          }
        in
        Hashtbl.replace session.subscribers token subscriber;
        let replay, end_cursor, _available = replay_from session.proc cursor in
        Ok
          {
            replay;
            cursor = end_cursor;
            write =
              (fun data ->
                if session.info.status = "running" then
                  write_proc session.proc data);
            activate =
              (fun () ->
                if not subscriber.active && not subscriber.detached then begin
                  subscriber.active <- true;
                  try
                    List.iter subscriber.on_data subscriber.pending;
                    subscriber.pending <- [];
                    match subscriber.ended with
                    | Some event -> subscriber.on_end event
                    | None -> ()
                  with _ -> Hashtbl.remove session.subscribers token
                end);
            detach =
              (fun () ->
                subscriber.detached <- true;
                subscriber.pending <- [];
                subscriber.ended <- None;
                Hashtbl.remove session.subscribers token);
          }
      end

let shutdown registry =
  List.iter teardown registry.sessions;
  List.iter (fun session -> close_proc session.proc) registry.sessions;
  registry.sessions <- [];
  registry.exit_order <- []

(* --- persistent PTY registry (core/src/persistent-pty/index.ts) --- *)

(* Lite: persistent PTY terminals and the PTY daemon are not
   included. The local shell/PTY registry above (bash tool) is
   retained; persistent-terminal requests report unavailable. *)
module Persistent = struct
  type role = Controller | Observer
  let role_string = function Controller -> "controller" | Observer -> "observer"
  type event =
    | Output of { start : int; end_ : int; data : string }
    | Resized of { cols : int; rows : int; generation : int; checkpoint : string }
    | Exited of { exit_code : int option; final_offset : int }
    | Controller_changed of { attachment_id : string option; generation : int }
    | Title_changed of string
    | Foreground_changed of string option
  type attachment = {
    info : Json.t;
    role : role;
    generation : int;
    replay_requested : int;
    replay_available : int;
    replay_end : int;
    replay_truncated : bool;
    replay_data : string;
    activate : unit -> unit;
    detach : unit -> unit;
  }
  type daemon_error = { kind : string; message : string; pid : int option }
  exception Daemon_error of daemon_error
  type registry = unit
  type create_input = {
    command : string option;
    args : string list;
    cwd : string option;
    title : string;
    env : (string * string) list;
    cols : int option;
    rows : int option;
  }
  let unavailable = Lite_stub.unavailable "persistent PTY terminals"
  let make ?on_event:_ ~root:_ ?handoff:_ () = ()
  let make_local ?on_event:_ () = ()
  let poll () = ()
  let list () _session_id : Json.t list = []
  let get () _id : Json.t option = None
  let read () ~session_id:_ ~lines:_ : Json.t option = None
  let create () ~session_id:_ _input =
    Error (`Unavailable unavailable)
  let resize () _id ~cols:_ ~rows:_ ~attachment_id:_ = false
  let rename () _id _title : Json.t option = None
  let snapshot () _id : Json.t option = None
  let remove () _id = false
  let shutdown () = ()
  let handoff () : Json.t option = None
  let attach () _id ~cursor:_ ~attachment_id:_ ~role:_ ~takeover:_
      ~on_event:_ ~on_end:_ : (attachment, [ `Not_found ]) result = Error `Not_found
  let input () _id ~attachment_id:_ ~cols:_ ~rows:_ _data = false
  let control () _id ~attachment_id:_ ~cols:_ ~rows:_ = false
  let daemon_main _argv =
    prerr_endline unavailable;
    1
end
