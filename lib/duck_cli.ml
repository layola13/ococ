(* Phase 169: independent CLI wiring -- the [duck]
   subcommand of the ococ binary exposes the recovery
   family and the pragma/analyze/reindex surface over
   Duck_db files, sqlite3-shaped: dot commands and
   bare names both accepted ([.dump] = [dump],
   [.recover] = [recover], ...), results on stdout,
   errors as [Error: <message>] on stderr, exit 0 on
   success and 1 on any failure (integrity-check
   exits 1 when the report is not [ok], like the
   standalone recovery CLI).  This is the wiring the
   independent duck binary shares (phase 198:
   bin/duck_main.ml, shipped as [duck] beside
   [opencode]); no new semantics live here, every
   command is a thin call into the phase-159..168
   Duck_db APIs. *)

module D = Duck_db

let help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Duck database file tools (sqlite3-shaped)";
      "";
      "USAGE";
      "  opencode duck <command> [args]";
      "  duck <command> [args]        (standalone binary)";
      "";
      "COMMANDS";
      "  integrity-check <db>          PRAGMA integrity_check analogue";
      "  recover <src> <dst>           .recover: salvage into a new file";
      "  truncate-invalid-tail <db>    explicit: drop complete-invalid journal tail";
      "  dump <db> [file]              .dump: SQL-style export";
      "  import <dump> <dst>           rebuild a db from a dump";
      "  import-sqlite/export-sqlite <src> <dst> [--schema-from <sqlite>]";
      "  backup <src> <dst>            .backup: consistent snapshot";
      "  vacuum <db>                   VACUUM: fold journal, reclaim";
      "  checkpoint <db> [mode]        wal_checkpoint (passive/full/restart/truncate)";
      "  pragma <db> <name>[=arg]      PRAGMA name / name=arg / name(arg)";
      "  analyze <db> [table]          ANALYZE: refresh index statistics";
      "  reindex <db> [name]           REINDEX: rebuild declared indexes";
      "  serve <db> <socket> [--busy-timeout-ms N]";
      "                                daemon: unix-socket frame protocol";
      "  stop <db>                     stop the auto daemon serving <db>";
      "  seal <db> [dst]               encrypt to DUCKDB8 sealed form";
      "                                (mode OPENCODE_DUCK_SEALED_MODE,";
      "                                default machine; key by env/key";
      "                                file only, never argv)";
      "  unseal <db> [dst]             decrypt sealed file to plaintext";
      "  sealed-info <db>              sealed mode/frames, no key needed";
      "                                (socket <db>.sock, identify-checked)";
      "";
      "  Dot commands and bare names are both accepted";
      "  (.dump = dump, .recover = recover, ...).";
      "  Exit 0 on success, 1 on failure; integrity-check";
      "  exits 1 when the report is not ok.";
      "";
    ]

let error_exit message =
  prerr_endline ("Error: " ^ message);
  1

let classified_exit (e : D.classified_error) = error_exit e.message

let usage_exit () =
  prerr_string help;
  1

let print_lines lines =
  List.iter print_endline lines;
  flush stdout

(* [.dump] / [dump] / [DUMP] all name the same
   command; underscores and dashes unify
   (integrity_check = integrity-check). *)
let normalize_command raw =
  let s = String.lowercase_ascii (String.trim raw) in
  let s =
    if String.length s > 0 && s.[0] = '.' then
      String.sub s 1 (String.length s - 1)
    else s
  in
  String.map (fun c -> if c = '_' then '-' else c) s

let integrity_check path =
  match D.integrity_check_file path with
  | Error e -> classified_exit e
  | Ok report ->
      print_lines (D.integrity_report_to_lines report);
      if report.D.ir_ok then 0 else 1

let recover src dst =
  match D.recover_file src dst with
  | Error e -> classified_exit e
  | Ok report ->
      print_lines (D.recover_report_to_lines report);
      Printf.printf "recovered %d rows into %s\n%!"
        report.D.rr_rows_recovered dst;
      0

(* Phase 299: explicit complete-invalid tail recovery.
   Default load refuses; only this deliberate command
   truncates at the first invalid journal frame. *)
let truncate_invalid_tail path =
  match D.truncate_invalid_tail path with
  | Error e -> classified_exit e
  | Ok dropped ->
      Printf.printf
        "truncated %d complete-invalid tail bytes from %s\n%!"
        dropped path;
      0

let dump path file =
  match D.dump_file path with
  | Error e -> classified_exit e
  | Ok (text, _report) -> (
      match file with
      | None ->
          print_string text;
          flush stdout;
          0
      | Some dst -> (
          (* Phase 193 fsync audit: was an in-place
             [open_out_bin] truncate -- following symlinks,
             no fsync, a crash mid-dump destroyed the old
             dump and left a torn new one.  [write_atomic]
             is the snapshot path: unique temp in the same
             directory, fsync, rename over the destination
             itself (a symlink is replaced, its target
             untouched), fsync the directory, mode 0600. *)
          match D.write_atomic dst text with
          | Ok () -> 0
          | Error e -> classified_exit e))

let import dump_path dst =
  match D.import_dump_file dump_path dst with
  | Error e -> classified_exit e
  | Ok report ->
      Printf.printf "imported %d tables %d rows into %s\n%!"
        report.D.im_tables report.D.im_rows dst;
      0

let backup src dst =
  match D.backup_file src dst with
  | Error e -> classified_exit e
  | Ok report ->
      Printf.printf "backup %d tables %d rows %d bytes into %s\n%!"
        report.D.bk_tables report.D.bk_rows report.D.bk_bytes dst;
      0

