# 0.1.218 (linux-x64 small package)

install.sh fix only, after the user hit it on WSL on 2026-12-30:
`bash ./install.sh` -> `curl: (22) The requested URL returned error: 403`.

Root cause: the script resolved the latest tag through the
unauthenticated GitHub REST API (`api.github.com/.../releases/latest`).
That is rate-limited per egress IP (60/hr); on shared NAT the quota is
gone and the API returns 403 "API rate limit exceeded". Reproduced
locally against the same API.

Fix:
- Latest tag now resolves from the `github.com/.../releases/latest`
  302 redirect (`.../releases/tag/<tag>`), no API quota involved.
  The API (with User-Agent + Accept header) is only a fallback.
- All downloads send a User-Agent and retry 3 times; failures say
  what failed and that 403 usually means rate limit, with the
  `--version X.Y.Z` pin as the workaround.
- Second bug found by the real-install verification: checksums list
  `install.sh` itself but the script never downloaded it, so
  `sha256sum -c` failed on the missing file. It now fetches it too.

Verified with a real run against the published 0.1.217 release into a
temporary prefix (not the system): full + lite16 + lite10 + seven
plugins downloaded, checksums verified, `opencode`/`ococ`/`ococ16`/
`ococ10`/`sqrequest` installed, plugins in place, `--version` and
lite `--help` (0.1.217) OK.

Contents otherwise identical to 0.1.217. Lite content stays the
0.1.214 sync with only the version bump, as in 215-217.

Re-run after this release:
  curl -fsSL https://raw.githubusercontent.com/layola13/ococ/main/install.sh | bash
or download install.sh from this release and `bash install.sh`.

Trigger: notes-path push (API tags do not fire workflows).
Lite branches bumped to 0.1.218 first (first run failed lite --help version gate).
Checksum step removed from install.sh per user (download prebuilt assets and install directly).
