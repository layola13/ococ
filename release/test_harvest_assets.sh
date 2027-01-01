#!/usr/bin/env bash
# Self-test for release/harvest_assets.sh.  Builds fixture
# artifact dirs in a temp dir; no network, no build artifacts.
# Run: bash release/test_harvest_assets.sh
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HARVEST="$ROOT/release/harvest_assets.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# make_plugin_tgz <path> <plugin> <version> <platform>: a real
# plugin tarball in the package.sh shape (single top directory
# with VERSION + manifest.json); the completeness gate opens
# every expected plugin tgz and rejects unreadable fixtures.
make_plugin_tgz() {
    stage="$(mktemp -d)"
    mkdir -p "$stage/$2"
    : > "$stage/$2/server"
    printf '%s\n' "$3" > "$stage/$2/VERSION"
    printf '{"name":"%s","version":"%s","platform":"%s","server":"server","tui":"tui"}\n' \
        "$2" "$3" "$4" > "$stage/$2/manifest.json"
    tar czf "$1" -C "$stage" "$2"
    rm -rf "$stage"
}
PASS=0
FAIL=0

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

# 1. gh-run-download shape: one subdir per artifact, CI names,
#    .sha256 sidecars and debuginfo noise.  Harvest with
#    --mode linux-x64 must rename, skip noise, write checksums
#    and pass the completeness gate --strict end to end.
IN="$TMP/in1"
for slot in linux-x64 linux-x64-lite16m linux-x64-lite10m; do
    mkdir -p "$IN/special-opencode-fast-$slot"
    echo "payload $slot" > "$IN/special-opencode-fast-$slot/special-opencode-fast-$slot.tar.gz"
    echo "hash" > "$IN/special-opencode-fast-$slot/special-opencode-fast-$slot.tar.gz.sha256"
done
mkdir -p "$IN/special-opencode-fast-linux-x64-debuginfo/debuginfo"
echo dbg > "$IN/special-opencode-fast-linux-x64-debuginfo/debuginfo/opencode.debug"
for p in cxu cxu-savmtool swarm savm-safe priten-rule; do
    make_plugin_tgz "$IN/$p-plugin-0.1.205-linux-x64.tgz" \
        "$p" 0.1.205 linux-x64
done
expect "linux-x64 harvest+checksums+gate passes" 0 "PASS: release asset set complete" \
    bash "$HARVEST" --version 0.1.205 --mode linux-x64 "$IN" "$TMP/out1"
for f in opencode-linux-x64.tar.gz opencode-linux-x64-lite16m.tar.gz \
         opencode-linux-x64-lite10m.tar.gz cxu-plugin-0.1.205-linux-x64.tgz \
         checksums-0.1.205.txt; do
    if [ -f "$TMP/out1/$f" ]; then
        echo "ok   harvested $f"; PASS=$((PASS + 1))
    else
        echo "FAIL missing harvested $f"; FAIL=$((FAIL + 1))
    fi
done
if [ "$(cat "$TMP/out1/opencode-linux-x64.tar.gz")" = "payload linux-x64" ]; then
    echo "ok   payload content preserved"; PASS=$((PASS + 1))
else
    echo "FAIL payload content not preserved"; FAIL=$((FAIL + 1))
fi

# 2. Five-platform mixed prefixes (194 fast names, CI special
#    names, canonical names) normalize to one naming scheme
#    and pass the five-platform gate with plugins.
IN="$TMP/in2"; mkdir -p "$IN"
for slot in linux-x64 linux-x64-lite16m linux-x64-lite10m; do
    echo x > "$IN/opencode-$slot.tar.gz"
done
for slot in linux-arm64 linux-arm64-lite16m linux-arm64-lite10m \
            darwin-arm64 darwin-arm64-lite16m darwin-arm64-lite10m; do
    echo x > "$IN/opencode-fast-$slot.tar.gz"
done
for slot in windows-x64 windows-x64-lite16m windows-x64-lite10m; do
    echo x > "$IN/special-opencode-fast-$slot.zip"
done
for slot in android-termux-musl-arm64 android-termux-musl-arm64-lite16m \
            android-termux-musl-arm64-lite10m; do
    echo x > "$IN/special-opencode-fast-$slot.tar.gz"
done
for p in cxu cxu-savmtool swarm savm-safe priten-rule; do
    make_plugin_tgz "$IN/$p-plugin-0.1.205-linux-x64.tgz" \
        "$p" 0.1.205 linux-x64
done
expect "five-platform mixed-prefix harvest passes gate" 0 "payload 20/20" \
    bash "$HARVEST" --version 0.1.205 --mode five-platform --with-plugins \
        "$IN" "$TMP/out2"
if [ -f "$TMP/out2/opencode-android-termux-musl-arm64.tar.gz" ] \
    && [ -f "$TMP/out2/opencode-windows-x64.zip" ]; then
    echo "ok   android/windows canonical names"; PASS=$((PASS + 1))
