ococ 0.1.231 (linux-x64, GitHub Actions built)

- Git credential prompt can no longer reach the TUI: git reads
  credentials from /dev/tty directly, so "Username for
  https://github.com" appeared inside the composer and could not
  be typed into. All captured subprocesses (shell tool, savmtool
  exec, swarm workers, cxu-web git, repository cache, template
  shell interpolation) now force GIT_TERMINAL_PROMPT=0 +
  GCM_INTERACTIVE=never with stdin=/dev/null. Missing credentials
  fail explicitly with "terminal prompts disabled" instead of
  hanging the composer. Configure a credential helper / SSH key /
  token in the environment for authenticated git operations.
- Includes serve vcs query-decode parity since 0.1.230.

Lite16/lite10 bumped to 0.1.231 (version only; lite content is the
0.1.214 sync).
