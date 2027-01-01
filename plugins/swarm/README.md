# swarm plugin (server segment)

Independent plugin, design in `docs/SWARM-HOOKS.md`: one
plugin, `/swarm` panel plus user-named `/swarm-threads`
concurrency slash (2026-12-26), one
direct tool `swarm` (`codemode=false`, normal whole-tool
permission named `swarm`). This package segment is the
server part: pool / board / schedule / quota / workflow
state and real worker execution. No swarm semantics in
core; with the plugin absent the tool surface and prompt
shape are unchanged (free-model gateway safe). The plugin
never rewrites the system prompt or tool descriptions.

## Tool actions

All through the single `swarm` tool, `action` field:

- `pool.add {name?, prompt?, role?, model?, tier?, kind?,
  repo?, worktree?, branch?, baseRef?, await?, spawn?}` —
  create a pool member in a dedicated git worktree
  (branch `swarm/<name>`, path `<repo>-swarm/<name>` by
  default). With a prompt it starts running immediately
  (background unless `await:true`); without, it lands
  `idle`. `worktree:false` runs in the repo directory
  directly; a worktree failure is an explicit error
  carrying git's output and does not burn the name.
- `pool.kill {name}` — SIGTERM the worker process group,
  SIGKILL after a 2s grace; state `killed`.
- `pool.retire {name, removeWorktree?}` — kill if running,
  mark `retired`, free the pool slot. Retired names can be
  reused (a fresh worker gets an incremented identity, so
  stale board signals never address it). Worktree is kept
  until land unless `removeWorktree`.
- `pool.list {scope?}` — workers (name/role/model/modelRule/
  state/pid/worktree/branch/task/outputTail/exitCode/
  allocations/coordinatorSessionID), retired names, config,
  allocation rules, state path. Workers bind to their
  coordinator session at create/dispatch; by default only
  this session's workers list (`scope:"session"`,
  `otherSessionWorkers` counts the rest), `scope:"all"` is
  the explicit global view. The `/swarm` panel is likewise
  session-scoped by default with a labelled global toggle,
  so a new conversation never shows old workers as residue.
- `board.post {text, channel?, kind?, from?, to?, taskId?,
  meta?}` — append to the board log, monotonic `seq`.
  `workflow.log` is a post with `kind:"log"`.
- `board.claim {taskId, from?, repo?}` — claim a task:
  board record plus git ref `refs/claims/<taskId>` created
  with an empty old-value, so git itself rejects a second
  claim (two coordinators cannot double-claim). Without a
  git repo the board check alone decides (`source:"board"`,
  empty `claimRef`).
- `board.review {taskId?, verdict, text, from?}` —
  verdict `approve|reject|changes|comment`.
- `board.list {channel?, limit?}` — board tail.
- `schedule {id?, atEpochMs|delayMs, event, channel?}` —
  wakeup timer; same id replaces. `schedule.list`,
  `schedule.cancel {id}`. Creating a schedule registers the
  host `wakeup.schedule` timer (result `hostWakeup` says if
  the host lacks it; `OPENCODE_SWARM_WAKEUP_HOST=0` skips);
  the host fires a TUI toast + `on_event` wakeup, which
  appends the board `wakeup` entry and advances the queued
  dispatch queue. The local scheduler tick is the fallback
  (deduped against the host firing, exactly one board
  entry), and persisted unfired schedules re-register with
  the host at plugin load. No coordinator polling, no token
  burn on idle. Worker terminal states likewise post
  `worker-done` / `worker-error` board entries, and the
  completion event itself promotes queued workers.
- `quota {providerID?}` — asks the host via the generic
  `quota.query` reverse RPC (cxu quotaUsd/usedQuotaUsd +
  cxu-requests.jsonl + session usage aggregates). Unknown is explicit
  (`source:"unknown"`, `hostError` says why), never invented
  numbers. Result is recorded in state and feeds model
  allocation. `OPENCODE_SWARM_QUOTA_HOST=0` skips the host
  call (offline tests).
- `workflow.agent {name?, prompt, role?, model?, tier?,
  kind?, await?, timeoutMs?, killOnTimeout?}` — spawn one
  worker (existing idle member or a new pool member),
  background by default; `await:true` joins with a capped
  wait (below the host tool timeout) and returns a
  still-running worker instead of dying.
