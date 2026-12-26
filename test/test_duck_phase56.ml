(* Phase 56: WITHOUT ROWID writer
   (Sqlite_file wo_without_rowid).  The table becomes an
   index btree, record = primary-key columns first (key
   order), then the other columns in table order; key
   NOT NULL + unique checked on post-affinity values;
   secondary indexes carry the primary-key columns not
   already indexed instead of a rowid.  Read back here
   through the phase-52 native reader.  Synthetic data
   only.  The same shapes were verified against Python
   sqlite3 (integrity_check, query plan, live PK
   constraint refusals) on a file this test exports when
   DUCK56_DIFF_OUT is set; see docs/DUCK-DB.md phase 56. *)

open Ocaml_opencode_lib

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
  let tables = die (Sqlite_file.read_tables path) in
  let ti =
    List.find (fun t -> t.Sqlite_file.ti_name = name) tables
  in
  (ti, die (Sqlite_file.scan_table path ti))

let scan_index path name =
  let schema = die (Sqlite_file.read_schema path) in
  let e =
    List.find (fun e -> e.Sqlite_file.se_name = name) schema
  in
  die
    (Sqlite_file.with_image path (fun img ->
         Sqlite_file.scan_index_btree img
           e.Sqlite_file.se_rootpage))

let idx name table columns unique =
  { Sqlite_file.wi_name = name;
    wi_table = table;
    wi_columns = columns;
    wi_unique = unique; wi_where = None; wi_order = []; wi_keys = [] }

let wor table pk =
  { Sqlite_file.no_write_options with
    wo_without_rowid = [ (table, pk) ]; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }

