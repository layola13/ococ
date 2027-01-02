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
#     With a directory input the recorded hashes are verified
#     against the files on disk; generate the manifest for a
#     harvested directory with release/make_checksums.sh.
#
# Asset naming (verified 2026-12-27 against the real GitHub
# Release asset lists, after the first version of this gate
# false-positived on them): 0.1.204 linux-x64 assets are
# opencode-linux-x64*.tar.gz; the 0.1.194 five-platform assets
# are opencode-fast-<platform>* for every platform (incl.
# windows .zip and android termux), plus a cxu plugin tgz and
# an opencode-fast-linux-x64-nopie.tar.gz extra.  CI artifacts
# are special-opencode-fast-<platform>*.  Each platform slot
# therefore accepts all three prefixes; the slot is what must
# be present, under any of those names.
#
# Checksums: neither the 0.1.194 nor the 0.1.204 Release
# actually uploaded a checksums manifest (it existed only in
# the local dist dir), so the default requirement below is a
# forward-looking release-process rule: upload
# checksums-<version>.txt with the assets.  Auditing a
# historical release that predates the rule needs
# --allow-no-checksums, which downgrades the missing manifest
# to a note; payload completeness is still enforced.
#
# Plugin package identity: since e645cc79 each shipped plugin
# tarball carries <name>/VERSION and <name>/manifest.json
# (name/version/platform) written by its package.sh, so the
# version survives extraction.  In directory mode this gate
# opens every expected plugin tgz and verifies both files
# against --version; a package whose inner version disagrees
# with its filename (stale harvest, wrong package.sh argument)
# fails.  Packages built before VERSION was shipped (0.1.205
# and earlier) have neither file: auditing those from a
# directory needs --allow-no-plugin-version, which downgrades
# the missing files to a note; a present-but-wrong version
# still fails.  List-file input has no tarballs to open, so
# the inner check is skipped there (noted in the output).
#
# Usage:
#   release/check_release_assets.sh --version 0.1.204 \
#       --mode linux-x64 <asset-dir>
#   release/check_release_assets.sh --version 0.1.194 \
#       --mode five-platform <asset-dir|asset-list-file>
#   Options: --with-plugins (five-platform only),
#            --allow-no-checksums (historical audit: missing
#              manifest is a note, not a failure),
#            --allow-no-plugin-version (historical audit:
#              plugin tarballs without VERSION/manifest.json
#              are a note, not a failure),
#            --checksums <file> (manifest to verify entries in;
#              default: found inside the asset dir),
#            --strict (extra files also fail; default report only,
#              because a dist dir legitimately holds cli-*.tgz,
#              install.sh, *.debug etc. that are not release assets)
#
# Exit: 0 complete, 1 missing asset / missing checksum entry /
# plugin inner-version mismatch / (with --strict) extra file,
# 2 usage error.
set -u

VERSION=""
MODE=""
WITH_PLUGINS=0
STRICT=0
CHECKSUMS=""
ALLOW_NO_CHECKSUMS=0
ALLOW_NO_PLUGIN_VERSION=0
TARGET=""

usage() {
    sed -n '2,86p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION="${2:-}"; shift 2 ;;
        --mode) MODE="${2:-}"; shift 2 ;;
        --with-plugins) WITH_PLUGINS=1; shift ;;
        --strict) STRICT=1; shift ;;
        --allow-no-checksums) ALLOW_NO_CHECKSUMS=1; shift ;;
        --allow-no-plugin-version) ALLOW_NO_PLUGIN_VERSION=1; shift ;;
        --checksums) CHECKSUMS="${2:-}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        --) shift; TARGET="${1:-}"; shift ;;
        -*) echo "unknown option: $1" >&2; exit 2 ;;
        *) TARGET="$1"; shift ;;
    esac
done