let vacuum path =
  match D.vacuum_file path with
  | Error e -> classified_exit e
  | Ok report ->
      Printf.printf
        "vacuum %d tables %d rows %d -> %d bytes (reclaimed %d)\n%!"
        report.D.vc_tables report.D.vc_rows report.D.vc_bytes_before
        report.D.vc_bytes_after report.D.vc_reclaimed_bytes;
      0

let checkpoint path mode_arg =
  match D.checkpoint_mode_of_string (Option.value mode_arg ~default:"") with
  | Error e -> classified_exit e
  | Ok mode -> (
      match D.checkpoint_file path mode with
      | Error e -> classified_exit e
      | Ok report ->
          let busy, frames, checkpointed =
            D.checkpoint_report_to_row report
          in
          Printf.printf "%d|%d|%d\n%!" busy frames checkpointed;
          0)

(* [name], [name=arg], [name(arg)] and a separate
   [arg] token all parse, sqlite PRAGMA shapes. *)
let parse_pragma_spec spec rest =
  let trim_arg s =
    let s = String.trim s in
    let n = String.length s in
    if n >= 2 && s.[0] = '\'' && s.[n - 1] = '\'' then
      String.sub s 1 (n - 2)
    else s
  in
  match String.index_opt spec '=' with
  | Some i ->
      ( String.sub spec 0 i,
        Some
          (trim_arg
             (String.sub spec (i + 1) (String.length spec - i - 1))),
        rest )
  | None -> (
      match String.index_opt spec '(' with
      | Some i when String.length spec > i + 1
                    && spec.[String.length spec - 1] = ')' ->
          ( String.sub spec 0 i,
            Some
              (trim_arg
                 (String.sub spec (i + 1)
                    (String.length spec - i - 2))),
            rest )
      | _ -> (
          match rest with
          | arg :: rest -> (spec, Some (trim_arg arg), rest)
          | [] -> (spec, None, [])))

(* Phase 276: sqlite conversion hook, registered by
   Duck_convert from the opencode binary only (see
   lib/duck_convert.ml for the RSS reason).  [None] in
   the standalone duck binary. *)
let convert_hook :
    (string -> string list -> int option) option ref =
  ref None

let pragma path spec rest =
  let name, arg, extra = parse_pragma_spec spec rest in
  if extra <> [] then usage_exit ()
  else
    match D.pragma_file path name arg with
    | Error e -> classified_exit e
    | Ok values ->
        let lines = List.map D.pragma_value_to_string values in
        print_lines lines;
        (* integrity_check through pragma keeps the
           integrity exit semantics *)
        let normalized =
          String.lowercase_ascii (String.trim name)
        in
        if
          (normalized = "integrity_check"
          || normalized = "quick_check")
          && lines <> [ "ok" ]
        then 1
        else 0

let analyze path table =
  match D.load_classified path with
  | Error e -> classified_exit e
  | Ok db -> (
      match D.analyze_classified db ?table () with
      | Error e -> classified_exit e
      | Ok stats -> (
          match D.save_classified db path with
          | Error e -> classified_exit e
          | Ok () ->
              List.iter
                (fun (s : D.index_stat) ->
                  Printf.printf "%s|%s|%d %d %d\n" s.stat_table
                    (D.index_name s.stat_table s.stat_column)
                    s.stat_rows s.stat_distinct s.stat_nulls)
                stats;
              flush stdout;
              0))

let reindex path name =
  match D.load_classified path with
  | Error e -> classified_exit e
  | Ok db -> (
      match D.reindex_classified db ?name () with
      | Error e -> classified_exit e
      | Ok report -> (
          match D.save_classified db path with
          | Error e -> classified_exit e
          | Ok () ->
              List.iter print_endline report.D.reindex_indexes;
              Printf.printf "reindexed %d indexes %d rows\n%!"
                (List.length report.D.reindex_indexes)
                report.D.reindex_rows;
              0))

let fts_helper_enabled () =
  not (D.env_is_off "OPENCODE_DUCK_FTS_HELPER")

let fts_helper_socket db_path = db_path ^ ".fts.sock"

let fts_helper_idle_s () =
  match Sys.getenv_opt "OPENCODE_DUCK_FTS_HELPER_IDLE_MS" with
  | Some raw -> (
      match int_of_string_opt (String.trim raw) with
      | Some ms when ms > 0 ->
          Some (float_of_int (min ms 86_400_000) /. 1000.0)
      | Some 0 -> None
      | _ -> Some 10.0)
  | None -> Some 10.0

(* One FTS op against an explicit manager/db: the
   helper's apply, mirroring the [apply_op_db]
   FTS arms and their error shapes exactly. *)
let fts_helper_exe () =
  let exists p = try Sys.file_exists p with _ -> false in
  match Sys.getenv_opt "OPENCODE_DUCK_FTS_HELPER_EXE" with
  | Some exe when exe <> "" && exists exe -> Some exe
  | _ ->
      let self = Sys.executable_name in
      let dir = Filename.dirname self in
      let candidates =
        [ Filename.concat dir "duck";
          Filename.concat dir "duck_main.exe";
          Filename.concat
            (Filename.concat (Filename.dirname dir) "bin")
            "duck_main.exe";
          self ]
      in
      List.find_opt exists candidates

(* [Some result] when the helper served the op,
   [None] to fall back in-process.  Spawns the
   helper on first use (or after it idle-exited /
   died), reuses the one connection under
   [fts_helper_m]. *)
