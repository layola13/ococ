(* Tui face stub: text_width/truncate verbatim from
   lib/tui.ml lines 179-183 (the only Tui surface
   lib/tui_message.ml reaches); the real lib/tui_util.ml
   provides string_width/take_width. *)

let text_width = Tui_util.string_width

let truncate width s =
  if text_width s <= width then s else Tui_util.take_width s width
