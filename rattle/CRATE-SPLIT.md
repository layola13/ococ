# duck-rattle crate 拆分分析（S8，2027-01-02，基线 79ccb17）

结论先行：**现在不值得为编译速度拆多 crate**。全量拆分不更快、预编译
`.rti` 全量更慢且二进制变大；增量收益主要来自编译器已有的
`--incremental` 进程内细粒度重编（单 crate 即可，叶子本体改动
0.03–0.08s）。拆分只在需要跨进程/CI 缓存或分片并行构建时才成立，
届时用下文的粗粒度边界 + wrapper root，shard 文件零改动。

计时环境：4 核共享机、同期其他 shard 在编（load 1.2–7.9），绝对值
方差大，只看量级与相对关系。编译器
`~/workspace/local-tools/rattle-3237c1496/rattle`，std 只传预编译
`.rti`，产物 `/tmp/duck-s8`，原型在 `/tmp/duck-s8-proto/`（未入仓）。

## 依赖图（17 文件，97,291 行；grep `use`/`crate::`/`mod::`）

```
db_format(907) ──< db_engine(3254) ──< db_persist(9823) ──┬─< backend(2225) ─< store(5778) ─┐
domain(14408) ────────────────────────────────────────────┼─< reader(5219) ─────────────────┤
tokenizer(2976) ─< fts(13783) ────────────────────────────┼─< serve(11593) ─────────────────┤
sealed(7460) ─────────────────────────────────────────────┘        ▲                         ├─< main(5564)
cli(2770) ⇄ client(5824) ─< lookup(884) ───────────────────────────┘                         │
convert(3498) ───────────────────────────────────────────────────────────────────────────────┘
geopoly(1325)：无人引用（仅 main 的 pub mod 声明，二进制里是死代码）
```

要点：

- **唯一环：cli ⇄ client**。cli 大量用 client，client 反调
  `crate::cli::parse_ocaml_int`（client.rt:173）一处。拆分时二者
  必须同 crate（或先把该函数下沉到 client/新叶模块，属改 shard，
  本轮未做）。lookup 只依赖 client，建议随 cli 同 crate。
- 其余是干净 DAG。无 `pub(crate)`/`pub(super)`（仅一处注释），
  跨模块访问全走 `pub` 项，跨 crate 可见性无障碍。
- domain 自带 `Cell` 等类型、与 db_format 的 `Cell` 是两套，靠
  backend/store/reader 接缝转换；domain 零依赖，是天然叶 crate。
- main 直接依赖 10 个模块（cli/client/convert/db_engine/db_format/
  db_persist/reader/sealed/serve/store），不直接碰
  backend/domain/fts/geopoly/lookup/tokenizer。

## 原型证据（/tmp 副本，未动仓内 shard）

1. **wrapper root 别名法可行**：每 crate 一个新 root 文件
   `pub mod X; pub use duck_<dep>::<dep>;`，shard 里的
   `crate::<dep>::...` 原样解析；main 只把 16 行 `pub mod` 换成
   `pub use duck_<x>::<x>;`。全量 14 crate（每模块一 crate、
   cli+client+lookup 合一）一次 `build` 成功，`--version` 正常，
   二进制 2,877,344B vs 单体 2,877,408B（−64B）。
2. **预编译 `.rti` 路线**：每 crate 五步
   interface/codegen-interface/bodies/export/object 产
   `.rti/.rtc/.rtg/.rts`（同 std 预编译法），依赖须传**全部传递**
   接口（含 std 的 core/os/global/access/alloc/heap），只传
   core,std 会报 `no codegen interface declares the item ...`。
   五步默认单线程，须加 `--threads 4`。
3. **版本校验严格**：本体/私有改动不改变接口版本，下游旧产物可
   直接重链接并吃到新本体（tokenizer 改 stem 行为、fts 产物不
   重编，输出即变）；**任何 pub 接口改动（含纯新增 pub fn）**
   都使下游产物失效，链接报
   ``error: `mid` was compiled against another version of `leaf` ``，
   必须按逆依赖闭包逐级重编。
