ococ 0.1.268 (linux-x64)

User order 2027-01-02: remove the repomap and
priten-rule plugins.

- Plugin packages repomap and priten-rule are deleted
  and no longer built, installed, or listed: linux /
  macos / windows workflows, install.sh, the release
  asset gate and harvest lists, /update known plugins,
  and the docs now carry the remaining six packages
  (cxu, cxu-savmtool, swarm, savm-safe, openairouter,
  cxu-web). Linux x64 release assets go from 13 to 11
  (full, lite16, lite10, six plugin packages,
  install.sh, checksums).
- The priten auto-follow-up host code is removed with
  it: the per-session registry, generation side call
  and turn completion hook in the core, the plugin
  SDK/wiring status RPC and dispatch field, the TUI
  slash names, ghost hints and blue P indicator
  mapping, and the cxu-web composer entry, slash
  catalog entry and icon meaning. No dead command or
  icon remains. The repomap heat variant was not
  integrated.
- lite16/lite10: version-synced to 0.1.268, no
  plugins at all, and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code still
  linked into the lite binaries is a known residual
  the user ruled to leave for now.

Residuals: real-device unverified; lite idle RSS above
tier names under the PIE caliber; serve schema/text
derived, not dual-serve diffed, clone 2.5.1 text
against the 2.6.6 baseline. Previously installed copies
of the removed plugins in a user plugin directory are
not uninstalled by this release.
