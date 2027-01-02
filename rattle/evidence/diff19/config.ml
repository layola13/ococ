(* Oracle substitute, slice 19: Config.t field subset shared
   by the flags segment (extra, lib/config.ml line 94) and
   managed_policy (policies, line 80); both declarations
   verbatim from the type t record, lines 68-95. empty
   mirrors lib/config.ml empty restricted to these fields
   (policies = None line 110, extra = [] line 120). *)
type t = {
  policies : Json.t list option;
  extra : (string * Json.t) list;
}

let empty = { policies = None; extra = [] }
