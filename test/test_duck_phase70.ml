(* Phase 70: FTS realistic-shape corpus same-order expansion.

   Synthetic realistic-shape corpus (long docs, multi-column
   title/summary/user/assistant, code/Chinese/punctuation
   mixes, repeated-term frequency distributions, diacritics,
   Greek/Cyrillic case, emoji-joined tokens, alphanumeric
   porter suffixes, >64K-char docs) differentially ordered
   duck FTS vs sqlite FTS5 bm25(3.0, 2.0, 1.5, 1.0), session
   order and per-session match order.  Synthetic data only,
   isolated temp dirs; never touches a real opencode.db.

     dune build -j 2 test/test_duck_phase70.exe
     _build/default/test/test_duck_phase70.exe *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let open_ok path =
  match Sqlite_store.open_store path with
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

(* ---------- deterministic corpus generation ---------- *)

let rng_state = ref 0x2545F491

let rng () =
  (* xorshift32 *)
  let x = ref !rng_state in
  x := !x lxor (!x lsl 13);
  x := !x lxor (!x lsr 17);
  x := !x lxor (!x lsl 5);
  rng_state := !x land 0x3fffffff;
  !rng_state

let pick pool =
  (* Zipf-ish: square the uniform draw so head terms dominate *)
  let n = Array.length pool in
  let u = float_of_int (rng () mod 100000) /. 100000.0 in
  pool.(min (n - 1) (int_of_float (u *. u *. float_of_int n)))

let common =
  [|
    "the"; "and"; "of"; "to"; "a"; "in"; "is"; "it"; "for"; "on";
    "with"; "as"; "by"; "this"; "that"; "from"; "or"; "an"; "be";
    "are"; "was"; "not"; "but"; "we"; "when"; "then"; "so"; "if";
  |]

let tech =
  [|
    "database"; "databases"; "migration"; "migrations"; "running";
    "runs"; "runner"; "relational"; "relations"; "parser"; "parsing";
    "compiler"; "compiling"; "index"; "indexes"; "query"; "queries";
    "session"; "sessions"; "message"; "messages"; "storage"; "cache";
    "caching"; "token"; "tokens"; "search"; "searching"; "error";
    "errors"; "failure"; "failures"; "retry"; "retries"; "timeout";
    "connection"; "connections"; "schema"; "table"; "tables";
    "column"; "columns"; "transaction"; "locking"; "locks"; "wal";
    "checkpoint"; "vacuum"; "trigger"; "triggers"; "view"; "views";
    "cooking"; "recipes"; "geology"; "samples"; "weekly"; "report";
    "summary"; "notes"; "plan"; "work"; "fieldwork"; "surveys";
  |]

let code_bits =
  [|
    "snake_case"; "camelCase"; "PascalCase"; "session_search";
    "duck_db.ml"; "node.js"; "v2.5.1"; "ERR_404"; "error-code";
    "state-of-the-art"; "don't"; "https://example.com/path?q=1";
    "/home/user/project/lib/session_search.ml"; "C++"; "c#"; ".net";
    "abc123s"; "test123ing"; "http2"; "0x1F"; "a+b"; "x86_64";
    "build_all"; "OPENCODE_DUCK_FTS=scan"; "bm25(session_search)";
    "foo(bar, baz)"; "[link](https://example.com)"; "`inline_code`";
    "key=value"; "user@example.com"; "#tag"; "@mention"; "$HOME";
  |]

let chinese_bits =
  [|
    "数据库"; "迁移"; "失败"; "重试"; "日志"; "检查"; "需要";
    "数据库迁移"; "索引"; "查询"; "性能"; "优化"; "编译"; "增量";
    "定义"; "图存储"; "会话"; "消息"; "搜索"; "排序"; "一致";
    "数据库。迁移"; "失败，需要重试"; "检查日志：确认问题";
    "性能优化；先测量"; "这是什么？"; "完成！"; "（备注）";
    "《手册》"; "【重要】"; "数据库、索引、查询"; "迁移——重试";
  |]

let intl_bits =
  [|
    "café"; "naïve"; "résumé"; "Müller"; "Straße"; "Æsop"; "œuvre";
    "façade"; "ñandú"; "ābc"; "őrség"; "școală"; "čau"; "žluťoučký";
    "ğış"; "İSTANBUL"; "ΑΛΦΑ"; "Ωμέγα"; "ПРИВЕТ"; "ԵՐԵՒԱՆ";
    "日本語"; "한국어"; "カタカナ"; "eclair"; "cafe\u{301}";
  |]

let sentence () =
  let n = 4 + (rng () mod 14) in
  let words =
    List.init n (fun _ ->
        let r = rng () mod 100 in
        if r < 34 then pick common
        else if r < 72 then pick tech
        else if r < 84 then pick code_bits
        else if r < 95 then pick chinese_bits
        else pick intl_bits)
  in
  String.concat " " words ^ pick [| "."; "."; "."; "!"; "?"; "。"; "…" |]

let paragraph sentences =
  String.concat " " (List.init sentences (fun _ -> sentence ()))

let doc_text ~sentences =
  let paras = 1 + (rng () mod 4) in
  String.concat "\n\n"
    (List.init paras (fun _ ->
         paragraph (max 1 (sentences / paras))))

type corpus_doc = {
  sid : string;
  title : string;
  directory : string;
  updated : int64;
  messages : (string * string * string) list;
  parts : (string * int * string) list; (* message id, ordinal, text *)
}

let user_data text =
  Json.to_string (Json.Object [ ("text", Json.String text) ])

let assistant_data text =
  Json.to_string
    (Json.Object
       [
         ( "time",
           Json.Object [ ("completed", Json.Number "1700000000000") ] );
         ( "content",
           Json.Array
             [
               Json.Object
                 [
                   ("type", Json.String "text");
                   ("text", Json.String text);
                 ];
             ] );
       ])

let streaming_data text =
  Json.to_string
    (Json.Object
       [
         ( "content",
           Json.Array
             [
               Json.Object
                 [
                   ("type", Json.String "text");
                   ("text", Json.String text);
                 ];
             ] );
       ])

let compaction_data text =
  Json.to_string
    (Json.Object
       [
         ("status", Json.String "completed");
         ("summary", Json.String text);
       ])

let generated =
  List.init 140 (fun i ->
      let sid = Printf.sprintf "ses_g%03d" i in
      let title =
        match i mod 7 with
        | 0 -> "Database migration " ^ pick tech
        | 1 -> "数据库迁移 " ^ pick chinese_bits
        | 2 -> pick code_bits ^ " " ^ pick tech
        | 3 -> pick intl_bits ^ " " ^ pick tech
        | 4 -> String.capitalize_ascii (pick tech) ^ " " ^ pick tech
        | 5 -> "Weekly " ^ pick tech ^ " report"
        | _ -> pick tech ^ " " ^ pick tech ^ " " ^ pick common
      in
      let directory =
        match i mod 3 with
        | 0 -> "/work/app"
        | 1 -> "/work/other"
        | _ -> "/work/docs"
      in
      (* long tail: some sessions carry long assistant docs *)
      let assistant_sentences =
        match i mod 10 with
        | 0 -> 220
        | 1 -> 90
        | 2 -> 40
        | _ -> 6 + (rng () mod 18)
      in
      let messages =
        [
          ( sid ^ "_u1",
            "user",
            user_data (doc_text ~sentences:(3 + (rng () mod 20))) );
          ( sid ^ "_a1",
            "assistant",
            assistant_data (doc_text ~sentences:assistant_sentences) );
        ]
        @ (if i mod 3 = 0 then
             [
               ( sid ^ "_c1",
                 "compaction",
                 compaction_data (doc_text ~sentences:(4 + (rng () mod 10))) );
             ]
           else [])
        @ (if i mod 4 = 0 then
             [
               ( sid ^ "_u2",
                 "user",
                 user_data (doc_text ~sentences:(2 + (rng () mod 8))) );
             ]
           else [])
      in
      {
        sid;
        title;
        directory;
        updated = Int64.add 1700000000000L (Int64.of_int (i * 7919));
        messages;
        parts = [];
      })

let repeat_str s n =
  let b = Buffer.create (String.length s * n) in
  for _ = 1 to n do
    Buffer.add_string b s
  done;
  Buffer.contents b

let specials =
  let long_cn =
    repeat_str "数据库迁移失败，需要检查日志并重试。" 3400
    ^ " zebraquokka 数据库 "
    ^ repeat_str "数据库迁移失败，需要检查日志并重试。" 1600
    ^ " beyondcapquokka "
    ^ repeat_str "数据库迁移失败，需要检查日志并重试。" 400
  in
  let long_en =
    repeat_str "database migration running relational " 1600
    ^ " englishzebra "
    ^ repeat_str "database migration running relational " 600
  in
  [
    {
      sid = "ses_long_cn";
      title = "Long Chinese transcript";
      directory = "/work/app";
      updated = 1700001000000L;
      messages =
        [
          ("msg_long_cn_u", "user", user_data "数据库迁移为什么失败");
          ("msg_long_cn_a", "assistant", assistant_data long_cn);
        ];
      parts = [];
    };
    {
      sid = "ses_long_en";
      title = "Long English transcript";
      directory = "/work/other";
      updated = 1700001100000L;
      messages =
        [
          ("msg_long_en_u", "user", user_data "database migration log");
          ("msg_long_en_a", "assistant", assistant_data long_en);
        ];
      parts = [];
    };
    {
      sid = "ses_intl";
      title = "Ābc őrség școală čau";
      directory = "/work/docs";
      updated = 1700001200000L;
      messages =
        [
          ( "msg_intl_u",
            "user",
            user_data
              "žluťoučký ğış İSTANBUL café naïve résumé Müller \
               Straße Æsop œuvre façade ñandú ΑΛΦΑ Ωμέγα ПРИВЕТ \
               ԵՐԵՒԱՆ database" );
          ( "msg_intl_a",
            "assistant",
            assistant_data
              "the café in őrség serves résumé readers and the \
               database of școală notes" );
        ];
      parts = [];
    };
    {
      sid = "ses_code";
      title = "snake_case error-code node.js";
      directory = "/work/app";
      updated = 1700001300000L;
      messages =
        [
          ( "msg_code_u",
            "user",
            user_data
              "snake_case camelCase ERR_404 node.js v2.5.1 don't \
               C++ https://example.com/path abc123s test123ing \
               数据库running 数据库runs" );
          ( "msg_code_a",
            "assistant",
            assistant_data
              "the error code path in session_search.ml handles \
               snake case identifiers and the database" );
        ];
      parts = [];
    };
    {
      sid = "ses_emoji";
      title = "Emoji joins";
      directory = "/work/other";
      updated = 1700001400000L;
      messages =
        [
          ( "msg_emoji_u",
            "user",
            user_data
              "database😀test fix🐛bug deploy🚀now a×b c÷d \
               数据库。迁移，失败：重试；完成？" );
        ];
      parts = [];
    };
    {
      sid = "ses_freq1";
      title = "Frequency one";
      directory = "/work/app";
      updated = 1700001500000L;
      messages =
        [
          ( "msg_freq1_u",
            "user",
            user_data
              "quokka appears once among database migration words \
               and other ordinary session text here" );
        ];
      parts = [];
    };
    {
      sid = "ses_freq_many";
      title = "Frequency many";
      directory = "/work/app";
      updated = 1700001600000L;
      messages =
        [
          ( "msg_freq_many_u",
            "user",
            user_data
              (repeat_str "quokka " 40
              ^ "database migration "
              ^ repeat_str "ordinary words filling the document " 30) );
        ];
      parts = [];
    };
    {
      sid = "ses_freq_title";
      title = "Quokka title";
      directory = "/work/docs";
      updated = 1700001700000L;
      messages =
        [
          ( "msg_freq_title_u",
            "user",
            user_data "ordinary database migration session text" );
        ];
      parts = [];
    };
    {
      sid = "ses_freq_summary";
      title = "Summary weight";
      directory = "/work/docs";
      updated = 1700001800000L;
      messages =
        [
          ( "msg_freq_summary_c",
            "compaction",
            compaction_data "quokka quokka summary of database work" );
          ( "msg_freq_summary_u",
            "user",
            user_data "ordinary session text about cooking" );
        ];
      parts = [];
    };
    {
      sid = "ses_parts";
      title = "Part rows";
      directory = "/work/app";
      updated = 1700001900000L;
      messages =
        [
          ("msg_parts_u", "user", user_data "partonly question database");
          ( "msg_parts_a",
            "assistant",
            Json.to_string
              (Json.Object
                 [
                   ( "time",
                     Json.Object
                       [ ("completed", Json.Number "1700000000000") ] );
                   ("content", Json.Array []);
                 ]) );
        ];
      parts =
        [
          ("msg_parts_a", 0, "partonly zebra in the first part database");
          ("msg_parts_a", 1, "second part about migration and quokka");
        ];
    };
    {
      sid = "ses_punct_only";
      title = "!!! --- ...";
      directory = "/work/other";
      updated = 1700002000000L;
      messages =
        [
          ("msg_punct_u", "user", user_data "!!! --- ... ,,, ;;;");
          ( "msg_punct_a",
            "assistant",
            assistant_data "database after punctuation" );
        ];
      parts = [];
    };
    {
      sid = "ses_streaming";
      title = "Streaming excluded";
      directory = "/work/other";
      updated = 1700002100000L;
      messages =
        [
          ("msg_stream_u", "user", user_data "ordinary database text");
          ( "msg_stream_a",
            "assistant",
            streaming_data "streamingonlyquokka database" );
        ];
      parts = [];
    };
    {
      sid = "ses_title_only";
      title = "Titleonlyquokka database";
      directory = "/work/docs";
      updated = 1700002200000L;
      messages = [];
      parts = [];
    };
  ]

let corpus = generated @ specials

(* ---------- seeding both backends with identical rows ---------- *)

let seed_sqlite () =
  let dir = temp_dir "duck70_fts_sql" in
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let db = open_ok (Filename.concat dir "opencode.db") in
  exec_ok db Sqlite_store.schema_sql;
  exec_ok db
    "INSERT INTO project (id, worktree, sandboxes, time_created, \
     time_updated) VALUES ('proj1', '/work', '[]', 1, 1);";
  List.iter
    (fun doc ->
      exec_ok db
        (Printf.sprintf
           "INSERT INTO session_v2 (id, project_id, slug, directory, \
            title, version, time_created, time_updated) VALUES (%s, \
            'proj1', 's', %s, %s, '2.5.1', 1700000000000, %Ld);"
           (Sqlite_store.sql_text doc.sid)
           (Sqlite_store.sql_text doc.directory)
           (Sqlite_store.sql_text doc.title) doc.updated);
      List.iteri
        (fun i (mid, type_, data) ->
          exec_ok db
            (Printf.sprintf
               "INSERT INTO session_message (id, session_id, type, seq, \
                time_created, time_updated, data) VALUES (%s, %s, %s, \
                %d, 1700000001000, 1700000001000, %s);"
               (Sqlite_store.sql_text mid)
               (Sqlite_store.sql_text doc.sid)
               (Sqlite_store.sql_text type_) i
               (Sqlite_store.sql_text data)))
        doc.messages;
      List.iter
        (fun (mid, ordinal, text) ->
          exec_ok db
            (Printf.sprintf
               "INSERT INTO session_part (message_id, session_id, \
                ordinal, type, call_id, time_created, time_updated, \
                data) VALUES (%s, %s, %d, 'text', NULL, \
                1700000001000, 1700000001000, %s);"
               (Sqlite_store.sql_text mid)
               (Sqlite_store.sql_text doc.sid) ordinal
               (Sqlite_store.sql_text
                  (Json.to_string
                     (Json.Object [ ("text", Json.String text) ])))))
        doc.parts)
    corpus;
  (* phase 175: reopen so the seeded legacy file is
     imported read-only into duck, then search on duck *)
  Sqlite_store.close db;
  let db = open_ok db.Sqlite_store.path in
  (match Session_search.ensure db with
   | Ok _ -> ()
   | Error message -> failwith message);
  (match Session_search.build_all db with
   | Ok () -> ()
   | Error message -> failwith message);
  db

let seed_duck () =
  let dir = temp_dir "duck70_fts_duck" in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db = open_ok (Filename.concat dir "opencode.db") in
  Duck_backend.with_duck "test70" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      ignore
        (Duck_db.project_ensure duck ~id:"proj1" ~worktree:"/work"
           ~now_ms:1L);
      List.iter
        (fun doc ->
          let row =
            List.mapi
              (fun i _ ->
                match i with
                | 0 -> Duck_db.Text doc.sid
                | 1 -> Duck_db.Text "proj1"
                | 6 -> Duck_db.Text "s"
                | 7 -> Duck_db.Text doc.directory
                | 9 -> Duck_db.Text doc.title
                | 10 -> Duck_db.Text "2.5.1"
                | 17 -> Duck_db.Text "0"
                | 27 -> Duck_db.Int 1700000000000L
                | 28 -> Duck_db.Int doc.updated
                | 36 -> Duck_db.Int 0L
                | _ -> Duck_db.Null)
              Duck_db.session_v2_columns
          in
          ignore (Duck_db.session_v2_upsert duck row);
          List.iter
            (fun (mid, type_, data) ->
              ignore
                (Duck_db.session_message_append duck ~id:mid
                   ~session_id:doc.sid ~type_ ~created:1700000001000L
                   ~data))
            doc.messages;
          List.iter
            (fun (mid, ordinal, text) ->
              ignore
                (Duck_db.session_part_insert duck
                   {
                     Duck_db.sp_message_id = mid;
                     sp_session_id = doc.sid;
                     sp_ordinal = ordinal;
                     sp_type = "text";
                     sp_call_id = None;
                     sp_created = 1700000001000L;
                     sp_updated = 1700000001000L;
                     sp_data =
                       Json.to_string
                         (Json.Object [ ("text", Json.String text) ]);
                   }))
            doc.parts)
        corpus;
      Duck_backend.persist "test70" state);
  db

