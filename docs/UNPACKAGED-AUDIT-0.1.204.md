# Unpackaged audit: 0.1.204 (ec756636) .. main 24e7db14

Audited 2026-12-27. Remote head read fresh
(`git ls-remote https://github.com/layola13/ococ.git main`
= 24e7db14; tag v2.6.6-0.1.204 = ec756636). Seven commits are
on main but in no package. Reproduce with:

```sh
sh release/audit_unpackaged.sh ec756636 24e7db14
```

## The seven

| commit | class | files | what it is | packaging risk |
|---|---|---|---|---|
| 2acba2b2 | user-visible | 20 (+8383/-951) | swarm panel streaming fix, right-sidebar plugin sections, swarm gates/i18n, /plugins toggle fix | Largest by far. User-visible TUI + swarm behavior; needs the hi gate and a pty real-flow pass before packaging. Windows/mac panels unverified. Its bench checks (swarm_land_queue / swarm_p1 / swarm_queue) are not wired into CI, so they only run by hand. swarm locales en/zh both 57 keys, symmetric, and package.sh ships them. |
| 7e2e15e3 | user-visible | 4 | par744 plugin resolution: Bun legacy fields main > index > module, browser ignored | Small, carries test/test_par744.ml. Low risk. |
| 40f372ae | release-tooling | 4 | platform sync audit + asset completeness gate (check_release_assets.sh) | Tooling only; self-test in CI. Would have caught the 0.1.194 missing darwin-arm64 full asset; does not itself supply that asset. |
| ced9bdbf | release-tooling | 3 | gate accepts real opencode-fast asset names, historical checksums audit | Tooling only. |
| 7e0bf351 | release-tooling | 4 | make_checksums generator, gate verifies hashes | Tooling only. Note: 0.1.194/0.1.204 shipped with no checksums manifest, so the gate needs --allow-no-checksums for those. |
| ce82b7a2 | release-tooling | 5 | harvest_assets normalizes CI artifact names | Tooling only; not yet exercised on a real five-platform harvest. |
| 24e7db14 | release-tooling | 4 | install.sh verifies checksums-<version>.txt | Only user-facing piece of the five: install now verifies when a manifest exists, falls back to checksums.txt, and installs with a skip warning when none exists (historical releases). |

## Verified this audit

- release/test_check_release_assets.sh: 18 passed
- release/test_harvest_assets.sh: 17 passed
- release/test_install_checksum.sh: 7 passed
- release/test_audit_unpackaged.sh: 10 passed (new, wired into CI)
- swarm locales en/zh: valid JSON, 57/57 keys, no asymmetry

Not verified: par744/swarm OCaml tests rerun (full runtest is
CI's job), swarm pty flow, Windows/mac panels, a real
five-platform harvest through the new gate chain.

## Flags before the next package

1. VERSION-NOT-BUMPED: lib/cli.ml still says 0.1.204. Bump
   before building, or assets and --help disagree.
2. CI-UNWIRED bench checks from 2acba2b2 (3 files). Either wire
   them into CI or record that they are manual-only; today a
   regression there is silent.
3. darwin-arm64 full asset for 0.1.194 is still missing; the new
   gate detects this class, it does not backfill it.
4. Next package is a small Linux x64 version unless the user
   calls a five-platform release; 2acba2b2 is the only commit
   that changes what users see, so it decides the hi-gate and
   retest scope.
