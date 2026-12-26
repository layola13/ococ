(* Phase 23: duck FTS inverted index.

   Against the real library:
     dune build -j 2 test/test_duck_phase23.exe
     _build/default/test/test_duck_phase23.exe
   Synthetic data only, isolated temp dirs; never touches a
   real opencode.db or real secrets.  The index path
   (searchBackend duck-index) is differentially compared
   against the phase-22 scan path (OPENCODE_DUCK_FTS=scan,
   duck-scan-degraded) on full result JSON, across plain /
   phrase / prefix / boolean / column-filter queries, after
   each incremental mutation step (add / update / delete of
   sessions, messages and parts), and on a 2000-session
   corpus where index vs scan query time is measured. *)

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

let session_row ?parent ~id ~title ~directory ~updated () =
  List.mapi
    (fun i _ ->
      match i with
      | 0 -> Duck_db.Text id
      | 1 -> Duck_db.Text "proj1"
      | 3 -> (
          match parent with
          | None -> Duck_db.Null
          | Some parent -> Duck_db.Text parent)
      | 6 -> Duck_db.Text "s"
      | 7 -> Duck_db.Text directory
      | 9 -> Duck_db.Text title
      | 10 -> Duck_db.Text "2.5.1"
      | 17 -> Duck_db.Text "0"
      | 27 -> Duck_db.Int 1700000000000L
      | 28 -> Duck_db.Int updated
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

let mutate (db : Sqlite_store.t) f =
  Duck_backend.with_duck "test23" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      f state.Duck_backend.duck;
      Duck_backend.persist "test23" state)

let search_full db ?directory ?subagents ?limit ?session_id query =
  let input =
    {
      Session_search.query = Some query;
      project_id = None;
      session_id;
      directory;
      subagents;
      limit = Some (Option.value limit ~default:20);
      offset = None;
    }
  in
  match Session_search.search db input with
  | Error message -> Error message
  | Ok json ->
      let signature =
        match Json.find "results" json with
        | Some results -> Json.to_string results
        | None -> "<no results>"
      in
      let backend =
        match Json.find "searchBackend" json with
        | Some (Json.String value) -> Some value
        | _ -> None
      in
      Ok (signature, backend)

let with_scan f =
  let old = Sys.getenv_opt "OPENCODE_DUCK_FTS" in
  Unix.putenv "OPENCODE_DUCK_FTS" "scan";
  Fun.protect
    ~finally:(fun () ->
      Unix.putenv "OPENCODE_DUCK_FTS" (Option.value old ~default:""))
    f

(* Index and scan must agree on the full results JSON; only
   the backend marker differs. *)
let compare_query db ?directory ?subagents ?limit ?session_id label query =
  let indexed =
    search_full db ?directory ?subagents ?limit ?session_id query
  in
  let scanned =
    with_scan (fun () ->
        search_full db ?directory ?subagents ?limit ?session_id query)
  in
  let ok =
    match (indexed, scanned) with
    | Ok (index_sig, Some "duck-index"), Ok (scan_sig, Some "duck-scan-degraded") ->
        if index_sig <> scan_sig then
          Printf.printf "diff %s %S:\n  index %s\n  scan  %s\n" label
            query index_sig scan_sig;
        index_sig = scan_sig
    | _ ->
        Printf.printf "error %s %S: index %s scan %s\n" label query
          (match indexed with Ok _ -> "ok" | Error m -> m)
          (match scanned with Ok _ -> "ok" | Error m -> m);
        false
  in
  check (Printf.sprintf "%s index=scan %S" label query) ok

let compare_battery db label queries =
  List.iter (compare_query db label) queries

let session_ids_of db query =
  match search_full db query with
  | Ok (signature, _) -> (
      match Json.parse signature with
      | Ok (Json.Array rows) ->
          List.filter_map
            (fun row ->
              match Json.find "sessionID" row with
              | Some (Json.String id) -> Some id
              | _ -> None)
            rows
      | _ -> [])
  | Error _ -> []

