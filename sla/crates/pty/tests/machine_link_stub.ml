(* Stub face for Machine_link: base64_decode verbatim from
   lib/machine_link.ml (delegates to Http_server). *)
let base64_decode text =
  match Http_server.base64_decode text with
  | Some bytes -> Some bytes
  | None -> None
