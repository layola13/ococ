(* par641: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   mini/{turn-summary.ts,runtime.queue.ts,scrollback.shared.ts},
   util/duration.ts, cli-rs ui/locale.rs, plus the sidebar/diff/
   form surfaces the par601-637 rescans already locked).

   Provable gap fixed: the mini turn-summary duration was a local
   format ("3m05s", minutes unbounded past an hour, %.1f tie-to-even)
   instead of runtime.queue.ts's
   Locale.duration(Math.max(0, Date.now() - start)) -- util/
   duration.ts tiers 850ms / 12.4s / 3m 5s / 2h 10m / 1d 4h with
   toFixed(1) rounding an exact tie up. Mini_live.format_duration
   now delegates to the shared Tui_message.duration_ms. The probes
   below pin every tier boundary and the locale.rs tie cases. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par641: " ^ name)

let () =
  let fmt = Mini_live.format_duration in
  (* sub-second: integer ms, floored *)
  check "zero" (fmt 0. = "0ms");
  check "sub-ms floors" (fmt 0.0009 = "0ms");
  check "850ms" (fmt 0.85 = "850ms");
  check "999ms" (fmt 0.999 = "999ms");
  (* seconds tier: toFixed(1), exact tie up (locale.rs cases) *)
  check "1s" (fmt 1. = "1.0s");
  check "12.4s" (fmt 12.4 = "12.4s");
  check "tie 1.25 up" (fmt 1.25 = "1.3s");
  check "tie 2.25 up" (fmt 2.25 = "2.3s");
  check "1.45 below tie" (fmt 1.45 = "1.4s");
  check "1.35" (fmt 1.35 = "1.4s");
  check "59.9s stays seconds" (fmt 59.9 = "59.9s");
  (* minutes tier: "3m 5s", space, no zero pad *)
  check "60s is 1m 0s" (fmt 60. = "1m 0s");
  check "185s is 3m 5s" (fmt 185. = "3m 5s");
  check "3599s is 59m 59s" (fmt 3599. = "59m 59s");
  (* hours tier *)
  check "3600s is 1h 0m" (fmt 3600. = "1h 0m");
  check "7800s is 2h 10m" (fmt 7800. = "2h 10m");
  check "86399s is 23h 59m" (fmt 86399. = "23h 59m");
  (* days tier is the top unit *)
  check "86400s is 1d 0h" (fmt 86400. = "1d 0h");
  check "100800s is 1d 4h" (fmt 100800. = "1d 4h");
  check "30d" (fmt (30. *. 86400.) = "30d 0h");
  print_endline "par641 ok"
