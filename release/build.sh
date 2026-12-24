#!/usr/bin/env bash
# Build a release tarball with the same shape the opencode installer
# expects: cli-<target>-<version>.tgz containing package/bin/opencode.
set -euo pipefail

APP=opencode
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT/dist"
VERSION="${VERSION:-}"
REQUESTED_TARGET=""
NO_PIE=""

usage() {
    cat <<EOF
Usage: release/build.sh [options]

Options:
    -h, --help              Display this help message
    -v, --version <version> Release version (default: aligned version in lib/cli_wire.ml)
        --out <dir>         Output directory (default: dist/)
        --target <target>   Build target suffix (default: host; see --list-targets)
        --no-pie            Linux x64 only: also-name the asset
                            linux-x64-nopie and link -no-pie (idle
                            RSS ~13MiB vs ~21MiB PIE; loses ASLR).
                            Default remains PIE; this is an extra
                            variant, never a replacement.
        --list-targets      List the 12 release targets and exit
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -v|--version) VERSION="${2:?--version requires a version argument}"; shift 2 ;;
        --out) OUT_DIR="${2:?--out requires a directory argument}"; shift 2 ;;
        --target) REQUESTED_TARGET="${2:?--target requires a target argument}"; shift 2 ;;
        --no-pie) NO_PIE=1; shift ;;
        --list-targets)
            # build.ts allTargets order; triple is the OCaml cross plan.
            cat <<'TARGETS'
linux-arm64 aarch64-linux-gnu
linux-x64 x86_64-linux-gnu
linux-x64-baseline x86_64-linux-gnu
linux-arm64-musl aarch64-linux-musl
linux-x64-musl x86_64-linux-musl
linux-x64-baseline-musl x86_64-linux-musl
darwin-arm64 aarch64-apple-darwin
darwin-x64 x86_64-apple-darwin
darwin-x64-baseline x86_64-apple-darwin
windows-arm64 aarch64-w64-mingw32
windows-x64 x86_64-w64-mingw32
windows-x64-baseline x86_64-w64-mingw32
TARGETS
            exit 0 ;;
        *) echo "Unknown option '$1'" >&2; usage >&2; exit 1 ;;
    esac
done

if [ -z "$VERSION" ]; then
    VERSION=$(sed -n 's/.*| Error _ -> "\([0-9][^"]*\)".*/\1/p' "$ROOT/lib/cli_wire.ml" | head -n 1)
fi
VERSION="${VERSION#v}"
if [ -z "$VERSION" ]; then
    echo "Error: could not determine version" >&2
    exit 1
fi

# Target naming mirrors the original installer: <os>-<arch> with
# -baseline (x64 without AVX2) and -musl suffixes on Linux.
raw_os=$(uname -s)
case "$raw_os" in
    Darwin*) os="darwin" ;;
    Linux*) os="linux" ;;
    MINGW*|MSYS*|CYGWIN*) os="windows" ;;
    *) os=$(echo "$raw_os" | tr '[:upper:]' '[:lower:]') ;;
esac
arch=$(uname -m)
case "$arch" in
    aarch64|arm64) arch="arm64" ;;
    x86_64|amd64) arch="x64" ;;
esac
case "$os-$arch" in
    linux-x64|linux-arm64|darwin-x64|darwin-arm64|windows-x64|windows-arm64) ;;
    *) echo "Unsupported OS/Arch: $os/$arch" >&2; exit 1 ;;
esac
target="$os-$arch"
if [ -n "$REQUESTED_TARGET" ]; then
    case "$REQUESTED_TARGET" in
        linux-arm64|linux-x64|linux-x64-baseline|linux-arm64-musl|linux-x64-musl|linux-x64-baseline-musl|darwin-arm64|darwin-x64|darwin-x64-baseline|windows-arm64|windows-x64|windows-x64-baseline) ;;
        *) echo "Unknown build target: $REQUESTED_TARGET" >&2; exit 1 ;;
    esac
    # The original cross-compiles every target with Bun from one host.
    # An OCaml build needs a cross toolchain per triple; only the host
    # target (and its baseline/musl naming) builds here.
    case "$REQUESTED_TARGET" in
        "$target"|"$target-baseline"|"$target-musl"|"$target-baseline-musl") target="$REQUESTED_TARGET" ;;
        *) echo "Error: cross target $REQUESTED_TARGET needs an OCaml cross toolchain for its triple (see --list-targets); this host builds $target" >&2; exit 1 ;;
    esac
fi
if [ -z "$REQUESTED_TARGET" ] && [ "$arch" = "x64" ] && [ "$os" = "linux" ] && ! grep -qwi avx2 /proc/cpuinfo 2>/dev/null; then
    target="$target-baseline"
