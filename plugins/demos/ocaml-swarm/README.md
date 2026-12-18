# ocaml-swarm (ococ OCaml plugin)

OCaml swarm plugin for ococ (TUI + server), inspired by Antigravity `/swarm` and ZaxbyHub/opencode-swarm concepts, implemented natively for ococ's OCaml plugin protocol.

## What is "usable" here

This plugin provides a **real, working local swarm coordinator** inside ococ:
- persistent swarm state (`SWARM_STATE_PATH` override supported; default `~/.config/opencode/plugin/ocaml-swarm/state.json`)
- task queue with owners/status (`todo/doing/done`)
- named members/roles (`coordinator/explorer/coder/reviewer/verifier/monitor`)
- shared board + `@mention` wake-up (`waiting -> active`)
- evidence log
- deterministic `next` step (assign next todo, then complete current doing task)
- auto-advance hooks (`session.prompt`, `tool.execute.after`)
- server tools callable by the model
- TUI slash command + live slot panel

It does **not** (yet) spawn real parallel ococ subagent sessions/worktrees by itself. That requires deeper ococ-kernel orchestration wiring; this plugin is the working OCaml swarm control plane/UI/tools/state layer.

## Files

- `common.ml` - shared swarm state machine/core
- `server.ml` - server plugin (tools + hooks)
- `tui.ml` - TUI plugin (`/swarm` command + slot rendering)

## TUI commands

- `/swarm <task>` start/reset swarm
- `/swarm status` / `/swarm members` / `/swarm tasks` / `/swarm board` / `/swarm evidence`
- `/swarm say @name <msg>` post board message (mentions wake waiting members)
- `/swarm next` advance one step
- `/swarm add <owner|-> <title>` add task
- `/swarm assign <id> <owner>` assign task
- `/swarm done <id> [note]` mark task done
- `/swarm kill @name` / `/swarm reset`
- `/swarm auto on|off`

## Server tools

`swarm_start`, `swarm_status`, `swarm_board`, `swarm_members`, `swarm_tasks`, `swarm_evidence`, `swarm_next`, `swarm_post`, `swarm_add_task`, `swarm_assign`, `swarm_done`, `swarm_kill`, `swarm_auto`, `swarm_reset`.

## Completeness

Not feature-complete vs the reference projects. See `COMPARISON.md` for the measured gap
(reference: 1130 non-test TS files, 174 registered swarm subcommands, 21 agent roles;
this plugin: 454 lines of OCaml, 14 tools, 1 TUI command, 2 hooks).

## Install (local)

```bash
mkdir -p ~/.config/opencode/plugin/ocaml-swarm
cp plugins/demos/ocaml-swarm/common.ml /tmp/swarm_common.ml
cp plugins/demos/ocaml-swarm/server.ml /tmp/ocaml_swarm_server.ml
cp plugins/demos/ocaml-swarm/tui.ml /tmp/ocaml_swarm_tui.ml
cp lib/json.ml /tmp/json.ml
cp lib/plugin_sdk.ml /tmp/plugin_sdk.ml
cd /tmp
ocamlopt -I +str -thread -c json.ml
ocamlopt -I +str -thread -c plugin_sdk.ml
ocamlopt -I +str -thread -c swarm_common.ml
ocamlopt -I +str -thread -c ocaml_swarm_server.ml
ocamlopt -I +str -thread -c ocaml_swarm_tui.ml
ocamlopt -I +str -thread str.cmxa unix.cmxa threads/threads.cmxa json.cmx plugin_sdk.cmx swarm_common.cmx ocaml_swarm_server.cmx -o ~/.config/opencode/plugin/ocaml-swarm/server
ocamlopt -I +str -thread str.cmxa unix.cmxa threads/threads.cmxa json.cmx swarm_common.cmx ocaml_swarm_tui.cmx -o ~/.config/opencode/plugin/ocaml-swarm/tui
chmod +x ~/.config/opencode/plugin/ocaml-swarm/server ~/.config/opencode/plugin/ocaml-swarm/tui
```

Restart ococ after installing.

## Smoke test (automated)

```bash
python3 plugins/demos/ocaml-swarm/smoke_test.py
```

The smoke test verifies: tool registration, start/status, next-step assign/complete, mention wake-up, add/done, prompt-hook auto-advance, and TUI dispatch/slot render.
