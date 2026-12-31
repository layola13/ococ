ococ 0.1.242 (linux-x64, GitHub Actions built)

- Sidebar Context activity counts + session id (user
  2026-12-31): under tokens/cached, one line
  thoughts/tools/edits/turns for the current session
  (reasoning parts / tool calls / edit-write-apply_patch
  calls / user turns, same aggregation as Token Usage
  detail) plus the full session id line.
- Serve experimental.push nested payload decode
  (serveq36): expiresAt required NonNegativeInt,
  settings.default Push.Level, until NonNegativeInt
  rejected in schema field order before the handler.
  Semantically identical to the push payload section
  already in 0.1.241; this adds its 31-check test.

Verified: test_tui_sidebar, test_sidebar,
test_serve_push_nested_payload (31 checks), registration
(1314/1314), cxu_web_security, server_gap, server_handlers,
tui_wiring pass. hi gate: new HOME (big-pickle default,
Steps 1, In 4022 Out 20) and old HOME (iceman-free,
Steps 1, In 4025 Out 20) both true inference, not
free-limit; sidebar counts line and full ses_ id visible
in the pty capture. Real Chromium: cxu_web_boot_check
BOOT OK; cxu_web_stale_check all PASS (stale serve
restarted, plain /cxu-web no token/password, admin
auto-login, status version 0.1.242, no login screen).

Lite16/lite10 bumped to 0.1.242 (version only; lite content
is the 0.1.214 sync).

Residuals: browser real-device retest (cxu-web stale
serve/login/token popup, sidebar counts/id) and
focus/background personal confirmation pending with user.

Publish retry: first Actions run 52883824266 hit GitHub
HTTP 500 during release asset upload (9/12 assets);
this notes touch re-triggers the release workflow to
clobber-upload the full asset set.
