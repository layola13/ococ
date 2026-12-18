# layout-markers (ococ TUI plugin demo)

Shows 9 colored layout markers via ococ TUI slot composition:

- Top: `LT` (left-top), `MT` (middle-top), `RT` (right-top)
- Middle: `ML` (middle-left), `CENTER`, `MR` (middle-right)
- Bottom: `LB` (left-bottom), `MB` (middle-bottom), `RB` (right-bottom)

## Files

- `tui.ml` - OCaml TUI plugin source (NDJSON `ready/slot_render/dispatch/cleanup`)

## Install (local)

```bash
mkdir -p ~/.config/opencode/plugin/layout-markers
cp plugins/demos/layout-markers/tui.ml /tmp/layout_markers_tui.ml
cp lib/json.ml /tmp/json.ml
cd /tmp
ocamlopt -I +str -thread -c json.ml
ocamlopt -I +str -thread -c layout_markers_tui.ml
ocamlopt -I +str -thread str.cmxa unix.cmxa threads/threads.cmxa json.cmx layout_markers_tui.cmx -o ~/.config/opencode/plugin/layout-markers/tui
chmod +x ~/.config/opencode/plugin/layout-markers/tui
```

Restart ococ TUI after installing.

## How it works

- Declares slot claims: `prepend:app`, `append:app`, `prepend:session.composer.top`, `prepend:home.footer`.
- Renders one 3-column line per row (left/middle/right) with ANSI colors.
- Re-renders on `slot_render` using terminal width.
- Registers `/layout-markers` command to toggle markers on/off (dispatch returns updated `slotTexts`).

## Issues encountered (and fixes)

1. **Only `LT/LB` looked correct; middle/right markers were misplaced**
   - Cause: the plugin initially aligned using `slot_render.input.width` from host, but that width can be a local/sidebar width (not full terminal width).
   - Fix (plugin): ignore host width for full-row layout and use real tty width (`stty size </dev/tty`, fallback `tput cols`).

2. **Markers appeared late (~4s) / only after first real conversation completed**
   - Cause (ococ kernel): TUI plugins were loaded in startup background flow after catalog/deferred-plugin work; also idle loop only polled plugin slots when slot texts/panel already existed, so newly loaded slot texts could miss the first pickup and appear only after a later refresh (e.g. conversation completion).
   - Fix (ococ kernel, in this branch):
     - `lib/cli.ml`: fast-path scan/load local TUI plugin executables from `~/.config/opencode/plugin/*/tui` at startup and push startup data early (without waiting for catalog/MCP).
     - `lib/tui_wiring.ml`: always poll `on_plugin_slots` during idle tick and apply new slot texts/events immediately.

3. **"Center of screen" is approximate**
   - Cause: ococ TUI plugin API is slot-text composition (no absolute screen-coordinate overlay).
   - Result: top/bottom rows and left/middle/right alignment are exact by width; the vertical "middle" row is anchored to the nearest middle slot (`session.composer.top` / `home.footer`), not true pixel/row-center of the whole terminal.

## Verification

- Plugin protocol smoke test: responded to `slot_render` with `slot_render_result`.
- Runtime test: starting `./occ` (120x40 PTY) showed all 9 markers (`LT MT RT ML CENTER MR LB MB RB`) in ~0.58s on first screen (no conversation needed).
