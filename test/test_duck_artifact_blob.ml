(* Standalone test for artifact/automation/blob family duck
   wiring (phase 15).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/artifact_automation_store.ml lib/blob_family_store.ml \
       test/test_duck_artifact_blob.ml \
       -o .tmp-build/test_duck_artifact_blob
   Run: .tmp-build/test_duck_artifact_blob

   Covers: explicit sqlite and duck dual paths for artifact
   put/replace/list order/delete, automation put/replace/list
   order/delete, legacy blob put/get/list/delete (NUL data),
   blob_ref put/list/delete/delete_session/delete_hash,
   blob_v2 insert/duplicate/update/list order/hash_exists/
   remove (in-use, hash still used, last row), blob_ref_v2
   put/list/exists/delete/delete_session, duck over-bound
   blob data and artifact manifest error keeping old row,
   shared-file kv coexistence, persistence across processes,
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
      ("duck_art_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let artifact_row id updated =
  { Duck_db.art_id = id; art_project_id = "prj1";
    art_session_id = Some "ses1"; art_directory = "/tmp/x";
    art_provider = "local"; art_title = "t_" ^ id;
    art_entry = "index.html"; art_url = "https://x/" ^ id;
    art_visibility = None; art_destination = None;
    art_manifest = Some "{\"spa\":false}"; art_receipt = None;
    art_created = 1000L; art_updated = updated }

let automation_row id created =
  { Duck_db.aut_id = id; aut_project_id = "prj1";
    aut_session_id = None; aut_directory = "/tmp/x";
    aut_name = "n_" ^ id; aut_trigger = Some "{\"type\":\"at\"}";
    aut_tz = "UTC"; aut_action = Some "{\"type\":\"prompt\"}";
    aut_status = "active"; aut_next_due_at = Some 5000L;
    aut_expires_at = None; aut_run_count = 2L; aut_failures = 1L;
    aut_last_run_at = None; aut_last_message_id = None;
    aut_last_outcome = None; aut_last_output = None;
    aut_timeout = None; aut_retry_at = None; aut_state = None;
    aut_event_position = None; aut_created = created;
    aut_updated = created }

let blob_row hash created data =
  { Duck_db.blo_hash = hash; blo_mime = "image/png";
    blo_bytes = Int64.of_int (String.length data);
    blo_width = Some 10L; blo_height = None; blo_data = data;
    blo_created = created }

let blob_ref_row sid mid hash seq =
  { Duck_db.bref_session_id = sid; bref_message_id = mid;
    bref_hash = hash; bref_seq = seq }

let blob_v2_row id hash created =
  { Duck_db.bv2_id = id; bv2_session_id = Some "ses1";
    bv2_hash = hash; bv2_mime = "image/png"; bv2_bytes = 42L;
    bv2_name = None; bv2_width = None; bv2_height = None;
    bv2_duration_ms = None; bv2_metadata = None;
    bv2_created = created; bv2_updated = created }

let blob_ref_v2_row sid mid blob_id seq =
  { Duck_db.br2_session_id = sid; br2_message_id = mid;
    br2_blob_id = blob_id; br2_seq = seq }

let exercise label db =
  (* artifact *)
  check (label ^ " artifact put")
    (Artifact_automation_store.artifact_put db
       (artifact_row "art1" 1000L)
     = Ok ());
  ignore
    (Artifact_automation_store.artifact_put db
       (artifact_row "art2" 2000L));
  ignore
    (Artifact_automation_store.artifact_put db
       { (artifact_row "art1" 3000L) with
         Duck_db.art_title = "renamed" });
  check (label ^ " artifact list order + replace")
    (match Artifact_automation_store.artifact_list db with
     | [ a; b ] ->
         a.art_id = "art1" && a.art_title = "renamed"
         && b.art_id = "art2"
     | _ -> false);
  check (label ^ " artifact delete")
    (Artifact_automation_store.artifact_delete db "art2" = Ok true
    && Artifact_automation_store.artifact_delete db "art2"
       = Ok false);
  (* automation *)
  check (label ^ " automation put")
    (Artifact_automation_store.automation_put db
       (automation_row "aut2" 2000L)
     = Ok ());
  ignore
    (Artifact_automation_store.automation_put db
       (automation_row "aut1" 1000L));
  ignore
    (Artifact_automation_store.automation_put db
       { (automation_row "aut1" 1000L) with
         Duck_db.aut_status = "paused"; aut_run_count = 3L });
  check (label ^ " automation list order + replace")
    (match Artifact_automation_store.automation_list db with
     | [ a; b ] ->
         a.aut_id = "aut1" && a.aut_status = "paused"
         && a.aut_run_count = 3L && a.aut_next_due_at = Some 5000L
         && b.aut_id = "aut2"
     | _ -> false);
  check (label ^ " automation delete")
    (Artifact_automation_store.automation_delete db "aut2"
     = Ok true
    && Artifact_automation_store.automation_delete db "aut2"
       = Ok false);
  (* legacy blob *)
  check (label ^ " blob put")
    (Blob_family_store.blob_put db
       (blob_row "hash1" 1000L "a\x00b\xff")
     = Ok ());
  ignore
    (Blob_family_store.blob_put db (blob_row "hash2" 2000L "xy"));
  check (label ^ " blob get NUL data")
    (match Blob_family_store.blob_get db "hash1" with
     | Some r -> r.blo_data = "a\x00b\xff" && r.blo_width = Some 10L
     | None -> false);
  check (label ^ " blob list order")
    (List.map
       (fun r -> r.Duck_db.blo_hash)
       (Blob_family_store.blob_list db)
     = [ "hash1"; "hash2" ]);
  check (label ^ " blob delete")
    (Blob_family_store.blob_delete db "hash2" = Ok true
    && Blob_family_store.blob_get db "hash2" = None);
  (* legacy blob_ref *)
  ignore
    (Blob_family_store.blob_ref_put db
       (blob_ref_row "ses1" "m2" "hash1" 2L));
  ignore
    (Blob_family_store.blob_ref_put db
       (blob_ref_row "ses1" "m1" "hash1" 1L));
  ignore
    (Blob_family_store.blob_ref_put db
       (blob_ref_row "ses2" "m9" "hash1" 1L));
  check (label ^ " blob_ref list order")
    (List.map
       (fun r -> r.Duck_db.bref_message_id)
       (Blob_family_store.blob_ref_list_session db "ses1")
     = [ "m1"; "m2" ]);
  check (label ^ " blob_ref delete")
    (Blob_family_store.blob_ref_delete db "ses1" "m2" "hash1"
     = Ok true);
  check (label ^ " blob_ref delete_session")
    (Blob_family_store.blob_ref_delete_session db "ses1" = Ok 1
    && Blob_family_store.blob_ref_list_session db "ses1" = []);
  check (label ^ " blob_ref delete_hash")
    (Blob_family_store.blob_ref_delete_hash db "hash1" = Ok 1
    && Blob_family_store.blob_ref_list_session db "ses2" = []);
  (* blob_v2 + blob_ref_v2 *)
  check (label ^ " blob_v2 insert")
    (Blob_family_store.blob_v2_insert db
       (blob_v2_row "blob_a" "hashA" 1000L)
     = Ok ());
  check (label ^ " blob_v2 dup errors")
    (match
       Blob_family_store.blob_v2_insert db
         (blob_v2_row "blob_a" "hashA" 1000L)
     with
     | Error _ -> true
     | Ok () -> false);
  ignore
    (Blob_family_store.blob_v2_insert db
       (blob_v2_row "blob_b" "hashA" 2000L));
  check (label ^ " blob_v2 list order")
    (List.map
       (fun r -> r.Duck_db.bv2_id)
       (Blob_family_store.blob_v2_list db)
     = [ "blob_b"; "blob_a" ]);
  check (label ^ " blob_v2 update")
    (Blob_family_store.blob_v2_update db "blob_a"
       ~name:(Some "a.png") ~metadata:(Some "{\"k\":1}")
       ~updated:9000L
     = Ok true
    && (match Blob_family_store.blob_v2_get db "blob_a" with
        | Some r ->
            r.bv2_name = Some "a.png"
            && r.bv2_metadata = Some "{\"k\":1}"
            && r.bv2_updated = 9000L && r.bv2_created = 1000L
        | None -> false)
    && Blob_family_store.blob_v2_update db "blob_z" ~name:None
         ~metadata:None ~updated:1L
       = Ok false);
  check (label ^ " blob_v2 hash_exists")
    (Blob_family_store.blob_v2_hash_exists db "hashA"
    && not (Blob_family_store.blob_v2_hash_exists db "hashZ"));
  ignore
    (Blob_family_store.blob_ref_v2_put db
       (blob_ref_v2_row "ses1" "m1" "blob_a" 1L));
  check (label ^ " blob_ref_v2 exists/list")
    (Blob_family_store.blob_ref_v2_exists_blob db "blob_a"
    && List.length
         (Blob_family_store.blob_ref_v2_list_session db "ses1")
       = 1);
  check (label ^ " blob_v2 remove in use")
    (Blob_family_store.blob_v2_remove db "blob_a"
     = Ok Blob_family_store.Remove_in_use);
  check (label ^ " blob_ref_v2 delete")
    (Blob_family_store.blob_ref_v2_delete db "ses1" "m1" "blob_a"
     = Ok true);
  check (label ^ " blob_v2 remove hash still used")
    (match Blob_family_store.blob_v2_remove db "blob_a" with
     | Ok (Blob_family_store.Removed (row, true)) ->
         row.bv2_hash = "hashA"
     | _ -> false);
  check (label ^ " blob_v2 remove last")
    (match Blob_family_store.blob_v2_remove db "blob_b" with
     | Ok (Blob_family_store.Removed (_, false)) -> true
     | _ -> false);
  check (label ^ " blob_v2 remove not found")
    (Blob_family_store.blob_v2_remove db "blob_b"
     = Ok Blob_family_store.Remove_not_found);
  (* phase 20 FK: blob_q parent row first on duck *)
  if label = "duck" then
    Duck_backend.with_duck "seed" db.Sqlite_store.path
      db.Sqlite_store.duck_token (fun state ->
        ignore
          (Duck_db.blob_v2_put state.Duck_backend.duck
             { Duck_db.bv2_id = "blob_q"; bv2_session_id = None;
               bv2_hash = "hashQ"; bv2_mime = "text/plain";
               bv2_bytes = 1L; bv2_name = None; bv2_width = None;
               bv2_height = None; bv2_duration_ms = None;
               bv2_metadata = None; bv2_created = 1L;
               bv2_updated = 1L });
        Duck_backend.persist "seed" state);
  ignore
    (Blob_family_store.blob_ref_v2_put db
       (blob_ref_v2_row "ses9" "m9" "blob_q" 1L));
  check (label ^ " blob_ref_v2 delete_session")
    (Blob_family_store.blob_ref_v2_delete_session db "ses9" = Ok 1)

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
    List.length (Artifact_automation_store.artifact_list db) = 1
    && List.length (Artifact_automation_store.automation_list db)
       = 1
    && Blob_family_store.blob_get db "hash1" <> None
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
      seed_parents db2 ~sessions:[ "ses1"; "ses2"; "ses9" ] ();
      exercise "duck" db2;
      (* over-bound: 16MiB cell bound (phase 35), old row kept *)
      let big = String.make (Duck_db.max_cell_bytes + 1) 'x' in
      check "duck blob over-bound errors"
        (match
           Blob_family_store.blob_put db2
             (blob_row "hash1" 1000L big)
         with
         | Error _ -> true
         | Ok () -> false);
      check "duck blob over-bound keeps old"
        (match Blob_family_store.blob_get db2 "hash1" with
         | Some r -> r.blo_data = "a\x00b\xff"
         | None -> false);
      check "duck artifact manifest over-bound errors"
        (match
           Artifact_automation_store.artifact_put db2
             { (artifact_row "art1" 4000L) with
               Duck_db.art_manifest = Some big }
         with
         | Error _ -> true
         | Ok () -> false);
      check "duck file exists" (Sys.file_exists (duck_path ^ ".duck"));
      check "duck kv coexists" (Kv.get db2 "shared" <> None);
      check "duck artifact survives kv write"
        (List.length (Artifact_automation_store.artifact_list db2)
         = 1);
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote duck_path)
      in
      check "duck cross-process reopen" (Sys.command cmd = 0);
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let db3 = Sqlite_store.make duck_path in
      check "sqlite forced sees no duck rows"
        (Artifact_automation_store.artifact_list db3 = []
        && Artifact_automation_store.automation_list db3 = []
        && Blob_family_store.blob_list db3 = []
        && Blob_family_store.blob_v2_list db3 = []);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
