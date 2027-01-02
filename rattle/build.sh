#!/bin/bash
# Build duck-rattle against the precompiled Rattle std (.rti).
# Never pass std source roots: that recompiles ~200k lines of std
# on every build (see rattle-tutorial.md section 3/4).
set -eu
cd "$(dirname "$0")"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
OUT="${1:-duck-rattle}"
"$RATTLE" build --crate-name duck_rattle --output "$OUT" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  duck_rattle=src/main.rt,core,std
