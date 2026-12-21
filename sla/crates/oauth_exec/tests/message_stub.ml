(* Message face used by lib/credential.ml + lib/oauth_exec.ml:
   Identifier.ascending only, scripted as a zero-padded counter
   byte-mirroring the SLA host id_counter. *)
module Identifier = struct
  let counter = ref 0
  let reset () = counter := 0
  let ascending () =
    incr counter;
    Printf.sprintf "%06d" !counter
  let descending () = ascending ()
end