fi
if [ -z "$REQUESTED_TARGET" ] && [ "$os" = "linux" ]; then
    if [ -f /etc/alpine-release ] || { command -v ldd >/dev/null 2>&1 && ldd --version 2>&1 | grep -qi musl; }; then
        target="$target-musl"
    fi
fi

# OCC_NO_PIE in the environment selects the same variant as
# --no-pie, so a no-pie binary can never ship under the plain
# linux-x64 asset name (or vice versa; ELF type asserted below).
if [ -n "${OCC_NO_PIE:-}" ] && [ "$OCC_NO_PIE" != "0" ]; then
    NO_PIE=1
fi
if [ -n "$NO_PIE" ]; then
    if [ "$target" != "linux-x64" ]; then
        echo "Error: --no-pie variant is linux-x64 only (target is $target); Android needs PIE, other platforms keep ASLR" >&2
        exit 1
    fi
    target="linux-x64-nopie"
    export OCC_NO_PIE=1
fi

cd "$ROOT"
# Lite package codegen: -compact (no large-function inlining)
# shrinks .text; OCC_LITE_COMPACT=0 builds the uncompacted A/B.
export OCC_LITE_COMPACT="${OCC_LITE_COMPACT:-1}"
if [ "$os" = "linux" ]; then
    # ocamlopt links -Wl,-E (export-dynamic, for Dynlink) into a PIE
    # by default: ~46k dynamic symbols plus their relocations cost
    # ~7.7MB and startup time. The app never uses Dynlink (plugins
    # are out-of-process), so link without exported symbols for
    # release builds, keeping PIE/ASLR (non-PIE would save ~4.7MB
    # more; revisit when mature). GNU-ld specific, hence
    # linux-only. The flag goes through bin/link_flags.ml via this
    # env var: a dune workspace (env (release (link_flags ...)))
    # is overridden by the executable's own (link_flags (:include
    # ...)) and silently stopped applying in 0.1.77, growing the
    # stripped asset from ~22MB to ~30.5MB.
    # --force: link flags come from env via bin/sqrequest
        # link_flags.ml, which dune does not track; switching
        # PIE <-> no-pie in the same _build would silently keep
        # the old link (observed: sqrequest stayed DYN).  The
        # ELF-type assertion below is the backstop.
        OCC_NO_EXPORT_DYNAMIC=1 dune build --force --profile release bin/main.exe sqrequest/sqrequest.exe
else
    dune build --profile release bin/main.exe sqrequest/sqrequest.exe
fi
binary="$ROOT/_build/default/bin/main.exe"
if [ ! -f "$binary" ]; then
    echo "Error: built binary not found at $binary" >&2
    exit 1
fi
# sqrequest: standalone OCaml request program replacing the Bun
# fetch host (0.1.13: system needs no Bun/Node). Shipped next to
# the main binary; transport auto-discovery finds it there.
sq_binary="$ROOT/_build/default/sqrequest/sqrequest.exe"
# ocmini is now an independent plugin (plugins/ocmini); no
# separate ocmini binary/asset is shipped.
if [ ! -f "$sq_binary" ]; then
    echo "Error: built sqrequest not found at $sq_binary" >&2
    exit 1
fi

# ELF type must match the variant: no-pie assets are ET_EXEC,
# default Linux assets ET_DYN (PIE).  Catches a silently dropped
# -no-pie (or a stray OCC_NO_PIE) before packaging.
if [ "$os" = "linux" ] && command -v readelf >/dev/null 2>&1; then
    want_type="DYN"
    [ -n "$NO_PIE" ] && want_type="EXEC"
    for check_binary in "$binary" "$sq_binary"; do
        got_type=$(readelf -h "$check_binary" | sed -n 's/.*Type:[[:space:]]*\([A-Z]*\).*/\1/p')
        if [ "$got_type" != "$want_type" ]; then
            echo "Error: $check_binary ELF type is $got_type, want $want_type for target $target" >&2
            exit 1
        fi
        echo "ELF type ($(basename "$check_binary")): $got_type (target $target)"
    done
fi

