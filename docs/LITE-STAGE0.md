# Lite 阶段 0 收益实证（2026-12-24）

分支：`lite-split-16M`（基线 origin/main `984ea661`）。不进 main、不发版。
lite 各目标包随原版同 Release 一起发（用户 2026-12-24）。

## 目标阶梯（idle，主进程口径）

16M → 10M → 8M → 5M → 1M → 512k。分支按目标命名
`lite-split-16M/10M/8M/5M/1M/512k`。8M 以下可弃 free 模型形状约束，
改 NVIDIA/自定义 provider（弃 sqrequest、catalog 全量、provider 长尾）。

## 实测基线（HEAD 4b16229e，release 口径）

- strip：PIE 37,720,168 B / 非 PIE 29,857,768 B；`.rela.dyn` PIE 7.87 MB。
- lib 301 个 .ml，271 个进二进制（30 个已被链接器剔除，砍它们省 0）。
- lib 足迹 25.64 MiB：code 11.95、data 6.31、frametable 7.39。
- 大头：Tui_app 4.24 MiB、catalog blob 2.56、Cli 1.34、tui* 合计 7.68。

## 砍清单收益（nm 符号实测）

§4.2 九组 42 模块：足迹 4.28 MiB（lib 16.7%），descriptor 37,879（21.8%）；
文件节省 PIE 约 5.80 MiB（含 rela 1.28），strip 35.97→~30.2 MiB（-16.1%）。
再砍 §4.3 mini+插件宿主 0.74 MiB：strip PIE →~29.2、非 PIE →~23.2 MiB。

idle 投影（模型，非实测 lite）：被砍子系统 idle 不执行，text 工作集几乎不省，
省的是 frametable/data 脏页。§4.2+§4.3 后 PIE ~22.2–23.3、非 PIE ~19.3–20.0 MiB。
**LITE-SPLIT §5 估算（非 PIE 16–18）偏乐观，离 16 还差 3–4 MiB。**

## 耦合（grep 实测）

- 近一刀切：web（http_server.ml:947 顶层 ref 暗坑）、acp、generate、machine 命令、browser/console（工具 schema 需 stub 保 free 形状）。
- 需切调用点：server（Server_seed.resolve_flags 全 cli、Server_gap 被 TUI 直调）、
  codemode（每轮工具目录必经）、mcp（类型进 tui 回调签名）、oauth（identity 传输层）。
- 枢纽：tool_namespace_wire（env 含 Server_gap+Mcp_wiring，不 gut 则五组拉回）、
  identity（拉 mcp+oauth）、cli_wire（拉 server+mcp+machine）。
- server 组边界须先定：http_server/service/websocket/openapi 去留，否则收益测不准。
- config 零模块引用（好消息）；cli context 类型干净。
- 单 library 无 -linkall：切断保留侧引用，链接器即丢弃，nm 逐组验证缺席。
- 粗暴实验顺序：web/acp/generate/machine/console/browser → oauth/mcp → server/codemode。

## 阶梯可行性

| 档 | 路径 | 判定 |
|---|---|---|
| 16M | 非 PIE（-4.7 最大单项）+ 砍清单（~-0.8）+ catalog 外置/常量页 madvise/heap 懒加载/Tui_app 拆分再挤 3–4 | 勉强可能，靠内存工程不靠砍清单；PIE 基本不可能 |
| 10M | 换 mini/行式 UI、catalog 不内嵌、provider 长尾、cli 瘦身 | 临界，已是 mini-core 新前端 |
| 8M | 弃 free：NVIDIA 单 provider、硬编码模型、极简工具、行式 UI | 可能，strip 估 6–10 MiB |
| 5M | 极瘦 OCaml 裸行式客户端 | 临界（hello 地板 RSS 3.09） |
| 1M/512k | OCaml 不可能（hello strip 1.12 MB/RSS 3.09） | 换语言重写，非 ococ |

## 阶段 0 出口判定

砍清单买到二进制 -19%、idle -1~2 MiB，不达 §5 下限（非 PIE 16–18）。
按文档「不达标就停」本应停；但用户已下令按阶梯推进，故 16M 档改道：
非 PIE lite 包（已有 nopie 变体 idle 17–18.8 实测）+ catalog 外置 +
data dirty 压降 + heap 懒加载，逐项实测挤 3–4 MiB。每阶段提交 + hi 闸门。

## 阶段 1：catalog 外置（2026-12-24 实测）

- 去 embed 实验（stub 两模块，nopile）：strip 29.86→27.18MB，
  idle RSS 18.87→16.60MB（160×45 新 HOME 静置 15s，两测一致）。
  收益大头是模块 init 的 String.concat 堆字符串（anon -2.18MB），
  不是文件页——catalog 懒解码救不了 concat。
- 实现：catalog/catalog.bin（1,478,451B，gzip snapshot + Marshal
  payload，header 带 schema/摘要/计数）随包发在二进制旁；
  lib/catalog_external.ml 懒加载、解码后 release；
  catalog_snapshot/marshal 缩为 loader；缺失/损坏大声报错并回退
  cache/fetch。release/build.sh 打包 catalog.bin（tar/zip/tgz）。
