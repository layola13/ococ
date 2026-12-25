(* Phase 65: external-content FTS5 shadow import.
   An external-content FTS5 table (content='<table>',
   the session_search Text layout) is rebuilt in duck
   as its logical rows -- declared columns read from
   the content table's like-named columns, ordered by
   content_rowid (or the content rowid), UNINDEXED
   columns included -- and its shadow set
   (_data/_idx/_docsize/_config; no _content, so an
   ordinary <name>_content table is never swallowed)
   is consumed and reported in ir_shadow_tables.  The
   content table itself still imports as an ordinary
   table.  Rebuilt rows are logical rows, not an FTS
   index: a stale index rebuilds to the content truth.
   Contentless FTS5 (the session_search Compact
   layout) rebuilds from its index leaves as
   pseudo-text rows since phase 67 (porter stems,
   document table ordinary, shadows consumed), as
   does every external shape this reader cannot
   faithfully rebuild (missing/view/virtual/internal/
   own-shadow content, missing declared or
   content_rowid column, WITHOUT ROWID content with
   no content_rowid, VIRTUAL generated declared
   column, duplicate content_rowid option;
   non-integer content_rowid values skipped here
   until phase 80 coerced them as sqlite does).  The phase-64
   schema derivation mirrors the same import plan:
   consumed shadows derive nothing, so derived
   write_options never name a table the imported duck
   snapshot does not hold, and the rebuilt logical
   table exports as an ordinary table (virtual shape
   not restored -- the writer produces no virtual
   tables).  Synthetic fixture only, built by the
   real sqlite3 CLI through Sqlite_store; expectations
   verified against Python sqlite3 3.45.1 dumps of
   the same fixture (schema order, select rowid,*
   per rebuilt table, MATCH/bm25) before embedding.
   The fixture and exported file are left in the temp
   dir (paths printed) for the Python differential
   recorded in docs/DUCK-DB.md phase 65.  Never
   touches a real opencode.db or real secrets. *)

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
    "CREATE TABLE docs_src (id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, title, body, score, extra);\n\
     INSERT INTO docs_src VALUES (10,'doc-10','Duck database notes','the duck database stores rows',1.5,'x10');\n\
     INSERT INTO docs_src VALUES (3,'doc-3',NULL,'cooking rice and travel',NULL,'x3');\n\
     INSERT INTO docs_src VALUES (7,'doc-7','\230\149\176\230\141\174\229\186\147 compiler',x'00ff10',2,'x7');\n\
     CREATE TABLE ft_ext_content (note);\n\
     INSERT INTO ft_ext_content VALUES ('keep-me');\n\
     CREATE VIRTUAL TABLE ft_ext USING fts5(title, body UNINDEXED, score, content='docs_src', content_rowid='id', tokenize='porter unicode61 remove_diacritics 2');\n\
     INSERT INTO ft_ext(ft_ext) VALUES('rebuild');\n\
     CREATE TRIGGER ft_ext_insert AFTER INSERT ON docs_src BEGIN INSERT INTO ft_ext(rowid,title,body,score) VALUES(NEW.id,NEW.title,NEW.body,NEW.score); END;\n\
     CREATE TRIGGER ft_ext_delete AFTER DELETE ON docs_src BEGIN INSERT INTO ft_ext(ft_ext,rowid,title,body,score) VALUES('delete',OLD.id,OLD.title,OLD.body,OLD.score); END;\n\
     INSERT INTO docs_src VALUES (12,'doc-12','Compiler pipeline','the compiler writes database pages',NULL,'x12');\n\
     CREATE VIRTUAL TABLE ft_ext2 USING fts5(title, content='docs_src', content_rowid='id');\n\
     INSERT INTO ft_ext2(ft_ext2) VALUES('rebuild');\n\
     CREATE TABLE plain_src (a, b);\n\
     INSERT INTO plain_src(rowid,a,b) VALUES (10,'x','one'),(3,'y','two');\n\
     CREATE VIRTUAL TABLE ft_default USING fts5(a, b, content='plain_src');\n\
     INSERT INTO ft_default(ft_default) VALUES('rebuild');\n\
     CREATE TABLE dup_src (k integer, a);\n\
     INSERT INTO dup_src VALUES (5,'x'),(5,'y'),(2,'z');\n\
     CREATE VIRTUAL TABLE ft_dup USING fts5(a, content='dup_src', content_rowid='k');\n\
     INSERT INTO ft_dup(ft_dup) VALUES('rebuild');\n\
     CREATE TABLE wor_src (id integer, a, PRIMARY KEY(id)) WITHOUT ROWID;\n\
     INSERT INTO wor_src VALUES (2,'two'),(1,'one');\n\
     CREATE VIRTUAL TABLE ft_wor USING fts5(a, content='wor_src', content_rowid='id');\n\
     INSERT INTO ft_wor(ft_wor) VALUES('rebuild');\n\
     CREATE TABLE CaseSrc (ID integer primary key, Title, Body, extra);\n\
     INSERT INTO CaseSrc VALUES (2,'T2','b2','e2'),(1,'T1','b1','e1');\n\
     CREATE VIRTUAL TABLE ft_case USING fts5(title, body, content='casesrc', content_rowid='id');\n\
     INSERT INTO ft_case(ft_case) VALUES('rebuild');\n\
     CREATE TABLE stale_src (id integer primary key, a);\n\
     INSERT INTO stale_src VALUES (1,'alpha');\n\
     CREATE VIRTUAL TABLE ft_stale USING fts5(a, content='stale_src', content_rowid='id');\n\
     INSERT INTO ft_stale(ft_stale) VALUES('rebuild');\n\
     INSERT INTO stale_src VALUES (2,'beta');\n\
     CREATE TABLE session_search_document (id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, session_id TEXT NOT NULL);\n\
     CREATE VIRTUAL TABLE session_search USING fts5(title, summary, user_text, assistant_text, content='', contentless_delete=1, tokenize='porter unicode61 remove_diacritics 2');\n\
     INSERT INTO session_search_document(source_id,session_id) VALUES ('ses-1','ses-1'),('msg-1','ses-1');\n\
     INSERT INTO session_search(rowid,title) VALUES (1,'Duck database notes');\n\
     INSERT INTO session_search(rowid,user_text) VALUES (2,'how does the duck database work');\n\
     CREATE TABLE patch_src (id integer primary key, a);\n\
     INSERT INTO patch_src VALUES (1,'p');\n\
     CREATE VIRTUAL TABLE ft_patch USING fts5(a, content='patch_src', content_rowid='id', tokenize='unicode61');\n\
     INSERT INTO ft_patch(ft_patch) VALUES('rebuild');"


