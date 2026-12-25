(* Phase 78: duck-side MATCH under a derived FTS5
   spec.  The fixture is the phase-75 shape extended
   (categories 'L*'/'Lu Ll'/''/'N*'/'XX'/'Mn L*',
   tokenchars, separators, porter+tokenchars,
   remove_diacritics 0/1/2 interactions, external and
   contentless tables), built by the real sqlite3 CLI
   through Sqlite_store, imported to duck, and queried
   in duck with Sqlite_file.fts_match_query under the
   derived spec.  Expected rowid orders below are the
   sqlite3 3.45.1 bm25 orders for the same 89 queries
   on the source fixture (pre-phase, session_search's
   fixed porter/rd2 tokenization ordered 31 of the 89
   differently); the test also prints every hit with
   its bm25 score and leaves the fixture in the temp
   dir for the Python sqlite3 differential recorded
   in docs/DUCK-DB.md phase 78.  Synthetic fixture
   only; never touches a real opencode.db. *)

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

let seed db =
  exec_ok db
    "CREATE VIRTUAL TABLE ft_tok USING fts5(title, body, tag UNINDEXED, tokenize=\"unicode61 tokenchars '_-.'\", prefix='2 3')";
  exec_ok db
    "INSERT INTO ft_tok(rowid,title,body,tag) VALUES (1,'foo_bar baz-qux','a.b.c x86_64 file.tar.gz','t1'),(2,'FOO_BAR other','under_score dash-es dot.net','t2'),(3,'café 数据库','naïve résumé 中文搜索','t3'),(4,'plain words here','nothing special at all','t4'),(5,'a_b a_b a_b','repeated terms repeat','t5')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_sep USING fts5(a, tokenize=\"unicode61 remove_diacritics 0 separators 'aA'\");\n\
     INSERT INTO ft_sep(rowid,a) VALUES (1,'banana split'),(2,'Apple banana'),(3,'xyz'),(4,'CAFÉ café');\n\
     CREATE VIRTUAL TABLE ft_cat USING fts5(a, b, tokenize=\"unicode61 categories 'L*'\");\n\
     INSERT INTO ft_cat(rowid,a,b) VALUES (1,'abc123 x9','hello42world'),(2,'only letters','数据库abc'),(3,'q\205\184q private\238\128\128use','mark a\204\129b end'),(4,'abc abc123','x9 x');\n\
     CREATE VIRTUAL TABLE ft_cat2 USING fts5(a, tokenize=\"unicode61 categories 'Lu Ll' tokenchars '5_'\");\n\
     INSERT INTO ft_cat2(rowid,a) VALUES (1,'Ab5 Cd_9'),(2,'x5y Zz'),(3,'AB5 ab5');\n\
     CREATE VIRTUAL TABLE ft_catempty USING fts5(a, tokenize=\"unicode61 categories '' tokenchars 'a'\");\n\
     INSERT INTO ft_catempty(rowid,a) VALUES (1,'banana'),(2,'xyz a'),(3,'a\204\129b'),(4,'aaa bbb')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_porter_tok USING fts5(a, tokenize=\"porter unicode61 tokenchars '_'\");\n\
     INSERT INTO ft_porter_tok(rowid,a) VALUES (1,'running_dogs running'),(2,'databases database'),(3,'run_dog runs'),(4,'database_pages running_dogs');\n\
     CREATE VIRTUAL TABLE ft_mn USING fts5(a, tokenize=\"unicode61 remove_diacritics 1 categories 'Mn L*'\");\n\
     INSERT INTO ft_mn(rowid,a) VALUES (1,'a \204\129 b'),(2,'a b'),(3,'\204\129'),(4,'café'),(5,'\204\129 \204\129 a');\n\
     CREATE VIRTUAL TABLE ft_repeat USING fts5(a, tokenize=\"unicode61 categories 'N*' categories 'L*' tokenchars '_' separators '_' tokenchars '-'\");\n\
     INSERT INTO ft_repeat(rowid,a) VALUES (1,'a_b c-d e5f'),(2,'x_y z-w'),(3,'c-d c-d');\n\
     CREATE VIRTUAL TABLE ft_xx USING fts5(a, tokenize=\"unicode61 remove_diacritics 0 categories 'XX'\");\n\
     INSERT INTO ft_xx(rowid,a) VALUES (1,'abc q\205\184q 123'),(2,'plain'),(3,'\205\184\205\184 abc')";
  exec_ok db
    "CREATE VIRTUAL TABLE ft_rd2 USING fts5(a, tokenize=\"unicode61 remove_diacritics 2 tokenchars '_'\");\n\
     INSERT INTO ft_rd2(rowid,a) VALUES (1,'café_x naïve'),(2,'cafe x'),(3,'CAFÉ_X café'),(4,'résumé_db resume');\n\
     CREATE VIRTUAL TABLE ft_sep2 USING fts5(a, tokenize=\"unicode61 separators '_'\");\n\
     INSERT INTO ft_sep2(rowid,a) VALUES (1,'foo_bar baz'),(2,'foo bar_bar'),(3,'bar foo_bar foo');\n\
     CREATE VIRTUAL TABLE ft_catn USING fts5(a, tokenize=\"unicode61 categories 'N*' tokenchars 'x'\");\n\
     INSERT INTO ft_catn(rowid,a) VALUES (1,'abc123 x9'),(2,'123 456'),(3,'a1b2 x123x')";
  exec_ok db
    "CREATE TABLE src_tok (id INTEGER PRIMARY KEY, title, body);\n\
     INSERT INTO src_tok VALUES (10,'duck_db notes','the duck_db stores rows'),(3,'cooking','rice and travel'),(7,'compiler','writes database_pages');\n\
     CREATE VIRTUAL TABLE ft_ext USING fts5(title, body, content='src_tok', content_rowid='id', tokenize=\"unicode61 tokenchars '_'\");\n\
     INSERT INTO ft_ext(ft_ext) VALUES('rebuild');\n\
     CREATE VIRTUAL TABLE ft_cl USING fts5(a, b, content='', tokenize=\"unicode61 tokenchars '_'\");\n\
     INSERT INTO ft_cl(rowid,a,b) VALUES (1,'foo_bar baz','hello_world'),(2,'plain','x_y z'),(3,'hello_world hello_world','foo_bar')"

