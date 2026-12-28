# cxu-web plugin

cxu web front-end inside ococ (user 2026-12-28). The backend
is ococ `serve` itself — session/model/agent/fs/pty/event/
config APIs already exist there; no Bun/Node, no copied cxu
server. Only true-gap endpoints live in core `lib/cxu_web.ml`
(relay store view with keys stripped, git status/diff,
cxu-web settings) under `/cxu-web/api/*`, gated by the plugin
state file and the serve auth.

## Install / activate / disable / uninstall

- Install: unpack `cxu-web-plugin-<version>-<platform>.tgz`
  into `~/.config/opencode/plugins/cxu-web` (full build only,
  lite has no plugin host), restart opencode-fast.
- Activate: `/cxu-web on [port]` — enables the route, reuses
  a running serve on the port or spawns one detached
  (loopback), prints the URL and best-effort opens a browser.
  In web containers (Google Cloud Shell, Codespaces) the
  proxy URL is printed instead.
- `/cxu-web status`, `/cxu-web url`.
- Disable: `/cxu-web off` — route answers 404, zero presence.
- Uninstall: delete the plugin directory and
  `~/.config/opencode/cxu-web.json`.

Front-end: self-made single file `assets/index.html`, served
same-origin at `/cxu-web` on the serve port. Inventory and
phase checklist: `docs/CXU-WEB.md` in the ococ repo.
