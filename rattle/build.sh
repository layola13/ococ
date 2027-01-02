#!/bin/bash
# Build one Rattle crate against the precompiled std (.rti reuse).
# Usage: build.sh <crate-name> <root.rt> <output-binary>
set -eu
cd "$(dirname "$0")"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
export TMPDIR="${TMPDIR:-$HOME/workspace/tmpdir}"
name="$1"; root="$2"; out="$3"
"$RATTLE" build --crate-name "$name" --output "$out" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core=$P/core.rti \
  os=$P/os.rti,core \
  global=$P/global.rti,core \
  access=$P/access.rti,core,os \
  alloc=$P/alloc.rti,core,global \
  heap=$P/heap.rti,core,access,os \
  std=$P/std.rti,core,access,alloc,global,heap,os \
  "$name=$root,core,std"
