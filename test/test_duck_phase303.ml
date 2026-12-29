(* Phase 303: parent directory renamed / replaced /
   swapped for a symlink, and directory permission
   tightened, under a live db value / daemon (lion
   maintenance ordering).  Parent rename/replace and
   dangling components already refused vanished
   (phase301); a component symlink to the same dir
   follows, to an identical copy rebinds (bound).
   The true hole: a [chmod 0555] directory only
   refused rename writes for unprivileged writers;
   root silently replaced the file (phase299
   nobody-pinned bound).  Now rename entries refuse
   a no-write-bit / unwritable parent directory
   classified for every writer, append unchanged.
   libsqlite rides fd/WAL: write acks into the
   moved file after a parent rename, and refuses a
   read-only directory outright (oracle pinned;
   divergences stated).  Guard re-measures: hot
   tree Pss, fts_create vs sqlite rebuild,
   checkpoint tail, CJK superset, big load
   full-region hash, hardlink repin.  Synthetic
   20000 rows, warmup 2 + measure 5 medians where
   timed; ack fsync unchanged; PIE.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase303.exe *)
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
      (Printf.sprintf "duck303-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench303 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase302 section present"
    (contains duck_doc "第三百零二阶段");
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
  Printf.printf "bench303 base_bytes=%d loadavg %s\n%!" base_len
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
             [ D.Text k; D.Text ("body " ^ k); D.Int 303L ]))
      rows;
    d
  in
  let insert302 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 303L ])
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
      [ "t"; "T" ^ key; "T" ^ body; "I303" ]
  in
  let _row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in
  (* ---- dimension: parent directory renamed /
     replaced / swapped for a symlink, directory
     permission tightened under a live db value /
     daemon (phase303).  Probe-measured before the
     fix: parent rename, parent replaced by an
     empty dir and a dangling component all refused
     vanished on every entry with no resurrection
     (phase301 guard, path-shaped); a component
     symlink to the renamed dir itself followed and
     landed; a component symlink to an identical
     copy dir rebound and appended into the copy
     (phase287 identical-rebind bound, original
     frozen); a symlink-loop component refused io
     ELOOP classified.  The hole was the read-only
     directory: append landed (pinned divergence),
     snapshot refused only because this kernel
     denies even root here -- on a CAP_DAC_OVERRIDE
     root (container daemon) the rename silently
     replaced the file, so 0555 protected the
     database only for unprivileged writers
     (phase299 pinned that bound via a nobody
     child).  Now every rename entry refuses a
     no-write-bit / unwritable parent directory
     classified before creating its temp, whoever
     the writer is; append is unchanged.
     libsqlite rides its fd/WAL: after a parent
     rename the write acks into the moved file;
     in a read-only directory it refuses outright
     (oracle below). ---- *)
  let is_vanished = function
    | Error e -> contains e.D.message "base file vanished under us"
    | Ok _ -> false
  in
  let is_rodir = function
    | Error e -> contains e.D.message "read-only directory"
    | Ok _ -> false
  in
  let mkdir_sub name =
    let d = Filename.concat dir name in
    Unix.mkdir d 0o700;
    d
  in
  let tmp_orphans_in d =
    Sys.readdir d |> Array.to_list
    |> List.filter (fun f ->
           contains f ".tmp." || contains f ".ckpt.")
  in
  (* parent renamed: every entry vanished-refused,
     moved file byte-identical, resident rows
     readable, rename back + retry lands once *)
  let pa = mkdir_sub "pa303" in
  let pa_file = Filename.concat pa "db.duck" in
  let pa_db = small_db [ "p1" ] in
  must (D.save_classified pa_db pa_file);
  insert302 pa_db "p2";
  must (D.save_classified pa_db pa_file);
  let pa_bytes = read_file pa_file in
  let pa_moved = Filename.concat dir "pa303-moved" in
  Unix.rename pa pa_moved;
  insert302 pa_db "p3";
  let pa_append = D.save_classified pa_db pa_file in
  let pa_snap = D.save_snapshot pa_db pa_file in
  let pa_compact = D.compact_classified pa_db pa_file in
  let pa_ckpt =
    match D.checkpoint_db pa_db pa_file D.Restart with
    | Ok _ -> Ok ()
    | Error e -> Error e
  in
  let pa_moved_bytes =
    read_file (Filename.concat pa_moved "db.duck")
  in
  let pa_resident = count_key pa_db "p2" in
  Unix.rename pa_moved pa;
  let pa_retry = D.save_classified pa_db pa_file in
  check "parent rename: all vanished-refused, restore retry x1"
    (is_vanished pa_append && is_vanished pa_snap
     && is_vanished pa_compact && is_vanished pa_ckpt
     && pa_moved_bytes = pa_bytes && pa_resident = 1
     && pa_retry = Ok ()
     && count_key (load_or_fail pa_file) "p1" = 1
     && count_key (load_or_fail pa_file) "p2" = 1
     && count_key (load_or_fail pa_file) "p3" = 1
     && tmp_orphans_in pa = []);
  (* parent replaced by an empty dir: vanished
     refusal, nothing resurrected into the new dir,
     restore + retry lands once *)
  let pb = mkdir_sub "pb303" in
  let pb_file = Filename.concat pb "db.duck" in
  let pb_db = small_db [ "q1" ] in
  must (D.save_classified pb_db pb_file);
  let pb_moved = Filename.concat dir "pb303-moved" in
  Unix.rename pb pb_moved;
  Unix.mkdir pb 0o700;
  insert302 pb_db "q2";
  let pb_append = D.save_classified pb_db pb_file in
  let pb_snap = D.save_snapshot pb_db pb_file in
  let pb_compact = D.compact_classified pb_db pb_file in
  let pb_resurrected = Sys.file_exists pb_file in
  Unix.rmdir pb;
  Unix.rename pb_moved pb;
  let pb_retry = D.save_classified pb_db pb_file in
  check "parent replaced empty: vanished, no resurrection, retry x1"
    (is_vanished pb_append && is_vanished pb_snap
     && is_vanished pb_compact && not pb_resurrected
     && pb_retry = Ok ()
     && count_key (load_or_fail pb_file) "q1" = 1
     && count_key (load_or_fail pb_file) "q2" = 1);
  (* component symlink to the renamed dir itself:
     append and snapshot follow and land in the
     real dir, the link is preserved *)
  let pc = mkdir_sub "pc303" in
  let pc_file = Filename.concat pc "db.duck" in
  let pc_db = small_db [ "r1" ] in
  must (D.save_classified pc_db pc_file);
  let pc_moved = Filename.concat dir "pc303-moved" in
  Unix.rename pc pc_moved;
  Unix.symlink pc_moved pc;
  insert302 pc_db "r2";
  let pc_append = D.save_classified pc_db pc_file in
  insert302 pc_db "r3";
  let pc_snap = D.save_snapshot pc_db pc_file in
  let pc_link = (Unix.lstat pc).Unix.st_kind = Unix.S_LNK in
  check "component symlink to same dir: append+snapshot land"
    (pc_append = Ok () && pc_snap = Ok () && pc_link
     && count_key
          (load_or_fail (Filename.concat pc_moved "db.duck"))
          "r2"
        = 1
     && count_key
          (load_or_fail (Filename.concat pc_moved "db.duck"))
          "r3"
        = 1);
  (* component symlink to an identical copy dir:
     identical rebind appends into the copy, the
     original stays frozen (bound, phase287) *)
  let pd = mkdir_sub "pd303" in
  let pd_file = Filename.concat pd "db.duck" in
  let pd_db = small_db [ "s1" ] in
  must (D.save_classified pd_db pd_file);
  insert302 pd_db "s2";
  must (D.save_classified pd_db pd_file);
  let pd_copy = mkdir_sub "pd303-copy" in
  write_file (Filename.concat pd_copy "db.duck")
    (read_file pd_file);
  let pd_moved = Filename.concat dir "pd303-moved" in
  Unix.rename pd pd_moved;
  Unix.symlink pd_copy pd;
  insert302 pd_db "s3";
  let pd_append = D.save_classified pd_db pd_file in
  check "component symlink to copy: rebind into copy (bound)"
    (pd_append = Ok ()
     && count_key
          (load_or_fail (Filename.concat pd_copy "db.duck"))
          "s3"
        = 1
     && count_key
          (load_or_fail (Filename.concat pd_moved "db.duck"))
          "s3"
        = 0
     && count_key
          (load_or_fail (Filename.concat pd_moved "db.duck"))
          "s2"
        = 1);
  (* dangling component vanished; symlink-loop
     component io ELOOP classified, no hang;
     restore + retry lands once *)
  let pe = mkdir_sub "pe303" in
  let pe_file = Filename.concat pe "db.duck" in
  let pe_db = small_db [ "t1" ] in
  must (D.save_classified pe_db pe_file);
  let pe_moved = Filename.concat dir "pe303-moved" in
  Unix.rename pe pe_moved;
  Unix.symlink (Filename.concat dir "nowhere303") pe;
  insert302 pe_db "t2";
  let pe_dangling = D.save_classified pe_db pe_file in
  Unix.unlink pe;
  Unix.symlink pe pe;
  let pe_loop = D.save_classified pe_db pe_file in
  let pe_loop_snap = D.save_snapshot pe_db pe_file in
  Unix.unlink pe;
  Unix.rename pe_moved pe;
  let pe_retry = D.save_classified pe_db pe_file in
  check "dangling vanished, loop ELOOP classified, retry x1"
    (is_vanished pe_dangling
     && (match pe_loop with
         | Error e ->
             contains e.D.message "symbolic links"
         | Ok _ -> false)
     && (match pe_loop_snap with
         | Error e ->
             contains e.D.message "symbolic links"
         | Ok _ -> false)
     && pe_retry = Ok ()
     && count_key (load_or_fail pe_file) "t2" = 1);
  (* read-only directory 0555: append lands (pinned
     divergence), snapshot/compact/checkpoint and a
     fresh save refuse read-only-directory
     classified for every writer (phase303 fix),
     file untouched by the refusals, chmod back +
     retry lands once *)
  let pf = mkdir_sub "pf303" in
  let pf_file = Filename.concat pf "db.duck" in
  let pf_db = small_db [ "u1" ] in
  must (D.save_classified pf_db pf_file);
  Unix.chmod pf 0o555;
  insert302 pf_db "u2";
  let pf_append = D.save_classified pf_db pf_file in
  let pf_bytes = read_file pf_file in
  insert302 pf_db "u3";
  let pf_snap = D.save_snapshot pf_db pf_file in
  let pf_compact = D.compact_classified pf_db pf_file in
  let pf_ckpt =
    match D.checkpoint_db pf_db pf_file D.Restart with
    | Ok _ -> Ok ()
    | Error e -> Error e
  in
  let pf_fresh_file = Filename.concat pf "fresh.duck" in
  let pf_fresh =
    D.save_classified (small_db [ "u9" ]) pf_fresh_file
  in
  let pf_untouched = read_file pf_file = pf_bytes in
  let pf_fresh_absent = not (Sys.file_exists pf_fresh_file) in
  let pf_orphans = tmp_orphans_in pf in
  Unix.chmod pf 0o700;
  let pf_retry = D.save_snapshot pf_db pf_file in
  check "rodir: append lands, rename entries rodir-refused, retry x1"
    (pf_append = Ok () && is_rodir pf_snap
     && is_rodir pf_compact && is_rodir pf_ckpt
     && is_rodir pf_fresh && pf_untouched
     && pf_fresh_absent && pf_orphans = []
     && pf_retry = Ok ()
     && count_key (load_or_fail pf_file) "u1" = 1
     && count_key (load_or_fail pf_file) "u2" = 1
     && count_key (load_or_fail pf_file) "u3" = 1);
  (* daemon: parent renamed under it.  Write
     refused classified (vanished / serve-lock
     vanished), ping alive, acked state retained,
     rename back + retry lands exactly once *)
  let pg = mkdir_sub "pg303" in
  let pg_file = Filename.concat pg "db.duck" in
  must (D.save_classified (small_db [ "g0" ]) pg_file);
  let pg_sock = Filename.concat dir "pg303.sock" in
  let pg_pid = spawn pg_file pg_sock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists pg_sock));
  let pg_client = connect pg_sock pg_file in
  let pg_put k =
    Duck_serve.call pg_client "row_put"
      [ "t"; "T" ^ k; "Tbody " ^ k; "I303" ]
  in
  let pg_put1 = pg_put "g1" in
  let pg_moved = Filename.concat dir "pg303-moved" in
  Unix.rename pg pg_moved;
  let pg_put2 = pg_put "g2" in
  let pg_ping = Duck_serve.call pg_client "ping" [] in
  let pg_get1 =
    Duck_serve.call pg_client "row_get" [ "t"; "1"; "id"; "Tg1" ]
  in
  Unix.rename pg_moved pg;
  let pg_retry = pg_put "g2" in
  Duck_serve.close_client pg_client;
  kill_tree pg_file pg_pid;
  check "daemon parent rename: refusal, alive, retry x1"
    (pg_put1 = Ok []
     && (match pg_put2 with
         | Error e ->
             contains e.D.message "vanished"
         | Ok _ -> false)
     && pg_ping = Ok [ "pong" ]
     && (match pg_get1 with
         | Ok (_ :: _) -> true
         | Error e ->
             (* lazy snapshot rows reopen by path: the
                phase301 lazy-read bound, state retained *)
             contains e.D.message "No such file"
         | Ok [] -> false)
     && pg_retry = Ok []
     && count_key (load_or_fail pg_file) "g0" = 1
     && count_key (load_or_fail pg_file) "g1" = 1
     && count_key (load_or_fail pg_file) "g2" = 1);
  (* daemon: parent replaced by an empty dir and a
     second daemon started on the same path.  The
     old daemon refuses writes (its lock/base
     vanished) instead of acking into split-brain;
     the second daemon serves a fresh database in
     the new dir; the moved original is intact *)
  let ph = mkdir_sub "ph303" in
  let ph_file = Filename.concat ph "db.duck" in
  must (D.save_classified (small_db [ "h0" ]) ph_file);
  let ph_sock1 = Filename.concat dir "ph303-1.sock" in
  let ph_sock2 = Filename.concat dir "ph303-2.sock" in
  let ph_pid1 = spawn ph_file ph_sock1 [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ph_sock1));
  let ph_client1 = connect ph_sock1 ph_file in
  let ph_put1 =
    Duck_serve.call ph_client1 "row_put"
      [ "t"; "Th1"; "Tbody h1"; "I303" ]
  in
  let ph_moved = Filename.concat dir "ph303-moved" in
  Unix.rename ph ph_moved;
  Unix.mkdir ph 0o700;
  let ph_put_old =
    Duck_serve.call ph_client1 "row_put"
      [ "t"; "ThOld"; "Tbody hOld"; "I303" ]
  in
  let ph_ping_old = Duck_serve.call ph_client1 "ping" [] in
  let ph_pid2 = spawn ph_file ph_sock2 [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ph_sock2));
  Unix.sleepf 0.3;
  let ph_client2 = connect ph_sock2 ph_file in
  let ph_create2 =
    Duck_serve.call ph_client2 "create_table"
      [ "t"; "id"; "body"; "n" ]
  in
  let ph_put2 =
    Duck_serve.call ph_client2 "row_put"
      [ "t"; "Th2"; "Tbody h2"; "I303" ]
  in
  Duck_serve.close_client ph_client1;
  Duck_serve.close_client ph_client2;
  kill_tree ph_file ph_pid1;
  kill_tree ph_file ph_pid2;
  check "daemon parent replaced: old refuses, new fresh, orig intact"
    (ph_put1 = Ok []
     && (match ph_put_old with
         | Error e -> contains e.D.message "vanished"
         | Ok _ -> false)
     && ph_ping_old = Ok [ "pong" ]
     && ph_create2 = Ok [] && ph_put2 = Ok []
     && count_key (load_or_fail ph_file) "h2" = 1
     && count_key (load_or_fail ph_file) "h0" = 0
     && count_key
          (load_or_fail (Filename.concat ph_moved "db.duck"))
          "h0"
        = 1
     && count_key
          (load_or_fail (Filename.concat ph_moved "db.duck"))
          "h1"
        = 1
     && count_key
          (load_or_fail (Filename.concat ph_moved "db.duck"))
          "hOld"
        = 0);
  (* sealed daemon: parent replaced by an empty
     dir.  The serve lock vanished with the parent,
     so the write refuses classified instead of
     resealing into the new dir (the phase-286
     reseal contract covers a deleted envelope
     with the lock intact, phase301); acked state
     is retained in memory, restore + retry lands *)
  let machine_id =
    Printf.sprintf "synthetic-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  let pi = mkdir_sub "pi303" in
  let pi_src = Filename.concat dir "pi303-src.duck" in
  must (D.save_classified (small_db [ "i1" ]) pi_src);
  let pi_file = Filename.concat pi "db.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None ~machine_id:(Some machine_id) pi_src
       pi_file
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  let pi_sock = Filename.concat dir "pi303.sock" in
  let pi_pid =
    spawn pi_file pi_sock
      [ "OPENCODE_DUCK_SEALED_MODE=machine";
        "DUCK_MACHINE_ID=" ^ machine_id ]
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists pi_sock));
  let pi_client = connect pi_sock pi_file in
  let pi_put1 =
    Duck_serve.call pi_client "row_put"
      [ "t"; "Ti2"; "Tbody i2"; "I303" ]
  in
  let pi_moved = Filename.concat dir "pi303-moved" in
  Unix.rename pi pi_moved;
  Unix.mkdir pi 0o700;
  let pi_put2 =
    Duck_serve.call pi_client "row_put"
      [ "t"; "Ti3"; "Tbody i3"; "I303" ]
  in
  let pi_back = Sys.file_exists pi_file in
  let pi_get1 =
    Duck_serve.call pi_client "row_get" [ "t"; "1"; "id"; "Ti1" ]
  in
  let pi_get3 =
    Duck_serve.call pi_client "row_get" [ "t"; "1"; "id"; "Ti3" ]
  in
  let pi_ping = Duck_serve.call pi_client "ping" [] in
  Unix.rmdir pi;
  Unix.rename pi_moved pi;
  let pi_retry =
    Duck_serve.call pi_client "row_put"
      [ "t"; "Ti3"; "Tbody i3"; "I303" ]
  in
  let pi_get3_after =
    Duck_serve.call pi_client "row_get" [ "t"; "1"; "id"; "Ti3" ]
  in
  Duck_serve.close_client pi_client;
  kill_tree pi_file pi_pid;
  check "sealed parent replaced: lock refusal, retained, restore retry"
    (pi_put1 = Ok []
     && (match pi_put2 with
         | Error e -> contains e.D.message "vanished"
         | Ok _ -> false)
     && not pi_back
     && (match pi_get1 with Ok (_ :: _) -> true | _ -> false)
     && pi_get3 = Ok [ "0" ]
     && pi_ping = Ok [ "pong" ]
     && pi_retry = Ok []
     && (match pi_get3_after with
         | Ok (_ :: _) -> true
         | _ -> false));
  (* sqlite oracle: parent rename under a live
     connection -- write acks into the moved file,
     old path stays absent; read-only directory
     refuses outright.  Duck vanished refusal /
     rodir append are the divergences. *)
  let sq_py = Filename.concat dir "oracle303.py" in
  write_file sq_py
    "import os, sqlite3, sys\n\
     base = sys.argv[1]\n\
     os.makedirs(base + '/a')\n\
     p = base + '/a/db.sqlite'\n\
     con = sqlite3.connect(p)\n\
     con.execute('PRAGMA journal_mode=WAL')\n\
     con.execute('PRAGMA synchronous=FULL')\n\
     con.execute('CREATE TABLE t(id TEXT)')\n\
     con.execute(\"INSERT INTO t VALUES('k1')\")\n\
     con.commit()\n\
     con.execute('PRAGMA wal_checkpoint(TRUNCATE)')\n\
     os.rename(base + '/a', base + '/b')\n\
     con.execute(\"INSERT INTO t VALUES('k2')\")\n\
     con.commit()\n\
     print('write=ok oldpath=' + str(os.path.exists(p)))\n\
     con.close()\n\
     con2 = sqlite3.connect(base + '/b/db.sqlite')\n\
     print('moved=' + str(con2.execute('SELECT id FROM t ORDER BY id').fetchall()))\n\
     con2.close()\n\
     os.makedirs(base + '/ro')\n\
     p2 = base + '/ro/db.sqlite'\n\
     con = sqlite3.connect(p2)\n\
     con.execute('CREATE TABLE t(id TEXT)')\n\
     con.execute(\"INSERT INTO t VALUES('k1')\")\n\
     con.commit()\n\
     con.close()\n\
     os.chmod(base + '/ro', 0o555)\n\
     con = sqlite3.connect(p2)\n\
     try:\n\
     \    con.execute(\"INSERT INTO t VALUES('k2')\")\n\
     \    con.commit()\n\
     \    print('rodir=ok')\n\
     except Exception as e:\n\
     \    print('rodir=error ' + str(e))\n\
     con.close()\n\
     os.chmod(base + '/ro', 0o755)\n";
  let sq_code, sq_out =
    run_capture
      [| "python3"; sq_py; Filename.concat dir "oracle303" |]
  in
  Printf.printf "bench303 sqlite oracle rc=%d\n%s%!" sq_code sq_out;
  check "sqlite oracle parent-rename ack + rodir refuse (divergence)"
    (sq_code = 0 && contains sq_out "write=ok oldpath=False"
     && contains sq_out "moved=[('k1',), ('k2',)]"
     && contains sq_out "rodir=error");
  (* hardlink bound repin (phase297) *)
  let h1 = Filename.concat dir "h1.duck" in
  let h2 = Filename.concat dir "h2.duck" in
  must (D.save_classified (small_db [ "h0" ]) h1);
  Unix.link h1 h2;
  let dha = load_or_fail h1 in
  insert302 dha "ha";
  let hl_append = D.save_classified dha h1 = Ok () in
  let hl_shared =
    hl_append
    && (Unix.stat h1).Unix.st_ino = (Unix.stat h2).Unix.st_ino
    && count_key (load_or_fail h2) "ha" = 1
  in
  insert302 dha "hc";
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
  Printf.printf "bench303 big base_bytes=%d\n%!" big_len;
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
      "bench303 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench303 big ab median load off=%.2f on=%.2f save \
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
      "bench303 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench303 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench303 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt303-%d-%d" w i;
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
    "bench303 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench303 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench303 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench303 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase303 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end
