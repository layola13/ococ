# RESULT ruili-c --clang sa driver discovery (2026-12-19)

Runtime half of pin-eval B+A (eval B remainder): sa driver
discovery cloned from sqrequest. Branch `ruili-c` baseline
`f9f2e6d0aac0bba17dee5a7dbe1fb1fdf9d9b945` (pushed;
build-cache A). Division: komodo ocaml-sa, bear SA
substrate (pin `54dc542`), ruili sa-c + ococ `--clang`.
CI sibling-asset half evaluated/registered only, no
workflow or release/build.sh change (muse/bear ruling).

## Implementation (lib/cli.ml)

- `clang_sa_discover ~getenv ~exe_dirs`: order
  `OPENCODE_CLANG_SA_BIN` env override (verbatim, probed
  loud downstream, retained) > exe-dir sibling > PATH.
  Sibling names `sa`, `sa-linux-x64`, `sa-linux-arm64`,
  `sa-darwin-x64`, `sa-darwin-arm64`, `sa.exe`, then any
  other `sa-*` (sorted), mirroring sqrequest candidate
  shape; exe dirs from `Sqrequest.search_dirs ()`
  (/proc/self/exe, executable_name, argv0), helpers
  `Sqrequest.executable` / `try_make_executable` /
  `path_dirs_of` reused, no duplicated discovery core.
- Chmod repair: a sibling that lost its exec bit is
  repaired before PATH is consulted, so the shipped
  pinned sibling beats an unpinned PATH `sa` (deliberate
  divergence from sqrequest's global second pass).
  PATH candidates get the same repair pass last.
- Nothing found: `None`, config falls back to bare `sa`;
  pin probe error now names the discovery order. Shipped
  `--clang` still needs the sibling asset itself (CI half
  below); discovery alone does not bundle a driver.

## CI sibling asset: evaluated, not implemented

- Current shape (read this segment): `.github/workflows/
  test.yml` (17 lines, main push + PR) builds
  `bin/main.exe sqrequest/sqrequest.exe` and runs full
  `dune runtest`; `release/build.sh` (269 lines) builds
  sqrequest in-tree and packages it as `bin/sqrequest`
  beside `bin/opencode` across the target matrix.
- sa differs from sqrequest: it is external (ocaml-sci,
  bear pin `54dc542`, ~28 MB unstripped measured in
  pin-eval), so packaging needs fetch-at-pin + build +
  bundle `sa-<target>` beside opencode, or bear-published
  assets dropped in. Priced in pin-eval: CI/build.sh
  ~60-120 lines plus per-target sa builds; runtime side
  is this segment (done).
- Registered for muse/bear ruling: who builds/publishes
  sa assets (bear from pin, or ococ CI fetch), pin update
  cadence, strip/size budget per asset. No workflow,
  build.sh, or version change made here.

## Verification (ococ-4.14.1 switch, touched test only)

- Fail-before checkpoint `5b3b87e`: probe in test_clang
  (env wins, PATH, asset sibling beats PATH, 0644 sibling
  chmod-repaired beats PATH, empty is None) failed to
  build: `Unbound value Cli.clang_sa_discover`.
  Probe correction during pass-after: executable asset
  sibling correctly wins over a 0644 plain `sa` in the
  same dir; repair case isolated by removing the asset.
- Pass-after: `dune build test/test_clang.exe
  bin/main.exe` ok; `test_clang ok` rc0.
- Live sibling smoke (scratch): main.exe copied beside a
  fake `sa` at 0644, no env override, PATH without sa:
  `--clang` pipeline ok, stdout `sibling-ok`, sibling
  chmod-repaired to 0755.

## Residuals

- CI sibling asset + pin cadence: muse/bear ruling above.
- Multi-module form + module list shape: komodo ruling
  (pin-eval), unchanged.
- hello.sa modstate name-collision blocks emit_c
  (previous segment), unchanged.
