#!/usr/bin/env bash
# Build the single cxu plugin executables (server + tui + cxu CLI)
# against the host plugin SDK.
set -euo pipefail
cd "$(dirname "$0")"

# Native Windows (mingw) ocamlopt emits <name>.exe and Windows
# only launches executables with their extension, so every
# output name carries the toolchain's ext_exe suffix (.exe on
# Win32, empty elsewhere); the host resolves server[.exe] /
# tui[.exe] to match (lib/plugin_ocaml.ml).
EXE="$(ocamlopt -config | sed -n 's/^ext_exe: *//p' | tr -d '\r')"
LIB="${OCOC_LIB:-../../lib}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
SOURCES="cxu_console.ml cxu_common.ml cxu_share_common.ml cxu_git_common.ml explorer_common.ml cxu_theme_common.ml cxu_lang_common.ml split_common.ml cxu_panels.ml"
WEB_SOURCES="web_ws.ml web_host.ml web_price.ml web_backend.ml web_pty.ml web_search.ml web_ssh.ml web_panel.ml web_api.ml"
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" "$LIB/image_web_preview.ml" $SOURCES cxu_web_common.ml $WEB_SOURCES pty_stubs.c web_main.ml server.ml tui.ml frontend.ml cxu.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part$EXE" unix.cmxa threads.cmxa str.cmxa \
    json.ml plugin_sdk.ml image_web_preview.ml $SOURCES cxu_web_common.ml "$part.ml")
  chmod +x "$part$EXE"
done
# cxu web back-end process (user 2027-01-01: front-end and
# back-end both in this package; the core only proxies).
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/web-backend$EXE" unix.cmxa threads.cmxa str.cmxa \
  json.ml $WEB_SOURCES pty_stubs.c web_main.ml)
chmod +x "web-backend$EXE"
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/cxu$EXE" unix.cmxa threads.cmxa str.cmxa \
  json.ml cxu_console.ml cxu_common.ml cxu_git_common.ml explorer_common.ml cxu_theme_common.ml cxu_lang_common.ml split_common.ml cxu.ml)
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/frontend$EXE" unix.cmxa threads.cmxa \
  json.ml plugin_sdk.ml split_common.ml frontend.ml)
chmod +x "frontend$EXE" "cxu$EXE"
# The cxu web front-end asset is prebuilt (web/build.mjs,
# bun) and committed; the OCaml build only verifies it is
# present so package.sh can ship it under web/assets/.
if [ -f web/assets/index.html ]; then
  echo "web asset: web/assets/index.html present"
else
  echo "build.sh: WARNING web/assets/index.html missing; /cxu-web will 404 until the front-end is built" >&2
fi
echo "built: server$EXE tui$EXE frontend$EXE cxu$EXE web-backend$EXE"
