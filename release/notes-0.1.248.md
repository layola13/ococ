ococ 0.1.248 (linux-x64, GitHub Actions built)

- Splitview performance: multi-slot history caches and a
  non-focused pane line cache cut split-pane frame cost from
  roughly 200ms to 6-11ms on long transcripts.
- Compaction safety: every compaction entry point now takes the
  cross-process session claim, an anti-loop breaker stops repeat
  compaction of an already-covered tail, and managed serve
  processes exit with their parent terminal instead of lingering
  as orphan backends.
- Serve parity: stored-row workspaceID is stripped from
  session.create responses and location-switched session
  messages (PublicRef shape), matching the original.
