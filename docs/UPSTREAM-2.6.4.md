# Upstream 2.5.1 -> 2.6.6 alignment

User directed 2026-12-20: update the original reference to the
latest; the no-chasing-upstream rule is lifted. Target moved
2.6.4 -> v2.6.6 (latest, user 2026-12-20). 2.6.4->2.6.6 is
1767 files, mostly desktop (1542) + core (85) + cli-rs (60);
tui only 4 files (dialog-model sign-in default
gemini-4-hydrogen -> gemini-helium, absorbed in par205).

## Scale

11221 files changed (2.5.1->2.6.6) (+1.73M/-0.74M lines), mostly restructure:
desktop 5039, app 1493, gui-plugins 1303, ai 599, cli-rs 422
(new Rust CLI/TUI beside TS), core 414, session-ui 383,
ai-rs 302, tui 125, ui 72, server 48, plugin 46, data 44,
cli 31, schema 23, client 16, codemode 11, protocol 10,
util 8. Absorb in batches by surface, not wholesale.

## Batch 1 (this line): cache / subagents / footer mechanisms

How 2.6.4 implements it (TS TUI, packages/tui):

- `util/session.ts contextUsage`: last assistant with usage;
  tokens = input+output+reasoning+cache.read+cache.write;
  percent vs model limit.context; `promptTokens =
  input+cache.read+cache.write`; `hasCacheSupport` = last or
  any message cache.read/write > 0, or model cost tier prices
  cache; `coldStart` = support && promptTokens > 0 &&
  cache.read <= 0.
- `util/session-turn.ts cacheHitPercent`: read /
  (input+read+write) * 100; undefined without prompt tokens;
  one decimal (floor) between 99 and 100, else rounded.
- Sidebar (`feature-plugins/sidebar/context.tsx`): Context /
  "<tokens> tokens" / "<percent>% used" / "<hit>% cached" or
  "cold start · 0% cached" / "$<cost> spent" /
  "$<subagentCost> subagents" (family cost minus own, root
  only).
- Footer (`feature-plugins/prompt/footer.tsx`): live counts
  (busyCounts: scripts/images/videos/subagents/shells;
  subagents = family descendants running or owning running
  jobs) with session.child.first shortcut, goal, then core
  (usage, total cost) + extras (cache % hidden on cold start,
  "$<sub> sub"); `promptFooterLayout` sheds extras before
  core/shortcuts as width shrinks (available = width-8 -
  min(28, (width-8)/2)).
- Rust TUI (cli-rs) has a different footer (spinner pill
  "N working", context ring); TS TUI is the shipped surface
  matching user screenshots, align to TS.

Absorbed here: cacheHitPercent formula/precision, cold start
row + footer hide, hasCacheSupport (message-history part),
promptFooterLayout shedding, images/videos live counts.

Still open in this batch: sidebar/footer subagent cost (needs
family cost in TUI data), footer total-cost core item.
(Model cost-tier cache support check absorbed in par211c:
catalog cost tiers pricing cache read/write feed
Context_usage.has_cache_support for sidebar + footer, with
lastAssistantWithUsage compaction/revert-boundary cutoff.)

## Next batches (proposed order)

1. tui (125 files): routes/composer/dialogs/theme diffs.
2. core+server+protocol+schema+client: API/event changes.
3. ai+codemode+plugin: provider/tool/plugin surface.
4. cli commands/flags/help.
5. Web UI (app/session-ui) -- self-made bundle gap remains.

## Batch 2 (par205): tui surface

Absorbed: keybind defaults (command.palette.show
ctrl+p,ctrl+shift+p,super+k; session.message.user.next/previous
super+alt+]/[ -- handlers were missing entirely, added
scrollToMessage semantics for message/user next/previous);
composer scripts tab -> jobs tab (listedJobs: codemode+image+
video, main session only; Scripts name/rows when scripts alone,
Jobs + kind column when media joins; busyTab opens Jobs on
scripts/images/videos; cancel covers media jobs);
fitExecuteCallSummary (URL path -> sibling args -> host
shedding, userinfo elision, wide-char width); dialog-model
sign-in default gemini-helium/high (2.6.6).

Still open in tui batch: reference-completion @alias
autocomplete (needs location reference data in TUI), compaction
fold experiment rendering + session.compaction.toggle,
subagents-tab/inline subagent cost (needs family cost in TUI
data, same as batch 1), dialog inset/layout
refactors, terminal-dimensions shared resize ordering.
(par211 absorbed: stash flock/watch, program-status,
pinned-global, Go refusal, startup resolving, cost-tier
cache, inline subagent label, compaction fold find-match;
see Batch 8.)

## Batch 3 (par206): nested subagents, compaction timing, version

- Nested subagents (2.6.6): `plugin/agent.ts` general no longer
  denies `subagent` (explore still does), and
  `session/subagent-depth.ts` default `experimental.subagent_depth`
  is 2 (was 1 in 2.5.1), so a subagent can spawn its own subagent;
  a grandchild cannot spawn further. Depth default was already 2
  here; the general deny was the blocker. Explore description and
  prompt line updated to the 2.6.6 wording.
- Compaction time: verified against TS TUI
  (`routes/session/index.tsx` CompactionMessage) and cli-rs
  (`routes/session/messages/compaction.rs`) -- the header shows
  label, cancelled, and usage (`<in> in · <out> out`) only; no
  duration is displayed, and the compaction message schema carries
  `time.created` only (no completed). The timing mechanism that is
  new in 2.6.6 is idle compaction (`idle_compaction` flag, opt-in):
  root session, measured prompt >= 200k, cache ttl >= 30m, summary
  armed at start + 0.9*ttl, expires start + ttl, background lead
  60k tokens, cache lifetime 5m, margin 30s. Already implemented
  here; constants locked by test_par206.
