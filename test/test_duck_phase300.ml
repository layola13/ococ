(* Phase 300: RLIMIT_FSIZE / SIGXFSZ / EFBIG partial
   writes (lion maintenance ordering, ENOSPC family).
   A write crossing the file-size limit raises
   SIGXFSZ before returning EFBIG; with the default
   disposition every duck write path died by signal
   mid-write (journal append, snapshot/vacuum/
   backup/seal/dump temp, daemon checkpoint swap,
   sealed append), orphaning the temp and giving no
   classified error to retry from.  libsqlite dies
   the same way (shell insert under ulimit -f is
   killed, integrity intact -- oracle pinned below);
   duck now ignores SIGXFSZ at Duck_db init when the
   disposition is still default, so writes surface
   as EFBIG and the classified paths run: append
   rollback to base_len, snapshot temps unlink, old
   file / acked rows untouched, retry after the
   limit is raised lands (same db value and new
   connection).  Children run under bash
   [ulimit -S -f] (soft only, KiB) so the parent can
   raise the soft limit with prlimit for the
   same-value retry.  Guard re-measures: hot tree
   Pss, fts_create vs sqlite rebuild, checkpoint
   tail, CJK superset, big load full-region hash,
   hardlink repin.  Synthetic 20000 rows, warmup 2
   + measure 5 medians where timed; ack fsync
   unchanged; PIE.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase300.exe *)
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
      (Printf.sprintf "duck300-%s-%d" label (Unix.getpid ()))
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



(* Child modes, exec'd by the parent under
   [ulimit -S -f] (see header).  Each prints verdict
   lines; a signal death shows as a signaled status
   in the parent, never a verdict. *)
let child_result label = function
  | Ok () -> Printf.printf "%s=ok\n%!" label
  | Error e -> Printf.printf "%s=err:%s\n%!" label e.D.message

let run_child = function
  | [ "append-retry"; file ] ->
      let db =
        match D.load_classified file with
        | Ok db -> db
        | Error e -> failwith e.D.message
      in
      (match
         D.insert_classified db "t"
           [ D.Text "big300"; D.Text (String.make 300_000 'x');
             D.Int 300L ]
       with
       | Ok () -> ()
       | Error e -> failwith e.D.message);
      child_result "first" (D.save_classified db file);
      (* parent raises the soft limit (prlimit), then
         sends a line; retry the same db value *)
      ignore (input_line stdin);
      child_result "retry" (D.save_classified db file);
      0
  | [ "append"; file ] ->
      let db =
        match D.load_classified file with
        | Ok db -> db
        | Error e -> failwith e.D.message
      in
      (match
         D.insert_classified db "t"
           [ D.Text "big300"; D.Text (String.make 300_000 'x');
             D.Int 300L ]
       with
       | Ok () -> ()
       | Error e -> failwith e.D.message);
      child_result "append" (D.save_classified db file);
      0
  | [ "fts-persist"; file ] ->
      let db =
        match D.load_classified file with
        | Ok db -> db
        | Error e -> failwith e.D.message
      in
      let mgr = Duck_fts.create_manager file in
      (match Duck_fts.refresh mgr db "docs_fts" with
       | Ok () -> ()
       | Error e -> failwith e.D.message);
      let hits =
        match Duck_fts.search mgr db "docs_fts" "database" 100 with
        | Ok (_, hits) -> List.length hits
        | Error _ -> -1
      in
      Printf.printf "persisted=%b hits=%d\n%!" mgr.Duck_fts.persisted
        hits;
      0
  | _ -> 2

