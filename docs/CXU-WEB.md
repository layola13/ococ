# CXU-WEB — cxu web 全功能面搬入 ococ：盘点 + 架构

> **架构更新（2027-01-01，用户令：主体保持清爽，插件 cxu
> 前后端都是入它插件包）**：前端 `plugins/cxu/web/`、后端
> `plugins/cxu/web_backend.ml` + `web_api.ml`、启动器
> `plugins/cxu/cxu_web_common.ml`、`/cxu-web` 命令（cxu tui）
> 全在 cxu 包；后端是插件自有 loopback 进程
> `web-backend` 可执行文件，自带 HTTP+WS，注册
> `<config>/plugin-web/cxu.json`，主体只留通用反向代理钩子
> （`lib/plugin_web_proxy.ml`：前缀/鉴权前缀/credential 门
> 共享路径/WS 透传/root 跳转/token 交换，dispatch 密钥回调
> 宿主 `/api` + 通用 token-prices/host-metrics/info 查询，
> 主体逻辑不拷贝进插件）。`plugins/cxu-web` 降为无命令兼容
> 垫片（覆盖旧安装防双注册）。off = 状态关 + 后端进程停 +
> 注册删除，主体零 cxu-web 存在（404）。lite 无插件宿主，
> 主体删 cxu_web 残留后 lite 同步时一并消失（lite 分支 bump
> 时处理）。

状态：盘点/架构文档（2026-12-28）。实现未开始；本文是分阶段勾选的依据，
未完成项明列，不宣称完成。

## 0. 口径（用户令）

- 新增独立插件 `/cxu-web`，把 cxu web（codex-react-ui）全前后端功能面搬入 ococ。
- 已有后端直接用 ococ 现有 serve API，**不要 Bun**（前端自制、无运行时下载、
  无第三方资产字节/代码复制；只抄功能语义，文案/样式/图标自制）。
- 后端基本完成，重心在前端；后端只补**真缺口**（§3），且补在插件内 OCaml，
  不进核心、不改原版协议面（`lib/protocol.ml` 217 条路由不动）。
- 插件规矩照旧：独立包、懒加载不挡首帧、lite 无插件宿主、slash 在 TUI 内完成、
  全部原 slash 保留；关掉插件后原版行为零残留。

参考实读范围（只读盘点，未复制资产/代码）：
`apps/web/src`（app/components/composer/history/mobile/onboarding/settings/
shell/state/theme/waterfall/locales 等）、`apps/server/src`（约 110 个模块）、
`frontends/`（14+ 个 CLI 前端 + relay-config）。ococ 侧核对：
`lib/web_bundle.ml` 头部契约（源 `web/assets/app.js`）、`lib/protocol.ml`
路由表、`lib/server_handlers.ml` 分发、`lib/http_server.ml` web 路由、
`lib/server_auth.ml`、`lib/image_web_preview.ml`、`plugins/cxu/*`、
`plugins/swarm/*`。

图例：**有** = ococ 已有后端，前端直连；**部分** = 路由/数据在但形状或
覆盖需联调核对/小补；**缺口** = §3 插件内补端点；**不搬/后置** = 与
ococ 定位冲突或依赖外部运行时，列明理由等用户裁定，不默默丢。

## 1. 功能面清单 + 后端映射（逐项）

### A. 对话 / 会话（核心面）

| # | cxu web 功能 | ococ 映射 | 状态 |
|---|---|---|---|
| F01 | 线程列表：分组/置顶/归档/搜索/懒加载历史、状态点、未读 | `GET /api/session?parentID=&archived=&order=desc&limit=`、`/api/session/active`；置顶/分组是前端偏好（localStorage/插件偏好端点 G09） | 有（置顶见 G09） |
| F02 | 新建会话：选工作区/模型/agent、危险模式确认、新会话策略 | `POST /api/session {title,agent,model}`、`GET /api/model`、`/api/model/default`、`/api/agent`、`/api/project`、`/api/location` | 有 |
| F03 | 对话瀑布流：虚拟滚动、楼层导航、行内搜索、消息选择/复制、上下文用量条 | `GET /api/session/:id/message`（游标分页，web bundle 已用）、`/api/experimental/session/:id/context/usage`、`/api/session/:id/context` | 有 |
| F04 | 流式回合：文本/reasoning/tool 增量、任务计划面板、子任务行 | `GET /api/event` SSE（先订阅后发）、`session.text.delta` 等事件（web bundle 契约） | 有 |
| F05 | Composer：多行输入、slash 命令补全、@文件提及、附件/图片粘贴拖放、排队/steer | `POST /api/session/:id/prompt`（files[] data:/file:）、`/api/command`、`GET /api/fs/find` | 有 |
| F06 | 模型/agent/variant 切换、推理强度、容量重试提示 | `POST /api/session/:id/model`、`/agent`；variant 随 model ref（web bundle 已带） | 有 |
| F07 | 中断/后台化/压缩（手动+省钱自动压缩策略） | `POST …/interrupt`、`/background`、`/compact`；自动策略是前端偏好+到阈值调 compact | 有 |
| F08 | 权限审批卡、question/form 卡、diff 预览审批 | `GET/POST /api/session/:id/permission[/:id/reply]`、`/form[/:id/reply]`、`GET …/diff`（web bundle 已用） | 有 |
| F09 | 会话操作：改名/归档/删除/fork/回退 stage-commit/导出导入/移动工作区 | `PATCH/DELETE /api/session/:id`、`/fork`、`/revert/*`、`/api/experimental/session/:id/export`、`/import`、`/move` | 有 |
| F10 | 历史搜索/导出（全文检索、导出文件） | 导出有（F09）；全文检索无端点 → G06 | 缺口 |
| F11 | SideChat / 群聊（CommandCenter、项目群聊、@成员） | 底层是多 session + swarm board；群聊编排无现成 API → G07（后置阶段） | 缺口 |
| F12 | Goal 目标：设定/续跑/完成判定、plan 续跑 | ococ `/goal` 在 TUI/会话层；web 读写目标状态无端点 → G08 | 缺口 |
| F13 | 通知：回合完成提醒、任务 tab、标题徽标 | 前端 Notification API + `/api/event`；push 订阅有 `/api/experimental/push/*` | 有 |

### B. Relay 中转 / Provider（cxu 本体）

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F14 | Relay 列表/快速创建/编辑/删除、分组（group）全字段、key 轮询池（多行） | cxu 插件 store `~/.config/opencode/cxu.json`（0600）+ sync 热加载进 `/model`；web 需读写端点 → G01 | 缺口（数据/逻辑有，缺 web 端点） |
| F15 | 拉模型、测连接、模型目录/能力、provider 详情 | cxu 插件已有 fetch/test 逻辑（TUI 面板在用）；web 端点 → G01 | 缺口（同上） |
| F16 | 加密分享导入/导出（与原版 cxu 互通）、relay 备份导入/导出、目录导入 | cxu-share 已实现（AES-256-GCM/PBKDF2 互通）；web 端点 → G01 | 缺口（同上） |
| F17 | Gateway 统计：请求日志、用量/账单、图表、健康、重置 | cxu gateway + `/cxu-stats`、`/cxu-requests` 数据在插件内；web 聚合端点 → G02 | 缺口 |
| F18 | 外部 CLI relay 开关（14 CLI on/off/status、setall、restart） | cxu-relay 已实现（TUI）；web 端点 → G01 | 缺口（同上） |
| F19 | Free 模型/免费额度、freebuff 会话、省钱模式 | ococ free 模型走核心 provider；额度查询 `/api/experimental/usage/limits` | 部分（形状联调核对） |
| F20 | Egress 出口/订阅、launch adapters（启动适配/安装/测模型） | 无对应；egress 属 cxu 服务端特性 → G10 后置；launch 安装类不搬（见 §5） | 后置/不搬 |

### C. 工作区：explorer / git / 编辑器

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F21 | 文件浏览器：树/列表、面包屑、最近工作区、工作区选择 | `GET /api/fs/list?path=`、`/api/project`、`/api/location`、`/api/worktree` | 有 |
| F22 | 文件查看/编辑保存、新建/重命名/删除/移动、上传下载、图片/PDF 预览 | 读 `GET /api/fs/read/*`、写 `POST /api/experimental/fs/write`；删/移/建目录无端点 → G03；二进制预览走 file ticket（`server_auth`） | 部分 |
| F23 | 代码编辑器（Monaco 级：高亮/多 tab/脏标记） | 自制轻量编辑器（textarea+自制高亮），不引入 Monaco 资产；保存走 F22 | 有（前端自制，能力降级明列） |
| F24 | Git 面板：status/diff/stage/unstage/commit/branch/checkout/pull/push/fetch/stash/history/show | 读面 `GET /api/vcs`、`/vcs/status`、`/vcs/branch`、`/vcs/diff`、`/vcs/base`；写操作无端点，cxu-git 逻辑在插件内 → G04 | 部分 |
| F25 | Diff 审查视图（回合 diff、文件 diff、行级批注 review turn） | `GET /api/session/:id/diff`、`/api/vcs/diff`；批注回送走 prompt | 有 |
| F26 | Web 预览（dev server 探测、内嵌预览） | `lib/image_web_preview.ml` 容器探测 + serve 同端口；dev-server 探测 → G05 | 部分 |

### D. Terminal / PTY / TUI 嵌入

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F27 | 终端面板：多 tab PTY、resize、剪贴板、图片粘贴、文件拖放、主题 | `POST /api/pty`、`/connect-token`（ticket）、WS `/api/pty/:id/connect`、`PUT/DELETE /api/pty/:id`（web bundle 已用） | 有 |
| F28 | 线程 TUI 视图（把 CLI TUI 嵌进网页、工具栏、回复定位） | PTY 跑 ococ 自身 TUI 即可（F27）；外部 CLI TUI 依赖 cxu-relay 配置 | 部分 |
| F29 | SplitView 分屏（多 pane 会话/终端/文件） | 纯前端布局，pane 内容复用 F03/F21/F27；与 TUI `/cxu-splitview` 偏好是否共享 → G09 | 有（前端） |

### E. Swarm / Agents / Skills

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F30 | Swarm 看板：roster/posts/claim/review/wakeup、池管理、land | swarm 插件 board/pool 逻辑在插件内（TUI 已用）；web 端点 → G07 | 缺口 |
| F31 | Agent 名册编辑、readiness、子 agent 总览网格 | `GET /api/agent[/:id]`；名册编辑写 config `PATCH /api/experimental/config` | 部分（形状联调） |
| F32 | Skills 浏览/作用域/启停、skill 文件查看 | `GET /api/skill`、`/api/experimental/skill/:id/file/*`、`POST /api/experimental/session/:id/skill` | 有 |
| F33 | 插件管理（列表/安装/启停/更新）、app 插件 | `GET /api/plugin`、`/api/plugin/check`、`/update`、`/gui` | 部分（形状联调） |
| F34 | MCP / integration / connector 连接卡与设置 | `/api/mcp`、`/api/integration/*`（key/oauth/external/command 连接流）；cxu connector 目录/网关 → G10 后置 | 部分 |

### F. Settings / Theme / Lang

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F35 | 设置抽屉 20 区（assistant/codex/appearance/layout/notifications/workspace/session/relay/egress/apiTokens/launch/skills/plugins/appplugins/pet/members/gateway/connectors/security/privacy/about） | 逐区映射：config 类 `GET /api/config` + `PATCH /api/experimental/config`；relay/gateway 见 F14/F17；members/security 见 F40/F41；pet/egress/launch 后置或不搬（§5） | 部分 |
| F36 | Theme：主题列表/切换/导入导出/背景媒体、ChatGPT 壳外观 | cxu-theme 逻辑在插件内 + 前端 CSS 变量自制主题；web 端点 → G09 | 缺口（小） |
| F37 | Lang：全局 i18n（参考 12 语种）、语言切换 | cxu 插件 locales 已有 10 语种文案源；web 前端自备文案表，复用 cxu-lang 偏好 → G09 | 部分 |
| F38 | 偏好同步（布局/字号/密度/通知等跨端） | 无端点 → G09（插件偏好 store） | 缺口（小） |
| F39 | Onboarding 引导、setup-guide、CLI 前置检查屏 | 前端自制引导；前置检查读 `/api/info`、`/api/provider` | 有（前端） |

### G. Usage / 观测

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F40 | 用量账单面板、token 日统计、线程用量、定价 | `/api/experimental/usage/limits`、`/api/pricing`、session stats `/api/experimental/session/stats`；gateway 侧见 F17/G02 | 部分 |
| F41 | 系统指标（CPU/内存顶栏徽标）、运行时性能报告 | `GET /cxu-web/api/system/metrics`（cxu SystemMetrics 形状，1Hz 缓存采样）+ 顶栏徽标/hover 面板已恢复（2026-12-29）；运行时性能报告未做 | 部分 |
| F42 | 审计日志 | 无端点 → G11（与 F41 同批，只读） | 缺口（小） |

### H. Auth / Security / 多用户

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F43 | 登录/注册/验证码/2FA TOTP/改密/API tokens | ococ 是单机 serve：`server_auth` Basic `opencode:<password>` + session token + `/auth/connect/:code` 配对 + `/api/pair`；多用户注册/TOTP 不搬（§5），API token 即 serve password/token | 部分（单机口径） |
| F44 | 成员与权限（members/permissions、权限预设） | 权限预设 `/cxu-access` 四档映射 config permission；成员管理不搬（单机） | 部分 |
| F45 | Security 设置：命令黑名单、网络白名单、auto-ban | cxu store 字段已有（group 级）；web 编辑走 G01；savm-safe 独立插件不并入 | 部分 |
| F46 | Legal 同意屏、privacy 设置 | 前端自制静态页（文案自写，不抄原文） | 有（前端） |

### I. PWA / Mobile

| # | 功能 | 映射 | 状态 |
|---|---|---|---|
| F47 | PWA：manifest、service worker、安装提示、离线壳 | ococ `web/` 已有 manifest/sw.js 先例；cxu-web 自带一份（scope `/cxu-web/`） | 有（前端） |
| F48 | Mobile 布局：顶栏/抽屉/触控、窄屏分屏降级 | 纯前端响应式；与 F29 共用布局状态 | 有（前端） |
| F49 | 远程访问：SSH 工作区/远程线程/系统指标、web 容器代理 URL | SSH 工作区（目录/文件/git/终端/metrics）已做（§10.10）；远程线程未做明列；容器代理 URL 复用 `image_web_preview.preview_url`（Cloud Shell/Codespaces 探测） | 部分 |

### J. 其它参考面（逐项交代，不默默丢）

| # | 功能 | 处置 |
|---|---|---|
| F50 | 图片生成/编辑、图片历史 | `/api/experimental/generate/image` 有路由；历史库无 → 后置，形状联调后定 |
| F51 | 语音（voice session/models） | 路由有（`/api/experimental/voice/*`）；后置 |
| F52 | 自动化/定时任务（automation、taskScheduler） | 路由有（`/api/experimental/automation/*`）；后置，形状联调 |
| F53 | Artifacts/blob/space 同步 | 路由有（experimental）；后置 |
| F54 | Jev 决策、setting-assistant（设置助手对话） | jev 不抄（用户既定，核心 classify 已有）；设置助手 = 普通 session + 前端入口，可做（前端） |
| F55 | Pet 宠物/Three 背景场景 | 不搬（装饰性、资产依赖）；主题背景用 CSS 自制（F36） |
| F56 | 官方账号登录（OfficialOpenAiLogin）、CLI 版本切换/更新、codex 桌面注入 | 不搬（外部 CLI/账号体系）；ococ 自身版本信息读 `/api/info` |
| F57 | SA VM 工具状态/技能页 | savmtool 独立插件；web 只读状态后置（G10 同批评估） |

合计 **57 项**：有 20、部分 15、缺口 13（F10/F11/F12/F14–F18/F30/F36/F38/
F41/F42，归并为 §3 的 G01–G11）、后置/不搬 9（F20、F50–F57；另 F43
多用户部分、F44 成员部分、F49 SSH 部分在「部分」内明列不搬）。

## 2. 既有后端契约（前端直连面，勿重造）

- 会话全家：`/api/session` CRUD + message 分页 + prompt/interrupt/compact/
  fork/revert/diff/model/agent/permission/form（`web/assets/app.js` 头部契约
  已实证子集，`lib/web_bundle.ml` 为其嵌入版）。
- 实时：`GET /api/event` SSE，先订阅后 prompt，回合以
  `session.execution.succeeded|failed|interrupted` 收尾再读回历史。
- 目录：`/api/model`、`/api/model/default`、`/api/agent`、`/api/command`、
  `/api/skill`、`/api/provider`、`/api/project`、`/api/location`、`/api/info`。
- 文件：`/api/fs/list|find|read/*`、写 `/api/experimental/fs/write`。
- 终端：`/api/pty` + connect-token ticket + WS connect（帧格式见 web bundle）。
- 配置：`GET /api/config`（entry 数组）、`PATCH /api/experimental/config`、
  `/api/config/shell`；凭据 `/api/credential`、连接 `/api/integration/*`。
- VCS 读面：`/api/vcs[/status|/branch|/diff|/base]`、`/api/worktree`。
- 鉴权：Basic `opencode:<password>`、session token（HMAC，`server_auth.ml`）、
  `#pair=` → `GET /auth/connect/:code`、file ticket（路径作用域，1h）。
- cxu 插件既有：store `cxu.json`（0600、flock、key 只显 masked）、sync 热加载、
  gateway（跨协议翻译 + 统计数据）、cxu-git/explorer/theme/lang/access/relay
  全部逻辑在插件 OCaml 内——web 只是给它们开 HTTP 面，不重写逻辑。
- swarm 插件既有：pool/board/wakeup/claim/land 逻辑与 TUI 看板——同上。

注意：`lib/protocol.ml` 是路由表（217 条），不等于每条 handler 形状都已
web 联调实证；§4 每阶段联调时逐项验形状，形状不符按真缺口登记，不在前端
打补丁绕。

## 3. 真缺口端点（插件内 OCaml 补，全部挂 `/cxu-web/api/*`）

原则：只补 ococ 没有的；能复用 cxu/swarm 插件逻辑的直接调其 common 模块
或同 store，不复制逻辑；key 永不回显明文（masked，照 cxu 既有口径）；
写操作走既有 flock/store 路径。

| # | 端点组 | 内容 | 复用 |
|---|---|---|---|
| G01 | `relay/*` | provider/group CRUD、key 池、fetch-models、test、share 导入导出、backup、relay-cli 开关 | `plugins/cxu/cxu_common.ml` store/sync/share/relay 逻辑 |
| G02 | `gateway/*` | 统计聚合、请求日志分页、健康、重置 | cxu gateway 既有数据 |
| G03 | `fs/*` | 建目录/重命名/删除/移动、上传（分片或单发上限明示） | 路径校验照 `/api/fs/*` 口径（工作区内、拒绝逃逸） |
| G04 | `git/*` | stage/unstage/commit/branch/checkout/pull/push/fetch/stash/history/show | `plugins/cxu/cxu_git_common.ml` |
| G05 | `preview/*` | dev-server 端口探测、预览 URL 生成 | `image_web_preview.preview_url` + 本地端口探测 |
| G06 | `search/*` | 会话全文检索（标题+消息，分页） | 读 session 存储只读查询 |
| G07 | `swarm/*` + `groupchat/*` | 看板读写、池操作、群聊编排 | `plugins/swarm/swarm_common.ml` |
| G08 | `goal/*` | 目标读写/续跑状态 | 与 TUI `/goal` 同一份状态 |
| G09 | `prefs/*` | 主题/lang/布局/置顶分组等偏好 store（与 cxu-theme/lang 同源） | `cxu_theme_common`/`cxu_lang_common` |
| G10 | 后置组 | connector 目录、egress、savm 状态只读 | 评估后定，不进核心阶段 |
| G11 | `sys/*` | 系统指标采样已落地（`lib/host_metrics.ml`，Linux/WSL /proc，1Hz 缓存，无常驻线程）；审计日志只读未做 | 部分 |

## 4. 架构

```
plugins/cxu-web/                 独立插件包（照 cxu/swarm 包形态）
  README.md                      安装/激活/禁用/卸载
  build.sh / package.sh          Actions 构建，产物随插件包
  tui.ml                         /cxu-web on|off|status|url（TUI 内面板）
  server.ml                      插件 server 段：注册路由 + 缺口端点
  cxu_web_common.ml              偏好 store、token、URL 生成
  frontend/                      自制前端源码（单文件构建产物内嵌）
    index.html                   单文件（HTML+CSS+JS 内联，无外链）
    manifest.webmanifest / sw.js PWA（scope /cxu-web/）
```

- **命令面**：`/cxu-web on|off|status|url`。`on` 启用路由并在面板显示 URL
  （含配对方式）；`off` 注销路由、撤销 token，serve 其余行为零变化；
  `status` 显示开关/端口/容器代理 URL；`url` 只回显当前 URL。
- **路由**：serve 同端口挂 `/cxu-web/`（静态单文件）与 `/cxu-web/api/*`
  （§3 缺口端点）。不新开端口、不起第二服务；原版 Web UI（`/`）与
  `/api/*` 完全不动。挂载点照 `http_server.web_ui_response` 既有分发
  （`/image-preview/` 先例），插件未启用时该路径 404。
- **前端**：自制单文件，无框架运行时下载、无第三方资产；状态走
  `/api/event` SSE + REST，与既有 web bundle 同契约。体积目标与既有
  bundle 同量级（数十 KB 级，功能面大则分包懒加载面板代码，仍同源内嵌）。
  Monaco/Three 等重资产不引入（F23/F55 降级明列）。
- **鉴权**：默认 loopback（serve 既有 `127.0.0.1` 绑定口径）；非 loopback
  必须带 serve password（Basic/session token，复用 `server_auth`）或
  `/cxu-web on` 生成的一次性配对码（照 `#pair=` → `/auth/connect/:code`
  形态，token 只存 hash、可撤销、off 即失效）。缺口端点与静态资源同鉴权，
  不开匿名面。key 类数据 masked（G01）。
- **容器代理 URL**：复用 `lib/image_web_preview.ml` 探测
  （Cloud Shell `https://<port>-<WEB_HOST>`、Codespaces
  `https://<name>-<port>.<domain>`；端口 2000–65000 约束照旧），
  `/cxu-web url` 与面板直接给出可点 URL；Gitpod/未知容器回退 loopback
  并明示。
- **懒加载**：插件 server 段在首帧后加载（照既有插件规矩），`on` 之前
  不注册路由、不采样、不起线程；lite 无插件宿主即无此功能（明示）。
