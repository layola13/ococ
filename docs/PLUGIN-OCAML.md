# OCaml plugins (0.1.13: no Bun/Node)

Direction (user, 2026-12-17): 0.1.13 removes Bun completely;
the system must not need Bun or Node installed. Plugins are
therefore **compiled OCaml executables** speaking the same
NDJSON RPC of the original plugin API, so the original plugin
API surface (hooks, tools, commands, transforms, rpc,
artifact/vcs/worktree callbacks) is preserved. Tool calls are
written in OCaml.

## Layout

A plugin directory ships executables:

```
my-plugin/
  server    # server part (hooks/tools/commands/...)
  tui       # TUI part (commands/slots/toasts), optional
  VERSION   # package version, one line (release tarballs)
  manifest.json  # {name, version, platform, server, tui}
```

`index`/`plugin` executables are accepted as the server
entry. A standalone executable file in a `plugin/` or
`plugins/` discovery directory is a server plugin. Discovery
order, configured entries, remove operations and load-failure
isolation are unchanged from the original semantics.

Release tarballs (`plugins/<name>/package.sh <version>`) write
`VERSION` and `manifest.json` into the package root from the
version argument, so the installed directory still knows its
version after extraction (previously it existed only in the
tarball filename). The host reads it with
`Plugin_ocaml.read_version`; packages without a `VERSION` file
report no version instead of failing.

## Writing one

Use `lib/plugin_sdk.ml` (+ `lib/json.ml`, both standalone):

```ocaml
open Plugin_sdk

let () =
  serve_server
    { (default_server ~id:"my.plugin") with
      hooks =
        [ { domain = "session"; name = "prompt"; provider_id = None;
            run =
              (fun event ->
                match Json.find "text" event with
                | Some (Json.String text) ->
                    Ok (Json.Object [ ("text", Json.String (text ^ " [plugin]")) ])
                | _ -> Ok event) } ];
      tools =
        [ { name = "echo"; description = "Echo input";
            input = Some (Json.Object [ ("type", Json.String "object") ]);
            codemode = None; permission = None;
            run =
              (fun ~input ~context:_ ->
                Ok (Json.Object [ ("output", input) ])) } ] }
```

```bash
ocamlopt -thread -o server unix.cmxa threads.cmxa json.ml plugin_sdk.ml main.ml
chmod +x server
```

TUI plugins use `serve_tui` the same way and ship as `tui`.
See `examples/ocaml-plugin/`.

`default_server` fields beyond hooks/tools: `commands`,
`rpcs` (typed failures via `rpc_error`, events via
`emit_rpc_event`), `transforms` (a thunk evaluated after
`on_load`, so it can depend on the seeded registry state in
the load params; the snapshot is the full seeded state with
edits applied — `snapshot_of_seed state` gives the canonical
shape agent `{agents:[...],default}`, command
`[{name,description}]`, provider
`[{provider,models:[...]}]`, model
`{models:{providerID:[...]},defaultModel}`),
Tool records carry `codemode` / `permission` options (the
original `Tool.Options`): `codemode = Some false` registers a
direct model tool, `None`/`Some true` joins the Code Mode
catalog; `permission` names the whole-tool permission action
(default: the tool name). A plugin tool whose name matches a
built-in replaces that registration. Tool `execute.before`
hooks wrap every direct call (main and subagent turns) and may
mutate input, rename the call, or reject it; `execute.after`
observes `status`/`result`/`error` and may rewrite the result.
`artifact_providers` / `vcs_providers` / `worktree_providers`
(with `*_default`), `on_load` (setup;
may `call_host` reverse RPCs such as `storage.get/set`,
`session.list`, `artifact.reload`), `on_rpc`, `on_event`,
`on_dispose`. Artifact file bytes travel base64; the SDK
provides `base64_encode`/`base64_decode`.

## Protocol

