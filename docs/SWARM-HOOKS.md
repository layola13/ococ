# Swarm plugin + host hook design (user order 2026-12-25)

One plugin, one slash: `/swarm`. All detail inside the panel
(pool / board / wave / quota / settings). Independent package
`plugins/swarm/`, own release asset. Core gains only generic
hooks; no swarm semantics in core, no original-design change
to core behavior, OFF/absent plugin = zero impact (tool
surface and prompt shape unchanged — free-model gateway safe).

## Why hooks, and which layer owns what

agy's swarm runtime is host-owned (pool add/kill, board,
wakeup, workflow, quota). ococ keeps that split:

- **Core (generic, plugin-agnostic)**: reverse-RPC surface a
  server plugin may call via `Plugin_sdk.call_host`, plus the
  existing event bus. Nothing swarm-specific: any plugin
  (swarm today, others later) uses the same methods.
- **Plugin (`plugins/swarm`)**: pool state, board, wave
  planning, schedule table, quota aggregation, panel, skill.
  State persisted under the config dir (`swarm.json` +
  board log), never in core stores.
- **Workers**: real child sessions/processes in git
  worktrees (isolation), spawned through the generic host
  hook below, not by the plugin shelling out on its own
  authority.

## Generic host hooks (reverse RPC, `call_host`)

Consistent with existing reverse methods (`event.publish`,
`artifact.reload`, `vcs.reload`, `worktree.reload`): NDJSON
`{reverse_id, method, params}` → `{reverse_id, result|error}`,
unknown method = explicit error, never silent.

| method | params | result | semantics |
|---|---|---|---|
| `session.spawn` | `{directory, prompt, agent?, model?, title?, background}` | `{sessionID}` | create child session in directory (worktree), admit prompt; background returns immediately |
| `session.status` | `{sessionID}` | `{state: running\|idle\|done\|error, updated}` | liveness without polling transcript |
| `session.abort` | `{sessionID}` | `{}` | interrupt turn (kill semantics for pool) |
| `session.list` | `{directory?}` | `[{sessionID,title,state}]` | pool reconciliation after restart |
| `session.usage` | `{sessionID}` | `{available,steps,input,output,reasoning,cacheRead,cacheWrite,costs:[{currency,amount}]}` | per-worker token usage, sidebar Token usage caliber; available=false = no usage yet, never fabricated zeroes |
| `wakeup.schedule` | `{id, atEpochMs, event}` | `{}` | host timer; fires `event` back to plugin `on_event` + TUI toast; id replaces |
| `wakeup.cancel` | `{id}` | `{}` | |
| `board.post` | `{channel, kind, text, meta?}` | `{seq}` | append to host board log for the location; subscribers woken |
| `board.subscribe` | `{channel}` | `{}` | plugin receives `board.message` via `on_event` (event-driven, no polling) |
| `quota.query` | `{providerID?}` | `[{providerID, used, limit, resetsAt, source}]` | best-effort from usage records; unknown = explicit `source:"unknown"`, never invented numbers |
| `event.publish` | existing | | tui.* bus (toast/prompt.append/session.select) — coordinator wakeup surface in TUI |

Event semantics: at-least-once, monotonic `seq` per channel,
plugin must dedupe by seq; wakeup is a hint to re-read state,
not the state itself (board log + pool file are truth).
Coordinator wakeup = board message addressed to coordinator
OR scheduled wakeup OR worker terminal state; host delivers
via plugin `on_event` and, when a TUI is attached, a toast /
prompt.append so a human/coordinator session sees it without
polling (no token burn on idle).

## Permission boundaries

- Plugin tools/hooks pass the same permission system as any
  tool (`execute.before` may reject; whole-tool permission
  action named by the tool). Pool add/kill are plugin-tool
  actions, so user permission rules can ask/deny them.
- `session.spawn` inherits the calling session's permission
  mode and agent rules; a worker never gets broader access
  than its coordinator. Worktree directory must be inside
  the workspace or a registered worktree root.
- Board/wakeup/quota are read/notify surfaces: no file or
  shell authority. Quota returns aggregates only, no keys.
- **Prompt hook exception stands**: the session/context
  prompt-rewrite hook remains kept-but-errors on rewrite
  (free models must never have system prompt changed,
  2026-12-21). Swarm must not rewrite system prompt or tool
  descriptions; coordinator instructions travel as ordinary
  user/skill content.
- Pool limits: max workers configurable (default 12, agy
  cap 30), names unique and **not reusable** after retire
  (agy semantics: killed name stays burned, prevents stale
  board signals addressing a new worker).

## Workflow primitive

Plugin tool `swarm` actions mirror agy `run_workflow`:
`agent` (spawn one worker, await or background),
`parallel` (wave: spawn N, join on terminal states),
`log` (board post), plus pool `add/kill/retire/list`,
board `post/claim/review`, `schedule`, `quota`.
Claim/review use board kinds + git claim refs
(`refs/claims/N`, from the playbook scripts) so two
coordinators cannot double-claim.

## Panel

`/swarm` (only slash): pool list (name/state/worktree/
session), board tail, wave progress, quota, settings
(max workers, model, wakeup interval). Async loading,
Esc cancels waiting (all-panels-async rule). Opening the
panel never blocks the main loop and never spawns workers.

## Skill

Bundled coordinator skill (SKILL.md): plan → wave →
claim → review → land loop, briefs for worker/reviewer,
external-state rules (issues/board/claims), from the agy
playbook methodology adapted to these hooks.

## Model allocation (user 2026-12-25)

Coordinator / worker / reviewer each have their own model
setting; every pool member carries its own model field
(independent per worker). Manual: panel picks per role or
per worker, persisted, visible, editable. Automatic:
explicit rules, no black box — task kind (plan/review/code/
test) maps to role model, cost tier (cheap/standard/strong)
maps to configured models, quota unknown or exhausted falls
back to the role default and the panel shows which rule
fired for each assignment. Allocation result is shown in
the panel before spawn and recorded in pool state.

## Implementation status (segment 2, 2026-12-25 night)

- cli registers the session/quota handlers per context
  (`register_plugin_host_hooks`): `session.spawn` creates a
  real child session (parent = coordinator, session
  permission rules inherited verbatim, prompt|autoaccept
  mode inherited via the ask closure, directory bounded to
  workspace/worktree roots), runs `stream_turn`
  settle_final on a thread for background spawns, and on
  settle wakes the coordinator (background-result notice
  into the parent inbox + host `board.post` kind
  `worker-done` to coordinator). `session.status/abort/list`
  read the session store + live job table; abort interrupts
  the turn.
- `quota.query` aggregates real sources only: cxu.json
  `quotaUsd`/`usedQuotaUsd`, `cxu-requests.jsonl`
  token/request/cost sums, session-store token/cost sums by
  provider. No source = one explicit `source:"unknown"`
  entry with null numbers.
- The swarm plugin prefers host child sessions
  (`OPENCODE_SWARM_HOST_SESSION=0` forces the subprocess
  path; subprocess fallback only when the host has no
  session handler, other host errors explicit), mirrors
  board posts to the host board, subscribes lazily on first
  tool call, and appends host board/wakeup events to its
  local board (own-mirror echo deduped by localSeq).
  `call_host` reads plugin stdin, so host refresh happens
  only on the tool-call main loop, never the scheduler
  thread.
- Verified end to end against a 127.0.0.1 mock provider:
  coordinator tool call -> workflow.agent -> host child
  session inference -> worker done/outputTail -> board
  worker-done wakeup entry; quota returns cxu used/limit +
  stats tokens; board.post mirrors to host.
