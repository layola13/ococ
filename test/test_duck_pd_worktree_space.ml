(* Standalone test for project_directory/worktree/space duck
   wiring (phase 11).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/duck_db.ml \
       .tmp-build/sqlite_store.ml lib/duck_backend.ml lib/kv.ml \
       lib/project_store.ml lib/project_directory_store.ml \
       lib/space_store.ml test/test_duck_pd_worktree_space.ml \
       -o .tmp-build/test_duck_pd_worktree_space
   Run: .tmp-build/test_duck_pd_worktree_space

   Covers: explicit sqlite project_directory upsert/list order/
   insert-ignore/remove, worktree create conflict rules
   (claim unowned / never replace / strategy-less / replace)
   + list/find/remove/relative-path rejection, space epoch
   claim/persist/meta/data reload order/batch upsert/purge
   floor (all via stub), duck equivalents (worktree through
   the Duck_db helpers Sqlite_store dispatches to, since the
   full library pins OCaml 4.14), oversize space batch dropped
   whole, shared-file coexistence with kv+project, persistence
   across processes, --db sqlite forcing. *)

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
      ("duck_pd_worktree_space_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let pd project directory type_ strategy created =
  { Duck_db.pd_project_id = project; pd_directory = directory;
    pd_type = type_; pd_strategy = strategy; pd_created = created }

let sp space key value revision =
  { Duck_db.sp_space = space; sp_key = key; sp_value = value;
    sp_revision = revision }

(* worktree duck path exactly as Sqlite_store dispatches it *)
let wt_create db ~project_id ~directory ?strategy ?(replace = false)
    ~now_ms () =
  Duck_backend.with_duck "worktree" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      match
        Duck_db.worktree_create state.duck ~project_id ~directory
          ~strategy ~replace ~now_ms
      with
      | Ok landed ->
          Duck_backend.persist "worktree" state;
          landed
      | Error _ -> false)

let wt_list db project_id =
  Duck_backend.with_duck "worktree" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      Duck_db.worktree_list state.duck project_id)

let wt_find db project_id directory =
  Duck_backend.with_duck "worktree" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      Duck_db.worktree_find state.duck project_id directory)

let wt_remove db project_id directory =
  Duck_backend.with_duck "worktree" db.Sqlite_store.path
    db.Sqlite_store.duck_token (fun state ->
      match Duck_db.worktree_delete state.duck project_id directory with
      | Ok deleted ->
          Duck_backend.persist "worktree" state;
          deleted
      | Error _ -> false)

