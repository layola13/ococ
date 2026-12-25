(* Phase 175: migrations under the duck-only backend.
   The 78-migration registry stays as the record of known
   migrations, but there is no sqlite schema replay left:
   Migrations.apply is a no-op (duck schema is current by
   construction), Store_wiring reports every known
   migration completed and probes a legacy file's journal
   for unknown ids, and a legacy sqlite file is imported
   read-only instead of upgraded in place.  Legacy
   auth.json credential import and media sniffing keep
   their semantics.  (Pre-175 this file replayed every
   migration body against a sqlite3 child; those asserts
   are gone with the backend -- see docs/DUCK-DB.md.) *)

open Ocaml_opencode_lib

let get_ok = function
  | Ok value -> value
  | Error error -> failwith (Sqlite_store.error_to_string error)

let get_store_ok = function
  | Ok value -> value
  | Error error -> failwith (Store_wiring.error_to_string error)

let root =
  Filename.concat (Filename.get_temp_dir_name ())
    (Printf.sprintf "lion-migrations-%d" (Unix.getpid ()))

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "." || Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go dir

let write_file path content =
  mkdir_p (Filename.dirname path);
  let oc = open_out_bin path in
  output_string oc content;
  close_out oc

(* Fixture-only legacy sqlite file seeding via the system
   sqlite3 CLI; the library spawns nothing. *)
let fixture_sql path script =
  let oc =
    Unix.open_process_out ("sqlite3 -batch -bail " ^ Filename.quote path)
  in
  output_string oc script;
  output_string oc "\n";
  match Unix.close_process_out oc with
  | Unix.WEXITED 0 -> ()
  | _ -> failwith "fixture sqlite3 failed"

