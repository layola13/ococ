#!/usr/bin/env bash
# Independent plugin tarball:
# openairouter-plugin-<version>-<platform>.tgz containing
# openairouter/{openairouter,README.md,sources,lib}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version> [platform]}"
PLATFORM="${2:-linux-x64}"
case "$PLATFORM" in
  windows-x64) EXE=.exe ;;
  linux-x64|linux-arm64|darwin-arm64|darwin-x64) EXE= ;;
  *) echo "package.sh: unknown platform $PLATFORM" >&2; exit 2 ;;
esac
./build.sh
if [ ! -f "openairouter$EXE" ]; then
  echo "package.sh: openairouter$EXE missing after build (platform $PLATFORM); toolchain/platform mismatch" >&2
  exit 1
fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/openairouter/lib"
cp "openairouter$EXE" README.md build.sh package.sh openairouter.ml \
   test_openairouter.py "$stage/openairouter/"
cp ../../lib/json.ml ../../lib/system_prompt.ml "$stage/openairouter/lib/"
chmod +x "$stage/openairouter/openairouter$EXE"
printf '%s\n' "$VERSION" > "$stage/openairouter/VERSION"
printf '{"name":"openairouter","version":"%s","platform":"%s","server":"openairouter%s"}\n' \
  "$VERSION" "$PLATFORM" "$EXE" > "$stage/openairouter/manifest.json"
tar czf "openairouter-plugin-$VERSION-$PLATFORM.tgz" -C "$stage" openairouter
echo "openairouter-plugin-$VERSION-$PLATFORM.tgz"
