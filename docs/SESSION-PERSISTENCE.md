# Session persistence family check (2026-12-30)

occx had /resume + close-window history loss; lion owed ococ the
same-family check. Three items, checked against the original
(source read as text only) and the ococ code at e9b81878.
Regression test: `test/test_sesspersist.ml`.

## 1. Empty startup session polluting recent/continue — CONFIRMED, fixed

The original creates no session on the home route:
`packages/tui/src/component/prompt/index.tsx` calls
`data.session.create` only on prompt submit, and a missing
`--session` id stays a pending newSessionID until then
(`packages/cli/src/commands/handlers/default.ts`). `--continue`
lists limit 1, desc, root, non-archived, in the launch directory
(`packages/tui/src/app.tsx`).

ococ minted a draft session object for home (fine in memory) but
persisted it unconditionally on TUI exit, and also persisted the
fresh home draft on workspace-move / open-new-worktree. Every
startup-and-quit therefore left one empty row, newest-first, so
`--continue` (root TUI and `run`) landed on an empty session and
empty rows accumulated in `/sessions`.

Fix:

- `Session_store.is_persisted` / `is_draft`: a draft is a session
  with no history that was never written through. An explicitly
  created empty session (API `session.create`) is persisted and
  is not a draft.
- TUI exit persist skips drafts; workspace-move/new-worktree home
  drafts are no longer persisted (the first prompt's
  write-ahead persist creates the row).
- `Session_store.continue_candidate` (used by root `--continue`
  and `run --continue`) scans the newest 50 root non-archived
  sessions in the directory and picks the first with history, so
  legacy empty rows already in a database no longer shadow the
  real conversation. Deviation from the original's limit-1 list
  is deliberate and only matters when empty rows exist; with none,
  the pick is identical. If only empty rows exist, startup lands
  on home instead of opening an empty session.

Residual: legacy empty rows still show in `/sessions` (the
original lists explicitly created empty sessions too, so the list
is not filtered); mini's `Mini_service.resolve_target` takes
history-less session infos and still picks the newest row —
mini is a single global conversation and was left alone.

## 2. History not painted on startup/restore — NOT PRESENT

Continued/existing startup sessions materialize with full history
synchronously before the TUI mounts (`Session_store.get` in
`lib/cli.ml`), and the first render reads `Session.history`
directly. Pinned by test: after close/reopen, the restored
session's first `Tui_app.render_lines` frame contains both the
user prompt and the assistant answer with no input or event.

## 3. Whole-turn-only persistence — NOT PRESENT (with one parity note)

- The admitted user message is persisted before the turn runs
  (write-ahead `on_turn_started` in `lib/cli.ml`: session +
  user message + durable claim; serve/run admission goes through
  the durable inbox and promote-then-persist in `stream_turn`).
- Each intermediate step settles into the session and persists
  immediately (`stream_turn_depth` tool-continuation, length and
  empty-stop paths); the final step persists at settle
  (`on_settle`), including interrupt/failure settles.
- Pinned at the store layer by test: user-only history, then
  user+assistant, both survive close/reopen with no exit persist.

Parity note: streamed text deltas are not persisted mid-step in
either implementation. The original publishes deltas as ephemeral
events (`LiveText` is an in-memory overlay,
`packages/core/src/session/runner/live-text.ts`); only
Text.Ended lands the full text. ococ matches that granularity.
One difference remains: the original persists the assistant
message row (and text-part start) when streaming starts, ococ
adds the assistant message only at step settle, so a kill
mid-first-step leaves history ending at the user message where
the original shows a running assistant row. The partial text
itself is lost in both. Fixing the placeholder row needs the
final assistant id threaded through the step loop and the TUI
fold; left as a residual rather than risking duplicate assistant
messages.
