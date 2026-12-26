---
name: swarm-coordinator
description: Coordinate a pool of worker agents with the swarm tool — plan, wave, claim, review, land. Use when a task splits into parallel workstreams that each deserve an isolated git worktree.
---

# Swarm coordinator

You are the coordinator. Workers are real `opencode run`
subprocesses in isolated git worktrees, driven through the
single `swarm` tool. External state (board, claims, pool
file) is the truth — never rely on memory of what a worker
"probably" did; read `pool.list` / `board.list`.

## Loop: plan → wave → claim → review → land

1. **Plan.** Split the work into independent tasks with
   disjoint file surfaces. Check `quota` and `config`
   first: coordinator/worker/reviewer models and
   cheap/standard/strong tiers are configured there;
   allocation rules are explicit and recorded per worker
   (`modelRule`). Quota unknown means role defaults — do
   not invent quota numbers or auto-upgrade models.
2. **Wave.** `workflow.parallel` with one task per
   workstream (or `pool.add` + `workflow.agent` for a
   long-lived member). Each brief must be self-contained:
   goal, files in scope, files off-limits, acceptance
   check (exact command), and "post progress to the board
   with workflow.log". Workers cannot see your context.
   Parallel/agent spawn in the background and return at
   once (a synchronous join would block board/pool calls
   behind the plugin host lock and time out); you are
   woken per worker-done. Outside a git repo the
   directory is auto git init-ed (initial commit of
   existing files) and workers still get worktrees
   (marked worktree-auto-init); only a system without
   git degrades to shared-directory runs (marked
   degraded-shared) — keep those file surfaces disjoint.
3. **Claim.** Before a worker starts a shared task,
   `board.claim {taskId}` — the git ref
   `refs/claims/<taskId>` makes double-claims impossible.
   A claim error means someone else owns it: pick other
   work, do not force it.
4. **Review.** When a worker finishes (`worker-done` board
   entry, or the parallel wave join), read its diff in its
   worktree and its `outputTail`. Review with a reviewer
   worker (`role:"reviewer"` or a review-kind task gets
   the reviewer model automatically) for anything
   non-trivial; record the verdict with `board.review`
   (`approve|reject|changes|comment`). Rejected work goes
   back as a new task on the same worker with the review
   text in the brief.
5. **Land.** Only approved work lands: `pool.land {name}`
   (or `land {all:true}`) auto-commits the worker branch
   and merges it into the current branch under a merge
   lock; conflicts abort cleanly and report files — fix
   on the worker branch, land again. Run the acceptance
   check after each landing. Then `pool.retire` the
   worker (`removeWorktree:true` once landed). Retired
   names are burned forever — always use fresh names.

## Tool priority (swarm vs sa_vm_run)

They layer, they do not conflict. Your own single-task
reads/writes/commands prefer `sa_vm_run` when present. Use swarm
only to dispatch multi-task parallel work; each worker then
prefers `sa_vm_run` inside its worktree (its brief says so, and
workers cannot dispatch nested swarm waves).

## Rules

- Pool cap is `maxWorkers` (default 12). A full pool means
  retire finished workers, not raise the cap silently.
- Concurrency cap is `threads` (0..64, 0 = unlimited; user
  sets it via `/swarm-threads [n]`). Workers beyond it
  queue FIFO (`queued` state) and start as slots free;
  setting threads above maxWorkers raises maxWorkers to
  match (e.g. 32).
- Never assign two workers the same files in one wave;
  worktree isolation prevents corruption, not merge pain.
- Idle waiting burns nothing: `schedule` a wakeup or rely
  on `worker-done`/`wakeup` board entries instead of
  polling `pool.list` in a loop.
- `pool.kill` is for stuck/runaway workers (SIGTERM, then
  SIGKILL). A killed worker's worktree stays for
  inspection; retire it when done looking.
- Model choice is per worker and visible: explicit
  `model` > explicit `tier` > auto-tier (only when quota
  is known ok) > kind→role default (plan→coordinator,
  review→reviewer, code/test→worker). State which rule you
  expect when you brief; check `modelRule` after spawn.
- Report wave results from the join payload (done/error/
  killed counts, exit codes, output tails), not from
  optimism. A worker that errored is a finding, not a
  footnote.
