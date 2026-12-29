(* Phase 297: symlinked-path correctness round (lion
   maintenance ordering).  Rename-based writes to a
   db's own path (snapshot/compaction/vacuum, daemon
   background checkpoint swap, sealed reseal,
   cross-file restore) renamed their temp over the
   symlink itself: the link became a regular file, the
   target froze, and acked rows diverged into the copy
   at the link path while target readers missed them.
   Append/open (and sqlite) follow the link.  Fix:
   resolve the symlink chain and rename over the
   resolved target, temp beside it.  Explicit
   destinations (dump/backup/seal dst, derived
   .bak/intent/sidecar names) keep the phase193 rule:
   replace the link, never clobber its target.  Pins:
   relative chains, dangling links, loop ELOOP,
   backup-to-source refusal, recover never-clobber,
   hardlink snapshot bound (rename breaks it, sqlite
   in-place differs), sealed/daemon/attach shapes,
   phase296 complete-invalid tail repin.  Guard
   re-measures: hot tree Pss, fts_create vs sqlite
   rebuild, checkpoint tail, CJK superset, big load
   full-region hash.  Synthetic 20000 rows, warmup 2 +
   measure 5 medians where timed; ack fsync unchanged;
   PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase297.exe *)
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
      (Printf.sprintf "duck297-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench297 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase297 section present"
    (contains duck_doc "第二百九十七阶段");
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
  Printf.printf "bench297 base_bytes=%d loadavg %s\n%!" base_len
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
             [ D.Text k; D.Text ("body " ^ k); D.Int 297L ]))
      rows;
    d
  in
  let insert297 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 297L ])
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
  let show_call = function
    | Ok cells -> "Ok[" ^ String.concat "," cells ^ "]"
    | Error e -> "Error:" ^ e.D.message
  in
  let row_put c key body =
    Duck_serve.call c "row_put"
      [ "t"; "T" ^ key; "T" ^ body; "I297" ]
  in
  let row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in

  (* ---- dimension: symlinked db path (phase297 fix).
     Append/open always followed the link (sqlite
     shape); rename-based writes replaced the link
     itself, freezing the target and diverging acked
     rows into a copy at the link path. ---- *)
  let real = Filename.concat dir "real.duck" in
  let link = Filename.concat dir "link.duck" in
  must (D.save_classified (small_db [ "a1" ]) real);
  Unix.symlink real link;
  let dbl = load_or_fail link in
  insert297 dbl "a2";
  let append_ok = D.save_classified dbl link = Ok () in
  check "symlink append follows link (pre-existing)"
    (append_ok && is_link link
     && count_key (load_or_fail real) "a2" = 1);
  insert297 dbl "a3";
  let snap_ok = D.save_snapshot dbl link = Ok () in
  check "symlink snapshot keeps link, target exact (fix)"
    (snap_ok && is_link link
     && count_key (load_or_fail real) "a3" = 1
     && count_key (load_or_fail link) "a3" = 1);
  insert297 dbl "a4";
  let append2_ok = D.save_classified dbl link = Ok () in
  check "symlink append after snapshot lands on target"
    (append2_ok && is_link link
     && count_key (load_or_fail real) "a4" = 1);

  (* relative chain: sub/l2 -> ../l1, l1 -> real2 *)
  let real2 = Filename.concat dir "real2.duck" in
  let l1 = Filename.concat dir "l1.duck" in
  let sub = Filename.concat dir "sub" in
  Unix.mkdir sub 0o700;
  let l2 = Filename.concat sub "l2.duck" in
  must (D.save_classified (small_db [ "b1" ]) real2);
  Unix.symlink "real2.duck" l1;
  Unix.symlink "../l1.duck" l2;
  let dbchain = load_or_fail l2 in
  insert297 dbchain "b2";
  let chain_ok = D.save_snapshot dbchain l2 = Ok () in
  check "symlink relative chain snapshot resolves to target"
    (chain_ok && is_link l1 && is_link l2
     && count_key (load_or_fail real2) "b2" = 1);

  (* dangling links: snapshot/backup/new save create the
     target and keep the link *)
  let dtarget = Filename.concat dir "dtarget.duck" in
  let dlink = Filename.concat dir "dlink.duck" in
  Unix.symlink dtarget dlink;
  let snap_dangling =
    D.save_snapshot (small_db [ "c1" ]) dlink = Ok ()
  in
  check "dangling symlink snapshot creates target, keeps link"
    (snap_dangling && is_link dlink && Sys.file_exists dtarget
     && count_key (load_or_fail dtarget) "c1" = 1);
  let btarget = Filename.concat dir "btarget.duck" in
  let blink = Filename.concat dir "blink.duck" in
  Unix.symlink btarget blink;
  let backup_dangling =
    match D.backup_db (load_or_fail real) blink with
    | Ok _ -> true
    | Error _ -> false
  in
  check "dangling symlink backup replaces link (dst rule)"
    (backup_dangling && not (is_link blink)
     && not (Sys.file_exists btarget)
     && count_key (load_or_fail blink) "a4" = 1);
  let starget = Filename.concat dir "starget.duck" in
  let slink = Filename.concat dir "slink.duck" in
  Unix.symlink starget slink;
  let save_dangling =
    D.save_classified (small_db [ "c2" ]) slink = Ok ()
  in
  check "dangling symlink save creates target, keeps link"
    (save_dangling && is_link slink
     && count_key (load_or_fail starget) "c2" = 1);

  (* backup dst link to an existing victim file:
     explicit destinations keep the phase193 rule --
     the link itself is replaced, victim untouched;
     backup dst link back to the source still refuses *)
  let victim = Filename.concat dir "victim.duck" in
  let vlink = Filename.concat dir "vlink.duck" in
  write_file victim "victim-bytes";
  Unix.symlink victim vlink;
  let backup_victim =
    match D.backup_db (load_or_fail real) vlink with
    | Ok _ -> true
    | Error _ -> false
  in
  check "backup dst symlink replaced, victim untouched (193)"
    (backup_victim && not (is_link vlink)
     && read_file victim = "victim-bytes"
     && count_key (load_or_fail vlink) "a4" = 1);
  let srclink = Filename.concat dir "srclink.duck" in
  Unix.symlink real srclink;
  let backup_self_refused =
    match D.backup_db (load_or_fail real) srclink with
    | Error e -> contains e.D.message "destination is the source"
    | Ok _ -> false
  in
  check "backup dst symlink-to-source refused, source intact"
    (backup_self_refused && is_link srclink
     && count_key (load_or_fail real) "a4" = 1);

  (* vacuum via link (compact rename path) *)
  let vac_ok =
    match D.vacuum_file link with Ok _ -> true | Error _ -> false
  in
  check "vacuum via symlink keeps link, target exact"
    (vac_ok && is_link link
     && count_key (load_or_fail real) "a4" = 1);

  (* loop symlink: classified refusal, link untouched *)
  let loop1 = Filename.concat dir "loop1.duck" in
  let loop2 = Filename.concat dir "loop2.duck" in
  Unix.symlink loop2 loop1;
  Unix.symlink loop1 loop2;
  let loop_snap =
    match D.save_snapshot (small_db [ "x1" ]) loop1 with
    | Error e -> contains e.D.message "Too many levels"
    | Ok () -> false
  in
  check "loop symlink snapshot refuses ELOOP, links untouched"
    (loop_snap && is_link loop1 && is_link loop2);

  (* recover/import never-clobber rule already refuses a
     symlinked dst (lstat), victim untouched: pin *)
  let rec_victim = Filename.concat dir "rec-victim.duck" in
  let rec_link = Filename.concat dir "rec-link.duck" in
  write_file rec_victim "keep-me";
  Unix.symlink rec_victim rec_link;
  let recover_refused =
    match D.recover_file real rec_link with
    | Error e -> contains e.D.message "destination exists"
    | Ok _ -> false
  in
  check "recover dst symlink refused, victim untouched (pin)"
    (recover_refused && read_file rec_victim = "keep-me"
     && is_link rec_link);

  (* hardlink bound (pin,明列): append shares the inode;
     snapshot rename breaks the hardlink and the other
     name freezes -- inherent to atomic rename, sqlite
     in-place differs *)
  let h1 = Filename.concat dir "h1.duck" in
  let h2 = Filename.concat dir "h2.duck" in
  must (D.save_classified (small_db [ "h0" ]) h1);
  Unix.link h1 h2;
  let dha = load_or_fail h1 in
  insert297 dha "ha";
  let hl_append = D.save_classified dha h1 = Ok () in
  let hl_shared =
    hl_append
    && (Unix.stat h1).Unix.st_ino = (Unix.stat h2).Unix.st_ino
    && count_key (load_or_fail h2) "ha" = 1
  in
  insert297 dha "hc";
  let hl_snap = D.save_snapshot dha h1 = Ok () in
  check "hardlink append shared, snapshot breaks link (bound)"
    (hl_shared && hl_snap
     && (Unix.stat h1).Unix.st_ino <> (Unix.stat h2).Unix.st_ino
     && count_key (load_or_fail h1) "hc" = 1
     && count_key (load_or_fail h2) "hc" = 0
     && count_key (load_or_fail h2) "ha" = 1);

  (* attach aux via symlink + save_all *)
  let att_main = Filename.concat dir "att-main.duck" in
  let att_real = Filename.concat dir "att-real.duck" in
  let att_link = Filename.concat dir "att-link.duck" in
  copy_file base_file att_main;
  copy_file base_file att_real;
  Unix.symlink att_real att_link;
  let att_db = load_or_fail att_main in
  must
    (match
       D.attach_db_classified att_db ~name:"aux" ~path:att_link ()
     with
     | Ok () -> Ok ()
     | Error e -> Error e);
  insert297 att_db "att297main";
  must
    (D.insert_qualified_classified att_db "aux.t"
       [ D.Text "att297aux"; D.Text "aux body"; D.Int 297L ]);
  let att_ok =
    D.save_all_classified att_db ~main_path:att_main
      ~main_opaque:false
      ~main_flush:(fun () -> D.save_classified att_db att_main)
    = Ok ()
  in
  check "attach aux symlink save_all keeps link, target exact"
    (att_ok && is_link att_link
     && count_key (load_or_fail att_real) "att297aux" = 1
     && count_key (load_or_fail att_main) "att297main" = 1);

  (* sealed: seal_file dst via symlink, then daemon
     serving the sealed envelope through a link *)
  let machine_id =
    Printf.sprintf "synthetic-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  let sealed_real = Filename.concat dir "sealed-real.duck" in
  let sealed_link = Filename.concat dir "sealed-link.duck" in
  write_file sealed_real "old-envelope";
  Unix.symlink sealed_real sealed_link;
  let seal_ok =
    match
      Duck_sealed.seal_file ~mode:Duck_sealed.Machine
        ~passphrase:None ~machine_id:(Some machine_id) real
        sealed_link
    with
    | Ok () -> true
    | Error _ -> false
  in
  check "seal_file dst symlink replaced, victim untouched"
    (seal_ok && not (is_link sealed_link)
     && read_file sealed_real = "old-envelope");
  (* sealed envelope at its real path, served through a
     link: reseal/append are own-path writes and follow *)
  let sealed_real = Filename.concat dir "sealed-env.duck" in
  let sealed_link = Filename.concat dir "sealed-env-link.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None ~machine_id:(Some machine_id) real
       sealed_real
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.symlink sealed_real sealed_link;
  let sealed_env =
    [ "OPENCODE_DUCK_SEALED_MODE=machine";
      "DUCK_MACHINE_ID=" ^ machine_id ]
  in
  let sealed_sock = Filename.concat dir "sealed.sock" in
  let sealed_pid = spawn sealed_link sealed_sock sealed_env in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists sealed_sock));
  let sealed_c = connect sealed_sock sealed_link in
  ignore (Duck_serve.call sealed_c "ping" []);
  let sealed_put = row_put sealed_c "seal297" "sealed link body" in
  let sealed_get = row_get sealed_c "seal297" in
  Printf.printf "bench297 sealed put=%s get=%s\n%!"
    (show_call sealed_put) (show_call sealed_get);
  Duck_serve.close_client sealed_c;
  kill_tree sealed_link sealed_pid;
  check "sealed daemon via symlink acked, link kept"
    (sealed_put = Ok []
     && (match sealed_get with Ok (_ :: _) -> true | _ -> false)
     && is_link sealed_link);
  let sealed_pid2 = spawn sealed_real sealed_sock sealed_env in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists sealed_sock));
  let sealed_c2 = connect sealed_sock sealed_real in
  let sealed_get2 = row_get sealed_c2 "seal297" in
  Duck_serve.close_client sealed_c2;
  kill_tree sealed_real sealed_pid2;
  check "sealed acked row readable via target after respawn"
    (match sealed_get2 with Ok (_ :: _) -> true | _ -> false);

  (* daemon plain db_path symlink + checkpoint swaps *)
  let dmn_real = Filename.concat dir "dmn-real.duck" in
  let dmn_link = Filename.concat dir "dmn-link.duck" in
  copy_file base_file dmn_real;
  Unix.symlink dmn_real dmn_link;
  let dmn_sock = Filename.concat dir "dmn.sock" in
  let dmn_pid =
    spawn dmn_link dmn_sock
      [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dmn_sock));
  let dmn_c = connect dmn_sock dmn_link in
  ignore (Duck_serve.call dmn_c "ping" []);
  let dmn_puts =
    List.init 30 (fun i ->
        row_put dmn_c
          (Printf.sprintf "dmn297-%d" i)
          (String.make 1000 'p'))
  in
  let dmn_stats =
    match Duck_serve.call dmn_c "commit_stats" [] with
    | Ok fields -> fields
    | Error _ -> []
  in
  Unix.sleepf 0.8;
  let dmn_stats2 =
    match Duck_serve.call dmn_c "commit_stats" [] with
    | Ok fields -> fields
    | Error _ -> []
  in
  Printf.printf "bench297 daemon-link stats=%s stats2=%s\n%!"
    (String.concat "," dmn_stats)
    (String.concat "," dmn_stats2);
  Duck_serve.close_client dmn_c;
  kill_tree dmn_link dmn_pid;
  let dmn_target = load_or_fail dmn_real in
  check "daemon checkpoint via symlink keeps link, target exact"
    (List.for_all (fun r -> r = Ok []) dmn_puts && is_link dmn_link
     && count_key dmn_target "dmn297-0" = 1
     && count_key dmn_target "dmn297-29" = 1);

  (* FTS sidecar symlink: persist renames over the
     resolved sidecar target *)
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
  let fmgr = Duck_fts.create_manager fts_file in
  fmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh fmgr fdb "t_fts");
  let sidecar = fts_file ^ ".ftsidx" in
  let sidecar_victim = Filename.concat dir "sidecar-victim.bin" in
  write_file sidecar_victim "old-sidecar";
  (try Unix.unlink sidecar with Unix.Unix_error _ -> ());
  Unix.symlink sidecar_victim sidecar;
  insert297 fdb "f2";
  must (D.save_classified fdb fts_file);
  must (Duck_fts.refresh fmgr fdb "t_fts");
  let fts_search =
    match Duck_fts.search fmgr fdb "t_fts" "body" 100 with
    | Ok (_, hits) -> List.length hits
    | Error _ -> -1
  in
  check "fts sidecar symlink replaced, victim untouched"
    (not (is_link sidecar)
     && read_file sidecar_victim = "old-sidecar"
     && fts_search = 2);

  (* phase296 repin: complete-but-invalid tail refuses,
     file untouched (bound awaiting lion ruling) *)
  let torn_file = Filename.concat dir "torn297.duck" in
  let tdb = small_db [ "t1" ] in
  must (D.save_classified tdb torn_file);
  must
    (D.insert_classified tdb "t"
       [ D.Text "t2"; D.Text (String.make 5000 'b'); D.Int 297L ]);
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

  (* sqlite oracle: symlink + hardlink shapes *)
  let oracle_py = Filename.concat dir "link-oracle.py" in
  write_file oracle_py
    "import sqlite3, sys, os\n\
     d = sys.argv[1]\n\
     real = os.path.join(d, 'sq-real.db')\n\
     link = os.path.join(d, 'sq-link.db')\n\
     con = sqlite3.connect(real)\n\
     con.execute('PRAGMA journal_mode=WAL')\n\
     con.execute('CREATE TABLE t(id TEXT)')\n\
     con.execute(\"INSERT INTO t VALUES('a1')\")\n\
     con.commit(); con.close()\n\
     os.symlink(real, link)\n\
     con = sqlite3.connect(link)\n\
     con.execute(\"INSERT INTO t VALUES('a2')\")\n\
     con.commit()\n\
     con.execute('PRAGMA wal_checkpoint(TRUNCATE)')\n\
     con.close()\n\
     print('sq_link_is_link=%s' % os.path.islink(link))\n\
     con = sqlite3.connect(real)\n\
     print('sq_target_rows=%s' % ','.join(r[0] for r in con.execute('SELECT id FROM t ORDER BY id')))\n\
     con.close()\n\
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
     print('sq_hardlink_same_ino=%s' % (os.stat(h1).st_ino == os.stat(h2).st_ino))\n\
     con = sqlite3.connect(h2)\n\
     print('sq_h2_rows=%s' % ','.join(r[0] for r in con.execute('SELECT id FROM t ORDER BY id')))\n\
     con.close()\n";
  let ocode, oout = run_capture [| "python3"; oracle_py; dir |] in
  Printf.printf "bench297 link oracle rc=%d\n%s%!" ocode oout;
  check "sqlite symlink oracle follows link to target"
    (ocode = 0 && contains oout "sq_link_is_link=True"
     && contains oout "sq_target_rows=a1,a2");
  check "sqlite hardlink oracle keeps inode (duck bound differs)"
    (contains oout "sq_hardlink_same_ino=True"
     && contains oout "sq_h2_rows=h0,ha");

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
  Printf.printf "bench297 big base_bytes=%d\n%!" big_len;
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
      "bench297 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench297 big ab median load off=%.2f on=%.2f save \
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
      "bench297 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench297 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench297 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt297-%d-%d" w i;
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
    "bench297 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench297 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench297 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench297 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase297 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

