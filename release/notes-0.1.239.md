ococ 0.1.239 (linux-x64, GitHub Actions built)

- Black waterfall root fix (0.1.235 only bounded it): the
  transcript body window computed its slice drop with the
  pending/revert/slack row count included, while the history
  window was requested without it. Visible history shrank by
  that count and padded blank; a big steer paste, revert
  panel or navigation slack taller than the body painted a
  fully black waterfall with only composer/sidebar alive.
  Drop now uses the history window's actual clamped offset.
  Regression test red/green in test_par708 (pending taller
  than body, sticky bottom).
- Focus proven by key/mouse/paste after focus-out now flags
  a full repaint like CSI I, covering terminals that cleared
  while unfocused without reporting focus-in.

Lite16/lite10 bumped to 0.1.239 (version only; lite content is
the 0.1.214 sync).

- cxu-web boot gate now runs a real Chromium browser
  (Playwright) against the real serve before publishing,
  not jsdom (user 2026-12-30). Verified locally: workbench
  main UI renders, screenshot checked, no error boundary.
  0.1.236 release run failed verify because lite had
  already moved to 0.1.237; superseded by this version.
- Boot gate CI fix: isolated XDG dirs (serve did not come up in CI without them), serve log on failure.
