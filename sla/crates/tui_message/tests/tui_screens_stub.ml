(* Tui_screens face stub: format_reset_time verbatim from
   lib/tui_screens.ml lines 1325-1330 (the only Tui_screens
   surface lib/tui_message.ml reaches). The objdiff script
   runs the oracle with TZ=UTC0 and the SLA harness injects
   TmHost.tz_offset_min = 0. *)

let format_reset_time ms =
  let tm = Unix.localtime (ms /. 1000.) in
  let hour = tm.Unix.tm_hour in
  let suffix = if hour < 12 then "AM" else "PM" in
  let hour12 = match hour mod 12 with 0 -> 12 | h -> h in
  Printf.sprintf "%d:%02d %s" hour12 tm.Unix.tm_min suffix