- **i18n/theme**：文案表自备、语种对齐 cxu locales 已有 10 种起步；
  主题 CSS 变量自制，与 cxu-theme 偏好同源（G09），不废系统 `/theme`。

## 5. 不搬 / 后置（明列，等用户裁定可改）

- 多用户注册/验证码/TOTP/成员管理（F43/F44）：ococ 单机 serve 口径，
  用 password+配对替代；要多用户须用户另令。
- SSH 工作区/远程线程全家桶（F49）、egress（F20）、connector 目录（F34
  后半）、launch 安装类（F20/F56）、官方账号登录/CLI 更新（F56）：
  依赖外部运行时或与定位冲突，后置评估（G10）。
- Pet/Three 装饰（F55）、Monaco 本体（F23）：资产不复制，自制降级。
- 图片历史/语音/自动化/artifacts（F50–F53）：路由在、形状未联调，后置阶段。

## 6. 分阶段勾选表（核心面先行）

### 阶段 0：骨架
- [ ] `plugins/cxu-web` 包形态 + `/cxu-web on|off|status|url` TUI 面板
- [ ] serve 同端口 `/cxu-web/` 路由挂载（off 时 404、原版面零变化）
- [ ] loopback/token/配对鉴权 + 容器代理 URL 显示
- [ ] 前端单文件壳：布局/主题变量/i18n 骨架/PWA manifest+sw
- [ ] 真流程 pty 验：on→开 URL→off→404、旧 HOME、首帧不被拖慢

### 阶段 1：核心对话面（F01–F09、F13、F29、F48）
- [ ] 会话列表/新建/切换/改名/归档/删除/fork/回退/导出
- [ ] 瀑布流 + SSE 流式 + 工具/reasoning 行 + 上下文用量
- [ ] Composer：slash/@提及/附件/排队、模型/agent/variant 切换
- [ ] 权限/form 审批卡、中断/压缩、通知、移动布局、分屏
- [ ] 真流程：建会话→真推理一回合→工具调用→审批→中断→重启续聊

### 阶段 2：工作区面（F21–F28）
- [ ] explorer + 文件查看/编辑（G03）+ 图片/PDF 预览
- [ ] git 读面 + 写面（G04）、diff 审查
- [ ] terminal 多 tab PTY、线程 TUI 嵌入、web 预览（G05）

### 阶段 3：cxu 本体面（F14–F19、F35–F38、F40、F45）
- [ ] relay/provider/group/key 全表单（G01）+ fetch/test + 分享/备份
- [ ] gateway 统计/请求日志（G02）、外部 CLI relay 开关
- [ ] settings 抽屉逐区、theme/lang/偏好（G09）、用量面板
- [ ] 真流程：建 relay→加分组→加 key→拉模型→网页选模型真推理→编辑→重启

### 阶段 4：协作面（F10–F12、F30–F34、F41–F42）
- [ ] 历史全文检索（G06）、goal（G08）
- [ ] swarm 看板/池操作、群聊（G07）
- [ ] agents/skills/plugins/MCP 面板形状联调、系统指标/审计（G11）

### 阶段 5：后置评估（F20、F34 后半、F50–F53、F57、G10）
- [ ] connector/egress/savm 只读、图片/语音/自动化/artifacts 形状联调后逐项定去留
- [ ] 不搬清单（§5）复核，等用户裁定

每阶段完成标准照既有规矩：真流程走完（含空/异常状态）、未对齐明列、
不宣称完成；发包走 Actions、Linux x64 小包口径照旧。

## 7. 范围裁剪（用户 2026-12-28 20:17 CST）

「暂时去掉多余的功能，我们后端没有实现的功能」——前端只搬 ococ
后端已实现的功能面；后端没有的 cxu web 功能暂时去掉，不做假按钮/
占位，后端补齐后再加。首版前端实际调用面仅：/api/session（列表/
新建/历史/prompt/interrupt/compact/model/agent）、/api/model、
/api/agent、/api/event、/api/fs/list|find|read、/api/pty（终端，
见下）、/api/config、
/api/info，以及本节已落地的真缺口端点 /cxu-web/api/relay（只读、
key 已剥离）、/cxu-web/api/git/status|diff（只读）、
/cxu-web/api/settings、/cxu-web/api/status。

安全口径（2026-12-29 复扫 P1 修复）：relay 只读视图递归剥离一切
凭据形状字段（字段名归一化后按精确名+模式匹配：apiKey/key/keys、
accessToken/refreshToken 等 …token、client_secret 等含 secret、
keyValue、password、authorization、cookie、credential、privateKey、
auth/credentials 容器整段丢弃；keyMode/authType/credentialMode/
maxTokens 等元数据保留），只留 hasKey 标记，持 serve 密码也拿不到
relay 凭据明文。settings 写入做类型校验（enabled/splitview/
rightPanel 须 bool，theme/lang/tab 须 ≤64 字符字符串，port 须
1–65535 整数，body 须 JSON 对象），非法整写 400 不落盘；已落盘的
坏 enabled 值进入 recovery 态（shell 与其它 api 仍 404，仅
status/settings 在 serve auth 后可达，status 报
enabled:false/recovery:true），POST 合法值即修复并清掉坏字段；
enabled:false 或缺失仍是零存在全 404，web 面不能自开。

暂时去掉（后端未实现，前端无入口）：relay 写操作（建/改/删分组、
key 池、fetch/test、分享导入导出、外部 CLI 开关）、gateway 统计/
请求日志、fs 写操作（建/删/移/上传/编辑保存）、git 写面
（stage/commit/push/pull/branch）、dev 预览探测、历史全文检索、
swarm 看板/群聊网页面、goal 网页面、connector/egress/savm 网页面、
审计、多用户/TOTP/成员、SSH、Pet/Three/Monaco 本体。
§3 的 G01–G11 除已落地的只读子集外全部后置，
等后端逐项实现后再恢复前端入口。

