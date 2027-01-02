ococ 0.1.269 (linux-x64)

Sections carried on top of 0.1.268:

- serve isAllowedRequestOrigin / sameHost exactness
  (par797): the origin host is parsed with WHATWG URL
  host normalization before comparison with the raw
  Host header, and an empty Origin is allowed, matching
  the original cors.ts. Previously the three call sites
  compared the origin text directly, the PTY copy was
  off by one character so same-host never passed, and
  an empty Origin was rejected.
- serve compression eligibility exactness (par798):
  1xx/204/206/304 responses are never compressed, a
  response without content-type is skipped, and an
  identity content-encoding is stripped, matching the
  original Effect compression defaults. Previously a
  206 Range slice could be gzipped while keeping its
  content-range.
- serve content-headers exactness (par799): download
  mime downgrade word boundary, filename* restricted
  to the encodeURIComponent set, and a path-less
  download sends a bare attachment disposition. The
  mime/encoding implementation already landed with
  par795 in 0.1.267; this section adds the path-less
  disposition fix and its regression test.
- lite16/lite10: version-synced to 0.1.269, no
  plugins at all, and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code still
  linked into the lite binaries is a known residual
  the user ruled to leave for now.

Residuals: real-device unverified; lite idle RSS above
tier names under the PIE caliber; serve schema/text
derived, not dual-serve diffed, clone 2.5.1 text
against the 2.6.6 baseline; non-ASCII origin hosts
have no IDNA/punycode handling; the compressible
content-type list is not modeled and brotli is absent;
machine file read still sends only content-type and
disposition, not the full download header set.

<!-- retrigger: chat-search gate race -->
