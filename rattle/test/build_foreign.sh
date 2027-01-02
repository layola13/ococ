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
# Batch14 S5 (see ../build.sh header): C compiles
# take -fno-semantic-interposition (all six .o
# byte-identical, static-pie cannot interpose);
# cobj keys are batched and identical to
# ../build.sh at default -O2, so a build.sh cache
# population hits here and vice versa (the old
# per-script key formats never shared entries,
# and per-file key forks serialized ahead of the
# cc launches); needed-kernel selection is two
# greps total with bash assoc arrays instead of
# a grep|sort per header (selection CPU
# 0.046 -> 0.019 paired, same selection on the
# fts crate; header paths with a colon would
# misparse -- c/*.h names are simple).
# Batch15 S5 (see ../build.sh header): dirname
# is a bash expansion and the /dev/shm probe is
# one stat -f instead of df|awk; composition
# of the fts crate re-measured CPU ~1.34 /
# wall ~1.45s, product sha unchanged, threads
# th1-everywhere equal to the asymmetric
# default there (kept, for larger crates).
# Batch16 S5 (see ../build.sh header): bodies
# default threads (nproc+1)/2 -> (nproc+3)/4,
# mirroring ../build.sh (4 vCPU: bodies 1,
# object 1 -- th1-everywhere, which batch15
# measured equal on the fts crate; the main
# crate's bodies th2 thread mostly spins,
# +8% step CPU). DUCK_RATTLE_THREADS still
# overrides both exactly.
# Batch17 S4 (see ../build.sh header):
# immintrin-subset shadow compile mirrored here
# (same transform, same fallback retry of the
# original source, same imm-subset-v1 cobj key
# marker so entries stay shared with ../build.sh);
# cc stays un-niced here -- for these small
# crates cc is the critical path, not filler.
# Usage: build_foreign.sh CRATE_NAME MAIN_RT OUT
set -eu
case "$0" in
  */*) _dir="${0%/*}"; cd "${_dir:-/}/.." ;;
  *) cd .. ;;
esac
CRATE="$1"; MAIN="$2"; OUT="$3"
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
CC="${DUCK_RATTLE_CC:-cc}"
# Identical to ../build.sh at default COPT, so
# cobj cache entries are shared (batch14 S5).
COPT=-O2
CC_FLAGS=("$COPT" -pipe -fPIC -fno-semantic-interposition)
# immintrin-subset shadow compile (batch17 S4,
# ../build.sh header): clang-named CC skips it,
# any other rejection falls back at join time.
IMM_SUBSET=1
case "$CC" in *clang*) IMM_SUBSET=0 ;; esac
AWK=awk
command -v mawk >/dev/null 2>&1 && AWK=mawk
if [ -n "${DUCK_RATTLE_THREADS:-}" ]; then
  BODIES_TH="$DUCK_RATTLE_THREADS"
  OBJECT_TH="$DUCK_RATTLE_THREADS"
else
  _np="$(nproc 2>/dev/null || echo 2)"
  case "$_np" in *[!0-9]*|"") _np=2 ;; esac
  BODIES_TH=$(((_np + 3) / 4))
  OBJECT_TH=$(((_np + 1) / 4))
  [ "$BODIES_TH" -ge 1 ] || BODIES_TH=1
  [ "$OBJECT_TH" -ge 1 ] || OBJECT_TH=1
fi
# Temp base: same /dev/shm preference and guard
# as ../build.sh (batch13 S7 header there);
# free_kib is the batch15 S5 stat probe.
free_kib() {
  local a="" s=""
  read -r a s <<< "$(stat -f -c '%a %S' "$1" 2>/dev/null)" || true
  case "$a:$s" in
    *[!0-9:]*|:*|*:)
      df -Pk "$1" 2>/dev/null | awk 'NR == 2 {print $4}' ;;
    *) echo $((a * s / 1024)) ;;
  esac
  return 0
}
TMP_BASE=""
if [ -z "${TMPDIR:-}" ] && [ -d /dev/shm ] && [ -w /dev/shm ]; then
  _free="$(free_kib /dev/shm)"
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
# Batched keys/verify/store, identical derivation
# to ../build.sh (batch14 S5 header there).
declare -A COBJ_KEY=() COBJ_HIT=()
cobj_keys() { # $@ = c srcs; fills COBJ_KEY[src]
  COBJ_KEY=(); COBJ_HIT=()
  [ -n "$CACHE_DIR" ] && [ "$#" -gt 0 ] || return 0
  local hdrs=() meta hdr hash file
  shopt -s nullglob; hdrs=(c/*.h); shopt -u nullglob
  # imm-subset-v1: batch17 S4, identical to
  # ../build.sh so cobj entries stay shared.
  meta="$(sha256sum <<< "$CC $CC_VERSION ${CC_FLAGS[*]} imm-subset-v1")"
  if [ "${#hdrs[@]}" -gt 0 ]; then
    hdr="$(sha256sum "${hdrs[@]}" | sha256sum)"
  else
    hdr="$(sha256sum <<< "")"
  fi
  while read -r hash file; do
    COBJ_KEY["$file"]="cobj2-${meta:0:32}-${hdr:0:32}-$hash"
  done < <(sha256sum "$@")
}
cobj_verify() { # $@ = c srcs; fills COBJ_HIT[src]=1 on verified hit
  [ -n "$CACHE_DIR" ] || return 0
  local bins=() owners=() s key bin hash file i
  local -A sums=()
  for s in "$@"; do
    key="${COBJ_KEY[$s]:-}"; [ -n "$key" ] || continue
    bin="$CACHE_DIR/$key.o"
    if [ -f "$bin" ] && [ -f "$CACHE_DIR/$key.sha" ]; then
      bins+=("$bin"); owners+=("$s")
    fi
  done
  [ "${#bins[@]}" -gt 0 ] || return 0
  while read -r hash file; do sums["$file"]="$hash"; done \
    < <(sha256sum "${bins[@]}")
  for i in "${!bins[@]}"; do
    key="${COBJ_KEY[${owners[$i]}]}"
    if [ "${sums[${bins[$i]}]:-}" = "$(<"$CACHE_DIR/$key.sha")" ]; then
      COBJ_HIT["${owners[$i]}"]=1
    fi
  done
}
cobj_fetch() { # $1=c src $2=obj out; 0 on verified hit
  [ -n "${COBJ_HIT[$1]:-}" ] || return 1
  cp --reflink=auto "$CACHE_DIR/${COBJ_KEY[$1]}.o" "$2"
}
cobj_store_all() { # $1.. = src obj pairs just compiled
  [ -n "$CACHE_DIR" ] && [ "$#" -gt 0 ] || return 0
  local srcs=() objs=() i key bin sum hash file
  local -A sums=()
  while [ "$#" -gt 0 ]; do srcs+=("$1"); objs+=("$2"); shift 2; done
  while read -r hash file; do sums["$file"]="$hash"; done \
    < <(sha256sum "${objs[@]}")
  for i in "${!srcs[@]}"; do
    key="${COBJ_KEY[${srcs[$i]}]:-}"
    [ -n "$key" ] && [ -n "${sums[${objs[$i]}]:-}" ] || continue
    bin="$CACHE_DIR/$key.o"; sum="$CACHE_DIR/$key.sha"
    cp --reflink=auto "${objs[$i]}" "$bin.tmp.$$" || continue
    printf '%s\n' "${sums[${objs[$i]}]}" > "$sum.tmp.$$"
    mv -f "$bin.tmp.$$" "$bin"
    mv -f "$sum.tmp.$$" "$sum"
  done
}

# Shadow copy of $1 at $2 with the immintrin
# include replaced by the subset headers
# (batch17 S4, ../build.sh header); #line
# restores original diagnostics. Identical
# transform to ../build.sh.
imm_subset() { # $1=src $2=shadow dst
  "$AWK" -v src="$1" '
    /^#[ \t]*include[ \t]*<immintrin\.h>[ \t]*$/ {
      print "#define _IMMINTRIN_H_INCLUDED"
      print "#include <x86gprintrin.h>"
      print "#include <xmmintrin.h>"
      print "#include <emmintrin.h>"
      print "#include <pmmintrin.h>"
      print "#include <tmmintrin.h>"
      print "#include <smmintrin.h>"
      print "#include <wmmintrin.h>"
      print "#include <avxintrin.h>"
      print "#include <avx2intrin.h>"
      print "#include <avx512fintrin.h>"
      print "#include <avx512vlintrin.h>"
      print "#include <avx512bwintrin.h>"
      print "#include <avx512vlbwintrin.h>"
      print "#include <shaintrin.h>"
      print "#include <vaesintrin.h>"
      print "#include <vpclmulqdqintrin.h>"
      printf "#line %d \"%s\"\n", NR + 1, src
      next
    }
    { print }
  ' "$1" > "$2"
}

TMP="$(make_tmpdir)"
trap 'rm -rf "$TMP"' EXIT
srcs=(); objs=(); pids=(); logs=(); sel=(); launched=(); xform=()
shopt -s nullglob; srcs=(c/*.c); shopt -u nullglob
for s in "${srcs[@]}"; do
  base="${s##*/}"; base="${base%.c}"
  objs+=("$TMP/$base.o"); pids+=(""); logs+=("$TMP/cc-$base.log")
  sel+=(1); launched+=(0); xform+=("")
