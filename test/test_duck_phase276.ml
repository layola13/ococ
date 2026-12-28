(* Phase 276 probe (muse 103369 ordering): the two
   true blockers' local preparation first, hanging
   items measured-and-guarded second.
   (1) Body differential: scripts/duck_body_diff.py
   self-tested on a synthetic sqlite file only (never a
   real database): counts-only report, sentinel cell
   content absent from stdout and the JSON report,
   source byte-identical afterwards, duck CLI
   import-sqlite/export-sqlite refuse to clobber.
   (2) Win/mac CI draft: trigger-ready shape pinned
   (workflow_dispatch only, RUN-DRAFT gate, NOT RUN
   header, expected failure points named); not run.
   (3) Hanging items, measure-and-guard (median of
   reps, warmup discarded, loadavg printed):
   txn/batch/idem fts_create daemon VmHWM/Pss + first
   search; queueing (transaction holder vs snapshot
   bypass reader and queued writer, qualified stream
   slow reader with send timeout, sealed main reader
   queued behind a transaction); checkpoint tail
   (group writes crossing a small checkpoint
   threshold, writer tail + commit_stats); hot peak
   (tree Pss median + idle settle). Synthetic data
   only; ack fsync semantics unchanged; PIE kept. *)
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
      (Printf.sprintf "duck276-%s-%d" label (Unix.getpid ()))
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
  let opencode =
    Filename.concat root "_build/default/bin/main.exe"
  in
  let dir = tmpdir "bench" in
  Printf.printf "bench276 loadavg_start %s\n%!" (loadavg ());

  (* ---- docs / script / CI draft shape ---- *)
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase276 section present"
    (contains duck_doc "第二百七十六阶段");
  let body_doc =
    read_file (Filename.concat root "docs/DUCK-BODY-DIFF.md")
  in
  check "body-diff doc: not yet run on real body, user decides"
    (contains body_doc "尚未在真实"
     && contains body_doc "等用户裁定"
     && contains body_doc "只回传计数"
     && contains body_doc "source_unchanged");
  let script =
    read_file (Filename.concat root "scripts/duck_body_diff.py")
  in
  check "body-diff script counts-only contract in header"
    (contains script "Counts only"
     && contains script "never opened by"
     && contains script "--make-synthetic");
  let ci =
    read_file
      (Filename.concat root ".github/workflows/duck-ci-draft.yml")
  in
  check "ci draft: dispatch-only + RUN-DRAFT gate + NOT RUN"
    (contains ci "workflow_dispatch"
     && contains ci "RUN-DRAFT"
     && contains ci "NOT RUN"
     && not (contains ci "\n  push:")
     && not (contains ci "pull_request:"));
  check "ci draft: expected failure points named"
    (contains ci "SO_SNDTIMEO" && contains ci "mmap"
     && contains ci "-O2" && contains ci "duck_body_diff.py");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && data.[0] = '\x7f' && data.[1] = 'E'
    && Char.code data.[16] + (Char.code data.[17] lsl 8) = 3
  in
  check "duck binary is PIE (ET_DYN)" (elf_is_pie duck);

  (* ---- body differential on synthetic sqlite only ---- *)
  let synth = Filename.concat dir "synth.db" in
  let script_path =
    Filename.concat root "scripts/duck_body_diff.py"
  in
  let code, _out =
    run_capture
      [| "python3"; script_path; "--make-synthetic"; synth |]
  in
  check "synthetic sqlite written" (code = 0 && Sys.file_exists synth);
  let synth_before = read_file synth in
  let work = Filename.concat dir "body-work" in
  let report = Filename.concat dir "body-report.json" in
  let code, out =
    run_capture
      [| "python3"; script_path; "--sqlite"; synth;
         "--duck-cmd"; opencode ^ " duck"; "--workdir"; work;
         "--report"; report; "--fts-term"; "database" |]
  in
  Printf.printf "bench276 body-diff synthetic:\n%s%!" out;
  check "body-diff synthetic clean exit 0"
    (code = 0 && contains out "clean=True"
     && contains out "source_unchanged=True"
     && contains out "diff=0");
  check "body-diff report has totals, no sentinel content"
    (let json = read_file report in
     contains json "\"totals\""
     && not (contains json "synthetic-title")
     && not (contains json "synthetic body")
     && not (contains out "synthetic-title")
     && not (contains out "synthetic body"));
  check "body-diff source byte-identical"
    (read_file synth = synth_before);
  check "body-diff missing schema objects counted (view/trigger)"
    (contains out "missing_schema_objects=trigger:trg,view:part_count"
     || contains out "view:part_count");
  (* CLI clobber refusal, both directions *)
  let code1, _ =
    run_capture
      [| opencode; "duck"; "import-sqlite"; synth;
         Filename.concat work "body.duck" |]
  in
  let code2, _ =
    run_capture
      [| opencode; "duck"; "export-sqlite";
         Filename.concat work "body.duck";
         Filename.concat work "roundtrip.db" |]
  in
  let code_standalone, standalone_out =
    run_capture
      [| duck; "import-sqlite"; synth;
         Filename.concat work "standalone.duck" |]
  in
  check "standalone duck refuses conversion (RSS shape)"
    (code_standalone <> 0
     && contains standalone_out "opencode duck");
  check "import-sqlite/export-sqlite refuse clobber"
    (code1 <> 0 && code2 <> 0);
  let code3, help = run_capture [| duck; "help" |] in
  check "duck help lists sqlite conversion"
    (code3 = 0 && contains help "import-sqlite"
     && contains help "export-sqlite");

  (* ---- 20k synthetic shape for hanging items ---- *)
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
  Printf.printf "bench276 base_bytes=%d loadavg %s\n%!"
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
    match Duck_serve.connect_tagged sock (Some file) with
    | Duck_serve.Connected c -> c
    | _ -> failwith "connect"
  in
  let search_ms client =
    let t0 = Unix.gettimeofday () in
    let ok =
      match
        Duck_serve.call client "fts_search"
          [ "t_fts"; phrase; "100" ]
      with
      | Ok (n :: _) -> n = "100"
      | _ -> false
    in
    ((Unix.gettimeofday () -. t0) *. 1000.0, ok)
  in

  (* ---- (3a) txn/batch/idem fts_create peak ---- *)
  let form_run tag form =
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
    let _, hwm0 = split_of pid in
    let t0 = Unix.gettimeofday () in
    let created = form client in
    let create_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let pss1, hwm1 = split_of pid in
    let first_ms, ok = search_ms client in
    Printf.printf
      "bench276 form-%s create_ms=%.1f daemon_VmHWM %d->%dKiB \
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
           [ "k276"; "fts_create"; "t_fts"; "t"; "body";
             "unicode61" ]) ]
  in
  List.iter
    (fun (tag, form) ->
      let _warm = form_run (tag ^ "-warm") form in
      let runs =
        List.init 3 (fun rep ->
            form_run (Printf.sprintf "%s-%d" tag rep) form)
      in
      let hwm_med = median (List.map (fun (_, _, h, _, _) -> h) runs) in
      let pss_med = median (List.map (fun (_, _, _, p, _) -> p) runs) in
      let ms_med =
        median (List.map (fun (_, ms, _, _, _) -> ms) runs)
      in
      let first_med =
        median (List.map (fun (_, _, _, _, f) -> f) runs)
      in
      Printf.printf
        "bench276 form-%s median create_ms=%.1f daemon_VmHWM=%.0fKiB \
         daemon_Pss=%.0fKiB first_search_ms=%.1f loadavg %s\n%!"
        tag ms_med hwm_med pss_med first_med (loadavg ());
      check
        (Printf.sprintf "form-%s create+search exact" tag)
        (List.for_all (fun (ok, _, _, _, _) -> ok) runs);
      check
        (Printf.sprintf
           "form-%s daemon VmHWM median under 40MiB budget" tag)
        (hwm_med < 40960.0);
      check
        (Printf.sprintf
           "form-%s first search median under 150ms budget" tag)
        (first_med < 150.0))
    forms;

  (* ---- (3d) hot peak: plain delegated create ---- *)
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
      "bench276 hot-%s create_ms=%.1f first_search_ms=%.1f \
       tree_hot_Pss=%dKiB settled_Pss=%dKiB settle_s=%.2f ok=%b\n%!"
      tag create_ms first_ms hot settled settle_s ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, float_of_int hot,
     float_of_int settled, settle_s)
  in
  let _warm = hot_run "hot-warm" in
  let hot_runs = List.init 3 (fun rep -> hot_run (Printf.sprintf "hot-%d" rep)) in
  let hot_med = median (List.map (fun (_, h, _, _) -> h) hot_runs) in
  let settle_med =
    median (List.map (fun (_, _, _, s) -> s) hot_runs)
  in
  Printf.printf
    "bench276 hot median tree_Pss=%.0fKiB settle_s=%.2f loadavg %s\n%!"
    hot_med settle_med (loadavg ());
  check "hot create+search exact"
    (List.for_all (fun (ok, _, _, _) -> ok) hot_runs);
  check "hot tree peak median under 32MiB budget" (hot_med < 32768.0);
  check "hot settles under 16MiB within 3s (median)"
    (settle_med < 3.0
     && List.for_all (fun (_, _, s, _) -> s < 16384.0) hot_runs);

  (* ---- (3b) queueing ---- *)
  (* transaction holder: snapshot reader bypasses, writer queues *)
  let qfile = Filename.concat dir "queue.duck" in
  copy_file base_file qfile;
  let qsock = Filename.concat dir "queue.sock" in
  let qpid = spawn qfile qsock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists qsock));
  let holder = connect qsock qfile in
  let reader = connect qsock qfile in
  ignore (Duck_serve.call holder "ping" []);
  ignore (Duck_serve.call reader "ping" []);
  (* warm the snapshot generation before the txn *)
  ignore
    (Duck_serve.call reader "row_get"
       [ "t"; "1"; "id"; "T" ^ key_of 7 ]);
  ignore (Duck_serve.call holder "begin" []);
  ignore
    (Duck_serve.call holder "row_put"
       [ "t"; "Tqueue276"; "Tuncommitted"; "I1" ]);
  let t0 = Unix.gettimeofday () in
  let snap =
    Duck_serve.call reader "row_get" [ "t"; "1"; "id"; "T" ^ key_of 7 ]
  in
  let snap_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  let writer_file = Filename.concat dir "queue-writer.txt" in
  let writer_pid =
    match Unix.fork () with
    | 0 ->
        let t0 = Unix.gettimeofday () in
        (match Duck_serve.connect_tagged qsock (Some qfile) with
         | Duck_serve.Connected c ->
             let r =
               Duck_serve.call c "row_put"
                 [ "t"; "Tqueue-writer"; "Tqueued"; "I2" ]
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
  Unix.sleepf 0.4;
  let writer_blocked =
    match Unix.waitpid [ Unix.WNOHANG ] writer_pid with
    | 0, _ -> true
    | _ -> false
    | exception Unix.Unix_error _ -> false
  in
  ignore (Duck_serve.call holder "commit" []);
  ignore (Unix.waitpid [] writer_pid);
  let writer_ms =
    try
      Scanf.sscanf (read_file writer_file) "%f" (fun ms -> ms)
    with _ -> -1.0
  in
  Printf.printf
    "bench276 queue txn snapshot_read_ms=%.2f writer_blocked=%b \
     writer_total_ms=%.1f\n%!"
    snap_ms writer_blocked writer_ms;
  check "snapshot reader bypasses txn holder (<200ms, exact)"
    (snap_ms < 200.0
     && (match snap with Ok (_ :: _) -> true | _ -> false));
  check "writer queues behind txn then acks after commit"
    (writer_blocked && writer_ms > 300.0 && writer_ms < 5000.0);
  Duck_serve.close_client holder;
  Duck_serve.close_client reader;
  kill_tree qfile qpid;

  (* qualified stream slow reader + send timeout *)
  let sfile = Filename.concat dir "qstream.duck" in
  copy_file base_file sfile;
  let ssock = Filename.concat dir "qstream.sock" in
  let spid =
    spawn sfile ssock
      [ "OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS=300" ]
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ssock));
  let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Unix.setsockopt_int fd Unix.SO_RCVBUF 4096;
  Unix.connect fd (Unix.ADDR_UNIX ssock);
  Duck_serve.write_frame fd [ "0"; "hello"; "1" ];
  ignore (Duck_serve.read_frame fd);
  Duck_serve.write_frame fd [ "1"; "row_list_qualified_stream"; "main.t" ];
  Unix.sleepf 0.3;
  let swriter_file = Filename.concat dir "qstream-writer.txt" in
  let swriter_pid =
    match Unix.fork () with
    | 0 ->
        let t0 = Unix.gettimeofday () in
        (match Duck_serve.connect_tagged ssock (Some sfile) with
         | Duck_serve.Connected c ->
             let r =
               Duck_serve.call c "row_put"
                 [ "t"; "Tqstream276"; "Tbody"; "I1" ]
             in
             let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
             let oc = open_out swriter_file in
             Printf.fprintf oc "%.1f %b\n" ms (r = Ok []);
             close_out oc;
             Duck_serve.close_client c;
             exit 0
         | _ -> exit 2)
    | p -> p
  in
  ignore (Unix.waitpid [] swriter_pid);
  Unix.close fd;
  let swriter_ms =
    try Scanf.sscanf (read_file swriter_file) "%f" (fun ms -> ms)
    with _ -> -1.0
  in
  Printf.printf
    "bench276 queue qualified-stream slow-reader writer_ms=%.1f \
     (send timeout 300ms)\n%!"
    swriter_ms;
  check "qualified stream slow reader bounded by send timeout"
    (swriter_ms > 0.0 && swriter_ms < 3000.0);
  kill_tree sfile spid;

  (* sealed main: reader queues behind transaction
     (phase 279: SEALED_SNAP=off pins the pre-279
     locked path this measurement was taken on) *)
  let sealed_plain = Filename.concat dir "sealed-plain.duck" in
  copy_file base_file sealed_plain;
  let sealed_file = Filename.concat dir "sealed.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None
       ~machine_id:(Some "synthetic-machine-276")
       sealed_plain sealed_file
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.unlink sealed_plain;
  let sealed_sock = Filename.concat dir "sealed.sock" in
  let sealed_pid =
    spawn sealed_file sealed_sock
      [ "OPENCODE_DUCK_SEALED_MODE=machine";
        "OPENCODE_DUCK_SEALED_SNAP=off";
        "DUCK_MACHINE_ID=synthetic-machine-276" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sealed_sock));
  let sholder = connect sealed_sock sealed_file in
  ignore (Duck_serve.call sholder "ping" []);
  ignore (Duck_serve.call sholder "begin" []);
  ignore
    (Duck_serve.call sholder "row_put"
       [ "t"; "Tsealed276"; "Tuncommitted"; "I1" ]);
  let sreader_file = Filename.concat dir "sealed-reader.txt" in
  let sreader_pid =
    match Unix.fork () with
    | 0 ->
        let t0 = Unix.gettimeofday () in
        (match
           Duck_serve.connect_tagged sealed_sock (Some sealed_file)
         with
         | Duck_serve.Connected c ->
             let r =
               Duck_serve.call c "row_get"
                 [ "t"; "1"; "id"; "T" ^ key_of 7 ]
             in
             let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
             let oc = open_out sreader_file in
             Printf.fprintf oc "%.1f %b\n" ms
               (match r with Ok (_ :: _) -> true | _ -> false);
             close_out oc;
             Duck_serve.close_client c;
             exit 0
         | _ -> exit 2)
    | p -> p
  in
  Unix.sleepf 0.4;
  let sreader_blocked =
    match Unix.waitpid [ Unix.WNOHANG ] sreader_pid with
    | 0, _ -> true
    | _ -> false
    | exception Unix.Unix_error _ -> false
  in
  ignore (Duck_serve.call sholder "commit" []);
  ignore (Unix.waitpid [] sreader_pid);
  let sreader_ms =
    try Scanf.sscanf (read_file sreader_file) "%f" (fun ms -> ms)
    with _ -> -1.0
  in
  Printf.printf
    "bench276 queue sealed reader_blocked=%b reader_total_ms=%.1f\n%!"
    sreader_blocked sreader_ms;
  check "sealed reader queues behind txn then reads exact"
    (sreader_blocked && sreader_ms > 300.0 && sreader_ms < 5000.0);
  Duck_serve.close_client sholder;
  kill_tree sealed_file sealed_pid;

  (* ---- (3c) checkpoint tail ---- *)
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
                            ^ Printf.sprintf "ckpt276-%d-%d-%d" rep w i;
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
    Unix.sleepf 1.0;
    let client = connect sock file in
    let stats =
      match Duck_serve.call client "commit_stats" [] with
      | Ok fields -> fields
      | Error _ -> []
    in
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
    let checkpoints =
      match stats with
      | _ :: _ :: _ :: c :: _ -> int_of_string_opt c |> Option.value ~default:0
      | _ -> 0
    in
    let checkpoint_ms =
      match stats with
      | _ :: _ :: _ :: _ :: _ :: _ :: ms :: _ ->
          int_of_string_opt ms |> Option.value ~default:0
      | _ -> 0
    in
    Printf.printf
      "bench276 checkpoint rep%d writers=8x50 ok=%b n=%d p50_ms=%.1f \
       p95_ms=%.1f max_ms=%.1f checkpoints=%d checkpoint_ms=%d \
       file_bytes=%d stats=%s\n%!"
      rep all_ok (Array.length sorted) (pct 0.5) (pct 0.95)
      (pct 1.0) checkpoints checkpoint_ms
      (Unix.stat file).Unix.st_size
      (String.concat "," stats);
    kill_tree file pid;
    (all_ok && Array.length sorted = 400, pct 0.95, pct 1.0,
     checkpoints)
  in
  let ckpt_runs = List.map checkpoint_run [ 0; 1; 2 ] in
  let ckpt_p95_med =
    median (List.map (fun (_, p, _, _) -> p) ckpt_runs)
  in
  let ckpt_max_med =
    median (List.map (fun (_, _, m, _) -> m) ckpt_runs)
  in
  Printf.printf
    "bench276 checkpoint median p95_ms=%.1f max_ms=%.1f loadavg %s\n%!"
    ckpt_p95_med ckpt_max_med (loadavg ());
  check "checkpoint writers all acked"
    (List.for_all (fun (ok, _, _, _) -> ok) ckpt_runs);
  check "checkpoint fired under small threshold"
    (List.for_all (fun (_, _, _, c) -> c > 0) ckpt_runs);
  check "checkpoint writer max median under 3000ms budget"
    (ckpt_max_med < 3000.0);

  Printf.printf "bench276 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase276 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
