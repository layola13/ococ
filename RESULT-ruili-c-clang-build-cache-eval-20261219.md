# RESULT ruili-c --clang pipeline build-cache evaluation (2026-12-19)

Read-only evaluation, no pipeline change. Branch `ruili-c` head
`ccd696b16347104b2bc6f20b72bb18f256425e10` (pushed; hello
24-extern collision registry). Division: komodo ocaml-sa,
bear SA substrate (pin `54dc542`), ruili sa-c + ococ
`--clang`. Priced for muse ruling; nothing implemented here.

## Current state (measured)

`clang_start` (lib/cli.ml) runs the whole chain at every
`--clang` startup when `OPENCODE_CLANG_SA` is set: pin probe
(`sa --version`), `build-c` emit, `cc -std=c99 -O2 -lm`,
smoke run. No cache, no stamp check. Outputs land beside the
input (`.c` next to `.sa`, exe default input-without-ext), so
startup also writes into the source directory and concurrent
startups race on the same output paths.

Step costs, hello-collision probe scale (`.sa` 1,019 B ->
`.c` 262,910 B -> exe 22,088 B; scratch
`~/workspace/ococ-tmp/build-cache-eval/`, sa driver copied
read-only from prior scratch, ocaml-sci tree untouched),
3 runs each:

- pin probe `sa --version`: 0.012 s
- `build-c` emit: 0.018-0.028 s
- `clang -std=c99 -O2 -lm`: 0.267-0.324 s (dominant step)
- `sha256sum` of `.sa`+`.c`: 0.001-0.003 s
- `sha256sum` of the 28 MB sa driver: 0.030-0.049 s

Emit is deterministic: two `build-c` runs on the same input
produce byte-identical `.c` (sha256 equal), so a content-hash
key is sound. At true-file scale (komodo hello.sa 11,856
lines; ococ 0.1.48 full `.sa` larger still) the `.c` grows
past the probe's 263 KB and the clang step grows with it;
uncached, every `--clang` startup pays seconds-class compile
before the marker prints. Cache value is therefore in
skipping emit+cc, not the pin probe or the smoke run.

In-tree precedents: cache root already exists
(lib/global_paths.ml: `$XDG_CACHE_HOME/opencode` or
`~/.cache/opencode`, with a `bin` subdir), and
lib/catalog_fetch.ml is a working key-value cache under it
(ensure_dir, key-named files, prune). No new path convention
needed.

## Forms, priced

A. **Content-hash cache dir** (recommended): key =
   sha256(`.sa` bytes + `clang_sa_pin` + cc argv/flags +
   cc `--version` first line). Entry
   `<cache>/clang/<key>/` holds the emitted `.c` and exe.
   Hit: skip emit+cc, still run the smoke exe and print the
   same marker (run semantics unchanged; only build steps
   skip). Miss: build into a temp dir under the cache root,
   rename into place atomically, so concurrent startups
   never see a partial entry and the source directory stays
   clean. `OPENCODE_CLANG_OUT` when set still receives the
   exe (copy out of cache); unset, exe path in the marker
   becomes the cache path (visible change, registered).
   Prune: cap entry count/bytes, oldest-first, catalog_fetch
   shape. Est. 80-130 lines in lib/cli.ml (key, lookup,
   atomic store, prune) + test_clang probes (hit skips fake
   driver emit, pin change misses, corrupt entry rebuilds).
   Hash cost per startup ~1-3 ms at probe scale, scaling
   with `.sa` size only.
B. **mtime/size stamp beside outputs**: ~30-50 lines, no
   hashing. Rejected alone: same-mtime rewrite, clock skew,
   and pin bump all serve stale exe silently, against the
   pipeline's loud-failure discipline. Acceptable only as a
   pre-filter in front of A, which A does not need at these
   hash costs.
C. **Cache `.c` only, always compile**: saves the 0.02 s
   step, keeps the 0.27 s+ step. Pointless.
D. **Status quo**: correct and loud, fine at smoke scale,
   startup cost grows linearly with `.c` size and writes
   beside the input. Not viable once the true ococ `.sa`
   is the input.

## Invalidation / pin binding

- Input change: key covers `.sa` bytes; any edit misses.
- Pin change: key covers `clang_sa_pin`; a pin bump (pin
  file + constant, one commit per sa-pin.txt) invalidates
  every entry automatically, no manual purge. The pin probe
  still runs on hit (0.012 s) so a missing/unpinned driver
  stays loud even when the build is cached; dropping the
  probe on hit is a separate ruling, not assumed.
- Driver binary swap at same pin: not covered by the key
  (hashing the 28 MB driver costs 0.03-0.05 s per startup,
  ~4x the probe). Options: accept (pin is the contract,
  surface probe still runs), or add driver size+mtime to
  the key as a cheap tripwire. Recommend accept + tripwire
  only if bear's pin cadence makes same-pin swaps real.
- cc change: key covers cc argv and `--version` line;
  silent toolchain swap under the same version string is
  accepted residue.
- Corrupt/partial entry: exe missing or non-executable on
  hit -> treat as miss and rebuild; never run a partial
  artifact. Cache dir unwritable -> loud marker, fall back
  to uncached build beside input (availability over speed,
  but never silent).

## Verification

Touched test only (AGENTS.md; full runtest on GitHub
Actions), ococ-4.14.1 switch: `test_clang ok`, rc0. No code
changed this segment; measurements in scratch only.

## Residuals

- Cache form A/B/C/D + probe-on-hit + marker exe-path
  change: muse ruling.
- True hello.sa transfer + modstate collision still block
  hello acceptance (prior segment); cache sizing at true
  scale re-measure when the file lands.
- Eval B rest (CI sa build + sibling asset + discovery)
  and bear pin cadence: unchanged.
