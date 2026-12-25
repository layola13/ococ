(* Phase 26: duck is the default backend; sqlite is the
   explicit legacy path and legacy source reader.

   Against the real library:
     dune build -j 2 test/test_duck_phase26.exe
     _build/default/test/test_duck_phase26.exe
   Synthetic data only, isolated temp dirs; never touches a
   real opencode.db or real secrets.

   Covers: backend selection matrix (default / env / explicit
   override precedence), fresh default open creates no sqlite
   file and persists through the duck file, explicit
   [--db sqlite] and OPENCODE_KV_BACKEND=sqlite still create
   and use the sqlite file, first default open beside stock
   sqlite imports one-way read-only (digest unchanged, duck
   writes never touch sqlite, restart does not re-import),
   and the v1 / opencode-next.db legacy sources are read
   read-only under the default with targets in duck and no
   [.duck] file left beside opencode-next.db. *)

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
  (* Phase 175: fixture-only legacy-file seeding via the
     system sqlite3 CLI; the library spawns nothing. *)
  let oc =
    Unix.open_process_out
      ("sqlite3 -batch -bail "
       ^ Filename.quote db.Sqlite_store.path)
  in
  output_string oc sql;
  output_string oc "\n";
  match Unix.close_process_out oc with
  | Unix.WEXITED 0 -> ()
  | _ -> failwith "fixture sqlite3 failed"

let digest path = Digest.to_hex (Digest.file path)

let () =
  (* ---------- backend selection matrix ---------- *)
  Unix.putenv "OPENCODE_KV_BACKEND" "";
  Duck_backend.note_explicit_duck false;
  check "default (no flag, no env) is duck"
    (Duck_backend.env_error () = None);
  Unix.putenv "OPENCODE_KV_BACKEND" "sqlite";
check "env sqlite refused (phase 175)"
    (Duck_backend.env_error () <> None);
  Unix.putenv "OPENCODE_KV_BACKEND" "duck";
  check "env duck is duck" (Duck_backend.env_error () = None);
  Duck_backend.note_explicit_duck true;
  check "explicit duck override accepted (phase 176: no Sqlite switch)"
    (Duck_backend.env_error () = None);
  Unix.putenv "OPENCODE_KV_BACKEND" "sqlite";
  Duck_backend.note_explicit_duck true;
  check "explicit duck beats env sqlite"
    (Duck_backend.env_error () = None);
  check "extract absent flag is not explicit (phase 199)"
    (Duck_backend.extract_db_arg [ "session"; "list" ]
     = Ok ([ "session"; "list" ], false));
  check "extract --db sqlite refused (phase 175)"
    (match
       Duck_backend.extract_db_arg [ "--db"; "sqlite"; "session" ]
     with
     | Error _ -> true
     | Ok _ -> false);
  (* Cli.run records the extracted flag verbatim; absent means
     note_explicit_duck false, which must resolve to duck. *)
  Unix.putenv "OPENCODE_KV_BACKEND" "";
  (match Duck_backend.extract_db_arg [ "session"; "list" ] with
   | Ok (_, explicit) -> Duck_backend.note_explicit_duck explicit
   | Error _ -> ());
  check "absent flag applied as Cli.run does is duck"
    (Duck_backend.env_error () = None);

  (* ---------- fresh default: duck only, no sqlite file ---------- *)
  let dir = temp_dir "duck26_fresh" in
  let db_path = Filename.concat dir "opencode.db" in
  let db = open_ok db_path in
  check "default fresh: sqlite file not created"
    (not (Sys.file_exists db_path));
  Kv.set db "phase26:key" (Json.String "default-duck");
  check "default fresh: duck file created"
    (Sys.file_exists (db_path ^ ".duck"));
  check "default fresh: kv readable"
    (Kv.get db "phase26:key" = Some (Json.String "default-duck"));
  Sqlite_store.close db;
  let db = open_ok db_path in
  check "default restart: kv read back from duck"
    (Kv.get db "phase26:key" = Some (Json.String "default-duck"));
  check "default restart: sqlite file still absent"
    (not (Sys.file_exists db_path));
  Sqlite_store.close db;

  (* ---------- sqlite switch is duck now (phase 175) ---------- *)
  Duck_backend.note_explicit_duck true;
  let dir = temp_dir "duck26_sqlite" in
  let db_path = Filename.concat dir "opencode.db" in
  let db = open_ok db_path in
  Kv.set db "phase26:key" (Json.String "explicit-sqlite");
  check "sqlite switch: no sqlite file created"
    (not (Sys.file_exists db_path));
  check "sqlite switch: duck file created"
    (Sys.file_exists (db_path ^ ".duck"));
  check "sqlite switch: kv readable"
    (Kv.get db "phase26:key" = Some (Json.String "explicit-sqlite"));
  Sqlite_store.close db;
  let db = open_ok db_path in
  check "sqlite switch restart: kv read back"
    (Kv.get db "phase26:key" = Some (Json.String "explicit-sqlite"));
  Sqlite_store.close db;
  (* env form is refused at open *)
  Unix.putenv "OPENCODE_KV_BACKEND" "sqlite";
  Duck_backend.note_explicit_duck false;
  let dir = temp_dir "duck26_envsqlite" in
  let db_path = Filename.concat dir "opencode.db" in
  check "env sqlite: open refused with removed guidance"
    (match Sqlite_store.open_store db_path with
     | Error e ->
         let msg = Sqlite_store.error_to_string e in
         String.length msg > 0
         && not (Sys.file_exists db_path)
     | Ok db ->
         Sqlite_store.close db;
         false);
  Unix.putenv "OPENCODE_KV_BACKEND" "";

  (* ---------- stock import on first default open ---------- *)
  Duck_backend.note_explicit_duck true;
  let dir = temp_dir "duck26_import" in
  let db_path = Filename.concat dir "opencode.db" in
  (* phase 175: seed the stock file with the fixture CLI
     (schema_sql + typed rows, like a legacy install) *)
  let seed_path = Filename.concat dir "seed.db" in
  let fixture = open_ok seed_path in
  let stock = { fixture with Sqlite_store.path = db_path } in
  exec_ok stock Sqlite_store.schema_sql;
  exec_ok stock
    (Printf.sprintf
       "INSERT INTO kv VALUES ('import:key', '\"stock\"', 1, 1);\
        INSERT INTO project (id, worktree, sandboxes, \
         time_created, time_updated) VALUES ('prj26', %s, '[]', 1, 1);\
        INSERT INTO session_v2 (id, project_id, slug, directory, \
         version, time_created, time_updated) VALUES \
         ('ses26', 'prj26', 'p26', %s, '2.5.1', 1, 1);\
        INSERT INTO session_message VALUES ('msg_2ac98ae2c001dMDJhtlH9K4mzo', 'ses26', \
         'user', 0, 1, 1, \
         '{\"time\":{\"created\":1},\"text\":\"stock hello\"}');"
       (Sqlite_store.sql_text dir) (Sqlite_store.sql_text dir));
  let before = digest db_path in
  Duck_backend.note_explicit_duck false;
  let db = open_ok db_path in
  check "default first open: duck file created by import"
    (Sys.file_exists (db_path ^ ".duck"));
  check "default first open: sqlite digest unchanged"
    (digest db_path = before);
  check "default first open: imported kv readable"
    (Kv.get db "import:key" = Some (Json.String "stock"));
  check "default first open: imported session readable"
    (match Sqlite_store.list_sessions db ~limit:10 () with
     | Ok sessions ->
         List.exists (fun s -> Session.id s = "ses26") sessions
     | _ -> false);
  check "default first open: imported message readable"
    (match Sqlite_store.messages db "ses26" ~order:Session_store.Asc () with
     | Ok [ _ ] -> true
     | _ -> false);
  Kv.set db "import:after" (Json.String "duck-only");
  Sqlite_store.close db;
  check "duck writes left sqlite digest unchanged" (digest db_path = before);
  let db = open_ok db_path in
  check "default restart: imported and duck rows both readable"
    (Kv.get db "import:key" = Some (Json.String "stock")
    && Kv.get db "import:after" = Some (Json.String "duck-only"));
  Sqlite_store.close db;
  check "sqlite digest unchanged after restart" (digest db_path = before);

  (* ---------- v1 / next legacy sources under default ---------- *)
  Duck_backend.note_explicit_duck true;
  let dir = temp_dir "duck26_v1" in
  let db_path = Filename.concat dir "opencode.db" in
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
INSERT INTO project (id, worktree, time_created, time_updated, sandboxes)
  VALUES ('proj_26', '/w', 1, 1, '[]');
