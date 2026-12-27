#!/usr/bin/env bash
# Independent plugin tarball:
# priten-rule-plugin-<version>-linux-x64.tgz containing
# priten-rule/{server,tui,README.md,sources}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/priten-rule"
cp server tui README.md build.sh package.sh \
   priten_common.ml server.ml tui.ml "$stage/priten-rule/"
mkdir -p "$stage/priten-rule/lib"
cp ../../lib/json.ml ../../lib/plugin_sdk.ml "$stage/priten-rule/lib/"
chmod +x "$stage/priten-rule/server" "$stage/priten-rule/tui"
printf '%s\n' "$VERSION" > "$stage/priten-rule/VERSION"
printf '{"name":"priten-rule","version":"%s","platform":"linux-x64","server":"server","tui":"tui"}\n' "$VERSION" > "$stage/priten-rule/manifest.json"
tar czf "priten-rule-plugin-$VERSION-linux-x64.tgz" -C "$stage" priten-rule
echo "priten-rule-plugin-$VERSION-linux-x64.tgz"
