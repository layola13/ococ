# priten-rule plugin

**Current state: shell only, no function.** The old feature
set was deleted whole (user order 2026-12-29): no 100-call
counting, no stopping, no `HANDOFF.md` auto-handoff, no
`AGENTS.md` generation, no config/state file reads or
writes, no `threshold` / `model` / `auto-spawn` / `agents`
subcommands, no default-on switch, and no blue **P**
info-bar indicator (removed, so `/icon-mean` no longer
lists it).

What remains is the package shell so installs and release
assets keep working: `/priten-rule` opens a panel stating
plainly that there is currently no function; old
subcommands (`on`, `off`, `agents`, `threshold …`,
`model …`, `auto-spawn …`) answer with an explicit
"deleted" error instead of silently doing nothing. The
plugin registers no hooks and no tools, so the model tool
surface and prompt shape never change. Lazy-loaded like
every plugin: no plugin process before the first frame.

Old state files from previous versions
(`~/.config/opencode/priten-rule.json` and
`~/.config/opencode/priten-rule-state.json`, plus any
`HANDOFF.md` / appended `AGENTS.md` block in a project)
are **not** deleted automatically — user files are never
removed by the plugin. Delete them by hand if you no
longer want them; nothing reads them anymore.

## Coming later

Auto-follow-up （自动追问） is planned for a later section
and will land in this same package. Until then there is
nothing to configure and no settings to fake.

## Build / package / install

```bash
./build.sh            # server + tui (shell)
./package.sh <version>  # priten-rule-plugin-<version>-linux-x64.tgz
```

Install: unpack into the opencode plugin directory like
other cxu-family plugins. Disable via the `/plugins`
toggle; uninstall by removing the plugin directory. Lite
builds have no plugin host.
