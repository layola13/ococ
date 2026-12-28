(* Phase 202: FTS tokenization CJK/unicode widening.
   Before this phase [Duck_fts.tokenize] folded ASCII
   only: bytes >= 128 stayed in-token, so a CJK run was
   one token (substring/single-char queries missed) and
   diacritic words only matched their exact accented
   form.  Now the tokenizer is unicode61
   remove_diacritics 2 classification/folding (the
   phase-66/74/75 tables in [Sqlite_file]) plus a CJK
   layer: a run of Han/kana/hangul codepoints emits
   interleaved unigrams and bigrams
   ([c1; c1c2; c2; c2c3; ...]), so substring, single
   char and phrase queries all work with the same
   tokenizer on the index and query sides.  The
   sidecar magic moved DUCKFTS1 -> DUCKFTS2 (and the
   fingerprint carries the tokenizer version), so an
   old-tokenizer sidecar is rebuilt, never trusted
   into silently wrong results.

   Differential fixture (test-side generation only,
   python3 sqlite3 3.45.1, no sqlite in product code):
   FTS5 [tokenize='unicode61 remove_diacritics 2'].
   Latin/Greek queries align with sqlite in hit set,
   order and -- on the Latin-only corpus, where token
   counts are identical -- bm25 score.  CJK bigram
   recall is a duck widening: sqlite unicode61 keeps
   a CJK run as one token, so e.g. sqlite answers
   [搜索] with only the exact-token doc and [数据]
   with nothing; those differences are pinned below
   as duck expectations, not faked alignment.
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
      (Printf.sprintf "duck202-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let must = function
  | Ok () -> ()
  | Error e -> failwith e.Duck_db.message

let seed_db path docs =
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
  must (Duck_db.save_classified db path);
  db

let hit_ids db_path db query =
  match
    Duck_fts.search_embedded ~db_path db "docs_fts" query 1000
  with
  | Ok (_, hits) ->
      List.map
        (fun (_, cells) ->
          match cells with
          | Duck_db.Text id :: _ -> id
          | _ -> "?")
        hits
  | Error _ -> [ "<err>" ]

let hit_scores db_path db query =
  match
    Duck_fts.search_embedded ~db_path db "docs_fts" query 1000
  with
  | Ok (_, hits) ->
      List.map
        (fun (score, cells) ->
          ( (match cells with
             | Duck_db.Text id :: _ -> id
             | _ -> "?"),
            score ))
        hits
  | Error _ -> []

let approx a b = abs_float (a -. b) <= 1e-6 +. (1e-6 *. abs_float b)

(* main mixed corpus; c14 is e + combining acute *)
let docs =
  [ ("c01", "中文搜索数据库系统");
    ("c02", "数据库索引与查询优化");
    ("c03", "the café serves crème brûlée daily");
    ("c04", "cafe racer motorcycles and coffee");
    ("c05", "東京スカイツリーと浅草寺");
    ("c06", "한국어 검색 엔진 테스트");
    ("c07", "naïve façade señor über cool");
    ("c08", "mixed 中文 and english 数据库 text");
    ("c09", "搜索");
    ("c10", "中");
    ("c11", "Zürich Hauptbahnhof trains");
    ("c12", "her résumé lists jobs");
    ("c13", "resume writing tips daily");
    ("c14", "cafe\xcc\x81 combining mark form");
    ("c15", "ΑΘΉΝΑ city guide");
    ("c16", "straße in berlin");
    ("c17", "søren æther notes") ]

(* Latin-only corpus: token counts identical to
   sqlite unicode61 rd2, so bm25 scores pin exactly.
   Fixture: python3 sqlite3 3.45.1 FTS5 bm25(ft),
   tokenize='unicode61 remove_diacritics 2'. *)
let latin_docs =
  List.filter
    (fun (id, _) ->
      List.mem id
        [ "c03"; "c04"; "c07"; "c11"; "c12"; "c13"; "c14";
          "c15"; "c16"; "c17" ])
    docs

let latin_fixture =
  [ ("cafe",
     [ ("c14", -0.762140052); ("c04", -0.6914260266);
       ("c03", -0.6327200432) ]);
    ("creme brulee", [ ("c03", -3.0647688446) ]);
    ( "resume",
      [ ("c12", -1.2237754316); ("c13", -1.2237754316) ] );
    ("naive", [ ("c07", -1.6745644202) ]);
    ("zurich", [ ("c11", -2.0561107438) ]);
    ("αθήνα", [ ("c15", -2.0561107438) ]) ]

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  (* ---- tokenizer unit shape ---- *)
  check "tokenize CJK interleaved uni+bigram"
    (Duck_fts.tokenize "中文搜索"
     = [ "中"; "中文"; "文"; "文搜"; "搜"; "搜索"; "索" ]);
  check "tokenize diacritic + case fold"
    (Duck_fts.tokenize "Café Über" = [ "cafe"; "uber" ]);
  check "tokenize latin/CJK boundary"
    (Duck_fts.tokenize "a中b" = [ "a"; "中"; "b" ]);
  check "tokenize hangul uni+bigram"
    (Duck_fts.tokenize "한국어"
     = [ "한"; "한국"; "국"; "국어"; "어" ]);
  check "tokenize kanji/kana one run"
    (Duck_fts.tokenize "東京スカイ"
     = [ "東"; "東京"; "京"; "京ス"; "ス"; "スカ"; "カ";
         "カイ"; "イ" ]);
  check "tokenize combining mark dropped"
    (Duck_fts.tokenize "cafe\xcc\x81" = [ "cafe" ]);
  check "tokenize punctuation/underscore separators"
    (Duck_fts.tokenize "hello,world! foo_bar"
     = [ "hello"; "world"; "foo"; "bar" ]);
  check "tokenize CJK punctuation separator"
    (Duck_fts.tokenize "中。" = [ "中" ]);
  check "tokenize empty / separators only"
    (Duck_fts.tokenize "" = [] && Duck_fts.tokenize "!!! " = []);
  (* ---- main corpus queries ---- *)
  let dir = tmpdir () in
  let db_path = Filename.concat dir "mixed.duck" in
  let db = seed_db db_path docs in
  let q name query expected =
    check name (hit_ids db_path db query = expected)
  in
  (* diacritic/case alignment with sqlite rd2 *)
  q "cafe hits accented+plain+combining" "cafe"
    [ "c14"; "c04"; "c03" ];
  q "café query folds" "café" [ "c14"; "c04"; "c03" ];
  q "CAFÉ query folds" "CAFÉ" [ "c14"; "c04"; "c03" ];
  q "creme brulee" "creme brulee" [ "c03" ];
  q "naive facade senor uber" "naive" [ "c07" ];
  q "facade" "facade" [ "c07" ];
  q "senor" "senor" [ "c07" ];
  q "uber" "uber" [ "c07" ];
  q "resume both forms" "resume" [ "c12"; "c13" ];
  q "zurich" "zurich" [ "c11" ];
  q "ZÜRICH" "ZÜRICH" [ "c11" ];
  q "greek tonos kept like sqlite" "αθήνα" [ "c15" ];
  q "greek tonos-less misses like sqlite" "αθηνα" [];
  q "strasse misses like sqlite (ß kept)" "strasse" [];
  q "straße hits" "straße" [ "c16" ];
  q "soren misses like sqlite (ø kept)" "soren" [];
  q "søren hits" "søren" [ "c17" ];
  q "aether misses like sqlite (æ kept)" "aether" [];
  q "æther hits" "æther" [ "c17" ];
  (* CJK widening (sqlite: exact-token only / empty).
     Phase 278: bm25 length counts a CJK segment as
     one sqlite token, so pure-CJK docs tie on length
     and order by insertion ord; the mixed doc c08
     (6 sqlite tokens) ranks after them. *)
  q "CJK bigram substring" "搜索" [ "c01"; "c09" ];
  q "CJK single char unigram" "中" [ "c01"; "c10"; "c08" ];
  q "CJK substring 数据" "数据" [ "c01"; "c02"; "c08" ];
  q "CJK 数据库" "数据库" [ "c01"; "c02"; "c08" ];
  q "CJK phrase 中文搜索" "\"中文搜索\"" [ "c01" ];
  q "CJK phrase 搜索数据库" "\"搜索数据库\"" [ "c01" ];
  q "CJK phrase non-adjacent misses" "\"中文 数据库\"" [];
  q "kanji 東京" "東京" [ "c05" ];
  q "katakana スカイ" "スカイ" [ "c05" ];
  q "kanji 浅草" "浅草" [ "c05" ];
  q "hangul 검색 (sqlite aligned)" "검색" [ "c06" ];
  q "hangul substring 한국" "한국" [ "c06" ];
  q "hangul single char 한" "한" [ "c06" ];
  q "mixed 中文 english" "中文 english" [ "c08" ];
  q "CJK 优化" "优化" [ "c02" ];
  q "CJK prefix 搜*" "搜*" [ "c01"; "c09" ];
  q "CJK absent bigram 搜寻" "搜寻" [];
  q "CJK cross-boundary bigram 文数 absent" "文数" [];
  q "ascii english in mixed doc" "english" [ "c08" ];
  check "stats docs=17"
    (match Duck_fts.stats_embedded ~db_path db "docs_fts" with
     | Ok st -> st.Duck_fts.docs = 17 && st.Duck_fts.terms > 0
     | Error _ -> false);
  (* ---- Latin-only bm25 score fixture ---- *)
  let latin_path = Filename.concat dir "latin.duck" in
  let latin_db = seed_db latin_path latin_docs in
  List.iter
    (fun (query, expected) ->
      let hits = hit_scores latin_path latin_db query in
      check
        (Printf.sprintf "latin bm25 order %s" query)
        (List.map fst hits = List.map fst expected);
      check
        (Printf.sprintf "latin bm25 scores %s" query)
        (List.length hits = List.length expected
         && List.for_all2
              (fun (_, got) (_, want) -> approx got want)
              hits expected))
    latin_fixture;
  (* ---- old-tokenizer sidecar rebuilt ---- *)
  let sidecar = db_path ^ ".ftsidx" in
  ignore (hit_ids db_path db "cafe");
  let header =
    let ic = open_in_bin sidecar in
    let s = really_input_string ic 9 in
    close_in ic;
    s
  in
  check "sidecar magic DUCKFTS6 (phase254)" (header = "DUCKFTS6\n");
  (* downgrade the magic in place: payload digest
     still valid, but the old tokenizer version must
     not be trusted *)
  let raw =
    let ic = open_in_bin sidecar in
    let s = really_input_string ic (in_channel_length ic) in
    close_in ic;
    s
  in
  let oc = open_out_bin sidecar in
  output_string oc "DUCKFTS1\n";
  output_string oc (String.sub raw 9 (String.length raw - 9));
  close_out oc;
  let mgr = Duck_fts.create_manager db_path in
  check "old-magic sidecar ignored (source=build)"
    (match Duck_fts.stats mgr db "docs_fts" with
     | Ok st -> st.Duck_fts.source = "build"
     | Error _ -> false);
  check "results correct after old sidecar rebuild"
    (hit_ids db_path db "搜索" = [ "c01"; "c09" ]);
  check "rebuilt sidecar loads (source=sidecar)"
    (match
       Duck_fts.stats_embedded ~db_path db "docs_fts"
     with
     | Ok st -> (st.Duck_fts.source = "sidecar"
        (* phase251: embedded manager cache *)
        || st.Duck_fts.source = "cache")
     | Error _ -> false);
  (* ---- daemon twin smoke ---- *)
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
  ignore (call "create_table" [ "docs"; "id"; "body" ]);
  ignore (call "row_put" [ "docs"; "Tk1"; "T中文搜索系统" ]);
  ignore (call "row_put" [ "docs"; "Tk2"; "Tcafé menu" ]);
  ignore (call "fts_create" [ "docs_fts"; "docs"; "body" ]);
  let daemon_ids query =
    match call "fts_bm25" [ "docs_fts"; query ] with
    | Ok (n :: _ncols :: rest) ->
        let rec go acc = function
          | _score :: id :: _body :: rest ->
              go
                (String.sub id 1 (String.length id - 1) :: acc)
                rest
          | _ -> List.rev acc
        in
        (int_of_string n, go [] rest)
    | _ -> (-1, [])
  in
  check "daemon CJK substring query"
    (daemon_ids "搜索" = (1, [ "k1" ]));
  check "daemon diacritic query"
    (daemon_ids "cafe" = (1, [ "k2" ]));
  check "daemon single-char query"
    (daemon_ids "系" = (1, [ "k1" ]));
  ignore (call "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase202: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
