(* cherry27-4: upstream 2.7 normalized Git project IDs
   (#75880/#77079, project.ts parseRemote/remoteParts + legacy
   adoption in persist). Mixed-case remotes on case-insensitive
   hosts and userless SCP remotes share one project ID; stored
   sessions/automations/permissions/artifacts under the legacy
   ID move to the normalized ID, never hidden or dropped. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("cherry27-project-id: " ^ name)

let sh command =
  if Sys.command command <> 0 then failwith ("cherry27-project-id sh: " ^ command)

let norm value = Project_id.normalize_remote value

let () =
  let demo = Some "github.com/exampleorg/demorepo" in
  (* https/ssh/scp, user present/absent, case, .git, ports *)
  check "https mixed" (norm "https://github.com/ExampleOrg/DemoRepo.git" = demo);
  check "https lower" (norm "https://github.com/exampleorg/demorepo" = demo);
  check "https host+scheme case"
    (norm "HTTPS://GitHub.COM/ExampleOrg/DemoRepo.GIT" = demo);
  check "https port" (norm "https://github.com:443/ExampleOrg/DemoRepo.git" = demo);
  check "https userinfo"
    (norm "https://user:secret@github.com/ExampleOrg/DemoRepo.git" = demo);
  check "https trailing slash"
    (norm "https://github.com/ExampleOrg/DemoRepo.git/" = demo);
  check "ssh url" (norm "ssh://git@github.com/ExampleOrg/DemoRepo.git" = demo);
  check "ssh url port"
    (norm "ssh://git@github.com:22/ExampleOrg/DemoRepo.git" = demo);
  check "git url" (norm "git://github.com/ExampleOrg/DemoRepo.git" = demo);
  check "scp user" (norm "git@github.com:ExampleOrg/DemoRepo.git" = demo);
  check "scp other user" (norm "alice@github.com:ExampleOrg/DemoRepo" = demo);
  check "scp userless" (norm "github.com:ExampleOrg/DemoRepo.git" = demo);
  check "scp host case" (norm "GitHub.com:ExampleOrg/DemoRepo.git" = demo);
  check "scp leading slash path"
    (norm "git@github.com:/ExampleOrg/DemoRepo.git" = demo);
  (* upstream hands-on vector: all four forms, one ID *)
  check "demo id vector"
    (Project_id.sha1_hex "git-remote:github.com/exampleorg/demorepo"
     = "1871f0f757bf86bde2a1d32f52b91e6b66fa13ec");
  (* case-insensitive host set *)
  check "gitlab nested"
    (norm "git@gitlab.com:Group/Sub/Repo.git" = Some "gitlab.com/group/sub/repo");
  check "bitbucket"
    (norm "https://bitbucket.org/Team/Repo.git" = Some "bitbucket.org/team/repo");
  check "azure"
    (norm "https://dev.azure.com/Org/Project/_git/Repo"
     = Some "dev.azure.com/org/project/_git/repo");
  check "azure ssh"
    (norm "git@ssh.dev.azure.com:v3/Org/Project/Repo"
     = Some "ssh.dev.azure.com/v3/org/project/repo");
  check "vs ssh"
    (norm "Org@vs-ssh.visualstudio.com:v3/Org/Project/Repo"
     = Some "vs-ssh.visualstudio.com/v3/org/project/repo");
  (* self-hosted: path case is significant, .GIT not stripped *)
  check "self-hosted case kept"
    (norm "https://git.example.com/Team/App.git"
     = Some "git.example.com/Team/App");
  check "self-hosted .GIT kept"
    (norm "git@git.example.com:Team/App.GIT"
     = Some "git.example.com/Team/App.GIT");
  check "self-hosted scp userless"
    (norm "git.example.com:Team/App.git" = Some "git.example.com/Team/App");
  check "ipv6 ssh port"
    (norm "ssh://git@[::1]:2222/Team/App.git" = Some "::1/Team/App");
  (* non-remotes *)
  check "file url" (norm "file:///tmp/repo" = None);
  check "file url upper" (norm "FILE://host/tmp/repo" = None);
  check "file scp-like" (norm "file:/tmp/repo" = None);
  check "windows drive" (norm "C:\\repo" = None);
  check "windows drive slash" (norm "C:/repo" = None);
  check "bare path" (norm "owner/repo" = None);
  check "empty" (norm "  " = None);
  check "host only" (norm "https://github.com/" = None);
  check "dotgit only" (norm "https://github.com/.git" = None);

  (* --- real repos: resolve + legacy candidates --- *)
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "cherry27-projid-%d" (Unix.getpid ()))
  in
  sh (Printf.sprintf "rm -rf %s && mkdir -p %s" (Filename.quote base)
        (Filename.quote base));
  let make_repo name origin =
    let dir = Filename.concat base name in
    sh
      (Printf.sprintf
         "git init -q %s && git -C %s config user.email a@b.c && \
          git -C %s config user.name a && echo x > %s/f.txt && \
          git -C %s add . && git -C %s commit -qm init && \
          git -C %s remote add origin %s"
         (Filename.quote dir) (Filename.quote dir) (Filename.quote dir)
         (Filename.quote dir) (Filename.quote dir) (Filename.quote dir)
         (Filename.quote dir) (Filename.quote origin));
    Unix.realpath dir
  in
  let root_commit dir =
    let ic =
      Unix.open_process_in
        (Printf.sprintf "git -C %s rev-list --max-parents=0 HEAD"
           (Filename.quote dir))
    in
    let line = String.trim (input_line ic) in
    ignore (Unix.close_process_in ic);
    line
  in
  let new_id = "1871f0f757bf86bde2a1d32f52b91e6b66fa13ec" in
  let mixed_id =
    Project_id.sha1_hex "git-remote:github.com/ExampleOrg/DemoRepo"
  in
  let repo_a = make_repo "a" "https://github.com/ExampleOrg/DemoRepo.git" in
  check "resolve mixed https" (Project_id.resolve repo_a = new_id);
  check "legacy mixed https" (Project_id.legacy_ids repo_a = [ mixed_id ]);
  let repo_b = make_repo "b" "github.com:ExampleOrg/DemoRepo.git" in
  check "resolve userless scp" (Project_id.resolve repo_b = new_id);
  check "legacy userless scp root+mixed"
    (List.sort compare (Project_id.legacy_ids repo_b)
     = List.sort compare [ root_commit repo_b; mixed_id ]);
  let repo_c = make_repo "c" "git@git.example.com:Team/App.git" in
  check "resolve self-hosted case"
    (Project_id.resolve repo_c
     = Project_id.sha1_hex "git-remote:git.example.com/Team/App");
  check "legacy self-hosted none" (Project_id.legacy_ids repo_c = []);
  let repo_d = make_repo "d" "https://github.com/exampleorg/demorepo.git" in
  check "resolve lower" (Project_id.resolve repo_d = new_id);
  check "legacy lower none" (Project_id.legacy_ids repo_d = []);

  (* --- stored-data adoption on project persist --- *)
  let data = Filename.concat base "data" in
  sh (Printf.sprintf "mkdir -p %s" (Filename.quote data));
  Unix.putenv "XDG_DATA_HOME" data;
  Unix.putenv "XDG_CONFIG_HOME" (Filename.concat base "config");
  let overlay_legacy =
    Filename.concat
      (Filename.concat
         (Filename.concat base "config/opencode/project") mixed_id)
      "opencode.json"
  in
  sh
    (Printf.sprintf "mkdir -p %s && echo '{}' > %s"
       (Filename.quote (Filename.dirname overlay_legacy))
       (Filename.quote overlay_legacy));
  (* snapshot store under the legacy ID, md5(worktree) key *)
  let snap_key = Digest.to_hex (Digest.string repo_a) in
  let snap_legacy =
    Filename.concat
      (Filename.concat (Filename.concat data "opencode/snapshot") mixed_id)
      snap_key
  in
  sh
    (Printf.sprintf "mkdir -p %s && echo tree > %s/marker"
       (Filename.quote snap_legacy) (Filename.quote snap_legacy));
  let db_path = Filename.concat base "opencode.db" in
  let db =
    match Sqlite_store.open_store db_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  let exec sql =
    match Sqlite_store.exec db sql with
    | Ok _ -> ()
    | Error _ -> failwith ("exec: " ^ sql)
  in
  let query1 sql =
    (* Sqlite_store.query takes columns + a FROM... tail; split
       the SELECT <expr> AS v FROM ... spelling used below. *)
    let marker = " AS v FROM " in
    let rec find i =
      if i + String.length marker > String.length sql then
        failwith ("query shape: " ^ sql)
      else if String.sub sql i (String.length marker) = marker then i
      else find (i + 1)
    in
    let at = find 0 in
    let expr = String.sub sql 7 (at - 7) in
    let rest =
      "FROM "
      ^ String.sub sql (at + String.length marker)
          (String.length sql - at - String.length marker)
    in
    match Sqlite_store.query db [ expr ] rest with
    | Ok ([ Some v ] :: _) -> v
    | Ok _ -> ""
    | Error _ -> failwith ("query: " ^ sql)
  in
  let q = Sqlite_store.sql_text in
  (* legacy project row with metadata + every project-keyed row *)
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, vcs, name, icon_url, \
        icon_color, commands, sandboxes, time_created, time_updated, \
        time_active) VALUES (%s, %s, 'git', 'Demo', 'http://i', 'red', \
        '{\"start\":\"make\"}', '[\"/sb\"]', 111, 222, 333);"
       (q mixed_id) (q repo_a));
  exec
    (Printf.sprintf
       "INSERT INTO session_v2 (id, project_id, slug, directory, title, \
        version, time_created, time_updated) VALUES ('ses_1', %s, 's', \
        %s, 'old chat', '2.6.6', 1, 2);"
       (q mixed_id) (q repo_a));
  exec
    (Printf.sprintf
       "INSERT INTO automation (id, project_id, directory, name, trigger, \
        tz, action, time_created, time_updated) VALUES ('aut_1', %s, %s, \
        'nightly', '{}', 'UTC', '{}', 1, 2);"
       (q mixed_id) (q repo_a));
  exec
    (Printf.sprintf
       "INSERT INTO artifact (id, project_id, directory, provider, title, \
        entry, url, time_created, time_updated) VALUES ('art_1', %s, %s, \
        'local', 'site', 'index.html', 'http://x', 1, 2);"
       (q mixed_id) (q repo_a));
  exec
    (Printf.sprintf
       "INSERT INTO permission (id, project_id, action, resource, \
        time_created, time_updated) VALUES ('per_1', %s, 'bash', 'ls', 1, \
        42), ('per_2', %s, 'edit', 'src', 1, 43);"
       (q mixed_id) (q mixed_id));
  exec
    (Printf.sprintf
       "INSERT INTO env_secret (id, name, scope, scope_key, project_id, \
        value, time_created, time_updated) VALUES ('sec_1', 'TOKEN', \
        'project', %s, %s, 'v', 1, 2);"
       (q ("project:" ^ mixed_id)) (q mixed_id));
  exec
    (Printf.sprintf
       "INSERT INTO worktree (project_id, directory, time_created) \
        VALUES (%s, %s, 1);"
       (q mixed_id) (q repo_a));
  exec
    (Printf.sprintf
       "INSERT INTO project_directory (project_id, directory, \
        time_created) VALUES (%s, %s, 1);"
       (q mixed_id) (q repo_a));
  (* new ID already exists with a conflicting permission rule *)
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, vcs, time_created, \
        time_updated, time_active, sandboxes) VALUES (%s, %s, 'git', \
        999, 999, 999, '[]');"
       (q new_id) (q repo_a));
  exec
    (Printf.sprintf
       "INSERT INTO permission (id, project_id, action, resource, \
        time_created, time_updated) VALUES ('per_new', %s, 'bash', 'ls', \
        5, 50);"
       (q new_id));
  (* persist the normalized project (location activation path) *)
  (match
     Sqlite_store.upsert_project db ~id:new_id ~worktree:repo_a ~vcs:"git" ()
   with
   | Ok () -> ()
   | Error _ -> failwith "upsert new");
  check "session moved"
    (query1 "SELECT project_id AS v FROM session_v2 WHERE id='ses_1'" = new_id);
  check "automation moved"
    (query1 "SELECT project_id AS v FROM automation WHERE id='aut_1'" = new_id);
  check "artifact moved"
    (query1 "SELECT project_id AS v FROM artifact WHERE id='art_1'" = new_id);
  check "env_secret moved"
    (query1 "SELECT project_id AS v FROM env_secret WHERE id='sec_1'" = new_id);
  check "env_secret scope_key moved"
    (query1 "SELECT scope_key AS v FROM env_secret WHERE id='sec_1'"
     = "project:" ^ new_id);
  check "worktree moved"
    (query1
       (Printf.sprintf "SELECT project_id AS v FROM worktree WHERE directory=%s"
          (q repo_a))
     = new_id);
  check "project_directory moved"
    (query1
       (Printf.sprintf
          "SELECT project_id AS v FROM project_directory WHERE directory=%s"
          (q repo_a))
     = new_id);
  check "permission non-conflict moved, time kept"
    (query1 "SELECT project_id || ':' || time_updated AS v FROM permission \
             WHERE id='per_2'"
     = new_id ^ ":43");
  check "permission conflict: new rule kept, legacy dup gone"
    (query1
       "SELECT count(*) AS v FROM permission WHERE action='bash' AND \
        resource='ls'"
     = "1"
     && query1 "SELECT id AS v FROM permission WHERE action='bash'" = "per_new");
  check "legacy row archived, not deleted"
    (query1
       (Printf.sprintf
          "SELECT CASE WHEN time_archived IS NULL THEN 'no' ELSE 'yes' END \
           AS v FROM project WHERE id=%s"
          (q mixed_id))
     = "yes");
  check "snapshot store moved"
    (Sys.file_exists
       (Filename.concat
          (Filename.concat
             (Filename.concat
                (Filename.concat data "opencode/snapshot") new_id)
             snap_key)
          "marker")
     && not (Sys.file_exists snap_legacy));
  check "config overlay moved"
    (Sys.file_exists
       (Filename.concat
          (Filename.concat
             (Filename.concat base "config/opencode/project") new_id)
          "opencode.json")
     && not (Sys.file_exists overlay_legacy));
  (* idempotent: revoke moved rule, persist again, no resurrection *)
  exec "DELETE FROM permission WHERE id='per_2';";
  (match
     Sqlite_store.upsert_project db ~id:new_id ~worktree:repo_a ~vcs:"git" ()
   with
   | Ok () -> ()
   | Error _ -> failwith "upsert again");
  check "revoked rule stays gone"
    (query1 "SELECT count(*) AS v FROM permission WHERE id='per_2'" = "0");
  check "session still on new id after re-persist"
    (query1 "SELECT project_id AS v FROM session_v2 WHERE id='ses_1'" = new_id);

  (* fresh normalized row adopts legacy metadata (name/icon/commands/
     sandboxes/times), root-commit legacy from a userless-SCP repo *)
  let root_b = root_commit repo_b in
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, vcs, name, commands, \
        sandboxes, time_created, time_updated, time_active) VALUES (%s, \
        %s, 'git', 'RootDemo', '{\"start\":\"run\"}', '[]', 10, 20, 30);"
       (q root_b) (q repo_b));
  exec
    (Printf.sprintf
       "INSERT INTO session_v2 (id, project_id, slug, directory, title, \
        version, time_created, time_updated) VALUES ('ses_2', %s, 's', \
        %s, 'scp chat', '2.6.6', 1, 2);"
       (q root_b) (q repo_b));
  (* a second clone spelling: same new ID, metadata already on new
     row from repo_a adoption must not be clobbered *)
  (match
     Sqlite_store.upsert_project db ~id:new_id ~worktree:repo_b ~vcs:"git" ()
   with
   | Ok () -> ()
   | Error _ -> failwith "upsert repo_b");
  check "root-commit session moved"
    (query1 "SELECT project_id AS v FROM session_v2 WHERE id='ses_2'" = new_id);
  check "root-commit legacy archived"
    (query1
       (Printf.sprintf
          "SELECT CASE WHEN time_archived IS NULL THEN 'no' ELSE 'yes' END \
           AS v FROM project WHERE id=%s"
          (q root_b))
     = "yes");
  (* fresh normalized row (no pre-existing new row) adopts the
     legacy row's metadata and times *)
  let repo_e = make_repo "e" "git@gitlab.com:Group/Repo.git" in
  let new_e = Project_id.sha1_hex "git-remote:gitlab.com/group/repo" in
  let legacy_e = Project_id.sha1_hex "git-remote:gitlab.com/Group/Repo" in
  check "resolve gitlab mixed" (Project_id.resolve repo_e = new_e);
  exec
    (Printf.sprintf
       "INSERT INTO project (id, worktree, vcs, name, icon_url, \
        icon_url_override, icon_color, commands, sandboxes, \
        time_created, time_updated, time_active) VALUES (%s, %s, 'git', \
        'GL', 'http://i', 'http://o', 'blue', '{\"start\":\"go\"}', \
        '[\"/sb2\"]', 11, 22, 33);"
       (q legacy_e) (q repo_e));
  (match
     Sqlite_store.upsert_project db ~id:new_e ~worktree:repo_e ~vcs:"git" ()
   with
   | Ok () -> ()
   | Error _ -> failwith "upsert repo_e");
  check "fresh row adopts legacy metadata"
    (query1
       (Printf.sprintf
          "SELECT name || ':' || icon_color || ':' || commands || ':' || \
           sandboxes || ':' || time_created || ':' || time_active AS v \
           FROM project WHERE id=%s"
          (q new_e))
     = "GL:blue:{\"start\":\"go\"}:[\"/sb2\"]:11:33");
  Sqlite_store.close db;

  (* adoption at store open, before any session load: a legacy
     session is already on the normalized ID when the store
     opens in that checkout *)
  let db2_path = Filename.concat base "opencode2.db" in
  let db2 =
    match Sqlite_store.open_store db2_path with
    | Ok db -> db
    | Error _ -> failwith "open_store2"
  in
  let exec2 sql =
    match Sqlite_store.exec db2 sql with
    | Ok _ -> ()
    | Error _ -> failwith ("exec2: " ^ sql)
  in
  exec2
    (Printf.sprintf
       "INSERT INTO project (id, worktree, vcs, time_created, \
        time_updated, time_active, sandboxes) VALUES (%s, %s, 'git', 1, \
        2, 3, '[]');"
       (q legacy_e) (q repo_e));
  exec2
    (Printf.sprintf
       "INSERT INTO session_v2 (id, project_id, slug, directory, title, \
        version, time_created, time_updated) VALUES ('ses_3', %s, 's', \
        %s, 'gl chat', '2.6.6', 1, 2);"
       (q legacy_e) (q repo_e));
  Sqlite_store.close db2;
  (match
     Store_wiring.open_store
       ~location:(Store_wiring.default_location repo_e)
       db2_path
   with
   | Error _ -> failwith "store_wiring open"
   | Ok store ->
       (match
          Sqlite_store.query (Store_wiring.db store) [ "project_id" ]
            "FROM session_v2 WHERE id = 'ses_3'"
        with
        | Ok ([ Some v ] :: _) ->
            check "store-open adoption" (v = new_e)
        | _ -> failwith "store-open query");
       Store_wiring.close store);
  print_endline "test_cherry27_project_id ok"
