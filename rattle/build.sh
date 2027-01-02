#!/bin/bash
# Build duck-rattle against the precompiled Rattle std (.rti).
# Never pass std source roots: that recompiles ~200k lines of std
# on every build (see rattle-tutorial.md section 3/4).
#
# Batch 8 S9: sealed.rt calls one C hot kernel
# (c/duck_hot.c, PBKDF2-HMAC-SHA256) through
# unsafe extern "C". One-shot `rattle build`
# refuses foreign calls ("needs an --image"; only
# `link`/`verdict` take --image), so the build is
# now the multi-step pipeline the compiler's help
# describes, still against the precompiled std:
#   bodies -> object (.rts) -> imports (ELF .o
#   naming the foreign + libc symbols) -> system
#   linker: cc -static-pie imports.o duck_hot.o
#   -> image -> link --unproved --image image.
# The product stays a single static-pie binary
# (file/readelf-verified; it grows by the static
# libc the image carries). DUCK_RATTLE_C=0 is a
# RUNTIME rollback to the pure-Rattle PBKDF2 in
# the same binary (sealed.rt reads it per derive);
# it does not change what this script links,
# because .rt files allow only cfg(test), so the
# extern call cannot be compiled out from here.
# Resident --incremental/--watch can no longer use
# the compiler's resident session (that is the
# one-shot build step); they now re-run this
# pipeline per stdin line / file change and print
# ok/failed -- same interface, full-build latency,
# no 24MB dev binary. See c/README.md.
#
# Usage:
#   ./build.sh [OUT]                 one-shot build (default OUT=duck-rattle)
#   ./build.sh --incremental [OUT]   resident session: first build, then one
#                                    rebuild per stdin line, printing ok/failed
#   ./build.sh --watch [OUT]         resident session: rebuild on file change
#   ./build-dev.sh [OUT]             shorthand for --watch, OUT in /tmp
#
# The resident modes were the compiler-session dev
# loop (~25ms leaf rebuild, 24MB dev binary) until
# S9; with a foreign call in the crate that session
# cannot link, so they now re-run the pipeline
# above per trigger: same ok/failed interface,
# full-build latency, and the product is the real
# one-shot binary. A failed rebuild DELETES OUT
# until the next successful rebuild (one-shot
# failures delete OUT too).
# Parallelism needs no flag: `build` already uses up to one thread per
# processor by default (--threads 1 measured ~2x slower). Set
# DUCK_RATTLE_THREADS=N only to cap it on a shared box: S6 (load 4-8,
# 8 lines building) measured --threads 2 at ~12% less compile CPU and
# a lower wall median than the 4-thread default, byte-identical; on an
# idle box the default still wins wall, so the cap stays opt-in.
#
# One-shot full-build composition (S4, 2027-01-02, 101k lines, snapshot
# sha in CRATE-SPLIT.md): ~2.16s CPU / 1.54s wall at load ~1. Frontend+
# MIR (bodies step) ~1.34s CPU, codegen (object step) ~1.01s CPU, link
# ~0.04s, startup+std load ~0.02s (empty crate). No flag presses this
# without a price, all measured interleaved, medians in CRATE-SPLIT.md:
# --fuel >=64 / --no-debug-assertions / lower search/macro limits are
# byte-identical to default and no faster; --fuel 1..16 is slower and
# bigger; -O3 and --baseline cannot run against the prebuilt std as
# packaged (missing core.rtb / core.rto beside the .rti); geopoly is
# dead code but already stripped (removing it: byte-identical, no
# measurable gain). Two opt-in levers, both default OFF so the plain
# ./build.sh above is unchanged:
#   * DUCK_RATTLE_CACHE=1: content-hash cache for repeated identical
#     one-shot builds (e.g. the test scripts, each rebuilding the same
#     crate). Key = sha256 of every src/**/*.rt + this script + the
#     compiler and std artifact contents (memoized by stat fingerprint)
#     + threads/fuel settings. A hit verifies the stored binary's
#     sha256, copies it to OUT and says so on stderr -- it does NOT
#     compile, so never use it for acceptance/release evidence.
#     Cache dir: ${DUCK_RATTLE_CACHE_DIR:-~/.cache/duck-rattle},
#     newest 16 entries kept. Resident modes bypass it. S6 made the
#     hit path fork-lean (one sha256sum per file set, reflink copy):
#     hit wall median ~284ms -> see CRATE-SPLIT.md S6 at load ~6;
#     the same hashing is the miss overhead, so misses got cheaper
#     too. Plain (cache-off) builds never hash anything.
#   * DUCK_RATTLE_FUEL=0: dev-only. Skips specialization/inlining:
#     ~26% less compile CPU but a ~2.2x bigger binary of unmeasured
#     runtime speed -- never ship or accept it, like the resident
#     product. Other fuel values measured worse than default.
set -eu
cd "$(dirname "$0")"
MODE=""
case "${1:-}" in
  --incremental|--watch)
    MODE="$1"; shift
    echo "build.sh: $MODE session (Ctrl-C to stop);" \
         "full pipeline per trigger since S9 (foreign C kernel)" >&2
    ;;
  --help|-h)
    echo "usage: $0 [--incremental|--watch] [OUT]" >&2
    exit 0
    ;;
