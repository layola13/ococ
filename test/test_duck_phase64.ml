(* Phase 64: real-shape synthetic full-table
   differential.  A stock-shaped database is built by
   the real sqlite3 CLI through Sqlite_store's own
   schema bootstrap (33 tables / 38 indexes /
   session_v2 37 columns) plus the session_search
   Text-layout FTS5 external-content table
   (session_search_document + triggers, the shapes in
   lib/session_search.ml), seeded with synthetic rows
   only.  It then round-trips: native reader import
   to duck, schema-derived write_options
   (Sqlite_file.write_options_of_sqlite_file), native
   writer export, and re-import, with per-table row
   counts and full select_all equality between the
   two duck snapshots.  Phase 65: the external-content
   session_search now rebuilds as a logical duck table
   and its shadows are consumed (derivation mirrors
   the import plan), so the round trip is 35 duck
   tables (33 + document + session_search), not 38;
   expectations below follow that semantics.  The
   exported file is left in
   the temp dir (paths printed) for the Python sqlite3
   cell-for-cell differential recorded in
   docs/DUCK-DB.md phase 64.  A small second fixture
   pins derivation edges the stock schema does not
   contain (WITHOUT ROWID, CHECK, column COLLATE,
   generated columns, MATCH FULL + DEFERRABLE,
   AUTOINCREMENT, expression/partial/DESC indexes,
   MATCH PARTIAL, STRICT, view/trigger).
   Synthetic data only; never touches a real
   opencode.db or real secrets. *)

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

let open_sqlite ?(schema = true) path =
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  match Sqlite_store.open_store ~schema path with
  | Ok db ->
      (* phase 175: schema bootstrap is fixture-side now *)
      if schema then begin
        let oc =
          Unix.open_process_out
            ("sqlite3 -batch -bail " ^ Filename.quote path)
        in
        output_string oc Sqlite_store.schema_sql;
        match Unix.close_process_out oc with
        | Unix.WEXITED 0 -> db
        | _ -> failwith "fixture schema bootstrap failed"
      end
      else db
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

let t = "1735000000000"

