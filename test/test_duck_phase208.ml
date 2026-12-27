(* Phase 208: unicode61 tokenizer options for the
   generic duck FTS (the phase-195/202/203/204/
   205/206/207 index): [remove_diacritics 0/1]
   (the duck default then stayed
   remove_diacritics 2, phase 202 -- sqlite's
   own bare [unicode61] defaults to 1; phase
   215 aligns the bare default to rd1 and the
   plain-index checks below follow it),
   [categories '...'] and [tokenchars '...']
   (plus the sibling [separators '...']), alone
   and combined, in any option order, with and
   without [porter], selectable at registration
   like porter/ascii/trigram: [create_with_
   tokenizer] / daemon [fts_create] fourth
   argument / thin client.

   Semantics probed on sqlite 3.45.1 FTS5 and
   reusing the phase-66/75 tables in
   [Sqlite_file] ([fts_fold_cp] per rd value,
   [fts_unicode61_is_token] for categories and
   tokenchars/separators overrides):
   - rd0 keeps diacritics (precomposed and
     combining marks stay in the token), case
     folding still applies ([CAFÉ] = [café],
     never [cafe]);
   - rd1 removes diacritics over the Latin-1 /
     Latin Extended range sqlite's table covers
     ([ā ą ő ş] fold, Vietnamese [ế] and Greek
     [ά] do not), combining marks drop;
   - categories entries are two characters
     ([L*], [Lu], [Co]); a listed codepoint is
     a token character iff its category matches
     an entry, an unlisted codepoint (most of
     Cn/Co interiors, Han) is a token character
     iff the entry list is non-empty
     ([categories ''] makes everything a
     separator); entries naming no listed
     category ([XX], [l*], [LC]) are accepted
     and match nothing listed; a word longer
     than two characters truncates to its first
     two ([L*foo] = [L*]); a one-character word
     or a bad subcategory ([Lx], [LL]) is a
     constructor error;
   - tokenchars/separators groups override per
     exact codepoint in argument order, later
     groups winning, whatever categories say;
     repeated remove_diacritics/categories are
     last-wins; option names are case-insensitive,
     category entries and override characters are
     not; values must be single-quoted, as in
     sqlite's tokenize directive;
   - a standalone combining mark starts a token
     only when its category (Mn) is in the
     categories set; under rd >= 1 that token is
     the empty term (sqlite indexes it, [MATCH
     '"<mark>"'] hits it, a zero-token query like
     [_] still matches nothing), under rd0 the
     mark itself is the token;
   - porter composes ([porter unicode61
     remove_diacritics 0], porter with categories
     /tokenchars): folding/classification first,
     stemming byte-wise on the resulting token.

   CJK layer (duck, no sqlite counterpart): a
   CJK codepoint classified as a token character
   still emits unigram/bigram tokens, so under
   [categories 'L* N*'] (Han is unlisted in
   sqlite's category table, hence a token
   character there too) substring search still
   hits inside a run where sqlite holds one
   whole-run token; [categories ''] and a
   [separators] group naming a CJK character do
   cut the run; [tokenchars '-'] does not join
   CJK segments into one token ([中文-搜索]
   tokenizes as the CJK segments around a [-]
   word token, so the quoted phrase hits and
   [中文] still hits, unlike sqlite).

   The choice lives in [_duck_fts_tok] as the
   canonical spec string (absent row then =
   unicode61 rd2; since phase 215 that is the
   legacy form and new bare registrations pin
   explicit rd1), re-registering with a
   different tokenizer is a different-definition
   error (the same spec in another option order
   is the same tokenizer), the tokenizer-less
   [create] keeps an existing tokenizer, [drop]
   removes the row, and the DUCKFTS4 (DUCKFTS5 since phase 215) sidecar
   fingerprint carries the canonical spec, so a
   sidecar built under other options is rebuilt,
   never trusted.

   Differential fixture (test-side generation
   only, python3 sqlite3 3.45.1, no sqlite in
   product code): FTS5 tokenize specs with
   explicit remove_diacritics (so sqlite's rd1
   default never enters) over title/body/extra
   plus UNINDEXED id/note; hit set, order and
   bm25 pinned at 1e-6 relative tolerance,
   snippet/highlight text pinned exactly.
   Fixture documents are CJK-free (the duck CJK
   layer has no sqlite counterpart); CJK checks
   are duck expectations on a separate index.
   Synthetic data only. *)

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
      (Printf.sprintf "duck208-%d" (Unix.getpid ()))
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
  [ ("a01", "Café CAFÉ cafe", "naïve résumé naive", "cafe", "n01");
    ("a02", "Tiếng Việt ế", "tieng viet e", "ế", "n02");
    ("a03", "ābols ąžuolas ősz", "abols azuolas osz", "ā", "n03");
    ("a04", "foo-bar_baz qux123", "foo bar baz qux 123",
     "foo-bar", "n04");
    ("a05", "running connections", "runner runs connect", "run",
     "n05");
    ("a06", "e\204\129clair a\204\128", "clair eclair",
     "\204\129", "n06");
    ("a07", "\238\128\128z \205\184x private", "z x \238\128\128",
     "\238\128\128", "n07");
    ("a08", "İstanbul ısparta", "istanbul isparta", "ı", "n08");
    ("a09", "Hello HELLO hello123", "world hello", "hello", "n09");
    ("a10", "", "empty title doc", "", "n10");
    ("a11", "x \204\129 y", "mark here", "y", "n11");
    ("a12", "don't e-mail x@y", "don t e mail", "e-mail", "n12") ]

