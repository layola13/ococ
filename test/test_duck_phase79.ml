(* Phase 79: external-content FTS5 column-affinity
   mirroring.  Phase 78 left duck-side MATCH
   tokenizing external documents from the duck cells
   as stored, while the export writer tokenizes the
   post-affinity stored values (phase 55 affinity,
   as sqlite's rebuild does).  Two divergences:
   (1) a duck cell holding a pre-affinity value
   (Text '00123' in an INTEGER column, Int 7 in a
   REAL column, Text '2' imported from a REAL 2.0)
   tokenizes differently in duck MATCH than in
   sqlite MATCH on the same logical rows;
   (2) the export writer looked the declared type up
   by the FTS declaration's column name exactly, so
   a case-variant declaration (TITLE over content
   column Title INTEGER) missed the affinity and
   exported an index inconsistent with its content
   table; and (3) the eleven-column fixture exposed
   detail=full doclists carrying the absolute
   column index after the 1 marker where both the
   export encoder and the contentless import
   decoder used a delta (indistinguishable with
   two columns, wrong from the third column or a
   column jump: exported ft answered 22/34 queries
   as the fixture did).  fts_match_query now takes
   the derived
   [?column_types] (the wo_column_types shape) and
   tokenizes external documents post-affinity, with
   table/column lookup case-insensitive like
   sqlite; the export lookup is case-insensitive
   too.  Without [column_types] the old as-stored
   tokenization remains (the caller must pass the
   derived types, as the export caller does), and a
   non-integer content_rowid cell refused by name on
   both sides even though sqlite coerces ('7' -> 7,
   'x' -> 0; phase 80 mirrors the coercion).
   Synthetic fixture only; never touches a real
   opencode.db.  Expected orders are sqlite3 3.45.1
   bm25 orders on the same rows (Python sqlite3
   differential in docs/DUCK-DB.md phase 79); the
   test prints every hit and leaves the fixture and
   the exported file in the temp dir for it. *)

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

let _contains s needle =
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

(* one column per affinity: INTEGER, REAL, TEXT,
   NUMERIC, BLOB, none, VARCHAR (TEXT), DECIMAL
   (NUMERIC), DOUBLE PRECISION (REAL), POINT
   (INTEGER by the INT substring), BOOLEAN
   (NUMERIC) *)
let seed db =
  exec_ok db
    "CREATE TABLE src (id INTEGER PRIMARY KEY, \
     a INTEGER, b REAL, c TEXT, d NUMERIC, e BLOB, f, \
     g VARCHAR(10), h DECIMAL(10,2), \
     i DOUBLE PRECISION, j POINT, k BOOLEAN)";
  exec_ok db
    "INSERT INTO src VALUES \
     (1,'00123','2','123','1.50','00123','00123',123,'1.50',7,'00123','1.0'),\
     (2,'1e3','1.50',1.5,'1e3',42,'1e3',1.5,'2.500',1000000,'+42','0'),\
     (3,'+42',' 3 ','00123',' 42 ',1.5,'+42','00123','1e2','2.5',' 9 ','true'),\
     (4,'42abc','abc',42,'0x10','abc','42abc','abc','abc','abc','abc','abc'),\
     (5,7,7,7,7,7,7,7,7,7,7,7),\
     (6,'-0.0','-0.0','-0.0','-0.0','-0.0','-0.0','-0.0','-0.0','-0.0','-0.0','-0.0')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft USING fts5(a,b,c,d,e,f,g,h,i,j,k, \
     content='src', content_rowid='id')";
  exec_ok db "INSERT INTO ft(ft) VALUES('rebuild')";
  (* case-variant FTS declaration over typed content *)
  exec_ok db
    "CREATE TABLE Src2 (ID INTEGER PRIMARY KEY, \
     Title INTEGER, Body REAL)";
  exec_ok db
    "INSERT INTO Src2 VALUES (1,'00123','2'),(2,'42','3.50')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_case USING \
     fts5(TITLE, BODY, content='src2', \
     content_rowid='id')";
  exec_ok db "INSERT INTO ft_case(ft_case) VALUES('rebuild')";
  (* five-column contentless: the phase-79 fixture
     exposed that detail=full doclists carry the
     absolute column index after the 1 marker, not a
     delta (two-column fixtures cannot tell them
     apart); import reconstruction and export both
     had the delta form *)
  exec_ok db
    "CREATE VIRTUAL TABLE ft_cl5 USING \
     fts5(a,b,c,d,e, content='')";
  exec_ok db
    "INSERT INTO ft_cl5(rowid,a,b,c,d,e) VALUES \
     (1,'x','y','x','z','x'),(2,'','','x','',''),\
     (3,'w x','x','','','q x')"

(* sqlite bm25 orders for the seed rows *)
let queries =
  [
    ("a:123", [ 1L ]);
    ("a:00123", []);
    ("a:1000", [ 2L ]);
    ("b:\"2 0\"", [ 1L ]);
    ("b:\"3 0\"", [ 3L ]);
    ("c:123", [ 1L ]);
    ("c:00123", [ 3L ]);
    ("c:\"1 5\"", [ 2L ]);
    ("d:\"1 5\"", [ 1L ]);
    ("d:1000", [ 2L ]);
    ("d:42", [ 3L ]);
    ("d:0x10", [ 4L ]);
    ("e:00123", [ 1L ]);
    ("e:42", [ 2L ]);
    ("f:00123", [ 1L ]);
    ("f:1e3", [ 2L ]);
    ("g:123", [ 1L ]);
    ("g:00123", [ 3L ]);
    ("h:\"1 5\"", [ 1L ]);
    ("h:\"2 5\"", [ 2L ]);
    ("h:100", [ 3L ]);
    ("i:\"7 0\"", [ 5L; 1L ]);
    ("i:\"1000000 0\"", [ 2L ]);
    ("j:123", [ 1L ]);
    ("j:42", [ 2L ]);
    ("k:1", [ 1L ]);
    ("k:\"1 0\"", []);
    ("k:true", [ 3L ]);
    ("123", [ 1L ]);
    ("00123", [ 3L; 1L ]);
    ("\"2 0\"", [ 1L ]);
    ("42", [ 3L; 2L; 4L ]);
    ("\"7 0\"", [ 5L; 1L ]);
    ("0", [ 6L; 5L; 1L; 2L; 3L ]);
  ]

let () =
  let dir = temp_dir "duck79" in
  let fixture = Filename.concat dir "fixture.db" in
  let db = open_sqlite fixture in
  seed db;
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\n%!" fixture;
  let duck, report = die (S.import_to_duck fixture) in
  check "import nothing skipped"
    (report.S.ir_skipped = []);
  let options, _sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  let spec_of name = List.assoc name options.S.wo_fts5 in
  check "derived external specs + column types"
    ((spec_of "ft").S.wf_content
     = S.Wfts_external ("src", Some "id")
     && (spec_of "ft_case").S.wf_columns
        = [ ("TITLE", false); ("BODY", false) ]
     && List.mem_assoc "src" options.S.wo_column_types
     && List.mem_assoc "Src2" options.S.wo_column_types);
  let hits duck name query =
    die
      (S.fts_match_query duck name (spec_of name)
         ~column_types:options.S.wo_column_types query)
  in
  let rowids duck name query =
    List.map (fun h -> h.S.fm_rowid) (hits duck name query)
  in
  (* imported duck: cells are post-affinity storage
     classes already, but REAL values arrive as Text
     ('2' for 2.0) and only the affinity mirror
     restores the '2.0' token stream *)
  let imported_ok = ref true in
  List.iter
    (fun (query, expected) ->
      let hs = hits duck "ft" query in
      Printf.printf "MATCH ft\t%s\t%s\n%!" query
        (String.concat ","
           (List.map
              (fun h ->
                Printf.sprintf "%Ld:%.17g" h.S.fm_rowid
                  h.S.fm_bm25)
              hs));
      if List.map (fun h -> h.S.fm_rowid) hs <> expected
      then begin
        imported_ok := false;
        Printf.printf
          "imported order mismatch %S: got %s want %s\n%!"
          query
          (String.concat ","
             (List.map
                (fun h -> Int64.to_string h.S.fm_rowid)
                hs))
          (String.concat ","
             (List.map Int64.to_string expected))
      end)
    queries;
  check "imported external MATCH sqlite order (affinity)"
    !imported_ok;
  check "case-variant declaration MATCH affinity"
    (rowids duck "ft_case" "123" = [ 1L ]
     && rowids duck "ft_case" "00123" = []
     && rowids duck "ft_case" "\"2 0\"" = [ 1L ]
     && rowids duck "ft_case" "title:123" = [ 1L ]
     && rowids duck "ft_case" "TITLE:123" = [ 1L ]);
  (* manual duck: pre-affinity cells, as duck-side
     writes leave them (duck has no affinity) *)
  let manual = Duck_db.open_db () in
  die
    (Duck_db.create_table manual "src"
       [ "id"; "a"; "b"; "c"; "d"; "e"; "f"; "g"; "h";
         "i"; "j"; "k" ]);
  let t s = Duck_db.Text s in
  let i64 n = Duck_db.Int (Int64.of_int n) in
  die
    (Duck_db.import_rows manual "src"
       [
         [ i64 1; t "00123"; t "2"; t "123"; t "1.50";
           t "00123"; t "00123"; i64 123; t "1.50"; i64 7;
           t "00123"; t "1.0" ];
         [ i64 2; t "1e3"; t "1.50"; t "1.5"; t "1e3";
           i64 42; t "1e3"; t "1.5"; t "2.500";
           i64 1000000; t "+42"; t "0" ];
         [ i64 3; t "+42"; t " 3 "; t "00123"; t " 42 ";
           t "1.5"; t "+42"; t "00123"; t "1e2"; t "2.5";
           t " 9 "; t "true" ];
         [ i64 4; t "42abc"; t "abc"; i64 42; t "0x10";
           t "abc"; t "42abc"; t "abc"; t "abc"; t "abc";
           t "abc"; t "abc" ];
         [ i64 5; i64 7; i64 7; i64 7; i64 7; i64 7;
           i64 7; i64 7; i64 7; i64 7; i64 7; i64 7 ];
         [ i64 6; t "-0.0"; t "-0.0"; t "-0.0"; t "-0.0";
           t "-0.0"; t "-0.0"; t "-0.0"; t "-0.0"; t "-0.0";
           t "-0.0"; t "-0.0" ];
       ]);
  let manual_ok = ref true in
  List.iter
    (fun (query, expected) ->
      let hs = hits manual "ft" query in
      Printf.printf "MATCH manual\t%s\t%s\n%!" query
        (String.concat ","
           (List.map
              (fun h ->
                Printf.sprintf "%Ld:%.17g" h.S.fm_rowid
                  h.S.fm_bm25)
              hs));
      if List.map (fun h -> h.S.fm_rowid) hs <> expected
      then begin
        manual_ok := false;
        Printf.printf
          "manual order mismatch %S: got %s want %s\n%!"
          query
          (String.concat ","
             (List.map
                (fun h -> Int64.to_string h.S.fm_rowid)
                hs))
          (String.concat ","
             (List.map Int64.to_string expected))
      end)
    queries;
  check "manual pre-affinity MATCH sqlite order" !manual_ok;
  (* without column_types the as-stored bound remains,
     named in the docs: caller passes derived types *)
  check "no column_types keeps as-stored tokenization"
    (List.map
       (fun h -> h.S.fm_rowid)
       (die
          (S.fts_match_query manual "ft" (spec_of "ft")
             "a:00123"))
     = [ 1L ]
     && die
          (S.fts_match_query manual "ft" (spec_of "ft")
             "a:123")
        = []);
  (* export: case-variant declaration must export an
     index consistent with its content table *)
  let exported = Filename.concat dir "exported.db" in
  let wr =
    die
      (S.write_sqlite_file_with_options duck options
         exported)
  in
  Printf.printf "EXPORTED %s fts5=%d\n%!" exported
    wr.S.wr_fts5_tables;
  check "export fts5=3" (wr.S.wr_fts5_tables = 3);
  Printf.printf "CL5 %s\n%!"
    (String.concat " | "
       (List.map
          (fun row ->
            String.concat ","
              (List.map
                 (function
                   | Duck_db.Null -> "NULL"
                   | Duck_db.Int i -> Int64.to_string i
                   | Duck_db.Text t -> Printf.sprintf "%S" t)
                 row))
          (die (Duck_db.select_all duck "ft_cl5"))));
  check "contentless 5-col reconstruction columns"
    (die (Duck_db.select_all duck "ft_cl5")
     = [
         [ Duck_db.Text "x"; Duck_db.Text "y";
           Duck_db.Text "x"; Duck_db.Text "z";
           Duck_db.Text "x" ];
         [ Duck_db.Null; Duck_db.Null;
           Duck_db.Text "x"; Duck_db.Null;
           Duck_db.Null ];
         [ Duck_db.Text "w x"; Duck_db.Text "x";
           Duck_db.Null; Duck_db.Null;
           Duck_db.Text "q x" ];
       ]);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import nothing skipped"
    (report2.S.ir_skipped = []);
  let options2, _ =
    die (S.write_options_of_sqlite_file exported)
  in
  check "re-imported case-variant MATCH affinity"
    (List.map
       (fun h -> h.S.fm_rowid)
       (die
          (S.fts_match_query duck2 "ft_case"
             (List.assoc "ft_case" options2.S.wo_fts5)
             ~column_types:options2.S.wo_column_types
             "123"))
     = [ 1L ]);
  (* content_rowid: phase 79 refused a non-integer
     cell by name in MATCH and export; phase 80
     coerces it as sqlite does (Text '7' under an
     INTEGER declaration is rowid 7) *)
  let bad = Duck_db.open_db () in
  die (Duck_db.create_table bad "src" [ "id"; "a" ]);
  die (Duck_db.create_table bad "ft_bad" [ "a" ]);
  die
    (Duck_db.import_rows bad "src"
       [ [ Duck_db.Text "7"; Duck_db.Text "hello" ] ]);
  let bad_spec =
    { S.wf_columns = [ ("a", false) ];
      wf_tokenizer = S.Wfts_unicode61 1;
      wf_porter = false;
      wf_prefix = [];
      wf_detail = S.Wfts_detail_full;
      wf_columnsize = true;
      wf_content = S.Wfts_external ("src", Some "id");
      wf_pretokenized = false;
      wf_averages = None }
  in
  check "non-integer content_rowid MATCH coerces (p80)"
    (match
       S.fts_match_query bad "ft_bad" bad_spec
         ~column_types:
           [ ("src", [ ("id", "INTEGER"); ("a", "TEXT") ]) ]
         "hello"
     with
     | Ok [ h ] -> h.S.fm_rowid = 7L
     | _ -> false);
  check "non-integer content_rowid export coerces (p80)"
    (match
       S.write_sqlite_file_with_options bad
         { S.no_write_options with
           wo_column_types =
             [ ("src", [ ("id", "INTEGER"); ("a", "TEXT") ]) ];
           wo_fts5 = [ ("ft_bad", bad_spec) ] }
         (Filename.concat dir "bad.db")
     with
     | Ok wr -> wr.S.wr_fts5_tables = 1
     | Error _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
