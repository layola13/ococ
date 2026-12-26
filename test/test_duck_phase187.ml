(* Phase 187: ococ thin-client direct-touch tail over the
   daemon: stats scan (main/activity/models/tools/
   compaction), session_search (list + FTS scan/index),
   v1_migration (state kv, session/message insert-ignore,
   copied-session read, delete+insert projected messages,
   session update, event clear, event_sequence upsert),
   server_gap automation_rewake, session_deep (attach /
   inbox / location through the already-wired stores),
   worktree_list/find and exists workspace branch.
   OPENCODE_DUCK_DAEMON=<socket> routes them through the
   frame protocol; unset (or empty) keeps the embedded
   path.  A set-but-unreachable or wrong-db daemon is an
   explicit stderr error with the embedded shapes kept
   and NO silent fallback to the embedded file.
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

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck187-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_for pred =
  let rec go n =
    if pred () then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let start_server db sock max_clients =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients ()
             with exn ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_for (fun () -> Sys.file_exists sock));
  result

let raw_call sock op args =
  let client = Duck_serve.connect sock in
  ignore (Duck_serve.call client "hello" [ "1" ]);
  let r = Duck_serve.call client op args in
  (try ignore (Duck_serve.call client "close" [])
   with Unix.Unix_error _ -> ());
  (try Duck_serve.close_client client with Unix.Unix_error _ -> ());
  r

let raw_rows sock table =
  match raw_call sock "row_list" [ table ] with
  | Ok (n :: ncols :: rest) -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols when List.length rest = n * ncols ->
          let rec take k acc = function
            | [] -> (List.rev acc, [])
            | x :: xs ->
                if k = 0 then (List.rev acc, x :: xs)
                else take (k - 1) (x :: acc) xs
          in
          let rec rows acc fields =
            if fields = [] then List.rev acc
            else
              let row, rest = take ncols [] fields in
              rows (row :: acc) rest
          in
          rows [] rest
      | _ -> [])
  | _ -> []

let raw_has sock table col_idx value =
  List.exists
    (fun row -> List.nth_opt row col_idx = Some ("T" ^ value))
    (raw_rows sock table)

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in ic)
    (fun () -> really_input_string ic (in_channel_length ic))

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  go 0

let location dir =
  { Sqlite_store.project_id = "prj187"; directory = dir;
    slug = "p187"; version = "2.5.1"; workspace_id = None;
    path = None }

let search_input query =
  { Session_search.query; project_id = None; session_id = None;
    directory = None; subagents = Some true; limit = Some 10;
    offset = None }

let search_text db query =
  match Session_search.search db (search_input query) with
  | Ok json -> Json.to_string json
  | Error e -> "ERROR:" ^ e

let stats_main db =
  Sqlite_store.stats_main_usage db ~session_ids:[ "ses_a" ]
    ~from_ms:0 ~to_ms:max_int

