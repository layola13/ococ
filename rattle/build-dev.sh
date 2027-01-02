#!/bin/bash
# Dev loop: resident --watch session (see build.sh header for the tradeoffs).
# Default OUT is /tmp/duck-rattle-dev, deliberately not ./duck-rattle: the
# resident product is a ~24MB dev binary and must not be mistaken for the
# one-shot release/acceptance binary. Pass OUT to override; use a unique
# OUT per concurrent session. No cache files are written anywhere.
set -eu
cd "$(dirname "$0")"
OUT="${1:-/tmp/duck-rattle-dev}"
echo "build-dev.sh: watching src/, dev binary at $OUT" >&2
exec ./build.sh --watch "$OUT"