- 外置版实测：strip 27,187,048B，包 11,153,857B，
  idle RSS 16.85MB（16.45MiB）/ PSS 15.44MB，两测一致。
  离 16MiB RSS 还差 ~0.45MiB（PSS 已达标）。
- 验证：test_catalog_bundle 332 providers/10568 models；
  fresh HOME models 出 18 个 nvidia 模型；真实 TUI iceman hi
  真推理回复；stabcheck ALL PASS。
- idle 构成（smaps）：exe 文件页 7.78MB（.data 12.18MB 中脏页）、
  anon heap 6.85MB、libc 1.35MB。下一刀候选：§4.2 砍模块
  （frametable/data）、heap 懒加载/压缩、openapi/web embed 懒化。
  --mem 16/32 实测 idle 反 +0.8MB，不用。

## 阶段 2：砍 §4.2 易切五组（2026-12-24 实测）

切掉 web / acp / generate / console / browser 五组（machine 未切，
见下）。手法：原模块源码保留在 lib/ 供 test， 切断保留侧引用，
链接器丢弃；调用点 stub 到新 lib/lite_stub.ml，缺失功能一律明说
`opencode lite: ... is not included in this lite build`，不静默装死。

- web：http_server 不再引 Web_bundle/Openapi（openapi_snapshot/
  web_shell_snapshot 随之出二进制；未提交的 embed lazy 改动保留在
  源码）。serve 仍在，API 照常；非 API 路径回 404 + lite 明说，
  /openapi.json 回生成版 paths-only 文档；release 包不再带 web/，
  OPENCODE_WEB_DIR 磁盘 bundle 仍可用。
- acp：`opencode acp` 明说 lite 不含（--help/--version/--login
  保留）；cli 的 acp hooks 变 never-installed seam，
  runner_multistep 的 stop_reason 内联。
- generate：generate_image/video/classify 工具定义与描述保留，
  执行明说 lite 不含；serve 的 generate./voice./space. 路由回
  501 lite.unavailable；video recovery 行留给全功能版续跑，
  shell recovery 照常。
- console：console_watch 工具定义/namespace 描述逐字保留、gate
  永不开、执行明说；Console 配置发现保留（http_transport 移入
  lite_stub），只砍 watch 连接与工具。
- browser：44 个 operation 的 name/描述逐字复制进 lite_stub
  （脚本校验与 browser_rpc.ml 一致），input/output schema 为
  generic object stub，gate 永不开（无 attach 路径），
  experimental.browser RPC 与工具执行明说 lite 不含；ACCESS
  deny 规则保留，agent 侧 browser 工具照常隐藏。
- 系统提示词/工具描述未改（system_prompt.ml、tool_wire.ml
  零 diff）；browser/console 工具在全功能版无 attach/未 sync 时
  本就不注册，lite 的模型侧形状与之相同。
- machine 未切：耦合最深（server_gap 状态与 machine 路由、
  tool_namespace_wire 的 machine fs 工具、cli machine 命令、
  push_crypto/sender、pty），且五组已达标，按「能安全切的先切、
  达标即提交」留待下一阶段评估。

实测（nopile，160×45 新 HOME 静置 15s，量 pane 主进程）：

- 砍前（含 embed lazy 改动）：strip 27,187,176B，
  idle RSS 16,896/16,944 kB，PSS 15,612/15,621 kB。
- 砍后：strip 25,202,600B（-1.98MB），包 tgz ~9.9MB，
  idle RSS 15,784/15,804 kB（15.41/15.43 MiB），
  PSS 14,443/14,497 kB。**16M 档达标（RSS 与 PSS 均 <16MiB）。**
- nm 逐组验证缺席：Web_bundle/Openapi/Openapi_snapshot/
  Web_shell_snapshot/Acp/Generate_ops/Generation/
  Video_generation/Ai_media_jobs/Ai_media_outcomes/Server_media/
  Ai_speech/Console_watch/Browser_* 六模块均为 0 符号；
  Machine/Machine_iroh/Machine_link 仍在（未切）。
- 验证：定向 test 全过（par213c/par215/par221、
  runner_multistep、namespace、system_prompt、tool_loop、
  par224/par225、http_server、server_gap、acp、generate_ops、
  ns_wire、execute_tool、codemode_wire、server_handlers、
  par28/par29/par79/par85b/par85d、catalog_bundle）；
  test_model_tools 的 "question no host" 在砍前基线同样失败
  （既有问题，非本次引入）。stabcheck ALL PASS。
  真实 TUI iceman hi：回合 1.5s settle、无崩溃，但回的是
  free-limit 提示（今日免费额度已尽），非真推理——真推理
  待额度恢复后复验；阶段 1 同形状已验真推理通。
- 行为抽查：`opencode acp` exit 1 + lite 明说；serve GET /
  404 + lite 明说、/openapi.json 生成版文档、
  POST /api/experimental/generate/text 回 lite.unavailable。

## 10M 阶段 1：frame descriptor 哈希表缩容 + idle trim-only（2026-12-24 实测）

基线 lite-split-10M `48f76124`（idle RSS 15.41MiB）。依据
/tmp/lite10-profile.md 与 /tmp/lite10-memeng.md：runtime
`init_frame_descriptors` 按 2×descriptor 数建表，159,562 个
descriptor → 524,288 桶 = 4MiB anon 全常驻，load 仅 0.30，
为 idle 最大单项。

