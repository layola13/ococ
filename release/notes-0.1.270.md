ococ 0.1.270 (linux-x64)

Sections carried on top of 0.1.269:

- serve machine file read download headers (par800):
  the machine fileRead handler now routes through the
  same serveFile + ContentHeaders.download path as
  fs.read, sending the CSP sandbox, referrer-policy,
  nosniff, RFC 6266 filename*, validators,
  accept-ranges, Range 206/416 and if-none-match 304,
  with the mime taken from the file extension.
  Previously machine read sent only an
  application/octet-stream content-type and a crude
  attachment disposition. Red probe 19/21 to 21/21.
- serve FSUtil.mimeType lookup breadth (par801):
  fs.read, machine fileRead, artifact view and run
  prepareFile now answer from a mime-types lookup
  table (with the artifact detect fallback on lookup
  miss) instead of the 25-entry ai media extension
  table, so .html/.js/.svg/.css/.json/.zip/.wasm reads
  carry the lookup mime or its download downgrade
  (html/js/svg/xml to text/plain; charset=utf-8)
  instead of application/octet-stream. The attachment
  media table is unchanged. Red probe 22/50 to 50/50.
- lite16/lite10: version-synced to 0.1.270, no
  plugins at all, and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code still
  linked into the lite binaries is a known residual
  the user ruled to leave for now.

Residuals: real-device unverified; lite idle RSS above
tier names under the PIE caliber; serve schema/text
derived, not dual-serve diffed, clone 2.5.1 text
against the 2.6.6 baseline; long-tail mime-db
extensions beyond the common table still fall back to
application/octet-stream; the compressible
content-type list is not modeled and brotli is absent;
paired machine read verified at handler level, not
over live HTTP.