let battery =
  [
    "database";
    "database migration";
    "migrations";
    "running";
    "the";
    "cooking database";
    "zzzzabsent";
    "\"database migration\"";
    "\"migration database\"";
    "\"the the\"";
    "\"database database\"";
    "databas*";
    "runn*";
    "running*";
    "relat*";
    "database AND migration";
    "database OR parser";
    "database NOT migration";
    "(database OR parser) AND crashes";
    "database OR database";
    "title:database OR title:parser";
    "summary:database OR summary:parser";
    "user_text:database OR assistant_text:database";
    "title:dat* OR user_text:cook*";
    "childterm OR database";
  ]

let small_battery =
  [
    "database";
    "\"database migration\"";
    "databas*";
    "database AND migration";
    "database OR parser";
    "database NOT migration";
    "title:database OR title:parser";
    "running";
    "the";
    "quokka OR zebra OR xylophone OR ghostterm";
  ]

let seed_small db =
  mutate db (fun duck ->
      (* phase 24: project parent for the corpus sessions *)
      ignore
        (Duck_domain.project_ensure duck ~id:"proj1" ~worktree:"/work"
           ~now_ms:1L);
      let add_session ?parent ~id ~title ~directory ~updated () =
        ignore
          (Duck_domain.session_v2_upsert duck
             (session_row ?parent ~id ~title ~directory ~updated ()))
      in
      let add_message ~id ~session_id ~type_ ~data =
        ignore
          (Duck_domain.session_message_append duck ~id ~session_id ~type_
             ~created:1700000001000L ~data)
      in
      add_session ~id:"ses_a" ~title:"Database migration plan"
        ~directory:"/work/app" ~updated:1700000100000L ();
      add_message ~id:"msg_a1" ~session_id:"ses_a" ~type_:"user"
        ~data:
          (user_data
             "the database migration crashes when running the \
              migration scripts on empty tables");
      add_message ~id:"msg_a2" ~session_id:"ses_a" ~type_:"assistant"
        ~data:
          (assistant_data
             "fixed the migration runner and the database locks");
      ignore
        (Duck_domain.session_part_insert duck
           {
             Duck_domain.sp_message_id = "msg_a2";
             sp_session_id = "ses_a";
             sp_ordinal = 0;
             sp_type = "text";
             sp_call_id = None;
             sp_created = 1700000001000L;
             sp_updated = 1700000001000L;
             sp_data = user_data "partonly alpha notes";
           });
      add_session ~id:"ses_b" ~title:"Cooking notes"
        ~directory:"/work/other" ~updated:1700000200000L ();
      add_message ~id:"msg_b1" ~session_id:"ses_b" ~type_:"user"
        ~data:
          (user_data "database of recipes and running trails uniquetermb");
      add_session ~id:"ses_c" ~title:"Parser work"
        ~directory:"/work/app" ~updated:1700000300000L ();
      add_message ~id:"msg_c1" ~session_id:"ses_c" ~type_:"user"
        ~data:
          (user_data
             "the parser crashes on relational expressions and \
              conditional branches");
      add_message ~id:"msg_c2" ~session_id:"ses_c" ~type_:"compaction"
        ~data:
          (compaction_data
             "parser relational algebra summary with database mentions");
      add_session ~id:"ses_d" ~title:"Database"
        ~directory:"/work/other" ~updated:1700000400000L ();
      add_message ~id:"msg_d1" ~session_id:"ses_d" ~type_:"user"
        ~data:(user_data "short note");
      add_session ~id:"ses_e" ~title:"Weekly report"
        ~directory:"/work/app" ~updated:1700000500000L ();
      add_message ~id:"msg_e1" ~session_id:"ses_e" ~type_:"user"
        ~data:
          (user_data
             "the the the database database database running running \
              relational relational");
      add_message ~id:"msg_e2" ~session_id:"ses_e" ~type_:"assistant"
        ~data:(assistant_data "the summary of the week");
      add_session ~id:"ses_f" ~title:"Geology fieldwork"
        ~directory:"/work/other" ~updated:1700000600000L ();
      add_message ~id:"msg_f1" ~session_id:"ses_f" ~type_:"user"
        ~data:
          (user_data
             "geological surveys and the database of samples at the \
              caf\xc3\xa9 with r\xc3\xa9sum\xc3\xa9 notes abc123 \
              xyz789 running123");
      add_session ~parent:"ses_a" ~id:"ses_g" ~title:"child database"
        ~directory:"/work/app" ~updated:1700000700000L ();
      add_message ~id:"msg_g1" ~session_id:"ses_g" ~type_:"user"
        ~data:(user_data "childterm database note");
      add_session ~id:"ses_h" ~title:"Misc" ~directory:"/work/other"
        ~updated:1700000800000L ();
      add_message ~id:"msg_h1" ~session_id:"ses_h" ~type_:"user"
        ~data:(user_data "unrelated content about cooking gardening"))