4. **缓存是手动的**：改了叶源码但不重编其产物，链接照常成功且
   用旧行为（无 mtime/hash 自动失效）。拆分必须自带编排
   （源码 hash + 依赖接口 hash 判定重编集），否则静默用旧代码。
5. **`--incremental`（单 crate）**：启动全量后每行 stdin 触发
   一次、回 `ok`/`failed`。全量 97k 副本实测：无改动 0.004s、
   main 版本串本体改 0.034s、tokenizer 本体改 0.031s、注释改
   0.01s、domain pub const 改 0.37–0.73s。代价：增量产物
   23.95MB（正常构建 2.88MB，不剥离），只能作开发回路，
   发布/验收仍走 `build.sh` 正常构建；且会话须常驻。

## 计时对照（量级）

| 场景 | 单体 | 拆分 |
|---|---|---|
| 全量（97k） | 2.4–6.1s | split-src 一次构建 2.5–3.5s（同量级）；14 crate 并行预编译 4.26s + 链接 main 0.7–1.6s，**更慢** |
| 子集全量（fts+tok+domain+geo，32k） | 中位 1.23s | split-src 中位 1.07s；顺序预编译+链接 3.40s |
| 叶子本体改、跨进程 | 全量重编 2.4–6.1s | 重编叶 crate 0.3–3.0s（fts 0.98/domain 2.96，噪声大）+ 链接 0.23–1.6s，约 2–4 倍 |
| 叶子本体改、常驻会话 | `--incremental` 0.03–0.08s | 不需要拆 |
| 接口改（加 pub fn） | 全量重编 | 叶 + 逆闭包逐级重编，db_format 级联 7 crate/43k 行，可超单体 |
| 二进制体积 | 2,877,408B | split-src −64B；`.rti` 链接 3,188,608B（+10.8%） |
| 缓存体积 | — | 14 crate 产物 21MB，不宜入仓 |

## 建议边界（若将来真拆，粗粒度 10 crate）

细粒度（每模块一 crate）固定成本高：每 crate 五步各重读 std
接口、接口改动级联面大。按「链上相邻合并、环合并、叶合并」：

1. `duck_db` = db_format+db_engine+db_persist（13,984）
2. `duck_domain` = domain（14,408）
3. `duck_fts` = tokenizer+fts（16,759）
4. `duck_sealed` = sealed（7,460）
5. `duck_cli` = cli+client+lookup（9,478，环所迫）
6. `duck_store` = backend+store（8,003）
7. `duck_reader` = reader（5,219）
8. `duck_serve` = serve（11,593）
9. `duck_convert` = convert+geopoly（4,823；geopoly 可考虑直接
   不进二进制）
10. `duck_rattle` = main（5,564）

接口级联（逆闭包）：duck_db→store/reader/serve/main；
duck_domain→store/reader/main；duck_fts/duck_sealed/duck_cli→
serve/main；其余只→main。本体改动不级联，只重编本 crate+链接。

## 风险与前置条件

- 编排器必须做 hash 失效判定（见证据 4），且失败时不留半新
  产物（接口不匹配时编译器会删掉旧输出二进制，实测）。
- `.rti` 链接体积 +10.8%，与体积/Pss 门冲突时需先复核；
  split-src 一次构建无此问题但也无缓存收益。
- 泛型/inline 体经 `.rtg` 导出，下游 object 步须带全部传递
  `.rtg`；漏传即链接期报错，编排须按传递闭包生成参数。
- 拆分后 shard 间新加 `crate::` 引用若跨 crate 需同步改
  wrapper 别名与依赖表，属持续税；单 crate 无此税。

## 建议动作

1. **不拆**。开发回路改用常驻 `--incremental`（或 `--watch`）
   会话触发重编，验收/发布仍 `build.sh` 全量。这一步零代码
   改动、增量收益最大（0.03–0.08s vs 全量数秒）。
