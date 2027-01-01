#!/bin/bash
# ococrt -O3 build, five steps (see rt/cshim/README.md):
#   bodies -> object -> imports -> cc image -> rattle link --image
# `rattle build` cannot link foreign code (the C shim), so the
# step pipeline is the only route once mod cshim is wired in.
# User ordered one -O3 build 2027-01-01 after mock turn passed.
# WORK must be on a real disk: bodies+rts exceed 512M tmpfs.
# rattle's own errors; while the crate still has name/body
# errors that is the bodies step, which is correct behaviour.
set -eu

RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${P:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt-o3}"
RT="${RT:-$(cd "$(dirname "$0")" && pwd)}"
OUT="${OUT:-/tmp/ococ_rt_o3}"
WORK="${WORK:-$HOME/workspace/projects/ococrt-mock/o3work}"
CC="${CC:-cc}"

STD_CRATES="core os global access alloc heap std"
LC="--library-crates core,os,global,access,alloc,heap,std"

mkdir -p "$WORK"

iface_flags=()
cg_flags=()
rtg_args=()
rts_args=()
for c in $STD_CRATES; do
  iface_flags+=(--interface "$P/$c.rti")
  cg_flags+=(--codegen-interface "$P/$c.rtc")
  rtg_args+=("$P/$c.rtg")
  rts_args+=("$P/$c.rts")
done

echo "== 1/5 bodies"
"$RATTLE" bodies --crate-name ococ $LC \
  "${iface_flags[@]}" "${cg_flags[@]}" \
  --output "$WORK/ococ.bodies" "$RT/src/main.rt"

echo "== 2/5 object -O3"
"$RATTLE" object --crate-name ococ -O3 \
  --output "$WORK/ococ.rts" "$WORK/ococ.bodies" "${rtg_args[@]}"

echo "== 3/5 imports"
"$RATTLE" imports --crate-name ococ \
  --output "$WORK/imports.o" "$WORK/ococ.rts" "${rts_args[@]}"

echo "== 4/5 cc image (imports.o + ococ_cshim.o -lutil)"
"$CC" -O3 -Wall -Wextra -Werror -c "$RT/cshim/ococ_cshim.c" \
  -o "$WORK/ococ_cshim.o"
"$CC" "$WORK/imports.o" "$WORK/ococ_cshim.o" -lutil -o "$WORK/image"

echo "== 5/5 link"
"$RATTLE" link --crate-name ococ --unproved --image "$WORK/image" \
  --output "$OUT" "$WORK/ococ.rts" "${rts_args[@]}"

echo "built $OUT"
