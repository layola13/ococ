# Lite builds (lite16 / lite10)

Lite is the low-memory build tier (`release/build.sh --mem 16|10`,
branches `lite-split-16M` / `lite-split-10M`). Same session DB
format and free-model prompt shape as the full build; cut
subsystems fail loudly with `opencode lite: ... is not included
in this lite build` instead of silently pretending to work.

## No plugins in lite (user order, 2027-01-02)

**Lite versions carry no plugins at all** — every tier, every
platform:

- No plugin host is loaded: configured or discovered server/TUI
  plugins are never planned, installed, spawned or merged, and
  plugin frontends/renderers are never discovered. Configured
  plugin entries are announced once at load
  (`opencode lite: plugins is not included in this lite build`).
- Plugin residue in a shared config directory (installed by
  `install.sh` for the full build, which shares the same HOME)
  is ignored by lite binaries; it is not deleted.
- `opencode plugin list` shows no external plugins;
  `plugin add|check|update|remove` fail with the lite
  unavailable message. Only builtin UI feature rows remain.
- Lite release archives contain no plugin payload.
  `release/check_release_assets.sh` asserts this in directory
  mode: every `*lite16m*` / `*lite10m*` archive is opened and
  any plugin-shaped entry fails the gate.
- `install.sh` installs plugins only for the full build
  (`opencode`/`ococ`/`cxu`); the lite binaries it installs
  (`ococ16`/`ococ10`) never load them.

Use the full build for plugins (cxu, swarm, savm-safe, ...).

## No catalog download by default (user order, 2027-01-02)

Lite never downloads/refreshes the models.dev catalog in the
background by default: the bundled `catalog.bin` snapshot and any
existing cache serve the catalog. A refresh transient (+40 MB,
60 s delayed) spiked lite16 idle RSS from 28 MB to 83 MB.
`OPENCODE_MODELS_FETCH=1` opts back in;
`OPENCODE_DISABLE_MODELS_FETCH=1` still forces it off.