let queries =
  [
    ("ft_tok", [("foo_bar", [1L; 2L]); ("\"baz-qux\"", [1L]); ("\"a.b.c\"", [1L]); ("foo*", [1L; 2L]); ("title:foo_bar", [1L; 2L]); ("body:foo_bar", []); ("x86_64", [1L]); ("\"file.tar.gz\"", [1L]); ("a_b", [5L]); ("caf\195\169", [3L]); ("\"foo_bar baz-qux\"", [1L]); ("foo_bar OR plain", [4L; 1L; 2L]); ("foo_bar NOT other", [1L]); ("^foo_bar", [1L; 2L]); ("NEAR(foo_bar other,2)", [2L]); ("tag:t1", [])]);
    ("ft_sep", [("banana", [1L; 2L]); ("b", [1L; 2L]); ("n", [1L; 2L]); ("caf\195\169", [4L]); ("CAF\195\137", [4L]); ("\"b n\"", [1L; 2L]); ("split", [1L]); ("xyz", [3L])]);
    ("ft_cat", [("abc123", [4L; 1L]); ("123", []); ("\"abc x\"", [1L]); ("abc*", [4L; 1L]); ("x9", [4L; 1L]); ("hello42world", [1L]); ("\230\149\176\230\141\174\229\186\147", []); ("private", [3L]); ("\"q\205\184q\"", [3L])]);
    ("ft_cat2", [("Ab5", [3L; 1L]); ("ab5", [3L; 1L]); ("Cd_9", [1L]); ("x5y", [2L]); ("zz", [2L]); ("AB5", [3L; 1L])]);
    ("ft_catempty", [("banana", [1L]); ("a", [1L; 2L; 3L]); ("aaa", [4L]); ("xyz", []); ("b", [])]);
    ("ft_porter_tok", [("running_dogs", [1L; 4L]); ("running", [1L; 3L]); ("run*", [1L; 3L; 4L]); ("databases", [2L]); ("database_pages", [4L]); ("\"running_dogs running\"", [1L]); ("runs", [1L; 3L])]);
    ("ft_mn", [("a", [2L; 1L; 5L]); ("\"\204\129\"", [3L; 5L; 1L]); ("cafe", [4L]); ("caf\195\169", [4L]); ("b", [2L; 1L])]);
    ("ft_repeat", [("a_b", [1L]); ("\"c-d\"", [3L; 1L]); ("e5f", [1L]); ("x_y", [2L]); ("\"z-w\"", [2L])]);
    ("ft_xx", [("abc", []); ("123", []); ("\"q\205\184q\"", [1L]); ("plain", [])]);
    ("ft_rd2", [("caf\195\169_x", [1L; 3L]); ("cafe_x", [1L; 3L]); ("cafe", [2L; 3L]); ("r\195\169sum\195\169_db", [4L]); ("resume_db", [4L]); ("naive", [1L])]);
    ("ft_sep2", [("foo_bar", [1L; 2L; 3L]); ("foo", [3L; 1L; 2L]); ("bar", [2L; 3L; 1L]); ("\"foo bar\"", [1L; 2L; 3L])]);
    ("ft_catn", [("123", [1L; 2L]); ("x9", [1L]); ("abc123", [1L; 2L]); ("x123x", [3L]); ("456", [2L])]);
    ("ft_ext", [("duck_db", [10L]); ("database_pages", [7L]); ("title:duck_db", [10L]); ("cooking", [3L])]);
    ("ft_cl", [("foo_bar", [1L; 3L]); ("hello_world", [3L; 1L]); ("a:hello_world", [3L]); ("b:hello_world", [1L]); ("x_y", [2L])]);
  ]

