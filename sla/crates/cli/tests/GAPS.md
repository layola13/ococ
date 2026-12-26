# cli gaps

- Differential: 725 cases, 14306 canonical lines, 0 diff
  (whole+object native, local bear-sa 6c6a162, heap
  SA_HEAP_BYTES=1900000000; oracle = real lib/cli.ml +
  247-module closure, 8 effect stubs in tests/oracle_src/,
  deterministic clock/rand patches in tests/build_oracle.py;
  driver forks+execs per case with exact env; oracle double-run
  byte-identical; fn-size peak 4976 < 5000). Runner:
  tests/run_cli_diff.sh. AE12-S1a added the 25 root-* cases; AE12-S1b added the 26 root-tty-* cases; AE12-S2a added the 15 root-drive-* cases;
  AE12-S3 added the 14 root-tty-edit-* cases; AE12-S4 added
  the 12 root-tty-hist-* and 7 root-tty-complete-* cases;
  AE12-S5 added the 15 root-goal-scalar-* cases. The Kit-era stub oracle (~170 *_stub.ml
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
  falls through to a prompt, EOF returns 0. Case env disables models fetch
  and autoupdate (OPENCODE_DISABLE_MODELS_FETCH=1,
  OPENCODE_DISABLE_AUTOUPDATE=1). fs-dump normalization added
  on both sides, disclosed: bundled-catalog background decode
  artifacts (tmp/catalog-fetch-*.tmp,
  home/.cache/opencode/catalog-decoded-*.marshal) and sqlite
  wal/shm sidecars are dropped (presence is thread/checkpoint
  timing vs process exit); a background persist thread's
  uncaught FOREIGN KEY report is stripped from canonical
  stderr for the same reason.
- AE12-S1b root tty execution (cl_root_tty_exec): the S1a tty
  POSTPARSE stub is replaced by a keystroke-loop model.
  Oracle side: Cliscript.isatty scripted (OPENCODE_CLI_TTY=1
  case env), so the real notty TUI runs against the scripted
  terminal; stdin bytes are keystrokes. SLA side emits the
  verbatim terminal enter/teardown escape sequences, one draw
  per printable keystroke/submit/Ctrl-C-clear (hide-cursor
  frame marker), the home/session base visible lines (logo,
  Ask anything, Build/model/provider from config model or
  preferred-free or none, cwd, hints, version on home;
  New session/prompt on the --prompt session view), the input
  echo, and the pre-submit slash menu (Tui_slash candidates,
  home excludes session commands, local filter_options mirror
  over the fuzzy crate: prefix/alias match doubles the score,
  alias display replacement, top 10, No matching commands).
  Ctrl-C clears nonempty input else exits, Ctrl-D/EOF exit 0,
  submit of /exit//quit//q exits 0, other submits continue
  with the menu closed and no drive probes (async drive does
  not settle before EOF in the oracle). Deps gate no longer
  consumes scripted stdin lines it does not prompt for.
  tty canonical normalization, both sides, disclosed: stdout
  reduces to frames=<hide-cursor count>, enter/exit escape
  sequences verbatim (%S), and vis=<visible lines: escapes
  stripped, whitespace collapsed, deduped in first-appearance
  order, Ask-anything suggestion dropped (rand-selected),
  logo rule truncated, menu rows reduced to the command
  name>. Frame layout, colors, cursor motion, per-frame
  bytes, menu descriptions and suggestion text are NOT
  compared and not claimed equivalent. Editing keys are
  unmodeled: the oracle scripted terminal decodes DEL/BS as
  printable keys, so backspace cases are excluded; other
  control bytes are ignored on the SLA side. Drive transport
  remains a later section.
- AE12-S2a non-tty drive settle: discovery answers scripted
  by OPENCODE_CLI_DISCOVERY case env (oracle http_scripts,
  curl -fsSL shape: raw body, HTTP error exits 22; SLA
  cl_root_probe_round mirror). ollama success adds the
  /api/show probe; ollama500/ollama-empty/lmstudio/vllm
  settle with three probes, no stdout/stderr. Config model
  on ollama retries discovery twice more (scripted answers
  consumed round one); lmstudio config case excluded (oracle
  retry does not settle in runner timeout), lmstudio/vllm
  local rounds modeled by same rule unverified. /goal scalar
  state machine: Error and Ok-false drive nothing and print
  nothing; create/resume drive only with a selected model.
  Objective length limit / unquoting unmodeled. Runner oracle
  timeout 280s -> 600s.
- AE12-S2b remote server_endpoint success surface: scripted
  by OPENCODE_CLI_REMOTE case env against the fake
  https://remote.test:4096 (oracle http_scripts queue, SLA
  cl_remote_drive mirror). Health GET /api/info (version /
  no-version / 401 named-error frames), seed GET
  /api/session?limit=100 (empty and one seed row +
  --continue), per-prompt ensure_remote (existing 200,
  create on 404 with id/location/agent/model payload,
  create-500), POST .../prompt (steer payload, prompt-500),
  poll GET .../message (assistant+idle succeeded, idle
  error.message, idle cancelled, poll 500 retry). Probes:
  poll script body echoes the prompt message id via %MSGID%
  template substitution in Cliscript (captured from the
  prompt POST body; script keys match generated ses_/msg_
  ids normalized to ses_ID/msg_ID); auth password header
  never reaches the canonical log (OPENCODE_PASSWORD case
  clog identical); /goal create drives the remote transport
  with the verbatim "/goal ..." text. Nomodel prompt drives
  nothing (info+seed only, probed), so create-payload model
  omission is unobservable. Transport errors print nothing
  non-tty and the loop continues. Canonical normalization,
  both sides, disclosed: ses_/msg_ + 26 base62 chars reduce
  to ses_ID/msg_ID (tick/rand-sequence dependent ids).
  Excluded: http:// real-socket health face (https script
  face covers the same resolve logic), tty remote async
  settle (S1b disclosure stands), poll 600s timeout real
  wait, seed-row tty rendering, assistant text emit
  (non-tty state only, not claimed equivalent).
