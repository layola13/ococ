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