done
if [ "$IMM_SUBSET" = 1 ] && [ "${#srcs[@]}" -gt 0 ]; then
  while IFS= read -r s; do
    for i in "${!srcs[@]}"; do
      [ "${srcs[$i]}" = "$s" ] && xform[$i]=1
    done
  done < <(grep -lE '^#[[:space:]]*include[[:space:]]*<immintrin\.h>' \
             "${srcs[@]}" 2>/dev/null || true)
fi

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
  # Two greps total (batch14 S5 header): scanned
  # names into an assoc set, header declarations
  # as file:sym lines from one grep -H.
  declare -A want=() hdr_syms=()
  while IFS= read -r sym; do want["$sym"]=1; done \
    < <(grep -hoE 'duck_c_[a-z0-9_]+' "${scan_files[@]}" 2>/dev/null || true)
  hdrs=()
  for s in "${srcs[@]}"; do
    [ -f "${s%.c}.h" ] && hdrs+=("${s%.c}.h")
  done
  if [ "${#hdrs[@]}" -gt 0 ]; then
    while IFS=: read -r hdr sym; do hdr_syms["$hdr"]+=" $sym"; done \
      < <(grep -HoE 'duck_c_[a-z0-9_]+' "${hdrs[@]}" 2>/dev/null || true)
  fi
  for i in "${!srcs[@]}"; do
    hdr="${srcs[$i]%.c}.h"
    [ -f "$hdr" ] || continue
    sel[$i]=0
    for sym in ${hdr_syms["$hdr"]:-}; do
      if [ -n "${want[$sym]:-}" ]; then sel[$i]=1; break; fi
    done
  done