let () =
  mkdir_p root;
  (* Registry: 78 migrations, migration.gen.ts order, unique ids. *)
  assert (List.length Migrations.all = 78);
  assert (List.length Migrations.ids = 78);
  assert (
    List.hd Migrations.ids = "20260127222353_familiar_lady_ursula");
  assert (
    List.nth Migrations.ids 77 = "20261211112203_session_asset");
  assert (
    List.length (List.sort_uniq String.compare Migrations.ids) = 78);
  assert (Migrations.ids = Store_wiring.known_migrations);
  (* Phase 177: migration bodies deleted; registry is
     ids only. *)
  assert (List.map (fun m -> m.Migrations.id) Migrations.all = Migrations.ids);

  (* apply is a no-op on duck: nothing applied, twice. *)
  let data_dir = Filename.concat root "data-empty" in
  mkdir_p data_dir;
  let path = Filename.concat root "replay.db" in
  let db = get_ok (Sqlite_store.open_store ~schema:false path) in
  assert (get_ok (Migrations.apply ~data_dir db) = []);
  assert (get_ok (Migrations.apply ~data_dir db) = []);
  (* The duck schema carries the current 33 tables. *)
  List.iter
    (fun table -> assert (List.mem table Sqlite_store.full_tables))
    [
      "project";
      "session_v2";
      "session_message";
      "session_part";
      "credential";
      "kv";
      "workspace";
      "event";
      "blob_v2";
      "automation";
      "machine";
      "session_asset";
      "session_inbox";
      "worktree";
    ];
  assert (List.length Sqlite_store.full_tables = 33);
  Sqlite_store.close db;

  (* Old legacy database through Store_wiring: only the
     first migration in its journal, with live rows.
     Opening imports read-only (no in-place upgrade) and
     reports every known migration completed. *)
  let old_path = Filename.concat root "old.db" in
  let first = List.hd Migrations.all in
  (* Old-shape project table, as the first migration
     created it (bodies deleted phase 177; fixture SQL
     inline). *)
  fixture_sql old_path
    "CREATE TABLE `project` (`id` text PRIMARY KEY, `worktree` text NOT NULL, `vcs` text, `name` text, `icon_url` text, `icon_color` text, `time_created` integer NOT NULL, `time_updated` integer NOT NULL, `time_initialized` integer, `sandboxes` text NOT NULL);";
  fixture_sql old_path
    ("CREATE TABLE migration (id TEXT PRIMARY KEY, time_completed \
      INTEGER NOT NULL);\
      INSERT INTO migration VALUES ("
     ^ Sqlite_store.sql_text first.Migrations.id
     ^ ", 1);\
        INSERT INTO project (id, worktree, time_created, time_updated, \
         sandboxes) VALUES ('prj_old', '/tmp/old', 1, 1, '[]');");
  let digest_before = Digest.to_hex (Digest.file old_path) in
  let store = get_store_ok (Store_wiring.open_store ~data_dir old_path) in
  let status = Store_wiring.migration_status store in
  assert (status.Store_wiring.known = 78);
  assert (status.Store_wiring.pending = []);
  assert (List.length status.Store_wiring.completed = 78);
  assert (status.Store_wiring.unknown = []);
  Store_wiring.close store;
  assert (Digest.to_hex (Digest.file old_path) = digest_before);
  let db = get_ok (Sqlite_store.open_store ~schema:false old_path) in
  (* the old-shape project row lands in duck raw; the
     typed getter needs current-shape cells the legacy
     file never had (no in-place upgrade any more) *)
  assert (
    Duck_backend.with_duck "migrations-test" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        match
          Duck_db.select_all state.Duck_backend.duck "project"
        with
        | Ok rows ->
            List.exists
              (function
                | Duck_db.Text "prj_old" :: Duck_db.Text "/tmp/old"
                  :: _ ->
                    true
                | _ -> false)
              rows
        | Error _ -> false));
  Sqlite_store.close db;

  (* Legacy credentials: api/oauth/wellknown import, invalid entries
     skipped, existing integration not overwritten, wellknown
     origins recorded in kv. *)
  let cred_dir = Filename.concat root "data-cred" in
  mkdir_p cred_dir;
  write_file
    (Filename.concat cred_dir "auth.json")
    {|{
  "anthropic": {"type": "api", "key": "sk-ant-test", "metadata": {"a": "b"}},
  "openai": {"type": "oauth", "refresh": "r1", "access": "a1", "expires": 123, "accountId": "acct"},
  "github-copilot": {"type": "oauth", "refresh": "r2", "access": "a2", "expires": 0},
  "https://example.com/": {"type": "wellknown", "key": "k", "token": "tok"},
  "broken": {"type": "api"},
  "also-broken": 42
}|};
  let cred_path = Filename.concat root "cred.db" in
  let store =
    get_store_ok (Store_wiring.open_store ~data_dir:cred_dir cred_path)
  in
  let entries = get_store_ok (Store_wiring.credential_all store) in
  assert (List.length entries = 4);
  let by_integration id =
    List.find
      (fun e -> e.Credential.integration_id = id)
      entries
  in
  (match (by_integration "anthropic").Credential.value with
   | Credential.Key { key = "sk-ant-test"; metadata = Some [ ("a", Json.String "b") ] } ->
       ()
   | _ -> assert false);
  (match (by_integration "openai").Credential.value with
   | Credential.OAuth
       {
         method_id = "chatgpt-browser";
         refresh = "r1";
         expires = 123;
         metadata = Some [ ("accountID", Json.String "acct") ];
         _;
       } ->
       ()
   | _ -> assert false);
  (match (by_integration "github-copilot").Credential.value with
   | Credential.OAuth { method_id = "device"; _ } -> ()
   | _ -> assert false);
  (match (by_integration "https://example.com").Credential.value with
   | Credential.Key { key = "tok"; _ } -> ()
   | _ -> assert false);
  Store_wiring.close store;
  let db = get_ok (Sqlite_store.open_store ~schema:false cred_path) in
  assert (
    Kv.get db "wellknown:sources"
    = Some (Json.Array [ Json.String "https://example.com" ]));
  Sqlite_store.close db;

  (* Blob chain no longer runs as a migration: apply is a
     no-op and the legacy blob file is left untouched. *)
  let blob_dir = Filename.concat root "data-blob" in
  let blob_id = "blob_0123456789abABCDEFGHIJKLMN" in
  assert (Migrations.is_blob_id blob_id);
  assert (not (Migrations.is_blob_id "blob_short"));
  let png = "\x89PNG\r\n\x1a\n" ^ String.make 100 'x' in
  write_file
    (Filename.concat (Filename.concat blob_dir "blobs") blob_id)
    png;
  let blob_path = Filename.concat root "blob.db" in
  let db = get_ok (Sqlite_store.open_store ~schema:false blob_path) in
  assert (get_ok (Migrations.apply ~data_dir:blob_dir db) = []);
  assert (
    Sys.file_exists
      (Filename.concat (Filename.concat blob_dir "blobs") blob_id));
  Sqlite_store.close db;

  (* Media sniffing spot checks (media-type.ts). *)
  assert (Migrations.detect_media_type png = Some "image/png");
  assert (Migrations.detect_media_type "%PDF-1.7" = Some "application/pdf");
  assert (Migrations.detect_media_type "hello" = None);
  assert (
    Migrations.detect_media_type "\x00\x00\x00\x18ftypisom"
    = Some "video/mp4");

  print_endline "test_migrations ok"
