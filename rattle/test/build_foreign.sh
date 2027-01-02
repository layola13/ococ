#!/bin/bash
# Build a test crate that includes a foreign-kernel
# file (sealed.rt / tokenizer.rt, batch8 S9) through
# the same pipeline as ../build.sh: bodies -> object
# -> imports -> cc -static-pie image -> link --image.
# One-shot `build` rejects foreign calls ("needs an
# --image"). The c/*.c kernels compile in parallel
# with the rattle steps, joined before the image
# link. Batch10 S6: -pipe on the C compiles
# (byte-identical .o, verified per c/*.c in
# ../build.sh); unlike ../build.sh the cc jobs are
# NOT niced -- for these small test crates cc is
# most of the wall and is the critical path, not
# the filler.
# Batch13 S7: only the kernels the crate can call
# are compiled. cc is 2.51 CPU of a 3.2-3.5 CPU
# foreign build (frozen HEAD 8246ebf snapshot,
# interleaved CPU medians), and most test crates
# name 2-5 of the 12 duck_c_* symbols: the fts
# crate needs sink+scan (0.37 CPU), sealed needs
# hot+deflate+inflate+scan (2.17). Selection scans
# MAIN and its sibling .rt files (the cat-into-main
# and symlinked-mod shapes the tests use) for
# duck_c_* names and compiles a kernel when its
# same-basename header declares a scanned name
# (comment mentions select too -- safe direction;
# a kernel with no header always compiles). The
# scan is optimistic, the image link is the check:
# if it fails with kernels skipped (missed mod
# file, cross-kernel reference), the rest compile
# and the image relinks with every object, so a
# scan miss costs time, never correctness. A
# constructor/init_array anywhere in c/*.c
# disables selection (a dropped object must not
# drop a side effect), as does
# DUCK_RATTLE_FOREIGN_ALL_C=1, which restores the
# pre-batch13 all-kernels image byte-for-byte.
# Otherwise the test product's bytes change (dead
# kernel objects no longer ride the image);
# semantics do not -- an unreferenced kernel has
# no constructor and no caller. Also batch13:
# asymmetric default threads like ../build.sh
# (bodies (nproc+1)/2, object (nproc+1)/4;
# DUCK_RATTLE_THREADS overrides both; foreign
# th4->th1 measured CPU 3.76 -> 3.32 at equal
# wall), temp dir prefers /dev/shm under the
# same guard as ../build.sh, and image/link
# failures delete OUT like ../build.sh (they
# used to leave a stale binary).
# DUCK_RATTLE_CACHE=1 additionally caches
# the C objects by content hash (sha-verified hit;
# see ../build.sh header -- opt-in only, acceptance
# builds compile everything).
# Usage: build_foreign.sh CRATE_NAME MAIN_RT OUT
set -eu
cd "$(dirname "$0")/.."
CRATE="$1"; MAIN="$2"; OUT="$3"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
CC="${DUCK_RATTLE_CC:-cc}"
if [ -n "${DUCK_RATTLE_THREADS:-}" ]; then
  BODIES_TH="$DUCK_RATTLE_THREADS"
  OBJECT_TH="$DUCK_RATTLE_THREADS"
else
  _np="$(nproc 2>/dev/null || echo 2)"
  case "$_np" in *[!0-9]*|"") _np=2 ;; esac
  BODIES_TH=$(((_np + 1) / 2))
  OBJECT_TH=$(((_np + 1) / 4))
  [ "$BODIES_TH" -ge 1 ] || BODIES_TH=1
  [ "$OBJECT_TH" -ge 1 ] || OBJECT_TH=1
fi
# Temp base: same /dev/shm preference and guard
# as ../build.sh (batch13 S7 header there).
TMP_BASE=""
if [ -z "${TMPDIR:-}" ] && [ -d /dev/shm ] && [ -w /dev/shm ]; then
  _free="$(df -Pk /dev/shm 2>/dev/null | awk 'NR == 2 {print $4}')"
  case "$_free" in
    *[!0-9]*|"") ;;
    *) [ "$_free" -ge 262144 ] && TMP_BASE=/dev/shm ;;
  esac
