# ococ 0.1.222 (linux-x64)

- priten auto panel preselects Choose model (Status row Enter
  also opens model choice); /priten-rule on with a known model
  enables directly, without one opens the panel with an
  explicit choose-model toast (user 2026-12-30).
- on/off/status audit: cxu-save, cxu-relay-<cli>/setall,
  cxu-logo, cxu-tips, cxu-web, cxu-savmtool, savm-safe,
  priten-rule all enable/disable/report explicitly; no
  silent no-op found besides priten above.
- Verified: priten pty bench panel->choose->custom->
  Test only->Test & enable->rounds->off (2 bench string
  assertions updated for wrapped toast/panel title).
