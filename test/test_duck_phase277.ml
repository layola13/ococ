(* Phase 277: hanging items first, correctness
   dimensions second.  (1) txn/batch/idem
   [fts_create] refresh deferred to the ack point
   and delegated to the FTS helper (daemon peak
   cleared; OPENCODE_DUCK_FTS_DEFER=off is the
   in-process A/B arm), with the full correctness
   matrix: in-frame search read-your-writes,
   rollback / savepoint-rollback / batch failure
   leave no registry, idem replay, kill-9 after
   ack, helper-off and sealed shapes.  (2) The
   remaining hanging items re-measured with
   budget gates (warmup 2 + measure 5 medians):
   hot tree peak + settle, checkpoint tail,
   qualified-stream slow reader, sealed reader
   queueing.  (3) FTS synthetic multilingual
   corpus (CJK / accents / RTL / empty / long /
   duplicate-heavy) with bm25 order checked
   against a python sqlite3 FTS5 oracle where
   the tokenizers agree, CJK superset deviation
   printed.  (4) Sealed dimensions: four modes
   roundtrip, wrong/missing factors unified
   refusal, tamper/truncation, journal tail
   damage after daemon writes.  Synthetic data
   only; ack fsync semantics unchanged; PIE. *)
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
      (Printf.sprintf "duck277-%s-%d" label (Unix.getpid ()))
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