- `workflow.parallel {tasks:[{name?,prompt,...}], await?,
  timeoutMs?, killOnTimeout?}` — wave: spawn every task
  (each isolated, `spawnMs` recorded, wave-start board
  entry first so a missing worker is visible and can be
  re-dispatched by name), return immediately by default;
  the coordinator is woken per `worker-done`. A
  synchronous join blocked the single plugin host lock
  for the whole wave and timed out board/pool calls
  queued behind it — that is why background is default.
  Also accepts `prompts:[...]` or `workers:[names]` +
  `prompt`. Outside a git repo the directory is auto
  `git init`-ed (default `.gitignore` created only if
  absent, initial commit includes existing files
  respecting it, empty dirs get an allow-empty initial
  commit) and workers run in real worktrees marked
  `worktree-auto-init`, counted as `autoGitInit` in the
  wave result. Only when git is not installed on the
  system (or the directory is the filesystem root /
  HOME, where auto-init is refused) does the default
  degrade to `degraded-shared` instead of failing every
  worker; explicit `worktree:true` then fails fast with
  the reason.
- `pool.land {name, target?, push?, force?}` / `land
  {names:[...]|all:true, target?, push?, force?}` — land worker
  output: auto-commit the worker worktree, then merge
  its branch into the target (default: repo current
  branch) one at a time under a merge lock (agy land.sh
  semantics). Dirty main worktree is refused; a conflict
  aborts the merge, leaves main untouched, and reports
  `conflictFiles`. Workers that finish `done` in a
  worktree are also auto-committed on settle
  (`landStatus: committed`), so output never sits
  uncommitted on the branch. Shared/degraded workers
  report `nothing-to-land`. Only `done` workers land by
  default (a queued/running worker is refused, rechecked
  under the merge lock); `force:true` explicitly lands an
  `error`/`killed`/`idle` worker's branch. Reusing a
  worker for a new task clears its previous
  `landStatus`/`committedSha`/`landedSha` and bumps
  `taskRunId`, so `land all:true` sees the new work and
  stale callbacks from the old run cannot settle it.
  Auto-commits (initial commit and worker auto-commit)
  refuse staged sensitive files (`.env*`, `*.pem`/`*.key`,
  `id_rsa*`, `credentials*`, `.ssh/` etc., whatever
  `.gitignore` says): they are unstaged, named in the
  error, and left in place. The root/HOME auto-init
  refusal compares canonical paths, so trailing slash,
  `.`/`..` and symlinks do not bypass it.
- `config` / `config.set {maxWorkers?, models:{coordinator,
  worker,reviewer}, tiers:{cheap,standard,strong},
  wakeupIntervalMs?}`. `threads` is the concurrency cap
  (max simultaneously running workers, 0..64, 0 =
  unlimited; `/swarm-threads` panel or `/swarm-threads 32`).
  Starts beyond the cap queue FIFO in state `queued`
  (visible in panel/pool.list) and are promoted as slots
  free -- never dropped or timed out by the cap. Setting
  threads above maxWorkers raises maxWorkers to match, so
  `/swarm-threads 32` works despite the default pool cap
  of 12.
- `help` — action list + allocation rules.

## Workers

Real host child sessions via the generic `session.spawn`
reverse RPC (parent = coordinator session, permission rules
+ prompt|autoaccept mode inherited, coordinator woken on
settle via inbox notice + board `worker-done`); worker
records carry `sessionID`, status/abort go through
`session.status`/`session.abort`. Fallback, only when the
host has no session handler (or
`OPENCODE_SWARM_HOST_SESSION=0`): `opencode run [--model M]
[--agent A] --title swarm-<name> <prompt>` subprocess in the
worker's worktree (own process group via `setsid`).
Binary: `OPENCODE_BIN` env, else `opencode` from PATH.
pid, state (`creating|idle|running|done|error|killed|
retired`), exit code and output tail (last 4KB of
`swarm-logs/<name>.log`, read by seeking to the tail —
memory does not scale with log size) are recorded in
state. Worker logs rotate at spawn: a log over 4 MiB
rotates to `<name>.log.1`, keeping 3 rotated copies
(`OPENCODE_SWARM_LOG_MAX_BYTES` / `OPENCODE_SWARM_LOG_KEEP`
override; keep 0 deletes instead of rotating). Workers
get `OPENCODE_SWARM_WORKER` / `OPENCODE_SWARM_STATE` in
their environment. Pool cap is configurable
(`maxWorkers`, default 12, env
`OPENCODE_SWARM_MAX_WORKERS` seeds a fresh state).