let fts_helper_call (srv : Duck_serve.server) op args =
  (* Phase 266: [fts_prewarm] only spawns/connects
     the helper (no frame sent), so [fts_create]
     can overlap the exec+bind (~4ms) with the
     registry commit fsync instead of paying both
     serially.  It runs while [srv.dirty] (the
     registry row is not yet committed), so the
     dirty refusal below does not apply; the
     refresh frame still goes through the ordinary
     path after the commit, and a prewarm failure
     is indistinguishable from no prewarm. *)
  let prewarm = op = "fts_prewarm" in
  (* Phase 268: overlapped build.  [fts_build_begin]
     writes the explicit-definition build frame and
     returns without reading the reply, keeping
     [fts_helper_m] locked across the daemon's
     registry commit (other helper ops block
     exactly as they did while the refresh frame
     held the mutex); [fts_build_wait] -- called
     on the same dispatch thread after the commit,
     success or failure -- writes the deferred
     refresh frame, drains both replies and
     unlocks.  The refresh reply is authoritative:
     a build error (e.g. the helper raced the
     journal append) is retried by the refresh
     against the committed file.  Any transport
     failure returns [None] and the caller falls
     back to the pre-268 commit-then-refresh path.
     OPENCODE_DUCK_FTS_BUILD_OVERLAP=off disables
     the overlap (A/B / rollback). *)
  let build_begin = op = "fts_build_begin" in
  let build_wait = op = "fts_build_wait" in
  (* Phase 269: a sealed main delegates like a
     plain one, on the session work file: the
     daemon's own FTS manager already lives there
     (sidecar beside the work file inside the
     0700 session dir, never beside the sealed
     file), the helper reloads on work-file stat
     moves exactly as on a plain file, and the
     socket beside the work file keeps a stale
     helper from a previous session unreachable
     (each session's work dir is unique; cleanup
     unlinks socket and sidecar, and a helper
     persist into the removed dir fails back to
     the in-process path).  Before this, sealed
     fts_create/search built in-process in the
     daemon (measured 20k shape: create median
     ~215ms vs ~118ms delegated plain, daemon
     VmHWM 10.5 -> 28.8MiB, no helper).
     Phase 270: attached mounts delegate too.
     The FTS registry and source table are
     main-schema only ([Duck_fts.defs] /
     [create_gen] resolve unqualified names on
     the main db value; there is no qualified
     FTS shape), so a mount cannot change what
     the helper builds or searches on the main
     (or sealed work) file.  The refusals that
     remain are the semantic ones: dirty
     (unacked) state, and transaction/batch/
     idem frames never route here.  Before
     this, any attach forced the build into
     the daemon (20k shape daemon VmHWM
     ~5.1 -> ~25MiB, Pss ~22.4MiB retained). *)
  let helper_db_path =
    match srv.sealed with
    | Some session -> Duck_sealed.session_work_path session
    | None -> srv.db_path
  in
  if build_wait && srv.fts_build_pending = None then None
  else if
    (not (fts_helper_enabled ()))
    || ((not prewarm) && (not build_begin)
        && (not build_wait) && srv.dirty)
    || (build_begin
        && D.env_is_off "OPENCODE_DUCK_FTS_BUILD_OVERLAP")
  then begin
    (* a refused wait must still release the mutex
       the begin held and drop the connection whose
       reply will never be drained *)
    if build_wait then begin
      srv.fts_build_pending <- None;
      (match srv.fts_helper_fd with
       | Some fd ->
           srv.fts_helper_fd <- None;
           (try Unix.close fd with Unix.Unix_error _ -> ())
       | None -> ());
      Mutex.unlock srv.fts_helper_m
    end;
    None
  end
  else begin
    if not build_wait then Mutex.lock srv.fts_helper_m;
    let keep_locked = ref false in
    Fun.protect
      ~finally:(fun () ->
        if not !keep_locked then
          Mutex.unlock srv.fts_helper_m)
      (fun () ->
        let sock = fts_helper_socket helper_db_path in
        let connect () =
          let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
          (* phase 278: a respawned helper must not
             inherit the previous helper connection *)
          Unix.set_close_on_exec fd;
          match Unix.connect fd (Unix.ADDR_UNIX sock) with
          | () -> Some fd
          | exception Unix.Unix_error _ ->
              (try Unix.close fd with Unix.Unix_error _ -> ());
              None
        in
        let spawn ?(wait = true) () =
          match fts_helper_exe () with
          | None -> None
          | Some exe -> (
              (* phase 269: the helper serves a
                 plaintext file (plain main or sealed
                 work file) and never needs seal
                 factors; scrub them so a sealed
                 daemon's helper cannot inherit a key
                 or re-seal the work file *)
              let env =
                Array.append
                  (Unix.environment ()
                   |> Array.to_list
                   |> List.filter (fun kv ->
                          not
                            (String.length kv >= 17
                             && String.sub kv 0 17
                                = "OPENCODE_DUCK_KEY"
                             || String.length kv >= 25
                                && String.sub kv 0 25
                                   = "OPENCODE_DUCK_SEALED_MODE"))
                   |> Array.of_list)
                  [| "OPENCODE_DUCK_FTS_HELPER=off" |]
              in
              match
                Unix.create_process_env exe
                  [| exe; "fts-serve"; helper_db_path; sock |]
                  env Unix.stdin Unix.stdout Unix.stderr
              with
              | pid -> (
                  (* reap the helper whenever it exits.
                     Phase 313: if the reaper thread
                     cannot be created (task limit --
                     probe: fork took the last slot,
                     [Thread.create] raised [Sys_error]
                     uncaught, killed the handler thread
                     and dropped the client mid-fts_create
                     with no fallback), kill and reap the
                     helper synchronously and refuse
                     delegation for this op: the caller
                     falls back to the in-process path,
                     exactly as for a fork failure. *)
                  let reaper_ok =
                    match
                      Thread.create
                        (fun () ->
                          try ignore (Unix.waitpid [] pid)
                          with Unix.Unix_error _ -> ())
                        ()
                    with
                    | _reaper -> true
                    | exception _ ->
                        (try Unix.kill pid Sys.sigkill
                         with Unix.Unix_error _ -> ());
                        (try ignore (Unix.waitpid [] pid)
                         with Unix.Unix_error _ -> ());
                        false
                  in
                  if not reaper_ok then None
                  else if not wait then begin
                    (* Phase 266 prewarm: the process
                       binds while the caller commits;
                       the next delegated op polls for
                       the bind (see below) instead of
                       spawning a second helper. *)
                    srv.fts_helper_prewarm_until <-
                      Duck_db.monotonic_now () +. 5.0;
                    None
                  end
                  else begin
                  let deadline = Duck_db.monotonic_now () +. 5.0 in
                  (* Phase 263: poll from 1ms, doubling
                     to the old 20ms -- the flat 20ms
                     sleep added up to a full interval
                     of dead time to the first delegated
                     op (the fts_create build shape)
                     while the helper usually binds in
                     a few ms.  Deadline unchanged. *)
                  let rec wait_connect delay =
                    match connect () with
                    | Some fd -> Some fd
                    | None ->
                        if Duck_db.monotonic_now () >= deadline then
                          None
                        else begin
                          Unix.sleepf delay;
                          wait_connect
                            (min 0.02 (delay *. 2.0))
                        end
                  in
                  wait_connect 0.001
                  end)
              | exception Unix.Unix_error _ -> None)
        in
        let fd =
          match srv.fts_helper_fd with
          | Some fd -> Some fd
          | None -> (
              match connect () with
              | Some fd -> Some fd
              | None ->
                  if prewarm then begin
                    ignore (spawn ~wait:false ());
                    None
                  end
                  else if
                    Duck_db.monotonic_now ()
                    < srv.fts_helper_prewarm_until
                  then begin
                    (* Phase 266: poll for the
                       prewarmed helper's bind; only
                       spawn if it never appears. *)
                    let deadline =
                      srv.fts_helper_prewarm_until
                    in
                    let rec poll delay =
                      match connect () with
                      | Some fd -> Some fd
                      | None ->
                          if Duck_db.monotonic_now () >= deadline
                          then spawn ()
                          else begin
                            Unix.sleepf delay;
                            poll (min 0.02 (delay *. 2.0))
                          end
                    in
                    poll 0.001
                  end
                  else spawn ())
        in
        match fd with
        | None -> if prewarm then Some (Ok []) else None
        | Some fd ->
            srv.fts_helper_fd <- Some fd;
            if prewarm then Some (Ok [])
            else begin
            let id = string_of_int srv.fts_helper_next_id in
            srv.fts_helper_next_id <- srv.fts_helper_next_id + 1;
            let drop () =
              srv.fts_helper_fd <- None;
              srv.fts_build_pending <- None;
              try Unix.close fd with Unix.Unix_error _ -> ()
            in
            let wire_op =
              if build_begin then "fts_build"
              else if build_wait then "fts_refresh_deferred"
              else op
            in
            let read_reply want_id =
              (* Phase 313: helper exiting mid-reply
                 (CPU limit / kill) can RST the socket;
                 a raw [Unix_error] here would kill the
                 daemon handler thread instead of
                 falling back in-process. *)
              match
                (try Duck_serve.read_frame fd
                 with Unix.Unix_error _ ->
                   Duck_serve.other "helper connection lost")
              with
              | Ok (Some (rid :: "ok" :: payload))
                when rid = want_id ->
                  Some (Ok payload)
              | Ok
                  (Some (rid :: "err" :: kind :: message :: _))
                when rid = want_id ->
                  Some
                    (Duck_serve.err
                       (match kind with
                        | "corrupt" -> D.Corrupt_file
                        | "incomplete-tail" ->
                            D.Incomplete_tail
                        | "lock-timeout" -> D.Lock_timeout
                        | "io" -> D.Io_error
                        | "unsupported" -> D.Unsupported_file
                        | "out-of-memory" ->
                            D.Out_of_memory_error
                        | _ -> D.Other_error)
                       message)
              | _ -> None
            in
            (match
               (try
                  Ok
                    (Duck_serve.write_frame fd
                       (id :: wire_op :: args))
                with Unix.Unix_error _ -> Error ())
             with
             | Error () ->
                 drop ();
                 None
             | Ok () ->
                 if build_begin then begin
                   srv.fts_build_pending <-
                     Some (int_of_string id);
                   keep_locked := true;
                   Some (Ok [])
                 end
                 else if build_wait then begin
                   let pending =
                     Option.value srv.fts_build_pending
                       ~default:(-1)
                   in
                   srv.fts_build_pending <- None;
                   (* drain the build reply (ignored:
                      the refresh reply below is
                      authoritative), then the refresh
                      reply *)
                   match
                     read_reply (string_of_int pending)
                   with
                   | None ->
                       drop ();
                       None
                   | Some _ -> (
                       match read_reply id with
                       | Some result -> Some result
                       | None ->
                           drop ();
                           None)
                 end
                 else
                   match read_reply id with
                   | Some result -> Some result
                   | None ->
                       drop ();
                       None)
            end)
  end

