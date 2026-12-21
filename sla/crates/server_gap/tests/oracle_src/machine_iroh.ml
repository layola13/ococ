(* Face for Machine_iroh: relays type and relay_mode_of verbatim
   from lib/machine_iroh.ml. *)

type relays = string list option

let relay_mode_of ~offline (relays : relays) =
  if (not offline) && match relays with Some (_ :: _) -> true | _ -> false
  then Machine_link.Custom_relays
  else Machine_link.Public_relays
