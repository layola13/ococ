# 代理配置（通用）

代理由独立的 sqrequest 传输进程在每次请求时从环境变量读取
（Bun fetch 语义，见 `docs/SQREQUEST.md`）。不设置任何代理变量
即直连。本文只讲静态代理配置：选定一个代理地址，进程运行期间
不变，不轮询、不切换出口。

## `--proxy` 标志（opencode-fast 新增）

原版 opencode v2.5.1 没有 `--proxy` 标志，这是 opencode-fast
新增（`--help` 已标注）。**只有调用 `--proxy` 才做代理检查/
启动 sing-box；不带 `--proxy` 默认无代理**，不检查 sing-box、
不加载已保存配置、不触碰代理环境变量（用户自己预设的代理
环境变量按原版/Bun 语义照常生效，程序不新增任何默认代理）。

```bash
./opencode-fast --proxy http://127.0.0.1:8080    # 显式代理 URL
./opencode-fast --proxy=socks5h://127.0.0.1:1080
./opencode-fast --proxy                          # 本地 sing-box
```

- 显式 URL 支持 `http://`、`https://`、`socks5://`、
  `socks5h://` 和裸 `host:port`（按 http）；它覆盖系统已有
  代理环境变量（socks 形式设 `ALL_PROXY` 并清掉 scheme 专属
  变量，http 形式反之）。
- 裸 `--proxy` 启动流程：
  1. 检测到系统代理配置（代理环境变量）时给两个选项：
     `1) 使用系统代理配置` / `2) 自定义输入节点 (sing-box)`
     （回车默认 1）；
  2. 选系统配置先做 TCP 连通性检查（只连代理 host:port，
     不发请求、不带凭据）：连通则使用系统配置；无法连通
     则再给三个选项：`1) 继续使用系统代理配置` /
     `2) 自定义输入节点` / `3) 直连`（回车默认 3，
     直连会清掉代理环境变量）；
  3. 无系统代理时，已有 sing-box 配置（`$SINGBOX_CONFIG`、
     用户 config 目录下 `sing-box.json`、或
     `/etc/sing-box/config.json`）给三个选项：
     `1) 使用已保存的 sing-box 配置` /
     `2) 自定义输入节点` / `3) 直连 (无代理)`（回车默认 1，
     已在监听则复用不重复启动），没有配置则走自定义输入。
  4. 没有可用代理时干净进入：无系统代理、跳过节点输入、
     节点无效、sing-box 未安装/拒绝安装/启动失败，一律
     无代理直连进入，不报错退出、不残留代理变量。
- 自定义输入提示输入节点链接（`vless://`、`vmess://`、
  `trojan://`、`ss://`、`hysteria2://`，或粘贴 sing-box
  outbound JSON 对象）；有已保存配置时回车复用它，没有
  时回车跳过 = 直连。输入不回显，生成的配置只写到用户
  config 目录 `sing-box.json`（权限 0600，不进仓库、节点
  凭据不进日志），mixed 入站用**随机空闲端口**（不用
  10808/8080 等固定端口），随后拉起 sing-box 并把代理
  环境指向该端口。
- sing-box 未安装时（配置刚保存、或复用已保存配置时），
  对话提示「是否允许自动安装 sing-box？(y/n)」：允许则
  自动安装（brew/pacman 走包管理器；apt/dnf 默认源一般
  没有 sing-box，改下载官方 release 二进制到全局 bin
  目录 `~/.cache/opencode/bin`，无需 sudo），装完继续
  使用已保存的配置拉起；拒绝（或回车/EOF）打印手动
  安装指引后干净直连进入，已保存配置保留，手动安装后
  重新运行 `--proxy` 即可。`SINGBOX_BIN` 可指定 sing-box 二进制
  路径。非交互终端不提问、不自动安装：系统代理连通
  则用、无法连通则直连，无系统代理则跳过输入，需要
  sing-box 时打印手动安装指引。
- `--help` / `--version` / `--completions` 不触发代理流程。
- 设置中途被打回（配置已保存、sing-box 未安装）后正常进入
  （不带 `--proxy`）完全不受影响：已保存配置不会被自动
  加载，也不做任何代理检查。残留代理变量指向该配置的
  mixed 死端口时，只在重新运行裸 `--proxy` 时才清理
  （避免它冒充系统代理），正常进入不触碰。

## 环境变量

| 变量 | 作用 |
|---|---|
| `https_proxy` / `HTTPS_PROXY` | https 目标走的代理 |
| `http_proxy` / `HTTP_PROXY` | http 目标走的代理 |
| `all_proxy` / `ALL_PROXY` | 上面两个都没设时的兜底（http、https 都用） |
| `no_proxy` / `NO_PROXY` | 不走代理、直连的主机列表 |