esac
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
CC="${DUCK_RATTLE_CC:-cc}"
OUT="${1:-duck-rattle}"
THREADS=()
# `build` defaulted to one thread per processor;
# bodies/object default to 1, so pass it explicitly.
THREADS+=(--threads "${DUCK_RATTLE_THREADS:-$(nproc 2>/dev/null || echo 1)}")
FUEL=()
[ -n "${DUCK_RATTLE_FUEL:-}" ] && FUEL+=(--fuel "$DUCK_RATTLE_FUEL")
LC=(--library-crates core,os,global,access,alloc,heap,std)
IFACE=()
RTG=()
RTS=()
for n in core os global access alloc heap std; do
  IFACE+=(--interface "$P/$n.rti" --codegen-interface "$P/$n.rtc")
  RTG+=("$P/$n.rtg")
  RTS+=("$P/$n.rts")
done

# One full pipeline build into $OUT. On any step
# failure $OUT is removed (the old one-shot build
# deleted it too; a stale binary must not pass as
# this build's product) and the step's stderr is
# left as-is.
build_once() {
  local tmp rc=0
  tmp="$(mktemp -d)"
  "$RATTLE" bodies --crate-name duck_rattle "${THREADS[@]}" \
      "${LC[@]}" "${IFACE[@]}" \
      --output "$tmp/duck.bodies" src/main.rt || rc=$?
  if [ "$rc" = 0 ]; then
    "$RATTLE" object --crate-name duck_rattle "${THREADS[@]}" \
        "${FUEL[@]}" --output "$tmp/duck.rts" \
        "$tmp/duck.bodies" "${RTG[@]}" || rc=$?
  fi
  if [ "$rc" = 0 ]; then
    "$RATTLE" imports --crate-name duck_rattle \
        --output "$tmp/imports.o" \
        "$tmp/duck.rts" "${RTS[@]}" || rc=$?
  fi
  if [ "$rc" = 0 ]; then
    "$CC" -O2 -fPIC -c c/duck_hot.c -o "$tmp/duck_hot.o" || rc=$?
  fi
  if [ "$rc" = 0 ]; then
    "$CC" -static-pie "$tmp/imports.o" "$tmp/duck_hot.o" \
        -o "$tmp/image" || rc=$?
  fi
  if [ "$rc" = 0 ]; then
    "$RATTLE" link --crate-name duck_rattle --output "$OUT" \
        --unproved --image "$tmp/image" \
        "$tmp/duck.rts" "${RTS[@]}" || rc=$?
  fi
  rm -rf "$tmp"
  if [ "$rc" != 0 ]; then
    rm -f "$OUT"
    return "$rc"
  fi
}

# Resident modes: same ok/failed-per-trigger
# interface as the compiler session they replace,
# at full-pipeline latency (see header).
if [ "$MODE" = "--incremental" ]; then
  while :; do
    if build_once; then echo ok; else echo failed; fi
    IFS= read -r _line || break
  done
  exit 0
fi
if [ "$MODE" = "--watch" ]; then
  stamp="$(mktemp)"
  trap 'rm -f "$stamp"' EXIT
  while :; do
    if build_once; then echo ok; else echo failed; fi
    touch "$stamp"
    while [ -z "$(find src c \( -name '*.rt' -o -name '*.c' \
                    -o -name '*.h' \) -newer "$stamp" \
                    -print -quit 2>/dev/null)" ]; do
      sleep 0.2
    done
  done
fi