let rd0_fixture =
  [
    ("café", [], [("a01", -2.76187379968)]);
    ("café", [10.0; 1.0; 1.0], [("a01", -4.21853635206)]);
    ("cafe", [], [("a01", -2.76187379968)]);
    ("CAFÉ", [], [("a01", -2.76187379968)]);
    ("naïve", [], [("a01", -1.99605355901)]);
    ("naive", [], [("a01", -1.99605355901)]);
    ("résumé", [], [("a01", -1.99605355901)]);
    ("resume", [], []);
    ("ế", [], [("a02", -2.76187379968)]);
    ("e", [], [("a12", -1.92511338758); ("a02", -1.4063189112)]);
    ("tiếng", [], [("a02", -1.99605355901)]);
    ("tieng", [], [("a02", -1.99605355901)]);
    ("ā", [], [("a03", -1.99605355901)]);
    ("a", [], []);
    ("abols", [], [("a03", -1.99605355901)]);
    ("ābols", [], [("a03", -1.99605355901)]);
    ("\"éclair\"", [], [("a06", -2.43540230433)]);
    ("éclair", [], []);
    ("eclair", [], [("a06", -2.43540230433)]);
    ("istanbul", [], [("a08", -2.26893176708)]);
    ("İstanbul", [], [("a08", -2.26893176708)]);
    ("ısparta", [], [("a08", -2.26893176708)]);
    ("isparta", [], [("a08", -2.26893176708)]);
    ("hello", [], [("a09", -3.50774187082)]);
    ("HELLO", [], [("a09", -3.50774187082)]);
    ("title: café", [], [("a01", -2.76187379968)]);
    ("extra: cafe", [], [("a01", -1.99605355901)]);
    ("^café", [], [("a01", -1.99605355901)]);
    ("café OR naive", [], [("a01", -4.75792735868)]);
    ("café NOT cafe", [], []);
    ("NEAR(café cafe)", [], [("a01", -4.75792735868)]);
    ("caf*", [], [("a01", -3.41745680837)]);
    ("qux123", [], [("a04", -1.60902701615)]);
    ("foo", [], [("a04", -2.80949231346)]);
  ]
let rd0_highlight_fixture =
  [
    ("café", 0, [("a01", "[Café] [CAFÉ] cafe")]);
  ]
let rd0_snippet_fixture =
  [
    ("café", 0, 5, [("a01", "[Café] [CAFÉ] cafe")]);
    ("café", -1, 5, [("a01", "[Café] [CAFÉ] cafe")]);
  ]
let rd1_fixture =
  [
    ("café", [], [("a01", -3.41745680837)]);
    ("café", [10.0; 1.0; 1.0], [("a01", -4.30812055944)]);
    ("cafe", [], [("a01", -3.41745680837)]);
    ("naive", [], [("a01", -2.76187379968)]);
    ("resume", [], [("a01", -1.99605355901)]);
    ("ế", [], [("a02", -2.76187379968)]);
    ("e", [], [("a12", -1.92511338758); ("a02", -1.4063189112)]);
    ("tiếng", [], [("a02", -1.99605355901)]);
    ("tieng", [], [("a02", -1.99605355901)]);
    ("ā", [], [("a06", -1.71586193241); ("a03", -1.4063189112)]);
    ("a", [], [("a06", -1.71586193241); ("a03", -1.4063189112)]);
    ("abols", [], [("a03", -2.76187379968)]);
    ("ābols", [], [("a03", -2.76187379968)]);
    ("azuolas", [], [("a03", -2.76187379968)]);
    ("ąžuolas", [], [("a03", -2.76187379968)]);
    ("osz", [], [("a03", -2.76187379968)]);
    ("ősz", [], [("a03", -2.76187379968)]);
    ("\"éclair\"", [], [("a06", -3.15573256336)]);
    ("eclair", [], [("a06", -3.15573256336)]);
    ("istanbul", [], [("a08", -3.01253125376)]);
    ("ısparta", [], [("a08", -2.26893176708)]);
    ("isparta", [], [("a08", -2.26893176708)]);
    ("hello", [], [("a09", -3.50774187082)]);
    ("title: ế", [], [("a02", -1.99605355901)]);
    ("^tiếng", [], [("a02", -1.99605355901)]);
    ("ế OR e", [], [("a02", -4.16819271087); ("a12", -1.92511338758)]);
    ("NEAR(tiếng việt)", [], [("a02", -3.99210711802)]);
  ]
let rd1_highlight_fixture =
  [
    ("ế", 0, [("a02", "Tiếng Việt [ế]")]);
  ]
let rd1_snippet_fixture =
  [
    ("ế", 0, 5, [("a02", "Tiếng Việt [ế]")]);
    ("cafe", -1, 5, [("a01", "[Café] [CAFÉ] [cafe]")]);
  ]
