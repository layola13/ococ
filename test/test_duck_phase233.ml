(* Phase 233: expansion round 4 (differential/matrix/docs/
   packaging/budget).

   No product-code change; measured readings:
   - CI draft still NOT RUN (static pin); Windows/macOS
     remain UNVERIFIED.
   - differential round 4, new shapes: composite FK with
     ON DELETE CASCADE / ON UPDATE SET NULL, STRICT table,
     STORED generated column, DEFAULT expressions,
     CHECK IN-list, COLLATE RTRIM; two import/export
     rounds, per-table quote dump equality (shape losses
     pinned exactly where observed).
   - generated-store differential expanded again: 100
     sessions x 12 messages, 33 tables cell equality.
     Synthetic only; not the real-database differential.
   - FTS trigram + porter NEAR/phrase + unicode61 with
     non-default bm25 weights (3.0/0.5) vs sqlite FTS5.
   - CLI matrix: integrity-check/backup/vacuum/checkpoint/
     pragma/analyze/reindex/dump/import/seal/unseal/
     sealed-info/stop on synthetic files.
   - RSS budget gate re-measured (phase228 limits).
   Synthetic data only.  Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase233.exe *)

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
      (Printf.sprintf "duck233-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-233"
let pass_b = "synthetic-passphrase-beta-233"
let machine_a = "synthetic-machine-alpha-233"
let machine_b = "synthetic-machine-beta-233"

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

  (* ---- CI draft: landed as file, NOT RUN, manual only ---- *)
  let ci =
    read_file
      (Filename.concat root ".github/workflows/duck-ci-draft.yml")
  in
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  List.iter
    (fun (name, cond) -> check ("ci-draft: " ^ name) cond)
    [ ("marked DRAFT NOT RUN", contains ci "DRAFT — NOT RUN");
      ("never executed stated", contains ci "NEVER been executed");
      ("workflow_dispatch trigger", contains ci "workflow_dispatch:");
      ( "no push trigger line",
        not (contains ci "\n  push:") );
      ( "no pull_request trigger line",
        not (contains ci "\n  pull_request:") );
      ("windows runner in matrix", contains ci "windows-latest");
      ("macos runner in matrix", contains ci "macos-latest");
      ("ubuntu runner in matrix", contains ci "ubuntu-22.04");
      ("ocaml 4.14.1 pin", contains ci "ocaml-compiler: 4.14.1");
      ("builds opencode", contains ci "bin/main.exe");
      ("builds duck", contains ci "bin/duck_main.exe");
      ("builds duck-reader", contains ci "bin/duck_reader_main.exe");
      ("builds sqrequest", contains ci "sqrequest/sqrequest.exe");
      ("smoke --version", contains ci "--version");
      ("basic read/write session list",
       contains ci "session list");
      ("isolated HOME", contains ci "duck-home");
      ("win/mac unverified stated in draft",
       contains ci "UNVERIFIED");
      ("docs phase232 section present",
       contains duck_doc "第二百三十二阶段");
      ("docs honest bound real db",
       contains duck_doc "真实 opencode.db 本体差分");
      ("docs honest bound lion gate",
       contains duck_doc "不声称" && contains duck_doc "lion");
      ("docs geopoly experimental",
       contains duck_doc "geopoly 实验性");
      ("docs multi-machine unsupported",
       contains duck_doc "多机共享同一库文件不支持") ];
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


  (* ---- differential round 4: new shapes ---- *)
  let ddir = tmpdir "diff4" in
  let src = Filename.concat ddir "shapes4.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  Buffer.add_string buf
    "CREATE TABLE cparent(a TEXT, b INTEGER, note TEXT, PRIMARY KEY(a,b));\n\
     CREATE TABLE cchild(id INTEGER PRIMARY KEY, pa TEXT, pb INTEGER, val TEXT, FOREIGN KEY(pa,pb) REFERENCES cparent(a,b) ON DELETE CASCADE ON UPDATE SET NULL);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO cparent VALUES(%s,%d,%s);\n"
         (q (Printf.sprintf "grp%02d" (i mod 12))) i
         (q (Printf.sprintf "父 %d café" i)))
  done;
  for i = 0 to 239 do
    let p = i mod 60 in
    if i mod 17 = 0 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO cchild VALUES(%d,NULL,NULL,%s);\n" i
           (q "orphan-null"))
    else
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO cchild VALUES(%d,%s,%d,%s);\n"
           i (q (Printf.sprintf "grp%02d" (p mod 12))) p
           (q (Printf.sprintf "子 %d 🚀" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE strict_t(id INTEGER PRIMARY KEY, name TEXT, score REAL, n INTEGER) STRICT;\n";
  for i = 0 to 119 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO strict_t VALUES(%d,%s,%.17g,%d);\n" i
         (q (Printf.sprintf "strict-%d" i))
         (float_of_int i *. 0.5) (i * 7 - 200))
  done;
  Buffer.add_string buf
    "CREATE TABLE gen_t(id INTEGER PRIMARY KEY, base INTEGER, doubled INTEGER GENERATED ALWAYS AS (base*2) STORED, label TEXT GENERATED ALWAYS AS ('n=' || base) STORED);\n";
  for i = 0 to 119 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO gen_t(id,base) VALUES(%d,%d);\n"
         i (i - 60))
  done;
  Buffer.add_string buf
    "CREATE TABLE dflt(id INTEGER PRIMARY KEY, kind TEXT CHECK(kind IN ('alpha','beta','gamma')), created TEXT DEFAULT '2026-01-01', amount INTEGER DEFAULT (42), ratio REAL DEFAULT (1.5), code TEXT COLLATE RTRIM);\n";
  for i = 0 to 179 do
    let kind = [| "alpha"; "beta"; "gamma" |].(i mod 3) in
    if i mod 4 = 0 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO dflt(id,kind,code) VALUES(%d,%s,%s);\n" i
           (q kind) (q (Printf.sprintf "code%d   " i)))
    else
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO dflt VALUES(%d,%s,%s,%d,%.17g,%s);\n" i
           (q kind)
           (q (Printf.sprintf "2026-12-%02d" (1 + (i mod 28))))
           (i * 3) (float_of_int i /. 8.0)
           (q (Printf.sprintf "code%d" i)))
  done;
  Buffer.add_string buf
    "CREATE INDEX cchild_parent ON cchild(pa,pb);\n\
     CREATE INDEX dflt_kind_amount ON dflt(kind, amount DESC);\n\
     CREATE INDEX strict_score ON strict_t(score);\n";
  Buffer.add_string buf "COMMIT;\n";
  ignore (run_sqlite src (Buffer.contents buf));
  let tables4 = [ "cparent"; "cchild"; "strict_t"; "gen_t"; "dflt" ] in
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
  let schema_of db table =
    run_sqlite db
      (Printf.sprintf
         "SELECT sql FROM sqlite_master WHERE name=%s;\n" (q table))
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
                   tables4;
                 check (label ^ " index names equal")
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
  let out1 = Filename.concat ddir "shapes4-out1.db" in
  let out2 = Filename.concat ddir "shapes4-out2.db" in
  roundtrip ~label:"shapes4 round1" src out1;
  roundtrip ~label:"shapes4 round2" out1 out2;
  Printf.printf "shapes4 src cchild schema: %s\n%!"
    (schema_of src "cchild");
  Printf.printf "shapes4 out cchild schema: %s\n%!"
    (schema_of out2 "cchild");
  Printf.printf "shapes4 out strict schema: %s\n%!"
    (schema_of out2 "strict_t");
  Printf.printf "shapes4 out gen schema: %s\n%!"
    (schema_of out2 "gen_t");
  Printf.printf "shapes4 out dflt schema: %s\n%!"
    (schema_of out2 "dflt");
  (* shape losses pinned exactly (observed round2 schema):
     STRICT dropped, STORED generated columns become plain
     columns (values kept, generation lost), COLLATE RTRIM
     dropped; composite FK actions, CHECK IN-list and
     DEFAULTs preserved (parenthesised defaults normalised). *)
  check "shapes4 composite FK actions preserved in schema"
    (contains (schema_of out2 "cchild") "ON DELETE CASCADE"
     && contains (schema_of out2 "cchild") "ON UPDATE SET NULL");
  check "shapes4 STRICT dropped on export (pinned)"
    (not (contains (schema_of out2 "strict_t") "STRICT"));
  check "shapes4 generated columns plain on export (pinned)"
    (not (contains (schema_of out2 "gen_t") "GENERATED"));
  check "shapes4 COLLATE RTRIM dropped on export (pinned)"
    (not (contains (schema_of out2 "dflt") "RTRIM"));
  check "shapes4 CHECK IN and DEFAULTs preserved in schema"
    (contains (schema_of out2 "dflt") "IN ('alpha', 'beta', 'gamma')"
     && contains (schema_of out2 "dflt") "DEFAULT 42"
     && contains (schema_of out2 "dflt") "DEFAULT 1.5");
  check "shapes4 composite FK join count preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM cchild JOIN cparent ON cparent.a=cchild.pa AND cparent.b=cchild.pb;\n")
     = "225");
  check "shapes4 null composite FK rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM cchild WHERE pa IS NULL;\n")
     = "15");
  check "shapes4 generated doubled values preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM gen_t WHERE doubled = base*2 AND label = 'n=' || base;\n")
     = "120");
  check "shapes4 default-filled rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM dflt WHERE created='2026-01-01' AND amount=42 AND ratio=1.5;\n")
     = "45");
  check "shapes4 check-in kinds preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(DISTINCT kind) FROM dflt;\n")
     = "3");
  Printf.printf
    "shapes4 differential: %d tables, indexes=%d, cchild=%d strict=%d gen=%d dflt=%d\n%!"
    (List.length tables4)
    (List.length (index_names src))
    (List.length (dump src "cchild"))
    (List.length (dump src "strict_t"))
    (List.length (dump src "gen_t"))
    (List.length (dump src "dflt"));

  (* ---- FTS trigram + porter NEAR + weighted unicode61 ---- *)
  let fts_compare ~label ~tokenizer ~weights ~docs ~queries =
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
            "SELECT id, printf('%%.17g', bm25(ft,%.17g,%.17g)) FROM ft WHERE ft MATCH %s ORDER BY bm25(ft,%.17g,%.17g), rowid;\n"
            (List.nth weights 0) (List.nth weights 1) (q query)
            (List.nth weights 0) (List.nth weights 1)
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
              "docs_fts" query 100000 weights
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
        in
        if not same then
          Printf.printf "fts %s diff %S duck=%d sqlite=%d\n%!"
            label query (List.length got)
            (List.length expected);
        check
          (Printf.sprintf "fts %s same hits+scores %S hits=%d"
             label query (List.length expected))
          (same && expected <> []))
      queries;
    Printf.printf "fts %s: %d docs, %d queries, %d total hits\n%!"
      label (List.length docs) (List.length queries) !total_hits
  in
  let tri_topics =
    [| "database migration handbook guide";
       "compiler cache storage engine";
       "session token parser runtime";
       "plain cooking kitchen garden" |]
  in
  let tri_docs =
    List.init 240 (fun i ->
        let topic = tri_topics.(i mod Array.length tri_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "tri-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"trigram-240" ~tokenizer:"trigram"
    ~weights:[ 2.0; 1.0 ] ~docs:tri_docs
    ~queries:
      [ "\"atabas\""; "\"migration hand\""; "\"ompiler\" OR \"ooking\"";
        "title: \"ession\""; "\"cache stor\" NOT garden" ];
  let porter_topics =
    [| "running databases migrating quickly";
       "compiler caches storing sessions";
       "relational queries indexing tables";
       "cooking recipes kitchens gardens";
       "versioned releases shipping notes" |]
  in
  let porter_docs =
    List.init 250 (fun i ->
        let topic = porter_topics.(i mod Array.length porter_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "por233-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"porter-near-250"
    ~tokenizer:"porter unicode61" ~weights:[ 2.0; 1.0 ]
    ~docs:porter_docs
    ~queries:
      [ "NEAR(run database, 5)"; "\"running databases\"";
        "NEAR(compiler session, 10)"; "migrat*";
        "title: NEAR(relational quer*, 5)" ];
  let uni_topics =
    [| "café database migration résumé";
       "compiler cache naïve storage";
       "session façade token parser";
       "cooking kitchen piñata garden" |]
  in
  let uni_docs =
    List.init 320 (fun i ->
        let topic = uni_topics.(i mod Array.length uni_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "uni-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"unicode61-w30-320" ~tokenizer:"unicode61"
    ~weights:[ 3.0; 0.5 ] ~docs:uni_docs
    ~queries:
      [ "cafe"; "database"; "naive OR facade";
        "title: resume"; "\"cafe database\""; "pinata NOT compiler" ];

  (* ---- generated-store differential 100x12 ---- *)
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
       (Sqlite_store.upsert_project store ~id:"prj233"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj233"; directory = gdir;
      slug = "p233"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 100 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses233-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 180000 'L'
        else
          Printf.sprintf
            "turn %d of session %d: database migration compiler cache 数据库迁移 café %s"
            m i (String.make (m * 61 mod 401) 'z')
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


  (* ---- CLI matrix on synthetic files ---- *)
  let cdir = tmpdir "cli" in
  let cdb = Filename.concat cdir "cli.duck" in
  seed cdb;
  let run_cli ?(env = []) args =
    let out_file = Filename.concat cdir "cli.out" in
    let cmd =
      String.concat " "
        (List.map
           (fun (k, v) -> k ^ "=" ^ Filename.quote v)
           env
        @ [ Filename.quote duck ]
        @ List.map Filename.quote args)
      ^ " > " ^ Filename.quote out_file ^ " 2>&1"
    in
    let rc = Sys.command cmd in
    (rc, try read_file out_file with Sys_error _ -> "")
  in
  let cli_check name args pred =
    let rc, out = run_cli args in
    if not (rc = 0 && pred out) then
      Printf.printf "cli %s rc=%d out=%s\n%!" name rc out;
    check ("cli " ^ name) (rc = 0 && pred out)
  in
  cli_check "integrity-check ok" [ "integrity-check"; cdb ]
    (fun out -> contains out "ok");
  let backup = Filename.concat cdir "cli-backup.duck" in
  cli_check "backup" [ "backup"; cdb; backup ]
    (fun _ -> Sys.file_exists backup);
  check "cli backup rows preserved" (ids backup = [ 1 ]);
  cli_check "vacuum" [ "vacuum"; cdb ] (fun _ -> true);
  check "cli vacuum rows preserved" (ids cdb = [ 1 ]);
  cli_check "checkpoint passive" [ "checkpoint"; cdb; "passive" ]
    (fun _ -> true);
  cli_check "pragma user_version" [ "pragma"; cdb; "user_version" ]
    (fun _ -> true);
  cli_check "analyze" [ "analyze"; cdb ] (fun _ -> true);
  cli_check "reindex" [ "reindex"; cdb ] (fun _ -> true);
  let dump_file = Filename.concat cdir "cli.dump" in
  cli_check "dump" [ "dump"; cdb; dump_file ]
    (fun _ -> Sys.file_exists dump_file);
  let restored = Filename.concat cdir "cli-restored.duck" in
  cli_check "import dump" [ "import"; dump_file; restored ]
    (fun _ -> Sys.file_exists restored);
  check "cli dump/import rows preserved" (ids restored = [ 1 ]);
  let sealed = Filename.concat cdir "cli-sealed.duck" in
  let rc_seal, out_seal =
    run_cli
      ~env:
        [ ("OPENCODE_DUCK_SEALED_MODE", "machine");
          ("DUCK_MACHINE_ID", machine_a) ]
      [ "seal"; cdb; sealed ]
  in
  if rc_seal <> 0 then
    Printf.printf "cli seal rc=%d out=%s\n%!" rc_seal out_seal;
  check "cli seal machine mode" (rc_seal = 0 && Sys.file_exists sealed);
  cli_check "sealed-info" [ "sealed-info"; sealed ]
    (fun out -> contains out "machine");
  let unsealed = Filename.concat cdir "cli-unsealed.duck" in
  let rc_un, out_un =
    run_cli
      ~env:
        [ ("OPENCODE_DUCK_SEALED_MODE", "machine");
          ("DUCK_MACHINE_ID", machine_a) ]
      [ "unseal"; sealed; unsealed ]
  in
  if rc_un <> 0 then
    Printf.printf "cli unseal rc=%d out=%s\n%!" rc_un out_un;
  check "cli unseal machine mode" (rc_un = 0);
  check "cli seal/unseal rows preserved" (ids unsealed = [ 1 ]);
  let rc_wrong, _ =
    run_cli
      ~env:
        [ ("OPENCODE_DUCK_SEALED_MODE", "machine");
          ("DUCK_MACHINE_ID", machine_b) ]
      [ "unseal"; sealed; Filename.concat cdir "cli-wrong.duck" ]
  in
  check "cli unseal wrong machine refused" (rc_wrong <> 0);
  (* stop with no daemon running: must not hang; rc recorded *)
  let rc_stop, out_stop = run_cli [ "stop"; cdb ] in
  Printf.printf "cli stop (no daemon) rc=%d out=%s\n%!" rc_stop
    (String.trim out_stop);
  check "cli stop no-daemon rc=1 unreachable (pinned)"
    (rc_stop = 1 && contains out_stop "unreachable");

  (* ---- RSS budget gate (phase228 limits) ---- *)
  let bdir = tmpdir "budget" in
  let file = Filename.concat bdir "store.duck" in
  fixture file 500;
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
  ignore diec;
  ignore pass_a;
  ignore pass_b;
  ignore machine_a;
  ignore machine_b;
  ignore leftovers;
  ignore find_pid_by_cmdline;
  ignore seed;
  ignore ids;
  ignore unified_refusal;
  ignore sealed_tmp_count;

  Printf.printf "phase233: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
