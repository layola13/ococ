# cxu plugin for opencode-fast (ococ)

Independent plugin (not part of the main program): ships as
its own tarball `cxu-plugin-<version>-linux-x64.tgz` with
`server`, `tui`, `cxu` (standalone CLI) and `web-backend`
executables. The cxu web front-end (`web/assets/`) AND
back-end (`web_backend.ml`/`web_api.ml`, run by
`web-backend` as its own loopback HTTP+WS process) both
live in this package (user 2027-01-01); `/cxu-web
on|off|status|url` is a cxu tui command, and the core only
reverse-proxies to the registered backend through its
generic plugin-web extension point.

**cxu is a third-party relay (中转站) provider connector.**
The data model is copied from
[codex-react-ui](https://github.com/layola13/codex-react-ui)
(`freehand` branch) `ProviderConfig` / `ChannelGroupConfig`:
one provider (a named connection instance of a service
provider — Anthropic, Gemini, xAI, DeepSeek, DeepKey,
Linux DO, Custom provider, …) carries **many groups**, and
each group carries the full detail set from that UI:

- identity: name/ID, kind (text/image), capabilities,
  status (enabled/disabled), tag, remark
- billing/routing: group ratio, group quota limit (USD,
  unlimited when empty) + used quota, priority, weight
- protocol: response protocol (`openai-response` /
  `openai` / `anthropic` / `gemini` — the web enum — plus
  `mistral` / `cohere`, opencode-native protocols spoken
  through opencode's own provider implementation), protocol selection
  (fixed / model_auto), Claude Code header simulation +
  version, prompt-cache routing, group base-URL override,
  endpoint-path override, upstream authentication
  (`inherit`/`bearer`/`anthropic`/`google_api_key`/
  `google_query_key`/`none`)
- credentials: credential source (provider credential or
  group credential), **same-group key rotation pool**
  (one key per line in the reference UI; here a list) with
  key mode `polling` / `random` / `single`
- models: model list (fetched automatically from the
  upstream `/models` on quick create, or entered manually),
  supported endpoint types, context window override
  (0 = model default), model mapping, advanced
  cross-channel model mapping, status-code mapping
- guardrails: auto-ban, request limit / interval, command
  blacklist (enabled + extra fragments), network allowlist
- fallback (channel/group), tiered context ratios,
  catalog group name / catalog-managed flag

Provider-level fields: instance name, provider name, base
URL, API key, default model, channel mode (fast/advanced),
total quota + used, station type
(third_party/rich/charity/official), check-in toggles,
remark, model aliases/rates, capability catalog URL.

## How it connects

The store lives in `~/.config/opencode/cxu.json` (mode
0600, it contains keys; keys are only ever displayed
masked). Every change **syncs** each enabled group into the
opencode config (`~/.config/opencode/opencode.json`) as a
custom provider entry `cxu-<provider>-<group>`:

```json
{ "provider": { "cxu-myrelay-default": {
  "npm": "@ai-sdk/openai",
  "name": "MyRelay / default",
  "options": { "baseURL": "https://relay.example/v1",
               "apiKey": "<picked from the rotation pool>" },
  "models": { "gpt-x": { "name": "gpt-x",
                         "limit": { "context": 1000000 } } }
} } }
```

Protocol → package: `openai-response` → `@ai-sdk/openai`,
`openai` → `@ai-sdk/openai-compatible`, `anthropic` →
`@ai-sdk/anthropic`, `gemini` → `@ai-sdk/google`,
`mistral` → `@ai-sdk/mistral`, `cohere` → `@ai-sdk/cohere`
(the last two are not in the web enum; they map to
opencode's native mistral-chat/cohere-chat providers and
the gateway forwards same-protocol). Only
`cxu-*` entries are touched; the rest of your config is
preserved. `/cxu-replay` removes all `cxu-*` entries.
Sync hot-reloads: the config watcher picks the new entries
up live, so `/model` shows the relay models in the same
session without a restart.

## Editing a relay, and `/connect`

`/cxu-replay` → relay → **Edit relay…** edits name, Base
URL, API key, protocol and enabled status in one form
(protocol/status apply to every group; URL/key edits fetch
models right away). Deeper fields stay under Edit provider
fields / group → Edit group fields, models and the key
rotation pool. Every edit saves and syncs immediately.
Renaming a group is a first-level **Rename group** row in
the group panel (also the `name` field under Edit group
fields, or `cxu group-set <provider> <group> name=<new>`);
the group id and synced `cxu-<provider>-<group>` entry
follow the new name, the old entry is removed, the active
model and fallback references are remapped, and duplicate
names are rejected.

Each group has its own independent settings that override
the provider: **Add Group** asks for the group's API key
(empty explicitly inherits the provider key,
`credentialMode=provider`; a key entered is the group's
own rotation pool), the group's response protocol
(defaulting to the first group's, shown as current), and
an optional Base URL override
(empty inherits the provider URL), then fetches models
right away with the group's effective URL/key. Group →
Edit group fields shows inherit/override state per field
(baseUrl, keys, credentialMode, protocol); editing
baseUrl/keys/credentialMode fetches models immediately to
validate. Fetching a group with no key anywhere guides to
Key rotation pool → Add key instead of failing upstream.
Editing the provider API key propagates to groups whose
pool is exactly the old mirrored single key (the quick
create shape); multi-key pools are untouched.

Synced `cxu-*` entries also appear in opencode's
`/connect` (configured providers get "Manually enter API
Key" there, as in the original). A key set in `/connect`
is stored as a credential and replaces the gateway token
on the wire, so the gateway treats it as the explicit
upstream key for those requests: single key, no pool
rotation/failover, not written into the cxu store.
Deleting the account in `/connect` restores gateway-token
auth with pool rotation. Enable/disable and protocol are
cxu panel settings (the original `/connect` has no such
toggles).

## Local gateway (per-request rotation)

By default sync points each entry at a loopback gateway
run by this plugin (`cxu gateway-serve`, auto-started on
sync, on plugin load, and when the `/cxu-replay` panel
opens with the gateway down — so a gateway killed while
opencode kept running, or a repaired corrupt store,
heals on panel open instead of leaving models pointing
at a dead port; gateway alive / no relays / disabled
writes nothing), so
the group details take effect **per request**:

- **multi-key rotation**: `polling` advances the persisted
  cursor every request, `random` picks per request,
  `single` always the first key; an upstream 401/403/429
  rotates to the next key in the pool and retries
- auth injection per group `authType`/protocol; real keys
  never enter the opencode config (placeholder only)
- model mapping + advanced cross-provider/group
  re-dispatch, status-code mapping
- request limit/interval and group/provider quota checks
  (429 before going upstream)
- `cxu-<provider>-auto` entry (≥2 enabled groups):
  priority bucket first, weighted-random inside it,
  restricted to groups containing the requested model
- every request logged (masked key) to
  `~/.config/opencode/cxu-replay.jsonl`; `/cxu-replay`
- **fallback routing**: `enableFallback` +
  `fallbackGroupName` (same provider) and/or
  `fallbackChannelId` (another provider): a final
  429/500/502/503/504 after the key pool, or a transport
  error, re-dispatches to the fallback group (chains
  terminate; a group never repeats)
- **usage accounting**: response usage (JSON or final SSE
  block; OpenAI/Anthropic/Gemini field names) is charged
  as tokens/500k x groupRatio x tiered-context ratio
  (`enableTieredContext` + `tieredContextRatios` windows
  over input tokens) into `usedQuotaUsd` on group and
  provider, so the quota check trips for real; the request
  log gains `inputTokens`/`outputTokens`/`costUsd`
- **auto-ban**: with `autoBan`, a final 401/403 after all
  keys disables the group (`bannedAt`/`banReason`
  recorded, gateway answers 503) until re-enabled with
  `status=enabled`; 429/5xx never ban. Manually disabled
  groups are refused the same way
- **command blacklist policy** (`/cxu-replay <provider>
  <group> check <command...>` / `rules`): the
  codex-react-ui builtin rules (file/git/disk/database
  destructive, external HTTP, Windows special reads, SSH
  credential probe/read with `ssh -i` identity masking),
  custom `commandBlacklist` fragments, and
  `networkAllowlist` semantics (private hosts allowed;
  public must be https on the default port and match an
  allowlist entry, `*.domain` and path prefixes included).
  The gateway itself cannot intercept tool execution (no
  hooks by design), so this is the checkable policy
  surface driven by the group fields

`/cxu-replay off` restores direct baseURLs with
sync-time key picking. `/cxu-replay status|start|stop`
manages the process. Streaming (SSE) is passed through
chunked.

cxu registers **no hooks** — it never touches the system
prompt or tool descriptions.

Model fetching uses `curl` against `{baseUrl}/models`
(or `{baseUrl}/v1/models` when the base has no `/v1`),
with the group's auth convention.

## Install

```bash
mkdir -p ~/.config/opencode/plugin
tar xzf cxu-plugin-<version>-linux-x64.tgz -C ~/.config/opencode/plugin
chmod +x ~/.config/opencode/plugin/cxu/{server,tui,cxu}
```

Project-local: extract into `<project>/.opencode/plugin/`
instead. From source: `cd plugins/cxu && ./build.sh`.

## Activate / use

Restart opencode-fast. The plugin surface is seven panel
slash commands, each opening a real in-TUI panel (select /
prompt / confirm dialogs over the session; esc backs out).
There are no per-action commands:

```
/cxu-replay    Relay （中转站） panel: add/edit/remove providers,
               groups, key rotation pool, models, protocol,
               sync, gateway, stats -- all inside the panel
/cxu-git       Git panel: changes, diff, stage/unstage, commit,
               branches, history, stash, fetch/pull/push
/cxu-explorer  File explorer panel: browse, open, new,
               rename, delete, search
/cxu-theme     Theme panel: pick/apply/restore themes
/cxu-lang      UI language panel
/cxu-splitview Split view panel (also tab right-click menu)
/cxu-access    Permission preset panel: Read-only + ask /
               Workspace write + ask (default) / Full access
               + ask / Safe bypass (type BYPASS to confirm).
               Maps onto opencode permission rules +
               prompt/autoaccept mode; footer icon shows the
               current preset (🔒/📁/🔓/⚠)
/cxu-save on [provider/model]|off|status|limit on [n]|limit off|rotate on|off
               Save mode: compaction summaries (auto, manual
               /compact, overflow -- existing triggers, no new
               threshold) go to a cheap model you pick instead
               of the chat model, which never changes. Default
               OFF, per session, never persisted: set it again
               in each session; restart clears it. The panel's
               first entry is a custom provider/model typed by
               hand -- any model name, no whitelist -- as long
               as the provider resolves in cxu relay,
               opencode.json, or the host catalog/config;
               relay/config models can also be picked from a
               list. Test & enable probes the model with a
               minimal real call first (async, Esc cancels);
               a failed probe refuses to enable and shows the
               upstream error verbatim. While on, the info bar
               shows $ and the compaction divider names the
               summary model. Small-window models shrink by
               flattening older exchanges (omission marked,
               history not silently dropped). Free models
               judge prompt shape, so a free summary model may
               be rejected by its gateway -- shown verbatim.
               If the model later disappears, compaction
               refuses visibly and asks you to re-pick instead
               of silently billing the chat model.
               Call limit （对话次数上限， panel row or
               `limit on [n]`, default OFF, default 80): the
               provider caps cumulative calls per model in one
               session (100 measured; switching model
               continues, in-place compaction does not reset
               the provider tally). Counting is host-side, per
               session per model -- one per chat step plus
               summary calls -- shown as x/limit in the info
               bar and status. At limit-2, before the next
               turn, the cheap save model (the current model
               when no save model is set) compacts in place
               and the same UI session/conversation continues
               with the count reset; queued/steer input is
               untouched and no handoff file is written.
               Rotate switch （到达上限新开 session id, panel row
               or `rotate on|off`, default OFF): off keeps the
               same upstream session id -- if the main model
               still reports the per-model limit after
               compaction, switch model to continue; on mints
               a fresh upstream session id internally after
               compaction (headers/affinity/prompt_cache_key;
               same UI session, all model tallies reset). A
               failed summary shows in the transcript, stays
               in this session with history intact, does not
               rotate or reset the count, and pauses
               re-triggering until a setting changes.
/cxu-logo on|off|status|set TEXT|badge TEXT|badge-pos POS
               Home first-screen wordmark: on = OPENFAST
               (or your DIY text), off = opencode (default),
               set TEXT = DIY logo in the original glyph
               style, up to 12 glyphs A-Z 0-9 _ . !; space,
               - or | separates words (not counted), words
               get a one-glyph gap and alternate muted/bold
               (set OPEN ULTRA, set codex-ultra), clear =
               drop DIY text. badge TEXT = small red script
               badge top-right, up to 15 chars (badge base
               on opencode); badge alone hides it, badge
               default restores fast. badge-pos
               last|middle|first|bottom (default last =
               top-right over the last letter). Persists
               cli.json logo + logo_text + logo_badge +
               logo_badge_pos, swaps live without restart.
/cxu-tips on|off|status
               Prompt prediction (T3 Code style): ghost-text
               suggestion while typing from prompt history +
               common phrases, Tab accepts. Local only, no
               model call, typing never blocks. Persists
               cli.json tips.
/cxu-relay-setall on|off|status
               One shot over all 14 CLIs below (opencode
               excluded): per-client ok/skipped/failed
               summary, status full table.
/cxu-relay-restart
               Kill the gateway process, clear its state,
               restart it, rebind every on relay to the
               current active group (pinned keep their
               pin; launcher/env/config rewritten), and
               self-check catalog budgets positive.
/cxu-relay-<cli> on|off|status
               Point an external CLI at the cxu gateway +
               current relay: codex claude codebuddy agy pi
               meta grok mini cline command-code copilot
               kilo kiro auggie (every CLI the original cxu
               supports; opencode itself is /cxu-replay).
               on writes that CLI's own config (backup .bak,
               unrelated fields kept), off restores the
               original, status explains; cline instead uses
               an isolated dataDir (cxu-export/cline-data,
               CLINE_DATA_DIR in the launcher) so the real
               ~/.cline is never touched; an info-bar icon
               shows while on. Also in the group panel as
               Export to client… with snippet preview.
               on also installs a launcher
               (cxu-export/<cli>-launch) plus a marked alias
               block in your shell profile (backup
               <profile>.cxu-bak; off removes exactly the
               block), so a new shell's bare CLI runs with
               the gateway env + model args like the
               original cxu spawn and never reaches its own
               login/eligibility flow (agy gateway env,
               muse --provider meta --model --base-url,
               codex -m, cline --provider/-m/--tui,
               command-code --local-only/-m, kiro-cli chat
               --v3 --tui, ...). Already-open shells: run
               the launch command printed by on/status.
               Gateway external route:
               http://127.0.0.1:<port>/api/relay-gateway/<provider>/<group>
               (/v1/responses /v1/messages /v1/chat/completions
               /v1/models; exact gateway token required).
               Fixed-wire CLIs against a group of another
               protocol are translated cross-protocol in
               the gateway (chat/anthropic/responses inbound
               to chat/anthropic/responses/gemini target,
               buffered: a requested stream is synthesized,
               no incremental tokens on translated turns;
               anthropic->chat streams natively). Muse's
               fixed catalog URL is served at the gateway
               origin: GET /muse-code/models (union of all
               enabled text-group models).
               kiro/auggie use gateway adapters like the
               original: kiro env KIRO_KAS_ENDPOINT +
               KIRO_KAS_CONTROL_PLANE_ENDPOINT + KIRO_API_KEY
               points at .../kiro (AWS-JSON x-amz-target +
               AWS EventStream GenerateAssistantResponse,
               ListAvailableModels/GetProfile/...), auggie
               env AUGMENT_API_URL + AUGMENT_API_TOKEN +
               AUGMENT_SESSION_AUTH + AUGMENT_INDEXING_MODE
               points at .../auggie (Augment redirector:
               get-models/chat-stream/chat/completion/...).
               Both translate to OpenAI chat and re-enter the
               gateway chat route, so rotation/quota/mapping
               apply; source the written .env, then run the
               CLI. Real kiro/auggie binaries not yet verified
               against the adapters.
```

Add-relay mirrors the web UI quick create: name -> base URL
-> API key -> protocol, models fetched automatically into
the default group, then synced. Group/provider detail fields
(ratio, priority, weight, keyMode, quota, remark, ...) are
edited from the panel's edit-fields prompt with the web UI
field names. Export/import use the
`codex-react-ui.profile.v1` shape, so profiles move
between cxu and codex-react-ui (standalone CLI below).

The standalone CLI keeps subcommands for scripting:
`cxu add ...`, `cxu list`, `cxu group-set ...`
(env `CXU_STORE` and `OPENCODE_CONFIG` override locations).

## System monitor (standalone `cxu console`)

Copied from codex-react-ui's `SystemMetricsTopBarBadge`
(top-bar badge + hover panel) and its server
`getSystemMetrics` / ssh probe semantics:

```
●  CPU 11%  GPU?  APP 0.1% · 143.8 MB · 36 FPS  RAM 60%  Disk 93%
<hostname>  linux (x86_64)  ⏱ 1天 1小时
🟢 opencode 程序占用  0%  [success]  (0.1% CPU)
  内存 143.8 MB · 1 个进程    sqrequest 未运行
  TUI 渲染帧率  36 FPS [warning]
  渲染模式  GPU? (待读取 / 终端 CPU 渲染)
🟢 CPU 处理器  11%  [success]
  6 核心 · 12th Gen Intel(R) Core(T    Load: 0 / 0 / 0
🟢 RAM 内存占用  60%  [success]
  已用 23.8 GB / 共 39.7 GB    可用 15.9 GB
🔴 Disk 磁盘使用 (/)  93%  [error]
  已用 186.3 GB / 总 200.0 GB    剩余 13.7 GB
```

- Badge: online dot, `CPU %`, GPU render mode
  (`GPU`/`GPU?`), `APP cpu% · memory · FPS`, version
  chip when `CXU_VERSION`/`OPENCODE_VERSION` is set,
  `RAM %`, `Disk %`.
- Progress tiers: `<65` success, `>=65` warning,
  `>=85` error; FPS `>=50` success, `>=30` warning,
  else error (same thresholds as the badge).
- CPU% is a `/proc/stat` delta (idle = idle+iowait);
  application CPU% is the host process tree's cpu-time
  delta / elapsed / cores (1 decimal), memory is summed
  RSS, `sqrequest 已计入/未运行` mirrors the badge's
  Codex CLI line. Tree root is the host opencode process
  (plugin parent) or this process for the standalone
  CLI; `CXU_CONSOLE_ROOT_PID` overrides.
- Memory free = `MemAvailable` (fallback
  MemFree+Buffers+Cached), used = total − free; swap
  line only when swap exists. Disk is `df -Pk <path>`
  (default `/`, pass a path for another mount).
- Metrics cache 15s (the badge poll interval);
  `/cxu-replay refresh` forces a sample,
  `/cxu-replay json` emits the cxu `SystemMetrics`
  JSON shape (plus `gpu`/`fps` extras),
  `cxu console watch [interval] [count] [path]` prints
  the badge line repeatedly (default every 15s).
- Honest TUI gaps: a terminal has no Electron RAF, so
  FPS shows only when injected (`CXU_CONSOLE_FPS` env
  or `fps=N` argument); render mode is terminal/CPU
  rendering, GPU presence is probed from
  `/sys/class/drm` + `/dev/dri` (unknown → `GPU?`,
  like the badge before `gpuFeatureStatus` resolves).

Quick create mirrors the reference UI: name + base URL +
API key + response protocol, models fetched automatically
into the default group. Export/import use the
`codex-react-ui.profile.v1` shape, so profiles move
between cxu and codex-react-ui.

The same commands work standalone: `cxu add ...`,
`cxu list`, `cxu group-set ...` (env `CXU_STORE` and
`OPENCODE_CONFIG` override file locations).

## Disable / uninstall

Disable: `/plugins` toggle `cxu` off, or rename the plugin
directory. Uninstall: delete
`~/.config/opencode/plugin/cxu/`, run `cxu unsync` (or
delete the `cxu-*` provider entries), and delete
`~/.config/opencode/cxu.json` if you no longer want the
stored relay definitions/keys.

## Known limits

Image groups serve `POST /v1/images/generations` and
`/v1/images/edits` through the gateway (same key rotation,
quota, mapping and fallback dispatch as chat; chat routes
to an image group are refused, `/models` lists its models,
and the `auto` entry picks image groups on image routes).
Gemini image models (`gemini-*-image-preview`, or a
provider `image.defaultProtocol`/`image.protocols`
selecting a Gemini protocol) are translated like the
reference UI: `chat/completions` with `modalities`
[text, image] on relay bases, native
`/v1beta/models/<model>:generateContent` (Bearer +
`X-Goog-Api-Key`) on `generativelanguage.googleapis.com`
bases or when `geminiGenerateContent` is selected; the
result (`image_url`, `inlineData`, `fileData`, embedded
URLs, deduped) is normalized back to the OpenAI images
shape (`data: [{url}|{b64_json}]`). Async-video models
(`nano_banana*`, or a provider selecting
`deepkeyAsyncVideos`) submit to `/videos` (model, prompt,
size/n/response_format with the reference defaults), poll
`/videos/<task_id>` every 2s for up to 300s, and normalize
the completed task the same way; a submit without a task
id is a 502 and a failed task surfaces its error text.
`/images/edits` passes through as-is. Forwarded Responses
requests get the reference namespace-tool flattening:
namespace tool groups (top-level and in `additional_tools`
input items) become their member tools under transport
names (the plain member name when unique, `namespace__name`
when the member name repeats across seeds, `__2`/`__3`
suffixes on collisions), and input calls and `tool_choice`
are rewritten to the transport name with `namespace`
dropped. They also get the reference tool-pairing
normalization: each `function_call`/`custom_tool_call`
group is immediately followed by its outputs (intervening
items deferred until the group closes) and unanswered
calls
receive a placeholder output, so strict upstreams do not
reject interleaved histories with `Missing
function_call_output`. Responses replies (JSON and SSE)
get the reference custom-tool input normalization: a
`custom_tool_call` input wrapped as a single-field
`{"input": "..."}` object is unwrapped back to the raw
string (also on `response.custom_tool_call_input.done`
events); multi-field or free-form inputs pass through
unchanged. The same replies get the reference namespace
restore: `function_call`/`custom_tool_call` names are
mapped back through the forwarded request's tool
compatibility (including the `sa_vm_run` / `mcp__sa_vm__`
name fixups) and regain their `namespace`; error replies
and non-Responses traffic pass through untouched.
One canonical cross-protocol slice is translated: an
Anthropic Messages request (`/messages`, not
`count_tokens`) whose target/effective protocol is OpenAI
Chat (`openai`) — via a fixed group, an advanced mapping,
or `model_auto` — is converted to a Chat Completions
request on the group base (system prompt with its trailing
`cache_control` block, text/thinking/image content,
`tool_use`/`tool_result` history with synthetic results
for unanswered calls and tool-result images reposted as a
follow-up user `image_url` message, tools deduped by name,
`tool_choice`, `max_tokens`/`temperature`/`top_p`, and
`reasoning_effort` from `output_config.effort`, adaptive
thinking, or the thinking token budget, sanitized to the
levels Chat upstreams accept; streaming adds
`stream_options.include_usage`), unless an
`endpointPathOverride` is set or the route is an image
route. The catalog check for such a request requires the
target protocol in `supported_endpoint_types` instead of
the inbound one. Chat replies are converted back to an
Anthropic message (thinking with signature `relay`, text,
`tool_use`, stop reason, usage including cache
read/creation tokens) and Chat SSE to Anthropic SSE
(`message_start`, thinking/text blocks, tool blocks
emitted at the end with accumulated `input_json_delta`,
`message_delta` with usage, `message_stop`; an upstream
error chunk becomes an `error` event, and a stream ending
with incomplete tool arguments surfaces the
incomplete-arguments error instead of closing cleanly).
Upstream HTTP error replies pass through with status and
body unchanged, and usage is accounted from the raw Chat
body. Same-protocol traffic is byte-identical. The other
canonical directions are not translated yet: Anthropic to
Responses/Gemini, Chat or Responses inbound to Anthropic
or each other, and Gemini inbound/outbound (beyond the
image translation above) keep the existing passthrough or
cross-protocol refusal; the reference
keep-Claude-models-on-native-Messages exception is also
not ported. A top-level string `prompt_cache_key` is
forwarded verbatim between the Chat and Responses wires
(and out of a tolerated Anthropic inbound wire); it is
never injected into Anthropic or Gemini bodies.
Check-in toggles are stored/round-tripped only, matching
the reference (it records them without executing). Command-blacklist
enforcement at tool-execution time is not possible from a
no-hooks plugin; the policy itself is fully implemented
and checkable via `/cxu-replay`. Usage cost uses the
new-api 500k-token dollar unit with group/tier ratios
(there is no per-model ratio in the store). Everything
else above takes effect through the local gateway. Catalog import merges like the
reference UI: keys/quota/priority/weight/keyMode/mappings
survive a re-import, catalog-managed model lists refresh.
