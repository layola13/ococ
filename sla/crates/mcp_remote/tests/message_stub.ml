(* Message stub face: verbatim json type from lib/message.ml
   (the only Message surface lib/stream.ml touches). *)

type json =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of json list
  | Object of (string * json) list
