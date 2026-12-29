# Slash commands while streaming

User rule (2026-12-29): commands that do not affect the
conversation take effect immediately while the model answers;
turn-dependent ones queue with an explicit notice, never
silently. The original's async loop runs keymap commands at
once; only queueable server commands wait for the turn
(`packages/tui/src/component/prompt/autocomplete.tsx`
`queueable: true` on server commands only).

Classification lives in `Tui_app.mid_turn_action_immediate`
(lib/tui_app.ml), applied by the drive poller; deferred
actions toast "<label> queued — runs when this turn finishes"
and apply in order at settle.

## Immediate

- State toggles: `/memory on|off|status`, `/fps on|off|status`
- Dialogs/panels: `/models` `/themes` `/sessions` `/agents`
  `/help` `/settings` `/status` `/usage` `/icon-mean`
  `/plugins` `/diff` `/stats` `/connect` `/mcps` `/skills`
  `/variants` `/open` `/worktrees` `/automations` `/files`
  (dialog/panel opens in the step function; picks inside —
  model/agent/theme/variant/setting/connect/mcp/secret/stash —
  execute at once)
- Plugin commands: `/cxu-*`, `/swarm`, all `plugin.command:`
  (own thread in wiring; duplicate open toasts
  "Plugin panel already open")
- `/btw`, `/goal` pause/resume/clear, shell `!cmd`, copy,
  rename, pin, export, terminal create/toggle/input/resize,
  `/reload`, `/restart` (async in wiring), tab/session switch

## Queued with explicit notice

- `/compact` (also the Compaction queued divider row)
- `/exit`, external editor (`/editor`, wiring idle queue +
  toast), session delete, `/cd`, workspace move/create/
  delete, terminal suspend, workspace-changes choice
- Server/custom/skill commands (`/init`, `/review`, config
  commands): queueable prompts, steer/queue delivery as in
  the original

## Verification

`bench/slash_stream_check.py <binary> --assert` — pty, mock
provider thinking 40s, 16 checks typed mid-turn
(memory/fps toggles, help/models/themes/sessions/icon-mean/
agents/settings/status/usage dialogs, compact queued notice),
all must land before the turn settles.
`test/test_slash_stream.ml` pins the classification table.