let cat_fixture =
  [
    ("cafe", [], [("a01", -3.40174149604)]);
    ("cafe", [10.0; 1.0; 1.0], [("a01", -4.3048856179)]);
    ("qux123", [], [("a04", -1.58732488064)]);
    ("qux", [], [("a04", -1.58732488064)]);
    ("123", [], [("a04", -1.58732488064)]);
    ("foo", [], [("a04", -2.78731211099)]);
    ("bar", [], [("a04", -2.78731211099)]);
    ("hello123", [], [("a09", -2.10306220649)]);
    ("hello", [], [("a09", -3.49354261587)]);
    ("private", [], [("a07", -2.24922096987)]);
    ("z", [], [("a07", -2.99510658713)]);
    ("x", [], [("a07", -1.10262256916); ("a11", -1.10262256916); ("a12", -0.741764273797)]);
    ("\"\"", [], []);
    ("\"͸\"", [], []);
    ("title: qux123", [], [("a04", -1.58732488064)]);
    ("{title body}: foo", [], [("a04", -2.34425847564)]);
    ("note: foo", [], []);
    ("^foo", [], [("a04", -2.78731211099)]);
    ("foo OR hello", [], [("a09", -3.49354261587); ("a04", -2.78731211099)]);
    ("foo NOT bar", [], []);
    ("NEAR(foo bar, 1)", [], [("a04", -5.57462422198)]);
  ]
let cat_highlight_fixture =
  [
    ("qux123", 0, [("a04", "foo-bar_baz [qux123]")]);
  ]
let cat_snippet_fixture =
  [
    ("qux123", 0, 5, [("a04", "foo-bar_baz [qux123]")]);
    ("cafe", -1, 5, [("a01", "[Café] [CAFÉ] [cafe]")]);
  ]
let catco_fixture =
  [
    ("\"\"", [], [("a07", -0.953434093612)]);
    ("\"\"", [10.0; 1.0; 1.0], [("a07", -2.32786505973)]);
    ("\"͸\"", [], [("a07", -0.370342168593)]);
    ("z", [], []);
    ("private", [], []);
    ("cafe", [], []);
    ("\"z\"", [], [("a07", -0.953434093612)]);
  ]
let catco_highlight_fixture =
  [
    ("\"\"", 0, [("a07", "[]z ͸x private")]);
  ]
let catco_snippet_fixture =
  [
    ("\"\"", 0, 5, [("a07", "[]z ͸x private")]);
  ]
let catxx_fixture =
  [
    ("\"͸\"", [], [("a07", -0.370342168593)]);
    ("\"͸\"", [10.0; 1.0; 1.0], [("a07", -2.12376314691)]);
    ("\"\"", [], []);
    ("cafe", [], []);
    ("z", [], []);
  ]
let tok_fixture =
  [
    ("\"foo-bar_baz\"", [], [("a04", -1.82754495921)]);
    ("\"foo-bar_baz\"", [10.0; 1.0; 1.0], [("a04", -3.91297610895)]);
    ("foo", [], [("a04", -1.82754495921)]);
    ("\"foo-bar\"", [], [("a04", -1.82754495921)]);
    ("foo*", [], [("a04", -3.01963628031)]);
    ("\"foo-\"*", [], [("a04", -2.59625738121)]);
    ("qux123", [], [("a04", -1.82754495921)]);
    ("cafe", [], [("a01", -3.37689543329)]);
    ("\"e-mail\"", [], [("a12", -2.39633167913)]);
    ("e", [], [("a02", -2.19859746214); ("a12", -1.15225764804)]);
    ("\"don't\"", [], [("a12", -2.39633167913)]);
    ("title: \"foo-bar_baz\"", [], [("a04", -1.82754495921)]);
    ("^\"foo-bar_baz\"", [], [("a04", -1.82754495921)]);
    ("foo OR cafe", [], [("a01", -3.37689543329); ("a04", -1.82754495921)]);
    ("\"foo-bar_baz\" NOT qux123", [], []);
    ("NEAR(\"foo-bar_baz\" qux123)", [], [("a04", -3.65508991841)]);
  ]
let tok_highlight_fixture =
  [
    ("\"foo-bar_baz\"", 0, [("a04", "[foo-bar_baz] qux123")]);
  ]
let tok_snippet_fixture =
  [
    ("\"foo-bar_baz\"", 0, 5, [("a04", "[foo-bar_baz] qux123")]);
    ("cafe", -1, 5, [("a01", "[Café] [CAFÉ] [cafe]")]);
  ]
let combo_fixture =
  [
    ("\"foo-bar\"", [], [("a04", -2.57273486054)]);
    ("\"foo-bar\"", [10.0; 1.0; 1.0], [("a04", -3.94859608548)]);
    ("foo", [], [("a04", -1.80432011869)]);
    ("baz", [], [("a04", -2.57273486054)]);
    ("qux", [], [("a04", -2.57273486054)]);
    ("qux123", [], [("a04", -2.57273486054)]);
    ("123", [], []);
    ("café", [], [("a01", -2.68684383998)]);
    ("cafe", [], [("a01", -2.68684383998)]);
    ("\"e-mail\"", [], [("a12", -2.37131741586)]);
    ("hello", [], [("a09", -3.62102321804)]);
    ("title: \"foo-bar\"", [], [("a04", -1.80432011869)]);
    ("^\"foo-bar\"", [], [("a04", -2.57273486054)]);
  ]
let combo_highlight_fixture =
  [
    ("\"foo-bar\"", 0, [("a04", "[foo-bar]_baz qux123")]);
  ]
