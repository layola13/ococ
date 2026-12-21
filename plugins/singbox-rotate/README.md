# singbox-rotate plugin (breaklimit)

Server-only OCaml plugin for `ococ` on the `breaklimit` branch.
It intercepts the upstream **free-limit** refusal
(`FreeUsageLimitError`, HTTP 429) in the `session/retry` hook,
switches the local sing-box `pool` selector to the next node and
retries. If that node also answers free-limit, the chain continues
node by node in speed order until a node answers normally or the
whole chain is spent — only then does the original free-limit
error settle (host shows its notice / Go upsell).

## Build

```bash
chmod +x build.sh
./build.sh
```

Produces `./server`.

## Configure

Copy `.env.example` to `.env` **next to the `server` binary** (or
in the working directory). The real credentials live only in that
local `.env` (never commit it).

- `VPN_SUB_URLS`: comma/semicolon-separated subscription URLs.
  Multiple subscriptions are merged and deduped. Supported
  bodies: base64 or plaintext node-link lists, sing-box JSON
  outbounds, simple inline Clash YAML entries.
- `VPN_NODES`: comma/semicolon-separated single nodes
  (`vless://`, `vmess://`, `trojan://`, `ss://`, `hysteria2://`)
  or direct proxy URLs (`http://`, `https://`, `socks5://`,
  `socks5h://`). Merged with the subscription nodes.
- `VPN_PORT`: local mixed inbound port (default `10808`)
- `VPN_API_PORT`: local Clash API port (default `9090`)
- `VPN_ROTATE_STATUS`: HTTP status codes that trigger a switch
  (default `429`)
- `VPN_ROTATE_KEYWORDS`: case-insensitive substrings matched
  against error `type`, `message`, and `response.body`
  (default `FreeUsageLimitError,Free usage limit reached`)
- `VPN_ROTATE_COOLDOWN`: seconds between switches (default `3`)
- `VPN_ROTATE_MAX_RETRY`: host attempt ceiling gate (default
  `10`; the host's own general-retry budget is also 10, and the
  chain stops earlier once every usable node is spent)
- `VPN_SPEED_TRIES`: startup probe tries per node (default `3`;
  best latency wins, a node with no response is removed)
- `VPN_SPEED_TIMEOUT`: per-try delay timeout, seconds (default `5`)
- `VPN_AUTO_INSTALL_SINGBOX`: `1` installs sing-box without
  asking when missing (default `0`: ask on `/dev/tty`, see
  Behaviour step 0)
- `VPN_SINGBOX_URL`: optional mirror URL for the sing-box release

If `.env` is absent or neither `VPN_SUB_URLS` nor `VPN_NODES` is
set, or sing-box cannot be started, or every node fails the
probe, the plugin is a no-op (returns the event unchanged).

## Behaviour

0. **sing-box check** (`proxy/resolve`, only because this plugin
   is installed): if no sing-box binary is found, the hook only
   logs it. It runs before the TUI exists, so it never blocks and
   never reads `/dev/tty` (that would corrupt the full-screen
   layout). Installing is interactive: `/breaklimit-start` in the
   TUI shows a real confirm dialog through the host (`ui.dialog`
   protocol, never the tty) and downloads on confirm to
   `~/.local/state/opencode/singbox-rotate/bin/`.
   `VPN_AUTO_INSTALL_SINGBOX=1` installs silently at startup
   instead.

1. **Startup probe** (`proxy/resolve`): sing-box is started with
   a `urltest` + `pool` selector + Clash API. Every outbound is
   delay-probed (`GET /proxies/<tag>/delay`, up to
   `VPN_SPEED_TRIES` tries, best wins). Dead nodes are removed,
   survivors sorted fastest-first, printed to stderr:

   ```
   [singbox-rotate] probe node-3: dead (no response in 3 tries), removed
   [singbox-rotate] node #1 node-7: 42ms
   [singbox-rotate] node #2 node-1: 87ms
   [singbox-rotate] probe: 2 usable node(s), fastest 42ms selected first
   [singbox-rotate] selected fastest node node-7 (42ms), continuing
   ```

2. **Chain switch** (`session/retry`): on a matching free-limit
   error, the current node's egress is marked spent for this
   turn, the selector moves to the next unspent node in speed
   order, and `decision.retry = true` with a 500 ms delay. No
   wrap-around: once every node is spent the hook leaves the
   event unchanged and the free-limit error settles.

## Slash commands (tui part)

- `/breaklimit-start`: enable interception; if sing-box is missing,
  asks with a TUI confirm dialog (安装/取消) and installs on confirm.
- `/breaklimit-stop`: disable interception; free-limit errors settle
  as they would without the plugin.
- `/breaklimit-next`: move to the next node in speed order.
- `/breaklimit-status`: current node, latency, node count, spent count.
- `/breaklimit-probe`: clear the node table so the next turn re-probes.

The tui and server parts share state through
`$XDG_STATE_HOME/opencode/singbox-rotate/breaklimit.json` (0600);
the server part is the only writer of runtime fields (current node,
speed table), so the two processes never race on a field.

Caveats: the host stops consulting the hook after 10 general
retries, so chains longer than 10 usable nodes are truncated by
the host. Tokens/URIs never appear in argv (Clash calls go over
loopback HTTP; node links are never echoed), and the generated
sing-box config is written `0600` under the state directory.