let verify_mode db_path =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  let pd_row =
    Project_directory_store.get db "proj1" "/a"
  in
  let wt = wt_list db "proj1" in
  let epoch = Space_store.epoch_claim db "verify-epoch" in
  let data = Space_store.data_rows db in
  let meta = Space_store.meta_rows db in
  let kv = Kv.get db "shared" in
  let project = Project_store.get db "proj1" in
  match (pd_row, wt, epoch, kv, project) with
  | ( Some { Duck_db.pd_type = Some "other"; pd_created = 100L; _ },
      [ { Duck_db.wt_directory = "/wt2"; wt_strategy = None; _ };
        { wt_directory = "/wt1"; wt_strategy = Some "git"; _ } ],
      Some "duck-epoch-3", Some _, Some _ )
    when List.exists
           (fun r ->
             r.Duck_db.sp_space = "s1" && r.sp_key = "k1"
             && r.sp_value = Some "v1b" && r.sp_revision = 3L)
           data
         && List.assoc_opt "floor:s1" meta = Some (Some "2") ->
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
      (* ---- explicit sqlite paths via stub ---- *)
      Kv.set_backend (Some Kv.Sqlite);
      Project_directory_store.upsert db
        (pd "sproj" "/a" (Some "main") (Some "git") 100L);
      Project_directory_store.upsert db
        (pd "sproj" "/b" None None 200L);
      check "sqlite pd list order time_created DESC"
        (List.map
           (fun r -> r.Duck_db.pd_directory)
           (Project_directory_store.list db "sproj")
         = [ "/b"; "/a" ]);
      Project_directory_store.upsert db
        (pd "sproj" "/a" (Some "other") None 999L);
      check "sqlite pd upsert updates type/strategy keeps created"
        (match Project_directory_store.get db "sproj" "/a" with
         | Some r ->
             r.pd_type = Some "other" && r.pd_strategy = None
             && r.pd_created = 100L
         | None -> false);
      Project_directory_store.insert_ignore db
        (pd "sproj" "/a" (Some "dup") (Some "hg") 1L);
      Project_directory_store.insert_ignore db
        (pd "sproj" "/c" None (Some "git") 300L);
      check "sqlite pd insert-ignore"
        ((match Project_directory_store.get db "sproj" "/a" with
          | Some r -> r.pd_type = Some "other"
          | None -> false)
        && Project_directory_store.get db "sproj" "/c" <> None);
      check "sqlite pd remove returns deleted"
        (Project_directory_store.remove db "sproj" "/c"
        && not (Project_directory_store.remove db "sproj" "/c"));
      (* worktree sqlite semantics (stub mirrors sqlite_store) *)
      check "sqlite worktree create + claim unowned"
        (Sqlite_store.worktree_create db ~project_id:"sproj"
           ~directory:"/w1" ()
         = Ok true
        && Sqlite_store.worktree_create db ~project_id:"sproj"
             ~directory:"/w1" ~strategy:"git" ()
           = Ok true);
      check "sqlite worktree never replace / strategy-less"
        (Sqlite_store.worktree_create db ~project_id:"sproj"
           ~directory:"/w1" ~strategy:"hg" ()
         = Ok false
        && Sqlite_store.worktree_create db ~project_id:"sproj"
             ~directory:"/w1" ()
           = Ok false
        && (match
              Sqlite_store.worktree_find db ~project_id:"sproj"
                ~directory:"/w1"
            with
            | Ok (Some e) -> e.Sqlite_store.strategy = Some "git"
            | _ -> false));
      check "sqlite worktree replace"
        (Sqlite_store.worktree_create db ~project_id:"sproj"
           ~directory:"/w1" ~replace:true ()
         = Ok true
        && (match
              Sqlite_store.worktree_find db ~project_id:"sproj"
                ~directory:"/w1"
            with
            | Ok (Some e) -> e.strategy = None
            | _ -> false));
      ignore
        (Sqlite_store.worktree_create db ~project_id:"sproj"
           ~directory:"/w2" ~strategy:"git" ());
      check "sqlite worktree list order + remove"
        ((match Sqlite_store.worktree_list db ~project_id:"sproj" with
          | Ok entries ->
              List.map (fun e -> e.Sqlite_store.directory) entries
              = [ "/w2"; "/w1" ]
          | Error _ -> false)
        && Sqlite_store.worktree_remove db ~project_id:"sproj"
             ~directory:"/w2"
           = Ok true
        && Sqlite_store.worktree_remove db ~project_id:"sproj"
             ~directory:"/w2"
           = Ok false);
      check "sqlite worktree relative directory rejected"
        (match
           Sqlite_store.worktree_create db ~project_id:"sproj"
             ~directory:"relative" ()
         with
         | Error _ -> true
         | Ok _ -> false);
      (* space sqlite *)
      check "sqlite space epoch claim stored wins"
        (Space_store.epoch_claim db "epoch-1" = Some "epoch-1"
        && Space_store.epoch_claim db "epoch-2" = Some "epoch-1");
      Space_store.persist_epoch db "epoch-3";
      check "sqlite space epoch persist value-only"
        (List.assoc_opt "epoch" (Space_store.meta_rows db)
         = Some (Some "epoch-3"));
      Space_store.write_batch db
        [ sp "s1" "k3" (Some "live") 0L; sp "s1" "k1" (Some "v1") 1L;
          sp "s1" "k2" None 2L; sp "s2" "k1" (Some "v") 1L ];
      check "sqlite space data reload order space,revision"
        (List.map
           (fun r -> (r.Duck_db.sp_space, r.sp_key))
           (Space_store.data_rows db)
         = [ ("s1", "k3"); ("s1", "k1"); ("s1", "k2"); ("s2", "k1") ]);
      Space_store.write_batch db [ sp "s1" "k1" (Some "v1b") 3L ];
      Space_store.purge db ~space:"s1" ~highest:2;
      check "sqlite space purge tombstone + floor, live kept"
        (List.map
           (fun r -> (r.Duck_db.sp_space, r.sp_key, r.sp_value))
           (Space_store.data_rows db)
         = [ ("s1", "k3", Some "live"); ("s1", "k1", Some "v1b");
             ("s2", "k1", Some "v") ]
        && List.assoc_opt "floor:s1" (Space_store.meta_rows db)
           = Some (Some "2"));
      check "no duck file on sqlite path"
        (not (Sys.file_exists (db_path ^ ".duck")));
      (* ---- duck paths, shared file with kv + project ---- *)
      Kv.set_backend (Some Kv.Duck);
      Kv.set db "shared" (Json.String "v1");
      Project_store.ensure db ~id:"proj1" ~worktree:"/work/one";
      Project_directory_store.upsert db
        (pd "proj1" "/a" (Some "main") (Some "git") 100L);
      Project_directory_store.upsert db
        (pd "proj1" "/b" None None 200L);
      check "duck pd list order"
        (List.map
           (fun r -> r.Duck_db.pd_directory)
           (Project_directory_store.list db "proj1")
         = [ "/b"; "/a" ]);
      Project_directory_store.upsert db
        (pd "proj1" "/a" (Some "other") None 999L);
      Project_directory_store.insert_ignore db
        (pd "proj1" "/a" (Some "dup") (Some "hg") 1L);
      check "duck pd upsert keeps created + insert-ignore"
        (match Project_directory_store.get db "proj1" "/a" with
         | Some r ->
             r.pd_type = Some "other" && r.pd_strategy = None
             && r.pd_created = 100L
         | None -> false);
      check "duck pd remove returns deleted"
        (Project_directory_store.remove db "proj1" "/b"
        && not (Project_directory_store.remove db "proj1" "/b"));
      (* worktree duck semantics *)
      check "duck worktree create + claim unowned"
        (wt_create db ~project_id:"proj1" ~directory:"/wt1"
           ~now_ms:1000L ()
        && wt_create db ~project_id:"proj1" ~directory:"/wt1"
             ~strategy:"git" ~now_ms:1500L ());
      check "duck worktree never replace / strategy-less"
        (not
           (wt_create db ~project_id:"proj1" ~directory:"/wt1"
              ~strategy:"hg" ~now_ms:1600L ())
        && not
             (wt_create db ~project_id:"proj1" ~directory:"/wt1"
                ~now_ms:1700L ())
        && (match wt_find db "proj1" "/wt1" with
            | Some r ->
                r.wt_strategy = Some "git" && r.wt_created = 1000L
            | None -> false));
      check "duck worktree replace"
        (wt_create db ~project_id:"proj1" ~directory:"/wt1"
           ~replace:true ~now_ms:1800L ()
        && (match wt_find db "proj1" "/wt1" with
            | Some r -> r.wt_strategy = None
            | None -> false)
        && wt_create db ~project_id:"proj1" ~directory:"/wt1"
             ~strategy:"git" ~replace:true ~now_ms:1900L ());
      ignore
        (wt_create db ~project_id:"proj1" ~directory:"/wt2"
           ~now_ms:2000L ());
      check "duck worktree list order"
        (List.map (fun r -> r.Duck_db.wt_directory) (wt_list db "proj1")
         = [ "/wt2"; "/wt1" ]);
      ignore
        (wt_create db ~project_id:"proj1" ~directory:"/wt3"
           ~now_ms:3000L ());
      check "duck worktree remove returns deleted"
        (wt_remove db "proj1" "/wt3"
        && not (wt_remove db "proj1" "/wt3"));
      (* space duck *)
      check "duck space epoch claim stored wins"
        (Space_store.epoch_claim db "duck-epoch-1"
         = Some "duck-epoch-1"
        && Space_store.epoch_claim db "duck-epoch-2"
           = Some "duck-epoch-1");
      Space_store.persist_epoch db "duck-epoch-3";
      Space_store.write_batch db
        [ sp "s1" "k3" (Some "live") 0L; sp "s1" "k1" (Some "v1") 1L;
          sp "s1" "k2" None 2L; sp "s2" "k1" (Some "v") 1L ];
      check "duck space data reload order"
        (List.map
           (fun r -> (r.Duck_db.sp_space, r.sp_key))
           (Space_store.data_rows db)
         = [ ("s1", "k3"); ("s1", "k1"); ("s1", "k2"); ("s2", "k1") ]);
      Space_store.write_batch db [ sp "s1" "k1" (Some "v1b") 3L ];
      Space_store.purge db ~space:"s1" ~highest:2;
      check "duck space purge tombstone + floor, live kept"
        (List.map
           (fun r -> (r.Duck_db.sp_space, r.sp_key, r.sp_value))
           (Space_store.data_rows db)
         = [ ("s1", "k3", Some "live"); ("s1", "k1", Some "v1b");
             ("s2", "k1", Some "v") ]
        && List.assoc_opt "floor:s1" (Space_store.meta_rows db)
           = Some (Some "2")
        && List.assoc_opt "epoch" (Space_store.meta_rows db)
           = Some (Some "duck-epoch-3"));
      (* oversize batch dropped whole *)
      Space_store.write_batch db
        [ sp "s9" "small" (Some "x") 1L;
          sp "s9" "big" (Some (String.make (Duck_db.max_cell_bytes + 1) 'x')) 2L ];
      check "duck space oversize batch writes nothing"
        (not
           (List.exists
              (fun r -> r.Duck_db.sp_space = "s9")
              (Space_store.data_rows db)));
      check "shared file kv+project coexist"
        (Kv.get db "shared" <> None
        && Project_store.get db "proj1" <> None
        && Project_directory_store.get db "proj1" "/a" <> None);
      (* persistence across processes *)
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote db_path)
      in
      check "duck persistence across processes" (Sys.command cmd = 0);
      (* --db sqlite forcing *)
      Kv.set_backend (Some Kv.Sqlite);
      check "sqlite forcing hides duck pd, sqlite pd back"
        (Project_directory_store.get db "proj1" "/a" = None
        && Project_directory_store.get db "sproj" "/a" <> None);
      check "sqlite forcing space epoch is sqlite one"
        (Space_store.epoch_claim db "forced" = Some "epoch-3");
      check "sqlite forcing worktree is sqlite rows"
        (match Sqlite_store.worktree_list db ~project_id:"sproj" with
         | Ok [ e ] -> e.directory = "/w1"
         | _ -> false);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      exit (if !failures = 0 then 0 else 1)
