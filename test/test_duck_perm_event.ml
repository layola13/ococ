(* Standalone test for permission/event_sequence duck wiring
   (phase 5).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/message.ml \
       lib/duck_db.ml .tmp-build/sqlite_store.ml \
       lib/duck_backend.ml lib/kv.ml lib/permission_saved.ml \
       lib/event_sequence.ml test/test_duck_perm_event.ml \
       -o .tmp-build/test_duck_perm_event
   Run: .tmp-build/test_duck_perm_event

   Covers: explicit sqlite permission/event paths (stub), duck
   permission insert-ignore/list order/update/remove, duck
   event_sequence owner claim/block/release, append seq advance
   with foreign-owner block, upsert only_raise, shared-file
   coexistence with kv, persistence across processes, --db
   sqlite forcing. *)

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
      ("duck_perm_event_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let row id project action resource created =
  { Duck_db.p_id = id; p_project_id = project; p_action = action;
    p_resource = resource; p_created = created; p_updated = created }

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
  let perms = Permission_saved.list db "proj1" in
  let seq = Event_sequence.latest_seq db "ses_1" in
  let owner = Event_sequence.owner db "ses_1" in
  let kv = Kv.get db "shared" in
  match (perms, seq, owner, kv) with
  | [ { Duck_db.p_action = "edit"; _ } ], Some 1, Some "owner-a", Some _ ->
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
      (* explicit sqlite paths via stub *)
      Kv.set_backend (Some Kv.Sqlite);
      Permission_saved.insert_ignore db (row "p1" "proj1" "bash" "ls *" 10L);
      Permission_saved.insert_ignore db (row "p1" "proj1" "bash" "dup" 11L);
      check "sqlite permission insert-ignore"
        (match Permission_saved.list db "proj1" with
         | [ r ] -> r.Duck_db.p_resource = "ls *"
         | _ -> false);
      Permission_saved.update db ~id:"p1" ~action:"edit" ~resource:"src/*";
      check "sqlite permission update"
        (match Permission_saved.list db "proj1" with
         | [ r ] -> r.Duck_db.p_action = "edit"
         | _ -> false);
      Permission_saved.remove db "p1";
      check "sqlite permission remove" (Permission_saved.list db "proj1" = []);
      check "sqlite claim owner" (Event_sequence.claim_owner db "ses_1" "owner-a");
      check "sqlite claim blocked"
        (not (Event_sequence.claim_owner db "ses_1" "owner-b"));
      check "sqlite claim same owner"
        (Event_sequence.claim_owner db "ses_1" "owner-a");
      check "sqlite latest none before event"
        (Event_sequence.latest_seq db "ses_1" = None);
      (match
         Event_sequence.append db ~aggregate_id:"ses_1" ~type_:"t"
           ~data:(Json.Object []) ()
       with
       | Ok ev -> check "sqlite append seq 0" (ev.Sqlite_store.seq = 0)
       | Error _ -> check "sqlite append seq 0" false);
      check "sqlite release foreign blocked"
        (not (Event_sequence.release_owner db "ses_1" "owner-b"));
      check "sqlite release owner"
        (Event_sequence.release_owner db "ses_1" "owner-a");
      check "no duck file on sqlite path"
        (not (Sys.file_exists (db_path ^ ".duck")));
      (* duck paths, shared file with kv *)
      Kv.set_backend (Some Kv.Duck);
      Kv.set db "shared" (Json.String "v1");
      seed_parents db
        ~projects:[ ("proj1", "/work"); ("proj2", "/work") ] ();
      Permission_saved.insert_ignore db (row "p2" "proj1" "bash" "git *" 20L);
      Permission_saved.insert_ignore db (row "p3" "proj1" "edit" "src/*" 15L);
      Permission_saved.insert_ignore db (row "p2" "proj1" "bash" "dup" 21L);
      Permission_saved.insert_ignore db (row "p4" "proj2" "bash" "x" 1L);
      check "duck permission list order+filter"
        (List.map (fun r -> r.Duck_db.p_id) (Permission_saved.list db "proj1")
         = [ "p3"; "p2" ]);
      Permission_saved.update db ~id:"p2" ~action:"edit" ~resource:"docs/*";
      check "duck permission update"
        (match Permission_saved.list db "proj1" with
         | [ _; r ] -> r.Duck_db.p_resource = "docs/*"
         | _ -> false);
      Permission_saved.remove db "p3";
      check "duck permission remove"
        (List.map (fun r -> r.Duck_db.p_id) (Permission_saved.list db "proj1")
         = [ "p2" ]);
      check "duck claim owner" (Event_sequence.claim_owner db "ses_1" "owner-a");
      check "duck claim blocked"
        (not (Event_sequence.claim_owner db "ses_1" "owner-b"));
      check "duck latest none before event"
        (Event_sequence.latest_seq db "ses_1" = None);
      (match
         Event_sequence.append db ~owner:"owner-b" ~aggregate_id:"ses_1"
           ~type_:"t" ~data:(Json.Object []) ()
       with
       | Error _ -> check "duck append foreign owner blocked" true
       | Ok _ -> check "duck append foreign owner blocked" false);
      check "duck blocked append did not advance"
        (Event_sequence.latest_seq db "ses_1" = None);
      (match
         Event_sequence.append db ~owner:"owner-a" ~aggregate_id:"ses_1"
           ~type_:"t" ~data:(Json.Object []) ()
       with
       | Ok ev -> check "duck append seq 0" (ev.Sqlite_store.seq = 0)
       | Error _ -> check "duck append seq 0" false);
      (match
         Event_sequence.append db ~aggregate_id:"ses_1" ~type_:"t"
           ~data:(Json.Object []) ()
       with
       | Ok ev -> check "duck append seq 1 owner preserved" (ev.seq = 1)
       | Error _ -> check "duck append seq 1 owner preserved" false);
      check "duck owner preserved" (Event_sequence.owner db "ses_1" = Some "owner-a");
      ignore (Event_sequence.upsert db "ses_2" 5 ~only_raise:false);
      ignore (Event_sequence.upsert db "ses_2" 3 ~only_raise:true);
      check "duck upsert only_raise" (Event_sequence.latest_seq db "ses_2" = Some 5);
      (* persistence across processes *)
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote db_path)
      in
      check "duck persistence across processes" (Sys.command cmd = 0);
      (* --db sqlite forcing: duck rows invisible, sqlite rows back *)
      Kv.set_backend (Some Kv.Sqlite);
      check "sqlite forcing hides duck permission"
        (Permission_saved.list db "proj1" = []);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      exit (if !failures = 0 then 0 else 1)
