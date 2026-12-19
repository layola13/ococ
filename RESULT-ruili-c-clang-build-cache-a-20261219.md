# RESULT ruili-c --clang build-cache A (2026-12-19)

Content-hash cache dir implemented per build-cache-eval
option A. Branch `ruili-c`, baseline
`52551a96cf2e67904eab41b9a78fedb334ce7f7d` (pushed;
build-cache evaluation). Division: komodo ocaml-sa, bear
SA substrate (pin `54dc542`), ruili sa-c + ococ `--clang`.

## Implementation (lib/cli.ml)

- Config gains `out_explicit` + `cache_dir`
  (`OPENCODE_CLANG_CACHE_DIR` override, else
  `<global cache>/clang` from lib/global_paths.ml).
- Key = sha256(`ococ-clang-cache-v1` + `clang_sa_pin` +
  cc `--version` first line + cc argv/flags + `.sa` bytes),
  `Provider_bedrock.sha256_hex`. Entry
  `<cache_dir>/<key>/` holds `out.c` + `exe`.
- Hit (entry `out.c` present, `exe` executable): skip
  emit+cc; pin probe and smoke run still run (probe-on-hit
  kept per eval). Marker gains `cache=hit|miss`; unset
  `OPENCODE_CLANG_OUT`, exe path in the marker is the cache
  path (registered visible change).
- Miss: build into `.tmp-<pid>-<key12>` under the cache
  root, rename into place atomically; concurrent winner
  keeps its entry, loser discards temp. Source directory
  stays clean. `OPENCODE_CLANG_OUT` set: exe copied out of
  cache (copy failure falls back to running the cache exe,
  marker shows the cache path).
- Corrupt entry (exe/c missing, exe not executable): miss
  and rebuild, never run a partial artifact.
- Cache unwritable (mkdir/rename Unix_error): loud stderr
  note, fall back to the uncached beside-input build.
- Prune after store: cap 32 entries
  (`clang_cache_max_entries`), oldest mtime first,
  best-effort.
- Unreadable `.sa`: loud Error before emit (was emit-step
  failure; same loudness, earlier).
- Same-pin driver swap not in key (eval: accept; pin is
  the contract, version-surface probe still runs). Silent
  cc swap under same `--version` string accepted residue.

## Verification

ococ-4.14.1 switch, TMPDIR under workspace, touched test
only (AGENTS.md; full runtest on GitHub Actions):

- fail-before: probe checkpoint, `dune build
  test/test_clang.exe` fails `Unbound record field
  Cli.out_explicit`.
- pass-after: `test_clang ok` rc0. Probes: key determinism
  + input/pin/cc-version sensitivity, counting fake driver
  (miss emit=1, hit emit still 1, input change miss,
  corrupt entry rebuild, explicit OUT copy on hit).
- `bin/main.exe` builds; smoke with fake driver +
  `OPENCODE_CLANG_CACHE_DIR`: first `--clang` run
  `cache=miss`, second `cache=hit`, same stdout, no `.c`/
  exe written beside the `.sa`.

## Residuals

- True hello.sa transfer + modstate collision still block
  hello acceptance; cache sizing at true scale re-measure
  when the file lands.
- Eval B rest (CI sa build + sibling asset + discovery)
  and bear pin cadence: unchanged.
- Prune cap is entry-count only (32); byte cap if true
  scale entries grow large.
