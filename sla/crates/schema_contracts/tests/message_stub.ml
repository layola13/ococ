(* Verbatim closure face of lib/message.ml reached by
   lib/schema_contracts.ml: Message.Identifier.ascending
   (lib/message.ml lines 13-54) is wall-clock + random host
   state, so the stub returns the fixed 26-char suffix the
   SLA harness injects into sc_workspace_id_create. *)
module Identifier = struct
  let ascending () = "0123456789abABCDEFGHIJKLMN"
end
