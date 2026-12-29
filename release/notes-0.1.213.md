# ococ 0.1.213 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter / cxu-web plugin packages (ten
payload assets; cxu-web joins the asset set this release),
plus `checksums-0.1.213.txt`.
Local artifacts are not uploaded.

## Changes since 0.1.212 (28 commits)

- Image preview layering: pure-OCaml PNG/BMP decode (no
  ffmpeg needed), Kitty / iTerm2 / Sixel / half-block
  terminal tiers, web-container detection (Google Cloud
  Shell / Codespaces / Gitpod) opening a token-gated serve
  gallery through the container proxy URL; `media:<hash>`
  tool images readable, decode failures retryable.
- New `/cxu-web` plugin: cxu web front-end moved in as a
  React 19.2 front-end mirroring the cxu workbench 1:1
  (top bar, history sidebar, chat/composer, right
  workspace panel, split panes, cxu theme palettes),
  precompiled single file, runtime zero Bun/Node; backend
  is ococ `serve` APIs only, true-gap read-only endpoints
  under `/cxu-web/api/*` (relay view with keys stripped,
  git status/diff, settings). Features whose backend is
  not implemented have no front-end entry (no fake
  buttons). `/cxu-web on|off|status|url`; off = 404 zero
  presence; web containers get the proxy URL.
- cxu-web terminal: real PTY page, multi-tab sessions,
  alt-screen + wide chars, DSR/DA/DECRQM/DECRQSS/
  XTGETTCAP/XTWINOPS replies from true tracked state,
  main-buffer resize reflow, same-session reconnect with
  cursor replay, image paste / file drag-drop upload with
  TTL+cap auto-cleanup, origin mode (DECOM), left/right
  margins (DECLRMM) incl. XTRESTORE margin restore, tab
  stops, OSC 52 clipboard write (query never answered),
  mouse tracking/encodings (?1000/1002/1003/1005/1006/
  1007/1015/1016), kitty keyboard protocol, underline
  style/color, synchronized output (?2026 BSU/ESU).
- CXU front/back connectivity scan: 55 live rounds plus
  static reconciliation, 18 breakpoints fixed (permission
  reply enum, form/question chain, SSE auth/reconnect,
  agent id, @mention fields, relay/git parsing, and
  more). Second scan batch: 46 more live rounds plus
  3-way static reconciliation; its P0 and two security
  P1s are fixed in this release:
  - @mention send always failed (relative `file:` URI
    resolved against filesystem root, 400); the front-end
    now builds absolute `file://` URIs from fs/find
    `location.directory` with the original serverFileURL
    encoding (subdir/space/Chinese/`#?%` names verified
    live), and send failure restores mention chips.
  - Relay view leaked OAuth credentials in plaintext
    (accessToken/refreshToken/client_secret/keyValue not
    in the strip blacklist); credential fields are now
    stripped recursively by normalized name/pattern,
    hasKey kept.
  - Settings self-lock: a non-bool `enabled` persisted
    and 404ed the whole web surface with no recovery;
    writes are type-validated (invalid = 400, never on
    disk) and a corrupt on-disk value enters a recovery
    state (status/settings reachable behind auth, legal
    POST repairs; genuine off stays 404 zero presence).
- Release asset gate is now version-aware for the plugin
  set (base five, openairouter from 0.1.209, cxu-web
  from 0.1.213); its self-test is green again (25/25).

## Verification

- cxu-web web-src tests 1064 passed; serve real-PTY
  checks per section (shell byte-identical to bundle,
  no-token 401, basic-auth status, PTY create/DELETE).
- Local real-TUI hi (iceman-free) gate: true inference
  in both a new HOME (3.8s) and an old HOME with prior
  config/catalog cache (3.0s), clean exit, no crash.
  Local stabcheck 6/6 PASS.
- Actions: asset gate 10/10 + checksums, tier
  --version/--help, stabcheck on the Actions-built full
  binary.
- Botkeep serve check (51.75.119.18:33115, serve only):
  HTTP 000 / timeout, not connected.

## Not verified / known gaps

- Browser real-device verification of cxu-web has not
  been done (no headless browser locally): first user
  retest covers opening the page, terminal PTY, mouse,
  keyboard, clipboard. MUI is not introduced (same
  layout/size/copy, not pixel-level), UI languages are
  zh-CN/English only (cxu has 10), virtual scroll /
  floor nav not done.
- 0.1.212 items still awaiting user retest: swarm board /
  bee / home 4-line preview, Claude Code model-warning
  and classifier-billing fixes.
- Image preview: JPEG/GIF/WebP terminal decode still
  needs ffmpeg (web layer decodes in browser); dialog
  auto-open of the gallery URL not wired.
- Second connectivity scan residuals not fixed here:
  terminal UTF-8 frame splitting can disconnect the
  browser (static evidence, real-device unreproduced),
  pagination done/reconnect drops earlier pages, delta
  step adhesion, compaction events unhandled, pending
  permission/form not refetched on open/switch,
  multiselect/non-string form answers, loadHistory
  race, plus P2 items (hasOlder false positive, named
  SSE dead code, bogus-model 204, gallery token not
  wired).
- cxu parity audit P0/P1 items remain open; cxu is not
  claimed complete. Other platforms remain on 0.1.194 in
  Releases; darwin-arm64 full asset still missing there.
