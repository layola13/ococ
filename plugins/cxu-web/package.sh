#!/usr/bin/env bash
# Independent plugin tarball:
# cxu-web-plugin-<version>-<platform>.tgz containing
# cxu-web/{server,tui,README.md,sources}.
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
mkdir -p "$stage/cxu-web"
cp "server$EXE" "tui$EXE" README.md build.sh package.sh \
   cxu_web_common.ml server.ml tui.ml "$stage/cxu-web/"
mkdir -p "$stage/cxu-web/assets"
cp assets/index.html "$stage/cxu-web/assets/"
# React front-end source (build-time only; the shipped asset
# above is precompiled, runtime needs no Bun/Node). Source is
# included so the bundle is reproducible from the package.
mkdir -p "$stage/cxu-web/web-src"
cp web-src/package.json web-src/package-lock.json web-src/build.mjs \
   web-src/index.template.html web-src/test.mjs "$stage/cxu-web/web-src/"
cp -r web-src/src "$stage/cxu-web/web-src/"
mkdir -p "$stage/cxu-web/lib"
cp ../../lib/json.ml ../../lib/plugin_sdk.ml ../../lib/image_web_preview.ml "$stage/cxu-web/lib/"
chmod +x "$stage/cxu-web/server$EXE" "$stage/cxu-web/tui$EXE"
printf '%s\n' "$VERSION" > "$stage/cxu-web/VERSION"
printf '{"name":"cxu-web","version":"%s","platform":"%s","server":"server%s","tui":"tui%s"}\n' "$VERSION" "$PLATFORM" "$EXE" "$EXE" > "$stage/cxu-web/manifest.json"
tar czf "cxu-web-plugin-$VERSION-$PLATFORM.tgz" -C "$stage" cxu-web
echo "cxu-web-plugin-$VERSION-$PLATFORM.tgz"
