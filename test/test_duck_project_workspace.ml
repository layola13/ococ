(* Standalone test for project/workspace duck wiring (phase 10).

   Build:
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml lib/message.ml \
       lib/duck_db.ml .tmp-build/sqlite_store.ml \
       lib/duck_backend.ml lib/kv.ml lib/permission_saved.ml \
       lib/project_store.ml lib/workspace_store.ml \
       test/test_duck_project_workspace.ml \
       -o .tmp-build/test_duck_project_workspace
   Run: .tmp-build/test_duck_project_workspace

   Covers: default sqlite project ensure/full-import/commands/
   all/remove and workspace upsert/touch/remove (stub), duck
   project ensure insert-ignore/upsert conflict semantics/
   full-row import/commands/all, duck workspace upsert keeping
   created_at/touch/remove, table bound 32, shared-file
   coexistence with kv+permission (no clobber), persistence
   across processes, --db sqlite forcing.  The Sqlite_store
   upsert_project/get_project dispatch cannot compile standalone
   (full library pins OCaml 4.14); it calls the Duck_db
   project_upsert/project_get helpers exercised here. *)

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
      ("duck_project_workspace_test_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let ws id provider binding created last =
  { Duck_db.ws_id = id; ws_provider = provider; ws_binding = binding;
    ws_created_at = created; ws_last_used_at = last }

let verify_mode db_path =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  let project = Project_store.get db "proj1" in
  let workspace = Workspace_store.get db "ws1" in
  let kv = Kv.get db "shared" in
  let perms = Permission_saved.list db "proj1" in
  match (project, workspace, kv, perms) with
  | ( Some { Duck_db.pr_worktree = "/work/one"; pr_vcs = Some "git";
             pr_commands = Some "{\"start\":\"make\"}"; _ },
      Some { Duck_db.ws_provider = "local2"; ws_created_at = 100L; _ },
      Some _, [ _ ] ) ->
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
      (* default sqlite paths via stub *)
      Kv.set_backend None;
      Project_store.ensure db ~id:"sproj" ~worktree:"/work/sqlite";
      Project_store.ensure db ~id:"sproj" ~worktree:"/work/other";
      check "sqlite project ensure insert-ignore"
        (match Project_store.get db "sproj" with
         | Some r -> r.Duck_db.pr_worktree = "/work/sqlite"
         | None -> false);
      ignore
        (Project_store.insert_ignore_full db ~id:(Some "sfull")
           ~worktree:(Some "/work/full") ~vcs:(Some "git")
           ~name:(Some "Full") ~icon_url:(Some "i")
           ~icon_url_override:(Some "io") ~icon_color:(Some "red")
           ~time_created:(Some "111") ~time_updated:(Some "222")
           ~time_initialized:(Some "333") ~time_active:(Some "222")
           ~sandboxes:(Some "[\"/sb\"]")
           ~commands:(Some "{\"start\":\"run\"}"));
      check "sqlite project full import + commands"
        (Project_store.commands db "sfull" = Some "{\"start\":\"run\"}"
        && (match Project_store.get db "sfull" with
            | Some r ->
                r.pr_name = Some "Full" && r.pr_created = 111L
                && r.pr_sandboxes = "[\"/sb\"]"
            | None -> false));
      check "sqlite project all"
        (List.sort compare (Project_store.all_id_worktree db)
         = [ ("sfull", "/work/full"); ("sproj", "/work/sqlite") ]);
      Workspace_store.upsert db (ws "sws" "local" (Some "b1") 100L 200L);
      Workspace_store.upsert db (ws "sws" "remote" None 999L 300L);
      check "sqlite workspace upsert keeps created_at"
        (match Workspace_store.get db "sws" with
         | Some r ->
             r.ws_provider = "remote" && r.ws_binding = None
             && r.ws_created_at = 100L && r.ws_last_used_at = 300L
         | None -> false);
      Workspace_store.touch db "sws";
      check "sqlite workspace touch"
        (match Workspace_store.get db "sws" with
         | Some r -> r.ws_last_used_at > 300L
         | None -> false);
      Workspace_store.remove db "sws";
      check "sqlite workspace remove"
        (Workspace_store.get db "sws" = None
        && Workspace_store.all db = []);
      Project_store.remove db "sproj";
      check "sqlite project remove"
        (Project_store.get db "sproj" = None);
      check "no duck file on sqlite path"
        (not (Sys.file_exists (db_path ^ ".duck")));
      (* table bound widened to 32 (phase 10) *)
      let bound_db = Duck_db.open_db () in
      let rec make_tables n =
        if n = 0 then Ok ()
        else
          match
            Duck_db.create_table bound_db
              ("t" ^ string_of_int n) [ "id" ]
          with
          | Ok () -> make_tables (n - 1)
          | Error _ as e -> e
      in
      check "table bound 32 accepted" (make_tables 32 = Ok ());
      check "table bound 33 rejected"
        (match Duck_db.create_table bound_db "t33" [ "id" ] with
         | Error _ -> true
         | Ok () -> false);
      (* duck paths, shared file with kv + permission *)
      Kv.set_backend (Some Kv.Duck);
      Kv.set db "shared" (Json.String "v1");
      Permission_saved.insert_ignore db
        { Duck_db.p_id = "p1"; p_project_id = "proj1";
          p_action = "bash"; p_resource = "ls *"; p_created = 10L;
          p_updated = 10L };
      Project_store.ensure db ~id:"proj1" ~worktree:"/work/one";
      Project_store.ensure db ~id:"proj1" ~worktree:"/work/two";
      check "duck project ensure insert-ignore"
        (match Project_store.get db "proj1" with
         | Some r ->
             r.pr_worktree = "/work/one" && r.pr_active = 0L
             && r.pr_sandboxes = "[]"
         | None -> false);
      (* upsert_project conflict semantics at the Duck_db layer
         Sqlite_store dispatches to *)
      ignore
        (Duck_backend.with_duck "project" db.Sqlite_store.path
           db.Sqlite_store.duck_token (fun state ->
             match
               Duck_db.project_upsert state.duck ~id:"proj1"
                 ~worktree:"/work/changed" ~vcs:(Some "git")
                 ~name:(Some "Renamed") ~now_ms:5000L
             with
             | Ok () -> Duck_backend.persist "project" state
             | Error _ -> ()));
      check "duck project upsert updates vcs only"
        (match Project_store.get db "proj1" with
         | Some r ->
             r.pr_worktree = "/work/one" && r.pr_vcs = Some "git"
             && r.pr_name = None && r.pr_updated = 5000L
         | None -> false);
      ignore
        (Project_store.insert_ignore_full db ~id:(Some "proj1")
           ~worktree:(Some "/work/dup") ~vcs:(Some "hg")
           ~name:(Some "Dup") ~icon_url:None ~icon_url_override:None
           ~icon_color:None ~time_created:(Some "1")
           ~time_updated:(Some "2") ~time_initialized:None
           ~time_active:(Some "2") ~sandboxes:(Some "[]")
           ~commands:(Some "{\"start\":\"make\"}"));
      check "duck project full import insert-ignore"
        (match Project_store.get db "proj1" with
         | Some r -> r.pr_worktree = "/work/one" && r.pr_commands = None
         | None -> false);
      ignore
        (Project_store.insert_ignore_full db ~id:(Some "proj2")
           ~worktree:(Some "/work/two") ~vcs:None ~name:None
           ~icon_url:None ~icon_url_override:None ~icon_color:None
           ~time_created:(Some "10") ~time_updated:(Some "20")
           ~time_initialized:None ~time_active:(Some "20")
           ~sandboxes:None ~commands:(Some "{\"start\":\"make\"}"));
      check "duck project commands"
        (Project_store.commands db "proj2" = Some "{\"start\":\"make\"}");
      (* give proj1 the commands the cross-process check reads *)
      ignore
        (Duck_backend.with_duck "project" db.Sqlite_store.path
           db.Sqlite_store.duck_token (fun state ->
             match Duck_db.project_get state.duck "proj1" with
             | Some r -> (
                 match
                   Duck_db.project_delete state.duck "proj1"
                 with
                 | Ok _ -> (
                     match
                       Duck_db.project_insert_ignore state.duck
                         { r with
                           pr_commands = Some "{\"start\":\"make\"}" }
                     with
                     | Ok () -> Duck_backend.persist "project" state
                     | Error _ -> ())
                 | Error _ -> ())
             | None -> ()));
      check "duck project all order"
        (Project_store.all_id_worktree db
         = [ ("proj2", "/work/two"); ("proj1", "/work/one") ]);
      Workspace_store.upsert db (ws "ws1" "local" (Some "b1") 100L 200L);
      Workspace_store.upsert db (ws "ws1" "local2" None 999L 300L);
      Workspace_store.upsert db (ws "ws2" "remote" (Some "b2") 100L 200L);
      check "duck workspace upsert keeps created_at"
        (match Workspace_store.get db "ws1" with
         | Some r ->
             r.ws_provider = "local2" && r.ws_binding = None
             && r.ws_created_at = 100L && r.ws_last_used_at = 300L
         | None -> false);
      check "duck workspace all"
        (List.map (fun r -> r.Duck_db.ws_id) (Workspace_store.all db)
         = [ "ws1"; "ws2" ]);
      Workspace_store.touch db "ws2";
      check "duck workspace touch"
        (match Workspace_store.get db "ws2" with
         | Some r -> r.ws_last_used_at > 200L
         | None -> false);
      Workspace_store.remove db "ws2";
      check "duck workspace remove"
        (Workspace_store.get db "ws2" = None);
      check "shared file kv+permission coexist"
        (Kv.get db "shared" <> None
        && List.length (Permission_saved.list db "proj1") = 1);
      (* persistence across processes *)
      let cmd =
        Printf.sprintf "%s verify %s" (Filename.quote Sys.argv.(0))
          (Filename.quote db_path)
      in
      check "duck persistence across processes" (Sys.command cmd = 0);
      (* --db sqlite forcing: duck rows invisible, sqlite rows back *)
      Kv.set_backend (Some Kv.Sqlite);
      check "sqlite forcing hides duck project"
        (Project_store.get db "proj1" = None
        && Project_store.get db "sfull" <> None);
      check "sqlite forcing hides duck workspace"
        (Workspace_store.get db "ws1" = None);
      Printf.printf "%d/%d ok\n" (!total - !failures) !total;
      exit (if !failures = 0 then 0 else 1)