let () =
  match Array.to_list Sys.argv with
  | _ :: "child300" :: rest -> exit (run_child rest)
  | _ -> begin


  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench300 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase299 section present"
    (contains duck_doc "第二百九十九阶段");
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
  Printf.printf "bench300 base_bytes=%d loadavg %s\n%!" base_len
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
             [ D.Text k; D.Text ("body " ^ k); D.Int 300L ]))
      rows;
    d
  in
  let insert300 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 300L ])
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
      [ "t"; "T" ^ key; "T" ^ body; "I300" ]
  in
  let _row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in
  (* ---- dimension: RLIMIT_FSIZE / SIGXFSZ / EFBIG
     (phase300 fix).  Before: vacuum/backup/seal/
     dump/analyze under [ulimit -f 64] all died by
     SIGXFSZ leaving a 64KiB orphan temp, src
     untouched but no error to retry from; journal
     append and the daemon died the same way.
     libsqlite dies too (oracle below).  Now Duck_db
     init ignores SIGXFSZ when still default, writes
     return EFBIG, and every path classifies with
     the old file / acked rows untouched. ---- *)
  let self_exe =
    Filename.concat root "_build/default/test/test_duck_phase300.exe"
  in
  let status_str = function
    | Unix.WEXITED n -> Printf.sprintf "exited:%d" n
    | Unix.WSIGNALED n -> Printf.sprintf "signaled:%d" n
    | Unix.WSTOPPED n -> Printf.sprintf "stopped:%d" n
  in
  (* run argv under a soft RLIMIT_FSIZE of [kib] KiB
     (bash ulimit -S -f, KiB units); returns
     (status, merged output) *)
  (* capture over a pipe, not a file: at limit 0 the
     child's own error report to a file would itself
     EFBIG and mask the classified exit *)
  let run_pipe argv =
    let r, w = Unix.pipe () in
    let pid =
      Unix.create_process_env argv.(0) argv (Unix.environment ())
        Unix.stdin w w
    in
    Unix.close w;
    let ic = Unix.in_channel_of_descr r in
    let out = try In_channel.input_all ic with Sys_error _ -> "" in
    let _, status = Unix.waitpid [] pid in
    (status_str status, out)
  in
  let run_limited kib argv =
    run_pipe
      (Array.concat
         [ [| "/bin/bash"; "-c";
              "ulimit -S -f \"$1\"; shift; exec \"$@\""; "bash";
              string_of_int kib |];
           argv ])
  in
  let run_status argv = run_pipe argv in
  let spawn_limited kib argv env_extra =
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
    let wrapped =
      Array.concat
        [ [| "/bin/bash"; "-c";
             "ulimit -S -f \"$1\"; shift; exec \"$@\""; "bash";
             string_of_int kib |];
          argv ]
    in
    Unix.create_process_env wrapped.(0) wrapped env Unix.stdin
      Unix.stdout Unix.stderr
  in
  let prlimit_raise pid =
    let code, _ =
      run_capture
        [| "prlimit"; "--pid"; string_of_int pid;
           "--fsize=104857600" |]
    in
    code = 0
  in
  let tmp_orphans () =
    Sys.readdir dir |> Array.to_list
    |> List.filter (fun f ->
           contains f ".tmp." || contains f ".ckpt.")
  in
  let is_efbig_out out = contains out "File too large" in

  (* disposition discipline: init ignores only a
     still-default SIGXFSZ; an explicit host handler
     is preserved, never clobbered *)
  ignore (Sys.signal Sys.sigxfsz Sys.Signal_default);
  D.ignore_sigxfsz_if_default ();
  let after_default = Sys.signal Sys.sigxfsz Sys.Signal_ignore in
  ignore
    (Sys.signal Sys.sigxfsz (Sys.Signal_handle (fun _ -> ())));
  D.ignore_sigxfsz_if_default ();
  let after_handler = Sys.signal Sys.sigxfsz Sys.Signal_ignore in
  check "sigxfsz ignored iff default, host handler preserved"
    (after_default = Sys.Signal_ignore
     && (match after_handler with
         | Sys.Signal_handle _ -> true
         | _ -> false));

  (* CLI snapshot-family under 64KiB on a ~428KB db *)
  let lim_file = Filename.concat dir "lim.duck" in
  let lim_db = D.open_db () in
  must (D.create_table_classified lim_db "t" [ "id"; "body"; "n" ]);
  for i = 0 to 1999 do
    must
      (D.insert_classified lim_db "t"
         [ D.Text (Printf.sprintf "k%05d" i);
           D.Text (String.make 200 'x'); D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified lim_db lim_file);
  let lim_before = read_file lim_file in
  Printf.printf "bench300 lim base_bytes=%d\n%!"
    (String.length lim_before);
  let cli_limited label argv dst =
    (match dst with
     | Some d -> (try Unix.unlink d with Unix.Unix_error _ -> ())
     | None -> ());
    let status, out = run_limited 64 argv in
    Printf.printf "bench300 %s limited %s out=%s\n%!" label status
      (String.trim out);
    check
      (label ^ " under fsize limit: classified EFBIG, untouched")
      (status = "exited:1" && is_efbig_out out
       && read_file lim_file = lim_before
       && (match dst with
           | Some d -> not (Sys.file_exists d)
           | None -> true)
       && tmp_orphans () = [])
  in
  let bk_dst = Filename.concat dir "lim-backup.duck" in
  write_file bk_dst "old";
  let bk_status, bk_out =
    run_limited 64 [| duck; "backup"; lim_file; bk_dst |]
  in
  check "backup over existing dst under limit: dst sentinel kept"
    (bk_status = "exited:1" && is_efbig_out bk_out
     && read_file bk_dst = "old"
     && read_file lim_file = lim_before && tmp_orphans () = []);
  cli_limited "vacuum" [| duck; "vacuum"; lim_file |] None;
  cli_limited "backup" [| duck; "backup"; lim_file; bk_dst |]
    (Some bk_dst);
  let seal_dst = Filename.concat dir "lim-seal.duck" in
  cli_limited "seal" [| duck; "seal"; lim_file; seal_dst |]
    (Some seal_dst);
  let dump_dst = Filename.concat dir "lim-dump.sql" in
  cli_limited "dump-file" [| duck; "dump"; lim_file; dump_dst |]
    (Some dump_dst);
  cli_limited "analyze" [| duck; "analyze"; lim_file |] None;
  (* checkpoint fold with a journal tail under limit *)
  let ck_lim = Filename.concat dir "cklim.duck" in
  copy_file lim_file ck_lim;
  let ck_db = load_or_fail ck_lim in
  insert300 ck_db "tail300";
  must (D.save_classified ck_db ck_lim);
  let ck_before = read_file ck_lim in
  let ck_status, ck_out =
    run_limited 64 [| duck; "checkpoint"; ck_lim; "truncate" |]
  in
  Printf.printf "bench300 checkpoint limited %s out=%s\n%!"
    ck_status (String.trim ck_out);
  check "checkpoint fold under limit: classified, file untouched"
    (ck_status = "exited:1" && is_efbig_out ck_out
     && read_file ck_lim = ck_before && tmp_orphans () = []);
  let ck_retry_code, _ =
    run_capture [| duck; "checkpoint"; ck_lim; "truncate" |]
  in
  check "checkpoint retry after limit lifted lands"
    (ck_retry_code = 0
     && count_key (load_or_fail ck_lim) "tail300" = 1);
  (* dump to redirected stdout past the limit *)
  let dump_out = Filename.concat dir "lim-dump-out.sql" in
  let d_status, d_out =
    run_limited 64
      [| "/bin/bash"; "-c";
         "exec \"$1\" dump \"$2\" > \"$3\""; "bash"; duck; lim_file;
         dump_out |]
  in
  check "dump stdout past limit: exit 1 classified, partial file"
    (d_status = "exited:1" && is_efbig_out d_out
     && Sys.file_exists dump_out
     && (Unix.stat dump_out).Unix.st_size <= 65536
     && (Unix.stat dump_out).Unix.st_size > 0);
  (* zero limit *)
  let z_status, z_out = run_limited 0 [| duck; "vacuum"; lim_file |] in
  Printf.printf "bench300 vacuum0 %s out=%s orphans=%s same=%b\n%!"
    z_status (String.trim z_out)
    (String.concat "," (tmp_orphans ()))
    (read_file lim_file = lim_before);
  check "vacuum at fsize limit 0: classified, untouched"
    (z_status = "exited:1" && is_efbig_out z_out
     && read_file lim_file = lim_before && tmp_orphans () = []);
  (* retries with the limit lifted land exact *)
  let retry_ok argv = fst (run_capture argv) = 0 in
  check "backup/seal/dump/analyze retry after limit lifted"
    (retry_ok [| duck; "backup"; lim_file; bk_dst |]
     && count_key (load_or_fail bk_dst) "k00001" = 1
     && retry_ok [| duck; "seal"; lim_file; seal_dst |]
     && Sys.file_exists seal_dst
     && retry_ok [| duck; "dump"; lim_file; dump_dst |]
     && contains (read_file dump_dst) "k00001"
     && retry_ok [| duck; "analyze"; lim_file |]);
  let lim_after_analyze = read_file lim_file in
  check "vacuum retry after limit lifted lands"
    (retry_ok [| duck; "vacuum"; lim_file |]
     && count_key (load_or_fail lim_file) "k01999" = 1
     && String.length lim_after_analyze > 0);

  (* import / unseal dst under limit (same atomic
     temp discipline), retry lands *)
  let import_dst = Filename.concat dir "import300.duck" in
  let imp_status, imp_out =
    run_limited 64 [| duck; "import"; dump_dst; import_dst |]
  in
  let unseal_dst = Filename.concat dir "unseal300.duck" in
  let uns_status, uns_out =
    run_limited 64 [| duck; "unseal"; seal_dst; unseal_dst |]
  in
  check "import/unseal dst under limit classified, retry lands"
    (imp_status = "exited:1" && is_efbig_out imp_out
     && not (Sys.file_exists import_dst)
     && uns_status = "exited:1" && is_efbig_out uns_out
     && not (Sys.file_exists unseal_dst)
     && tmp_orphans () = []
     && retry_ok [| duck; "import"; dump_dst; import_dst |]
     && count_key (load_or_fail import_dst) "k00001" = 1
     && retry_ok [| duck; "unseal"; seal_dst; unseal_dst |]
     && count_key (load_or_fail unseal_dst) "k00001" = 1);

  (* journal append: same db value retry after the
     parent raises the child's soft limit *)
  let app_file = Filename.concat dir "append300.duck" in
  must (D.save_classified (small_db [ "a1"; "a2" ]) app_file);
  let app_before = read_file app_file in
  let child_in_r, child_in_w = Unix.pipe () in
  let child_out_r, child_out_w = Unix.pipe () in
  let app_pid =
    let wrapped =
      [| "/bin/bash"; "-c";
         "ulimit -S -f \"$1\"; shift; exec \"$@\""; "bash"; "64";
         self_exe; "child300"; "append-retry"; app_file |]
    in
    Unix.create_process_env wrapped.(0) wrapped
      (Unix.environment ()) child_in_r child_out_w child_out_w
  in
  Unix.close child_in_r;
  Unix.close child_out_w;
  let child_ic = Unix.in_channel_of_descr child_out_r in
  let first_line = try input_line child_ic with End_of_file -> "" in
  let app_untouched = read_file app_file = app_before in
  let raised = prlimit_raise app_pid in
  let child_oc = Unix.out_channel_of_descr child_in_w in
  output_string child_oc "go\n";
  flush child_oc;
  let retry_line = try input_line child_ic with End_of_file -> "" in
  let _, app_status = Unix.waitpid [] app_pid in
  Printf.printf "bench300 append first=%s retry=%s status=%s\n%!"
    first_line retry_line (status_str app_status);
  check "journal append EFBIG rollback, same-value retry lands"
    (contains first_line "first=err:" && is_efbig_out first_line
     && app_untouched && raised
     && retry_line = "retry=ok"
     && status_str app_status = "exited:0"
     && count_key (load_or_fail app_file) "big300" = 1);
  (* append at limit 0, then new-connection retry *)
  let app0_file = Filename.concat dir "append0.duck" in
  must (D.save_classified (small_db [ "b1" ]) app0_file);
  let app0_before = read_file app0_file in
  let a0_status, a0_out =
    run_limited 0 [| self_exe; "child300"; "append"; app0_file |]
  in
  let a0_untouched = read_file app0_file = app0_before in
  Printf.printf "bench300 append0 %s out=%s untouched=%b\n%!"
    a0_status (String.trim a0_out) a0_untouched;
  let a0_retry_code, a0_retry_out =
    run_capture [| self_exe; "child300"; "append"; app0_file |]
  in
  check "append at limit 0 classified, new-connection retry lands"
    (a0_status = "exited:0" && contains a0_out "append=err:"
     && is_efbig_out a0_out
     && a0_untouched
     && a0_retry_code = 0 && contains a0_retry_out "append=ok"
     && count_key (load_or_fail app0_file) "big300" = 1);

  (* daemon under limit: big write classified, daemon
     stays alive, acked rows intact, retry after
     raise lands *)
  let dm_file = Filename.concat dir "daemon300.duck" in
  let dm_db = D.open_db () in
  must (D.create_table_classified dm_db "t" [ "id"; "body"; "n" ]);
  for i = 0 to 199 do
    must
      (D.insert_classified dm_db "t"
         [ D.Text (Printf.sprintf "d%04d" i);
           D.Text (String.make 200 'y'); D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified dm_db dm_file);
  let dm_sock = Filename.concat dir "daemon300.sock" in
  let dm_pid =
    spawn_limited 128
      [| duck; "serve"; dm_file; dm_sock |]
      [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dm_sock));
  let dm_client = connect dm_sock dm_file in
  let dm_ping1 = Duck_serve.call dm_client "ping" [] in
  let dm_small =
    Duck_serve.call dm_client "row_put"
      [ "t"; "Tdm-small"; "Tsmall body"; "I300" ]
  in
  let dm_big =
    Duck_serve.call dm_client "row_put"
      [ "t"; "Tdm-big"; "T" ^ String.make 100_000 'z'; "I300" ]
  in
  let dm_ping2 = Duck_serve.call dm_client "ping" [] in
  let dm_get_small =
    Duck_serve.call dm_client "row_get" [ "t"; "1"; "id"; "Tdm-small" ]
  in
  Printf.printf "bench300 daemon big=%s\n%!"
    (match dm_big with
     | Ok _ -> "ok"
     | Error e -> "err:" ^ e.D.message);
  check "daemon big write EFBIG classified, alive, acked intact"
    (dm_ping1 = Ok [ "pong" ] && dm_small = Ok []
     && (match dm_big with
         | Error e -> is_efbig_out e.D.message
         | Ok _ -> false)
     && dm_ping2 = Ok [ "pong" ]
     && (match dm_get_small with Ok (_ :: _) -> true | _ -> false));
  let dm_raised = prlimit_raise dm_pid in
  let dm_big_retry =
    Duck_serve.call dm_client "row_put"
      [ "t"; "Tdm-big"; "T" ^ String.make 100_000 'z'; "I300" ]
  in
  Unix.sleepf 0.5;
  let dm_orphans = tmp_orphans () in
  Duck_serve.close_client dm_client;
  kill_tree dm_file dm_pid;
  check "daemon retry after raise lands, no temp orphans"
    (dm_raised && dm_big_retry = Ok [] && dm_orphans = []
     && count_key (load_or_fail dm_file) "dm-big" = 1
     && count_key (load_or_fail dm_file) "dm-small" = 1);

  (* sealed daemon append under limit *)
  let machine_id =
    Printf.sprintf "synthetic-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  let sealed_src = Filename.concat dir "sealed-src300.duck" in
  must (D.save_classified (small_db [ "s1" ]) sealed_src);
  let sealed_file = Filename.concat dir "sealed300.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None ~machine_id:(Some machine_id) sealed_src
       sealed_file
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  let sealed_before = read_file sealed_file in
  let sealed_sock = Filename.concat dir "sealed300.sock" in
  let sealed_pid =
    spawn_limited 64
      [| duck; "serve"; sealed_file; sealed_sock |]
      [ "OPENCODE_DUCK_SEALED_MODE=machine";
        "DUCK_MACHINE_ID=" ^ machine_id ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sealed_sock));
  let sealed_client = connect sealed_sock sealed_file in
  let sealed_big =
    Duck_serve.call sealed_client "row_put"
      [ "t"; "Tseal-big"; "T" ^ String.make 100_000 'z'; "I300" ]
  in
  let sealed_ping = Duck_serve.call sealed_client "ping" [] in
  let sealed_untouched = read_file sealed_file = sealed_before in
  let sealed_raised = prlimit_raise sealed_pid in
  let sealed_retry =
    Duck_serve.call sealed_client "row_put"
      [ "t"; "Tseal-big"; "T" ^ String.make 100_000 'z'; "I300" ]
  in
  Duck_serve.close_client sealed_client;
  kill_tree sealed_file sealed_pid;
  check "sealed append EFBIG classified, alive, retry lands"
    ((match sealed_big with
      | Error e -> is_efbig_out e.D.message
      | Ok _ -> false)
     && sealed_ping = Ok [ "pong" ] && sealed_untouched
     && sealed_raised && sealed_retry = Ok []);

  (* FTS sidecar persist under limit: best-effort
     cache, search stays exact, no orphan temp *)
  let fts_file = Filename.concat dir "fts300.duck" in
  let fts_db = D.open_db () in
  must (D.create_table_classified fts_db "docs" [ "id"; "body" ]);
  for i = 0 to 1999 do
    must
      (D.insert_classified fts_db "docs"
         [ D.Int (Int64.of_int i);
           D.Text
             ("database migration compiler cache session row"
              ^ string_of_int i) ])
  done;
  must (D.save_classified fts_db fts_file);
  (match
     Duck_fts.create_with_tokenizer fts_db "docs_fts" "docs" "body"
       "unicode61"
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified fts_db fts_file);
  let fts_before = read_file fts_file in
  let fts_status, fts_out =
    run_limited 64 [| self_exe; "child300"; "fts-persist"; fts_file |]
  in
  Printf.printf "bench300 fts-persist %s %s\n%!" fts_status
    (String.trim fts_out);
  check "fts persist under limit: not persisted, search exact"
    (fts_status = "exited:0"
     && contains fts_out "persisted=false hits=100"
     && read_file fts_file = fts_before && tmp_orphans () = []);

  (* sqlite oracle: the C library dies by SIGXFSZ
     (duck classified refusal is the divergence);
     with the signal ignored sqlite reports disk
     full, integrity intact either way *)
  let sq_file = Filename.concat dir "oracle300.db" in
  let sq_create_code, _ =
    run_capture
      [| "sqlite3"; sq_file;
         "pragma journal_mode=wal; create table t(id integer \
          primary key, v text); insert into t values(1,'a');" |]
  in
  (* the test process itself ignores SIGXFSZ (Duck_db
     init) and children inherit it, so the oracle
     launcher resets the disposition to default --
     stock libsqlite behaviour -- before exec *)
  let sq_status, _ =
    run_status
      [| "python3"; "-c";
         "import os,resource,signal,sys;           signal.signal(signal.SIGXFSZ, signal.SIG_DFL);           resource.setrlimit(resource.RLIMIT_FSIZE,(65536,65536));           os.execvp('sqlite3', sys.argv[1:])";
         "sqlite3"; sq_file;
         "insert into t values(2, printf('%.*c',200000,'x'));" |]
  in
  let sq_after_code, sq_after =
    run_capture
      [| "sqlite3"; sq_file;
         "select count(*) from t; pragma integrity_check;" |]
  in
  Printf.printf "bench300 sqlite oracle insert %s after=%s\n%!"
    sq_status (String.trim sq_after);
  check "sqlite oracle dies SIGXFSZ, integrity intact (divergence)"
    (sq_create_code = 0
     && sq_status = "signaled:" ^ string_of_int Sys.sigxfsz
     && sq_after_code = 0 && contains sq_after "1"
     && contains sq_after "ok");
  let sq_py = Filename.concat dir "oracle300.py" in
  write_file sq_py
    "import resource, signal, sqlite3, sys\n\
     signal.signal(signal.SIGXFSZ, signal.SIG_IGN)\n\
     resource.setrlimit(resource.RLIMIT_FSIZE, (65536, 65536))\n\
     con = sqlite3.connect(sys.argv[1])\n\
     try:\n\
     \    con.execute(\"insert into t values(3, printf('%.*c',200000,'x'))\")\n\
     \    con.commit(); print('insert=ok')\n\
     except Exception as e:\n\
     \    print('insert=err:' + str(e))\n\
     print('integrity=' + con.execute('pragma integrity_check').fetchone()[0])\n";
  let sq_py_code, sq_py_out =
    run_capture [| "python3"; sq_py; sq_file |]
  in
  Printf.printf "bench300 sqlite ignored-signal oracle %s\n%!"
    (String.trim sq_py_out);
  check "sqlite under ignored SIGXFSZ reports disk full"
    (sq_py_code = 0 && contains sq_py_out "insert=err:"
     && (contains sq_py_out "full"
         || contains sq_py_out "I/O error")
     && contains sq_py_out "integrity=ok");

  (* hardlink bound repin (phase297) *)
  let h1 = Filename.concat dir "h1.duck" in
  let h2 = Filename.concat dir "h2.duck" in
  must (D.save_classified (small_db [ "h0" ]) h1);
  Unix.link h1 h2;
  let dha = load_or_fail h1 in
  insert300 dha "ha";
  let hl_append = D.save_classified dha h1 = Ok () in
  let hl_shared =
    hl_append
    && (Unix.stat h1).Unix.st_ino = (Unix.stat h2).Unix.st_ino
    && count_key (load_or_fail h2) "ha" = 1
  in
  insert300 dha "hc";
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
  Printf.printf "bench300 big base_bytes=%d\n%!" big_len;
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
      "bench300 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench300 big ab median load off=%.2f on=%.2f save \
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
      "bench300 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench300 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench300 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt300-%d-%d" w i;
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
    "bench300 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench300 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench300 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench300 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase300 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end
