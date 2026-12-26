(* Phase 230: remaining-completion matrix expansion.

   Memory守成 and the lion default-switch conditions
   landed in phase228/229; this phase expands the
   remaining completion items with measured readings,
   no product-code change expected:
   - real-shape differential, expanded: 16 realistic
     tables x 160 rows (8 cols) + FK child / WITHOUT
     ROWID composite / AUTOINCREMENT / CHECK+DEFAULT
     tables, sqlite import -> duck -> sqlite export,
     per-table quote-dump cell equality, index name
     set, aggregate queries, integrity/FK checks.
   - FTS corpus, expanded: 600-doc porter unicode61
     rd2 corpus, 20 queries vs sqlite FTS5 bm25 same
     order+score (weights 2.0/1.0); 240-doc ascii
     corpus, 6 queries same order+score.
   - sealed / attach / 2PC regression matrix: four
     seal modes round trip + wrong-factor unified
     refusal; attach matrix (plain/sealed/readonly/
     wrong-key/tampered/detach cleanup); three-file
     2PC crash at all eight protocol points; sealed
     mount 2PC crash at saved/committed points.
   - reader/daemon idle + crash matrix: reader idle
     exit respawn, double reader kill, reader=off,
     corrupt reader fallback; daemon double idle-exit
     respawn cycle, daemon kill -9 respawn, attached
     schema pins daemon, open transaction pins the
     connection past the idle bound.
   - lion ordering merged in: (1) session-generated
     content DB differential (synthetic realistic
     sessions via store APIs, no model, no real db);
     (2) orphan daemon cleanup matrix (parent death,
     lock refusal, takeover, stop cleanup, stale
     socket); (3) Windows/macOS CI smoke plan is
     docs-only here (Linux verified only).  Plus
     fsync order audit (static sites + ack-then-kill),
     public-shape FTS corpus, multi-machine and
     geopoly labels pinned in docs.
   - packaging + docs收口 checklist (static): stage
     guard four binaries + no bundled sqlite3,
     package.json bin entries, duck/duck-reader ELF
     ET_DYN (PIE), DUCK-DB.md honest-bound phrases.
     The full release build smoke is run outside the
     test (release/build.sh) and recorded in docs.
   Synthetic data and synthetic factors only; never
   touches a real opencode.db or real keys.  Needs
   binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase230.exe *)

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
      (Printf.sprintf "duck230-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-230"
let pass_b = "synthetic-passphrase-beta-230"
let machine_a = "synthetic-machine-alpha-230"
let machine_b = "synthetic-machine-beta-230"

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

  (* ---- packaging + docs收口 checklist (static) ---- *)
  let build_sh = read_file (Filename.concat root "release/build.sh") in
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
      ("build.sh package.json bin duck",
       contains build_sh "\"duck\": \"./bin/$duck_installed\"");
      ("build.sh package.json bin duck-reader",
       contains build_sh
         "\"duck-reader\": \"./bin/$reader_installed\"");
      ("build.sh package.json bin opencode+sqrequest",
       contains build_sh "\"opencode\":"
       && contains build_sh "\"sqrequest\":");
      ("DUCK-DB.md has phase229 section",
       contains duck_doc "第二百二十九阶段");
      ("DUCK-DB.md honest bound: real db differential unverified",
       contains duck_doc "真实 opencode.db 本体差分");
      ("DUCK-DB.md honest bound: lion gate not claimed",
       contains duck_doc "不声称" && contains duck_doc "lion");
      ("DUCK-DB.md daemon-alone bound kept",
       contains duck_doc "不声称 daemon");
      ("DUCK-DB.md Windows/macOS CI smoke plan",
       contains duck_doc "Windows/macOS CI 冒烟方案");
      ("DUCK-DB.md Linux-only verified here",
       contains duck_doc "本机只验 Linux");
      ("DUCK-DB.md multi-machine sharing unsupported",
       contains duck_doc "多机共享同一库文件不支持");
      ("DUCK-DB.md geopoly experimental label",
       contains duck_doc "geopoly 实验性");
      ("DUCK-DB.md fsync order audit",
       contains duck_doc "fsync 顺序审计") ];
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
  (* fsync order audit (static): durability call sites
     exist in every write path family; the behavioural
     half (ack then kill -9, data present on reopen)
     is pinned in the orphan/daemon matrix below.
     Power-loss ordering itself is not testable here. *)
  let count_occurrences hay needle =
    let n = String.length hay and m = String.length needle in
    let rec go i acc =
      if i + m > n then acc
      else if String.sub hay i m = needle then go (i + m) (acc + 1)
      else go (i + 1) acc
    in
    go 0 0
  in
  List.iter
    (fun (label, file, floor) ->
      let src = read_file (Filename.concat root file) in
      let n = count_occurrences src "fsync" in
      Printf.printf "fsync audit %s: %d sites\n%!" label n;
      check ("fsync audit sites " ^ label) (n >= floor))
    [ ("duck_db", "lib/duck_db.ml", 20);
      ("duck_sealed", "lib/duck_sealed.ml", 5);
      ("duck_serve", "lib/duck_serve.ml", 1);
      ("sqlite_file", "lib/sqlite_file.ml", 3) ];

  (* ---- differential expansion: realistic shape ---- *)
  let ddir = tmpdir "diff" in
  let src = Filename.concat ddir "shape.db" in
  let tables =
    [ "project"; "session"; "message"; "part"; "todo";
      "permission"; "account"; "kv"; "workspace"; "space";
      "instruction"; "asset"; "event"; "migration";
      "session_message"; "credential_meta" ]
  in
  let rows_per = 160 in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  List.iteri
    (fun ti t ->
      Buffer.add_string buf
        (Printf.sprintf
           "CREATE TABLE %s(id TEXT PRIMARY KEY, parent TEXT, title TEXT, body TEXT, n INTEGER, score REAL, data BLOB, created INTEGER);\n\
            CREATE INDEX %s_parent ON %s(parent);\n\
            CREATE UNIQUE INDEX %s_pt ON %s(parent, title);\n\
            CREATE INDEX %s_partial ON %s(n) WHERE n >= 40;\n"
           t t t t t t t);
      if ti < 4 then
        Buffer.add_string buf
          (Printf.sprintf
             "CREATE INDEX %s_lower ON %s(lower(title));\n" t t);
      for i = 0 to rows_per - 1 do
        let parent =
          if i mod 23 = 0 then "NULL"
          else q (Printf.sprintf "p%02d" (i mod 17))
        in
        let data =
          if i mod 19 = 0 then "NULL"
          else
            Printf.sprintf "x'%02x%02xff10'" (i land 0xff) ti
        in
        Buffer.add_string buf
          (Printf.sprintf
             "INSERT INTO %s VALUES(%s,%s,%s,%s,%d,%.17g,%s,%d);\n"
             t
             (q (Printf.sprintf "%s-%04d" t i))
             parent
             (q (Printf.sprintf "Title %s %d café" t i))
             (q
                (Printf.sprintf "body %s %d 数据库 migration %s" t i
                   (String.make (i mod 97) 'y')))
             (i - 80)
             (float_of_int i *. 0.5 -. 13.25)
             data (1700000000 + i))
      done)
    tables;
  Buffer.add_string buf
    "CREATE TABLE child_fk(id INTEGER PRIMARY KEY, parent_id TEXT REFERENCES project(id), note TEXT);\n";
  for i = 0 to 99 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO child_fk VALUES(%d,%s,%s);\n" i
         (q (Printf.sprintf "project-%04d" (i mod rows_per)))
         (q (Printf.sprintf "note %d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE pair2(x TEXT, y INTEGER, v TEXT, PRIMARY KEY(x,y)) WITHOUT ROWID;\n";
  for i = 0 to 119 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO pair2 VALUES(%s,%d,%s);\n"
         (q (Printf.sprintf "x%02d" (i mod 12)))
         (i / 12)
         (q (Printf.sprintf "v%d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE autoinc(id INTEGER PRIMARY KEY AUTOINCREMENT, v TEXT);\n";
  for i = 0 to 79 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO autoinc(v) VALUES(%s);\n"
         (q (Printf.sprintf "a%d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE checked(id INTEGER PRIMARY KEY, n INTEGER CHECK(n>=0), s TEXT DEFAULT 'dflt');\n";
  for i = 0 to 59 do
    if i mod 3 = 0 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO checked(id,n) VALUES(%d,%d);\n" i i)
    else
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO checked VALUES(%d,%d,%s);\n"
           i i (q (Printf.sprintf "s%d" i)))
  done;
  Buffer.add_string buf "COMMIT;\n";
  ignore (run_sqlite src (Buffer.contents buf));
  let all_tables =
    tables @ [ "child_fk"; "pair2"; "autoinc"; "checked" ]
  in
  let cells =
    (List.length tables * rows_per * 8) + (100 * 3) + (120 * 3)
    + (80 * 2) + (60 * 3)
  in
  Printf.printf
    "differential shape: %d tables, %d cells\n%!"
    (List.length all_tables) cells;
  let dump db table =
    List.sort compare
      (lines_of
         (run_sqlite db
            (Printf.sprintf ".mode quote\nSELECT * FROM %s;\n"
               table)))
  in
  (match SF.import_to_duck src with
   | Error e -> check ("shape import: " ^ e) false
   | Ok (duck_db, report) ->
       if report.SF.ir_skipped <> [] then
         Printf.printf "shape skipped: %s\n%!"
           (String.concat "; " (List.map (fun (a,b) -> a ^ ":" ^ b) report.SF.ir_skipped));
       check
         "shape import: only sqlite_sequence internal skipped"
         (report.SF.ir_skipped
          = [ ("sqlite_sequence", "sqlite internal table") ]);
       (match SF.write_options_of_sqlite_file src with
        | Error e -> check ("shape options: " ^ e) false
        | Ok (options, _) -> (
            let exported = Filename.concat ddir "shape-out.db" in
            match
              SF.write_sqlite_file_with_options duck_db options
                exported
            with
            | Error e -> check ("shape export: " ^ e) false
            | Ok _ ->
                List.iter
                  (fun table ->
                    let a = dump src table in
                    let b = dump exported table in
                    if a <> b then
                      Printf.printf
                        "shape dump diff %s src=%d dst=%d\n%!"
                        table (List.length a) (List.length b);
                    check ("shape cell dump equal " ^ table) (a = b))
                  all_tables;
                let index_names db =
                  lines_of
                    (run_sqlite db
                       "SELECT name FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%' ORDER BY name;\n")
                in
                let ia = index_names src and ib = index_names exported in
                Printf.printf "shape indexes: src=%d dst=%d\n%!"
                  (List.length ia) (List.length ib);
                check "shape index name set equal" (ia = ib);
                List.iter
                  (fun (name, sql) ->
                    let a = run_sqlite src sql in
                    let b = run_sqlite exported sql in
                    check ("shape aggregate equal " ^ name) (a = b))
                  [ ("count-sum session",
                     "SELECT count(*), sum(n), min(score), max(created) FROM session;\n");
                    ("group parent message",
                     "SELECT parent, count(*) FROM message GROUP BY parent ORDER BY parent;\n");
                    ("join child_fk project",
                     "SELECT count(*) FROM child_fk JOIN project ON project.id=child_fk.parent_id;\n");
                    ("partial range part",
                     "SELECT count(*) FROM part WHERE n>=40;\n");
                    ("lower title todo",
                     "SELECT count(*) FROM todo WHERE lower(title) LIKE 'title todo 1%';\n") ];
                check "shape exported integrity ok"
                  (String.trim
                     (run_sqlite exported
                        "PRAGMA integrity_check;\n")
                   = "ok");
                check "shape exported autoinc next id continues"
                  (String.trim
                     (run_sqlite exported
                        "INSERT INTO autoinc(v) VALUES('next'); SELECT id FROM autoinc WHERE v='next';\n")
                   = "81");
                check "shape exported foreign_key_check empty"
                  (String.trim
                     (run_sqlite exported
                        "PRAGMA foreign_key_check;\n")
                   = ""))));

  (* ---- FTS corpus expansion ---- *)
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
  let porter_topics =
    [|
      "running databases migration compiler";
      "runs database migrations compiling";
      "runner relational parser parsing";
      "cache caching storage sessions";
      "query queries index indexes";
      "session messages token tokens";
      "café résumé naïve façade";
      "database systems handbook guide";
      "migration mixed running 12345";
      "plain ordinary cooking text";
      "the database migration database migration";
      "";
    |]
  in
  let porter_docs =
    List.init 600 (fun i ->
        let topic =
          porter_topics.(i mod Array.length porter_topics)
        in
        let reps = 1 + (i mod 9) in
        ( Printf.sprintf "doc-%03d" i,
          topic,
          String.concat " "
            (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d token%d" (i mod 17) i ))
  in
  fts_compare ~label:"porter600"
    ~tokenizer:"porter unicode61 remove_diacritics 2"
    ~docs:porter_docs
    ~queries:
      [ "running"; "run"; "databases"; "migration";
        "\"database migration\""; "databas*"; "title: running";
        "running OR cafe"; "database NOT migration";
        "database AND migration"; "(database OR cache) AND migration";
        "NEAR(database migration, 2)";
        "NEAR(running compiler, 4)"; "^running"; "cafe";
        "resume"; "12345"; "cach*"; "\"relational parser\"";
        "body: sessions" ];
  let ascii_topics =
    [|
      "alpha beta gamma delta";
      "beta gamma epsilon zeta";
      "alpha alpha beta theta";
      "gamma delta delta iota";
      "kappa lambda mu nu";
      "alpha omega beta omega";
    |]
  in
  let ascii_docs =
    List.init 240 (fun i ->
        let topic = ascii_topics.(i mod Array.length ascii_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "asc-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"ascii240" ~tokenizer:"ascii"
    ~docs:ascii_docs
    ~queries:
      [ "alpha"; "\"alpha beta\""; "alp*"; "alpha OR kappa";
        "alpha NOT omega"; "title: gamma" ];

  (* public-corpus shape (synthetic, written for this
     fixture; no third-party text): news/wiki-shaped
     documents with dateline/author/category tokens *)
  let public_topics =
    [|
      "city council approves transit budget officials said";
      "researchers publish climate study data analysis";
      "local team wins championship final match report";
      "museum opens exhibition of historical photographs";
      "farmers market expands weekend opening hours";
      "library announces summer reading program schedule";
      "engineers complete bridge inspection safety review";
      "festival organizers release concert lineup tickets";
    |]
  in
  let public_docs =
    List.init 300 (fun i ->
        let topic =
          public_topics.(i mod Array.length public_topics)
        in
        ( Printf.sprintf "pub-%03d" i,
          Printf.sprintf "%s category%d" topic (i mod 5),
          Printf.sprintf
            "dateline city%d author%d %s %s edition%d"
            (i mod 7) (i mod 11) topic topic i ))
  in
  fts_compare ~label:"public300"
    ~tokenizer:"porter unicode61 remove_diacritics 2"
    ~docs:public_docs
    ~queries:
      [ "council"; "\"transit budget\""; "climate OR museum";
        "title: festival"; "librar*"; "bridge NOT festival" ];

  (* ---- sealed modes matrix ---- *)
  let sdir = tmpdir "sealed" in
  let plain = Filename.concat sdir "plain.duck" in
  seed plain;
  let plain_bytes = read_file plain in
  List.iter
    (fun (label, mode, pass, mach, wrong_pass, wrong_mach) ->
      match
        S.seal_bytes ~mode ~passphrase:pass ~machine_id:mach
          ~iters:1000 plain_bytes
      with
      | Error e -> check ("seal mode " ^ label ^ ": " ^ e.D.message) false
      | Ok sealed ->
          check ("seal mode " ^ label ^ " is DUCKDB8 envelope")
            (String.length sealed >= 8
            && String.sub sealed 0 8 = "DUCKDB8\n");
          check
            ("seal mode " ^ label ^ " round trips byte-equal")
            (S.unseal_bytes ~passphrase:pass ~machine_id:mach sealed
             = Ok plain_bytes);
          if mode <> S.None_mode then
            check
              ("seal mode " ^ label
             ^ " wrong factor unified refusal")
              (unified_refusal
                 (S.unseal_bytes ~passphrase:wrong_pass
                    ~machine_id:wrong_mach sealed)))
    [ ("none", S.None_mode, None, None, None, None);
      ("machine", S.Machine, None, Some machine_a, None,
       Some machine_b);
      ("user-key", S.User_key, Some pass_a, None, Some pass_b,
       None);
      ("machine+user", S.Machine_user_key, Some pass_a,
       Some machine_a, Some pass_b, Some machine_a) ];
  (* tamper any sealed mode: unified refusal *)
  (match
     S.seal_bytes ~mode:S.User_key ~passphrase:(Some pass_a)
       ~machine_id:None ~iters:1000 plain_bytes
   with
   | Ok sealed ->
       let bytes = Bytes.of_string sealed in
       let last = Bytes.length bytes - 1 in
       Bytes.set bytes last
         (Char.chr (Char.code (Bytes.get bytes last) lxor 1));
       check "sealed tampered byte unified refusal"
         (unified_refusal
            (S.unseal_bytes ~passphrase:(Some pass_a)
               ~machine_id:None (Bytes.to_string bytes)))
   | Error _ -> check "sealed tamper fixture" false);

  (* ---- attach matrix (embedded) ---- *)
  let adir = tmpdir "attach" in
  let tmp_baseline = sealed_tmp_count () in
  let aux_plain = Filename.concat adir "aux_plain.duck" in
  seed aux_plain;
  let aux_sealed = Filename.concat adir "aux_sealed.duck" in
  (match
     S.seal_file ~mode:S.User_key ~passphrase:(Some pass_a)
       ~machine_id:None ~iters:1000 aux_plain aux_sealed
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  let edb = D.open_db () in
  die (D.create_table edb "t" [ "id"; "body" ]);
  check "attach plain mount"
    (Duck_client.attach_embedded edb ~name:"pm" ~path:aux_plain ()
     = Ok ()
    && Duck_client.detach_embedded edb ~name:"pm" = Ok ());
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  check "attach sealed mount, qualified read, detach cleans"
    (Duck_client.attach_embedded edb ~name:"aux" ~path:aux_sealed ()
     = Ok ()
    && (match
          Duck_client.list_rows_qualified_embedded edb "aux.t"
        with
        | Ok rows -> List.length rows = 1
        | Error _ -> false)
    && Duck_client.detach_embedded edb ~name:"aux" = Ok ()
    && sealed_tmp_count () = tmp_baseline);
  check "attach sealed mount readonly, detach cleans"
    (Duck_client.attach_embedded edb ~name:"aux" ~path:aux_sealed
       ~read_only:true ()
     = Ok ()
    && Duck_client.detach_embedded edb ~name:"aux" = Ok ()
    && sealed_tmp_count () = tmp_baseline);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_b;
  check "attach sealed mount wrong key unified refusal, no mount"
    (unified_refusal
       (Duck_client.attach_embedded edb ~name:"aux"
          ~path:aux_sealed ())
    && Duck_client.attached_embedded edb = []
    && sealed_tmp_count () = tmp_baseline);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let aux_tampered = Filename.concat adir "aux_tampered.duck" in
  let tbytes = Bytes.of_string (read_file aux_sealed) in
  let tlast = Bytes.length tbytes - 1 in
  Bytes.set tbytes tlast
    (Char.chr (Char.code (Bytes.get tbytes tlast) lxor 1));
  write_file aux_tampered (Bytes.to_string tbytes);
  check "attach tampered sealed mount unified refusal, no mount"
    (unified_refusal
       (Duck_client.attach_embedded edb ~name:"aux"
          ~path:aux_tampered ())
    && Duck_client.attached_embedded edb = []
    && sealed_tmp_count () = tmp_baseline);
  check "attach missing plain mount creates and detaches"
    (let fresh = Filename.concat adir "fresh.duck" in
     Duck_client.attach_embedded edb ~name:"fresh" ~path:fresh ()
     = Ok ()
     && Duck_client.detach_embedded edb ~name:"fresh" = Ok ()
     && Sys.file_exists fresh);
  clear_sealed_env ();

  (* ---- 2PC crash matrix: three files, all points ---- *)
  let kill_at point =
    D.txn_fault_hook :=
      fun p ->
        if p = point then begin
          Unix.kill (Unix.getpid ()) Sys.sigkill;
          exit 99
        end
  in
  let crash_commit3 ~main ~mounts ~point =
    match Unix.fork () with
    | 0 ->
        (try
           kill_at point;
           let db = die (D.load main) in
           List.iter
             (fun (name, path) ->
               die (D.attach_db db ~name ~path ()))
             mounts;
           die (D.insert db "t" [ D.Int 2L; D.Text "v2" ]);
           List.iter
             (fun (name, _) ->
               die
                 (D.insert_qualified db (name ^ ".t")
                    [ D.Int 2L; D.Text "v2" ]))
             mounts;
           diec (Duck_client.save_all_embedded db ~main_path:main);
           Unix._exit 0
         with _ -> Unix._exit 3)
    | pid -> ignore (Unix.waitpid [] pid)
  in
  let tdir = tmpdir "2pc" in
  let sub name =
    let d = Filename.concat tdir name in
    (try Unix.mkdir d 0o700 with Unix.Unix_error _ -> ());
    d
  in
  List.iteri
    (fun i (point, expected) ->
      let d = sub ("crash" ^ string_of_int i) in
      let main = Filename.concat d "main.duck" in
      let aux = Filename.concat d "aux.duck" in
      let aux2 = Filename.concat d "aux2.duck" in
      seed main;
      seed aux;
      seed aux2;
      crash_commit3 ~main
        ~mounts:[ ("aux", aux); ("aux2", aux2) ] ~point;
      check
        ("2pc three-file crash at " ^ point ^ " consistent")
        (ids main = expected && ids aux = expected
        && ids aux2 = expected && leftovers d = []))
    [ ("preparing", [ 1 ]); ("backup:aux", [ 1 ]);
      ("backup:aux2", [ 1 ]); ("backup:main", [ 1 ]);
      ("prepared", [ 1 ]); ("saved:aux", [ 1 ]);
      ("saved:aux2", [ 1 ]); ("saved:main", [ 1 ]);
      ("committed", [ 1; 2 ]); ("cleanup", [ 1; 2 ]) ];
  (* sealed mount 2PC crash points *)
  let sealed_ids dir path =
    match
      S.unseal_bytes ~passphrase:(Some pass_a) ~machine_id:None
        (read_file path)
    with
    | Error e -> failwith e.D.message
    | Ok plain ->
        let check_path = Filename.concat dir "check230.duck" in
        write_file check_path plain;
        ids check_path
  in
  List.iter
    (fun (point, expected) ->
      let d =
        sub
          ("sealedmount"
          ^ String.map (fun c -> if c = ':' then '-' else c) point)
      in
      let main = Filename.concat d "main.duck" in
      let aux_plain2 = Filename.concat d "aux_plain.duck" in
      let aux = Filename.concat d "aux.duck" in
      seed main;
      seed aux_plain2;
      (match
         S.seal_file ~mode:S.User_key
           ~passphrase:(Some pass_a) ~machine_id:None ~iters:1000
           aux_plain2 aux
       with
       | Ok () -> ()
       | Error e -> failwith e.D.message);
      (match Unix.fork () with
       | 0 ->
           (try
              Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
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
        ("2pc sealed-mount crash at " ^ point ^ " consistent")
        (ids main = expected && sealed_ids d aux = expected
        && leftovers d = []))
    [ ("prepared", [ 1 ]); ("saved:aux", [ 1 ]);
      ("saved:main", [ 1 ]); ("committed", [ 1; 2 ]) ];
  D.txn_fault_hook := (fun _ -> ());
  clear_sealed_env ();


  (* ---- lion 1: session-generated content DB differential ----
     A content-bearing database generated through the
     product store APIs (create_session + append_message
     user/assistant turns + instruction state), i.e. the
     shape ococ itself writes, then duck -> sqlite export
     -> sqlite re-import -> duck, per-table cell equality.
     Honest bound: the session content is synthetic
     realistic-shape data generated in-process; no free
     model was run and no real opencode.db was touched,
     so this is not the real-database differential. *)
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
       (Sqlite_store.upsert_project store ~id:"prj230"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj230"; directory = gdir;
      slug = "p230"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 40 in
  let msgs_per = 6 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses230-%03d" i in
    let session =
      get_ok
        (Sqlite_store.create_session store ~id:sid
           ~agent:"build"
           ~title:(Printf.sprintf "数据库 migration session %d" i)
           ~location:glocation ())
    in
    ignore session;
    for m = 0 to msgs_per - 1 do
      let text =
        Printf.sprintf
          "turn %d of session %d: database migration compiler cache 数据库迁移 %s"
          m i (String.make (m * 37 mod 211) 'z')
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

  (* ---- reader/daemon idle + crash matrix ---- *)
  let rdir = tmpdir "route" in
  let file = Filename.concat rdir "store.duck" in
  fixture file 500;
  let db_path = Filename.concat rdir "opencode.db" in
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Unix.putenv "OPENCODE_DUCK_DAEMON_EXE" duck;
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;
  Unix.putenv "OPENCODE_DUCK_READER" "";
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "0";
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
  let call op args = Duck_client.call db_path "auto" op args in
  let read_ok key =
    match call "row_get" [ "t"; "1"; "id"; key ] with
    | Ok ("1" :: _) -> true
    | _ -> false
  in
  check "reader first read, no daemon"
    (read_ok "Tk00000003"
    && not (Sys.file_exists (file ^ ".sock"))
    && Duck_client.reader_worker_pid () <> None);
  (* double reader kill *)
  for round = 1 to 2 do
    (match Duck_client.reader_worker_pid () with
     | Some pid -> Unix.kill pid Sys.sigkill
     | None -> ());
    Unix.sleepf 0.1;
    check
      (Printf.sprintf "reader kill round %d: read not lost" round)
      (read_ok "Tk00000003"
      && Duck_client.reader_worker_pid () <> None)
  done;
  (* reader idle exit respawn *)
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "300";
  check "reader idle: first read" (read_ok "Tk00000003");
  let idle_pid = Duck_client.reader_worker_pid () in
  Unix.sleepf 0.8;
  check "reader idle exit then respawn: read correct, new pid"
    (read_ok "Tk00000003"
    &&
    match (idle_pid, Duck_client.reader_worker_pid ()) with
    | Some a, Some b -> a <> b
    | _ -> false);
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_READER_IDLE_MS" "0";
  (* reader=off: daemon answers *)
  Unix.putenv "OPENCODE_DUCK_READER" "off";
  check "reader=off: read via daemon, no worker"
    (read_ok "Tk00000003"
    && Duck_client.reader_worker_pid () = None
    && Sys.file_exists (file ^ ".sock"));
  Duck_client.disconnect ();
  ignore (Duck_client.stop_daemon_file file);
  Unix.putenv "OPENCODE_DUCK_READER" "";
  (* corrupt reader exe: fallback + log *)
  let bad_reader = Filename.concat rdir "bad-reader" in
  write_file bad_reader "#!/bin/sh\nexit 3\n";
  Unix.chmod bad_reader 0o755;
  Unix.putenv "OPENCODE_DUCK_READER_EXE" bad_reader;
  check "corrupt reader: read correct via daemon fallback"
    (read_ok "Tk00000003"
    && contains (Duck_client.reader_route_state ()) "fallback");
  Duck_client.disconnect ();
  ignore (Duck_client.stop_daemon_file file);
  Unix.putenv "OPENCODE_DUCK_READER_EXE" reader;

  (* daemon double idle-exit respawn cycle *)
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "400";
  for round = 1 to 2 do
    let key = Printf.sprintf "Tk%08d" (500 + round) in
    check
      (Printf.sprintf "daemon idle cycle %d: write spawns" round)
      (call "row_put" [ "t"; key; "Ty"; "I1" ] = Ok []
      && Sys.file_exists (file ^ ".sock"));
    check
      (Printf.sprintf "daemon idle cycle %d: idle exits" round)
      (wait_until ~timeout_s:5.0 (fun () ->
           not (Sys.file_exists (file ^ ".sock"))));
    check
      (Printf.sprintf
         "daemon idle cycle %d: read-your-writes after exit" round)
      (read_ok key)
  done;
  (* attached schema pins daemon past idle bound *)
  let aux2 = Filename.concat rdir "aux2.duck" in
  seed aux2;
  check "daemon attach for pin test"
    (call "attach" [ "aux"; aux2 ] = Ok []
    && Sys.file_exists (file ^ ".sock"));
  Unix.sleepf 1.2;
  check "attached schema pins daemon (socket survives idle bound)"
    (Sys.file_exists (file ^ ".sock"));
  check "daemon detach releases pin"
    (call "detach" [ "aux" ] = Ok []);
  check "daemon idle-exits after detach"
    (wait_until ~timeout_s:5.0 (fun () ->
         not (Sys.file_exists (file ^ ".sock"))));
  (* open transaction pins connection past idle bound *)
  check "txn begin spawns daemon"
    (call "begin" [] = Ok [] && Sys.file_exists (file ^ ".sock"));
  Unix.sleepf 1.2;
  check "txn put after idle bound still on same daemon"
    (call "row_put" [ "t"; "Tk00000999"; "Tz"; "I999" ] = Ok []);
  check "txn commit after idle bound" (call "commit" [] = Ok []);
  check "txn write visible after commit" (read_ok "Tk00000999");
  ignore (Duck_client.stop_daemon_file file);
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
  (* daemon kill -9 respawn *)
  check "daemon respawn for kill test"
    (call "row_put" [ "t"; "Tk00001000"; "Ty"; "I1000" ] = Ok []
    && Sys.file_exists (file ^ ".sock"));
  (match find_pid_by_cmdline (file ^ ".sock") with
   | Some pid -> Unix.kill pid Sys.sigkill
   | None -> check "daemon pid found for kill" false);
  Unix.sleepf 0.2;
  check "daemon kill -9: next write respawns, not lost"
    (call "row_put" [ "t"; "Tk00001001"; "Tz"; "I1001" ] = Ok []);
  check "daemon kill -9: both writes readable"
    (read_ok "Tk00001000" && read_ok "Tk00001001");
  ignore (Duck_client.stop_daemon_file file);
  Duck_client.disconnect ();


  (* ---- lion 2: orphan daemon cleanup matrix ----
     Parent dies, daemon survives as an orphan holding
     the serve lock + socket: a new client must detect
     and take over the live orphan (identify-checked
     reuse), a second serve on the same file must be
     refused by the lock, stop must clean the orphan
     up (socket gone, lock released), and a stale
     socket left by kill -9 must not block respawn.
     Ack-then-kill also pins the behavioural half of
     the fsync audit: an acked write survives daemon
     kill -9 and is present on reopen. *)
  let odir = tmpdir "orphan" in
  let ofile = Filename.concat odir "store.duck" in
  fixture ofile 50;
  let odb_path = Filename.concat odir "opencode.db" in
  let osock = ofile ^ ".sock" in
  let pid_file = Filename.concat odir "daemon.pid" in
  (match Unix.fork () with
   | 0 ->
       (try
          let dpid =
            Unix.create_process duck
              [| duck; "serve"; ofile; osock |]
              Unix.stdin Unix.stdout Unix.stderr
          in
          write_file pid_file (string_of_int dpid);
          Unix.sleepf 30.0;
          Unix._exit 0
        with _ -> Unix._exit 3)
   | parent_pid ->
       check "orphan fixture: daemon socket appears"
         (wait_until (fun () ->
              Sys.file_exists osock && Sys.file_exists pid_file));
       let daemon_pid =
         int_of_string (String.trim (read_file pid_file))
       in
       Unix.kill parent_pid Sys.sigkill;
       ignore (Unix.waitpid [] parent_pid);
       Unix.sleepf 0.3;
       let ppid =
         try
           let status =
             read_file
               (Printf.sprintf "/proc/%d/status" daemon_pid)
           in
           lines_of status
           |> List.find_map (fun line ->
                  if contains line "PPid:" then
                    match
                      String.split_on_char '\t' line
                      |> List.filter (fun x -> x <> "")
                    with
                    | _ :: n :: _ -> int_of_string_opt (String.trim n)
                    | _ -> None
                  else None)
         with Sys_error _ -> None
       in
       Printf.printf "orphan daemon pid=%d ppid=%s (dead parent %d)\n%!"
         daemon_pid
         (match ppid with Some n -> string_of_int n | None -> "?")
         parent_pid;
       check "orphan daemon survives parent death, reparented"
         (ppid <> None && ppid <> Some parent_pid
         && Sys.file_exists osock);
       (* second serve on same file refused by serve lock *)
       let sock2 = Filename.concat odir "second.sock" in
       let second_pid =
         Unix.create_process duck
           [| duck; "serve"; ofile; sock2 |]
           Unix.stdin Unix.stdout Unix.stderr
       in
       let second_exited =
         wait_until ~timeout_s:3.0 (fun () ->
             match Unix.waitpid [ Unix.WNOHANG ] second_pid with
             | 0, _ -> false
             | _, Unix.WEXITED rc -> rc <> 0
             | _, _ -> true)
       in
       if not second_exited then
         (try Unix.kill second_pid Sys.sigkill with _ -> ());
       check "second serve on orphan-held file refused (lock)"
         second_exited;
       (* client takeover of the live orphan *)
       Unix.putenv "OPENCODE_KV_DUCK_PATH" ofile;
       Unix.putenv "OPENCODE_DUCK_DAEMON_IDLE_MS" "0";
       Duck_client.disconnect ();
       let ocall op args =
         Duck_client.call odb_path "auto" op args
       in
       check "client takes over orphan daemon, write acked"
         (ocall "row_put" [ "t"; "Tk00000050"; "Ty"; "I50" ]
          = Ok []);
       check "orphan takeover read-your-writes"
         (match ocall "row_get" [ "t"; "1"; "id"; "Tk00000050" ] with
          | Ok ("1" :: _) -> true
          | _ -> false);
       (* stop cleans the orphan: socket gone, process gone *)
       ignore (Duck_client.stop_daemon_file ofile);
       Duck_client.disconnect ();
       check "stop cleans orphan (socket gone, process exits)"
         (wait_until ~timeout_s:4.0 (fun () ->
              not (Sys.file_exists osock)
              &&
              try
                Unix.kill daemon_pid 0;
                false
              with Unix.Unix_error _ -> true));
       (* acked write survives; fresh daemon respawns on
          the released lock *)
       check "acked orphan write present after cleanup + respawn"
         (match ocall "row_get" [ "t"; "1"; "id"; "Tk00000050" ] with
          | Ok ("1" :: _) -> true
          | _ -> false);
       (* stale socket after kill -9 does not block respawn *)
       check "write before stale-socket kill acked"
         (ocall "row_put" [ "t"; "Tk00000051"; "Tz"; "I51" ]
          = Ok []);
       (match find_pid_by_cmdline osock with
        | Some pid -> Unix.kill pid Sys.sigkill
        | None -> check "daemon pid found for stale test" false);
       Unix.sleepf 0.3;
       Printf.printf "stale socket present after kill: %b\n%!"
         (Sys.file_exists osock);
       check "stale socket: next write respawns, acked data kept"
         (ocall "row_put" [ "t"; "Tk00000052"; "Tw"; "I52" ]
          = Ok []
         &&
         match ocall "row_get" [ "t"; "1"; "id"; "Tk00000051" ] with
         | Ok ("1" :: _) -> true
         | _ -> false);
       ignore (Duck_client.stop_daemon_file ofile);
       Duck_client.disconnect ());

  Printf.printf "phase230: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
