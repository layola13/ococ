# muse-mode plugin for opencode-fast (ococ)

Independent plugin (not part of the main program), shipped as its
own tarball `muse-mode-plugin-<version>-linux-x64.tgz`.

Muse-like personal-agent frontend: one global conversation,
settings by dialogue (the model calls settings tools), plan
first, visible work, plain-language errors. Inspired by
CopilotKit/openfuse (MIT) personal-agent shape; original
wording, no copied assets.

One global conversation: switching frontends keeps the same
session and context. All original slash commands stay available
in every frontend. `/opencode` switches back to the original
opencode TUI at any time.

## Install

```bash
mkdir -p ~/.config/opencode/plugin
tar xzf muse-mode-plugin-<version>-linux-x64.tgz -C ~/.config/opencode/plugin
chmod +x ~/.config/opencode/plugin/muse-mode/server ~/.config/opencode/plugin/muse-mode/tui
```

Project-local: unpack into `<project>/.opencode/plugin/` instead.
From source: `cd plugins/muse-mode && ./build.sh`, then copy the
directory into the plugin dir above.

## Activate

Restart opencode-fast (plugins load at startup), then:

```
/muse-mode   # enter muse frontend; /opencode returns
```

## Disable

Run `/opencode` to return to the original frontend (the plugin
stays installed but inactive), or disable it in the plugins
panel / config `plugin` entries and restart.

## Uninstall

```bash
rm -rf ~/.config/opencode/plugin/muse-mode
```

Restart opencode-fast. Your conversation history is untouched.
