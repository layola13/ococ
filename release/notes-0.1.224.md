# ococ 0.1.224 (linux-x64)

- /cxu-web on actually turns on (user 2026-12-30, 223:
  on invalid, panel back to off). Root cause: the plugin
  guessed the serve binary from PATH / ~/.local/bin/
  opencode-fast, but install.sh installs
  ~/.local/bin/opencode and that dir may not be on PATH,
  so serve never spawned and the state rolled back to
  off. The host now hands every TUI plugin OCOC_BIN (its
  own executable path), and find_binary also checks
  ~/.local/bin/opencode and /usr/local/bin/opencode*.
- /priten-rule on with no model yet goes straight to the
  model picker instead of landing on the panel whose
  first row reads "Status: off" (read as on doing
  nothing). Choose a model, Test & enable, status on.
- Plugins panel sections (user 2026-12-30): TUI /
  Server each split into Available and Failed, so old
  broken plugins (codex-skin/muse-mode/ocmini/
  split-view) sit in the Failed section, not mixed into
  the usable list. Rows show the installed version
  (VERSION/manifest, e.g. v0.1.224) next to the path, so
  whether an update landed is visible.
- Verified: pty isolated HOME, plugins installed under
  plugins/ like install.sh, typed slow: /cxu-web on ->
  cxu-web.json enabled=true and serve answers HTTP 401
  on 4096; /priten-rule on -> model picker, no
  "Status: off" panel. test_par81 ok (Available/Failed
  categories, space on failed row). Real-device retest
  pending.

