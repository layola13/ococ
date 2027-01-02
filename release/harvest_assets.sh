#!/usr/bin/env bash
# harvest_assets.sh -- normalize harvested CI artifacts into a
# release directory with canonical asset names.
#
# Why this exists: release assets are harvested by hand from CI
# artifacts and renamed before upload (no workflow has a tag
# trigger).  The names in the wild differ per source:
#   CI artifact file   special-opencode-fast-<slot>.tar.gz
#   0.1.194 release    opencode-fast-<slot>.tar.gz
#   0.1.204 release    opencode-<slot>.tar.gz
# Hand-renaming is how a slot gets duplicated under two names,
# a stale plugin package slips in, or an extra archive (the
# retired -nopie variant) rides along unnoticed.  This script
# takes the directory the artifacts were downloaded/extracted
# into (flat, or one subdirectory per artifact as gh run
# download produces), validates every payload-looking file
# against the known slot set, and copies it into a fresh output
# directory under the canonical name opencode-<slot>.<ext>
# (plugins keep <name>-plugin-<version>-linux-x64.tgz).
#
# Rules:
#   - Known slots: linux-x64 / linux-arm64 / darwin-arm64
#     (.tar.gz), windows-x64 (.zip), android-termux-musl-arm64
#     (.tar.gz), each full / -lite16m / -lite10m; plus the five
#     plugin packages cxu / cxu-savmtool / swarm / savm-safe /
#     priten-rule.  A slot with the wrong archive extension is
#     an error, not a rename.
#   - Two sources mapping to the same canonical name (e.g. the
#     same slot harvested as both special-... and opencode-...)
#     is an error naming both; nothing is copied.
#   - A plugin package whose version differs from --version is
#     an error (stale harvest), not a rename.
#   - Unknown archives (*.tar.gz / *.tgz / *.zip / *.tar.xz)
#     are errors: the output must be exactly the upload set.
#     The retired opencode-fast-linux-x64-nopie.tar.gz fails
#     here on purpose.
#   - Known non-payload files are skipped and reported:
#     *.sha256 sidecars, *.debug, checksums manifests,
#     install.sh, latest.txt, cli-*.tgz, *.deb, and any other
#     non-archive file.
#   - The output directory must not exist or be empty; it is
#     only created after the whole input validates, so a failed
#     harvest leaves no partial release directory.
#   - With --mode, after copying it runs make_checksums.sh and
#     check_release_assets.sh --strict on the output, so
#     harvest -> manifest -> completeness gate is one command;
#     a gate failure (e.g. a missing slot) exits nonzero with
#     the copied files left in place for inspection.
#
# Usage:
#   release/harvest_assets.sh --version 0.1.205 \
#       [--mode linux-x64|five-platform] [--with-plugins] \
#       <artifact-dir> <output-dir>
#
# Exit: 0 ok, 1 validation/gate failure, 2 usage error.
set -u

VERSION=""
MODE=""
WITH_PLUGINS=0
INPUT=""
OUTPUT=""

while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION="${2:-}"; shift 2 ;;
        --mode) MODE="${2:-}"; shift 2 ;;
        --with-plugins) WITH_PLUGINS=1; shift ;;
        --help|-h)
            sed -n '2,52p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        -*) echo "unknown option: $1" >&2; exit 2 ;;
        *)
            if [ -z "$INPUT" ]; then INPUT="$1"
            elif [ -z "$OUTPUT" ]; then OUTPUT="$1"
            else echo "usage: $0 --version <ver> [--mode <mode>] [--with-plugins] <artifact-dir> <output-dir>" >&2; exit 2
            fi
            shift ;;
    esac
done

if [ -z "$VERSION" ] || [ -z "$INPUT" ] || [ -z "$OUTPUT" ] || [ ! -d "$INPUT" ]; then
    echo "usage: $0 --version <ver> [--mode linux-x64|five-platform] [--with-plugins] <artifact-dir> <output-dir>" >&2
    exit 2
fi
case "$MODE" in
    ""|linux-x64|five-platform) ;;
    *) echo "unknown mode: $MODE (want linux-x64 or five-platform)" >&2; exit 2 ;;
esac
if [ "$WITH_PLUGINS" -eq 1 ] && [ "$MODE" != "five-platform" ]; then
    echo "--with-plugins only applies to --mode five-platform" >&2
    exit 2
fi

