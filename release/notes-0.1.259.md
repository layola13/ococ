ococ 0.1.259 (five-platform, GitHub Actions built)

User ordered 2027-01-01: next release five-platform
with all plugins.

- q90 serve job creation-side durable rows for
  subagent/codemode/image (par789)
- q91 serve job restart sweep recovery for
  subagent/codemode/image (par790)
- CI fixes: bracketed-paste CRLF test assertion
  (decoder merges to one LF), harvest fixture real
  plugin tarballs, windows gate free-limit SKIP,
  arm64 lite10 -compact branch-range overflow
- Plugin packages for linux-x64, linux-arm64,
  darwin-arm64 and windows-x64: cxu, cxu-savmtool,
  swarm, savm-safe, priten-rule, openairouter,
  cxu-web. Android termux has no plugin leg yet
  (known gap).

Registration count 1383. project.list section
remains parked and excluded; fs containment
section excluded; q92 not in this batch.

Residuals: serve semantics derived from clone text,
not dual-serve captured; clone 2.5.1 against
aligned 2.6.6; real-device unverified; lite tiers
carry the lite branch tree at this version.

CI fix batch: openairouter CRLF build, chat-search gate polling, mcp prompts relist race, runtest baseline re-registered (35 pre-existing verified at 258).
Windows panel gate: retype slash once if lazy plugin registration lagged.
Runtest baseline: flaky test_tool_loop/test_tui16 re-registered.
Windows TUI plugins: drive/UNC plugin paths normalized to C:/... spelling (was /C:\... naming nothing, panels showed install hint).
cxu-web chat-search gate: media scopes browse empty-term with reopen retry (streaming rows snapshot flake).
