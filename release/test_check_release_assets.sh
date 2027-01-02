#!/usr/bin/env bash
# Self-test for release/check_release_assets.sh.  Builds fixture
# asset dirs in a temp dir; no network, no build artifacts.
# Run: bash release/test_check_release_assets.sh
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK="$ROOT/release/check_release_assets.sh"
MAKE_SUMS="$ROOT/release/make_checksums.sh"

# The gate verifies hashes against the files on disk, so
# checksum entries must carry each fixture file's real hash.
if command -v sha256sum >/dev/null 2>&1; then
    SHA256="sha256sum"
else
    SHA256="shasum -a 256"
fi
EMPTY_HASH="$(printf '' | $SHA256 | awk '{print $1}')"
file_hash() { $SHA256 -- "$1" | awk '{print $1}'; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

# make_plugin_tgz <path> <plugin> <inner-version|none>:
# a real plugin tarball in the package.sh shape (single top
# directory; VERSION + manifest.json unless inner is "none",
# the pre-e645cc79 shape).
make_plugin_tgz() {
    stage="$(mktemp -d)"
    mkdir -p "$stage/$2"
    : > "$stage/$2/server"
    if [ "$3" != "none" ]; then
        printf '%s\n' "$3" > "$stage/$2/VERSION"
        printf '{"name":"%s","version":"%s","platform":"linux-x64","server":"server","tui":"tui"}\n' \
            "$2" "$3" > "$stage/$2/manifest.json"
    fi
    tar czf "$1" -C "$stage" "$2"
    rm -rf "$stage"
}

# make_assets <dir> <version> <name...>: create asset files
# (empty, except plugin tarballs which are real packages
# carrying <version>) plus a checksums-<version>.txt covering
# exactly those names.
make_assets() {
    dir="$1"; ver="$2"; shift 2
    mkdir -p "$dir"
    : > "$dir/checksums-$ver.txt"
    for name in "$@"; do
        case "$name" in
            *-plugin-*-linux-x64.tgz)
                make_plugin_tgz "$dir/$name" \
                    "${name%%-plugin-*}" "$ver" ;;
            *)
                : > "$dir/$name" ;;
        esac
        echo "$(file_hash "$dir/$name")  $name" \
            >> "$dir/checksums-$ver.txt"
    done
}

# refresh_sum <dir> <version> <name>: rewrite one checksum
# entry after replacing an asset file in place.
refresh_sum() {
    grep -v "  $3\$" "$1/checksums-$2.txt" > "$1/sums.tmp"
    echo "$(file_hash "$1/$3")  $3" >> "$1/sums.tmp"
    mv "$1/sums.tmp" "$1/checksums-$2.txt"
}

# expect <label> <want-exit> <grep-pattern-or-empty> <cmd...>
expect() {
    label="$1"; want="$2"; pat="$3"; shift 3
    out="$("$@" 2>&1)"
    got=$?
    if [ "$got" -ne "$want" ]; then
        echo "FAIL $label: exit $got, want $want"
        printf '%s\n' "$out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        return
    fi
    if [ -n "$pat" ] && ! printf '%s\n' "$out" | grep -qF "$pat"; then
        echo "FAIL $label: output lacks: $pat"
        printf '%s\n' "$out" | sed 's/^/    /'
        FAIL=$((FAIL + 1))
        return
    fi
    echo "ok   $label"
    PASS=$((PASS + 1))
}

LINUX204="opencode-linux-x64.tar.gz
opencode-linux-x64-lite16m.tar.gz
opencode-linux-x64-lite10m.tar.gz
cxu-plugin-0.1.204-linux-x64.tgz
cxu-savmtool-plugin-0.1.204-linux-x64.tgz
swarm-plugin-0.1.204-linux-x64.tgz
savm-safe-plugin-0.1.204-linux-x64.tgz"

# 1. Complete linux-x64 set (the actual 0.1.204 shape) passes.
# shellcheck disable=SC2086
make_assets "$TMP/linux204" 0.1.204 $LINUX204
expect "linux-x64 complete 0.1.204 set passes" 0 "PASS" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/linux204"