# Refuse output == input or nested inside it: the scan must see
# only harvested artifacts, never its own output.
INPUT_ABS="$(cd "$INPUT" && pwd)"
case "$OUTPUT" in
    /*) OUTPUT_ABS="$OUTPUT" ;;
    *) OUTPUT_ABS="$PWD/$OUTPUT" ;;
esac
case "$OUTPUT_ABS" in
    "$INPUT_ABS"|"$INPUT_ABS"/*)
        echo "error: output dir must not be the input dir or inside it: $OUTPUT" >&2
        exit 2 ;;
esac
if [ -e "$OUTPUT" ] && [ ! -d "$OUTPUT" ]; then
    echo "error: output exists and is not a directory: $OUTPUT" >&2
    exit 2
fi
if [ -d "$OUTPUT" ] && [ -n "$(ls -A "$OUTPUT")" ]; then
    echo "error: output dir is not empty (refusing to overwrite): $OUTPUT" >&2
    exit 2
fi

# classify <basename>: prints the canonical release name, or
# SKIP, or ERROR:<reason>.
classify() {
    name="$1"
    case "$name" in
        *.sha256|*.debug|checksums.txt|checksums-*.txt|latest.txt|cli-*.tgz|*.deb)
            echo "SKIP"; return ;;
        install.sh)
            echo "install.sh"; return ;;
    esac
    # Plugin packages keep their name; version must match.
    # Seven plugins x the four platforms with a plugin leg
    # (android termux has none yet).
    for p in cxu cxu-savmtool swarm savm-safe priten-rule openairouter cxu-web repomap; do
        for plat in linux-x64 linux-arm64 darwin-arm64 windows-x64; do
            case "$name" in
                "$p-plugin-$VERSION-$plat.tgz")
                    echo "$name"; return ;;
                "$p-plugin-"*"-$plat.tgz")
                    echo "ERROR:stale plugin package $name (want $p-plugin-$VERSION-$plat.tgz)"
                    return ;;
            esac
        done
    done
    # Platform slots under any of the three known prefixes.
    rest=""
    for prefix in special-opencode-fast- opencode-fast- opencode-; do
        case "$name" in
            "$prefix"*) rest="${name#$prefix}"; break ;;
        esac
    done
    if [ -n "$rest" ]; then
        for platform in linux-x64 linux-arm64 darwin-arm64 windows-x64 android-termux-musl-arm64; do
            case "$platform" in
                windows-x64) want_ext="zip" ;;
                *) want_ext="tar.gz" ;;
            esac
            for suffix in "" "-lite16m" "-lite10m"; do
                if [ "$rest" = "$platform$suffix.$want_ext" ]; then
                    echo "opencode-$platform$suffix.$want_ext"
                    return
                fi
                case "$rest" in
                    "$platform$suffix."*)
                        echo "ERROR:wrong archive extension for slot $platform$suffix: $name (want .$want_ext)"
                        return ;;
                esac
            done
        done
    fi
    case "$name" in
        *.tar.gz|*.tgz|*.zip|*.tar.xz)
            echo "ERROR:unknown archive $name (not a known release slot or plugin package)" ;;
        *)
            echo "SKIP" ;;
    esac
}

PLAN="$(mktemp)"
trap 'rm -f "$PLAN"' EXIT
FAIL=0
COUNT=0
while IFS= read -r -d '' path; do
    name="${path##*/}"
    result="$(classify "$name")"
    case "$result" in
        SKIP)
            echo "skip    $path" ;;
        ERROR:*)
            echo "error   ${result#ERROR:} (at $path)" >&2
            FAIL=1 ;;
        *)
            # Collision: same canonical name from two sources.
            existing="$(awk -F '\t' -v n="$result" '$1 == n {print $2; exit}' "$PLAN")"
            if [ -n "$existing" ]; then
                echo "error   duplicate slot $result: $existing and $path" >&2
                FAIL=1
            else
                printf '%s\t%s\n' "$result" "$path" >> "$PLAN"
                COUNT=$((COUNT + 1))
            fi
            ;;
    esac
done < <(find "$INPUT" -type f -print0 | sort -z)

if [ "$FAIL" -ne 0 ]; then
    echo "FAIL: harvest validation failed, nothing copied" >&2
    exit 1
fi
if [ "$COUNT" -eq 0 ]; then
    echo "error: no release payload files found under $INPUT" >&2
    exit 1
fi

mkdir -p "$OUTPUT"
while IFS="$(printf '\t')" read -r canonical source; do
    [ -n "$canonical" ] || continue
    cp -p "$source" "$OUTPUT/$canonical" || exit 1
    echo "harvest $source -> $OUTPUT/$canonical"
done < "$PLAN"
echo "harvested $COUNT asset(s) into $OUTPUT"

if [ -n "$MODE" ]; then
    HERE="$(cd "$(dirname "$0")" && pwd)"
    bash "$HERE/make_checksums.sh" --version "$VERSION" "$OUTPUT" || exit 1
    if [ "$WITH_PLUGINS" -eq 1 ]; then
        bash "$HERE/check_release_assets.sh" --version "$VERSION" \
            --mode "$MODE" --with-plugins --strict "$OUTPUT"
    else
        bash "$HERE/check_release_assets.sh" --version "$VERSION" \
            --mode "$MODE" --strict "$OUTPUT"
    fi
    exit $?
fi
