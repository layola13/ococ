#!/usr/bin/env bash
# Self-test for release/check_release_assets.sh.  Builds fixture
# asset dirs in a temp dir; no network, no build artifacts.
# Run: bash release/test_check_release_assets.sh
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK="$ROOT/release/check_release_assets.sh"
MAKE_SUMS="$ROOT/release/make_checksums.sh"

# Fixture files are empty; the gate verifies hashes against the
# files on disk, so entries must carry the real empty-file hash.
if command -v sha256sum >/dev/null 2>&1; then
    EMPTY_HASH="$(printf '' | sha256sum | awk '{print $1}')"
else
    EMPTY_HASH="$(printf '' | shasum -a 256 | awk '{print $1}')"
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

# make_assets <dir> <version> <name...>: create empty asset files
# plus a checksums-<version>.txt covering exactly those names.
make_assets() {
    dir="$1"; ver="$2"; shift 2
    mkdir -p "$dir"
    : > "$dir/checksums-$ver.txt"
    for name in "$@"; do
        : > "$dir/$name"
        echo "$EMPTY_HASH  $name" \
            >> "$dir/checksums-$ver.txt"
    done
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
savm-safe-plugin-0.1.204-linux-x64.tgz
priten-rule-plugin-0.1.204-linux-x64.tgz"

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
rm "$TMP/linux204/stray-notes.txt" "$TMP/linux204/priten-rule-plugin-0.1.204-linux-x64.tgz"
expect "missing plugin package fails naming it" 1 \
    "MISSING plugin priten-rule" \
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

# 10. Real 0.1.204 Release asset list: 8 payloads, no checksums
#     manifest uploaded.  Default gate fails on the manifest
#     only; --allow-no-checksums (historical audit) passes 8/8.
printf '%s\n' "$LINUX204" > "$TMP/real204.list"
expect "real 0.1.204 list fails default gate on checksums only" 1 \
    "MISSING checksums manifest" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/real204.list"
expect "real 0.1.204 list passes historical audit 8/8" 0 \
    "payload 8/8" \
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
    "wrote $TMP/harvest204/checksums-0.1.204.txt (8 entries)" \
    bash "$MAKE_SUMS" --version 0.1.204 "$TMP/harvest204"
expect "gate passes on generated manifest, hashes verified" 0 \
    "hash verified" \
    bash "$CHECK" --version 0.1.204 --mode linux-x64 "$TMP/harvest204"
expect "make_checksums rerun is idempotent" 0 "(8 entries)" \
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

echo "----"
echo "test_check_release_assets: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
