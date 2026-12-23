(* Oracle mirror of tui_host pure assembly contract.
   Semantics copied from lib/tui_notty.ml take_resize,
   lib/tui_live.ml drive/isatty gate, lib/tui_wiring.ml
   file_candidates caps/skip set. *)
let esc s =
  let b = Buffer.create 64 in
  String.iter
    (fun c ->
      let n = Char.code c in
      if n >= 32 && n <= 126 && c <> '\\' then Buffer.add_char b c
      else Buffer.add_string b (Printf.sprintf "\\x%02x" n))
    s;
  Buffer.contents b

let line name value = Printf.printf "%s=%s\n" name value
let i name v = line name (string_of_int v)
let b name v = line name (if v then "true" else "false")

let enter_seq = "\027[?1049h\027[?25l\027[?1000h\027[?1006h\027[?2004h\027[>3u"
let restore_seq =
  "\027[<u"
  ^ "\027[?1003l\027[?1002l\027[?1000l\027[?1005l\027[?1015l\027[?1006l"
  ^ "\027[?2004l\027[?1004l\027[?2026l\027[?1049l"
  ^ "\027[0 q\027[?25h\027[0m"

let () =
  line "enter_seq" (esc enter_seq);
  line "restore_seq" (esc restore_seq);
  b "raw.active0" false;
  i "raw.leave_idle" 0;
  b "face.tty.interactive" true;
  b "face.tty.line" false;
  b "face.pipe.interactive" false;
  b "face.pipe.line" true;
  let last = ref (80, 24) and pending = ref None in
  let take () =
    match !pending with
    | None -> 0
    | Some size ->
        pending := None;
        if size = !last then 0
        else begin
          last := size;
          1
        end
  in
  i "resize.take0" (take ());
  pending := Some (80, 24);
  i "resize.take_same" (take ());
  pending := Some (100, 40);
  pending := Some (120, 40);
  i "resize.take_changed" (take ());
  i "resize.last_cols" (fst !last);
  i "resize.take_again" (take ());
  let skip n = List.mem n [ ".git"; "node_modules"; "_build"; ".opencode" ] in
  b "walk.skip_git" (skip ".git");
  b "walk.skip_nm" (skip "node_modules");
  b "walk.skip_src" (skip "src");
  let allowed count depth elapsed = count < 2000 && depth <= 8 && elapsed <= 2000 in
  b "walk.ok" (allowed 0 0 0);
  b "walk.cap" (allowed 2000 0 0);
  b "walk.depth" (allowed 0 9 0);
  b "walk.deadline" (allowed 0 0 2001);
  (* pump: begin render, event render+poll, ask 2 renders,
     settle once *)
  let renders = ref 0 and polls = ref 0 and asks = ref 0 and settles = ref 0 in
  let settled = ref false and error = ref "" and interrupted = ref false in
  let settle e =
    if not !settled then begin
      settled := true;
      incr settles;
      error := if !interrupted then "interrupted" else e;
      incr renders
    end
  in
  incr renders;
  incr renders; incr polls; i "pump.ev1" 0;
  incr asks; renders := !renders + 2;
  incr renders; incr polls; i "pump.ev2" 0;
  settle "";
  settle "late";
  i "pump.renders" !renders;
  i "pump.polls" !polls;
  i "pump.asks" !asks;
  i "pump.settles" !settles;
  line "pump.error" !error;
  renders := 1; polls := 0; settles := 0; settled := false; interrupted := true;
  incr renders; incr polls; i "pump.int_ev" 1;
  settle "boom";
  line "pump.int_error" !error;
  i "pump.int_settles" !settles;
  (* entry assembly mirror: bin/main.ml daemon gate,
     Cli.dispatch order, Cli.run guard + NO_PROXY merge *)
  let basename p =
    match String.rindex_opt p '/' with
    | None -> p
    | Some i -> String.sub p (i + 1) (String.length p - i - 1)
  in
  line "entry.basename" (basename "/usr/bin/opencode-pty");
  let is_daemon a0 a1 has env =
    has && a1 = "daemon" && (basename a0 = "opencode-pty" || env)
  in
  b "entry.daemon_name" (is_daemon "/x/opencode-pty" "daemon" true false);
  b "entry.daemon_env" (is_daemon "/x/opencode" "daemon" true true);
  b "entry.daemon_no" (is_daemon "/x/opencode" "daemon" true false);
  b "entry.daemon_arg" (is_daemon "/x/opencode-pty" "run" true true);
  let dispatch = function
    | "run" -> 1 | "mini" -> 2 | "auth" -> 3 | "login" -> 4
    | "models" -> 5 | "session" -> 6 | "debug" -> 7 | "acp" -> 8
    | "stats" -> 9 | "service" -> 10 | "serve" -> 11 | "mcp" -> 12
    | "plugin" -> 13 | "upgrade" | "update" -> 14 | "uninstall" -> 15
    | "api" -> 16 | "reload" -> 17 | "machine" -> 18 | "pair" -> 19
    | _ -> 0
  in
  i "entry.dispatch_root" (dispatch "--help");
  i "entry.dispatch_run" (dispatch "run");
  i "entry.dispatch_serve" (dispatch "serve");
  i "entry.dispatch_update" (dispatch "update");
  i "entry.dispatch_pair" (dispatch "pair");
  i "entry.empty_kind" 0;
  i "entry.root_kind" 2;
  b "entry.root_interactive" true;
  i "entry.serve_kind" 3;
  i "entry.serve_dispatch" (dispatch "serve");
  b "entry.serve_line" true;
  i "entry.guard_break" 130;
  i "entry.guard_handler" 1;
  i "entry.guard_exit" 7;
  let no_proxy upper lower =
    let seen = Hashtbl.create 16 in
    [ upper; lower; "127.0.0.1,localhost,::1" ]
    |> List.concat_map (fun v ->
           String.split_on_char ',' v |> List.map String.trim
           |> List.filter (fun e ->
                  e <> "" && not (Hashtbl.mem seen e)
                  && (Hashtbl.add seen e (); true)))
    |> String.concat ","
  in
  line "entry.no_proxy"
    (no_proxy " example.com, localhost " "example.com,,10.0.0.1");
  line "entry.no_proxy_empty" (no_proxy "" "")
  ;
  (* face fill: live winsize first, env fallback, clamp *)
  i "fill.live_cols" 120;
  i "fill.live_rows" 40;
  i "fill.stderr_kind" 1;
  i "fill.env_cols" 80;
  i "fill.env_rows_clamp" 1000;
  i "fill.stdin_unknown_kind" 2;
  b "fill.unknown_line" true;
  i "fill.env_int_neg" (-12);
  i "fill.env_int_plus" 7;
  i "fill.env_int_junk" 80;
  (* session lifecycle masks: enter 1+4+16, suspend/resume,
     signal restore exactly once, suspended signal no re-restore *)
  i "sess.enter" 21;
  i "sess.enter_again" 0;
  i "sess.suspend" 42;
  i "sess.resume" 21;
  i "sess.signal_term" 42;
  i "sess.exit_code" 143;
  i "sess.restores" 2;
  i "sess.after_done" 0;
  i "sess2.enter" 21;
  i "sess2.suspend" 42;
  i "sess2.signal_suspended" 0;
  i "sess2.exit_code" 130;
  i "sess2.restores" 1;
  i "sess3.enter_fail" 0;
  i "sess3.exit_code" 1;
  (* step/render coalescing *)
  i "step.tick_dirty" 3;
  i "step.tick_clean" 2;
  i "step.key" 0;
  i "step.tick_after_key" 3;
  i "step.resize_same" 0;
  i "step.resize_changed" 1;
  i "step.transport" 1;
  i "step.ask" 1;
  i "step.settle" 1;
  i "step.suspend" 8;
  i "step.resume" 17;
  i "step.eof" 4;
  i "step.after_done" 0;
  i "step.renders" 8;
  i "step.exit_code" 0;
  (* external editor mirror: lib/tui_input.ml open_editor *)
  let editor_command visual editor =
    if visual <> "" then visual else editor
  in
  line "editor.cmd_visual" (editor_command "code -w" "vi");
  line "editor.cmd_editor" (editor_command "" "vi");
  line "editor.cmd_none" (editor_command "" "");
  let normalize content =
    let strip suffix =
      if String.ends_with ~suffix content then
        let body =
          String.sub content 0 (String.length content - String.length suffix)
        in
        if String.contains body '\n' || String.contains body '\r' then content
        else body
      else content
    in
    if String.ends_with ~suffix:"\r\n" content then strip "\r\n"
    else if String.ends_with ~suffix:"\n" content then strip "\n"
    else content
  in
  line "editor.norm_lf" (normalize "hello\n");
  line "editor.norm_crlf" (normalize "hello\r\n");
  line "editor.norm_multi" (esc (normalize "a\nb\n"));
  line "editor.norm_only_lf" (normalize "\n");
  line "editor.norm_none" (normalize "hello");
  let parts editor =
    String.split_on_char ' ' editor |> List.filter (fun p -> p <> "")
  in
  i "editor.parts" (List.length (parts " code  -w --wait "));
  line "editor.program" (List.hd (parts "  code -w"));
  line "editor.temp" (Printf.sprintf "%d.md" 1766534400123);
  (* editor flow masks: write1 suspend2 spawn4 remove8 resume16
     apply32; write failure raises before suspend *)
  i "editor.begin" 1;
  i "editor.write_ok" (2 + 4);
  i "editor.exit_content" (8 + 16 + 32);
  i "editor.outcome" 4;
  i "editor.resumes" 1;
  i "editor.removes" 1;
  i "editor2.begin_none" 0;
  i "editor2.outcome" 1;
  line "editor2.error" "Set $VISUAL or $EDITOR to open an external editor";
  i "editor3.begin" 1;
  i "editor3.write_fail" 0;
  i "editor3.resumes" 0;
  i "editor4.exit_empty" (8 + 16);
  i "editor4.outcome" 3;
  i "editor5.exit_code_mask" (8 + 16);
  line "editor5.error" (Printf.sprintf "Editor exited with code %d" 3);
  i "editor6.signal_mask" (8 + 16);
  line "editor6.error" (Printf.sprintf "Editor exited with signal %d" 9);
  i "editor7.spawn_err_mask" (8 + 16);
  line "editor7.error" "No such file or directory";
  i "editor.suspend_mask" (1 + 2);
  i "editor.resume_mask" (1 + 2 + 4 + 8);
  i "term.suspend_mask" (1 + 2 + 4 + 8);
  i "term.suspend_windows" 0;
  (* transport drive mirror: lib/tui_live.ml drive *)
  let keep p = List.mem p [ "quota"; "rate-limit"; "internal" ] in
  b "drive.keep_quota" (keep "quota");
  b "drive.keep_rate" (keep "rate-limit");
  b "drive.keep_other" (keep "auth");
  i "drive.provider_ok" 0;
  i "drive.provider_quota" (1 + 2);
  i "drive.provider_auth" 1;
  i "drive.begin" 1;
  i "drive.event" 1;
  i "drive.ask_begin" (1 + 16);
  i "drive.ask_reply" (1 + 32);
  i "drive.ok" (1 + 2);
  i "drive.outcome" 1;
  i "drive.renders" 5;
  i "drive.settles" 1;
  i "drive.after_done" 0;
  i "drive2.interrupt_event" (1 + 4);
  i "drive2.result_after_abort" (1 + 2);
  i "drive2.outcome" 3;
  i "drive3.error_quota" (1 + 2 + 8);
  i "drive3.outcome" 2;
  i "drive4.interrupted_stream" (1 + 2);
  i "drive4.outcome" 3;
  i "drive5.finish_error" (1 + 2);
  i "drive5.outcome" 2