# --- opt-in content-hash cache (one-shot only) ---------------------------
CACHE_DIR=""
if [ -z "$MODE" ] && [ "${DUCK_RATTLE_CACHE:-}" = "1" ]; then
  if command -v sha256sum >/dev/null && command -v stat >/dev/null; then
    CACHE_DIR="${DUCK_RATTLE_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/duck-rattle}"
  else
    echo "build.sh: DUCK_RATTLE_CACHE=1 but sha256sum/stat missing; building uncached" >&2
  fi
fi

if [ -z "$CACHE_DIR" ]; then
  build_once
  exit 0
fi

mkdir -p "$CACHE_DIR"
# S6: the hit path is fork-bound on a loaded box, not hash-bound --
# the old per-file `cat` loop cost ~184ms median at load ~6 vs ~20ms
# for one sha256sum over the same bytes. So: one sha256sum process
# per file set (its output lines bind path+content), no `cut` forks
# (bash strips the filename), compiler+std in a single memoized
# toolchain hash, and reflink copies where the filesystem allows.
# Key/memo formats changed vs S4: old cache entries simply miss once
# and age out under the 16-entry cap; nothing stale can hit.
# Content hash of a file set, memoized in the cache dir under a stat
# fingerprint (path/size/mtime/inode) so the 107MB compiler binary is
# hashed once, not per build. A fingerprint collision would need an
# in-place swap preserving all four; the cache is opt-in dev/test only.
memo_hash() {
  local fp memo tmp
  fp="$(stat -c '%n %s %y %i' "$@" | sha256sum)"; fp="${fp%% *}"
  memo="$CACHE_DIR/toolchain2-$fp"
  if [ -f "$memo" ]; then cat "$memo"; return; fi
  tmp="$memo.tmp.$$"
  sha256sum "$@" | sha256sum > "$tmp"
  # Store only the digest, not sha256sum's "hash  -" line.
  read -r fp _ < "$tmp"; printf '%s\n' "$fp" > "$tmp"
  mv -f "$tmp" "$memo"
  cat "$memo"
}
STD_FILES=()
for n in core os global access alloc heap std; do
  for e in rti rtc rtg rts; do STD_FILES+=("$P/$n.$e"); done
done
# Hash this script by basename: we already cd'ed to its directory,
# and "$0" as given may not resolve from here (rattle/build.sh run
# from the repo root), which used to drop the script from the key.
SRC_HASH="$(find src c \( -name '*.rt' -o -name '*.c' -o -name '*.h' \) \
            -type f -print0 | sort -z \
            | xargs -0 sha256sum -- "$(basename "$0")" | sha256sum)"
SRC_HASH="${SRC_HASH%% *}"
KEY="$(printf '%s\n%s\nthreads=%s fuel=%s cc=%s\n' "$SRC_HASH" \
        "$(memo_hash "$RATTLE" "${STD_FILES[@]}")" \
        "${DUCK_RATTLE_THREADS:-default}" "${DUCK_RATTLE_FUEL:-default}" \
        "$("$CC" --version 2>/dev/null | head -n 1)" \
        | sha256sum)"
KEY="${KEY%% *}"
BIN="$CACHE_DIR/$KEY.bin"
SUM="$CACHE_DIR/$KEY.sha"
if [ -f "$BIN" ] && [ -f "$SUM" ]; then
  STORED="$(sha256sum "$BIN")"; STORED="${STORED%% *}"
  if [ "$STORED" = "$(cat "$SUM")" ]; then
    TMP_OUT="$OUT.cachetmp.$$"
    cp --reflink=auto "$BIN" "$TMP_OUT"
    chmod +x "$TMP_OUT"
    mv -f "$TMP_OUT" "$OUT"
    echo "build.sh: cache hit $KEY (no compile ran; DUCK_RATTLE_CACHE=1)" >&2
    exit 0
  fi
fi
build_once
# Store atomically; concurrent identical builds store identical bytes
# (output is deterministic, verified S4), last rename wins.
TMP_BIN="$BIN.tmp.$$"
cp --reflink=auto "$OUT" "$TMP_BIN"
STORED="$(sha256sum "$TMP_BIN")"; printf '%s\n' "${STORED%% *}" > "$SUM.tmp.$$"
mv -f "$TMP_BIN" "$BIN"
mv -f "$SUM.tmp.$$" "$SUM"
# Keep the newest 16 entries; races here only drop a cache entry.
ls -t "$CACHE_DIR"/*.bin 2>/dev/null | tail -n +17 | while read -r old; do
  rm -f "$old" "${old%.bin}.sha"
done
