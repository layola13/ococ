(* Phase 72: instruction_state FK drop on a fresh session.

   Real run (--db duck --standalone run, new session) printed
   every round: "instruction duck backend: state save dropped:
   FOREIGN KEY constraint failed: instruction_state.session_id
   -> session_v2".  Two candidate causes:
   (a) ordering: the catalog assembly saves instruction state
       before the new session's session_v2 row is persisted
       (run creates the session in the in-memory Session_store
       cache only; persist happens at settle);
   (b) session_v2_exists (phase 42 covering metadata) missing
       a just-inserted row still in the journal/overlay.

   This test proves (a) and refutes (b) with synthetic data:
   - Duck_db level: session_v2_exists sees a just-upserted row
     pre-save (overlay) and after save+load (journal replay);
   - store level, duck and sqlite alike: instruction_values_save
     for a session that exists only in memory drops the state
     row (sqlite foreign_keys=ON rejects it too, silently --
     the exec result is ignored there), and the same save
     lands once the session row is persisted first.

   Synthetic data only, isolated temp dirs; never touches a
   real opencode.db, no model, no network.
     dune build -j 2 test/test_duck_phase72.exe
     _build/default/test/test_duck_phase72.exe *)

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

let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let location dir =
  { Sqlite_store.project_id = "prj72"; directory = dir; slug = "p72";
    version = "2.5.1"; workspace_id = None; path = None }

let values = [ ("core", Json.Object [ ("a", Json.Number "1") ]) ]

