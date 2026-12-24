(* Phase 73: fork seed FK drop (phase 72 residual) + identity
   row equivalence between the duck and sqlite backends.

   Fork: Session_deep.fork creates the child in memory only;
   persist_fork/persist_location are update-only and
   instruction_fork_seed ran before any child session_v2 row
   existed, so the seed (entries copy + instruction_state
   epoch/initial) was FK-dropped on both backends (duck prints
   "fork copy dropped", sqlite silently).  The fix ensures the
   child row first, mirroring Store_wiring.ensure_session_row
   (phase 72): no FK removed, no orphan rows fabricated.

   Identity: kv / account_state / machine / credential rows
   must hold identical content (cell type and value) on both
   backends, empty shape and populated shape.  The same
   synthetic rows are written through each backend's public
   write path and dumped raw (sqlite typeof()+value, duck
   cells); timestamp cells are normalised to a shape marker
   (the two runs cannot share a clock reading), everything
   else must match byte for byte.  Credential/account values
   are synthetic fakes, never real secrets.  Machine has no
   registry-free public write API, so its writes mirror
   Machine_link.persist_machine_row/persist_key dispatch
   exactly (duck Duck_db.machine_*, sqlite INSERT/UPDATE).

     dune build -j 2 test/test_duck_phase73.exe
     _build/default/test/test_duck_phase73.exe *)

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

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let location dir =
  { Sqlite_store.project_id = "prj73"; directory = dir; slug = "p73";
    version = "2.5.1"; workspace_id = None; path = None }

let open_db dir =
  match Sqlite_store.open_store (Filename.concat dir "opencode.db") with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

(* ---- fork seed ---- *)

