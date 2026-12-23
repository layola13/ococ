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
  i "step.exit_code" 0
