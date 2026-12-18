# layout-markers (ococ TUI plugin demo)

Shows 9 colored layout markers via TUI slot composition:

- Top: `LT` (left-top), `MT` (middle-top), `RT` (right-top)
- Middle: `ML` (middle-left), `CENTER`, `MR` (middle-right)
- Bottom: `LB` (left-bottom), `MB` (middle-bottom), `RB` (right-bottom)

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

## Notes

- Uses slot text composition (`prepend:app`, `append:app`, `prepend:session.composer.top`, `prepend:home.footer`).
- Aligns using real terminal width (`stty`/`tput` on `/dev/tty`) because host slot width may be narrower (e.g. sidebar width).
- TUI plugin slots are text-based (no absolute screen-coordinate overlay), so the middle row is anchored to the nearest middle slot.
