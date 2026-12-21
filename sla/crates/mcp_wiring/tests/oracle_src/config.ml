(* Oracle face for Config: only the fields the MCP faces read. *)

type t = { extra : (string * Json.t) list; policies : Json.t list option }

let empty = { extra = []; policies = None }
