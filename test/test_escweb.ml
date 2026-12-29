open Ocaml_opencode_lib

(* Esc interrupt in web-container terminals (Google Cloud Shell
   screenshot: esc pressed twice, still "esc again to interrupt").
   The web terminal coalesces the two presses into one read, and
   same-read ESC ESC decodes as one Alt+Escape event (original
   parser behavior, pinned by test_esc2/test_par78), which the
   interrupt path ignored; a slow second press could also land
   after the 5s arm window (or an earlier press's timer, par626)
   and merely re-arm.

   Deviation, web containers only (Image_web_preview detection)
   plus one general rule:
   - Alt+Escape has no default binding anywhere (keybind table
     checked: only plain "escape" is bound), so while Running it
     counts as one session.interrupt press in every environment.
   - In a web container that one event is two coalesced presses,
     so it counts as two presses at the interrupt layer (the
     decoder still emits one Alt+Escape event; non-Running esc
     behavior is untouched).
   - In a web container the arm window widens 5s -> 15s; the
     per-press timer stacking of the original (par626) is kept. *)

let check name cond = if not cond then failwith ("escweb: " ^ name)

let esc = `Key (`Escape, [])
let meta_esc = `Key (`Escape, [ `Meta ])

let clear_web_env () =
  List.iter
    (fun name -> Unix.putenv name "")
    [
      "CLOUD_SHELL";
      "GOOGLE_CLOUD_SHELL";
      "DEVSHELL_PROJECT_ID";
      "WEB_HOST";
      "CODESPACES";
      "GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN";
      "GITPOD_WORKSPACE_ID";
    ]

let set_web_env () =
  clear_web_env ();
  Unix.putenv "CLOUD_SHELL" "true";
  Unix.putenv "WEB_HOST" "example.invalid"

let running_live () =
  let session = Session.create_new () in
  let tui =
    Tui.create ~model:"test-model" ~provider:"test" ~directory:"/tmp"
      ~color_enabled:false session
  in
  Tui_live.begin_turn ~now:100. (Tui_live.create tui) "go"

let armed state = state.Tui_live.interrupt_armed_at <> None
let press state now event = Tui_live.step_term_event ~now state event

let () =
  clear_web_env ();
  check "not web container" (not (Image_web_preview.is_web_container ()));

  (* decoder unchanged: same-read pair is one Alt+Escape event *)
  let d = Tui_notty.create_input_decoder () in
  Tui_notty.decoder_feed d "\027\027";
  (match Tui_notty.decoder_next d with
   | Some (`Key (`Escape, mods)) ->
       check "decoder meta" (List.mem `Meta mods);
       check "decoder one event" (Tui_notty.decoder_next d = None)
   | _ -> failwith "escweb: decoder pair");

  (* --- non-web: single esc only arms --- *)
  let state = running_live () in
  let state, action = press state 101. esc in
  check "single esc arms only"
    (action = Tui_live.Continue && armed state);
  (* interval second press interrupts *)
  let _, action = press state 103. esc in
  check "second esc interrupts" (action = Tui_live.Interrupt);

  (* --- non-web: meta-escape is one press --- *)
  let state = running_live () in
  let state, action = press state 101. meta_esc in
  check "meta-escape arms (one press)"
    (action = Tui_live.Continue && armed state);
  let _, action = press state 102. esc in
  check "plain esc after meta arm interrupts"
    (action = Tui_live.Interrupt);
  let state = running_live () in
  let state, _ = press state 101. esc in
  let _, action = press state 102. meta_esc in
  check "meta-escape after arm interrupts" (action = Tui_live.Interrupt);
  ignore state;

  (* --- non-web: alt+other key is not a press --- *)
  let state = running_live () in
  let state, action = press state 101. (`Key (`ASCII 'x', [ `Meta ])) in
  check "alt+x does not arm"
    (action = Tui_live.Continue && not (armed state));

  (* --- non-web: meta-escape while idle does nothing --- *)
  let session = Session.create_new () in
  let tui =
    Tui.create ~model:"test-model" ~provider:"test" ~directory:"/tmp"
      ~color_enabled:false session
  in
  let state = Tui_live.create tui in
  let state, action = press state 101. meta_esc in
  check "idle meta-escape inert"
    (action = Tui_live.Continue && not (armed state));

  (* --- non-web: 5s window unchanged --- *)
  let state = running_live () in
  let state, _ = press state 101. esc in
  let state, action = press state 107. esc in
  check "esc after 5s re-arms" (action = Tui_live.Continue && armed state);

  (* --- web container --- *)
  set_web_env ();
  check "web container" (Image_web_preview.is_web_container ());

  (* coalesced ESC ESC (one meta event) interrupts at once *)
  let state = running_live () in
  let state, action = press state 101. meta_esc in
  check "web coalesced pair interrupts"
    (action = Tui_live.Interrupt && not (armed state));

  (* armed, then coalesced pair: fires, does not re-arm *)
  let state = running_live () in
  let state, _ = press state 101. esc in
  check "web single esc arms only" (armed state);
  let state, action = press state 102. meta_esc in
  check "web armed+meta interrupts, no re-arm"
    (action = Tui_live.Interrupt && not (armed state));

  (* widened window: second press at +10s still interrupts *)
  let state = running_live () in
  let state, _ = press state 101. esc in
  let _, action = press state 111. esc in
  check "web esc at +10s interrupts" (action = Tui_live.Interrupt);
  (* past the widened window it re-arms *)
  let state = running_live () in
  let state, _ = press state 101. esc in
  let state, action = press state 117. esc in
  check "web esc at +16s re-arms"
    (action = Tui_live.Continue && armed state);

  (* per-press timers still stack (par626) at the widened
     window: arm 101, fire 102, re-arm 103, the 101 timer
     lands at 116 and disarms the 103 arm *)
  let state = running_live () in
  let state, _ = press state 101. esc in
  let state, action = press state 102. esc in
  check "web second esc interrupts" (action = Tui_live.Interrupt);
  let state, _ = press state 103. esc in
  check "web third esc re-arms" (armed state);
  let state = Tui_live.tick ~now:116.1 state in
  check "web first timer disarms later arm" (not (armed state));

  (* --- Tui_app layer: meta-escape reaches the interrupt
     branch (bound session.interrupt is plain escape only) --- *)
  clear_web_env ();
  let app_running () =
    let session = Session.create ~title:"Escweb" "ses_escweb" in
    Session.add_user session "hello";
    let tui =
      Tui.create ~agent:"build" ~model:"zzmodel" ~provider:"p0"
        ~directory:"/tmp/proj" ~color_enabled:false session
    in
    let state = Tui_app.create ~width:100 ~height:30 tui in
    {
      state with
      Tui_app.live = Tui_live.begin_turn state.Tui_app.live "go";
    }
  in
  let state = app_running () in
  let state, action = Tui_app.step_term_event state meta_esc in
  check "app meta-escape arms"
    (action = Tui_app.Continue
    && state.live.Tui_live.interrupt_armed_at <> None);
  let _, action = Tui_app.step_term_event state meta_esc in
  check "app second meta-escape interrupts" (action = Tui_app.Interrupt);
  (* web: one coalesced pair interrupts through the app layer *)
  set_web_env ();
  let state = app_running () in
  let state, action = Tui_app.step_term_event state meta_esc in
  check "app web coalesced pair interrupts"
    (action = Tui_app.Interrupt
    && state.live.Tui_live.interrupt_armed_at = None);
  (* --- mini: same coalescing, same rule --- *)
  clear_web_env ();
  check "mini decode pair"
    (Mini.decode_keys "\027\027" = [ Mini.Alt_escape ]);
  check "mini decode alt+other" (Mini.decode_keys "\027x" = [ Mini.Other ]);
  check "mini decode single esc" (Mini.decode_keys "\027" = [ Mini.Escape ]);
  let mini_running () =
    let session = Session.create_new () in
    let state = Mini.create session in
    { state with Mini.phase = Mini.Running }
  in
  let state = mini_running () in
  let state, action = Mini.step state Mini.Alt_escape in
  check "mini meta arms"
    (action = Mini.Continue && state.Mini.interrupt_armed);
  let _, action = Mini.step state Mini.Alt_escape in
  check "mini second meta interrupts" (action = Mini.Interrupt);
  let state = mini_running () in
  let state, _ = Mini.step state Mini.Escape in
  let _, action = Mini.step state Mini.Alt_escape in
  check "mini armed+meta interrupts" (action = Mini.Interrupt);
  (* idle and shell meta are inert *)
  let session = Session.create_new () in
  let state = Mini.create session in
  let state, action = Mini.step state Mini.Alt_escape in
  check "mini idle meta inert"
    (action = Mini.Continue && not state.Mini.interrupt_armed);
  let state = { (mini_running ()) with Mini.mode = Mini.Shell } in
  let state, action = Mini.step state Mini.Alt_escape in
  check "mini shell meta inert"
    (action = Mini.Continue && state.Mini.mode = Mini.Shell
    && not state.Mini.interrupt_armed);
  (* web: coalesced pair interrupts at once *)
  set_web_env ();
  let state = mini_running () in
  let state, action = Mini.step state Mini.Alt_escape in
  check "mini web pair interrupts"
    (action = Mini.Interrupt && not state.Mini.interrupt_armed);
  clear_web_env ();
  print_endline "test_escweb ok"
