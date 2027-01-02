ococ 0.1.261 (linux-x64, GitHub Actions built)

Linux x64 small-version release carrying the sections
that landed after 0.1.260.

- cxu-web Command Center residuals: groupUpdated
  downstream push (300ms coalesced), canBroadcast
  enforced server-side (409/404/403/400 parity), and
  requestId idempotency (replay returns the existing
  message, no duplicate delivery).
- cxu-web Command Center deliveries: per-recipient
  queued/running/completed/failed records with turnId
  and error, persisted in the group store; message
  status aggregates from deliveries.
- TUI: reproduced background-result XML tags are
  stripped at render (model sometimes echoes the
  harness tag into its own text; body keeps normal
  markdown rendering, inline mentions preserved).
- Test hardening: job.list descendants bracket query
  decode, 40 checks.

- lite16/lite10: version-synced to 0.1.261, carry
  the q92/q93/fs-containment port, and no plugins at
  all (user 2027-01-02): lite16 plugin host cut,
  lite10 already hostless, asset gate asserts lite
  packages contain no plugin entries. Plugin code
  still linked into the lite binaries is a known
  residual the user ruled to leave for now.
- Plugin packages for linux-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web.

Registration count 1387.

Residuals: real-device unverified (0.1.259/0.1.260
Windows retest still pending with the user); lite
idle RSS above tier names under the PIE caliber
(lite16 full TUI ~27-29MB main process, lite10 line
home ~12.6MB); cxu-web Command Center real-device
unverified.
Local hi gate: real TUI, new HOME, no crash, true
inference reply obtained (default Big Pickle, not
iceman); targeted tests cxu_web_api / par793 /
descendants 40 checks / registration 1387 /
cxu_web_security all green.

Gate note: chat-search CI gate reopen hardened
after a locator timeout flake.
