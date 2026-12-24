# Lite 拆分需求文档（草案，未实现）

状态：**仅需求文档，未实现、未排期。** 用户 2026-12-24 决定暂时不拆，
本文档供后续评估决策。文中数字分「实测」与「估算」两类，估算不得当结论引用。

## 1. 背景与问题

- ococ 全功能版 idle RSS 实测（2026-12-23，160×45、温 HOME、静置 15s）：
  PIE 默认版 **24–25 MiB**，非 PIE 实验构建 **20.6 MiB**。
- 用户目标：idle 先定 **16 MiB**，长远 ~10 MiB；每减少一个阶段提交一次。
- 已完成的瘦身：catalog 懒加载（启动不解码）、trim_file_text/data 全档位、
  i18n 懒加载、minor heap 512KB、space_overhead 15、malloc 单 arena、
  idle compaction slack 1MB。idle 已从 48 MiB 降到 24–25 MiB。
- 剩余地板构成（实测，PIE / 非 PIE）：
  - data dirty 9.8 / 5.5 MiB（含 frametable ~7.57 MiB，PIE 重定位弄脏、
    madvise 丢不掉；非 PIE 时变 clean 可 trim，这就是 -4.7 的来源）
  - text 工作集 ~4.0 MiB（真实代码页）
  - heap ~4.6 MiB（live 3.4，free 0.9）
  - libc 等 ~1 MiB
- 结论：全功能版靠懒加载/trim 已接近地板。**懒加载的代码仍在二进制里**，
  text 页一旦被碰到就常驻，frametable 随模块数增长、与是否运行无关。
  要再往下压，只能让模块**根本不编进二进制**——即 lite 拆分。

## 2. 目标与非目标

### 目标

1. 产出独立 lite 二进制：只保留本地对话核心（TUI + 会话 + 工具 + provider
   直连），idle RSS 目标 **≤16 MiB**（非 PIE 构建口径，见 §5）。
2. 全功能版行为、体积、发版流程**零变化**；lite 是新增产物，不替代全功能版。
3. lite 与全功能版共用同一份源码、同一 session DB 格式（同 HOME 可互换运行，
   不丢 sessions/历史——丢内容是最高优先级事故，见 §7）。
4. 免费模型链路完整保留：sqrequest 外部进程、系统提示词形状不变
   （免费模型绝不能换系统提示词，网关按形状判 429）。

### 非目标

- 不做 ESP32/嵌入式（那是 thin-client 路线，另行评估）。
- 不追求 lite 与原版 1:1 全表面：lite 明确是阉割版，缺失功能要在
  `--help`/启动提示里明说，不能静默装死。
- 不改插件体系；lite 是否支持插件见 §4 待决项，默认不支持。
- 不为 lite 单独维护 fork 分支；必须是同一 main 的构建变体。

## 3. 原理：为什么拆了能减，懒加载不能

| 手段 | 代码在二进制里 | text 页 | frametable/data | idle 收益 |
|---|---|---|---|---|
| 懒加载 | 在 | 碰到才常驻 | 全量在 | 已吃完（catalog 等） |
| trim/madvise | 在 | clean 页可丢 | dirty 页丢不掉 | 已吃完 |
| 不编译（lite） | 不在 | 不存在 | 随模块数缩小 | 唯一剩余大头 |

OCaml 静态链接：被引用的模块全部进二进制，frametable 按模块登记。
删掉一个子系统 = 它的 text + data + frametable 条目一起消失。
serve/web/MCP 等子系统在本地对话路径上从不执行，但它们的页和登记表
一直在付房租。

## 4. 模块去留清单

基线：`lib/` 301 个 .ml、453,246 行（2026-12-24 main `3ff3b51e`）。
行数是源码规模口径，不是体积口径，仅用于估算占比。

### 4.1 必须保留（对话核心）

| 模块组 | 代表文件 | 理由 |
|---|---|---|
| TUI | tui_app (31,932)、tui_message (13,837)、tui_wiring、tui_screens、tui_dialog、tui_sidebar、tui_input、tui_pixel、tui_notty、tui_themes 等 | lite 的本体 |
| 会话/持久化 | sqlite_store、session_*、compaction、instructions | 历史不丢、增量持久化 |
| 工具 | tool_loop、tool_bash 等内置工具、shell_analysis、prompt_attach | agent 干活必需 |
| Provider 直连 | runner_provider、runner_routing、provider_openai/responses/bedrock/media、ai_core、connect、auth_login（API key 路径） | TUI 本地直连模型 API，不经 serve |
| Catalog | models_catalog、catalog_marshal (11,985)、catalog_snapshot (7,865) | 模型列表；可评估 lite 用精简 catalog（见 §6 风险） |
| 平台/基础 | platform、config_load、tui_util、i18n | 启动必需 |
| sqrequest | 独立进程，不内嵌（既有规矩） | 免费模型 TLS 指纹 |