let () =
  let dir = tmpdir "main" in
  let store_path = Filename.concat dir "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  let sock = Filename.concat dir "duck.sock" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "default embedded project+session seed"
    (Sqlite_store.upsert_project db ~id:"prj187" ~worktree:dir ()
     = Ok ()
    &&
    let s = Session.create ~title:"Alpha zebra" "ses_a" in
    Session.add_user s ~id:"msg_a1" "zebra hello";
    Session.add_assistant s "zebra reply";
    match
      Sqlite_store.save_session db ~location:(location dir) s
    with
    | Ok _ -> true
    | Error _ -> false);
  check "default embedded worktree create/list/find"
    (Sqlite_store.worktree_create db ~project_id:"prj187"
       ~directory:"/tmp/wt187" ~strategy:"git" ()
     = Ok true
    && Sqlite_store.worktree_create db ~project_id:"prj187"
         ~directory:"/tmp/wt187b" ()
       = Ok true
    && (match Sqlite_store.worktree_list db ~project_id:"prj187" with
        | Ok entries ->
            List.sort String.compare
              (List.map
                 (fun e -> e.Sqlite_store.directory)
                 entries)
            = [ "/tmp/wt187"; "/tmp/wt187b" ]
        | Error _ -> false)
    && (match
          Sqlite_store.worktree_find db ~project_id:"prj187"
            ~directory:"/tmp/wt187"
        with
        | Ok (Some e) -> e.Sqlite_store.strategy = Some "git"
        | _ -> false));
  Workspace_store.upsert db
    { Duck_domain.ws_id = "ws187"; ws_provider = "local";
      ws_binding = None; ws_created_at = 100L;
      ws_last_used_at = 100L };
  check "default embedded exists workspace"
    (Sqlite_store.exists db "workspace" "ws187" = Ok true
    && Sqlite_store.exists db "workspace" "ws_nope" = Ok false);
  check "default embedded stats main/activity/compaction seed"
    (match stats_main db with
     | Some m ->
         m.Sqlite_store.main_sessions = 1
         && m.main_prompts = 1 && m.main_steps = 1
     | None -> false);
  check "default embedded event append for compaction"
    (match
       Sqlite_store.event_append db ~aggregate_id:"ses_a"
         ~type_:"session.usage.recorded"
         ~data:
           (Json.Object
              [ ("source", Json.String "compaction");
                ("cost", Json.Number "1.5");
                ( "tokens",
                  Json.Object
                    [ ("input", Json.Number "10");
                      ("output", Json.Number "20");
                      ("reasoning", Json.Number "3");
                      ( "cache",
                        Json.Object
                          [ ("read", Json.Number "4");
                            ("write", Json.Number "5") ] ) ] ) ])
     with
     | Ok _ -> true
     | Error _ -> false);
  check "default embedded stats compaction/activity/models/tools"
    ((match
        Sqlite_store.stats_compaction_usage db
          ~session_ids:[ "ses_a" ] ~from_ms:0 ~to_ms:max_int
      with
      | Some u ->
          u.Sqlite_store.usage_input = 10.
          && u.usage_output = 20. && u.usage_cost = 1.5
      | None -> false)
    && (match
          Sqlite_store.stats_activity db ~session_ids:[ "ses_a" ]
            ~from_ms:0 ~to_ms:max_int
            ~day_expr:"date(m.time_created / 1000, 'unixepoch')"
        with
        | Some [ (_, 1) ] -> true
        | _ -> false)
    && Sqlite_store.stats_models db ~session_ids:[ "ses_a" ]
         ~from_ms:0 ~to_ms:max_int
       <> None
    && Sqlite_store.stats_tools db ~session_ids:[ "ses_a" ]
         ~from_ms:0 ~to_ms:max_int
       <> None);
  check "default embedded search list+fts"
    (contains (search_text db None) "ses_a"
    && contains (search_text db (Some "zebra")) "ses_a");
  Session_inbox_store.insert_ignore db
    { Duck_domain.si_id = "inbox187"; si_session_id = "ses_a";
      si_type = "user"; si_payload = "{}"; si_delivery = "steer";
      si_wake = true; si_enqueued_seq = 1; si_created = 100L };
  check "default embedded automation seed"
    (Artifact_automation_store.automation_put db
       { Duck_domain.aut_id = "aut187"; aut_project_id = "prj187";
         aut_session_id = Some "ses_a"; aut_directory = dir;
         aut_name = "a187"; aut_trigger = None; aut_tz = "UTC";
         aut_action = None; aut_status = "active";
         aut_next_due_at = None; aut_expires_at = None;
         aut_run_count = 0L; aut_failures = 0L;
         aut_last_run_at = None;
         aut_last_message_id = Some "inbox187";
         aut_last_outcome = None; aut_last_output = None;
         aut_timeout = None; aut_retry_at = None; aut_state = None;
         aut_event_position = None; aut_created = 100L;
         aut_updated = 100L }
     = Ok ());
  let gap = Server_gap.make_state () in
  gap.Server_gap.db <- Some db;
  check "default embedded automation_rewake"
    (Server_gap.automation_rewake gap = [ "ses_a" ]);
  let deep = Session_deep.make_state () in
  Session_deep.attach_db deep db;
  check "default embedded session_deep attach inbox+location"
    (List.exists
       (fun (i : Session_deep.inbox_item) -> i.id = "inbox187")
       (Session_deep.inbox_list deep "ses_a")
    && (match Session_deep.location_of deep "ses_a" with
        | Some loc -> loc.Session_deep.directory = dir
        | None -> false));
  (* daemon up: the tail families route through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  check "daemon stats main/activity/models/tools/compaction"
    ((match stats_main db with
      | Some m ->
          m.Sqlite_store.main_sessions = 1
          && m.main_prompts = 1 && m.main_steps = 1
      | None -> false)
    && (match
          Sqlite_store.stats_activity db ~session_ids:[ "ses_a" ]
            ~from_ms:0 ~to_ms:max_int
            ~day_expr:"date(m.time_created / 1000, 'unixepoch')"
        with
        | Some [ (_, 1) ] -> true
        | _ -> false)
    && Sqlite_store.stats_models db ~session_ids:[ "ses_a" ]
         ~from_ms:0 ~to_ms:max_int
       <> None
    && Sqlite_store.stats_tools db ~session_ids:[ "ses_a" ]
         ~from_ms:0 ~to_ms:max_int
       <> None
    && (match
          Sqlite_store.stats_compaction_usage db
            ~session_ids:[ "ses_a" ] ~from_ms:0 ~to_ms:max_int
        with
        | Some u -> u.Sqlite_store.usage_input = 10.
        | None -> false)
    && stats_main db <> None
    && Sqlite_store.stats_main_usage db
         ~session_ids:[ "ses_missing" ] ~from_ms:0 ~to_ms:max_int
       = None);
  check "daemon search list+index+scan"
    (contains (search_text db None) "ses_a"
    && contains (search_text db (Some "zebra")) "duck-index"
    && contains (search_text db (Some "zebra")) "ses_a"
    &&
    (Unix.putenv "OPENCODE_DUCK_FTS" "scan";
     let text = search_text db (Some "zebra") in
     Unix.putenv "OPENCODE_DUCK_FTS" "";
     contains text "duck-scan-degraded" && contains text "ses_a"));
  check "daemon worktree list/find + exists workspace"
    ((match Sqlite_store.worktree_list db ~project_id:"prj187" with
      | Ok entries -> List.length entries = 2
      | Error _ -> false)
    && (match
          Sqlite_store.worktree_find db ~project_id:"prj187"
            ~directory:"/tmp/wt187"
        with
        | Ok (Some e) -> e.Sqlite_store.strategy = Some "git"
        | _ -> false)
    && Sqlite_store.worktree_find db ~project_id:"prj187"
         ~directory:"/tmp/wt_nope"
       = Ok None
    && Sqlite_store.exists db "workspace" "ws187" = Ok true
    && Sqlite_store.exists db "workspace" "ws_nope" = Ok false);
  check "daemon automation_rewake + session_deep attach"
    (Server_gap.automation_rewake gap = [ "ses_a" ]
    &&
    let deep2 = Session_deep.make_state () in
    Session_deep.attach_db deep2 db;
    List.exists
      (fun (i : Session_deep.inbox_item) -> i.id = "inbox187")
      (Session_deep.inbox_list deep2 "ses_a")
    && (match Session_deep.location_of deep2 "ses_a" with
        | Some loc -> loc.Session_deep.directory = dir
        | None -> false));
  check "daemon session_deep admit lands via daemon"
    (let deep3 = Session_deep.make_state () in
     Session_deep.attach_db deep3 db;
     ignore
       (Session_deep.admit deep3 ~session_id:"ses_a"
          ~id:"inbox187b" ~kind:"user"
          ~payload:(Json.Object []) ~delivery:"queue"
          ~admitted_after:0);
     raw_has sock "session_inbox" 0 "inbox187b");
  check "daemon event_sequence upsert set/only_raise"
    (Event_sequence.upsert db "ses_a" 5 ~only_raise:false = Ok ()
    && Event_sequence.upsert db "ses_a" 3 ~only_raise:true = Ok ()
    && List.exists
         (fun row ->
           List.nth_opt row 0 = Some "Tses_a"
           && List.nth_opt row 1 = Some "I5")
         (raw_rows sock "event_sequence"));
  (* concurrency: shared connection serialises the tail *)
  let errors = ref 0 in
  let threads =
    List.init 8 (fun _ ->
        Thread.create
          (fun () ->
            for _ = 1 to 10 do
              if stats_main db = None then incr errors;
              if not (contains (search_text db (Some "zebra")) "ses_a")
              then incr errors;
              (match
                 Sqlite_store.worktree_list db ~project_id:"prj187"
               with
               | Ok entries ->
                   if List.length entries <> 2 then incr errors
               | Error _ -> incr errors);
              if Sqlite_store.exists db "workspace" "ws187" <> Ok true
              then incr errors;
              if Server_gap.automation_rewake gap <> [ "ses_a" ]
              then incr errors
            done)
          ())
  in
  List.iter Thread.join threads;
  check "daemon 8-thread stats/search/worktree/rewake" (!errors = 0);
  (* v1_migration over the daemon on a second store *)
  let dir2 = tmpdir "v1" in
  let store2_path = Filename.concat dir2 "opencode.db" in
  let duck2_path = store2_path ^ ".duck" in
  let sock2 = Filename.concat dir2 "duck.sock" in
  let text s = Duck_db.Text s in
  let int n = Duck_db.Int (Int64.of_int n) in
  let null = Duck_db.Null in
  let die = function Ok x -> x | Error e -> failwith e in
  let write_sqlite path build =
    let d = Duck_db.open_db () in
    build d;
    ignore (die (Sqlite_file.write_sqlite_file d path))
  in
  let table d name columns rows =
    die (Duck_db.create_table d name columns);
    List.iter (fun row -> die (Duck_db.insert d name row)) rows
  in
  let session_columns =
    [ "id"; "project_id"; "workspace_id"; "parent_id"; "slug";
      "directory"; "path"; "title"; "version"; "share_url";
      "summary_additions"; "summary_deletions"; "summary_files";
      "summary_diffs"; "metadata"; "cost"; "tokens_input";
      "tokens_output"; "tokens_reasoning"; "tokens_cache_read";
      "tokens_cache_write"; "revert"; "permission"; "agent";
      "model"; "time_created"; "time_updated"; "time_compacting";
      "time_archived" ]
  in
  write_sqlite store2_path (fun d ->
      table d "project"
        [ "id"; "worktree"; "vcs"; "name"; "icon_url";
          "icon_url_override"; "icon_color"; "time_created";
          "time_updated"; "time_initialized"; "time_active";
          "sandboxes"; "commands" ]
        [ [ text "proj_v1"; text "/w"; null; null; null; null;
            null; int 1; int 1; null; int 1; text "[]"; null ] ];
      table d "session" session_columns
        [ List.map
            (fun column ->
              match column with
              | "id" -> text "ses_v1"
              | "project_id" -> text "proj_v1"
              | "slug" -> text "slugv1"
              | "directory" -> text "/w"
              | "title" -> text "V1 title"
              | "version" -> text "1.0"
              | "cost" -> text "0"
              | "time_created" -> int 100
              | "time_updated" -> int 500
              | c
                when String.length c > 7
                     && String.sub c 0 7 = "tokens_" ->
                  int 0
              | _ -> null)
            session_columns ];
      table d "message"
        [ "id"; "session_id"; "time_created"; "time_updated";
          "data" ]
        [ [ text "msg_v1"; text "ses_v1"; int 100; int 100;
            text
              "{\"role\":\"user\",\"time\":{\"created\":100},\"agent\":\"build\",\"model\":{\"providerID\":\"p\",\"modelID\":\"m\"}}"
          ] ];
      table d "part"
        [ "id"; "message_id"; "session_id"; "time_created";
          "time_updated"; "data" ]
        [ [ text "prt_v1"; text "msg_v1"; text "ses_v1"; int 100;
            int 100;
            text "{\"type\":\"text\",\"text\":\"hello v1\"}" ] ]);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let db2 =
    match Sqlite_store.open_store ~schema:false store2_path with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  check "v1 embedded event seed (clear target)"
    (match
       Sqlite_store.event_append db2 ~aggregate_id:"ses_v1"
         ~type_:"old.event" ~data:(Json.Object [])
     with
     | Ok _ -> true
     | Error _ -> false);
  let _srv2 = start_server duck2_path sock2 max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock2;
  let options =
    { (V1_migration.default_options ~data_dir:dir2) with
      V1_migration.next_database_path = None }
  in
  check "daemon v1 status required"
    (V1_migration.status db2 = Ok V1_migration.Required);
  check "daemon v1 run completed"
    (match V1_migration.run db2 options with
     | Ok V1_migration.Completed -> true
     | Ok _ -> false
     | Error e ->
         Printf.printf "v1 daemon error: %s\n%!"
           (Sqlite_store.error_to_string e);
         false);
  check "daemon v1 rows landed via daemon"
    (raw_has sock2 "session_v2" 0 "ses_v1"
    && raw_has sock2 "project" 0 "proj_v1"
    && List.length (raw_rows sock2 "session_message") = 1
    && raw_rows sock2 "event" = []
    && raw_has sock2 "event_sequence" 0 "ses_v1"
    && (match raw_call sock2 "kv_get" [ "migration.v1-v2" ] with
        | Ok [ "1"; v ] -> contains v "completed"
        | Ok _ -> (
            (* state key name is internal; fall back to status *)
            V1_migration.status db2 = Ok V1_migration.Completed)
        | Error _ -> false));
  check "daemon v1 status completed + rerun no-op"
    (V1_migration.status db2 = Ok V1_migration.Completed
    && (match V1_migration.run db2 options with
        | Ok V1_migration.Completed -> true
        | _ -> false)
    && List.length (raw_rows sock2 "session_message") = 1);
  (* unreachable: explicit shapes, no embedded fallback *)
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  let before = read_file duck_path in
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable stats all None"
    (stats_main db = None
    && Sqlite_store.stats_activity db ~session_ids:[ "ses_a" ]
         ~from_ms:0 ~to_ms:max_int
         ~day_expr:"date(m.time_created / 1000, 'unixepoch')"
       = None
    && Sqlite_store.stats_models db ~session_ids:[ "ses_a" ]
         ~from_ms:0 ~to_ms:max_int
       = None
    && Sqlite_store.stats_tools db ~session_ids:[ "ses_a" ]
         ~from_ms:0 ~to_ms:max_int
       = None
    && Sqlite_store.stats_compaction_usage db
         ~session_ids:[ "ses_a" ] ~from_ms:0 ~to_ms:max_int
       = None);
  check "unreachable search Error index_unavailable"
    (contains (search_text db None) "ERROR:"
    && contains (search_text db (Some "zebra")) "ERROR:");
  check "unreachable worktree/exists shapes"
    (Sqlite_store.worktree_list db ~project_id:"prj187" = Ok []
    && Sqlite_store.worktree_find db ~project_id:"prj187"
         ~directory:"/tmp/wt187"
       = Ok None
    && Sqlite_store.exists db "workspace" "ws187" = Ok false);
  check "unreachable rewake/session_deep empty"
    (Server_gap.automation_rewake gap = []
    &&
    let deep4 = Session_deep.make_state () in
    Session_deep.attach_db deep4 db;
    Session_deep.inbox_list deep4 "ses_a" = []
    && Session_deep.location_of deep4 "ses_a" = None);
  check "unreachable event_sequence upsert refused"
    (match Event_sequence.upsert db "ses_a" 9 ~only_raise:false with
     | Error _ -> true
     | Ok () -> false);
  check "unreachable v1 status/run refused"
    ((match V1_migration.status db2 with
      | Error _ -> true
      | Ok _ -> false)
    && (match V1_migration.run db2 options with
        | Error _ -> true
        | Ok _ -> false));
  check "unreachable writes never touched embedded file"
    (read_file duck_path = before);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after unreachable"
    (stats_main db <> None
    && contains (search_text db (Some "zebra")) "ses_a"
    && Sqlite_store.exists db "workspace" "ws187" = Ok true
    && Server_gap.automation_rewake gap = [ "ses_a" ]
    && V1_migration.status db2 = Ok V1_migration.Completed);
  (* wrong-db daemon refused, never written *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srvw =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  check "wrong-db stats/search/worktree/rewake refused"
    (stats_main db = None
    && contains (search_text db (Some "zebra")) "ERROR:"
    && Sqlite_store.worktree_list db ~project_id:"prj187" = Ok []
    && Sqlite_store.exists db "workspace" "ws187" = Ok false
    && Server_gap.automation_rewake gap = []
    && (match Event_sequence.upsert db "ses_wrong" 1
              ~only_raise:false with
        | Error _ -> true
        | Ok () -> false)
    && (match V1_migration.status db2 with
        | Error _ -> true
        | Ok _ -> false));
  check "wrong-db writes never landed"
    (not (raw_has wrong_sock "event_sequence" 0 "ses_wrong"));
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after wrong-db"
    (stats_main db <> None
    && Event_sequence.latest_seq db "ses_wrong" = None);
  (* restart reconnect *)
  let store3_path = Filename.concat dir "three.db" in
  let duck3_path = store3_path ^ ".duck" in
  let sock3 = Filename.concat dir "duck3.sock" in
  let db3 =
    match Sqlite_store.open_store store3_path with
    | Ok db -> db
    | Error _ -> failwith "open_store3"
  in
  ignore
    (Sqlite_store.upsert_project db3 ~id:"prj187" ~worktree:dir ());
  let s3 = Session.create ~title:"Three zebra" "ses_a" in
  Session.add_user s3 ~id:"msg_3" "zebra three";
  ignore
    (Sqlite_store.save_session db3 ~location:(location dir) s3);
  let _srv3 = start_server duck3_path sock3 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock3;
  check "second daemon stats/search"
    (stats_main db3 <> None
    && contains (search_text db3 (Some "zebra")) "ses_a");
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock3)));
  let _srv4 = start_server duck3_path sock3 max_int in
  check "reconnect to restarted daemon"
    (stats_main db3 <> None
    && contains (search_text db3 (Some "zebra")) "ses_a");
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
