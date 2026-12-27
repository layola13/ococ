#!/usr/bin/env bash
# Independent plugin tarball:
# savm-safe-plugin-<version>-linux-x64.tgz containing
# savm-safe/{server,tui,README.md,sources}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/savm-safe"
cp server tui README.md build.sh package.sh \
   safe_common.ml server.ml tui.ml "$stage/savm-safe/"
mkdir -p "$stage/savm-safe/lib"
cp ../../lib/json.ml ../../lib/plugin_sdk.ml "$stage/savm-safe/lib/"
chmod +x "$stage/savm-safe/server" "$stage/savm-safe/tui"
printf '%s\n' "$VERSION" > "$stage/savm-safe/VERSION"
printf '{"name":"savm-safe","version":"%s","platform":"linux-x64","server":"server","tui":"tui"}\n' "$VERSION" > "$stage/savm-safe/manifest.json"
tar czf "savm-safe-plugin-$VERSION-linux-x64.tgz" -C "$stage" savm-safe
echo "savm-safe-plugin-$VERSION-linux-x64.tgz"
