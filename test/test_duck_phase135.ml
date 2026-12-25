(* Phase 135: duplicate forced-key dual documents
   for external-content FTS5.  Phase 80 mirrored the
   content_rowid coercion but left duplicate coerced
   keys as a named bound: duck MATCH and the export
   writer refused them and derivation skipped the
   spec, while sqlite keeps both index documents
   under one rowid.  Probes of sqlite 3.45.1
   (synthetic, docs phase 135) pin the semantics:
   per term, the last document (content scan order)
   containing the term wins its position list whole
   (all columns), terms only in earlier documents
   stay; averages count every document, _docsize
   is last-document-wins, df counts the rowid once,
   bm25 document length is the _docsize length.
   A prefix leaf unions the positions of its terms
   (same position collapses), unless a configured
   prefix index of length >= the query prefix
   applies, in which case the prefix terms' own
   last-wins postings union.  When bm25 needs the
   content row (detail=column/none tf, or
   columnsize=0 length) sqlite looks it up by
   content_rowid equality under the column affinity:
   the first matching content row supplies tf/length
   (a term only in the other document scores 0),
   and no matching row is "database disk image is
   malformed" -- for a lone coerced key too.
   Synthetic data only; exported files are left in
   the temp dir (paths printed) for the Python
   sqlite3 differential in docs/DUCK-DB.md phase
   135.  Never touches a real opencode.db. *)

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

let t s = Duck_db.Text s

let spec_of src =
  { S.wf_columns = [ ("body", false); ("title", false) ];
    wf_tokenizer = S.Wfts_unicode61 1;
    wf_porter = false;
    wf_prefix = [];
    wf_detail = S.Wfts_detail_full;
    wf_columnsize = true;
    wf_content = S.Wfts_external (src, Some "id");
    wf_pretokenized = false;
    wf_averages = None }

let types_of src =
  [ (src, [ ("id", "TEXT"); ("body", "TEXT");
            ("title", "TEXT") ]) ]

let add_src duck name rows =
  die (Duck_db.create_table duck name
         [ "id"; "body"; "title" ]);
  die
    (Duck_db.import_rows duck name
       (List.map
          (fun (id, body, title) -> [ t id; t body; t title ])
          rows));
  die (Duck_db.create_table duck ("ft_" ^ name)
         [ "body"; "title" ])

let hits duck src spec query =
  S.fts_match_query duck ("ft_" ^ src) spec
    ~column_types:(types_of src) query

let approx a b = Float.abs (a -. b) < 1e-12

let hits_eq duck src spec query expected =
  match hits duck src spec query with
  | Ok hs ->
      List.length hs = List.length expected
      && List.for_all2
           (fun h (rowid, bm25) ->
             h.S.fm_rowid = rowid
             && approx h.S.fm_bm25 bm25)
           hs expected
  | Error _ -> false

let rowids_eq duck src spec query expected =
  match hits duck src spec query with
  | Ok hs ->
      List.map (fun h -> h.S.fm_rowid) hs = expected
  | Error _ -> false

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

let scan_named path name =
  let tables = die (S.read_tables path) in
  match
    List.find_opt (fun ti -> ti.S.ti_name = name) tables
  with
  | Some ti -> die (S.scan_table path ti)
  | None -> failwith ("no table " ^ name)

