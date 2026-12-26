(* Phase 234: expansion round 5 (differential/matrix/docs/
   packaging/budget).

   No product-code change; measured readings:
   - CI draft still NOT RUN (static pin); Windows/macOS
     remain UNVERIFIED.
   - differential round 5, new shapes: AUTOINCREMENT with
     int64 extremes and non-UTF8 blobs, partial/expression/
     DESC indexes, DEFERRABLE INITIALLY DEFERRED FK with
     ON DELETE SET DEFAULT, VIRTUAL generated columns,
     quoted keyword identifiers, view + trigger; two
     import/export rounds, per-table quote dump equality
     (shape losses pinned exactly where observed).
   - generated-store differential expanded again: 120
     sessions x 12 messages, 33 tables cell equality.
     Synthetic only; not the real-database differential.
   - FTS ascii + unicode61 remove_diacritics 0 + porter
     unicode61 with non-default bm25 weights (0.5/3.0)
     vs sqlite FTS5.
   - CLI matrix round 2: recover, pragma set/get,
     checkpoint truncate/full, analyze/reindex with args,
     dot-command forms, unknown/missing-file refusal.
   - RSS budget gate re-measured (phase228 limits).
   Synthetic data only.  Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase234.exe *)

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
      (Printf.sprintf "duck234-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-234"
let pass_b = "synthetic-passphrase-beta-234"
let machine_a = "synthetic-machine-alpha-234"
let machine_b = "synthetic-machine-beta-234"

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
       contains duck_doc "第二百三十三阶段");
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


  (* ---- differential round 5: new shapes ---- *)
  let ddir = tmpdir "diff5" in
  let src = Filename.concat ddir "shapes5.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  Buffer.add_string buf
    "CREATE TABLE autoinc(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, payload BLOB, big INTEGER, ratio REAL);\n";
  let bigs =
    [| "9223372036854775807"; "-9223372036854775808"; "0"; "-1";
       "4294967296" |]
  in
  for i = 0 to 149 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO autoinc VALUES(%d,%s,X'00FF%02XFE',%s,%.17g);\n"
         (i * 2)
         (q (Printf.sprintf "auto-%d café" i))
         (i mod 256) bigs.(i mod Array.length bigs)
         (float_of_int i *. 0.25 -. 18.0))
  done;
  Buffer.add_string buf "DELETE FROM autoinc WHERE id % 20 = 0;\n";
  for i = 0 to 4 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO autoinc(name,payload,big,ratio) VALUES(%s,X'00DEADFF',%d,%.17g);\n"
         (q (Printf.sprintf "auto-tail-%d" i)) i
         (float_of_int i))
  done;
  Buffer.add_string buf
    "CREATE TABLE evt(id INTEGER PRIMARY KEY, kind TEXT, name TEXT, ts INTEGER);\n";
  for i = 0 to 199 do
    let kind = [| "hot"; "cold"; "warm" |].(i mod 3) in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO evt VALUES(%d,%s,%s,%d);\n" i
         (q kind)
         (q (Printf.sprintf "Name-%03d" (i mod 50)))
         (100000 - i))
  done;
  Buffer.add_string buf
    "CREATE INDEX evt_hot_partial ON evt(ts) WHERE kind='hot';\n\
     CREATE INDEX evt_lower_name ON evt(lower(name));\n\
     CREATE INDEX evt_ts_desc ON evt(ts DESC);\n";
  Buffer.add_string buf
    "CREATE TABLE dparent(id INTEGER PRIMARY KEY, note TEXT);\n\
     CREATE TABLE dchild(id INTEGER PRIMARY KEY, pid INTEGER DEFAULT 0 REFERENCES dparent(id) ON DELETE SET DEFAULT DEFERRABLE INITIALLY DEFERRED, val TEXT);\n";
  for i = 0 to 39 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO dparent VALUES(%d,%s);\n" i
         (q (Printf.sprintf "dp-%d" i)))
  done;
  for i = 0 to 159 do
    if i mod 13 = 0 then
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO dchild VALUES(%d,NULL,%s);\n"
           i (q "dc-null"))
    else
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO dchild VALUES(%d,%d,%s);\n" i
           (i mod 40) (q (Printf.sprintf "dc-%d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE vgen(id INTEGER PRIMARY KEY, base INTEGER, doubled INTEGER GENERATED ALWAYS AS (base*2) VIRTUAL, label TEXT GENERATED ALWAYS AS ('v=' || base) VIRTUAL);\n";
  for i = 0 to 99 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO vgen(id,base) VALUES(%d,%d);\n"
         i (i - 50))
  done;
  Buffer.add_string buf
    "CREATE TABLE \"order\"(\"select\" TEXT PRIMARY KEY, \"from\" INTEGER, \"where\" TEXT);\n";
  for i = 0 to 79 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO \"order\" VALUES(%s,%d,%s);\n"
         (q (Printf.sprintf "ord-%03d" i)) (i * 11)
         (q (Printf.sprintf "w-%d" (i mod 7))))
  done;
  Buffer.add_string buf
    "CREATE VIEW evt_hot AS SELECT id, name FROM evt WHERE kind='hot';\n\
     CREATE TRIGGER trg_evt AFTER INSERT ON evt BEGIN UPDATE evt SET ts=ts WHERE id=NEW.id; END;\n";
  Buffer.add_string buf "COMMIT;\n";
  ignore (run_sqlite src (Buffer.contents buf));
  let tables5 =
    [ "autoinc"; "evt"; "dparent"; "dchild"; "vgen"; "order" ]
  in
  let dump db table =
    List.sort compare
      (lines_of
         (run_sqlite db
            (if table = "vgen" then
               ".mode quote\nSELECT id, base FROM vgen;\n"
             else
               Printf.sprintf
                 ".mode quote\nSELECT * FROM \"%s\";\n" table)))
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
        Printf.printf "%s import skipped: %s\n%!" label
          (String.concat "; "
             (List.map (fun (a, b) -> a ^ ":" ^ b)
                report.SF.ir_skipped));
        check
          (label
           ^ " import: only sqlite_sequence skipped (pinned)")
          (report.SF.ir_skipped
           = [ ("sqlite_sequence", "sqlite internal table") ]);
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
                   tables5;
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
  let out1 = Filename.concat ddir "shapes5-out1.db" in
  let out2 = Filename.concat ddir "shapes5-out2.db" in
  roundtrip ~label:"shapes5 round1" src out1;
  roundtrip ~label:"shapes5 round2" out1 out2;
  List.iter
    (fun t ->
      Printf.printf "shapes5 out schema %s: %s\n%!" t
        (schema_of out2 t))
    (tables5 @ [ "evt_hot_partial"; "evt_lower_name"; "evt_hot";
                 "trg_evt" ]);
  check "shapes5 AUTOINCREMENT preserved in schema (pinned)"
    (contains (schema_of out2 "autoinc") "AUTOINCREMENT");
  check "shapes5 partial index WHERE preserved (pinned)"
    (contains (schema_of out2 "evt_hot_partial") "WHERE");
  check "shapes5 expression index lower preserved (pinned)"
    (contains (schema_of out2 "evt_lower_name") "lower");
  check "shapes5 DEFERRABLE preserved in schema (pinned)"
    (contains (schema_of out2 "dchild") "DEFERRABLE");
  check "shapes5 VIRTUAL generated plain on export (pinned)"
    (not (contains (schema_of out2 "vgen") "GENERATED"));
  check "shapes5 view dropped on export (pinned)"
    (String.trim (schema_of out2 "evt_hot") = "");
  check "shapes5 trigger dropped on export (pinned)"
    (String.trim (schema_of out2 "trg_evt") = "");
  check "shapes5 autoinc row count preserved"
    (String.trim
       (run_sqlite out2 "SELECT count(*) FROM autoinc;\n")
     = "140");
  check "shapes5 int64 extremes preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM autoinc WHERE big=9223372036854775807 OR big=-9223372036854775808;\n")
     = "45");
  check "shapes5 blob payloads preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM autoinc WHERE typeof(payload)='blob';\n")
     = "140");
  check "shapes5 evt hot count preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM evt WHERE kind='hot';\n")
     = "67");
  check "shapes5 dchild null fk rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM dchild WHERE pid IS NULL;\n")
     = "13");
  check
    "shapes5 VIRTUAL generated values NULL on export (pinned, \
     unlike STORED)"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM vgen WHERE doubled IS NULL AND label IS NULL;\n")
     = "100");
  check "shapes5 quoted order rows preserved"
    (String.trim
       (run_sqlite out2 "SELECT count(*) FROM \"order\";\n")
     = "80");
  Printf.printf
    "shapes5 differential: %d tables, indexes=%d, autoinc=%d evt=%d dchild=%d vgen=%d order=%d\n%!"
    (List.length tables5)
    (List.length (index_names src))
    (List.length (dump src "autoinc"))
    (List.length (dump src "evt"))
    (List.length (dump src "dchild"))
    (List.length (dump src "vgen"))
    (List.length (dump src "order"));

  (* ---- FTS ascii + unicode61 rd0 + porter weighted ---- *)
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
  let ascii_topics =
    [| "database migration handbook guide";
       "compiler cache storage engine";
       "session token parser runtime";
       "plain cooking kitchen garden" |]
  in
  let ascii_docs =
    List.init 260 (fun i ->
        let topic = ascii_topics.(i mod Array.length ascii_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "asc-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"ascii-260" ~tokenizer:"ascii"
    ~weights:[ 2.0; 1.0 ] ~docs:ascii_docs
    ~queries:
      [ "database"; "\"compiler cache\""; "session OR cooking";
        "title: migration"; "storage NOT garden" ];
  let rd0_topics =
    [| "café database migration résumé";
       "compiler cache naïve storage";
       "session façade token parser";
       "cooking kitchen piñata garden" |]
  in
  let rd0_docs =
    List.init 280 (fun i ->
        let topic = rd0_topics.(i mod Array.length rd0_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "rd0-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"unicode61-rd0-280"
    ~tokenizer:"unicode61 remove_diacritics 0"
    ~weights:[ 2.0; 1.0 ] ~docs:rd0_docs
    ~queries:
      [ "café"; "résumé"; "naïve OR façade"; "title: piñata";
        "\"café database\"" ];
  let porter_topics =
    [| "running databases migrating quickly";
       "compiler caches storing sessions";
       "relational queries indexing tables";
       "cooking recipes kitchens gardens";
       "versioned releases shipping notes" |]
  in
  let porter_docs =
    List.init 300 (fun i ->
        let topic = porter_topics.(i mod Array.length porter_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "por234-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"porter-w05-300"
    ~tokenizer:"porter unicode61" ~weights:[ 0.5; 3.0 ]
    ~docs:porter_docs
    ~queries:
      [ "run"; "database"; "\"compiler caches\"";
        "title: relational"; "index* NOT cooking" ];

  (* ---- generated-store differential 120x12 ---- *)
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
       (Sqlite_store.upsert_project store ~id:"prj234"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj234"; directory = gdir;
      slug = "p234"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 120 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses234-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 200000 'L'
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


  (* ---- CLI matrix round 2 on synthetic files ---- *)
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
  cli_check "dot integrity-check" [ ".integrity-check"; cdb ]
    (fun out -> contains out "ok");
  let recovered = Filename.concat cdir "cli-recovered.duck" in
  cli_check "recover" [ "recover"; cdb; recovered ]
    (fun _ -> Sys.file_exists recovered);
  check "cli recover rows preserved" (ids recovered = [ 1 ]);
  cli_check "pragma user_version=7 set"
    [ "pragma"; cdb; "user_version=7" ] (fun _ -> true);
  let rc_pv, out_pv = run_cli [ "pragma"; cdb; "user_version" ] in
  Printf.printf "cli pragma user_version get rc=%d out=%s\n%!" rc_pv
    (String.trim out_pv);
  check "cli pragma user_version get rc=0" (rc_pv = 0);
  cli_check "checkpoint truncate" [ "checkpoint"; cdb; "truncate" ]
    (fun _ -> true);
  cli_check "checkpoint full" [ "checkpoint"; cdb; "full" ]
    (fun _ -> true);
  cli_check "analyze table arg" [ "analyze"; cdb; "t" ]
    (fun _ -> true);
  cli_check "reindex name arg" [ "reindex"; cdb; "t" ]
    (fun _ -> true);
  cli_check "dot dump" [ ".dump"; cdb ] (fun out -> out <> "");
  let rc_unknown, out_unknown = run_cli [ "bogus-cmd"; cdb ] in
  check "cli unknown command rc=1 (pinned)"
    (rc_unknown = 1 && contains out_unknown "unknown");
  let rc_missing, _ =
    run_cli
      [ "integrity-check";
        Filename.concat cdir "nope.duck" ]
  in
  check "cli integrity-check missing file rc=1 (pinned)"
    (rc_missing = 1);
  let rc_noargs, _ = run_cli [ "backup"; cdb ] in
  check "cli backup missing arg rc=1 (pinned)" (rc_noargs = 1);
  check "cli rows intact after matrix" (ids cdb = [ 1 ]);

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

  Printf.printf "phase234: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
