# ococ 0.1.210 (linux-x64)

Small-version Linux x64 release, built and uploaded by GitHub
Actions (workflow `linux-x64-release`, ubuntu-22.04): full,
lite16, lite10, cxu / cxu-savmtool / swarm / savm-safe /
priten-rule / openairouter plugin packages (nine payload
assets), plus `checksums-0.1.210.txt`.
Local artifacts are not uploaded.

## Changes since 0.1.209

- cxu-relay dead-group fix (follow-current): a bare
  `/cxu-relay-<cli> on` no longer pins the group that was
  active at export time, so switching relay group/model in
  `/model` afterwards no longer leaves external CLIs
  (agy etc.) talking to a dead group. Bare `on` exports an
  `@current` route resolved per request from the latest
  `/model` selection (recent selection preferred); an
  explicit group argument still pins that group.
  `/cxu-relay-<cli> status` shows following vs pinned.
- Footer/info-bar hierarchy: status indicators are uniform
  two-cell dimmed tokens, separated from the main prompt
  group by a muted divider; the memory label is muted;
  narrow (80-column) terminals show icons only; the
  workspace-access symbol changed from folder to home.
- `/icon-mean`: new panel explaining every info-bar icon,
  aggregated from a core indicator registry plus plugin
  metadata. Plugin SDK gains an indicator-meta provider
  interface; cxu / cxu-savmtool / swarm / savm-safe /
  priten-rule migrated, plugins that declare nothing are
  marked undeclared instead of being guessed.

## Verification

- test_cxu_relay_export + test_cxugateway pass (mock
  127.0.0.1; follow-current routing, recent preference,
  status following/pinned). test_icon_mean +
  test_savmtool_indicator pass; pty tmux isolated-HOME
  check of the /icon-mean panel and Esc with cxu
  installed. test_tui_slash has a pre-existing failure.
- Local real-TUI hi (iceman-free) gate: see release report;
  true inference vs free-limit is stated there, not
  claimed here.
- Actions: asset gate 9/9 + checksums, tier
  --version/--help, stabcheck on the Actions-built full
  binary.
- Botkeep serve check: see release report (frp not
  checked, per user decision).

## Please retest (real device)

- Install 0.1.210, rerun `/cxu-relay-agy on` with no group
  argument, open a NEW shell, run `agy` and confirm hi;
  then switch relay group/model in `/model` and confirm
  agy follows the new group without rerunning `on`
  (dead-group fix). Check `/cxu-relay-agy status` shows
  following, and `/swarm` with a real task.
- Then `/cxu-relay-agy off` and confirm original startup
  is restored in the same shell.
- Check the info-bar hierarchy and `/icon-mean` panel.
  Real agy behavior is NOT claimed solved until this
  passes on the user's device.

## Not verified / known gaps

- Real agy /swarm and follow-current on the user's
  device, real occx integration, real free-model upstream
  through openairouter, and Windows/mac real devices not
  verified.
- cxu parity audit P0/P1 items remain open; cxu is not
  claimed complete. Other platforms remain on 0.1.194 in
  Releases; darwin-arm64 full asset still missing there.
