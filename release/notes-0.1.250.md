ococ 0.1.250 (linux-x64, GitHub Actions built)

- Running footer now shows a clickable stop button
  (■ Stop, localized) next to esc instead of the
  "esc interrupt" text. One click interrupts the turn
  immediately; splitview panes stop only their own pane,
  and a foreign-owned session points at
  /kill-currentsession.
- Esc fixed: the original is double-esc (first press arms,
  second within 5s interrupts), but a fast double press
  arriving in one read was decoded as a single Alt+Escape
  and only armed. Coalesced ESC ESC now counts as two
  presses, so fast double-esc stops reliably.
- Serve parity: stored non-move payload excess fields are
  stripped from session.inbox.list, and source-internal
  description/hidden duplicates are stripped from
  reference.list (PublicSource shape).

