# 0.1.219 (linux-x64 small package)

install.sh replaced with the short version the user verified on a
real machine on 2026-12-30 (success, plugins installed), after the
longer 0.1.217/0.1.218 script hit, in order: GitHub API 403
(rate limit), checksums listing install.sh itself so verification
always failed, mktemp failing when TMPDIR points at a missing
directory, wrong asset names (404), and plugin downloads silently
swallowed by `|| true`.

The verified script:
- Resolves the latest tag from the releases/latest redirect, no
  GitHub API (no 403 rate limit), sends a User-Agent, retries.
- No checksum step (user: drop verification, download the prebuilt
  assets and install directly; no source, no compilation).
- mktemp falls back to /tmp, then ~/.cache.
- Real asset names: opencode-<plat>.tar.gz, lite16m/lite10m,
  <plugin>-plugin-<ver>-<plat>.tgz for the seven plugins; plugin
  download failure is loud, each plugin prints where it landed.
- Installs opencode + ococ symlink, ococ16, ococ10, sqrequest
  into ${PREFIX:-~/.local/bin}; plugins into
  ${XDG_CONFIG_HOME:-~/.config}/opencode/plugins.

Contents otherwise identical to 0.1.218. Lite content stays the
0.1.214 sync with only the version bump, as in 215-218. Lite
branches bumped to 0.1.219 first.

Run:
  curl -fsSL https://raw.githubusercontent.com/layola13/ococ/main/install.sh | bash
or download install.sh from this release and `bash install.sh`.
