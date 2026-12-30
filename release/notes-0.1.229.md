ococ 0.1.229 (linux-x64, GitHub Actions built)

- Sidebar lock (user 2026-12-30): the right panel auto-hid
  on width threshold, scrim/esc, handle and footer clicks.
  A lock row in the sidebar toggles a persisted lock
  (sidebarLocked in layout.json); locked, it ignores all
  auto-hide triggers and shows its state in the panel.
- Probe/compaction/priten side calls carry agent-shape
  tools: tool-gated upstreams refused the plain-chat shape
  ("only coding-agent clients with tool calls"), so cxu-save
  model test reported invalid, compaction failed, and
  priten generation was refused. Shared model.probe,
  compaction summary and auto-followup generation now send
  the classic six tools; system prompt shape unchanged.
- Priten interval: panel number prompt appended typed text
  to the prefilled value (3 over 5 set 53, so interval 3/5
  never fired). Prompt prefill is now selected (first typed
  char replaces), priten panel starts empty with current
  shown, and counting rules are written in panel/About:
  interval = every N completed rounds, compaction/error/
  interrupted do not count, manual steer/interrupt at the
  due round pauses and resets, max consecutive caps auto
  follow-ups without a manual round.
- Paste while streaming: the drive poller stepped one
  event per 50ms poll, so a 40-line paste took minutes
  while a turn ran. It now drains queued events in batch
  (bracketed paste whole, plain keys time-sliced);
  40 lines land in ~0.04s, 80KB in ~0.1s.

Lite16/lite10 bumped to 0.1.229.
Real-device retest pending.
