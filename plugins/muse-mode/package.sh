#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/muse-mode"
cp server tui README.md build.sh package.sh muse_common.ml server.ml tui.ml "$stage/muse-mode/"
chmod +x "$stage/muse-mode/server" "$stage/muse-mode/tui"
tar czf "muse-mode-plugin-$VERSION-linux-x64.tgz" -C "$stage" muse-mode
echo "muse-mode-plugin-$VERSION-linux-x64.tgz"
