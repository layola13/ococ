ococ 0.1.253 (linux-x64, GitHub Actions built)

cxu-web batch + plugin migration, /update, UI own version,
logo words, doctor, opencode 2.7 cherry-picks, serve q70b/q71:

- cxu front-end AND back-end now live in the cxu plugin
  package (web-backend process); the core keeps only the
  generic plugin-web reverse proxy. Subject binary shrinks.
- cxu-web: relay share receive/export (details full config,
  export no longer drops keys, import refreshes list);
  terminal display (thread/tui + terminal rpc over real
  PTY in the plugin, Switch to WEB, grace reap); composer
  directory chip really switches the work directory (tools
  land in the new directory, invalid directory errors);
  composer slash commands (completion menu, core commands
  execute, panel commands guide to TUI/web equivalent,
  unknown commands never reach the model); original cxu
  fonts embedded (Plus Jakarta Sans / Manrope / JetBrains
  Mono); Session Status real data with input/output/
  reasoning/cache detail and cache-rate colors; right
  panel Git/Explorer/Terminal transcript/Preview and
  Command Center assistant (dispatch/race/split/group/
  toggle CLI/add relay/theme/watch); composer entries
  (global memory and savm-safe true toggles).
- /update: ococ self-update only, never the original.
  all/main/plugins/check/plugin <name>/version rollback/
  status/cancel; startup toast points at ococ releases.
- UI version numbers show ococ own 0.1.x (home, cxu-web
  topbar/About); --version, headers, tags untouched.
- cxu-logo: space/-/ | word separation with gap and
  alternating shade, 12 glyphs; badge text up to 15 chars,
  position last/middle/first/bottom.
- cxu alias installed by default (symlink); --doctor
  checks third-party CLIs (cxu original list minus Bun),
  default startup does not check.
- opencode 2.7 cherry-picks (9): subagent waits for
  background tasks + persistent shell; compaction
  checkpoint lists subagents/jobs, interrupt stops
  background compaction; provider fixes (Gemini 429
  RetryInfo, Anthropic/Bedrock cache breakpoints, custom
  headers override, MiniMax effort, GPT-6.1 cap); git
  project ID normalization with legacy adoption;
  session/worktree tool permission checks; TUI small
  items (/side, /usage, Revert keep files, claude auth
  login guide, scroll/stash/stale-busy fixes); ACP fix
  pack + MCP polling fallback/recovery; SSE 64MiB +
  history decode cache; Responses persistent variant +
  LiteLLM gateways. Code Mode / webfetch removal /
  env_secrets removal not followed (user ruling).
- serve: vcs.branch.list limit default 50 clamp 100 and
  hg branch list; hg vcs.get/status/diff adapter.
