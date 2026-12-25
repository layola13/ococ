#!/usr/bin/env bash
# Independent plugin tarball:
# cxu-savmtool-plugin-<version>-linux-x64.tgz containing
# cxu-savmtool/{server,tui,cxu-savm,README.md,sources}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/cxu-savmtool"
cp server tui cxu-savm README.md build.sh package.sh \
   fetch-treesitter.sh savm_config.ml savm_common.ml \
   savm_treesitter.ml savm_treesitter_stubs.c cxu_savm.ml \
   server.ml tui.ml "$stage/cxu-savmtool/"
chmod +x "$stage/cxu-savmtool/server" "$stage/cxu-savmtool/tui" \
  "$stage/cxu-savmtool/cxu-savm"
tar czf "cxu-savmtool-plugin-$VERSION-linux-x64.tgz" -C "$stage" cxu-savmtool
echo "cxu-savmtool-plugin-$VERSION-linux-x64.tgz"
