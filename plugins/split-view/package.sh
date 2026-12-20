#!/usr/bin/env bash
# Build the independent plugin tarball (not part of the main
# program package): split-view-plugin-<version>-linux-x64.tgz
# containing split-view/{server,tui,README.md,sources}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/split-view"
cp server tui README.md build.sh package.sh \
   server.ml tui.ml "$stage/split-view/"
chmod +x "$stage/split-view/server" "$stage/split-view/tui"
tar czf "split-view-plugin-$VERSION-linux-x64.tgz" -C "$stage" split-view
echo "split-view-plugin-$VERSION-linux-x64.tgz"