let () =
  let dir = temp_dir "duck135" in
  let duck = Duck_db.open_db () in
  add_src duck "src"
    [ ("7", "alpha zzz", "red");
      ("7x", "zzz beta", "blue");
      ("8", "alpha beta gamma", "red green");
      ("9", "other words here", "plain") ];
  let spec = spec_of "src" in
  check "dup MATCH alpha exact bm25"
    (hits_eq duck "src" spec "alpha"
       [ (7L, -1.089108910891089e-06);
         (8L, -8.8e-07) ]);
  check "dup MATCH beta exact bm25"
    (hits_eq duck "src" spec "beta"
       [ (7L, -1.089108910891089e-06);
         (8L, -8.8e-07) ]);
  check "dup phrase across pair, last term wins"
    (hits_eq duck "src" spec "\"alpha beta\""
       [ (7L, -1.089108910891089e-06);
         (8L, -8.8e-07) ]
     && rowids_eq duck "src" spec "\"alpha zzz\"" []
     && rowids_eq duck "src" spec "\"zzz beta\"" [ 7L ]);
  check "dup AND across pair and NOT"
    (rowids_eq duck "src" spec "red AND blue" [ 7L ]
     && rowids_eq duck "src" spec "title:blue" [ 7L ]
     && rowids_eq duck "src" spec "alpha NOT beta" []
     && rowids_eq duck "src" spec "NEAR(alpha beta)"
          [ 7L; 8L ]);
  (* term in both documents: last position list and
     tf win whole; averages count both, docsize last *)
  add_src duck "src2"
    [ ("7", "common common a", "x");
      ("7x", "common b c d e", "y y");
      ("8", "common f", "z");
      ("9", "other words here", "w") ];
  check "dup common tf last wins exact"
    (hits_eq duck "src2" (spec_of "src2") "common"
       [ (8L, -1.1578947368421053e-06);
         (7L, -8.148148148148149e-07) ]
     && rowids_eq duck "src2" (spec_of "src2")
          "\"common a\"" []
     && rowids_eq duck "src2" (spec_of "src2")
          "\"common b\"" [ 7L ]);
  (* prefix leaf: position union without a prefix
     index, prefix-term postings with one *)
  add_src duck "src3"
    [ ("7", "apple apple x", "");
      ("7x", "apricot y", "");
      ("8", "apple", "");
      ("9", "other words", "") ];
  check "dup prefix union without index"
    (hits_eq duck "src3" (spec_of "src3") "ap*"
       [ (7L, -1.375e-06);
         (8L, -1.2571428571428573e-06) ]);
  check "dup prefix index postings last wins"
    (let spec3 =
       { (spec_of "src3") with wf_prefix = [ 2 ] }
     in
     hits_eq duck "src3" spec3 "ap*"
       [ (8L, -1.2571428571428573e-06);
         (7L, -1e-06) ]
     && hits_eq duck "src3" spec3 "a*"
          [ (8L, -1.2571428571428573e-06);
            (7L, -1e-06) ]
     && hits_eq duck "src3" spec3 "app*"
          [ (7L, -1.375e-06);
            (8L, -1.2571428571428573e-06) ]);
  (* detail=column: tf from the content lookup row *)
  check "dup detail column tf from lookup row"
    (let spec_dc =
       { spec with wf_detail = S.Wfts_detail_column }
     in
     hits_eq duck "src" spec_dc "alpha"
       [ (7L, -1.089108910891089e-06);
         (8L, -8.8e-07) ]
     && hits_eq duck "src" spec_dc "beta"
          [ (8L, -8.8e-07); (7L, -0.0) ]
     && hits_eq duck "src" spec_dc "blue"
          [ (7L, -0.0) ]);
  (* no lookup row: bm25 content read is malformed,
     detail=full columnsize=1 needs no content *)
  add_src duck "src4"
    [ ("7x", "alpha zzz", "red");
      ("7y", "zzz beta", "blue");
      ("8", "alpha beta", "red") ];
  check "dup lookup-none detail column malformed"
    (match
       hits duck "src4"
         { (spec_of "src4") with
           wf_detail = S.Wfts_detail_column }
         "alpha"
     with
     | Error msg ->
         contains msg "database disk image is malformed"
     | Ok _ -> false);
  check "dup lookup-none full detail fine"
    (rowids_eq duck "src4" (spec_of "src4") "alpha"
       [ 7L; 8L ]);
  check "dup lookup-none columnsize0 malformed"
    (match
       hits duck "src4"
         { (spec_of "src4") with wf_columnsize = false }
         "alpha"
     with
     | Error msg ->
         contains msg "database disk image is malformed"
     | Ok _ -> false);
  (* lone coerced key, same content-read rule *)
  add_src duck "src5"
    [ ("7x", "alpha", "red"); ("8", "beta", "blue") ];
  check "lone coerced detail column malformed"
    (match
       hits duck "src5"
         { (spec_of "src5") with
           wf_detail = S.Wfts_detail_column }
         "alpha"
     with
     | Error msg ->
         contains msg "database disk image is malformed"
     | Ok _ -> false);
  (* columnsize=0 length from the lookup row *)
  add_src duck "src6"
    [ ("7", "alpha", "");
      ("7x", "beta b c d e f g h", "");
      ("8", "alpha beta", "");
      ("9", "other words here", "") ];
  check "dup columnsize0 length from lookup row"
    (hits_eq duck "src6"
       { (spec_of "src6") with wf_columnsize = false }
       "alpha"
       [ (7L, -1.4128440366972478e-06);
         (8L, -1.2125984251968504e-06) ]);
  (* empty last document: docsize length 0 *)
  add_src duck "src7"
    [ ("7", "alpha beta", "red"); ("7x", "", "");
      ("8", "alpha", "") ];
  check "dup empty last doc exact"
    (hits_eq duck "src7" (spec_of "src7") "alpha"
       [ (7L, -1.6923076923076922e-06);
         (8L, -1.1139240506329113e-06) ]
     && rowids_eq duck "src7" (spec_of "src7")
          "\"alpha beta\"" [ 7L ]);
  (* triple duplicate *)
  add_src duck "src8"
    [ ("7", "alpha one", "red");
      ("7x", "beta two", "green");
      ("7y", "alpha three", "blue");
      ("8", "alpha beta", "") ];
  check "triple dup terms all stay"
    (rowids_eq duck "src8" (spec_of "src8") "one" [ 7L ]
     && rowids_eq duck "src8" (spec_of "src8") "two"
          [ 7L ]
     && rowids_eq duck "src8" (spec_of "src8")
          "\"alpha one\"" [ 7L ]
     && rowids_eq duck "src8" (spec_of "src8")
          "\"alpha three\"" [ 7L ]);
  (* export: full/detail/none/cs0/prefix over dup src *)
  let exported = Filename.concat dir "exported.db" in
  let export_result =
    S.write_sqlite_file_with_options duck
      { S.no_write_options with
        wo_column_types =
          types_of "src" @ types_of "src2"
          @ types_of "src3" @ types_of "src4";
        wo_fts5 =
          [ ("ft_src", spec);
            ( "ft_src2",
              { (spec_of "src2") with
                wf_detail = S.Wfts_detail_column } );
            ( "ft_src3",
              { (spec_of "src3") with wf_prefix = [ 2 ] } );
            ( "ft_src4",
              { (spec_of "src4") with
                wf_detail = S.Wfts_detail_none;
                wf_columnsize = false } ) ] }
      exported
  in
  Printf.printf "EXPORTED %s\n%!" exported;
  check "dup export succeeds four tables"
    (match export_result with
     | Ok wr -> wr.S.wr_fts5_tables = 4
     | Error _ -> false);
  check "dup export docsize last, averages count both"
    (match export_result with
     | Error _ -> false
     | Ok _ ->
         let docsize = scan_named exported "ft_src_docsize" in
         let data = scan_named exported "ft_src_data" in
         List.map fst docsize = [ 7L; 8L; 9L ]
         && (match List.assoc_opt 7L docsize with
             | Some [ _; S.Blob sz ] -> sz = "\002\001"
             | _ -> false)
         && (match List.assoc_opt 1L data with
             | Some [ _; S.Blob av ] -> av = "\004\010\005"
             | _ -> false));
  check "dup export re-imports, snapshots equal"
    (match export_result with
     | Error _ -> false
     | Ok _ ->
         let duck2, report = die (S.import_to_duck exported) in
         report.S.ir_skipped = []
         && List.for_all
              (fun name ->
                Duck_db.select_all duck name
                = Duck_db.select_all duck2 name)
              [ "src"; "src2"; "src3"; "src4" ]
         && die (Duck_db.select_all duck2 "ft_src")
            = [ [ t "alpha zzz"; t "red" ];
                [ t "zzz beta"; t "blue" ];
                [ t "alpha beta gamma"; t "red green" ];
                [ t "other words here"; t "plain" ] ]);
  check "dup export derivation keeps spec"
    (match export_result with
     | Error _ -> false
     | Ok _ ->
         let options, sor =
           die (S.write_options_of_sqlite_file exported)
         in
         List.mem_assoc "ft_src" options.S.wo_fts5
         && not
              (List.exists
                 (fun (name, _) -> name = "ft_src")
                 sor.S.sor_skipped));
  (* sqlite fixture: import keeps rows, derivation
     derives, derived export round-trips *)
  let fixture = Filename.concat dir "fixture.db" in
  let db = open_sqlite fixture in
  exec_ok db
    "CREATE TABLE ct(id TEXT, body TEXT, title TEXT);\
     INSERT INTO ct VALUES \
     ('7','alpha zzz','red'),('7x','zzz beta','blue'),\
     ('8','alpha beta gamma','red green'),\
     ('9','other words here','plain');\
     CREATE VIRTUAL TABLE ft USING \
     fts5(body,title,content='ct',content_rowid='id');\
     INSERT INTO ft(ft) VALUES('rebuild');\
     CREATE VIRTUAL TABLE ft_dc USING \
     fts5(body,title,content='ct',content_rowid='id',\
     detail='column');\
     INSERT INTO ft_dc(ft_dc) VALUES('rebuild')";
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\n%!" fixture;
  let fduck, freport = die (S.import_to_duck fixture) in
  check "dup fixture import keeps logical rows"
    (freport.S.ir_skipped = []
     && die (Duck_db.select_all fduck "ft")
        = [ [ t "alpha zzz"; t "red" ];
            [ t "zzz beta"; t "blue" ];
            [ t "alpha beta gamma"; t "red green" ];
            [ t "other words here"; t "plain" ] ]);
  let foptions, fsor =
    die (S.write_options_of_sqlite_file fixture)
  in
  check "dup fixture derivation derives both specs"
    (List.mem_assoc "ft" foptions.S.wo_fts5
     && List.mem_assoc "ft_dc" foptions.S.wo_fts5
     && not
          (List.exists
             (fun (name, reason) ->
               (name = "ft" || name = "ft_dc")
               && contains reason "duplicate")
             fsor.S.sor_skipped));
  let reexported = Filename.concat dir "reexported.db" in
  Printf.printf "REEXPORTED %s\n%!" reexported;
  check "dup derived export and re-import"
    (match
       S.write_sqlite_file_with_options fduck foptions
         reexported
     with
     | Error _ -> false
     | Ok _ ->
         let duck3, report3 =
           die (S.import_to_duck reexported)
         in
         report3.S.ir_skipped = []
         && Duck_db.select_all fduck "ct"
            = Duck_db.select_all duck3 "ct"
         && Duck_db.select_all fduck "ft"
            = Duck_db.select_all duck3 "ft");
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
