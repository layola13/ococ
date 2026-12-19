(* Standalone test for machine/account_state duck wiring (phase 4).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/account_state.ml test/test_duck_tables.ml \
       -o .tmp-build/test_duck_tables
   Run: .tmp-build/test_duck_tables

   machine_link.ml itself is too large to compile standalone; its
   duck dispatch calls the Duck_db.machine_* helpers exercised
   here through the shared Duck_backend state, exactly as
   persist_*/attach_db do.  Covers: shared-file coexistence of
   kv+machine+account_state (no whole-file clobber), machine
   insert-ignore/set-key/delete, account_state duck set/get/
   clear + persistence across processes, default sqlite
   account_state path (stub), --db sqlite forcing. *)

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
      ("duck_tables_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let verify_mode db_path =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  let account = Account_state.get db in
  let machines =
    Duck_backend.with_duck "machine" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        Duck_db.machine_all state.duck)
  in
  let kv = Kv.get db "shared" in
  match (account, machines, kv) with
  | Some { Account_state.active_account_id = Some "acct1"; _ }, [ ("m1", Some _) ], Some _ ->
      print_endline "verify-ok";
      0
  | _ ->
      print_endline "verify-mismatch";
      3

let () =
  match Array.to_list Sys.argv with
  | [ _; "verify"; db_path ] -> exit (verify_mode db_path)
  | _ ->
      let db_path = Filename.concat tmpdir "opencode.db" in
      let db = Sqlite_store.make db_path in
      (* default sqlite account_state via stub *)
      Kv.set_backend None;
      check "sqlite account_state empty" (Account_state.get db = None);
      Account_state.set db
        { active_account_id = Some "a0"; active_org_id = Some "o0" };
      check "sqlite account_state roundtrip"
        (Account_state.get db
        = Some { active_account_id = Some "a0"; active_org_id = Some "o0" });
      Account_state.clear db;
      check "sqlite account_state clear" (Account_state.get db = None);
      check "no duck file on sqlite path"
        (not (Sys.file_exists (db_path ^ ".duck")));
      (* duck: kv + machine + account_state share one file *)
      Kv.set_backend (Some Kv.Duck);
      Kv.set db "shared" (Json.String "v1");
      Duck_backend.with_duck "machine" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
          ignore
            (Duck_db.machine_insert_ignore state.duck ~now_ms:1000L "m1");
          ignore
            (Duck_db.machine_insert_ignore state.duck ~now_ms:2000L "m1");
          ignore (Duck_db.machine_set_key state.duck "m1" "a2V5");
          Duck_backend.persist "machine" state);
      Account_state.set db
        { active_account_id = Some "acct1"; active_org_id = Some "org1" };
      check "duck account_state get"
        (Account_state.get db
        = Some
            { active_account_id = Some "acct1"; active_org_id = Some "org1" });
      check "kv survives machine/account writes"
        (Kv.get db "shared" = Some (Json.String "v1"));
      let machines =
        Duck_backend.with_duck "machine" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
            Duck_db.machine_all state.duck)
      in
      check "machine row with key, insert-ignore dedup"
        (machines = [ ("m1", Some "a2V5") ]);
      (* cross-process persistence *)
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote db_path)
      in
      check "cross-process verify" (Sys.command cmd = 0);
      (* delete + clear persist in-process *)
      Duck_backend.with_duck "machine" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
          ignore (Duck_db.machine_delete state.duck "m1");
          Duck_backend.persist "machine" state);
      check "machine delete"
        (Duck_backend.with_duck "machine" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
             Duck_db.machine_all state.duck)
        = []);
      Account_state.clear db;
      check "duck account_state clear" (Account_state.get db = None);
      check "kv still there after deletes"
        (Kv.get db "shared" = Some (Json.String "v1"));
      (* --db sqlite forces sqlite even with duck file present *)
      Kv.set_backend (Some Kv.Sqlite);
      check "sqlite forced: account_state from sqlite (empty)"
        (Account_state.get db = None);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
