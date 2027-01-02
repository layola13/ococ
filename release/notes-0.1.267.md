ococ 0.1.267 (candidate, not released)

Candidate only: not published, no tag, no release
build. Awaiting the user's retest of 0.1.259-0.1.266
before any release decision.

Sections carried on top of 0.1.266 (fe7585e7):

- serve content-headers exactness (par795):
  download() downgrade mime word boundary,
  disposition() fallback per UTF-16 code unit, and
  filename* encodeURIComponent with '()* escaped and
  $ & + , / : ; = @ percent-encoded, matching the
  original server/src/content-headers.ts.
- serve server.connect redirect encoding (par796):
  the browser pairing redirect Location is
  /#pair= plus encodeURIComponent(code), matching
  handlers/server.ts; reserved and non-ASCII bytes in
  the decoded code no longer reach the header raw.

- lite16/lite10: version-synced to 0.1.267, no
  plugins at all (lite16 plugin host cut, lite10
  hostless), and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code
  still linked into the lite binaries is a known
  residual the user ruled to leave for now.
- Plugin packages for linux-x64 (when released):
  cxu, cxu-savmtool, swarm, savm-safe, priten-rule,
  openairouter, cxu-web.

Residuals: candidate unreleased; real-device
unverified (0.1.259-0.1.266 retest still pending
with the user); lite idle RSS above tier names
under the PIE caliber; serve schema/text-derived,
not dual-serve diffed, clone 2.5.1 text against
the 2.6.6 baseline.