(* Unrebuildable external shapes, split over two
   fixtures: each skipped virtual table imports its
   four shadows as ordinary tables, and duck holds at
   most 40 tables. *)
let seed_bad1 db =
  exec_ok db
    "CREATE TABLE wor_src (id integer, a, PRIMARY KEY(id)) WITHOUT ROWID;\n\
     INSERT INTO wor_src VALUES (1,'one');\n\
     CREATE VIRTUAL TABLE ft_wordefault USING fts5(a, content='wor_src');\n\
     CREATE VIRTUAL TABLE ft_missing USING fts5(a, content='nope_src');\n\
     CREATE TABLE base_src (id integer primary key, a);\n\
     INSERT INTO base_src VALUES (1,'one');\n\
     CREATE VIEW vsrc AS SELECT id, a FROM base_src;\n\
     CREATE VIRTUAL TABLE ft_view USING fts5(a, content='vsrc', content_rowid='id');\n\
     INSERT INTO ft_view(ft_view) VALUES('rebuild');\n\
     CREATE TABLE docs_src (id integer primary key, title);\n\
     CREATE VIRTUAL TABLE ft_badcol USING fts5(title, nope, content='docs_src', content_rowid='id');\n\
     CREATE TABLE plain_src (a, b);\n\
     CREATE VIRTUAL TABLE ft_badrowid USING fts5(a, content='plain_src', content_rowid='nope');"

