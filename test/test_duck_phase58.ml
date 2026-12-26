(* Phase 58: writer constraint long tail
   (Sqlite_file): AUTOINCREMENT on the INTEGER PRIMARY
   KEY rowid alias (shared sqlite_sequence table,
   seq = max(0, largest snapshot rowid), empty table
   has no sequence row) and partial indexes (wi_where
   predicate reusing the CHECK expression AST and its
   sqlite three-valued evaluator; only true rows enter
   the btree, unique judges included rows only).
   Read back here through the native reader.  Synthetic
   data only.  The same shapes were verified against
   Python sqlite3 (integrity_check, AUTOINCREMENT
   no-reuse after deleting the maximum, sequence
   following an explicit large rowid, empty-table first
   insert, partial-index query plan and unique
   refusals) on a file this test exports when
   DUCK58_DIFF_OUT is set; see docs/DUCK-DB.md
   phase 58. *)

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

let idx ?(where = None) name table columns unique =
  { S.wi_name = name; wi_table = table;
    wi_columns = columns; wi_unique = unique;
    wi_where = where; wi_order = []; wi_keys = [] }

let tc ?(pk = []) ?(nn = []) ?(defaults = []) ?(checks = [])
    ?(fks = []) ?(auto = false) () =
  { S.wtc_primary_key = pk; wtc_not_null = nn;
    wtc_defaults = defaults; wtc_checks = checks;
    wtc_foreign_keys = fks; wtc_autoincrement = auto;
    wtc_primary_key_order = [] }

let col c = S.Wc_column c
let int i = S.Wc_int (Int64.of_int i)
let cmp op a b = S.Wc_compare (op, a, b)

