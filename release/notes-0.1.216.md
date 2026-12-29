# ococ 0.1.216 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter / cxu-web plugin packages (ten
payload assets), plus `checksums-0.1.216.txt`.
Local artifacts are not uploaded. lite16/lite10 carry the
0.1.214 synced trees with the version bumped to 0.1.216
(lite content sync of the 0.1.215/0.1.216 sections is not in
this package; plugins are full-build only as before).

## Changes since 0.1.215

- Paste freeze fixed: Ctrl+Shift+V bracketed paste of
  20-40 lines froze the composer for minutes (per-char
  string append O(n^2), a full frame every 128 chars,
  per-key recursion). Paste now drains in bulk into an
  O(n) buffer with no frame until Paste End; measured
  80-100KB paste 6.9-10.2s -> 0.09-0.14s, 500 lines
  0.06s. CRLF paste no longer doubles line count
  (Windows clipboard).
- cxu group panel: Context window row (original cxu
  group `contextWindow` was stored/synced but unreachable
  from the TUI). Empty/0 = model default, >=1024 syncs
  to `limit.context`, driving /model and the compaction
  ceiling.
- Long-thinking stream keepalive: cxu gateway upstream
  idle bound 180s -> 900s (opencode
  DEFAULT_CHUNK_TIMEOUT_MS caliber; xhigh silent thinking
  was cut at 3 minutes and retries burned 47m), downstream
  SSE emits `: ping` every 20s during silence (cxu
  FORWARD_SSE_KEEPALIVE_MS caliber), timeout error in
  plain words with history intact and a chunkTimeout hint.
- cxu-web terminal: DECCRA rectangular copy, SPA/EPA
  guarded area (ECMA-48 second protection bit honoured by
  ordinary erase, distinct from DECSCA), DECSACE attribute
  change extent (stream default per VT510, exact rectangle
  at Ps 2; DECRQSS *x reports the setting). web-src tests
  1436 passed, bundle rebuilt twice byte-identical.

## Residuals / not verified

- WSL/Console real-device unverified for this package:
  paste fix, keepalive on real long thinking, Context
  window row, cxu-web terminal sections (mouse/clipboard/
  wheel/keyboard), plus the 0.1.215 freeze/slash/save-panel
  items await user retest.
- Machine sleep / WSL suspend still kills the TCP stream;
  resend continues from intact history.
- Expanded thinking markdown re-render of the live chunk
  is still O(accumulated text) per frame; long-transcript
  frame cost still scales with history on cache hits.
- ERM (ANSI mode 6) unimplemented, as in xterm; guarded
  cells always take the ERM-reset caliber.
- mac/win host CPU/memory metrics return null (shown as
  —); other platforms remain on 0.1.194, Win/mac panels
  unverified.
- openairouter free channel: real upstream still returns
  429 FreeUsageLimitError on retest (quota, not yet true
  inference).
- lite16/lite10 content is the 0.1.214 sync (see top);
  the paste fix is full-build only in this package.
