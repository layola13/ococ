# T3 Code analysis (user 2026-12-26, shallow clone ~/workspace/t3code-ref c95a7f2c, text only)

## Prompt prediction (the requested feature)
- T3: after a turn completes, provider samples a throwaway turn
  with instruction "Predict the human user's next message in
  their own words, under 20 words... Output only the message.
  Do not use tools." (packages/provider-core/src/server/
  promptSuggestion.ts). One prediction per thread, newer turn
  interrupts previous, gated by promptSuggestionsEnabled
  (default on), filtered (delegated threads, PR-watch echoes,
  attachment placeholder, empty/dash). Shown as ghost in the
  empty composer.
- Ours (/cxu-tips): local ghost while typing from prompt
  history prefix + common phrases, Tab accepts, no model call
  (zero cost/latency, typing never blocks). Model-sampled
  next-prompt prediction NOT copied: it spends a turn of quota
  per reply; revisit only if user orders.

## Other T3 advantages vs ococ
| T3 feature | ococ state |
|---|---|
| Multi-agent control plane (claude/codex/opencode/grok/kiro/pi/copilot/ACP in one UI, switch model mid-thread, hand task between agents) | Partial: cxu-relay points external CLIs at our gateway; swarm workers; no ACP client hosting of foreign agents in TUI |
| Desktop/web/mobile same threads, phone approve | Web UI embedded (low priority), serve API; no native mobile app (Android Termux TUI instead) |
| Remote: LAN/Tailscale/T3 Connect tunnel | serve + --server health; no built-in tunnel |
| Git built in: per-thread worktree, diff review, commit/push/PR one button | cxu-git panel + swarm worktrees/land; PR create not one-button |
| Performance discipline (frame drops = bug) | Same: slash-panel frame audit, plugin lazy load, first-frame zero plugin |
| Bring-your-own subscription, no token resale | Same: cxu relay + /connect |
| Prompt suggestion (above) | /cxu-tips local version done |
| PR watch / pull-request completions, inline comments | Not in ococ (plugin candidate) |
| Scheduled tasks, activity log, guest links, home-screen widgets, mobile notifications | Automations exist core; rest mobile/web surface, not TUI |
| Permission modes per thread | /cxu-access presets done |
| Multi-repo projects, portable handoffs | priten-rule HANDOFF (deleted 2026-12-29, shell only); multi-repo not |

Copy candidates (plugin, user order needed): PR watch panel,
one-button PR from cxu-git, model-sampled next-prompt tips.
