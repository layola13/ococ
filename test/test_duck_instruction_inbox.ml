(* Standalone test for instruction_entry/instruction_state/
   session_inbox duck wiring (phase 12).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/instruction_store.ml lib/session_inbox_store.ml \
       test/test_duck_instruction_inbox.ml \
       -o .tmp-build/test_duck_instruction_inbox
   Run: .tmp-build/test_duck_instruction_inbox

   Covers: explicit sqlite entry put/upsert-keeps-created/removed,
   state save-current/advance/fork copy+seed, inbox insert-ignore
   (PK and session+seq unique)/delivery/wake-synthetic-only/
   delete/list order (all via stub); duck equivalents, shared
   file coexistence with kv, persistence across processes,
   --db sqlite forcing. *)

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
      ("duck_instruction_inbox_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let inbox_row id sid kind seq =
  { Duck_db.si_id = id; si_session_id = sid; si_type = kind;
    si_payload = "{\"x\":1}"; si_delivery = "queue"; si_wake = false;
    si_enqueued_seq = seq; si_created = 1000L }

let entry db sid key =
  match Instruction_store.entries db sid with
  | Ok rows ->
      List.find_opt (fun r -> r.Duck_db.ie_key = key) rows
  | Error _ -> None

let exercise label db =
  (* instruction_entry *)
  ignore
    (Instruction_store.entry_put db "s1" "core" (Some "{\"a\":1}"));
  let first = entry db "s1" "core" in
  ignore
    (Instruction_store.entry_put db "s1" "core" (Some "{\"a\":2}"));
  let second = entry db "s1" "core" in
  check (label ^ " entry upsert value")
    (match second with
     | Some r -> r.ie_value = Some "{\"a\":2}" && not r.ie_removed
     | None -> false);
  check (label ^ " entry keeps created")
    (match (first, second) with
     | Some a, Some b -> a.ie_created = b.ie_created
     | _ -> false);
  ignore (Instruction_store.entry_put db "s1" "gone" None);
  check (label ^ " entry removed")
    (match entry db "s1" "gone" with
     | Some r -> r.ie_removed && r.ie_value = None
     | None -> false);
  (* instruction_state *)
  Instruction_store.state_save_current db "s1" "{\"k\":\"h1\"}";
  Instruction_store.state_save_current db "s1" "{\"k\":\"h2\"}";
  check (label ^ " state save current only")
    (match Instruction_store.state_get db "s1" with
     | Some r ->
         r.is_current = "{\"k\":\"h2\"}"
         && r.is_initial = "{\"k\":\"h1\"}" && r.is_epoch_start = 0
     | None -> false);
  Instruction_store.state_advance db "s1" 7;
  check (label ^ " state advance")
    (match Instruction_store.state_get db "s1" with
     | Some r ->
         r.is_epoch_start = 7 && r.is_through_seq = 7
         && r.is_initial = "{\"k\":\"h2\"}"
     | None -> false);
  Instruction_store.state_advance db "nope" 3;
  check (label ^ " state advance no row noop")
    (Instruction_store.state_get db "nope" = None);
  (* fork copy + seed *)
  Instruction_store.entries_copy db ~parent_id:"s1" ~child_id:"s2";
  check (label ^ " fork entries copy")
    (match entry db "s2" "core" with
     | Some r -> r.ie_value = Some "{\"a\":2}"
     | None -> false);
  Instruction_store.state_insert_ignore db
    { Duck_db.is_session_id = "s2"; is_epoch_start = 7;
      is_through_seq = 7; is_initial = "{\"k\":\"h2\"}";
      is_current = "{\"k\":\"h2\"}" };
  Instruction_store.state_insert_ignore db
    { Duck_db.is_session_id = "s2"; is_epoch_start = 9;
      is_through_seq = 9; is_initial = "{}"; is_current = "{}" };
  check (label ^ " fork state insert-ignore")
    (match Instruction_store.state_get db "s2" with
     | Some r -> r.is_epoch_start = 7
     | None -> false);
  (* session_inbox *)
  Session_inbox_store.insert_ignore db (inbox_row "i2" "s1" "user" 2);
  Session_inbox_store.insert_ignore db (inbox_row "i1" "s1" "synthetic" 1);
  Session_inbox_store.insert_ignore db (inbox_row "i1" "s1" "user" 3);
  Session_inbox_store.insert_ignore db (inbox_row "i3" "s1" "user" 1);
  let rows = Session_inbox_store.list_all db in
  check (label ^ " inbox order+unique ignore")
    (List.map (fun r -> r.Duck_db.si_id) rows = [ "i1"; "i2" ]);
  Session_inbox_store.set_delivery db "i2" "steer";
  Session_inbox_store.set_wake db ~session_id:"s1" ~id:"i2";
  Session_inbox_store.set_wake db ~session_id:"s1" ~id:"i1";
  let rows = Session_inbox_store.list_all db in
  check (label ^ " inbox delivery+wake synthetic only")
    (match rows with
     | [ a; b ] ->
         a.si_wake && b.si_delivery = "steer" && not b.si_wake
     | _ -> false);
  Session_inbox_store.delete db "i2";
  check (label ^ " inbox delete")
    (List.map
       (fun r -> r.Duck_db.si_id)
       (Session_inbox_store.list_all db)
    = [ "i1" ])

(* phase 20 FK parent checks: seed parent rows the child
   writes reference, as real callers ensure them first *)
let seed_parents db ?(projects = []) ?(sessions = [])
    ?(messages = []) ?(aggregates = []) ?(accounts = []) () =
  Duck_backend.with_duck "seed" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      List.iter
        (fun (id, worktree) ->
          ignore
            (Duck_db.project_ensure duck ~id ~worktree ~now_ms:1L))
        projects;
      (* phase 24: seeded sessions reference proj1; ensure the
         project parent row exists *)
      if sessions <> [] then
        ignore
          (Duck_db.project_ensure duck ~id:"proj1" ~worktree:"/work"
             ~now_ms:1L);
      List.iter
        (fun id ->
          ignore
            (Duck_db.session_v2_upsert duck
               (List.mapi
                  (fun i _ ->
                    match i with
                    | 0 -> Duck_db.Text id
                    | 1 -> Duck_db.Text "proj1"
                    | 6 -> Duck_db.Text "s"
                    | 7 -> Duck_db.Text "/work"
                    | 10 -> Duck_db.Text "2.5.1"
                    | 17 -> Duck_db.Text "0"
                    | 27 -> Duck_db.Int 1L
                    | 28 -> Duck_db.Int 1L
                    | 36 -> Duck_db.Int 0L
                    | _ -> Duck_db.Null)
                  Duck_db.session_v2_columns)))
        sessions;
      List.iter
        (fun (id, session_id) ->
          ignore
            (Duck_db.session_message_append duck ~id ~session_id
               ~type_:"user" ~created:1L ~data:"{\"text\":\"seed\"}"))
        messages;
      List.iter
        (fun id ->
          ignore (Duck_db.event_sequence_put duck id 0 None))
        aggregates;
      List.iter
        (fun id ->
          ignore
            (Duck_db.account_insert duck
               { Duck_db.ac_id = id;
                 ac_email = "a@example.invalid";
                 ac_url = "https://example.invalid";
                 ac_access_token = "synthetic";
                 ac_refresh_token = "synthetic";
                 ac_token_expiry = None; ac_created = 1L;
                 ac_updated = 1L }))
        accounts;
      Duck_backend.persist "seed" state)

