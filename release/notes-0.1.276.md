ococ 0.1.276 (linux-x64)

Sections carried on top of 0.1.275:

- serve header-line whitespace exactness (par812):
  whitespace before the colon, leading SP/HTAB and
  obs-fold lines are llhttp's bare 400 instead of
  being trimmed into valid headers.
- serve request-line/framing exactness (par813):
  padded request lines and chunked+content-length
  are llhttp's bare 400, merged duplicate
  content-length parses as a list, non-digit lengths
  rejected.
- lite16/lite10: version-synced to 0.1.276, no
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
