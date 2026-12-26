(* Phase 59: writer DESC / COLLATE key order
   (Sqlite_file): wi_order on indexes,
   wtc_primary_key_order on rowid primary keys and
   wo_without_rowid_order on WITHOUT ROWID keys give
   per-part direction + collation (BINARY / NOCASE /
   RTRIM); btrees sort by the declared order, unique
   checks judge equality under the collation, a WITHOUT
   ROWID secondary index's PK suffix carries the key's
   own order, and a single INTEGER PRIMARY KEY DESC is
   not the rowid alias.  Read back here through the
   native reader.  Synthetic data only.  The same shapes
   were verified against Python sqlite3 (integrity_check,
   index-order scans, query plans, unique/FK live
   behaviour) on a file this test exports when
   DUCK59_DIFF_OUT is set; see docs/DUCK-DB.md phase 59. *)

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

let sql_of path name =
  let schema = die (S.read_schema path) in
  (List.find (fun e -> e.S.se_name = name) schema).S.se_sql

let asc = S.asc_binary_key_order
let desc = { S.wko_desc = true; wko_collate = S.Wcol_binary }
let nocase = { S.wko_desc = false; wko_collate = S.Wcol_nocase }
let nocase_desc =
  { S.wko_desc = true; wko_collate = S.Wcol_nocase }
let rtrim = { S.wko_desc = false; wko_collate = S.Wcol_rtrim }

let idx ?(order = []) name table columns unique =
  { S.wi_name = name; wi_table = table;
    wi_columns = columns; wi_unique = unique;
    wi_where = None; wi_order = order; wi_keys = [] }

let tc ?(pk = []) ?(pk_order = []) ?(fks = [])
    ?(auto = false) () =
  { S.wtc_primary_key = pk; wtc_not_null = [];
    wtc_defaults = []; wtc_checks = [];
    wtc_foreign_keys = fks; wtc_autoincrement = auto;
    wtc_primary_key_order = pk_order }

let fk cols ref_table ref_cols =
  { S.wfk_columns = cols; wfk_ref_table = ref_table;
    wfk_ref_columns = ref_cols;
    wfk_on_delete = S.Wfk_no_action;
    wfk_on_update = S.Wfk_no_action;
    wfk_match = S.Wfk_match_simple;
    wfk_deferrable = S.Wfk_not_deferrable }

let n_big = 20000

