(* Phase 57: writer constraints (Sqlite_file
   wo_constraints): rowid-table PRIMARY KEY (INTEGER
   rowid alias + autoindex keys), NOT NULL, DEFAULT,
   CHECK (bounded expression AST, sqlite three-valued
   evaluation) and FOREIGN KEY (MATCH SIMPLE, parent
   affinity comparison), all validated against the
   snapshot before any file is created.  Read back here
   through the native reader.  Synthetic data only.
   The same shapes were verified against Python
   sqlite3 (integrity_check, foreign_key_check, live
   constraint refusals, cascade/set-null actions,
   default inserts) on a file this test exports when
   DUCK57_DIFF_OUT is set; see docs/DUCK-DB.md
   phase 57. *)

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

let scan path name =
  let tables = die (S.read_tables path) in
  let ti = List.find (fun t -> t.S.ti_name = name) tables in
  (ti, die (S.scan_table path ti))

let scan_index path name =
  let schema = die (S.read_schema path) in
  let e = List.find (fun e -> e.S.se_name = name) schema in
  die
    (S.with_image path (fun img ->
         S.scan_index_btree img e.S.se_rootpage))

let idx name table columns unique =
  { S.wi_name = name; wi_table = table;
    wi_columns = columns; wi_unique = unique;
    wi_where = None; wi_order = []; wi_keys = [] }

let tc ?(pk = []) ?(nn = []) ?(defaults = []) ?(checks = [])
    ?(fks = []) () =
  { S.wtc_primary_key = pk; wtc_not_null = nn;
    wtc_defaults = defaults; wtc_checks = checks;
    wtc_foreign_keys = fks; wtc_autoincrement = false;
    wtc_primary_key_order = [] }

let fk columns ref_table ref_columns on_delete on_update =
  { S.wfk_columns = columns; wfk_ref_table = ref_table;
    wfk_ref_columns = ref_columns;
    wfk_on_delete = on_delete; wfk_on_update = on_update;
    wfk_match = S.Wfk_match_simple;
    wfk_deferrable = S.Wfk_not_deferrable }

let col c = S.Wc_column c
let int i = S.Wc_int (Int64.of_int i)
let cmp op a b = S.Wc_compare (op, a, b)
let named name expr = { S.wc_name = Some name; wc_expr = expr }
let unnamed expr = { S.wc_name = None; wc_expr = expr }

