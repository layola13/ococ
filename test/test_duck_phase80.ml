(* Phase 80: external-content FTS5 content_rowid
   coercion mirror (candidate C).  Phase 79 left a
   non-integer content_rowid cell refusing by name in
   duck MATCH and the export writer, and phase 65
   demoted the whole external import plan over one,
   while sqlite's rebuild coerces the stored value
   with sqlite3_value_int64 semantics (probed against
   sqlite 3.45.1, docs phase 80): NULL is 0, REAL
   truncates toward zero and clamps to int64 (infinities
   clamp), TEXT/BLOB parse as an integer prefix --
   leading whitespace, optional sign, digits only
   ('1e2' is 1, '7.0' is 7, '0x10'/'x'/'' are 0),
   overflow clamping.  Column affinity applies first,
   at storage: '1e2' in an INTEGER or REAL column is
   stored 100/100.0 and indexes as rowid 100, in a
   TEXT/BLOB column it stays text and indexes as 1.
   Import now keys logical rows by the coerced value,
   derivation derives the spec, and MATCH/export apply
   affinity then coercion.  The honest bound that
   Duplicate coerced keys were the named bound
   until phase 135: sqlite keeps both index
   documents under one rowid, and MATCH/export/
   derivation now model that (see phase 135);
   import keeps the logical rows, stable, as for
   duplicate integer keys (phase 65).  Without [column_types]
   MATCH knows no affinity and coerces the cell as
   stored (the phase-79 bound, now for the rowid
   column too).  Synthetic fixture only; never
   touches a real opencode.db.  Expected orders are
   sqlite3 3.45.1 bm25 orders on the same rows
   (Python sqlite3 differential in docs/DUCK-DB.md
   phase 80); the test prints every hit and leaves
   the fixture and exported files in the temp dir
   for it. *)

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

(* one content table per affinity class for the
   content_rowid column; coerced rowids unique per
   table (duplicates are the named bound below) *)
let seed db =
  exec_ok db
    "CREATE TABLE ct_blob(id BLOB, body TEXT);\
     INSERT INTO ct_blob VALUES \
     ('7','alpha common'),('9x','beta common common'),\
     (3.9,'delta common'),\
     (-2.9,'epsilon common common common'),\
     (' 12 ','zeta common'),('1e2','eta common common'),\
     ('','theta common'),(x'3131','iota common'),\
     ('+8','kappa common common'),('-7','lambda common'),\
     ('99999999999999999999','mu common');\
     CREATE VIRTUAL TABLE ft_blob USING \
     fts5(body, content='ct_blob', content_rowid='id');\
     INSERT INTO ft_blob(ft_blob) VALUES('rebuild');\
     CREATE TABLE ct_text(id TEXT, body TEXT);\
     INSERT INTO ct_text VALUES \
     (NULL,'alpha common'),('1e2','beta common common'),\
     ('-99999999999999999999','gamma common'),\
     (' 42 ','delta common'),\
     ('+8','epsilon common common'),(3.9,'zeta common');\
     CREATE VIRTUAL TABLE ft_text USING \
     fts5(body, content='ct_text', content_rowid='id');\
     INSERT INTO ft_text(ft_text) VALUES('rebuild');\
     CREATE TABLE ct_int(id INTEGER, body TEXT);\
     INSERT INTO ct_int VALUES \
     ('1e2','alpha common'),('x','beta common common'),\
     (3.9,'gamma common'),(' 12 ','delta common common'),\
     (x'39','epsilon common'),\
     ('7.0','zeta common common'),\
     ('99999999999999999999','eta common');\
     CREATE VIRTUAL TABLE ft_int USING \
     fts5(body, content='ct_int', content_rowid='id');\
     INSERT INTO ft_int(ft_int) VALUES('rebuild');\
     CREATE TABLE ct_real(id REAL, body TEXT);\
     INSERT INTO ct_real VALUES \
     ('1e2','alpha common'),('x','beta common common'),\
     (-2.9,'gamma common'),('7','delta common common');\
     CREATE VIRTUAL TABLE ft_real USING \
     fts5(body, content='ct_real', content_rowid='id');\
     INSERT INTO ft_real(ft_real) VALUES('rebuild')"

