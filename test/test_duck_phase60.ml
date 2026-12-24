(* Phase 60: writer expression indexes (Sqlite_file):
   wi_keys gives key parts directly -- plain columns or
   expressions reusing the CHECK AST/evaluator; the btree
   key is the evaluated value plus the rowid suffix (or
   the WITHOUT ROWID primary-key columns not already
   plain key parts; a bare-column expression counts as
   that column).  wi_order (DESC/COLLATE) and wi_where
   (partial) compose; unique judges evaluated values,
   NULL results never conflict.  Read back here through
   the native reader.  Synthetic data only.  The same
   shapes were verified against Python sqlite3
   (integrity_check, index_xinfo, query plans, unique /
   partial / FK live behaviour) on a file this test
   exports when DUCK60_DIFF_OUT is set; see
   docs/DUCK-DB.md phase 60. *)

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

let scan_index path name =
  let schema = die (S.read_schema path) in
  let e = List.find (fun e -> e.S.se_name = name) schema in
  die
    (S.with_image path (fun img ->
         S.scan_index_btree img e.S.se_rootpage))

let sql_of path name =
  let schema = die (S.read_schema path) in
  (List.find (fun e -> e.S.se_name = name) schema).S.se_sql

let desc = { S.wko_desc = true; wko_collate = S.Wcol_binary }
let nocase = { S.wko_desc = false; wko_collate = S.Wcol_nocase }
let asc = S.asc_binary_key_order

let col c = S.Wc_column c
let int i = S.Wc_int (Int64.of_int i)

let eidx ?(order = []) ?(where = None) name table keys unique =
  { S.wi_name = name; wi_table = table; wi_columns = [];
    wi_unique = unique; wi_where = where; wi_order = order;
    wi_keys = keys }

let tc ?(pk = []) ?(fks = []) () =
  { S.wtc_primary_key = pk; wtc_not_null = [];
    wtc_defaults = []; wtc_checks = [];
    wtc_foreign_keys = fks; wtc_autoincrement = false;
    wtc_primary_key_order = [] }

let fk cols ref_table ref_cols =
  { S.wfk_columns = cols; wfk_ref_table = ref_table;
    wfk_ref_columns = ref_cols;
    wfk_on_delete = S.Wfk_no_action;
    wfk_on_update = S.Wfk_no_action;
    wfk_match = S.Wfk_match_simple;
    wfk_deferrable = S.Wfk_not_deferrable }

let n_big = 20000

