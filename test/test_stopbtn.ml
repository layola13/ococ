(* Stop button + esc coalescing (user 2026-12-31): button
   label replaces esc-interrupt English, esc double-press
   semantics unchanged, ESC ESC in one read (Alt+Escape)
   counts as the two physical presses. *)
open Ocaml_opencode_lib

let check name cond =
  if not cond then begin
    Printf.eprintf "FAIL %s\n" name;
    exit 1
  end

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i = i + m <= n && (String.sub hay i m = needle || go (i + 1)) in
  go 0

let () =
  let hint =
    Tui_message.interrupt_hint ~color:false ~armed:false ()
  in
  check "button label" (contains hint "\u{25a0} \u{505c}\u{6b62} esc");
  check "no english" (not (contains hint "interrupt"));
  (* Alt+Escape (coalesced double esc) fires immediately *)
  let session = Session.create_new () in
  let tui =
    Tui.create ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let live = Tui_live.create tui in
  let live, fired =
    Tui_live.interrupt_press_event live 1000.
      (`Key (`Escape, [ `Meta ]))
  in
  check "alt-esc coalesced fires" fired;
  check "alt-esc disarmed" (live.Tui_live.interrupt_armed_at = None);
  (* plain esc: first arms, second within window fires *)
  let live, fired1 =
    Tui_live.interrupt_press_event live 2000. (`Key (`Escape, []))
  in
  check "first esc arms only" (not fired1);
  let _live, fired2 =
    Tui_live.interrupt_press_event live 2003. (`Key (`Escape, []))
  in
  check "second esc fires" fired2;
  (* second esc after window re-arms (original 5s semantics) *)
  let live, _ =
    Tui_live.interrupt_press_event live 3000. (`Key (`Escape, []))
  in
  let _live, fired3 =
    Tui_live.interrupt_press_event live 3006. (`Key (`Escape, []))
  in
  check "late second esc re-arms" (not fired3);
  (* click stop button: find its row in the rendered frame *)
  let session = Session.create ~title:"Stop" "ses_stopbtn" in
  Session.add_user session "hello";
  let tui =
    Tui.create ~agent:"build" ~model:"zzmodel" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let state = Tui_app.create ~width:160 ~height:45 tui in
  let state =
    {
      state with
      Tui_app.live = Tui_live.begin_turn state.Tui_app.live "go";
    }
  in
  let lines = Tui_app.render_lines ~width:160 ~height:45 state in
  let row =
    List.fold_left
      (fun acc (i, line) ->
        if contains line "\u{25a0}" then Some (i, line) else acc)
      None
      (List.mapi (fun i line -> (i, line)) lines)
  in
  (match row with
   | None -> check "stop button rendered" false
   | Some (y, _line) ->
       let state, _ =
         Tui_app.step_term_event state (`Mouse (`Press `Left, (12, y), []))
       in
       let _state, action =
         Tui_app.step_term_event state (`Mouse (`Release, (12, y), []))
       in
       check "click stop interrupts" (action = Tui_app.Interrupt));
  print_endline "test_stopbtn ok"