let () =
  (* ---- (b) refuted: exists sees overlay + journal rows ---- *)
  let dir = temp_dir "duck72_exists" in
  let path = Filename.concat dir "exists.duck" in
  let db = die (Duck_db.open_file path) in
  die (Duck_db.project_init db);
  die (Duck_db.session_v2_init db);
  die (Duck_db.instruction_state_init db);
  die
    (Duck_db.project_upsert db ~id:"prj72" ~worktree:dir ~vcs:None
       ~name:None ~now_ms:1000L);
  let cells =
    List.mapi
      (fun i col ->
        match col with
        | "id" -> Duck_db.Text "ses72"
        | "project_id" -> Duck_db.Text "prj72"
        | "directory" -> Duck_db.Text dir
        | "slug" -> Duck_db.Text "p72"
        | "version" -> Duck_db.Text "2.5.1"
        | _ -> if i = 36 then Duck_db.Int 0L else Duck_db.Null)
      Duck_db.session_v2_columns
  in
  check "exists: absent before insert"
    (not (Duck_db.session_v2_exists db "ses72"));
  die (Duck_db.session_v2_upsert db cells);
  check "exists: sees just-upserted overlay row pre-save"
    (Duck_db.session_v2_exists db "ses72");
  check "fk_session ok on overlay row"
    (Duck_db.fk_session db "instruction_state" "ses72" = Ok ());
  die (Duck_db.save db path);
  let db2 = die (Duck_db.load path) in
  check "exists: sees journal-replayed row after load"
    (Duck_db.session_v2_exists db2 "ses72");
  check "fk_session ok after load"
    (Duck_db.fk_session db2 "instruction_state" "ses72" = Ok ());

  (* ---- (a) ordering, duck: in-memory-only session ---- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let dir = temp_dir "duck72_duck" in
  let db =
    match Sqlite_store.open_store (Filename.concat dir "opencode.db") with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  ignore
    (Sqlite_store.upsert_project db ~id:"prj72" ~worktree:dir ());
  (* run's resolve_target: Session_store.create, memory only *)
  let cache = Session_store.create_store () in
  let session =
    match
      Session_store.create cache ~id:"ses72fresh"
        ~location:{ Session.directory = dir; workspaceID = None } ()
    with
    | Ok s -> s
    | Error _ -> failwith "session create"
  in
  Sqlite_store.instruction_values_save db session.Session.id values;
  check "duck: state for unpersisted session dropped (repro)"
    (Sqlite_store.instruction_values_load db session.Session.id = []);
  (* persist the session row, then the same save lands *)
  (match Sqlite_store.save_session db ~location:(location dir) session with
   | Ok _ -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  Sqlite_store.instruction_values_save db session.Session.id values;
  check "duck: state lands after session row persisted"
    (Sqlite_store.instruction_values_load db session.Session.id <> []);
  Sqlite_store.close db;

  (* ---- (a) ordering, sqlite: same drop, silently ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let dir = temp_dir "duck72_sqlite" in
  let db =
    match Sqlite_store.open_store (Filename.concat dir "opencode.db") with
    | Ok db -> db
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  ignore
    (Sqlite_store.upsert_project db ~id:"prj72" ~worktree:dir ());
  let cache = Session_store.create_store () in
  let session =
    match
      Session_store.create cache ~id:"ses72fresh"
        ~location:{ Session.directory = dir; workspaceID = None } ()
    with
    | Ok s -> s
    | Error _ -> failwith "session create"
  in
  Sqlite_store.instruction_values_save db session.Session.id values;
  check "sqlite: state for unpersisted session also dropped"
    (Sqlite_store.instruction_values_load db session.Session.id = []);
  (match Sqlite_store.save_session db ~location:(location dir) session with
   | Ok _ -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  Sqlite_store.instruction_values_save db session.Session.id values;
  check "sqlite: state lands after session row persisted"
    (Sqlite_store.instruction_values_load db session.Session.id <> []);
  Sqlite_store.close db;

  (* ---- fix: Store_wiring ensures the parent row first ---- *)
  let exercise_wired label backend =
    Duck_backend.set_backend (Some backend);
    let dir = temp_dir ("duck72_wired_" ^ label) in
    let wired =
      match
        Store_wiring.open_store ~location:(location dir)
          (Filename.concat dir "opencode.db")
      with
      | Ok w -> w
      | Error e -> failwith (Store_wiring.error_to_string e)
    in
    (* run's resolve_target: memory-only session in the cache *)
    let session =
      match
        Session_store.create (Store_wiring.sessions wired)
          ~id:"ses72wired"
          ~location:{ Session.directory = dir; workspaceID = None } ()
      with
      | Ok s -> s
      | Error _ -> failwith "session create"
    in
    check (label ^ " wired: no session row before catalog save")
      (Sqlite_store.exists (Store_wiring.db wired) "session_v2"
         "ses72wired"
       = Ok false);
    (* catalog order: entry delta first, then state save *)
    check (label ^ " wired: entry_put lands for fresh session")
      (Result.is_ok
         (Store_wiring.instruction_entry_put wired session "core"
            (Some (Json.Object [ ("a", Json.Number "1") ]))));
    check (label ^ " wired: values_save lands for fresh session")
      (Result.is_ok
         (Store_wiring.instruction_values_save wired session values)
      && Store_wiring.instruction_values_load wired "ses72wired" <> []);
    check (label ^ " wired: session row persisted by ensure")
      (Sqlite_store.exists (Store_wiring.db wired) "session_v2"
         "ses72wired"
       = Ok true);
    (* second round: exists fast path, updated values land *)
    check (label ^ " wired: second-round save lands")
      (Result.is_ok
         (Store_wiring.instruction_values_save wired session
            [ ("core", Json.Object [ ("a", Json.Number "2") ]) ])
      && Store_wiring.instruction_values_load wired "ses72wired"
         = [ ("core", Json.Object [ ("a", Json.Number "2") ]) ]);
    (* honesty: the raw store save still refuses an orphan --
       no fabricated parent, FK check kept *)
    Sqlite_store.instruction_values_save (Store_wiring.db wired)
      "ses72ghost" values;
    check (label ^ " wired: raw orphan save still dropped")
      (Store_wiring.instruction_values_load wired "ses72ghost" = []);
    Store_wiring.close wired
  in
  exercise_wired "duck" Duck_backend.Duck;
  exercise_wired "sqlite" Duck_backend.Sqlite;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