let combo_snippet_fixture =
  [
    ("\"foo-bar\"", 0, 5, [("a04", "[foo-bar]_baz qux123")]);
  ]
let porter0_fixture =
  [
    ("running", [], [("a05", -3.27090528465)]);
    ("running", [10.0; 1.0; 1.0], [("a05", -4.10173019677)]);
    ("run", [], [("a05", -3.27090528465)]);
    ("connection", [], [("a05", -2.8817622122)]);
    ("connections", [], [("a05", -2.8817622122)]);
    ("connect", [], [("a05", -2.8817622122)]);
    ("café", [], [("a01", -2.76187379968)]);
    ("cafe", [], [("a01", -2.76187379968)]);
    ("naïve", [], [("a01", -1.99605355901)]);
    ("naive", [], [("a01", -1.99605355901)]);
    ("runner", [], [("a05", -2.12376314691)]);
    ("runs", [], [("a05", -3.27090528465)]);
    ("title: running", [], [("a05", -2.12376314691)]);
    ("^running", [], [("a05", -2.8817622122)]);
    ("running OR café", [], [("a05", -3.27090528465); ("a01", -2.76187379968)]);
    ("runn*", [], [("a05", -2.12376314691)]);
    ("NEAR(running connections)", [], [("a05", -5.7635244244)]);
  ]
let porter0_highlight_fixture =
  [
    ("running", 0, [("a05", "[running] connections")]);
  ]
let porter0_snippet_fixture =
  [
    ("running", 0, 5, [("a05", "[running] connections")]);
    ("café", -1, 5, [("a01", "[Café] [CAFÉ] cafe")]);
  ]
let portertok_fixture =
  [
    ("\"foo-bar\"", [], [("a04", -2.57273486054)]);
    ("\"foo-bar\"", [10.0; 1.0; 1.0], [("a04", -3.94859608548)]);
    ("foo", [], [("a04", -1.80432011869)]);
    ("running", [], [("a05", -3.21023785592)]);
    ("run", [], [("a05", -3.21023785592)]);
    ("cafe", [], [("a01", -3.35941707336)]);
    ("qux", [], [("a04", -2.57273486054)]);
    ("123", [], []);
    ("\"e-mail\"", [], [("a12", -2.37131741586)]);
    ("connection", [], [("a05", -2.81154480033)]);
  ]
let portertok_highlight_fixture =
  [
    ("running", 0, [("a05", "[running] connections")]);
  ]
let portertok_snippet_fixture =
  [
    ("running", 0, 5, [("a05", "[running] connections")]);
  ]
let mn_fixture =
  [
    ("\"́\"", [], [("a06", -1.59168915441); ("a11", -1.48906083878)]);
    ("\"́\"", [10.0; 1.0; 1.0], [("a11", -2.83913136591); ("a06", -1.59168915441)]);
    ("\"́\"*", [], [("a12", -1.89376191773e-06); ("a04", -1.88564608875e-06); ("a01", -1.86509274874e-06); ("a02", -1.86509274874e-06); ("a03", -1.86509274874e-06); ("a05", -1.85386666667e-06); ("a09", -1.85386666667e-06); ("a11", -1.85386666667e-06); ("a06", -1.83837529088e-06); ("a07", -1.83837529088e-06); ("a08", -1.83837529088e-06); ("a10", -1.77891504606e-06)]);
    ("_", [], []);
    ("\"!!!\"", [], []);
    ("x", [], [("a07", -1.10749400557); ("a11", -1.03608543686); ("a12", -0.747069783355)]);
    ("y", [], [("a11", -2.0236729452); ("a12", -1.07368786266)]);
    ("eclair", [], [("a06", -3.00390393685)]);
    ("cafe", [], [("a01", -3.40968051007)]);
    ("title: \"́\"", [], [("a11", -2.1134930087)]);
    ("x OR cafe", [], [("a01", -3.40968051007); ("a07", -1.10749400557); ("a11", -1.03608543686); ("a12", -0.747069783355)]);
  ]
let mn_highlight_fixture =
  [
    ("\"́\"", 0, [("a06", "éclair à"); ("a11", "x [́] y")]);
    ("eclair", 0, [("a06", "[éclair] à")]);
  ]
let mn_snippet_fixture =
  [
    ("\"́\"", 0, 5, [("a06", "éclair à"); ("a11", "x [́] y")]);
    ("eclair", 0, 5, [("a06", "[éclair] à")]);
  ]
let sep_fixture =
  [
    ("\"hello\"", [], [("a09", -3.40771120911)]);
    ("\"hello\"", [10.0; 1.0; 1.0], [("a09", -4.23839575578)]);
    ("ll", [], [("a09", -3.40771120911)]);
    ("h", [], [("a09", -2.4009018674); ("a11", -1.69741180411)]);
    ("\"world\"", [], [("a09", -1.98280541592)]);
    ("wrld", [], []);
    ("\"cafe\"", [], [("a01", -2.68331750897)]);
    ("cf", [], []);
    ("\"banana\"", [], []);
    ("bnn", [], []);
  ]
let sep_highlight_fixture =
  [
    ("\"hello\"", 0, [("a09", "[Hell]o HELLO [hell]o123")]);
  ]
