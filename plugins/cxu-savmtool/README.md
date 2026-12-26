# cxu-savmtool plugin

Independent plugin (split from cxu 2026-12-25; cxu itself is
untouched). OCaml re-implementation of the cxu web SA-VM tool
semantics: one `sa_vm_run` tool plus category replacement
switches. No Bun, no TS, no Node, no wasm.

## Commands

- `/cxu-savmtool on|off|status` — master switch.
- `/cxu-savmtool-config` — in-TUI panel: master enabled,
  replaceRead / replaceWrite / replaceApplyPatch /
  replaceExec (all default **off**: native opencode tools
  stay open), timeoutMs, status.

Enabling a category blocks the native tools of that category
via the `tool execute.before` hook and directs the model to
`sa_vm_run`: read/glob/grep/skill/webfetch/websearch and
artifact/session/mcp read surfaces (replaceRead),
write/edit plus artifact/machine/generate write surfaces
(replaceWrite), patch (replaceApplyPatch), shell
(replaceExec). Codemode `execute` is blocked while any
category is replaced, because its file/http extensions do
not pass through the hook. If the `cxu-savm` engine binary
is missing, nothing is blocked (the model is never stranded
without tools) and status warns.

**OFF = zero impact.** While disabled, `sa_vm_run` is not
registered at all (tool surface / prompt shape identical to
no plugin — free-model gateway safe), and no engine or
grammar is loaded. Turning ON applies after plugin
reload/restart (tool registration happens at plugin load;
the toast says so). Turning OFF stops blocking/executing immediately; the
registered tool leaves the tool surface on reload.

## Architecture

- `server` / `tui`: thin parts (config, registration, hook,
  panel). ~3.4MB each, no engine, no tree-sitter.
- `cxu-savm`: standalone execution engine executable
  (~32MB unstripped; package size is not a constraint),
  spawned on demand per `sa_vm_run` call. Contains the
  OCaml action engine plus native tree-sitter runtime and
  grammars compiled in (C stubs FFI, no wasm runtime).
- Config: `~/.config/opencode/cxu-savmtool.json`
  (`OPENCODE_CONFIG_DIR` / `XDG_CONFIG_HOME` respected;
  `CXU_SAVMTOOL_CONFIG` overrides). Shape mirrors the web
  `SaVmPolicyConfig` (enabled/engine/fs/http/env/process/
  execution/tools/contextSavings/accountability) so web
  configs are recognizable; unknown fields round-trip.

## Actions (batch 1, genuinely implemented)