let () =
  let dir = temp_dir "duck78" in
  let fixture = Filename.concat dir "fixture.db" in
  let db = open_sqlite fixture in
  seed db;
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\n%!" fixture;
  let duck, report = die (S.import_to_duck fixture) in
  check "import nothing skipped"
    (report.S.ir_skipped = []);
  let options, sor =
    die (S.write_options_of_sqlite_file fixture)
  in
  check "derivation fts5 tables"
    (sor.S.sor_fts5_tables = 14
     && List.length options.S.wo_fts5 = 14);
  let spec_of name = List.assoc name options.S.wo_fts5 in
  let hits name query =
    die (S.fts_match_query duck name (spec_of name) query)
  in
  let rowids name query =
    List.map (fun h -> h.S.fm_rowid) (hits name query)
  in
  List.iter
    (fun (name, table_queries) ->
      let all_ok = ref true in
      List.iter
        (fun (query, expected) ->
          let hs = hits name query in
          Printf.printf "MATCH %s\t%s\t%s\n%!" name query
            (String.concat ","
               (List.map
                  (fun h ->
                    Printf.sprintf "%Ld:%.17g" h.S.fm_rowid
                      h.S.fm_bm25)
                  hs));
          if List.map (fun h -> h.S.fm_rowid) hs <> expected
          then begin
            all_ok := false;
            Printf.printf
              "order mismatch %s %S: got %s want %s\n%!"
              name query
              (String.concat ","
                 (List.map
                    (fun h -> Int64.to_string h.S.fm_rowid)
                    hs))
              (String.concat ","
                 (List.map Int64.to_string expected))
          end)
        table_queries;
      check
        (Printf.sprintf "%s %d queries sqlite order" name
           (List.length table_queries))
        !all_ok)
    queries;
  let extra_queries = [
    ("ft_tok", [("NEAR(\"foo_bar\" \"baz-qux\",0)", [1L]); ("NEAR(foo_bar other,0)", [2L]); ("{title}:foo_bar", [1L; 2L]); ("title:(foo_bar NOT other)", [1L]); ("^\"foo_bar baz-qux\"", [1L]); ("body:(x86_64 OR under_score)", [1L; 2L]); ("foo_bar AND (other OR plain)", [2L])]);
    ("ft_cat", [("NEAR(abc x,0)", [1L]); ("NEAR(abc x,5)", [1L]); ("^abc", [1L; 4L]); ("a:abc", [4L; 1L]); ("b:abc", []); ("{a b}:x", [4L; 1L]); ("abc OR x AND hello", [1L; 4L]); ("\"abc\"", [4L; 1L])]);
    ("ft_porter_tok", [("NEAR(running dogs,1)", []); ("run_dog", [3L]); ("\"run dog\"", []); ("^running_dogs", [1L]); ("running OR databases AND database", [2L; 1L; 3L])]);
    ("ft_mn", [("NEAR(a b,1)", [2L; 1L]); ("NEAR(a b,0)", [2L]); ("^a", [2L; 1L]); ("\"\204\129 a\"", [5L]); ("a b NOT cafe", [2L; 1L])]);
    ("ft_sep", [("NEAR(b n,0)", [1L; 2L]); ("^b", [1L]); ("banana*", [1L; 2L]); ("\"banana split\"", [1L])]);
    ("ft_cl", [("{a b}:hello_world", [3L; 1L]); ("a:(foo_bar OR hello_world)", [3L; 1L]); ("NEAR(foo_bar baz,0)", [1L])]);
    ("ft_ext", [("{title body}:duck_db", [10L]); ("body:duck_db", [10L]); ("NEAR(duck_db notes,0)", [10L])]);
    ("ft_catempty", [("NEAR(a a,0)", [1L; 2L; 3L]); ("^a", [2L; 3L; 1L]); ("aaa*", [4L])]);
  ] in
  check "extra 38 syntax queries sqlite order"
    (List.for_all
       (fun (name, table_queries) ->
         List.for_all
           (fun (query, expected) ->
             let hs = hits name query in
             Printf.printf "MATCH %s\t%s\t%s\n%!" name query
               (String.concat ","
                  (List.map
                     (fun h ->
                       Printf.sprintf "%Ld:%.17g" h.S.fm_rowid
                         h.S.fm_bm25)
                     hs));
             List.map (fun h -> h.S.fm_rowid) hs = expected)
           table_queries)
       extra_queries);
  (* bm25 weights: body weight flips ft_cl hello_world *)
  check "bm25 weights argument"
    (List.map
       (fun h -> h.S.fm_rowid)
       (die
          (S.fts_match_query duck "ft_cl" (spec_of "ft_cl")
             ~weights:[ 1.0; 10.0 ] "hello_world"))
     = [ 1L; 3L ]
     && rowids "ft_cl" "hello_world" = [ 3L; 1L ]);
  check "bm25 weights length refused"
    (match
       S.fts_match_query duck "ft_cl" (spec_of "ft_cl")
         ~weights:[ 1.0 ] "hello_world"
     with
     | Error msg -> contains msg "weights"
     | Ok _ -> false);
  (* column set / group / nested intersection *)
  check "column set and group"
    (rowids "ft_tok" "{title body}:foo_bar" = [ 1L; 2L ]
     && rowids "ft_tok" "title:(foo_bar OR plain)"
        = [ 4L; 1L; 2L ]
     && rowids "ft_tok" "title:(body:foo_bar)" = []);
  check "phrase last-token prefix"
    (rowids "ft_tok" "\"foo_bar baz\"*" = [ 1L ]
     && rowids "ft_sep2" "\"foo ba\"*" = [ 1L; 2L; 3L ]);
  check "zero-token leaf in boolean and NEAR"
    (rowids "ft_cat" "123 OR abc" = [ 4L; 1L ]
     && rowids "ft_cat" "abc AND 123" = []
     && rowids "ft_cat" "abc NOT 123" = [ 4L; 1L ]
     && rowids "ft_cat" "NEAR(abc 123, 1)" = [ 4L; 1L ]
     && rowids "ft_cat" "NEAR(123, 1)" = []);
  check "unknown column named error"
    (match S.fts_match_query duck "ft_tok" (spec_of "ft_tok")
             "nosuch:foo" with
     | Error msg -> contains msg "no such column: nosuch"
     | Ok _ -> false);
  (* detail=column/none refusals mirror sqlite *)
  let detail_spec detail =
    { (spec_of "ft_sep2") with S.wf_detail = detail }
  in
  check "detail=column phrase/NEAR/anchor refused, term ok"
    (let spec = detail_spec S.Wfts_detail_column in
     let err q =
       match S.fts_match_query duck "ft_sep2" spec q with
       | Error msg -> msg
       | Ok _ -> ""
     in
     contains (err "\"foo bar\"") "phrase queries"
     && contains (err "NEAR(foo bar, 1)") "NEAR queries"
     && contains (err "^foo") "phrase queries"
     && die (S.fts_match_query duck "ft_sep2" spec "foo")
        |> List.map (fun h -> h.S.fm_rowid)
        = [ 3L; 1L; 2L ]);
  check "detail=none column filter refused"
    (match
       S.fts_match_query duck "ft_sep2"
         (detail_spec S.Wfts_detail_none) "a:foo"
     with
     | Error msg -> contains msg "column queries"
     | Ok _ -> false);
  (* carried averages: N/avg from the blob, dead docs
     keep counting (contentless delete semantics) *)
  check "carried averages blob drives bm25"
    (let spec =
       { (spec_of "ft_sep2") with
         S.wf_averages = Some "\010\036" }
       (* N=10 docs, 30 total tokens *)
     in
     let hs = die (S.fts_match_query duck "ft_sep2" spec "foo") in
     let plain = hits "ft_sep2" "foo" in
     List.map (fun h -> h.S.fm_rowid) hs
     = List.map (fun h -> h.S.fm_rowid) plain
     && List.for_all2
          (fun a b -> a.S.fm_bm25 <> b.S.fm_bm25)
          hs plain);
  (* manual ascii / trigram specs on a duck table *)
  let manual = Duck_db.open_db () in
  die (Duck_db.create_table manual "docs" [ "a" ]);
  die
    (Duck_db.import_rows manual "docs"
       [ [ Duck_db.Text "database data" ];
         [ Duck_db.Text "data" ];
         [ Duck_db.Text "caf\xc3\xa9_x" ] ]);
  let manual_spec tokenizer =
    { S.wf_columns = [ ("a", false) ];
      wf_tokenizer = tokenizer;
      wf_porter = false;
      wf_prefix = [];
      wf_detail = S.Wfts_detail_full;
      wf_columnsize = true;
      wf_content = S.Wfts_contentful;
      wf_pretokenized = false;
      wf_averages = None }
  in
  check "ascii spec duck MATCH"
    (List.map
       (fun h -> h.S.fm_rowid)
       (die
          (S.fts_match_query manual "docs"
             (manual_spec S.Wfts_ascii) "data"))
     = [ 2L; 1L ]);
  check "trigram spec duck MATCH"
    (List.map
       (fun h -> h.S.fm_rowid)
       (die
          (S.fts_match_query manual "docs"
             (manual_spec (S.Wfts_trigram (false, 0)))
             "data"))
     = [ 2L; 1L ]);
  check "unknown table named error"
    (match
       S.fts_match_query manual "nope"
         (manual_spec S.Wfts_ascii) "data"
     with
     | Error msg -> contains msg "no such table"
     | Ok _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