(* session order + per-session match (type, messageID) order *)
let search_shape db ?directory ?limit query =
  let input =
    {
      Session_search.query = Some query;
      project_id = None;
      session_id = None;
      directory;
      subagents = None;
      limit;
      offset = None;
    }
  in
  match Session_search.search db input with
  | Ok json -> (
      match Json.find "results" json with
      | Some (Json.Array rows) ->
          List.filter_map
            (fun row ->
              match Json.find "sessionID" row with
              | Some (Json.String id) ->
                  let matches =
                    match Json.find "matches" row with
                    | Some (Json.Array ms) ->
                        List.map
                          (fun m ->
                            let ty =
                              match Json.find "type" m with
                              | Some (Json.String t) -> t
                              | _ -> "?"
                            in
                            let mid =
                              match Json.find "messageID" m with
                              | Some (Json.String t) -> t
                              | _ -> "-"
                            in
                            ty ^ ":" ^ mid)
                          ms
                    | _ -> []
                  in
                  Some (id ^ "[" ^ String.concat "," matches ^ "]")
              | _ -> None)
            rows
      | _ -> [])
  | Error message -> failwith message

let queries =
  [
    ("database", None, None, false);
    ("migration", None, None, false);
    ("migrations", None, None, false);
    ("running", None, None, false);
    ("relational", None, None, false);
    ("the", None, None, false);
    ("and", None, None, false);
    ("database migration", None, None, false);
    ("database and migration", None, None, false);
    ("cooking or database", None, None, false);
    ("database database migration", None, None, false);
    ("parser crashes", None, None, false);
    ("数据库", None, None, false);
    ("迁移", None, None, false);
    ("数据库迁移", None, None, false);
    ("数据库 迁移", None, None, false);
    ("数据库 database", None, None, false);
    ("日志 重试", None, None, false);
    ("snake_case", None, None, false);
    ("camelCase", None, None, false);
    ("error-code", None, None, false);
    ("node.js", None, None, false);
    ("ERR_404", None, None, false);
    ("v2.5.1", None, None, false);
    ("don't", None, None, false);
    ("C++", None, None, false);
    ("https://example.com/path", None, None, false);
    ("session_search.ml", None, None, false);
    ("abc123", None, None, false);
    ("test123", None, None, false);
    ("数据库running", None, None, false);
    ("404", None, None, false);
    ("cafe", None, None, false);
    ("orseg", None, None, false);
    ("scoala", None, None, false);
    ("cau", None, None, false);
    ("zlutoucky", None, None, false);
    ("gis", None, None, false);
    ("istanbul", None, None, false);
    ("muller", None, None, false);
    ("strasse", None, None, false);
    ("aesop", None, None, false);
    ("oeuvre", None, None, false);
    ("facade", None, None, false);
    ("nandu", None, None, false);
    ("αλφα", None, None, false);
    ("привет", None, None, false);
    ("երեւան", None, None, false);
    ("quokka", None, None, false);
    ("zebraquokka", None, None, false);
    ("beyondcapquokka", None, None, true);
    ("englishzebra", None, None, true);
    ("partonly", None, None, false);
    ("streamingonlyquokka", None, None, true);
    ("titleonlyquokka", None, None, false);
    ("\"database migration\"", None, None, false);
    ("\"数据库 迁移\"", None, None, false);
    ("\"error code\"", None, None, false);
    ("migrat*", None, None, false);
    ("databas*", None, None, false);
    ("database AND migration", None, None, false);
    ("database OR cooking", None, None, false);
    ("database NOT migration", None, None, false);
    ("database", Some "/work/app", None, false);
    ("数据库", Some "/work/docs", None, false);
    ("database", None, Some 2, false);
    ("database", None, Some 20, false);
    ("the database", None, Some 20, false);
    ("quokka database", None, Some 20, false);
  ]