let exercise_fork label backend =
  Duck_backend.set_backend (Some backend);
  let dir = temp_dir ("duck73_fork_" ^ label) in
  let db = open_db dir in
  ignore (Sqlite_store.upsert_project db ~id:"prj73" ~worktree:dir ());
  let cache = Session_store.create_store () in
  let parent =
    match
      Session_store.create cache ~id:"ses73parent" ~projectID:"prj73"
        ~location:{ Session.directory = dir; workspaceID = None } ()
    with
    | Ok s -> s
    | Error _ -> failwith "parent create"
  in
  ignore
    (Session.add_message parent (Message.user ~id:"msg73a" "hello"));
  ignore
    (Session.add_message parent (Message.user ~id:"msg73b" "world"));
  (match Sqlite_store.save_session db ~location:(location dir) parent with
   | Ok _ -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  let values = [ ("core", Json.Object [ ("a", Json.Number "1") ]) ] in
  ignore
    (Sqlite_store.instruction_entry_put db "ses73parent" "core"
       (Some (Json.Object [ ("a", Json.Number "1") ])));
  Sqlite_store.instruction_values_save db "ses73parent" values;
  let parent_entries =
    match Sqlite_store.instruction_entries db "ses73parent" with
    | Ok entries -> entries
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  let parent_epoch = Sqlite_store.instruction_epoch_start db "ses73parent" in
  check (label ^ " fork: parent seed material present")
    (parent_entries <> [] && parent_epoch <> None
    && Sqlite_store.instruction_values_load db "ses73parent" = values);
  let deep = Session_deep.make_state () in
  Session_deep.attach_db deep db;
  let child =
    match
      Session_deep.fork deep cache ~session_id:"ses73parent" ~before:None
        ~default_location:
          { Session_deep.directory = dir; workspace_id = None;
            project_id = "prj73"; subpath = None }
    with
    | Ok child -> child
    | Error _ -> failwith "fork failed"
  in
  let child_id = Session.id child in
  check (label ^ " fork: child session row persisted")
    (Sqlite_store.exists db "session_v2" child_id = Ok true);
  check (label ^ " fork: instruction entries seeded")
    (Sqlite_store.instruction_entries db child_id = Ok parent_entries);
  check (label ^ " fork: instruction state seeded (values)")
    (Sqlite_store.instruction_values_load db child_id = values);
  check (label ^ " fork: instruction epoch preserved")
    (Sqlite_store.instruction_epoch_start db child_id = parent_epoch);
  check (label ^ " fork: fork columns persisted")
    (List.exists
       (function
         | [ Some id; _; _; _; _; Some parent_id; Some _; _ ] ->
             id = child_id && parent_id = "ses73parent"
         | _ -> false)
       (Sqlite_store.session_v2_location_rows db));
  check (label ^ " fork: copied messages persisted")
    (match
       Sqlite_store.messages db child_id ~order:Session_store.Asc ()
     with
     | Ok msgs -> List.length msgs = 2
     | Error _ -> false);
  Sqlite_store.close db

(* ---- identity raw dumps ---- *)

let ts_columns = [ "time_created"; "time_updated" ]

let norm_cell col kind value =
  if List.mem col ts_columns then
    (* shape only: integer epoch-ms, value differs per run *)
    if kind = "integer" then "integer:TS" else kind ^ ":" ^ value
  else kind ^ ":" ^ value

let sqlite_dump db table cols =
  let exprs =
    List.concat_map
      (fun c -> [ "typeof(`" ^ c ^ "`)"; "`" ^ c ^ "`" ])
      cols
  in
  match Sqlite_store.query db exprs ("FROM `" ^ table ^ "`") with
  | Error e -> failwith (Sqlite_store.error_to_string e)
  | Ok rows ->
      rows
      |> List.map (fun cells ->
             let rec go cols cells acc =
               match (cols, cells) with
               | [], [] -> List.rev acc
               | col :: cols, kind :: value :: rest ->
                   go cols rest
                     (norm_cell col
                        (Option.value kind ~default:"null")
                        (Option.value value ~default:"<null>")
                      :: acc)
               | _ -> failwith "dump shape"
             in
             String.concat "|" (go cols cells []))
      |> List.sort String.compare

let duck_dump db_path table cols =
  if not (Sys.file_exists (db_path ^ ".duck")) then []
  else
  let duck =
    match Duck_db.load (db_path ^ ".duck") with
    | Ok duck -> duck
    | Error e -> failwith e
  in
  match Duck_db.select_all duck table with
  | Error _ -> [] (* table not created yet: empty shape *)
  | Ok rows ->
      rows
      |> List.map (fun cells ->
             List.map2
               (fun col cell ->
                 match cell with
                 | Duck_db.Null -> norm_cell col "null" "<null>"
                 | Duck_db.Int n ->
                     norm_cell col "integer" (Int64.to_string n)
                 | Duck_db.Text s -> norm_cell col "text" s)
               cols cells
             |> String.concat "|")
      |> List.sort String.compare

let identity_tables =
  [ ("kv", [ "key"; "value"; "time_created"; "time_updated" ]);
    ("account_state", [ "id"; "active_account_id"; "active_org_id" ]);
    ("machine", [ "id"; "key"; "time_created" ]);
    ( "credential",
      [ "id"; "integration_id"; "label"; "value"; "connector_id";
        "method_id"; "active"; "time_created"; "time_updated" ] ) ]

let dump_all backend db db_path =
  List.map
    (fun (table, cols) ->
      ( table,
        match backend with
        | Duck_backend.Duck -> duck_dump db_path table cols
        | Duck_backend.Sqlite -> sqlite_dump db table cols ))
    identity_tables

let exercise_identity label backend =
  Duck_backend.set_backend (Some backend);
  let dir = temp_dir ("duck73_id_" ^ label) in
  let db_path = Filename.concat dir "opencode.db" in
  let db = open_db dir in
  (* empty shape *)
  check (label ^ " identity empty: kv get none")
    (Kv.get db "identity73.absent" = None);
  check (label ^ " identity empty: account_state none")
    (Account_state.get db = None);
  check (label ^ " identity empty: credential_all empty")
    (Sqlite_store.credential_all db = Ok []);
  let empty_dump = dump_all backend db db_path in
  (* populated shape: same synthetic rows on both backends *)
  Kv.set db "identity73.name" (Json.String "synthetic");
  Kv.set db "identity73.count" (Json.Number "42");
  Kv.set db "identity73.obj"
    (Json.Object [ ("nested", Json.Bool true); ("list", Json.Array [ Json.Number "1"; Json.Null ]) ]);
  Kv.set db "identity73.name" (Json.String "synthetic-v2");
  Kv.set db "identity73.gone" (Json.String "x");
  Kv.remove db "identity73.gone";
  let account : Duck_db.account_row =
    { ac_id = "acct73"; ac_email = "synthetic@example.invalid";
      ac_url = "https://example.invalid";
      ac_access_token = "synthetic-fake-access";
      ac_refresh_token = "synthetic-fake-refresh";
      ac_token_expiry = Some 1893456000000L;
      ac_created = 1700000000000L; ac_updated = 1700000001000L }
  in
  (match Account_store.account_insert db account with
   | Ok () -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  Account_state.set db
    { Account_state.active_account_id = Some "acct73";
      active_org_id = Some "org73" };
  (* machine: mirror Machine_link persist dispatch *)
  let machine_write () =
    match backend with
    | Duck_backend.Duck ->
        Duck_backend.with_duck "machine" db_path db.Sqlite_store.duck_token
          (fun state ->
            if state.broken = None then
              match
                Duck_db.machine_insert_ignore state.duck
                  ~now_ms:(Sqlite_store.now_ms ()) "machine73"
              with
              | Ok _ -> (
                  match
                    Duck_db.machine_set_key state.duck "machine73"
                      "c3ludGhldGljLWZha2Uta2V5"
                  with
                  | Ok () -> Duck_backend.persist "machine" state
                  | Error msg -> failwith msg)
              | Error msg -> failwith msg)
    | Duck_backend.Sqlite ->
        ignore
          (Sqlite_store.exec db
             (Printf.sprintf
                "INSERT INTO machine (id, key, time_created) VALUES \
                 ('machine73', NULL, %Ld) ON CONFLICT(id) DO NOTHING;"
                (Sqlite_store.now_ms ())));
        ignore
          (Sqlite_store.exec db
             "UPDATE machine SET key = 'c3ludGhldGljLWZha2Uta2V5' \
              WHERE id = 'machine73';")
  in
  machine_write ();
  let cred_key =
    Credential.Key { key = "synthetic-fake-key-73"; metadata = None }
  in
  let cred_oauth =
    Credential.OAuth
      { method_id = "oauth73"; refresh = "synthetic-fake-refresh";
        access = "synthetic-fake-access"; expires = 1893456000;
        metadata = None }
  in
  (match
     Sqlite_store.credential_create db ~id:"cred73a" ~label:"main"
       ~integration_id:"integ73" cred_key
   with
   | Ok _ -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  (match
     Sqlite_store.credential_create db ~id:"cred73b" ~label:"second"
       ~activate:false ~integration_id:"integ73" cred_oauth
   with
   | Ok _ -> ()
   | Error e -> failwith (Sqlite_store.error_to_string e));
  (match
     Sqlite_store.credential_update db "cred73b" ~label:"second-v2" ()
   with
   | Ok true -> ()
   | _ -> failwith "credential_update");
  check (label ^ " identity: kv readback")
    (Kv.get db "identity73.name" = Some (Json.String "synthetic-v2")
    && Kv.get db "identity73.count" = Some (Json.Number "42")
    && Kv.get db "identity73.gone" = None);
  check (label ^ " identity: account_state readback")
    (Account_state.get db
     = Some
         { Account_state.active_account_id = Some "acct73";
           active_org_id = Some "org73" });
  check (label ^ " identity: credential readback + active")
    (match
       ( Sqlite_store.credential_all db,
         Sqlite_store.credential_active db "integ73" )
     with
     | Ok entries, Ok (Some active) ->
         List.length entries = 2 && active.Credential.id = "cred73a"
         && List.exists
              (fun (e : Credential.entry) ->
                e.id = "cred73b" && e.label = "second-v2" && not e.active)
              entries
     | _ -> false);
  let full_dump = dump_all backend db db_path in
  Sqlite_store.close db;
  (empty_dump, full_dump)

let () =
  exercise_fork "duck" Duck_backend.Duck;
  exercise_fork "sqlite" Duck_backend.Sqlite;

  (* kv update preserves time_created (sqlite ON CONFLICT
     semantics); duck unit with explicit clocks *)
  let dir = temp_dir "duck73_kvts" in
  let path = Filename.concat dir "kv.duck" in
  let duck =
    match Duck_db.open_file path with Ok d -> d | Error e -> failwith e
  in
  (match Duck_db.kv_init duck with Ok () -> () | Error e -> failwith e);
  (match Duck_db.kv_set duck ~now_ms:1000L "k73" "\"v1\"" with
   | Ok () -> ()
   | Error e -> failwith e);
  (match Duck_db.kv_set duck ~now_ms:2000L "k73" "\"v2\"" with
   | Ok () -> ()
   | Error e -> failwith e);
  check "kv duck: update preserves time_created, bumps time_updated"
    (Duck_db.kv_rows duck = [ ("k73", "\"v2\"", 1000L, 2000L) ]);
  (match
     Duck_db.kv_set_many duck ~now_ms:3000L [ ("k73", "\"v3\"") ]
   with
   | Ok () -> ()
   | Error e -> failwith e);
  check "kv duck: set_many update preserves time_created"
    (Duck_db.kv_rows duck = [ ("k73", "\"v3\"", 1000L, 3000L) ]);

  let duck_empty, duck_full = exercise_identity "duck" Duck_backend.Duck in
  let sqlite_empty, sqlite_full =
    exercise_identity "sqlite" Duck_backend.Sqlite
  in
  List.iter2
    (fun (table, duck_rows) (_, sqlite_rows) ->
      check
        ("identity empty dump equal: " ^ table)
        (duck_rows = sqlite_rows))
    duck_empty sqlite_empty;
  List.iter2
    (fun (table, duck_rows) (_, sqlite_rows) ->
      if duck_rows <> sqlite_rows then begin
        Printf.printf "dump diff %s\n duck:   %s\n sqlite: %s\n%!" table
          (String.concat " ;; " duck_rows)
          (String.concat " ;; " sqlite_rows)
      end;
      check ("identity populated dump equal: " ^ table)
        (duck_rows = sqlite_rows && duck_rows <> []))
    duck_full sqlite_full;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
