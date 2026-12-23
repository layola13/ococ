let () =
  (* Writing to a pipe whose reader exited (curl/sqrequest
     child, closed stdout) must surface as EPIPE, not kill
     the process with SIGPIPE (audit test_tool_web rc=141). *)
  (try Sys.set_signal Sys.sigpipe Sys.Signal_ignore with Invalid_argument _ -> ());
  (* Windows CRT text mode translates \n -> \r\n on pipes,
     corrupting HTTP heads (\r\r\n) and binary bodies. *)
  (try set_binary_mode_in stdin true with _ -> ());
  (try set_binary_mode_out stdout true with _ -> ());
  (try set_binary_mode_out stderr true with _ -> ());
  (* Memory red line (low-spec machines): space_overhead 40
     (upstream 7e2dc3b), automatic compaction only as an emergency
     brake, idle-time compaction from the TUI loop -- see
     lib/gc_policy.ml (stutter R1 without the memory cost of never
     compacting). *)
  (* --mem <MB> / --mem=<MB>: memory tier for this session (see
     Gc_policy.tier). Taken out of argv before anything else reads
     it and exported as OPENCODE_MEM so children (pty daemon,
     subagents) run in the same tier. *)
  let argv =
    (* only a parseable budget is stripped: "--mem hi" is not a
       tier and must not swallow the prompt *)
    let valid_mb mb =
      let mb = String.trim (String.lowercase_ascii mb) in
      let mb =
        if String.length mb > 1 && mb.[String.length mb - 1] = 'm' then
          String.sub mb 0 (String.length mb - 1)
        else mb
      in
      match int_of_string_opt mb with Some n -> n > 0 | None -> false
    in
    let rec strip acc = function
      | "--mem" :: mb :: rest when valid_mb mb ->
          Unix.putenv "OPENCODE_MEM" mb;
          strip acc rest
      | a :: rest
        when String.length a > 6 && String.sub a 0 6 = "--mem="
             && valid_mb (String.sub a 6 (String.length a - 6)) ->
          Unix.putenv "OPENCODE_MEM" (String.sub a 6 (String.length a - 6));
          strip acc rest
      | "--" :: rest -> List.rev_append acc ("--" :: rest)
      | a :: rest -> strip (a :: acc) rest
      | [] -> List.rev acc
    in
    match Array.to_list Sys.argv with
    | [] -> Sys.argv
    | a0 :: rest -> Array.of_list (a0 :: strip [] rest)
  in
  at_exit (fun () ->
      Ocaml_opencode_lib.Debug_log.log "process at_exit");
  Ocaml_opencode_lib.Gc_policy.configure ();
  Ocaml_opencode_lib.Gc_policy.start_reclaimer ();
  Ocaml_opencode_lib.Memdiag.start ();
  (* The same binary is the opencode-pty daemon when spawned as one
     (argv0 opencode-pty, or the marker the daemon transport sets when
     it execs itself): opencode-pty daemon --runtime-dir <root>
     --name <id>. *)
  let is_daemon =
    Array.length argv > 1
    && argv.(1) = "daemon"
    && (Filename.basename argv.(0) = "opencode-pty"
       || Sys.getenv_opt "OPENCODE_PTY_DAEMON_CHILD" = Some "1")
  in
  if is_daemon then
    exit
      (Ocaml_opencode_lib.Pty.Persistent.daemon_main
         (Array.to_list argv |> List.tl))
  else exit (Ocaml_opencode_lib.Cli.run argv)