let seed_main db =
  let long_text =
    String.concat "" (List.init 80 (fun _ -> "synthetic message body "))
  in
  exec_ok db
    (Printf.sprintf
       "INSERT INTO account VALUES ('acct-1','synthetic@example.invalid','https://example.invalid','synthetic-access','synthetic-refresh',%s+1000,%s,%s+1),('acct-2','second@example.invalid','https://example.invalid','synthetic-access-2','synthetic-refresh-2',NULL,%s,%s+2);\n\
        INSERT INTO account_state VALUES (1,'acct-1','org-1');\n\
        INSERT INTO control_account VALUES ('synthetic@example.invalid','https://example.invalid','synthetic-access','synthetic-refresh',NULL,1,%s,%s);\n\
        INSERT INTO project (id,worktree,vcs,name,icon_color,time_created,time_updated,time_initialized,sandboxes) VALUES ('proj-1','/synthetic/proj','git','Synthetic Project','#123456',%s,%s+5,%s,'[]');\n\
        INSERT INTO project (id,worktree,time_created,time_updated,sandboxes) VALUES ('proj-2','/synthetic/other',%s,%s,'[\"/synthetic/sb\"]');\n\
        INSERT INTO workspace VALUES ('ws-1','synthetic',NULL,%s,%s+9);\n\
        INSERT INTO project_directory VALUES ('proj-1','/synthetic/proj','main',NULL,%s),('proj-1','/synthetic/proj/sub',NULL,'nested',%s+1);\n\
        INSERT INTO worktree VALUES ('proj-1','/synthetic/proj-wt','git',%s);\n\
        INSERT INTO session_v2 (id,project_id,workspace_id,slug,directory,path,title,version,summary_additions,summary_deletions,summary_files,summary_diffs,metadata,cost,tokens_input,tokens_output,tokens_reasoning,tokens_cache_read,tokens_cache_write,agent,model,time_created,time_updated,time_busy,idle_outcome) VALUES ('ses-1','proj-1','ws-1','duck-database','/synthetic/proj','src','Duck database compiler notes','0.1.59',12,3,2,'[]','{\"synthetic\":true}',1.5,100,50,10,5,2,'build','synthetic/model',%s,%s+100,%s+90,'completed');\n\
        INSERT INTO session_v2 (id,project_id,parent_id,slug,directory,title,version,cost,time_created,time_updated,time_suspended) VALUES ('ses-2','proj-1','ses-1','child-session','/synthetic/proj/sub',%s,'0.1.59',0,%s+10,%s+110,%s+105);\n\
        INSERT INTO session_v2 (id,project_id,slug,directory,version,cost,time_created,time_updated,time_archived) VALUES ('ses-3','proj-2','empty-session','/synthetic/other','0.1.59',2.25,%s+20,%s+120,%s+115);\n\
        INSERT INTO artifact (id,project_id,session_id,directory,provider,title,entry,url,visibility,time_created,time_updated) VALUES ('art-1','proj-1','ses-1','/synthetic/proj','synthetic','Report','index.html','https://example.invalid/art','private',%s,%s+3);\n\
        INSERT INTO artifact (id,project_id,directory,provider,title,entry,url,manifest,receipt,time_created,time_updated) VALUES ('art-2','proj-2','/synthetic/other','synthetic','Second','main.js','https://example.invalid/art2','{\"spa\":true}','{\"ok\":true}',%s,%s+4);\n\
        INSERT INTO automation (id,project_id,session_id,directory,name,trigger,tz,action,next_due_at,time_created,time_updated) VALUES ('auto-1','proj-1','ses-1','/synthetic/proj','nightly','cron','Asia/Shanghai','run',%s+86400000,%s,%s);\n\
        INSERT INTO automation (id,project_id,directory,name,trigger,tz,action,status,run_count,failures,last_outcome,time_created,time_updated) VALUES ('auto-2','proj-1','/synthetic/proj','paused-one','manual','UTC','check','paused',7,1,'failed',%s,%s+6);\n\
        INSERT INTO blob_v2 (id,session_id,hash,mime,bytes,name,metadata,time_created,time_updated) VALUES ('bv-1','ses-1','hash-bv-1','text/plain',11,'note.txt','{}',%s,%s);\n\
        INSERT INTO blob_v2 (id,hash,mime,bytes,width,height,time_created,time_updated) VALUES ('bv-2','hash-bv-2','image/png',4,2,2,%s,%s);\n\
        INSERT INTO blob VALUES ('hash-blob-1','application/octet-stream',5,NULL,NULL,x'00ff10807f',%s),('hash-blob-2','text/plain',5,NULL,NULL,x'68656c6c6f',%s);\n\
        INSERT INTO codemode_repl_blob VALUES ('hash-cm-1',4,x'89504e47');\n\
        INSERT INTO codemode_repl_session VALUES ('ses-1',3,x'0001fe',3,'{}',%s+7);\n\
        INSERT INTO codemode_repl_blob_ref VALUES ('ses-1','hash-cm-1');\n\
        INSERT INTO credential (id,integration_id,label,value,active,time_created,time_updated) VALUES ('cred-1','synthetic-int','Synthetic credential','{\"synthetic\":true}',1,%s,%s);\n\
        INSERT INTO env_secret VALUES ('env-1','SYNTHETIC_KEY','project','proj-1','proj-1','synthetic-value',%s,%s),('env-2','GLOBAL_KEY','global','global',NULL,'synthetic-global',%s,%s);\n\
        INSERT INTO event_sequence VALUES ('agg-1',2,'ses-1');\n\
        INSERT INTO event (id,aggregate_id,seq,type,data) VALUES ('ev-1','agg-1',1,'created','{\"n\":1}');\n\
        INSERT INTO event VALUES ('ev-2','agg-1',2,%s,'updated','{\"n\":2}');\n\
        INSERT INTO job VALUES ('notif-1','job-1','ses-1','ses-2','task','Synthetic job','done','ok',NULL,'{}',%s,%s+8);\n\
        INSERT INTO kv VALUES ('session.search','{\"version\":1,\"layout\":\"text\",\"status\":\"done\"}',%s,%s+9),('synthetic.key',%s,%s,%s);\n\
        INSERT INTO machine VALUES ('mach-1','machine-key-1',%s),('mach-2',NULL,%s);\n\
        INSERT INTO permission VALUES ('perm-1','proj-1','edit','/synthetic/proj/*',%s,%s);\n\
        INSERT INTO instruction_blob VALUES ('hash-inst-1','synthetic instruction'),('hash-inst-2',NULL);\n\
        INSERT INTO instruction_entry (session_id,key,value,time_created,time_updated) VALUES ('ses-1','AGENTS.md','synthetic',%s,%s);\n\
        INSERT INTO instruction_entry VALUES ('ses-1','removed.md',NULL,1,%s,%s);\n\
        INSERT INTO instruction_state VALUES ('ses-1',%s,2,'{}','{\"a\":1}');\n\
        INSERT INTO session_message VALUES ('msg-1','ses-1','user',1,%s+1,%s+1,'{\"text\":\"How does the duck database compiler store rows?\"}');\n\
        INSERT INTO session_message VALUES ('msg-2','ses-1','assistant',2,%s+2,%s+3,%s);\n\
        INSERT INTO session_message VALUES ('msg-3','ses-2','user',1,%s+11,%s+11,%s);\n\
        INSERT INTO session_part VALUES ('msg-2','ses-1',0,'text',NULL,%s+2,%s+3,'{\"text\":\"The duck database uses segmented storage and a compiler pipeline.\"}'),('msg-2','ses-1',1,'tool','call-1',%s+2,%s+3,'{\"tool\":\"read\",\"state\":{\"status\":\"completed\"}}');\n\
        INSERT INTO blob_ref_v2 VALUES ('ses-1','msg-2','bv-1',1);\n\
        INSERT INTO blob_ref VALUES ('ses-1','msg-2','hash-blob-1',1);\n\
        INSERT INTO session_asset (id,session_id,message_id,seq,position,source,type,mime,name,key,blob_id,path,bytes,text,time_created,time_updated) VALUES ('asset-1','ses-1','msg-2',1,0,'tool','file','text/plain','note.txt','note','bv-1','/synthetic/note.txt',11,'hello asset',%s,%s);\n\
        INSERT INTO session_inbox (id,session_id,type,payload,delivery,enqueued_seq,time_created) VALUES ('inbox-1','ses-1','prompt','{\"text\":\"later\"}','queue',1,%s+12);\n\
        INSERT INTO space VALUES ('synthetic','live','{\"v\":1}',3),('synthetic','gone',NULL,4);\n"
       t t t t t t t t t t t t t t t t t t t t
       (Sqlite_store.sql_text "Child session 数据库")
       t t t t t t t t t t t t t t t t t t t t t t t t t t t t t t t t t t
       (Sqlite_store.sql_text "值 with unicode ✓") t t t t t t t t t t t t t t
       (Sqlite_store.sql_text
          (Json.to_string
             (Json.Object
                [ ("text", Json.String long_text);
                  ( "time",
                    Json.Object
                      [ ( "completed",
                          Json.Number "1735000000003" ) ] )
                ])))
       t t t t t
       (Sqlite_store.sql_text
          (Json.to_string
             (Json.Object
                [ ("text", Json.String "数据库 duck 查询") ])))
       t t t t);
  exec_ok db
    "CREATE TABLE session_search_document (id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, session_id TEXT NOT NULL, title, summary, user_text, assistant_text);\n\
     CREATE VIRTUAL TABLE session_search USING fts5(title, summary, user_text, assistant_text, content='session_search_document', content_rowid='id', tokenize='porter unicode61 remove_diacritics 2');\n\
     CREATE TRIGGER session_search_document_insert AFTER INSERT ON session_search_document BEGIN INSERT INTO session_search (rowid, title, summary, user_text, assistant_text) VALUES (NEW.id, NEW.title, NEW.summary, NEW.user_text, NEW.assistant_text); END;\n\
     CREATE TRIGGER session_search_document_delete AFTER DELETE ON session_search_document BEGIN INSERT INTO session_search (session_search, rowid, title, summary, user_text, assistant_text) VALUES ('delete', OLD.id, OLD.title, OLD.summary, OLD.user_text, OLD.assistant_text); END;\n\
     INSERT INTO session_search_document (source_id,session_id,title) VALUES ('ses-1','ses-1','Duck database compiler notes');\n\
     INSERT INTO session_search_document (source_id,session_id,user_text) VALUES ('msg-1','ses-1','How does the duck database compiler store rows and answer queries?');\n\
     INSERT INTO session_search_document (source_id,session_id,assistant_text) VALUES ('msg-2','ses-1','The duck database uses segmented storage. The compiler pipeline writes database pages and the database answers queries quickly.');\n\
     INSERT INTO session_search_document (source_id,session_id,title) VALUES ('ses-2','ses-2','Child session database');\n\
     INSERT INTO session_search_document (source_id,session_id,user_text) VALUES ('msg-3','ses-2','A short note about cooking rice and travel plans.');\n\
     INSERT INTO session_search_document (source_id,session_id,summary) VALUES ('msg-9','ses-3','Summary of database migration and compiler testing results for the duck engine.');"

