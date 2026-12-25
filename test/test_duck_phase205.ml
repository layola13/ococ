(* Phase 205: FTS5 initial-token [^term] /
   [^"phrase"] query shape plus [snippet] /
   [highlight] auxiliary functions, over the
   phase-203/204 multi-column index.  Before this
   phase [^alpha] tokenized as the plain term
   alpha (the caret was a separator), so hit set,
   order and bm25 differed from sqlite FTS5, and
   no snippet/highlight surface existed at all.

   Semantics follow FTS5 (probed against sqlite
   3.45.1 before implementing): an initial-token
   leaf matches only occurrences starting at
   position 0 of an indexed column -- hit set,
   weighted tf and the leaf's document frequency
   alike (a document where alpha occurs only
   mid-column does not count in df, and repeated
   alpha later in the column does not raise tf).
   The caret may precede a term, a prefix, a
   phrase or a prefix phrase, with optional
   whitespace ([^ alpha]); it composes with column
   filters ([title: ^alpha], [{title body}:
   ^alpha]), implicit AND, AND/OR/NOT and
   parentheses.  A caret before an operator, a
   parenthesis, a column filter or another caret,
   a trailing caret, and a caret inside NEAR are
   syntax errors, as in FTS5.

   [highlight] marks every occurrence of every
   leaf under a matching subexpression (the right
   side of NOT never marks; a non-matching OR
   branch does not mark leaves that happen to be
   present; a NEAR leaf marks only occurrences
   participating in a matching combination; a
   phrase marks its whole span as one mark,
   overlapping marks merge).  Column index is the
   indexed-column index (the bm25 weight order);
   an out-of-range column (including -1) yields
   the empty string, as in FTS5.

   [snippet] returns a window of at most [tokens]
   tokens (clamped to 1..64 as in FTS5) from one
   indexed column, marks as in [highlight], with
   the ellipsis string where the window truncates
   the column; a negative column picks the column
   whose best window covers the most distinct
   query leaves, a column index past the last
   indexed column is a [column index out of
   range] error, and a column with no marked
   occurrence snippets from its first token.
   Window choice follows the FTS5 shape probed
   here: candidate windows start at the column
   start, at a marked occurrence, or centered on
   one; the winner covers the most distinct
   leaves, preferring a truncating column-start
   window whose first mark is not its first
   token, then the column with more marked
   instances, then the earliest column/start.

   The daemon [fts_snippet] / [fts_highlight] ops
   and the embedded twin share the implementation
   in Duck_fts; thin-client helpers
   [Duck_client.fts_snippet] / [fts_highlight]
   ride the same ops.  Hits come back in bm25
   order with their sqlite-signed score, like
   [fts_bm25].  Postings already carry per-column
   positions (phase 203), so the sidecar format
   is unchanged (DUCKFTS3).

   Differential fixture (test-side generation
   only, python3 sqlite3 3.45.1, no sqlite in
   product code): FTS5 [tokenize='unicode61
   remove_diacritics 2'] over title/body/extra
   plus an UNINDEXED note column; hit set, order
   and bm25 score pinned at 1e-6 relative
   tolerance, snippet/highlight text pinned
   exactly.  CJK checks are duck expectations
   (the phase-202 bigram tokenizer has no sqlite
   counterpart).  Synthetic data only. *)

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

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck205-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let must = function
  | Ok () -> ()
  | Error e -> failwith e.Duck_db.message

let approx a b = abs_float (a -. b) <= 1e-6 +. (1e-6 *. abs_float b)

let hits_match got expected =
  List.length got = List.length expected
  && List.for_all2
       (fun (id, score) (eid, escore) ->
         id = eid && approx score escore)
       got expected

let id_scores hits =
  List.map
    (fun (score, cells) ->
      ( (match cells with
         | Duck_db.Text id :: _ -> id
         | _ -> "?"),
        score ))
    hits

let id_texts hits =
  List.map
    (fun (_, cells, text) ->
      ( (match cells with
         | Duck_db.Text id :: _ -> id
         | _ -> "?"),
        text ))
    hits

let search_ids db_path db index query =
  match Duck_fts.search_embedded ~db_path db index query 1000 with
  | Ok (_, hits) -> List.map fst (id_scores hits)
  | Error _ -> [ "<err>" ]

(* ---- differential corpus: title/body/extra
   indexed, note present but not indexed ---- *)

let docs =
  [ ("m01", "alpha alpha",
     "beta gamma delta epsilon zeta eta theta", "alpha", "n01");
    ("m02", "beta", "alpha alpha alpha", "delta", "n02");
    ("m03", "gamma delta", "epsilon zeta", "alpha alpha", "n03");
    ("m04", "alpha", "gamma", "beta", "n04");
    ("m05", "delta", "alpha beta gamma delta epsilon zeta eta",
     "gamma", "n05");
    ("m06", "epsilon", "delta zeta eta theta", "alpha", "n06");
    ("m07", "search ranking", "engine signals ranking alpha beta",
     "xray", "n07");
    ("m08", "engine", "search search ranking", "yankee", "n08");
    ("m09", "alpha beta", "gamma alpha", "zulu", "n09");
    ("m10", "beta alpha", "alpha", "whisky", "n10") ]

let fixture =
  [
    ("^alpha", [], [("m04", -1.26246472248e-06); ("m01", -1.16543638732e-06); ("m10", -1.16392020815e-06); ("m02", -1.0796460177e-06); ("m09", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06); ("m05", -8.37180286962e-07)]);
    ("^beta", [], [("m04", -0.464239562491); ("m10", -0.428002302626); ("m02", -0.397012594472); ("m01", -0.29148650616)]);
    ("^gamma", [], [("m04", -0.464239562491); ("m09", -0.397012594472); ("m03", -0.370207543082); ("m05", -0.307851936948)]);
    ("^alp*", [], [("m04", -1.26246472248e-06); ("m01", -1.16543638732e-06); ("m10", -1.16392020815e-06); ("m02", -1.0796460177e-06); ("m09", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06); ("m05", -8.37180286962e-07)]);
    ("^\"alpha beta\"", [], [("m09", -1.32124427131); ("m05", -1.02452066702)]);
    ("^\"alpha\"", [], [("m04", -1.26246472248e-06); ("m01", -1.16543638732e-06); ("m10", -1.16392020815e-06); ("m02", -1.0796460177e-06); ("m09", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06); ("m05", -8.37180286962e-07)]);
    ("^ alpha", [], [("m04", -1.26246472248e-06); ("m01", -1.16543638732e-06); ("m10", -1.16392020815e-06); ("m02", -1.0796460177e-06); ("m09", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06); ("m05", -8.37180286962e-07)]);
    ("title: ^alpha", [], [("m04", -0.962174929301); ("m09", -0.822841472121); ("m01", -0.604129917216)]);
    ("title:^alpha", [], [("m04", -0.962174929301); ("m09", -0.822841472121); ("m01", -0.604129917216)]);
    ("body: ^alpha", [], [("m10", -0.88707020802); ("m02", -0.822841472121); ("m05", -0.638048627478)]);
    ("extra: ^alpha", [], [("m03", -0.767285783831); ("m06", -0.767285783831); ("m01", -0.604129917216)]);
    ("{title body}: ^alpha", [], [("m04", -1.26246472248e-06); ("m10", -1.16392020815e-06); ("m02", -1.0796460177e-06); ("m09", -1.0796460177e-06); ("m05", -8.37180286962e-07); ("m01", -7.92675723568e-07)]);
    ("{title extra}: ^alpha", [], [("m04", -1.26246472248e-06); ("m01", -1.16543638732e-06); ("m09", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06)]);
    ("note: ^alpha", [], []);
    ("^alpha beta", [], [("m04", -2.52492944497e-06); ("m10", -2.32784041631e-06); ("m02", -2.1592920354e-06); ("m09", -2.1592920354e-06); ("m01", -1.95811211089e-06); ("m05", -1.67436057392e-06)]);
    ("beta ^alpha", [], [("m04", -2.52492944497e-06); ("m10", -2.32784041631e-06); ("m02", -2.1592920354e-06); ("m09", -2.1592920354e-06); ("m01", -1.95811211089e-06); ("m05", -1.67436057392e-06)]);
    ("^alpha OR ^beta", [], [("m04", -0.464240824956); ("m10", -0.428003466547); ("m02", -0.397013674118); ("m01", -0.291487671596); ("m09", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06); ("m05", -8.37180286962e-07)]);
    ("alpha NOT ^beta", [], [("m09", -1.44846195359e-06); ("m03", -1.38136901698e-06); ("m06", -1.00675168792e-06); ("m07", -8.86979510905e-07); ("m05", -8.37180286962e-07)]);
    ("^alpha NOT beta", [], [("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06)]);
    ("(^alpha)", [], [("m04", -1.26246472248e-06); ("m01", -1.16543638732e-06); ("m10", -1.16392020815e-06); ("m02", -1.0796460177e-06); ("m09", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06); ("m05", -8.37180286962e-07)]);
    ("title: (^alpha OR beta)", [], [("m09", -1.64568294424); ("m04", -0.962174929301); ("m10", -0.88707020802); ("m02", -0.822841472121); ("m01", -0.604129917216)]);
    ("^\"alpha bet\"*", [], [("m09", -1.32124427131); ("m05", -1.02452066702)]);
    ("^search", [], [("m08", -1.32124427131); ("m07", -1.0854637338)]);
    ("^ranking", [], []);
    ("^alpha gamma", [], [("m04", -2.52492944497e-06); ("m09", -2.1592920354e-06); ("m05", -2.05001354498e-06); ("m03", -2.01350337584e-06); ("m01", -1.95811211089e-06)]);
    ("^delta OR ^epsilon", [], [("m06", -1.99932376525); ("m03", -1.23203798142); ("m02", -0.822841472121); ("m05", -0.638048627478)]);
    ("title: ^beta OR body: ^gamma", [], [("m04", -1.54497331066); ("m10", -1.42437695511); ("m02", -1.32124427131); ("m09", -1.32124427131)]);
    ("^alpha", [10.0; 1.0; 1.0], [("m04", -2.04791698459e-06); ("m09", -1.99316797861e-06); ("m01", -1.89426408315e-06); ("m10", -1.16392020815e-06); ("m02", -1.0796460177e-06); ("m03", -1.00675168792e-06); ("m06", -1.00675168792e-06); ("m05", -8.37180286962e-07)]);
    ("title: ^alpha", [10.0; 1.0; 1.0], [("m04", -1.56079955722); ("m09", -1.51907314696); ("m01", -1.42390637595)]);
    ("{title body}: ^alpha", [1.0; 10.0; 1.0], [("m10", -2.02017160921e-06); ("m02", -1.99316797861e-06); ("m05", -1.8920062033e-06); ("m04", -1.26246472248e-06); ("m09", -1.0796460177e-06); ("m01", -7.92675723568e-07)]);
    ("^beta", [1.0; 1.0; 10.0], [("m04", -0.753069822872); ("m10", -0.428002302626); ("m02", -0.397012594472); ("m01", -0.29148650616)]);
  ]
let snippet_fixture =
  [
    ("alpha", -1, 5, [("m02", "[alpha] [alpha] [alpha]"); ("m10", "beta [alpha]"); ("m09", "[alpha] beta"); ("m01", "[alpha] [alpha]"); ("m03", "[alpha] [alpha]"); ("m04", "[alpha]"); ("m06", "[alpha]"); ("m07", "engine signals ranking [alpha] beta"); ("m05", "[alpha] beta gamma delta epsilon...")]);
    ("alpha", 0, 5, [("m02", "beta"); ("m10", "beta [alpha]"); ("m09", "[alpha] beta"); ("m01", "[alpha] [alpha]"); ("m03", "gamma delta"); ("m04", "[alpha]"); ("m06", "epsilon"); ("m07", "search ranking"); ("m05", "delta")]);
    ("alpha", 1, 5, [("m02", "[alpha] [alpha] [alpha]"); ("m10", "[alpha]"); ("m09", "gamma [alpha]"); ("m01", "beta gamma delta epsilon zeta..."); ("m03", "epsilon zeta"); ("m04", "gamma"); ("m06", "delta zeta eta theta"); ("m07", "engine signals ranking [alpha] beta"); ("m05", "[alpha] beta gamma delta epsilon...")]);
    ("alpha", 2, 5, [("m02", "delta"); ("m10", "whisky"); ("m09", "zulu"); ("m01", "[alpha]"); ("m03", "[alpha] [alpha]"); ("m04", "beta"); ("m06", "[alpha]"); ("m07", "xray"); ("m05", "gamma")]);
    ("alpha", -1, 1, [("m02", "[alpha]..."); ("m10", "...[alpha]"); ("m09", "[alpha]..."); ("m01", "[alpha]..."); ("m03", "[alpha]..."); ("m04", "[alpha]"); ("m06", "[alpha]"); ("m07", "...[alpha]..."); ("m05", "[alpha]...")]);
    ("alpha", -1, 3, [("m02", "[alpha] [alpha] [alpha]"); ("m10", "beta [alpha]"); ("m09", "[alpha] beta"); ("m01", "[alpha] [alpha]"); ("m03", "[alpha] [alpha]"); ("m04", "[alpha]"); ("m06", "[alpha]"); ("m07", "...ranking [alpha] beta"); ("m05", "[alpha] beta gamma...")]);
    ("alpha beta", -1, 5, [("m02", "[alpha] [alpha] [alpha]"); ("m10", "[beta] [alpha]"); ("m09", "[alpha] [beta]"); ("m04", "[alpha]"); ("m01", "[alpha] [alpha]"); ("m07", "engine signals ranking [alpha] [beta]"); ("m05", "[alpha] [beta] gamma delta epsilon...")]);
    ("title: alpha", 1, 5, [("m04", "gamma"); ("m01", "beta gamma delta epsilon zeta..."); ("m10", "alpha"); ("m09", "gamma alpha")]);
    ("title: alpha", -1, 5, [("m04", "[alpha]"); ("m01", "[alpha] [alpha]"); ("m10", "beta [alpha]"); ("m09", "[alpha] beta")]);
    ("^alpha", -1, 5, [("m04", "[alpha]"); ("m01", "[alpha] alpha"); ("m10", "[alpha]"); ("m02", "[alpha] alpha alpha"); ("m09", "[alpha] beta"); ("m03", "[alpha] alpha"); ("m06", "[alpha]"); ("m05", "[alpha] beta gamma delta epsilon...")]);
    ("^alpha", 0, 5, [("m04", "[alpha]"); ("m01", "[alpha] alpha"); ("m10", "beta alpha"); ("m02", "beta"); ("m09", "[alpha] beta"); ("m03", "gamma delta"); ("m06", "epsilon"); ("m05", "delta")]);
    ("^alpha", 1, 5, [("m04", "gamma"); ("m01", "beta gamma delta epsilon zeta..."); ("m10", "[alpha]"); ("m02", "[alpha] alpha alpha"); ("m09", "gamma alpha"); ("m03", "epsilon zeta"); ("m06", "delta zeta eta theta"); ("m05", "[alpha] beta gamma delta epsilon...")]);
    ("\"alpha beta\"", -1, 5, [("m09", "[alpha beta]"); ("m07", "engine signals ranking [alpha beta]"); ("m05", "[alpha beta] gamma delta epsilon...")]);
    ("NEAR(alpha beta, 0)", -1, 5, [("m10", "[beta] [alpha]"); ("m09", "[alpha] [beta]"); ("m07", "engine signals ranking [alpha] [beta]"); ("m05", "[alpha] [beta] gamma delta epsilon...")]);
    ("alpha OR gamma", -1, 5, [("m09", "[gamma] [alpha]"); ("m04", "[alpha]"); ("m03", "[alpha] [alpha]"); ("m01", "beta [gamma] delta epsilon zeta..."); ("m05", "[alpha] beta [gamma] delta epsilon..."); ("m02", "[alpha] [alpha] [alpha]"); ("m10", "beta [alpha]"); ("m06", "[alpha]"); ("m07", "engine signals ranking [alpha] beta")]);
    ("alp*", 1, 3, [("m02", "[alpha] [alpha] [alpha]"); ("m10", "[alpha]"); ("m09", "gamma [alpha]"); ("m01", "beta gamma delta..."); ("m03", "epsilon zeta"); ("m04", "gamma"); ("m06", "delta zeta eta..."); ("m07", "...ranking [alpha] beta"); ("m05", "[alpha] beta gamma...")]);
    ("alpha NOT beta", -1, 5, [("m03", "[alpha] [alpha]"); ("m06", "[alpha]")]);
    ("body: alpha", 0, 3, [("m02", "beta"); ("m10", "beta alpha"); ("m09", "alpha beta"); ("m07", "search ranking"); ("m05", "delta")]);
    ("search ranking", -1, 5, [("m08", "[search] [search] [ranking]"); ("m07", "[search] [ranking]")]);
    ("alpha", 1, 2, [("m02", "[alpha] [alpha]..."); ("m10", "[alpha]"); ("m09", "gamma [alpha]"); ("m01", "beta gamma..."); ("m03", "epsilon zeta"); ("m04", "gamma"); ("m06", "delta zeta..."); ("m07", "...[alpha] beta"); ("m05", "[alpha] beta...")]);
    ("alpha", 0, 100, [("m02", "beta"); ("m10", "beta [alpha]"); ("m09", "[alpha] beta"); ("m01", "[alpha] [alpha]"); ("m03", "gamma delta"); ("m04", "[alpha]"); ("m06", "epsilon"); ("m07", "search ranking"); ("m05", "delta")]);
  ]
let highlight_fixture =
  [
    ("alpha", 0, [("m02", "beta"); ("m10", "beta [alpha]"); ("m09", "[alpha] beta"); ("m01", "[alpha] [alpha]"); ("m03", "gamma delta"); ("m04", "[alpha]"); ("m06", "epsilon"); ("m07", "search ranking"); ("m05", "delta")]);
    ("alpha", 1, [("m02", "[alpha] [alpha] [alpha]"); ("m10", "[alpha]"); ("m09", "gamma [alpha]"); ("m01", "beta gamma delta epsilon zeta eta theta"); ("m03", "epsilon zeta"); ("m04", "gamma"); ("m06", "delta zeta eta theta"); ("m07", "engine signals ranking [alpha] beta"); ("m05", "[alpha] beta gamma delta epsilon zeta eta")]);
    ("alpha", 2, [("m02", "delta"); ("m10", "whisky"); ("m09", "zulu"); ("m01", "[alpha]"); ("m03", "[alpha] [alpha]"); ("m04", "beta"); ("m06", "[alpha]"); ("m07", "xray"); ("m05", "gamma")]);
    ("alpha", -1, [("m02", ""); ("m10", ""); ("m09", ""); ("m01", ""); ("m03", ""); ("m04", ""); ("m06", ""); ("m07", ""); ("m05", "")]);
    ("alpha", 5, [("m02", ""); ("m10", ""); ("m09", ""); ("m01", ""); ("m03", ""); ("m04", ""); ("m06", ""); ("m07", ""); ("m05", "")]);
    ("\"alpha beta\"", 0, [("m09", "[alpha beta]"); ("m07", "search ranking"); ("m05", "delta")]);
    ("\"alpha beta\"", 1, [("m09", "gamma alpha"); ("m07", "engine signals ranking [alpha beta]"); ("m05", "[alpha beta] gamma delta epsilon zeta eta")]);
    ("NEAR(alpha beta, 0)", 1, [("m10", "alpha"); ("m09", "gamma alpha"); ("m07", "engine signals ranking [alpha] [beta]"); ("m05", "[alpha] [beta] gamma delta epsilon zeta eta")]);
    ("title: alpha", 1, [("m04", "gamma"); ("m01", "beta gamma delta epsilon zeta eta theta"); ("m10", "alpha"); ("m09", "gamma alpha")]);
    ("^alpha", 0, [("m04", "[alpha]"); ("m01", "[alpha] alpha"); ("m10", "beta alpha"); ("m02", "beta"); ("m09", "[alpha] beta"); ("m03", "gamma delta"); ("m06", "epsilon"); ("m05", "delta")]);
    ("^alpha", 1, [("m04", "gamma"); ("m01", "beta gamma delta epsilon zeta eta theta"); ("m10", "[alpha]"); ("m02", "[alpha] alpha alpha"); ("m09", "gamma alpha"); ("m03", "epsilon zeta"); ("m06", "delta zeta eta theta"); ("m05", "[alpha] beta gamma delta epsilon zeta eta")]);
    ("alpha OR gamma", 0, [("m09", "[alpha] beta"); ("m04", "[alpha]"); ("m03", "[gamma] delta"); ("m01", "[alpha] [alpha]"); ("m05", "delta"); ("m02", "beta"); ("m10", "beta [alpha]"); ("m06", "epsilon"); ("m07", "search ranking")]);
    ("(alpha AND zeta) OR beta", 0, [("m03", "gamma delta"); ("m06", "epsilon"); ("m05", "delta"); ("m01", "[alpha] [alpha]"); ("m04", "alpha"); ("m10", "[beta] alpha"); ("m02", "[beta]"); ("m09", "alpha [beta]"); ("m07", "search ranking")]);
    ("(alpha AND zeta) OR beta", 1, [("m03", "epsilon [zeta]"); ("m06", "delta [zeta] eta theta"); ("m05", "[alpha] [beta] gamma delta epsilon [zeta] eta"); ("m01", "[beta] gamma delta epsilon [zeta] eta theta"); ("m04", "gamma"); ("m10", "alpha"); ("m02", "alpha alpha alpha"); ("m09", "gamma alpha"); ("m07", "engine signals ranking alpha [beta]")]);
    ("alp*", 1, [("m02", "[alpha] [alpha] [alpha]"); ("m10", "[alpha]"); ("m09", "gamma [alpha]"); ("m01", "beta gamma delta epsilon zeta eta theta"); ("m03", "epsilon zeta"); ("m04", "gamma"); ("m06", "delta zeta eta theta"); ("m07", "engine signals ranking [alpha] beta"); ("m05", "[alpha] beta gamma delta epsilon zeta eta")]);
    ("alpha NOT beta", -1, [("m03", ""); ("m06", "")]);
  ]

let error_queries =
  [ "^^alpha"; "^"; "^AND"; "^(alpha)";
    "NEAR(^alpha beta, 0)"; "title: ^"; "^title: alpha";
    "^alpha: beta"; "title: ^(alpha)"; "alpha ^"; "^OR alpha";
    "title: ^^alpha"; "^NEAR(alpha beta)"; "NEAR(alpha ^beta, 0)" ]

let () =
  let dir = tmpdir () in
  let db_path = Filename.concat dir "docs.duck" in
  let db = Duck_db.open_db () in
  must
    (Duck_db.create_table_classified db "docs"
       [ "id"; "title"; "body"; "extra"; "note" ]);
  List.iter
    (fun (id, title, body, extra, note) ->
      must
        (Duck_db.insert_classified db "docs"
           [ Duck_db.Text id; Duck_db.Text title;
             Duck_db.Text body; Duck_db.Text extra;
             Duck_db.Text note ]))
    docs;
  (match
     Duck_fts.create db "docs_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "fts create");
  must (Duck_db.save_classified db db_path);
  List.iter
    (fun (query, weights, expected) ->
      let got =
        match
          Duck_fts.search_embedded_weighted ~db_path db "docs_fts"
            query 1000 weights
        with
        | Ok (_, hits) -> id_scores hits
        | Error _ -> []
      in
      check
        (Printf.sprintf "fixture %s w=[%s]" query
           (String.concat ","
              (List.map (Printf.sprintf "%g") weights)))
        (hits_match got expected))
    fixture;
  List.iter
    (fun (query, col, tokens, expected) ->
      let got =
        match
          Duck_fts.snippet_embedded ~db_path db "docs_fts" query
            1000 col "[" "]" "..." tokens
        with
        | Ok (_, hits) -> id_texts hits
        | Error _ -> []
      in
      check
        (Printf.sprintf "snippet %s col=%d tokens=%d" query col
           tokens)
        (got = expected))
    snippet_fixture;
  List.iter
    (fun (query, col, expected) ->
      let got =
        match
          Duck_fts.highlight_embedded ~db_path db "docs_fts" query
            1000 col "[" "]"
        with
        | Ok (_, hits) -> id_texts hits
        | Error _ -> []
      in
      check
        (Printf.sprintf "highlight %s col=%d" query col)
        (got = expected))
    highlight_fixture;
  List.iter
    (fun query ->
      check ("syntax error " ^ query)
        (match
           Duck_fts.search_embedded ~db_path db "docs_fts" query
             1000
         with
         | Error _ -> true
         | Ok _ -> false))
    error_queries;
  (* snippet column past the last indexed column
     errors with the FTS5 message; highlight of the
     same column is the empty string (fixture) *)
  check "snippet column out of range"
    (match
       Duck_fts.snippet_embedded ~db_path db "docs_fts" "alpha"
         1000 3 "[" "]" "..." 5
     with
     | Error e -> e.Duck_db.message = "column index out of range"
     | Ok _ -> false);
  (* custom markers and ellipsis pass through *)
  check "snippet custom markers"
    (match
       Duck_fts.snippet_embedded ~db_path db "docs_fts" "alpha"
         1 1 "<b>" "</b>" "…" 3
     with
     | Ok (_, [ (_, _, text) ]) -> text = "<b>alpha</b> <b>alpha</b> <b>alpha</b>"
     | _ -> false);
  check "highlight custom markers"
    (match
       Duck_fts.highlight_embedded ~db_path db "docs_fts"
         "title: alpha" 1 0 "<b>" "</b>"
     with
     | Ok (_, [ (_, _, text) ]) -> text = "<b>alpha</b>"
     | _ -> false);
  (* plain shapes do not regress *)
  check "plain term still works"
    (List.mem "m01" (search_ids db_path db "docs_fts" "alpha"));
  check "column filter still works"
    (search_ids db_path db "docs_fts" "title: alpha"
     = [ "m04"; "m01"; "m10"; "m09" ]);
  (* sidecar magic unchanged *)
  let sidecar = db_path ^ ".ftsidx" in
  check "sidecar written" (Sys.file_exists sidecar);
  let ic = open_in_bin sidecar in
  let content = really_input_string ic (in_channel_length ic) in
  close_in ic;
  check "sidecar magic DUCKFTS4 (phase206)"
    (String.length content >= 9
     && String.sub content 0 9 = "DUCKFTS4\n");
  (* ---- CJK initial token / snippet / highlight
     (duck expectations) ---- *)
  let cpath = Filename.concat dir "cjk.duck" in
  let cdb = Duck_db.open_db () in
  must
    (Duck_db.create_table_classified cdb "docs"
       [ "id"; "title"; "body" ]);
  List.iter
    (fun (id, title, body) ->
      must
        (Duck_db.insert_classified cdb "docs"
           [ Duck_db.Text id; Duck_db.Text title;
             Duck_db.Text body ]))
    [ ("c01", "搜索引擎优化", "数据库系统");
      ("c02", "数据库", "索引与查询优化");
      ("c03", "英文搜索", "中文分词") ];
  (match Duck_fts.create cdb "docs_fts" "docs" "title,body" with
   | Ok true -> ()
   | _ -> failwith "cjk fts create");
  must (Duck_db.save_classified cdb cpath);
  let cids q = search_ids cpath cdb "docs_fts" q in
  check "CJK ^search initial" (cids "^搜索" = [ "c01" ]);
  check "CJK title: ^search" (cids "title: ^搜索" = [ "c01" ]);
  check "CJK body: ^search empty" (cids "body: ^搜索" = []);
  check "CJK ^database initial"
    (List.sort compare (cids "^数据库") = [ "c01"; "c02" ]);
  check "CJK highlight title"
    (match
       Duck_fts.highlight_embedded ~db_path:cpath cdb "docs_fts"
         "^搜索" 1000 0 "[" "]"
     with
     | Ok (_, hits) -> id_texts hits = [ ("c01", "[搜索]引擎优化") ]
     | Error _ -> false);
  check "CJK snippet title tokens=5"
    (match
       Duck_fts.snippet_embedded ~db_path:cpath cdb "docs_fts"
         "^搜索" 1000 0 "[" "]" "..." 5
     with
     | Ok (_, hits) -> id_texts hits = [ ("c01", "[搜索]引...") ]
     | Error _ -> false);
  (* ---- daemon twin ---- *)
  let dpath = Filename.concat dir "daemon.duck" in
  let sock = Filename.concat dir "daemon.sock" in
  let _server =
    Thread.create
      (fun () ->
        ignore
          (try
             Duck_serve.serve ~db_path:dpath ~socket_path:sock
               ~busy_timeout_ms:0 ~max_clients:64 ()
           with _ ->
             Error
               (Duck_db.classified Duck_db.Other_error "serve")))
      ()
  in
  let rec wait n =
    if Sys.file_exists sock then ()
    else if n > 0 then begin
      Unix.sleepf 0.01;
      wait (n - 1)
    end
  in
  wait 500;
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  ignore (call "hello" [ "1" ]);
  ignore
    (call "create_table"
       [ "docs"; "id"; "title"; "body"; "extra"; "note" ]);
  List.iter
    (fun (id, title, body, extra, note) ->
      ignore
        (call "row_put"
           [ "docs"; "T" ^ id; "T" ^ title; "T" ^ body;
             "T" ^ extra; "T" ^ note ]))
    docs;
  check "daemon fts_create multi-column"
    (match
       Duck_client.fts_create_columns call "docs_fts" "docs"
         [ "title"; "body"; "extra" ]
     with
     | Ok () -> true
     | Error _ -> false);
  let daemon_ids result =
    match result with
    | Ok hits -> List.map fst (id_scores hits)
    | Error _ -> [ "<err>" ]
  in
  check "daemon title: ^alpha"
    (daemon_ids
       (Duck_client.fts_bm25 call "docs_fts" "title: ^alpha" 1000)
     = [ "m04"; "m09"; "m01" ]);
  check "daemon snippet alpha col=-1"
    (match
       Duck_client.fts_snippet call "docs_fts" "alpha" 1000 (-1)
         "[" "]" "..." 5
     with
     | Ok hits ->
         id_texts hits
         = (match
              List.find_opt
                (fun (q, col, tok, _) ->
                  q = "alpha" && col = -1 && tok = 5)
                snippet_fixture
            with
            | Some (_, _, _, expected) -> expected
            | None -> [])
     | Error _ -> false);
  check "daemon highlight ^alpha col=0"
    (match
       Duck_client.fts_highlight call "docs_fts" "^alpha" 1000 0
         "[" "]"
     with
     | Ok hits ->
         id_texts hits
         = (match
              List.find_opt
                (fun (q, col, _) -> q = "^alpha" && col = 0)
                highlight_fixture
            with
            | Some (_, _, expected) -> expected
            | None -> [])
     | Error _ -> false);
  check "daemon snippet column out of range refused"
    (match
       Duck_client.fts_snippet call "docs_fts" "alpha" 1000 3 "["
         "]" "..." 5
     with
     | Error _ -> true
     | Ok _ -> false);
  check "daemon syntax error refused"
    (match Duck_client.fts_bm25 call "docs_fts" "^^alpha" 1000 with
     | Error _ -> true
     | Ok _ -> false);
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase205: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
