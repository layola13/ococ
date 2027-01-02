#!/bin/bash
# Dev loop: resident --watch session (see build.sh header).
# Default OUT is /tmp/duck-rattle-dev, deliberately not
# ./duck-rattle: the resident product is a ~24MB dev binary
# whose C kernels are stubs that always refuse, so seal/scan
# run the pure-Rattle fallback (same results, pure speed) --
# it must not be mistaken for the one-shot release/acceptance
# binary. Pass OUT to override; use a unique OUT per
# concurrent session. No cache files are written anywhere
# (the shadow src copy lives in a temp dir, removed on exit).
# Batch13 S7: if /tmp has <64MiB free (it is a small
# shared tmpfs on this box and filled to 100% during
# the batch) and /dev/shm has >=256MiB free, the
# default OUT moves to /dev/shm/duck-rattle-dev --
# the echo below always names the actual path. An
# explicit OUT always wins.
# Batch15 S5 (see build.sh header): dirname is
# a bash expansion, free-space probes are one
# stat -f each instead of df|awk.
set -eu
case "$0" in
  */*) _dir="${0%/*}"; cd "${_dir:-/}" ;;
esac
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
OUT="${1:-/tmp/duck-rattle-dev}"
if [ -z "${1:-}" ] && [ -d /dev/shm ] && [ -w /dev/shm ]; then
  _tmp_free="$(free_kib /tmp)"
  _shm_free="$(free_kib /dev/shm)"
  case "$_tmp_free:$_shm_free" in
    *[!0-9:]*|:*|*:) ;;
    *)
      if [ "$_tmp_free" -lt 65536 ] && [ "$_shm_free" -ge 262144 ]; then
        OUT=/dev/shm/duck-rattle-dev
      fi
      ;;
  esac
fi
echo "build-dev.sh: watching src/, dev binary at $OUT" >&2
exec ./build.sh --watch "$OUT"