let () =
  let dir = temp_dir "duck56" in
  (* ---- composite key, declared types, secondary
     indexes (plain, PK-overlapping, unique) ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "w" [ "a"; "b"; "c" ]);
  die
    (Duck_db.import_rows db "w"
       [ [ Duck_db.Text "x"; Duck_db.Int 2L;
           Duck_db.Text "p" ];
         [ Duck_db.Text "y"; Duck_db.Int 1L;
           Duck_db.Text "q" ];
         [ Duck_db.Text "x"; Duck_db.Int 1L;
           Duck_db.Text "r" ] ]);
  let options =
    { Sqlite_file.wo_column_types =
        [ ( "w",
            [ ("a", "TEXT"); ("b", "INTEGER");
              ("c", "TEXT") ] ) ];
      wo_indexes =
        [ idx "w_c" "w" [ "c" ] false;
          idx "w_bc" "w" [ "b"; "c" ] false;
          idx "w_ca" "w" [ "c"; "a" ] true ];
      wo_without_rowid = [ ("w", [ "b"; "a" ]) ]; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
  in
  let path = Filename.concat dir "w.db" in
  let report =
    die
      (Sqlite_file.write_sqlite_file_with_options db options
         path)
  in
  check "report counts without-rowid table"
    (report.wr_without_rowid = 1 && report.wr_tables = 1
     && report.wr_rows = 3 && report.wr_indexes = 3);
  let ti, rows = scan path "w" in
  check "reader sees WITHOUT ROWID table"
    ti.Sqlite_file.ti_without_rowid;
  check "scan in primary-key order, columns aligned"
    (rows
     = [ (0L,
          [ Sqlite_file.Text "x"; Sqlite_file.Int 1L;
            Sqlite_file.Text "r" ]);
         (0L,
          [ Sqlite_file.Text "y"; Sqlite_file.Int 1L;
            Sqlite_file.Text "q" ]);
         (0L,
          [ Sqlite_file.Text "x"; Sqlite_file.Int 2L;
            Sqlite_file.Text "p" ]) ]);
  let schema = die (Sqlite_file.read_schema path) in
  check "schema sql carries PRIMARY KEY + WITHOUT ROWID"
    (List.exists
       (fun e ->
         e.Sqlite_file.se_type = "table"
         && e.Sqlite_file.se_sql
            = Some
                "CREATE TABLE \"w\" (\"a\" TEXT, \"b\" \
                 INTEGER, \"c\" TEXT, PRIMARY KEY (\"b\", \
                 \"a\")) WITHOUT ROWID")
       schema);
  check "no autoindex schema row for the key"
    (List.length schema = 4
     && not
          (List.exists
             (fun e ->
               String.length e.Sqlite_file.se_name >= 7
               && String.sub e.Sqlite_file.se_name 0 7
                  = "sqlite_")
             schema));
  check "secondary index record is (c, b, a)"
    (scan_index path "w_c"
     = [ [ Sqlite_file.Text "p"; Sqlite_file.Int 2L;
           Sqlite_file.Text "x" ];
         [ Sqlite_file.Text "q"; Sqlite_file.Int 1L;
           Sqlite_file.Text "y" ];
         [ Sqlite_file.Text "r"; Sqlite_file.Int 1L;
           Sqlite_file.Text "x" ] ]);
  check "PK-overlapping index record is (b, c, a)"
    (scan_index path "w_bc"
     = [ [ Sqlite_file.Int 1L; Sqlite_file.Text "q";
           Sqlite_file.Text "y" ];
         [ Sqlite_file.Int 1L; Sqlite_file.Text "r";
           Sqlite_file.Text "x" ];
         [ Sqlite_file.Int 2L; Sqlite_file.Text "p";
           Sqlite_file.Text "x" ] ]);
  check "unique index record is (c, a, b)"
    (scan_index path "w_ca"
     = [ [ Sqlite_file.Text "p"; Sqlite_file.Text "x";
           Sqlite_file.Int 2L ];
         [ Sqlite_file.Text "q"; Sqlite_file.Text "y";
           Sqlite_file.Int 1L ];
         [ Sqlite_file.Text "r"; Sqlite_file.Text "x";
           Sqlite_file.Int 1L ] ]);
  let imported, irep = die (Sqlite_file.import_to_duck path) in
  check "import_to_duck round trip in key order"
    (irep.ir_imported = [ ("w", 3) ]
     && die (Duck_db.select_all imported "w")
        = [ [ Duck_db.Text "x"; Duck_db.Int 1L;
              Duck_db.Text "r" ];
            [ Duck_db.Text "y"; Duck_db.Int 1L;
              Duck_db.Text "q" ];
            [ Duck_db.Text "x"; Duck_db.Int 2L;
              Duck_db.Text "p" ] ]);
  (* ---- empty table, all-columns key, mixed-type key
     order, int/text key distinctness ---- *)
  let db2 = Duck_db.open_db () in
  die (Duck_db.create_table db2 "empty_w" [ "id"; "v" ]);
  die (Duck_db.create_table db2 "allk" [ "a"; "b" ]);
  die
    (Duck_db.import_rows db2 "allk"
       [ [ Duck_db.Int 2L; Duck_db.Text "x" ];
         [ Duck_db.Int 1L; Duck_db.Text "y" ];
         [ Duck_db.Int 1L; Duck_db.Text "x" ] ]);
  die (Duck_db.create_table db2 "mixk" [ "x"; "v" ]);
  die
    (Duck_db.import_rows db2 "mixk"
       [ [ Duck_db.Text "a"; Duck_db.Int 1L ];
         [ Duck_db.Text "\xff\xfe"; Duck_db.Int 2L ];
         [ Duck_db.Int 2L; Duck_db.Int 3L ];
         [ Duck_db.Text ""; Duck_db.Int 4L ];
         [ Duck_db.Int (-1L); Duck_db.Int 5L ];
         [ Duck_db.Text "1"; Duck_db.Int 6L ];
         [ Duck_db.Int 1L; Duck_db.Int 7L ] ]);
  let p2 = Filename.concat dir "misc.db" in
  let rep2 =
    die
      (Sqlite_file.write_sqlite_file_with_options db2
         { Sqlite_file.no_write_options with
           wo_indexes = [ idx "empty_v" "empty_w" [ "v" ] false ];
           wo_without_rowid =
             [ ("empty_w", [ "id" ]); ("allk", [ "a"; "b" ]);
               ("mixk", [ "x" ]) ] }
         p2)
  in
  check "three without-rowid tables counted"
    (rep2.wr_without_rowid = 3 && rep2.wr_rows = 10);
  let _, empty_rows = scan p2 "empty_w" in
  check "empty without-rowid table scans empty"
    (empty_rows = [] && scan_index p2 "empty_v" = []);
  let _, allk_rows = scan p2 "allk" in
  check "all-columns key order"
    (List.map snd allk_rows
     = [ [ Sqlite_file.Int 1L; Sqlite_file.Text "x" ];
         [ Sqlite_file.Int 1L; Sqlite_file.Text "y" ];
         [ Sqlite_file.Int 2L; Sqlite_file.Text "x" ] ]);
  let _, mixk_rows = scan p2 "mixk" in
  check "mixed-type key order numeric<text<blob, 1 <> '1'"
    (List.map
       (fun (_, vs) -> List.hd vs)
       mixk_rows
     = [ Sqlite_file.Int (-1L); Sqlite_file.Int 1L;
         Sqlite_file.Int 2L; Sqlite_file.Text "";
         Sqlite_file.Text "1"; Sqlite_file.Text "a";
         Sqlite_file.Blob "\xff\xfe" ]);
  (* ---- mixed rowid + without-rowid in one file ---- *)
  let db3 = Duck_db.open_db () in
  die (Duck_db.create_table db3 "plain" [ "a"; "b" ]);
  die
    (Duck_db.import_rows db3 "plain"
       [ [ Duck_db.Int 9L; Duck_db.Text "z" ];
         [ Duck_db.Int 3L; Duck_db.Text "y" ] ]);
  die (Duck_db.create_table db3 "wor" [ "id"; "v" ]);
  die
    (Duck_db.import_rows db3 "wor"
       [ [ Duck_db.Int 5L; Duck_db.Text "e" ];
         [ Duck_db.Int 4L; Duck_db.Text "d" ] ]);
  let p3 = Filename.concat dir "mixed.db" in
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options db3
          { Sqlite_file.no_write_options with
            wo_indexes =
              [ idx "plain_b" "plain" [ "b" ] false;
                idx "wor_v" "wor" [ "v" ] false ];
            wo_without_rowid = [ ("wor", [ "id" ]) ] }
          p3));
  let plain_ti, plain_rows = scan p3 "plain" in
  let wor_ti, wor_rows = scan p3 "wor" in
  check "rowid table keeps rowids beside without-rowid"
    (not plain_ti.Sqlite_file.ti_without_rowid
     && wor_ti.Sqlite_file.ti_without_rowid
     && List.map fst plain_rows = [ 1L; 2L ]
     && List.map snd wor_rows
        = [ [ Sqlite_file.Int 4L; Sqlite_file.Text "d" ];
            [ Sqlite_file.Int 5L; Sqlite_file.Text "e" ] ]);
  check "rowid index suffix is rowid, wor suffix is key"
    (scan_index p3 "plain_b"
     = [ [ Sqlite_file.Text "y"; Sqlite_file.Int 2L ];
         [ Sqlite_file.Text "z"; Sqlite_file.Int 1L ] ]
     && scan_index p3 "wor_v"
        = [ [ Sqlite_file.Text "d"; Sqlite_file.Int 4L ];
            [ Sqlite_file.Text "e"; Sqlite_file.Int 5L ] ]);
  (* ---- big permuted key + overflow payload ---- *)
  let n_big = 20000 in
  let dbb = Duck_db.open_db () in
  die (Duck_db.create_table dbb "big" [ "id"; "body" ]);
  die
    (Duck_db.import_rows dbb "big"
       (List.init n_big (fun i ->
            let id = (i * 7919) mod n_big in
            [ Duck_db.Int (Int64.of_int id);
              Duck_db.Text
                (Printf.sprintf "body-%05d" id) ])));
  die (Duck_db.create_table dbb "ov" [ "id"; "payload" ]);
  die
    (Duck_db.import_rows dbb "ov"
       (List.init 20 (fun i ->
            [ Duck_db.Int (Int64.of_int (20 - i));
              Duck_db.Text
                (Printf.sprintf "%02d" i
                 ^ String.make 100000 'x') ])));
  let pb = Filename.concat dir "big.db" in
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options dbb
          { Sqlite_file.wo_column_types =
              [ ("big", [ ("id", "INTEGER") ]);
                ("ov", [ ("id", "INTEGER") ]) ];
            wo_indexes = [ idx "big_body" "big" [ "body" ] true ];
            wo_without_rowid =
              [ ("big", [ "id" ]); ("ov", [ "id" ]) ]; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
          pb));
  let _, big_rows = scan pb "big" in
  check "20000-row without-rowid scan in key order"
    (List.length big_rows = n_big
     && List.mapi
          (fun id (_, vs) ->
            vs
            = [ Sqlite_file.Int (Int64.of_int id);
                Sqlite_file.Text
                  (Printf.sprintf "body-%05d" id) ])
          big_rows
        |> List.for_all Fun.id);
  let big_idx = scan_index pb "big_body" in
  check "20000-row secondary index order with key suffix"
    (List.length big_idx = n_big
     && List.mapi
          (fun id entry ->
            entry
            = [ Sqlite_file.Text
                  (Printf.sprintf "body-%05d" id);
                Sqlite_file.Int (Int64.of_int id) ])
          big_idx
        |> List.for_all Fun.id);
  let _, ov_rows = scan pb "ov" in
  check "overflow payloads in without-rowid table"
    (List.length ov_rows = 20
     && List.fold_left
          (fun acc (_, vs) ->
            match vs with
            | [ _; Sqlite_file.Text s ] ->
                acc + String.length s
            | _ -> -1)
          0 ov_rows
        = 20 * 100002);
  (* ---- refusals: named, no file left ---- *)
  let refuse name db options target =
    let p = Filename.concat dir target in
    match
      Sqlite_file.write_sqlite_file_with_options db options p
    with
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
  refuse "without-rowid unknown table refused" one_row
    (wor "nope" [ "a" ]) "r1.db";
  refuse "without-rowid duplicate table refused" one_row
    { Sqlite_file.no_write_options with
      wo_without_rowid = [ ("t", [ "a" ]); ("t", [ "b" ]) ] }
    "r2.db";
  refuse "without-rowid empty key refused" one_row
    (wor "t" []) "r3.db";
  refuse "without-rowid unknown key column refused" one_row
    (wor "t" [ "nope" ]) "r4.db";
  refuse "without-rowid duplicate key column refused" one_row
    (wor "t" [ "a"; "a" ]) "r5.db";
  refuse "NULL primary key refused"
    (simple_db [ [ Duck_db.Null; Duck_db.Text "x" ] ])
    (wor "t" [ "a" ]) "r6.db";
  refuse "NULL composite key component refused"
    (simple_db
       [ [ Duck_db.Int 1L; Duck_db.Text "x" ];
         [ Duck_db.Int 2L; Duck_db.Null ] ])
    (wor "t" [ "a"; "b" ]) "r7.db";
  refuse "duplicate primary key refused"
    (simple_db
       [ [ Duck_db.Int 1L; Duck_db.Text "x" ];
         [ Duck_db.Int 1L; Duck_db.Text "y" ] ])
    (wor "t" [ "a" ]) "r8.db";
  refuse "duplicate key after affinity refused"
    (simple_db
       [ [ Duck_db.Text "007"; Duck_db.Text "x" ];
         [ Duck_db.Int 7L; Duck_db.Text "y" ] ])
    { Sqlite_file.wo_column_types =
        [ ("t", [ ("a", "INTEGER") ]) ];
      wo_indexes = [];
      wo_without_rowid = [ ("t", [ "a" ]) ]; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
    "r9.db";
  refuse "duplicate key int/real equality refused"
    (simple_db
       [ [ Duck_db.Int 1L; Duck_db.Text "x" ];
         [ Duck_db.Text "1.0"; Duck_db.Text "y" ] ])
    { Sqlite_file.wo_column_types =
        [ ("t", [ ("a", "NUMERIC") ]) ];
      wo_indexes = [];
      wo_without_rowid = [ ("t", [ "a" ]) ]; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
    "r10.db";
  (* ---- differential export for Python sqlite3 ---- *)
  (match Sys.getenv_opt "DUCK56_DIFF_OUT" with
   | None -> ()
   | Some out ->
       let d = Duck_db.open_db () in
       die (Duck_db.create_table d "w" [ "a"; "b"; "c" ]);
       die
         (Duck_db.import_rows d "w"
            [ [ Duck_db.Text "x"; Duck_db.Int 2L;
                Duck_db.Text "p" ];
              [ Duck_db.Text "y"; Duck_db.Int 1L;
                Duck_db.Text "q" ];
              [ Duck_db.Text "x"; Duck_db.Int 1L;
                Duck_db.Text "r" ] ]);
       die (Duck_db.create_table d "w2" [ "id"; "v" ]);
       die
         (Duck_db.import_rows d "w2"
            [ [ Duck_db.Text "007"; Duck_db.Text "seven" ];
              [ Duck_db.Int 3L; Duck_db.Text "three" ] ]);
       die (Duck_db.create_table d "empty_w" [ "id"; "v" ]);
       die (Duck_db.create_table d "plain" [ "a"; "b" ]);
       die
         (Duck_db.import_rows d "plain"
            [ [ Duck_db.Int 9L; Duck_db.Text "z" ];
              [ Duck_db.Int 3L; Duck_db.Text "y" ] ]);
       die (Duck_db.create_table d "big" [ "id"; "body" ]);
       die
         (Duck_db.import_rows d "big"
            (List.init n_big (fun i ->
                 let id = (i * 7919) mod n_big in
                 [ Duck_db.Int (Int64.of_int id);
                   Duck_db.Text
                     (Printf.sprintf "body-%05d" id) ])));
       die (Duck_db.create_table d "ov" [ "id"; "payload" ]);
       die
         (Duck_db.import_rows d "ov"
            (List.init 20 (fun i ->
                 [ Duck_db.Int (Int64.of_int (20 - i));
                   Duck_db.Text
                     (Printf.sprintf "%02d" i
                      ^ String.make 100000 'x') ])));
       ignore
         (die
            (Sqlite_file.write_sqlite_file_with_options d
               { Sqlite_file.wo_column_types =
                   [ ( "w",
                       [ ("a", "TEXT"); ("b", "INTEGER");
                         ("c", "TEXT") ] );
                     ("w2", [ ("id", "INTEGER") ]);
                     ("big", [ ("id", "INTEGER") ]);
                     ("ov", [ ("id", "INTEGER") ]) ];
                 wo_indexes =
                   [ idx "w_c" "w" [ "c" ] false;
                     idx "w_bc" "w" [ "b"; "c" ] false;
                     idx "w_ca" "w" [ "c"; "a" ] true;
                     idx "plain_b" "plain" [ "b" ] false;
                     idx "big_body" "big" [ "body" ] true ];
                 wo_without_rowid =
                   [ ("w", [ "b"; "a" ]); ("w2", [ "id" ]);
                     ("empty_w", [ "id" ]);
                     ("big", [ "id" ]); ("ov", [ "id" ]) ]; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
               out)));
  Printf.printf "%d ok, %d fail\n" (!total - !failures)
    !failures;
  if !failures > 0 then exit 1