- 实现（lib/mem_stubs.c `ocaml_opencode_shrink_frame_descriptors`，
  Gc_policy.configure 中 malloc_tune 之后调用——顺序不可换，
  先 free 4MiB 会抬高 glibc 动态 mmap threshold）：同哈希
  `(retaddr>>3)&mask` 线性探测重填到 load ≤0.65 的最小 2 的幂
  （262,144 桶），逐条 lookup 自检通过才换
  `caml_frame_descriptors`/`caml_frame_descriptors_mask` 并
  free 旧表 + malloc_trim。新表用 calloc 而非 raw mmap：
  Dynlink 后加载 frametable 时 runtime 重建此表并 free 旧指针，
  必须是 malloc 指针（本项目不用 Dynlink、插件进程外，但不埋雷）；
  malloc_tune 后 calloc 本就 mmap-backed。
- 守卫（全失败静默 no-op 保留原表）：编译期仅 OCaml 4.14.1
  精确版本 + Linux/macOS（Windows/其他版本 no-op）；链接期
  runtime 全局 weak 引用，字节码/无符号链接解析为 NULL；
  运行期表存在、桶数 pow2 且在合理界、每项对齐且 retaddr
  非零、节省 ≥256KiB、calloc 成功、自检全过。主线程
  Cli.run 前、runtime lock 内调用，无其他 OCaml 线程；
  幂等。`OPENCODE_NO_FRAME_SHRINK=1` 可关（A/B）。
- idle trim-only：idle_tick 中与 compact 解耦，每 10s 静默窗
  malloc_trim + trim_file_data（不 trim text——tick 路径 1s 内
  全 refault，实测只买 fault churn；收益在 clean data 页）。

实测（nopile strip 25,207,080B，160×45 新 HOME 静置 15s，
量 pane 主进程，三测）：

- shrink 开：RSS 14,464/14,492/14,568 kB（~14.15MiB），
  PSS 13,157–13,282 kB（~12.87MiB），Anon 6,368 kB。
- 同二进制 `OPENCODE_NO_FRAME_SHRINK=1` A/B：RSS
  15,576–15,644 kB，PSS 14,289–14,386 kB，Anon 8,428–8,436 kB。
  即 anon 精确 -2,064kB（表 4→2MiB），RSS 表观 -~1.1MiB
  （文件页方差吃掉一部分，与 memeng 副本实测一致）。
- 相对阶段 2 基线 15,784kB：RSS -~1.3MiB。离 10MiB 还差
  ~4.15MiB，后续靠砍模块/descriptor 与 text 工作集。

验证：--version 2.6.6、--help 正常、fresh HOME models 出
free 列表（catalog 外置加载正常）；test_lite_frame（新增，
configure 后深递归 Gc.compact 栈扫描 + backtrace + 幂等 +
idle trim 路径）、test_catalog_bundle、test_rss 全过；
stabcheck ALL PASS；真实 TUI iceman hi 回合 settle、无崩溃，
但回 free-limit 提示（今日免费额度已尽），非真推理——
真推理待额度恢复复验，阶段 1（catalog 外置）同形状已验通。

## 10M 阶段 2：与正常对话无关全砍（2026-12-24 实测）

用户令：保留对话+工具，其余无关移除，10M 目标。正常对话 =
TUI + 会话 + 工具 + provider 直连 + catalog + /connect API key。
手法同前：切保留侧引用、stub 到 lib/lite_stub.ml、缺失明说
`opencode lite: ... is not included in this lite build`；
gate/工具名/工具定义/工具描述/系统提示词零改动（system_prompt、
tool_wire、tool_namespace 无 diff），只 stub handler 执行。
原模块源码保留在 lib/ 供 test，靠链接器丢弃，逐组 nm 验证
`camlOcaml_opencode_lib__<Module>__` 为 0。

逐组 commit（基线 a4e1397f，idle ~14.15MiB）：

1. cc3727ac machine/push：Machine/Machine_iroh/Machine_link/
   Push_crypto/Push_sender/X25519 = 0。local copy 保留，
   remote/machine.list 明说。
2. cc07a5f7 mcp：Mcp/Mcp_remote/Mcp_wiring/Mcp_skill/
   Mcp_resilience = 0。空 registry，handler 回
   mcp_not_connected 原文；OAuth/PKCE helper 抽 lite_stub
   （当时 /connect 真用，后随 oauth 组一并闲置）。
3. e3582c72 mini+插件宿主：Mini/Mini_live/Mini_service/
   Plugin/Plugin_wiring/Plugin_js/Plugin_ocaml/Plugin_sdk/
   Plugin_transform/Frontend_plugin/Tui_plugin_js = 0；
   Provider_plugins 保留（641 符号）。Mini_service
   permission/form 段、Plugin_transform.State、Plugin
   info/builtin_enabled 抽 lite_stub，hooks 永不触发。
4. c313bf53 artifacts/automations 执行：handler 明说，
   artifact_create 动态描述原文保留（Artifact_provider
   因此保留）。
5. ffcd5181 oauth/identity 执行：/connect API key 核心保留，
   OAuth/command/identity sign-in 明说；已存 OAuth 凭据在
   provider.auth 错误明说 lite 不含刷新、请用 API key 或
   全功能版，不静默用过期 token。
