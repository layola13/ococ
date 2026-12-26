#!/usr/bin/env bash
# check_release_assets.sh -- release asset completeness gate.
#
# Why this exists: the 0.1.194 five-platform release shipped with
# the darwin-arm64 full asset missing (macos-15 runner queue
# cancelled that leg) and nothing caught it, because release
# assets are harvested by hand from CI artifacts and no workflow
# has a tag trigger or a completeness check.  Run this on the
# harvested directory (or a saved asset list) before publishing;
# it exits nonzero and names every missing asset.
#
# Expected-set derivation (evidence, 2026-12-26 audit):
#   linux-x64 mode = the actual 0.1.204 Linux x64 asset set,
#     verified against dist204/checksums-0.1.204.txt (8 payload
#     assets): opencode-linux-x64{,-lite16m,-lite10m}.tar.gz plus
#     the five plugin packages cxu / cxu-savmtool / swarm /
#     savm-safe / priten-rule as <name>-plugin-<ver>-linux-x64.tgz.
#   five-platform mode = 5 platforms x full/lite16m/lite10m = 15
#     payload assets (linux-x64, linux-arm64, darwin-arm64,
#     windows-x64, android termux-musl-arm64), matching the
#     0.1.194 shape: 15 files present including the checksums
#     manifest, i.e. 14 of 15 payloads, darwin-arm64 full absent.
#     Add --with-plugins for a future major release that also
#     ships the five linux-x64 plugin packages (20 payloads).
#   Both modes also require a checksums manifest
#     (checksums-<version>.txt, as in 0.1.204; plain
#     checksums.txt, the release/build.sh output name, is also
#     accepted) whose entries cover every payload asset present.
#
# Asset naming: linux-x64 release assets are renamed on harvest
# (opencode-linux-x64*.tar.gz) while windows keeps the CI
# artifact name (special-opencode-fast-windows-x64*.zip, see
# docs/WINDOWS.md) and android ships
# opencode-fast-android-termux-musl-arm64*.tar.gz (docs/ANDROID.md).
# The darwin-arm64 / linux-arm64 release-side names are not
# recorded in the repo, so each platform slot accepts either the
# opencode-<platform> release shape or the
# special-opencode-fast-<platform> CI artifact shape; the slot
# is what must be present, under either name.
#
# Usage:
#   release/check_release_assets.sh --version 0.1.204 \
#       --mode linux-x64 <asset-dir>
#   release/check_release_assets.sh --version 0.1.194 \
#       --mode five-platform <asset-dir|asset-list-file>
#   Options: --with-plugins (five-platform only),
#            --checksums <file> (manifest to verify entries in;
#              default: found inside the asset dir),
#            --strict (extra files also fail; default report only,
#              because a dist dir legitimately holds cli-*.tgz,
#              install.sh, *.debug etc. that are not release assets)
#
# Exit: 0 complete, 1 missing asset / missing checksum entry /
# (with --strict) extra file, 2 usage error.
set -u

VERSION=""
MODE=""
WITH_PLUGINS=0
STRICT=0
CHECKSUMS=""
TARGET=""

usage() {
    sed -n '2,55p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION="${2:-}"; shift 2 ;;
        --mode) MODE="${2:-}"; shift 2 ;;
        --with-plugins) WITH_PLUGINS=1; shift ;;
        --strict) STRICT=1; shift ;;
        --checksums) CHECKSUMS="${2:-}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        --) shift; TARGET="${1:-}"; shift ;;
        -*) echo "unknown option: $1" >&2; exit 2 ;;
        *) TARGET="$1"; shift ;;
    esac
done

if [ -z "$VERSION" ] || [ -z "$MODE" ] || [ -z "$TARGET" ]; then
    echo "usage: $0 --version <ver> --mode <linux-x64|five-platform> [--with-plugins] [--strict] [--checksums <file>] <dir|list-file>" >&2
    exit 2
fi
case "$MODE" in
    linux-x64|five-platform) ;;
    *) echo "unknown mode: $MODE (want linux-x64 or five-platform)" >&2; exit 2 ;;
esac

