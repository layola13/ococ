(* Phase 20: v1_migration duck target, FK parent checks +
   cascade/SET NULL compensation, FTS5 bm25 alignment.

   Against the real library:
     dune build -j 2 test/test_duck_phase20.exe
     _build/default/test/test_duck_phase20.exe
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

let digest path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  Digest.to_hex (Digest.string data)

(* ---------- 1) v1_migration on duck ---------- *)

let test_v1_duck () =
  let dir = temp_dir "duck20_v1" in
  let db_path = Filename.concat dir "opencode.db" in
  (* seed a legacy v1 sqlite file (sqlite backend) *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let seed =
    match Sqlite_store.open_store ~schema:false db_path with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  exec_ok seed
    {|
CREATE TABLE project (id text PRIMARY KEY, worktree text NOT NULL, vcs text,
  name text, icon_url text, icon_url_override text, icon_color text,
  time_created integer NOT NULL, time_updated integer NOT NULL,
  time_initialized integer, time_active integer DEFAULT 0 NOT NULL,
  sandboxes text NOT NULL, commands text);
CREATE TABLE session (id text PRIMARY KEY, project_id text NOT NULL,
  workspace_id text, parent_id text, slug text NOT NULL,
  directory text NOT NULL, path text, title text, version text NOT NULL,
  share_url text, summary_additions integer, summary_deletions integer,
  summary_files integer, summary_diffs text, metadata text,
  cost real DEFAULT 0 NOT NULL, tokens_input integer DEFAULT 0 NOT NULL,
  tokens_output integer DEFAULT 0 NOT NULL,
  tokens_reasoning integer DEFAULT 0 NOT NULL,
  tokens_cache_read integer DEFAULT 0 NOT NULL,
  tokens_cache_write integer DEFAULT 0 NOT NULL, revert text,
  permission text, agent text, model text, time_created integer NOT NULL,
  time_updated integer NOT NULL, time_compacting integer,
  time_archived integer);
CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL,
  time_created integer NOT NULL, time_updated integer NOT NULL,
  data text NOT NULL);
CREATE TABLE part (id text PRIMARY KEY, message_id text NOT NULL,
  session_id text NOT NULL, time_created integer NOT NULL,
  time_updated integer NOT NULL, data text NOT NULL);
CREATE TABLE migration_v1_api_message (id text PRIMARY KEY,
  session_id text NOT NULL, type text NOT NULL, seq integer NOT NULL,
  time_created integer NOT NULL, time_updated integer NOT NULL,
  data text NOT NULL);
INSERT INTO project (id, worktree, time_created, time_updated, sandboxes)
  VALUES ('proj_1', '/w', 1, 1, '[]');
INSERT INTO session (id, project_id, slug, directory, title, version,
  time_created, time_updated)
  VALUES ('ses_1', 'proj_1', 'slug', '/w', 'Title', '1.0', 100, 500);
INSERT INTO session (id, project_id, slug, directory, version,
  time_created, time_updated)
  VALUES ('ses_2', 'missing', 'slug2', 'relative/dir', '1.0', 100, 600);
INSERT INTO session (id, project_id, slug, directory, version,
  time_created, time_updated)
  VALUES ('ses_3', 'proj_1', 'slug3', '/w', '1.0', 100, 700);
INSERT INTO message VALUES ('msg_1', 'ses_1', 100, 100,
  '{"role":"user","time":{"created":100},"agent":"build","model":{"providerID":"p","modelID":"m"}}');
INSERT INTO part VALUES ('prt_1', 'msg_1', 'ses_1', 100, 100,
  '{"type":"text","text":"hello v1"}');
INSERT INTO migration_v1_api_message VALUES
  ('api_1', 'ses_3', 'user', 0, 100, 100, '{"text":"from api"}');
|};
  Sqlite_store.close seed;
  (* opencode-next.db beside it *)
  let next =
    match
      Sqlite_store.open_store ~schema:false
        (Filename.concat dir "opencode-next.db")
    with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  exec_ok next
    {|
CREATE TABLE project (id text PRIMARY KEY, worktree text NOT NULL, vcs text,
  name text, icon_url text, icon_url_override text, icon_color text,
  time_created integer NOT NULL, time_updated integer NOT NULL,
  time_initialized integer, sandboxes text NOT NULL, commands text);
CREATE TABLE session (id text PRIMARY KEY, project_id text NOT NULL,
  workspace_id text, parent_id text, slug text NOT NULL,
  directory text NOT NULL, path text, title text, version text NOT NULL,
  share_url text, summary_additions integer, summary_deletions integer,
  summary_files integer, summary_diffs text, metadata text,
  cost real DEFAULT 0 NOT NULL, tokens_input integer DEFAULT 0 NOT NULL,
  tokens_output integer DEFAULT 0 NOT NULL,
  tokens_reasoning integer DEFAULT 0 NOT NULL,
  tokens_cache_read integer DEFAULT 0 NOT NULL,
  tokens_cache_write integer DEFAULT 0 NOT NULL, revert text,
  permission text, agent text, model text, time_created integer NOT NULL,
  time_updated integer NOT NULL, time_compacting integer,
  time_archived integer, time_suspended integer);
CREATE TABLE session_message (id text PRIMARY KEY, session_id text NOT NULL,
  type text NOT NULL, seq integer NOT NULL, time_created integer NOT NULL,
  time_updated integer NOT NULL, data text NOT NULL);
INSERT INTO project (id, worktree, time_created, time_updated, sandboxes)
  VALUES ('proj_next', '/n', 1, 1, '[]');
INSERT INTO session (id, project_id, slug, directory, title, version,
  time_created, time_updated)
  VALUES ('ses_next', 'proj_next', 'slugn', '/n', 'Next', '2.0', 100, 800);
INSERT INTO session_message VALUES
  ('nmsg_1', 'ses_next', 'user', 0, 100, 100, '{"text":"next hello"}');
|};
  Sqlite_store.close next;
  let before = digest db_path in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  check "v1 duck status required before run"
    (Cli_wire.v1_status_json ~db_path
     = Json.Object [ ("status", Json.String "required") ]);
  (match Cli_wire.run_v1_migration ~db_path ~data_dir:dir with
   | Ok V1_migration.Completed -> check "v1 duck run completed" true
   | Ok _ -> check "v1 duck run completed" false
   | Error e ->
       Printf.printf "v1 duck error: %s\n"
         (Sqlite_store.error_to_string e);
       check "v1 duck run completed" false);
  check "v1 duck status completed after run"
    (Cli_wire.v1_status_json ~db_path
     = Json.Object [ ("status", Json.String "completed") ]);
  check "v1 duck source file unchanged" (digest db_path = before);
  let db = open_ok db_path in
  let sessions =
    Duck_backend.with_duck "test20" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        Duck_db.session_v2_all state.Duck_backend.duck)
  in
  let cell row i =
    match List.nth_opt row i with
    | Some (Duck_db.Text s) -> Some s
    | _ -> None
  in
  let by_id id =
    List.find_opt (fun row -> cell row 0 = Some id) sessions
  in
  check "v1 duck ses_1 in duck with proj_1"
    (match by_id "ses_1" with
     | Some row -> cell row 1 = Some "proj_1"
     | None -> false);
  check "v1 duck ses_2 reassigned global"
    (match by_id "ses_2" with
     | Some row -> cell row 1 = Some "global"
     | None -> false);
  check "v1 duck ses_3 api session in duck" (by_id "ses_3" <> None);
  check "v1 duck ses_next imported" (by_id "ses_next" <> None);
  let messages =
    Duck_backend.with_duck "test20" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        Duck_db.session_message_all state.Duck_backend.duck)
  in
  let count_for sid =
    List.length
      (List.filter
         (fun (r : Duck_db.session_message_row) ->
           r.sm_session_id = sid)
         messages)
  in
  check "v1 duck ses_1 projected message" (count_for "ses_1" = 1);
  check "v1 duck ses_3 api message restored" (count_for "ses_3" = 1);
  check "v1 duck ses_next message" (count_for "ses_next" = 1);
  check "v1 duck watermark ses_3"
    (Event_sequence.latest_seq db "ses_3" = Some 0);
  (* rerun is a no-op *)
  (match Cli_wire.run_v1_migration ~db_path ~data_dir:dir with
   | Ok V1_migration.Completed -> check "v1 duck rerun completed" true
   | _ -> check "v1 duck rerun completed" false);
  let messages2 =
    Duck_backend.with_duck "test20" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        Duck_db.session_message_all state.Duck_backend.duck)
  in
  check "v1 duck rerun no duplicate messages"
    (List.length messages2 = List.length messages);
  Sqlite_store.close db;
  (* missing sqlite file under duck: completed, nothing created *)
  let dir2 = temp_dir "duck20_v1_missing" in
  let missing = Filename.concat dir2 "opencode.db" in
  (match Cli_wire.run_v1_migration ~db_path:missing ~data_dir:dir2 with
   | Ok V1_migration.Completed ->
       check "v1 duck missing file completed" true
   | _ -> check "v1 duck missing file completed" false);
  check "v1 duck missing file not created"
    (not (Sys.file_exists missing))

