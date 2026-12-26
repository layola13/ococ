(* Phase 190: daemon defaulting preparation.
   OPENCODE_DUCK_DAEMON=auto derives the socket
   [<duck file>.sock], reuses a live daemon there after
   identify, otherwise auto-starts one (injected spawn
   hook here: fork + Duck_serve.serve, standing in for
   [<exe> duck serve]) under a spawn lock, polling
   connect/hello/identify to a bounded deadline.
   Explicit socket paths keep phase 182-189 semantics
   (unreachable = explicit error, no spawn, no
   fallback); unset/empty then stayed embedded
   (phase 192 flips it to auto; embedded sections
   here pin [off]).  Synthetic
   data only (fake credential value). *)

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
      (Printf.sprintf "duck190-%s-%d" label (Unix.getpid ()))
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

(* Injected serve entry: fork a real daemon process and
   record its pid, one line per spawn. *)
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

let space_row space key value revision =
  { Duck_domain.sp_space = space; sp_key = key; sp_value = value;
    sp_revision = revision }

let () =
  let dir = tmpdir "main" in
  let store_path = Filename.concat dir "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  let derived_sock = duck_path ^ ".sock" in
  let count_file = Filename.concat dir "spawns.log" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_file));
  (* off: embedded, no socket, no spawn (phase192:
     unset/empty is the auto default, covered there) *)
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Kv.set db "pre" (Json.String "embedded");
  check "off embedded kv"
    (Kv.get db "pre" = Some (Json.String "embedded")
    && not (Sys.file_exists derived_sock)
    && spawn_count count_file = 0);
  (* auto: first call spawns, waits out the startup race *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Kv.set db "via" (Json.String "auto-daemon");
  check "auto spawns daemon and kv set/get"
    (Kv.get db "via" = Some (Json.String "auto-daemon")
    && Sys.file_exists derived_sock
    && spawn_count count_file = 1);
  check "auto daemon sees embedded seed"
    (Kv.get db "pre" = Some (Json.String "embedded"));
  (* thin-client family smoke over the auto daemon *)
  check "auto credential create/get (fake value)"
    (match
       Sqlite_store.credential_create db ~id:"cred190"
         ~integration_id:"fake-int" (fake_key "fake-key-190")
     with
     | Ok e -> (
         e.Credential.active
         &&
         match Sqlite_store.credential_get db "cred190" with
         | Ok (Some got) ->
             got.Credential.value = fake_key "fake-key-190"
         | _ -> false)
     | Error _ -> false);
  Instruction_store.blob_put db "hash190" (Some "{\"a\":190}");
  check "auto instruction blob put/get"
    (Instruction_store.blob_get db "hash190"
     = Some "{\"a\":190}");
  let location =
    { Sqlite_store.project_id = "prj190"; directory = dir;
      slug = "p190"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  check "auto project+session create/get"
    (Sqlite_store.upsert_project db ~id:"prj190" ~worktree:dir ()
     = Ok ()
    &&
    match
      Sqlite_store.create_session db ~id:"ses190"
        ~title:"auto title" ~location ()
    with
    | Ok s -> (
        s.Session.id = "ses190"
        &&
        match Sqlite_store.get_session db "ses190" with
        | Ok (Some got) -> got.Session.title = Some "auto title"
        | _ -> false)
    | Error _ -> false);
  check "auto space epoch/write/data"
    (Space_store.epoch_claim db "epoch190" = Some "epoch190"
    && (Space_store.write_batch db
          [ space_row "sp190" "k1" (Some "v1") 1L ];
        List.map
          (fun r -> (r.Duck_domain.sp_key, r.sp_value))
          (Space_store.data_rows db)
        = [ ("k1", Some "v1") ]));
  (* reconnect reuses the live daemon, no second spawn *)
  Duck_client.disconnect ();
  check "auto reconnect reuses daemon"
    (Kv.get db "via" = Some (Json.String "auto-daemon")
    && spawn_count count_file = 1);
  (* exit cleanup: owned daemon is stopped, data persists,
     next auto call respawns and reads it back *)
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  check "stop_auto_daemons stops owned daemon"
    (wait_for (fun () -> not (Sys.file_exists derived_sock)));
  check "auto respawn after stop reads persisted data"
    (Kv.get db "via" = Some (Json.String "auto-daemon")
    && spawn_count count_file = 2);
  (* explicit socket: old semantics, unreachable errors,
     never spawns, never falls back *)
  Duck_client.disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "explicit unreachable socket: miss, no spawn/fallback"
    (Kv.get db "via" = None && spawn_count count_file = 2);
  (* wrong-db daemon squatting the derived socket: refused,
     not spawned over, not killed by us *)
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  ignore (wait_for (fun () -> not (Sys.file_exists derived_sock)));
  let other_duck = Filename.concat dir "other.db.duck" in
  let _wrong =
    Thread.create
      (fun () ->
        ignore
          (Duck_serve.serve ~db_path:other_duck
             ~socket_path:derived_sock ~busy_timeout_ms:0
             ~max_clients:1 ()))
      ()
  in
  ignore (wait_for (fun () -> Sys.file_exists derived_sock));
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  check "auto wrong-db daemon refused, no spawn"
    (Kv.get db "via" = None && spawn_count count_file = 2);
  ignore (wait_for (fun () -> not (Sys.file_exists derived_sock)));
  (* concurrent processes auto-starting: exactly one spawn *)
  let dir2 = tmpdir "race" in
  let store2_path = Filename.concat dir2 "opencode.db" in
  let count2 = Filename.concat dir2 "spawns.log" in
  let db2 =
    match Sqlite_store.open_store store2_path with
    | Ok db -> db
    | Error _ -> failwith "open_store2"
  in
  Duck_client.set_auto_spawn_hook (Some (fork_hook count2));
  Duck_client.disconnect ();
  let children =
    List.init 4 (fun i ->
        match Unix.fork () with
        | 0 ->
            Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
            Kv.set db2
              (Printf.sprintf "race%d" i)
              (Json.Number (string_of_int i));
            let ok =
              Kv.get db2 (Printf.sprintf "race%d" i)
              = Some (Json.Number (string_of_int i))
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
  check "concurrent auto-start children all succeed"
    (statuses = [ 0; 0; 0; 0 ]);
  check "concurrent auto-start spawns exactly one daemon"
    (spawn_count count2 = 1);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  check "race daemon reused by parent, all rows land"
    (List.for_all
       (fun i ->
         Kv.get db2 (Printf.sprintf "race%d" i)
         = Some (Json.Number (string_of_int i)))
       (List.init 4 Fun.id)
    && spawn_count count2 = 1);
  Duck_client.disconnect ();
  (* the race daemon was spawned by a child (orphaned on
     _exit): kill it by the recorded pid *)
  (match read_lines count2 with
   | [ pid ] ->
       (try Unix.kill (int_of_string pid) Sys.sigterm
        with Unix.Unix_error _ -> ())
   | _ -> ());
  (* spawn failure: explicit miss, embedded untouched *)
  let dir3 = tmpdir "fail" in
  let store3_path = Filename.concat dir3 "opencode.db" in
  let db3 =
    match Sqlite_store.open_store store3_path with
    | Ok db -> db
    | Error _ -> failwith "open_store3"
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Kv.set db3 "seed" (Json.String "embedded3");
  Duck_client.set_auto_spawn_hook
    (Some (fun _ _ -> Error "synthetic spawn failure"));
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  check "auto spawn failure is explicit miss, no fallback"
    (Kv.get db3 "seed" = None);
  (* startup timeout: bounded wait, spawned child killed *)
  let sleeper_pid = ref (-1) in
  Duck_client.set_auto_spawn_hook
    (Some
       (fun _ _ ->
         match Unix.fork () with
         | 0 ->
             Unix.sleepf 30.0;
             Unix._exit 0
         | pid ->
             sleeper_pid := pid;
             Ok (Some pid)));
  Unix.putenv "OPENCODE_DUCK_DAEMON_AUTO_TIMEOUT_MS" "300";
  let started = Unix.gettimeofday () in
  let timed_out = Kv.get db3 "seed" = None in
  let elapsed = Unix.gettimeofday () -. started in
  Unix.putenv "OPENCODE_DUCK_DAEMON_AUTO_TIMEOUT_MS" "";
  check "auto startup timeout bounded, no fallback"
    (timed_out && elapsed < 5.0);
  check "auto timeout kills spawned child"
    (wait_for (fun () ->
         match Unix.kill !sleeper_pid 0 with
         | () -> false
         | exception Unix.Unix_error (Unix.ESRCH, _, _) -> true
         | exception Unix.Unix_error _ -> false));
  (* :memory: store cannot auto-serve: explicit error *)
  check "auto on :memory: is explicit error"
    (match Duck_client.call ":memory:" "auto" "identify" [] with
     | Error _ -> true
     | Ok _ -> false);
  (* embedded readback of everything the auto daemon wrote *)
  Duck_client.set_auto_spawn_hook (Some (fork_hook count_file));
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  check "auto final write before embedded readback"
    (Kv.get db "via" = Some (Json.String "auto-daemon"));
  Duck_client.disconnect ();
  Duck_client.stop_auto_daemons ();
  ignore (wait_for (fun () -> not (Sys.file_exists derived_sock)));
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded readback after auto daemon stops"
    (Kv.get db "via" = Some (Json.String "auto-daemon")
    && Instruction_store.blob_get db "hash190"
       = Some "{\"a\":190}"
    &&
    match Sqlite_store.get_session db "ses190" with
    | Ok (Some got) -> got.Session.title = Some "auto title"
    | _ -> false);
  Printf.printf "phase190: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1
