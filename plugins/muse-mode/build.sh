#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
LIB="${OCOC_LIB:-../../lib}"
stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" muse_common.ml server.ml tui.ml frontend.ml "$stage/"
for part in server tui frontend; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part" unix.cmxa threads.cmxa json.ml plugin_sdk.ml muse_common.ml "$part.ml")
  chmod +x "$part"
done
echo "built: server tui frontend"