fi
make_tmpdir() {
  local d
  if [ -n "$TMP_BASE" ]; then
    d="$(mktemp -d -p "$TMP_BASE" 2>/dev/null)" && { printf '%s\n' "$d"; return; }
  fi
  mktemp -d
}
IFACE=(); RTG=(); RTS=()
for n in core os global access alloc heap std; do
  IFACE+=(--interface "$P/$n.rti" --codegen-interface "$P/$n.rtc")
  RTG+=("$P/$n.rtg"); RTS+=("$P/$n.rts")
done

CACHE_DIR=""; CC_VERSION=""
if [ "${DUCK_RATTLE_CACHE:-}" = "1" ] \
   && command -v sha256sum >/dev/null; then
  CACHE_DIR="${DUCK_RATTLE_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/duck-rattle}"
  mkdir -p "$CACHE_DIR"
  CC_VERSION="$("$CC" --version 2>/dev/null | head -n 1)"
fi
cobj_key() {
  local hdrs=()
  shopt -s nullglob; hdrs=(c/*.h); shopt -u nullglob
  { printf '%s\n-O2 -pipe -fPIC\n' "$CC_VERSION"
    sha256sum "$1" "${hdrs[@]}"
  } | sha256sum | cut -d' ' -f1
}
cobj_fetch() {
  [ -n "$CACHE_DIR" ] || return 1
  local key bin sum stored
  key="$(cobj_key "$1")"
  bin="$CACHE_DIR/cobj-$key.o"; sum="$CACHE_DIR/cobj-$key.sha"
  [ -f "$bin" ] && [ -f "$sum" ] || return 1
  stored="$(sha256sum "$bin")"; stored="${stored%% *}"
  [ "$stored" = "$(<"$sum")" ] || return 1
  cp --reflink=auto "$bin" "$2"
}
cobj_store() {
  [ -n "$CACHE_DIR" ] || return 0
  local key bin sum stored
  key="$(cobj_key "$1")"
  bin="$CACHE_DIR/cobj-$key.o"; sum="$CACHE_DIR/cobj-$key.sha"
  cp --reflink=auto "$2" "$bin.tmp.$$"
  stored="$(sha256sum "$bin.tmp.$$")"
  printf '%s\n' "${stored%% *}" > "$sum.tmp.$$"
  mv -f "$bin.tmp.$$" "$bin"
  mv -f "$sum.tmp.$$" "$sum"
}

TMP="$(make_tmpdir)"
trap 'rm -rf "$TMP"' EXIT
srcs=(); objs=(); pids=(); logs=(); sel=(); launched=()
shopt -s nullglob; srcs=(c/*.c); shopt -u nullglob
for s in "${srcs[@]}"; do
  base="${s##*/}"; base="${base%.c}"
  objs+=("$TMP/$base.o"); pids+=(""); logs+=("$TMP/cc-$base.log")
  sel+=(1); launched+=(0)
done

# Needed-kernel selection (batch13 S7 header).
if [ "${DUCK_RATTLE_FOREIGN_ALL_C:-}" != "1" ] \
   && [ "${#srcs[@]}" -gt 0 ] \
   && ! grep -qE 'constructor|init_array' "${srcs[@]}"; then
  case "$MAIN" in
    */*) main_dir="${MAIN%/*}" ;;
    *) main_dir="." ;;
  esac
  scan_files=("$MAIN")
  shopt -s nullglob
  for f in "$main_dir"/*.rt; do scan_files+=("$f"); done
  shopt -u nullglob
  syms="$(grep -hoE 'duck_c_[a-z0-9_]+' "${scan_files[@]}" 2>/dev/null \
          | sort -u || true)"
  for i in "${!srcs[@]}"; do
    hdr="${srcs[$i]%.c}.h"
    [ -f "$hdr" ] || continue
    sel[$i]=0
    for sym in $(grep -oE 'duck_c_[a-z0-9_]+' "$hdr" | sort -u || true); do
      case $'\n'"$syms"$'\n' in
        *$'\n'"$sym"$'\n'*) sel[$i]=1; break ;;
      esac
    done
  done
fi

launch_cc() { # $1 = index into srcs
  launched[$1]=1
  if cobj_fetch "${srcs[$1]}" "${objs[$1]}"; then
    pids[$1]=""
  else
    "$CC" -O2 -pipe -fPIC -c "${srcs[$1]}" -o "${objs[$1]}" \
        >"${logs[$1]}" 2>&1 &
    pids[$1]="$!"
  fi
}
# Join launched cc jobs. With $1 != 0 (rattle steps
# failed) kill them instead of waiting out cc.
# Returns the first cc failure rc, 0 if none.
join_cc() {
  local crc=0 i
  for i in "${!srcs[@]}"; do
    [ "${launched[$i]}" = 1 ] && [ -n "${pids[$i]}" ] || continue
    if [ "$1" != 0 ]; then
      kill "${pids[$i]}" 2>/dev/null || true
      wait "${pids[$i]}" 2>/dev/null || true
    elif wait "${pids[$i]}"; then
      cobj_store "${srcs[$i]}" "${objs[$i]}" || true
    else
      crc=$?
      cat "${logs[$i]}" >&2
    fi
    pids[$i]=""
  done
  return "$crc"
}

for i in "${!srcs[@]}"; do
  [ "${sel[$i]}" = 1 ] && launch_cc "$i"
done
rc=0
"$RATTLE" bodies --crate-name "$CRATE" --threads "$BODIES_TH" \
  --library-crates core,os,global,access,alloc,heap,std \
  "${IFACE[@]}" --output "$TMP/x.bodies" "$MAIN" || rc=$?
if [ "$rc" = 0 ]; then
  "$RATTLE" object --crate-name "$CRATE" --threads "$OBJECT_TH" \
    --output "$TMP/x.rts" "$TMP/x.bodies" "${RTG[@]}" || rc=$?
fi
if [ "$rc" = 0 ]; then
  "$RATTLE" imports --crate-name "$CRATE" \
    --output "$TMP/imports.o" "$TMP/x.rts" "${RTS[@]}" || rc=$?
fi
crc=0
join_cc "$rc" || crc=$?
[ "$rc" = 0 ] && rc="$crc"
if [ "$rc" != 0 ]; then
  rm -f "$OUT"
  exit "$rc"
fi
sel_objs=(); skipped=0
for i in "${!srcs[@]}"; do
  if [ "${sel[$i]}" = 1 ]; then
    sel_objs+=("${objs[$i]}")
  else
    skipped=1
  fi
done
if ! "$CC" -static-pie "$TMP/imports.o" "${sel_objs[@]}" \
      -o "$TMP/image" >"$TMP/image.log" 2>&1; then
  if [ "$skipped" = 0 ]; then
    cat "$TMP/image.log" >&2
    rm -f "$OUT"
    exit 1
  fi
  # Scan missed a kernel: compile the rest and
  # relink with every object (batch13 header).
  echo "build_foreign.sh: selected-kernel image link failed;" \
       "compiling all kernels and relinking" >&2
  for i in "${!srcs[@]}"; do
    [ "${sel[$i]}" = 0 ] && launch_cc "$i"
  done
  crc=0
  join_cc 0 || crc=$?
  if [ "$crc" != 0 ]; then
    rm -f "$OUT"
    exit "$crc"
  fi
  if ! "$CC" -static-pie "$TMP/imports.o" "${objs[@]}" \
        -o "$TMP/image" >"$TMP/image.log" 2>&1; then
    cat "$TMP/image.log" >&2
    rm -f "$OUT"
    exit 1
  fi
fi
rc=0
"$RATTLE" link --crate-name "$CRATE" --output "$OUT" \
  --unproved --image "$TMP/image" "$TMP/x.rts" "${RTS[@]}" || rc=$?
if [ "$rc" != 0 ]; then
  rm -f "$OUT"
  exit "$rc"
fi
