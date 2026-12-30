ococ 0.1.226 (linux-x64, GitHub Actions built)

- ON failure hints (user 2026-12-30): every on that cannot
  take effect now says why and what to do next, as a warning
  toast (host toast, original position/duration) plus the
  panel status row.
  - /priten-rule on with no model: toast "not on yet: choose
    a model first, then Test & enable" and the picker opens;
    panel status row says the same while off.
  - /cxu-save on with no save model: same hint for the cheap
    compaction model; panel status row synced.
  - /cxu-web on serve failure: warning toast plus the
    detailed not-turned-on error with recovery step.
  - /cxu-relay-<cli> on with no relay: guide toast is now a
    warning and opens /cxu-replay to create a relay.
  - /savm-safe on and /cxu-savmtool on save failure: warning
    toast plus the verbatim error.

Lite16/lite10 are the lite trees with the version bumped.
Real-device retest pending.

Lite16/lite10 bumped to 0.1.226.
