ococ 0.1.244 (linux-x64, GitHub Actions built)

Sidebar Token usage price settings (user request 2026-12-31):
- Click the Token usage title to open the price panel; clicking
  the triangle still folds/unfolds. Clicking a model row opens
  that model's prices directly.
- Per-model manual prices per million tokens: input, output,
  cache write, cache read, in CNY or USD, with an optional
  context-size tier threshold and tier prices applied per step.
- Manual prices take precedence over catalog prices; Cost is
  recalculated automatically, with totals kept separate per
  currency. Settings persist in token-prices.json across
  restarts.

Serve parity (excess-field strip, schema order):
- session.create/update permissions rule excess keys stripped
  before storage, response, and the session.permissions event.
- experimental.session.import info.permissions excess stripped
  on import (import/get/export no longer echo them).
- experimental.session.import messages excess stripped per
  message variant; stored-row extra fields are preserved.

Lite16/lite10 bumped to 0.1.244 (version only; lite content
still synced at 0.1.214).

Known residuals: excess-strip wording is schema-derived, not
dual-serve captured; original clone text 2.5.1 vs aligned
2.6.6 unchecked; browser/sidebar real-device retest pending;
project.list query-decode section still held out.
