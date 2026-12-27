# ococ 0.1.205 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, and the cxu / cxu-savmtool / swarm /
savm-safe / priten-rule plugin packages, plus
`checksums-0.1.205.txt`.

## Changes since 0.1.204

- Swarm panel opens immediately during a streaming turn
  (was waiting for the turn to end; pty-measured first frame
  22ms during an 18s stream), Esc closes the panel only.
- Background/running animation: footer spinner and panel
  running-row spinner; worker detail uses the main waterfall
  rendering, with live child-session view.
- Right sidebar plugin area: Swarm / cxu-relay / cxu-lang
  sections, accordion fold, up/down reorder persisted in
  `sidebar.json`, click header opens the panel.
- `/plugins` toggle works repeatedly (TUI/Server sections
  flip independently).
- Swarm improvements: pool-full queue, worker name
  increment/reuse, land retired branch / ignoreUntracked /
  stash, land auto-retire cleanup + verify, UTF-8-safe
  commit truncation, interrupt/retry in same worktree,
  worktree kept until land, board `sinceSeq` dedup,
  `land all` batch precheck. Optional gates (requirement
  review / independent test / human acceptance) and the
  functional-test failure-feedback-fix-retest loop.
- Plugin i18n: global abstraction, swarm zh/en follows the
  cxu global language.
- Overnight self-check: 29 logic rounds, ~159 logic errors
  fixed, final round zero new.
- par744: plugin resolution honors Bun runtime legacy
  fields (main > index > module, browser ignored).
- Release tooling: asset completeness gate, harvest name
  normalization, checksums generator + hash verification,
  install.sh checksum verification, unpackaged audit, and
  this Actions linux-x64 release workflow.

## Verification

- Local real-TUI hi (iceman-free): fresh HOME true inference
  4.2s, old-cache HOME true inference 2.7s (not free-limit).
- Actions: asset completeness gate 8/8 with checksum
  verification, `--version`/`--help` on all three tiers,
  stabcheck against the Actions-built full binary.
- Botkeep serve check: HTTP 000, not connected (frp not
  checked, per user decision).

## Not verified / known gaps

- Windows/mac panels and real external CLI binaries not
  verified in this release.
- Other platforms remain on 0.1.194; darwin-arm64 full
  asset still missing there.
- cxu protocol-translation scope still awaiting user
  decision; not expanded.