fi

launch_cc() { # $1 = index into srcs
  launched[$1]=1
  if cobj_fetch "${srcs[$1]}" "${objs[$1]}"; then
    pids[$1]=""
  elif [ -n "${xform[$1]}" ]; then
    base="${srcs[$1]##*/}"
    imm_subset "${srcs[$1]}" "$TMP/$base"
    "$CC" "${CC_FLAGS[@]}" -Ic -c "$TMP/$base" -o "${objs[$1]}" \
        >"${logs[$1]}" 2>&1 &
    pids[$1]="$!"
  else
    "$CC" "${CC_FLAGS[@]}" -c "${srcs[$1]}" -o "${objs[$1]}" \
        >"${logs[$1]}" 2>&1 &
    pids[$1]="$!"
  fi
}
# Join launched cc jobs. With $1 != 0 (rattle steps
# failed) kill them instead of waiting out cc.
# Returns the first cc failure rc, 0 if none.
join_cc() {
  local crc=0 crc_i=0 i
  local store=()
  for i in "${!srcs[@]}"; do
    [ "${launched[$i]}" = 1 ] && [ -n "${pids[$i]}" ] || continue
    if [ "$1" != 0 ]; then
      kill "${pids[$i]}" 2>/dev/null || true
      wait "${pids[$i]}" 2>/dev/null || true
    elif wait "${pids[$i]}"; then
      store+=("${srcs[$i]}" "${objs[$i]}")
    else
      crc_i=$?
      if [ -n "${xform[$i]}" ]; then
        # Subset shadow rejected (batch17 S4):
        # retry the original source; only its
        # failure fails the build.
        echo "build_foreign.sh: immintrin-subset compile of" \
             "${srcs[$i]} failed; retrying original source" >&2
        if "$CC" "${CC_FLAGS[@]}" -c "${srcs[$i]}" \
             -o "${objs[$i]}" >"${logs[$i]}" 2>&1; then
          store+=("${srcs[$i]}" "${objs[$i]}")
          crc_i=0
        else
          crc_i=$?
          cat "${logs[$i]}" >&2
        fi
      else
        cat "${logs[$i]}" >&2
      fi
      [ "$crc_i" != 0 ] && crc="$crc_i"
    fi
    pids[$i]=""
  done
  if [ "${#store[@]}" -gt 0 ]; then
    cobj_store_all "${store[@]}" || true
  fi
  return "$crc"
}

# Keys/verify for every kernel up front (batch14
# S5): the fallback path below launches the
# skipped ones without re-deriving anything.
if [ "${#srcs[@]}" -gt 0 ]; then
  cobj_keys "${srcs[@]}"
  cobj_verify "${srcs[@]}"
fi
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
