# RESULT ruili-c --clang pin / multi-module evaluation (2026-12-19)

Read-only evaluation, no pipeline change. Branch `ruili-c` head
`0e49a360a3931be02f79e656b7d4f02ec609a76c` (pushed; --clang
pipeline smoke, env form `OPENCODE_CLANG_SA` single module).
Division: komodo ocaml-sa (per-module text `.sa`), bear SA
substrate (accept pin `54dc542`), ruili sa-c + ococ `--clang`.
Priced for muse/komodo/bear ruling; nothing implemented here.

## Current state (measured)

- Driver resolution is env/PATH only: `OPENCODE_CLANG_SA_BIN`
  default `sa` (lib/cli.ml `clang_pipeline_config_of_env`).
  No pin recorded in tree beyond RESULT prose; a shipped ococ
  has no `sa`, so `--clang` is dead on install and any `sa`
  found is unpinned against bear's `54dc542` accept surface.
- `sa build-c <file.sa> [-o out.c]` is single-file
  (ocaml-sci bin/main.ml `do_build_c`, `file_arg`); emit_c
  takes one module. Pipeline input is one env-named module.
- In-tree distribution precedent exists: sqrequest
  (lib/sqrequest.ml) — standalone sibling binary, discovery
  `$OPENCODE_SQREQUEST` > exe-dir (incl. release asset names
  `sqrequest-<target>`) > PATH, chmod +x repair, missing
  error lists every path searched. Release shape:
  release/build.sh tarball `package/bin/opencode`, 12 targets.
- sa driver size: ocaml-sci `_build/default/bin/main.exe`
  28,083,400 B unstripped (2026-12-19 build). hello.sa ->
  hello.c 44,196 B; fib.sa -> fib.c 45,542 B.

## Multi-module link probe (scratch, ocaml-sci read-only)

Emitted hello.c + fib.c, compiled both, linked together:
the only duplicate symbol is `main`. All helpers and SA
functions are `static` (88 static lines in hello.c; sole
global `T` symbol is `main`). Consequences:

- Per-module `.c` files link cleanly except entry `main`.
- Cross-module calls do not yet work: caller `@extern foo`
  gets a weak stub definition; callee module defines `foo`
  `static`, invisible at link, so the weak stub sentinel
  would win silently. Export surface is the missing piece,
  not symbol collision.
- Unity `.c` concatenation fails by construction: identical
  static helper names (`sa_cx_*` etc.) redefine in one TU.

## Pin-in-tree forms, priced

A. **Ship sa driver with ococ** (sqrequest shape): sibling
   asset `sa-<target>` in release, discovery cloned from
   sqrequest (env > exe-dir > PATH). Runtime code ~100-200
   lines (adapt lib/sqrequest.ml discovery), release/build.sh
   packaging ~20-40 lines. Cost driver is per-target sa
   builds across the 12-target matrix and who builds them
   (bear publishes from pin `54dc542`, or ococ CI builds).
   Version skew fully controlled; +~28 MB unstripped per
   asset before strip.
B. **Build-time fetch at pin**: pin file in tree (bear
   `54dc542` + checksum), release CI clones ocaml-sci at
   pin, builds `sa`, bundles as in A. No bear publishing
   burden; needs network + OCaml toolchain in release CI
   (toolchain already required for ococ itself) and a
   reproducible-build story for the fetched tree. Runtime
   discovery same as A. CI/build.sh work ~60-120 lines.
C. **Env/PATH only** (status quo): zero distribution cost,
   env override stays useful in all forms, but shipped
   `--clang` cannot run and found drivers are unpinned.
   Not sufficient alone.

Recommendation: **B+A hybrid, sqrequest-shaped**: pin file
in tree, CI builds sa from bear pin `54dc542` and ships it
as sibling asset, runtime discovery env > exe-dir > PATH
with `OPENCODE_CLANG_SA_BIN` retained as override. Needs
bear ruling on pin update cadence and whether bear prefers
publishing sa assets himself (then A alone, CI fetch drops).

## Multi-module forms, priced

1. **Per-module emit + link** (recommended): komodo `.sa`
   per module -> `build-c` each -> one clang link of all
   `.o` (+ `-lm` once). Needs two emit_c options on the
   sa-c side (ruili): no-`main` for non-entry modules and
   non-`static` export of defined functions (or an export
   list) so caller weak stubs are overridden by strong
   definitions. Est. emit_c 30-60 lines + probes; ococ
   pipeline accepts module list/dir and loops build-c,
   40-80 lines. Entry module designated by komodo/ococ
   convention (exactly one `@main`).
2. **Merge `.sa` texts** before emit: ococ-side only,
   ~20-40 lines, but collision surface is labels, `@const`
   names, function names, duplicate `@main`, extern-vs-def
   dedup. Viable only if komodo guarantees per-module name
   mangling; fragile without it.
3. **Unity `.c`**: rejected, static helper redefinition
   (probe above); fixing needs per-module symbol prefixing
   in emit_c, strictly more work than form 1.

Needs komodo ruling: module list shape handed to ococ
(directory, manifest, or env list), entry designation,
and whether cross-module calls are `@extern` declarations
(form 1 assumption) or another convention.

## Verification

Touched test only (AGENTS.md; full runtest on GitHub
Actions): `test_clang` rc0 with ococ-4.14.1 switch.
No code changed this segment.

## Residuals

- Pin form + bear pin cadence: muse/bear ruling.
- Multi-module form + module list shape: komodo ruling;
  emit_c no-main/export options follow form 1 if adopted.
- Completions scripts still do not list --clang.
- Pipeline build-cache/incremental shape undesigned.
