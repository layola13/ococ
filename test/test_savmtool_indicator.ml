(* cxu-savmtool indicator (user 2026-12-25, like /memory):
   icon only 🛠 in the composer info bar while savmtool is
   on, via the prompt.footer.indicator plugin slot. *)

open Ocaml_opencode_lib

let check name cond =
  if not cond then failwith ("savmtool_indicator: " ^ name)

let contains haystack needle =
  let hl = String.length haystack and nl = String.length needle in
  let rec go i =
    i + nl <= hl && (String.sub haystack i nl = needle || go (i + 1))
  in
  nl = 0 || go 0

let () =
  check "indicator slot mounted home"
    (List.mem "prompt.footer.indicator"
       (Tui_slot.mounted_paths ~home:true ~sidebar:false));
  check "indicator slot mounted session"
    (List.mem "prompt.footer.indicator"
       (Tui_slot.mounted_paths ~home:false ~sidebar:true));
  let session = Session.create "ses_savmtool_indicator" in
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  let off = Tui.footer_line ~width:160 ~home:true tui in
  check "off shows no icon" (not (contains off "🛠"));
  let on =
    Tui.footer_line ~width:160 ~home:true ~indicators:[ "🛠" ] tui
  in
  check "on shows icon only" (contains on "🛠");
  check "on no savmtool text" (not (contains on "savmtool"));
  check "on keeps commands hint" (contains on "commands");
  check "on keeps agents hint" (contains on "agents");
  let both =
    Tui.footer_line ~width:160 ~home:true ~memory:true
      ~indicators:[ "🛠" ] tui
  in
  check "beside memory" (contains both "🧠 memory" && contains both "🛠");
  check "both keep commands" (contains both "commands");
  let narrow =
    Tui.footer_line ~width:40 ~home:true ~indicators:[ "🛠" ] tui
  in
  check "narrow keeps icon" (contains narrow "🛠");
  (* all plugins on in a narrow column: indicators shed from
     the end instead of the row truncating the commands hint *)
  let crowded =
    Tui.footer_line ~width:60 ~home:true ~memory:true
      ~indicators:
        [ "📁 a b c d e f +8"; "🛠"; "🛡"; "\027[34;1mP\027[0m" ]
      tui
  in
  check "crowded fits row" (Tui.text_width crowded <= 60);
  check "crowded keeps commands" (contains crowded "commands");
  check "crowded keeps memory" (contains crowded "🧠");
  print_endline "test_savmtool_indicator ok"
