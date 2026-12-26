(* Phase 24: FK enforcement at the Duck_db raw row layer.

   Against the real library:
     dune build -j 2 test/test_duck_phase24.exe
     _build/default/test/test_duck_phase24.exe
   Synthetic data only, isolated temp dirs; never touches a
   real opencode.db or real secrets.

   Covers: the 21-REFERENCES registry (19 CASCADE + 2 SET
   NULL) enforced by insert / update / delete at the raw layer,
   ON UPDATE NO ACTION parent-key changes, recursive cascade,
   the with_fk_suspended exemption (import_rows order, legacy
   orphans), journal replay + change feed + message-index
   invalidation under cascade, dispatch-layer coordination
   (phase-20 compensation as idempotent no-op), and the stock
   import path importing child-before-parent rows. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let is_error = function Error _ -> true | Ok _ -> false
let is_ok = function Ok _ -> true | Error _ -> false

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let open_ok path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

(* ---- raw-row helpers ---- *)

let fresh () =
  let db = Duck_db.open_db () in
  (match Duck_backend.init_tables db with
   | Ok _ -> ()
   | Error msg -> failwith msg);
  db

let row_of db table sets =
  match Duck_db.table_columns db table with
  | None -> failwith ("no table " ^ table)
  | Some columns ->
      List.map
        (fun c ->
          match List.assoc_opt c sets with
          | Some v -> Duck_db.Text v
          | None -> Duck_db.Null)
        columns

let raw_insert db table sets = Duck_db.insert db table (row_of db table sets)

let count db table = Duck_db.table_row_count db table

let cell_of db table column =
  match
    (Duck_db.table_columns db table, Duck_db.select_all db table)
  with
  | Some columns, Ok (row :: _) ->
      let rec find i = function
        | [] -> None
        | c :: rest -> if c = column then List.nth_opt row i else find (i + 1) rest
      in
      find 0 columns
  | _ -> None

let seed_project db id =
  ignore (raw_insert db "project" [ ("id", id) ])

let seed_session db id project =
  ignore
    (raw_insert db "session_v2"
       [ ("id", id); ("project_id", project) ])

let seed_message db id session =
  ignore
    (Duck_domain.session_message_append db ~id ~session_id:session
       ~type_:"user" ~created:1L ~data:"{}")

(* ---- 1) registry + insert matrix over all 21 REFERENCES ---- *)

let test_registry_insert () =
  check "registry has 21 references"
    (List.length Duck_db.fk_registry = 21);
  check "registry 19 cascade"
    (List.length
       (List.filter
          (fun fk -> fk.Duck_db.fk_on_delete = Duck_db.Fk_cascade)
          Duck_db.fk_registry)
     = 19);
  check "registry 2 set null"
    (List.length
       (List.filter
          (fun fk -> fk.Duck_db.fk_on_delete = Duck_db.Fk_set_null)
          Duck_db.fk_registry)
     = 2);
  let db = fresh () in
  let seeded_parents = ref [] in
  List.iter
    (fun fk ->
      let label =
        Printf.sprintf "insert %s.%s -> %s" fk.Duck_db.fk_child
          fk.fk_column fk.fk_parent
      in
      check (label ^ " missing parent rejected")
        (match
           raw_insert db fk.fk_child
             [ (fk.fk_column, "missing-parent") ]
         with
         | Error msg ->
             String.length msg > 19
             && String.sub msg 0 19 = "FOREIGN KEY constra"
         | Ok () -> false);
      let parent_key = "parent:" ^ fk.fk_parent in
      if not (List.mem fk.fk_parent !seeded_parents) then begin
        seeded_parents := fk.fk_parent :: !seeded_parents;
        ignore
          (raw_insert db fk.fk_parent
             [ (fk.fk_parent_column, parent_key) ])
      end;
      check (label ^ " with parent ok")
        (is_ok (raw_insert db fk.fk_child [ (fk.fk_column, parent_key) ])))
    Duck_db.fk_registry;
  (* NULL FK cells pass, as in sqlite *)
  check "insert null fk ok"
    (is_ok (raw_insert db "session_v2" [ ("id", "ses_null_proj") ]));
  check "insert null fk set-null column ok"
    (is_ok (raw_insert db "account_state" []))

