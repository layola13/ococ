(* /memory indicator (user addition 2026-12-25): brain icon in
   the composer info bar while global memory is on. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("memory_indicator: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let () =
  check "wide label" (Tui.memory_indicator_label ~terminal_width:160 = "🧠 memory");
  check "narrow label icon only"
    (Tui.memory_indicator_label ~terminal_width:40 = "🧠");
  let session = Session.create "ses_memory_indicator" in
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let off = Tui.footer_line ~width:160 ~home:true tui in
  check "off shows no icon" (not (contains off "🧠"));
  let on = Tui.footer_line ~width:160 ~home:true ~memory:true tui in
  check "on shows icon+label" (contains on "🧠 memory");
  check "on keeps commands hint" (contains on "ctrl+p");
  check "on keeps agents hint" (contains on "shift+tab");
  let narrow = Tui.footer_line ~width:40 ~home:true ~memory:true tui in
  check "narrow keeps icon" (contains narrow "🧠");
  check "narrow drops label" (not (contains narrow "memory"));
  Tui_app.set_memory_indicator true;
  check "app state on" (Tui_app.memory_indicator_is_enabled ());
  Tui_app.set_memory_indicator false;
  check "app state off" (not (Tui_app.memory_indicator_is_enabled ()));
  print_endline "test_memory_indicator ok"
