(* Oracle face for Tui: the text_width/truncate/pad surface
   used by Tui_sidebar, copied verbatim from lib/tui.ml.
   The full module is not needed by the tui_sidebar oracle. *)

let text_width = Tui_util.string_width

let truncate width s =
  if text_width s <= width then s else Tui_util.take_width s width

let pad width s =
  let s = truncate width s in
  s ^ String.make (max 0 (width - text_width s)) ' '

