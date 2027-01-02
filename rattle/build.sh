#!/bin/bash
# Build duck-rattle against the precompiled Rattle std (.rti).
# Never pass std source roots: that recompiles ~200k lines of std
# on every build (see rattle-tutorial.md section 3/4).
#
# Usage:
#   ./build.sh [OUT]                 one-shot build (default OUT=duck-rattle)
#   ./build.sh --incremental [OUT]   resident session: first build, then one
#                                    rebuild per stdin line, printing ok/failed
#   ./build.sh --watch [OUT]         resident session: rebuild on file change
#   ./build-dev.sh [OUT]             shorthand for --watch, OUT in /tmp
#
# The resident modes are the dev loop (measured 2027-01-02, 97k-line crate,
# shared 4-core box): a leaf body change rebuilds in ~25ms median and a
# no-change/comment-only rebuild in ~0-2ms, vs ~1.9s median one-shot.
# Their state is in-process only -- no cache directory is written beside
# OUT or anywhere else, so nothing needs gitignoring. The price:
#   * the first build is slower than one-shot (~3.6s vs ~1.9s median) and
#     the process stays resident at ~0.5GiB RSS, so one-shot invocations
#     (CI, tests, release) must NOT use these modes;
#   * the product is a ~24MB dev binary (one-shot: ~2.9MB) -- never ship
#     or accept it; finish with a plain ./build.sh;
#   * a failed rebuild DELETES OUT until the next successful rebuild
#     (one-shot failures delete OUT too), and when stderr is a pipe the
#     diagnostics may arrive after the `failed` line, so script drivers
#     should not treat `failed` as "stderr done".
# Parallelism needs no flag: `build` already uses up to one thread per
# processor by default (--threads 1 measured ~2x slower). Set
# DUCK_RATTLE_THREADS=N only to cap it on a shared box.
set -eu
cd "$(dirname "$0")"
MODE=""
case "${1:-}" in
  --incremental|--watch)
    MODE="$1"; shift
    echo "build.sh: $MODE resident dev session (Ctrl-C to stop);" \
         "product is a dev binary, release/acceptance still needs ./build.sh" >&2
    ;;
  --help|-h)
    echo "usage: $0 [--incremental|--watch] [OUT]" >&2
    exit 0
    ;;
esac
RATTLE="${RATTLE:-$HOME/workspace/local-tools/rattle-3237c1496/rattle}"
P="${RATTLE_STDLIB:-$HOME/workspace/local-tools/rattle-stdlib-prebuilt}"
OUT="${1:-duck-rattle}"
EXTRA=()
[ -n "$MODE" ] && EXTRA+=("$MODE")
[ -n "${DUCK_RATTLE_THREADS:-}" ] && EXTRA+=(--threads "$DUCK_RATTLE_THREADS")
exec "$RATTLE" build "${EXTRA[@]}" --crate-name duck_rattle --output "$OUT" --unproved \
  --library-crates core,os,global,access,alloc,heap,std \
  core="$P/core.rti" \
  os="$P/os.rti,core" \
  global="$P/global.rti,core" \
  access="$P/access.rti,core,os" \
  alloc="$P/alloc.rti,core,global" \
  heap="$P/heap.rti,core,access,os" \
  std="$P/std.rti,core,access,alloc,global,heap,os" \
  duck_rattle=src/main.rt,core,std
