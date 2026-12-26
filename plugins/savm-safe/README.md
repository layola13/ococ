# savm-safe plugin

Dangerous-operation guard (user-ordered 2026-12-26), the
security layer deferred when cxu-savmtool shipped
functional-first. Independent plugin; cxu-savmtool
semantics are untouched.

## Commands

- `/savm-safe on|off|status` — master switch, default
  **off**. While on, the composer info bar shows 🛡.
- `/savm-safe-config` — checkbox panel of prohibition
  categories, labelled with the current platform.

## Semantics (as ordered)

- Prohibition categories are **not checked by default**:
  a category blocks only after the user checks it, and
  the user can uncheck it at any time.
- One exception, highest priority: **autostart /
  persistence / trojan behaviour** (systemd, cron, rc /
  shell-rc injection, LaunchAgents/Daemons, login items,
  registry Run/RunOnce, Startup folder, schtasks,
  `sc create`, download-and-execute, reverse shells) is
  checked by default. It can still be manually unchecked.
- This plugin itself **never** adds autostart, cron,
  systemd, registry or any resident/persistence
  mechanism, and never phones home. It registers no
  tools (prompt shape unchanged on or off) and only
  answers `execute.before` hook calls in-process.
- Rules are platform-split (Windows / Linux / macOS);
  the current platform's rules apply. Cross-platform
  rules apply everywhere.
- Fork/external push: pushing this repo's own branches
  to `origin` is allowed; `git push` to a non-origin
  remote or URL and `gh repo fork` are the
  `external-push` category.

## Categories

`persistence` (default checked), `isolation` (physical: other partitions, Desktop/Documents/Downloads, host $HOME, ~/.codex ~/.claude, env dump, dangerous roots; default checked, hard intercept), `file-delete`
(rm -rf, del /s /q, format/diskpart, diskutil erase…),
`git-destroy` (reset --hard, clean -fd, push --force,
merge, rebase…), `external-push`, `credentials`
(~/.ssh incl. public keys, .env, keys…), `database`
(DROP/TRUNCATE/DELETE without WHERE, deleting .db),
`system` (shutdown, killall, systemctl stop, iptables
-F, csrutil disable, reg delete…), `network-exfil`
(curl upload, scp/rsync out, nc…), `privilege`
(sudo, chmod +s…).

Judgement is shell tokenisation + compound splitting +
exe/args parsing + path scope, not substring search:
`echo "rm -rf"` is allowed. Checked categories block
shell/bash, read/write/edit/patch paths, and sa_vm_run
actions; codemode `execute` is blocked while any
category is checked (its file/http extensions bypass
per-tool hooks).

Config: `~/.config/opencode/savm-safe.json`
(`SAVM_SAFE_CONFIG` overrides). On/off and checks apply
immediately (stat-cached re-read per call).

## Build / install

```bash
./build.sh            # server + tui
./package.sh <version>
```

Install: unpack into the opencode plugin directory like
other cxu-family plugins. Disable via `/plugins` or
`/savm-safe off`; uninstall by removing the directory.
Lite builds have no plugin host and are unaffected.
