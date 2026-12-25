(* Phase 121: v1_migration caller rewiring to the classified
   twins (real caller cli_wire run_v1_migration at startup /
   v1_status_json).

   Grep of lib/ after phase 120: the classified twins exist,
   but every duck call inside V1_migration still runs on the
   plain swallowing forms.  On a corrupt kv segment read_state
   reads the completed migration state as None, so status
   silently reports Required and a startup run re-executes the
   whole migration over live data: event_delete_all wipes the
   events, write_state blind-inserts a duplicate state row,
   sessions/messages are re-copied.  The session/message
   insert-ignore probes likewise read a corrupt segment as
   "absent" and blind-write over existing rows.  This phase
   rewires every v1_migration duck call to the classified
   twins: result shapes keep their historical form, corrupt
   reads/writes return Error (Sqlite_error classified message)
   plus a stderr classified-failure line, writes refuse with
   zero writes, caller-shape refusals stay silent with the
   historical message verbatim.  Sqlite path unchanged.
   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase121.exe
     _build/default/test/test_duck_phase121.exe *)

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

let die = function Ok v -> v | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let contains data needle = find_sub data needle <> None

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.unsafe_to_string b

let open_store ?schema path =
  match Sqlite_store.open_store ?schema path with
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

let capture_stderr dir f =
  let path = Filename.concat dir "stderr.txt" in
  let fd =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ]
      0o600
  in
  let saved = Unix.dup Unix.stderr in
  Unix.dup2 fd Unix.stderr;
  Unix.close fd;
  let v =
    Fun.protect
      ~finally:(fun () ->
        flush stderr;
        Unix.dup2 saved Unix.stderr;
        Unix.close saved)
      f
  in
  (v, read_file path)

(* legacy v1 sqlite source: one project/session/message/part *)
let seed_legacy db_path =
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let seed = open_store ~schema:false db_path in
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
  VALUES ('proj_1', '/w', 1, 1, '[]');
INSERT INTO session (id, project_id, slug, directory, title, version,
  time_created, time_updated)
  VALUES ('ses_1', 'proj_1', 'slug', '/w', 'Title', '1.0', 100, 500);
INSERT INTO message VALUES ('msg_1', 'ses_1', 100, 100,
  '{"role":"user","time":{"created":100},"agent":"build","model":{"providerID":"p","modelID":"m"}}');
INSERT INTO part VALUES ('prt_1', 'msg_1', 'ses_1', 100, 100,
  '{"type":"text","text":"hello v1"}');
|};
  Sqlite_store.close seed

let corrupt_marker duck_path marker =
  let data = read_file duck_path in
  let corrupt =
    match find_sub data marker with
    | Some pos -> flip data (pos + String.length marker - 1)
    | None -> failwith ("fixture marker not found: " ^ marker)
  in
  write_file duck_path corrupt

let session_cells i =
  List.init 37 (fun j ->
      match j with
      | 0 -> Duck_db.Text (Printf.sprintf "ses%05d" i)
      | 1 -> Duck_db.Text "proj1"
      | 6 -> Duck_db.Text (Printf.sprintf "sesslug%05d" i)
      | 7 -> Duck_db.Text "/w"
      | 9 -> Duck_db.Text (Printf.sprintf "sestitle%05d" i)
      | 10 -> Duck_db.Text "1.0"
      | 17 -> Duck_db.Text "0"
      | 27 -> Duck_db.Int 100L
      | 28 -> Duck_db.Int 500L
      | 36 -> Duck_db.Int 0L
      | _ -> Duck_db.Null)

