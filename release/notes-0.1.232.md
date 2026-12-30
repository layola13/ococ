ococ 0.1.232 (linux-x64, GitHub Actions built)

- cxu-web entry fixed (user 2026-12-30: root opened the
  original UI with a password prompt, and the cxu front-end
  was all-401 Disconnected): while cxu-web is on, the serve
  root redirects to /cxu-web; /cxu-web on rotates an entry
  token into the state file (0600) and opens
  /cxu-web?token=..., which serve exchanges for the regular
  session cookie and redirects to the clean URL, so the
  browser never needs the serve password. Off keeps the
  original root exactly.
- cxu-web UI 1:1 audit against cxu apps/web (docs/CXU-WEB.md
  section 9): divider alpha tokens, 7 missing themes (19
  total), semantic colors, font stack, floating workbench
  frame, top bar/chip/icon-button metrics, history as an
  overlay drawer (default closed), right panel 32% width
  and tab metrics, message column 1120 with user bubble /
  assistant row shapes, composer dock and radius, MUI
  button/input/switch/toast metrics. MUI itself is not
  introduced (estimated near-double gzip); equivalent CSS
  carries the static tokens. Residuals listed in section
  9.3 (font files not bundled, composer controls not
  embedded in the textarea, no drag-resize handle, browser
  real-device retest pending).
- Includes serve fs.find query-decode parity since 0.1.231.

Lite16/lite10 bumped to 0.1.232 (version only; lite content is the
0.1.214 sync).