Server: newline-delimited JSON on stdin/stdout. Requests
`{id, method, params}`, replies `{id, result|error}`.
Methods: `load` (reply registers id/hooks/tools/commands/
rpcs/transforms and optional artifact/vcs/worktree provider
metadata), `hook`, `tool`, `command_execute`,
`artifact_call`, `vcs_call`, `worktree_call`, `rpc_call`,
`emit_event`, `dispose`, `ping`. When a request times out
the host settles it as terminated and sends a
`{method:"cancel", params:{requestID, method}}`
notification (no reply); long-running handlers poll
`Plugin_sdk.cancelled ()` and stop cooperatively --
including aborting any downstream host session -- instead
of running to completion behind the terminated UI. The
plugin may issue
reverse requests `{reverse_id, method, params}` (storage,
domain lists, reloads) via `Plugin_sdk.call_host`. One reverse
method is `event.publish`: params are a `tui.*` bus event
`{type, data, location:{directory}}` (`tui.prompt.append`,
`tui.command.execute`, `tui.toast.show`, `tui.session.select`;
`Plugin_sdk.publish_tui_event` builds it), delivered to the
TUI and to serve SSE subscribers; events for another location
are dropped by the TUI, as in the original.
Only tool `execute.before` hook errors reject the call;
other hook failures are swallowed, as in the original.

## Generic host hooks

Server plugins may also call these reverse RPCs (SDK wrappers
in parentheses; design in `docs/SWARM-HOOKS.md`). Invalid
params and unknown methods are explicit errors.

- `board.post {channel, kind, text, meta?}` → `{seq}`
  (`board_post`): appends to the host's in-memory board log
  for the channel; `seq` is monotonic per channel.
- `board.subscribe {channel}` → `{}` (`board_subscribe`):
  the calling plugin then receives each post on that channel
  through `on_event` as `{type:"board.message", channel,
  kind, text, seq, atEpochMs, meta?}`. Delivery is ordered
  through a bounded queue (a hung subscriber drops oldest
  under flood); dedupe by `seq` and treat gaps as a signal
  to re-read state. Posting to a
  channel you subscribe to is safe (delivery is queued, never
  synchronous into the posting plugin).
- `wakeup.schedule {id, atEpochMs, event}` → `{}`
  (`wakeup_schedule`): host timer; at the time (past = as
  soon as possible, at most 366 days ahead) the scheduling
  plugin receives `{type:"wakeup", id, event, atEpochMs}`
  through `on_event` and a `tui.toast.show` toast is
  published (message from `event.message`/`event.text`, else
  `Wakeup: <id>`). Scheduling an existing `id` replaces it;
  `wakeup.cancel {id}` (`wakeup_cancel`) removes it
  (idempotent). A wakeup is a hint to re-read state, not the
  state itself.
- `quota.query {providerID?}` → `[{providerID, used, limit,
  resetsAt, source}]` (`quota_query`): best-effort aggregates
  only, no keys. With no host data source registered the
  answer is one entry with `source:"unknown"` and null
  numbers — never invented usage.
- `session.spawn {directory, prompt, agent?, model?, title?,
  background?}` → `{sessionID}`, `session.status {sessionID}`
  → `{state: running|idle|done|error, updated}`,
  `session.abort {sessionID}` → `{}`, `session.list
  {directory?}` → `[{sessionID, title, state}]`
  (`session_spawn` / `session_status` / `session_abort` /
  `session_list`): served by a session handler the cli layer
  registers (`Plugin_wiring.set_session_handler`); until then
  they error explicitly rather than fake success.
  `directory` must be an absolute path; the handler enforces
  workspace/worktree containment and that a spawned session
  inherits (never exceeds) the caller's permission mode.
  These hooks never rewrite the system prompt or tool
  descriptions (the prompt-rewrite hook still errors).

TUI: the plugin emits `{type:"ready", id, commands,
bindings, modes, toasts, slots, slotTexts, pages}`, then
answers `dispatch` / `slot_render` / `cleanup` lines
(dialog/panel lines are also part of the protocol; the SDK
covers the common surface).

Each OCaml plugin is its own process (RSS-bounded, crash
isolation); stderr is drained to a tail buffer, never mixed
into the protocol stream.

## JS/TS plugins

JS/TS entries (`.js/.mjs/.cjs/.ts/...`, package.json JS
entrypoints) fail with an explicit migration error naming
the entry and the OCaml layout above — never silently
skipped, and Bun/Node is never spawned. There is no legacy
JS runtime and no escape hatch; `.ml` sources fail with a
compile-first error.

## session/context hook and plugin themes

The `session`/`context` hook is wired at system-prompt assembly:
the event is `{sessionID, agent, system: [parts], tools:
[{name, description}]}` with base tool descriptions. Returning
edited `system` replaces the assembled parts; edited tool
descriptions become request overrides (an unchanged reply clears
earlier overrides). See `plugins/codex-skin/` for a complete
independent plugin using it.

