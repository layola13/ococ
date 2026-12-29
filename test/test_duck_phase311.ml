(* Phase 311: connection count / fd long-run (lion
   maintenance ordering).
   Probe holes: (1) the idle bound applied only
   between frames -- 128 slow-drip pre-hello
   connections (2 header bytes, then silence)
   filled the concurrent cap forever and a
   legitimate client never got a hello reply;
   (2) EMFILE at accept (RLIMIT_NOFILE 64 + 80
   connections) killed the daemon rc=1, dropping
   every established client; (3) idle-exited auto
   daemon/reader children stayed zombies of the
   client process until its exit, one per respawn.
   Now: per-connection bound
   (OPENCODE_DUCK_CONN_TIMEOUT_MS, default 60s,
   0 disables, cap 600s) on hello/frame completion
   and per-write send stall, accept resource
   errors back off and retry, spawned daemon/reader
   are reaped on exit.  Churn fd/thread counts and
   FTS-helper reaping pinned.  Guard re-measures:
   hot tree Pss, fts_create vs sqlite rebuild,
   checkpoint tail, CJK superset, big base load
   hash.  Synthetic 20000 rows, warmup 2 + measure
   5 medians where timed; ack fsync unchanged;
   PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase311.exe *)


open Ocaml_opencode_lib
module D = Duck_db

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let copy_file src dst = write_file dst (read_file src)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck311-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
  |> List.map (fun dir ->
         if Filename.is_relative dir then
           Filename.concat (Sys.getcwd ()) dir
         else dir)
  |> List.find_map (fun dir -> up dir 8)

let must = function Ok () -> () | Error e -> failwith e.D.message

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

