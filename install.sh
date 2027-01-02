#!/usr/bin/env bash
# ococ installer: download prebuilt assets from GitHub Releases, no compilation.
set -euo pipefail
REPO="layola13/ococ"
UA="ococ-installer"
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) PLAT="linux-x64" ;;
  Linux-aarch64|Linux-arm64) PLAT="linux-arm64" ;;
  Darwin-arm64) PLAT="darwin-arm64" ;;
  *) echo "unsupported platform: $(uname -s)-$(uname -m)" >&2; exit 1 ;;
esac
# resolve latest tag without API (avoids 403 rate limit)
TAG="$(curl -fsSL -A "$UA" -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest" | sed 's#.*/tag/##')"
[ -n "$TAG" ] || { echo "cannot resolve latest release" >&2; exit 1; }
VER="${TAG##*-}"
echo "installing ococ $TAG ($PLAT)"
BASE="https://github.com/$REPO/releases/download/$TAG"
TMP="$(mktemp -d 2>/dev/null || mktemp -d -p /tmp 2>/dev/null || { d="$HOME/.cache/ococ-install-$$"; mkdir -p "$d"; echo "$d"; })"; trap 'rm -rf "$TMP"' EXIT
dl() { curl -fL --retry 3 -A "$UA" -o "$TMP/$1" "$BASE/$1"; }
dl "opencode-$PLAT.tar.gz"
dl "opencode-$PLAT-lite16m.tar.gz" || true
dl "opencode-$PLAT-lite10m.tar.gz" || true
for p in cxu cxu-savmtool cxu-web swarm savm-safe priten-rule openairouter repomap; do
  dl "$p-plugin-$VER-$PLAT.tgz" && echo "downloaded plugin $p"
done
BIN="${PREFIX:-$HOME/.local/bin}"; mkdir -p "$BIN"
# config dir must match the loader (OPENCODE_CONFIG_DIR wins,
# else XDG_CONFIG_HOME/opencode): installing plugins anywhere
# else leaves the old copies loaded (user 2026-12-30)
CONFDIR="${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}"
PLUGDIR="$CONFDIR/plugins"; mkdir -p "$PLUGDIR"
tar -xzf "$TMP/opencode-$PLAT.tar.gz" -C "$TMP"
install -m755 "$TMP/opencode" "$BIN/opencode"; ln -sf opencode "$BIN/ococ"; ln -sf opencode "$BIN/cxu"
[ -f "$TMP/sqrequest" ] && install -m755 "$TMP/sqrequest" "$BIN/sqrequest" || true
for tier in 16 10; do
  f="$TMP/opencode-$PLAT-lite${tier}m.tar.gz"
  if [ -f "$f" ]; then
    mkdir -p "$TMP/lite$tier"; tar -xzf "$f" -C "$TMP/lite$tier"
    b="$(find "$TMP/lite$tier" -name "opencode" -o -name "opencode-fast*" -type f | head -1)"
    [ -n "$b" ] && install -m755 "$b" "$BIN/ococ$tier"
  fi
done
for f in "$TMP"/*-plugin-*.tgz; do [ -f "$f" ] || continue; n="$(basename "$f" | sed "s/-plugin-.*//")"; rm -rf "$PLUGDIR/$n"; mkdir -p "$TMP/pl-$n"; tar -xzf "$f" -C "$TMP/pl-$n"; cp -R "$TMP/pl-$n/$n" "$PLUGDIR/$n" 2>/dev/null || cp -R "$TMP/pl-$n" "$PLUGDIR/$n"; rm -rf "$CONFDIR/plugin/$n"; v="$(cat "$PLUGDIR/$n/VERSION" 2>/dev/null || echo unknown)"; echo "plugin $n $v -> $PLUGDIR/$n"; [ "$v" = "$VER" ] || { echo "plugin $n version mismatch: installed $v, expected $VER" >&2; exit 1; }; done
echo "done: $BIN/ococ $BIN/opencode $BIN/cxu $BIN/ococ16 $BIN/ococ10, plugins in $PLUGDIR"
case ":$PATH:" in *":$BIN:"*) ;; *) echo "note: add $BIN to PATH" ;; esac
