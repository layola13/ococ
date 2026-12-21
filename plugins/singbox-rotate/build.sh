#!/usr/bin/env bash
# Build the singbox-rotate plugin executables (server + tui) against
# the host plugin SDK.
set -euo pipefail
cd "$(dirname "$0")"
OUT="$(pwd)"
LIB="${OCOC_LIB:-../../lib}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" breaklimit_common.ml server.ml tui.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OUT/$part" unix.cmxa threads.cmxa \
    json.ml plugin_sdk.ml breaklimit_common.ml "$part.ml")
  chmod +x "$part"
done
echo "built: server tui"