let () =
  let dir = temp_dir "duck_phase121" in
  let at name = Filename.concat dir name in

  (* ---- clean duck: migration runs, status completed,
     rerun is a no-op ---- *)
  let clean_dir = at "clean" in
  Unix.mkdir clean_dir 0o700;
  let clean_path = Filename.concat clean_dir "opencode.db" in
  seed_legacy clean_path;
  Duck_backend.set_backend (Some Duck_backend.Duck);
  check "clean duck status required before run"
    (let store = open_store ~schema:false clean_path in
     let s = V1_migration.status store in
     Sqlite_store.close store;
     s = Ok V1_migration.Required);
  check "clean duck run completed"
    (Cli_wire.run_v1_migration ~db_path:clean_path
       ~data_dir:clean_dir
     = Ok V1_migration.Completed);
  check "clean duck status completed, rerun no-op"
    (let store = open_store ~schema:false clean_path in
     let s = V1_migration.status store in
     Sqlite_store.close store;
     s = Ok V1_migration.Completed
     && Cli_wire.run_v1_migration ~db_path:clean_path
          ~data_dir:clean_dir
        = Ok V1_migration.Completed);

  (* ---- corrupt kv segment holding the completed state:
     status/run/write_state refuse, zero writes ---- *)
  let kv_dir = at "kv" in
  Unix.mkdir kv_dir 0o700;
  let kv_path = Filename.concat kv_dir "opencode.db" in
  seed_legacy kv_path;
  let kv_duck = kv_path ^ ".duck" in
  (let db = Duck_db.open_db () in
   die (Duck_db.kv_init db);
   die
     (Duck_db.kv_set db ~now_ms:1L V1_migration.migration_state_key
        {|{"phase":"completed"}|});
   for i = 1 to 200 do
     die
       (Duck_db.kv_set db ~now_ms:1L
          (Printf.sprintf "filler%05d" i)
          (Printf.sprintf "kvval%05d" i))
   done;
   die (Duck_db.save db kv_duck));
  corrupt_marker kv_duck "kvval00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let before = read_file kv_duck in
  let got, err =
    capture_stderr dir (fun () ->
        let store = open_store ~schema:false kv_path in
        let s = V1_migration.status store in
        Sqlite_store.close store;
        s)
  in
  check "corrupt kv: status Error, stderr, zero writes"
    (Result.is_error got && contains err "v1_migration"
     && contains err "failed" && read_file kv_duck = before);
  let got, err =
    capture_stderr dir (fun () ->
        let store = open_store ~schema:false kv_path in
        let r =
          V1_migration.write_state store ~now:2
            V1_migration.Completed_state
        in
        Sqlite_store.close store;
        r)
  in
  check "corrupt kv: write_state refused, zero writes"
    (Result.is_error got && contains err "v1_migration"
     && contains err "failed" && read_file kv_duck = before);

  (* ---- corrupt session_v2 segment: exists/insert-ignore
     probes refuse instead of blind overwrite ---- *)
  let ses_dir = at "ses" in
  Unix.mkdir ses_dir 0o700;
  let ses_path = Filename.concat ses_dir "opencode.db" in
  let ses_duck = ses_path ^ ".duck" in
  (let db = Duck_db.open_db () in
   die (Duck_db.project_init db);
   die
     (Duck_db.project_ensure db ~id:"proj1" ~worktree:"/w"
        ~now_ms:1L);
   die (Duck_db.session_v2_init db);
   for i = 1 to 200 do
     die (Duck_db.session_v2_upsert db (session_cells i))
   done;
   die (Duck_db.save db ses_duck));
  corrupt_marker ses_duck "sestitle00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let before = read_file ses_duck in
  let store = open_store ses_path in
  let got, err =
    capture_stderr dir (fun () ->
        V1_migration.duck_session_exists store "ses00001")
  in
  check "corrupt session_v2: exists Error, stderr"
    (Result.is_error got && contains err "v1_migration"
     && contains err "failed");
  let got, err =
    capture_stderr dir (fun () ->
        V1_migration.duck_session_insert_ignore store
          [ ("id", Some "ses00001");
            ("project_id", Some "proj1");
            ("slug", Some "slug");
            ("directory", Some "/w");
            ("title", Some "overwrite");
            ("version", Some "1.0") ])
  in
  check "corrupt session_v2: insert-ignore refused, zero writes"
    (Result.is_error got && contains err "v1_migration"
     && contains err "failed" && read_file ses_duck = before);
  Sqlite_store.close store;

  (* ---- corrupt session_message segment: insert-ignore
     probe refuses instead of blind duplicate insert ---- *)
  let msg_dir = at "msg" in
  Unix.mkdir msg_dir 0o700;
  let msg_path = Filename.concat msg_dir "opencode.db" in
  let msg_duck = msg_path ^ ".duck" in
  (let db = Duck_db.open_db () in
   die (Duck_db.project_init db);
   die
     (Duck_db.project_ensure db ~id:"proj1" ~worktree:"/w"
        ~now_ms:1L);
   die (Duck_db.session_v2_init db);
   die (Duck_db.session_v2_upsert db (session_cells 1));
   die (Duck_db.session_message_init db);
   for i = 1 to 200 do
     die
       (Duck_db.session_message_insert db
          { Duck_db.sm_id = Printf.sprintf "msg%05d" i;
            sm_session_id = "ses00001"; sm_type = "user";
            sm_seq = i; sm_created = 1L; sm_updated = 1L;
            sm_data = Printf.sprintf "\"msgval%05d\"" i })
   done;
   die (Duck_db.save db msg_duck));
  corrupt_marker msg_duck "msgval00042";
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let before = read_file msg_duck in
  let store = open_store msg_path in
  let got, err =
    capture_stderr dir (fun () ->
        V1_migration.duck_message_insert_ignore store
          { Duck_db.sm_id = "msg00001";
            sm_session_id = "ses00001"; sm_type = "user";
            sm_seq = 1; sm_created = 1L; sm_updated = 1L;
            sm_data = "\"overwrite\"" })
  in
  check "corrupt session_message: insert-ignore refused, zero writes"
    (Result.is_error got && contains err "v1_migration"
     && contains err "failed" && read_file msg_duck = before);
  Sqlite_store.close store;

  (* corrupt kv run last: pre-fix it re-migrates forever
     (the cursor state never lands, so the session loop
     never advances) instead of refusing *)
  let before_run = read_file kv_duck in
  let got, err =
    capture_stderr dir (fun () ->
        Cli_wire.run_v1_migration ~db_path:kv_path ~data_dir:kv_dir)
  in
  check "corrupt kv: run refuses re-migration, zero writes"
    (Result.is_error got && contains err "v1_migration"
     && contains err "failed" && read_file kv_duck = before_run);

  (* ---- explicit sqlite: semantics unchanged ---- *)
  let sql_dir = at "sqlite" in
  Unix.mkdir sql_dir 0o700;
  let sql_path = Filename.concat sql_dir "opencode.db" in
  seed_legacy sql_path;
  (* the sqlite path expects the full app schema beside the
     legacy tables, as in a real database file *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  Sqlite_store.close (open_store sql_path);
  (* run_layer left the module runtime state at Error *)
  V1_migration.runtime_state := `Idle;
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let run_result =
    Cli_wire.run_v1_migration ~db_path:sql_path ~data_dir:sql_dir
  in
  check "sqlite run completed, status completed"
    (run_result = Ok V1_migration.Completed
     && (let store = open_store ~schema:false sql_path in
         let s = V1_migration.status store in
         Sqlite_store.close store;
         s = Ok V1_migration.Completed));

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