(* ---------- 2) FK enforcement on duck ---------- *)

let test_fk_duck () =
  let dir = temp_dir "duck20_fk" in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db = open_ok (Filename.concat dir "opencode.db") in
  let location =
    {
      Sqlite_store.project_id = "proj_fk";
      directory = dir;
      slug = "fk";
      version = "2.5.1";
      workspace_id = None;
      path = None;
    }
  in
  let orphan = Session.create ~title:"orphan" "ses_fk" in
  check "fk put_session orphan project rejected"
    (Result.is_error
       (Sqlite_store.put_session db ~location orphan));
  ignore
    (Sqlite_store.upsert_project db ~id:"proj_fk" ~worktree:dir ());
  check "fk put_session with project ok"
    (Result.is_ok (Sqlite_store.put_session db ~location orphan));
  (* permission / inbox child writes with missing parents drop *)
  Permission_saved.insert_ignore db
    {
      Duck_db.p_id = "perm_1";
      p_project_id = "missing";
      p_action = "allow";
      p_resource = "*";
      p_created = 1L;
      p_updated = 1L;
    };
  check "fk permission missing project dropped"
    (Permission_saved.list db "missing" = []);
  Session_inbox_store.insert_ignore db
    {
      Duck_db.si_id = "inbox_1";
      si_session_id = "missing";
      si_type = "synthetic";
      si_payload = "{}";
      si_delivery = "pending";
      si_wake = false;
      si_enqueued_seq = 1;
      si_created = 1L;
    };
  check "fk inbox missing session dropped"
    (Session_inbox_store.list_all db = []);
  (* env_secret missing project errors, present project ok *)
  let secret project_id =
    {
      Duck_db.es_id = "sec_1";
      es_name = "NAME";
      es_scope = "project";
      es_scope_key = "proj_fk";
      es_project_id = project_id;
      es_value = "synthetic";
      es_created = 1L;
      es_updated = 1L;
    }
  in
  check "fk env_secret missing project rejected"
    (Result.is_error
       (Env_secret_store.set_full db (secret (Some "missing"))));
  check "fk env_secret with project ok"
    (Result.is_ok
       (Env_secret_store.set_full db (secret (Some "proj_fk"))));
  (* session_part missing message rejected *)
  check "fk part missing message rejected"
    (Result.is_error
       (Session_part_store.insert db
          {
            Duck_db.sp_message_id = "missing";
            sp_session_id = "ses_fk";
            sp_ordinal = 0;
            sp_type = "text";
            sp_call_id = None;
            sp_created = 1L;
            sp_updated = 1L;
            sp_data = "{}";
          }));
  (* blob_ref_v2 missing blob rejected *)
  check "fk blob_ref_v2 missing blob rejected"
    (Result.is_error
       (Blob_family_store.blob_ref_v2_put db
          {
            Duck_db.br2_session_id = "ses_fk";
            br2_message_id = "msg_x";
            br2_blob_id = "missing";
            br2_seq = 0L;
          }));
  (* account delete SET NULL *)
  ignore
    (Account_store.account_insert db
       {
         Duck_db.ac_id = "acct_1";
         ac_email = "a@example.invalid";
         ac_url = "https://example.invalid";
         ac_access_token = "synthetic";
         ac_refresh_token = "synthetic";
         ac_token_expiry = None;
         ac_created = 1L;
         ac_updated = 1L;
       });
  Account_state.set db
    { Account_state.active_account_id = Some "acct_1";
      active_org_id = Some "org_1" };
  check "fk account_state set ok"
    (match Account_state.get db with
     | Some s -> s.active_account_id = Some "acct_1"
     | None -> false);
  ignore (Account_store.account_delete db "acct_1");
  check "fk account delete sets active null, org kept"
    (match Account_state.get db with
     | Some s ->
         s.active_account_id = None && s.active_org_id = Some "org_1"
     | None -> false);
  (* blob delete cascades blob_ref; blob_v2 delete cascades
     refs and nulls session_asset.blob_id.  Seed parents and
     children directly, delete through the dispatch points. *)
  Duck_backend.with_duck "test20" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      ignore
        (Duck_db.blob_put duck
           {
             Duck_db.blo_hash = "hash1";
             blo_mime = "text/plain";
             blo_bytes = 3L;
             blo_width = None;
             blo_height = None;
             blo_data = "abc";
             blo_created = 1L;
           });
      ignore
        (Duck_db.blob_ref_put duck
           {
             Duck_db.bref_session_id = "ses_fk";
             bref_message_id = "msg_x";
             bref_hash = "hash1";
             bref_seq = 0L;
           });
      ignore
        (Duck_db.blob_v2_put duck
           {
             Duck_db.bv2_id = "blob2_1";
             bv2_session_id = None;
             bv2_hash = "hash2";
             bv2_mime = "text/plain";
             bv2_bytes = 3L;
             bv2_name = None;
             bv2_width = None;
             bv2_height = None;
             bv2_duration_ms = None;
             bv2_metadata = None;
             bv2_created = 1L;
             bv2_updated = 1L;
           });
      ignore
        (Duck_db.blob_ref_v2_put duck
           {
             Duck_db.br2_session_id = "ses_fk";
             br2_message_id = "msg_x";
             br2_blob_id = "blob2_1";
             br2_seq = 0L;
           });
      ignore
        (Duck_db.session_asset_put duck
           {
             Duck_db.sa_id = "asset_1";
             sa_session_id = "ses_fk";
             sa_message_id = "msg_x";
             sa_seq = 0L;
             sa_position = 0L;
             sa_call_id = None;
             sa_source = "test";
             sa_type = "file";
             sa_mime = "text/plain";
             sa_name = None;
             sa_key = "k";
             sa_blob_id = Some "blob2_1";
             sa_path = None;
             sa_environment_id = None;
             sa_bytes = None;
             sa_width = None;
             sa_height = None;
             sa_duration_ms = None;
             sa_text = None;
             sa_created = 1L;
             sa_updated = 1L;
           });
      Duck_backend.persist "test20" state);
  ignore (Blob_family_store.blob_delete db "hash1");
  check "fk blob delete cascades blob_ref"
    (Blob_family_store.blob_ref_list_session db "ses_fk" = []);
  ignore (Blob_family_store.blob_v2_delete db "blob2_1");
  check "fk blob_v2 delete cascades blob_ref_v2"
    (Blob_family_store.blob_ref_v2_list_session db "ses_fk" = []);
  check "fk blob_v2 delete nulls session_asset.blob_id"
    (match Session_asset_store.get db "asset_1" with
     | Some row -> row.Duck_db.sa_blob_id = None
     | None -> false);
  Sqlite_store.close db

