#!/usr/bin/env bash
# Build the single cxu plugin executables (server + tui + cxu CLI)
# against the host plugin SDK.
set -euo pipefail
cd "$(dirname "$0")"
LIB="${OCOC_LIB:-../../lib}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
SOURCES="cxu_share_common.ml cxu_console.ml cxu_common.ml cxu_git_common.ml explorer_common.ml cxu_theme_common.ml cxu_lang_common.ml split_common.ml cxu_panels.ml"
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" $SOURCES server.ml tui.ml frontend.ml cxu.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part" unix.cmxa threads.cmxa str.cmxa \
    json.ml plugin_sdk.ml $SOURCES "$part.ml")
  chmod +x "$part"
done
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/cxu" unix.cmxa threads.cmxa str.cmxa \
  json.ml cxu_console.ml cxu_common.ml cxu_git_common.ml explorer_common.ml cxu_theme_common.ml cxu_lang_common.ml split_common.ml cxu.ml)
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/frontend" unix.cmxa threads.cmxa \
  json.ml plugin_sdk.ml split_common.ml frontend.ml)
chmod +x frontend cxu
echo "built: server tui frontend cxu"
