(* Phase 62: writer MATCH FULL + DEFERRABLE foreign
   keys (Sqlite_file wfk_match / wfk_deferrable).
   Rendering order ON DELETE, ON UPDATE, MATCH FULL,
   DEFERRABLE clause; defaults (MATCH SIMPLE, NOT
   DEFERRABLE) render nothing.  Snapshot validation:
   MATCH FULL is judged by its standard meaning
   (all-NULL or all-non-NULL with a parent row;
   partial-NULL refuses by name) even though sqlite
   itself parses any MATCH name and enforces SIMPLE
   for all of them (verified on 3.45.1: a partial-NULL
   row inserts under foreign_keys=ON and
   foreign_key_check is silent), and DEFERRABLE does
   not relax the snapshot check.  Read back here
   through the native reader.  Synthetic data only.
   Live sqlite semantics (deferred violation raised at
   COMMIT, initially-immediate deferrable via PRAGMA
   defer_foreign_keys, RESTRICT staying immediate,
   MATCH FULL non-enforcement) were verified against
   Python sqlite3 on a file this test exports when
   DUCK62_DIFF_OUT is set; see docs/DUCK-DB.md
   phase 62. *)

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
      (label ^ "_" ^ string_of_int (Unix.getpid ()) ^ "_"
       ^ string_of_int (int_of_float (Unix.gettimeofday ())))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let contains_sub s sub =
  let n = String.length s and m = String.length sub in
  let rec go i =
    i + m <= n && (String.sub s i m = sub || go (i + 1))
  in
  m = 0 || go 0

let idx name table columns unique =
  { S.wi_name = name; wi_table = table;
    wi_columns = columns; wi_unique = unique;
    wi_where = None; wi_order = []; wi_keys = [] }

let tc ?(pk = []) ?(fks = []) () =
  { S.wtc_primary_key = pk; wtc_not_null = [];
    wtc_defaults = []; wtc_checks = [];
    wtc_foreign_keys = fks; wtc_autoincrement = false;
    wtc_primary_key_order = [] }

let fk ?(on_delete = S.Wfk_no_action)
    ?(on_update = S.Wfk_no_action)
    ?(match_ = S.Wfk_match_simple)
    ?(deferrable = S.Wfk_not_deferrable) columns ref_table
    ref_columns =
  { S.wfk_columns = columns; wfk_ref_table = ref_table;
    wfk_ref_columns = ref_columns;
    wfk_on_delete = on_delete; wfk_on_update = on_update;
    wfk_match = match_; wfk_deferrable = deferrable }

let deferred = S.Wfk_deferrable_initially_deferred
let immediate = S.Wfk_deferrable_initially_immediate
let full = S.Wfk_match_full

(* the main synthetic shape, also exported for the
   Python sqlite3 differential *)