(* ---------- 3) FTS differential corpus ---------- *)

type corpus_doc = {
  sid : string;
  title : string;
  directory : string;
  updated : int64;
  messages : (string * string * string) list;
  (* id, type, data json *)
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
      messages =
        [
          ( "msg_d1",
            "user",
            user_data "short note" );
        ];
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
          ( "msg_e2",
            "assistant",
            assistant_data "the summary of the week" );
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
          ( "msg_g1",
            "user",
            user_data "the migration of the parser" );
        ];
    };
    {
      sid = "ses_h";
      title = "Misc";
      directory = "/work/other";
      updated = 1700000800000L;
      messages =
        [
          ( "msg_h1",
            "user",
            user_data "unrelated content about cooking" );
        ];
    };
  ]

let search_ids db ?directory ?limit query =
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
              | Some (Json.String id) -> Some id
              | _ -> None)
            rows
      | _ -> [])
  | Error message -> failwith message

let test_fts_differential () =
  (* sqlite side *)
  let dir_sql = temp_dir "duck20_fts_sql" in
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
  let dir_duck = temp_dir "duck20_fts_duck" in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db_duck = open_ok (Filename.concat dir_duck "opencode.db") in
  Duck_backend.with_duck "test20" db_duck.Sqlite_store.path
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
      Duck_backend.persist "test20" state);
  let queries =
    [
      ("database", None, None);
      ("migration", None, None);
      ("migrations", None, None);
      ("running", None, None);
      ("relational", None, None);
      ("the", None, None);
      ("database migration", None, None);
      ("parser crashes", None, None);
      ("geology", None, None);
      ("database", Some "/work/app", None);
      ("database", None, Some 2);
      ("cooking", None, None);
    ]
  in
  List.iter
    (fun (query, directory, limit) ->
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let sql_ids = search_ids db_sql ?directory ?limit query in
      Duck_backend.set_backend (Some Duck_backend.Duck);
      let duck_ids = search_ids db_duck ?directory ?limit query in
      if sql_ids <> duck_ids then
        Printf.printf "fts order diff %S: sqlite [%s] duck [%s]\n" query
          (String.concat "," sql_ids)
          (String.concat "," duck_ids);
      check
        (Printf.sprintf "fts same order %S%s" query
           (match directory with
            | Some d -> " dir=" ^ d
            | None -> ""))
        (sql_ids = duck_ids && sql_ids <> []))
    queries;
  Sqlite_store.close db_sql;
  Sqlite_store.close db_duck

let () =
  test_v1_duck ();
  test_fk_duck ();
  test_fts_differential ();
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
