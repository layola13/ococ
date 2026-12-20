# split-view plugin for opencode-fast (ococ)

An independent plugin (not part of the main program): it ships
as its own tarball, `split-view-plugin-<version>-linux-x64.tgz`,
containing the `server` and `tui` executables plus sources.

It adds a split view: two sessions side by side in one
terminal. The live pane owns the composer; the other pane is a
live view of the second session — its transcript tail keeps
refreshing while it works (streaming output, tool activity,
queued prompts), with a `Working…` spinner and elapsed time
while it is busy, including turns driven from another
terminal. Click the other pane (or run `/splitview focus`) to
swap focus — the other session becomes live and the outgoing
one becomes the other pane, still working in view, so both
sessions stay editable and neither freezes at the swap. You
can start a long turn in one pane, swap, and keep typing in
the other while watching the first finish.

Open it either way:

- Right-click a session tab (or anywhere on the session
  surface) and choose **Split right / Split left / Split up /
  Split down** from the context menu. The menu also carries
  **Focus other pane** and **Close split**.
- Slash commands (namespaced, no clash with built-ins):
  `/splitview` toggles the split on/off, or
  `/splitview left|right|up|down|focus`; `/opencode` switches
  back to the original single-pane opencode layout at any
  time.

Splitting keeps the current session in the other pane and
starts a fresh session in the live pane. Re-running a split
direction while already split only changes the direction.
Switching tabs onto the other session swaps the pane the
same way focus does; drafts, scroll position, and in-flight
output survive every swap. While the live pane itself is
busy, click the other pane to swap immediately (a typed
`/splitview focus` applies when the live turn settles).
Dialogs and panels render full-screen over the split, as
usual.

## Install

Download the plugin tarball from the release page (separate
from the main program assets), then:

```bash
mkdir -p ~/.config/opencode/plugin
tar xzf split-view-plugin-<version>-linux-x64.tgz -C ~/.config/opencode/plugin
ls ~/.config/opencode/plugin/split-view   # server  tui  README.md  ...
chmod +x ~/.config/opencode/plugin/split-view/server \
         ~/.config/opencode/plugin/split-view/tui
```

Project-local install works the same way into
`<project>/.opencode/plugin/` instead of the global config dir.

From source (inside the ococ repo):

```bash
cd plugins/split-view && ./build.sh
mkdir -p ~/.config/opencode/plugin
cp -r ../split-view ~/.config/opencode/plugin/
```

## Activate

Restart opencode-fast (plugins load at startup), then either
right-click a session tab and pick a Split entry, or type:

```
/splitview        # toggle split on/off
/splitview right  # or left / up / down
/splitview focus  # swap pane focus (or click the other pane)
/opencode         # back to original single-pane opencode
```

Verify it loaded: `opencode plugin list` shows `split-view`,
and the sidebar shows the `split-view: /splitview ...` slot line.

## Disable

Any of these, in increasing strength:

1. Close the split (`/opencode`, `/splitview` toggle, or the context menu) and
   simply don't open it again. The plugin stays installed but
   inert.
2. Disable the plugin in the TUI plugins dialog (it stops
   loading its commands and menu entries), or remove/rename
   its directory so discovery skips it:

   ```bash
   mv ~/.config/opencode/plugin/split-view \
      ~/.config/opencode/plugin/split-view.disabled
   ```

   Restart opencode-fast. Rename back to re-enable.

## Uninstall

```bash
rm -rf ~/.config/opencode/plugin/split-view
```

Restart opencode-fast. No other files are touched; the main
program has no split-view-specific logic to remove (only the
generic plugin context-menu and layout hooks).

## How it works

- TUI part (`tui`): registers the `/splitview` and `/opencode` slash commands and
  context-menu entries (`contextMenu` in the plugin ready
  line). Each command answers with a generic layout request
  in `dispatch_result`: `{"layout": {"split":
  "left|right|up|down|focus|close"}}`.
- The host applies layout requests generically: it renders
  the second session pane and keeps it live (refresh on the
  other session's stream events and on the tick; store
  reload for turns driven by another terminal), routes pane
  clicks to focus swaps through ordinary session activation,
  and appends plugin context-menu entries to the tab
  right-click menu. See `docs/PLUGIN-OCAML.md`.
- Server part (`server`): no hooks; present so plugin
  discovery sees a complete plugin directory.
