#!/bin/bash
# S2 FTS copy batch 1 synthetic test: builds
# rattle/src/fts.rt standalone against the precompiled
# std (.rti roots only, never std source roots -- see
# rattle/build.sh) and runs its hand-computed bm25
# self-test. Synthetic data only.
set -eu
cd "$(dirname "$0")/.."
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$RATTLE" build --crate-name fts_s2 --output "$TMP/fts_s2" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  fts_s2=src/fts.rt,core,std
OUT="$("$TMP/fts_s2")"
echo "$OUT"
echo "$OUT" | grep -qx "alpha hits 1 -0.361092156 0 -0.305253163"
echo "$OUT" | grep -qx "fts selftest fails 0"
echo "$OUT" | grep -qx "fts selftest ok"
if echo "$OUT" | grep -q "^FAIL "; then
  echo "test_s2_fts: FAIL" >&2; exit 1
fi
echo "test_s2_fts: ok"
