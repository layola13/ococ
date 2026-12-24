#!/bin/sh
set -e
# Alpine musl static-pie build (see android.yml).  lld is
# required: it emits PT_PHDR for static-pie, GNU ld does not.
#
# LITE_TIER=full|16|10 (android.yml matrix, default full):
# lite legs run this script inside a lite-split-<tier>M
# checkout (modules cut at the source level, catalog
# externalized) with OCC_LITE_COMPACT=1 in the environment;
# the tier only changes packaging here -- catalog.bin ships
# beside the binary, tarball gets a -lite<tier>m suffix.
# Static-pie for every tier: Android/termux-exec rejects
# ET_EXEC ("unexpected e_type: 2"), so the linux-x64 lite
# -no-pie lever must never reach this build.  That is a
# real footgun, not a hypothetical: lite-split-10M
# bin/link_flags.ml turns OCC_STATIC+OCC_NO_PIE into a
# plain -static ET_EXEC.  Refuse OCC_NO_PIE outright and
# let the ET_DYN/PT_PHDR assertions below backstop it.
LITE_TIER=${LITE_TIER:-full}
case "$LITE_TIER" in
  full) TIER_SUFFIX="" ;;
  16|10) TIER_SUFFIX="-lite${LITE_TIER}m" ;;
  *) echo "FAIL: LITE_TIER must be full, 16 or 10 (got '$LITE_TIER')"; exit 1 ;;
esac
export LITE_TIER
export OCC_LITE_TIER="$LITE_TIER"
if [ -n "${OCC_NO_PIE:-}" ] && [ "$OCC_NO_PIE" != "0" ]; then
  echo "FAIL: OCC_NO_PIE=$OCC_NO_PIE on Android: ET_EXEC is rejected by termux-exec; static-pie only"
  exit 1
fi
unset OCC_NO_PIE
echo "Android musl tier=$LITE_TIER suffix='${TIER_SUFFIX:-none}' OCC_LITE_COMPACT=${OCC_LITE_COMPACT:-unset}"
# Fail before the long apk/opam build if a lite checkout
# has no externalized catalog to ship beside the binary
# (catalog_external.ml looks in the exe directory first;
# without it the lite binary falls back to a bundled
# snapshot that the lite cut removed).
if [ "$LITE_TIER" != "full" ] && [ ! -f /work/catalog/catalog.bin ]; then
  echo "FAIL: lite tier $LITE_TIER but /work/catalog/catalog.bin missing (wrong checkout? lite legs need lite-split-${LITE_TIER}M)"
  exit 1
fi
export CFLAGS=-std=gnu17
apk add --no-cache ocaml dune opam musl-dev gcc build-base linux-headers curl unzip \
  sqlite zstd git python3 ca-certificates brotli-dev brotli-static zstd-dev zstd-static lld clang
