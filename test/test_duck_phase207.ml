(* Phase 207: ascii and trigram tokenizers for
   the generic duck FTS (the phase-195/202/203/
   204/205/206 index), selectable at registration
   like porter: [Duck_fts.create_with_tokenizer] /
   daemon [fts_create] fourth argument / thin
   client.  The default stays unicode61 rd2 + CJK.

   [ascii] is sqlite's FTS5 ascii tokenizer,
   probed on 3.45.1: a token byte is an ASCII
   letter/digit or any byte >= 0x80 (so a
   non-ASCII run joins adjacent ASCII letters
   into one token, [café] and [中文test] are
   single tokens); only ASCII A-Z folds, so
   diacritics and non-ASCII case survive
   ([CAFÉ] folds to [cafÉ], never [cafe]);
   every other byte separates.  This differs
   from the task sketch "non-ASCII separates":
   sqlite keeps non-ASCII bytes as token bytes
   and duck follows sqlite.

   [trigram] is sqlite's FTS5 trigram tokenizer:
   every character counts, separators included,
   and tokens are the overlapping 3-character
   windows of the folded character stream
   (case folding is the unicode61 rd0 fold;
   [remove_diacritics 1/2] drops combining marks
   and folds with the rd2 table;
   [case_sensitive 1] keeps case and refuses
   remove_diacritics >= 1, as sqlite's
   constructor does).  Query semantics follow
   from tokenizing the query the same way, all
   probed: a word/phrase becomes a phrase of
   its trigrams, i.e. substring matching
   ([quick] hits [quickbrown], [uickbro] hits
   across the join); a term shorter than 3
   characters tokenizes to nothing and matches
   nothing (not an error; [qu OR quick] still
   hits, [qu AND quick] is empty, a zero-token
   NEAR leaf is dropped, [NEAR(qu)] is empty);
   a trailing [*] prefixes the last trigram,
   which for 3-character tokens is the same
   hit set as the plain term ([quick*] =
   [quick], [qu*] empty); [^], column filters,
   NEAR (distance in trigram positions) and
   bm25 (document length in trigram tokens)
   compose through the existing machinery.
   Snippet windows count trigram tokens and
   marks clip to the window, as sqlite's do
   ([the [qui]...] at 5 tokens).

   A bare word tokenizing to several tokens is
   a phrase under ascii/trigram ([foo_bar] is
   the phrase [foo bar], as in sqlite), and a
   zero-token word/phrase/[^term] is a
   never-matching leaf under every tokenizer
   (sqlite: [MATCH '_'] and [MATCH '"!!!"'] are
   empty, not errors; the phase-202 CJK
   implicit-AND expansion is unchanged).

   Accepted specs: [ascii], [trigram] with
   [case_sensitive 0/1] and
   [remove_diacritics 0/1/2] options in either
   order, plus the phase-206 unicode61/porter
   forms.  [porter ascii] / [porter trigram]
   (which sqlite accepts) are refused
   [unsupported fts tokenizer: porter ascii]
   style, as are other option shapes; an
   unknown name is [no such tokenizer: foo].
   The choice lives in [_duck_fts_tok] (absent
   row then = bare unicode61, legacy rd2 since
   phase 215), re-registering with a
   different tokenizer is a different-definition
   error, the tokenizer-less [create] keeps an
   existing tokenizer, [drop] removes the row,
   and the DUCKFTS4 (DUCKFTS5 since phase 215) sidecar fingerprint carries
   the tokenizer, so a foreign-tokenizer or
   old-magic sidecar is rebuilt, never trusted.

   Differential fixture (test-side generation
   only, python3 sqlite3 3.45.1, no sqlite in
   product code): FTS5 [tokenize='ascii'],
   ['trigram'], ['trigram case_sensitive 1']
   and ['trigram remove_diacritics 1'] over
   title/body/extra plus UNINDEXED id/note;
   hit set, order and bm25 pinned at 1e-6
   relative tolerance, snippet/highlight text
   pinned exactly.  Synthetic data only. *)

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
      (Printf.sprintf "duck207-%d" (Unix.getpid ()))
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