let make_main () =
  let db = Duck_db.open_db () in
  let table name cols rows =
    die (Duck_db.create_table db name cols);
    die (Duck_db.import_rows db name rows)
  in
  table "par" [ "id"; "code" ]
    [ [ Duck_db.Int 7L; Duck_db.Text "x" ];
      [ Duck_db.Int 8L; Duck_db.Text "y" ] ];
  table "parc" [ "a"; "b" ]
    [ [ Duck_db.Int 1L; Duck_db.Int 2L ];
      [ Duck_db.Int 3L; Duck_db.Int 4L ];
      (* a NULL-component parent key row: legal under
         the rowid-PK quirk, still no MATCH FULL parent
         for a partial-NULL child *)
      [ Duck_db.Int 5L; Duck_db.Null ] ];
  table "ch_def" [ "pid" ]
    [ [ Duck_db.Int 7L ]; [ Duck_db.Null ] ];
  table "ch_imm" [ "pid" ] [ [ Duck_db.Int 8L ] ];
  table "ch_plain" [ "pid" ] [ [ Duck_db.Int 7L ] ];
  table "ch_full" [ "x"; "y" ]
    [ [ Duck_db.Int 1L; Duck_db.Int 2L ];
      [ Duck_db.Null; Duck_db.Null ];
      (* parent-affinity matching under MATCH FULL *)
      [ Duck_db.Text "003"; Duck_db.Int 4L ] ];
  table "ch_both" [ "x"; "y" ]
    [ [ Duck_db.Int 3L; Duck_db.Int 4L ] ];
  table "ch_simple" [ "x"; "y" ]
    [ (* partial NULL passes MATCH SIMPLE *)
      [ Duck_db.Int 9L; Duck_db.Null ];
      [ Duck_db.Null; Duck_db.Int 2L ] ];
  table "ch_full1" [ "pid" ]
    [ [ Duck_db.Null ]; [ Duck_db.Int 7L ] ];
  table "ch_code" [ "pcode" ]
    [ [ Duck_db.Text "x" ]; [ Duck_db.Null ] ];
  table "emp" [ "id"; "mgr" ]
    [ [ Duck_db.Int 1L; Duck_db.Null ];
      [ Duck_db.Int 2L; Duck_db.Int 1L ] ];
  table "worp" [ "a"; "b" ]
    [ [ Duck_db.Int 5L; Duck_db.Int 6L ] ];
  table "ch_wor" [ "x"; "y" ]
    [ [ Duck_db.Int 5L; Duck_db.Int 6L ];
      [ Duck_db.Null; Duck_db.Null ] ];
  let options =
    { S.wo_column_types =
        [ ("par", [ ("id", "INTEGER"); ("code", "TEXT") ]);
          ("parc", [ ("a", "INT"); ("b", "INT") ]);
          ("emp", [ ("id", "INTEGER") ]) ];
      wo_indexes = [ idx "par_code" "par" [ "code" ] true ];
      wo_without_rowid = [ ("worp", [ "a"; "b" ]) ];
      wo_without_rowid_order = [];
      wo_fts5 = []; wo_rtree = []; wo_geopoly = [];
      wo_constraints =
        [ ("par", tc ~pk:[ "id" ] ());
          ("parc", tc ~pk:[ "a"; "b" ] ());
          ( "ch_def",
            tc ~fks:[ fk ~deferrable:deferred [ "pid" ] "par" [] ]
              () );
          ( "ch_imm",
            tc
              ~fks:
                [ fk ~on_delete:S.Wfk_cascade
                    ~deferrable:immediate [ "pid" ] "par" [] ]
              () );
          ( "ch_plain",
            tc
              ~fks:
                [ fk ~deferrable:S.Wfk_deferrable [ "pid" ]
                    "par" [] ]
              () );
          ( "ch_full",
            tc
              ~fks:
                [ fk ~on_delete:S.Wfk_set_null ~match_:full
                    [ "x"; "y" ] "parc" [ "a"; "b" ] ]
              () );
          ( "ch_both",
            tc
              ~fks:
                [ fk ~on_delete:S.Wfk_restrict
                    ~on_update:S.Wfk_cascade ~match_:full
                    ~deferrable:deferred [ "x"; "y" ] "parc"
                    [ "a"; "b" ] ]
              () );
          ( "ch_simple",
            tc ~fks:[ fk [ "x"; "y" ] "parc" [ "a"; "b" ] ] () );
          ( "ch_full1",
            tc ~fks:[ fk ~match_:full [ "pid" ] "par" [] ] () );
          ( "ch_code",
            tc
              ~fks:
                [ fk ~match_:full
                    ~deferrable:S.Wfk_deferrable [ "pcode" ]
                    "par" [ "code" ] ]
              () );
          ( "emp",
            tc ~pk:[ "id" ]
              ~fks:
                [ fk ~deferrable:deferred [ "mgr" ] "emp" [] ]
              () );
          ( "ch_wor",
            tc
              ~fks:
                [ fk ~match_:full ~deferrable:immediate
                    [ "x"; "y" ] "worp" [ "a"; "b" ] ]
              () ) ] }
  in
  (db, options)