# glibc 2.31 (Ubuntu 20.04 / Debian 11, the original's floor):
# fail the release if the
# binary picked up a newer GLIBC symbol version (lib/pty_stubs.c
# pins the known ones; this catches future drift).
# GLIBC_FLOOR overrides the floor (e.g. 2.35 for aarch64 builds on
# Ubuntu 22.04: the 2.31 shims in lib/pty_stubs.c are x86_64-only).
GLIBC_FLOOR="${GLIBC_FLOOR:-2.31}"
if [ "$os" = "linux" ] && command -v objdump >/dev/null 2>&1; then
    for check_binary in "$binary" "$sq_binary"; do
        max_glibc=$(objdump -T "$check_binary" | grep -o 'GLIBC_[0-9.]*' | sort -Vu | tail -n 1)
        if [ -n "$max_glibc" ]; then
            echo "Max GLIBC symbol version ($(basename "$check_binary")): $max_glibc"
            if [ "$(printf '%s\nGLIBC_%s\n' "$max_glibc" "$GLIBC_FLOOR" | sort -V | tail -n 1)" != "GLIBC_$GLIBC_FLOOR" ]; then
                echo "Error: $check_binary requires $max_glibc, above the glibc $GLIBC_FLOOR floor" >&2
                objdump -T "$check_binary" | grep -o 'GLIBC_[0-9.]* .*' | sort -V | tail -n 20 >&2 || true
                exit 1
            fi
        fi
    done
fi

# Export-dynamic regression guard: OCC_NO_EXPORT_DYNAMIC silently
# stopped applying once (0.1.77, +~8MB asset) and the CI stage
# missed it again in 0.1.188. Fail the release if the Linux
# binaries export more than a handful of dynamic symbols
# (shipped 0.1.192: ~250 lines incl. header; broken: ~40k).
if [ "$os" = "linux" ] && command -v readelf >/dev/null 2>&1; then
    for check_binary in "$binary" "$sq_binary"; do
        dynsym_lines=$(readelf --dyn-syms -W "$check_binary" | wc -l)
        echo "dynsym lines ($(basename "$check_binary")): $dynsym_lines"
        if [ "$dynsym_lines" -gt 1000 ]; then
            echo "Error: $check_binary exports $dynsym_lines dynsym lines; OCC_NO_EXPORT_DYNAMIC did not apply" >&2
            exit 1
        fi
    done
fi