## Priority vs sa_vm_run (layering, not conflict)

Single-task reads/writes/commands prefer `sa_vm_run` (cxu-savmtool)
when present; with replaceExec on, native shell is blocked and the
hook points at `sa_vm_run`. Multi-task parallel work is dispatched
with swarm first; each worker then prefers `sa_vm_run` inside its
worktree (the worker brief says so explicitly). Host child sessions
run through the same `stream_turn` as the coordinator, so they
inherit the full plugin tool surface (including `sa_vm_run` and its
replace interception, workspace = the worker worktree) plus the
coordinator's permission rules; subprocess fallback workers load
plugins from config in their own process. Workers may not dispatch
nested swarm waves/land/kill/config (coordinator-only, explicit
error); board/log/claim/review/list stay open for reporting.

## Model allocation (explicit rules, recorded per worker)

Coordinator / worker / reviewer each have their own model
setting; every pool member carries its own `model` field
plus `modelRule`, `role`, `taskKind`, `tier` and an
`allocations` history, all visible in `pool.list` and the
panel. Rules, in order:

1. Explicit per-worker/task `model` wins (`explicit`).
   Explicit/tier pool assignments stick across later runs.
2. Explicit cost `tier` (`cheap|standard|strong`) maps to
   the configured tier model (`tier:<tier>`); an
   unconfigured tier falls back to the role default and
   the rule string says so.
3. Automatic tier suggestion **only when quota is known
   `ok`**: test/lint/format/rename/simple keywords → cheap,
   complex/architecture/refactor/security → strong
   (`auto-tier:<tier>`). Quota unknown or exhausted uses
   the role default, never an auto-upgrade
   (`quota-unknown:role-default:...`).
4. Task kind → role model: plan→coordinator,
   review→reviewer, code/test→worker
   (`kind:<kind>->role:<role>`). Kind is explicit when
   given, else keyword-inferred from the task text
   (review > test > plan > code, English + Chinese
   keywords), else derived from the role. An empty
   configured model means the opencode default (no
   `--model` flag passed).

## State

`~/.config/opencode/swarm.json` (`OPENCODE_CONFIG_DIR` /
`XDG_CONFIG_HOME` respected; `OPENCODE_SWARM_STATE`, alias
`SWARM_STATE`, overrides — used by tests). Worker logs in
`swarm-logs/` beside it (`OPENCODE_SWARM_LOG_DIR`
overrides). Writes are atomic (tmp + rename) under a
mutex + `lockf`, so server and panel cannot lose each
other's updates; unknown JSON fields round-trip; a corrupt
state file is an explicit error, never overwritten.

## Panel, sidebar, gates, i18n (0.1.205)

- `/swarm` opens immediately even while a model turn is
  streaming (first frame measured ~22ms in pty; Esc closes
  the panel only, never the turn). Running workers show an
  animated indicator in the composer footer and panel rows.
- The right sidebar hosts a Swarm section (accordion fold,
  up/down reorder persisted in `sidebar.json`, click header
  opens the panel); cxu-relay and cxu-lang sections share
  the same plugin sidebar area.
- Worker detail renders like the main waterfall (status,
  sections, gates) and can open the live child session.
- Optional workflow gates (default off): requirement
  review, independent functional test, human acceptance.
  A failed functional test feeds precise evidence back for
  fix and retest by the same reviewer, clears the old
  approve, distinguishes test faults from product faults,
  and caps the loop before changing reviewer or plan.
- Pool-full starts queue FIFO instead of failing; land
  works for retired workers by branch/commit, tolerates
  untracked files (`ignoreUntracked`/stash), auto-retires
  and cleans up after a verified land, and `land all:true`
  prechecks the whole batch. Interrupted workers retry in
  the same worktree. `board.list` accepts `sinceSeq` to
  deduplicate notifications.
