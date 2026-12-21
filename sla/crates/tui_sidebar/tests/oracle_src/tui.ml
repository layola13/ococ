(* Stub face for lib/tui.ml: only the three text helpers
   lib/tui_sidebar.ml uses, verbatim from lib/tui.ml. *)
let text_width = Tui_util.string_width

let truncate width s =
  if text_width s <= width then s else Tui_util.take_width s width

let pad width s =
  let s = truncate width s in
  s ^ String.make (max 0 (width - text_width s)) ' '
