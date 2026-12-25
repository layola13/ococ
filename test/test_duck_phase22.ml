(* Phase 22: duck FTS phrase/prefix/boolean/column-filter
   syntax, differentially against the sqlite FTS5 path.

   Against the real library:
     dune build -j 2 test/test_duck_phase22.exe
     _build/default/test/test_duck_phase22.exe
   Synthetic data only, isolated temp dirs; never touches a
   real opencode.db or real secrets.  The same corpus is seeded
   into a sqlite store (FTS5 index built) and a duck store;
   every differential query carries an FTS syntax marker, so
   the sqlite path runs it as a raw MATCH, and session order
   plus per-session match order must agree exactly (the corpus
   avoids exact-score ties at session level; duck breaks ties
   by updated/source where sqlite leaves them unspecified). *)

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

type corpus_doc = {
  sid : string;
  title : string;
  directory : string;
  updated : int64;
  messages : (string * string * string) list;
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

let compaction_data text =
  Json.to_string
    (Json.Object
       [
         ("status", Json.String "completed");
         ("summary", Json.String text);
       ])

let corpus =
  [
    {
      sid = "ses_a";
      title = "Database migration plan";
      directory = "/work/app";
      updated = 1700000100000L;
      messages =
        [
          ( "msg_a1",
            "user",
            user_data
              "the database migration crashes when running the \
               migration scripts on empty tables" );
          ( "msg_a2",
            "assistant",
            assistant_data
              "fixed the migration runner and the database locks" );
        ];
    };
    {
      sid = "ses_b";
      title = "Cooking notes";
      directory = "/work/other";
      updated = 1700000200000L;
      messages =
        [
          ( "msg_b1",
            "user",
            user_data "database of recipes and running trails" );
        ];
    };
    {
      sid = "ses_c";
      title = "Parser work";
      directory = "/work/app";
      updated = 1700000300000L;
      messages =
        [
          ( "msg_c1",
            "user",
            user_data
              "the parser crashes on relational expressions and \
               conditional branches" );
          ( "msg_c2",
            "compaction",
            compaction_data
              "parser relational algebra summary with database \
               mentions" );
        ];
    };
    {
      sid = "ses_d";
      title = "Database";
      directory = "/work/other";
      updated = 1700000400000L;
      messages = [ ("msg_d1", "user", user_data "short note") ];
    };
    {
      sid = "ses_e";
      title = "Weekly report";
      directory = "/work/app";
      updated = 1700000500000L;
      messages =
        [
          ( "msg_e1",
            "user",
            user_data
              "the the the database database database running \
               running relational relational" );
          ("msg_e2", "assistant", assistant_data "the summary of the week");
        ];
    };
    {
      sid = "ses_f";
      title = "Geology fieldwork";
      directory = "/work/other";
      updated = 1700000600000L;
      messages =
        [
          ( "msg_f1",
            "user",
            user_data
              "geological surveys and the database of samples" );
        ];
    };
    {
      sid = "ses_g";
      title = "The plan";
      directory = "/work/app";
      updated = 1700000700000L;
      messages =
        [
          ("msg_g1", "user", user_data "the migration of the parser");
        ];
    };
    {
      sid = "ses_h";
      title = "Misc";
      directory = "/work/other";
      updated = 1700000800000L;
      messages =
        [
          ("msg_h1", "user", user_data "unrelated content about cooking");
        ];
    };
    {
      sid = "ses_i";
      title = "Runner notes";
      directory = "/work/app";
      updated = 1700000900000L;
      messages =
        [
          ( "msg_i1",
            "user",
            user_data
              "the runner runs daily near relational databases and \
               migration trails" );
        ];
    };
    {
      sid = "ses_j";
      title = "Migration database reversed order";
      directory = "/work/other";
      updated = 1700001000000L;
      messages =
        [
          ( "msg_j1",
            "user",
            user_data
              "migration database order matters when phrases reverse" );
        ];
    };
    {
      sid = "ses_k";
      title = "Summary holder";
      directory = "/work/app";
      updated = 1700001100000L;
      messages =
        [
          ( "msg_k1",
            "user",
            user_data "plain words about cooking and gardening tools" );
          ( "msg_k2",
            "compaction",
            compaction_data
              "database migration summary for the parser release" );
        ];
    };
    {
      sid = "ses_l";
      title = "Assistant column";
      directory = "/work/other";
      updated = 1700001200000L;
      messages =
        [
          ("msg_l1", "user", user_data "nothing relevant in this note");
          ( "msg_l2",
            "assistant",
            assistant_data
              "database migration assistant answer with running \
               examples" );
        ];
    };
  ]

(* Session order plus per-session match sources, and the
   searchBackend marker when present. *)
let search_result db query =
  let input =
    {
      Session_search.query = Some query;
      project_id = None;
      session_id = None;
      directory = None;
      subagents = None;
      limit = Some 20;
      offset = None;
    }
  in
  match Session_search.search db input with
  | Error message -> Error message
  | Ok json ->
      let signature =
        match Json.find "results" json with
        | Some (Json.Array rows) ->
            List.filter_map
              (fun row ->
                match Json.find "sessionID" row with
                | Some (Json.String id) ->
                    let matches =
                      match Json.find "matches" row with
                      | Some (Json.Array matches) ->
                          List.map
                            (fun m ->
                              match Json.find "messageID" m with
                              | Some (Json.String mid) -> mid
                              | _ -> (
                                  match Json.find "type" m with
                                  | Some (Json.String t) -> t
                                  | _ -> "?"))
                            matches
                      | _ -> []
                    in
                    Some (id ^ ":" ^ String.concat "," matches)
                | _ -> None)
              rows
        | _ -> []
      in
      let backend =
        match Json.find "searchBackend" json with
        | Some (Json.String value) -> Some value
        | _ -> None
      in
      Ok (signature, backend)

let session_ids signature =
  List.map
    (fun entry ->
      match String.index_opt entry ':' with
      | Some i -> String.sub entry 0 i
      | None -> entry)
    signature

let contains haystack needle =
  let n = String.length haystack and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub haystack i m = needle || go (i + 1))
  in
  m = 0 || go 0

