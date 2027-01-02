ococ 0.1.263 (linux-x64, GitHub Actions built)

Linux x64 small-version release carrying the sections
that landed after 0.1.262.

- serve CORS opencode origin: exact non-empty label
  shape. The original cors.ts allows
  https://([a-z0-9-]+\.)*opencode.ai only; both ococ
  copies (http_server, service) accepted empty
  subdomain labels (a..opencode.ai, .a.opencode.ai),
  echoing CORS and passing request-site. Labels are
  now split and each must be non-empty [a-z0-9-]+.
  New test test_serve_cors_origin, 39 checks.
- serve request-site pathname: fold duplicate slashes
  like request-site.ts. requestPathname keeps a
  leading-slash url, cuts at ? ; #, decodeURI-decodes
  (reserved escapes such as %2F stay encoded;
  malformed or invalid-UTF-8 escapes fall back to the
  raw text), then collapses duplicate slashes. One
  implementation now lives in
  Http_server.request_pathname; the live check reads
  the raw request target and Service delegates to it.
  Routing is unchanged; only the cross-site
  classification folds. New test
  test_serve_pathname_fold, 37 checks.
- ci(android): pin the official termux repo in the
  gate, bypassing the random mirror pick that failed
  the 0.1.262 android full tier on a mid-sync mirror.

- lite16/lite10: version-synced to 0.1.263, no
  plugins at all (lite16 plugin host cut, lite10
  hostless), and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code
  still linked into the lite binaries is a known
  residual the user ruled to leave for now.
- Plugin packages for linux-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web.

Residuals: real-device unverified (0.1.259-0.1.262
retest still pending with the user); lite idle RSS
above tier names under the PIE caliber; CORS origin
and pathname fold browser / dual-serve unverified;
par104 double-slash check red on the base commit
too, unrelated.
Local hi gate: real TUI, new HOME, no crash,
0.1.263 visible, free-limit reply (default Big
Pickle label, 449ms) -- not true inference;
targeted tests test_serve_cors_origin 39 checks /
test_serve_pathname_fold 37 checks /
test_cxu_web_security all green.
