(* Phase 66: FTS5 virtual-table export.  The native
   writer now produces a real FTS5 virtual table --
   CREATE VIRTUAL TABLE in sqlite_master plus shadow
   tables (_data/_idx/_docsize/_config, _content when
   contentful) with a synthesized single-segment
   index -- for duck tables named in wo_fts5, and the
   phase-64 derivation derives that spec from a
   rebuilt contentful/external FTS5 declaration in
   the produced subset (unicode61 remove_diacritics
   0/1/2 and ascii tokenizers, optional porter,
   prefix indexes, detail full/column/none,
   columnsize on/off, UNINDEXED columns).  Unsupported
   declarations (categories, contentless;
   non-integer values coerced since phase 80,
   duplicate values kept since phase 135) skip;
   trigram derives since phase 68
   the spec by name and the logical table exports as
   an ordinary table, as before.  Contentful rowids
   renumber 1..N and a default content_rowid follows
   the exported content rowids (duck carries no
   rowids); an explicit content_rowid keeps its
   values, negative and huge included.  Synthetic
   fixture only, built by the real sqlite3 CLI
   through Sqlite_store; the fixture and exported
   file are left in the temp dir (paths printed) for
   the Python sqlite3 differential (MATCH/bm25/
   integrity-check against the source) recorded in
   docs/DUCK-DB.md phase 66.  Never touches a real
   opencode.db or real secrets. *)

open Ocaml_opencode_lib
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

let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let contains s needle =
  let n = String.length s and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub s i m = needle || go (i + 1))
  in
  m = 0 || go 0

let open_sqlite path =
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  match Sqlite_store.open_store ~schema:false path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let exec_ok (db : Sqlite_store.t) sql =
  (* Phase 175: test-fixture only.  The library has no
     sqlite3 subprocess any more; legacy sqlite files for
     import/export differentials are seeded with the system
     sqlite3 CLI directly, like a stock file in the wild. *)
  let oc =
    Unix.open_process_out
      ("sqlite3 -batch -bail "
       ^ Filename.quote db.Sqlite_store.path)
  in
  output_string oc sql;
  output_string oc "
";
  match Unix.close_process_out oc with
  | Unix.WEXITED 0 -> ()
  | _ -> failwith ("fixture sqlite3 failed: " ^ sql)

