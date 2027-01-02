ococ 0.1.260 (five-platform, GitHub Actions built)

Five-platform all-plugins release carrying the serve
sections that landed after 0.1.259.

- q92 serve codemode snapshot resume on restart
  sweep (par791): a running codemode row resumes
  from its snapshot under the original conditions,
  and only a refused resume falls back to the q91
  cancelled failJob path.
- q93 serve project.list query decode: bracket
  archived scalar parity (par121).
- fs containment, true original semantics (par792):
  fs.list and fs.write are unconfined; fs.read and
  fs.watch are confined. The earlier local hardening
  that confined list/write was not 1:1 and is gone.
  Fixes fs.watch symlink escape and fs.list
  non-missing failures being flattened to 404.

- Plugin packages for linux-x64, linux-arm64,
  darwin-arm64 and windows-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web. Android termux has no plugin leg yet
  (known gap).

Registration count 1385.

Residuals: serve semantics derived from clone text
(clone 2.5.1 against aligned 2.6.6), not dual-serve
captured; real-device unverified (0.1.259 retest
still pending with the user); lite16/lite10 trees
are version-synced to 0.1.260 and carry the q90/q91
durable-job port, but the q92/q93/fs-containment
semantics are not ported to the lite trees yet.
Local hi gate: real TUI, old HOME, home shows
0.1.260, no crash; iceman reported unavailable in
this session's location, so no true inference and
no free-limit reply was obtained. stabcheck ALL
PASS against the local mock provider.