let seed_bad2 db =
  exec_ok db
    "CREATE TABLE badkey_src (k, a);\n\
     INSERT INTO badkey_src VALUES (NULL,'x'),('abc','y'),(2,'z');\n\
     CREATE VIRTUAL TABLE ft_badkey USING fts5(a, content='badkey_src', content_rowid='k');\n\
     INSERT INTO ft_badkey(ft_badkey) VALUES('rebuild');\n\
     CREATE TABLE gen_src (id integer primary key, a, g GENERATED ALWAYS AS (a || '!') VIRTUAL);\n\
     INSERT INTO gen_src(id,a) VALUES (1,'hi');\n\
     CREATE VIRTUAL TABLE ft_gen USING fts5(a, g, content='gen_src', content_rowid='id');\n\
     CREATE VIRTUAL TABLE ft_ownshadow USING fts5(a, content='ft_ownshadow_data');\n\
     CREATE VIRTUAL TABLE ft_internal USING fts5(a, content='sqlite_sequence');"

let expected_imported =
  [ ("docs_src", 4); ("ft_ext_content", 1);
    ("ft_ext", 4); ("ft_ext2", 4); ("plain_src", 2);
    ("ft_default", 2); ("dup_src", 3); ("ft_dup", 3);
    ("wor_src", 2); ("ft_wor", 2); ("CaseSrc", 2);
    ("ft_case", 2); ("stale_src", 2); ("ft_stale", 2);
    ("session_search_document", 2);
    ("session_search", 2); ("patch_src", 1);
    ("ft_patch", 1) ]

let shadows_of name =
  List.map
    (fun suffix -> name ^ suffix)
    [ "_data"; "_idx"; "_docsize"; "_config" ]

let expected_shadow_tables =
  List.concat_map shadows_of
    [ "ft_ext"; "ft_ext2"; "ft_default"; "ft_dup";
      "ft_wor"; "ft_case"; "ft_stale"; "session_search";
      "ft_patch" ]

let snapshots_equal db1 db2 names =
  List.for_all
    (fun name ->
      Duck_db.select_all db1 name
      = Duck_db.select_all db2 name)
    names