# 2. Five-platform set missing darwin-arm64 full (the actual
#    0.1.194 defect) fails and names the missing slot.
make_assets "$TMP/five194" 0.1.194 \
    opencode-linux-x64.tar.gz \
    opencode-linux-x64-lite16m.tar.gz \
    opencode-linux-x64-lite10m.tar.gz \
    special-opencode-fast-linux-arm64.tar.gz \
    special-opencode-fast-linux-arm64-lite16m.tar.gz \
    special-opencode-fast-linux-arm64-lite10m.tar.gz \
    special-opencode-fast-darwin-arm64-lite16m.tar.gz \
    special-opencode-fast-darwin-arm64-lite10m.tar.gz \
    special-opencode-fast-windows-x64.zip \
    special-opencode-fast-windows-x64-lite16m.zip \
    special-opencode-fast-windows-x64-lite10m.zip \
    opencode-fast-android-termux-musl-arm64.tar.gz \
    opencode-fast-android-termux-musl-arm64-lite16m.tar.gz \
    opencode-fast-android-termux-musl-arm64-lite10m.tar.gz
expect "five-platform missing darwin-arm64 full fails naming it" 1 \
    "MISSING darwin-arm64 full" \
    bash "$CHECK" --version 0.1.194 --mode five-platform "$TMP/five194"

# 3. Same set with darwin-arm64 full present passes (alias name).
: > "$TMP/five194/special-opencode-fast-darwin-arm64.tar.gz"
echo "$EMPTY_HASH  special-opencode-fast-darwin-arm64.tar.gz" \
    >> "$TMP/five194/checksums-0.1.194.txt"
expect "five-platform complete set passes" 0 "payload 15/15" \
    bash "$CHECK" --version 0.1.194 --mode five-platform "$TMP/five194"

# 4. Missing checksum entry fails even when every asset exists.
# shellcheck disable=SC2086
make_assets "$TMP/badsum" 0.1.204 $LINUX204
grep -v 'swarm-plugin' "$TMP/badsum/checksums-0.1.204.txt" > "$TMP/badsum/sums.tmp"
mv "$TMP/badsum/sums.tmp" "$TMP/badsum/checksums-0.1.204.txt"
expect "missing checksum entry fails naming the asset" 1 \
    "MISSING checksum entry for: swarm-plugin-0.1.204-linux-x64.tgz" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/badsum"

# 5. Extra file is reported; passes by default, fails --strict.
: > "$TMP/linux204/stray-notes.txt"
expect "extra file reported, not fatal by default" 0 \
    "extra   stray-notes.txt" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/linux204"
expect "extra file fatal under --strict" 1 "extra   stray-notes.txt" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 --strict "$TMP/linux204"

# 6. Missing plugin package fails in linux-x64 mode.
rm "$TMP/linux204/stray-notes.txt" "$TMP/linux204/savm-safe-plugin-0.1.204-linux-x64.tgz"
expect "missing plugin package fails naming it" 1 \
    "MISSING plugin savm-safe" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/linux204"

# 7. Asset list file input (e.g. saved Release asset listing).
printf '%s\nchecksums-0.1.204.txt\n' "$LINUX204" > "$TMP/list204.txt"
expect "list-file input passes" 0 "PASS" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/list204.txt"

# 8. Usage errors exit 2.
expect "bad mode is a usage error" 2 "" \
    bash "$CHECK" --version 0.1.204 --mode darwin "$TMP/linux204"

