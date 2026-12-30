ococ 0.1.240 (linux-x64, GitHub Actions built)

- cxu-web stale serve: /cxu-web on no longer reuses a
  pre-upgrade serve holding the port (user upgraded to
  0.1.239 but the browser kept hitting the old build's .map
  boot crash). Status now carries version + front-end asset
  digest; the plugin exchanges its entry token, compares
  against the installed binary/plugin, and kills + respawns
  a mismatched serve with the current binary. Status/url
  self-heal uses the same identity check.
- Local no-password entry: plain /cxu-web (and /) from a
  loopback peer auto-redirects through the token exchange,
  planting the session cookie; no login password prompt, no
  token copying. Remote peers keep password/token auth.
  Loopback is proven by getpeername, header marker stripped
  from client requests.
- Local single-user admin session: /api/session always
  carries the full admin AuthUser, /api/members lists it,
  login/register land in the admin session. No Member login
  email/password screen on the user's own machine.
- /cxu-web on auto-opens the browser with the token URL;
  dialog URL row is clickable (reopen), Copy URL row copies
  the full URL via wl-copy/xclip/xsel/pbcopy/clip.exe.

Verified: bench/cxu_web_stale_check.py real flow — fake
pre-0.1.240 serve on the port, TUI /cxu-web on kills and
respawns it, plain /cxu-web no token/password, admin
session, real Chromium workbench renders with no login
screen. test_cxu_web_security/test_cxu_web_api ok.

Lite16/lite10 bumped to 0.1.240 (version only; lite content
is the 0.1.214 sync).
