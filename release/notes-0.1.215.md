# ococ 0.1.215 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter / cxu-web plugin packages (ten
payload assets), plus `checksums-0.1.215.txt`.
Local artifacts are not uploaded. lite16/lite10 carry the
0.1.214 synced trees with the version bumped to 0.1.215
(lite content sync of the 0.1.215 sections is not in this
package; plugins are full-build only as before).

## Changes since 0.1.214

- Slash commands mid-stream: commands that do not affect
  the conversation take effect immediately while the model
  is answering (/memory on|off|status, /fps, dialogs and
  panels and their picks, plugin panels /cxu-* /swarm,
  /btw, /goal, rename/pin/export, terminal, /reload).
  Turn-dependent actions (/compact, /exit, external
  editor, delete session, /cd, workspace moves, terminal
  suspend) queue in order with an explicit
  "queued — runs when this turn finishes" toast instead
  of silently waiting. Classification table in
  docs/SLASH-STREAMING.md; pty probe 16/16 immediate
  before turn settle.
- Freeze/FPS fixes (WSL + Console): plugin sidebar slot
  polling no longer runs synchronous RPC serially over
  every plugin host on the UI thread at frame cadence
  (throttled 125ms/1s, 50ms whole-poll budget serving
  cached texts, per-host timeout 0.05s); frames are
  written by a bounded-queue writer thread so a terminal
  that stops consuming (ConPTY selection/scroll pause)
  drops frames with backoff instead of freezing the UI
  and the FPS counter; the /fps label is quantized to
  4Hz so the overlay stops forcing full re-renders.
- Frame cadence unlocked 16ms -> 8ms (~125fps cap, was
  62.5); unchanged states still skip drawing, idle does
  not spin.
- xhigh reasoning delta O(1): turn text accumulates in a
  Buffer (was list append, quadratic over a step), cached
  text per delta batch, reasoning_content identity cache
  without per-byte allocation.
- Spinner YOYO smoothness: animation frame derived from
  the wall clock like the original shared animation
  clock (footer knight-rider and waterfall running rows
  share one frame source, braille rows at the original
  80ms), ticker sleeps to the next beat boundary,
  sidebar usage scan throttled 60fps -> 4Hz. Measured
  frame interval p95 42ms streaming/tool/silent,
  51ms tool-output flood (40ms beat).
- cxu-save / priten model picker is list-first: catalog
  enabled models + cxu relay groups + opencode.json,
  provider grouping, search filter, custom
  provider/model row first; probe-gated enabling
  unchanged. Save panel shows explicit state rows from
  the host (save on/off + compaction model, call limit
  on/off + count/value, rotate on/off) and the
  Turn off / Test rows are always visible (a disabled
  row could be hidden, leaving save mode with no visible
  off switch). Panel copy goes through cxu-lang i18n
  (cxu.save.* keys in all 10 locale packs; priten panel
  zh/en).
- priten auto-follow-up: every N completed assistant
  rounds (default 5, adjustable) a custom model you pick
  (same list-first picker + probe) generates one
  follow-up question from the context, auto-sent visibly
  labeled; default off, per session, not persisted,
  cleared when the conversation closes. Guards: manual
  input/interrupt pauses, failed or duplicate generation
  is not sent, consecutive auto cap, compaction/error
  rounds not counted.
- Host performance panel: read-only 1Hz sampling
  (Linux/WSL /proc + statvfs disk, no resident thread,
  off the first-frame path) behind
  GET /cxu-web/api/system/metrics in cxu SystemMetrics
  shape; cxu-web top-bar badge restored (CPU / GPU? /
  APP cpu+memory+FPS / RAM / Disk chips with hover
  panel); TUI sidebar Host section (CPU/RAM, APP+RSS+FPS,
  Disk, Load, foldable).
- cxu-web: pending permission/form resync on first open
  and session switch; message pagination hasOlder
  false-positive fix; upload cleanup also bounds file
  count (512) besides bytes/TTL; terminal DECSCA
  protection + DECSED/DECSEL selective erase,
  DECERA/DECSERA/DECFRA rectangular area ops,
  DECCARA/DECRARA rectangular attribute change/reverse.

## Residuals / not verified

- WSL/Console real-device unverified for this package:
  freeze fixes, writer thread, 125fps cadence, spinner
  smoothness, host panel, cxu-web terminal sections
  (mouse/clipboard/wheel/keyboard) await user retest.
- Expanded thinking markdown re-render of the live chunk
  is still O(accumulated text) per frame; the collapsed
  header path is O(1) cached. Long-transcript frame cost
  still scales with history on cache hits.
- mac/win host CPU/memory metrics return null (shown as
  —) until platform readers land; other platforms remain
  on 0.1.194, Win/mac panels unverified.
- priten panel non-zh/en locales fall back to English;
  some cxu panel long copy is still hardcoded English.
- openairouter free channel: real upstream still returns
  429 FreeUsageLimitError on retest (quota, not yet true
  inference); no evidence of a mapping fault so far.
- lite16/lite10 content is the 0.1.214 sync (see top).
