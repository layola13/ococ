ococ 0.1.227 (linux-x64, GitHub Actions built)

- Swarm preview residue (user 2026-12-30): spawn-failed /
  interrupted workers from hours ago no longer occupy the
  session preview (or sidebar). Active workers always show;
  terminal workers (done/error/killed/idle) show only for
  10 minutes after settling, then fold into the
  "N more (/swarm)" count and stay reachable in the panel.
  A session with only old failures shows no preview at all.
  Terminal elapsed time freezes at finish instead of
  counting up (the 195:00 residue), and old coordinator
  board posts no longer headline the preview.

Lite16/lite10 are the lite trees with the version bumped.
Real-device retest pending.

Lite16/lite10 bumped to 0.1.227.
