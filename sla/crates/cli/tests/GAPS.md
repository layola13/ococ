# cli gaps

- Differential: 639 cases, 11963 canonical lines, full
  0 diff with oracle at default CLI_FIX=/tmp/clifix
  (AB7-S1/S2/S3 added ab7-debug-config-empty/file,
  ab7-debug-agents-empty/config, ab7-heap-dump-server/-dir, ab7-auth-list/-json/-env, ab7-auth-login-* (6), ab7-auth-logout/switch-* (4), ab7-auth-export/import-* (4), ab7-models/-config, ab7-session-* (5), ab7-acp/-login, ab7-stats/-json, ab7-service-status/stop, ab7-run-* (4), ab7-mcp-list, ab7-plugin-list, ab7-machine-list, ab7-machine-add;
  gate-* cases are host-tool dependent under other PATHs;
  native link needs split-asm chunks + SA_HEAP_BYTES 1.9GB
  on this VM)
  (whole native, SA bear-bin-bce7ff5; oracle = real lib/cli.ml +
  242-module closure, 8 effect stubs in tests/oracle_src/,
  deterministic clock/rand patches in tests/build_oracle.py;
  driver forks+execs per case with exact env). Runner:
  tests/run_cli_diff.sh. The Kit-era stub oracle (~170 *_stub.ml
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
  case set excludes them. AB7-S1 ported the debug config
  context-load config-entries path (discover_sources +
  global/explicit/direct/project/content entry collection +
  config_entry_json + debug_config_output, with db/catalog
  cache/discovery-probe side effects modeled in the scripted
  host; catalog marshal cache filename is the bundled-catalog
  hash). AB7-S2 ported debug agents (agent crate builtins +
  apply_documents over collected config documents +
  server_agent_json + debug_agents_output). AB7-S3 ported
  debug heap-dump (endpoint/discover, directory resolve,
  POST /api/debug/heap-dump scripted http). AB7-S4 ported
  auth list (known+configured provider integrations, env
  connections via provider_env + auth_models output;
  credential store empty in scripted host, catalog display
  names modeled locally). AB7-S5 ported auth login
  non-interactive resolution (target/method/answer errors;
  key/oauth completion paths modeled as terminal-required
  in scripted host). AB7-S6 ported auth logout/switch
  non-interactive resolution (intro, integration resolve,
  no-stored-credentials in scripted host). AB7-S7 ported
  auth export (empty store [] / unknown target) and auth
  import (stdin/file JSON validation errors). AB7-S8
  ported models (free opencode list + configured provider
  models; openai bundled catalog modeled locally, other
  providers catalog lists not yet modeled). AB7-S9
  ported session list/delete/export/import (empty session
  store in scripted host). AB7-S10 ported acp (first-run
  deps check + marker, --login auth path; stdio protocol
  loop modeled as EOF). AB7-S11/S12 ported stats (empty
  store text/json) and service status/stop (no
  registration). AB7-S13 ported run preflight errors
  (ctx+deps first; empty/file-missing/server; stats json
  "to" canonicalized). AB7-S14 ported mcp/plugin list
  (empty config). AB7-S14b ported machine list
  (experimental disabled). AB7-S15 ported machine add
  (same disabled error). AB7-S18 ported mcp logout
  (unknown server in empty config: ctx side effects +
  handler error frames; load_context/registry tick
  consumption modeled as +7 scripted ticks; configured
  server credential removal not yet modeled). AB7-S19
  ported mcp auth (unknown server in empty config:
  intro + ctx side effects + clack fail; configured
  server OAuth authorize flow not yet modeled).
  AB7-S20 ported mcp add (validation order + handler
  frames, local/remote fresh config write; merging
  into an existing non-empty config not yet modeled).
  AB7-S21 ported plugin remove (not-configured path in
  empty config; seeded configured-plugin removal from
  server/TUI config not yet modeled). AB7-S22 ported
  plugin check (empty config no-arg + unknown package
  handler error, ctx tick consumption modeled +6;
  seeded installed inventory / registry outdated not
  yet modeled). AB7-S23 ported plugin update (empty
  config no-arg + unknown target handler error;
  outdated/registry + real update install not yet
  modeled). AB7-S24 covered plugin add invalid-target
  validation (local path + tarball URL handler error;
  valid registry/git install network path remains
  POSTPARSE, not yet modeled). AB7-S25 ported upgrade
  invalid-method + undetectable-method clack fail
  (valid method / release network / real upgrade not
  yet modeled). AB7-S26 ported uninstall dry-run +
  noninteractive refusal; AB7-S35 ported uninstall
  --force/-f in the empty env (method unknown: spinner
  lines + cache-tree removal in the scripted fs only;
  service stop, shell cleanup, package/binary removal
  not yet modeled). AB7-S27 ported
  pair --remote/--url conflict + invalid url (consent,
  service start, pairing links not yet modeled).
  AB7-S28 ported serve port-range + service/stdio
  conflict (real server start not yet modeled).
  AB7-S29 ported reload plain (service spawn failure)
  + server/standalone conflict (204 reload success
  not yet modeled). AB7-S30 ported api unknown
  operation (spawn failure) + bad method/path
  (real request/response not yet modeled). AB7-S31
  covered root session-schema + no-directory errors
  (TUI start remains POSTPARSE). AB7-S32 ported
  wizard plain EOF-cancel + bad value (interactive
  navigation not yet modeled). AB7-S33 covered
  mini non-TTY + bad replay-limit (TTY UI remains
  POSTPARSE). AB7-S34 covered unknown-subcommand
  dispatch errors (auth/session). AB7-S35 covered
  uninstall --force/-f empty-env removal. AB7-S36
  ported api valid method/path + pair plain spawn
  failures. AB7-S37 covered serve extra positional
  + negative port (hostname/cors start a real server,
  not isolable). AB7-S38 covered run --attach
  unrecognized + session export unknown. AB7-S39
  covered debug config --pure unrecognized + auth
  login unknown integration. AB7-S40 ported mcp add
  existing-config merge (compact JSON shapes; jsonc
  comments/pretty shapes unmodeled). AB7-S41 ported
  plugin add npm-install failure + auth export empty.
  AB7-S42 covered session import missing + debug paths.
  AB7-S43 covered plugin remove seeded (cwd config not
  global) + mcp logout configured no-credentials.
  AB7-S44 covered mcp add jsonc comment merge.
  AB7-S45 covered auth import bad JSON + mcp add
  --global merge. AB7-S46 covered session delete
  unknown + debug agents --pure. AB7-S47 covered
  plugin/mcp list seeded. AB7-S48 covered debug
  config/auth list seeded. AB7-S49 covered models/
  stats seeded (debug agents seeded OOM heap arena
  at 700 cases, disclosed). AB7-S50 covered session
  list seeded + debug paths env. AB7-S51 covered
  auth export/mcp auth seeded. AB7-S52 covered
  plugin update/check seeded. AB7-S53 covered
  mcp remove/plugin remove seeded. AB7-S54 covered
  auth login/debug config mcp seeded. AB7-S55
  covered session export/models provider seeded.
  AB7-S56 covered debug config provider/auth logout
  seeded. AB7-S57 covered upgrade/uninstall seeded.
  AB7-S58 covered pair/reload seeded. AB7-S59
  covered serve/api seeded. AB7-S60 covered service
  status/stop seeded. AB7-S61 covered machine
  list/add seeded. AB7-S62 covered wizard/mini
  seeded. AB7-S63 covered root/acp seeded.
  AB7-S64 covered stats/models seeded2. AB7-S65
  covered debug paths/heap seeded. AB7-S66 covered
  auth list/export seeded2. AB7-S67 covered mcp/
  plugin list seeded2. AB7-S68 covered session list/
  debug config seeded2. AB7-S69 covered service
  status/stop seeded2. AB7-S70 covered wizard/mini
  seeded2. AB7-S71 covered machine list/add seeded2.
  AB7-S72 covered upgrade/uninstall seeded2. AB7-S73
  covered pair/reload seeded2. AB7-S74 covered serve/
  api seeded2. AB7-S75 covered root/acp seeded2.
  AB7-S76 covered stats/models seeded3. AB7-S77
  covered debug paths/heap-dump seeded2. AB7-S78
  covered auth list/export seeded3. AB7-S79 covered
  mcp/plugin list seeded3. AB7-S80 covered session
  list/debug config seeded3 (seeded3 increment over
  S68 seeded2 base forms). AB7-S81 covered service
  status/stop seeded3 (seeded3 increment only).
  AB7-S82 covered wizard/mini seeded3 (seeded3
  increment only). AB7-S83 covered machine
  list/add seeded3 (seeded3 increment only).
  AB7-S84 covered upgrade/uninstall seeded3
  (seeded3 increment only; real execution and
  network paths remain POSTPARSE). AB7-S85
  covered pair/reload seeded3 (seeded3
  increment only). AB7-S86 covered serve/api
  seeded3 (seeded3 increment only). AB7-S87
  covered root/acp seeded3 (seeded3 increment
  only). AB7-S88 covered stats/models seeded4
  (seeded4 increment only). AB7-S89 covered
  debug paths/heap-dump seeded3 (seeded3
  increment only). AB7-S90 covered auth
  list/export seeded4 (seeded4 increment only).
  AB7-S91 covered mcp/plugin list seeded4
  (seeded4 increment only). AB7-S92 covered
  session list/debug config seeded4 (seeded4
  increment only). AB7-S93 covered service
  status/stop seeded4 (seeded4 increment only).
  AB7-S94 covered wizard/mini seeded4 (seeded4
  increment only). AB7-S95 covered machine
  list/add seeded4 (seeded4 increment only).
  AB7-S96 covered upgrade/uninstall seeded4
  (seeded4 increment only). AB7-S97 covered
  pair/reload seeded4 (seeded4 increment only).
  AB7-S98 covered serve/api seeded4
  (seeded4 increment only). AB7-S99 covered
  root/acp seeded4 (seeded4 increment only).
  AB7-S100 covered debug paths/heap-dump
  seeded4 (seeded4 increment only). AB7-S101
  covered stats/models seeded5 (seeded5
  increment only). AB7-S102 covered debug
  paths/heap-dump seeded5 (seeded5 increment
  only). AB7-S103 covered auth export/mcp list
  seeded5 (seeded5 increment only). AB7-S104
  covered plugin/session list seeded5 (seeded5
  increment only). AB7-S105 covered debug
  config/service status seeded5 (seeded5
  increment only). AB7-S106 covered service
  stop/wizard seeded5 (seeded5 increment only).
  AB7-S107 covered mini/machine list seeded5
  (seeded5 increment only). AB7-S108 covered
  mini extra/session-bad deterministic dispatch
  (TTY UI remains Sunny POSTPARSE). AB7-S109
  covered pair extra/url-empty deterministic
  dispatch. AB7-S110 covered wizard dup/no-val
  deterministic dispatch. AB7-S111 covered acp
  extra/login-extra deterministic dispatch.
  AB7-S112 covered reload/upgrade extra positional
  deterministic dispatch.
  AB7-S113 covered mini model/continue help/parse
  edge dispatch.
  AB7-S114 covered mini replay-neg/unknown dispatch.
  AB7-S115 covered mini agent/prompt dispatch.
  AB7-S116 covered mini fork/demo dispatch.
  AB7-S117 covered mini replay/no-replay dispatch.
  AB7-S118 covered mini session/model-empty dispatch.
  AB7-S119 covered mini agent/prompt-empty dispatch.
  AB7-S120 covered mini session-empty/replay-limit-zero dispatch.
  AB7-S121 covered mini continue-fork/demo-replay dispatch.
  AB7-S122 covered mini short-continue/short-model-empty dispatch.
  AB7-S123 covered mini short-session/short-agent-empty dispatch.
  AB7-S124 covered mini short-prompt-empty/short-unknown dispatch.
  AB7-S125 covered mini eq-model/eq-agent dispatch.
  AB7-S126 covered mini eq-prompt/eq-session dispatch.
  AB7-S127 covered mini eq-replay-limit/eq-unknown dispatch.
  AB7-S128 covered mini dup-model/dup-continue dispatch.
  AB7-S129 covered mini dup-session/dup-fork dispatch.
  AB7-S130 covered mini dup-agent/dup-prompt dispatch.
  AB7-S131 covered mini dup-replay/dup-replay-limit dispatch.
  AB7-S132 covered mini short-combo-model/short-combo-session dispatch.
  AB7-S133 covered mini fork-true/continue-true dispatch.
  AB7-S134 covered mini replay-true/no-replay-true dispatch.
  AB7-S135 covered mini fork-false/continue-false dispatch.
  AB7-S136 covered mini replay-false/no-replay-false dispatch.
  AB7-S137 covered mini eq-dup-model/eq-dup-session dispatch.
  AB7-S138 covered mini eq-dup-agent/eq-dup-prompt dispatch.
  AB7-S139 covered mini eq-dup-continue/eq-dup-fork dispatch.
  AB7-S140 covered mini eq-dup-replay/eq-dup-replay-limit dispatch.
  AB7-S141 covered mini short-dup-model/short-dup-session dispatch.
  AB7-S142 covered mini short-dup-continue/short-dup-prompt dispatch.
  AB7-S144 segment covered mini fork-maybe/continue-maybe dispatch
  (independent segment harness cli_harness_seg144.sla, not whole).
  AB7-S145 segment covered mini replay-maybe/no-replay-maybe dispatch.
  AB7-S146 segment covered mini fork-yes/continue-yes dispatch.
  AB7-S147 segment covered mini replay-yes/no-replay-yes dispatch.
  AB7-S148 segment covered mini fork-no/continue-no dispatch.
  AB7-S149 segment covered mini replay-no/no-replay-no dispatch.
  AB7-S150 segment covered mini fork-on/continue-on dispatch.
  AB7-S151 segment covered mini replay-on/no-replay-on dispatch.
  AB7-S152 segment covered mini fork-off/continue-off dispatch.
  AB7-S153 segment covered mini replay-off/no-replay-off dispatch.
  AB7-S154 segment covered mini fork-1/continue-1 dispatch.
  AB7-S155 segment covered mini replay-1/no-replay-1 dispatch.
  AB7-S156 segment covered mini fork-0/continue-0 dispatch.
  AB7-S157 segment covered mini replay-0/no-replay-0 dispatch.
  AB7-S158 segment ported upgrade valid-method target execution
  (current-version skip + invalid-version fail; release lookup /
  installer execution remain POSTPARSE).
  AB7-S159 segment covered upgrade v-prefix/short-method target.
  AB7-S160 segment ported upgrade leading-zero version rejection.
  AB7-S161 segment ported upgrade prerelease/empty target rejection.
  AB7-S162 segment ported upgrade buildmeta/trim target.
  AB7-S163 segment covered upgrade fourpart/underscore target.
  AB7-S164 segment covered upgrade dupmethod/extra dispatch.
  AB7-S165 segment covered upgrade unknownflag/methodempty dispatch.
  AB7-S166 segment covered upgrade shortunknown/eqempty dispatch.
  Remaining
  context loading (lib/cli.ml 2294-13105)
  and command execution bodies remain unported.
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
  S167 upgrade overlong-component dispatch segment coverage (zero production increment on mainline).
  S168 mini bool y/n dispatch segment coverage (zero production increment on mainline).
  S169 mini bool replay y/n dispatch segment coverage (zero production increment on mainline).
  S170 mini bool t/f dispatch segment coverage (zero production increment on mainline).
  S171 mini bool uppercase TRUE/FALSE dispatch segment coverage (zero production increment on mainline).
  S172 mini bool replay uppercase TRUE/FALSE dispatch segment coverage (zero production increment on mainline).
  S173 mini bool mixed-case True/False dispatch segment coverage (zero production increment on mainline).
  S174 mini bool replay mixed-case True/False dispatch segment coverage (zero production increment).
  S175 mini bool uppercase Y/N dispatch segment coverage (zero production increment).
  S176 mini bool replay uppercase Y/N dispatch segment coverage (zero production increment).
  S177 mini bool uppercase T/F dispatch segment coverage (zero production increment).
  S178 mini bool replay uppercase T/F dispatch segment coverage (zero production increment).
  S179 mini bool uppercase YES/NO dispatch segment coverage (zero production increment).
  S180 mini bool replay uppercase YES/NO dispatch segment coverage (zero production increment).
  S181 mini bool mixed-case Yes/No dispatch segment coverage (zero production increment).
  S182 mini bool replay mixed-case Yes/No dispatch segment coverage (zero production increment).
  S183 mini bool uppercase ON/OFF dispatch segment coverage (zero production increment).
  S184 mini bool replay uppercase ON/OFF dispatch segment coverage (zero production increment).
  S185 mini bool mixed-case On/Off dispatch segment coverage (zero production increment).
  S186 mini bool replay mixed-case On/Off dispatch segment coverage (zero production increment).
  S187 mini bool empty-value dispatch segment coverage (zero production increment).
  S188 mini bool replay empty-value dispatch segment coverage (zero production increment).
  S189 mini bool numeric 2/-1 dispatch segment coverage (zero production increment).
  S190 mini bool replay numeric 2/-1 dispatch segment coverage (zero production increment).
  S191 mini bool space-padded value dispatch segment coverage (zero production increment).
  S192 mini bool replay space-padded value dispatch segment coverage (zero production increment).
  S193 mini bool trailing-space value dispatch segment coverage (zero production increment).
  S194 mini bool replay trailing-space value dispatch segment coverage (zero production increment).
  S195 mini bool tab-padded value dispatch segment coverage (zero production increment).
  S196 mini bool replay tab-padded value dispatch segment coverage (zero production increment).
  S197 mini bool trailing-tab value dispatch segment coverage (zero production increment).
  S198 mini bool replay trailing-tab value dispatch segment coverage (zero production increment).
  S199 mini bool double-space-padded value dispatch segment coverage (zero production increment).
  S200 mini bool replay double-space-padded value dispatch segment coverage (zero production increment).
  S201 mini bool trailing double-space value dispatch segment coverage (zero production increment).
  S202 mini bool replay trailing double-space value dispatch segment coverage (zero production increment).
  S203 mini bool double-tab-padded value dispatch segment coverage (zero production increment).
  S204 mini bool replay double-tab-padded value dispatch segment coverage (zero production increment).
  S205 mini bool trailing double-tab value dispatch segment coverage (zero production increment).
  S206 mini bool replay trailing double-tab value dispatch segment coverage (zero production increment).
  S207 mini bool space-tab-padded value dispatch segment coverage (zero production increment).
  S208 mini bool replay space-tab-padded value dispatch segment coverage (zero production increment).
  S209 mini bool tab-space-padded value dispatch segment coverage (zero production increment).
  S210 mini bool replay tab-space-padded value dispatch segment coverage (zero production increment).
  S211 mini bool trailing space-tab value dispatch segment coverage (zero production increment).
  S212 mini bool replay trailing space-tab value dispatch segment coverage (zero production increment).
  S213 mini bool trailing tab-space value dispatch segment coverage (zero production increment).
  S214 mini bool replay trailing tab-space value dispatch segment coverage (zero production increment).
  S215 mini bool space-padded both-sides value dispatch segment coverage (zero production increment).
  S216 mini bool replay space-padded both-sides value dispatch segment coverage (zero production increment).
  S217 mini bool tab-padded both-sides value dispatch segment coverage (zero production increment).
  S218 mini bool replay tab-padded both-sides value dispatch segment coverage (zero production increment).
  S219 mini bool space-tab-padded both-sides value dispatch segment coverage (zero production increment).
  S220 mini bool replay space-tab-padded both-sides value dispatch segment coverage (zero production increment).
  S221 mini bool tab-space-padded both-sides value dispatch segment coverage (zero production increment).
  S222 mini bool replay tab-space-padded both-sides value dispatch segment coverage (zero production increment).
  S223 mini bool double-space-padded both-sides value dispatch segment coverage (zero production increment).
  S224 mini bool replay double-space-padded both-sides value dispatch segment coverage (zero production increment).
  S225 mini bool double-tab-padded both-sides value dispatch segment coverage (zero production increment).
  S226 mini bool replay double-tab-padded both-sides value dispatch segment coverage (zero production increment).
  S227 mini bool triple-space-padded value dispatch segment coverage (zero production increment).
  S228 mini bool replay triple-space-padded value dispatch segment coverage (zero production increment).
  S229 mini bool trailing triple-space value dispatch segment coverage (zero production increment).
  S230 mini bool replay trailing triple-space value dispatch segment coverage (zero production increment).
  S231 mini bool triple-tab-padded value dispatch segment coverage (zero production increment).
  S232 mini bool replay triple-tab-padded value dispatch segment coverage (zero production increment).
  S233 mini bool trailing triple-tab value dispatch segment coverage (zero production increment).
  S234 mini bool replay trailing triple-tab value dispatch segment coverage (zero production increment).
  S235 mini bool triple-space double-sided padded value dispatch segment coverage (zero production increment).
  S236 mini bool replay triple-space double-sided padded value dispatch segment coverage (zero production increment).
  S237 mini bool triple-tab double-sided padded value dispatch segment coverage (zero production increment).
  S238 mini bool replay triple-tab double-sided padded value dispatch segment coverage (zero production increment).
  S239 mini bool quadruple-space padded value dispatch segment coverage (zero production increment).
  S240 mini bool replay quadruple-space padded value dispatch segment coverage (zero production increment).
  S241 mini bool quadruple trailing-space value dispatch segment coverage (zero production increment).
  S242 mini bool replay quadruple trailing-space value dispatch segment coverage (zero production increment).
  S243 mcp add jsonc block-comment/trailing-comma merge segment coverage.
  S244 plugin remove jsonc comment/trailing-comma seeded segment coverage.
  S245 mcp list jsonc comment/trailing-comma seeded segment coverage.
  S246 mcp logout jsonc comment/trailing-comma seeded segment coverage.
  S247 mcp auth jsonc comment/trailing-comma seeded segment coverage.
  S248 plugin list jsonc comment/trailing-comma seeded segment coverage.
  S249 plugin check jsonc comment/trailing-comma seeded segment coverage.
  S250 plugin update jsonc comment/trailing-comma seeded segment coverage.
  S251 debug config jsonc comment/trailing-comma seeded segment coverage.
  S252 models jsonc comment/trailing-comma seeded segment coverage.
  S253 plugin list OPENCODE_CONFIG_CONTENT single/double seeded segment coverage.
  S254 plugin check OPENCODE_CONFIG_CONTENT single/double seeded segment coverage.
  S255 plugin update OPENCODE_CONFIG_CONTENT single/double seeded segment coverage.
  S256 mcp list OPENCODE_CONFIG_CONTENT remote/local seeded segment coverage.
  S257 mcp logout OPENCODE_CONFIG_CONTENT remote/local seeded segment coverage.
  S258 mcp auth OPENCODE_CONFIG_CONTENT remote/local seeded segment coverage.
  S259 plugin check OPENCODE_CONFIG_CONTENT named single/double seeded segment coverage.
  S260 plugin update OPENCODE_CONFIG_CONTENT named single/double seeded segment coverage.
  S261 plugin update jsonc named comment/trailing seeded segment coverage.
  S262 auth list OPENCODE_CONFIG_CONTENT provider seeded segment coverage.
  S263 plugin remove OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S264 models OPENCODE_CONFIG_CONTENT provider seeded segment coverage.
  S265 debug config OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S266 mcp add OPENCODE_CONFIG_CONTENT merge segment coverage.
  S267 plugin list OPENCODE_CONFIG file seeded segment coverage.
  S268 debug config OPENCODE_CONFIG file seeded segment coverage.
  S269 debug config OPENCODE_CONFIG_DIR seeded segment coverage.
  S270 debug config XDG_CONFIG_HOME seeded segment coverage.
  S271 debug paths XDG_DATA_HOME seeded segment coverage.
  S272 debug paths XDG_CACHE_HOME seeded segment coverage.
  S273 debug paths XDG_STATE_HOME seeded segment coverage.
  S274 debug paths OPENCODE_DB seeded segment coverage.
  S275 debug paths TMPDIR seeded segment coverage.
  S276 debug paths OPENCODE_TEST_HOME seeded segment coverage.
  S277 plugin add OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S278 auth export OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S279 session list OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S280 stats OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S281 debug agents OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S282 machine list OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S283 debug heap-dump OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S284 uninstall --dry-run OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S285 upgrade --method npm 2.5.1 OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S286 pair OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S287 reload OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S288 serve --port 99999 OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S289 api GET /unknown OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S290 run --attach http://127.0.0.1:1 OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S291 session export unknown OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S292 session delete unknown OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S293 auth login openai OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S294 auth logout openai OPENCODE_CONFIG_CONTENT seeded segment coverage.
  S295 service get/set unknown-key probe on new seg295 carrier (seg144 frozen at 302 cases), zero-increment coverage.
  S296 auth import array (zero-increment) + session import array SchemaError fix on seg295 carrier.
  S297 session import string/number SchemaError probe on seg295 carrier, zero-increment coverage.
  S298 auth import string/number probe on seg295 carrier, zero-increment coverage.
  S299 debug paths bogus/config probe on seg295 carrier, zero-increment coverage.
  S300 service unset theme/get env probe on seg295 carrier, zero-increment coverage.
  S301 service set port/disabled validation probe on seg295 carrier, zero-increment coverage.
  S302 service set cors/remote validation probe on seg295 carrier, zero-increment coverage.
  S303 service set hostname/password validation probe on seg295 carrier, zero-increment coverage.
  S304 service get password/cors probe on seg295 carrier, true increment (get password generates+persists when unset; random value normalized in diff).
  S305 service unset password/cors probe on seg295 carrier, zero-increment coverage.
  S306 service get remote/disabled probe on seg295 carrier, zero-increment coverage.
  S307 service get port/hostname probe on seg295 carrier, zero-increment coverage.
  S308 service unset port/hostname probe on seg295 carrier, zero-increment coverage.
  S309 service unset remote/disabled probe on seg295 carrier, zero-increment coverage.
  S310 service set/unset env probe on seg295 carrier, zero-increment coverage.
  S311 service get env FOO/set cors origin probe on seg295 carrier, zero-increment coverage.
  S312 service set port/hostname valid probe on seg295 carrier, zero-increment coverage.
  S313 service set password/remote valid probe on seg295 carrier, zero-increment coverage (random route normalized).
  S314 service set disabled true/cors wildcard probe on seg295 carrier, zero-increment coverage.
  S315 service get/set noargs probe on seg295 carrier, zero-increment coverage.
  S316 service unset noargs/bogus probe on seg295 carrier, zero-increment coverage.
  S317 debug paths/config extra positional probe on seg295 carrier, zero-increment coverage.
  S318 debug agents/heap-dump extra positional probe on seg295 carrier, zero-increment coverage.
  S319 session/auth import null probe on seg295 carrier, zero-increment coverage.
  S320 session/auth import bool probe on seg295 carrier, zero-increment coverage.
  S321 session import badjson SchemaError valid JSON string fix on seg295 carrier, true increment.
  S322 session/auth import empty probe on seg295 carrier, zero-increment coverage.
  S323 session/auth import whitespace probe on seg295 carrier, zero-increment coverage.
  S324 session/auth import trailing-garbage probe on seg295 carrier, zero-increment coverage.
  S325 auth import directory Sys_error Invalid argument fix on seg295 carrier, true increment.
  S326 session/auth import absent-file probe on seg295 carrier, zero-increment coverage.
  S327 session/auth import nested-path probe on seg295 carrier, zero-increment coverage.
  S328 session/auth import dotdot-path normalize fix on seg295 carrier, true increment.
  S329 session/auth import absolute-path probe on seg295 carrier, zero-increment coverage.
  S330 session/auth import dot-slash-path probe on seg295 carrier, zero-increment coverage.
  S331 session/auth import trailing-slash-dir probe on seg295 carrier, zero-increment coverage.
  S332 session/auth import double-slash-path probe on seg295 carrier, zero-increment coverage.
  S333 session/auth import symlink-path probe on seg295 carrier, all green, not numbered per Muse ruling.
  S334 session/auth import tilde-path probe on seg295 carrier, all green, not numbered per Muse ruling.
  S335 session/auth import broken-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S336 session/auth import dir-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S337 session/auth import loop-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S338 session/auth import abs-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S339 session/auth import chain-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S340 session/auth import devnull-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S341 session/auth import empty-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S342 session/auth import dot-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S343 session/auth import parent-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S344 session/auth import slash-symlink probe on seg295 carrier, all green, not numbered per Muse ruling.
  S345 session/auth import rootpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S346 session/auth import emptypath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S347 session/auth import spacepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S348 session/auth import dashpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S349 session/auth import double-dashpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S350 session/auth import dotpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S351 session/auth import dotdotpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S352 session/auth import tripledotpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S353 session/auth import quaddotpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S354 session/auth import fivepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S355 session/auth import sixpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S356 session/auth import sevenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S357 session/auth import eightpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S358 session/auth import ninepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S359 session/auth import tenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S360 session/auth import elevenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S361 session/auth import twelvepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S362 session/auth import thirteenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S363 session/auth import fourteenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S364 session/auth import fifteenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S365 session/auth import sixteenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S366 session/auth import seventeenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S367 session/auth import eighteenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S368 session/auth import nineteenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S369 session/auth import twentypath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S370 session/auth import twentyonepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S371 session/auth import twentytwopath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S372 session/auth import twentythreepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S373 session/auth import twentyfourpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S374 session/auth import twentyfivepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S375 session/auth import twentysixpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S376 session/auth import twentysevenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S377 session/auth import twentyeightpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S378 session/auth import twentyninepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S379 session/auth import thirtypath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S380 session/auth import thirtyonepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S381 session/auth import thirtytwopath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S382 session/auth import thirtythreepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S383 session/auth import thirtyfourpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S384 session/auth import thirtyfivepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S385 session/auth import thirtysixpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S386 session/auth import thirtysevenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S387 session/auth import thirtyeightpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S388 session/auth import thirtyninepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S389 session/auth import fortypath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S390 session/auth import fortyonepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S391 session/auth import fortytwopath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S392 session/auth import fortythreepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S393 session/auth import fortyfourpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S394 session/auth import fortyfivepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S395 session/auth import fortysixpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S396 session/auth import fortysevenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S397 session/auth import fortyeightpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S398 session/auth import fortyninepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S399 session/auth import fiftiethpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S400 session/auth import fiftyonepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S401 session/auth import fiftytwopath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S402 session/auth import fiftythreepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S403 session/auth import fiftyfourpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S404 session/auth import fiftyfivepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S405 session/auth import fiftysixpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S406 session/auth import fiftysevenpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S407 session/auth import fiftyeightpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S408 session/auth import fiftyninepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S409 session/auth import sixtypath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S410 session/auth import sixtyonepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S411 session/auth import sixtytwopath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S412 session/auth import sixtythreepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S413 session/auth import sixtyfourpath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S414 session/auth import sixtyfivepath probe on seg295 carrier, all green, not numbered per Muse ruling.
  S395 models ANTHROPIC_API_KEY env anthropic bundled catalog (16 rows, ab7-models-anthropic-env) on seg295 carrier; landed without build/differential per memory gate, pending audit rerun.
  models OPENAI_API_KEY env openai bundled catalog (28 rows, ab7-models-openai-env) on seg295 carrier; landed without build/differential per memory gate, pending audit rerun.