6. 51ab4fda server 实现：Server_gap/Server_handlers/
   Server_events/Http_server/Server_sse/Server9/Server_auth/
   Pty_socket = 0（oauth 组模块随之全 0）。serve/service
   start/restart/status/stop 明说；事件 producer no-op；
   Http 类型/小工具抽 lite_stub；Service client 侧保留
   （--server 远程、url/connection 解析），Server_seed
   核心种子保留（flags/commands/references/skills）。
7. e35f9c4d codemode 执行引擎：Codemode_exec/
   Codemode_ocaml/Codemode_agents_wire/Codemode_fetch = 0。
   execute 定义/input_schema/registry_entries/catalog 生成
   逐字抽到新模块 lib/codemode_catalog.ml（每轮进工具表与
   系统提示词，形状零改动）；Codemode/Codemode_schema/
   Codemode_path 保留；execute dispatch 明说 lite 不含。
   未用 execute_denied 路径（会改工具形状）。
8. 6ca308df run 进程内执行：standalone server 已砍，
   run 改走与 TUI 同一 stream_turn（会话+工具保留）；
   --server 仍走 run_remote 连全功能版。stabcheck ALL PASS
   （echo/python-syntax/sleep5/curl-download/flood-200k/
   daemon-writing，本地 mock）。
9. d5c9bcae simulation/drive：Simulated_provider/Drive_ui/
   Drive_manifest = 0。

实测（nopie strip 20,561,384B，阶段 1 为 25,207,080B，
-4.65MB；160×45 新 HOME 静置 15s，量 pane 主进程，三测）：

- RSS 14,100/14,152/14,224 kB（~13.8MiB），PSS
  12,848–12,924 kB（~12.6MiB），Anon ~6,120 kB。
- 即九组全砍后 idle 表观仅比阶段 1 -~0.35MiB：被砍代码
  多为 idle 不触碰的 text 页，收益主要在二进制体积与
  descriptor 数；idle 大头仍是保留侧（Tui_app/cli 触碰页、
  catalog/heap、frame descriptor 表）。离 10MiB 还差
  ~3.8MiB，需保留侧瘦身（heap 懒加载、catalog、TUI/cli
  工作集），砍无关模块这条路已基本走完。
- 真实 TUI iceman hi：回合 settle、无崩溃，回 free-limit
  提示（今日免费额度已尽），非真推理，如实标注。
- 定向 test：test_ns_wire（含 artifact/automation/machine/
  mcp lite 期望）通过；被砍模块的旧 test（server/oauth/
  identity 等）未逐个改 lite 期望，源码保留供参考。

剩余与取舍：Service client、Server_seed、Codemode/
Codemode_schema/Codemode_path、Artifact_provider、
Provider_plugins、usage_limits、Websocket 保留（保留侧
真用或形状相关）；run --format json 渲染为最小实现
（text delta 直出），与原版事件形状未 1:1，待补。

## 10M 阶段 3：保留侧瘦身（2026-12-24 实测）

基线 198d5f41（idle RSS ~13.8MiB 记录值；本机同口径复测
13,716–13,828kB，160×45 新 HOME、iceman 配置、静置 15s，
btrfs 上量 pane 主进程）。逐项 commit、逐项实测：

1. `-compact` 编译（722fee97，OCC_LITE_COMPACT，build.sh lite
   默认开，dev/test 不开）：strip 20,561,384 → 18,800,904B；
   idle RSS → 13,292–13,300kB（-~0.47MiB，常驻 text）。
2. 嵌入 runtime param（d27a6042）：4.14 ocamlopt 无
   -runtime-param，改 mem_stubs.c constructor 在 caml_startup
   前 setenv OCAMLRUNPARAM h=16384（用户 h= 优先，
   OPENCODE_NO_LITE_RUNTIME_PARAM=1 可关）。A/B 同二进制
   RSS 13,184/13,260 → 12,684–12,720kB，anon -~0.5MiB。
   minor heap 512→256KB（efaf712e，full/128 档）：anon
   -~290kB，RSS → 12,540–12,640kB。space_overhead 15→8 +
   major_heap_increment 固定小 chunk 实测无收益反 +~0.15MiB，
   已回退不提交。
   frame 表 load 0.90 实验（01f760c5）：116,763 descriptor →
   131,072 桶 anon -972kB，但 avg probe 113 逐个 deref 散布在
   4.5MiB frametable 的 descriptor，GC 栈扫描把 ~1.8MiB
   .data 文件页 fault 进 idle 工作集，net RSS +~0.9MiB、
   models +25% CPU。保持 load ≤0.65；保留 hash 序插入
   （max probe 1171→623）、worst-probe abort、
   OCC_FRAME_SHRINK_DEBUG=1 诊断行。
3. 延后 startup 重活（8e644067 + 9d0716a3）：full build_data
   （skills/references/git/workspace/update fetch）等 4s idle
   窗口（catalog 请求或 60s 上限结束等待，对话框 refresh
   按需全量构建）；update fetch 不再由 light 首帧构建触发；
   无 TUI 插件 hook 时跳过重复 light push；idle trim-only
   增加 clean text 页。anon 5,352–5,364 → 5,220–5,248kB；
   RSS 与 10s trim 周期相位相关（9.3–12.6MiB 采样，持续
   工作集 ~12.3–12.6MiB，trim 瞬间值下一帧 refault 不计）。
   sqlite/session 预载保留（home 屏 sessions 列表要用，
   子进程不计主进程口径）。
