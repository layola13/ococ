#!/usr/bin/env bash
# Build the independent cxu-web plugin executables:
# server (step/tool hooks only, no tools) + tui
# (/cxu-web panel, blue P indicator).
set -euo pipefail
cd "$(dirname "$0")"

# Native Windows (mingw) ocamlopt emits <name>.exe and Windows
# only launches executables with their extension, so every
# output name carries the toolchain's ext_exe suffix (.exe on
# Win32, empty elsewhere); the host resolves server[.exe] /
# tui[.exe] to match (lib/plugin_ocaml.ml).
EXE="$(ocamlopt -config | sed -n 's/^ext_exe: *//p' | tr -d '\r')"
if [ -n "${OCOC_LIB:-}" ]; then LIB="$OCOC_LIB"
elif [ -f ../../lib/json.ml ]; then LIB="../../lib"
else LIB="./lib"; fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" "$LIB/image_web_preview.ml" cxu_web_common.ml server.ml tui.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part$EXE" unix.cmxa \
    threads.cmxa str.cmxa json.ml plugin_sdk.ml image_web_preview.ml cxu_web_common.ml "$part.ml")
  chmod +x "$part$EXE"
done
echo "built: server$EXE tui$EXE"
ls -la "server$EXE" "tui$EXE"
