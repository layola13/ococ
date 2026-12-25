#!/usr/bin/env bash
# Build the independent swarm plugin server executable
# (tool swarm; the /swarm TUI panel is a separate part).
# Thin like cxu-savmtool's server: json + plugin_sdk +
# swarm_common + server, no engine, no Bun/Node.
set -euo pipefail
cd "$(dirname "$0")"
# in-repo lib preferred; packaged tarball carries ./lib
if [ -n "${OCOC_LIB:-}" ]; then LIB="$OCOC_LIB"
elif [ -f ../../lib/json.ml ]; then LIB="../../lib"
else LIB="./lib"; fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" swarm_common.ml server.ml "$stage/"
(cd "$stage" && ocamlopt -thread -o "$OLDPWD/server" unix.cmxa \
  threads.cmxa str.cmxa json.ml plugin_sdk.ml swarm_common.ml server.ml)
chmod +x server
echo "built: server"
ls -la server