4. catalog（afc6c4ab）：lite 默认 snapshot_filter（只解码
   free/已配置/已连接/env-key provider，原 --mem 32 行为）；
   fetch 对象解码拷贝与 pre-plugin catalog_base 派生后释放；
   /connect 长尾仍由 known_provider_ids+已配置+凭据列出
   （未连接名称回退为 id），连接落到解码集外 provider 时
   refresh_connected 展开全量 catalog，同会话模型出现。
   实测打开 /model 后关对话框 +12s idle：RSS 19,216 →
   13,024kB，anon 11,880 → 5,432kB。fresh idle 不变；
   models 只列 free 集；/connect 长尾在。
5. Tui_app/cli home 工作集：常驻 text 3.34MiB 归因
   Tui_app 960kB、Tui_wiring 168kB、Cli 148kB、
   Tui_screens 104kB（pagemap+nm）；data 常驻 3.11MiB 弥散。
   主题/i18n/completions 本已懒加载；对话框/设置代码与
   home 渲染同模块混页，trim 已回收 one-off 页。再挤需
   Tui_app 按屏拆分（大重构）或行式 home。
6. 剩余模块再扫：202 个 lib 模块进二进制、足迹 12.54MiB。
   大头均为对话/工具/provider/connect 本体；无关候选
   Tui_automations 69KiB（执行已 lite-unavailable，但与
   Tui_app 对话框逻辑 35 处耦合）、Stats_debug 69KiB、
   V1_migration 91KiB、Claude_agent 136KiB、provider 长尾
   ~264KiB（砍伤 /connect 与对应 provider）。单砍 idle
   收益 <50kB、风险不成比例，本阶段不砍，清单留此。

阶段 3 出口实测（nopie strip 18,805,960B，idle 15s 三测）：
RSS 12,436/12,456/12,508kB（~12.18MiB），PSS ~11,185kB
（~10.92MiB），anon ~5,247kB。相对阶段 2 记录 13.8MiB
-~1.6MiB；离 10MiB 还差 ~2.2MiB RSS（PSS 差 ~0.9MiB）。
构成：text 工作集 3.34 + data 常驻 3.11（脏页 1.05）+
frame 表 2.07 + heap/minor ~1.5 + libc 等共享 ~1.7 RSS
（PSS ~0.38）MiB。下一步判断：保留侧常规瘦身已近地板；
凑满 10MiB 需三选一或组合——musl 静态（RSS 估 -0.6~0.9，
PSS 仅 -0.1，构建体系大改）、Tui_app 按屏拆分+descriptor
砍到 ≤85k 使 frame 表降 1MiB 且不重蹈 probe fault
（需净砍 ~31k descriptor，非小改）、或行式/mini home
（阶段 0 判定 10M 本就是 mini-core 临界）。

验证：定向 test 全过（lite_frame/catalog_bundle/rss/
lowmem2/ns_wire/system_prompt/models_catalog/catalog_fetch）；
stabcheck ALL PASS（本地 mock 工具轮次）；真实 TUI iceman
hi 回合已受理但 sqrequest 子进程 >60s 不退、无回复——
阶段 2 基线二进制同 HOME 同操作完全相同，判网关侧挂起
而非阶段 3 回归（非 free-limit 回复、非真推理，如实标注，
待网关恢复复验）。系统提示词/工具定义/描述零改动。

## 10M 线 B：行式 home（2026-12-24 实测，分支 lite10-line）

基线 lite-split-10M `76a92db5`。lite 默认入口改为行式 home
（lib/lite_line_home.ml）：普通交互启动（无 --session/
--continue/--prompt/--server、双 tty）先落 cooked-mode 行
提示，首帧不触碰 Tui_app home/dialog 页，也不 load_context
（config/sqlite 预载/catalog 全部延后到提交后）；等待期间
报 idle_tick，启动 churn 页由既有 idle compaction/trim 回收。
第一行提交即作为 startup prompt 进正常 root TUI 并
auto-submit 进 transcript，对话/工具/权限/slash 全部走原
路径（slash 行透传，composer submit 分发）；/help、/quit
（/exit、/q）、Ctrl-C 清行、Ctrl-D 退出为行式本地命令。
OPENCODE_LITE_LINE_HOME=0 回全功能 home；显式
session/continue/prompt/server 与非 tty 走原路径不变。

顺带修一处既有竞态：deferred catalog 落地后 catalog_base
被释放，之后跑的 server-plugin load 拿 [] 做 transform 会
把 ctx.catalog 冲空，首轮对配置 provider 报
provider.no-route（--prompt 启动同病，行式提交使其必现）；
apply_server_plugins 改为 catalog_base 已释放时用
merged_base 做 transform。

实测（nopie+compact strip 18,808,456B，160×45 新 HOME +
iceman 配置、空项目目录、静置 15s，主进程 smaps_rollup）：
基线 RSS 12,180/12,236kB、PSS ~10,685kB、anon ~5,264kB；
行式 home RSS 6,400/6,440/6,492kB（~6.3MiB）、PSS
5,166–5,230kB、anon ~4,524kB。idle RSS -~5.75MiB，
10MiB 线以下余量 ~3.7MiB。提交进 transcript 后 RSS 回到
正常 TUI 量级（mock 工具轮后 ~16.8MiB 采样，含 catalog）。

