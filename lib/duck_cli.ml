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
      "  dump <db> [file]              .dump: SQL-style export";
      "  import <dump> <dst>           rebuild a db from a dump";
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
  match Duck_client.stop_daemon_file db with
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
    let ic = open_in_bin path in
    let data =
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () -> In_channel.input_all ic)
    in
    match Duck_sealed.info_bytes data with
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

let run args =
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
      | ("dump" | "export"), [ path ] -> dump path None
      | ("dump" | "export"), [ path; file ] -> dump path (Some file)
      | ("import" | "restore" | "read"), [ dump_path; dst ] ->
          import dump_path dst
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