let sep_snippet_fixture =
  [
    ("\"hello\"", 0, 5, [("a09", "[Hell]o HELLO [hell]...")]);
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

let tok_of spec =
  match Duck_fts.tokenizer_of_string spec with
  | Ok tokenizer -> tokenizer
  | Error e -> failwith (spec ^ ": " ^ e.Duck_db.message)

let tokenize_spec spec text =
  Duck_fts.tokenize_with (tok_of spec) text

let () =
  (* direct tokenization *)
  check "rd0 tokenize keeps diacritics, folds case"
    (tokenize_spec "unicode61 remove_diacritics 0"
       "Café CAFÉ cafe e\204\129clair"
     = [ "café"; "café"; "cafe"; "e\204\129clair" ]);
  check "rd1 tokenize latin folds, vietnamese kept"
    (tokenize_spec "unicode61 remove_diacritics 1" "ā ą ő ế é ά"
     = [ "a"; "a"; "o"; "ế"; "e"; "ά" ]);
  check "rd2 tokenize folds vietnamese"
    (tokenize_spec "unicode61 remove_diacritics 2" "ế ā"
     = [ "e"; "a" ]);
  check "categories L* tokenize"
    (tokenize_spec
       "unicode61 remove_diacritics 2 categories 'L*'"
       "qux123 foo_bar"
     = [ "qux"; "foo"; "bar" ]);
  check "categories Co tokenize unlisted too"
    (tokenize_spec
       "unicode61 remove_diacritics 2 categories 'Co'"
       "\238\128\128z \205\184"
     = [ "\238\128\128"; "\205\184" ]);
  check "categories empty tokenize nothing"
    (tokenize_spec
       "unicode61 remove_diacritics 2 categories ''" "abc 123"
     = []);
  check "tokenchars tokenize"
    (tokenize_spec
       "unicode61 remove_diacritics 2 tokenchars '-_'"
       "foo-bar_baz qux"
     = [ "foo-bar_baz"; "qux" ]);
  check "combo any order tokenize"
    (tokenize_spec
       "unicode61 tokenchars '-' categories 'L*' \
        remove_diacritics 0"
       "foo-bar café qux123"
     = [ "foo-bar"; "café"; "qux" ]);
  check "mn empty term tokenize"
    (tokenize_spec
       "unicode61 remove_diacritics 2 categories 'L* Mn'"
       "x \204\129 y"
     = [ "x"; ""; "y" ]);
  check "mn rd0 mark tokenize"
    (tokenize_spec
       "unicode61 remove_diacritics 0 categories 'Mn'"
       "a \204\129 b"
     = [ "\204\129" ]);
  check "separators tokenize"
    (tokenize_spec
       "unicode61 remove_diacritics 2 separators 'aeiou'"
       "banana"
     = [ "b"; "n"; "n" ]);
  check "porter rd0 tokenize"
    (tokenize_spec "porter unicode61 remove_diacritics 0"
       "running café connections"
     = [ "run"; "café"; "connect" ]);
  check "tokenchars space tokenize"
    (tokenize_spec
       "unicode61 remove_diacritics 2 tokenchars ' '"
       "baz qux a"
     = [ "baz qux a" ]);
  (* spec parsing / canonical form *)
  check "spec bare unicode61 is rd1 default (phase215)"
    (Duck_fts.tokenizer_of_string "unicode61"
     = Ok Duck_fts.Unicode61
     && Duck_fts.tokenizer_of_string
          "unicode61 remove_diacritics 1"
        = Ok Duck_fts.Unicode61);
  check "spec porter rd1 plain (phase215)"
    (Duck_fts.tokenizer_of_string
       "porter unicode61 remove_diacritics 1"
     = Ok Duck_fts.Porter);
  check "spec rd0 constructor"
    (match tok_of "unicode61 remove_diacritics 0" with
     | Duck_fts.Unicode61_opts (false, _) -> true
     | _ -> false);
  check "spec porter rd0 constructor"
    (match tok_of "porter unicode61 remove_diacritics 0" with
     | Duck_fts.Unicode61_opts (true, _) -> true
     | _ -> false);
  check "spec option order canonical equal"
    (tok_of
       "unicode61 remove_diacritics 0 categories 'L*' \
        tokenchars '-'"
     = tok_of
         "unicode61 tokenchars '-' categories 'L*' \
          remove_diacritics 0");
  check "spec canonical string roundtrip"
    (let spec =
       "porter unicode61 remove_diacritics 0 categories \
        'L* N*' tokenchars '-_' separators 'x'"
     in
     Duck_fts.string_of_tokenizer (tok_of spec) = spec
     && tok_of (Duck_fts.string_of_tokenizer (tok_of spec))
        = tok_of spec);
  check "spec repeated rd last wins"
    (tok_of
       "unicode61 remove_diacritics 0 remove_diacritics 1"
     = tok_of "unicode61 remove_diacritics 1");
  check "spec repeated categories last wins"
    (tok_of
       "unicode61 categories 'L*' categories 'N*'"
     = tok_of "unicode61 categories 'N*'");
  check "spec tokenchars accumulate"
    (tokenize_spec
       "unicode61 tokenchars '-' tokenchars '_'" "foo-bar_baz"
     = [ "foo-bar_baz" ]);
  check "spec later separators win"
    (tokenize_spec
       "unicode61 tokenchars '-' separators '-'" "foo-bar"
     = [ "foo"; "bar" ]
     && tokenize_spec
          "unicode61 separators '-' tokenchars '-'" "foo-bar"
        = [ "foo-bar" ]);
  check "spec option names case-insensitive"
    (tok_of "UNICODE61 Categories 'L*' TOKENCHARS '-'"
     = tok_of "unicode61 categories 'L*' tokenchars '-'");
  check "spec categories entry truncates"
    (tok_of "unicode61 categories 'L*foo'"
     = tok_of "unicode61 categories 'L*'");
  check "spec categories XX accepted"
    (tokenize_spec "unicode61 categories 'XX'" "abc \205\184"
     = [ "\205\184" ]);
  check "spec categories l* accepted no listed match"
    (tokenize_spec "unicode61 categories 'l*'" "abc" = []);
  check "spec empty tokenchars normalizes plain"
    (Duck_fts.tokenizer_of_string "unicode61 tokenchars ''"
     = Ok Duck_fts.Unicode61);
  let refused spec =
    match Duck_fts.tokenizer_of_string spec with
    | Error e ->
        e.Duck_db.message = "error in tokenizer constructor"
    | Ok _ -> false
  in
  check "spec rd3 refused"
    (refused "unicode61 remove_diacritics 3");
  check "spec rd01 refused"
    (refused "unicode61 remove_diacritics 01");
  check "spec rd missing value refused"
    (refused "unicode61 remove_diacritics");
  check "spec unknown option refused"
    (refused "unicode61 foo 1");
  check "spec categories one char refused"
    (refused "unicode61 categories 'L'");
  check "spec categories bad subcat refused"
    (refused "unicode61 categories 'Lx'"
     && refused "unicode61 categories 'LL'");
  check "spec categories unquoted refused"
    (refused "unicode61 categories L*");
  check "spec categories double-quoted refused"
    (refused "unicode61 categories \"L*\"");
  check "spec tokenchars unquoted refused"
    (refused "unicode61 tokenchars -_");
  check "spec tokenchars trailing junk refused"
    (refused "unicode61 tokenchars '-'x");
  check "spec categories unterminated refused"
    (refused "unicode61 categories 'L*");
  check "spec porter rd3 refused"
    (refused "porter unicode61 remove_diacritics 3");
  check "spec unknown no such tokenizer"
    (match Duck_fts.tokenizer_of_string "foo" with
     | Error e -> e.Duck_db.message = "no such tokenizer: foo"
     | Ok _ -> false);
  check "spec porter ascii still unsupported"
    (match Duck_fts.tokenizer_of_string "porter ascii" with
     | Error e ->
         e.Duck_db.message
         = "unsupported fts tokenizer: porter ascii"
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
  create "rd0_fts" "unicode61 remove_diacritics 0";
  create "rd1_fts" "unicode61 remove_diacritics 1";
  create "cat_fts"
    "unicode61 remove_diacritics 2 categories 'L* N*'";
  create "catco_fts"
    "unicode61 remove_diacritics 2 categories 'Co'";
  create "catxx_fts"
    "unicode61 remove_diacritics 2 categories 'XX'";
  create "tok_fts"
    "unicode61 remove_diacritics 2 tokenchars '-_'";
  create "combo_fts"
    "unicode61 remove_diacritics 0 categories 'L*' \
     tokenchars '-'";
  create "porter0_fts" "porter unicode61 remove_diacritics 0";
  create "portertok_fts"
    "porter unicode61 remove_diacritics 2 categories 'L*' \
     tokenchars '-'";
  create "mn_fts"
    "unicode61 remove_diacritics 2 categories 'L* Mn'";
  create "sep_fts"
    "unicode61 remove_diacritics 2 separators 'aeiou'";
  (match Duck_fts.create db "plain_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "plain fts create");
  must (Duck_db.save_classified db db_path);
  run_fixture db_path db "rd0_fts" "rd0" rd0_fixture;
  run_fixture db_path db "rd1_fts" "rd1" rd1_fixture;
  run_fixture db_path db "cat_fts" "cat" cat_fixture;
  run_fixture db_path db "catco_fts" "catco" catco_fixture;
  run_fixture db_path db "catxx_fts" "catxx" catxx_fixture;
  run_fixture db_path db "tok_fts" "tok" tok_fixture;
  run_fixture db_path db "combo_fts" "combo" combo_fixture;
  run_fixture db_path db "porter0_fts" "porter0" porter0_fixture;
  run_fixture db_path db "portertok_fts" "portertok"
    portertok_fixture;
  run_fixture db_path db "mn_fts" "mn" mn_fixture;
  run_fixture db_path db "sep_fts" "sep" sep_fixture;
  run_highlights db_path db "rd0_fts" "rd0" rd0_highlight_fixture;
  run_snippets db_path db "rd0_fts" "rd0" rd0_snippet_fixture;
  run_highlights db_path db "rd1_fts" "rd1" rd1_highlight_fixture;
  run_snippets db_path db "rd1_fts" "rd1" rd1_snippet_fixture;
  run_highlights db_path db "cat_fts" "cat" cat_highlight_fixture;
  run_snippets db_path db "cat_fts" "cat" cat_snippet_fixture;
  run_highlights db_path db "catco_fts" "catco"
    catco_highlight_fixture;
  run_snippets db_path db "catco_fts" "catco"
    catco_snippet_fixture;
  run_highlights db_path db "tok_fts" "tok" tok_highlight_fixture;
  run_snippets db_path db "tok_fts" "tok" tok_snippet_fixture;
  run_highlights db_path db "combo_fts" "combo"
    combo_highlight_fixture;
  run_snippets db_path db "combo_fts" "combo"
    combo_snippet_fixture;
  run_highlights db_path db "porter0_fts" "porter0"
    porter0_highlight_fixture;
  run_snippets db_path db "porter0_fts" "porter0"
    porter0_snippet_fixture;
  run_highlights db_path db "portertok_fts" "portertok"
    portertok_highlight_fixture;
  run_snippets db_path db "portertok_fts" "portertok"
    portertok_snippet_fixture;
  run_highlights db_path db "mn_fts" "mn" mn_highlight_fixture;
  run_snippets db_path db "mn_fts" "mn" mn_snippet_fixture;
  run_highlights db_path db "sep_fts" "sep" sep_highlight_fixture;
  run_snippets db_path db "sep_fts" "sep" sep_snippet_fixture;
  (* default tokenizer unchanged *)
  check "plain cafe folds diacritic"
    (search_ids db_path db "plain_fts" "cafe" = [ "a01" ]);
  check "plain vietnamese kept rd1 (phase215)"
    (search_ids db_path db "plain_fts" "ế" = [ "a02" ]
     && search_ids db_path db "plain_fts" "e"
        = [ "a12"; "a02" ]);
  check "tokenizer_of rd0"
    (Duck_fts.tokenizer_of db "rd0_fts"
     = Ok (tok_of "unicode61 remove_diacritics 0"));
  check "tokenizer_of combo canonical"
    (match Duck_fts.tokenizer_of db "combo_fts" with
     | Ok tokenizer ->
         Duck_fts.string_of_tokenizer tokenizer
         = "unicode61 remove_diacritics 0 categories 'L*' \
            tokenchars '-'"
     | Error _ -> false);
  check "stats tokenizer tok"
    (match Duck_fts.stats_embedded ~db_path db "tok_fts" with
     | Ok st ->
         st.Duck_fts.tokenizer
         = tok_of "unicode61 remove_diacritics 2 tokenchars '-_'"
     | Error _ -> false);
  (* side registry holds the canonical spec *)
  check "registry spec row"
    (match Duck_db.select_all_classified db "_duck_fts_tok" with
     | Ok rows ->
         List.exists
           (function
             | [ Duck_db.Text "combo_fts"; Duck_db.Text spec ] ->
                 spec
                 = "unicode61 remove_diacritics 0 categories \
                    'L*' tokenchars '-'"
             | _ -> false)
           rows
     | Error _ -> false);
  (* registration semantics *)
  check "recreate same combo other order idempotent"
    (Duck_fts.create_with_tokenizer db "combo_fts" "docs"
       "title,body,extra"
       "unicode61 tokenchars '-' categories 'L*' \
        remove_diacritics 0"
     = Ok false);
  check "recreate plain create keeps rd0"
    (Duck_fts.create db "rd0_fts" "docs" "title,body,extra"
     = Ok false);
  check "recreate rd1 over rd0 refused"
    (match
       Duck_fts.create_with_tokenizer db "rd0_fts" "docs"
         "title,body,extra" "unicode61 remove_diacritics 1"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "recreate categories variant refused"
    (match
       Duck_fts.create_with_tokenizer db "cat_fts" "docs"
         "title,body,extra"
         "unicode61 remove_diacritics 2 categories 'L*'"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "bad categories create refused"
    (match
       Duck_fts.create_with_tokenizer db "bad_fts" "docs" "title"
         "unicode61 categories 'Lx'"
     with
     | Error _ -> true
     | Ok _ -> false);
  (* sidecar: foreign-options transplant rebuilt *)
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
    (match Duck_fts.stats_embedded ~db_path db "rd0_fts" with
     | Ok st -> (st.Duck_fts.source = "sidecar"
        (* phase251: embedded manager cache *)
        || st.Duck_fts.source = "cache")
     | Error _ -> false);
  (* foreign db whose rd0_fts is rd1 over the same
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
     Duck_fts.create_with_tokenizer fdb "rd0_fts" "docs"
       "title,body,extra" "unicode61 remove_diacritics 1"
   with
   | Ok true -> ()
   | _ -> failwith "foreign fts create");
  must (Duck_db.save_classified fdb fpath);
  ignore (search_ids fpath fdb "rd0_fts" "cafe");
  write_file sidecar (read_file (fpath ^ ".ftsidx"));
  check "foreign-options sidecar rebuilt (source=build)"
    (match Duck_fts.stats_embedded ~db_path db "rd0_fts" with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "rd0 results after foreign sidecar rebuild"
    (search_ids db_path db "rd0_fts" "resume" = []);
  (* drop removes the tokenizer row *)
  check "drop rd0 index" (Duck_fts.drop db "rd0_fts" = Ok 1);
  check "recreate plain after drop"
    (Duck_fts.create db "rd0_fts" "docs" "title,body,extra"
     = Ok true
     && Duck_fts.tokenizer_of db "rd0_fts"
        = Ok Duck_fts.Unicode61);
  (* ---- CJK duck expectations ---- *)
  let cpath = Filename.concat dir "cjk.duck" in
  let cdb = Duck_db.open_db () in
  must
    (Duck_db.create_table_classified cdb "docs"
       [ "id"; "title"; "body"; "extra"; "note" ]);
  List.iter
    (fun (id, title, body, extra, note) ->
      must
        (Duck_db.insert_classified cdb "docs"
           [ Duck_db.Text id; Duck_db.Text title;
             Duck_db.Text body; Duck_db.Text extra;
             Duck_db.Text note ]))
    [ ("c01", "搜索引擎 test", "数据库系统", "搜索", "n1");
      ("c02", "中文-搜索", "中文 搜索", "中文", "n2");
      ("c03", "café 搜索", "cafe", "café", "n3") ];
  let ccreate index spec =
    match
      Duck_fts.create_with_tokenizer cdb index "docs"
        "title,body,extra" spec
    with
    | Ok true -> ()
    | _ -> failwith ("cjk fts create " ^ index)
  in
  ccreate "cjk_rd0" "unicode61 remove_diacritics 0";
  ccreate "cjk_cat"
    "unicode61 remove_diacritics 2 categories 'L* N*'";
  ccreate "cjk_none"
    "unicode61 remove_diacritics 2 categories ''";
  ccreate "cjk_tok"
    "unicode61 remove_diacritics 2 tokenchars '-'";
  ccreate "cjk_sep"
    "unicode61 remove_diacritics 2 separators '搜'";
  must (Duck_db.save_classified cdb cpath);
  check "cjk rd0 substring"
    (search_ids cpath cdb "cjk_rd0" "搜索" = [ "c03"; "c02"; "c01" ]
     || List.sort compare
          (search_ids cpath cdb "cjk_rd0" "搜索")
        = [ "c01"; "c02"; "c03" ]);
  check "cjk rd0 cafe not folded"
    (search_ids cpath cdb "cjk_rd0" "cafe" = [ "c03" ]
     && search_ids cpath cdb "cjk_rd0" "café" = [ "c03" ]);
  check "cjk categories L* N* substring duck"
    (List.sort compare (search_ids cpath cdb "cjk_cat" "搜索")
     = [ "c01"; "c02"; "c03" ]);
  check "cjk categories empty no tokens"
    (search_ids cpath cdb "cjk_none" "搜索" = []
     && search_ids cpath cdb "cjk_none" "test" = []);
  check "cjk tokenchars hyphen phrase duck"
    (search_ids cpath cdb "cjk_tok" "\"中文-搜索\"" = [ "c02" ]
     && List.mem "c02" (search_ids cpath cdb "cjk_tok" "中文"));
  check "cjk separators cuts run duck"
    (List.mem "c01" (search_ids cpath cdb "cjk_sep" "索引")
     && search_ids cpath cdb "cjk_sep" "搜" = []
     && search_ids cpath cdb "cjk_sep" "\"搜索引擎\""
        = [ "c01" ]);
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
  check "daemon fts_create rd0"
    (match
       Duck_client.fts_create_columns_tokenizer call "rd0_fts"
         "docs" [ "title"; "body"; "extra" ]
         "unicode61 remove_diacritics 0"
     with
     | Ok () -> true
     | Error _ -> false);
  check "daemon fts_create combo"
    (match
       Duck_client.fts_create_tokenizer call "combo_fts" "docs"
         "title,body,extra"
         "unicode61 remove_diacritics 0 categories 'L*' \
          tokenchars '-'"
     with
     | Ok () -> true
     | Error _ -> false);
  let daemon_ids result =
    match result with
    | Ok hits -> List.map fst (id_scores hits)
    | Error _ -> [ "<err>" ]
  in
  check "daemon rd0 resume empty"
    (daemon_ids
       (Duck_client.fts_bm25 call "rd0_fts" "resume" 1000)
     = []);
  check "daemon rd0 café hits"
    (daemon_ids
       (Duck_client.fts_bm25 call "rd0_fts" "café" 1000)
     = [ "a01" ]);
  check "daemon combo foo-bar phrase"
    (daemon_ids
       (Duck_client.fts_bm25 call "combo_fts" "\"foo-bar\"" 1000)
     = [ "a04" ]);
  check "daemon stats tokenizer combo"
    (match Duck_client.fts_stats call "combo_fts" with
     | Ok st ->
         st.Duck_fts.tokenizer
         = tok_of
             "unicode61 remove_diacritics 0 categories 'L*' \
              tokenchars '-'"
     | Error _ -> false);
  check "daemon recreate different options refused"
    (match
       Duck_client.fts_create_tokenizer call "rd0_fts" "docs"
         "title,body,extra" "unicode61 remove_diacritics 1"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon bad categories refused"
    (match
       Duck_client.fts_create_tokenizer call "bad_fts" "docs"
         "title" "unicode61 categories 'Lx'"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon highlight rd0 café"
    (match
       Duck_client.fts_highlight call "rd0_fts" "café" 1000 0
         "[" "]"
     with
     | Ok hits ->
         id_texts hits = [ ("a01", "[Café] [CAFÉ] cafe") ]
     | Error _ -> false);
  check "daemon fts_list shape unchanged"
    (match Duck_client.fts_list call with
     | Ok entries -> List.length entries = 2
     | Error _ -> false);
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase208: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
