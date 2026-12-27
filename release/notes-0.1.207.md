# ococ 0.1.207 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule plugin packages, plus `checksums-0.1.207.txt`.
Local artifacts are not uploaded.

## Changes since 0.1.206

- cxu model catalog metadata: positive token limits published
  for agy (`maxMessageTokens`/context 272000, output 16000;
  group/cap values take precedence) -- fixes agy
  "maxMessageTokens must be positive, got 0" after login-free
  gateway launch.
- Same-class catalog fixes for all 14 cxu-relay CLIs: meta
  `/muse-code/models` entries, pi contextWindow/maxTokens/
  reasoning/compat, kilo limit, command-code apiKey env shape,
  cline modes/updatedAt, claude skipDangerous, kiro effort
  schema, auggie registry/displayName/history version, and
  generic `/v1/models` max_input_tokens/capabilities/
  reasoningEfforts. Model names remain unrestricted.

## Verification

- test_cxugateway and test_cxu_relay_export pass (mock
  127.0.0.1 upstream).
- Local real-TUI hi (iceman-free): fresh HOME free-limit
  notice settled in 652ms, old-cache HOME 584ms, no crash --
  NOT true inference.
- Actions: asset gate 8/8 + checksums, tier --version/--help,
  stabcheck on the Actions-built full binary.
- Botkeep serve check: HTTP 000, not connected (frp not
  checked, per user decision).

## Not verified / known gaps

- Real external CLI binaries (agy/muse/cline/kiro/auggie
  etc.) and Windows/mac real devices not verified; please
  retest agy hi and muse with this package.
- cxu parity audit P0/P1 items remain open (see audit list);
  cxu is not claimed complete.
- Other platforms remain on 0.1.194 in Releases;
  darwin-arm64 full asset still missing there.
- gemini thoughtSignature registry not implemented.
