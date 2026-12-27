#!/usr/bin/env bash
# Independent plugin tarball:
# swarm-plugin-<version>-<platform>.tgz containing
# swarm/{server,tui,README.md,sources,skills}.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:?usage: package.sh <version> [platform]}"
# Platform parameter (default keeps the historical linux-x64
# package): windows-x64 entries carry .exe (mingw build,
# host resolves server.exe/tui.exe); other platforms are
# extensionless. The tarball name and manifest platform /
# server / tui fields follow the same caliber.
PLATFORM="${2:-linux-x64}"
case "$PLATFORM" in
  windows-x64) EXE=.exe ;;
  linux-x64|linux-arm64|darwin-arm64|darwin-x64) EXE= ;;
  *) echo "package.sh: unknown platform $PLATFORM" >&2; exit 2 ;;
esac
./build.sh
# The built entries must match the platform suffix: packaging
# a Linux build as windows-x64 (or vice versa) would ship a
# plugin the host cannot discover/spawn.
for entry in server tui; do
  if [ ! -f "$entry$EXE" ]; then
    echo "package.sh: $entry$EXE missing after build (platform $PLATFORM); toolchain/platform mismatch" >&2
    exit 1
  fi
done
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/swarm/skills/swarm-coordinator" "$stage/swarm/lib" "$stage/swarm/locales"
cp "server$EXE" "tui$EXE" README.md build.sh package.sh swarm_common.ml server.ml tui.ml \
   "$stage/swarm/"
cp locales/en.json locales/zh.json "$stage/swarm/locales/"
cp skills/swarm-coordinator/SKILL.md \
   "$stage/swarm/skills/swarm-coordinator/"
# build.sh compiles ../../lib/json.ml + plugin_sdk.ml;
# bundle copies so the tarball can rebuild standalone
# (build.sh prefers the in-repo lib when present)
cp ../../lib/json.ml ../../lib/plugin_sdk.ml "$stage/swarm/lib/"
chmod +x "$stage/swarm/server$EXE" "$stage/swarm/tui$EXE"
printf '%s\n' "$VERSION" > "$stage/swarm/VERSION"
printf '{"name":"swarm","version":"%s","platform":"%s","server":"server%s","tui":"tui%s"}\n' "$VERSION" "$PLATFORM" "$EXE" "$EXE" > "$stage/swarm/manifest.json"
tar czf "swarm-plugin-$VERSION-$PLATFORM.tgz" -C "$stage" swarm
echo "swarm-plugin-$VERSION-$PLATFORM.tgz"
