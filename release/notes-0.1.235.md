ococ 0.1.235 (linux-x64, GitHub Actions built)

- /compact lag fix: admission+wake moved off the UI thread and
  state_lock, fresh-id owner scan removed, idle compaction now
  counts as animation (spinner no longer steps at the 1s idle
  poll), queued divider checks only the history tail.
  pty long session: max frame gap 0.11s during summary,
  typing echo 0.05s.
- Paste black screen fix: unbracketed paste (terminal without
  bracketed-paste mode) flooded per-key inserts and submitted
  line by line -- 500 lines measured 77s frozen. Queued
  plain-text runs now coalesce whole into the folded paste
  chip, idle and mid-turn (500 lines: 0.06s). Composer wrap
  memoized; paste_full drafts materialize shown rows only.
- Black waterfall self-heal: if the terminal cleared itself
  (web-terminal paste/SSE reconnect) the row diff thought the
  transcript was still painted and only composer/sidebar
  repainted. Full repaint every 5s of drawing bounds it.
  Session data was never lost.

Lite16/lite10 bumped to 0.1.235 (version only; lite content is
the 0.1.214 sync).