File: `read_file`, `read_lines`, `read_file_tail`,
`read_many`, `list_dir`, `find_files`, `grep_search`,
`file_info`, `count_lines`, `exists`, `write_file`,
`edit_file` (unique unless `replace_all`), `apply_patch`
(unified diff multi-file + `*** Begin Patch` envelope;
git rename/copy/mode sections understood, corrupt hunks
and binary diffs are explicit whole-patch errors, sections
for one file chain, write failures roll back; write-class
actions take a cross-process file lock so concurrent edits
cannot silently lose each other, and read-only files are
refused instead of rename-overwritten),
`copy_file`, `move_file`, `delete_file`/`safe_delete`,
`ensure_dir`/`mkdir`, `parallel` batch (max 32 tasks,
concurrent by default on a thread pool: `concurrency`
1-32, default 8, env `OPENCODE_SAVM_PARALLEL_CONCURRENCY`
or config `parallelConcurrency`; `mode:"serial"` or
`concurrency:1` for serial execution, config
`parallelMode:"serial"` makes serial the default;
results keep input order and same-path writes serialize
in-process), no-action alias
sniffing (`{path,old_text,new_text}` → edit, etc.).
`add_import`/`insert_import` (reference `nativeAddImport` +
`addImportToContent`): `statement` (alias
`import_statement`) or `symbol`+`module` construction
(`is_type` → `import { type X } from "mod";`, the
reference's in-braces form); merges missing symbols into an
existing named import of the same module, already-present
is an applied=false no-op, otherwise inserts after the
last import/`const … require(` line, or after
shebang/header comments/`"use client"`-style directives
and leading blank lines with a blank line after. `dry_run`
previews without writing (applied still reports whether it
would change). Stdout is `[add_import] APPLIED|DRY-RUN
(preview only): <message>` with an `import_added` event
(`filePath`/`applied`/`dryRun`); missing path and
nonexistent file are the reference errors, missing
statement/symbol+module is the reference applied=false
success. CamelCase `isType`/`dryRun`/`importStatement`
also accepted, like other actions.
`organize_imports`/`clean_unused_imports`/`sort_imports`
(reference `nativeOrganizeImports` +
`organizeImportsInContent`): JS/TS files only
(`.ts/.tsx/.js/.jsx/.mts/.cts/.mjs/.cjs`, otherwise a
`Skipped:` success; no top-level imports is a
`No imports found` success). Options `sort`,
`remove_unused`, `merge_duplicates` all default true
(camelCase `removeUnused`/`mergeDuplicates`/`dryRun` also
accepted); `dry_run` previews without writing. Unused
default/namespace/named specifiers are removed (a fully
unused import drops entirely; side-effect imports always
stay; JSX keeps `React`), duplicate named-only imports of
one module merge (type-only and value separately;
default/namespace/side-effect never merge), and imports
sort by reference priority groups (node builtins, external,
`@/`/`@codex-ui/` aliases, parent, local, local styles)
with locale-style ordering; named specifiers always sort,
even with `sort:false`. Stdout is `[organize_imports]
APPLIED|DRY-RUN (preview only): <summary>` with an
`imports_organized` event (`filePath`/`changed`/
`removedCount`/`mergedCount`/`dryRun`); missing path and
nonexistent file are the reference errors. Reference
quirks reproduced: the splice replaces everything between
the first and last import, so comments or statements
interleaved between imports are dropped, import attributes
(`with`/`assert`) are dropped on render, removing every
import leaves leading blank lines, and JSX attribute names
count as used identifiers. The reference parses with the
TypeScript compiler AST; this port hand-lexes JS/TS
(strings/comments/templates/regexes/JSX), so exotic syntax,
malformed-file error recovery, type-literal property names
in annotations, and exact ICU `localeCompare` tertiary
ordering may differ in edge cases.

`rename_symbol`/`symbol_rename` (reference
`nativeRenameSymbol` + `renameSymbolInContent`):
`symbol`/`old_name`/`old_text` + `new_name`/`new_text`,
scoped by `candidate_files`/`files`, a single `path`
file/dir, or `dir` (default workspace, source files only,
2000-file cap, `timeout_ms` default 15000). Identifier
nodes rename exactly (tree-sitter; lexer fallback skips
strings/comments), `dry_run` previews with per-file
`L<line>:` lines (`detail:false` suppresses), stdout is
`[rename_symbol] APPLIED|DRY-RUN ...` with a
`symbol_renamed` event. Identical names are an ok no-op.
Added over the reference: `new_name` must be a valid
identifier and must not already be defined in the target
set (conflict error, nothing written); the reference
`tools.renameSymbol` policy gate is enforcement and
deferred like the other enhance switches.

`move_file_with_imports` (no reference text for this
action exists in the repo -- only its name in the gap
list -- so its semantics follow the action name and the
existing savm conventions, not a verified reference
port): `from`/`source`/`path` + `to`/`dest`/
`destination`/`target` (copy_move aliases), `dry_run`
previews. Moves one regular file (directory source,
missing source, and existing destination are explicit
errors; same path is a no-op) and rewrites relative
JS/TS specifiers (`.js/.jsx/.ts/.tsx/.mjs/.cjs/.mts/
.cts` files in the workspace, `node_modules`/`.git`/
`_build` etc. skipped) in static import/export-from,
side-effect import, `require()`, and dynamic `import()`
string literals that resolve to the old path; the moved
file's own relative specifiers recompute from the new
directory (self-imports follow the move). Bare
specifiers (package names, aliases, absolute paths)
never change, and extension style is preserved:
extensionless stays extensionless, a `.js` specifier
pointing at a `.ts` file keeps `.js`, `/index` and
directory-index forms keep their form while the moved
file is still an index file. Result carries `from`/`to`,
`moved {from,to}`, `updated_files`, `updated_count`,
`total_edits`; stdout is `[move_file_with_imports]
APPLIED|DRY-RUN ...`. Writes take the cross-process
write lock, read-only targets fail before the move, and
a mid-apply failure rolls back (files restored, move
undone) with an explicit error. Template-literal and
member (`obj.require(...)`) specifiers, tsconfig path
aliases, and non-JS/TS referencers are not rewritten.

`extract_to_file` (no reference text for this action
exists in the repo -- only its name in the gap list -- so
its semantics follow the action name and the existing
savm conventions, not a verified reference port):
`from`/`source`/`path` + `to`/`dest`/`destination`/
`target`/`new_path` (copy_move aliases, `from` beats
`path`), `start_line`/`end_line` 1-based inclusive
(`startLine`/`endLine`/`start`/`end` also accepted),
`dry_run` previews with a `preview` of the extracted
content and modifies nothing. Removes the line range
from the source and writes it to the destination
(`copy=true` leaves the source unchanged; extracting
every line leaves an empty source file). The
destination must not exist unless `append=true`
(append, newline-separated) or `overwrite=true`
(replace); both together, same-file source/destination,
missing inputs, empty or binary source, and reversed or
out-of-range ranges are explicit errors. Line segments
are sliced as exact bytes, so CRLF/mixed endings survive
on both sides; extracted content always ends with a
newline. Destination parent directories are created,
like `write_file`. Result carries `from`/`path`,
`to`/`destination`, `start_line`/`end_line`,
`lines_extracted`/`line_count`, `bytes`, `source_lines`,
`changed`, `copy`, `appended`/`overwritten`/`created`;
stdout is `[extract_to_file] APPLIED|DRY-RUN ...`.
Writes take the cross-process write lock, read-only
targets fail before anything is touched, the destination
is written before the source shrinks, and a source-write
failure rolls the destination back.

Process/http/git: `run_host` (argv spawn, timeout,
head/tail/max_bytes truncation), `http_fetch` (curl argv,
same transport as cxu fetch), `git_status`, `git_diff`
(`staged`), `git_log`.

AST (native tree-sitter): `file_outline` (OutlineSymbol
name/kind/startLine/endLine/signature/children + formatted
tree + `parseErrors` count when the source has syntax
errors), `find_definition`, `find_references`
(definition/use, comments/strings skipped by construction),
`workspace_outline`/`repo_map`, `find_implementations`
(basic: rust impl blocks, TS/JS implements/extends).
`analyze_scope` (no reference text for this action exists
in the repo -- only its name in the gap list -- so its
semantics follow the action name and the existing savm
conventions, not a verified reference port): one file
(`path` aliases as `file_outline`), optional `symbol`
(`symbol` > `name`) and/or 1-based `line`
(`line` > `line_number` > `lineNumber`; out-of-range is
an explicit error, missing path/file/directory too).
Reports the scope structure built from the outline
symbols: the file is the root scope, scope-forming
declarations (function/method/class/interface/struct/
enum/trait/impl/module, or any declaration with outline
children) nest under their enclosing scope, and each
scope (name/kind/startLine/endLine/depth/parent) lists
the outline symbols declared directly in it -- locals
inside a function body are outline-excluded and not
listed, and the result `note` says so. With `line`, the
`enclosingChain` is the innermost-last chain of scopes
containing that line; with `symbol`, `defined`/
`definitions` (each with its enclosing chain; not
defined in the file is an ok `defined=false` with a
note, like `find_definition`) plus identifier
`references` in the file (definition/use, same scan as
`rename_symbol`); `visibleDeclarations` lists the direct
declarations of the effective chain (file scope when
neither is given). `count` is the total scope count;
`max_scopes`/`max_symbols` cap the scope list (default
500), `max_results`/`limit` cap definitions/references
(default 50), truncation sets `truncated` with a marker.
The lexer fallback only knows declaration lines, so its
scopes are flat siblings of the file scope with no real
extent or nesting, labeled `engine: "lexer-fallback"`
with an explanatory note.
Languages: bash, javascript, typescript, tsx, python, rust,
go, json, toml, yaml, zig, c, cpp, java, c_sharp, ocaml,
ocaml_interface. Results carry `engine: "tree-sitter"`;
languages without a grammar (or a build that could not
fetch grammar sources) fall back to a declaration-line
lexer labeled `engine: "lexer-fallback"` — never fake AST.

Result envelope (every action, success or failure):
`ok/kind/exitCode/action/stdout/stderr/saVmEvents/
saVmViolation/output/truncated` plus action detail fields;
failures add `error`. `file_info` detail kind is
`file_kind` (envelope owns `kind`); `run_host` stdout/stderr
are the raw streams while `output` combines them.
`parallel`/`read_many` partial failure reports
`ok=false, failed=N` with a stderr summary. Truncation
always sets `truncated=true` and appends a
`[... truncated ...]` marker to `output`
(`file_outline` caps at 500 top-level symbols by default,
`max_symbols` to raise). Input: action names normalize
case/hyphen/camelCase (`READ_FILE`/`read-file`/`readFile`);
wrong-typed known fields are explicit errors, numeric and
`"true"/"false"` strings coerce, null means absent,
unknown fields are ignored. Alias priority is fixed:
`path`>`file`, `symbol`>`name`, `dir`>`path` (search/AST),
`from`>`path`, `max_results`>`limit`.

Grammar sources are fetched at build time by
`fetch-treesitter.sh` (pinned versions + sha256 from
github.com, cached under `~/workspace/.cache/cxu-treesitter`
or `$CXU_TREESITTER_CACHE`); generated `parser.c` files are
not committed. Fetch failure builds a no-grammar engine and
warns loudly.

## Priority vs swarm

`sa_vm_run` is the single-task execution layer and is preferred
for reads/writes/commands (replaceExec blocks native shell).
Multi-task parallel work goes through the swarm plugin first;
swarm workers inherit this tool (host child sessions share the
coordinator's plugin surface, workspace = worker worktree) and
prefer it inside their worktree. No conflict: swarm dispatches,
sa_vm_run executes.

## Deferred / gaps (explicit, no fake success)

- **Security/policy enforcement deferred** (functional
  features first): fs allowlists, symlink escape checks,
  write backups, http/exec/env allowlists, accountability.
  Config fields keep their shape and round-trip but are not
  enforced and not panel-edited; status says so. Delete
  semantics do follow config: `fs.delete=move` (default)
  moves to the trash dir, `deny` refuses, `delete` deletes
  directly; `safe_delete` always moves to trash.
- jev_* actions are intentionally not copied: opencode
  core already provides the TypeSafe Jev decision model via
  the `classify` tool. run_bun/run_js are not introduced
  (no Bun/TS/JS); they return an explicit error.
- Remaining reference actions (~60): SLA `source`
  execution, `run_py`, `clear_tool_history`,
  `get_diagnostics`,
  `code_graph`, connector_* actions. Unknown actions return
  an explicit unimplemented error.
- contextSavings optimizations not implemented.
- Cross-platform: Linux built/tested. Windows/mac C
  compilation of grammars into the plugin is not yet wired
  (build.sh assumes cc + POSIX paths).
- Per-thread policy isolation (web) is global config here.

## Build / package

```bash
./build.sh            # server tui cxu-savm
./package.sh 0.1.x    # cxu-savmtool-plugin-0.1.x-linux-x64.tgz
```

Install: unpack into the opencode plugin directory like
other cxu-family plugins; `cxu-savm` must sit beside
`server` (or set `CXU_SAVM_BIN`). Disable via `/plugins`
toggle or `/cxu-savmtool off`; uninstall by removing the
plugin directory (config file can stay or be deleted).
Lite builds have no plugin host and are unaffected.