规则（`sqrequest/sqrequest.ml` 的 `proxy_for`，每次请求、每个
重定向跳都重新解析）：

- 优先级：目标 scheme 对应的变量 > `ALL_PROXY`；同一变量小写
  优先于大写（`https_proxy` 先于 `HTTPS_PROXY`）。空值视为未设。
- `no_proxy` 优先于 `NO_PROXY`（前者非空时只读前者）。
  occ 启动时还会把两个拼写合并，并强制加上
  `127.0.0.1,localhost,::1`，所以本地服务请求永远不走代理。
- 代理值支持的 scheme：`http://`、`https://`、`socks5://`、
  `socks5h://`。裸 `host:port` 按 `http://` 处理。其它 scheme
  的值会被忽略、改为直连（同 Bun）。无法解析的 URL 直接报错
  `sqrequest: invalid proxy URL in environment`（不回显原值，
  避免泄露其中的凭据）。
- 代理需要认证时把凭据写进 URL userinfo，如
  `http://user:pass@127.0.0.1:8080`（百分号编码会被解码）：
  HTTP(S) 代理用 Basic `Proxy-Authorization`，SOCKS5 用
  RFC 1929 用户名/密码。默认端口：http 80、https 443、
  socks5/socks5h 1080。
- `socks5://` 与 `socks5h://` 行为相同：主机名以域名形式交给
  代理侧解析（socks5h 口径），本地不做 DNS；https 目标在
  SOCKS 隧道上再叠 TLS。隧道失败报 `ERR_PROXY_TUNNEL`。
- http 目标经 HTTP 代理用 absolute-form 请求行；https 目标用
  CONNECT 隧道，隧道内是到源站的 TLS。
- WebSocket 连接不读代理环境（同 Bun，代理只作用于 fetch）。

`no_proxy` 条目逗号或空白分隔，支持：`*`（全部直连）、
`example.com` / `.example.com` / `*.example.com`（主机及其
子域）、IP、CIDR（如 `127.0.0.0/8`），以及以上任意形式加
`:port`（端口不匹配则不算命中）。

## 直接用环境变量运行

HTTP 代理（例如本地 8080 端口的 HTTP 代理）：

```bash
export HTTP_PROXY=http://127.0.0.1:8080
export HTTPS_PROXY=http://127.0.0.1:8080
export NO_PROXY=127.0.0.1,localhost,::1
./opencode-fast
```

SOCKS5 代理（域名交给代理解析）：

```bash
export ALL_PROXY=socks5h://127.0.0.1:1080
export NO_PROXY=127.0.0.1,localhost,::1
./opencode-fast
```

注意不要同时留着旧的 `https_proxy` 小写变量：它优先于
`ALL_PROXY`，会让 https 请求绕过你刚设的 SOCKS 代理。
切换代理方式前先 `unset http_proxy https_proxy all_proxy
HTTP_PROXY HTTPS_PROXY ALL_PROXY` 再设新的。

后台 service 进程不继承你当前 shell 的变量时，用
`opencode service set env HTTPS_PROXY <url>` 给它单独设置
（`NO_PROXY` 同理）。

## sing-box 本地 mixed 代理

sing-box 的 `mixed` 入站同时接受 HTTP 和 SOCKS5，适合做本地
代理入口：occ 只连 `127.0.0.1:<端口>`，上游出口由 sing-box
自己的 outbound 配置决定（按 sing-box 文档写你自己的 outbound，
本文不涉及）。

最小配置骨架（`listen_port` 换成任意空闲端口）：

```json
{
  "inbounds": [
    {
      "type": "mixed",
      "tag": "mixed-in",
      "listen": "127.0.0.1",
      "listen_port": 10808
    }
  ],
  "outbounds": [
    { "type": "direct", "tag": "direct" }
  ]
}
```

上面 outbound 是直连占位，换成你自己的代理 outbound 后才有
实际代理效果。端口想随机生成时，在写配置前取一个空闲端口填入
`listen_port` 即可；下面的 wrapper 会从配置里读端口，不写死。

手动启动并运行：

```bash
sing-box run -c /etc/sing-box/config.json &
export HTTP_PROXY=http://127.0.0.1:10808
export HTTPS_PROXY=http://127.0.0.1:10808
export ALL_PROXY=socks5h://127.0.0.1:10808
export NO_PROXY=127.0.0.1,localhost,::1
./opencode-fast
```

mixed 入站同一端口两种协议都通，所以 HTTP(S)_PROXY 和
ALL_PROXY 可以同时指向它；https 请求实际走 `HTTPS_PROXY`
（HTTP CONNECT），ALL_PROXY 的 socks5h 是给没有 scheme
专属变量时的兜底。

## wrapper 脚本（opt-in 代理，默认直连）

