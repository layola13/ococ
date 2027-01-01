#!/bin/bash
# sqrequest dev build, five steps (see rt/cshim/README.md):
#   bodies -> object -> imports -> cc image -> rattle link --image
# `rattle build` cannot link foreign code (the C shim), so the
# step pipeline is the only route once mod cshim is wired in.
# Dev/debug only, --unproved, no -O3, binary size not audited
# (user 2026-12-31). Fails loud at the first failing step with
# rattle's own errors; while the crate still has name/body
# errors that is the bodies step, which is correct behaviour.
set -eu

RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${P:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
RT="${RT:-$(cd "$(dirname "$0")" && pwd)}"
OUT="${OUT:-/tmp/sqrequest_rt_dev}"
WORK="${WORK:-/tmp/sqrequestrt-build}"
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
"$RATTLE" bodies --crate-name sqrequest $LC \
  "${iface_flags[@]}" "${cg_flags[@]}" \
  --output "$WORK/sqrequest.bodies" "$RT/sqrequest/main.rt"

echo "== 2/5 object"
"$RATTLE" object --crate-name sqrequest \
  --output "$WORK/sqrequest.rts" "$WORK/sqrequest.bodies" "${rtg_args[@]}"

echo "== 3/5 imports"
"$RATTLE" imports --crate-name sqrequest \
  --output "$WORK/imports.o" "$WORK/sqrequest.rts" "${rts_args[@]}"

echo "== 4/5 cc image (imports.o + ococ_cshim.o -lutil)"
"$CC" -Wall -Wextra -Werror -c "$RT/cshim/ococ_cshim.c" \
  -o "$WORK/ococ_cshim.o"
"$CC" "$WORK/imports.o" "$WORK/ococ_cshim.o" -lutil -o "$WORK/image"

echo "== 5/5 link"
"$RATTLE" link --crate-name sqrequest --unproved --image "$WORK/image" \
  --output "$OUT" "$WORK/sqrequest.rts" "${rts_args[@]}"

echo "built $OUT"
