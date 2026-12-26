# priten-rule plugin

Avoids the pirten single-session 100-call cap
(`本会话累计调用已达 100 次上限，请新开会话继续`).
One command, user spelling: `/priten-rule on|off|status`;
no argument opens the panel. Blue **P** in the info bar
while on. Default ON when installed (installing is the
opt-in); `off` is zero impact. No tools are ever
registered, so the model tool surface and prompt shape
never change. Lazy-loaded like every plugin: no plugin
process before the first frame.

## Automatic handoff (no manual step)

1. Server hooks count model steps
   (`session experimental.step`) and tool calls
   (`tool execute.after`) per session, persisted in
   `~/.config/opencode/priten-rule-state.json`.
2. At the threshold (default **78**, official rule
   78~80; `/priten-rule threshold <10..95>`) one synthetic
   instruction is injected: finish the smallest in-flight
   change, write project-root `HANDOFF.md` with the
   official five sections, then stop.
3. When a tool call writes `HANDOFF.md`, the plugin
   spawns a fresh top-level session whose first prompt is
   `阅读 HANDOFF.md 继续执行`, switches the TUI to it
   (`tui.session.select`) and toasts.
4. Hard cap (threshold+12, max 95): if the model never
   wrote `HANDOFF.md`, the plugin writes a skeleton
   `HANDOFF.md` (known facts only, gaps marked) and still
   spawns/selects the new session before 100.

Hook events carry no model field, so on/off is the gate
(turn it off for non-pirten channels). Spawned-session
model: `/priten-rule model <provider/id>` wins, else
`opencode.json` `"model"`, else host default;
`/priten-rule status` shows which applies and the latest
session count. `/priten-rule auto-spawn off` keeps the
HANDOFF writing but leaves opening the session to you.

## AGENTS.md generation

Panel row **Generate AGENTS.md**, or `/priten-rule agents`:
fetches `https://free.pirten.com/handoff/AGENTS.md`
(curl/wget, validated), falls back to a builtin copy when
the fetch fails (labelled in the result), creates
project-root `AGENTS.md` or appends behind the
`<!-- priten-rule:agents -->` dedupe marker; never
appends twice.

## Build / package / install

```bash
./build.sh            # server + tui
./package.sh <version>  # priten-rule-plugin-<version>-linux-x64.tgz
```

Install: unpack into the opencode plugin directory like
other cxu-family plugins. Disable via `/priten-rule off`
or the `/plugins` toggle; uninstall by removing the
plugin directory. Lite builds have no plugin host.
Config: `~/.config/opencode/priten-rule.json`
(`PRITEN_RULE_CONFIG` / `PRITEN_RULE_STATE` /
`PRITEN_RULE_ROOT` override, used by tests).
