ococ 0.1.266 (linux-x64, GitHub Actions built)

Linux x64 small-version release carrying the sections
that landed after 0.1.265.

- update source is ococ only (user 2027-01-02): the
  home screen carries a based-on note, the update
  dialog shows the ococ version, and the dead
  upstream-release update path is removed, so
  /update never points at the original.
- /update slash ghost hint: state-aware parameter
  hint for /update (all/main/plugins/check), which
  previously had no parameter hint.

- lite16/lite10: version-synced to 0.1.266, no
  plugins at all (lite16 plugin host cut, lite10
  hostless), and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code
  still linked into the lite binaries is a known
  residual the user ruled to leave for now.
- Plugin packages for linux-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web.

Residuals: real-device unverified (0.1.259-0.1.265
retest still pending with the user); lite idle RSS
above tier names under the PIE caliber; serve
schema/text-derived, not dual-serve diffed, clone
2.5.1 text against the 2.6.6 baseline.
Local hi gate: real TUI, new HOME, no crash,
free-limit reply (default Big Pickle label) -- not
true inference; targeted tests test_tui_screens,
test_self_update, test_tui_input,
test_cxu_web_security green.
First release run failed the cxu-web chat-search
gate (image/video list missing seeded attachments,
unrelated to this version's sections); this notes
touch retriggers the release workflow.