let wait_until ?(timeout_s = 8.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin Unix.sleepf 0.05; go () end
  in go ()

let loadavg () =
  try String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"

let kib_field lines field =
  List.find_map
    (fun line ->
      if
        String.length line > String.length field
        && String.sub line 0 (String.length field) = field
      then
        match
          String.split_on_char ' ' line
          |> List.filter (fun x -> x <> "" && x <> "\t")
        with
        | _ :: n :: _ -> int_of_string_opt (String.trim n)
        | _ -> None
      else None)
    lines
  |> Option.value ~default:0

let split_of pid =
  try
    let rollup =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/smaps_rollup" pid))
    in
    let status =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/status" pid))
    in
    (kib_field rollup "Pss:", kib_field status "VmHWM:")
  with Sys_error _ -> (0, 0)

let pids_matching needle =
  let proc = Unix.opendir "/proc" in
  Fun.protect ~finally:(fun () -> Unix.closedir proc) (fun () ->
      let acc = ref [] in
      (try
         while true do
           let name = Unix.readdir proc in
           match int_of_string_opt name with
           | Some pid when pid <> Unix.getpid () -> (
               try
                 let cmd =
                   read_file
                     (Printf.sprintf "/proc/%d/cmdline" pid)
                 in
                 if contains cmd needle then acc := pid :: !acc
               with Sys_error _ -> ())
           | _ -> ()
         done
       with End_of_file -> ());
      !acc)

let run_capture_env env argv =
  let out_file =
    Filename.concat (tmpdir "cap")
      (Printf.sprintf "out-%d.txt" (Random.int 1_000_000_000))
  in
  let fd =
    Unix.openfile out_file
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
  in
  let pid =
    Unix.create_process_env argv.(0) argv env Unix.stdin fd fd
  in
  Unix.close fd;
  let _, status = Unix.waitpid [] pid in
  let code =
    match status with Unix.WEXITED n -> n | _ -> -1
  in
  (code, try read_file out_file with Sys_error _ -> "")

let run_capture argv = run_capture_env (Unix.environment ()) argv

let n_rows = 20000

let body_of i =
  let words =
    [| "database"; "migration"; "compiler"; "cache"; "session";
       "message"; "turn"; "storage"; "index"; "query" |]
  in
  let buf = Buffer.create 192 in
  for k = 0 to 23 do
    Buffer.add_string buf words.((i + k * 3) mod 10);
    Buffer.add_char buf ' '
  done;
  Buffer.add_string buf (Printf.sprintf "row%d" i);
  Buffer.contents buf

let key_of i = Printf.sprintf "k%08d" i
let phrase = "\"database cache\""


let () =
  begin
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let _main_exe = Filename.concat root "_build/default/bin/main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench311 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase310 section present"
    (contains duck_doc "第三百一十阶段");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && data.[0] = '\x7f' && data.[1] = 'E'
    && Char.code data.[16] + (Char.code data.[17] lsl 8) = 3
  in
  check "duck binary is PIE (ET_DYN)" (elf_is_pie duck);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";

  let base_file = Filename.concat dir "base.duck" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  must (D.create_table_classified db "s" [ "id"; "body" ]);
  for i = 0 to 2 do
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "s%d" i);
           D.Text (Printf.sprintf "small body %d" i) ])
  done;
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  (match D.create_index db "t" "id" with
   | Ok () -> () | Error e -> failwith e);
  must (D.save_classified db base_file);
  let base_len = (Unix.stat base_file).Unix.st_size in
  Printf.printf "bench311 base_bytes=%d loadavg %s\n%!" base_len
    (loadavg ());

  let spawn_env file sock env =
    Unix.create_process_env duck [| duck; "serve"; file; sock |] env
      Unix.stdin Unix.stdout Unix.stderr
  in
  let spawn file sock env_extra =
    let overridden =
      List.map
        (fun kv ->
          match String.index_opt kv '=' with
          | Some i -> String.sub kv 0 (i + 1)
          | None -> kv)
        env_extra
    in
    let env =
      Array.append
        (Unix.environment () |> Array.to_list
         |> List.filter (fun kv ->
                not
                  (List.exists
                     (fun prefix ->
                       String.length kv >= String.length prefix
                       && String.sub kv 0 (String.length prefix)
                          = prefix)
                     overridden))
         |> Array.of_list)
        (Array.of_list env_extra)
    in
    spawn_env file sock env
  in
  let helpers_of file daemon_pid =
    pids_matching file |> List.filter (fun hp -> hp <> daemon_pid)
  in
  let kill_tree file pid =
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of file pid);
    (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
    (try ignore (Unix.waitpid [] pid)
     with Unix.Unix_error _ -> ());
    Unix.sleepf 0.2
  in
  let connect sock file =
    let deadline = Unix.gettimeofday () +. 5.0 in
    let rec go () =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected c -> c
      | Duck_serve.Wrong_db e | Duck_serve.Connect_failed e ->
          if Unix.gettimeofday () >= deadline then
            failwith ("connect " ^ sock ^ ": " ^ e.D.message)
          else begin
            Unix.sleepf 0.05;
            go ()
          end
    in
    go ()
  in
  let _show_call = function
    | Ok cells -> "Ok[" ^ String.concat "," cells ^ "]"
    | Error e -> "Error:" ^ e.D.message
  in
  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let small_db name =
    let file = Filename.concat dir (name ^ ".duck") in
    let db = D.open_db () in
    (match D.kv_init db with
     | Ok () -> () | Error e -> failwith e);
    must (D.create_table_classified db "t" [ "id"; "body" ]);
    for i = 0 to 49 do
      must
        (D.insert_classified db "t"
           [ D.Text (Printf.sprintf "k%d" i);
             D.Text (Printf.sprintf "body%d" i) ])
    done;
    must (D.save_classified db file);
    file
  in
  let integrity_ok file =
    let code, out =
      run_capture [| duck; "integrity-check"; file |]
    in
    code = 0 && contains out "ok"
  in
  (* ---- connection count / fd long-run ---- *)
  let fd_count pid =
    try
      Array.length
        (Sys.readdir (Printf.sprintf "/proc/%d/fd" pid))
    with Sys_error _ -> -1
  in
  let thread_count pid =
    try
      read_file (Printf.sprintf "/proc/%d/status" pid)
      |> String.split_on_char '\n'
      |> List.find_map (fun line ->
             if
               String.length line > 8
               && String.sub line 0 8 = "Threads:"
             then
               int_of_string_opt
                 (String.trim
                    (String.sub line 8
                       (String.length line - 8)))
             else None)
      |> Option.value ~default:(-1)
    with Sys_error _ -> -1
  in
  let alive pid =
    match Unix.waitpid [ Unix.WNOHANG ] pid with
    | 0, _ -> true
    | _ -> false
    | exception Unix.Unix_error _ -> false
  in
  let raw_connect sock =
    let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
    Unix.connect fd (Unix.ADDR_UNIX sock);
    fd
  in
  let raw_send fd s =
    ignore (Unix.write_substring fd s 0 (String.length s))
  in
  let raw_hello fd =
    raw_send fd (Duck_serve.encode_frame [ "1"; "hello"; "1" ]);
    match Duck_serve.read_frame fd with
    | Ok (Some (_ :: "ok" :: _)) -> true
    | _ -> false
  in
  check "conn timeout env parse: default/0/clamp/invalid"
    (Unix.putenv "OPENCODE_DUCK_CONN_TIMEOUT_MS" "";
     Duck_serve.conn_timeout_s () = 60.0
     && (Unix.putenv "OPENCODE_DUCK_CONN_TIMEOUT_MS" "0";
         Duck_serve.conn_timeout_s () = 0.0)
     && (Unix.putenv "OPENCODE_DUCK_CONN_TIMEOUT_MS" "1500";
         Duck_serve.conn_timeout_s () = 1.5)
     && (Unix.putenv "OPENCODE_DUCK_CONN_TIMEOUT_MS"
           "999999999";
         Duck_serve.conn_timeout_s () = 600.0)
     && (Unix.putenv "OPENCODE_DUCK_CONN_TIMEOUT_MS" "junk";
         Duck_serve.conn_timeout_s () = 60.0));
  Unix.putenv "OPENCODE_DUCK_CONN_TIMEOUT_MS" "";
  (* churn: 200 full connections + 100 partial-close;
     daemon fd/thread counts return to base *)
  let churn_file = small_db "conn-churn" in
  let churn_sock = Filename.concat dir "conn-churn.sock" in
  let churn_pid = spawn churn_file churn_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists churn_sock));
  let c0 = connect churn_sock churn_file in
  ignore (Duck_serve.call c0 "ping" []);
  Duck_serve.close_client c0;
  Unix.sleepf 0.3;
  let base_fd = fd_count churn_pid in
  let base_th = thread_count churn_pid in
  for _ = 1 to 200 do
    let c = connect churn_sock churn_file in
    ignore (Duck_serve.call c "ping" []);
    Duck_serve.close_client c
  done;
  for _ = 1 to 100 do
    let fd = raw_connect churn_sock in
    raw_send fd "\x00\x00";
    Unix.close fd
  done;
  let churn_settled =
    wait_until ~timeout_s:5.0 (fun () ->
        fd_count churn_pid <= base_fd + 1
        && thread_count churn_pid <= base_th + 1)
  in
  Printf.printf
    "bench311 churn base_fd=%d fd=%d base_threads=%d \
     threads=%d\n%!"
    base_fd (fd_count churn_pid) base_th
    (thread_count churn_pid);
  check "churn 300 conns: no fd/thread leak" churn_settled;
  let c1 = connect churn_sock churn_file in
  check "churn daemon still serves"
    (Duck_serve.call c1 "ping" [] = Ok [ "pong" ]);
  Duck_serve.close_client c1;
  kill_tree churn_file churn_pid;
  (* slow drip: 130 pre-hello partial frames fill the
     128 cap; the connection bound must free slots
     and a legitimate client must get served *)
  let drip_file = small_db "conn-drip" in
  let drip_sock = Filename.concat dir "conn-drip.sock" in
  let drip_pid =
    spawn drip_file drip_sock
      [ "OPENCODE_DUCK_CONN_TIMEOUT_MS=1500";
        "OPENCODE_DUCK_DAEMON_IDLE_MS=2000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists drip_sock));
  let slow =
    List.init 130 (fun _ ->
        let fd = raw_connect drip_sock in
        raw_send fd "\x00\x00";
        fd)
  in
  Unix.sleepf 0.3;
  Printf.printf "bench311 drip fd=%d threads=%d\n%!"
    (fd_count drip_pid) (thread_count drip_pid);
  let t0 = Unix.gettimeofday () in
  let legit = connect drip_sock drip_file in
  let legit_ok = Duck_serve.call legit "ping" [] = Ok [ "pong" ] in
  let legit_elapsed = Unix.gettimeofday () -. t0 in
  Printf.printf "bench311 drip legit elapsed=%.2fs\n%!"
    legit_elapsed;
  check "slow-drip cap-fill: legit client served after bound"
    (legit_ok && legit_elapsed < 4.5);
  Duck_serve.close_client legit;
  List.iter
    (fun fd -> try Unix.close fd with Unix.Unix_error _ -> ())
    slow;
  check "drip daemon integrity holds" (integrity_ok drip_file);
  kill_tree drip_file drip_pid;
  (* frame deadline: progressing frame inside the
     bound succeeds; a frame exceeding it is dropped
     unprocessed *)
  let frame_file = small_db "conn-frame" in
  let frame_sock = Filename.concat dir "conn-frame.sock" in
  let frame_pid =
    spawn frame_file frame_sock
      [ "OPENCODE_DUCK_CONN_TIMEOUT_MS=1500" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists frame_sock));
  let prog = raw_connect frame_sock in
  check "progressing frame hello" (raw_hello prog);
  let ping_frame =
    Duck_serve.encode_frame [ "2"; "ping" ]
  in
  let third = String.length ping_frame / 3 in
  raw_send prog (String.sub ping_frame 0 third);
  Unix.sleepf 0.3;
  raw_send prog (String.sub ping_frame third third);
  Unix.sleepf 0.3;
  raw_send prog
    (String.sub ping_frame (2 * third)
       (String.length ping_frame - (2 * third)));
  check "progressing frame within bound answered"
    (match Duck_serve.read_frame prog with
     | Ok (Some (_ :: "ok" :: "pong" :: _)) -> true
     | _ -> false);
  Unix.close prog;
  let late = raw_connect frame_sock in
  ignore (raw_hello late);
  let put_frame =
    Duck_serve.encode_frame
      [ "2"; "row_put"; "t"; "Tdrip-row"; "Tx" ]
  in
  let half = String.length put_frame / 2 in
  raw_send late (String.sub put_frame 0 half);
  Unix.sleepf 2.0;
  (try
     raw_send late
       (String.sub put_frame half
          (String.length put_frame - half))
   with Unix.Unix_error _ -> ());
  Unix.sleepf 0.3;
  (try Unix.close late with Unix.Unix_error _ -> ());
  let verify = connect frame_sock frame_file in
  check "frame exceeding bound dropped unprocessed"
    (match Duck_serve.call verify "row_list" [ "t" ] with
     | Ok fields -> not (List.mem "Tdrip-row" fields)
     | Error _ -> false);
  Duck_serve.close_client verify;
  kill_tree frame_file frame_pid;
  (* EMFILE at accept: daemon must not die; established
     connection keeps serving, new ones serve after
     pressure clears *)
  let em_file = small_db "conn-emfile" in
  let em_sock = Filename.concat dir "conn-emfile.sock" in
  let em_pid =
    Unix.create_process "sh"
      [| "sh"; "-c";
         Printf.sprintf "ulimit -n 64; exec %s serve %s %s"
           duck em_file em_sock |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists em_sock));
  let em_legit = connect em_sock em_file in
  ignore (Duck_serve.call em_legit "ping" []);
  let em_conns = ref [] in
  for _ = 1 to 80 do
    match raw_connect em_sock with
    | fd -> em_conns := fd :: !em_conns
    | exception Unix.Unix_error _ -> ()
  done;
  Unix.sleepf 0.5;
  Printf.printf "bench311 emfile fd=%d alive=%b conns=%d\n%!"
    (fd_count em_pid) (alive em_pid)
    (List.length !em_conns);
  check "EMFILE accept pressure: daemon survives"
    (alive em_pid);
  check "EMFILE: established connection still served"
    (Duck_serve.call em_legit "ping" [] = Ok [ "pong" ]);
  Duck_serve.close_client em_legit;
  List.iter
    (fun fd -> try Unix.close fd with Unix.Unix_error _ -> ())
    !em_conns;
  Unix.sleepf 0.5;
  let em_after = connect em_sock em_file in
  check "EMFILE cleared: new connection served"
    (Duck_serve.call em_after "ping" [] = Ok [ "pong" ]);
  Duck_serve.close_client em_after;
  kill_tree em_file em_pid;
  (* slow reader: large reply to a client that never
     reads is dropped at the send bound *)
  let sr_file = Filename.concat dir "conn-slowread.duck" in
  let sr_db = D.open_db () in
  must (D.create_table_classified sr_db "t" [ "id"; "body" ]);
  for i = 0 to 7 do
    must
      (D.insert_classified sr_db "t"
         [ D.Text (Printf.sprintf "k%d" i);
           D.Text (String.make (8 * 1024 * 1024) 'x') ])
  done;
  must (D.save_classified sr_db sr_file);
  let sr_sock = Filename.concat dir "conn-slowread.sock" in
  let sr_pid =
    spawn sr_file sr_sock
      [ "OPENCODE_DUCK_CONN_TIMEOUT_MS=1500" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists sr_sock));
  let sr_fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  (try Unix.setsockopt_int sr_fd Unix.SO_RCVBUF 4096
   with Unix.Unix_error _ -> ());
  Unix.connect sr_fd (Unix.ADDR_UNIX sr_sock);
  ignore (raw_hello sr_fd);
  raw_send sr_fd
    (Duck_serve.encode_frame
       [ "2"; "row_get_many"; "t"; "1"; "id"; "8";
         "Tk0"; "Tk1"; "Tk2"; "Tk3"; "Tk4"; "Tk5"; "Tk6";
         "Tk7" ]);
  (* dispatch+encode of the 64MiB reply precedes the
     write; the send bound runs from write start *)
  Unix.sleepf 6.0;
  let sr_buf = Bytes.create 65536 in
  let drained = ref 0 in
  let saw_eof = ref false in
  let drain_deadline = Unix.gettimeofday () +. 3.0 in
  while
    (not !saw_eof) && Unix.gettimeofday () < drain_deadline
  do
    match Unix.select [ sr_fd ] [] [] 0.5 with
    | [], _, _ -> ()
    | _ -> (
        match Unix.read sr_fd sr_buf 0 (Bytes.length sr_buf) with
        | 0 -> saw_eof := true
        | r -> drained := !drained + r
        | exception Unix.Unix_error _ -> saw_eof := true)
    | exception Unix.Unix_error _ -> saw_eof := true
  done;
  Printf.printf "bench311 slowread drained=%d eof=%b\n%!"
    !drained !saw_eof;
  check "slow reader dropped at send bound (partial + EOF)"
    (!saw_eof && !drained < 64 * 1024 * 1024);
  (try Unix.close sr_fd with Unix.Unix_error _ -> ());
  let sr_after = connect sr_sock sr_file in
  check "slow reader daemon still serves"
    (Duck_serve.call sr_after "ping" [] = Ok [ "pong" ]);
  Duck_serve.close_client sr_after;
  kill_tree sr_file sr_pid;
  (* helper zombie: FTS helper idle-exits and is
     reaped by the daemon, not left as a zombie *)
  let help_file = small_db "conn-helper" in
  let help_sock = Filename.concat dir "conn-helper.sock" in
  let help_pid =
    spawn help_file help_sock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=800" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists help_sock));
  let help_client = connect help_sock help_file in
  ignore
    (Duck_serve.call help_client "fts_create"
       [ "t_fts"; "t"; "body"; "unicode61" ]);
  let helper_pids =
    pids_matching help_file
    |> List.filter (fun hp -> hp <> help_pid)
  in
  Printf.printf "bench311 helper pids=%s\n%!"
    (String.concat "," (List.map string_of_int helper_pids));
  check "fts helper spawned" (helper_pids <> []);
  let helper_reaped =
    wait_until ~timeout_s:8.0 (fun () ->
        List.for_all
          (fun hp ->
            not (Sys.file_exists (Printf.sprintf "/proc/%d" hp)))
          helper_pids)
  in
  check "fts helper idle exit reaped (no zombie)"
    (helper_reaped && alive help_pid);
  Duck_serve.close_client help_client;
  kill_tree help_file help_pid;
  (* auto daemon + reader zombie: idle-exited children
     of this process are reaped without waiting for
     the next call or process exit *)
  let auto_file = small_db "conn-auto" in
  let auto_db_path = Filename.concat dir "conn-auto.db" in
  let reader_exe =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" auto_file;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Unix.putenv "OPENCODE_DUCK_DAEMON_EXE" duck;
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader_exe;
  Unix.putenv "OPENCODE_DUCK_READER" "";
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "400";
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "400";
  Duck_client.disconnect ();
  let auto_call op args =
    Duck_client.call auto_db_path "auto" op args
  in
  check "auto write spawns daemon"
    (auto_call "row_put" [ "t"; "Tauto1"; "Tx" ] = Ok []);
  ignore (auto_call "stats" []);
  let reader_pid = Duck_client.reader_worker_pid () in
  let daemon_pids =
    pids_matching auto_file
    |> List.filter (fun hp -> Some hp <> reader_pid)
  in
  Printf.printf "bench311 auto daemon=%s reader=%s\n%!"
    (String.concat "," (List.map string_of_int daemon_pids))
    (match reader_pid with
     | Some p -> string_of_int p
     | None -> "none");
  check "auto daemon+reader spawned"
    (daemon_pids <> [] && reader_pid <> None);
  let children_reaped =
    wait_until ~timeout_s:8.0 (fun () ->
        List.for_all
          (fun hp ->
            not (Sys.file_exists (Printf.sprintf "/proc/%d" hp)))
          daemon_pids
        &&
        match reader_pid with
        | Some rp ->
            not (Sys.file_exists (Printf.sprintf "/proc/%d" rp))
        | None -> false)
  in
  check "idle-exited daemon+reader reaped (no zombies)"
    children_reaped;
  check "write after idle exit respawns, not lost"
    (auto_call "row_put" [ "t"; "Tauto2"; "Ty" ] = Ok []);
  ignore (Duck_client.stop_daemon_file auto_file);
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "0";

  (* ---- guard: big base load full-region hash A/B ---- *)
  let big_file = Filename.concat dir "big.duck" in
  let big_db = D.open_db () in
  must (D.create_table_classified big_db "t" [ "id"; "body" ]);
  must (D.create_table_classified big_db "s" [ "id"; "body" ]);
  let big_body = String.make 1024 'b' in
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified big_db "t"
         [ D.Text (key_of i); D.Text big_body ])
  done;
  must (D.save_classified big_db big_file);
  let big_len = (Unix.stat big_file).Unix.st_size in
  Printf.printf "bench311 big base_bytes=%d\n%!" big_len;
  check "big base above former full-digest cap"
    (big_len > 16 * 1024 * 1024);
  let big_ab_run mode rep =
    Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" mode;
    let file =
      Filename.concat dir
        (Printf.sprintf "big-ab-%s-%d.duck" mode rep)
    in
    copy_file big_file file;
    let t0 = Unix.gettimeofday () in
    let db = load_or_fail file in
    let load_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "big-ab-%s-%d" mode rep);
           D.Text "latency" ]);
    let t1 = Unix.gettimeofday () in
    let ok = D.save_classified db file = Ok () in
    let save_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    Printf.printf
      "bench311 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
      mode rep load_ms save_ms ok;
    (ok, load_ms, save_ms)
  in
  List.iter
    (fun rep ->
      ignore (big_ab_run "off" (100 + rep));
      ignore (big_ab_run "on" (100 + rep)))
    [ 0; 1 ];
  let big_ab_off = ref [] and big_ab_on = ref [] in
  List.iter
    (fun rep ->
      big_ab_off := big_ab_run "off" rep :: !big_ab_off;
      big_ab_on := big_ab_run "on" rep :: !big_ab_on)
    [ 0; 1; 2; 3; 4 ];
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf
    "bench311 big ab median load off=%.2f on=%.2f save \
     off=%.2f on=%.2f loadavg %s\n%!"
    (median (List.map (fun (_, l, _) -> l) !big_ab_off))
    (median (List.map (fun (_, l, _) -> l) !big_ab_on))
    (median (List.map (fun (_, _, s) -> s) !big_ab_off))
    (median (List.map (fun (_, _, s) -> s) !big_ab_on))
    (loadavg ());
  check "big append save exact x5 both arms, on median <150ms"
    (List.for_all (fun (ok, _, _) -> ok)
       (!big_ab_off @ !big_ab_on)
    && median (List.map (fun (_, _, s) -> s) !big_ab_on)
       < 150.0);

  (* ---- guard: hot tree + fts_create vs sqlite rebuild ---- *)
  let search_count client name query =
    match Duck_serve.call client "fts_search" [ name; query; "100" ] with
    | Ok (n :: _) -> int_of_string_opt n
    | _ -> None
  in
  let hot_run rep =
    let file =
      Filename.concat dir (Printf.sprintf "hot-%d.duck" rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir (Printf.sprintf "hot-%d.sock" rep)
    in
    let pid =
      spawn file sock [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let client = connect sock file in
    ignore (Duck_serve.call client "ping" []);
    let t0 = Unix.gettimeofday () in
    let created =
      Duck_serve.call client "fts_create"
        [ "t_fts"; "t"; "body"; "unicode61" ]
    in
    let create_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let t1 = Unix.gettimeofday () in
    let ok = search_count client "t_fts" phrase = Some 100 in
    let first_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    let d_pss, d_hwm = split_of pid in
    let helpers = helpers_of file pid in
    let h_pss, h_hwm =
      List.fold_left
        (fun (ps, hw) hp ->
          let p, h = split_of hp in
          (ps + p, max hw h))
        (0, 0) helpers
    in
    let tree = d_pss + h_pss in
    Printf.printf
      "bench311 hot rep%d create_ms=%.1f first_ms=%.1f \
       tree_Pss=%dKiB daemon_Pss=%dKiB daemon_VmHWM=%dKiB \
       helper_Pss=%dKiB helper_VmHWM=%dKiB ok=%b\n%!"
      rep create_ms first_ms tree d_pss d_hwm h_pss h_hwm ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, float_of_int tree, create_ms, first_ms)
  in
  let _warm = hot_run 100 in
  let _warm2 = hot_run 101 in
  let hot_runs = List.map hot_run [ 0; 1; 2; 3; 4 ] in
  let hot_tree_med =
    median (List.map (fun (_, t, _, _) -> t) hot_runs)
  in
  let create_med =
    median (List.map (fun (_, _, c, _) -> c) hot_runs)
  in
  Printf.printf
    "bench311 hot median tree_Pss=%.0fKiB create_ms=%.1f \
     first_ms=%.1f loadavg %s\n%!"
    hot_tree_med create_med
    (median (List.map (fun (_, _, _, f) -> f) hot_runs))
    (loadavg ());
  check "hot create+search exact x5 (guard)"
    (List.for_all (fun (ok, _, _, _) -> ok) hot_runs);
  check "hot tree peak median under 40MiB budget (guard)"
    (hot_tree_med < 40960.0);
  let bodies_tsv = Filename.concat dir "bodies.tsv" in
  let oc = open_out bodies_tsv in
  for i = 0 to n_rows - 1 do
    Printf.fprintf oc "%d\t%s\n" i (body_of i)
  done;
  close_out oc;
  let rebuild_py = Filename.concat dir "rebuild.py" in
  write_file rebuild_py
    "import sqlite3, sys, time, statistics, os\n\
     rows=[l.rstrip('\\n').split('\\t',1) for l in open(sys.argv[1],encoding='utf-8')]\n\
     times=[]\n\
     for rep in range(7):\n\
     \    p=sys.argv[2]+str(rep)+'.db'\n\
     \    for suf in ('','-wal','-shm'):\n\
     \        try: os.unlink(p+suf)\n\
     \        except OSError: pass\n\
     \    con=sqlite3.connect(p)\n\
     \    con.execute('PRAGMA journal_mode=WAL')\n\
     \    con.execute('PRAGMA synchronous=FULL')\n\
     \    con.execute('CREATE TABLE t(id TEXT, body TEXT, n INTEGER)')\n\
     \    con.executemany('INSERT INTO t VALUES (?,?,?)',[(f'k{int(i):08d}',b,int(i)) for i,b in rows])\n\
     \    con.commit()\n\
     \    t0=time.perf_counter()\n\
     \    con.execute(\"CREATE VIRTUAL TABLE ft USING fts5(body, content='t', content_rowid='rowid', tokenize='unicode61 remove_diacritics 1')\")\n\
     \    con.execute(\"INSERT INTO ft(ft) VALUES('rebuild')\")\n\
     \    con.commit()\n\
     \    times.append((time.perf_counter()-t0)*1000)\n\
     \    con.close()\n\
     print('sqlite_rebuild_median_ms=%.1f' % statistics.median(times[2:]))\n";
  let rcode, rout =
    run_capture
      [| "python3"; rebuild_py; bodies_tsv;
         Filename.concat dir "sq" |]
  in
  Printf.printf "bench311 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
    (String.trim rout) rcode create_med;
  check "sqlite rebuild oracle ran (guard)" (rcode = 0);

  (* ---- guard: checkpoint tail ---- *)
  let ckpt_file = Filename.concat dir "ckpt.duck" in
  copy_file base_file ckpt_file;
  let ckpt_sock = Filename.concat dir "ckpt.sock" in
  let ckpt_pid =
    spawn ckpt_file ckpt_sock
      [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ckpt_sock));
  let lat_file w =
    Filename.concat dir (Printf.sprintf "ckpt-lat-%d.txt" w)
  in
  let writer_pids =
    List.init 8 (fun w ->
        match Unix.fork () with
        | 0 ->
            (match
               Duck_serve.connect_tagged ckpt_sock (Some ckpt_file)
             with
             | Duck_serve.Connected c ->
                 let ok = ref true in
                 let lats = ref [] in
                 for i = 0 to 49 do
                   let t0 = Unix.gettimeofday () in
                   (match
                      Duck_serve.call c "row_put"
                        [ "t";
                          "T" ^ Printf.sprintf "ckpt311-%d-%d" w i;
                          "T" ^ String.make 1000 'p';
                          "I" ^ string_of_int i ]
                    with
                    | Ok _ -> ()
                    | Error _ -> ok := false);
                   lats :=
                     (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
                 done;
                 let oc = open_out (lat_file w) in
                 List.iter
                   (fun ms -> Printf.fprintf oc "%.3f\n" ms)
                   !lats;
                 close_out oc;
                 Duck_serve.close_client c;
                 exit (if !ok then 0 else 1)
             | _ -> exit 2)
        | p -> p)
  in
  let writers_ok =
    List.for_all
      (fun p ->
        match Unix.waitpid [] p with
        | _, Unix.WEXITED 0 -> true
        | _ -> false)
      writer_pids
  in
  let ckpt_client = connect ckpt_sock ckpt_file in
  let stats_of () =
    match Duck_serve.call ckpt_client "commit_stats" [] with
    | Ok fields -> fields
    | Error _ -> []
  in
  let checkpoints_of stats =
    match stats with
    | _ :: _ :: _ :: c :: _ ->
        int_of_string_opt c |> Option.value ~default:0
    | _ -> 0
  in
  ignore
    (wait_until ~timeout_s:3.0 (fun () ->
         checkpoints_of (stats_of ()) > 0));
  Unix.sleepf 0.8;
  let ckpt_stats = stats_of () in
  let ckpt_bytes = (Unix.stat ckpt_file).Unix.st_size in
  Duck_serve.close_client ckpt_client;
  let lats =
    List.concat_map
      (fun w ->
        try
          read_file (lat_file w)
          |> String.split_on_char '\n'
          |> List.filter_map float_of_string_opt
        with Sys_error _ -> [])
      (List.init 8 (fun w -> w))
  in
  let sorted = Array.of_list (List.sort compare lats) in
  let pct q =
    if Array.length sorted = 0 then 0.0
    else
      sorted.(
        min (Array.length sorted - 1)
          (int_of_float (q *. float_of_int (Array.length sorted))))
  in
  let t0 = Unix.gettimeofday () in
  let reload_ok =
    match D.load_classified ckpt_file with
    | Ok _ -> true
    | Error _ -> false
  in
  let reload_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  Printf.printf
    "bench311 checkpoint guard ok=%b n=%d p50_ms=%.1f \
     p95_ms=%.1f max_ms=%.1f checkpoints=%d file_bytes=%d \
     reload_ms=%.1f stats=%s loadavg %s\n%!"
    writers_ok (Array.length sorted) (pct 0.5) (pct 0.95)
    (pct 1.0) (checkpoints_of ckpt_stats) ckpt_bytes reload_ms
    (String.concat "," ckpt_stats) (loadavg ());
  kill_tree ckpt_file ckpt_pid;
  check "checkpoint guard writers acked+reload"
    (writers_ok && Array.length sorted = 400 && reload_ok);
  check "checkpoint guard fired" (checkpoints_of ckpt_stats > 0);

  (* ---- guard: CJK superset small sample ---- *)
  let corpus =
    [ (0, "database migration compiler cache database");
      (7, "数据库迁移工具 数据库");
      (17, "database 数据库 database 数据库");
      (19, "database 数据库迁移工具数据库系统迁移工具数据库系统");
      (20, "database 数据库");
      (21, "数据库迁移工具数据库系统迁移工具数据库系统迁移工具数据库系统");
      (22, "数据库") ]
  in
  let corpus_file = Filename.concat dir "corpus.duck" in
  let cdb = D.open_db () in
  must (D.create_table_classified cdb "docs" [ "id"; "body" ]);
  List.iter
    (fun (id, body) ->
      must
        (D.insert_classified cdb "docs"
           [ D.Int (Int64.of_int id); D.Text body ]))
    corpus;
  must (D.save_classified cdb corpus_file);
  (match
     Duck_fts.create_with_tokenizer cdb "docs_fts" "docs" "body"
       "unicode61"
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified cdb corpus_file);
  let cmgr = Duck_fts.create_manager corpus_file in
  cmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh cmgr cdb "docs_fts");
  let duck_ids query =
    match Duck_fts.search cmgr cdb "docs_fts" query 100 with
    | Ok (_, hits) ->
        List.map
          (fun (_, row) ->
            match row with
            | D.Int id :: _ -> Int64.to_int id
            | _ -> -1)
          hits
    | Error e -> failwith (query ^ ": " ^ e.D.message)
  in
  let corpus_tsv = Filename.concat dir "corpus.tsv" in
  write_file corpus_tsv
    (String.concat ""
       (List.map
          (fun (id, body) ->
            Printf.sprintf "%d\t%s\n" id
              (String.map
                 (fun c -> if c = '\t' || c = '\n' then ' ' else c)
                 body))
          corpus));
  let oracle_py = Filename.concat dir "oracle.py" in
  write_file oracle_py
    "import sqlite3, sys\n\
     con = sqlite3.connect(':memory:')\n\
     con.execute(\"CREATE VIRTUAL TABLE ft USING fts5(body, \
     tokenize='unicode61 remove_diacritics 1')\")\n\
     for line in open(sys.argv[1], encoding='utf-8'):\n\
     \    i, body = line.rstrip('\\n').split('\\t', 1)\n\
     \    con.execute('INSERT INTO ft(rowid, body) VALUES (?, ?)', \
     (int(i), body))\n\
     for q in ['数据库', 'database']:\n\
     \    rows = con.execute('SELECT rowid FROM ft WHERE ft \
     MATCH ? ORDER BY bm25(ft)', (q,)).fetchall()\n\
     \    print(q + '\\t' + ','.join(str(r[0]) for r in rows))\n";
  let ocode, oout =
    run_capture [| "python3"; oracle_py; corpus_tsv |]
  in
  Printf.printf "bench311 cjk oracle rc=%d\n%s%!" ocode oout;
  let oracle_ids q =
    String.split_on_char '\n' oout
    |> List.find_map (fun line ->
           match String.split_on_char '\t' line with
           | [ q'; ids ] when q' = q ->
               Some
                 (if ids = "" then []
                  else
                    String.split_on_char ',' ids
                    |> List.filter_map int_of_string_opt)
           | _ -> None)
  in
  (match oracle_ids "数据库" with
   | Some sqlite_ids ->
       Printf.printf "bench311 cjk guard duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "数据库")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk duck superset of sqlite (guard)"
         (List.for_all
            (fun id -> List.mem id (duck_ids "数据库"))
            sqlite_ids)
   | None -> check "cjk oracle present (guard)" false);
  (match oracle_ids "database" with
   | Some sqlite_ids ->
       Printf.printf
         "bench311 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase311 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