let () =
  let db_sql = seed_sqlite () in
  let db_duck = seed_duck () in
  Printf.printf "corpus sessions=%d\n" (List.length corpus);
  List.iter
    (fun (query, directory, limit, allow_empty) ->
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let sql_shape = search_shape db_sql ?directory ?limit query in
      Duck_backend.set_backend (Some Duck_backend.Duck);
      Unix.putenv "OPENCODE_DUCK_FTS" "index";
      let duck_shape = search_shape db_duck ?directory ?limit query in
      if sql_shape <> duck_shape then
        Printf.printf "fts order diff %S:\n  sqlite [%s]\n  duck   [%s]\n"
          query
          (String.concat " " sql_shape)
          (String.concat " " duck_shape);
      check
        (Printf.sprintf "fts same order %S%s%s" query
           (match directory with
            | Some d -> " dir=" ^ d
            | None -> "")
           (match limit with
            | Some l -> " limit=" ^ string_of_int l
            | None -> ""))
        (sql_shape = duck_shape && (allow_empty || sql_shape <> [])))
    queries;
  (* scan path must agree with sqlite on a subset too *)
  List.iteri
    (fun i (query, directory, limit, allow_empty) ->
      if i mod 3 = 0 then begin
        Duck_backend.set_backend (Some Duck_backend.Sqlite);
        let sql_shape = search_shape db_sql ?directory ?limit query in
        Duck_backend.set_backend (Some Duck_backend.Duck);
        Unix.putenv "OPENCODE_DUCK_FTS" "scan";
        let duck_shape = search_shape db_duck ?directory ?limit query in
        if sql_shape <> duck_shape then
          Printf.printf
            "fts scan order diff %S:\n  sqlite [%s]\n  duck   [%s]\n" query
            (String.concat " " sql_shape)
            (String.concat " " duck_shape);
        check
          (Printf.sprintf "fts scan same order %S" query)
          (sql_shape = duck_shape && (allow_empty || sql_shape <> []))
      end)
    queries;
  Unix.putenv "OPENCODE_DUCK_FTS" "index";
  Sqlite_store.close db_sql;
  Sqlite_store.close db_duck;
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
