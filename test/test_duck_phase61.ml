(* Phase 61: duck FTS NEAR groups, ^ anchors, column sets
   and column groups, differentially against the sqlite FTS5
   path, plus scan/index agreement on the duck side.

   Against the real library:
     dune build -j 2 test/test_duck_phase61.exe
     _build/default/test/test_duck_phase61.exe
   Synthetic data only, isolated temp dirs; never touches a
   real opencode.db or real secrets.  The same corpus is
   seeded into a sqlite store (FTS5 index built) and a duck
   store; every differential query carries an FTS syntax
   marker the sqlite dispatch recognises (AND/OR/NOT, quote
   or [*]), so the sqlite path runs it as a raw MATCH, and
   session order plus per-session match order must agree
   exactly (the corpus avoids exact-score ties at session
   level -- title/message lengths are padded distinct where
   tf and weight would otherwise tie exactly; duck breaks
   ties by updated/source where sqlite leaves them
   unspecified). *)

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

let doc sid title updated messages = { sid; title; updated; messages }

let corpus =
  [
    doc "ses_01" "alpha beta kappa" 1700000100000L
      [ ("msg_01", "user", user_data "alpha x beta x kappa delta") ];
    doc "ses_02" "beta alpha plus more" 1700000200000L
      [ ("msg_02", "user", user_data "kappa x x alpha beta beta beta") ];
    doc "ses_03" "cooking alpha today now please" 1700000300000L
      [ ("msg_03", "user", user_data "alpha alpha alpha beta") ];
    doc "ses_04" "delta report extra words here now today" 1700000400000L
      [
        ("msg_04a", "user", user_data "beta far alpha");
        ("msg_04b", "assistant", assistant_data "alpha beta");
      ];
    doc "ses_05" "alpha" 1700000500000L
      [
        ("msg_05a", "compaction", compaction_data "beta kappa alpha");
        ("msg_05b", "user", user_data "near alpha beta today");
      ];
    doc "ses_06" "kappa notes today" 1700000600000L
      [
        ( "msg_06",
          "user",
          user_data "alpha x x x x x x x x x x beta" );
      ];
    doc "ses_07" "weekly journal entries from spring trips abroad" 1700000700000L
      [
        ( "msg_07",
          "user",
          user_data "alpha x x x x x x x x x x x beta kappa" );
      ];
    doc "ses_08" "beta kappa delta epsilon zeta eta" 1700000800000L
      [
        ( "msg_08",
          "assistant",
          assistant_data "kappa beta alpha delta epsilon" );
      ];
    doc "ses_09" "epsilon" 1700000900000L
      [
        ("msg_09a", "user", user_data "cooking near alpha today now");
        ("msg_09b", "compaction", compaction_data "alpha delta kappa today");
      ];
    doc "ses_10" "near alpha notes extra words here" 1700001000000L
      [ ("msg_10", "user", user_data "delta delta alpha kappa beta extra words here") ];
    doc "ses_11" "plain words" 1700001100000L
      [ ("msg_11", "user", user_data "unrelated cooking gardening") ];
    doc "ses_12" "alpha delta" 1700001200000L
      [
        ( "msg_12",
          "assistant",
          assistant_data "beta x kappa x alpha x delta" );
      ];
    (* fillers: no alpha/beta/kappa, varied lengths *)
    doc "ses_13" "gardening weekly" 1700001300000L
      [ ("msg_13", "user", user_data "tomatoes and basil in spring") ];
    doc "ses_14" "travel" 1700001400000L
      [
        ( "msg_14",
          "user",
          user_data "trains through the mountains at dawn slowly" );
      ];
    doc "ses_15" "music notes" 1700001500000L
      [ ("msg_15", "assistant", assistant_data "a short melody") ];
    doc "ses_16" "history" 1700001600000L
      [
        ( "msg_16",
          "compaction",
          compaction_data "empires rose and fell over centuries" );
      ];
    doc "ses_17" "weather report" 1700001700000L
      [ ("msg_17", "user", user_data "rain tomorrow then clear skies") ];
    doc "ses_18" "books" 1700001800000L
      [
        ( "msg_18",
          "user",
          user_data "the novel ends with a quiet harbour scene" );
      ];
    doc "ses_19" "cycling" 1700001900000L
      [ ("msg_19", "assistant", assistant_data "hills and headwinds") ];
    doc "ses_20" "photography" 1700002000000L
      [
        ( "msg_20",
          "user",
          user_data "long exposures of the night sky over water" );
      ];
  ]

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
  let dir_sql = temp_dir "duck61_fts_sql" in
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
            'proj1', 's', '/work', %s, '2.5.1', 1700000000000, %Ld);"
           (Sqlite_store.sql_text doc.sid)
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
  let dir_duck = temp_dir "duck61_fts_duck" in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db_duck = open_ok (Filename.concat dir_duck "opencode.db") in
  Duck_backend.with_duck "test61" db_duck.Sqlite_store.path
    db_duck.Sqlite_store.duck_token (fun state ->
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
                | 7 -> Duck_db.Text "/work"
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
      Duck_backend.persist "test61" state);
  let differential =
    [
      (* NEAR: distance, default, phrase/prefix/identical
         operands, column-scoped, under AND/NOT *)
      "NEAR(alpha beta, 0) OR cooking";
      "NEAR(alpha beta, 1) OR cooking";
      "NEAR(alpha beta, 2) OR cooking";
      "NEAR(alpha beta) OR cooking";
      "NEAR(alpha beta kappa, 2) OR cooking";
      "NEAR(alpha beta kappa, 3) OR cooking";
      "NEAR(\"alpha beta\" kappa, 1) OR cooking";
      "NEAR(\"alpha beta\" beta, 0) OR cooking";
      "NEAR(alph* bet*, 1) OR cooking";
      "NEAR(alpha alpha, 0) OR cooking";
      "NEAR(alpha) OR cooking";
      "NEAR(alpha beta, 1000000) OR cooking";
      "title:NEAR(alpha beta, 0) OR cooking";
      "{title summary}:NEAR(alpha beta, 1) OR cooking";
      "NEAR(alpha beta, 0) AND kappa";
      "alpha NOT NEAR(beta kappa, 0)";
      "NEAR(near alpha, 0) OR cooking";
      "alpha near beta OR cooking";
      (* ^ anchors *)
      "^alpha OR cooking";
      "^\"alpha beta\" OR cooking";
      "title:^alpha OR cooking";
      "{title summary}:^alpha OR cooking";
      "alpha ^beta OR cooking";
      "^alph* OR cooking";
      "\"^alpha beta\"";
      "alpha NOT ^beta";
      (* column sets and groups *)
      "{title summary}:alpha OR cooking";
      "{title user_text}:\"alpha beta\" OR cooking";
      "{assistant_text summary}:beta OR cooking";
      "title:(alpha OR kappa)";
      "title:(alpha beta) OR cooking";
      "{title summary}:(alpha OR beta)";
      "{title user_text}:(^alpha OR kappa) OR cooking";
      "title:(summary:alpha) OR cooking";
      "{title title}:alpha OR cooking";
      "summary:(alpha AND kappa) OR cooking";
    ]
  in
  List.iter
    (fun query ->
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let sql = search_result db_sql query in
      Duck_backend.set_backend (Some Duck_backend.Duck);
      Unix.putenv "OPENCODE_DUCK_FTS" "";
      let duck = search_result db_duck query in
      Unix.putenv "OPENCODE_DUCK_FTS" "scan";
      let scan = search_result db_duck query in
      Unix.putenv "OPENCODE_DUCK_FTS" "";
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
         | _ -> false);
      check
        (Printf.sprintf "scan agrees %S" query)
        (match (duck, scan) with
         | Ok (duck_sig, _), Ok (scan_sig, Some "duck-scan-degraded") ->
             duck_sig = scan_sig
         | _ -> false))
    differential;
  (* duck-only shapes the sqlite dispatch treats as plain
     text (noted deviation): no AND/OR/quote/star marker *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let duck_only =
    [
      ("NEAR(alpha beta, 1)", [ "ses_06"; "ses_07" ]);
      ("^alpha", [ "ses_02"; "ses_08" ]);
      ("{title summary}:alpha", [ "ses_04"; "ses_07" ]);
      ("title:(alpha kappa)", [ "ses_03"; "ses_04" ]);
    ]
  in
  List.iter
    (fun (query, absent) ->
      Unix.putenv "OPENCODE_DUCK_FTS" "";
      let duck = search_result db_duck query in
      Unix.putenv "OPENCODE_DUCK_FTS" "scan";
      let scan = search_result db_duck query in
      Unix.putenv "OPENCODE_DUCK_FTS" "";
      check
        (Printf.sprintf "duck-only %S set" query)
        (match (duck, scan) with
         | Ok (duck_sig, Some "duck-index"), Ok (scan_sig, _) ->
             duck_sig = scan_sig && duck_sig <> []
             && List.for_all
                  (fun sid -> not (List.mem sid (session_ids duck_sig)))
                  absent
         | _ -> false))
    duck_only;
  (* malformed / unsupported shapes: explicit errors *)
  let unsupported =
    [
      "NEAR()";
      "NEAR(alpha,,beta)";
      "NEAR(alpha beta, -1)";
      "NEAR(alpha beta, 1.5)";
      "NEAR(alpha OR beta)";
      "NEAR(title:alpha beta)";
      "NEAR(^alpha beta)";
      "NEAR(alpha beta, 1000001)";
      "near(alpha beta)";
      "^(alpha)";
      "^NEAR(alpha beta)";
      "{}:alpha";
      "{unknown}:alpha";
      "{title} alpha AND beta";
      "title:() OR alpha";
      "NEAR("
      ^ String.concat " "
          (List.init 17 (fun i -> Printf.sprintf "term%d" i))
      ^ ")";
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