let docs =
  [ ("a01", "the quick brown fox",
     "jumps over the lazy dog", "searching", "n01");
    ("a02", "quickbrown", "lazy dog sleeps", "searched", "n02");
    ("a03", "Café NAÏVE résumé", "naïve café CAFÉ", "cafe",
     "n03");
    ("a04", "foo_bar baz", "foo bar foo x bar", "bar_foo",
     "n04");
    ("a05", "中文test 搜索引擎", "数据库系统 test中文", "中文",
     "n05");
    ("a06", "Hello HELLO hello", "world HELLO", "hello", "n06");
    ("a07", "ab abc abcd abcde", "xy xyz wxyz", "aaa aaaa",
     "n07");
    ("a08", "running connections", "runner runs", "run", "n08");
    ("a09", "a1 B2 c3", "x9y8 A1", "b2", "n09");
    ("a10", "", "empty title doc", "", "n10");
    ("a11", "quick", "quick quick", "quickly", "n11");
    ("a12", "éclair", "clair eclair", "é", "n12") ]

let ascii_fixture =
  [
    ("quick", [], [("a11", -2.43874489266); ("a01", -1.14413203094)]);
    ("qui", [], []);
    ("qui*", [], [("a11", -1.79923069775); ("a02", -1.08229356553); ("a01", -0.796084689236)]);
    ("quick*", [], [("a11", -1.79923069775); ("a02", -1.08229356553); ("a01", -0.796084689236)]);
    ("\"quick brown\"", [], [("a01", -1.62391957766)]);
    ("foo_bar", [], [("a04", -2.38392794938)]);
    ("\"foo bar\"", [], [("a04", -2.38392794938)]);
    ("café", [], [("a03", -2.69816418029)]);
    ("cafe", [], [("a03", -1.93017682048)]);
    ("CAFÉ", [], [("a03", -1.93017682048)]);
    ("naïve", [], [("a03", -1.93017682048)]);
    ("naive", [], []);
    ("résumé", [], [("a03", -1.93017682048)]);
    ("resume", [], []);
    ("中文test", [], [("a05", -2.20775218214)]);
    ("中文", [], [("a05", -2.20775218214)]);
    ("中文*", [], [("a05", -2.95811220123)]);
    ("test中文", [], [("a05", -2.20775218214)]);
    ("搜索引擎", [], [("a05", -2.20775218214)]);
    ("hello", [], [("a06", -3.62805664943)]);
    ("HELLO", [], [("a06", -3.62805664943)]);
    ("abc", [], [("a07", -1.71460381467)]);
    ("abcd", [], [("a07", -1.71460381467)]);
    ("a1", [], [("a09", -2.82216491709)]);
    ("A1", [], [("a09", -2.82216491709)]);
    ("b2", [], [("a09", -2.82216491709)]);
    ("running", [], [("a08", -2.20775218214)]);
    ("run", [], [("a08", -2.20775218214)]);
    ("^the", [], [("a01", -1.62391957766)]);
    ("^quick", [], [("a11", -3.10781984778)]);
    ("title: quick", [], [("a11", -1.67598106684); ("a01", -1.14413203094)]);
    ("{title body}: quick", [], [("a11", -2.43874489266); ("a01", -1.14413203094)]);
    ("note: quick", [], []);
    ("NEAR(quick brown, 2)", [], [("a01", -2.7680516086)]);
    ("NEAR(quick brown)", [], [("a01", -2.7680516086)]);
    ("quick OR lazy", [], [("a11", -2.43874489266); ("a01", -2.28826406187); ("a02", -1.55547110997)]);
    ("quick NOT brown", [], [("a11", -2.43874489266)]);
    ("quick brown", [], [("a01", -2.7680516086)]);
    ("_", [], []);
    ("\"!!!\"", [], []);
    ("éclair", [], [("a12", -2.37879754489)]);
    ("eclair", [], [("a12", -2.37879754489)]);
    ("searching", [], [("a01", -1.62391957766)]);
    ("search*", [], [("a02", -1.55547110997); ("a01", -1.14413203094)]);
    ("lazy dog", [], [("a02", -3.11094221993); ("a01", -2.28826406187)]);
    ("title: café", [], [("a03", -1.93017682048)]);
    ("extra: cafe", [], [("a03", -1.93017682048)]);
    ("quick", [10.0; 1.0; 1.0], [("a11", -2.94061372835); ("a01", -2.68480534035)]);
    ("hello", [1.0; 10.0; 1.0], [("a06", -4.13398155709)]);
  ]

