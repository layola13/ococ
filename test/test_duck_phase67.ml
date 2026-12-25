(* Phase 67: contentless FTS5 import reconstruction +
   virtual-table export.  A contentless table
   (content='', the session_search Compact layout)
   rebuilds in duck from its index segment leaves as
   pseudo-text rows -- per live _docsize rowid, per
   column the indexed terms in position order joined
   by spaces, Null for a column with no terms -- when
   detail=full and columnsize is on, gated by exact
   _docsize validation (recovered positions must be
   0..count-1 per column); anything else (shadow
   shape mismatch, update/delete residue that does
   not validate) skips by name with shadows imported
   as ordinary tables.  (detail column/none and
   columnsize=0 skipped here until phase 81 rebuilt
   them; the expectations below follow phase 81.)  The schema
   derivation mirrors the import plan and derives a
   pretokenized contentless spec (the pseudo-text
   holds indexed terms, porter stems included, and
   must not be stemmed again), so export writes a
   real contentless virtual table (content='',
   contentless_delete=1 with the _docsize origin
   column when the flag is set) whose MATCH/bm25 a
   real sqlite answers.  Synthetic fixture only,
   built by the real sqlite3 CLI through Sqlite_store;
   the fixture and exported file are left in the temp
   dir (paths printed) for the Python sqlite3
   differential recorded in docs/DUCK-DB.md phase 67.
   Never touches a real opencode.db or real secrets. *)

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
  (* compact flagship shape: porter rd2,
     contentless_delete, four columns; separate
     transactions, a delete, a full-row update and a
     reinsert of the deleted rowid *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_compact USING fts5(title, summary, user_text, assistant_text, content='', contentless_delete=1, tokenize='porter unicode61 remove_diacritics 2');\n\
     INSERT INTO ft_compact(rowid,title,summary,user_text,assistant_text) VALUES (1,'Duck database notes',NULL,'how does the duck database work',NULL),(2,'Compiler pipeline',NULL,NULL,'running compilers compile relational databases'),(3,'Cooking',NULL,'cooking rice and travel',NULL),(5,'Empty-ish',NULL,NULL,NULL);";
  exec_ok db
    "INSERT INTO ft_compact(rowid,title,assistant_text) VALUES (-3,'Negative rowid','hello duck'),(1099511627776,'Huge rowid','hello moon'),(7,'Caf\195\169 \230\149\176\230\141\174\229\186\147','na\195\175ve r\195\169sum\195\169 \230\149\176\230\141\174\229\186\147\231\188\150\232\175\145\229\153\168');";
  exec_ok db "DELETE FROM ft_compact WHERE rowid=3;";
  exec_ok db
    "UPDATE ft_compact SET title='Zebra stripes', summary=NULL, user_text=NULL, assistant_text='the zebra database' WHERE rowid=1;";
  exec_ok db
    "INSERT INTO ft_compact(rowid,title,user_text) VALUES (3,'Cooking again','duck rice duck');";
  (* plain contentless, no delete flag: prefix index,
     UNINDEXED column, a 'delete' command entry *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_plain USING fts5(title, body, tag UNINDEXED, content='', prefix='2 3');\n\
     INSERT INTO ft_plain(rowid,title,body,tag) VALUES (1,'alpha beta','the quick brown fox','t1'),(2,'gamma','alpha omega','t2'),(4,'delta',NULL,'t4');";
  exec_ok db
    "INSERT INTO ft_plain(ft_plain,rowid,title,body,tag) VALUES('delete',2,'gamma','alpha omega','t2');";
  exec_ok db
    "INSERT INTO ft_plain(rowid,title,body,tag) VALUES (9,'omega','beta beta alpha','t9');";
  (* big: a common term whose doclist splits across
     segment leaves, plus distinct terms *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_big USING fts5(a, content='', contentless_delete=1);\n\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n < 6000) INSERT INTO ft_big(rowid,a) SELECT n, 'common token' || n || ' word' || (n % 7) FROM seq;";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_empty USING fts5(a, b, content='', contentless_delete=1);\n\
     CREATE VIRTUAL TABLE ft_notokens USING fts5(a, content='');\n\
     INSERT INTO ft_notokens(rowid,a) VALUES (1,''),(2,NULL),(3,'!!!')";
  (* trigram contentless: imports as pseudo-text,
     derivation derives the pretokenized spec since
     phase 68 (terms hold no space here) *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_trigram USING fts5(a, content='', tokenize='trigram');\n\
     INSERT INTO ft_trigram(rowid,a) VALUES (1,'helloworld');";
  (* detail=column / columnsize=0 shapes rebuild
     since phase 81; ft_prefix1 rebuilds since
     phase 68 (the prefix
     index lead byte is the index number, so a
     length-1 prefix index does not merge with the
     main index) *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_detail_col USING fts5(a, b, content='', detail=column);\n\
     INSERT INTO ft_detail_col(rowid,a,b) VALUES (1,'hello world','hello moon');\n\
     CREATE VIRTUAL TABLE ft_nocol USING fts5(a, content='', columnsize=0);\n\
     INSERT INTO ft_nocol(rowid,a) VALUES (1,'hello world');\n\
     CREATE VIRTUAL TABLE ft_prefix1 USING fts5(a, content='', prefix='1');\n\
     INSERT INTO ft_prefix1(rowid,a) VALUES (1,'alpha beta')"

let expected_fts5 =
  [ "ft_compact"; "ft_plain"; "ft_big"; "ft_empty";
    "ft_notokens"; "ft_trigram"; "ft_detail_col";
    "ft_nocol"; "ft_prefix1" ]

let snapshots_equal db1 db2 names =
  List.for_all
    (fun name ->
      Duck_db.select_all db1 name
      = Duck_db.select_all db2 name)
    names

let () =
  let dir = temp_dir "duck67" in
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
    (String.concat ","
       (List.map
          (fun (n, r) -> n ^ ":" ^ r)
          report.S.ir_skipped))
    (List.length report.S.ir_shadow_tables);
  check "detail=column/columnsize=0 rebuild (phase 81)"
    (report.S.ir_skipped = []
     && die (Duck_db.select_all duck "ft_detail_col")
        = [ [ Duck_db.Text "hello world";
              Duck_db.Text "hello moon" ] ]
     && die (Duck_db.select_all duck "ft_nocol")
        = [ [ Duck_db.Text "hello world" ] ]
     && die (Duck_db.select_all duck "ft_prefix1")
        = [ [ Duck_db.Text "alpha beta" ] ]);
  check "rebuilt shadows consumed as ordinary tables no longer"
    (Duck_db.table_columns duck "ft_detail_col_data"
     = None
     && Duck_db.table_columns duck "ft_nocol_data" = None
     && Duck_db.table_columns duck "ft_prefix1_data"
        = None);
  check "compact pseudo-text rows, rowid order, update+delete applied"
    (die (Duck_db.select_all duck "ft_compact")
     = [ [ Duck_db.Text "neg rowid"; Null; Null;
           Text "hello duck" ];
         [ Text "zebra stripe"; Null; Null;
           Text "the zebra databas" ];
         [ Text "compil pipelin"; Null; Null;
           Text "run compil compil relat databas" ];
         [ Text "cook again"; Null;
           Text "duck rice duck"; Null ];
         [ Text "empti ish"; Null; Null; Null ];
         [ Text "cafe \230\149\176\230\141\174\229\186\147";
           Null; Null;
           Text
             "naiv resum \
              \230\149\176\230\141\174\229\186\147\231\188\150\232\175\145\229\153\168" ];
         [ Text "huge rowid"; Null; Null;
           Text "hello moon" ] ]);
  check "plain contentless: delete command applied, UNINDEXED lost"
    (die (Duck_db.select_all duck "ft_plain")
     = [ [ Duck_db.Text "alpha beta";
           Text "the quick brown fox"; Null ];
         [ Text "delta"; Null; Null ];
         [ Text "omega"; Text "beta beta alpha"; Null ] ]);
  check "big contentless: 6000 docs, split doclist recovered"
    (Duck_db.table_row_count duck "ft_big" = 6000
     && (match die (Duck_db.select_all duck "ft_big") with
         | [ Duck_db.Text first ] :: _ ->
             first = "common token1 word1"
         | _ -> false));
  check "empty and no-token contentless rebuild"
    (die (Duck_db.select_all duck "ft_empty") = []
     && die (Duck_db.select_all duck "ft_notokens")
        = [ [ Duck_db.Null ]; [ Null ]; [ Null ] ]);
  check "trigram contentless imports as pseudo-text"
    (Duck_db.table_row_count duck "ft_trigram" = 1);
  check "rebuilt shadows consumed, not duck tables"
    (Duck_db.table_columns duck "ft_compact_data" = None
     && Duck_db.table_columns duck "ft_big_docsize"
        = None
     && List.mem "ft_compact_docsize"
          report.S.ir_shadow_tables);
  (* ---- derivation ---- *)
  let options, sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  Printf.printf
    "sor tables=%d fts5=%d skipped=%s\n%!" sor.S.sor_tables
    sor.S.sor_fts5_tables
    (String.concat ","
       (List.map fst sor.S.sor_skipped));
  check "derivation fts5 tables exact, schema order"
    (List.map fst options.S.wo_fts5 = expected_fts5
     && sor.S.sor_fts5_tables = 9);
  check "ft_compact spec: contentless_delete, pretokenized, porter rd2"
    (let spec = List.assoc "ft_compact" options.S.wo_fts5 in
     spec.S.wf_content = S.Wfts_contentless true
     && spec.S.wf_pretokenized
     && spec.S.wf_porter
     && spec.S.wf_tokenizer = S.Wfts_unicode61 2
     && List.map fst spec.S.wf_columns
        = [ "title"; "summary"; "user_text";
            "assistant_text" ]);
  check "ft_plain spec: contentless, prefix kept"
    (let spec = List.assoc "ft_plain" options.S.wo_fts5 in
     spec.S.wf_content = S.Wfts_contentless false
     && spec.S.wf_prefix = [ 2; 3 ]);
  check "trigram spec derives pretokenized contentless"
    (let spec = List.assoc "ft_trigram" options.S.wo_fts5 in
     spec.S.wf_tokenizer = S.Wfts_trigram (false, 0)
     && spec.S.wf_pretokenized
     && spec.S.wf_content = S.Wfts_contentless false);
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
  check "export fts5=9, tables = duck + shadows"
    (wr.S.wr_fts5_tables = 9
     && wr.S.wr_tables
        = List.length report.S.ir_imported + 35);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import same tables, nothing skipped"
    (* every virtual table rebuilt and re-exported,
       so no skips on the way back *)
    (List.sort compare report2.S.ir_imported
     = List.sort compare report.S.ir_imported
     && report2.S.ir_skipped = []);
  check "duck snapshots equal cell for cell"
    (snapshots_equal duck duck2
       (List.map fst report.S.ir_imported));
  let options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives same fts5 set"
    (sor2.S.sor_fts5_tables = 9
     && List.map fst options2.S.wo_fts5 = expected_fts5);
  (* ---- manual specs ---- *)
  let manual_dir = temp_dir "duck67manual" in
  let manual_path name = Filename.concat manual_dir name in
  let manual_duck () =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "docs" [ "a" ]);
    die
      (Duck_db.import_rows d "docs"
         [ [ Duck_db.Text "hello world" ];
           [ Duck_db.Text "hello duck" ] ]);
    d
  in
  let base_spec =
    { S.wf_columns = [ ("a", false) ];
      wf_tokenizer = S.Wfts_unicode61 1;
      wf_porter = false;
      wf_prefix = [];
      wf_detail = S.Wfts_detail_full;
      wf_columnsize = true;
      wf_content = S.Wfts_contentless true;
      wf_pretokenized = false;
      wf_averages = None }
  in
  let manual_wr =
    die
      (S.write_sqlite_file_with_options (manual_duck ())
         { S.no_write_options with
           wo_fts5 = [ ("docs", base_spec) ] }
         (manual_path "manual.db"))
  in
  check "manual contentless_delete spec: virtual + 4 shadows"
    (manual_wr.S.wr_tables = 5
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
  check "pretokenized non-contentless refuses named"
    (contains
       (refusal "pretok"
          { S.no_write_options with
            wo_fts5 =
              [ ( "docs",
                  { base_spec with
                    wf_content = S.Wfts_contentful;
                    wf_pretokenized = true } ) ] }
          (manual_duck ()))
       "pretokenized");
  check "contentless shadow collision refuses named"
    (let d = manual_duck () in
     die (Duck_db.create_table d "docs_docsize" [ "x" ]);
     contains
       (refusal "collision"
          { S.no_write_options with
            wo_fts5 = [ ("docs", base_spec) ] }
          d)
       "docs_docsize collides");
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