(* ---- 2) update checks ---- *)

let test_update () =
  let db = fresh () in
  seed_project db "p1";
  seed_session db "s1" "p1";
  let session_cells project title =
    List.mapi
      (fun i _ ->
        match i with
        | 0 -> Duck_db.Text "s1"
        | 1 -> Duck_db.Text project
        | 9 -> Duck_db.Text title
        | _ -> Duck_db.Null)
      Duck_db.session_v2_columns
  in
  check "update session to missing project rejected"
    (is_error (Duck_domain.session_v2_upsert db (session_cells "missing" "T")));
  check "rejected update keeps old row"
    (match Duck_domain.session_v2_get db "s1" with
     | Some cells -> List.nth cells 1 = Duck_db.Text "p1"
     | None -> false);
  check "update session same project ok"
    (is_ok (Duck_domain.session_v2_upsert db (session_cells "p1" "T2")));
  (* env_secret project change *)
  let secret project =
    { Duck_domain.es_id = "sec1"; es_name = "NAME"; es_scope = "project";
      es_scope_key = "p1"; es_project_id = project;
      es_value = "synthetic"; es_created = 1L; es_updated = 1L }
  in
  check "env_secret insert with project ok"
    (is_ok (Duck_domain.env_secret_put db (secret (Some "p1"))));
  check "env_secret update to missing project rejected"
    (is_error (Duck_domain.env_secret_put db (secret (Some "missing"))));
  check "env_secret old row kept"
    (match Duck_domain.env_secret_all db with
     | [ r ] -> r.Duck_domain.es_project_id = Some "p1"
     | _ -> false);
  check "env_secret update to null project ok"
    (is_ok (Duck_domain.env_secret_put db (secret None)));
  (* account_state active account *)
  check "account_state set missing account rejected"
    (is_error (Duck_domain.account_state_set db (Some "missing") None));
  ignore (raw_insert db "account" [ ("id", "acct1") ]);
  check "account_state set account ok"
    (is_ok (Duck_domain.account_state_set db (Some "acct1") (Some "org1")));
  (* session_asset blob change via raw map *)
  seed_message db "m1" "s1";
  ignore (raw_insert db "blob_v2" [ ("id", "bv1") ]);
  ignore
    (raw_insert db "session_asset"
       [ ("id", "a1"); ("session_id", "s1"); ("message_id", "m1");
         ("blob_id", "bv1") ]);
  let asset_table =
    match Duck_db.find_table db "session_asset" with
    | Some t -> t
    | None -> failwith "session_asset"
  in
  let set_blob blob row =
    List.mapi
      (fun i c ->
        match List.nth_opt Duck_db.session_asset_columns i with
        | Some "blob_id" -> Duck_db.Text blob
        | _ -> c)
      row
  in
  check "asset update blob to missing rejected"
    (is_error
       (Duck_db.map_rows_journal db asset_table (set_blob "missing")));
  check "asset blob kept after rejected update"
    (cell_of db "session_asset" "blob_id" = Some (Duck_db.Text "bv1"));
  (* legacy orphan: unchanged FK cell is not rechecked *)
  ignore
    (Duck_db.with_fk_suspended db (fun () ->
         raw_insert db "session_v2"
           [ ("id", "s_orphan"); ("project_id", "missing") ]));
  check "orphan session touch ok"
    (Duck_domain.session_v2_touch db "s_orphan" 5L = Ok true);
  let orphan_cells project title =
    List.mapi
      (fun i _ ->
        match i with
        | 0 -> Duck_db.Text "s_orphan"
        | 1 -> Duck_db.Text project
        | 9 -> Duck_db.Text title
        | _ -> Duck_db.Null)
      Duck_db.session_v2_columns
  in
  check "orphan update keeping fk ok"
    (is_ok (Duck_domain.session_v2_upsert db (orphan_cells "missing" "T")));
  check "orphan update to real project ok"
    (is_ok (Duck_domain.session_v2_upsert db (orphan_cells "p1" "T")));
  (* parent key change: ON UPDATE NO ACTION *)
  let project_table =
    match Duck_db.find_table db "project" with
    | Some t -> t
    | None -> failwith "project"
  in
  let rename from_id to_id row =
    match row with
    | Duck_db.Text id :: rest when id = from_id ->
        Duck_db.Text to_id :: rest
    | _ -> row
  in
  check "parent key rename with children rejected"
    (is_error
       (Duck_db.map_rows_journal db project_table (rename "p1" "p1x")));
  check "parent key unchanged after rejected rename"
    (match Duck_db.select_all db "project" with
     | Ok rows ->
         let ids =
           List.filter_map
             (function Duck_db.Text id :: _ -> Some id | _ -> None)
             rows
         in
         List.mem "p1" ids && not (List.mem "p1x" ids)
     | Error _ -> false);
  seed_project db "p_free";
  check "parent key rename without children ok"
    (is_ok
       (Duck_db.map_rows_journal db project_table
          (rename "p_free" "p_free2")))