let expected_imported =
  [ ("account_state", 1); ("account", 2);
    ("control_account", 1); ("artifact", 2);
    ("automation", 2); ("blob_v2", 2);
    ("codemode_repl_blob_ref", 1);
    ("codemode_repl_blob", 1);
    ("codemode_repl_session", 1); ("credential", 1);
    ("env_secret", 2); ("event_sequence", 1);
    ("event", 2); ("job", 1); ("kv", 2); ("machine", 2);
    ("permission", 1); ("project_directory", 2);
    ("project", 2); ("blob_ref_v2", 1);
    ("instruction_blob", 2); ("instruction_entry", 2);
    ("instruction_state", 1); ("blob_ref", 1);
    ("blob", 2); ("session_asset", 1);
    ("session_inbox", 1); ("session_message", 3);
    ("session_part", 2); ("session_v2", 3);
    ("space", 2); ("workspace", 1); ("worktree", 1);
    ("session_search_document", 6);
    ("session_search", 6) ]

let differing_cells db1 db2 names =
  List.fold_left
    (fun acc name ->
      match
        (Duck_db.select_all db1 name, Duck_db.select_all db2 name)
      with
      | Ok rows1, Ok rows2 ->
          List.fold_left2
            (fun acc row1 row2 ->
              List.fold_left2
                (fun acc cell1 cell2 ->
                  if cell1 = cell2 then acc
                  else (name, cell1, cell2) :: acc)
                acc row1 row2)
            acc rows1 rows2
      | _ -> (name, Duck_db.Null, Duck_db.Null) :: acc)
    [] names

