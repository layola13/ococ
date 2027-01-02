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
set -eu
cd "$(dirname "$0")"
OUT="${1:-/tmp/duck-rattle-dev}"
echo "build-dev.sh: watching src/, dev binary at $OUT" >&2
exec ./build.sh --watch "$OUT"
