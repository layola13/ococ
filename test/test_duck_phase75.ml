(* Phase 75: unicode61 categories/tokenchars/
   separators tokenizer arguments, import derivation
   and virtual-table export.  The writer now produces
   tokenize='unicode61 ... categories ''...''
   tokenchars ''...'' separators ''...''' and the
   schema derivation derives it from a rebuilt
   declaration, so such a table round-trips as a
   virtual table instead of exporting as an ordinary
   logical table.  Classification is sqlite's,
   probed exhaustively against 3.45.1 fts5vocab over
   every codepoint: listed categories from the
   probed table, unlisted codepoints (most of Cn/Co)
   token characters iff the categories entry list is
   non-empty, tokenchars/separators overriding per
   exact codepoint with later groups winning,
   diacritic marks attaching to a token in progress
   and starting one only when Mn is in the
   categories set (an empty indexed term under
   remove_diacritics >= 1).  A contentless table
   whose terms contain a space (tokenchars ' ')
   still demotes by name on import (phase 67 gate).
   Synthetic fixture only, built by the real sqlite3
   CLI through Sqlite_store; the fixture and exported
   file are left in the temp dir (paths printed) for
   the Python sqlite3 differential recorded in
   docs/DUCK-DB.md phase 75.  Never touches a real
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
    "CREATE VIRTUAL TABLE ft_tok USING fts5(title, body, tag UNINDEXED, tokenize=\"unicode61 tokenchars '_-.'\", prefix='2 3');\n\
     INSERT INTO ft_tok(rowid,title,body,tag) VALUES (1,'foo_bar baz-qux','a.b.c x86_64 file.tar.gz','t1'),(2,'FOO_BAR other','under_score dash-es dot.net','t2'),(3,'café 数据库','naïve résumé 中文搜索','t3'),(4,'plain words here','nothing special at all','t4'),(8,'a_b a_b a_b','repeated terms repeat','t8');";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_sep USING fts5(a, tokenize=\"unicode61 remove_diacritics 0 separators 'aA'\");\n\
     INSERT INTO ft_sep(rowid,a) VALUES (1,'banana split'),(2,'Apple banana'),(3,'xyz'),(4,'CAFÉ café');\n\
     CREATE VIRTUAL TABLE ft_cat USING fts5(a, b, tokenize=\"unicode61 categories 'L*'\");\n\
     INSERT INTO ft_cat(rowid,a,b) VALUES (1,'abc123 x9','hello42world'),(2,'only letters','数据库abc'),(3,'q\205\184q private\238\128\128use','mark a\204\129b end');\n\
     CREATE VIRTUAL TABLE ft_cat2 USING fts5(a, tokenize=\"unicode61 categories 'Lu Ll' tokenchars '5_'\");\n\
     INSERT INTO ft_cat2(rowid,a) VALUES (1,'Ab5 Cd_9'),(2,'x5y Zz');\n\
     CREATE VIRTUAL TABLE ft_catempty USING fts5(a, tokenize=\"unicode61 categories '' tokenchars 'a'\");\n\
     INSERT INTO ft_catempty(rowid,a) VALUES (1,'banana'),(2,'xyz a'),(3,'a\204\129b');";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_porter_tok USING fts5(a, tokenize=\"porter unicode61 tokenchars '_'\");\n\
     INSERT INTO ft_porter_tok(rowid,a) VALUES (1,'running_dogs running'),(2,'databases database'),(3,'run_dog runs');\n\
     CREATE VIRTUAL TABLE ft_mn USING fts5(a, tokenize=\"unicode61 remove_diacritics 1 categories 'Mn L*'\");\n\
     INSERT INTO ft_mn(rowid,a) VALUES (1,'a \204\129 b'),(2,'a b'),(3,'\204\129'),(4,'café');\n\
     CREATE VIRTUAL TABLE ft_repeat USING fts5(a, tokenize=\"unicode61 categories 'N*' categories 'L*' tokenchars '_' separators '_' tokenchars '-'\");\n\
     INSERT INTO ft_repeat(rowid,a) VALUES (1,'a_b c-d e5f'),(2,'x_y z-w');\n\
     CREATE VIRTUAL TABLE ft_xx USING fts5(a, tokenize=\"unicode61 remove_diacritics 0 categories 'XX'\");\n\
     INSERT INTO ft_xx(rowid,a) VALUES (1,'abc q\205\184q 123'),(2,'plain');";
  exec_ok db
    "CREATE TABLE src_tok (id INTEGER PRIMARY KEY, title, body);\n\
     INSERT INTO src_tok VALUES (10,'duck_db notes','the duck_db stores rows'),(3,'cooking','rice and travel'),(7,'compiler','writes database_pages');\n\
     CREATE VIRTUAL TABLE ft_ext USING fts5(title, body, content='src_tok', content_rowid='id', tokenize=\"unicode61 tokenchars '_'\");\n\
     INSERT INTO ft_ext(ft_ext) VALUES('rebuild');";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_cl USING fts5(a, b, content='', tokenize=\"unicode61 tokenchars '_'\");\n\
     INSERT INTO ft_cl(rowid,a,b) VALUES (1,'foo_bar baz','hello_world'),(2,'plain','x_y z');\n\
     CREATE VIRTUAL TABLE ft_cl_space USING fts5(a, content='', tokenize=\"unicode61 tokenchars ' '\");\n\
     INSERT INTO ft_cl_space(rowid,a) VALUES (1,'hello world'),(2,'foo bar baz')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_big USING fts5(title, body, tokenize=\"unicode61 categories 'L* N*' tokenchars '_'\");\n\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n < 300) INSERT INTO ft_big(rowid,title,body) SELECT n, 'session_' || n || ' database', 'query_' || (n % 7) || ' 中文搜索 compiler_' || (n % 5) || ' hello world ' || (n % 3) FROM seq"

let expected_fts5 =
  [ "ft_tok"; "ft_sep"; "ft_cat"; "ft_cat2";
    "ft_catempty"; "ft_porter_tok"; "ft_mn";
    "ft_repeat"; "ft_xx"; "ft_ext"; "ft_cl"; "ft_big" ]

let snapshots_equal db1 db2 names =
  List.for_all
    (fun name ->
      Duck_db.select_all db1 name
      = Duck_db.select_all db2 name)
    names

let opts rd categories overrides =
  S.Wfts_unicode61_opts
    { S.u61_remove_diacritics = rd;
      u61_categories = categories;
      u61_overrides = overrides }

let () =
  let dir = temp_dir "duck75" in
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
  check "contentless space terms demote named"
    (List.length report.S.ir_skipped = 1
     && (match
           List.assoc_opt "ft_cl_space"
             report.S.ir_skipped
         with
         | Some r -> contains r "pseudo-text"
         | None -> false)
     && Duck_db.table_columns duck "ft_cl_space_data"
        <> None
     && Duck_db.table_columns duck "ft_cl_space" = None);
  check "contentless tokenchars pseudo-text exact"
    (die (Duck_db.select_all duck "ft_cl")
     = [ [ Duck_db.Text "foo_bar baz";
           Text "hello_world" ];
         [ Text "plain"; Text "x_y z" ] ]);
  check "rebuilt shadows consumed, not duck tables"
    (Duck_db.table_columns duck "ft_tok_data" = None
     && Duck_db.table_columns duck "ft_big_docsize"
        = None
     && List.mem "ft_tok_docsize"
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
     && sor.S.sor_fts5_tables = 12);
  check "ft_tok spec: tokenchars, prefix, unindexed"
    (let spec = List.assoc "ft_tok" options.S.wo_fts5 in
     spec.S.wf_tokenizer
     = opts 1 None [ (true, "_-.") ]
     && not spec.S.wf_porter
     && spec.S.wf_prefix = [ 2; 3 ]
     && spec.S.wf_columns
        = [ ("title", false); ("body", false);
            ("tag", true) ]
     && spec.S.wf_content = S.Wfts_contentful);
  check "separators / categories specs exact"
    ((List.assoc "ft_sep" options.S.wo_fts5).S.wf_tokenizer
     = opts 0 None [ (false, "aA") ]
     && (List.assoc "ft_cat" options.S.wo_fts5)
          .S.wf_tokenizer
        = opts 1 (Some [ "L*" ]) []
     && (List.assoc "ft_cat2" options.S.wo_fts5)
          .S.wf_tokenizer
        = opts 1 (Some [ "Lu"; "Ll" ]) [ (true, "5_") ]
     && (List.assoc "ft_catempty" options.S.wo_fts5)
          .S.wf_tokenizer
        = opts 1 (Some []) [ (true, "a") ]);
  check "porter / Mn / repeat / XX specs exact"
    ((let spec =
        List.assoc "ft_porter_tok" options.S.wo_fts5
      in
      spec.S.wf_tokenizer = opts 1 None [ (true, "_") ]
      && spec.S.wf_porter)
     && (List.assoc "ft_mn" options.S.wo_fts5)
          .S.wf_tokenizer
        = opts 1 (Some [ "Mn"; "L*" ]) []
     && (List.assoc "ft_repeat" options.S.wo_fts5)
          .S.wf_tokenizer
        = opts 1 (Some [ "L*" ])
            [ (true, "_"); (false, "_"); (true, "-") ]
     && (List.assoc "ft_xx" options.S.wo_fts5)
          .S.wf_tokenizer
        = opts 0 (Some [ "XX" ]) []);
  check "external + contentless specs exact"
    ((List.assoc "ft_ext" options.S.wo_fts5).S.wf_content
     = S.Wfts_external ("src_tok", Some "id")
     && (let spec = List.assoc "ft_cl" options.S.wo_fts5 in
         spec.S.wf_content = S.Wfts_contentless false
         && spec.S.wf_pretokenized
         && spec.S.wf_tokenizer
            = opts 1 None [ (true, "_") ]));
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
  check "export fts5=12" (wr.S.wr_fts5_tables = 12);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import same tables, nothing skipped"
    (List.sort compare report2.S.ir_imported
     = List.sort compare report.S.ir_imported
     && report2.S.ir_skipped = []);
  check "duck snapshots equal cell for cell"
    (snapshots_equal duck duck2
       (List.map fst report.S.ir_imported));
  let options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives same fts5 set and specs"
    (sor2.S.sor_fts5_tables = 12
     && List.map fst options2.S.wo_fts5 = expected_fts5
     && List.map
          (fun name ->
            (List.assoc name options2.S.wo_fts5)
              .S.wf_tokenizer)
          expected_fts5
        = List.map
            (fun name ->
              (List.assoc name options.S.wo_fts5)
                .S.wf_tokenizer)
            expected_fts5);
  (* ---- manual specs ---- *)
  let manual_dir = temp_dir "duck75manual" in
  let manual_path name = Filename.concat manual_dir name in
  let manual_duck () =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "docs" [ "a" ]);
    die
      (Duck_db.import_rows d "docs"
         [ [ Duck_db.Text "foo_bar baz" ];
           [ Duck_db.Text "hello duck_db" ] ]);
    d
  in
  let base_spec =
    { S.wf_columns = [ ("a", false) ];
      wf_tokenizer = opts 1 (Some [ "L*"; "N*" ])
          [ (true, "_") ];
      wf_porter = false;
      wf_prefix = [];
      wf_detail = S.Wfts_detail_full;
      wf_columnsize = true;
      wf_content = S.Wfts_contentful;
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
  check "manual categories+tokenchars spec exports"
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
  check "bad categories entry refuses named"
    (contains
       (refusal "badcat"
          { S.no_write_options with
            wo_fts5 =
              [ ( "docs",
                  { base_spec with
                    wf_tokenizer =
                      opts 1 (Some [ "Lx" ]) [] } ) ] }
          (manual_duck ()))
       "categories entry");
  check "quote override character refuses named"
    (contains
       (refusal "quote"
          { S.no_write_options with
            wo_fts5 =
              [ ( "docs",
                  { base_spec with
                    wf_tokenizer =
                      opts 1 None [ (true, "'") ] } ) ] }
          (manual_duck ()))
       "tokenchars/separators");
  check "opts remove_diacritics 3 refuses named"
    (contains
       (refusal "rd3"
          { S.no_write_options with
            wo_fts5 =
              [ ( "docs",
                  { base_spec with
                    wf_tokenizer = opts 3 None [] } ) ] }
          (manual_duck ()))
       "remove_diacritics 3");
  check "oversized term doclist splits across leaves"
    (* phase 76: the phase-75 named refusal is gone;
       the doclist splits across segment leaves *)
    (let d = Duck_db.open_db () in
     die (Duck_db.create_table d "docs" [ "a" ]);
     die
       (Duck_db.import_rows d "docs"
          (List.init 30000 (fun _ ->
               [ Duck_db.Text "common" ])));
     match
       S.write_sqlite_file_with_options d
         { S.no_write_options with
           wo_fts5 = [ ("docs", base_spec) ] }
         (manual_path "bigleaf.db")
     with
     | Ok wr -> wr.S.wr_fts5_tables = 1
     | Error _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
