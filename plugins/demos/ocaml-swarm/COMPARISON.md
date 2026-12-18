# Gap analysis: ocaml-swarm vs references

Measured 2026-12-18 against the cloned reference at /tmp/opencode/opencode-swarm (ZaxbyHub/opencode-swarm, main) and Antigravity /swarm docs.

## Reference scale (opencode-swarm)
- 1130 non-test TypeScript files, 339 test files, ~776k lines total in src/
- COMMAND_REGISTRY: 174 registered `/swarm ...` subcommands (registry.ts is 2699 lines)
- 21 agent role modules (architect, coder, reviewer, verifier-ish roles, explorer, critic, designer, council, SME, researcher, docs, curator, skill-improver, spec-writer, template ...)
- Gate tools: syntax_check, placeholder_scan, sast_scan, sbom_generate, build_check, quality_budget, pre_check_batch, mutation_test, phase_complete, epic_phase_review
- Project DB, plan durability/locking, worktree isolation, Epic Mode waves, Full-Auto permission policy, council, PR forges, GitHub Action, dashboards, knowledge/memory stores

## This plugin (ocaml-swarm)
- 3 source files, 454 lines of OCaml (common.ml 216, server.ml 107, tui.ml 131) + 51-line smoke test
- 14 server tools, 1 TUI command (`/swarm`), 2 hooks (session.prompt, tool.execute.after)
- 6 fixed member roles, JSON-file state, no DB
- No real subagent sessions, no worktrees, no gate tools, no model fan-out, no plan critic

## Verdict
Not a port and not feature-complete vs the reference. It is a working OCaml control-plane/UI/state layer inside ococ's plugin API. Reaching reference parity would require many modules plus ococ kernel orchestration (real session dispatch, worktrees, gates) - the reference logic cannot be copied over as-is.
