ococ 0.1.273 (linux-x64)

Sections carried on top of 0.1.272:

- serve fs Range x-original-method spoof
  exactness (par808): a client-supplied
  x-original-method pseudo header is dropped at
  parse time, so it can no longer suppress Range
  handling on a GET; a real HEAD still returns the
  whole representation headers without a body.
- lite16/lite10: version-synced to 0.1.273, no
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
