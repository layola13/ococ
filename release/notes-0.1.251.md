ococ 0.1.251 (linux-x64, GitHub Actions built)

- cxu-web waterfall now follows the cxu format: the backend
  echoes the userMessage on turn/steer admission, so turns
  render A-B-A-B in order and the waiting tag clears.
  Subagent/task calls project as Coordinated agents cards
  and todowrite as Updated Plan cards, live and on reload.
- cxu-web Conversations history lists sessions again
  (thread/list labels follow the selected CLI tab; TUI and
  web sessions both appear) and the CLI icon row only shows
  installed/configured CLIs plus OpenCode.
- Gateway Stats prices requests again: price-book and
  relay modelRates matching normalize dated model names
  (deepseek-v4.1-flash-1017), unknown prices render --
  instead of a fabricated $0.000000, with a real cost
  breakdown and unpriced count.
- cxu-web backend lists are fast: the gateway request log
  is parsed incrementally and cached, aggregation is
  single-pass, providers dedup is linear (40k-entry log:
  gateway endpoints 0.8-4.5s down to 5-24ms p50).
- Steer works across terminals: the driving process
  reloads the persisted session inbox at each step
  boundary, so a steer admitted in another terminal
  injects at the next step instead of queueing until the
  turn ends. Pending steer rows show a waiting label and
  an injected toast.
- A stream cut mid-body (truncated chunked response) now
  reports in plain words that the connection was cut and
  the step retries automatically, instead of a bare
  sqrequest error.
- Serve parity: config.get strips provider/model
  compatibility excess fields (PublicSource-style shaping).