- Version identity tracks the aligned release: `--version` now
  `opencode v2.6.6` (central identity in cli_wire; release/build.sh
  derives the package version from it, so tags become
  v2.6.6-0.1.x). Functional version defaults (User-Agent, ACP,
  MCP attach, store location, plugin host, highlights) updated;
  historical dual-serve comments keep their probed version. The
  catalog marshal cache digest includes app_version, so the bump
  forces one re-decode, no stale-shape read.

## Batch 4 (par207): family cost, @alias references, compaction fold

- Subagent family cost (client data.ts session.cost): child shows
  own cost, root sums the descendant family. Session entries now
  carry cost (assistant steps + compaction, max with the stored
  column); sidebar Context shows family "$ spent" plus
  "$ subagents" when descendants spent; prompt footer core is
  usage + family total, extras cache% + "$ sub" (sheds first);
  subagents composer rows append subtree cost / Running.
  Inline subagent tool-row cost+model label done in par211d.
- Reference-completion @alias: bare alias and nested entries
  were already matched (par41); submitted mentions now carry
  the reference root server path, so the file uri resolves
  under the reference (not cwd), line ranges become
  ?start=&end=, Windows drive/UNC server paths emit
  server-flavor file urls, and symlinked directories inside a
  reference are not listed/descended (fs/list parity).
- Compaction fold (experimental compaction_fold): completed
  non-empty summaries fold to "+ Compaction" (high verbosity
  opens by default), header click and palette
  session.compaction.toggle (lowest shown, gated) flip in
  place; running/failed never fold. Find-match force-open and
  fold scroll anchoring done in par211d.

## Batch 5 (par208): core/server HTTP + shell env

Scanned 2.5.1->2.6.6 core (414) + server (48) + protocol/schema/
client commits; absorbed the wire-visible server batch:

- Catalog ETag middleware (server/middleware/etag.ts): weak
  `W/"<sha256-base64url>"` + RFC 9110 strict If-None-Match 304
  for buffered JSON GET/HEAD on /api/config[/shell], /api/model,
  /api/provider, /api/agent, /api/skill, /api/project,
  /api/location (<=2 MiB, skips existing etag/content-encoding/
  no-store/non-JSON); cache-control no-cache default, Vary merge
  (Accept-Encoding, Authorization, X-OpenCode-Directory + cors
  Origin), CORS exposedHeaders etag/vary. Runs before compression
  so 304 skips gzip.
- SSE gzip (process.ts compressEventStream): /api/event only on
  explicit gzip acceptance (never */br alone, malformed member
  rejects, last gzip wins), content-encoding gzip, Vary gains
  Accept-Encoding either way, no-transform preserved. Frames
  ride stored deflate blocks + empty sync-flush block (no zlib
  binding; identity size, incrementally decodable) instead of
  level-6 compression.
- Keep-alive: timeout=60 advertised (was 5), headersTimeout 65s.
- Shell non-interactive env (core shell.ts NON_INTERACTIVE_ENV):
  TERM=dumb, NO_COLOR=1, COLORTERM=, PAGER/GIT_PAGER/GH_PAGER=cat,
  GIT_TERMINAL_PROMPT=0, GIT_EDITOR/GIT_SEQUENCE_EDITOR=false,
  DEBIAN_FRONTEND=noninteractive, CARGO_TERM_PROGRESS_WHEN=never,
  PIP_NO_INPUT=1, PIP_PROGRESS_BAR=off, OPENCODE_TERMINAL=1 for
  pipe-backed commands; PTY keeps xterm-256color.

Still open in core/server: tool-output head+tail truncation,
empty-stop continue, read media path/mime on wire, bare tool
names in Claude Agent, MCP OAuth header/issuer fixes, Claude
usage window on quota errors, gateway model discovery refresh
cadence, transcription word/segment times + audio chat models,
video job resume after restart, persistent-shell configured
shell/quiet-cancel, don't-boot-idle-locations permission list,
durable doorbell wake refactor (internal), Tear models
(test-only). Next: ai+codemode+plugin, then cli, then Web UI.

## Batch 6 (par209): ai + codemode + plugin

Scanned 2.5.1->2.6.6 ai (598 files, mostly catalog refreshes,
Promise/Effect entry split, error-taxonomy renames, examples),
codemode (11), plugin (46, mostly desktop GUI SDK contract 1.22).
Absorbed the wire-visible Chat batch:

