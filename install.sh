#!/usr/bin/env bash
# ococ installer (user 2026-12-30): fetch the latest GitHub
# Release, verify checksums, install globally.
#
#   curl -fsSL https://raw.githubusercontent.com/layola13/ococ/main/install.sh | bash
#
# Installs into /usr/local/bin when writable, else
# ~/.local/bin (override: OCOC_INSTALL_DIR):
#   opencode  full build        ococ    -> opencode
#   ococ16    lite16 build      ococ10  lite10 build
#   sqrequest transport helper (beside the binaries)
# Plugins (cxu, cxu-savmtool, swarm, savm-safe, priten-rule,
# openairouter, cxu-web) go to
# ${XDG_CONFIG_HOME:-~/.config}/opencode/plugins/<name>
# (override: OCOC_PLUGIN_DIR). Full build only, as shipped.
#
# Options: --version 0.1.217  pin a release (default: latest)
#          --dry-run          print the plan, download nothing
# Env for mirrors/tests: OCOC_RELEASE_API (latest-release API
# URL), OCOC_DOWNLOAD_BASE (asset base URL, skips the API).
set -euo pipefail

REPO="layola13/ococ"
PLUGINS="cxu cxu-savmtool swarm savm-safe priten-rule openairouter cxu-web"
version=""
dry_run=0
while [ $# -gt 0 ]; do
  case "$1" in
    --version) version="${2:?--version needs a value}"; shift 2 ;;
    --dry-run) dry_run=1; shift ;;
    -h|--help) sed -n '2,24p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "install.sh: unknown option $1" >&2; exit 2 ;;
  esac
done

os="$(uname -s)"; arch="$(uname -m)"
case "$os/$arch" in
  Linux/x86_64|Linux/amd64) platform="linux-x64" ;;
  *)
    echo "install.sh: no release assets for $os/$arch yet (linux-x64 only in small releases; see https://github.com/$REPO/releases)" >&2
    exit 1 ;;
esac

if [ -n "${OCOC_INSTALL_DIR:-}" ]; then
  bin_dir="$OCOC_INSTALL_DIR"
elif [ -w /usr/local/bin ]; then
  bin_dir="/usr/local/bin"
else
  bin_dir="$HOME/.local/bin"
fi
plugin_dir="${OCOC_PLUGIN_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode/plugins}"

UA="ococ-install/1.0 (+https://github.com/$REPO)"
fetch() { # url dest
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --retry-delay 2 -A "$UA" "$1" -o "$2" || {
      echo "install.sh: download failed: $1" >&2
      echo "  (403 usually = GitHub rate limit on a shared IP; wait a few minutes and re-run, or pin with --version X.Y.Z)" >&2
      exit 1; }
  elif command -v wget >/dev/null 2>&1; then
    wget -q --tries=3 -U "$UA" "$1" -O "$2" || {
      echo "install.sh: download failed: $1" >&2; exit 1; }
  else echo "install.sh: need curl or wget" >&2; exit 1; fi
}
# Latest tag WITHOUT the REST API: github.com/.../releases/latest
# 302-redirects to .../releases/tag/<tag>. The API path is only a
# fallback: unauthenticated api.github.com is rate-limited per IP
# (60/hr), and on shared NAT/WSL egress that returns 403
# "API rate limit exceeded" -- the failure seen on 2026-12-30.
latest_tag_redirect() {
  local url=""
  if command -v curl >/dev/null 2>&1; then
    url="$(curl -fsSL -o /dev/null -w '%{url_effective}' -A "$UA" \
      "https://github.com/$REPO/releases/latest" 2>/dev/null || true)"
  elif command -v wget >/dev/null 2>&1; then
    url="$(wget -qO /dev/null -U "$UA" --max-redirect=0 \
      "https://github.com/$REPO/releases/latest" 2>&1 \
      | sed -n 's/.*Location: *\([^ ]*\).*/\1/p' | head -n 1 || true)"
  fi
  case "$url" in
    */releases/tag/*) printf '%s\n' "${url##*/releases/tag/}" ;;
    *) return 1 ;;
  esac
}
latest_tag_api() {
  local api="${OCOC_RELEASE_API:-https://api.github.com/repos/$REPO/releases/latest}"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL -A "$UA" -H 'Accept: application/vnd.github+json' "$api" 2>/dev/null
  elif command -v wget >/dev/null 2>&1; then
    wget -qO- -U "$UA" "$api" 2>/dev/null
  else echo "install.sh: need curl or wget" >&2; exit 1; fi
}

