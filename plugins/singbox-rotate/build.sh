#!/usr/bin/env bash
# Build the singbox-rotate server plugin executable against the host plugin SDK.
set -euo pipefail
cd "$(dirname "$0")"
OUT="$(pwd)"
LIB="${OCOC_LIB:-../../lib}"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" server.ml "$stage/"
(cd "$stage" && ocamlopt -thread -o "$OUT/server" unix.cmxa threads.cmxa \
  json.ml plugin_sdk.ml server.ml)
chmod +x "$OUT/server"
echo "built: server"
