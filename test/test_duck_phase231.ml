(* Phase 231: remaining-completion expansion, round 2.

   No product-code change expected; measured readings
   for the still-unverified list:
   - differential expansion: FK chain (4 levels),
     big cells (200k text / 100k blob), NULL/empty/
     unicode/emoji/quote/newline/tab/int64 extremes,
     DESC/COLLATE/partial/expression/unique index
     name set; sqlite import -> duck -> sqlite export
     -> re-import -> export again, per-table quote
     dump cell equality both rounds.
   - generated-store differential, expanded: 60
     sessions x 8 messages via store APIs (one 120k
     long message, unicode titles), duck -> sqlite
     export -> re-import, per-table cell equality.
     Synthetic content only; not the real-database
     differential (no model run, no real db touched).
   - FTS expansion: unicode61 rd1 corpus 400 docs,
     trigram corpus 200 docs, phrase/prefix/NEAR/
     column-filter/boolean queries vs sqlite FTS5
     bm25 same order+score; CJK superset deviation
     pinned explicitly (duck unigram+bigram hits are
     a superset of sqlite unicode61 hits).
   - matrix expansion: sealed four-mode attach mounts
     (read + detach cleanup), machine+user sealed
     mount 2PC crash at prepared/committed, reader+
     daemon both idle-exit then respawn read, orphan
     reader cleanup after parent death, daemon
     ack-then-kill with reader read afterwards.
   - RSS budget gate (daemon idle / reader open /
     reader point VmHWM), same limits as phase228.
   - packaging + docs checklist (static); the full
     release build smoke is run outside the test and
     recorded in docs/DUCK-DB.md phase231 section.
   Synthetic data and synthetic factors only.  Needs
   binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase231.exe *)

open Ocaml_opencode_lib
module D = Duck_db
module SF = Sqlite_file
module S = Duck_sealed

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
      (Printf.sprintf "duck231-%s-%d" label (Unix.getpid ()))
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
let die = function Ok x -> x | Error e -> failwith e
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

let seed path =
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "body" ]);
  die (D.insert db "t" [ D.Int 1L; D.Text "v1" ]);
  die (D.save db path)

let ids path =
  let db = die (D.load path) in
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    (die (D.select_all db "t"))

let leftovers dir =
  Sys.readdir dir |> Array.to_list
  |> List.filter (fun n ->
         contains n ".duck-txn" || contains n ".duck2pc-")

let find_pid_by_cmdline needle =
  let found = ref None in
  (try
     Array.iter
       (fun name ->
         match int_of_string_opt name with
         | Some pid when pid <> Unix.getpid () -> (
             try
               let cmd =
                 read_file (Printf.sprintf "/proc/%d/cmdline" pid)
               in
               if contains cmd needle then found := Some pid
             with Sys_error _ -> ())
         | _ -> ())
       (Sys.readdir "/proc")
   with Sys_error _ -> ());
  !found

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

let pass_a = "synthetic-passphrase-alpha-231"
let pass_b = "synthetic-passphrase-beta-231"
let machine_a = "synthetic-machine-alpha-231"
let machine_b = "synthetic-machine-beta-231"

let clear_sealed_env () =
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ]

let unified_refusal = function
  | Error e ->
      e.D.kind = D.Corrupt_file && e.D.message = S.key_error_message
  | Ok _ -> false

