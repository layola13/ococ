# ococ 0.1.217 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter / cxu-web plugin packages and
install.sh (eleven payload assets), plus `checksums-0.1.217.txt`.
Local artifacts are not uploaded. lite16/lite10 carry the
0.1.214 synced trees with the version bumped to 0.1.217
(lite content sync of the 0.1.215-0.1.217 sections is not in
this package; plugins are full-build only as before).

## Changes since 0.1.216

- install.sh (repo root + release asset): fetches the
  latest release, verifies checksums, installs globally
  (/usr/local/bin when writable, else ~/.local/bin) as
  opencode + ococ (full), ococ16 (lite16), ococ10 (lite10),
  sqrequest alongside, and all seven plugins into
  ~/.config/opencode/plugins/. Mock-verified locally
  (fake assets + local server, checksum gate, symlinks);
  not yet run against the real release on a clean machine.

- Focus-out no longer stops the turn (user: background
  10 minutes, nothing done). Drive poller blocked unbounded
  holding the state lock after swallowing the mode-1004
  focus CSI; introduced in 0.1.187 with focus reporting,
  direct and cxu gateway paths alike. Bounded 10ms poller
  read; pty focus-out 12s newest token 30/30 on refocus.
- cxu-web假 on fixed: status said on while serve was not
  listening. HTTP probe, on-failure rolls state back to off
  with no dead URL, status/url self-heal restart serve.
- Plugins panel dedup: config + discovered copies of the
  same plugin merged to one row with path shown (original
  mergePluginTargets caliber); failed local plugins show
  error text and cleanup hint on space, never auto-deleted.
- cxu-web terminal: ERM erase mode (ANSI mode 6) and mouse
  encoding mutual exclusion (last-set-wins, xterm caliber),
  plus remaining ECMA-48 SGR attributes (alternate fonts,
  fraktur, proportional spacing, framed/encircled, ideogram
  marks, super/subscript; DECRQSS reports them).
- cxu-web live delta step segmentation: text/tool/text no
  longer glues into one block; segments render in true
  interleave order, ended full text reconciles deltas lost
  to a disconnect without duplication.
- File preview: reference-style markdown links and table
  cell paths are clickable like inline links.
- Session persistence: empty home draft is no longer
  persisted on exit or continued into (--continue landed on
  an empty session, rows accumulated per startup; original
  creates only on prompt submit). Explicit API-created
  empty sessions unaffected.
- cxu-relay cline: isolated dataDir under cxu-export;
  the real ~/.cline is never written, off removes generated
  files keeping runtime data, legacy binding migrated with
  byte restore first.
- cxu gateway route shape parity: exact segment counts,
  double-version fold, original 404 texts (no 405 on
  original routes; ococ extra routes keep 405 + Allow).

## Residuals / not verified

- WSL/Console/browser real-device unverified for this
  package: focus-out background progress, cxu-web假 on
  self-heal, plugins dedup, terminal SGR/ERM/mouse, delta
  segmentation, file-link clicks, cline dataDir with a real
  cline binary, gateway 404-vs-405 with real CLIs.
- Legacy empty session rows still list in /sessions; mini
  resolve_target unchanged; assistant placeholder row
  difference noted in docs/SESSION-PERSISTENCE.md.
- Machine sleep / WSL suspend still kills the TCP stream;
  resend continues from intact history.
- Expanded thinking markdown re-render of the live chunk
  is still O(accumulated text) per frame; long-transcript
  frame cost still scales with history on cache hits.
- mac/win host CPU/memory metrics return null (shown as
  —); other platforms remain on 0.1.194, Win/mac panels
  unverified.
- openairouter free channel: real upstream still returns
  429 FreeUsageLimitError on retest (quota, not yet true
  inference).
- lite16/lite10 content is the 0.1.214 sync (see top);
  the 0.1.215-0.1.217 fixes are full-build only here.