(* ---- 3) cascade / set-null ---- *)

let seed_graph db =
  seed_project db "p1";
  seed_project db "p2";
  seed_session db "s1" "p1";
  seed_session db "s2" "p2";
  seed_message db "m1" "s1";
  seed_message db "m2" "s2";
  ignore
    (raw_insert db "session_part"
       [ ("message_id", "m1"); ("session_id", "s1") ]);
  ignore
    (raw_insert db "session_part"
       [ ("message_id", "m2"); ("session_id", "s2") ]);
  ignore (raw_insert db "permission" [ ("id", "perm1"); ("project_id", "p1") ]);
  ignore
    (raw_insert db "project_directory"
       [ ("project_id", "p1"); ("directory", "/w") ]);
  ignore
    (raw_insert db "worktree"
       [ ("project_id", "p1"); ("directory", "/w") ]);
  ignore
    (raw_insert db "env_secret"
       [ ("id", "sec1"); ("project_id", "p1") ]);
  ignore
    (raw_insert db "session_inbox"
       [ ("id", "i1"); ("session_id", "s1") ]);
  ignore
    (raw_insert db "instruction_entry"
       [ ("session_id", "s1"); ("key", "k") ]);
  ignore (raw_insert db "instruction_state" [ ("session_id", "s1") ]);
  ignore (raw_insert db "blob" [ ("hash", "h1") ]);
  ignore
    (raw_insert db "blob_ref"
       [ ("session_id", "s1"); ("message_id", "m1"); ("hash", "h1") ]);
  ignore (raw_insert db "blob_v2" [ ("id", "bv1") ]);
  ignore
    (raw_insert db "blob_ref_v2"
       [ ("session_id", "s1"); ("message_id", "m1");
         ("blob_id", "bv1") ]);
  ignore
    (raw_insert db "session_asset"
       [ ("id", "a1"); ("session_id", "s1"); ("message_id", "m1");
         ("blob_id", "bv1") ]);
  ignore (raw_insert db "codemode_repl_session" [ ("session_id", "s1") ]);
  ignore
    (raw_insert db "codemode_repl_blob_ref"
       [ ("session_id", "s1"); ("hash", "h1") ])

