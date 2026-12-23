(* par645: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   component/session-tabs.tsx createMarquee/createTabMarquee +
   util/marquee.ts, and the cli-rs tabs/marquee.rs twin).

   Gap fixed: the tab hover marquee stepped immediately on
   hover, looped forever, and did not scroll at all with
   config.animations off. Upstream createMarquee waits
   MARQUEE_DELAY 600ms, lands on offset 1, steps every
   MARQUEE_INTERVAL 80ms for exactly one cycle, then rests at
   offset 0 (active stays set, so re-entering the same tab
   does not restart it; entering a fitting tab or leaving
   resets). Animations gate only the leading fade's 0.25s
   tween (createAnimatable enabled: animations) -- the scroll
   runs with animations off and the fade jumps instead
   (cli-rs tabs/marquee.rs: "As in TypeScript the scroll runs
   with animations off too; only that fade jumps"). ococ now
   carries the waiting/scrolling/done phases and the leading
   tween in Tui_app state, and both tab renderers scroll the
   hovered title regardless of animations, taking the leading
   opacity from the state instead of snapping it to 1. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par645: " ^ name)

let close a b = abs_float (a -. b) < 1e-9

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let long_title = "A very long session title that cannot fit in one tab cell"

let make_state () =
  let session = Session.create_new () in
  let tui =
    Tui.create ~model:"m0" ~provider:"p0" ~directory:"/tmp/proj" session
  in
  let tabs =
    Tui_sidebar.create_tabs
      [
        Tui_sidebar.make_tab ~title:long_title "ses_long";
        Tui_sidebar.make_tab ~title:"Short" "ses_short";
      ]
      "ses_short"
  in
  Tui_app.create ~width:160 ~height:40 ~tabs tui

let offset state = state.Tui_app.tab_marquee_offset
let leading state = state.Tui_app.tab_marquee_leading

(* --- delay, step cadence, leading tween --- *)

let () =
  let state = make_state () in
  let state =
    Tui_app.tab_marquee_enter ~now:1000. state (Some "ses_long")
  in
  check "enter rests at start" (offset state = 0);
  check "waiting wakes the loop" (Tui_app.animation_active state);
  let state = Tui_app.tick ~now:1000.59 state in
  check "no step before 600ms delay" (offset state = 0);
  let state = Tui_app.tick ~now:1000.6 state in
  check "delay lands on offset 1" (offset state = 1);
  check "leading tween starts at 0" (close (leading state) 0.);
  let state = Tui_app.tick ~now:1000.681 state in
  check "80ms step" (offset state = 2);
  (* smoothstep(0.081/0.25 = 0.324) = 0.246903552 *)
  check "leading eases in" (close (leading state) 0.246903552);
  let state = Tui_app.tick ~now:1000.72 state in
  check "no step inside interval" (offset state = 2);
  (* smoothstep(0.12/0.25 = 0.48) = 0.470016 *)
  check "leading keeps easing" (close (leading state) 0.470016);
  let state = Tui_app.tick ~now:1000.851 state in
  check "leading settles at 1" (close (leading state) 1.);
  check "leading tween done" (state.Tui_app.tab_marquee_leading_at = None)

(* --- exactly one cycle, then rest; same tab does not restart --- *)

let () =
  let cycle = Tui_sidebar.marquee_cycle_width long_title in
  let state = make_state () in
  let state = Tui_app.tab_marquee_enter ~now:2000. state (Some "ses_long") in
  let state = Tui_app.tick ~now:2000.61 state in
  let rec run state now max_offset steps =
    if state.Tui_app.tab_marquee_done || steps > cycle + 50 then
      (state, now, max_offset)
    else
      let now = now +. 0.081 in
      let state = Tui_app.tick ~now state in
      run state now (max max_offset (offset state)) (steps + 1)
  in
  let state, now, max_offset = run state 2000.61 1 0 in
  check "cycle done" state.Tui_app.tab_marquee_done;
  check "last offset is cycle-1" (max_offset = cycle - 1);
  check "rests at title start" (offset state = 0);
  check "not scrolling after cycle"
    (not state.Tui_app.tab_marquee_scrolling);
  (* leading fades back out over 0.25s, then the loop can sleep *)
  check "fade-out pending" (Tui_app.animation_active state);
  let state = Tui_app.tick ~now:(now +. 0.3) state in
  check "leading back to 0" (close (leading state) 0.);
  check "resting marquee does not animate"
    (not (Tui_app.animation_active state));
  let state = Tui_app.tick ~now:(now +. 10.) state in
  check "no second cycle" (offset state = 0);
  (* re-entering the same tab is a no-op *)
  let state =
    Tui_app.tab_marquee_enter ~now:(now +. 20.) state (Some "ses_long")
  in
  let state = Tui_app.tick ~now:(now +. 30.) state in
  check "same tab does not restart"
    (offset state = 0 && state.Tui_app.tab_marquee_done);
  (* entering a fitting tab resets; the long tab can scroll again *)
  let state =
    Tui_app.tab_marquee_enter ~now:(now +. 40.) state (Some "ses_short")
  in
  let state = Tui_app.tick ~now:(now +. 50.) state in
  check "fitting tab static"
    (offset state = 0 && not (Tui_app.animation_active state));
  let state =
    Tui_app.tab_marquee_enter ~now:(now +. 60.) state (Some "ses_long")
  in
  let state = Tui_app.tick ~now:(now +. 60.59) state in
  check "re-enter waits again" (offset state = 0);
  let state = Tui_app.tick ~now:(now +. 60.61) state in
  check "re-enter scrolls again" (offset state = 1);
  (* leaving resets *)
  let state = Tui_app.tab_marquee_enter ~now:(now +. 61.) state None in
  let state = Tui_app.tick ~now:(now +. 62.) state in
  check "leave resets"
    (offset state = 0 && not (Tui_app.animation_active state))

(* --- animations off: scroll runs, leading jumps --- *)

let () =
  let cycle = Tui_sidebar.marquee_cycle_width long_title in
  let state = Tui_app.apply_animations (make_state ()) false in
  check "animations off" (not (Tui_app.animations_enabled state));
  let state = Tui_app.tab_marquee_enter ~now:3000. state (Some "ses_long") in
  check "waiting wakes loop animations off"
    (Tui_app.animation_active state);
  let state = Tui_app.tick ~now:3000.61 state in
  check "scrolls animations off" (offset state = 1);
  check "leading jumps to 1" (close (leading state) 1.);
  check "no tween animations off"
    (state.Tui_app.tab_marquee_leading_at = None);
  let rec run state now steps =
    if state.Tui_app.tab_marquee_done || steps > cycle + 50 then state
    else run (Tui_app.tick ~now:(now +. 0.081) state) (now +. 0.081) (steps + 1)
  in
  let state = run state 3000.61 0 in
  check "cycle completes animations off" state.Tui_app.tab_marquee_done;
  check "leading jumps back to 0" (close (leading state) 0.);
  check "resting animations off"
    (not (Tui_app.animation_active state))

(* --- renderers scroll the hovered title animations off --- *)

let () =
  let title = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ" in
  let cycle = Tui_sidebar.marquee_cycle_width title in
  let tabs =
    Tui_sidebar.create_tabs
      [ Tui_sidebar.make_tab ~title "ses_long" ]
      "ses_long"
  in
  let rail offset leading =
    Tui_sidebar.render_tabs ~color:false ~animations:false
      ~hovered:"ses_long" ~marquee_offset:offset
      ~marquee_leading:leading ~width:30 ~height:6 tabs
    |> String.concat "\n"
  in
  check "rail at rest shows title start"
    (contains (rail 0 0.) "0123456789");
  check "rail wraps through the gap animations off"
    (contains (rail (cycle - 2) 1.) "\u{00b7} 012");
  let strip offset leading =
    Tui_sidebar.render_tabs_horizontal ~color:false ~animations:false
      ~hovered:"ses_long" ~marquee_offset:offset
      ~marquee_leading:leading ~width:60 tabs
  in
  check "strip wraps through the gap animations off"
    (contains (strip (cycle - 2) 1.) "\u{00b7} 012");
  (* the leading opacity reaches the fade: same offset, the
     leading cells tint differently at 0 vs 1 *)
  let strip_color leading =
    Tui_sidebar.render_tabs_horizontal ~color:true ~animations:true
      ~hovered:"ses_long" ~marquee_offset:8 ~marquee_leading:leading
      ~width:60 tabs
  in
  check "leading opacity paints" (strip_color 0. <> strip_color 1.);
  print_endline "par645 ok"
