(* Phase 229: production-route守成 + lion default
   conditions + remaining-gap cuts.

   - Routing classification regression: pure snapshot
     reads ride the reader; writes / transactions /
     FTS / sealed / multi-key / qualified stay daemon
     (whitelist table pinned; a classification flip
     turns this red).
   - min-LSN: write then immediate read never reads
     stale; the worker reloads in place (same pid)
     instead of kill+spawn.
   - Reader crash: next request is not lost, worker
     restarts.  Reader missing: daemon fallback with
     log line.
   - Daemon on-demand + idle exit
     (OPENCODE_DUCK_DAEMON_IDLE_MS, auto-spawn default
     60s injected, explicit serve unset = never):
     idle-close frame proves a racing request was not
     processed; the client retries once and respawns.
     Steady-state tree after idle exit = client +
     reader (daemon socket gone), reader RSS budget.
   - Generation token: head/tail digest catches an
     in-place same-size tail rewrite with mtime
     restored.
   - Sealed main: checkpoint eviction decoupled from
     reseal threshold (evict at checkpoint plaintext
     growth by lazy work-file reload; reseal still
     8MiB/1024 frames; sealed inode unchanged).
   - Differential expansion: edge-cell sqlite
     import/export round trip; unicode61 (non-porter)
     FTS corpus with CJK/diacritics/numbers/duplicates
     vs sqlite FTS5 bm25 same order+score.
   Synthetic data only.  Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase229.exe *)

open Ocaml_opencode_lib
module D = Duck_db
module S = Sqlite_file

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
  let data = In_channel.input_all ic in
  close_in ic;
  data

let write_file path contents =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc contents)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck229-%s-%d" label (Unix.getpid ()))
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

let proc_kib pid field =
  try
    let ic = open_in (Printf.sprintf "/proc/%d/status" pid) in
    let rec go () =
      match In_channel.input_line ic with
      | None ->
          close_in ic;
          None
      | Some line ->
          if
            String.length line > String.length field
            && String.sub line 0 (String.length field) = field
          then begin
            close_in ic;
            let parts =
              String.split_on_char ' ' line
              |> List.filter (fun s -> s <> "" && s <> "\t")
            in
            match parts with
            | _ :: n :: _ -> int_of_string_opt n
            | _ -> None
          end
          else go ()
    in
    go ()
  with Sys_error _ -> None

let find_pid_by_cmdline needle =
  let found = ref None in
  (try
     Array.iter
       (fun name ->
         match int_of_string_opt name with
         | Some pid when pid <> Unix.getpid () -> (
             try
               let cmd =
                 read_file
                   (Printf.sprintf "/proc/%d/cmdline" pid)
               in
               if contains cmd needle then found := Some pid
             with Sys_error _ -> ())
         | _ -> ())
       (Sys.readdir "/proc")
   with Sys_error _ -> ());
  !found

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

let fixture file rows =
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  let body = "alpha " ^ String.make 184 'x' in
  for i = 0 to rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (Printf.sprintf "k%08d" i); D.Text body;
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db file)

let run_sqlite db sql =
  let dir = tmpdir "sql" in
  let sql_file = Filename.concat dir "q.sql" in
  let out_file = Filename.concat dir "q.out" in
  write_file sql_file sql;
  let rc =
    Sys.command
      (Printf.sprintf "sqlite3 -batch %s < %s > %s 2>/dev/null"
         (Filename.quote db) (Filename.quote sql_file)
         (Filename.quote out_file))
  in
  if rc <> 0 then failwith ("sqlite3 failed rc=" ^ string_of_int rc);
  read_file out_file

let lines_of s =
  String.split_on_char '\n' s |> List.filter (fun l -> l <> "")

let q s = "'" ^ String.concat "''" (String.split_on_char '\'' s) ^ "'"

