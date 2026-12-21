(* Differential oracle for the shutdown_deadline crate.
   Runs the original lib/shutdown_deadline.ml (extracted
   verbatim from git e5af7620 by the runner) against the
   s14pre Service stub (shutdown constants copied from
   lib/service.ml @e5af7620) and mirrors the SLA harness
   rows line for line.

   Real runs: format_duration / signal_name / report,
   create fields, note_signal with injected write/exit/
   pending (event log in call order), the real countdown
   thread with small deadlines (polled for the write/exit
   sequence; delay durations are printed from the create
   parameters as the scripted mirror), real signal
   installation non-tty in-process, and child processes
   for the default stderr/_exit second signal, install
   second signal after release, SIGHUP default-kill
   without a tty, and the tty install/release/SIGHUP-
   forward path under a pty (python3 helper written to
   FIXDIR). Stdin-only / stdout-only tty combinations are
   not covered (see crate header). *)

let fix = try Sys.getenv "FIXDIR" with Not_found -> "/tmp"
let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 32 || Char.code c >= 127 ->
          Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let read_file path =
  try
    let ic = open_in_bin path in
    let len = in_channel_length ic in
    let s = really_input_string ic len in
    close_in ic;
    s
  with _ -> ""

let poll_until pred =
  let deadline = Unix.gettimeofday () +. 3. in
  let rec go () =
    if pred () then true
    else if Unix.gettimeofday () > deadline then false
    else begin
      Thread.delay 0.005;
      go ()
    end
  in
  go ()

(* ---- child modes ---- *)

let child_default_second () =
  let t =
    Shutdown_deadline.create ~deadline_ms:60000
      ~log_flush_ms:60000 ()
  in
  ignore (Shutdown_deadline.note_signal t Sys.sigterm);
  ignore (Shutdown_deadline.note_signal t Sys.sigint);
  print_endline "survived";
  flush stdout

let child_install_second () =
  let first = ref false in
  let release =
    Shutdown_deadline.install ~deadline_ms:60000
      ~log_flush_ms:60000
      ~on_first:(fun n ->
        Printf.printf "on_first:%d\n" n;
        flush stdout;
        first := true)
      ()
  in
  Unix.kill (Unix.getpid ()) Sys.sigterm;
  ignore (poll_until (fun () -> !first));
  release ();
  Unix.kill (Unix.getpid ()) Sys.sigint;
  Thread.delay 1.;
  print_endline "survived";
  flush stdout

let child_hup_default () =
  let _release =
    Shutdown_deadline.install ~deadline_ms:60000
      ~log_flush_ms:60000
      ~on_first:(fun n ->
        Printf.printf "on_first:%d\n" n;
        flush stdout)
      ()
  in
  Unix.kill (Unix.getpid ()) Sys.sighup;
  Thread.delay 1.;
  print_endline "survived";
  flush stdout

let child_tty () =
  let records = ref [] in
  let record s = records := s :: !records in
  Sys.set_signal Sys.sigterm
    (Sys.Signal_handle (fun n -> record (Printf.sprintf "old:%d" n)));
  Sys.set_signal Sys.sigint
    (Sys.Signal_handle (fun n -> record (Printf.sprintf "old:%d" n)));
  Sys.set_signal Sys.sighup
    (Sys.Signal_handle (fun n -> record (Printf.sprintf "old:%d" n)));
  let release =
    Shutdown_deadline.install ~deadline_ms:60000
      ~log_flush_ms:60000
      ~on_first:(fun n -> record (Printf.sprintf "on_first:%d" n))
      ()
  in
  release ();
  Unix.kill (Unix.getpid ()) Sys.sigterm;
  Unix.kill (Unix.getpid ()) Sys.sigint;
  Unix.kill (Unix.getpid ()) Sys.sighup;
  ignore (poll_until (fun () -> List.length !records >= 3));
  let release2 =
    Shutdown_deadline.install ~deadline_ms:60000
      ~log_flush_ms:60000
      ~on_first:(fun n -> record (Printf.sprintf "on_first:%d" n))
      ()
  in
  Unix.kill (Unix.getpid ()) Sys.sighup;
  ignore (poll_until (fun () -> List.length !records >= 4));
  print_endline (String.concat ";" (List.rev !records));
  flush stdout;
  release2 ();
  Unix.kill (Unix.getpid ()) Sys.sighup;
  Thread.delay 1.;
  print_endline "survived";
  flush stdout