else
    echo "FAIL android/windows canonical names"; FAIL=$((FAIL + 1))
fi

# 3. Same slot under two prefixes is a duplicate: fail, name
#    the slot, copy nothing (no output dir created).
IN="$TMP/in3"; mkdir -p "$IN"
echo x > "$IN/opencode-linux-x64.tar.gz"
echo y > "$IN/special-opencode-fast-linux-x64.tar.gz"
expect "duplicate slot fails" 1 "duplicate slot opencode-linux-x64.tar.gz" \
    bash "$HARVEST" --version 0.1.205 "$IN" "$TMP/out3"
if [ ! -e "$TMP/out3" ]; then
    echo "ok   duplicate leaves no output dir"; PASS=$((PASS + 1))
else
    echo "FAIL duplicate left an output dir"; FAIL=$((FAIL + 1))
fi

# 4. Stale plugin version fails instead of riding along.
IN="$TMP/in4"; mkdir -p "$IN"
echo x > "$IN/opencode-linux-x64.tar.gz"
echo x > "$IN/cxu-plugin-0.1.204-linux-x64.tgz"
expect "stale plugin version fails" 1 "stale plugin package cxu-plugin-0.1.204-linux-x64.tgz" \
    bash "$HARVEST" --version 0.1.205 "$IN" "$TMP/out4"

# 5. Unknown archive (retired nopie variant) fails loudly.
IN="$TMP/in5"; mkdir -p "$IN"
echo x > "$IN/opencode-fast-linux-x64-nopie.tar.gz"
expect "unknown archive fails" 1 "unknown archive opencode-fast-linux-x64-nopie.tar.gz" \
    bash "$HARVEST" --version 0.1.205 "$IN" "$TMP/out5"

# 6. Wrong extension for a slot fails (windows must be .zip).
IN="$TMP/in6"; mkdir -p "$IN"
echo x > "$IN/special-opencode-fast-windows-x64.tar.gz"
expect "wrong slot extension fails" 1 "wrong archive extension for slot windows-x64" \
    bash "$HARVEST" --version 0.1.205 "$IN" "$TMP/out6"

# 7. Incomplete set with --mode: files copied, gate names the
#    missing slot and exits nonzero.
IN="$TMP/in7"; mkdir -p "$IN"
echo x > "$IN/opencode-linux-x64.tar.gz"
expect "incomplete set fails gate naming missing" 1 "MISSING linux-x64 lite16m" \
    bash "$HARVEST" --version 0.1.205 --mode linux-x64 "$IN" "$TMP/out7"

# 8. Non-empty output dir is refused, input untouched.
IN="$TMP/in8"; mkdir -p "$IN" "$TMP/out8"
echo x > "$IN/opencode-linux-x64.tar.gz"
echo keep > "$TMP/out8/existing.txt"
expect "non-empty output refused" 2 "not empty" \
    bash "$HARVEST" --version 0.1.205 "$IN" "$TMP/out8"

# 9. Empty input: no payload, fail, no output dir.
mkdir -p "$TMP/in9"
echo note > "$TMP/in9/README.txt"
expect "empty input fails" 1 "no release payload" \
    bash "$HARVEST" --version 0.1.205 "$TMP/in9" "$TMP/out9"

# 10. Five-platform all-plugins shape from 0.1.259: 15
#     platform payloads + seven plugins x four plugin-leg
#     platforms + install.sh = 44 payloads.
IN="$TMP/in10"; mkdir -p "$IN"
for slot in linux-x64 linux-x64-lite16m linux-x64-lite10m \
            linux-arm64 linux-arm64-lite16m linux-arm64-lite10m \
            darwin-arm64 darwin-arm64-lite16m darwin-arm64-lite10m \
            android-termux-musl-arm64 \
            android-termux-musl-arm64-lite16m \
            android-termux-musl-arm64-lite10m; do
    echo x > "$IN/special-opencode-fast-$slot.tar.gz"
done
for slot in windows-x64 windows-x64-lite16m windows-x64-lite10m; do
    echo x > "$IN/special-opencode-fast-$slot.zip"
done
for plat in linux-x64 linux-arm64 darwin-arm64 windows-x64; do
    for p in cxu cxu-savmtool swarm savm-safe priten-rule \
             openairouter cxu-web; do
        make_plugin_tgz "$IN/$p-plugin-0.1.259-$plat.tgz" \
            "$p" 0.1.259 "$plat"
    done
done
echo x > "$IN/install.sh"
expect "five-platform 259 all-plugins harvest passes gate" 0 \
    "payload 44/44" \
    bash "$HARVEST" --version 0.1.259 --mode five-platform \
        --with-plugins "$IN" "$TMP/out10"

echo "----"
echo "harvest self-test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
