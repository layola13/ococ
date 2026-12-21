# cli gaps

- Differential: 620 cases, 11459 canonical lines, 0 diff
  (whole+object native, local bear-sa 6c6a162, heap
  SA_HEAP_BYTES=1900000000; oracle = real lib/cli.ml +
  242-module closure, 8 effect stubs in tests/oracle_src/,
  deterministic clock/rand patches in tests/build_oracle.py;
  driver forks+execs per case with exact env; oracle double-run
  byte-identical; fn-size peak 4976 < 5000). Runner:
  tests/run_cli_diff.sh. AE12-S1a added the 25 root-* cases. The Kit-era stub oracle (~170 *_stub.ml
  files) and run_cli_objdiff.sh are superseded; stub files remain
  in tree unused.
- Ported surface (src/cli.sla): all 54 help texts verbatim,
  parse_spec (global/local flag validation, arity table, duplicate
  and choice/int validation), help/version scanning, completions
  precheck, parent dispatch, print-logs (timestamps, run ids,
  redaction, log-file mirroring), deps gate, env gates, full
  command dispatch (run/mini/auth/login/models/session/debug/acp/
  stats/service/serve/mcp/plugin/upgrade/uninstall/api/reload/
  machine/pair/root) with every path that exits at parse, help or
  validation level modeled exactly, including handler error
  frames, server-connection error rendering, service config
  get/set/unset against the scripted fs, and machine client
  gating (standalone/disabled/machines-flag/explicit-server
  health probe).
- POSTPARSE boundary: paths that proceed past validation into
  context loading or execution (config/catalog/agents/plugins/
  store/discovery, TUI, run turn execution, auth flows needing a
  server or interactive terminal, serve/upgrade execution,
  machine API calls after a successful health probe) print a
  `POSTPARSE <name>` marker and return 0 in the SLA model; the
  case set excludes them, except the AE12-S1a root slice below.
  Context loading (lib/cli.ml 2294-13105) and the remaining
  command execution bodies remain unported.
- AE12-S1a root non-tty execution (cl_root_exec): cl_cmd_root
  tail now runs flush_deps_gate + the root execution model.
  Host-injected surface: config discovery/load is scripted-fs
  only (empty config, or an opencode.json carrying a "model"
  key selects a model; otherwise preferred-free unless
  OPENCODE_DISABLE_FREE_MODELS=1/true; recent/connected
  selection unmodeled), the sqlite store is the scripted db
  file (db path a directory -> the handler_die cannot-open
  surface, root-db-dir), session/prompt/continue selection and
  --prompt add_user persist only into that db file, and the
  drive transport is scripted: the first submitted prompt
  emits the three localhost discovery probes in the canonical
  log and settles with no stdout/stderr (later prompts add
  nothing). stdin line loop mirrors Tui_wiring.run non-tty +
  Tui_app.submit_prompt dispatch over the Tui_slash registry
  names/aliases: blank lines skipped, exit/quit/q return 0,
  secret/known slash continue, goal drives, unknown slash
  falls through to a prompt, EOF returns 0. tty stdin keeps
  the POSTPARSE stub: notty full-screen frames are not modeled
  and not claimed equivalent. Case env disables models fetch
  and autoupdate (OPENCODE_DISABLE_MODELS_FETCH=1,
  OPENCODE_DISABLE_AUTOUPDATE=1). fs-dump normalization added
  on both sides, disclosed: bundled-catalog background decode
  artifacts (tmp/catalog-fetch-*.tmp,
  home/.cache/opencode/catalog-decoded-*.marshal) and sqlite
  wal/shm sidecars are dropped (presence is thread/checkpoint
  timing vs process exit); a background persist thread's
  uncaught FOREIGN KEY report is stripped from canonical
  stderr for the same reason.
- Host model: ClState scripted env/fs/clock/rand with real-fs
  mirroring under the case FIX root; NO_PROXY merge and
  Pty.unsetenv in Cli.run are unobservable and skipped. Run JSON
  report timestamps are normalized to 0 on both sides (tick
  counts diverge across the unmodeled context load). Debug-log
  files are name/content-normalized in the fs dump.
- Native-build notes: unit.sa is ~78MB (SA_MAX_SOURCE_BYTES
  raised to 200MB in the runner); `as` on the whole unit.s can
  OOM on htch-runtime under load — 25027 is the verified venue.
  fn-size warnings remain on cl_dispatch_with_precheck (4247),
  cl_completions_help_for (2392), cl_cmd_root (2189); all under
  the 5000 error limit.