let () =
  let dir = temp_dir "duck65" in
  let fixture = Filename.concat dir "fixture.db" in
  let exported = Filename.concat dir "exported.db" in
  let db = open_sqlite fixture in
  seed db;
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\nEXPORTED %s\n%!" fixture
    exported;
  (* ---- import ---- *)
  let duck, report = die (S.import_to_duck fixture) in
  Printf.printf
    "imported=%d skipped=%s shadows=%d float=%d\n%!"
    (List.length report.S.ir_imported)
    (String.concat ","
       (List.map fst report.S.ir_skipped))
    (List.length report.S.ir_shadow_tables)
    report.S.ir_float_cells;
  check "imported tables exact, rebuilt in schema order"
    (report.S.ir_imported = expected_imported);
  check "nothing skips in main (compact rebuilds)"
    (report.S.ir_skipped = []);
  check "consumed shadows exact, schema order"
    (report.S.ir_shadow_tables
     = expected_shadow_tables);
  check "float cells counted in content and logical"
    (* docs_src score 1.5 lands in docs_src and again
       in the ft_ext logical rows *)
    (report.S.ir_float_cells = 2);
  check "ft_ext columns are the declared names"
    (Duck_db.table_columns duck "ft_ext"
     = Some [ "title"; "body"; "score" ]);
  check "ft_ext rows rebuilt cell for cell, id order"
    (* Python: select rowid,* from ft_ext order by
       rowid = (3,NULL,cooking...,NULL)
       (7,unicode compiler,x'00ff10',2)
       (10,Duck database notes,the duck...,1.5)
       (12,Compiler pipeline,the compiler...,NULL) *)
    (die (Duck_db.select_all duck "ft_ext")
     = [ [ Duck_db.Null;
           Text "cooking rice and travel"; Null ];
         [ Text
             "\230\149\176\230\141\174\229\186\147 \
              compiler";
           Text "\000\255\016"; Int 2L ];
         [ Text "Duck database notes";
           Text "the duck database stores rows";
           Text "1.5" ];
         [ Text "Compiler pipeline";
           Text "the compiler writes database pages";
           Null ] ]);
  check "content table imports ordinary, extra column kept"
    (Duck_db.table_columns duck "docs_src"
     = Some
         [ "id"; "source_id"; "title"; "body"; "score";
           "extra" ]
     && List.map
          (fun row -> List.nth row 5)
          (die (Duck_db.select_all duck "docs_src"))
        = [ Text "x3"; Text "x7"; Text "x10";
            Text "x12" ]);
  check "second FTS over same content also rebuilds"
    (die (Duck_db.select_all duck "ft_ext2")
     = [ [ Duck_db.Null ];
         [ Text
             "\230\149\176\230\141\174\229\186\147 \
              compiler" ];
         [ Text "Duck database notes" ];
         [ Text "Compiler pipeline" ] ]);
  check "ordinary _content table not swallowed, shadows gone"
    (die (Duck_db.select_all duck "ft_ext_content")
     = [ [ Duck_db.Text "keep-me" ] ]
     && Duck_db.table_columns duck "ft_ext_data" = None
     && Duck_db.table_columns duck "ft_patch_config"
        = None);
  check "default content_rowid orders by content rowid"
    (die (Duck_db.select_all duck "ft_default")
     = [ [ Duck_db.Text "y"; Text "two" ];
         [ Text "x"; Text "one" ] ]);
  check "duplicate content_rowid keys kept, stable order"
    (* Python: select rowid,* from ft_dup =
       (2,z) (5,x) (5,y) *)
    (die (Duck_db.select_all duck "ft_dup")
     = [ [ Duck_db.Text "z" ]; [ Text "x" ];
         [ Text "y" ] ]);
  check "WITHOUT ROWID content with content_rowid rebuilds"
    (die (Duck_db.select_all duck "ft_wor")
     = [ [ Duck_db.Text "one" ]; [ Text "two" ] ]);
  check "content and column names match case-insensitively"
    (die (Duck_db.select_all duck "ft_case")
     = [ [ Duck_db.Text "T1"; Text "b1" ];
         [ Text "T2"; Text "b2" ] ]);
  check "stale index rebuilds to content truth"
    (* Python MATCH 'beta' on ft_stale answers no
       rows (index stale); logical rows hold beta *)
    (die (Duck_db.select_all duck "ft_stale")
     = [ [ Duck_db.Text "alpha" ]; [ Text "beta" ] ]);
  check "contentless compact rebuilds pseudo-text, shadows consumed"
    (die (Duck_db.select_all duck "session_search")
     = [ [ Duck_db.Text "duck databas note"; Null;
           Null; Null ];
         [ Null; Null;
           Text "how doe the duck databas work";
           Null ] ]
     && die
          (Duck_db.select_all duck
             "session_search_document")
        = [ [ Duck_db.Int 1L; Text "ses-1";
              Text "ses-1" ];
            [ Int 2L; Text "msg-1"; Text "ses-1" ] ]
     && Duck_db.table_columns duck
          "session_search_data"
        = None);
  (* ---- derivation mirrors the import plan ---- *)
  let options, sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  Printf.printf
    "sor tables=%d indexes=%d unique=%d partial=%d \
     fk=%d checks=%d converted=%s skipped=%s\n%!"
    sor.S.sor_tables sor.S.sor_indexes
    sor.S.sor_unique_indexes sor.S.sor_partial_indexes
    sor.S.sor_foreign_keys sor.S.sor_checks
    (String.concat "," sor.S.sor_converted_uniques)
    (String.concat ","
       (List.map fst sor.S.sor_skipped));
  check "derivation counts"
    (sor.S.sor_tables = 9 && sor.S.sor_indexes = 2
     && sor.S.sor_unique_indexes = 2
     && sor.S.sor_partial_indexes = 0
     && sor.S.sor_foreign_keys = 0
     && sor.S.sor_checks = 0
     && sor.S.sor_fts5_tables = 9);
  check "derivation converted uniques named"
    (sor.S.sor_converted_uniques
     = [ "docs_src(source_id)";
         "session_search_document(source_id)" ]);
  check "derivation skipped names exact"
    (List.map fst sor.S.sor_skipped
     = [ "ft_ext_data"; "ft_ext_idx";
         "ft_ext_docsize"; "ft_ext_config";
         "ft_ext_insert"; "ft_ext_delete";
         "ft_ext2_data"; "ft_ext2_idx";
         "ft_ext2_docsize"; "ft_ext2_config";
         "ft_default_data";
         "ft_default_idx"; "ft_default_docsize";
         "ft_default_config"; "ft_dup_data";
         "ft_dup_idx"; "ft_dup_docsize";
         "ft_dup_config"; "ft_wor_data";
         "ft_wor_idx"; "ft_wor_docsize";
         "ft_wor_config"; "ft_case_data";
         "ft_case_idx"; "ft_case_docsize";
         "ft_case_config";
         "ft_stale_data"; "ft_stale_idx";
         "ft_stale_docsize"; "ft_stale_config";
         "session_search_data"; "session_search_idx";
         "session_search_docsize";
         "session_search_config";
         "ft_patch_data"; "ft_patch_idx";
         "ft_patch_docsize"; "ft_patch_config" ]);
  check "options name no consumed shadow; fts5 names rebuilt"
    (let named =
       List.map fst options.S.wo_column_types
       @ List.map fst options.S.wo_constraints
       @ List.map fst options.S.wo_without_rowid
     in
     List.for_all
       (fun name -> not (List.mem name named))
       (expected_shadow_tables
        @ [ "ft_ext"; "ft_ext2"; "ft_default"; "ft_dup";
            "ft_wor"; "ft_case"; "ft_stale";
            "session_search"; "ft_patch" ])
     && List.map fst options.S.wo_fts5
        = [ "ft_ext"; "ft_ext2"; "ft_default"; "ft_dup";
            "ft_wor";
            "ft_case"; "ft_stale"; "session_search";
            "ft_patch" ]);
  (* ---- export + re-import ---- *)
  let wr =
    die
      (S.write_sqlite_file_with_options duck options
         exported)
  in
  Printf.printf
    "wr tables=%d rows=%d pages=%d blob=%d indexes=%d \
     affinity=%d wor=%d constraints=%d\n%!"
    wr.S.wr_tables wr.S.wr_rows wr.S.wr_pages
    wr.S.wr_blob_cells wr.S.wr_indexes
    wr.S.wr_affinity_conversions wr.S.wr_without_rowid
    wr.S.wr_constraints;
  check "export tables=54 (18+9x4 shadows) indexes=2 wor=1 fts5=9"
    (wr.S.wr_tables = 54 && wr.S.wr_indexes = 2
     && wr.S.wr_without_rowid = 1
     && wr.S.wr_fts5_tables = 9);
  let duck2, report2 =
    die (S.import_to_duck exported)
  in
  check "re-import 18 tables, 36 shadows consumed, nothing skipped"
    (List.length report2.S.ir_imported = 18
     && report2.S.ir_skipped = []
     && List.length report2.S.ir_shadow_tables = 36);
  check "duck snapshots equal cell for cell"
    (snapshots_equal duck duck2
       (List.map fst expected_imported));
  let _options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives clean"
    (sor2.S.sor_tables = 9 && sor2.S.sor_indexes = 2
     && sor2.S.sor_fts5_tables = 9
     && sor2.S.sor_converted_uniques = []
     && List.length sor2.S.sor_skipped = 36);
  (* ---- unrebuildable external shapes ---- *)
  let bad_fixture name seed_fn =
    let path = Filename.concat dir name in
    let bdb = open_sqlite path in
    seed_fn bdb;
    Sqlite_store.close bdb;
    die (S.import_to_duck path)
  in
  let bduck1, breport1 = bad_fixture "bad1.db" seed_bad1 in
  check "bad1 skipped named with reasons"
    (List.map fst breport1.S.ir_skipped
     = [ "ft_wordefault"; "ft_missing"; "ft_view";
         "ft_badcol"; "ft_badrowid" ]
     && (let reason name =
           List.assoc name breport1.S.ir_skipped
         in
         contains (reason "ft_wordefault") "WITHOUT ROWID"
         && contains (reason "ft_missing") "not found"
         && contains (reason "ft_view") "view"
         && contains (reason "ft_badcol")
              "declared column nope"
         && contains (reason "ft_badrowid")
              "content_rowid column nope"));
  check "bad1 shadows ordinary, virtual tables absent"
    (breport1.S.ir_shadow_tables = []
     && Duck_db.table_row_count bduck1
          "ft_wordefault_data"
        = 2
     && Duck_db.table_row_count bduck1 "ft_missing_data"
        = 2
     && Duck_db.table_row_count bduck1 "ft_view_data" = 3
     && Duck_db.table_columns bduck1 "ft_missing" = None
     && Duck_db.table_columns bduck1 "ft_view" = None);
  let bduck2, breport2 = bad_fixture "bad2.db" seed_bad2 in
  (* phase 80: non-integer content_rowid values coerce
     as sqlite's rebuild coerces them (NULL and 'abc'
     both 0), so ft_badkey rebuilds its logical rows
     instead of skipping; duplicate coerced keys stay
     stable, as duplicate integer keys do *)
  check "bad2 skipped named with reasons"
    (List.map fst breport2.S.ir_skipped
     = [ "ft_gen"; "ft_ownshadow"; "ft_internal" ]
     && (let reason name =
           List.assoc name breport2.S.ir_skipped
         in
         contains (reason "ft_gen") "VIRTUAL generated"
         && contains (reason "ft_ownshadow") "own shadow"
         && contains (reason "ft_internal")
              "sqlite internal"));
  check "bad2 shadows ordinary, virtual tables absent"
    (breport2.S.ir_shadow_tables
     = shadows_of "ft_badkey"
     && Duck_db.table_columns bduck2 "ft_badkey_data"
        = None
     && Duck_db.table_row_count bduck2 "ft_gen_data" = 2
     && die (Duck_db.select_all bduck2 "ft_badkey")
        = [ [ Duck_db.Text "x" ]; [ Text "y" ];
            [ Text "z" ] ]
     && Duck_db.table_columns bduck2 "ft_gen" = None
     && die (Duck_db.select_all bduck2 "badkey_src")
        = [ [ Duck_db.Null; Text "x" ];
            [ Text "abc"; Text "y" ];
            [ Int 2L; Text "z" ] ]);
  (* ---- patched declaration: duplicate content_rowid ---- *)
  let patched = Filename.concat dir "patched.db" in
  let bytes =
    let ic = open_in_bin fixture in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let needle = "tokenize='unicode61'" in
  let replacement = "content_rowid='id'  " in
  assert (String.length needle = String.length replacement);
  let pos =
    let rec go i =
      if
        i + String.length needle <= String.length bytes
        && String.sub bytes i (String.length needle)
           = needle
      then i
      else go (i + 1)
    in
    go 0
  in
  let buf = Bytes.of_string bytes in
  Bytes.blit_string replacement 0 buf pos
    (String.length replacement);
  let oc = open_out_bin patched in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc (Bytes.to_string buf));
  let pduck, preport = die (S.import_to_duck patched) in
  check "duplicate content_rowid skips named, shadows kept"
    (match
       List.assoc_opt "ft_patch" preport.S.ir_skipped
     with
     | Some reason ->
         contains reason "unparseable declaration"
         && contains reason "duplicate content_rowid"
         && Duck_db.table_columns pduck "ft_patch" = None
         && Duck_db.table_row_count pduck "ft_patch_data"
            = 3
         && not
              (List.mem "ft_patch_data"
                 preport.S.ir_shadow_tables)
     | None -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
