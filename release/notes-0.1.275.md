ococ 0.1.275 (linux-x64)

Sections carried on top of 0.1.274:

- serve x-http-version duplicate + response
  pseudo-header exactness (par810): a
  client-supplied x-http-version copy is dropped
  at parse so only the request-line version
  remains, and render_response strips internal
  pseudo headers from responses.
- serve internal pseudo-header family exactness
  (par811): remaining client-forged internal
  markers are dropped at parse, and server-set
  pseudo headers are no longer forwarded to the
  plugin-web upstream.
- lite16/lite10: version-synced to 0.1.275, no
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

Retrigger: chat-search gate seed race on first run.
Second retrigger: same chat-search gate race.
Third retrigger: same chat-search gate race.
Gate hardening: seed visibility poll + keyword reopen retry.