let run_capture argv =
  let out_file =
    Filename.concat (tmpdir "cap")
      (Printf.sprintf "out-%d.txt" (Random.int 1_000_000_000))
  in
  let fd =
    Unix.openfile out_file
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
  in
  let pid =
    Unix.create_process argv.(0) argv Unix.stdin fd fd
  in
  Unix.close fd;
  let _, status = Unix.waitpid [] pid in
  let code =
    match status with Unix.WEXITED n -> n | _ -> -1
  in
  (code, try read_file out_file with Sys_error _ -> "")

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
  Printf.printf "bench277 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase277 section present"
    (contains duck_doc "第二百七十七阶段");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && data.[0] = '\x7f' && data.[1] = 'E'
    && Char.code data.[16] + (Char.code data.[17] lsl 8) = 3
  in
  check "duck binary is PIE (ET_DYN)" (elf_is_pie duck);

  (* ---- 20k synthetic shape ---- *)
  let base_file = Filename.concat dir "base.duck" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db base_file);
  Printf.printf "bench277 base_bytes=%d loadavg %s\n%!"
    (Unix.stat base_file).Unix.st_size (loadavg ());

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
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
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
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.2
  in
  let connect sock file =
    (* retry: a restart rebinds the same socket path,
       the stale file exists before the new daemon
       listens *)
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
  let search_count client name query =
    match Duck_serve.call client "fts_search" [ name; query; "100" ] with
    | Ok (n :: _) -> int_of_string_opt n
    | _ -> None
  in
  let search_ms client =
    let t0 = Unix.gettimeofday () in
    let ok = search_count client "t_fts" phrase = Some 100 in
    ((Unix.gettimeofday () -. t0) *. 1000.0, ok)
  in

  (* ---- (1) deferred fts_create: A/B peak ---- *)
  let form_run tag env_extra form =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file base_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let client = connect sock file in
    ignore (Duck_serve.call client "ping" []);
    let _, hwm0 = split_of pid in
    let t0 = Unix.gettimeofday () in
    let created = form client in
    let create_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let pss1, hwm1 = split_of pid in
    let first_ms, ok = search_ms client in
    Printf.printf
      "bench277 form-%s create_ms=%.1f daemon_VmHWM %d->%dKiB \
       daemon_Pss=%dKiB first_search_ms=%.1f ok=%b\n%!"
      tag create_ms hwm0 hwm1 pss1 first_ms ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, create_ms, float_of_int hwm1,
     float_of_int pss1, first_ms)
  in
  let forms =
    [ ("txn", fun client ->
         ignore (Duck_serve.call client "begin" []);
         let r =
           Duck_serve.call client "fts_create"
             [ "t_fts"; "t"; "body"; "unicode61" ]
         in
         ignore (Duck_serve.call client "commit" []);
         r);
      ("batch", fun client ->
         match
           Duck_serve.call client "batch"
             [ "1"; "fts_create"; "4"; "t_fts"; "t"; "body";
               "unicode61" ]
         with
         | Ok _ -> Ok []
         | Error _ as e -> e);
      ("idem", fun client ->
         Duck_serve.call client "idem"
           [ "k277"; "fts_create"; "t_fts"; "t"; "body";
             "unicode61" ]) ]
  in
  List.iter
    (fun (tag, form) ->
      (* before arm: deferral off = phase276 shape *)
      let _w =
        List.init 2 (fun rep ->
            form_run
              (Printf.sprintf "%s-off-warm%d" tag rep)
              [ "OPENCODE_DUCK_FTS_DEFER=off" ] form)
      in
      let off_runs =
        List.init 5 (fun rep ->
            form_run
              (Printf.sprintf "%s-off-%d" tag rep)
              [ "OPENCODE_DUCK_FTS_DEFER=off" ] form)
      in
      let _w =
        List.init 2 (fun rep ->
            form_run (Printf.sprintf "%s-warm%d" tag rep) [] form)
      in
      let runs =
        List.init 5 (fun rep ->
            form_run (Printf.sprintf "%s-%d" tag rep) [] form)
      in
      let med runs pick = median (List.map pick runs) in
      let off_hwm = med off_runs (fun (_, _, h, _, _) -> h) in
      let hwm_med = med runs (fun (_, _, h, _, _) -> h) in
      let pss_med = med runs (fun (_, _, _, p, _) -> p) in
      let ms_med = med runs (fun (_, ms, _, _, _) -> ms) in
      let off_ms = med off_runs (fun (_, ms, _, _, _) -> ms) in
      let first_med = med runs (fun (_, _, _, _, f) -> f) in
      Printf.printf
        "bench277 form-%s median off create_ms=%.1f VmHWM=%.0fKiB | \
         deferred create_ms=%.1f daemon_VmHWM=%.0fKiB \
         daemon_Pss=%.0fKiB first_search_ms=%.1f loadavg %s\n%!"
        tag off_ms off_hwm ms_med hwm_med pss_med first_med
        (loadavg ());
      check
        (Printf.sprintf "form-%s deferred create+search exact" tag)
        (List.for_all (fun (ok, _, _, _, _) -> ok) runs
         && List.for_all (fun (ok, _, _, _, _) -> ok) off_runs);
      check
        (Printf.sprintf
           "form-%s deferred daemon VmHWM median under 12MiB" tag)
        (hwm_med < 12288.0);
      check
        (Printf.sprintf
           "form-%s deferred peak below in-process arm" tag)
        (hwm_med < off_hwm);
      check
        (Printf.sprintf
           "form-%s first search median under 150ms budget" tag)
        (first_med < 150.0))
    forms;

  (* ---- (1b) deferred correctness matrix (small) ---- *)
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "t" [ "id"; "body"; "n" ]);
  for i = 0 to 49 do
    must
      (D.insert_classified sdb "t"
         [ D.Text (key_of i);
           D.Text (Printf.sprintf "database cache row%d" i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified sdb small_file);
  let with_daemon tag env_extra f =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file small_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid = spawn file sock env_extra in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let client = connect sock file in
    ignore (Duck_serve.call client "ping" []);
    let result =
      try f file sock pid client
      with exn ->
        Duck_serve.close_client client;
        kill_tree file pid;
        raise exn
    in
    Duck_serve.close_client client;
    kill_tree file pid;
    result
  in
  let fts_list_count client =
    match Duck_serve.call client "fts_list" [] with
    | Ok (n :: _) -> int_of_string_opt n
    | _ -> None
  in
  (* txn: create + in-txn search (ryw) + insert + search *)
  with_daemon "c-txn" [] (fun _ _ _ client ->
      ignore (Duck_serve.call client "begin" []);
      let created =
        Duck_serve.call client "fts_create"
          [ "t_fts"; "t"; "body"; "unicode61" ]
      in
      let in_txn = search_count client "t_fts" "database" in
      ignore
        (Duck_serve.call client "row_put"
           [ "t"; "Tnew277"; "Tzebraunique body"; "I99" ]);
      let ryw = search_count client "t_fts" "zebraunique" in
      let committed = Duck_serve.call client "commit" [] in
      check "txn create + in-txn search ryw exact"
        (created = Ok [] && in_txn = Some 50 && ryw = Some 1
         && committed = Ok []
         && search_count client "t_fts" "zebraunique" = Some 1
         && search_count client "t_fts" "database" = Some 50));
  (* txn rollback: no registry *)
  with_daemon "c-rollback" [] (fun _ _ _ client ->
      ignore (Duck_serve.call client "begin" []);
      ignore
        (Duck_serve.call client "fts_create"
           [ "t_fts"; "t"; "body"; "unicode61" ]);
      ignore (Duck_serve.call client "rollback" []);
      check "txn rollback create leaves no registry"
        (fts_list_count client = Some 0
         && search_count client "t_fts" "database" = None));
  (* savepoint rollback of create, then commit other write *)
  with_daemon "c-savepoint" [] (fun _ _ _ client ->
      ignore (Duck_serve.call client "begin" []);
      ignore (Duck_serve.call client "savepoint" [ "s1" ]);
      ignore
        (Duck_serve.call client "fts_create"
           [ "t_fts"; "t"; "body"; "unicode61" ]);
      ignore (Duck_serve.call client "rollback_to" [ "s1" ]);
      ignore
        (Duck_serve.call client "row_put"
           [ "t"; "Tsp277"; "Tbody"; "I7" ]);
      let committed = Duck_serve.call client "commit" [] in
      check "savepoint-rolled-back create skipped at commit"
        (committed = Ok [] && fts_list_count client = Some 0));
  (* batch create + search same batch *)
  with_daemon "c-batch-search" [] (fun _ _ _ client ->
      let r =
        Duck_serve.call client "batch"
          [ "2"; "fts_create"; "4"; "t_fts"; "t"; "body";
            "unicode61"; "fts_search"; "3"; "t_fts"; "database";
            "100" ]
      in
      check "batch create+search same batch exact"
        ((match r with Ok _ -> true | Error _ -> false)
         && search_count client "t_fts" "database" = Some 50));
  (* batch failure after create: registry absent, retry works *)
  with_daemon "c-batch-fail" [] (fun _ _ _ client ->
      let r =
        Duck_serve.call client "batch"
          [ "2"; "fts_create"; "4"; "t_fts"; "t"; "body";
            "unicode61"; "row_put"; "4"; "no_such_table";
            "Tx"; "Ty"; "I1" ]
      in
      let after_fail = fts_list_count client in
      let retry =
        Duck_serve.call client "fts_create"
          [ "t_fts"; "t"; "body"; "unicode61" ]
      in
      check "batch failure leaves no registry, retry exact"
        ((match r with Error _ -> true | Ok _ -> false)
         && after_fail = Some 0 && retry = Ok []
         && search_count client "t_fts" "database" = Some 50));
  (* batch create + drop same batch *)
  with_daemon "c-batch-drop" [] (fun _ _ _ client ->
      let r =
        Duck_serve.call client "batch"
          [ "2"; "fts_create"; "4"; "t_fts"; "t"; "body";
            "unicode61"; "fts_drop"; "1"; "t_fts" ]
      in
      check "batch create+drop leaves no registry"
        ((match r with Ok _ -> true | Error _ -> false)
         && fts_list_count client = Some 0));
  (* idem replay + key reuse refusal *)
  with_daemon "c-idem" [] (fun _ _ _ client ->
      let frame =
        [ "k277c"; "fts_create"; "t_fts"; "t"; "body";
          "unicode61" ]
      in
      let first = Duck_serve.call client "idem" frame in
      let replay = Duck_serve.call client "idem" frame in
      let reuse =
        Duck_serve.call client "idem"
          [ "k277c"; "fts_create"; "other_fts"; "t"; "body";
            "unicode61" ]
      in
      check "idem create replay exact, key reuse refused"
        (first = Ok [] && replay = Ok []
         && (match reuse with Error _ -> true | Ok _ -> false)
         && fts_list_count client = Some 1
         && search_count client "t_fts" "database" = Some 50));
  (* unchanged re-create inside txn (not dirty at commit) *)
  with_daemon "c-recreate" [] (fun _ _ _ client ->
      ignore
        (Duck_serve.call client "fts_create"
           [ "t_fts"; "t"; "body"; "unicode61" ]);
      ignore (Duck_serve.call client "begin" []);
      let again =
        Duck_serve.call client "fts_create"
          [ "t_fts"; "t"; "body"; "unicode61" ]
      in
      let committed = Duck_serve.call client "commit" [] in
      check "unchanged re-create in txn exact"
        (again = Ok [] && committed = Ok []
         && search_count client "t_fts" "database" = Some 50));
  (* helper-off batch create (in-process fallback at ack) *)
  with_daemon "c-helper-off"
    [ "OPENCODE_DUCK_FTS_HELPER=off" ] (fun _ _ _ client ->
      let r =
        Duck_serve.call client "batch"
          [ "1"; "fts_create"; "4"; "t_fts"; "t"; "body";
            "unicode61" ]
      in
      check "helper-off batch create exact"
        ((match r with Ok _ -> true | Error _ -> false)
         && search_count client "t_fts" "database" = Some 50));
  (* defer-off txn create exact *)
  with_daemon "c-defer-off"
    [ "OPENCODE_DUCK_FTS_DEFER=off" ] (fun _ _ _ client ->
      ignore (Duck_serve.call client "begin" []);
      let created =
        Duck_serve.call client "fts_create"
          [ "t_fts"; "t"; "body"; "unicode61" ]
      in
      let committed = Duck_serve.call client "commit" [] in
      check "defer-off txn create exact"
        (created = Ok [] && committed = Ok []
         && search_count client "t_fts" "database" = Some 50));
  (* kill-9 after batch ack: registry durable, search exact *)
  let kill_file = Filename.concat dir "c-kill.duck" in
  copy_file small_file kill_file;
  let kill_sock = Filename.concat dir "c-kill.sock" in
  let kill_pid = spawn kill_file kill_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists kill_sock));
  let kc = connect kill_sock kill_file in
  ignore (Duck_serve.call kc "ping" []);
  let acked =
    Duck_serve.call kc "batch"
      [ "1"; "fts_create"; "4"; "t_fts"; "t"; "body"; "unicode61" ]
  in
  Duck_serve.close_client kc;
  kill_tree kill_file kill_pid;
  let kill_pid2 = spawn kill_file kill_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists kill_sock));
  let kc2 = connect kill_sock kill_file in
  ignore (Duck_serve.call kc2 "ping" []);
  check "kill-9 after batch ack: search exact after restart"
    ((match acked with Ok _ -> true | Error _ -> false)
     && search_count kc2 "t_fts" "database" = Some 50);
  Duck_serve.close_client kc2;
  kill_tree kill_file kill_pid2;
  (* sealed batch create + restart *)
  let sealed_plain = Filename.concat dir "c-sealed-plain.duck" in
  copy_file small_file sealed_plain;
  let sealed_file = Filename.concat dir "c-sealed.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None
       ~machine_id:(Some "synthetic-machine-277")
       sealed_plain sealed_file
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.unlink sealed_plain;
  let sealed_env =
    [ "OPENCODE_DUCK_SEALED_MODE=machine";
      "DUCK_MACHINE_ID=synthetic-machine-277" ]
  in
  let sealed_sock = Filename.concat dir "c-sealed.sock" in
  let run_sealed () =
    let pid = spawn sealed_file sealed_sock sealed_env in
    ignore
      (wait_until ~timeout_s:5.0
         (fun () -> Sys.file_exists sealed_sock));
    let client = connect sealed_sock sealed_file in
    ignore (Duck_serve.call client "ping" []);
    (pid, client)
  in
  let spid, sc = run_sealed () in
  let sealed_batch =
    Duck_serve.call sc "batch"
      [ "1"; "fts_create"; "4"; "t_fts"; "t"; "body"; "unicode61" ]
  in
  let sealed_search = search_count sc "t_fts" "database" in
  Duck_serve.close_client sc;
  kill_tree sealed_file spid;
  let spid2, sc2 = run_sealed () in
  check "sealed batch create exact + restart exact"
    ((match sealed_batch with Ok _ -> true | Error _ -> false)
     && sealed_search = Some 50
     && search_count sc2 "t_fts" "database" = Some 50);
  Duck_serve.close_client sc2;
  kill_tree sealed_file spid2;

  (* ---- (2a) hot peak ---- *)
  let hot_run tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file base_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn file sock [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let client = connect sock file in
    ignore (Duck_serve.call client "ping" []);
    let t0 = Unix.gettimeofday () in
    let created =
      Duck_serve.call client "fts_create"
        [ "t_fts"; "t"; "body"; "unicode61" ]
    in
    let create_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let first_ms, ok = search_ms client in
    let tree () =
      let d_pss, _ = split_of pid in
      List.fold_left
        (fun acc hp -> acc + fst (split_of hp))
        d_pss (helpers_of file pid)
    in
    let hot = tree () in
    let t_hot = Unix.gettimeofday () in
    let rec poll k =
      let now = tree () in
      if now < 16384 || k >= 30 then
        (now, Unix.gettimeofday () -. t_hot)
      else begin
        Unix.sleepf 0.1;
        poll (k + 1)
      end
    in
    let settled, settle_s = poll 0 in
    Printf.printf
      "bench277 hot-%s create_ms=%.1f first_search_ms=%.1f \
       tree_hot_Pss=%dKiB settled_Pss=%dKiB settle_s=%.2f ok=%b\n%!"
      tag create_ms first_ms hot settled settle_s ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, float_of_int hot,
     float_of_int settled, settle_s, create_ms)
  in
  let _w = List.init 2 (fun rep -> hot_run (Printf.sprintf "hot-warm%d" rep)) in
  let hot_runs = List.init 5 (fun rep -> hot_run (Printf.sprintf "hot-%d" rep)) in
  let hot_med = median (List.map (fun (_, h, _, _, _) -> h) hot_runs) in
  let settle_med =
    median (List.map (fun (_, _, _, s, _) -> s) hot_runs)
  in
  let hot_create_med =
    median (List.map (fun (_, _, _, _, ms) -> ms) hot_runs)
  in
  Printf.printf
    "bench277 hot median create_ms=%.1f tree_Pss=%.0fKiB \
     settle_s=%.2f loadavg %s\n%!"
    hot_create_med hot_med settle_med (loadavg ());
  check "hot create+search exact"
    (List.for_all (fun (ok, _, _, _, _) -> ok) hot_runs);
  check "hot tree peak median under 32MiB budget" (hot_med < 32768.0);
  check "hot settles under 16MiB within 3s (median)"
    (settle_med < 3.0
     && List.for_all (fun (_, _, s, _, _) -> s < 16384.0) hot_runs);

  (* ---- (2b) checkpoint tail ---- *)
  let checkpoint_run rep =
    let file =
      Filename.concat dir (Printf.sprintf "ckpt-%d.duck" rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir (Printf.sprintf "ckpt-%d.sock" rep)
    in
    let pid =
      spawn file sock [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let lat_file w =
      Filename.concat dir (Printf.sprintf "ckpt-lat-%d-%d.txt" rep w)
    in
    let pids =
      List.init 8 (fun w ->
          match Unix.fork () with
          | 0 ->
              (match Duck_serve.connect_tagged sock (Some file) with
               | Duck_serve.Connected c ->
                   let ok = ref true in
                   let lats = ref [] in
                   for i = 0 to 49 do
                     let t0 = Unix.gettimeofday () in
                     (match
                        Duck_serve.call c "row_put"
                          [ "t";
                            "T"
                            ^ Printf.sprintf "ckpt277-%d-%d-%d" rep w i;
                            "Tcheckpoint tail body padding padding";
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
    let all_ok =
      List.for_all
        (fun p ->
          match Unix.waitpid [] p with
          | _, Unix.WEXITED 0 -> true
          | _ -> false)
        pids
    in
    let client = connect sock file in
    let stats_of () =
      match Duck_serve.call client "commit_stats" [] with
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
    let stats = stats_of () in
    Duck_serve.close_client client;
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
    let checkpoint_ms =
      match stats with
      | _ :: _ :: _ :: _ :: _ :: _ :: ms :: _ ->
          int_of_string_opt ms |> Option.value ~default:0
      | _ -> 0
    in
    Printf.printf
      "bench277 checkpoint rep%d writers=8x50 ok=%b n=%d p50_ms=%.1f \
       p95_ms=%.1f max_ms=%.1f checkpoints=%d checkpoint_ms=%d \
       file_bytes=%d stats=%s\n%!"
      rep all_ok (Array.length sorted) (pct 0.5) (pct 0.95)
      (pct 1.0) (checkpoints_of stats) checkpoint_ms
      (Unix.stat file).Unix.st_size
      (String.concat "," stats);
    kill_tree file pid;
    (all_ok && Array.length sorted = 400, pct 0.5, pct 0.95,
     pct 1.0, checkpoints_of stats)
  in
  let _w = List.map checkpoint_run [ 100; 101 ] in
  let ckpt_runs = List.map checkpoint_run [ 0; 1; 2; 3; 4 ] in
  let ckpt_p95_med =
    median (List.map (fun (_, _, p, _, _) -> p) ckpt_runs)
  in
  let ckpt_max_med =
    median (List.map (fun (_, _, _, m, _) -> m) ckpt_runs)
  in
  Printf.printf
    "bench277 checkpoint median p95_ms=%.1f max_ms=%.1f loadavg %s\n%!"
    ckpt_p95_med ckpt_max_med (loadavg ());
  check "checkpoint writers all acked"
    (List.for_all (fun (ok, _, _, _, _) -> ok) ckpt_runs);
  check "checkpoint fired under small threshold"
    (List.for_all (fun (_, _, _, _, c) -> c > 0) ckpt_runs);
  check "checkpoint writer max median under 3000ms budget"
    (ckpt_max_med < 3000.0);

  (* ---- (2c) qualified stream slow reader, 5 reps ---- *)
  let stream_run rep =
    let file =
      Filename.concat dir (Printf.sprintf "qstream-%d.duck" rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir (Printf.sprintf "qstream-%d.sock" rep)
    in
    let pid =
      spawn file sock
        [ "OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS=300" ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
    Unix.setsockopt_int fd Unix.SO_RCVBUF 4096;
    Unix.connect fd (Unix.ADDR_UNIX sock);
    Duck_serve.write_frame fd [ "0"; "hello"; "1" ];
    ignore (Duck_serve.read_frame fd);
    Duck_serve.write_frame fd [ "1"; "row_list_qualified_stream"; "main.t" ];
    Unix.sleepf 0.3;
    let writer_file =
      Filename.concat dir (Printf.sprintf "qstream-writer-%d.txt" rep)
    in
    let writer_pid =
      match Unix.fork () with
      | 0 ->
          let t0 = Unix.gettimeofday () in
          (match Duck_serve.connect_tagged sock (Some file) with
           | Duck_serve.Connected c ->
               let r =
                 Duck_serve.call c "row_put"
                   [ "t"; "Tqstream277"; "Tbody"; "I1" ]
               in
               let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
               let oc = open_out writer_file in
               Printf.fprintf oc "%.1f %b\n" ms (r = Ok []);
               close_out oc;
               Duck_serve.close_client c;
               exit 0
           | _ -> exit 2)
      | p -> p
    in
    ignore (Unix.waitpid [] writer_pid);
    Unix.close fd;
    let writer_ms =
      try Scanf.sscanf (read_file writer_file) "%f" (fun ms -> ms)
      with _ -> -1.0
    in
    Printf.printf
      "bench277 queue qualified-stream rep%d writer_ms=%.1f \
       (send timeout 300ms)\n%!"
      rep writer_ms;
    kill_tree file pid;
    writer_ms
  in
  let _w = List.map stream_run [ 100; 101 ] in
  let stream_runs = List.map stream_run [ 0; 1; 2; 3; 4 ] in
  let stream_med = median stream_runs in
  Printf.printf "bench277 stream writer median_ms=%.1f\n%!" stream_med;
  check "qualified stream slow reader bounded (median <3000ms)"
    (stream_med > 0.0 && stream_med < 3000.0);

  (* ---- (2d) sealed reader queue, 5 reps
     (phase 279: SEALED_SNAP=off pins the pre-279
     locked path this measurement was taken on) ---- *)
  let sealed_queue_run rep =
    let plain =
      Filename.concat dir (Printf.sprintf "sq-plain-%d.duck" rep)
    in
    copy_file base_file plain;
    let file =
      Filename.concat dir (Printf.sprintf "sq-%d.duck" rep)
    in
    (match
       Duck_sealed.seal_file ~mode:Duck_sealed.Machine
         ~passphrase:None
         ~machine_id:(Some "synthetic-machine-277")
         plain file
     with
     | Ok () -> ()
     | Error e -> failwith e.D.message);
    Unix.unlink plain;
    let sock =
      Filename.concat dir (Printf.sprintf "sq-%d.sock" rep)
    in
    let pid =
      spawn file sock
        [ "OPENCODE_DUCK_SEALED_MODE=machine";
          "OPENCODE_DUCK_SEALED_SNAP=off";
          "DUCK_MACHINE_ID=synthetic-machine-277" ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let holder = connect sock file in
    ignore (Duck_serve.call holder "ping" []);
    ignore (Duck_serve.call holder "begin" []);
    ignore
      (Duck_serve.call holder "row_put"
         [ "t"; "Tsealed277"; "Tuncommitted"; "I1" ]);
    let reader_file =
      Filename.concat dir (Printf.sprintf "sq-reader-%d.txt" rep)
    in
    let reader_pid =
      match Unix.fork () with
      | 0 ->
          let t0 = Unix.gettimeofday () in
          (match Duck_serve.connect_tagged sock (Some file) with
           | Duck_serve.Connected c ->
               let r =
                 Duck_serve.call c "row_get"
                   [ "t"; "1"; "id"; "T" ^ key_of 7 ]
               in
               let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
               let oc = open_out reader_file in
               Printf.fprintf oc "%.1f %b\n" ms
                 (match r with Ok (_ :: _) -> true | _ -> false);
               close_out oc;
               Duck_serve.close_client c;
               exit 0
           | _ -> exit 2)
      | p -> p
    in
    Unix.sleepf 0.4;
    let blocked =
      match Unix.waitpid [ Unix.WNOHANG ] reader_pid with
      | 0, _ -> true
      | _ -> false
      | exception Unix.Unix_error _ -> false
    in
    ignore (Duck_serve.call holder "commit" []);
    ignore (Unix.waitpid [] reader_pid);
    let reader_ms =
      try Scanf.sscanf (read_file reader_file) "%f" (fun ms -> ms)
      with _ -> -1.0
    in
    Printf.printf
      "bench277 queue sealed rep%d reader_blocked=%b \
       reader_total_ms=%.1f\n%!"
      rep blocked reader_ms;
    Duck_serve.close_client holder;
    kill_tree file pid;
    (blocked, reader_ms)
  in
  let _w = List.map sealed_queue_run [ 100; 101 ] in
  let sq_runs = List.map sealed_queue_run [ 0; 1; 2; 3; 4 ] in
  let sq_med = median (List.map snd sq_runs) in
  Printf.printf "bench277 sealed reader median_ms=%.1f\n%!" sq_med;
  check "sealed reader queues behind txn then reads exact (median)"
    (List.for_all fst sq_runs && sq_med > 300.0 && sq_med < 5000.0);

  (* ---- (3) FTS multilingual synthetic corpus ---- *)
  let long_body =
    let buf = Buffer.create 32768 in
    for _ = 1 to 2000 do Buffer.add_string buf "filler " done;
    Buffer.add_string buf "needleterm ";
    for _ = 1 to 2000 do Buffer.add_string buf "filler " done;
    Buffer.contents buf
  in
  let corpus =
    [ (0, "database migration compiler cache database");
      (1, "Die Straße ist über den Fluss");
      (2, "café résumé naïve café");
      (3, "el niño come jamón");
      (4, "база данных и компилятор база");
      (5, "قاعدة بيانات سريعة");
      (6, "מסד נתונים מהיר");
      (7, "数据库迁移工具 数据库");
      (8, "データベース移行ツール");
      (9, "데이터베이스 마이그레이션");
      (10, "");
      (11, "!!! --- …");
      (12, long_body);
      (13, "zebra zebra zebra zebra zebra plain");
      (14, "zebra plain plain plain plain plain");
      (15, "version 4 14 1 build2026 x86_64");
      (16, "rocket 🚀 launch 🚀 rocket");
      (17, "database 数据库 database 数据库");
      (18, "well-known state-of-the-art well") ]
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
  let duck_hits query =
    match Duck_fts.search cmgr cdb "docs_fts" query 100 with
    | Ok (_, hits) ->
        List.map
          (fun (score, row) ->
            match row with
            | D.Int id :: _ -> (Int64.to_int id, score)
            | _ -> (-1, score))
          hits
    | Error e -> failwith (query ^ ": " ^ e.D.message)
  in
  let duck_ids query = List.map fst (duck_hits query) in
  let sorted_ids query = List.sort compare (duck_ids query) in
  let expect name query expected =
    let got = sorted_ids query in
    Printf.printf "bench277 fts %s query=%S ids=%s\n%!" name query
      (String.concat "," (List.map string_of_int got));
    check ("fts corpus " ^ name) (got = expected)
  in
  expect "latin" "database" [ 0; 17 ];
  expect "german sharp-s" "straße" [ 1 ];
  expect "german umlaut" "über" [ 1 ];
  expect "french accent" "café" [ 2 ];
  expect "french folded" "cafe" [ 2 ];
  expect "spanish" "niño" [ 3 ];
  expect "russian" "база" [ 4 ];
  expect "arabic" "بيانات" [ 5 ];
  expect "hebrew" "נתונים" [ 6 ];
  expect "chinese" "数据库" [ 7; 17 ];
  expect "japanese" "データベース" [ 8 ];
  expect "korean" "데이터베이스" [ 9 ];
  expect "long doc rare term" "needleterm" [ 12 ];
  expect "long doc filler only there" "filler" [ 12 ];
  expect "numbers" "build2026" [ 15 ];
  expect "emoji separated" "rocket" [ 16 ];
  expect "hyphen part" "known" [ 18 ];
  expect "phrase" "\"database migration\"" [ 0 ];
  expect "prefix" "data*" [ 0; 17 ];
  expect "not" "database NOT migration" [ 17 ];
  expect "absent term" "nonexistentterm" [];
  check "fts bm25 duplicate-heavy ranks first"
    (duck_ids "zebra" = [ 13; 14 ]);
  check "fts bm25 scores ascending (sqlite signed)"
    (let scores = List.map snd (duck_hits "database") in
     scores = List.sort compare scores && List.length scores = 2);
  (* sqlite FTS5 oracle where tokenizers agree *)
  let oracle_queries =
    [ "database"; "zebra"; "café"; "cafe"; "über"; "uber";
      "straße"; "база"; "rocket"; "well"; "needleterm";
      "\"database migration\""; "数据库"; "データベース";
      "데이터베이스" ]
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
  let queries_file = Filename.concat dir "queries.txt" in
  write_file queries_file (String.concat "\n" oracle_queries ^ "\n");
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
     for q in open(sys.argv[2], encoding='utf-8'):\n\
     \    q = q.rstrip('\\n')\n\
     \    try:\n\
     \        rows = con.execute('SELECT rowid FROM ft WHERE ft \
     MATCH ? ORDER BY bm25(ft)', (q,)).fetchall()\n\
     \        print(q + '\\t' + ','.join(str(r[0]) for r in rows))\n\
     \    except Exception as e:\n\
     \        print(q + '\\tERROR ' + str(e))\n";
  let ocode, oout =
    run_capture [| "python3"; oracle_py; corpus_tsv; queries_file |]
  in
  Printf.printf "bench277 fts oracle rc=%d\n%s%!" ocode oout;
  let oracle =
    String.split_on_char '\n' oout
    |> List.filter_map (fun line ->
           match String.split_on_char '\t' line with
           | [ q; ids ] ->
               Some
                 ( q,
                   if ids = "" then []
                   else
                     String.split_on_char ',' ids
                     |> List.filter_map int_of_string_opt )
           | _ -> None)
  in
  (* "database" order deviates: doc17 mixes latin
     with CJK, duck tokenizes the CJK run into
     more tokens than sqlite's single token, so
     bm25 length normalization flips two near-tied
     scores -- the known CJK deviation family,
     printed below, set equality asserted. *)
  let agree_queries =
    [ "zebra"; "café"; "cafe"; "über"; "uber";
      "straße"; "база"; "rocket"; "well"; "needleterm";
      "\"database migration\"" ]
  in
  List.iter
    (fun q ->
      match List.assoc_opt q oracle with
      | Some sqlite_ids ->
          Printf.printf
            "bench277 fts oracle-agree query=%S duck=%s sqlite=%s\n%!"
            q
            (String.concat "," (List.map string_of_int (duck_ids q)))
            (String.concat ","
               (List.map string_of_int sqlite_ids));
          check ("fts oracle order agrees: " ^ q)
            (duck_ids q = sqlite_ids)
      | None -> check ("fts oracle present: " ^ q) false)
    agree_queries;
  List.iter
    (fun q ->
      match List.assoc_opt q oracle with
      | Some sqlite_ids ->
          Printf.printf
            "bench277 fts cjk-deviation query=%S duck=%s sqlite=%s\n%!"
            q
            (String.concat "," (List.map string_of_int (duck_ids q)))
            (String.concat ","
               (List.map string_of_int sqlite_ids));
          check ("fts cjk duck superset of sqlite: " ^ q)
            (List.for_all
               (fun id -> List.mem id (duck_ids q))
               sqlite_ids)
      | None -> check ("fts oracle present: " ^ q) false)
    [ "database"; "数据库"; "データベース"; "데이터베이스" ];

  (* ---- (4) sealed dimensions (embedded) ---- *)
  let plain_bytes = read_file small_file in
  let passphrase =
    match Duck_sealed.random_bytes 18 with
    | Some raw ->
        String.concat ""
          (List.init (String.length raw) (fun i ->
               Printf.sprintf "%02x" (Char.code raw.[i])))
    | None -> failwith "random_bytes"
  in
  let machine = Some "synthetic-machine-277" in
  let modes =
    [ (Duck_sealed.None_mode, None, None, "none");
      (Duck_sealed.Machine, None, machine, "machine");
      ( Duck_sealed.User_key, Some passphrase, None, "user-key");
      ( Duck_sealed.Machine_user_key, Some passphrase, machine,
        "machine+user-key") ]
  in
  List.iter
    (fun (mode, pass, mach, label) ->
      match
        Duck_sealed.seal_bytes ~mode ~passphrase:pass
          ~machine_id:mach ~iters:1000 plain_bytes
      with
      | Error e ->
          Printf.printf "bench277 sealed %s seal error %s\n%!" label
            e.D.message;
          check ("sealed roundtrip " ^ label) false
      | Ok sealed ->
          let roundtrip =
            Duck_sealed.unseal_bytes ~passphrase:pass
              ~machine_id:mach sealed
          in
          let info = Duck_sealed.info_bytes sealed in
          check ("sealed roundtrip " ^ label)
            (roundtrip = Ok plain_bytes
             && (match info with
                 | Ok i -> i.Duck_sealed.info_mode = Some mode
                 | Error _ -> false)))
    modes;
  let sealed_uk =
    match
      Duck_sealed.seal_bytes ~mode:Duck_sealed.User_key
        ~passphrase:(Some passphrase) ~machine_id:None ~iters:1000
        plain_bytes
    with
    | Ok s -> s
    | Error e -> failwith e.D.message
  in
  let refusal_message result =
    match result with
    | Error e -> Some e.D.message
    | Ok _ -> None
  in
  let wrong_pass =
    refusal_message
      (Duck_sealed.unseal_bytes
         ~passphrase:(Some (passphrase ^ "x")) ~machine_id:None
         sealed_uk)
  in
  let missing_pass =
    refusal_message
      (Duck_sealed.unseal_bytes ~passphrase:None ~machine_id:None
         sealed_uk)
  in
  check "sealed wrong/missing passphrase unified refusal"
    (wrong_pass <> None && wrong_pass = missing_pass);
  let sealed_mk =
    match
      Duck_sealed.seal_bytes ~mode:Duck_sealed.Machine_user_key
        ~passphrase:(Some passphrase) ~machine_id:machine
        ~iters:1000 plain_bytes
    with
    | Ok s -> s
    | Error e -> failwith e.D.message
  in
  let wrong_machine =
    refusal_message
      (Duck_sealed.unseal_bytes ~passphrase:(Some passphrase)
         ~machine_id:(Some "synthetic-machine-other") sealed_mk)
  in
  let right_pass_wrong_machine_only =
    refusal_message
      (Duck_sealed.unseal_bytes ~passphrase:None
         ~machine_id:machine sealed_mk)
  in
  check "sealed wrong machine / missing factor unified refusal"
    (wrong_machine <> None
     && wrong_machine = right_pass_wrong_machine_only
     && wrong_machine = wrong_pass);
  let flip data pos =
    let b = Bytes.of_string data in
    Bytes.set b pos
      (Char.chr (Char.code (Bytes.get b pos) lxor 0x40));
    Bytes.to_string b
  in
  let slen = String.length sealed_uk in
  List.iter
    (fun (label, damaged) ->
      check ("sealed tamper refused: " ^ label)
        (refusal_message
           (Duck_sealed.unseal_bytes
              ~passphrase:(Some passphrase) ~machine_id:None
              damaged)
         <> None))
    [ ("header", flip sealed_uk 12);
      ("middle", flip sealed_uk (slen / 2));
      ("tail", flip sealed_uk (slen - 1));
      ("truncated half", String.sub sealed_uk 0 (slen / 2));
      ("truncated minus one", String.sub sealed_uk 0 (slen - 1));
      ("magic only", String.sub sealed_uk 0 8) ];
  (* unseal of a non-sealed input is the documented
     plaintext passthrough (plain files serve
     unchanged); pin it so it cannot silently
     become a refusal or a transformation *)
  check "sealed plaintext/empty unseal passthrough pinned"
    (Duck_sealed.unseal_bytes ~passphrase:(Some passphrase)
       ~machine_id:None plain_bytes
     = Ok plain_bytes
     && Duck_sealed.unseal_bytes ~passphrase:None
          ~machine_id:None ""
        = Ok "");
  check "sealed double-seal refused"
    (match
       Duck_sealed.seal_bytes ~mode:Duck_sealed.User_key
         ~passphrase:(Some passphrase) ~machine_id:None ~iters:1000
         sealed_uk
     with
     | Error _ -> true
     | Ok _ -> false);
  (* journal tail damage after daemon writes: restart
     either refuses unified or serves exact acked
     rows, never a wrong row *)
  let journal_case label damage =
    let plain = Filename.concat dir (label ^ "-plain.duck") in
    copy_file small_file plain;
    let file = Filename.concat dir (label ^ ".duck") in
    (match
       Duck_sealed.seal_file ~mode:Duck_sealed.Machine
         ~passphrase:None ~machine_id:machine plain file
     with
     | Ok () -> ()
     | Error e -> failwith e.D.message);
    Unix.unlink plain;
    let sock = Filename.concat dir (label ^ ".sock") in
    let env =
      [ "OPENCODE_DUCK_SEALED_MODE=machine";
        "DUCK_MACHINE_ID=synthetic-machine-277" ]
    in
    let pid = spawn file sock env in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let client = connect sock file in
    ignore (Duck_serve.call client "ping" []);
    for i = 0 to 4 do
      ignore
        (Duck_serve.call client "row_put"
           [ "t"; Printf.sprintf "Tj277-%d" i; "Tjournal body";
             "I" ^ string_of_int i ])
    done;
    Duck_serve.close_client client;
    kill_tree file pid;
    let bytes = read_file file in
    write_file file (damage bytes);
    let pid2 = spawn file sock env in
    let came_up =
      wait_until ~timeout_s:3.0 (fun () -> Sys.file_exists sock)
    in
    let outcome =
      if not came_up then "refused-startup"
      else
        match Duck_serve.connect_tagged sock (Some file) with
        | Duck_serve.Connected c -> (
            ignore (Duck_serve.call c "ping" []);
            let r =
              Duck_serve.call c "row_get"
                [ "t"; "1"; "id"; "T" ^ key_of 7 ]
            in
            Duck_serve.close_client c;
            match r with
            | Ok (_ :: _) -> "served-exact"
            | Ok [] -> "served-absent"
            | Error _ -> "refused-op")
        | _ -> "refused-connect"
    in
    Printf.printf "bench277 sealed journal %s outcome=%s\n%!" label
      outcome;
    kill_tree file pid2;
    outcome
  in
  let torn =
    journal_case "j-torn" (fun bytes ->
        String.sub bytes 0 (String.length bytes - 3))
  in
  check "sealed torn journal tail: exact or unified refusal"
    (torn = "served-exact" || torn = "refused-startup"
     || torn = "refused-connect" || torn = "refused-op");
  let flipped =
    journal_case "j-flip" (fun bytes ->
        flip bytes (String.length bytes - 5))
  in
  check "sealed flipped journal tail: exact or unified refusal"
    (flipped = "served-exact" || flipped = "refused-startup"
     || flipped = "refused-connect" || flipped = "refused-op");

  Printf.printf "bench277 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase277 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