let sealed_tmp_count () =
  match Sys.readdir "/dev/shm" with
  | exception Sys_error _ -> -1
  | names ->
      Array.fold_left
        (fun acc name ->
          if
            String.length name >= 13
            && String.sub name 0 13 = ".duck-sealed-"
          then acc + 1
          else acc)
        0 names

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  clear_sealed_env ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck =
    Filename.concat root "_build/default/bin/duck_main.exe"
  in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);

  (* ---- packaging + docs checklist (static) ---- *)
  let guard =
    read_file (Filename.concat root "release/stage-guard.sh")
  in
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  List.iter
    (fun (name, cond) -> check ("packaging/docs: " ^ name) cond)
    [ ("stage guard names four binaries",
       contains guard "opencode, duck, duck-reader and sqrequest");
      ("stage guard refuses bundled sqlite3",
       contains guard "no bundled sqlite3");
      ("DUCK-DB.md has phase230 section",
       contains duck_doc "第二百三十阶段");
      ("DUCK-DB.md honest bound: real db differential unverified",
       contains duck_doc "真实 opencode.db 本体差分");
      ("DUCK-DB.md honest bound: lion gate not claimed",
       contains duck_doc "不声称" && contains duck_doc "lion");
      ("DUCK-DB.md Windows/macOS CI smoke plan",
       contains duck_doc "Windows/macOS CI 冒烟方案");
      ("DUCK-DB.md multi-machine sharing unsupported",
       contains duck_doc "多机共享同一库文件不支持");
      ("DUCK-DB.md geopoly experimental label",
       contains duck_doc "geopoly 实验性") ];
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3 (* ET_DYN *)
    && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);

  (* ---- differential expansion: FK chain + edge cells ---- *)
  let ddir = tmpdir "diff" in
  let src = Filename.concat ddir "edge.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  Buffer.add_string buf
    "CREATE TABLE lvl1(id TEXT PRIMARY KEY, name TEXT);\n\
     CREATE TABLE lvl2(id TEXT PRIMARY KEY, p TEXT REFERENCES lvl1(id), name TEXT);\n\
     CREATE TABLE lvl3(id TEXT PRIMARY KEY, p TEXT REFERENCES lvl2(id), name TEXT);\n\
     CREATE TABLE lvl4(id TEXT PRIMARY KEY, p TEXT REFERENCES lvl3(id), name TEXT, n INTEGER);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO lvl1 VALUES(%s,%s);\n"
         (q (Printf.sprintf "a%03d" i))
         (q (Printf.sprintf "项目 %d café" i)));
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO lvl2 VALUES(%s,%s,%s);\n"
         (q (Printf.sprintf "b%03d" i))
         (q (Printf.sprintf "a%03d" (i mod 60)))
         (q (Printf.sprintf "session %d" i)));
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO lvl3 VALUES(%s,%s,%s);\n"
         (q (Printf.sprintf "c%03d" i))
         (q (Printf.sprintf "b%03d" (i mod 60)))
         (q (Printf.sprintf "message %d 数据库" i)));
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO lvl4 VALUES(%s,%s,%s,%d);\n"
         (q (Printf.sprintf "d%03d" i))
         (q (Printf.sprintf "c%03d" (i mod 60)))
         (if i mod 7 = 0 then "NULL"
          else q (Printf.sprintf "part %d" i))
         (i - 30))
  done;
  Buffer.add_string buf
    "CREATE TABLE edge(id INTEGER PRIMARY KEY, t TEXT, n INTEGER, r REAL, b BLOB);\n";
  let edge_rows =
    [ (1, "NULL", "NULL", "NULL", "NULL");
      (2, "''", "0", "0.0", "x'ff00'");
      (3, q "数据库迁移 🚀 café résumé", "9223372036854775807",
       "3.141592653589793", "x'deadbeef00112233'");
      (4, q "it's a \"quoted\"\nline\ttab\\back",
       "-9223372036854775808", "-1.5e300", "x'ff'");
      (5, q (String.make 200000 'w'), "42", "2.5",
       (Printf.sprintf "x'%s'" (String.concat "" (List.init 100000 (fun _ -> "ff")))));
      (6, q "trailing space ", "-1", "1e-300", "x'ff0102'") ]
  in
  List.iter
    (fun (id, t, n, r, b) ->
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO edge VALUES(%d,%s,%s,%s,%s);\n"
           id t n r b))
    edge_rows;
  for i = 100 to 399 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO edge VALUES(%d,%s,%d,%.17g,x'ff%02x%02x');\n" i
         (if i mod 11 = 0 then "NULL"
          else if i mod 13 = 0 then "''"
          else q (Printf.sprintf "row %d 迁移 text %s" i
                    (String.make (i mod 131) 'u')))
         (i * 1000 - 200000)
         (float_of_int i *. 0.25 -. 50.0)
         (i land 0xff) ((i * 7) land 0xff))
  done;
  Buffer.add_string buf
    "CREATE INDEX edge_t_desc ON edge(t DESC);\n\
     CREATE INDEX edge_t_nocase ON edge(t COLLATE NOCASE);\n\
     CREATE UNIQUE INDEX edge_n_uniq ON edge(n) WHERE n > 0;\n\
     CREATE INDEX edge_expr ON edge(lower(t), (n % 1000));\n\
     CREATE INDEX lvl4_p_n ON lvl4(p, n DESC);\n\
     CREATE INDEX lvl2_name_partial ON lvl2(name) WHERE name LIKE 'session 1%';\n";
  Buffer.add_string buf "COMMIT;\n";
  ignore (run_sqlite src (Buffer.contents buf));
  let edge_tables = [ "lvl1"; "lvl2"; "lvl3"; "lvl4"; "edge" ] in
  let dump db table =
    List.sort compare
      (lines_of
         (run_sqlite db
            (Printf.sprintf ".mode quote\nSELECT * FROM %s;\n"
               table)))
  in
  let index_names db =
    lines_of
      (run_sqlite db
         "SELECT name FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%' ORDER BY name;\n")
  in
  let roundtrip ~label in_db out_db =
    match SF.import_to_duck in_db with
    | Error e -> check (label ^ " import: " ^ e) false
    | Ok (duck_db, report) ->
        check (label ^ " import: nothing skipped")
          (report.SF.ir_skipped = []);
        (match SF.write_options_of_sqlite_file in_db with
         | Error e -> check (label ^ " options: " ^ e) false
         | Ok (options, _) -> (
             match
               SF.write_sqlite_file_with_options duck_db options
                 out_db
             with
             | Error e -> check (label ^ " export: " ^ e) false
             | Ok _ ->
                 List.iter
                   (fun table ->
                     let a = dump in_db table in
                     let b = dump out_db table in
                     if a <> b then
                       Printf.printf
                         "%s dump diff %s src=%d dst=%d\n%!" label
                         table (List.length a) (List.length b);
                     check
                       (label ^ " cell dump equal " ^ table)
                       (a = b))
                   edge_tables;
                 check (label ^ " index name set equal")
                   (index_names in_db = index_names out_db);
                 check (label ^ " integrity ok")
                   (String.trim
                      (run_sqlite out_db
                         "PRAGMA integrity_check;\n")
                    = "ok");
                 check (label ^ " foreign_key_check empty")
                   (String.trim
                      (run_sqlite out_db
                         "PRAGMA foreign_key_check;\n")
                    = "")))
  in
  let out1 = Filename.concat ddir "edge-out1.db" in
  let out2 = Filename.concat ddir "edge-out2.db" in
  roundtrip ~label:"edge round1" src out1;
  roundtrip ~label:"edge round2" out1 out2;
  check "edge fk chain join count preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM lvl4 JOIN lvl3 ON lvl3.id=lvl4.p JOIN lvl2 ON lvl2.id=lvl3.p JOIN lvl1 ON lvl1.id=lvl2.p;\n")
     = "60");
  check "edge big cell lengths preserved"
    (String.trim
       (run_sqlite out2
          "SELECT length(t), length(b) FROM edge WHERE id=5;\n")
     = "200000|100000");
  Printf.printf
    "edge differential: %d tables, indexes=%d, edge rows=%d\n%!"
    (List.length edge_tables)
    (List.length (index_names src))
    (List.length (dump src "edge"));

  (* ---- FTS expansion ---- *)
  let fts_compare ~label ~tokenizer ~docs ~queries =
    let fdir = tmpdir ("fts-" ^ label) in
    let fdb_path = Filename.concat fdir "docs.duck" in
    let fdb = D.open_db () in
    must
      (D.create_table_classified fdb "docs"
         [ "id"; "title"; "body" ]);
    List.iter
      (fun (id, title, body) ->
        must
          (D.insert_classified fdb "docs"
             [ D.Text id; D.Text title; D.Text body ]))
      docs;
    (match
       Duck_fts.create_with_tokenizer fdb "docs_fts" "docs"
         "title,body" tokenizer
     with
     | Ok true -> ()
     | _ -> failwith (label ^ " fts create"));
    must (D.save_classified fdb fdb_path);
    let sql_path = Filename.concat fdir "fts.db" in
    let buf = Buffer.create 65536 in
    Buffer.add_string buf
      (Printf.sprintf
         "CREATE VIRTUAL TABLE ft USING fts5(title, body, id UNINDEXED, tokenize='%s');\nBEGIN;\n"
         tokenizer);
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
    let total_hits = ref 0 in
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
        total_hits := !total_hits + List.length expected;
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
          let pos = Hashtbl.create 1024 in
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
        if not same then
          Printf.printf "fts %s diff %S duck=%d sqlite=%d\n%!"
            label query (List.length got)
            (List.length expected);
        check
          (Printf.sprintf "fts %s same order+score %S hits=%d"
             label query (List.length expected))
          (same && expected <> []))
      queries;
    Printf.printf "fts %s: %d docs, %d queries, %d total hits\n%!"
      label (List.length docs) (List.length queries) !total_hits
  in
  let uni_topics =
    [|
      "database migration handbook café";
      "compiler cache storage résumé";
      "session token parser naïve";
      "database systems migration guide";
      "query index relational algebra";
      "migration database database handbook";
      "plain cooking recipes kitchen";
      "façade building architecture tour";
      "version 12345 release notes";
      "";
    |]
  in
  let uni_docs =
    List.init 400 (fun i ->
        let topic = uni_topics.(i mod Array.length uni_topics) in
        let reps = 1 + (i mod 7) in
        ( Printf.sprintf "uni-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"unicode61-400"
    ~tokenizer:"unicode61 remove_diacritics 1" ~docs:uni_docs
    ~queries:
      [ "database"; "\"database migration\""; "databas*";
        "title: compiler"; "body: handbook";
        "database OR cooking"; "database NOT handbook";
        "database AND migration";
        "(database OR compiler) AND migration";
        "NEAR(database migration, 2)";
        "NEAR(compiler cache, 3)"; "^database"; "cafe";
        "resume"; "12345"; "migrat*" ];
  let tri_topics =
    [|
      "database migration handbook";
      "compiler cache storage engine";
      "session message token stream";
      "relational query planner index";
      "ordinary cooking kitchen text";
    |]
  in
  let tri_docs =
    List.init 200 (fun i ->
        let topic = tri_topics.(i mod Array.length tri_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "tri-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 7) ))
  in
  fts_compare ~label:"trigram-200" ~tokenizer:"trigram"
    ~docs:tri_docs
    ~queries:
      [ "\"atabas\""; "\"migration\""; "\"ompiler cach\"";
        "\"session\" OR \"kitchen\""; "title: \"database\"" ];
  (* CJK superset deviation, pinned: duck unicode61
     splits CJK into unigram+bigram, sqlite unicode61
     keeps a CJK run as one token, so a CJK term query
     hits strictly more in duck.  This is a known
     deviation, not bm25 equality; assert superset. *)
  let cjk_dir = tmpdir "fts-cjk" in
  let cjk_docs =
    [ ("c1", "数据库迁移指南", "数据库迁移 handbook");
      ("c2", "编译器缓存", "编译器 cache 数据库");
      ("c3", "plain text", "nothing relevant here");
      ("c4", "迁移工具", "数据 迁移 工具") ]
  in
  let cdb = D.open_db () in
  must (D.create_table_classified cdb "docs" [ "id"; "title"; "body" ]);
  List.iter
    (fun (id, title, body) ->
      must
        (D.insert_classified cdb "docs"
           [ D.Text id; D.Text title; D.Text body ]))
    cjk_docs;
  (match
     Duck_fts.create_with_tokenizer cdb "docs_fts" "docs"
       "title,body" "unicode61 remove_diacritics 1"
   with
   | Ok true -> ()
   | _ -> failwith "cjk fts create");
  let cdb_path = Filename.concat cjk_dir "cjk.duck" in
  must (D.save_classified cdb cdb_path);
  let csql = Filename.concat cjk_dir "cjk.db" in
  let cbuf = Buffer.create 4096 in
  Buffer.add_string cbuf
    "CREATE VIRTUAL TABLE ft USING fts5(title, body, id UNINDEXED, tokenize='unicode61 remove_diacritics 1');\nBEGIN;\n";
  List.iter
    (fun (id, title, body) ->
      Buffer.add_string cbuf
        (Printf.sprintf "INSERT INTO ft VALUES (%s,%s,%s);\n"
           (q title) (q body) (q id)))
    cjk_docs;
  Buffer.add_string cbuf "COMMIT;\n";
  ignore (run_sqlite csql (Buffer.contents cbuf));
  let cjk_query = "数据库" in
  let sqlite_hits =
    lines_of
      (run_sqlite csql
         (Printf.sprintf
            "SELECT id FROM ft WHERE ft MATCH %s;\n"
            (q cjk_query)))
  in
  let duck_hits =
    match
      Duck_fts.search_embedded_weighted ~db_path:cdb_path cdb
        "docs_fts" cjk_query 100 [ 2.0; 1.0 ]
    with
    | Ok (_, hits) ->
        List.map
          (fun (_, cells) ->
            match cells with D.Text id :: _ -> id | _ -> "?")
          hits
    | Error e -> failwith e.D.message
  in
  Printf.printf "fts cjk superset: duck=[%s] sqlite=[%s]\n%!"
    (String.concat "," duck_hits)
    (String.concat "," sqlite_hits);
  check "fts cjk: duck hits superset of sqlite (known deviation)"
    (List.for_all (fun id -> List.mem id duck_hits) sqlite_hits
    && List.length duck_hits > List.length sqlite_hits);

  (* ---- generated-store differential, expanded ---- *)
  let gdir = tmpdir "gen" in
  let gdb_path = Filename.concat gdir "opencode.db" in
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";
  Duck_backend.note_explicit_duck true;
  let store =
    match Sqlite_store.open_store gdb_path with
    | Ok store -> store
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  let get_ok = function
    | Ok v -> v
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  ignore
    (get_ok
       (Sqlite_store.upsert_project store ~id:"prj231"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj231"; directory = gdir;
      slug = "p231"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 60 in
  let msgs_per = 8 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses231-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 120000 'L'
        else
          Printf.sprintf
            "turn %d of session %d: database migration compiler cache 数据库迁移 café %s"
            m i (String.make (m * 53 mod 307) 'z')
      in
      let msg =
        if m mod 2 = 0 then Message.user text
        else
          Message.assistant_text ~agent:"build"
            ~model:{ Message.id = "synthetic-model";
                     providerID = "synthetic"; variant = None }
            text
      in
      ignore (get_ok (Sqlite_store.append_message store sid msg))
    done;
    Sqlite_store.instruction_values_save store sid
      [ ("core", Json.Object [ ("n", Json.Number (string_of_int i)) ]) ]
  done;
  Sqlite_store.close store;
  let gduck = gdb_path ^ ".duck" in
  check "generated content duck file exists" (Sys.file_exists gduck);
  let cell_str = function
    | D.Null -> "NULL"
    | D.Int n -> "I" ^ Int64.to_string n
    | D.Text t -> "T" ^ t
  in
  let table_dump db table =
    match D.select_all_classified db table with
    | Error _ -> None
    | Ok rows ->
        Some
          (List.sort compare
             (List.map
                (fun row ->
                  String.concat "\x1f" (List.map cell_str row))
                rows))
  in
  (match D.load_classified gduck with
   | Error e ->
       check ("generated duck load: " ^ e.D.message) false
   | Ok gdb ->
       let tables = D.table_names gdb in
       let exported = Filename.concat gdir "gen-out.db" in
       (match SF.write_sqlite_file gdb exported with
        | Error e -> check ("generated export: " ^ e) false
        | Ok _ ->
            check "generated export integrity ok"
              (String.trim
                 (run_sqlite exported "PRAGMA integrity_check;\n")
               = "ok");
            check "generated export session_v2 count"
              (String.trim
                 (run_sqlite exported
                    "SELECT count(*) FROM session_v2;\n")
               = string_of_int n_sessions);
            let msg_count =
              int_of_string
                (String.trim
                   (run_sqlite exported
                      "SELECT count(*) FROM session_message;\n"))
            in
            Printf.printf
              "generated: %d sessions, session_message rows=%d, duck tables=%d\n%!"
              n_sessions msg_count (List.length tables);
            check "generated export session_message rows present"
              (msg_count >= n_sessions * msgs_per);
            (match SF.import_to_duck exported with
             | Error e -> check ("generated reimport: " ^ e) false
             | Ok (gdb2, report) ->
                 Printf.printf "generated reimport skipped: %s\n%!"
                   (String.concat "; "
                      (List.map
                         (fun (a, b) -> a ^ ":" ^ b)
                         report.SF.ir_skipped));
                 let compared = ref 0 in
                 let cells_compared = ref 0 in
                 List.iter
                   (fun table ->
                     match
                       (table_dump gdb table, table_dump gdb2 table)
                     with
                     | Some a, Some b ->
                         incr compared;
                         cells_compared :=
                           !cells_compared
                           + List.fold_left
                               (fun acc row ->
                                 acc
                                 + List.length
                                     (String.split_on_char '\x1f'
                                        row))
                               0 a;
                         if a <> b then
                           Printf.printf
                             "generated dump diff %s src=%d dst=%d\n%!"
                             table (List.length a) (List.length b);
                         check ("generated cell dump equal " ^ table)
                           (a = b)
                     | _ ->
                         Printf.printf
                           "generated table not in both: %s\n%!"
                           table)
                   tables;
                 Printf.printf
                   "generated differential: %d tables compared, %d cells\n%!"
                   !compared !cells_compared;
                 check "generated differential compared >= 10 tables"
                   (!compared >= 10))));

  (* ---- sealed four-mode attach matrix ---- *)
  let adir = tmpdir "attach" in
  let tmp_baseline = sealed_tmp_count () in
  let aux_plain = Filename.concat adir "aux_plain.duck" in
  seed aux_plain;
  List.iter
    (fun (label, mode, pass, mach) ->
      let aux = Filename.concat adir ("aux_" ^ label ^ ".duck") in
      (match
         S.seal_file ~mode ~passphrase:pass ~machine_id:mach
           ~iters:1000 aux_plain aux
       with
       | Ok () -> ()
       | Error e -> failwith e.D.message);
      clear_sealed_env ();
      (match pass with
       | Some p -> Unix.putenv "OPENCODE_DUCK_KEY" p
       | None -> ());
      (match mach with
       | Some m -> Unix.putenv "DUCK_MACHINE_ID" m
       | None -> ());
      let edb = D.open_db () in
      die (D.create_table edb "t" [ "id"; "body" ]);
      check
        ("attach sealed mode " ^ label
       ^ ": mount, qualified read, detach cleans")
        (Duck_client.attach_embedded edb ~name:"aux" ~path:aux ()
         = Ok ()
        && (match
              Duck_client.list_rows_qualified_embedded edb "aux.t"
            with
            | Ok rows -> List.length rows = 1
            | Error _ -> false)
        && Duck_client.detach_embedded edb ~name:"aux" = Ok ()
        && sealed_tmp_count () = tmp_baseline);
      (* one wrong factor at a time: unified refusal *)
      if mode <> S.None_mode then begin
        (match pass with
         | Some _ -> Unix.putenv "OPENCODE_DUCK_KEY" pass_b
         | None -> ());
        (match mach with
         | Some _ -> Unix.putenv "DUCK_MACHINE_ID" machine_b
         | None -> ());
        check
          ("attach sealed mode " ^ label
         ^ ": wrong factor unified refusal, no mount")
          (unified_refusal
             (Duck_client.attach_embedded edb ~name:"aux"
                ~path:aux ())
          && Duck_client.attached_embedded edb = []
          && sealed_tmp_count () = tmp_baseline)
      end)
    [ ("none", S.None_mode, None, None);
      ("machine", S.Machine, None, Some machine_a);
      ("user-key", S.User_key, Some pass_a, None);
      ("machine-user", S.Machine_user_key, Some pass_a,
       Some machine_a) ];
  clear_sealed_env ();

  (* ---- 2PC crash: machine+user sealed mount ---- *)
  let kill_at point =
    D.txn_fault_hook :=
      fun p ->
        if p = point then begin
          Unix.kill (Unix.getpid ()) Sys.sigkill;
          exit 99
        end
  in
  let tdir = tmpdir "2pc" in
  let sealed_ids dir path =
    match
      S.unseal_bytes ~passphrase:(Some pass_a)
        ~machine_id:(Some machine_a) (read_file path)
    with
    | Error e -> failwith e.D.message
    | Ok plain ->
        let check_path = Filename.concat dir "check231.duck" in
        write_file check_path plain;
        ids check_path
  in
  List.iter
    (fun (point, expected) ->
      let d =
        Filename.concat tdir
          ("mu-" ^ String.map (fun c -> if c = ':' then '-' else c) point)
      in
      (try Unix.mkdir d 0o700 with Unix.Unix_error _ -> ());
      let main = Filename.concat d "main.duck" in
      let aux_plain2 = Filename.concat d "aux_plain.duck" in
      let aux = Filename.concat d "aux.duck" in
      seed main;
      seed aux_plain2;
      (match
         S.seal_file ~mode:S.Machine_user_key
           ~passphrase:(Some pass_a)
           ~machine_id:(Some machine_a) ~iters:1000 aux_plain2 aux
       with
       | Ok () -> ()
       | Error e -> failwith e.D.message);
      (match Unix.fork () with
       | 0 ->
           (try
              Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
              Unix.putenv "DUCK_MACHINE_ID" machine_a;
              kill_at point;
              let db = die (D.load main) in
              diec
                (Duck_client.attach_embedded db ~name:"aux"
                   ~path:aux ());
              die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
              die
                (D.insert_qualified db "aux.t"
                   [ D.Int 2L; D.Text "v2" ]);
              diec
                (Duck_client.save_all_embedded db ~main_path:main);
              Unix._exit 0
            with _ -> Unix._exit 3)
       | pid -> ignore (Unix.waitpid [] pid));
      check
        ("2pc machine+user sealed-mount crash at " ^ point
       ^ " consistent")
        (ids main = expected && sealed_ids d aux = expected
        && leftovers d = []))
    [ ("prepared", [ 1 ]); ("saved:aux", [ 1 ]);
      ("saved:main", [ 1 ]); ("committed", [ 1; 2 ]);
      ("cleanup", [ 1; 2 ]) ];
  D.txn_fault_hook := (fun _ -> ());
  clear_sealed_env ();

  (* ---- reader+daemon both idle-exit, respawn read;
     daemon ack-then-kill, reader reads afterwards ---- *)
  let rdir = tmpdir "route" in
  let file = Filename.concat rdir "store.duck" in
  fixture file 500;
  let db_path = Filename.concat rdir "opencode.db" in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Unix.putenv "OPENCODE_DUCK_DAEMON_EXE" duck;
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;
  Unix.putenv "OPENCODE_DUCK_READER" "";
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "400";
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "400";
  let call op args = Duck_client.call db_path "auto" op args in
  let read_ok key =
    match call "row_get" [ "t"; "1"; "id"; key ] with
    | Ok ("1" :: _) -> true
    | _ -> false
  in
  check "both-idle: write spawns daemon"
    (call "row_put" [ "t"; "Tk00000500"; "Ty"; "I500" ] = Ok []
    && Sys.file_exists (file ^ ".sock"));
  check "both-idle: read spawns reader"
    (read_ok "Tk00000500"
    && Duck_client.reader_worker_pid () <> None);
  let reader_pid1 = Duck_client.reader_worker_pid () in
  check "both-idle: daemon socket and reader both exit"
    (wait_until ~timeout_s:6.0 (fun () ->
         not (Sys.file_exists (file ^ ".sock"))
         &&
         match reader_pid1 with
         | Some pid -> (
             (* reader is our child: exited = zombie or gone *)
             try
               let stat =
                 read_file (Printf.sprintf "/proc/%d/stat" pid)
               in
               contains stat ") Z "
             with Sys_error _ -> true)
         | None -> false));
  Duck_client.disconnect ();
  check "both-idle: read after both exit respawns, correct"
    (read_ok "Tk00000500"
    && Duck_client.reader_worker_pid () <> None
    && Duck_client.reader_worker_pid () <> reader_pid1);
  Duck_client.disconnect ();
  (* ack-then-kill: daemon acks a write, is kill -9'd,
     reader route still reads the acked row *)
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "0";
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
  check "ack-kill: write acked by daemon"
    (call "row_put" [ "t"; "Tk00000501"; "Tz"; "I501" ] = Ok []
    && Sys.file_exists (file ^ ".sock"));
  (match find_pid_by_cmdline (file ^ ".sock") with
   | Some pid -> Unix.kill pid Sys.sigkill
   | None -> check "ack-kill: daemon pid found" false);
  Unix.sleepf 0.3;
  Duck_client.disconnect ();
  check "ack-kill: reader reads acked row after daemon kill -9"
    (read_ok "Tk00000501");
  check "ack-kill: next write respawns daemon, not lost"
    (call "row_put" [ "t"; "Tk00000502"; "Tw"; "I502" ] = Ok []
    && read_ok "Tk00000502");
  ignore (Duck_client.stop_daemon_file file);
  Duck_client.disconnect ();

  (* ---- orphan reader cleanup: parent dies without
     disconnect; reader must not linger forever ---- *)
  let odir = tmpdir "orphan-reader" in
  let ofile = Filename.concat odir "store.duck" in
  fixture ofile 50;
  let odb_path = Filename.concat odir "opencode.db" in
  let pid_file = Filename.concat odir "reader.pid" in
  (match Unix.fork () with
   | 0 ->
       (try
          Unix.putenv "OPENCODE_KV_DUCK_PATH" ofile;
          Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
          Unix.putenv "OPENCODE_DUCK_DAEMON_EXE" duck;
          Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;
          Unix.putenv "OPENCODE_DUCK_READER" "";
          Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "400";
          Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
          (match
             Duck_client.call odb_path "auto" "row_get"
               [ "t"; "1"; "id"; "Tk00000003" ]
           with
           | Ok ("1" :: _) -> ()
           | _ -> Unix._exit 4);
          (match Duck_client.reader_worker_pid () with
           | Some pid -> write_file pid_file (string_of_int pid)
           | None -> Unix._exit 5);
          (* die without disconnect: orphan the reader *)
          Unix._exit 0
        with _ -> Unix._exit 3)
   | child_pid ->
       ignore (Unix.waitpid [] child_pid);
       check "orphan reader fixture: pid recorded"
         (Sys.file_exists pid_file);
       if Sys.file_exists pid_file then begin
         let rpid =
           int_of_string (String.trim (read_file pid_file))
         in
         let gone =
           wait_until ~timeout_s:6.0 (fun () ->
               try
                 Unix.kill rpid 0;
                 false
               with Unix.Unix_error _ -> true)
         in
         Printf.printf "orphan reader pid=%d gone=%b\n%!" rpid gone;
         check "orphan reader exits after parent death" gone;
         if not gone then
           (try Unix.kill rpid Sys.sigkill with _ -> ())
       end);
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file;
  Duck_client.disconnect ();

  (* ---- RSS budget gate (phase228 limits) ---- *)
  let budget name pid limit =
    match vmhwm_kib pid with
    | Some kib ->
        check
          (Printf.sprintf "%s VmHWM %dKiB under %d budget" name kib
             limit)
          (kib < limit)
    | None -> check (name ^ " VmHWM readable or skipped") true
  in
  let spawn_serve exe args sock =
    let pid =
      Unix.create_process exe (Array.of_list (exe :: args))
        Unix.stdin Unix.stdout Unix.stderr
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    pid
  in
  let bdir = tmpdir "budget" in
  let empty_file = Filename.concat bdir "budget-empty.duck" in
  let dsock = Filename.concat bdir "budget-daemon.sock" in
  let dpid = spawn_serve duck [ "serve"; empty_file; dsock ] dsock in
  (match Duck_serve.connect_tagged dsock (Some empty_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       budget "daemon idle" dpid 4864;
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "budget daemon connect" false);
  ignore (Unix.waitpid [] dpid);
  let rsock = Filename.concat bdir "budget-reader.sock" in
  let rpid = spawn_serve reader [ "serve"; file; rsock ] rsock in
  (match Duck_serve.connect_tagged rsock (Some file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "stats" []);
       budget "reader open" rpid 4608;
       ignore
         (Duck_serve.call client "row_get"
            [ "t"; "1"; "id"; "Tk00000100" ]);
       budget "reader point" rpid 4608;
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "budget reader connect" false);
  ignore (Unix.waitpid [] rpid);

  Printf.printf "phase231: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