把下面脚本存为与二进制同目录的 `occ.sh`（二进制名按你的实际
文件名改 `OCC_BIN`）。occ 现在自带 `--proxy`（见上），wrapper
只是可选的等价做法；脚本的 `--proxy` 会被脚本消费掉、不会
传给 occ：

```bash
#!/usr/bin/env bash
set -euo pipefail

# occ wrapper: proxy is opt-in via --proxy.
#   ./occ.sh                  direct connection, sing-box untouched
#   ./occ.sh --proxy          sing-box mixed proxy; port is read
#                             from the sing-box config (any free
#                             port chosen when generating it)
#   ./occ.sh --proxy=<url>    explicit proxy URL, e.g.
#                             http://127.0.0.1:8080 or
#                             socks5h://127.0.0.1:1080
# Missing sing-box/config prints install guidance and exits
# instead of silently connecting directly.

cd "$(dirname "$0")"
OCC_BIN="${OCC_BIN:-./opencode-fast}"

# default: direct. Drop any proxy variables inherited from the
# shell so "no flag" really means no proxy.
unset http_proxy https_proxy all_proxy \
      HTTP_PROXY HTTPS_PROXY ALL_PROXY

export NO_PROXY="127.0.0.1,localhost,::1,.local"
export no_proxy="$NO_PROXY"

case "${1:-}" in
  --proxy=*)
    proxy_url="${1#--proxy=}"
    shift
    case "$proxy_url" in
      socks5://*|socks5h://*)
        export ALL_PROXY="$proxy_url" all_proxy="$proxy_url"
        ;;
      http://*|https://*)
        export HTTP_PROXY="$proxy_url" HTTPS_PROXY="$proxy_url"
        export http_proxy="$proxy_url" https_proxy="$proxy_url"
        ;;
      *)
        echo "[error] unsupported proxy URL: $proxy_url" >&2
        echo "  use http://, https://, socks5:// or socks5h://" >&2
        exit 1
        ;;
    esac
    exec "$OCC_BIN" "$@"
    ;;
  --proxy)
    shift
    ;;
  *)
    exec "$OCC_BIN" "$@"
    ;;
esac

# --proxy without a URL: local sing-box mixed inbound.
singbox_bin="$(command -v sing-box || true)"
singbox_cfg="${SINGBOX_CONFIG:-/etc/sing-box/config.json}"

if [ -z "$singbox_bin" ]; then
  echo "[error] sing-box 未安装，代理不可用。" >&2
  echo "  安装（Debian/Ubuntu）: sudo apt-get install -y sing-box" >&2
  echo "  或见 https://sing-box.sagernet.org/ 下载官方二进制后放到 PATH。" >&2
  echo "  然后准备含 mixed 入站的配置（见 docs/PROXY.md），放到:" >&2
  echo "    $singbox_cfg（或用 SINGBOX_CONFIG 指定路径）" >&2
  exit 1
fi

if [ ! -f "$singbox_cfg" ]; then
  echo "[error] 未找到 sing-box 配置: $singbox_cfg" >&2
  echo "  准备含 mixed 入站的配置（见 docs/PROXY.md）后重试，" >&2
  echo "  或用 SINGBOX_CONFIG=/path/to/config.json 指定路径。" >&2
  exit 1
fi

# proxy port = listen_port of the first inbound in the config
# (chosen freely, e.g. a random free port, when generating it)
proxy_port="$(python3 -c "
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    print(next(i['listen_port'] for i in d.get('inbounds', [])
               if 'listen_port' in i))
except Exception:
    print(10808)
" "$singbox_cfg")"

if ! pgrep -f "sing-box run" >/dev/null 2>&1; then
  echo "[info] starting sing-box (port $proxy_port)..."
  log_dir="${XDG_STATE_HOME:-$HOME/.local/state}/sing-box"
  mkdir -p "$log_dir"
  nohup "$singbox_bin" run -c "$singbox_cfg" \
    > "$log_dir/sing-box.log" 2>&1 &
  sleep 1
fi

PROXY_HTTP="http://127.0.0.1:$proxy_port"
PROXY_SOCKS="socks5h://127.0.0.1:$proxy_port"
export HTTP_PROXY="$PROXY_HTTP" HTTPS_PROXY="$PROXY_HTTP"
export http_proxy="$PROXY_HTTP" https_proxy="$PROXY_HTTP"
export ALL_PROXY="$PROXY_SOCKS" all_proxy="$PROXY_SOCKS"

exec "$OCC_BIN" "$@"
```

说明：

- 不带 `--proxy` 时脚本清掉继承的代理变量后直接 exec，
  sing-box 不会被启动或触碰。
- `--proxy` 明确要求代理但 sing-box/配置缺失时，脚本打印
  安装指引并退出，不静默降级为直连。
- 脚本只设置静态代理环境，不监测请求结果、不切换出口；
  代理本身的可用性由 sing-box 配置负责。
