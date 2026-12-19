# RESULT ruili-c --clang pipeline smoke (2026-12-19)

Branch `ruili-c`, baseline `58e8ac1b190edf918f0a1dbb5ea34e24f28e4e9e`
(--clang compile-time target flag, pushed). Division: komodo
ocaml-sa (per-module text `.sa`), bear SA substrate (pin
`54dc542`), ruili sa-c. Version untouched (0.1.59 tree; stable
acceptance pins 0.1.24/0.1.48 not chased).

## Pipeline shape

No new flags. Env form per the OPENCODE_* convention, active
only under `--clang` at startup (`clang_start` in lib/cli.ml):

- `OPENCODE_CLANG_SA` — `.sa` input path (komodo output).
  Unset/empty: no pipeline, previous marker-only behavior.
- `OPENCODE_CLANG_SA_BIN` — sa driver, default `sa`.
- `OPENCODE_CLANG_CC` — C compiler, default `clang` when on
  PATH else `cc`.
- `OPENCODE_CLANG_OUT` — exe path, default input path without
  extension.

Chain (`Cli.clang_pipeline_run`, config via
`Cli.clang_pipeline_config_of_env`):

    <sa_bin> build-c <input.sa> -o <input.c>
    <cc> -std=c99 -O2 <input.c> -o <out> -lm
    <out>            (smoke run, stdout captured)

emit_c call shape evaluated read-only from ocaml-sci:
`sa build-c <file.sa> [-o out.c]` (bin/main.ml do_build_c,
Emit_c.emit_c). `-lm` per the generated-C link note. Success
prints one stderr marker
`opencode: --clang pipeline ok sa=.. c=.. exe=.. run_rc=.. stdout=<first line>`;
stdout of ococ itself untouched. Any step failure (emit rc,
cc rc, run rc, spawn 127) is loud: stderr marker + exit 1,
never a silent fallback.

## Verification

Build with the local ococ-4.14.1 switch (5.3.0 cannot build
this tree, see previous RESULT): `dune build bin/main.exe
test/test_clang.exe test/test_cli.exe test/test_run_cmd.exe
test/test_completions.exe` 11.5s, main.exe 43,399,632 B.

Fail-before checkpoint `70ccb66`: extended test_clang fails to
build, `Unbound value Cli.clang_pipeline_config_of_env`.
Implementation `8283b99` (lib/cli.ml +131/-1).

Touched tests only (AGENTS.md; full runtest on GitHub Actions):
test_clang rc0 (config defaults/overrides, fake sa driver
emitting known C + real cc compile + exe run stdout asserted,
failing emit step is a loud Error), test_cli rc0,
test_run_cmd rc0, test_completions rc0.

Real smoke: ocaml-sci `examples/hello.sa` copied read-only to
scratch as komodo-output stand-in (ocaml-sci tree untouched,
parallel worker there), sa driver binary copied to scratch
(built 2026-12-19 08:46, emit_c ruili-c). Manual chain first:
build-c -> clang -std=c99 -O2 -lm -> `hello, saasm` rc0.
Then through ococ:
`OPENCODE_CLANG_SA=.../hello.sa OPENCODE_CLANG_SA_BIN=.../sa-bin
main.exe --clang --version` -> stderr pipeline-ok marker with
`run_rc=0 stdout=hello, saasm`, stdout `opencode v2.5.1`, rc0,
hello.c 44,196 B and hello exe produced. No-env regression
`--clang --version` rc0 marker only. Loud failure:
`OPENCODE_CLANG_SA_BIN=/nonexistent/sa` -> pipeline-failed
marker rc=127, exit 1.

## Residuals

- Real komodo `.sa` output not yet wired: input is env-named
  single module; multi-module link shape waits on komodo.
- sa driver resolution is env/PATH only; pinning bear
  `54dc542` accept surface into the tree is a later segment.
- Completions scripts still do not list --clang (prior
  residual, unchanged).
- Pipeline runs at every --clang startup when env is set;
  build-cache/incremental shape not designed yet.
