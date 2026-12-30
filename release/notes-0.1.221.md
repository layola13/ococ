# ococ 0.1.221 (linux-x64)

- swarm 4-line preview moved into its coordinator session
  (session.preview under the composer); it no longer appears
  on home / a new conversation, and no longer falls back to
  other sessions' running workers (user 2026-12-30).
- Verified: bench/swarm_session_scope_check.py all PASS
  (preview in coordinator session, none in new/no session);
  pty home with another session's running worker shows no
  preview. Real-device retest pending.
