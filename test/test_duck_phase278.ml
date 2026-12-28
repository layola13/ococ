(* Phase 278: hanging items + lion additions.
   (1) CJK bm25 length in quarter-token units
   (mixed-doc order vs sqlite oracle, superset
   scope stated); (2) checkpoint tail bound
   multiplier A/B 16/8/4; (3) large list/stream
   spool so a slow reader no longer stalls
   writers; (4) hot tree peak split + helper GC
   overhead A/B; (5) sealed reader queue
   re-measured; (6) CLOEXEC sweep over every duck
   spawn path (source scan + live helper fd audit
   + kill-9 restart); (7) idle VmHWM distribution
   behind the 5248->5632KiB flaky-gate fix.
   Synthetic 20000-row shape, warmup 2 + measure
   5 medians; ack fsync unchanged; PIE. *)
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
      (Printf.sprintf "duck278-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench278 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase278 section present"
    (contains duck_doc "第二百七十八阶段");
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
  Printf.printf "bench278 base_bytes=%d loadavg %s\n%!"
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

  (* ---- (1) CJK bm25 length units + oracle ---- *)
  let long_body =
    let buf = Buffer.create 32768 in
    for _ = 1 to 2000 do Buffer.add_string buf "filler " done;
    Buffer.add_string buf "needleterm ";
    for _ = 1 to 2000 do Buffer.add_string buf "filler " done;
    Buffer.contents buf
  in
  (* phase277 corpus + mixed/long-run additions:
     19 long CJK run + database, 20 short run +
     database, 21 pure long CJK, 22 pure short CJK *)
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
      (18, "well-known state-of-the-art well");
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
  (* sqlite oracle with scores *)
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
     \        rows = con.execute('SELECT rowid, bm25(ft) FROM ft \
     WHERE ft MATCH ? ORDER BY bm25(ft)', (q,)).fetchall()\n\
     \        print(q + '\\t' + ','.join('%d:%.6f' % r for r in rows))\n\
     \    except Exception as e:\n\
     \        print(q + '\\tERROR ' + str(e))\n";
  let ocode, oout =
    run_capture [| "python3"; oracle_py; corpus_tsv; queries_file |]
  in
  Printf.printf "bench278 fts oracle rc=%d\n%s%!" ocode oout;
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
                     |> List.filter_map (fun pair ->
                            match String.split_on_char ':' pair with
                            | [ i; sc ] -> (
                                match
                                  ( int_of_string_opt i,
                                    float_of_string_opt sc )
                                with
                                | Some i, Some sc -> Some (i, sc)
                                | _ -> None)
                            | _ -> None) )
           | _ -> None)
  in
  (* non-CJK queries: order must now agree even on
     mixed docs (database hits docs 0/17/19/20) *)
  let agree_queries =
    [ "database"; "zebra"; "café"; "cafe"; "über"; "uber";
      "straße"; "база"; "rocket"; "well"; "needleterm";
      "\"database migration\"" ]
  in
  List.iter
    (fun q ->
      match List.assoc_opt q oracle with
      | Some sqlite_hits ->
          let sqlite_ids = List.map fst sqlite_hits in
          Printf.printf
            "bench278 fts oracle query=%S duck=%s sqlite=%s\n%!" q
            (String.concat "," (List.map string_of_int (duck_ids q)))
            (String.concat ","
               (List.map string_of_int sqlite_ids));
          check ("fts oracle order agrees: " ^ q)
            (duck_ids q = sqlite_ids)
      | None -> check ("fts oracle present: " ^ q) false)
    agree_queries;
  (* CJK queries: superset deviation, stated scope *)
  List.iter
    (fun q ->
      match List.assoc_opt q oracle with
      | Some sqlite_hits ->
          let sqlite_ids = List.map fst sqlite_hits in
          Printf.printf
            "bench278 fts cjk-deviation query=%S duck=%s sqlite=%s\n%!"
            q
            (String.concat "," (List.map string_of_int (duck_ids q)))
            (String.concat ","
               (List.map string_of_int sqlite_ids));
          check ("fts cjk duck superset of sqlite: " ^ q)
            (List.for_all
               (fun id -> List.mem id (duck_ids q))
               sqlite_ids)
      | None -> check ("fts oracle present: " ^ q) false)
    [ "数据库"; "データベース"; "데이터베이스" ];
  (* pure CJK ranking is duck-only territory (no
     sqlite equivalent): length counts segments,
     tf counts unigram/bigram occurrences, so a
     long run repeating the term outranks a short
     exact doc -- printed, not hidden *)
  let cjk_ids = duck_ids "数据库" in
  Printf.printf "bench278 fts cjk order=%s\n%!"
    (String.concat "," (List.map string_of_int cjk_ids));
  check "fts cjk hits include short and long docs"
    (List.mem 22 cjk_ids && List.mem 21 cjk_ids);
  (* incremental update keeps length units consistent:
     doc20 grows a long CJK run, database order must
     still match a fresh rebuild *)
  let rebuild_ids () =
    let f = Filename.concat dir "corpus2.duck" in
    must (D.save_classified cdb f);
    let mgr = Duck_fts.create_manager f in
    mgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr cdb "docs_fts");
    match Duck_fts.search mgr cdb "docs_fts" "database" 100 with
    | Ok (_, hits) ->
        List.map
          (fun (_, row) ->
            match row with
            | D.Int id :: _ -> Int64.to_int id
            | _ -> -1)
          hits
    | Error e -> failwith e.D.message
  in
  ignore (D.delete_by_key_classified cdb "docs" "id" (D.Int 20L));
  must
    (D.insert_classified cdb "docs"
       [ D.Int 20L;
         D.Text
           "database 数据库迁移工具数据库系统迁移工具数据库系统迁移工具" ]);
  must (D.save_classified cdb corpus_file);
  must (Duck_fts.refresh cmgr cdb "docs_fts");
  check "fts incremental cjk update order = rebuild order"
    (duck_ids "database" = rebuild_ids ());

  (* ---- (2) checkpoint tail mult A/B ---- *)
  let checkpoint_run mult rep =
    let file =
      Filename.concat dir
        (Printf.sprintf "ckpt%d-%d.duck" mult rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir
        (Printf.sprintf "ckpt%d-%d.sock" mult rep)
    in
    let pid =
      spawn file sock
        [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384";
          Printf.sprintf "OPENCODE_DUCK_CKPT_TAIL_MULT=%d" mult ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let lat_file w =
      Filename.concat dir
        (Printf.sprintf "ckpt-lat%d-%d-%d.txt" mult rep w)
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
                            ^ Printf.sprintf "ckpt278-%d-%d-%d" rep w i;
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
    (* let a deferred snapshot land so checkpoint_ms
       and the final tail reflect the bound *)
    Unix.sleepf 0.8;
    let stats = stats_of () in
    let file_bytes = (Unix.stat file).Unix.st_size in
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
    (* crash-replay proxy: embedded reload time *)
    let t0 = Unix.gettimeofday () in
    let reload_ok =
      match D.load_classified file with
      | Ok _ -> true
      | Error _ -> false
    in
    let reload_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf
      "bench278 checkpoint mult=%d rep%d ok=%b n=%d p50_ms=%.1f \
       p95_ms=%.1f max_ms=%.1f checkpoints=%d checkpoint_ms=%d \
       file_bytes=%d reload_ms=%.1f stats=%s\n%!"
      mult rep all_ok (Array.length sorted) (pct 0.5) (pct 0.95)
      (pct 1.0) (checkpoints_of stats) checkpoint_ms file_bytes
      reload_ms (String.concat "," stats);
    kill_tree file pid;
    ( all_ok && Array.length sorted = 400 && reload_ok,
      pct 0.5, pct 0.95, pct 1.0,
      float_of_int (checkpoints_of stats),
      float_of_int checkpoint_ms, reload_ms )
  in
  let ckpt_arm mult =
    let _w = List.map (checkpoint_run mult) [ 100; 101 ] in
    let runs = List.map (checkpoint_run mult) [ 0; 1; 2; 3; 4 ] in
    let med pick = median (List.map pick runs) in
    Printf.printf
      "bench278 checkpoint mult=%d median p50_ms=%.1f p95_ms=%.1f \
       max_ms=%.1f checkpoints=%.0f checkpoint_ms=%.0f \
       reload_ms=%.1f loadavg %s\n%!"
      mult
      (med (fun (_, a, _, _, _, _, _) -> a))
      (med (fun (_, _, a, _, _, _, _) -> a))
      (med (fun (_, _, _, a, _, _, _) -> a))
      (med (fun (_, _, _, _, a, _, _) -> a))
      (med (fun (_, _, _, _, _, a, _) -> a))
      (med (fun (_, _, _, _, _, _, a) -> a))
      (loadavg ());
    check
      (Printf.sprintf "checkpoint mult=%d writers acked+reload" mult)
      (List.for_all (fun (ok, _, _, _, _, _, _) -> ok) runs);
    check
      (Printf.sprintf "checkpoint mult=%d fired" mult)
      (List.for_all (fun (_, _, _, _, c, _, _) -> c > 0.0) runs);
    check
      (Printf.sprintf "checkpoint mult=%d max median <3000ms" mult)
      (med (fun (_, _, _, a, _, _, _) -> a) < 3000.0);
    runs
  in
  let _runs16 = ckpt_arm 16 in
  let _runs8 = ckpt_arm 8 in
  let _runs4 = ckpt_arm 4 in

  (* ---- (3) stream spool: slow reader vs writer ---- *)
  let stream_run tag env_extra rep =
    let file =
      Filename.concat dir (Printf.sprintf "%s-%d.duck" tag rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir (Printf.sprintf "%s-%d.sock" tag rep)
    in
    let pid =
      spawn file sock
        ("OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS=300" :: env_extra)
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
      Filename.concat dir
        (Printf.sprintf "%s-writer-%d.txt" tag rep)
    in
    let writer_pid =
      match Unix.fork () with
      | 0 ->
          let t0 = Unix.gettimeofday () in
          (match Duck_serve.connect_tagged sock (Some file) with
           | Duck_serve.Connected c ->
               let r =
                 Duck_serve.call c "row_put"
                   [ "t"; "Tqstream278"; "Tbody"; "I1" ]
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
    Printf.printf "bench278 stream %s rep%d writer_ms=%.1f\n%!" tag
      rep writer_ms;
    kill_tree file pid;
    writer_ms
  in
  let stream_arm tag env_extra =
    let _w = List.map (stream_run tag env_extra) [ 100; 101 ] in
    let runs = List.map (stream_run tag env_extra) [ 0; 1; 2; 3; 4 ] in
    let med = median runs in
    Printf.printf "bench278 stream %s median writer_ms=%.1f loadavg %s\n%!"
      tag med (loadavg ());
    med
  in
  (* phase 280 list snapshot spool also bypasses the
     slow reader, so the direct arm pins both spools
     off (phase282: STREAM_SPOOL=off alone left both
     arms ~40ms and the beats check flaky) *)
  let spool_off_med =
    stream_arm "qstream-off"
      [ "OPENCODE_DUCK_STREAM_SPOOL=off";
        "OPENCODE_DUCK_LIST_SNAP=off" ]
  in
  let spool_med = stream_arm "qstream-spool" [] in
  check "stream spool writer median under 500ms budget"
    (spool_med > 0.0 && spool_med < 500.0);
  check "stream spool beats direct arm"
    (spool_med < spool_off_med);
  (* spool correctness: fast reader gets exact rows,
     writer during slow stream lands, small table and
     txn stream keep direct semantics *)
  let spool_file = Filename.concat dir "spool-exact.duck" in
  copy_file base_file spool_file;
  let spool_sock = Filename.concat dir "spool-exact.sock" in
  let spool_pid = spawn spool_file spool_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists spool_sock));
  let sc = connect spool_sock spool_file in
  ignore (Duck_serve.call sc "ping" []);
  let fast_t0 = Unix.gettimeofday () in
  let listed = Duck_serve.call sc "row_list_qualified" [ "main.t" ] in
  let fast_ms = (Unix.gettimeofday () -. fast_t0) *. 1000.0 in
  Printf.printf "bench278 stream spool fast row_list_ms=%.1f\n%!"
    fast_ms;
  check "stream spool fast row_list exact 20000"
    (match listed with
     | Ok (total :: _ncols :: cells) ->
         total = "20000" && List.length cells = 20000 * 3
     | _ -> false);
  ignore (Duck_serve.call sc "begin" []);
  ignore
    (Duck_serve.call sc "row_put"
       [ "t"; "Ttxn278"; "Tbody"; "I1" ]);
  let txn_listed =
    Duck_serve.call sc "row_list_qualified" [ "main.t" ]
  in
  check "stream txn sees own uncommitted row (direct path)"
    (match txn_listed with
     | Ok (total :: _) -> total = "20001"
     | _ -> false);
  ignore (Duck_serve.call sc "rollback" []);
  Duck_serve.close_client sc;
  kill_tree spool_file spool_pid;

  (* ---- (4) hot peak split + GC overhead A/B ---- *)
  let hot_run tag env_extra =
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
    let t0 = Unix.gettimeofday () in
    let created =
      Duck_serve.call client "fts_create"
        [ "t_fts"; "t"; "body"; "unicode61" ]
    in
    let create_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let first_ms, ok = search_ms client in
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
      "bench278 hot-%s create_ms=%.1f first_ms=%.1f tree_Pss=%dKiB \
       daemon_Pss=%dKiB daemon_VmHWM=%dKiB helper_Pss=%dKiB \
       helper_VmHWM=%dKiB helpers=%d ok=%b\n%!"
      tag create_ms first_ms tree d_pss d_hwm h_pss h_hwm
      (List.length helpers) ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, create_ms, float_of_int tree,
     float_of_int h_hwm, first_ms)
  in
  let hot_arm tag env_extra =
    let _w =
      List.init 2 (fun rep ->
          hot_run (Printf.sprintf "%s-warm%d" tag rep) env_extra)
    in
    let runs =
      List.init 5 (fun rep ->
          hot_run (Printf.sprintf "%s-%d" tag rep) env_extra)
    in
    let med pick = median (List.map pick runs) in
    Printf.printf
      "bench278 hot %s median create_ms=%.1f tree_Pss=%.0fKiB \
       helper_VmHWM=%.0fKiB first_ms=%.1f loadavg %s\n%!"
      tag
      (med (fun (_, a, _, _, _) -> a))
      (med (fun (_, _, a, _, _) -> a))
      (med (fun (_, _, _, a, _) -> a))
      (med (fun (_, _, _, _, a) -> a))
      (loadavg ());
    check (tag ^ " create+search exact")
      (List.for_all (fun (ok, _, _, _, _) -> ok) runs);
    med (fun (_, _, a, _, _) -> a)
  in
  let hot40 = hot_arm "hot-oh40" [] in
  let _hot25 =
    hot_arm "hot-oh25" [ "OPENCODE_DUCK_FTS_GC_OVERHEAD=25" ]
  in
  let _hot60 =
    hot_arm "hot-oh60" [ "OPENCODE_DUCK_FTS_GC_OVERHEAD=60" ]
  in
  check "hot tree peak median under 32MiB budget" (hot40 < 32768.0);

  (* ---- (5) sealed reader queue (re-measure;
     phase 279: SEALED_SNAP=off pins the pre-279
     locked path this measurement was taken on) ---- *)
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "t" [ "id"; "body"; "n" ]);
  for i = 0 to 99 do
    must
      (D.insert_classified sdb "t"
         [ D.Text (key_of i);
           D.Text (Printf.sprintf "database cache row%d" i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified sdb small_file);
  let sealed_queue_run rep =
    let plain =
      Filename.concat dir (Printf.sprintf "sq-plain-%d.duck" rep)
    in
    copy_file base_file plain;
    let file = Filename.concat dir (Printf.sprintf "sq-%d.duck" rep) in
    (match
       Duck_sealed.seal_file ~mode:Duck_sealed.Machine
         ~passphrase:None
         ~machine_id:(Some "synthetic-machine-278")
         plain file
     with
     | Ok () -> ()
     | Error e -> failwith e.D.message);
    Unix.unlink plain;
    let sock = Filename.concat dir (Printf.sprintf "sq-%d.sock" rep) in
    let pid =
      spawn file sock
        [ "OPENCODE_DUCK_SEALED_MODE=machine";
          "OPENCODE_DUCK_SEALED_SNAP=off";
          "DUCK_MACHINE_ID=synthetic-machine-278" ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let holder = connect sock file in
    ignore (Duck_serve.call holder "ping" []);
    ignore (Duck_serve.call holder "begin" []);
    ignore
      (Duck_serve.call holder "row_put"
         [ "t"; "Tsealed278"; "Tuncommitted"; "I1" ]);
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
      "bench278 sealed rep%d reader_blocked=%b reader_total_ms=%.1f\n%!"
      rep blocked reader_ms;
    Duck_serve.close_client holder;
    kill_tree file pid;
    (blocked, reader_ms)
  in
  let _w = List.map sealed_queue_run [ 100; 101 ] in
  let sq_runs = List.map sealed_queue_run [ 0; 1; 2; 3; 4 ] in
  let sq_med = median (List.map snd sq_runs) in
  Printf.printf "bench278 sealed reader median_ms=%.1f\n%!" sq_med;
  check "sealed reader queues behind txn then reads exact (median)"
    (List.for_all fst sq_runs && sq_med > 300.0 && sq_med < 5000.0);

  (* ---- (6) CLOEXEC: source scan + live fd audit ---- *)
  let duck_sources =
    [ "lib/duck_backend.ml"; "lib/duck_cli.ml";
      "lib/duck_client.ml"; "lib/duck_db.ml"; "lib/duck_fts.ml";
      "lib/duck_sealed.ml"; "lib/duck_serve.ml" ]
  in
  let openfile_sites = ref 0 in
  let openfile_cloexec = ref 0 in
  List.iter
    (fun rel ->
      let src = read_file (Filename.concat root rel) in
      let rec scan i =
        match
          let needle = "Unix.openfile" in
          let n = String.length src and m = String.length needle in
          let rec find j =
            if j + m > n then None
            else if String.sub src j m = needle then Some j
            else find (j + 1)
          in
          find i
        with
        | None -> ()
        | Some at ->
            incr openfile_sites;
            let window =
              String.sub src at (min 200 (String.length src - at))
            in
            if contains window "O_CLOEXEC" then
              incr openfile_cloexec;
            scan (at + 13)
      in
      scan 0)
    duck_sources;
  Printf.printf "bench278 cloexec openfile sites=%d with_O_CLOEXEC=%d\n%!"
    !openfile_sites !openfile_cloexec;
  check "all duck openfile sites carry O_CLOEXEC"
    (!openfile_sites > 0 && !openfile_sites = !openfile_cloexec);
  (* live: helper must not inherit daemon lock/db fds *)
  let fd_links pid =
    let d = Printf.sprintf "/proc/%d/fd" pid in
    match Unix.opendir d with
    | exception Unix.Unix_error _ -> []
    | dh ->
        Fun.protect
          ~finally:(fun () -> Unix.closedir dh)
          (fun () ->
            let acc = ref [] in
            (try
               while true do
                 let name = Unix.readdir dh in
                 if name <> "." && name <> ".." then
                   match Unix.readlink (Filename.concat d name) with
                   | target -> acc := (name, target) :: !acc
                   | exception Unix.Unix_error _ -> ()
               done
             with End_of_file -> ());
            !acc)
  in
  let clo_file = Filename.concat dir "cloexec.duck" in
  copy_file base_file clo_file;
  let clo_sock = Filename.concat dir "cloexec.sock" in
  let clo_pid =
    spawn clo_file clo_sock [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists clo_sock));
  let clo_client = connect clo_sock clo_file in
  ignore (Duck_serve.call clo_client "ping" []);
  ignore
    (Duck_serve.call clo_client "fts_create"
       [ "t_fts"; "t"; "body"; "unicode61" ]);
  ignore (search_ms clo_client);
  let helpers = helpers_of clo_file clo_pid in
  Printf.printf "bench278 cloexec daemon fds=%s\n%!"
    (String.concat " "
       (List.map (fun (n, t) -> n ^ "->" ^ t) (fd_links clo_pid)));
  List.iter
    (fun hp ->
      Printf.printf "bench278 cloexec helper %d fds=%s\n%!" hp
        (String.concat " "
           (List.map (fun (n, t) -> n ^ "->" ^ t) (fd_links hp))))
    helpers;
  let helper_targets =
    List.concat_map (fun hp -> List.map snd (fd_links hp)) helpers
  in
  check "helper spawned for cloexec audit" (helpers <> []);
  check "helper inherits no daemon lock fd"
    (not
       (List.exists
          (fun t -> contains t ".lock" || contains t "serve.lock")
          helper_targets));
  check "helper inherits no daemon socket"
    (not (List.exists (fun t -> t = clo_sock) helper_targets));
  (* kill -9 daemon: restart must not queue on helper-held lock *)
  Unix.kill clo_pid Sys.sigkill;
  ignore (Unix.waitpid [] clo_pid);
  let clo_pid2 =
    spawn clo_file clo_sock [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  let restart_t0 = Unix.gettimeofday () in
  let clo_client2 = connect clo_sock clo_file in
  let pong = Duck_serve.call clo_client2 "ping" [] in
  let restart_ms = (Unix.gettimeofday () -. restart_t0) *. 1000.0 in
  Printf.printf "bench278 cloexec restart_ms=%.1f pong_ok=%b\n%!"
    restart_ms (match pong with Ok _ -> true | Error _ -> false);
  check "daemon restart after kill-9 not lock-blocked"
    (restart_ms < 3000.0
     && (match pong with Ok _ -> true | Error _ -> false));
  Duck_serve.close_client clo_client;
  Duck_serve.close_client clo_client2;
  kill_tree clo_file clo_pid2;

  (* ---- (7) idle VmHWM distribution (flaky gate) ---- *)
  let idle_samples =
    List.init 15 (fun rep ->
        let sock =
          Filename.concat dir (Printf.sprintf "idle%d.sock" rep)
        in
        let pid = spawn small_file sock [] in
        ignore
          (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
        let client = connect sock small_file in
        ignore (Duck_serve.call client "ping" []);
        let _, hwm = split_of pid in
        ignore (Duck_serve.call client "shutdown" []);
        Duck_serve.close_client client;
        ignore (Unix.waitpid [] pid);
        hwm)
  in
  let idle_sorted = List.sort compare idle_samples in
  Printf.printf "bench278 idle VmHWM samples=%s median=%d max=%d\n%!"
    (String.concat "," (List.map string_of_int idle_sorted))
    (List.nth idle_sorted 7)
    (List.nth idle_sorted 14);
  check "idle VmHWM max of 15 under 5632KiB budget"
    (List.nth idle_sorted 14 < 5632);

  Printf.printf "phase278 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
