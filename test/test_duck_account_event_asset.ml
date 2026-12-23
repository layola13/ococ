(* Standalone test for account/control_account/event/
   session_asset duck wiring (phase 14).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/account_store.ml lib/event_store.ml \
       lib/session_asset_store.ml \
       test/test_duck_account_event_asset.ml \
       -o .tmp-build/test_duck_account_event_asset
   Run: .tmp-build/test_duck_account_event_asset

   Covers: explicit sqlite and duck dual paths for account
   insert/duplicate/upsert-keeps-created/list/delete,
   control_account insert/duplicate/upsert/set_active/list/
   delete, event insert/duplicate/list order/delete/
   delete_aggregate, session_asset put/replace/list order/
   delete/delete_message/delete_session, shared-file kv
   coexistence, persistence across processes, --db sqlite
   forcing. *)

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
      ("duck_acct_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let account_row id created =
  { Duck_db.ac_id = id; ac_email = id ^ "@x.io";
    ac_url = "https://x.io"; ac_access_token = "at_" ^ id;
    ac_refresh_token = "rt_" ^ id; ac_token_expiry = Some 9999L;
    ac_created = created; ac_updated = created }

let control_row email url active created =
  { Duck_db.ca_email = email; ca_url = url;
    ca_access_token = "at"; ca_refresh_token = "rt";
    ca_token_expiry = None; ca_active = active;
    ca_created = created; ca_updated = created }

let event_row id agg seq =
  { Duck_db.ev_id = id; ev_aggregate_id = agg; ev_seq = seq;
    ev_created = 1000L; ev_type = "t"; ev_data = "{}" }

let asset_row id sid mid seq pos =
  { Duck_db.sa_id = id; sa_session_id = sid; sa_message_id = mid;
    sa_seq = seq; sa_position = pos; sa_call_id = None;
    sa_source = "tool"; sa_type = "image"; sa_mime = "image/png";
    sa_name = Some "a.png"; sa_key = "sha256:" ^ id;
    sa_blob_id = None; sa_path = None; sa_environment_id = None;
    sa_bytes = Some 42L; sa_width = Some 10L; sa_height = None;
    sa_duration_ms = None; sa_text = None; sa_created = 1000L;
    sa_updated = 1000L }

let exercise label db =
  (* account *)
  check (label ^ " account insert")
    (Account_store.account_insert db (account_row "a2" 2000L)
     = Ok ());
  check (label ^ " account dup errors")
    (match
       Account_store.account_insert db (account_row "a2" 2000L)
     with
     | Error _ -> true
     | Ok () -> false);
  ignore (Account_store.account_insert db (account_row "a1" 1000L));
  check (label ^ " account list order")
    (List.map
       (fun r -> r.Duck_db.ac_id)
       (Account_store.account_list db)
     = [ "a1"; "a2" ]);
  let upd =
    { (account_row "a1" 5000L) with
      Duck_db.ac_access_token = "at_new" }
  in
  ignore (Account_store.account_upsert db upd);
  check (label ^ " account upsert keeps created")
    (match Account_store.account_get db "a1" with
     | Some r ->
         r.ac_access_token = "at_new" && r.ac_created = 1000L
         && r.ac_token_expiry = Some 9999L
     | None -> false);
  check (label ^ " account delete")
    (Account_store.account_delete db "a2" = Ok true
    && Account_store.account_get db "a2" = None
    && Account_store.account_delete db "a2" = Ok false);
  (* control_account *)
  check (label ^ " control insert")
    (Account_store.control_insert db
       (control_row "b@x.io" "https://x.io" 1L 1000L)
     = Ok ());
  check (label ^ " control dup errors")
    (match
       Account_store.control_insert db
         (control_row "b@x.io" "https://x.io" 0L 1000L)
     with
     | Error _ -> true
     | Ok () -> false);
  ignore
    (Account_store.control_insert db
       (control_row "a@x.io" "https://x.io" 0L 1000L));
  check (label ^ " control list order")
    (List.map
       (fun r -> r.Duck_db.ca_email)
       (Account_store.control_list db)
     = [ "a@x.io"; "b@x.io" ]);
  check (label ^ " control set_active")
    (Account_store.control_set_active db "a@x.io" "https://x.io"
     = Ok true
    && (match
          Account_store.control_get db "a@x.io" "https://x.io"
        with
        | Some r -> r.ca_active = 1L
        | None -> false)
    && (match
          Account_store.control_get db "b@x.io" "https://x.io"
        with
        | Some r -> r.ca_active = 0L
        | None -> false)
    && Account_store.control_set_active db "z@x.io" "https://x.io"
       = Ok false);
  ignore
    (Account_store.control_upsert db
       { (control_row "a@x.io" "https://x.io" 1L 9000L) with
         Duck_db.ca_access_token = "at2" });
  check (label ^ " control upsert keeps created")
    (match Account_store.control_get db "a@x.io" "https://x.io" with
     | Some r ->
         r.ca_access_token = "at2" && r.ca_created = 1000L
     | None -> false);
  check (label ^ " control delete")
    (Account_store.control_delete db "b@x.io" "https://x.io"
     = Ok true);
  (* event *)
  check (label ^ " event insert")
    (Event_store.insert db (event_row "e2" "agg1" 2L) = Ok ());
  check (label ^ " event dup errors")
    (match Event_store.insert db (event_row "e2" "agg1" 2L) with
     | Error _ -> true
     | Ok () -> false);
  ignore (Event_store.insert db (event_row "e1" "agg1" 1L));
  ignore (Event_store.insert db (event_row "e3" "agg2" 1L));
  check (label ^ " event list order")
    (List.map
       (fun r -> r.Duck_db.ev_id)
       (Event_store.list_by_aggregate db "agg1")
     = [ "e1"; "e2" ]);
  check (label ^ " event delete")
    (Event_store.delete db "e2" = Ok true
    && Event_store.get db "e2" = None);
  check (label ^ " event delete_aggregate")
    (Event_store.delete_aggregate db "agg1" = Ok 1
    && Event_store.list_by_aggregate db "agg1" = []
    && List.length (Event_store.list_by_aggregate db "agg2") = 1);
  (* session_asset *)
  check (label ^ " asset put")
    (Session_asset_store.put db (asset_row "s2" "ses1" "m1" 2L 0L)
     = Ok ());
  ignore
    (Session_asset_store.put db (asset_row "s1" "ses1" "m1" 1L 1L));
  ignore
    (Session_asset_store.put db (asset_row "s3" "ses1" "m2" 1L 0L));
  ignore
    (Session_asset_store.put db (asset_row "s9" "ses2" "m9" 1L 0L));
  check (label ^ " asset list order")
    (List.map
       (fun r -> r.Duck_db.sa_id)
       (Session_asset_store.list_by_session db "ses1")
     = [ "s3"; "s1"; "s2" ]);
  ignore
    (Session_asset_store.put db
       { (asset_row "s1" "ses1" "m1" 1L 1L) with
         Duck_db.sa_name = Some "b.png" });
  check (label ^ " asset replace")
    (match Session_asset_store.get db "s1" with
     | Some r ->
         r.sa_name = Some "b.png" && r.sa_bytes = Some 42L
         && r.sa_height = None
     | None -> false);
  check (label ^ " asset delete_message")
    (Session_asset_store.delete_message db "m2" = Ok 1
    && Session_asset_store.get db "s3" = None);
  check (label ^ " asset delete")
    (Session_asset_store.delete db "s2" = Ok true
    && Session_asset_store.delete db "s2" = Ok false);
  check (label ^ " asset delete_session")
    (Session_asset_store.delete_session db "ses1" = Ok 1
    && Session_asset_store.list_by_session db "ses1" = []
    && List.length (Session_asset_store.list_by_session db "ses2")
       = 1)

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
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let db = Sqlite_store.make db_path in
  if
    Account_store.account_get db "a1" <> None
    && Account_store.control_get db "a@x.io" "https://x.io" <> None
    && List.length (Event_store.list_by_aggregate db "agg2") = 1
    && List.length (Session_asset_store.list_by_session db "ses2")
       = 1
    && Kv.get db "shared" <> None
  then begin
    print_endline "verify-ok";
    0
  end
  else begin
    print_endline "verify-mismatch";
    3
  end

let () =
  match Array.to_list Sys.argv with
  | [ _; "verify"; db_path ] -> exit (verify_mode db_path)
  | _ ->
      let path = Filename.concat tmpdir "opencode.db" in
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let db = Sqlite_store.make path in
      exercise "sqlite" db;
      check "sqlite no duck file"
        (not (Sys.file_exists (path ^ ".duck")));
      let duck_path = Filename.concat tmpdir "duck.db" in
      Duck_backend.set_backend (Some Duck_backend.Duck);
      let db2 = Sqlite_store.make duck_path in
      ignore (Kv.set db2 "shared" (Json.String "v"));
      seed_parents db2 ~sessions:[ "ses1"; "ses2" ]
        ~aggregates:[ "agg1"; "agg2" ] ();
      exercise "duck" db2;

      check "duck file exists" (Sys.file_exists (duck_path ^ ".duck"));
      check "duck kv coexists" (Kv.get db2 "shared" <> None);
      check "duck account survives kv write"
        (Account_store.account_get db2 "a1" <> None);
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote duck_path)
      in
      check "duck cross-process reopen" (Sys.command cmd = 0);
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let db3 = Sqlite_store.make duck_path in
      check "sqlite forced sees no duck rows"
        (Account_store.account_get db3 "a1" = None
        && Event_store.list_by_aggregate db3 "agg2" = []
        && Session_asset_store.list_by_session db3 "ses2" = []);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
