(* par213c: Batch 7 cli leftovers.
   1. cli config invalid-file last-good fallback (config.ts `last`)
   2. shutdown deadline constants sourced from client service
      (shutdown-deadline.ts + client/service.ts)
   3. app-assets headless empty archive, API-only mode
   4. auth logout waitForPlugins in the global config location:
      in-process plugin load (global config dir included) runs to
      completion before the remote revoke; external
      plugin-registered sign-in revoke has no registry here and
      is not claimed.
   5. run noninteractive persistent-shell quiet-cancel on exit +
      tracked-sessions-only wake (noninteractive.ts): the wire
      half is covered here (persistent marker on job.list,
      descendants filter, quiet cancel); the run loop itself is
      exercised by the 127.0.0.1 probe in the par213c report. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par213c: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let temp_dir name =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "%s-%d" name (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  dir

let write path text =
  let channel = open_out_bin path in
  output_string channel text;
  close_out channel

let read path =
  let channel = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr channel)
    (fun () -> really_input_string channel (in_channel_length channel))

let parse body =
  match Json.parse body with Ok json -> json | Error _ -> failwith body

let request_of ?(body = "") method_ path =
  match
    Http_server.parse_request
      (Printf.sprintf
         "%s %s HTTP/1.1\r\nhost: localhost\r\ncontent-type: \
          application/json\r\ncontent-length: %d\r\n\r\n%s"
         method_ path (String.length body) body)
  with
  | Ok request -> request
  | Error message -> failwith message

(* ---------- 1. cli config last-good ---------- *)

let test_cli_config_last_good () =
  Unix.putenv "OPENCODE_CLI_CONFIG_CONTENT" "";
  let dir = temp_dir "par213c-config" in
  let path = Filename.concat dir "cli.json" in
  (* First load invalid: last starts as merge(content) = {}. *)
  write path "{not json";
  check "first invalid loads empty"
    (Tui_effects.load_config path = Json.Object []);
  (* Valid load becomes last-good. *)
  write path {|{"mouse":false,"theme":{"name":"opencode"}}|};
  let good = Tui_effects.load_config path in
  check "valid load"
    (Tui_effects.get_path good [ "mouse" ] = Some (Json.Bool false));
  (* Edited into invalidity: get returns last-good, not a reset. *)
  write path "{broken";
  check "invalid keeps last-good" (Tui_effects.load_config path = good);
  (* Non-record document is a load failure too. *)
  write path "[1,2]";
  check "non-record keeps last-good" (Tui_effects.load_config path = good);
  (* update() over an invalid file fails and leaves it untouched. *)
  let animations = Option.get (Tui_effects.find_setting "animations") in
  let returned =
    Tui_effects.save_setting ~path good animations (Tui_dialogs.SBool true)
  in
  check "save over invalid returns previous" (returned = good);
  check "save over invalid leaves file" (read path = "[1,2]");
  (* Missing file loads as merge(content) and replaces last-good. *)
  Sys.remove path;
  check "missing loads empty"
    (Tui_effects.load_config path = Json.Object []);
  write path "{broken";
  check "invalid after missing is empty, not stale good"
    (Tui_effects.load_config path = Json.Object []);
  (* Env content is the initial last and merges over a valid file. *)
  Unix.putenv "OPENCODE_CLI_CONFIG_CONTENT" {|{"mouse":true}|};
  let path2 = Filename.concat dir "cli2.json" in
  write path2 "{broken";
  check "first invalid falls back to content"
    (Tui_effects.get_path (Tui_effects.load_config path2) [ "mouse" ]
    = Some (Json.Bool true));
  write path2 {|{"mouse":false,"animations":false}|};
  let merged = Tui_effects.load_config path2 in
  check "content wins over file"
    (Tui_effects.get_path merged [ "mouse" ] = Some (Json.Bool true));
  write path2 "{broken";
  check "invalid keeps merged last-good"
    (Tui_effects.load_config path2 = merged);
  Unix.putenv "OPENCODE_CLI_CONFIG_CONTENT" "";
  (* plugins field reader shares the last-good rule. *)
  let path3 = Filename.concat dir "cli3.json" in
  write path3 {|{"plugins":["alpha"]}|};
  check "plugins valid"
    (Cli.cli_config_plugins path3 = [ Json.String "alpha" ]);
  write path3 "{broken";
  check "plugins invalid keeps last-good"
    (Cli.cli_config_plugins path3 = [ Json.String "alpha" ]);
  Sys.remove path3;
  check "plugins missing clears last-good"
    (Cli.cli_config_plugins path3 = [])

(* ---------- 2. shutdown deadline ---------- *)

let test_shutdown_deadline () =
  check "deadline from client service"
    (Shutdown_deadline.deadline_ms = Service.shutdown_deadline_ms
    && Shutdown_deadline.deadline_ms = 10_000);
  check "log flush from client service"
    (Shutdown_deadline.log_flush_ms = Service.shutdown_log_flush_ms
    && Shutdown_deadline.log_flush_ms = 1_500);
  check "stop poll attempts derived"
    (Service.default_timing.stop_poll_attempts = 230
    && Service.default_timing.stop_poll_interval_ms = 50);
  check "report empty pending"
    (Shutdown_deadline.report "shutdown did not finish within 10s" []
    = "shutdown did not finish within 10s; exiting. Still pending:\n  \
       nothing tracked; the stuck finalizer is outside any LayerNode \
       layer\n");
  check "report pending lines"
    (contains
       (Shutdown_deadline.report "received SIGTERM again during shutdown"
          [ ("server", 2500) ])
       "  2.5s  server\n");
  check "format duration" (Shutdown_deadline.format_duration 10_000 = "10s");
  (* Second signal reports and exits at once. *)
  let written = ref [] in
  let exits = ref [] in
  let t =
    Shutdown_deadline.create ~deadline_ms:60_000 ~log_flush_ms:0
      ~write:(fun text -> written := text :: !written)
      ~exit:(fun code -> exits := code :: !exits)
      ()
  in
  check "first signal" (Shutdown_deadline.note_signal t Sys.sigterm = `First);
  check "second signal"
    (Shutdown_deadline.note_signal t Sys.sigint = `Second);
  check "second signal exits 1" (!exits = [ 1 ]);
  check "second signal report"
    (match !written with
     | [ text ] -> contains text "received SIGINT again during shutdown"
     | _ -> false);
  (* Deadline expiry: report after deadline, exit after log flush. *)
  let written = ref [] in
  let exits = ref [] in
  let t =
    Shutdown_deadline.create ~deadline_ms:50 ~log_flush_ms:10
      ~write:(fun text -> written := text :: !written)
      ~exit:(fun code -> exits := code :: !exits)
      ()
  in
  ignore (Shutdown_deadline.note_signal t Sys.sigterm);
  Thread.delay 0.4;
  check "deadline exits 1" (!exits = [ 1 ]);
  check "deadline report"
    (match !written with
     | [ text ] -> contains text "shutdown did not finish within 50ms"
     | _ -> false)

(* ---------- 3. app-assets headless empty archive ---------- *)

let test_headless_empty_archive () =
  Unix.putenv "OPENCODE_WEB_DIR" "";
  Http_server.register_web_disk_root "";
  Http_server.register_web_assets ~files:[] ~brotli:[];
  Fun.protect
    ~finally:(fun () ->
      Http_server.register_web_assets ~files:Web_bundle.files ~brotli:[])
    (fun () ->
      check "empty archive unavailable"
        (not (Http_server.web_bundle_available ()));
      let response method_ path =
        Http_server.web_ui_response (request_of method_ path)
      in
      (match response "GET" "/" with
       | Some r ->
           check "root lite 404"
             (r.Http_server.status = 404
              && contains r.body "opencode lite")
       | None -> failwith "par213c: root should be web 404");
      (match response "POST" "/some/route" with
       | Some r ->
           check "non-GET lite 404, not 405"
             (r.Http_server.status = 404
              && contains r.body "opencode lite")
       | None -> failwith "par213c: POST route should be web 404");
      (match response "GET" "/favicon.ico" with
       | Some r ->
           check "favicon lite 404"
             (r.Http_server.status = 404
              && contains r.body "opencode lite")
       | None -> failwith "par213c: favicon should be web 404");
      (match response "GET" "/assets/app.js" with
       | Some r ->
           check "static asset 404 no-store"
             (r.Http_server.status = 404 && r.body = ""
             && List.assoc_opt "cache-control" r.headers = Some "no-store")
       | None -> failwith "par213c: static asset should be web 404");
      check "api routes untouched" (response "GET" "/api/info" = None);
      check "auth routes untouched" (response "GET" "/auth/callback" = None);
      check "openapi untouched" (response "GET" "/openapi.json" = None))

(* ---------- 5. persistent marker + descendants + quiet cancel ---------- *)

let test_persistent_job_wire () =
  Background_jobs.clear ();
  let dir = temp_dir "par213c-jobs" in
  let state = Server_gap.make_state ~directory:dir () in
  let store =
    match Sqlite_store.open_store ":memory:" with
    | Ok store -> store
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  state.Server_gap.db <- Some store;
  let location =
    {
      Sqlite_store.project_id = "proj213c";
      directory = dir;
      slug = "par213c";
      version = "2.6.6";
      workspace_id = None;
      path = None;
    }
  in
  (match
     Sqlite_store.upsert_project store ~id:"proj213c" ~worktree:dir ()
   with
   | Ok () -> ()
   | Error error -> failwith (Sqlite_store.error_to_string error));
  let create ?id ?parentID () =
    match Sqlite_store.create_session store ?id ?parentID ~location () with
    | Ok session -> session
    | Error error -> failwith (Sqlite_store.error_to_string error)
  in
  ignore (create ~id:"ses_par213c_parent" ());
  ignore
    (create ~id:"ses_par213c_child" ~parentID:"ses_par213c_parent" ());
  ignore (create ~id:"ses_par213c_other" ());
  let persistent =
    Background_jobs.register ~session_id:"ses_par213c_child"
      ~kind:Background_jobs.Shell ~id:"job_persistent" ~persistent:true
      ~command:"sleep 100" ()
  in
  ignore
    (Background_jobs.register ~session_id:"ses_par213c_other"
       ~kind:Background_jobs.Shell ~id:"job_other" ~command:"sleep 100" ());
  check "persistent flag stored" persistent.Background_jobs.persistent;
  let json = Server_gap.job_json persistent in
  check "job_json persistent true"
    (Json.find "persistent" json = Some (Json.Bool true));
  let plain =
    Background_jobs.register ~session_id:"ses_par213c_child"
      ~kind:Background_jobs.Shell ~id:"job_plain" ~command:"true" ()
  in
  check "job_json omits persistent when unset"
    (Json.find "persistent" (Server_gap.job_json plain) = None);
  let call method_ path =
    Http_server.handle ~handler:(Server_gap.handler state)
      (request_of method_ path)
  in
  let ids body =
    match
      (match Json.find "data" (parse body) with
       | Some data -> data
       | None -> parse body)
    with
    | Json.Array jobs ->
        List.filter_map
          (fun job ->
            match Json.find "id" job with
            | Some (Json.String id) -> Some id
            | _ -> None)
          jobs
    | _ -> failwith ("par213c: job list shape " ^ body)
  in
  let response =
    call "GET"
      "/api/experimental/job?sessionID=ses_par213c_parent&descendants=true"
  in
  check "descendants list 200" (response.status = 200);
  let listed = ids response.body in
  check "descendants includes child jobs"
    (List.mem "job_persistent" listed && List.mem "job_plain" listed);
  check "descendants excludes unrelated"
    (not (List.mem "job_other" listed));
  let response =
    call "GET" "/api/experimental/job?sessionID=ses_par213c_parent"
  in
  check "exact session excludes child jobs"
    (ids response.body = []);
  (* Quiet-cancel the persistent shell: gone from the list, no
     notice claimable (run's exit path). *)
  let response =
    call "POST" "/api/experimental/job/job_persistent/cancel?quiet=true"
  in
  check "quiet cancel 204" (response.status = 204);
  check "persistent quiet-cancelled" persistent.quiet_cancelled;
  let response =
    call "GET"
      "/api/experimental/job?sessionID=ses_par213c_parent&descendants=true"
  in
  check "quiet-cancelled gone from list"
    (not (List.mem "job_persistent" (ids response.body)));
  Background_jobs.clear ()

let () =
  test_cli_config_last_good ();
  test_shutdown_deadline ();
  test_headless_empty_archive ();
  test_persistent_job_wire ();
  print_endline "par213c ok"
