(* Standalone test for codemode_repl family duck wiring
   (phase 16).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/codemode_repl_store.ml \
       test/test_duck_codemode_repl.ml \
       -o .tmp-build/test_duck_codemode_repl
   Run: .tmp-build/test_duck_codemode_repl

   Covers: explicit sqlite and duck dual paths for session
   commit (visible_seq never backwards)/get/list/delete,
   blob put/get/list/delete (NUL data), blob_ref
   put-ignore/list/delete_session, fork (copy at/after latest
   cell, no copy before, target replaced), release_from
   (drop at/after seq, keep before), delete_persisted GC of
   unreferenced blobs keeping referenced ones, duck
   over-bound root_blob/data error keeping old row,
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
      ("duck_repl_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let session_row sid seq root =
  { Duck_db.crs_session_id = sid; crs_visible_seq = seq;
    crs_root_blob = root;
    crs_bytes = Int64.of_int (String.length root);
    crs_metadata = Some "{\"mode\":\"full:plain\"}";
    crs_updated = 1000L }

let blob_row hash data =
  { Duck_db.crb_hash = hash;
    crb_bytes = Int64.of_int (String.length data);
    crb_data = data }

let ref_row sid hash =
  { Duck_db.crr_session_id = sid; crr_hash = hash }

let exercise label db =
  (* session commit / visible_seq monotonic *)
  check (label ^ " session commit")
    (Codemode_repl_store.session_commit db
       (session_row "ses1" 5L "root\x00a")
     = Ok ());
  ignore
    (Codemode_repl_store.session_commit db
       (session_row "ses1" 3L "root-b"));
  check (label ^ " session seq never backwards")
    (match Codemode_repl_store.session_get db "ses1" with
     | Some r ->
         r.crs_visible_seq = 5L && r.crs_root_blob = "root-b"
         && r.crs_metadata = Some "{\"mode\":\"full:plain\"}"
     | None -> false);
  ignore
    (Codemode_repl_store.session_commit db
       (session_row "ses2" 1L "root2"));
  check (label ^ " session list order")
    (List.map
       (fun r -> r.Duck_db.crs_session_id)
       (Codemode_repl_store.session_list db)
     = [ "ses1"; "ses2" ]);
  (* blob + refs *)
  check (label ^ " blob put")
    (Codemode_repl_store.blob_put db (blob_row "h1" "a\x00b\xff")
     = Ok ());
  ignore (Codemode_repl_store.blob_put db (blob_row "h2" "xy"));
  ignore (Codemode_repl_store.blob_put db (blob_row "h3" "zz"));
  check (label ^ " blob get NUL data")
    (match Codemode_repl_store.blob_get db "h1" with
     | Some r -> r.crb_data = "a\x00b\xff" && r.crb_bytes = 4L
     | None -> false);
  check (label ^ " blob list order")
    (List.map
       (fun r -> r.Duck_db.crb_hash)
       (Codemode_repl_store.blob_list db)
     = [ "h1"; "h2"; "h3" ]);
  ignore (Codemode_repl_store.blob_ref_put db (ref_row "ses1" "h2"));
  ignore (Codemode_repl_store.blob_ref_put db (ref_row "ses1" "h1"));
  ignore (Codemode_repl_store.blob_ref_put db (ref_row "ses1" "h1"));
  ignore (Codemode_repl_store.blob_ref_put db (ref_row "ses2" "h1"));
  check (label ^ " blob_ref put-ignore + list order")
    (List.map
       (fun r -> r.Duck_db.crr_hash)
       (Codemode_repl_store.blob_ref_list_session db "ses1")
     = [ "h1"; "h2" ]);
  (* fork before latest cell: no copy *)
  Codemode_repl_store.fork db ~source_id:"ses1" ~target_id:"sesF"
    ~through_seq:4;
  check (label ^ " fork before latest empty")
    (Codemode_repl_store.session_get db "sesF" = None);
  (* fork at latest: copy row + refs, target replaced *)
  ignore
    (Codemode_repl_store.session_commit db
       (session_row "sesF" 9L "stale"));
  Codemode_repl_store.fork db ~source_id:"ses1" ~target_id:"sesF"
    ~through_seq:5;
  check (label ^ " fork copies snapshot")
    (match Codemode_repl_store.session_get db "sesF" with
     | Some r -> r.crs_visible_seq = 5L && r.crs_root_blob = "root-b"
     | None -> false);
  check (label ^ " fork copies refs")
    (List.map
       (fun r -> r.Duck_db.crr_hash)
       (Codemode_repl_store.blob_ref_list_session db "sesF")
     = [ "h1"; "h2" ]);
  (* release_from: keep before, drop at/after *)
  check (label ^ " release_from keeps earlier")
    (not
       (Codemode_repl_store.release_from db ~session_id:"sesF"
          ~seq:6)
    && Codemode_repl_store.session_get db "sesF" <> None);
  check (label ^ " release_from drops at seq")
    (Codemode_repl_store.release_from db ~session_id:"sesF" ~seq:5
    && Codemode_repl_store.session_get db "sesF" = None
    && Codemode_repl_store.blob_ref_list_session db "sesF" = []);
  (* delete_persisted GC: h3 unreferenced collected, h1/h2 kept
     while ses1/ses2 refs live *)
  check (label ^ " gc unreferenced on delete_persisted")
    (Codemode_repl_store.blob_get db "h3" = None
    && Codemode_repl_store.blob_get db "h1" <> None
    && Codemode_repl_store.blob_get db "h2" <> None);
  Codemode_repl_store.delete_persisted db ~session_id:"ses1";
  check (label ^ " delete_persisted drops row+refs, gc h2")
    (Codemode_repl_store.session_get db "ses1" = None
    && Codemode_repl_store.blob_ref_list_session db "ses1" = []
    && Codemode_repl_store.blob_get db "h2" = None
    && Codemode_repl_store.blob_get db "h1" <> None);
  check (label ^ " blob_ref delete_session")
    (Codemode_repl_store.blob_ref_delete_session db "ses2" = Ok 1);
  check (label ^ " session delete")
    (Codemode_repl_store.session_delete db "ses2" = Ok true
    && Codemode_repl_store.session_delete db "ses2" = Ok false);
  check (label ^ " blob delete")
    (Codemode_repl_store.blob_delete db "h1" = Ok true
    && Codemode_repl_store.blob_get db "h1" = None);
  (* leave one row for cross-process verify *)
  ignore
    (Codemode_repl_store.session_commit db
       (session_row "sesKeep" 7L "keep-root"));
  ignore (Codemode_repl_store.blob_put db (blob_row "hK" "keep"));
  ignore
    (Codemode_repl_store.blob_ref_put db (ref_row "sesKeep" "hK"))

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
    (match Codemode_repl_store.session_get db "sesKeep" with
     | Some r -> r.crs_visible_seq = 7L
     | None -> false)
    && Codemode_repl_store.blob_get db "hK" <> None
    && List.length
         (Codemode_repl_store.blob_ref_list_session db "sesKeep")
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
      seed_parents db2 ~sessions:[ "ses1"; "ses2"; "sesKeep"; "sesF" ] ();
      exercise "duck" db2;
      (* over-bound: 16MiB cell bound (phase 35), old row kept *)
      let big = String.make (Duck_db.max_cell_bytes + 1) 'x' in
      check "duck root_blob over-bound errors"
        (match
           Codemode_repl_store.session_commit db2
             (session_row "sesKeep" 8L big)
         with
         | Error _ -> true
         | Ok () -> false);
      check "duck root_blob over-bound keeps old"
        (match Codemode_repl_store.session_get db2 "sesKeep" with
         | Some r ->
             r.crs_root_blob = "keep-root" && r.crs_visible_seq = 7L
         | None -> false);
      check "duck blob data over-bound errors"
        (match
           Codemode_repl_store.blob_put db2 (blob_row "hK" big)
         with
         | Error _ -> true
         | Ok () -> false);
      check "duck blob over-bound keeps old"
        (match Codemode_repl_store.blob_get db2 "hK" with
         | Some r -> r.crb_data = "keep"
         | None -> false);
      check "duck file exists" (Sys.file_exists (duck_path ^ ".duck"));
      check "duck kv coexists" (Kv.get db2 "shared" <> None);
      check "duck session survives kv write"
        (Codemode_repl_store.session_get db2 "sesKeep" <> None);
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote duck_path)
      in
      check "duck cross-process reopen" (Sys.command cmd = 0);
      Duck_backend.set_backend (Some Duck_backend.Sqlite);
      let db3 = Sqlite_store.make duck_path in
      check "sqlite forced sees no duck rows"
        (Codemode_repl_store.session_list db3 = []
        && Codemode_repl_store.blob_list db3 = []);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      if !failures > 0 then exit 1
