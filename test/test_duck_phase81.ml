(* Phase 81: contentless FTS5 detail=column/none and
   columnsize=0 reconstruction (candidate A).  Phase 67
   rebuilt only detail=full with columnsize on; the
   other five shapes skipped by name.  Probed against
   sqlite 3.45.1 (docs phase 81): detail=column stores
   per term/document the columns it occurs in (varint
   column+2, ascending), detail=none stores bare rowid
   deltas with a following 0 varint marking a 'delete'
   command entry, columnsize=0 creates no _docsize
   (and the table does not support scanning), and
   contentless_delete=1 with columnsize=0 is refused
   at CREATE.  bm25 on a contentless detail!=full
   table is identically -0.0, and on a contentless
   columnsize=0 detail=full table scores with document
   length -<indexed columns> (absent _docsize reads
   -1 per indexed column); contentful/external tables
   read their content and score normally in all
   shapes.  Reconstruction: detail=full/columnsize=0
   recovers pseudo-text from positions (contiguous
   validation), detail=column the distinct terms per
   column, detail=none the distinct terms per
   document, padded with repeats to the _docsize
   counts when columnsize is on (padding repeats and
   the detail=none column assignment are a
   deterministic representation choice -- multiplicity
   and column attribution are not stored -- while the
   exported index, _docsize and carried averages are
   identical to the source).  With columnsize=0 live
   documents are those with postings after delete
   events; a tokenless document leaves no trace and
   does not rebuild.  Synthetic fixture only; never
   touches a real opencode.db.  The fixture and
   exported files are left in the temp dir (paths
   printed) for the Python sqlite3 differential
   recorded in docs/DUCK-DB.md phase 81. *)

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

let rows_sql =
  "(1,'apple apple apple banana','cherry'),\
   (2,'apple banana','apple apple'),(3,'',''),\
   (4,NULL,'date date date'),(5,'fig',''),\
   (6,'grape melon','kiwi'),(7,'melon','grape grape'),\
   (8,'kiwi kiwi','melon'),(9,'zebra','yak')"

