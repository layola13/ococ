# ococ 0.1.206 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule plugin packages, plus `checksums-0.1.206.txt`.
Local artifacts are not uploaded.

## Changes since 0.1.205

- cxu cross-protocol canonical translation for external
  clients, matching original cxu: inbound Anthropic /
  Responses / Chat, outbound Anthropic / Responses / Chat /
  Gemini. Claude Code (Anthropic inbound) on an
  openai-response group now translates instead of 400
  (non-Claude model names; Claude-named models stay native
  Anthropic). Streaming, tool calls, thinking, usage and
  error passthrough covered; chat-wire clients (agy/muse)
  on a responses group translate to Responses upstream.
- cxu-relay: all 14 external CLIs launch login-free via the
  cxu gateway (launcher + shell alias written by
  `/cxu-relay-<cli> on`, byte-restore on off). agy uses
  gateway auth (no Google login / eligibility page), muse
  uses provider args + gateway catalog (no browser login).
  mini is partial (original internal bridge unverified).
- Windows/macOS plugin packages + panel gates in Actions
  (both green); provider protocol/env parity fixes
  (google env order, OpenResponses packages, moonshot
  sanitizer, openrouter options); plugin VERSION/manifest.

## Verification

- test_cxugateway and test_cxu_relay_export pass (mock
  127.0.0.1 upstream, cross-protocol matrix + 14 launchers).
- Local real-TUI hi (iceman-free, fresh HOME): free-limit
  notice settled in 776ms, no crash -- NOT true inference.
  Old-cache HOME second start: no crash.
- Actions: asset gate 8/8 + checksums, tier --version/--help,
  stabcheck on the Actions-built full binary.
- Botkeep serve check: HTTP 000, not connected (frp not
  checked, per user decision).

## Not verified / known gaps

- Real external CLI binaries (agy/muse/cline/kiro/auggie
  etc.) and Windows/mac real devices not verified; please
  retest agy eligibility and muse login with this package.
- Other platforms remain on 0.1.194 in Releases;
  darwin-arm64 full asset still missing there.
- gemini thoughtSignature registry not implemented.
