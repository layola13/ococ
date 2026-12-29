# ococ 0.1.214 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter / cxu-web plugin packages (ten
payload assets), plus `checksums-0.1.214.txt`.
Local artifacts are not uploaded. lite16/lite10 trees are
synced with the 0.1.213 security fixes and all of 0.1.214
(user-approved lite sync).

## Changes since 0.1.213

- cxu save mode (`/cxu-save`, per session, default off):
  compaction summaries run on a cheap model you pick,
  including a hand-typed custom model name; a probe call
  gates enabling, and a wrong model name is refused with
  the upstream error shown verbatim. A test button probes
  the chosen model from the panel. New-session status is
  off/zero; the chat model itself never changes.
- cxu save conversation call limit (default off, default
  80, adjustable): calls are counted per model per session
  (the provider cap is per model, measured 100; switching
  model continues). At limit-2, at a turn boundary, the
  cheap save model (or the current model when no save
  model is set) compacts in place and the same UI session
  and conversation continue; no HANDOFF/AGENTS file.
  Optional switch 「到达上限新开 session id」 (default
  off): after compaction a fresh upstream session id is
  minted internally through a generic core hook
  (per-session upstream session id override: identity
  headers, affinity and prompt_cache_key rotate together,
  UI session unchanged; SDK set/clear/rotate). A failed
  summary shows verbatim, stays in session with history
  intact, does not rotate or reset, and the turn proceeds.
- priten-rule: the old counting / stop / AGENTS.md /
  HANDOFF.md feature is deleted whole (user order). The
  plugin shell and its safety assets are kept for the
  coming auto-follow-up feature; no counting, no handoff
  files are written.
- Transcript file-path preview: existing-file paths in
  answers paint as links (bare relative/absolute, markdown
  link/image targets, exact code spans; relative to the
  session directory, missing files stay plain). Plain
  click opens a scrollable preview panel (md/txt/code
  structured text, j/k scroll, o external open, Esc
  returns); images reuse the image dialog; video/binary
  show info. Keyboard: `/files [path]` recent-files list
  plus leader+z. Web containers (Cloud Shell / Codespaces
  / Gitpod) register only the clicked file behind a random
  token and open the proxy URL. Sensitive names
  (.env / *.key / id_rsa / *token* / *secret* ...) are
  refused visibly, locally and on the route.
- Esc interrupt in web-container terminals: Alt+Escape
  counts as an interrupt press while running (same-read
  ESC ESC decodes as one Alt+Escape), two coalesced
  presses and a 15s arm window in web containers (5s
  elsewhere), fixing the Google Cloud Shell report where
  esc twice still showed "esc again to interrupt".
  Non-running esc and dialog/permission/sidebar layers are
  untouched. Deviation annotated in code.
- openairouter free channel: free models are
  chat-completions shaped like the core free chain
  (instructions as system, core tool shape/headers,
  30-char session id) instead of Responses shape.
  Real upstream free inference through the router is NOT
  yet verified.
- cxu-web terminal UTF-8 split-frame fix: PTY output
  chunks are binary frames and each tab holds one
  streaming decoder across frames and reconnects, so a
  multi-byte character split across frames (or a reconnect
  resuming mid-character) reassembles instead of turning
  into replacement characters. Embedded web terminal
  stream-decodes the same way.
- Also carried from the relay terminal sections since
  0.1.213: SGR rendition attributes
  (inverse/strikethrough/overline/blink/conceal) and kitty
  keyboard flag 32 report serials. These two sections are
  in this package pending the user's keep/remove ruling.

## Residuals / not verified

- priten auto-follow-up is a later section; this release
  only deletes the old feature and keeps the shell.
- openairouter free-channel shape: mock-verified only,
  real upstream unverified.
- Browser real-device unverified (cxu-web terminal incl.
  UTF-8 rendering, file preview, mouse/clipboard/wheel).
- A single turn with many tool steps can overshoot past
  limit-2 before the next turn boundary (default 80 vs
  cap 100 leaves headroom). Real provider tally keying
  (header vs affinity vs cache key) unverified; all three
  rotate together. cxu gateway external-CLI sessions are
  not covered by the call limit.
- Win/mac panels and other real CLIs unverified; other
  platforms remain on 0.1.194.
