(* Phase 206: optional porter stemming tokenizer
   for the generic duck FTS (the phase-195/202/
   203/204/205 index), selectable at registration:
   [Duck_fts.create_with_tokenizer] / daemon
   [fts_create] fourth argument / thin-client
   [Duck_client.fts_create_tokenizer].  The default
   then stayed the phase-202 unicode61
   remove_diacritics 2 + CJK unigram/bigram
   tokenizer (bare rd1 since phase 215; the
   explicit-rd2 fixture below is unchanged).
   Accepted specs are [unicode61], [unicode61
   remove_diacritics 2], [porter], [porter
   unicode61] and [porter unicode61
   remove_diacritics 2] (case-insensitive), the
   FTS5 [tokenize='porter unicode61
   remove_diacritics 2'] shape; other tokenizers
   and other remove_diacritics values are refused
   (phase 207 adds ascii/trigram; porter ascii /
   porter trigram stay refused).

   Stemming is the classic Porter algorithm as
   sqlite's FTS5 porter tokenizer applies it
   (logi rule, bli rule, sses/ies need a non-empty
   stem, bare eed stems to e, tokens of length
   <= 2 unchanged), reusing
   [Sqlite_file.fts_porter_stem] -- differentially
   exact against sqlite 3.45.1 on 1.14M generated
   words since phase 66 -- applied byte-wise to
   the folded token.  Index and query sides stem
   identically, prefix leaves included (sqlite
   stems the prefix token too: [running*] stems
   to the prefix [run] and matches runner, while
   [runn*] stays [runn] and matches only runner;
   [connecti*] matches nothing because no stem
   starts with [connecti]).  Composition with the
   phase-202 layer: unicode61 rd2 folding runs
   first (cafes with a diacritic folds, then
   stems, to cafe), and porter applies only to
   non-CJK word tokens -- CJK unigram/bigram
   tokens pass through unchanged, so a mixed
   document stems its Latin words and keeps its
   CJK substring/phrase behavior.  (sqlite's
   unicode61 would keep a spaceless CJK+Latin run
   as one token and stem its tail; duck splits
   the run, a documented divergence of the CJK
   layer, not of the stemmer.)

   The tokenizer choice is stored in a side
   registry table [_duck_fts_tok] (absent row
   then = bare unicode61; since phase 215 the
   absent row is the legacy rd2 form and new
   bare registrations pin explicit rd1; the
   [_duck_fts] triple and the
   [fts_list] payload keep their shape).
   Re-registering with the same definition and
   tokenizer is idempotent, a different tokenizer
   is a different-definition error, and the old
   tokenizer-less create keeps an existing
   index's tokenizer.  Dropping an index drops
   its tokenizer row.  The sidecar magic is
   DUCKFTS4 (DUCKFTS5 since phase 215) and each saved index carries its
   tokenizer; the fingerprint includes the
   tokenizer, so a sidecar built under another
   tokenizer (or an old-magic DUCKFTS3 sidecar)
   is rebuilt, never trusted into wrong results.
   [fts_stats] gains a trailing tokenizer field;
   the thin client accepts the old six-field
   payload too.

   Differential fixture (test-side generation
   only, python3 sqlite3 3.45.1, no sqlite in
   product code): FTS5 [tokenize='porter
   unicode61 remove_diacritics 2'] over
   title/body/extra plus UNINDEXED id/note;
   hit set, order and bm25 score pinned at 1e-6
   relative tolerance, snippet/highlight text
   pinned exactly.  The corpus covers the suffix
   families (-ing/-ed/-es/-ational/-iveness/
   -fulness/-ation/-ator/-aliti/-iviti/-biliti
   shapes via relational/conditional/decisiveness/
   hopefulness/formalities/sensitivity/
   electricity), query/document stemming in both
   directions (running finds run, run finds
   running), prefix stemming, phrase/NEAR/column
   filter/initial-token composition, diacritic
   folding before stemming, and bm25 column
   weights.  CJK checks are duck expectations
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
      (Printf.sprintf "duck206-%d" (Unix.getpid ()))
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
   indexed, id/note present but not indexed ---- *)

let docs =
  [ ("p01", "running connections",
     "the runner runs quickly connecting relational databases",
     "searching", "n01");
    ("p02", "run", "connection pools connect connected nodes",
     "searched", "n02");
    ("p03", "relational algebra",
     "relations relate relating conditional conditions",
     "universities", "n03");
    ("p04", "university news",
     "generationally decisive decisiveness hopefulness",
     "formalize", "n04");
    ("p05", "searching engines",
     "searched engine searches indexing indexed", "running",
     "n05");
    ("p06", "happy ponies",
     "caresses cats agreed plastered motoring", "ties", "n06");
    ("p07", "café résumé", "naïve coordinated coordination",
     "cafés", "n07");
    ("p08", "adjustable defensible",
     "replacement adjustment dependent adoption", "allowance",
     "n08");
    ("p09", "vietnamization predication",
     "operator feudalism digitizer radical", "differently",
     "n09");
    ("p10", "electricity electrical",
     "formalities sensitivity sensibility", "hopeful", "n10");
    ("p11", "running", "running running", "run", "n11");
    ("p12", "run", "running", "runs", "n12") ]

let fixture =
  [
    ("run", [], [("p11", -0.564695869464); ("p12", -0.553249331569); ("p01", -0.375600463634); ("p02", -0.305525750269); ("p05", -0.288313031944)]);
    ("running", [], [("p11", -0.564695869464); ("p12", -0.553249331569); ("p01", -0.375600463634); ("p02", -0.305525750269); ("p05", -0.288313031944)]);
    ("runs", [], [("p11", -0.564695869464); ("p12", -0.553249331569); ("p01", -0.375600463634); ("p02", -0.305525750269); ("p05", -0.288313031944)]);
    ("runner", [], [("p01", -1.70169882531)]);
    ("runn*", [], [("p01", -1.70169882531)]);
    ("running*", [], [("p11", -0.564695869464); ("p12", -0.553249331569); ("p01", -0.441803423052); ("p02", -0.305525750269); ("p05", -0.288313031944)]);
    ("run*", [], [("p11", -0.564695869464); ("p12", -0.553249331569); ("p01", -0.441803423052); ("p02", -0.305525750269); ("p05", -0.288313031944)]);
    ("connect", [], [("p02", -2.23737587407); ("p01", -1.73790052604)]);
    ("connection", [], [("p02", -2.23737587407); ("p01", -1.73790052604)]);
    ("connections", [], [("p02", -2.23737587407); ("p01", -1.73790052604)]);
    ("connecting", [], [("p02", -2.23737587407); ("p01", -1.73790052604)]);
    ("connecti*", [], []);
    ("relational", [], [("p03", -2.35318207874); ("p01", -1.19893137556)]);
    ("relation", [], [("p03", -2.35318207874); ("p01", -1.19893137556)]);
    ("relations", [], [("p03", -2.35318207874); ("p01", -1.19893137556)]);
    ("relate", [], [("p03", -2.35318207874); ("p01", -1.19893137556)]);
    ("conditional", [], [("p03", -2.6620635089)]);
    ("condition", [], [("p03", -2.6620635089)]);
    ("university", [], [("p04", -1.41366535327); ("p03", -1.33402223478)]);
    ("universities", [], [("p04", -1.41366535327); ("p03", -1.33402223478)]);
    ("searching", [], [("p05", -1.50922678139); ("p02", -0.983625414736); ("p01", -0.834213959333)]);
    ("search", [], [("p05", -1.50922678139); ("p02", -0.983625414736); ("p01", -0.834213959333)]);
    ("searched", [], [("p05", -1.50922678139); ("p02", -0.983625414736); ("p01", -0.834213959333)]);
    ("search*", [], [("p05", -1.50922678139); ("p02", -0.983625414736); ("p01", -0.834213959333)]);
    ("sear*", [], [("p05", -1.50922678139); ("p02", -0.983625414736); ("p01", -0.834213959333)]);
    ("engine", [], [("p05", -2.6620635089)]);
    ("engines", [], [("p05", -2.6620635089)]);
    ("happy", [], [("p06", -1.89343953802)]);
    ("ponies", [], [("p06", -1.89343953802)]);
    ("pony", [], [("p06", -1.89343953802)]);
    ("caress", [], [("p06", -1.89343953802)]);
    ("cats", [], [("p06", -1.89343953802)]);
    ("agree", [], [("p06", -1.89343953802)]);
    ("plastered", [], [("p06", -1.89343953802)]);
    ("motoring", [], [("p06", -1.89343953802)]);
    ("cafe", [], [("p07", -2.89105821934)]);
    ("cafés", [], [("p07", -2.89105821934)]);
    ("resume", [], [("p07", -2.13387630475)]);
    ("naive", [], [("p07", -2.13387630475)]);
    ("coordinate", [], [("p07", -2.89105821934)]);
    ("coordination", [], [("p07", -2.89105821934)]);
    ("adjustable", [], [("p08", -2.7718393237)]);
    ("adjust", [], [("p08", -2.7718393237)]);
    ("replacement", [], [("p08", -2.00648070447)]);
    ("replace", [], [("p08", -2.00648070447)]);
    ("dependent", [], [("p08", -2.00648070447)]);
    ("depend", [], [("p08", -2.00648070447)]);
    ("adoption", [], [("p08", -2.00648070447)]);
    ("adopt", [], [("p08", -2.00648070447)]);
    ("decisive", [], [("p04", -2.7718393237)]);
    ("decisiveness", [], [("p04", -2.7718393237)]);
    ("hopefulness", [], [("p10", -1.50342188364); ("p04", -1.41366535327)]);
    ("hopeful", [], [("p10", -1.50342188364); ("p04", -1.41366535327)]);
    ("formalize", [], [("p10", -1.50342188364); ("p04", -1.41366535327)]);
    ("formalities", [], [("p10", -1.50342188364); ("p04", -1.41366535327)]);
    ("sensitivity", [], [("p10", -2.13387630475)]);
    ("sensitive", [], [("p10", -2.13387630475)]);
    ("electricity", [], [("p10", -2.89105821934)]);
    ("electrical", [], [("p10", -2.89105821934)]);
    ("news", [], [("p04", -2.00648070447)]);
    ("indexing", [], [("p05", -2.6620635089)]);
    ("indexed", [], [("p05", -2.6620635089)]);
    ("database", [], [("p01", -1.70169882531)]);
    ("databases", [], [("p01", -1.70169882531)]);
    ("title: running", [], [("p12", -0.823044286344); ("p11", -0.763186520064); ("p02", -0.626496397067); ("p01", -0.531332387386)]);
    ("body: connection", [], [("p02", -2.23737587407); ("p01", -1.19893137556)]);
    ("{title body}: searching", [], [("p05", -3.07864596639)]);
    ("note: running", [], []);
    ("extra: searched", [], [("p02", -1.41366535327); ("p01", -1.19893137556)]);
    ("^running", [], [("p12", -0.553249331569); ("p11", -0.534005876558); ("p02", -0.305525750269); ("p05", -0.288313031944); ("p01", -0.259116775545)]);
    ("^run", [], [("p12", -0.553249331569); ("p11", -0.534005876558); ("p02", -0.305525750269); ("p05", -0.288313031944); ("p01", -0.259116775545)]);
    ("title: ^running", [], [("p12", -0.823044286344); ("p11", -0.763186520064); ("p02", -0.626496397067); ("p01", -0.531332387386)]);
    ("\"running connections\"", [], [("p01", -1.70169882531)]);
    ("\"run connection\"", [], [("p01", -1.70169882531)]);
    ("\"connection pools\"", [], [("p02", -2.00648070447)]);
    ("\"connect pool\"", [], [("p02", -2.00648070447)]);
    ("NEAR(running connection, 5)", [], [("p01", -2.11350098967)]);
    ("NEAR(run connect, 5)", [], [("p01", -2.11350098967)]);
    ("running OR searching", [], [("p05", -1.79753981333); ("p02", -1.28915116501); ("p01", -1.20981442297); ("p11", -0.564695869464); ("p12", -0.553249331569)]);
    ("running NOT runner", [], [("p11", -0.564695869464); ("p12", -0.553249331569); ("p02", -0.305525750269); ("p05", -0.288313031944)]);
    ("relational university", [], [("p03", -3.68720431351)]);
    ("searching engines", [], [("p05", -4.17129029028)]);
    ("running", [10.0; 1.0; 1.0], [("p12", -0.644731504506); ("p11", -0.641235972252); ("p02", -0.607425082138); ("p01", -0.59412263311); ("p05", -0.288313031944)]);
    ("connection", [1.0; 10.0; 1.0], [("p02", -3.0325158592); ("p01", -2.74900096401)]);
    ("search", [1.0; 1.0; 10.0], [("p02", -1.95557575037); ("p01", -1.88833532342); ("p05", -1.50922678139)]);
  ]
let snippet_fixture =
  [
    ("running", -1, 5, [("p11", "[running] [running]"); ("p12", "[run]"); ("p01", "the runner [runs] quickly connecting..."); ("p02", "[run]"); ("p05", "[running]")]);
    ("running", 0, 5, [("p11", "[running]"); ("p12", "[run]"); ("p01", "[running] connections"); ("p02", "[run]"); ("p05", "searching engines")]);
    ("connection", 1, 5, [("p02", "[connection] pools [connect] [connected] nodes"); ("p01", "the runner runs quickly [connecting]...")]);
    ("searching", -1, 3, [("p05", "[searched] engine [searches]..."); ("p02", "[searched]"); ("p01", "[searching]")]);
    ("^running", 0, 5, [("p12", "[run]"); ("p11", "[running]"); ("p02", "[run]"); ("p05", "searching engines"); ("p01", "[running] connections")]);
    ("cafe", -1, 5, [("p07", "[café] résumé")]);
  ]
let highlight_fixture =
  [
    ("running", 0, [("p11", "[running]"); ("p12", "[run]"); ("p01", "[running] connections"); ("p02", "[run]"); ("p05", "searching engines")]);
    ("running", 1, [("p11", "[running] [running]"); ("p12", "[running]"); ("p01", "the runner [runs] quickly connecting relational databases"); ("p02", "connection pools connect connected nodes"); ("p05", "searched engine searches indexing indexed")]);
    ("connection", 1, [("p02", "[connection] pools [connect] [connected] nodes"); ("p01", "the runner runs quickly [connecting] relational databases")]);
    ("search", 2, [("p05", "running"); ("p02", "[searched]"); ("p01", "[searching]")]);
    ("cafe", 0, [("p07", "[café] résumé")]);
  ]

(* classic Porter stem pairs (sqlite 3.45.1
   fts5vocab probe of the same words) *)
let stem_fixture =
  [ ("running", "run"); ("runs", "run"); ("runner", "runner");
    ("connection", "connect"); ("connections", "connect");
    ("connected", "connect"); ("relational", "relat");
    ("conditional", "condit"); ("rational", "ration");
    ("valenci", "valenc"); ("hesitanci", "hesit");
    ("digitizer", "digit"); ("radicalli", "radic");
    ("differentli", "differ"); ("vileli", "vile");
    ("analogousli", "analog"); ("vietnamization", "vietnam");
    ("predication", "predic"); ("operator", "oper");
    ("feudalism", "feudal"); ("decisiveness", "decis");
    ("hopefulness", "hope"); ("callousness", "callous");
    ("formaliti", "formal"); ("sensitiviti", "sensit");
    ("sensibiliti", "sensibl"); ("triplicate", "triplic");
    ("formative", "form"); ("formalize", "formal");
    ("electriciti", "electr"); ("electrical", "electr");
    ("hopeful", "hope"); ("goodness", "good");
    ("revival", "reviv"); ("allowance", "allow");
    ("inference", "infer"); ("airliner", "airlin");
    ("gyroscopic", "gyroscop"); ("adjustable", "adjust");
    ("defensible", "defens"); ("irritant", "irrit");
    ("replacement", "replac"); ("adjustment", "adjust");
    ("dependent", "depend"); ("adoption", "adopt");
    ("homologou", "homolog"); ("communism", "commun");
    ("activate", "activ"); ("angulariti", "angular");
    ("homologous", "homolog"); ("effective", "effect");
    ("bowdlerize", "bowdler"); ("probate", "probat");
    ("rate", "rate"); ("cease", "ceas"); ("controll", "control");
    ("roll", "roll"); ("caresses", "caress");
    ("ponies", "poni"); ("ties", "ti"); ("caress", "caress");
    ("cats", "cat"); ("feed", "feed"); ("agreed", "agre");
    ("plastered", "plaster"); ("bled", "bled");
    ("motoring", "motor"); ("sing", "sing");
    ("conflated", "conflat"); ("troubled", "troubl");
    ("sized", "size"); ("hopping", "hop"); ("tanned", "tan");
    ("falling", "fall"); ("hissing", "hiss");
    ("fizzed", "fizz"); ("failing", "fail"); ("filing", "file");
    ("happy", "happi"); ("sky", "sky"); ("news", "new");
    ("early", "earli"); ("only", "onli"); ("sensibly", "sensibl");
    ("apology", "apolog"); ("geology", "geologi");
    ("ies", "ie"); ("sses", "sse"); ("eed", "e");
    ("universities", "univers"); ("university", "univers") ]

let () =
  let dir = tmpdir () in
  List.iter
    (fun (word, stem) ->
      check ("stem " ^ word) (Duck_fts.porter_stem word = stem))
    stem_fixture;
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
     Duck_fts.create_with_tokenizer db "docs_fts" "docs"
       "title,body,extra" "porter unicode61 remove_diacritics 2"
   with
   | Ok true -> ()
   | _ -> failwith "porter fts create");
  (match Duck_fts.create db "docs_plain" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "plain fts create");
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
  (* default tokenizer unchanged: no stemming *)
  check "plain running does not stem"
    (search_ids db_path db "docs_plain" "running"
     = [ "p11"; "p12"; "p05"; "p01" ]);
  check "plain connection does not stem"
    (search_ids db_path db "docs_plain" "connection" = [ "p02" ]);
  check "tokenizer_of porter rd2 explicit (phase215)"
    (match Duck_fts.tokenizer_of db "docs_fts" with
     | Ok tokenizer ->
         Duck_fts.string_of_tokenizer tokenizer
         = "porter unicode61 remove_diacritics 2"
     | Error _ -> false);
  check "tokenizer_of plain"
    (Duck_fts.tokenizer_of db "docs_plain"
     = Ok Duck_fts.Unicode61);
  check "stats tokenizer porter rd2 explicit (phase215)"
    (match Duck_fts.stats_embedded ~db_path db "docs_fts" with
     | Ok st ->
         Duck_fts.string_of_tokenizer st.Duck_fts.tokenizer
         = "porter unicode61 remove_diacritics 2"
     | Error _ -> false);
  check "stats tokenizer plain"
    (match Duck_fts.stats_embedded ~db_path db "docs_plain" with
     | Ok st -> st.Duck_fts.tokenizer = Duck_fts.Unicode61
     | Error _ -> false);
  (* registration semantics *)
  check "recreate same tokenizer idempotent"
    (Duck_fts.create_with_tokenizer db "docs_fts" "docs"
       "title,body,extra"
       "porter unicode61 remove_diacritics 2"
     = Ok false);
  check "recreate plain create keeps porter"
    (Duck_fts.create db "docs_fts" "docs" "title,body,extra"
     = Ok false);
  check "recreate different tokenizer refused"
    (match
       Duck_fts.create_with_tokenizer db "docs_fts" "docs"
         "title,body,extra" "unicode61"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "unknown tokenizer refused"
    (match
       Duck_fts.create_with_tokenizer db "bad_fts" "docs" "title"
         "foo"
     with
     | Error e -> e.Duck_db.message = "no such tokenizer: foo"
     | Ok _ -> false);
  check "porter ascii tokenizer refused"
    (match
       Duck_fts.create_with_tokenizer db "bad_fts" "docs" "title"
         "porter ascii"
     with
     | Error _ -> true
     | Ok _ -> false);
  (* phase 208 accepts rd 0/1; rd 3 stays refused *)
  check "remove_diacritics 3 refused"
    (match
       Duck_fts.create_with_tokenizer db "bad_fts" "docs" "title"
         "porter unicode61 remove_diacritics 3"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "spec forms parse (bare rd1 since phase215)"
    (Duck_fts.tokenizer_of_string "PORTER Unicode61"
     = Ok Duck_fts.Porter
     && Duck_fts.tokenizer_of_string "unicode61 remove_diacritics 1"
        = Ok Duck_fts.Unicode61
     && Duck_fts.tokenizer_of_string "porter" = Ok Duck_fts.Porter);
  (* sidecar: DUCKFTS5 (phase 215), tokenizer carried, foreign
     or old-magic sidecar rebuilt *)
  let sidecar = db_path ^ ".ftsidx" in
  check "sidecar written" (Sys.file_exists sidecar);
  let read_file path =
    let ic = open_in_bin path in
    let content = really_input_string ic (in_channel_length ic) in
    close_in ic;
    content
  in
  let raw = read_file sidecar in
  check "sidecar magic DUCKFTS6 (phase254)"
    (String.length raw >= 9 && String.sub raw 0 9 = "DUCKFTS6\n");
  check "sidecar loads (source=sidecar)"
    (match Duck_fts.stats_embedded ~db_path db "docs_fts" with
     | Ok st -> (st.Duck_fts.source = "sidecar"
        (* phase251: embedded manager cache *)
        || st.Duck_fts.source = "cache")
     | Error _ -> false);
  let write_file path content =
    let oc = open_out_bin path in
    output_string oc content;
    close_out oc
  in
  write_file sidecar
    ("DUCKFTS3\n" ^ String.sub raw 9 (String.length raw - 9));
  check "old-magic sidecar ignored (source=build)"
    (match Duck_fts.stats_embedded ~db_path db "docs_fts" with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "results correct after old sidecar rebuild"
    (search_ids db_path db "docs_fts" "running"
     = [ "p11"; "p12"; "p01"; "p02"; "p05" ]);
  (* a sidecar saved for the plain index under the
     porter index name must not be trusted: build a
     foreign db whose docs_fts is unicode61 over the
     same rows, transplant its sidecar, and require
     a rebuild with porter results *)
  let fpath = Filename.concat dir "foreign.duck" in
  let fdb = Duck_db.open_db () in
  must
    (Duck_db.create_table_classified fdb "docs"
       [ "id"; "title"; "body"; "extra"; "note" ]);
  List.iter
    (fun (id, title, body, extra, note) ->
      must
        (Duck_db.insert_classified fdb "docs"
           [ Duck_db.Text id; Duck_db.Text title;
             Duck_db.Text body; Duck_db.Text extra;
             Duck_db.Text note ]))
    docs;
  (match
     Duck_fts.create fdb "docs_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "foreign fts create");
  must (Duck_db.save_classified fdb fpath);
  ignore (search_ids fpath fdb "docs_fts" "running");
  write_file sidecar (read_file (fpath ^ ".ftsidx"));
  check "foreign-tokenizer sidecar rebuilt (source=build)"
    (match Duck_fts.stats_embedded ~db_path db "docs_fts" with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "porter results after foreign sidecar rebuild"
    (search_ids db_path db "docs_fts" "connection"
     = [ "p02"; "p01" ]);
  (* drop removes the tokenizer row: recreating the
     same name plain must not inherit porter *)
  check "drop porter index"
    (Duck_fts.drop db "docs_fts" = Ok 1);
  check "recreate plain after drop"
    (Duck_fts.create db "docs_fts" "docs" "title,body,extra"
     = Ok true
     && Duck_fts.tokenizer_of db "docs_fts"
        = Ok Duck_fts.Unicode61);
  (* ---- CJK composition (duck expectations) ---- *)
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
    [ ("c01", "搜索引擎优化", "数据库系统 running connections");
      ("c02", "数据库", "索引与查询优化 searched");
      ("c03", "英文搜索", "中文分词") ];
  (match
     Duck_fts.create_with_tokenizer cdb "docs_fts" "docs"
       "title,body" "porter"
   with
   | Ok true -> ()
   | _ -> failwith "cjk porter fts create");
  must (Duck_db.save_classified cdb cpath);
  let cids q = search_ids cpath cdb "docs_fts" q in
  check "CJK substring still hits under porter"
    (List.sort compare (cids "数据库") = [ "c01"; "c02" ]);
  check "CJK phrase still hits under porter"
    (cids "\"搜索引擎\"" = [ "c01" ]);
  check "Latin stems beside CJK" (cids "run" = [ "c01" ]);
  check "Latin query stems beside CJK"
    (cids "connection" = [ "c01" ]);
  check "mixed CJK+Latin implicit AND"
    (cids "数据库 running" = [ "c01" ]);
  check "CJK highlight under porter"
    (match
       Duck_fts.highlight_embedded ~db_path:cpath cdb "docs_fts"
         "搜索" 1000 0 "[" "]"
     with
     | Ok (_, hits) ->
         id_texts hits
         = [ ("c03", "英文[搜][搜索][索]");
           ("c01", "[搜][搜索][索]引擎优化") ]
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
  check "daemon fts_create porter"
    (match
       Duck_client.fts_create_columns_tokenizer call "docs_fts"
         "docs" [ "title"; "body"; "extra" ] "porter"
     with
     | Ok () -> true
     | Error _ -> false);
  let daemon_ids result =
    match result with
    | Ok hits -> List.map fst (id_scores hits)
    | Error _ -> [ "<err>" ]
  in
  check "daemon running stems"
    (daemon_ids
       (Duck_client.fts_bm25 call "docs_fts" "running" 1000)
     = [ "p11"; "p12"; "p01"; "p02"; "p05" ]);
  check "daemon connection stems"
    (daemon_ids
       (Duck_client.fts_bm25 call "docs_fts" "connection" 1000)
     = [ "p02"; "p01" ]);
  check "daemon snippet running"
    (match
       Duck_client.fts_snippet call "docs_fts" "running" 1000 (-1)
         "[" "]" "..." 5
     with
     | Ok hits ->
         id_texts hits
         = (match
              List.find_opt
                (fun (q, col, tok, _) ->
                  q = "running" && col = -1 && tok = 5)
                snippet_fixture
            with
            | Some (_, _, _, expected) -> expected
            | None -> [])
     | Error _ -> false);
  check "daemon stats tokenizer porter"
    (match Duck_client.fts_stats call "docs_fts" with
     | Ok st -> st.Duck_fts.tokenizer = Duck_fts.Porter
     | Error _ -> false);
  check "daemon recreate different tokenizer refused"
    (match
       Duck_client.fts_create_tokenizer call "docs_fts" "docs"
         "title,body,extra" "unicode61"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon unknown tokenizer refused"
    (match
       Duck_client.fts_create_tokenizer call "bad_fts" "docs"
         "title" "foo"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon fts_list shape unchanged"
    (Duck_client.fts_list call
     = Ok [ ("docs_fts", "docs", "title,body,extra") ]);
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase206: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