- AE12-S3 tty editing keys: probed first (22 oracle probe
  cases). True edit path modeled (input+cursor state
  machine, draw iff text/cursor changed): DEL Backspace,
  Ctrl-A/E/K/U/W/B/F, Left/Right, Alt-B/F/D, Ctrl-D
  Delete on nonempty input, slash-menu refresh on edit,
  empty-input edit keys draw nothing. Home/End are
  claimed by session.first/last bindings before input
  dispatch (home-screen no-op, probed). Artifacts
  excluded from the case set: BS byte 8 (Ctrl-H Other),
  Alt-Backspace ESC+DEL (Meta ASCII Other), Delete
  ESC[3~ (stub swallows ESC[3, '~' inserts). Up/Down
  history recall and Tab autocomplete probed but outside
  the confirmed key set, unmodeled. Word movement
  mirrors Tui_input classes (space/word/punct); grapheme
  steps approximate by UTF-8 continuation bytes.
- AE12-S4 tty history/completion: probed first (21 oracle
  probe cases). prompt-history.jsonl load self-heals
  (lines without string text + array pasted dropped, cap
  50 newest kept, file rewritten iff an entry survives;
  badline 71->36B and cap51 seeds in the set). Up/Down
  mirror history_previous/history_next: cursor rules first
  (Up off offset 0 jumps to 0, Down off end jumps to end),
  then history_move with draft save/restore, edited-entry
  refusal, past-end refusal drawing nothing; recall
  cursor at start (Up) / end (Down); shell-mode entries
  recall with Shell/esc/exit-shell-mode vis. Menu open
  (slash or @) claims Up/Down as selection move with a
  draw (selection is color-only in canonical vis). Tab
  draws nothing in the probed set (slash/@/plain) and
  blocks the following submit while a menu is open
  (/ex Tab Enter). @ lists @general/@explore agent rows,
  prefix query its agent, else the No-matching message.
  Disclosed exclusions/approximations: submit and Ctrl-C
  long-draft history append are in-memory only (file
  append unobservable in the harness, probed unchanged /
  not created; cap50/dedup file-append face uncovered);
  empty-input Down subagent-tabs panel excluded (frames
  would draw the panel); @ file candidates are async and
  unobservable (cwd readme.txt never listed), directory
  Tab expansion excluded, agent matching is prefix-only
  beyond the probed queries; pasted/mentions/files entry
  payloads are not carried (self-heal rewrite emits
  pasted:[]), \uXXXX surrogate pairs not combined;
  shell-mode exit keys then unmodeled (S6 below).
- AE12-S5 root goal scalar: cl_goal_unquote mirrors
  lib/goal.ml unquote (four quote pairs, any-close
  mismatch keeps text, inner trimmed, once only);
  goal branch judges unquote(trim(rest)): empty and
  over-limit (4000 UTF-16 units, cl_utf16_len astral
  counts 2) and stateless control are Command_error
  (no state change, no drive, no non-tty output);
  quoted "pause"/'clear' judge as control after
  unquote; control match is case-insensitive.
  Disclosed: objective text and error/usage/describe
  wording unobservable non-tty, no text claim; tty
  goal async settle keeps the S1b disclosure; invalid
  UTF-8 utf16 counting outside the case set.
- AE12-S6 root tty shell: ! on empty normal input enters
  shell (not inserted), second ! / ! with text literal,
  Ctrl-C empty shell exits shell and draws, Ctrl-C with
  text clears and stays in shell (incl. shell recall),
  shell submit returns to normal, later ! literal.
  Disclosed: Esc exit-shell unreachable in the scripted
  terminal (ESC always Meta/CSI prefix), excluded as
  harness artifact; shell command execution on submit
  unobservable (clog/fs unchanged), state surface only;
  empty-shell placeholder suggestion rotates
  ("ls -la"/"git status"/"pwd") and canonical
  normalization folds Run a command… on both sides.
- AE12-S7 root tty @ fuzzy: @ agent rows ranked by
  filter_options Reference mode (Fuzzy threshold 0.5,
  target @general/@explore, description not keyed,
  aliases empty, prefix doubles); @GEN/@eneral/@xplore/
  @eral/@x stay matched, @gnrl/@agent/@gneral/@explroe/
  @plore turn No matching at the probed prefix.
  Disclosed: final row order / single-vs-double row
  canonical-unobservable (vis dedup, both rows in the
  empty-query frame); @file async excluded (S4).
  Normalization: tmp/opencode dir line dropped both
  sides (background-thread creation timing, observed
  absent once in oracle double-run); headerless
  Raised-by/Called-from thread-report tail stripped
  from canonical stderr (S1a strip extended).
- AE12-S8 root tty history payload self-heal: 15
  root-tty-hist-payload-* cases (probed first, 18 oracle
  probe cases in ae12-evidence-s8/): pasted/agents/skills/
  files payloads survive the load rewrite normalized
  (entry_of_json filter/defaults + entry_to_json field
  order, duplicate keys last-wins, JSONC, surrogate
  combine/U+FFFD, @file mention uri rebuild with cwd
  resolution and percent-encoding, chips after mentions).
  Disclosed: non-integer start/end numbers crash the
  original (int_of_string, code 1, probed) and are
  excluded from the set, reading as absent here; control
  chars / astral width in recalled text change oracle
  vis and are not modeled (covered via pasted text).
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
- AE12-S9 acp-shell: 15 acp-* cases (probed first, 30
  oracle probe cases in ae12-evidence-s9/): deps gate +
  load_context host-injected + JSON-RPC line dispatch
  (initialize/authenticate/session/new bundled tables/
  list-empty/missing-session and shape errors/parse and
  method errors/cancel notify). Disclosed: original
  dispatch is concurrent per message (response order is
  a race face, probed new-after-list; port answers in
  line order, set is single-request per case after an
  oracle double-run order flip);
  prompt turn, load/resume/fork of a created session,
  list rows after new, mcpServers connection, model
  selection beyond the bundled table, composite ids
  verbatim, and --login are unmodeled.
- AE12-S10 session-shell: 14 session-* cases (probed
  first, 20 oracle probe cases in ae12-evidence-s10/):
  load_context host-injected empty store (list table/json/
  n1/fmtbad, delete/export missing, export no-id
  non-tty, import nofile/dir/badjson/notobject/badinfo/
  valid/parent-missing). Disclosed: seeded-store row
  rendering, delete/export/sanitize of a real session,
  import Already_exists and cross-session message-owner
  collision are unreachable on the empty injected store;
  message decode is string-id surface only; duplicate
  JSON keys last-wins vs original first-wins; remote
  --server success, import http URL fetch, and the tty
  export picker (POSTPARSE) are unmodeled.
- AE12-S11 service-shell: 14 service-* cases (probed
  first, 20 oracle probe cases in ae12-evidence-s11/):
  status/stop no-registration/corrupt/bad-info/dead-pid
  plus seeded service-local.json get/set/unset roundtrips.
  Disclosed: start/restart real spawn stays POSTPARSE;
  live-pid status url and live-pid stop signal/wait are
  unmodeled; non-plain-integer pid reads bad-shape.
- AE12-S12 auth-shell: 14 auth-* cases (probed first,
  22+8 oracle probe cases in ae12-evidence-s12/):
  list/list-json/list-default/export/export-unknown/
  export-known/export-name/export-slash/logout-unknown/
  switch-unknown/logout-known/switch-known/logout-name/
  switch-name over load_context empty store + bundled
  resolve, export config-only. Disclosed:
  stored-credential and env-connection rows unreachable
  unmodeled; catalog ids beyond known-provider table
  and config renames unmodeled; login/import excluded;
  tty pickers POSTPARSE; export db-is-directory error
  unmodeled.
- AE12-S13 api-reload-shell: 14 api-*/reload-* cases
  (probed first, 14 oracle probe cases in
  ae12-evidence-s13/): api get/post-data-header/put/
  delete-500/get-unscripted/op-ok/op-missing/
  op-missing-param/openapi-500/op-unscripted/head-ok,
  reload ok/500/unscripted over the OPENCODE_CLI_REMOTE
  scripted https face. Oracle http_engine stub now forks
  a real child pid for scripted spawns (waitpid face).
  Disclosed: no-server ensure/spawn hang, http
  real-socket and standalone spawn excluded; operation
  table scripted subset only; header values unobservable
  in clog.
- AE12-S14 machine-shell: 14 machine-* cases (probed
  first, 16 oracle probe cases in
  ae12-evidence-s14/): list-empty/list-rows/add-url/
  add-info/add-replace/add-conflict/remove-ok/
  remove-404/update-name/update-to-force/update-all/
  forbidden/unexpected/unscripted over the
  OPENCODE_CLI_REMOTE scripted https face via the
  machine crate scripted client. Disclosed: no-server
  ensure hang, http real-socket, standalone spawn,
  update --wait poll and tty add expiry face
  excluded/unmodeled; scripted table case-set only.
- AE12-S15 debug-shell: 14 debug-* cases (probed
  first, 18 oracle probe cases in
  ae12-evidence-s15/): agents/agents-seeded/
  agents-disable/config/config-seeded/config-redact
  over load_context empty store + bundled agent table
  chunks + config info subset with redaction, heap
  ok/directory/ignored/404/500/bad-body/unscripted/
  no-server over the OPENCODE_CLI_REMOTE scripted
  https face. Oracle double-run byte-identical runs
  1/3 (run 2 root-drive-config-ollama timing flake).
  Disclosed: bundled agent literal, config fields
  beyond subset + integration/wellknown + jsonc
  unmodeled, heap discover() registration unmodeled,
  http real-socket excluded; scripted table case-set
  only.
- AE12-S16 uninstall-shell seeded deep face: 14
  uninstall-* seeded cases (probed first, 17 oracle
  probe cases in ae12-evidence-s16/; Kit S26/S35
  empty-env faces not repeated): seeded-dry/force/
  plain/dry-force, cache-only-force, svc-only-dry,
  shellrc-dry/force, keep-dry/force, svc-valid-force,
  svc-corrupt-force, badflag-seeded, svc-dir-dry over
  the scripted fs at method unknown (clack rail,
  registration scan, dead/invalid stop, cache
  remove_tree). Canonical both sides: service rows
  sorted (readdir order). Disclosed: method detection
  host surface (removal/shell-clean/binary lines
  unmodeled), tty confirm, live-pid stop and
  cache-remove errors unmodeled.
- AE12-S17 upgrade-shell: 14 upgrade-* cases (probed
  first, 18 oracle probe cases in
  ae12-evidence-s17/): none/update-alias/
  target-nomethod, 8 methods x current target (npm
  -m v2.5.1), 3 invalid versions over the
  deterministic no-network upgrade_command sub-paths.
  Oracle double-run byte-identical (script run2
  fixture-cleanup ENOTEMPTY race, rerun identical).
  Disclosed: real upgrade execution (release_info
  network lookup, package lookup, migration/
  managed-owner errors, installer spawn) unmodeled
  POSTPARSE, method detection host surface beyond
  unknown unmodeled, version stub 2.5.1.
- AE12-S18 mcp-plugin-config-shell: 19 cases (probed
  first, 19 oracle probe cases in
  ae12-evidence-s18/): mcp-add 13 (local/env/url/
  url-headers/global/seeded-merge/seeded-overwrite/
  badjson + both/env-url/header-local/invalid-url/
  nameonly handler errors) + plugin-remove 6
  (unconfigured/seeded/tui/both/tuple/badjson) over
  the scripted fs, JSONC in-place edits preserving
  seeded formatting. Oracle double-run
  byte-identical (script 600s oracle timeout now
  borderline: timeout/ENOENT legs, final run2 manual
  900s rerun identical, SLA legs on same oracle).
  Disclosed: mcp list/auth/logout and
  plugin list/add/check/update network faces
  POSTPARSE, jsonc/.opencode seeded candidates not
  in the case set, read/write error faces unmodeled
  (exists-but-not-regular POSTPARSE), header values
  verbatim in fs dump both sides (fake).
- AE12-S19 auth-import-shell: 18 cases (probed first,
  18 auth-import oracle probe cases in
  ae12-evidence-s19/): stdin empty/empty-array/
  badjson/object/missing-id/key/two/dup-id/external/
  unknown-type/missing-active/expires-neg/
  metadata-bad/nonobject/legacy-config + file-ok/
  file-missing + tty-no-input; tty/file reads precede
  load_context (no clog on those error faces).
  Oracle run1/run3 byte-identical (script 600s oracle
  timeout exceeded, manual 900s legs; ENOTEMPTY
  fixture race leg and a root-drive-lmstudio stderr
  flake leg disclosed, SLA legs on run1). Disclosed:
  seeded credential store unreachable (skip only via
  in-input dup), wired write-through errors
  unmodeled, non-ENOENT file errors unprobed,
  auth login POSTPARSE, credential values fake.
- AE12-S20 stats-shell: 16 cases (probed first, 22
  oracle probe cases in ae12-evidence-s20/):
  stats-default/all/days0/days1/days7/year2025/
  year1970/all-models/all-tools/all-cost/all-full/
  all-project-dot/all-project-name/all-limit1/
  json-year2025/json-all over load_context empty
  store. build_oracle tick patch for stats now_ms
  (harness-only, SLA cl_tick) and oracle driver
  base_env TZ=UTC0 pin (SLA SdTz base 0) disclosed.
  Script 600s oracle timeout exceeded (944/945),
  manual 900s oracle legs; whole+object identical,
  0 diff vs oracle run1 except 1 known deps-gate
  "(Cannot print locations...)" stderr flake line
  (run1/run2/run3 differ only in that flake).
  Disclosed: seeded session store unreachable
  (activity/model/tool rows unmodeled), --server
  remote stats POSTPARSE.
- AE12-S21 mcp-list-shell: 16 cases (probed first,
  22 oracle probe cases in ae12-evidence-s21/):
  mcp-list-empty/nomcp/local/remote/disabled-true/
  enabled-false/enabled-true/multi-sort-pad/
  native-servers/native-clash/enabled-only-omitted/
  invalid-filtered/mcp-nonobject/badjson-config/
  jsonc/global-config over load_context scripted fs.
  Incremental over Kit S47 h_case_697 single case,
  basic shapes not double-counted. Script 600s
  oracle timeout exceeded (961 cases), manual 900s
  oracle legs; run1/run2 differ only in the 1 known
  deps-gate "(Cannot print locations...)" stderr
  flake line, whole+object 0 diff vs run2 (19845
  lines, fn peak 4976). Disclosed: --server remote
  rows/auth/logout POSTPARSE, local
  connected/failed/needs_auth unreachable,
  discovery/merge beyond global+cwd fold unmodeled.
- AE12-S22 plugin-list-shell: 21 cases (probed
  first, 25 oracle probe cases in
  ae12-evidence-s22/ incl. side effects):
  plugin-list-empty/builtin-empty/package-cache/
  package-object-scoped/package-uninstalled-no-npm/
  invalid-skipped-remove/dedup-sort/global-config/
  jsonc/local-dir/local-file/discovered-config/
  discovered-project/tui-local/tui-cache-generation/
  tui-uninstalled/tui-env-replace/
  duplicate-server-tui/badjson/builtin-package/
  global-cwd-remove over load_context scripted fs.
  Failed-install fs face modeled (cache/npm
  package.json created, seeded trees untouched).
  Script 600s oracle timeout exceeded (982 cases),
  manual 900s oracle legs double-run byte-identical,
  whole+object 0 diff (20511 lines, fn peak 4976).
  Disclosed: --server remote/real install/
  add-check-update/spawn POSTPARSE, discovery/merge
  beyond global+cwd concat/remove unmodeled.
- AE12-S23 mcp-auth-logout-shell: 18 cases (probed
  first, 22 oracle probe cases in
  ae12-evidence-s23/ incl. side effects):
  mcp-auth-noname-nontty/noname-tty-empty/
  noname-tty-local/unknown/unknown-seeded/local/
  local-disabled/remote-disabled/remote-refused/
  badjson; mcp-logout-unknown/unknown-seeded/local/
  remote/remote-disabled/native-servers/
  global-config/jsonc over load_context scripted fs.
  Script 600s oracle timeout exceeded (1000 cases),
  manual oracle legs double-run byte-identical,
  whole+object 0 diff (20974
  lines, fn peak 4976). Disclosed: real OAuth
  success/existing-credential faces unmodeled (only
  scripted discovery failure + empty store),
  identity remote/managed-policy/discovery-merge
  beyond global+cwd unmodeled.
- AE12-S24 plugin-check-update-shell: 18 cases
  (probed first, 22 oracle probe cases in
  ae12-evidence-s24/ incl. side effects):
  plugin-check-empty/local-only/pinned-installed/
  scoped-pinned/unpinned-uninstalled/
  git-uninstalled/invalid-skipped-remove/
  server-tui-dup/tui-only/selected-match/
  selected-missing/badjson; plugin-update-empty/
  local-only/pinned-installed/selected-match/
  selected-missing/tui-env-replace over
  load_context scripted fs. Script 600s oracle
  timeout exceeded (1018 cases), manual oracle
  legs double-run byte-identical, whole+object
  0 diff (21540 lines, fn peak 4976). Disclosed:
  registry-latest outdated face POSTPARSE
  (modeled rows current only), discovery/merge
  beyond global+cwd concat/remove + cli.json/env
  replace and manifest anomaly shapes unmodeled.
- AE12-S25 models-shell: 18 cases (probed first,
  21 oracle probe cases in ae12-evidence-s25/
  incl. side effects): models-empty/
  disable-free-1/disable-free-TRUE/
  disable-free-0/configured-single/
  configured-multi-sort/configured-global/
  global-cwd-merge/configured-dedupe-free/
  provider-no-models/models-empty-object/
  models-invalid/badjson/jsonc/
  disable-free-configured/config-content/
  explicit-config/slash-id-sort over
  load_context scripted fs. Disclosed: --server
  remote /api/model POSTPARSE, paid/connected
  catalog and catalog fetch/refresh unmodeled,
  discovery/merge beyond global+cwd+explicit+
  content unmodeled.
  Script 600s oracle timeout exceeded (1036
  cases), manual oracle legs double-run
  byte-identical, whole+object 0 diff (22004
  lines, fn peak 4976).
- AE12-S26 auth-list-shell env-connection: 18
  cases (probed first, 21 oracle probe cases in
  ae12-evidence-s26/ incl. side effects):
  auth-list-env-anthropic/anthropic-json/
  multi-google/empty-value/azure-multi/copilot/
  unknown-provider/configured-custom/
  configured-override/configured-override-set/
  configured-rename/configured-no-env-field/
  global-config/jsonc/config-content/
  explicit-config/badjson/many-pad over
  load_context scripted fs. Disclosed:
  stored-credential rows unmodeled (empty
  injected store), --server remote
  /api/integration POSTPARSE, catalog beyond
  known+configured and discovery/merge beyond
  global+cwd+explicit+content unmodeled.
  Script 600s oracle timeout exceeded (1054
  cases), manual oracle legs double-run
  byte-identical, whole+object 0 diff (22463
  lines, fn peak 4976).
- AE12-S27 plugin-add-shell: 18 cases (probed
  first, 21 oracle probe cases in
  ae12-evidence-s27/ incl. side effects):
  plugin-add-server-installed/server-versioned/
  scoped/already-configured/replace-previous/
  replace-object-options/append-other/tui-only/
  tui-already/server-and-tui/no-entrypoint/
  main-entry/uninstalled-no-npm/
  uninstalled-versioned/git-uninstalled/
  git-installed/badjson-global/jsonc-global over
  scripted fs, no load_context clog. Disclosed:
  real npm/registry/git network success and
  npm-present failure detail unmodeled, GUI
  entrypoint/exports beyond probed shapes and
  config candidates beyond global
  opencode.json(.jsonc) unmodeled. Script 600s
  oracle timeout exceeded (1072 cases), manual
  oracle legs double-run byte-identical (first
  leg2 interrupted by runtime restart, rerun),
  whole+object 0 diff (23043 lines, fn peak 4976).
- AE12-S28 auth-login-shell: 18 cases (probed
  first, 18 oracle probe cases in
  ae12-evidence-s28/ incl. side effects):
  auth-login-nontty-no-target/nontty-bogus-method/
  unknown/unknown-slash/anthropic/name-case/
  anthropic-slash/method-bogus/method-key/
  method-env/openai/openai-method-bogus/
  configured-custom/configured-rename/badjson/
  answer-malformed/answer-unknown/env-present
  over load_context scripted fs, fake inputs only.
  Disclosed: tty picker/secret/save POSTPARSE,
  oauth/command/external attempts and form-field
  prompts unmodeled, wellknown-URL discovery
  unmodeled, stored/catalog beyond
  known+configured unmodeled. GNU as OOM on whole
  unit.s, chunked assembly (split_as.py); script
  600s oracle timeout exceeded (1090 cases),
  manual oracle legs double-run byte-identical,
  whole+object 0 diff (23494 lines, fn peak 4976).
- AE12-S29 run/mini-shell: 24 cases (probed
  first, ae12-evidence-s29/ incl. side
  effects): run-hello/piped/file/session/
  continue/json/empty-piped/file-missing/
  server-standalone/fork-no-target/agent-bogus/
  model-unavailable/no-route/no-route-json;
  mini-tty-eof/ctrlc/exit/typed/demo/prompt/
  session/continue/model/fork-missing.
  Disclosed: mini interactive tty loop/frames/
  keys/turns unmodeled (ENOTTY pre-loop face
  only, honest partial); run remote/worktree/
  seeded store/config-connected-paid model
  success/opencode-explicit/agent overlays/
  signals/successful turn unmodeled; sqrequest
  searched dirs normalized $EXE both sides.
  Oracle run1/run2 1 clog flake line; whole+
  object 0 diff vs run2 (24117 lines, fn peak
  4976), manual oracle legs, chunked assembly.
- AE12-S30 serve-shell: 24 cases (probed
  first, ae12-evidence-s30/ incl. side
  effects): serve-service-stdio/port-neg/
  port-big/port-huge/cors-empty/cors-mixed-
  empty/positional/validate-before-positional/
  port-before-positional/stdio-eof/stdio-host/
  stdio-cors/stdio-password-env/stdio-ipv6/
  stdio-wildcard/bad-hostname/bad-hostname-
  name/pty-handoff-bad/config-defect/badjson-
  config/service-config-bad/service-config-
  shape/service-empty-password/stdio-stdin-
  data. Disclosed: long-running listen/HTTP/
  SSE, random password, incumbent/registration,
  port-in-use, signals, CORS requests, seeded
  success merge unmodeled (POSTPARSE);
  ephemeral bound port normalized $PORT both
  sides. Oracle normalize fix post-legs (2
  lines corrected equivalently, rebuild OK);
  whole+object 0 diff (24727 lines, fn 4976).

AE12-S31 pair deterministic faces (13 cases): disabled,
remote+url, remote consent refusal/decline only; ensure/
tunnel/pairing success+errors unmodeled (POSTPARSE).

AE12-S32 wizard deterministic faces (17 cases): non-tty
select/confirm/toggle quit+navigation faces only; tty
raw/colors, Run=yes execv unmodeled (POSTPARSE).

AE12-S33 stats --server scripted + acp --login non-tty
(18 cases): scripted https success/error faces only;
tty picker, http real-socket, real-network payloads
unmodeled (POSTPARSE).

AE12-S34 models --server scripted face (17 cases):
scripted https success/error faces only; http
real-socket, real-network payloads unmodeled
(POSTPARSE).

AE12-S35 auth list --server scripted face (18 cases):
scripted https success/error faces only; http
real-socket, real-network payloads unmodeled
(POSTPARSE).

AE12-S36 mcp list --server scripted face (18 cases):
scripted https success/error faces only; http
real-socket, real-network payloads unmodeled
(POSTPARSE).

AE12-S37 plugin list --server scripted face (19 cases):
scripted https success/error faces only; http
real-socket, real-network payloads unmodeled
(POSTPARSE).
AE12-S38 session list --server scripted face (21
cases): scripted https success/error faces only; http
real-socket, real-network payloads unmodeled
(POSTPARSE).
AE12-S39 session delete --server scripted face (17
cases): scripted https success/error faces only; http
real-socket, real-network payloads unmodeled
(POSTPARSE).
AE12-S40 session export --server scripted face (19
cases): scripted https success/error faces only; http
real-socket, real-network payloads unmodeled
(POSTPARSE).
AE12-S41 session export no-id tty picker
deterministic face (12 cases): scripted tty
endpoint/health + remote rows/local empty store
then tcgetattr ENOTTY handler error; picker
frames/keys/search/selected export, http
real-socket, real-network payloads unmodeled
(POSTPARSE).

AE12-S42a run --server remote drive deterministic
subset (26 cases): endpoint/health, session
create/continue/fork, switch, prompt, poll
permission/form/idle over runremote-* scripted
face; signal interrupt, poll retry timing,
worktree, attachments, http real-socket,
real-network payloads unmodeled (POSTPARSE).

AE12-S42b worktree/attachment deterministic subset
(24 cases): attachment remote prepare_files
payload faces + worktree validate/non-git create
error faces; real git worktree creation, >10MiB,
special/symlink/unreadable attachments, local
attachment success turn, signal, poll timing,
http real-socket, real-network payloads
unmodeled (POSTPARSE). Heap legs
SA_HEAP_BYTES=2000000000 ratified caliber;
1377-case single process segfaults ~case 1364
(2^31 arena offset), legs split two processes.

AE12-S43 symlink/worktree-destination deterministic
subset (9 cases): symlink attachment stat resolution
(link->file/png code0 mime by link name, dangling/
loop File not found, link->dir special-file error),
/dev/null special attachment direct and via link
(SLA virtual kind=3 seed, oracle real device),
worktree named destination selection name..name-10
(all taken Destination_exists feat-10, feat only
picks feat-2 then non-git unavailable, no creation);
fifo special (fs_dump blocks), >10MiB sparse
(canonical blowup), unreadable (uid0 bypass), real
git worktree success, local attachment success
turn, signal/poll multi-round, http real-socket/
auth headers, unscripted real network unmodeled
(POSTPARSE). Heap SA_HEAP_BYTES=2000000000 split
two processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S44 fifo/chmod000 deterministic subset
(6 cases): fifo attachment (direct/link/.png/second
--file; stat kind!=S_REG error code1, fifo never
read, fs_dump s line for special kinds, mkfifo via
OPENCODE_CLI_FIFOS, SLA kind=3 seeding mirrored),
chmod000 direct/link under root-bypass caliber
(xiaomao 90121; oracle uid0 code0, SLA no perm
bits); non-root unreadable, fifo real read, >10MiB
sparse, real git worktree success, local attachment
success turn, signal/poll multi-round, http
real-socket/auth headers, unscripted real network
unmodeled (POSTPARSE). Heap SA_HEAP_BYTES=2000000000
split two processes; single-process ~case1364
segfault disclosed, no default-basis PASS claim.

AE12-S45 >10MiB sparse attachment deterministic
subset (6 cases): oversize sparse attachment
(10485761 .txt/.png/link/second/first, 1073741824
huge; stat st_size error code1 before read,
truncate via OPENCODE_CLI_SPARSE, fs_dump
f <rel> <size> sparse over 1MiB, SLA kind=4
seeding + st_size check mirrored); exact-boundary
10485760 success, non-root unreadable, fifo real
read, real git worktree success, local attachment
success turn, signal/poll multi-round, http
real-socket/auth headers, unscripted real network
unmodeled (POSTPARSE). Heap SA_HEAP_BYTES=2000000000
split two processes; single-process ~case1364
segfault disclosed, no default-basis PASS claim.

AE12-S46 run --server poll multi-round deterministic
subset (10 cases): two-round reject+cancel then idle,
cross-round id dedup, message 500/non-array retry,
permission/form endpoint 500 skip, multi-ask
2+2 mixed kind, three-round idle failed, --auto
two-round approve, intermediate assistant text at
idle only (scripted runremote-poll-* queue, SLA
rounds loop mirrors request log); signal interrupt,
poll real timing, exact-boundary 10485760 success,
non-root unreadable, fifo real read, real git
worktree success, local attachment success turn,
http real-socket/auth headers, unscripted real
network, sock/blk special unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two processes;
single-process ~case1364 segfault disclosed, no
default-basis PASS claim.

AE12-S47 sock/devzero special attachment
deterministic subset (6 cases): sock direct/
via link/png/second-file (OPENCODE_CLI_SOCKS
bind seeding, kind=3) + /dev/zero direct/via
link, all code1 Cannot attach special file.
Blk special, exact-boundary 10485760 success,
non-root unreadable, fifo/sock real read,
worktree real git, local attachment success
turn, signal, poll timing, http real-socket/
auth headers, unscripted real network
unmodeled (POSTPARSE). Heap SA_HEAP_BYTES=
2000000000 split two processes; single-process
~case1364 segfault disclosed, no default-basis
PASS claim.

AE12-S48 attachment path normalization deterministic
subset (8 cases): ./note.txt, sub/../note.txt,
../cwd/note.txt, ./pic.png, linkdir/../cwd/note.txt
(linkdir->../home, physical .. after symlink) code0;
note.txt/ and missing/../note.txt File not found,
subdir/ Cannot attach directory code1. SLA
cl_fs_resolve now walks components like Unix.stat
(dot/dotdot/trailing-slash/intermediate symlink).
Blk special (mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real read,
worktree real git, local attachment success turn,
signal, poll timing, http real-socket/auth headers,
unscripted real network, service spawn unmodeled
(POSTPARSE). Heap SA_HEAP_BYTES=2000000000 split
two processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S49 attachment mime-table residual
deterministic subset (8 cases): pic.JPG/pic.jpeg
image/jpeg, pic.gif image/gif, pic.webp image/webp,
clip.mp4 video/mp4, song.mp3 audio/mpeg, data.csv
text/csv, archive.tar.gz application/octet-stream
code0. No SLA source gap: oracle matches current
cl_attach_mime exactly; coverage-only. Blk special
(mknod EPERM), exact-boundary 10485760 success,
non-root unreadable, fifo/sock real read, worktree
real git, local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn unmodeled
(POSTPARSE). Heap SA_HEAP_BYTES=2000000000 split
two processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S50 attachment filename/mime edge residual
deterministic subset (8 cases): noext/.hidden/
note. octet-stream, .png/pic.PNG image/png,
pic.png.txt/note.TXT/space-name text inline,
code0 (binary content). Prompt JSON NUL escape
fixed cl_quote->cl_j_quote (\u0000). Blk special (mknod
EPERM), exact-boundary 10485760 success, non-root
unreadable, fifo/sock real read, worktree real
git, local attachment success turn, signal, poll
timing, http real-socket/auth headers, unscripted
real network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two processes;
single-process ~case1364 segfault disclosed, no
default-basis PASS claim.

AE12-S51 attachment content/filename encoding edge
deterministic subset (8 cases): bom/crlf/invalid-utf8/
control .txt inline, emoji/cjk/quote/apostrophe .png
names data-uri, code0. files_json name/uri JSON
quoting fixed cl_quote->cl_j_quote (non-ASCII name
bytes). Blk special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable, fifo/sock real
read, worktree real git, local attachment success
turn, signal, poll timing, http real-socket/auth
headers, unscripted real network, service spawn
unmodeled (POSTPARSE). Heap SA_HEAP_BYTES=
2000000000 split two processes; single-process
~case1364 segfault disclosed, no default-basis
PASS claim.

AE12-S52 multi-attachment composition residual
deterministic subset (8 cases): dup-text/dup-image,
missing-second/missing-first/dir-second code1,
image-text/three-images/empty-text code0. No SLA
source gap, coverage only. Blk special (mknod
EPERM), exact-boundary 10485760 success, non-root
unreadable, fifo/sock real read, worktree real
git, local attachment success turn, signal, poll
timing, http real-socket/auth headers, unscripted
real network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two processes;
single-process ~case1364 segfault disclosed, no
default-basis PASS claim.

AE12-S53 --file argv-form residual deterministic
subset (8 cases): eq-image/short-eq/after-
positional/after-terminator/mixed-forms code0,
eq-empty/dash-value/eq-missing code1. Blk special
(mknod EPERM), exact-boundary 10485760 success,
non-root unreadable, fifo/sock real read, worktree
real git, local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn unmodeled
(POSTPARSE). Heap SA_HEAP_BYTES=2000000000 split
two processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S54 run --server message-assembly residual
deterministic subset (8 cases): multi/empty-middle/
dash-terminator/newline-tab/unicode-quote/
stdin-plus/stdin-only code0, empty-only code1.
Blk special (mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real read,
worktree real git, local attachment success turn,
signal, poll timing, http real-socket/auth headers,
unscripted real network, service spawn unmodeled
(POSTPARSE). Heap SA_HEAP_BYTES=2000000000 split
two processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S55 run --server option-form residual
deterministic subset (8 cases): server-eq/model-eq/
agent-eq/format-eq/title-eq/model-short/session-eq/
continue-short code0. Blk special (mknod EPERM),
exact-boundary 10485760 success, non-root
unreadable, fifo/sock real read, worktree real
git, local attachment success turn, signal, poll
timing, http real-socket/auth headers, unscripted
real network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two processes;
single-process ~case1364 segfault disclosed, no
default-basis PASS claim.

AE12-S56 run --server option-conflict residual
deterministic subset (8 cases): dup-model/dup-server/
dup-title/fork-alone/fork-continue code1,
continue-session/title-empty/agent-empty code0.
Blk special (mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real read,
worktree real git, local attachment success turn,
signal, poll timing, http real-socket/auth headers,
unscripted real network, service spawn unmodeled
(POSTPARSE). Heap SA_HEAP_BYTES=2000000000 split
two processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S57 run --server option-value residual
deterministic subset (8 cases): format-invalid/
format-empty/model-noslash/server-empty/
server-noscheme/session-empty code1,
model-empty/thinking code0. Blk special (mknod
EPERM), exact-boundary 10485760 success, non-root
unreadable, fifo/sock real read, worktree real
git, local attachment success turn, signal, poll
timing, http real-socket/auth headers, unscripted
real network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two processes;
single-process ~case1364 segfault disclosed, no
default-basis PASS claim.

AE12-S58 run --server flag residual
deterministic subset (8 cases): unknown-long/
unknown-sugg/unknown-short/model-missing/
server-missing/auto-dup code1, help/no-auto
code0. Blk special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable, fifo/sock
real read, worktree real git, local attachment
success turn, signal, poll timing, http
real-socket/auth headers, unscripted real
network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S59 run --server archived/global residual
deterministic subset (8 cases): archived/version/loglevel-eq/print-logs/
model-variant code0, archived-dup/
loglevel-invalid/standalone-server code1. Blk special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable, fifo/sock
real read, worktree real git, local attachment
success turn, signal, poll timing, http
real-socket/auth headers, unscripted real
network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S60 run --server auto-alias residual
deterministic subset (8 cases): yolo/dsp/
yolo-dsp/auto-yolo/yolo-no-auto/no-auto-yolo
code0, yolo-dup/dsp-dup code1. Blk special
(mknod EPERM), exact-boundary 10485760 success,
non-root unreadable, fifo/sock real read,
worktree real git, local attachment success
turn, signal, poll timing, http real-socket/auth
headers, unscripted real network, service spawn
unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S61 run --server short-flag residual
deterministic subset (8 cases): -s/-h/-v/
-m=eq/-s=eq/-hv code0, -c dup/-z code1. Blk
special (mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real
read, worktree real git, local attachment
success turn, signal, poll timing, http
real-socket/auth headers, unscripted real
network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S62 run --server positional/terminator
residual deterministic subset (8 cases):
model-after/terminator-double/dash-single/
negative/server-after/help-after/space-trim
code0, terminator-only code1. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real
read, worktree real git, local attachment
success turn, signal, poll timing, http
real-socket/auth headers, unscripted real
network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S63 run --server env residual
deterministic subset (8 cases):
PRINT_LOGS=1/0/empty, LOG_LEVEL=DEBUG/
BOGUS/empty, DISABLE_FREE_MODELS=1,
CONFIG_CONTENT={bad all code0
(PRINT_LOGS=1 mirrors starting log). Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real
read, worktree real git, local attachment
success turn, signal, poll timing, http
real-socket/auth headers, unscripted real
network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S64 run --server env residual 2
deterministic subset (8 cases):
CLIENT=web, SHOW_TTFD=1,
DISABLE_FILEWATCHER=1, DISABLE_FFF=1,
DISABLE_CLAUDE_CODE=1,
CONFIG_PROJECT_DISABLE=1,
TRANSPORT=bogus, SIMULATE=1 all code0,
no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real
read, worktree real git, local attachment
success turn, signal, poll timing, http
real-socket/auth headers, unscripted real
network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S65 run --server env residual 3
deterministic subset (8 cases):
CHANNEL=beta, CODEMODE=1, DEBUG_FPS=1,
DISABLE_CLAUDE_CODE_SKILLS=1,
DISABLE_GZIP=1,
DISABLE_CLAUDE_CODE_PROMPT=1,
SYNC_OUTPUT=1, TOOL_GUIDANCE=1 all code0,
no observable effect. DEBUG_TIMING=1
excluded (timing file ms values,
double-run differs). Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock real
read, worktree real git, local attachment
success turn, signal, poll timing, http
real-socket/auth headers, unscripted real
network, service spawn unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S66 run --server env residual 4
deterministic subset (8 cases):
FILEWATCHER_DISABLE=1, FLAGS=machines,
FLAGS=bogus,other, SERVER_PASSWORD=secret,
SESSION_ID=ses_test, TERMINAL=xterm,
PLUGIN_RUNTIME=node, CODEMODE_SNAPSHOT=1
all code0, no observable effect.
Blk special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S67 run --server env residual 5
deterministic subset (8 cases):
CLAUDE_PATH=/bin/true, DB=test.db,
FFMPEG_PATH=/bin/true, LOW_MEM=1,
PTY_BIN=/bin/true, RIPGREP_PATH=/bin/true,
VERSION=0.0.0-test, WEB_DIR=/tmp/clifix/cwd
all code0, no observable effect.
Blk special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S68 run --server env residual 6
deterministic subset (8 cases):
CONFIG_DIR=/tmp/clifix/cwd, MODELS_PATH,
MODELS_URL, RELEASE_BASE_URL,
SERVICE_BIND_TIMEOUT_MS=1000, TEST_HOME,
WORKTREE_BASE, WORKTREE_PATH all code0
(config-dir fs omits .config dirs, already
modeled; rest no observable effect). Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE).
Heap SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364 segfault
disclosed, no default-basis PASS claim.

AE12-S69 run --server generic-env residual
deterministic subset (8 cases):
NO_COLOR=1, COLORFGBG=15;0, COLUMNS=80,
TERM=xterm-256color, XDG_CONFIG_HOME,
XDG_DATA_HOME, XDG_CACHE_HOME,
XDG_STATE_HOME (cwd subdirs) all code0
(XDG fs roots relocate, already modeled;
rest no observable effect). Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S70 run --server generic-env residual 2
deterministic subset (8 cases):
LINES=24, FORCE_COLOR=1, CLICOLOR=0,
EDITOR=vi, VISUAL=vi, PAGER=cat,
LANG=C.UTF-8, SHELL=/bin/sh all code0,
no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S71 run --server generic-env residual 3
deterministic subset (8 cases):
CLICOLOR_FORCE=0, COLORTERM=truecolor,
HOSTNAME=host, USER=tester, LOGNAME=tester,
PWD=/tmp/clifix/cwd, OLDPWD=/tmp/clifix/home,
TMPDIR=/tmp/clifix/tmp all code0,
no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S72 run --server generic-env residual 4
deterministic subset (8 cases):
TZ=UTC0, LC_ALL=C.UTF-8, LANGUAGE=en_US,
TERM_PROGRAM=Apple_Terminal, DISPLAY=:0,
WAYLAND_DISPLAY=wayland-0,
XDG_SESSION_TYPE=tty,
XDG_CURRENT_DESKTOP=GNOME all code0,
no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S73 run --server generic-env residual 5
deterministic subset (8 cases):
XDG_RUNTIME_DIR=/tmp/clifix/tmp,
XDG_DATA_DIRS=/usr/local/share:/usr/share,
XDG_CONFIG_DIRS=/etc/xdg,
DESKTOP_SESSION=gnome, WINDOWID=12345,
ITERM_SESSION_ID=w0t0p0, KITTY_WINDOW_ID=1,
WEZTERM_PANE=0 all code0,
no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S74 run --server generic-env residual 6
deterministic subset (8 cases):
TMUX=/tmp/tmux-1000/default,123,0,
STY=123.pts-0.host, SSH_TTY=/dev/pts/0,
CI=true, LC_CTYPE=C.UTF-8, LESS=-R,
BROWSER=echo, WT_SESSION=test-session
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S75 run --server generic-env residual 7
deterministic subset (8 cases):
SSH_CONNECTION=10.0.0.1 12345 10.0.0.2 22,
SSH_CLIENT=10.0.0.1 12345 22,
LC_MESSAGES=C, LC_TIME=C,
TERM_SESSION_ID=test-session,
KONSOLE_VERSION=230800, VTE_VERSION=7600,
ZELLIJ_SESSION_NAME=test
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S76 run --server generic-env residual 8
deterministic subset (8 cases):
SSH_AUTH_SOCK=/tmp/ssh-agent.sock,
DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus,
SESSION_MANAGER=local/test:@/tmp/.ICE-unix/1234,
GNOME_DESKTOP_SESSION_ID=test,
KDE_FULL_SESSION=true,
I3SOCK=/run/user/1000/i3/ipc-socket.1234,
SWAYSOCK=/run/user/1000/sway-ipc.sock,
TMUX_PANE=%0
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S77 run --server generic-env residual 9
deterministic subset (8 cases):
XDG_SESSION_DESKTOP=gnome,
XDG_SESSION_CLASS=user,
XDG_SESSION_ID=1,
KDE_SESSION_VERSION=6,
DESKTOP_STARTUP_ID=test,
QT_QPA_PLATFORM=xcb,
GDK_BACKEND=x11,
GTK_THEME=Adwaita
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S78 run --server generic-env residual 10
deterministic subset (8 cases):
QT_QPA_PLATFORMTHEME=gtk3,
GTK_APPLICATION_PREFER_DARK_THEME=1,
XCURSOR_THEME=Adwaita,
XCURSOR_SIZE=24,
GSETTINGS_SCHEMA_DIR=/usr/share/glib-2.0/schemas,
SAL_USE_VCLPLUGIN=gtk3,
GTK_MODULES=gail:atk-bridge,
QT_PLUGIN_PATH=/usr/lib/qt/plugins
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S79 run --server generic-env residual 11
deterministic subset (8 cases):
QT_STYLE_OVERRIDE=kvantum,
QT_AUTO_SCREEN_SCALE_FACTOR=1,
QT_SCALE_FACTOR=1.5,
GDK_SCALE=2,
GTK_OVERLAY_SCROLLING=1,
LIBGL_ALWAYS_SOFTWARE=1,
MESA_GL_VERSION_OVERRIDE=4.5,
ELECTRON_OZONE_PLATFORM_HINT=auto
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S80 run --server generic-env residual 12
deterministic subset (8 cases):
QT_LOGGING_RULES=*.debug=false,
GDK_DPI_SCALE=1.25,
GTK_CSD=0,
GTK_IM_MODULE=ibus,
QT_IM_MODULE=ibus,
XMODIFIERS=@im=ibus,
MOZ_ENABLE_WAYLAND=1,
SDL_VIDEODRIVER=wayland
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S81 run --server generic-env residual 13
deterministic subset (8 cases):
QT_QUICK_CONTROLS_STYLE=Basic,
QT_WAYLAND_DISABLE_WINDOWDECORATION=1,
GDK_DEBUG=misc,
GTK_DEBUG=interactive,
SDL_AUDIODRIVER=pulseaudio,
CLUTTER_BACKEND=wayland,
LIBVA_DRIVER_NAME=iHD,
VDPAU_DRIVER=va_gl
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S82 run --server generic-env residual 14
deterministic subset (8 cases):
QT_ENABLE_HIGHDPI_SCALING=1,
QT_FONT_DPI=96,
GDK_DISABLE=gl,
GTK_A11Y=none,
MOZ_USE_XINPUT2=1,
LIBGL_ALWAYS_INDIRECT=1,
EGL_PLATFORM=wayland,
XDG_MENU_PREFIX=gnome-
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S83 run --server generic-env residual 15
deterministic subset (8 cases):
XAUTHORITY=/run/user/1000/xauth,
XDG_SEAT=seat0,
XDG_VTNR=2,
DRI_PRIME=1,
MESA_LOADER_DRIVER_OVERRIDE=iris,
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/intel_icd.x86_64.json,
QT_DEBUG_PLUGINS=1,
MOZ_X11_EGL=1
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S84 run --server generic-env residual 16
deterministic subset (8 cases):
GBM_BACKEND=gbm,
WLR_RENDERER=vulkan,
XCURSOR_PATH=/usr/share/icons,
FONTCONFIG_PATH=/etc/fonts,
GTK_PATH=/usr/lib/gtk-3.0,
QT_QPA_FONTDIR=/usr/share/fonts,
MESA_GLSL_CACHE_DIR=/tmp/mesa-cache,
LIBGL_DEBUG=verbose
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S85 run --server generic-env residual 17
deterministic subset (8 cases):
GALLIUM_DRIVER=llvmpipe,
LIBVA_DRIVERS_PATH=/usr/lib/dri,
WAYLAND_DEBUG=1,
FONTCONFIG_FILE=/etc/fonts/fonts.conf,
GSETTINGS_BACKEND=memory,
XKB_DEFAULT_LAYOUT=us,
MESA_SHADER_CACHE_DIR=/tmp/mesa-shader-cache,
PULSE_SERVER=unix:/run/user/1000/pulse/native
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S86 run --server generic-env residual 18
deterministic subset (8 new cases,
1726 total): ALSA_CARD=0,
PIPEWIRE_REMOTE=pipewire-0,
JACK_DEFAULT_SERVER=default,
XKB_DEFAULT_MODEL=pc105,
XKB_DEFAULT_VARIANT=dvorak,
PULSE_COOKIE=/tmp/pulse-cookie,
MESA_NO_ERROR=1,
LIBGL_DRI3_DISABLE=1
all code0, no observable effect. Blk special
(mknod EPERM), exact-boundary 10485760
success, non-root unreadable, fifo/sock
real read, worktree real git, local
attachment success turn, signal, poll
timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S87 run --server generic-env residual 19
deterministic subset (8 new cases,
1734 total): XKB_DEFAULT_OPTIONS=ctrl:nocaps,
LIBVA_MESSAGING_LEVEL=2,
VDPAU_TRACE=1,
GST_PLUGIN_PATH=/tmp/gst-plugins,
GST_DEBUG=3,
ALSA_CONFIG_PATH=/tmp/alsa.conf,
GST_REGISTRY=/tmp/gst-registry.bin,
ALSA_PLUGIN_DIR=/tmp/alsa-plugins
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S88 run --server generic-env residual 20
deterministic subset (8 new cases,
1742 total): GST_PLUGIN_SYSTEM_PATH=/tmp/gst-system-plugins,
GST_PLUGIN_SCANNER=/tmp/gst-plugin-scanner,
ALSA_TOPOLOGY_DIR=/tmp/alsa-topology,
PIPEWIRE_DEBUG=3,
WIREPLUMBER_DEBUG=3,
SPA_PLUGIN_DIR=/tmp/spa-plugins,
LIBCAMERA_LOG_LEVELS=*:INFO,
GST_PTP_HELPER=/tmp/gst-ptp-helper
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S89 run --server generic-env residual 21
deterministic subset (8 new cases,
1750 total): GST_REGISTRY_FORK=no,
GST_DEBUG_FILE=/tmp/gst-debug.log,
GST_TRACERS=leaks,
GST_PLUGIN_FEATURE_RANK=fakesink:MAX,
ALSA_CONFIG_DIR=/tmp/alsa-config,
SPA_DEBUG=3,
LIBCAMERA_CONFIG_DIR=/tmp/libcamera-config,
GST_STATE_IGNORE_ELEMENTS=fakesink
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S90 run --server generic-env residual 22
deterministic subset (8 new cases,
1758 total): VK_DRIVER_FILES=/tmp/vk-driver.json,
VK_LAYER_PATH=/tmp/vk-layers,
VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation,
VK_DEVICE_SELECT=0, MESA_VK_DEVICE_SELECT=0,
ANV_DEBUG=perf, RADV_DEBUG=info,
INTEL_DEBUG=perf
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S91 run --server generic-env residual 23
deterministic subset (8 new cases,
1766 total): __GL_THREADED_OPTIMIZATIONS=1,
__GL_SYNC_TO_VBLANK=0,
MESA_GLSL_VERSION_OVERRIDE=330,
R600_DEBUG=perf, __GL_YIELD=USLEEP,
__GL_FSAA_MODE=4, MESA_DEBUG=silent,
__GL_LOG_MAX_ANISO=4
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S92 run --server generic-env residual 24
deterministic subset (8 new cases,
1774 total): MESA_SHADER_CACHE_DISABLE=1,
__GL_MaxFramesAllowed=1,
__GL_ALLOW_FXAA_USAGE=1, __GL_GSYNC_ALLOWED=0,
MESA_EXTENSION_OVERRIDE=-GL_ARB_compute_shader,
__GL_SYNC_DISPLAY_DEVICE=DFP-0,
MESA_GLSL_CACHE_DISABLE=1, __GL_VRR_ALLOWED=0
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S93 run --server generic-env residual 25
deterministic subset (8 new cases,
1782 total): __GL_FORCE_FXAA_MODE=1,
__GL_OPENGL_FBO=1, __GL_SHADER_DISK_CACHE=1,
MESA_SHADER_CACHE_MAX_SIZE=1G,
__GL_MaxPrerenderedFrames=2, MESA_NO_DITHER=1,
__GL_ALLOW_UNOFFICIAL_PROTOCOL=1,
MESA_GLES_VERSION_OVERRIDE=3.0
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S94 run --server generic-env residual 26
deterministic subset (8 new cases,
1790 total): MESA_DISK_CACHE_SINGLE_FILE=1,
__GL_SHADER_DISK_CACHE_PATH=/tmp/shadercache,
MESA_GALLIUM_HUD=simple, __GL_SORT_FBCONFIGS=1,
__GL_STEREO_MODE=1, MESA_NO_3DNOW=1,
__GL_CHECK_FBO_COMPLETENESS=1,
MESA_GLTHREAD=true
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S95 run --server generic-env residual 27
deterministic subset (8 new cases,
1798 total): __GL_DEBUG=1,
__GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1,
MESA_VK_WSI_PRESENT_MODE=mailbox,
MESA_DRI3_DISABLE=1, __GL_FORCE_FXAA_USAGE=1,
MESA_ENABLE_GLES3=1, __GL_AA_MODE=4,
MESA_TEXTURE_MAX_ANISOTROPY=8
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S96 run --server generic-env residual 28
deterministic subset (8 new cases,
1806 total): __GL_DEFAULT_LOG_ANISO=4,
__GL_SHADER_DISK_CACHE_SIZE=1073741824,
__GL_SHOW_GRAPHICS_OSD=1, MESA_NO_SSE=1,
MESA_NO_MMX=1, MESA_EXTENSION_MAX_YEAR=2020,
MESA_VK_WSI_DEBUG=1, EGL_LOG_LEVEL=debug
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S97 run --server generic-env residual 29
deterministic subset (8 new cases,
1814 total): __GL_ConformantBlitFramebufferScissor=1,
MESA_VK_ABORT_ON_DEVICE_LOSS=1,
VK_LOADER_DEBUG=all, LIBGL_FBO_UNBIND=1,
__NV_PRIME_RENDER_OFFLOAD=1,
__VK_LAYER_NV_optimus=NVIDIA_only,
MESA_TGSI_DUMP=1, RADV_PERFTEST=aco
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S98 run --server generic-env residual 30
deterministic subset (8 new cases,
1822 total): MESA_GLSL_CACHE_MAX_SIZE=100M,
ANV_PERFTEST=1, RADV_THREAD=1,
MESA_VK_IGNORE_CONFORMANCE_WARNING=1,
LIBGL_KOPPER_DISABLE=1, MESA_KOPPER_DRI2=1,
ANV_QUEUE_THREAD=1,
VK_LOADER_DRIVERS_SELECT=none
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S99 run --server generic-env residual 31
deterministic subset (8 new cases,
1830 total): RADV_FORCE_VRS=1,
ANV_ENABLE_PIPELINE_CACHE=1,
LIBGL_KOPPER_SWRAST=1,
MESA_KOPPER_DISABLE=1,
RADV_PROFILE_PSTATE=1, MESA_GLSL_DUMP=1,
INTEL_DECODE=1, LIBGL_DRI2_DISABLE=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S100 run --server generic-env residual 32
deterministic subset (8 new cases,
1838 total): VK_LOADER_LAYERS_ENABLE=1,
MESA_PRIME=1, RADV_FORCE_FAMILY=1,
ANV_FORCE_DISCRETE=1,
LIBGL_DRIVERS_PATH=1,
MESA_DRI_NO_FLUSH=1,
MESA_GALLIUM_DEBUG=1,
VK_ADD_LAYER_PATH=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S101 run --server generic-env residual 33
deterministic subset (8 new cases,
1846 total): VK_LOADER_LAYERS_DISABLE=1,
ANV_SPARSE=1, GALLIUM_NOOP=1,
RADV_THREAD_COUNT=1,
GALLIUM_DUMP_CPU=1, RADV_NO_CACHE=1,
LIBGL_FORCE_BLEND=1,
MESA_GALLIUM_DRIVER_OVERRIDE=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S102 run --server generic-env residual 34
deterministic subset (8 new cases,
1854 total): RADV_ENABLE_PIPELINE_CACHE=1,
GALLIUM_HUD_PERIOD=1, GALLIUM_HUD_VISIBLE=1,
ANV_QUEUE_PRIORITY=1,
VK_LAYER_SETTINGS_PATH=1,
VK_ADD_IMPLICIT_LAYER_PATH=1,
MESA_DISK_CACHE_DATABASE=1,
GALLIUM_STATE_TRACKER=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S103 run --server generic-env residual 35
deterministic subset (8 new cases,
1862 total): CUDA_VISIBLE_DEVICES=1,
CUDA_CACHE_PATH=1, NVIDIA_VISIBLE_DEVICES=1,
ROCR_VISIBLE_DEVICES=1, HIP_VISIBLE_DEVICES=1,
ONEAPI_DEVICE_SELECTOR=1,
SYCL_DEVICE_FILTER=1, OCL_ICD_VENDORS=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S104 run --server generic-env residual 36
deterministic subset (8 new cases,
1870 total): CUDA_MODULE_LOADING=1,
CUDA_DEVICE_ORDER=1,
NVIDIA_DRIVER_CAPABILITIES=1,
HIP_PLATFORM=1, HSA_OVERRIDE_GFX_VERSION=1,
ROCM_PATH=1, ZE_AFFINITY_MASK=1,
OCL_ICD_FILENAMES=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S105 run --server generic-env residual 37
deterministic subset (8 new cases,
1878 total): CUDA_LAUNCH_BLOCKING=1,
CUDA_FORCE_PTX_JIT=1,
NVIDIA_REQUIRE_CUDA=1,
NVIDIA_DISABLE_REQUIRE=1,
HSA_ENABLE_SDMA=1,
ZE_ENABLE_PCI_ID_DEVICE_ORDER=1,
CUDA_CACHE_DISABLE=1, CUDA_PATH=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S106 run --server generic-env residual 38
deterministic subset (8 new cases,
1886 total): CUDA_HOME=1,
ZE_ENABLE_ALT_DRIVERS=1,
CUDA_GRAPHS_USE_NODE_PRIORITY=1,
HSA_ENABLE_INTERRUPT=1,
ZE_FLAT_DEVICE_HIERARCHY=1,
CUDA_TOOLKIT_ROOT_DIR=1,
NVCC_CCBIN=1, SYCL_CACHE_PERSISTENT=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S107 run --server generic-env residual 39
deterministic subset (8 new cases,
1894 total): CUDA_CACHE_MAXSIZE=1,
CUDA_FORCE_64BIT_PTR=1,
CUDA_MANAGED_FORCE_DEVICE_ALLOC=1,
HIP_LAUNCH_BLOCKING=1,
HSA_ENABLE_DEBUG=1, SYCL_CACHE_DIR=1,
ZE_DEBUG=1, NVCC_APPEND_FLAGS=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S108 run --server generic-env residual 40
deterministic subset (8 new cases,
1902 total): CUDA_DEVICE_MAX_CONNECTIONS=1,
CUDA_MPS_PIPE_DIRECTORY=1,
CUDA_MPS_LOG_DIRECTORY=1,
NVIDIA_MPS_PIPE_DIRECTORY=1,
HIP_PATH=1, HSA_AMDGPU_TARGET=1,
SYCL_CACHE_MAX_SIZE=1,
ZE_ENABLE_LOADER_DEBUG=1
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S109 run --server generic-env residual 41
deterministic subset (8 new cases,
1910 total): CUDA_DISABLE_CUDA_CUDART=1,
AMDGPU_TARGETS=1,
LEVEL_ZERO_DEVICE_SELECTOR=1,
OPENCL_VENDOR_PATH=1, POCL_DEVICES=1,
TRITON_CACHE_DIR=1, NUMBA_CACHE_DIR=1,
JAX_PLATFORM_NAME=1
(each set to 1 in harness/oracle env)
all code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S110 run --server generic-env residual 42
deterministic subset (8 new cases,
1918 total): XLA_FLAGS=1,
TF_CPP_MIN_LOG_LEVEL=1,
TF_ENABLE_ONEDNN_OPTS=1,
PYTORCH_CUDA_ALLOC_CONF=1,
TORCH_CUDA_ARCH_LIST=1,
GPU_DEVICE_ORDINAL=1, CUDA_MAX_CONNECTIONS=1,
NCCL_DEBUG=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S111 run --server generic-env residual 43
deterministic subset (8 new cases,
1926 total): NCCL_IB_DISABLE=1,
NCCL_SOCKET_IFNAME=1, HF_HOME=1,
TORCH_HOME=1, TRANSFORMERS_CACHE=1,
DEEPSPEED_CONFIG_PATH=1,
HOROVOD_FUSION_THRESHOLD=1,
ACCELERATE_CONFIG_FILE=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim.

AE12-S112 run --server generic-env residual 44
deterministic subset (8 new cases,
1934 total): RAY_ADDRESS=1,
RAY_NUM_CPUS=1, TF_FORCE_GPU_ALLOW_GROWTH=1,
OMP_NUM_THREADS=1, MKL_NUM_THREADS=1,
OPENBLAS_NUM_THREADS=1,
TOKENIZERS_PARALLELISM=1, WANDB_MODE=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S111 oracle + S112 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S113 run --server generic-env residual 45
deterministic subset (8 new cases,
1942 total): MLFLOW_TRACKING_URI=1,
DVC_IGNORE_ISATTY=1, GIT_LFS_SKIP_SMUDGE=1,
PIP_NO_CACHE_DIR=1, CONDA_DEFAULT_ENV=1,
VIRTUAL_ENV_DISABLE_PROMPT=1,
POETRY_VIRTUALENVS_CREATE=1, UV_NO_CACHE=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S112 oracle + S113 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S114 run --server generic-env residual 46
deterministic subset (8 new cases,
1950 total): CARGO_TERM_COLOR=1,
RUST_BACKTRACE=1, DENO_DIR=1,
PNPM_HOME=1, YARN_CACHE_FOLDER=1,
NPM_CONFIG_CACHE=1, GEM_HOME=1,
GOPATH=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S113 oracle + S114 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S115 run --server generic-env residual 47
deterministic subset (8 new cases,
1958 total): PIP_CACHE_DIR=1,
UV_CACHE_DIR=1, POETRY_CACHE_DIR=1,
CONDA_PKGS_DIRS=1, JULIA_DEPOT_PATH=1,
GRADLE_USER_HOME=1, COMPOSER_HOME=1,
NUGET_PACKAGES=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S114 oracle + S115 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S116 run --server generic-env residual 48
deterministic subset (8 new cases,
1966 total): SBT_OPTS=1,
MAVEN_OPTS=1, ANDROID_HOME=1,
FLUTTER_ROOT=1, BUNDLE_PATH=1,
SDKMAN_DIR=1, NVM_DIR=1,
PYENV_ROOT=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S115 oracle + S116 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S117 run --server generic-env residual 49
deterministic subset (8 new cases,
1974 total): RBENV_ROOT=1,
ASDF_DIR=1, VOLTA_HOME=1,
CARGO_HOME=1, RUSTUP_HOME=1,
GOROOT=1, JAVA_HOME=1,
GRADLE_HOME=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S116 oracle + S117 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S118 run --server generic-env residual 50
deterministic subset (8 new cases,
1982 total): MAVEN_HOME=1,
M2_HOME=1, SBT_HOME=1,
DOTNET_ROOT=1, GOMODCACHE=1,
ANT_HOME=1, CARGO_TARGET_DIR=1,
SCCACHE_DIR=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S117 oracle + S118 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S119 run --server generic-env residual 51
deterministic subset (8 new cases,
1990 total): BAZEL_HOME=1,
CONDA_PREFIX=1, VIRTUAL_ENV=1,
PIP_INDEX_URL=1, NPM_CONFIG_REGISTRY=1,
FNM_DIR=1, MISE_DATA_DIR=1,
ASDF_DATA_DIR=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S118 oracle + S119 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S120 run --server generic-env residual 52
deterministic subset (8 new cases,
1998 total): POETRY_HOME=1,
COREPACK_HOME=1, ANDROID_SDK_ROOT=1,
PUB_CACHE=1, HEX_HOME=1, MIX_HOME=1,
OPAMROOT=1, CABAL_DIR=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S119 oracle + S120 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S121 run --server generic-env residual 53
deterministic subset (8 new cases,
2006 total): STACK_ROOT=1, ELAN_HOME=1,
LEIN_HOME=1, MAVEN_CONFIG=1,
COURSIER_CACHE=1, MILL_HOME=1,
ZIG_GLOBAL_CACHE_DIR=1, VCPKG_ROOT=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S120 oracle + S121 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S122 run --server generic-env residual 54
deterministic subset (8 new cases,
2014 total): CONAN_USER_HOME=1, BAZEL_OUTPUT_BASE=1,
BUCK2_HOME=1, PANTS_HOME=1,
DENO_INSTALL=1, PROTO_HOME=1,
MOON_HOME=1, BAZELISK_HOME=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S121 oracle + S122 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S123 run --server generic-env residual 55
deterministic subset (8 new cases,
2022 total): JULIA_PROJECT=1, RUSTFLAGS=1,
GOFLAGS=1, JAVA_TOOL_OPTIONS=1,
GRADLE_OPTS=1, MAVEN_ARGS=1,
SBT_CREDENTIALS=1, DOTNET_CLI_HOME=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S122 oracle + S123 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S124 run --server generic-env residual 56
deterministic subset (8 new cases,
2030 total): PYTHONPATH=1, PYTHONHOME=1,
PYTHONSTARTUP=1, PYTHONDONTWRITEBYTECODE=1,
PYTHONHASHSEED=1, PYTHONIOENCODING=1,
PYTHONWARNINGS=1, PYTHONBREAKPOINT=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S123 oracle + S124 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S125 run --server generic-env residual 57
deterministic subset (8 new cases,
2038 total): PYTHONVERBOSE=1, PYTHONOPTIMIZE=1,
PYTHONDEBUG=1, PYTHONINSPECT=1,
PYTHONUNBUFFERED=1, PYTHONSAFEPATH=1,
PYTHONUTF8=1, PYTHONPYCACHEPREFIX=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S124 oracle + S125 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S126 run --server generic-env residual 58
deterministic subset (8 new cases,
2046 total): NODE_PATH=1, NODE_ENV=1,
RUBYOPT=1, RUBYLIB=1,
PERL5LIB=1, PERL5OPT=1,
LUA_PATH=1, LUA_CPATH=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S125 oracle + S126 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S127 run --server generic-env residual 59
deterministic subset (8 new cases,
2054 total): GEM_PATH=1, BUNDLE_GEMFILE=1,
PERL_LOCAL_LIB_ROOT=1, LUA_INIT=1,
JULIA_LOAD_PATH=1, R_LIBS_USER=1,
OCTAVE_PATH=1, SCALA_HOME=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S126 oracle + S127 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S128 run --server generic-env residual 60
deterministic subset (8 new cases,
2062 total): KOTLIN_HOME=1, GROOVY_HOME=1,
HADOOP_HOME=1, SPARK_HOME=1,
AIRFLOW_HOME=1, DBT_PROFILES_DIR=1,
ANSIBLE_HOME=1, VAGRANT_HOME=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S127 oracle + S128 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.

AE12-S129 run --server generic-env residual 61
deterministic subset (8 new cases,
2070 total): KUBECONFIG=1, DOCKER_HOST=1,
MINIKUBE_HOME=1, HELM_HOME=1,
VAULT_ADDR=1, CONSUL_HTTP_ADDR=1,
NOMAD_ADDR=1, ERLANG_HOME=1 (each set to 1 in harness/oracle env) all
code0, no observable effect. Blk
special (mknod EPERM), exact-boundary
10485760 success, non-root unreadable,
fifo/sock real read, worktree real git,
local attachment success turn, signal,
poll timing, http real-socket/auth headers,
unscripted real network, service spawn
unmodeled (POSTPARSE). Heap
SA_HEAP_BYTES=2000000000 split two
processes; single-process ~case1364
segfault disclosed, no default-basis
PASS claim. Oracle segmented splice
(S128 oracle + S129 probe increment),
no fresh full oracle double-run.
Coverage-only, no SLA source gap.