# 9. Real 0.1.194 Release asset list (fetched 2026-12-27):
#    opencode-fast-<platform> naming, cxu plugin + nopie extras,
#    no checksums manifest uploaded, darwin-arm64 full absent.
#    The gate must report payload 14/15 and miss ONLY that slot
#    (the first version of the gate said 3/15 on this list).
cat > "$TMP/real194.list" <<'EOF'
cxu-plugin-0.1.194-linux-x64.tgz
opencode-fast-android-termux-musl-arm64-lite10m.tar.gz
opencode-fast-android-termux-musl-arm64-lite16m.tar.gz
opencode-fast-android-termux-musl-arm64.tar.gz
opencode-fast-darwin-arm64-lite10m.tar.gz
opencode-fast-darwin-arm64-lite16m.tar.gz
opencode-fast-linux-arm64-lite10m.tar.gz
opencode-fast-linux-arm64-lite16m.tar.gz
opencode-fast-linux-arm64.tar.gz
opencode-fast-linux-x64-lite10m.tar.gz
opencode-fast-linux-x64-lite16m.tar.gz
opencode-fast-linux-x64-nopie.tar.gz
opencode-fast-linux-x64.tar.gz
opencode-fast-windows-x64-lite10m.zip
opencode-fast-windows-x64-lite16m.zip
opencode-fast-windows-x64.zip
EOF
expect "real 0.1.194 list misses only darwin-arm64 full (14/15)" 1 \
    "payload 14/15" \
    bash "$CHECK" --version 0.1.194 --mode five-platform \
        --allow-no-checksums "$TMP/real194.list"
expect "real 0.1.194 list names the missing slot" 1 \
    "MISSING darwin-arm64 full" \
    bash "$CHECK" --version 0.1.194 --mode five-platform \
        --allow-no-checksums "$TMP/real194.list"

# 10. 0.1.204-shaped asset list under the current plugin set:
#     7 payloads, no checksums manifest.  Default gate fails
#     on the manifest only; --allow-no-checksums passes 7/7.
printf '%s\n' "$LINUX204" > "$TMP/real204.list"
expect "real 0.1.204 list fails default gate on checksums only" 1 \
    "MISSING checksums manifest" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/real204.list"
expect "0.1.204-shaped list passes historical audit 7/7" 0 \
    "payload 7/7" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 \
        --allow-no-checksums "$TMP/real204.list"

# 11. make_checksums generates the manifest for a harvested
#     directory (excluding stale manifests and itself), and the
#     gate then passes with hashes verified.
# shellcheck disable=SC2086
make_assets "$TMP/harvest204" 0.1.204 $LINUX204
rm "$TMP/harvest204/checksums-0.1.204.txt"
echo "stale" > "$TMP/harvest204/checksums.txt"
expect "make_checksums writes manifest for harvest dir" 0 \
    "wrote $TMP/harvest204/checksums-0.1.204.txt (7 entries)" \
    bash "$MAKE_SUMS" --version 0.1.204 "$TMP/harvest204"
expect "gate passes on generated manifest, hashes verified" 0 \
    "hash verified" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/harvest204"
expect "make_checksums rerun is idempotent" 0 "(7 entries)" \
    bash "$MAKE_SUMS" --version 0.1.204 "$TMP/harvest204"

# 12. Asset replaced after the manifest was generated: entry
#     names still cover it, but the hash no longer matches.
echo "replaced" > "$TMP/harvest204/swarm-plugin-0.1.204-linux-x64.tgz"
expect "checksum mismatch fails naming the asset" 1 \
    "CHECKSUM MISMATCH for: swarm-plugin-0.1.204-linux-x64.tgz" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/harvest204"

# 13. make_checksums refuses an empty directory.
mkdir -p "$TMP/emptydir"
expect "make_checksums empty dir fails" 1 "no payload files" \
    bash "$MAKE_SUMS" --version 0.1.204 "$TMP/emptydir"

# 14. Plugin tarball whose inner VERSION/manifest disagree
#     with its filename version fails naming the package
#     (stale harvest / wrong package.sh argument).
# shellcheck disable=SC2086
make_assets "$TMP/badver204" 0.1.204 $LINUX204
make_plugin_tgz "$TMP/badver204/swarm-plugin-0.1.204-linux-x64.tgz" \
    swarm 0.1.203