let seed db =
  List.iter
    (fun (name, options) ->
      exec_ok db
        (Printf.sprintf
           "CREATE VIRTUAL TABLE %s USING \
            fts5(a, b, content='' %s);\
            INSERT INTO %s(rowid,a,b) VALUES %s"
           name options name rows_sql))
    [ ("ft_full0", ", columnsize=0");
      ("ft_col1", ", detail=column");
      ("ft_col0", ", detail=column, columnsize=0");
      ("ft_none1", ", detail=none");
      ("ft_none0", ", detail=none, columnsize=0") ];
  List.iter
    (fun name ->
      exec_ok db
        (Printf.sprintf
           "INSERT INTO %s(%s,rowid,a,b) \
            VALUES('delete',9,'zebra','yak')"
           name name))
    [ "ft_full0"; "ft_col1"; "ft_col0"; "ft_none1";
      "ft_none0" ];
  List.iter
    (fun (name, options) ->
      exec_ok db
        (Printf.sprintf
           "CREATE VIRTUAL TABLE %s USING \
            fts5(a, b, content='', \
            contentless_delete=1 %s);\
            INSERT INTO %s(rowid,a,b) VALUES %s"
           name options name rows_sql);
      exec_ok db
        (Printf.sprintf
           "DELETE FROM %s WHERE rowid=9;\
            UPDATE %s SET a='plum plum fig', b='plum' \
            WHERE rowid=5"
           name name))
    [ ("ft_coldel", ", detail=column");
      ("ft_nonedel", ", detail=none") ];
  (* split doclists under detail=column/none, a
     prefix index under detail=column, trigram terms
     under detail=none *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_bigcol USING \
     fts5(a, b, content='', detail=column);\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL \
     SELECT n+1 FROM seq WHERE n < 6000) \
     INSERT INTO ft_bigcol(rowid,a,b) \
     SELECT n, 'common token' || n || ' word' || \
     (n % 7), 'common' FROM seq;\
     CREATE VIRTUAL TABLE ft_bignone USING \
     fts5(a, b, content='', detail=none, \
     columnsize=0);\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL \
     SELECT n+1 FROM seq WHERE n < 6000) \
     INSERT INTO ft_bignone(rowid,a,b) \
     SELECT n, 'common token' || n || ' word' || \
     (n % 7), 'common' FROM seq;\
     CREATE VIRTUAL TABLE ft_colprefix USING \
     fts5(a, b, content='', detail=column, \
     prefix='2');\
     INSERT INTO ft_colprefix(rowid,a,b) VALUES \
     (1,'alpha beta','alphabet soup'),(2,'gamma','alpha');\
     CREATE VIRTUAL TABLE ft_trinone USING \
     fts5(a, content='', detail=none, \
     tokenize='trigram');\
     INSERT INTO ft_trinone(rowid,a) VALUES \
     (1,'helloworld'),(2,'hello duck')";
  (* sqlite reserves shadow names even for
     columnsize=0 (CREATE TABLE ft_col0_docsize is
     refused: object name reserved for internal use),
     so no ordinary table can share the name *)
  (* residue that must not rebuild: reinserting a
     rowid without deleting leaves the old terms in
     the index; detail=column distinct terms then
     exceed the new _docsize, detail=full positions
     collide *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_bad USING \
     fts5(a, b, content='', detail=column);\
     INSERT INTO ft_bad(rowid,a,b) VALUES(1,'apple','x');\
     INSERT INTO ft_bad(rowid,a,b) VALUES(1,'fig','y');\
     CREATE VIRTUAL TABLE ft_badfull0 USING \
     fts5(a, content='', columnsize=0);\
     INSERT INTO ft_badfull0(rowid,a) \
     VALUES(1,'apple banana');\
     INSERT INTO ft_badfull0(rowid,a) VALUES(1,'fig')"

let text s = Duck_db.Text s
let null = Duck_db.Null

let () =
  let dir = temp_dir "duck81" in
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
       (List.map fst report.S.ir_skipped))
    (List.length report.S.ir_shadow_tables);
  check "only residue shapes skip, by name"
    (List.map fst report.S.ir_skipped
     = [ "ft_trinone"; "ft_bad"; "ft_badfull0" ]
     && List.for_all
          (fun (_, r) -> contains r "not rebuilt")
          report.S.ir_skipped
     && Duck_db.table_columns duck "ft_bad_data" <> None
     && Duck_db.table_columns duck "ft_badfull0_data"
        <> None);
  check "full/columnsize=0 pseudo-text, empty+deleted gone"
    (die (Duck_db.select_all duck "ft_full0")
     = [ [ text "apple apple apple banana";
           text "cherry" ];
         [ text "apple banana"; text "apple apple" ];
         [ null; text "date date date" ];
         [ text "fig"; null ];
         [ text "grape melon"; text "kiwi" ];
         [ text "melon"; text "grape grape" ];
         [ text "kiwi kiwi"; text "melon" ] ]);
  check "detail=column distinct padded to docsize, empty kept"
    (die (Duck_db.select_all duck "ft_col1")
     = [ [ text "apple banana apple banana";
           text "cherry" ];
         [ text "apple banana"; text "apple apple" ];
         [ null; null ];
         [ null; text "date date date" ];
         [ text "fig"; null ];
         [ text "grape melon"; text "kiwi" ];
         [ text "melon"; text "grape grape" ];
         [ text "kiwi kiwi"; text "melon" ] ]);
  check "detail=column/columnsize=0 distinct, empty gone"
    (die (Duck_db.select_all duck "ft_col0")
     = [ [ text "apple banana"; text "cherry" ];
         [ text "apple banana"; text "apple" ];
         [ null; text "date" ];
         [ text "fig"; null ];
         [ text "grape melon"; text "kiwi" ];
         [ text "melon"; text "grape" ];
         [ text "kiwi"; text "melon" ] ]);
  check "detail=none distinct assigned+padded to docsize"
    (die (Duck_db.select_all duck "ft_none1")
     = [ [ text "apple banana cherry apple";
           text "apple" ];
         [ text "apple banana"; text "apple apple" ];
         [ null; null ];
         [ null; text "date date date" ];
         [ text "fig"; null ];
         [ text "grape kiwi"; text "melon" ];
         [ text "grape"; text "melon melon" ];
         [ text "kiwi melon"; text "kiwi" ] ]);
  check "detail=none/columnsize=0 distinct in first column"
    (die (Duck_db.select_all duck "ft_none0")
     = [ [ text "apple banana cherry"; null ];
         [ text "apple banana"; null ];
         [ text "date"; null ];
         [ text "fig"; null ];
         [ text "grape kiwi melon"; null ];
         [ text "grape melon"; null ];
         [ text "kiwi melon"; null ] ]);
  check "contentless_delete detail=column update+delete"
    (let rows = die (Duck_db.select_all duck "ft_coldel") in
     List.length rows = 8
     && List.nth rows 4
        = [ text "fig plum fig"; text "plum" ]);
  check "contentless_delete detail=none update+delete"
    (let rows = die (Duck_db.select_all duck "ft_nonedel") in
     List.length rows = 8
     && List.nth rows 4
        = [ text "fig plum fig"; text "fig" ]);
  check "big detail=column/none split doclists, prefix, trigram"
    (Duck_db.table_row_count duck "ft_bigcol" = 6000
     && Duck_db.table_row_count duck "ft_bignone" = 6000
     && List.hd (die (Duck_db.select_all duck "ft_bigcol"))
        = [ text "common token1 word1"; text "common" ]
     && List.hd (die (Duck_db.select_all duck "ft_bignone"))
        = [ text "common token1 word1"; null ]
     && die (Duck_db.select_all duck "ft_colprefix")
        = [ [ text "alpha beta";
              text "alphabet soup" ];
            [ text "gamma"; text "alpha" ] ]
     (* trigram terms containing a space have no
        pseudo-text form: named skip, shadows ordinary *)
     && Duck_db.table_columns duck "ft_trinone" = None
     && Duck_db.table_columns duck "ft_trinone_data"
        <> None);
  check "rebuilt shadows consumed, cs0 has no docsize shadow"
    (Duck_db.table_columns duck "ft_col1_docsize" = None
     && Duck_db.table_columns duck "ft_none0_data" = None
     && List.mem "ft_col1_docsize"
          report.S.ir_shadow_tables
     && not
          (List.mem "ft_col0_docsize"
             report.S.ir_shadow_tables)
     && Duck_db.table_columns duck "ft_col0_docsize"
        = None);
  (* ---- derivation ---- *)
  let options, sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  Printf.printf "sor fts5=%d skipped=%s\n%!"
    sor.S.sor_fts5_tables
    (String.concat "," (List.map fst sor.S.sor_skipped));
  check "derivation: 10 fts5 specs in schema order"
    (List.map fst options.S.wo_fts5
     = [ "ft_full0"; "ft_col1"; "ft_col0"; "ft_none1";
         "ft_none0"; "ft_coldel"; "ft_nonedel";
         "ft_bigcol"; "ft_bignone"; "ft_colprefix" ]
     && sor.S.sor_fts5_tables = 10);
  check "specs carry detail/columnsize/pretokenized/averages"
    (let spec name = List.assoc name options.S.wo_fts5 in
     (spec "ft_full0").S.wf_detail = S.Wfts_detail_full
     && not (spec "ft_full0").S.wf_columnsize
     && (spec "ft_col1").S.wf_detail
        = S.Wfts_detail_column
     && (spec "ft_col1").S.wf_columnsize
     && (spec "ft_none0").S.wf_detail
        = S.Wfts_detail_none
     && not (spec "ft_none0").S.wf_columnsize
     && (spec "ft_coldel").S.wf_content
        = S.Wfts_contentless true
     && List.for_all
          (fun (_, sp) ->
            sp.S.wf_pretokenized
            && sp.S.wf_averages <> None)
          options.S.wo_fts5);
  (* ---- duck MATCH mirrors sqlite bm25 quirks ---- *)
  let hits name query =
    die
      (S.fts_match_query duck name
         (List.assoc name options.S.wo_fts5) query)
  in
  let rowids name query =
    List.map (fun h -> h.S.fm_rowid) (hits name query)
  in
  List.iter
    (fun (name, query) ->
      List.iter
        (fun h ->
          Printf.printf "HIT %s %s %Ld %.17g\n%!" name
            query h.S.fm_rowid h.S.fm_bm25)
        (hits name query))
    [ ("ft_full0", "apple"); ("ft_full0", "banana");
      ("ft_full0", "grape"); ("ft_col1", "apple");
      ("ft_none1", "apple"); ("ft_col0", "apple");
      ("ft_none0", "grape") ];
  check "contentless detail!=full bm25 identically 0"
    (List.for_all
       (fun h -> h.S.fm_bm25 = 0.0)
       (hits "ft_col1" "apple" @ hits "ft_none1" "apple"
       @ hits "ft_col0" "grape" @ hits "ft_none0" "grape")
     && rowids "ft_col1" "apple" = [ 1L; 2L ]
     && rowids "ft_none1" "grape" = [ 6L; 7L ]);
  check "detail=column column filter, detail=none refuses"
    (rowids "ft_col1" "b:apple" = [ 2L ]
     && rowids "ft_col1" "a:apple" = [ 1L; 2L ]
     && (match
           S.fts_match_query duck "ft_none1"
             (List.assoc "ft_none1" options.S.wo_fts5)
             "a:apple"
         with
         | Error msg -> contains msg "column queries"
         | Ok _ -> false)
     && (match
           S.fts_match_query duck "ft_col1"
             (List.assoc "ft_col1" options.S.wo_fts5)
             "\"apple banana\""
         with
         | Error msg -> contains msg "phrase queries"
         | Ok _ -> false));
  check "contentless columnsize=0 bm25: negative doc length"
    (let hs = hits "ft_full0" "apple" in
     List.map (fun h -> h.S.fm_rowid) hs = [ 1L; 2L ]
     && List.for_all (fun h -> h.S.fm_bm25 < 0.0) hs
     && (List.nth hs 0).S.fm_bm25
        = (List.nth hs 1).S.fm_bm25);
  (* contentful detail=column still scores from content *)
  check "contentful detail=column bm25 nonzero"
    (let manual = Duck_db.open_db () in
     die (Duck_db.create_table manual "docs" [ "a"; "b" ]);
     die
       (Duck_db.import_rows manual "docs"
          [ [ text "apple apple banana"; text "cherry" ];
            [ text "apple"; text "date" ];
            [ text "fig"; text "grape" ] ]);
     let spec =
       { S.wf_columns = [ ("a", false); ("b", false) ];
         wf_tokenizer = S.Wfts_unicode61 1;
         wf_porter = false;
         wf_prefix = [];
         wf_detail = S.Wfts_detail_column;
         wf_columnsize = true;
         wf_content = S.Wfts_contentful;
         wf_pretokenized = false;
         wf_averages = None }
     in
     die (S.fts_match_query manual "docs" spec "apple")
     |> List.for_all (fun h -> h.S.fm_bm25 <> 0.0));
  (* ---- export + re-import ---- *)
  let wr =
    die
      (S.write_sqlite_file_with_options duck options
         exported)
  in
  Printf.printf "wr tables=%d rows=%d fts5=%d\n%!"
    wr.S.wr_tables wr.S.wr_rows wr.S.wr_fts5_tables;
  check "export 10 virtual tables"
    (wr.S.wr_fts5_tables = 10);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import same tables, nothing skipped"
    (List.sort compare report2.S.ir_imported
     = List.sort compare report.S.ir_imported
     && report2.S.ir_skipped = []);
  check "duck snapshots equal cell for cell"
    (List.for_all
       (fun name ->
         Duck_db.select_all duck name
         = Duck_db.select_all duck2 name)
       (List.map fst report.S.ir_imported));
  let options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives same fts5 set"
    (sor2.S.sor_fts5_tables = 10
     && List.map fst options2.S.wo_fts5
        = List.map fst options.S.wo_fts5);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
