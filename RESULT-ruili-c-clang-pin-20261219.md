# RESULT ruili-c sa pin in tree + --clang completions (2026-12-19)

Eval B step 1. Branch `ruili-c` baseline
`76342b5314a4ebf04e1dd5103bdd31a32a420229` (pushed; pin /
multi-module evaluation). Division: komodo ocaml-sa, bear SA
substrate (accept pin `54dc542`), ruili sa-c + ococ `--clang`.

## Implemented

- `sa-pin.txt` at repo root: bear pin `54dc542` (short hash as
  issued; full hash to record when bear publishes it), repo
  `layola13/ocaml-sci`, branch `bear-ocaml-asm`, source and
  update-cadence notes (cadence pending bear ruling; update
  edits pin file + `Cli.clang_sa_pin` in one commit).
- Pipeline pin validation, minimal wiring: `clang_pipeline_run`
  probes `<sa_bin> --version` before emit and requires the
  `sa ocaml-sci ` version surface (driver reports no commit,
  measured in ocaml-sci bin/main.ml read-only, so this is a
  surface probe against the pin record, not a commit match).
  Missing/unrecognized driver is a loud Error naming pin
  `54dc542` and `sa-pin.txt`; `OPENCODE_CLANG_SA_BIN` env
  override retained and probed the same way.
- `--clang`/`--no-clang` listed in all four static completions
  scripts (bash/zsh/fish/powershell) as a root bool pair, shape
  like `--standalone`; `--wizard` remains unlisted as before
  (registered divergence from byte-for-byte v2.5.1 alignment,
  noted in lib/completions.ml header). Script lengths
  re-pinned in test_completions: bash 33194, zsh 22866,
  fish 55663, powershell 33849.

## Verification

- Fail-before checkpoint `f083a35`: test_clang probe
  (pin constant, version-surface predicate, completions
  contain `--clang`/`--no-clang` per shell) fails compile,
  `Unbound value Cli.clang_sa_pin`.
- Pass-after, touched tests only (AGENTS.md; full runtest on
  GitHub Actions), ococ-4.14.1 switch: `test_clang ok`,
  `test_completions ok`, rc0. Fake sa driver in test_clang now
  answers `--version` with the ocaml-sci surface; bad-driver
  arm still loud Error containing `emit_c`.
- Manual: `main.exe --completions <shell>` lists `--clang`
  in all four shells (grep counts bash 2, zsh 2, fish 1,
  powershell 1 for `--clang` lines; `--no-clang` asserted in
  test_clang).

## komodo .sa spec received (relay 67759)

Single-file SA text is the settled shape for the C line:
`ocaml-sa compile.sh --project DIR` emits one `.sa` beside
the output (separate `.units` is a compile-performance stage,
not C line). Header comments mark source/representation,
then all `@extern` declarations with full signatures, then
`@const utf8`, then function bodies (single function
<= 2000 lines, frontend-split). Runtime, vendored 4.14.1
stdlib and DCE are in-file; self-contained except `@extern`
surface, which emit_c must implement or loudly reject.
Next segment's real pipeline sample: `hello.sa` (11856
lines, 24 externs: memmove, memset, mmap, mprotect,
sys_argc, sys_argv, sys_exit, sa_ family env/fd/io/errno/
modstate/signal/fs/thr/time), with `hello-externs.txt` and
`INTERFACE.md`, all in
`komodo-evidence/ruili-c-interface-2026-12-19/` (read-only
reference; signatures per hello.sa header, not guessed C
side). Acceptance order: hello.sa emit_c -> C -> clang runs
matching ASM output, then ococ 0.1.48 (`ab1e441`) full `.sa`
+ conformance diff, readings with version. Full 0.1.48
extern list still owed by komodo.

## Residuals

- Eval B rest: release CI builds sa at pin + sibling asset
  shipping + runtime discovery env > exe-dir > PATH
  (sqrequest shape); bear pin cadence/full hash ruling.
- Multi-module form + module list shape: komodo ruling
  (single-file shape now settled per 67759; multi-module
  deferred).
- hello.sa 24-extern emit_c collision: next segment.
- Pipeline build-cache/incremental shape undesigned.