验证：test_lite_line_home（新增）/lite_frame/catalog_bundle/
models_catalog 全过；pty 真机：/help、空行、Ctrl-C、/quit、
opt-out 回 home、/model 透传进 TUI；本地 mock provider 经
行式提交进 transcript 完成 shell 工具轮次（DONE-OK）+
第二轮对话。真实 iceman hi 已受理并 settle，但回
429 FreeUsageLimitError（deepseek free 同样；非真推理，
如实标注，待限额恢复复验）。系统提示词/工具定义/描述
零改动。

## lite10-static 线 C：static/data/heap（2026-12-24 实测）

基线 lite-split-10M `76a92db5`。口径：nopie+compact strip、
160×45、新 HOME、空 cwd、OPENCODE_DISABLE_AUTOUPDATE=1，
量 pane 主进程（sqlite 子进程单列）。基线复测 15s RSS
12,144/PSS 10,701 kB，持续 12,364–12,620，anon ~5,076，
sqlite 子进程 RSS ~5,208/PSS ~3,170 常驻。

1. idle alloc 归零（3df54581，最大项）：`apply_interrupt_timers`
   无条件返回新 record → app state 每秒 fresh → wiring 每秒
   全帧重渲染（插桩实测 57.7k words/s，diff 为空），draw 路径
   text/data 全进 idle 工作集。无 timer 落地时 identity。
   `on_resume_prompt` 每 loop iteration 查 sqlite
   （session_claimed，~2.8k words/s 且子进程永不空闲）→
   门控为换 session/观测到 foreign owner 离开/120s 安全网。
   window title sync 缓存 key。结果 15s RSS 10,008、持续
   ~10,040，minors +2/s → 11s +1（含 memstat 线程本身），
   text 常驻 3,336 → 2,504 kB。
2. sqlite 空闲退出（613238f2）：Gc_policy idle hook 注册表；
   文件型子进程静默 ≥5s（OPENCODE_SQLITE_IDLE_EXIT_SEC=0 关）
   在 idle trim/compaction 窗口 .quit 退出，下次 exec 懒
   respawn（pragma 重施、schema 只首连 bootstrap）。事务中、
   :memory: 永不退；exec ensure+run 单锁段、in_transaction
   在 BEGIN 前标记，hook try-lock 不堵 TUI；显式 close 后
   不 respawn。子进程 15s 前已退出（省 ~5.3MiB RSS/
   ~3.2MiB PSS 进程树口径），主进程持续 9,860 kB。
3. heap/trim（cae53ef1 + request_trim）：minor heap 32k→16k
   words（full/128，anon -~100kB，OPENCODE_MINOR_HEAP_WORDS
   可覆盖）；idle trim 周期 10s→5s（OPENCODE_IDLE_TRIM_SEC）；
   requested compaction 不再等满 compact_every（2s 下限），
   t=10s RSS 15.9→12.4 MiB；startup landing 请求即时 trim，
   t=10s 进一步 9.7 MiB。实验否定项：h=8192/4096 无收益，
   OCAMLRUNPARAM a=1 anon +72kB，MADV_RANDOM 文件映射
   text/data 常驻与不开完全一致（fault-around 不是 idle
   工作集来源），均不保留/不改。
4. static 形状验证：glibc static ET_EXEC（OCC_STATIC=1
   OCC_NO_PIE=1）strip 20,036,424B（动态 nopie
   18,812,008B），持续 RSS 8,124–8,252（动态 -~700kB）、
   PSS 8,120–8,248（动态 +~500kB，libc text 变私有常驻
   2,684kB）；ld 警告 getpwuid/getservbyname 静态 NSS
   需同版 glibc 共享库。结论同阶段 4：RSS 赢、PSS 输、
   体积 +1.2MB，动态 nopie 仍是 lite 候选；musl 静态
   libc 小得多、PSS 罚更小，等 lite-musl CI 数。段对齐
   已 4K，max-page-size 无可挤。

出口实测（动态 nopie strip 18,812,008B）：15s RSS
9,736–9,972/PSS ~8,480–8,574；20–40s 逐秒采样
RSS min/med/max 8,916/9,892/10,428（trim 周期锯齿，
无 trim 对照平 10,712），PSS med 8,465；anon ~4,856
（frame 表 ~2,280 + heap ~1,100 + minor 128 + 栈/brk）。
构成：text 1,868 + data 1,604 + anon 4,856 + libc 等共享
~1,550 RSS（PSS ~170）。离 10MiB：15s 口径与中位数口径
均已进，锯齿峰值 10,428 仍略超。

验证：test_sqlite_store（新增 idle-exit/respawn/事务/
:memory:/close-final）、test_lite_frame、test_rss、
test_system_prompt、test_ns_wire、test_lowmem2、
test_store_wiring、test_tui_live 全过；stabcheck ALL PASS
（本地 mock 对话+工具轮次）；真实 TUI iceman-free hi
回合 1.6s settle、无崩溃，回 free-limit 提示（今日免费
额度已尽），非真推理，如实标注。系统提示词/工具定义/
描述零 diff（未触 prompt/tool_wire/sla/版本文件）。

