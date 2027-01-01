ococ 0.1.255 (linux-x64, GitHub Actions built)

Token usage per-subagent detail, swarm per-worker
token usage:

- sidebar Token usage: collapsible Subagents section
  under Models, per agent Steps/Cost/In/Out/Reason/
  Cache/Cache rate (same price book, currencies never
  mixed), nested agents indented as own rows, click
  enters child session, Family cost = own + all agents
  without double counting; hidden when no subagents.
- swarm: per-worker token usage via new generic host
  hook session.usage (same aggregation and price book
  as sidebar), roster rows In/Out/Cache(rate)/Cost/
  Steps, wave totals over available workers, ledger
  verified unit-cost allocation, unavailable usage
  shown as dash, never fabricated zero.

Residuals: real-model/real-device TUI unverified
(mock-host benches), swarm usage refreshes on tool
action and may lag panel open, subprocess-path
workers without a session show dash.
