(* Phase 19: direct-reader dispatch, credential/env_secret
   wiring (33/33), legacy stock import.

   Against the real library (real Sqlite_store, not the stub),
   unlike the standalone test_duck_* wiring tests:
     dune build -j 2 test/test_duck_phase19.exe
     _build/default/test/test_duck_phase19.exe
   Synthetic data only, isolated temp dirs; never touches a
   real opencode.db or real secrets. *)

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

let key_value k = Credential.Key { key = k; metadata = None }

let location dir =
  { Sqlite_store.project_id = "prj19"; directory = dir; slug = "p19";
    version = "2.5.1"; workspace_id = None; path = None }

let () =
  (* ---------- credential + env_secret, duck ---------- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let dir = temp_dir "duck19_cred" in
  let db = open_ok (Filename.concat dir "opencode.db") in
  check "duck fresh: sqlite file not created"
    (not (Sys.file_exists (Filename.concat dir "opencode.db")));
  let c1 =
    Sqlite_store.credential_create db ~id:"cred_a" ~label:"a"
      ~integration_id:"svc" (key_value "synthetic-a")
  in
  check "credential create duck" (Result.is_ok c1);
  let _ =
    Sqlite_store.credential_create db ~id:"cred_b" ~label:"b"
      ~activate:false ~integration_id:"svc" (key_value "synthetic-b")
  in
  check "credential active is a"
    (match Sqlite_store.credential_active db "svc" with
     | Ok (Some e) -> e.Credential.id = "cred_a" && e.active
     | _ -> false);
  check "credential list order"
    (match Sqlite_store.credential_list db "svc" with
     | Ok [ b; a ] -> a.Credential.id = "cred_a" && b.id = "cred_b"
     | _ -> false);
  check "credential duplicate rejected"
    (Result.is_error
       (Sqlite_store.credential_create db ~id:"cred_a"
          ~integration_id:"svc" (key_value "x")));
  check "credential activate b"
    (Sqlite_store.credential_activate db "cred_b" = Ok true
    && match Sqlite_store.credential_active db "svc" with
       | Ok (Some e) -> e.Credential.id = "cred_b"
       | _ -> false);
  check "credential update label"
    (Sqlite_store.credential_update db "cred_b" ~label:"b2" ()
     = Ok true
    && match Sqlite_store.credential_get db "cred_b" with
       | Ok (Some e) -> e.Credential.label = "b2"
       | _ -> false);
  (* over-bound value: honest error, old row kept *)
  let big = String.make (Duck_db.max_cell_bytes + 1) 'k' in
  check "credential over-bound update rejected"
    (Result.is_error
       (Sqlite_store.credential_update db "cred_b"
          ~value:(key_value big) ())
    && match Sqlite_store.credential_get db "cred_b" with
       | Ok (Some e) -> e.Credential.value = key_value "synthetic-b"
       | _ -> false);
  check "credential remove active promotes replacement"
    (Sqlite_store.credential_remove db "cred_b" = Ok true
    && match Sqlite_store.credential_active db "svc" with
       | Ok (Some e) -> e.Credential.id = "cred_a" && e.active
       | _ -> false);
  (* legacy NULL-integration row: skipped on read, deletable *)
  Duck_backend.with_duck "test" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      ignore
        (Duck_db.credential_put state.duck
           { Duck_db.cr_id = "cred_legacy"; cr_integration_id = None;
             cr_label = "old"; cr_value = "{}"; cr_connector_id = None;
             cr_method_id = None; cr_active = None; cr_created = 1L;
             cr_updated = 1L });
      Duck_backend.persist "test" state);
  check "credential legacy skipped"
    (match Sqlite_store.credential_all db with
     | Ok entries ->
         List.for_all
           (fun e -> e.Credential.id <> "cred_legacy")
           entries
     | _ -> false);
  check "credential legacy remove"
    (Sqlite_store.credential_remove db "cred_legacy" = Ok true);

  let secret id name scope scope_key project_id value created updated =
    { Duck_db.es_id = id; es_name = name; es_scope = scope;
      es_scope_key = scope_key; es_project_id = project_id;
      es_value = value; es_created = created; es_updated = updated }
  in
  (* phase 20 FK parent check: project row first, as the real
     cli/server_gap callers ensure it *)
  ignore
    (Sqlite_store.upsert_project db ~id:"prj19" ~worktree:dir ());
  check "env_secret set duck"
    (Env_secret_store.set_preserving db
       (secret "sec_1" "TOKEN_A" "global" "global" None "synthetic-1"
          100L 100L)
     = Ok ());
  check "env_secret preserving keeps id/created"
    (Env_secret_store.set_preserving db
       (secret "sec_2" "TOKEN_A" "global" "global" None "synthetic-2"
          200L 200L)
     = Ok ()
    && match Env_secret_store.list_all db with
       | Ok [ r ] ->
           r.Duck_db.es_id = "sec_1" && r.es_created = 100L
           && r.es_value = "synthetic-2" && r.es_updated = 200L
       | _ -> false);
  check "env_secret project row + list_for_project"
    (Env_secret_store.set_full db
       (secret "sec_3" "TOKEN_B" "project" "project:prj19"
          (Some "prj19") "synthetic-3" 300L 300L)
     = Ok ()
    && match Env_secret_store.list_for_project db "prj19" with
       | Ok rows -> List.length rows = 2
       | _ -> false
    && match Env_secret_store.list_for_project db "other" with
       | Ok rows -> List.length rows = 1
       | _ -> false);
  check "env_secret over-bound rejected, old kept"
    (Result.is_error
       (Env_secret_store.set_preserving db
          (secret "sec_9" "TOKEN_A" "global" "global" None big 400L
             400L))
    && match Env_secret_store.list_all db with
       | Ok rows ->
           List.exists
             (fun r ->
               r.Duck_db.es_name = "TOKEN_A"
               && r.es_value = "synthetic-2")
             rows
       | _ -> false);
  check "env_secret delete_project cascade"
    (Env_secret_store.delete_project db "prj19" = Ok true
    && match Env_secret_store.list_all db with
       | Ok rows -> List.length rows = 1
       | _ -> false);
  check "env_secret remove"
    (Env_secret_store.remove db ~scope_key:"global" ~name:"TOKEN_A"
     = Ok true
    && Env_secret_store.list_all db = Ok []);
  Sqlite_store.close db;

  (* ---------- credential + env_secret, default sqlite ---------- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let dir = temp_dir "duck19_sqlite" in
  let db = open_ok (Filename.concat dir "opencode.db") in
  check "credential sqlite create/active"
    (Result.is_ok
       (Sqlite_store.credential_create db ~id:"cred_s"
          ~integration_id:"svc" (key_value "synthetic-s"))
    && match Sqlite_store.credential_active db "svc" with
       | Ok (Some e) -> e.Credential.id = "cred_s"
       | _ -> false);
  check "env_secret sqlite preserving"
    (Env_secret_store.set_preserving db
       (secret "sec_s1" "TOKEN_S" "global" "global" None "v1" 100L
          100L)
     = Ok ()
    && Env_secret_store.set_preserving db
         (secret "sec_s2" "TOKEN_S" "global" "global" None "v2" 200L
            200L)
       = Ok ()
    && match Env_secret_store.list_all db with
       | Ok [ r ] ->
           r.Duck_db.es_id = "sec_s1" && r.es_value = "v2"
       | _ -> false);
  Sqlite_store.close db;

  (* ---------- stats + blob refs + rewake, duck ---------- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let dir = temp_dir "duck19_stats" in
  let db = open_ok (Filename.concat dir "opencode.db") in
  ignore
    (Sqlite_store.upsert_project db ~id:"prj19" ~worktree:dir ());
  let session =
    match
      Sqlite_store.create_session db ~id:"ses19"
        ~location:(location dir) ()
    with
    | Ok s -> s
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  ignore session;
  let png_b64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII="
  in
  let blob_dir = Filename.concat dir "blobs" in
  Sqlite_store.set_media_blob db ~enabled:true
    ~blob_dir:(Some blob_dir);
  let user =
    Message.User
      { base = Message.base (); text = "look";
        files =
          Some
            [ Message.Object
                [ ("data", Message.String png_b64);
                  ("mime", Message.String "image/png");
                  ("name", Message.String "pic.png") ] ];
        agents = None; skills = None }
  in
  check "append user duck"
    (Result.is_ok (Sqlite_store.append_message db "ses19" user));
  let duck_counts =
    Duck_backend.with_duck "test" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        ( List.length (Duck_db.blob_v2_all state.duck),
          List.length (Duck_db.blob_ref_v2_all state.duck),
          List.length (Duck_db.session_asset_all state.duck) ))
  in
  check "blob_refs landed in duck" (duck_counts = (1, 1, 1));
  check "asset list duck"
    (match Sqlite_store.list_session_assets db "ses19" with
     | Ok [ _ ] -> true
     | _ -> false);
  (* assistant with tokens/model/tool part for stats *)
  let assistant =
    Message.assistant_text ~agent:"build"
      ~model:
        { Message.id = "model19"; providerID = "prov19";
          variant = None }
      ~cost:1.5
      ~tokens:
        { Message.input = 10.; output = 5.; reasoning = 2.;
          cache_read = 3.; cache_write = 1. }
      "done"
  in
  check "append assistant duck"
    (Result.is_ok (Sqlite_store.append_message db "ses19" assistant));
  let now = Int64.to_int (Message.now_ms ()) in
  check "stats main duck"
    (match
       Sqlite_store.stats_main_usage db ~session_ids:[ "ses19" ]
         ~from_ms:0 ~to_ms:(now + 100000)
     with
     | Some main ->
         main.Sqlite_store.main_sessions = 1
         && main.main_prompts = 1 && main.main_steps = 1
         && main.main_input = 10. && main.main_cost = 1.5
     | None -> false);
  check "stats activity duck"
    (match
       Sqlite_store.stats_activity db ~session_ids:[ "ses19" ]
         ~from_ms:0 ~to_ms:(now + 100000)
         ~day_expr:"date(m.time_created / 1000, 'unixepoch')"
     with
     | Some [ (_, 1) ] -> true
     | _ -> false);
  check "event append/log duck"
    (Result.is_ok
       (Sqlite_store.event_append db ~aggregate_id:"ses19"
          ~type_:"session.usage.recorded"
          ~data:
            (Json.Object
               [ ("source", Json.String "compaction");
                 ("cost", Json.Number "2.5");
                 ( "tokens",
                   Json.Object
                     [ ("input", Json.Number "4");
                       ("output", Json.Number "2");
                       ("reasoning", Json.Number "1");
                       ( "cache",
                         Json.Object
                           [ ("read", Json.Number "1");
                             ("write", Json.Number "0") ] ) ] ) ]))
    && List.length
         (Sqlite_store.event_log_read db ~aggregate_id:"ses19"
            ~after:(-1) ())
       = 1);
  check "stats compaction duck"
    (match
       Sqlite_store.stats_compaction_usage db
         ~session_ids:[ "ses19" ] ~from_ms:0
         ~to_ms:(now + 100000)
     with
     | Some usage ->
         usage.Sqlite_store.usage_input = 4.
         && usage.usage_cost = 2.5
     | None -> false);
  (* automation rewake over duck rows *)
  Duck_backend.with_duck "test" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      ignore
        (Duck_db.session_inbox_insert_ignore state.duck
           { Duck_db.si_id = "inb19"; si_session_id = "ses19";
             si_type = "automation"; si_payload = "{}";
             si_delivery = "pending"; si_wake = true;
             si_enqueued_seq = 1; si_created = 1000L });
      ignore
        (Duck_db.automation_put state.duck
           { Duck_db.aut_id = "aut19"; aut_project_id = "prj19";
             aut_session_id = Some "ses19"; aut_directory = dir;
             aut_name = "a19"; aut_trigger = None; aut_tz = "UTC";
             aut_action = None; aut_status = "active";
             aut_next_due_at = None; aut_expires_at = None;
             aut_run_count = 0L; aut_failures = 0L;
             aut_last_run_at = None;
             aut_last_message_id = Some "inb19";
             aut_last_outcome = None; aut_last_output = None;
             aut_timeout = None; aut_retry_at = None; aut_state = None;
             aut_event_position = None; aut_created = 1000L;
             aut_updated = 1000L });
      Duck_backend.persist "test" state);
  let gap_state = Server_gap.make_state ~directory:dir () in
  Server_gap.attach_db gap_state db;
  check "automation rewake duck"
    (Server_gap.automation_rewake gap_state = [ "ses19" ]);
  (* remove session releases duck blob rows + file *)
  let blob_files =
    if Sys.file_exists blob_dir then Sys.readdir blob_dir else [||]
  in
  check "blob file staged duck" (Array.length blob_files = 1);
  check "remove session duck"
    (Sqlite_store.remove_session db "ses19" = Ok ()
    && Duck_backend.with_duck "test" db.Sqlite_store.path
         db.Sqlite_store.duck_token (fun state ->
           Duck_db.blob_v2_all state.duck = []
           && Duck_db.blob_ref_v2_all state.duck = []
           && Duck_db.session_asset_all state.duck = [])
    && Array.length (Sys.readdir blob_dir) = 0);
  Sqlite_store.close db;

  (* ---------- legacy stock import ---------- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let dir = temp_dir "duck19_import" in
  let db_path = Filename.concat dir "opencode.db" in
  let db = open_ok db_path in
  Kv.set db "import:key" (Json.String "imported");
  ignore
    (Sqlite_store.credential_create db ~id:"cred_imp"
       ~integration_id:"svc" (key_value "synthetic-import"));
  ignore
    (Env_secret_store.set_preserving db
       (secret "sec_imp" "TOKEN_IMP" "global" "global" None
          "synthetic-secret" 100L 100L));
  ignore (Sqlite_store.upsert_project db ~id:"prj19" ~worktree:dir ());
  let _ =
    Sqlite_store.create_session db ~id:"ses_imp"
      ~location:(location dir) ()
  in
  ignore
    (Sqlite_store.append_message db "ses_imp"
       (Message.user "stock hello"));
  Sqlite_store.close db;
  (* checkpoint WAL for a deterministic fixture (phase
     53: the native-reader import replays an
     uncheckpointed -wal too; phase53 covers that) *)
  ignore
    (Sys.command
       (Printf.sprintf "sqlite3 %s 'PRAGMA wal_checkpoint(TRUNCATE);'"
          (Filename.quote db_path)));
  let digest_before = Digest.to_hex (Digest.file db_path) in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db = open_ok db_path in
  check "import created duck file"
    (Sys.file_exists (db_path ^ ".duck"));
  check "import left sqlite unchanged"
    (Digest.to_hex (Digest.file db_path) = digest_before);
  check "imported kv readable"
    (Kv.get db "import:key" = Some (Json.String "imported"));
  check "imported credential readable"
    (match Sqlite_store.credential_active db "svc" with
     | Ok (Some e) -> e.Credential.id = "cred_imp"
     | _ -> false);
  check "imported env_secret readable"
    (match Env_secret_store.list_all db with
     | Ok [ r ] -> r.Duck_db.es_value = "synthetic-secret"
     | _ -> false);
  check "imported session readable"
    (match Sqlite_store.list_sessions db ~limit:10 () with
     | Ok sessions ->
         List.exists (fun s -> Session.id s = "ses_imp") sessions
     | _ -> false);
  check "imported message readable"
    (match Sqlite_store.messages db "ses_imp" ~order:Session_store.Asc () with
     | Ok [ _ ] -> true
     | _ -> false);
  Kv.set db "import:after" (Json.String "duck-only");
  Sqlite_store.close db;
  check "duck writes left sqlite unchanged"
    (Digest.to_hex (Digest.file db_path) = digest_before);
  (* restart: read back from duck, no re-import *)
  let db = open_ok db_path in
  check "restart reads duck rows"
    (Kv.get db "import:after" = Some (Json.String "duck-only")
    && Kv.get db "import:key" = Some (Json.String "imported"));
  Sqlite_store.close db;
  check "sqlite still unchanged after restart"
    (Digest.to_hex (Digest.file db_path) = digest_before);

  Printf.printf "%d ok, %d fail\n" (!total - !failures) !failures;
  if !failures > 0 then exit 1