2. 若 CI/跨进程缓存成为真需求，再按上表 10 crate + wrapper
   root 落地（main 声明区 16 行替换、新增 9 个 root 文件、
   build.sh 改编排），预期跨进程叶子增量约 2–4 倍、全量不赚
   甚至略亏、体积 +~11% 需验收。

## S4 全量编译构成（2027-01-02，基线 f51da27，快照 101,132 行）

快照在 `/tmp/duck-s4-prof/`（src 逐文件 sha256 清单的 sha256 为
`02195439…`；其他 shard 同期改 src，仓内 src 未碰）。同期 load
1.6–10.8、CPU pressure avg10 最高 ~69%，wall 方差极大，故以子进程
CPU 时间中位为主要指标、wall 中位为辅；各变体交错轮转、每组
warmup 1 + 5 轮。产物确定性已验：默认构建多次及各 threads 档
sha256 全同（`fc163585…`，2,957,584B）。

构成（分步单独跑，默认单线程，CPU 中位；分步有中间文件序列化，
合计大于集成构建）：

| 步 | CPU | 产物 | 说明 |
|---|---:|---:|---|
| expand | ~0.18s | 81KB | parse+宏（body 外） |
| interface | 0.30s | 1.02MB | 前端至接口 |
| codegen-interface | 0.19s | 0.30MB | 布局 |
| bodies | 1.34s | 12.0MB | 前端全量+MIR |
| export | 0.05s | 1.70MB | 泛型/inline 体 |
| object | 1.01s | 15.9MB | codegen+寄存器分配 |
| link | 0.04s | 3.09MB | 链接占比 ~2% |

集成全量 CPU 中位 ~2.06–2.25s（各组），wall 中位 1.89s
（load ~7.5；batch3 load ~1 时 1.54s）。空 crate（同 std 依赖）
CPU 0.02s：启动+std `.rti` 加载+链接地板约占 1%，无可压。
前端+MIR 与 codegen 约各半，链接可忽略。

flag 实验（CPU 中位，相对同组 base）：

- threads：1 线程 CPU 1.82s/wall 2.99s；默认（=4）CPU 2.06s/
  wall 1.89s；2 线程居中；8 线程 CPU 2.39s 无 wall 收益。
  并行 wall 约 1.6 倍、CPU 代价约 +13%，默认已最优，
  `DUCK_RATTLE_THREADS` 封顶钮保留。
- `--fuel`：64/256/4096 与默认**字节一致**、CPU 无差（特化在
  64 已饱和）；16 字节变大 +7.4%、CPU 无差；1/2/4/8 CPU 更差
  且体积 +16–35%；**0 是唯一有收益档**：CPU 1.67s（约 −26%）
  但体积 6,548,392B（+121%），运行时速度未测。只作 opt-in
  开发钮 `DUCK_RATTLE_FUEL=0`，不进默认、不作验收产物；
  冒烟（import/info/integrity/dump/--version 及所产 db 字节）
  与默认逐字一致。
- `--no-debug-assertions duck_rattle`：字节一致、CPU 无差
  （src 无 `debug_assert`/cfg）；启用等于未来静默跳过断言，
  属检查语义放宽，不启用。
- `--search-depth 64`、`--max-macro-steps 65536`：字节一致、
  CPU 无差。`--max-type-depth` 必须与 std 构建一致（128），
  改小直接报错。
- `-O3` 与 `--baseline` 对现预编译 std 包装**不可用**：分别缺
  `core.rtb`/`core.rto`（std 预编译只产 `.rti/.rtc/.rtg/.rts`）。
  将来要 release 优化档，std 预编译须补产 `.rtb`，属工具链侧。
- 死代码：仅 geopoly（1,325 行）无人引用；去掉 `pub mod
  geopoly` 后产物字节一致、CPU 无可测收益（已死剥离）。
  删它属改 src，不在本 shard，且无编译收益，不建议为速度删。
- std 依赖规格不可裁：只传 core+std 报
  ``error: `std` depends on `os`, whose object is missing``。