## lite10 基线冻结 + anon 归因 + 验收（2026-12-24 实测，eb4f2711）

口径：nopie+compact strip 18,814,536B + catalog.bin 同目录；
pty 160×45、新 HOME（iceman 配置）、空项目目录、
OPENCODE_DISABLE_AUTOUPDATE=1；主进程 smaps_rollup/smaps，
t=15/30s 采样，各 5 测。冻结数不带 memstat——实测
OPENCODE_MEMSTAT_FULL 本身扰动 RSS：行式中位 +604kB、
完整 TUI +248kB（每秒 Gc.stat + 线程栈 fault）；Gc 数取
单独 memstat 组（live/heap 不受此扰动量级影响）。

### 冻结基线（中位，括号内 5 测范围，kB）

| 入口 | t | RSS | PSS | anon |
|---|---|---|---|---|
| 行式 home | 15s | 6,344（5,936–6,420）=6.20MiB | 5,208 | 4,460 |
| 行式 home | 30s | 6,344（6,020–6,420） | 5,184 | 4,460 |
| 完整 TUI | 15s | 9,904（9,720–9,980）=9.67MiB | 8,562 | 4,836 |
| 完整 TUI | 30s | 9,900（9,656–9,916） | 8,493 | 4,836 |

RSS 波动来自共享页（libc/text）驻留与否；anon 5 测极差
≤8kB、PSS 极差 ~200kB，是更稳的冻结指标。两入口 t=15/30
均无子进程（sqlite 空闲退出已生效）。Gc（memstat 组）：
行式 heap 0.9/live 0.6/free 0.3/top 1.9 MiB、chunks 2、
minors 10/majors 3/compactions 1；完整 TUI heap 1.4/
live 0.9/free 0.5/top 1.9 MiB、chunks 3、minors ~173/
majors ~23/compactions 2。

smaps 分类（t=30 中位 RSS，kB）：

| 类 | 行式 | 完整 TUI |
|---|---|---|
| anon_other（frame 表+heap 映射+线程） | 3,220 | 3,496 |
| exe .text | 480 | 2,380 |
| exe .data（其中 anon COW 1,024） | 1,024 | 2,024 |
| libc 等共享（PSS 239/274） | 1,396 | 1,676 |
| brk（malloc arena） | 112 | 156 |
| 主栈 | 28 | 84 |
| .rodata+其他+vdso | 84 | 84 |
| 合计 | 6,344 | 9,900 |

行式与完整 TUI 的 idle 差 ~3.5MiB 几乎全在文件页
（text +1,900、data +1,000、libc +280），anon 只差
376kB——行式省的是「不触碰 TUI 代码/数据页」，不是堆。

### anon 归因（idle 逐项对账，kB）

行式 anon 4,460 = frame 表映射 2,064 + heap 映射 1,100
+ .data COW 脏页 1,024 + brk 112 + 主栈 28 + libc anon
64 + 线程栈/arena 顶 ~56 + 杂项 12。
完整 TUI anon 4,836 = frame 表 2,280 + heap 映射 1,100
+ .data COW 1,024 + brk 156 + 主栈 84 + libc anon 64
+ 线程栈等 ~116 + 杂项 12。两式均与 rollup anon 精确
闭合。live（0.6/0.9MiB）住在 heap 映射 1,100kB 内
（heap words 0.9/1.4MiB + minor 128kB；TUI 侧 heap
chunks 部分被 trim 成非驻留，故映射 RSS 小于 heap
words）。即 idle anon 里非 live 的大头是 frame 表
（~2.1–2.3MiB，runtime descriptor 哈希表，行式不执行
TUI 代码也全驻留）与 .data COW 恒定 1,024kB，两项
合计 ~3.1–3.3MiB；malloc arena（brk）仅 112–156kB、
全部栈 ~0.1–0.2MiB、缓存都在 live 内计账，无未解释项。

ember 回合 anon 8.34MiB/live 1.0MiB 的「未解释
4–5MiB」同理对账（本机 ember/iceman 今日均 free-limit，
以 free-limit 回合 + mock 工具轮的衰减曲线核）：回合组装
峰值 anon 12,064kB（heap 8.0/live 4.7/free 3.3MiB，
t+2–4s），idle compaction 后 anon 5,504–5,716kB
（heap 1.9/live 1.3–1.5）；mock 工具轮峰值 anon
12,296（heap 8.5/live 4.6）→ idle+20s anon 5,700
（heap 1.8/live 1.5）。8.34 落在峰值→compaction 的
衰减途中：frame 表 ~2.2 + .data COW 1.0 + heap 驻留
~4.3（live 1.0 + 空置/碎片 ~3.3，compaction 前 chunks
未还）+ minor 0.13 + brk/arena ~0.25 + 栈 ~0.3 +
libc 0.06 ≈ 8.34MiB。结论：未解释项 = heap 空置
（最大、瞬态，idle compaction 后消失）+ frame 表 +
.data COW（恒定、与 live 无关）；不是泄漏，anon 每次
都回落到 idle 4,836（home）/ ~5.5–5.7MiB（回合后
transcript 驻留）。附带观测：回合后 idle 仍有 ~2
minors/s 分配 churn，anon 45s 内 5,700→6,124kB 缓涨；
且 sqlite3（RSS ~5.5MiB）+ sqrequest（4.6–7.8MiB）
子进程回合后 ≥45s 未退出——进程树口径远超主进程，
home idle 的 sqlite 空闲退出在回合后未触发（待查，
本次只测量不改）。