let test_cascade_project () =
  let db = fresh () in
  seed_graph db;
  check "project delete ok" (Duck_domain.project_delete db "p1" = Ok true);
  let gone table = count db table = 0 in
  check "cascade permission gone" (gone "permission");
  check "cascade project_directory gone" (gone "project_directory");
  check "cascade worktree gone" (gone "worktree");
  check "cascade env_secret gone" (gone "env_secret");
  check "cascade session_inbox gone" (gone "session_inbox");
  check "cascade instruction_entry gone" (gone "instruction_entry");
  check "cascade instruction_state gone" (gone "instruction_state");
  check "cascade blob_ref gone" (gone "blob_ref");
  check "cascade blob_ref_v2 gone" (gone "blob_ref_v2");
  check "cascade session_asset gone" (gone "session_asset");
  check "cascade codemode session gone" (gone "codemode_repl_session");
  check "cascade codemode blob_ref gone"
    (gone "codemode_repl_blob_ref");
  check "cascade keeps other project session"
    (count db "session_v2" = 1 && count db "project" = 1);
  check "cascade keeps other message/part"
    (count db "session_message" = 1 && count db "session_part" = 1);
  check "cascade keeps blob/blob_v2 parents"
    (count db "blob" = 1 && count db "blob_v2" = 1);
  check "message index invalidated by cascade"
    (Duck_domain.session_message_get db "m1" = None
     && Duck_domain.session_message_get db "m2" <> None)

let test_cascade_parents () =
  let db = fresh () in
  seed_graph db;
  ignore
    (Duck_domain.account_insert db
       { Duck_domain.ac_id = "acct1"; ac_email = "a@example.invalid";
         ac_url = "https://example.invalid";
         ac_access_token = "synthetic"; ac_refresh_token = "synthetic";
         ac_token_expiry = None; ac_created = 1L; ac_updated = 1L });
  ignore (Duck_domain.account_state_set db (Some "acct1") (Some "org1"));
  ignore (raw_insert db "event_sequence" [ ("aggregate_id", "agg1") ]);
  ignore
    (raw_insert db "event" [ ("id", "e1"); ("aggregate_id", "agg1") ]);
  (* message delete cascades parts only *)
  check "message delete ok" (Duck_domain.session_message_delete db "m1" = Ok true);
  check "message delete cascades its part" (count db "session_part" = 1);
  check "message delete keeps asset/blob_ref (no fk)"
    (count db "session_asset" = 1 && count db "blob_ref" = 1);
  (* blob delete cascades blob_ref *)
  check "blob delete ok" (is_ok (Duck_domain.blob_delete db "h1"));
  check "blob delete cascades blob_ref" (count db "blob_ref" = 0);
  (* blob_v2 delete cascades refs, sets asset blob null *)
  check "blob_v2 delete ok" (is_ok (Duck_domain.blob_v2_delete db "bv1"));
  check "blob_v2 delete cascades blob_ref_v2"
    (count db "blob_ref_v2" = 0);
  check "blob_v2 delete sets asset blob null, asset kept"
    (count db "session_asset" = 1
     && cell_of db "session_asset" "blob_id" = Some Duck_db.Null);
  (* account delete sets active null, org kept *)
  check "account delete ok" (is_ok (Duck_domain.account_delete db "acct1"));
  check "account delete sets active null org kept"
    (Duck_domain.account_state_get db = Some (None, Some "org1"));
  (* event_sequence delete cascades events *)
  check "event_sequence delete cascades event"
    (is_ok
       (Duck_db.delete_where db "event_sequence" (fun _ -> true))
     && count db "event" = 0);
  (* session delete cascades the rest *)
  check "session delete ok" (Duck_domain.session_v2_delete db "s1" = Ok true);
  check "session delete cascades asset/inbox/instruction/codemode"
    (count db "session_asset" = 0 && count db "session_inbox" = 0
     && count db "instruction_entry" = 0
     && count db "instruction_state" = 0
     && count db "codemode_repl_session" = 0
     && count db "codemode_repl_blob_ref" = 0);
  check "session delete keeps other session graph"
    (count db "session_v2" = 1 && count db "session_message" = 1)

(* ---- 4) suspension + import_rows ---- *)

