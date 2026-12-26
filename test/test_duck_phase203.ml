(* Phase 203: FTS query syntax widening -- OR /
   NOT / NEAR / parentheses and multi-column bm25
   column weights, differentially against sqlite
   FTS5.  Before this phase [Duck_fts] accepted only
   implicit AND, [term*] prefix and ["phrase"]
   leaves over a single registered column at weight
   1.0: [alpha OR zeta] searched the literal terms
   alpha/or/zeta (no hits), [NEAR(...)] tokenized
   into near/alpha/beta terms, and there was no
   multi-column index or weight parameter at all.

   Now the query grammar follows FTS5: uppercase
   AND/OR/NOT (binary NOT only, as in FTS5 -- a
   leading NOT is a syntax error), parentheses
   (a parenthesized group joins only via an explicit
   operator, as in FTS5), NEAR(leaf leaf ..., n)
   with default distance 10 and FTS5 distance
   semantics (tokens between the end of the
   earliest-starting leaf and the start of the
   latest-starting leaf, same column), prefix
   phrases ["alpha bet"*], and the old implicit-AND
   / prefix / phrase shapes unchanged.  Scoring is
   structural, as FTS5 bm25 does it: a leaf
   contributes only when the subexpression
   containing it matches (the right side of NOT
   never contributes; an OR branch that does not
   match does not contribute its leaves even when
   present), and a NEAR leaf's tf counts only
   occurrences participating in a matching
   combination.  Registration accepts a comma-separated
   column list ([title,body]); bm25 weights are a
   per-column parameter (missing weights default
   1.0, extra weights ignored, weighted tf inside
   the saturation, document length over all indexed
   columns), exposed embedded
   ([search_embedded_weighted]), on the daemon ops
   (optional weights argument) and in the thin
   client.  Phrase/NEAR do not cross column
   boundaries.  Sidecar magic DUCKFTS2 -> DUCKFTS3
   (per-column postings); an old sidecar is rebuilt.

   Differential fixture (test-side generation only,
   python3 sqlite3 3.45.1, no sqlite in product
   code): FTS5 [tokenize='unicode61
   remove_diacritics 2'], hit set, order and bm25
   score pinned at 1e-6 relative tolerance.  CJK
   OR/NOT/NEAR checks are duck expectations (the
   phase-202 bigram tokenizer has no sqlite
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
      (Printf.sprintf "duck203-%d" (Unix.getpid ()))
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

(* ---- single-column differential corpus ---- *)

let docs =
  [ ("d01", "alpha beta gamma"); ("d02", "alpha beta");
    ("d03", "alpha gamma delta");
    ("d04", "beta gamma delta epsilon");
    ("d05", "alpha alpha beta zeta");
    ("d06", "eta beta alpha theta"); ("d07", "zeta eta");
    ("d08", "alpha zeta eta beta gamma delta epsilon theta iota kappa");
    ("d09", "zeta alpha"); ("d10", "zeta beta");
    ("d11", "gamma delta");
    ("d12", "search engine ranking signals");
    ("d13", "engine index query planner");
    ("d14", "ranking search search engine") ]

let fixture =
  [
    ("alpha OR zeta", [ ("d09", -0.666517934595); ("d07", -0.666516715083); ("d10", -0.666516715083); ("d05", -0.520970200997); ("d08", -0.314763967018); ("d02", -1.21951219512e-06); ("d01", -1.07003891051e-06); ("d03", -1.07003891051e-06); ("d06", -9.53206239168e-07) ]);
    ("alpha NOT beta", [ ("d09", -1.21951219512e-06); ("d03", -1.07003891051e-06) ]);
    ("zeta OR (eta NOT zeta)", [ ("d06", -1.13391895456); ("d07", -0.666516715083); ("d09", -0.666516715083); ("d10", -0.666516715083); ("d05", -0.520968870888); ("d08", -0.314763391102) ]);
    ("zeta OR alpha beta", [ ("d07", -0.666516715083); ("d09", -0.666516715083); ("d10", -0.666516715083); ("d05", -0.520971154203); ("d08", -0.314764542934); ("d02", -2.43902439024e-06); ("d01", -2.14007782101e-06); ("d06", -1.90641247834e-06) ]);
    ("alpha beta OR zeta eta", [ ("d07", -2.11722899176); ("d08", -0.999865314433); ("d02", -2.43902439024e-06); ("d05", -2.28331506625e-06); ("d01", -2.14007782101e-06); ("d06", -1.90641247834e-06) ]);
    ("(alpha OR zeta) AND beta", [ ("d10", -0.666517934595); ("d05", -0.520971154203); ("d08", -0.314764542934); ("d02", -2.43902439024e-06); ("d01", -2.14007782101e-06); ("d06", -1.90641247834e-06) ]);
    ("alpha AND beta NOT gamma", [ ("d02", -2.43902439024e-06); ("d05", -2.28331506625e-06); ("d06", -1.90641247834e-06) ]);
    ("alpha NOT beta NOT gamma", [ ("d09", -1.21951219512e-06) ]);
    ("NEAR(alpha beta, 0)", [ ("d02", -2.43902439024e-06); ("d01", -2.14007782101e-06); ("d05", -1.90641247834e-06); ("d06", -1.90641247834e-06) ]);
    ("NEAR(alpha beta, 2)", [ ("d02", -2.43902439024e-06); ("d05", -2.28331506625e-06); ("d01", -2.14007782101e-06); ("d06", -1.90641247834e-06); ("d08", -1.15183246073e-06) ]);
    ("NEAR(alpha beta)", [ ("d02", -2.43902439024e-06); ("d05", -2.28331506625e-06); ("d01", -2.14007782101e-06); ("d06", -1.90641247834e-06); ("d08", -1.15183246073e-06) ]);
    ("NEAR(alpha gamma, 0)", [ ("d03", -0.584824102145) ]);
    ("NEAR(alpha gamma, 1)", [ ("d01", -0.584824102145); ("d03", -0.584824102145) ]);
    ("NEAR(\"alpha beta\" gamma, 2)", [ ("d01", -1.85772427098) ]);
    ("NEAR(\"alpha beta\" gamma, 0)", [ ("d01", -1.85772427098) ]);
    ("NEAR(alpha beta gamma, 1)", [ ("d01", -0.584825172184) ]);
    ("NEAR(alpha beta gamma, 3)", [ ("d01", -0.584825172184); ("d08", -0.314764542934) ]);
    ("NEAR(alp* zet*, 3)", [ ("d09", -0.666517934595); ("d05", -0.520970200997); ("d08", -0.314763967018) ]);
    ("\"alpha bet\"*", [ ("d02", -1.45071227668); ("d01", -1.27290123887); ("d05", -1.13391895456) ]);
    ("search OR ranking NOT engine", [ ("d14", -2.14072757398); ("d12", -1.53412625969) ]);
    ("NEAR(search ranking, 1)", [ ("d14", -3.67485383366); ("d12", -3.06825251937) ]);
    ("NEAR(search engine, 0)", [ ("d12", -2.66804521425); ("d14", -2.66804521425) ]);
    ("alpha OR alpha", [ ("d05", -2.66021765417e-06); ("d02", -2.43902439024e-06); ("d09", -2.43902439024e-06); ("d01", -2.14007782101e-06); ("d03", -2.14007782101e-06); ("d06", -1.90641247834e-06); ("d08", -1.15183246073e-06) ]);
    ("engine NOT (index OR planner)", [ ("d12", -1.13391895456); ("d14", -1.13391895456) ]);
    ("alpha AND (beta OR zeta)", [ ("d09", -0.666517934595); ("d05", -0.520971154203); ("d08", -0.314764542934); ("d02", -2.43902439024e-06); ("d01", -2.14007782101e-06); ("d06", -1.90641247834e-06) ]);
    ("zeta NOT alpha OR beta", [ ("d10", -0.666517934595); ("d07", -0.666516715083); ("d02", -1.21951219512e-06); ("d01", -1.07003891051e-06); ("d04", -9.53206239168e-07); ("d05", -9.53206239168e-07); ("d06", -9.53206239168e-07); ("d08", -5.75916230366e-07) ]);
    ("gamma NEAR(alpha beta, 0)", [ ("d01", -0.584825172184) ]);
    ("NEAR(alpha alpha, 3)", [ ("d05", -2.66021765417e-06); ("d02", -2.43902439024e-06); ("d09", -2.43902439024e-06); ("d01", -2.14007782101e-06); ("d03", -2.14007782101e-06); ("d06", -1.90641247834e-06); ("d08", -1.15183246073e-06) ]);
    ("search ranking OR index", [ ("d14", -3.67485383366); ("d12", -3.06825251937); ("d13", -2.09440817597) ]);
  ]

let error_queries =
  [ "NOT alpha"; "alpha OR"; "OR alpha"; "(alpha"; "alpha)";
    "alpha (beta OR gamma)"; "(alpha) (beta)"; "NEAR()";
    "NEAR(alpha beta, x)"; "NEAR(alpha beta, -1)";
    "alpha NOT"; "alpha AND"; "alpha OR OR zeta"; "()";
    "NEAR(alpha OR beta)"; "alpha AND AND beta" ]

(* ---- multi-column differential corpus ---- *)

let mdocs =
  [ ("m01", "alpha alpha", "beta gamma");
    ("m02", "beta", "alpha alpha alpha");
    ("m03", "gamma delta", "epsilon zeta");
    ("m04", "alpha", "gamma");
    ("m05", "delta", "alpha beta gamma");
    ("m06", "epsilon", "delta zeta eta theta");
    ("m07", "search ranking", "engine signals ranking");
    ("m08", "engine", "search search ranking") ]

let mfixture =
  [

    ("alpha", [ ], [ ("m02", -1.57142857143e-06); ("m01", -1.375e-06); ("m04", -1.25714285714e-06); ("m05", -1e-06) ]);
    ("alpha", [ 10.0; 1.0 ], [ ("m01", -2.07547169811e-06); ("m04", -2.04651162791e-06); ("m02", -1.57142857143e-06); ("m05", -1e-06) ]);
    ("alpha", [ 1.0; 10.0 ], [ ("m02", -2.11538461538e-06); ("m05", -1.96428571429e-06); ("m01", -1.375e-06); ("m04", -1.25714285714e-06) ]);
    ("alpha", [ 0.0; 1.0 ], [ ("m02", -1.57142857143e-06); ("m05", -1e-06); ("m01", -0.0); ("m04", -0.0) ]);
    ("alpha", [ 2.5; 0.5 ], [ ("m01", -1.77419354839e-06); ("m04", -1.69230769231e-06); ("m02", -1.22222222222e-06); ("m05", -6.47058823529e-07) ]);
    ("alpha", [ 10.0 ], [ ("m01", -2.07547169811e-06); ("m04", -2.04651162791e-06); ("m02", -1.57142857143e-06); ("m05", -1e-06) ]);
    ("alpha", [ 1.0; 1.0; 99.0 ], [ ("m02", -1.57142857143e-06); ("m01", -1.375e-06); ("m04", -1.25714285714e-06); ("m05", -1e-06) ]);
    ("alpha OR epsilon", [ 5.0; 1.0 ], [ ("m06", -1.63589508098); ("m03", -0.955511445027); ("m01", -1.96428571429e-06); ("m04", -1.91304347826e-06); ("m02", -1.57142857143e-06); ("m05", -1e-06) ]);
    ("\"alpha beta\"", [ ], [ ("m05", -1.60943791243) ]);
    ("NEAR(alpha beta, 5)", [ ], [ ("m05", -0.451986123743) ]);
    ("ranking", [ 3.0; 1.0 ], [ ("m07", -1.54995404908); ("m08", -0.955511445027) ]);
    ("ranking", [ 1.0; 3.0 ], [ ("m07", -1.54995404908); ("m08", -1.50151798504) ]);
    ("search OR ranking", [ 2.0; 1.0 ], [ ("m07", -2.65268796566); ("m08", -2.26933968194) ]);
    ("alpha NOT beta", [ 4.0; 1.0 ], [ ("m04", -1.85263157895e-06) ]);
    ("NEAR(search ranking, 0)", [ 2.0; 1.0 ], [ ("m07", -2.45503670547); ("m08", -1.91102289005) ]);
  ]

let () =
  let dir = tmpdir () in
  let db_path = Filename.concat dir "docs.duck" in
  let db = Duck_db.open_db () in
  must (Duck_db.create_table_classified db "docs" [ "id"; "body" ]);
  List.iter
    (fun (id, body) ->
      must
        (Duck_db.insert_classified db "docs"
           [ Duck_db.Text id; Duck_db.Text body ]))
    docs;
  (match Duck_fts.create db "docs_fts" "docs" "body" with
   | Ok true -> ()
   | _ -> failwith "fts create");
  must (Duck_db.save_classified db db_path);
  List.iter
    (fun (query, expected) ->
      let got =
        match
          Duck_fts.search_embedded ~db_path db "docs_fts" query 1000
        with
        | Ok (_, hits) -> id_scores hits
        | Error _ -> []
      in
      check ("fixture " ^ query) (hits_match got expected))
    fixture;
  List.iter
    (fun query ->
      check ("syntax error " ^ query)
        (match
           Duck_fts.search_embedded ~db_path db "docs_fts" query 1000
         with
         | Error _ -> true
         | Ok _ -> false))
    error_queries;
  (* old shapes do not regress *)
  check "implicit AND still works"
    (search_ids db_path db "docs_fts" "alpha beta"
     = [ "d02"; "d05"; "d01"; "d06"; "d08" ]);
  check "prefix still works"
    (List.mem "d02" (search_ids db_path db "docs_fts" "alp*"));
  check "phrase still works"
    (search_ids db_path db "docs_fts" "\"alpha beta\""
     = [ "d02"; "d01"; "d05" ]);
  check "lowercase or is a term (FTS5)"
    (search_ids db_path db "docs_fts" "alpha or zeta" = []);
  (* ---- CJK structure (duck expectations) ---- *)
  let cpath = Filename.concat dir "cjk.duck" in
  let cdb = Duck_db.open_db () in
  must (Duck_db.create_table_classified cdb "docs" [ "id"; "body" ]);
  List.iter
    (fun (id, body) ->
      must
        (Duck_db.insert_classified cdb "docs"
           [ Duck_db.Text id; Duck_db.Text body ]))
    [ ("c01", "中文搜索数据库系统");
      ("c02", "数据库索引与查询优化");
      ("c03", "英文搜索与中文分词");
      ("c04", "東京スカイツリーと浅草寺") ];
  (match Duck_fts.create cdb "docs_fts" "docs" "body" with
   | Ok true -> ()
   | _ -> failwith "cjk fts create");
  must (Duck_db.save_classified cdb cpath);
  let cids q = search_ids cpath cdb "docs_fts" q in
  check "CJK OR"
    (List.sort compare (cids "搜索 OR 索引")
     = [ "c01"; "c02"; "c03" ]);
  check "CJK NOT" (cids "数据库 NOT 索引" = [ "c01" ]);
  check "CJK NOT keeps other branch"
    (cids "中文 NOT 数据库" = [ "c03" ]);
  check "CJK paren AND"
    (List.sort compare (cids "(搜索 OR 索引) AND 数据库")
     = [ "c01"; "c02" ]);
  check "CJK NEAR phrase distance 1 hits"
    (cids "NEAR(\"搜索\" \"数据库\", 1)" = [ "c01" ]);
  check "CJK NEAR phrase distance 0 misses"
    (cids "NEAR(\"搜索\" \"数据库\", 0)" = []);
  (* ---- multi-column + weights ---- *)
  let mpath = Filename.concat dir "multi.duck" in
  let mdb = Duck_db.open_db () in
  must
    (Duck_db.create_table_classified mdb "docs"
       [ "id"; "title"; "body" ]);
  List.iter
    (fun (id, title, body) ->
      must
        (Duck_db.insert_classified mdb "docs"
           [ Duck_db.Text id; Duck_db.Text title;
             Duck_db.Text body ]))
    mdocs;
  (match Duck_fts.create mdb "docs_fts" "docs" "title,body" with
   | Ok true -> ()
   | _ -> failwith "multi fts create");
  check "multi create idempotent"
    (Duck_fts.create mdb "docs_fts" "docs" "title,body" = Ok false);
  check "multi create different columns refused"
    (match Duck_fts.create mdb "docs_fts" "docs" "body,title" with
     | Error _ -> true
     | Ok _ -> false);
  check "create unknown column in list refused"
    (match Duck_fts.create mdb "x_fts" "docs" "title,nope" with
     | Error _ -> true
     | Ok _ -> false);
  check "create duplicate column refused"
    (match Duck_fts.create mdb "y_fts" "docs" "title,title" with
     | Error _ -> true
     | Ok _ -> false);
  check "create empty column list refused"
    (match Duck_fts.create mdb "z_fts" "docs" "title," with
     | Error _ -> true
     | Ok _ -> false);
  must (Duck_db.save_classified mdb mpath);
  List.iter
    (fun (query, weights, expected) ->
      let got =
        match
          Duck_fts.search_embedded_weighted ~db_path:mpath mdb
            "docs_fts" query 1000 weights
        with
        | Ok (_, hits) -> id_scores hits
        | Error _ -> []
      in
      check
        (Printf.sprintf "mfixture %s w=[%s]" query
           (String.concat ","
              (List.map (Printf.sprintf "%g") weights)))
        (hits_match got expected))
    mfixture;
  check "non-finite weight refused"
    (match
       Duck_fts.search_embedded_weighted ~db_path:mpath mdb
         "docs_fts" "alpha" 1000 [ infinity ]
     with
     | Error _ -> true
     | Ok _ -> false);
  (* sidecar: old magic DUCKFTS2 is rebuilt, not trusted *)
  let sidecar = mpath ^ ".ftsidx" in
  check "sidecar written" (Sys.file_exists sidecar);
  let ic = open_in_bin sidecar in
  let content =
    really_input_string ic (in_channel_length ic)
  in
  close_in ic;
  check "sidecar magic DUCKFTS5 (phase215)"
    (String.length content >= 9
     && String.sub content 0 9 = "DUCKFTS5\n");
  let oc = open_out_bin sidecar in
  output_string oc "DUCKFTS2\n";
  output_string oc
    (String.sub content 9 (String.length content - 9));
  close_out oc;
  let mgr = Duck_fts.create_manager mpath in
  check "old-magic sidecar ignored (source=build)"
    (match Duck_fts.stats mgr mdb "docs_fts" with
     | Ok st -> st.Duck_fts.source = "build"
     | Error _ -> false);
  check "results correct after old sidecar rebuild"
    (match
       Duck_fts.search_weighted mgr mdb "docs_fts" "alpha" 1000
         [ 10.0; 1.0 ]
     with
     | Ok (_, hits) ->
         List.map fst (id_scores hits)
         = [ "m01"; "m04"; "m02"; "m05" ]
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
  ignore (call "create_table" [ "docs"; "id"; "title"; "body" ]);
  List.iter
    (fun (id, title, body) ->
      ignore
        (call "row_put"
           [ "docs"; "T" ^ id; "T" ^ title; "T" ^ body ]))
    mdocs;
  check "daemon fts_create multi-column"
    (match Duck_client.fts_create_columns call "docs_fts" "docs"
             [ "title"; "body" ] with
     | Ok () -> true
     | Error _ -> false);
  let daemon_ids result =
    match result with
    | Ok hits -> List.map fst (id_scores hits)
    | Error _ -> [ "<err>" ]
  in
  check "daemon weighted bm25"
    (daemon_ids
       (Duck_client.fts_bm25_weights call "docs_fts" "alpha" 1000
          [ 10.0; 1.0 ])
     = [ "m01"; "m04"; "m02"; "m05" ]);
  check "daemon OR query"
    (daemon_ids
       (Duck_client.fts_bm25 call "docs_fts" "alpha OR epsilon"
          1000)
     = [ "m03"; "m06"; "m02"; "m01"; "m04"; "m05" ]);
  check "daemon NEAR query"
    (daemon_ids
       (Duck_client.fts_bm25 call "docs_fts"
          "NEAR(alpha beta, 5)" 1000)
     = [ "m05" ]);
  check "daemon bad weights refused"
    (match
       call "fts_bm25" [ "docs_fts"; "alpha"; "1000"; "x,y" ]
     with
     | Error _ -> true
     | Ok _ -> false);
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase203: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
