(* Phase 69: rtree / rtree_i32 virtual tables.
   Import rebuilds the logical rows (id, stored
   coordinates, auxiliary values, in id order) from
   the _node/_rowid/_parent shadows under a structural
   validation gate (shadow shapes, node blob size for
   the page size, depth consistency, parent/rowid
   mappings matching the tree walk, no orphan or
   duplicate nodes/ids, min <= max, no NaN,
   interior boxes containing their children -- the
   rtreecheck conditions) and consumes the shadows;
   a table failing the gate demotes by name and its
   shadows import as ordinary tables.  The schema
   derivation derives a writer spec for a rebuilt
   table, and the writer re-synthesizes a balanced
   tree (fanout 51) with sqlite's coordinate
   conversion (float32 outward rounding by
   FLT_EPSILON scaling, rtree_i32 truncate-and-wrap),
   so a real sqlite answers range queries and passes
   rtreecheck/integrity_check on the export.
   Float coordinates land in duck as "%.17g" Text and
   are counted (phase 53); auxiliary float values
   likewise.  Synthetic fixture only, built by the
   real sqlite3 CLI through Sqlite_store; the fixture
   and exported file are left in the temp dir (paths
   printed) for the Python sqlite3 differential
   recorded in docs/DUCK-DB.md phase 69.  Never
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
    "CREATE TABLE plain (id INTEGER PRIMARY KEY, name);\n\
     INSERT INTO plain VALUES (1,'one'),(2,'two');\n\
     CREATE VIRTUAL TABLE rt2 USING rtree(id, x0, x1, y0, y1, +label, +weight);\n\
     INSERT INTO rt2 VALUES (1, 0.5, 1.5, -2.5, 2.5, 'a', 1.5),\n\
     (2, 0.1, 0.1, 0.1, 0.2, 'b', 7),\n\
     (3, NULL, NULL, 'abc', '12abc', NULL, NULL),\n\
     (10, -100.25, -50.5, 1000.0, 2000.0, CAST(x'00ff' AS BLOB), 'text'),\n\
     (-5, 9e999, 9e999, -9e999, -9e999, 'inf', 0)";
  exec_ok db
    "CREATE VIRTUAL TABLE rt1 USING rtree(id, x0, x1);\n\
     CREATE VIRTUAL TABLE rt5 USING rtree(id, a0, a1, b0, b1, c0, c1, d0, d1, e0, e1);\n\
     INSERT INTO rt5 VALUES (1, 0,1, 0,2, 0,3, 0,4, 0,5),\n\
     (2, -1.5,1.5, -2.5,2.5, -3.5,3.5, -4.5,4.5, -5.5,5.5);\n\
     CREATE VIRTUAL TABLE rti USING rtree_i32(id, x0, x1, +tag);\n\
     INSERT INTO rti VALUES (1, 0, 10, 'a'), (2, -5, 5, 'b'),\n\
     (3, 2147483648, 2147483648, 'wrap'), (4, 1.9, 2.9, 'trunc'),\n\
     (5, NULL, 'abc', NULL)";
  exec_ok db
    "CREATE VIRTUAL TABLE \"my rt\" USING rtree(\"id col\", [x0], `x1`, +\"lab el\" GEOMETRY);\n\
     INSERT INTO \"my rt\" VALUES (1, 0.25, 0.75, 'q'), (2, 5.0, 6.0, 'r')";
  exec_ok db
    "CREATE VIRTUAL TABLE rtbig USING rtree(id, x0, x1, y0, y1, +label);\n\
     WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM seq WHERE n < 2000)\n\
     INSERT INTO rtbig SELECT n, (n % 97) * 1.5, (n % 97) * 1.5 + 2.0,\n\
     (n % 89) * -0.25, (n % 89) * -0.25 + 1.0, 's' || n FROM seq";
  (* demote: the declaration is byte-patched after
     close (see below) into a shape sqlite would not
     create, so the rebuild refuses by name and the
     shadows import as ordinary tables *)
  exec_ok db
    "CREATE VIRTUAL TABLE rtbad USING rtree(id, x0, x1, +a);\n\
     INSERT INTO rtbad VALUES (1, 0, 1, 'x'), (2, 5, 6, 'y')"

(* same-length byte patch of the fixture file *)
let patch_file path needle replacement =
  assert (String.length needle = String.length replacement);
  let ic = open_in_bin path in
  let data =
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let n = String.length data and m = String.length needle in
  let rec find i =
    if i + m > n then failwith ("patch needle not found: " ^ needle)
    else if String.sub data i m = needle then i
    else find (i + 1)
  in
  let at = find 0 in
  let buf = Bytes.of_string data in
  Bytes.blit_string replacement 0 buf at m;
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_bytes oc buf)