let test_suspension_import () =
  let db = fresh () in
  check "ordinary orphan message rejected"
    (is_error
       (Duck_domain.session_message_append db ~id:"m1"
          ~session_id:"missing" ~type_:"user" ~created:1L ~data:"{}"));
  check "suspended orphan message ok"
    (is_ok
       (Duck_db.with_fk_suspended db (fun () ->
            Duck_domain.session_message_append db ~id:"m1"
              ~session_id:"missing" ~type_:"user" ~created:1L
              ~data:"{}")));
  check "suspension flag inside/outside"
    (Duck_db.with_fk_suspended db (fun () -> Duck_db.fk_suspended db)
     && not (Duck_db.fk_suspended db));
  check "nested suspension restores"
    (Duck_db.with_fk_suspended db (fun () ->
         Duck_db.with_fk_suspended db (fun () -> ());
         Duck_db.fk_suspended db)
     && not (Duck_db.fk_suspended db));
  check "exception restores suspension depth"
    ((try
        Duck_db.with_fk_suspended db (fun () -> failwith "boom")
      with Failure _ -> ());
     not (Duck_db.fk_suspended db));
  check "enforcement back after suspension"
    (is_error
       (Duck_domain.session_message_append db ~id:"m2"
          ~session_id:"missing" ~type_:"user" ~created:1L ~data:"{}"));
  (* suspended delete does not cascade *)
  seed_project db "p1";
  seed_session db "s1" "p1";
  seed_message db "m3" "s1";
  ignore
    (Duck_db.with_fk_suspended db (fun () ->
         Duck_domain.session_v2_delete db "s1"));
  check "suspended parent delete leaves child"
    (count db "session_v2" = 0 && Duck_domain.session_message_get db "m3" <> None);
  (* import_rows: child before parent, and orphan fidelity *)
  let db2 = fresh () in
  let msg_row =
    row_of db2 "session_message"
      [ ("id", "im1"); ("session_id", "is1"); ("type", "user") ]
  in
  check "import child before parent ok"
    (is_ok (Duck_db.import_rows db2 "session_message" [ msg_row ]));
  check "import parent after child ok"
    (is_ok
       (Duck_db.import_rows db2 "session_v2"
          [ row_of db2 "session_v2"
              [ ("id", "is1"); ("project_id", "missing") ] ]));
  check "import orphan permission ok"
    (is_ok
       (Duck_db.import_rows db2 "permission"
          [ row_of db2 "permission"
              [ ("id", "ip1"); ("project_id", "missing") ] ]));
  check "ordinary insert still enforced after import"
    (is_error
       (raw_insert db2 "permission"
          [ ("id", "ip2"); ("project_id", "missing") ]));
  check "import bad width leaves no partial rows"
    (is_error (Duck_db.import_rows db2 "permission" [ [ Duck_db.Null ] ])
     && count db2 "permission" = 1)

(* ---- 5) persistence replay + change feed ---- *)