let () =
  let dir = temp_dir "duck57" in
  (* ---- INTEGER PRIMARY KEY rowid alias: auto-assign,
     affinity, NOT NULL, DEFAULT, named CHECK, index on
     the alias column ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "ip" [ "id"; "v"; "n" ]);
  die
    (Duck_db.import_rows db "ip"
       [ [ Duck_db.Int 10L; Duck_db.Text "a"; Duck_db.Int 1L ];
         [ Duck_db.Null; Duck_db.Text "b"; Duck_db.Int 2L ];
         [ Duck_db.Text "007"; Duck_db.Text "c";
           Duck_db.Int 3L ];
         [ Duck_db.Int (-5L); Duck_db.Text "d";
           Duck_db.Int 4L ];
         [ Duck_db.Null; Duck_db.Text "e"; Duck_db.Int 5L ] ]);
  let path = Filename.concat dir "ip.db" in
  let report =
    die
      (S.write_sqlite_file_with_options db
         { S.no_write_options with
           wo_column_types =
             [ ( "ip",
                 [ ("id", "INTEGER"); ("v", "TEXT");
                   ("n", "INT") ] ) ];
           wo_indexes =
             [ idx "ip_v" "ip" [ "v" ] false;
               idx "ip_id" "ip" [ "id" ] false ];
           wo_constraints =
             [ ( "ip",
                 tc ~pk:[ "id" ] ~nn:[ "n" ]
                   ~defaults:[ ("n", S.Wd_int 5L) ]
                   ~checks:
                     [ named "pos"
                         (cmp S.Wc_gt (col "n") (int 0)) ]
                   () ) ] }
         path)
  in
  check "report counts constraint clauses"
    (report.wr_constraints = 4 && report.wr_tables = 1
     && report.wr_rows = 5 && report.wr_indexes = 2);
  let ti, rows = scan path "ip" in
  check "reader sees rowid alias"
    (ti.S.ti_rowid_alias = Some "id");
  check "alias rows in rowid order, id = rowid"
    (rows
     = [ (-5L,
          [ S.Int (-5L); S.Text "d"; S.Int 4L ]);
         (7L, [ S.Int 7L; S.Text "c"; S.Int 3L ]);
         (10L, [ S.Int 10L; S.Text "a"; S.Int 1L ]);
         (11L, [ S.Int 11L; S.Text "b"; S.Int 2L ]);
         (12L, [ S.Int 12L; S.Text "e"; S.Int 5L ]) ]);
  let schema = die (S.read_schema path) in
  check "alias schema sql, no autoindex row"
    (List.length schema = 3
     && List.exists
          (fun e ->
            e.S.se_type = "table"
            && e.S.se_sql
               = Some
                   "CREATE TABLE \"ip\" (\"id\" INTEGER \
                    PRIMARY KEY, \"v\" TEXT, \"n\" INT NOT \
                    NULL DEFAULT 5, CONSTRAINT \"pos\" \
                    CHECK ((\"n\" > 0)))")
          schema);
  check "index on alias column carries effective ids"
    (scan_index path "ip_id"
     = [ [ S.Int (-5L); S.Int (-5L) ];
         [ S.Int 7L; S.Int 7L ];
         [ S.Int 10L; S.Int 10L ];
         [ S.Int 11L; S.Int 11L ];
         [ S.Int 12L; S.Int 12L ] ]);
  check "index suffix is the assigned rowid"
    (scan_index path "ip_v"
     = [ [ S.Text "a"; S.Int 10L ];
         [ S.Text "b"; S.Int 11L ];
         [ S.Text "c"; S.Int 7L ];
         [ S.Text "d"; S.Int (-5L) ];
         [ S.Text "e"; S.Int 12L ] ]);
  let imported, _irep = die (S.import_to_duck path) in
  check "import round trip resolves alias ids"
    (die (Duck_db.select_all imported "ip")
     = [ [ Duck_db.Int (-5L); Duck_db.Text "d";
           Duck_db.Int 4L ];
         [ Duck_db.Int 7L; Duck_db.Text "c";
           Duck_db.Int 3L ];
         [ Duck_db.Int 10L; Duck_db.Text "a";
           Duck_db.Int 1L ];
         [ Duck_db.Int 11L; Duck_db.Text "b";
           Duck_db.Int 2L ];
         [ Duck_db.Int 12L; Duck_db.Text "e";
           Duck_db.Int 5L ] ]);
  (* ---- composite rowid PK: autoindex, NULL key
     components allowed and never conflicting ---- *)
  let db2 = Duck_db.open_db () in
  die (Duck_db.create_table db2 "p" [ "a"; "b"; "v" ]);
  die
    (Duck_db.import_rows db2 "p"
       [ [ Duck_db.Null; Duck_db.Int 1L; Duck_db.Text "x" ];
         [ Duck_db.Null; Duck_db.Int 1L; Duck_db.Text "y" ];
         [ Duck_db.Text "k"; Duck_db.Null;
           Duck_db.Text "z" ];
         [ Duck_db.Text "k"; Duck_db.Int 1L;
           Duck_db.Text "w" ];
         [ Duck_db.Text "a"; Duck_db.Int 2L;
           Duck_db.Text "u" ] ]);
  die (Duck_db.create_table db2 "code_t" [ "code"; "v" ]);
  die
    (Duck_db.import_rows db2 "code_t"
       [ [ Duck_db.Text "m"; Duck_db.Int 1L ];
         [ Duck_db.Text "a"; Duck_db.Int 2L ] ]);
  let p2 = Filename.concat dir "pk.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options db2
          { S.no_write_options with
            wo_column_types =
              [ ( "p",
                  [ ("a", "TEXT"); ("b", "INT") ] );
                ("code_t", [ ("code", "TEXT") ]) ];
            wo_constraints =
              [ ("p", tc ~pk:[ "a"; "b" ] ());
                ( "code_t",
                  tc ~pk:[ "code" ] ~nn:[ "code" ] () ) ] }
          p2));
  let schema2 = die (S.read_schema p2) in
  check "autoindex schema rows carry NULL sql"
    (List.exists
       (fun e ->
         e.S.se_type = "index"
         && e.S.se_name = "sqlite_autoindex_p_1"
         && e.S.se_table = "p" && e.S.se_sql = None)
       schema2
     && List.exists
          (fun e ->
            e.S.se_name = "sqlite_autoindex_code_t_1"
            && e.S.se_sql = None)
          schema2);
  check "composite autoindex order, NULLs first"
    (scan_index p2 "sqlite_autoindex_p_1"
     = [ [ S.Null; S.Int 1L; S.Int 1L ];
         [ S.Null; S.Int 1L; S.Int 2L ];
         [ S.Text "a"; S.Int 2L; S.Int 5L ];
         [ S.Text "k"; S.Null; S.Int 3L ];
         [ S.Text "k"; S.Int 1L; S.Int 4L ] ]);
  check "single TEXT key autoindex order"
    (scan_index p2 "sqlite_autoindex_code_t_1"
     = [ [ S.Text "a"; S.Int 2L ];
         [ S.Text "m"; S.Int 1L ] ]);
  let _, p_rows = scan p2 "p" in
  check "rowid table scan keeps insertion rowids"
    (List.map fst p_rows = [ 1L; 2L; 3L; 4L; 5L ]);
  (* ---- DEFAULT literal forms ---- *)
  let db3 = Duck_db.open_db () in
  die
    (Duck_db.create_table db3 "df"
       [ "a"; "b"; "c"; "d"; "e"; "f"; "g"; "h" ]);
  die
    (Duck_db.import_rows db3 "df"
       [ [ Duck_db.Int 1L; Duck_db.Text "x";
           Duck_db.Text "1.5"; Duck_db.Text "y";
           Duck_db.Int 0L; Duck_db.Int 1L;
           Duck_db.Text "t"; Duck_db.Null ] ]);
  let p3 = Filename.concat dir "df.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options db3
          { S.no_write_options with
            wo_constraints =
              [ ( "df",
                  tc
                    ~defaults:
                      [ ("a", S.Wd_int (-3L));
                        ("b", S.Wd_text "o'clock");
                        ("c", S.Wd_real 1.5);
                        ("d", S.Wd_blob "\x00\xff");
                        ("e", S.Wd_true);
                        ("f", S.Wd_false);
                        ("g", S.Wd_current_timestamp);
                        ("h", S.Wd_null) ]
                    () ) ] }
          p3));
  let schema3 = die (S.read_schema p3) in
  check "default literal rendering"
    (List.exists
       (fun e ->
         e.S.se_sql
         = Some
             "CREATE TABLE \"df\" (\"a\" DEFAULT -3, \"b\" \
              DEFAULT 'o''clock', \"c\" DEFAULT \
              1.5, \"d\" DEFAULT X'00ff', \"e\" DEFAULT \
              TRUE, \"f\" DEFAULT FALSE, \"g\" DEFAULT \
              CURRENT_TIMESTAMP, \"h\" DEFAULT NULL)")
       schema3);
  (* ---- CHECK evaluation semantics: affinity, NULL
     passes, arithmetic, IN/BETWEEN/LIKE, functions ---- *)
  let db4 = Duck_db.open_db () in
  die (Duck_db.create_table db4 "ck" [ "a"; "b"; "c" ]);
  die
    (Duck_db.import_rows db4 "ck"
       [ [ Duck_db.Int 7L; Duck_db.Text "7";
           Duck_db.Text "xyz" ];
         [ Duck_db.Null; Duck_db.Text "7";
           Duck_db.Text "x" ] ]);
  let checks =
    [ unnamed
        (S.Wc_or
           ( cmp S.Wc_gt (col "a") (int 0),
             S.Wc_is_null (col "a") ));
      (* TEXT column affinity: '7' = 7 *)
      unnamed (cmp S.Wc_eq (col "b") (int 7));
      (* INTEGER column affinity: 7 = '007'; NULL row
         evaluates NULL and passes *)
      unnamed (cmp S.Wc_eq (col "a") (S.Wc_text "007"));
      unnamed
        (cmp S.Wc_gt
           (S.Wc_add (col "a", int 1))
           (int 7));
      unnamed
        (cmp S.Wc_ge
           (S.Wc_coalesce [ col "a"; int 10 ])
           (int 7));
      unnamed
        (S.Wc_or
           ( cmp S.Wc_eq
               (S.Wc_abs (S.Wc_sub (col "a", int 10)))
               (int 3),
             S.Wc_is_null (col "a") ));
      unnamed
        (S.Wc_or
           ( S.Wc_in (false, col "a", [ int 7; int 8 ]),
             S.Wc_is_null (col "a") ));
      unnamed
        (S.Wc_or
           ( S.Wc_between (false, col "a", int 1, int 10),
             S.Wc_is_null (col "a") ));
      unnamed (S.Wc_like (false, col "c", S.Wc_text "X%"));
      unnamed
        (cmp S.Wc_ge
           (S.Wc_length (col "c"))
           (int 1));
      unnamed
        (cmp S.Wc_eq
           (S.Wc_lower (S.Wc_text "AbC"))
           (S.Wc_text "abc"));
      unnamed
        (cmp S.Wc_eq
           (S.Wc_typeof (col "b"))
           (S.Wc_text "text"));
      (* division by zero is NULL, and NULL passes *)
      unnamed
        (cmp S.Wc_gt
           (S.Wc_div (col "a", int 0))
           (int 1));
      (* empty IN is false even for NULL *)
      unnamed
        (cmp S.Wc_eq
           (S.Wc_in (false, col "a", []))
           (int 0));
      unnamed
        (S.Wc_not (cmp S.Wc_lt (col "a") (int 0))) ]
  in
  let p4 = Filename.concat dir "ck.db" in
  let rep4 =
    die
      (S.write_sqlite_file_with_options db4
         { S.no_write_options with
           wo_column_types =
             [ ( "ck",
                 [ ("a", "INTEGER"); ("b", "TEXT");
                   ("c", "TEXT") ] ) ];
           wo_constraints =
             [ ("ck", tc ~checks ()) ] }
         p4)
  in
  check "check semantics export passes"
    (rep4.wr_constraints = List.length checks);
  let imported4, _ = die (S.import_to_duck p4) in
  check "check table imports back"
    (die (Duck_db.select_all imported4 "ck")
     = [ [ Duck_db.Int 7L; Duck_db.Text "7";
           Duck_db.Text "xyz" ];
         [ Duck_db.Null; Duck_db.Text "7";
           Duck_db.Text "x" ] ]);
  (* ---- FOREIGN KEY: alias parent, unique-index
     parent, composite parent, self reference, WITHOUT
     ROWID parent, parent-affinity matching ---- *)
  let db5 = Duck_db.open_db () in
  die (Duck_db.create_table db5 "par" [ "id"; "code" ]);
  die
    (Duck_db.import_rows db5 "par"
       [ [ Duck_db.Int 7L; Duck_db.Text "x" ];
         [ Duck_db.Int 8L; Duck_db.Text "y" ] ]);
  die (Duck_db.create_table db5 "ch" [ "pid"; "pcode" ]);
  die
    (Duck_db.import_rows db5 "ch"
       [ [ Duck_db.Int 7L; Duck_db.Text "x" ];
         (* text '007' matches INTEGER parent 7 *)
         [ Duck_db.Text "007"; Duck_db.Null ];
         [ Duck_db.Null; Duck_db.Text "y" ] ]);
  die (Duck_db.create_table db5 "parc" [ "a"; "b" ]);
  die
    (Duck_db.import_rows db5 "parc"
       [ [ Duck_db.Int 1L; Duck_db.Int 2L ];
         [ Duck_db.Int 3L; Duck_db.Int 4L ] ]);
  die (Duck_db.create_table db5 "chc" [ "x"; "y" ]);
  die
    (Duck_db.import_rows db5 "chc"
       [ [ Duck_db.Int 1L; Duck_db.Int 2L ];
         (* partial NULL passes MATCH SIMPLE *)
         [ Duck_db.Int 9L; Duck_db.Null ] ]);
  die (Duck_db.create_table db5 "emp" [ "id"; "mgr" ]);
  die
    (Duck_db.import_rows db5 "emp"
       [ [ Duck_db.Int 1L; Duck_db.Null ];
         [ Duck_db.Int 2L; Duck_db.Int 1L ] ]);
  die (Duck_db.create_table db5 "worp" [ "id"; "v" ]);
  die
    (Duck_db.import_rows db5 "worp"
       [ [ Duck_db.Int 5L; Duck_db.Text "e" ] ]);
  die (Duck_db.create_table db5 "chw" [ "wid" ]);
  die
    (Duck_db.import_rows db5 "chw"
       [ [ Duck_db.Int 5L ]; [ Duck_db.Null ] ]);
  let p5 = Filename.concat dir "fk.db" in
  let rep5 =
    die
      (S.write_sqlite_file_with_options db5
         { S.wo_column_types =
             [ ("par", [ ("id", "INTEGER"); ("code", "TEXT") ]);
               ("emp", [ ("id", "INTEGER") ]) ];
           wo_indexes = [ idx "par_code" "par" [ "code" ] true ];
           wo_without_rowid = [ ("worp", [ "id" ]) ];
           wo_without_rowid_order = [];
           wo_fts5 = []; wo_rtree = []; wo_geopoly = [];
           wo_constraints =
             [ ("par", tc ~pk:[ "id" ] ());
               ( "ch",
                 tc
                   ~fks:
                     [ fk [ "pid" ] "par" []
                         S.Wfk_cascade S.Wfk_no_action;
                       fk [ "pcode" ] "par" [ "code" ]
                         S.Wfk_no_action S.Wfk_set_null ]
                   () );
               ("parc", tc ~pk:[ "a"; "b" ] ());
               ( "chc",
                 tc
                   ~fks:
                     [ fk [ "x"; "y" ] "parc" [ "a"; "b" ]
                         S.Wfk_restrict S.Wfk_set_default ]
                   () );
               ( "emp",
                 tc ~pk:[ "id" ]
                   ~fks:
                     [ fk [ "mgr" ] "emp" []
                         S.Wfk_set_null S.Wfk_cascade ]
                   () );
               ( "chw",
                 tc
                   ~fks:
                     [ fk [ "wid" ] "worp" []
                         S.Wfk_no_action S.Wfk_no_action ]
                   () ) ] }
         p5)
  in
  check "foreign key export counts"
    (rep5.wr_constraints = 8 && rep5.wr_tables = 7);
  let schema5 = die (S.read_schema p5) in
  let sql_of name =
    (List.find (fun e -> e.S.se_name = name) schema5).S.se_sql
  in
  check "fk clause rendering with actions"
    (sql_of "ch"
     = Some
         "CREATE TABLE \"ch\" (\"pid\", \"pcode\", FOREIGN \
          KEY (\"pid\") REFERENCES \"par\" (\"id\") ON \
          DELETE CASCADE, FOREIGN KEY (\"pcode\") \
          REFERENCES \"par\" (\"code\") ON UPDATE SET \
          NULL)"
     && sql_of "chc"
        = Some
            "CREATE TABLE \"chc\" (\"x\", \"y\", FOREIGN \
             KEY (\"x\", \"y\") REFERENCES \"parc\" \
             (\"a\", \"b\") ON DELETE RESTRICT ON UPDATE \
             SET DEFAULT)");
  let imported5, irep5 = die (S.import_to_duck p5) in
  check "fk file imports back all tables"
    (List.length irep5.ir_imported = 7
     && die (Duck_db.select_all imported5 "ch")
        = [ [ Duck_db.Int 7L; Duck_db.Text "x" ];
            [ Duck_db.Text "007"; Duck_db.Null ];
            [ Duck_db.Null; Duck_db.Text "y" ] ]);
  (* ---- big alias key + big autoindex key ---- *)
  let n_big = 20000 in
  let dbb = Duck_db.open_db () in
  die (Duck_db.create_table dbb "big" [ "id"; "body" ]);
  die
    (Duck_db.import_rows dbb "big"
       (List.init n_big (fun i ->
            let id = (i * 7919) mod n_big in
            [ Duck_db.Int (Int64.of_int id);
              Duck_db.Text (Printf.sprintf "body-%05d" id) ])));
  die (Duck_db.create_table dbb "bigk" [ "a"; "b" ]);
  die
    (Duck_db.import_rows dbb "bigk"
       (List.init n_big (fun i ->
            let a = (i * 7919) mod n_big in
            [ Duck_db.Text (Printf.sprintf "k%05d" a);
              Duck_db.Int (Int64.of_int a) ])));
  let pb = Filename.concat dir "big.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options dbb
          { S.no_write_options with
            wo_column_types =
              [ ("big", [ ("id", "INTEGER") ]) ];
            wo_constraints =
              [ ("big", tc ~pk:[ "id" ] ());
                ("bigk", tc ~pk:[ "a" ] ()) ] }
          pb));
  let _, big_rows = scan pb "big" in
  check "20000-row alias scan in rowid order"
    (List.length big_rows = n_big
     && List.mapi
          (fun id (rowid, vs) ->
            rowid = Int64.of_int id
            && vs
               = [ S.Int (Int64.of_int id);
                   S.Text (Printf.sprintf "body-%05d" id) ])
          big_rows
        |> List.for_all Fun.id);
  let bigk_idx = scan_index pb "sqlite_autoindex_bigk_1" in
  check "20000-row autoindex in key order"
    (List.length bigk_idx = n_big
     && (List.mapi
           (fun a entry ->
             match entry with
             | [ S.Text k; S.Int rowid ] ->
                 k = Printf.sprintf "k%05d" a
                 && rowid >= 1L
                 && rowid <= Int64.of_int n_big
             | _ -> false)
           bigk_idx
         |> List.for_all Fun.id)
     && List.fold_left
          (fun acc entry ->
            match entry with
            | [ _; S.Int rowid ] -> Int64.add acc rowid
            | _ -> -1L)
          0L bigk_idx
        = Int64.of_int (n_big * (n_big + 1) / 2));
  (* ---- extreme alias rowids: signed 9-byte varint,
     interior dividers over negative keys ---- *)
  let dbx = Duck_db.open_db () in
  die (Duck_db.create_table dbx "x" [ "id"; "v" ]);
  die
    (Duck_db.import_rows dbx "x"
       (List.map
          (fun id -> [ Duck_db.Int id; Duck_db.Text "v" ])
          [ Int64.max_int; 0L; Int64.min_int; -1L;
            72057594037927936L (* 2^56 *) ]));
  die (Duck_db.create_table dbx "neg" [ "id"; "v" ]);
  die
    (Duck_db.import_rows dbx "neg"
       (List.init 5000 (fun i ->
            let id = -((i * 7919) mod 5000) - 1 in
            [ Duck_db.Int (Int64.of_int id);
              Duck_db.Text "v" ])));
  let px = Filename.concat dir "extreme.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options dbx
          { S.no_write_options with
            wo_column_types =
              [ ("x", [ ("id", "INTEGER") ]);
                ("neg", [ ("id", "INTEGER") ]) ];
            wo_constraints =
              [ ("x", tc ~pk:[ "id" ] ());
                ("neg", tc ~pk:[ "id" ] ()) ] }
          px));
  let _, x_rows = scan px "x" in
  check "extreme alias rowids scan in order"
    (List.map fst x_rows
     = [ Int64.min_int; -1L; 0L; 72057594037927936L;
         Int64.max_int ]);
  let _, neg_rows = scan px "neg" in
  check "5000 negative alias rowids scan in order"
    (List.length neg_rows = 5000
     && List.mapi
          (fun i (rowid, _) ->
            rowid = Int64.of_int (i - 5000))
          neg_rows
        |> List.for_all Fun.id);
  (* ---- refusals: named, no file left ---- *)
  let refuse name db options target =
    let p = Filename.concat dir target in
    match S.write_sqlite_file_with_options db options p with
    | Error _ -> check name (not (Sys.file_exists p))
    | Ok _ -> check name false
  in
  let simple_db rows =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "t" [ "a"; "b" ]);
    die (Duck_db.import_rows d "t" rows);
    d
  in
  let one_row =
    simple_db [ [ Duck_db.Int 1L; Duck_db.Text "x" ] ]
  in
  let with_tc tc_value =
    { S.no_write_options with
      wo_constraints = [ ("t", tc_value) ] }
  in
  refuse "constraints unknown table refused" one_row
    { S.no_write_options with
      wo_constraints = [ ("nope", tc ~pk:[ "a" ] ()) ] }
    "r01.db";
  refuse "duplicate constraints table refused" one_row
    { S.no_write_options with
      wo_constraints =
        [ ("t", tc ~pk:[ "a" ] ()); ("t", tc ~nn:[ "a" ] ()) ] }
    "r02.db";
  refuse "primary key plus without-rowid refused" one_row
    { S.no_write_options with
      wo_without_rowid = [ ("t", [ "a" ]) ];
      wo_constraints = [ ("t", tc ~pk:[ "a" ] ()) ] }
    "r03.db";
  refuse "primary key unknown column refused" one_row
    (with_tc (tc ~pk:[ "nope" ] ())) "r04.db";
  refuse "primary key duplicate column refused" one_row
    (with_tc (tc ~pk:[ "a"; "a" ] ())) "r05.db";
  refuse "not-null unknown column refused" one_row
    (with_tc (tc ~nn:[ "nope" ] ())) "r06.db";
  refuse "default unknown column refused" one_row
    (with_tc (tc ~defaults:[ ("nope", S.Wd_int 1L) ] ()))
    "r07.db";
  refuse "default duplicate column refused" one_row
    (with_tc
       (tc
          ~defaults:
            [ ("a", S.Wd_int 1L); ("a", S.Wd_int 2L) ]
          ()))
    "r08.db";
  refuse "default non-finite real refused" one_row
    (with_tc (tc ~defaults:[ ("a", S.Wd_real Float.infinity) ] ()))
    "r09.db";
  refuse "default text with NUL refused" one_row
    (with_tc (tc ~defaults:[ ("a", S.Wd_text "x\000y") ] ()))
    "r10.db";
  refuse "check unknown column refused" one_row
    (with_tc
       (tc
          ~checks:
            [ unnamed (cmp S.Wc_gt (col "nope") (int 0)) ]
          ()))
    "r11.db";
  refuse "check empty coalesce refused" one_row
    (with_tc
       (tc ~checks:[ unnamed (S.Wc_coalesce []) ] ()))
    "r12.db";
  refuse "check reserved phrase refused" one_row
    (with_tc
       (tc
          ~checks:
            [ unnamed
                (cmp S.Wc_ne (col "b")
                   (S.Wc_text "without rowid")) ]
          ()))
    "r13.db";
  refuse "not-null violation refused"
    (simple_db [ [ Duck_db.Null; Duck_db.Text "x" ] ])
    (with_tc (tc ~nn:[ "a" ] ())) "r14.db";
  refuse "check violation refused"
    (simple_db [ [ Duck_db.Int (-1L); Duck_db.Text "x" ] ])
    (with_tc
       (tc
          ~checks:
            [ named "pos" (cmp S.Wc_gt (col "a") (int 0)) ]
          ()))
    "r15.db";
  refuse "check text boolean false refused" one_row
    (with_tc
       (tc ~checks:[ unnamed (S.Wc_text "abc") ] ()))
    "r16.db";
  refuse "check abs overflow refused"
    (simple_db
       [ [ Duck_db.Int Int64.min_int; Duck_db.Text "x" ] ])
    (with_tc
       (tc
          ~checks:
            [ unnamed
                (cmp S.Wc_gt (S.Wc_abs (col "a")) (int 0)) ]
          ()))
    "r17.db";
  let alias_opts =
    { S.no_write_options with
      wo_column_types = [ ("t", [ ("a", "INTEGER") ]) ];
      wo_constraints = [ ("t", tc ~pk:[ "a" ] ()) ] }
  in
  refuse "alias datatype mismatch text refused"
    (simple_db [ [ Duck_db.Text "abc"; Duck_db.Text "x" ] ])
    alias_opts "r18.db";
  refuse "alias datatype mismatch real refused"
    (simple_db [ [ Duck_db.Text "1.5"; Duck_db.Text "x" ] ])
    alias_opts "r19.db";
  refuse "alias duplicate refused"
    (simple_db
       [ [ Duck_db.Int 1L; Duck_db.Text "x" ];
         [ Duck_db.Int 1L; Duck_db.Text "y" ] ])
    alias_opts "r20.db";
  refuse "alias duplicate after affinity refused"
    (simple_db
       [ [ Duck_db.Text "007"; Duck_db.Text "x" ];
         [ Duck_db.Int 7L; Duck_db.Text "y" ] ])
    alias_opts "r21.db";
  refuse "composite primary key duplicate refused"
    (simple_db
       [ [ Duck_db.Text "k"; Duck_db.Int 1L ];
         [ Duck_db.Text "k"; Duck_db.Int 1L ] ])
    (with_tc (tc ~pk:[ "a"; "b" ] ())) "r22.db";
  refuse "primary key duplicate after affinity refused"
    (simple_db
       [ [ Duck_db.Text "007"; Duck_db.Text "x" ];
         [ Duck_db.Int 7L; Duck_db.Text "y" ] ])
    { S.no_write_options with
      wo_column_types = [ ("t", [ ("a", "NUMERIC") ]) ];
      wo_constraints = [ ("t", tc ~pk:[ "a" ] ()) ] }
    "r23.db";
  let fk_db child_rows =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "par" [ "id"; "v" ]);
    die
      (Duck_db.import_rows d "par"
         [ [ Duck_db.Int 7L; Duck_db.Text "x" ] ]);
    die (Duck_db.create_table d "t" [ "a"; "b" ]);
    die (Duck_db.import_rows d "t" child_rows);
    d
  in
  let fk_opts fk_value =
    { S.no_write_options with
      wo_column_types = [ ("par", [ ("id", "INTEGER") ]) ];
      wo_constraints =
        [ ("par", tc ~pk:[ "id" ] ());
          ("t", tc ~fks:[ fk_value ] ()) ] }
  in
  let fk_ok_rows = [ [ Duck_db.Int 7L; Duck_db.Text "x" ] ] in
  refuse "foreign key no columns refused" (fk_db fk_ok_rows)
    (fk_opts
       (fk [] "par" [] S.Wfk_no_action S.Wfk_no_action))
    "r24.db";
  refuse "foreign key unknown ref table refused"
    (fk_db fk_ok_rows)
    (fk_opts
       (fk [ "a" ] "nope" [] S.Wfk_no_action
          S.Wfk_no_action))
    "r25.db";
  refuse "foreign key column count mismatch refused"
    (fk_db fk_ok_rows)
    (fk_opts
       (fk [ "a"; "b" ] "par" [ "id" ] S.Wfk_no_action
          S.Wfk_no_action))
    "r26.db";
  refuse "foreign key ref not unique refused"
    (fk_db fk_ok_rows)
    (fk_opts
       (fk [ "a" ] "par" [ "v" ] S.Wfk_no_action
          S.Wfk_no_action))
    "r27.db";
  refuse "foreign key violation refused"
    (fk_db [ [ Duck_db.Int 8L; Duck_db.Text "x" ] ])
    (fk_opts
       (fk [ "a" ] "par" [] S.Wfk_no_action S.Wfk_no_action))
    "r28.db";
  refuse "foreign key text mismatch refused"
    (fk_db [ [ Duck_db.Text "7x"; Duck_db.Text "x" ] ])
    (fk_opts
       (fk [ "a" ] "par" [] S.Wfk_no_action S.Wfk_no_action))
    "r29.db";
  (* ---- differential export for Python sqlite3 ---- *)
  (match Sys.getenv_opt "DUCK57_DIFF_OUT" with
   | None -> ()
   | Some out ->
       let d = Duck_db.open_db () in
       die (Duck_db.create_table d "ip" [ "id"; "v"; "n" ]);
       die
         (Duck_db.import_rows d "ip"
            [ [ Duck_db.Int 10L; Duck_db.Text "a";
                Duck_db.Int 1L ];
              [ Duck_db.Null; Duck_db.Text "b";
                Duck_db.Int 2L ];
              [ Duck_db.Text "007"; Duck_db.Text "c";
                Duck_db.Int 3L ] ]);
       die (Duck_db.create_table d "p" [ "a"; "b"; "v" ]);
       die
         (Duck_db.import_rows d "p"
            [ [ Duck_db.Null; Duck_db.Int 1L;
                Duck_db.Text "x" ];
              [ Duck_db.Null; Duck_db.Int 1L;
                Duck_db.Text "y" ];
              [ Duck_db.Text "k"; Duck_db.Int 1L;
                Duck_db.Text "w" ] ]);
       die (Duck_db.create_table d "par" [ "id"; "code" ]);
       die
         (Duck_db.import_rows d "par"
            [ [ Duck_db.Int 7L; Duck_db.Text "x" ];
              [ Duck_db.Int 8L; Duck_db.Text "y" ] ]);
       die (Duck_db.create_table d "ch" [ "pid"; "pcode" ]);
       die
         (Duck_db.import_rows d "ch"
            [ [ Duck_db.Int 7L; Duck_db.Text "x" ];
              [ Duck_db.Text "007"; Duck_db.Null ];
              [ Duck_db.Null; Duck_db.Text "y" ] ]);
       die
         (Duck_db.create_table d "df"
            [ "a"; "b"; "c"; "d"; "e"; "g" ]);
       die
         (Duck_db.import_rows d "df"
            [ [ Duck_db.Int 1L; Duck_db.Text "x";
                Duck_db.Text "1.5"; Duck_db.Text "y";
                Duck_db.Int 0L; Duck_db.Text "t" ] ]);
       die (Duck_db.create_table d "ck" [ "a"; "b" ]);
       die
         (Duck_db.import_rows d "ck"
            [ [ Duck_db.Int 7L; Duck_db.Text "7" ];
              [ Duck_db.Null; Duck_db.Text "7" ] ]);
       die (Duck_db.create_table d "big" [ "id"; "body" ]);
       die
         (Duck_db.import_rows d "big"
            (List.init n_big (fun i ->
                 let id = (i * 7919) mod n_big in
                 [ Duck_db.Int (Int64.of_int id);
                   Duck_db.Text
                     (Printf.sprintf "body-%05d" id) ])));
       die (Duck_db.create_table d "x" [ "id"; "v" ]);
       die
         (Duck_db.import_rows d "x"
            (List.map
               (fun id -> [ Duck_db.Int id; Duck_db.Text "v" ])
               [ Int64.max_int; 0L; Int64.min_int; -1L;
                 72057594037927936L ]));
       ignore
         (die
            (S.write_sqlite_file_with_options d
               { S.no_write_options with
                 wo_column_types =
                   [ ( "ip",
                       [ ("id", "INTEGER"); ("v", "TEXT");
                         ("n", "INT") ] );
                     ("p", [ ("a", "TEXT"); ("b", "INT") ]);
                     ( "par",
                       [ ("id", "INTEGER");
                         ("code", "TEXT") ] );
                     ( "ck",
                       [ ("a", "INTEGER"); ("b", "TEXT") ] );
                     ("big", [ ("id", "INTEGER") ]);
                     ("x", [ ("id", "INTEGER") ]) ];
                 wo_indexes =
                   [ idx "par_code" "par" [ "code" ] true ];
                 wo_constraints =
                   [ ( "ip",
                       tc ~pk:[ "id" ] ~nn:[ "n" ]
                         ~defaults:[ ("n", S.Wd_int 5L) ]
                         ~checks:
                           [ named "pos"
                               (cmp S.Wc_gt (col "n") (int 0)) ]
                         () );
                     ("p", tc ~pk:[ "a"; "b" ] ());
                     ("par", tc ~pk:[ "id" ] ());
                     ( "ch",
                       tc
                         ~fks:
                           [ fk [ "pid" ] "par" []
                               S.Wfk_cascade S.Wfk_no_action;
                             fk [ "pcode" ] "par" [ "code" ]
                               S.Wfk_no_action
                               S.Wfk_set_null ]
                         () );
                     ( "df",
                       tc
                         ~defaults:
                           [ ("a", S.Wd_int (-3L));
                             ("b", S.Wd_text "o'clock");
                             ("c", S.Wd_real 1.5);
                             ("d", S.Wd_blob "\x00\xff");
                             ("e", S.Wd_true);
                             ("g", S.Wd_current_timestamp) ]
                         () );
                     ( "ck",
                       tc
                         ~checks:
                           [ named "pos_or_null"
                               (S.Wc_or
                                  ( cmp S.Wc_gt (col "a")
                                      (int 0),
                                    S.Wc_is_null (col "a") ));
                             unnamed
                               (cmp S.Wc_eq (col "b") (int 7)) ]
                         () );
                     ("big", tc ~pk:[ "id" ] ());
                     ("x", tc ~pk:[ "id" ] ()) ] }
               out)));
  Printf.printf "%d ok, %d fail\n" (!total - !failures)
    !failures;
  if !failures > 0 then exit 1
