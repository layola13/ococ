(* Phase 68: trigram FTS5 tokenizer, import derivation
   and virtual-table export.  The writer now produces
   tokenize='trigram' (case_sensitive 0/1,
   remove_diacritics 0/1/2, optionally porter-stemmed,
   which stems each trigram token) and the schema
   derivation derives it from a rebuilt declaration, so
   a trigram table round-trips as a virtual table
   instead of exporting as an ordinary logical table.
   Tokenization is sqlite's: overlapping 3-character
   windows over the folded character stream (separators
   included), unicode61 rd0 case fold,
   remove_diacritics >= 1 dropping combining marks and
   folding with the rd2 table, and sqlite3Utf8Read /
   sqlite3Utf8Write handling of invalid UTF-8.
   case_sensitive 1 with remove_diacritics >= 1 is
   refused by name, as sqlite's tokenizer constructor
   refuses it.  A contentless trigram table whose
   indexed terms contain a space has no pseudo-text
   form and still demotes by name on import (phase 67
   gate), shadows ordinary; one without spaces
   reconstructs and derives a pretokenized spec.
   Synthetic fixture only, built by the real sqlite3
   CLI through Sqlite_store; the fixture and exported
   file are left in the temp dir (paths printed) for
   the Python sqlite3 differential recorded in
   docs/DUCK-DB.md phase 68.  Never touches a real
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
    "CREATE VIRTUAL TABLE ft_tri USING fts5(title, body, tag UNINDEXED, tokenize='trigram', prefix='1 2');\n\
     INSERT INTO ft_tri(rowid,title,body,tag) VALUES (1,'Hello World','the quick brown fox jumps','t1'),(2,'HELLO there','hello hello hello','t2'),(3,'Café 数据库','naïve résumé 中文搜索','t3'),(4,'std::vector<int> v;','a.b.c x86_64 C++','t4'),(5,'ab','','t5'),(6,NULL,'数据库数据库数据库','t6'),(8,'ΣΊΣΥΦΟΣ','İstanbul ısparta Straße','t8');";
  (* invalid UTF-8 blob values: sqlite indexes the
     bytes through its Utf8Read model *)
  exec_ok db
    "INSERT INTO ft_tri(rowid,title,body,tag) VALUES (7,CAST(x'61ff6263' AS BLOB),CAST(x'8080616263' AS BLOB),'t7')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_tri_cs USING fts5(a, tokenize='trigram case_sensitive 1');\n\
     INSERT INTO ft_tri_cs(rowid,a) VALUES (1,'Hello World'),(2,'HELLO world'),(3,'hello WORLD');\n\
     CREATE VIRTUAL TABLE ft_tri_rd USING fts5(a, tokenize='trigram remove_diacritics 1');\n\
     INSERT INTO ft_tri_rd(rowid,a) VALUES (1,'Café naïve'),(2,'cafe naive'),(3,'Ångström ǖ'),(4,'café');\n\
     CREATE VIRTUAL TABLE ft_tri_rd2 USING fts5(a, tokenize='trigram remove_diacritics 2');\n\
     INSERT INTO ft_tri_rd2(rowid,a) VALUES (1,'Café ǖ'),(2,'cafe u');\n\
     CREATE VIRTUAL TABLE ft_tri_porter USING fts5(a, tokenize='porter trigram');\n\
     INSERT INTO ft_tri_porter(rowid,a) VALUES (1,'running runners run'),(2,'databases database');\n\
     CREATE VIRTUAL TABLE ft_tri_dc USING fts5(a, b, tokenize='trigram', detail=column, columnsize=0);\n\
     INSERT INTO ft_tri_dc(rowid,a,b) VALUES (1,'hello world','hello moon'),(2,'database','data base');\n\
     CREATE VIRTUAL TABLE ft_tri_dn USING fts5(a, tokenize='trigram', detail=none);\n\
     INSERT INTO ft_tri_dn(rowid,a) VALUES (1,'hello hello world'),(2,'hello moon');";
  exec_ok db
    "CREATE TABLE src_tri (id INTEGER PRIMARY KEY, title, body);\n\
     INSERT INTO src_tri VALUES (10,'Duck database','the duck database stores rows'),(3,'Cooking café','cooking rice and travel'),(7,'Compiler','the compiler writes database pages');\n\
     CREATE VIRTUAL TABLE ft_tri_ext USING fts5(title, body, content='src_tri', content_rowid='id', tokenize='trigram remove_diacritics 1');\n\
     INSERT INTO ft_tri_ext(ft_tri_ext) VALUES('rebuild');";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_tri_cl USING fts5(a, content='', tokenize='trigram');\n\
     INSERT INTO ft_tri_cl(rowid,a) VALUES (1,'helloworld'),(2,'database'),(3,'数据库abc');\n\
     CREATE VIRTUAL TABLE ft_tri_cl_space USING fts5(a, content='', tokenize='trigram');\n\
     INSERT INTO ft_tri_cl_space(rowid,a) VALUES (1,'hello world');";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_tri_big USING fts5(title, body, tokenize='trigram');\n\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n < 300) INSERT INTO ft_tri_big(rowid,title,body) SELECT n, 'session ' || n || ' database', 'query ' || (n % 7) || ' 中文搜索 compiler ' || (n % 5) || ' hello world ' || (n % 3) FROM seq"

let expected_fts5 =
  [ "ft_tri"; "ft_tri_cs"; "ft_tri_rd"; "ft_tri_rd2";
    "ft_tri_porter"; "ft_tri_dc"; "ft_tri_dn";
    "ft_tri_ext"; "ft_tri_cl"; "ft_tri_big" ]

let snapshots_equal db1 db2 names =
  List.for_all
    (fun name ->
      Duck_db.select_all db1 name
      = Duck_db.select_all db2 name)
    names

let () =
  let dir = temp_dir "duck68" in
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
  check "contentless trigram with space terms demotes named"
    (List.length report.S.ir_skipped = 1
     && (match
           List.assoc_opt "ft_tri_cl_space"
             report.S.ir_skipped
         with
         | Some r -> contains r "pseudo-text"
         | None -> false)
     && Duck_db.table_columns duck "ft_tri_cl_space_data"
        <> None
     && Duck_db.table_columns duck "ft_tri_cl_space"
        = None);
  check "ft_tri logical rows rebuilt, blob bytes kept"
    (Duck_db.table_row_count duck "ft_tri" = 8
     && (match die (Duck_db.select_all duck "ft_tri") with
         | [ Duck_db.Text "Hello World"; _; _ ] :: _ ->
             true
         | _ -> false));
  check "contentless trigram pseudo-text exact"
    (die (Duck_db.select_all duck "ft_tri_cl")
     = [ [ Duck_db.Text "hel ell llo low owo wor orl rld" ];
         [ Text "dat ata tab aba bas ase" ];
         [ Text "数据库 据库a 库ab abc" ] ]);
  check "rebuilt shadows consumed, not duck tables"
    (Duck_db.table_columns duck "ft_tri_data" = None
     && Duck_db.table_columns duck "ft_tri_big_docsize"
        = None
     && List.mem "ft_tri_docsize"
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
     && sor.S.sor_fts5_tables = 10);
  check "ft_tri spec: trigram, prefix, unindexed"
    (let spec = List.assoc "ft_tri" options.S.wo_fts5 in
     spec.S.wf_tokenizer = S.Wfts_trigram (false, 0)
     && not spec.S.wf_porter
     && spec.S.wf_prefix = [ 1; 2 ]
     && spec.S.wf_columns
        = [ ("title", false); ("body", false);
            ("tag", true) ]
     && spec.S.wf_content = S.Wfts_contentful);
  check "case_sensitive / remove_diacritics specs exact"
    ((List.assoc "ft_tri_cs" options.S.wo_fts5).S.wf_tokenizer
     = S.Wfts_trigram (true, 0)
     && (List.assoc "ft_tri_rd" options.S.wo_fts5)
          .S.wf_tokenizer
        = S.Wfts_trigram (false, 1)
     && (List.assoc "ft_tri_rd2" options.S.wo_fts5)
          .S.wf_tokenizer
        = S.Wfts_trigram (false, 2));
  check "porter trigram spec exact"
    (let spec =
       List.assoc "ft_tri_porter" options.S.wo_fts5
     in
     spec.S.wf_tokenizer = S.Wfts_trigram (false, 0)
     && spec.S.wf_porter);
  check "external + contentless trigram specs exact"
    ((List.assoc "ft_tri_ext" options.S.wo_fts5).S.wf_content
     = S.Wfts_external ("src_tri", Some "id")
     && (let spec =
           List.assoc "ft_tri_cl" options.S.wo_fts5
         in
         spec.S.wf_content = S.Wfts_contentless false
         && spec.S.wf_pretokenized
         && spec.S.wf_tokenizer
            = S.Wfts_trigram (false, 0)));
  check "detail column/none trigram specs exact"
    ((List.assoc "ft_tri_dc" options.S.wo_fts5).S.wf_detail
     = S.Wfts_detail_column
     && not
          (List.assoc "ft_tri_dc" options.S.wo_fts5)
            .S.wf_columnsize
     && (List.assoc "ft_tri_dn" options.S.wo_fts5)
          .S.wf_detail
        = S.Wfts_detail_none);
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
  check "export fts5=10, tables = duck + 47 shadows"
    (wr.S.wr_fts5_tables = 10
     && wr.S.wr_tables
        = List.length report.S.ir_imported + 47);
  (* shadows: 7 contentful x5 + detail_col columnsize=0
     x4 + external x4 + contentless x4 = 47 *)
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
  check "exported schema derives same fts5 set"
    (sor2.S.sor_fts5_tables = 10
     && List.map fst options2.S.wo_fts5 = expected_fts5);
  (* ---- manual specs ---- *)
  let manual_dir = temp_dir "duck68manual" in
  let manual_path name = Filename.concat manual_dir name in
  let manual_duck () =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "docs" [ "a" ]);
    die
      (Duck_db.import_rows d "docs"
         [ [ Duck_db.Text "Hello World" ];
           [ Duck_db.Text "hello duck" ] ]);
    d
  in
  let base_spec =
    { S.wf_columns = [ ("a", false) ];
      wf_tokenizer = S.Wfts_trigram (true, 0);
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
  check "manual trigram case_sensitive spec exports"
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
  check "case_sensitive with remove_diacritics refuses named"
    (contains
       (refusal "csrd"
          { S.no_write_options with
            wo_fts5 =
              [ ( "docs",
                  { base_spec with
                    wf_tokenizer =
                      S.Wfts_trigram (true, 1) } ) ] }
          (manual_duck ()))
       "case_sensitive 1 with remove_diacritics");
  check "trigram remove_diacritics 3 refuses named"
    (contains
       (refusal "rd3"
          { S.no_write_options with
            wo_fts5 =
              [ ( "docs",
                  { base_spec with
                    wf_tokenizer =
                      S.Wfts_trigram (false, 3) } ) ] }
          (manual_duck ()))
       "trigram remove_diacritics 3");
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