let () =
  let dir = temp_dir "duck60" in
  let db = Duck_db.open_db () in
  (* plain + expression mix, lower/length/constant/bare *)
  die (Duck_db.create_table db "t" [ "x"; "y" ]);
  die
    (Duck_db.import_rows db "t"
       [ [ Duck_db.Text "Banana"; Duck_db.Int 2L ];
         [ Duck_db.Text "apple"; Duck_db.Int 1L ];
         [ Duck_db.Text "Cherry"; Duck_db.Int 3L ];
         [ Duck_db.Null; Duck_db.Int 4L ];
         [ Duck_db.Text "APPLE"; Duck_db.Int 5L ] ]);
  (* unique lower: NULL results never conflict *)
  die (Duck_db.create_table db "u" [ "x" ]);
  die
    (Duck_db.import_rows db "u"
       [ [ Duck_db.Text "AbC" ]; [ Duck_db.Text "def" ];
         [ Duck_db.Null ]; [ Duck_db.Null ] ]);
  (* partial unique expression index *)
  die (Duck_db.create_table db "p" [ "flag"; "x" ]);
  die
    (Duck_db.import_rows db "p"
       [ [ Duck_db.Int 1L; Duck_db.Text "A" ];
         [ Duck_db.Int 0L; Duck_db.Text "a" ];
         [ Duck_db.Null; Duck_db.Text "a" ];
         [ Duck_db.Int 1L; Duck_db.Text "B" ] ]);
  (* arithmetic / coalesce with NULLs *)
  die (Duck_db.create_table db "n" [ "a"; "b" ]);
  die
    (Duck_db.import_rows db "n"
       [ [ Duck_db.Int 1L; Duck_db.Int 10L ];
         [ Duck_db.Null; Duck_db.Int 5L ];
         [ Duck_db.Int 3L; Duck_db.Null ];
         [ Duck_db.Int (-2L); Duck_db.Int 1L ] ]);
  (* declared affinity feeds the expression *)
  die (Duck_db.create_table db "m" [ "v" ]);
  die
    (Duck_db.import_rows db "m"
       [ [ Duck_db.Text "007" ]; [ Duck_db.Text "x" ];
         [ Duck_db.Int 1L ] ]);
  (* rowid alias effective value feeds the expression *)
  die (Duck_db.create_table db "al" [ "id"; "x" ]);
  die
    (Duck_db.import_rows db "al"
       [ [ Duck_db.Null; Duck_db.Text "b" ];
         [ Duck_db.Int 10L; Duck_db.Text "a" ];
         [ Duck_db.Null; Duck_db.Text "c" ] ]);
  (* WITHOUT ROWID suffix shapes *)
  die (Duck_db.create_table db "w" [ "a"; "b" ]);
  die
    (Duck_db.import_rows db "w"
       [ [ Duck_db.Int 2L; Duck_db.Text "y" ];
         [ Duck_db.Int 1L; Duck_db.Text "x" ];
         [ Duck_db.Int 1L; Duck_db.Text "a" ];
         [ Duck_db.Int 3L; Duck_db.Text "x" ] ]);
  (* bare-column expression unique index as FK parent *)
  die (Duck_db.create_table db "par" [ "a" ]);
  die
    (Duck_db.import_rows db "par"
       [ [ Duck_db.Text "A" ]; [ Duck_db.Text "B" ] ]);
  die (Duck_db.create_table db "ch" [ "v" ]);
  die
    (Duck_db.import_rows db "ch"
       [ [ Duck_db.Text "A" ]; [ Duck_db.Null ] ]);
  (* big: unique descending expression index *)
  die (Duck_db.create_table db "g" [ "n" ]);
  die
    (Duck_db.import_rows db "g"
       (List.init n_big (fun i -> [ Duck_db.Int (Int64.of_int i) ])));
  let p1 = Filename.concat dir "expr.db" in
  let report =
    die
      (S.write_sqlite_file_with_options db
         { S.no_write_options with
           wo_column_types =
             [ ("m", [ ("v", "INTEGER") ]);
               ("al", [ ("id", "INTEGER") ]) ];
           wo_without_rowid = [ ("w", [ "a"; "b" ]) ];
           wo_constraints =
             [ ("al", tc ~pk:[ "id" ] ());
               ( "ch",
                 tc ~fks:[ fk [ "v" ] "par" [ "a" ] ] () ) ];
           wo_indexes =
             [ eidx "t_lower" "t"
                 [ S.Wik_expr (S.Wc_lower (col "x")) ] false;
               eidx "t_mix" "t"
                 [ S.Wik_expr (S.Wc_add (col "y", int 10));
                   S.Wik_column "x" ]
                 false ~order:[ desc; nocase ];
               eidx "t_len" "t"
                 [ S.Wik_expr (S.Wc_length (col "x"));
                   S.Wik_column "x" ]
                 false;
               eidx "t_const" "t" [ S.Wik_expr (int 1) ] false;
               eidx "t_bare" "t"
                 [ S.Wik_expr (col "x") ] false;
               eidx "u_lower" "u"
                 [ S.Wik_expr (S.Wc_lower (col "x")) ] true;
               eidx "p_lower" "p"
                 [ S.Wik_expr (S.Wc_lower (col "x")) ] true
                 ~where:
                   (Some
                      (S.Wc_compare
                         (S.Wc_eq, col "flag", int 1)));
               eidx "n_expr" "n"
                 [ S.Wik_expr
                     (S.Wc_add
                        ( S.Wc_coalesce [ col "a"; int 0 ],
                          col "b" )) ]
                 false;
               eidx "m_expr" "m"
                 [ S.Wik_expr (S.Wc_add (col "v", int 1)) ]
                 false;
               eidx "al_expr" "al"
                 [ S.Wik_expr (S.Wc_add (col "id", int 1)) ]
                 false;
               eidx "w_expr" "w"
                 [ S.Wik_expr (S.Wc_add (col "a", int 1)) ]
                 false;
               eidx "w_mix" "w"
                 [ S.Wik_column "b";
                   S.Wik_expr (S.Wc_add (col "a", int 1)) ]
                 false;
               eidx "w_bare" "w"
                 [ S.Wik_expr (col "a") ] false;
               eidx "par_bare" "par"
                 [ S.Wik_expr (col "a") ] true;
               eidx "g_expr" "g"
                 [ S.Wik_expr (S.Wc_mul (col "n", int 2)) ]
                 true ~order:[ desc ] ] }
         p1)
  in
  check "report counts expression indexes and parts"
    (report.wr_indexes = 15
     && report.wr_expression_indexes = 15
     && report.wr_expression_parts = 15
     && report.wr_partial_indexes = 1);
  check "lower(x) index order (NULL first, ties by rowid)"
    (scan_index p1 "t_lower"
     = [ [ S.Null; S.Int 4L ];
         [ S.Text "apple"; S.Int 2L ];
         [ S.Text "apple"; S.Int 5L ];
         [ S.Text "banana"; S.Int 1L ];
         [ S.Text "cherry"; S.Int 3L ] ]);
  check "mixed expr DESC + column NOCASE order"
    (scan_index p1 "t_mix"
     = [ [ S.Int 15L; S.Text "APPLE"; S.Int 5L ];
         [ S.Int 14L; S.Null; S.Int 4L ];
         [ S.Int 13L; S.Text "Cherry"; S.Int 3L ];
         [ S.Int 12L; S.Text "Banana"; S.Int 1L ];
         [ S.Int 11L; S.Text "apple"; S.Int 2L ] ]);
  check "length(x) + x index order"
    (scan_index p1 "t_len"
     = [ [ S.Null; S.Null; S.Int 4L ];
         [ S.Int 5L; S.Text "APPLE"; S.Int 5L ];
         [ S.Int 5L; S.Text "apple"; S.Int 2L ];
         [ S.Int 6L; S.Text "Banana"; S.Int 1L ];
         [ S.Int 6L; S.Text "Cherry"; S.Int 3L ] ]);
  check "constant expression index holds every row"
    (scan_index p1 "t_const"
     = List.init 5 (fun i ->
           [ S.Int 1L; S.Int (Int64.of_int (i + 1)) ]));
  check "bare-column expression index order"
    (List.map (function [ _; S.Int r ] -> r | _ -> -1L)
       (scan_index p1 "t_bare")
     = [ 4L; 5L; 1L; 3L; 2L ]);
  check "unique lower(x) with two NULLs"
    (scan_index p1 "u_lower"
     = [ [ S.Null; S.Int 3L ]; [ S.Null; S.Int 4L ];
         [ S.Text "abc"; S.Int 1L ];
         [ S.Text "def"; S.Int 2L ] ]);
  check "partial unique lower(x) holds predicate-true only"
    (scan_index p1 "p_lower"
     = [ [ S.Text "a"; S.Int 1L ];
         [ S.Text "b"; S.Int 4L ] ]);
  check "coalesce arithmetic index values (NULL propagates)"
    (scan_index p1 "n_expr"
     = [ [ S.Null; S.Int 3L ]; [ S.Int (-1L); S.Int 4L ];
         [ S.Int 5L; S.Int 2L ]; [ S.Int 11L; S.Int 1L ] ]);
  check "affinity-converted value feeds expression"
    (scan_index p1 "m_expr"
     = [ [ S.Int 1L; S.Int 2L ]; [ S.Int 2L; S.Int 3L ];
         [ S.Int 8L; S.Int 1L ] ]);
  check "rowid alias effective value feeds expression"
    (scan_index p1 "al_expr"
     = [ [ S.Int 2L; S.Int 1L ]; [ S.Int 11L; S.Int 10L ];
         [ S.Int 12L; S.Int 11L ] ]);
  check "wor expression index suffix is whole PK"
    (scan_index p1 "w_expr"
     = [ [ S.Int 2L; S.Int 1L; S.Text "a" ];
         [ S.Int 2L; S.Int 1L; S.Text "x" ];
         [ S.Int 3L; S.Int 2L; S.Text "y" ];
         [ S.Int 4L; S.Int 3L; S.Text "x" ] ]);
  check "wor mixed index suffix is remaining PK column"
    (scan_index p1 "w_mix"
     = [ [ S.Text "a"; S.Int 2L; S.Int 1L ];
         [ S.Text "x"; S.Int 2L; S.Int 1L ];
         [ S.Text "x"; S.Int 4L; S.Int 3L ];
         [ S.Text "y"; S.Int 3L; S.Int 2L ] ]);
  check "wor bare-column expression suffix drops that column"
    (scan_index p1 "w_bare"
     = [ [ S.Int 1L; S.Text "a" ];
         [ S.Int 1L; S.Text "x" ];
         [ S.Int 2L; S.Text "y" ];
         [ S.Int 3L; S.Text "x" ] ]);
  check "expression index rendering"
    (sql_of p1 "t_lower"
     = Some
         "CREATE INDEX \"t_lower\" ON \"t\" \
          ((lower(\"x\")))"
     && sql_of p1 "t_mix"
        = Some
            "CREATE INDEX \"t_mix\" ON \"t\" \
             (((\"y\" + 10)) DESC, \"x\" COLLATE NOCASE)"
     && sql_of p1 "p_lower"
        = Some
            "CREATE UNIQUE INDEX \"p_lower\" ON \"p\" \
             ((lower(\"x\"))) WHERE (\"flag\" = 1)"
     && sql_of p1 "t_bare"
        = Some "CREATE INDEX \"t_bare\" ON \"t\" ((\"x\"))");
  let big = scan_index p1 "g_expr" in
  check "20000-row unique descending expression index"
    (List.length big = n_big
     && List.hd big
        = [ S.Int (Int64.of_int (2 * (n_big - 1)));
            S.Int (Int64.of_int n_big) ]
     && List.nth big (n_big - 1) = [ S.Int 0L; S.Int 1L ]);
  (* export a copy for the Python sqlite3 differential *)
  (match Sys.getenv_opt "DUCK60_DIFF_OUT" with
   | None -> ()
   | Some out ->
       let ic = open_in_bin p1 in
       let data = really_input_string ic (in_channel_length ic) in
       close_in ic;
       let oc = open_out_bin out in
       output_string oc data;
       close_out oc);
  (* ---- refusals: no residual file ---- *)
  let refuse name options =
    let path = Filename.concat dir (name ^ ".db") in
    let ok =
      match S.write_sqlite_file_with_options db options path with
      | Error _ -> not (Sys.file_exists path)
      | Ok _ -> false
    in
    check ("refuse " ^ name) ok
  in
  let one ix = { S.no_write_options with wo_indexes = [ ix ] } in
  refuse "both-columns-and-keys"
    (one
       { (eidx "r1" "t" [ S.Wik_expr (col "x") ] false) with
         wi_columns = [ "x" ] });
  refuse "no-key-parts" (one (eidx "r2" "t" [] false));
  refuse "unknown-plain-column"
    (one (eidx "r3" "t" [ S.Wik_column "zz" ] false));
  refuse "unknown-expression-column"
    (one
       (eidx "r4" "t"
          [ S.Wik_expr (S.Wc_lower (col "zz")) ] false));
  refuse "rowid-not-a-column"
    (one
       (eidx "r5" "t"
          [ S.Wik_expr (S.Wc_add (col "rowid", int 1)) ]
          false));
  refuse "empty-coalesce"
    (one
       (eidx "r6" "t" [ S.Wik_expr (S.Wc_coalesce []) ] false));
  refuse "reserved-phrase-literal"
    (one
       (eidx "r7" "t"
          [ S.Wik_expr (S.Wc_text "without rowid") ] false));
  refuse "order-length-mismatch"
    (one
       (eidx "r8" "t" [ S.Wik_expr (col "x") ] false
          ~order:[ asc; desc ]));
  refuse "unique-lower-duplicate"
    (one
       (eidx "r9" "t"
          [ S.Wik_expr (S.Wc_lower (col "x")) ] true));
  refuse "nonfinite-real-literal"
    (one
       (eidx "r10" "t"
          [ S.Wik_expr (S.Wc_real Float.infinity) ] false));
  (* partial unique duplicate among included rows *)
  let db2 = Duck_db.open_db () in
  die (Duck_db.create_table db2 "q" [ "flag"; "x" ]);
  die
    (Duck_db.import_rows db2 "q"
       [ [ Duck_db.Int 1L; Duck_db.Text "A" ];
         [ Duck_db.Int 1L; Duck_db.Text "a" ] ]);
  let path = Filename.concat dir "partial-dup.db" in
  check "refuse partial-unique-included-duplicate"
    (match
       S.write_sqlite_file_with_options db2
         { S.no_write_options with
           wo_indexes =
             [ eidx "q_lower" "q"
                 [ S.Wik_expr (S.Wc_lower (col "x")) ] true
                 ~where:
                   (Some
                      (S.Wc_compare
                         (S.Wc_eq, col "flag", int 1))) ] }
         path
     with
     | Error _ -> not (Sys.file_exists path)
     | Ok _ -> false);
  (* evaluation error: abs of the minimum integer *)
  let db3 = Duck_db.open_db () in
  die (Duck_db.create_table db3 "mm" [ "v" ]);
  die
    (Duck_db.import_rows db3 "mm"
       [ [ Duck_db.Int Int64.min_int ] ]);
  let path = Filename.concat dir "abs-min.db" in
  check "refuse abs-min-int-evaluation-error"
    (match
       S.write_sqlite_file_with_options db3
         { S.no_write_options with
           wo_indexes =
             [ eidx "mm_abs" "mm"
                 [ S.Wik_expr (S.Wc_abs (col "v")) ] false ] }
         path
     with
     | Error _ -> not (Sys.file_exists path)
     | Ok _ -> false);
  (* expression unique index is not an FK parent *)
  let path = Filename.concat dir "fk-expr-parent.db" in
  check "refuse fk-parent-expression-unique"
    (match
       S.write_sqlite_file_with_options db
         { S.no_write_options with
           wo_constraints =
             [ ("ch", tc ~fks:[ fk [ "v" ] "par" [ "a" ] ] ()) ];
           wo_indexes =
             [ eidx "par_lower" "par"
                 [ S.Wik_expr (S.Wc_lower (col "a")) ] true ] }
         path
     with
     | Error _ -> not (Sys.file_exists path)
     | Ok _ -> false);
  Printf.printf "phase60: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
