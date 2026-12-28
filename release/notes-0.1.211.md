# ococ 0.1.211 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter plugin packages (nine payload
assets), plus `checksums-0.1.211.txt`.
Local artifacts are not uploaded.

NOTE: 0.1.210 does NOT contain the agy fix below. Do not use
0.1.210 to retest agy /swarm or off; use 0.1.211.

## Changes since 0.1.210

- cxu agy swarm/off/restart fix: model catalog maxTokens
  restored to context-total semantics, with maxInputTokens
  (camelCase) emitted alongside, so agy no longer rejects
  the catalog / swarm models.
- Launcher relay-current-env: the external-CLI launcher
  resolves the relay environment dynamically at launch time
  and follows the currently active group, instead of the
  group captured when `on` was run.
- `/cxu-relay-<cli> off` full residue cleanup: all shell
  profiles, backups, state files and the old gateway
  process are cleaned, restoring original startup.
- New `/cxu-relay-restart` command to restart the relay
  gateway cleanly; `/icon-mean` gains entries for the new
  relay indicators.

## Verification

- test_cxu_relay_export, test_cxugateway,
  test_cxu_menu_limit and test_icon_mean pass (mock
  127.0.0.1). Isolated-HOME real-flow check of restart/off
  (residue cleanup, original startup restored) passes.
- Local real-TUI hi (iceman-free) gate: see release report;
  true inference vs free-limit is stated there, not
  claimed here.
- Actions: asset gate 9/9 + checksums, tier
  --version/--help, stabcheck on the Actions-built full
  binary.
- Real agy 1.5.30 on the user's device is NOT verified;
  the agy fix is not claimed solved until retest passes.

## Please retest (real device)

- Install 0.1.211 (not 0.1.210), open a NEW shell, rerun
  `/cxu-relay-agy on`, run `agy` and confirm hi, then run
  `/swarm` with a real task.
- Then `/cxu-relay-agy off` and confirm original startup
  is restored in the same shell, with no residue.
- If the gateway looks stale, run `/cxu-relay-restart`.

## Not verified / known gaps

- Real agy 1.5.30 /swarm and off on the user's device,
  real occx integration, real free-model upstream through
  openairouter, and Windows/mac real devices not verified.
- cxu parity audit P0/P1 items remain open; cxu is not
  claimed complete. Other platforms remain on 0.1.194 in
  Releases; darwin-arm64 full asset still missing there.