terminal PTY 网页面已补（2026-12-28，后端 /api/pty 本已实现）：
右侧工作区「终端」tab 真功能——新建 PTY、connect-token ticket +
WS 连接、ANSI SGR 颜色/清屏/擦行/CR 覆写渲染、键盘（含方向/
功能键/Ctrl/Alt/Shift+Tab）与粘贴输入、容器 resize 同步 PUT、
关闭 DELETE、断线/错误/空状态明示；切 tab 不杀 shell（模块级
会话保持）。
终端多标签已补（2026-12-28）：新建/切换/关闭多个独立 PTY
会话标签，每标签独立会话/输出缓冲/状态（启动中/已连接/断开/
错误）/cursor/尺寸/滚动位置，切换不丢输出、后台标签继续缓冲
不串话；关标签只关自己 socket 并 DELETE 自己会话，关最后一个
回空状态，启动中关标签会 DELETE 已建会话不泄漏；新建失败只
该标签进错误态（可同标签重试），不影响已有标签；标签标题=
序号 + 后端返回的 cwd 基名（无则 command 基名，再无则仅序号，
不编造），序号不复用；zh/en 文案。纯逻辑状态机在
web-src/src/lib/terminal.js（createTermTabs 等）带单测。
终端 alt-screen + 宽字符已补（2026-12-28）：DECSET/DECRST
1049（保存光标+切 alt 清屏/退出恢复主缓冲+光标+滚动位置）、
1047（切 alt 清屏/退出清 alt）、47（切 alt 不保存光标、alt
内容跨切换保留）、1048 保存/恢复光标+样式，xterm 语义；每
标签独立 alt 缓冲，alt 内清屏/擦行/CR/SGR/滚动区（DECSTBM）/
LF 屏内滚动照常，resize 同步 alt 与主缓冲，重复进入/未进入
退出等畸形序列不丢主缓冲。宽字符：
EastAsianWidth W/F 与常见 emoji 2 列、组合/零宽/VS/肤色/ZWJ
序列 0 列（自写紧凑范围表、无新依赖，Ambiguous 按 1 列），
自动换行不劈宽字符（行尾剩 1 列整字换行留空），覆写/擦除
宽字双半同清。
终端 DSR/DA 查询应答已补（2026-12-28）：PTY 程序发查询不再
超时降级，应答经同一 WS 输入通道按标签回写、不污染屏幕/
光标/滚动。覆盖 xterm ctlseqs 语义：DSR 5n/6n CPR（主缓冲
屏相对、alt 用 alt 光标、wrap-pending 报末列）、DEC 私有
DSR ?6 DECXCPR/?15 打印机未就绪/?25 UDK/?26 键盘/?53/?55
无 locator/?56/?62 宏空间无/?63 校验和（带请求 id）/?75
数据完整性/?85 非多会话；DA1 只声明真支持的 VT220+ANSI
色（?62;22，不虚报 sixel/打印机/ReGIS/UDK）、DA2、DA3
DCS unit-id、DECID；DECRQM/DECRPM 状态与真实模式一致
（1049/1047/47 alt、25 光标显隐含真渲染、1 应用光标键、
66 应用小键盘、67 退格、1004 focus 事件、2004 bracketed
paste、5 反色、7 autowrap、ANSI 4 插入模式/20 LNM 均真
实现并跟踪，6 origin mode 见下），已知未实现模式答 4
permanently reset（132 列/Tek/2026 等，鼠标见下段）、未知答 0、恒定生效答
3；XTWINOPS 11t/18t/19t/20t/21t（标题/图标真跟踪）、
14t/16t 像素尺寸仅在组件实测 cell 像素后答、XTVERSION、
DECREQTPARM、OSC 10/11/12 颜色与 OSC 4 调色板查询/设置
（默认色与 CSS 一致、回复镜像 BEL/ST 终止符）；XTSAVE/
XTRESTORE、DECSCUSR 光标样式、DECSTR 软复位。分片到达的
查询（跨 chunk，含 OSC）正确应答，畸形/未知查询不答不乱
答，应答队列有界。未答明列 §8。
终端主缓冲 resize reflow 已补（2026-12-28）：xterm 语义——
自动换行续接行带 wrapped 标记（BufferLine.isWrapped 同义），
列宽变化时主缓冲（含 scrollback）逻辑行按新宽重折：变窄拆
行、变宽并回，显式 LF/CR 行永不合并；宽字符不劈（行尾剩
1 列 pad 空格填充，旧 pad 重折时丢弃不变成真空格），SGR
样式随 cell 走，光标/保存光标按逻辑行内偏移映射、wrap-
pending 落新右边缘时保留，scrollTop 按行数比例缩放，
scrollback 2000 行上限仍生效（超限丢最旧行）。alt 缓冲不
reflow（xterm 同），仍 pad/截断，alt 期间 resize 时其下主
缓冲照常 reflow、退出即见新折行。擦除整行/覆写续行首列/
IL/DL/滚动区移行使续行前驱变化时清除 wrapped 标记（内容
保留、变独立逻辑行）；多标签各自独立 reflow；1 列/超大
尺寸钳制不崩。
终端 origin mode（DECOM ?6）已补（2026-12-29，划掉残留
「origin mode 未模拟」）：xterm 语义——置位/复位与 DECSTBM
均 home 光标（置位到滚动区左上、复位到屏左上）；CUP/HVP/
VPA 地址区相对、CUU/CUD/CNL/CPL 钳制不出区，CPR/DECXCPR
区相对回报，DECRQM ?6 答真实状态（1/2，不再答 4）；
主缓冲 LF/RI/IL/DL/SU/SD 在区内滚动（顶锚区滚动行进
scrollback、区下行保屏位，子区滚出行丢弃同 xterm），alt
同理走既有区滚动；DECSC/DECRC 保存恢复 origin+autowrap，
main/alt 各自保存 origin 与区随切换恢复，DECSTR 清除，
resize 钳制区与光标。
终端左右边距（DECLRMM ?69 / DECSLRM）已补（2026-12-29，
划掉残留「左右边距（?69）未模拟」）：xterm 语义——?69
置位/复位与 DECSLRM 均 home（origin 置位到滚动区左上+
左-margin，复位/无 origin 到屏左上，同 DECOM 口径），
?69 复位恢复全宽边距，DECRQM ?69 答真实状态（1/2，
不再答 4）；CSI Pl;Pr s 仅 ?69 置位时是 DECSLRM（缺省
Pl=1/Pr=屏宽、钳制到屏内、Pl>=Pr 非法整序忽略边距与
光标不变），?69 未置位时同序列是 SCOSC 保存光标不误
吞；origin 下 CUP/HVP/CHA/HPA 列相对左-margin 并钳制
不出边距、CPR/DECXCPR 列相对左-margin（pending 报右-
margin），无 origin 时绝对定位可到边距外、CPR 绝对列；
CUF/HT 边距内停右-margin、边距外右侧可到屏边、左侧
可进入但不越右-margin，CUB/BS 对称停左-margin，CR/
NEL/CNL/CPL 边距内回左-margin、边距外回第 1 列；自动
换行在右-margin 折回左-margin（边距外打印在屏边折回
第 1 列，宽字不劈右-margin、autowrap 关时停右-margin
覆写），续行 wrapped 标记正确、左-margin 前导 pad 在
reflow 时丢弃不注入空格；LF/IND/NEL/RI/SU/SD 与上下
滚动区组合时只滚边距列、边距外列保屏位（alt、主缓冲
origin、主缓冲可见区底/子区均然，滚出边距段丢弃不进
scrollback 同 xterm，边距外光标 LF/RI 不滚区只移行），
IL/DL 边距内只移边距列、边距外光标无-op 且生效时光标
回左-margin（无边距回第 1 列），ICH/DCH/插入模式边距
内只移边距列、边距外光标无-op（xterm InsertChar/
DeleteChar 早退），ECH/EL/ED 不受边距影响整段擦除到
屏边/整行（同 xterm ClearRight/ClearInLine2）；DECSC/
DECRC 保存恢复边距+?69，main/alt 各自保存随切换恢复
（47 保留 alt 边距），XTSAVE/XTRESTORE ?69 存模式+
边距值（见本节末 XTRESTORE ?69 段），
DECSTR/RIS 清除，resize 钳制边距与光标、右-margin
pending 跨变宽保留。残留：reflow 仍按整行逻辑行（同行边距
外内容会并入逻辑行），浏览器真机未验。
终端 tab stops 已补（2026-12-29）：HT 按真停靠集前进
（默认每 8 列、0-based 8/16/…，第 1 列无默认停靠、CBT
下限同为第 1 列；无后续停靠落右边界），HTS（ESC H）在
光标列设停靠，TBC（CSI g/0g 清光标列、CSI 3g 全清，
其他参数/多参数/私有前缀整序忽略不乱清），CHT（CSI
Ps I）/CBT（CSI Ps Z）跳 Ps 个停靠（缺省 1、0 按 1、
超大计数钳制不挂）。边距口径与 CUF/CUB/HT 旧语义一致：
前跳光标在右-margin 或其左侧停右-margin、右侧边距外
可用边距外停靠到屏边，后跳光标在左-margin 或其右侧
下限左-margin、左侧边距外下限第 1 列；origin 下同
界。wrap-pending 按显示列（右-margin/屏边）动作并清
pending（BS/CUB 口径），HTS/TBC 设/清该显示列。停靠
集 per-buffer（核实 xterm.js：Buffer.tabs 为 buffer
级、BufferSet 两 buffer 各一份）：main/alt 各自保存随
切换恢复，fresh alt（1049/1047）默认停靠同 margins/
region 口径，47 保留 alt 停靠；DECSC/DECRC 不保存
停靠，DECSTR/RIS 复位默认（DECSTR 只动活动 buffer）。
resize 照 xterm.js BufferSet.resize 调
setupTabStops(newCols) 两 buffer：从新宽前最后一个停
靠（anchor，无则第 1 列）起每 8 列补齐——变宽补默认
停靠进新空间，也会复活被清停靠/延续自定义 anchor 间
距（xterm.js 同行为，测试钉住）；超出新宽的停靠保留、
变宽回来可用。rows-only resize 当时不补齐的明示
偏差已消除（见本节末 rows-only 补齐段）；tabStopWidth
固定 8 无配置项；
浏览器真机未验。web-src 测试 507 项（+84），bundle
310,535B 重建两次字节一致，serve 真起（127.0.0.1:
4241、隔离 HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204。
终端 DECRQSS/XTGETTCAP 查询应答已补（2026-12-29，划掉
残留「查询未答：DECRQSS/XTGETTCAP」）：xterm ctlseqs
语义，应答走既有有界 reply 队列同一 WS 输入通道按标签
回写，不污染屏幕/光标/wrap-pending/滚动，DCS 分片到达
（含 ST 分片、任意切分点）正确应答，畸形/未知/超长
有界不乱答不崩，其他 DCS（UDK/XTSETTCAP 等）照旧吞。
DECRQSS（DCS $ q Pt ST）只答真跟踪状态：m SGR（0 起
+ bold/dim/italic/underline + fg/bg，颜色按设置形态回报
31/91/38;5;n/38;2;r;g;b——内部新增 sgrFg/sgrBg 记录
设置形态，等值于调色板的真彩不降格成索引，DECSC/DECRC
保存恢复、DECSTR/RIS 清除；blink/inverse/invisible/
strike/下划线样式与颜色等未实现属性永不出现在回报，
探针程序据此知未生效）、r DECSTBM 滚动区、s DECSLRM
左右边距（均 per-buffer、alt 切换随状态走）、SP q
DECSCUSR 光标样式；其余 ctlseqs Pt（" q DECSCA 保护
属性未跟踪、" p DECSCL 不可设、t DECSLPP、$ | DECSCPP、
$ } DECSASD、$ ~ DECSSDT、) { DECSTGLT、* x DECSACE、
* | DECSNLS）与未知/畸形 Pt 一律答无效 DCS 0 $ r ST
（现行 ctlseqs 口径，无效应答不回显 Pt）。XTGETTCAP
（DCS + q Pt ST，hex 名分号分隔）能力表只放真支持且与
既有声明一致的：TN/name=xterm-256color（与 PTY 后端
TERM 一致）、Co/colors=256、RGB=8/8/8 与布尔 Tc（真彩
SGR 真渲染；DA1 仍只声明 ?62;22 ANSI 色不虚报），混合
查询只回真支持项、全不支持/空/畸形 hex 答 DCS 0 + r
ST，名字大小写敏感（co 是列数不答），单名/名数有界
（≤64 名、每名 ≤64 字符，畸形条目跳过）；不报 Ms
（OSC 52 写入为异步权限/焦点门控的尽力而为、查询未答，
见下段）、Smulx/Setulc（下划线样式/颜色未
实现）、Sync（2026 DECRQM 答 4）、pairs（fg/bg 组合
无 pair 上限）、键/尺寸能力（不在 ctlseqs XTGETTCAP
范围，尺寸走 XTWINOPS 18t）。web-src 测试 602 项
（+95，红探针先行 9/9 无应答转绿），bundle 312,725B
重建两次字节一致（sha256 e1956915…），serve 真起
（127.0.0.1:4243、隔离 HOME、密码鉴权）shell 与
bundle 字节一致、/cxu-web/api/status 与 /api/pty 无
token 401、basic status 200、PTY create running、
DELETE 204。残留：DECSCA/DECSCL 等上列 Pt 答无效、
OSC 52 查询/kitty 键盘仍未答（§8，OSC 52 写入与
鼠标已补见下段）、浏览器真机未验。
终端 OSC 52 剪贴板写入已补（2026-12-29，红探针先行：
写入被吞、无队列/回调）：xterm ctlseqs 语义
OSC 52 ; Pc ; Pd ST/BEL。Pc 选择参数 c 剪贴板/p 主/
q 次/s select/0-7 cut buffer，空 Pc 现行 ctlseqs 为
cs0（可配置主/剪贴板选择+cut-buffer 0）；浏览器只有
一个剪贴板，空 Pc 或含任一 c/p/q/s 写系统剪贴板
（p/q/s 塌缩到它），只命名 cut buffer 或无已知选择
不写（cut buffer 不存在、不静默重定向），未知 Pc
字符照 xterm 忽略。Pd 为严格 RFC4648 base64（标准
字母表、padding 可省）解码 UTF-8（无效字节 U+FFFD）
入有界队列，组件按序 navigator.clipboard.writeText
异步写入，失败静默 catch 不崩不阻塞渲染，clipboard
API 不存在（非安全上下文）降级无操作；Pd 为 ? 是
查询，绝不答、绝不读剪贴板回传 PTY（浏览器 API
异步且权限门控，回传剪贴板内容正是 OSC 52 查询
的泄漏面）；Pd 空或非 base64 照 ctlseqs 清空选择
（入队空写），无 Pc;Pd 形态的畸形序忽略不清空。
Pd 上限 1,048,576 base64 字符（约 768KiB 解码），
超限整条丢弃不部分写、不当清空；队列上限 4Mi 字符
防单 chunk 刷屏（清空恒入队）。跨 chunk 分割（含 ST
分割、任意切分点）正确，超长字符串（OSC 52 超上限
或其他字符串超 64KiB）丢弃到终止符为止，payload
不上屏（此前只丢当 chunk、后续 payload 会打印，
一并修）；不影响屏幕/光标/wrap-pending/SGR，RIS
保留已入队写入，其他 OSC 不回归。XTGETTCAP 仍不报
Ms：写入经权限/焦点门控的异步浏览器剪贴板、尽力
而为且查询不答，能力无法一致兑现，不虚报。
web-src 测试 650 项（+48），bundle 314,292B 重建
两次字节一致（sha256 24e761d4…），serve 真起
（127.0.0.1:4245、隔离 HOME、密码鉴权）shell 与
bundle 字节一致、/cxu-web/api/status 与 /api/pty 无
token 401、basic status 200、PTY create running、
DELETE 204。残留：OSC 52 查询仍不答（理由如上）、
浏览器真机剪贴板权限/焦点未验、kitty 键盘仍未答
（§8，鼠标已补见下段）。
终端鼠标模式真模拟已补（2026-12-29，红探针先行：
?1000;1006 设置被吞、DECRQM 全答 4、无编码器）：
xterm ctlseqs 语义，跟踪 ?1000（只 press/release）/
?1002（加按钮按下时拖动 motion）/?1003（全部
motion，无按钮 motion 按钮码 3+32）+ ?1006 SGR
编码。模式终端全局、非 per-buffer（alt 进出保留），
DECSC 不保存，DECSTR/RIS 复位，DECSET/DECRST 单个
与组合参数、跨 chunk 切分、XTSAVE/XTRESTORE 往返
均可；DECRQM ?1000/1002/1003/1006 如实答 1/2，
?1005（UTF-8）/1015（urxvt）/1016（SGR 像素）仍
未实现答 4 明列 §8；1006 单独开无跟踪不产生报告。
纯编码/门控 helper（encodeMouse/createMouseGate）
单测：wheel 上/下 64/65、横向左/右 66/67（组件
deltaX 可给）、修饰键 shift+4/meta(Alt)+8/ctrl+16、
motion 位 +32 按钮码保留；SGR 编码 CSI < Cb;Cx;Cy
M、release 用 m 且保留按钮码；无 1006 时 X10 编码
CSI M 三字节各 +32、release 按钮码 3、坐标钳制
1..223；坐标 1-based。组件接线：终端面 pointerdown/
up/move + 非 passive wheel 监听，模式开时按 cell
尺寸（实测 charPx/linePx + padding/border）换算
坐标钳制到网格、编码经既有 PTY websocket 发送；
Shift 按住不报告、留浏览器文本选区/右键菜单
（xterm 惯例；但已报告 press 的 release 恒发出，
防程序以为按钮还按着），touch 指针不报告保留
滚动/选区，Ctrl+wheel 留浏览器缩放，右键菜单
跟踪时抑制；拖动 pointer capture 出界仍报，
motion 同格同按钮同修饰键去重有界不刷 PTY；
模式关时全部 handler 惰性，click-to-focus/选区/
粘贴/拖放/滚动/重连零回归。web-src 测试 711 项
（+61），bundle 318,015B 重建两次字节一致
（sha256 6a714395…），serve 真起（127.0.0.1:4247、
隔离 HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204。
残留：?1005/1015/1016 编码未实现（DECRQM 答 4）、
kitty 键盘/OSC 52 查询仍未答、浏览器真机鼠标
（拖动/滚轮/选区旁路手势）未验（§8，?1007
alternate scroll 已补见下段）。
终端 alternate scroll 真模拟已补（2026-12-29，红
探针先行：?1007 设置被吞、DECRQM 答 4、滚轮不转
光标键）：xterm ctlseqs 语义，?1007 Enable Alternate
Scroll Mode（alternateScroll 资源，默认关）。模式
终端全局、非 per-buffer（alt 进出保留、仅 alt 内
生效），DECSC 不保存，DECSTR/RIS 复位（与鼠标模式
同口径），DECSET/DECRST 单个与组合参数、跨 chunk
切分、XTSAVE/XTRESTORE 往返均可；DECRQM ?1007
如实答 1/2（此前恒答 4），?1005/1015/1016 仍答 4。
行为：alt 缓冲且 ?1007 开且无鼠标跟踪时，滚轮上/
下转光标上/下键经既有 PTY websocket 发出、不滚
scrollback；鼠标跟踪 ?1000/1002/1003 任一开时滚轮
仍走鼠标报告（跟踪优先于 ?1007），?1006 编码单独
开不接管滚轮；主缓冲或 ?1007 关时滚轮与现状一致
（原生滚动，handler 惰性）。合成键随 DECCKM ?1 与
真方向键同形：常态 CSI A/B、应用光标键 SS3 A/B。
纯门控/换算 helper（alternateScrollActive/
createAlternateScrollGate）单测：确定性换算——
delta 先归一像素（deltaMode 0 像素原值、1 行×实测
linePx、2 页×linePx×screenRows，linePx 不可用回退
16），带符号累积、整行（向零截断）每行一键、余数
结转下个事件（反向先抵余数，触控板小 delta 不被
舍掉也不放大），单事件至多 100 键、超出丢弃不积
压刷 PTY；横向滚轮不转换；非 alt/?1007 关/跟踪接
管时到达的滚轮清余数，换标签/Shift/Ctrl 旁路亦清。
组件接线最小改动既有非 passive wheel 监听：跟踪
优先、否则 ?1007 门控，生效时即使子行 delta 未发
键也 preventDefault 消费手势（scrollback 不在程序
下移动），Ctrl+wheel 仍浏览器缩放、Shift+wheel 仍
原生滚动/选区旁路。web-src 测试 759 项（+48），
bundle 319,005B 重建两次字节一致（sha256
06ef188f…），serve 真起（127.0.0.1:4249、隔离
HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204。残留：
?1005/1015/1016 编码未实现（DECRQM 答 4）、kitty
键盘/OSC 52 查询仍未答、浏览器真机滚轮（触控板
deltaMode/linePx 实测手感、Shift/Ctrl 旁路）未验
（§8）。
终端鼠标编码 ?1005/?1015/?1016 真模拟已补
（2026-12-29，红探针先行：三模式设置被吞、DECRQM
恒答 4、编码回退 X10）：xterm ctlseqs「Extended
coordinates」语义，在既有 encodeMouse/
createMouseGate 上扩展。?1005 UTF-8：CSI M 后
Cb/Cx/Cy 各 +32 以 UTF-8 码点编码（Cb 亦然），
release 按钮码 3，坐标钳制 1..2015（2015+32=
2047 两字节上限，<95 与 X10 字节相同）；?1015
urxvt：CSI Cb;Cx;Cy M 十进制、Cb 含 +32（release
35）、final 恒 M、坐标钳制 ≥1 无上限；?1016 SGR
像素：同 ?1006 形态 CSI < Cb;Px;Py M/m、release
m 保留按钮码，Px/Py 为与 cell 同原点（border+
padding 已减）的 1-based 像素（xterm 像素从 1
数），钳制 ≥1 且组件侧钳到网格像素范围，缺 px
时回退 cell 原点像素（cellPx）再回退 cell 坐标。
三编码与 ?1006 同口径：终端全局（alt 进出保留）、
DECSC 不存、DECSTR/RIS 复位、DECSET/DECRST 单个
与组合、跨 chunk 切分、XTSAVE/XTRESTORE 往返；
DECRQM ?1005/1015/1016 如实答 1/2（此前恒答
4）；编码单独置位无跟踪不报告（同 ?1006），
?1007 交互不回归（跟踪优先，编码单独不接管
滚轮）。多编码同置优先级 1016>1006>1015>1005>
X10：ctlseqs 明言 protocol encoding 互斥、xterm
单槽 last-set-wins；此处标志沿既有跟踪并集口径
独立（DECRQM/XTSAVE 逐标志如实），编码时按
优先级选一——1006>1015>1005 与独立标志终端
（Konsole/VTE）一致，1016 为 ?1006 像素超集置
其上（程序同开 1006+1016 期望像素）。motion
去重随编码：cell 编码按格、?1016 按像素（同格
新像素仍报、同像素丢弃），gate 以编码串去重
天然如此，pointermove 不刷 PTY。组件接线：
mouseCell 与 wheel 监听同传 px/py。web-src 测试
824 项（+65），bundle 319,962B 重建两次字节一致
（sha256 1b6acf74…），serve 真起（127.0.0.1:4251、
隔离 HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204。
残留：kitty 键盘/OSC 52 查询仍未答、浏览器真机
鼠标（像素坐标手感、拖动/滚轮/选区旁路）未验
（§8）。
终端鼠标编码互斥修正（2026-12-29，红探针先行
4/4 红：?1016 后置 ?1005 仍报像素、?1006 后置
?1015 仍报 SGR、关当前编码回退次选、DECRQM 两
编码同答 1）：上段「多编码同置优先级
1016>1006>1015>1005」与 ctlseqs 互斥语义不符，
改为 xterm 单槽 last-set-wins——置一编码清其余
三（组合序列内按参数序，后者胜；程序先开 ?1006
再开 ?1016 得像素、反序得 SGR cell，?1006 本身
行为不变），关当前编码回 X10/normal 不复活更早
编码，关非当前编码无操作，DECRQM 只答当前编码
1、其余 2（不再答 4 亦不双答 1）；XTSAVE/
XTRESTORE 经同一互斥路径（恢复 ?1015 清 ?1006）。
?1005 UTF-8/?1015 urxvt/?1016 像素的编码形、释放
码、滚轮 64–67、修饰键位、motion 去重、Shift
旁路均不变。web-src 测试 1463 项（基线 1459，
净 +4：优先级用例改互斥用例并新增），bundle
348,093B 重建两次字节一致（sha256
64ef503e…），serve 真起见提交说明。残留：浏览器
真机鼠标未验（§8）。
终端 PTY 同会话重连已补（2026-12-28，划掉连通性扫描残留
「PTY 无同会话重连」）：后端 meta cursor 不再只回放后发一
次——replay 前发 replay_start、每 replay/live chunk 后发
其末端字节 cursor（同 \0{cursor} 帧形，既有客户端只更新
cursor 不受影响）；前端 tab cursor 按已显示 UTF-8 字节
推进、meta 为准校正，断线保留 session id/缓冲/cursor，
退避（250ms 起翻倍、上限 5s、至多 10 次）自动重连同一
PTY 带 cursor，后端只补发断线期间输出、不重复已显示；
多标签每标签独立 timer/generation/重连不串话，迟到
socket 帧丢弃，关标签取消 timer 并 DELETE 自己会话。
会话已死（WS 4404/1000 或 connect-token 404）才标记
dead，手动 retry 先同会话重连、dead 才 DELETE 旧会话
再新建（旧 retry 无条件新建且旧会话不 DELETE 泄漏已
修）；重连耗尽停 closed 保留 id/cursor 供手动 retry
同会话再试。
终端 UTF-8 切帧已补（2026-12-29）：后端 live chunk 是
Unix.read 任意字节切、replay 是固定 64KiB 切，多字节
字符可跨帧、也可被断连切开（cursor 按原始字节、重连
从字符中间续传）；此前输出走 WS text 帧，浏览器在 JS
拿到前就损坏/断连，且前端每帧新建 TextDecoder 使两半
各变 U+FFFD。现后端 live/replay 输出改 binary 帧（原版
即 raw binary；meta 仍 \0{cursor} binary），前端每标签
一个流式 TextDecoder（stream:true）跨帧、跨同会话重连
保留，meta 帧不进解码器，restart/换 session id 重置
防旧半截污染，字符串帧兼容透传（字节计数不变），真
非法序列仍 U+FFFD 且不吞后续文本，帧尾不完整序列补齐
前不输出。内嵌 Web UI 终端同改流式解码。web-src 测试
1167 项（+23：2/3/4 字节各切点、meta 夹中间、非法
序列、跨重连、restart/新标签/换会话重置、bytes 不变），
bundle 332,991B 重建两次字节一致（sha256 c7e96601…）。
残留：浏览器真机未验（§8）。
终端图片粘贴/文件拖放已补（2026-12-29，划掉残留「图片
粘贴/文件拖放未做」）：粘贴优先取 clipboardData.files
（items 兜底），拖放取 dataTransfer.files，文本粘贴行为
不变；文件经既有鉴权通道（serve auth + 插件 enabled 门，
同 /cxu-web/api/*）POST 原始字节到新最小路由
/cxu-web/api/terminal/upload?name=（既有 fs/write 不可复
用：客户端自选路径、无上限、无消毒、落工作区），服务端
消毒文件名（双分隔符 basename、去前导点、非安全字节换
_、100 字符封顶保扩展名）后存 config 目录下
cxu-web-uploads/（0700、文件 0600、毫秒-pid-计数唯一名
O_EXCL 不覆盖），上限 12MiB 与 composer 附件一致（前端
预检+服务端 413 明示）；返回真实路径后以 POSIX 单引号
转义插入粘贴起始标签的 PTY、空格分隔、尾随空格、不自
动回车（bracketed paste 开时同文本粘贴包裹）；多文件顺
序上传、全有或全无——任一失败（超限/HTTP/无路径/PTY
已断）终端区可见报错且不插入半截路径，上传中状态条可
见。上传文件自动清理已补（2026-12-29）：每次上传成功
后顺带 best-effort 清理（无常驻定时器/进程，清理失败
不阻断上传）——mtime 超 7 天（TTL）删除，目录普通文
件总量超 256MiB 时按最旧优先淘汰到上限内；刚写入、本
次返回路径的文件永不被自己触发的清理删除（即使单独
超上限）；只删 cxu-web-uploads 内普通文件（lstat 不跟
随符号链接、子目录不递归不删），并发已消失不报错。
批中失败的孤儿文件（前端不插入、服务端不知批次）由此
被 TTL/容量覆盖回收，不再是残留；无后续上传时过期文
件留到下次上传才清，总量受 256MiB 上限约束。仍残留：
浏览器真机未验（粘贴/拖放手势与渲染未亲验），明列
§8。

终端 kitty 键盘协议已补（2026-12-29，划掉残留「kitty
键盘 CSI ?u 未答」）：按 kitty 官方协议语义。标志栈
每终端（每标签隔离）、主/alt 屏幕各自独立栈（进出
alt 只切换活动栈、不清栈，程序须自己 pop）；CSI >
flags u push（省略=0）、CSI < n u pop（省略=1、显式
0 不弹、弹空回 0）、CSI = flags;mode u set（mode
1 replace 缺省/2 置位/3 清位，空栈 set 1/2 建项、3
无操作）、CSI ? u 查询经既有 PTY 应答队列回 CSI ?
flags u；栈深上限 16，满时 push 淘汰最旧（协议要
求）；只认已知位 1|2|4|8|16，未知位（含新版 32
serials）push/set 时掩掉，查询只报真支持的标志。
RIS 清双栈；DECSTR 保留标志（ghostty 口径，xterm
无 kitty 状态可复位）。分片任意切分不丢；畸形参数
（冒号子参、多余字段、mode 越界、CSI ?Ps u 应答
形）整条忽略、不误答。编码：标志 0（或仅 4/16 纯
增强位）时既有 keyToPty 逐字节不变（回归矩阵锁
死）。flag1 disambiguate：Esc→CSI 27u、ctrl/alt/
super+键→CSI 码点;1+shift1/alt2/ctrl4/super8 u、
功能键协议形（CSI 1;mod [ABCDEFHPQS] 无修饰省 1、
Insert/Delete/PgUp/PgDn/F3/F5-F12 为 CSI num;mod ~、
F13-F35/CapsLock 等 PUA 码 CSI u、小键盘专用码含
NumLock 关导航键），覆盖 DECCKM/DECNKM SS3 形
（?1007 合成光标键同形）；Enter/Tab/Backspace 无
修饰保持 legacy（shift+Tab 仍 CSI Z），带修饰
CSI 13/9/127;mod u；普通/shift 文本仍文本。flag2
event types：repeat（e.repeat）:2、release（组件
接 keyup）:3，只报当前标志下 press 已是 CSI 形的
键，legacy 文本/Enter/Tab/Backspace/SS3 不报
release（协议规定），flag2 未开 keyup 零行为。
flag4 alternate keys：CSI 码:shifted:base;mod u，
shifted 取浏览器 e.key、base 取物理 e.code 的
US 位置（非 US 布局 best-effort）。flag8 all keys：
文本/Enter/Tab/Backspace/修饰键本身（57441-57452
按 e.code）全 CSI u，caps/num lock 位 64/128 经
getModifierState 有才报。flag16 associated text：
与 flag8 合用时文本键附 ;text 码点（97;;97 /
97;2;65），单独使用协议未定义、不改变编码。
super（metaKey）仅 flag1/8 时编码，否则仍浏览器
快捷键旁路；IME composition/死键任何模式不编码
不吞；bracketed paste/鼠标/?1007/OSC52 不回归。
红探针先行（CSI ?u 无应答、push 后查询无应答、
ctrl+c 仍 0x03 等 7 项全红后转绿），web-src 测试
880 项（+56），bundle 324,270B 重建两次字节一致
（sha256 8d39e0a0…），serve 真起（127.0.0.1:4253、
隔离 HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204。残留：
浏览器真机键盘未验（keyup 时序、meta/super 组合
被 OS/浏览器截获的键拿不到、失焦时按住的键无
release 合成、hyper/meta 修饰位与无
getModifierState 时的 lock 位浏览器不提供、shift
符号/alt 组字 unshifted 码按 US 物理位置推断非
US 布局可能偏差、flag32 serials 未实现且查询如
实不报）（§8）。

终端 kitty 键盘 flag32 report serials 已补
（2026-12-29，划掉上段残留「flag32 serials 未实现
且查询如实不报」）：按 kitty 官方 keyboard-protocol
「Report serials」+ misc-protocol serials 口径。已知
位扩到 1|2|4|8|16|32，未知位（64+）push/set 掩掉，
CSI ? u 查询如实含 32；push/pop/set 栈、主/alt 双栈
隔离、DECSTR 保留、RIS 清栈与既有标志同口径。语义：
flag32 是 CSI 形的纯增强——无它时报为 CSI 转义码的
按键事件恰好那些带 serial，其余不变：serial 为第四
字段（CSI 码;modifiers:event-type;text;serial u，
letter 形 CSI 1;modifiers;;serial [ABCDEFHPQSZ]，
tilde 形 CSI num;modifiers;;serial ~），此前字段全
在：modifiers 必填（无修饰为 1、press 省 :1、
repeat/release :2/:3 照 flag2），text 字段无文本
（无 flag16，或 flag16 无文本如 Enter/ctrl 键/
release）时为空字段保留分号，flag8+16 有文本时
text 码点在第三字段、serial 第四。press/repeat/
release 各自新 serial。不新增事件（无 flag2 不报
release、repeat 仍 press 形但新 serial），不加 lock
修饰位（仍 flag8 才报）。flag32 单独置位不改变哪些
键报告：文本与 legacy 字节（普通文本、Enter/Tab/
Backspace 字节、Esc/ctrl/alt legacy、SS3 形含
DECCKM 方向键与 F1-F4/F3、app keypad SS3）无
serial 且不消耗序号；legacy CSI 形（非 DECCKM 的
方向键/Home/End、Insert/Delete/PageUp/PageDown/
F5-F12、shift+Tab CSI Z）带 serial，modifiers 字段
填真实修饰。计数器每终端（每标签隔离）、主/alt
共享、与上报的 mouse 事件共享同一序号空间（xterm
mouse 形无 serial 字段，但上报的 mouse 事件消耗一
个序号防别名，未上报的不消耗；?1007 合成光标键
CSI 形每键一 serial、SS3 形无）；从 1 起每上报
事件递增 1（官方口径 serial 不透明、只比相等、
递增量未指定），范围 1..2147483647 回绕到 1、永不
为 0；push/pop 开关、DECSTR、RIS 均不复位计数器
（RIS 清标志栈但保计数器，防与重置前已报 serial
别名；新标签/重启标签新计数器）。红探针先行
（push 32 被掩为 0、query 不报 32、无报告带
serial，26 项探针 19 红后转绿；既有 63→31 两断言
改钉 127→63 新真值），web-src 测试 1144 项
（基线 1108，+36：组合 flag16/单独 flag32/栈
push-pop-set/DECSTR-RIS/分片/序号递增/repeat-
release/legacy 无序号/每标签隔离/mouse 共享/
?1007/回绕），bundle 重建两次字节一致
332,582B（sha256 7a0da17a…），serve 真起
（127.0.0.1:4267、隔离 HOME、密码鉴权）shell 与
bundle 字节一致、/cxu-web/api/status 与 /api/pty
无 token 401、basic status 200、PTY create
running、DELETE 204，验完停进程。残留：浏览器真机
键盘未验（同上段 keyup 时序/super 截获/失焦无
release 合成等）；kitty 官方实现以随机起点+随机
步长防猜测 serial，本实现从 1 递增 1（协议允许
未指定递增量、只比相等；本终端无以 serial 为凭据
的 URL-open 类协议，猜测无消费面，明列差异）；
kitty mouse serial 协议本体（misc-protocol 鼠标
事件形）未实现，mouse 仅共享消耗序号（§8）。

终端 XTWINOPS 窗口/屏幕几何回报已补（2026-12-29，划掉
残留「XTWINOPS 13t 窗口位置/15t 屏幕像素/14;2t 窗口
像素（浏览器内无真值，不编造）」，红探针先行：无 setter、
四形全不答 5 项全红后转绿）：xterm ctlseqs 语义——
CSI 13 t 回 CSI 3;x;y t（窗口位置）、CSI 13;2 t 回
CSI 3;x;y t（文本区位置，ctlseqs 有此形）、CSI 15 t 回
CSI 5;height;width t（屏幕像素）、CSI 14;2 t 回
CSI 4;height;width t（窗口像素）；既有 CSI 14 t 文本区
像素与 11/16/18/19/20/21t 不变。真值由组件实测喂入
（新 setter setTermWindowGeometry，沿 setTermCellSize
模式：无实测不答、绝不编造默认值），测量点即既有
syncTermSize（切标签/连接/容器 resize 时与 cell 尺寸
同点喂全部标签，几何为窗口级、文本区共用同一元素；
不新增常驻监听/轮询）。浏览器量：window.innerWidth/
innerHeight（窗口像素）、screen.width/height（屏幕）、
window.screenX/screenY（窗口位置）、文本区位置=
screenX+终端元素 rect.left、screenY+rect.top。口径与
诚实边界：全部 CSS 像素、与 cellPx/14t/16t 同口径，
不乘 devicePixelRatio（乘了会与 cell 尺寸自相矛盾，
缩放/HiDPI 下四类回报保持互洽）；screenX/Y 为外层
窗口位置、不含浏览器 chrome 到 viewport 的偏移，
故文本区位置为近似（窗口位置本身为浏览器报告值）；
位置可为 0/负（窗口部分出屏、副屏在主屏左/上）照实
回报，尺寸须为正。喂入校验逐字段：非法值（非数/
NaN/无穷、尺寸 0/负）保持该字段旧实测值、从未实测
则保持未测不答，同批合法字段照常更新；部分实测只
答已测形。畸形形按 ctlseqs 忽略不答：13;3/14;3/
15 带第二参/多参/冒号子参/空参/其他 11;2、18;2 等
第二参（第二参仅 13;2 与 14;2 有定义）；分片到达
（含 13; 与 14;2 切分）整序应答，查询不扰屏幕/
光标/wrap-pending，RIS 保留实测几何（同 cellPx），
每标签隔离。web-src 测试 900 项（+20），bundle
325,667B 重建两次字节一致（sha256 fdd2a760…），serve
真起（127.0.0.1:4255、隔离 HOME、密码鉴权）shell 与
bundle 字节一致、/cxu-web/api/status 与 /api/pty 无
token 401、basic status 200、PTY create running、
DELETE 204，验完停进程。残留：浏览器真机未验
（screenX/Y 与 rect 实测值、chrome 偏移量级未亲验）；
纯窗口移动（screenX/Y 变、无 resize/切标签/重连）
无事件可挂、不加轮询，位置回报在下个测量点前为
旧值；CSS 像素非设备像素（口径如上）；跨屏时
screen 尺寸随测量点更新、非实时。

终端下划线样式与颜色已补（2026-12-29，划掉残留
「Smulx/Setulc（下划线样式/颜色未实现）」，红探针先行：
4:3 读成普通 4、4:0 不清除、58;2 操作数被重释为
dim/bold、XTGETTCAP 不报 Smulx/Setulc 共 5 项全红后
转绿）：kitty/xterm/WezTerm 通行语义，SGR 改按原始
参数体 token 解析（冒号子参对通用 ;-split 数值参数
不可见，旧解析把 4:0 读成 4、把 58;2;r;g;b 操作数
当 dim/bold/fg）。样式枚举单一事实源（style.underline
0 无/1 单/2 双/3 卷曲/4 点线/5 虚线 + style.
underlineColor，旧布尔字段迁移）：SGR 4=4:1、4:0–4:5、
24 只清样式不清色（58 色为独立属性，保留到 59 或
SGR 0，再开下划线复活旧色，此口径明示）、SGR 0/裸
CSI m 全清样式与色。SGR 58 下划线色分号与冒号形皆可：
58;5;n、58;2;r;g;b、58:5:n、58:2::r:g:b（空色彩空间
位）、58:2:r:g:b、58:2:cs:r:g:b（色彩空间忽略）、
双冒号 terminfo 拼写 58::2::r::g::b；59 复位默认色
（文本色）；38/48 冒号形同路补齐。分量钳制 0–255 同
既有 38/48 口径；识别出的 5/2 引入符恒按位置消费
操作数槽，截断/畸形色不设置且操作数永不重释为其他
属性（58;2;10;31 的 31 不变 fg），未知色模式
（58;1）非引入符、后续参数照常（同旧 38;1）。畸形
子参整 token 忽略不误设：4:6+、4: 空、4:3:5、超长
子参、未知冒号头（如 1:2 不置 bold）。渲染 styleCss
输出 textDecoration + textDecorationStyle
（solid/double/wavy/dotted/dashed）+ 有色时
textDecorationColor，无下划线不输出任何残留装饰
CSS（保留色不泄漏）。DECSC/DECRC 保存恢复样式+色
（style spread + sgrUl 设置形态记录，同 sgrFg/sgrBg），
alt 切换样式终端全局同 fg，擦除 cell 无装饰（无
BCE，同既有），DECSTR/RIS 清除，分片到达（含冒号
内切分）整序生效。DECRQSS m 如实回报：单下划线报
普通 4、双/卷曲/点/虚报 4:n，58 色分号形
58;5;n/58;2;r;g;b 随报（含样式已关但色保留时，
回放可复原该状态）。XTGETTCAP 现如实报 Smulx 与
Setulc 的 terminfo 值：Smulx=ESC[4:%p1%dm（参数为
样式号），Setulc=ESC[58:2::%p1%{65536}%/%d:
%p1%{256}%/%{255}%&%d:%p1%{255}%&%d%;m（单参数打包
24 位 RGB 分解，非三参数；tmux terminal-overrides
的双冒号拼写是 override 分隔符转义，存储值与本终端
解析的 SGR 均为单冒号形）；Ms/Sync/pairs 仍不报。
web-src 测试 939 项（+39 净增，含旧 XTGETTCAP
未声明清单移除 Smulx/Setulc 两项），bundle
326,933B 重建两次字节一致（sha256 c6509367…），
serve 真起（127.0.0.1:4257、隔离 HOME、密码鉴权）
shell 与 bundle 字节一致、/cxu-web/api/status 与
/api/pty 无 token 401、basic status 200、PTY create
running、DELETE 204，验完停进程。残留：浏览器真机
下划线渲染未验（wavy/double/dotted/dashed 的实际
绘制与 textDecorationColor 在各浏览器表现未亲验）；
下划线粗细/偏移无 SGR 语义不模拟；OSC 4 调色板
改色后已设索引色同 fg/bg 口径不追溯重绘（设置形态
记录保证 DECRQSS 回报不降格）。

终端 tab stops rows-only resize 补齐已做（2026-12-29，
划掉明示偏差「rows-only resize 不补齐」，红探针先行：
clear-all 后只改 rows 时 HT 落右边缘、清掉末位默认
停靠不复活、自定义 anchor 间距不延续、main/alt/
47-saved 三处均不补，共 12 项红后转绿；同尺寸不补、
anchor 前已清停靠不复活、停靠恰在 cols 的
setupTabStops 早退守卫三项探针本就绿并钉住）：语义
照 xterm.js——几何真变化（cols 或 rows 任一）即
BufferSet.resize 跑 setupTabStops(newCols) 两 buffer，
rows-only（cols 不变、rows 增或减）走与变宽完全相同
的 anchor 补齐：从新宽前最后一个停靠（无则第 1 列）
起每 8 列补齐。补齐不是默认复位：anchor 之前被
TBC 清掉的停靠保持清除（清 16 且 24 在时 anchor=24，
16 不复活）、anchor 之后的已清末位停靠按 anchor
复活、clear-all 后默认停靠全补、自定义 HTS anchor
的间距延续（3→11/19/27），自定义停靠本身不丢；
per-buffer 不串（活动 alt 与被压 main、47 保存的
alt 均各自补齐）；补齐不动光标与内容，HT/CHT/CBT
补齐前后同一停靠集。仅同尺寸 resize 不补（xterm.js
Terminal.resize 几何未变早退同口径），含 rows 参数
无效回退原值、rows 超钳制上限后重复同值两种等效
同尺寸。web-src 测试 959 项（+20 净增，含旧
rows-only 不补用例改钉 anchor 不复活中段清除），
bundle 326,961B 重建两次字节一致（sha256
1e35dae0…），serve 真起（127.0.0.1:4259、隔离
HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204，验完停
进程。残留：浏览器真机未验（容器 resize 触发 rows
变化时程序已清停靠按 anchor 复活为 xterm.js 同行为，
真机手感未亲验）；tabStopWidth 固定 8 无配置项
（同前）。

终端 XTRESTORE ?69 恢复边距值已做（2026-12-29，划掉
残留「XTRESTORE ?69 不恢复边距值」，红探针先行：存
窄边距后改 DECSLRM、复位 ?69、存全宽启用后改窄、
批量/子集恢复、恢复后折行、resize 后恢复、分片、
DECSTR 后恢复、origin home、重复恢复、alt 内恢复
共 12 项红后转绿；存禁用恢复、未存恢复 no-op、RIS
清槽三项探针本就绿并钉住）：xterm ctlseqs 语义——
XTSAVE（CSI ? Pm s）存 ?69 时连同 DECLRMM 使能状态
与 DECSLRM 左右边距值一起存（savedMargins 槽位与
savedModes[69] 同存），XTRESTORE（CSI ? Pm r）恢复
?69 时使能+边距值一起恢复：存启用带回其边距（期间
DECSLRM 改过或 ?69 复位过都然，存全宽启用恢复全宽
不留窄边距），存禁用恢复禁用+当前全宽。恢复 home
与 ?69 置位/复位、DECSLRM 同口径（边距先就位再
homeCursor，origin 下回滚动区左上+恢复的左-margin，
无 origin 回屏左上），wrap-pending 同清，恢复状态
与当前相同也 home（同 applyDecMode 旧路径）；未存
过直接恢复整序 no-op（光标/边距不动），恢复不消费
槽位可重复恢复，重存覆盖。批量参数按序应用、互不
串扰（?69;25 同批、只恢复其一另一槽不生效；?6;69
与 ?69;6 两序收敛同一 home）。槽位终端全局同
savedModes：一个 buffer 存、另一个 buffer 恢复作用
于活动 buffer，被压 main/47 保存 alt 的边距不串。
resize 按 DECSC 保存边距同口径钳制槽位（变窄钳进
新宽、再变宽不回弹，存全宽启用的右-margin 不随变
宽拉伸；存禁用槽位跟随当前全宽），恢复时再
clampMargins 钳进当前几何。DECSTR 不清槽（同其他
savedModes，软复位后恢复仍带回边距），RIS 清槽
（fresh createTerm）。恢复后写入折行/CUF/CR 按恢复
边距走，DECRQSS s 如实报恢复值；分片到达（含
?69 数字内切分）整序生效，重复参数幂等、空参数
跳过、裸 CSI ?s/?r no-op，每标签槽位隔离。
web-src 测试 991 项（+32 净增），bundle 327,218B
重建两次字节一致（sha256 9f703f91…），serve 真起
（127.0.0.1:4261、隔离 HOME、密码鉴权）shell 与
bundle 字节一致、/cxu-web/api/status 与 /api/pty
无 token 401、basic status 200、PTY create
running、DELETE 204，验完停进程。残留：浏览器真机
未验（程序 XTSAVE/XTRESTORE ?69 进出边距的真机
手感未亲验）；reflow 仍按整行逻辑行（同前）。

终端同步输出（?2026 BSU/ESU）真模拟已做（2026-12-29，
划掉残留「Sync 未实现/DECRQM ?2026 答 4/XTGETTCAP
不报 Sync」，红探针先行：BSU 不冻屏、DECRQM 答 4、
Sync 不报、无超时、DECSTR/RIS/XTSAVE 不联动共 11 项
红后转绿；DSR 立即答、嵌套 BSU 单 ESU 结束两项探针
本就绿并钉住）：contour vt-extensions 语义——CSI
?2026h（BSU）置位后呈现冻结在 BSU 时刻快照（lines
含光标 span、alt/滚动、反色、fg/bg、光标样式/颜色、
标题，组件 termLines/termPresentation 只读快照，无
旁路画中间帧），CSI ?2026l（ESU）复位整帧一次呈现；
活网格不攒原始字节、照常解析，查询应答（DSR/DA/
DECRQM/DECRQSS/XTGETTCAP/OSC 颜色，回报活光标/活
模式/活 SGR）、OSC 52 剪贴板写入、鼠标/focus/
bracketed paste/kitty 等输入模式在同步期间立即生效
（程序在帧内等应答不死等），alt 进出、SGR、光标移
动/隐藏、反色、OSC 10/11/12、标题的呈现都等 ESU。
DECRQM ?2026 如实答 1/2（不再答 4），XTGETTCAP 现
如实报 Sync（tmux tty-features terminfo 形
Sync=\E[?2026%?%p1%{1}%-%tl%eh%;，参数 1 发 BSU、
其余值发 ESU）。防冻屏双界：超时 1000ms（contour
规范无共识值、contour 现行 150ms、ghostty 常用上限
1s；本 web 终端帧走 websocket、慢链可把一帧拆过
150ms，故取 1s，组件每标签 timer 到期 flush、feed
入口亦过期自检，时钟可注入测试不真等）与体积上限
2Mi 字符（同步期间输入按 chunk 粒度计数，超限在该
chunk 末强制结束整帧呈现，撕裂不丢数据）；两者都
复位模式（ghostty 口径，DECRQM 与呈现一致，迟到
ESU no-op）。嵌套/重复 BSU 不计数、不延长截止，一
次 ESU 结束；无 BSU 的 ESU no-op；BSU/ESU 跨 chunk
任意切分整序生效；同 chunk 内 BSU 前文本进快照、
ESU 后文本即时活。几何 resize（cols 或 rows 变）打
破同步整帧呈现+复位模式（规范允许、ghostty/wintty
同），同尺寸 resize 保持；DECSTR 结束同步（saved
槽保留）、RIS 结束同步并清槽。XTSAVE/XTRESTORE
?2026 走通用 savedModes：同步中存 1、恢复存置位开
新同步（新快照新截止）、恢复存复位如 ESU 结束。
同步中用户滚快照的滚动位在 ESU 且 buffer 未切换时
被活缓冲采纳、切换过则丢弃（不串 alt 滚动）。每标
签隔离（后台标签 timer 照常到期）。web-src 测试
1045 项（+54 净增），bundle 328,708B 重建两次字节
一致（sha256 438d8e2f…），serve 真起（127.0.0.1:
4263、隔离 HOME、密码鉴权）shell 与 bundle 字节一
致、/cxu-web/api/status 与 /api/pty 无 token 401、
basic status 200、PTY create running、DELETE 204，
验完停进程。残留：浏览器真机未验（真程序 BSU/ESU
帧的无撕裂手感、1s 超时口径、同步中滚动/切标签未
亲验）；超时取 1s 而非 contour 现行 150ms 为明示取
舍（慢链拆帧优先于快解冻）；体积计数 chunk 粒度
（开同步的 chunk 整块计入，保守偏大）。

终端 SGR 渲染属性 inverse/strikethrough/overline/
blink/conceal 真模拟已做（2026-12-29，划掉 DECRQSS
注释「blink/inverse/invisible/strikethrough 永不出现」
残留，红探针先行：五属性全被吞、styleCss 无输出、
DECRQSS 答 plain 0m 共 8 项红后转绿；旧「not claimed」
断言与 DECRC 恢复断言按新真值改钉）：ECMA-48/xterm
ctlseqs 语义——7/27 inverse（fg/bg 交换，缺边与终端
默认色交换，默认色取呈现帧 OSC 10/11 值非写死常量；
与 DECSCNM ?5 整屏反转 XOR 叠加：同开取消、显式色
亦然；SGR 58 下划线色不随 inverse 交换，无 58 时
装饰色随交换后 fg，xterm 口径）、9/29 strikethrough、
53/55 overline（与 underline/line-through 三线叠加，
underline 样式/颜色不被冲掉；CSS 单元素单装饰样式/
色，curly/彩色下划线会连带 strike/overline 同样式同
色，明示残留）、5 blink slow/6 blink fast/25 关（同
字段互替；CSS animation steps 阶跃、alternate 周期
slow 1s=60/min、fast 0.34s≈176/min，合 ECMA
<150/>150 分界；keyframes 只藏 fg、bg 不闪，
prefers-reduced-motion 时不闪）、8/28 conceal（字形与
装饰透明、bg 照常、文本保留在 span 内选区/复制不
丢）。SGR 0 全清、22 只清 bold/dim、24 只清
underline；DECSC/DECRC 随样式 spread 保存恢复、
DECSTR/RIS 复位同既有样式；alt/main 细胞不串、
rendition 终端全局同 fg（1049 退出恢复入 alt 前
rendition）；?2026 快照 span 含新属性、同步中
DECRQSS 回报活 SGR；尾部 inverse/装饰空格保留不
修剪。DECRQSS m 如实回报 5/6/7/8/9/53（数字序，
与颜色同报可重放）；其余 ECMA-48 属性（10/20/26/
50-52/54 等）当时未实现、不报，后已补齐（见下段）。
XTGETTCAP 新增如实报 rev/blink/invis/
smxx/rmxx（terminfo 标准名+ncurses 扩展名，
xterm-256color 扩展条目实证）；overline 无 terminfo
能力名（Smol/Rmol 仅库糖名、无条目）不报不编，
fast blink 亦无能力名。web-src 测试 1089 项（+44
净增），bundle 330,199B 重建两次字节一致（sha256
a8994be4…），serve 真起（127.0.0.1:4265、隔离
HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204，验完停
进程。残留：浏览器真机未验（blink 实际闪烁手感/
reduced-motion、conceal 选区复制、inverse 与 ?5
叠加观感未亲验）；CSS 装饰样式/色单元素共享（上）；
显式 58 色下划线在 blink 隐藏相不随 fg 熄灭。

终端 SGR 其余 ECMA-48 属性已补齐（2026-12-30，划掉
上段「10/20/26/50-52/54 等未实现」残留，红探针先行：
11-21/26/51/52/60-64/73/74 全被吞、styleCss 无输出、
DECRQSS 答 plain 0m 共 12 项红后转绿；旧「未实现不报」
断言按新真值改钉）：10 primary font / 11-19 alternate
font 1-9（单槽 last-wins，ECMA 实现定义面：九种通用
字体栈、不拉 webfont，浏览器缺面时栈内回退）、20
fraktur（blackletter 栈回退 serif；与 italic 互为替代、
23 同关两者，alt font 槽在下层独立保留）、21 doubly
underlined（即 underline 枚举 double，与 4:2 同状态、
24 同关、DECRQSS 报 4:2）、26/50 proportional spacing
（等宽换比例 sans；alt font/fraktur 面本身比例排版
优先；cell 网格模型不变、仅 span 绘制前进宽变化）、
51 framed / 52 encircled（单槽互斥、54 同关；CSS
outline 随 currentColor，encircled 圆角成椭圆，conceal
随字形隐、inverse 随交换后 fg；相邻同属性 cell 合并
span 故框围整段而非逐 cell）、60/61 ideogram underline
或右线（单/双）、62/63 overline 或左线（单/双，横排取
下/上读法）、64 stress marking（CSS emphasis dots），
两侧可叠、同侧互替、65 全关，与 underline/overline
独立（58 色不染 ideogram 线；双线 ideogram 在无样式
下划线时借 double 样式，CSS 单装饰样式共享残留同
上）、73 superscript / 74 subscript（单槽互斥、75
同关，vertical-align + 0.75em）。保留码 56/57/66-72/76
仍惰性不报。SGR 0 全清、DECSC/DECRC 随样式 spread、
DECSTR/RIS 复位、alt 细胞不串而 rendition 全局、宽字
符整格、尾部 framed/ideogram 空格保留不修剪，均同既
有属性。DECRQSS m 数字序如实回报 11-19/20/26/51/52/
60-64/73/74 与颜色同报可重放（10 为默认不报）；
XTGETTCAP 无对应 terminfo 能力名，不报不编。至此
ECMA-48 SGR 属性表除保留码外无未实现项。web-src 测
试 1486 项（+23 净增），bundle 350,224B 重建两次字
节一致（sha256 986ad9a5…），serve 真起（127.0.0.1:
4361、隔离 HOME、密码鉴权）shell 与 bundle 字节一
致、/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204，验完停
进程。残留：浏览器真机未验（alt font/fraktur 实际面
与回退、proportional 前进宽挤压后续 span、framed/
encircled 框形、ideogram 线/emphasis dots、上下标行
高观感未亲验）；CSS 装饰样式单元素共享（上）。

首开/切会话 pending permission/form 补拉已补（2026-12-29，
划掉联通性复扫残留 8，红探针先行 0 pass/6 fail 后转绿）：
此前补拉只在 SSE 重连时跑（openedOnce 门），待答时刷新
页面或切到该会话卡片不可见、执行挂起无提示，且重连
补拉整表盲覆盖、不校验 pane sessionId。现 loadPending
统一三路：boot 首开与切会话经 selectSession（双栏 pane
下拉/侧栏/分屏同路）、存密码后 re-boot 已显会话、分屏
重开保留会话、SSE 重连；与历史并行拉
GET /api/session/:id/permission|form（后端既有接口，
{data:[{id,sessionID,action,resources}]} /
{data:[{id,sessionID,title,fields}]}，不发明新接口）。
纯逻辑抽 lib/pending.js（mention.js 先例）：
normPendingPerms/Forms 滤异会话/无 id 行、无 pending
不造假卡、label 带 action+resources；每 pane 每类一个
tracker，begin 序号 supersede 旧 fetch（快速切会话、
select 与重连竞态），apply 时校验 pane sessionId，
fetch 在途的 SSE ask/replied 与本地 reply 经 note 标记，
合并时已答不复活、新问不丢、未触碰且快照没有的旧卡
按已答 elsewhere 删。补拉失败保留现有卡，select/boot
路径 toast（pendingFailed 中英），重连路径静默等下次
重连重试。web-src 测试 1189 项（+22，基线 1167），
bundle 334,770B 重建两次字节一致（sha256
980b06a4…）。serve 真起（127.0.0.1:4317、隔离 HOME、
密码鉴权）shell 与 bundle 字节一致、/api/session 与
pending 接口无 auth 401、空 pending 两接口均
{data:[]}、POST form 造 pending 后 GET form 真形状
{id,sessionID,title,fields:[{key,title,type}]} 回读；
permission create 路由本机配置 effect=allow 造不出
ask 态 pending（空形状已验、非空形状按后端
permission_request_json 源码与复扫 N18），进程验完
停掉。残留：浏览器真机未验（刷新/切会话卡片呈现、
答卡后执行续跑未亲验）；permission ask 态活体未构造。

终端 DECSCA 字符保护属性真状态 + DECRQSS 如实应答 +
DECSED/DECSEL 选择性擦除真生效已做（2026-12-29，划掉
§8 残留 DECRQSS 无真状态清单中的 DECSCA，红探针先行
3/3 红：CSI Ps " q 被吞、DECRQSS "q 答无效、?J/?K 把
受保护文本一并擦掉，后转绿）：xterm ctlseqs/VT220 语义
——CSI Ps " q 设保护属性（0/2 可擦除、1 受保护，当前
设定值原样保存），写入字符时保护位记到 cell 上（宽字
头/续两格同记，覆盖写入即替换保护位，ICH 移位与
resize reflow 随 cell 走）；畸形 Ps（>2、空参、多参、
private 前缀）整序忽略不改状态；设定如 SGR 不扰
wrap-pending。DECRQSS DCS $q"q ST（Pt 字节形 "q，
ctlseqs 记号空格非字节，带空格形仍答无效并有测试钉
住）答 DCS 1$r Ps"q ST，Ps 为当前设定 0/1/2 原样回
报。状态口径照既有 rendition：终端全局跨 main/alt
（非 per-buffer 的 region/margins 口径）、每标签隔离、
DECSC 保存/DECRC 恢复（VT 口径）、DECSTR/RIS 复位
0、SGR 0 不动它；受保护 cell 在其所属 buffer 内，
alt 内选择性擦除不碰 main 受保护文本。消费面真生
效：DECSEL CSI ?Ps K 与 DECSED CSI ?Ps J（?0/?1/?2
三形，含光标格、光标不动）只擦未保护字符、保留受
保护字符原位原样式（宽字任一半受保护整字保留，不
留孤半）；被擦 cell 变空格但保留其 rendition（VT510：
选择性擦除不影响字符属性，与 ED/EL 素空格不同）；
?3 非选择性形整序忽略，绝不冒充 ED saved-lines；
普通 EL/ED 照旧擦受保护字符。渲染无任何视觉标记
（xterm 亦无，受保护与未保护同 SGR 时 span 合并，
测试钉住）。web-src 测试 1221 项（+32 净增，基线
1189，含旧无效 Pt 清单移除 "q 一项），bundle
335,985B 重建两次字节一致（sha256 626fd133…），
serve 真起（127.0.0.1:4319、隔离 HOME、密码鉴权）
shell 与 bundle 字节一致、/cxu-web/api/status 与
/api/pty 无 token 401、basic status 200、PTY create
running、DELETE 204，验完停进程。残留：浏览器真机
未验（真程序 DECSCA/DECSED 帧呈现未亲验）；DECRQSS
其余无真状态 Pt（DECSCL/DECSLPP/DECSCPP/DECSASD/
DECSSDT/DECSTGLT/DECSACE/DECSNLS）仍答无效（§8）；
SPA/EPA guarded area、DECSERA 矩形选择性擦除未做，
保护位只由 DECSCA 产生；DECSED 在 main buffer 按既
有 ED 的 scrollback 行口径擦（非仅可见屏），与既有
ED 一致的明示口径。

终端矩形区域操作 DECERA / DECSERA / DECFRA 真实现
已做（2026-12-29，划掉上段残留 DECSERA 矩形选择性
擦除未做，红探针先行 3/3 红：三条 $ 中间字节序列
全被吞、矩形纹丝不动，后转绿）：xterm ctlseqs/VT400
语义——DECERA CSI Pt;Pl;Pb;Pr $ z 不顾 DECSCA 保护
位擦除矩形，留素空格（既有 ED/EL 口径，不带当前
pen 背景）；DECSERA CSI Pt;Pl;Pb;Pr $ { 选择性擦
除，DECSCA 受保护格保留原位原样式，被擦格变空格
保留其 rendition（DECSED/DECSEL 口径）；DECFRA
CSI Pc;Pt;Pl;Pb;Pr $ x 以十进制码点 Pc 填充矩形，
带当前 SGR 属性与当前 DECSCA 设定（如打印写入），
Pc 只认 32..126 与 160..255（VT510），范围外/缺省
整序忽略。坐标 1 基含端点、可见屏口径：main buffer
为最后 screenRows 行（scrollback 不碰）、alt 只作用
alt 本身；缺省/0 时 Pt/Pl=1、Pb/Pr=屏底/右缘，越界
钳制到屏内，钳制后 Pt>Pb 或 Pl>Pr 整序无-op；origin
mode（DECOM）时坐标自滚动区顶+左边距起算并钳在该
矩形内（照 CUP），无 origin 时滚动区/边距不限矩形
（VT510：不受 page margins 影响）；矩形后多余参数
忽略（xterm Param() 口径），private 前缀/双中间字
节/冒号子参是另一控制、整序忽略。光标与
wrap-pending 不动（xterm）；宽字跨矩形边不劈半：
擦/填任一半整字处理（矩形外半格素空格），受保护宽
字 DECSERA 整字保留；擦除不物化空行、DECFRA 物化
到底行；整行擦空脱离 wrapped 续行标记、部分擦保
留（DECSEL/ECH 口径）。web-src 测试 1261 项（+40，
基线 1221），bundle 337,011B 重建两次字节一致
（sha256 987c7b58…），serve 真起（127.0.0.1:4321、
隔离 HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204 后列表
空，验完停进程。残留：浏览器真机未验（真程序矩形
帧呈现未亲验）；DECCRA 复制、DECCARA/DECRARA 改/
反属性、DECSACE 属性变更范围（ctlseqs 口径只影响
DECCARA/DECRARA，本三序恒矩形）、SPA/EPA guarded
area 仍未做，保护位仍只由 DECSCA 产生；DECFRA 的
Pc 按码点直填、无 GL 字符集映射（本终端无字符集
状态，DEC 特殊图形集整体未做）。

终端矩形属性变更/反转 DECCARA / DECRARA 真实现
已做（2026-12-29，划掉上段残留 DECCARA/DECRARA
改/反属性，红探针先行 4/4 红：$ r / $ t 全被吞、
属性纹丝不动，后转绿）：xterm ctlseqs/VT510 语义
——DECCARA CSI Pt;Pl;Pb;Pr;Ps... $ r、DECRARA
CSI Pt;Pl;Pb;Pr;Ps... $ t，坐标 1 基含端点、缺
省/0/越界钳制/倒置忽略/origin 自滚动区顶+左边
距起算钳区内/无 origin 边距不限/可见屏口径与
DECERA 三序完全一致（复用 rectArea，main 只碰最
后 screenRows 行、alt 只作用 alt）；Ps 列表累积
顺序执行，缺省/空 Ps=0。只认 VT/xterm 属性集、
不扩成全 SGR：DECCARA 1/4/5/7/8 置 bold/单下划
线/慢 blink/inverse/conceal（8 为 xterm 扩展，4
替样式下划线为单线、5 替快 blink 为慢），22/24/
25/27/28 分别清（22 只清 bold 不清 dim，24 保
SGR 58 下划线色），0 只清 bold/underline/blink/
inverse 四项（ctlseqs 明示 SGR 0 在此只复位
1/4/5/7，conceal 须 28 清，dim/italic/strike/
overline/颜色不动）；DECRARA 只反转 0/1/4/5/7/8
（0 反四项不反 conceal，样式下划线反成无、再反
单线，快 blink 反成无、再反慢），22/24/25/27/28
不反转，与 2/3/6/9/颜色等一并忽略。属性真落
cell 并经 styleCss 呈现（单测断言 fontWeight/
textDecoration/animation/transparent/反色背景真
变化）；字符、DECSCA 保护位、当前 pen、光标与
wrap-pending 不动，受保护格不豁免；宽字跨矩形边
整字同改且只改一次（不双反转）；空区物化（密网
格口径，inverse/underline 空格真画、二次反转看
得到已反状态），属性变更不脱 wrapped 续行标记；
private 前缀/双中间字节/冒号子参整序忽略。
web-src 测试 1315 项（+40，基线 1275），bundle
337,013B 重建两次字节一致（sha256 f39c7538…），
serve 真起（127.0.0.1:4331、隔离 HOME、密码鉴
权）shell 与 bundle 字节一致、/cxu-web/api/status
与 /api/pty 无 token 401、basic status 200、PTY
create running、DELETE 204 后列表空，验完停进
程。残留：浏览器真机未验（真程序 DECCARA/
DECRARA 帧呈现未亲验）；DECCRA 复制、DECSACE
属性变更范围（stream extent 未做，本二序恒矩形，
即 DECSACE 2 口径）、SPA/EPA guarded area 仍未
做，保护位仍只由 DECSCA 产生。

终端矩形复制 DECCRA 真实现已做（2026-12-29，划掉上段
残留 DECCRA 复制，红探针先行 3/3 红：$ v 全被吞、
矩形纹丝不动，后转绿）：xterm ctlseqs/VT510 语义
——CSI Pts;Pls;Pbs;Prs;Pps;Ptd;Pld;Ppd $ v 八参，
源矩形+源页+目标行列+目标页（ctlseqs 核实：第五参
是源页、第八参目标页，非目标页在前）；源矩形坐标
1 基含端点、缺省/0/越界钳制/倒置忽略/origin 自滚
动区顶+左边距起算钳区内/无 origin 边距不限/可见
屏口径与 DECERA 族完全一致（复用 rectArea，main
只碰最后 screenRows 行、alt 只作用 alt）；目标行列
缺省/0=1;1，同 origin 起算并钳入同界，复制范围在
底/右界裁剪不回绕不滚动。单页终端：Pps/Ppd 缺省
或 0=第 1 页，非 1 页不存在、整序忽略。逐格复制
字符+rendition+DECSCA 保护位一并，深拷贝不别名
（源后改不影响副本）；源先快照，重叠复制 memmove
语义；受保护目标格照常覆盖（复制非选择性擦除），
复制的保护位是源格的、非当前 DECSCA 设定，当前
pen、DECSCA 设定、光标与 wrap-pending 不动。空源
格复制为素空格覆盖目标（密网格口径），目标行物化
到裁剪后底行、源空区不物化；全空复制脱 wrapped
续行、部分复制保留（DECFRA 口径）。宽字不劈半：
源边切宽字该格复制为素空格、源外半格不动且矩形
不扩张，目标覆盖宽字一半时界外半格素空格，复制
宽字头被右界裁掉续格时整格素空格不留孤头；
private 前缀/双中间字节/冒号子参整序忽略，第九参
起忽略。web-src 测试 1365 项（+40，基线 1325），
bundle 345,946B 重建两次字节一致（sha256
42843bb5…），serve 真起（127.0.0.1:4341、隔离
HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204 后列表
空，验完停进程。残留：浏览器真机未验（真程序
DECCRA 帧呈现未亲验）；DECSACE 属性变更范围
（stream extent 未做，DECCARA/DECRARA 恒矩形即
DECSACE 2 口径）、SPA/EPA guarded area 仍未做，
保护位仍只由 DECSCA 产生；多页 page memory 不存
在，页号非 1 整序忽略（单页口径明示）。

终端 SPA/EPA guarded area 真实现已做（2026-12-29，
划掉上段残留 SPA/EPA，红探针先行 3/3 红：ESC V/W
全被吞、guarded 文本照常被擦，后转绿）：ECMA-48
语义——ESC V 开始、ESC W 结束 protected/guarded
area（xterm ctlseqs 列为 C1 控制 SPA 0x96/EPA 0x97，
8 位形式同效），布尔写时状态、无嵌套计数、重复
SPA 仍一层、单个 EPA 即结束、无匹配 EPA 无操作，
光标与 wrap-pending 不动。期间写入的格带独立
guard 位，与 DECSCA 保护位分开（两类保护擦除
家族不同，不合并）：普通擦除 ED/EL/ECH 原位保留
guarded 格（ECMA-48 该族擦除取决于 ERASURE MODE，
其 reset/PROTECT 为默认态；ERM 本体见下段已做），
DECSED/DECSEL 两类
都保留，DECSERA 只认 DECSCA 位（guarded-only 格
照擦）、DECERA 两类都擦；DECSCA-only 格仍被普通
EL 擦、双位格 EL+DECSERA 都存活。SPA 不改 DECSCA
设定（DECRQSS "q 不受影响、无 SPA 报告项）、
DECSCA 0 不结束 guarded area、EPA 不清 DECSCA；
覆盖写入丢 guard，宽字整字保留/整字擦、rendition
保留无视觉标记，DECFRA 填充带当前 guarded 状态、
DECCRA 复制 guard 随格、ICH 移位与 resize reflow
随格旅行。DECSC 不存、DECRC 不恢复也不结束
guarded 状态（与 DECSCA 不同）；DECSTR/RIS 结束
状态（新文本不再 guarded，已 guarded 格保留）；
状态终端全局跨 main/alt、格留各自 buffer、per-tab
隔离；ED 3 清 saved lines 不认 guard，范围内无
guard 时 ED/EL 走原截断/重置路径不变；ESC ( V
字符集指定、CSI V、OSC payload 内 SPA 均非本序。
web-src 测试 1405 项（+40，基线 1365），bundle
347,380B 重建两次字节一致（sha256 6ac14f84…），
serve 真起（127.0.0.1:4345、隔离 HOME、密码鉴权）
shell 与 bundle 字节一致、/cxu-web/api/status 与
/api/pty 无 token 401、basic status 200、PTY create
running、DELETE 204 后列表空，验完停进程。残留：
浏览器真机未验（真程序 SPA/EPA 帧呈现未亲验）；
DECSACE 属性变更范围（stream extent 当时未做，
DECCARA/DECRARA 恒矩形即 DECSACE 2 口径，下段已做）；
ERM（ANSI mode 6）当时未实现（见下 ERM 段）。
终端属性变更范围 DECSACE 真实现已做（2026-12-29，
划掉上段残留 DECSACE stream extent 未做，红探针先行
3/3 红：默认与显式 stream 仍恒矩形、DECRQSS *x 答
无效，后转绿）：xterm ctlseqs/VT510 语义——DECSACE
是 CSI Ps * x（$ x 是 DECFRA，勿混），只决定
DECCARA/DECRARA 的作用域，DECERA/DECSERA/DECFRA/
DECCRA 恒精确矩形。Ps 0/1=stream（Pt;Pl 为起点、
Pb;Pr 为终点，逐行折行：首行起点到右缘、中间行整
行、末行左缘到终点），Ps 2=精确矩形。VT510 明标
Ps 0 为 default，故新终端/RIS 后默认 stream、缺省
Ps 选 0（此前恒矩形即默认口径错误，本节纠正；旧
矩形用例改显式选 2）；非法 Ps/多参/冒号/private/
双中间字节整序忽略、设定不动。坐标缺省/0/钳制/
origin 起算与矩形族完全一致（复用 rectCoords，
main 只碰最后 screenRows 行、alt 只作用 alt），但
折行本身忽略 origin（ctlseqs：段到屏缘、不止于边
距）；stream 终点在起点之前（同行 Pr<Pl 或
Pb<Pt）整序忽略，跨行 Pl>Pr 是合法 stream 不算倒
置。stream 只改已画 cell（ctlseqs：未画位置不填
空格、不物化行列，已画样式空格照改），矩形照旧物
化；宽字跨边整字同改只改一次（DECRARA 不双反
转），受保护格不豁免、保护位/当前 pen/光标/
wrap-pending/wrapped 续行不动。设定终端全局
（main/alt 共享、per-tab 隔离），DECSC 不保存
（不在 VT510 DECSC 清单）、DECSTR 不复位（不在
VT510 DECSTR 表）、RIS 回默认 stream；DECRQSS *x
现答真状态（当前 0/1/2 原样），自无真状态答无效
清单移除。web-src 测试 1396 项（净 +31，基线
1365：新增 32、旧无效 Pt 清单移除 *x 一项），
bundle 346,398B 重建两次字节一致（sha256
cec4fe46…），serve 真起（127.0.0.1:4343、隔离
HOME、密码鉴权）shell 与 bundle 字节一致、
/cxu-web/api/status 与 /api/pty 无 token 401、basic
status 200、PTY create running、DELETE 204 后列表
空，验完停进程。残留：浏览器真机未验（真程序
DECSACE stream 帧呈现未亲验）；SPA/EPA guarded area 已做（见上段）；stream
「已画」以稀疏 cell 存在近似（矩形物化的素空格
此后算已画），与 xterm 密网格 drawn 标记的细微差
异明示。

终端 ERM 擦除模式真实现已做（2026-12-29，划掉前
段残留 ERM，红探针先行 3/3 红：CSI 6h 被吞、EL/
ED/ECH 仍保留 guarded、DECRQM 6 答 4，后转绿）：
ECMA-48 ERASURE MODE——CSI 6h 置位（ALL）普通擦除
ED/EL/ECH 连 guarded 格一起擦且走与无 guard 完全
相同的截断/重置路径，CSI 6l 复位（PROTECT，默认）
普通擦除保留 guarded 格；DECSED/DECSEL、DECSERA、
DECERA 口径不变、不看 ERM；DECRQM CSI 6 $ p 答真实
状态（置位 1、复位 2，不再答 4）；DECSTR/RIS 复位
ERM 为默认；状态终端全局跨 main/alt（与 guarded
状态同归属）、per-tab 隔离、DECSC 不存；CSI ?6h/l
是 DECOM 私有模式与 ANSI 6 不混淆，IRM 4/LNM 20 等
其它 ANSI 模式不变、组合参数 CSI 4;6h 各自生效。
web-src 测试 1459 项（+23，合并后基线 1436，
含 SPA/EPA 与 DECSACE），bundle 347,943B 重建两
次字节一致（sha256 1cc7d509…），
serve 真起（127.0.0.1 本地端口、隔离 HOME）status/
pty 无授权 401、授权 200、PTY create running、
DELETE 204，验完停进程。残留：浏览器真机未验（真
程序 ERM 帧呈现未亲验）。


前端 delta step 粘连已补（2026-12-30，划掉连通性
扫描残留 6，红探针先行 0 pass/19 fail 后转绿）：
后端每步轮换 assistantMessageID、text/reasoning
ordinal 各自从 0 重计，started/delta/ended 带
assistantMessageID+ordinal、ended 带全文
（server_events.ml），前端旧实现只取 delta 文本
拼单一 liveText/liveReasoning、固定序
reasoning→text→tools 渲染，多步文本-工具-文本
无分隔粘连且 ended 全文不处理。现 classifyEvent
暴露 assistantMessageID/ordinal/phase，delta 只带
增量、ended 全文走 text 字段；新 lib/live.js 按
（assistantMessageID, kind, ordinal）与
（assistantMessageID, tool id）分段、按到达序
（后端块首尾先 flush 待发 delta，SSE 单流到达序
即模型序）保存，started 先锚定位置、工具事件
原位更新标签不移位，ChatPane 按段序交错渲染
reasoning/text/tool。ended 到达以全文替换该段
对账（补断线丢的 delta、不重复已显示），无
started/delta 的 ended 自建段、重复 ended 幂等、
ended 后迟到 delta 忽略、ordinal 复用经 started
开新段；无 id 的旧形状事件按相邻同类续段、
异类/工具隔开仍分段。发送新回合、回合结束、
切会话清段，running/perms/forms 语义不变。
web-src 测试 1486 项（+23，基线 1463），bundle
350,527B 重建两次字节一致（sha256
6a3c1512…），serve 真起（127.0.0.1 随机端口、
隔离 HOME、密码鉴权）status/pty 无授权 401、
basic status 200、shell 与 bundle 字节一致、
PTY create running、DELETE 204 后列表空，验完
停进程。残留：浏览器真机未验（多步交错渲染
未亲验）；compaction 事件与
message.content.updated 不刷新为扫描残留 7，
不在本节、仍残留；整回合断线靠重连
loadHistory 对账（既有），工具段仍只显标签
（input delta 不展示，既有口径）。

## 8. React 前端 1:1 对照（用户 2026-12-28 20:23 CST）

「WEB前端界面是react的」「要1：1 cxu 前端，不要原创」——前端由
vanilla 单文件改为 React 组件化，布局/组件/交互/文案/主题逐项对照
cxu web（`apps/web/src`），禁止原创设计；唯一偏差仍是 §7 裁剪：
后端未实现功能暂时去掉、无假按钮。

- 源码 `plugins/cxu-web/web-src/`：React 19.2.0 + ReactDOM 19.2.0
  （与 cxu `apps/web/package.json` 同版），esbuild 0.25.0 预编译
  bundle 内联进 `assets/index.html` 单文件；构建期工具不进包、
  运行时零 Bun/Node。产物 303,238B（build 打印 302,041 字符、
  gzipSync 97,089B、gzip -c 96,354B；图片粘贴/拖放前
  300,690B，增量 +2,548B 为上传接线/状态/文案；同会话重连前 298,677B，
  增量 +2,013B 为重连计划/接线/文案；reflow 时 294,201B，
  reflow 前 291,655B，增量
  +2,546B 为 wrapped 标记+reflow 逻辑；DSR/DA 前 284,360B，
  增量 +7,295B 为查询应答+模式跟踪；alt-screen+宽字符前
  274,471B，增量 +9,889B 为宽度范围表+alt 状态机；多标签前
  270,566B，
  多标签增量 +3,905B；终端 tab 前 259,054B/gzip -c 80,916B；
  vanilla 版
  69,156B/gzip 约 21KB，增量为 React+ReactDOM 运行时，如实报）。
  注：仓库 AGENTS.md「不加新 JS」为核心口径，本插件前端是用户
  点名的 React 例外，核心仍零 JS。
- 组件对照：`TopBar`↔`shell/WorkbenchTopBar.tsx`（dense AppBar
  54px、标题、快速 chip、新对话、右侧工作区开关、主题快速切换、
  语言选择、状态 chip、data-testid primary-app-bar/
  topbar-fast-badge/topbar-conversation-status）；
  `HistorySidebar`↔`history/HistorySidebar.tsx`（新对话、搜索历史、
  线程行改名/归档、空状态文案照 locales cn/en）；
  `ChatPane`↔`components/ChatPanel.tsx`+`composer/Composer.tsx`
  （瀑布流 markdown/reasoning/工具行/图片画廊、权限卡、composer
  模型/agent 选择、附件、@文件提及、发送/停止、placeholder 与
  快捷键文案照 composer.* locales）；`RightWorkspacePanel`↔
  `components/RightWorkspacePanel.tsx`（42px tabs：中转/Git/
  文件浏览器/终端/设置）；split 双栏 36px pane 头照
  `shell/SplitPaneView.tsx`；主题 12 套 palette 值照
  `theme/theme-config.ts`+`theme/core/palette.ts`（official-light/
  codex/codex-light/codex-dark/official-black/violet-night/
  midnight-cyan/neon-terminal/clean-dawn/claude-warm/chatgpt/
  sakura-pink），旧 dark/light 偏好迁移 codex-dark/codex-light。
- 功能面不回退：会话列表/新建/搜索/改名/归档、历史 cursor 分页、
  SSE 流式 text/reasoning/tool/permission、interrupt/compact、
  模型/agent 切换、附件 data URI+画廊 lightbox、@提及、splitview
  双栏独立会话、theme/lang、explorer、relay 只读（key 剥离）、
  git 只读、settings+密码 Basic、移动端抽屉，全部保留。
- 验证：web-src 纯逻辑单测 280 项（markdown/diff/归一化/SSE
  classify/主题迁移 + 终端 ANSI 解析/SGR/清屏/擦行/退格/256 色/
  真彩/OSC/分片转义/按键映射/帧编解码/尺寸 + 多标签状态机
  22 项：缓冲/cursor 隔离、切换后台缓冲、关非活动/关活动左右
  邻居/关最后一个回空、失败隔离、重试重置、标题序号+cwd、
  序号不复用、迟到帧丢弃 + alt-screen/宽字符 44 项：1049/1047/
  47/1048 进出与光标/滚动还原、畸形序列、每标签 alt 隔离、
  alt LF/滚动区、resize 截宽字、W/F/emoji/组合/ZWJ/肤色宽度、
  行尾宽字整字换行、覆写/擦除双半 + DSR/DA/DECRQM 71 项：
  CPR 主/alt/wrap-pending/分片/每标签、DA1/2/3/DECID、DEC
  私有 DSR 全表、DECRQM 真状态/0/3/4 区分、插入/LNM/应用键/
  bracketed paste/focus 行为、XTWINOPS/XTVERSION/OSC 颜色、
  畸形不答、队列上限 + 主缓冲 reflow 42 项：变窄拆行/变宽
  并行/往返、显式 LF 不合并、宽字符 pad 丢弃与不劈、样式
  随行、光标/保存光标偏移映射、wrap-pending 变窄变宽、
  scrollback 内 reflow、alt 截断不 reflow 且其下主缓冲
  reflow、多标签隔离、擦除/覆写/DL/IL 续行标记清除、
  scrollTop 缩放、bg 空格保留/普通尾空格修剪、1 列/超大
  钳制、scrollback 上限、rows-only 不动内容、reflow 后
  继续打印换行、CPR pending + 同会话重连 25 项：live 帧
  cursor 字节推进含多字节、meta 校正、截断 replay_start
  重定基、瞬断同 id/cursor/缓冲保留、退避翻倍封顶、耗尽
  停 closed 不丢会话、手动 retry 同会话优先、4404/1000
  dead 后 recreate+DELETE 旧 id、多标签隔离、重连中关
  标签返回 id 且迟到计划 gone + 图片粘贴/拖放 17 项：
  12MiB 上限明示、单引号转义（空格/引号/$/反引号）、多
  路径空格分隔尾随空格无换行、paste files/items 兜底、
  文本粘贴无文件、drop 取文件、顺序上传、恰达上限、超
  限预检零上传、批中失败不插入半截、无路径报错）；后端
  test_cxu_web_upload（消毒穿越/点文件/控制符/长名、落
  盘字节往返、0600、同名不覆盖、空文件、超限 413、禁用
  路由缺席、启用路由返回消毒路径、GET 不答 + 自动清理
  31 项断言：30 天孤儿上传触发清理、TTL 7 天/容量
  256MiB 默认值、过期删/边界与未过期保留、幂等、超容
  量最旧优先淘汰、keep 文件超上限不删、符号链接/子目
  录/链接目标不删不递归、清理目标缺失/为普通文件静默
  无-op、上传集成小阈值下新文件不被误删且陈旧文件被
  清）+ test_pty
  增 live
  cursor=attach cursor+已收字节、断开期间输出只补发
  未显示段；bundle JS 语法
  检查；serve 真起 curl 127.0.0.1：shell 200（270,566B、含
  「新建终端」/「No terminal session」文案）、/api/pty 与
  /cxu-web/api/* 未授权 401、授权 status 200；node 全局
  WebSocket 按前端同一契约真连 PTY：POST 建会话 200、
  connect-token（x-opencode-ticket: 1）200、WS open、PUT
  resize 200、发 printf 彩色 echo 收到输出（含 \0{cursor}
  meta 帧）、DELETE 204 清理。多标签轮（2026-12-28）serve
  真起（127.0.0.1:4199、临时 HOME、密码鉴权：未授权 401）+
  node 按前端同一契约与同一纯逻辑状态机真连两个 PTY：两标签
  标题 Terminal 1/2 · work（cwd 基名）、各 printf 不同标记
  （ALPHA/BETA）互不串、resize PUT 只改其一、关 A（DELETE
  自己会话）后 B 仍可 printf 输出、关 B 后 /api/pty 列表空、
  标签回空状态。alt-screen 轮（2026-12-28）serve 真起
  （127.0.0.1:4199、临时 HOME、未授权 401、shell 200）+ node
  同一状态机真连 PTY：printf 进 1049 alt 打印中文+emoji 后
  退出，主缓冲 BEFORE/AFTER 完整、alt 内容消失；真 less
  （seq 1 50 | less）进 alt 显示分页、q 退出主缓冲恢复；
  PUT resize 200、DELETE 204。DSR/DA 轮（2026-12-28）serve
  真起（127.0.0.1:4199、临时 HOME、未授权 401、shell
  291,655B）+ node 同一状态机真连 PTY：PTY 内 python 程序
  raw 模式发 6n/5n/DA/DECRQM ?25/18t/OSC 11 查询及 1049
  alt 内 6n、退出后 6n，程序实际读回应答字节串
  ESC[2;3R ESC[0n ESC[?62;22c ESC[?25;1$y ESC[8;24;80t
  OSC11 rgb:0b0b/0e0e/1414 BEL ESC[3;5R（alt）ESC[2;3R
  （恢复主光标）；PUT resize 200、DELETE 204。reflow 轮
  （2026-12-28）serve 真起（127.0.0.1:4199、临时 HOME、
  未授权 401、shell 294,201B）+ node 同一状态机真连 PTY：
  80 列打印 A×70+B×30 超宽长行（行长 80/20），PUT resize
  变窄 40 后最大行长 40、A/B 行 40/40/20 且内容连续完整，
  再 PUT 变宽 120 后 A×70+B×30 并回单行、DONE 标记仍独立
  行；DELETE 204、列表空。同会话重连轮（2026-12-28）
  serve 真起（127.0.0.1:4231、临时 HOME、密码鉴权：未
  授权 401）+ node 同一状态机真连两个 PTY：live 后
  cursor=已显示字节（107=107，meta 帧随 live 到达），
  断开 WS 期间后台 printf 产出、重连同 id 带 cursor
  补齐恰一次、已显示 BEFORE 不重复、另一标签未受
  影响且仍连接，重连后 live 正常；exit 后 close 1000
  判 dead、retry DELETE 旧会话 204 再新建新 id 可用，
  双标签 DELETE 清理后 /api/pty 列表空（无泄漏）。图片
  粘贴/拖放轮（2026-12-29）serve 真起（127.0.0.1:4237、
  临时 HOME、密码鉴权）：shell 200、无 token 上传 401、
  带 token 上传 ../../etc/shot 1.png 返回 200 且落盘
  cxu-web-uploads/…-shot_1.png（字节一致、0600、无穿
  越）、超 12MiB 413、GET 上传路由 404。
  浏览器真机
  未验（无 headless），
  终端 tab 的浏览器内点击/输入/渲染未亲验。
- 未对齐明列：MUI 组件库未引入（cxu 用 MUI 7，本前端用同布局/
  同尺寸/同文案的自制 CSS 实现，视觉细节非像素级）；cxu 顶栏的
  immersive/Discord/会话统计/CLI 切换/系统指标、历史侧栏后端/
  日期/视图过滤、settings 抽屉 20 区、relay 写面等后端未实现面
  按 §7 去掉；主题背景媒体/Pet/Three/Monaco 不搬；语言仅
  简体中文/English（cxu 10 语种，其余语种文案未搬）；虚拟滚动、
  楼层导航、行内搜索未做；终端多标签、alt-screen、宽字符
  已做（见 §7），终端主缓冲 resize reflow 已做（见 §7），
  终端 PTY 同会话重连已做（见 §7），终端图片粘贴/文件
  拖放已做（见 §7），但浏览器真机未验（粘贴/拖放手势、
  上传状态条与插入渲染未亲验）；终端 origin mode（DECOM
  ?6）已做（见 §7），终端左右边距（DECLRMM ?69/
  DECSLRM，含 XTSAVE/XTRESTORE ?69 边距值恢复）已做
  （见 §7），终端 tab stops（HT/HTS/
  TBC/CHT/CBT，per-buffer、resize anchor 补齐含
  rows-only）已做（见 §7），终端
  残留小项：Ambiguous
  宽度按 1 列；XTWINOPS 13t/13;2t/15t/14;2t 已做
  （见 §7：组件实测喂入、无实测不答），残留 CSS 像素
  口径（非设备像素）、文本区位置含 chrome 偏移近似、
  纯窗口移动无事件更新（下个测量点刷新）、浏览器
  真机未验；查询未答
  明列：OSC 52 剪贴板查询（写入
  已做见 §7；查询绝不答、绝不读剪贴板回传 PTY——
  浏览器 API 异步权限门控且回传即泄漏面）；kitty
  键盘协议已做（见 §7：标志双栈 push/pop/set/
  query、flag1 消歧、flag2 repeat/release、flag4
  alternate、flag8 全键、flag16 associated text、
  flag32 report serials 第四字段/legacy CSI 形带
  serial/计数器每标签共享 mouse/RIS 不复位），
  残留浏览器真机键盘未验（keyup 时序、super 组合
  被 OS/浏览器截获、失焦无 release 合成、hyper/
  meta 位与部分 lock 位浏览器不提供、非 US 布局
  unshifted 推断偏差；serial 从 1 递增 1 非 kitty
  官方实现的随机起点/步长、kitty mouse serial
  协议本体未实现仅共享消耗序号）；
  鼠标模式已做（见 §7：?1000/
  1002/1003 跟踪 + 编码 ?1005 UTF-8/?1006 SGR/
  ?1015 urxvt/?1016 SGR 像素 + X10 兜底、编码互斥
  last-set-wins（关当前回 X10 不复活）、wheel
  64–67、Shift 选区
  旁路、touch 不报），残留浏览器真机鼠标未验；
  ?1007 alternate scroll 已做（见 §7：
  alt 内滚轮转光标键、跟踪优先、DECCKM 同形、子行
  delta 累积），浏览器真机滚轮未验；
  终端矩形区域操作 DECERA/DECSERA/DECFRA、
  DECCARA/DECRARA、DECCRA、DECSACE stream/
  rectangle 范围、SPA/EPA guarded area 与 ERM
  擦除模式（ANSI mode 6）已做（见 §7），残留
  浏览器真机未验；
  DECRQSS/XTGETTCAP 已答（见 §7），其中
  DECRQSS 的 DECSCL/DECSLPP/DECSCPP/DECSASD/
  DECSSDT/DECSTGLT/DECSNLS 无真状态答无效（DECSACE *x 已答真状态），
  XTGETTCAP 的 Ms（OSC 52 写入尽力而为、查询不答，
  无法一致兑现）/pairs 等未实现
  能力不报（答无效）；同步输出 ?2026 已做（见 §7：
  BSU 快照冻结呈现、ESU 整帧、1s 超时+2Mi 体积双界
  强制 flush 复位、DECRQM 1/2、XTGETTCAP Sync），
  残留浏览器真机未验与 1s 超时口径取舍；下划线样式/颜色（4:0–4:5、
  58/59）与 XTGETTCAP Smulx/Setulc 已做（见 §7），
  残留浏览器真机下划线渲染未验；SGR inverse/strike/
  overline/blink/conceal 已做（见 §7：?5 XOR、装饰
  三线叠加、blink CSS animation+reduced-motion、
  conceal 透明保文本、DECRQSS/XTGETTCAP 如实报），
  残留浏览器真机未验与 CSS 装饰样式/色单元素共享；
  SGR 字体/fraktur/21 双下划线/proportional/framed/
  encircled/ideogram/上下标已做（见 §7：互斥与关码
  按 ECMA-48、DECRQSS 如实报、保留码惰性），残留
  浏览器真机未验（字体面回退、框围整段、比例前进宽）；
  OSC 52 浏览器真机剪贴板权限未验。

## 9. 前端 UI 1:1 对版审计（2026-12-30，基 0.1.231）

对照 cxu `apps/web/src` 只读文本逐组件核（theme/create-theme.ts、
theme/core/{palette,typography,components}.ts、theme/visual-tuning.ts、
shell/{WorkbenchRoot,WorkbenchTopBar,WorkbenchMainArea,
WorkbenchShellExtras,ComposerDockView}.tsx、history/HistorySidebar.tsx、
waterfall/ChatRow.tsx、composer/Composer.tsx、
components/{ChatPanel,RightWorkspacePanel}.tsx、chatTypography.ts）。
口径：MUI sx spacing 单位 8px，`borderRadius:n` = n×8px
（shape.borderRadius 8，cursor-minimal 10）。

### 9.1 查出的差异（已修）

- **divider 用错**：原版 `alpha(dividerBase, dark .14 / light .24)`，
  我方用实色 dividerBase，边框整体过重。已改 theme.js 计算
  `--divider/--input-border(.16)` 等 alpha token；连带修正
  official-black dividerBase 应为 `#FFFFFF`（我方误 `#2A3644`）、
  sakura-pink textSecondary 应为 `#414942`（误 `#756B63`）。
- **主题缺 7 个**：原版 theme-config 共 19 个，我方 12 个。已补
  atmospheric-codex/cursor-minimal/developer-leaf/dream-rose/
  studio-black-gold/glass-blue/dollar-green（palette 值），
  并加 onPrimary（contrastText 非白主题）。
- **语义色**：原版 success `#22C55E`/warning `#FFAB00`/
  error `#FF5630`/info `#00B8D9`，我方 `#3dd68c/#f5a524/#e5484d`。已对齐。
- **字体**：原版 `"Plus Jakarta Sans","Manrope","JetBrains Mono",
  Inter,"DM Sans",ui-sans-serif,...`，我方 system-ui 起头。已按
  typography.ts 排栈（字体文件不捆绑，用户机有则命中，无则回退；
  CJK 回退保留）。body 径向光晕（dark 青 .05/light 绿 .03）与
  8px 滚动条（thumb alpha .16、hover .28、2px bg 边）已补。
- **App 框架**：原版 WorkbenchRoot 是浮动面板——padding
  sm12/lg20、gap sm10/lg12、顶栏行 56px、主区底圆角 24px
  （sm borderRadius 3）+ customShadows.card；我方全幅贴边。已改
  （<600px 贴边，同原版 mobile）。
- **顶栏**：54px 我方已对；padding 应 sm12/lg16、底色
  alpha(paper, panelSurfaceOpacity .82)（visual-tuning 标准面），
  我方实色 paper。已改。Chip 应 radius 8/高 32/12px（MuiChip），
  我方 999px 胶囊。已改。IconButton 32×32 radius 12（MuiButtonBase）。
- **历史侧栏形态错**：原版是 overlay Drawer
  `min(380px,88vw)`、top 70（lg 88）、高 `calc(100dvh-82px)`、
  ml 12、radius 16、shadow 12、默认关、选中即关；我方是常驻
  280px 列。已改抽屉（App.jsx 默认关、scrim 关、选中关；
  旧 `leftOpen` 存储键弃用换 `leftDrawerOpen`）。行样式按
  MuiListItemButton（margin 4px 8px、padding 9px 8px、选中
  alpha(primary, dark .18/light .08)+primary 字），列表 padding 10。
- **右栏宽度**：原版 react-resizable-panels 默认 32%
  （min 24%/max 56% 可拖），我方固定 380px。已改
  `clamp(300px,32%,56%)`；拖拽手柄未做（残留）。
- **右栏 Tab**：原版 Tabs/Tab minHeight 42、Tab px 10、margin
  4px 2px、weight 700、选中 primary 字 + 3px 指示条；我方
  34px 高、选中面板底色。已改。Card 按 MuiPaper radius 8、
  alpha(paper,.96)（我方 radius 12 实色 panel）。Pill radius 8。
- **消息区**：原版内容 maxWidth 1120、px 16/pt 10、行距
  Stack 14、chatTypography 默认 13px/1.52；我方 880/18px/
  gap 13/14px/1.62。已改。Assistant 行非卡片：radius 8、
  alpha(paper, dark .18/light .58)、padding 6px 8px；User 是
  右对齐气泡 maxWidth 72%、radius `14px 14px 4px 14px`、
  alpha(primary, dark .24/light .11) 底 + alpha(primary,.46/.28)
  边。我方双双全宽卡片。已改。
- **输入区**：原版 dock alpha(paper,.82)、内容 1120；Composer
  textarea radius 24（borderRadius 3）、15px/1.65（mobile 16px）、
  minRows 3/maxRows 8。我方 radius 14、14px/1.5、880。已改
  （min-height 92/max 248 近似 3/8 行）。控件仍在 textarea 下方
  一行（原版内嵌底部 pb 52px，残留）。
- **按钮/输入框**：MuiButton minHeight 36、paddingInline 16、
  weight 700、outlined 底 alpha(panel,.4)/边 alpha(dividerBase,.24)、
  containedPrimary 阴影 `0 8px 20px -4px alpha(primary,.24)`、
  hover primaryDark；MuiOutlinedInput 底 alpha(panel,.4)、边
  alpha(dividerBase,.16)、hover alpha(primary,.48)、focus primary。
  我方 padding 6/11、无 min-height、实色。已改（小控件保留
  size=small 指标覆盖）。
- **杂项**：pane-head 应 42px（任务 tab 行）非 36；mention 菜单
  radius 20/项 radius 16/minHeight 40（Composer 菜单 paper
  2.5/项 2）；diff 增删行加 GitHub 式底色
  rgba(46,160,67,.10)/rgba(248,81,73,.10)；Switch 按 MUI
  58×38/thumb 20；toast radius 8；pre/part radius 8。

### 9.2 MUI 7 引入评估（结论：不引入，等效 CSS 继续）

- 原版依赖：`@mui/material ^7.3.5` + `@mui/icons-material ^7.3.5`
  + `@emotion/react ^11.14` + `@emotion/styled`。
- 现 bundle：assets/index.html 356618 B / gzip 115313 B
  （React 19 + 自制 CSS 20.5KB）。引入 MUI 后即使 esbuild
  tree-shaking 只打用到的组件（AppBar/Toolbar/Button/IconButton/
  Chip/Drawer/List/TextField/Select/Tabs/Paper/Menu/Dialog/
  Tooltip/Switch/Stack/Box/Typography 等约 25 个 + emotion
  runtime + 图标），增量估计 +250~400KB min / +80~130KB gzip
  （**估计值，未实测**：本机无 MUI 包，未联网安装测量；量级
  依据为 MUI 7 组件+emotion 的常见打包体积），即 gzip 近翻倍，
  与低配机/单文件定位冲突；首帧 parse/eval 成本同增。
- 构建影响：web-src 新增 4 个 devDependency + package-lock
  大幅膨胀，离线重建需预置 npm 缓存；运行时仍零 Node（esbuild
  预编译单文件不变）。emotion 运行时注入样式与现有 CSS 变量
  主题并存需双轨维护。
- 等效 CSS 已能对齐本节全部静态 token（尺寸/间距/圆角/颜色/
  alpha/阴影/字号）；MUI 独有收益是行为层：ripple、Menu/Popover
  定位与焦点陷阱、Drawer/Modal 的 a11y 与滚动锁、Select 原生
  下拉替代。当前缺口（原生 select、无 ripple、菜单定位自制）
  属行为残留，非视觉 token 差距；为此付近一倍 gzip 不划算。
  若日后要像素级菜单/对话框行为，再单独 spike 实测体积后裁定。

### 9.3 残留（未修，明列）

- 字体文件不捆绑（Plus Jakarta/Manrope/JetBrains Mono 仅排栈，
  无字体机回退系统字体，字形非像素级）。
- visual-tuning 的 backdrop blur（标准面 blurStrength 22）与
  背景媒体层未做：无背景媒体时 alpha 面已等效，blur 无可见差；
  主题背景图/Pet/Three 仍按 §7 不搬。
- Composer 控件未内嵌 textarea 底部（原版 pb 52px + 圆形发送钮
  50% radius + 阴影）；我方控件行在下方。发送/附件图标仍文字
  字形（原版 MUI icons）。
- 右栏拖拽改宽（ResizeHandle）、顶栏 immersive/Discord/统计/
  CLI 切换、历史后端/日期/视图过滤、虚拟滚动/楼层导航：同 §8
  未对齐明列，未变。
- cursor-minimal 的 shape radius 10 与专属语义色/阴影未特判
  （现用通用 8 与通用语义色）。
- 浏览器真机未验（本轮仅 web-src test 1512 passed + build；
  抽屉/浮动框架/气泡布局需真机截图复核）。

## 10. 阶段2：cxu 前端复制后端适配（2026-12-30）

阶段1 把 cxu 前端复制进 `plugins/cxu/web` 并构建单文件
`web/assets/index.html`。阶段2（本节）做 boot+聊天最小真对接，
适配层 `lib/cxu_web_api.ml`，不假按钮：无真后端支撑的面板面
回空形状并在下表标注 stub，不编造数据。

### 10.1 资产与入口

- serve 优先 `~/.config/opencode/plugins/cxu/web/assets/index.html`，
  fallback 旧 `plugins/cxu-web/assets/index.html`（旧前端保留不删）。
- cxu 插件 `package.sh` 包含 `web/assets/index.html`（缺失即打包
  失败）；`build.sh` 校验资产存在并提示。
- `/cxu-web on/off/status`、token 入口换 cookie、root 302 保留；
  shell 对已授权浏览器（或无密码 serve）另下发 `cxu_web_token`
  cookie 作为 cxu 凭证。

### 10.2 HTTP boot 面（真对接）

仅当 cxu-web enabled **且**请求带 cxu 凭证（`x-codex-ui-token`
头 / `cxu_web_token` cookie / `?token=`）时接管下列根路径；
否则原版行为不变（含 `GET /api/session` 仍是 session 列表）。

| 端点 | 形状/来源 |
|---|---|
| `GET /api/session` | cxu AuthSession：authenticated/token/user:null/websocket{path:/cxu-web/ws,heartbeat…}/legalConsent.required=false |
| `POST /api/engine/start` | `{phase:"ready",transport:"ococ",codexVersion}` |
| `GET /api/providers` | relay store 脱敏投影（keys 恒 `[]`，补 nativeModels/modelAliases/groups/createdAt/updatedAt） |
| `GET\|PATCH /api/preferences` | 适配层文件 `cxu-web-preferences.json`，PATCH 浅合并持久化 |
| `GET /api/workspace/roots` | 真值 platform/home/cwd/roots |
| `GET /api/codex/settings/<slug>` | opencode-cli enabled=true，其余外部 CLI false（stub） |
| `GET /api/system/metrics` | 既有 Host_metrics 真采样（cxu 形状） |
| `GET /api/version` | ococ `/api/info` version |
| `GET\|PUT\|PATCH /api/thread-runtime` | 适配层文件回显+createdAt/updatedAt（PUT 发送关键路径恒成功） |
| `GET /api/codex/relays` | relay store 目录投影（composer 选择器） |
| `GET /api/codex/capabilities` | version/miniVersion 真值，其余字段缺席（stub） |
| `GET /api/auth/config` | 全 false（session 恒 authenticated，不触发登录屏） |

### 10.3 WS 信封与 RPC（真对接）

`GET /cxu-web/ws?token=`（亦接受原版拼写 `/ws`，同凭证门）：
信封 `rpc/thread.watch/thread.unwatch/provider.activate/
heartbeat.ping|pong/serverResponse`；下行 `rpc.result/rpc.error/
codex.notification/engine.status/provider.activated/
heartbeat.ping|pong/server.error`。未知 RPC 回 `rpc.error`
明确报错，不断连。`dynamicTools/developerInstructions/
vmPolicy/collaborationMode` 一律吞掉，绝不注入系统提示词。

RPC 映射：`config/read`（投影，默认空 config）、`account/read`
→null、`model/list`（投影 `/api/model`，id=`provider/model`）、
`thread/list|read|resume|turns/list`（session+message 投影，
turn id=user message id；list 按请求 `cliBackend` 作用域：
mini/freehand/opencode/opencode-v2 同 ococ store 并按该 tab
标记；外部 CLI tab 只读扫描该 CLI 自身 session store
（2027-01-01：claude/codebuddy `~/.claude/projects`、codex
`~/.codex/sessions|archived_sessions`、pi
`~/.pi/agent/sessions`、copilot `~/.copilot/session-state`、
agy/gemini `~/.gemini/tmp/**/chats`，标题/时间/目录/模型，
id=`ext:<backend>:<raw>`，点击 read 出 A-B turns，WEB 内
只读——turn/archive/delete/name/compact 明示报错，切 TUI
走各 CLI resume（claude/codebuddy/copilot `--resume`、codex
`resume`、pi `--session`）；grok/kiro/auggie/cline/
command-code/muse/kilo 无可解析明文 store 诚实为空；
未装/无 store 同样为空；扫描有界深度/文件数/字节+5s 缓存，
绝不写 store，id 只与扫描记录匹配不拼路径）；ococ read
不带 cliBackend 防打开时改标）、`GET /api/cli/installations`（PATH/配置目录/
cxu-relay 启用检测，opencode 本体恒在；Conversations 图标行
只显已装外部 CLI + 内嵌 mini/freehand/opencode）、
`thread/start`→`POST /api/session`
（cwd→location，providerId+groupId+model→relay entry
`cxu-<len>-<provider>-<group>`，catalog 模型 `provider/model`
拆分，effort→variant）、`turn/start|steer`→prompt（适配层自铸
turn id 并预登记）、`turn/interrupt`、`thread/archive|delete|
name/set|compact/start`。通知翻译 ococ bus 事件→
`turn/started`、`item/started|completed`（agentMessage/reasoning/
commandExecution/fileChange/toolCall/contextCompaction）、
`item/agentMessage/delta`、`item/reasoning/summaryTextDelta`、
`turn/completed`（带 completedAt）/`turn/interrupted`/`error`
（willRetry）、`thread/started|name/updated|archived|deleted`、
`thread/tokenUsage/updated`。

### 10.4 Stub 清单（空形状，非真功能，明列）

- HTTP 面板类 GET 回 `{data:[]}`：`/api/projects`、`/api/members`、
  `/api/admin/*`、`/api/totp/*`、
  `/api/codex/egress|forward-settings|connectors|
  free-model-access|freebuff|cline|orchestration|command-center`、
  `/api/launch-adapters`、`/api/scheduled-tasks`、
  `/api/service-accounts`、`/api/plugins`、`/api/audit/*`、
  `/api/pricing`、`/api/image-history`。
  （relay-settings/gateway/usage/thread-usage 已真实现，见 §10.6。）
- `POST /api/workspace/sa-vm-skill`、`GET /api/workspace/sa-vm-status`
  回 disabled 空形状；sa-vm 技能注入未接。
- tooling RPC 空形状：`mcpServerStatus/list`、`skills/list`、
  `hooks/list`、`plugin/list`、`plugin/installed`、`app/list`
  （ococ 有对应数据面，投影属下一批）。
- `provider.activate` 只回执 activation，真路由由 thread/turn
  的 providerId/groupId/model 落实，无全局激活状态。
- form/question 审批未接 `codex.serverRequest`
  （`item/tool/requestUserInput` 未投影，web 面会等待，
  TUI 仍可答）。permission 审批已接（节4，2027-01-01）：
  `permission.asked` 投影 `codex.serverRequest` 审批卡
  （shell→commandExecution、edit→fileChange、其余
  commandExecution 命名 action；不用 permissions 方法，
  其 decline 与 accept-turn 回复不可区分），
  `serverResponse` decision 映射 once/always/reject 回
  `POST /api/session/:id/permission/:id/reply` 真生效，
  `permission.replied` 投影 `serverRequest/resolved` 清卡；
  未知 id（重连/异 tab）经 `GET /api/permission/request`
  反查 session。
- turn/start 的 skill input 元素不映射 prompt skills（未知
  skill id 会整轮失败）；mention 转 `@path` 文本；localImage
  转 file:// 附件。附件 multipart 上传已接（节4）：
  `POST /api/attachments/upload`（composer/side-chat/终端
  粘贴同一契约，FormData file part + 可选 cwd）落
  cxu-web-uploads 受控目录（消毒/0600/20MiB 上限对齐前端
  终端 cap/自动清理同 terminal upload），回
  `{path, mediaType, size}`；cwd 字段接受但不决定落盘
  路径。既有 raw `/cxu-web/api/terminal/upload` 保留。
- sandbox/approvalPolicy 已映射 ococ permission 规则
  （节4）：thread/start 带 permissions 建 session，
  turn/start 预设变化时 PATCH session rules，映射同
  `/cxu-access` 四档（readonly/workspace/full Ask、
  dangerBypass allow 受管 action，savm-safe 等受管工具
  守护仍在下方拦截）。残留：session rules 持久化，
  同 session 在 TUI 继续时继承 web 预设（与 thread-runtime
  权限同步一致）；dangerBypass 的 allow 规则会盖过
  config 中受管 action 的显式 deny（用户已在 web UI
  确认 bypass）。
- 其余未列 HTTP/RPC：404 JSON / `rpc.error` 明确报错。

### 10.5 验证口径

单测 `test/test_cxu_web_api.ml`（mock dispatch：凭证门、boot
形状、providers 脱敏、RPC 映射、developerInstructions 吞掉、
事件翻译、stub 空形状）+ 隔离 HOME serve 活体 curl boot 链与
WS 客户端 thread/start→turn/start。浏览器真机未验。

### 10.6 真机三 bug 修复（2026-12-31，用户亲测）

- Create Full Auto Chat workspace 404：前端
  `POST /api/workspace/code-workspace/write` 后端缺失（read
  还是假 stub）。现按 cxu 原版语义真实现
  code-workspace read/write（落盘/回读/相对路径/错误形状）、
  `ensure-agents`（AGENTS.md UTF-8 规则块，幂等）、
  `list-directory`（Browse 选择器）。
- Settings Relay All 0：relay-settings 曾落面板 stub 空形状。
  现读 TUI `/cxu-replay` 同一份 `cxu.json`：列表/详情脱敏
  （apiKeyPreview，key 恒不回显）、创建/更新/删除/trash/
  restore、profile/relay-config/relay-backup 导入导出，
  网页保存后跑 cxu 插件 `cxu sync` 热加载进 `/model`
  （sync 失败明确报错，不假成功）；masked key 回传不冲掉
  key 池。
- Gateway/Token 统计同步：`/api/gateway/*` 聚合同一份
  `cxu-requests.jsonl`（含 `.1` 轮转），费用按 TUI 价格簿
  （手设 > OpenRouter > 日志 costUsd，阶梯/币种分组，
  CNY 进 costsByCurrency/costText）；`/api/thread-usage` 与
  `/api/usage/summary|ledger` 从 session 历史同口径聚合
  （与 TUI sidebar Token usage 同源）。Session Status 面板
  （2027-01-01）走 `GET /api/project-usage?threadId=` 三层
  聚合（lastTurn/thread/project，同 project 全部 session）：
  input/output/reasoning/cache read/cache write 分项 tokens、
  分项 cost（costBreakdownUsd）、cache rate 六档色与 sidebar
  同口径；未计价步省略 costUsd 并计 unpricedCount，面板显
  — 不假 $0，CNY 价格不冒充 USD。前端原版卡片只有总
  tokens/turn in/out/三层 cost，细项以 detail 行承载；
  per-model 明细与 CNY 金额原版卡片无字段，未硬塞 UI。日志无 reasoning/
  costBreakdown/endpoint/cli 归属字段，回 0/默认值明列。
- Settings 左栏暂时只保留 Relay / Gateway Stats / About
  （用户令，其余导航隐藏不删代码，默认落 Relay）；About
  显示 ococ 内部版本（`GET /api/about`，与 stale-serve
  检测同源）+ 对齐上游 opencode 版本 + 说明。
- 验证：`bench/cxu_web_relay_stats_check.py` 真 Chromium
  全流程（免密进主界面→Create Full Auto Chat 落盘→
  Settings 三项→Relay 见预置 subq→Gateway 数字与预置
  日志/价格簿一致→About 版本一致）+ 单测扩展。
- 残留未实现（明列）：explorer 文件变更类路由、ssh workspace、forward-settings/
  egress/connectors 等面板 stub、member 余额账单（usage
  页为 session 支出聚合，balance=null 不编造）、Win32
  config_dir 分支、ensure-agents 污染行清理。

### 10.7 composer 同步可选（2026-12-31，用户令）

- composer provider 列表（`GET /api/providers`）= relay
  渠道（同一 `cxu.json`）+ opencode 目录 provider（同一
  `/api/model` 口径：free 模型与 TUI 已连接 provider），
  目录项投影为 keyless 分组，只带 id/name/模型名，目录
  settings（apiKey/baseURL）恒不下发；relay sync 入口
  （cxu-*）不重复出现。选择目录 provider 发送时直达该
  provider，relay 选择走 sync 入口 id，口径与 TUI 一致。
- session 绑定：thread 投影解码 sync 入口 id 回
  providerId/groupId 并带 variant（reasoningEffort），
  cliBackend 默认 mini（此前缺失使网页建的对话重载后被
  历史过滤掉）；`GET /api/thread-runtime` 以 session 模型
  真值覆盖网页持久选择，TUI 切模型网页重开一致，反向
  网页切换经 turn/start 写 session，TUI 打开一致。
  reasoning strength 经 variant 真接（mock 上游收到
  reasoning_effort）。
- 验证：`bench/cxu_web_composer_check.py` 真 Chromium
  三阶段（建对话切模型发送 mock 上游收到所选模型+回复
  渲染、provider 列表含 OpenCode free、重载历史打开
  composer 显示 session 模型、native API 模拟 TUI 切
  模型后重载跟随）+ `test_cxu_web_api` 断言扩展。
- 残留：provider.activate 仍为确认回执（真切换在
  turn/start 写 session）；目录模型 variant 列表未下发
  composer（reasoning 选项为前端固定档，发送按 variant
  透传）；free 模型未真发（禁止打真实上游验证，列表与
  路由口径已验）。

### 10.8 瀑布流格式（2026-12-31 用户截图 AAAA---BBBB）

- 根因：后端从不发 userMessage item（turn/start 响应 turn 无
  items、live 通知无 user 回显），前端唯一 user 行是 composer
  optimistic pending 行，`mergePendingRows` 把它追加在全部
  persisted assistant 行之后且 waiting 不清；历史 turn 又无
  completedAt，前端 snapshot merge 拒绝结算 live turn。
- 修复（只改后端适配层，前端原版不动）：turn/start、turn/steer
  受理后按 cxu 原版顺序发 `item/completed` userMessage
  （id=prompt id=turn id，content text+text_elements、role、
  startedAt 秒），响应 turn 带 items；steer 用 expectedTurnId
  不覆盖运行 turn 映射。历史 turn 带 threadId/completedAt，
  status 按 assistant completed/finish 真值（未完成
  inProgress）。A-B-A-B 由 turn items 数组序 + startedAt 保证。
- subagent/task 工具投影为 `collabAgentToolCall`
  （prompt 简报、senderThreadId、receiverThreadIds/
  agentThreadId=子 session、agentsStates、agentName/Role/
  Status）；live tool 名只在 input.started 出现，适配层按
  item id 记忆 name+input，progress metadata.sessionID 刷新
  卡片使子会话运行中可点开；session.created 带
  parentThreadId/agentNickname。子会话消息只进子 thread，
  不串主瀑布流。
- todowrite 投影为 `plan` item（payload.plan
  [{step,status:pending|inProgress|completed}] + checklist
  文本），live 另发 `turn/plan/updated`，与 TUI sidebar Todo
  同源（session todo 状态）。
- 验证：`test_cxu_web_api`（历史 A-B-A-B 序、plan/collab
  字段、user 回显在 rpc.result 前、live todowrite/subagent
  翻译）+ `bench/cxu_web_waterfall_check.py` 真 Chromium
  四轮（hi/who/todo/subagent）DOM 序断言 + 无 waiting +
  重载历史序。

### 10.9 分享接收/导出（2027-01-01 用户令）

- 原版流程：前端 `relayShare.ts` 自行加解密
  （`cxu-niumao-` + base91(flag|salt16|iv12|
  AES-256-GCM(PBKDF2-HMAC-SHA256 150000，flag=1
  deflate-raw))，与 TUI `/cxu-share` 同格式互通；
  导出先拉 `GET /api/provider/details` 全量 provider
  再加密；导入解密后盖 `sharedImport`、同 id 改名
  `（分享）` 副本（web 原版口径，覆盖/跳过选择是
  TUI 口径），以 relay-config bundle 落 `cxu.json`
  并 sync 热加载。composer 粘贴分享串自动弹导入框，
  Relay 页有「导入分享」按钮，行内分享图标导出。
- 缺口：details 此前走 masked 投影（sanitize 剥
  apiKey/group keys），web 导出的分享串里没有密钥，
  编辑预填也拿不到 key。原版 details 是 admin-only
  全量 ProviderConfig（`providerStore.get`）；现
  `provider_details_json` 回全量 + 默认值 +
  apiKeyPreview，与 includesSecrets 导出同暴露级、
  token 门控，列表投影仍 masked。
- 验证：`test_cxu_web_api`（details 全量、list
  masked、share bundle 导入落 store 带 key +
  sharedImport、响应 masked）+
  `bench/cxu_web_share_check.py` 真 Chromium（错密码
  显「分享内容或密码无效」、正确导入可见、同 id
  副本、导出串 node 解密 key 完好、relay 目录可选）。
### 10.x composer 已有功能入口（2027-01-01 用户令）

- composer 工具条新增 ococ 功能入口（deviation：原版
  composer 无此按钮，按原版工具条风格最小添加）：
  全局记忆 /memory 与 savm-safe 为真开关，读写与 TUI
  同源 store（opencode.json experimental.home_memory、
  savm-safe.json enabled 保留 categories），接口
  `GET|POST /api/composer/entries`，失败显式报错不假 on。
- priten 自动追问、cxu-save 省钱压缩为本会话不持久化
  功能，web 不假装开关，点击插入 slash 模板；swarm
  同为命令入口；icon-mean 弹图标含义表（核心注册表
  口径）。
- 已有入口盘点：附件/图片/链接/thread 提及/apps、
  commands 菜单（compact/swarm/goal/plan/fast/status/
  stats/diff/review/rename）、Skills、权限 preset、
  瀑布流模式、VM/增强/JEV、model/relay/group/variant、
  cwd chip 均为原版位子既有实现，本节未动。
### 10.8 工作目录切换（2027-01-01，用户令）

- composer 目录 chip 可点击打开 workspace picker（最近目录/
  Browse/路径输入，原前端流程）；picker 确认持久化 cwd 时
  后端同步 `session.move`，已有会话换目录即时生效（active
  时走 move inbox handoff，下个 step 工具在新目录执行），
  session `location.directory` 与 TUI 同一份真值，刷新保持
  （GET thread-runtime 以 session directory 为准覆盖 web
  持久化 cwd，SSH 远程 cwd 不动）。
- 新建会话 `thread/start` 的 cwd 校验后绑
  `location.directory`（`~`/相对路径解析，不再静默丢弃）；
  `turn/start`/`turn/steer` 携带的 cwd 与 session 目录不
  一致时先 move 再受理 prompt。目录不存在/不是目录明确
  报错（picker 400、turn 失败），不假成功、不静默回旧目录。
- 两个真机坑已修：`session.move` 同步 stored session cwd
  （`$opencode_experimental_cwd`，工具执行目录以它为准，
  只改 location 工具仍在旧目录）；thread-runtime 的 PUT
  是全量 selection 持久化、cwd 是可能过期的快照，PUT 不
  move 且过期 cwd 改写为 session 真值（否则 picker 切完
  下一次 selection 持久化就把目录切回去），只有 PATCH
  （picker 确认的 workspace metadata 写）move。picker 确
  认后前端同步更新 selection 与 history catalog，chip
  立即显示新目录。
- 验证：`test_cxu_web_api` 目录用例（绑定/move/同目录不
  move/无效不受理/SSH 透传）+
  `bench/cxu_web_workdir_check.py` 真 Chromium（chip→
  picker 切目录→bash marker 落新目录→无效目录报错→切回
  原目录 marker 落回）。
## Composer slash 命令全支持（2027-01-01）

用户令：cxu-web composer input 支持所有已有 /slash 命令。此前
前端只解析 cxu 自带 codex 风格命令集，其余 /name（如 /models、
/undo、/cxu-replay）落成普通 prompt 发给模型。

- 后端 `lib/cxu_web_api.ml` slash 目录（原版注册表 + 用户新增
  + cxu/swarm/savm/priten 插件命令）三类分发，turn/start 拦截：
  - 真通（dispatch 同 TUI handler）：help、models/model、
    agents/agent、variants、sessions、new/clear、compact、
    rename、fork、undo（revert/stage 最后 user 消息）、redo
    （DELETE revert）、cd（session/move）、diff、export、
    usage/stats/status、kill-currentsession。
  - 服务器命令（POST /api/session/:id/command，session.command
    同 TUI）：goal、init、review、automation 及 config/custom/
    MCP 命令；未知名字先试此路，CommandNotFound 才报未知，
    不进模型。粘贴路径（/mnt/e/projects，参数含 /）仍是普通
    prompt。
  - TUI 面板类（connect/themes/settings/mcps/skills/plugins/
    editor/timeline/find/copy/terminal/worktrees/open/
    automations/highlights/update/pair/restart/reload/debug/
    exit/memory/fps/icon-mean/files/btw、cxu-*、cxu-relay-*、
    swarm/swarm-threads、savmtool/savm-safe(-config)、
    priten-rule、opencode、mini、share）：回明确提示去哪
    （web 等价面或 TUI 面板），不假执行、不无声吞。
  结果以一个已完成回合呈现（user 回显 + agentMessage +
  turn/completed，同 TUI toast）：命令回合不进历史，效果持久。
- 前端：composer 输入 / 弹补全菜单（全目录、描述、点击/Tab
  接受），输满命令名+空格显参数提示行（usage+描述）；
  parse 增 backend 类型转发后端分发，/model <arg>、/agent <arg>
  带参真切换（裸命令仍开 web 等价面板）；外部 CLI 后端保留
  原生 slash 转发。bundle 已重建。
- 验证：test_cxu_web_api slash 用例（help/model/agent/variant/
  compact/rename/fork/undo/redo/cd/diff/export/sessions/status/
  goal 服务器命令/面板提示/未知报错/路径不拦截，均断言不发
  prompt）+ bench/cxu_web_slash_check.py 真 Chromium（补全
  菜单、Tab 接受、参数提示、/model 切换、/help、/cxu-replay
  提示、未知命令、undo/redo、/compact、/new，mock 断言 slash
  文本未达模型）。
- 残留：命令回合刷新后消失（同 TUI toast 口径）；/new、/fork
  后端建会话但 UI 不自动切换（前端 /new 走新会话流程、/fork
  结果给 id 从 Conversations 打开）；goal/review 前端 cxu
  语义优先于 ococ 服务器命令；custom 命令补全不在菜单
  （后端按名可跑）。
### 10.9 终端显示 thread/tui + terminal rpc（2027-01-01，用户令）

- 用户截图：OpenCode tab 会话报 `unsupported cxu rpc method:
  thread/tui/start`。前端原版终端全链（ThreadTuiView /
  ThreadTerminalView / 右侧终端）：`thread/tui/start`（按
  thread+backend 去重重附着，restartTerminalId 先杀旧）、
  `thread/tui/stop`、`thread/tui/features`、
  `terminal/create|list|write|resize|read|kill|forget`，
  输出经 `terminal/data {terminalId,chunkBase64}` /
  `terminal/exit {terminalId,exitCode}` 通知推 xterm.js。
  后端适配层真实现（`lib/cxu_web_api.ml` 终端管理器，
  复用核心 `Pty` forkpty/ConPTY 注册表），前端不动。
- 命令口径：opencode/mini/freehand/opencode-v2 跑 ococ
  本体 `--session <threadId>`（session 自带模型，ococ
  TUI 无 `--model` flag；dangerBypass 加 `--auto`），
  同一会话续聊；
  resumeOnly 且 session 不存在回 `resumeUnavailable`；
  外部 CLI 跑 PATH 已装二进制（fresh，未做各 CLI resume
  语义），未装回大白话错误不假启动；plain terminal /
  右侧终端无 command 跑默认 login shell，command argv
  原样执行。`terminal/read` 回 tail（≤64KB，lossy UTF-8）
  + 全流追踪的 mouseMode（`1003;1006` 形），重附着恢复
  鼠标模式。
- 生命周期：PTY 服务端常驻（unmount/切 tab 重附着，原版
  语义）；Switch to WEB 走 `thread/tui/stop` 杀 PTY 后
  前端重载历史；TUI 子进程是另一进程写同一 store，终端
  退出时插件经通用 host query
  `POST /__plugin-web/session/refresh` 通知宿主刷新 serve
  进程的 session 缓存副本（干净副本丢弃、次读重载；带未存
  本地状态的副本 merge-reload 保本地消息；serve 正在跑该
  session 时不动），否则重载读到 pre-TUI 快照、TUI 轮次
  在瀑布流消失（bench 抓到；0.1.253 后端迁插件进程时
  旧 in-process hook 曾断线，此为接通形）；WS 断开后最后订阅者离开起 grace
  （默认 30s，`OCOC_CXUWEB_TERM_GRACE_S` 可调）回收，
  关页面不留孤儿、短暂重连不断终端。鉴权沿用 WS 层
  （cxu-web enabled + token + site 检查），未鉴权开不了
  PTY；终端即远程 shell，远程访问仍走密码/token。
- 依赖环处理：`Cxu_web_api -> Pty` 后，`Pty` 改用本地
  base64_decode / String.trim，不再经 Machine_link /
  Http_server 回环。
- 验证：`test_cxu_web_api` 终端段（真 PTY create/data
  base64 推送/tail/mouseMode/list/resumeUnavailable/
  未知 backend/grace 回收）+ `bench/cxu_web_terminal_check.py`
  真 Chromium（web 一轮→切 OpenCode TUI 显示会话→终端
  输入发消息→resize 不花屏→Switch to WEB 瀑布流两轮
  齐→关页面 PTY 子进程回收无孤儿）。
- 残留：外部 CLI resume/model/effort 注入未做（fresh
  启动）；agy/kiro `thread/tui/features` mapping 回 null；
  IME 组合输入、图片协议（Kitty/Sixel）透传 xterm 原生
  能力未验；Windows ConPTY 路径同代码未真机验。
### 10.9 右侧面板 + Command Center（2027-01-01 用户令全做）

- 此前现状：复制前端六 tab（Command Center/Explorer/Git/
  Browser/Terminal/Preview）UI 齐全，后端除 Explorer 列目录
  外全是空 stub 或未路由（Git 200 空成功最危险：commit
  假成功清输入）。本节后端真实现在 `lib/cxu_panel.ml` +
  `lib/cxu_web_api.ml` 助手环：
  - Git：`POST /api/workspace/git` 与 WS `ui/git/...` 19
    method 真跑 git 子进程（status porcelain -z/diff/
    history/show/branches/stash + stage/unstage/discard/
    commit/fetch/pull --ff-only/push/checkout/branch-delete/
    stash push/apply/pop/drop）；凭据不抢 tty
    （GIT_TERMINAL_PROMPT=0、stdin /dev/null），错误原样显；
    SSH 工作区明示不支持。
  - Explorer：read/write/create-file/create-directory/
    delete/rename/copy 真文件操作（+ rpc fs/readFile|
    writeFile 回退面）；复制菜单前端接线补齐
    （onCopyWorkspacePath 三层透传，资产已重建）。
    搜索仍为前端已加载目录子串（原版全仓搜索未做，明列）。
  - Terminal transcript：`command/exec` 真子进程 +
    outputDelta 流式通知 + write/terminate；resize 无 tty
    明示空回。常驻 PTY 轨（terminal/...、thread/tui/...）
    是终端节 pty 底座，本节不重复造。
  - Preview：read-file 活；PDF `POST /api/workspace/pdf`
    二进制真回（handle_raw）。
  - Browser：纯前端 iframe，仅 Windows 桌面壳，网页版
    隐藏（原版形态，无后端）。
  - Command Center：orchestration store（dispatches/board/
    inbox/gates 持久化 config dir）、group 群聊（成员
    CRUD ≤12、@定向/广播投递到成员 session、成员回复
    回流时间线）、CLI toggle PATCH/GET 持久化（claude
    slug 对齐 claude-compatible-cli）、setting-assistant
    chat 真环（relay store 选 provider/model 直连
    chat/completions，模型只出结构化 actions，后端执行：
    create_thread 并行派发/race_threads 赛马/
    split_threads 分工/send/read/list thread、toggle_cli、
    add_relay（build/save/sync 同手动面）、set_theme、
    set_preference、set_setting_assistant、remember、
    board/inbox/gates、watch_thread 盯梢）。
  - 外部 CLI 真执行派工（节2）：create/race/split 的
    cliBackend 为 codex/claude/codebuddy/agy/auggie/
    cline/command-code/grok/muse/pi/kilo/kiro/copilot
    时真跑 headless 子进程（codex exec、claude -p、
    kilo run、kiro-cli chat --no-interactive 等，
    prompt 末参、model 透传、cwd 校验、1800s 超时杀、
    stdin 关闭、无 tty）；group 外部成员投递同路，
    回复回群时间线；send_thread 对外部 thread 同
    backend/model/cwd 新跑一轮（不 resume CLI 会话，
    上轮输出不重放）；read/watch 走外部 run 注册表。
    与 cxu-relay 协同：`/cxu-relay-<cli> on` 时用其
    launcher（gateway env+model args+gateway-ensure+
    follow 分组解析）作程序，走 relay 路由不走 CLI
    自有登录；未开 relay 用 PATH 裸 binary 自有配置。
    kiro 例外：launcher 强制 `chat --v3 --tui` 不能
    headless，改裸 kiro-cli + cxu-export env 文件注入
    （follow 分组 launch 解析丢失，用 relay on 时钉住
    的路由）。未装 CLI 明示报错（action error / 群
    时间线 `[<cli> 派工失败] ... not installed`），
    不建假 dispatch。结果回流：finish_dispatch 写
    inbox + board result/error 条目（ococ 系派工同
    步补 board）。不加权限 bypass 旗，CLI 自有配置/
    默认权限生效。assistant 状态快照带
    installedExternalClis，提示词据此选型。
- 明示未做（不假执行）：schedule_task/cancel_schedule/
  chain_threads/open_preview/cancel_watch action 明示
  未实现；receipt/openPreview 下行通知
  未发（前端靠轮询 status/group）；SSH 工作区全套未
  做；Explorer 全仓搜索未做；终端图片粘贴上传端点未
  做。外部 CLI 残留：agy/auggie/grok/cline/
  command-code/muse 的 headless argv 按各 CLI 文档
  print 形式，未在真 binary 验（开发机只有 codex；
  旗错时 CLI 自身 stderr 回 inbox/board，不假成功）；
  超时只杀直接子进程，孙进程可能残留；Windows
  fork 路径同 git 面未真机验；外部 thread 不进
  history 列表（无 ococ store 记录，靠 board/inbox/
  群时间线回流）。
- 节3（2027-01-01）补齐最后 5 个 action，对版原版
  settingAssistant/commandWatch/taskScheduler 契约：
  schedule_task（everySec≥60/cron 5 字段/atMs/at +
  everySeconds/delaySeconds/maxRuns/timeoutMs 别名，
  ≤20 个，持久化 config dir `command-schedules.json`，
  boot re-arm：逾期 >60s 的间隔/cron 从现在重排不补跑、
  逾期一次性仍触发；到时新开隔离 session 真派发，
  run 历史 + lastStatus 落盘）/cancel_schedule
  （cancelled/not found 两形 detail）/chain_threads
  （receipt 巡检 15s/240 次，基线后新回合完成才把
  {output} 模板投递下游，失败终态不串联）/
  open_preview（仅 .md/.markdown/.pdf，推
  `thread/settingAssistant/openPreview {path}`；无活
  客户端明示报错不假成功，原版是静默 fire-and-forget）/
  cancel_watch（nudge+receipt 双模式一并停，cancelled/
  no active 两形）；watch_thread 同步升级原版语义
  （30–3600s、maxChecks 1–200、催促后两停滞自停）。
  receipt 下行通知
  （`thread/settingAssistant/receipt {threadId,kind,detail}`
  + board 留痕）随之接通。明示偏差：cron 仅服务器本地
  时区（非 local 的 timezone 字段明示报错）；route 指
  外部 CLI 或不完整在创建时明示报错（原版静默回退）。
- 明示未做（不假执行）：外部 CLI 后端真执行（codex/claude
  等派工 action 明示报错，mini/opencode 系走 ococ store）；
  SSH 工作区全套未做；Explorer 全仓搜索未做；终端图片
  粘贴上传端点未做。
- Command Center 三残留补齐（对版原版 index.ts
  group/messages + notifyCommandCenterGroupChanged）：
  groupUpdated 下行通知已发
  （`thread/commandCenter/groupUpdated {ownerId:"local",at}`，
  成员增/改/删、消息创建、成员回复落时间线时触发，
  300ms 合并节流尾随一次）；canBroadcast 服务端强制
  （@all/@steer 或 broadcast/steer 旗须 canBroadcast，
  无权限成员无 @提及不得对全群发言，未知 @name 400、
  sender 非成员 404、空群 409、text 1–20000，收件人
  排除发送者，投递文本去掉 @all；无 senderMemberId
  的协调者按单用户管理员放行）；requestId 幂等
  （作 message id 截 128，重放返回既有消息不新建
  不重复投递）；deliveries 真记录（每收件人一条
  `{memberId,status,turnId,error}`，创建 queued、派工
  running、成员回复落时间线 completed+turnId、派工/
  投递失败 failed+error，持久化于 group store，消息
  status 聚合：有 pending 为 running、全 failed 为
  failed、其余 completed；成员回复消息本身无
  deliveries）。
- 验证：`test_cxu_web_api`（git status→stage→commit→
  history、explorer 读/写落盘、board 写读、group 成员/
  消息、toggle 回读、assistant 路由/空消息 400、mock
  CLI 二进制真跑派工 argv/cwd、未装明示、失败 stderr
  回 board、relay launcher 优先、group 外部成员回复/
  未装明示、assistant create/race/split 外部派工、
  canBroadcast 403/404/400、requestId 重放、
  groupUpdated 合并推送）+
  `bench/cxu_web_panel_check.py` 真 Chromium（mock 上游
  127.0.0.1 助手派工 + 五 tab 点击截图）+
  `bench/cxu_web_cmdcenter_check.py` serve 活体
  （mock CLI + mock 助手上游，HTTP 全程，不跑
  Chromium）。
  127.0.0.1 助手派工 + 五 tab 点击截图）。

### 10.10 relay fetch/test/catalog/free 导入（2027-01-01 节5）

- `POST /api/provider/fetch-models` 真实现：口径同 TUI
  `fetch_models_full`（prepareModelsEndpoint 含
  anthropic/gemini/bigmodel/cohere/尾 `#`、authType
  bearer/anthropic/google_api_key/google_query_key/none、
  12s、10MB、data/models/嵌套解析、models/ 前缀剥离、
  去重排序）。表单值优先，缺项回落已存 provider/group
  的 baseUrl/key/protocol（保存后测试按钮不带 key）；
  masked preview key 永不发上游。回
  `{models:[{id}],error,endpoint}`（endpoint 脱敏），
  上游失败 502、缺 baseUrl 400，错误文案中 key 脱敏。
- `POST /api/provider/test` 与 `test-chat` 别名真实现：
  口径同 TUI `test_group`（六协议 pong 请求、
  endpointPathOverride、模型回落 group/default/native/
  fetch/协议默认、多 key 逐个试、回复须含 pong）。
  回 `{ok,model,prompt,message,endpoint,statusCode,
  elapsedMs}`；上游失败 ok=false 明示原因。
- `POST /api/provider/catalog/preview|import` 真实现：
  口径同 TUI `cxu-catalog`（relayCatalog.ts：catalog_url
  公开拉取永不带 Authorization、2MB/15s、success=true、
  normalize+warning、usable_group 派生 catalog:<name>
  分组含 image 组与 billing、counts/changes、merge|
  replace、capabilityCatalog 落 provider、手动同名组
  不劫持、catalogManaged 组保留 keys 等字段、导入后
  cxu sync 热加载）。preview 可无 provider（新建草稿）。
- free-ollama / omniroute-free / d2api：原版上游定义
  （公开 ollama 服务表、CodexUltraFree 分组拓扑）不在
  前端与本仓内（free-ollama 卡在 shared 被
  FREE_OLLAMA_ENABLED=false 关死），不编造上游。
  `free-ollama/import` 接受显式 sourceUrl（或已存
  provider 的 sourceUrl）真导入：TPS 过滤、分组建
  free-ollama provider、模型表内或逐服 fetch、计数
  回 total/eligible/filtered/imported；无 source 明示
  501。`omniroute-free/import`：已存 relay 逐组按自身
  baseUrl 刷新模型（单组失败保留旧模型、全失败 502
  明示），或接受显式 groups/upstream 定义导入（含
  d2api 组）；皆无明示 501（原裸 501 转此明示+真刷新）。
  `d2api/import`：显式 baseUrl 导入/更新 omniroute-free
  的 d2api 组，或刷新已存 d2api 组；皆无明示 501。
  三者导入后均 cxu sync，settings 投影脱敏。
- 密钥只进 0600 curl config/临时文件，不进 argv/日志，
  上游错误回显中的 key 脱敏。端点均在 cxu credential
  门内（is_cxu_http_path）；baseUrl/catalog_url/sourceUrl
  为管理员显式输入，同原版 fetch-models 语义，不做
  SSRF 拦截（本地 relay/127.0.0.1 是合法目标）。
- 验证：`test_cxu_web_api` 新增 127.0.0.1 mock 上游
  全链（fetch 排序去重+Bearer 到达+401 脱敏、test
  存量 key pong、test-chat responses、catalog URL
  preview 无 Authorization+import 落盘保 key、
  free-ollama 501→导入计数、omni 501→d2api 导入→
  sync 刷新→显式 groups 导入）。未跑 Chromium（本节令）。
- 残留明示：omni/free-ollama 默认上游定义仍缺（需
  用户给 sourceUrl/groups 或先以其它方式导入一次，
  之后 sync 真刷新）；cline/freebuff 本地 token 借用
  未搬 web 后端（TUI gateway 有，web test/fetch 对
  该类组无 key 时按 free 组 keyless 尝试）；catalog
  extensions 等未知顶层字段按 TUI 口径不保留；
  fetch-models 不回 modelCapabilities（前端只用 id，
  TUI 面板有）。
### 10.10 Explorer 全仓搜索（2027-01-01 节7）

- 此前 Explorer 搜索只是前端已加载目录条目的文件名子串
  （§10.9 明列未做）。本节后端真实现
  `plugins/cxu/web_search.ml` + `POST /api/workspace/search`
  {cwd, query, includeHidden, limit}（cxu 插件 web-backend，
  鉴权同其它 workspace 路由）：文件名/目录名匹配（相对路径
  子串、大小写不敏感、basename 精确/前缀优先排序）+ 文本
  内容匹配（逐行首命中，line/column/matchLength 为 Monaco
  的 UTF-16 口径，preview 截断窗口保命中可见、非法 UTF-8
  替换 U+FFFD）。
- 忽略规则：.gitignore 全语义子集——嵌套目录逐级、否定
  `!`、仅目录 `/`、锚定 `/` 与含斜杠模式、`**`、`*`/`?`/
  字符类、转义；`.git/info/exclude`；工作区是仓库子目录时
  从仓库根到工作区的祖先 .gitignore 一并生效；`.git` 永不
  进入。Hidden 开关关时点文件不搜（.gitignore 本身仍解析），
  开时点文件可搜但 gitignore 仍生效。二进制文件（前 8KB
  含 NUL）只参加文件名匹配。
- 限工作目录内：root=cwd 规范化后遍历，目录软链不跟随，
  文件软链仅真实路径仍在 root 内才读内容；缺 cwd/空 query/
  cwd 不存在一律 400 明示，不回空成功。
- 性能有界：visited ≤60000、深度 ≤32、单文件内容 ≤1MiB、
  总扫描 ≤64MiB、单文件命中 ≤20、结果 limit 默认 200
  上限 500、墙钟 deadline 5s；任一触界回 `truncated:true`
  并带 visitedEntries/scannedFiles/scannedBytes/
  skippedLargeFiles/elapsedMs 统计，不假装结果完整。
  文件名命中优先占 limit，内容命中随后（path/line 排序）。
- 前端：搜索框改为全仓搜索（250ms 防抖、AbortController
  +序号丢弃过期响应），结果分 Files/Content 两组，内容行
  显示 `相对路径:行号` + preview；点击内容命中打开文件
  并在 Monaco 中选中命中、revealLineInCenter 定位（每
  nonce 只定位一次，编辑不回跳）；点击目录展开定位；
  无 token 时回退已加载条目搜索（Settings 面）。bundle
  已重建。
- 验证：`test_cxu_web_api` 搜索段（名/内容命中行列、
  gitignore 目录/通配/否定、hidden 开关、二进制跳过、
  外链不读、limit truncated、空 query/缺 cwd/坏 cwd
  400）+ `bench/cxu_web_search_check.py` serve 活体
  HTTP（真 serve + web-backend 插件进程经代理，loopback
  免密为既有口径、非 loopback 走核心代理 credential 门；
  300 文件触 limit、内容命中 path 经 read-file
  打开回读）。本节不跑 Chromium（用户令），前端点击
  定位靠 typecheck + 代码路径，浏览器真机未验。
- 残留：正则/大小写敏感/整词搜索未做（子串口径）；
  `.ignore` 与全局 gitignore（core.excludesFile）未读；
  被忽略目录内的否定再包含按 git 语义不生效（剪枝）；
  SSH 工作区搜索未做（同 §10.9）；Settings 文件面仍
  无搜索框（只有右侧 Explorer）；结果不流式返回，
  大仓靠 truncated + 收窄 query；Windows 下祖先
  .gitignore 的路径分隔符未归一（工作区内 .gitignore
  正常），真机未验。
### 10.10 SSH 工作区（节8，2027-01-01）

- 此前现状：复制前端 SSH 面齐全（sshUtils/useSshWorkspace/
  WorkspacePicker/SystemMetrics badge），后端 `/api/ssh/*`
  全未路由，git 对 SSH 元数据明示不支持，command/exec 与
  fs RPC 忽略 workspace 元数据（会在本地错跑）。
- 本节后端真实现在 `plugins/cxu/web_ssh.ml`（新模块，
  web_panel/web_api 接线，主体零改动）：
  - HTTP：`POST /api/ssh/{list-directory,read-file,write-file,
    create-file,create-directory,delete-path,rename-path,
    copy-path,preflight,ensure-agents,system-metrics,
    install-codex,config-hosts/probe}` + `GET
    /api/ssh/config-hosts`，形状对齐本地 `/api/workspace/*`
    与前端解析器（entries/data 信封/{error}）。
  - Git：`ui/git/*` 带 workspace `{type:"ssh",command,cwd}`
    时同一套 git 逻辑经 runner 抽象在远端执行（status/diff/
    history/show/branches/stash + 全部 mutation；fetch/pull/
    push 300s，其余 60s）；本地路径不变。
  - 终端：`command/exec` 带 SSH 元数据在远端 cwd 执行
    transcript 命令，write/terminate 走既有进程表（stdin
    喂 ssh、terminate 断连接）；`terminal/create` 带 SSH
    元数据时本地 PTY 跑 `ssh -tt` 落远端 cwd。`fs/readFile|
    writeFile` RPC 同样认 SSH 元数据。
  - preflight：ready = 连通 + cwd 存在/可读/可写（文件/
    git/终端不依赖远端 codex）；codexPath/codexVersion/
    appServerAvailable 如实探测供安装对话框与远程线程节。
    连通失败回 200 + ready:false + reasons（前端对话框
    从 data 渲染），不假 ready。install-codex 只在前端
    确认对话框调用时跑固定官方安装命令（Linux/macOS
    远端），无用户输入插值。
  - config-hosts：解析 `~/.ssh/config`（含 Include/通配
    Host 字段继承、首值优先），只回 alias/hostname/user/
    port/configFile，IdentityFile 永不回显；probe 只接受
    config 中已存在的 alias。
- 安全：鉴权沿用 gated `/api/`（loopback 或 cxu
  credential）+ 插件注册 secret，不开新面。ssh 命令
  分词校验后 argv 直 exec、绝不经本地 shell；拒绝
  ProxyCommand/LocalCommand/PermitLocalCommand/
  KnownHostsCommand/PKCS11Provider/SecurityKeyProvider
  与 -A/-X/-Y/-L/-R/-D/-W 及连接串夹带远端命令；
  BatchMode=yes 强制（只走 key/agent，API 不收密码、
  凭据不落盘、命令串不进日志）；远端脚本固定串 +
  路径单引号转义；StrictHostKeyChecking 缺省
  accept-new（TOFU，key 变更仍拒绝），用户显式设置
  不覆盖。文件读写 16MiB 上限与本地一致；delete 拒
  `/`/`~`/`$HOME`。
- 验证：`test_cxu_web_ssh`（mock ssh 记录 argv + 本地
  执行远端脚本：解析拒绝表、文件全家、preflight/
  ensure-agents/install、config-hosts/probe/metrics、
  git status/stage/commit/history、command/exec +
  stdin write + terminate、fs RPC、PTY terminal/create、
  真 ssh 客户端连拒绝端口 connected=false）+
  `bench/cxu_web_ssh_check.py` 直驱 web-backend 进程
  HTTP 全链（无 Chromium）。
- 明示残留（分段未做，不假成功）：
  - 远程线程全家桶未做：`/api/ssh/remote-thread/start`、
    `remote-thread-routes/*`、`thread-bridges/close`
    仍未路由（前端 codexClient 调用会 404 明示）；
    SSH 线程的对话回合仍在本地 session 执行，工具
    cwd 不在远端——这是下一节，不是本节假装完成。
  - 复制前端 `terminal/create` 不带 workspace 元数据，
    故右面板 PTY 在 SSH 工作区仍开本地 shell（后端
    已支持带元数据时 ssh -tt）；前端接线或等上游
    形态裁定。SSH 终端当前真路径是 command/exec
    transcript（原版形态，全屏 TUI 前端已明示拒绝）。
  - 远端假设 POSIX sh（Linux/macOS/BSD）；Windows
    远端 shell 不支持，脚本错误原样显。write-file
    为原地截断写（与本地一致），非原子替换。
  - 真 sshd/真机未验（本机无 sshd，mock 替身 + 真
    ssh 客户端负例）；浏览器真机未验（本节令不跑
    Chromium）。

### 10.11 Explorer Monaco 语言映射 + 主题跟随（2027-01-02，用户令）

- 此前三处代码面（Explorer 编辑器、右面板文件、Settings 文件）
  各带一份约 15 扩展名的 `languageForPath` 副本，其余一律
  plaintext 无高亮；编辑器未传 theme，用 Monaco 默认浅色 `vs`，
  不跟随 cxu-web 深色外观。
- 现共享 `plugins/cxu/web/src/components/monacoLanguage.ts`
  一份映射（文件名 + 扩展名，67 个语言 id 全部实证为 Monaco
  0.55 内置 id 或下条自注册 id）：ml/mli/c/h/cpp/hpp/toml/sql/
  php/rb/swift/kt/scala/lua/pl/r/jl/ex/clj/vue/svelte/scss/less/
  dockerfile/makefile/cmake/ini/env/diff 等全覆盖。
- Monaco 本体无 ocaml/haskell/erlang/toml/vue/svelte/cmake/
  makefile/diff tokenizer（实证 basic-languages 清单）：.ml/.mli
  走 Monaco 自己注册的 fsharp（最接近的 ML tokenizer），
  vue/svelte/astro 走 html，toml/diff/makefile/cmake/haskell/
  erlang 在 `monacoSupport.ts` 注册轻量 Monarch tokenizer。
- 主题：`useMonacoEditorTheme` 按 MUI palette.mode 选 vs-dark/vs
  为 base defineTheme `cxu-editor`，editor 背景/前景/行号/光标
  取当前 palette，自定义主题插件切换时编辑器跟随；三处代码面
  共用（MonacoEditor 包装 + WorkspaceCodeEditor）。
- 验证：`bun scripts/check-monaco-language.ts` 55 例映射 +
  6 个 Monarch 用 Monaco 自带 compiler 编译过；tsc 触及文件
  无新错（全仓既有 6 错不变）；单文件重建
  assets/index.html 20,895,093 B（+14,941 B，gzip 5,592,408 B）。
  真浏览器/真机未验（重型测试走 GitHub Actions boot gate）。