结论：默认全量已近此编译器 dev 档地板，无免费 flag。真杠杆是
重复相同构建——15 个 test 脚本各全量重编同一 crate。故
`build.sh` 加两个 **opt-in、默认关** 的钮（默认路径 argv 不变、
产物字节一致已验）：

1. `DUCK_RATTLE_CACHE=1` 内容哈希缓存：key = 全部 `src/**/*.rt`
   + build.sh + 编译器/std 产物内容（stat 指纹备忘，避免每轮哈希
   107MB 编译器）+ threads/fuel。hit 先验存档 sha256 再拷出，
   stderr 明示 `cache hit … (no compile ran)`；实测 hit wall
   中位 0.105s（load 6.4，user ~0.03s），约为全量 CPU 的 1/26。
   已验：miss 产物与默认字节一致；注释改动 miss 且产物不变、
   还原后 hit 原 key；存档损坏被 sha 检出并重编自愈；编译失败
   rc=1、无 OUT、不入缓存；fuel0 独立 key；`--incremental`
   绕过缓存。缓存目录默认 `~/.cache/duck-rattle`、保留最新
   16 条。**验收/发布不得开**（hit 不跑编译，不能作证据）。
2. `DUCK_RATTLE_FUEL=0` 开发档，代价见上。

建议：test harness 导出 `DUCK_RATTLE_CACHE=1` 后，15 脚本的
重复构建由约 15 次全量降为 1 次全量 + 14 次 hit；验收轮
显式 unset。是否默认开缓存属协调员裁定，本 shard 不擅自改默认。

## S6 全量编译再压（2027-01-02，基线 5506d3d，快照 103,618 行）

快照在 `/tmp/duck-s6-snap/`（src 逐文件 sha256 清单的 sha256 为
`32f4a392…`；其他 7 线同期改 src，仓内 src 未碰，全部 A/B 在快照
上交错轮转）。同期 load 3.5–9.8，wall 中位 3–5s 不可与 batch4
load~1 的 1.63s 比；以子进程 CPU 中位为主指标。默认产物确定性
复验：sha256 `577dc997bfb0…`，2,979,800B，下表未注明者均与之
逐字一致。

构成复剖（分步 CPU 中位，默认单线程）：empty crate（同 std 依赖）
0.017s；interface 0.258s；bodies 1.460s（t4: 1.637s）；export
0.056s；object 1.015s（t4: 1.399s）。集成全量 CPU 中位
2.29–2.39s（各组），分步合计更高（中间序列化 12MB bodies +
16MB object）。前端+MIR 与 codegen 仍约各半，启动+std 加载+
链接约 1–2%。strace 全量仅 3,047 次调用：futex 等待占系统调用
时间大头，其次 allocator 的 madvise/mmap；read/pread 合计
~0.014s，输出一次 renameat2，无临时文件。IO 与输出方式不是
瓶颈（下表 outdisk/srcdisk/stdtmp 均无收益）。

flag/环境 A/B（CPU 中位，交错，3–7 轮）：

