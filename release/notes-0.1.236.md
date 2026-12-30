ococ 0.1.236 (linux-x64, GitHub Actions built)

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

- cxu-web boot crash fix (234: Cannot read properties of
  undefined reading map): command-center group stub returned
  a bare array, front-end reconciles snapshot.messages on
  mount. Correct empty shape plus cli/installations,
  cli-update, workspace git/code-workspace stubs. Verified
  in a DOM against the real serve: workbench main UI
  renders (New Chat / What should we build), no error
  boundary. New release gate bench/cxu_web_boot_check.py
  runs this boot check in the release workflow before
  publishing (user order: run a browser before publishing).

Lite16/lite10 bumped to 0.1.236 (version only; lite content is
the 0.1.214 sync).
