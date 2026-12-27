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
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" $SOURCES server.ml tui.ml frontend.ml cxu.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part$EXE" unix.cmxa threads.cmxa str.cmxa \
    json.ml plugin_sdk.ml $SOURCES "$part.ml")
  chmod +x "$part$EXE"
done
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/cxu$EXE" unix.cmxa threads.cmxa str.cmxa \
  json.ml cxu_console.ml cxu_common.ml cxu_git_common.ml explorer_common.ml cxu_theme_common.ml cxu_lang_common.ml split_common.ml cxu.ml)
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/frontend$EXE" unix.cmxa threads.cmxa \
  json.ml plugin_sdk.ml split_common.ml frontend.ml)
chmod +x "frontend$EXE" "cxu$EXE"
echo "built: server$EXE tui$EXE frontend$EXE cxu$EXE"
