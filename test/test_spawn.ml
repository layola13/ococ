open Ocaml_opencode_lib

(* Step markers + a top-level exception report: the Windows
   CI run for this test once failed with exit 1 and no output
   at all, and the next run died inside the ConPTY block with
   no exception report either (a native crash, or std handles
   clobbered by the spawn).  Every block therefore announces
   itself before it runs on stdout, on raw stderr, and in
   test_spawn-diag.log (the Windows workflow cats the log on
   failure), so the last marker survives however the process
   dies. *)
let diag message =
  Printf.printf "test_spawn: %s\n%!" message;
  (try
     let bytes = Bytes.of_string ("test_spawn: " ^ message ^ "\n") in
     ignore (Unix.write Unix.stderr bytes 0 (Bytes.length bytes))
   with _ -> ());
  try
    let channel =
      open_out_gen [ Open_append; Open_creat; Open_text ] 0o644
        "test_spawn-diag.log"
    in
    output_string channel ("test_spawn: " ^ message ^ "\n");
    close_out channel
  with _ -> ()

let step name = diag name

let check name condition =
  if not condition then begin
    diag ("FAIL " ^ name);
    failwith ("spawn: " ^ name)
  end

let read_all fd =
  let buf = Buffer.create 256 in
  let chunk = Bytes.create 256 in
  let rec loop () =
    match Unix.read fd chunk 0 (Bytes.length chunk) with
    | 0 -> ()
    | n ->
        Buffer.add_subbytes buf chunk 0 n;
        loop ()
  in
  loop ();
  Buffer.contents buf

