ococ 0.1.274 (linux-x64)

Sections carried on top of 0.1.273:

- serve x-expect-unread spoof exactness
  (par809): a client-supplied x-expect-unread
  pseudo header is dropped at parse time; the
  unread-Expect state now travels out of band
  from read_request, so a forged header can no
  longer suppress the request body or break
  keep-alive, while a real Expect still works.
- lite16/lite10: version-synced to 0.1.274, no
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
