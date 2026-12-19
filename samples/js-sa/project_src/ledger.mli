(* Multi-file --project sample, unit 1 of 3: a tiny ledger with
   an interface, so the frontend's ocamldep ordering and the
   stock-ocamlc .cmi step both have something to chew on. *)

type entry = { account : string; amount : int; memo : string }

type t

val empty : t
val post : t -> entry -> t
val balance : t -> string -> int
val accounts : t -> string list
val entries_for : t -> string -> entry list
val total : t -> int
