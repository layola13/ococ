(* cli/src/shutdown-deadline.ts: bounds signal-initiated
   teardown. The constants come from the client service module
   (packages/client/src/service.ts shutdownDeadline /
   shutdownLogFlush, here Lite_stub.Service.shutdown_deadline_ms /
   shutdown_log_flush_ms -- the same values the service stop
   poll derives its attempts from), never re-declared here.

   The original installs process-wide in index.ts alongside
   runMain's fiber interruption: the first SIGTERM/SIGINT starts
   the countdown while teardown runs, a second signal reports
   and exits at once, and teardown that outlives the deadline
   reports what it is stuck on, waits out the log flush, and
   exits 1. SIGHUP is treated as SIGTERM only with a terminal
   (nohup and the background service have none, and a listener
   would override nohup's ignore). Releasing the install before
   any signal removes the listeners; once shutdown has started
   they stay, since the release can run while a later finalizer
   is still stuck.

   Here the teardown triggers are the serve/run signal handlers,
   so install takes the first-signal action and chains the
   deadline around it; the report's pending list is the
   original's Teardown.pending(), for which this build tracks
   no layer finalizers, so it reports the empty case verbatim. *)

let deadline_ms = Lite_stub.Service.shutdown_deadline_ms
let log_flush_ms = Lite_stub.Service.shutdown_log_flush_ms

(* effect Duration.format for the deadline values this reports. *)
let format_duration ms =
  if ms mod 1000 = 0 then Printf.sprintf "%ds" (ms / 1000)
  else Printf.sprintf "%dms" ms

let report reason pending =
  let lines =
    List.map
      (fun (label, ms) ->
        Printf.sprintf "  %.1fs  %s" (float_of_int ms /. 1000.) label)
      pending
  in
  String.concat "\n"
    ((reason ^ "; exiting. Still pending:")
    :: (if lines <> [] then lines
        else
          [ "  nothing tracked; the stuck finalizer is outside any \
             LayerNode layer" ])
    @ [ "" ])

let signal_name = function
  | n when n = Sys.sigterm -> "SIGTERM"
  | n when n = Sys.sigint -> "SIGINT"
  | n when n = Sys.sighup -> "SIGHUP"
  | n -> Printf.sprintf "signal %d" n

type t = {
  mutable started : bool;
  deadline_ms : int;
  log_flush_ms : int;
  write : string -> unit;
  exit : int -> unit;
  pending : unit -> (string * int) list;
}

let create ?(deadline_ms = deadline_ms) ?(log_flush_ms = log_flush_ms)
    ?(write =
      fun text ->
        output_string stderr text;
        flush stderr)
    ?(exit = fun code -> Unix._exit code)
    ?(pending = fun () -> []) () =
  { started = false; deadline_ms; log_flush_ms; write; exit; pending }

(* First signal: start the countdown thread. Second signal:
   report and exit at once, as the original's onSignal. *)
let note_signal t signum =
  Debug_log.logf "shutdown signal %d started=%b pid=%d stack=%s" signum
    t.started (Unix.getpid ())
    (Printexc.raw_backtrace_to_string (Printexc.get_callstack 12));
  if t.started then begin
    t.write
      (report
         (Printf.sprintf "received %s again during shutdown"
            (signal_name signum))
         (t.pending ()));
    t.exit 1;
    `Second
  end
  else begin
    t.started <- true;
    ignore
      (Thread.create
         (fun () ->
           Thread.delay (float_of_int t.deadline_ms /. 1000.);
           t.write
             (report
                (Printf.sprintf "shutdown did not finish within %s"
                   (format_duration t.deadline_ms))
                (t.pending ()));
           Thread.delay (float_of_int t.log_flush_ms /. 1000.);
           t.exit 1)
         ());
    `First
  end

(* Install SIGTERM/SIGINT handlers that run [on_first] for the
   first signal (the caller's teardown trigger) under the
   deadline; SIGHUP forwards as SIGTERM only when stdin or
   stdout is a terminal. Returns the release function. *)
let install ?deadline_ms ?log_flush_ms ~on_first () =
  let t = create ?deadline_ms ?log_flush_ms () in
  let on_signal signum =
    match note_signal t signum with
    | `First -> on_first signum
    | `Second -> ()
  in
  (* Windows has no SIGHUP (and signal support is partial):
     Sys.signal raises Invalid_argument there. Guard every
     install/restore; a missing signal just means no deadline
     handler for it, never a startup crash. *)
  let set_signal signum handler =
    try Sys.signal signum handler with Invalid_argument _ -> Sys.Signal_default
  in
  (* Windows: no SIGTERM delivery exists (taskkill/TerminateProcess
     ends the process outright); the CRT sigterm handler there is
     invoked by console events shared with spawned children, which
     killed a run parent twice within 100ms of spawning its
     standalone server in CI.  Only SIGINT (ctrl-c) is real. *)
  let old_term =
    if Platform.is_windows then Sys.Signal_default
    else set_signal Sys.sigterm (Sys.Signal_handle on_signal)
  in
  let old_int = set_signal Sys.sigint (Sys.Signal_handle on_signal) in
  let hangup = Unix.isatty Unix.stdin || Unix.isatty Unix.stdout in
  let old_hup =
    if hangup then
      set_signal Sys.sighup
        (Sys.Signal_handle (fun _ -> on_signal Sys.sigterm))
    else Sys.Signal_default
  in
  fun () ->
    if not t.started then begin
      if not Platform.is_windows then
        ignore (set_signal Sys.sigterm old_term);
      ignore (set_signal Sys.sigint old_int);
      if hangup then ignore (set_signal Sys.sighup old_hup)
    end
