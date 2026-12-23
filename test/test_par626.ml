(* par626: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   component/dialog-skill.tsx, editor.ts, util/locale.ts,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   jobs-tab,terminals-tab,context}.tsx/ts).

   Gap fixed: session.interrupt in component/prompt/index.tsx
   increments a count on every press and schedules that press's
   own setTimeout(..., 5000) to zero it; no press, the
   status-leaving-running effect, or resetComposer cancels an
   earlier timer. So esc, esc (interrupt), esc re-arms, but the
   first press's timer still lands 5s after the first press and
   disarms the new arm early -- the next esc re-arms instead of
   interrupting. The replica modelled the arm as a single
   armed-at timestamp with a plain 5s window, so that sequence
   interrupted. Tui_live now keeps the pending clear deadlines
   (interrupt_clear_at) and every press stacks its own;
   begin/settle zero the arm but keep the timers, merge_live
   preserves them across stream renders, and the foreign-owned
   path in tui_app shares interrupt_press. The boundary
   convention is unchanged: a second esc at exactly +5s still
   interrupts (the timer/key race at the exact deadline).

   Probes pin promptFooterLayout's shedding order
   (feature-plugins/prompt/footer.tsx): extras shed from the
   tail (subagent breakdown before cache %) while shortcuts
   still fit, then shortcuts drop, then core, leaving
   shortcuts-only and finally nothing. The editor-context
   subsystem and the composer draft media strip remain the
   known gaps recorded earlier, not new findings. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par626: " ^ name)

let esc = `Key (`Escape, [])

let running () =
  let session = Session.create_new () in
  let tui =
    Tui.create ~model:"test-model" ~provider:"test" ~directory:"/tmp"
      ~color_enabled:false session
  in
  Tui_live.begin_turn ~now:100. (Tui_live.create tui) "go"

let press state now = Tui_live.step_term_event ~now state esc

let armed state = state.Tui_live.interrupt_armed_at <> None

let () =
  (* plain double-esc still interrupts, exact +5s boundary too *)
  let state = running () in
  let state, action = press state 101. in
  check "first esc arms" (action = Tui_live.Continue && armed state);
  let _, action = press state 106. in
  check "esc at exactly +5s interrupts" (action = Tui_live.Interrupt);
  (* arm expires once the deadline passes *)
  let state = running () in
  let state, _ = press state 101. in
  let state = Tui_live.tick ~now:106. state in
  check "tick at deadline keeps arm" (armed state);
  let state = Tui_live.tick ~now:106.1 state in
  check "tick past deadline disarms" (not (armed state));
  let _, action = press state 106.2 in
  check "esc after expiry re-arms" (action = Tui_live.Continue);

  (* the gap: esc 101, esc 102 interrupts, esc 103 re-arms, but
     the 101 press's timer lands at 106 and disarms the 103 arm,
     so esc at 106.2 re-arms instead of interrupting *)
  let state = running () in
  let state, _ = press state 101. in
  let state, action = press state 102. in
  check "second esc interrupts" (action = Tui_live.Interrupt);
  check "interrupt disarms" (not (armed state));
  let state, action = press state 103. in
  check "third esc re-arms" (action = Tui_live.Continue && armed state);
  check "three timers pending"
    (state.Tui_live.interrupt_clear_at = [ 106.; 107.; 108. ]);
  let state = Tui_live.tick ~now:106.1 state in
  check "first timer disarms later arm" (not (armed state));
  let state, action = press state 106.2 in
  check "esc after early disarm re-arms, not interrupt"
    (action = Tui_live.Continue && armed state);
  let _, action = press state 106.3 in
  check "next esc interrupts" (action = Tui_live.Interrupt);

  (* the interrupting press's own timer also stacks: arm 101,
     interrupt 102 (timer 107), re-arm 106.5 after the first
     timer landed, then the 107 timer disarms it *)
  let state = running () in
  let state, _ = press state 101. in
  let state, _ = press state 102. in
  let state, action = press state 106.5 in
  check "re-arm after first timer" (action = Tui_live.Continue && armed state);
  let state = Tui_live.tick ~now:107.1 state in
  check "interrupt press timer disarms" (not (armed state));

  (* leaving the run zeroes the arm but not the timers: arm in
     one turn, settle, begin a new turn, re-arm, and the old
     timer still lands on schedule *)
  let state = running () in
  let state, _ = press state 101. in
  let state, _ = Tui_live.finish_turn state in
  check "settle disarms" (not (armed state));
  check "settle keeps timers" (state.Tui_live.interrupt_clear_at = [ 106. ]);
  let state = Tui_live.begin_turn ~now:102. state "again" in
  let state, action = press state 103. in
  check "new turn esc arms" (action = Tui_live.Continue && armed state);
  let state = Tui_live.tick ~now:106.1 state in
  check "previous turn timer disarms new arm" (not (armed state));

  (* a press itself applies due timers even without a tick *)
  let state = running () in
  let state, _ = press state 101. in
  let state, _ = press state 102. in
  let state, _ = press state 103. in
  let _, action = press state 106.2 in
  check "press past first timer re-arms" (action = Tui_live.Continue);

  (* promptFooterLayout shedding: core 15 wide joined, +cache 27,
     +sub 39, shortcuts add 16; available = width - min(28,
     width/2) *)
  let core = [ "10K ctx"; "$0.50" ] in
  let extras = [ "90% cache"; "$0.10 sub" ] in
  let shortcuts = [ "esc interrupt" ] in
  let layout width =
    Tui_util.prompt_footer_layout ~width ~core ~extras ~shortcuts
  in
  check "footer sheds sub before cache"
    (layout 80 = (core @ [ "90% cache" ], true));
  check "footer sheds all extras before shortcuts"
    (layout 60 = (core, true));
  check "footer drops shortcuts before core" (layout 50 = (core, false));
  check "footer core exactly fits" (layout 30 = (core, false));
  check "footer shortcuts only" (layout 28 = ([], true));
  check "footer nothing fits" (layout 24 = ([], false));
  check "footer empty usage keeps shortcuts"
    (Tui_util.prompt_footer_layout ~width:80 ~core:[] ~extras:[]
       ~shortcuts
     = ([], true));
  check "footer empty everything"
    (Tui_util.prompt_footer_layout ~width:80 ~core:[] ~extras:[]
       ~shortcuts:[]
     = ([], false));

  print_endline "test_par626 ok"
