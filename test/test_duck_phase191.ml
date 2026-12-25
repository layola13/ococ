(* Phase 191: daemon defaulting switch rehearsal.
   OPENCODE_DUCK_DAEMON_DEFAULT=1 makes an unset/empty
   OPENCODE_DUCK_DAEMON behave as [auto] (phase 190
   auto-start); OPENCODE_DUCK_DAEMON=off forces embedded
   even under DEFAULT=1; explicit socket/auto keep their
   phase 182-190 semantics and win over DEFAULT; any
   DEFAULT value other than exactly [1] does not enable.
   No env at all then still meant embedded: this was
   the rehearsal switch, not the flip itself.  Phase
   192 flips the default (unset/empty = auto, DEFAULT
   superseded/inert); the resolution and embedded
   sections below are updated to that口径, counts
   unchanged, daemon sections unchanged.
   Also: multi-process concurrent ococ clients under
   DEFAULT=1 (one daemon, no lost writes) and orphan
   daemon reuse after the spawning parent is kill -9'd,
   with an identify-checked cleanup path.  Synthetic
   data only (fake credential values). *)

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
      (Printf.sprintf "duck191-%s-%d" label (Unix.getpid ()))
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
  check "resolve: no env = auto (phase192 flip)"
    (resolves "" "" (Some "auto"));
  check "resolve: DEFAULT=1 = auto"
    (resolves "" "1" (Some "auto"));
  check "resolve: off beats DEFAULT=1"
    (resolves "off" "1" None);
  check "resolve: off alone = embedded" (resolves "off" "" None);
  check "resolve: explicit auto beats DEFAULT=0"
    (resolves "auto" "0" (Some "auto"));
  check "resolve: explicit socket beats DEFAULT=1"
    (resolves "/tmp/x191.sock" "1" (Some "/tmp/x191.sock"));
  check "resolve: DEFAULT=0 superseded (phase192)"
    (resolves "" "0" (Some "auto"));
  check "resolve: DEFAULT=yes superseded (phase192)"
    (resolves "" "yes" (Some "auto"));
  (* ---- end to end on one store ---- *)
  let dir = tmpdir "main" in
  let store_path = Filename.concat dir "opencode.db" in
  let derived_sock = store_path ^ ".duck.sock" in
  let count_file = Filename.concat dir "spawns.log" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_file));
  set_env "off" ""; (* phase192: unset is auto now *)
  let db = open_db store_path in
  Kv.set db "pre" (Json.String "embedded");
  check "off embedded, no socket/spawn (phase192 pin)"
    (Kv.get db "pre" = Some (Json.String "embedded")
    && not (Sys.file_exists derived_sock)
    && spawn_count count_file = 0);
  set_env "off" "0";
  Kv.set db "pre0" (Json.String "embedded0");
  check "off+DEFAULT=0 embedded, no socket/spawn"
    (Kv.get db "pre0" = Some (Json.String "embedded0")
    && not (Sys.file_exists derived_sock)
    && spawn_count count_file = 0);
  set_env "" "1";
  Kv.set db "via" (Json.String "default-daemon");
  check "DEFAULT=1 auto-spawns daemon and kv set/get"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && Kv.get db "pre" = Some (Json.String "embedded")
    && Sys.file_exists derived_sock
    && spawn_count count_file = 1);
  set_env (Filename.concat dir "nope.sock") "1";
  check "explicit unreachable socket beats DEFAULT=1: miss, no spawn"
    (Kv.get db "via" = None && spawn_count count_file = 1);
  set_env "auto" "0";
  check "explicit auto beats DEFAULT=0: reuses daemon"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && spawn_count count_file = 1);
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  check "owned daemon stops, socket cleaned"
    (wait_for (fun () -> not (Sys.file_exists derived_sock)));
  set_env "off" "1";
  check "off+DEFAULT=1 embedded readback, no respawn"
    (Kv.get db "via" = Some (Json.String "default-daemon")
    && not (Sys.file_exists derived_sock)
    && spawn_count count_file = 1);
  (* ---- off first, then DEFAULT=1 takes over ---- *)
  let dir_b = tmpdir "off" in
  let store_b = Filename.concat dir_b "opencode.db" in
  let sock_b = store_b ^ ".duck.sock" in
  let count_b = Filename.concat dir_b "spawns.log" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_b));
  set_env "off" "1";
  let db_b = open_db store_b in
  Kv.set db_b "offkey" (Json.String "written-embedded");
  check "off+DEFAULT=1 writes embedded, no socket/spawn"
    (Kv.get db_b "offkey" = Some (Json.String "written-embedded")
    && not (Sys.file_exists sock_b)
    && spawn_count count_b = 0);
  set_env "" "1";
  check "dropping off: DEFAULT=1 spawns, reads embedded seed"
    (Kv.get db_b "offkey" = Some (Json.String "written-embedded")
    && Sys.file_exists sock_b
    && spawn_count count_b = 1);
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  ignore (wait_for (fun () -> not (Sys.file_exists sock_b)));
  (* ---- multi-process concurrent clients under DEFAULT=1 ---- *)
  let dir_c = tmpdir "conc" in
  let store_c = Filename.concat dir_c "opencode.db" in
  let sock_c = store_c ^ ".duck.sock" in
  let count_c = Filename.concat dir_c "spawns.log" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_c));
  set_env "off" ""; (* phase192 seed pin *)
  let db_c = open_db store_c in
  ignore
    (Sqlite_store.upsert_project db_c ~id:"prj191"
       ~worktree:dir_c ());
  Duck_client.disconnect ();
  let nproc = 6 and nkeys = 20 in
  let children =
    List.init nproc (fun i ->
        match Unix.fork () with
        | 0 ->
            ignore (Unix.alarm 60);
            Unix.putenv "OPENCODE_DUCK_DAEMON" "";
            Unix.putenv "OPENCODE_DUCK_DAEMON_DEFAULT" "1";
            let ok =
              try
                let cdb = open_db store_c in
                for j = 0 to nkeys - 1 do
                  Kv.set cdb
                    (Printf.sprintf "proc%d-%d" i j)
                    (Json.Number (string_of_int (i * 100 + j)))
                done;
                let location =
                  { Sqlite_store.project_id = "prj191";
                    directory = dir_c; slug = "p191";
                    version = "2.5.1"; workspace_id = None;
                    path = None }
                in
                let session_ok =
                  match
                    Sqlite_store.create_session cdb
                      ~id:(Printf.sprintf "ses191-%d" i)
                      ~title:(Printf.sprintf "proc %d" i)
                      ~location ()
                  with
                  | Ok s -> s.Session.id = Printf.sprintf "ses191-%d" i
                  | Error _ -> false
                in
                let cred_ok =
                  match
                    Sqlite_store.credential_create cdb
                      ~id:(Printf.sprintf "cred191-%d" i)
                      ~integration_id:"fake-int"
                      (fake_key
                         (Printf.sprintf "fake-key-191-%d" i))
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
  check "concurrent DEFAULT=1 children all succeed"
    (statuses = List.init nproc (fun _ -> 0));
  check "concurrent DEFAULT=1 spawns exactly one daemon"
    (spawn_count count_c = 1 && Sys.file_exists sock_c);
  set_env "" "1";
  check "parent reuses daemon, no kv write lost"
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
              (Printf.sprintf "ses191-%d" i)
          with
          | Ok (Some s) ->
              s.Session.title
              = Some (Printf.sprintf "proc %d" i)
          | _ -> false)
         &&
         match
           Sqlite_store.credential_get db_c
             (Printf.sprintf "cred191-%d" i)
         with
         | Ok (Some got) ->
             got.Credential.value
             = fake_key (Printf.sprintf "fake-key-191-%d" i)
         | _ -> false)
       (List.init nproc Fun.id));
  Duck_client.disconnect ();
  (match read_lines count_c with
   | [ pid ] ->
       (try Unix.kill (int_of_string pid) Sys.sigterm
        with Unix.Unix_error _ -> ())
   | _ -> ());
  ignore (wait_for (fun () -> not (Sys.file_exists sock_c)));
  set_env "off" "1";
  check "embedded readback after concurrent daemon stops"
    (Kv.get db_c "proc3-7" = Some (Json.Number "307")
    &&
    match Sqlite_store.get_session db_c "ses191-3" with
    | Ok (Some s) -> s.Session.title = Some "proc 3"
    | _ -> false);
  (* ---- orphan daemon: parent kill -9, reuse, cleanup ---- *)
  let dir_d = tmpdir "orphan" in
  let store_d = Filename.concat dir_d "opencode.db" in
  let sock_d = store_d ^ ".duck.sock" in
  let count_d = Filename.concat dir_d "spawns.log" in
  let ready_d = Filename.concat dir_d "ready" in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_d));
  set_env "off" ""; (* phase192 seed pin *)
  let db_d = open_db store_d in
  Duck_client.disconnect ();
  let parent_pid =
    match Unix.fork () with
    | 0 ->
        ignore (Unix.alarm 60);
        Unix.putenv "OPENCODE_DUCK_DAEMON" "";
        Unix.putenv "OPENCODE_DUCK_DAEMON_DEFAULT" "1";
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
  check "kill -9 parent leaves orphan daemon serving"
    (daemon_pid > 0 && pid_alive daemon_pid
    && Sys.file_exists sock_d);
  set_env "" "1";
  check "next DEFAULT=1 client reuses orphan (identify, no respawn)"
    (Kv.get db_d "orphan" = Some (Json.String "left-behind")
    && spawn_count count_d = 1);
  Duck_client.disconnect ();
  check "stop_daemon cleans orphan: socket gone, daemon dead"
    (Duck_client.stop_daemon store_d = Ok ()
    && not (Sys.file_exists sock_d)
    && (daemon_pid <= 0
       || wait_for (fun () -> not (pid_alive daemon_pid))));
  set_env "" "1";
  check "after orphan cleanup DEFAULT=1 respawns, data read back"
    (Kv.get db_d "orphan" = Some (Json.String "left-behind")
    && spawn_count count_d = 2);
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  ignore (wait_for (fun () -> not (Sys.file_exists sock_d)));
  check "stop_daemon with no daemon is explicit error"
    (match Duck_client.stop_daemon store_d with
     | Error _ -> true
     | Ok () -> false);
  (* wrong-db daemon on the derived socket: stop refuses
     and leaves it running (never kill the wrong db) *)
  let dir_e = tmpdir "wrongstop" in
  let store_e = Filename.concat dir_e "opencode.db" in
  let sock_e = store_e ^ ".duck.sock" in
  let other_duck = Filename.concat dir_e "other.db.duck" in
  let wrong_pid =
    match Unix.fork () with
    | 0 ->
        (try ignore (Unix.setsid ()) with Unix.Unix_error _ -> ());
        ignore
          (Duck_serve.serve ~db_path:other_duck
             ~socket_path:sock_e ~busy_timeout_ms:0
             ~max_clients:max_int ~install_signal_handlers:true ());
        Unix._exit 0
    | pid -> pid
  in
  ignore (wait_for (fun () -> Sys.file_exists sock_e));
  check "stop_daemon refuses wrong-db daemon, leaves it alive"
    ((match Duck_client.stop_daemon store_e with
      | Error _ -> true
      | Ok () -> false)
    && pid_alive wrong_pid && Sys.file_exists sock_e);
  (try Unix.kill wrong_pid Sys.sigterm with Unix.Unix_error _ -> ());
  ignore (wait_for (fun () -> not (Sys.file_exists sock_e)));
  set_env "off" "";
  Printf.printf "phase191: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
