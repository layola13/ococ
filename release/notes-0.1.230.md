ococ 0.1.230 (linux-x64, GitHub Actions built)

- Slash argument ghost text: typing a parameterized command shows
  its options in grey (IME-style), state-aware (/goal paused ->
  resume|pause|clear, memory on -> off|status). Tab/Right accepts
  the first option. Covers goal/memory/fps/cd/rename/btw/review/
  automation and plugin commands (cxu-web, cxu-save, priten-rule,
  savm-safe, cxu-savmtool, cxu-logo, cxu-tips, cxu-relay-*, etc).
- Info-bar indicators are clickable: memory -> status, access ->
  /cxu-access, savmtool -> config, priten/swarm/save likewise;
  hover shows meaning + click target.
- Includes serve query-decode parity sections since 0.1.229.

Lite16/lite10 bumped to 0.1.230.