- Panel strings follow the global plugin i18n abstraction
  (zh/en, following the cxu global language).

## Build / package / install

```bash
./build.sh            # server (json+plugin_sdk+swarm_common+server)
./package.sh <version>  # swarm-plugin-<version>-linux-x64.tgz
```

Install: unpack into the opencode plugin directory like
other cxu-family plugins; `server` is the executable.
Disable via the `/plugins` toggle; uninstall by removing
the plugin directory (state file can stay or be deleted).
Lite builds have no plugin host and are unaffected. The
bundled coordinator skill is at
`skills/swarm-coordinator/SKILL.md`.

## Fixed pool, scope, ledger, audit, efficiency (2027-01-01)

- `pool.fixed {modules:[...], size?}` prewarms fixed workers
  (default size 3, `fixedPoolSize`); dispatch with
  `module:<name>` and no worker name reuses that module's
  worker/session/worktree/branch every round instead of
  creating a fresh worker (less handoff/queue cost).
- Per-round explicit file scope: dispatch `files:[...]` or
  `task.scope {name, files, interfaces?}`; repo-relative
  only, `taskFileLimit` default 8 files/round enforced.
  `task.report {name, items:[{file,status}], commit?}` must
  cover every scoped file (`done|partial|not-started`);
  out-of-scope report/audit changes are blocked, and
  `commit:true` incrementally commits scoped files without
  waiting for the whole batch.
- Coverage ledger: `ledger {entries:[{upstream,
  upstreamFunction?, target, status, worker, sha?,
  missingDeps?}]}`; `transcribed` and `verified` are counted
  separately, and `verified` requires a passed coordinator
  audit with a real delivery.
- Interface contracts: `interface.register {name, definition}`
  refuses conflicting redefinition; scoped dispatch may only
  reference registered interfaces.
- Coordinator independent audit: `audit.run {name}` checks
  out-of-scope files, omissions, pending ledger entries,
  simplification markers, interface conflicts and empty
  delivery. Land is blocked until audit passes for
  scoped/fixed workers (`requireAudit` default true); the
  branch stays isolated until then.
- Efficiency: `efficiency` and the panel wave view show
  rounds, files done/total + completion %, queue wait,
  run/audit ms, reused rounds vs handoff creations, idle
  fixed workers, empty deliveries and adjustment hints
  (shrink scope / raise threads / reuse by module / audit
  incrementally / switch model).
- Empty completion is not a delivery: a worker settling
  done with no final text becomes `error` /
  `empty-delivery`, is auto-retried with an explicit
  final-report ask (cap 2), never auto-commits, cannot
  report coverage, and is shown as EMPTY-DELIVERY.
- With 0 active workers the composer preview and sidebar
  Swarm section auto-hide; manual `/swarm` still opens
  history.

Root-cause efficiency (2027-01-01, second round):
1. Session resume: re-dispatch passes `resumeSessionID`
   (previous session) to the generic host `session.spawn`
   hook; fixed worker = fixed context. Unknown resume id
   is an explicit host error, never a silent fresh session.
2. Name generations: a retired name is reused as-is with
   `generation+1` (worktree/branch reused); identity is
   decoupled from batch. Only a live same-name clash
   increments to `foo-2`.
3. Incremental brief: round 1 full brief; later rounds
   send only the delta + scope/ledger pointers.
4. Structured delivery: `task.report` posts board meta
   `{structuredDelivery, filesDone/Total, items, round,
   generation}`; audit reads report/ledger, not the
   4000-char outputTail.
5. Variant floor: `transcribe`/`audit`/`review` kinds
   never run below `medium` variant (host model ref
   carries it).
6. Ceremony tiers: small scoped tasks (<=2 files, not
   transcribe/audit/review) are `light` — no audit/land
   ceremony; explicit `ceremony:"light"|"full"` wins.
7. Sparse/shared: git worktree already shares the object
   pool; `OPENCODE_SWARM_SPARSE=1` applies sparse-checkout
   limited to scoped directories on `task.scope`.
