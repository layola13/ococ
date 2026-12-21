(* Oracle face: fingerprint verbatim from lib/shared_cache.ml. *)

let fingerprint secret =
  String.sub (Provider_bedrock.sha256_hex secret) 0 16