let () =
  let dir = temp_dir "duck59" in
  (* ---- secondary indexes: NOCASE / DESC / RTRIM /
     composite order, rendering, report ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "x"; "y" ]);
  die
    (Duck_db.import_rows db "t"
       [ [ Duck_db.Text "banana"; Duck_db.Int 1L ];
         [ Duck_db.Text "Apple"; Duck_db.Int 2L ];
         [ Duck_db.Text "cherry"; Duck_db.Int 3L ];
         [ Duck_db.Text "apricot"; Duck_db.Int 4L ];
         [ Duck_db.Null; Duck_db.Int 5L ] ]);
  die (Duck_db.create_table db "d" [ "n" ]);
  die
    (Duck_db.import_rows db "d"
       [ [ Duck_db.Int 1L ]; [ Duck_db.Null ];
         [ Duck_db.Int 3L ]; [ Duck_db.Int 2L ];
         [ Duck_db.Int 2L ] ]);
  die (Duck_db.create_table db "r" [ "x" ]);
  die
    (Duck_db.import_rows db "r"
       [ [ Duck_db.Text "a" ]; [ Duck_db.Text "a " ];
         [ Duck_db.Text "a!"; ]; [ Duck_db.Text "a  b" ] ]);
  die (Duck_db.create_table db "c" [ "a"; "b" ]);
  die
    (Duck_db.import_rows db "c"
       [ [ Duck_db.Int 1L; Duck_db.Text "B" ];
         [ Duck_db.Int 2L; Duck_db.Text "a" ];
         [ Duck_db.Int 1L; Duck_db.Text "A" ];
         [ Duck_db.Int 2L; Duck_db.Text "z" ] ]);
  let p1 = Filename.concat dir "idx.db" in
  let report =
    die
      (S.write_sqlite_file_with_options db
         { S.no_write_options with
           wo_indexes =
             [ idx "t_nc" "t" [ "x" ] false ~order:[ nocase ];
               idx "t_ncd" "t" [ "x" ] false
                 ~order:[ nocase_desc ];
               idx "d_desc" "d" [ "n" ] false ~order:[ desc ];
               idx "r_rt" "r" [ "x" ] false ~order:[ rtrim ];
               idx "c_mix" "c" [ "a"; "b" ] false
                 ~order:[ desc; nocase ] ] }
         p1)
  in
  check "report counts non-default key order parts"
    (report.wr_indexes = 5 && report.wr_key_order_parts = 6);
  check "nocase index order (NULL first, ASCII fold)"
    (scan_index p1 "t_nc"
     = [ [ S.Null; S.Int 5L ];
         [ S.Text "Apple"; S.Int 2L ];
         [ S.Text "apricot"; S.Int 4L ];
         [ S.Text "banana"; S.Int 1L ];
         [ S.Text "cherry"; S.Int 3L ] ]);
  check "nocase desc index order (NULL last)"
    (scan_index p1 "t_ncd"
     = [ [ S.Text "cherry"; S.Int 3L ];
         [ S.Text "banana"; S.Int 1L ];
         [ S.Text "apricot"; S.Int 4L ];
         [ S.Text "Apple"; S.Int 2L ];
         [ S.Null; S.Int 5L ] ]);
  check "desc index order (ties by rowid, NULL last)"
    (scan_index p1 "d_desc"
     = [ [ S.Int 3L; S.Int 3L ]; [ S.Int 2L; S.Int 4L ];
         [ S.Int 2L; S.Int 5L ]; [ S.Int 1L; S.Int 1L ];
         [ S.Null; S.Int 2L ] ]);
  check "rtrim index order (trailing spaces ignored)"
    (scan_index p1 "r_rt"
     = [ [ S.Text "a"; S.Int 1L ];
         [ S.Text "a "; S.Int 2L ];
         [ S.Text "a  b"; S.Int 4L ];
         [ S.Text "a!"; S.Int 3L ] ]);
  check "composite desc+nocase index order"
    (scan_index p1 "c_mix"
     = [ [ S.Int 2L; S.Text "a"; S.Int 2L ];
         [ S.Int 2L; S.Text "z"; S.Int 4L ];
         [ S.Int 1L; S.Text "A"; S.Int 3L ];
         [ S.Int 1L; S.Text "B"; S.Int 1L ] ]);
  check "index rendering carries COLLATE before DESC"
    (sql_of p1 "t_ncd"
     = Some
         "CREATE INDEX \"t_ncd\" ON \"t\" (\"x\" COLLATE \
          NOCASE DESC)"
     && sql_of p1 "d_desc"
        = Some "CREATE INDEX \"d_desc\" ON \"d\" (\"n\" DESC)"
     && sql_of p1 "c_mix"
        = Some
            "CREATE INDEX \"c_mix\" ON \"c\" (\"a\" DESC, \
             \"b\" COLLATE NOCASE)");
  (* ---- WITHOUT ROWID key order + suffix order ---- *)
  let db2 = Duck_db.open_db () in
  die (Duck_db.create_table db2 "w" [ "a"; "b" ]);
  die
    (Duck_db.import_rows db2 "w"
       [ [ Duck_db.Text "B"; Duck_db.Int 1L ];
         [ Duck_db.Text "a"; Duck_db.Int 2L ];
         [ Duck_db.Text "C"; Duck_db.Int 3L ];
         [ Duck_db.Text "d"; Duck_db.Int 1L ];
         [ Duck_db.Text "e"; Duck_db.Int 1L ] ]);
  let p2 = Filename.concat dir "wor.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options db2
          { S.no_write_options with
            wo_without_rowid = [ ("w", [ "a" ]) ];
            wo_without_rowid_order = [ ("w", [ nocase_desc ]) ];
            wo_indexes = [ idx "w_b" "w" [ "b" ] false ] }
          p2));
  let _, w_rows = scan p2 "w" in
  check "without rowid nocase desc key order"
    (List.map snd w_rows
     = [ [ S.Text "e"; S.Int 1L ]; [ S.Text "d"; S.Int 1L ];
         [ S.Text "C"; S.Int 3L ]; [ S.Text "B"; S.Int 1L ];
         [ S.Text "a"; S.Int 2L ] ]);
  check "wor secondary suffix carries key order"
    (scan_index p2 "w_b"
     = [ [ S.Int 1L; S.Text "e" ]; [ S.Int 1L; S.Text "d" ];
         [ S.Int 1L; S.Text "B" ]; [ S.Int 2L; S.Text "a" ];
         [ S.Int 3L; S.Text "C" ] ]);
  check "wor rendering carries key order"
    (sql_of p2 "w"
     = Some
         "CREATE TABLE \"w\" (\"a\", \"b\", PRIMARY KEY \
          (\"a\" COLLATE NOCASE DESC)) WITHOUT ROWID");
  (* ---- rowid primary keys: composite order, INTEGER
     PRIMARY KEY DESC is not the alias ---- *)
  let db3 = Duck_db.open_db () in
  die (Duck_db.create_table db3 "k" [ "a"; "b"; "v" ]);
  die
    (Duck_db.import_rows db3 "k"
       [ [ Duck_db.Text "B"; Duck_db.Int 1L;
           Duck_db.Text "x" ];
         [ Duck_db.Text "a"; Duck_db.Int 2L;
           Duck_db.Text "y" ];
         [ Duck_db.Text "b"; Duck_db.Int 3L;
           Duck_db.Text "z" ] ]);
  die (Duck_db.create_table db3 "a" [ "id"; "v" ]);
  die
    (Duck_db.import_rows db3 "a"
       [ [ Duck_db.Int 5L; Duck_db.Text "x" ];
         [ Duck_db.Null; Duck_db.Text "y" ];
         [ Duck_db.Null; Duck_db.Text "z" ];
         [ Duck_db.Int 9L; Duck_db.Text "w" ] ]);
  let p3 = Filename.concat dir "pk.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options db3
          { S.no_write_options with
            wo_column_types = [ ("a", [ ("id", "INTEGER") ]) ];
            wo_constraints =
              [ ( "k",
                  tc ~pk:[ "a"; "b" ]
                    ~pk_order:[ nocase; desc ] () );
                ("a", tc ~pk:[ "id" ] ~pk_order:[ desc ] ()) ] }
          p3));
  check "rowid pk rendering carries key order"
    (sql_of p3 "k"
     = Some
         "CREATE TABLE \"k\" (\"a\", \"b\", \"v\", PRIMARY \
          KEY (\"a\" COLLATE NOCASE, \"b\" DESC))"
     && sql_of p3 "a"
        = Some
            "CREATE TABLE \"a\" (\"id\" INTEGER PRIMARY KEY \
             DESC, \"v\")");
  check "rowid pk autoindex order (nocase, then desc)"
    (scan_index p3 "sqlite_autoindex_k_1"
     = [ [ S.Text "a"; S.Int 2L; S.Int 2L ];
         [ S.Text "b"; S.Int 3L; S.Int 3L ];
         [ S.Text "B"; S.Int 1L; S.Int 1L ] ]);
  let a_ti, a_rows = scan p3 "a" in
  check "integer pk desc is not the rowid alias"
    (a_ti.S.ti_rowid_alias = None
     && a_rows
        = [ (1L, [ S.Int 5L; S.Text "x" ]);
            (2L, [ S.Null; S.Text "y" ]);
            (3L, [ S.Null; S.Text "z" ]);
            (4L, [ S.Int 9L; S.Text "w" ]) ]
     && scan_index p3 "sqlite_autoindex_a_1"
        = [ [ S.Int 9L; S.Int 4L ]; [ S.Int 5L; S.Int 1L ];
            [ S.Null; S.Int 2L ]; [ S.Null; S.Int 3L ] ]);
  (* ---- big desc index: full order over many pages ---- *)
  let dbb = Duck_db.open_db () in
  die (Duck_db.create_table dbb "big" [ "id" ]);
  die
    (Duck_db.import_rows dbb "big"
       (List.init n_big (fun i ->
            [ Duck_db.Int
                (Int64.of_int ((i * 7919) mod n_big)) ])));
  let pb = Filename.concat dir "big.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options dbb
          { S.no_write_options with
            wo_indexes =
              [ idx "big_desc" "big" [ "id" ] true
                  ~order:[ desc ] ] }
          pb));
  let big_idx = scan_index pb "big_desc" in
  check "big desc unique index full descending order"
    (List.length big_idx = n_big
     && List.mapi
          (fun i entry ->
            match entry with
            | [ S.Int v; S.Int _ ] ->
                v = Int64.of_int (n_big - 1 - i)
            | _ -> false)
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
    simple_db [ [ Duck_db.Text "A"; Duck_db.Int 1L ] ]
  in
  refuse "index order length mismatch refused" one_row
    { S.no_write_options with
      wo_indexes =
        [ idx "t_x" "t" [ "a"; "b" ] false ~order:[ desc ] ] }
    "r01.db";
  refuse "wor order for non-wor table refused" one_row
    { S.no_write_options with
      wo_without_rowid_order = [ ("t", [ desc ]) ] }
    "r02.db";
  refuse "wor order length mismatch refused" one_row
    { S.no_write_options with
      wo_without_rowid = [ ("t", [ "a"; "b" ]) ];
      wo_without_rowid_order = [ ("t", [ desc ]) ] }
    "r03.db";
  refuse "pk order length mismatch refused" one_row
    { S.no_write_options with
      wo_constraints =
        [ ("t", tc ~pk:[ "a"; "b" ] ~pk_order:[ desc ] ()) ] }
    "r04.db";
  refuse "pk order without pk refused" one_row
    { S.no_write_options with
      wo_constraints = [ ("t", tc ~pk_order:[ desc ] ()) ] }
    "r05.db";
  refuse "autoincrement with desc order refused" one_row
    { S.no_write_options with
      wo_column_types = [ ("t", [ ("a", "INTEGER") ]) ];
      wo_constraints =
        [ ( "t",
            tc ~pk:[ "a" ] ~pk_order:[ desc ] ~auto:true () )
        ] }
    "r06.db";
  refuse "collate on integer alias refused" one_row
    { S.no_write_options with
      wo_column_types = [ ("t", [ ("a", "INTEGER") ]) ];
      wo_constraints =
        [ ("t", tc ~pk:[ "a" ] ~pk_order:[ nocase ] ()) ] }
    "r07.db";
  refuse "unique nocase duplicate refused"
    (simple_db
       [ [ Duck_db.Text "A"; Duck_db.Int 1L ];
         [ Duck_db.Text "a"; Duck_db.Int 2L ] ])
    { S.no_write_options with
      wo_indexes =
        [ idx "t_x" "t" [ "a" ] true ~order:[ nocase ] ] }
    "r08.db";
  refuse "unique rtrim duplicate refused"
    (simple_db
       [ [ Duck_db.Text "a"; Duck_db.Int 1L ];
         [ Duck_db.Text "a  "; Duck_db.Int 2L ] ])
    { S.no_write_options with
      wo_indexes =
        [ idx "t_x" "t" [ "a" ] true ~order:[ rtrim ] ] }
    "r09.db";
  refuse "wor pk nocase duplicate refused"
    (simple_db
       [ [ Duck_db.Text "A"; Duck_db.Int 1L ];
         [ Duck_db.Text "a"; Duck_db.Int 2L ] ])
    { S.no_write_options with
      wo_without_rowid = [ ("t", [ "a" ]) ];
      wo_without_rowid_order = [ ("t", [ nocase ]) ] }
    "r10.db";
  refuse "integer pk desc duplicate refused"
    (simple_db
       [ [ Duck_db.Int 5L; Duck_db.Int 1L ];
         [ Duck_db.Int 5L; Duck_db.Int 2L ] ])
    { S.no_write_options with
      wo_column_types = [ ("t", [ ("a", "INTEGER") ]) ];
      wo_constraints =
        [ ("t", tc ~pk:[ "a" ] ~pk_order:[ desc ] ()) ] }
    "r11.db";
  let fk_db parent_rows =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "par" [ "code" ]);
    die (Duck_db.import_rows d "par" parent_rows);
    die (Duck_db.create_table d "t" [ "a"; "b" ]);
    die
      (Duck_db.import_rows d "t"
         [ [ Duck_db.Text "x"; Duck_db.Null ] ]);
    d
  in
  refuse "fk parent nocase unique index refused"
    (fk_db [ [ Duck_db.Text "x" ] ])
    { S.no_write_options with
      wo_indexes =
        [ idx "par_x" "par" [ "code" ] true ~order:[ nocase ] ];
      wo_constraints =
        [ ("t", tc ~fks:[ fk [ "a" ] "par" [ "code" ] ] ()) ] }
    "r12.db";
  refuse "fk parent wor nocase pk refused"
    (fk_db [ [ Duck_db.Text "x" ] ])
    { S.no_write_options with
      wo_without_rowid = [ ("par", [ "code" ]) ];
      wo_without_rowid_order = [ ("par", [ nocase ]) ];
      wo_constraints =
        [ ("t", tc ~fks:[ fk [ "a" ] "par" [ "code" ] ] ()) ] }
    "r13.db";
  (* DESC parent key is a valid FK parent *)
  let p4 = Filename.concat dir "fkdesc.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options
          (fk_db [ [ Duck_db.Text "x" ] ])
          { S.no_write_options with
            wo_indexes =
              [ idx "par_x" "par" [ "code" ] true
                  ~order:[ desc ] ];
            wo_constraints =
              [ ( "t",
                  tc ~fks:[ fk [ "a" ] "par" [ "code" ] ] () )
              ] }
          p4));
  check "fk parent desc unique index accepted"
    (Sys.file_exists p4);
  ignore asc;
  (* ---- differential export for Python sqlite3 ---- *)
  (match Sys.getenv_opt "DUCK59_DIFF_OUT" with
   | None -> ()
   | Some out ->
       let d = Duck_db.open_db () in
       die (Duck_db.create_table d "t" [ "x"; "y" ]);
       die
         (Duck_db.import_rows d "t"
            [ [ Duck_db.Text "banana"; Duck_db.Int 1L ];
              [ Duck_db.Text "Apple"; Duck_db.Int 2L ];
              [ Duck_db.Text "cherry"; Duck_db.Int 3L ];
              [ Duck_db.Text "apricot"; Duck_db.Int 4L ] ]);
       die (Duck_db.create_table d "d" [ "n" ]);
       die
         (Duck_db.import_rows d "d"
            [ [ Duck_db.Int 1L ]; [ Duck_db.Null ];
              [ Duck_db.Int 3L ]; [ Duck_db.Int 2L ] ]);
       die (Duck_db.create_table d "w" [ "a"; "b" ]);
       die
         (Duck_db.import_rows d "w"
            [ [ Duck_db.Text "B"; Duck_db.Int 1L ];
              [ Duck_db.Text "a"; Duck_db.Int 2L ];
              [ Duck_db.Text "C"; Duck_db.Int 3L ];
              [ Duck_db.Text "d"; Duck_db.Int 1L ];
              [ Duck_db.Text "e"; Duck_db.Int 1L ] ]);
       die (Duck_db.create_table d "a" [ "id"; "v" ]);
       die
         (Duck_db.import_rows d "a"
            [ [ Duck_db.Int 5L; Duck_db.Text "x" ];
              [ Duck_db.Null; Duck_db.Text "y" ];
              [ Duck_db.Int 9L; Duck_db.Text "w" ] ]);
       die (Duck_db.create_table d "par" [ "code" ]);
       die
         (Duck_db.import_rows d "par"
            [ [ Duck_db.Int 7L ]; [ Duck_db.Int 3L ] ]);
       die (Duck_db.create_table d "ch" [ "y" ]);
       die
         (Duck_db.import_rows d "ch" [ [ Duck_db.Int 7L ] ]);
       die (Duck_db.create_table d "big" [ "id" ]);
       die
         (Duck_db.import_rows d "big"
            (List.init n_big (fun i ->
                 [ Duck_db.Int
                     (Int64.of_int ((i * 7919) mod n_big)) ])));
       ignore
         (die
            (S.write_sqlite_file_with_options d
               { S.wo_column_types =
                   [ ("a", [ ("id", "INTEGER") ]) ];
                 wo_without_rowid = [ ("w", [ "a" ]) ];
                 wo_without_rowid_order =
                   [ ("w", [ nocase_desc ]) ];
                 wo_fts5 = []; wo_rtree = []; wo_geopoly = [];
                 wo_indexes =
                   [ idx "t_nc" "t" [ "x" ] true
                       ~order:[ nocase ];
                     idx "d_desc" "d" [ "n" ] false
                       ~order:[ desc ];
                     idx "w_b" "w" [ "b" ] false;
                     idx "par_x" "par" [ "code" ] true
                       ~order:[ desc ];
                     idx "big_desc" "big" [ "id" ] true
                       ~order:[ desc ] ];
                 wo_constraints =
                   [ ( "a",
                       tc ~pk:[ "id" ] ~pk_order:[ desc ] () );
                     ( "ch",
                       tc ~fks:[ fk [ "y" ] "par" [ "code" ] ]
                         () ) ] }
               out)));
  Printf.printf "%d ok, %d fail\n" (!total - !failures)
    !failures;
  if !failures > 0 then exit 1