注意：`cli.ml` 33,098 行是单体入口，引用几乎所有子系统，是拆分的最大
工程点（见 §6）。TUI 本地对话不经 serve 已是现状（serve 是给 web/远程
用的），所以砍 serve 不影响本地对话——这是拆分成立的前提，阶段 0 需实证。

### 4.2 建议砍掉（lite 不编译）

| 子系统 | 源码行数 | 砍掉后 lite 的行为 |
|---|---:|---|
| server（serve HTTP API） | 30,657 | `serve` 命令不存在/明确报错；无远程/web 入口 |
| codemode | 11,687 | codemode 工具不可用 |
| MCP | 11,342 | MCP server 不连接；配置里有 MCP 时明说不支持 |
| browser 工具/RPC | 8,883 | browser.* 工具不可用 |
| machine_link | 6,997 | 机器互联不可用 |
| generate_ops | 5,823 | 媒体生成不可用 |
| oauth_exec | 5,292 | OAuth 登录不可用，只留 API key（/connect 粘贴 key） |
| web UI bundle | ~4,761 | 无内嵌 Web UI |
| acp | 3,536 | ACP 协议入口不可用 |
| console_watch | 2,090 | console 监听不可用 |
| 合计 | **~91,000（lib 的 ~20%）** | |

### 4.3 待决（砍了更小，留了更完整）

| 子系统 | 源码行数 | 取舍 |
|---|---:|---|
| mini 前端 | 11,217 | mini 本身是低配向前端；lite 若定位纯 TUI 可砍，若定位「小机器全家桶」应留 |
| 插件宿主 | 8,760 | 砍掉省体积，但插件是新功能唯一合法载体；lite 用户装不了插件需明说 |
| catalog 全量 embed | ~19,850 | 精简到常用 provider 可再省，但 /connect 列表变短、与原版不一致 |
| provider 长尾 | 未单列 | bedrock/media 等低频 provider 砍掉省多少需实测 |

## 5. 体积与内存估算（估算，非实测）

基线实测：0.1.192 linux-x64 包 12,906,716 B；strip 后二进制约 37 MB
（0.1.189 口径）；idle PIE 24–25 / 非 PIE 20.6 MiB。

砍 ~20% 源码（§4.2）后的估算区间：

| 指标 | 全功能版（实测） | lite 估算 | 依据 |
|---|---|---|---|
| strip 二进制 | ~37 MB | ~30–32 MB | text/data/frametable 同比缩，catalog embed 不变摊薄 |
| linux-x64 包 | 12.9 MB | ~10.5–11.5 MB | gzip 后比例近似 |
| idle RSS（PIE） | 24–25 MiB | ~20–22 MiB | text 工作集 -0.8~1.5、data dirty -1~2 |
| idle RSS（非 PIE） | 20.6 MiB | **~16–18 MiB** | 同上叠加 frametable 变 clean |
| idle RSS（非 PIE + 砍 mini/插件） | — | ~14–16 MiB | 再砍 ~20k 行 |

要点：

- **单靠拆分、保持 PIE，压不到 16**；16 目标需要 lite + 非 PIE 组合。
  非 PIE 代价：失去 ASLR、Android 不能用（bionic 拒绝 ET_EXEC），
  所以 lite 首发只能是 Linux（及评估 macOS/Windows 的等价开关）。
- ~10 MiB 即使 lite+非 PIE 也达不到（地板里 heap live 3.4 + libc 1 +
  核心 text/data 本身）；10 是更远目标，不在本需求承诺内。
- 一次真实对话的峰值必然高于 idle；lite 宣传口径只能说 idle，
  不能说「16M 机器能跑完整对话」。
- 进程树口径：sqrequest + sqlite3 子进程另算，整树必超 16，
  文档/发布说明必须写清是主进程 idle。

## 6. 实现方案选项（待选，未定）

### 方案 A：dune 库拆分 + 双入口（推荐评估）

- `lib/` 按 §4 切成 `core`（lite+全功能共用）与 `full-only` 两个 dune
  library；`bin/main.ml`（全功能）与 `bin/lite_main.ml`（lite）两个入口。
- cli.ml 拆分：命令注册表改为 core 命令 + full 命令注入，lite 入口只注 core。
- 优点：编译期保证 lite 不含被砍模块（链接器自然剔除未引用模块的前提是
  无全局副作用引用——OCaml 模块初始化副作用会把模块拉进来，需逐个排查）。
