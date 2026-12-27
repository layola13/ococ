(* Phase 249: Linux duck vs sqlite head-to-head (user direction
   2026-12-27: finish the Linux build, surpass sqlite across the
   board).  Same synthetic dataset on both sides, median-of-reps
   timings printed as bench249 lines; regression pins are
   semantic/loose bounds only (no hard timing asserts).
   sqlite side: system sqlite3 CLI subprocess (spawn included,
   stated in docs) plus bench/duck_vs_sqlite.py for in-process
   sqlite3-module numbers.  Duck side: embedded API, daemon and
   reader production routes measured separately.
   Synthetic data only.  Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase249.exe *)

open Ocaml_opencode_lib
module D = Duck_db
module SF = Sqlite_file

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
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path contents =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc contents)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck249-%s-%d" label (Unix.getpid ()))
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
  let starts =
    [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
    |> List.map (fun dir ->
           if Filename.is_relative dir then
             Filename.concat (Sys.getcwd ()) dir
           else dir)
  in
  List.find_map (fun dir -> up dir 8) starts

let must = function Ok () -> () | Error e -> failwith e.D.message
let diec = function Ok x -> x | Error e -> failwith e.D.message

let wait_until ?(timeout_s = 6.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin
      Unix.sleepf 0.05;
      go ()
    end
  in
  go ()

let lines_of s =
  String.split_on_char '\n' s |> List.filter (fun l -> l <> "")

let run_cmd cmd =
  let dir = tmpdir "cmd" in
  let out_file = Filename.concat dir "out" in
  let err_file = Filename.concat dir "err" in
  let rc =
    Sys.command
      (Printf.sprintf "%s > %s 2> %s" cmd
         (Filename.quote out_file) (Filename.quote err_file))
  in
  (rc, try read_file out_file with Sys_error _ -> "")

let run_sqlite db sql =
  let dir = tmpdir "sql" in
  let sql_file = Filename.concat dir "q.sql" in
  write_file sql_file sql;
  let rc, out =
    run_cmd
      (Printf.sprintf "sqlite3 -batch %s < %s" (Filename.quote db)
         (Filename.quote sql_file))
  in
  if rc <> 0 then failwith ("sqlite3 rc=" ^ string_of_int rc);
  out

let q s = "'" ^ String.concat "''" (String.split_on_char '\'' s) ^ "'"

let file_size path =
  try (Unix.stat path).Unix.st_size with Unix.Unix_error _ -> 0

let dir_size_matching dir prefix =
  Sys.readdir dir |> Array.to_list
  |> List.filter (fun n -> contains n prefix)
  |> List.fold_left
       (fun acc n -> acc + file_size (Filename.concat dir n))
       0

let vmhwm_kib pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    lines_of status
    |> List.find_map (fun line ->
           if contains line "VmHWM:" then
             match
               String.split_on_char ' ' line
               |> List.filter (fun x -> x <> "" && x <> "\t")
             with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

(* median wall seconds of [reps] runs of [f] *)
let bench name reps f =
  let times =
    List.init reps (fun _ ->
        let t0 = Unix.gettimeofday () in
        f ();
        Unix.gettimeofday () -. t0)
  in
  let med = median times in
  Printf.printf "bench249 %s median_ms=%.3f reps=%d min_ms=%.3f\n%!"
    name (med *. 1000.0) reps
    (List.fold_left min max_float times *. 1000.0);
  med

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

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck =
    Filename.concat root "_build/default/bin/duck_main.exe"
  in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase248 section present"
    (contains duck_doc "第二百四十八阶段");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3
    && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);

  let dir = tmpdir "bench" in
  let duck_file = Filename.concat dir "bench.duck" in
  let sqlite_file = Filename.concat dir "bench.db" in

  (* ---- build same dataset both sides ---- *)
  let build_duck () =
    let db = D.open_db () in
    must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
    (match D.create_index db "t" "id" with Ok () -> () | Error e -> failwith e);
    for i = 0 to n_rows - 1 do
      must
        (D.insert_classified db "t"
           [ D.Text (key_of i); D.Text (body_of i);
             D.Int (Int64.of_int i) ])
    done;
    (match
       Duck_fts.create_with_tokenizer db "t_fts" "t" "body"
         "unicode61"
     with
     | Ok true -> ()
     | _ -> failwith "fts create");
    must (D.save_classified db duck_file)
  in
  ignore (bench "duck bulk-insert 20000+fts+save" 1 build_duck);
  let sql_buf = Buffer.create 4194304 in
  Buffer.add_string sql_buf
    "PRAGMA journal_mode=WAL;\nBEGIN;\n\
     CREATE TABLE t(id TEXT PRIMARY KEY, body TEXT, n INTEGER);\n";
  for i = 0 to n_rows - 1 do
    Buffer.add_string sql_buf
      (Printf.sprintf "INSERT INTO t VALUES(%s,%s,%d);\n"
         (q (key_of i)) (q (body_of i)) i)
  done;
  Buffer.add_string sql_buf
    "COMMIT;\n\
     CREATE VIRTUAL TABLE ft USING fts5(body, id UNINDEXED);\n\
     INSERT INTO ft SELECT body, id FROM t;\n";
  let sql_text = Buffer.contents sql_buf in
  ignore
    (bench "sqlite-cli bulk-insert 20000+fts (spawn+parse)" 1
       (fun () -> ignore (run_sqlite sqlite_file sql_text)));
  check "dataset counts equal"
    (String.trim (run_sqlite sqlite_file "SELECT count(*) FROM t;\n")
     = string_of_int n_rows);
  let db = diec (D.load_classified duck_file) in
  check "duck row count"
    (D.table_row_count db "t" = n_rows);
  check "sample cell equal"
    (match
       diec (D.lookup_by_classified db "t" "id" (D.Text (key_of 12345)))
     with
     | [ [ D.Text _; D.Text b; D.Int 12345L ] ] -> b = body_of 12345
     | _ -> false);

  (* ---- file sizes ---- *)
  let duck_total = dir_size_matching dir "bench.duck" in
  let sqlite_total = dir_size_matching dir "bench.db" in
  Printf.printf
    "bench249 sizes duck_total=%d sqlite_total=%d duck_main=%d sqlite_main=%d ratio=%.3f\n%!"
    duck_total sqlite_total (file_size duck_file)
    (file_size sqlite_file)
    (float_of_int duck_total /. float_of_int sqlite_total);
  List.iter
    (fun n ->
      Printf.printf "bench249 file %s %d\n%!" n
        (file_size (Filename.concat dir n)))
    (Sys.readdir dir |> Array.to_list |> List.sort compare);
  check "duck file not larger than 2x sqlite (loose bound)"
    (duck_total < 2 * sqlite_total);

  (* ---- open ---- *)
  ignore
    (bench "duck open load_classified" 7 (fun () ->
         ignore (diec (D.load_classified duck_file))));
  ignore
    (bench "sqlite-cli open+point (spawn)" 7 (fun () ->
         ignore
           (run_sqlite sqlite_file
              (Printf.sprintf "SELECT n FROM t WHERE id=%s;\n"
                 (q (key_of 9999))))));
  ignore
    (bench "duck-cli integrity-check (spawn)" 5 (fun () ->
         let rc, _ =
           run_cmd
             (Printf.sprintf "%s integrity-check %s"
                (Filename.quote duck) (Filename.quote duck_file))
         in
         if rc <> 0 then failwith "duck integrity rc"));
  ignore
    (bench "sqlite-cli integrity_check (spawn)" 5 (fun () ->
         ignore (run_sqlite sqlite_file "PRAGMA integrity_check;\n")));

  (* ---- point query ---- *)
  let keys = List.init 1000 (fun i -> key_of ((i * 37) mod n_rows)) in
  ignore
    (bench "duck point lookup_by x1000 indexed" 5 (fun () ->
         List.iter
           (fun k ->
             match diec (D.lookup_by_classified db "t" "id" (D.Text k)) with
             | [ _ ] -> ()
             | _ -> failwith "point miss")
           keys));
  let point_sql =
    String.concat ""
      (List.map
         (fun k ->
           Printf.sprintf "SELECT n FROM t WHERE id=%s;\n" (q k))
         (List.filteri (fun i _ -> i < 100) keys))
  in
  ignore
    (bench "sqlite-cli point x100 one process (spawn)" 5 (fun () ->
         ignore (run_sqlite sqlite_file point_sql)));

  (* ---- scan / list ---- *)
  ignore
    (bench "duck scan select_all 20000" 5 (fun () ->
         let rows = diec (D.select_all_classified db "t") in
         if List.length rows <> n_rows then failwith "scan count"));
  ignore
    (bench "sqlite-cli scan count+sum-length (spawn)" 5 (fun () ->
         ignore
           (run_sqlite sqlite_file
              "SELECT count(*), sum(length(body)) FROM t;\n")));

  (* ---- update / delete / bulk write (duck embedded, save incl.) ----
     Fresh lazy load first: the scan above materialized [db];
     keyed writes on a materialized table rebuild its row
     list per call (documented lag), the daemon/lazy route
     measured here is the production shape. *)
  let db = diec (D.load_classified duck_file) in
  let upd_keys = List.init 100 (fun i -> key_of (i * 199 mod n_rows)) in
  ignore
    (bench "duck update_by_key x100 + save" 5 (fun () ->
         List.iter
           (fun k ->
             ignore
               (diec
                  (D.update_by_key_classified db "t" "id" (D.Text k)
                  (fun row ->
                    match row with
                    | [ id; body; D.Int n ] ->
                        [ id; body; D.Int (Int64.add n 1L) ]
                    | r -> r))))
           upd_keys;
         must (D.save_classified db duck_file)));
  let del_keys = List.init 100 (fun i -> key_of (10000 + i)) in
  ignore
    (bench "duck delete_by_key x100 + save" 1 (fun () ->
         List.iter
           (fun k ->
             ignore (diec (D.delete_by_key_classified db "t" "id" (D.Text k))))
           del_keys;
         must (D.save_classified db duck_file)));
  check "duck count after delete"
    (D.table_row_count db "t" = n_rows - 100);
  ignore
    (bench "duck bulk insert 5000 + save (+cleanup delete+save)" 3
       (fun () ->
         for i = 0 to 4999 do
           must
             (D.insert_classified db "t"
                [ D.Text (Printf.sprintf "x%08d" i);
                  D.Text (body_of i); D.Int (Int64.of_int i) ])
         done;
         must (D.save_classified db duck_file);
         ignore
           (diec
              (D.delete_many_by_key_classified db "t" "id"
                 (List.init 5000
                    (fun i ->
                      D.Text (Printf.sprintf "x%08d" i)))));
         must (D.save_classified db duck_file)));

  (* ---- FTS query ---- *)
  let fts_query = "\"database cache\"" in
  let duck_hits =
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file db "t_fts"
        fts_query 100 [ 1.0 ]
    with
    | Ok (_, hits) -> List.length hits
    | Error e -> failwith e.D.message
  in
  let sqlite_hits =
    int_of_string
      (String.trim
         (run_sqlite sqlite_file
            (Printf.sprintf
               "SELECT count(*) FROM ft WHERE ft MATCH %s;\n"
               (q fts_query))))
  in
  Printf.printf "bench249 fts hits duck=%d sqlite=%d\n%!" duck_hits
    sqlite_hits;
  check "fts hits limit100 + total equal" (duck_hits = 100 && sqlite_hits = n_rows);
  ignore
    (bench "duck fts search phrase limit100" 7 (fun () ->
         match
           Duck_fts.search_embedded_weighted ~db_path:duck_file db
             "t_fts" fts_query 100 [ 1.0 ]
         with
         | Ok _ -> ()
         | Error e -> failwith e.D.message));
  let fts_mgr = Duck_fts.create_manager duck_file in
  (match
     Duck_fts.search_weighted fts_mgr db "t_fts" fts_query 100
       [ 1.0 ]
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  ignore
    (bench "duck fts manager-reuse search limit100" 7 (fun () ->
         match
           Duck_fts.search_weighted fts_mgr db "t_fts" fts_query
             100 [ 1.0 ]
         with
         | Ok _ -> ()
         | Error e -> failwith e.D.message));
  ignore
    (bench "sqlite-cli fts bm25 limit100 (spawn)" 7 (fun () ->
         ignore
           (run_sqlite sqlite_file
              (Printf.sprintf
                 "SELECT id, bm25(ft) FROM ft WHERE ft MATCH %s ORDER BY bm25(ft) LIMIT 100;\n"
                 (q fts_query)))));

  (* ---- overlay churn regression (phase249 fix) ----
     Fresh lazy load: FTS embedded search materialized
     the previous db value. *)
  let db = diec (D.load_classified duck_file) in
  let churn_t0 = Unix.gettimeofday () in
  for rep = 1 to 2 do
    for i = 0 to 1999 do
      must
        (D.insert_classified db "t"
           [ D.Text (Printf.sprintf "y%08d" i);
             D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified db duck_file);
    for i = 0 to 1999 do
      ignore
        (diec
           (D.delete_by_key_classified db "t" "id"
              (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified db duck_file);
    ignore rep
  done;
  Printf.printf
    "bench249 overlay churn 2x(2000 insert+save+2000 single-delete+save) wall_ms=%.1f\n%!"
    ((Unix.gettimeofday () -. churn_t0) *. 1000.0);
  check "overlay churn rows restored"
    (D.table_row_count db "t" = n_rows - 100);
  let reload_t0 = Unix.gettimeofday () in
  let db_re = diec (D.load_classified duck_file) in
  Printf.printf "bench249 reload after churn ms=%.3f\n%!"
    ((Unix.gettimeofday () -. reload_t0) *. 1000.0);
  check "reload after churn count"
    (D.table_row_count db_re "t" = n_rows - 100);

  (* ---- daemon / reader: latency + RSS (production routes) ---- *)
  let spawn_serve exe args sock =
    let pid =
      Unix.create_process exe (Array.of_list (exe :: args))
        Unix.stdin Unix.stdout Unix.stderr
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    pid
  in
  let dsock = Filename.concat dir "daemon.sock" in
  let dpid = spawn_serve duck [ "serve"; duck_file; dsock ] dsock in
  (match Duck_serve.connect_tagged dsock (Some duck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf "bench249 daemon idle VmHWM %dKiB\n%!" kib;
            check "daemon idle under 16384KiB loose bound" (kib < 16384)
        | None -> check "daemon VmHWM readable" false);
       ignore
         (bench "daemon row_get x200" 5 (fun () ->
              for i = 0 to 199 do
                match
                  Duck_serve.call client "row_get"
                    [ "t"; "1"; "id";
                      "T" ^ key_of ((i * 37) mod 10000) ]
                with
                | Ok _ -> ()
                | Error e -> failwith e.D.message
              done));
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf "bench249 daemon after-point VmHWM %dKiB\n%!"
              kib
        | None -> ());
       ignore
         (bench "daemon fts_search limit100 x20" 5 (fun () ->
              for _ = 1 to 20 do
                match
                  Duck_serve.call client "fts_search"
                    [ "t_fts"; fts_query; "100" ]
                with
                | Ok _ -> ()
                | Error e -> failwith e.D.message
              done));
       (match Duck_serve.call client "fts_stats" [ "t_fts" ] with
        | Ok fields ->
            Printf.printf "bench249 daemon fts_stats %s\n%!"
              (String.concat "/" fields)
        | Error e -> failwith e.D.message);
       (* concurrency: 8 forked clients x 50 row_get + row_put *)
       let conc_t0 = Unix.gettimeofday () in
       let pids =
         List.init 8 (fun w ->
             match Unix.fork () with
             | 0 ->
                 (match Duck_serve.connect_tagged dsock (Some duck_file) with
                  | Duck_serve.Connected c ->
                      let ok = ref true in
                      for i = 0 to 49 do
                        (match
                           Duck_serve.call c "row_get"
                             [ "t"; "1"; "id";
                               "T" ^ key_of ((w * 50 + i) mod 10000) ]
                         with
                         | Ok _ -> ()
                         | Error _ -> ok := false);
                        (match
                           Duck_serve.call c "row_put"
                             [ "t";
                               "T" ^ Printf.sprintf "c%d-%d" w i;
                               "Tconcurrent write body";
                               "I" ^ string_of_int i ]
                         with
                         | Ok _ -> ()
                         | Error _ -> ok := false)
                      done;
                      Duck_serve.close_client c;
                      exit (if !ok then 0 else 1)
                  | _ -> exit 2)
             | pid -> pid)
       in
       let conc_ok =
         List.for_all
           (fun pid ->
             match Unix.waitpid [] pid with
             | _, Unix.WEXITED 0 -> true
             | _ -> false)
           pids
       in
       Printf.printf
         "bench249 daemon concurrency 8 clients x(50 get+50 put) wall_ms=%.1f\n%!"
         ((Unix.gettimeofday () -. conc_t0) *. 1000.0);
       check "daemon 8-client concurrent get+put all acked" conc_ok;
       (* regression: packed batch insert + save flush must
          not restamp a stale grouped overlay cache *)
       check "daemon row_get sees packed-inserted row after flush"
         (match
            Duck_serve.call client "row_get"
              [ "t"; "1"; "id"; "Tc0-0" ]
          with
          | Ok ("1" :: _) -> true
          | _ -> false);
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "daemon connect" false);
  ignore (Unix.waitpid [] dpid);
  let db2 = diec (D.load_classified duck_file) in
  check "concurrent writes persisted (400 rows)"
(D.table_row_count db2 "t" = n_rows - 100 + 400);
  let rsock = Filename.concat dir "reader.sock" in
  let rpid = spawn_serve reader [ "serve"; duck_file; rsock ] rsock in
  (match Duck_serve.connect_tagged rsock (Some duck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "stats" []);
       (match vmhwm_kib rpid with
        | Some kib ->
            Printf.printf "bench249 reader open VmHWM %dKiB\n%!" kib;
            check "reader open under 4608KiB budget" (kib < 4608)
        | None -> check "reader VmHWM readable" false);
       ignore
         (Duck_serve.call client "row_get"
            [ "t"; "1"; "id"; "T" ^ key_of 42 ]);
       (match vmhwm_kib rpid with
        | Some kib ->
            Printf.printf "bench249 reader point VmHWM %dKiB\n%!" kib;
            check "reader point under 4608KiB budget" (kib < 4608)
        | None -> ());
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "reader connect" false);
  ignore (Unix.waitpid [] rpid);

  (* ---- crash recovery: daemon acked write, kill -9, reopen ---- *)
  let csock = Filename.concat dir "crash.sock" in
  let cpid = spawn_serve duck [ "serve"; duck_file; csock ] csock in
  (match Duck_serve.connect_tagged csock (Some duck_file) with
   | Duck_serve.Connected client ->
       (match
          Duck_serve.call client "row_put"
            [ "t"; "Tcrash-marker"; "Tacked before kill"; "I1" ]
        with
        | Ok _ -> check "crash-test write acked" true
        | Error _ -> check "crash-test write acked" false);
       Duck_serve.close_client client
   | _ -> check "crash daemon connect" false);
  Unix.kill cpid Sys.sigkill;
  ignore (Unix.waitpid [] cpid);
  let rec_t0 = Unix.gettimeofday () in
  let db3 = diec (D.load_classified duck_file) in
  Printf.printf "bench249 crash reopen_ms=%.3f\n%!"
    ((Unix.gettimeofday () -. rec_t0) *. 1000.0);
  check "acked write survives kill -9"
    (match diec (D.lookup_by_classified db3 "t" "id" (D.Text "crash-marker")) with
     | [ _ ] -> true
     | _ -> false);
  check "integrity ok after kill -9"
    (match D.integrity_check_file duck_file with
     | Ok report -> D.integrity_report_to_lines report = [ "ok" ]
     | Error _ -> false);

  (* ---- sealed size (duck-only feature) ---- *)
  let sealed_file = Filename.concat dir "bench-sealed.duck" in
  let rc, _ =
    run_cmd
      (Printf.sprintf "OPENCODE_DUCK_SEALED_MODE=machine %s seal %s %s"
         (Filename.quote duck) (Filename.quote duck_file)
         (Filename.quote sealed_file))
  in
  check "seal rc=0" (rc = 0 && Sys.file_exists sealed_file);
  Printf.printf "bench249 sealed size=%d plain=%d\n%!"
    (file_size sealed_file) (file_size duck_file);

  (* ---- honest bounds pinned (functional gaps vs sqlite) ---- *)
  let wide_db = Filename.concat dir "wide41.db" in
  ignore
    (run_sqlite wide_db
       (Printf.sprintf "CREATE TABLE w41(%s);\nINSERT INTO w41 VALUES(%s);\n"
          (String.concat ","
             (List.init 41 (fun k -> Printf.sprintf "c%d INTEGER" k)))
          (String.concat ","
             (List.init 41 (fun k -> string_of_int k)))));
  check "41-col import over-40 bound (pinned gap)"
    (match SF.import_to_duck wide_db with
     | Error e -> contains e "over 40 columns"
     | Ok _ -> false);
  check "max columns bound is 40" (D.max_columns = 40);
  check "max rows bound pinned" (D.max_rows = 262144);

  Printf.printf "phase249: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
