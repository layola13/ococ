(* Stub face for Message.Identifier: scripted ascending ids,
   mirrored by PtHost.identifiers in the SLA harness. *)
module Identifier = struct
  let script : string list ref = ref []
  let ascending () =
    match !script with
    | x :: rest -> script := rest; x
    | [] -> "00000000000000000000000000"
end
