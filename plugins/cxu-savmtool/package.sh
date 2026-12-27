#!/usr/bin/env bash
# Independent plugin tarball:
# cxu-savmtool-plugin-<version>-<platform>.tgz containing
# cxu-savmtool/{server,tui,cxu-savm,README.md,sources}.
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
mkdir -p "$stage/cxu-savmtool"
cp "server$EXE" "tui$EXE" "cxu-savm$EXE" README.md build.sh package.sh \
   fetch-treesitter.sh savm_config.ml savm_common.ml \
   savm_treesitter.ml savm_treesitter_stubs.c cxu_savm.ml \
   server.ml tui.ml "$stage/cxu-savmtool/"
# build.sh compiles ../../lib/json.ml + plugin_sdk.ml;
# bundle copies so the tarball can rebuild standalone
# (build.sh prefers the in-repo lib when present)
mkdir -p "$stage/cxu-savmtool/lib"
cp ../../lib/json.ml ../../lib/plugin_sdk.ml "$stage/cxu-savmtool/lib/"
chmod +x "$stage/cxu-savmtool/server$EXE" "$stage/cxu-savmtool/tui$EXE" \
  "$stage/cxu-savmtool/cxu-savm$EXE"
printf '%s\n' "$VERSION" > "$stage/cxu-savmtool/VERSION"
printf '{"name":"cxu-savmtool","version":"%s","platform":"%s","server":"server%s","tui":"tui%s"}\n' "$VERSION" "$PLATFORM" "$EXE" "$EXE" > "$stage/cxu-savmtool/manifest.json"
tar czf "cxu-savmtool-plugin-$VERSION-$PLATFORM.tgz" -C "$stage" cxu-savmtool
echo "cxu-savmtool-plugin-$VERSION-$PLATFORM.tgz"