let () =
  if Array.length Sys.argv > 1 then begin
    (match Sys.argv.(1) with
     | "child-default-second" -> child_default_second ()
     | "child-install-second" -> child_install_second ()
     | "child-hup-default" -> child_hup_default ()
     | "child-tty" -> child_tty ()
     | _ -> ());
    exit 0
  end

(* ---- child runners (parent side) ---- *)

let status_str = function
  | Unix.WEXITED n -> "exit:" ^ string_of_int n
  | Unix.WSIGNALED n -> "signal:" ^ string_of_int n
  | Unix.WSTOPPED n -> "stopped:" ^ string_of_int n

let run_child mode =
  let out_path = fix ^ "/" ^ mode ^ ".out" in
  let err_path = fix ^ "/" ^ mode ^ ".err" in
  let out_fd =
    Unix.openfile out_path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o644
  in
  let err_fd =
    Unix.openfile err_path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o644
  in
  let null_fd = Unix.openfile "/dev/null" [ Unix.O_RDONLY ] 0 in
  let pid =
    Unix.create_process Sys.argv.(0) [| Sys.argv.(0); mode |] null_fd
      out_fd err_fd
  in
  Unix.close out_fd;
  Unix.close err_fd;
  Unix.close null_fd;
  let _, status = Unix.waitpid [] pid in
  (status_str status, read_file out_path, read_file err_path)

