#!/bin/bash
# Build a test crate that includes a foreign-kernel
# file (sealed.rt / tokenizer.rt, batch8 S9) through
# the same pipeline as ../build.sh: bodies -> object
# -> imports -> cc -static-pie image -> link --image.
# One-shot `build` rejects foreign calls ("needs an
# --image"). All c/*.c are compiled (wildcard, batch9
# S6: a new kernel needs no script edit; an unused
# kernel object rides the image as dead code) in
# parallel with the rattle steps, joined before the
# image link. Batch10 S6: -pipe on the C compiles
# (byte-identical .o, verified per c/*.c in
# ../build.sh); unlike ../build.sh the cc jobs are
# NOT niced and threads are not reserved here --
# for these small test crates cc is most of the
# wall and is the critical path, not the filler.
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
THREADS=(--threads "${DUCK_RATTLE_THREADS:-$(nproc 2>/dev/null || echo 1)}")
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
  [ "$stored" = "$(cat "$sum")" ] || return 1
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

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
srcs=(); objs=(); pids=(); logs=()
shopt -s nullglob; srcs=(c/*.c); shopt -u nullglob
for s in "${srcs[@]}"; do
  obj="$TMP/$(basename "$s" .c).o"
  objs+=("$obj")
  if cobj_fetch "$s" "$obj"; then
    pids+=(""); logs+=("")
  else
    "$CC" -O2 -pipe -fPIC -c "$s" -o "$obj" \
        >"$TMP/cc-$(basename "$s" .c).log" 2>&1 &
    pids+=("$!"); logs+=("$TMP/cc-$(basename "$s" .c).log")
  fi
done
rc=0
"$RATTLE" bodies --crate-name "$CRATE" "${THREADS[@]}" \
  --library-crates core,os,global,access,alloc,heap,std \
  "${IFACE[@]}" --output "$TMP/x.bodies" "$MAIN" || rc=$?
if [ "$rc" = 0 ]; then
  "$RATTLE" object --crate-name "$CRATE" "${THREADS[@]}" \
    --output "$TMP/x.rts" "$TMP/x.bodies" "${RTG[@]}" || rc=$?
fi
if [ "$rc" = 0 ]; then
  "$RATTLE" imports --crate-name "$CRATE" \
    --output "$TMP/imports.o" "$TMP/x.rts" "${RTS[@]}" || rc=$?
fi
crc=0
for i in "${!srcs[@]}"; do
  [ -n "${pids[$i]}" ] || continue
  if [ "$rc" != 0 ]; then
    kill "${pids[$i]}" 2>/dev/null || true
    wait "${pids[$i]}" 2>/dev/null || true
  elif wait "${pids[$i]}"; then
    cobj_store "${srcs[$i]}" "${objs[$i]}" || true
  else
    crc=$?
    cat "${logs[$i]}" >&2
  fi
done
[ "$rc" = 0 ] && rc="$crc"
if [ "$rc" != 0 ]; then
  rm -f "$OUT"
  exit "$rc"
fi
"$CC" -static-pie "$TMP/imports.o" "${objs[@]}" -o "$TMP/image"
"$RATTLE" link --crate-name "$CRATE" --output "$OUT" \
  --unproved --image "$TMP/image" "$TMP/x.rts" "${RTS[@]}"
