open Ocaml_opencode_lib

(* Spinner YOYO smoothness (user screenshot 2026-12-29: esc
   interrupt blocks limp while thinking / tool running).
   Measured root causes: the drive ticker polled every 16ms and
   gated the 40ms knight-rider step on elapsed>=40ms, quantizing
   the beat to 48-50ms (pty p50=50ms); the frame was counted per
   tick, so any stall slow-motioned the animation instead of
   catching up. The original drives spinners from a shared
   animation clock (deltaTime accumulation), independent of
   model events. Pin: frame is wall-clock derived, tick is
   identity inside one beat, and a long stall lands directly on
   the clock's frame (footer + transcript running rows share it). *)

let check name cond = if not cond then failwith ("spinner_clock: " ^ name)

let () =
  check "beat 40ms" (Tui_live.animation_frame 1000.0 = 25000);
  check "same beat same frame"
    (Tui_live.animation_frame 1000.0 = Tui_live.animation_frame 1000.039);
  check "next beat +1"
    (Tui_live.animation_frame 1000.04 = Tui_live.animation_frame 1000.0 + 1);
  check "stall catches up, no slow motion"
    (Tui_live.animation_frame 1001.0 - Tui_live.animation_frame 1000.0 = 25);
  (* braille transcript spinner is frame/2 = 80ms original cadence *)
  check "braille 80ms"
    (Tui_live.animation_frame 1000.08 / 2
     = Tui_live.animation_frame 1000.0 / 2 + 1);
  print_endline "spinner_clock ok"