### 验收清单

- stabcheck：ALL PASS（echo/python/sleep/curl/flood/
  daemon 6/6，本地 mock 工具轮）。
- 真实 TUI hi：iceman-free 与 muse-ember-1.1-free 均
  1.1s/876ms settle、无崩溃，回 free-limit 提示
  （"You've used today's free messages"）——非真推理，
  如实标注，待额度恢复复验。
- 工具轮：行式 home 提交 `CMD:echo tui-tool-ok` 进
  transcript，shell 工具执行、DONE-OK 可见、回合 settle。
- sessions 可见：回合后 `session list` 列出新 ses_ 会话；
  同 HOME 重启完整 TUI，home 屏可见该 session。
- 系统提示词/工具定义/描述零改动；未动 sla/版本/main。

## lite10-desc 线（2026-12-24，分支 lite10-desc，未 push）

descriptor 116,786 -> 85,184（阈值 85,196，frame 表
262,144 -> 131,072 桶，load 上限 0.65 不变）。strip
18,805,960 -> 14,823,976B。idle（160x45 新 HOME 15s，多测）：
RSS 11,344-12,208kB、PSS 9,848-10,635kB、anon 3,936-4,588kB
（方差大；anon 中位较砍前 ~4,660kB 降 ~0.7MiB，frame 表
减半收益被加载期活动部分抵消）。对话+工具保留，工具定义/
描述/系统提示词零改动；缺失功能均明说 lite 不含（provider
长尾/claude-agent、stats/debug/upgrade/v1 迁移/FTS/proxy/QR、
automations、custom themes、remote/server、worktree/formatter/
snapshot、diff/terminal/attention/graphics/settings、YAML 全量、
/goal、catalog 网络刷新、sidebar 分区、pair/highlights/
experiments/Go upsell、media viewer/PiP、clipboard paste/
frecency、form 校验引擎、legacy config 全量规范化（保留
provider->providers 最小映射）、date promotions、connect form
presets、PowerShell 分析、persistent PTY、inline image、
layout 持久化、split/settings、session gallery、model 搜索
排名、syntax highlight、split diff/table、CommonMark 全量）。
验证：test_lite_frame/test_system_prompt 等定向 test 过；
stabcheck ALL PASS（本地 mock 工具轮次）；models 本地列表含
iceman-free；stats/serve 明说 lite 不含 exit 1；headless
iceman hi 返回 free-limit（非真推理，如实标注）；TUI hi
无 sqrequest 时明说缺失、无崩溃。test_catalog_fetch 的
network-fetch 用例因 catalog 网络刷新砍除而失败（有意行为
变更，未改 test）。

## lite10 集成验收（2026-12-24，分支 lite10-integrate b9314d62）

desc 线 + 行式 home + static 线 + 归因合并后集成复测。构建：
nopie+compact strip（release/build.sh --no-pie -v 2.6.6；
build.sh 版本提取因 cli_wire 改形失效，显式传版，未改版本
文件），strip opencode 14,728,104B、sqrequest 1,430,600B，
ELF EXEC、GLIBC max 2.29、dynsym 249。

- descriptor 复测（OCC_FRAME_SHRINK_DEBUG=1）：84,300
  （阈值 85,196，余量 896，无需再砍），frame 表
  262,144 -> 131,072 桶，saved 1,048,576B，probe
  avg=1.8 max=40。
- idle 5 测（160x45、新 HOME iceman 配置、空项目、
  DISABLE_AUTOUPDATE、主进程 smaps_rollup、无子进程）：
  行式 home t=15/30s RSS 中位 5,196kB（5,088-5,320，
  5.07MiB）、PSS 中位 4,115/4,104kB、anon 3,276kB；
  完整 TUI t=15s RSS 中位 8,864kB（8,444-8,912，
  8.66MiB）、PSS 7,367kB、anon 3,432kB，t=30s RSS
  中位 8,588kB、PSS 7,084kB。两入口均 <10MiB。
- 定向 test：test_lite_frame / test_system_prompt /
  test_sqlite_store / test_lite_line_home 全过。
- stabcheck ALL PASS（6/6，本地 mock 工具轮）。
- 真实 TUI hi（行式 home 提交 hi 进 transcript，
  iceman-free）：747ms settle、无崩溃，回 free-limit
  提示（"You've used today's free messages"）——
  非真推理，如实标注，待额度恢复复验。
- sessions 可见：回合后 session list 列出新 ses_ 会话；
  同 HOME 重启完整 TUI，home 屏可见该 session。
- 资产 opencode-fast-linux-x64-lite10m.tar.gz
  （opencode+sqrequest+catalog.bin）6,171,977B，
  sha256 ffead8ff34a7dd4ed4e1148b12651a6ab963cf4bb650b346bc8de296dffc5ef3，
  随 v2.6.6-0.1.193 Release 补发。不进 main、不改版本。
