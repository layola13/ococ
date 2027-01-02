# repomap plugin

Ranked structural map of the current repository, as an
independent ococ plugin (user 2027-01-02: reference
Twigpine/openclaude, plugin-ize what is worth it — idea-level
reference only, independent OCaml implementation; that repo's
base is proprietary Claude Code derived code, see
`~/workspace/lion-relay/openclaude-assessment-2027-01-02.md`).

How it works: enumerate source files (`git ls-files --cached
--others --exclude-standard`, directory-walk fallback outside
git), extract definition signatures per file (OCaml, TS/JS,
Python, Go, Rust, Java, C/C++, Ruby, PHP, Swift, Kotlin,
Scala, Haskell, Lua, shell), build a cross-file reference
graph (edge A→B when A mentions a symbol defined in B,
weighted by mention count × IDF of the symbol, split across
definers), rank files with PageRank (damping 0.85, focus
boost via teleport personalization), and render the top of
the ranking inside a token budget. Parse results cache under
`<config>/repomap-cache/` keyed by root, reused only when
mtime+size match. Caps: 6000 files ranked, 512 KiB read per
file; over-cap files are counted and reported, never silently
dropped. Vendored paths (vendor/, third_party/, node_modules/)
are scaled to 2% and test paths to 25% of their PageRank score
so a vendored utility library does not top the map; an
explicit --focus on the path/symbol exempts it. Signatures
are line-extracted (no tree-sitter), so a
definition-shaped line in a comment/string can appear; the
map says "signatures only" and bodies are still read with the
normal tools.

**No auto-injection.** Unlike the reference feature, the map
is never prepended to the system context: ococ free models
must keep their system prompt shape byte-stable. The model
gets the map by calling the tool; the user gets it from the
panel (view/export/copy).

## Commands

- `/repomap` — TUI panel: ranked files (score + signature
  count, top 100 with signatures), Enter shows a file's
  signatures; action rows export `.repomap.md` into the repo
  root, copy the map to the clipboard
  (wl-copy/xclip/xsel/pbcopy/clip.exe), set the token budget
  (persisted), focus a path prefix or a symbol (empty clears),
  show cache/build stats, invalidate the cache and rebuild,
  toggle off. Building runs behind a loading dialog; Esc
  cancels the wait.
- `/repomap --tokens 4096` — panel with a one-off budget
  (256–16384, validated; `--tokens=4096` also works).
- `/repomap --focus src/tools/ --focus-symbols buildTool` —
  boost paths / symbol-defining files in the ranking
  (repeatable).
- `/repomap --stats` — cache/build stats only.
- `/repomap --invalidate` — clear this root's parse cache,
  then open the panel rebuilt.
- `/repomap on|off|status` — master switch (default on) and
  state. Off: no 🗺 indicator, the model tool refuses with an
  explicit message, the panel explains instead of opening.

Unknown arguments are reported with usage, never ignored.

## Model tool

`repomap` (direct tool, normal whole-tool permission):
`{tokens?, focus?: string[], focusSymbols?: string[],
stats?, invalidate?, root?}` returns the rendered map (or
stats) plus metadata (root, files, parsed/cached counts,
elapsed ms, estimated tokens).

## Indicator / i18n / lazy loading

While on, a 🗺 indicator sits in the prompt footer, declared
with its meaning for `/icon-mean`, click opens `/repomap`.
Panel text follows the cxu-lang language choice
(`OPENCODE_LOCALE` override, else `cxu-lang.json`): en / zh /
zh-TW / ja tables, other locales fall back to English. The
plugin processes are lazy-loaded by the host behind the first
frame like every ococ plugin; nothing scans at startup.

## Install / activate / disable / uninstall

Install: unpack the release tarball
(`repomap-plugin-<version>-<platform>.tgz`, built by
`package.sh <version> [platform]`) into the plugin directory
so it lands as `<config>/plugin/repomap/{server,tui,…}`
(`<config>` = `$OPENCODE_CONFIG_DIR`, else
`$XDG_CONFIG_HOME/opencode`, else `~/.config/opencode`).
From source: `./build.sh` in this directory, then copy
`server` + `tui` (`.exe` on Windows) the same way.

Activate: restart ococ (or start it) — the plugin loads
behind the first frame; `/repomap status` shows state,
`/repomap on` enables if it was off. Config lives in
`<config>/repomap.json` (`{"enabled":bool,"tokens":int}`,
override path with `REPOMAP_CONFIG`; root override for
tests/scripts with `REPOMAP_ROOT`).

Disable: `/repomap off` (immediate, persisted), or remove the
plugin directory. Lite (lite16/lite10) has no plugin host, so
the plugin simply does not load there.

Uninstall: delete `<config>/plugin/repomap/`, plus optionally
`<config>/repomap.json` and `<config>/repomap-cache/`, and
any exported `.repomap.md` in your repos. Nothing else is
touched; no autostart, no resident process, no network.
