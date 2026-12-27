#!/usr/bin/env bash
# Independent plugin tarball:
# swarm-plugin-<version>-linux-x64.tgz containing
# swarm/{server,tui,README.md,sources,skills}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version>}"
./build.sh
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/swarm/skills/swarm-coordinator" "$stage/swarm/lib" "$stage/swarm/locales"
cp server tui README.md build.sh package.sh swarm_common.ml server.ml tui.ml \
   "$stage/swarm/"
cp locales/en.json locales/zh.json "$stage/swarm/locales/"
cp skills/swarm-coordinator/SKILL.md \
   "$stage/swarm/skills/swarm-coordinator/"
# build.sh compiles ../../lib/json.ml + plugin_sdk.ml;
# bundle copies so the tarball can rebuild standalone
# (build.sh prefers the in-repo lib when present)
cp ../../lib/json.ml ../../lib/plugin_sdk.ml "$stage/swarm/lib/"
chmod +x "$stage/swarm/server" "$stage/swarm/tui"
printf '%s\n' "$VERSION" > "$stage/swarm/VERSION"
printf '{"name":"swarm","version":"%s","platform":"linux-x64","server":"server","tui":"tui"}\n' "$VERSION" > "$stage/swarm/manifest.json"
tar czf "swarm-plugin-$VERSION-linux-x64.tgz" -C "$stage" swarm
echo "swarm-plugin-$VERSION-linux-x64.tgz"