let tri_fixture =
  [
    ("quick", [], [("a11", -1.78124253771); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("qui", [], [("a11", -1.78124253771); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("qu", [], []);
    ("q", [], []);
    ("qu*", [], []);
    ("quick*", [], [("a11", -1.78124253771); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("\"quick brown\"", [], [("a01", -1.5058292811)]);
    ("\"qu\"", [], []);
    ("\"he \"", [], [("a01", -2.25417288741)]);
    ("the", [], [("a01", -2.25417288741)]);
    ("^quick", [], [("a11", -2.40816393249); ("a02", -1.36940461731)]);
    ("^the", [], [("a01", -1.5058292811)]);
    ("^qu", [], []);
    ("title: quick", [], [("a11", -1.13639206852); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("{title body}: quick", [], [("a11", -1.67559545926); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("note: quick", [], []);
    ("NEAR(quick brown, 2)", [], [("a02", -2.32223350396)]);
    ("NEAR(quick brown)", [], [("a02", -2.32223350396); ("a01", -1.79912551651)]);
    ("NEAR(qu quick)", [], [("a11", -1.78124253771); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("NEAR(qu)", [], []);
    ("quick OR lazy", [], [("a02", -2.32223350396); ("a01", -1.79912551651); ("a11", -1.78124253771)]);
    ("qu OR quick", [], [("a11", -1.78124253771); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("qu AND quick", [], []);
    ("quick NOT qu", [], [("a11", -1.78124253771); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("abc", [], [("a07", -3.04339735268)]);
    ("abcd", [], [("a07", -2.62266532713)]);
    ("abcde", [], [("a07", -1.85382406504)]);
    ("bcde", [], [("a07", -1.85382406504)]);
    ("aaa", [], [("a07", -3.04339735268)]);
    ("aaaa", [], [("a07", -1.85382406504)]);
    ("hello", [], [("a06", -3.55334865359)]);
    ("café", [], [("a03", -3.04339735268)]);
    ("cafe", [], [("a03", -1.85382406504)]);
    ("caf", [], [("a03", -3.3087986495)]);
    ("搜索引擎", [], [("a05", -2.23210352043)]);
    ("中文", [], []);
    ("搜索引", [], [("a05", -2.23210352043)]);
    ("foo_bar", [], [("a04", -1.8828320336)]);
    ("\"foo bar\"", [], [("a04", -1.8828320336)]);
    ("\"o b\"", [], [("a04", -1.8828320336)]);
    ("lazy", [], [("a02", -1.36940461731); ("a01", -1.0609315494)]);
    ("searching", [], [("a01", -1.5058292811)]);
    ("earch", [], [("a02", -1.36940461731); ("a01", -1.0609315494)]);
    ("quickbrown", [], [("a02", -1.94365939215)]);
    ("uickbro", [], [("a02", -1.94365939215)]);
    ("title: ^quick", [], [("a11", -1.63322141836); ("a02", -1.36940461731)]);
    ("\"quick bro\"*", [], [("a01", -1.5058292811)]);
    ("_", [], []);
    ("\"!!!\"", [], []);
    ("quick", [10.0; 1.0; 1.0], [("a11", -2.04964562613); ("a02", -1.94308971394); ("a01", -1.83432592459)]);
    ("hello", [1.0; 1.0; 10.0], [("a06", -4.09891167807)]);
  ]

let cs_fixture =
  [
    ("hello", [], [("a06", -2.71130955475)]);
    ("HELLO", [], [("a06", -2.71130955475)]);
    ("Hello", [], [("a06", -1.94365939215)]);
    ("quick", [], [("a11", -1.78124253771); ("a02", -0.952828886645); ("a01", -0.738193967104)]);
    ("café", [], [("a03", -1.85382406504)]);
    ("CAFÉ", [], [("a03", -1.85382406504)]);
    ("Café", [], [("a03", -1.85382406504)]);
  ]

let rd_fixture =
  [
    ("cafe", [], [("a03", -3.30643908688)]);
    ("café", [], [("a03", -3.30643908688)]);
    ("naive", [], [("a03", -2.61970168778)]);
    ("naïve", [], [("a03", -2.61970168778)]);
    ("resume", [], [("a03", -1.85086398364)]);
    ("résumé", [], [("a03", -1.85086398364)]);
    ("eclair", [], [("a12", -3.17453003886)]);
    ("éclair", [], [("a12", -3.17453003886)]);
    ("hello", [], [("a06", -3.55138904556)]);
  ]

let ascii_snippet_fixture =
  [
    ("quick", -1, 5, [("a11", "[quick] [quick]"); ("a01", "the [quick] brown fox")]);
    ("café", -1, 5, [("a03", "[Café] NAÏVE résumé")]);
    ("hello", 0, 5, [("a06", "[Hello] [HELLO] [hello]")]);
    ("foo_bar", 1, 5, [("a04", "[foo bar] foo x bar")]);
  ]

let ascii_highlight_fixture =
  [
    ("quick", 0, [("a11", "[quick]"); ("a01", "the [quick] brown fox")]);
    ("café", 1, [("a03", "naïve [café] CAFÉ")]);
    ("hello", 0, [("a06", "[Hello] [HELLO] [hello]")]);
    ("中文test", 0, [("a05", "[中文test] 搜索引擎")]);
  ]

let tri_snippet_fixture =
  [
    ("quick", -1, 5, [("a11", "[quick] q..."); ("a02", "[quick]br..."); ("a01", "the [qui]...")]);
    ("abcd", -1, 5, [("a07", "... [abcd] a...")]);
    ("hello", -1, 5, [("a06", "[Hello] H...")]);
    ("café", -1, 5, [("a03", "[Café] NA...")]);
    ("搜索引擎", -1, 5, [("a05", "...st [搜索引擎]")]);
    ("quick", 0, 5, [("a11", "[quick]"); ("a02", "[quick]br..."); ("a01", "the [qui]...")]);
  ]

let tri_highlight_fixture =
  [
    ("quick", 0, [("a11", "[quick]"); ("a02", "[quick]brown"); ("a01", "the [quick] brown fox")]);
    ("quick", 1, [("a11", "[quick] [quick]"); ("a02", "lazy dog sleeps"); ("a01", "jumps over the lazy dog")]);
    ("abcd", 0, [("a07", "ab abc [abcd] [abcd]e")]);
    ("hello", 0, [("a06", "[Hello] [HELLO] [hello]")]);
    ("café", 1, [("a03", "naïve [café] [CAFÉ]")]);
    ("搜索引擎", 0, [("a05", "中文test [搜索引擎]")]);
  ]

let rd_highlight_fixture =
  [
    ("cafe", 1, [("a03", "naïve [café] [CAFÉ]")]);
    ("eclair", 0, [("a12", "[éclair]")]);
  ]

let run_fixture db_path db index label fixture =
  List.iter
    (fun (query, weights, expected) ->
      let got =
        match
          Duck_fts.search_embedded_weighted ~db_path db index
            query 1000 weights
        with
        | Ok (_, hits) -> id_scores hits
        | Error _ -> []
      in
      check
        (Printf.sprintf "%s fixture %s w=[%s]" label query
           (String.concat ","
              (List.map (Printf.sprintf "%g") weights)))
        (hits_match got expected))
    fixture

let run_snippets db_path db index label fixture =
  List.iter
    (fun (query, col, tokens, expected) ->
      let got =
        match
          Duck_fts.snippet_embedded ~db_path db index query 1000
            col "[" "]" "..." tokens
        with
        | Ok (_, hits) -> id_texts hits
        | Error _ -> []
      in
      check
        (Printf.sprintf "%s snippet %s col=%d tokens=%d" label
           query col tokens)
        (got = expected))
    fixture

let run_highlights db_path db index label fixture =
  List.iter
    (fun (query, col, expected) ->
      let got =
        match
          Duck_fts.highlight_embedded ~db_path db index query
            1000 col "[" "]"
        with
        | Ok (_, hits) -> id_texts hits
        | Error _ -> []
      in
      check
        (Printf.sprintf "%s highlight %s col=%d" label query col)
        (got = expected))
    fixture

let () =
  (* direct tokenization *)
  check "ascii tokenize"
    (Duck_fts.tokenize_with Duck_fts.Ascii
       "Café NAÏVE foo_bar a1!B2 中文test"
     = [ "café"; "naÏve"; "foo"; "bar"; "a1"; "b2";
         "中文test" ]);
  check "trigram tokenize"
    (Duck_fts.tokenize_with (Duck_fts.Trigram (false, 0))
       "AbC d"
     = [ "abc"; "bc "; "c d" ]);
  check "trigram case_sensitive tokenize"
    (Duck_fts.tokenize_with (Duck_fts.Trigram (true, 0)) "AbC d"
     = [ "AbC"; "bC "; "C d" ]);
  check "trigram rd1 tokenize"
    (Duck_fts.tokenize_with (Duck_fts.Trigram (false, 1))
       "caféx"
     = [ "caf"; "afe"; "fex" ]);
  check "trigram short tokenize empty"
    (Duck_fts.tokenize_with (Duck_fts.Trigram (false, 0)) "ab"
     = []);
  (* spec parsing *)
  check "spec ascii"
    (Duck_fts.tokenizer_of_string "ASCII" = Ok Duck_fts.Ascii);
  check "spec trigram"
    (Duck_fts.tokenizer_of_string "trigram"
     = Ok (Duck_fts.Trigram (false, 0)));
  check "spec trigram case_sensitive 1"
    (Duck_fts.tokenizer_of_string "trigram case_sensitive 1"
     = Ok (Duck_fts.Trigram (true, 0)));
  check "spec trigram options either order"
    (Duck_fts.tokenizer_of_string
       "trigram remove_diacritics 2 case_sensitive 0"
     = Ok (Duck_fts.Trigram (false, 2)));
  check "spec trigram explicit zeros normalize"
    (Duck_fts.tokenizer_of_string
       "trigram case_sensitive 0 remove_diacritics 0"
     = Ok (Duck_fts.Trigram (false, 0)));
  check "spec string roundtrip"
    (Duck_fts.string_of_tokenizer (Duck_fts.Trigram (true, 0))
     = "trigram case_sensitive 1"
     && Duck_fts.string_of_tokenizer
          (Duck_fts.Trigram (false, 1))
        = "trigram remove_diacritics 1"
     && Duck_fts.string_of_tokenizer Duck_fts.Ascii = "ascii");
  let refused spec =
    match Duck_fts.tokenizer_of_string spec with
    | Error _ -> true
    | Ok _ -> false
  in
  check "spec trigram cs1+rd1 refused"
    (refused "trigram case_sensitive 1 remove_diacritics 1");
  check "spec trigram case_sensitive 2 refused"
    (refused "trigram case_sensitive 2");
  check "spec trigram remove_diacritics 3 refused"
    (refused "trigram remove_diacritics 3");
  check "spec ascii option refused" (refused "ascii foo");
  check "spec porter ascii unsupported"
    (match Duck_fts.tokenizer_of_string "porter ascii" with
     | Error e ->
         e.Duck_db.message
         = "unsupported fts tokenizer: porter ascii"
     | Ok _ -> false);
  check "spec porter trigram unsupported"
    (match
       Duck_fts.tokenizer_of_string
         "porter trigram case_sensitive 1"
     with
     | Error e ->
         e.Duck_db.message
         = "unsupported fts tokenizer: porter trigram"
     | Ok _ -> false);
  check "spec unknown no such tokenizer"
    (match Duck_fts.tokenizer_of_string "foo" with
     | Error e -> e.Duck_db.message = "no such tokenizer: foo"
     | Ok _ -> false);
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
  let create index spec =
    match
      Duck_fts.create_with_tokenizer db index "docs"
        "title,body,extra" spec
    with
    | Ok true -> ()
    | _ -> failwith ("fts create " ^ index)
  in
  create "ascii_fts" "ascii";
  create "tri_fts" "trigram";
  create "cs_fts" "trigram case_sensitive 1";
  create "rd_fts" "trigram remove_diacritics 1";
  (match Duck_fts.create db "plain_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "plain fts create");
  must (Duck_db.save_classified db db_path);
  run_fixture db_path db "ascii_fts" "ascii" ascii_fixture;
  run_fixture db_path db "tri_fts" "trigram" tri_fixture;
  run_fixture db_path db "cs_fts" "trigram-cs" cs_fixture;
  run_fixture db_path db "rd_fts" "trigram-rd1" rd_fixture;
  run_snippets db_path db "ascii_fts" "ascii"
    ascii_snippet_fixture;
  run_highlights db_path db "ascii_fts" "ascii"
    ascii_highlight_fixture;
  run_snippets db_path db "tri_fts" "trigram"
    tri_snippet_fixture;
  run_highlights db_path db "tri_fts" "trigram"
    tri_highlight_fixture;
  run_highlights db_path db "rd_fts" "trigram-rd1"
    rd_highlight_fixture;
  (* default tokenizer unchanged *)
  check "plain cafe folds diacritic"
    (search_ids db_path db "plain_fts" "cafe" = [ "a03" ]);
  check "plain quick exact token"
    (search_ids db_path db "plain_fts" "quick"
     = [ "a11"; "a01" ]);
  check "tokenizer_of ascii"
    (Duck_fts.tokenizer_of db "ascii_fts" = Ok Duck_fts.Ascii);
  check "tokenizer_of trigram"
    (Duck_fts.tokenizer_of db "tri_fts"
     = Ok (Duck_fts.Trigram (false, 0)));
  check "tokenizer_of trigram cs"
    (Duck_fts.tokenizer_of db "cs_fts"
     = Ok (Duck_fts.Trigram (true, 0)));
  check "stats tokenizer trigram rd"
    (match Duck_fts.stats_embedded ~db_path db "rd_fts" with
     | Ok st ->
         st.Duck_fts.tokenizer = Duck_fts.Trigram (false, 1)
     | Error _ -> false);
  (* registration semantics *)
  check "recreate same ascii idempotent"
    (Duck_fts.create_with_tokenizer db "ascii_fts" "docs"
       "title,body,extra" "ascii"
     = Ok false);
  check "recreate plain create keeps trigram"
    (Duck_fts.create db "tri_fts" "docs" "title,body,extra"
     = Ok false);
  check "recreate different tokenizer refused"
    (match
       Duck_fts.create_with_tokenizer db "tri_fts" "docs"
         "title,body,extra" "ascii"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "recreate trigram cs variant refused"
    (match
       Duck_fts.create_with_tokenizer db "tri_fts" "docs"
         "title,body,extra" "trigram case_sensitive 1"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "porter ascii create refused"
    (match
       Duck_fts.create_with_tokenizer db "bad_fts" "docs" "title"
         "porter ascii"
     with
     | Error _ -> true
     | Ok _ -> false);
  (* sidecar: foreign-tokenizer transplant rebuilt *)
  let sidecar = db_path ^ ".ftsidx" in
  check "sidecar written" (Sys.file_exists sidecar);
  let read_file path =
    let ic = open_in_bin path in
    let content = really_input_string ic (in_channel_length ic) in
    close_in ic;
    content
  in
  let write_file path content =
    let oc = open_out_bin path in
    output_string oc content;
    close_out oc
  in
  let raw = read_file sidecar in
  check "sidecar magic DUCKFTS6 (phase254)"
    (String.length raw >= 9 && String.sub raw 0 9 = "DUCKFTS6\n");
  check "sidecar loads (source=sidecar)"
    (match Duck_fts.stats_embedded ~db_path db "tri_fts" with
     | Ok st -> (st.Duck_fts.source = "sidecar"
        (* phase251: embedded manager cache *)
        || st.Duck_fts.source = "cache")
     | Error _ -> false);
  write_file sidecar
    ("DUCKFTS3\n" ^ String.sub raw 9 (String.length raw - 9));
  check "old-magic sidecar ignored (source=build)"
    (match Duck_fts.stats_embedded ~db_path db "tri_fts" with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "trigram results after old sidecar rebuild"
    (search_ids db_path db "tri_fts" "quick"
     = [ "a11"; "a02"; "a01" ]);
  (* foreign db whose tri_fts is ascii over the same
     rows; its sidecar must not be trusted *)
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
     Duck_fts.create_with_tokenizer fdb "tri_fts" "docs"
       "title,body,extra" "ascii"
   with
   | Ok true -> ()
   | _ -> failwith "foreign fts create");
  must (Duck_db.save_classified fdb fpath);
  ignore (search_ids fpath fdb "tri_fts" "quick");
  write_file sidecar (read_file (fpath ^ ".ftsidx"));
  check "foreign-tokenizer sidecar rebuilt (source=build)"
    (match Duck_fts.stats_embedded ~db_path db "tri_fts" with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "trigram substring after foreign sidecar rebuild"
    (search_ids db_path db "tri_fts" "uickbro" = [ "a02" ]);
  (* drop removes the tokenizer row *)
  check "drop trigram index" (Duck_fts.drop db "tri_fts" = Ok 1);
  check "recreate plain after drop"
    (Duck_fts.create db "tri_fts" "docs" "title,body,extra"
     = Ok true
     && Duck_fts.tokenizer_of db "tri_fts"
        = Ok Duck_fts.Unicode61);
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
  check "daemon fts_create ascii"
    (match
       Duck_client.fts_create_columns_tokenizer call "ascii_fts"
         "docs" [ "title"; "body"; "extra" ] "ascii"
     with
     | Ok () -> true
     | Error _ -> false);
  check "daemon fts_create trigram cs"
    (match
       Duck_client.fts_create_tokenizer call "tri_fts" "docs"
         "title,body,extra" "trigram case_sensitive 1"
     with
     | Ok () -> true
     | Error _ -> false);
  let daemon_ids result =
    match result with
    | Ok hits -> List.map fst (id_scores hits)
    | Error _ -> [ "<err>" ]
  in
  check "daemon ascii quick exact"
    (daemon_ids
       (Duck_client.fts_bm25 call "ascii_fts" "quick" 1000)
     = [ "a11"; "a01" ]);
  check "daemon trigram quick substring"
    (daemon_ids
       (Duck_client.fts_bm25 call "tri_fts" "quick" 1000)
     = [ "a11"; "a02"; "a01" ]);
  check "daemon trigram HELLO case sensitive"
    (daemon_ids
       (Duck_client.fts_bm25 call "tri_fts" "HELLO" 1000)
     = [ "a06" ]);
  check "daemon trigram short term empty"
    (daemon_ids (Duck_client.fts_bm25 call "tri_fts" "qu" 1000)
     = []);
  check "daemon snippet trigram quick"
    (match
       Duck_client.fts_snippet call "tri_fts" "quick" 1000 (-1)
         "[" "]" "..." 5
     with
     | Ok hits ->
         id_texts hits
         = (match
              List.find_opt
                (fun (q, col, tok, _) ->
                  q = "quick" && col = -1 && tok = 5)
                tri_snippet_fixture
            with
            | Some (_, _, _, expected) -> expected
            | None -> [])
     | Error _ -> false);
  check "daemon stats tokenizer ascii"
    (match Duck_client.fts_stats call "ascii_fts" with
     | Ok st -> st.Duck_fts.tokenizer = Duck_fts.Ascii
     | Error _ -> false);
  check "daemon stats tokenizer trigram cs"
    (match Duck_client.fts_stats call "tri_fts" with
     | Ok st ->
         st.Duck_fts.tokenizer = Duck_fts.Trigram (true, 0)
     | Error _ -> false);
  check "daemon recreate different tokenizer refused"
    (match
       Duck_client.fts_create_tokenizer call "tri_fts" "docs"
         "title,body,extra" "trigram"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon porter trigram refused"
    (match
       Duck_client.fts_create_tokenizer call "bad_fts" "docs"
         "title" "porter trigram"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon fts_list shape unchanged"
    (match Duck_client.fts_list call with
     | Ok entries -> List.length entries = 2
     | Error _ -> false);
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase207: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