let expected_rtree =
  [ "rt2"; "rt1"; "rt5"; "rti"; "my rt"; "rtbig" ]

let snapshots_equal db1 db2 names =
  List.for_all
    (fun name ->
      Duck_db.select_all db1 name
      = Duck_db.select_all db2 name)
    names

let () =
  let dir = temp_dir "duck69" in
  let fixture = Filename.concat dir "fixture.db" in
  let exported = Filename.concat dir "exported.db" in
  let db = open_sqlite fixture in
  seed db;
  Sqlite_store.close db;
  patch_file fixture "USING rtree(id, x0, x1, +a)"
    "USING rtree(id, x0, x1,  a)";
  Printf.printf "FIXTURE %s\nEXPORTED %s\n%!" fixture
    exported;
  let duck, report = die (S.import_to_duck fixture) in
  Printf.printf
    "imported=%d skipped=%s shadows=%d floats=%d\n%!"
    (List.length report.S.ir_imported)
    (String.concat ","
       (List.map
          (fun (n, r) -> n ^ ":" ^ r)
          report.S.ir_skipped))
    (List.length report.S.ir_shadow_tables)
    report.S.ir_float_cells;
  check "unparseable-decl rtree demotes named, shadows ordinary"
    (List.length report.S.ir_skipped = 1
     && (match List.assoc_opt "rtbad" report.S.ir_skipped with
         | Some r -> contains r "unparseable declaration"
         | None -> false)
     && Duck_db.table_columns duck "rtbad_node" <> None
     && Duck_db.table_columns duck "rtbad" = None);
  check "rt2 logical rows exact, id order, float32 text"
    (die (Duck_db.select_all duck "rt2")
     = [ [ Duck_db.Int (-5L); Text "inf"; Text "inf";
           Text "-inf"; Text "-inf"; Text "inf"; Int 0L ];
         [ Int 1L; Text "0.5"; Text "1.5"; Text "-2.5";
           Text "2.5"; Text "a"; Text "1.5" ];
         [ Int 2L; Text "0.099999986588954926";
           Text "0.10000000149011612";
           Text "0.099999986588954926";
           Text "0.20000000298023224"; Text "b"; Int 7L ];
         [ Int 3L; Text "0"; Text "0"; Text "0";
           Text "12"; Null; Null ];
         [ Int 10L; Text "-100.25"; Text "-50.5";
           Text "1000"; Text "2000"; Text "\000\255";
           Text "text" ] ]);
  check "rt1 empty, rt5/rti/my rt rows rebuilt"
    (Duck_db.table_row_count duck "rt1" = 0
     && Duck_db.table_columns duck "rt5"
        = Some
            [ "id"; "a0"; "a1"; "b0"; "b1"; "c0"; "c1";
              "d0"; "d1"; "e0"; "e1" ]
     && die (Duck_db.select_all duck "rti")
        = [ [ Duck_db.Int 1L; Int 0L; Int 10L; Text "a" ];
            [ Int 2L; Int (-5L); Int 5L; Text "b" ];
            [ Int 3L; Int (-2147483648L);
              Int (-2147483648L); Text "wrap" ];
            [ Int 4L; Int 1L; Int 2L; Text "trunc" ];
            [ Int 5L; Int 0L; Int 0L; Null ] ]
     && Duck_db.table_columns duck "my rt"
        = Some [ "id col"; "x0"; "x1"; "lab el" ]
     && Duck_db.table_row_count duck "rtbig" = 2000);
  check "rebuilt shadows consumed, not duck tables"
    (Duck_db.table_columns duck "rt2_node" = None
     && Duck_db.table_columns duck "rtbig_parent" = None
     && List.mem "rt2_rowid" report.S.ir_shadow_tables
     && List.length report.S.ir_shadow_tables = 18);
  (* float cells: rt2 5 rows x 4 coords + 1 aux float,
     rt5 2x10, my rt 2x2, rtbig 2000x4 *)
  check "float cells counted per coordinate/aux cell"
    (report.S.ir_float_cells
     = (5 * 4) + 1 + (2 * 10) + (2 * 2) + (2000 * 4));
  (* ---- derivation ---- *)
  let options, sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  Printf.printf
    "sor tables=%d rtree=%d skipped=%s\n%!" sor.S.sor_tables
    sor.S.sor_rtree_tables
    (String.concat ","
       (List.map fst sor.S.sor_skipped));
  check "derivation rtree tables exact, schema order"
    (List.map fst options.S.wo_rtree = expected_rtree
     && sor.S.sor_rtree_tables = 6);
  check "rt2/rti/quoted specs exact"
    (let spec = List.assoc "rt2" options.S.wo_rtree in
     (not spec.S.rt_i32)
     && spec.S.rt_id_column = "id"
     && spec.S.rt_coord_columns
        = [ "x0"; "x1"; "y0"; "y1" ]
     && spec.S.rt_aux_columns = [ "label"; "weight" ]
     && (List.assoc "rti" options.S.wo_rtree).S.rt_i32
     && (let spec = List.assoc "my rt" options.S.wo_rtree in
         spec.S.rt_id_column = "id col"
         && spec.S.rt_aux_columns = [ "lab el" ]));
  (* ---- export + re-import ---- *)
  let wr =
    die
      (S.write_sqlite_file_with_options duck options
         exported)
  in
  Printf.printf
    "wr tables=%d rows=%d pages=%d rtree=%d\n%!"
    wr.S.wr_tables wr.S.wr_rows wr.S.wr_pages
    wr.S.wr_rtree_tables;
  check "export rtree=6, tables = duck + 18 shadows"
    (wr.S.wr_rtree_tables = 6
     && wr.S.wr_tables
        = List.length report.S.ir_imported + 18);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import same tables, nothing skipped"
    (List.sort compare report2.S.ir_imported
     = List.sort compare report.S.ir_imported
     && report2.S.ir_skipped = []);
  List.iter
    (fun name ->
      if Duck_db.select_all duck name
         <> Duck_db.select_all duck2 name
      then Printf.printf "snapshot differs: %s\n%!" name)
    (List.map fst report.S.ir_imported);
  check "duck snapshots equal cell for cell"
    (snapshots_equal duck duck2
       (List.map fst report.S.ir_imported));
  let options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives same rtree set"
    (sor2.S.sor_rtree_tables = 6
     && List.map fst options2.S.wo_rtree = expected_rtree);
  (* ---- manual specs ---- *)
  let manual_dir = temp_dir "duck69manual" in
  let manual_path name = Filename.concat manual_dir name in
  Printf.printf "MANUAL %s\n%!" manual_dir;
  let manual_duck rows =
    let d = Duck_db.open_db () in
    die
      (Duck_db.create_table d "pts"
         [ "id"; "x0"; "x1"; "label" ]);
    die (Duck_db.import_rows d "pts" rows);
    d
  in
  let spec =
    { S.rt_i32 = false;
      rt_id_column = "id";
      rt_coord_columns = [ "x0"; "x1" ];
      rt_aux_columns = [ "label" ] }
  in
  let manual_wr =
    die
      (S.write_sqlite_file_with_options
         (manual_duck
            [ [ Duck_db.Int 1L; Text "0.1"; Text "0.1";
                Text "a" ];
              [ Int 2L; Int 0L; Int 1L; Null ];
              [ Int 3L; Null; Text "abc"; Text "c" ] ])
         { S.no_write_options with
           wo_rtree = [ ("pts", spec) ] }
         (manual_path "manual.db"))
  in
  check "manual rtree spec exports, 3 shadows"
    (manual_wr.S.wr_tables = 4
     && manual_wr.S.wr_rtree_tables = 1
     && manual_wr.S.wr_rows = 3);
  let manual_duck2, manual_report =
    die (S.import_to_duck (manual_path "manual.db"))
  in
  check "manual coordinates convert as sqlite insert"
    (manual_report.S.ir_skipped = []
     && die (Duck_db.select_all manual_duck2 "pts")
        = [ [ Duck_db.Int 1L;
              Text "0.099999986588954926";
              Text "0.10000000149011612"; Text "a" ];
            [ Int 2L; Text "0"; Text "1"; Null ];
            [ Int 3L; Text "0"; Text "0"; Text "c" ] ]);
  (* deterministic pseudo-random coordinate conversion
     fixture for the Python differential: x0 = x1 = v
     with v = ((i*7919) mod 200001 - 100000) / 997
     scaled by 10^((i mod 13) - 6), as %.17g text *)
  let random_rows =
    List.init 2000 (fun k ->
        let i = k + 1 in
        let base =
          float_of_int ((i * 7919) mod 200001 - 100000)
          /. 997.0
        in
        let v =
          base *. (10.0 ** float_of_int ((i mod 13) - 6))
        in
        let text = Printf.sprintf "%.17g" v in
        [ Duck_db.Int (Int64.of_int i); Text text;
          Text text; Null ])
  in
  let random_wr =
    die
      (S.write_sqlite_file_with_options
         (manual_duck random_rows)
         { S.no_write_options with
           wo_rtree = [ ("pts", spec) ] }
         (manual_path "manual_random.db"))
  in
  check "random-coordinate manual rtree exports"
    (random_wr.S.wr_rows = 2000
     && random_wr.S.wr_rtree_tables = 1);
  let i32_rows =
    List.init 2000 (fun k ->
        let i = k + 1 in
        let a = (i * 3000000) - 2000000000 in
        [ Duck_db.Int (Int64.of_int i);
          Text (string_of_int a); Text (string_of_int a);
          Null ])
  in
  let i32_wr =
    die
      (S.write_sqlite_file_with_options
         (manual_duck i32_rows)
         { S.no_write_options with
           wo_rtree =
             [ ("pts", { spec with rt_i32 = true }) ] }
         (manual_path "manual_i32.db"))
  in
  check "random-coordinate manual rtree_i32 exports"
    (i32_wr.S.wr_rows = 2000
     && i32_wr.S.wr_rtree_tables = 1);
  let refusal name options duck =
    match
      S.write_sqlite_file_with_options duck options
        (manual_path (name ^ ".db"))
    with
    | Error msg -> msg
    | Ok _ -> ""
  in
  check "duplicate id refuses named"
    (contains
       (refusal "dup"
          { S.no_write_options with
            wo_rtree = [ ("pts", spec) ] }
          (manual_duck
             [ [ Duck_db.Int 1L; Int 0L; Int 1L; Null ];
               [ Int 1L; Int 0L; Int 1L; Null ] ]))
       "duplicate id 1");
  check "non-integer id refuses named"
    (contains
       (refusal "badid"
          { S.no_write_options with
            wo_rtree = [ ("pts", spec) ] }
          (manual_duck
             [ [ Duck_db.Text "x"; Int 0L; Int 1L; Null ] ]))
       "non-integer");
  check "converted min > max refuses named"
    (contains
       (refusal "inverted"
          { S.no_write_options with
            wo_rtree = [ ("pts", spec) ] }
          (manual_duck
             [ [ Duck_db.Int 1L; Int 2L; Int 1L; Null ] ]))
       "constraint failed: pts.(x0<=x1)");
  check "odd coordinate count refuses named"
    (contains
       (refusal "odd"
          { S.no_write_options with
            wo_rtree =
              [ ( "pts",
                  { spec with
                    rt_coord_columns = [ "x0" ];
                    rt_aux_columns = [ "x1"; "label" ] } )
              ] }
          (manual_duck []))
       "dimension pairs");
  check "columns mismatch refuses named"
    (contains
       (refusal "cols"
          { S.no_write_options with
            wo_rtree =
              [ ( "pts",
                  { spec with
                    rt_coord_columns = [ "x0"; "zz" ] } )
              ] }
          (manual_duck []))
       "do not match");
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