let () =
  let dir = temp_dir "duck58" in
  (* ---- AUTOINCREMENT: shared sqlite_sequence, seq
     values, empty table, negative-only table ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "a" [ "id"; "v" ]);
  die
    (Duck_db.import_rows db "a"
       [ [ Duck_db.Int 10L; Duck_db.Text "x" ];
         [ Duck_db.Null; Duck_db.Text "y" ];
         [ Duck_db.Text "007"; Duck_db.Text "z" ];
         [ Duck_db.Int (-5L); Duck_db.Text "n" ] ]);
  die (Duck_db.create_table db "b" [ "id"; "v" ]);
  die
    (Duck_db.import_rows db "b"
       [ [ Duck_db.Int 3L; Duck_db.Text "p" ];
         [ Duck_db.Null; Duck_db.Text "q" ] ]);
  die (Duck_db.create_table db "e" [ "id"; "v" ]);
  die (Duck_db.create_table db "n" [ "id"; "v" ]);
  die
    (Duck_db.import_rows db "n"
       [ [ Duck_db.Int (-5L); Duck_db.Text "a" ];
         [ Duck_db.Int (-2L); Duck_db.Text "b" ] ]);
  let auto_opts tables =
    { S.no_write_options with
      wo_column_types =
        List.map (fun t -> (t, [ ("id", "INTEGER") ])) tables;
      wo_constraints =
        List.map
          (fun t -> (t, tc ~pk:[ "id" ] ~auto:true ()))
          tables }
  in
  let path = Filename.concat dir "auto.db" in
  let report =
    die
      (S.write_sqlite_file_with_options db
         (auto_opts [ "a"; "b"; "e"; "n" ]) path)
  in
  check "report counts autoincrement clauses, user tables"
    (report.wr_constraints = 8 && report.wr_tables = 4
     && report.wr_rows = 8 && report.wr_partial_indexes = 0);
  let schema = die (S.read_schema path) in
  let sql_of name =
    (List.find (fun e -> e.S.se_name = name) schema).S.se_sql
  in
  check "autoincrement rendering"
    (sql_of "a"
     = Some
         "CREATE TABLE \"a\" (\"id\" INTEGER PRIMARY KEY \
          AUTOINCREMENT, \"v\")");
  check "one shared sqlite_sequence schema row"
    (List.length
       (List.filter
          (fun e -> e.S.se_name = "sqlite_sequence") schema)
     = 1
     && sql_of "sqlite_sequence"
        = Some "CREATE TABLE sqlite_sequence(name,seq)");
  let seq_ti, seq_rows = scan path "sqlite_sequence" in
  check "sqlite_sequence readable as ordinary table"
    (seq_ti.S.ti_columns = [ "name"; "seq" ]
     && seq_rows
        = [ (1L, [ S.Text "a"; S.Int 11L ]);
            (2L, [ S.Text "b"; S.Int 4L ]);
            (* empty e: no row; negative-only n: seq 0 *)
            (3L, [ S.Text "n"; S.Int 0L ]) ]);
  let a_ti, a_rows = scan path "a" in
  check "autoincrement table alias rows"
    (a_ti.S.ti_rowid_alias = Some "id"
     && List.map fst a_rows = [ -5L; 7L; 10L; 11L ]);
  let imported, irep = die (S.import_to_duck path) in
  check "import skips sqlite_sequence, keeps user tables"
    (List.length irep.ir_imported = 4
     && List.exists
          (fun (name, _) -> name = "sqlite_sequence")
          irep.ir_skipped
     && die (Duck_db.select_all imported "b")
        = [ [ Duck_db.Int 3L; Duck_db.Text "p" ];
            [ Duck_db.Int 4L; Duck_db.Text "q" ] ]);
  (* ---- partial indexes: included set, unique scope,
     NULL/false exclusion, rendering ---- *)
  let db2 = Duck_db.open_db () in
  die (Duck_db.create_table db2 "t" [ "a"; "b"; "flag" ]);
  die
    (Duck_db.import_rows db2 "t"
       [ [ Duck_db.Int 1L; Duck_db.Text "x"; Duck_db.Int 1L ];
         [ Duck_db.Int 1L; Duck_db.Text "y"; Duck_db.Int 0L ];
         [ Duck_db.Int 2L; Duck_db.Text "z"; Duck_db.Null ];
         [ Duck_db.Int 3L; Duck_db.Text "w"; Duck_db.Int 1L ];
         [ Duck_db.Int 1L; Duck_db.Text "u"; Duck_db.Int 0L ];
         [ Duck_db.Int 3L; Duck_db.Text "v"; Duck_db.Null ];
         [ Duck_db.Int 4L; Duck_db.Text "s"; Duck_db.Int 2L ] ]);
  let p2 = Filename.concat dir "partial.db" in
  let rep2 =
    die
      (S.write_sqlite_file_with_options db2
         { S.no_write_options with
           wo_indexes =
             [ idx "t_ux" "t" [ "a" ] true
                 ~where:(Some (cmp S.Wc_eq (col "flag") (int 1)));
               idx "t_bx" "t" [ "b" ] false
                 ~where:
                   (Some (cmp S.Wc_ge (col "flag") (int 1))) ] }
         p2)
  in
  check "report counts partial indexes"
    (rep2.wr_indexes = 2 && rep2.wr_partial_indexes = 2);
  check "unique partial btree holds included rows only"
    (scan_index p2 "t_ux"
     = [ [ S.Int 1L; S.Int 1L ]; [ S.Int 3L; S.Int 4L ] ]);
  check "partial btree excludes false and NULL predicates"
    (scan_index p2 "t_bx"
     = [ [ S.Text "s"; S.Int 7L ];
         [ S.Text "w"; S.Int 4L ];
         [ S.Text "x"; S.Int 1L ] ]);
  let schema2 = die (S.read_schema p2) in
  check "partial index rendering"
    (List.exists
       (fun e ->
         e.S.se_sql
         = Some
             "CREATE UNIQUE INDEX \"t_ux\" ON \"t\" (\"a\") \
              WHERE (\"flag\" = 1)")
       schema2);
  let imported2, _ = die (S.import_to_duck p2) in
  check "partial index file imports back"
    (List.length (die (Duck_db.select_all imported2 "t"))
     = 7);
  (* predicate truthiness: bare column, sqlite text
     boolean rules *)
  let db3 = Duck_db.open_db () in
  die (Duck_db.create_table db3 "g" [ "a"; "flag" ]);
  die
    (Duck_db.import_rows db3 "g"
       [ [ Duck_db.Int 1L; Duck_db.Text "1abc" ];
         [ Duck_db.Int 2L; Duck_db.Text "abc" ];
         [ Duck_db.Int 3L; Duck_db.Int 0L ];
         [ Duck_db.Int 4L; Duck_db.Null ];
         [ Duck_db.Int 5L; Duck_db.Int (-2L) ] ]);
  let p3 = Filename.concat dir "truth.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options db3
          { S.no_write_options with
            wo_indexes =
              [ idx "g_x" "g" [ "a" ] false
                  ~where:(Some (col "flag")) ] }
          p3));
  check "bare-column predicate uses sqlite truthiness"
    (scan_index p3 "g_x"
     = [ [ S.Int 1L; S.Int 1L ]; [ S.Int 5L; S.Int 5L ] ]);
  (* ---- partial index on WITHOUT ROWID: PK suffix ---- *)
  let db4 = Duck_db.open_db () in
  die (Duck_db.create_table db4 "w" [ "a"; "b"; "flag" ]);
  die
    (Duck_db.import_rows db4 "w"
       [ [ Duck_db.Int 1L; Duck_db.Text "x"; Duck_db.Int 1L ];
         [ Duck_db.Int 1L; Duck_db.Text "y"; Duck_db.Int 0L ];
         [ Duck_db.Int 2L; Duck_db.Text "z"; Duck_db.Int 1L ] ]);
  let p4 = Filename.concat dir "wor.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options db4
          { S.no_write_options with
            wo_without_rowid = [ ("w", [ "a"; "b" ]) ];
            wo_indexes =
              [ idx "w_x" "w" [ "flag" ] false
                  ~where:
                    (Some (cmp S.Wc_eq (col "flag") (int 1))) ] }
          p4));
  check "wor partial index carries pk suffix, included only"
    (scan_index p4 "w_x"
     = [ [ S.Int 1L; S.Int 1L; S.Text "x" ];
         [ S.Int 1L; S.Int 2L; S.Text "z" ] ]);
  (* ---- big autoincrement + partial index ---- *)
  let n_big = 20000 in
  let dbb = Duck_db.open_db () in
  die (Duck_db.create_table dbb "big" [ "id"; "flag" ]);
  die
    (Duck_db.import_rows dbb "big"
       (List.init n_big (fun i ->
            let id = (i * 7919) mod n_big in
            [ Duck_db.Int (Int64.of_int id);
              Duck_db.Int (Int64.of_int (id mod 2)) ])));
  let pb = Filename.concat dir "big.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options dbb
          { S.no_write_options with
            wo_column_types = [ ("big", [ ("id", "INTEGER") ]) ];
            wo_indexes =
              [ idx "big_x" "big" [ "id" ] false
                  ~where:
                    (Some (cmp S.Wc_eq (col "flag") (int 1))) ];
            wo_constraints =
              [ ("big", tc ~pk:[ "id" ] ~auto:true ()) ] }
          pb));
  let _, big_seq = scan pb "sqlite_sequence" in
  check "big autoincrement seq is max rowid"
    (big_seq
     = [ (1L,
          [ S.Text "big"; S.Int (Int64.of_int (n_big - 1)) ]) ]);
  let big_idx = scan_index pb "big_x" in
  check "big partial index holds half the rows in order"
    (List.length big_idx = n_big / 2
     && List.mapi
          (fun i entry ->
            entry
            = [ S.Int (Int64.of_int ((2 * i) + 1));
                S.Int (Int64.of_int ((2 * i) + 1)) ])
          big_idx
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
  let auto_with decl pk =
    { S.no_write_options with
      wo_column_types =
        (match decl with
         | None -> []
         | Some d -> [ ("t", [ ("a", d) ]) ]);
      wo_constraints = [ ("t", tc ~pk ~auto:true ()) ] }
  in
  refuse "autoincrement INT primary key refused" one_row
    (auto_with (Some "INT") [ "a" ]) "r01.db";
  refuse "autoincrement TEXT primary key refused" one_row
    (auto_with (Some "TEXT") [ "a" ]) "r02.db";
  refuse "autoincrement undeclared type refused" one_row
    (auto_with None [ "a" ]) "r03.db";
  refuse "autoincrement without primary key refused" one_row
    (auto_with (Some "INTEGER") []) "r04.db";
  refuse "autoincrement composite primary key refused"
    one_row
    { S.no_write_options with
      wo_column_types =
        [ ("t", [ ("a", "INTEGER"); ("b", "INTEGER") ]) ];
      wo_constraints =
        [ ("t", tc ~pk:[ "a"; "b" ] ~auto:true ()) ] }
    "r05.db";
  refuse "autoincrement without-rowid refused" one_row
    { S.no_write_options with
      wo_column_types = [ ("t", [ ("a", "INTEGER") ]) ];
      wo_without_rowid = [ ("t", [ "a" ]) ];
      wo_constraints = [ ("t", tc ~auto:true ()) ] }
    "r06.db";
  let seq_clash =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "a" [ "id" ]);
    die (Duck_db.import_rows d "a" [ [ Duck_db.Int 1L ] ]);
    die (Duck_db.create_table d "sqlite_sequence" [ "x" ]);
    d
  in
  refuse "user sqlite_sequence table refused" seq_clash
    { S.no_write_options with
      wo_column_types = [ ("a", [ ("id", "INTEGER") ]) ];
      wo_constraints = [ ("a", tc ~pk:[ "id" ] ~auto:true ()) ] }
    "r07.db";
  refuse "partial predicate unknown column refused" one_row
    { S.no_write_options with
      wo_indexes =
        [ idx "t_x" "t" [ "a" ] false
            ~where:(Some (cmp S.Wc_eq (col "nope") (int 1))) ] }
    "r08.db";
  refuse "partial predicate reserved phrase refused" one_row
    { S.no_write_options with
      wo_indexes =
        [ idx "t_x" "t" [ "a" ] false
            ~where:
              (Some
                 (cmp S.Wc_ne (col "b")
                    (S.Wc_text "without rowid"))) ] }
    "r09.db";
  refuse "partial predicate empty coalesce refused" one_row
    { S.no_write_options with
      wo_indexes =
        [ idx "t_x" "t" [ "a" ] false
            ~where:(Some (S.Wc_coalesce [])) ] }
    "r10.db";
  refuse "unique partial duplicate included refused"
    (simple_db
       [ [ Duck_db.Int 1L; Duck_db.Int 1L ];
         [ Duck_db.Int 1L; Duck_db.Int 1L ] ])
    { S.no_write_options with
      wo_indexes =
        [ idx "t_x" "t" [ "a" ] true
            ~where:(Some (cmp S.Wc_eq (col "b") (int 1))) ] }
    "r11.db";
  let fk_partial =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "par" [ "code"; "flag" ]);
    die
      (Duck_db.import_rows d "par"
         [ [ Duck_db.Text "x"; Duck_db.Int 1L ] ]);
    die (Duck_db.create_table d "t" [ "a"; "b" ]);
    die
      (Duck_db.import_rows d "t"
         [ [ Duck_db.Text "x"; Duck_db.Null ] ]);
    d
  in
  refuse "foreign key parent partial unique refused"
    fk_partial
    { S.no_write_options with
      wo_indexes =
        [ idx "par_x" "par" [ "code" ] true
            ~where:(Some (cmp S.Wc_eq (col "flag") (int 1))) ];
      wo_constraints =
        [ ( "t",
            tc
              ~fks:
                [ { S.wfk_columns = [ "a" ];
                    wfk_ref_table = "par";
                    wfk_ref_columns = [ "code" ];
                    wfk_on_delete = S.Wfk_no_action;
                    wfk_on_update = S.Wfk_no_action;
                    wfk_match = S.Wfk_match_simple;
                    wfk_deferrable = S.Wfk_not_deferrable } ]
              () ) ] }
    "r12.db";
  (* ---- differential export for Python sqlite3 ---- *)
  (match Sys.getenv_opt "DUCK58_DIFF_OUT" with
   | None -> ()
   | Some out ->
       let d = Duck_db.open_db () in
       die (Duck_db.create_table d "a" [ "id"; "v" ]);
       die
         (Duck_db.import_rows d "a"
            [ [ Duck_db.Int 10L; Duck_db.Text "x" ];
              [ Duck_db.Null; Duck_db.Text "y" ];
              [ Duck_db.Text "007"; Duck_db.Text "z" ] ]);
       die (Duck_db.create_table d "b" [ "id"; "v" ]);
       die
         (Duck_db.import_rows d "b"
            [ [ Duck_db.Int 3L; Duck_db.Text "p" ] ]);
       die (Duck_db.create_table d "e" [ "id"; "v" ]);
       die (Duck_db.create_table d "n" [ "id"; "v" ]);
       die
         (Duck_db.import_rows d "n"
            [ [ Duck_db.Int (-5L); Duck_db.Text "a" ];
              [ Duck_db.Int (-2L); Duck_db.Text "b" ] ]);
       die (Duck_db.create_table d "t" [ "a"; "b"; "flag" ]);
       die
         (Duck_db.import_rows d "t"
            [ [ Duck_db.Int 1L; Duck_db.Text "x";
                Duck_db.Int 1L ];
              [ Duck_db.Int 1L; Duck_db.Text "y";
                Duck_db.Int 0L ];
              [ Duck_db.Int 2L; Duck_db.Text "z";
                Duck_db.Null ];
              [ Duck_db.Int 3L; Duck_db.Text "w";
                Duck_db.Int 1L ] ]);
       die (Duck_db.create_table d "w" [ "a"; "b"; "flag" ]);
       die
         (Duck_db.import_rows d "w"
            [ [ Duck_db.Int 1L; Duck_db.Text "x";
                Duck_db.Int 1L ];
              [ Duck_db.Int 2L; Duck_db.Text "z";
                Duck_db.Int 1L ] ]);
       die (Duck_db.create_table d "big" [ "id"; "flag" ]);
       die
         (Duck_db.import_rows d "big"
            (List.init n_big (fun i ->
                 let id = (i * 7919) mod n_big in
                 [ Duck_db.Int (Int64.of_int id);
                   Duck_db.Int (Int64.of_int (id mod 2)) ])));
       ignore
         (die
            (S.write_sqlite_file_with_options d
               { S.wo_column_types =
                   List.map
                     (fun t -> (t, [ ("id", "INTEGER") ]))
                     [ "a"; "b"; "e"; "n"; "big" ];
                 wo_without_rowid = [ ("w", [ "a"; "b" ]) ];
                 wo_without_rowid_order = [];
                 wo_fts5 = []; wo_rtree = []; wo_geopoly = [];
                 wo_indexes =
                   [ idx "t_ux" "t" [ "a" ] true
                       ~where:
                         (Some
                            (cmp S.Wc_eq (col "flag") (int 1)));
                     idx "w_x" "w" [ "flag" ] false
                       ~where:
                         (Some
                            (cmp S.Wc_eq (col "flag") (int 1)));
                     idx "big_x" "big" [ "id" ] false
                       ~where:
                         (Some
                            (cmp S.Wc_eq (col "flag") (int 1))) ];
                 wo_constraints =
                   List.map
                     (fun t ->
                       (t, tc ~pk:[ "id" ] ~auto:true ()))
                     [ "a"; "b"; "e"; "n"; "big" ] }
               out)));
  Printf.printf "%d ok, %d fail\n" (!total - !failures)
    !failures;
  if !failures > 0 then exit 1
