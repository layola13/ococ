(* Standalone test for duck degraded session search (phase 9):
   --db duck scans session_v2/session_message duck rows with a
   bm25-shaped ranking, explicitly marked degraded; default
   sqlite path unchanged (build_all/search dispatch only).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/message.ml \
       lib/duck_db.ml .tmp-build/sqlite_store.ml \
       lib/duck_backend.ml lib/session_search.ml \
       test/test_duck_search.ml -o .tmp-build/test_duck_search
   Run: .tmp-build/test_duck_search *)

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let tmpdir =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("duck_search_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let session_row id parent title directory updated =
  List.mapi
    (fun i _ ->
      match i with
      | 0 -> Duck_db.Text id
      | 1 -> Duck_db.Text "proj_1"
      | 3 -> (match parent with None -> Duck_db.Null | Some p -> Duck_db.Text p)
      | 6 -> Duck_db.Text "slug"
      | 7 -> Duck_db.Text directory
      | 9 -> Duck_db.Text title
      | 10 -> Duck_db.Text "2.5.1"
      | 17 -> Duck_db.Text "0.5"
      | 27 -> Duck_db.Int 1000L
      | 28 -> Duck_db.Int updated
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)
    Duck_db.session_v2_columns

let seed db =
  Duck_backend.with_duck "session_search" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      (* phase 24: project parent for the session rows *)
      ignore
        (Duck_db.project_ensure duck ~id:"proj_1"
           ~worktree:"/tmp/work" ~now_ms:1L);
      ignore
        (Duck_db.session_v2_upsert duck
           (session_row "ses_1" None "Database" "/tmp/work"
              3000L));
      ignore
        (Duck_db.session_v2_upsert duck
           (session_row "ses_2" None "Cooking notes" "/tmp/work" 2000L));
      ignore
        (Duck_db.session_v2_upsert duck
           (session_row "ses_3" (Some "ses_1") "child database" "/tmp/other"
              4000L));
      ignore
        (Duck_db.session_message_append duck ~id:"msg_1" ~session_id:"ses_1"
           ~type_:"user" ~created:1100L
           ~data:"{\"text\":\"please migrate the database tables\"}");
      ignore
        (Duck_db.session_message_append duck ~id:"msg_2" ~session_id:"ses_2"
           ~type_:"user" ~created:1200L
           ~data:"{\"text\":\"database of recipes\"}");
      ignore
        (Duck_db.session_message_append duck ~id:"msg_3" ~session_id:"ses_1"
           ~type_:"assistant" ~created:1300L
           ~data:
             "{\"time\":{\"completed\":1400},\"content\":[{\"type\":\"text\",\"text\":\"migration done for database\"}]}");
      (* phase 17: split part rows, envelope content [] *)
      ignore
        (Duck_db.session_message_append duck ~id:"msg_5" ~session_id:"ses_1"
           ~type_:"assistant" ~created:1600L
           ~data:"{\"time\":{\"completed\":1700},\"content\":[]}");
      ignore
        (Duck_db.session_part_insert duck
           { Duck_db.sp_message_id = "msg_5"; sp_session_id = "ses_1";
             sp_ordinal = 0; sp_type = "text"; sp_call_id = None;
             sp_created = 1600L; sp_updated = 1600L;
             sp_data =
               "{\"type\":\"text\",\"text\":\"partonly quokka notes\"}" });
      (* streaming assistant: not indexed *)
      ignore
        (Duck_db.session_message_append duck ~id:"msg_4" ~session_id:"ses_2"
           ~type_:"assistant" ~created:1500L
           ~data:
             "{\"content\":[{\"type\":\"text\",\"text\":\"database streaming\"}]}");
      Duck_backend.persist "session_search" state)

let input ?query ?session_id ?directory ?subagents ?limit () :
    Session_search.input =
  {
    query;
    project_id = None;
    session_id;
    directory;
    subagents;
    limit;
    offset = None;
  }

let results_of = function
  | Ok json -> (
      match Json.find "results" json with
      | Some (Json.Array rows) -> rows
      | _ -> [])
  | Error _ -> []

let session_ids rows =
  List.filter_map
    (fun row ->
      match Json.find "sessionID" row with
      | Some (Json.String id) -> Some id
      | _ -> None)
    rows

let backend_of = function
  | Ok json -> Json.find "searchBackend" json
  | Error _ -> None

let () =
  let db_path = Filename.concat tmpdir "opencode.db" in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db = Sqlite_store.make db_path in
  seed db;
  check "build_all duck is no-op Ok" (Session_search.build_all db = Ok ());
  let found = Session_search.search db (input ~query:"database" ()) in
  check "index marker"
    (backend_of found = Some (Json.String "duck-index"));
  let ids = session_ids (results_of found) in
  check "title-weighted ses_1 first" (List.hd ids = "ses_1");
  check "ses_2 found via user text" (List.mem "ses_2" ids);
  check "child included by default in search" (List.mem "ses_3" ids);
  let no_sub =
    Session_search.search db (input ~query:"database" ~subagents:false ())
  in
  check "subagents=false excludes child"
    (not (List.mem "ses_3" (session_ids (results_of no_sub))));
  let streaming =
    Session_search.search db (input ~query:"streaming" ())
  in
  check "streaming assistant not indexed" (results_of streaming = []);
  let partonly =
    Session_search.search db (input ~query:"quokka" ())
  in
  check "part row text indexed"
    (session_ids (results_of partonly) = [ "ses_1" ]);
  let stem = Session_search.search db (input ~query:"migrations" ()) in
  check "light stem matches migration"
    (List.mem "ses_1" (session_ids (results_of stem)));
  let dir =
    Session_search.search db
      (input ~query:"database" ~directory:"/tmp/other" ())
  in
  check "directory filter" (session_ids (results_of dir) = [ "ses_3" ]);
  let one =
    Session_search.search db (input ~query:"database" ~limit:1 ())
  in
  check "limit 1 session" (List.length (results_of one) = 1);
  let none = Session_search.search db (input ~query:"zzzznope" ()) in
  check "no match empty" (results_of none = []);
  let listed = Session_search.search db (input ()) in
  (match listed with
  | Ok json ->
      check "list marker"
        (Json.find "searchBackend" json
        = Some (Json.String "duck-scan-degraded"));
      (match Json.find "sessions" json with
      | Some (Json.Array rows) ->
          check "list excludes child, updated order"
            (session_ids rows = [ "ses_1"; "ses_2" ])
      | _ -> check "list sessions shape" false)
  | Error _ -> check "list ok" false);
  (* matches capped at 3 per session, snippet present *)
  (match results_of found with
  | first :: _ -> (
      match Json.find "matches" first with
      | Some (Json.Array matches) ->
          check "matches present <=3"
            (matches <> [] && List.length matches <= 3);
          check "snippet present"
            (match matches with
            | m :: _ -> Json.find "snippet" m <> None
            | [] -> false)
      | _ -> check "matches shape" false)
  | [] -> check "results nonempty" false);
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