if [ -z "$VERSION" ] || [ -z "$MODE" ] || [ -z "$TARGET" ]; then
    echo "usage: $0 --version <ver> --mode <linux-x64|five-platform> [--with-plugins] [--strict] [--allow-no-checksums] [--checksums <file>] <dir|list-file>" >&2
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
    # $1 platform key, $2 archive ext.  Prefixes seen in the
    # wild: opencode-<p> (0.1.204 linux-x64), opencode-fast-<p>
    # (0.1.194 five-platform), special-opencode-fast-<p> (CI
    # artifact name, pre-rename harvest).
    for suffix in "" "-lite16m" "-lite10m"; do
        case "$suffix" in
            "") label="$1 full" ;;
            *) label="$1 ${suffix#-}" ;;
        esac
        add_slot "$label|opencode-$1$suffix.tar.$2|opencode-fast-$1$suffix.tar.$2|special-opencode-fast-$1$suffix.tar.$2"
    done
}
# windows/android names do not fit the .tar.<ext> shape; spell out.
windows_slots() {
    for suffix in "" "-lite16m" "-lite10m"; do
        case "$suffix" in
            "") label="windows-x64 full" ;;
            *) label="windows-x64 ${suffix#-}" ;;
        esac
        add_slot "$label|opencode-windows-x64$suffix.zip|opencode-fast-windows-x64$suffix.zip|special-opencode-fast-windows-x64$suffix.zip"
    done
}
android_slots() {
    # Canonical harvest name is opencode-android-... (see
    # release/harvest_assets.sh); the fast/special forms are the
    # 0.1.194 release and CI artifact names.
    add_slot "android-termux-musl-arm64 full|opencode-android-termux-musl-arm64.tar.gz|opencode-fast-android-termux-musl-arm64.tar.gz|special-opencode-fast-android-termux-musl-arm64.tar.gz"
    add_slot "android-termux-musl-arm64 lite16m|opencode-android-termux-musl-arm64-lite16m.tar.gz|opencode-fast-android-termux-musl-arm64-lite16m.tar.gz|special-opencode-fast-android-termux-musl-arm64-lite16m.tar.gz"
    add_slot "android-termux-musl-arm64 lite10m|opencode-android-termux-musl-arm64-lite10m.tar.gz|opencode-fast-android-termux-musl-arm64-lite10m.tar.gz|special-opencode-fast-android-termux-musl-arm64-lite10m.tar.gz"
}
PLUGIN_NAMES="cxu cxu-savmtool swarm savm-safe priten-rule openairouter"
plugin_slots() {
    for p in $PLUGIN_NAMES; do
        add_slot "plugin $p|$p-plugin-$VERSION-linux-x64.tgz"
    done
}

if [ "$MODE" = "linux-x64" ]; then
    platform_slots "linux-x64" "gz"
    plugin_slots
else
    platform_slots "linux-x64" "gz"
    platform_slots "linux-arm64" "gz"
    platform_slots "darwin-arm64" "gz"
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
elif [ "$ALLOW_NO_CHECKSUMS" -eq 1 ]; then
    echo "note    no checksums manifest (allowed by --allow-no-checksums; historical releases 0.1.194/0.1.204 uploaded none)"
else
    FAIL=1
    echo "MISSING checksums manifest (expected one of: checksums-$VERSION.txt checksums.txt; upload it with the assets, or --allow-no-checksums for a historical audit)"
fi

if [ -n "$MANIFEST" ]; then
    if [ ! -f "$MANIFEST" ]; then
        FAIL=1
        echo "MISSING checksums manifest file: $MANIFEST"
    else
        # sha256sum format: "<hash>  <name>" (name may carry a
        # leading '*' binary marker or a path prefix).
        ENTRIES="$(awk '{n=$2; sub(/^\*/,"",n); sub(/.*\//,"",n); print $1, n}' "$MANIFEST")"
        # With a directory input, also verify the recorded hash
        # against the file on disk: a manifest generated before
        # an asset was re-harvested/replaced must not pass on
        # entry names alone.  List-file input has no files to
        # hash, so it stays name-only (noted below).
        SHA=""
        if [ "$IS_DIR" -eq 1 ]; then
            if command -v sha256sum >/dev/null 2>&1; then
                SHA="sha256sum"
            elif command -v shasum >/dev/null 2>&1; then
                SHA="shasum -a 256"
            else
                echo "note    no sha256sum/shasum: checksum hashes not verified"
            fi
        fi
        for name in $FOUND_NAMES; do
            [ -n "$name" ] || continue
            want="$(printf '%s\n' "$ENTRIES" | awk -v n="$name" '$2 == n {print $1; exit}')"
            if [ -z "$want" ]; then
                FAIL=1
                echo "MISSING checksum entry for: $name (in $MANIFEST)"
            elif [ -n "$SHA" ]; then
                got="$(cd "$TARGET" && $SHA -- "$name" | awk '{print $1}')"
                if [ "$got" = "$want" ]; then
                    echo "ok      checksum entry: $name (hash verified)"
                else
                    FAIL=1
                    echo "CHECKSUM MISMATCH for: $name (manifest $want, file $got; regenerate with release/make_checksums.sh)"
                fi
            else
                echo "ok      checksum entry: $name"
            fi
        done
    fi
elif [ "$IS_DIR" -eq 0 ] && [ -z "$CHECKSUMS" ]; then
    echo "note    list-file input without --checksums: manifest presence checked, entries not verified"
fi