let () =
  let dir = temp_dir "duck62" in
  let db, options = make_main () in
  let path = Filename.concat dir "main.db" in
  let report =
    die (S.write_sqlite_file_with_options db options path)
  in
  check "report counts match-full and deferrable fks"
    (report.wr_match_full_fks = 5
     && report.wr_deferrable_fks = 7
     && report.wr_tables = 13);
  check "report constraint clause count"
    (* 3 primary keys + 10 foreign keys *)
    (report.wr_constraints = 13);
  let schema = die (S.read_schema path) in
  let sql_of name =
    (List.find (fun e -> e.S.se_name = name) schema).S.se_sql
  in
  check "deferred clause rendering"
    (sql_of "ch_def"
     = Some
         "CREATE TABLE \"ch_def\" (\"pid\", FOREIGN KEY \
          (\"pid\") REFERENCES \"par\" (\"id\") DEFERRABLE \
          INITIALLY DEFERRED)");
  check "immediate clause rendering after on-delete"
    (sql_of "ch_imm"
     = Some
         "CREATE TABLE \"ch_imm\" (\"pid\", FOREIGN KEY \
          (\"pid\") REFERENCES \"par\" (\"id\") ON DELETE \
          CASCADE DEFERRABLE INITIALLY IMMEDIATE)");
  check "plain deferrable rendering"
    (sql_of "ch_plain"
     = Some
         "CREATE TABLE \"ch_plain\" (\"pid\", FOREIGN KEY \
          (\"pid\") REFERENCES \"par\" (\"id\") DEFERRABLE)");
  check "match full rendering"
    (sql_of "ch_full"
     = Some
         "CREATE TABLE \"ch_full\" (\"x\", \"y\", FOREIGN \
          KEY (\"x\", \"y\") REFERENCES \"parc\" (\"a\", \
          \"b\") ON DELETE SET NULL MATCH FULL)");
  check "match full plus deferred rendering order"
    (sql_of "ch_both"
     = Some
         "CREATE TABLE \"ch_both\" (\"x\", \"y\", FOREIGN \
          KEY (\"x\", \"y\") REFERENCES \"parc\" (\"a\", \
          \"b\") ON DELETE RESTRICT ON UPDATE CASCADE \
          MATCH FULL DEFERRABLE INITIALLY DEFERRED)");
  check "simple default renders nothing"
    (sql_of "ch_simple"
     = Some
         "CREATE TABLE \"ch_simple\" (\"x\", \"y\", FOREIGN \
          KEY (\"x\", \"y\") REFERENCES \"parc\" (\"a\", \
          \"b\"))");
  check "single-column match full rendering"
    (sql_of "ch_full1"
     = Some
         "CREATE TABLE \"ch_full1\" (\"pid\", FOREIGN KEY \
          (\"pid\") REFERENCES \"par\" (\"id\") MATCH FULL)");
  check "unique-index parent match full deferrable"
    (sql_of "ch_code"
     = Some
         "CREATE TABLE \"ch_code\" (\"pcode\", FOREIGN KEY \
          (\"pcode\") REFERENCES \"par\" (\"code\") MATCH \
          FULL DEFERRABLE)");
  check "self-reference deferred rendering"
    (sql_of "emp"
     = Some
         "CREATE TABLE \"emp\" (\"id\" INTEGER PRIMARY KEY, \
          \"mgr\", FOREIGN KEY (\"mgr\") REFERENCES \"emp\" \
          (\"id\") DEFERRABLE INITIALLY DEFERRED)");
  check "without-rowid parent match full immediate"
    (sql_of "ch_wor"
     = Some
         "CREATE TABLE \"ch_wor\" (\"x\", \"y\", FOREIGN \
          KEY (\"x\", \"y\") REFERENCES \"worp\" (\"a\", \
          \"b\") MATCH FULL DEFERRABLE INITIALLY \
          IMMEDIATE)");
  let imported, irep = die (S.import_to_duck path) in
  check "reader imports all tables back"
    (List.length irep.ir_imported = 13);
  check "match full rows import back unchanged"
    (die (Duck_db.select_all imported "ch_full")
     = [ [ Duck_db.Int 1L; Duck_db.Int 2L ];
         [ Duck_db.Null; Duck_db.Null ];
         [ Duck_db.Text "003"; Duck_db.Int 4L ] ]);
  check "simple partial-null rows import back unchanged"
    (die (Duck_db.select_all imported "ch_simple")
     = [ [ Duck_db.Int 9L; Duck_db.Null ];
         [ Duck_db.Null; Duck_db.Int 2L ] ]);
  (* ---- refusals: named, no file left ---- *)
  let refuse name db options target needle =
    let p = Filename.concat dir target in
    match S.write_sqlite_file_with_options db options p with
    | Error msg ->
        check name
          (contains_sub msg needle && not (Sys.file_exists p))
    | Ok _ -> check name false
  in
  let pair_db child_rows =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "parc" [ "a"; "b" ]);
    die
      (Duck_db.import_rows d "parc"
         [ [ Duck_db.Int 1L; Duck_db.Int 2L ];
           [ Duck_db.Int 5L; Duck_db.Null ] ]);
    die (Duck_db.create_table d "t" [ "x"; "y" ]);
    die (Duck_db.import_rows d "t" child_rows);
    d
  in
  let pair_opts fk_value =
    { S.no_write_options with
      wo_constraints =
        [ ("parc", tc ~pk:[ "a"; "b" ] ());
          ("t", tc ~fks:[ fk_value ] ()) ] }
  in
  let full_fk = fk ~match_:full [ "x"; "y" ] "parc" [ "a"; "b" ] in
  refuse "match full partial-null (value,null) refused"
    (pair_db [ [ Duck_db.Int 1L; Duck_db.Null ] ])
    (pair_opts full_fk) "r01.db" "partial-NULL";
  refuse "match full partial-null (null,value) refused"
    (pair_db [ [ Duck_db.Null; Duck_db.Int 2L ] ])
    (pair_opts full_fk) "r02.db" "MATCH FULL";
  refuse "match full partial-null matching null parent refused"
    (pair_db [ [ Duck_db.Int 5L; Duck_db.Null ] ])
    (pair_opts full_fk) "r03.db" "partial-NULL";
  refuse "match full no parent row refused"
    (pair_db [ [ Duck_db.Int 9L; Duck_db.Int 9L ] ])
    (pair_opts full_fk) "r04.db" "no parent row";
  refuse "match full deferred partial-null refused"
    (pair_db [ [ Duck_db.Int 1L; Duck_db.Null ] ])
    (pair_opts
       (fk ~match_:full ~deferrable:deferred [ "x"; "y" ]
          "parc" [ "a"; "b" ]))
    "r05.db" "partial-NULL";
  let single_db child_rows =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "par" [ "id" ]);
    die (Duck_db.import_rows d "par" [ [ Duck_db.Int 7L ] ]);
    die (Duck_db.create_table d "t" [ "pid" ]);
    die (Duck_db.import_rows d "t" child_rows);
    d
  in
  let single_opts fk_value =
    { S.no_write_options with
      wo_column_types = [ ("par", [ ("id", "INTEGER") ]) ];
      wo_constraints =
        [ ("par", tc ~pk:[ "id" ] ());
          ("t", tc ~fks:[ fk_value ] ()) ] }
  in
  refuse "deferred snapshot violation refused"
    (single_db [ [ Duck_db.Int 99L ] ])
    (single_opts (fk ~deferrable:deferred [ "pid" ] "par" []))
    "r06.db" "no parent row";
  refuse "plain deferrable snapshot violation refused"
    (single_db [ [ Duck_db.Int 99L ] ])
    (single_opts
       (fk ~deferrable:S.Wfk_deferrable [ "pid" ] "par" []))
    "r07.db" "no parent row";
  refuse "immediate snapshot violation refused"
    (single_db [ [ Duck_db.Int 99L ] ])
    (single_opts (fk ~deferrable:immediate [ "pid" ] "par" []))
    "r08.db" "no parent row";
  refuse "single-column match full no parent refused"
    (single_db [ [ Duck_db.Int 99L ] ])
    (single_opts (fk ~match_:full [ "pid" ] "par" []))
    "r09.db" "no parent row";
  (* acceptance contrasts, each its own export *)
  let accept name db options target =
    let p = Filename.concat dir target in
    match S.write_sqlite_file_with_options db options p with
    | Ok _ -> check name (Sys.file_exists p)
    | Error _ -> check name false
  in
  accept "match simple partial-null accepted"
    (pair_db [ [ Duck_db.Int 9L; Duck_db.Null ] ])
    (pair_opts (fk [ "x"; "y" ] "parc" [ "a"; "b" ]))
    "a01.db";
  accept "match full all-null accepted"
    (pair_db [ [ Duck_db.Null; Duck_db.Null ] ])
    (pair_opts full_fk) "a02.db";
  accept "match full deferred satisfied accepted"
    (pair_db [ [ Duck_db.Int 1L; Duck_db.Int 2L ] ])
    (pair_opts
       (fk ~match_:full ~deferrable:deferred [ "x"; "y" ]
          "parc" [ "a"; "b" ]))
    "a03.db";
  accept "deferred null child accepted"
    (single_db [ [ Duck_db.Null ] ])
    (single_opts (fk ~deferrable:deferred [ "pid" ] "par" []))
    "a04.db";
  (* ---- differential export for Python sqlite3 ---- *)
  (match Sys.getenv_opt "DUCK62_DIFF_OUT" with
   | None -> ()
   | Some out ->
       let db, options = make_main () in
       ignore
         (die (S.write_sqlite_file_with_options db options out)));
  Printf.printf "%d ok, %d fail\n" (!total - !failures)
    !failures;
  if !failures > 0 then exit 1
