(* Phase 192: the daemon defaulting flip itself.
   No env (OPENCODE_DUCK_DAEMON unset/empty) now means
   [auto]: the phase-190 auto-start daemon is the
   default path for every wired family.
   OPENCODE_DUCK_DAEMON=off remains the embedded escape
   hatch; an explicit socket keeps phase 182-191
   semantics (unreachable = explicit error, no spawn,
   no fallback) and wins over the default; explicit
   [auto] is unchanged.  The phase-191 rehearsal switch
   OPENCODE_DUCK_DAEMON_DEFAULT is superseded: it no
   longer gates anything (1/0/yes/empty all leave the
   new default in place), kept only so old launch
   scripts setting it do not break.  Also re-verified
   on the default (no-env) path: multi-process
   concurrency (exactly one spawn, no lost writes),
   orphan-daemon identify reuse after the spawning
   parent is kill -9'd, duck stop cleanup + respawn
   readback, wrong-db refusal, restart reconnect.
   Synthetic data only (fake credential values). *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck192-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_for pred =
  let rec go n =
    if pred () then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let read_lines path =
  if not (Sys.file_exists path) then []
  else
    let ic = open_in path in
    Fun.protect
      ~finally:(fun () -> close_in ic)
      (fun () ->
        let rec go acc =
          match input_line ic with
          | line -> go (line :: acc)
          | exception End_of_file -> List.rev acc
        in
        go [])

let spawn_count path = List.length (read_lines path)

let pid_alive pid =
  match Unix.kill pid 0 with
  | () -> true
  | exception Unix.Unix_error (Unix.ESRCH, _, _) -> false
  | exception Unix.Unix_error _ -> true

(* Injected serve entry: fork a real daemon process and
   record its pid, one line per spawn (phase 190 shape). *)
let fork_hook count_file duck_file sock =
  match Unix.fork () with
  | 0 ->
      (try ignore (Unix.setsid ()) with Unix.Unix_error _ -> ());
      ignore
        (Duck_serve.serve ~db_path:duck_file ~socket_path:sock
           ~busy_timeout_ms:0 ~max_clients:max_int
           ~install_signal_handlers:true ());
      Unix._exit 0
  | pid ->
      let oc =
        open_out_gen [ Open_append; Open_creat ] 0o600 count_file
      in
      Printf.fprintf oc "%d\n" pid;
      close_out oc;
      Ok (Some pid)

let fake_key k = Credential.Key { key = k; metadata = None }

let set_env daemon default =
  Unix.putenv "OPENCODE_DUCK_DAEMON" daemon;
  Unix.putenv "OPENCODE_DUCK_DAEMON_DEFAULT" default;
  Duck_client.disconnect ()

let open_db path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error _ -> failwith ("open_store " ^ path)

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON_AUTO_TIMEOUT_MS" "";
  (* ---- switch resolution (Duck_client.socket) ---- *)
  let resolves daemon default want =
    set_env daemon default;
    Duck_client.socket () = want
  in
  check "resolve: no env = auto (flipped default)"
    (resolves "" "" (Some "auto"));
  check "resolve: DEFAULT=1 = auto (compat)"
    (resolves "" "1" (Some "auto"));
  check "resolve: DEFAULT=0 superseded, still auto"
    (resolves "" "0" (Some "auto"));
  check "resolve: DEFAULT=yes superseded, still auto"
    (resolves "" "yes" (Some "auto"));
  check "resolve: off = embedded escape" (resolves "off" "" None);
  check "resolve: off beats DEFAULT=1" (resolves "off" "1" None);
  check "resolve: explicit auto unchanged"
    (resolves "auto" "0" (Some "auto"));
  check "resolve: explicit socket wins over default"
    (resolves "/tmp/x192.sock" "1" (Some "/tmp/x192.sock"));
  (* ---- end to end on one store ---- *)
  let dir = tmpdir "main" in
  let store_path = Filename.concat dir "opencode.db" in
  let derived_sock = store_path ^ ".duck.sock" in
  let count_file = Filename.concat dir "spawns.log" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_file));
  set_env "off" "";
  let db = open_db store_path in
  Kv.set db "pre" (Json.String "embedded-seed");
  check "off embedded seed, no socket/spawn"
    (Kv.get db "pre" = Some (Json.String "embedded-seed")
    && not (Sys.file_exists derived_sock)
    && spawn_count count_file = 0);
  set_env "" "";
  Kv.set db "via" (Json.String "default-daemon");
  check "no env default auto-spawns daemon and kv set/get"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && Kv.get db "pre" = Some (Json.String "embedded-seed")
    && Sys.file_exists derived_sock
    && spawn_count count_file = 1);
  Duck_client.disconnect ();
  check "reconnect reuses default daemon, spawn unchanged"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && spawn_count count_file = 1);
  set_env (Filename.concat dir "nope.sock") "";
  check "explicit unreachable socket: miss, no spawn, no fallback"
    (Kv.get db "via" = None && spawn_count count_file = 1);
  set_env "auto" "";
  check "explicit auto reuses default daemon"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && spawn_count count_file = 1);
  Duck_client.disconnect ();
  check "duck stop cleans default daemon: socket gone"
    (Duck_client.stop_daemon store_path = Ok ()
    && not (Sys.file_exists derived_sock));
  set_env "" "";
  check "after duck stop, no-env default respawns, data read back"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && Sys.file_exists derived_sock
    && spawn_count count_file = 2);
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  check "owned daemon stops at cleanup, socket gone"
    (wait_for (fun () -> not (Sys.file_exists derived_sock)));
  set_env "off" "";
  check "off embedded readback of default-daemon writes, no respawn"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && not (Sys.file_exists derived_sock)
    && spawn_count count_file = 2);
  (* ---- wrong-db daemon on the derived socket ---- *)
  let dir_w = tmpdir "wrong" in
  let store_w = Filename.concat dir_w "opencode.db" in
  let sock_w = store_w ^ ".duck.sock" in
  let count_w = Filename.concat dir_w "spawns.log" in
  let other_duck = Filename.concat dir_w "other.db.duck" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_w));
  set_env "off" "";
  let db_w = open_db store_w in
  Kv.set db_w "seed" (Json.String "mine");
  let wrong_pid =
    match Unix.fork () with
    | 0 ->
        (try ignore (Unix.setsid ()) with Unix.Unix_error _ -> ());
        ignore
          (Duck_serve.serve ~db_path:other_duck
             ~socket_path:sock_w ~busy_timeout_ms:0
             ~max_clients:max_int ~install_signal_handlers:true ());
        Unix._exit 0
    | pid -> pid
  in
  ignore (wait_for (fun () -> Sys.file_exists sock_w));
  set_env "" "";
  check "no-env default refuses wrong-db daemon: miss, no spawn"
    (Kv.get db_w "seed" = None
    && spawn_count count_w = 0
    && pid_alive wrong_pid);
  check "duck stop refuses wrong-db daemon, leaves it alive"
    ((match Duck_client.stop_daemon store_w with
      | Error _ -> true
      | Ok () -> false)
    && pid_alive wrong_pid && Sys.file_exists sock_w);
  (try Unix.kill wrong_pid Sys.sigterm with Unix.Unix_error _ -> ());
  ignore (wait_for (fun () -> not (Sys.file_exists sock_w)));
  set_env "" "";
  check "wrong-db gone: no-env default spawns own daemon, reads seed"
    (Kv.get db_w "seed" = Some (Json.String "mine")
    && spawn_count count_w = 1);
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  ignore (wait_for (fun () -> not (Sys.file_exists sock_w)));
  (* ---- multi-process concurrent clients, no env ---- *)
  let dir_c = tmpdir "conc" in
  let store_c = Filename.concat dir_c "opencode.db" in
  let sock_c = store_c ^ ".duck.sock" in
  let count_c = Filename.concat dir_c "spawns.log" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_c));
  set_env "off" "";
  let db_c = open_db store_c in
  ignore
    (Sqlite_store.upsert_project db_c ~id:"prj192"
       ~worktree:dir_c ());
  Duck_client.disconnect ();
  let nproc = 6 and nkeys = 20 in
  let children =
    List.init nproc (fun i ->
        match Unix.fork () with
        | 0 ->
            ignore (Unix.alarm 60);
            Unix.putenv "OPENCODE_DUCK_DAEMON" "";
            Unix.putenv "OPENCODE_DUCK_DAEMON_DEFAULT" "";
            Duck_client.disconnect ();
            let ok =
              try
                let cdb = open_db store_c in
                for j = 0 to nkeys - 1 do
                  Kv.set cdb
                    (Printf.sprintf "proc%d-%d" i j)
                    (Json.Number (string_of_int (i * 100 + j)))
                done;
                let location =
                  { Sqlite_store.project_id = "prj192";
                    directory = dir_c; slug = "p192";
                    version = "2.5.1"; workspace_id = None;
                    path = None }
                in
                let session_ok =
                  match
                    Sqlite_store.create_session cdb
                      ~id:(Printf.sprintf "ses192-%d" i)
                      ~title:(Printf.sprintf "proc %d" i)
                      ~location ()
                  with
                  | Ok s -> s.Session.id = Printf.sprintf "ses192-%d" i
                  | Error _ -> false
                in
                let cred_ok =
                  match
                    Sqlite_store.credential_create cdb
                      ~id:(Printf.sprintf "cred192-%d" i)
                      ~integration_id:"fake-int"
                      (fake_key
                         (Printf.sprintf "fake-key-192-%d" i))
                  with
                  | Ok _ -> true
                  | Error _ -> false
                in
                let readback =
                  List.for_all
                    (fun j ->
                      Kv.get cdb (Printf.sprintf "proc%d-%d" i j)
                      = Some
                          (Json.Number
                             (string_of_int (i * 100 + j))))
                    (List.init nkeys Fun.id)
                in
                session_ok && cred_ok && readback
              with _ -> false
            in
            Unix._exit (if ok then 0 else 1)
        | pid -> pid)
  in
  let statuses =
    List.map
      (fun pid ->
        match Unix.waitpid [] pid with
        | _, Unix.WEXITED code -> code
        | _ -> -1)
      children
  in
  check "concurrent no-env children all succeed"
    (statuses = List.init nproc (fun _ -> 0));
  check "concurrent no-env spawns exactly one daemon"
    (spawn_count count_c = 1 && Sys.file_exists sock_c);
  set_env "" "";
  check "parent no-env reuses daemon, no kv write lost"
    (List.for_all
       (fun i ->
         List.for_all
           (fun j ->
             Kv.get db_c (Printf.sprintf "proc%d-%d" i j)
             = Some (Json.Number (string_of_int (i * 100 + j))))
           (List.init nkeys Fun.id))
       (List.init nproc Fun.id)
    && spawn_count count_c = 1);
  check "parent sees all concurrent sessions+credentials"
    (List.for_all
       (fun i ->
         (match
            Sqlite_store.get_session db_c
              (Printf.sprintf "ses192-%d" i)
          with
          | Ok (Some s) ->
              s.Session.title
              = Some (Printf.sprintf "proc %d" i)
          | _ -> false)
         &&
         match
           Sqlite_store.credential_get db_c
             (Printf.sprintf "cred192-%d" i)
         with
         | Ok (Some got) ->
             got.Credential.value
             = fake_key (Printf.sprintf "fake-key-192-%d" i)
         | _ -> false)
       (List.init nproc Fun.id));
  Duck_client.disconnect ();
  (match read_lines count_c with
   | [ pid ] ->
       (try Unix.kill (int_of_string pid) Sys.sigterm
        with Unix.Unix_error _ -> ())
   | _ -> ());
  ignore (wait_for (fun () -> not (Sys.file_exists sock_c)));
  set_env "off" "";
  check "off embedded readback after concurrent daemon stops"
    (Kv.get db_c "proc3-7" = Some (Json.Number "307")
    &&
    match Sqlite_store.get_session db_c "ses192-3" with
    | Ok (Some s) -> s.Session.title = Some "proc 3"
    | _ -> false);
  (* ---- orphan daemon on the default path ---- *)
  let dir_d = tmpdir "orphan" in
  let store_d = Filename.concat dir_d "opencode.db" in
  let sock_d = store_d ^ ".duck.sock" in
  let count_d = Filename.concat dir_d "spawns.log" in
  let ready_d = Filename.concat dir_d "ready" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_d));
  set_env "off" "";
  let db_d = open_db store_d in
  Duck_client.disconnect ();
  let parent_pid =
    match Unix.fork () with
    | 0 ->
        ignore (Unix.alarm 60);
        Unix.putenv "OPENCODE_DUCK_DAEMON" "";
        Unix.putenv "OPENCODE_DUCK_DAEMON_DEFAULT" "";
        Duck_client.disconnect ();
        let pdb = open_db store_d in
        Kv.set pdb "orphan" (Json.String "left-behind");
        let oc = open_out ready_d in
        output_string oc "ready\n";
        close_out oc;
        Unix.sleepf 30.0;
        Unix._exit 0
    | pid -> pid
  in
  ignore (wait_for (fun () -> Sys.file_exists ready_d));
  Unix.kill parent_pid Sys.sigkill;
  ignore (Unix.waitpid [] parent_pid);
  let daemon_pid =
    match read_lines count_d with
    | [ pid ] -> int_of_string pid
    | _ -> -1
  in
  check "kill -9 parent leaves orphan default daemon serving"
    (daemon_pid > 0 && pid_alive daemon_pid
    && Sys.file_exists sock_d);
  set_env "" "";
  check "next no-env client reuses orphan (identify, no respawn)"
    (Kv.get db_d "orphan" = Some (Json.String "left-behind")
    && spawn_count count_d = 1);
  Duck_client.disconnect ();
  check "duck stop cleans orphan: socket gone, daemon dead"
    (Duck_client.stop_daemon store_d = Ok ()
    && not (Sys.file_exists sock_d)
    && (daemon_pid <= 0
       || wait_for (fun () -> not (pid_alive daemon_pid))));
  set_env "" "";
  check "after orphan cleanup no-env respawns, data read back"
    (Kv.get db_d "orphan" = Some (Json.String "left-behind")
    && spawn_count count_d = 2);
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  ignore (wait_for (fun () -> not (Sys.file_exists sock_d)));
  check "duck stop with no daemon is explicit error"
    (match Duck_client.stop_daemon store_d with
     | Error _ -> true
     | Ok () -> false);
  set_env "off" "";
  Printf.printf "phase192: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