let () =
  let root = Option.value (repo_root ()) ~default:"." in
  let duck =
    Filename.concat root "_build/default/bin/duck_main.exe"
  in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);

  (* ---- routing classification regression ---- *)
  let snap = Duck_client.snapshot_op in
  check "classify row_get single-key -> reader"
    (snap "row_get" [ "t"; "1"; "id"; "Tk" ]);
  check "classify row_list -> reader" (snap "row_list" [ "t" ]);
  check "classify stats -> reader" (snap "stats" []);
  check "classify row_get multi-key -> daemon"
    (not (snap "row_get" [ "t"; "2"; "a"; "T1"; "b"; "T2" ]));
  check "classify row_get_many -> daemon"
    (not (snap "row_get_many" [ "t"; "1"; "id"; "1"; "Tk" ]));
  check "classify lookup_many -> daemon"
    (not (snap "lookup_many" [ "t" ]));
  check "classify row_put write -> daemon"
    (not (snap "row_put" [ "t"; "Tk" ]));
  check "classify batch -> daemon" (not (snap "batch" [ "0" ]));
  check "classify begin/commit txn -> daemon"
    (not (snap "begin" [ "immediate" ])
    && not (snap "commit" []));
  check "classify fts search -> daemon"
    (not (snap "session_search" [ "x" ])
    && not (snap "fts_search" [ "x" ]));
  check "classify qualified -> daemon"
    (not (snap "row_list_qualified" [ "aux.t" ])
    && not (snap "row_get_qualified" [ "aux.t" ]));
  check "classify identify -> daemon (liveness)"
    (not (snap "identify" []));
  check "daemon idle env parse: unset = never (explicit serve)"
    (Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "";
     Duck_serve.daemon_idle_timeout_s () = None);
  check "daemon idle env parse: 0 = never, 400 = 0.4s"
    (Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
     Duck_serve.daemon_idle_timeout_s () = None
     && (Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "400";
         Duck_serve.daemon_idle_timeout_s () = Some 0.4));

  let dir = tmpdir "main" in
  let file = Filename.concat dir "store.duck" in
  fixture file 2000;
  let db_path = Filename.concat dir "opencode.db" in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Unix.putenv "OPENCODE_DUCK_DAEMON_EXE" duck;
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;
  Unix.putenv "OPENCODE_DUCK_READER" "";
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "0";
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
  let call op args = Duck_client.call db_path "auto" op args in

  (* ---- min-LSN write-after-read, reload same pid ---- *)
  check "first snapshot read via reader, no daemon"
    (match call "stats" [] with
     | Ok ("1" :: "t" :: "2000" :: _) ->
         not (Sys.file_exists (file ^ ".sock"))
     | _ -> false);
  let pid1 = Duck_client.reader_worker_pid () in
  check "reader worker pid known" (pid1 <> None);
  check "write via daemon"
    (call "row_put" [ "t"; "Tk00002000"; "Ty"; "I2000" ] = Ok []);
  check "min-LSN: immediate read sees write, never stale"
    (match call "row_get" [ "t"; "1"; "id"; "Tk00002000" ] with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "write-after-read reloads same worker pid (no respawn)"
    (Duck_client.reader_worker_pid () = pid1
    && contains (Duck_client.reader_route_state ()) "reloaded");
  check "snapshot generation equals file generation"
    (Duck_client.reader_snapshot_generation ()
     = Some (Duck_client.current_generation db_path));
  (* second write/read cycle, still same pid *)
  ignore (call "row_put" [ "t"; "Tk00002001"; "Tz"; "I2001" ]);
  check "second write-after-read still same pid, fresh value"
    (match call "row_get" [ "t"; "1"; "id"; "Tk00002001" ] with
     | Ok ("1" :: "3" :: "Tk00002001" :: "Tz" :: _) ->
         Duck_client.reader_worker_pid () = pid1
     | _ -> false);

  (* ---- reader crash: request not lost ---- *)
  (match pid1 with
   | Some pid -> Unix.kill pid Sys.sigkill
   | None -> ());
  Unix.sleepf 0.1;
  check "reader crash: next read correct, not lost"
    (match call "row_get" [ "t"; "1"; "id"; "Tk00000003" ] with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "reader crash: worker restarted with new pid"
    (match (pid1, Duck_client.reader_worker_pid ()) with
     | Some a, Some b -> a <> b
     | _ -> false);

  (* ---- reader missing: daemon fallback + log ---- *)
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_READER_EXE" "/nonexistent/duck-reader";
  check "reader missing: read correct via daemon"
    (match call "row_get" [ "t"; "1"; "id"; "Tk00000003" ] with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "reader missing: fallback recorded and logged"
    (contains (Duck_client.reader_route_state ()) "fallback"
    && Sys.file_exists (file ^ ".reader.log")
    && contains (read_file (file ^ ".reader.log")) "fallback");
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;

  (* ---- generation token digest ---- *)
  let gen_file = Filename.concat dir "gen.bin" in
  write_file gen_file (String.make 4096 'a');
  let g1 = Duck_client.file_generation gen_file in
  let st = Unix.stat gen_file in
  let fd = Unix.openfile gen_file [ Unix.O_RDWR ] 0 in
  ignore (Unix.lseek fd 4095 Unix.SEEK_SET);
  ignore (Unix.write_substring fd "b" 0 1);
  Unix.close fd;
  Unix.utimes gen_file st.Unix.st_atime st.Unix.st_mtime;
  let g2 = Duck_client.file_generation gen_file in
  check "generation token catches in-place tail rewrite, mtime restored"
    (g1 <> g2);
  let g3 = Duck_client.file_generation gen_file in
  if g3 <> g2 then Printf.printf "gen g2=%s g3=%s\n%!" g2 g3;
  check "generation token stable when file unchanged" (g3 = g2);

  (* ---- daemon idle-close frame (in-process serve) ---- *)
  let idle_dir = tmpdir "idle" in
  let idle_file = Filename.concat idle_dir "idle.duck" in
  fixture idle_file 10;
  let idle_sock = idle_file ^ ".sock" in
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "300";
  let serve_result = ref None in
  let serve_thread =
    Thread.create
      (fun () ->
        serve_result :=
          Some
            (Duck_serve.serve ~db_path:idle_file
               ~socket_path:idle_sock ~busy_timeout_ms:0
               ~max_clients:max_int ()))
      ()
  in
  check "idle serve socket appears"
    (wait_until (fun () -> Sys.file_exists idle_sock));
  (match Duck_serve.connect_tagged idle_sock (Some idle_file) with
   | Duck_serve.Connected client ->
       check "idle daemon answers before bound"
         (Duck_serve.call client "ping" [] = Ok [ "pong" ]);
       Unix.sleepf 0.45;
       check "idle-close frame after bound, request not processed"
         (match Duck_serve.call client "ping" [] with
          | Error e ->
              e.D.kind = D.Io_error
              && e.D.message = Duck_serve.idle_close_message
          | Ok _ -> false);
       (try Duck_serve.close_client client
        with Unix.Unix_error _ -> ())
   | _ -> check "idle daemon connect" false);
  check "daemon process exits after idle (serve returns)"
    (wait_until ~timeout_s:4.0 (fun () -> !serve_result <> None)
    && !serve_result = Some (Ok ()));
  Thread.join serve_thread;
  check "idle exit removed socket" (not (Sys.file_exists idle_sock));

  (* ---- daemon idle exit + respawn through client ---- *)
  let dir2 = tmpdir "respawn" in
  let file2 = Filename.concat dir2 "store.duck" in
  fixture file2 100;
  let db_path2 = Filename.concat dir2 "opencode.db" in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file2;
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "400";
  Duck_client.disconnect ();
  let call2 op args = Duck_client.call db_path2 "auto" op args in
  check "write spawns daemon on demand"
    (call2 "row_put" [ "t"; "Tk00000100"; "Ty"; "I100" ] = Ok []
    && Sys.file_exists (file2 ^ ".sock"));
  check "snapshot read via reader while daemon alive"
    (match call2 "row_get" [ "t"; "1"; "id"; "Tk00000100" ] with
     | Ok ("1" :: _) -> true
     | _ -> false);
  check "daemon idle-exits (socket gone), reader stays"
    (wait_until ~timeout_s:5.0 (fun () ->
         not (Sys.file_exists (file2 ^ ".sock")))
    && Duck_client.reader_worker_pid () <> None);
  (* steady-state tree budget: client + reader only *)
  (match Duck_client.reader_worker_pid () with
   | Some pid -> (
       match proc_kib pid "VmRSS:" with
       | Some rss ->
           Printf.printf "steady reader VmRSS %dKiB\n%!" rss;
           check "steady-state tree: reader RSS under 4608 budget, daemon absent"
             (rss < 4608
             && not (Sys.file_exists (file2 ^ ".sock")))
       | None -> check "steady reader RSS readable" false)
   | None -> check "steady reader present" false);
  check "write after daemon idle exit respawns, request not lost"
    (call2 "row_put" [ "t"; "Tk00000101"; "Tz"; "I101" ] = Ok []);
  check "read-your-writes across daemon respawn"
    (match call2 "row_get" [ "t"; "1"; "id"; "Tk00000101" ] with
     | Ok ("1" :: "3" :: "Tk00000101" :: "Tz" :: _) -> true
     | _ -> false);
  ignore (Duck_client.stop_daemon_file file2);
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
  Duck_client.disconnect ();

  (* ---- sealed checkpoint eviction decoupled from reseal ---- *)
  let sdir = tmpdir "sealed" in
  let plain = Filename.concat sdir "plain.duck" in
  fixture plain 10;
  let sealed_file = Filename.concat sdir "sealed.duck" in
  (match
     Duck_sealed.seal_bytes ~mode:Duck_sealed.User_key
       ~passphrase:(Some "phase229-synthetic") ~machine_id:None
       ~iters:1000 (read_file plain)
   with
   | Ok sealed -> write_file sealed_file sealed
   | Error e -> failwith e.D.message);
  Unix.putenv "OPENCODE_KV_DUCK_PATH" sealed_file;
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" "phase229-synthetic";
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "16384";
  Duck_client.disconnect ();
  let scall op args = Duck_client.call db_path "auto" op args in
  check "sealed stats via daemon (never reader)"
    (match scall "stats" [] with
     | Ok ("1" :: "t" :: "10" :: _) ->
         Duck_client.reader_worker_pid () = None
     | _ -> false);
  let ino_before = (Unix.stat sealed_file).Unix.st_ino in
  (* 30 batches x 2000 rows, incompressible 190-char bodies:
     ~11.4MB plaintext, far past the 16KiB checkpoint
     bound, journal frames far below reseal limits *)
  let body_of i =
    let rec go acc n =
      if String.length acc >= 190 then String.sub acc 0 190
      else
        go
          (acc
          ^ Digest.to_hex
              (Digest.string
                 (Printf.sprintf "229-%d-%d" i n)))
          (n + 1)
    in
    go "" 0
  in
  let batch_ok = ref true in
  for b = 0 to 29 do
    let args = ref [] in
    for i = 1999 downto 0 do
      let n = (b * 2000) + i in
      args :=
        "row_put" :: "4" :: "t"
        :: ("Ts" ^ Printf.sprintf "%08d" n)
        :: ("T" ^ body_of n)
        :: ("I" ^ string_of_int n)
        :: !args
    done;
    match scall "batch" ("2000" :: !args) with
    | Ok _ -> ()
    | Error e ->
        batch_ok := false;
        Printf.printf "sealed batch %d error %s\n%!" b e.D.message
  done;
  check "sealed 60000-row batched writes acked" !batch_ok;
  check "sealed file inode unchanged (eviction did not reseal)"
    ((Unix.stat sealed_file).Unix.st_ino = ino_before);
  check "sealed data correct after checkpoint evictions"
    (match scall "stats" [] with
     | Ok ("1" :: "t" :: "60010" :: _) -> true
     | _ -> false);
  (match find_pid_by_cmdline sealed_file with
   | Some pid -> (
       match proc_kib pid "VmRSS:" with
       | Some rss ->
           Printf.printf "sealed daemon VmRSS %dKiB after 60k rows\n%!"
             rss;
           check "sealed daemon RSS bounded by checkpoint eviction (<14336KiB)"
             (rss < 14336)
       | None -> check "sealed daemon RSS readable" false)
   | None -> check "sealed daemon pid found" false);
  ignore (Duck_client.stop_daemon_file sealed_file);
  Duck_client.disconnect ();
  check "sealed reopen after evictions: data intact"
    (match scall "stats" [] with
     | Ok ("1" :: "t" :: "60010" :: _) -> true
     | _ -> false);
  ignore (Duck_client.stop_daemon_file sealed_file);
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "";
  Unix.putenv "OPENCODE_DUCK_KEY" "";
  Unix.putenv "OPENCODE_DUCK_CHECKPOINT_BYTES" "";
  Duck_client.disconnect ();

  (* ---- differential: edge-cell sqlite round trip ---- *)
  let ddir = tmpdir "diff" in
  let src = Filename.concat ddir "edge.db" in
  let long_text = String.make 50000 'z' in
  ignore
    (run_sqlite src
       ("CREATE TABLE edge(id INTEGER PRIMARY KEY, a TEXT, b INTEGER, c REAL, d BLOB);\n"
       ^ "CREATE TABLE pair(x TEXT, y TEXT, PRIMARY KEY(x,y));\n"
       ^ "CREATE INDEX edge_a ON edge(a);\nBEGIN;\n"
       ^ "INSERT INTO edge VALUES(1,NULL,NULL,NULL,NULL);\n"
       ^ "INSERT INTO edge VALUES(2,'',0,0.0,x'');\n"
       ^ "INSERT INTO edge VALUES(3,'café 数据库 😀',9223372036854775807,1.5,x'00ff10');\n"
       ^ "INSERT INTO edge VALUES(4,'it''s\nline\ttab',-9223372036854775808,-2.25,x'deadbeef');\n"
       ^ Printf.sprintf "INSERT INTO edge VALUES(5,%s,42,3.141592653589793,NULL);\n"
           (q long_text)
       ^ "INSERT INTO pair VALUES('a','1'),('a','2'),('b','1'),('数据库','x');\n"
       ^ "COMMIT;\n"));
  let dump db table =
    List.sort compare
      (lines_of
         (run_sqlite db
            (Printf.sprintf ".mode quote\nSELECT * FROM %s;\n" table)))
  in
  (match S.import_to_duck src with
   | Error e -> check ("edge import: " ^ e) false
   | Ok (duck_db, report) ->
       check "edge import: nothing skipped"
         (report.S.ir_skipped = []);
       (match S.write_options_of_sqlite_file src with
        | Error e -> check ("edge options: " ^ e) false
        | Ok (options, _) -> (
            let exported = Filename.concat ddir "edge-out.db" in
            match
              S.write_sqlite_file_with_options duck_db options
                exported
            with
            | Error e -> check ("edge export: " ^ e) false
            | Ok _ ->
                (* honest bound: duck cells have no blob
                   type, so an empty blob round-trips as
                   empty text (X'' -> ''); every other
                   edge cell must match exactly *)
                check "edge empty blob becomes empty text (cell-type bound)"
                  (List.mem "2,'',0,0.0,''" (dump exported "edge"));
                List.iter
                  (fun table ->
                    let norm =
                      List.map (fun l ->
                          if l = "2,'',0,0.0,X''" then
                            "2,'',0,0.0,''"
                          else l)
                    in
                    let a = norm (dump src table) in
                    let b = dump exported table in
                    if a <> b then begin
                      Printf.printf
                        "edge dump diff %s src=%d dst=%d\n%!"
                        table (List.length a) (List.length b);
                      List.iter2
                        (fun x y ->
                          if x <> y then
                            Printf.printf "  src %s\n  dst %s\n%!"
                              (String.sub x 0 (min 160 (String.length x)))
                              (String.sub y 0 (min 160 (String.length y))))
                        a b
                    end;
                    check
                      ("edge cell dump equal " ^ table)
                      (a = b))
                  [ "edge"; "pair" ];
                check "edge exported integrity ok"
                  (String.trim
                     (run_sqlite exported
                        "PRAGMA integrity_check;\n")
                   = "ok"))));

  (* ---- differential: unicode61 FTS corpus expansion ---- *)
  let fdir = tmpdir "fts" in
  let fdb_path = Filename.concat fdir "docs.duck" in
  let fdb = D.open_db () in
  must
    (D.create_table_classified fdb "docs"
       [ "id"; "title"; "body" ]);
  let topics =
    [|
      "database migration handbook guide";
      "café résumé naïve façade";
      "version 12345 release 67890 notes";
      "well-known state-of-the-art design";
      "database systems handbook only";
      "plain ordinary text about cooking";
      "migration mixed café 12345";
      "";
      "x";
      "the database migration database migration database";
    |]
  in
  let n_docs = 300 in
  let docs =
    List.init n_docs (fun i ->
        let topic = topics.(i mod Array.length topics) in
        let reps = 1 + (i mod 7) in
        let body =
          String.concat " "
            (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d token%d" (i mod 13) i
        in
        (Printf.sprintf "doc-%03d" i, topic, body))
  in
  List.iter
    (fun (id, title, body) ->
      must
        (D.insert_classified fdb "docs"
           [ D.Text id; D.Text title; D.Text body ]))
    docs;
  (match
     Duck_fts.create_with_tokenizer fdb "docs_fts" "docs"
       "title,body" "unicode61 remove_diacritics 2"
   with
   | Ok true -> ()
   | _ -> failwith "unicode61 fts create");
  must (D.save_classified fdb fdb_path);
  let sql_path = Filename.concat fdir "fts.db" in
  let buf = Buffer.create 65536 in
  Buffer.add_string buf
    "CREATE VIRTUAL TABLE ft USING fts5(title, body, id UNINDEXED, tokenize='unicode61 remove_diacritics 2');\nBEGIN;\n";
  List.iter
    (fun (id, title, body) ->
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO ft VALUES (%s,%s,%s);\n"
           (q title) (q body) (q id)))
    docs;
  Buffer.add_string buf "COMMIT;\n";
  ignore (run_sqlite sql_path (Buffer.contents buf));
  let approx a b =
    abs_float (a -. b) <= 1e-6 +. (1e-6 *. abs_float b)
  in
  List.iter
    (fun query ->
      let sql =
        Printf.sprintf
          "SELECT id, printf('%%.17g', bm25(ft,2.0,1.0)) FROM ft WHERE ft MATCH %s ORDER BY bm25(ft,2.0,1.0), rowid;\n"
          (q query)
      in
      let expected =
        List.map
          (fun line ->
            match String.split_on_char '|' line with
            | [ id; score ] -> (id, float_of_string score)
            | _ -> failwith ("bad sqlite line: " ^ line))
          (lines_of (run_sqlite sql_path sql))
      in
      let got =
        match
          Duck_fts.search_embedded_weighted ~db_path:fdb_path fdb
            "docs_fts" query 100000 [ 2.0; 1.0 ]
        with
        | Ok (_, hits) ->
            List.map
              (fun (score, cells) ->
                ( (match cells with
                   | D.Text id :: _ -> id
                   | _ -> "?"),
                  score ))
              hits
        | Error e -> failwith e.D.message
      in
      let same =
        List.length got = List.length expected
        && List.for_all
             (fun (id, s) ->
               match List.assoc_opt id expected with
               | Some es -> approx s es
               | None -> false)
             got
        &&
        let pos = Hashtbl.create 512 in
        List.iteri (fun i (id, _) -> Hashtbl.replace pos id i)
          expected;
        let arr = Array.of_list got in
        let ok = ref true in
        for i = 0 to Array.length arr - 1 do
          for j = i + 1 to Array.length arr - 1 do
            let id_i, s_i = arr.(i) in
            let id_j, s_j = arr.(j) in
            if
              s_j -. s_i
              > 1e-9 *. max (abs_float s_i) (abs_float s_j)
              && Hashtbl.find pos id_i > Hashtbl.find pos id_j
            then ok := false
          done
        done;
        !ok
      in
      if not same then begin
        Printf.printf "fts diff %S duck=%d sqlite=%d\n%!" query
          (List.length got) (List.length expected);
        List.iteri
          (fun i (id, sc) ->
            if i < 4 then
              Printf.printf "  duck[%d] %s %.17g\n%!" i id sc)
          got;
        List.iteri
          (fun i (id, sc) ->
            if i < 4 then
              Printf.printf "  sqlite[%d] %s %.17g\n%!" i id sc)
          expected
      end;
      check
        (Printf.sprintf "fts unicode61 same order+score %S hits=%d"
           query (List.length expected))
        (same && expected <> []))
    [
      "cafe"; "café"; "resume"; "12345"; "67890";
      "\"database migration\""; "databas*"; "title: database";
      "database OR cafe"; "database NOT migration";
      "NEAR(database migration, 2)"; "^database";
      "\"well known\""; "\"state of the art\"";
    ];

  (* CJK characterization: duck tokenizes CJK runs as
     unigram+bigram (phase 202, session_search shape)
     where sqlite unicode61 keeps the whole run as one
     token, so CJK queries are a deliberate superset,
     not same-order -- pinned here so the divergence
     is measured, not silent. *)
  let cdir = tmpdir "cjk" in
  let cdb_path = Filename.concat cdir "cjk.duck" in
  let cdb = D.open_db () in
  must (D.create_table_classified cdb "docs" [ "id"; "title"; "body" ]);
  let ctopics =
    [|
      "数据库迁移指南"; "数据库 数据库"; "迁移工具说明";
      "普通文本内容"; "数据库系统设计";
    |]
  in
  let cdocs =
    List.init 100 (fun i ->
        ( Printf.sprintf "cjk-%03d" i,
          ctopics.(i mod 5),
          ctopics.(i mod 5) ^ " " ^ ctopics.((i + 1) mod 5) ))
  in
  List.iter
    (fun (id, title, body) ->
      must
        (D.insert_classified cdb "docs"
           [ D.Text id; D.Text title; D.Text body ]))
    cdocs;
  (match
     Duck_fts.create_with_tokenizer cdb "docs_fts" "docs"
       "title,body" "unicode61 remove_diacritics 2"
   with
   | Ok true -> ()
   | _ -> failwith "cjk fts create");
  must (D.save_classified cdb cdb_path);
  let csql = Filename.concat cdir "cjk.db" in
  let cbuf = Buffer.create 8192 in
  Buffer.add_string cbuf
    "CREATE VIRTUAL TABLE ft USING fts5(title, body, id UNINDEXED, tokenize='unicode61 remove_diacritics 2');\nBEGIN;\n";
  List.iter
    (fun (id, title, body) ->
      Buffer.add_string cbuf
        (Printf.sprintf "INSERT INTO ft VALUES (%s,%s,%s);\n"
           (q title) (q body) (q id)))
    cdocs;
  Buffer.add_string cbuf "COMMIT;\n";
  ignore (run_sqlite csql (Buffer.contents cbuf));
  List.iter
    (fun query ->
      let sqlite_ids =
        lines_of
          (run_sqlite csql
             (Printf.sprintf
                "SELECT id FROM ft WHERE ft MATCH %s;\n" (q query)))
      in
      let duck_ids =
        match
          Duck_fts.search_embedded_weighted ~db_path:cdb_path cdb
            "docs_fts" query 100000 [ 2.0; 1.0 ]
        with
        | Ok (_, hits) ->
            List.map
              (fun (_, cells) ->
                match cells with D.Text id :: _ -> id | _ -> "?")
              hits
        | Error e -> failwith e.D.message
      in
      Printf.printf "cjk %S duck=%d sqlite=%d\n%!" query
        (List.length duck_ids) (List.length sqlite_ids);
      check
        (Printf.sprintf
           "cjk duck superset of sqlite unicode61 %S" query)
        (duck_ids <> []
        && List.for_all
             (fun id -> List.mem id duck_ids)
             sqlite_ids))
    [ "数据库"; "迁移"; "指南" ];

  Duck_client.disconnect ();
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