let () = Duck_serve.fts_helper_hook := fts_helper_call

(* Phase 256: FTS helper process body, in the CLI
   module rather than Duck_serve so its text pages
   stay cold in the daemon (idle VmHWM budget);
   see Duck_serve.fts_helper_call for the
   delegation semantics. *)
let fts_apply_mgr mgr db op args =
  Duck_serve.maybe_bump_fts_gc op;
  match (op, args) with
  | "ping", [] -> Ok [ "pong" ]
  | "fts_list", [] ->
      Result.map
        (fun defs ->
          string_of_int (List.length defs)
          :: List.concat_map (fun (n, t, c) -> [ n; t; c ]) defs)
        (Duck_fts.defs db)
  | "fts_search", [ name; query ] ->
      Duck_serve.fts_payload_mgr mgr db name query 1000 false []
  | "fts_search", [ name; query; limit ] -> (
      match int_of_string_opt limit with
      | Some limit -> Duck_serve.fts_payload_mgr mgr db name query limit false []
      | None -> Duck_serve.other ("bad fts limit: " ^ limit))
  | "fts_search", [ name; query; limit; weights ] -> (
      match
        (int_of_string_opt limit, Duck_serve.fts_weights_of_string weights)
      with
      | Some limit, Ok weights ->
          Duck_serve.fts_payload_mgr mgr db name query limit false weights
      | None, _ -> Duck_serve.other ("bad fts limit: " ^ limit)
      | _, (Error _ as e) -> e)
  | "fts_bm25", [ name; query ] ->
      Duck_serve.fts_payload_mgr mgr db name query 1000 true []
  | "fts_bm25", [ name; query; limit ] -> (
      match int_of_string_opt limit with
      | Some limit -> Duck_serve.fts_payload_mgr mgr db name query limit true []
      | None -> Duck_serve.other ("bad fts limit: " ^ limit))
  | "fts_bm25", [ name; query; limit; weights ] -> (
      match
        (int_of_string_opt limit, Duck_serve.fts_weights_of_string weights)
      with
      | Some limit, Ok weights ->
          Duck_serve.fts_payload_mgr mgr db name query limit true weights
      | None, _ -> Duck_serve.other ("bad fts limit: " ^ limit)
      | _, (Error _ as e) -> e)
  | "fts_snippet",
    [ name; query; limit; col; open_mark; close_mark; ellipsis;
      tokens ] -> (
      match
        ( int_of_string_opt limit, int_of_string_opt col,
          int_of_string_opt tokens )
      with
      | Some limit, Some col, Some tokens ->
          Duck_serve.fts_text_payload
            (Duck_fts.snippet mgr db name query limit col
               open_mark close_mark ellipsis tokens)
      | _ -> Duck_serve.other "bad fts snippet arguments")
  | "fts_highlight", [ name; query; limit; col; open_mark; close_mark ]
    -> (
      match (int_of_string_opt limit, int_of_string_opt col) with
      | Some limit, Some col ->
          Duck_serve.fts_text_payload
            (Duck_fts.highlight mgr db name query limit col
               open_mark close_mark)
      | _ -> Duck_serve.other "bad fts highlight arguments")
  | "fts_stats", [ name ] -> Duck_serve.fts_stats_payload_mgr mgr db name
  | "fts_refresh", [ name ] ->
      (* phase 257: build/persist the index here,
         in the helper, after the daemon saved the
         registry row *)
      Result.map (fun () -> []) (Duck_fts.refresh mgr db name)
  | "fts_build", [ name; table; column; tokenizer ] ->
      (* phase 268: overlapped build from the
         explicit definition while the daemon's
         registry commit fsync is in flight;
         persist is suppressed until the deferred
         refresh after the commit *)
      Result.map
        (fun () -> [])
        (Duck_fts.build_explicit mgr db name table column
           tokenizer)
  | "fts_refresh_deferred", [ name ] ->
      Result.map
        (fun () -> [])
        (Duck_fts.refresh_deferred mgr db name)
  | _ -> Duck_serve.other ("unknown op: " ^ op)

