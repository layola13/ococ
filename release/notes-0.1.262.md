ococ 0.1.262 (linux-x64, GitHub Actions built)

Linux x64 small-version release carrying the sections
that landed after 0.1.261.

- cxu-web Explorer Monaco: full language mapping
  (67 language ids, filename + extension, shared by
  all three code surfaces; small Monarch tokenizers
  for ocaml/toml/diff/makefile/cmake/haskell/erlang
  class gaps) and editor theme follows cxu-web
  appearance (vs-dark/vs base by palette mode, editor
  colors from the active palette). Single-file asset
  rebuilt.
- serve payload content-type gate: exact declared-
  payload route set. session.instructions.entry.put
  now gated (text/plain PUT answers 415), the dead
  session.terminal entry removed, and
  machine.file.ticket no longer wrongly gated
  (bodyless routes ignore the header). New test
  test_serve_payload_ctype, 13 checks.

- lite16/lite10: version-synced to 0.1.262, no
  plugins at all (lite16 plugin host cut, lite10
  hostless), and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code
  still linked into the lite binaries is a known
  residual the user ruled to leave for now.
- Plugin packages for linux-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web.

Registration count 1388.

Residuals: real-device unverified (0.1.259-0.1.261
retest still pending with the user); lite idle RSS
above tier names under the PIE caliber; Monaco
theme/language and serve payload gate browser /
dual-serve unverified (schema-derived wording,
clone 2.5.1 vs 2.6.6 not re-checked).
Local hi gate: real TUI, new HOME, no crash,
0.1.262 visible, free-limit reply (default Big
Pickle label, 627ms) -- not true inference;
targeted tests test_serve_payload_ctype 13 checks /
par179 / cxu_web_api / cxu_web_security /
registration 1388 all green.