# ---- plugin package identity (VERSION + manifest.json) ----
# Only expected plugin slots that were found are opened, so a
# five-platform set without --with-plugins does not inspect a
# stray plugin tgz (it is reported as extra below instead).
for p in $PLUGIN_NAMES; do
    pkg="$p-plugin-$VERSION-linux-x64.tgz"
    printf '%s\n' "$FOUND_NAMES" | grep -qxF "$pkg" || continue
    if [ "$IS_DIR" -eq 0 ]; then
        echo "note    plugin version not verified for $pkg (list-file input has no tarball to open)"
        continue
    fi
    entries="$(tar -tzf "$TARGET/$pkg" 2>/dev/null)"
    if [ -z "$entries" ]; then
        FAIL=1
        echo "PLUGIN PACKAGE UNREADABLE: $pkg (not a readable .tgz)"
        continue
    fi
    inner_version=""
    if printf '%s\n' "$entries" | grep -qxF "$p/VERSION"; then
        inner_version="$(tar -xzOf "$TARGET/$pkg" "$p/VERSION" 2>/dev/null \
            | tr -d ' \t\r\n')"
    fi
    manifest=""
    if printf '%s\n' "$entries" | grep -qxF "$p/manifest.json"; then
        manifest="$(tar -xzOf "$TARGET/$pkg" "$p/manifest.json" 2>/dev/null)"
    fi
    if [ -z "$inner_version" ] || [ -z "$manifest" ]; then
        if [ "$ALLOW_NO_PLUGIN_VERSION" -eq 1 ]; then
            echo "note    $pkg has no VERSION/manifest.json (allowed by --allow-no-plugin-version; pre-e645cc79 package)"
        else
            FAIL=1
            echo "MISSING plugin version files in $pkg (expected $p/VERSION and $p/manifest.json; --allow-no-plugin-version for a historical audit)"
        fi
        continue
    fi
    pkg_ok=1
    if [ "$inner_version" != "$VERSION" ]; then
        FAIL=1; pkg_ok=0
        echo "PLUGIN VERSION MISMATCH in $pkg: $p/VERSION says $inner_version, expected $VERSION"
    fi
    version_re="$(printf '%s' "$VERSION" | sed 's/\./\\./g')"
    for field in "\"name\"[[:space:]]*:[[:space:]]*\"$p\"" \
                 "\"version\"[[:space:]]*:[[:space:]]*\"$version_re\"" \
                 "\"platform\"[[:space:]]*:[[:space:]]*\"linux-x64\""; do
        if ! printf '%s' "$manifest" | grep -qE "$field"; then
            FAIL=1; pkg_ok=0
            echo "PLUGIN MANIFEST MISMATCH in $pkg: $p/manifest.json lacks $field (got: $manifest)"
        fi
    done
    [ "$pkg_ok" -eq 1 ] && \
        echo "ok      plugin version: $pkg (VERSION + manifest.json = $VERSION)"
done

# ---- lite packages carry no plugins (user 2027-01-02) ----
# Lite (all tiers/platforms) ships no plugin host and no plugin
# packages: a lite archive must contain no plugin payload at
# all. Directory mode opens every found lite archive and fails
# on any plugin-shaped entry; list-file mode cannot open
# archives and notes the skip.
for name in $FOUND_NAMES; do
    [ -n "$name" ] || continue
    case "$name" in
        *lite16m*|*lite10m*) ;;
        *) continue ;;
    esac
    if [ "$IS_DIR" -eq 0 ]; then
        echo "note    lite no-plugins not verified for $name (list-file input has no archive to open)"
        continue
    fi
    case "$name" in
        *.zip)
            entries="$(unzip -Z1 "$TARGET/$name" 2>/dev/null || python3 -c 'import sys,zipfile; print("\n".join(zipfile.ZipFile(sys.argv[1]).namelist()))' "$TARGET/$name" 2>/dev/null)"
            ;;
        *)
            entries="$(tar -tzf "$TARGET/$name" 2>/dev/null)"
            ;;
    esac
    if [ -z "$entries" ]; then
        FAIL=1
        echo "LITE PACKAGE UNREADABLE: $name (not a readable archive)"
        continue
    fi
    bad="$(printf '%s\n' "$entries" | grep -E '(^|/)plugins?(/|$)|-plugin-|(^|/)(cxu|cxu-savmtool|cxu-web|swarm|savm-safe|priten-rule|openairouter|ocmini|axonhub|kilomodel|codex-skin|muse-mode)(/|$)' || true)"
    if [ -n "$bad" ]; then
        FAIL=1
        echo "LITE PACKAGE CONTAINS PLUGIN PAYLOAD: $name"
        printf '%s\n' "$bad" | sed 's/^/    /'
    else
        echo "ok      lite no plugins: $name"
    fi
done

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
