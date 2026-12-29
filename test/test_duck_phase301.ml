(* Phase 301: database file deleted / moved away
   under a live db value / daemon (lion maintenance
   ordering, real deployment accident: rm / mv of
   the data file or its directory while the process
   runs).  Before: [stale_base] answered false for a
   missing file -- a resident db value silently
   resurrected the deleted database at the old path
   (split-brain vs the moved copy), a lazy one failed
   [load: No such file], and the daemon failure
   reload reset memory to an empty database.  Now
   plaintext saves refuse classified [vanished]
   (journal retained, restore + retry lands), the
   daemon reload retains state, and the sealed
   append arm reseals a missing envelope per the
   phase-286 contract.  libsqlite rides its open fd
   (oracle pinned; divergence stated).  Guard
   re-measures: hot tree Pss, fts_create vs sqlite
   rebuild, checkpoint tail, CJK superset, big load
   full-region hash, hardlink repin.  Synthetic
   20000 rows, warmup 2 + measure 5 medians where
   timed; ack fsync unchanged; PIE.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase301.exe *)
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
      (Printf.sprintf "duck301-%s-%d" label (Unix.getpid ()))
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
  let dir = tmpdir "bench" in
  Printf.printf "bench301 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase300 section present"
    (contains duck_doc "第三百阶段");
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
  Printf.printf "bench301 base_bytes=%d loadavg %s\n%!" base_len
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
  let _is_link p = (Unix.lstat p).Unix.st_kind = Unix.S_LNK in
  let small_db rows =
    let d = D.open_db () in
    must (D.create_table_classified d "t" [ "id"; "body"; "n" ]);
    List.iter
      (fun k ->
        must
          (D.insert_classified d "t"
             [ D.Text k; D.Text ("body " ^ k); D.Int 301L ]))
      rows;
    d
  in
  let insert301 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 301L ])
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
      [ "t"; "T" ^ key; "T" ^ body; "I301" ]
  in
  let _row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in
  (* ---- dimension: database file deleted / moved
     away under a live db value / daemon (phase301
     fix).  Before: [stale_base] answered false for a
     missing file, so a resident db value silently
     resurrected the deleted database at the old path
     (split-brain against the moved copy), a lazy one
     failed [load: No such file], and the daemon's
     failure reload reset memory to an empty database
     ([no such table] after one refused write).
     libsqlite rides its open fd: read/write keep
     working on the unlinked inode, path stays absent,
     acked writes vanish at close (oracle below).
     Duck plaintext refuses classified [vanished],
     journal retained; restore + retry lands.  Sealed
     keeps phase286: missing envelope reseals from
     the work file (append arm fixed to match). ---- *)
  let is_vanished = function
    | Error e -> contains e.D.message "base file vanished under us"
    | Ok _ -> false
  in
  let tmp_orphans () =
    Sys.readdir dir |> Array.to_list
    |> List.filter (fun f ->
           contains f ".tmp." || contains f ".ckpt.")
  in
  (* loaded db, file deleted: refused, absent,
     restore identical bytes, same-value retry lands *)
  let del_file = Filename.concat dir "del301.duck" in
  must (D.save_classified (small_db [ "a1"; "a2" ]) del_file);
  let del_bytes = read_file del_file in
  let del_db = load_or_fail del_file in
  Unix.unlink del_file;
  insert301 del_db "a3";
  let del_save = D.save_classified del_db del_file in
  let del_absent = not (Sys.file_exists del_file) in
  write_file del_file del_bytes;
  let del_retry = D.save_classified del_db del_file in
  check "loaded delete: save vanished-refused, restore retry lands"
    (is_vanished del_save && del_absent && del_retry = Ok ()
     && count_key (load_or_fail del_file) "a1" = 1
     && count_key (load_or_fail del_file) "a3" = 1
     && tmp_orphans () = []);
  (* rename away: refused, moved copy untouched,
     rename back, retry lands *)
  let mv_file = Filename.concat dir "mv301.duck" in
  let mv_moved = Filename.concat dir "mv301-moved.duck" in
  must (D.save_classified (small_db [ "b1" ]) mv_file);
  let mv_db = load_or_fail mv_file in
  Unix.rename mv_file mv_moved;
  insert301 mv_db "b2";
  let mv_save = D.save_classified mv_db mv_file in
  let mv_untouched =
    not (Sys.file_exists mv_file)
    && count_key (load_or_fail mv_moved) "b1" = 1
    && count_key (load_or_fail mv_moved) "b2" = 0
  in
  Unix.rename mv_moved mv_file;
  check "rename away: save refused, moved untouched, retry lands"
    (is_vanished mv_save && mv_untouched
     && D.save_classified mv_db mv_file = Ok ()
     && count_key (load_or_fail mv_file) "b2" = 1);
  (* resident in-memory db saved once, then deleted:
     no silent resurrection *)
  let mem_file = Filename.concat dir "mem301.duck" in
  let mem_db = small_db [ "m1" ] in
  must (D.save_classified mem_db mem_file);
  let mem_bytes = read_file mem_file in
  Unix.unlink mem_file;
  insert301 mem_db "m2";
  let mem_save = D.save_classified mem_db mem_file in
  let mem_absent = not (Sys.file_exists mem_file) in
  (* resident rows still readable, save-as is the
     recovery path while the base is gone *)
  let mem_as = Filename.concat dir "mem301-as.duck" in
  let mem_read = count_key mem_db "m1" in
  let mem_save_as = D.save_classified mem_db mem_as in
  write_file mem_file mem_bytes;
  check "resident delete: no resurrection, save-as + restore retry"
    (is_vanished mem_save && mem_absent && mem_read = 1
     && mem_save_as = Ok ()
     && count_key (load_or_fail mem_as) "m2" = 1
     && D.save_classified mem_db mem_file = Ok ()
     && count_key (load_or_fail mem_file) "m2" = 1);
  (* parent directory renamed away, then a fresh
     empty directory at the old path: still refused,
     nothing created in the new directory *)
  let sub = Filename.concat dir "sub301" in
  Unix.mkdir sub 0o700;
  let sub_file = Filename.concat sub "c.duck" in
  must (D.save_classified (small_db [ "c1" ]) sub_file);
  let sub_db = load_or_fail sub_file in
  Unix.rename sub (Filename.concat dir "sub301-moved");
  insert301 sub_db "c2";
  let dir_save = D.save_classified sub_db sub_file in
  Unix.mkdir sub 0o700;
  let dir_new_save = D.save_classified sub_db sub_file in
  let dir_new_empty = not (Sys.file_exists sub_file) in
  Unix.rmdir sub;
  Unix.rename (Filename.concat dir "sub301-moved") sub;
  check "dir renamed/new empty dir: refused, restore retry lands"
    (is_vanished dir_save && is_vanished dir_new_save
     && dir_new_empty
     && D.save_classified sub_db sub_file = Ok ()
     && count_key (load_or_fail sub_file) "c2" = 1);
  (* snapshot / compact / checkpoint / no-op save
     entries refuse the same way *)
  let ent_file = Filename.concat dir "ent301.duck" in
  must (D.save_classified (small_db [ "e1" ]) ent_file);
  let ent_bytes = read_file ent_file in
  let ent_db = load_or_fail ent_file in
  Unix.unlink ent_file;
  let noop_save = D.save_classified ent_db ent_file in
  insert301 ent_db "e2";
  let snap_save = D.save_snapshot ent_db ent_file in
  let compact_save = D.compact_classified ent_db ent_file in
  let ckpt_save =
    match D.checkpoint_db ent_db ent_file D.Restart with
    | Ok _ -> Ok ()
    | Error e -> Error e
  in
  let ent_absent = not (Sys.file_exists ent_file) in
  write_file ent_file ent_bytes;
  check "snapshot/compact/checkpoint/noop vanished-refused"
    (is_vanished noop_save && is_vanished snap_save
     && is_vanished compact_save && is_vanished ckpt_save
     && ent_absent
     && D.save_classified ent_db ent_file = Ok ()
     && count_key (load_or_fail ent_file) "e2" = 1);
  (* fresh db to a new path unaffected; lazy read /
     save-as after delete is the stated bound (rows
     exist only in the vanished file, io refusal --
     sqlite serves them from its fd, divergence) *)
  let fresh_file = Filename.concat dir "fresh301.duck" in
  let lazy_file = Filename.concat dir "lazy301.duck" in
  must (D.save_classified (small_db [ "l1" ]) lazy_file);
  let lazy_db = load_or_fail lazy_file in
  Unix.unlink lazy_file;
  let lazy_read = count_key lazy_db "l1" in
  let lazy_as =
    D.save_classified lazy_db
      (Filename.concat dir "lazy301-as.duck")
  in
  check "fresh save ok; lazy read/save-as after delete io bound"
    (D.save_classified (small_db [ "f1" ]) fresh_file = Ok ()
     && count_key (load_or_fail fresh_file) "f1" = 1
     && lazy_read = -1
     && (match lazy_as with Error _ -> true | Ok () -> false)
     && not
          (Sys.file_exists
             (Filename.concat dir "lazy301-as.duck")));
  (* daemon plaintext: rename away under the daemon,
     write refused vanished, daemon alive, state not
     wiped, rename back, retry lands, acked intact *)
  let dm_file = Filename.concat dir "daemon301.duck" in
  let dm_moved = Filename.concat dir "daemon301-moved.duck" in
  must (D.save_classified (small_db [ "dm0" ]) dm_file);
  let dm_sock = Filename.concat dir "daemon301.sock" in
  let dm_pid = spawn dm_file dm_sock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dm_sock));
  let dm_client = connect dm_sock dm_file in
  let dm_put1 =
    Duck_serve.call dm_client "row_put"
      [ "t"; "Tdm1"; "Tbody dm1"; "I301" ]
  in
  Unix.rename dm_file dm_moved;
  let dm_ping1 = Duck_serve.call dm_client "ping" [] in
  let dm_put2 =
    Duck_serve.call dm_client "row_put"
      [ "t"; "Tdm2"; "Tbody dm2"; "I301" ]
  in
  let dm_ping2 = Duck_serve.call dm_client "ping" [] in
  let dm_get0 =
    Duck_serve.call dm_client "row_get" [ "t"; "1"; "id"; "Tdm0" ]
  in
  Printf.printf "bench301 daemon vanished put=%s get0=%s\n%!"
    (match dm_put2 with
     | Ok _ -> "ok"
     | Error e -> "err:" ^ e.D.message)
    (match dm_get0 with
     | Ok cells -> "ok:" ^ String.concat "," cells
     | Error e -> "err:" ^ e.D.message);
  Unix.rename dm_moved dm_file;
  let dm_retry =
    Duck_serve.call dm_client "row_put"
      [ "t"; "Tdm2"; "Tbody dm2"; "I301" ]
  in
  Duck_serve.close_client dm_client;
  kill_tree dm_file dm_pid;
  Printf.printf
    "bench301 daemon retry=%s counts dm0=%d dm1=%d dm2=%d\n%!"
    (match dm_retry with
     | Ok _ -> "ok"
     | Error e -> "err:" ^ e.D.message)
    (count_key (load_or_fail dm_file) "dm0")
    (count_key (load_or_fail dm_file) "dm1")
    (count_key (load_or_fail dm_file) "dm2");
  check "daemon rename-away: vanished refusal, alive, retry lands"
    (dm_put1 = Ok [] && dm_ping1 = Ok [ "pong" ]
     && (match dm_put2 with
         | Error e ->
             contains e.D.message "base file vanished under us"
         | Ok _ -> false)
     && dm_ping2 = Ok [ "pong" ]
     && (match dm_get0 with
         | Error e ->
             not (contains e.D.message "no such table")
         | Ok _ -> true)
     && dm_retry = Ok []
     && count_key (load_or_fail dm_file) "dm0" = 1
     && count_key (load_or_fail dm_file) "dm1" = 1
     && count_key (load_or_fail dm_file) "dm2" = 1);
  (* daemon sealed: envelope deleted, next write
     reseals from the work file (phase286 contract,
     append arm fixed), acked rows intact *)
  let machine_id =
    Printf.sprintf "synthetic-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  let sealed_src = Filename.concat dir "sealed-src301.duck" in
  must (D.save_classified (small_db [ "s1" ]) sealed_src);
  let sealed_file = Filename.concat dir "sealed301.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None ~machine_id:(Some machine_id) sealed_src
       sealed_file
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  let sealed_sock = Filename.concat dir "sealed301.sock" in
  let sealed_pid =
    spawn sealed_file sealed_sock
      [ "OPENCODE_DUCK_SEALED_MODE=machine";
        "DUCK_MACHINE_ID=" ^ machine_id ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sealed_sock));
  let sealed_client = connect sealed_sock sealed_file in
  let sealed_put1 =
    Duck_serve.call sealed_client "row_put"
      [ "t"; "Ts2"; "Tbody s2"; "I301" ]
  in
  Unix.unlink sealed_file;
  let sealed_put2 =
    Duck_serve.call sealed_client "row_put"
      [ "t"; "Ts3"; "Tbody s3"; "I301" ]
  in
  let sealed_back = Sys.file_exists sealed_file in
  let sealed_get1 =
    Duck_serve.call sealed_client "row_get"
      [ "t"; "1"; "id"; "Ts1" ]
  in
  let sealed_get3 =
    Duck_serve.call sealed_client "row_get"
      [ "t"; "1"; "id"; "Ts3" ]
  in
  let sealed_ping = Duck_serve.call sealed_client "ping" [] in
  Duck_serve.close_client sealed_client;
  kill_tree sealed_file sealed_pid;
  check "sealed delete: write reseals, acked intact, alive"
    (sealed_put1 = Ok [] && sealed_put2 = Ok [] && sealed_back
     && (match sealed_get1 with Ok (_ :: _) -> true | _ -> false)
     && (match sealed_get3 with Ok (_ :: _) -> true | _ -> false)
     && sealed_ping = Ok [ "pong" ]);
  (* CLI on a missing file: classified exit 1 *)
  let cli_missing = Filename.concat dir "missing301.duck" in
  let cli_vac_code, _ =
    run_capture [| duck; "vacuum"; cli_missing |]
  in
  let cli_ck_code, _ =
    run_capture [| duck; "checkpoint"; cli_missing; "truncate" |]
  in
  check "cli vacuum/checkpoint missing file exit 1"
    (cli_vac_code = 1 && cli_ck_code = 1
     && not (Sys.file_exists cli_missing));
  (* sqlite oracle: fd semantics -- read/write after
     delete succeed on the unlinked inode, path stays
     absent, acked writes vanish at close/reopen.
     Duck plaintext refusal is the divergence. *)
  let sq_py = Filename.concat dir "oracle301.py" in
  write_file sq_py
    "import os, sqlite3, sys\n\
     p = sys.argv[1]\n\
     con = sqlite3.connect(p)\n\
     con.execute('PRAGMA journal_mode=WAL')\n\
     con.execute('CREATE TABLE t(id TEXT)')\n\
     con.execute(\"INSERT INTO t VALUES('a1')\")\n\
     con.commit()\n\
     os.unlink(p)\n\
     for suf in ('-wal', '-shm'):\n\
     \    try: os.unlink(p + suf)\n\
     \    except OSError: pass\n\
     print('read=' + str(con.execute('SELECT id FROM t').fetchall()))\n\
     con.execute(\"INSERT INTO t VALUES('a2')\")\n\
     con.commit()\n\
     print('write=ok rows=' + str(con.execute('SELECT count(*) FROM t').fetchone()[0]))\n\
     print('exists=' + str(os.path.exists(p)))\n\
     con.close()\n\
     con2 = sqlite3.connect(p)\n\
     print('reopen_tables=' + str(con2.execute(\"SELECT name FROM sqlite_master\").fetchall()))\n";
  let sq_code, sq_out =
    run_capture
      [| "python3"; sq_py; Filename.concat dir "oracle301.db" |]
  in
  Printf.printf "bench301 sqlite oracle rc=%d\n%s%!" sq_code sq_out;
  check "sqlite oracle fd semantics after delete (divergence)"
    (sq_code = 0 && contains sq_out "read=[('a1',)]"
     && contains sq_out "write=ok rows=2"
     && contains sq_out "exists=False"
     && contains sq_out "reopen_tables=[]");


  (* hardlink bound repin (phase297) *)
  let h1 = Filename.concat dir "h1.duck" in
  let h2 = Filename.concat dir "h2.duck" in
  must (D.save_classified (small_db [ "h0" ]) h1);
  Unix.link h1 h2;
  let dha = load_or_fail h1 in
  insert301 dha "ha";
  let hl_append = D.save_classified dha h1 = Ok () in
  let hl_shared =
    hl_append
    && (Unix.stat h1).Unix.st_ino = (Unix.stat h2).Unix.st_ino
    && count_key (load_or_fail h2) "ha" = 1
  in
  insert301 dha "hc";
  let hl_snap = D.save_snapshot dha h1 = Ok () in
  check "hardlink append shared, snapshot breaks link (bound)"
    (hl_shared && hl_snap
     && (Unix.stat h1).Unix.st_ino <> (Unix.stat h2).Unix.st_ino
     && count_key (load_or_fail h1) "hc" = 1
     && count_key (load_or_fail h2) "hc" = 0
     && count_key (load_or_fail h2) "ha" = 1);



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
  Printf.printf "bench301 big base_bytes=%d\n%!" big_len;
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
      "bench301 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench301 big ab median load off=%.2f on=%.2f save \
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
      "bench301 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench301 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench301 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt301-%d-%d" w i;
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
    "bench301 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench301 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench301 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench301 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase301 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end