- OpenAI Chat `capabilities.systemUpdates` (ai #71264): models
  declaring it (DeepSeek V4.1-Flash / V4-Pro) emit mid-conversation
  system updates as standalone `role:"system"` messages instead of
  the wrapped user turn, deferred across pending tool calls until
  the last tool result (flushed early by the next non-tool
  message). Wired from model capabilities on the Chat routes
  (runner_provider Openai_chat; runner_routing Mantle/Venice/
  Cloudflare chat). Alibaba Chat keeps its own lowering (wrapped),
  as before. Cache abstract role follows native system.
- Reasoning-only / reasoning+whitespace assistant messages are
  omitted from Chat lowering; reasoning beside text/tool calls is
  preserved.
- Hoisted tool-result attachments: image/video/audio parts hoisted
  into the trailing user message carry a preceding text part with
  the file name; PDF `file` parts carry `file.filename`, no label.
- Already present, locked by test: retry-after[-ms] whitespace
  trimming (header_value), Google array-wrapped error message
  unwrap, Responses image detail "auto" + no tool_choice without
  tools, integration OAuth `notice`, interactions-images and xAI
  speech routes, async tools module.

Absorbed later (par213b): plugin `experimental.step` hook trigger
in the step loop ahead of inbox promotion, returned messages
recorded as synthetic history messages (goal reminder still rides
session/context); codemode unlisted-tool resolver (registry tools
outside the inventory resolve only while offered direct this
request, miss error otherwise); session `globalThis` in repl mode
(bare names read/write its properties, persisted as the globalThis
binding, untouched stays empty; one-shot has none); codemode
warmup once per process in the background under full Code Mode;
simple type-annotation erasure in the OCaml execute subset
(let/fun-param/ascription annotations; JS/TS programs still get
the migration error, so TS syntax itself is not erased).

Still open in ai/codemode/plugin: Meta Muse Video 2
(`meta-video` protocol), OpenAI transcription word/segment times
(batch 5 list), Bedrock inline/s3 audio+video, Cohere tool-result
images, pooled Responses WebSocket lifecycle (pool pure logic
exists; session socket reuse/rotation unproven), persistent
reasoning + hosted clock/video_read tools, OpenRouter
reasoning_details replay after tool calls, Foundry Claude cache
breakpoints, media-download cross-origin redirect stripping,
promise-adapter
SessionNotFound mapping + generate.transcription (our plugin host
is NDJSON executables, no promise surface), GUI plugin entrypoint
psychoscript `plugin.toml`/`guiError` (desktop surface). Next:
cli, then Web UI.

## Batch 7 (par210): cli

Scanned 2.5.1->2.6.6 cli (31 files; scripts/build/pack are
release plumbing). Already present, locked by earlier tests:
auth login OAuth `notice` line, stats empty `--project` treated
as absent, plugin add previous-registry-spec replacement in
place, web-ui ETag/no-cache/static-asset set + OPENCODE_WEB_DIR
disk assets (Server9/http_server).

Absorbed:

- Port owner (services/port-owner.ts + server-process.ts): the
  managed-service bind failure now names who holds the port
  (`PID <pid> (<command>)`, lsof -Fpn + ps, command collapsed and
  capped at 200 chars) instead of always "another process".
  Windows netstat/tasklist parsing, netsh excluded-range lookup,
  and the remedy wording (taskkill guidance for opencode/bun
  holders, generic configure otherwise) are ported as pure
  logic; this build is Unix, so describe runs lsof/ps.
- Plugin add legacy GUI warning (handlers/plugin/add.ts): a
  legacy CommonJS ./gui-experimental bundle (.js/.cjs, not a
  plugin.toml manifest) warns on stderr before the config write.
  The warning text existed but was never emitted.
- Per-server TUI storage key (service-config.ts storageKey +
  tui storage.tsx perServer): explicit --server connections get
  tabs-<sha256(origin+path)>.json unless the address is the
  registered service (which shares the managed layout);
  OPENCODE_TUI_CHANNEL picks the registration file.

Still open in cli: auth logout waitForPlugins in the global
config location (remote revoke before removal; our remove
already revokes via oauth_env, plugin sign-in methods in the
global location unproven), run noninteractive persistent-shell
quiet-cancel on exit + tracked-sessions-only wake (our run has
no persistent job flag on the wire), cli config invalid-file
last-good fallback (config.ts `last`), shutdown deadline
constants sourced from client service, app-assets headless
empty-archive API-only mode. Next: Web UI.

Batch 7 leftovers (par213c): cli config get() now returns the
last-good config on an invalid/unreadable cli.json (starting
from merge(content); a missing file replaces it) and update()
refuses to overwrite an invalid file; the plugins reader shares
the rule. Shutdown deadline constants are read from the client
service values (Service.shutdown_deadline_ms/log_flush_ms, the
same source the stop poll derives from) and the deadline is
installed around the serve/run signal teardown (second signal
exits at once, SIGHUP forwards as SIGTERM only with a terminal;
no LayerNode pending registry, so the report's empty case).
App-assets headless empty archive: non-API paths answer the
serveUI empty 404 (static assets no-store), API untouched. Run
noninteractive waits for this prompt's background jobs
(persistent shells excluded), wakes only on tracked sessions'
inbox/active state, renders background_wait, and quiet-cancels
its persistent shells on every exit path; the persistent
marker now rides tool_bash -> Background_jobs -> job.list, and
job.list descendants walks the parent chain. Auth logout runs
the (in-process, global-config-dir-inclusive) plugin load to
completion before the remote revoke. Still open: external
plugin-registered sign-in methods have no revoke registry here,
codemode persistent shells are not job.list entries, and the
cli config schema-invalid (well-formed JSON, wrong field types)
case still loads instead of falling back to last-good.

## Batch 8 (par211a): stash flock/watch, program-status done/error

- Prompt stash (prompt/stash.tsx + util/flock.ts + util/watch.ts):
  push/pop/remove and the startup self-heal now run under the
  original directory flock (`<state>/locks/<sha1(stashPath)>.lock`,
  heartbeat/meta.json, 60s stale break with breaker, 5min wait,
  token-checked release), re-reading the file under the lock and
  rewriting via unique-temp rename; the full PromptInfo JSON is
  preserved across terminals (files/agents/skills/pasted/mode,
  server-file origin default) instead of text only, and entries
  written without `pasted` are normalized rather than dropped.
  Removal matches the last deep-equal entry. The list reloads when
  another terminal changes the file (poll on the idle loop instead
  of fs.watch, same OPENCODE_FILEWATCHER_DISABLE switch), rebuilding
  an open Stash dialog. prompt.stash / prompt.stash.pop /
  prompt.stash.list commands (palette + keybind) were missing and
  are wired; restore brings back mode/pasted/mentions/files.
- Program status (context/program-status.ts + session-tabs.tsx):
  OSC 7501 root summary + per-session records for tabs visited in
  this terminal (blocked > working > error > done, summaries,
  record-ID hashing, title/message clipping, clear on resolve and
  on exit, support query first). Done/error report unread
  succeeded/failed results only under the terminal-results
  experiment, suppressed for the focused viewed session and while
  a job can wake the session. Sync rides the idle loop and the
  drive ticker. Mini footer program status and the session.view
  acknowledgement remain open.
## Batch 8 (par211d): subagent row label, Find, fold anchoring

- Inline subagent tool row (routes/session Subagent): requested
  model label via subagentModelLabel (catalog name, `#variant`
  in parens, unknown reference as typed), child session from
  metadata else continuation input (never on error), running
  while the child session runs, and the child session's own
  cost (data.ts session.cost) appended once it spent anything.
  The original row carries the model label only; cost rides
  last in the same suffix position family cost uses elsewhere.
- Find (session-find experiment, find.ts/find-view.tsx): the
  stub toast is a real FindBar in the prompt's place (draft
  preserved), case-insensitive search over user prompts,
  assistant text and compaction summaries (not reasoning/tool
  output), `Find · N of M` counter, enter/shift+enter wrap,
  esc close, match highlight (current stronger), palette
  session.find gated on the experiment. The current match
  force-opens its folded compaction (foundMessage); a reader
  toggle folds it back with a `· N matches` divider badge and
  wins until Find moves; closing Find leaves a summary only it
  held open expanded. Gaps: counts are over source text, not
  markdown-shown text (a query matching only concealed markup
  still counts), ASCII case folding only, match centering
  locates the occurrence in rendered plain lines.
- Fold scroll anchoring (setGroupExpanded + the fold effect):
  header/palette toggles keep the header on its viewport row,
  closing from inside the body lands on the divider, a
  compaction opening at the transcript end while following
  reads from its start; verbosity drops and same-session
  reloads that fold a summary under the reader land on its
  divider, otherwise the first visible message is pinned.
  Tab scroll restore is still an absolute offset, not the
  original message+screenY anchor; in-place compaction
  completion without a reload does not re-anchor.

## Batch 9 (par212): core/server leftovers from Batch 5

- Tool-output head+tail (tool-output.ts): generic truncation now
  keeps head+tail (ceil/floor halves, whole-line snap, UTF-8
  boundary, marker not counted, single merged text part at the
  first text position, file parts in place), cut note with
  lines/part-of-line and save-failure wording; preset
  metadata.truncated (incl. false) passes through.
- Empty-stop continue (session/runner): stop with no visible
  output (non-blank text or any tool call) publishes the synthetic
  nudge and continues in the same step, at most two continuations;
  the third empty stop fails empty-response. Wired in both the
  cli loop and session_runner.
- Read media text: "<Kind> read successfully: <path> [<mime>]".
- MCP OAuth: same-origin config headers on authorize/discovery/
  register/token/refresh requests (request header wins, cross-
  origin never), Entra {tenantid} issuer template accepted
  alongside trailing-slash tolerance, metadata issuer validated
  in discover, refresh transport injected.
- Gateway discovery cadence: fetches ride SharedCache (10 min
  from load completion, failure keeps last list and still
  timestamps); the 30s poll tick quantizes refresh to
  completion+600..630s.
- Claude Agent bare tool names + quota usage window: pure logic
  only (toolAliases/short/original/rewrite, quota body =
  JSON.stringify(rejected) when limited) -- the Claude Agent
  runtime itself is still missing, so neither is wired.
- Permission list no longer boots idle locations (list only;
  create/get/reply keep session-location semantics).
- Persistent terminals resolve the configured shell from the
  session location (request location fallback) when create has
  no command; explicit command untouched.
- Quiet-cancel wire: job cancel ?quiet=true removes without a
  cancellation notice; default/false queues the cancelled
  notice. In-process callers pass quiet explicitly (TUI false).
- Video jobs: generate configure starts the polling loop, so
  standalone restart resumes provider video jobs. The background
  recovery layer (persisted recovery record, cancelled synthetic
  with the three failure wordings) is still open.
- Transcription word/segment times: timestamps request field,
  verbose_json + timestamp_granularities, segments/words only
  when asked, whisper*/jeff-asr/diarize capabilities, exact
  unsupported wording. The generate.transcription and
  generate.speech routes are live again (2.6.6), schema-validated
  instead of the v2.5.1 404.
- Audio chat models: request validation order and wording,
  transcription chat-completions catalog fallback, dedicated vs
  chat routing rejections (image context, no-audio-input). The
  language-model transcription path (verbatim system prompt,
  audio markers, Gemini safetySettings, content-filter wording)
  is still open; chat audio models currently return
  UnsupportedModel instead of transcribing.

## Batch 10 (par214): remaining ai/core leftovers

- Meta Muse Video 2 (`meta-video`): direct + gateway protocol
  resolution (package -> api), reference images/videos/audios
  (start frame first), end/sound rejections, exact status table,
  content download with same-origin credentials, size/seconds/
  30-day expiry, usage seconds/images/gateway cost, failure
  classification, cancel unsupported. No hardcoded catalog model
  (models.dev delivers it). Bedrock inline/S3 audio+video was
  already lowered;dedicated tests added (inline audio, S3 video,
  parallel tool hoist placeholders, invalid base64/MIME/non-S3).
- Pooled Responses WS: openai-beta handshake header, xAI
  continuation shape (store=false full, strip instructions),
  fallback sticky/request/never, send-not-sent single fallback,
  1009 fallback, checkpoint pending/complete, affinity header
  sort, close on session delete/move + exit, interrupt retire,
  azure enabled validation. Persistent reasoning narrowed to
  the OpenAI protocol routes (Cloudflare gateway native endpoint
  reuses OpenAIResponses upstream, kept), deadline "24h" only,
  /compact experimental+clock. Hosted clock/video_read parser
  wiring on the main route + hosted items embedded at history
  position; video_read tool definition.
- Video background recovery: job-table persisted recovery record
  (persist before fork, settle upsert, delete on notice ack),
  single track entry (wait -> authorize -> copy blobs), restart
  sweep (settled re-notice, running re-track, three failure
  wordings, cancelled synthetic, resume:false). Target base/cwd
  use Place shape with local environment id (no Place concept);
  messageID/callID persisted empty (media handler has no
  tool-call context); sweep hangs on serve configure.
- Audio chat transcription: language-model path (dedicated ASR
  over chat-completions and chat models with audio input),
  verbatim system prompt + audio markers + reminder, Gemini
  safetySettings OFF only on generate-content/interactions,
  timestamps/images validation order, content-filter withheld
  wording + no retry, cost/tokens response.
- Claude Agent runtime: local `claude` subprocess stream-json +
  control protocol (no JS SDK), initialize/hooks/MCP manifest,
  bare tool aliases wired, park across steps with pending tool
  pairing, steer priority, interrupt+drain, idle retire, launch
  fingerprint restart, probe/catalog/status needs_auth, session
  record + fresh/changed/catch-up/continue, quota limited
  mapping. Cut: multi-account rotation, forkSession (fresh +
  checkpoint replay instead), websearch, per-model pricing,
  context-window measurement (default 1M, probe can enable).
  Not verified against a real claude account (fake-claude
  recording replay only).

## Batch 11 (par215): Web UI wrap-up + diff-table subdivision

Web UI is low priority (user 2026-12-20: TUI is the main
surface); this batch closes the server-visible seams and
records what remains, without chasing the visual bundle.

Upstream shape: 2.5.1->2.6.6 deleted packages/app (1495
files) and packages/session-ui (383) wholesale. The shipped
Web UI is now "Rune Web" (Rust/WASM, packages/desktop/apps/
web shell + crates), embedded as unhashed app.js/app_bg.wasm/
boot.js; packages/ui only gained locale keys. Our bundle
stays self-made (~48KB); the serve semantics in
cli services/web-ui.ts + app-assets.ts are the parity surface.

Absorbed:

- Static-asset set completed to web-ui.ts: plugins/ prefix,
  chunk-loader.js / split-manifest.json / terminal.wasm files,
  split-chunk wasm pattern (<name>[.<tag>].<hash12>.wasm), and
  favicon.ico removed from the set (original falls back to the
  shell; headless answers the empty 404; our embedded bundle
  still synthesizes an icon). .psbcpack content-type explicit.
  Matters when OPENCODE_WEB_DIR mounts a real Rune bundle:
  missing chunks now 404 no-store instead of SPA HTML.
- Pairing/URL credentials in the bundle (boot.js
  extractUrlAuth): #pair= redeems GET /auth/connect/<code>,
  #token= / ?auth_token= / ?password= are direct tokens,
  stripped from the URL before anything else, persisted in the
  original opencode-rune.signin / session-token origin maps.
  Before this the server-issued pairing link opened our UI
  signed out. Known divergence kept: OPENCODE_WEB_DIR disk
  bundle wins over embedded here; upstream embedded wins.
- Deep links: ?session=ses_... (and legacy
  /server/<key>/session/<id>) opens the session, switching
  pushStates ?session=, popstate follows. Session list uses
  the Tier-0 query (parentID=null&archived=false&order=desc&
  limit=500) so subagent/archived rows stay out.
- Composer while running: Send queues (delivery "queue"),
  Steer injects (delivery "steer"); before, Send was disabled
  for the whole turn.
- Question forms render by field type (select radio,
  multiselect checkbox, boolean, number/integer, custom
  <key>_custom, hidden skipped) instead of text boxes, and
  pending permission/form asks restore on session open via
  the list endpoints (reload no longer drops them).
- index.html/manifest PWA metadata subset: referrer
  no-referrer, color-scheme, light/dark theme-color
  (#fafafa/#080808), viewport-fit/interactive-widget,
  apple/mobile capable + title, manifest crossorigin
  use-credentials, manifest id/scope/display_override/
  orientation/dark user_preferences/New-session shortcut.
  Icons stay one SVG (no 192/512 PNG set); asset URLs stay
  absolute (root mount; subpath mounting not claimed).

Still open, subdivided (next batches, TUI first):

- TUI: session.view acknowledgement + tab unread wiring
  (server side complete, TUI never acks; unread badge never
  filled), tab scroll restore as message+screenY anchor,
  mini footer program-status, compaction in-place-complete
  re-anchor, Find shown-text counting (Unicode case folding
  separate, low value).
- Core/cli: codemode persistent shells into job.list,
  cli.json schema-invalid last-good fallback (confirm Effect
  Schema excess-field rule first), video recovery sweep on
  TUI/run start + messageID/callID threading.
- Claude Agent: context-window measurement + per-model
  pricing, then accounts rotation + websearch; forkSession
  and real-account verification remain open.
- Web bundle feature gaps with endpoints ready: attachments/
  @mentions, diff/review panel, file browser, terminal,
  model variant picker, session rename/fork/revert/export,
  settings, rich part rendering, service worker (lite),
  theme preload/light scheme. Server-blocked: slash command
  execution registry, provider connect credential landing,
  MCP real connect, browser tunnel WS.
- Not absorbing: desktop + gui-plugins + psychoscript GUI
  runtime, cli-rs/ai-rs parallel Rust, Tear test models,
  promise-plugin SessionNotFound/generate surface and
  external sign-in revoke registry (host-protocol gaps),
  durable doorbell refactor (whole-mechanism or not at all;
  wake_on_restart keeps same-DB interop meanwhile).

Stale table entries closed by this audit: Batch 1 subagent
cost / footer total (Batch 4), Batch 2 @alias / compaction
fold / inline cost (Batches 4+8d), dialog fit/inset and
terminal-dimensions (landed / not applicable), Batch 5 core
list (Batches 9+10; doorbell/Tear remain), Batch 6
generate.transcription route + GUI entrypoint classification
(live / landed), par213a media redirect stripping, Cohere
tool-result images, OpenRouter reasoning_details replay,
Foundry cache breakpoints (landed, unrecorded; redirect
stripping needs the new sqrequest binary shipped).

## Batch 12 (par216): TUI session.view ack/unread, tab anchor,
## mini program-status, compaction re-anchor, Find shown count

Absorbed (session-tabs.tsx / routes/session/{index,anchors,
find}.tsx / mini/footer.ts at v2.6.6):

- session.view ack + tab unread: the TUI now acknowledges the
  focused root session's idle watermark (250ms retry doubling
  to 5s on failure, watermark recorded before posting, stale
  failures ignored), persists time_viewed monotonically
  (row-only UPDATE, time_updated untouched) from both the
  HTTP handler and the TUI hook, and fills tab unread
  (error/activity) from idle/viewed/outcome. Gaps: other-tab
  unread reads the sessions snapshot (stale for foreign
  completions until data refresh; upstream is reactive), and
  terminal focus defaults true where upstream requires
  focus === true.
- Tab scroll restore is a message+screenY anchor (upstream:
  part/group anchor + navigation slack; message granularity
  and no slack here), saved on switch away, restored on
  switch back (vanished anchor follows the bottom, folded
  compaction anchor lands on the divider), deleted on tab
  close.
- Compaction completing in place re-anchors like the fold
  toggle (reader inside lands on the divider, reader below
  keeps their place, following the bottom untouched); the
  running-compaction baseline is tracked per tick only while
  a turn runs or a completion is pending.
- Mini footer program-status: OSC 7501 root+session reports
  with the mini precedence (permission blocked > form blocked
  > working incl. queued/subagent), cleared on exit; skipped
  under plugin frontends (root TUI already reports).
- Find counts shown text for markdown parts (rendered lines,
  unwrapped): concealed fence info no longer counts, a match
  split by inline markup (**nee**dle) counts and paints as
  one occurrence. Gaps: rendered decorations (list bullets,
  our visible link targets) count as shown; Unicode case
  folding still ASCII-only.

Still open after this batch: the subdivided list above minus
the TUI line (core/cli, Claude Agent, Web bundle, not
absorbing).

## Batch 13 (par217): core/cli remaining + Claude window/pricing

Absorbed (codemode shell.ts startJob / cli config config.ts +
schema.ts / video-generate.ts + session restart sweep /
claude-agent probe.ts + provider.ts PRICE_SOURCES /
claude-context-caps.ts at v2.6.6):

- Codemode persistent shells are background jobs from start
  (id = shellID, title/command, persistent marker), so
  job.list/wait/cancel and the completion notice see them like
  direct background shells; reconnect reattach re-registers
  idempotently, cancel quiet-cancels the job first. job_json
  path/model now ride only image/video resp. image (schema/
  job.ts; a shell job's stored output-file path no longer
  leaks). Still open: cross-restart shell recovery rows
  (in-memory registry; direct shell lacks them too) and
  non-persistent codemode foreground shell job registration.
- cli.json is decoded with the original Effect Schema
  semantics: excess fields stripped recursively (never an
  error; the published schema's additionalProperties:false is
  document-generation only), a known field with the wrong
  type/literal/constraint (null included) fails the whole
  decode and load falls back to last-good instead of resetting
  settings. Env OPENCODE_CLI_CONFIG_CONTENT is whole-decoded
  (schema-invalid env dropped whole, plugins included);
  update() refuses a schema-invalid disk file untouched and
  writes only changed leaf paths back into the raw document,
  so excess fields stay in the file and env content is not
  persisted. Legacy tui.json fallback keeps its v1 shape (no
  cli schema decode on the migration input).
- Video recovery: messageID/callID threaded from the tool
  call (step message id pre-allocated before tools settle,
  codemode-inner calls via the active-turn id) into the
  recovery target; re-tracked rows complete with resume=true
  (wakes the owner); the sweep also runs on TUI/mini startup
  (once-guarded, skipped for remote --server; catalog ensured
  before tracking). Still open: recovery authorize does not
  yet use the target agent/message/call context (global leaf
  authorizer), and our serve sweeps in all modes where the
  original sweeps only from the managed service / embedded
  host (kept wider; run-standalone recovery depends on it).
- Claude Agent: probe context discovery now runs
  unconditionally on a supporting version (setModel +
  getContextUsage summary rawMaxTokens per non-default model
  inside one shared 30s budget; failures keep the 1M catalog
  default, never a login failure). Pricing is borrowed from
  the billing catalog provider (PRICE_SOURCES by apiProvider;
  subscription / custom base URL / unknown provider shows no
  cost but still borrows family metadata), priceSource
  persisted with the catalog so restarts show prices without
  running claude; listed lookup strips [1m] and anthropic.
  and falls back to id@default. claude-context-caps: a
  claude-family model whose input window exceeds 432k is
  capped to a 432k context across providers. Still open:
  chat live context measurement (probe picks changes up at
  next refresh), experimental.defaultVariant (no field in our
  model_info), accounts rotation, websearch, forkSession,
  real-account verification.

Still open after this batch: the subdivided list above minus
the core/cli line and minus Claude window/pricing (Web bundle,
not absorbing, plus the per-item gaps named here).

## Batch 14 (par220): Claude rotation / websearch / forkSession

- Accounts rotation (claude/accounts.ts): a chat runs on its own
  saved folder (accounts/<sessionID>), a side call or new fork
  on its parent chat's, a new chat on last-account; the pool
  rotates from there. Converted events are held until a visible
  frame (stream_event or non-error assistant); only a limit
  refusal before anything was shown retries unseen on the next
  folder. Success saves the chat's folder (never for a side
  call) and last-account; all-refuse keeps both. API key/token
  connections and single-folder configs never rotate. Session
  delete also drops accounts/<sessionID>. Not claimed: the
  chat-process status report following the rotated folder (our
  catalog/status still refresh from the probe on the first
  folder; chat live measurement remains open below).
