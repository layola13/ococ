# ococ 0.1.209 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter plugin packages (nine payload
assets), plus `checksums-0.1.209.txt`.
Local artifacts are not uploaded.

## Changes since 0.1.208

- agy normal chat confirmed on the user's real device
  (Antigravity CLI 1.5.30, Enterprise Gateway,
  subq-savant-1.4): hi / who are you / model questions all
  returned real replies; the `maxMessageTokens must be
  positive, got 0` error is gone there. The user's agy
  `/swarm` then failed with `context summarization: no
  messages fit within the context token budget`, fixed here.
- agy /swarm budget root cause (verified against the agy
  1.6.4 binary strings: summarization budget subtracts
  max output tokens): our catalog set `maxTokens` to the
  full context (272000), but OpenAI/pi catalog semantics
  make maxTokens the output cap, so agy computed
  context - maxTokens = 0. Normal chat only checks
  maxMessageTokens positive, so hi worked and /swarm broke.
  Fix: `maxTokens` is now the output cap,
  `max_input_tokens` = context - output, budget floor 64k
  with output capped at context/2 (small contextWindow
  groups no longer break); muse catalog same semantics.
- agy internal model mapping: swarm/summary request agy
  internal model names that were absent from the catalog
  and forwarded unmapped upstream. Fourteen internal
  aliases now appear in the external catalog, Code Assist
  fetchAvailableModels, and AGY_LLM_GATEWAY_MODELS with
  `mapped_to` the active relay model; unknown external
  model names map to the active relay model at inference
  (internal opencode routing keeps exact semantics).
  AGY_LLM_GATEWAY_TIER_PRO/FLASH/FLASH_LITE are set from
  the relay group (capability pick, active-model fallback,
  no hardcoded model names) plus EXTRA_MODELS remainder;
  off cleanup covers all tier variables. Original cxu has
  no tier mapping either (binary-verified).
- openairouter: new independent plugin package. occx
  (codex replica) sends its original Responses request;
  the router strips occx instructions/tools, injects the
  opencode system prompt and tools with 1:1 semantic tool
  mapping (99 opencode tools, 57 occx tools, 159-row
  mapping table), upstreams to cxu relay groups and
  opencode free models via sqrequest. Relay discovery:
  GET /v1/relays (all relays/groups/models, no keys),
  GET /v1/models with positive metadata, /v1/health;
  occx-side plugin spec in
  plugins/openairouter/docs/OCCX-PLUGIN-SPEC.md.
  Thinking mode: reasoning effort/summary passthrough,
  streaming reasoning deltas, include
  reasoning.encrypted_content passthrough, signed
  reasoning history replayed verbatim, unsigned drops
  surfaced via x-openairouter-dropped-reasoning header.

## Verification

- test_cxugateway + test_cxu_relay_export pass (mock
  127.0.0.1; agy alias catalog, Code Assist aliases,
  internal-name inference mapping, tier selection, off
  byte-restore). test_openairouter.py 883 checks,
  0 failures (mock).
- Local real-TUI hi (iceman-free) gate: fresh HOME and
  old-cache HOME both returned the free-limit reply
  (754ms / 684ms), no crash -- NOT true inference.
- Actions: asset gate 9/9 + checksums, tier
  --version/--help, stabcheck on the Actions-built full
  binary.
- Botkeep serve check: HTTP 000, not connected (frp not
  checked, per user decision).

## Please retest (real device)

- Install 0.1.209, rerun `/cxu-relay-agy on` (tier/alias
  env only takes effect on rerun), open a NEW shell, run
  `agy`, confirm hi still works, then `/swarm` with a
  real task. Real agy /swarm is NOT claimed solved until
  this passes on the user's 1.5.30.
- Then `/cxu-relay-agy off` and confirm original startup
  is restored in the same shell.

## Not verified / known gaps

- Real agy /swarm, real occx integration, real free-model
  upstream through openairouter, and Windows/mac real
  devices not verified; openairouter residuals (browser
  real rendering, classify, generate_video, execute
  codemode, automation scheduler) are shape-complete with
  structured unsupported, listed in its docs.
- cxu parity audit P0/P1 items remain open; cxu is not
  claimed complete. Other platforms remain on 0.1.194 in
  Releases; darwin-arm64 full asset still missing there.
