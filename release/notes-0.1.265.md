ococ 0.1.265 (linux-x64, GitHub Actions built)

Linux x64 small-version release carrying the sections
that landed after 0.1.264.

- question form finish: full repaint when a question
  form finishes, so the Questions panel cannot ghost
  on the waterfall after a custom answer submit
  (user 2027-01-02 residue report; pty mock question
  with a custom Chinese long answer walked 7/7 clean,
  single/multi/multiselect/small terminal; the ghost
  itself was not reproduced, this is the defensive
  repaint for a dropped/skipped finish frame).
- serve x-opencode-directory header decode exactness:
  strict decodeURIComponent semantics (failure falls
  back to the raw string, plus stays literal, invalid
  UTF-8 falls back) replacing form percent-decode at
  nine directory-header decode points, matching the
  original location.ts/artifact.ts. New test_par794
  17 checks; serve live a+b and a%20b headers 200,
  malformed escapes 404 with the raw string.

- lite16/lite10: version-synced to 0.1.265, no
  plugins at all (lite16 plugin host cut, lite10
  hostless), and no catalog download by default
  (OPENCODE_MODELS_FETCH=1 opt-in). Plugin code
  still linked into the lite binaries is a known
  residual the user ruled to leave for now.
- Plugin packages for linux-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web.

Residuals: real-device unverified (0.1.259-0.1.264
retest still pending with the user); lite idle RSS
above tier names under the PIE caliber; serve
schema/text-derived, not dual-serve diffed, clone
2.5.1 text against the 2.6.6 baseline; question
ghost not reproduced locally, needs the user
retest to confirm.
Local hi gate: real TUI, new HOME, no crash,
free-limit reply (default Big Pickle label) -- not
true inference; targeted tests test_par794 (17
checks), test_par270, test_cxu_web_security green.
