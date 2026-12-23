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
let restore_seq = "\027[<u\027[?2004l\027[?1006l\027[?1000l\027[?25h\027[?1049l"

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
  i "pump.int_settles" !settles
