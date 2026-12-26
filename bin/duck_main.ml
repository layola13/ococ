(* Phase 198: the standalone [duck] binary -- the duck
   database as its own executable, shipped beside
   [opencode] and [sqrequest] in the release stage
   (package/bin/{opencode,duck,sqrequest}), the way
   sqlite ships as its own program.  This is a thin
   shell only: every command is Duck_cli.run, the same
   wiring [opencode duck ...] uses (serve/stop, the
   recovery family, pragma/analyze/reindex, sealed
   conversion), so the standalone and the ococ
   subcommand share one semantics and cannot drift.
   A leading [duck] token is accepted and stripped, so
   both argv shapes work:
     duck serve <db> <socket>      (standalone)
     duck duck serve <db> <socket> (the phase-190
       OPENCODE_DUCK_DAEMON_EXE spawn shape)
   Auto-spawn (Duck_client.resolve_daemon_exe) prefers
   this binary beside the ococ executable and falls
   back to ococ's own [duck serve] only when it is
   absent, recording the fallback in the daemon log. *)

let standalone_help =
  String.concat "\n"
    [
      "DESCRIPTION";
      "  Duck database -- standalone binary (same commands";
      "  as `opencode duck <command>`, one shared semantics)";
      "";
      "USAGE";
      "  duck <command> [args]";
      "  duck serve <db> <socket> [--busy-timeout-ms N]";
      "  duck stop <db>";
      "";
      "  Run `duck help` for the full command list.";
      "";
    ]

let () =
  (* Same SIGPIPE discipline as bin/main.ml: a closed
     reader must surface as EPIPE, not kill the daemon. *)
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  (* Phase 218 memory tuning, mirroring bin/main.ml's
     space_overhead choice plus a small minor heap: the
     default 256k-word (2 MiB) minor heap alone put a
     floor under daemon peak RSS, and keyed scans that
     allocate many short-lived key cells promoted into
     a major heap sized by that floor.  32k words
     (256 KiB) measured flat point-query peak across
     10k/50k/100k rows with no visible scan-time cost;
     the trade is more frequent minor collections on
     allocation-heavy bulk work. *)
  Gc.set
    {
      (Gc.get ()) with
      Gc.space_overhead = 40;
      Gc.max_overhead = 500;
      Gc.minor_heap_size = 32768;
    };
  let args = Array.to_list Sys.argv |> List.tl in
  let args =
    match args with "duck" :: rest -> rest | _ -> args
  in
  match args with
  | [] ->
      prerr_string standalone_help;
      exit 1
  | [ ("--help" | "-h") ] ->
      print_string standalone_help;
      flush stdout;
      exit 0
  | _ ->
      exit
        (Ocaml_opencode_lib.Duck_cli.run args)
