(* Scripted face: the two Tui functions lib/tui_screens.ml calls,
   verbatim from lib/tui.ml (text_width/truncate delegate to the
   real lib/tui_util.ml compiled alongside). *)
let text_width = Tui_util.string_width

let truncate width s =
  if text_width s <= width then s else Tui_util.take_width s width