let test_persistence_feed () =
  let dir = temp_dir "duck24_persist" in
  let path = Filename.concat dir "fk.duck" in
  let db = fresh () in
  seed_graph db;
  check "save graph" (is_ok (Duck_db.save db path));
  (* build the message index, then cascade-delete its session *)
  check "index built before cascade"
    (Duck_domain.session_message_get db "m1" <> None);
  let watermark = Duck_db.change_seq db in
  check "session delete for replay" (Duck_domain.session_v2_delete db "s1" = Ok true);
  check "change feed sees cascade deletes"
    (match Duck_db.changes_since db watermark with
     | Ok changes ->
         let tables =
           List.map (fun c -> c.Duck_db.ch_table) changes
         in
         List.mem "session_v2" tables
         && List.mem "session_message" tables
         && List.mem "session_part" tables
     | Error () -> false);
  check "append save after cascade" (is_ok (Duck_db.save db path));
  check "replay load cascaded state"
    (match Duck_db.load path with
     | Ok d ->
         count d "session_v2" = 1 && count d "session_message" = 1
         && count d "session_part" = 1 && count d "permission" = 1
         && Duck_domain.session_message_get d "m1" = None
     | Error _ -> false);
  (* orphan rows in a file load fine; enforcement resumes *)
  let db2 = fresh () in
  ignore
    (Duck_db.with_fk_suspended db2 (fun () ->
         Duck_domain.session_message_append db2 ~id:"om1"
           ~session_id:"missing" ~type_:"user" ~created:1L ~data:"{}"));
  let path2 = Filename.concat dir "orphan.duck" in
  check "save orphan file" (is_ok (Duck_db.save db2 path2));
  check "load orphan file ok, enforcement resumes"
    (match Duck_db.load path2 with
     | Ok d ->
         Duck_domain.session_message_get d "om1" <> None
         && is_error
              (Duck_domain.session_message_append d ~id:"om2"
                 ~session_id:"missing" ~type_:"user" ~created:1L
                 ~data:"{}")
         && is_ok
              (Duck_domain.session_message_update d ~session_id:"missing"
                 ~id:"om1" ~type_:"user" ~updated:2L ~data:"{}")
     | Error _ -> false)

(* ---- 6) dispatch coordination ---- *)

let duck_counts (db : Sqlite_store.t) =
  Duck_backend.with_duck "test24" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      ( count duck "project", count duck "session_v2",
        count duck "session_message", count duck "session_part",
        count duck "permission" ))

let test_dispatch () =
  let dir = temp_dir "duck24_dispatch" in
  Duck_backend.note_explicit_duck true;
  let db = open_ok (Filename.concat dir "opencode.db") in
  ignore (Sqlite_store.upsert_project db ~id:"p1" ~worktree:dir ());
  let location =
    { Sqlite_store.project_id = "p1"; directory = dir; slug = "fk";
      version = "2.5.1"; workspace_id = None; path = None }
  in
  ignore
    (Sqlite_store.create_session db ~id:"s1" ~location ());
  ignore (Sqlite_store.append_message db "s1" (Message.user "hello"));
  Permission_saved.insert_ignore db
    { Duck_domain.p_id = "perm1"; p_project_id = "p1"; p_action = "allow";
      p_resource = "*"; p_created = 1L; p_updated = 1L };
  check "dispatch seeded graph"
    (duck_counts db = (1, 1, 1, 0, 1));
  (* project remove: sessions cleaned first, then row cascade;
     compensation afterwards must be a harmless no-op *)
  Project_store.remove db "p1";
  check "dispatch project remove cascades all"
    (duck_counts db = (0, 0, 0, 0, 0));
  check "dispatch project remove created no sqlite file"
    (not (Sys.file_exists (Filename.concat dir "opencode.db")));
  (* remove_session with parts/inbox/asset seeded raw *)
  ignore (Sqlite_store.upsert_project db ~id:"p2" ~worktree:dir ());
  let location2 = { location with project_id = "p2" } in
  ignore (Sqlite_store.create_session db ~id:"s2" ~location:location2 ());
  ignore (Sqlite_store.append_message db "s2" (Message.user "hi"));
  Duck_backend.with_duck "test24" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      let mid =
        match Duck_domain.session_message_list duck "s2" () with
        | r :: _ -> r.Duck_db.sm_id
        | [] -> failwith "no message"
      in
      ignore
        (raw_insert duck "session_part"
           [ ("message_id", mid); ("session_id", "s2") ]);
      ignore
        (raw_insert duck "session_inbox"
           [ ("id", "i2"); ("session_id", "s2") ]);
      ignore
        (raw_insert duck "session_asset"
           [ ("id", "a2"); ("session_id", "s2");
             ("message_id", mid) ]);
      Duck_backend.persist "test24" state);
  check "dispatch remove_session ok"
    (is_ok (Sqlite_store.remove_session db "s2"));
  check "dispatch remove_session cascades all"
    (duck_counts db = (1, 0, 0, 0, 0));
  (* blob_v2 delete dispatch: compensation no-op after cascade *)
  Duck_backend.with_duck "test24" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      let duck = state.Duck_backend.duck in
      seed_session duck "s3" "p2";
      ignore (raw_insert duck "blob_v2" [ ("id", "bv9") ]);
      ignore
        (raw_insert duck "blob_ref_v2"
           [ ("session_id", "s3"); ("message_id", "mx");
             ("blob_id", "bv9") ]);
      ignore
        (raw_insert duck "session_asset"
           [ ("id", "a9"); ("session_id", "s3");
             ("message_id", "mx"); ("blob_id", "bv9") ]);
      Duck_backend.persist "test24" state);
  check "dispatch blob_v2 delete ok"
    (Blob_family_store.blob_v2_delete db "bv9" = Ok true);
  check "dispatch blob_v2 delete cascaded + set null"
    (Duck_backend.with_duck "test24" db.Sqlite_store.path
       db.Sqlite_store.duck_token (fun state ->
         let duck = state.Duck_backend.duck in
         count duck "blob_ref_v2" = 0
         && cell_of duck "session_asset" "blob_id" = Some Duck_db.Null));
  Sqlite_store.close db