# ---- collect present file names (basenames) ----
PRESENT=""
IS_DIR=0
if [ -d "$TARGET" ]; then
    IS_DIR=1
    for f in "$TARGET"/*; do
        [ -f "$f" ] || continue
        PRESENT="$PRESENT
$(basename "$f")"
    done
elif [ -f "$TARGET" ]; then
    # Asset list file: one name per line, '#' comments and blank
    # lines ignored; paths are reduced to basenames.
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; esac
        PRESENT="$PRESENT
$(basename "$line")"
    done < "$TARGET"
else
    echo "target not found: $TARGET" >&2
    exit 2
fi

has() { printf '%s\n' "$PRESENT" | grep -qxF "$1"; }

# ---- expected slots: "slot-label|alias1|alias2|..." ----
SLOTS=""
add_slot() { SLOTS="$SLOTS
$1"; }

platform_slots() {
    # $1 platform key, $2 archive ext, $3 release prefix, $4 artifact prefix
    add_slot "$1 full|$3.tar.$2|$4.tar.$2"
    add_slot "$1 lite16m|$3-lite16m.tar.$2|$4-lite16m.tar.$2"
    add_slot "$1 lite10m|$3-lite10m.tar.$2|$4-lite10m.tar.$2"
}
# windows/android names do not fit the .tar.<ext> shape; spell out.
windows_slots() {
    add_slot "windows-x64 full|special-opencode-fast-windows-x64.zip|opencode-windows-x64.zip"
    add_slot "windows-x64 lite16m|special-opencode-fast-windows-x64-lite16m.zip|opencode-windows-x64-lite16m.zip"
    add_slot "windows-x64 lite10m|special-opencode-fast-windows-x64-lite10m.zip|opencode-windows-x64-lite10m.zip"
}
android_slots() {
    add_slot "android-termux-musl-arm64 full|opencode-fast-android-termux-musl-arm64.tar.gz|special-opencode-fast-android-termux-musl-arm64.tar.gz"
    add_slot "android-termux-musl-arm64 lite16m|opencode-fast-android-termux-musl-arm64-lite16m.tar.gz|special-opencode-fast-android-termux-musl-arm64-lite16m.tar.gz"
    add_slot "android-termux-musl-arm64 lite10m|opencode-fast-android-termux-musl-arm64-lite10m.tar.gz|special-opencode-fast-android-termux-musl-arm64-lite10m.tar.gz"
}
plugin_slots() {
    for p in cxu cxu-savmtool swarm savm-safe priten-rule; do
        add_slot "plugin $p|$p-plugin-$VERSION-linux-x64.tgz"
    done
}

if [ "$MODE" = "linux-x64" ]; then
    platform_slots "linux-x64" "gz" "opencode-linux-x64" "special-opencode-fast-linux-x64"
    plugin_slots
else
    platform_slots "linux-x64" "gz" "opencode-linux-x64" "special-opencode-fast-linux-x64"
    platform_slots "linux-arm64" "gz" "opencode-linux-arm64" "special-opencode-fast-linux-arm64"
    platform_slots "darwin-arm64" "gz" "opencode-darwin-arm64" "special-opencode-fast-darwin-arm64"
    windows_slots
    android_slots
    [ "$WITH_PLUGINS" -eq 1 ] && plugin_slots
fi

# ---- check slots ----
FAIL=0
FOUND_NAMES=""
EXPECTED_COUNT=0
FOUND_COUNT=0
OLD_IFS="$IFS"
IFS='
'
for slot in $SLOTS; do
    [ -n "$slot" ] || continue
    EXPECTED_COUNT=$((EXPECTED_COUNT + 1))
    label="${slot%%|*}"
    aliases="${slot#*|}"
    found=""
    IFS='|'
    for alias in $aliases; do
        if has "$alias"; then found="$alias"; break; fi
    done
    IFS='
'
    if [ -n "$found" ]; then
        FOUND_COUNT=$((FOUND_COUNT + 1))
        FOUND_NAMES="$FOUND_NAMES
$found"
        echo "ok      $label: $found"
    else
        FAIL=1
        echo "MISSING $label (expected one of: $(printf '%s' "$aliases" | tr '|' ' '))"
    fi
done
IFS="$OLD_IFS"

# ---- checksums manifest ----
MANIFEST=""
if [ -n "$CHECKSUMS" ]; then
    MANIFEST="$CHECKSUMS"
elif has "checksums-$VERSION.txt"; then
    [ "$IS_DIR" -eq 1 ] && MANIFEST="$TARGET/checksums-$VERSION.txt"
    echo "ok      checksums manifest: checksums-$VERSION.txt"
elif has "checksums.txt"; then
    [ "$IS_DIR" -eq 1 ] && MANIFEST="$TARGET/checksums.txt"
    echo "ok      checksums manifest: checksums.txt"
else
    FAIL=1
    echo "MISSING checksums manifest (expected one of: checksums-$VERSION.txt checksums.txt)"
fi

if [ -n "$MANIFEST" ]; then
    if [ ! -f "$MANIFEST" ]; then
        FAIL=1
        echo "MISSING checksums manifest file: $MANIFEST"
    else
        # sha256sum format: "<hash>  <name>" (name may carry a
        # leading '*' binary marker or a path prefix).
        ENTRIES="$(awk '{n=$2; sub(/^\*/,"",n); sub(/.*\//,"",n); print n}' "$MANIFEST")"
        for name in $FOUND_NAMES; do
            [ -n "$name" ] || continue
            if printf '%s\n' "$ENTRIES" | grep -qxF "$name"; then
                echo "ok      checksum entry: $name"
            else
                FAIL=1
                echo "MISSING checksum entry for: $name (in $MANIFEST)"
            fi
        done
    fi
elif [ "$IS_DIR" -eq 0 ] && [ -z "$CHECKSUMS" ]; then
    echo "note    list-file input without --checksums: manifest presence checked, entries not verified"
fi

# ---- extra files (present but not an expected asset/manifest) ----
EXTRA=""
for name in $PRESENT; do
    [ -n "$name" ] || continue
    case "$name" in
        "checksums-$VERSION.txt"|checksums.txt) continue ;;
    esac
    if printf '%s\n' "$FOUND_NAMES" | grep -qxF "$name"; then
        continue
    fi
    EXTRA="$EXTRA
$name"
done
if [ -n "$EXTRA" ]; then
    for name in $EXTRA; do
        [ -n "$name" ] || continue
        echo "extra   $name (not an expected $MODE asset)"
    done
    [ "$STRICT" -eq 1 ] && FAIL=1
fi

echo "----"
echo "mode=$MODE version=$VERSION payload $FOUND_COUNT/$EXPECTED_COUNT present"
if [ "$FAIL" -eq 0 ]; then
    echo "PASS: release asset set complete"
else
    echo "FAIL: release asset set incomplete (see MISSING lines above)"
fi
exit "$FAIL"