refresh_sum "$TMP/badver204" 0.1.204 swarm-plugin-0.1.204-linux-x64.tgz
expect "plugin inner version mismatch fails naming it" 1 \
    "PLUGIN VERSION MISMATCH in swarm-plugin-0.1.204-linux-x64.tgz" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/badver204"
expect "plugin version mismatch not waived by historical flag" 1 \
    "PLUGIN VERSION MISMATCH" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 \
        --allow-no-plugin-version "$TMP/badver204"

# 15. Pre-e645cc79 plugin package (no VERSION/manifest.json):
#     default gate fails, --allow-no-plugin-version passes.
# shellcheck disable=SC2086
make_assets "$TMP/oldpkg204" 0.1.204 $LINUX204
make_plugin_tgz "$TMP/oldpkg204/cxu-plugin-0.1.204-linux-x64.tgz" \
    cxu none
refresh_sum "$TMP/oldpkg204" 0.1.204 cxu-plugin-0.1.204-linux-x64.tgz
expect "plugin package without VERSION fails default gate" 1 \
    "MISSING plugin version files in cxu-plugin-0.1.204-linux-x64.tgz" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/oldpkg204"
expect "plugin package without VERSION passes historical audit" 0 \
    "PASS" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 \
        --allow-no-plugin-version "$TMP/oldpkg204"

# 16. Complete set reports each plugin inner version verified.
# shellcheck disable=SC2086
make_assets "$TMP/goodver204" 0.1.204 $LINUX204
expect "plugin inner versions verified in complete set" 0 \
    "ok      plugin version: savm-safe-plugin-0.1.204-linux-x64.tgz" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/goodver204"

# 17. Plugin set is version-gated: 0.1.213 requires
#     openairouter + cxu-web (nine payloads); the same set
#     minus cxu-web fails naming it, and 0.1.212 does not
#     require cxu-web.
LINUX213="opencode-linux-x64.tar.gz
opencode-linux-x64-lite16m.tar.gz
opencode-linux-x64-lite10m.tar.gz
cxu-plugin-0.1.213-linux-x64.tgz
cxu-savmtool-plugin-0.1.213-linux-x64.tgz
swarm-plugin-0.1.213-linux-x64.tgz
savm-safe-plugin-0.1.213-linux-x64.tgz
openairouter-plugin-0.1.213-linux-x64.tgz
cxu-web-plugin-0.1.213-linux-x64.tgz"
# shellcheck disable=SC2086
make_assets "$TMP/linux213" 0.1.213 $LINUX213
expect "linux-x64 complete 0.1.213 set passes" 0 "payload 9/9" \
    bash "$CHECK" --version 0.1.213 --mode linux-x64 --strict "$TMP/linux213"
rm "$TMP/linux213/cxu-web-plugin-0.1.213-linux-x64.tgz"
expect "0.1.213 missing cxu-web fails naming it" 1 \
    "MISSING plugin cxu-web" \
    bash "$CHECK" --version 0.1.213 --mode linux-x64 "$TMP/linux213"

# 18. Current linux-x64 set (0.1.268): full/lite16/lite10 +
#     six plugin packages + install.sh = 10 payloads
#     (11 release assets with the checksums manifest).
LINUX268="opencode-linux-x64.tar.gz
opencode-linux-x64-lite16m.tar.gz
opencode-linux-x64-lite10m.tar.gz
cxu-plugin-0.1.268-linux-x64.tgz
cxu-savmtool-plugin-0.1.268-linux-x64.tgz
swarm-plugin-0.1.268-linux-x64.tgz
savm-safe-plugin-0.1.268-linux-x64.tgz
openairouter-plugin-0.1.268-linux-x64.tgz
cxu-web-plugin-0.1.268-linux-x64.tgz
install.sh"
# shellcheck disable=SC2086
make_assets "$TMP/linux268" 0.1.268 $LINUX268
expect "linux-x64 complete 0.1.268 set passes" 0 "payload 10/10" \
    bash "$CHECK" --version 0.1.268 --mode linux-x64 --strict "$TMP/linux268"

echo "----"
echo "test_check_release_assets: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
