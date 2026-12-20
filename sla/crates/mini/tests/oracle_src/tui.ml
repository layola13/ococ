(* Face of lib/tui.ml for the mini differential: the three
   width helpers lib/mini.ml aliases, verbatim from lib/tui.ml
   lines 179-186, plus a terminal_size stub (only the excluded
   terminal loop reads it). *)
let text_width = Tui_util.string_width

let truncate width s =
  if text_width s <= width then s else Tui_util.take_width s width

let pad width s =
  let s = truncate width s in
  s ^ String.make (max 0 (width - text_width s)) ' '

let terminal_size () = (80, 24)
