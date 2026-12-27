#!/usr/bin/env bash
# Independent plugin tarball:
# savm-safe-plugin-<version>-<platform>.tgz containing
# savm-safe/{server,tui,README.md,sources}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version> [platform]}"
# Platform parameter (default keeps the historical linux-x64
# package): windows-x64 entries carry .exe (mingw build,
# host resolves server.exe/tui.exe); other platforms are
# extensionless. The tarball name and manifest platform /
# server / tui fields follow the same caliber.
PLATFORM="${2:-linux-x64}"
case "$PLATFORM" in
  windows-x64) EXE=.exe ;;
  linux-x64|linux-arm64|darwin-arm64|darwin-x64) EXE= ;;
  *) echo "package.sh: unknown platform $PLATFORM" >&2; exit 2 ;;
esac
./build.sh
# The built entries must match the platform suffix: packaging
# a Linux build as windows-x64 (or vice versa) would ship a
# plugin the host cannot discover/spawn.
for entry in server tui; do
  if [ ! -f "$entry$EXE" ]; then
    echo "package.sh: $entry$EXE missing after build (platform $PLATFORM); toolchain/platform mismatch" >&2
    exit 1
  fi
done
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/savm-safe"
cp "server$EXE" "tui$EXE" README.md build.sh package.sh \
   safe_common.ml server.ml tui.ml "$stage/savm-safe/"
mkdir -p "$stage/savm-safe/lib"
cp ../../lib/json.ml ../../lib/plugin_sdk.ml "$stage/savm-safe/lib/"
chmod +x "$stage/savm-safe/server$EXE" "$stage/savm-safe/tui$EXE"
printf '%s\n' "$VERSION" > "$stage/savm-safe/VERSION"
printf '{"name":"savm-safe","version":"%s","platform":"%s","server":"server%s","tui":"tui%s"}\n' "$VERSION" "$PLATFORM" "$EXE" "$EXE" > "$stage/savm-safe/manifest.json"
tar czf "savm-safe-plugin-$VERSION-$PLATFORM.tgz" -C "$stage" savm-safe
echo "savm-safe-plugin-$VERSION-$PLATFORM.tgz"
