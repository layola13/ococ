(* Phase 55: writer declared types + indexes
   (Sqlite_file.write_sqlite_file_with_options).
   Declared types land in CREATE TABLE and sqlite column
   affinity is applied on write, so a round trip is
   cell-for-cell equal only where no conversion fired;
   indexes are real index btrees (0x0a/0x02) read back
   here through the native reader's index scan.
   Synthetic data only.  The same shapes were verified
   against Python sqlite3 (integrity_check, query plan,
   typeof, index order) on a file this test exports when
   DUCK55_DIFF_OUT is set; see docs/DUCK-DB.md phase 55. *)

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

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let scan path name =
  let tables = die (Sqlite_file.read_tables path) in
  let ti =
    List.find (fun t -> t.Sqlite_file.ti_name = name) tables
  in
  die (Sqlite_file.scan_table path ti)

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

let () =
  let dir = temp_dir "duck55" in
  (* ---- declared types + affinity ---- *)
  let db = Duck_db.open_db () in
  die
    (Duck_db.create_table db "typed"
       [ "i"; "n"; "r"; "s"; "v"; "b"; "u" ]);
  let rows =
    [ [ Duck_db.Text "123"; Duck_db.Text "1.50";
        Duck_db.Text "2"; Duck_db.Int 42L; Duck_db.Int 7L;
        Duck_db.Text "123"; Duck_db.Text "123" ];
      [ Duck_db.Text "abc"; Duck_db.Text "abc";
        Duck_db.Text "abc"; Duck_db.Text "abc";
        Duck_db.Text "abc"; Duck_db.Int 9L; Duck_db.Int 9L ];
      [ Duck_db.Text "1.0"; Duck_db.Text "2.0";
        Duck_db.Text "1e2"; Duck_db.Null; Duck_db.Null;
        Duck_db.Null; Duck_db.Null ];
      [ Duck_db.Text "9223372036854775808";
        Duck_db.Text "-9.223372036854776e18";
        Duck_db.Text "-0"; Duck_db.Text "x";
        Duck_db.Text "y"; Duck_db.Text "z";
        Duck_db.Int 1L ] ]
  in
  die (Duck_db.import_rows db "typed" rows);
  let options =
    { Sqlite_file.wo_column_types =
        [ ( "typed",
            [ ("i", "INTEGER"); ("n", "NUMERIC(10,2)");
              ("r", "REAL"); ("s", "TEXT");
              ("v", "VARCHAR(10)"); ("b", "BLOB") ] ) ];
      wo_indexes = [];
      wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
  in
  let path = Filename.concat dir "typed.db" in
  let report =
    die (Sqlite_file.write_sqlite_file_with_options db options path)
  in
  (* conversions: row1 i,n,r,s,v = 5; row2 none;
     row3 i,n,r = 3; row4 i,n,r = 3 *)
  check "affinity conversion count"
    (report.wr_affinity_conversions = 11
     && report.wr_indexes = 0);
  let schema = die (Sqlite_file.read_schema path) in
  check "create table carries declared types"
    (match schema with
     | [ e ] ->
         e.Sqlite_file.se_sql
         = Some
             "CREATE TABLE \"typed\" (\"i\" INTEGER, \
              \"n\" NUMERIC(10,2), \"r\" REAL, \"s\" TEXT, \
              \"v\" VARCHAR(10), \"b\" BLOB, \"u\")"
     | _ -> false);
  let tables = die (Sqlite_file.read_tables path) in
  check "reader parses declared types back"
    (match tables with
     | [ ti ] ->
         ti.Sqlite_file.ti_column_types
         = [ ("i", "INTEGER"); ("n", "NUMERIC(10,2)");
             ("r", "REAL"); ("s", "TEXT");
             ("v", "VARCHAR(10)"); ("b", "BLOB"); ("u", "") ]
     | _ -> false);
  let stored = List.map snd (scan path "typed") in
  check "affinity stored values row1"
    (List.nth stored 0
     = [ Sqlite_file.Int 123L; Sqlite_file.Float 1.5;
         Sqlite_file.Float 2.0; Sqlite_file.Text "42";
         Sqlite_file.Text "7"; Sqlite_file.Text "123";
         Sqlite_file.Text "123" ]);
  check "non-numeric text stays text under numeric affinity"
    (List.nth stored 1
     = [ Sqlite_file.Text "abc"; Sqlite_file.Text "abc";
         Sqlite_file.Text "abc"; Sqlite_file.Text "abc";
         Sqlite_file.Text "abc"; Sqlite_file.Int 9L;
         Sqlite_file.Int 9L ]);
  check "integral real text becomes integer, REAL stays real"
    (List.nth stored 2
     = [ Sqlite_file.Int 1L; Sqlite_file.Int 2L;
         Sqlite_file.Float 100.0; Sqlite_file.Null;
         Sqlite_file.Null; Sqlite_file.Null;
         Sqlite_file.Null ]);
  check "int64 overflow text and -2^63 float stay real"
    (List.nth stored 3
     = [ Sqlite_file.Float 9223372036854775808.0;
         Sqlite_file.Float (-9223372036854775808.0);
         Sqlite_file.Float 0.0; Sqlite_file.Text "x";
         Sqlite_file.Text "y"; Sqlite_file.Text "z";
         Sqlite_file.Int 1L ]);
  (* round trip is NOT cell-equal where affinity fired:
     floats land as %.17g text on import (phase 53) *)
  let db2, irep = die (Sqlite_file.import_to_duck path) in
  check "re-import shows converted cells honestly"
    (irep.ir_float_cells = 6
     && (match die (Duck_db.select_all db2 "typed") with
         | r1 :: _ ->
             r1
             = [ Duck_db.Int 123L; Duck_db.Text "1.5";
                 Duck_db.Text "2"; Duck_db.Text "42";
                 Duck_db.Text "7"; Duck_db.Text "123";
                 Duck_db.Text "123" ]
         | [] -> false));
  (* ---- no options: byte-identical to phase 54 ---- *)
  let p_plain = Filename.concat dir "plain.db" in
  let p_opts = Filename.concat dir "plain_opts.db" in
  ignore (die (Sqlite_file.write_sqlite_file db p_plain));
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options db
          Sqlite_file.no_write_options p_opts));
  check "no options byte-identical to write_sqlite_file"
    (read_file p_plain = read_file p_opts);
  (* ---- single-column index, mixed types ---- *)
  let dbm = Duck_db.open_db () in
  die (Duck_db.create_table dbm "mix" [ "x" ]);
  let mix_values =
    [ Duck_db.Text "a"; Duck_db.Null; Duck_db.Int 10L;
      Duck_db.Text ""; Duck_db.Text "\000a\255";
      Duck_db.Int (-3L); Duck_db.Text "10";
      Duck_db.Int 1L; Duck_db.Text "A"; Duck_db.Int 2L;
      Duck_db.Text "\255" ]
  in
  die
    (Duck_db.import_rows dbm "mix"
       (List.map (fun v -> [ v ]) mix_values));
  let pm = Filename.concat dir "mix.db" in
  let repm =
    die
      (Sqlite_file.write_sqlite_file_with_options dbm
         { Sqlite_file.no_write_options with
           wo_indexes = [ idx "mix_x" "mix" [ "x" ] false ] }
         pm)
  in
  check "index report count" (repm.wr_indexes = 1);
  let schema_m = die (Sqlite_file.read_schema pm) in
  check "schema table+index rows"
    (List.map
       (fun e ->
         ( e.Sqlite_file.se_type, e.Sqlite_file.se_name,
           e.Sqlite_file.se_table, e.Sqlite_file.se_sql ))
       schema_m
     = [ ("table", "mix", "mix",
          Some "CREATE TABLE \"mix\" (\"x\")");
         ("index", "mix_x", "mix",
          Some "CREATE INDEX \"mix_x\" ON \"mix\" (\"x\")") ]
     && List.for_all
          (fun e -> e.Sqlite_file.se_rootpage > 1)
          schema_m);
  check "read_tables excludes index rows"
    (List.map
       (fun t -> t.Sqlite_file.ti_name)
       (die (Sqlite_file.read_tables pm))
     = [ "mix" ]);
  (* NULL < numeric < TEXT byte order < BLOB byte order;
     rowids are 1-based positions in mix_values *)
  check "mixed-type index order"
    (scan_index pm "mix_x"
     = [ [ Sqlite_file.Null; Sqlite_file.Int 2L ];
         [ Sqlite_file.Int (-3L); Sqlite_file.Int 6L ];
         [ Sqlite_file.Int 1L; Sqlite_file.Int 8L ];
         [ Sqlite_file.Int 2L; Sqlite_file.Int 10L ];
         [ Sqlite_file.Int 10L; Sqlite_file.Int 3L ];
         [ Sqlite_file.Text ""; Sqlite_file.Int 4L ];
         [ Sqlite_file.Text "10"; Sqlite_file.Int 7L ];
         [ Sqlite_file.Text "A"; Sqlite_file.Int 9L ];
         [ Sqlite_file.Text "a"; Sqlite_file.Int 1L ];
         [ Sqlite_file.Blob "\000a\255"; Sqlite_file.Int 5L ];
         [ Sqlite_file.Blob "\255"; Sqlite_file.Int 11L ] ]);
  let dbm2, _ = die (Sqlite_file.import_to_duck pm) in
  check "import ignores index, rows equal"
    (die (Duck_db.select_all dbm2 "mix")
     = die (Duck_db.select_all dbm "mix"));
  (* ---- int/real mix under INTEGER affinity ---- *)
  let dbf = Duck_db.open_db () in
  die (Duck_db.create_table dbf "f" [ "x" ]);
  die
    (Duck_db.import_rows dbf "f"
       [ [ Duck_db.Text "1.5" ]; [ Duck_db.Int 1L ];
         [ Duck_db.Text "0.5" ]; [ Duck_db.Int 2L ];
         [ Duck_db.Text "1.0" ] ]);
  let pf = Filename.concat dir "f.db" in
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options dbf
          { Sqlite_file.wo_column_types =
              [ ("f", [ ("x", "INTEGER") ]) ];
            wo_indexes = [ idx "f_x" "f" [ "x" ] false ];
            wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
          pf));
  check "int/real index order, equal keys by rowid"
    (scan_index pf "f_x"
     = [ [ Sqlite_file.Float 0.5; Sqlite_file.Int 3L ];
         [ Sqlite_file.Int 1L; Sqlite_file.Int 2L ];
         [ Sqlite_file.Int 1L; Sqlite_file.Int 5L ];
         [ Sqlite_file.Float 1.5; Sqlite_file.Int 1L ];
         [ Sqlite_file.Int 2L; Sqlite_file.Int 4L ] ]);
  (* ---- multi-column + unique, NULLs never conflict ---- *)
  let dbu = Duck_db.open_db () in
  die (Duck_db.create_table dbu "u" [ "a"; "b" ]);
  die
    (Duck_db.import_rows dbu "u"
       [ [ Duck_db.Int 1L; Duck_db.Text "y" ];
         [ Duck_db.Null; Duck_db.Text "x" ];
         [ Duck_db.Int 1L; Duck_db.Text "x" ];
         [ Duck_db.Null; Duck_db.Text "x" ];
         [ Duck_db.Int 2L; Duck_db.Null ];
         [ Duck_db.Int 2L; Duck_db.Null ] ]);
  let pu = Filename.concat dir "u.db" in
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options dbu
          { Sqlite_file.no_write_options with
            wo_indexes = [ idx "u_ab" "u" [ "a"; "b" ] true ] }
          pu));
  check "multi-column unique index order"
    (scan_index pu "u_ab"
     = [ [ Sqlite_file.Null; Sqlite_file.Text "x";
           Sqlite_file.Int 2L ];
         [ Sqlite_file.Null; Sqlite_file.Text "x";
           Sqlite_file.Int 4L ];
         [ Sqlite_file.Int 1L; Sqlite_file.Text "x";
           Sqlite_file.Int 3L ];
         [ Sqlite_file.Int 1L; Sqlite_file.Text "y";
           Sqlite_file.Int 1L ];
         [ Sqlite_file.Int 2L; Sqlite_file.Null;
           Sqlite_file.Int 5L ];
         [ Sqlite_file.Int 2L; Sqlite_file.Null;
           Sqlite_file.Int 6L ] ]);
  check "unique index sql text"
    (List.exists
       (fun e ->
         e.Sqlite_file.se_sql
         = Some
             "CREATE UNIQUE INDEX \"u_ab\" ON \"u\" \
              (\"a\", \"b\")")
       (die (Sqlite_file.read_schema pu)));
  (* empty table index: empty leaf root *)
  let dbe = Duck_db.open_db () in
  die (Duck_db.create_table dbe "e" [ "a" ]);
  let pe = Filename.concat dir "e.db" in
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options dbe
          { Sqlite_file.no_write_options with
            wo_indexes = [ idx "e_a" "e" [ "a" ] false ] }
          pe));
  check "empty table index scans empty"
    (scan_index pe "e_a" = [] && scan pe "e" = []);
  (* ---- large index: 20000 permuted ids, unique ---- *)
  let dbb = Duck_db.open_db () in
  die (Duck_db.create_table dbb "big" [ "id"; "body" ]);
  let n_big = 20000 in
  die
    (Duck_db.import_rows dbb "big"
       (List.init n_big (fun i ->
            [ Duck_db.Int (Int64.of_int ((i * 7919) mod n_big));
              Duck_db.Text ("body-" ^ string_of_int i) ])));
  let pb = Filename.concat dir "big.db" in
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options dbb
          { Sqlite_file.no_write_options with
            wo_indexes =
              [ idx "big_id" "big" [ "id" ] true;
                idx "big_body" "big" [ "body" ] false ] }
          pb));
  let big_idx = scan_index pb "big_id" in
  check "20000-row unique index sorted with rowids"
    (List.length big_idx = n_big
     && List.mapi
          (fun id entry ->
            match entry with
            | [ Sqlite_file.Int k; Sqlite_file.Int rowid ] ->
                k = Int64.of_int id
                && Int64.to_int rowid >= 1
                && ((Int64.to_int rowid - 1) * 7919) mod n_big
                   = id
            | _ -> false)
          big_idx
        |> List.for_all Fun.id);
  let body_idx = scan_index pb "big_body" in
  check "20000-row text index sorted"
    (List.length body_idx = n_big
     && (let keys =
           List.map
             (function
               | [ Sqlite_file.Text s; _ ] -> s | _ -> "")
             body_idx
         in
         keys = List.sort String.compare keys));
  (* ---- overflow index keys ---- *)
  let dbo = Duck_db.open_db () in
  die (Duck_db.create_table dbo "ov" [ "k" ]);
  let n_ov = 3000 in
  die
    (Duck_db.import_rows dbo "ov"
       (List.init n_ov (fun i ->
            [ Duck_db.Text
                (Printf.sprintf "%04d" ((i * 104729) mod n_ov)
                 ^ String.make 3000 'x') ])));
  die (Duck_db.create_table dbo "huge" [ "k" ]);
  die
    (Duck_db.import_rows dbo "huge"
       (List.init 20 (fun i ->
            [ Duck_db.Text
                (Printf.sprintf "%02d" (19 - i)
                 ^ String.make 100000 'y') ])));
  let po = Filename.concat dir "ov.db" in
  ignore
    (die
       (Sqlite_file.write_sqlite_file_with_options dbo
          { Sqlite_file.no_write_options with
            wo_indexes =
              [ idx "ov_k" "ov" [ "k" ] true;
                idx "huge_k" "huge" [ "k" ] false ] }
          po));
  let ov_idx = scan_index po "ov_k" in
  check "overflow keys index order and lengths"
    (List.length ov_idx = n_ov
     && List.mapi
          (fun id entry ->
            match entry with
            | [ Sqlite_file.Text s; _ ] ->
                String.length s = 3004
                && String.sub s 0 4 = Printf.sprintf "%04d" id
            | _ -> false)
          ov_idx
        |> List.for_all Fun.id);
  let huge_idx = scan_index po "huge_k" in
  check "100KB keys index order"
    (List.length huge_idx = 20
     && List.mapi
          (fun id entry ->
            match entry with
            | [ Sqlite_file.Text s; Sqlite_file.Int rowid ] ->
                String.length s = 100002
                && String.sub s 0 2 = Printf.sprintf "%02d" id
                && rowid = Int64.of_int (20 - id)
            | _ -> false)
          huge_idx
        |> List.for_all Fun.id);
  (* ---- refusals: named, no file left ---- *)
  let refuse name db options target =
    let p = Filename.concat dir target in
    match
      Sqlite_file.write_sqlite_file_with_options db options p
    with
    | Error _ -> check name (not (Sys.file_exists p))
    | Ok _ -> check name false
  in
  let simple_db () =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "t" [ "a"; "b" ]);
    die
      (Duck_db.import_rows d "t"
         [ [ Duck_db.Int 1L; Duck_db.Text "x" ] ]);
    d
  in
  let with_decl decl =
    { Sqlite_file.wo_column_types = [ ("t", [ ("a", decl) ]) ];
      wo_indexes = [];
      wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
  in
  List.iteri
    (fun i decl ->
      refuse
        (Printf.sprintf "bad declared type refused: %S" decl)
        (simple_db ()) (with_decl decl)
        (Printf.sprintf "rd%d.db" i))
    [ "TEXT; DROP TABLE t"; "INTEGER PRIMARY KEY";
      "TEXT PRIMARY KEY"; ""; "123"; "VARCHAR(";
      "TEXT)"; "TEXT DEFAULT 'x'"; "TEXT COLLATE NOCASE";
      "TEXT NOT NULL"; "TEXT--comment"; "\"TEXT\"" ];
  refuse "declared type unknown table refused" (simple_db ())
    { Sqlite_file.wo_column_types =
        [ ("nope", [ ("a", "TEXT") ]) ];
      wo_indexes = [];
      wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
    "r1.db";
  refuse "declared type unknown column refused" (simple_db ())
    { Sqlite_file.wo_column_types =
        [ ("t", [ ("nope", "TEXT") ]) ];
      wo_indexes = [];
      wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
    "r2.db";
  refuse "duplicate declared type refused" (simple_db ())
    { Sqlite_file.wo_column_types =
        [ ("t", [ ("a", "TEXT"); ("a", "INTEGER") ]) ];
      wo_indexes = [];
      wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
    "r3.db";
  let with_index ix =
    { Sqlite_file.no_write_options with wo_indexes = [ ix ] }
  in
  refuse "empty index name refused" (simple_db ())
    (with_index (idx "" "t" [ "a" ] false)) "r4.db";
  refuse "sqlite_ index name refused" (simple_db ())
    (with_index (idx "sqlite_evil" "t" [ "a" ] false)) "r5.db";
  refuse "index name colliding with table refused"
    (simple_db ())
    (with_index (idx "T" "t" [ "a" ] false)) "r6.db";
  refuse "duplicate index name refused" (simple_db ())
    { Sqlite_file.no_write_options with
      wo_indexes =
        [ idx "ix" "t" [ "a" ] false;
          idx "IX" "t" [ "b" ] false ] }
    "r7.db";
  refuse "index unknown table refused" (simple_db ())
    (with_index (idx "ix" "nope" [ "a" ] false)) "r8.db";
  refuse "index unknown column refused" (simple_db ())
    (with_index (idx "ix" "t" [ "nope" ] false)) "r9.db";
  refuse "index no columns refused" (simple_db ())
    (with_index (idx "ix" "t" [] false)) "r10.db";
  let dup_db () =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "t" [ "a" ]);
    die
      (Duck_db.import_rows d "t"
         [ [ Duck_db.Int 1L ]; [ Duck_db.Int 1L ] ]);
    d
  in
  refuse "unique duplicate refused" (dup_db ())
    (with_index (idx "ix" "t" [ "a" ] true)) "r11.db";
  let dup_aff_db () =
    let d = Duck_db.open_db () in
    die (Duck_db.create_table d "t" [ "a" ]);
    die
      (Duck_db.import_rows d "t"
         [ [ Duck_db.Int 1L ]; [ Duck_db.Text "1" ] ]);
    d
  in
  refuse "unique duplicate after affinity refused"
    (dup_aff_db ())
    { Sqlite_file.wo_column_types =
        [ ("t", [ ("a", "INTEGER") ]) ];
      wo_indexes = [ idx "ix" "t" [ "a" ] true ];
      wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
    "r12.db";
  check "unique refusal names the index"
    (match
       Sqlite_file.write_sqlite_file_with_options (dup_db ())
         (with_index (idx "my_unique_ix" "t" [ "a" ] true))
         (Filename.concat dir "r13.db")
     with
     | Error msg ->
         Sqlite_file.contains_sub msg "my_unique_ix"
     | Ok _ -> false);
  (* ---- differential export for Python sqlite3 ---- *)
  (match Sys.getenv_opt "DUCK55_DIFF_OUT" with
   | None -> ()
   | Some out ->
       let d = Duck_db.open_db () in
       die
         (Duck_db.create_table d "typed"
            [ "i"; "n"; "r"; "s"; "v"; "b"; "u" ]);
       die (Duck_db.import_rows d "typed" rows);
       die (Duck_db.create_table d "mix" [ "x" ]);
       die
         (Duck_db.import_rows d "mix"
            (List.map (fun v -> [ v ]) mix_values));
       die (Duck_db.create_table d "big" [ "id"; "body" ]);
       die
         (Duck_db.import_rows d "big"
            (List.init n_big (fun i ->
                 [ Duck_db.Int
                     (Int64.of_int ((i * 7919) mod n_big));
                   Duck_db.Text ("body-" ^ string_of_int i) ])));
       die (Duck_db.create_table d "ov" [ "k" ]);
       die
         (Duck_db.import_rows d "ov"
            (List.init n_ov (fun i ->
                 [ Duck_db.Text
                     (Printf.sprintf "%04d"
                        ((i * 104729) mod n_ov)
                      ^ String.make 3000 'x') ])));
       die (Duck_db.create_table d "u" [ "a"; "b" ]);
       die
         (Duck_db.import_rows d "u"
            [ [ Duck_db.Int 1L; Duck_db.Text "y" ];
              [ Duck_db.Null; Duck_db.Text "x" ];
              [ Duck_db.Int 1L; Duck_db.Text "x" ];
              [ Duck_db.Null; Duck_db.Text "x" ];
              [ Duck_db.Int 2L; Duck_db.Null ];
              [ Duck_db.Int 2L; Duck_db.Null ] ]);
       ignore
         (die
            (Sqlite_file.write_sqlite_file_with_options d
               { Sqlite_file.wo_column_types =
                   [ ( "typed",
                       [ ("i", "INTEGER");
                         ("n", "NUMERIC(10,2)");
                         ("r", "REAL"); ("s", "TEXT");
                         ("v", "VARCHAR(10)"); ("b", "BLOB") ] )
                   ];
                 wo_indexes =
                   [ idx "mix_x" "mix" [ "x" ] false;
                     idx "big_id" "big" [ "id" ] true;
                     idx "big_body" "big" [ "body" ] false;
                     idx "ov_k" "ov" [ "k" ] true;
                     idx "u_ab" "u" [ "a"; "b" ] true ];
                 wo_without_rowid = []; wo_constraints = [];
      wo_without_rowid_order = []; wo_fts5 = []; wo_rtree = []; wo_geopoly = [] }
               out)));
  Printf.printf "%d ok, %d fail\n" (!total - !failures) !failures;
  if !failures > 0 then exit 1
