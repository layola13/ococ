#!/bin/bash
# Build a test crate that includes sealed.rt (foreign C
# kernel, batch8 S9) through the same pipeline as
# ../build.sh: bodies -> object -> imports -> cc
# -static-pie image -> link --image. One-shot `build`
# rejects foreign calls ("needs an --image").
# Usage: build_foreign.sh CRATE_NAME MAIN_RT OUT
set -eu
cd "$(dirname "$0")/.."
CRATE="$1"; MAIN="$2"; OUT="$3"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
CC="${DUCK_RATTLE_CC:-cc}"
THREADS="--threads ${DUCK_RATTLE_THREADS:-$(nproc 2>/dev/null || echo 1)}"
IFACE=(); RTG=(); RTS=()
for n in core os global access alloc heap std; do
  IFACE+=(--interface "$P/$n.rti" --codegen-interface "$P/$n.rtc")
  RTG+=("$P/$n.rtg"); RTS+=("$P/$n.rts")
done
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$RATTLE" bodies --crate-name "$CRATE" $THREADS \
  --library-crates core,os,global,access,alloc,heap,std \
  "${IFACE[@]}" --output "$TMP/x.bodies" "$MAIN"
"$RATTLE" object --crate-name "$CRATE" $THREADS \
  --output "$TMP/x.rts" "$TMP/x.bodies" "${RTG[@]}"
"$RATTLE" imports --crate-name "$CRATE" \
  --output "$TMP/imports.o" "$TMP/x.rts" "${RTS[@]}"
"$CC" -O2 -fPIC -c c/duck_hot.c -o "$TMP/duck_hot.o"
"$CC" -static-pie "$TMP/imports.o" "$TMP/duck_hot.o" -o "$TMP/image"
"$RATTLE" link --crate-name "$CRATE" --output "$OUT" \
  --unproved --image "$TMP/image" "$TMP/x.rts" "${RTS[@]}"
