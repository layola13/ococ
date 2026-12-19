# RESULT ruili-c --clang (2026-12-19)

Branch `ruili-c` from main `9bf8f23` (0.1.59, version untouched;
stable acceptance pins 0.1.24/0.1.48 per muse broadcast, not chased).

## Division of labor / interface spec (bear relay 67701)

- komodo: ocaml-sa frontend, produces per-module text `.sa`.
- bear: SA substrate; accept pin bear `54dc542`.
- ruili: sa-c + ococ `--clang`.
- Spec: emit_c consumes the same `.sa` text and produces `.c`
  for clang; no separate dialect. `--clang` is a compile-time
  target selection, not a runtime mode. This segment lands the
  flag and its plumbing only; it does not wait on komodo's `.sa`
  output and does not yet invoke emit_c/clang.

## Build environment

AGENTS.md build path is lion's opam 4.14.1 switch, absent here.
Local OCaml 5.3.0 cannot build this tree: `effect` is a keyword
in 5.x and the code uses it as an identifier (syntax errors in
lib/schema_contracts.ml, lib/server_gap.ml, lib/server_handlers.ml,
lib/server_seed.ml, lib/tool_task.ml). Installed a local
`ococ-4.14.1` opam switch (ocaml-base-compiler.4.14.1, dune
3.25.0, notty 0.2.3) under ~/workspace/tools/ocaml/opamroot and
built with it, matching the AGENTS.md compiler version.

Baseline (main 9bf8f23): `dune build bin/main.exe` 55.4s,
43,384,240 B. `--version` -> `opencode v2.5.1` rc0; `--help` rc0.
Fail-before: `--clang` -> root help + `ERROR Unrecognized flag:
--clang in command opencode`, rc1. Probe checkpoint bf0eb36
(test/test_clang.ml registered in test/dune; build fails with
`Unbound value Cli.clang_mode_of_args`).

## Change (dd45ef3)

- lib/cli.ml: `--clang` line in GLOBAL FLAGS help; added to
  `global_bool_flags` and `is_global_flag_token` (with
  `--no-clang`), so it parses before/after subcommands like
  `--wizard`/`--standalone`.
- `Cli.clang_mode` ref + `Cli.clang_mode_of_args`: pre-dispatch
  scan, last occurrence wins, `--` stops the scan,
  `--clang=true/false` inline form accepted.
- Entry wiring `clang_start` beside `print_logs_start`: sets
  `OPENCODE_CLANG=1` (child processes observe the target) and
  prints one stderr marker line
  `opencode: --clang compile-time target (sa-c emit_c -> C for clang)`;
  stdout untouched. Without the flag, `OPENCODE_CLANG=0`, no line.
- lib/run_cmd.ml: `--clang` in run bool canonicalization.

Not touched: static completion scripts (lib/completions.ml
mirrors upstream; `--wizard` is likewise absent from root
completions) — registered residual. No version bump.

## Verification (touched tests only, per AGENTS.md)

- test_clang rc0 (`test_clang ok`): help contains --clang,
  global set membership, scan semantics incl. --no-clang and `--`.
- test_cli rc0, test_run_cmd rc0, test_completions rc0.
- Binary: `--clang --version` -> marker on stderr,
  `opencode v2.5.1` on stdout, rc0; `--help` lists --clang;
  `--clang stats --help` rc0 with marker; `--clang --no-clang
  --version` rc0, no marker.
- Full `dune runtest` not run locally (AGENTS.md: GitHub Actions).

## Residuals

- emit_c/clang invocation behind --clang: next segment, needs
  komodo .sa output shape + bear pin 54dc542 accept surface.
- Completions scripts do not list --clang.
- Local 5.3.0 toolchain cannot build ococ (effect keyword);
  use the ococ-4.14.1 switch.
