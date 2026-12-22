(* Scripted face for lib/message.ml's Identifier module: the
   real ascending() is time+counter+random based and cannot be
   mirrored deterministically, so the oracle returns a fixed
   26-char suffix (12 hex chars + 14 base62 chars, same shape
   as the original). The SLA port takes the same suffix as the
   scripted face argument to sc_workspace_id_create. Only the
   surface schema_contracts.ml uses is provided. *)

module Identifier = struct
  let ascending () = "000000000001ABCDEFGHIJKLMN"
end
