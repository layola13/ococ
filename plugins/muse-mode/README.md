# muse-mode plugin for opencode-fast (ococ)

Independent plugin (not part of the main program), shipped as its
own tarball `muse-mode-plugin-<version>-linux-x64.tgz`.

Muse-like personal-agent frontend: one global conversation,
settings by dialogue (the model calls settings tools), plan
first, visible work, plain-language errors. Inspired by
CopilotKit/openfuse (MIT) personal-agent shape; original
wording, no copied assets.

One global conversation (`ses_muse`): entering muse always
resumes that same conversation, whatever session the previous
frontend was on; `/opencode` returns to the original TUI on the
same global conversation. The muse frontend has its own
header/status surface (global conversation, memory state, model,
agent, directory, tokens), dialogue settings tools
(`switch_model`, `switch_agent`, `change_directory`, `goal`, …
plus `muse_status`, `muse_settings`, `muse_memory`,
`muse_remember`, `muse_goals`), and a personal-assistant
instruction layer. All original slash commands stay available in
every frontend.

Memory: `MEMORY.md` / `USER.md` summaries are injected into
every muse turn. Lookup per file: `$OPENCODE_MUSE_MEMORY` /
`$OPENCODE_MUSE_USER`, `$OPENCODE_MUSE_HOME`,
`~/.config/opencode/muse/`, `~/`, `~/.config/opencode/`, then
the working directory. `/muse-remember <note>` (or telling muse
to remember) appends to the found `MEMORY.md`, creating
`~/.config/opencode/muse/MEMORY.md` if none exists.

Muse commands (muse frontend; status/memory/remember/help also
work in the opencode TUI):

```
/muse-mode            enter muse frontend
/muse-status          global conversation, model, goal, memory state
/muse-memory          MEMORY/USER summaries and paths
/muse-remember <txt>  save a note to MEMORY.md
/muse-goals           current goal/commitment
/muse-settings        current settings (change them by dialogue)
/muse-help            muse help
/muse-model <name>    switch model    /muse-agent <name>
/muse-cd <path>       switch directory
/muse-clear           archive + restart the same global conversation
/opencode             back to the original TUI
```

## Install

```bash
mkdir -p ~/.config/opencode/plugin
tar xzf muse-mode-plugin-<version>-linux-x64.tgz -C ~/.config/opencode/plugin
chmod +x ~/.config/opencode/plugin/muse-mode/server ~/.config/opencode/plugin/muse-mode/tui ~/.config/opencode/plugin/muse-mode/frontend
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