| 变体 | CPU | 产物 | 结论 |
|---|---:|---|---|
| base（默认 threads=4） | 2.30–2.39 | 基准 | — |
| --threads 2 | 2.108（同组 base 2.386，wall 3.31 vs 3.89，load 4–8） | 一致 | 共享机约 −12% CPU；空载默认 wall 仍胜，只作 `DUCK_RATTLE_THREADS=2` 建议，不改默认 |
| --threads 3 / 5 / 6 / 8 | 2.167 / 2.424 / 2.511 / 2.644 | 一致 | 3 居中，≥5 CPU 只涨 |
| --fuel 48 | 2.338（7 轮，base 2.298） | 一致 | 本快照饱和阈值恰为 48（44:+19,728B，40:+23,928B，32:+43,944B）；无收益且阈值随 src 漂移、越界静默变大，不进默认 |
| 去 --library-crates | 2.285（7 轮，base 2.298） | 一致 | 无收益；保留声明语义（未来 src 用 intrinsics/lang item 时不 silently 变检查面） |
| limits 组合压低（search/macro/implied/solver/screening/guarded） | 2.222（3 轮，base 2.228） | 一致 | 无收益且收窄合法程序面，不启用 |
| --edition 2021 / 2024 | 2.37 / 2.40（单轮组） | 一致 | 无收益，不动语义档 |
| --stack-size 1MiB / --table-space 16MiB | ~2.27 / ~2.16（单轮） | **字节变**（同大小） | 砍运行时余量换不到编译速度，拒绝 |
| LANG=C / taskset / MALLOC_ARENA_MAX / MIMALLOC_* / MALLOC_CONF | 与 base 同量级 | 一致 | 无收益（静态 PIE，allocator 环境钮不生效或噪声内） |
| src 在 btrfs / std 拷 tmpfs / OUT 在 btrfs / OUT=/dev/null | 与 base 同量级 | 一致（devnull 无产物） | 热页缓存下 IO 不是瓶颈，不做拷贝 staging |
| --untracked | — | rc=1 | `build` 不接受此钮 |
| duck 只给 std 依赖 | — | rc=1 | `a dependency was built against a core that this crate isn't given` |
| -O3 / --baseline | — | rc=1 | 仍缺预编译 std 的 `core.rtb` / `core.rto`（同 S4，工具链侧） |
| split5 粗拆原型（5 crate 一次 build，wrapper 别名+main 声明变换，/tmp 原型） | 2.218（base 2.286，wall 3.00 vs 3.30，load~6） | **字节变**，2,975,568B（−4,232B） | 收益噪声级；落地须 build.sh 每次生成 wrapper 树+变换 main，诊断路径指临时副本、resident 模式语义破裂，不值得。真拆仍按 S8 结论等跨进程缓存需求 |

结论：one-shot 默认已在编译器 dev 档地板，S6 无新免费 flag，
默认 argv 不变。本轮实际落地的是重复构建路径——cache hit
fork 瘦身（`build.sh`，opt-in 不变）：旧 hit 路径逐文件 `cat`
哈希在 load~6 时 ~184ms、占 hit 大头；改为每文件集一次
`sha256sum`（输出行绑定路径+内容，`-print0|sort -z|xargs -0`
抗空格文件名）、去 `cut` fork、编译器+std 合并一次备忘哈希、
`cp --reflink=auto`。交错 A/B（11 轮，load 3.5–4.4）：hit wall
中位 195ms → 103ms（min 41ms）；miss 的哈希开销同幅下降。
key/memo 格式变更，旧条目只会 miss 一次并按 16 条上限淘汰，
不会误 hit。顺带修一处旧洞：脚本以 basename 入 key，旧版
`cat "$0"` 在仓根以 `rattle/build.sh` 调用时 cd 后解析不到、
脚本内容实际未入 key。已验：hit 产物与默认逐字一致；注释改
miss 且产物不变、还原 hit 原 key；存档损坏 sha 检出重编自愈；
fuel=0 独立 key；编译失败 rc=1、无 OUT、不入缓存；异路径
调用 hit 同 key。验收/发布仍不得开缓存（hit 不跑编译）。

剩余差距（诚实列）：one-shot 地板 = 前端+MIR ~1.46s CPU +
codegen ~1.02s CPU（单线程口径），wall 空载约 1.63s
（batch4）；build.sh 层已无合法手段再压——再快只能靠编译器
本身（前端/codegen 并行效率、-O3 需工具链补 `.rtb` 且大概率
编译更慢、只换运行时）、src 体量、或绕开全量（resident
增量叶子 ~30ms、cache hit ~0.1s@load~4）。dev-only 钮
（fuel=0 −26% CPU/+121% 体积、resident 24MB 产物、cache hit
不编译）均已明示、默认关，不冒充 release。

## S5（第六批）全量编译再复核（2027-01-02，基线 6ce2dd8，106,844 行）

