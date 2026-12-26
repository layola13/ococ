(* Phase 204: FTS5 column-filter query syntax --
   [title: alpha], [{title body}: alpha] -- over
   the phase-203 multi-column index.  Before this
   phase [title: alpha] tokenized as the implicit
   AND of the terms title/alpha (no hits on this
   corpus, where no document contains the word
   title), so hit set, order and bm25 all differed
   from sqlite FTS5.

   Semantics follow FTS5 (probed against sqlite
   3.45.1 before implementing): a filter restricts
   every leaf under it to occurrences in the named
   columns -- hit set, weighted tf and the leaf's
   document frequency alike (a filtered leaf's idf
   counts only documents matching in the filtered
   columns).  The target may be a term, prefix,
   phrase, prefix phrase, NEAR group or a
   parenthesized group; filters nest through
   parentheses by intersection ([title: (body:
   alpha)] matches nothing), but a filter may not
   directly target another filter.  A filtered
   leaf/phrase/NEAR joins implicit AND like a
   plain one; a filtered parenthesized group, like
   a plain group, joins only via an explicit
   operator.  Column names are case-insensitive,
   may be quoted (["title": alpha], also inside a
   set), duplicates in a set are allowed, and
   bm25 column weights still apply per column
   inside the filter.  A name that is a table
   column but not indexed behaves like an FTS5
   UNINDEXED column (matches nothing, no error);
   a name that is not a table column is an error
   ([no such column]), as in FTS5.  The daemon
   fts_search/fts_bm25 ops and the embedded twin
   share the implementation; the query string is
   passed through unchanged, so no client wiring
   was needed.  Postings already carry per-column
   positions (phase 203), so the sidecar format is
   unchanged (DUCKFTS3).

   Differential fixture (test-side generation only,
   python3 sqlite3 3.45.1, no sqlite in product
   code): FTS5 [tokenize='unicode61
   remove_diacritics 2'] over title/body/extra
   plus an UNINDEXED note column, hit set, order
   and bm25 score pinned at 1e-6 relative
   tolerance.  CJK checks are duck expectations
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
      (Printf.sprintf "duck204-%d" (Unix.getpid ()))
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

let search_ids db_path db index query =
  match Duck_fts.search_embedded ~db_path db index query 1000 with
  | Ok (_, hits) -> List.map fst (id_scores hits)
  | Error _ -> [ "<err>" ]

(* ---- differential corpus: title/body/extra
   indexed, note present but not indexed ---- *)

let docs =
  [ ("m01", "alpha alpha", "beta gamma", "alpha", "n1");
    ("m02", "beta", "alpha alpha alpha", "delta", "n2");
    ("m03", "gamma delta", "epsilon zeta", "alpha alpha", "n3");
    ("m04", "alpha", "gamma", "beta", "n4");
    ("m05", "delta", "alpha beta gamma", "gamma", "n5");
    ("m06", "epsilon", "delta zeta eta theta", "alpha", "n6");
    ("m07", "search ranking", "engine signals ranking", "xray",
     "n7");
    ("m08", "engine", "search search ranking", "yankee", "n8");
    ("m09", "alpha beta", "gamma alpha", "zulu", "n9");
    ("m10", "beta alpha", "alpha", "whisky", "n10") ]

let fixture =
  [
    ("title: alpha", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("title:alpha", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("TITLE: alpha", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("\"title\": alpha", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("body: alpha", [  ], [ ("m02", -0.577853225911); ("m10", -0.40049233479); ("m05", -0.367724780125); ("m09", -0.367724780125) ]);
    ("extra: alpha", [  ], [ ("m03", -0.992134978996); ("m01", -0.762140052047); ("m06", -0.704499207774) ]);
    ("{title body}: alpha", [  ], [ ("m02", -1.57142857143e-06); ("m10", -1.45695364238e-06); ("m01", -1.375e-06); ("m09", -1.375e-06); ("m04", -1.19565217391e-06); ("m05", -1e-06) ]);
    ("{title extra}: alpha", [  ], [ ("m01", -1.57142857143e-06); ("m03", -1.30177514793e-06); ("m04", -1.19565217391e-06); ("m10", -1.08910891089e-06); ("m09", -1e-06); ("m06", -9.24369747899e-07) ]);
    ("{body extra}: alpha", [  ], [ ("m02", -1.57142857143e-06); ("m03", -1.30177514793e-06); ("m10", -1.08910891089e-06); ("m01", -1e-06); ("m05", -1e-06); ("m09", -1e-06); ("m06", -9.24369747899e-07) ]);
    ("{title}: alpha", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("{title title}: alpha", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("{\"title\" body}: alpha", [  ], [ ("m02", -1.57142857143e-06); ("m10", -1.45695364238e-06); ("m01", -1.375e-06); ("m09", -1.375e-06); ("m04", -1.19565217391e-06); ("m05", -1e-06) ]);
    ("title: alpha beta", [  ], [ ("m01", -0.505622572672); ("m04", -0.439672128411); ("m10", -0.400493423899); ("m09", -0.367725780125) ]);
    ("gamma title: alpha", [  ], [ ("m01", -0.505622572672); ("m04", -0.439672128411); ("m09", -0.367725780125) ]);
    ("title: alpha OR body: beta", [  ], [ ("m01", -1.72939700429); ("m05", -1.22377543162); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("alpha NOT title: beta", [  ], [ ("m01", -1.57142857143e-06); ("m03", -1.30177514793e-06); ("m04", -1.19565217391e-06); ("m05", -1e-06); ("m06", -9.24369747899e-07) ]);
    ("title: alpha NOT beta", [  ], [  ]);
    ("title: (alpha OR beta)", [  ], [ ("m10", -1.23054585682); ("m09", -1.12986483217); ("m02", -0.762140052047); ("m01", -0.505621572672); ("m04", -0.439670932759) ]);
    ("title: (alpha beta)", [  ], [ ("m10", -1.23054585682); ("m09", -1.12986483217) ]);
    ("title: (body: alpha)", [  ], [  ]);
    ("title: (alpha OR body: beta)", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("title: NEAR(alpha beta, 0)", [  ], [ ("m10", -1.23054585682); ("m09", -1.12986483217) ]);
    ("body: NEAR(alpha gamma, 5)", [  ], [ ("m05", -0.735449560251); ("m09", -0.735449560251) ]);
    ("title: NEAR(alpha gamma, 5)", [  ], [  ]);
    ("{title body}: NEAR(alpha beta, 0)", [  ], [ ("m10", -2.17821782178e-06); ("m05", -2e-06); ("m09", -2e-06) ]);
    ("title: \"alpha beta\"", [  ], [ ("m09", -1.8458266905) ]);
    ("body: \"alpha beta\"", [  ], [ ("m05", -1.8458266905) ]);
    ("title: alp*", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("title: \"alpha bet\"*", [  ], [ ("m09", -1.8458266905) ]);
    ("title: alpha AND body: gamma", [  ], [ ("m04", -0.879341865517); ("m01", -0.873346352798); ("m09", -0.735449560251) ]);
    ("title: alpha title: beta", [  ], [ ("m10", -1.23054585682); ("m09", -1.12986483217) ]);
    ("alpha title: beta", [  ], [ ("m10", -0.830054978985); ("m02", -0.762141623475); ("m09", -0.762141427047) ]);
    ("title: (alpha OR zeta) AND body: gamma", [  ], [ ("m04", -0.879341865517); ("m01", -0.873346352798); ("m09", -0.735449560251) ]);
    ("body: ranking", [  ], [ ("m08", -1.22377543162); ("m07", -1.13122098721) ]);
    ("title: ranking", [  ], [ ("m07", -1.70622635256) ]);
    ("title: alpha OR extra: alpha", [  ], [ ("m01", -1.26776162472); ("m03", -0.992134978996); ("m06", -0.704499207774); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("{title body extra}: alpha", [  ], [ ("m01", -1.57142857143e-06); ("m02", -1.57142857143e-06); ("m10", -1.45695364238e-06); ("m09", -1.375e-06); ("m03", -1.30177514793e-06); ("m04", -1.19565217391e-06); ("m05", -1e-06); ("m06", -9.24369747899e-07) ]);
    ("title: (alpha NOT beta)", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759) ]);
    ("title: (NEAR(alpha beta, 0) OR gamma)", [  ], [ ("m03", -1.70622635256); ("m10", -1.23054585682); ("m09", -1.12986483217) ]);
    ("alpha AND title: (beta OR gamma)", [  ], [ ("m03", -1.70622765434); ("m10", -0.830054978985); ("m02", -0.762141623475); ("m09", -0.762141427047) ]);
    ("title: beta NOT body: alpha", [  ], [  ]);
    ("note: alpha", [  ], [  ]);
    ("{title note}: alpha", [  ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("{note}: alpha", [  ], [  ]);
    ("alpha NOT {title body}: beta", [  ], [ ("m03", -1.30177514793e-06); ("m04", -1.19565217391e-06); ("m06", -9.24369747899e-07) ]);
    ("title: NEAR(alpha beta, 0) gamma", [  ], [ ("m09", -1.12986583217) ]);
    ("gamma title: NEAR(alpha beta, 0)", [  ], [ ("m09", -1.12986583217) ]);
    ("title: alpha", [ 10.0; 1.0; 1.0 ], [ ("m01", -0.763202373845); ("m04", -0.746304904313); ("m10", -0.734114806058); ("m09", -0.722316532389) ]);
    ("title: alpha", [ 1.0; 10.0; 1.0 ], [ ("m01", -0.505621572672); ("m04", -0.439670932759); ("m10", -0.40049233479); ("m09", -0.367724780125) ]);
    ("body: alpha", [ 10.0; 1.0; 1.0 ], [ ("m02", -0.577853225911); ("m10", -0.40049233479); ("m05", -0.367724780125); ("m09", -0.367724780125) ]);
    ("{title extra}: alpha", [ 10.0; 1.0; 100.0 ], [ ("m03", -2.18492402423e-06); ("m01", -2.17821782178e-06); ("m06", -2.17005326494e-06); ("m04", -2.0295202952e-06); ("m10", -1.99637023593e-06); ("m09", -1.96428571429e-06) ]);
    ("{title body}: alpha", [ 10.0; 1.0 ], [ ("m01", -2.07547169811e-06); ("m04", -2.0295202952e-06); ("m10", -2.01331114809e-06); ("m09", -1.98360655738e-06); ("m02", -1.57142857143e-06); ("m05", -1e-06) ]);
    ("title: (alpha OR beta)", [ 5.0; 1.0; 1.0 ], [ ("m10", -2.06453706875); ("m09", -2.00459889579); ("m02", -1.35218396331); ("m01", -0.722316532389); ("m04", -0.692632291332) ]);
    ("extra: alpha", [ 1.0; 1.0; 10.0 ], [ ("m03", -1.56848280122); ("m01", -1.49706081652); ("m06", -1.47338147144) ]);
  ]

let error_queries =
  [ "nope: alpha"; "{title nope}: alpha"; "title:";
    "title: OR alpha"; "{}: alpha"; "{title, body}: alpha";
    "NEAR(title: alpha beta, 0)"; "title: {body}: alpha";
    "title: body: alpha"; "title: (alpha OR beta) gamma";
    "gamma title: (alpha OR beta)"; "(title: alpha) beta";
    "title: NOT alpha"; "title:: alpha"; ": alpha";
    "{title body} alpha"; "{title body}:"; "title: (alpha";
    "title: )"; "alpha:beta"; "12:30"; "AND: alpha";
    "title: alpha: beta";
    "{title body} : (alpha OR beta) gamma" ]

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
    (fun query ->
      check ("syntax error " ^ query)
        (match
           Duck_fts.search_embedded ~db_path db "docs_fts" query
             1000
         with
         | Error _ -> true
         | Ok _ -> false))
    error_queries;
  (* unknown column error names the column *)
  check "unknown column message"
    (match
       Duck_fts.search_embedded ~db_path db "docs_fts"
         "nope: alpha" 1000
     with
     | Error e -> e.Duck_db.message = "no such column: nope"
     | Ok _ -> false);
  (* unfiltered shapes do not regress *)
  check "plain term still works"
    (search_ids db_path db "docs_fts" "alpha"
     = [ "m01"; "m02"; "m10"; "m09"; "m03"; "m04"; "m05"; "m06" ]);
  check "implicit AND still works"
    (List.mem "m09" (search_ids db_path db "docs_fts" "alpha beta"));
  (* sidecar magic unchanged: per-column postings
     already carry what filters need *)
  let sidecar = db_path ^ ".ftsidx" in
  check "sidecar written" (Sys.file_exists sidecar);
  let ic = open_in_bin sidecar in
  let content = really_input_string ic (in_channel_length ic) in
  close_in ic;
  check "sidecar magic DUCKFTS5 (phase215)"
    (String.length content >= 9
     && String.sub content 0 9 = "DUCKFTS5\n");
  (* ---- single-column index: filtering on a
     non-indexed table column matches nothing,
     filtering on the indexed column works ---- *)
  let spath = Filename.concat dir "single.duck" in
  let sdb = Duck_db.open_db () in
  must
    (Duck_db.create_table_classified sdb "docs"
       [ "id"; "title"; "body" ]);
  List.iter
    (fun (id, title, body) ->
      must
        (Duck_db.insert_classified sdb "docs"
           [ Duck_db.Text id; Duck_db.Text title;
             Duck_db.Text body ]))
    [ ("s01", "alpha", "beta"); ("s02", "beta", "alpha alpha");
      ("s03", "gamma", "delta") ];
  (match Duck_fts.create sdb "docs_fts" "docs" "body" with
   | Ok true -> ()
   | _ -> failwith "single fts create");
  must (Duck_db.save_classified sdb spath);
  check "single-col body: alpha"
    (search_ids spath sdb "docs_fts" "body: alpha" = [ "s02" ]);
  check "single-col title: alpha empty (not indexed)"
    (search_ids spath sdb "docs_fts" "title: alpha" = []);
  check "single-col {title body}: alpha"
    (search_ids spath sdb "docs_fts" "{title body}: alpha"
     = [ "s02" ]);
  check "single-col unknown column errors"
    (search_ids spath sdb "docs_fts" "nope: alpha" = [ "<err>" ]);
  (* ---- CJK column filter (duck expectations) ---- *)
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
    [ ("c01", "中文搜索", "数据库系统");
      ("c02", "数据库", "索引与查询优化");
      ("c03", "英文搜索", "中文分词") ];
  (match Duck_fts.create cdb "docs_fts" "docs" "title,body" with
   | Ok true -> ()
   | _ -> failwith "cjk fts create");
  must (Duck_db.save_classified cdb cpath);
  let cids q = search_ids cpath cdb "docs_fts" q in
  check "CJK title: search"
    (List.sort compare (cids "title: 搜索") = [ "c01"; "c03" ]);
  check "CJK body: search empty" (cids "body: 搜索" = []);
  check "CJK {title body}: database"
    (List.sort compare (cids "{title body}: 数据库")
     = [ "c01"; "c02" ]);
  check "CJK title: (search OR database)"
    (List.sort compare (cids "title: (搜索 OR 数据库)")
     = [ "c01"; "c02"; "c03" ]);
  check "CJK body: phrase"
    (cids "body: \"数据库\"" = [ "c01" ]);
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
  check "daemon title: alpha"
    (daemon_ids
       (Duck_client.fts_bm25 call "docs_fts" "title: alpha" 1000)
     = [ "m01"; "m04"; "m10"; "m09" ]);
  check "daemon {body extra}: alpha weighted"
    (daemon_ids
       (Duck_client.fts_bm25_weights call "docs_fts"
          "{body extra}: alpha" 1000 [ 1.0; 1.0; 10.0 ])
     = [ "m03"; "m01"; "m06"; "m02"; "m10"; "m05"; "m09" ]);
  check "daemon unknown column refused"
    (match
       Duck_client.fts_bm25 call "docs_fts" "nope: alpha" 1000
     with
     | Error _ -> true
     | Ok _ -> false);
  check "daemon fts_search title: (alpha OR beta)"
    (daemon_ids
       (Duck_client.fts_search call "docs_fts"
          "title: (alpha OR beta)" 1000)
     = [ "m10"; "m09"; "m02"; "m01"; "m04" ]);
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase204: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
