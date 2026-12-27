#!/usr/bin/env bash
# Independent plugin tarball:
# priten-rule-plugin-<version>-<platform>.tgz containing
# priten-rule/{server,tui,README.md,sources}.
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
mkdir -p "$stage/priten-rule"
cp "server$EXE" "tui$EXE" README.md build.sh package.sh \
   priten_common.ml server.ml tui.ml "$stage/priten-rule/"
mkdir -p "$stage/priten-rule/lib"
cp ../../lib/json.ml ../../lib/plugin_sdk.ml "$stage/priten-rule/lib/"
chmod +x "$stage/priten-rule/server$EXE" "$stage/priten-rule/tui$EXE"
printf '%s\n' "$VERSION" > "$stage/priten-rule/VERSION"
printf '{"name":"priten-rule","version":"%s","platform":"%s","server":"server%s","tui":"tui%s"}\n' "$VERSION" "$PLATFORM" "$EXE" "$EXE" > "$stage/priten-rule/manifest.json"
tar czf "priten-rule-plugin-$VERSION-$PLATFORM.tgz" -C "$stage" priten-rule
echo "priten-rule-plugin-$VERSION-$PLATFORM.tgz"