- forkSession branching (claude/fork.ts + sessions branch/
  snapshot): changed histories, compaction/generate side calls
  and new forks copy the source transcript at the deepest safe
  checkpoint (sync/decide boundary: matching prefix, never
  between a tool call and its results, trailing user group kept
  for the new turn) with fresh UUIDs and remapped checkpoints,
  then resume the copy and send only the new input. Done
  directly on the transcript files the SDK helpers read
  (<configDir>/projects/*/<id>.jsonl, prefix verified
  type/message-equal, copy deleted on mismatch); a missing
  transcript or boundary replays the history fresh, as the
  original does when the helper is unavailable. Side-call
  branches are deleted on release in their own folder; the
  primary record/process are untouched. The fork source now
  reaches the runner (session.fork.sessionID was never fed into
  fork_session_id). Not claimed: holding the source session's
  lock while copying (our copy reads the settled record/
  transcript without waiting for a concurrent source turn).
- Claude web search (claude/websearch.ts + websearch.ts):
  registered as provider claude-agent / "Claude Agent" only
  while the integration is connected, never default by
  registration; executes in a throwaway haiku claude outside
  the project (WebSearch only, thinking disabled, maxTurns 2,
  no persistence, relay system prompt, query verbatim), closes
  on the tool result, summary rides the first result, one
  minute cap, missing-claude wording verbatim. Searches use
  the chat connection and the last-account folder when it is
  still in the configured pool. Not claimed: live
  re-registration on credential switch inside one context (the
  websearch service is cached per context, as with the hosted
  provider).
- Still open for Claude Agent: chat live context measurement,
  experimental.defaultVariant, real-account verification.

## Batch 15 (par221): Web bundle feature gaps

Bundle 47,835 -> 84,586 bytes (still under the 128 KiB budget);
endpoints were already live, this wires the client seams.
Live-probed on 127.0.0.1 serve: fs list/find/read, config
array + experimental patch, model variants (7/12 models),
session rename/diff/export/archive, attachment validation
(bad data URL and missing mention file both 400 field files),
pty create + connect-token + websocket replay/echo + resize.

- Attachments/@mentions: picker, drag-drop and paste read
  files locally as data: URIs (20 MiB client cap matching the
  server limit); @ completion over fs/find inserts @path and
  sends file: URI + mention range like the TUI. Attachment-only
  prompts send. Gaps: no @agent/@skill completion (agent select
  exists), no line-range mentions.
- Diff/review panel: session diff endpoint, per-file patch
  with status/+N/-N, refresh, auto-refresh after a turn.
- File browser: fs/list navigation + fs/find search + fs/read
  view (binary note), mention-in-prompt from the viewer.
  Read-only; no editing.
- Terminal: real PTY (create, connect-token with
  x-opencode-ticket, websocket ticket+cursor, raw key input,
  close deletes). Rendering is ANSI-stripped text, not an
  emulator: no alternate screen/cursor addressing, fixed
  100x30 size (no resize-on-panel-resize).
- Variant picker from model.variants, carried in the model
  ref on create/switch and restored from the session.
- Session rename/fork/export/archive; per-user-message fork
  (before) and revert stage with restore/commit banner,
  staged revert restored on session open.
- Settings: config entries merged for display (model,
  default_agent, share, permission bash/edit/webfetch/
  external_directory), saved via experimental config patch
  (null clears); theme system/light/dark is browser-local.
- Rich rendering: user file/agent/skill chips with inline
  images, tool content items, compaction/shell/agent-switched/
  model-switched/skill/idle-error messages, assistant
  cost/tokens/snapshot-files/error/retry meta; markdown gains
  headings/lists/quotes/hr/links (still escape-first).
- Lite service worker (sw.js, already in the static set):
  shell-only cache, navigation network-first, /api network-only.
  Light scheme via prefers-color-scheme + explicit toggle;
  no theme preload script (index stays script-free), so a
  light-theme first paint can flash dark.
- Still open (Web): slash execution, provider connect landing,
  MCP real connect, browser tunnel (server-blocked, Batch 11);
  terminal emulator fidelity, file editing, @agent completion.

## Batch 16 (par224): browser.* server infrastructure

- Original architecture: the desktop owns tabs/CDP/capture; the
  server plugin (`packages/plugin-browser`) owns tools, permission
  and the attachment. No local Chromium/CDP client exists upstream
  either; without a desktop attach the 44 tools are hidden.
- `lib/browser_rpc.ml`: the rpc.ts contract transcribed — 44
  Operations (descriptions verbatim, tool/action input schemas,
  output schemas), Tab/State/File/Command/Result/Outcome/Control/
  tunnel shapes, FailureCode, extension/loopback/matchesURL
  helpers, strict tool-input/action validation.
- `lib/browser_connection.ml`: attachment registry (attempt
  generations, replace semantics, pending commands with 60s
  timeout + cancel control events, tab inventory from `state`),
  legacy chunked TCP tunnel pool (64/attachment, 64KiB chunks,
  half-close).
- `lib/browser_tools.ml`: tools.ts workflow — refuse (config deny,
  no prompt) before normalize, alias/url/path normalization,
  not_attached shapes, wait plans with element probing,
  preview/navigate.path workspace checks, upload/drop byte
  transfer, capture export landing, untrusted content + image
  parts; `experimental.browser` RPC (attach/state/command/result/
  tunnel.open/read/write/close) over rpc.call, control events on
  `rpc.experimental.browser.control`.
- Registration: namespace definitions `browser.*` (permission
  action `browser`, codemode), gated on a live attachment for the
  session; grant/revoke write the ACCESS allow rules into
  session.permissions. Browser skill already transcribed.
- Still open: stream tunnel + egress policy (`tunnel.ticket`/
  `tunnel.grant` answer unavailable; legacy tunnel has no egress
  filtering, as upstream with the flag off), stale-grant reconcile,
  agent deny-rule hiding beyond the session gate, codemode host
  catalog refresh when attach lands mid-session, inspect/target
  two-phase permission, desktop-side CDP itself (Rune).

## Batch 17 (par225): console_watch.* event watches

- Original: `plugin/provider/opencode-watches.ts` (888 lines) +
  the `opencode.ts` publish/syncWatches gate. Watching starts
  when the `console_watches` flag is on, the Console config
  answer carries `x-opencode-event-watches`, the integration
  document is allowed (not policy-withheld) and the active
  credential is not external; otherwise the tools do not
  register and no connection runs.
- `lib/console_watch.ml`: constants verbatim (lease 4401,
  oversized 1009, silence 11m, ack 1000, poll wait 25s / retry
  WS 10m, settle 15s/30s, window 5-in-10m, prompt 20, paused
  text, description 300, minutes max 14d); Watch/WatchEvent/
  EventType decoders; wake text shaping (own/bot/channel_post/
  MCP event/status, one-line labels, body fence); wake limits
  (own-word and 30-quiet-minute reset, unattended skips the 20
  never the window, CI counts toward 20 not the window, mixed
  batch counts once, mid-run steer counts nothing, synthetic
  `msg_watch_<sha256[:26]>` conflict = replay ack, metadata
  source console.watch, delivery steer); settle merging;
  shellTarget (gh pr create / git push branch / artifact share
  slug, root session for artifact comments, 403 refusal told
  once per reason); deleted-session marks (72h retention,
  cancel + ack later events, foreign sessions left
  unacknowledged); prompt hook resets the streak.
- Connection: WebSocket first through sqrequest `--ws`
  (headers resolved per use, ack frames chunked at 1000, lease
  close reconnects at once, oversized logs + backoff, silence
  fails the socket), long-poll fallback with opaque cursor
  when the upgrade is refused (no sqrequest), backoff
  1s doubling to 60s. Verified against a local WS server with
  the real sqrequest (snapshot, ack frame, 4401 reconnect) and
  a fake Console on 127.0.0.1 for poll/tools.
- Tools `console_watch.{watch,unwatch,watches,events}`
  (watch codemode-pinned): descriptions/schemas verbatim,
  target xor server+event refusal, unattended mark kept
  client-side, unwatch only own watches, events descriptions
  collapsed and cut at 300. Registration gated on a synced
  Console; artifact provider `wakes` now follows the same
  sync.
- Still open: no real Console account verification (header,
  stream and poll shapes are from the upstream source/tests
  only); one member per process instead of the per-workspace
  hub shared across Locations (a second context's host
  replaces the first; same-workspace sync only refreshes the
  sign-in); the flag is read on each discovery publish, so a
  flag toggle lands on the next Console config check rather
  than reactively; headers resolve from the active credential
  rather than the pinned connection, so an account switch can
  briefly send the new token before the next publish re-syncs.

## Batch 18 (par226): TUI tab unread reactive, terminal focus,
## part/group scroll anchor + navigation slack

Absorbed (context/session-tabs.tsx, routes/session/{anchors,
anchor-view,index,message-navigation} at v2.6.6), closing the
Batch 12 gaps:

- Other-tab unread is reactive: the idle/drive tick polls the
  open tabs' session rows (fresh row merged monotonically with
  the cached copy: idle/viewed never regress, outcome follows
  the newer idle), so a foreign completion lights the badge and
  a foreign session.view ack clears it without a data refresh.
  cycleUnread now reads live status (unread or attention; the
  stored tabs carry neither, so it never cycled before).
  Session_store.reload also copies time_viewed now.
- Terminal focus is tri-state like the original signal
  (undefined until a focus report or a key): the session.view
  ack requires focused === true, and program-status done/error
  suppression keeps treating undefined as reading.
- Tab scroll restore anchors the mounted part/group target
  (anchors.ts registry: exact part IDs, whole-message body
  part, groupID = first ref + kind + level; collapsed children
  and footers register nothing) with its screen row and saved
  slack flag. A target no longer mounted follows the bottom;
  a folded-compaction place lands on the divider.
- Navigation slack: message jumps, boundary walks
  (findMessageBoundary from the pinned navigation message),
  Find centering and anchor restore add blank rows below the
  transcript when the tail is too short to align the target,
  except restore clamps when a folded summary from the anchor
  onward shrank the transcript and no slack was saved.
  Navigation message/slack count as away-from-bottom and
  unstick sticky scroll; manual move, toBottom, resize,
  submit and session switch clear them.

## Cherry-picked from upstream 2.7 (alignment stays 2.6.6)

- Normalized Git project IDs (#75880, #77079): mixed-case
  remotes on case-insensitive hosts (github.com, gitlab.com,
  bitbucket.org, dev.azure.com, ssh.dev.azure.com,
  vs-ssh.visualstudio.com) and userless SCP remotes resolve to
  one project ID; self-hosted path case stays significant.
  Persisting the normalized ID adopts stored rows from the
  legacy ID (mixed-case hash, plus the root commit for
  userless SCP): sessions, automations, artifacts, saved
  permissions (duplicates dropped, no resurrection),
  env secrets, worktree/project-directory rows and the
  snapshot store move; a fresh normalized row adopts the
  legacy row's metadata/times and the legacy row is archived.
  Adoption runs at store open / db attach, before session
  collections load.