let main () =
  Unix.putenv "OPENCODE_PTY_DEBUG" "1";
  diag
    (Printf.sprintf "start os_type=%s cwd=%s" Sys.os_type (Sys.getcwd ()));
  (* Representation probe: what does a Win32 file_descr look
     like as an int (CRT fd, HANDLE, or block pointer), and
     does Platform.Process.fd_kind classify a real pipe as a pipe? *)
  let probe_r, probe_w = Unix.pipe ~cloexec:true () in
  diag
    (Printf.sprintf
       "fd repr stdin=%d stdout=%d stderr=%d pipe_r=%d pipe_w=%d kind_stdin=%d kind_pipe=%d"
       (Obj.magic Unix.stdin) (Obj.magic Unix.stdout)
       (Obj.magic Unix.stderr) (Obj.magic probe_r) (Obj.magic probe_w)
       (Platform.Process.fd_kind Unix.stdin) (Platform.Process.fd_kind probe_r));
  Unix.close probe_r;
  Unix.close probe_w;
  step "devnull";
  (* devnull opens on every platform (NUL on Windows). *)
  let devnull = Platform.Process.open_devnull [ Unix.O_RDWR ] in
  Unix.close devnull;
  check "devnull path"
    (Platform.Process.devnull_path = if Platform.is_windows then "NUL" else "/dev/null");
  step "random_bytes";
  (* CSPRNG works on Windows too (BCryptGenRandom; /dev/urandom
     does not exist there and crashed bare startup). *)
  let r1 = Platform.Process.random_bytes 32 and r2 = Platform.Process.random_bytes 32 in
  check "random_bytes length" (Bytes.length r1 = 32);
  check "random_bytes differs" (r1 <> r2);
  check "random_bytes zero" (Bytes.length (Platform.Process.random_bytes 0) = 0);
  step "echo pipe + select";
  (* Echo through a pipe + pipe-safe select readiness. *)
  let out_r, out_w = Unix.pipe ~cloexec:true () in
  let prog, argv =
    if Platform.is_windows then ("cmd.exe", [| "cmd.exe"; "/c"; "echo"; "spawn-ok" |])
    else ("echo", [| "echo"; "spawn-ok" |])
  in
  let pid =
    Platform.Process.spawn ~prog ~argv ~stdin:Unix.stdin ~stdout:out_w ~stderr:out_w ()
  in
  Unix.close out_w;
  let readable, _, _ = Platform.Process.select [ out_r ] [] [] 5.0 in
  check "select readable" (readable <> []);
  let output = read_all out_r in
  Unix.close out_r;
  let _, status = Unix.waitpid [] pid in
  check "echo exit" (status = Unix.WEXITED 0);
  check "echo output"
    (let needle = "spawn-ok" in
     let rec go i =
       i + String.length needle <= String.length output
       && (String.sub output i (String.length needle) = needle || go (i + 1))
     in
     go 0);
  step "select timeout";
  (* Select on an idle pipe times out empty instead of raising
     (Windows Unix.select would raise on a pipe). *)
  let idle_r, idle_w = Unix.pipe ~cloexec:true () in
  let readable, _, _ = Platform.Process.select [ idle_r ] [] [] 0.05 in
  check "select timeout" (readable = []);
  Unix.close idle_r;
  Unix.close idle_w;
  step "exec failure";
  (* Exec failure: Unix child exits 127, Windows raises. *)
  let out_r, out_w = Unix.pipe ~cloexec:true () in
  (match
     Platform.Process.spawn ~prog:"opencode-no-such-program-xyz"
       ~argv:[| "opencode-no-such-program-xyz" |] ~stdin:Unix.stdin
       ~stdout:out_w ~stderr:out_w ()
   with
   | pid ->
       Unix.close out_w;
       ignore (read_all out_r);
       let _, status = Unix.waitpid [] pid in
       check "exec fail 127" (status = Unix.WEXITED 127)
   | exception Unix.Unix_error _ ->
       check "exec fail raises on windows" Platform.is_windows;
       Unix.close out_w);
  Unix.close out_r;
  (* PTY session through the registry: forkpty on Unix, ConPTY
     on Windows.  Interactive shell so write/resize/kill are all
     exercised, then a short-lived command for the exit code. *)
  let contains haystack needle =
    let lh = String.length haystack and ln = String.length needle in
    let rec go i =
      i + ln <= lh && (String.sub haystack i ln = needle || go (i + 1))
    in
    go 0
  in
  let wait_until name condition =
    let deadline = Unix.gettimeofday () +. 10.0 in
    let rec go () =
      if condition () then ()
      else if Unix.gettimeofday () > deadline then
        failwith ("spawn: timeout " ^ name)
      else begin
        Thread.delay 0.02;
        go ()
      end
    in
    go ()
  in
  step "pty create";
  let registry = Pty.make_registry ~directory:(Sys.getcwd ()) () in
  let shell = if Platform.is_windows then "cmd.exe" else "/bin/sh" in
  let info =
    match
      Pty.create registry
        {
          Pty.command = Some shell;
          args = [];
          cwd = None;
          title = None;
          env = [];
        }
    with
    | Ok info -> info
    | Error message -> failwith ("spawn: pty create " ^ message)
  in
  diag
    (Printf.sprintf "pty created pid=%d status=%s command=%s cwd=%s"
       info.Pty.pid info.Pty.status info.Pty.command info.Pty.cwd);
  check "pty pid" (info.Pty.pid > 0);
  step "pty attach";
  let received = Buffer.create 256 in
  let attachment =
    match
      Pty.attach registry info.Pty.id ~cursor:None
        ~on_data:(fun chunk _cursor -> Buffer.add_string received chunk)
        ~on_end:(fun _ -> ())
    with
    | Ok attachment -> attachment
    | Error _ -> failwith "spawn: pty attach"
  in
  diag
    (Printf.sprintf "pty attached replay_len=%d" (String.length attachment.Pty.replay));
  Buffer.add_string received attachment.Pty.replay;
  attachment.Pty.activate ();
  step "pty activate done, resize";
  check "pty resize"
    (Pty.update registry info.Pty.id ~title:None ~size:(Some (100, 30))
     <> None);
  step "pty echo write";
  attachment.Pty.write
    (if Platform.is_windows then "echo conpty-ok\r\n" else "echo conpty-ok\n");
  step "pty echo written, waiting";
  wait_until "pty echo" (fun () ->
      Pty.poll registry;
      diag
        (Printf.sprintf "pty echo poll received_len=%d"
           (Buffer.length received));
      contains (Buffer.contents received) "conpty-ok");
  step "pty remove";
  (* Remove kills the still-running shell (SIGHUP session on
     Unix, job termination on Windows) and closes the pipes. *)
  check "pty remove" (Pty.remove registry info.Pty.id);
  check "pty removed" (Pty.get registry info.Pty.id = None);
  step "pty echo exit";
  let echo_info =
    match
      Pty.create registry
        {
          Pty.command = Some shell;
          args =
            (if Platform.is_windows then [ "/c"; "echo"; "conpty-exit" ]
             else [ "-c"; "echo conpty-exit" ]);
          cwd = None;
          title = None;
          env = [];
        }
    with
    | Ok info -> info
    | Error message -> failwith ("spawn: pty echo create " ^ message)
  in
  wait_until "pty exit" (fun () ->
      Pty.poll registry;
      echo_info.Pty.status = "exited");
  check "pty exit code" (echo_info.Pty.exit_code = Some 0);
  ignore (Pty.remove registry echo_info.Pty.id);
  Pty.shutdown registry;
  step "shell args + candidates";
  (* --- shell selection args (shell/select.ts args) --- *)
  check "pwsh args"
    (Platform.Shell.args "C:\\Program Files\\PowerShell\\7\\pwsh.exe" "ls"
     = [ "-NoLogo"; "-NoProfile"; "-NonInteractive"; "-Command"; "ls" ]);
  check "powershell args"
    (Platform.Shell.args
       "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" "ls"
     = [ "-NoLogo"; "-NoProfile"; "-NonInteractive"; "-Command"; "ls" ]);
  check "cmd args" (Platform.Shell.args "cmd.exe" "dir" = [ "/c"; "dir" ]);
  check "gitbash args"
    (Platform.Shell.args "C:\\Program Files\\Git\\bin\\bash.exe" "ls"
     = [ "-c"; "ls" ]);
  check "win candidates nonempty, no empty shell"
    (let candidates = Platform.Shell.win () in
     diag
       (Printf.sprintf "win candidates=[%s] SHELL=%s COMSPEC=%s"
          (String.concat "; " candidates)
          (Option.value (Sys.getenv_opt "SHELL") ~default:"<unset>")
          (Option.value (Sys.getenv_opt "COMSPEC") ~default:"<unset>"));
     candidates <> [] && not (List.mem "" candidates));
  check "app alias kind"
    (Platform.Which.app_execution_alias_kind ~os_type:"Win32" Unix.S_LNK
     && not (Platform.Which.app_execution_alias_kind ~os_type:"Win32" Unix.S_REG)
     && not (Platform.Which.app_execution_alias_kind ~os_type:"Unix" Unix.S_LNK));
  step "kill mapping pure";
  (* --- Windows kill mapping (pure) --- *)
  check "taskkill tree argv"
    (Platform.Process.taskkill_argv ~tree:true 4242
     = [| "taskkill"; "/pid"; "4242"; "/T"; "/F" |]);
  check "taskkill single argv"
    (Platform.Process.taskkill_argv ~tree:false 4242
     = [| "taskkill"; "/pid"; "4242"; "/F" |]);
  check "win kill term single"
    (Platform.Process.windows_kill_action ~tree:false 10 Platform.Process.Term
     = Platform.Process.Terminate_process);
  check "win kill term tree"
    (Platform.Process.windows_kill_action ~tree:true 10 Platform.Process.Term
     = Platform.Process.Terminate_tree);
  check "win kill negative pid is tree, never forwarded"
    (Platform.Process.windows_kill_action ~tree:false (-10) Platform.Process.Kill
     = Platform.Process.Terminate_tree);
  check "win kill probe"
    (Platform.Process.windows_kill_action ~tree:false 10 Platform.Process.Probe
     = Platform.Process.Probe_process
     && Platform.Process.windows_kill_action ~tree:false 0 Platform.Process.Probe
        = Platform.Process.Probe_process);
  check "win kill zero pid terminate guarded"
    (Platform.Process.windows_kill_action ~tree:false 0 Platform.Process.Term
     = Platform.Process.Unsupported_signal);
  check "win kill usr1/tstp unsupported, not terminate"
    (Platform.Process.windows_kill_action ~tree:false 10 Platform.Process.Usr1
     = Platform.Process.Unsupported_signal
     && Platform.Process.windows_kill_action ~tree:true 10 Platform.Process.Tstp
        = Platform.Process.Unsupported_signal);
  check "win kill number mapping"
    (Platform.Process.windows_kill_action ~tree:false 10 (Platform.Process.Number 9)
     = Platform.Process.Terminate_process
     && Platform.Process.windows_kill_action ~tree:false 10 (Platform.Process.Number 0)
        = Platform.Process.Probe_process
     && Platform.Process.windows_kill_action ~tree:false 10 (Platform.Process.Number 10)
        = Platform.Process.Unsupported_signal);
  check "kill_tree rejects non-positive pid"
    (match Platform.Process.kill_tree 0 Platform.Process.Term with
     | () -> false
     | exception Unix.Unix_error (Unix.EINVAL, _, _) -> true);
  check "kill_tree rejects negative pid"
    (match Platform.Process.kill_tree (-5) Platform.Process.Term with
     | () -> false
     | exception Unix.Unix_error (Unix.EINVAL, _, _) -> true);
  step "shell exec";
  (* --- real shell execution through Shell_select --- *)
  let shell =
    if Platform.is_windows then
      Platform.Shell.environment ~compatible_only:true ()
    else "/bin/sh"
  in
  diag
    (Printf.sprintf "selected shell=%s name=%s" shell
       (Platform.Shell.name shell));
  check "selected shell name"
    (List.mem (Platform.Shell.name shell)
       [ "pwsh"; "powershell"; "bash"; "cmd"; "sh"; "zsh" ]);
  let out_r, out_w = Unix.pipe ~cloexec:true () in
  let pid =
    Platform.Process.spawn ~prog:shell
      ~argv:
        (Array.of_list
           (shell :: Platform.Shell.args shell "echo spawn-shell-ok"))
      ~stdin:Unix.stdin ~stdout:out_w ~stderr:out_w ()
  in
  Unix.close out_w;
  let output = read_all out_r in
  Unix.close out_r;
  let _, status = Unix.waitpid [] pid in
  check "shell echo exit" (status = Unix.WEXITED 0);
  check "shell echo output"
    (let needle = "spawn-shell-ok" in
     let rec go i =
       i + String.length needle <= String.length output
       && (String.sub output i (String.length needle) = needle || go (i + 1))
     in
     go 0);
  step "kill_tree/probe live child";
  (* --- kill_tree / negative-pid kill / probe on a live child --- *)
  let wait_deadline pid =
    let deadline = Unix.gettimeofday () +. 10.0 in
    let rec go () =
      match Unix.waitpid [ Unix.WNOHANG ] pid with
      | 0, _ ->
          if Unix.gettimeofday () >= deadline then None
          else begin
            Thread.delay 0.02;
            go ()
          end
      | _, status -> Some status
    in
    go ()
  in
  let spawn_long () =
    let devnull = Platform.Process.open_devnull [ Unix.O_RDWR ] in
    let prog, argv =
      if Platform.is_windows then
        (* Separate argv words: cmd /c with one quoted compound
           string tries to execute the whole string as a program
           name and exits immediately, so the child was already
           dead at the probe. *)
        ("cmd.exe", [| "cmd.exe"; "/c"; "ping"; "-n"; "30"; "127.0.0.1" |])
      else ("/bin/sh", [| "/bin/sh"; "-c"; "sleep 30" |])
    in
    let pid =
      Platform.Process.spawn ~setsid:true ~prog ~argv ~stdin:devnull
        ~stdout:devnull ~stderr:devnull ()
    in
    Unix.close devnull;
    pid
  in
  let pid = spawn_long () in
  diag
    (Printf.sprintf "long child pid=%d real_pid=%d alive=%b, probe live"
       pid (Platform.Process.real_pid pid) (Platform.Process.process_alive pid));
  (match Unix.waitpid [ Unix.WNOHANG ] pid with
   | 0, _ -> diag "long child waitpid: running"
   | _, Unix.WEXITED code ->
       diag (Printf.sprintf "long child waitpid: exited %d" code)
   | _, Unix.WSIGNALED signal ->
       diag (Printf.sprintf "long child waitpid: signaled %d" signal)
   | _, Unix.WSTOPPED signal ->
       diag (Printf.sprintf "long child waitpid: stopped %d" signal)
   | exception exn ->
       diag
         (Printf.sprintf "long child waitpid exn %s"
            (Printexc.to_string exn)));
  Platform.Process.kill pid Platform.Process.Probe;
  step "kill_tree term";
  Platform.Process.kill_tree pid Platform.Process.Term;
  step "probe dead child";
  (* Probe before waitpid reaps: on Windows the spawn pid is a
     process HANDLE, and after reaping the closed handle value
     can be reused by an unrelated process, making a post-reap
     probe report a stranger as alive (CI flake). *)
  let probe_deadline = Unix.gettimeofday () +. 5.0 in
  let rec probe_until_dead () =
    match Platform.Process.kill pid Platform.Process.Probe with
    | () ->
        if Unix.gettimeofday () < probe_deadline then begin
          Thread.delay 0.05;
          probe_until_dead ()
        end
        else false
    | exception Unix.Unix_error _ -> true
  in
  if Platform.is_windows then begin
    check "probe dead child raises" (probe_until_dead ());
    check "kill_tree ends child" (wait_deadline pid <> None)
  end
  else begin
    (* Unix: a zombie still answers kill(pid, 0); reap first. *)
    check "kill_tree ends child" (wait_deadline pid <> None);
    check "probe dead child raises" (probe_until_dead ())
  end;
  let pid = spawn_long () in
  (* Unix: the setsid group exists only once the fork child has
     run setsid, so wait for the group probe before signalling
     it.  Windows: the CreateProcess pid is valid immediately
     and the negative form means its tree. *)
  if not Platform.is_windows then begin
    let deadline = Unix.gettimeofday () +. 5.0 in
    let rec wait_group () =
      match Platform.Process.kill (-pid) Platform.Process.Probe with
      | () -> ()
      | exception Unix.Unix_error _ ->
          if Unix.gettimeofday () < deadline then begin
            Thread.delay 0.02;
            wait_group ()
          end
    in
    wait_group ()
  end;
  step "negative pid kill";
  Platform.Process.kill (-pid) Platform.Process.Term;
  check "negative pid kill ends group/tree" (wait_deadline pid <> None);
  print_endline "test_spawn ok"

let () =
  Printexc.record_backtrace true;
  match main () with
  | () -> ()
  | exception exn ->
      diag
        (Printf.sprintf "EXCEPTION %s\n%s" (Printexc.to_string exn)
           (Printexc.get_backtrace ()));
      exit 1
