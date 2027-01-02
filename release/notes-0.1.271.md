ococ 0.1.271 (linux-x64)

Sections carried on top of 0.1.270:

- serve compressible content-type list (par802):
  compression now models the original Effect
  defaultCompressible list, so only text/*,
  application/json, javascript, xml, image/svg+xml,
  application/wasm and +json/+xml suffix types are
  compressed; binary bodies are sent as-is and Vary
  keeps only Origin for incompressible types.
  Red probe 37/67 to 67/67.
- serve brotli compression + Vary early-return
  exactness (par803): br is preferred over
  gzip/deflate like the original, via a pure-OCaml
  brotli stored encoder (RFC 7932, no libbrotli
  linked), and 204/304, already-encoded and
  no-transform responses no longer gain a spurious
  Vary: Accept-Encoding. Red probe 16/34 to 34/34.
- serve Accept-Encoding negotiation exactness
  (par804): wildcard * covers unlisted codings, any
  malformed member rejects the whole header, and a
  duplicated coding's last member wins, matching the
  original parseAcceptEncoding/negotiate.
  Red probe 28/42 to 42/42.
- lite16/lite10: version-synced to 0.1.271, no
  plugins at all, and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code still
  linked into the lite binaries is a known residual
  the user ruled to leave for now.

Residuals: real-device unverified; lite idle RSS above
tier names under the PIE caliber; serve schema/text
derived, not dual-serve diffed, clone 2.5.1 text
against the 2.6.6 baseline; brotli output is stored
encoding, so its compression ratio is not the
original's; long-tail mime-db extensions beyond the
common table still fall back to
application/octet-stream.
