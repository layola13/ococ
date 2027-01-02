ococ 0.1.272 (linux-x64)

Sections carried on top of 0.1.271:

- serve compression weakens strong ETag (par805):
  a compressed variant now carries the W/ prefix
  like the original wrapCompression, since it is
  not byte-identical to the identity body; skips
  and early returns keep the strong tag.
  Red probe 6/24 to 24/24.
- serve If-Range exactness (par806): etag-shaped
  values only compare as etags, and dates match
  only on exact last-modified equality, including
  ISO 8601 forms Date.parse accepts.
  Red probe 15/50 to 50/50.
- serve conditional-request priority +
  If-Modified-Since exactness (par807):
  If-None-Match presence decides alone, and
  If-Modified-Since follows Date.parse semantics
  (case-insensitive month/zone, optional
  weekday/seconds, two-digit-year 49/50 pivot,
  named/numeric zones, NaN on out-of-range fields).
- lite16/lite10: version-synced to 0.1.272, no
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
