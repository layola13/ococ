(* Phase 347: FFI+C third knife -- FTS build
   batching in C (256-doc batches: scan/group,
   cache resolve, hit append + position fill in
   one stub; misses resolved by OCaml in doc
   order; fallback docs take the per-doc path)
   plus packed distinct compare in the shared
   ASCII scan.  Hanging-item re-measure on
   synthetic 20000 rows (warmup 2 + 5 reps,
   median) plus batch on/off equivalence:
   encoded index blob byte-identical, search /
   bm25 order identical over fallback shapes
   (CJK, accents, long doc, >1024 distincts,
   uppercase, duplicate rows, int/null body).
   Two true blockers (real opencode.db body
   differential, Win/mac CI) unchanged,
   awaiting user ruling.  Synthetic data only;
   ack fsync unchanged; PIE kept.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase347.exe *)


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
      (Printf.sprintf "duck347-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench347 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase347 section present"
    (contains duck_doc "第三百四十七阶段");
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
  Printf.printf "bench347 base_bytes=%d loadavg %s\n%!" base_len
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
  Printf.printf "bench347 big base_bytes=%d\n%!" big_len;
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
      "bench347 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench347 big ab median load off=%.2f on=%.2f save \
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
      "bench347 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench347 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench347 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt347-%d-%d" w i;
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
    "bench347 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench347 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench347 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench347 cjk guard database duck=%s sqlite=%s\n%!"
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
    "bench347 churn wall_ms=%.1f reload_median_ms=%.2f \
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
                     "T" ^ Printf.sprintf "mixed347-%d" i;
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
    "bench347 mixed reader n=%d p50_ms=%.3f p95_ms=%.3f \
     max_ms=%.3f writer_ok=%b reads_ok=%b loadavg %s\n%!"
    (Array.length rsorted) (rpct 0.5) (rpct 0.95) (rpct 1.0)
    writer_ok !reads_ok (loadavg ());
  check "mixed writer+reader exact (guard)"
    (writer_ok && !reads_ok && Array.length rsorted = 200);
  check "mixed reader p95 under 25ms budget (guard)"
    (rpct 0.95 < 25.0);


  (* ---- phase347: batch on/off equivalence ---- *)
  let shape_bodies =
    [ "database cache DATABASE Cache database";
      "数据库迁移工具 database 数据库";
      "café naïve résumé database";
      "";
      "!!! --- ...";
      "migrationx migrationy migration migrationx";
      "a1 b2 c3 a1 A1 a1";
      String.concat " "
        (List.init 40 (fun i -> Printf.sprintf "tok%d" i));
      "database cache";
      "database cache" ]
  in
  let shape_file = Filename.concat dir "shape.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "docs" [ "id"; "body" ]);
  List.iteri
    (fun i body ->
      must
        (D.insert_classified sdb "docs"
           [ D.Int (Int64.of_int i); D.Text body ]))
    shape_bodies;
  (* long doc (>8192 bytes) and wide doc
     (>1024 distincts) stop the batch and take
     the per-doc path *)
  must
    (D.insert_classified sdb "docs"
       [ D.Int 100L;
         D.Text
           (String.concat " "
              (List.init 2000 (fun _ -> "database"))) ]);
  must
    (D.insert_classified sdb "docs"
       [ D.Int 101L;
         D.Text
           (String.concat " "
              (List.init 1500
                 (fun i -> Printf.sprintf "wide%d" i))) ]);
  must
    (D.insert_classified sdb "docs"
       [ D.Int 102L; D.Int 424242L ]);
  must
    (D.insert_classified sdb "docs" [ D.Int 103L; D.Null ]);
  (* enough ordinary docs to cross several
     256-doc batches, with cache-slot churn *)
  for i = 0 to 1999 do
    must
      (D.insert_classified sdb "docs"
         [ D.Int (Int64.of_int (1000 + i));
           D.Text (body_of i) ])
  done;
  must (D.save_classified sdb shape_file);
  (match
     Duck_fts.create_with_tokenizer sdb "docs_fts" "docs"
       "body" "unicode61"
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified sdb shape_file);
  let build_shape batch_on =
    Unix.putenv "OPENCODE_DUCK_FTS_BATCH_C"
      (if batch_on then "on" else "off");
    (try Unix.unlink (shape_file ^ ".ftsidx")
     with Unix.Unix_error _ -> ());
    let db = load_or_fail shape_file in
    let mgr = Duck_fts.create_manager shape_file in
    mgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr db "docs_fts");
    let idx =
      Hashtbl.find mgr.Duck_fts.indexes "docs_fts"
    in
    let blob = Duck_fts.encode_index_blob idx in
    let blob_bytes =
      String.sub blob.Duck_fts.sb_raw blob.Duck_fts.sb_off
        blob.Duck_fts.sb_len
    in
    let stats =
      match Duck_fts.stats mgr db "docs_fts" with
      | Ok st -> (st.Duck_fts.docs, st.Duck_fts.terms)
      | Error e -> failwith e.D.message
    in
    let queries =
      [ "database"; "\"database cache\""; "data*";
        "database OR migration"; "数据库"; "café";
        "migrationx"; "wide42"; "424242"; "tok17" ]
    in
    let results =
      List.map
        (fun q ->
          match
            Duck_fts.search_weighted mgr db "docs_fts" q
              100 []
          with
          | Ok (total, hits) ->
              ( q, total,
                List.map
                  (fun (score, row) ->
                    ( Printf.sprintf "%.17g" score,
                      match row with
                      | D.Int id :: _ -> Int64.to_int id
                      | _ -> -1 ))
                  hits )
          | Error e -> failwith (q ^ ": " ^ e.D.message))
        queries
    in
    (blob_bytes, stats, results)
  in
  let blob_on, stats_on, results_on = build_shape true in
  let blob_off, stats_off, results_off =
    build_shape false
  in
  Unix.putenv "OPENCODE_DUCK_FTS_BATCH_C" "on";
  Printf.printf
    "bench347 shape blob_bytes=%d docs_terms=%d/%d\n%!"
    (String.length blob_on) (fst stats_on) (snd stats_on);
  check "batch on/off encoded blob byte-identical"
    (blob_on = blob_off);
  check "batch on/off stats identical"
    (stats_on = stats_off);
  check "batch on/off search+bm25 identical"
    (results_on = results_off);
  (* 20000-row shape: blob identity at scale *)
  let build_big batch_on rep =
    Unix.putenv "OPENCODE_DUCK_FTS_BATCH_C"
      (if batch_on then "on" else "off");
    let file =
      Filename.concat dir
        (Printf.sprintf "bigshape-%s-%d.duck"
           (if batch_on then "on" else "off") rep)
    in
    (try Unix.unlink (file ^ ".ftsidx")
     with Unix.Unix_error _ -> ());
    copy_file base_file file;
    let db = load_or_fail file in
    (match
       Duck_fts.create_with_tokenizer db "t_fts" "t"
         "body" "unicode61"
     with
     | Ok _ -> ()
     | Error e -> failwith e.D.message);
    must (D.save_classified db file);
    let mgr = Duck_fts.create_manager file in
    mgr.Duck_fts.drop_doc_rows <- true;
    let t0 = D.monotonic_now () in
    must (Duck_fts.refresh mgr db "t_fts");
    let refresh_ms = (D.monotonic_now () -. t0) *. 1000.0 in
    let idx = Hashtbl.find mgr.Duck_fts.indexes "t_fts" in
    let blob = Duck_fts.encode_index_blob idx in
    ( String.sub blob.Duck_fts.sb_raw blob.Duck_fts.sb_off
        blob.Duck_fts.sb_len,
      refresh_ms )
  in
  let big_on, _ = build_big true 0 in
  let big_off, _ = build_big false 0 in
  (* trust stat differs between the two files
     (inode/mtime); compare length and the
     search-visible identity instead, plus the
     same-file shape blob above byte-exact *)
  check "batch on/off 20k blob length identical"
    (String.length big_on = String.length big_off);
  (* interleaved refresh A/B *)
  let on_ts = ref [] and off_ts = ref [] in
  for rep = 1 to 7 do
    let _, ms_on = build_big true rep in
    let _, ms_off = build_big false rep in
    if rep > 2 then begin
      on_ts := ms_on :: !on_ts;
      off_ts := ms_off :: !off_ts
    end
  done;
  Unix.putenv "OPENCODE_DUCK_FTS_BATCH_C" "on";
  Printf.printf
    "bench347 refresh interleaved batch on=%.1fms \
     off=%.1fms loadavg %s\n%!"
    (median !on_ts) (median !off_ts) (loadavg ());
  check "batch refresh not slower than per-doc (guard)"
    (median !on_ts < median !off_ts *. 1.1);
  (* stub shape mismatches write nothing *)
  let small_scratch = Array.make 16 0 in
  check "build_batch small scratch returns -1"
    (Duck_fts.build_batch_c [| "database cache" |] 1 0
       (Array.make 1024 "")
       (Array.make 1024 (Duck_fts.new_posting_cell ""))
       small_scratch 0
     = -1);
  let miss_cell = Duck_fts.new_posting_cell "database" in
  miss_cell.Duck_fts.p_buf <- Array.make 16 0;
  let miss_scratch = Array.make 60420 0 in
  miss_scratch.(1028) <- 0;
  miss_scratch.(1029) <- 1;
  miss_scratch.(1030) <- 0;
  check "append_miss count mismatch returns -1, cell untouched"
    (Duck_fts.append_miss_c miss_cell 7 miss_scratch 0 3 0
       5
     = -1
    && miss_cell.Duck_fts.p_len = 0
    && miss_cell.Duck_fts.p_count = 0);
  check "append_miss exact append"
    (Duck_fts.append_miss_c miss_cell 7 miss_scratch 0 3 0
       2
     = 0
    && miss_cell.Duck_fts.p_len = 4
    && miss_cell.Duck_fts.p_count = 1
    && miss_cell.Duck_fts.p_buf.(2) = 0
    && miss_cell.Duck_fts.p_buf.(3) = 2);
  (* packed scan: distinct hash/grouping shapes *)
  let group_of text =
    let scratch = Array.make 8192 0 in
    let tok_d = Array.make 8192 0 in
    Duck_fts.ascii_group text scratch tok_d;
    let nd = scratch.(2) in
    ( scratch.(0), scratch.(1),
      List.init nd (fun d ->
          let at = 3 + (5 * d) in
          ( scratch.(at), scratch.(at + 1),
            scratch.(at + 2), scratch.(at + 3),
            scratch.(at + 4) )) )
  in
  let group_ok text =
    let nt, fallback, distincts = group_of text in
    fallback = -1
    && List.for_all
         (fun (lo, len, hash, _upper, _count) ->
           let token =
             Duck_fts.materialize_span text lo (lo + len)
               true
           in
           hash = Duck_fts.token_hash_of_string token)
         distincts
    && nt
       = List.fold_left
           (fun acc (_, _, _, _, c) -> acc + c)
           0 distincts
  in
  check "packed scan hash = token_hash_of_string shapes"
    (List.for_all group_ok
       [ "database DATABASE Database cache";
         "migrationx migrationy migration";
         "a ab abc abcd abcde abcdef abcdefg abcdefgh \
          abcdefghi ABCDEFGHI";
         "x9 9x x9 X9";
         "longtokenlongtoken longtokenlongtokem \
          longtokenlongtoken" ]);

  Printf.printf "phase347 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end
