#!/usr/bin/env bash
# Build the independent plugin tarball:
# cxu-plugin-<version>-linux-x64.tgz containing
# cxu/{server,tui,cxu,README.md,sources}. ONE plugin:
# replay/git/explorer/theme/lang panels inside.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/cxu/locales"
cp locales/*.json "$stage/cxu/locales/"
cp server tui frontend cxu README.md build.sh package.sh \
   cxu_console.ml cxu_common.ml cxu_share_common.ml cxu_git_common.ml \
   explorer_common.ml cxu_theme_common.ml cxu_lang_common.ml \
   split_common.ml cxu_panels.ml server.ml tui.ml frontend.ml cxu.ml "$stage/cxu/"
chmod +x "$stage/cxu/server" "$stage/cxu/tui" "$stage/cxu/frontend" "$stage/cxu/cxu"
printf '%s\n' "$VERSION" > "$stage/cxu/VERSION"
printf '{"name":"cxu","version":"%s","platform":"linux-x64","server":"server","tui":"tui"}\n' "$VERSION" > "$stage/cxu/manifest.json"
tar czf "cxu-plugin-$VERSION-linux-x64.tgz" -C "$stage" cxu
echo "cxu-plugin-$VERSION-linux-x64.tgz"