opam init --bare --disable-sandboxing -y
opam switch create musl ocaml-base-compiler.4.14.1 -y
opam install -y dune uutf
ls /usr/lib/libbrotli* /usr/lib/libzstd* || true
nm /usr/lib/libbrotlidec.a 2>/dev/null | grep BrotliDecoderCreateInstance || echo "system libbrotlidec.a: no BrotliDecoderCreateInstance"
# Build brotli decoder+common from source into one archive:
# Alpine's libbrotlidec.a does not resolve under lld.
curl -fsSL https://github.com/google/brotli/archive/refs/tags/v1.1.0.tar.gz | tar xz -C /tmp
mkdir -p /tmp/brotli-obj
for f in /tmp/brotli-1.1.0/c/common/*.c /tmp/brotli-1.1.0/c/dec/*.c; do
  gcc -O2 -I/tmp/brotli-1.1.0/c/include -c "$f" -o "/tmp/brotli-obj/$(basename "$f" .c)-$(basename $(dirname "$f")).o"
done
ar rcs /tmp/libbrotlidec-full.a /tmp/brotli-obj/*.o
nm /tmp/libbrotlidec-full.a | grep BrotliDecoderCreateInstance
SQ_DECODER_ARCHIVE=/tmp/libbrotlidec-full.a
export SQ_DECODER_ARCHIVE
# sqrequest links through the -cc wrapper (decoder archives
# appended at link-line end in start-group/end-group).
chmod +x /work/.github/scripts/android-cc-wrapper.sh
# Entry stub fixing the auxv linker64 passes (AT_PHDR points
# at linker64's own phdrs; musl _dlstart then relocates from
# a wrong base and segfaults -- real phone, docker gate
# passed).  Linked into all four binaries as the entry.
gcc -c /work/.github/scripts/android-entry.S -o /tmp/android-entry.o
OCC_ENTRY_OBJ=/tmp/android-entry.o
export OCC_ENTRY_OBJ
OCC_CC_WRAPPER=/work/.github/scripts/android-cc-wrapper.sh
export OCC_CC_WRAPPER
opam exec -- dune build bin/main.exe sqrequest/sqrequest.exe
file _build/default/bin/main.exe _build/default/sqrequest/sqrequest.exe
# Static sqlite3 CLI from the amalgamation (only
# required runtime dep; must not need pkg).
curl -fsSL -o /tmp/sqlite.zip https://sqlite.org/2025/sqlite-amalgamation-3500400.zip
cd /tmp && unzip -q sqlite.zip && cd sqlite-amalgamation-3500400
gcc -O2 -static-pie -fuse-ld=lld -Wl,-z,norelro -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION \
  -o /work/sqlite3-static shell.c sqlite3.c /tmp/android-entry.o -Wl,-e,occ_android_entry -lm
cd /work
# Static zstd CLI (optional dep, bundled anyway).
curl -fsSL https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-1.5.7.tar.gz | tar xz -C /tmp
make -C /tmp/zstd-1.5.7/programs -j4 LDFLAGS="-static-pie -fuse-ld=lld -Wl,-z,norelro /tmp/android-entry.o -Wl,-e,occ_android_entry" zstd
cp /tmp/zstd-1.5.7/programs/zstd /work/zstd-static
file sqlite3-static zstd-static
mkdir -p stage-musl/opencode/bin
cp _build/default/bin/main.exe stage-musl/opencode/bin/opencode-fast
cp _build/default/sqrequest/sqrequest.exe stage-musl/opencode/bin/sqrequest
cp sqlite3-static stage-musl/opencode/bin/sqlite3
cp zstd-static stage-musl/opencode/bin/zstd
cp /etc/ssl/certs/ca-certificates.crt stage-musl/opencode/bin/ca-certificates.crt
# Lite tiers: catalog.bin beside the binary (bin/), so both
# extract-and-run (bin/opencode-fast) and the install.sh
# layout ($PREFIX/bin/opencode-fast + catalog.bin copied
# alongside) hit catalog_external.ml's exe-dir lookup.
# Staged before the linker-sim / android-sim gates below,
# so those mock turns run with the catalog in place.
if [ "$LITE_TIER" != "full" ]; then
  cp /work/catalog/catalog.bin stage-musl/opencode/bin/catalog.bin
  chmod 644 stage-musl/opencode/bin/catalog.bin
  ls -l stage-musl/opencode/bin/catalog.bin
fi
strip --strip-all stage-musl/opencode/bin/opencode-fast \
      stage-musl/opencode/bin/sqrequest \
      stage-musl/opencode/bin/sqlite3 \
      stage-musl/opencode/bin/zstd
for b in stage-musl/opencode/bin/opencode-fast stage-musl/opencode/bin/sqrequest stage-musl/opencode/bin/sqlite3 stage-musl/opencode/bin/zstd; do
  file "$b"
  readelf -h "$b" | grep Type
  readelf -l "$b" | grep -e PHDR -e LOAD || true
  # Static-pie (ET_DYN) WITH PT_PHDR only.  Both other
  # shapes failed on a real Play Termux phone while the
  # docker gate passed: GNU-ld static-pie has no PT_PHDR
  # (musl self-relocation aborts, "Could not find a
  # PHDR"), and static ET_EXEC is rejected by
  # termux-exec ("unexpected e_type: 2", Android only
  # accepts PIE).  lld emits PT_PHDR; assert both.
  # No INTERP, no NEEDED either.
  if ! readelf -h "$b" | grep -q "Type:.*DYN"; then echo "FAIL: $b is not ET_DYN (PIE)"; exit 1; fi
  if ! readelf -l "$b" | grep -q "PHDR"; then echo "FAIL: $b has no PT_PHDR segment"; exit 1; fi
  if readelf -l "$b" | grep -q INTERP; then echo "FAIL: $b has INTERP"; exit 1; fi
  if readelf -d "$b" 2>/dev/null | grep -q NEEDED; then echo "FAIL: $b has NEEDED"; exit 1; fi
  # No GNU_RELRO: Play Termux launches via bionic linker64,
  # which applies relocations then mprotects RELRO read-only;
  # musl rcrt1 re-applies relocations by writing through
  # them and segfaults on the locked pages (real phone;
  # docker direct-exec gate passed).  -z norelro everywhere.
  if readelf -l "$b" | grep -q GNU_RELRO; then echo "FAIL: $b has GNU_RELRO (linker64+musl segfault)"; exit 1; fi
  # PT_PHDR must lie inside a PT_LOAD (musl finds its own
  # phdrs through the loaded image; a PHDR outside LOAD
  # is the "Could not find a PHDR" shape).
  python3 - "$b" <<'PYEOF'
import re, subprocess, sys
out = subprocess.check_output(["readelf", "-lW", sys.argv[1]], text=True)
phdr = None; loads = []
for line in out.splitlines():
    m = re.match(r"\s*(PHDR|LOAD)\s+0x[0-9a-f]+\s+(0x[0-9a-f]+)\s+0x[0-9a-f]+\s+0x[0-9a-f]+\s+(0x[0-9a-f]+)", line)
    if m:
        if m.group(1) == "PHDR": phdr = (int(m.group(2),16), int(m.group(3),16))
        else: loads.append((int(m.group(2),16), int(m.group(3),16)))
if phdr is None or not any(v <= phdr[0] and phdr[0]+phdr[1] <= v+s for v,s in loads):
    print("FAIL: %s PT_PHDR not inside a LOAD segment" % sys.argv[1]); sys.exit(1)
print("PHDR-in-LOAD ok:", sys.argv[1])
PYEOF
done
# linker64 launch simulation gate: Play Termux loads these
# via bionic linker64 (reloc + RELRO mprotect + auxv), not
# kernel exec.  Run every bundled binary through the
# simulator; a RELRO build segfaults here exactly as on the
# phone.  sqrequest with no args prints usage/error and
# exits nonzero, so only require it to start (not 139/134).
gcc -O1 -o /tmp/bionic-linker-sim /work/.github/scripts/bionic-linker-sim.c
stage-musl/opencode/bin/opencode-fast --version
/tmp/bionic-linker-sim stage-musl/opencode/bin/opencode-fast --version
/tmp/bionic-linker-sim stage-musl/opencode/bin/sqlite3 --version
/tmp/bionic-linker-sim stage-musl/opencode/bin/zstd --version
set +e
/tmp/bionic-linker-sim stage-musl/opencode/bin/sqrequest </dev/null
sq_rc=$?
set -e
echo "sqrequest via linker-sim exit=$sq_rc"
if [ "$sq_rc" = 139 ] || [ "$sq_rc" = 134 ]; then
  echo "FAIL: sqrequest crashed under linker64 simulation"; exit 1
fi
echo "linker64 simulation gate: all four binaries start"
# Spawn gate under simulated real Android: fake the device
# markers Platform checks (PREFIX/TERMUX_VERSION,
# /system/build.prop, /system/bin/linker64 = simulator,
# package under /data/data/...) and run two mock turns
# through the simulator.  The second turn reopens the
# database: sqlite3 probe spawn died "Permission denied"
# on the real phone (2026-12-22) because it bypassed
# Platform.Process; serve/sqlite3/sqrequest/zstd spawns
# must all rewrite to linker64 here.
mkdir -p /system/bin /data/data/com.termux/files/home \
  /data/data/com.termux/files/usr
touch /system/build.prop
cp /tmp/bionic-linker-sim /system/bin/linker64
chmod +x /system/bin/linker64
rm -rf /data/data/com.termux/files/home/opencode
cp -r stage-musl/opencode /data/data/com.termux/files/home/opencode
chmod +x /data/data/com.termux/files/home/opencode/bin/*
ls -l /data/data/com.termux/files/home/opencode/bin/
PREFIX=/data/data/com.termux/files/usr TERMUX_VERSION=sim \
  PATH="/data/data/com.termux/files/home/opencode/bin:$PATH" \
  python3 /work/bench/android_sim_gate.py /system/bin/linker64 \
  /data/data/com.termux/files/home/opencode/bin/opencode-fast
echo "android sim spawn gate: pass"
cat > stage-musl/opencode/opencode <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
# Zero-dependency launcher: bundled bin/ first on PATH
# (sqlite3/zstd/sqrequest), bundled CA bundle, no
# glibc, no pkg.  Works in Google Play Termux.
unset LD_PRELOAD LD_LIBRARY_PATH
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ -x "$dir/opencode-fast" ]; then bindir="$dir"; else bindir="$dir/bin"; fi
PATH="$bindir:$PATH"; export PATH
if [ -z "${SSL_CERT_FILE:-}" ] && [ -f "$bindir/ca-certificates.crt" ]; then
SSL_CERT_FILE="$bindir/ca-certificates.crt"; export SSL_CERT_FILE
fi
exec "$bindir/opencode-fast" "$@"
EOF
cat > stage-musl/opencode/install.sh <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
# Optional: copy into $PREFIX/bin.  Zero pkg install.
set -e
PREFIX=${PREFIX:-/data/data/com.termux/files/usr}
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# catalog.bin is lite-tier only (externalized model
# catalog); it must land beside opencode-fast in
# $PREFIX/bin, where the exe-dir lookup finds it.  The
# -f guard keeps this same install.sh correct for the
# full package, which has no catalog.bin.
for f in opencode-fast sqrequest sqlite3 zstd ca-certificates.crt catalog.bin; do
[ -f "$dir/bin/$f" ] || continue
install -m755 "$dir/bin/$f" "$PREFIX/bin/$f" 2>/dev/null || cp "$dir/bin/$f" "$PREFIX/bin/$f"
done
chmod 644 "$PREFIX/bin/ca-certificates.crt" || true
if [ -f "$PREFIX/bin/catalog.bin" ]; then chmod 644 "$PREFIX/bin/catalog.bin" || true; fi
cp "$dir/opencode" "$PREFIX/bin/opencode"
chmod +x "$PREFIX/bin/opencode"
echo "Installed (no pkg needed). Run: opencode"
EOF
chmod +x stage-musl/opencode/opencode stage-musl/opencode/install.sh
cp docs/ANDROID.md stage-musl/opencode/README-ANDROID.md
TARBALL="opencode-fast-android-termux-musl-arm64${TIER_SUFFIX}.tar.gz"
tar -cf - -C stage-musl opencode | gzip -9 > "$TARBALL"
ls -lh "$TARBALL"
tar tzf "$TARBALL"
if [ "$LITE_TIER" != "full" ]; then
  # A lite tarball without catalog.bin beside the binary
  # is a broken package, not a smaller one.
  if ! tar tzf "$TARBALL" | grep -qx 'opencode/bin/catalog.bin'; then
    echo "FAIL: $TARBALL has no opencode/bin/catalog.bin"
    exit 1
  fi
  echo "lite catalog.bin packaged: opencode/bin/catalog.bin"
fi