# Resolve the release tag + asset base.
if [ -n "${OCOC_DOWNLOAD_BASE:-}" ]; then
  base="${OCOC_DOWNLOAD_BASE%/}"
  [ -n "$version" ] || version="latest"
else
  if [ -n "$version" ]; then
    tag="v2.6.6-$version"
  else
    tag="$(latest_tag_redirect || true)"
    if [ -z "$tag" ]; then
      tag="$(latest_tag_api | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
    fi
    [ -n "$tag" ] || {
      echo "install.sh: could not resolve latest release (redirect and API both failed;" >&2
      echo "  403 = GitHub rate limit on a shared IP). Retry in a few minutes," >&2
      echo "  or pin a version: bash install.sh --version 0.1.217" >&2
      exit 1; }
    version="${tag##*-}"
  fi
  base="https://github.com/$REPO/releases/download/$tag"
fi

assets="opencode-$platform.tar.gz opencode-$platform-lite16m.tar.gz opencode-$platform-lite10m.tar.gz"
for p in $PLUGINS; do assets="$assets $p-plugin-$version-$platform.tgz"; done

echo "ococ $version ($platform) -> $bin_dir (opencode, ococ, ococ16, ococ10, sqrequest)"
echo "plugins -> $plugin_dir ($PLUGINS)"
if [ "$dry_run" = 1 ]; then
  for a in $assets install.sh "checksums-$version.txt"; do echo "  would fetch $base/$a"; done
  exit 0
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# install.sh itself is in checksums; fetch it too or -c fails on the missing file
for a in $assets install.sh "checksums-$version.txt"; do
  echo "fetch $a"
  fetch "$base/$a" "$tmp/$a"
done

# Verify every asset against the release checksums.
echo "verify checksums-$version.txt"
( cd "$tmp" && sha256sum -c "checksums-$version.txt" >/dev/null ) || {
  echo "install.sh: checksum verification FAILED, nothing installed" >&2; exit 1; }

mkdir -p "$bin_dir" "$plugin_dir"
install_tier() { # archive dest-name
  local stage="$tmp/stage-$2"
  mkdir -p "$stage"
  tar -xzf "$tmp/$1" -C "$stage"
  install -m 755 "$stage/opencode" "$bin_dir/$2"
  if [ -f "$stage/sqrequest" ]; then
    install -m 755 "$stage/sqrequest" "$bin_dir/sqrequest"
  fi
  if [ "$2" = opencode ] && [ -d "$stage/web" ]; then
    rm -rf "$bin_dir/web"
    cp -R "$stage/web" "$bin_dir/web"
  fi
}
install_tier "opencode-$platform.tar.gz" opencode
install_tier "opencode-$platform-lite16m.tar.gz" ococ16
install_tier "opencode-$platform-lite10m.tar.gz" ococ10
ln -sfn opencode "$bin_dir/ococ"

for p in $PLUGINS; do
  stage="$tmp/plugin-$p"
  mkdir -p "$stage"
  tar -xzf "$tmp/$p-plugin-$version-$platform.tgz" -C "$stage"
  rm -rf "$plugin_dir/$p"
  cp -R "$stage/$p" "$plugin_dir/$p"
  echo "plugin $p installed"
done

echo "done: $("$bin_dir/opencode" --version 2>/dev/null || echo opencode) at $bin_dir/opencode (ococ, ococ16, ococ10 alongside)"
case ":$PATH:" in
  *":$bin_dir:"*) ;;
  *) echo "note: $bin_dir is not on your PATH; add it to your shell profile" ;;
esac
