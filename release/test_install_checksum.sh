#!/usr/bin/env bash
# Self-test for release/install.sh checksum verification.
# Serves a fixture release dir over file:// (no network): the
# release gate requires uploading checksums-<version>.txt, so
# the installer must verify against that name, not only plain
# checksums.txt, and must not silently skip verification.
# Run: bash release/test_install_checksum.sh
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL="$ROOT/release/install.sh"
VER="0.0.0-test"

command -v curl >/dev/null 2>&1 || { echo "skip: no curl"; exit 0; }
command -v tar >/dev/null 2>&1 || { echo "skip: no tar"; exit 0; }
if command -v sha256sum >/dev/null 2>&1; then
    SHA="sha256sum"
elif command -v shasum >/dev/null 2>&1; then
    SHA="shasum -a 256"
else
    echo "skip: no sha256sum/shasum"; exit 0
fi

case "$(uname -s)" in
    Linux*) os="linux" ;;
    Darwin*) os="darwin" ;;
    *) echo "skip: unsupported OS for fixture"; exit 0 ;;
esac
case "$(uname -m)" in
    x86_64) arch="x64" ;;
    aarch64|arm64) arch="arm64" ;;
    *) echo "skip: unsupported arch for fixture"; exit 0 ;;
esac

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0

# Fixture tarball in the installer's expected shape. The
# installer may pick -baseline/-musl target variants depending
# on the host, so publish every variant name with same content.
mkdir -p "$TMP/pkg/package/bin" "$TMP/serve"
printf '#!/bin/sh\necho fixture-opencode\n' > "$TMP/pkg/package/bin/opencode"
printf '#!/bin/sh\necho fixture-sqrequest\n' > "$TMP/pkg/package/bin/sqrequest"
chmod 755 "$TMP/pkg/package/bin/opencode" "$TMP/pkg/package/bin/sqrequest"
NAMES=""
for suffix in "" "-baseline" "-musl" "-baseline-musl"; do
    name="cli-$os-$arch$suffix-$VER.tgz"
    tar -czf "$TMP/serve/$name" -C "$TMP/pkg" package
    NAMES="$NAMES $name"
done

write_manifest() { # <manifest-name> <hash-mode: real|wrong|noentry>
    : > "$TMP/serve/$1"
    for name in $NAMES; do
        case "$2" in
            real)  (cd "$TMP/serve" && $SHA "$name") >> "$TMP/serve/$1" ;;
            wrong) echo "0000000000000000000000000000000000000000000000000000000000000000  $name" >> "$TMP/serve/$1" ;;
            noentry) echo "0000000000000000000000000000000000000000000000000000000000000000  unrelated-$VER.tgz" >> "$TMP/serve/$1" ;;
        esac
    done
}

# run_install <case-name>: fresh HOME, returns installer exit
# code; output in $TMP/<case>.log
run_install() {
    mkdir -p "$TMP/home-$1"
    HOME="$TMP/home-$1" SHELL=/bin/bash \
        OPENCODE_RELEASE_BASE_URL="file://$TMP/serve" \
        bash "$INSTALL" --version "$VER" --no-modify-path \
        > "$TMP/$1.log" 2>&1
}

expect() { # <label> <want-exit: zero|nonzero> <grep-or-empty> <case>
    label="$1"; want="$2"; pat="$3"; case_name="$4"
    run_install "$case_name"
    got=$?
    if [ "$want" = zero ] && [ "$got" -ne 0 ]; then
        echo "FAIL $label: exit $got, want 0"; sed 's/^/    /' "$TMP/$case_name.log"
        FAIL=$((FAIL + 1)); return
    fi
    if [ "$want" = nonzero ] && [ "$got" -eq 0 ]; then
        echo "FAIL $label: exit 0, want nonzero"; sed 's/^/    /' "$TMP/$case_name.log"
        FAIL=$((FAIL + 1)); return
    fi
    if [ -n "$pat" ] && ! grep -qF "$pat" "$TMP/$case_name.log"; then
        echo "FAIL $label: output lacks: $pat"; sed 's/^/    /' "$TMP/$case_name.log"
        FAIL=$((FAIL + 1)); return
    fi
    echo "ok   $label"
    PASS=$((PASS + 1))
}

# 1. Only checksums-<version>.txt published (the gate-required
#    name), correct hash: installs, no skip warning.
rm -f "$TMP/serve/checksums.txt"
write_manifest "checksums-$VER.txt" real
expect "checksums-<version>.txt verified and installs" zero "" good
if [ -x "$TMP/home-good/.opencode/bin/opencode" ] \
    && ! grep -qF "skipping checksum verification" "$TMP/good.log"; then
    echo "ok   binary installed without skip warning"; PASS=$((PASS + 1))
else
    echo "FAIL binary installed without skip warning"; FAIL=$((FAIL + 1))
fi

# 2. Same manifest name, wrong hash: hard failure, no install.
#    (Before the fix the installer only looked for
#    checksums.txt and silently installed this.)
write_manifest "checksums-$VER.txt" wrong
expect "wrong hash in checksums-<version>.txt fails" nonzero \
    "checksum verification failed" tampered
if [ ! -e "$TMP/home-tampered/.opencode/bin/opencode" ]; then
    echo "ok   tampered tarball not installed"; PASS=$((PASS + 1))
else
    echo "FAIL tampered tarball not installed"; FAIL=$((FAIL + 1))
fi

# 3. Manifest present but no entry for the tarball: hard
#    failure naming the gap, not a cryptic sha256sum error.
write_manifest "checksums-$VER.txt" noentry
expect "manifest without entry fails naming it" nonzero \
    "has no checksum entry for cli-$os-$arch" noentry

# 4. Plain checksums.txt fallback (build.sh output) still works.
rm -f "$TMP/serve/checksums-$VER.txt"
write_manifest "checksums.txt" real
expect "checksums.txt fallback verified and installs" zero "" fallback

# 5. No manifest at all (historical 0.1.194/0.1.204 shape):
#    installs, but warns instead of silently skipping.
rm -f "$TMP/serve/checksums.txt"
expect "no manifest installs with skip warning" zero \
    "skipping checksum verification" nomanifest

echo "----"
echo "test_install_checksum: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
