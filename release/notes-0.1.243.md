ococ 0.1.243 (linux-x64, GitHub Actions built)

Sidebar (user real-device feedback 2026-12-31):
- Section header fold fixed: clicking the triangle or the title
  folds/unfolds Token usage / Host / Relay. Root causes were the
  lock row offset, hit-span evaluation order, and host_open state
  lost on sidebar rebuild.
- Host performance panel moved above Token usage:
  Context -> Host -> Token usage.
- Visible thin scrollbar on the sidebar when content overflows;
  hidden when everything fits.
- Cache band colors, same scale in both places: Context cached
  percent and Token usage Cache rate are green at 90+, yellow in
  the 80s, orange in the 70s, red in the 60s, purple in the 50s,
  and the previous muted grey below 50.

Serve parity (excess-field strip, schema order):
- experimental.machine.add reach element excess keys stripped
  (previously echoed in 200 / join string, and a long excess
  value could falsely trigger join_too_long).
- experimental.mcp.add config excess and cross-variant fields
  stripped before reaching the provider (local/remote tagged
  union, nested timeout/oauth likewise).

Lite16/lite10 bumped to 0.1.243 (version only; lite content
still synced at 0.1.214).

Known residuals: excess-strip wording is schema-derived, not
dual-serve captured; original clone text 2.5.1 vs aligned
2.6.6 unchecked; browser/sidebar real-device retest pending;
project.list query-decode section still held out.