let () =
  Unix.putenv "OPENCODE_DUCK_FTS" "";
  let dir = temp_dir "duck23_small" in
  Duck_backend.note_explicit_duck true;
  let db = open_ok (Filename.concat dir "opencode.db") in
  seed_small db;
  (* differential battery, first query builds the index *)
  compare_battery db "seed" battery;
  compare_query db "seed-non-ascii" "caf\xc3\xa9";
  compare_query db "seed-diacritic" "resume";
  compare_query db "seed-alnum" "abc123";
  compare_query db "seed-alnum2" "running123";
  check "seed database nonempty" (session_ids_of db "database" <> []);
  check "seed absent empty" (session_ids_of db "zzzzabsent" = []);
  (* filters *)
  compare_query db ~directory:"/work/app" "filter-dir" "database";
  compare_query db ~subagents:false "filter-sub" "database";
  compare_query db ~limit:1 "filter-limit" "database";
  compare_query db ~limit:2 "filter-limit2" "database migration";
  compare_query db ~session_id:"ses_a" "filter-session" "database";
  compare_query db ~directory:"/work/other" "filter-dir2"
    "\"database migration\" OR cooking";
  (* empty-terms query and list markers *)
  (match search_full db "!!!" with
   | Ok (_, Some "duck-index") -> check "empty terms duck-index" true
   | _ -> check "empty terms duck-index" false);
  (* incremental: add session + message *)
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_v2_upsert duck
           (session_row ~id:"ses_new" ~title:"New session"
              ~directory:"/work/app" ~updated:1700000900000L ()));
      ignore
        (Duck_domain.session_message_append duck ~id:"msg_new1"
           ~session_id:"ses_new" ~type_:"user"
           ~created:1700000001000L
           ~data:(user_data "xylophone practice notes")));
  check "incremental add found"
    (session_ids_of db "xylophone" = [ "ses_new" ]);
  compare_battery db "add" small_battery;
  (* incremental: update message text *)
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_message_update duck ~session_id:"ses_new"
           ~id:"msg_new1" ~type_:"user" ~updated:1700000002000L
           ~data:(user_data "zebra practice notes")));
  check "incremental update old gone" (session_ids_of db "xylophone" = []);
  check "incremental update new found"
    (session_ids_of db "zebra" = [ "ses_new" ]);
  compare_battery db "update-msg" small_battery;
  (* incremental: delete message *)
  mutate db (fun duck ->
      ignore (Duck_domain.session_message_delete duck "msg_new1"));
  check "incremental delete gone" (session_ids_of db "zebra" = []);
  compare_battery db "delete-msg" small_battery;
  (* incremental: title change *)
  mutate db (fun duck ->
      match Duck_domain.session_v2_get duck "ses_a" with
      | Some row ->
          let row =
            List.mapi
              (fun i cell ->
                if i = 9 then Duck_db.Text "Quokka handbook" else cell)
              row
          in
          ignore (Duck_domain.session_v2_upsert duck row)
      | None -> ());
  check "incremental title found"
    (session_ids_of db "title:quokka OR title:handbook" = [ "ses_a" ]);
  compare_battery db "title" small_battery;
  (* incremental: part insert / replace / delete *)
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_part_insert duck
           {
             Duck_domain.sp_message_id = "msg_a2";
             sp_session_id = "ses_a";
             sp_ordinal = 1;
             sp_type = "text";
             sp_call_id = None;
             sp_created = 1700000001000L;
             sp_updated = 1700000001000L;
             sp_data = user_data "parttermone here";
           }));
  check "incremental part insert found"
    (session_ids_of db "parttermone" = [ "ses_a" ]);
  compare_battery db "part-insert" small_battery;
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_part_put duck
           {
             Duck_domain.sp_message_id = "msg_a2";
             sp_session_id = "ses_a";
             sp_ordinal = 1;
             sp_type = "text";
             sp_call_id = None;
             sp_created = 1700000001000L;
             sp_updated = 1700000002000L;
             sp_data = user_data "parttermtwo here";
           }));
  check "incremental part replace"
    (session_ids_of db "parttermone" = []
    && session_ids_of db "parttermtwo" = [ "ses_a" ]);
  compare_battery db "part-put" small_battery;
  mutate db (fun duck ->
      ignore (Duck_domain.session_part_delete duck "msg_a2" 1));
  check "incremental part delete gone"
    (session_ids_of db "parttermtwo" = []);
  compare_battery db "part-delete" small_battery;
  (* incremental: streaming assistant finishes *)
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_message_append duck ~id:"msg_stream"
           ~session_id:"ses_h" ~type_:"assistant"
           ~created:1700000001000L
           ~data:
             (Json.to_string
                (Json.Object
                   [
                     ( "content",
                       Json.Array
                         [
                           Json.Object
                             [
                               ("type", Json.String "text");
                               ("text", Json.String "streamterm draft");
                             ];
                         ] );
                   ]))));
  check "incremental streaming not indexed"
    (session_ids_of db "streamterm" = []);
  compare_battery db "streaming" small_battery;
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_message_update duck ~session_id:"ses_h"
           ~id:"msg_stream" ~type_:"assistant"
           ~updated:1700000002000L
           ~data:(assistant_data "streamterm finished")));
  check "incremental finished indexed"
    (session_ids_of db "streamterm" = [ "ses_h" ]);
  compare_battery db "finished" small_battery;
  (* incremental: session delete cascades message docs (phase
     24 raw-layer FK), re-adding the session does not restore
     them -- only its title doc returns *)
  mutate db (fun duck ->
      ignore (Duck_domain.session_v2_delete duck "ses_b"));
  check "incremental session delete hides"
    (session_ids_of db "uniquetermb" = []);
  compare_battery db "session-delete" small_battery;
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_v2_upsert duck
           (session_row ~id:"ses_b" ~title:"Cooking notes"
              ~directory:"/work/other" ~updated:1700000200000L ())));
  check "incremental session re-add keeps cascade"
    (session_ids_of db "uniquetermb" = []
     && List.mem "ses_b" (session_ids_of db "cooking"));
  compare_battery db "session-readd" small_battery;
  (* incremental: message before its session exists (legacy
     orphan shape; phase 24 FK enforcement rejects this on the
     ordinary path, so construct it under suspension, as an
     FK-suspended import would) *)
  mutate db (fun duck ->
      ignore
        (Duck_db.with_fk_suspended duck (fun () ->
             Duck_domain.session_message_append duck ~id:"msg_ghost"
               ~session_id:"ses_ghost" ~type_:"user"
               ~created:1700000001000L
               ~data:(user_data "ghostterm early message"))));
  check "incremental ghost message hidden"
    (session_ids_of db "ghostterm" = []);
  compare_battery db "ghost-msg" small_battery;
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_v2_upsert duck
           (session_row ~id:"ses_ghost" ~title:"Ghost session"
              ~directory:"/work/app" ~updated:1700001000000L ())));
  check "incremental ghost session reveals"
    (session_ids_of db "ghostterm" = [ "ses_ghost" ]);
  compare_battery db "ghost-session" small_battery;
  (* incremental: compaction summary update *)
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_message_update duck ~session_id:"ses_c"
           ~id:"msg_c2" ~type_:"compaction" ~updated:1700000002000L
           ~data:(compaction_data "compactterm summary only")));
  check "incremental compaction update"
    (session_ids_of db "summary:compactterm OR summary:algebra"
     = [ "ses_c" ]);
  compare_battery db "compaction" small_battery;
  (* duplicate message id: scan fallback, then recovery *)
  mutate db (fun duck ->
      ignore
        (Duck_domain.session_message_insert_unchecked duck
           {
             Duck_db.sm_id = "msg_a1";
             sm_session_id = "ses_h";
             sm_type = "user";
             sm_seq = 99;
             sm_created = 1700000001000L;
             sm_updated = 1700000001000L;
             sm_data = user_data "duplicateterm copy";
           }));
  (match search_full db "duplicateterm" with
   | Ok (_, Some "duck-scan-degraded") ->
       check "duplicate falls back to scan" true
   | _ -> check "duplicate falls back to scan" false);
  check "duplicate scan still correct"
    (session_ids_of db "duplicateterm" = [ "ses_h" ]);
  mutate db (fun duck ->
      ignore (Duck_domain.session_message_delete duck "msg_a1"));
  (match search_full db "database" with
   | Ok (_, Some "duck-index") ->
       check "duplicate cleared rebuilds index" true
   | _ -> check "duplicate cleared rebuilds index" false);
  compare_battery db "duplicate-cleared" small_battery;
  (* change-feed overflow: 20000 touches outrun the window,
     next query rebuilds whole and still agrees with scan *)
  mutate db (fun duck ->
      for i = 1 to 20000 do
        ignore
          (Duck_domain.session_v2_touch duck "ses_a"
             (if i mod 2 = 0 then 1700000100000L else 1700000100001L))
      done);
  compare_battery db "feed-overflow" small_battery;
  Sqlite_store.close db;
  (* reopen from a copy of the duck file: fresh db value,
     index rebuilds from rows *)
  let dir2 = temp_dir "duck23_reopen" in
  ignore
    (Sys.command
       (Printf.sprintf "cp %s %s"
          (Filename.concat dir "opencode.db.duck")
          (Filename.concat dir2 "opencode.db.duck")));
  let db2 = open_ok (Filename.concat dir2 "opencode.db") in
  check "reopen rebuild finds"
    (session_ids_of db2 "ghostterm" = [ "ses_ghost" ]);
  compare_battery db2 "reopen" small_battery;
  Sqlite_store.close db2;
  (* change feed unit checks *)
  let feed = Duck_db.open_db () in
  ignore (Duck_db.kv_init feed);
  ignore (Duck_domain.session_v2_init feed);
  ignore (Duck_domain.project_init feed);
  ignore
    (Duck_domain.project_ensure feed ~id:"proj1" ~worktree:"/work"
       ~now_ms:1L);
  let seq0 = Duck_db.change_seq feed in
  ignore (Duck_db.kv_set feed ~now_ms:1L "k" "v");
  check "feed ignores kv" (Duck_db.change_seq feed = seq0);
  ignore
    (Duck_domain.session_v2_upsert feed
       (session_row ~id:"ses_feed" ~title:"Feed" ~directory:"/w"
          ~updated:1L ()));
  check "feed records session_v2"
    (match Duck_db.changes_since feed seq0 with
     | Ok [ change ] -> change.Duck_db.ch_table = "session_v2"
     | _ -> false);
  check "feed current empty"
    (Duck_db.changes_since feed (Duck_db.change_seq feed) = Ok []);
  check "feed future refused"
    (Duck_db.changes_since feed (Duck_db.change_seq feed + 1)
     = Error ());
  for i = 1 to 20000 do
    ignore
      (Duck_domain.session_v2_touch feed "ses_feed"
         (if i mod 2 = 0 then 1000L else 1001L))
  done;
  check "feed overflow refuses old watermark"
    (Duck_db.changes_since feed seq0 = Error ());
  check "feed recent window retained"
    (match
       Duck_db.changes_since feed (Duck_db.change_seq feed - 10)
     with
     | Ok changes -> List.length changes = 10
     | Error _ -> false);
  (* performance corpus: 2000 sessions, title + 2 messages *)
  let perf_dir = temp_dir "duck23_perf" in
  let perf_db = open_ok (Filename.concat perf_dir "opencode.db") in
  let vocab =
    [|
      "database"; "parser"; "running"; "migration"; "table"; "index";
      "query"; "session"; "message"; "search"; "relational"; "crashes";
      "summary"; "weekly"; "report"; "cooking"; "garden"; "geology";
      "sample"; "trail"; "runner"; "locking"; "schema"; "column";
      "filter"; "boolean"; "phrase"; "prefix"; "token"; "stemming";
      "journal"; "snapshot"; "atomic"; "persist"; "reload"; "cache";
      "window"; "bounded"; "honest"; "explicit";
    |]
  in
  let text_of seed count =
    let buffer = Buffer.create 256 in
    for j = 0 to count - 1 do
      if j > 0 then Buffer.add_char buffer ' ';
      Buffer.add_string buffer
        vocab.((seed * 7 + j * 13) mod Array.length vocab)
    done;
    Buffer.contents buffer
  in
  let sessions = 2000 in
  mutate perf_db (fun duck ->
      ignore
        (Duck_domain.project_ensure duck ~id:"proj1" ~worktree:"/work"
           ~now_ms:1L);
      for i = 1 to sessions do
        let sid = Printf.sprintf "ses_perf_%d" i in
        ignore
          (Duck_domain.session_v2_upsert duck
             (session_row ~id:sid
                ~title:(Printf.sprintf "Perf session %d notes" i)
                ~directory:"/work/perf"
                ~updated:(Int64.add 1700000000000L (Int64.of_int i))
                ()));
        let user_text =
          text_of i 40
          ^ if i mod 500 = 0 then " quokka migration quokka" else ""
        in
        ignore
          (Duck_domain.session_message_append duck
             ~id:(Printf.sprintf "msg_perf_u_%d" i) ~session_id:sid
             ~type_:"user" ~created:1700000001000L
             ~data:(user_data user_text));
        let assistant_text =
          text_of (i + 100000) 40
          ^ if i mod 700 = 0 then " zebraplant" else ""
        in
        ignore
          (Duck_domain.session_message_append duck
             ~id:(Printf.sprintf "msg_perf_a_%d" i) ~session_id:sid
             ~type_:"assistant" ~created:1700000001000L
             ~data:(assistant_data assistant_text))
      done);
  let perf_queries =
    [ "quokka"; "\"quokka migration\""; "quokk*"; "quokka OR zebraplant" ]
  in
  let time_queries scan reps =
    let start = Unix.gettimeofday () in
    for _ = 1 to reps do
      List.iter
        (fun query ->
          let result =
            if scan then with_scan (fun () -> search_full perf_db query)
            else search_full perf_db query
          in
          match result with
          | Ok _ -> ()
          | Error message -> failwith message)
        perf_queries
    done;
    Unix.gettimeofday () -. start
  in
  let build_start = Unix.gettimeofday () in
  let first = search_full perf_db "quokka" in
  let build_seconds = Unix.gettimeofday () -. build_start in
  check "perf first query ok"
    (match first with Ok (_, Some "duck-index") -> true | _ -> false);
  List.iter (compare_query perf_db "perf") perf_queries;
  let index_reps = 25 in
  let index_seconds = time_queries false index_reps in
  let scan_reps = 1 in
  let scan_seconds = time_queries true scan_reps in
  let index_avg_ms =
    index_seconds *. 1000.0
    /. float_of_int (index_reps * List.length perf_queries)
  in
  let scan_avg_ms =
    scan_seconds *. 1000.0
    /. float_of_int (scan_reps * List.length perf_queries)
  in
  Printf.printf
    "perf corpus %d sessions %d docs: first query (index build) \
     %.1f ms; index query avg %.3f ms (%d queries); scan query \
     avg %.1f ms (%d queries); speedup %.1fx\n"
    sessions (sessions * 3) (build_seconds *. 1000.0) index_avg_ms
    (index_reps * List.length perf_queries) scan_avg_ms
    (scan_reps * List.length perf_queries)
    (scan_avg_ms /. index_avg_ms);
  check "perf index at least 5x scan" (index_avg_ms *. 5.0 < scan_avg_ms);
  Sqlite_store.close perf_db;
  ignore
    (Sys.command
       ("rm -rf " ^ dir ^ " " ^ dir2 ^ " " ^ perf_dir));
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
