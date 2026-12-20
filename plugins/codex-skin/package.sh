#!/usr/bin/env bash
# Build the independent plugin tarball (not part of the main
# program package): codex-skin-plugin-<version>-linux-x64.tgz
# containing codex-skin/{server,tui,README.md,NOTICE,sources}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/codex-skin"
cp server tui frontend README.md NOTICE CODEX-TUI-PARITY.md build.sh package.sh \
   codex_skin_common.ml server.ml tui.ml frontend.ml "$stage/codex-skin/"
chmod +x "$stage/codex-skin/server" "$stage/codex-skin/tui" "$stage/codex-skin/frontend"
tar czf "codex-skin-plugin-$VERSION-linux-x64.tgz" -C "$stage" codex-skin
echo "codex-skin-plugin-$VERSION-linux-x64.tgz"
