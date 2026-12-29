(* Phase 309: signals mid-flight (lion maintenance
   ordering).  Probe-found hole: the daemon handled
   SIGTERM/SIGINT cleanly but SIGHUP (terminal close;
   the daemon is spawned with no setsid) and SIGQUIT
   killed it by default disposition -- stale socket
   left, and for a sealed db the decrypted plaintext
   work.duck stayed in /dev/shm/.duck-sealed-<pid>-*
   indefinitely (SIGQUIT also core-dumped key and
   plaintext).  Now HUP/QUIT take the same clean
   exit, and the next sealed open (or daemon start)
   sweeps own-uid sealed tmp dirs whose creating pid
   is dead.  Pinned: SIGPIPE client-vanish daemon
   survival, CLI dump closed-pipe EPIPE, TERM
   mid-write acked-subset + integrity, CLI vacuum
   INT/TERM/HUP integrity.  Guard re-measures: hot
   tree Pss, fts_create vs sqlite rebuild, checkpoint
   tail, CJK superset, big base load hash.  Synthetic
   20000 rows, warmup 2 + measure 5 medians where
   timed; ack fsync unchanged; PIE.  Needs binaries
   built: dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase309.exe *)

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
      (Printf.sprintf "duck309-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench309 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase309 section present"
    (contains duck_doc "第三百零八阶段");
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
  Printf.printf "bench309 base_bytes=%d loadavg %s\n%!" base_len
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
  (* ---- signals mid-flight ---- *)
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
  let wait_status pid =
    let deadline = Unix.gettimeofday () +. 8.0 in
    let rec go () =
      match Unix.waitpid [ Unix.WNOHANG ] pid with
      | 0, _ ->
          if Unix.gettimeofday () >= deadline then None
          else begin Unix.sleepf 0.02; go () end
      | _, status -> Some status
      | exception Unix.Unix_error _ -> None
    in
    go ()
  in
  let integrity_ok file =
    let code, out =
      run_capture [| duck; "integrity-check"; file |]
    in
    code = 0 && contains out "ok"
  in
  (* daemon clean-exit signals: TERM/INT already, HUP/
     QUIT phase309.  Each: acked kv survives respawn,
     socket unlinked, exit 0 (not signal death). *)
  List.iter
    (fun (label, sig_) ->
      let file = small_db ("sig" ^ label) in
      let sock = file ^ ".sock" in
      let pid = spawn file sock [] in
      let client = connect sock file in
      check
        (label ^ " daemon kv_set acked")
        (Duck_serve.call client "kv_set" [ "a"; "1" ] = Ok []);
      Unix.kill pid sig_;
      let status = wait_status pid in
      check
        (label ^ " daemon exits 0, socket unlinked")
        (status = Some (Unix.WEXITED 0)
         && not (Sys.file_exists sock));
      (try Duck_serve.close_client client
       with Unix.Unix_error _ -> ());
      check (label ^ " integrity after signal")
        (integrity_ok file);
      let pid2 = spawn file sock [] in
      let client2 = connect sock file in
      check
        (label ^ " acked kv present after respawn")
        (Duck_serve.call client2 "kv_get" [ "a" ]
         = Ok [ "1"; "1" ]);
      (try Duck_serve.close_client client2
       with Unix.Unix_error _ -> ());
      kill_tree file pid2)
    [ ("TERM", Sys.sigterm); ("INT", Sys.sigint);
      ("HUP", Sys.sighup); ("QUIT", Sys.sigquit) ];
  (* sealed daemon HUP: no plaintext work left in
     /dev/shm sealed tmp dirs *)
  let sealed_tmp_dirs () =
    match Sys.readdir "/dev/shm" with
    | exception Sys_error _ -> []
    | names ->
        Array.to_list names
        |> List.filter (fun n ->
               String.length n > 13
               && String.sub n 0 13 = ".duck-sealed-")
  in
  let sealed_file = small_db "sealedhup" in
  let code, _ = run_capture [| duck; "seal"; sealed_file |] in
  check "seal for HUP trial" (code = 0);
  let before = sealed_tmp_dirs () in
  let sock = sealed_file ^ ".sock" in
  let pid = spawn sealed_file sock [] in
  let client = connect sock sealed_file in
  check "sealed daemon kv_set acked"
    (Duck_serve.call client "kv_set" [ "sec"; "value309" ]
     = Ok []);
  let during =
    List.filter
      (fun d -> not (List.mem d before))
      (sealed_tmp_dirs ())
  in
  check "sealed session tmp dir exists while running"
    (during <> []);
  Unix.kill pid Sys.sighup;
  let status = wait_status pid in
  check "sealed daemon HUP exits 0"
    (status = Some (Unix.WEXITED 0));
  (try Duck_serve.close_client client
   with Unix.Unix_error _ -> ());
  check "sealed plaintext work dir removed on HUP"
    (List.for_all
       (fun d ->
         not (Sys.file_exists (Filename.concat "/dev/shm" d)))
       during);
  (* stale sweep: fake dead-pid dir removed on next
     sealed open, live-pid dir kept *)
  let dead_dir =
    Filename.concat "/dev/shm"
      ".duck-sealed-99999999-phase309dead"
  in
  (try Unix.mkdir dead_dir 0o700 with Unix.Unix_error _ -> ());
  write_file (Filename.concat dead_dir "work.duck") "plain";
  let live_dir =
    Printf.sprintf "/dev/shm/.duck-sealed-%d-phase309live"
      (Unix.getpid ())
  in
  (try Unix.mkdir live_dir 0o700 with Unix.Unix_error _ -> ());
  write_file (Filename.concat live_dir "work.duck") "plain";
  Duck_sealed.sweep_stale_tmp ();
  check "sweep removes dead-pid sealed tmp"
    (not (Sys.file_exists dead_dir));
  check "sweep keeps live-pid sealed tmp"
    (Sys.file_exists live_dir);
  (try Unix.unlink (Filename.concat live_dir "work.duck")
   with Unix.Unix_error _ -> ());
  (try Unix.rmdir live_dir with Unix.Unix_error _ -> ());
  (* SIGPIPE: client vanishes mid-reply x5, daemon
     stays alive and keeps acking *)
  let pipe_file = small_db "pipe" in
  let pipe_sock = pipe_file ^ ".sock" in
  let pipe_pid = spawn pipe_file pipe_sock [] in
  for _ = 1 to 5 do
    let c = connect pipe_sock pipe_file in
    ignore (Duck_serve.call c "row_list" [ "t" ]);
    (try Duck_serve.close_client c
     with Unix.Unix_error _ -> ())
  done;
  Unix.sleepf 0.3;
  let c = connect pipe_sock pipe_file in
  check "daemon alive+acking after client vanish x5"
    (Duck_serve.call c "kv_set" [ "x"; "y" ] = Ok []);
  (try Duck_serve.close_client c with Unix.Unix_error _ -> ());
  kill_tree pipe_file pipe_pid;
  (* CLI dump into closed pipe: EPIPE classified,
     never SIGPIPE death.  Big base dump exceeds the
     pipe buffer, head exits early. *)
  let dump_code, dump_out =
    run_capture
      [| "/bin/bash"; "-c";
         Printf.sprintf
           "%s dump %s | head -c 10 >/dev/null; \
            echo rc=${PIPESTATUS[0]}"
           duck base_file |]
  in
  check "CLI dump closed pipe not SIGPIPE-killed"
    (dump_code = 0
     && (contains dump_out "rc=0" || contains dump_out "rc=1"));
  (* TERM mid-write: acked subset survives, integrity
     holds, socket gone.  Writer thread pipelines big
     kv_sets; main thread TERMs the daemon. *)
  let term_file = small_db "termmid" in
  let term_sock = term_file ^ ".sock" in
  let term_pid = spawn term_file term_sock [] in
  let term_client = connect term_sock term_file in
  let acked = ref [] in
  let big_value = String.make 200_000 'x' in
  let writer =
    Thread.create
      (fun () ->
        try
          for i = 0 to 199 do
            match
              Duck_serve.call term_client "kv_set"
                [ Printf.sprintf "k%d" i; big_value ]
            with
            | Ok [] -> acked := i :: !acked
            | _ -> raise Exit
          done
        with _ -> ())
      ()
  in
  Unix.sleepf 0.15;
  Unix.kill term_pid Sys.sigterm;
  let status = wait_status term_pid in
  Thread.join writer;
  check "TERM mid-write exits 0, socket unlinked"
    (status = Some (Unix.WEXITED 0)
     && not (Sys.file_exists term_sock));
  check "TERM mid-write integrity" (integrity_ok term_file);
  let pid2 = spawn term_file term_sock [] in
  let client2 = connect term_sock term_file in
  check "TERM mid-write acked subset present"
    (List.for_all
       (fun i ->
         match
           Duck_serve.call client2 "kv_get"
             [ Printf.sprintf "k%d" i ]
         with
         | Ok [ "1"; v ] -> v = big_value
         | _ -> false)
       !acked);
  Printf.printf "bench309 term-midwrite acked=%d\n%!"
    (List.length !acked);
  (try Duck_serve.close_client client2
   with Unix.Unix_error _ -> ());
  kill_tree term_file pid2;
  (* CLI vacuum killed by INT/TERM/HUP: integrity
     holds (orphan temp may remain, bound) *)
  List.iter
    (fun (label, sig_) ->
      let file =
        Filename.concat dir ("vac" ^ label ^ ".duck")
      in
      copy_file base_file file;
      let pid =
        Unix.create_process duck
          [| duck; "vacuum"; file |]
          Unix.stdin Unix.stdout Unix.stderr
      in
      Unix.sleepf 0.02;
      (try Unix.kill pid sig_ with Unix.Unix_error _ -> ());
      ignore (wait_status pid);
      check
        ("CLI vacuum " ^ label ^ " integrity holds")
        (integrity_ok file))
    [ ("INT", Sys.sigint); ("TERM", Sys.sigterm);
      ("HUP", Sys.sighup) ];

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
  Printf.printf "bench309 big base_bytes=%d\n%!" big_len;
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
      "bench309 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench309 big ab median load off=%.2f on=%.2f save \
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
      "bench309 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench309 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench309 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt305-%d-%d" w i;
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
    "bench309 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench309 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench309 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench309 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase309 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

