(* Phase 76: FTS5 doclist cross-leaf splitting.
   The export writer used to keep one term's doclist
   in a single segment leaf and refuse by name past
   the 65535-byte leaf bound (phase 75); it now
   splits a large doclist across ~4050-byte leaves
   the way sqlite does (completion region, fresh
   doclist with absolute rowid, pure-completion
   leaves for one huge document entry, truncated
   separator term in _idx for the leaf where entries
   resume, no doclist index page).  The contentless
   import reader likewise now accepts every split
   form sqlite produces: restart = 4 (empty
   completion), pure-completion leaves (restart 0,
   footer at leaf end) and completion followed
   directly by term entries (restart 0, first entry
   past offset 4).  A single term name that alone
   needs a leaf over the bound still refuses by
   name.  Synthetic fixture only, built by the real
   sqlite3 CLI through Sqlite_store; the fixture and
   exported files are left in the temp dir (paths
   printed) for the Python sqlite3 differential
   recorded in docs/DUCK-DB.md phase 76.  Never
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

let big_insert table =
  Printf.sprintf
    "WITH RECURSIVE seq(n) AS (SELECT 1 UNION ALL \
     SELECT n+1 FROM seq WHERE n < 30000) \
     INSERT INTO %s(rowid, a) SELECT n, \
     'common uniq' || n FROM seq"
    table

let seed db =
  exec_ok db
    "CREATE VIRTUAL TABLE ft_big USING fts5(a, \
     prefix='2')";
  exec_ok db (big_insert "ft_big");
  exec_ok db
    "INSERT INTO ft_big(rowid, a) VALUES \
     (30001, 'zebra common'), (30002, 'other words')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_cl_big USING \
     fts5(a, content='')";
  exec_ok db (big_insert "ft_cl_big");
  exec_ok db
    "CREATE VIRTUAL TABLE ft_cl_opt USING \
     fts5(a, content='')";
  exec_ok db (big_insert "ft_cl_opt");
  exec_ok db "INSERT INTO ft_cl_opt(ft_cl_opt) \
              VALUES('optimize')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_huge USING fts5(a)";
  exec_ok db
    "INSERT INTO ft_huge(rowid, a) VALUES \
     (1, replace(hex(zeroblob(50000)), '00', \
     'common ')), (2, 'common other'), \
     (3, 'zebra')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_cl_huge USING \
     fts5(a, content='')";
  exec_ok db
    "INSERT INTO ft_cl_huge(rowid, a) VALUES \
     (1, replace(hex(zeroblob(50000)), '00', \
     'common ')), (2, 'common other'), \
     (3, 'zebra')"

let expected_fts5 =
  [ "ft_big"; "ft_cl_big"; "ft_cl_opt"; "ft_huge";
    "ft_cl_huge" ]

let snapshots_equal db1 db2 names =
  List.for_all
    (fun name ->
      Duck_db.select_all db1 name
      = Duck_db.select_all db2 name)
    names

let base_spec =
  { S.wf_columns = [ ("a", false) ];
    wf_tokenizer = S.Wfts_unicode61 1;
    wf_porter = false;
    wf_prefix = [];
    wf_detail = S.Wfts_detail_full;
    wf_columnsize = true;
    wf_content = S.Wfts_contentful;
    wf_pretokenized = false;
    wf_averages = None }

let () =
  let dir = temp_dir "duck76" in
  let fixture = Filename.concat dir "fixture.db" in
  let exported = Filename.concat dir "exported.db" in
  let manual = Filename.concat dir "manual.db" in
  let db = open_sqlite fixture in
  seed db;
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\nEXPORTED %s\nMANUAL %s\n%!"
    fixture exported manual;
  let duck, report = die (S.import_to_duck fixture) in
  Printf.printf
    "imported=%d skipped=%s shadows=%d\n%!"
    (List.length report.S.ir_imported)
    (String.concat ","
       (List.map
          (fun (n, r) -> n ^ ":" ^ r)
          report.S.ir_skipped))
    (List.length report.S.ir_shadow_tables);
  check "split-doclist tables import, nothing skipped"
    (report.S.ir_skipped = []
     && List.sort compare
          (List.map fst report.S.ir_imported)
        = List.sort compare expected_fts5);
  check "contentless big pseudo-text exact ends"
    (let rows = die (Duck_db.select_all duck "ft_cl_big") in
     List.length rows = 30000
     && List.nth rows 0
        = [ Duck_db.Text "common uniq1" ]
     && List.nth rows 29999
        = [ Duck_db.Text "common uniq30000" ]);
  check "contentless optimized split pseudo-text exact"
    (let rows = die (Duck_db.select_all duck "ft_cl_opt") in
     List.length rows = 30000
     && List.nth rows 12344
        = [ Duck_db.Text "common uniq12345" ]);
  check "contentless huge-doc pseudo-text exact"
    (let rows =
       die (Duck_db.select_all duck "ft_cl_huge")
     in
     List.length rows = 3
     && (match List.nth rows 0 with
         | [ Duck_db.Text text ] ->
             let tokens =
               String.split_on_char ' ' text
             in
             List.length tokens = 50000
             && List.for_all
                  (fun t -> t = "common") tokens
         | _ -> false)
     && List.nth rows 1
        = [ Duck_db.Text "common other" ]
     && List.nth rows 2 = [ Duck_db.Text "zebra" ]);
  check "rebuilt shadows consumed, not duck tables"
    (Duck_db.table_columns duck "ft_cl_big_data" = None
     && Duck_db.table_columns duck "ft_big_data" = None
     && List.mem "ft_cl_big_data"
          report.S.ir_shadow_tables);
  (* ---- derivation + export + re-import ---- *)
  let options, sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  Printf.printf "sor tables=%d fts5=%d skipped=%s\n%!"
    sor.S.sor_tables sor.S.sor_fts5_tables
    (String.concat ","
       (List.map fst sor.S.sor_skipped));
  check "derivation fts5 tables exact, schema order"
    (List.map fst options.S.wo_fts5 = expected_fts5
     && sor.S.sor_fts5_tables = 5);
  let wr =
    die
      (S.write_sqlite_file_with_options duck options
         exported)
  in
  Printf.printf "wr tables=%d rows=%d pages=%d fts5=%d\n%!"
    wr.S.wr_tables wr.S.wr_rows wr.S.wr_pages
    wr.S.wr_fts5_tables;
  check "export fts5=5" (wr.S.wr_fts5_tables = 5);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import same tables, nothing skipped"
    (List.sort compare report2.S.ir_imported
     = List.sort compare report.S.ir_imported
     && report2.S.ir_skipped = []);
  check "duck snapshots equal cell for cell"
    (snapshots_equal duck duck2
       (List.map fst report.S.ir_imported));
  let options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives same fts5 set"
    (sor2.S.sor_fts5_tables = 5
     && List.map fst options2.S.wo_fts5 = expected_fts5);
  (* ---- manual specs: the phase-75 refusal case ---- *)
  let manual_duck = Duck_db.open_db () in
  die (Duck_db.create_table manual_duck "docs" [ "a" ]);
  die
    (Duck_db.import_rows manual_duck "docs"
       (List.init 30000 (fun i ->
            [ Duck_db.Text
                ("common uniq" ^ string_of_int (i + 1))
            ])));
  die (Duck_db.create_table manual_duck "docs_none" [ "a" ]);
  die
    (Duck_db.import_rows manual_duck "docs_none"
       (List.init 100000 (fun _ ->
            [ Duck_db.Text "common" ])));
  die (Duck_db.create_table manual_duck "docs_col" [ "a" ]);
  die
    (Duck_db.import_rows manual_duck "docs_col"
       (List.init 30000 (fun i ->
            [ Duck_db.Text
                ("common uniq" ^ string_of_int (i + 1))
            ])));
  die
    (Duck_db.create_table manual_duck "docs_longbig"
       [ "a" ]);
  die
    (Duck_db.import_rows manual_duck "docs_longbig"
       (List.init 2000 (fun _ ->
            [ Duck_db.Text (String.make 5000 'a') ])));
  die (Duck_db.create_table manual_duck "docs_huge" [ "a" ]);
  die
    (Duck_db.import_rows manual_duck "docs_huge"
       [ [ Duck_db.Text
             (String.concat " "
                (List.init 50000 (fun _ -> "common"))) ];
         [ Duck_db.Text "common other" ];
         [ Duck_db.Text "zebra" ] ]);
  let manual_wr =
    die
      (S.write_sqlite_file_with_options manual_duck
         { S.no_write_options with
           wo_fts5 =
             [ ( "docs",
                 { base_spec with wf_prefix = [ 2 ] } );
               ( "docs_none",
                 { base_spec with
                   wf_detail = S.Wfts_detail_none;
                   wf_columnsize = false } );
               ( "docs_col",
                 { base_spec with
                   wf_detail = S.Wfts_detail_column } );
               ("docs_longbig", base_spec);
               ("docs_huge", base_spec) ] }
         manual)
  in
  check "manual split-doclist specs export"
    (manual_wr.S.wr_fts5_tables = 5
     && manual_wr.S.wr_rows = 162003);
  let duck3, report3 = die (S.import_to_duck manual) in
  check "manual export re-imports, nothing skipped"
    (report3.S.ir_skipped = []
     && snapshots_equal manual_duck duck3
          [ "docs"; "docs_none"; "docs_col";
            "docs_longbig"; "docs_huge" ]);
  (* ---- honest bound: one huge term name ---- *)
  check "huge term name leaf refuses named"
    (let d = Duck_db.open_db () in
     die (Duck_db.create_table d "docs" [ "a" ]);
     die
       (Duck_db.import_rows d "docs"
          [ [ Duck_db.Text (String.make 70000 'a') ] ]);
     match
       S.write_sqlite_file_with_options d
         { S.no_write_options with
           wo_fts5 = [ ("docs", base_spec) ] }
         (Filename.concat dir "longterm.db")
     with
     | Error msg -> contains msg "65535-byte leaf bound"
     | Ok _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