A TUI plugin command may also return a theme request in
`dispatch_result`: `{"theme": {"name": ..., "document": <v1
theme JSON>}}` registers and applies the theme;
`{"theme": {"restore": true}}` returns to the theme active
before the plugin applied one. In the OCaml SDK this is the
`run_theme` field of `tui_command` (see `default_tui_command`).

## Context-menu entries and layout requests

A TUI plugin command may declare `context_menu` (OCaml SDK
field; `contextMenu` in the ready line): the host appends it
to the session tab right-click menu (right-click anywhere on
the session surface opens the same menu while plugin entries
exist and no text is selected) and dispatches the command
with the tab session id as input.

A command may also return a layout request in
`dispatch_result`: `{"layout": {"split":
"left|right|up|down"}}` opens a second session pane (the
current session becomes the other pane, a fresh session
takes the live pane), `{"split": "focus"}` swaps pane focus
through ordinary session activation, `{"split": "close"}`
closes the pane, and `{"split": "toggle"}` opens (right) or
closes depending on current state. The other pane is live,
not a snapshot: the host refreshes its transcript tail and
running status on stream events and on the tick (80ms while
that session works, showing a Working spinner with elapsed
time, tool activity, queued prompts, and waiting-for-answer
states; turns driven by another terminal appear via store
reload). Focus swaps, tab switches onto the other session,
and failed activations never lose a busy session's in-flight
output, draft, or pane. Plugin slash names should
be namespaced (e.g. `/splitview`, `/opencode` to return to
the original layout) so they never clash with built-ins. In the OCaml SDK this is the `run_layout`
field of `tui_command`. See `plugins/cxu/` for a
complete independent plugin using both.
A TUI plugin command may also return a permission-mode request
in `dispatch_result`: `{"permission": "prompt" | "autoaccept"}`.
Those are the only two modes: `prompt` asks per action;
`autoaccept` is full access -- non-required asks are
auto-approved once, while explicit denies and required
requests still prompt. The host applies it to the live
session immediately (the composer metadata shows `auto` in
autoaccept). In the OCaml SDK this is the `run_permission`
field of `tui_command`. See `plugins/cxu/`.

A TUI plugin command may also set a per-session compaction
model override in `dispatch_result`:
`{"compactionModel": "providerID/modelID"}` or
`{"compactionModel": "off"}`. The host keeps it in memory
keyed by the dispatching session id -- never persisted, a
new session starts off -- and compaction (auto/manual/
overflow) then summarizes with that model instead of the
compaction-agent/session model, native compaction included;
the chat model is untouched. An override whose provider no
longer resolves in catalog/config refuses compaction
visibly instead of silently falling back. In the OCaml SDK
this is the `run_compaction_model` field of `tui_command`.
Two reverse RPCs support validating a user-typed model
before enabling such an override: `provider.exists`
`{providerID}` -> `{exists, source}` (catalog/config; the
model name is never whitelist-checked) and `model.probe`
`{providerID, modelID, sessionID?}` -> `{ok, latencyMs,
error?, errorType?, status?}`, one minimal real call
through host routing (credentials and relay gateways are
host-side) with the upstream error verbatim. SDK:
`provider_exists`, `model_probe`. A third reverse RPC,
`model.list` `{}` -> `{models: [{providerID, providerName,
modelID, name, source}]}`, returns the host's available
enabled models (same caliber as `/model`) for plugin model
pickers; SDK `model_list`. Pickers list these first
(grouped by provider, filterable) and keep a custom
provider/model entry beside them. See `/cxu-save` in
`plugins/cxu/`.

The same dispatch may set a per-session dialogue call limit
`{"callLimit": "<n>"}` / `{"callLimit": "off"}` (SDK
`run_call_limit`) and its rotate switch
`{"rotateUpstream": "on"|"off"}` (SDK `run_rotate_upstream`).
The host counts calls per session per model (one per chat
step plus summary calls, memory only); at limit-2 on a turn
boundary it compacts in place with the compaction-model
override (else the current chat model, never the compaction
agent/native) and continues the same UI session with the
count reset. Rotate off (default) keeps the same upstream
session id; rotate on mints a fresh upstream session id for
subsequent requests (identity headers, affinity,
prompt_cache_key) while the UI session/conversation is
unchanged. A failed summary is shown in the transcript,
blocks re-triggering until a setting changes, and never
drops history. Reverse RPC `save.status` `{sessionID}` ->
`{count, limit, rotate, saveModel, model}` (SDK
`save_status`) exposes the host truth for indicators/panels.

