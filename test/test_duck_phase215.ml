(* Phase 215: bare unicode61 (and bare porter)
   remove_diacritics default aligns with sqlite:
   rd1, not the phase-202 duck rd2.  Probed on
   sqlite 3.45.1 FTS5 (test-side only): tokenize=
   'unicode61', 'porter' and 'porter unicode61'
   all fold exactly like explicit
   remove_diacritics 1 ([ā] folds, Vietnamese
   [ế]/[hồ] and Greek [ά] stay, combining marks
   drop); only explicit remove_diacritics 2 folds
   [ế] to [e].  Categories/tokenchars/separators
   without an explicit rd likewise take rd1, as
   sqlite's constructor does.  Explicit rd0/1/2,
   ascii and trigram are unchanged, and the CJK
   unigram/bigram layer is unchanged (duck
   expectation, no sqlite counterpart).

   Migration (keep-old): an index registered
   before this phase keeps its rd2 semantics.
   The pre-215 registry forms are unambiguous
   under the new grammar because new code never
   writes them: an absent [_duck_fts_tok] row
   (pre-206 / bare / explicit-rd2 registration)
   reads as explicit [unicode61
   remove_diacritics 2], and a [porter] row
   (pre-215 bare/explicit-rd2 porter) reads as
   [porter unicode61 remove_diacritics 2].
   New bare registrations store an explicit rd1
   row ([unicode61 remove_diacritics 1] /
   [porter unicode61 remove_diacritics 1]) so
   they can never be confused with the legacy
   forms; stats/canonical strings still read
   [unicode61] / [porter], while a legacy index
   reports its explicit rd2 canonical string.
   Re-registering a legacy index with the bare
   (rd1) spec is a different-definition error,
   with explicit rd2 it is idempotent, the
   tokenizer-less create keeps rd2, and drop +
   recreate is the explicit migration to rd1.
   The sidecar magic moves DUCKFTS4 -> DUCKFTS5
   and the fingerprint tokenizer version moves
   with it, so a pre-215 sidecar (whose
   [unicode61]/[porter] saved strings meant rd2)
   is ignored and rebuilt under whichever
   semantics the registry now resolves to, never
   trusted into wrong results.

   Differential fixture (test-side generation
   only, python3 sqlite3 3.45.1, no sqlite in
   product code): bare unicode61 / explicit
   rd0 / explicit rd2 / bare porter / porter
   rd2 / categories-without-rd / tokenchars-
   without-rd over title/body/extra plus
   UNINDEXED id/note, 13 CJK-free documents;
   hit set, order and bm25 pinned at 1e-6
   relative tolerance, snippet/highlight text
   pinned exactly.  Explicit rd1 and porter
   unicode61 are pinned equal to the bare forms
   (sqlite generates identical fixture rows for
   them).  Synthetic data only. *)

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
      (Printf.sprintf "duck215-%d" (Unix.getpid ()))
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

let search_scores db_path db index query =
  match Duck_fts.search_embedded ~db_path db index query 1000 with
  | Ok (_, hits) -> id_scores hits
  | Error _ -> [ ("<err>", 0.0) ]

let search_ids db_path db index query =
  List.map fst (search_scores db_path db index query)

let docs =
  [ ("d01", "Tiếng Việt ế", "tieng viet e", "ế", "n01");
    ("d02", "Café CAFÉ cafe", "naïve résumé naive", "cafe",
     "n02");
    ("d03", "ābols ąžuolas ősz", "abols azuolas osz", "ā",
     "n03");
    ("d04", "hồ chí minh", "ho chi minh", "hồ", "n04");
    ("d05", "running connections", "runner runs connect",
     "run", "n05");
    ("d06", "e\204\129clair a\204\128", "clair eclair",
     "\204\129", "n06");
    ("d07", "İstanbul ısparta", "istanbul isparta", "ı",
     "n07");
    ("d08", "άlpha αθήνα", "alpha athina", "ά", "n08");
    ("d09", "ñandú über señor", "nandu uber senor", "ñ",
     "n09");
    ("d10", "ﬀect straße", "ffect strasse", "ﬀ", "n10");
    ("d11", "plain english words", "nothing accented here",
     "plain", "n11");
    ("d12", "", "empty title doc", "", "n12");
    ("d13", "foo-bar_baz qux123", "foo bar baz qux 123",
     "foo-bar", "n13") ]

