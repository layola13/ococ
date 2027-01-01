# cxu-web plugin (compatibility shim)

Since 2027-01-01 the cxu web front-end, back-end and the
`/cxu-web` command all live in the **cxu** plugin package
(`plugins/cxu`: `web/assets/`, `web-backend` executable,
cxu tui command); the core only reverse-proxies through its
generic plugin-web extension point. This package is now an
empty shim (server/tui register nothing) that overwrites
pre-move installs so the old tui part cannot double-register
`/cxu-web`. Install/activate/disable/uninstall are the cxu
package's; deleting this directory once cxu is current is
safe. The text below is the pre-move description, kept for
history.

---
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
- `/cxu-web status`, `/cxu-web url` — status is the truth,
  not the state file: enabled with no serve answering HTTP
  self-heals by restarting serve; if restart fails it says
  serve is DOWN with the recovery command. `on` only reports
  success once serve answers HTTP (200/401 on
  `/cxu-web/api/status`); failure rolls the state file back
  to off — never a fake on. Spawned serve output lands in
  `~/.config/opencode/cxu-web-serve.log`.
- Disable: `/cxu-web off` — route answers 404, zero presence.
- Uninstall: delete the plugin directory and
  `~/.config/opencode/cxu-web.json`.

Front-end: React 19.2 (same major as cxu web), source in
`web-src/` (components mirroring cxu workbench: top bar,
history sidebar, conversation/composer, right workspace
panel, split panes, cxu theme palettes and wording),
precompiled with esbuild into the single file
`assets/index.html`, served same-origin at `/cxu-web` on the
serve port. Rebuild: `cd web-src && npm install && npm run
build` (build-time only; runtime needs no Bun/Node).
Inventory, 1:1 checklist and phase list: `docs/CXU-WEB.md`
in the ococ repo.
