(* Substitute stub for lib/message.ml, slice25 oauth_refresh.
   Credential (verbatim) references only
   Message.Identifier.ascending (lib/credential.ml:47), whose
   oracle shape is lib/message.ml:13-53 (26 chars: 12 lowercase
   hex of time/counter, then 14 base62 random chars). This stub
   keeps the shape but is deterministic (counter only, no clock
   or randomness) so probe/differential output is stable; the
   generated id is never part of oauth_refresh semantics.
   Renamed to message.ml at compile time. *)

module Identifier = struct
  let counter = ref 0

  let ascending () =
    incr counter;
    Printf.sprintf "%012x%014d" !counter !counter

  let descending () = ascending ()
end
