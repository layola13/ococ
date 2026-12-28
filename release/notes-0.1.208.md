# ococ 0.1.208 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule plugin packages, plus `checksums-0.1.208.txt`.
Local artifacts are not uploaded.

## Changes since 0.1.207

- cxu-relay agy MAX fix, second layer: the gateway-serve
  process now carries a binary stamp (size+mtime); after a
  plugin upgrade a stale gateway serving the old bare model
  catalog is detected and restarted on relay on/sync, so
  `maxMessageTokens must be positive, got 0` no longer comes
  from the previous version's process. Every agy model route
  publishes positive limits (`/v1/models`, `/v1/models/<id>`,
  Code Assist fetchAvailableModels/loadCodeAssist/onboardUser
  fixtures).
- cxu-relay off restores the original startup: profile entry
  is a shell function (not an alias); off removes the launcher
  and the already-open shell falls back to the original CLI
  with gateway env cleared -- no more "agy-launch: No such
  file or directory" residue. Off also always cleans up even
  when config restore fails; setall off clears every CLI.
- 14-CLI same-class recheck: stale-gateway heal on startup
  and via wrapper for all CLIs, conflict-env clearing
  (claude/codebuddy/kiro/auggie NO_PROXY etc.), login/help/
  version invocations skip model injection, codex env_key +
  full model_catalog_json with caps, caps propagation to
  pi/kilo, generic catalog positive metadata.
- cxu cross-protocol fidelity series: tool-result image/
  document/audio/video, refusal, annotations/citations
  (anthropic native + gemini citationMetadata), search_result,
  web_search/web_fetch/code_execution/tool_search/advisor/
  server_tool_use result blocks, and versioned tool
  definitions (memory/bash/text_editor/computer/computer
  toolset/advisor/web_search/web_fetch/code_execution/
  video_read + input_video_reference) survive cross-protocol
  emit with native restore; gemini thoughtSignature registry
  restores functionCall/thought signatures on later turns
  (bounded in-process MRU, no fabrication).
- Provider parity: env alias audit (modal/gitlab/sap-ai-core/
  poe + known_provider_ids sync), openrouter embedding/
  decision native settings.

## Verification

- test_cxugateway, test_cxu20b, test_cxu100a pass (mock
  127.0.0.1 upstream; real upstream/CLI binaries not verified).
- Local real-TUI hi (iceman-free): fresh HOME and old-cache
  HOME both returned a real model reply (true inference,
  no crash).
- Actions: asset gate 8/8 + checksums, tier --version/--help,
  stabcheck on the Actions-built full binary.
- Botkeep serve check: HTTP 000, not connected (frp not
  checked, per user decision).

## Please retest (real device)

- In a NEW shell run `/cxu-relay-agy on`, then `agy` and send
  hi: MAX error should be gone. Then `/cxu-relay-agy off` and
  confirm `agy` starts the original way in the same shell.
  MAX is NOT claimed solved until this passes on a real agy.
- Also retest muse login-free start and Claude Code subq
  cross-protocol if convenient.

## Not verified / known gaps

- Real external CLI binaries and Windows/mac real devices
  not verified; cxu parity audit P0/P1 items remain open,
  cxu is not claimed complete.
- thoughtSignature registry is in-process only; a gateway
  restart loses signatures for old history.
- Other platforms remain on 0.1.194 in Releases;
  darwin-arm64 full asset still missing there.
