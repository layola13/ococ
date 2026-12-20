# ocmini plugin for opencode-fast (ococ)

Independent plugin (not part of the main program), shipped as its
own tarball `ocmini-plugin-<version>-linux-x64.tgz`.

Waterfall + input-box frontend with thinking display, token
usage, Working animation and dialogue settings. Formerly the
standalone ocmini program; now an independent plugin, no
separate binary asset is shipped.

One global conversation: switching frontends keeps the same
session and context. All original slash commands stay available
in every frontend. `/opencode` switches back to the original
opencode TUI at any time.

## Install

```bash
mkdir -p ~/.config/opencode/plugin
tar xzf ocmini-plugin-<version>-linux-x64.tgz -C ~/.config/opencode/plugin
chmod +x ~/.config/opencode/plugin/ocmini/server ~/.config/opencode/plugin/ocmini/tui ~/.config/opencode/plugin/ocmini/frontend
```

Project-local: unpack into `<project>/.opencode/plugin/` instead.
From source: `cd plugins/ocmini && ./build.sh`, then copy the
directory into the plugin dir above.

## Activate

Restart opencode-fast (plugins load at startup), then:

```
/mini-mode   # enter waterfall frontend; /opencode returns
```

## Disable

Run `/opencode` to return to the original frontend (the plugin
stays installed but inactive), or disable it in the plugins
panel / config `plugin` entries and restart.

## Uninstall

```bash
rm -rf ~/.config/opencode/plugin/ocmini
```

Restart opencode-fast. Your conversation history is untouched.
