#!/usr/bin/env bash
# Build the independent swarm plugin executables:
# server (tool swarm) + tui (/swarm panel), thin like
# cxu-savmtool: json + plugin_sdk + swarm_common + part,
# no engine, no Bun/Node. Both parts share swarm_common,
# so panel writes and server allocation read one state.
set -euo pipefail
cd "$(dirname "$0")"
# in-repo lib preferred; packaged tarball carries ./lib
if [ -n "${OCOC_LIB:-}" ]; then LIB="$OCOC_LIB"
elif [ -f ../../lib/json.ml ]; then LIB="../../lib"
else LIB="./lib"; fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$LIB/json.ml" "$LIB/plugin_sdk.ml" swarm_common.ml server.ml tui.ml "$stage/"
for part in server tui; do
  (cd "$stage" && ocamlopt -thread -o "$OLDPWD/$part" unix.cmxa \
    threads.cmxa str.cmxa json.ml plugin_sdk.ml swarm_common.ml "$part.ml")
  chmod +x "$part"
done
echo "built: server tui"
ls -la server tui