(* sqlite bm25 orders for the seed rows *)
let max64 = Int64.max_int
let min64 = Int64.min_int

let queries =
  [
    ("ft_blob", "alpha", [ 7L ]);
    ("ft_blob", "beta", [ 9L ]);
    ("ft_blob", "delta", [ 3L ]);
    ("ft_blob", "epsilon", [ -2L ]);
    ("ft_blob", "zeta", [ 12L ]);
    ("ft_blob", "eta", [ 1L ]);
    ("ft_blob", "theta", [ 0L ]);
    ("ft_blob", "iota", [ 11L ]);
    ("ft_blob", "kappa", [ 8L ]);
    ("ft_blob", "lambda", [ -7L ]);
    ("ft_blob", "mu", [ max64 ]);
    ( "ft_blob", "common",
      [ -2L; 1L; 8L; 9L; -7L; 0L; 3L; 7L; 11L; 12L;
        max64 ] );
    ("ft_blob", "common AND alpha", [ 7L ]);
    ("ft_blob", "alpha OR beta", [ 7L; 9L ]);
    ("ft_text", "alpha", [ 0L ]);
    ("ft_text", "beta", [ 1L ]);
    ("ft_text", "gamma", [ min64 ]);
    ("ft_text", "delta", [ 42L ]);
    ("ft_text", "epsilon", [ 8L ]);
    ("ft_text", "zeta", [ 3L ]);
    ( "ft_text", "common",
      [ 1L; 8L; min64; 0L; 3L; 42L ] );
    ("ft_text", "alpha OR beta", [ 0L; 1L ]);
    ("ft_int", "alpha", [ 100L ]);
    ("ft_int", "beta", [ 0L ]);
    ("ft_int", "gamma", [ 3L ]);
    ("ft_int", "delta", [ 12L ]);
    ("ft_int", "epsilon", [ 9L ]);
    ("ft_int", "zeta", [ 7L ]);
    ("ft_int", "eta", [ max64 ]);
    ( "ft_int", "common",
      [ 0L; 7L; 12L; 3L; 9L; 100L; max64 ] );
    ("ft_int", "alpha OR beta", [ 100L; 0L ]);
    ("ft_real", "alpha", [ 100L ]);
    ("ft_real", "beta", [ 0L ]);
    ("ft_real", "gamma", [ -2L ]);
    ("ft_real", "delta", [ 7L ]);
    ("ft_real", "common", [ 0L; 7L; -2L; 100L ]);
    ("ft_real", "alpha OR beta", [ 100L; 0L ]);
  ]

