(* Oracle stub: fingerprint verbatim from cat-sla lib/shared_cache.ml lines 52-54 (frozen oracle). *)
(* A short, one-way stand-in for a secret in a cache key. *)
let fingerprint secret =
  String.sub (Provider_bedrock.sha256_hex secret) 0 16
