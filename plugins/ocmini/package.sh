#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/ocmini"
cp server tui README.md build.sh package.sh  server.ml tui.ml "$stage/ocmini/"
chmod +x "$stage/ocmini/server" "$stage/ocmini/tui"
tar czf "ocmini-plugin-$VERSION-linux-x64.tgz" -C "$stage" ocmini
echo "ocmini-plugin-$VERSION-linux-x64.tgz"
