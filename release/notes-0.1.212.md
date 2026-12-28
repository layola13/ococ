# ococ 0.1.212 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter plugin packages (nine payload
assets), plus `checksums-0.1.212.txt`.
Local artifacts are not uploaded.

## Changes since 0.1.211

- swarm board panel, modeled on the agy board the user
  verified working: Roster / Posts / Message three panes
  with follow / filter / zoom (zoom expands role / model /
  conversation id per member), tab / space / enter / esc
  keys, killed list. Self-drawn pixel bee in the panel
  header; info-bar swarm indicator is now a bee with
  spinner + active count, registered in `/icon-mean`.
- Home 4-line swarm preview under the composer:
  coordinator latest post + posts count, three worker
  action/elapsed lines, `↓ N more` fold; no rows when no
  swarm is running; click opens the board.
- cxu relay Claude Code fixes (user device: Claude Code
  via cxu-relay on a non-Claude model works): launcher
  writes `CLAUDE_CODE_MAX_CONTEXT_TOKENS` from the group
  contextWindow so the model "isn't recognized / context
  assumed" warning goes away (real model name kept; a
  claude-* alias would force native anthropic routing).
  Auto-mode classifier billing: gateway forwards
  `anthropic-beta` + `safeguards` to Anthropic upstreams
  unchanged and preserves `safeguard_results` in replies.
  Note: for non-Claude models Anthropic states server
  checks are unsupported, so that notice may remain on
  such groups; it is not claimed eliminated there.
- cxu cross-protocol fidelity, three sections:
  tool_search server-tool definition (regex/bm25 dated +
  undated alias) survives cross-protocol emit with native
  restore; container_upload content block and top-level
  container parameter (ContainerParams / skills) carried
  verbatim with annotation re-entry; prompt_cache_key
  forwarded on OpenAI Chat/Responses wires, never invented
  for anthropic/gemini upstreams.

## Verification

- test_cxugateway, test_cxu20b, test_cxu100a,
  test_cxu_relay_export, test_swarm_hooks and the swarm
  board mock check pass (127.0.0.1 mock). tmux pty real
  run: home 4-line preview, board three panes on real
  state data, zoom/follow/filter/esc back to conversation.
- Local real-TUI hi (iceman-free) gate: see release report;
  true inference vs free-limit is stated there, not
  claimed here.
- Actions: asset gate 9/9 + checksums, tier
  --version/--help, stabcheck on the Actions-built full
  binary.
- User real-device verified before this package: agy
  ordinary chat and /swarm work after 0.1.211; Claude Code
  via cxu-relay answers on subq-savant-1.4.

## Not verified / known gaps

- Preview-row click and narrow-terminal bee degradation
  not real-device verified. Real upstream for the cxu
  fidelity sections, real occx integration through
  openairouter, and Windows/mac real devices not verified.
- cxu parity audit P0/P1 items remain open; cxu is not
  claimed complete. Other platforms remain on 0.1.194 in
  Releases; darwin-arm64 full asset still missing there.