(* ---- 7) stock import: child-before-parent real path ---- *)

let test_stock_import () =
  let dir = temp_dir "duck24_import" in
  let db_path = Filename.concat dir "opencode.db" in
  Duck_backend.note_explicit_duck true;
  let db = open_ok db_path in
  ignore (Sqlite_store.upsert_project db ~id:"p1" ~worktree:dir ());
  let location =
    { Sqlite_store.project_id = "p1"; directory = dir; slug = "imp";
      version = "2.5.1"; workspace_id = None; path = None }
  in
  ignore (Sqlite_store.create_session db ~id:"s1" ~location ());
  ignore (Sqlite_store.append_message db "s1" (Message.user "stock"));
  Permission_saved.insert_ignore db
    { Duck_domain.p_id = "perm1"; p_project_id = "p1"; p_action = "allow";
      p_resource = "*"; p_created = 1L; p_updated = 1L };
  Session_inbox_store.insert_ignore db
    { Duck_domain.si_id = "i1"; si_session_id = "s1"; si_type = "synthetic";
      si_payload = "{}"; si_delivery = "pending"; si_wake = false;
      si_enqueued_seq = 1; si_created = 1L };
  Sqlite_store.close db;
  ignore
    (Sys.command
       (Printf.sprintf "sqlite3 %s 'PRAGMA wal_checkpoint(TRUNCATE);'"
          (Filename.quote db_path)));
  let digest_before = Digest.to_hex (Digest.file db_path) in
  Duck_backend.note_explicit_duck true;
  let db = open_ok db_path in
  check "stock import created duck file"
    (Sys.file_exists (db_path ^ ".duck"));
  check "stock import left sqlite unchanged"
    (Digest.to_hex (Digest.file db_path) = digest_before);
  check "stock import rows readable (child-before-parent order)"
    (duck_counts db = (1, 1, 1, 0, 1)
     && Duck_backend.with_duck "test24" db.Sqlite_store.path
          db.Sqlite_store.duck_token (fun state ->
            count state.Duck_backend.duck "session_inbox" = 1));
  Permission_saved.insert_ignore db
    { Duck_domain.p_id = "perm2"; p_project_id = "missing";
      p_action = "allow"; p_resource = "*"; p_created = 1L;
      p_updated = 1L };
  check "fk enforced after stock import"
    (Permission_saved.list db "missing" = []);
  Sqlite_store.close db

let () =
  test_registry_insert ();
  test_update ();
  test_cascade_project ();
  test_cascade_parents ();
  test_suspension_import ();
  test_persistence_feed ();
  test_dispatch ();
  test_stock_import ();
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1
