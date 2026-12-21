(* Face for Machine_iroh: relays type and relay_mode_of verbatim
   from lib/machine_iroh.ml; listen records the call (the lib
   listen always answers the no-binding error, ignored by
   registry_of). *)

type relays = string list option

let relay_mode_of ~offline (relays : relays) =
  if (not offline) && match relays with Some (_ :: _) -> true | _ -> false
  then Machine_link.Custom_relays
  else Machine_link.Public_relays

let listen registry ~admit:_ ?(offline = false) ?(relays : relays = None) () =
  ignore offline;
  ignore relays;
  registry.Machine_link.listen_calls <- registry.Machine_link.listen_calls + 1;
  Error "no iroh binding"
