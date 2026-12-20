# codex-skin plugin for opencode-fast (ococ)

An independent plugin (not part of the main program): it ships as
its own tarball, `codex-skin-plugin-<version>-linux-x64.tgz`,
containing the `server` and `tui` executables plus sources.

It adds two slash commands:

- `/codex-skin` — switch the whole TUI to the Codex CLI
  layout: session header (`>_ Muse`, directory, model),
  transcript cells (user `›`, assistant/tool `•`), composer
  (`›` prompt, "Ask Codex to do anything" placeholder),
  footer (`? for shortcuts` + model · directory), Working
  status line, and the Codex theme (blue accent `#3b82f6`).
  Same session, same slash commands. `/opencode` (or
  `/codex-skin` again, or `/codex-off`) switches back to the
  original opencode frontend.
- `/codex-prompt` — toggle Codex-style prompt assembly: the
  system prompt is replaced with the Codex prompt (adapted from
  openai/codex, Apache-2.0, see `NOTICE`) and tool descriptions
  are rewritten in Codex style, mapped to this host's tool names.
  Takes effect on the next turn.

Toggle state lives in `~/.config/opencode/codex-skin.json`
(`{"skin":bool,"prompt":bool}`), shared by the plugin's server
and tui processes. Both toggles default to off; installing the
plugin changes nothing until you run the slash commands.

Note: whether a given model/provider accepts the Codex prompt is
up to that provider. Free models may behave differently or
reject requests; toggling `/codex-prompt` off restores the
original assembly immediately.

## Install

Download the plugin tarball from the release page (separate from
the main program assets), then:

```bash
mkdir -p ~/.config/opencode/plugin
tar xzf codex-skin-plugin-<version>-linux-x64.tgz -C ~/.config/opencode/plugin
ls ~/.config/opencode/plugin/codex-skin   # server  tui  frontend  README.md  ...
chmod +x ~/.config/opencode/plugin/codex-skin/server \
         ~/.config/opencode/plugin/codex-skin/tui \
         ~/.config/opencode/plugin/codex-skin/frontend
```

Project-local install works the same way into
`<project>/.opencode/plugin/` instead of the global config dir.

From source (inside the ococ repo):

```bash
cd plugins/codex-skin && ./build.sh
mkdir -p ~/.config/opencode/plugin
cp -r ../codex-skin ~/.config/opencode/plugin/
```

## Activate

Restart opencode-fast (plugins load at startup), then in the TUI:

```
/codex-skin     # enter the Codex CLI layout
/opencode       # back to the original opencode frontend
/codex-prompt   # Codex prompt assembly on; run again to restore
```

Verify it loaded: `opencode plugin list` shows `codex-skin`, and
the sidebar shows the `codex-skin: /codex-skin /codex-prompt`
slot line.

## Disable

Any of these, in increasing strength:

1. Switch back with `/opencode` (or `/codex-off` in the TUI)
   and toggle `/codex-prompt` off. The plugin stays installed
   but inert.
2. Disable the plugin in the TUI plugins dialog (it stops
   loading its hooks/commands), or remove/rename its directory
   so discovery skips it:

   ```bash
   mv ~/.config/opencode/plugin/codex-skin \
      ~/.config/opencode/plugin/codex-skin.disabled
   ```

   Restart opencode-fast. Rename back to re-enable.

## Uninstall

```bash
rm -rf ~/.config/opencode/plugin/codex-skin
rm -f ~/.config/opencode/codex-skin.json
```

Restart opencode-fast. No other files are touched; the main
program has no codex-specific logic to remove.

## How it works

- Server part (`server`): registers a `session/context` plugin
  hook. While the prompt toggle is on, it replaces the assembled
  system parts and rewrites tool descriptions in the context
  event; the host applies description overrides to the request.
- TUI part (`tui`): registers the slash commands.
  `/codex-skin` answers with a `dispatch_result` mode request
  (`"codex"`) plus a `layout.frontend` descriptor (header,
  transcript prefixes, composer, footer, working label) and a
  theme request; the host re-enters the waterfall frontend on
  the same session and renders it through the descriptor.
  `/codex-off` restores the previous theme and returns to the
  original frontend.
- Both parts are plain NDJSON plugin processes (see
  `docs/PLUGIN-OCAML.md`); the host only gained generic hooks
  (`session/context` wiring, tool-description overrides, plugin
  theme/mode/layout-descriptor requests).

License: prompt/theme material adapted from openai/codex under
Apache-2.0; see `NOTICE`.