(* The helper process body ([duck fts-serve <db>
   <socket>]): one connection at a time, frames
   in the daemon protocol, reload on stat move,
   idle exit returning the index pages to the OS.
   Never takes the daemon lock, never writes the
   db file. *)
let fts_serve ~db_path ~socket_path =
  let mgr = Duck_fts.create_manager db_path in
  mgr.Duck_fts.drop_doc_rows <- true;
  (* Phase 257: after a build/materialize frame
     the major heap keeps the transient peak
     pages (max_overhead keeps auto-compaction
     off); compact once the heap has grown well
     past the last compacted size so burst RSS
     tracks the live index, not the build peak.
     Phase 259: runs from the idle wait, not
     right after the reply -- the next frame is
     typically a read-your-writes search queued
     behind the acked write, and compacting
     before reading it put the whole compaction
     on that search's latency.  A queued frame
     is served first; compaction happens in the
     first idle slice after it. *)
  let last_compact_heap = ref 0 in
  let last_activity = ref (Duck_db.monotonic_now ()) in
  (* Phase 270: lazy-form demotion bound.  The
     materialized build demotes at the first
     idle slice; the lazy decoded form (still
     ~14.6MiB helper Pss on the 20k shape)
     demotes only after this longer idle, so
     burst searches keep the decoded index and
     only a genuinely idle helper falls to the
     empty-manager floor.  0/invalid disables
     the lazy demotion. *)
  let demote_lazy_idle_s =
    match
      Sys.getenv_opt "OPENCODE_DUCK_FTS_DEMOTE_IDLE_MS"
    with
    | Some raw -> (
        match int_of_string_opt (String.trim raw) with
        | Some ms when ms > 0 ->
            Some (float_of_int (min ms 86_400_000) /. 1000.0)
        | _ -> None)
    | None -> Some 2.0
  in
  (* Phase 271: materialized-search count before
     the after-search demote to packed.  Demoting
     after the first search bounded the hot peak
     but made the immediate write+ryw search pay
     sidecar decode + full streaming sync
     (measured ryw median ~177-221ms against the
     phase260/261 100ms budget, vs incremental
     sync on the resident index); demoting only
     at idle leaves a steady search burst hot
     indefinitely.  The threshold bounds hot
     duration by search count while the
     create/search/write/ryw sequence stays
     resident.  0 disables, 1 is immediate. *)
  let demote_after_searches =
    match
      Sys.getenv_opt
        "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES"
    with
    | Some raw -> (
        match int_of_string_opt (String.trim raw) with
        | Some n when n >= 0 -> min n 1_000_000
        | _ -> 8)
    | None -> 8
  in
  let materialized_searches = ref 0 in
  let maybe_compact () =
    (* Phase 270: idle demotion first -- a built
       index demotes to its lazy sidecar form
       (see [Duck_fts.demote_idle]), then
       compaction returns the materialized
       pages.  Runs only in an idle slice, so a
       search queued right behind the build ack
       still hits the materialized index. *)
    let lazy_ok =
      match demote_lazy_idle_s with
      | Some bound ->
          Duck_db.monotonic_now () -. !last_activity >= bound
      | None -> false
    in
    let demoted = Duck_fts.demote_idle mgr ~lazy_ok in
    let heap = (Gc.quick_stat ()).Gc.heap_words in
    if
      demoted
      || (heap > 1_048_576
          && heap > !last_compact_heap * 5 / 4 + 262_144)
    then begin
      Gc.compact ();
      ignore (D.malloc_trim ());
      last_compact_heap :=
        (Gc.quick_stat ()).Gc.heap_words
    end
  in
  let db = ref None in
  let loaded_stat = ref None in
  let stat_of () =
    match Unix.stat db_path with
    | st ->
        Some
          ( st.Unix.st_ino, st.Unix.st_size, st.Unix.st_mtime,
            st.Unix.st_ctime )
    | exception Unix.Unix_error _ -> None
  in
  let current_db () =
    let st = stat_of () in
    match !db with
    | Some db when st = !loaded_stat -> Ok db
    | _ -> (
        (* Phase 260: advance the held generation in
           place when the file only grew by journal
           frames ([refresh_snapshot_classified],
           the daemon snapshot reader's shape):
           the db value keeps its identity, watched
           replay feeds the FTS incremental sync,
           and a read-your-writes search after an
           acked write no longer pays a full reload
           plus full-table diff.  Any doubt (replaced
           inode, shrink, growth past the cap,
           verify error) falls back to a full load,
           exactly as before. *)
        let refreshed =
          match !db with
          | Some held -> (
              match
                D.refresh_snapshot_classified held db_path
              with
              | Ok true -> Some held
              | Ok false | Error _ -> None)
          | None -> None
        in
        match refreshed with
        | Some held ->
            loaded_stat := st;
            Ok held
        | None -> (
            let loaded =
              if Sys.file_exists db_path then
                D.load_classified db_path
              else begin
                let fresh = D.open_db () in
                ignore (D.kv_init fresh);
                Ok fresh
              end
            in
            match loaded with
            | Ok fresh ->
                db := Some fresh;
                loaded_stat := st;
                Ok fresh
            | Error _ as e -> e))
  in
  let idle_s = fts_helper_idle_s () in
  let idle_due () =
    match idle_s with
    | None -> false
    | Some bound ->
        Duck_db.monotonic_now () -. !last_activity >= bound
  in
  let wait_readable fd =
    let rec go () =
      if idle_due () then false
      else
        match Unix.select [ fd ] [] [] 0.25 with
        | [], _, _ ->
            maybe_compact ();
            go ()
        | _ -> true
        | exception Unix.Unix_error _ -> true
    in
    go ()
  in
  match D.unlink_stale_socket socket_path with
  | Error _ as e -> e
  | Ok () ->
  let listen_fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Unix.set_close_on_exec listen_fd;
  Fun.protect
    ~finally:(fun () ->
      (try Unix.close listen_fd with Unix.Unix_error _ -> ());
      ignore (D.unlink_stale_socket socket_path))
    (fun () ->
      Unix.bind listen_fd (Unix.ADDR_UNIX socket_path);
      (* Phase 313: HUP/QUIT/XCPU clean exit, same
         rationale as the daemon (phase 309/313): the
         helper holds a plaintext index (a sealed
         main's work file) in memory -- SIGQUIT would
         core-dump it, SIGXCPU/HUP would leave a stale
         socket.  The daemon falls back in-process or
         respawns the helper on the next delegated op.
         TERM/INT keep the default disposition (the
         daemon's stop path owns those). *)
      let on_signal _ =
        ignore (D.unlink_stale_socket socket_path);
        exit 0
      in
      Sys.set_signal Sys.sighup (Sys.Signal_handle on_signal);
      Sys.set_signal Sys.sigquit (Sys.Signal_handle on_signal);
      Sys.set_signal Sys.sigxcpu (Sys.Signal_handle on_signal);
      (* phase 299: helper socket private before listen,
         same rule as the daemon socket *)
      (try Unix.chmod socket_path 0o600
       with Unix.Unix_error _ -> ());
      Unix.listen listen_fd 16;
      let rec accept_loop () =
        if not (wait_readable listen_fd) then Ok ()
        else
          match Unix.accept ~cloexec:true listen_fd with
          | exception Unix.Unix_error (Unix.EINTR, _, _) ->
              accept_loop ()
          | client_fd, _ ->
              last_activity := Duck_db.monotonic_now ();
              Fun.protect
                ~finally:(fun () ->
                  try Unix.close client_fd
                  with Unix.Unix_error _ -> ())
                (fun () ->
                  let rec frame_loop () =
                    if not (wait_readable client_fd) then ()
                    else
                      match Duck_serve.read_frame client_fd with
                      | Ok None -> ()
                      | Error e ->
                          (try
                             Duck_serve.write_frame client_fd
                               [ "0"; "err";
                                 D.error_kind_to_string e.kind;
                                 e.message ]
                           with Unix.Unix_error _ -> ())
                      | Ok (Some (id :: op :: args)) ->
                          last_activity := Duck_db.monotonic_now ();
                          let reply =
                            try
                              match current_db () with
                              | Error _ as e -> e
                              | Ok db ->
                                  fts_apply_mgr mgr db op args
                            with exn ->
                              (* Phase 312: helper allocation
                                 failure is classified, not a
                                 dead helper process; the
                                 daemon rolls a failed
                                 fts_create registry back and
                                 a search surfaces the error,
                                 exactly as other helper
                                 failures.  The index cache
                                 resyncs by trust stat on the
                                 next op. *)
                              (match exn with
                               | Out_of_memory ->
                                   Duck_serve.err
                                     D.Out_of_memory_error
                                     "fts helper: out of memory"
                               | Stack_overflow ->
                                   Duck_serve.other
                                     "fts helper: stack overflow"
                               | _ ->
                                   Duck_serve.other
                                     ("fts helper: "
                                      ^ Printexc.to_string exn))
                          in
                          (try
                             match reply with
                             | Ok payload ->
                                 Duck_serve.write_frame
                                   client_fd
                                   (id :: "ok" :: payload)
                             | Error e ->
                                 Duck_serve.write_frame
                                   client_fd
                                   [ id; "err";
                                     D.error_kind_to_string
                                       e.kind;
                                     e.message ]
                           with
                           | Out_of_memory | Stack_overflow ->
                               (* reply encode OOM: drop this
                                  connection, helper stays up
                                  for the daemon's reconnect *)
                               raise
                                 (Unix.Unix_error
                                    (Unix.EPIPE, "write", "")));
                          last_activity := Duck_db.monotonic_now ();
                          (* Phase 271: after
                             [demote_after_searches]
                             searches served from the
                             materialized build, demote
                             to the packed mmap form
                             right after the reply,
                             bounding hot duration under
                             a steady search burst that
                             grants no idle slice; later
                             searches evaluate packed.
                             Compact returns the
                             materialized pages. *)
                          if
                            (op = "fts_search"
                            || op = "fts_bm25")
                            && demote_after_searches > 0
                          then begin
                            incr materialized_searches;
                            if
                              !materialized_searches
                              >= demote_after_searches
                            then begin
                              materialized_searches := 0;
                              if
                                Duck_fts.demote_after_search
                                  mgr
                              then begin
                                Gc.compact ();
                                ignore (D.malloc_trim ());
                                last_compact_heap :=
                                  (Gc.quick_stat ())
                                    .Gc.heap_words
                              end
                            end
                          end;
                          frame_loop ()
                      | Ok (Some _) -> ()
                  in
                  try frame_loop ()
                  with
                  | Unix.Unix_error _ -> ()
                  | Out_of_memory | Stack_overflow ->
                      (* Phase 312: frame read/decode OOM
                         drops this connection only; the
                         helper process stays up. *)
                      ());
              (* no activity reset here: the idle
                 bound runs from the last frame, so a
                 held-open idle connection exits the
                 helper one bound after its last op *)
              accept_loop ()
      in
      accept_loop ())


let serve db socket busy =
  match
    Duck_serve.serve ~db_path:db ~socket_path:socket
      ~busy_timeout_ms:busy ~max_clients:max_int
      ~max_concurrent:128 ~install_signal_handlers:true ()
  with
  | Ok () -> 0
  | Error e -> classified_exit e

(* Phase 191: explicit orphan-daemon cleanup.  [db] is
   the duck file (same meaning as serve's <db>); the
   derived socket [<db>.sock] must identify as serving
   exactly that file or nothing is stopped. *)
let stop db =
  match Duck_serve.stop_daemon_file db with
  | Ok () ->
      Printf.printf "stopped daemon for %s\n%!" db;
      0
  | Error e -> classified_exit e

(* Phase 197: sealed conversion.  Factors come from
   the environment / key file only (Duck_sealed
   config); there is deliberately no --key flag,
   because argv is world-readable in
   /proc/<pid>/cmdline.  In-place when [dst] is
   omitted (atomic rewrite); a wrong factor is the
   unified not-a-database error. *)
let seal src dst =
  match Duck_sealed.config_of_env () with
  | Error e -> classified_exit e
  | Ok cfg ->
      let mode =
        Option.value cfg.Duck_sealed.cfg_mode
          ~default:Duck_sealed.Machine
      in
      (match
         Duck_sealed.seal_file ~mode
           ~passphrase:cfg.Duck_sealed.cfg_passphrase
           ~machine_id:(Some cfg.Duck_sealed.cfg_machine_id)
           src (Option.value dst ~default:src)
       with
       | Error e -> classified_exit e
       | Ok () ->
           Printf.printf "sealed %s mode=%s\n%!" src
             (Duck_sealed.mode_to_string mode);
           0)

let unseal src dst =
  match Duck_sealed.config_of_env () with
  | Error e -> classified_exit e
  | Ok cfg -> (
      match
        Duck_sealed.unseal_file
          ~passphrase:cfg.Duck_sealed.cfg_passphrase
          ~machine_id:(Some cfg.Duck_sealed.cfg_machine_id)
          src (Option.value dst ~default:src)
      with
      | Error e -> classified_exit e
      | Ok () ->
          Printf.printf "unsealed %s\n%!" src;
          0)

let sealed_info path =
  try
    (* Phase 220: header-only streaming scan; the
       whole-file read peaked at file size + heap slack
       for a command that needs no payload bytes. *)
    match Duck_sealed.info_file path with
    | Error e -> classified_exit e
    | Ok info ->
        (match info.Duck_sealed.info_mode with
         | None ->
             Printf.printf "plaintext bytes=%d\n%!"
               info.Duck_sealed.info_bytes
         | Some mode ->
             Printf.printf
               "sealed mode=%s iters=%d frames=%d \
                compressed=%d bytes=%d journal_frames=%d \
                journal_bytes=%d torn_bytes=%d\n%!"
               (Duck_sealed.mode_to_string mode)
               info.Duck_sealed.info_iters
               info.Duck_sealed.info_frames
               info.Duck_sealed.info_compressed
               info.Duck_sealed.info_bytes
               info.Duck_sealed.info_journal_frames
               info.Duck_sealed.info_journal_bytes
               info.Duck_sealed.info_torn_bytes);
        0
  with Sys_error msg -> error_exit msg

let run_dispatch args =
  match args with
  | [] -> usage_exit ()
  | [ ("--help" | "-h" | "help") ] ->
      print_string help;
      flush stdout;
      0
  | command :: rest -> (
      match (normalize_command command, rest) with
      | ("integrity-check" | "integrity" | "quick-check"), [ path ] ->
          integrity_check path
      | ("recover" | "salvage"), [ src; dst ] -> recover src dst
      | "truncate-invalid-tail", [ path ] ->
          truncate_invalid_tail path
      | ("dump" | "export"), [ path ] -> dump path None
      | ("dump" | "export"), [ path; file ] -> dump path (Some file)
      | ("import" | "restore" | "read"), [ dump_path; dst ] ->
          import dump_path dst
      | ("import-sqlite" | "export-sqlite"), _ -> (
          match !convert_hook with
          | Some hook -> (
              match hook (normalize_command command) rest with
              | Some code -> code
              | None -> usage_exit ())
          | None ->
              error_exit
                "sqlite conversion runs via `opencode duck                  import-sqlite/export-sqlite` (kept out of the                  standalone duck daemon binary for RSS)")
      | "backup", [ src; dst ] -> backup src dst
      | "vacuum", [ path ] -> vacuum path
      | ("checkpoint" | "wal-checkpoint"), [ path ] ->
          checkpoint path None
      | ("checkpoint" | "wal-checkpoint"), [ path; mode ] ->
          checkpoint path (Some mode)
      | "pragma", path :: spec :: rest -> pragma path spec rest
      | "analyze", [ path ] -> analyze path None
      | "analyze", [ path; table ] -> analyze path (Some table)
      | "reindex", [ path ] -> reindex path None
      | "reindex", [ path; name ] -> reindex path (Some name)
      | "fts-serve", [ db; socket ] -> (
          (* phase 256: FTS helper process body,
             spawned by the daemon (see Duck_serve) *)
          match
            fts_serve ~db_path:db
              ~socket_path:socket
          with
          | Ok () -> 0
          | Error e -> classified_exit e)
      | "serve", [ db; socket ] -> serve db socket 0
      | "serve", [ db; socket; "--busy-timeout-ms"; n ] -> (
          match int_of_string_opt n with
          | Some busy when busy >= 0 -> serve db socket busy
          | _ -> usage_exit ())
      | "stop", [ db ] -> stop db
      | "seal", [ src ] -> seal src None
      | "seal", [ src; dst ] -> seal src (Some dst)
      | "unseal", [ src ] -> unseal src None
      | "unseal", [ src; dst ] -> unseal src (Some dst)
      | "sealed-info", [ path ] -> sealed_info path
      | _ ->
          prerr_endline
            ("Error: unknown duck command or wrong arguments: "
            ^ String.concat " " args);
          usage_exit ())

(* Phase 300: a write to a redirected stdout/stderr
   past RLIMIT_FSIZE (dump > file) now returns EFBIG
   instead of killing the CLI by SIGXFSZ (Duck_db
   ignores the signal); surface it as the usual
   classified [Error: ...] exit 1, never an uncaught
   Sys_error traceback.  The partial stdout file is
   the redirect's own semantics, as with sqlite. *)
let run args =
  try run_dispatch args with
  | Sys_error msg -> error_exit msg
  | Unix.Unix_error (e, _, _) ->
      error_exit (Unix.error_message e)
  | Out_of_memory ->
      (* Phase 312: allocation failure in a CLI command
         (vacuum/checkpoint/dump/serve startup under a
         memory limit) is a classified [Error: ...]
         exit 1, not a [Fatal error] traceback exit 2.
         The command did not ack; a write command's
         outcome is unknown (atomic rename / journal
         torn-tail rules keep the file loadable), so
         verify with integrity-check before retrying. *)
      error_exit
        "out of memory (command did not complete; \
         outcome unknown, run integrity-check)"
  | Stack_overflow ->
      error_exit
        "stack overflow (command did not complete; \
         outcome unknown, run integrity-check)"