let seed db =
  exec_ok db
    "CREATE VIRTUAL TABLE ft_docs USING fts5(title, body, tag UNINDEXED, tokenize='porter unicode61 remove_diacritics 2', prefix='2 3');\n\
     INSERT INTO ft_docs(rowid,title,body,tag) VALUES (1,'Duck database notes','the duck database stores rows and answers queries','t1'),(2,'Compiler pipeline','running compilers compile relational databases','t2'),(3,'Caf\195\169 \230\149\176\230\141\174\229\186\147','na\195\175ve r\195\169sum\195\169 stra\195\159e \230\149\176\230\141\174\229\186\147\231\188\150\232\175\145\229\153\168','t3'),(4,'Empty-ish',NULL,'t4'),(5,'Numbers 3.14','foo2bar hello_world don''t','t5');\n\
     CREATE VIRTUAL TABLE ft_detail_none USING fts5(a, detail=none);\n\
     INSERT INTO ft_detail_none(rowid,a) VALUES (1,'hello hello world'),(2,'hello moon');\n\
     CREATE VIRTUAL TABLE ft_detail_col USING fts5(a, b, detail=column, columnsize=0);\n\
     INSERT INTO ft_detail_col(rowid,a,b) VALUES (1,'x x y','y x'),(2,'z','x z');\n\
     CREATE VIRTUAL TABLE ft_ascii USING fts5(a, tokenize='ascii');\n\
     INSERT INTO ft_ascii(rowid,a) VALUES (1,'Hello WORLD caf\195\169'),(2,'hello duck');\n\
     CREATE VIRTUAL TABLE ft_rd0 USING fts5(a, tokenize='unicode61 remove_diacritics 0');\n\
     INSERT INTO ft_rd0(rowid,a) VALUES (1,'caf\195\169 na\195\175ve'),(2,'cafe naive');\n\
     CREATE VIRTUAL TABLE ft_empty USING fts5(a, b);\n\
     CREATE VIRTUAL TABLE ft_notokens USING fts5(a);\n\
     INSERT INTO ft_notokens(rowid,a) VALUES (1,''),(2,NULL),(3,'!!!');\n\
     CREATE TABLE src (id INTEGER PRIMARY KEY, title, body, score REAL);\n\
     INSERT INTO src VALUES (10,'Duck database','the duck database stores rows',1.5),(3,'Cooking','cooking rice and travel',2.5),(7,'Compiler','the compiler writes database pages',NULL);\n\
     CREATE VIRTUAL TABLE ft_ext USING fts5(title, body, score, content='src', content_rowid='id', tokenize='porter unicode61 remove_diacritics 2');\n\
     INSERT INTO ft_ext(ft_ext) VALUES('rebuild');\n\
     CREATE TABLE plain_src (a, b);\n\
     INSERT INTO plain_src(rowid,a,b) VALUES (10,'x','one'),(3,'y','two');\n\
     CREATE VIRTUAL TABLE ft_ext_default USING fts5(a, b, content='plain_src');\n\
     INSERT INTO ft_ext_default(ft_ext_default) VALUES('rebuild');\n\
     CREATE TABLE neg_src (k INTEGER, a);\n\
     INSERT INTO neg_src VALUES (-5,'hello world'),(0,'hello moon'),(1099511627776,'hello');\n\
     CREATE VIRTUAL TABLE ft_neg USING fts5(a, content='neg_src', content_rowid='k');\n\
     INSERT INTO ft_neg(ft_neg) VALUES('rebuild');\n\
     CREATE VIRTUAL TABLE ft_big USING fts5(a);\n\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n < 3000) INSERT INTO ft_big(rowid,a) SELECT n, 'common word' || (n % 97) || ' tail' || (n % 13) FROM seq;\n\
     CREATE VIRTUAL TABLE ft_corpus USING fts5(title, body, tokenize='porter unicode61 remove_diacritics 2');";
  exec_ok db
    "CREATE TABLE corpus_vocab (i INTEGER PRIMARY KEY, w TEXT);\n\
     INSERT INTO corpus_vocab VALUES (0,'database'),(1,'running'),(2,'relational'),(3,'compiler'),(4,'queries'),(5,'generalizations'),(6,'organization'),(7,'caf\195\169'),(8,'na\195\175ve'),(9,'stra\195\159e'),(10,'\197\130\195\179d\197\186'),(11,'\230\149\176\230\141\174\229\186\147'),(12,'\231\188\150\232\175\145\229\153\168'),(13,'\228\184\173\230\150\135'),(14,'\206\177\206\184\206\174\206\189\206\177'),(15,'\208\188\208\190\209\129\208\186\208\178\208\176'),(16,'foo_bar'),(17,'x86_64'),(18,'std::vector'),(19,'a.b.c'),(20,'3.14'),(21,'don''t'),(22,'hello-world'),(23,'\225\186\165\225\186\191\225\187\135'),(24,'\227\131\135\227\131\188\227\130\191'),(25,'\237\149\156\234\181\173'),(26,'\215\169\215\156\215\149\215\157'),(27,'\216\179\217\132\216\167\217\133'),(28,'\224\184\170\224\184\167\224\184\177'),(29,'\224\164\185\224\164\191\224\165\141\224\164\166\224\165\128'),(30,'e\204\129clair'),(31,'Z\195\188rich'),(32,'\196\176stanbul'),(33,'s\195\184ren'),(34,'\240\159\166\134'),(35,'C++'),(36,'OCaml'),(37,'bm25'),(38,'fts5'),(39,'sqlite3');\n\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n < 200), pos(k) AS (SELECT 0 UNION ALL SELECT k+1 FROM pos WHERE k < 24) INSERT INTO ft_corpus(rowid,title,body) SELECT n, (SELECT group_concat(w,' ') FROM corpus_vocab WHERE i IN ((n*7)%40,(n*7+13)%40,(n*7+26)%40)), (SELECT group_concat(w,' ') FROM (SELECT v.w AS w FROM pos JOIN corpus_vocab v ON v.i = (n*31+pos.k*17)%40 ORDER BY pos.k)) FROM seq;\n\
     DROP TABLE corpus_vocab;";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_trigram USING fts5(a, tokenize='trigram');\n\
     INSERT INTO ft_trigram(rowid,a) VALUES (1,'hello trigram world');\n\
     CREATE VIRTUAL TABLE ft_cats USING fts5(a, tokenize=\"unicode61 categories 'L*'\");\n\
     INSERT INTO ft_cats(rowid,a) VALUES (1,'hello categories');\n\
     CREATE TABLE doc_src (id INTEGER PRIMARY KEY, title);\n\
     INSERT INTO doc_src VALUES (1,'compact hello');\n\
     CREATE VIRTUAL TABLE ft_compact USING fts5(title, content='', contentless_delete=1);\n\
     INSERT INTO ft_compact(rowid,title) VALUES (1,'compact hello');"

let expected_fts5 =
  [ "ft_docs"; "ft_detail_none"; "ft_detail_col";
    "ft_ascii"; "ft_rd0"; "ft_empty"; "ft_notokens";
    "ft_ext"; "ft_ext_default"; "ft_neg"; "ft_big";
    "ft_corpus"; "ft_trigram"; "ft_cats";
    "ft_compact" ]

let snapshots_equal db1 db2 names =
  List.for_all
    (fun name ->
      Duck_db.select_all db1 name
      = Duck_db.select_all db2 name)
    names

let () =
  let dir = temp_dir "duck66" in
  let fixture = Filename.concat dir "fixture.db" in
  let exported = Filename.concat dir "exported.db" in
  let db = open_sqlite fixture in
  seed db;
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\nEXPORTED %s\n%!" fixture
    exported;
  let duck, report = die (S.import_to_duck fixture) in
  Printf.printf
    "imported=%d skipped=%s shadows=%d\n%!"
    (List.length report.S.ir_imported)
    (String.concat "," (List.map fst report.S.ir_skipped))
    (List.length report.S.ir_shadow_tables);
  check "nothing skips import (ft_compact rebuilds)"
    (report.S.ir_skipped = []
     && die (Duck_db.select_all duck "ft_compact")
        = [ [ Duck_db.Text "compact hello" ] ]);
  (* ---- derivation ---- *)
  let options, sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  Printf.printf
    "sor tables=%d fts5=%d skipped=%s\n%!" sor.S.sor_tables
    sor.S.sor_fts5_tables
    (String.concat ","
       (List.map
          (fun (o, r) -> o ^ ":" ^ r)
          sor.S.sor_skipped));
  check "derivation fts5 tables exact, schema order"
    (List.map fst options.S.wo_fts5 = expected_fts5
     && sor.S.sor_fts5_tables = 15);
  check "ft_docs spec: porter rd2 prefix unindexed"
    (let spec = List.assoc "ft_docs" options.S.wo_fts5 in
     spec.S.wf_columns
     = [ ("title", false); ("body", false);
         ("tag", true) ]
     && spec.S.wf_tokenizer = S.Wfts_unicode61 2
     && spec.S.wf_porter
     && spec.S.wf_prefix = [ 2; 3 ]
     && spec.S.wf_detail = S.Wfts_detail_full
     && spec.S.wf_columnsize
     && spec.S.wf_content = S.Wfts_contentful);
  check "ft_detail_col spec: detail column, no columnsize"
    (let spec =
       List.assoc "ft_detail_col" options.S.wo_fts5
     in
     spec.S.wf_detail = S.Wfts_detail_column
     && not spec.S.wf_columnsize);
  check "ft_ext spec: external content + rowid column"
    (let spec = List.assoc "ft_ext" options.S.wo_fts5 in
     spec.S.wf_content = S.Wfts_external ("src", Some "id")
     && spec.S.wf_porter);
  check "categories declaration derives spec (phase 75)"
    ((let spec = List.assoc "ft_cats" options.S.wo_fts5 in
      spec.S.wf_tokenizer
      = S.Wfts_unicode61_opts
          { S.u61_remove_diacritics = 1;
            u61_categories = Some [ "L*" ];
            u61_overrides = [] })
     && (let spec =
           List.assoc "ft_trigram" options.S.wo_fts5
         in
         spec.S.wf_tokenizer = S.Wfts_trigram (false, 0)));
  (* ---- export + re-import ---- *)
  let wr =
    die
      (S.write_sqlite_file_with_options duck options
         exported)
  in
  Printf.printf
    "wr tables=%d rows=%d pages=%d fts5=%d\n%!"
    wr.S.wr_tables wr.S.wr_rows wr.S.wr_pages
    wr.S.wr_fts5_tables;
  check "export fts5=15, tables = duck + shadows"
    (wr.S.wr_fts5_tables = 15
     && wr.S.wr_tables
        = List.length report.S.ir_imported + 70);
  (* shadows: 10 contentful x5 + detail_col x4
     (columnsize=0) + 3 external x4 + contentless
     ft_compact x4 = 70 *)
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import same tables, shadows consumed"
    (List.sort compare report2.S.ir_imported
     = List.sort compare report.S.ir_imported
     && report2.S.ir_skipped = []);
  List.iter
    (fun name ->
      if
        Duck_db.select_all duck name
        <> Duck_db.select_all duck2 name
      then Printf.printf "snapshot diff: %s\n%!" name)
    (List.map fst report.S.ir_imported);
  check "duck snapshots equal cell for cell"
    (snapshots_equal duck duck2
       (List.map fst report.S.ir_imported));
  let _options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives same fts5 set"
    (sor2.S.sor_fts5_tables = 15
     && List.map fst _options2.S.wo_fts5 = expected_fts5);
  (* ---- manual spec writer + refusals ---- *)
  let manual_dir = temp_dir "duck66manual" in
  let manual_path name = Filename.concat manual_dir name in
  let docs_spec =
    { S.wf_columns = [ ("a", false) ];
      wf_tokenizer = S.Wfts_unicode61 1;
      wf_porter = false;
      wf_prefix = [];
      wf_detail = S.Wfts_detail_full;
      wf_columnsize = true;
      wf_content = S.Wfts_contentful;
      wf_pretokenized = false;
      wf_averages = None }
  in
  (* duck table "docs" has one column; name it a *)
  let manual_duck () =
    let d = Duck_db.open_db () in
    die
      (Duck_db.create_table d "docs" [ "a" ]);
    die
      (Duck_db.import_rows d "docs"
         [ [ Duck_db.Text "hello world" ];
           [ Duck_db.Text "hello duck" ] ]);
    d
  in
  let manual_wr =
    die
      (S.write_sqlite_file_with_options (manual_duck ())
         { S.no_write_options with
           wo_fts5 = [ ("docs", docs_spec) ] }
         (manual_path "manual.db"))
  in
  check "manual contentful spec exports virtual + 5 shadows"
    (manual_wr.S.wr_tables = 6
     && manual_wr.S.wr_fts5_tables = 1
     && manual_wr.S.wr_rows = 2);
  let refusal name options duck =
    match
      S.write_sqlite_file_with_options duck options
        (manual_path (name ^ ".db"))
    with
    | Error msg -> msg
    | Ok _ -> ""
  in
  check "shadow name collision refuses named"
    (let d = manual_duck () in
     die (Duck_db.create_table d "docs_data" [ "x" ]);
     contains
       (refusal "collision"
          { S.no_write_options with
            wo_fts5 = [ ("docs", docs_spec) ] }
          d)
       "docs_data collides");
  check "index on fts5 table refuses named"
    (contains
       (refusal "index"
          { S.no_write_options with
            wo_fts5 = [ ("docs", docs_spec) ];
            wo_indexes =
              [ { S.wi_name = "docs_idx";
                  wi_table = "docs";
                  wi_columns = [ "a" ];
                  wi_unique = false;
                  wi_where = None;
                  wi_order = [];
                  wi_keys = [] } ] }
          (manual_duck ()))
       "indexes for fts5 table docs");
  check "spec columns mismatch refuses named"
    (contains
       (refusal "cols"
          { S.no_write_options with
            wo_fts5 =
              [ ( "docs",
                  { docs_spec with
                    wf_columns = [ ("b", false) ] } ) ] }
          (manual_duck ()))
       "do not match the duck table columns");
  (* phase 135: duplicate rowids keep both index
     documents, export succeeds *)
  check "external duplicate rowid exports (phase 135)"
    (let d = Duck_db.open_db () in
     die (Duck_db.create_table d "ft" [ "a" ]);
     die (Duck_db.create_table d "src" [ "k"; "a" ]);
     die
       (Duck_db.import_rows d "src"
          [ [ Duck_db.Int 5L; Duck_db.Text "hello" ];
            [ Duck_db.Int 5L; Duck_db.Text "hello" ] ]);
     refusal "dup"
       { S.no_write_options with
         wo_fts5 =
           [ ( "ft",
               { docs_spec with
                 wf_content =
                   S.Wfts_external ("src", Some "k") } ) ] }
       d
     = "");
  (* phase 80: a non-integer content_rowid coerces as
     sqlite's rebuild coerces it ('x' is rowid 0), so
     the export succeeds instead of refusing *)
  check "external non-integer rowid coerces (phase 80)"
    (let d = Duck_db.open_db () in
     die (Duck_db.create_table d "ft" [ "a" ]);
     die (Duck_db.create_table d "src" [ "k"; "a" ]);
     die
       (Duck_db.import_rows d "src"
          [ [ Duck_db.Text "x"; Duck_db.Text "hello" ] ]);
     refusal "nonint"
       { S.no_write_options with
         wo_fts5 =
           [ ( "ft",
               { docs_spec with
                 wf_content =
                   S.Wfts_external ("src", Some "k") } ) ] }
       d
     = "");
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
