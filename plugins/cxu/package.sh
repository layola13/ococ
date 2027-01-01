#!/usr/bin/env bash
# Build the independent plugin tarball:
# cxu-plugin-<version>-<platform>.tgz containing
# cxu/{server,tui,cxu,README.md,sources}. ONE plugin:
# replay/git/explorer/theme/lang panels inside.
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
for entry in server tui web-backend; do
  if [ ! -f "$entry$EXE" ]; then
    echo "package.sh: $entry$EXE missing after build (platform $PLATFORM); toolchain/platform mismatch" >&2
    exit 1
  fi
done
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/cxu/locales"
cp locales/*.json "$stage/cxu/locales/"
# cxu web front-end single-file asset (stage 1 copy, served
# by ococ at /cxu-web from plugins/cxu/web/assets/). The
# asset is prebuilt and committed; packaging without it
# would ship a broken /cxu-web, so fail instead.
if [ ! -f web/assets/index.html ]; then
  echo "package.sh: web/assets/index.html missing; build the cxu web front-end first (web/build.mjs)" >&2
  exit 1
fi
mkdir -p "$stage/cxu/web/assets"
cp web/assets/index.html "$stage/cxu/web/assets/"
cp "server$EXE" "tui$EXE" "frontend$EXE" "cxu$EXE" "web-backend$EXE" README.md build.sh package.sh \
   cxu_console.ml cxu_common.ml cxu_share_common.ml cxu_git_common.ml \
   explorer_common.ml cxu_theme_common.ml cxu_lang_common.ml \
   split_common.ml cxu_panels.ml cxu_web_common.ml \
   web_ws.ml web_host.ml web_price.ml web_backend.ml web_pty.ml pty_stubs.c web_search.ml web_ssh.ml web_panel.ml web_api.ml web_main.ml \
   server.ml tui.ml frontend.ml cxu.ml "$stage/cxu/"
chmod +x "$stage/cxu/server$EXE" "$stage/cxu/tui$EXE" "$stage/cxu/frontend$EXE" "$stage/cxu/cxu$EXE" "$stage/cxu/web-backend$EXE"
printf '%s\n' "$VERSION" > "$stage/cxu/VERSION"
printf '{"name":"cxu","version":"%s","platform":"%s","server":"server%s","tui":"tui%s"}\n' "$VERSION" "$PLATFORM" "$EXE" "$EXE" > "$stage/cxu/manifest.json"
tar czf "cxu-plugin-$VERSION-$PLATFORM.tgz" -C "$stage" cxu
echo "cxu-plugin-$VERSION-$PLATFORM.tgz"
