(* Phase 348: FFI+C fourth knife -- row_list
   measure/encode batching in C (512-row batches,
   bounded 256KiB reusable buffer, exact OCaml
   fallback, OPENCODE_DUCK_ROWLIST_C=off rollback)
   plus encode_frame fields in C.  Profile first:
   warm row_list measure ~2.1ms + encode ~6.9ms was
   the largest warm CPU block left (checkpoint
   snapshot ~4.0ms total, keyed lookup ~5.9us
   internal under IPC).  Hanging-item re-measure on
   synthetic 20000 rows plus C on/off equivalence
   over shape rows (null/int extremes/huge cell/
   binary text) and interleaved row_list A/B.
   Two true blockers (real opencode.db body
   differential, Win/mac CI) unchanged, awaiting
   user ruling.  Synthetic data only; ack fsync
   unchanged; PIE kept.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase349.exe *)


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
      (Printf.sprintf "duck349-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench349 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase349 section present"
    (contains duck_doc "第三百四十九阶段");
  check "docs phase275 three-tier list present"
    (contains duck_doc "Linux 剩余项收尾清单");
  check "docs two true blockers still listed"
    (contains duck_doc "真实 opencode.db 本体差分"
     && contains duck_doc "Win/mac CI");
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
  Printf.printf "bench349 base_bytes=%d loadavg %s\n%!" base_len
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
  Printf.printf "bench349 big base_bytes=%d\n%!" big_len;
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
      "bench349 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench349 big ab median load off=%.2f on=%.2f save \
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
      "bench349 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench349 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench349 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
    (String.trim rout) rcode create_med;
  check "sqlite rebuild oracle ran (guard)" (rcode = 0);
  check "fts_create delegate median under 500ms sanity (guard)"
    (create_med < 500.0);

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
                          "T" ^ Printf.sprintf "ckpt349-%d-%d" w i;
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
    "bench349 checkpoint guard ok=%b n=%d p50_ms=%.1f \
     p95_ms=%.1f max_ms=%.1f checkpoints=%d file_bytes=%d \
     reload_ms=%.1f stats=%s loadavg %s\n%!"
    writers_ok (Array.length sorted) (pct 0.5) (pct 0.95)
    (pct 1.0) (checkpoints_of ckpt_stats) ckpt_bytes reload_ms
    (String.concat "," ckpt_stats) (loadavg ());
  kill_tree ckpt_file ckpt_pid;
  check "checkpoint guard writers acked+reload"
    (writers_ok && Array.length sorted = 400 && reload_ok);
  check "checkpoint guard fired" (checkpoints_of ckpt_stats > 0);
  check "checkpoint reload under 120ms budget (guard)"
    (reload_ms < 120.0);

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
  Printf.printf "bench349 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench349 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench349 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  (* ---- guard: churn + reload ---- *)
  let churn_file = Filename.concat dir "churn.duck" in
  copy_file base_file churn_file;
  let cdb2 = load_or_fail churn_file in
  let churn_t0 = Unix.gettimeofday () in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must
        (D.insert_classified cdb2 "t"
           [ D.Text (Printf.sprintf "y%08d" i);
             D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified cdb2 churn_file);
    for i = 0 to 1999 do
      match
        D.delete_by_key_classified cdb2 "t" "id"
          (D.Text (Printf.sprintf "y%08d" i))
      with
      | Ok _ -> ()
      | Error e -> failwith e.D.message
    done;
    must (D.save_classified cdb2 churn_file)
  done;
  let churn_wall_ms =
    (Unix.gettimeofday () -. churn_t0) *. 1000.0
  in
  check "churn rows restored (guard)"
    (D.table_row_count cdb2 "t" = n_rows);
  let reload_run () =
    let t0 = Unix.gettimeofday () in
    let db_re = load_or_fail churn_file in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    if D.table_row_count db_re "t" <> n_rows then
      failwith "churn reload count";
    ms
  in
  ignore (reload_run ());
  ignore (reload_run ());
  let reloads = List.init 5 (fun _ -> reload_run ()) in
  let reload_med = median reloads in
  Printf.printf
    "bench349 churn wall_ms=%.1f reload_median_ms=%.2f \
     reloads=%s loadavg %s\n%!"
    churn_wall_ms reload_med
    (String.concat ","
       (List.map (Printf.sprintf "%.2f") reloads))
    (loadavg ());
  check "churn reload median under 120ms budget (guard)"
    (reload_med < 120.0);

  (* ---- guard: mixed read p95 under one writer ---- *)
  let mixed_file = Filename.concat dir "mixed.duck" in
  copy_file base_file mixed_file;
  let mixed_sock = Filename.concat dir "mixed.sock" in
  let mixed_pid = spawn mixed_file mixed_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists mixed_sock));
  let mixed_client = connect mixed_sock mixed_file in
  ignore (Duck_serve.call mixed_client "ping" []);
  let writer_pid =
    match Unix.fork () with
    | 0 -> (
        match
          Duck_serve.connect_tagged mixed_sock (Some mixed_file)
        with
        | Duck_serve.Connected c ->
            let ok = ref true in
            for i = 0 to 99 do
              (match
                 Duck_serve.call c "row_put"
                   [ "t";
                     "T" ^ Printf.sprintf "mixed349-%d" i;
                     "T" ^ String.make 1000 'm';
                     "I" ^ string_of_int i ]
               with
               | Ok _ -> ()
               | Error _ -> ok := false);
              Unix.sleepf 0.002
            done;
            Duck_serve.close_client c;
            exit (if !ok then 0 else 1)
        | _ -> exit 2)
    | p -> p
  in
  let read_lats = ref [] in
  let reads_ok = ref true in
  for i = 0 to 199 do
    let t0 = Unix.gettimeofday () in
    (match
       Duck_serve.call mixed_client "row_get"
         [ "t"; "1"; "id"; "T" ^ key_of ((i * 37) mod n_rows) ]
     with
     | Ok _ -> ()
     | Error _ -> reads_ok := false);
    read_lats :=
      (Unix.gettimeofday () -. t0) *. 1000.0 :: !read_lats
  done;
  let writer_ok =
    match Unix.waitpid [] writer_pid with
    | _, Unix.WEXITED 0 -> true
    | _ -> false
  in
  Duck_serve.close_client mixed_client;
  kill_tree mixed_file mixed_pid;
  let rsorted = Array.of_list (List.sort compare !read_lats) in
  let rpct q =
    rsorted.(
      min (Array.length rsorted - 1)
        (int_of_float (q *. float_of_int (Array.length rsorted))))
  in
  Printf.printf
    "bench349 mixed reader n=%d p50_ms=%.3f p95_ms=%.3f \
     max_ms=%.3f writer_ok=%b reads_ok=%b loadavg %s\n%!"
    (Array.length rsorted) (rpct 0.5) (rpct 0.95) (rpct 1.0)
    writer_ok !reads_ok (loadavg ());
  check "mixed writer+reader exact (guard)"
    (writer_ok && !reads_ok && Array.length rsorted = 200);
  check "mixed reader p95 under 25ms budget (guard)"
    (rpct 0.95 < 25.0);


  (* ---- phase349: segdecode C on/off equivalence ---- *)
  let shape_file = Filename.concat dir "shape.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "sh" [ "a"; "b"; "c" ]);
  let shape_rows =
    [ [ D.Null; D.Int 0L; D.Text "" ];
      [ D.Int Int64.max_int; D.Int Int64.min_int;
        D.Text "数据库 café" ];
      [ D.Int (-1L); D.Text (String.make 300000 'x'); D.Null ];
      [ D.Int 127L; D.Int 128L; D.Int (-128L) ];
      [ D.Int (-129L); D.Int 32767L; D.Int 8388607L ];
      [ D.Int 2147483648L; D.Int 1099511627776L;
        D.Int (-1099511627776L) ];
      [ D.Text (String.make 15 'a'); D.Text (String.make 16 'b');
        D.Text (String.make 239 'c') ];
      [ D.Text (String.make 240 'd'); D.Text (String.make 241 'e');
        D.Text (String.make 1000 'f') ];
      [ D.Text "a\000b\255c"; D.Int 1234567890123456789L;
        D.Text "database" ] ]
  in
  List.iter (fun r -> must (D.insert_classified sdb "sh" r)) shape_rows;
  for i = 0 to 1499 do
    must
      (D.insert_classified sdb "sh"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int (i - 750)) ])
  done;
  must (D.save_classified sdb shape_file);
  let fold_all mode file table streaming =
    Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" mode;
    let db = load_or_fail file in
    let fold =
      if streaming then D.fold_rows_streaming_classified
      else D.fold_rows_classified
    in
    match fold db table [] (fun acc row -> row :: acc) with
    | Ok rows -> Ok (List.rev rows)
    | Error e -> Error e.D.message
  in
  let on_collect = fold_all "on" shape_file "sh" false in
  let off_collect = fold_all "off" shape_file "sh" false in
  let on_stream = fold_all "on" shape_file "sh" true in
  let off_stream = fold_all "off" shape_file "sh" true in
  check "segdecode C on/off collecting shape rows identical"
    (on_collect = off_collect
     && (match on_collect with
         | Ok rows -> List.length rows = 1509
         | Error _ -> false));
  check "segdecode C on/off streaming shape rows identical"
    (on_stream = off_stream && on_stream = on_collect);
  (* 20k table equivalence, aggregate exact both arms *)
  let agg mode streaming =
    Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" mode;
    let db = load_or_fail base_file in
    let fold =
      if streaming then D.fold_rows_streaming_classified
      else D.fold_rows_classified
    in
    fold db "t" 0 (fun acc row ->
        List.fold_left
          (fun a c ->
            a
            + (match c with
               | D.Text s -> String.length s
               | D.Int _ -> 1
               | D.Null -> 0))
          acc row)
  in
  check "segdecode 20k aggregate identical on/off/stream"
    (agg "on" false = agg "off" false
     && agg "on" true = agg "off" false
     && agg "on" false = Ok 3948890);

  (* lane64 feed split equivalence (unrolled feed) *)
  let lane_ok =
    let seed = ref 123456789 in
    let next () =
      seed := (!seed * 1103515245 + 12345) land 0x7fffffff;
      Char.chr ((!seed lsr 8) land 0xff)
    in
    List.for_all
      (fun size ->
        let data = String.init size (fun _ -> next ()) in
        List.for_all
          (fun chunk ->
            let lane = D.lane64_stream_create size in
            let pos = ref 0 in
            while !pos < size do
              let take = min chunk (size - !pos) in
              D.lane64_stream_feed lane data !pos take;
              pos := !pos + take
            done;
            D.lane64_stream_finish lane = D.lane64_bytes data)
          [ 1; 3; 8; 13; 32; 100; 16384 ])
      [ 0; 1; 7; 8; 31; 32; 33; 63; 64; 100; 1000; 16384; 20000 ]
  in
  check "lane64 feed splits = whole (unroll equivalence)" lane_ok;

  (* corrupt shapes: bad compact tag with valid checksum,
     and checksum mismatch; message + delivered prefix
     must match on/off exactly *)
  let corrupt_file = Filename.concat dir "corrupt.duck" in
  let cdb3 = D.open_db () in
  must (D.create_table_classified cdb3 "c" [ "id"; "body" ]);
  for i = 0 to 19 do
    must
      (D.insert_classified cdb3 "c"
         [ D.Int (Int64.of_int i);
           D.Text
             (if i = 5 then "ZZMARKERZZ0123456789"
              else Printf.sprintf "body-%02d-abcdefghij" i) ])
  done;
  must (D.save_classified cdb3 corrupt_file);
  let find_sub hay needle =
    let n = String.length hay and m = String.length needle in
    let rec go i =
      if i + m > n then -1
      else if String.sub hay i m = needle then i
      else go (i + 1)
    in
    go 0
  in
  let u32be s i =
    (Char.code s.[i] lsl 24) lor (Char.code s.[i + 1] lsl 16)
    lor (Char.code s.[i + 2] lsl 8) lor Char.code s.[i + 3]
  in
  let mutate_with_checksum src dst mutate =
    let data = Bytes.of_string (read_file src) in
    let marker = find_sub (Bytes.to_string data) "ZZMARKERZZ" in
    mutate data marker;
    (* find the frame containing the marker and rewrite
       its trailer so only the decode is corrupt *)
    let size = Bytes.length data in
    let frame = ref None in
    for off = 0 to size - 12 do
      let len = u32be (Bytes.to_string data) off in
      if
        len > 0 && off + 4 + len + 8 <= size
        && marker >= off + 4 && marker < off + 4 + len
      then frame := Some (off, len)
    done;
    (match !frame with
     | Some (off, len) ->
         let payload = Bytes.sub_string data (off + 4) len in
         Bytes.blit_string (D.lane64_bytes payload) 0 data
           (off + 4 + len) 8
     | None -> failwith "frame not found");
    write_file dst (Bytes.to_string data);
    marker
  in
  let badtag_file = Filename.concat dir "badtag.duck" in
  let marker =
    mutate_with_checksum corrupt_file badtag_file
      (fun data marker ->
        (* body text length 20 -> compact tag 36 before it *)
        if Char.code (Bytes.get data (marker - 1)) <> 36 then
          failwith "marker tag shape";
        Bytes.set data (marker - 1) (Char.chr 10))
  in
  ignore marker;
  let fold_prefix mode file =
    Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" mode;
    let db = load_or_fail file in
    let delivered = ref [] in
    let result =
      D.fold_rows_streaming_classified db "c" ()
        (fun () row -> delivered := row :: !delivered)
    in
    ( List.rev !delivered,
      match result with
      | Ok () -> "ok"
      | Error e -> e.D.message )
  in
  let on_prefix, on_msg = fold_prefix "on" badtag_file in
  let off_prefix, off_msg = fold_prefix "off" badtag_file in
  Printf.printf "bench349 badtag prefix=%d msg=%s\n%!"
    (List.length on_prefix) on_msg;
  check "bad compact tag: prefix+message identical on/off"
    (on_prefix = off_prefix && on_msg = off_msg
     && List.length on_prefix = 5
     && contains on_msg "bad compact cell tag");
  let collect_msg mode file =
    Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" mode;
    let db = load_or_fail file in
    match D.fold_rows_classified db "c" 0 (fun a _ -> a + 1) with
    | Ok n -> "ok " ^ string_of_int n
    | Error e -> e.D.message
  in
  check "bad compact tag collecting message identical on/off"
    (collect_msg "on" badtag_file = collect_msg "off" badtag_file
     && contains (collect_msg "on" badtag_file)
          "bad compact cell tag");
  let badsum_file = Filename.concat dir "badsum.duck" in
  let data = Bytes.of_string (read_file corrupt_file) in
  let mpos = find_sub (Bytes.to_string data) "ZZMARKERZZ" in
  Bytes.set data mpos 'Y';
  write_file badsum_file (Bytes.to_string data);
  let on_p2, on_m2 = fold_prefix "on" badsum_file in
  let off_p2, off_m2 = fold_prefix "off" badsum_file in
  check "checksum mismatch: no prefix, message identical on/off"
    (on_p2 = [] && off_p2 = [] && on_m2 = off_m2
     && contains on_m2 "frame checksum mismatch");

  (* interleaved cold-fold A/B on synthetic 20000 rows:
     fresh load per rep, fold once *)
  let cold_run mode streaming =
    Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" mode;
    let db = load_or_fail base_file in
    let fold =
      if streaming then D.fold_rows_streaming_classified
      else D.fold_rows_classified
    in
    let t0 = Unix.gettimeofday () in
    let r = fold db "t" 0 (fun a _ -> a + 1) in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    (r = Ok n_rows, ms)
  in
  let ab streaming label =
    ignore (cold_run "on" streaming);
    ignore (cold_run "off" streaming);
    let on_times = ref [] and off_times = ref [] in
    let ok = ref true in
    for _ = 1 to 5 do
      let ok1, on_ms = cold_run "on" streaming in
      let ok2, off_ms = cold_run "off" streaming in
      ok := !ok && ok1 && ok2;
      on_times := on_ms :: !on_times;
      off_times := off_ms :: !off_times;
      Printf.printf "bench349 cold %s ab on=%.2fms off=%.2fms\n%!"
        label on_ms off_ms
    done;
    let on_med = median !on_times and off_med = median !off_times in
    Printf.printf
      "bench349 cold %s interleaved C on=%.2fms off=%.2fms \
       loadavg %s\n%!"
      label on_med off_med (loadavg ());
    check
      ("cold fold " ^ label ^ " C not slower than OCaml (guard)")
      (!ok && on_med <= off_med *. 1.05);
    check
      ("cold fold " ^ label ^ " C median under 50ms sanity (guard)")
      (on_med < 50.0)
  in
  ab true "streaming";
  ab false "collecting";
  Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" "on";

  Printf.printf "phase349 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end