- 成本：cli.ml 33k 行拆分 + 共享状态（config/session/plugin 钩子）解耦，
  是主要工作量；全功能版回归风险靠现有 test 套件 + hi 闸门兜底。

### 方案 B：条件编译开关（`OCC_LITE=1` + ppx/预处理）

- 同一份源码，构建时剔除子系统代码块。
- 优点：不动模块结构，起步快。缺点：`#ifdef` 式代码长期腐烂，
  每个新功能都要想 lite 分支，与「扫描查漏」主线互相干扰。不推荐长期。

### 方案 C：独立 lite 仓库/fork

- 明确否决：双份维护必然漂移，违背单 main 原则。

## 7. 风险清单

1. **共享状态耦合**：cli.ml / tui_wiring / config 引用全子系统，
   拆分时最容易把被砍模块以副作用形式拉回二进制（体积没降还以为降了）。
   对策：每阶段用 `nm`/size 实测二进制构成，不看源码行数自嗨。
2. **行为缺失静默化**：lite 里 /connect 选了 OAuth-only provider、
   配置里有 MCP、slash 命令不存在——必须明确报错/提示，不能挂起或装死
   （插件批「只弹帮助」教训同理）。
3. **DB/配置兼容**：lite 与全功能版同 HOME 互换，schema 只能加不能改语义；
   Marshal 缓存类型变更必须 bump schema（0.1.26 段错误教训）。
4. **免费模型形状**：lite 的系统提示词/工具描述必须与全功能版逐字一致，
   工具集变少（无 codemode/browser/MCP 工具）是否影响网关形状判断，
   阶段 1 必须用 iceman 真推理实证，不能假设。
5. **非 PIE 安全取舍**：失去 ASLR 需在发布说明明说；默认全功能版保持 PIE 不变。
6. **发版矩阵膨胀**：lite 若进五平台，CI gate 翻倍。建议 lite 首发只
   Linux x64（+评估 arm64），验证需求真实存在再扩。
7. **维护税**：此后每个新子系统都要决定 lite 去留；扫描查漏补回的原版
   功能若属被砍子系统，lite 永远缺席——需在 GAP 文档标注 lite 例外。
8. **体积收益不及预期**：catalog embed（~1.3MB Marshal + 快照）与 TUI 本体
   占大头，砍 20% 源码可能只换 10% 二进制。阶段 0 先做粗暴实验验证收益，
   不达标就停。

## 8. 验证要求（每阶段）

- 体积：strip 二进制 + 包大小，与同 commit 全功能版同口径对比。
- idle RSS：160×45、温 HOME、静置 15s，主进程口径；同时报进程树口径。
- hi 闸门：真实 TUI + iceman 真推理（free-limit 回复不算通），
  带旧 HOME/旧配置；工具轮次至少一轮（bash 工具）。
- sessions 可见性：旧 HOME 的 sessions 列表完整（190 精简教训：
  瘦身后必须验 sessions 与 provider 列表）。
- stabcheck ALL PASS；定向 test 全过；全量 runtest 走 GitHub Actions。
- 缺失功能报错抽查：`serve`、MCP 配置、OAuth provider 各一例，
  确认明确提示而非崩溃/挂起。

## 9. 阶段划分（每阶段提交一次，符合内存战役规矩）

| 阶段 | 内容 | 出口标准 |
|---|---|---|
| 0 收益实证 | 临时分支粗暴注释掉 §4.2 子系统入口，测二进制/idle | 收益达到 §5 区间下限才继续，否则停并报告 |
| 1 骨架 | dune 库拆分 + lite 入口 + cli 命令注入；lite 能起 TUI 对话 | hi 真推理通；sessions 可见；全功能版零回归 |
| 2 砍净 | 逐子系统切断引用，nm 验证模块确实不在二进制 | idle（非 PIE）≤18 MiB 实测 |
| 3 体验补齐 | 缺失功能明确报错、--help 标注 lite、发布说明 | §8 抽查全过 |
| 4 发包评估 | Linux x64 lite 包 + CI gate；是否扩平台另行决策 | 用户验收后决定是否常态化 |

预估工作量：阶段 0 半天；阶段 1–2 约 2–3 天专注（cli.ml 拆分是大头）；
阶段 3–4 约 1 天。均为估算，以阶段 0 实测修正。

## 10. 待用户决策

1. lite 定位：纯 TUI 阉割版，还是保留 mini 的「小机器全家桶」？
2. 插件宿主去留（§4.3）。
3. 非 PIE + 失去 ASLR 是否可接受（16 目标的前提）。
4. 首发平台范围（建议只 Linux x64）。
5. catalog 是否精简（影响 /connect 完整性）。
