# priten-rule plugin — auto-follow-up （自动追问）

Every N completed assistant rounds (default **5**), a custom
model you pick generates **one follow-up question** from the
recent context. The question is sent as a user message labelled
`[priten 自动追问] …` (visible in the transcript) and the
**main model answers it normally**.

## Cost shape — read before enabling

- **Generation**: one side call to the custom (cheap) model,
  carrying only a capped recent-context excerpt, no tools.
- **Answer**: a normal main-model turn, billed like any other
  round.
- Smaller interval / larger consecutive cap = more extra cost.
  The panel states this on the status row and the About page.

## Use

`/priten-rule` (alias `/priten-auto`) opens the panel in the
TUI:

- **Status** — on/off, generation model, count/interval,
  consecutive count, last guardrail note.
- **✎ Custom provider/model…** — hand-typed `provider/model`,
  model name unrestricted (no whitelist). The provider must
  resolve in `opencode.json` or the host catalog/config (cxu
  relay groups sync into `opencode.json`). Then **Test only**
  or **▶ Test & enable**: enabling is probe-gated with a
  minimal real call, like `/cxu-save`; a failed probe refuses
  to enable and shows the upstream error verbatim.
- **Choose from config models…** — models declared in
  `opencode.json`.
- **Test current model** — re-probe the enabled model.
- **Interval: N rounds…** — one auto follow-up every N
  completed assistant rounds, default 5, range 1–100. The
  number prompt starts empty (current value shown); type the
  new number, empty keeps the current value.
- **Max consecutive: N…** — most auto follow-ups in a row
  without a manual round, default 3, range 1–20; a manual
  round resets the streak.
- **Turn off**, **About auto follow-up （成本/护栏）**.

Slash forms: `/priten-rule on provider/model`, `off`,
`status`, `interval <n>`, `max <n>`, `test provider/model`.

While on, a blue **P** with count/interval (e.g. `P 3/5`)
shows in the composer info bar; `/icon-mean` explains it.

## Semantics and guardrails

- **Default off, per session, manually enabled, never
  persisted.** Closing/deleting the session clears it, a
  restart clears it, a new session starts off. Counting is
  in host memory only.
- Counting is completed assistant rounds in this session
  since enabling / the last trigger. The auto answer itself
  counts toward the next interval. Changing the interval
  keeps the current count (clamped to the new interval);
  re-enabling (Test & enable) resets the count to zero.
- **Manual input pending** (steer/queue) or a **user
  interrupt** at the due round pauses that cycle — no auto
  question, and the count resets, so the next trigger is a
  full interval later (it does not fire on the next round).
- **Generation failure** (upstream error, timeout, empty
  reply) sends nothing; the error is kept in the status note.
- **Duplicate question** (normalized against questions already
  sent this session) sends nothing.
- **Consecutive cap** stops interval-1-style loops; a manual
  round resets the streak.
- **Compaction and error/interrupted rounds never count.**
- Every guardrail resets the cycle count, so the next trigger
  is a full interval away (no retry burn every round).

## Old feature set stays deleted

No 100-call counting, no stopping, no `HANDOFF.md`
auto-handoff, no `AGENTS.md` generation, and no
`threshold` / `model` / `auto-spawn` / `agents` subcommands
(they answer with an explicit "deleted" error). The plugin
registers no hooks and no tools, so the model tool surface
and prompt shape never change. Lazy-loaded like every
plugin: no plugin process before the first frame.

Old state files from previous versions
(`~/.config/opencode/priten-rule.json` and
`~/.config/opencode/priten-rule-state.json`, plus any
`HANDOFF.md` / appended `AGENTS.md` block in a project) are
**not** deleted automatically — user files are never removed
by the plugin. Delete them by hand if you no longer want
them; nothing reads them anymore.

## Build / package / install

```bash
./build.sh              # server + tui
./package.sh <version>  # priten-rule-plugin-<version>-linux-x64.tgz
```

Install: unpack into the opencode plugin directory like other
cxu-family plugins. Disable via the `/plugins` toggle;
uninstall by removing the plugin directory. Lite builds have
no plugin host.
