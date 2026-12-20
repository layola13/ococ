(* Stub face for lib/message.ml: only Identifier.descending is
   used by lib/blob_store.ml (create_id). The real one mixes the
   wall clock and Random (lib/message.ml lines 13-54), which no
   differential can mirror, so the oracle scripts the exact
   26-char suffixes and the SLA harness injects the same script
   into BsHost.id_seq (see sla/GAPS.md ADnext-blob_store-2). *)
module Identifier = struct
  let script : string list ref = ref []

  let set_script ids = script := ids

  let descending () =
    match !script with
    | id :: rest ->
        script := rest;
        id
    | [] -> failwith "message stub: identifier script exhausted"
end