let () =
  (* sqlite side *)
  let dir_sql = temp_dir "duck22_fts_sql" in
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let db_sql = open_ok (Filename.concat dir_sql "opencode.db") in
  exec_ok db_sql Sqlite_store.schema_sql;
  exec_ok db_sql
    "INSERT INTO project (id, worktree, sandboxes, time_created, \
     time_updated) VALUES ('proj1', '/work', '[]', 1, 1);";
  List.iter
    (fun doc ->
      exec_ok db_sql
        (Printf.sprintf
           "INSERT INTO session_v2 (id, project_id, slug, directory, \
            title, version, time_created, time_updated) VALUES (%s, \
            'proj1', 's', %s, %s, '2.5.1', 1700000000000, %Ld);"
           (Sqlite_store.sql_text doc.sid)
           (Sqlite_store.sql_text doc.directory)
           (Sqlite_store.sql_text doc.title) doc.updated);
      List.iteri
        (fun i (mid, type_, data) ->
          exec_ok db_sql
            (Printf.sprintf
               "INSERT INTO session_message (id, session_id, type, seq, \
                time_created, time_updated, data) VALUES (%s, %s, %s, \
                %d, 1700000001000, 1700000001000, %s);"
               (Sqlite_store.sql_text mid)
               (Sqlite_store.sql_text doc.sid)
               (Sqlite_store.sql_text type_) i
               (Sqlite_store.sql_text data)))
        doc.messages)
    corpus;
  (* phase 175: reopen so the seeded legacy file is
     imported read-only into duck, then search on duck *)
  Sqlite_store.close db_sql;
  let db_sql = open_ok db_sql.Sqlite_store.path in
  (match Session_search.ensure db_sql with
   | Ok _ -> ()
   | Error message -> failwith message);
  (match Session_search.build_all db_sql with
   | Ok () -> ()
   | Error message -> failwith message);
  (* duck side, same rows *)
  let dir_duck = temp_dir "duck22_fts_duck" in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db_duck = open_ok (Filename.concat dir_duck "opencode.db") in
  Duck_backend.with_duck "test22" db_duck.Sqlite_store.path
    db_duck.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      (* phase 24: project parent for the corpus sessions *)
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
            doc.messages)
        corpus;
      Duck_backend.persist "test22" state);
  (* differential queries: phrase / prefix / boolean / column *)
  let differential =
    [
      (* phrase, incl. stemmed phrase tokens *)
      "\"database migration\"";
      "\"migration database\"";
      "\"databases migrations\"";
      "\"migration scripts\"";
      "\"migrations script\"";
      "\"runner runs\"";
      (* prefix: stem first, then prefix (runn* only runner) *)
      "databas*";
      "runn*";
      "running*";
      "migrat*";
      "relat*";
      "geolog*";
      (* AND, implicit AND inside a syntax query *)
      "database AND migration";
      "database migration AND crashes";
      "database AND migration AND parser";
      (* OR, precedence, parentheses *)
      "database OR parser";
      "cooking OR geology";
      "database OR migration AND parser";
      "(database OR parser) AND crashes";
      "(database AND migration) OR cooking";
      "((database))";
      (* binary NOT *)
      "database NOT migration";
      "(database OR parser) NOT crashes";
      "database NOT migration NOT parser";
      "database NOT \"migration database\"";
      (* column filters *)
      "title:database OR title:parser";
      "title:\"database migration\"";
      "summary:database OR summary:parser";
      "title:migration OR user_text:database";
      "assistant_text:database OR assistant_text:summary";
      "title:dat* OR title:pars*";
      (* phase 61 shapes, with an OR marker so the sqlite
         dispatch runs them as raw MATCH *)
      "NEAR(database migration) OR cooking";
      "database NEAR migration OR cooking";
      "^database OR cooking";
      "\"^database migration\"";
      "{title user_text}:database OR cooking";
      "title:(database OR parser)";
      (* plain fallback unchanged on both backends *)
      "database migration";
      "database";
    ]
  in
  List.iter
    (fun query ->
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let sql = search_result db_sql query in
      Duck_backend.set_backend (Some Duck_backend.Duck);
      let duck = search_result db_duck query in
      (match (sql, duck) with
       | Ok (sql_sig, _), Ok (duck_sig, _) ->
           if sql_sig <> duck_sig then
             Printf.printf "fts diff %S:\n  sqlite [%s]\n  duck   [%s]\n"
               query
               (String.concat " " sql_sig)
               (String.concat " " duck_sig)
       | _ ->
           Printf.printf "fts error %S: sqlite %s duck %s\n" query
             (match sql with Ok _ -> "ok" | Error m -> m)
             (match duck with Ok _ -> "ok" | Error m -> m));
      check
        (Printf.sprintf "fts same order %S" query)
        (match (sql, duck) with
         | Ok (sql_sig, _), Ok (duck_sig, Some "duck-index") ->
             sql_sig = duck_sig && sql_sig <> []
         | _ -> false))
    differential;
  (* duck-only shapes the sqlite app dispatch still treats as
     plain text (noted deviation): bare column filter and
     parenthesized implicit AND *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  (match search_result db_duck "title:database" with
   | Ok (signature, Some "duck-index") ->
       check "duck bare title:database order"
         (session_ids signature = [ "ses_d"; "ses_a"; "ses_j" ])
   | _ -> check "duck bare title:database order" false);
  (match search_result db_duck "(database migration)" with
   | Ok (signature, _) ->
       check "duck parenthesized implicit AND set"
         (List.sort compare (session_ids signature)
          = [ "ses_a"; "ses_i"; "ses_j"; "ses_k"; "ses_l" ])
   | Error _ -> check "duck parenthesized implicit AND set" false);
  (match search_result db_duck "database AND and" with
   | Ok (signature, _) ->
       check "duck lowercase and is a term"
         (List.sort compare (session_ids signature)
          = [ "ses_a"; "ses_b"; "ses_f"; "ses_i" ])
   | Error _ -> check "duck lowercase and is a term" false);
  (* unsupported / malformed shapes: explicit errors *)
  let unsupported =
    [
      "NOT database";
      "database AND NOT migration";
      "unknowncol:database";
      "database AND";
      "database OR";
      "(database";
      "database)";
      "\"\"";
      "\"unterminated";
      "dat*base";
      "database + migration AND crashes";
      "alpha-beta AND gamma";
      "title:";
      "database **";
    ]
  in
  List.iter
    (fun query ->
      match search_result db_duck query with
      | Error message ->
          check
            (Printf.sprintf "duck explicit error %S" query)
            (contains message "FTS query")
      | Ok _ ->
          check (Printf.sprintf "duck explicit error %S" query) false)
    unsupported;
  Sqlite_store.close db_sql;
  Sqlite_store.close db_duck;
  ignore (Sys.command ("rm -rf " ^ dir_sql ^ " " ^ dir_duck));
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