A TUI plugin command may also set priten auto-follow-up
（自动追问） for the dispatching session in `dispatch_result`:
`{"pritenAuto": "{\"action\":\"on\",\"provider\":..,\"model\":..,
\"interval\":n,\"maxConsecutive\":n}"}` (a JSON string; also
`{"action":"off"}` and `{"action":"config",...}`). Host
memory only, default off, never persisted, a new session
starts off. The host counts completed assistant rounds
(compaction/error rounds never count); every `interval`
rounds (default 5) the chosen custom model generates one
follow-up question from a capped recent-context excerpt and
it is sent as a labelled user message the main model
answers. Manual input/interrupt pauses the round,
generation failure and duplicate questions send nothing,
and consecutive auto follow-ups are capped. Reverse RPC
`priten.status` `{sessionID}` -> `{enabled, model,
interval, count, maxConsecutive, consecutive, note}` (SDK
`priten_status`, `run_priten_auto`). See
`plugins/priten-rule/`.

Generic upstream session id override hook: reverse RPC
`session.upstream_id` `{sessionID, action, upstreamID?}`
with `action` = `set` | `clear` | `rotate` ->
`{upstreamID: string|null}` (SDK
`set_upstream_session_id`, `clear_upstream_session_id`,
`rotate_upstream_session_id`). It replaces the session id
sent upstream -- identity headers (`x-opencode-session-id`
and friends), session affinity and `prompt_cache_key` --
while the UI session and conversation stay unchanged;
`rotate` mints a fresh id with the real session-id shape.
The registry is host memory only, never persisted, and an
override is cleared when its session is closed/deleted.
Providers that cap cumulative calls per model per session
tally against this id, so rotating after a compaction
starts a fresh provider tally without a new UI session;
the cxu save call limit rotates through this same registry
when its rotate switch is on, and clears through it when
the switch is turned off. (This is distinct from
`openSession`, which switches the UI to another session,
and from `session.spawn`, which creates a child session.)

A TUI plugin command may also request a frontend mode switch in
`dispatch_result`: `{"mode": "mini" | "muse" | "opencode"}`.
The host exits the current frontend and re-enters the requested
one on the same session (one global conversation, context
preserved); `/opencode` in the waterfall frontend switches
back. In the OCaml SDK this is the `run_mode` field of
`tui_command`. See `plugins/muse-mode/` and `plugins/ocmini/`.

