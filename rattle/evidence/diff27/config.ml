(* Oracle stub: Config subset identity_wire touches
   (provider name/identity, t identities/providers),
   field shapes verbatim from lib/config.ml:42-95. *)
type provider = { name : string option; identity : string option }

type t = {
  providers : (string * provider) list option;
  identities : (string * Json.t) list option;
}