let bare_fixture =
  [
    ("ế", [], [("d01", -2.817531410520927)]);
    ("e", [], [("d01", -2.0183277892673948)]);
    ("tiếng", [], [("d01", -2.0183277892673948)]);
    ("tieng", [], [("d01", -2.0183277892673948)]);
    ("cafe", [], [("d02", -3.513072637385925)]);
    ("café", [], [("d02", -3.513072637385925)]);
    ("resume", [], [("d02", -2.0183277892673948)]);
    ("ā", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("a", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("hồ", [], [("d04", -2.817531410520927)]);
    ("ho", [], [("d04", -2.0183277892673948)]);
    ("running", [], [("d05", -2.1528829752185543)]);
    ("run", [], [("d05", -2.1528829752185543)]);
    ("éclair", [], [("d06", -3.2417928970472434)]);
    ("eclair", [], [("d06", -3.2417928970472434)]);
    ("istanbul", [], [("d07", -3.086854265938368)]);
    ("ısparta", [], [("d07", -2.306660330591308)]);
    ("άlpha", [], [("d08", -2.306660330591308)]);
    ("alpha", [], [("d08", -2.306660330591308)]);
    ("nandu", [], [("d09", -2.817531410520927)]);
    ("uber", [], [("d09", -2.817531410520927)]);
    ("straße", [], [("d10", -2.306660330591308)]);
    ("strasse", [], [("d10", -2.306660330591308)]);
    ("ﬀect", [], [("d10", -2.306660330591308)]);
    ("title: ế", [], [("d01", -2.0183277892673948)]);
    ("^tiếng", [], [("d01", -2.0183277892673948)]);
    ("\"tiếng việt\"", [], [("d01", -2.0183277892673948)]);
    ("caf*", [], [("d02", -3.513072637385925)]);
    ("ế OR e", [], [("d01", -4.835859199788322)]);
    ("NEAR(tiếng việt)", [], [("d01", -4.0366555785347895)]);
    ("\"foo-bar\"", [], [("d13", -2.8623557738701235)]);
    ("qux123", [], [("d13", -1.6146622314139158)]);
    ("cafe", [10.0; 1.0; 1.0], [("d02", -4.475301783079835)]);
    ("ế", [10.0; 1.0; 1.0], [("d01", -4.167810452927616)]);
  ]
let bare_highlight_fixture =
  [
    ("ế", 0, [("d01", "Tiếng Việt [ế]")]);
    ("e", 0, [("d01", "Tiếng Việt ế")]);
    ("cafe", 0, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 0, [("d05", "[running] connections")]);
    ("tiếng", 0, [("d01", "[Tiếng] Việt ế")]);
    ("\"foo-bar\"", 0, [("d13", "[foo-bar]_baz qux123")]);
  ]
let bare_snippet_fixture =
  [
    ("ế", 0, 5, [("d01", "Tiếng Việt [ế]")]);
    ("cafe", -1, 5, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 1, 5, [("d05", "runner runs connect")]);
  ]
let rd0_fixture =
  [
    ("ế", [], [("d01", -2.817531410520927)]);
    ("e", [], [("d01", -2.0183277892673948)]);
    ("tiếng", [], [("d01", -2.0183277892673948)]);
    ("tieng", [], [("d01", -2.0183277892673948)]);
    ("cafe", [], [("d02", -2.817531410520927)]);
    ("café", [], [("d02", -2.817531410520927)]);
    ("resume", [], []);
    ("ā", [], [("d03", -2.0183277892673948)]);
    ("a", [], []);
    ("hồ", [], [("d04", -2.817531410520927)]);
    ("ho", [], [("d04", -2.0183277892673948)]);
    ("running", [], [("d05", -2.1528829752185543)]);
    ("run", [], [("d05", -2.1528829752185543)]);
    ("éclair", [], []);
    ("eclair", [], [("d06", -2.4840957406367936)]);
    ("istanbul", [], [("d07", -2.306660330591308)]);
    ("ısparta", [], [("d07", -2.306660330591308)]);
    ("άlpha", [], [("d08", -2.306660330591308)]);
    ("alpha", [], [("d08", -2.306660330591308)]);
    ("nandu", [], [("d09", -2.0183277892673948)]);
    ("uber", [], [("d09", -2.0183277892673948)]);
    ("straße", [], [("d10", -2.306660330591308)]);
    ("strasse", [], [("d10", -2.306660330591308)]);
    ("ﬀect", [], [("d10", -2.306660330591308)]);
    ("title: ế", [], [("d01", -2.0183277892673948)]);
    ("^tiếng", [], [("d01", -2.0183277892673948)]);
    ("\"tiếng việt\"", [], [("d01", -2.0183277892673948)]);
    ("caf*", [], [("d02", -3.513072637385925)]);
    ("ế OR e", [], [("d01", -4.835859199788322)]);
    ("NEAR(tiếng việt)", [], [("d01", -4.0366555785347895)]);
    ("\"foo-bar\"", [], [("d13", -2.8623557738701235)]);
    ("qux123", [], [("d13", -1.6146622314139158)]);
  ]
let rd2_fixture =
  [
    ("ế", [], [("d01", -3.2459704652135417)]);
    ("e", [], [("d01", -3.2459704652135417)]);
    ("tiếng", [], [("d01", -2.817531410520927)]);
    ("tieng", [], [("d01", -2.817531410520927)]);
    ("cafe", [], [("d02", -3.513072637385925)]);
    ("café", [], [("d02", -3.513072637385925)]);
    ("resume", [], [("d02", -2.0183277892673948)]);
    ("ā", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("a", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("hồ", [], [("d04", -3.2459704652135417)]);
    ("ho", [], [("d04", -3.2459704652135417)]);
    ("running", [], [("d05", -2.1528829752185543)]);
    ("run", [], [("d05", -2.1528829752185543)]);
    ("éclair", [], [("d06", -3.2417928970472434)]);
    ("eclair", [], [("d06", -3.2417928970472434)]);
    ("istanbul", [], [("d07", -3.086854265938368)]);
    ("ısparta", [], [("d07", -2.306660330591308)]);
    ("άlpha", [], [("d08", -2.306660330591308)]);
    ("alpha", [], [("d08", -2.306660330591308)]);
    ("nandu", [], [("d09", -2.817531410520927)]);
    ("uber", [], [("d09", -2.817531410520927)]);
    ("straße", [], [("d10", -2.306660330591308)]);
    ("strasse", [], [("d10", -2.306660330591308)]);
    ("ﬀect", [], [("d10", -2.306660330591308)]);
    ("title: ế", [], [("d01", -2.0183277892673948)]);
    ("^tiếng", [], [("d01", -2.817531410520927)]);
    ("\"tiếng việt\"", [], [("d01", -2.817531410520927)]);
    ("caf*", [], [("d02", -3.513072637385925)]);
    ("ế OR e", [], [("d01", -6.491940930427083)]);
    ("NEAR(tiếng việt)", [], [("d01", -5.635062821041854)]);
    ("\"foo-bar\"", [], [("d13", -2.8623557738701235)]);
    ("qux123", [], [("d13", -1.6146622314139158)]);
  ]
let rd2_highlight_fixture =
  [
    ("ế", 0, [("d01", "Tiếng Việt [ế]")]);
    ("e", 0, [("d01", "Tiếng Việt [ế]")]);
    ("cafe", 0, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 0, [("d05", "[running] connections")]);
    ("tiếng", 0, [("d01", "[Tiếng] Việt ế")]);
    ("\"foo-bar\"", 0, [("d13", "[foo-bar]_baz qux123")]);
  ]
let rd2_snippet_fixture =
  [
    ("ế", 0, 5, [("d01", "Tiếng Việt [ế]")]);
    ("cafe", -1, 5, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 1, 5, [("d05", "runner runs connect")]);
  ]
let porter_fixture =
  [
    ("ế", [], [("d01", -2.817531410520927)]);
    ("e", [], [("d01", -2.0183277892673948)]);
    ("tiếng", [], [("d01", -2.0183277892673948)]);
    ("tieng", [], [("d01", -2.0183277892673948)]);
    ("cafe", [], [("d02", -3.513072637385925)]);
    ("café", [], [("d02", -3.513072637385925)]);
    ("resume", [], [("d02", -2.0183277892673948)]);
    ("ā", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("a", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("hồ", [], [("d04", -2.817531410520927)]);
    ("ho", [], [("d04", -2.0183277892673948)]);
    ("running", [], [("d05", -3.358497441340945)]);
    ("run", [], [("d05", -3.358497441340945)]);
    ("éclair", [], [("d06", -3.2417928970472434)]);
    ("eclair", [], [("d06", -3.2417928970472434)]);
    ("istanbul", [], [("d07", -3.086854265938368)]);
    ("ısparta", [], [("d07", -2.306660330591308)]);
    ("άlpha", [], [("d08", -2.306660330591308)]);
    ("alpha", [], [("d08", -2.306660330591308)]);
    ("nandu", [], [("d09", -2.817531410520927)]);
    ("uber", [], [("d09", -2.817531410520927)]);
    ("straße", [], [("d10", -2.306660330591308)]);
    ("strasse", [], [("d10", -2.306660330591308)]);
    ("ﬀect", [], [("d10", -2.306660330591308)]);
    ("title: ế", [], [("d01", -2.0183277892673948)]);
    ("^tiếng", [], [("d01", -2.0183277892673948)]);
    ("\"tiếng việt\"", [], [("d01", -2.0183277892673948)]);
    ("caf*", [], [("d02", -3.513072637385925)]);
    ("ế OR e", [], [("d01", -4.835859199788322)]);
    ("NEAR(tiếng việt)", [], [("d01", -4.0366555785347895)]);
    ("\"foo-bar\"", [], [("d13", -2.8623557738701235)]);
    ("qux123", [], [("d13", -1.6146622314139158)]);
    ("cafe", [10.0; 1.0; 1.0], [("d02", -4.475301783079835)]);
    ("ế", [10.0; 1.0; 1.0], [("d01", -4.167810452927616)]);
  ]
let porter_highlight_fixture =
  [
    ("ế", 0, [("d01", "Tiếng Việt [ế]")]);
    ("e", 0, [("d01", "Tiếng Việt ế")]);
    ("cafe", 0, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 0, [("d05", "[running] connections")]);
    ("tiếng", 0, [("d01", "[Tiếng] Việt ế")]);
    ("\"foo-bar\"", 0, [("d13", "[foo-bar]_baz qux123")]);
  ]
let porter_snippet_fixture =
  [
    ("ế", 0, 5, [("d01", "Tiếng Việt [ế]")]);
    ("cafe", -1, 5, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 1, 5, [("d05", "runner [runs] connect")]);
  ]
let porter2_fixture =
  [
    ("ế", [], [("d01", -3.2459704652135417)]);
    ("e", [], [("d01", -3.2459704652135417)]);
    ("tiếng", [], [("d01", -2.817531410520927)]);
    ("tieng", [], [("d01", -2.817531410520927)]);
    ("cafe", [], [("d02", -3.513072637385925)]);
    ("café", [], [("d02", -3.513072637385925)]);
    ("resume", [], [("d02", -2.0183277892673948)]);
    ("ā", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("a", [], [("d06", -1.7879239532072178); ("d03", -1.4526882119808644)]);
    ("hồ", [], [("d04", -3.2459704652135417)]);
    ("ho", [], [("d04", -3.2459704652135417)]);
    ("running", [], [("d05", -3.358497441340945)]);
    ("run", [], [("d05", -3.358497441340945)]);
    ("éclair", [], [("d06", -3.2417928970472434)]);
    ("eclair", [], [("d06", -3.2417928970472434)]);
    ("istanbul", [], [("d07", -3.086854265938368)]);
    ("ısparta", [], [("d07", -2.306660330591308)]);
    ("άlpha", [], [("d08", -2.306660330591308)]);
    ("alpha", [], [("d08", -2.306660330591308)]);
    ("nandu", [], [("d09", -2.817531410520927)]);
    ("uber", [], [("d09", -2.817531410520927)]);
    ("straße", [], [("d10", -2.306660330591308)]);
    ("strasse", [], [("d10", -2.306660330591308)]);
    ("ﬀect", [], [("d10", -2.306660330591308)]);
    ("title: ế", [], [("d01", -2.0183277892673948)]);
    ("^tiếng", [], [("d01", -2.817531410520927)]);
    ("\"tiếng việt\"", [], [("d01", -2.817531410520927)]);
    ("caf*", [], [("d02", -3.513072637385925)]);
    ("ế OR e", [], [("d01", -6.491940930427083)]);
    ("NEAR(tiếng việt)", [], [("d01", -5.635062821041854)]);
    ("\"foo-bar\"", [], [("d13", -2.8623557738701235)]);
    ("qux123", [], [("d13", -1.6146622314139158)]);
  ]
let cat_fixture =
  [
    ("ế", [], [("d01", -2.806817468004634)]);
    ("e", [], [("d01", -2.0073500934438737)]);
    ("tiếng", [], [("d01", -2.0073500934438737)]);
    ("tieng", [], [("d01", -2.0073500934438737)]);
    ("cafe", [], [("d02", -3.5047324007627716)]);
    ("café", [], [("d02", -3.5047324007627716)]);
    ("resume", [], [("d02", -2.0073500934438737)]);
    ("ā", [], [("d06", -1.7810736698615959); ("d03", -1.4447870328947214)]);
    ("a", [], [("d06", -1.7810736698615959); ("d03", -1.4447870328947214)]);
    ("hồ", [], [("d04", -2.806817468004634)]);
    ("ho", [], [("d04", -2.0073500934438737)]);
    ("running", [], [("d05", -2.142172114645327)]);
    ("run", [], [("d05", -2.142172114645327)]);
    ("éclair", [], [("d06", -3.2336774902185104)]);
    ("eclair", [], [("d06", -3.2336774902185104)]);
    ("istanbul", [], [("d07", -3.0776608855358027)]);
    ("ısparta", [], [("d07", -2.2964085068997915)]);
    ("άlpha", [], [("d08", -2.2964085068997915)]);
    ("alpha", [], [("d08", -2.2964085068997915)]);
    ("nandu", [], [("d09", -2.806817468004634)]);
    ("uber", [], [("d09", -2.806817468004634)]);
    ("straße", [], [("d10", -2.2964085068997915)]);
    ("strasse", [], [("d10", -2.2964085068997915)]);
    ("ﬀect", [], [("d10", -2.2964085068997915)]);
    ("title: ế", [], [("d01", -2.0073500934438737)]);
    ("^tiếng", [], [("d01", -2.0073500934438737)]);
    ("\"tiếng việt\"", [], [("d01", -2.0073500934438737)]);
    ("caf*", [], [("d02", -3.5047324007627716)]);
    ("ế OR e", [], [("d01", -4.8141675614485075)]);
    ("NEAR(tiếng việt)", [], [("d01", -4.014700186887747)]);
    ("\"foo-bar\"", [], [("d13", -2.9383179714268977)]);
    ("qux123", [], [("d13", -2.4795108463203723)]);
  ]
let tok_fixture =
  [
    ("ế", [], [("d01", -2.7959165598753857)]);
    ("e", [], [("d01", -1.996217782186218)]);
    ("tiếng", [], [("d01", -1.996217782186218)]);
    ("tieng", [], [("d01", -1.996217782186218)]);
    ("cafe", [], [("d02", -3.4962220359732057)]);
    ("café", [], [("d02", -3.4962220359732057)]);
    ("resume", [], [("d02", -1.996217782186218)]);
    ("ā", [], [("d06", -1.774104251153442); ("d03", -1.4367745695960974)]);
    ("a", [], [("d06", -1.774104251153442); ("d03", -1.4367745695960974)]);
    ("hồ", [], [("d04", -2.7959165598753857)]);
    ("ho", [], [("d04", -1.996217782186218)]);
    ("running", [], [("d05", -2.131300188499571)]);
    ("run", [], [("d05", -2.131300188499571)]);
    ("éclair", [], [("d06", -3.225398709773093)]);
    ("eclair", [], [("d06", -3.225398709773093)]);
    ("istanbul", [], [("d07", -3.0682914453919716)]);
    ("ısparta", [], [("d07", -2.2859913312132494)]);
    ("άlpha", [], [("d08", -2.2859913312132494)]);
    ("alpha", [], [("d08", -2.2859913312132494)]);
    ("nandu", [], [("d09", -2.7959165598753857)]);
    ("uber", [], [("d09", -2.7959165598753857)]);
    ("straße", [], [("d10", -2.2859913312132494)]);
    ("strasse", [], [("d10", -2.2859913312132494)]);
    ("ﬀect", [], [("d10", -2.2859913312132494)]);
    ("title: ế", [], [("d01", -1.996217782186218)]);
    ("^tiếng", [], [("d01", -1.996217782186218)]);
    ("\"tiếng việt\"", [], [("d01", -1.996217782186218)]);
    ("caf*", [], [("d02", -3.4962220359732057)]);
    ("ế OR e", [], [("d01", -4.792134342061604)]);
    ("NEAR(tiếng việt)", [], [("d01", -3.992435564372436)]);
    ("\"foo-bar\"", [], [("d13", -2.5679568124848493)]);
    ("qux123", [], [("d13", -1.7716432816902687)]);
  ]
let tok_highlight_fixture =
  [
    ("ế", 0, [("d01", "Tiếng Việt [ế]")]);
    ("e", 0, [("d01", "Tiếng Việt ế")]);
    ("cafe", 0, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 0, [("d05", "[running] connections")]);
    ("tiếng", 0, [("d01", "[Tiếng] Việt ế")]);
    ("\"foo-bar\"", 0, [("d13", "[foo-bar]_baz qux123")]);
  ]
let tok_snippet_fixture =
  [
    ("ế", 0, 5, [("d01", "Tiếng Việt [ế]")]);
    ("cafe", -1, 5, [("d02", "[Café] [CAFÉ] [cafe]")]);
    ("running", 1, 5, [("d05", "runner runs connect")]);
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
          Duck_fts.snippet_embedded ~db_path db index query
            1000 col "[" "]" "..." tokens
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
        (Printf.sprintf "%s highlight %s col=%d" label query
           col)
        (got = expected))
    fixture

let tok_of spec =
  match Duck_fts.tokenizer_of_string spec with
  | Ok tokenizer -> tokenizer
  | Error e -> failwith (spec ^ ": " ^ e.Duck_db.message)

let tokenize_spec spec text =
  Duck_fts.tokenize_with (tok_of spec) text

let seed_docs db =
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
    docs

let create_ok db index spec =
  match
    Duck_fts.create_with_tokenizer db index "docs"
      "title,body,extra" spec
  with
  | Ok true -> ()
  | _ -> failwith ("fts create " ^ index)

let tok_row db index =
  match Duck_db.select_all_classified db "_duck_fts_tok" with
  | Ok rows ->
      List.find_map
        (function
          | [ Duck_db.Text name; Duck_db.Text spec ]
            when name = index ->
              Some spec
          | _ -> None)
        rows
  | Error _ -> None

let canonical_of db index =
  match Duck_fts.tokenizer_of db index with
  | Ok tokenizer -> Duck_fts.string_of_tokenizer tokenizer
  | Error _ -> "<err>"

let read_file path =
  let ic = open_in_bin path in
  let content = really_input_string ic (in_channel_length ic) in
  close_in ic;
  content

let write_file path content =
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

let () =
  (* ---- direct tokenization / spec parsing ---- *)
  check "bare unicode61 tokenize is rd1"
    (tokenize_spec "unicode61" "ế hồ ā é ά cafe\204\129"
     = [ "ế"; "hồ"; "a"; "e"; "ά"; "cafe" ]);
  check "default tokenize is rd1"
    (Duck_fts.tokenize "ế ā café" = [ "ế"; "a"; "cafe" ]);
  check "bare porter tokenize is rd1 + stem"
    (tokenize_spec "porter" "running ế hồ connections"
     = [ "run"; "ế"; "hồ"; "connect" ]);
  check "porter unicode61 tokenize is rd1 + stem"
    (tokenize_spec "porter unicode61" "running ế"
     = [ "run"; "ế" ]);
  check "explicit rd2 tokenize still folds vietnamese"
    (tokenize_spec "unicode61 remove_diacritics 2" "ế hồ"
     = [ "e"; "ho" ]);
  check "explicit rd0 tokenize unchanged"
    (tokenize_spec "unicode61 remove_diacritics 0" "Café ế"
     = [ "café"; "ế" ]);
  check "categories without rd tokenize rd1"
    (tokenize_spec "unicode61 categories 'L*'" "ế qux123"
     = [ "ế"; "qux" ]);
  check "tokenchars without rd tokenize rd1"
    (tokenize_spec "unicode61 tokenchars '-'" "foo-bar ế"
     = [ "foo-bar"; "ế" ]);
  check "ascii tokenize unchanged"
    (tokenize_spec "ascii" "Café FOO" = [ "café"; "foo" ]);
  check "trigram tokenize unchanged"
    (tokenize_spec "trigram" "Café" = [ "caf"; "afé" ]);
  check "spec bare unicode61 = explicit rd1"
    (Duck_fts.tokenizer_of_string "unicode61"
     = Ok Duck_fts.Unicode61
     && Duck_fts.tokenizer_of_string
          "unicode61 remove_diacritics 1"
        = Ok Duck_fts.Unicode61);
  check "spec explicit rd2 is not bare"
    (match tok_of "unicode61 remove_diacritics 2" with
     | Duck_fts.Unicode61_opts (false, _) -> true
     | _ -> false);
  check "spec bare porter = porter unicode61 = porter rd1"
    (Duck_fts.tokenizer_of_string "porter"
     = Ok Duck_fts.Porter
     && Duck_fts.tokenizer_of_string "porter unicode61"
        = Ok Duck_fts.Porter
     && Duck_fts.tokenizer_of_string
          "porter unicode61 remove_diacritics 1"
        = Ok Duck_fts.Porter);
  check "spec porter rd2 is not bare porter"
    (match tok_of "porter unicode61 remove_diacritics 2" with
     | Duck_fts.Unicode61_opts (true, _) -> true
     | _ -> false);
  check "spec categories without rd canonical rd1"
    (Duck_fts.string_of_tokenizer
       (tok_of "unicode61 categories 'L*'")
     = "unicode61 remove_diacritics 1 categories 'L*'");
  check "spec tokenchars without rd canonical rd1"
    (Duck_fts.string_of_tokenizer
       (tok_of "porter unicode61 tokenchars '-'")
     = "porter unicode61 remove_diacritics 1 tokenchars '-'");
  check "spec repeated rd last wins to bare"
    (tok_of "unicode61 remove_diacritics 2 remove_diacritics 1"
     = Duck_fts.Unicode61
     && tok_of
          "porter unicode61 remove_diacritics 2 \
           remove_diacritics 1"
        = Duck_fts.Porter);
  check "spec repeated rd last wins to rd2"
    (tok_of "unicode61 remove_diacritics 1 remove_diacritics 2"
     = tok_of "unicode61 remove_diacritics 2");
  check "spec empty tokenchars normalizes bare rd1"
    (Duck_fts.tokenizer_of_string "unicode61 tokenchars ''"
     = Ok Duck_fts.Unicode61
     && Duck_fts.tokenizer_of_string
          "porter unicode61 tokenchars ''"
        = Ok Duck_fts.Porter);
  check "spec canonical strings bare"
    (Duck_fts.string_of_tokenizer Duck_fts.Unicode61
     = "unicode61"
     && Duck_fts.string_of_tokenizer Duck_fts.Porter
        = "porter");
  (* ---- differential fixture indexes ---- *)
  let dir = tmpdir () in
  let db_path = Filename.concat dir "docs.duck" in
  let db = Duck_db.open_db () in
  seed_docs db;
  (match Duck_fts.create db "bare_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "bare fts create");
  create_ok db "rd0_fts" "unicode61 remove_diacritics 0";
  create_ok db "rd1_fts" "unicode61 remove_diacritics 1";
  create_ok db "rd2_fts" "unicode61 remove_diacritics 2";
  create_ok db "porter_fts" "porter";
  create_ok db "porteru_fts" "porter unicode61";
  create_ok db "porter2_fts"
    "porter unicode61 remove_diacritics 2";
  create_ok db "cat_fts" "unicode61 categories 'L*'";
  create_ok db "tok_fts" "unicode61 tokenchars '-'";
  must (Duck_db.save_classified db db_path);
  run_fixture db_path db "bare_fts" "bare" bare_fixture;
  run_fixture db_path db "rd0_fts" "rd0" rd0_fixture;
  run_fixture db_path db "rd2_fts" "rd2" rd2_fixture;
  run_fixture db_path db "porter_fts" "porter" porter_fixture;
  run_fixture db_path db "porter2_fts" "porter2"
    porter2_fixture;
  run_fixture db_path db "cat_fts" "cat" cat_fixture;
  run_fixture db_path db "tok_fts" "tok" tok_fixture;
  run_highlights db_path db "bare_fts" "bare"
    bare_highlight_fixture;
  run_snippets db_path db "bare_fts" "bare" bare_snippet_fixture;
  run_highlights db_path db "porter_fts" "porter"
    porter_highlight_fixture;
  run_snippets db_path db "porter_fts" "porter"
    porter_snippet_fixture;
  run_highlights db_path db "rd2_fts" "rd2"
    rd2_highlight_fixture;
  run_snippets db_path db "rd2_fts" "rd2" rd2_snippet_fixture;
  run_highlights db_path db "tok_fts" "tok" tok_highlight_fixture;
  run_snippets db_path db "tok_fts" "tok" tok_snippet_fixture;
  (* explicit rd1 / porter unicode61 equal the bare
     forms in hit set, order and score *)
  List.iter
    (fun query ->
      check
        ("rd1 index equals bare index " ^ query)
        (hits_match
           (search_scores db_path db "rd1_fts" query)
           (search_scores db_path db "bare_fts" query));
      check
        ("porter unicode61 index equals porter index " ^ query)
        (hits_match
           (search_scores db_path db "porteru_fts" query)
           (search_scores db_path db "porter_fts" query)))
    [ "ế"; "e"; "tiếng"; "cafe"; "hồ"; "running"; "ā" ];
  (* ---- registry pinning for new indexes ---- *)
  check "new bare registry row pins explicit rd1"
    (tok_row db "bare_fts"
     = Some "unicode61 remove_diacritics 1");
  check "new explicit rd1 registry row pins explicit rd1"
    (tok_row db "rd1_fts"
     = Some "unicode61 remove_diacritics 1");
  check "new porter registry row pins explicit rd1"
    (tok_row db "porter_fts"
     = Some "porter unicode61 remove_diacritics 1");
  check "new porter unicode61 registry row pins explicit rd1"
    (tok_row db "porteru_fts"
     = Some "porter unicode61 remove_diacritics 1");
  check "explicit rd2 registry row canonical"
    (tok_row db "rd2_fts"
     = Some "unicode61 remove_diacritics 2"
     && tok_row db "porter2_fts"
        = Some "porter unicode61 remove_diacritics 2");
  check "stats canonical bare / porter"
    (match
       ( Duck_fts.stats_embedded ~db_path db "bare_fts",
         Duck_fts.stats_embedded ~db_path db "porter_fts" )
     with
     | Ok a, Ok b ->
         a.Duck_fts.tokenizer = Duck_fts.Unicode61
         && b.Duck_fts.tokenizer = Duck_fts.Porter
     | _ -> false);
  check "recreate bare with explicit rd1 idempotent"
    (Duck_fts.create_with_tokenizer db "bare_fts" "docs"
       "title,body,extra" "unicode61 remove_diacritics 1"
     = Ok false
     && Duck_fts.create_with_tokenizer db "bare_fts" "docs"
          "title,body,extra" "unicode61"
        = Ok false
     && Duck_fts.create db "bare_fts" "docs" "title,body,extra"
        = Ok false);
  check "recreate bare with rd2 refused"
    (match
       Duck_fts.create_with_tokenizer db "bare_fts" "docs"
         "title,body,extra" "unicode61 remove_diacritics 2"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "recreate porter with porter unicode61 idempotent"
    (Duck_fts.create_with_tokenizer db "porter_fts" "docs"
       "title,body,extra" "porter unicode61"
     = Ok false);
  check "recreate porter with porter rd2 refused"
    (match
       Duck_fts.create_with_tokenizer db "porter_fts" "docs"
         "title,body,extra"
         "porter unicode61 remove_diacritics 2"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "recreate rd2 with bare refused"
    (match
       Duck_fts.create_with_tokenizer db "rd2_fts" "docs"
         "title,body,extra" "unicode61"
     with
     | Error _ -> true
     | Ok _ -> false);
  (* sidecar: new magic; a foreign rd2 sidecar over
     the same rows/name is rebuilt, not trusted *)
  let sidecar = db_path ^ ".ftsidx" in
  ignore (search_ids db_path db "bare_fts" "cafe");
  let raw = read_file sidecar in
  check "sidecar magic DUCKFTS5"
    (String.length raw >= 9 && String.sub raw 0 9 = "DUCKFTS5\n");
  check "sidecar loads (source=sidecar)"
    (match Duck_fts.stats_embedded ~db_path db "bare_fts" with
     | Ok st -> (st.Duck_fts.source = "sidecar"
        (* phase251: embedded manager cache *)
        || st.Duck_fts.source = "cache")
     | Error _ -> false);
  write_file sidecar
    ("DUCKFTS4\n" ^ String.sub raw 9 (String.length raw - 9));
  check "pre-215 magic sidecar ignored (source=build)"
    (match Duck_fts.stats_embedded ~db_path db "bare_fts" with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "bare results rd1 after old sidecar rebuild"
    (hits_match (search_scores db_path db "bare_fts" "ế")
       [ ("d01", -2.817531410520927) ]);
  (* drop removes the pin row; recreate explicit rd2
     then drop + recreate bare (migration path) *)
  check "drop bare index" (Duck_fts.drop db "bare_fts" = Ok 1);
  check "drop removes registry pin row"
    (tok_row db "bare_fts" = None);
  create_ok db "bare_fts" "unicode61 remove_diacritics 2";
  check "recreated rd2 folds vietnamese"
    (hits_match (search_scores db_path db "bare_fts" "ế")
       [ ("d01", -3.2459704652135417) ]);
  check "drop rd2 index" (Duck_fts.drop db "bare_fts" = Ok 1);
  (match Duck_fts.create db "bare_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "bare recreate");
  check "recreated bare is rd1 again"
    (hits_match (search_scores db_path db "bare_fts" "ế")
       [ ("d01", -2.817531410520927) ]
     && tok_row db "bare_fts"
        = Some "unicode61 remove_diacritics 1");
  (* ---- legacy registry migration (keep rd2) ---- *)
  let legacy_path = Filename.concat dir "legacy.duck" in
  let ldb = Duck_db.open_db () in
  seed_docs ldb;
  (* pre-215 bare registration: registry row only,
     no _duck_fts_tok table at all *)
  must
    (Duck_db.create_table_classified ldb "_duck_fts"
       [ "name"; "src_table"; "src_column" ]);
  must
    (Duck_db.insert_classified ldb "_duck_fts"
       [ Duck_db.Text "legacy_fts"; Duck_db.Text "docs";
         Duck_db.Text "title,body,extra" ]);
  (* pre-215 porter registration: bare [porter] row *)
  must
    (Duck_db.create_table_classified ldb "_duck_fts_tok"
       [ "name"; "tokenizer" ]);
  must
    (Duck_db.insert_classified ldb "_duck_fts"
       [ Duck_db.Text "legacy_porter"; Duck_db.Text "docs";
         Duck_db.Text "title,body,extra" ]);
  must
    (Duck_db.insert_classified ldb "_duck_fts_tok"
       [ Duck_db.Text "legacy_porter"; Duck_db.Text "porter" ]);
  must (Duck_db.save_classified ldb legacy_path);
  let ldb =
    match Duck_db.load_classified legacy_path with
    | Ok db -> db
    | Error e -> failwith e.Duck_db.message
  in
  check "legacy absent row reads explicit rd2"
    (canonical_of ldb "legacy_fts"
     = "unicode61 remove_diacritics 2");
  check "legacy porter row reads explicit porter rd2"
    (canonical_of ldb "legacy_porter"
     = "porter unicode61 remove_diacritics 2");
  check "legacy search keeps rd2 folding"
    (hits_match (search_scores legacy_path ldb "legacy_fts" "ế")
       [ ("d01", -3.2459704652135417) ]
     && hits_match
          (search_scores legacy_path ldb "legacy_fts" "e")
          [ ("d01", -3.2459704652135417) ]);
  check "legacy porter search keeps rd2 + stemming"
    (hits_match
       (search_scores legacy_path ldb "legacy_porter" "ế")
       [ ("d01", -3.2459704652135417) ]
     && search_ids legacy_path ldb "legacy_porter" "running"
        = [ "d05" ]);
  check "legacy stats report explicit rd2"
    (match
       Duck_fts.stats_embedded ~db_path:legacy_path ldb
         "legacy_fts"
     with
     | Ok st ->
         Duck_fts.string_of_tokenizer st.Duck_fts.tokenizer
         = "unicode61 remove_diacritics 2"
     | Error _ -> false);
  check "legacy highlight marks folded ế under e"
    (match
       Duck_fts.highlight_embedded ~db_path:legacy_path ldb
         "legacy_fts" "e" 1000 0 "[" "]"
     with
     | Ok (_, hits) ->
         id_texts hits = [ ("d01", "Tiếng Việt [ế]") ]
     | Error _ -> false);
  check "legacy plain create keeps rd2 idempotent"
    (Duck_fts.create ldb "legacy_fts" "docs" "title,body,extra"
     = Ok false
     && canonical_of ldb "legacy_fts"
        = "unicode61 remove_diacritics 2");
  check "legacy explicit rd2 recreate idempotent"
    (Duck_fts.create_with_tokenizer ldb "legacy_fts" "docs"
       "title,body,extra" "unicode61 remove_diacritics 2"
     = Ok false
     && Duck_fts.create_with_tokenizer ldb "legacy_porter"
          "docs" "title,body,extra"
          "porter unicode61 remove_diacritics 2"
        = Ok false);
  check "legacy bare recreate refused (rd1 differs)"
    (match
       Duck_fts.create_with_tokenizer ldb "legacy_fts" "docs"
         "title,body,extra" "unicode61"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "legacy porter bare recreate refused"
    (match
       Duck_fts.create_with_tokenizer ldb "legacy_porter" "docs"
         "title,body,extra" "porter"
     with
     | Error _ -> true
     | Ok _ -> false);
  (* legacy sidecar: written under new magic with
     explicit rd2 string; downgrading the magic to
     the pre-215 form must rebuild, not trust *)
  let legacy_sidecar = legacy_path ^ ".ftsidx" in
  ignore (search_ids legacy_path ldb "legacy_fts" "cafe");
  let lraw = read_file legacy_sidecar in
  check "legacy sidecar magic DUCKFTS5"
    (String.length lraw >= 9
     && String.sub lraw 0 9 = "DUCKFTS5\n");
  write_file legacy_sidecar
    ("DUCKFTS4\n" ^ String.sub lraw 9 (String.length lraw - 9));
  check "legacy pre-215 sidecar ignored (source=build)"
    (match
       Duck_fts.stats_embedded ~db_path:legacy_path ldb
         "legacy_fts"
     with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "legacy results still rd2 after sidecar rebuild"
    (hits_match (search_scores legacy_path ldb "legacy_fts" "ế")
       [ ("d01", -3.2459704652135417) ]);
  (* foreign transplant: the bare-rd1 sidecar (same
     rows, same index name shape) must not serve
     the legacy rd2 index *)
  let fpath = Filename.concat dir "foreign.duck" in
  let fdb = Duck_db.open_db () in
  seed_docs fdb;
  (match
     Duck_fts.create fdb "legacy_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "foreign bare create");
  must (Duck_db.save_classified fdb fpath);
  ignore (search_ids fpath fdb "legacy_fts" "cafe");
  write_file legacy_sidecar (read_file (fpath ^ ".ftsidx"));
  check "foreign rd1 sidecar rebuilt for legacy rd2"
    (match
       Duck_fts.stats_embedded ~db_path:legacy_path ldb
         "legacy_fts"
     with
     | Ok st -> (st.Duck_fts.source = "build" || st.Duck_fts.source = "cache")
     | Error _ -> false);
  check "legacy rd2 results after foreign sidecar"
    (hits_match (search_scores legacy_path ldb "legacy_fts" "ế")
       [ ("d01", -3.2459704652135417) ]);
  (* explicit migration: drop + recreate bare *)
  check "drop legacy index" (Duck_fts.drop ldb "legacy_fts" = Ok 1);
  (match
     Duck_fts.create ldb "legacy_fts" "docs" "title,body,extra"
   with
   | Ok true -> ()
   | _ -> failwith "legacy migrate recreate");
  check "migrated legacy index is rd1"
    (hits_match (search_scores legacy_path ldb "legacy_fts" "ế")
       [ ("d01", -2.817531410520927) ]
     && tok_row ldb "legacy_fts"
        = Some "unicode61 remove_diacritics 1");
  check "drop legacy porter" (Duck_fts.drop ldb "legacy_porter" = Ok 1);
  create_ok ldb "legacy_porter" "porter";
  check "migrated legacy porter is rd1 + stemming"
    (hits_match
       (search_scores legacy_path ldb "legacy_porter" "ế")
       [ ("d01", -2.817531410520927) ]
     && search_ids legacy_path ldb "legacy_porter" "running"
        = [ "d05" ]);
  (* ---- CJK duck expectations unchanged ---- *)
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
    [ ("c01", "搜索引擎优化", "数据库系统 café");
      ("c02", "数据库", "索引与查询优化");
      ("c03", "英文搜索", "中文分词 ế") ];
  (match Duck_fts.create cdb "cjk_fts" "docs" "title,body" with
   | Ok true -> ()
   | _ -> failwith "cjk bare create");
  (match
     Duck_fts.create_with_tokenizer cdb "cjk_porter" "docs"
       "title,body" "porter"
   with
   | Ok true -> ()
   | _ -> failwith "cjk porter create");
  must (Duck_db.save_classified cdb cpath);
  check "cjk bare substring still hits"
    (List.sort compare (search_ids cpath cdb "cjk_fts" "数据库")
     = [ "c01"; "c02" ]);
  check "cjk bare single char still hits"
    (List.mem "c01" (search_ids cpath cdb "cjk_fts" "搜"));
  check "cjk bare phrase still hits"
    (search_ids cpath cdb "cjk_fts" "\"搜索引擎\"" = [ "c01" ]);
  check "cjk bare mixed cafe folds rd1"
    (search_ids cpath cdb "cjk_fts" "cafe" = [ "c01" ]);
  check "cjk porter substring still hits"
    (List.sort compare
       (search_ids cpath cdb "cjk_porter" "数据库")
     = [ "c01"; "c02" ]);
  check "cjk bare vietnamese kept rd1"
    (search_ids cpath cdb "cjk_fts" "ế" = [ "c03" ]
     && search_ids cpath cdb "cjk_fts" "e" = []);
  (* ---- daemon twin: new bare + legacy file ---- *)
  let start_daemon dpath sock =
    let _server =
      Thread.create
        (fun () ->
          ignore
            (try
               Duck_serve.serve ~db_path:dpath
                 ~socket_path:sock ~busy_timeout_ms:0
                 ~max_clients:64 ()
             with _ ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    "serve")))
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
    (c, call)
  in
  let dpath = Filename.concat dir "daemon.duck" in
  let sock = Filename.concat dir "daemon.sock" in
  let c, call = start_daemon dpath sock in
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
  check "daemon fts_create bare (3-arg)"
    (match Duck_client.fts_create call "bare_fts" "docs"
             "title,body,extra"
     with
     | Ok () -> true
     | Error _ -> false);
  let daemon_scores result =
    match result with
    | Ok hits -> id_scores hits
    | Error _ -> [ ("<err>", 0.0) ]
  in
  check "daemon bare search rd1"
    (hits_match
       (daemon_scores
          (Duck_client.fts_bm25 call "bare_fts" "ế" 1000))
       [ ("d01", -2.817531410520927) ]);
  check "daemon stats tokenizer bare"
    (match Duck_client.fts_stats call "bare_fts" with
     | Ok st -> st.Duck_fts.tokenizer = Duck_fts.Unicode61
     | Error _ -> false);
  check "daemon fts_create bare 4-arg idempotent"
    (match
       Duck_client.fts_create_tokenizer call "bare_fts" "docs"
         "title,body,extra" "unicode61"
     with
     | Ok () -> true
     | Error _ -> false);
  check "daemon fts_create rd2 over bare refused"
    (match
       Duck_client.fts_create_tokenizer call "bare_fts" "docs"
         "title,body,extra" "unicode61 remove_diacritics 2"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon fts_create porter bare"
    (match
       Duck_client.fts_create_tokenizer call "porter_fts"
         "docs" "title,body,extra" "porter"
     with
     | Ok () -> true
     | Error _ -> false);
  check "daemon porter search rd1 + stemming"
    (hits_match
       (daemon_scores
          (Duck_client.fts_bm25 call "porter_fts" "ế" 1000))
       [ ("d01", -2.817531410520927) ]
     && List.map fst
          (daemon_scores
             (Duck_client.fts_bm25 call "porter_fts" "running"
                1000))
        = [ "d05" ]);
  check "daemon stats tokenizer porter"
    (match Duck_client.fts_stats call "porter_fts" with
     | Ok st -> st.Duck_fts.tokenizer = Duck_fts.Porter
     | Error _ -> false);
  check "daemon highlight bare e does not mark ế"
    (match
       Duck_client.fts_highlight call "bare_fts" "e" 1000 0
         "[" "]"
     with
     | Ok hits -> id_texts hits = [ ("d01", "Tiếng Việt ế") ]
     | Error _ -> false);
  ignore (call "close" []);
  Duck_serve.close_client c;
  (* daemon over a pre-215 legacy file *)
  let ldpath = Filename.concat dir "daemon-legacy.duck" in
  let lddb = Duck_db.open_db () in
  seed_docs lddb;
  must
    (Duck_db.create_table_classified lddb "_duck_fts"
       [ "name"; "src_table"; "src_column" ]);
  must
    (Duck_db.insert_classified lddb "_duck_fts"
       [ Duck_db.Text "legacy_fts"; Duck_db.Text "docs";
         Duck_db.Text "title,body,extra" ]);
  must (Duck_db.save_classified lddb ldpath);
  let lsock = Filename.concat dir "daemon-legacy.sock" in
  let lc, lcall = start_daemon ldpath lsock in
  check "daemon legacy search keeps rd2"
    (hits_match
       (daemon_scores
          (Duck_client.fts_bm25 lcall "legacy_fts" "ế" 1000))
       [ ("d01", -3.2459704652135417) ]);
  check "daemon legacy stats explicit rd2"
    (match Duck_client.fts_stats lcall "legacy_fts" with
     | Ok st ->
         Duck_fts.string_of_tokenizer st.Duck_fts.tokenizer
         = "unicode61 remove_diacritics 2"
     | Error _ -> false);
  check "daemon legacy bare recreate refused"
    (match
       Duck_client.fts_create_tokenizer lcall "legacy_fts"
         "docs" "title,body,extra" "unicode61"
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon legacy rd2 recreate idempotent"
    (match
       Duck_client.fts_create_tokenizer lcall "legacy_fts"
         "docs" "title,body,extra"
         "unicode61 remove_diacritics 2"
     with
     | Ok () -> true
     | Error _ -> false);
  check "daemon legacy drop + bare recreate migrates"
    (match Duck_client.fts_drop lcall "legacy_fts" with
     | Ok 1 -> (
         match
           Duck_client.fts_create lcall "legacy_fts" "docs"
             "title,body,extra"
         with
         | Ok () ->
             hits_match
               (daemon_scores
                  (Duck_client.fts_bm25 lcall "legacy_fts" "ế"
                     1000))
               [ ("d01", -2.817531410520927) ]
         | Error _ -> false)
     | _ -> false);
  ignore (lcall "close" []);
  Duck_serve.close_client lc;
  Printf.printf "phase215: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