mkdir -p "$OUT_DIR"
stage=$(mktemp -d "${TMPDIR:-/tmp}/opencode_release_XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/package/bin"
installed_binary="$APP"
if [ "$os" = "windows" ]; then
    installed_binary="$APP.exe"
fi
cp "$binary" "$stage/package/bin/$installed_binary"
chmod 755 "$stage/package/bin/$installed_binary"
sq_installed="sqrequest"
if [ "$os" = "windows" ]; then
    sq_installed="sqrequest.exe"
fi
cp "$sq_binary" "$stage/package/bin/$sq_installed"
chmod 755 "$stage/package/bin/$sq_installed"
# lite-split-16M: bundled catalog is an external file beside the
# binary (catalog_external.ml); without it the bundled catalog is
# unavailable and only cache/fetch remain.
if [ -f "$ROOT/catalog/catalog.bin" ]; then
    cp "$ROOT/catalog/catalog.bin" "$stage/package/bin/catalog.bin"
    echo "Including external catalog.bin ($(wc -c < "$ROOT/catalog/catalog.bin" | tr -d ' ') bytes)"
else
    echo "Error: catalog/catalog.bin missing (regenerate: release/make_catalog_bin.py)" >&2
    exit 1
fi
# Web UI bundle (serve mode): ship beside the binary as web/ when
# a bundle is available (OPENCODE_WEB_DIR or ./web in the repo).
# The same bundle is embedded in the binary (lib/web_bundle.ml,
# generated from ./web by release/embed_web.ml), so serve opens a
# complete UI even without the sibling directory; the shipped
# web/ keeps the bundle inspectable/replaceable in the tarball.
# lite-split-16M: the web UI is cut from the lite build (no
# embedded bundle, no sibling web/ in the package); serve answers
# non-API paths with an explicit lite message. A user-supplied
# OPENCODE_WEB_DIR disk bundle still works at runtime.
web_bundle=""
if [ -n "$web_bundle" ]; then
    mkdir -p "$stage/package/bin/web"
    cp -R "$web_bundle"/. "$stage/package/bin/web/"
    rm -f "$stage/package/bin/web/README.md"
    echo "Including web UI bundle from $web_bundle"
else
    echo "Lite build: no web UI bundle packaged"
fi
# Release binaries are stripped by default (user directive
# 2026-12-20): dune's release profile still compiles with -g and
# ocamlopt emits a full symtab, so debug_info + symtab/strtab are
# ~14MB of the unstripped binary and compress poorly. Keep the
# debug info as a separate dist artifact for backtrace
# symbolication. On Linux strip is mandatory: fail the release
# rather than silently ship an unstripped binary.
debug_file=""
sq_debug_file=""
file_size() { wc -c < "$1" | tr -d ' '; }
if [ "$os" = "linux" ]; then
    if ! command -v strip >/dev/null 2>&1; then
        echo "Error: strip not found; release binaries must ship stripped" >&2
        exit 1
    fi
    if command -v objcopy >/dev/null 2>&1; then
        debug_file="opencode-$target.debug"
        objcopy --only-keep-debug "$stage/package/bin/$installed_binary" \
            "$OUT_DIR/$debug_file"
        sq_debug_file="sqrequest-$target.debug"
        objcopy --only-keep-debug "$stage/package/bin/$sq_installed" \
            "$OUT_DIR/$sq_debug_file"
    fi
    for strip_binary in "$stage/package/bin/$installed_binary" "$stage/package/bin/$sq_installed"; do
        before=$(file_size "$strip_binary")
        strip --strip-all "$strip_binary"
        after=$(file_size "$strip_binary")
        echo "strip $(basename "$strip_binary"): $before -> $after bytes"
        if command -v readelf >/dev/null 2>&1 && readelf -S "$strip_binary" 2>/dev/null | grep -q '\.symtab'; then
            echo "Error: $strip_binary still has .symtab after strip" >&2
            exit 1
        fi
    done
elif command -v strip >/dev/null 2>&1; then
    # Non-Linux targets: strip with the host strip; flag spelling
    # differs (darwin), so this stays best-effort with a warning.
    for strip_binary in "$stage/package/bin/$installed_binary" "$stage/package/bin/$sq_installed"; do
        before=$(file_size "$strip_binary")
        strip "$strip_binary" 2>/dev/null || echo "Warning: strip failed for $strip_binary" >&2
        after=$(file_size "$strip_binary")
        echo "strip $(basename "$strip_binary"): $before -> $after bytes"
    done
else
    echo "Warning: strip not found; shipping unstripped $target binaries" >&2
fi
cat > "$stage/package/package.json" <<EOF
{
  "name": "@opencode/cli-$target",
  "version": "$VERSION",
  "license": "MIT",
  "bin": {
    "opencode": "./bin/$installed_binary",
    "sqrequest": "./bin/$sq_installed"
  },
  "files": [
    "bin"
  ]
}
EOF

filename="cli-$target-$VERSION.tgz"
tar -czf "$OUT_DIR/$filename" -C "$stage" package
cp "$ROOT/release/install.sh" "$OUT_DIR/install.sh"
# Version discovery for install.sh (stands in for the update API,
# which the OCaml build is not published to).
printf '%s\n' "$VERSION" > "$OUT_DIR/latest.txt"
# Standalone archive shape (pack.ts archive()): linux tar.gz with
# fixed timestamps, other targets zip; <binary>-<target>.<ext>.
case "$target" in
    linux-*)
        archive="opencode-$target.tar.gz"
        touch -d '1980-01-01T00:00:00Z' "$stage/package/bin/$installed_binary" "$stage/package/bin/$sq_installed" 2>/dev/null || true
        archive_members="$installed_binary $sq_installed catalog.bin"
        if [ -d "$stage/package/bin/web" ]; then
            archive_members="$archive_members web"
        fi
        tar --mtime=@0 --owner=0 --group=0 --numeric-owner -czf "$OUT_DIR/$archive" -C "$stage/package/bin" $archive_members 2>/dev/null \
            || tar -czf "$OUT_DIR/$archive" -C "$stage/package/bin" $archive_members
        ;;
    *)
        archive="opencode-$target.zip"
        if command -v zip >/dev/null 2>&1; then
            (cd "$stage/package/bin" && zip -X -q "$OUT_DIR/$archive" "$installed_binary" "$sq_installed" catalog.bin)
        else
            archive=""
            echo "Warning: no zip found, skipping standalone archive" >&2
        fi
        ;;
esac
chmod 755 "$OUT_DIR/install.sh"

# Checksums in sha256sum format so installers can verify downloads.
if command -v sha256sum >/dev/null 2>&1; then
    (cd "$OUT_DIR" && sha256sum "$filename" install.sh latest.txt ${archive:+"$archive"} ${debug_file:+"$debug_file"} ${sq_debug_file:+"$sq_debug_file"} > checksums.txt)
elif command -v shasum >/dev/null 2>&1; then
    (cd "$OUT_DIR" && shasum -a 256 "$filename" install.sh latest.txt ${archive:+"$archive"} ${debug_file:+"$debug_file"} ${sq_debug_file:+"$sq_debug_file"} > checksums.txt)
else
    echo "Warning: no sha256sum/shasum found, skipping checksums.txt" >&2
fi

echo "Built $OUT_DIR/$filename"
echo "Target: $target  Version: $VERSION"
ls -lh "$OUT_DIR/$filename"
