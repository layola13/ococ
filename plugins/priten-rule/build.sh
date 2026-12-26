#!/usr/bin/env bash
# Build the independent priten-rule plugin executables:
# server (step/tool hooks only, no tools) + tui
# (/priten-rule panel, blue P indicator).
set -euo pipefail
cd "$(dirname "$0")"
if [ -n "${OCOC_LIB:-}" ]; then LIB="$OCOC_LIB"
elif [ -f ../../lib/json.ml ]; then LIB="../../lib"
else LIB="./lib"; fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" priten_common.ml server.ml tui.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part" unix.cmxa \
    threads.cmxa str.cmxa json.ml plugin_sdk.ml priten_common.ml "$part.ml")
  chmod +x "$part"
done
echo "built: server tui"
ls -la server tui
