ococ 0.1.264 (linux-x64, GitHub Actions built)

Linux x64 small-version release carrying the sections
that landed after 0.1.263.

- sidebar scrollbar: thin half-block thumb, theme
  scrollbar token tinted toward the sidebar background
  (thumb 0.58, track 0.25) instead of the full-width
  bright block (user 2027-01-02: bright full-width
  thumb ugly; legacy themes map scrollbar to a
  saturated borderActive, so the raw token must not
  paint at full strength). Thumb position and length
  still match scrollbar_geometry for drag/track press.
- sidebar Models per-model fold: inside Token usage
  Models, only the current model defaults expanded,
  the others fold to a summary row; clicking a model
  row toggles it, click override wins over the default
  (user 2027-01-02). New bench/model_fold_check.py
  walks the real TUI in tmux against a two-model mock
  provider: current expanded, other folded, click
  expands, current stays expanded -- all PASS.

- lite16/lite10: version-synced to 0.1.264, no
  plugins at all (lite16 plugin host cut, lite10
  hostless), and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code
  still linked into the lite binaries is a known
  residual the user ruled to leave for now.
- Plugin packages for linux-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web.

Residuals: real-device unverified (0.1.259-0.1.263
retest still pending with the user); lite idle RSS
above tier names under the PIE caliber; sidebar
scrollbar/fold real-terminal look unverified beyond
tmux; par104 double-slash check red on the base
commit too, unrelated.
Local hi gate: real TUI, new HOME, no crash,
0.1.264 visible, free-limit reply (default Big
Pickle label, 845ms) -- not true inference;
targeted test test_tui_sidebar green, model_fold
tmux check 7/7 PASS.
