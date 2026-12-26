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
  (* Phase 218/220 memory tuning: the default 256k-word
     (2 MiB) minor heap alone put a floor under daemon
     peak RSS, and keyed scans that allocate many
     short-lived key cells promoted into a major heap
     sized by that floor.  Phase 220 A/B on the 100k-row
     synthetic fixture (batch import / row_list / point
     query, median VmHWM): 32k words + space_overhead 40
     gave import/list/point about 12.8/10.2/8.8 MiB;
     8k words (64 KiB) + space_overhead 20 gave about
     12.3/9.3/8.4 MiB with import and scan times inside
     run-to-run noise.  Phase 221, after the batch
     payload-direct path and the allocation-free key
     scan, 4k words (32 KiB) + space_overhead 10
     measured import/point/list medians about
     9448/6612/7320 KiB at 100k rows against
     10032/6648/7468 for 8k/20 at phase 220; list scan
     time rose about 0.25s -> 0.32s, import and point
     times inside noise.  Phase 222, after the
     tokenizer/client module splits: space_overhead 7
     + minor heap 2k words measured import/point/list
     medians about 9320/5920/6908 KiB at 100k rows
     against 9568/6080/6952 for 10/4k, import time
     inside noise; space_overhead 5 saved a little
     more import peak but cost about a quarter more
     import time, and 2 was slower still, so 7 is the
     knee.  The trade is more frequent
     minor/major collections on allocation-heavy bulk
     work; the embedded library keeps the host's GC
     settings.  Phase 225: an explicit OCAMLRUNPARAM
     wins over these defaults (the runtime has already
     applied it), so GC matrices are reproducible
     without a rebuild; unset keeps the tuned values. *)
  (match Sys.getenv_opt "OCAMLRUNPARAM" with
   | Some _ -> ()
   | None ->
       Gc.set
         {
           (Gc.get ()) with
           Gc.space_overhead = 7;
           Gc.max_overhead = 500;
           Gc.minor_heap_size = 2048;
         });
  (* Phase 226/227 memory: evict cold loader pages
     before any command runs, so the daemon's peak is
     set by serving, not by the relocation table the
     loader faulted in.  The pre-main constructor
     (bin/duck_cold_ctor.c) already ran the first pass
     before module init; this is the second pass for
     anything init refaulted.  OPENCODE_DUCK_DROP_MASK
     overrides the section mask in both passes (0
     disables, for measurement).  No-op off Linux;
     pages refault if ever touched. *)
  ignore
    (Ocaml_opencode_lib.Duck_db.drop_cold_pages_mask
       (match Sys.getenv_opt "OPENCODE_DUCK_DROP_MASK" with
        | Some m -> (
            match int_of_string_opt m with
            | Some n -> n
            | None -> -1)
        | None -> -1));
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
