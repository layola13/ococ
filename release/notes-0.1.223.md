# ococ 0.1.223 (linux-x64)

- swarm preview no longer leaks onto home / a new
  conversation even with an old plugin copy loaded: the
  host does not mount or render home.preview at all, and
  home slot polls carry no session identity, so a previous
  coordinator session behind a draft tab cannot surface
  its preview/indicator on home (user 2026-12-30, still
  seen on 222; the 222 swarm asset itself was verified
  session.preview-only, so the loaded plugin was an old
  copy). The 4-line preview stays in its coordinator
  session (session.preview).
- Home footer shows the internal build next to the
  upstream version: 2.6.6 · 0.1.223 (user 2026-12-30).
  --version caliber unchanged (upstream only).
- Verified: pty home with a fake old plugin claiming
  home.preview + session.preview shows neither, and the
  footer shows 2.6.6 / 0.1.223; bench/
  swarm_session_scope_check.py all PASS; test_tui17 and
  test_tui_sidebar ok. Real-device retest pending.
- Plugin updates actually take effect (user 2026-12-30,
  priten panel still on the old build after install):
  install.sh installs into OPENCODE_CONFIG_DIR when set
  (matching the loader), removes stale singular plugin/
  copies of the same plugin, and verifies each installed
  plugin VERSION equals the release; host dedup now lets
  a strictly newer local copy (VERSION file) beat an older
  one under plugin/ or named by stale config.
- Verified: install simulation with mock downloads, old
  plugin/+plugins/ copies and OPENCODE_CONFIG_DIR set:
  all plugins land at 0.1.223 in the config dir, singular
  old copy removed; plugin list with old plugin/swarm
  0.1.200 + new plugins/swarm 0.1.223 shows one row,
  0.1.223 from plugins/. test_par81/test_plugin ok.
