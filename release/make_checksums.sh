#!/usr/bin/env bash
# make_checksums.sh -- generate checksums-<version>.txt for a
# harvested release asset directory.
#
# Why this exists: release/build.sh writes a checksums.txt, but
# only for its own single-platform outputs.  A release directory
# assembled by harvesting CI artifacts (five platforms, lite
# tiers, plugin packages) had no manifest generator, and the
# 0.1.194 / 0.1.204 Releases shipped with no checksums manifest
# uploaded at all.  Run this on the harvest directory (exactly
# the upload set) before release/check_release_assets.sh; the
# gate then verifies every payload has an entry and that the
# recorded hash matches the file on disk.
#
# Usage:
#   release/make_checksums.sh --version 0.1.204 <asset-dir>
#
# Writes <asset-dir>/checksums-<version>.txt in sha256sum
# format ("<hash>  <name>"), one line per regular file in the
# directory (top level only), sorted by name.  Existing
# checksums manifests (checksums.txt, checksums-*.txt) are
# excluded so re-running is idempotent.  Exit: 0 ok, 1 no
# payload files / no sha256 tool, 2 usage error.
set -u

VERSION=""
TARGET=""

while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION="${2:-}"; shift 2 ;;
        --help|-h)
            sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        -*) echo "unknown option: $1" >&2; exit 2 ;;
        *)
            if [ -n "$TARGET" ]; then
                echo "usage: $0 --version <ver> <asset-dir>" >&2
                exit 2
            fi
            TARGET="$1"; shift ;;
    esac
done

if [ -z "$VERSION" ] || [ -z "$TARGET" ] || [ ! -d "$TARGET" ]; then
    echo "usage: $0 --version <ver> <asset-dir>" >&2
    exit 2
fi

if command -v sha256sum >/dev/null 2>&1; then
    SHA="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
    SHA="shasum -a 256"
else
    echo "error: no sha256sum/shasum found, cannot write manifest" >&2
    exit 1
fi

MANIFEST="checksums-$VERSION.txt"
TMP="$TARGET/.$MANIFEST.tmp.$$"
trap 'rm -f "$TMP"' EXIT
: > "$TMP"

COUNT=0
# Top-level regular files only, NUL-delimited so names with
# spaces survive; sorted for a stable, diffable manifest.
while IFS= read -r -d '' path; do
    name="${path##*/}"
    case "$name" in
        checksums.txt|checksums-*.txt|.checksums-*.tmp.*) continue ;;
    esac
    (cd "$TARGET" && $SHA -- "$name") >> "$TMP" || exit 1
    COUNT=$((COUNT + 1))
done < <(find "$TARGET" -maxdepth 1 -type f -print0 | sort -z)

if [ "$COUNT" -eq 0 ]; then
    echo "error: no payload files in $TARGET, manifest not written" >&2
    exit 1
fi

mv "$TMP" "$TARGET/$MANIFEST"
trap - EXIT
echo "wrote $TARGET/$MANIFEST ($COUNT entries)"