A mode request may carry the plugin's own frontend renderer:
`{"mode": "<name>", "layout": {"frontendRenderer": "<path>"}}`
(SDK: `run_layout = fun _ -> Some (frontend_layout_json ())`,
which points at the `frontend` executable beside the plugin's
`tui` part). The host spawns that renderer process and speaks
NDJSON: renderer sends `{"type":"hello","name":...,
"exitSlashes":[...],"keys":[...]}` once; the host then sends
`{"type":"frame",...}` state snapshots (settled entries
incrementally, live entries, composer/model/running state) and
`{"type":"key","key":...}` for renderer-claimed keys, and
paints exactly the `settled`/`live`/`footer` lines and cursor
the renderer returns. Layout, transcript cells, composer,
footer/status, working animation and keymap state are the
plugin's own TUI; the host owns the session engine, input
editing and the tty. SDK: `serve_frontend` in `plugin_sdk.ml`
(plus `fe_*` text helpers). Frame snapshots also carry generic
extras any frontend may render: `question` (pending question/form:
title, fields with options/checked/answer, tab, selected, editing,
text, error, review, single), `approval` (pending permission:
action, resources, message, stage, options, selected, alwaysLines,
rejectMessage), `goal` (objective, status, reason, rounds,
maxRounds), `agents` (id, name, description, mode, current) and
`blocker` (`prompt|permission|form`); absent state is null/[]. A
renderer that draws the question/permission blocker footer itself
declares `"blockers": true` in its hello (SDK: `serve_frontend_blockers`);
otherwise the host keeps its own blocker footer. SDK parsers:
`fe_question`/`fe_approval`/`fe_goal`/`fe_agents`;
`fe_explain_error` renders any error in plain language (what/why/
what to do, raw kept, never a bare code) for simplified frontends. See `plugins/codex-skin/`
(`/codex-skin` enters the Codex CLI layout rendered by its
`frontend` process, `/opencode` returns),
`plugins/muse-mode/` and `plugins/ocmini/`. Switching between
plugin frontends from inside one discovers the installed
renderer by hello name. Unloaded transcript history: replay loads
only the newest replay-limit messages; frame snapshots carry
`hasOlderHistory`, and a renderer may ask for the next older chunk
with the generic `load-older-history` action (key result, or
`Plugin_sdk.fe_frame_action` set during render) -- the following
snapshot then carries `olderEntries` (the 50 messages immediately
before the loaded window, chronological) to prepend. While a
renderer modal is up the host also forwards `shift+up/down/left/
right` and SGR mouse as `mouse:<button>:<x>:<y>:press|release`.
Split view additionally supports
`{"split": "resize-grow"|"resize-shrink"|"scroll-up"|
"scroll-down"|"scroll-bottom"}`, F6 focus swap, alt+arrows
resize and alt+PgUp/PgDn other-pane scroll. The cxu
(codex-react-ui) pane flow is generic too:
`{"split": "pick-left"|"pick-right"|"pick-up"|"pick-down",
"session": "<base session id>"}` opens the host's Search
conversations picker (full history catalog, sessions already
in a pane excluded, running first then most recent, 40 rows)
and opens the chosen session in a new pane on that side of
the base session, focused; `{"split": "maximize"|"restore"}`
gives the live pane the whole frame and back (F8 toggles),
`{"split": "reverse"}` swaps the panes' sides,
`{"split": "close-live"}` closes the focused pane (the other
session takes the frame), `{"split":
"separate"|"close-other"}` closes the other pane,
`{"split": "close-left"|"close-right"}` closes that side of a
columns split (the remaining side takes the frame and focus;
no-op on a rows layout, as cxu disables it there), and
`{"split": "preset-columns"|"preset-rows"}` applies the cxu
two-pane preset (live session first, peer running-first then
most recent, equal sizes, maximized cleared).

Frontend protocol v2 (plugin independence): the hello line may
declare `sessionId`, `globalSession` and `title`; the host then
resumes/creates that session for the frontend (a global session
is always resumed, preserving one global conversation). Beyond
frames/keys the host sends generic capability requests and the
plugin decides: `{"type":"context"}` -> tool definitions +
optional instruction layer injected into the turn;
`{"type":"command","text":...,"state":{...}}` -> an action
(`prompt`, `exit`, `mode`, `notice`, or `host` with a generic
core `op` such as switch_model/compact/goal_submit that the
host executes); `{"type":"tool","name":...,"input":...}` ->
`result`/`error`, or a host `op` whose receipt becomes the tool
result; `{"type":"header"}` -> initial system entry text;
`{"type":"cleanup"}` before close. Slash parsing, dialogue
settings tools, fuzzy matching, notices and error wording are
therefore plugin logic; the host keeps only generic hooks.
A pane layout request may also carry its renderer:
`{"split": "right", "frontendRenderer": "<path>"}`; that
process answers `{"type":"layout",...}` frame requests
(size/direction/ratio/scroll, live-pane lines, other session's
raw tail/title/status) with full-frame `lines` plus pane
geometry -- split rendering is the plugin's, the host is a
generic frame client. SDK: `serve_frontend` capability hooks
and `serve_layout` in `plugin_sdk.ml`. See
`plugins/ocmini/waterfall_actions.ml` and
`plugins/cxu/frontend.ml`.

## Info-bar indicator meanings (/icon-mean)

A TUI plugin that puts an icon on the composer info bar
(`prompt.footer.indicator` slot) must inherit the indicator
interface: call `Plugin_sdk.set_indicator_meta_provider` with
entries `{icon; name; meaning; command; state}` (state is live,
e.g. `"on"`/`"off"`). The SDK publishes them on the
`prompt.footer.indicator.meta` slot with the same poll as the
footer claim; the host `/icon-mean` panel aggregates core +
plugin entries. Footer icons with no declared entry are marked
`(undeclared)` in the legend.
