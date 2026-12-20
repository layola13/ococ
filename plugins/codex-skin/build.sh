#!/usr/bin/env bash
# Build the codex-skin plugin executables (server + tui) against
# the host plugin SDK. Run from the plugin directory inside the
# ococ repo, or set OCOC_LIB to a directory containing json.ml
# and plugin_sdk.ml (the release tarball ships prebuilt
# binaries; this script is for building from source).
set -euo pipefail
cd "$(dirname "$0")"
LIB="${OCOC_LIB:-../../lib}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" codex_skin_common.ml server.ml tui.ml frontend.ml "$stage/"
for part in server tui frontend; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part" unix.cmxa threads.cmxa \
    json.ml plugin_sdk.ml codex_skin_common.ml "$part.ml")
  chmod +x "$part"
done
echo "built: server tui frontend"