let run_pty_child mode =
  let helper = fix ^ "/pty_child.py" in
  let oc = open_out helper in
  output_string oc
    "import os, pty, subprocess, sys\n\
     argv0, mode, outfile, statusfile = sys.argv[1:5]\n\
     master, slave = pty.openpty()\n\
     p = subprocess.Popen([argv0, mode], stdin=slave, stdout=slave,\n\
     \                    stderr=slave, close_fds=True)\n\
     os.close(slave)\n\
     data = b\"\"\n\
     while True:\n\
     \    try:\n\
     \        chunk = os.read(master, 65536)\n\
     \    except OSError:\n\
     \        break\n\
     \    if not chunk:\n\
     \        break\n\
     \    data += chunk\n\
     rc = p.wait()\n\
     os.close(master)\n\
     open(outfile, \"wb\").write(data)\n\
     open(statusfile, \"w\").write(str(rc))\n";
  close_out oc;
  let out_path = fix ^ "/" ^ mode ^ ".ptyout" in
  let status_path = fix ^ "/" ^ mode ^ ".ptystatus" in
  let pid =
    Unix.create_process "python3"
      [| "python3"; helper; Sys.argv.(0); mode; out_path; status_path |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  let _, _ = Unix.waitpid [] pid in
  let rc = int_of_string (String.trim (read_file status_path)) in
  let status =
    if rc >= 0 then "exit:" ^ string_of_int rc
    else "signal:" ^ string_of_int (-rc)
  in
  let output =
    String.concat ""
      (String.split_on_char '\r' (read_file out_path))
  in
  (status, output)

(* ---- injected state scenarios ---- *)

let make_state ~deadline_ms ~log_flush_ms pending =
  let events = ref [] in
  let t =
    Shutdown_deadline.create ~deadline_ms ~log_flush_ms
      ~write:(fun text -> events := ("write:" ^ text) :: !events)
      ~exit:(fun code ->
        events := ("exit:" ^ string_of_int code) :: !events)
      ~pending:(fun () ->
        events := "pending" :: !events;
        !pending)
      ()
  in
  (t, events)

let events_str events =
  String.concat ";" (List.map esc (List.rev !events))

let result_str = function
  | `First -> "First"
  | `Second -> "Second"

let () =
  line "constants"
    (Printf.sprintf "%d/%d" Shutdown_deadline.deadline_ms
       Shutdown_deadline.log_flush_ms);
  let fmt label ms =
    line label (Shutdown_deadline.format_duration ms)
  in
  fmt "fmt_0" 0;
  fmt "fmt_1" 1;
  fmt "fmt_999" 999;
  fmt "fmt_1000" 1000;
  fmt "fmt_1500" 1500;
  fmt "fmt_10000" 10000;
  fmt "fmt_60000" 60000;
  fmt "fmt_neg1000" (-1000);
  fmt "fmt_neg1500" (-1500);
  fmt "fmt_neg1" (-1);
  fmt "fmt_123456" 123456;
  let sig_name label n =
    line label (Shutdown_deadline.signal_name n)
  in
  sig_name "sig_term" Sys.sigterm;
  sig_name "sig_int" Sys.sigint;
  sig_name "sig_hup" Sys.sighup;
  sig_name "sig_kill" Sys.sigkill;
  sig_name "sig_usr1" Sys.sigusr1;
  sig_name "sig_0" 0;
  sig_name "sig_1" 1;
  sig_name "sig_neg1" (-1);
  sig_name "sig_999" 999;
  let report label reason pending =
    line label (esc (Shutdown_deadline.report reason pending))
  in
  report "report_empty" "reason" [];
  report "report_one" "reason" [ ("layer a", 1500) ];
  report "report_many" "stuck"
    [ ("a", 0); ("b", 1); ("c", 49); ("d", 50); ("e", 51);
      ("f", 149); ("g", 150); ("h", 250); ("i", 350);
      ("j", 999); ("k", 1000); ("l", 1234); ("m", -500);
      ("n", -1234); ("o", 3600000); ("", 2000) ];
  report "report_newline_label" "r\neason" [ ("la\nbel", 100) ];
  (* create fields *)
  let t0 = Shutdown_deadline.create () in
  line "create_default"
    (Printf.sprintf "%s/%d/%d" (b t0.Shutdown_deadline.started)
       t0.Shutdown_deadline.deadline_ms
       t0.Shutdown_deadline.log_flush_ms);
  let pending0 = ref [] in
  let t1, _ = make_state ~deadline_ms:123 ~log_flush_ms:45 pending0 in
  line "create_custom"
    (Printf.sprintf "%s/%d/%d" (b t1.Shutdown_deadline.started)
       t1.Shutdown_deadline.deadline_ms
       t1.Shutdown_deadline.log_flush_ms);
  (* second / third signal *)
  let pending = ref [ ("layer a", 2500); ("layer b", 100) ] in
  let t, events =
    make_state ~deadline_ms:60000 ~log_flush_ms:60000 pending
  in
  let r1 = Shutdown_deadline.note_signal t Sys.sigterm in
  let r2 = Shutdown_deadline.note_signal t Sys.sigint in
  let r3 = Shutdown_deadline.note_signal t Sys.sighup in
  line "note_second"
    (Printf.sprintf "%s/%s/%s/%s|%s" (result_str r1) (result_str r2)
       (result_str r3) (b t.Shutdown_deadline.started)
       (events_str events));
  (* countdown completes *)
  let pending = ref [ ("slow layer", 3000) ] in
  let t, events = make_state ~deadline_ms:30 ~log_flush_ms:20 pending in
  let r1 = Shutdown_deadline.note_signal t Sys.sigterm in
  let done_ =
    poll_until (fun () ->
        List.exists
          (fun e -> String.length e >= 5 && String.sub e 0 5 = "exit:")
          !events)
  in
  line "countdown"
    (Printf.sprintf "%s/%s|%s|delays=%d;%d" (result_str r1) (b done_)
       (events_str events) 30 20);
  (* pending read at report time *)
  let pending = ref [ ("before", 100) ] in
  let t, events = make_state ~deadline_ms:80 ~log_flush_ms:10 pending in
  ignore (Shutdown_deadline.note_signal t Sys.sigterm);
  pending := [ ("after", 200) ];
  let done_ =
    poll_until (fun () ->
        List.exists
          (fun e -> String.length e >= 5 && String.sub e 0 5 = "exit:")
          !events)
  in
  line "countdown_pending_changed"
    (Printf.sprintf "%s|%s" (b done_) (events_str events));
  (* second signal does not cancel the countdown *)
  let pending = ref [] in
  let t, events = make_state ~deadline_ms:60 ~log_flush_ms:10 pending in
  ignore (Shutdown_deadline.note_signal t Sys.sigterm);
  let r2 = Shutdown_deadline.note_signal t Sys.sigint in
  let done_ =
    poll_until (fun () ->
        List.length
          (List.filter
             (fun e ->
               String.length e >= 5 && String.sub e 0 5 = "exit:")
             !events)
        >= 2)
  in
  line "second_then_countdown"
    (Printf.sprintf "%s/%s|%s" (result_str r2) (b done_)
       (events_str events));
  (* not yet: long deadline *)
  let pending = ref [] in
  let t, events =
    make_state ~deadline_ms:60000 ~log_flush_ms:60000 pending
  in
  let r1 = Shutdown_deadline.note_signal t Sys.sigterm in
  Thread.delay 0.03;
  line "countdown_not_yet"
    (Printf.sprintf "%s/%s|%s" (result_str r1)
       (b t.Shutdown_deadline.started) (events_str events));
  (* log-flush separation: write observed, exit not yet *)
  let pending = ref [ ("layer", 500) ] in
  let t, events =
    make_state ~deadline_ms:30 ~log_flush_ms:60000 pending
  in
  ignore (Shutdown_deadline.note_signal t Sys.sigterm);
  let wrote =
    poll_until (fun () ->
        List.exists
          (fun e ->
            String.length e >= 6 && String.sub e 0 6 = "write:")
          !events)
  in
  line "countdown_log_flush_pending"
    (Printf.sprintf "%s|%s|delays=%d" (b wrote) (events_str events)
       30);
  (* default pending *)
  let events = ref [] in
  let t =
    Shutdown_deadline.create ~deadline_ms:30 ~log_flush_ms:10
      ~write:(fun text -> events := ("write:" ^ text) :: !events)
      ~exit:(fun code ->
        events := ("exit:" ^ string_of_int code) :: !events)
      ()
  in
  ignore (Shutdown_deadline.note_signal t Sys.sigterm);
  let done_ =
    poll_until (fun () ->
        List.exists
          (fun e -> String.length e >= 5 && String.sub e 0 5 = "exit:")
          !events)
  in
  line "countdown_default_pending"
    (Printf.sprintf "%s|%s" (b done_) (events_str events));
  (* unknown signums *)
  let pending = ref [] in
  let t, events =
    make_state ~deadline_ms:60000 ~log_flush_ms:60000 pending
  in
  let r1 = Shutdown_deadline.note_signal t 999 in
  let r2 = Shutdown_deadline.note_signal t 999 in
  line "note_unknown_signum"
    (Printf.sprintf "%s/%s|%s" (result_str r1) (result_str r2)
       (events_str events));
  (* ---- install in-process (non-tty) ---- *)
  let old_events = ref [] in
  Sys.set_signal Sys.sigterm
    (Sys.Signal_handle
       (fun n ->
         old_events :=
           ("old:old-term:" ^ string_of_int n) :: !old_events));
  Sys.set_signal Sys.sigint
    (Sys.Signal_handle
       (fun n ->
         old_events :=
           ("old:old-int:" ^ string_of_int n) :: !old_events));
  let release =
    Shutdown_deadline.install ~deadline_ms:60000
      ~log_flush_ms:60000 ~on_first:(fun _ -> ()) ()
  in
  release ();
  Unix.kill (Unix.getpid ()) Sys.sigterm;
  Unix.kill (Unix.getpid ()) Sys.sigint;
  ignore (poll_until (fun () -> List.length !old_events >= 2));
  line "install_release_before"
    (String.concat ";" (List.rev !old_events));
  let firsts = ref [] in
  let _release =
    Shutdown_deadline.install ~deadline_ms:60000
      ~log_flush_ms:60000
      ~on_first:(fun n -> firsts := n :: !firsts)
      ()
  in
  Unix.kill (Unix.getpid ()) Sys.sigterm;
  ignore (poll_until (fun () -> List.length !firsts >= 1));
  line "install_first_term"
    (String.concat ";"
       (List.map
          (fun n -> "on_first:" ^ string_of_int n)
          (List.rev !firsts)));
  let firsts2 = ref [] in
  let _release2 =
    Shutdown_deadline.install ~deadline_ms:60000
      ~log_flush_ms:60000
      ~on_first:(fun n -> firsts2 := n :: !firsts2)
      ()
  in
  Unix.kill (Unix.getpid ()) Sys.sigint;
  ignore (poll_until (fun () -> List.length !firsts2 >= 1));
  line "install_first_int"
    (String.concat ";"
       (List.map
          (fun n -> "on_first:" ^ string_of_int n)
          (List.rev !firsts2)));
  Sys.set_signal Sys.sigterm Sys.Signal_default;
  Sys.set_signal Sys.sigint Sys.Signal_default;
  Sys.set_signal Sys.sighup Sys.Signal_default;
  (* ---- children ---- *)
  let status, stdout, stderr = run_child "child-default-second" in
  line "child_default_second"
    (Printf.sprintf "%s|stdout=%s|stderr=%s" status (esc stdout)
       (esc stderr));
  let status, stdout, stderr = run_child "child-install-second" in
  line "child_install_second"
    (Printf.sprintf "%s|stdout=%s|stderr=%s" status (esc stdout)
       (esc stderr));
  let status, stdout, stderr = run_child "child-hup-default" in
  line "child_hup_default"
    (Printf.sprintf "%s|stdout=%s|stderr=%s" status (esc stdout)
       (esc stderr));
  let status, output = run_pty_child "child-tty" in
  line "child_tty"
    (Printf.sprintf "%s|output=%s" status (esc output))
