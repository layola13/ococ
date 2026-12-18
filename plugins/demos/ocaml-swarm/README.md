# ocaml-swarm (ococ TUI plugin demo)

A small OCaml TUI plugin inspired by:

- Antigravity Swarm (`/swarm`): coordinator + named workers + shared board + mentions + member states
- ZaxbyHub/opencode-swarm: role-based swarm orchestration concepts (adapted as a local demo)

This is a **local board/state demo** for ococ's OCaml plugin runtime (no JS/Bun). It does **not** spawn real worker agent sessions; it models swarm coordination state so the UI/command flow can be tested.

## What it does

- `/swarm <task>`: create a new swarm (coordinator + `@coder` + `@verifier` + `@monitor`), post an initial brief to the board
- `/swarm status`: show member states
- `/swarm board`: toggle board visibility in the TUI slot
- `/swarm say @name <message>`: post a board message (mentions wake waiting members)
- `/swarm next`: simulate one coordination step (demo progress)
- `/swarm kill @name`: mark a worker killed
- `/swarm reset`: clear swarm state

State is stored at `~/.config/opencode/plugin/ocaml-swarm/state.json`.

## Install (local)

```bash
mkdir -p ~/.config/opencode/plugin/ocaml-swarm
cp plugins/demos/ocaml-swarm/tui.ml /tmp/ocaml_swarm_tui.ml
cp lib/json.ml /tmp/json.ml
cd /tmp
ocamlopt -I +str -thread -c json.ml
ocamlopt -I +str -thread -c ocaml_swarm_tui.ml
ocamlopt -I +str -thread str.cmxa unix.cmxa threads/threads.cmxa json.cmx ocaml_swarm_tui.cmx -o ~/.config/opencode/plugin/ocaml-swarm/tui
chmod +x ~/.config/opencode/plugin/ocaml-swarm/tui
```

Restart ococ TUI after installing.

## Notes / limitations

- Demo-only local state machine (no real model worker execution, no real git worktrees).
- Uses ococ TUI slot text composition (`prepend:session.composer.top`) for compact status/board.
- Inspired by Antigravity swarm board semantics (`Active/Waiting/Killed`, mentions), simplified for ococ plugin API.