快照 `/tmp/duck-s5-snap/`（src 逐文件 sha256 清单的 sha256 为
`239b8ed8…`；其他 shard 同期改仓内 src，未碰）。同期 load
0.7–11.4 大幅波动，wall 不可与 batch5 空载 1.64s 比；以子进程
CPU 中位为主指标，变体交错轮转 warmup 1 + 5–7 轮。默认产物
sha256 `242064c2604b…`，3,114,112B，峰值 RSS 236MiB，下表未注明
者均与之逐字一致；冒烟 import/info/integrity-check/dump 四产物
（默认/concat/pipeline/strip）所产 db sha 逐字一致。

构成复剖（分步 CPU 中位，单线程步，`--codegen-output`/
`--export-output` 合并步）：interface+codegen-interface 0.193s、
bodies+export 1.430s、object 1.028s、link 0.036s，合计 2.687s；
集成全量 CPU 2.20–2.32s（各组）。前端+MIR 约 53%、codegen 约
38%、interface 约 7%、link 约 1%。并行效率：bodies t4 CPU
1.609s（+13%）、object t4 CPU 1.453s（+41%）——object 并行最
费 CPU，集成构建只有一个 `--threads` 无法分步设档。

新杠杆 A/B（CPU 中位，同组 base 2.319s / 复测组 2.196s）：

| 变体 | CPU | 产物 | 结论 |
|---|---:|---|---|
| --threads 2 / 3 / 6 | 2.224/2.309/2.548；复测 t2 2.114、t3 2.098 | 一致 | t2/t3 CPU 约 −4%、wall 中位不胜默认（t3 持平、t2 更差）；共享机封顶钮已有，不改默认（默认随核数缩放） |
| --notes | 2.348 | 一致 | build 无 notes 输出（仅 library crate），无收益 |
| --processor x86-64-v4+… | — | rc=1 | build 不接受（仅 theorem/verdict） |
| --threads 0 | — | rc=1 | 非正数拒绝 |
| --library-crates core,std | 2.423 | 一致 | 无收益（S6 去整钮亦无），保留全声明 |
| ulimit -s 1MiB / 64MiB | 2.405 / 2.362 | 一致 | 无收益 |
| GLIBC_TUNABLES hugetlb | 2.395 | 一致 | 无收益（静态 PIE） |
| 单文件 concat（16 模块内联生成 3.65MB main.rt） | 2.425 | 一致 | +5% CPU 且诊断指生成文件，拒绝 |
| 手动 pipeline（interface/bodies/object/link 四步） | 单线程步 2.709、t4 步 3.278 | **字节变** 3,257,168B（+4.6%） | 序列化+重解析，CPU +17%/+41%，产物还大，拒绝 |
| 后置 strip | +0.094s wall | 2,882,696B（−7.4%，去 .symtab） | 只换体积、编译更慢；不进 build.sh，发布打包若要小体积自行 strip |
| build.sh 壳本身 | 2.345（同量级） | 一致 | cache 关时 exec 直达，无可压开销 |
| cache hit（opt-in 复核） | wall 中位 0.190s @load~3–4 | 一致 | batch5 空载 0.040s；miss 哈希开销同 S6 口径 |

编译器 strings 未见未文档 env 钮；help 全表复核：build 可用面
只剩 `--feature`/`--env`（src 无 `cfg(feature)`/`env!`）、
`--tests`（加测试只会更慢）、`--seed`（interpret 专用），均无
编译收益面。S4/S6 已测项（fuel/limits/edition/allocator env/
IO staging/split5/-O3 缺 .rtb）未重复。

结论：**本轮无新收益，`build.sh` 不改**（默认 argv、opt-in
cache/fuel/threads 钮维持 S4/S6 形态）。one-shot 地板仍是
前端+MIR ~1.43s + codegen ~1.03s CPU（单线程口径）；再快只能
靠编译器本身（尤其 object 并行效率与前端）、src 体量，或绕开
全量（resident 增量、cache hit）。strip 的 −7.4% 体积是唯一
新量化项，属打包取舍非编译杠杆，未擅自启用。
