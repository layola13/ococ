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
#     newest 16 entries kept. Resident modes bypass it.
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
[ -n "${DUCK_RATTLE_FUEL:-}" ] && EXTRA+=(--fuel "$DUCK_RATTLE_FUEL")

ARGS=(build "${EXTRA[@]}" --crate-name duck_rattle --output "$OUT" --unproved
  --library-crates core,os,global,access,alloc,heap,std
  core="$P/core.rti"
  os="$P/os.rti,core"
  global="$P/global.rti,core"
  access="$P/access.rti,core,os"
  alloc="$P/alloc.rti,core,global"
  heap="$P/heap.rti,core,access,os"
  std="$P/std.rti,core,access,alloc,global,heap,os"
  duck_rattle=src/main.rt,core,std)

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
  exec "$RATTLE" "${ARGS[@]}"
fi

mkdir -p "$CACHE_DIR"
# Content hash of a file set, memoized in the cache dir under a stat
# fingerprint (path/size/mtime/inode) so the 107MB compiler binary is
# hashed once, not per build. A fingerprint collision would need an
# in-place swap preserving all four; the cache is opt-in dev/test only.
memo_hash() {
  local fp memo tmp
  fp="$(stat -c '%n %s %y %i' "$@" | sha256sum | cut -d' ' -f1)"
  memo="$CACHE_DIR/toolchain-$fp"
  if [ -f "$memo" ]; then cat "$memo"; return; fi
  tmp="$memo.tmp.$$"
  cat "$@" | sha256sum | cut -d' ' -f1 > "$tmp"
  mv -f "$tmp" "$memo"
  cat "$memo"
}
STD_FILES=()
for n in core os global access alloc heap std; do
  for e in rti rtc rtg rts; do STD_FILES+=("$P/$n.$e"); done
done
SRC_HASH="$({ find src -name '*.rt' -type f | sort | while read -r f; do
                echo "$f"; cat "$f"; done; cat "$0"; } | sha256sum | cut -d' ' -f1)"
KEY="$(printf '%s\n%s\n%s\nthreads=%s fuel=%s\n' "$SRC_HASH" \
        "$(memo_hash "$RATTLE")" "$(memo_hash "${STD_FILES[@]}")" \
        "${DUCK_RATTLE_THREADS:-default}" "${DUCK_RATTLE_FUEL:-default}" \
        | sha256sum | cut -d' ' -f1)"
BIN="$CACHE_DIR/$KEY.bin"
SUM="$CACHE_DIR/$KEY.sha"
if [ -f "$BIN" ] && [ -f "$SUM" ] \
   && [ "$(sha256sum "$BIN" | cut -d' ' -f1)" = "$(cat "$SUM")" ]; then
  TMP_OUT="$OUT.cachetmp.$$"
  cp "$BIN" "$TMP_OUT"
  chmod +x "$TMP_OUT"
  mv -f "$TMP_OUT" "$OUT"
  echo "build.sh: cache hit $KEY (no compile ran; DUCK_RATTLE_CACHE=1)" >&2
  exit 0
fi
"$RATTLE" "${ARGS[@]}"
# Store atomically; concurrent identical builds store identical bytes
# (output is deterministic, verified S4), last rename wins.
TMP_BIN="$BIN.tmp.$$"
cp "$OUT" "$TMP_BIN"
sha256sum "$TMP_BIN" | cut -d' ' -f1 > "$SUM.tmp.$$"
mv -f "$TMP_BIN" "$BIN"
mv -f "$SUM.tmp.$$" "$SUM"
# Keep the newest 16 entries; races here only drop a cache entry.
ls -t "$CACHE_DIR"/*.bin 2>/dev/null | tail -n +17 | while read -r old; do
  rm -f "$old" "${old%.bin}.sha"
done