let () =
  let dir = temp_dir "duck80" in
  let fixture = Filename.concat dir "fixture.db" in
  let db = open_sqlite fixture in
  seed db;
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\n%!" fixture;
  let duck, report = die (S.import_to_duck fixture) in
  check "import nothing skipped (coerced keys rebuild)"
    (report.S.ir_skipped = []);
  check "logical rows in coerced rowid order"
    (die (Duck_db.select_all duck "ft_blob")
     = List.map
         (fun body -> [ Duck_db.Text body ])
         [ "lambda common";
           "epsilon common common common";
           "theta common"; "eta common common";
           "delta common"; "alpha common";
           "kappa common common"; "beta common common";
           "iota common"; "zeta common"; "mu common" ]
     && die (Duck_db.select_all duck "ft_text")
        = List.map
            (fun body -> [ Duck_db.Text body ])
            [ "gamma common"; "alpha common";
              "beta common common"; "zeta common";
              "epsilon common common"; "delta common" ]);
  let options, _sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  let spec_of name = List.assoc name options.S.wo_fts5 in
  check "derived external specs for coerced keys"
    (List.for_all
       (fun name -> List.mem_assoc name options.S.wo_fts5)
       [ "ft_blob"; "ft_text"; "ft_int"; "ft_real" ]
     && (spec_of "ft_blob").S.wf_content
        = S.Wfts_external ("ct_blob", Some "id"));
  let hits duck options name query =
    die
      (S.fts_match_query duck name
         (List.assoc name options.S.wo_fts5)
         ~column_types:options.S.wo_column_types query)
  in
  let match_ok duck options label =
    let ok = ref true in
    List.iter
      (fun (name, query, expected) ->
        let hs = hits duck options name query in
        Printf.printf "MATCH %s %s\t%s\t%s\n%!" label
          name query
          (String.concat ","
             (List.map
                (fun h ->
                  Printf.sprintf "%Ld:%.17g" h.S.fm_rowid
                    h.S.fm_bm25)
                hs));
        if List.map (fun h -> h.S.fm_rowid) hs <> expected
        then begin
          ok := false;
          Printf.printf
            "%s order mismatch %s %S: got %s want %s\n%!"
            label name query
            (String.concat ","
               (List.map
                  (fun h -> Int64.to_string h.S.fm_rowid)
                  hs))
            (String.concat ","
               (List.map Int64.to_string expected))
        end)
      queries;
    !ok
  in
  check "imported MATCH sqlite order (coerced rowids)"
    (match_ok duck options "imported");
  let exported = Filename.concat dir "exported.db" in
  let wr =
    die
      (S.write_sqlite_file_with_options duck options
         exported)
  in
  Printf.printf "EXPORTED %s fts5=%d\n%!" exported
    wr.S.wr_fts5_tables;
  check "export fts5=4" (wr.S.wr_fts5_tables = 4);
  let duck2, report2 = die (S.import_to_duck exported) in
  let options2, _ =
    die (S.write_options_of_sqlite_file exported)
  in
  check "re-import nothing skipped, MATCH same order"
    (report2.S.ir_skipped = []
     && match_ok duck2 options2 "reimported");
  (* manual duck: pre-affinity cells, as duck-side
     writes leave them; INTEGER declared id *)
  let manual = Duck_db.open_db () in
  die (Duck_db.create_table manual "src" [ "id"; "body" ]);
  die (Duck_db.create_table manual "ft" [ "body" ]);
  let t s = Duck_db.Text s in
  die
    (Duck_db.import_rows manual "src"
       [ [ t "1e2"; t "alpha common" ];
         [ t "x"; t "beta common" ];
         [ t "3.9"; t "gamma common" ];
         [ t " 12 "; t "delta common" ] ]);
  let manual_spec =
    { S.wf_columns = [ ("body", false) ];
      wf_tokenizer = S.Wfts_unicode61 1;
      wf_porter = false;
      wf_prefix = [];
      wf_detail = S.Wfts_detail_full;
      wf_columnsize = true;
      wf_content = S.Wfts_external ("src", Some "id");
      wf_pretokenized = false;
      wf_averages = None }
  in
  let manual_types =
    [ ("src", [ ("id", "INTEGER"); ("body", "TEXT") ]) ]
  in
  let rowids_of hs = List.map (fun h -> h.S.fm_rowid) hs in
  check "manual MATCH affinity then coercion"
    (rowids_of
       (die
          (S.fts_match_query manual "ft" manual_spec
             ~column_types:manual_types "alpha"))
     = [ 100L ]
     && rowids_of
          (die
             (S.fts_match_query manual "ft" manual_spec
                ~column_types:manual_types "beta"))
        = [ 0L ]
     && rowids_of
          (die
             (S.fts_match_query manual "ft" manual_spec
                ~column_types:manual_types "gamma"))
        = [ 3L ]
     && rowids_of
          (die
             (S.fts_match_query manual "ft" manual_spec
                ~column_types:manual_types "delta"))
        = [ 12L ]);
  check "no column_types coerces cell as stored (bound)"
    (rowids_of
       (die
          (S.fts_match_query manual "ft" manual_spec
             "alpha"))
     = [ 1L ]
     && rowids_of
          (die
             (S.fts_match_query manual "ft" manual_spec
                "gamma"))
        = [ 3L ]);
  let manual_exported =
    Filename.concat dir "manual_exported.db"
  in
  let mwr =
    die
      (S.write_sqlite_file_with_options manual
         { S.no_write_options with
           wo_column_types = manual_types;
           wo_fts5 = [ ("ft", manual_spec) ] }
         manual_exported)
  in
  Printf.printf "MANUAL_EXPORTED %s fts5=%d\n%!"
    manual_exported mwr.S.wr_fts5_tables;
  let mduck, mreport =
    die (S.import_to_duck manual_exported)
  in
  let moptions, _ =
    die (S.write_options_of_sqlite_file manual_exported)
  in
  check "manual export re-imports, MATCH rowid 100"
    (mwr.S.wr_fts5_tables = 1
     && mreport.S.ir_skipped = []
     && rowids_of
          (die
             (S.fts_match_query mduck "ft"
                (List.assoc "ft" moptions.S.wo_fts5)
                ~column_types:moptions.S.wo_column_types
                "alpha"))
        = [ 100L ]);
  (* TEXT declared id: Int cell stores as text,
     '1e2' stays text and coerces to 1 *)
  let text_manual = Duck_db.open_db () in
  die
    (Duck_db.create_table text_manual "src"
       [ "id"; "body" ]);
  die (Duck_db.create_table text_manual "ft" [ "body" ]);
  die
    (Duck_db.import_rows text_manual "src"
       [ [ Duck_db.Int 7L; t "alpha common" ];
         [ t "1e2"; t "beta common" ] ]);
  check "manual TEXT id MATCH coercion"
    (rowids_of
       (die
          (S.fts_match_query text_manual "ft" manual_spec
             ~column_types:
               [ ("src",
                  [ ("id", "TEXT"); ("body", "TEXT") ]) ]
             "alpha"))
     = [ 7L ]
     && rowids_of
          (die
             (S.fts_match_query text_manual "ft"
                manual_spec
                ~column_types:
                  [ ("src",
                     [ ("id", "TEXT");
                       ("body", "TEXT") ]) ]
                "beta"))
        = [ 1L ]);
  (* duplicate coerced keys: both documents stay
     (phase 135) *)
  let dup = Duck_db.open_db () in
  die (Duck_db.create_table dup "src" [ "id"; "body" ]);
  die (Duck_db.create_table dup "ft" [ "body" ]);
  die
    (Duck_db.import_rows dup "src"
       [ [ Duck_db.Null; t "alpha common" ];
         [ t "x"; t "beta common" ];
         [ Duck_db.Int 2L; t "gamma common" ] ]);
  check "duplicate coerced MATCH both documents"
    (rowids_of
       (die
          (S.fts_match_query dup "ft" manual_spec
             ~column_types:manual_types "alpha"))
     = [ 0L ]
     && rowids_of
          (die
             (S.fts_match_query dup "ft" manual_spec
                ~column_types:manual_types "beta"))
        = [ 0L ]
     && rowids_of
          (die
             (S.fts_match_query dup "ft" manual_spec
                ~column_types:manual_types
                "alpha AND beta"))
        = [ 0L ]);
  check "duplicate coerced export succeeds"
    (match
       S.write_sqlite_file_with_options dup
         { S.no_write_options with
           wo_column_types = manual_types;
           wo_fts5 = [ ("ft", manual_spec) ] }
         (Filename.concat dir "dup.db")
     with
     | Ok wr -> wr.S.wr_fts5_tables = 1
     | Error _ -> false);
  (* the same shape in a sqlite file: import keeps the
     logical rows (stable), derivation derives *)
  let dup_fixture = Filename.concat dir "dup_fixture.db" in
  let ddb = open_sqlite dup_fixture in
  exec_ok ddb
    "CREATE TABLE badkey_src(k, a);\
     INSERT INTO badkey_src VALUES \
     (NULL,'x'),('abc','y'),(2,'z');\
     CREATE VIRTUAL TABLE ft_badkey USING \
     fts5(a, content='badkey_src', content_rowid='k');\
     INSERT INTO ft_badkey(ft_badkey) VALUES('rebuild')";
  Sqlite_store.close ddb;
  let dduck, dreport = die (S.import_to_duck dup_fixture) in
  check "duplicate coerced import keeps logical rows"
    (dreport.S.ir_skipped = []
     && die (Duck_db.select_all dduck "ft_badkey")
        = [ [ t "x" ]; [ t "y" ]; [ t "z" ] ]);
  let doptions, dsor =
    die (S.write_options_of_sqlite_file dup_fixture)
  in
  check "duplicate coerced derivation derives"
    (List.mem_assoc "ft_badkey" doptions.S.wo_fts5
     && not
          (List.exists
             (fun (name, _) -> name = "ft_badkey")
             dsor.S.sor_skipped));
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
