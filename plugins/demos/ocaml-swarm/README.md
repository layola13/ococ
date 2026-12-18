# ocaml-swarm (ococ OCaml plugin demo)

An OCaml swarm plugin for ococ, inspired by:

- **Antigravity Swarm** (`/swarm`): coordinator + named workers + shared board + mentions + status states
- **ZaxbyHub/opencode-swarm**: role pipeline and evidence/gating mindset (adapted to ococ plugin runtime)

This is a **real ococ plugin implementation** (OCaml TUI + OCaml server plugin), but the orchestration itself is a **local state/demo coordinator** (it does not spawn real model subagent sessions).

## What it includes

### 1) TUI plugin (`tui.ml`)
- Slash command: `/swarm ...`
- Live slot panel in `session.composer.top` (task, phase, member states, recent board)
- Shared state reload on slot render (sees server/tool updates)

Commands:
- `/swarm <task>` start swarm
- `/swarm status` / `/swarm members` / `/swarm board` / `/swarm evidence`
- `/swarm say @name <msg>` post board message (mentions wake waiting members)
- `/swarm next` advance one step
- `/swarm auto on|off`
- `/swarm kill @name` / `/swarm reset`

### 2) Server plugin (`server.ml`)
Exposes tools (for agent/tool use) and hooks:
- Tools: `swarm_start`, `swarm_status`, `swarm_board`, `swarm_evidence`, `swarm_next`, `swarm_post`, `swarm_kill`, `swarm_reset`
- Hooks:
  - `session.prompt` (auto-advance when `auto` is on)
  - `tool.execute.after` (auto-advance when `auto` is on)

Both TUI and server share state in:
- `~/.config/opencode/plugin/ocaml-swarm/state.json`

## Install (local)

```bash
mkdir -p ~/.config/opencode/plugin/ocaml-swarm
cp plugins/demos/ocaml-swarm/tui.ml /tmp/ocaml_swarm_tui.ml
cp plugins/demos/ocaml-swarm/server.ml /tmp/ocaml_swarm_server.ml
cp lib/json.ml /tmp/json.ml
cp lib/plugin_sdk.ml /tmp/plugin_sdk.ml
cd /tmp
ocamlopt -I +str -thread -c json.ml
ocamlopt -I +str -thread -c plugin_sdk.ml
ocamlopt -I +str -thread -c ocaml_swarm_tui.ml
ocamlopt -I +str -thread -c ocaml_swarm_server.ml
ocamlopt -I +str -thread str.cmxa unix.cmxa threads/threads.cmxa json.cmx ocaml_swarm_tui.cmx -o ~/.config/opencode/plugin/ocaml-swarm/tui
ocamlopt -I +str -thread str.cmxa unix.cmxa threads/threads.cmxa json.cmx plugin_sdk.cmx ocaml_swarm_server.cmx -o ~/.config/opencode/plugin/ocaml-swarm/server
chmod +x ~/.config/opencode/plugin/ocaml-swarm/tui ~/.config/opencode/plugin/ocaml-swarm/server
```

Restart ococ after installing.

## Notes / limits

- Demo coordinator only: no real worker sessions/worktrees/model fan-out.
- Uses shared JSON file state (simple, local, no DB migration).
- Designed to show ococ-native swarm UX primitives: roles, board, mentions, status, evidence, auto hooks.