let () =
  let dir = temp_dir "duck64" in
  let fixture = Filename.concat dir "fixture.db" in
  let exported = Filename.concat dir "exported.db" in
  let db = open_sqlite fixture in
  seed_main db;
  Sqlite_store.close db;
  Printf.printf "FIXTURE %s\nEXPORTED %s\n%!" fixture exported;
  (* import *)
  let duck, report = die (S.import_to_duck fixture) in
  check "main imported 35 tables with exact row counts"
    (report.S.ir_imported = expected_imported);
  check "main nothing skipped (external rebuilt)"
    (report.S.ir_skipped = []);
  check "main session_search shadows consumed"
    (report.S.ir_shadow_tables
     = [ "session_search_data"; "session_search_idx";
         "session_search_docsize";
         "session_search_config" ]);
  (* cost 0.0 is stored by sqlite as an integer serial
     in the REAL column (typeof still reads real), so
     only the two non-integral costs land as float
     cells; the exported file writes a real serial and
     re-imports three float cells -- pinned below *)
  check "main float cells = 2 (integral REAL is int serial)"
    (report.S.ir_float_cells = 2);
  let sessions = die (Duck_db.select_all duck "session_v2") in
  check "session_v2 rows have 37 cells"
    (List.length sessions = 3
     && List.for_all (fun row -> List.length row = 37) sessions);
  check "cost cells land as %.17g text"
    (List.map (fun row -> List.nth row 17) sessions
     = [ Duck_db.Text "1.5"; Duck_db.Int 0L;
         Duck_db.Text "2.25" ]);
  let blobs = die (Duck_db.select_all duck "blob") in
  check "blob bytes preserved incl. valid-utf8 blob"
    (List.map (fun row -> List.nth row 5) blobs
     = [ Duck_db.Text "\x00\xff\x10\x80\x7f";
         Duck_db.Text "hello" ]);
  (* derivation *)
  let options, sor = die (S.write_options_of_sqlite_file fixture) in
  Printf.printf
    "sor tables=%d indexes=%d unique=%d partial=%d fk=%d checks=%d converted=%s skipped=%s\n%!"
    sor.S.sor_tables sor.S.sor_indexes sor.S.sor_unique_indexes
    sor.S.sor_partial_indexes sor.S.sor_foreign_keys
    sor.S.sor_checks
    (String.concat "," sor.S.sor_converted_uniques)
    (String.concat ","
       (List.map (fun (o, r) -> o ^ ":" ^ r) sor.S.sor_skipped));
  check "derivation tables=34 (33 + document)"
    (sor.S.sor_tables = 34);
  check "derivation indexes=39 (38 + converted unique)"
    (sor.S.sor_indexes = 39);
  check "derivation unique=7 partial=5"
    (sor.S.sor_unique_indexes = 7
     && sor.S.sor_partial_indexes = 5);
  check "derivation fk=21 checks=0"
    (sor.S.sor_foreign_keys = 21 && sor.S.sor_checks = 0);
  check "derivation converted unique named"
    (sor.S.sor_converted_uniques
     = [ "session_search_document(source_id)" ]);
  check "derivation skipped = shadows + triggers (fts5 derived)"
    (sor.S.sor_fts5_tables = 1
     && List.map fst sor.S.sor_skipped
     = [ "session_search_data";
         "session_search_idx"; "session_search_docsize";
         "session_search_config";
         "session_search_document_insert";
         "session_search_document_delete" ]);
  let constraints_of name =
    List.assoc name options.S.wo_constraints
  in
  check "session_v2 pk + cascade fk derived"
    (let tc = constraints_of "session_v2" in
     tc.S.wtc_primary_key = [ "id" ]
     && List.length tc.S.wtc_foreign_keys = 1
     && (List.hd tc.S.wtc_foreign_keys).S.wfk_on_delete
        = S.Wfk_cascade);
  check "automation defaults derived"
    (let tc = constraints_of "automation" in
     List.assoc "status" tc.S.wtc_defaults
     = S.Wd_text "active"
     && List.assoc "run_count" tc.S.wtc_defaults
        = S.Wd_int 0L);
  check "instruction_entry DEFAULT false derived"
    (List.assoc "removed"
       (constraints_of "instruction_entry").S.wtc_defaults
     = S.Wd_false);
  check "space composite pk derived"
    ((constraints_of "space").S.wtc_primary_key
     = [ "space"; "key" ]);
  check "account_state integer pk type derived"
    (List.assoc "id"
       (List.assoc "account_state" options.S.wo_column_types)
     = "integer"
     && (constraints_of "account_state").S.wtc_primary_key
        = [ "id" ]);
  check "fts shadows derive nothing (consumed)"
    (not
       (List.mem_assoc "session_search_idx"
          options.S.wo_without_rowid)
     && not
          (List.mem_assoc "session_search_config"
             options.S.wo_without_rowid)
     && not
          (List.mem_assoc "session_search_data"
             options.S.wo_column_types)
     && not
          (List.mem_assoc "session_search"
             options.S.wo_constraints));
  check "partial index predicate derived"
    (let ix =
       List.find
         (fun ix -> ix.S.wi_name = "automation_active_idx")
         options.S.wo_indexes
     in
     ix.S.wi_where
     = Some
         (S.Wc_compare
            (S.Wc_eq, S.Wc_column "status", S.Wc_text "active")));
  (* export + re-import *)
  let wr =
    die (S.write_sqlite_file_with_options duck options exported)
  in
  Printf.printf
    "wr tables=%d rows=%d pages=%d blob=%d indexes=%d affinity=%d wor=%d constraints=%d partial=%d\n%!"
    wr.S.wr_tables wr.S.wr_rows wr.S.wr_pages wr.S.wr_blob_cells
    wr.S.wr_indexes wr.S.wr_affinity_conversions
    wr.S.wr_without_rowid wr.S.wr_constraints
    wr.S.wr_partial_indexes;
  check "export tables=39 (35+4 shadows) indexes=39 partial=5 wor=0 fts5=1"
    (wr.S.wr_tables = 39 && wr.S.wr_indexes = 39
     && wr.S.wr_fts5_tables = 1
     && wr.S.wr_partial_indexes = 5
     && wr.S.wr_without_rowid = 0
     && wr.S.wr_rows = 64);
  check "export constraints=231 (34 pk + 161 nn + 15 dflt + 21 fk)"
    (wr.S.wr_constraints = 231);
  check "export affinity conversions = 3 float cells back to real"
    (wr.S.wr_affinity_conversions = 3);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "re-import 35 tables, nothing skipped, float=3"
    (List.length report2.S.ir_imported = 35
     && report2.S.ir_skipped = []
     && report2.S.ir_float_cells = 3);
  check "integral REAL cell becomes %.17g text on re-import"
    (List.nth (List.nth (die (Duck_db.select_all duck2 "session_v2")) 1) 17
     = Duck_db.Text "0");
  check "re-import row counts equal"
    (List.sort compare report2.S.ir_imported
     = List.sort compare expected_imported);
  check "duck snapshots equal except integral-REAL cell"
    (differing_cells duck duck2
       (List.map fst expected_imported)
     = [ ("session_v2", Duck_db.Int 0L, Duck_db.Text "0") ]);
  (* derivation fixed point on the exported file *)
  let _options2, sor2 =
    die (S.write_options_of_sqlite_file exported)
  in
  check "exported schema derives clean (fts5 + shadows consumed)"
    (sor2.S.sor_tables = 34 && sor2.S.sor_indexes = 39
     && sor2.S.sor_fts5_tables = 1
     && sor2.S.sor_foreign_keys = 21
     && sor2.S.sor_converted_uniques = []
     && List.map fst sor2.S.sor_skipped
        = [ "session_search_data"; "session_search_idx";
            "session_search_docsize";
            "session_search_config" ]);
  (* ---- small fixture: derivation edges ---- *)
  let small = Filename.concat dir "small.db" in
  let small_exported = Filename.concat dir "small_exported.db" in
  let db = open_sqlite ~schema:false small in
  exec_ok db
    "CREATE TABLE parent (id text PRIMARY KEY, code text NOT NULL UNIQUE, val integer CHECK (val >= 0), name text COLLATE nocase, created text DEFAULT CURRENT_TIMESTAMP, gen integer GENERATED ALWAYS AS (val + 1) STORED, virt integer GENERATED ALWAYS AS (val + 2) VIRTUAL);\n\
     CREATE TABLE child (id integer PRIMARY KEY AUTOINCREMENT, parent_id text REFERENCES parent(id) ON DELETE CASCADE, code text, amount real DEFAULT -1.5, flag integer DEFAULT true, data blob DEFAULT x'00ff', note text DEFAULT 'it''s', CHECK (amount > -10 OR amount IS NULL), FOREIGN KEY (code) REFERENCES parent(code) MATCH FULL DEFERRABLE INITIALLY DEFERRED);\n\
     CREATE TABLE wor (a text, b integer, v text, PRIMARY KEY (a DESC, b), FOREIGN KEY (a) REFERENCES parent(id)) WITHOUT ROWID;\n\
     CREATE TABLE badmatch (x text REFERENCES parent(id) MATCH PARTIAL, y text);\n\
     CREATE TABLE st (id integer PRIMARY KEY, v text) STRICT;\n\
     CREATE INDEX child_amount_idx ON child (amount DESC) WHERE amount IS NOT NULL;\n\
     CREATE UNIQUE INDEX parent_lower_idx ON parent (lower(name));\n\
     CREATE INDEX parent_val_idx ON parent (val) WHERE val > 10 AND name IS NOT NULL;\n\
     CREATE INDEX badfn_idx ON parent (printf('%d', val));\n\
     CREATE VIEW v1 AS SELECT id FROM parent;\n\
     CREATE TRIGGER trg AFTER INSERT ON parent BEGIN SELECT 1; END;\n\
     INSERT INTO parent (id, code, val, name) VALUES ('p1','c1',5,'Alpha'),('p2','c2',20,'beta');\n\
     INSERT INTO child (parent_id, code) VALUES ('p1','c1');\n\
     INSERT INTO child (parent_id, code, amount, note) VALUES ('p2',NULL,2.5,'hi');\n\
     INSERT INTO wor VALUES ('p1',1,'one'),('p2',2,'two');\n\
     INSERT INTO badmatch VALUES ('p1',NULL);\n\
     INSERT INTO st VALUES (1,'strict-row');";
  Sqlite_store.close db;
  Printf.printf "SMALL %s\nSMALL_EXPORTED %s\n%!" small
    small_exported;
  let sduck, sreport = die (S.import_to_duck small) in
  check "small import 5 tables + sqlite_sequence skipped"
    (List.length sreport.S.ir_imported = 5
     && List.map fst sreport.S.ir_skipped
        = [ "sqlite_sequence" ]
     && sreport.S.ir_float_cells = 2);
  let soptions, ssor =
    die (S.write_options_of_sqlite_file small)
  in
  Printf.printf
    "small sor tables=%d indexes=%d unique=%d partial=%d fk=%d checks=%d converted=%s skipped=%s\n%!"
    ssor.S.sor_tables ssor.S.sor_indexes
    ssor.S.sor_unique_indexes ssor.S.sor_partial_indexes
    ssor.S.sor_foreign_keys ssor.S.sor_checks
    (String.concat "," ssor.S.sor_converted_uniques)
    (String.concat ","
       (List.map (fun (o, r) -> o ^ ":" ^ r) ssor.S.sor_skipped));
  check "small derivation counts"
    (ssor.S.sor_tables = 5 && ssor.S.sor_indexes = 4
     && ssor.S.sor_unique_indexes = 2
     && ssor.S.sor_partial_indexes = 2
     && ssor.S.sor_foreign_keys = 3
     && ssor.S.sor_checks = 2
     && ssor.S.sor_converted_uniques = [ "parent(code)" ]);
  let skipped_objects = List.map fst ssor.S.sor_skipped in
  check "small derivation skips named"
    (List.for_all
       (fun name -> List.mem name skipped_objects)
       [ "parent.name"; "parent.gen"; "parent.virt";
         "badmatch"; "badfn_idx"; "v1"; "trg"; "st";
         "sqlite_sequence" ]);
  check "small MATCH FULL + DEFERRABLE derived"
    (let tc = List.assoc "child" soptions.S.wo_constraints in
     List.exists
       (fun fk ->
         fk.S.wfk_match = S.Wfk_match_full
         && fk.S.wfk_deferrable
            = S.Wfk_deferrable_initially_deferred)
       tc.S.wtc_foreign_keys
     && tc.S.wtc_autoincrement);
  check "small WOR desc key order derived"
    (List.assoc "wor" soptions.S.wo_without_rowid
     = [ "a"; "b" ]
     && (List.assoc "wor" soptions.S.wo_without_rowid_order)
          = [ { S.wko_desc = true;
                S.wko_collate = S.Wcol_binary };
              S.asc_binary_key_order ]);
  let swr =
    die
      (S.write_sqlite_file_with_options sduck soptions
         small_exported)
  in
  check "small export wor=1 match_full=1 deferrable=1 expr_idx=1"
    (swr.S.wr_without_rowid = 1
     && swr.S.wr_match_full_fks = 1
     && swr.S.wr_deferrable_fks = 1
     && swr.S.wr_expression_indexes = 1);
  let sduck2, sreport2 = die (S.import_to_duck small_exported) in
  check "small re-import snapshots equal"
    (List.length sreport2.S.ir_imported = 5
     && differing_cells sduck sduck2
          [ "parent"; "child"; "wor"; "badmatch"; "st" ]
        = []);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
