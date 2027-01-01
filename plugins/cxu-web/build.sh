#!/usr/bin/env bash
# Build the cxu-web compatibility shim executables:
# server + tui, both empty (front-end, back-end and the
# /cxu-web command live in the cxu plugin package).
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
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" server.ml tui.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part$EXE" unix.cmxa \
    threads.cmxa str.cmxa json.ml plugin_sdk.ml "$part.ml")
  chmod +x "$part$EXE"
done
echo "built: server$EXE tui$EXE"
ls -la "server$EXE" "tui$EXE"
