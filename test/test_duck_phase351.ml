(* Phase 351: maintenance / guard round plus muse
   supplement: FFI five-face long-run stress and one
   self-picked sqlite differential face.  Sequential full test_duck
   re-run plus hanging-item re-measure on synthetic
   20000 rows (warmup 2 + 5 reps, median): hot tree
   Pss budget <40MiB, fts_create delegate vs sqlite
   rebuild (WAL+synchronous=FULL; rounds have gone
   both ways, no stable-superiority claim),
   checkpoint 8x50 tail + checkpoints + reload,
   CJK-containing-leaf superset (intended design),
   big base load full-region hash A/B.  Docs
   phase275 three-tier list checked against this
   round; two true blockers (real opencode.db body
   differential, Win/mac CI) unchanged, awaiting
   user ruling -- not executed, not triggered.
   Synthetic data only; ack fsync unchanged; PIE.
   Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase351.exe *)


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
      (Printf.sprintf "duck351-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench351 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase350 section present"
    (contains duck_doc "第三百五十阶段");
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
  Printf.printf "bench351 base_bytes=%d loadavg %s\n%!" base_len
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
  Printf.printf "bench351 big base_bytes=%d\n%!" big_len;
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
      "bench351 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench351 big ab median load off=%.2f on=%.2f save \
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
      "bench351 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench351 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench351 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt351-%d-%d" w i;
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
    "bench351 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench351 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench351 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench351 cjk guard database duck=%s sqlite=%s\n%!"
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
    "bench351 churn wall_ms=%.1f reload_median_ms=%.2f \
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
                     "T" ^ Printf.sprintf "mixed351-%d" i;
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
    "bench351 mixed reader n=%d p50_ms=%.3f p95_ms=%.3f \
     max_ms=%.3f writer_ok=%b reads_ok=%b loadavg %s\n%!"
    (Array.length rsorted) (rpct 0.5) (rpct 0.95) (rpct 1.0)
    writer_ok !reads_ok (loadavg ());
  check "mixed writer+reader exact (guard)"
    (writer_ok && !reads_ok && Array.length rsorted = 200);
  check "mixed reader p95 under 25ms budget (guard)"
    (rpct 0.95 < 25.0);


  (* ---- FFI five-face long-run stress (muse phase351
     supplement): digest / journal replay / fts build
     batch / row_list batch / segment decode batch,
     looped under GC pressure; fd and RSS must not
     grow.  Env rollback arms alternate on/off. ---- *)
  let fd_count () =
    let d = Unix.opendir "/proc/self/fd" in
    Fun.protect ~finally:(fun () -> Unix.closedir d) (fun () ->
        let n = ref 0 in
        (try
           while true do
             ignore (Unix.readdir d);
             incr n
           done
         with End_of_file -> ());
        !n)
  in
  let rss_kib () =
    try
      kib_field
        (String.split_on_char '\n' (read_file "/proc/self/status"))
        "VmRSS:"
    with Sys_error _ -> 0
  in
  let gc_churn () =
    let acc = ref [] in
    for i = 1 to 20000 do
      acc := String.make (i mod 251) 'g' :: !acc;
      if i mod 5000 = 0 then acc := []
    done;
    Gc.compact ()
  in
  gc_churn ();
  let fd0 = fd_count () and rss0 = rss_kib () in
  let stress_ok = ref true in
  let stress_t0 = Unix.gettimeofday () in
  for round = 1 to 12 do
    let arm = if round mod 2 = 0 then "off" else "on" in
    Unix.putenv "OPENCODE_DUCK_DIGEST_C" arm;
    Unix.putenv "OPENCODE_DUCK_REPLAY_C" arm;
    Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" arm;
    (* digest face: big base load (full-region hash) *)
    let bdb = load_or_fail big_file in
    if D.table_row_count bdb "t" <> n_rows then stress_ok := false;
    (* replay face: churn journal reload *)
    let cdb3 = load_or_fail churn_file in
    if D.table_row_count cdb3 "t" <> n_rows then stress_ok := false;
    (* segdecode face: collecting fold count + sum *)
    (match
       D.fold_rows_classified cdb3 "t" (0, 0L) (fun (c, sum) row ->
           match row with
           | _ :: _ :: D.Int n :: _ -> (c + 1, Int64.add sum n)
           | _ -> (c + 1, sum))
     with
     | Ok (20000, 199990000L) -> ()
     | _ -> stress_ok := false);
    if round mod 3 = 0 then gc_churn ()
  done;
  Unix.putenv "OPENCODE_DUCK_DIGEST_C" "on";
  Unix.putenv "OPENCODE_DUCK_REPLAY_C" "on";
  Unix.putenv "OPENCODE_DUCK_SEGDECODE_C" "on";
  Printf.printf
    "bench351 stress digest/replay/segdecode 12 rounds \
     wall_ms=%.1f ok=%b\n%!"
    ((Unix.gettimeofday () -. stress_t0) *. 1000.0) !stress_ok;
  check "ffi stress digest+replay+segdecode exact x12 on/off"
    !stress_ok;
  (* fts build batch face: fresh create+refresh+search
     per round, batch arm alternating *)
  let fts_ok = ref true in
  let fts_t0 = Unix.gettimeofday () in
  for round = 1 to 6 do
    let arm = if round mod 2 = 0 then "off" else "on" in
    Unix.putenv "OPENCODE_DUCK_FTS_BATCH_C" arm;
    let file =
      Filename.concat dir (Printf.sprintf "stress-fts-%d.duck" round)
    in
    copy_file base_file file;
    let fdb = load_or_fail file in
    (match
       Duck_fts.create_with_tokenizer fdb "t_fts" "t" "body"
         "unicode61"
     with
     | Ok _ -> ()
     | Error _ -> fts_ok := false);
    must (D.save_classified fdb file);
    let fmgr = Duck_fts.create_manager file in
    fmgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh fmgr fdb "t_fts");
    (match Duck_fts.search fmgr fdb "t_fts" phrase 100 with
     | Ok (_, hits) when List.length hits = 100 -> ()
     | _ -> fts_ok := false);
    if round mod 2 = 0 then gc_churn ()
  done;
  Unix.putenv "OPENCODE_DUCK_FTS_BATCH_C" "on";
  Printf.printf "bench351 stress fts build 6 rounds wall_ms=%.1f \
     ok=%b\n%!"
    ((Unix.gettimeofday () -. fts_t0) *. 1000.0) !fts_ok;
  check "ffi stress fts build batch exact x6 on/off" !fts_ok;
  (* row_list batch face: daemon row_list loop *)
  let rl_file = Filename.concat dir "stress-rl.duck" in
  copy_file base_file rl_file;
  let rl_sock = Filename.concat dir "stress-rl.sock" in
  let rl_pid = spawn rl_file rl_sock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists rl_sock));
  let rl_client = connect rl_sock rl_file in
  ignore (Duck_serve.call rl_client "ping" []);
  let rl_ok = ref true in
  let rl_t0 = Unix.gettimeofday () in
  for _ = 1 to 20 do
    (match Duck_serve.call rl_client "row_list" [ "t" ] with
     | Ok ("20000" :: "3" :: _) -> ()
     | _ -> rl_ok := false)
  done;
  Duck_serve.close_client rl_client;
  kill_tree rl_file rl_pid;
  Printf.printf "bench351 stress row_list 20 rounds wall_ms=%.1f \
     ok=%b\n%!"
    ((Unix.gettimeofday () -. rl_t0) *. 1000.0) !rl_ok;
  check "ffi stress row_list exact x20" !rl_ok;
  gc_churn ();
  let fd1 = fd_count () and rss1 = rss_kib () in
  Printf.printf
    "bench351 stress fd %d->%d rss_kib %d->%d loadavg %s\n%!" fd0
    fd1 rss0 rss1 (loadavg ());
  check "ffi stress fd does not grow" (fd1 <= fd0 + 2);
  check "ffi stress rss growth under 64MiB"
    (rss1 - rss0 < 64 * 1024);

  (* ---- sqlite differential face (self-picked):
     deterministic insert/update/delete sequence on
     2000 keys, final count/sum/FNV hash must match
     sqlite exactly ---- *)
  let diff_file = Filename.concat dir "diff.duck" in
  let ddb = D.open_db () in
  must (D.create_table_classified ddb "kv" [ "id"; "body"; "n" ]);
  (match D.create_index ddb "kv" "id" with
   | Ok () -> () | Error e -> failwith e);
  for i = 0 to 1999 do
    must
      (D.insert_classified ddb "kv"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  for i = 0 to 1999 do
    if i mod 7 = 0 then begin
      (match
         D.delete_by_key_classified ddb "kv" "id"
           (D.Text (key_of i))
       with
       | Ok _ -> ()
       | Error e -> failwith e.D.message);
      must
        (D.insert_classified ddb "kv"
           [ D.Text (key_of i); D.Text "updated";
             D.Int (Int64.of_int (i + 100000)) ])
    end;
    if i mod 11 = 0 && i mod 7 <> 0 then
      match
        D.delete_by_key_classified ddb "kv" "id" (D.Text (key_of i))
      with
      | Ok _ -> ()
      | Error e -> failwith e.D.message
  done;
  must (D.save_classified ddb diff_file);
  let ddb2 = load_or_fail diff_file in
  let duck_rows =
    match
      D.fold_rows_classified ddb2 "kv" [] (fun acc row ->
          match row with
          | D.Text id :: _ :: D.Int n :: _ -> (id, n) :: acc
          | _ -> acc)
    with
    | Ok rows -> List.sort compare rows
    | Error e -> failwith e.D.message
  in
  let fnv rows =
    List.fold_left
      (fun h (id, n) ->
        let s = Printf.sprintf "%s:%Ld;" id n in
        String.fold_left
          (fun h c ->
            Int64.mul
              (Int64.logxor h (Int64.of_int (Char.code c)))
              1099511628211L)
          h s)
      1469598103934665603L rows
  in
  let duck_count = List.length duck_rows in
  let duck_sum =
    List.fold_left (fun a (_, n) -> Int64.add a n) 0L duck_rows
  in
  let duck_hash = fnv duck_rows in
  let diff_py = Filename.concat dir "diff.py" in
  write_file diff_py
    "import sqlite3\n\
     con=sqlite3.connect(':memory:')\n\
     con.execute('CREATE TABLE kv(id TEXT PRIMARY KEY, body TEXT, n INTEGER)')\n\
     words=['database','migration','compiler','cache','session','message','turn','storage','index','query']\n\
     def body(i):\n\
     \    return ''.join(words[(i+k*3)%10]+' ' for k in range(24))+f'row{i}'\n\
     for i in range(2000):\n\
     \    con.execute('INSERT INTO kv VALUES (?,?,?)',(f'k{i:08d}',body(i),i))\n\
     for i in range(2000):\n\
     \    if i%7==0:\n\
     \        con.execute('DELETE FROM kv WHERE id=?',(f'k{i:08d}',))\n\
     \        con.execute('INSERT INTO kv VALUES (?,?,?)',(f'k{i:08d}','updated',i+100000))\n\
     \    if i%11==0 and i%7!=0:\n\
     \        con.execute('DELETE FROM kv WHERE id=?',(f'k{i:08d}',))\n\
     rows=con.execute('SELECT id,n FROM kv ORDER BY id').fetchall()\n\
     h=1469598103934665603\n\
     for id_,n in rows:\n\
     \    for c in f'{id_}:{n};'.encode():\n\
     \        h=((h^c)*1099511628211)%(1<<64)\n\
     if h>=1<<63: h-=1<<64\n\
     print(len(rows),sum(n for _,n in rows),h)\n";
  let dcode, dout = run_capture [| "python3"; diff_py |] in
  Printf.printf
    "bench351 diff duck count=%d sum=%Ld hash=%Ld sqlite rc=%d %s\n%!"
    duck_count duck_sum duck_hash dcode (String.trim dout);
  check "sqlite differential insert/update/delete exact"
    (dcode = 0
    && String.trim dout
       = Printf.sprintf "%d %Ld %Ld" duck_count duck_sum duck_hash);

  Printf.printf "phase351 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

