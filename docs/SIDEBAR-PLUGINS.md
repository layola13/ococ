# Sidebar plugin area

The right sidebar blank area is open to all plugins through the
generic `sidebar.content` slot (append/prepend/replace claims,
plugin SDK `slots` + `set_slot_texts_provider`). Built-in sections
(Context/token, Todo, MCP/LSP, models) keep their place; plugin
sections append below, scroll with the sidebar, and hide with it
on narrow terminals.

## Flex / priority

Sections share the scrollbox; each plugin caps its rows
(swarm 8 + "+N more", relay 6) so one plugin cannot starve the
others, and swarm orders its own rows running-first so the cap
never hides running work. The swarm section can collapse to
its header row (toggle in the /swarm panel).

## Configuration

`sidebar.json` in the opencode config dir (unified resolution:
`OPENCODE_CONFIG_DIR`, else `$XDG_CONFIG_HOME/opencode`, else on
Windows `%APPDATA%\opencode`, else `~/.config/opencode`):

```json
{ "plugins": ["swarm", "cxu-relay", "cxu-lang", "todo", "token"] }
```

Absent file = defaults (swarm, cxu-relay and cxu-lang shown when
they have content, plus built-in todo/token). Listing plugins
selects which plugin sections show (swarm, cxu-relay and
cxu-lang read the list and hide when omitted -- the example
above lists cxu-lang so it stays visible); list order is the
display order of the plugin append sections (the host reorders
append `sidebar.content` claims to match; unlisted sections go
last). Built-in todo/token keep their place above plugin
sections regardless of list position. Fewer slash commands:
sections are interactive in place -- clicking the Swarm header
opens /swarm, Relay opens /cxu-replay; the swarm collapse and
move up/down toggles live in the /swarm panel.

## SDK declaration

```ocaml
slots = [ "append:sidebar.content" ];
set_slot_texts_provider (fun () ->
  [ ("append", "sidebar.content", "MyPlugin ▼\n  row") ])
```

Header convention: bold name + ▼/▶ + live count; running rows
carry a spinner glyph refreshed on the slot tick.
