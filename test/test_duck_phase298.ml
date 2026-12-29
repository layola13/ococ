(* Phase 298: non-regular file objects (lion
   maintenance ordering).  A db path -- or a derived
   intent/ptr/sidecar/lock/log/socket name, or an
   explicit destination -- naming a FIFO, device,
   socket or directory hung plain opens forever
   (load/open/integrity/vacuum/dump/recover/attach,
   daemon startup; /dev/zero read unbounded) and
   rename-based writes silently replaced the
   FIFO/device node with a regular file; serve
   unlinked whatever sat at the socket path.  Fix:
   O_NONBLOCK open + fstat regular-file proof on
   every user/derived read and append write,
   lstat rename-target refusal (absent/regular/
   symlink keep phase193/298 rules), stale-socket
   cleanup unlinks only socket inodes, lock/log
   derived names refuse or fall back classified.
   Zero-byte file stays corrupt bad magic (sqlite
   opens it empty; duck will not silently empty a
   truncated file -- divergence pinned).  Guard
   re-measures: hot tree Pss, fts_create vs sqlite
   rebuild, checkpoint tail, CJK superset, big load
   full-region hash, hardlink bound repin.
   Synthetic 20000 rows, warmup 2 + measure 5
   medians where timed; ack fsync unchanged; PIE.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase298.exe *)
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
      (Printf.sprintf "duck298-%s-%d" label (Unix.getpid ()))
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
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench298 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase298 section present"
    (contains duck_doc "第二百九十八阶段");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && data.[0] = '\x7f' && data.[1] = 'E'
    && Char.code data.[16] + (Char.code data.[17] lsl 8) = 3
  in
  check "duck binary is PIE (ET_DYN)" (elf_is_pie duck);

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
  Printf.printf "bench298 base_bytes=%d loadavg %s\n%!" base_len
    (loadavg ());

  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let count_key db key =
    match D.lookup_by_classified db "t" "id" (D.Text key) with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  let is_link p = (Unix.lstat p).Unix.st_kind = Unix.S_LNK in
  let small_db rows =
    let d = D.open_db () in
    must (D.create_table_classified d "t" [ "id"; "body"; "n" ]);
    List.iter
      (fun k ->
        must
          (D.insert_classified d "t"
             [ D.Text k; D.Text ("body " ^ k); D.Int 298L ]))
      rows;
    d
  in
  let insert298 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 298L ])
  in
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
  let _row_put c key body =
    Duck_serve.call c "row_put"
      [ "t"; "T" ^ key; "T" ^ body; "I298" ]
  in
  let _row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in

  (* ---- dimension: non-regular file objects
     (phase298 fix).  Hang-prone entries run in a
     forked child with a deadline: exit 0 only when
     the entry refused classified "not a regular
     file" (or the named needle); a hang is killed
     and fails the pin instead of hanging the suite. ---- *)
  let refuses_promptly needle f =
    match Unix.fork () with
    | 0 ->
        let ok =
          try
            match f () with
            | Error e -> contains e.D.message needle
            | Ok _ -> false
          with _ -> false
        in
        exit (if ok then 0 else 1)
    | pid ->
        let deadline = Unix.gettimeofday () +. 5.0 in
        let rec wait () =
          match Unix.waitpid [ Unix.WNOHANG ] pid with
          | 0, _ ->
              if Unix.gettimeofday () >= deadline then begin
                Unix.kill pid Sys.sigkill;
                ignore (Unix.waitpid [] pid);
                false
              end
              else begin
                Unix.sleepf 0.02;
                wait ()
              end
          | _, Unix.WEXITED 0 -> true
          | _, _ -> false
        in
        wait ()
  in
  let is_fifo p = (Unix.lstat p).Unix.st_kind = Unix.S_FIFO in
  let fifo = Filename.concat dir "fifo.duck" in
  Unix.mkfifo fifo 0o600;
  check "fifo load refuses promptly, fifo intact"
    (refuses_promptly "not a regular file"
       (fun () -> D.load_classified fifo)
     && is_fifo fifo);
  check "fifo open_file refuses promptly"
    (refuses_promptly "not a regular file"
       (fun () -> D.open_file_classified fifo));
  check "fifo integrity refuses promptly"
    (refuses_promptly "not a regular file"
       (fun () -> D.integrity_check_file fifo));
  check "fifo quick_check refuses promptly"
    (refuses_promptly "not a regular file"
       (fun () -> D.quick_check_file fifo));
  check "fifo vacuum refuses promptly"
    (refuses_promptly "not a regular file"
       (fun () -> D.vacuum_file fifo));
  check "fifo dump_file refuses promptly"
    (refuses_promptly "not a regular file"
       (fun () -> D.dump_file fifo));
  let rec_dst = Filename.concat dir "rec-dst.duck" in
  check "fifo recover src refuses, no dst created"
    (refuses_promptly "not a regular file"
       (fun () -> D.recover_file fifo rec_dst)
     && not (Sys.file_exists rec_dst) && is_fifo fifo);
  check "fifo attach refuses promptly"
    (refuses_promptly "not a regular file" (fun () ->
         D.attach_db_classified (small_db [ "a1" ]) ~name:"aux"
           ~path:fifo ()));
  check "fifo save refuses, fifo not replaced"
    (refuses_promptly "not a regular file"
       (fun () -> D.save_classified (small_db [ "f1" ]) fifo)
     && is_fifo fifo);
  check "fifo snapshot refuses, fifo not replaced"
    (refuses_promptly "not a regular file"
       (fun () -> D.save_snapshot (small_db [ "f1" ]) fifo)
     && is_fifo fifo);
  check "fifo backup dst refuses, fifo intact"
    (refuses_promptly "not a regular file" (fun () ->
         match D.backup_db (small_db [ "f1" ]) fifo with
         | Ok _ -> Ok ()
         | Error e -> Error e)
     && is_fifo fifo);
  check "/dev/null load refuses as character device"
    (refuses_promptly "character device"
       (fun () -> D.load_classified "/dev/null"));
  check "/dev/zero load refuses promptly (no unbounded read)"
    (refuses_promptly "character device"
       (fun () -> D.load_classified "/dev/zero"));
  let dpath = Filename.concat dir "adir" in
  Unix.mkdir dpath 0o700;
  check "directory load/save/snapshot refuse classified"
    (refuses_promptly "directory" (fun () -> D.load_classified dpath)
     && refuses_promptly "directory"
          (fun () -> D.save_snapshot (small_db [ "d1" ]) dpath)
     && (Unix.lstat dpath).Unix.st_kind = Unix.S_DIR);
  (* symlink to FIFO: stat follows, still refused;
     snapshot follow_symlink resolves to the FIFO and
     refuses without touching link or fifo *)
  let fifo_link = Filename.concat dir "fifo-link.duck" in
  Unix.symlink fifo fifo_link;
  check "symlink-to-fifo load and snapshot refuse, both intact"
    (refuses_promptly "not a regular file"
       (fun () -> D.load_classified fifo_link)
     && refuses_promptly "not a regular file"
          (fun () -> D.save_snapshot (small_db [ "f2" ]) fifo_link)
     && is_link fifo_link && is_fifo fifo);
  (* zero-byte file: corrupt bad magic pinned (sqlite
     opens it as an empty database; duck refuses to
     silently empty a truncated file).  Save onto it
     still works (append path creates the snapshot). *)
  let empty = Filename.concat dir "empty.duck" in
  write_file empty "";
  check "empty file load corrupt bad magic (pinned divergence)"
    (match D.load_classified empty with
     | Error e -> contains e.D.message "bad magic"
     | Ok _ -> false);
  let empty_save = D.save_classified (small_db [ "e1" ]) empty in
  check "save onto empty file lands and reloads exact"
    (empty_save = Ok () && count_key (load_or_fail empty) "e1" = 1);
  (* missing parent / parent-is-file stay classified,
     nothing created *)
  let missing = Filename.concat dir "nope/sub/db.duck" in
  check "missing parent save/snapshot refuse, nothing created"
    (match
       ( D.save_classified (small_db [ "m1" ]) missing,
         D.save_snapshot (small_db [ "m1" ]) missing )
     with
     | Error _, Error _ -> not (Sys.file_exists missing)
     | _ -> false);
  (* derived intent FIFO: load must not hang reading it *)
  let intent_db = Filename.concat dir "intent.duck" in
  must (D.save_classified (small_db [ "i1" ]) intent_db);
  Unix.mkfifo (intent_db ^ ".duck-txn") 0o600;
  check "fifo txn intent load refuses promptly, db intact"
    (refuses_promptly "not a regular file"
       (fun () -> D.load_classified intent_db)
     && is_fifo (intent_db ^ ".duck-txn"));
  Unix.unlink (intent_db ^ ".duck-txn");
  check "intent fifo removed, db loads exact again"
    (count_key (load_or_fail intent_db) "i1" = 1);
  (* sealed entries on FIFO src/dst *)
  let machine_id =
    Printf.sprintf "synthetic-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  check "seal src fifo refuses promptly"
    (refuses_promptly "not a regular file" (fun () ->
         Duck_sealed.seal_file ~mode:Duck_sealed.Machine
           ~passphrase:None ~machine_id:(Some machine_id) fifo
           (Filename.concat dir "sealed-out.duck")));
  let seal_src = Filename.concat dir "seal-src.duck" in
  must (D.save_classified (small_db [ "s1" ]) seal_src);
  check "seal dst fifo refuses, fifo intact"
    (refuses_promptly "not a regular file" (fun () ->
         Duck_sealed.seal_file ~mode:Duck_sealed.Machine
           ~passphrase:None ~machine_id:(Some machine_id) seal_src
           fifo)
     && is_fifo fifo);
  check "sealed info fifo refuses promptly"
    (refuses_promptly "not a regular file"
       (fun () -> Duck_sealed.info_file fifo));
  (* FTS sidecar FIFO: load rebuilds, persist refuses
     to replace it, search stays exact *)
  let fts_file = Filename.concat dir "fts.duck" in
  let fdb = small_db [ "f1" ] in
  must (D.save_classified fdb fts_file);
  (match
     Duck_fts.create_with_tokenizer fdb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified fdb fts_file);
  Unix.mkfifo (fts_file ^ ".ftsidx") 0o600;
  let fmgr = Duck_fts.create_manager fts_file in
  fmgr.Duck_fts.drop_doc_rows <- true;
  let fts_ok =
    match Duck_fts.refresh fmgr fdb "t_fts" with
    | Ok () -> (
        match Duck_fts.search fmgr fdb "t_fts" "body" 100 with
        | Ok (_, hits) -> List.length hits = 1
        | Error _ -> false)
    | Error _ -> false
  in
  check "fts sidecar fifo: refresh+search exact, fifo intact"
    (fts_ok && is_fifo (fts_file ^ ".ftsidx"));
  (* lock/log derived names *)
  let lock_db = Filename.concat dir "lockdb.duck" in
  must (D.save_classified (small_db [ "l1" ]) lock_db);
  Unix.mkfifo (lock_db ^ ".lock") 0o600;
  check "backend fifo lock refuses classified"
    (match Duck_backend.with_file_lock lock_db (fun () -> ()) with
     | Error e -> contains e.D.message "not a regular file"
     | Ok () -> false);
  let log_fifo = Filename.concat dir "x.daemon.log" in
  Unix.mkfifo log_fifo 0o600;
  let log_fd = Duck_client.open_log_append log_fifo in
  let log_write =
    try
      ignore (Unix.write_substring log_fd "note\n" 0 5);
      true
    with Unix.Unix_error _ -> false
  in
  Unix.close log_fd;
  check "fifo daemon log falls back, no hang, fifo intact"
    (log_write && is_fifo log_fifo);
  (* daemon shapes: FIFO db, empty db, socket path
     regular/symlink/dir/fifo, serve.lock FIFO,
     stale socket reuse *)
  let run_daemon_expect_exit file sock env_extra =
    let pid = spawn file sock env_extra in
    let deadline = Unix.gettimeofday () +. 5.0 in
    let rec wait () =
      match Unix.waitpid [ Unix.WNOHANG ] pid with
      | 0, _ ->
          if Unix.gettimeofday () >= deadline then begin
            kill_tree file pid;
            None
          end
          else begin
            Unix.sleepf 0.02;
            wait ()
          end
      | _, Unix.WEXITED n -> Some n
      | _, _ -> Some (-1)
    in
    wait ()
  in
  let dmn_sock = Filename.concat dir "dmn.sock" in
  check "daemon serve fifo db exits classified, no socket"
    (run_daemon_expect_exit fifo dmn_sock [] <> None
     && not (Sys.file_exists dmn_sock) && is_fifo fifo);
  let empty2 = Filename.concat dir "empty2.duck" in
  write_file empty2 "";
  check "daemon serve empty db exits, file untouched"
    (run_daemon_expect_exit empty2 dmn_sock [] <> None
     && (Unix.stat empty2).Unix.st_size = 0);
  let good_db = Filename.concat dir "good.duck" in
  copy_file base_file good_db;
  let sock_victim = Filename.concat dir "sock-victim.txt" in
  write_file sock_victim "keep-me";
  check "daemon socket path regular file refused, intact"
    (run_daemon_expect_exit good_db sock_victim [] <> None
     && read_file sock_victim = "keep-me");
  let sock_link = Filename.concat dir "sock-link" in
  Unix.symlink sock_victim sock_link;
  check "daemon socket path symlink refused, both intact"
    (run_daemon_expect_exit good_db sock_link [] <> None
     && is_link sock_link && read_file sock_victim = "keep-me");
  let sock_dir = Filename.concat dir "sock-dir" in
  Unix.mkdir sock_dir 0o700;
  check "daemon socket path directory refused, intact"
    (run_daemon_expect_exit good_db sock_dir [] <> None
     && (Unix.lstat sock_dir).Unix.st_kind = Unix.S_DIR);
  let sock_fifo = Filename.concat dir "sock-fifo" in
  Unix.mkfifo sock_fifo 0o600;
  check "daemon socket path fifo refused, intact"
    (run_daemon_expect_exit good_db sock_fifo [] <> None
     && is_fifo sock_fifo);
  let lockfifo_db = Filename.concat dir "lockfifo.duck" in
  copy_file base_file lockfifo_db;
  Unix.mkfifo (lockfifo_db ^ ".serve.lock") 0o600;
  check "daemon serve.lock fifo refuses promptly"
    (run_daemon_expect_exit lockfifo_db dmn_sock [] <> None
     && is_fifo (lockfifo_db ^ ".serve.lock"));
  (* stale socket inode is still cleaned and served *)
  let stale_sock = Filename.concat dir "stale.sock" in
  let stale_fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Unix.bind stale_fd (Unix.ADDR_UNIX stale_sock);
  Unix.close stale_fd;
  let stale_pid = spawn good_db stale_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists stale_sock));
  let stale_c = connect stale_sock good_db in
  let stale_ping = Duck_serve.call stale_c "ping" [] in
  Duck_serve.close_client stale_c;
  kill_tree good_db stale_pid;
  check "stale socket inode cleaned, daemon serves"
    (match stale_ping with Ok _ -> true | Error _ -> false);
  (* hardlink bound repin (phase297): append shares
     the inode, snapshot rename breaks the link *)
  let h1 = Filename.concat dir "h1.duck" in
  let h2 = Filename.concat dir "h2.duck" in
  must (D.save_classified (small_db [ "h0" ]) h1);
  Unix.link h1 h2;
  let dha = load_or_fail h1 in
  insert298 dha "ha";
  let hl_append = D.save_classified dha h1 = Ok () in
  let hl_shared =
    hl_append
    && (Unix.stat h1).Unix.st_ino = (Unix.stat h2).Unix.st_ino
    && count_key (load_or_fail h2) "ha" = 1
  in
  insert298 dha "hc";
  let hl_snap = D.save_snapshot dha h1 = Ok () in
  check "hardlink append shared, snapshot breaks link (bound)"
    (hl_shared && hl_snap
     && (Unix.stat h1).Unix.st_ino <> (Unix.stat h2).Unix.st_ino
     && count_key (load_or_fail h1) "hc" = 1
     && count_key (load_or_fail h2) "hc" = 0
     && count_key (load_or_fail h2) "ha" = 1);
  (* phase296 repin: complete-but-invalid tail refuses,
     file untouched (bound awaiting lion ruling) *)
  let torn_file = Filename.concat dir "torn298.duck" in
  let tdb = small_db [ "t1" ] in
  must (D.save_classified tdb torn_file);
  must
    (D.insert_classified tdb "t"
       [ D.Text "t2"; D.Text (String.make 5000 'b'); D.Int 298L ]);
  must (D.save_classified tdb torn_file);
  let torn_bytes = Bytes.of_string (read_file torn_file) in
  let flip_at = Bytes.length torn_bytes - 100 in
  Bytes.set torn_bytes flip_at
    (Char.chr (Char.code (Bytes.get torn_bytes flip_at) lxor 0xff));
  write_file torn_file (Bytes.to_string torn_bytes);
  let torn_before = read_file torn_file in
  let torn_refused =
    match D.load_classified torn_file with
    | Error e -> contains e.D.message "corrupt"
    | Ok _ -> false
  in
  check "phase296 complete-invalid tail refuses (repin)"
    (torn_refused && read_file torn_file = torn_before);
  (* sqlite oracle: empty file opens as empty db;
     FIFO database hangs (duck refuses instead) *)
  let oracle_py = Filename.concat dir "nonreg-oracle.py" in
  write_file oracle_py
    "import sqlite3, sys, os, subprocess\n\
     d = sys.argv[1]\n\
     e = os.path.join(d, 'sq-empty.db')\n\
     open(e, 'w').close()\n\
     con = sqlite3.connect(e)\n\
     con.execute('CREATE TABLE t(x)')\n\
     con.execute('INSERT INTO t VALUES(1)')\n\
     con.commit()\n\
     print('sq_empty_rows=%s' % con.execute('SELECT count(*) FROM t').fetchone()[0])\n\
     con.close()\n\
     f = os.path.join(d, 'sq-fifo.db')\n\
     os.mkfifo(f)\n\
     try:\n\
     \    subprocess.run(['sqlite3', f, 'SELECT 1;'], timeout=3,\n\
     \                   capture_output=True)\n\
     \    print('sq_fifo=returned')\n\
     except subprocess.TimeoutExpired:\n\
     \    print('sq_fifo=hangs')\n\
     h1 = os.path.join(d, 'sq-h1.db'); h2 = os.path.join(d, 'sq-h2.db')\n\
     con = sqlite3.connect(h1)\n\
     con.execute('PRAGMA journal_mode=WAL')\n\
     con.execute('CREATE TABLE t(id TEXT)')\n\
     con.execute(\"INSERT INTO t VALUES('h0')\")\n\
     con.commit(); con.close()\n\
     os.link(h1, h2)\n\
     con = sqlite3.connect(h1)\n\
     con.execute(\"INSERT INTO t VALUES('ha')\")\n\
     con.commit()\n\
     con.execute('PRAGMA wal_checkpoint(TRUNCATE)')\n\
     con.close()\n\
     print('sq_hardlink_same_ino=%s' % (os.stat(h1).st_ino == os.stat(h2).st_ino))\n";
  let ocode, oout = run_capture [| "python3"; oracle_py; dir |] in
  Printf.printf "bench298 nonreg oracle rc=%d\n%s%!" ocode oout;
  check "sqlite empty-file oracle opens empty (duck diverges)"
    (ocode = 0 && contains oout "sq_empty_rows=1");
  check "sqlite fifo oracle hangs (duck refuses instead)"
    (contains oout "sq_fifo=hangs");
  check "sqlite hardlink oracle keeps inode (duck bound differs)"
    (contains oout "sq_hardlink_same_ino=True");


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
  Printf.printf "bench298 big base_bytes=%d\n%!" big_len;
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
      "bench298 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench298 big ab median load off=%.2f on=%.2f save \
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
      "bench298 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench298 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench298 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt298-%d-%d" w i;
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
    "bench298 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench298 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench298 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench298 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase298 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