let verify_mode db_path =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  let e = entry db "s1" "core" in
  let st = Instruction_store.state_get db "s1" in
  let inbox = Session_inbox_store.list_all db in
  let kv = Kv.get db "shared" in
  match (e, st, inbox, kv) with
  | ( Some { Duck_db.ie_value = Some "{\"a\":2}"; _ },
      Some { Duck_db.is_epoch_start = 7; _ },
      [ { Duck_db.si_id = "i1"; si_wake = true; _ } ],
      Some _ ) ->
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
      Kv.set_backend (Some Kv.Sqlite);
      exercise "sqlite" db;
      check "sqlite no duck file"
        (not (Sys.file_exists (db_path ^ ".duck")));
      (* duck on a fresh store path *)
      let duck_path = Filename.concat tmpdir "duck.db" in
      let ddb = Sqlite_store.make duck_path in
      Kv.set_backend (Some Kv.Duck);
      ignore (Kv.set ddb "shared" (Json.String "v"));
      seed_parents ddb ~sessions:[ "s1"; "s2" ] ();
      exercise "duck" ddb;
      check "duck shared kv coexists" (Kv.get ddb "shared" <> None);
      (* cross-process persistence *)
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote duck_path)
      in
      check "duck cross-process reopen" (Sys.command cmd = 0);
      (* --db sqlite forces sqlite even after duck *)
      Kv.set_backend (Some Kv.Sqlite);
      let sdb = Sqlite_store.make duck_path in
      check "sqlite forced sees no duck rows"
        (Instruction_store.state_get sdb "s1" = None
        && Session_inbox_store.list_all sdb = []);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
