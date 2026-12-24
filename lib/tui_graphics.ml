(* Lite: Kitty/Sixel terminal graphics are not included; images
   render as halfblock cells. *)
type protocol = Kitty | Sixel | Blocks
let protocol_name = function Kitty -> "kitty" | Sixel -> "sixel" | Blocks -> "blocks"
let thumbnail_fps = function Kitty -> 15 | Sixel -> 10 | Blocks -> 12
let protocol () = Blocks
let kitty_encode ~id:_ ~width:_ ~height:_ ~cols:_ ~rows:_ _pixels = ""
let kitty_delete ~id:_ = ""
let sixel_encode ~width:_ ~height:_ _pixels = ""
