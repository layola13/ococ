(* Phase 313: CPU limits / scheduling starvation /
   process-count limits (lion maintenance ordering).
   Probe holes: (1) RLIMIT_CPU soft expiry raises
   SIGXCPU, whose default disposition killed the
   daemon -- stale socket and, for a sealed db, the
   decrypted plaintext work file left in /dev/shm
   (direct kill and a real 1s CPU limit under
   hammering both rc=-24); the FTS helper and the
   reader had no HUP/QUIT/XCPU clean exit at all.
   (2) Thread creation failure under RLIMIT_NPROC
   (sleeper-filled task table): the FTS helper
   reaper thread raised [Sys_error] uncaught, killed
   the handler thread and dropped the client
   mid-fts_create with no in-process fallback; the
   deferred-checkpoint thread failure left
   [gc_checkpoint_running] set forever (checkpoints
   stayed 0 after slots freed, vs 1 in the control);
   the client reaper thread could escape raw into
   the spawn path.  Now SIGXCPU takes the daemon's
   clean exit (helper/reader HUP/QUIT/XCPU likewise),
   helper reaper failure kills the helper and falls
   back in-process, checkpoint spawn failure resets
   the flag for the next due commit, client reaper
   failure degrades to dead-check/at-exit reaping,
   and accept handler-thread failure drops only that
   connection (first failure logged).  Starvation
   pin: taskset single core + nice 19 + 4 hogs still
   acks and idle-exits.  Guard re-measures: hot tree
   Pss, fts_create vs sqlite rebuild, checkpoint
   tail, CJK superset, big base load hash.  Synthetic
   data only; ack fsync unchanged; PIE.  Needs
   binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase313.exe *)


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
      (Printf.sprintf "duck313-%s-%d" label (Unix.getpid ()))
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
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  let dir = tmpdir "bench" in
  Printf.printf "bench313 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase312 section present"
    (contains duck_doc "第三百一十二阶段");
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
  Printf.printf "bench313 base_bytes=%d loadavg %s\n%!" base_len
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
  let wait_status ?(timeout_s = 10.0) pid =
    let deadline = Unix.gettimeofday () +. timeout_s in
    let rec go () =
      match Unix.waitpid [ Unix.WNOHANG ] pid with
      | 0, _ ->
          if Unix.gettimeofday () >= deadline then None
          else begin Unix.sleepf 0.05; go () end
      | _, status -> Some status
      | exception Unix.Unix_error _ -> None
    in
    go ()
  in
  let exited0 = function
    | Some (Unix.WEXITED 0) -> true
    | _ -> false
  in

  (* ---- SIGXCPU: sealed daemon clean exit ---- *)
  let sealed_tmp_dirs () =
    match Sys.readdir "/dev/shm" with
    | exception Sys_error _ -> []
    | names ->
        Array.to_list names
        |> List.filter (fun n ->
               String.length n > 13
               && String.sub n 0 13 = ".duck-sealed-")
  in
  let sealed_file = small_db "sealedxcpu" in
  let code, _ = run_capture [| duck; "seal"; sealed_file |] in
  check "seal for XCPU trial" (code = 0);
  let before = sealed_tmp_dirs () in
  let ssock = sealed_file ^ ".sock" in
  let spid = spawn sealed_file ssock [] in
  let sclient = connect ssock sealed_file in
  check "sealed daemon kv_set acked (xcpu)"
    (Duck_serve.call sclient "kv_set" [ "sec"; "value313" ]
     = Ok []);
  let during =
    List.filter (fun d -> not (List.mem d before)) (sealed_tmp_dirs ())
  in
  check "sealed tmp dir exists while running (xcpu)" (during <> []);
  Unix.kill spid Sys.sigxcpu;
  check "sealed daemon SIGXCPU exits 0" (exited0 (wait_status spid));
  (try Duck_serve.close_client sclient with Unix.Unix_error _ -> ());
  check "sealed socket removed on SIGXCPU"
    (not (Sys.file_exists ssock));
  check "sealed plaintext work dir removed on SIGXCPU"
    (List.for_all
       (fun d -> not (Sys.file_exists (Filename.concat "/dev/shm" d)))
       during);
  let spid2 = spawn sealed_file ssock [] in
  let sclient2 = connect ssock sealed_file in
  check "acked sealed write survives SIGXCPU respawn"
    (Duck_serve.call sclient2 "kv_get" [ "sec" ]
     = Ok [ "1"; "value313" ]);
  Duck_serve.close_client sclient2;
  kill_tree sealed_file spid2;

  (* ---- real RLIMIT_CPU: hammer until soft expiry ---- *)
  let cpu_file = small_db "cpulimit" in
  let cpu_sock = cpu_file ^ ".sock" in
  let cpu_pid =
    Unix.create_process "sh"
      [| "sh"; "-c";
         Printf.sprintf
           "ulimit -S -t 1; exec %s serve %s %s" duck cpu_file
           cpu_sock |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists cpu_sock));
  let cpu_client = connect cpu_sock cpu_file in
  check "cpu-limit daemon kv_set acked"
    (Duck_serve.call cpu_client "kv_set" [ "k"; String.make 1000 'x' ]
     = Ok []);
  let hammered = ref 0 in
  let hammer_deadline = Unix.gettimeofday () +. 30.0 in
  let rec hammer () =
    if !hammered < 300_000
       && Unix.gettimeofday () < hammer_deadline
    then
      match Duck_serve.call cpu_client "kv_get" [ "k" ] with
      | Ok _ -> incr hammered; hammer ()
      | Error _ -> ()
  in
  hammer ();
  Printf.printf "bench313 cpu hammer calls=%d loadavg %s\n%!"
    !hammered (loadavg ());
  check "cpu limit eventually stops daemon (hammer errored)"
    (!hammered > 0 && !hammered < 300_000);
  check "cpu-limit daemon exits 0 (not SIGXCPU-killed)"
    (exited0 (wait_status cpu_pid));
  (try Duck_serve.close_client cpu_client
   with Unix.Unix_error _ -> ());
  check "cpu-limit socket removed" (not (Sys.file_exists cpu_sock));
  let cpu_pid2 = spawn cpu_file cpu_sock [] in
  let cpu_client2 = connect cpu_sock cpu_file in
  check "acked write survives cpu-limit respawn"
    (match Duck_serve.call cpu_client2 "kv_get" [ "k" ] with
     | Ok ("1" :: v :: _) -> String.length v = 1000
     | _ -> false);
  Duck_serve.close_client cpu_client2;
  kill_tree cpu_file cpu_pid2;

  (* ---- reader / helper HUP-QUIT-XCPU clean exit ---- *)
  let reader_file = small_db "readerxcpu" in
  List.iter
    (fun (label, sig_) ->
      let rsock =
        Filename.concat dir (Printf.sprintf "reader-%s.sock" label)
      in
      let rpid =
        Unix.create_process_env reader
          [| reader; "serve"; reader_file; rsock |]
          (Unix.environment ()) Unix.stdin Unix.stdout Unix.stderr
      in
      ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists rsock));
      Unix.kill rpid sig_;
      check
        (Printf.sprintf "reader %s exits 0 + socket removed" label)
        (exited0 (wait_status rpid) && not (Sys.file_exists rsock)))
    [ ("xcpu", Sys.sigxcpu); ("quit", Sys.sigquit);
      ("hup", Sys.sighup) ];
  let helper_file = small_db "helperxcpu" in
  List.iter
    (fun (label, sig_) ->
      let hsock =
        Filename.concat dir (Printf.sprintf "helper-%s.sock" label)
      in
      let hpid =
        Unix.create_process_env duck
          [| duck; "fts-serve"; helper_file; hsock |]
          (Unix.environment ()) Unix.stdin Unix.stdout Unix.stderr
      in
      ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists hsock));
      Unix.kill hpid sig_;
      check
        (Printf.sprintf "fts helper %s exits 0 + socket removed" label)
        (exited0 (wait_status hpid) && not (Sys.file_exists hsock)))
    [ ("xcpu", Sys.sigxcpu); ("quit", Sys.sigquit) ];

  (* ---- RLIMIT_NPROC: sleeper-filled task table ---- *)
  let uid0_threads () =
    let proc = Unix.opendir "/proc" in
    Fun.protect ~finally:(fun () -> Unix.closedir proc) (fun () ->
        let total = ref 0 in
        (try
           while true do
             let name = Unix.readdir proc in
             match int_of_string_opt name with
             | None -> ()
             | Some pid -> (
                 try
                   let lines =
                     String.split_on_char '\n'
                       (read_file
                          (Printf.sprintf "/proc/%d/status" pid))
                   in
                   let uid0 =
                     List.exists
                       (fun l ->
                         String.length l > 5
                         && String.sub l 0 4 = "Uid:"
                         && (match
                               String.split_on_char '\t' l
                               |> List.filter (fun x -> x <> "")
                             with
                             | _ :: u :: _ -> String.trim u = "0"
                             | _ -> false))
                       lines
                   in
                   if uid0 then
                     total :=
                       !total
                       + (lines
                          |> List.find_map (fun l ->
                                 if
                                   String.length l > 8
                                   && String.sub l 0 8 = "Threads:"
                                 then
                                   match
                                     String.split_on_char '\t' l
                                     |> List.filter (fun x -> x <> "")
                                   with
                                   | _ :: n :: _ ->
                                       int_of_string_opt
                                         (String.trim n)
                                   | _ -> None
                                 else None)
                          |> Option.value ~default:0)
                 with Sys_error _ -> ())
           done
         with End_of_file -> ());
        !total)
  in
  let sleepers = ref [] in
  let fill_to target =
    while uid0_threads () < target do
      sleepers :=
        Unix.create_process "sleep" [| "sleep"; "60" |] Unix.stdin
          Unix.stdout Unix.stderr
        :: !sleepers;
      Unix.sleepf 0.02
    done
  in
  let drain_sleepers () =
    List.iter
      (fun pid ->
        (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
        try ignore (Unix.waitpid [] pid)
        with Unix.Unix_error _ -> ())
      !sleepers;
    sleepers := [];
    Unix.sleepf 0.3
  in
  let spawn_nproc file sock limit =
    Unix.create_process "/bin/bash"
      [| "bash"; "-c";
         Printf.sprintf "ulimit -S -u %d; exec %s serve %s %s" limit
           duck file sock |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  (* helper spawn/reaper failure falls back in-process *)
  let nproc_file = Filename.concat dir "nproc.duck" in
  let nproc_sock = nproc_file ^ ".sock" in
  let limit1 = uid0_threads () + 12 in
  let npid = spawn_nproc nproc_file nproc_sock limit1 in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists nproc_sock));
  let nclient = connect nproc_sock nproc_file in
  check "nproc daemon create+put"
    (Duck_serve.call nclient "create_table" [ "t"; "id"; "body" ]
     = Ok []
    && Duck_serve.call nclient "row_put"
         [ "t"; "T1"; "Thello database world" ]
       = Ok []);
  fill_to (limit1 - 2);
  Printf.printf "bench313 nproc filled uid0=%d limit=%d\n%!"
    (uid0_threads ()) limit1;
  check "fts_create under task pressure ok (fallback or delegate)"
    (Duck_serve.call nclient "fts_create" [ "ft"; "t"; "body" ]
     = Ok []);
  check "fts_search under task pressure hits"
    (match Duck_serve.call nclient "fts_search" [ "ft"; "database"; "100" ] with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "handler alive after helper spawn pressure"
    (Duck_serve.call nclient "kv_set" [ "k"; "v" ] = Ok []);
  drain_sleepers ();
  Duck_serve.close_client nclient;
  kill_tree nproc_file npid;
  (* checkpoint thread failure does not wedge the flag *)
  let ck_file = Filename.concat dir "ckwedge.duck" in
  let ck_sock = ck_file ^ ".sock" in
  let limit2 = uid0_threads () + 12 in
  let ckpid = spawn_nproc ck_file ck_sock limit2 in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ck_sock));
  let ckclient = connect ck_sock ck_file in
  check "ckwedge create"
    (Duck_serve.call ckclient "create_table" [ "t"; "id"; "body" ]
     = Ok []);
  fill_to (limit2 + 3);
  let big_val = "T" ^ String.make 2000 'x' in
  let puts_ok = ref 0 in
  for i = 0 to 299 do
    if
      Duck_serve.call ckclient "row_put"
        [ "t"; Printf.sprintf "TW%d" i; big_val ]
      = Ok []
    then incr puts_ok
  done;
  check "300 writes acked under task pressure" (!puts_ok = 300);
  drain_sleepers ();
  let replaces_ok = ref 0 in
  for i = 0 to 299 do
    if
      Duck_serve.call ckclient "row_replace"
        [ "t"; "1"; "id"; Printf.sprintf "TW%d" i; big_val ]
      = Ok []
    then incr replaces_ok
  done;
  check "300 overwrites acked after slots freed" (!replaces_ok = 300);
  let checkpoints () =
    match Duck_serve.call ckclient "commit_stats" [] with
    | Ok (_ :: _ :: _ :: c :: _) ->
        int_of_string_opt c |> Option.value ~default:0
    | _ -> 0
  in
  check "checkpoint thread respawns after spawn failure (not wedged)"
    (wait_until ~timeout_s:15.0 (fun () -> checkpoints () >= 1));
  Printf.printf "bench313 ckwedge checkpoints=%d loadavg %s\n%!"
    (checkpoints ()) (loadavg ());
  Duck_serve.close_client ckclient;
  kill_tree ck_file ckpid;
  (* accept handler-thread failure: daemon stays up *)
  let acc_file = small_db "acceptnproc" in
  let acc_sock = acc_file ^ ".sock" in
  let acc_pid = spawn_nproc acc_file acc_sock 16 in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists acc_sock));
  let hello_result =
    try
      let c = Duck_serve.connect acc_sock in
      let r = Duck_serve.call c "hello" [ "1" ] in
      (try Duck_serve.close_client c with Unix.Unix_error _ -> ());
      r
    with Unix.Unix_error (e, _, _) ->
      Error (D.classified D.Io_error (Unix.error_message e))
  in
  Printf.printf "bench313 accept-under-nproc hello=%s\n%!"
    (match hello_result with
     | Ok _ -> "ok"
     | Error e -> "error:" ^ e.D.message);
  check "hello under hard task cap is classified error, not hang"
    (match hello_result with Error _ -> true | Ok _ -> false);
  check "daemon alive after accept thread failure"
    (wait_status ~timeout_s:0.2 acc_pid = None);
  Unix.kill acc_pid Sys.sigterm;
  check "accept-capped daemon TERM exits 0"
    (exited0 (wait_status acc_pid));

  (* ---- starvation: single core, nice 19, 4 hogs ---- *)
  let have_taskset =
    Sys.file_exists "/usr/bin/taskset" || Sys.file_exists "/bin/taskset"
  in
  if have_taskset then begin
    let hogs =
      List.init 4 (fun _ ->
          Unix.create_process "taskset"
            [| "taskset"; "-c"; "0"; "sh"; "-c";
               "while :; do :; done" |]
            Unix.stdin Unix.stdout Unix.stderr)
    in
    let starve_file = small_db "starve" in
    let starve_sock = starve_file ^ ".sock" in
    let env =
      Array.append (Unix.environment ())
        [| "OPENCODE_DUCK_DAEMON_IDLE_MS=2000" |]
    in
    let starve_pid =
      Unix.create_process_env "taskset"
        [| "taskset"; "-c"; "0"; "nice"; "-n"; "19"; duck; "serve";
           starve_file; starve_sock |]
        env Unix.stdin Unix.stdout Unix.stderr
    in
    ignore
      (wait_until ~timeout_s:10.0 (fun () -> Sys.file_exists starve_sock));
    let starve_client = connect starve_sock starve_file in
    let lats = ref [] in
    let starve_ok = ref true in
    for i = 0 to 9 do
      let t0 = Unix.gettimeofday () in
      (match
         Duck_serve.call starve_client "kv_set"
           [ Printf.sprintf "sk%d" i; "v" ]
       with
       | Ok [] -> ()
       | _ -> starve_ok := false);
      lats := (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
    done;
    Printf.printf "bench313 starve kv_set ms=%s loadavg %s\n%!"
      (String.concat ","
         (List.map (Printf.sprintf "%.0f") (List.rev !lats)))
      (loadavg ());
    check "starved daemon acks 10 writes (no false timeout)"
      (!starve_ok && List.for_all (fun ms -> ms < 10000.0) !lats);
    Duck_serve.close_client starve_client;
    check "starved daemon idle-exits 0"
      (exited0 (wait_status ~timeout_s:20.0 starve_pid));
    List.iter
      (fun pid ->
        (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
        try ignore (Unix.waitpid [] pid)
        with Unix.Unix_error _ -> ())
      hogs
  end
  else check "taskset present for starvation pin" false;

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
  Printf.printf "bench313 big base_bytes=%d\n%!" big_len;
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
      "bench313 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench313 big ab median load off=%.2f on=%.2f save \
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
      "bench313 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench313 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench313 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt313-%d-%d" w i;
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
    "bench313 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench313 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench313 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench313 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase313 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

