# singbox-rotate plugin

Server-only OCaml plugin for `ococ` that configures a proxy via the `proxy/resolve` startup hook and rotates a local `sing-box` selector outbound (`pool`) via the `session/retry` hook when an error matches configured status codes or keywords.

## Build

```bash
chmod +x build.sh
./build.sh
```

Produces `./server`.

## Configure

Copy `.env.example` to `.env` next to the `server` binary (or in the working directory):

- `VPN_SUB_URLS`: comma/semicolon-separated subscription URLs
- `VPN_NODES`: comma/semicolon-separated node URIs (`vless://`, `vmess://`, `trojan://`, `ss://`, `hysteria2://`) or direct proxy URLs (`http://`, `https://`, `socks5://`, `socks5h://`)
- `VPN_PORT`: local mixed inbound port (default `10808`)
- `VPN_API_PORT`: local Clash API port (default `9090`)
- `VPN_ROTATE_STATUS`: comma-separated HTTP status codes (e.g. `429,403`)
- `VPN_ROTATE_KEYWORDS`: comma-separated case-insensitive substrings matched against error `type`, `message`, and `response.body`
- `VPN_ROTATE_COOLDOWN`: seconds between rotations (default `30`)
- `VPN_ROTATE_MAX_RETRY`: max attempt number allowed to rotate/retry (default `3`)
- `VPN_AUTO_INSTALL_SINGBOX`: `1` to allow optional download when `sing-box` is missing (default `0`)
- `VPN_SINGBOX_URL`: optional mirror URL for the sing-box release tarball

If `.env` is absent or neither `VPN_SUB_URLS` nor `VPN_NODES` is set, the plugin is a no-op.