INSERT INTO session (id, project_id, slug, directory, title, version,
  time_created, time_updated)
  VALUES ('ses_v1', 'proj_26', 'slug', '/w', 'Legacy', '1.0', 100, 500);
INSERT INTO message VALUES ('msg_v1', 'ses_v1', 100, 100,
  '{"role":"user","time":{"created":100},"agent":"build","model":{"providerID":"p","modelID":"m"}}');
INSERT INTO part VALUES ('prt_v1', 'msg_v1', 'ses_v1', 100, 100,
  '{"type":"text","text":"hello v1"}');
|};
  Sqlite_store.close seed;
  let next_path = Filename.concat dir "opencode-next.db" in
  let next =
    match Sqlite_store.open_store ~schema:false next_path with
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
  VALUES ('proj_next26', '/n', 1, 1, '[]');
INSERT INTO session (id, project_id, slug, directory, title, version,
  time_created, time_updated)
  VALUES ('ses_next26', 'proj_next26', 'slugn', '/n', 'Next', '2.0', 100, 800);
INSERT INTO session_message VALUES
  ('nmsg_26', 'ses_next26', 'user', 0, 100, 100, '{"text":"next hello"}');
|};
  Sqlite_store.close next;
  ignore
    (Sys.command
       (Printf.sprintf
          "sqlite3 %s 'PRAGMA wal_checkpoint(TRUNCATE);'; \
           sqlite3 %s 'PRAGMA wal_checkpoint(TRUNCATE);'"
          (Filename.quote db_path) (Filename.quote next_path)));
  let before = digest db_path in
  let next_before = digest next_path in
  Duck_backend.note_explicit_duck false;
  check "v1 under default completes"
    (Cli_wire.run_v1_migration ~db_path ~data_dir:dir
     = Ok V1_migration.Completed);
  check "v1 source digest unchanged" (digest db_path = before);
  check "next source digest unchanged" (digest next_path = next_before);
  check "no duck file beside opencode-next.db"
    (not (Sys.file_exists (next_path ^ ".duck")));
  let db = open_ok db_path in
  check "v1 session landed in duck"
    (match Sqlite_store.list_sessions db ~limit:10 () with
     | Ok sessions ->
         List.exists (fun s -> Session.id s = "ses_v1") sessions
         && List.exists (fun s -> Session.id s = "ses_next26") sessions
     | _ -> false);
  Sqlite_store.close db;
  check "legacy sources still unchanged after duck open"
    (digest db_path = before && digest next_path = next_before);

  Printf.printf "%d ok, %d fail\n" (!total - !failures) !failures;
  if !failures > 0 then exit 1
