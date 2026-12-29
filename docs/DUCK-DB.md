# ococ 数据库侦察报告（duck-db 第一阶段）

时点 2026-12-19 16:40 后。克隆 layola13/ococ 至 ~/workspace/ococ，
浅克隆头 9bf8f23（chore: register test_dupsend, bump 0.1.59，0.1.59），
本地分支 duck-db 已建（未推送）。

## 真实数据库用法

- 后端：lib/sqlite_store.ml（3638 行）以系统 sqlite3 CLI 长驻子进程
  为后端（docs/SQLITE.md 记选型：零新 OCaml 依赖、真 SQLite 语义；
  OCaml sqlite3 绑定因缺 libsqlite3 头未用）。API 形状按绑定后端设计，
  换后端不改调用方——这是我们的替换接缝。
- 库文件：原版同名 opencode.db，WAL + synchronous NORMAL +
  busy_timeout 5000 + cache_size -64000 + foreign_keys ON，文件及
  -wal/-shm 收紧 0600；:memory: 内存库。持久化是硬需求。
- schema：33 张表（sqlite_store 建表口径），38 个索引，21 处
  REFERENCES / 19 处 ON DELETE CASCADE。列数：session_v2 37 列、
  automation 23、session_asset 21、artifact/project 14、blob_v2/job
  12，其余多在 8 列内（kv 4、credential 9、session_message 7、
  session_part 8、event 6、permission 6）。
- migrations.ml（2186 行，57 处 CREATE TABLE）：原版 migration 链
  复刻，含表重建（__new_*）、CTAS、foreign_keys 开关。
- 查询形状（sqlite_store+migrations+kv+blob_store+session_search
  计数）：SELECT 59、INSERT 36、UPDATE 36、DELETE 42、JOIN 14、
  GROUP BY 3、UNION 4、EXISTS 字面 127（含 IF EXISTS）。事务
  BEGIN/COMMIT/ROLLBACK 28 处引用，append_message/save_session
  单事务。session_search 用 FTS5 虚拟表 + MATCH + bm25 排序。
- 数据形状：session_message.data / session_part.data / credential.value
  / kv.value 均为 JSON 文本，长度无界（消息正文、tool 输出可达
  KB–MB 级）；blob 表存文件内容。行数无界（消息/part/event 持续增长，
  list 默认 limit 50、event_log_read 默认 limit 512）。
- 调用方：Sqlite_store. 引用遍布 server_gap(81)/store_wiring(53)/
  session_deep(49)/v1_migration(48)/cli(44)/blob_store(36) 等
  20 个文件；入口 Store_wiring.open_default（cli 两处）、
  cli_wire 两处 open_store ~schema:false。
- 并发：单进程长驻 CLI + busy_timeout，隐含多进程同库（WAL）预期。

## 对照我们引擎（ocaml-sci chouxiaoya-db a304ecd，单元94）

界：每 db 四表、每表 ≤8 列 ≤32 行、格 text/blob ≤31B、SQL ≤511B、
名 ≤15B；语义面已含 JOIN/LEFT JOIN/子查询（含相关）/UNION/事务/
SAVEPOINT/索引/约束/UPSERT/RETURNING/DEFAULT/CHECK/ALTER/CTAS/
VIEW/触发器（单元95在途）。无持久化（open 不落盘、close 丢表）、
无 FOREIGN KEY、无 FTS、无 PRAGMA 面。

## 缺口清单（真实用法超界处）

1. 持久化：opencode.db 文件 + WAL + 重开恢复——我们完全没有，
   这是替换的第一硬缺口。
2. 表数 33 vs 4；列数 session_v2 37/automation 23/session_asset 21
   vs 8。
3. 格长：JSON data/blob 无界 vs 31B——数量级差距。
4. 行数无界 vs 32。
5. FOREIGN KEY 级联、partial index、FTS5/MATCH/bm25、PRAGMA、
   migration 表重建链——均无。
6. 多进程并发同库（busy_timeout/WAL）vs 单进程内存槽。
7. SQL 文本：schema/migration 语句远超 511B。

结论：现界引擎不能直接顶替 opencode.db 全库；可先顶替的是
小表小值子集（kv 的 4 列形状、credential 9 列近界、machine 3 列、
account_state 3 列），且须先补持久化。扩界排法建议：
持久化（文件格式+重开）→ 格长/行数/列数/表数扩界 → FK 级联 →
FTS 或搜索降级方案 → migration 兼容。

## 本阶段落地

- duck-db 分支：lib/duck_db.ml 有界表引擎适配层（按我们引擎界：
  四表/8列/32行/31B，超界诚实报错）+ kv 语义（get/set/delete/
  prefix scan）实现于其上，test/test_duck_db.ml 独立测试；
  证明 kv 真实形状可跑在我们界内（值 ≤31B 时），超界路径明记。
- 全量构建受 notty 依赖限制（本机 switch 无 notty），见交回读数。

## 第二阶段（2026-12-19，持久化切片）

- 扩界（适配层先行，sci 引擎界未动）：表 4→16、列 8→16、
  行 32→4096、格 31B→64KiB、名 15B→63B。对准 kv 真实量级
  （JSON 值 KB 级、键数百级）；超界仍诚实报错，拒绝的 replace
  不丢旧行。
- 持久化：lib/duck_db.ml 新增 save/load/open_file。自有二进制
  格式：魔数 DUCKDB1 + u32be 长度前缀的表/列/行/格（tag:
  null/int64be/text）+ 16B MD5 校验尾。原子写：同目录临时文件
  写满、fsync、rename，文件 0600。load 全量校验（校验和、界、
  重名表、尾随字节），损坏/截断整文件拒绝、不半载；open_file
  对损坏既有文件报错，绝不静默清空。
- 测试：test/test_duck_db.ml 独立 ocamlopt（5.3.0，unix.cmxa）
  编译运行 39/39 ok：kv 语义、扩界（10KB/64KiB 值、500 行）、
  落盘重开、删除/插入持久化、二进制值（含 NUL）往返、截断/
  位翻转/垃圾/空文件拒绝、0600、无临时文件残留。
- 仍缺口：与原版 opencode.db 文件格式不兼容（自有格式，待
  OCOC 组答复）；多进程并发同库（无锁/WAL）；表数 16 vs 33、
  列数 16 vs session_v2 37、格 64KiB vs blob 无界；FK 级联、
  FTS5、PRAGMA、migration 链均未做；全量 dune 构建仍卡
  OCaml 4.14（effect 标识符），未建 switch，待组内答复。
- 下一步：等六问答复后定格式兼容与构建口径；其后把 kv 调用
  方（Kv.get/set/remove/scan）接到 Duck_db 做真实路径替换，
  再扩 credential/machine/account_state 小表。

## 第三阶段（2026-12-19，kv 真实调用方接线，API 级试验）

定位标注：本阶段是 **API 级试验**，不是可合并替换。同库互读
（duck 文件与 sqlite 互读同一库）是合并硬门槛，本阶段**未满足**：
duck 文件为自有格式，sqlite 读不了；--db duck 时只有 kv 在 duck
文件，其余 32 张表仍在 opencode.db。FTS 降级**显式标注**：
session_search 的 FTS5/MATCH/bm25 仍走 sqlite 未动；若将来整库
替换而 FTS 只能降级，那是降级方案、按组内口径不进主线，本阶段
不声称已解决。

- 启动参数：全局参数 `--db duck|sqlite`（同 --log-level 枚举
  风格，`--db=duck` 亦可，`--` 之后不解析，重复出现末次胜；
  非法值报错退出）。Cli.run 在 dispatch 前消费并
  Kv.set_backend；不带参数默认 sqlite，行为不变。
  OPENCODE_KV_BACKEND=duck 为等价环境开关（--db sqlite 可强制
  压过它），OPENCODE_KV_DUCK_PATH 可指定 duck 文件路径。
- 接线点：lib/kv.ml 内部按后端分发，调用方零改动——
  cli/server_gap/mcp_wiring/tool_namespace_wire/video_generation
  的 Kv.get/set/remove/scan/scan_all 与 Leader_lease 全部经此。
  duck 文件默认 `<opencode.db 路径>.duck`，:memory: 为内存态。
  每次写原子落盘；损坏文件不静默清空（读 miss、写丢弃、stderr
  明记、文件不动）；超界值（>64KiB）丢弃并明记、旧行保留。
- 多进程/lease 原子：文件态操作持 `<file>.lock` 咨询锁并在锁内
  重载文件，Leader_lease claim 的原子 upsert 语义在 duck 进程
  间保持（不降级）；sqlite 进程与 duck 进程持有不同 kv 存储，
  互不协调——这是 API 级试验的已知边界。scan 分页口径与
  sqlite 路径共用同一分页逻辑（prefix 区间、after、limit、
  无效 JSON 占页）。
- 测试：test/test_duck_kv.ml 独立编译（json+duck_db+stub
  Sqlite_store+真 kv.ml，构建命令见文件头）36/36 ok：--db 提取
  八形、默认 sqlite 不建 duck 文件、duck get/set/remove/scan
  分页/scan_all、超界丢弃、lease claim/阻塞/过期/释放、
  跨进程重开读回、无效 JSON、损坏文件不动、--db sqlite 强制、
  :memory:。test_duck_db 回归 39/39 ok。
- 未验证：全量 dune 构建钉 OCaml 4.14.1，本机只有 5.3.0
  （effect 标识符语法错误为既有问题），未建 4.14 switch；
  cli.ml 本轮改动只做 diff 人工核对，未经 4.14 编译。真实
  ococ 子集测试（test_ut_core16/test_server6 等 kv 相关）同因
  未跑，待 4.14 环境或组内 CI。
- 下一步：4.14.1 环境编译 + kv 相关子集测试带 --db duck 跑；
  其后 credential/machine/account_state 小表同法接线；同库
  互读与 FTS 去向待用户/组内定口径，不自行推进。

## 第四阶段（2026-12-19，machine/account_state 接线）

用户拍板走我们的 DB、--db 参数。本阶段同法扩两张小表，
credential 只评估不切。

- 共享状态抽出 lib/duck_backend.ml：--db 提取、后端开关、
  每文件一份状态、咨询锁+锁内重载、原子落盘。kv 改走它
  （Kv.set_backend/extract_db_arg 保留别名，cli 不变）。
  必须共享：Duck_db.save 整文件重写，三表各一份状态会互踩。
- machine：lib/machine_link.ml 的 persist_machine_row/
  persist_invitation(_remove)/persist_key/remove 删除与
  attach_db 加载按后端分发；--db duck 时 machine 行与
  machine.invite:* kv 邀请都在 duck 文件，默认 sqlite SQL
  原样。Duck_db 新增 machine_init/insert_ignore（ON CONFLICT
  DO NOTHING）/set_key/delete/all。
- account_state：OCaml 侧此前无任何调用方（只有 schema 与
  migrations），新增 lib/account_state.ml 作接线点
  get/set/clear 单例行 id=1，按后端分发。FK 到 account(id)
  ON DELETE SET NULL 在 duck 路径不强制（account 仍在
  sqlite），明记缺口。
- 测试：test/test_duck_tables.ml 独立编译 12/12 ok（共享文件
  kv+machine+account_state 共存不互踩、跨进程重开、默认
  sqlite account_state、--db sqlite 强制）；回归
  test_duck_kv 36/36、test_duck_db 39/39。machine_link.ml
  本体过大无法独立编译，只做解析检查 + helper 层测试，
  未经 4.14 全量构建（同前）。
- credential 评估（不切）：9 列在界内（列界16），value 为
  JSON 令牌 KB 级在 64KiB 格界内、行数按 integration 少；
  但语义重：active 切换是 BEGIN IMMEDIATE 多行事务
  （deactivate 全 integration + activate 一行）、删除 active
  后按 time_created/id 降序选 replacement 再事务激活、
  legacy NULL integration_id 行读跳过删保留、排序
  active/time_created/id 双向。duck 路径可用咨询锁+整文件
  原子保存等价多行事务，技术上可切；不切理由是密钥数据
  （lion 不建议先切、komodo 称切前过 muse），且与原版
  同库互读未满足时切 credential 会让原版读不到令牌。
  切的条件：用户/muse 明确放行 + 迁移/回滚方案。
- 仍缺口：同库互读、FTS、FK 级联、4.14 全量构建验证、
  其余 29 表（session 系大表列数/格长/行数超界）。
- 下一步：4.14 环境全量构建 + 相关子集带 --db duck 跑；
  其后 permission/event_sequence 等小表同法，或先扩界
  session_message。

## 第五阶段（2026-12-19，permission/event_sequence 接线）

- permission：新增 lib/permission_saved.ml 分发模块
  （list/insert_ignore/update/remove），cli 的
  permission_saved_load/persist 与 server_gap 的
  permission_saved_rows/update/remove 改走它；--db duck 时行在
  共享 duck 文件，默认 sqlite SQL 原样。FK 到 project 级联
  duck 路径不强制（project 仍在 sqlite），明记缺口。
- event_sequence：新增 lib/event_sequence.ml 分发模块
  （latest_seq/owner/claim_owner/release_owner/append/upsert），
  server_gap asset_follow/record_durable_event、server_handlers
  session_log watermark、v1_migration upsert 改走它。owner
  原子语义不降级：duck 路径 claim/append 在 Duck_backend
  咨询锁+锁内重载下单次读-改-写，外国 owner 阻断 append 且
  seq 不推进；sqlite 路径 claim 是单条条件 upsert RETURNING。
  seq=-1 为已 claim 未有事件哨兵（latest_seq 报 None）。
  event 行本身仍在 sqlite：duck seq 推进后 sqlite 插入失败
  会留 seq 空洞，明记缺口。
- Duck_db 新增 permission/event_sequence 表语义，
  Duck_backend init_tables 同步建五表（共享文件不互踩）。
- 测试：test/test_duck_perm_event.ml 独立编译 25/25 ok
  （sqlite 默认 permission/claim/append/release、duck
  insert-ignore/排序/update/remove、owner claim 阻断、外国
  owner append 阻断不推进、upsert only_raise、跨进程重开、
  --db sqlite 强制）；回归 test_duck_kv 36/36、
  test_duck_tables 12/12、test_duck_db 39/39。大文件
  cli/server_gap/server_handlers 5.3 解析仍卡既有
  effect/action 关键字（非本轮行），未经 4.14 全量构建。
- session_message 扩界评估（下一步）：7 列在界内，但 data
  JSON 无界（正文/tool 输出 KB–MB，超 64KiB 格界）、行数
  无界（超 4096 行界）、FK 到 session_v2 级联、28 处
  SQL 引用含分页/排序。切之前须先扩格长与行数（或分片
  存储）并定 FK 口径，不能同法直切。
- 仍缺口：同库互读、FTS、FK 级联、4.14 全量构建、event
  行与 seq 跨后端原子、其余大表。

## 第六阶段（2026-12-19，扩界 + session_message 接线）

- 扩界（适配层）：行 4096→65536、格 64KiB→1MiB（表16/列16/
  名63B 不变）。行存储改 newest-first + row_count，insert O(1)；
  session_message 加 id/max-seq 索引缓存（append/get O(1)，
  update/delete 失效重建），否则填满 65536 行是 O(n²)。
- 整写成本实测（本机 5.3 独立 bench）：65536 小行文件
  6.4MB，fill 0.17s、save 0.21s、load 0.10s；满表时单次
  append+save 仍整文件重写 0.17s。1000×10KB 文件 10.3MB
  save 0.16s/load 0.07s；100×1MiB 文件 104.9MB save 1.69s/
  load 0.60s。即每次写成本 ∝ 全库字节数而非变更量，长会话
  每条消息落盘都要重写整个 duck 文件——这是当前格式的
  主要成本缺口，后续须增量/分片格式才能进主线量级。
- session_message 接线：Duck_backend 改 path+token 形断与
  Sqlite_store 的模块环（调用方同步）；sqlite_store 核心
  append_message/messages/get_message/update_message/
  delete_message/save_session/message_seq/remove_session 按
  --db 分发，默认 sqlite 原样。duck 路径行在共享 duck 文件，
  assistant parts 内联 data（无 session_part 行，decode 合并
  内联 content），session_asset/blob_ref 索引维护仍走 sqlite
  脚本，save_session 整历史重写 duck 行（预校验界、超界
  诚实报错不半写）。
- FK 不强制明记：session_message→session_v2 级联 duck 侧
  不强制（remove_session 主动删 duck 行；绕过它的 session
  删除会留孤儿行）。session_search FTS 触发器看不到 duck
  行；直连 SQL join session_message 的读者（fork 边界、
  asset revert 子查询、v1 migration、search 计数）仍读
  sqlite、漏 duck 行。append 的 sqlite 侧脚本失败时 duck
  行已落盘（跨后端非原子，同 event seq 空洞口径）。
- 测试：新增 test_duck_session_message 独立编译 35/35 ok
  （语义/分页/类型过滤/显式 seq/1MiB 格/65536 行界/整写
  bench/共享文件 kv 共存/跨进程重开）；回归 test_duck_db
  40/40、test_duck_kv 36/36、test_duck_tables 12/12、
  test_duck_perm_event 25/25。sqlite_store 等大文件只做
  5.3 解析检查 + diff 人工核对，未经 4.14 全量构建。
- 仍缺口：同库互读、FTS、FK 级联、整写成本、直连 SQL
  读者、session_part/session_v2 等其余大表、4.14 验证。
- 下一步：4.14 环境全量构建 + sqlite_store 相关子集带
  --db duck 跑；其后 session_part 或增量文件格式评估。

## 第七阶段（2026-12-19，增量文件格式 DUCKDB2）

- 格式：魔数 DUCKDB2 + 帧记录（u32be 长度 + payload + 16B
  MD5）。首帧快照 S（表/列/行，插入序），其后 append-only
  操作日志 C 建表/I 插入/D 删行（全内容首匹配）/R 换行
  （保行位）。Duck_db 内存 journal 记录 load/上次 save 以来
  的变更（上限 16MiB，超限回退快照写）；save 只 append
  journal 帧 + fsync，写成本 ∝ 变更量。日志段超过快照段
  且超 64KiB 时压实为原子快照重写（tmp+fsync+rename，
  0600）。
- 崩溃恢复/损坏口径：尾帧撕裂（长度/payload/校验不完整，
  如 append 中途崩溃）load 时忽略该尾、下次 save 截断；
  完整帧校验和错、长度荒谬、语义不可能的 op（未知表/
  重复建表/删换不存在行/超界）整文件诚实报错、不半载。
- 兼容：旧 DUCKDB1 整文件格式仍可 load，首次 save 迁移为
  DUCKDB2，其后增量 append。顺带修正 phase6 顺序 bug：
  v1 写行是 newest-first、旧 load 又 rev，每轮 save/load
  行序翻转；v1 load 现按文件序作 newest-first 恢复真插入
  序，DUCKDB2 快照直接存插入序。
- 后端：Duck_backend 锁内 reload 加 stat 缓存（inode/size/
  mtime 未变跳过全量解析），否则每操作重载 5MB 文件仍是
  主成本；他进程 append/压实改变 stat 即重载，咨询锁语义
  不变。
- bench（本机 5.3 独立 bench，/tmp tmpfs，fsync 偏乐观）：
  65535 小行文件 5.3MB，fill 0.17s、快照 save 0.12–0.17s、
  load 0.12–0.15s；满表单次 append+save 0.00003s、文件只
  长 122B（phase6 整写同操作 0.17s，本轮整写对照
  0.14s）。即增量写与表规模脱钩。
- 测试：test_duck_db 扩至 67/67（append 只长一帧/inode
  不变/无-op save、混合 op 重放 replace/delete/update
  五表、插入序、撕裂尾恢复+截断续写、完整帧损坏与荒谬
  长度尾拒绝、压实有界且值对、v1 加载/顺序/迁移/迁移后
  增量）；回归 test_duck_kv 36/36、test_duck_tables
  12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35。未经 4.14 全量构建
  （同前）。
- 仍缺口：同库互读、FTS、FK 级联、直连 SQL 读者、
  session_part/session_v2 等其余大表、4.14 验证；load
  仍全量解析快照+日志（启动成本 ∝ 库大小，压实后以
  快照为主）；多进程仍靠咨询锁串行 append。
- 下一步：session_part/session_v2 接线评估（列数 37 超
  列界 16，须先扩列界或分片）；或 4.14 环境全量构建 +
  相关子集带 --db duck 跑。

## 第八阶段（2026-12-19，session_v2 核心路径）

- 扩界：列界 16→40（session_v2 37 列）；表16/行65536/
  格1MiB/名63B 不变。test_duck_db 列界检查同步 41 拒/
  40 受。
- Duck_db session_v2 语义：37 列全行 cells（列序同
  sqlite_store session_columns，cost real 存 Text "%g" 同
  sqlite 写法），init/get/exists/all/upsert（按 id 替换保
  行位）/delete/touch（time_updated）；超格诚实报错不丢
  旧行。Duck_backend 建表清单加 session_v2，共享文件现
  七表。
- 接线：sqlite_store put_session/get_session/
  get_session_metadata/list_sessions/children/
  create_session/remove_session 按 --db 分发，默认 sqlite
  原样；exists 对 session_v2 在 duck 时查 duck（append/
  messages 等存在性检查随之）；append_message duck 路径
  同锁 touch time_updated。list 过滤 parent/search
  （title GLOB 匹配器，星号/问号/字符类，码点级）/
  directory/project/archived、排序 time_updated+id、
  limit 与 sqlite 同口径。remove 递归子孙按 duck parent
  链，sqlite 侧资产/blob/codemode 清理照旧。
- FK/FTS 明记：session_v2→project FK duck 侧不强制；
  session_search FTS 触发器看不到 duck 行；直连 SQL 读者
  （stats、environment-ready、fork/asset join、v1
  migration）仍读 sqlite、漏 duck 会话；同库互读未满足。
- 测试：新增 test_duck_session_v2 独立编译 26/26 ok
  （37 列/upsert 保位/touch/delete/超格保旧行/journal
  重放/共享文件 kv+session_message 共存/跨进程重开）；
  回归 test_duck_db 67/67、test_duck_kv 36/36、
  test_duck_tables 12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35。sqlite_store/
  duck_db/duck_backend 做 5.3 解析检查通过；未经 4.14
  全量构建（同前）。
- 仍缺口：同库互读、FTS、FK 级联、直连 SQL 读者、
  session_part 等其余大表、4.14 验证。
- 下一步：session_part 接线（parts 内联 data 现状与
  session_part 行语义对齐评估）；或 FTS 降级扫描
  （session_search 在 duck 行上扫描+排序，显式标注
  降级）；或 4.14 环境全量构建 + 相关子集带 --db duck
  跑。

## 第九阶段（2026-12-19，FTS 降级扫描）

- 接线：`--db duck` 时 Session_search.build_all 不再建
  FTS 索引（no-op Ok），search/list 走 duck 行扫描：
  session_v2 标题 + session_message（user/已完成
  assistant/已完成 compaction，流式 assistant 不索引，
  同 FTS 源视图口径）逐文档分词打分。默认 sqlite
  路径原样（FTS5 MATCH+bm25）。
- 扫描语义（显式降级，输出带
  searchBackend=duck-scan-degraded）：字段权重
  3.0/2.0/1.5/1.0 同 FTS 查询，bm25 形打分
  （tf 饱和+idf+长度归一）；查询词 OR 匹配（同 plain
  fallback）；过滤 session/project/directory/subagents
  与 sqlite 同口径；分组每会话至多 3 条、limit 会话数、
  snippet 同 make_snippet；空查询 list 按
  time_updated+id 降序分页。
- 与 FTS5 差分口径明记：无 porter 词干（仅轻后缀
  stem 两遍）、无短语/前缀/布尔 FTS 语法（引号/星号/
  AND/OR/NOT 按普通词处理）、变音处理仅 snippet
  归一化、排序与截断与 bm25 不一致（同查询同顺序
  合并门槛未满足）、全表扫描成本随行数线性（65536
  行界内逐查询分词，无索引）。降级不进主线作 FTS
  替代，仅 duck 试验路径可用。
- 测试：新增 test_duck_search 独立编译 15/15 ok
  （降级标记/标题权重序/子会话过滤/流式不索引/
  轻 stem/目录过滤/limit/无匹配/list 分页序/
  matches 上限与 snippet）；回归 test_duck_db
  67/67、test_duck_kv 36/36、test_duck_tables
  12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35、
  test_duck_session_v2 26/26。session_search 做
  5.3 独立编译通过；未经 4.14 全量构建（同前）。
- 其余表盘点（33 表）：已接 duck 七表 kv/machine/
  account_state/permission/event_sequence/
  session_message/session_v2；未接 26 表 account/
  artifact/automation/blob/blob_ref/blob_ref_v2/
  blob_v2/codemode_repl_blob/codemode_repl_blob_ref/
  codemode_repl_session/control_account/credential
  （评估不切）/env_secret/event/instruction_blob/
  instruction_entry/instruction_state/job/project/
  project_directory/session_asset/session_inbox/
  session_part/space/workspace/worktree。
- 仍缺口：同库互读、FTS 同序、FK 级联、直连 SQL
  读者、session_part 等其余大表、4.14 验证、扫描
  无索引成本。
- 下一步：session_part 接线评估（parts 内联 data 与
  session_part 行语义对齐）；或 project/workspace
  小表同法；或 4.14 环境全量构建 + 相关子集带
  --db duck 跑。

## 第十阶段（2026-12-19，project/workspace 接线）

- 扩界：表界 16→32。共享文件接 project/workspace 后九表，
  16 本够本轮；但 33 表 schema 还剩 24 表未接，16 会在接线
  中途撞界，故先扩。32 仍盖不满全 33 表（差 1），全接时
  还须再扩。列40/行65536/格1MiB/名63B 不变。test_duck_db
  无表界断言需同步，新测试含 32 受/33 拒。
- project（14 列，列序同 sqlite_store schema）：Duck_db
  project_init/get/all/insert_ignore/upsert（冲突只更 vcs+
  time_updated，同 upsert_project）/ensure（INSERT OR IGNORE
  父行，time_active 取 DEFAULT 0）/delete。接线：
  sqlite_store upsert_project/get_project/exists 内分发
  （调用方 cli/store_wiring 零改动）；新增 lib/project_store.ml
  承其余直连 SQL——cli env_secret 父行 ensure、server_gap
  ensure_project/persist_secret 父行 ensure、cli_wire
  commands 列读、v1_migration 全行导入 insert-ignore/global
  ensure/owner ensure/all_id_worktree 列表。默认 sqlite SQL
  原样（ensure 的 now 由两次 Message.now_ms 合一，无语义差）。
- workspace（5 列 id/provider/binding/created_at/
  last_used_at）：OCaml 侧此前无任何 SQL 调用方（只有 schema
  与 migrations），新增 lib/workspace_store.ml 作接线点
  get/all/upsert（冲突保 created_at）/touch/remove，同
  account_state 先例。Duck_backend init_tables 同步建九表。
- FK 明记：project 的引用方 permission/project_directory/
  session_v2/worktree/env_secret ON DELETE CASCADE 在 duck
  侧不强制——duck 删 project 不级联，仍在 sqlite 的引用行
  继续指向它；反之 sqlite 侧 env_secret/session_v2 等写入
  时 FK 父行检查看不到 duck project 行（父行 ensure 已走
  duck，sqlite FK 仍可能拒写，这是跨后端已知缺口）。
  workspace 现 schema 无 FK，session_v2.workspace_id 为
  普通 text 无 REFERENCES，无级联问题。v1_migration 的
  duck project 写在 sqlite 事务内不随回滚撤销（跨后端非
  原子，同 event seq 空洞口径）；其 owner insert 的 sqlite
  形状缺 NOT NULL 的 time_created/time_updated，duck 行以
  同一时间戳补齐不失败，明记分歧。server_gap
  project_update 只改内存 collection 不落库（既有行为，
  本轮未动）。
- 测试：新增 test_duck_project_workspace 独立编译 23/23 ok
  （默认 sqlite ensure/全行导入/commands/all/remove +
  workspace upsert 保 created_at/touch/remove、表界 32/33、
  duck ensure insert-ignore/upsert 只更 vcs/全行导入/
  commands/all 序、workspace upsert/touch/remove、共享文件
  kv+permission 共存不互踩、跨进程重开、--db sqlite
  强制）；stub 扩 project/workspace 行存储。回归
  test_duck_db 67/67、test_duck_kv 36/36、test_duck_tables
  12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35、test_duck_session_v2
  26/26、test_duck_search 15/15。sqlite_store/cli_wire/
  v1_migration 5.3 解析通过，cli/server_gap 仍卡既有
  effect/action 关键字（非本轮行）；未经 4.14 全量构建
  （同前）。
- 其余表盘点（33 表）：已接 duck 九表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace；未接 24 表 account/
  artifact/automation/blob/blob_ref/blob_ref_v2/blob_v2/
  codemode_repl_blob/codemode_repl_blob_ref/
  codemode_repl_session/control_account/credential
  （评估不切）/env_secret/event/instruction_blob/
  instruction_entry/instruction_state/job/project_directory/
  session_asset/session_inbox/session_part/space/worktree。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK 父行
  检查、直连 SQL 读者、session_part 等其余大表、4.14
  验证、扫描无索引成本、表界 32 差全 schema 1 表。
- 下一步：project_directory/worktree/space 等小表同法；
  或 session_part 接线评估；或 4.14 环境全量构建 + 相关
  子集带 --db duck 跑。

## 第十一阶段（2026-12-19，project_directory/worktree/space 接线）

- project_directory（5 列，PK project_id+directory）：OCaml
  侧此前无 SQL 调用方（只有 schema/migrations，worktree 表
  由它迁移而来），新增 lib/project_directory_store.ml 作
  接线点 list（time_created DESC、directory ASC）/get/
  upsert（冲突只更 type+strategy、保 time_created）/
  insert_ignore/remove（返回是否删行），同 workspace 先例。
- worktree（4 列，PK 同上）：sqlite_store 内
  worktree_list/find/create/remove 分发 duck，调用方零
  改动；list 序、create 冲突规则（replace=false 时仅
  strategy 供给且存量 strategy IS NULL 才更、strategy-less
  永不更、返回是否落行）、remove 返回是否删行、directory
  绝对路径校验（duck 路径同样先校验再查）与 sqlite 同
  口径，time_created 保首写。
- space（4 列，PK space+key，无 FK）：新增 lib/space_store.ml
  承持久化分发，server_media 改走它、内存态逻辑不动；
  epoch meta 行 insert-ignore 后读回（存量胜）、epoch/floor
  value-only upsert、attach 全量 reload（space<>'' order by
  space,revision）、write 批量 upsert（duck 路径整批预校验
  格界+行界，超界整批丢弃明记、不半写；space 值上限
  1MiB 与格界相等，恰满可存、超 1B 拒）、purge 删
  tombstone（value IS NULL and revision<=highest）+floor
  upsert 同一调用。默认 sqlite SQL 原样。
- Duck_db 加三表 init/行语义，Duck_backend init_tables 同步
  建十二表（共享文件不互踩），stub 同步扩展三表（含
  worktree sqlite 语义镜像与 space 批量/ purge 脚本解析；
  stub 分支须排在 project 前缀分支之前，否则
  project_directory 被 INSERT INTO project 吞）。
- FK 明记：project_directory/worktree FK 到 project
  ON DELETE CASCADE 在 duck 侧不强制——duck 删 project
  不级联这两表，孤儿行留存；反之 sqlite 路径写这两表时
  FK 父行检查看不到 duck project 行，可能拒写（跨后端
  已知缺口，同 phase10）。space 无 FK，无级联问题。
- 测试：新增 test_duck_pd_worktree_space 独立编译 31/31 ok
  （默认 sqlite 三表语义、duck 三表语义、worktree claim/
  不替换/strategy-less/replace、space epoch/floor/purge/
  超界整批丢弃、共享文件 kv+project 共存、跨进程重开、
  --db sqlite 强制）；回归 test_duck_db 67/67、
  test_duck_kv 36/36、test_duck_tables 12/12、
  test_duck_perm_event 25/25、test_duck_session_message
  35/35、test_duck_session_v2 26/26、test_duck_search
  15/15、test_duck_project_workspace 23/23。
  sqlite_store/server_media 5.3 解析检查通过；未经 4.14
  全量构建（同前）。
- 其余表盘点（33 表）：已接 duck 十二表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace/project_directory/worktree/
  space；未接 21 表 account/artifact/automation/blob/
  blob_ref/blob_ref_v2/blob_v2/codemode_repl_blob/
  codemode_repl_blob_ref/codemode_repl_session/
  control_account/credential（评估不切）/env_secret/event/
  instruction_blob/instruction_entry/instruction_state/job/
  session_asset/session_inbox/session_part。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK 父行
  检查、直连 SQL 读者、session_part 等其余大表、4.14
  验证、扫描无索引成本、表界 32 差全 schema 1 表。
- 下一步：instruction_entry/instruction_state/
  session_inbox 等小表同法；或 session_part 接线评估；
  或 4.14 环境全量构建 + 相关子集带 --db duck 跑。

## 第十二阶段（2026-12-19，instruction_entry/instruction_state/session_inbox 接线）

- instruction_entry（6 列，PK session_id+key）：新增
  lib/instruction_store.ml 承分发，sqlite_store
  instruction_entries/put/fork_seed 改走它（调用方 cli/
  store_wiring 零改动）；upsert 冲突只更 value/removed/
  time_updated、保 time_created，removed 行 value NULL；
  fork 复制 insert-ignore 带新时间戳，整批预校验格界。
- instruction_state（5 列，PK session_id）：同模块分发
  state_get/save_current（首插 epoch 0、initial=current，
  冲突只更 current）/advance（epoch/through 移动、
  initial:=current，无行 no-op）/insert_ignore（fork seed）。
  instruction_values_load/save、advance_epoch、epoch_start、
  fork_seed 改走它；instruction_at 的 notices 在 --db duck
  时读 duck session_message（此前直连 SQL 读 sqlite 漏
  duck 行，本阶段修），默认 sqlite SQL 原样。
  instruction_blob（hash->JSON）本阶段不切、仍在 sqlite：
  duck state 行经 sqlite blob 解引用，跨后端明记。
  （第十三阶段已接 duck，此跨后端缺口已闭合，见下。）
- session_inbox（8 列，PK id，unique session_id+
  enqueued_seq）：新增 lib/session_inbox_store.ml 承分发，
  session_deep persist_inbox_insert/delete/delivery、
  attach_db 加载（enqueued_seq ASC）、set_wake_on_restart
  （仅本 session synthetic 行）改走它；insert-ignore 双
  冲突（PK 与 unique 索引）同 sqlite。automation rewake
  的 automation JOIN session_inbox 直连 SQL 仍读 sqlite、
  漏 duck 行（automation 未接，明记）。
- Duck_db 加三表 init/行语义（含 delete_session 级联
  辅助），Duck_backend init_tables 同步建十五表（共享
  文件不互踩），remove_session duck 路径显式删三表行
  （FK CASCADE duck 侧不强制的补偿）；stub 同步扩展
  三表。FK 明记：三表 FK 到 session_v2，duck 删
  session 不经 remove_session 会留孤儿；sqlite 路径写
  三表时 FK 父行检查看不到 duck session_v2 行，可能
  拒写（跨后端已知缺口，同 phase10/11）。
- 测试：新增 test_duck_instruction_inbox 独立编译
  26/26 ok（默认 sqlite 与 duck 双路径 entry upsert/
  保 created/removed、state save/advance/fork、inbox
  序/双 unique ignore/delivery/wake/delete、共享文件
  kv 共存、跨进程重开、--db sqlite 强制）；回归
  test_duck_db 67/67、test_duck_kv 36/36、
  test_duck_tables 12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35、
  test_duck_session_v2 26/26、test_duck_search 15/15、
  test_duck_project_workspace 23/23、
  test_duck_pd_worktree_space 31/31。sqlite_store/
  session_deep 5.3 解析检查通过；未经 4.14 全量构建
  （同前）。
- 其余表盘点（33 表）：已接 duck 十五表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace/project_directory/worktree/
  space/instruction_entry/instruction_state/session_inbox；
  未接 18 表 account/artifact/automation/blob/blob_ref/
  blob_ref_v2/blob_v2/codemode_repl_blob/
  codemode_repl_blob_ref/codemode_repl_session/
  control_account/credential（评估不切）/env_secret/event/
  instruction_blob/job/session_asset/session_part。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK
  父行检查、instruction_blob/automation 直连读者、
  session_part 等其余大表、4.14 验证、扫描无索引
  成本、表界 32 差全 schema 1 表。
- 下一步：instruction_blob/env_secret/job 等小表同法；
  或 session_part 接线评估；或 4.14 环境全量构建 +
  相关子集带 --db duck 跑。

## 第十三阶段（2026-12-19，instruction_blob/job 接线，env_secret 评估不切）

- instruction_blob（2 列，hash PK、value text 可空）：
  instruction_store 扩 blob_get/blob_put 分发，sqlite_store
  instruction_values_load/save 改走它（调用方零改动）；
  --db duck 时 state 行与 blob 同在共享 duck 文件，
  phase12 明记的跨后端解引用缺口闭合。put 为 INSERT OR
  REPLACE 全行替换（value 可置 NULL；行位保留、与 sqlite
  REPLACE 删后插不同，读只按 hash 不可观察）；缺行与 NULL
  value 同读 None（同原调用方口径）。无 FK、无 session
  作用域（内容寻址共享），remove_session 不删 blob（同
  sqlite）。切前已写 sqlite 的 blob 不迁移：duck 路径读
  不到、对应值从 load 结果中缺失，明记。超格界（1MiB）
  duck put 丢弃 + stderr 明记、旧值保留，不截断。
- job（12 列，notification_id PK，id/session_id/kind/
  status/recovery NOT NULL，child_session_id/title/output/
  error 可空，time_created/time_updated）：OCaml 侧无
  INSERT/FROM job SQL 调用方（background_jobs 内存态，
  grep 核实），仿 account_state 先例新增 lib/job_store.ml
  作接线点 insert（重 PK 诚实报错，同 sqlite UNIQUE）/
  upsert（冲突更除 PK 与 time_created 外全列）/get by
  notification_id/list by session_id（序由接线点定义：
  time_created ASC、notification_id ASC，双路径同序）/
  update status/output/error（全量新值、None 清空、带
  time_updated，返回是否命中）/delete（返回是否删行），
  按后端分发，默认 sqlite SQL、--db duck 走 duck；无现
  调用方明记。schema 无 FK（session_id 亦无），无级联；
  remove_session duck 路径仍显式删该 session 的 job 行
  （sqlite 块与 duck 块两处，覆盖后代），不让 job 行
  活过 session。
- env_secret 评估（不切，口径同 credential）：8 列
  id PK/name/scope/scope_key/project_id（可空）/value
  NOT NULL/time_created/time_updated，unique 索引
  scope_key+name，FK project_id->project ON DELETE
  CASCADE；value 无界 text。SQL 调用面两处：cli.ml
  env_secret_rows（scope='global' OR project_id=?，
  ORDER BY name,scope）/env_secret_set（ON CONFLICT
  (scope_key,name) 只更 value/time_updated，写前
  Project_store.ensure 父行）/env_secret_remove（按
  scope_key+name 删），另有内存态 fallback 与 retire/
  publish 逻辑；server_gap persist_secret（同冲突键但
  更 id/scope/project_id/value/time_created/time_updated
  全列，与 cli 口径不同）/delete_secret/load_secrets
  （ORDER BY name,scope）。技术上可切（列数在界内、
  unique 冲突与序均可镜像），不切原因：密钥数据（同
  credential，lion 不建议先切、切前过 muse）；同库
  互读未满足时切过去原版读不到密钥、env 注入静默缺失；
  value 无界撞 1MiB 格界时丢弃即丢密钥（stderr 明记对
  密钥不可接受）；FK CASCADE duck 侧不强制，删 project
  会留孤儿密钥行。切的条件：用户/muse 明确放行 +
  迁移/回滚方案 + 同库互读满足（或明确接受原版读不到）
  + 超界在 set 时显式拒绝而非丢弃 + 删 project 级联
  补偿。
- Duck_db 加两表 init/行语义（含 job_delete_session），
  Duck_backend init_tables 同步建十七表（共享文件不
  互踩，表界 32），stub 同步扩展两表（blob replace、
  job insert 重 PK 报错/upsert 保 created/update/delete/
  list 序镜像）。超界诚实报错/丢弃明记同既有口径。
- 测试：新增 test_duck_blob_job 独立编译 40/40 ok
  （默认 sqlite 与 duck 双路径 blob put/replace/NULL/
  缺行、job insert/重 PK 报错/upsert 保 created/list 序/
  update/delete、duck 超界 blob 丢弃保旧值与 job upsert
  报错、共享文件 kv 共存、跨进程重开、--db sqlite
  强制）；回归 test_duck_db 67/67、test_duck_kv 36/36、
  test_duck_tables 12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35、test_duck_session_v2
  26/26、test_duck_search 15/15、
  test_duck_project_workspace 23/23、
  test_duck_pd_worktree_space 31/31、
  test_duck_instruction_inbox 26/26。sqlite_store 5.3
  解析检查通过；未经 4.14 全量构建（同前）。
- 其余表盘点（33 表）：已接 duck 十七表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace/project_directory/worktree/
  space/instruction_entry/instruction_state/session_inbox/
  instruction_blob/job；未接 16 表 account/artifact/
  automation/blob/blob_ref/blob_ref_v2/blob_v2/
  codemode_repl_blob/codemode_repl_blob_ref/
  codemode_repl_session/control_account/credential
  （评估不切）/env_secret（评估不切）/event/
  session_asset/session_part。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK
  父行检查、automation 直连读者（JOIN session_inbox
  漏 duck 行）、切前 sqlite 存量行不迁移（blob 等）、
  session_part 等其余大表、4.14 验证、扫描无索引
  成本、表界 32 差全 schema 1 表。
- 下一步：account/control_account/event/session_asset
  等小表同法；或 session_part 接线评估；或 4.14 环境
  全量构建 + 相关子集带 --db duck 跑。

## 第十四阶段（2026-12-19，account/control_account/event/session_asset 接线）

- account（8 列，id PK，含 access/refresh token）与
  control_account（8 列，(email,url) PK，含 token、active）：
  OCaml 侧无 SQL 调用方（grep 核实，仅 schema/migrations 与
  account_state FK 提及），仿 job 先例新增 lib/account_store.ml
  作接线点 insert（重 PK 诚实报错）/upsert（冲突更除 PK 与
  time_created 外全列）/get/list（account time_created,id；
  control email,url，双路径同序）/delete，control 另
  set_active（恰一行 active=1、余清 0，双路径同语义），按
  后端分发，默认 sqlite SQL、--db duck 走 duck；无现调用方
  明记。token caveat 同 credential/env_secret：duck 路径
  token 落 duck 文件（0600 原子保存），原版读不到（同库
  互读未满足），合并仍须过互读门；account_state 的
  ON DELETE SET NULL duck 侧不强制。
- event（6 列，id PK，FK aggregate_id->event_sequence
  CASCADE）：无 SQL 调用方（durable 事件走 event_sequence
  append），新增 lib/event_store.ml insert（重 PK 报错）/
  get/list_by_aggregate（seq,id 序）/delete/delete_aggregate
  （级联不强制的显式补偿）；schema 无 (aggregate_id,seq)
  unique，insert 只查 PK。
- session_asset（21 列，id PK，FK session_id->session_v2
  CASCADE、blob_id->blob_v2 SET NULL）：真实读者
  Sqlite_store.list_session_assets/all_session_assets 改
  --db duck 时读共享 duck 文件（seq,position,id 序）；
  asset_rows_sql 写脚本仍走 sqlite（blob_v2 子查询解
  blob_id/bytes），duck 行经新增 lib/session_asset_store.ml
  put（INSERT OR REPLACE by id，同写脚本）/get/list/delete/
  delete_message/delete_session 写入，sqlite 存量行 duck
  读路径不可见（跨后端已知缺口，同 phase12/13）。list 的
  revert-seq 隐藏靠 sqlite join，duck 路径不隐藏、明记。
  remove_session 两处 duck 块显式删该 session（含后代）
  的 asset 行，不让行活过 session。
- Duck_db 加四表 init/行语义，Duck_backend init_tables
  同步建二十一表（共享文件不互踩，表界 32），stub 同步
  扩展四表（insert 重 PK 报错/upsert 保 created/set_active/
  list 序/delete 镜像）。
- 测试：新增 test_duck_account_event_asset 独立编译
  50/50 ok（默认 sqlite 与 duck 双路径 account/control/
  event/session_asset 全形、共享文件 kv 共存、跨进程
  重开、--db sqlite 强制）；回归 test_duck_db 67/67、
  test_duck_kv 36/36、test_duck_tables 12/12、
  test_duck_perm_event 25/25、test_duck_session_message
  35/35、test_duck_session_v2 26/26、test_duck_search
  15/15、test_duck_project_workspace 23/23、
  test_duck_pd_worktree_space 31/31、
  test_duck_instruction_inbox 26/26、test_duck_blob_job
  40/40。sqlite_store 5.3 解析检查通过；未经 4.14
  全量构建（同前）。
- 其余表盘点（33 表）：已接 duck 二十一表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace/project_directory/worktree/
  space/instruction_entry/instruction_state/session_inbox/
  instruction_blob/job/account/control_account/event/
  session_asset；未接 12 表 artifact/automation/blob/
  blob_ref/blob_ref_v2/blob_v2/codemode_repl_blob/
  codemode_repl_blob_ref/codemode_repl_session/credential
  （评估不切）/env_secret（评估不切）/session_part。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK
  父行检查、asset 写脚本仍 sqlite（跨后端不可见）、
  list revert 隐藏 duck 不做、切前 sqlite 存量行不迁移、
  session_part 等其余大表、4.14 验证、扫描无索引成本、
  表界 32 差全 schema 1 表。
- 下一步：artifact/automation/blob 家族小表同法；或
  session_part 接线评估；或 4.14 环境全量构建 + 相关
  子集带 --db duck 跑。

## 第十五阶段（2026-12-19，artifact/automation/blob 家族接线）

- artifact（14 列，id PK）与 automation（23 列，id PK）：
  真实调用方 server_gap persist/delete/load 改走新增
  lib/artifact_automation_store.ml 分发（INSERT OR REPLACE
  写穿、list 序 artifact time_updated DESC, id ASC /
  automation time_created ASC, id ASC 双路径同序），默认
  sqlite SQL 原样、--db duck 走共享 duck 文件；快照文件与
  automation 运行时不动。automation_rewake 的 JOIN 仍读
  sqlite、漏 duck 行（十三阶段已知缺口）。manifest/
  receipt/trigger/action/state 等 JSON 格超 1MiB 格界时
  duck 路径报错丢弃并 stderr 明记、保旧行，不截断。
- blob（7 列，hash PK，data blob）与 blob_ref（4 列，
  (session_id,message_id,hash) PK）：OCaml 侧无 SQL 调用方
  （grep 核实，仅 schema/migrations），仿 account 先例新增
  lib/blob_family_store.ml 作接线点 put/get/list/delete
  （blob_ref 另 delete_session/delete_hash 级联补偿）。
  blob.data 在 sqlite 无界，duck 是 Text 格受 1MiB 格界：
  超界 put 诚实报错保旧行，绝不截断。
- blob_v2（12 列，id PK）与 blob_ref_v2（4 列，
  (session_id,message_id,blob_id) PK）：blob_store 的
  find/write/list/update/remove/reclaim 改走
  Blob_family_store 分发，字节仍是 <data>/blobs/<hash>
  文件、只搬目录行；remove 的引用检查+删行+hash 仍用
  检查在单后端操作内（duck 咨询锁 / sqlite 写事务），
  reclaim 出错重试不误删。sqlite_store 的 blob_refs_sql
  消息追加脚本仍写 sqlite，duck blob_store 读不到
  session 媒体行、remove_session 清理亦然（跨后端已知
  缺口，同十四阶段 session_asset 形）。FK CASCADE duck
  侧不强制。
- Duck_db 加六表 init/行语义，Duck_backend init_tables
  同步建二十七表（共享文件不互踩，表界 32），stub 同步
  扩展六表（replace/insert 重 PK 报错/update/list 序/
  delete 镜像）与 transaction。
- 测试：新增 test_duck_artifact_blob 独立编译 61/61 ok
  （默认 sqlite 与 duck 双路径 artifact/automation/blob/
  blob_ref/blob_v2/blob_ref_v2 全形、duck 超界 blob data
  与 artifact manifest 报错保旧行、共享文件 kv 共存、
  跨进程重开、--db sqlite 强制）；回归 test_duck_db
  67/67、test_duck_kv 36/36、test_duck_tables 12/12、
  test_duck_perm_event 25/25、test_duck_session_message
  35/35、test_duck_session_v2 26/26、test_duck_search
  15/15、test_duck_project_workspace 23/23、
  test_duck_pd_worktree_space 31/31、
  test_duck_instruction_inbox 26/26、test_duck_blob_job
  40/40、test_duck_account_event_asset 50/50。blob_store
  5.3 解析检查通过；server_gap 5.3 解析卡既有 effect
  标识符（HEAD 同行），本轮改动 diff 人工核对；未经 4.14
  全量构建（同前）。
- 其余表盘点（33 表）：已接 duck 二十七表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace/project_directory/worktree/
  space/instruction_entry/instruction_state/session_inbox/
  instruction_blob/job/account/control_account/event/
  session_asset/artifact/automation/blob/blob_ref/blob_v2/
  blob_ref_v2；未接 6 表 codemode_repl_blob/
  codemode_repl_blob_ref/codemode_repl_session/credential
  （评估不切）/env_secret（评估不切）/session_part。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK
  父行检查、blob_refs_sql 与 automation_rewake 直连
  sqlite 漏 duck 行、切前 sqlite 存量行不迁移、blob.data
  与 JSON 格 1MiB 界、session_part 等其余大表、4.14
  验证、扫描无索引成本、表界 32 差全 schema 1 表。
- 下一步：codemode_repl 家族小表同法；或 session_part
  接线评估；或 4.14 环境全量构建 + 相关子集带
  --db duck 跑。

## 第十六阶段（2026-12-19，codemode_repl 家族接线）

- 表界 32→40 明记：本阶段后已接三十表，全 schema 33 表，
  旧界差 1 表不够全量，扩至 40 留余量；旧测试
  table bound 断言同步 40 受/41 拒。
- codemode_repl_session（6 列，session_id PK，FK
  session_v2 CASCADE）：真实调用方 codemode_exec
  commit/load/delete/release/fork/is_empty 与 session_deep
  fork/release_from/delete 改走新增
  lib/codemode_repl_store.ml 分发，默认 sqlite SQL 原样
  （commit upsert visible_seq MAX 不回退）、--db duck 走
  共享 duck 文件。root_blob sqlite 无界 blob，duck 是
  Text 格受 1MiB 格界：超界 commit 报错保旧行，调用方
  原有 dirty-retry 语义承接，不截断。
- codemode_repl_blob（3 列，hash PK，data blob）与
  codemode_repl_blob_ref（2 列，(session_id,hash) PK，FK
  session_v2 CASCADE）：blob put/get/list/delete、ref
  INSERT OR IGNORE/list/delete_session 同法分发；
  delete_persisted/fork/release_from 复合形单后端操作，
  无引用 blob GC 同 sqlite 脚本。FK CASCADE duck 侧不
  强制，remove_session duck 块显式删三表行+GC。
- Duck_db 加三表 init/行语义，Duck_backend init_tables
  同步建三十表（共享文件不互踩，表界 40），stub 同步
  扩展三表（commit MAX/fork copy/ref ignore/GC 镜像）。
- 测试：新增 test_duck_codemode_repl 独立编译 44/44 ok
  （默认 sqlite 与 duck 双路径 session commit seq 不回退/
  list/delete、blob NUL、ref ignore、fork 边界、release
  边界、GC、duck 超界 root_blob/data 报错保旧行、共享
  文件 kv 共存、跨进程重开、--db sqlite 强制）；回归
  test_duck_db 67/67、test_duck_kv 36/36、test_duck_tables
  12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35、test_duck_session_v2
  26/26、test_duck_search 15/15、
  test_duck_project_workspace 23/23、
  test_duck_pd_worktree_space 31/31、
  test_duck_instruction_inbox 26/26、test_duck_blob_job
  40/40、test_duck_account_event_asset 50/50、
  test_duck_artifact_blob 61/61。codemode_exec/
  session_deep/sqlite_store 5.3 解析检查通过；未经 4.14
  全量构建（同前）。
- 其余表盘点（33 表）：已接 duck 三十表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace/project_directory/worktree/
  space/instruction_entry/instruction_state/session_inbox/
  instruction_blob/job/account/control_account/event/
  session_asset/artifact/automation/blob/blob_ref/blob_v2/
  blob_ref_v2/codemode_repl_blob/codemode_repl_blob_ref/
  codemode_repl_session；未接 3 表 credential（评估
  不切）/env_secret（评估不切）/session_part。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK
  父行检查、blob_refs_sql 与 automation_rewake 直连
  sqlite 漏 duck 行、切前 sqlite 存量行不迁移、root_blob/
  data 与 JSON 格 1MiB 界、session_part、4.14 验证、
  扫描无索引成本。
- 下一步：session_part 接线评估；或 4.14 环境全量构建 +
  相关子集带 --db duck 跑。

## 第十七阶段（2026-12-19，session_part 接线）

- session_part（8 列 message_id/session_id/ordinal/type/
  call_id 可空/time_created/time_updated/data，PK
  (message_id,ordinal)，FK message_id->session_message、
  session_id->session_v2 均 ON DELETE CASCADE，索引
  (session_id,message_id,ordinal)）：真实 SQL 调用方在
  sqlite_store 消息路径（append/update/save 拆 assistant
  parts 入行、decode 按 ordinal 合并、delete/remove 清理）、
  stats_tools 工具 union、session_search FTS view/触发器。
  消息路径在 sqlite_store 内分发（新增 lib/
  session_part_store.ml 依赖 Sqlite_store、反向调用成环，
  同十四阶段 session_asset 形），session_part_store 作
  行级分发点 insert（重 PK 报错）/put（REPLACE）/get/
  list_message（ordinal 序）/list_session/list/delete/
  delete_message/delete_session/replace_message，默认
  sqlite SQL 原样、--db duck 走共享 duck 文件。
- 内联口径对齐明记：第六阶段 duck 的 assistant parts
  内联 session_message.data、无 session_part 行；本阶段
  起 duck 与 sqlite 同形拆行、信封 content: []，decode
  仍把 part 行合并在内联 content 之前，旧 duck 内联行
  照常读回，update/save 时重写为拆行形，不做存量迁移
  脚本。duck decode 只读 duck part 行，不再查 sqlite
  session_part（同 id 的 sqlite 残行不串入）。append 预检
  part 格界/行界/既有 part 行，update/save 预校验
  envelope+parts+行界+跨 session PK 冲突，任一 part
  data 超 1MiB 格界整笔报错、旧消息与旧 part 行保全，
  不截断；delete_message/remove_session 两处 duck 块
  显式删 part 行（FK CASCADE 不强制的补偿）。多 part
  总量超 1MiB、单 part 不超界时 duck 现可存（旧内联形
  整消息一格会拒），与 sqlite 拆行口径一致。
- session_search duck 降级扫描同步读 part 行 text
  （ordinal 序在前、内联在后，同 FTS source view 序），
  否则拆行后 assistant 文本会从 duck 搜索消失；
  stats_tools 与 FTS view/触发器仍读 sqlite、漏 duck 行
  （stats 对 duck session 返回 None、调用方走内存回退，
  已知缺口）。
- Duck_db 加表 init/行语义（insert 重 PK 报错/put/
  replace_message 预校验保旧行/delete_message/
  delete_session），Duck_backend init_tables 同步建
  三十一表（共享文件不互踩，表界 40），stub 同步镜像
  （insert 重 PK 报错/replace 脚本/list 序/delete 形）。
- 测试：新增 test_duck_session_part 独立编译 44/44 ok
  （默认 sqlite 与 duck 双路径 insert 重 PK/put/get/
  list_message/list_session/list/replace_message/delete
  三形、duck 超界 put/insert/replace_message 报错保旧行、
  共享文件 kv 共存、跨进程重开、--db sqlite 强制）；
  test_duck_search 加 part 行文本种子 16/16。回归
  test_duck_db 67/67、test_duck_kv 36/36、
  test_duck_tables 12/12、test_duck_perm_event 25/25、
  test_duck_session_message 35/35、test_duck_session_v2
  26/26、test_duck_project_workspace 23/23、
  test_duck_pd_worktree_space 31/31、
  test_duck_instruction_inbox 26/26、test_duck_blob_job
  40/40、test_duck_account_event_asset 50/50、
  test_duck_artifact_blob 61/61、
  test_duck_codemode_repl 44/44。sqlite_store/
  session_search 5.3 解析检查通过、diff 人工核对；
  未经 4.14 全量构建（同前）。
- 其余表盘点（33 表）：已接 duck 三十一表 kv/machine/
  account_state/permission/event_sequence/session_message/
  session_v2/project/workspace/project_directory/worktree/
  space/instruction_entry/instruction_state/session_inbox/
  instruction_blob/job/account/control_account/event/
  session_asset/artifact/automation/blob/blob_ref/blob_v2/
  blob_ref_v2/codemode_repl_blob/codemode_repl_blob_ref/
  codemode_repl_session/session_part；未接 2 表
  credential（评估不切）/env_secret（评估不切），评估
  口径同第十三阶段：密钥数据、同库互读未满足时原版
  读不到、value 无界撞 1MiB 格界丢弃即丢密钥、FK
  CASCADE 不强制留孤儿行；切的条件为用户/muse 明确
  放行 + 迁移/回滚方案 + 同库互读满足（或明确接受
  原版读不到）+ 超界 set 时显式拒绝 + 删父行级联补偿。
- 仍缺口：同库互读、FTS 同序、FK 级联与 sqlite FK
  父行检查、stats_tools/blob_refs_sql/automation_rewake
  等直连 sqlite 读者漏 duck 行、切前 sqlite 存量行不
  迁移、part/JSON 格 1MiB 界、credential/env_secret
  待放行、4.14 验证、扫描无索引成本。
- 下一步（收口建议）：表接线到此只剩两张密钥表评估
  不切，继续逐表接线边际收益已尽；转 4.14 环境全量
  构建 + 相关子集带 --db duck 跑（消息拆行/decode/
  search/stats 回退为重点），再议同库互读与
  credential/env_secret 放行门。

## 第十八阶段（2026-12-23，OCaml 4.14.1 全量构建验证）

- 环境：本机 opam 新建 4.14.1 switch 并设为默认（5.3.0
  保留），依赖按 ocaml_opencode.opam 装 dune 3.25.0 +
  notty 0.2.3。`dune build -j 2` 首次全量暴露 duck-db
  此前只做独立编译/解析检查掩盖的错误，逐个小修：
  Sqlite_store<->Instruction_store 依赖环（instruction 行级
  分发内联进 sqlite_store，同 session_part/session_asset
  形，Instruction_store 仍为其他调用方/测试的分发点，两处
  须同步）；`db.Sqlite_store.path` 标签与
  session_location.path 歧义（duck 分发模块 db 参数标注
  Sqlite_store.t）；Event_sequence.upsert 返回型统一为
  unit result；blob_store row 标签标注；
  test_duck_db 的 Filename.temp_dir（OCaml 5.x）改 4.14
  兼容形。
- 读数：lib + bin/main.exe + pty_daemon_main.exe 构建
  rc=0；`dune build -j 2` 全量 rc=1，仅剩 9 个上游既有
  测试文件编译错误（test_cli_wire/test_hooks2/test_par27/
  test_par94/test_tui10/test_tui11/test_ut_config/
  test_ut_core22/test_ut_session，记录字段未补齐类），
  该 9 文件与基线 9bf8f23 逐字相同、所涉字段不在
  duck-db diff 内，非 duck 引入、未顺手修。
- --db duck 子集：15 个 test_duck_* 独立测试以 4.14.1
  ocamlopt 编译运行全过（合计 536 ok）；真实
  main.exe --db duck --help/session list/stats 在隔离
  HOME 下 rc=0；db 相关 dune 测试子集默认后端 10/10
  过，OPENCODE_KV_BACKEND=duck 下 6/8 过，2 例为测试
  直写 sqlite 的既有假设（test_sqlite_store 孤儿 session
  靠 FK 报错、duck 不强制 FK 为已知缺口；
  test_provider9 原始 SQL 插 notice/改 through_seq，
  duck 路径读 duck 行），非 duck 路径回归。
- 仍缺口：同库互读、FTS 同序、FK 级联、credential/
  env_secret 待放行（同第十七阶段），上游 9 测试文件
  待上游补齐。

## 第十九阶段（2026-12-23，抛弃 sqlite 尾巴收口）

三件：直连 SQL 读者改走 duck 分发、credential/env_secret
接 duck（33/33）、存量单向导入。默认 sqlite 路径行为
不变（原 SQL 逐字保留、仅改名 _sqlite 并加分发层）。

### 1) 直连读者收口

- stats 五函数（main/activity/models/tools/compaction）
  duck 扫描实现：会话须全在 duck session_v2 否则回退
  None（调用方内存回退不变）；fork 边界、父会话 prompt、
  token 逐行 clamp、模型分组、工具 union（part 行 +
  content 内联）与 SQL 同语义。activity 只支持 UTC
  unixepoch 日表达式，其他时区回退。
- blob_refs_sql/asset_rows_sql/release_refs 全脚本 duck
  化：append/update/delete/save_session 的 blob 引用、
  session_asset 行、引用释放与 blob 文件 unlink 均走
  duck 行；list_session_assets 补 revert-seq 隐藏；
  catch_up/unchecked/environment_ready duck 化；
  remove_session duck 路径显式清后代全部关联表 +
  codemode blob GC，不再调 sqlite 版。偏离：sqlite
  三语句脚本在预存重复 blob 行时会链第二行，duck 只链
  一行（最早引用行）。
- automation_rewake JOIN duck 内存连接（automation
  last_message_id + session_inbox + session 存在 +
  revert 为 NULL）。
- event 耐久日志（append/log_read/scan_type/latest_seq）
  duck 化，append 在同一锁内推进 event_sequence；
  latest_seq 的 -1 claim 哨兵 duck 返回 None。
- session_deep location/revert/fork/attach_db 改走
  Sqlite_store.session_v2_update_columns /
  session_v2_location_rows 分发。
- kv 直连三处：cli_wire goal 改 Kv.get/set/remove/
  scan_all；mcp_resilience prune duck 扫描同谓词删除；
  video_generation 条件更新 duck 锁内读改写。
  server_gap blob session 存在性改 exists 分发。
- project remove duck 路径补 FK 级联补偿：逐 session
  remove_session + permission/project_directory/
  worktree/env_secret 行删除。

### 2) credential/env_secret（33/33）

- credential 分发进 sqlite_store：list 序
  active/time_created/id 升序、active 选择降序、
  legacy NULL integration 行读跳过删可达、create
  激活语义（含 activate=false 时钉住现行选择）、
  remove 活动行晋升替补，多行变更单锁单 persist。
- env_secret 新分发模块 lib/env_secret_store.ml：
  cli preserving upsert（冲突只改 value/updated）与
  server_gap full upsert 两形、list_all/list_for_project
  序、remove、delete_project 级联；cli/server_gap/
  project_store 调用方改走分发。
- 密钥偏离明记：duck 格界 1MiB，超界 value 明确报错、
  旧行保留、绝不截断；FK 不强制（env_secret.project_id
  级联靠 project remove 显式补偿，其他 FK 同理）；
  duck 文件 0600 + 原子写；legacy auth.json 导入 duck
  路径经 credential_create，active 标可能为 1 而非
  原 NULL（选择结果等价）。

### 3) 存量导入与迁移回滚方案

- 触发：--db duck 且 duck 文件不存在、sqlite 库存在
  非空时，open 前单向导入 33 表存量行。sqlite 以
  mode=ro&immutable=1 只读打开，导入前后 digest
  校验原文件未改；列交集导入（旧 schema 缺列填
  NULL，整数列 Int、其余 Text 含 blob 字节）；任一
  表超 65536 行或格超 1MiB 整单失败、不留半成品
  duck 文件、sqlite 不动，可改 --db sqlite 启动。
- 限制：immutable 读不看未 checkpoint 的 -wal；
  有未合并 WAL 或极旧 schema/v1 遗留库，先 --db
  sqlite 跑一次（迁移/v1 导入在 sqlite 路径完成）
  再 --db duck 导入。v1_migration 与 migrations
  升级体仍是 sqlite 路径，未移植。
- duck 打开后 sqlite 连接只读（文件不存在则 :memory:，
  不创建 sqlite 文件）；store_wiring duck 路径跳过
  probe/bootstrap/upgrade。回滚：删 duck 文件、
  --db sqlite 启动；duck 期写入不回写 sqlite。
  后端在 open 时定型，运行中切换不重开连接。

### 读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 15 个既有 test_duck_* 合计 536 ok/0 fail（基线
  不变）；新增 test_duck_phase19（真实 lib、隔离
  临时目录合成数据）40 ok/0 fail，覆盖三件：密钥
  两表双后端、stats/blob/asset/event/rewake duck、
  存量导入 digest 不变 + 重启读回 + duck 写不碰
  sqlite。合计 576 ok。
- 真实二进制隔离 HOME：--db duck --help/session
  list/stats rc=0 且不创建 sqlite 文件；合成 sqlite
  库 --db duck 首次启动导入 1 行、md5 前后不变、
  duck 文件 0600、重启 stats rc=0。
- 默认 sqlite db 相关子集 10/10（test_sqlite_store/
  test_blob2/test_migrations/test_store_wiring/
  test_session_store/test_session_deep/test_stats_debug/
  test_space_sqlite/test_sessions/test_session）；
  test_server_gap/test_server_events 亦过。

## 第一百六十九阶段（2026-12-25，独立 CLI 接线）

ococ 二进制加 `duck` 子命令（`lib/duck_cli.ml`，
cli.ml 注册 known command/dispatch/root help），
暴露恢复族六入口 + pragma/analyze/reindex：
integrity-check/recover/dump/import/backup/
vacuum/checkpoint/pragma/analyze/reindex。
sqlite3 形状：点命令与裸名双接受（.dump=dump、
.integrity_check=integrity-check，下划线/连字符
统一），结果 stdout、错误 `Error: <message>`
stderr，成功退出 0、失败退出 1，integrity-check
报告非 ok 退出 1；pragma 三形 name/name=arg/
name(arg) 与独立 arg token 均可，pragma
integrity_check 保持 integrity 退出语义；
analyze/reindex load 后落盘 save。无新语义，
全是 phase159–168 Duck_db API 的薄接线，独立
duck 二进制将共用此模块。修前复现：duck 被当
目录位置参数、root help 报错退出 1。
- 新增 test_duck_phase169 35/35 ok（help/无命令/
  未知/错 arity/缺文件退出码、integrity 健康与
  点名下划线形、pragma 四形、.dump+import 往返
  与拒覆盖、.backup、checkpoint 默认/truncate/
  坏 mode、.vacuum、analyze 表/全库/未知表、
  reindex 全库/单索引/未知、journal 帧翻字节
  integrity 退出 1→.recover 抢救后 integrity
  ok 与拒覆盖）；二进制冒烟 duck --help、
  duck integrity-check rc0、root help 列 duck。
- phase19–168 基线 4014 逐个亲跑全过，含
  phase169 合计 4049 ok/0 fail。显式 sqlite
  子集 10/10。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、加密/压缩信封文件经
  CLI（独立原型面、未接内嵌）、legacy v1/v2
  真文件 CLI；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- v1_migration 移植（遗留 v1 会话导入仍写 sqlite）；
- migrations/schema 升级的 duck 原生版本故事；
- FTS5/MATCH/bm25 同序（现降级扫描明记）；
- FK 普遍强制（现显式补偿 + 明记不强制）；
- 同库互读（原版 sqlite 格式互读未满足）；
- sqlite3 CLI 子进程仍为默认后端与遗留读者保留；
  server9.stats_main_sql 为无调用方遗留 SQL 串。

## 第一百七十阶段（2026-12-25，删 sqlite 回退第一刀）

用户定：不能回退、必须全量替换，用户不需要安装
sqlite。本阶段删两处已分发绕过点的 sqlite else
分支，--db sqlite 显式保留本阶段不动，存量导入
读者保留：
- Mcp_resilience.prune 与 Video_generation.finish
  无条件走 duck（classified 双子不变），不再按
  Duck_backend.enabled 分发；显式 sqlite 后端下
  这两处也只动 duck 文件、sqlite kv 原样不动
  （过渡态明记：sqlite 模式下经 Kv 写入的
  video/mcp 记录这两处看不见，删 --db sqlite
  时一并收口）。
- Deps.optional_deps 删 sqlite3 条目与包名映射：
  首跑安装提示不再提供装 sqlite3；显式
  --db sqlite 缺二进制仍在使用处报
  cannot-execute（phase27 钉死）。
- phase124/132/27 与 test_deps_install 的 sqlite
  段同步改新语义，计数不变。
- 新增 test_duck_phase170 12/12 ok（deps 无
  sqlite3、missing/install hint 不提 sqlite、
  sqlite 后端下 prune 删 duck 过期留 fresh 与
  sqlite 行、finish 落 duck completed 留 sqlite
  running 行、重复 finish 拒+清 blob、duck
  默认 prune 不变）；修前 6 红复现。
- phase19–169 基线 4049 逐个亲跑全过，含
  phase170 合计 4061 ok/0 fail。显式 sqlite
  子集 10/10。lib+bin 构建 rc=0（4.14.1 -j2）。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；--db sqlite 本体、
  spawn 点（主后端子进程/probe/v1-next 源/Zed
  轮询）、Windows/Android 捆绑 sqlite3 仍在，
  后续阶段逐刀删；不声称 lion 合并门槛满足。

## 第一百七十一阶段（2026-12-25，worktree transaction 分发收口）

盘点：worktree 行操作早已分发 duck（phase11/115），
但 Worktree.store_transaction 无条件调
Sqlite_store.transaction，duck 后端下仍对 sqlite
子进程 exec BEGIN IMMEDIATE/COMMIT/ROLLBACK：
refresh 的 discovered/removed 写各自 persist，
中途异常已落的行不回滚，事务是假的。本阶段
事务本身分发，与 phase166 savepoint 语义对齐：
- Sqlite_store.transaction 按后端分发：duck 走
  Duck_backend.transaction，显式 sqlite 原样
  BEGIN IMMEDIATE。通用 duck 写（kv 等）同事务
  加入，不只 worktree 行。
- Duck_backend.transaction 全程持 state mutex +
  advisory 文件锁，with_duck 同线程可重入（嵌套
  后端操作不重载不重锁），跨线程/跨进程不交错，
  同 BEGIN IMMEDIATE 隔离；原子性靠 phase166
  savepoint：事务内 persist 只标 dirty 不落盘，
  commit release 后单次 persist，异常
  rollback_to + release 后原样抛出、文件不动；
  只读事务不改文件。嵌套事务 join 外层同
  sqlite：内层异常被外层捕获则内层写随外层
  提交，未捕获全回滚。
- Worktree 内存后端 store_transaction 快照
  rows/clock，异常回滚，不再半应用 refresh。
- 新增 test_duck_phase171 19/19 ok（duck 提交
  可见+落盘、persist 延迟至 commit、不碰
  sqlite 文件、异常回滚 store 与文件、嵌套
  join 两形、kv 同事务延迟/回滚、并发 reader
  事务中阻塞事务后见提交行、只读事务文件
  不变、内存回滚、显式 sqlite 提交/回滚不变）；
  修前 6 红复现（persist 不延迟、duck/内存
  回滚不成立、嵌套语义错）。
- phase19–170 基线 4061 逐个亲跑全过，含
  phase171 合计 4080 ok/0 fail。显式 sqlite
  子集 10/10。lib+bin 构建 rc=0（4.14.1 -j2，
  含 pty_daemon）。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、跨进程事务中途
  kill -9（文件锁随进程释放、savepoint 未
  落盘，预期同 sqlite 回滚，未实测）；回调
  阻塞等同文件其他线程/进程会死锁，同持锁
  回调通例；不声称 lion 合并门槛满足。

## 第二十阶段（2026-12-23，删 sqlite 尾巴：v1/FK/FTS）

三件按价值序全部落地。默认 sqlite 路径行为不变（原 SQL
保留、仅加 duck 分发分支；一处既有 bug 顺手修见下）。

### 1) v1_migration 移植到 duck

- --db duck 下旧 v1 数据（session/message/part、
  migration_v1_api_message、opencode-next.db）仍从其 sqlite
  源文件读——v1 数据本就住在那里——但全部目标写改走共享
  duck 文件：迁移状态 kv、project、session_v2、
  session_message、event_sequence、event 清理。源文件不写
  （无 BEGIN/COMMIT、不 DROP migration_v1_api_message，
  duck kv 的 completed 状态防重跑）；源 project 行先
  insert-or-ignore 导入 duck，否则旧会话会被误派 global。
- 原子性偏离明记：duck 写不是一个 sqlite 事务。恢复游标
  改为每会话落地后才写，每步幂等（session insert-or-
  ignore、投影消息 delete+reinsert、API 消息 insert-
  ignore），崩溃中途的会话下次重处理而非跳过。
- cli_wire：duck 下 sqlite 文件不存在即 Completed 且不
  创建文件；存在则作迁移源打开。opencode-next.db 打开时
  临时切 sqlite 后端，避免触发第十九阶段存量导入、在其
  旁生成 .duck 文件。
- 顺手修既有 bug：select_next_rows 缺列投影带 AS 别名，
  被 encoded_column 的 CAST 包裹后语法错误，旧版 next
  schema 缺 nullable 列时 sqlite 路径同样会炸；投影改裸
  表达式。

### 2) FK 普遍强制补强

终版 schema 21 处 REFERENCES（19 ON DELETE CASCADE +
2 SET NULL）盘点：project/session/message 父删级联此前
已有显式补偿，本阶段补齐其余并加父行检查。

- 级联/SET NULL 补偿补齐：account 删 ->
  account_state.active_account_id 置 NULL（org 保留）；
  blob 删 -> blob_ref 级联；blob_v2 删（含 blob_v2_remove）
  -> blob_ref_v2 级联 + session_asset.blob_id 置 NULL。
  至此 19 CASCADE + 2 SET NULL 在分发层全有补偿路径
  （event 的父 event_sequence 无删除入口，
  delete_aggregate 为显式补偿）。
- 父行检查（Duck_db.fk_*，分发层同一把 duck 锁内写前
  查）：session_v2->project（put_session 新建/迁移
  location）、permission/project_directory/worktree/
  env_secret->project、instruction_entry/instruction_state/
  session_inbox/session_part/session_asset/blob_ref/
  blob_ref_v2/codemode_repl_session/codemode_repl_blob_ref
  ->session_v2、session_part->session_message、
  blob_ref->blob、blob_ref_v2/session_asset->blob_v2、
  event->event_sequence、account_state->account。缺父行
  报错形同 sqlite foreign_keys=ON（OR IGNORE/OR REPLACE
  也不抑制 FK，实测一致）；unit 返回的分发点丢弃并
  stderr 明记，同其 sqlite 路径 ignore exec 错误的形状。
- 偏离明记：Duck_db 原始行函数不查 FK（存量导入顺序与
  独立接线测试不受影响），强制点在分发层；sqlite_store
  内部消息路径的 blob_ref/asset/part 写靠同流程先建父行
  （append 已查 session、blob 行先于引用），未逐点加查。
  独立 test_duck_* 种子此前缺父行（stub 无 FK 从未校验），
  已补种子父行，合计仍 536 ok。

### 3) FTS 同序改进

- duck 扫描评分对齐 FTS5 bm25(session_search, 3.0, 2.0,
  1.5, 1.0)：idf 精确式 log((N-n+0.5)/(n+0.5)) 且下限
  1e-6（sqlite3 3.45 实测：词出现在过半文档时 idf 恰为
  1e-6 而非负值）、列权重进 tf 饱和（k1=1.2、b=0.75）、
  语料统计全局（不随 directory/project 等过滤收缩，
  同 sqlite WHERE 不影响 bm25 统计）、hit 截断同 sqlite
  LIMIT、ASCII 词走完整 Porter 词干（与 FTS5 porter
  tokenizer 同算法，geology->geologi 等与 fts5vocab
  实测一致）。
- 差分语料验证：8 会话合成语料（title/user/assistant/
  compaction 四列、过半文档的常用词、词干变体）同数据
  双后端 12 组查询（单词/多词/常用词/词干/directory
  过滤/limit）session 序逐组一致。
- 仍降级明记：searchBackend 标注保留
  duck-scan-degraded——无 phrase/prefix/boolean FTS
  语法（词 OR 匹配同 plain fallback）、非 ASCII 词干与
  变音处理只到 snippet 归一化程度、同分 tie 序 duck 按
  updated/id、sqlite 未定、扫描 O(语料) 无索引。真实
  语料同序仍是合并门槛，未声称满足。

### 读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase20（真实 lib、隔离临时目录合成
  数据）41/41 ok：v1 duck 全链（状态 required->completed、
  源文件 digest 不变、proj 保留/global 改派/API 恢复/
  next 导入/水位/重跑无重复/缺文件不创建）、FK 父行
  检查与级联/SET NULL、FTS 差分 12 组同序。
- 既有 15 个独立 test_duck_* 合计 536 ok/0 fail（基线
  不变，种子补父行）；test_duck_phase19 40/40（env_secret
  种子补 project 父行）；合计 duck 测试 617 ok。
- 默认 sqlite db 相关子集 10/10（同第十九阶段清单）；
  test_v1mig/test_tools2/test_server_gap/test_server_events/
  test_worktree 亦过。真实二进制隔离 HOME --db duck
  --help/session list rc=0 且不创建 sqlite 文件。

### 还剩什么才能彻底删 sqlite 依赖

- migrations/schema 升级的 duck 原生版本故事；
- 同库互读（原版 sqlite 格式互读未满足，lion 合并门槛）；
- FTS5 phrase/prefix/boolean 语法与索引化（现扫描降级
  明记，bm25 序已对齐合成差分语料）；
- FK 原始行层强制（现分发层强制 + 明记）；
- sqlite3 CLI 子进程仍为默认后端与遗留源读者（v1/next
  源文件、存量导入）保留。

## 第二十一阶段（2026-12-23，duck schema 升级版本故事）

删 sqlite 清单最后一件结构项：duck 文件带 schema 版本，
旧文件打开自动迁移，新文件被旧代码明确拒绝。

### 版本故事设计

- 文件头：DUCKDB2 帧流首帧改为 'H' 头帧（'H' + u32be
  schema 版本），其后才是 snapshot 帧；当前 schema 版本
  = 1（`Duck_db.current_schema_version`）。新文件与压实
  重写都带头帧，增量 append 不变。
- 兼容旧文件：无头帧的 DUCKDB2（snapshot 首帧）与
  DUCKDB1 整文件都按 schema 版本 0 读入，`load` 时
  自动迁移到当前版本后才返回；显式头帧版本 0 同样
  迁移。迁移按列名对齐 33 张已知表（注册表
  `known_schema`，与 `*_init` 同序）：缺表建空表、缺列
  填默认（时间/计数/位置等整数列填 0、其余 NULL，
  同 sqlite DEFAULT 0 形状）、列序归一到当前序（访问
  器是位置式）、未知表原样保留。已知表带当前 schema
  不认识的列时迁移明确报错拒绝——不静默丢列丢数据，
  原文件不动待人工处理。
- 迁移步进：一步一个版本（现 0->1 为对齐注册表），
  顺序执行、每步幂等；将来改已知表列形时 bump 当前
  版本并加一步。重复打开已迁移文件不重写（字节不变、
  不产生新备份），幂等成立。
- 新文件被旧代码打开：头帧不是 snapshot，阶段二十
  及更早代码以「first log record is not a snapshot」
  明确拒绝，不会误读或静默降级。反过来新代码打开
  头版本高于当前上限的文件，报「duck schema version
  N is newer than this build supports」并原样保留
  文件；DUCKDB9 之类未来格式 magic 同样明确报
  unsupported，不当损坏文件含糊处理。后端遇此走既有
  broken 态（读 miss、写丢弃、文件不动）。
- 崩溃安全与回滚口径：迁移先在内存对齐（形状错误
  磁盘零改动），再把原文件字节原子写到
  `<path>.bak-v<旧版本>` 作回滚副本，最后原子快照
  重写原路径（临时文件 + fsync + rename + 0600，
  同既有压实路径）。任一步失败原文件逐字节不变、
  不留临时半成品；崩溃中途只会留下旧文件或完整
  迁移后文件，不存在半迁移混合态。回滚 = 把
  `.bak-v<旧版本>` 拷回原路径（旧代码照常读），
  确认无误后可手动删备份；备份只在真迁移时产生，
  新文件与已迁移文件不产生。

### 读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase21 31/31 ok：旧文件字节手工
  构造（不经当前写出器）——无头 DUCKDB2 列重排/缺列
  /缺表/未知表迁移读回、默认值、头帧落盘、回滚副本
  与原字节一致、重复打开幂等、迁移后 append、回滚
  副本拷回再迁移、显式 v0 头、DUCKDB1 迁移、未来
  schema 版本与未来格式 magic 拒绝且文件不变、未知
  列拒绝不丢数据、备份/快照两处失败注入原文件不变
  不留半成品、新文件盖当前版本无备份。
- 既有 duck 测试基线全过：独立 15 个 536 ok +
  test_duck_phase19 40 + test_duck_phase20 41，
  合本阶段 31，duck 测试合计 648 ok/0 fail。
- 默认 sqlite db 相关子集 10/10（同第十九阶段清单）。
  真实二进制隔离 HOME --db duck --help/session list
  rc=0 且不创建 sqlite/duck 文件。全量 dune build
  仍只有 9 个上游既有测试文件错误（test_cli_wire/
  test_hooks2/test_par27/test_par94/test_tui10/
  test_tui11/test_ut_config/test_ut_core22/
  test_ut_session），不在 duck-db 修，非本阶段回归。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（原版 sqlite 格式互读未满足，lion 合并门槛）；
- FTS5 phrase/prefix/boolean 语法与索引化（现扫描降级
  明记，bm25 序已对齐合成差分语料）；
- FK 原始行层强制（现分发层强制 + 明记）；
- sqlite3 CLI 子进程仍为默认后端与遗留源读者（v1/next
  源文件、存量导入）保留。

## 第二十二阶段（2026-12-23，FTS phrase/prefix/boolean 语法）

duck 扫描搜索补齐 FTS5 标准语法子集，排序继续第二十阶段
bm25 同序口径，输出仍标注 searchBackend=duck-scan-degraded
（扫描实现、无索引）。默认 sqlite 路径不变。

### 语法子集与语义（sqlite3 3.45 FTS5 差分定）

- 分发：查询带 FTS 语法标记（引号、`*`、括号、`col:`、
  大写 AND/OR/NOT/NEAR、`^`、`{...}`）时按 FTS 语法解析；
  无标记的 plain 查询保持原 OR-of-terms fallback（与 sqlite
  应用层 plain fallback 同口径，第二十阶段差分不回归）。
  偏离明记：裸 `title:database` 与 `(database migration)`
  在 duck 按 FTS 语法（列过滤/隐含 AND），sqlite 应用层
  分发仍把它们当 plain 文本 OR；带标记的查询两侧同义。
- phrase：双引号短语相邻词序匹配，词经 Porter 词干后匹配
  （`"databases migrations"` 命中 database migration）；
  短语内 `*` 按 FTS5 实测忽略（该词按精确词干匹配）。
- prefix：`term*` 先把查询词 Porter 词干、再对词干后的
  文档词做前缀匹配（实测 `running*` 命中 run/runner，
  `runn*` 只命中 runner，`databas*` 命中 database）。
- boolean：AND/OR/二元 NOT 与括号，相邻 primary 隐含 AND；
  优先级 NOT > AND > OR；小写 and/or/not 是普通词（同
  FTS5）。一元 NOT 是明确报错（同 FTS5 语法错误）。
- 列过滤：`title:`/`summary:`/`user_text:`/`assistant_text:`
  （大小写不敏感）可加在词/前缀/短语前；df/idf 与 tf 只
  统计该列（同 FTS5 bm25 列过滤口径）。未知列报错。
- 计分：每 leaf（词/前缀/短语/列过滤）独立 df/idf 与
  出现次数 tf（短语按相邻实例数、前缀按命中词数）进
  bm25；leaf 只经满足的子表达式计分（失败的 AND/NOT
  分支不计、重复 leaf 逐次计），与 FTS5 bm25 实测一致。
  同分 tie 序仍 duck 按 updated/source、sqlite 未定。
- 不支持形明确报错、不静默降级：NEAR、`^` 锚（短语内
  亦然）、列集 `{a b}:`、列组 `title:(...)`、一元 NOT、
  未知列、空短语、未闭合引号/括号、尾随运算符、词中
  `*`、`+`/`-` 等特殊字符、转义引号；leaf 上限 128、
  括号嵌套上限 32，超限报错。

### 读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase22 56/56 ok：12 会话合成语料同数据
  双后端（sqlite FTS5 索引 vs duck 扫描），33 组差分查询
  （phrase 6/prefix 6/AND 与隐含 AND 3/OR 优先级括号 6/
  NOT 4/列过滤 6/plain 回归 2）session 序与每会话 match
  序逐组一致且非空；duck 独有形 3（裸列过滤序、括号
  隐含 AND 集合、小写 and 为词）；不支持/畸形 20 组
  断言显式报错。
- 既有 duck 测试基线全过：独立 15 个 536 ok +
  test_duck_phase19 40 + phase20 41 + phase21 31，合本
  阶段 56，duck 测试合计 704 ok/0 fail。
- 默认 sqlite db 相关子集 10/10（同第十九阶段清单）。
  真实二进制隔离 HOME --db duck --help/session list
  rc=0 且不创建 sqlite/duck 文件（仅 lock 文件）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（原版 sqlite 格式互读未满足，lion 合并门槛）；
- FTS 索引化（语法与 bm25 序已对齐合成差分语料，现仍
  O(语料) 扫描降级明记；真实语料同序仍是合并门槛）；
- FK 原始行层强制（现分发层强制 + 明记）；
- sqlite3 CLI 子进程仍为默认后端与遗留源读者（v1/next
  源文件、存量导入）保留。

## 第二十三阶段（2026-12-23，FTS 索引化）

duck FTS 查询从 O(语料) 扫描改倒排索引，phrase/prefix/
boolean/列过滤与 bm25 语义与第二十二阶段完全一致，
searchBackend 标注更新为 duck-index。默认 sqlite 路径
不变。真实语料同序合并门槛仍未验，不声称满足。

### 索引方案与理由

- 选择：进程内内存索引，不随 duck 文件持久化。首次
  duck FTS 查询时构建（build_all duck 仍为 no-op，构建
  发生在 search 内），之后增量维护。理由：duck 文件
  格式与第二十一阶段 schema 版本故事零改动（无迁移、
  无回滚面），索引永远可由行数据重建；代价是每进程
  首查付一次语料分词、索引占内存（token 数组 intern、
  两套 postings、doc 文本与原始行，每 duck db 一份、
  缓存至多 4 个 db）。
- 结构：词干词项 -> (文档, 位置) 倒排（列由 doc 类型判定）。stem 键
  （ASCII 词 Porter 词干、其余原词，与第二十二阶段
  prefix 比较形一致）进有序 Map，prefix leaf 是 Map
  区间；light 键（双重 stem_prefix）进哈希桶。term
  leaf 并 stem 桶（Porter 分支）与 light 桶（精确与
  light 分支：精确词必同 light 键），逐候选位置用
  token_matches 本身验证，语义与扫描由构造一致；
  phrase leaf 以最稀有词桶为锚、token 数组验相邻；
  列过滤、df/idf、tf、boolean 求值、分组截断与
  phase20/22 公式和 doc 集（标题/compaction/user/
  assistant、part 行文本、finished 门控、消息 doc
  随 session 行出现/消失）逐项相同，排序/分组/渲染
  与扫描共用同一函数。
- 增量维护：Duck_db 新增有界变更队列（只记
  session_v2/session_message/session_part 三张源表，
  所有活写路径都过 journal 记录点；上限 16384 条 /
  16MiB，保留半窗）。查询时按水位应用变更：增/删/
  改 session、message、part 只重导受影响 doc（part
  批量变更延迟到批末合并刷新；touch 类无文本变更
  不重导）。删除/替换的 doc 在 postings 中墓碑化、
  查询时过滤，墓碑超 1024 且多于活 doc 时由保留的
  原始行重建 postings。
- 失效/重建口径：缓存以 Duck_db.db 物理值键控，
  磁盘重载（他进程写文件）是新值、整索引重建；
  变更队列窗口被 outrun（水位落后保留窗）时
  changes_since 明确拒绝、整索引重建，不应用部分
  队列。索引不落盘，进程重启首查重建，duck 文件
  字节不变。
- 偏离明记：重复 session/message id（仅 unchecked
  插入或手工文件可达，正常写路径强制唯一）使 doc
  身份歧义，索引自标 duplicate 并回退扫描
  （searchBackend=duck-scan-degraded），直到
  delete/replace 变更触发重建可能清除；
  OPENCODE_DUCK_FTS=scan 强制扫描（差分/性能对照与
  逃生口）；空查询 list 仍扫描排序、标注保留
  duck-scan-degraded，只有 FTS 查询路径标
  duck-index；非 ASCII 词干/变音、tie 序等既有偏离
  与第二十二阶段相同。常见词查询候选集仍与命中数
  成正比（同 sqlite），索引省的是全语料分词与
  Porter 词干。

### 读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase23 239/239 ok：合成语料索引
  vs 扫描（OPENCODE_DUCK_FTS=scan）全 results JSON
  逐组一致——plain/phrase/prefix/boolean/列过滤/
  NOT/非 ASCII/变音/字母数字词/缺席词电池 29 组 +
  过滤器 6 组；增量十步（加 session+message、改
  message、删 message、改标题、part 增/替/删、
  streaming 转 finished、删/重加 session、消息先于
  session、compaction 改摘要）每步后电池 10 组
  再比对且关键命中逐项断言；重复 id 回退扫描与
  清除后重建、变更队列溢出（20000 次 touch）整
  重建、duck 文件拷贝重开重建、变更队列单元检查
  （kv 不记、源表记、未来水位拒、溢出拒旧水位、
  近窗保留）。
- 性能（合成 2000 会话 / 6000 doc、每会话标题 +
  user/assistant 各约 40 token）：首查含索引构建
  约 0.73–0.79 s；选择性查询（quokka /
  "quokka migration" / quokk* / quokka OR zebraplant）
  索引均值约 1.1 ms/查（100 查），扫描均值约
  1.43–1.50 s/查（4 查），约 1300 倍；四组查询
  索引与扫描结果逐字一致。
- 既有 duck 测试基线全过：独立 15 个 536 ok +
  test_duck_phase19 40 + phase20 41（sqlite FTS5
  差分，现走索引）+ phase21 31 + phase22 56
  （sqlite 差分，现走索引、标注断言更新为
  duck-index），合本阶段 239，duck 测试合计
  943 ok/0 fail。
- 默认 sqlite db 相关子集 10/10（同第十九阶段清单）。
  真实二进制隔离 HOME --db duck --help/session list
  rc=0 且不创建 sqlite 文件（仅 duck lock 文件）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（原版 sqlite 格式互读未满足，lion 合并
  门槛；真实语料 FTS 同序亦仍是合并门槛，未验）；
- FK 原始行层强制（现分发层强制 + 明记）；
- sqlite3 CLI 子进程仍为默认后端与遗留源读者（v1/next
  源文件、存量导入）保留。

## 第二十四阶段（2026-12-23，FK 原始行层强制）

第二十阶段把 FK 强制放在分发层（父行检查 + 级联补偿），
Duck_db 原始行函数不查并明记为偏离。本阶段把强制下沉到
原始行层，分发层保留为同语义的提前检查与幂等补偿。
默认 sqlite 路径不变。

### 注册表与三漏斗

- Duck_db.fk_registry：终版 schema 21 处 REFERENCES 全表
  （子表/列 -> 父表/键列 + ON DELETE 动作，19 CASCADE +
  2 SET NULL，与 sqlite_store schema 逐条对齐）。
- 强制点是全部领域行函数必经的三个漏斗：insert、
  map_rows_journal（更新）、delete_where（删除）。
  - insert：非 NULL FK 格必须指向存在的父行，否则报错
    且不写（形同 foreign_keys=ON，OR IGNORE/OR REPLACE
    亦不抑制）；NULL 格放行，同 sqlite。
  - update：变更的 FK 格必须指向存在的父行；父键被子行
    引用时改键拒绝（ON UPDATE NO ACTION，schema 默认）；
    未变更的 FK 格不复查，存量孤儿行 touch/改其他列
    照常（同 sqlite）；拒绝的更新整表不写（先校验后落）。
    map_rows_journal 因此改返回 result，26 个调用点传播。
  - delete：删父行递归级联子行（project -> session_v2
    -> session_message -> session_part 等全图），SET NULL
    两处（account_state.active_account_id、
    session_asset.blob_id）置空保留子行；每个子行变更都
    进 journal 与第二十三阶段变更队列，持久化重放与 FTS
    索引增量看到与分发补偿相同的变更序列；级联删
    session_message 行同步失效消息索引缓存。
- 形状容忍：子列/父键列在当前列形中缺席（迁移前形状）
  跳过该条，reconcile 管形状漂移；父表缺席算违规（父行
  不可能存在）。父行查找扫父表（行新到旧存储，刚写的
  父行靠前命中）；无父键索引，大表子行插入成本随父表
  行数线性，明记。

### 豁免开关与导入路径

- Duck_db.with_fk_suspended：有界动态作用域的
  foreign_keys=OFF（不查父行、不级联、不置空），可嵌套、
  异常恢复深度，不落盘。普通路径永不挂起。
- import_rows（第十九阶段存量导入入口）内部挂起：存量
  导入按 schema 表序走、子表在父表之前，顺序无法父先；
  导入的孤儿行原样保留（源库事实），导入后普通写恢复
  强制。phase24 测试含真实存量导入子先父后全链
  （sqlite 源 digest 不变）。
- load / journal 重放 / 压实 / schema reconcile 直接构造
  或重写 db 值、不经原始行层，无需开关；带孤儿行的旧
  文件照常加载，加载后强制恢复、孤儿 touch 照常。
- v1_migration 写序本就父先（global project、导入
  project、session、message），不挂起、保持强制
  （phase20 全链不回归）。

### 与分发层协调

- 第二十阶段 fk_* 父行检查保留：同锁内写前提前报错，
  错误串与行层一致（FOREIGN KEY constraint failed:
  子表.列 -> 父表）。
- 级联补偿变幂等 no-op：补偿点都在父删之后运行，子行
  已被行层级联删/置空，补偿再删/再置空找不到行；各点
  或忽略计数、或计数取自自身删除，不双重执行、不误报。
  带行外副作用的补偿不变且仍先行：remove_session 的
  blob 文件释放、project remove 的逐 session 清理。
- session_part_replace_message 预校验 FK 父行再删旧行，
  拒绝的替换不丢旧 part。

### 测试种子与语义更新

- 独立 test_duck_* 与 phase20/22/23 语料补父行种子
  （project/session/message 父行，断言语义不变）；
  phase23 两处按新语义更新：session 删除级联消息、
  重加 session 不恢复消息 doc（仅标题 doc 回来，索引与
  扫描仍逐组一致）；ghost 消息（消息先于 session）改在
  with_fk_suspended 下构造，模拟存量孤儿，断言不变。
- 新增 test_duck_phase24 126/126：注册表计数、21 条
  REFERENCES 逐条缺父拒绝/有父放行、更新改 FK/改父键/
  孤儿 touch、project 全图递归级联、message/blob/
  blob_v2/account/event_sequence/session 各父删动作、
  豁免开关嵌套/异常/挂起删不级联、import_rows 子先父
  后与孤儿保真、级联 journal 重放 + 变更队列 + 索引
  失效、孤儿文件加载后强制恢复、分发协调
  （Project_store.remove / remove_session /
  blob_v2_delete）、存量导入真实路径。

### 读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- duck 测试合计 1069 ok/0 fail：独立 15 个 536 +
  phase19 40 + phase20 41 + phase21 31 + phase22 56 +
  phase23 239（基线 943 全过）+ phase24 126。
- 默认 sqlite db 相关子集 10/10（同第十九阶段清单）。
- 真实二进制隔离 HOME --db duck --help/session list
  rc=0 且不创建 sqlite 文件（仅 duck lock 文件）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（原版 sqlite 格式互读未满足，lion 合并
  门槛；真实语料 FTS 同序亦仍是合并门槛，未验）；
- sqlite3 CLI 子进程仍为默认后端与遗留源读者（v1/next
  源文件、存量导入）保留。

## 第二十五阶段（2026-12-23，冷启动优化：懒加载 + key 索引持久化 + 行界扩容）

defgraph 对比（~/workspace/defgraph-bench/REPORT.md）暴露冷启动
差距：large 档 duck 打开全载入 0.89s vs sqlite 懒加载 0.003s、
key 扫描 0.64s/千次、edges 130000 超 65536 行界分两表。本阶段
三件一起收，默认 sqlite 路径不变。

### DUCKDB3 分段格式与懒加载

- 新格式 DUCKDB3：magic + 'H' schema 版本帧（第二十一阶段
  语义不变）+ 'G' 目录帧（每表列形/行数/段表、每索引段
  位置、snapshot_end）+ 每表 'T' 行段帧（≤1024 行且约
  ≤4MiB/段，行带长度前缀）+ 每索引 'X' 索引段帧；journal
  帧（C/I/D/R + 新增 K 建索引）仍 append 在 snapshot 区
  之后，撕裂尾忽略+下次 save 截断、完整帧校验和错整载
  拒绝、压实阈值等语义不变。
- load 只读头+目录+journal 尾：表以 snap 段表驻留，
  row_count/columns 由目录答；select_all 与一切写漏斗
  （insert/delete_where/map_rows_journal/FK 父查与级联/
  p15/account_state/event_sequence 直摸 rows 处）首次触表
  时物化该表（段帧 MD5 校验后解析），未触表不读。
  table_materialized 可观测。
- 崩溃一致性口径变化明记：段/索引载荷损坏不再在 open
  时发现，而在首次触该段时校验报错（不造行、其他表不
  受影响）；目录/头/journal 仍 open 全校验。key 取行另
  验索引内 MD5 前缀与键格本身。
- 格式演进：DUCKDB1/2 照旧全量解析加载（load 不改文件、
  只读安全）；首次 save 重写 DUCKDB3 前把原字节存
  <path>.bak-fmt<1|2> 回滚副本（已有副本保留更旧原版，
  写副本失败则 save 报错、原文件不动），与 schema 迁移
  .bak-v<old> 同规。旧代码读 DUCKDB3 走既有
  "unsupported duck file format" 明拒。schema 迁移
  （版本 < 当前）路径不变：物化后 reconcile、.bak-v
  副本、原子重写。
- 已知未打平：单行冷更新仍物化整表（delete_where/
  map_rows/insert 触表即物化；large sections 改 1 行
  mutate 约 0.55–0.81s，打开已降至毫秒级、append save
  本身约 0.04s 含 fsync）。键控 overlay 更新（按索引
  定位段/行、journal R/D 不物化）是下一件，明记未做。

### key 索引持久化

- Duck_db.create_index db table column 声明索引（重复声明
  幂等、未知表/列报错），声明进 journal（K 帧）随 append
  持久化，snapshot/压实时写成索引段：条目 = 键格 + 行
  绝对偏移 + 行长 + 行 MD5 前缀，插入序。
- lookup_by db table column key：有索引走内存哈希
  （首次查由索引段快速恢复；索引段缺席时段扫只抽键格
  建表、行仍在盘；表已物化则由行建），取行按偏移直读
  不物化整表；无索引扫描回退（物化该表）。重复键/NULL/
  Int/Text 键同语义，插入序返回。
- 增量维护：insert 向在场缓存加 live 条目（无缓存则作废
  持久段标记、按需重建）；delete/update 作废缓存与持久
  标记；journal 重放触表同样作废；压实后索引段重写、
  缓存丢弃按新偏移恢复。索引不自动建：调用方按查询形
  声明（defgraph bench 按 sqlite 索引口径声明四条）。

### 行界扩容 65536 -> 262144

- 格式计数本就是 u32，扩界只动界常量与校验：内存代价
  是物化时行链表线性（262144 小行约数十 MB，段懒加载
  下未触表零行内存）；索引段条目随行数线性（large 四
  索引约 +8MB 文件）。edges 130000 单表装载验证。
  test_duck_session_message 界断言同步改 262144。

### defgraph 三档复测（详见 REPORT.md phase25 节）

- 打开：small/medium/large duck 0.0001s vs sqlite
  0.000/0.001/0.003s，打平（原 duck 0.019/0.234/0.892s）。
- key 查 1000 次（hash->section，含首次索引段恢复）：
  duck 0.039/0.028/0.074s vs sqlite 0.015/0.017/0.019s
  （原扫描 0.012/0.186/0.637s）；duck 取全行字节、
  sqlite 只算 length，口径差异明记；索引恢复约
  0.014–0.024s/条（32k 条目）是剩余主项。
- 批量 100：duck 0.0031/0.0016/0.0020s vs sqlite
  0.0004/0.0007/0.0008s。失效闭包 20：duck 建邻接
  （含物化 edges）0.003/0.032/0.143s + 闭包
  0.012/0.157/0.559s vs sqlite 递归 CTE
  0.064/1.098/7.843s。文件：duck
  1,527,591/25,937,975/115,815,591B vs sqlite
  1,560,576/32,403,456/138,194,944B（索引使 duck 文件
  较 phase24 前 +2–8%，仍小 2–20%）。装载 save 变慢
  （large 6.92s vs 原 4.08s，索引段构建），明记。
- 校验和三档与 sqlite 逐项一致（key/batch/闭包）。

### 测试读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- duck 测试合计 1117 ok/0 fail：独立 15 个 536 +
  phase19 40 + phase20 41 + phase21 31 + phase22 56 +
  phase23 239 + phase24 126（基线 1069 全过）+
  phase25 48（懒加载正确性、索引持久化重启、扩容界、
  段/目录损坏、撕裂尾、格式升级回滚副本）。
- 默认 sqlite db 相关子集 10/10（同第十九阶段清单）。
- 真实二进制隔离 HOME --db duck --help/session list
  rc=0 且不创建 sqlite 文件（仅 duck lock 文件）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（原版 sqlite 格式互读未满足，lion 合并
  门槛；真实语料 FTS 同序亦仍是合并门槛，未验）；
- sqlite3 CLI 子进程仍为默认后端与遗留源读者（v1/next
  源文件、存量导入）保留；
- 冷启动剩余项：单行冷更新物化整表（键控 overlay 未
  做）、索引段恢复仍全量解析条目（排序索引段二分/
  mmap 未做）、装载 save 索引构建成本。

## 第二十六阶段（2026-12-23，默认后端切 duck + 遗留源读者收口）

默认后端翻转：无 `--db`、无环境变量时走 duck（33/33 表）；
`--db sqlite` 或 `OPENCODE_KV_BACKEND=sqlite` 显式走原 sqlite
路径，代码路径不删、SQL 逐字不变；显式 `--db` 压过环境变量，
`--db duck`/`OPENCODE_KV_BACKEND=duck` 与默认等价。选择点仍是
`Duck_backend.enabled` 一处（Cli.run 把提取结果原样
set_backend，缺席为 None、现解析为 duck），全部 dispatch
模块与 store_wiring/cli_wire/sqlite_store 的 duck 分支自动
成为默认路径。CLI 帮助 `--db` 行同步标注 duck (default)。

### 存量与遗留源读者（只读清单）

- 存量导入（第十九阶段）：默认首次打开、duck 文件不存在而
  opencode.db 存在非空时，33 表单向导入；sqlite 以
  mode=ro&immutable=1 只读打开、导入前后 digest 校验原文件
  未改，失败不留半成品 duck 文件。导入后 duck 期写入永不
  回写 sqlite；回滚 = 删 duck 文件 + `--db sqlite` 启动。
  未 checkpoint 的 -wal 不读、极旧 schema 先 `--db sqlite`
  跑一次升级再默认启动（同第十九阶段口径）。
- v1 遗留源（第二十阶段）：legacy session/message/part、
  migration_v1_api_message、opencode-next.db 仍从其 sqlite
  源文件只读读取，目标写全走 duck，源文件不写（无
  BEGIN/COMMIT、不 DROP）；opencode-next.db 打开时临时切
  sqlite 后端防触发存量导入、旁不生成 .duck 文件。默认下
  sqlite 文件缺席时 v1 直接 Completed、不创建文件。
- migrations/schema 升级体仍只在显式 sqlite 路径运行：
  默认 duck 下 store_wiring 跳过 probe/bootstrap/upgrade，
  不对 sqlite 文件做任何 schema 写。
- sqlite3 CLI 子进程仍在：默认 duck 且 sqlite 文件存在时
  以只读 immutable 连接打开作遗留读者；文件不存在时连
  :memory:（不创建 sqlite 文件）承接 stray sqlite 读者。
  因此 deps 门 sqlite3 仍为 required，本阶段未动。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase26 32/32 ok（真实 lib、隔离临时
  目录合成数据）：选择矩阵 8（默认/env/显式优先级/提取）、
  默认全新打开不建 sqlite + duck 落盘重启读回、显式
  sqlite 与 env sqlite 建 sqlite 不建 duck、存量导入在
  默认首次打开触发（kv/session/message 读回、digest
  前后不变、duck 写不碰 sqlite、重启不重导入）、v1/next
  遗留源在默认下只读完成（双源 digest 不变、next 旁无
  .duck、会话落 duck）。
- 既有 duck 测试基线 1117 全过：独立 15 个 536（其中
  以 set_backend None 当 sqlite 的段改显式 Sqlite、
  test_duck_kv 默认段改新默认语义，断言数不变）+
  phase19 40 + phase20 41 + phase21 31 + phase22 56 +
  phase23 239 + phase24 126 + phase25 48；合本阶段 32，
  duck 测试合计 1149 ok/0 fail。
- 显式 sqlite db 相关子集 10/10（OPENCODE_KV_BACKEND=
  sqlite，同第十九阶段清单）。同子集在新默认下 5/10：
  失败 5 个是 sqlite 专属假设（migrations 表、space
  sqlite 行、FK 孤儿报错等），非 duck 路径回归；上游
  sqlite 专属测试今后须显式钉 sqlite 后端。
- 真实二进制隔离 HOME：默认 --help/session list/stats
  rc=0 且不创建 sqlite 文件（仅 duck lock）；--db sqlite
  session list rc=0 建 opencode.db；合成存量库默认首次
  启动导入 1 行、md5 前后不变、duck 文件 0600、重启
  stats rc=0 且 md5 仍不变。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（原版 sqlite 格式互读未满足，lion 合并
  门槛；真实语料 FTS 同序亦仍是合并门槛，未验）；
- sqlite3 CLI 子进程与 deps required 门：遗留源读者
  （存量导入、v1/next）与 :memory: stray 读者连接仍
  依赖它；删它须先给遗留源一个非 sqlite3 的只读读者
  或宣布放弃存量/v1 导入；
- 上游 sqlite 专属测试在新默认下须显式钉
  OPENCODE_KV_BACKEND=sqlite（全量 runtest 未在本机跑，
  按 AGENTS.md 在 GitHub Actions）；
- 冷启动剩余项（第二十五阶段）：单行冷更新物化整表、
  索引段恢复全量解析、装载 save 索引构建成本。

## 第二十七阶段（2026-12-23，键控冷更新 overlay + deps 门降级）

bear 直问批量更新是否只物化一次、append/journal 增量写
计划，本阶段落地：单行/批量冷更新不物化整表。

### 键控 overlay 设计

- API：`Duck_db.update_by_key` / `update_many_by_key`
  （`(key, old -> new)` 列表）与孪生
  `delete_by_key` / `delete_many_by_key`。键列必须有已
  声明索引（`create_index`），无索引诚实报错、绝不扫表；
  每键须恰好命中一行，批内重复键拒绝；全部键、行宽、
  格界、FK 规则先校验后应用，拒绝的批什么都不写。
- overlay：懒表以快照行文件偏移为身份记替换行/墓碑
  （`ov_replaced`），冷插入行记 `ov_inserted`；
  `insert` 进懒表也不再物化。批量只付一次索引缓存
  构建（索引段解析）+ 命中行取回，N 行不重付目录/
  索引成本；已物化表则单趟扫行应用。
- journal：整批一个校验和帧（`B` 更新 / `E` 删除，
  只存键+新行，旧行由索引定位），`save` 一次 append
  写 + fsync。崩溃一致：撕裂的批帧在下次 load 整批
  丢弃、绝不半批；完整帧校验和坏则整载拒绝（同既有
  journal 口径）。重启 replay 以索引重建 overlay、
  不物化；旧 `I` 帧 replay 同样进 overlay，旧 `D`/`R`
  帧（谓词删除/行映射产生）replay 仍物化该表，明记。
- read-your-writes：`lookup_by` 立即见 overlay 行
  （在场索引缓存逐条维护、缺席的构建时 reconciling
  overlay：替换行按新键格重键、墓碑丢弃、冷插入行
  排在快照行后）；`select_all`/谓词删除/行映射物化时
  把 overlay 折入行序。键格变更、FK 父键变更拒绝、
  子 FK 指向缺失父拒绝、键控删父级联，均同第二十四
  阶段语义（父/子存在性有声明索引时走索引、不物化）。
  phase-23 change feed 记录键控更新的 old/new。
- 界：批 journal 超 16MiB 内存 journal 上限时 save 走
  快照压缩（物化折叠），同既有口径；旧代码读含 `B`/`E`
  帧的文件会诚实报坏日志类型，不静默误读，压缩后
  回到纯快照。

### defgraph large 冷更新实测（详见 REPORT.md phase27 节）

large 档（32000 定义/130000 边）sections 表冷更新，
每档预拷贝 3 份 + sync 后新进程跑，取中位，总耗时
（打开+更新+落盘）：单行 duck 0.058s vs sqlite
0.116s；批量 100 duck 0.289s vs sqlite 0.412s；批量
1000 duck 2.294s vs sqlite 3.139s。duck 全程
materialized=false。单行更新段 0.027s 主项是 32k 条
索引段首次解析；批量每行成本在本机紧内存下由随机
取行 IO 主导（两侧同条件），同文件热跑批量 1000
更新段 duck 0.008–0.010s（overlay 行已在缓存）vs
sqlite 0.157–0.222s，但 duck 重启 replay 批帧使打开
段随帧数增长（0.049–0.076s），压缩阈值内可控。
phase25 单行冷更新总耗时约 0.73s（物化整表），本
阶段 0.058s。

### sqlite 子集钉显式 + deps 门评估

- db 子集 10 个测试（test_sqlite_store/test_blob2/
  test_migrations/test_store_wiring/test_session_store/
  test_session_deep/test_stats_debug/test_space_sqlite/
  test_sessions/test_session）从大 stanza 拆出，
  `test/dune` 以 setenv 钉 `OPENCODE_KV_BACKEND=sqlite`；
  无环境变量 `dune runtest` 子集 10/10。新默认下
  5/10 的失败是 sqlite 专属假设，今后同类上游测试
  同法钉。
- deps 门：sqlite3 由 required 降为 optional，
  `required_deps` 为空。配套 `Sqlite_store.open_store`
  在 duck 后端下不再于打开时 spawn sqlite3 子进程，
  首次 stray/遗留 SQL 使用时才懒 spawn（只读遗留文件
  或 :memory:，口径不变）；纯 duck 启动不需要 sqlite3
  二进制，缺失时首次遗留读诚实报 cannot-execute，
  显式 `--db sqlite` 打开仍 fail-fast。首跑安装提示
  仍列 sqlite3（optional）并可一并安装。
- sqlite3 CLI 子进程不能删，门槛明记：显式
  `--db sqlite` 是完整写后端（不只是读者），存量
  导入与 v1/next 遗留源是 sqlite 文件只读读者。删它
  须先二选一：(a) 宣布放弃显式 sqlite 后端 + 存量/
  v1 导入；或 (b) 写原生 sqlite 文件只读读者并覆盖
  WAL/overflow 页/freelist/文本编码/schema 解析且对
  真实库差分验证，同时仍保留显式 sqlite 写路径的
  替代。两者都不是本阶段可诚实宣称完成的。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase27 38/38 ok：单行/批量冷更新
  不物化、键格变更重键、批校验原子性（缺失/重复/
  非唯一键、无索引、错宽）、journal append 量级、
  重启 replay 冷重建、冷插入/更新/删除、墓碑、
  select_all 折叠、撕裂批帧整批丢弃、校验和翻转
  拒绝、活表批量、FK 三规则、change feed、deps 门
  与懒 spawn（缺 sqlite3 时 duck 打开不建文件、
  stray SQL 诚实报错、显式 sqlite fail-fast）。
- duck 测试合计 1187 ok/0 fail（基线 1149 + 本阶段
  38）：独立 15 个 536 + phase19 40 + phase20 41 +
  phase21 31 + phase22 56 + phase23 239 + phase24
  126 + phase25 48（冷插入/replay 预期改新口径，
  断言数不变）+ phase26 32 + phase27 38。
- db 子集钉显式 sqlite 后 `dune runtest` 10/10；
  test_deps_install/test_tui_fix/test_http_engine
  按新 deps 口径更新并过。
- 真实二进制隔离 HOME：默认 --help/session list
  rc=0 不建 sqlite 文件；--db sqlite session list
  rc=0 建 opencode.db。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（lion 合并门槛）与真实语料 FTS 同序，
  未验；
- sqlite3 CLI 子进程：见上门槛（放弃显式 sqlite +
  遗留导入，或原生只读读者 + 写路径替代）；
- 冷启动剩余项：索引段恢复全量解析（排序索引段
  二分/mmap 未做，单行冷更新 0.027s 主项）、装载
  save 索引构建成本、旧 D/R 帧 replay 物化、领域层
  调用点尚未改走键控 API（现多经 select_all 物化，
  键控冷路径已备、接线未做）。

## 第二十八阶段（2026-12-23，排序索引段二分恢复 + 装载 save 优化）

### 排序索引段 'Y' 与按需 probe

- 新快照的声明索引段由 phase25 'X'（插入序条目）改写为
  'Y' 排序段：条目按 (key, 插入 seq) 排序，512 条一块；
  段头后是块目录（每块首/末 key、块偏移/长度、块 MD5），
  目录本身带 MD5（段头前缀+目录）；块内先放条目偏移表，
  条目为 key 格 + 行偏移/长度/行 MD5 前缀 + seq。key 全序
  Null < Int < Text，与格相等一致；重复 key 跨块时按 seq
  保持插入序。
- 冷 lookup/keyed 更新走 probe 路径：首次只读段头+块目录
  并验目录 MD5，之后按目录二分定位可能含 key 的块、只读
  并验该块 MD5、块内偏移表二分、只解码命中条目；触过的
  块缓存（上限 256 块，满则整清，界定常驻索引字节）。
  不再把整条索引解析进哈希表。未触块的损坏在首次触该块
  时暴露（与 phase25 段损坏首次触暴露同口径、粒度更细）；
  命中行仍验行 MD5 前缀与 key 格本身。
- probe 只服务干净快照（overlay 为空、索引段未过期）。
  overlay 非空（冷更新/冷插入后读己写、journal replay 后）、
  段过期、活表、phase25 'X' 段一律走原全量哈希缓存路径，
  overlay 对账语义不变；缓存一旦建成仍逐条维护并优先。
  'X' 段文件照常可读、可键控更新、可 append journal，
  下一次快照重写自动转 'Y'（phase28 测试内嵌 phase27
  代码生成的 'X' fixture 验证）。旧代码读 'Y' 段会诚实
  报 bad index record type，不静默误读。
- 代价：条目多 seq 4B + 块偏移表 4B/条，defgraph large
  文件 115,815,591 -> 117,651,641 B（+1.6%，仍比 sqlite
  138,194,944 B 小 15%）。

### 装载 save 索引构建与流式写

- 快照 save 改流式：先建 plan（段 payload + 索引 payload
  + 目录），再逐帧写临时文件（长度+payload+MD5 分开写），
  不再拼整文件字符串、不再为每段造 framed 拷贝。
- 段 span 不再保留每行字节（原 spans 与段 payload、整文件
  串三份并存，是 large save 峰值内存与 GC 主项），只留
  (偏移, 长度, MD5 前缀)；行 MD5 前缀每张被索引表只算
  一次、多索引共享（defs 双索引原算两遍），无索引表不算。
- build_segments 以计数器代 List.length（原每行 O(段行数)），
  行 buffer 按格字节数预估容量；索引构建以数组+已排序
  检查（主键形插入序免排序）代链表 concat/iter2。
- defgraph large 装载 save 6.922s -> 2.761s（同机两遍
  2.817/2.761），insert+save 0.511+2.761=3.272s vs sqlite
  1.475+1.179=2.654s；剩余主项是 98MB section 行 MD5 前缀
  + 段帧 MD5 + 117MB 写盘 fsync，完整性口径未降。

### defgraph large 复测（详见 REPORT.md phase28 节）

- 单行冷更新更新段 0.0266s -> 0.0046s（索引全解析主项
  消除，剩余为目录+单块读与命中行取回），总 0.0584 ->
  0.0400s vs sqlite 同轮 0.1641s；save fsync 0.031s 已是
  duck 总耗时主项。
- key 查 1000：hash 抽样段 0.0179 -> 0.0099s，key 查段
  0.0740 -> 0.0391s vs sqlite 0.019s（sqlite 只算
  length(data)、duck 取回全行，口径差异同 phase25）；
  剩余为 2000 次随机取行 IO。校验和两侧一致，
  lazy_after_key=true。
- 批量 100 冷更新本轮两侧同条件变慢（随机取行 IO/内存
  条件），duck 总 0.471s vs sqlite 0.807s（中位），不与
  phase27 跨轮比绝对值。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase28 45/45 ok：多块排序 probe
  （text/int/NULL/负数/首末/缺失/跨块重复插入序/空索引）
  不物化、逆序插入 save 排序、probe 键控单行/批量/删除、
  overlay 读己写与重键、冷插入、journal replay、快照
  重写、保存进程内 lookup、'X' fixture 兼容与转 'Y'、
  索引块/目录/段行三处损坏注入（未触块仍可答）。
- duck 测试合计 1232 ok/0 fail（基线 1187 + 本阶段 45）：
  独立 15 个 536 + phase19 40 + phase20 41 + phase21 31 +
  phase22 56 + phase23 239 + phase24 126 + phase25 48 +
  phase26 32 + phase27 38 + phase28 45。
- 显式 sqlite 子集 10/10（OPENCODE_KV_BACKEND=sqlite
  逐个跑 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（lion 合并门槛）与真实语料 FTS 同序，未验；
- sqlite3 CLI 子进程：同 phase27 门槛（放弃显式 sqlite
  后端+存量/v1 导入，或原生只读读者+写路径替代）；
- 冷启动剩余项：批帧 replay 随帧数累积、旧 D/R 帧 replay
  物化、领域层调用点尚未改走键控 API、overlay 非空时
  lookup 仍全量建哈希缓存（probe 只服务干净快照）、
  装载 save 剩余 MD5+fsync 成本。

## 第二十九阶段（2026-12-23，冷查反超 sqlite：覆盖索引 + 批量预取 + 轻校验）

### 覆盖索引段 'Z' 与元数据查询

- 新快照的声明索引段由 phase28 'Y' 改写为 'Z' 覆盖段：
  条目除 key、行偏移/长度、行校验和、seq 外，再带每个
  非键列的元数据（Int 全值 zigzag varint、Text 字节长
  uvarint、Null 一字节），段头多一个元数据列数。'Y'/'X'
  段照常可读，旧代码读 'Z' 诚实报 bad index record type。
- 新 API 与全行查明确分开：`lookup_meta_by` /
  `lookup_many_meta_by` 返回 `row_meta`（行偏移、序列化
  行长、逐列 `Meta_int` 全值 / `Meta_text_len` 长度 /
  `Meta_null`），干净 'Z' 快照上只读校验过的索引块、
  不碰行字节、不物化；'Y'/'X' 段、overlay 非空、活表
  时由取回的行派生（答案相同、行被触），无索引时扫描
  物化（同 lookup_by）。元数据不造文本内容：Text 只给
  长度，要内容走全行查。
- 语义边界明记：元数据查不触行字节，因此行数据损坏
  不由元数据查报告，首次全行取该行时以校验和错误
  暴露（与未触索引块首次触暴露同口径）；索引块/目录
  损坏在元数据查时即报错（块校验全覆盖，见下）。

### 批量查按偏移排序预取

- `lookup_many_by`：先 probe 全部 key 收集条目，再把
  命中的快照行按文件偏移排序顺序读（重复偏移只读
  一次），逐行验校验和与 key 格，结果按 key 原序、
  每 key 内插入序返回；批中任一损坏整批报错（同单查
  语义）。无索引时物化扫描一次。`lookup_many_meta_by`
  为其元数据孪生（只 probe）。
- 实测口径：页缓存热时排序预取与逐个单查同量级
  （见下读数），收益在冷 IO 的顺序化；不声称热缓存
  加速。

### 块/行校验优化（损坏语义不降级）

- 'Z' 段块校验与行校验改 FNV-1a 64（字宽循环，实测
  约 3.7GB/s，MD5 约 350MB/s）：目录存 8B 块校验值
  （原 16B MD5），条目存 8B 行校验值（原 4B MD5 前缀，
  校验位翻倍）。触及的块在搜索前整块验、触及的行在
  解析前整行验，与 phase28 完全同口径，只是更便宜；
  未触块损坏仍在首次触时暴露。FNV 是损坏校验不是
  MAC（与原 MD5 前缀同类，不抗蓄意伪造），目录本身
  仍带 MD5。'Y'/'X' 段保持原 MD5 校验路径。
- 成本构成（phase28 key 查 0.039s）：块 MD5 触及约
  4MB、行 MD5 1000×3KB，合计约 20ms 量级，是主项；
  FNV 后同量字节校验约 2ms。

### defgraph large 复测（详见 REPORT.md phase29 节）

- 同口径两组（key 查 1000，hash→section，第二遍新
  进程）：元数据组 duck 0.0090s vs sqlite
  length(data) 0.0178s，duck 约 2 倍快、进 0.01s；
  全行组 duck 批量 0.0228s / 单查 0.0213s vs sqlite
  取 data 全行 0.0190s，duck 仍慢约一成（如实报，
  未反超）。校验和两组两侧均 3,060,878 一致，
  lazy_after_key=true。进程内热查：元数据 0.0033s、
  全行批量 0.0134s 量级。
- 全行剩余瓶颈：2000 次随机取行 syscall + 行解析/
  拷贝 + probe，与 sqlite 的 Python 驱动开销同量级；
  排序预取在热缓存下无收益。装载 save 2.761 ->
  2.227s（行校验换 FNV），文件 117,651,641 ->
  119,834,346 B（覆盖元数据 +1.9%，仍比 sqlite
  138,194,944 B 小 13%）。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase29 42/42 ok：冷元数据查不物化
  （int 全值/text 长度/NULL/varint 边界/int64 极值）、
  跨块重复 key 元数据插入序、批量全行/元数据（原序/
  重复 key/缺失/空批）、overlay 与冷插入删除后元数据
  读己写、journal replay、无索引扫描回退、空索引、
  索引块/目录/段行三处损坏注入（块坏元数据与全行
  均报错、行坏全行报错而元数据仍答）、phase28 'Y'
  fixture 兼容（元数据回退派生、键控更新、重写转
  'Z'）。phase28 测试的格式断言同步改 'Z'（45/45）。
- duck 测试合计 1274 ok/0 fail（基线 1232 + 本阶段
  42）：独立 15 个 536 + phase19 40 + phase20 41 +
  phase21 31 + phase22 56 + phase23 239 + phase24 126 +
  phase25 48 + phase26 32 + phase27 38 + phase28 45 +
  phase29 42。
- 显式 sqlite 子集 10/10（OPENCODE_KV_BACKEND=sqlite
  逐个跑 rc=0）；隔离 HOME 默认运行 --help/session
  list rc=0，不建 sqlite 文件。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读（lion 合并门槛）与真实语料 FTS 同序，未验；
- sqlite3 CLI 子进程：同 phase27 门槛；
- 冷查剩余项：全行冷查仍慢 sqlite 约一成（取行
  syscall/解析主导，mmap 未做）、overlay 非空时 lookup
  仍全量建哈希缓存、批帧 replay 随帧数累积、领域层
  调用点尚未改走键控/元数据 API。

## 第三十阶段（2026-12-23，同库互读评估：原生 sqlite 只读读者 + SQL dump 导出）

### 方案与落地子集

- 新增 `lib/sqlite_file.ml` 原生解析 sqlite 文件格式
  （不经 sqlite3 CLI 子进程、无新依赖）：`read_schema`/
  `read_tables` 读 schema，`scan_table` 全表扫描，
  `import_to_duck` 导入 duck 并返回 imported/skipped
  报告，`dump_sql` 把 duck 导出为 sqlite 可载入的
  SQL dump。`Duck_db.table_names` 供 dump 枚举表。
  本阶段只落读者/导入/导出 API 与差分证据，未切换
  duck_backend 现有存量导入路径（仍走 sqlite CLI
  只读导入），接线另议。
- 能读：普通 rowid 表（内/叶表 btree 多层）、record
  全部 serial type（NULL/整数各宽/FLOAT/TEXT/BLOB）、
  overflow 页链、freelist 页忽略（已删行不读）、WAL
  sidecar 重放（salt+累积校验和+commit 帧规则，撕裂
  尾停在最后 commit，头字段取 WAL 覆盖的 page1）、
  UTF-8 编码、INTEGER PRIMARY KEY rowid 别名、
  ALTER ADD COLUMN 字面量 DEFAULT 回填、STORED
  生成列（值在 record 内）、FTS5 影子表（普通表）。
- 不能读（明记、报错或进 skipped 报告，绝不静默
  误读）：UTF-16le/be 编码（整文件拒绝）、WITHOUT
  ROWID 表、虚拟表本体（含 FTS5 本体）、VIRTUAL
  生成列值（扫为 NULL 并在 table_info 标记）、表达式
  DEFAULT（回填 NULL）、索引 btree（schema 里列出
  但不扫描，读路径是全表扫描）、加密/SQLCipher、
  rollback journal 热恢复（-journal 存在即拒绝，
  主文件可能在事务中途）、sqlite 内部表
  （sqlite_sequence 等跳过并报告）。
- 导入转换界：NULL/INTEGER/TEXT/BLOB 直映射（BLOB
  字节成 duck Text 字节）；FLOAT 无 duck 格，含
  float 的表整表跳过并在报告点名；duck 界
  （40 表/40 列/262144 行/1MiB 格）超界诚实报错。
- 导出界：dump 为无类型列 CREATE TABLE + INSERT，
  合法 UTF-8 文本 CAST(x'hex' AS TEXT)、非法 UTF-8
  字节用 blob 字面量保字节（typeof 变 blob）；duck
  声明索引不导出。这是文件级互读（sqlite 文件 ->
  duck、duck -> SQL dump -> sqlite），不是同文件
  双向读写，不声称满足 lion 同库互读合并门槛；
  差分证据齐的范围只到上述子集。

### 差分验证

- fixture 由 Python sqlite3（系统 3.45.1）合成生成
  并内嵌 phase30 测试（basic/overflow/freelist/gen/
  unsupported/utf16/WAL 对）：嵌入前逐格差分
  （MD5+长度）与 Python 真值一致（basic 60+60+5 行、
  overflow、freelist 50 行、WAL 30 行仅在 sidecar）；
  生成列一处口径差明记（Python table_info 不列生成
  列，读者列全列且 VIRTUAL 为 NULL）。
- defgraph large sqlite 全量导入差分：defs 32000、
  sections 32000、edges 130000 行导入，sections data
  长度和 98,137,243 与 Python 一致，耗时 1.25s。
- dump 回环差分：basic/overflow 导入 duck 再 dump，
  Python sqlite3 executescript 载入后逐表逐行字节
  一致（含 blob/非法 UTF-8 字节）。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase30 24/24 ok：schema/别名/
  默认回填/极值、overflow 重组、freelist、生成列、
  WITHOUT ROWID/虚拟表报错、导入 skipped 报告、
  UTF-16 拒绝、WAL 重放、导入 duck 存取回环、
  dump 形状、坏 magic/截断/journal 拒绝。
- duck 测试合计 1298 ok/0 fail（phase29 后基线
  1274 + 本阶段 24）：独立 15 个 536 + phase19-30
  762。显式 sqlite 子集 10/10；隔离 HOME 默认运行
  session list rc=0 不建 sqlite 文件。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛未满足：原生读者只覆盖上述
  子集且未接线存量导入；duck -> sqlite 只有 SQL
  dump，无原生 sqlite 文件写者；WITHOUT ROWID/
  虚拟表/UTF-16/FLOAT 导入仍缺。真实 opencode.db
  全表导入差分未验（只验合成 fixture 与 defgraph
  large），FTS 同序未验。
- sqlite3 CLI 子进程：显式 sqlite 后端、v1 导入、
  存量导入现路径仍依赖；读者接线后可去存量导入
  一处。
- 冷查剩余项同 phase29（全行冷查慢 sqlite 约一成、
  overlay 全量哈希缓存、批帧 replay 累积）。

## 第三十一阶段（2026-12-23，全行冷查反超 sqlite：读缓冲复用 + 批量分组 probe + span 合并取行）

### 成本定位

- phase29 全行批量 0.0228s vs sqlite 0.0190s 的拆解
  （插桩副本，large 档）：probe 约 12.8ms/3200 次
  （其中块读+校验 7.9ms）、取行 read 12.0ms、行校验
  +解析 4.3ms。微测显示主项不是 kernel 拷贝本身，
  而是每块/每行新分配字符串的页故障与 GC 压力：
  63 个 51KB 索引块读+校验，新分配 3.8ms、复用同一
  缓冲 1.5ms；1000 行随机读+校验新分配 6.3ms、复用
  4.6ms。
- mmap 方案实测放弃：'Z' 块在映射上 FNV 校验+二分
  probe 全行批量 0.039–0.045s（块校验约 200us/22KB
  块），在本机文件系统与内存压力下远慢于读缓冲
  路径，未采用；不引入映射的截断 SIGBUS 风险。

### 落地机制（无格式变化）

- 每 db 一个复用读缓冲（几何增长、上限 8MiB，超限
  新分配）：索引块首次触读入缓冲、整块校验后原地
  二分搜索，单查路径第二次触才晋升进块缓存（自有
  字符串）；批量路径流式过缓冲不晋升（保留 1000 key
  触及的全部块比下批重读进缓冲更贵）。单行取行同样
  读入缓冲原地解析。缓冲内容是瞬态的：调用方在下次
  读之前消费完，保留物（缓存块、解析出的文本格）
  都自有字符串。
- 批量 probe 分组：`lookup_many_by` /
  `lookup_many_meta_by` 在干净排序段上先按候选索引块
  分组，每块只读+校验一次、组内 key 逐个块内二分；
  候选范围跨多块（重复 key 跨块界）与无候选 key 走
  原逐 key 路径；overlay 非空/段陈旧/哈希缓存已建/
  非排序段时整批回退原路径，语义不变。触及块损坏
  整批报错，未触块损坏不影响本批（单测覆盖）。
- 批量取行 span 合并：偏移排序后间隙 <=8KiB、span
  <=1MiB 的相邻行一次顺序读入缓冲原地解析（defs
  小行段整段合并、sections 散布行间隙大时仍逐行），
  每行仍整行校验+key 格核对后才用。
- probe/解析快路径：全行 probe 跳过覆盖元数据解码
  （只做形状/界检查，块校验已覆盖字节）、key 比较
  内联解码不分配 cursor、行解析内联格解码（Int 用
  get_int64_be）、校验和按子串整数比较不分配校验
  字符串。'Z'/'Y'/'X' 段读法不变，新快照文件大小与
  phase29 逐字相同（large 119,834,346 B）。
- 附带修复：快照重写（rename 换文件）后失效缓存的
  只读 fd，此前它指向旧 inode、新偏移会读旧文件。

### defgraph large 复测（详见 REPORT.md phase31 节）

- 同口径（key 查 1000，hash->section，新进程；全行
  批量八轮中位、其余第二遍）：元数据 duck 0.0065s
  vs sqlite 0.0179s；全行批量 duck 中位约 0.0153s
  vs sqlite 约 0.0189s，全行冷查反超约两成；全行
  单查 duck 0.0209s vs sqlite 0.0191s 仍慢约一成
  （如实报，单查每块晋升拷贝+逐 key probe 主导）。
  校验和两组两侧均 3,060,878、批量 297,151 一致，
  lazy_after_key=true。批量 100 全行 duck 0.0026s vs
  sqlite 0.0019s 仍慢（批量流式重读块、不留缓存的
  取舍），元数据批量 100 duck 0.0017s vs sqlite
  0.0018s。
- 本机内存压力下读数方差大：全行批量八轮
  0.0143–0.0235s（两轮慢轮 hash_sample 同步变慢，
  为页缓存条件），sqlite 八轮 0.0187–0.0199s；
  中位口径反超，慢轮单轮不反超，明记。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase31 26/26 ok：多块冷批量全行/
  元数据（原序/重复/缺失/逐字内容/不物化）、相邻行
  span 合并与 200KB 大行混合、重复 key 跨块界批量
  回退、单查/批量交错共用读缓冲、overlay 冷更新/
  冷插入后批量读己写、journal replay、索引块损坏
  （批量/单查/批量元数据报错、未触块仍答）、行损坏
  （全行报错、元数据仍答）。
- duck 测试合计 1324 ok/0 fail（基线 1298 + 本阶段
  26）：独立 15 个 536 + phase19-31 788，逐个亲跑
  计数。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite 逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 冷查剩余项：全行单查仍慢 sqlite 约一成、批量 100
  全行慢于 sqlite（流式不缓存取舍）、overlay 非空
  时 lookup 仍全量建哈希缓存、批帧 replay 随帧数
  累积、领域层调用点尚未改走键控/元数据/批量 API。

## 第三十二阶段（2026-12-23，全行单查反超 sqlite：块 arena + 融合 probe/取行 + 'W' 四路校验）

### 成本定位

- phase31 全行单查 0.0209s vs sqlite 0.0191s。单查每
  块第二次触晋升要整块重读+重校验+拷贝（defs hash
  块约 53KB、sections 块约 20KB，1000 查触及两索引
  各约 63 块），且逐 key probe 走通用
  index-entries 分层（元组/列表/cursor 分配、目录
  两次二分）。整块+整行 FNV 校验合计约 7.7MB/1000
  查，单链 FNV 约 3.6GB/s 是校验下限。
- 消融（/tmp 副本）：去块校验或去行校验各降约
  1ms 量级且读数变稳；暖态整链约 0.011s/1000，
  冷差主要是块首触读+校验与随机行页缓存未命中。

### 落地机制

- 块 arena：每个排序索引描述符带 bump 分配 arena
  （chunk 上限 4MiB、每索引保留上限 16MiB、块数
  上限 256，超限缓存与 chunk 一起整体重置）。首触
  直接把块读进 arena 切片、整块校验后以 view 缓存，
  单查与批量同路：消掉晋升的二次读/校验/拷贝，
  批量后的批量 100 也命中缓存（phase31 流式不
  缓存的取舍撤销）。损坏块校验不过不进缓存；
  view 只在取它的 probe 内使用，重置不悬空。
- 融合单查快路径：干净排序段且候选单块时，
  `lookup_by` 一次目录二分（候选范围只向前走跨块
  重复段）、块内 probe、单 fd 取行原地解析，不经
  通用分层；跨块重复/overlay/陈旧段/'X' 段/哈希
  缓存已建时回退原路，语义不变。key 小于全部块
  范围直接答空、不触块，与原 probe 一致。
- 插值 probe：目录首/末 key 的估计值（Int 按值、
  Text 按前六字节大端分数，目录解析时预计算）给
  块内首探位置，之后二分收尾；最坏仍对数级，
  结果与纯二分逐字一致（偏斜 Int/共同前缀 Text
  全 key 单测）。probe 内联解码去 cursor/元组，
  Text 比较去多态 compare 与闭包。
- 'W' 覆盖段：新快照写 'W'（'Z' 布局），块与行
  校验和改四路 FNV-1a 64（四条独立乘法链按字
  交错、注入式合并，每字节仍进 64 位校验，单字
  改变必改变结果，意外损坏检出概率仍 1-2^-64），
  校验吞吐约 2 倍（微测 53KB 块 14.8->7.2us、
  3KB 行 0.89->0.43us）。'Z'/'Y'/'X' 段读法不变，
  phase31 'Z' fixture 单测覆盖读+重写转 'W'；
  旧代码读 'W' 报 bad index record type（同 'Z'
  当年口径）。文件大小不变（large 119,834,346 B）。

### defgraph large 复测（详见 REPORT.md phase32 节）

- 口径：duck 文件由 phase31 large.duck 物化重写
  转 'W'（同数据同尺寸），sqlite 文件不变；每轮
  新进程、duck/sqlite 交错，单查 9 轮、批量/元
  数据各 5 轮取中位，首轮预热不计。
- 全行单查 1000：duck 中位 0.0178s vs sqlite
  0.0190s，反超约 6%（phase31 0.0209 vs 0.0191
  慢约一成）；duck 九轮 0.0172–0.0208s，慢轮
  仍有单轮不反超（0.0208/0.0193 两轮），明记。
- 批量 100：duck 单查形 0.0013s、批量形 0.0012s，
  sqlite 0.0018s，两形均反超（phase31 批量形
  0.0026s 慢于 sqlite）。全行批量 1000 duck 中位
  0.0163s vs sqlite 0.0189s；元数据 1000 duck
  0.0080s vs sqlite 0.0186s。校验和 3,060,878 /
  297,151 两侧一致，lazy_after_key=true。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase32 30/30 ok：'W' 写入、冷
  单查逐字（Int/Text、缺失下/上/间、单块重复、
  跨块重复回退）、插值偏斜键全 key、arena 超
  上限重置后单查/批量、单查/批量交错、overlay
  冷更新/冷插入、journal replay、'W' 块/行/目录
  损坏（触及报错、未触块仍答、元数据口径）、
  phase31 'Z' fixture 读（单查/元数据/批量）+
  重写转 'W'。phase28/29 的新写段断言同步
  'Z'->'W'（断言数不变）。
- duck 测试合计 1354 ok/0 fail（基线 1324 + 本
  阶段 30）：独立 15 个 536 + phase19-32 818，
  逐个亲跑计数。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite 逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 冷查剩余项：overlay 非空时 lookup 仍全量建哈希
  缓存、批帧 replay 随帧数累积、领域层调用点
  尚未改走键控/元数据/批量 API；单查余量约 6%，
  慢轮单轮仍可不反超（页缓存条件）。

## 第三十三阶段（2026-12-23，单查慢轮也反超：bulk arena 预取 + 'V' 瘦 entry）

### 方差定位

- phase32 全行单查中位 0.0178s vs sqlite 0.0190s 反超
  约 6%，九轮两轮慢轮单轮不反超。本轮先定位方差
  主项：bench33 在计时窗外采 GC 计数与
  /proc/self/stat 页故障，phase32 代码交错复现中
  每轮读数逐字相同（minor GC 2 次、major 0 次、
  minor_words 336256、major_words 955933、minflt
  1981、majflt 0），与快慢轮无关——方差不是 GC
  也不是故障次数。慢轮的 hash_sample 与 batch100
  同步变慢，进程 user+sys 远小于 real、iowait 陡增：
  主项是本机内存压力下文件页缓存驻留/IO 等待与
  调度停顿，两侧都会中招（同会话 sqlite 亦有
  0.0306s 慢轮）。暖态整链约 0.0118s/1000
  （hop1 hash->defs 约 5.1ms、hop2 sections 全行
  约 6.7ms），冷差约 5.5ms 在两索引块首触
  （散读+整块校验+arena 页故障）。八路 FNV 微测
  仅比四路快约 4%（53KB 块 6.9->6.65us），不换
  校验定义。

### 落地机制

- bulk arena 预取：某索引已被探及 12 个不同块、
  且未触块数不少于已触（散扫形态而非几次查）、
  全索引块字节不超 arena 上限 16MiB 时，一次
  顺序读把全部块读进单个 arena chunk（优先复用
  已有 head chunk，其页已部分驻留且不新增大
  分配），以未校验 view 入缓存；每块仍在首触时
  整块校验后才搜索，损坏未触块不报错、不被搜，
  与逐块读语义逐字一致（单测：bulk 后损坏块
  触及报错 single/meta/batch、早期 key 仍答）。
  bulk 读失败（开库后文件被截断等）回退逐块路，
  只暴露被触块自身的错误（单测覆盖）；每描述符
  只尝试一次。少查工作负载不触发、读法不变。
  触发阈值 6/8/12/16 实测差异在噪声内，取 12
  减少中等工作负载的浪费读。
- 'V' 瘦覆盖段：新快照在行 offset 容于 u32 且
  每块容于 u16 entry offset 时写 'V'，否则写
  'W' 原样。'V' 块 entry-offset 表 u16/entry，
  entry = key、u32 行 offset、uvarint 行长、
  8B lane 校验、元数据——删 insertion seq
  （等 key 的 entry 位置序即插入序，跨块重复
  单测逐行核序），每 entry 少约 12B 要读入、
  故障与校验。校验函数与全部校验规则不变，
  损坏语义不降级；'W'/'Z'/'Y'/'X' 读法不变，
  phase32 'W' fixture 单测覆盖读+重写转 'V'；
  旧代码读 'V' 报 bad index record type。
  large 文件 119,834,346 -> 116,992,346 B。
- entry 校验和以 int64 值携带（不再 String.sub
  8B 拷贝），每命中 entry 少一次分配。计时窗
  major_words 955933 -> 860047、minflt
  1981 -> 1717（minor_words 336256 -> 356271，
  bulk view 入缓存的代价，明记）。

### defgraph large 复测（详见 REPORT.md phase33 节）

- 口径同 phase32：duck 文件由 phase32 large.duck
  物化重写转 'V'，sqlite 文件不变；每轮新进程
  交错、首轮预热不计；单查 15 轮、批量/元数据
  各 5 轮。本轮机器整体偏慢（sqlite 单查中位
  0.0197s，phase32 会话 0.0190s），以同轮配对与
  中位比为准。
- 全行单查 1000：duck 中位 0.0168s、最差轮
  0.0203s；sqlite 中位 0.0197s、最差轮 0.0288s。
  中位反超约 15%（phase32 约 6%），15 轮配对
  duck 逐轮全胜，最差轮亦反超对方最差轮。
  诚实边界：中间一组 11 轮里 duck 最差轮
  0.0209s 曾高于该组 sqlite 最差轮 0.0198s
  （中位 0.0164 vs 0.0191）——外部停顿只砸中
  duck 一轮时单轮仍可翻，方差下限不在代码内；
  余量由约 6% 扩到约 15% 后翻轮概率显著降低，
  但不声称最差轮保证。
- 全行批量 1000 duck 中位 0.0154s vs sqlite
  0.0185s；元数据 1000 duck 0.0073s vs sqlite
  0.0182s；批量 100 duck 单查形约 0.0014s、
  批量形约 0.0013s，sqlite 0.0018s。校验和
  3,060,878 / 297,151 两侧一致，
  lazy_after_key=true。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase33 30/30 ok：'V' 写入、
  超宽 key 块回退 'W'、40 块冷单查链（bulk
  触发）/批量/元数据逐字、跨块重复无 seq 保序、
  overlay 冷更新/冷插入经 'V' 全解析路、journal
  replay、bulk 后损坏块（早期 key 仍答、触及
  single/meta/batch 报错）、行/目录损坏、开库后
  截断未触尾 bulk 回退、phase32 'W' fixture 读
  （单查/元数据/批量）+ 重写转 'V'。phase28/29/32
  的新写段断言同步 'W'->'V'（断言数不变）。
- duck 测试合计 1384 ok/0 fail（基线 1354 + 本
  阶段 30）：独立 15 个 536 + phase19-33 848，
  逐个亲跑计数。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite 逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 冷查剩余项：overlay 非空时 lookup 仍全量建哈希
  缓存、批帧 replay 随帧数累积、领域层调用点
  尚未改走键控/元数据/批量 API；单查中位余量
  约 15%，外部停顿单轮翻轮为方差下限（见上）。

## 第三十四阶段（2026-12-23，装载/save 反超：DUCKDB4 帧尾 lane64 + 一遍段构建）

### 定位

defgraph large 装载 save 拆分（phase33 代码，本机
profile）：段构建约 0.48s、索引构建约 0.37s、
写帧约 0.38s；写帧几乎全是帧尾 MD5（117MB 文件，
OCaml Digest 约 340MB/s）。workspace 文件系统
fsync 写约 220-260MB/s（/tmp tmpfs 约 2.5GB/s），
save 绝对值随页缓存/fsync 方差大，装载对比以
同轮交错配对为准。

### 机制

- DUCKDB4：与 DUCKDB3 同布局，每帧尾由 16B MD5
  改 8B 四路 FNV-1a 64（与索引块/行校验同一
  损坏检测类；触及帧整验、torn journal 尾丢弃、
  完整帧校验坏明确报错，语义不降级）。DUCKDB3
  照读（MD5 帧尾整验）；首 save 重写 DUCKDB4 并
  留 .bak-fmt3 原字节回滚副本（同 DUCKDB1/2
  升级规矩）；旧构建读 DUCKDB4 按 magic 明确
  unsupported。journal append 只对 v4 基线，
  v3 基线首 save 走快照重写。
- 段构建一遍 exact-size Bytes：行长先测、按原
  上限分组、段 payload 精确分配、cell 原地写
  （text 只 blit 一次）、行校验和在成品字节上
  原地算；无逐行 Buffer、无 payload 再拷贝。
  262144 行界下 List.map 非尾递归栈溢出已避
  （rev_map+rev，session_message 单测覆盖）。
- 索引构建平行数组 + 下标排列排序（无逐 entry
  tuple、行转 cell 数组跨索引共享）；整数写
  Buffer.add_int32_be/add_int64_be/add_uint16_be。

### defgraph large 复测（详见 REPORT.md phase34 节）

- 装载交错 5 轮新进程：duck insert+save 总
  2.67/3.26/3.87/3.95/4.07s（中位 3.87），
  sqlite insert+索引+commit 总
  3.02/4.44/4.71/4.31/4.40s（中位 4.40）；
  配对 duck 胜 4/5，中位反超约 12%。文件
  116,990,770 B vs sqlite 138,194,944 B
  （小约 15%）。
- save 拆分（/tmp profile，避 workspace fsync
  方差）：phase33 约 1.23s（段 0.48/索引
  0.37/写帧 0.38）-> phase34 约 0.65-0.78s
  （段 0.29/索引 0.27-0.31/写帧 0.07-0.17）。
- 查询交错 5 轮中位：全行单查 1000 duck
  0.0163s vs sqlite 0.0192s；元数据 0.0073
  vs 0.0191s；批量 100 duck 0.0014/0.0004s
  vs sqlite 0.0019/0.0018s。校验和
  3,060,878 / 297,151 两侧一致，
  lazy_after_key=true。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase34 25/25 ok：DUCKDB4
  magic、多段表（重复/NULL/Int/Text 键、大
  text、空表、无索引表）单查/批量/元数据/
  物化、v4 journal append+重载、torn 尾丢弃、
  完整帧 lane 校验坏报错、段损坏报错不造行、
  phase33 DUCKDB3 fixture（快照+journal）读+
  首 save 升级 DUCKDB4+.bak-fmt3 原字节+升级
  后 append+回滚副本照读 v3、未知 DUCKDB
  magic 明确 unsupported。test_duck_db/
  phase25 的新写 magic 断言同步 DUCKDB4
  （断言数不变）。
- duck 测试合计 1409 ok/0 fail（基线 1384 +
  本阶段 25）：独立 15 个 536 + phase19-34
  873，逐个亲跑计数。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite 逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- 冷查/装载剩余项：overlay 非空时 lookup 仍
  全量建哈希缓存、批帧 replay 随帧数累积、
  领域层调用点尚未改走键控/元数据/批量 API；
  save 剩余成本为段/索引构建 CPU 与 workspace
  fsync 写带宽（文件已比 sqlite 小约 15%）。

## 第三十五阶段（2026-12-23，增量编译用途补齐）

### 机制

1. overlay 非空 lookup 不全量建哈希：单查/元数据/批量
   在排序段探针后合并 overlay——被替换行保快照位置、
   tombstone 与改键走行丢弃、改键入行按快照 offset
   并入（重复键保序）、冷插入行排快照行后，与旧哈希
   缓存构建的次序一致。成本为探针 + overlay 扫描
   （批量先按 key 分组只扫一遍），与表大小无关；
   `index_cache_built` 可查哈希缓存是否已建。已建缓存、
   stale 段、'X' 段、live 表仍走旧路。损坏语义不降：
   触及块/行整验、未触损坏行不挡 overlay 查询、触及
   明确报错不造行（单测覆盖）。
2. journal 自动压实阈值：`save` 在累积 journal（基线
   已追加帧 + 待写帧）达阈值时改走快照重写，默认
   1024 帧 / 8MiB（`default_compact_max_frames/bytes`），
   `set_journal_compaction ~max_frames ~max_bytes` 可配
   （per-db、不持久化，load 后设置），
   `journal_stats` 报累积帧数/字节（待写字节为记账
   估算、盘上字节精确）。旧规则（journal 超快照且
   >64KiB）保留；load 到超阈值 journal 时无变更
   `save` 也压实。压实即既有原子快照重写，数据语义
   不变。
3. 变更检测 API：`sync_rows`（全量期望集，缺席行
   删除）与 `upsert_changed_rows`（候选子集，缺席行
   不动）以 lane64 行哈希（`row_hash`，与 'W'/'V'
   索引 entry 行校验和同值）比对，只写新增/修改/
   删除行，返回 `keyed_change_set`（added/modified/
   deleted key 列表 + unchanged 计数）。冷表全量集
   扫索引块取 entry 校验和、子集只探候选 key，未变
   行不取行字节、不物化、不建哈希缓存；旧段校验和
   非 lane64（'Z'/'Y'/'X'）时回退取行算哈希（正确、
   非零取行）。key 列须有声明索引且两侧唯一，重复
   在写前报错。诚实界：哈希相等视为行相等（lane64
   是损坏校验非 MAC，防意外分歧 2^-64、不防构造
   碰撞）；删除/更新/插入三步各自 journal 原子、
   合起来非单事务，中途失败（如 FK 拒绝）已应用
   步骤保留并返回 Error；新增行逐行一帧。
4. section 大格扩界：文本格界 1MiB -> 16MiB
   （`max_cell_bytes` 单一常量，所有编解码/元数据/
   key 界检查同读），大 section 一格装下；超界仍
   明确报错不截断。批量 span 合并取行修为首行必取
   （单行可超 1MiB span 上限，超读缓冲上限走新分配
   不钉大缓冲）。既有领域过界测试同步改以新界
   +1 触发（断言数不变）。诚实界：16MiB 仍是硬界；
   超大 key 格会使索引目录首/末 key 拷贝同量级，
   key 格不应放大文本。

### defgraph large 增量往返（详见 REPORT.md phase35 节）

冷打开（新进程）+ 改 100 定义（defs 全量 sync +
sections 子集 upsert）+ 反向闭包（31431/32000）+
写回，交错 7 轮中位：duck 总 0.849s vs sqlite
1.224s（配对 7/7），分段 open 0.004/0.028、apply
0.465/0.633、closure 0.333/0.451、save 0.045/0.105s。
duck 写回为 2 个 journal 帧共 333,489B 记账字节，
文件 117,317,405B vs sqlite 138,493,952B；闭包
31431、和 502,770,920 两侧一致，重开校验 100 行
全过。候选集准备（编译产物模拟）两侧均不计时；
OS 页缓存经每轮拷贝为暖态，「冷」指新进程无内存
缓存，两侧同口径。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase35 51/51 ok：overlay 合并
  单查/批量/元数据/改键/删除/冷插入/重复键保序/
  journal replay/未触损坏行仍答且触及报错、无哈希
  缓存、表仍懒；journal 帧/字节阈值压实、load
  计数、无变更 save 压实、非法阈值拒绝；sync
  变更集精确、只写 4 帧、重 sync 零写、upsert
  子集不删、重复候选/既有重复/无索引报错；
  3MiB 与 16MiB section 往返逐字、批量大行、
  元数据长度、超界拒绝保旧行、大格 journal 更新
  往返、损坏大格触及报错且邻行仍答。
- duck 测试合计 1460 ok/0 fail（基线 1409 + 本
  阶段 51）：独立 15 个 536 + phase19-35 924，
  逐个亲跑计数。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite 逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 增量剩余项：领域层调用点尚未改走 sync/键控/
  元数据/批量 API；sync 新增行逐行一帧（大批新增
  帧数随行数，压实阈值兜底）；overlay 单查扫描
  成本随 overlay 条数（批量已分组）；多进程并发写、
  杀进程崩溃实测、WAL sqlite 对照仍未验。

## 第三十六阶段（2026-12-23，增量编译剩余验证补齐）

### 机制与语义定版

1. 多进程并发（Duck_backend 旁车锁实测）：锁按操作
   持（非进程常驻），lockf 阻塞等待、锁内按
   (inode,size,mtime) 变化 reload。常驻 daemon 与冷
   CLI 同库按操作串行，读到已提交新数据（非旧快照、
   非撕裂）；持锁进程被 kill -9 由 OS 释锁、下一
   操作在最后已提交态继续。两处修：初始 load 入锁
   （此前撕裂尾 load + 提交后 stat 可钉 known_stat
   却持旧行、serve stale 直至下次变更）；锁取不到
   （open/lockf 错误）时操作明拒（本调用内 broken：
   读 miss、写丢弃、stderr 记因），不再无锁运行，
   暂态失败不砖进程。界：lockf 无超时（持锁活进程
   卡死则无限等）；绕过 Duck_backend 直接并发
   Duck_db.save 不支持（同基线 append 互覆、快照
   共用 `<file>.tmp`），领域层一律走 backend。
2. 崩溃原子性：一次 save 多 journal op 合成单个
   'A' 批帧追加（u32 op 数 + 逐 op 长度/载荷），
   撕裂追加整批丢弃。此前逐 op 成帧，kill 落帧间
   半应用（如 kv replace 的 delete 已落、insert 丢）。
   单 op save 仍裸帧（旧文件/旧构建兼容至首个多 op
   save；旧构建遇 'A' 帧明确报错不误读）。
   journal_stats/压实阈值仍按 op 计数（批帧 replay
   计子 op 数）。界：批 payload 超 256MiB record 界
   回退逐 op 成帧（默认 8MiB 压实阈值下不可达，
   仅阈值被抬过界时）；断电耐久靠 fsync 推定、未实测。

### 实测（test_duck_phase36 47 项 + defgraph REPORT phase36 节）

- 多进程：双写进程同计数器各 RMW 50 次终值恰 100；
  常驻写 seq 1..60 冷读单调至 60；外部持锁 contender
  阻塞、释放后 reload 新提交值不 stale 覆盖；冷进程
  初始 load 等锁并读到锁后提交值；持锁 kill -9 后
  写通行（<2s）；lock 路径为目录时写拒/读 miss、
  恢复后旧值完好可续写。
- 崩溃：批帧截断 1 字节/中点/末字节整批丢弃旧态
  完好，完整帧校验坏报错，撕裂后 save 截断恢复；
  kill -9 二十轮（逐批 10 行 x 10KB 一 save、ack 记
  已确认批、kill 时点 9–123ms、acked 3–45）20/20
  重开成功、已确认批全在、在场批完整前缀、无半批、
  恢复续写成功。
- WAL 对照（large 增量往返，交错 7 轮中位）：
  duck 总 0.8849s vs sqlite WAL+NORMAL 1.1672s
  （配对 7/7，快约 24%）；WAL 较 phase35 默认
  journal 总约快 5%，未扭转。耐久不对等明记
  （NORMAL 断电可丢尾笔，duck 每 save fsync）。
- 分层 DAG 局部失效（64x500=32000，改 (48,250)
  闭包 136=0.43%，id 和两侧一致）：冷打开+闭包
  duck 0.0022s vs sqlite 0.0020s 约打平（duck 打开
  快 10 倍、冷闭包慢约 2 倍），热闭包 duck
  0.000184s vs sqlite 0.000423s 快约 2.3 倍。
  文件 duck 7,528,586B vs sqlite 3,354,624B
  （无 sections、索引段占大头）。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase36 47/47 ok（批帧截断/校验/
  恢复、多进程六场景、kill -9 二十轮）。
- duck 测试合计 1507 ok/0 fail（基线 1460 + 本
  阶段 47）：独立 15 个 536 + phase19-36 971，
  逐个亲跑计数。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite 逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 增量剩余项：领域层调用点尚未改走 sync/键控/
  元数据/批量 API；sync 新增行逐行一 op（批帧后
  一 save 一帧，op 数仍随行数）；overlay 单查扫描
  成本随 overlay 条数；百节点级冷闭包慢于 sqlite
  约 2 倍（绝对 2ms 级）；断电耐久、真实定义图
  形态未验。

## 第三十七阶段（2026-12-23，冷小闭包 + 索引瘦身 + 锁超时）

### 机制与语义定版

1. 冷闭包快路径：定位实测先行——phase36 代码关掉
   bulk 预取后分层 DAG 冷闭包 0.0022 -> 0.0008s，
   冷成本主项不是逐层探针，而是百节点小走查触
   15/124 块即触发整段 bulk 顺序读。机制两件：
   (a) adaptive bulk fill 加四分之一门槛（已触块
   须 >=12 且 >= 索引块数 1/4 且未触不少于已触），
   散查大走查仍触发（large 63 块索引 16 块触发），
   小闭包不再误读整段；(b) 显式
   `Duck_db.prefetch_index db table column`：一次
   顺序读把持久化排序索引填入 arena，返回缓存
   块数，view 未验、首触整块验（损坏未触块不
   报错、触及明确报错，同 bulk 语义）；无持久化
   段/超 arena 界返回 Ok 0 走逐块路，未声明索引
   报错。定位明记：prefetch 供已知大走查/散查，
   百节点小闭包整段预取为负收益（实测冷总
   1.60ms vs 不预取 0.85ms），不要无条件调用。
   `index_blocks_cached` 为只读内省（不读文件）。
   lookup 语义不变。
2. 索引段瘦身：新快照 DUCKDB5。表段改 'S' 紧凑
   serial-type 行（tag 0 Null、1-8 Int 最小宽 BE、
   9 Text uvarint 长度、16-255 Text 长度入 tag，
   行长 uvarint 前缀）；索引段改 'U' 紧凑覆盖段
   （紧凑 key、行偏移每 16 条 restart uvarint +
   其间 zigzag delta、uvarint 行长、8B lane 行
   校验不变、紧凑元数据，u16 条目偏移表；块超
   65536B 回退 'V'、偏移超 u32 回退 'W'，如
   phase33 大 key 情形）。帧尾仍 lane64。
   DUCKDB3/4 照读（'T'/'X'/'Y'/'Z'/'W'/'V' 全
   兼容），首 save 升级 DUCKDB5 并留
   `.bak-fmt<old>` 回滚副本；旧构建遇 DUCKDB5
   按 magic 明确拒绝不误读。sync/upsert 哈希
   比较按 base 格式选行编码（`row_hash` 公开
   API 保持 legacy 序列化口径不变）；meta_row_len
   为 base 编码下的序列化行长。损坏语义不降级：
   触及块/行整验、未触仍答、元数据不碰行字节。
3. 锁超时可配明拒：`OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS`
   正整数毫秒（逐操作读，可热改）；持锁超时后
   操作明拒（读 miss/写丢弃/stderr 记因含超时
   毫秒数），释放后下一操作正常恢复、不砖进程；
   未设/空/非法/非正保持 phase36 无限等默认。
   初始 load 同期限：超时回退无锁 load 且
   known_stat 不置（读可服务已提交态，锁定操作
   仍逐个明拒至锁释放）。

### 实测（defgraph REPORT phase37 节）

- 分层 DAG（32000 节点、136 闭包）：文件 duck
  4,306,651B vs sqlite 3,354,624B，duck 较
  phase36 7,528,586B 砍 42.8%（三成目标达成，
  仍比 sqlite 大 28%：三条覆盖索引 + 8B/条行
  校验为结构差）。冷闭包 duck full 0.85ms vs
  sqlite 1.00ms 反超（phase36 2.1ms），冷总
  0.95 vs 2.00ms；热 full 0.220ms（phase36
  0.184ms，delta 解码慢约两成）vs sqlite
  0.421ms，meta 热 0.146ms、冷 0.70ms。
- large key 查 1000（交错 11 轮中位）：元数据
  duck 0.0072s vs sqlite 0.0184s，全行单查
  0.0166 vs 0.0190s，全行批量 0.0149 vs
  0.0195s，批量 100 三组均反超；校验和一致。
  large 文件 111,609,407B（phase34 再小 4.6%）
  vs sqlite 138,194,944B，装载 2.77 vs 3.06s。

### 测试与读数

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase37 48/48 ok：紧凑往返
  （Int 边界/Null/239-240-300B 文本/重复键保序/
  批量/元数据/overlay/journal replay/sync 哈希）、
  DUCKDB4 fixture 照读+sync+升级 .bak-fmt4+升级后
  append、DUCKDB6 magic 明拒、行/块损坏触及报错
  未触仍答+prefetch 未验语义、bulk 四分之一门槛
  （小走查不填/散查过四分之一填满/prefetch 幂等）、
  锁超时明拒与释放恢复/非法值保持无限等。
  旧断言随格式更新：phase25/34 与 test_duck_db
  magic DUCKDB4->DUCKDB5，phase28/29/32/33
  'V' 段断言改 'U'。
- duck 测试合计 1555 ok/0 fail（基线 1507 +
  本阶段 48）：独立 15 个 536 + phase19-37
  1019，逐个亲跑计数。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite 逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 增量剩余项：领域层调用点尚未改走 sync/键控/
  元数据/批量/prefetch API；sync 新增行逐行一 op；
  overlay 单查扫描成本随 overlay 条数；热 full
  闭包 delta 解码慢约两成（meta 路径已更快）；
  DAG 文件仍比 sqlite 大 28%；断电耐久、真实
  定义图形态未验。

## 第三十八阶段（2026-12-23，索引段 packed 瘦身 DUCKDB6）

### 机制

- 新快照 DUCKDB6。目录帧每段在 seg_rows 后新增
  u32 chunk_count + 每 chunk 8B lane64：chunk 为段
  payload 每 2048B 一块。仅当表有索引且平均序列化
  行长 <=1024B 时写 chunk 表，否则 count=0；读取时
  count 非 0 必须等于 ceil(seg_len/2048)，否则
  corrupt 明拒。
- 小行表索引写 'P' packed 覆盖段：u8 条目长度表
  （替代 u16 偏移表）；Int key 对块首 key delta
  编码（tag10 + zigzag，比较 O(1) 不走链）；行
  偏移 16 条 restart uvarint + zigzag delta（同
  'U'）；uvarint 行长；无每条目 8B 行校验和，取行
  时验共享 segment chunk 校验和（verified chunk
  arena bump 缓存，上限 512 块整清，快照替换时
  清空）；元数据绝对 compact。条目长 >255B 时整
  索引回退 'U'。
- 大行表（如 sections 3KB 行）保持 'U' 每行校验
  和，避免取行多读/多哈希 chunk 字节。长 key 条目
  超 u8 亦回退 'U'（单测覆盖）。
- batch lookup_many_by 把 packed 行单独收集、按
  offset 排序后逐行 chunk 取行（chunk 缓存流式），
  非 packed 行仍走 span 合并路径，避免绕过 chunk
  校验。sync/upsert 在 packed 索引上 entry_hash
  回退为取行哈希（chunk 缓存使扫描近顺序），正确
  性不变，放弃 phase35 免取行捷径。
- DUCKDB3/4/5 照读；首 save 升级 DUCKDB6 并留
  .bak-fmt<old>（含 fmt5）；append 仅 format6；旧
  构建遇 DUCKDB6 按 magic 明拒；DUCKDB7 明拒
  单测覆盖。
- 损坏语义：触及行 chunk/索引块整验报错，未触仍
  答，元数据不碰行字节。单测覆盖行字节翻转后
  meta 仍答、全行查报错、未触 chunk 仍答；packed
  块翻转探针报错、他索引仍答。

### 实测（defgraph REPORT phase38 节，交错 11 轮中位）

- 分层 DAG 文件 duck 3,152,005B vs sqlite
  3,354,624B，反超约 6%（phase37 4,306,651B，
  当时大 28%）。冷闭包 full 0.9ms vs sqlite
  1.0ms、meta 0.7ms，热闭包约 0.2ms vs sqlite
  0.4ms，与 phase37 基本持平。
- large 文件 109,820,402B vs sqlite
  138,194,944B（小约 20%）。meta key1000
  0.0080s vs sqlite 0.0183s；全行单查 0.0192
  vs 0.0190s、全行批量 0.0197 vs 0.0190s，与
  sqlite 基本打平（phase37 为 0.0164/0.0149s，
  packed 取行/探针成本吃掉原余量，明记）；
  batch100 全行 0.0016 vs 0.0018s。装载单轮
  duck insert 0.793 + save 1.871 = 2.664s。

### 测试与读数

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase38 43/43 ok：packed 段标记、
  restart 边界、hash meta、edges dst 重复保序与
  src meta、batch/meta batch、overlay 更新/删除/
  journal replay、sync 精确变更集、大行保 'U'、
  长 key 回退 'U'、混合 Null/Int/Text key 与
  meta、大行跨 chunk、空表、行/块损坏、DUCKDB5
  fixture 加载/sync/升级/.bak-fmt5/回滚/append、
  DUCKDB7 明拒。旧 magic 断言同步 DUCKDB6
  （test_duck_db/phase25/34/37）。
- phase19-38 duck 测试逐个亲跑合计 1062 ok/0
  fail（1019 + 新增 43）；test_duck_db 独立
  编译 67/67 ok。其余 14 个早期独立
  test_duck_* 文件与当前 lib API 已脱节
  （Sqlite_store.make/path 等，phase38 前即
  如此、非本阶段回归），无法编译，旧 1555
  合计口径不再可复现，明记。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite 逐个
  rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- packed 全行查余量：单查/批量与 sqlite 打平、
  较 phase37 退步（chunk miss 读+哈希、探针与
  offset 链成本）；meta/闭包/文件已反超。领域层
  调用点改走键控/元数据/批量/prefetch API 仍是
  主增量项；断电耐久、真实定义图形态未验。

## 第三十九阶段（2026-12-23，packed 全行查成本回收 DUCKDB7）

- profile 先行（defgraph REPORT phase39 节）：
  phase38 退步不在探针（meta 持平），在 chunk
  miss 取行——packed 全行增量约 5.3µs/行，与
  sections 3KB 行取行同量级；lane64 2048B 本体
  约 0.36-0.40µs，大头是整 chunk 读拷贝、arena
  新页 fault 与 512 条缓存上限整清 churn；批量
  另失 phase31 span 合并（逐 chunk lseek+read）。
- 新快照 DUCKDB7：目录 chunk 表改 256B 子块
  （packed 表每 256B payload 一条 8B lane64，
  count 须等于 ceil(seg_len/256)），miss 读/
  哈希/fault 降为八分之一。DUCKDB6 照读
  （2048B chunk 原样验，段描述带写入时 chunk
  尺寸），DUCKDB3/4/5 照读；首 save 升级
  DUCKDB7 并留 .bak-fmt<old>（含 fmt6）；append
  仅 format7；旧构建遇 DUCKDB7 按 magic 明拒；
  DUCKDB8 明拒单测覆盖。
- verified chunk 缓存上限改 8192 条 + arena
  4MiB 双界整清（快照替换时清空照旧）；cache
  key 为段偏移高位 + chunk 号低 24 位，超界
  读验不缓存、不别名。目录 chunk 表存原始
  字节串（不装箱 int64 数组），整表一次 bounds
  检查，open 不被 8 倍条目拖住。
- batch lookup_many_by 的 packed 行 offset 排序
  后按子块范围合并 span 读（gap<=8KiB、
  span<=1MiB，同 'U' 行 span 界）：需验子块在
  span 内整验（重复子块验一次），gap 子块只读
  不验，行原地解析，span chunk 不入缓存。
  packed 条目偏移前缀和/解码 key/探针计数跨
  bulk arena fill 保留。
- 修 phase38 遗留：保存进程内/物化后 live 表无
  snap，packed 取行曾报 "packed row without
  snapshot"（phase28/37 在 phase38 头上即红）；
  db 级 packed 段登记表在 load 与 snapshot save
  时填充（段偏移排序），取行先查表 snap、再
  按 offset 二分登记表。旧 U/W 断言同步 P
  （phase28/29/32/33），phase37 邻行断言改未触
  子块行（同子块邻行随损坏子块报错是子块粒度
  语义）。
- 损坏语义不降级：触及子块/索引块整验报错，
  未触仍答，元数据不碰行字节；批量需验子块
  损坏整批报错、gap 子块损坏不影响批量答
  （单测覆盖）。

### 实测（defgraph REPORT phase39 节，交错 11 轮中位）

- large 文件 109,996,075B vs sqlite
  138,194,944B（小约 20%，较 phase38 大
  175,673B 子块表代价）。meta key1000 0.0075
  vs sqlite 0.0182s；全行单查 0.0146 vs
  0.0190s（反超约 23%）、全行批量 0.0157 vs
  0.0190s（约 17%），phase38 打平、phase37
  0.0166/0.0149s（单查已超 phase37、批量仍
  逊约 5%，明记）；batch100 全行 0.0011/
  0.0016 vs 0.0018s；hash_sample 0.0086-
  0.0090 vs 0.0150-0.0152s；打开 0.0006 vs
  0.0029s。慢轮（新装载页缓存未暖）单查
  0.0249/0.0223/0.0218s、批量 0.0276/0.0229s
  如实记，sqlite 亦有 0.0246s 慢轮。装载单轮
  insert 0.718 + save 1.903 = 2.621s。
- 分层 DAG 文件 3,198,824B vs sqlite
  3,354,624B，仍反超约 4.6%（phase38 约
  6%）。冷闭包 full 0.9ms vs sqlite 1.0ms、
  meta 0.6ms，热 0.3/0.2ms vs 0.4ms，打开
  0.3/0.2ms vs 0.9ms；闭包 n=136、和
  3,977,320 两侧一致。

### 测试与读数

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase39 37/37 ok：DUCKDB7
  magic、packed 单查/批量/散查越旧缓存上限
  重复遍、保存进程内与物化后 packed 查、跨
  子块行单查/批量、触及子块损坏单查/批量
  报错、gap 子块损坏批量仍答而触及报错、meta
  不碰行字节、大行保 'U'、空表、DUCKDB6
  fixture 加载/批量/meta/sync/升级/.bak-fmt6/
  回滚/append、DUCKDB8 明拒。旧 magic 断言
  同步 DUCKDB7（test_duck_db/phase25/34/37/38），
  旧 U/W 段断言同步 P（phase28/29/32/33）。
- phase19-38 duck 测试逐个亲跑合计 1062 ok/0
  fail（基线恢复，含上条 phase38 遗留修复）；
  加 phase39 共 1099 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite
  逐个 rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- packed 全行查已恢复反超 sqlite（单查约
  23%、批量约 17%），文件优势保持；批量仍逊
  phase37 约 5%。领域层调用点改走键控/元数据/
  批量/prefetch API 仍是主增量项；断电耐久、
  真实定义图形态未验。

## 第四十阶段（2026-12-23，批量 span/chunk 成本回收）

目标：批量全行查恢复 phase37 水平（0.0149s）且文件
不涨。无格式变更（DUCKDB7 同 phase39），large/DAG
文件大小与 phase39 逐字相同。

### 定位

phase39 批量仍逊 phase37 约 5%。拆解（defgraph
large，新进程 hash_sample 先行）：批量 span 路径
不查已验证子块缓存——两跳形态（先按 def_id 单查
抽 hash、再按 hash 批量）里 defs 行子块刚验进缓存，
批量却整段 span 重读重验；span 验过的子块流式不
留存，重复批量/后续单查再付一遍；且批量管道
（探针分组排序、slot 三元组+ref、List.sort、span
take 列表、probe/parse 闭包与元组）每 key 多分配
约 110 词（minor_words 批量约 432k vs 单查 322k/
1000 key，GC promotion 随之放大）。span 合并阈值
（packed/U gap 0/2K/8K/32K）与探针分组开/关实测
均无收益，阈值保持 gap<=8KiB、span<=1MiB 不变。

### 机制

- 批量 packed 取行先查已验证子块缓存：整行子块
  全驻留则直接从缓存视图解析（单子块原地、多
  子块拼装），不再进 span；部分驻留仍走 span 且
  全部需验子块从新 span 字节整验。
- span 验过的需验子块留存进同一缓存（arena 拷贝，
  同 8192 条/4MiB 双界整清；已驻留/不可键控跳过），
  批量与单查共享一份已验证缓存。
- 批量管道数组化：探针按候选块分桶（免分组排序）、
  结果槽/fetch/span 扫描全走数组原地排序与下标
  扫描、keys 数组只建一次；probe/parse 辅助函数
  顶层化去闭包，varint 值/端点、compact key 形状、
  compare_cell、probe_estimate 去元组/option 分配；
  块视图持久化 compact 行偏移 memo（同 restart
  组内续走，视图重建时重置）。
- 损坏语义与单查逐字一致：已验证进缓存的字节
  两路都从缓存答；未驻留需验子块整验、损坏整批
  报错；gap 子块只读不验；meta 不碰行字节
  （单测覆盖驻留/部分驻留/留存/新鲜加载对照）。

### 实测（defgraph REPORT phase40 节，交错 11 轮中位）

- large 文件 109,996,075B（与 phase39 相同）vs
  sqlite 138,194,944B（小约 20%）。meta key1000
  0.0077 vs sqlite 0.0185s；全行单查 0.0141 vs
  0.0192s（反超约 27%）、全行批量 0.0152 vs
  0.0192s（约 21%）；同场 phase39 二进制批量
  0.0161s，phase40 批量快约 6%；batch100 全行
  批量 0.0011 vs sqlite 0.0018s（phase39 0.0014）。
  与 phase37 批量 0.0149s 绝对值仍差约 2%（本场
  phase39 二进制亦读 0.0161 vs 其报告 0.0157，
  机器条件略慢；sqlite/meta 锚点基本持平），明记
  未完全达标。装载单轮 insert 1.084 + save
  2.002 = 3.086s（单轮，含机器噪声）。
- 分层 DAG 文件 3,198,824B（与 phase39 相同）vs
  sqlite 3,354,624B，反超约 4.6%。冷闭包 full
  0.8ms vs sqlite 1.0ms、meta 0.6ms，热
  0.22/0.17ms vs 0.42ms，打开 0.2ms vs 1.0ms；
  闭包 n=136、和 3,977,320 两侧一致。

### 测试与读数

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase40 18/18 ok：无格式变更、
  缓存驻留批量精确/顺序/重复/缺失、冷批量留存后
  损坏文件重复批量与单查从缓存答而新鲜加载报错、
  部分驻留混合批量、meta 不受行损坏影响、gap
  子块损坏批量仍答而触及报错、多子块行驻留/
  新鲜对照、大行 'U' 批量重复/顺序、overlay 行
  与快照行同批。
- phase19-39 基线 1099 ok 全过，加 phase40 共
  1117 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite 逐个
  rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 批量全行查较 phase39 同场快约 6%、反超 sqlite
  约 21%，文件不涨；距 phase37 批量绝对值仍差
  约 2%（见上机器条件注）。剩余批量-单查差主要
  是结果全量驻留的 GC promotion 与探针/解析
  分配；领域层调用点改走键控/元数据/批量/
  prefetch API 仍是主增量项；断电耐久、真实
  定义图形态未验。

## 第四十一阶段（2026-12-23，批量管道分配削减）

目标：批量全行查进 phase37 绝对值 0.0149s 以下，
同场对比 phase40 二进制与 sqlite 锚点。无格式变更
（DUCKDB7 同 phase39/40），large/DAG 文件与
phase40 逐字相同（cmp 核实）。

### 定位

phase40 批量两跳 minor_words 约 361,584、minor GC
11 次。拆解（defgraph large，hash_sample 先行）：
探针每 key 建 entry 列表（tuple+Snap_row+cons+
List.rev）、caller 再走两遍（count kinds、fill
fetches）；分桶 cons 列表、fetch tuple+cons、结果
内层数组+Some 槽、final Array.map/to_list 层；行
解析 acc+List.rev 每 cell 两次 cons；compact Int
探针比较 int64 装箱、estimate float ref 装箱；
Array.sort 辅助数组+比较器闭包。结果全量驻留使
分配在 minor GC 时 promotion 放大。

### 机制

- 融合探针：干净排序段+空 overlay 时探针把匹配
  entry 直达可增长 fetch 平行数组（emit sink 与
  entry-list sink 共用同一解码体，校验逐字一致），
  无 per-key entry 列表、无 count/fill 两遍走查；
  overlay/哈希缓存/无排序段走原通用路径，语义
  不变。
- 管道数组化到底：分桶计数排序（assign/order
  int 数组）、fetch 平行 int 数组、offset 序打包
  int 自写快排（免 Array.sort 辅助数组与比较
  器）、单 entry key 结果直存结果数组、多 entry
  才建槽数组、span 扫描顶层递归免每 span 闭包、
  packed misses 在 order 数组内原地压实。
- 解析/探针去装箱：行 cell 列表前向构建、列数
  缓存（table.n_columns）、compact Int 比较与
  packed delta 比较 native int 快路、estimate
  float 递归累加、probe collect 顶层化免 ref/元组、
  meta/row 组装顶层递归免 per-key 部分应用闭包。
- 顺带修既有洞：packed Int key/metadata delta 超
  35 位（块跨大键域）此前探针报 varint overflow
  不可读（写端一直 int64 delta、全解析路径一直
  可读），现全宽 int64 解码，短 delta 仍 native
  快路。
- 分配读数：bench diag minor_words 361,584 ->
  230,384（约 -36%）、minor GC 11 -> 4 次、
  promoted 182,934 -> 161,171；profile 热重复
  hop1 批量 minor_words 173,476 -> 123,326、hop2
  168,927 -> 86,617。

### 实测（defgraph REPORT phase41 节）

- large 文件 109,996,075B（与 phase40 逐字相同）
  vs sqlite 138,194,944B（小约 20%）。批量交错
  21 轮（41/40 顺序逐轮交替、首轮不计）中位：
  全行批量 0.0144 vs phase40 二进制同场 0.0154
  vs sqlite 0.0192s——进 phase37 绝对值 0.0149s
  以下约 3%，同场较 phase40 快约 6%，反超 sqlite
  约 25%；batch100 批量 0.0009 vs phase40 0.0011
  vs sqlite 0.0019s。meta key1000 0.0076 vs
  sqlite 0.0194s、全行单查 0.0154 vs 0.0196s
  （交错 11 轮中位）。本机内存紧（available 约
  0.67GB），慢轮两侧都有（批量两轮 0.0170/
  0.0224s），单轮仍可高于 0.0149，明记不声称
  单轮保证。装载单轮 insert 1.093 + save 1.813
  = 2.906s。
- 分层 DAG 文件 3,198,824B（与 phase40 逐字
  相同）vs sqlite 3,354,624B，反超约 4.6%。冷
  闭包 full 0.7ms vs sqlite 1.0ms、meta 0.5ms，
  热 0.20/0.17ms vs 0.43ms，打开 0.3ms vs
  1.0ms；闭包 n=136、和 3,977,320 两侧一致。

### 测试与读数

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase41 19/19 ok：无格式变更、
  multi-entry 批量序/计数/缺失/重复键、跨块重复
  段（2000 行同键）fallback、meta multi、空批量、
  5000 key 批量 hash/def_id 精确、顺序/逆序批量、
  Int 极端键（min/max/±2^62 邻域）批量/单查/近
  极端缺失、40 列宽行、large-row multi-entry 与
  损坏整批报错/meta 不受影响、live multi-entry、
  overlay 并入 multi-entry、长公共前缀 text 键。
- phase19-40 基线 1117 ok 全过，加 phase41 共
  1136 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite 逐个
  rc=0）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- 批量全行查已进 phase37 绝对值以下且文件不涨；
  剩余批量成本主要是结果行本身（字符串拷贝与
  驻留 promotion）与取行 syscall/校验。领域层
  调用点改走键控/元数据/批量/prefetch API 仍是
  主增量项；断电耐久、真实定义图形态未验。

## 第四十二阶段（2026-12-23，sync 未变快路径 + 领域层键控 + 尾垃圾语义）

优先项按 bear 真实图亲测调整：sync 未变 duck 0.0079s
vs sqlite 0.0019s（约 4.2 倍差）先压；领域层键控为
次选同批落地；装载 save 再压未做（见下）。

### sync 定位

合成复现（defs 形 packed 32000 行全量 sync 未变）：
phase41 冷进程 0.0745s、热重复 0.0452s。拆解：
既有侧 packed 每行取行+解析+哈希（phase38 起
packed entry 无行校验和、entry_hash 逐行 fetch
parse）是主项，候选哈希走 growing Buffer+contents
拷贝，另有候选/既有两张哈希表与既有 (key,hash)
列表全量物化；冷进程还有逐 256B chunk 的
lseek+read（约 7168 次）。sections 形（'U' entry
校验和、3KB data）冷 0.1899s、热 0.1101s，主项是
候选哈希的 Buffer 拷贝。

### sync 机制

- merge-join：候选 validate 一遍（宽/格界/key）入
  数组，已排序（编译器形态）免排序、未排序才排序；
  与既有侧按 key 流式归并（干净排序段逐块逐 entry
  解码、overlay/缓存/活表走排序既有列表、小子集
  逐 key 探针、大子集流式）。无哈希表、干净路径无
  既有列表。重复候选/既有 key 仍写前报错，
  added/modified 按候选序、deleted 按 key 序、
  未变不写，语义不变。
- packed 未变判定：候选格与已验证段字节原地逐格
  比对（compact 编码规范、字节等价即行等价），免
  双侧 lane64 与候选序列化拷贝；流式 sync 整段
  一次读入并逐 sub-chunk 整验（替代逐 chunk
  syscall）。'U' 行用 entry 校验和比候选哈希。
- 候选哈希：小行 scratch 精确序列化原地哈希、大行
  流式 lane64（免 Buffer 增长与 contents 拷贝）；
  索引块解码迭代式且免走 covering meta（entry
  偏移表界定、块校验和已整验）。

### sync 实测（defgraph REPORT phase42 节）

defs 32000 全量未变：冷 0.0745 -> 0.0121s（约
6.2 倍）、热 0.0452 -> 0.0088s（约 5.1 倍）；
sections 32000：冷 0.1899 -> 0.0342s、热
0.1101 -> 0.0305s。按 bear 4.2 倍差比例推算已
打平至反超（bear 真实图未在本机复测，明记）。
upsert 100 冷 0.0004 -> 0.0008s（小子集探针
chunk 读，绝对值小）、热同为 0.0001s。

### 尾追加垃圾结论

不自动丢弃完整但无效的尾。区分：不完整尾帧
（短帧头、或长度合理但 payload/trailer 未落盘）
是 torn append——从未 fsync 确认，load 丢弃、
下次 save 截断（既有语义保留）；完整但无效的尾
（长度越界、校验和坏、坏 op）明确报错并带
journal offset 与文件大小、文件不动——已提交帧
的位腐与外来追加垃圾不可区分，自动丢弃会静默
丢已提交行，违损坏明拒不降级。snapshot_end
之后字节即 journal 尾，同上规则；目录帧校验和
保护 snapshot_end 本身。运维需恢复时按 offset
显式截断。单测覆盖五种尾形态。

### 领域层键控（次选，同批）

定位：生产 init 此前从未声明索引（create_index
只在测试/bench 调用），typed getter/list-by-key
全部物化全表过滤。现 Duck_backend.init_tables
声明 42 个 domain 索引（主键/外键热表），typed
getter 走门控 keyed rows/meta 钩子：有持久段
（探针+overlay 合并）或已建缓存才走快路，否则
保持原扫描——活表缓存刚失效时不为一次 get 付
O(表) 哈希重建。session_message_append 的重 id/
max seq 与 session_v2_exists 走 covering 元数据；
list_sessions 按 parent/project 键控子集、
credential get/list/active 按 id/integration 键控。
旧文件首 load 获得声明、下次写 journal 记账、
下次快照/压实落段。代价如实记：合成 ococ 形态
（2000 会话/60000 消息/60000 part/5000 kv）文件
44,182,108 -> 52,479,551B（+18.8%，索引段）、
seed save 0.286 -> 0.625s、open 0.0002 ->
0.0036s；换冷查数量级：msglist100 1.3164 ->
0.0272s、partlist1000 14.5258 -> 0.0112s、
kv1000 0.0544 -> 0.0094s、sesget200 0.0488 ->
0.0017s、exists200 0.0420 -> 0.0007s，校验和
两侧一致、42 侧四表均不物化。

### 未做

- 装载 save 再压（原二选一 B）：优先项变更后未
  做；phase34 save 拆分（段 0.29/索引 0.27-0.31/
  写帧 0.07-0.17s）仍是现状，且本阶段 domain
  索引使快照 save 变贵（见上），save 优化应与
  索引构建一并排。
- save_session 全量重写改 sync、stats/search 全扫：
  真全扫或语义面大，未动。

### 测试与读数

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase42 55/55 ok：domain 索引
  声明/持久、冷 getter 不物化、append 元数据
  seq/重 id/overlay、畸形行形状口径、活表扫描
  回退、旧文件声明->压实后探针、损坏行 get
  None 不造行、sync packed/'U' 未变/改集序/
  重复候选与既有/子集流式重复口径、尾垃圾五形态。
- phase19-41 基线 1136 ok 全过，加 phase42 共
  1191 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite 逐个
  rc=0）。
- defgraph large/DAG 文件与 phase41 逐字相同
  （cmp），批量/单查/meta/闭包同场交错中位与
  phase41 基本持平（REPORT phase42 节）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- bear 真实图 sync 复测、断电耐久未验；save 压
  与 save_session sync 化为后续增量项。

## 第四十三阶段（2026-12-23，装载 save 流式 + sync 整段/hash-only）

自选阶段（phase42 明记装载 save 与索引构建一并排），
另顺带 bear 两件：sync 未变再压、hash-only 列表路径
评估落地。无格式变更（DUCKDB7），large/domain 文件
与 phase42 逐字相同（cmp 核实）。

### save 定位与机制

定位（phase42 代码，defgraph large，/tmp 拆分）：
save 约 0.70-0.87s = 段构建 0.25-0.33 + 索引构建
0.28-0.30 + rows/spans 数组 0.04 + 写帧 0.10-0.22s；
workspace 上 save 约 3.2-3.9s 主项是 110MB 写回
fsync，CPU 拆分被掩盖。原形态先把全部段+索引
payload 建在内存（约 110MB 与活行并存）再流式写帧。

- 流式快照写：plan 只测量（行长、段分组、packed/
  校验和判定、目录长、段偏移），随后段 payload
  逐个构建-写入-丢弃、索引 payload 逐个同法，目录
  帧预留槽位 seek 回填（长度 plan 已知、内容等索引
  偏移）。失败只留 temp 并删除，原文件 rename 前
  不动。输出字节与 phase42 逐字相同。
- spans 平行数组（偏移/长度 int 数组 + 校验和单
  Bytes 8B/行），替代每行 tuple+8B 字符串；packed
  保证表（每条目长上界可证 <=255：key 部
  max(11,compact)+偏移/行长 varint <=15+元数据
  精确）跳过逐行校验和（'P' 条目不带校验和；
  可能回退 'U' 的表仍算，宽条目单测覆盖）。
- 'P'/'U' 索引 exact-size 单 Bytes 构建：先算条目
  长，再原地写块/目录/MD5，免 per-block Buffer 与
  多份拷贝；'V'/'W' 保留 Buffer 路。满宽 zigzag
  delta（min_int..max_int 同块）无符号 varint 编码
  修复并加回归单测（phase41 极端键曾在此崩）。
- 实测（REPORT phase43 节）：/tmp 交错 save 中位
  0.604 vs phase42 0.670s（配对胜 3/5），domain
  seed save 中位 0.572 vs 0.635s，peak RSS 348.0
  vs 352.6MB（保留 payload 设计上降至单段/单
  索引，RSS 实测只降约 5MB 明记）。workspace
  large 装载交错 5 轮中位 duck43 4.070 vs
  phase42 3.781 vs sqlite 4.366s——fsync 主导、
  中位未胜 phase42，明记未达标；文件
  109,996,075B vs sqlite 138,194,944B 不变。

### sync 未变再压

- 已验证段缓存：段 payload 首次触整验（packed
  子块表 / 非 packed 帧尾）后留存，32MiB 上限整清、
  快照替换时清。信任模型同索引 arena（快照字节
  进程内不可变，外部改文件靠 save stat 检查）。
  此前 streamed sync 每轮重读+重验全部子块
  （defs 段 bulk 占 stream 2-5ms）。
- 整段未变快路：full sync、候选严格键序、行数
  相等、packed 段总长 <= 缓存上限时，候选按段
  序列化与已验证段 payload memcmp，相等即全
  未变、不解码索引条目（候选键严格递增同时证明
  既有键唯一）；不等落回 merge-join（段缓存已
  热）。大行 'U' 表门控外（序列化候选流比 entry
  校验和 merge 贵，实测 sections 反伤）。
- 实测：defs 32000 全量未变 0.0086-0.0089 ->
  0.0045-0.0047s（约 1.9 倍，首轮新进程约
  0.0068s）；sections 持平约 0.029s。bear 真实图
  （0.0040 vs sqlite hash 0.0019s）未在本机复测。

### hash-only 路径（新 API）

现有覆盖索引元数据只带 Text 长度、不带内容哈希，
packed 条目无行校验和，故 hash-only 需新 API 落地：

- `Duck_db.sync_row_hash db row`：lane64 于 base
  格式行序列化（DUCKDB5+ compact、旧格式定宽），
  与 sync_rows 比较值、'U' 条目校验和同值。格式
  升级后哈希变化，调用方跨升级须重算，明记。
- `Duck_db.sync_hashes db table key_column pairs`：
  候选全量期望集只给 (key, hash)，返回同
  keyed_change_set 分类（added/modified/deleted/
  unchanged），不取全行、不写任何东西；改行由
  调用方走 upsert_changed_rows/delete_many_by_key。
  键列须有声明索引；两侧重复键报错同 sync_rows。
- `Duck_db.list_key_hashes db table key_column`：
  既有侧 (key, hash) 列表（键序），供调用方自驱
  比对。
- 既有侧哈希数组进程内缓存（按表+键列、snapshot
  长度标记、快照替换清）：packed 表段直扫（逐行
  lane + 只抽 key 格，键序不单调回退索引流），
  'U' 表走 entry 校验和；overlay/live 不缓存。
  热检查是键数组 walk，零段/索引读。
- 诚实界：哈希相等视为行相等（lane64 损坏校验
  非 MAC，2^-64 偶然碰撞界，无对抗强度），同
  sync_rows 既有口径。
- 实测（32k 行合成）：defs hash 热 0.0010-0.0012s、
  冷建数组首轮 0.0081-0.0087s；sections 热约
  0.0010s、冷约 0.0066s；list 热约 0.0009s。
  同形态 sqlite hash 口径（SELECT key,hash +
  Python 比对）best 约 0.0173s。bear 0.0019s
  口径按比例推算约 0.001s 量级，为推算非实测。

### 测试与读数

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase43 40/40 ok：无格式变更、
  流式 save 往返、整段 sync 未变/改/增删/乱序/
  重复、段缓存与改后失效、hash 冷/热/分类/不写/
  乱序/重复/未知表列、list 一致性、大行与空表、
  宽条目回退、损坏段 sync 与 sync_hashes 报错、
  极端键 packed 保存/查/sync/hash。
- phase19-42 基线 1191 ok 全过，加 phase43 共
  1231 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite 逐个
  rc=0）。
- defgraph large 查询抽查不退步：meta key1000
  0.0076 vs sqlite 0.0184s、全行批量 0.0145 vs
  0.0189s、单查 0.0143s（交错 11 轮中位，
  REPORT phase43 节）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI 子进程：
  同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；
  workspace 装载 fsync 主导为剩余项（写回带宽
  非 CPU）；save_session sync 化仍后续。

## 第四十四阶段（2026-12-23，save_session sync 化）

自选阶段（muse 87859 二选一）：先实测定位 A/B
收益。A（装载 fsync 剩余项）：110MB 写分段 fsync
实测更差（workspace，3 轮中位：单 fsync 2.597s、
每 8MB fsync 4.491s、每 32MB 4.426s，写回节流；
且现行 rename 后无目录 fsync，补上只增成本），
语义不降级前提下无头空间。B（save_session
sync 化）：duck 路径此前每 save 全历史删+重插
（message/part，再 asset/blob-ref）并 persist
两次，journal 超快照触发每轮 snapshot 压实，
实测约 1.05ms/历史消息/save（500 条 2KB 消息
0.55s、2000 条 2.14s，无变化也付），sqlite 路径
自 0.1.57 已增量。选 B。无格式变更（DUCKDB7），
lib/duck_db.ml 未动（与 phase43 逐字相同）。

### 机制（lib/sqlite_store.ml save_session duck 分支）

- 分类对 duck 实际行（本 session 键控 list），
  终态保持全量替换语义：历史外行删除（cache
  miss 也删）、cache 物理同一+seq 同为未变、
  物理同一 seq 变为 seq-only、cache miss 编码行
  与 part 行全等降级未变/seq-only（重启 resume
  不重写）、其余 changed/added。
- changed/added/seq-only message 行走
  `Duck_db.upsert_changed_rows` 一个键控批；
  只有触及消息重建 part/asset/blob-ref
  （asset/blob-ref 刷新只对 changed，与 sqlite
  增量 save 同口径）；seq-only 同步 asset/ref
  的 seq 戳；末尾一次 persist，无变化零 persist
  （文件 inode/大小不变，单测钉住）。
- 分类快照在 duck 锁内读，准备（externalize、
  asset 文件检查）在锁外，变异锁内重读比对：
  并发改动、候选 id 属他 session、键控批拒绝
  均回退 legacy 全量重写
  （save_session_duck_full，旧代码原样保留），
  终态仍为期望历史。重复 id、cell/行界、foreign
  part 行预校验在变异前，错误口径同旧。
- 诚实界：未变行保留原 sm_updated（旧全量重写
  每轮重置为 created，sqlite 增量同为保留）；
  cache 命中信任物理同一（同 sqlite），但额外
  核对 duck 行存在与 seq；part 内容在分类窗口
  内被并发改而行数不变不检出（message/asset/
  ref 行与两表行数全比对）；首次全量写入
  （initial save）仍约 1ms/消息（asset_prepare
  逐消息锁与文件检查为主项嫌疑，未拆分定位），
  本阶段未动。

### 读数（合成 session，workspace，同场交错）

phase43 二进制（worktree c458a62）vs phase44，
3 轮交错、每轮 append 3 次，中位：

| 形态 | n=500 基线 | n=500 p44 | n=2000 基线 | n=2000 p44 |
|---|---|---|---|---|
| initial save | 0.575s | 0.576s | 2.110s | 2.094s |
| unchanged | 0.537s | 0.007s | 2.150s | 0.036s |
| append 1 | 0.567s | 0.056s | 2.148s | 0.079s |

cache-miss identical（n=2000）2.142 -> 0.137s、
change-one 2.118 -> 0.100s、delete-half
0.142 vs 0.167s（压实快照主导，两侧同付，
明记未改善）。append 剩余约 55-80ms 主项为
workspace journal fsync（/tmp 同形态约 7ms），
耐久语义不降级不消。defgraph 复测见 REPORT
phase44 节：large/DAG 文件逐字不变，批量/单查/
meta/闭包同量级无回归，装载中位 duck 3.702 vs
sqlite 4.413s（fsync 噪声，轮序趋势明记）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase44 29/29 ok：unchanged/
  append-one/cache-miss identical 的 inode 与
  大小不变、change-one 与 assistant part 替换、
  删头与 part 级联、seq 交换与 asset/ref seq
  戳、重复 id 与超界改行预校验拒绝且旧行
  intact、foreign id 回退、损坏文件拒绝且
  字节不动。
- phase19-43 基线 1231 ok 全过，加 phase44 共
  1260 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；
  装载 fsync 为写回带宽项（分段 fsync 实测
  更差）；initial save 逐消息 asset_prepare
  成本、append fsync 剩余为后续候选。

## 第四十五阶段（2026-12-23，initial save 批量 asset_prepare）

自选阶段（muse 88008）：压 phase44 明记的
initial save 全量写入（约 1ms/消息）。先拆分
定位（2000 条约 2KB 消息，/tmp）：initial
约 2.0s 中 classify 0.029s、asset_prepare
1.91s、mutation 0.025s；prepare 内
Session_asset.extract 占 0.96ms/条，
location 0.094s/6000 条、preserved 扫描
0.066s/6000 条。extract 主项是
mentioned_assets 的 has_asset_extension：
每行对 54 个扩展名各 lowercasing 全行并
子串搜索（String.sub 分配）。无格式变更
（DUCKDB7），lib/duck_db.ml 未动。

### 机制

- lib/session_asset.ml：has_asset_extension
  改为 lowercasing 一次 + 点扫描探扩展名
  集合（扩展名全以 '.' 开头，子串命中必
  起于点，谓词等价）；find_substring 改
  逐字比较免分配。
- lib/sqlite_store.ml：duck_asset_prepare
  批量化（duck_asset_prepare_batch）——
  location 解析一次、逐条 extract、preserved
  行一次锁定读取按 asset id 建表（首个
  匹配行，同旧序）；save_session sync 路径
  与 legacy 全量路径的 writes 均走批量，
  单条 prepare 为批量单元素包装，append
  等单条调用语义不变。save 路径两次读
  之间无写入，prepared 值与逐条版一致。

### 读数（合成 session，phase44 二进制同场交错）

消息约 2KB，3 轮交错中位，initial save：
n=2000 workspace 2.094 -> 0.126s（约
16.6 倍）、/tmp 2.023 -> 0.068s（约
29.8 倍）；n=500 workspace 0.549 ->
0.070s。文件大小与 phase44 逐字相同
（4,739,439B，n=2000）。剩余主项为
persist fsync 与编码/写入本身。

defgraph 复测（bench44 同形，duck_db
逐字未变）：large/DAG 文件与 phase44
逐字相同（109,996,075B / 3,198,824B）；
key1000 中位 meta 0.0070、全行批量
0.0145、全行单查 0.0148s，校验和不变；
DAG 闭包 full 冷 0.0006、meta 冷
0.0005s。无回归。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase45 9/9 ok：200 条
  批量 initial、mention 既存文件（大写
  扩展名）索引、缺失 mention 不建行、
  .zipx 不误报 zip、长纯文本零 asset、
  unchanged 零写、append/change mention
  索引。
- phase19-44 基线 1260 ok 全过，加
  phase45 共 1269 ok/0 fail（逐个亲跑
  计数）。显式 sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；initial save 剩余为 persist fsync
  与编码成本，append fsync 同 phase44。

## 第四十六阶段（2026-12-23，append 双 persist 合并）

自选阶段（muse 88038 二选一，选 A）：append
fsync 与 put_session persist 合并。定位：真实
一轮 append 中 session 行随 time_updated/
tokens/cost 一起变，save_session 先 put_session
persist（fsync 1），再 sync 批 persist（fsync
2）；strace 核实 phase45 合成形态（upsert
project + initial + 3 append + title-only）共
10 次 fsync = 1+2+3×2+1。且两帧之间 kill
会留 session 行已更新、消息未落的半批。
无格式变更（DUCKDB7），lib/duck_db.ml 未动。

### 机制（lib/sqlite_store.ml）

- put_session_duck_gen ~persist：save_session
  以 persist:false 只 journal session 行，sync
  变异末尾一次 persist 把 session+message/
  part/asset/ref 作为一个 batch 帧（phase36
  帧原子性）一次 fsync 落盘；撕尾整批丢弃，
  不再有半批。独立 put_session 仍立即
  persist，语义不变。
- sync Done persist 改无条件：Duck_db.save
  空 journal 时 no-op（unchanged 仍零写），
  title/tokens-only 变更在此同帧落盘（仍
  1 次 fsync，与合并前相同）。
- 错误出口显式 persist：重复 id/界/foreign
  part 等预校验失败时 session 行终态与合并
  前一致（已耐久、历史 intact）；变异中途
  错误时连同已 journal 的部分批一并落盘
  （合并前该部分批本会在下一次 persist
  落盘，内存态早已可见）。foreign-id 回退
  legacy 全量路径时 session 行随其首个
  persist 落盘（回退路径仍两次 persist，
  未合并：全量 journal 合并可能触发
  journal cap 快照压实，且该路径罕见）。
- 诚实界：save 返回前 crash 则 session+
  消息整批未确认、整批丢弃（此前 session
  行可能已落）；跨进程并发同 session 仍是
  既有竞态口径，延迟窗口内他进程 persist
  的 reload 可能丢弃本进程未落 journal，
  与既有 duck_with reload 语义同。

### 读数（合成 session，phase45 二进制同场交错）

2000 条约 2KB 消息，3 轮交错，每轮 5 次
append（每 append 带 tokens/cost 变更），
workspace：append 中位（不计首个）
0.0347 -> 0.0195s（约 1.8 倍），initial
0.108 -> 0.090s，文件增量 2800 -> 2792B/
append（少一帧头+校验和）；unchanged 约
0.004s、title-only 约 0.019s 两侧持平。
strace 同形态 fsync 10 -> 6 次。/tmp 上
append 约 0.0045s 两侧持平（fsync 廉价、
CPU 主导，明记）。append 剩余约 19.5ms
主项仍为单次 journal fsync，耐久语义不
降级不消。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase46 12/12 ok：500 条
  initial 耐久、append+session 变更恰一帧
  且整批耐久、撕尾整批丢弃、损坏帧明拒、
  title-only 一帧、unchanged 零写、独立
  put_session 立即耐久、重复 id 错误出口
  session 行耐久且历史 intact、foreign
  回退耐久。
- phase19-45 基线 1269 ok 全过，加
  phase46 共 1281 ok/0 fail（逐个亲跑
  计数；首轮 /tmp 塞满致 phase36 起假红，
  清本线测试产物后重跑全绿）。显式
  sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久
  （kill -9 实测仍 phase36 口径，本阶段
  以撕尾/损坏单测覆盖帧原子性）未验；
  append 剩余单 fsync 与 legacy 回退双
  persist 为后续候选。

## 第四十七阶段（2026-12-24，真实长 session 合成压测）

自选阶段：合成长 session 形态压测定位瓶颈并修
收益最大者。形态（只合成数据）：单 session
10000 条约 2KB 消息 + 20 次增量 append +
unchanged + list-by-session（全量/limit50）+
get_session；200 session × 50 条混合；100 条
100KB 长文本 part；1000 次逐条增量 save；
kv 2000 写/读。duck 修前/修后/sqlite 同形态
同程序对照（workspace，顺序跑，fsync 噪声
明记）。无格式变更（DUCKDB7）。

### 定位

- unchanged save（10000 条）0.0309s 纯 CPU：
  save_session 分类每轮全量 list 本 session
  行、逐 id foreign 探针、变异前再 list 一遍
  结构比较、重建 cache。append 中位 0.0493s
  （首轮 0.258s：快照后首 list 走索引探针
  逐行取行），sqlite append 0.0183s /
  unchanged 0.0081s。
- journal 压实按 op 计数：phase36 起一次 save
  是一个 batch 帧，但压实帧阈值仍数 op，
  批量 save 约每 1024 op 触发整快照重写
  （多 session/增量形态主项之一）。
- session_message 索引每次 keyed 写后整表
  失效，下一个 foreign 探针全表重建；纯新增
  upsert 后索引甚至留旧（get 漏新行）。
  list-by-key 扫描回退先把全表行解析成记录
  再过滤。asset_prepare 无 mention 时仍全表
  扫 session_asset。
- kv 写与逐条增量 save 剩余主项是每 persist
  一次 fsync（duck 约 25-30ms/次 workspace）；
  sqlite 对照是 WAL + synchronous=NORMAL，
  commit 不逐次 fsync。耐久口径不降级，
  本阶段不消（见读数）。

### 机制

- prepend stamp 快路（lib/sqlite_store.ml）：
  记录上次 save/load 的 duck 值、相关表
  （session_message/part/asset/blob_ref_v2/
  blob_v2）per-table mutation stamp（新增
  Duck_db.mutation_stamp，journal() 统一计数）、
  物理 messages_rev 与长度。历史只在该列表
  前 prepend、stamp 未变时只分类新增段
  （重复 id 仍报错、段内 id 已有行则落回
  全分类、foreign 仍 wholesale 回退）；
  截断/中段编辑/相关表写过/重载一律落回
  phase44 全分类。get_session 加载前先取
  stamp，竞态写使快路失效而非被信任。
  变异重检由全行结构比较改为 stamp 比较
  （任一相关写即 fallback，更保守）；
  asset/ref 列表只在 seq-only 时取。
  session 行仍与消息同帧一次 fsync
  （phase46 不变），错误出口语义不变。
- 真实帧压实（lib/duck_db.ml）：压实帧阈值
  改数真实 journal 帧（batch 一帧、回放逐帧
  计），journal_stats 的 op 计数口径不变
  （phase35/36 单测原样过）；字节阈值不变。
- sm_index 维护：insert 与 keyed 更新/删除
  原地维护已建索引，证明不了的形状（畸形行、
  id/session 移动、删/降 session max seq、
  重复 id）仍整表失效。list-by-key 扫描回退
  只解析 key 格命中的行（message/part/asset/
  blob_ref 五处），行序与畸形跳过不变。
  asset_prepare 无 mention 跳过 preserved
  全表扫。

### 读数（合成，workspace）

| 形态 | duck 修前 | duck 修后 | sqlite |
|---|---|---|---|
| A initial 10000×2KB | 0.443s | 0.436s | 7.415s |
| A append 1 中位 | 0.0493s | 0.0249s | 0.0183s |
| A unchanged 中位 | 0.0309s | 0.0001s | 0.0081s |
| A list 全量中位 | 0.221s | 0.251s | 2.051s |
| A list limit50 中位 | 0.0073s | 0.0124s | 0.0115s |
| B 200×50 initial | 6.42s | 5.96s | 4.20s |
| C append 100KB 中位 | 0.0253s | 0.0282s | 0.0199s |
| C list 全量 | 0.089s | 0.078s | 1.223s |
| E 1000 次增量 save | 38.50s | 28.14s | 2.49s |
| D kv set 2000 | 59.77s | 50.85s | 0.80s |
| D kv get 2000 | 0.175s | 0.114s | 0.102s |
| 文件 | 43,148,934B | 43,148,893B | 64,274,432B |

unchanged 约 300 倍、append 约 2 倍（剩余
单 fsync）、E 约 27%（压实与分类消除后
fsync 主导）；B/C/limit50 在 fsync 噪声内，
不声称改善。E/D 与 sqlite 的差距是耐久
口径差（逐 persist fsync vs WAL NORMAL），
明记未消。冷重开首 list 页缓存冷时
7-10s、暖 0.19s（随机读，未修）。

defgraph 复测（REPORT phase47 节）：large/DAG
文件逐字不变，meta 0.0076 / 全行批量
0.0140 / 单查 0.0140s（6 轮首轮不计中位），
校验和不变；DAG 闭包 full 冷约 0.0007、
meta 冷 0.0006s。无回归。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase47 27/27 ok：长 session
  initial/unchanged 零写/快 append/五段
  prepend/kv 后 append/重复 prepend 拒绝且
  历史 intact/截断与中段编辑落回/相关写后
  对账/resume append/foreign 回退/长文本，
  真实帧压实（batch 十 op 一帧、四帧压实），
  mutation stamp 分表，sm_index 新增/改/删
  可见，list-by-session 过滤。
- phase19-46 基线 1281 ok 全过，加 phase47
  共 1308 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐 persist fsync 与 sqlite WAL
  NORMAL 的耐久口径差、冷页缓存首 list
  随机读为后续候选。

## 第四十八阶段（2026-12-24，冷页缓存首 list）

自选二选一：A) kv set 高频 fsync 组提交；
B) 冷打开后首次 list 页缓存/预取快路。
选 B，A 结论明记如下。只合成数据，无格式
变更（DUCKDB7）。

### A 定位结论（不做）

kv set+save 200 次 4.755s（约 23.8ms/次，
workspace btrfs）；同盘 append 200B 微测
fsync 200 次 2.616s、fdatasync 2.676s、
不 sync 0.001s——成本在 sync 本身，
fdatasync 无收益。顺序调用方逐次确认写入
时组提交无可合并的并发批次：窗口只能
延迟确认（加延迟、无吞吐收益）或先确认
后落盘（已确认写入耐久性变弱，opt-in
亦改变语义）。故 A 只能靠降级语义才有
收益，不做；逐 persist fsync 口径不变，
与 sqlite WAL NORMAL 的差距明记未消。

### B 定位与机制

冷 list（posix_fadvise DONTNEED 驱逐页缓存
后新进程首 list，workspace btrfs）：
10000×2KB 单 session 修前中位 29.55s
（5 轮 29.43–29.77），暖约 0.05s。
根因：单 key 长 list 走 rows_of_entries
逐行取行——2KB 行超 packed 均行界、带自有
校验和，每行一次 lseek+read；512B packed
行则每 256B 子块一次（冷 4.70s）。批量
lookup_many_by 早有 offset 排序 span 合并
读，单 key list 没吃到。

机制（lib/duck_db.ml）：rows_of_entries 在
snapshot 行 >=8 时分流——packed 行走既有
fetch_packed_batch，普通 snapshot 行按同
界（gap <=8KiB、span <=1MiB、span 首行
必取）span 合并读，逐行校验和全验后才
用；live/overlay 行仍逐行。行序=entry 序
（slot 回填），损坏行整表报错不变（多行
同坏时先报哪行可不同，同 lookup_many_by
既有 latitude）。sorted 单块快路同走此路。
<8 行原路不变。

### 读数（合成，冷=驱逐页缓存后首 list）

| 形态 | 修前冷 | 修后冷 | 修后暖 list2 |
|---|---|---|---|
| 10000×2KB 单 session | 29.55s 中位/5轮 | 0.0736s 中位/5轮 | 0.0277s 中位 |
| 10000×512B packed | 4.70s 中位/3轮 | 0.0418s 中位/3轮 | — |
| 200 session 交错取 50 行×2KB | 0.268s 中位/3轮 | 0.268s 中位/3轮 | 0.0003s |
| 50×2KB 小 list | 0.0003s | 0.0002s | — |

密集长 list 冷约 400 倍（2KB）/110 倍
（512B）。诚实边界：稀疏散布行 gap 超
8KiB 不合并、冷读不变（0.268s）；放宽
gap 须整段顺序读（21MB 冷顺序读约
0.05s），但暖散布 list 将由 0.3ms 涨到
整段读量级，故不放宽。冷口径为 fadvise
驱逐模拟，非真冷启动/断电后页缓存；
文件在 btrfs workspace，tmpfs 上无此效应。

defgraph 复测（REPORT phase48 节）：large/DAG
文件逐字不变，meta 0.0074 / 全行批量
0.0151 / 单查 0.0189s（6 轮首轮不计中位，
单查为 1 行 list、不走新路，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、
meta 冷约 0.0006s。无回归。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase48 10/10 ok：长 plain/
  packed list 重开序、交错 session、单块
  快路、<8 行、journal append 后 list、
  损坏行整表报错、空 list、kv 耐久不变。
- phase19-47 基线 1308 ok 全过，加 phase48
  共 1318 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐 persist fsync 耐久口径差为
  已定性不降级项，稀疏散布冷 list 未消。

## 第四十九阶段（2026-12-24，kv 显式批量 API）

自选二选一：A) kv 显式批量 API 组提交不
降级；B) 稀疏散布自适应 gap。选 A：收益
可实测且硬门槛（暖路径不退步）天然成立
——逐次路径一行未改；B 须区分冷/暖选路，
误判即暖退步，且散布冷 list 上限收益约
0.27s/次。只合成数据，无格式变更
（DUCKDB7）。

### 机制

phase48 已定性：顺序逐次 kv set+save 的
组提交只能延迟确认或先确认后落盘，均
降级，不做。本阶段给已持有整批的调用方
显式入口：

- `Duck_db.kv_set_many db ~now_ms pairs`：
  全批 cell 预校验 + 净新键容量预检后，
  按表序逐个走既有 kv_set（行、行序、重复
  键后胜、时间戳与逐次完全一致，单测逐字
  对照 kv_rows）；调用方一次 save 即一次
  journal append + 一次 fsync 持久整批。
- 失败语义（与逐次唯一差异，明记）：整批
  全有全无——任一 pair 超界或净新键超
  max_rows，整批拒绝、一行不落（逐次会
  落前缀）；kv 表缺失/损坏在预检报错、
  不落行；空批 Ok 不触碰（无 kv 表亦 Ok）。
  预检 select_all 物化 kv 表（kv 按设计小）。
- `Kv.set_many`：duck 一次锁、一次
  kv_set_many、一次 persist，拒绝整批丢弃
  并 stderr 注记（同 set 丢弃口径）；sqlite
  单条 BEGIN IMMEDIATE..COMMIT 脚本。两
  后端各自继承本后端 set 语义（duck 替换
  重置 time_created、sqlite 保留——既有
  差异，未动）。
- 已接现成批量调用点两处：mcp_wiring
  save_listing（同值多键）、server_gap
  persist_push（settings+devices 一批、
  sessions 一批；stale remove 仍逐个，未
  动）。其余 Kv.set 调用点均为单键确认
  形，不接。

### 读数（合成，workspace btrfs，200B 值，5 轮中位）

| 键数 | 逐次 set+save | 一批 set_many+save | 倍数 |
|---|---|---|---|
| 10 | 0.256s | 0.0097s | 约 26× |
| 50 | 0.655s | 0.0138s | 约 48× |
| 200 | 5.96s | 0.024s | 约 248× |

逐次 200 次 phase48 测 4.755s、本轮中位
5.96s（3.90–7.77，fsync 方差大）；批量
仍付一次 fsync（约 10–24ms 量级），不是
零成本。诚实边界：批量只服务调用时已
持有整批者；逐次确认写入的 fsync 成本与
sqlite WAL NORMAL 的差距未消（定性不
降级）；persist_push 的 remove 逐个
persist 未批量化；断电耐久未验（同逐次
口径，一次 fsync 后整批同耐久）。

defgraph 复测（REPORT phase49 节）：large/DAG
文件逐字不变，meta 0.0077 / 全行批量
0.0147 / 单查 0.0149s（6 轮首轮不计中位，
本阶段未动读路径，差异在噪声），校验和
不变；DAG 闭包 full 冷约 0.0007、meta 冷
约 0.0006s。无回归。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase49 11/11 ok：200 键
  批量重开、与逐次 kv_set 行逐字等价
  （含替换/重复键）、重复后胜单行、替换+
  新增、超界整批拒绝不落行、空批（有/无
  kv 表）、缺表非空报错、单 pair、Kv.set_many
  duck/sqlite 双后端端到端。
- phase19-48 基线 1318 ok 全过，加 phase49
  共 1329 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。领域测试 test_mcp_wiring、
  test_server_gap 均 rc=0。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项，稀疏散布冷 list 未消。

## 第五十阶段（2026-12-24，kv 显式批量 remove）

自选二选一：A) persist_push remove 批量化；
B) 稀疏散布自适应 gap。选 A：与 phase49
set_many 对称、收益可实测、逐次路径一行
未改；B 仍须区分冷/暖选路、误判即暖退步
（phase48/49 已两次定性）。只合成数据，
无格式变更（DUCKDB7）。

### 机制

- `Duck_db.kv_delete_many db keys`：空批
  Ok 0 不触碰（无 kv 表亦 Ok）；非空先
  select_all 预检，缺表/损坏在任何改动前
  报错（全有全无的唯一失败形，删除无
  cell/容量界）；其后按表序逐个 kv_delete，
  缺键 no-op、重复键删一次，返回实际
  删除行数。调用方一次 save 即一次 journal
  append + 一次 fsync 持久整批。
- `Kv.remove_many`：duck 一次锁、一次
  kv_delete_many、一次 persist，拒绝整批
  丢弃并 stderr 注记（同 remove 丢弃
  口径）；sqlite 单条 BEGIN IMMEDIATE..
  COMMIT 脚本。空批 no-op。
- 已接现成批量调用点三处：server_gap
  persist_push 两处 stale 清理（push:device:
  与 push:session:，phase49 明记未动项）、
  mcp_wiring remove_saved（saved_keys 一批）、
  video_generation tick 过期/不可读记录
  （先收集 stale 键、扫描后一批删；running
  判定与 lease 顺序不变）。其余 Kv.remove
  调用点均为单键确认形，不接。

### 读数（合成，workspace btrfs，200B 值，5 轮中位）

| 键数 | 逐次 remove | 一批 remove_many | 倍数 |
|---|---|---|---|
| 10 | 0.3015s | 0.0233s | 约 13× |
| 50 | 2.1373s | 0.0280s | 约 76× |
| 200 | 4.3843s | 0.0258s | 约 170× |

批量仍付一次 fsync（约 23–28ms 量级），
不是零成本。诚实边界：批量只服务调用时
已持有整批者；逐次确认写入的 fsync 成本
与 sqlite WAL NORMAL 的差距未消（定性不
降级）；断电耐久未验（同逐次口径，一次
fsync 后整批同耐久）。

defgraph 复测（REPORT phase50 节）：large/DAG
文件逐字不变，meta 0.0075 / 全行批量
0.0152 / 单查 0.0144s（6 轮首轮不计中位，
本阶段未动读路径，差异在噪声），校验和
不变；DAG 闭包 full 冷约 0.0007、meta 冷
约 0.0006s。无回归。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase50 8/8 ok：150 键
  批量删重开、与逐次 kv_delete 行逐字
  等价（含缺键/重复键、删除计数）、空批
  （有/无 kv 表）、缺表非空报错、单键、
  Kv.remove_many duck/sqlite 双后端端到端。
- phase19-49 基线 1329 ok 全过，加 phase50
  共 1337 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。领域测试 test_mcp_wiring、
  test_server_gap 均 rc=0。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项，稀疏散布冷 list 未消。

## 第五十一阶段（2026-12-24，稀疏散布冷 list 自适应 gap）

自选二选一：A) 稀疏散布冷 list 自适应 gap；
B) 同库互读诚实界扩（WITHOUT ROWID/虚拟表/
UTF-16）。选 A：phase48–50 三次因「须区分冷/暖、
误判即暖退步」搁置，本阶段用读延迟本身作判别
实测落地；B 的三项对现行库形态（UTF-8、rowid
表）收益低，继续明拒、不声称满足 lion 合并
门槛。只合成数据，无格式变更（DUCKDB7）。

### 定位（合成，workspace btrfs，fadvise 驱逐模拟冷）

改前冷首 list（5 轮中位，新进程，open 不计）：
200 session 交错取 50 行×2KB（文件 21.2MB）
0.1246s、暖 0.0003s；100 session 取 200 行×2KB
（42.4MB）0.8788s、暖 0.0011s；packed
200×50×512B（5.8MB）0.1359s、暖 0.0001s。
原始读对照：整文件冷顺序读 0.0218/0.0458/
0.0082s；冷单读（2KB 随机）中位 1.67–2.31ms、
p10 1.44ms，暖 50 次随机读合计 0.0001s
（约 2µs/次）——冷/暖单读延迟差三个数量级，
可作判别。sqlite 同形锚点（python sqlite3，
7 轮中位，文件 41.4/82.7MB 约 duck 两倍）：
50 行冷 0.4012s、暖 0.0001s；200 行冷
1.4521s、暖 0.0005s。

### 机制（lib/duck_db.ml span_adapt）

三处 span 合并读（rows_of_entries plain、
fetch_snap_batch、fetch_packed_batch）共用
per-fetch 自适应状态：起始窄界与此前逐字相同
（gap <=8KiB、span <=1MiB、span 首行必取）；
小 span（<=256KiB）读计时，两次 >=1ms 判冷，
本 fetch 剩余部分放宽为 gap <=1MiB、span
<=8MiB（read_buf_max，复用缓冲上限不变）。
暖 fetch 永不触发，span 计划与此前逐字相同，
代价为每小 span 两次 gettimeofday；部分驻留
文件在读真正变慢时才切换。宽 gap 上限 1MiB
界定读放大：超稀疏（gap >1MiB）不合并、冷读
不变，不假设整段顺序读在任何盘上都划算。
gap 字节只读不验（同窄 span 既有口径），
所需行/子块仍全验后才用；损坏行整表报错
不变。状态不留 db、无格式变更。

### 读数（合成，同场交错 A/B，7 轮中位，冷=每轮驱逐后新进程首读）

| 形态 | 改前冷 | 改后冷 | 暖（改前/改后） |
|---|---|---|---|
| list plain 50 行×2KB | 0.0944s | 0.0384s | 0.0003/0.0003s |
| list plain 200 行×2KB | 0.4095s | 0.0778s | 0.0010/0.0010s |
| list packed 50 行×512B | 0.0571s | 0.0245s | 0.0001/0.0001s |
| lookup_many plain 50 散布 | 0.0992s | 0.0406s | 0.0003/0.0003s |
| lookup_many packed 50 散布 | 0.0617s | 0.0270s | 0.0001/0.0001s |
| dense list 10000×2KB | 0.0798s | 0.0718s | 0.0223/0.0225s |

冷约 2.3–5.3 倍；暖中位三形态与改前相等，
dense 暖 +0.9% 在噪声内，暖不退步达标
（packed many 两轮暖中位 0.0004/0.0005s
离群，中位之中位与改前相等，明记）。
定位轮改前冷读数（0.1246/0.8788/0.1359s）
与交错轮改前（0.0944/0.4095/0.0571s）有
磁盘状态漂移，以同场交错为准，不声称单轮
保证。诚实边界：前两个探针 span 仍随机读
（约 4ms 未消）；冷单读 <1ms 的快盘不触发
（收益本来也小）；暖误触发须两次 >=1ms
停顿落在小 span 读内，后果仅本次 fetch 自
缓存读 gap；冷口径为 fadvise 驱逐模拟，非
真冷启动/断电后页缓存。

defgraph 复测（REPORT phase51 节）：large/DAG
文件逐字不变，meta 0.0071 / 全行批量
0.0153 / 单查 0.0145s（6 轮首轮不计中位，
phase50 0.0075/0.0152/0.0144，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、
meta 冷约 0.0006s。无回归。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase51 17/17 ok：adapt 状态机
  直钉（起始窄、快读不宽、大 span 慢读不计、
  一次慢仍窄、两次慢放宽）、稀疏 plain/packed
  list 序与暖重复、散布 lookup_many 双形、
  损坏所需行整表报错、损坏 gap 行不影响本
  list 而其自身 list 报错、journal append 后
  序、dense/空 list。计时本身不作断言（防抖）。
- phase19-50 基线 1337 ok 全过，加 phase51
  共 1354 ok/0 fail（逐个亲跑计数；首跑因
  /tmp tmpfs 被历轮测试残留塞满 phase33 起
  save 失败，清本线残留后重跑全过，非代码
  问题）。显式 sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛、FTS 同序、sqlite3 CLI
  子进程：同 phase30，未动（WITHOUT ROWID/
  虚拟表/UTF-16 继续明拒）。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布冷 list 已自适应合并，
  gap >1MiB 超稀疏与前两探针随机读未消。

## 第五十二阶段（2026-12-24，同库互读诚实界扩：WITHOUT ROWID + UTF-16 落地，虚拟表明拒点名）

自选二选一：A) 同库互读诚实界扩（WITHOUT
ROWID/虚拟表/UTF-16）；B) FTS 合成语料同序扩。
选 A：三项里两项可诚实落地（索引 btree 扫描、
UTF-16 解码），虚拟表本体无通用读法、做明拒
清单；B 的同序已在 phase20/22 合成差分覆盖，
边际收益低于补齐互读界。只合成数据，无 duck
格式变更（DUCKDB7），未动 duck_db.ml。

### 机制（lib/sqlite_file.ml）

- WITHOUT ROWID：索引 btree 扫描（内页 0x02/
  叶 0x0a，索引 local payload 公式与表叶不同；
  内页 cell 是真行、每行恰出现一次，中序走
  child/cell 交错，overflow 同表路径）。记录序
  为 PK 列（PK 序）在前、其余存储列（表序）在
  后：解析表级 PRIMARY KEY(a,b DESC,c COLLATE
  x)/命名 CONSTRAINT/列级 PRIMARY KEY，按名对
  齐到表列序；引号列名可。INTEGER PRIMARY KEY
  在 WOR 表不是 rowid 别名（值在记录内），
  ti_rowid_alias 抑制；scan 返回 rowid 0、序为
  PK btree 序。VIRTUAL 生成列仍 NULL+标记，
  STORED 值在记录内；ALTER ADD 字面量 DEFAULT
  回填同 rowid 表。PK 解析不出/PK 列非存储列/
  PK 重复/记录字段多于存储列/记录短到装不下
  PK：scan 按名报错，import 跳过并在报告写明
  原因（不静默错位、不造行；rowid 表损坏仍整
  import 失败，口径不变）。
- UTF-16le/be（encoding 2/3）：文本格解码为
  UTF-8（含 schema SQL、overflow 文本、WOR
  表），BLOB 字节不动；代理对合成星平面字符；
  奇长/孤代理按名报错，不替换字符。未知
  encoding 按名报错（值点名）。导出 dump 仍
  UTF-8 CAST 形。
- 虚拟表：仍明拒，错误与 import skipped 原因
  点名模块（ti_virtual_module 解析 USING
  <module>，如 fts5/rtree）；影子表是普通表照
  读——FTS5 的 ft_idx/ft_config 本身是 WITHOUT
  ROWID 表，本阶段起随之可导入（phase30
  fixture 断言同步更新）。
- 明拒清单（不静默降级）：虚拟表本体（任意
  模块）、VIRTUAL 生成列值（NULL+标记）、表达式
  DEFAULT（回填 NULL）、FLOAT 导入（整表跳过
  点名）、索引 btree 本体不扫描（WOR 表除外，
  其本体即索引 btree）、加密/SQLCipher、
  rollback journal 热恢复、未知 encoding、
  损坏 UTF-16 文本、PK 序不可定的 WOR 表。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- wor fixture（page 512）：复合 PK 300 行内页+
  叶中序逐行公式核对、900B overflow 内页/叶、
  FLOAT/BLOB/NULL、生成列、ALTER 默认、
  DESC/COLLATE PK 序、引号列名、命名约束 PK、
  空表、FTS5+rtree 虚拟表明拒点名、import
  16 表导入/3 表跳过（comp FLOAT、ft、rt）
  与 Python 计数一致。
- u16le/u16be fixture：schema/文本/emoji 代理
  对/空串/BLOB 不动/600 字 overflow/WOR 表/
  ALTER utf16 默认，解码逐字对 Python 真值；
  import 入 duck、dump 带 UTF-8 CAST hex。
- 损坏注入：孤代理、奇长 UTF-16、未知
  encoding=4、PK 列不存在，均按名拒绝；
  PK 不可定表 import 跳过带原因、其余表照导。

defgraph 复测（REPORT phase52 节）：large/DAG
文件逐字不变，meta 0.0072 / 全行批量
0.0145 / 单查 0.0144s（6 轮首轮不计中位，
phase51 0.0071/0.0153/0.0145，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、meta
冷约 0.0005s。无回归（本阶段未动读路径，
duck_db.ml 与 phase51 逐字相同 cmp 核实）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase52 34/34 ok；phase30
  断言按新界更新（24/24 不变计数）。
- phase19-51 基线 1354 ok 全过，加 phase52
  共 1388 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  现覆盖 rowid/WOR 表、UTF-8/UTF-16、WAL
  重放、overflow、生成列 STORED；仍缺虚拟表
  本体、FLOAT 导入、duck -> sqlite 原生文件
  写者（只有 SQL dump）、读者接线存量导入
  路径、真实 opencode.db 全表导入差分、FTS
  真实语料同序。
- sqlite3 CLI 子进程：同 phase30，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第五十三阶段（2026-12-24，读者接线存量导入 + FLOAT 导入落地）

自选二选一：A) FLOAT 导入落地；B) 读者接线
存量导入。两项同源一并做：存量导入改走原生
读者后，session_v2.cost（real 列）正是 FLOAT
落点。只合成数据，无 duck 格式变更
（DUCKDB7），未动 duck_db.ml（与 defgraph
bench 副本逐字相同 cmp 核实）。

### 机制

- 存量导入接线（lib/sqlite_store.ml）：phase19
  的 import_legacy_to_duck 不再 spawn sqlite3
  子进程 immutable 读，改走 Sqlite_file 原生
  只读读者（单次 load_image 供 33 表逐表 scan，
  with_tables）。签名不变、sqlite3 参数保留
  不用——传不存在的 sqlite3 路径也能导入，
  作无子进程证据。语义保持：33 表、列交集
  （sqlite 缺列导入 Null）、integer 亲和列
  Int 格（文本/blob 可解析才 Int 否则 Text，
  同旧 CAST 口径）、其余列 Text 格（Int 十进制、
  Float %.17g、Text/Blob 字节原样含 NUL、Null）。
  亲和判定按 sqlite 声明类型子串规则
  （INT/CHAR/CLOB/TEXT/BLOB/REAL/FLOA/DOUB），
  ti_column_types 新暴露声明类型原文。
  WAL 未 checkpoint 行随读者重放可读（旧
  immutable 读不到、无需再 checkpoint 先行）；
  主文件与 -wal 双 digest 前后校验，save 在
  最后，失败不留部分 duck 文件；读者拒绝
  （损坏、33 表内虚拟表）整导入 Error 点名
  表与原因，不静默跳表。deps.ml 的 sqlite3
  optional 用途同步更正（存量导入不再需要，
  只剩 v1/next legacy 与显式 --db sqlite）。
- FLOAT 导入（lib/sqlite_file.ml）：duck 无
  float 格，Float 落 Text "%.17g"（float_of_string
  往返 bit 精确，inf/-inf 同法；NaN 在 sqlite
  存储时已转 Null，crafted 文件出现为 "nan"
  文本）。import_to_duck 不再整表跳过含 float
  的表，import_report.ir_float_cells 计数。
  诚实界：typeof 变 text、dump 出文本字面量，
  不是 float 格；REAL 亲和下整数值在文件里
  存整数 serial（如 2.0），落 Text "2"、bits
  往返无损，ir_float_cells 只数真 float serial。
- 途中真 bug：parse_columns 把名为 key 的列
  当表约束滤掉，存量 kv.key/space.key 会丢列
  错位（旧 pragma 路径无此问题、原生接线才
  暴露）。约束判定改：引号名必为列，PRIMARY/
  FOREIGN 须跟 KEY、UNIQUE/CHECK 须跟括号
  才算表约束；parse_primary_key 同步。

### 差分验证（合成，Python sqlite3 真值）

- phase53 fixture（hex 嵌入）：kv blob/NUL、
  session_v2 子集列 cost 0.1/1.5/1e20/
  123456789.123456789/inf bits 往返、tokens
  亲和边角、缺列 Null、非 33 表 float 表不
  导入不报错；不存在 sqlite3 路径导入成功；
  主文件 digest 不变、重启读 duck 不重导入
  （sqlite 换垃圾仍读 duck）。
- WAL fixture：主文件+wal 分开嵌，未
  checkpoint 行导入可读、双 digest 不变。
- 拒绝面：坏 magic/截断/33 内虚拟表（kv=
  FTS5）整导入 Error 且不留 duck 文件；
  generic import float 表导入+ir_float_cells
  计数+dump 文本字面量。phase30/52 的 float
  跳过断言同步改导入（check 数不变）。

defgraph 复测（REPORT phase53 节）：large/DAG
文件逐字不变，meta 0.0075 / 全行批量
0.0154 / 单查 0.0147s（6 轮首轮不计中位，
phase52 0.0072/0.0145/0.0144，差异在噪声，
批量一轮 0.0677 慢轮明记），校验和不变；
DAG 闭包 full 冷约 0.0010、热约 0.00022s，
meta 冷约 0.0006、热约 0.00017s。无回归
（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase53 24/24 ok。
- phase19-52 基线 1388 ok 全过，加 phase53
  共 1412 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10，test_deps_install rc0。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  现覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text 格）；
  存量导入已接线原生读者。仍缺虚拟表本体、
  duck -> sqlite 原生文件写者（只有 SQL
  dump）、真实 opencode.db 全表导入差分、
  FTS 真实语料同序。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第五十四阶段（2026-12-24，duck -> sqlite 原生文件写者最小切片）

自选二选一：A) duck 到 sqlite 原生文件写者；
B) FTS 合成语料同序扩。选 A：原生写者是
phase52/53 明列的剩余缺口（此前 duck -> sqlite
只有 SQL dump 文本），B 的合成同序已在
phase20/22 覆盖、边际收益低。只合成数据，无
duck 格式变更（DUCKDB7），未动 duck_db.ml
（与 defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- write_sqlite_file：duck 快照一次性导出为真
  SQLite 文件，不经 sqlite3 子进程、无绑定。
  每表一棵普通 rowid 表 btree（无类型列，CREATE
  TABLE 形同 dump_sql），rowid 按 select_all 序
  1..n；页 4096、UTF-8、legacy journal、无索引/
  freelist/WAL。btree 自底向上建：叶页 0x0d 贪心
  打包、内页 0x05 分隔键 = 左孩子最大 rowid、
  overflow 页走表叶 local 公式（读者同式逆运算）；
  schema btree 根在 page1（100B 库头之下，单叶
  装不下时拆叶 + 内页根）。库头：change counter/
  schema cookie/version-valid-for = 1，schema
  format 4，SQLITE_VERSION_NUMBER = 0（非 sqlite
  本体，不冒充）。
- 格映射：Null/Int 直达 serial（最小整数宽、
  0/1 用 serial 8/9）；合法 UTF-8 Text 为 TEXT，
  非法 UTF-8 为 BLOB 字节（同 dump_sql 界，
  wr_blob_cells 计数）；无 float 格可写，phase53
  的 %.17g 渲染仍是 TEXT。write_report 报
  表/行/页/blob 格数。
- 诚实界（建文件前按名拒绝、不留残文件）：目标
  已存在或 -wal/-journal/-shm 残留（绝不覆盖）；
  表名空/含 NUL/sqlite_ 前缀；零列；列名空/含
  NUL/大小写不敏感重复；超 1,048,576 页（4GiB）
  上限。临时文件同目录写 + fsync + rename，
  模式 0600，失败不留部分目标。一次性快照导出，
  不是同文件互写：不产索引/约束/声明类型/
  WITHOUT ROWID/虚拟表，不更新已有 sqlite 文件。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- OCaml 侧：写后以 phase30 原生读者读回 +
  import_to_duck 往返逐格相等；int 全宽边角
  （0/1/-1/127/128/-129/32767/8388607/2^31/
  2^47/Int64 极值）、Null/UTF-8/空串/NUL 文本/
  非法 UTF-8 blob/引号表名、20000 行内页序、
  payload 4040–4060 边界扫 + 100KB + 1MB
  overflow + 3000 行单行叶深 btree、空库单页、
  七类拒绝面。
- Python 侧（同形合成文件 3 表 23034 行 3398
  页）：integrity_check ok；page_size 4096、
  encoding UTF-8；typeof 逐格对（blob 格为 blob）；
  big/ov 以 rowid 点查抽样（含首尾行）全对——
  分隔键下降语义经真 sqlite 验证；ov 全扫
  length 和 10,185,050 与公式一致；副本上真
  sqlite INSERT/UPDATE/DELETE 后 integrity 仍
  ok（文件可被 sqlite 继续写）。
- 不声称 lion 合并门槛满足：同库互读仍缺真实
  opencode.db 全表差分与虚拟表本体，FTS 真实
  语料同序未验；本阶段只是 duck -> sqlite
  文件方向从 dump 文本升级为原生文件。

defgraph 复测（REPORT phase54 节）：large/DAG
文件逐字不变，meta 0.0070 / 全行批量
0.0142 / 单查 0.0138s（6 轮首轮不计中位，
phase53 0.0075/0.0154/0.0147，差异在噪声，
批量首轮 0.1724 慢轮明记），校验和不变；
DAG 闭包 full 冷约 0.0007、热约 0.00020s，
meta 冷约 0.0006、热约 0.00017s。无回归
（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase54 20/20 ok。
- phase19-53 基线 1412 ok 全过，加 phase54
  共 1432 ok/0 fail（逐个亲跑计数；首跑
  /tmp tmpfs 被历轮测试残留塞满 phase54 中途
  No space，清本线残留后重跑全过，非代码
  问题）。显式 sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text 格），
  存量导入已接线；原生写者现可导出 duck
  快照为 sqlite 文件。仍缺虚拟表本体、真实
  opencode.db 全表导入/导出差分、FTS 真实
  语料同序、写者产索引/约束/声明类型。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第五十五阶段（2026-12-24，写者产声明类型 + 索引）

phase54 明列剩余缺口：write_sqlite_file 不产
索引/约束/声明类型。本阶段补声明类型与索引
（普通 + 唯一、单列 + 多列），约束仍只到
唯一索引。只合成数据，无 duck 格式变更
（DUCKDB7），未动 duck_db.ml（与 defgraph
bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- write_sqlite_file_with_options：调用方给每表
  列声明类型（wo_column_types）与索引声明
  （wo_indexes：名/表/列序/唯一）。无选项时
  输出与 phase54 逐字相同（测试亲核两文件
  字节相等），write_sqlite_file 保持原入口。
- 声明类型：CREATE TABLE 带类型（如
  "i" INTEGER、"n" NUMERIC(10,2)）。声明串
  只许纯类型名：字母/下划线起头的词组加可选
  (n)/(n,m) 尾（VARCHAR(10)、DOUBLE
  PRECISION、UNSIGNED BIG INT 可）；分号、
  引号、注释、约束关键词（PRIMARY KEY /
  NOT NULL / DEFAULT / COLLATE 等）按名
  拒绝，防注入也防偷带约束（INTEGER
  PRIMARY KEY 会别名 rowid）。选项引用未知
  表/列（须精确匹配）、重复声明同样拒绝。
- 亲和性（诚实界核心）：写者按 sqlite 规则
  对格做列亲和转换，与 sqlite 本体存储一致
  ——INTEGER/NUMERIC 列文本 '123' 转
  integer、'1.5' 转 real（serial 7）、'1.0'
  转 integer 1、'abc' 仍 TEXT、int64 溢出
  文本与 -2^63 浮点仍 REAL；TEXT 列整数
  转十进制文本；REAL 列整数/数值文本转
  REAL（-0.0 归一 0.0）；BLOB 亲和与
  NULL/BLOB 格不转。转换格数报
  wr_affinity_conversions。后果明记：duck
  -> sqlite -> duck 往返逐格相等只在无声明
  或亲和未转换时成立；转换后 typeof 已变
  （如 INTEGER 列 '123' 读回 integer 123，
  REAL 格导入为 %.17g 文本），不是无损
  往返。
- 索引：真 index btree，叶 0x0a/内页 0x02，
  记录 = 索引列值（亲和后值，同 sqlite
  存储）+ rowid，排序按 sqlite 记录比较
  （NULL < 数值（int/real 按值混排）< TEXT
  BINARY 字节序 < BLOB，同键 rowid 序）；
  overflow 走 index local 公式（max_local
  1001）。自底向上 bulk load：叶贪心打包，
  每叶末条上提为内页分隔条目（内页条目是
  真条目、每条恰出现一次）。schema 表加
  type=index 行（rootpage 指索引根，sql 为
  CREATE [UNIQUE] INDEX 原文）。唯一索引
  重复键拒绝并点名索引（NULL 分量永不
  冲突，同 sqlite；亲和后重复也拒）。索引
  名校验同表名：空/NUL/sqlite_ 前缀/与表名
  或他索引大小写不敏感冲突/未知表列/零列
  均拒绝、不留残文件。读者侧核实：
  read_tables/import_to_duck 只取
  type=table 行，索引行不误读，导入照常。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- OCaml 侧：亲和存储值逐格读回（INTEGER/
  NUMERIC/REAL/TEXT/VARCHAR/BLOB/无类型
  七列四行含 int64 溢出与 -2^63 边角）、
  混合类型索引序（NULL/数值/TEXT/BLOB）、
  int/real 混排同键 rowid 序、多列唯一
  索引序与 NULL 不冲突、空表索引、20000
  行置换 id 唯一索引 + 文本索引全序核、
  3000 行 3004B 键与 20 行 100KB 键
  overflow 索引序、23 类拒绝面（声明注入
  12 形、选项引用、索引名、唯一重复含
  亲和后重复）。
- Python 侧（同形合成文件 5 表 23021 行
  6671 页，含 5 索引）：integrity_check ok
  （含索引与表一致性校验）；typeof 逐格与
  亲和预期一致；EXPLAIN QUERY PLAN 点查
  走索引（big id=、mix x=、ov 3004B 键 k=、
  u 多列 a=? AND b=? 均 SEARCH ... USING
  [COVERING] INDEX）；索引序扫描与
  ORDER BY 一致（mix/big）；ov 长度和
  9,012,000 与公式一致；副本上真 sqlite
  插入重复唯一键被拒（UNIQUE constraint
  failed: u.a, u.b）、NULL 唯一键与新行
  插入后 integrity 仍 ok、INTEGER 列插入
  '777' typeof integer（声明类型活体
  生效）。
- 不声称 lion 合并门槛满足：仍缺虚拟表
  本体、真实 opencode.db 全表导入/导出
  差分、FTS 真实语料同序；本阶段只是写者
  补齐声明类型与索引。

defgraph 复测（REPORT phase55 节）：large/DAG
文件逐字不变，meta 0.0072 / 全行批量
0.0159 / 单查 0.0139s（6 轮首轮不计中位，
phase54 0.0070/0.0142/0.0138，差异在噪声，
meta 第 2–3 轮 0.0135/0.0127 慢轮明记），
校验和不变；DAG 闭包 full 冷约 0.0007、
热约 0.00020s，meta 冷约 0.0006、热约
0.00017s。无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase55 47/47 ok。
- phase19-54 基线 1432 ok 全过，加 phase55
  共 1479 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text
  格），存量导入已接线；原生写者现可导出
  duck 快照为带声明类型与索引的 sqlite
  文件。仍缺虚拟表本体、真实
  opencode.db 全表导入/导出差分、FTS 真实
  语料同序、写者产约束（唯一索引之外：
  PK/FK/CHECK/NOT NULL/DEFAULT）、
  WITHOUT ROWID 写出、部分/表达式索引、
  DESC/COLLATE 索引序。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第五十六阶段（2026-12-24，WITHOUT ROWID 写出）

自选二选一：A) 写者约束 PK/FK/CHECK；
B) WITHOUT ROWID 写出。选 B：读者 phase52
已支持读 WITHOUT ROWID、写者缺，是同库互读
方向上成对的缺口；FK/CHECK 校验只影响导出
拒绝面、不产生新文件形。只合成数据，无 duck
格式变更（DUCKDB7），未动 duck_db.ml（与
defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- write_options 新增 wo_without_rowid（表 ->
  PK 列名按 key 序）；write_report 新增
  wr_without_rowid 计数。无此选项时输出与
  phase54/55 不变（phase55 逐字相同测试仍过；
  该测试的记录字面量补了新字段，计数不变）。
- 表形：index btree（叶 0x0a/内页 0x02，复用
  phase55 索引 bulk load），记录 = PK 列先行
  （key 序）+ 其余列按表序，与读者
  scan_table_image 的对齐方式一致；行按 PK
  元组 sqlite 记录比较排序（NULL < 数值 <
  TEXT BINARY < BLOB）。CREATE TABLE 带表级
  PRIMARY KEY (...) 子句与 WITHOUT ROWID 尾，
  声明类型照旧；无 sqlite_autoindex schema
  行（同 sqlite 本体）。
- 约束（诚实界核心）：WOR 的 PK 列隐含
  NOT NULL 且 key 唯一，两者都按亲和转换后
  的存储值校验——INTEGER key 里文本 '007'
  与整数 7 判重复（sqlite 同样都存 7），
  NUMERIC key 里 1 与 '1.0' 判重复；无亲和
  时整数 1 与文本 '1' 是两个不同 key（同
  sqlite）。NULL key 分量、重复 key 按表名
  拒绝、不留残文件。key 序只产普通 ASC +
  BINARY：DESC/COLLATE key 部分不产。
- 次级索引在 WOR 表上：记录 = 索引列 + 未被
  索引的 PK 列（key 序），不再是 rowid（同
  sqlite 存储，dbstat payload 长与覆盖索引
  查询双核）；唯一性仍只判索引列、NULL 分量
  永不冲突。rowid 表索引不变。选项校验同
  前：未知表/列（精确匹配）、重复表声明、
  空 key、重复 key 列均拒绝。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- OCaml 侧：复合 PK (b,a) 声明类型 + 三个
  次级索引（普通/PK 重叠/唯一）记录形逐条
  核（(c,b,a)/(b,c,a)/(c,a,b)）、读者 PK 序
  扫描与 import_to_duck 往返、空表+空索引、
  全列 PK、混合类型 key 序、rowid/WOR 同
  文件共存、20000 行置换 id 全序 + 次级
  唯一索引全序、20 行 100KB overflow 载荷、
  10 类拒绝面（选项 5 + NULL/重复 key 5，
  含亲和后重复两形）。
- Python 侧（同形合成文件 6 表 20027 行，
  含 5 索引、5 张 WOR 表）：integrity_check
  ok；w 删索引副本表扫为 PK 序、原文件全扫
  走覆盖索引 w_ca（c 序，计划明示，非逆序
  缺陷）；PK 点查 SEARCH USING PRIMARY KEY
  (b=? AND a=?)、big id 点查同形、次级索引
  覆盖查询 SEARCH USING COVERING INDEX 且
  结果对；w2 '007' typeof integer、key 序
  3<7；big 全扫 id 0..19999 序、sum
  19,999,000；ov length 和 2,000,040。副本
  上真 sqlite 插入重复 PK/NULL PK 均被拒
  （UNIQUE/NOT NULL constraint failed 点名
  列）、新行插入与 PK 删除后 integrity 仍
  ok（文件可被 sqlite 继续写）。
- 不声称 lion 合并门槛满足：仍缺虚拟表
  本体、真实 opencode.db 全表导入/导出
  差分、FTS 真实语料同序；本阶段只是写者
  补齐 WITHOUT ROWID 这一文件形。

defgraph 复测（REPORT phase56 节）：large/DAG
文件逐字不变，meta 0.0075 / 全行批量
0.0153 / 单查 0.0148s（6 轮首轮不计中位，
phase55 0.0072/0.0159/0.0139，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、
热约 0.00020s，meta 冷约 0.0006、热约
0.00017s。无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase56 28/28 ok。
- phase19-55 基线 1479 ok 全过，加 phase56
  共 1507 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text
  格），存量导入已接线；原生写者现可导出
  duck 快照为带声明类型、索引与 WITHOUT
  ROWID 表的 sqlite 文件。仍缺虚拟表本体、
  真实 opencode.db 全表导入/导出差分、FTS
  真实语料同序、写者产约束（唯一索引与
  WOR PK 之外：rowid 表 PK/FK/CHECK/
  NOT NULL/DEFAULT）、部分/表达式索引、
  DESC/COLLATE 索引与 key 序。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第五十七阶段（2026-12-24，写者约束 PK/FK/CHECK/NOT NULL/DEFAULT）

自选二选一：A) 写者约束 PK/FK/CHECK/NOT NULL/
DEFAULT；B) FTS 同序合成扩。选 A：phase56 文档
明记写者约束是同库互读方向剩余缺口，FTS 合成
同序已在 phase20/22 覆盖、边际收益低。只合成
数据，无 duck 格式变更（DUCKDB7），未动
duck_db.ml（与 defgraph bench 副本逐字相同 cmp
核实）。

### 机制（lib/sqlite_file.ml）

- write_options 新增 wo_constraints（表 ->
  write_table_constraints：wtc_primary_key /
  wtc_not_null / wtc_defaults / wtc_checks /
  wtc_foreign_keys）；write_report 新增
  wr_constraints（约束子句计数：PK 一、NOT NULL/
  DEFAULT 每列一、CHECK/FK 每条一）。无此选项时
  输出不变（phase55 逐字相同测试仍过；phase55/56
  全记录字面量补了新字段，计数不变）。
- rowid 表 PK：单列且声明类型恰为 INTEGER 时
  别名 rowid（列定义带 PRIMARY KEY、记录槽
  NULL、无 autoindex）：NULL 值按行序自动赋值
  max(rowid)+1（空表首行 1），非整数值（亲和后
  仍 real/text/blob）按 datatype mismatch 拒绝，
  重复拒绝；次级索引与 CHECK/NOT NULL/FK 一律
  用有效值（别名列 = rowid），索引后缀为真实
  rowid。rowid 键改有符号 varint（负值与
  >=2^56 走 9 字节形，叶/内页分隔键同式）。
  其余 PK（复合或非 INTEGER 单列）产真
  sqlite_autoindex_<表>_1 btree（schema sql
  NULL，记录 = 键列 + rowid）；照 sqlite 历史
  怪癖，NULL 键分量允许且永不冲突，除非该列
  另声明 NOT NULL。唯一性按亲和后存储值判。
- NOT NULL 进列定义、逐行校验有效值。DEFAULT
  只产字面量形（NULL/整数/real/text/blob/
  TRUE/FALSE/CURRENT_TIME/DATE/TIMESTAMP），
  只塑形未来插入、不改快照行；非有限 real、
  含 NUL 或非法 UTF-8 的 text 字面量拒绝。
- CHECK：有界表达式 AST（列/字面量、NOT/AND/
  OR、比较含 IS/IS NOT、IS [NOT] NULL、BETWEEN/
  IN/LIKE 及否定形、算术 + - * / % 与一元负、
  abs/length/lower/upper/typeof/coalesce/
  ifnull/nullif），全括号渲染进 CREATE TABLE
  （可带 CONSTRAINT 名），逐行按 sqlite 语义
  求值校验：三值逻辑只拒 false、NULL 放行；
  比较亲和规则（数值亲和压过文本、文本亲和只
  对无亲和操作数）、BETWEEN/IN 左亲和、nullif
  无亲和、文本/Blob 前缀数值解析（'1abc'+0=1、
  'abc' 布尔为假）、整数溢出升 real、除零与
  模零为 NULL、LIKE %/_ ASCII 不分大小写且
  Blob 操作数恒假、abs(最小整数) 求值错误
  拒绝。浮点转文本按 %!.15g 形（length/lower/
  LIKE/文本亲和用，15 位末位 tie 可能与
  sqlite 精确渲染差一位，明记为界）。
- FK：表级 FOREIGN KEY 子句，MATCH SIMPLE
  only，ON DELETE/UPDATE 五种动作（NO ACTION
  省略渲染）；引用列省略 = 父表 PK。行校验同
  foreign_key_check：子行任一分量 NULL 放行，
  否则元组经父列亲和转换（INTEGER 父 '007'
  命中 7、TEXT 父整数 7 命中 '7'）后须存在于
  父键。父列必须是父 PK（rowid/WOR/别名）或
  已声明唯一索引（集合相等、序可不同），否则
  拒绝（sqlite 本体建表放行、写入才报 foreign
  key mismatch，导出拒绝更诚实）；引用未知
  表/列、列数不符同样拒绝（sqlite 本体允许
  悬空引用，本界不产）。自引用、引用 WOR
  父表、复合 FK 均可。DEFERRABLE、MATCH
  FULL/PARTIAL、AUTOINCREMENT、列 UNIQUE
  （用唯一索引）、表达式 DEFAULT、生成列
  不产。约束文本含读者保留短语（without
  rowid / create virtual table 字面量、非别名
  列定义同时含 integer 与 primary key）拒绝，
  保证导出文件能被原生读者读回。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- OCaml 侧：别名自动赋值序（10/NULL/'007'/
  -5/NULL -> rowid -5/7/10/11/12）+ 索引有效
  值 + import 往返；复合 PK autoindex 序
  （NULL 先行、NULL 重复放行）；单列 TEXT
  PK+NOT NULL；DEFAULT 八形渲染逐字核；
  CHECK 十五形语义（亲和/NULL 放行/算术/
  IN 空表/除零/LIKE/函数）全过；FK 五形
  （别名父/唯一索引父/复合父/自引用/WOR
  父，含父亲和命中与部分 NULL 放行）；极端
  rowid（Int64 极值/2^56）与 5000 负 id 内页
  序；20000 行别名全序 + 20000 行 autoindex
  全序；29 类拒绝面（声明 13 + 行级 10 +
  FK 6），均不留残文件。
- Python 侧（同形合成文件 8 表 20019 行）：
  integrity_check ok、foreign_key_check 空；
  autoindex sql NULL、极端 rowid 逐行对、big
  count/sum/min/max 对；点查计划 SEARCH USING
  INDEX sqlite_autoindex_p_1 与 SEARCH USING
  INTEGER PRIMARY KEY；foreign_key_list 动作
  对。副本活体：别名 datatype mismatch/重复、
  NOT NULL、命名 CHECK、复合 PK 重复、CHECK
  亲和拒绝均被真 sqlite 拒（错误文案点名）；
  NULL PK 分量再插入放行、整数入 TEXT 列
  typeof text 且 CHECK 放行；省略列插入
  自动赋值 12 + DEFAULT 5、DEFAULT VALUES
  八列值/typeof 对、big 自动赋值 20000；
  FK 开启后违规插入被拒、'008' 亲和命中、
  删父 CASCADE 连带删 int 7 与 text '007'
  两子行、改父 code SET NULL 生效，事后
  integrity/foreign_key_check 仍干净。
- 不声称 lion 合并门槛满足：仍缺虚拟表本体、
  真实 opencode.db 全表导入/导出差分、FTS
  真实语料同序；本阶段只是写者补齐约束这一
  文件形。

defgraph 复测（REPORT phase57 节）：large/DAG
文件逐字不变，meta 0.0073 / 全行批量
0.0143 / 单查 0.0145s（6 轮首轮不计中位，
phase56 0.0075/0.0153/0.0148，差异在噪声，
批量首轮 0.0674 慢轮明记），校验和不变；
DAG 闭包 full 冷约 0.0007、热约 0.00020s，
meta 冷约 0.0006、热约 0.00017s。无回归
（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase57 50/50 ok。
- phase19-56 基线 1507 ok 全过，加 phase57
  共 1557 ok/0 fail（逐个亲跑计数；首跑
  /tmp tmpfs 被历轮测试残留塞满，清本线残留
  后重跑全过，非代码问题）。显式 sqlite
  子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text
  格），存量导入已接线；原生写者现可导出
  duck 快照为带声明类型、索引、WITHOUT
  ROWID 表与 PK/FK/CHECK/NOT NULL/DEFAULT
  约束的 sqlite 文件。仍缺虚拟表本体、真实
  opencode.db 全表导入/导出差分、FTS 真实
  语料同序、部分/表达式索引、DESC/COLLATE
  索引与 key 序、AUTOINCREMENT/DEFERRABLE/
  MATCH FULL 等约束长尾。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第五十八阶段（2026-12-24，写者约束长尾 AUTOINCREMENT/部分索引）

自选约束长尾两件：AUTOINCREMENT 与部分索引
（partial index WHERE 谓词）。只合成数据，无 duck
格式变更（DUCKDB7），未动 duck_db.ml（与
defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- AUTOINCREMENT：write_table_constraints 新增
  wtc_autoincrement。仅单列 INTEGER PRIMARY KEY
  rowid 别名可声明（sqlite 规则）：WITHOUT ROWID、
  复合 PK、无 PK、INT/TEXT/未声明类型 PK 一律
  导出前拒绝、不留残文件；DESC key 本写者不产、
  无此形。列定义渲染 PRIMARY KEY AUTOINCREMENT。
  任一表声明即产一张共享 sqlite_sequence 表
  （schema 条目 + btree，列 name/seq，sql 逐字
  CREATE TABLE sqlite_sequence(name,seq)；schema
  条目排在用户表之后），多张 AUTOINCREMENT 表
  共用一张。每张非空表一行 seq = max(0, 快照
  别名有效值最大值)——真 sqlite 插入同一批行后
  的状态（负 id 时 seq 为 0，亲核）；空表无
  seq 行（与真 sqlite 一致，首次插入取 1）。
  已删行的历史不在快照内、不能抬高 seq，明记
  为界。用户表名 sqlite_sequence 本就被
  sqlite_ 前缀保留名规则拒绝。原生读者把
  sqlite_sequence 当普通表读回（name/seq 列、
  行序），import_to_duck 按 sqlite 内部表跳过
  并记入 ir_skipped，往返不崩。报告口径：
  wr_constraints 每张 AUTOINCREMENT 表计一；
  wr_tables/wr_rows 只计用户表，不含
  sqlite_sequence。
- 部分索引：write_index 新增 wi_where（可选
  谓词，复用 CHECK 有界表达式 AST 与 sqlite
  三值求值器；AST 无子查询形，与 sqlite 禁
  子查询谓词一致）。CREATE [UNIQUE] INDEX
  渲染 WHERE 谓词（全括号）。索引 btree 只含
  谓词为真（非 NULL 非假）的行，唯一部分索引
  只对入选行判重（NULL 键分量仍不冲突）；
  谓词按有效值求值（别名列 = rowid、亲和后
  值、文本布尔规则同 CHECK）。WITHOUT ROWID
  表部分索引 PK 后缀照旧。谓词引用未知列、
  空 coalesce、含读者保留短语（without rowid /
  create virtual table 字面量）与 CHECK 同规则
  拒绝。部分唯一索引不能作 FK 父键（真 sqlite
  报 foreign key mismatch，亲核），FK 父键
  校验同步排除。报告新增 wr_partial_indexes
  （wr_indexes 的子集）。phase55-57 测试的
  write_index/约束字面量补新字段，计数不变。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- OCaml 侧：四表共用一张 sqlite_sequence
  （seq 11/4、空表无行、负 id 表 seq 0）、
  渲染逐字核、读者读回 + import 跳过记账；
  部分索引入选集（唯一/普通、假与 NULL 谓词
  排除）、裸列谓词文本真值、WOR 部分索引 PK
  后缀、20000 行 AUTOINCREMENT seq 19999 +
  部分索引恰入选奇数 id 10000 行全序；12 类
  拒绝面（AUTOINCREMENT 7：INT/TEXT/未声明/
  无 PK/复合/WOR/sqlite_sequence 名冲突；
  部分索引 5：未知列/保留短语/空 coalesce/
  唯一入选重复/FK 父键部分唯一），均不留
  残文件。
- Python 侧（同形合成文件 7 用户表 + big
  20000 行）：integrity_check ok、
  foreign_key_check 空；seq 行 a=11/b=3/n=0/
  big=19999、空表 e 无行。活体：删 a 最大行
  11 后新插入取 12 不复用、显式插入 100 后
  自动取 101（seq 跟进）、空表 e 首次插入
  取 1、负 id 表 n 自动取 1、b 自动取 4；
  部分索引 EXPLAIN QUERY PLAN 命中 SEARCH t
  USING INDEX t_ux 与 WOR 覆盖索引 w_x；
  唯一部分索引入选重复被真 sqlite 拒
  （UNIQUE constraint failed: t.a）、未入选
  （flag=0/NULL）重复放行；big 部分索引
  INDEXED BY 计数 10000；事后 integrity_check
  仍 ok。
- 不声称 lion 合并门槛满足：仍缺虚拟表本体、
  真实 opencode.db 全表导入/导出差分、FTS
  真实语料同序；本阶段只是写者补齐约束长尾
  两件。

defgraph 复测（REPORT phase58 节）：large/DAG
文件逐字不变，meta 0.0074 / 全行批量
0.0161 / 单查 0.0145s（6 轮首轮不计中位，
phase57 0.0073/0.0143/0.0145，差异在噪声，
批量第二轮 0.0463 慢轮明记），校验和不变；
DAG 闭包 full 冷约 0.0007、热约 0.00020s，
meta 冷约 0.0006、热约 0.00017s。无回归
（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase58 27/27 ok。
- phase19-57 基线 1557 ok 全过，加 phase58
  共 1584 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text
  格），存量导入已接线；原生写者现可导出
  duck 快照为带声明类型、普通/唯一/部分
  索引、WITHOUT ROWID 表与 PK/FK/CHECK/
  NOT NULL/DEFAULT/AUTOINCREMENT 约束的
  sqlite 文件。仍缺虚拟表本体、真实
  opencode.db 全表导入/导出差分、FTS 真实
  语料同序、表达式/DESC/COLLATE 索引与
  key 序、DEFERRABLE/MATCH FULL 等约束
  长尾。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第五十九阶段（2026-12-24，写者 DESC/COLLATE 索引序）

自选 B：原生 sqlite 写者产 DESC 与 COLLATE
（BINARY/NOCASE/RTRIM）键序。只合成数据，无 duck
格式变更（DUCKDB7），未动 duck_db.ml（与
defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 新增 write_key_order（wko_desc + wko_collate）与
  三处平行声明：write_index.wi_order、
  write_table_constraints.wtc_primary_key_order、
  write_options.wo_without_rowid_order。空列表 =
  全 ASC BINARY，旧输出逐字不变；非空须与键列
  等长，否则导出前拒绝、不留残文件。报告新增
  wr_key_order_parts（DESC 或非 BINARY 的键部
  计数）。phase55-58 测试字面量补新字段，计数
  不变。
- 排序：索引/主键 btree 按声明序排。DESC 翻转
  整部比较（NULL 在 DESC 下排最后）；NOCASE 只
  折 ASCII A-Z；RTRIM 忽略尾随 U+0020 空格；
  collation 只作用于 TEXT/TEXT 比较，其余存储类
  保持 record 秩序（NULL < 数值 < TEXT < BLOB）。
  唯一判定按 collation 等值（NOCASE 下 'A'='a'、
  RTRIM 下 'a'='a  ' 均冲突），NULL 分量仍不
  冲突（rowid 唯一索引/主键历史怪癖不变）。
  WITHOUT ROWID 二级索引的 PK 后缀带 PK 自身
  序（真 sqlite 同形，亲核 ties 序）。
- 渲染："col" COLLATE NOCASE DESC（COLLATE 在
  DESC 前，sqlite 语法序）。单列 INTEGER PRIMARY
  KEY 带 DESC 不是 rowid 别名（sqlite 怪癖）：
  渲染列级 INTEGER [COLLATE x] PRIMARY KEY DESC
  + 真 autoindex，NULL 允许多行、插入不自动
  赋值；原生读者本就把含 desc 的 integer pk
  判为非别名，往返一致。别名上单独 COLLATE
  无意义，拒绝而非静默丢弃；AUTOINCREMENT 带
  任何非默认键序拒绝。
- FK 父键带非 BINARY collation 一律拒绝：列
  collation 为 BINARY 时真 sqlite 本人报 foreign
  key mismatch（3.45.1 亲核，唯一索引/WOR PK/
  rowid PK 三形皆然），导出即坏文件，故不产；
  DESC 父键正常（活体 FK 强制亲核）。本写者
  不产列级 COLLATE、表达式索引，仍为界。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- OCaml 侧：NOCASE/DESC/RTRIM/复合 desc+nocase
  索引序、WOR nocase-desc PK 序与二级后缀序、
  rowid 复合 PK autoindex 序、INTEGER PK DESC
  非别名（rowid 独立、双 NULL、autoindex 序）、
  20000 行 DESC 唯一索引全降序；13 类拒绝面
  （三处序长不符、无 PK 序、AUTOINCREMENT+DESC、
  别名 COLLATE、唯一 nocase/rtrim 重复、WOR PK
  nocase 重复、INTEGER PK DESC 重复、FK 父键
  nocase 唯一索引/WOR PK），均不留残文件；
  DESC FK 父键接受。
- Python 侧（同形合成文件 6 用户表 + big 20000
  行）：integrity_check ok、foreign_key_check
  空；nocase 索引扫描序与 WHERE x='APPLE'
  COLLATE NOCASE 计划 SEARCH ... USING COVERING
  INDEX、唯一 nocase 活体拒绝；DESC 索引序
  3/2/1/NULL 与 ORDER BY n DESC 计划 SCAN USING
  COVERING INDEX；WOR 表序 e/d/C/B/a（ORDER BY
  a COLLATE NOCASE DESC 计划 SCAN w；裸扫描被
  覆盖索引 w_b 接管是 sqlite 计划选择、非文件
  序错，删 w_b 后裸扫描同序亲核）、二级后缀
  ties e/d/B、WOR PK nocase 活体拒绝 'b'；
  INTEGER PK DESC 插入不赋值 id（NULL）、重复
  5 拒绝；DESC 父键 FK 活体强制（3 放行、
  99 拒绝）；big DESC 索引首三 19999/19998/
  19997；事后 integrity_check 仍 ok。
- 不声称 lion 合并门槛满足：仍缺虚拟表本体、
  真实 opencode.db 全表导入/导出差分、FTS
  真实语料同序；本阶段只是写者补齐键序。

defgraph 复测（REPORT phase59 节）：large/DAG
文件逐字不变，meta 0.0072 / 全行批量
0.0143 / 单查 0.0144s（6 轮首轮不计中位，
phase58 0.0074/0.0161/0.0145，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0006、热约 0.00017s。
无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase59 28/28 ok。
- phase19-58 基线 1584 ok 全过，加 phase59
  共 1612 ok/0 fail（逐个亲跑计数；首轮计数
  解析漏 phase 前缀行、且 /tmp tmpfs 被历轮
  测试残留塞满，清本线残留后重跑 phase54-59
  全过，非代码问题）。显式 sqlite 子集
  （OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text
  格），存量导入已接线；原生写者现可导出
  duck 快照为带声明类型、普通/唯一/部分/
  DESC/COLLATE 序索引、WITHOUT ROWID 表
  （含 PK 键序）与 PK/FK/CHECK/NOT NULL/
  DEFAULT/AUTOINCREMENT 约束的 sqlite 文件。
  仍缺虚拟表本体、真实 opencode.db 全表
  导入/导出差分、FTS 真实语料同序、表达式
  索引、列级 COLLATE/UNIQUE、DEFERRABLE/
  MATCH FULL 等约束长尾。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第六十阶段（2026-12-24，写者表达式索引）

自选二选一：A) FTS 同序合成扩；B) 表达式索引。
选 B：写者剩余缺口明记在案、复用 CHECK AST 求值
即可全合成差分覆盖，FTS 合成同序已在 phase20/22
覆盖、边际收益低。只合成数据，无 duck 格式变更
（DUCKDB7），未动 duck_db.ml（与 defgraph bench
副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 新增 write_index_key（Wik_column / Wik_expr）与
  write_index.wi_keys：显式键部列表，列与表达式可
  混排；wi_columns 保留为纯列简写，两者同给拒绝。
  报告新增 wr_expression_indexes（至少一个表达式
  键部的索引数）与 wr_expression_parts（表达式
  键部总数）。phase55-59 测试字面量补 wi_keys=[]，
  计数不变，旧输出逐字不变。
- btree 键 = 表达式求值（复用 CHECK AST 与 sqlite
  求值器：有效行值、列亲和已施加、别名列 = rowid、
  三值/亲和/文本数值解析同 CHECK）+ 后缀：rowid
  表为 rowid，WITHOUT ROWID 表为未以纯列键部出现
  的 PK 列（带 PK 自身序）。裸列表达式 ((x)) 按
  sqlite 存储形计作该列（index_xinfo 显示列而非
  表达式，亲核），后缀据此扣减。渲染
  (expr) [COLLATE x] [DESC]，故 wi_order（phase59
  DESC/COLLATE）与 wi_where（phase58 部分谓词）
  直接组合：唯一表达式索引按求值 + collation 判
  重、NULL 结果永不冲突，部分唯一只判入选行。
- 常量表达式允许（sqlite 允许 (1) 索引，亲核）；
  rowid 不是列引用（除非真有同名列，与 sqlite
  一致）。表达式唯一索引不能作 FK 父键（真
  sqlite 报 foreign key mismatch，亲核），FK 父键
  校验只认全纯列键表（裸列表达式计纯列、可作
  父键）。求值错误（如 abs(最小整数)，真 sqlite
  建索引报 integer overflow）拒绝导出。
- 拒绝面：wi_columns 与 wi_keys 同给、无键部、
  未知纯列/表达式列、rowid 引用、空 coalesce、
  保留短语字面量、wi_order 长度不符、唯一求值
  重复（含部分入选重复）、非有限 real 字面量、
  abs 最小整数求值错误、FK 父键表达式唯一，
  均不留残文件。AST 之外函数（substr/cast/case
  等）、列级 COLLATE/UNIQUE、DEFERRABLE/MATCH
  FULL 仍不产，明记为界。

### 差分验证（合成，Python sqlite3 3.45.1 真值）

- OCaml 侧：lower(x) 序（NULL 先行、同值 rowid
  序）、混合 (y+10) DESC + x NOCASE、length(x)+x、
  常量 (1)、裸列 ((x))、唯一 lower 双 NULL 放行、
  部分唯一 lower 只含谓词真行、coalesce 算术
  NULL 传播、声明亲和喂表达式（'007'->7 后 +1=8、
  'x'+1=1）、别名有效值喂表达式（id+1 后缀真实
  rowid）、WOR 三后缀形（表达式全 PK 后缀、混合
  余一列、裸列扣减）、渲染逐字核、20000 行唯一
  DESC (n*2) 全序、13 类拒绝面。
- Python 侧（同形合成文件 9 表 + big 20000 行）：
  integrity_check ok、foreign_key_check 空；
  index_xinfo 后缀形逐项对（表达式 cid=-2 + rowid
  -1、WOR 全 PK/余一列、裸列显示列 cid）；
  lower(x)='apple'、y+10=13、id+1=12 三计划均
  SEARCH USING INDEX (<expr>=?) 且结果对；索引
  扫描序与 OCaml 侧一致；big DESC 首三
  39998/39996/39994。副本活体：唯一 lower 重复
  拒、NULL 再插入放行、部分唯一入选重复拒、
  未入选（flag=0/NULL）放行、裸列父键 FK 强制
  （B 放行、Z 拒）、裸列唯一重复拒、唯一表达式
  big 重复拒、新行 lower 索引维护可查；事后
  integrity/foreign_key_check 仍干净。
- 不声称 lion 合并门槛满足：仍缺虚拟表本体、
  真实 opencode.db 全表导入/导出差分、FTS 真实
  语料同序；本阶段只是写者补齐表达式索引。

defgraph 复测（REPORT phase60 节）：large/DAG
文件逐字不变，meta 0.0074 / 全行批量
0.0144 / 单查 0.0145s（6 轮首轮不计中位，
phase59 0.0072/0.0143/0.0144，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0005、热约 0.00017s
（首跑 full 冷 0.0120 慢轮明记）。无回归
（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase60 29/29 ok。
- phase19-59 基线 1612 ok 全过，加 phase60
  共 1641 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text
  格），存量导入已接线；原生写者现可导出
  duck 快照为带声明类型、普通/唯一/部分/
  表达式/DESC/COLLATE 序索引、WITHOUT ROWID
  表（含 PK 键序）与 PK/FK/CHECK/NOT NULL/
  DEFAULT/AUTOINCREMENT 约束的 sqlite 文件。
  仍缺虚拟表本体、真实 opencode.db 全表
  导入/导出差分、FTS 真实语料同序、列级
  COLLATE/UNIQUE、DEFERRABLE/MATCH FULL
  等约束长尾、AST 外表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第六十一阶段（2026-12-24，FTS NEAR/^/列集/列组同序扩）

自选二选一：A) FTS 同序合成扩；B) 虚拟表影子表
导入扩。选 A：duck FTS 语法面尚缺 NEAR、^ 锚点、
列集、列组四形（phase22 明记为显式错误），是
FTS 同序合并门槛的直接缺口，且可全合成差分覆盖；
影子表导入需解 FTS5 segment 格式、边际收益低。
只合成数据，无 duck 格式变更（DUCKDB7），未动
duck_db.ml（与 defgraph bench 副本逐字相同 cmp
核实）。

### 机制（lib/session_search.ml）

- 解析：NEAR(a b, N) 组（默认距离 10，操作数为
  词/前缀/短语，上限 16 个、距离上限 1000000，
  超限显式错误——真 FTS5 对超大距离静默溢出返
  空，明记为界）；^ 初始词锚点（词/前缀/短语，
  列过滤后亦可，引号内 ^ 是普通分隔符，与 FTS5
  一致，phase22 的显式错误改为同序）；列集
  {title summary}:... 与列组 title:(...) /
  {title summary}:(...)，组内再套列过滤与外层
  取交集（亲核 title:(summary:x) 匹配空集）。
  裸 NEAR 不跟 ( 是普通词 near（亲核），小写
  near( 显式错误（FTS5 语法错误）。叶的列约束
  由单列扩为列集，新增锚点标志；scan 与 index
  两路共用区间模型（fts_leaf_intervals /
  idx_leaf_intervals），锚点只留初始出现。
- 计分（逐项亲核 sqlite3 3.45.1 FTS5 bm25）：
  锚点叶 df/tf 只计初始出现；NEAR 操作数 df
  为其自身 df，tf 只计参与某个距离内选集的
  出现（同一出现可供多个操作数，NEAR(a a, 0)
  单 a 即匹配、tf 双计）。距离定义亲核为
  max start - min end - 1 <= N（极端区间之间
  的词数，中间操作数的词计入；三操作数与
  短语操作数、重叠区间均亲核）。参与判定以
  最小 end 区间为锚做窗口检查，scan/index
  同一函数 fts_near_participation。
- 拒绝面：NEAR 空组/操作数内 OR/列过滤/^/
  嵌套 NEAR、负/小数/超限距离、操作数超 16、
  小写 near(、^(、^NEAR、空列集、未知列、列集
  后缺冒号、空列组，均显式错误。sqlite app
  dispatch 仍只认 AND/OR/NOT/引号/* 为 raw
  MATCH，裸 NEAR/^/列集在 sqlite 侧走 plain
  fallback——既有偏差不变，差分查询带 OR 等
  标记走 raw；duck 侧无标记形另测集合与
  scan/index 一致。

### 差分验证（合成，20 会话语料）

- 新增 test_duck_phase61 92/92 ok：36 条差分
  查询（NEAR 距离 0/1/2/默认10/1000000、三
  操作数、短语/前缀/同词操作数、列限定 NEAR、
  AND/NOT 下 NEAR、near 作词、^ 词/短语/前缀/
  列限定/列集、引号内 ^、列集、列组、嵌套交集
  空集、重复列去重）会话序与每会话匹配序与
  sqlite FTS5 逐字一致且非空，scan 路逐条同序；
  4 条 duck-only 无标记形集合与 scan 一致；
  16 类拒绝面显式错误。语料标题/消息长度垫开
  避免同长同 tf 精确同分（同分时 sqlite 按
  rowid、duck 按 updated，phase22 既有口径）。
- phase22 原 6 条 unsupported（NEAR/裸 NEAR/^/
  引号内 ^/列集/列组）转差分查询，计数不变
  56/56。
- 不声称 lion 合并门槛满足：仍缺虚拟表本体、
  真实 opencode.db 全表导入/导出差分、FTS 真实
  语料同序；本阶段只是 FTS 标准语法面补齐
  NEAR/^/列集/列组并合成同序。

defgraph 复测（REPORT phase61 节）：large/DAG
文件逐字不变，meta 0.0086 / 全行批量
0.0145 / 单查 0.0148s（6 轮首轮不计中位，
phase60 0.0074/0.0144/0.0145，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0006、热约 0.00018s。
无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase61 92/92 ok。
- phase19-60 基线 1641 ok 全过，加 phase61
  共 1733 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者
  覆盖 rowid/WOR、UTF-8/UTF-16、WAL、
  overflow、生成列 STORED、FLOAT（Text
  格），存量导入已接线；原生写者现可导出
  duck 快照为带声明类型、普通/唯一/部分/
  表达式/DESC/COLLATE 序索引、WITHOUT ROWID
  表（含 PK 键序）与 PK/FK/CHECK/NOT NULL/
  DEFAULT/AUTOINCREMENT 约束的 sqlite 文件；
  duck FTS 标准语法面现含短语/前缀/布尔/
  列过滤/NEAR/^/列集/列组并合成同序。仍缺
  虚拟表本体、真实 opencode.db 全表导入/
  导出差分、FTS 真实语料同序、列级
  COLLATE/UNIQUE、DEFERRABLE/MATCH FULL
  等约束长尾、AST 外表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在
  显式 --db sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久
  未验；逐次 fsync 耐久口径差为已定性
  不降级项；稀疏散布 gap >1MiB 超稀疏与
  前两探针随机读未消（phase51 边界）。

## 第六十二阶段（2026-12-24，写者 MATCH FULL + DEFERRABLE 外键）

自选二选一：A) 虚拟表影子表导入扩；B) DEFERRABLE /
MATCH FULL。选 B：phase57 明记的约束长尾、合成差分
可全钉死；A 的 FTS5 segment 格式边际低，rtree 影子
表导入也只是普通表搬运、无新语义。只合成数据，无
duck 格式变更（DUCKDB7），未动 duck_db.ml（与
defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- write_foreign_key 新增 wfk_match（Simple/Full）与
  wfk_deferrable（Not_deferrable / Deferrable /
  Initially_immediate / Initially_deferred）。默认
  两形渲染为空，phase57-61 输出逐字不变（四处旧测
  试 fk 构造补默认字段，计数不变）。渲染顺序 ON
  DELETE、ON UPDATE、MATCH FULL、DEFERRABLE 子句
  ——sqlite 语法要求 DEFERRABLE 在 MATCH 之后，反序
  是语法错误（3.45.1 亲核）。报告新增
  wr_match_full_fks / wr_deferrable_fks 两计数。
- DEFERRABLE 是 sqlite 活体语义：INITIALLY DEFERRED
  违规只在 COMMIT 时报、失败的 COMMIT 事务仍开着可
  修后重交；INITIALLY IMMEDIATE 与裸 DEFERRABLE 语
  义相同、语句时报，但可被 PRAGMA
  defer_foreign_keys 按事务推迟（该 pragma 对
  NOT DEFERRABLE 也同样推迟，亲核）；RESTRICT 动作
  即使声明 deferred 仍立即执行；CASCADE/SET NULL
  动作在语句时执行、不随约束推迟。快照校验不因
  deferrable 放松：导出状态本身必须满足外键，
  deferred 快照违规照样拒绝、无残文件。
- MATCH FULL 是反例，亲核发现须明记：sqlite 解析
  任意 MATCH 名（FULL/PARTIAL/未知名字都收）但一律
  按 MATCH SIMPLE 执行——部分 NULL 子行在
  foreign_keys=ON 下照样插入、foreign_key_check
  也不报（3.45.1）。写者仍按标准语义校验 MATCH
  FULL：全 NULL 过、全非 NULL 须有父行、部分 NULL
  点名拒绝（即使父表有同形 NULL 分量键行也拒），
  使导出快照比 sqlite 要求更严、将来若强制 FULL
  仍有效；但导出文件经 sqlite 后续写入只受 SIMPLE
  约束、FULL 规则不被 sqlite 执行，此界不掩盖。
  MATCH PARTIAL 不产（无 sqlite 执行语义可镜像、
  也不自创快照规则），显式 NOT DEFERRABLE 文本
  不产（默认不渲染）。

### 差分验证（合成，Python sqlite3 3.45.1）

- 新增 test_duck_phase62 28/28 ok：13 表形状（单列/
  复合/唯一索引父键/自引用/WITHOUT ROWID 父键、
  MATCH FULL 父亲和性匹配 '003'→3、SIMPLE 部分
  NULL 对照）渲染精确串、报告计数、原生读者 13 表
  回读；9 类拒绝面点名且无残文件（FULL 部分 NULL
  两向、与 NULL 父行同形、FULL 无父行、FULL+
  deferred 部分 NULL、三种 deferrable 快照违规、
  单列 FULL 无父行）；4 类接受对照。
- 导出文件差分 21/21：integrity_check ok、
  foreign_key_check 空、schema 文本与
  foreign_key_list 动作对；deferred 子先父后事务
  提交过、违规在 COMMIT 报且事务可修后重交；
  immediate/裸 DEFERRABLE 语句时拒、pragma 推迟后
  COMMIT 拒、pragma 对 NOT DEFERRABLE 同样推迟；
  RESTRICT 即使 deferred 仍立即拒；deferred 父行
  删后同事务重插提交过；MATCH FULL 下 ON DELETE
  SET NULL 全分量置 NULL；sqlite 对 FULL 部分 NULL
  不执行（插入过、fk_check 空）而无父行仍拒——与
  写者更严口径的差异如实钉在差分里；WOR 父键
  MATCH FULL immediate 无父行拒、pragma 推迟后
  子先父后提交过。
- 不声称 lion 合并门槛满足：仍缺虚拟表本体、真实
  opencode.db 全表导入/导出差分、FTS 真实语料同
  序；本阶段只是约束长尾收 DEFERRABLE/MATCH
  FULL 两形。

defgraph 复测（REPORT phase62 节）：large/DAG
文件逐字不变，meta 0.0075 / 全行批量
0.0149 / 单查 0.0151s（6 轮首轮不计中位，
phase61 0.0086/0.0145/0.0148，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0006、热约 0.00017s。
无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase62 28/28 ok。
- phase19-61 基线 1733 ok 全过，加 phase62
  共 1761 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格），存量导入已接线；
  原生写者现可导出 duck 快照为带声明类型、普通/
  唯一/部分/表达式/DESC/COLLATE 序索引、WITHOUT
  ROWID 表（含 PK 键序）与 PK/FK（含 MATCH FULL、
  DEFERRABLE 三形）/CHECK/NOT NULL/DEFAULT/
  AUTOINCREMENT 约束的 sqlite 文件；duck FTS 标准
  语法面现含短语/前缀/布尔/列过滤/NEAR/^/列集/
  列组并合成同序。仍缺虚拟表本体、真实
  opencode.db 全表导入/导出差分、FTS 真实语料同
  序、列级 COLLATE/UNIQUE、MATCH PARTIAL、AST
  外表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第六十三阶段（2026-12-24，虚拟表影子导入：FTS5 contentful 影子重建）

phase62 选 B 时留下的 A：`import_to_duck` 此前把虚拟表
按名 skip、影子表当普通表逐个导入（docs_data/docs_idx/
docs_content/docs_docsize/docs_config 全进 duck，污染）。
本阶段做影子感知导入。只合成数据，无 duck 格式变更
（DUCKDB7），未动 duck_db.ml（与 defgraph bench 副本
逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- FTS5 声明解析：`USING fts5(...)` 参数分两类——列定义
  （列名，可带 UNINDEXED，sqlite 只认这一个列选项）与
  name=value 选项（tokenize=/content=/content_rowid=/
  prefix=/columnsize=/detail= 等）。裸列名 content/
  tokenize（无 =）是列不是选项；引号列名（"full title"、
  [body text]、`tag=x`）按引号解析，`tag=x` 不误作选项。
  重复列、保留名 rowid/docid、未知列选项、空参、
  重复 content= 一律判声明不可解析。
- contentful 重建：无 content= 选项且存在
  `<name>_content` 影子、其列形恰为 id（INTEGER
  PRIMARY KEY 别名）+ c0..cN-1 与 N 个声明列对齐时，
  从 _content 重建逻辑表导入 duck：表名=虚拟表名，
  列名=声明列名（含 UNINDEXED 列），行按 id（=rowid）
  序、值经 duck_cell_of_value 转换（FLOAT 照旧落
  "%.17g" Text 并计 ir_float_cells，BLOB 字节原样，
  NULL 原样，整数原样）；rowid 值本身不存（与普通表
  导入同口径，只保序）。影子集（_data/_idx/_content/
  _docsize/_config 中实际存在的，columnsize=0 时无
  _docsize）不再逐个导入，记入报告新增字段
  ir_shadow_tables（schema 序）；旧字段语义不变。
  重建的是逻辑行、不是 FTS 索引本体：MATCH/bm25 状态
  不带过来，duck 侧 FTS 仍走自有索引面。
- 诚实界（跳过点名、影子不丢）：contentless
  （content=''，无 _content，列值本就不存）、external
  content（content=<表>，逻辑行在外表、外表本身照常
  导入）、rtree 及其它 module、声明不可解析、
  _content 缺失或列形/列数对不上——虚拟表按名 skip
  并在 ir_skipped 写明原因，其影子表照常当普通表
  导入（出现在 ir_imported，不进 ir_shadow_tables），
  数据不静默丢弃，代价是这类影子仍占 duck 表。
  普通用户表恰好叫 `<x>_content` 而无对应虚拟表时
  照常导入、不误吞。虚拟表名与普通表重名在 sqlite
  schema 内不可能共存；duck create_table 失败（界限
  等）沿现有路径整导入报错，不静默错位。
- 存量导入路径不动：sqlite_store.ml 经 with_tables
  走，33 表内虚拟表仍整导入 Error 点名（phase53
  语义）；本阶段只改 import_to_duck 通用导入，两者
  共用的 scan_table_image 对虚拟表的拒绝未改。

### 差分验证（合成，Python sqlite3 3.45.1）

- 新增 test_duck_phase63 17/17 ok：主 fixture 混排
  普通表 + contentful docs（title/body/tag UNINDEXED，
  tokenize+prefix 选项，rowid 3/10/42/43 非连续，
  NULL/整数 123/FLOAT 1.5/BLOB x'00ff10' 逐格对
  `select rowid,* from docs` 真值）+ contentless cl +
  external ext（源表 src 照常导入）+ rtree rt +
  orphan_content 普通表 + 引号列名 "my docs"
  （columnsize=0 无 _docsize）：导入 17 表 schema 序
  精确、跳过 3 表原因点名（contentless/external/
  rtree）、吞影子 9 表记 ir_shadow_tables、
  ir_float_cells=3（plain 2.5 + docs 1.5 + my docs
  2.25，跳过影子无 float 格）；小 fixture 纯
  contentful 重建；同长 patch 声明三形（列数对不上、
  重复列、不可解析）均 skip 点名且影子照常导入、
  docs_content 行数可读。
- 旧期望同步：phase30/52 的 ft 本就是 contentful
  （fts5(content)，裸列名 content），新语义下重建为
  ft 1 行、五影子进 ir_shadow_tables、skipped 相应
  减少；两测试计数不变（24/24、34/34）。
- 不声称 lion 合并门槛满足：仍缺虚拟表本体（重建
  逻辑行不是 FTS 索引，contentless/external/rtree
  本体未读）、真实 opencode.db 全表导入/导出差分、
  FTS 真实语料同序。

defgraph 复测（REPORT phase63 节）：large/DAG
文件逐字不变，meta 0.0075 / 全行批量
0.0159 / 单查 0.0144s（6 轮首轮不计中位，
phase62 0.0075/0.0149/0.0151，差异在噪声），
校验和不变；DAG 闭包 full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0006、热约 0.00017s。
无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase63 17/17 ok。
- phase19-62 基线 1761 ok 全过，加 phase63
  共 1778 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格）、contentful FTS5
  逻辑行影子重建，存量导入已接线；原生写者现可
  导出 duck 快照为带声明类型、普通/唯一/部分/
  表达式/DESC/COLLATE 序索引、WITHOUT ROWID 表
  （含 PK 键序）与 PK/FK（含 MATCH FULL、
  DEFERRABLE 三形）/CHECK/NOT NULL/DEFAULT/
  AUTOINCREMENT 约束的 sqlite 文件；duck FTS 标准
  语法面现含短语/前缀/布尔/列过滤/NEAR/^/列集/
  列组并合成同序。仍缺虚拟表本体（contentless/
  external/rtree 本体与 FTS 索引状态）、真实
  opencode.db 全表导入/导出差分、FTS 真实语料同
  序、列级 COLLATE/UNIQUE、MATCH PARTIAL、AST
  外表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第六十四阶段（2026-12-24，真实形态合成全表差分 + schema 派生写者选项）

自选 A（真实形态合成全表差分）：历阶段明记缺口
「真实 opencode.db 全表导入/导出差分」此前只有
小 fixture 分件验证；B（FTS 同序扩）phase61 已
扩至 NEAR/^/列集/列组，边际低；C（external/
contentless 影子导入）phase63 已定 skip 点名+
影子普通导入口径，本阶段 A 的 fixture 正含
external 形态全表走一遍。做 A 时发现往返断点：
import_to_duck 只带行与列名进 duck，schema（声明
类型/索引/约束）只在源文件 sqlite_master 文本
里，写者选项靠调用方手写——33 表/38 索引手写
不算往返。故本阶段机制是给写者补 schema 派生，
再以真实形态合成库全表差分钉死。只合成数据，
无 duck 格式变更（DUCKDB7），未动 duck_db.ml
（与 defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 新增 `write_options_of_sqlite_file`：tokenizer +
  DDL 解析，从源库 schema 派生 write_options 并
  出报告（sor_tables/indexes/unique/partial/
  foreign_keys/checks/converted_uniques/skipped）。
  覆盖 CREATE TABLE 列声明类型、PRIMARY KEY
  （列级/表级、DESC/COLLATE 键序）、NOT NULL、
  字面 DEFAULT（含负数/true/false/CURRENT_*，
  括号字面）、CHECK 与部分索引/表达式索引共用
  的有界表达式 AST 解析（比较/IS NULL/BETWEEN/
  IN/LIKE/算术/abs/length/lower/upper/typeof/
  coalesce/ifnull/nullif、限定列名）、FOREIGN KEY
  （动作/MATCH SIMPLE/FULL/DEFERRABLE 三形）、
  WITHOUT ROWID、AUTOINCREMENT、CREATE [UNIQUE]
  INDEX（普通/表达式/DESC/COLLATE/部分）。
  单引号表名（FTS5 影子声明形）可读。
- 列级/表级 UNIQUE 无写者形（phase57 界）：转
  具名唯一索引（`<表>_<列>_unique_idx`，防撞名），
  语义同、schema 形不同，记 sor_converted_uniques。
  autoindex（sql NULL）由 PK/转换唯一隐含，不记。
- 诚实界（sor_skipped 点名、不静默丢）：虚拟表/
  视图/触发器、sqlite 内部表、PK 外列级 COLLATE、
  生成列（导出为普通列持导入值，VIRTUAL 为
  NULL）、表达式 DEFAULT、STRICT、MATCH PARTIAL
  及未知 MATCH（外键整条丢弃不弱化）、AST 外
  表达式（子查询/CASE/拼接/其它函数）、指向未
  派生表的索引/外键、解析不了的声明。解析列与
  读者 ti_columns 对不上则整表不派生（写者按
  duck 列名精确键控，防错位）。

### 差分验证（合成，Python sqlite3 3.45.1）

- fixture 由真 sqlite3 CLI 经 Sqlite_store 自身
  schema bootstrap 建（33 表/38 索引/session_v2
  37 列原文）+ session_search Text 布局
  （session_search_document + external FTS5
  porter unicode61 remove_diacritics 2 + 两布局
  触发器，lib/session_search.ml 形），合成行
  FK 一致、含 NULL/非 UTF-8 blob/unicode/长
  JSON/默认值省略列。Compact（contentless）
  布局与 source view/源触发器不在 fixture 内，
  不声称覆盖。
- 新增 test_duck_phase64 35/35 ok：导入 38 表
  （33 + document + 4 影子）行数精确、skip 仅
  session_search external、float 格 2（cost 0.0
  以 integer serial 落 REAL 列，typeof 仍读
  real，导入为 Int 0）；派生 tables 38/indexes
  39（38+转换唯一）/unique 7/partial 5/fk 21/
  checks 0/converted
  session_search_document(source_id)/skipped 仅
  虚拟表+两触发器；导出 wr_tables 38/rows 79/
  pages 115/blob 格 5/indexes 39/affinity 转换
  3（float 格回 real）/WOR 2（影子 idx/config）/
  constraints 233（36 PK+161 NOT NULL+15
  DEFAULT+21 FK）；回读导入 38 表零 skip、float
  格 3、duck 快照逐格相等除 integral-REAL 一格
  （Int 0 → Text "0"）；导出文件再派生零
  skip/零转换（schema 不动点）。
- Python 真值差分（源 vs 导出）：两边
  integrity_check ok、foreign_key_check 空；38
  共同表 573 格逐格比，字节差 0（cast as blob），
  typeof-only 差 19 格全为 blob→text（blob 字节
  恰为合法 UTF-8：blob.data 'hello' 1 格 + FTS
  影子 block/sz/term 18 格，duck Text 字节界）；
  rowid 全表一致（本 fixture 行 rowid 本就连续，
  非连续 rowid 导入不保、alias 列值保）；schema
  PRAGMA 差仅三处：两处 DEFAULT false 渲染
  FALSE（dflt 文本大小写）、document 唯一由
  autoindex 变具名索引；其余 35 表 table_info/
  foreign_key_list/index_list 全等。导出副本删
  影子普通表、重建 external FTS + rebuild 后
  7 条 MATCH（duck/database/AND/OR/title:/短语）
  bm25 同序同分 7/7；活体语义：转换唯一拒重
  source_id、FK CASCADE 删 session 连带删
  message、DEFAULT status/run_count 生效、部分
  索引被查询计划选中。
- small fixture 钉派生边：WOR DESC 键、CHECK
  两形、列 COLLATE/生成列 STORED+VIRTUAL/
  MATCH PARTIAL/STRICT/视图/触发器/AST 外函数
  索引全点名 skip、MATCH FULL+DEFERRABLE
  INITIALLY DEFERRED+AUTOINCREMENT 派生、表达
  式唯一索引 lower(name)、部分索引两形；导出
  回读快照逐格全等，Python 差分 small 五表
  逐格零差、integrity/fk 干净。
- 不声称 lion 合并门槛满足：真实 opencode.db
  本体未碰（合成形态）、虚拟表本体仍缺（导出
  是影子普通表+document，重建 FTS 须外部动作）、
  FTS 真实语料同序未验、blob typeof 界与
  integral-REAL 界如上明记。

defgraph 复测（REPORT phase64 节）：large/DAG
文件逐字不变，meta 0.0074 / 全行批量 0.0152
（首组中位 0.0597 页故障噪声、重跑组中位）/
单查 0.0155s（6 轮首轮不计中位，phase63
0.0075/0.0159/0.0144，差异在噪声），校验和
不变；DAG 闭包 full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0006、热约 0.00017s。
无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase64 35/35 ok。
- phase19-63 基线 1778 ok 全过，加 phase64
  共 1813 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格）、contentful FTS5
  逻辑行影子重建，存量导入已接线；原生写者现可
  导出 duck 快照为带声明类型、普通/唯一/部分/
  表达式/DESC/COLLATE 序索引、WITHOUT ROWID 表
  （含 PK 键序）与 PK/FK（含 MATCH FULL、
  DEFERRABLE 三形）/CHECK/NOT NULL/DEFAULT/
  AUTOINCREMENT 约束的 sqlite 文件，且写者选项
  可由源库 schema 派生（真实形态合成全表往返
  已差分，见本阶段界）；duck FTS 标准语法面现
  含短语/前缀/布尔/列过滤/NEAR/^/列集/列组并
  合成同序。仍缺虚拟表本体（contentless/
  external/rtree 本体与 FTS 索引状态）、真实
  opencode.db 本体差分、FTS 真实语料同序、列级
  COLLATE/UNIQUE 原形、MATCH PARTIAL、AST 外
  表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第六十五阶段（2026-12-24，external-content FTS5 逻辑行重建 + 派生镜像导入计划）

自选 external/contentless 影子导入：phase63 已重建
contentful，phase64 真实形态 fixture 里
session_search 正是 external-content（Text 布局）
却只能 skip、影子当普通表污染 duck，且派生选项
还给影子表派生——导入若吞影子，派生选项会点名
duck 里不存在的表、导出直接被拒。FTS 真实语料
同序扩边际低（phase61 已扩 NEAR/^/列集/列组）；
虚拟表导出重建要写 FTS 索引影子格式，风险与
收益不成比例。故本阶段做 external 逻辑行重建 +
派生与导入共用同一计划，contentless（Compact
布局）文本只在索引里、不可恢复为行，维持点名
skip + document/影子普通导入并以合成 fixture
钉死。只合成数据，无 duck 格式变更（DUCKDB7），
未动 duck_db.ml（与 defgraph bench 副本逐字相同
cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 抽共享 `plan_virtual_tables`：contentful
  （phase63 原语义）与 external 两形重建计划 +
  consumed 影子集，`import_to_duck` 与
  `write_options_of_sqlite_file` 共用。external
  重建：声明列从 content 表同名列读（大小写不
  敏感、UNINDEXED 含、content 多余列只留在
  content 表，content 表本身仍普通导入），按
  content_rowid 列值排序（无 content_rowid 按
  content rowid；重复键保留、稳定序），影子集
  _data/_idx/_docsize/_config 吞掉记
  ir_shadow_tables；external 无 _content 影子，
  普通 `<名>_content` 表不吞（sqlite 在 FTS
  建后保留该名，先建的普通表仍在）。同一
  content 表可被多个 FTS 共用重建。float 格在
  content 与逻辑行各落一份、ir_float_cells
  两处都计。
- 诚实界（点名 skip、影子普通导入、不静默丢）：
  contentless、content 缺失/是 view/虚拟表/
  sqlite 内部表/自身影子/自身、声明列或
  content_rowid 列不在 content 表、content 为
  WITHOUT ROWID 且无 content_rowid、声明列或
  content_rowid 列是 VIRTUAL 生成列（本读者算
  不出值）、重复 content_rowid 选项（声明不可
  解析）。行级再验：content_rowid 值非全整数
  （NULL/文本 sqlite 自身 select 会丢行、浮点
  会截断）或 content 表不可扫，计划降级为点名
  skip、影子回普通导入，不猜。重建是逻辑行不
  是 FTS 索引：索引陈旧（绕过布局触发器直插
  content）时重建取 content 真值，与 MATCH
  当时答复不同，fixture 钉死。
- 派生镜像：consumed 影子不派生并逐个点名
  sor_skipped，重建虚拟表点名「逻辑行普通导入、
  影子吞掉不派生」；跳过虚拟表影子照旧普通
  派生。派生是 schema 级：导入因非整数键降级
  的 external，其影子在 duck 里是普通表、导出
  时无派生类型/约束 plain 写出，不拒。重建
  逻辑表本身无派生选项、导出为普通表，虚拟
  形态不恢复（写者不产虚拟表）。
- phase63/64 旧断言随新语义更新、计数不变：
  phase63 ext 重建（src 2 行逻辑行、影子吞掉）；
  phase64 往返 38 表变 35 表（33 + document +
  session_search 逻辑行）、派生 tables 34、
  导出 wr 35 表/64 行/231 约束/WOR 0、回读
  35 表快照逐格相等除 integral-REAL 一格。

### 差分验证（合成，Python sqlite3 3.45.1）

- 新增 test_duck_phase65 28/28 ok：主 fixture
  （docs_src + 触发器布局 ft_ext、ft_ext2 共用
  content、默认 rowid、重复键、WOR content、
  大小写 content/列名、陈旧索引、compact
  contentless、ft_patch）导入 21 表、仅
  session_search skip、影子吞掉 32、float 格 2，
  各重建行逐格精确；派生 tables 13/indexes 2
  （两转换唯一）/skipped 44 名精确、选项不点名
  consumed 影子与重建表；导出 21 表/索引 2/
  WOR 3，回读 21 表零 skip、快照逐格全等，
  导出 schema 派生干净。bad1/bad2 两 fixture
  钉九种不可重建形（WOR 无 content_rowid、
  content 缺失/view、声明列缺、content_rowid
  列缺、非整数键、VIRTUAL 生成列、自身影子、
  sqlite 内部）点名 skip + 影子普通导入；
  补丁声明重复 content_rowid 点名 skip。
- Python 真值差分（主 fixture 源 vs 导出）：
  两边 integrity_check ok、foreign_key_check
  空；8 张重建表逻辑行与源 `select *` 逐行
  相等除 ft_ext 一格 float typeof（1.5 real→
  text，已知界）；13 张共同普通表 81 格字节差
  0、typeof-only 差 8（docs_src.score float 1 +
  compact 影子 blob→text 7，duck Text 字节界）；
  导出副本删普通 ft_ext、重建 external FTS +
  rebuild 后 7 条 MATCH（duck/database/
  title:duck/compiler/OR/短语/前缀）bm25 同序
  同分 7/7；陈旧索引 beta 源 MATCH 空、重建
  后命中（逻辑行取 content 真值之证）；compact
  源 MATCH duck 两行有分，导出无 session_search
  虚拟表、document + 四影子保留（索引本体未
  恢复，诚实界）。
- phase64 fixture 新语义复跑差分：源 39 表、
  导出 35 表，差仅四影子；session_search 逻辑
  行 6 行与源逐行相等；34 张共同表 525 格字节
  差 0、typeof-only 差 1（blob.data 合法 UTF-8
  blob→text；phase64 原读数 573 格/19 差，影子
  不再往返）；导出副本重建 external FTS +
  rebuild 后 7 条加权 bm25（3.0/2.0/1.5/1.0）
  MATCH 同序同分 7/7。
- 不声称 lion 合并门槛满足：真实 opencode.db
  本体未碰（合成形态）、虚拟表本体仍缺（导出
  是逻辑行普通表 + document，重建 FTS 须外部
  动作；contentless 索引本体未读、文本不可
  恢复）、FTS 真实语料同序未验、float/blob
  typeof 界如上明记。

defgraph 复测（REPORT phase65 节）：large/DAG
文件逐字不变，meta 0.0073 / 全行批量 0.0143 /
单查 0.0140s（6 轮首轮不计中位，phase64
0.0074/0.0152/0.0155，差异在噪声），校验和
不变；DAG 闭包 full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0006、热约 0.00017s。
无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase65 28/28 ok。
- phase19-64 基线 1813 ok 全过，加 phase65
  共 1841 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格）、contentful 与
  external-content FTS5 逻辑行重建（影子吞掉），
  存量导入已接线；原生写者现可导出 duck 快照
  为带声明类型、普通/唯一/部分/表达式/DESC/
  COLLATE 序索引、WITHOUT ROWID 表（含 PK 键
  序）与 PK/FK（含 MATCH FULL、DEFERRABLE
  三形）/CHECK/NOT NULL/DEFAULT/AUTOINCREMENT
  约束的 sqlite 文件，写者选项可由源库 schema
  派生且镜像导入计划（真实形态合成全表往返
  已差分，见本阶段界）；duck FTS 标准语法面现
  含短语/前缀/布尔/列过滤/NEAR/^/列集/列组并
  合成同序。仍缺虚拟表本体（contentless/rtree
  本体与 FTS 索引状态、虚拟表导出重建）、真实
  opencode.db 本体差分、FTS 真实语料同序、列级
  COLLATE/UNIQUE 原形、MATCH PARTIAL、AST 外
  表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第六十六阶段（2026-12-24，FTS5 虚拟表导出重建：合成段 + porter/unicode61）

自选 (A) 虚拟表导出重建 FTS：phase65 把
external-content 逻辑行重建进 duck、派生镜像
导入计划，但导出仍是逻辑行普通表，真 sqlite
打开无 MATCH，虚拟表导出重建是还剩清单里
明记的缺口；(B) 真实语料形态同序扩只是扩
验证既有 duck FTS 排序，边际低。(A) 有强合成
oracle：真 sqlite FTS5 integrity-check 本身
逐词校验分词与索引，MATCH/bm25 同序同分、
导出后 insert/delete/optimize、再导入往返
都可钉死。旗舰形 session_search 是
`tokenize='porter unicode61 remove_diacritics 2'`
external-content，故 porter + unicode61 一并
落地。只合成数据，无 duck 格式变更
（DUCKDB7），未动 duck_db.ml（与 defgraph
bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 写者新选项 `wo_fts5`：每表规格含声明列
  （含 UNINDEXED 标记）、分词器
  （unicode61 remove_diacritics 0/1/2 或
  ascii）、porter 开关、prefix 长度集、
  detail full/column/none、columnsize 开关、
  可选 external content（content 表 +
  可选 content_rowid 列）。导出按 sqlite
  顺序产虚拟表行（rootpage 0，
  CREATE VIRTUAL TABLE ... USING fts5）+
  影子 _data/_idx/（contentful 才有
  _content）/（columnsize=0 时无
  _docsize）/_config（version=4），影子
  计入 wr_tables，wr_fts5_tables 单记。
- 索引为单个合成段（segid 1、level 0）：
  _data 行 1 averages（文档数 + 每列总词数，
  UNINDEXED 计 0，零文档为空 blob）、行 10
  structure（cookie 0、单段、nMerge=叶数；
  无词形为 cookie + 三个零 varint）、段叶
  行 (1<<37)|pgno、_idx 行 (1, 首词, 2*pgno)
  （首叶首词为空 blob，词为 BLOB 存储类）。
  叶内词条前缀压缩（首词全词、后续公共
  前缀长 + 后缀），主词 '0'^token、前缀索引
  词 chr(0x30+len-1)^prefix（字符长、词干
  后取）；doclist 为带符号 varint rowid
  差分（负/巨 rowid 可），detail=full 带
  位置表（列内差分+2、值 1 切列）、column
  只记出现列、none 只记 rowid；_docsize
  每列词数 varint（含 UNINDEXED/NULL 的
  0）。无词文档仍有 docsize 与 averages、
  无段无 _idx。叶在词条间约 4050B 打包、
  永不拆单个词的 doclist：手造 60,013B
  单叶（20,000 文档共词）真 sqlite
  integrity-check/MATCH/短语/bm25/insert/
  delete/optimize 全过，故不实现 sqlite 的
  doclist 拆分与段内页。
- 分词器：unicode61 分类/折叠表由逐码点
  探针（0x20..0x2FFFF 经 fts5vocab，
  rd 0/1/2 三档）生成内嵌（408 词字符
  区间、rd>=1 丢 25 个组合标记、折叠
  run rd0 628/rd1 824/rd2 872，皆单码点
  (lo,hi,delta) 压缩）；>=0x30000 为词
  字符除标签/变体平面 0xE0000..0xE0FFF
  （边界探针）。无效 UTF-8：无效字节/过长
  形/代理为分隔符并按字节重同步，
  >U+10FFFF 的四字节形为词字符（同
  sqlite）；诚实界：无效 5/6 字节序列我方
  为分隔符、sqlite 宽容解码为词字符，
  合法 UTF-8 不受影响。ascii：ASCII 字母
  数字与 >=0x80 字节为词字节，大写折小写，
  下划线分隔。
- porter 按字节实现对齐 sqlite FTS5 porter
  （经典 Porter + logi->log、sses/ies 须
  非空词干、裸 eed->e、yy 计双辅音、长
  <=2 不变、非 ASCII/数字字节作辅音）；
  对 sqlite 3.45.1 差分 1,143,669 个生成
  词 0 不符。
- contentful 导出：逻辑行重编号 1..N，
  _content 存 duck 格（无效 UTF-8 Text 存
  BLOB），Int 格按十进制文本分词、NULL 与
  UNINDEXED 无词。external 导出：索引取
  content 表真值（非逻辑行漂移），声明值
  先过 content 列亲和再按存储值文本形
  分词（同 sqlite rebuild），float 用既有
  sqlite_float_text；显式 content_rowid
  原样保留（含负/巨），默认 rowid 跟随
  导出 content rowid 1..N；content 列
  大小写不敏感查找。
- 写者前置校验点名拒绝：未知/重复 FTS 表、
  零列、规格列与 duck 逻辑列不 exact 匹配、
  remove_diacritics 越界、prefix 越界/重复、
  FTS 表带声明类型/WITHOUT ROWID/约束/
  索引、影子名与 duck 表/其他影子/索引名
  碰撞、external content 表缺失/为自身/
  为另一 FTS 表、声明列或 content_rowid
  列不在 content 表、content 表有 INTEGER
  PRIMARY KEY 别名却用默认 rowid（须点名
  该列）、显式 content_rowid 重复或非整数。
- schema 派生 `dderive_fts5_spec` 产
  wo_fts5（sor_fts5_tables 记数）：支持
  unicode61 rd0/1/2 与 ascii、可选 porter、
  prefix 1..64、detail 三形、columnsize
  0/1、UNINDEXED、contentful 与 external；
  trigram、unicode61 categories/tokenchars/
  separators 参数、未知/重复选项、坏
  prefix/detail/columnsize/tokenizer 点名
  skip 规格（逻辑行普通导出，不静默丢）；
  contentless 维持导入 skip、不派生；
  external 默认 rowid 派生时点名 content
  表 INTEGER PRIMARY KEY 别名；行级检查
  镜像导入降级：显式 content_rowid 重复/
  非整数只 skip 该 FTS 规格点名（phase65
  ft_dup 形），逻辑行普通导出。consumed
  影子仍不派生、sor_skipped 点名；点名
  FTS 表的索引/FK 仍不按普通对象派生。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase64 fixture 导出：源/导出
  integrity_check ok、foreign_key_check
  空、FTS integrity-check 双过；11 条
  MATCH（duck/database/compiler/AND/列
  过滤/短语/前缀/OR/queries/running/
  store OR stores）rowid 与 bm25 分全同，
  加权 bm25 (3.0,2.0,1.5,1.0) 全同；
  session_search rootpage 0 + 四影子
  sqlite 形 SQL。
- phase65 fixture 导出：integrity ok、FK
  空，7 张派生 FTS integrity-check 全过，
  ft_ext/ft_ext2/ft_patch/ft_wor 抽测
  MATCH/bm25 与源全同；两处预期诚实界
  差异：ft_default 默认 rowid 重编号
  （源 10、导出 2）、ft_stale 陈旧索引
  源 MATCH 空、导出按 content 真值重建
  命中 rowid 2。
- phase66 fixture（12 张派生 FTS：porter
  rd2 + UNINDEXED + prefix 2 3、detail
  none/column + columnsize=0、ascii、rd0、
  空表、无词表、external 显式/默认/负巨
  rowid、3000 文档共词、200 文档多脚本
  语料（英/法/德/波兰/中文/希腊/西里尔/
  越南/日/韩/希伯来/阿拉伯/泰/天城文/
  代码形/emoji））：导出 integrity ok、
  FK 空、12 张 FTS integrity-check 全过
  （含语料表，分词精确性 oracle）；
  MATCH/bm25 同序同分 69/69（48 条跨
  形 + 21 条语料，含短语/前缀/NEAR/列
  过滤/中文/变音折叠），加权 bm25 两组
  全同；导出副本 insert/delete/optimize
  后 integrity 再过，共词计数 3000 不变。
- 往返：导出再导入表集相同、影子吞掉、
  duck 快照逐格相等除 ft_compact 影子
  blob 格（已知 Text 字节界）；导出 schema
  再派生得同一 FTS 集。

### 诚实界

- 只产支持子集：contentful/external FTS5；
  unicode61 rd0/1/2 或 ascii；可选 porter；
  prefix 索引；detail 三形；columnsize
  开关；UNINDEXED。不产 contentless 本体、
  rtree/其他虚拟表、trigram、unicode61
  categories/tokenchars/separators、
  contentless_delete、未知选项——派生点名
  skip 规格，逻辑/影子数据不静默丢。
- contentful rowid 重编号 1..N；external
  默认 content rowid 跟随导出 content
  rowid；显式 content_rowid 原样保留。
  重复/非整数显式 content_rowid：写者
  拒绝、派生 skip 规格普通导出，不复现
  sqlite 重复合并为一文档的索引语义。
- automerge/usermerge/crisismerge 配置
  不携带：导出 config 只有 version=4、
  cookie 0、默认合并行为。
- 单合成段、共词 doclist 不拆、无段内页；
  超大叶在 sqlite 3.45.1 验过可读/可合并/
  integrity 干净，但影子字节布局与 sqlite
  自身拆分布局不同（非逐字节相同）。
- unicode 表源自 sqlite 3.45.1 探针；
  冷僻码点在其他 sqlite Unicode 表版本下
  可能不同。无效 5/6 字节 UTF-8 序列
  分歧如上。
- 真实 opencode.db 未碰，只合成 fixture；
  FTS 真实语料同序未验；不声称 lion
  合并门槛满足。

defgraph 复测（REPORT phase66 节）：large/DAG
文件逐字不变（109,996,075B / 3,198,824B，
cmp 核实），meta 0.0074 / 全行批量 0.0163 /
单查 0.0169s（6 轮首轮不计中位，phase65
0.0073/0.0143/0.0140，差异在噪声），校验和
3,060,878 / batch100 297,151 不变；DAG
闭包（changed=24000，n=136，
sum=4,003,320）full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0005、热约
0.00016s。无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase66 16/16 ok（派生
  规格 exact、支持/不支持形、导出影子
  计数、往返快照、手工规格、五类点名
  拒绝）。
- phase19-65 基线 1841 ok 全过，加 phase66
  共 1857 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite）
  10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格）、contentful 与
  external-content FTS5 逻辑行重建（影子吞掉），
  存量导入已接线；原生写者现可导出 duck 快照
  为带声明类型、普通/唯一/部分/表达式/DESC/
  COLLATE 序索引、WITHOUT ROWID 表（含 PK 键
  序）、PK/FK（含 MATCH FULL、DEFERRABLE
  三形）/CHECK/NOT NULL/DEFAULT/AUTOINCREMENT
  约束的 sqlite 文件，并产支持子集 FTS5 虚拟
  表本体 + 影子索引（contentful/external，
  porter/unicode61/ascii、prefix、detail
  三形、columnsize、UNINDEXED；真 sqlite
  MATCH/bm25 同序同分合成差分已钉），写者选项
  可由源库 schema 派生且镜像导入计划（真实
  形态合成全表往返已差分，见本阶段界）；duck
  FTS 标准语法面现含短语/前缀/布尔/列过滤/
  NEAR/^/列集/列组并合成同序。仍缺 contentless/
  rtree 等虚拟表本体、trigram 与 unicode61
  categories/tokenchars/separators 形、真实
  opencode.db 本体差分、FTS 真实语料同序、列级
  COLLATE/UNIQUE 原形、MATCH PARTIAL、AST 外
  表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第六十七阶段（2026-12-24，contentless FTS5 导入重建 + 虚拟表导出）

自选 contentless：它是 session_search Compact
旗舰形，此前导入点名 skip、导出不产，是还剩
清单明记缺口；FTS 真实语料形态同序扩只是扩
验证既有排序，边际低。只合成数据，无 duck
格式变更（DUCKDB7），未动 duck_db.ml（与
defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 导入重建：content='' 且 detail=full、
  columnsize 开时，解 _data 段叶（segid<<37|pgno，
  内页与 contentless_delete 墓碑页忽略，活文档
  以 _docsize rowid 为准）重建逻辑行：每列为
  索引词按位置序空格连接的伪文本（零词列
  NULL）。段叶头高字为 doclist 跨叶拆分的
  重启偏移（[4,restart) 补前叶末条目、
  [restart,首条目) 为同词新 doclist、绝对
  rowid 起；拆分可在条目中途）。主索引词
  '0'^token，prefix 索引词跳过；doclist 奇数
  位置表头为 'delete' 命令条目（删该词该
  文档全部 posting）；事件按 (segid,pgno)
  序应用。contentless_delete 的 _docsize
  origin 段仍存在时只取该段事件（update 旧版
  可仍在旧段），否则取全部（已合并段丢弃
  墓碑 posting）。校验门：每列恢复位置须
  恰为 0..docsize-1，否则整表点名降级
  skip、影子普通导入（不静默错读）。降级形
  点名：detail column/none、columnsize=0、
  prefix 含长度 1（与主索引合并）、未知
  选项、影子缺失/形不符、averages 行缺失/
  坏形、词含空格/NUL（无伪文本形）。
  trigram 等分词器照常重建伪文本，派生时
  点名 skip 规格、逻辑行普通导出。
- 导出本体：写者规格 wf_content 变体
  （contentful/contentless delete 旗标/
  external），contentless 产 content=''
  （旗标时加 contentless_delete=1，_docsize
  带 origin 列、值 1），无 _content 影子，
  行重编号 1..N。派生镜像导入计划（校验
  门在 plan 内，导入与派生同判）：contentless
  规格 wf_pretokenized（伪文本已是索引词、
  porter 词干不二次词干，声明仍带分词器供
  查询侧）且 wf_averages 携带源索引 averages
  blob 原样（delete/update 后 sqlite averages
  仍计死版本，携带保 bm25 同分）。手动规格
  可非 pretokenized 正常分词导出；
  pretokenized/携带 averages 非 contentless
  点名拒绝。contentless_delete 的 structure
  记录带 ff000001 旗标字与长段记录
  （segid/pgnoFirst/pgnoLast/origin/origin/
  0/0/文档数）：缺之 sqlite DELETE 只删
  _docsize、不写墓碑、MATCH 仍命中（探针
  实证后补齐）。
- 旧测试随新语义更新、计数：phase63
  contentless cl 重建伪文本（17→18 ok）、
  phase65 session_search Compact 重建+派生
  导出（28 ok 不变）、phase66 ft_compact
  派生导出、往返快照逐格相等（16 ok 不变）。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase67 fixture（compact porter rd2
  contentless_delete 四列、多事务插入+
  delete+整行 update+同 rowid 重插、负/巨
  rowid、中文/变音；plain contentless
  prefix 2 3 + UNINDEXED + delete 命令；
  6000 文档共词 doclist 跨叶拆分；空表、
  无词表；trigram；detail=column/
  columnsize=0/prefix='1' 三降级形）：
  源/导出 integrity_check ok、FK 空，
  5 张派生 contentless FTS integrity-check
  双过；MATCH 30/30 rowid 映射（重编号）
  同序且 bm25 同分（含短语/前缀/NEAR/^/
  列过滤/布尔/中文，加权 bm25
  (3.0,2.0,1.5,1.0) 同分——averages 携带
  之效，源 averages 计 9 文档、活文档 7）。
- 导出副本 delete/update/insert（compact）、
  delete 命令（plain）、optimize（big）后
  5 张 integrity-check 再过、MATCH 结果
  正确；手动 contentless_delete 规格导出
  integrity 过、DELETE 后 MATCH 不再命中。
- phase65 fixture：session_search Compact
  源/导出 MATCH 'database' rowid 与 bm25
  分全同、integrity-check 双过。
- 往返：导出再导入表集相同、duck 快照
  逐格相等、导出 schema 再派生得同一
  FTS 集；降级形导出为普通逻辑/影子表，
  回程无 skip。

### 诚实界

- 伪文本不是原文：porter 词干/折叠形、
  UNINDEXED 值、NULL/空/纯标点区别、词间
  原始分隔皆不存于 contentless 索引，
  重建不恢复；SELECT contentless 列在真
  sqlite 本就回 NULL。rowid 重编号 1..N
  （duck 不带 rowid）。
- 只重建 detail=full + columnsize 开的
  contentless；detail column/none（位置/
  列不存）、columnsize=0（无校验依据）、
  prefix 长度 1 点名降级，影子不丢。
  update/delete 残留未合并且 origin 段已
  不存在时校验门降级（不猜版本）。
- averages 携带使 bm25 与源同分，但 duck
  行在导入后被改再导出时 averages 不随
  行更新（规格携带的索引状态，手动规格
  默认新算）。automerge 等 config 不携带，
  导出为 sqlite 默认合并行为；单合成段
  影子布局非 sqlite 逐字节相同。
- rtree 等其他虚拟表本体、trigram 与
  unicode61 categories/tokenchars/separators
  导出仍未产（派生点名 skip）。真实
  opencode.db 未碰，只合成 fixture；FTS
  真实语料同序未验；不声称 lion 合并
  门槛满足。

defgraph 复测（REPORT phase67 节）：large/DAG
文件逐字不变（109,996,075B / 3,198,824B，
cmp 核实），meta 0.0075 / 全行批量 0.0150 /
单查 0.0147s（6 轮首轮不计中位，phase66
0.0074/0.0163/0.0169，差异在噪声），校验和
3,060,878 / batch100 297,151 不变；DAG
闭包（changed=24000，n=136，
sum=4,003,320）full 冷约 0.0007、热约
0.00020s，meta 冷约 0.0006、热约
0.00017s。无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase67 19/19 ok（重建
  伪文本 exact、delete/update/delete 命令、
  6000 文档拆分 doclist、三降级形点名、
  派生规格 exact、往返快照、手动规格与
  两类点名拒绝）。
- phase19-66 基线 1858 ok 全过（phase63
  随新语义 +1），加 phase67 共 1877
  ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格）、contentful/
  external-content 逻辑行重建与 contentless
  索引伪文本重建（校验门、影子吞掉），存量
  导入已接线；原生写者现可导出 duck 快照为
  带声明类型、普通/唯一/部分/表达式/DESC/
  COLLATE 序索引、WITHOUT ROWID 表（含 PK
  键序）、PK/FK（含 MATCH FULL、DEFERRABLE
  三形）/CHECK/NOT NULL/DEFAULT/AUTOINCREMENT
  约束的 sqlite 文件，并产支持子集 FTS5
  虚拟表本体 + 影子索引（contentful/
  external/contentless 含 contentless_delete，
  porter/unicode61/ascii、prefix、detail
  三形、columnsize、UNINDEXED；真 sqlite
  MATCH/bm25 同序同分合成差分已钉），写者
  选项可由源库 schema 派生且镜像导入计划
  （真实形态合成全表往返已差分，见本阶段
  界）；duck FTS 标准语法面现含短语/前缀/
  布尔/列过滤/NEAR/^/列集/列组并合成同序。
  仍缺 rtree 等虚拟表本体、contentless
  detail column/none 与 columnsize=0 重建、
  trigram 与 unicode61 categories/tokenchars/
  separators 形、真实 opencode.db 本体差分、
  FTS 真实语料同序、列级 COLLATE/UNIQUE
  原形、MATCH PARTIAL、AST 外表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第六十八阶段（2026-12-24，trigram 分词器同序 + prefix 索引 lead 字节修正）

自选 B 的 trigram：它是还剩清单明记缺口，派生此前
点名 skip、导出不产；FTS 真实语料形态同序扩只是扩
验证既有排序。只合成数据，无 duck 格式变更
（DUCKDB7），未动 duck_db.ml（与 defgraph bench
副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 写者规格新增 Wfts_trigram (case_sensitive,
  remove_diacritics 0/1/2)，可叠 porter（逐个
  trigram 词干，与 sqlite 同）。分词为折叠后字符流
  的重叠 3 字符窗口，分隔符也算字符；大小写折叠
  用 unicode61 rd0 表，remove_diacritics >= 1 时
  组合记号从流中去掉、折叠用 rd2 表（样本字符
  与真 sqlite 逐字核对：trigram rd1 与 unicode61
  rd2 同表、与 rd1 不同）。无效 UTF-8 按 sqlite
  Utf8Read/Utf8Write 模型：游离续字节自成一字、
  前导字节吞全部续字节、结果 <0x80/代理/
  FFFE/FFFF 变 U+FFFD、4 字节编码掩码有损重编码。
- 派生解析 tokenize='trigram ...'：case_sensitive
  0/1、remove_diacritics 0/1/2，重复参数后者胜
  （同 sqlite 构造器）；case_sensitive 1 与
  remove_diacritics >= 1 组合 sqlite 构造器拒绝，
  派生点名 skip、手动规格点名拒绝，rd 越界同。
  contentful/external/contentless（pretokenized）
  三形、prefix、detail 三形、columnsize、UNINDEXED
  均随既有机制产出。
- prefix 索引 lead 字节修正（同源发现）：段词 lead
  是索引序号（主索引 '0'、第 k 个 prefix 索引
  chr(0x31+k-1)），不是 phase66 写的长度函数
  chr(0x30+len-1)——只在 prefix='2 3' 时巧合；
  prefix='1 2' 导出曾产 malformed inverted index
  （MATCH 仍同、integrity-check 坏，差分逮住）。
  修正后 contentless prefix='1' 也不再与主索引
  合并，phase67 的降级前提撤销：该形现重建伪文本
  并派生导出。旧测试随新语义更新、计数不变：
  phase66 ft_trigram 派生导出（16 ok）、phase67
  ft_trigram + ft_prefix1 派生导出（19 ok）。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase68 fixture（10 张派生 trigram 表：默认+
  prefix='1 2'+UNINDEXED+无效 UTF-8 blob 行、
  case_sensitive 1、rd1、rd2、porter、detail
  column+columnsize=0、detail none、external rd1、
  contentless 无空格词、300 文档大表；另 1 张
  contentless 带空格词降级形）：源/导出
  integrity_check ok、FK 空，10 张 FTS
  integrity-check 双过；fts5vocab instance 逐词
  （词字节/doc/offset）全同（大表 15792 条）；
  MATCH 62/62 rowid 同序且 bm25 同分（子串短语/
  列过滤/列集/布尔/NEAR/^/中文/代码标点/
  case_sensitive 大小写/rd 变音，加权 bm25 两组
  同分）。导出副本 insert/update/delete/optimize
  后 integrity 再过、MATCH 正确。
- phase67 fixture 导出复核：7 张派生 FTS（含
  ft_trigram、ft_prefix1）integrity-check 全过，
  trigram/prefix1 MATCH 与源同分。

### 诚实界

- contentless trigram 文本含空格时索引词含空格、
  无伪文本形，导入仍点名降级、影子普通导入
  （不静默错读）；无空格词形才重建+派生导出。
  伪文本非原文的 phase67 界不变。
- 重复 prefix 长度（如 prefix='2 2'，sqlite 允许）
  仍派生点名 skip、手动规格拒绝，未产。
- rtree 等其他虚拟表本体、unicode61
  categories/tokenchars/separators 仍未产（派生
  点名 skip）。真实 opencode.db 未碰，只合成
  fixture；FTS 真实语料同序未验；不声称 lion
  合并门槛满足。

defgraph 复测（REPORT phase68 节）：large/DAG
文件逐字不变（109,996,075B / 3,198,824B，cmp
核实），meta 0.0075 / 全行批量 0.0150 / 单查
0.0146s（6 轮首轮不计中位，phase67
0.0075/0.0150/0.0147，差异在噪声），校验和
3,060,878 / batch100 297,151 不变；DAG 闭包
（changed=24000，n=136，sum=4,003,320）full 冷
约 0.0007、热约 0.00020s，meta 冷约 0.0006、热
约 0.00017s。无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase68 17/17 ok（contentless
  带空格词降级点名、伪文本 exact、派生规格
  exact、往返快照、手动规格与两类点名拒绝）。
- phase19-67 基线 1877 ok 全过，加 phase68 共
  1894 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格）、contentful/
  external-content 逻辑行重建与 contentless
  索引伪文本重建（校验门、影子吞掉），存量
  导入已接线；原生写者现可导出 duck 快照为
  带声明类型、普通/唯一/部分/表达式/DESC/
  COLLATE 序索引、WITHOUT ROWID 表（含 PK
  键序）、PK/FK（含 MATCH FULL、DEFERRABLE
  三形）/CHECK/NOT NULL/DEFAULT/AUTOINCREMENT
  约束的 sqlite 文件，并产支持子集 FTS5
  虚拟表本体 + 影子索引（contentful/external/
  contentless 含 contentless_delete，porter/
  unicode61/ascii/trigram、prefix、detail
  三形、columnsize、UNINDEXED；真 sqlite
  MATCH/bm25 同序同分合成差分已钉），写者
  选项可由源库 schema 派生且镜像导入计划
  （真实形态合成全表往返已差分，见本阶段
  界）；duck FTS 标准语法面现含短语/前缀/
  布尔/列过滤/NEAR/^/列集/列组并合成同序。
  仍缺 rtree 等虚拟表本体、contentless
  detail column/none 与 columnsize=0 重建、
  contentless trigram 带空格词重建、unicode61
  categories/tokenchars/separators 形、真实
  opencode.db 本体差分、FTS 真实语料同序、列级
  COLLATE/UNIQUE 原形、MATCH PARTIAL、AST 外
  表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第六十九阶段（2026-12-24，rtree/rtree_i32 影子重建导入 + 虚拟表导出）

自选 B 的 rtree：它是还剩清单明记缺口，此前点名
skip、影子普通导入、导出不产；FTS 真实语料形态
同序扩只是扩验证既有排序。只合成数据，无 duck
格式变更（DUCKDB7），未动 duck_db.ml（与
defgraph bench 副本逐字相同 cmp 核实）。

### 机制（lib/sqlite_file.ml）

- 导入重建：解析 USING rtree/rtree_i32 声明
  （id 列 + 1..5 维坐标列对 + 尾随 +辅助列；
  列名后类型/约束词 sqlite 全忽略，只读列名），
  从 _node/_rowid/_parent 影子重建逻辑行（id、
  存储坐标、辅助值，id 序），吞掉三影子。
  节点 blob 为 2 字节 depth（仅根节点有意义：
  树高-1，非根恒 0 且 sqlite 忽略该字段——
  2000 行大表亲核，内部节点 depth 全 0）+ 2
  字节 cell 数 + cell（8 字节大端 id + 每维
  float32/int32 min/max 对），零填充至节点尺寸
  min(4+51*cell, 可用页-64)（页尺寸 512..65536
  × 1..5 维逐格探针钉死公式；512 页 1 维
  fixture 节点 448B 导入亲核）。校验门
  （rtreecheck 条件）：影子形状、blob 尺寸、
  父/rowid 映射与树遍历逐项相符、无孤儿/重复
  节点与 id、每 cell min<=max、无 NaN 坐标
  （sqlite 答 NULL，无忠实逻辑形）、内部包围盒
  包含子节点全部 cell。任一不符点名降级、影子
  普通导入，不静默错读。float 坐标为 Float 格、
  落 duck 为 %.17g Text 并计数（phase53 口径），
  rtree_i32 坐标为 Int 格；辅助值原样（float
  辅助同样 %.17g Text 计数）。
- 写者规格 wo_rtree（write_rtree = 声明形）：
  duck 表写成真 rtree/rtree_i32 虚拟表 + 三影子，
  合成平衡树（扇出 51、叶按第一维 min 序填充、
  广度优先编号、根 depth=树高-1、非根 0）。
  坐标转换同 sqlite insert：NULL/非数值文本为
  0、数值文本按前缀解析；float 坐标 float32
  向外舍入（最近 float32 落在 double 内侧时先
  按 1-/+2^-23 即 FLT_EPSILON 向外缩放再 cast，
  6000 随机值模型逐字吻合后实现）；rtree_i32
  向零截断后 32 位回绕。转换后 min>max 点名
  拒绝（同 sqlite rtree 约束）；id 须整数且唯一，
  非整数点名拒绝（sqlite 对非整数 id 转换怪异，
  不仿）。与 fts5 规格/声明类型/WOR/约束/索引
  冲突、影子名碰撞、列不符、坐标列非 1..5 维对
  均点名拒绝。派生：重建的 rtree 表派生写者规格
  （sor_rtree_tables），导出再成虚拟表；降级表
  影子照常普通派生。旧测试随新语义更新、计数
  不变：phase52/63 的 rt 现重建（影子吞掉、
  float 计数含坐标），phase55-59/62 记录字面量
  补 wo_rtree=[]。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase69 fixture（6 张派生 rtree：2 维+双辅助
  含 0.1/NULL/文本坐标/inf/blob 与 float 辅助、
  空 1 维、5 维、rtree_i32 含回绕/截断、引号列名
  +GEOMETRY 辅助、2000 行 2 维大表；另 1 张声明
  字节 patch 成不可解析形的降级表）：导出
  integrity_check ok、FK 空，6 张 rtreecheck
  源/导出双过；逻辑行逐行全同（rt2 float 辅助
  导出为 Text '1.5'，phase53 界，数值等）；范围
  查询 8 组 id 集逐字同（rtbig 两组 126/571 行）。
  导出副本 insert/update/delete 后 6 张
  rtreecheck 再过、integrity ok、查询正确。
- 坐标转换差分：手动规格 2000 行确定性伪随机
  float 坐标（x0=x1，量级 1e-6..1e6）与 2000 行
  rtree_i32 坐标（跨 32 位回绕界），导出坐标与
  真 sqlite insert 同值逐字全同。

### 诚实界

- 树形与无 ORDER BY 查询序是写者自己的（平衡
  树、第一维序），不复刻源树形状/序；逻辑行与
  范围查询结果集同。坐标文本 "inf"/"-inf" 读作
  无穷（导入 %.17g 往返所需，sqlite insert 该
  文本得 0，此为明记偏离）；"-0" 保符号。
- geopoly 等其他虚拟表本体（本机 sqlite 无
  geopoly 模块）、unicode61
  categories/tokenchars/separators 仍未产（派生
  点名 skip）。保留字节非零页的节点尺寸公式
  按可用页推、未 fixture 亲核。真实
  opencode.db 未碰，只合成 fixture；FTS 真实
  语料同序未验；不声称 lion 合并门槛满足。

defgraph 复测（REPORT phase69 节）：large/DAG
文件逐字不变（109,996,075B / 3,198,824B，cmp
核实），meta 0.0073 / 全行批量 0.0144 / 单查
0.0143s（6 轮首轮不计中位，phase68
0.0075/0.0150/0.0146，差异在噪声；全行批量有
一轮 0.0860 慢轮明记），校验和 3,060,878 /
batch100 297,151 不变；DAG 闭包
（changed=24000，n=136，sum=4,003,320）full 冷
约 0.0007、热约 0.00020s，meta 冷约 0.0006、热
约 0.00017s。无回归（本阶段未动读路径）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase69 20/20 ok（降级点名、
  逻辑行 exact、派生规格 exact、往返快照、
  手动规格坐标转换、随机转换导出、五类点名
  拒绝）。
- phase19-68 基线 1894 ok 全过，加 phase69 共
  1914 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集（OPENCODE_KV_BACKEND=sqlite）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者覆盖
  rowid/WOR、UTF-8/UTF-16、WAL、overflow、生成
  列 STORED、FLOAT（Text 格）、contentful/
  external-content 逻辑行重建、contentless
  索引伪文本重建与 rtree/rtree_i32 影子重建
  （校验门、影子吞掉），存量导入已接线；原生
  写者现可导出 duck 快照为带声明类型、普通/
  唯一/部分/表达式/DESC/COLLATE 序索引、
  WITHOUT ROWID 表（含 PK 键序）、PK/FK（含
  MATCH FULL、DEFERRABLE 三形）/CHECK/NOT
  NULL/DEFAULT/AUTOINCREMENT 约束的 sqlite
  文件，并产支持子集 FTS5 虚拟表本体 + 影子
  索引（contentful/external/contentless 含
  contentless_delete，porter/unicode61/ascii/
  trigram、prefix、detail 三形、columnsize、
  UNINDEXED；真 sqlite MATCH/bm25 同序同分
  合成差分已钉）与 rtree/rtree_i32 虚拟表本体
  + 影子（1..5 维、辅助列、float32 向外舍入/
  int32 回绕同 sqlite insert；真 sqlite 范围
  查询/rtreecheck 合成差分已钉），写者选项可由
  源库 schema 派生且镜像导入计划（真实形态
  合成全表往返已差分，见本阶段界）；duck FTS
  标准语法面现含短语/前缀/布尔/列过滤/NEAR/
  ^/列集/列组并合成同序。仍缺 geopoly 等其他
  虚拟表本体、contentless detail column/none
  与 columnsize=0 重建、contentless trigram
  带空格词重建、unicode61
  categories/tokenchars/separators 形、真实
  opencode.db 本体差分、FTS 真实语料同序、列级
  COLLATE/UNIQUE 原形、MATCH PARTIAL、AST 外
  表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第七十阶段（2026-12-24，FTS 真实语料形态同序扩）

合成真实形态语料差分（test_duck_phase70）：153 会话
（140 生成 + 13 专项；title/summary/user/assistant
多列、长文档至 220 句、Zipf 词频、代码/中文/标点/
变音符/希腊西里尔/emoji 混合、重复词频、part 行、
流式未完成、纯标点、>64K 字符长中文/英文文档），
69 查询（普通多词、chunk 短语、重复词、小写
and/or、中文、代码标识、变音符平写、短语/前缀/
布尔、目录过滤、limit 2/20）比 session 序与
per-session match 序，index 路径全比、scan 路径
抽 23 查询。初跑 20/92，修后 92/92。只合成数据，
未碰真实 opencode.db；无 duck 格式变更
（DUCKDB7），未动 duck_db.ml（与 defgraph bench
副本逐字相同 cmp 核实）。

### 修的六处不同序（lib/session_search.ml）

- 分词：旧 `cp >= 0xc0` 把中文标点、emoji、符号
  当 token 字符（`数据库。迁移`、`database😀test`
  是单个 duck token）。改 unicode61 形排除表
  （标点/符号/格式/combining 块为分隔符，未分配
  码点在字母块内仍为 token，同 sqlite 块状表；
  sqlite3 3.45 逐码点探针定表）。
- 归一化：remove_diacritics 2 剥离扩到 Latin
  Extended-A/B 与 Extended Additional（ā/ő/ș/č/ž/
  ğ/İ 等，旧只 Latin-1 子集），unicode61 大小写
  折叠扩到希腊/西里尔/亚美尼亚/格鲁吉亚/全角等
  （含词尾 sigma、µ→μ）；表由规范分解/单字
  case-fold 规则生成、逐码点探针核对，sqlite
  旧表不折的新增码点（Cherokee/格鲁吉亚/西里尔
  新段、Ǡ）排除。combining marks 只删
  remove_diacritics 删的那组，其余为分隔符
  （旧全删会把 a+034F+b 并成一 token）。
- porter：FTS5 对每个 token 逐字节词干（非 ASCII
  字节与数字作辅音），旧只词干 ASCII 字母 token、
  其余走轻词干。改全 token porter 等值
  （abc123s→abc123、中文+running→中文+run、
  test123ing→test123，探针核实），前缀与索引
  stem key 同步。
- 普通查询：对齐 sqlite plain fallback——空白
  chunk 引号短语 OR（snake_case/error-code/
  node.js 是相邻短语）、小写 and/or/not 是普通
  词、重复 chunk 按次计 bm25。旧 duck OR 去重
  snippet 词并丢 and/or/not（查 `and` 直接空）。
- 64K 截断按字符（同 sqlite substr）：旧按字节
  把长中文文档截到 sqlite 的三分之一且可劈
  UTF-8；part 行逐 part 截断补齐（scan/index
  两路 + extract）。
- tie 序与 part match 渲染：等分 tie 改建索引
  rowid 形（title 在前、title 按 session id 升、
  message 按 source id 降；旧 updated 降把等长
  title 串整体反序）；sqlite 侧 part-row
  assistant 的 match 渲染改读 session_part 文本
  （旧只读 envelope，FTS 命中但 match 消失）。

### 诚实界

- 语料是合成真实形态，不是真实 opencode.db；
  真实库本体差分仍未验，不声称 lion 合并门槛
  满足。tie 序只对齐建好的索引，触发器后追加
  的 doc 在 sqlite 侧序未定。duck 独有语法面
  （列过滤/NEAR/括号等 sqlite dispatch 仍作
  普通文本）是 phase61 明记偏离，未动。
  unicode 表以 sqlite3 3.45 为准，新版 Unicode
  新增段（Cherokee 小写等）不折、与该版一致。

defgraph 复测（REPORT phase70 节）：large/DAG
文件逐字不变（109,996,075B / 3,198,824B，cmp
核实），meta 0.0081 / 全行批量 0.0148 / 单查
0.0149s（6 轮首轮不计中位，phase69
0.0073/0.0144/0.0143，差异在噪声；全行批量有
0.0658/0.0187 两慢轮明记），校验和 3,060,878 /
batch100 297,151 不变；DAG 闭包
（changed=24000，n=136，sum=4,003,320）full 冷
约 0.0007、热约 0.00021s，meta 冷约 0.0006、热
约 0.00017s。无回归（本阶段未动 duck_db.ml）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase70 92/92 ok（69 查询 index
  + 23 查询 scan，session 序与 match 序全同）。
- phase19-69 基线 1914 ok 全过，加 phase70 共
  2006 ok/0 fail（逐个亲跑计数，TMPDIR 钉
  工作区防 tmpfs 塞满）。显式 sqlite 子集
  （OPENCODE_KV_BACKEND=sqlite）10/10；
  test_tools2 显式 sqlite 通过（duck 默认下其
  build 状态断言是既有后端假设、非本阶段引入）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足：原生读者/写者
  覆盖面同第六十九阶段（rowid/WOR、UTF-8/16、
  WAL、overflow、生成列、FLOAT、FTS5
  contentful/external/contentless 逻辑行重建、
  rtree/rtree_i32 影子重建；写者产声明类型、
  索引、WOR、约束、FTS5 与 rtree 虚拟表本体，
  选项可由源库 schema 派生）；duck FTS 现含
  标准语法面与真实形态合成语料同序（本阶段）。
  仍缺 geopoly 等其他虚拟表本体、contentless
  detail column/none 与 columnsize=0 重建、
  contentless trigram 带空格词重建、unicode61
  categories/tokenchars/separators 形、真实
  opencode.db 本体差分、列级 COLLATE/UNIQUE
  原形、MATCH PARTIAL、AST 外表达式函数。
- sqlite3 CLI 子进程：存量导入已摘除；仍在显式
  --db sqlite、stray/legacy SQL 读者与 v1/next
  legacy 源，未动。
- bear 真实图 sync/hash 复测、断电耐久未验；逐次
  fsync 耐久口径差为已定性不降级项；稀疏散布
  gap >1MiB 超稀疏与前两探针随机读未消（phase51
  边界）。

## 第七十一阶段（2026-12-24，打开/保存错误类型可判别）

bear 点名：打开/保存失败时调用方能以编程方式判别
错误类别，不靠匹配英文错误字符串。只合成数据，
未碰真实 opencode.db；无 duck 格式变更
（DUCKDB7）。

### 接口（lib/duck_db.ml、lib/duck_backend.ml）

- 新增结构化类型 `Duck_db.error_kind`
  （`Corrupt_file` / `Incomplete_tail` /
  `Lock_timeout` / `Io_error` / `Unsupported_file` /
  `Other_error`）与 `classified_error { kind; message }`，
  稳定标签 `error_kind_to_string` 给
  corrupt / incomplete-tail / lock-timeout / io /
  unsupported / other。分类在失败产生处定，不事后
  解析消息。
- 新增 `load_classified` / `open_file_classified` /
  `save_classified`；既有 `load` / `open_file` /
  `save` 签名与错误消息逐字不变（包装分类版取
  message），既有调用点零改动。唯一行为变化：
  journal 帧编码越界（内存行超界）旧时以 `Corrupt`
  异常逃出 `save`，现返回 `Other_error` 的 Error，
  消息不变——调用方本就处理 save Error，且内存
  越界不是文件损坏。短写（write 返回 0）旧时骑
  `Corrupt` 异常，现独立 `Short_write` 归 io，
  消息仍 "short write"。
- 四类口径：
  - corrupt：坏 magic、校验和不符、快照/目录/头
    截断、完整但无效的 journal 尾帧（phase42：
    不自动丢弃，文件不动）。懒段 materialize
    失败在 save/迁移路径透传其源头分类
    （corrupt 或 io），不猜。
  - incomplete-tail：phase42 语义不变——不完整
    尾帧（短帧头、或长度合理但 payload/trailer
    未落地）不是错误，load 丢弃、次 save 截断。
    因此没有打开/保存路径返回该 kind；成功
    load 以 `Duck_db.tail_status db`
    （`Clean_tail` /
    `Incomplete_tail_dropped n`，n 为丢弃字节数，
    另有 `incomplete_tail_dropped_bytes`）如实
    报告。快照内部截断不是 incomplete-tail，
    归 corrupt（测试钉死）。
  - lock-timeout：旁车锁等待超
    OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS（phase37）。
    直连 Duck_db 打开/保存不持锁，永不返回此
    类；锁文件打不开/lockf 失败归 io，与超时
    可判别。
  - io：load 文件不存在、save 目录不存在/权限/
    磁盘、短写、锁文件打不开等 OS 拒绝。
    `open_file` 文件不存在仍是新建库（既有
    语义），不是 io 错误；要判别不存在用
    `load_classified`。
  - 另两类诚实单列：unsupported（未来格式
    magic/未来 schema 版本/未知列，文件完好但
    本构建读不了）、other（内存编码越界、迁移
    形状拒绝、init 失败等无法归类者；不误报
    corrupt）。迁移/格式升级备份失败透传底层
    kind，只加消息前缀。
- Duck_backend：`state.broken` 保持字符串形；
  新增 `Duck_backend.broken_error state`（broken
  期间的分类形，含 with_duck 锁拒绝的瞬时
  broken）与 `last_error state`（最近一次打开/
  保存/锁分类失败，broken 清除后仍可查，如锁
  超时拒绝一次操作、initial-load 锁回退；
  persist/reload 成功清除）。stderr 文案不变。

### 诚实界

- 查询路径（lookup/materialize 对外字符串
  Error 等）未分类，本阶段只覆盖打开/保存及
  相关加载/持久化/锁路径。incomplete-tail
  kind 目前无返回路径（见上），构造子保留使
  标签集完整稳定。bear 真实图、断电耐久未验，
  不声称 lion 合并门槛满足。

defgraph 复测（REPORT phase71 节）：large/DAG
文件逐字不变（109,996,075B / 3,198,824B，cmp
核实），meta 0.0073 / 全行批量 0.0142 / 单查
0.0145s（6 轮首轮不计中位，phase70
0.0081/0.0148/0.0149，差异在噪声；全行批量
一慢轮 0.0616 明记），校验和 3,060,878 /
batch100 297,151 不变；DAG 闭包
（changed=24000，n=136，sum=4,003,320）full 冷
约 0.0007、热约 0.00020s，meta 冷约 0.0006、热
约 0.00016s。无回归。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase71 31/31 ok：四类各真实
  触发（合成坏 magic/完整无效尾/截断快照、
  截断尾丢弃 2B 与 7B 两形、子进程锁占用
  200ms 超时 + initial-load 锁回退、load 不
  存在/save 目录不存在/load 目录/锁文件是
  目录），断言 kind 与标签、文件不动、旧
  字符串消息逐字不变、锁释放后恢复。
- phase19-70 基线 2006 ok 全过，加 phase71 共
  2037 ok/0 fail（逐个亲跑计数，TMPDIR 钉
  工作区防 tmpfs 塞满）。显式 sqlite 子集
  （OPENCODE_KV_BACKEND=sqlite，同第十九阶段
  清单）10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足，覆盖面同
  第七十阶段（原生读者/写者、FTS 同序等），
  本阶段未动。仍缺 geopoly 等其他虚拟表
  本体、contentless detail/columnsize 变体、
  trigram 带空格词、unicode61 选项形、真实
  opencode.db 本体差分、列级 COLLATE/UNIQUE
  原形、MATCH PARTIAL、AST 外表达式函数。
- sqlite3 CLI 子进程：仍在显式 --db sqlite、
  stray/legacy SQL 读者与 v1/next legacy 源，
  未动。
- bear 真实图 sync/hash 复测、断电耐久未验；
  逐次 fsync 耐久口径差为已定性不降级项；
  稀疏散布 gap >1MiB 超稀疏与前两探针随机
  读未消（phase51 边界）。

## 第七十二阶段（2026-12-24，instruction_state FK 丢弃修复）

真实运行抓到的 bug：本地 main.exe --db duck
--standalone run 建新 session 时 stderr 每轮报
`instruction duck backend: state save dropped:
FOREIGN KEY constraint failed:
instruction_state.session_id -> session_v2`，
instruction_state 行被丢弃。只合成数据，未跑
模型、未联网、未碰真实 opencode.db；无 duck
格式变更（DUCKDB7）。

### 根因定层（合成复现亲核）

- 不是 session_v2_exists 漏看：Duck_db 层亲核
  刚 upsert 未 save 的 overlay 行、save 后 journal
  重放行，exists 与 fk_session 均看得见
  （phase42 covering metadata 无此病，同类
  fk_* 检查同理不漏 overlay/journal）。
- 是顺序问题：run 的 resolve_target 用
  Session_store.create 建 session，只进内存缓存；
  session_v2 行要到首轮 settle 的 persist_session
  才落盘，而 catalog 组装在每轮模型调用前就经
  on_catalog_state ->
  Sqlite_store.instruction_values_save 保存
  instruction_state，父行尚不存在，FK 检查
  （phase20）拒写并打印 dropped。instruction_entry
  （catalog_state_on_change）同病、错误被 ignore
  吞掉。活路径是 sqlite_store 内联版
  instruction_state_save_current_row；
  lib/instruction_store.ml 同形代码仅测试/其他
  调用方用（头注已更新说明）。
- sqlite 路径同病且更早存在：foreign_keys=ON
  同样拒孤儿行，只是 exec 结果被 ignore、静默
  丢弃；duck 的 stderr 只是把旧 bug 暴露出来。
  复现测试双后端亲核：未落盘 session 的 state
  保存双双被丢、落盘后同保存双双落地，duck
  stderr 与真实运行逐字相同。

### 修法

- 不删 FK 检查、不造孤儿行：Store_wiring 新增
  ensure_session_row——保存 instruction_entry /
  instruction_state 前先探 session_v2 行，
  不存在则 put_session 先落父行（与 settle
  同一写、只是提前；含已入内存的消息）。
  instruction_entry_put 改收 session 对象，
  新增 instruction_values_save/load 的
  Store_wiring 版，cli 的 catalog_state_for 与
  runner_config on_catalog_state 改走之。
  直连 Sqlite_store 的孤儿保存仍被 FK 拒
  （测试钉死），诚实界不变。
- 行为变化明记：新 session 的行（及首条用户
  消息）自首轮 catalog 组装起即落盘，不再等
  settle；进程在首轮中途被杀会留下一个已建
  session（此前 settle 前被杀则全无）。已删
  session 若仍在内存被 catalog 保存触及会
  复活行——settle 的 persist_session 本就有
  此行为，只是提前，未新造语义。

### 诚实界 / 未验证

- fork seed 同族残留未修：Session_deep.fork 的
  child 亦内存新建，instruction_fork_seed /
  entries_copy 在 child 行落盘前执行、seed 被
  FK 丢弃（persist_fork/persist_location 是
  update-only、无行则 no-op）。child 首轮
  catalog 保存经本阶段 ensure 落地的是当前
  catalog 基线，fork 的 epoch/initial 保真
  仍丢；修它要定 child 何时落盘（fork 后
  不 prompt 是否应出现在 session 列表），
  属行为决策，未在本阶段擅自定。
- 未以真实二进制跑 run 复验（不跑模型口径）；
  证据为合成复现 + 修后同路径断言。bear
  真实图、断电耐久未验，不声称 lion 合并
  门槛满足。

### 测试

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase72 21/21 ok：exists
  overlay/journal 双形、duck/sqlite 未落盘
  丢弃复现与落盘后落地、Store_wiring 修后
  entry/state 双后端落地+父行存在+第二轮
  更新、直连孤儿仍拒。
- phase19-71 基线 2037 ok 全过，加 phase72
  共 2058 ok/0 fail（逐个亲跑计数，TMPDIR
  钉工作区）。显式 sqlite 子集
  （OPENCODE_KV_BACKEND=sqlite，同第十九
  阶段清单）10/10。触及面
  test_instructions/test_run_cmd/
  test_catalog_bundle 亦过。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足，覆盖面同
  第七十一阶段，本阶段未动。fork seed
  同族残留见上。
- sqlite3 CLI 子进程：仍在显式 --db sqlite、
  stray/legacy SQL 读者与 v1/next legacy 源，
  未动。

## 第七十三阶段（2026-12-24，fork seed FK 丢弃修复 + identity 行等价）

phase72 残留收口 + 用户要求核对 duck 与 sqlite 内容一样
（identity 相关）。只合成数据（credential/account 全合成
假值），未跑模型、未联网、未碰真实 opencode.db；无 duck
格式变更（DUCKDB7）。

### fork seed 根因与修法

- 根因（合成复现双后端亲核，修前 test_duck_phase73
  fork 段 12 项全红）：Session_deep.fork 的 child 只建在
  内存，persist_fork/persist_location 是 update-only
  （无行 no-op），instruction_fork_seed 在 child
  session_v2 行落盘前执行，entries 拷贝与
  instruction_state（epoch/initial）被 FK 丢弃——duck
  stderr 报 fork copy/seed dropped，sqlite 静默同丢；
  fork 列、location、复制消息亦全未落盘。
- 修法照 phase72 ensure_session_row：session_deep 新增
  ensure_forked_row，fork 内先定 location、探 child 行，
  不存在则 upsert_project + save_session 先落父行
  （含复制历史，与首轮 settle 同一写、只是提前），再
  persist_fork / instruction_fork_seed / repl fork /
  persist_location。不删 FK、不造孤儿行；ensure 失败
  时退回旧丢弃行为并由 seed 路径报错。
- 行为变化明记：fork 的 child（含复制消息）自 fork
  时起即落盘、出现在 session 列表，不再等首轮
  prompt/settle；fork 后不 prompt 也留一行（phase72
  挂起的行为决策，本阶段按派单定为落盘）。slug 取
  目录 basename、version 2.5.1（同
  Store_wiring.default_location 口径），settle 的
  put_session 仍可覆盖。parent projectID 为 global
  时 project_id 取 default_location 的。
- 残留明记：run（run_cmd.fork_session）与 ACP
  （acp.fork_session）两条 fork 路径根本不调
  instruction_fork_seed（只 repl_fork，ACP 先 persist
  child、run 靠首轮 catalog ensure 落当前基线），
  epoch/initial 保真在那两条路径仍无 seed 可保；
  本阶段未动，属既有语义缺口、非 FK 丢弃。

### identity 行等价（kv/account_state/machine/credential）

- 差分固化进 test_duck_phase73：同一组合成行分别经
  duck 与 sqlite 后端公开写路径写入（kv set/更新/
  remove、account 行 + account_state set、machine
  镜像 Machine_link persist dispatch、credential
  create 两行 active 切换 + update），原始行转储
  逐格比对（sqlite typeof()+值、duck cell 类型+值）；
  空表形与有行形各一份。时间戳格只比形状
  （integer epoch-ms，两次运行不可能同钟），其余格
  逐字相等。读数：四表空形 4/4 相等、有行形 4/4
  相等（kv 3 行、account_state 1 行、machine 1 行、
  credential 2 行，含 NULL connector/method、active
  1/0、value JSON 文本逐字同）。
- 发现一处不等价并已修：duck kv_set 更新走
  delete+insert，把 time_created 重置为更新时刻；
  sqlite ON CONFLICT 只改 value/time_updated、保留
  time_created。kv_set（kv_set_many 经它）改为保留
  原 time_created；显式时钟单测钉死（1000 建、
  2000/3000 更新后 created 仍 1000）。
- 诚实界：machine 无 registry-free 公开写 API，
  测试镜像 persist_machine_row/persist_key 的
  dispatch（duck Duck_db.machine_*、sqlite
  INSERT/UPDATE），未走 invite/join 全流程；
  account_state 的 FK 父行 account 一并合成写入，
  account 表本身不在本阶段四表口径内。行序不属
  等价口径（无 ORDER BY 的原始序双后端均不保证，
  转储排序后比对）。

### 测试

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase73 36/36 ok：fork 双后端
  各 7 项（父行/entries/state/epoch/fork 列/复制
  消息）、kv time_created 保留 2 项、identity
  双后端读回 12 项 + 空/有行转储等价 8 项。
- phase19-72 基线 2058 ok 全过（逐个亲跑计数，
  TMPDIR 钉工作区），加 phase73 共 2094 ok/0 fail。
  显式 sqlite 子集（OPENCODE_KV_BACKEND=sqlite，
  同第二十七阶段 10 个清单）10/10。触及面
  test_instructions/test_run_cmd 亦过。
- 未验证：真实二进制 fork 复验（不跑模型口径）、
  bear 真实图、断电耐久、真实 opencode.db 本体
  差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足，覆盖面同
  第七十一阶段，本阶段未动。run/ACP fork 无
  instruction seed 见上。
- sqlite3 CLI 子进程：仍在显式 --db sqlite、
  stray/legacy SQL 读者与 v1/next legacy 源，
  未动。

## 第七十四阶段（2026-12-24，run/ACP fork instruction seed 补齐）

phase73 残留收口。只合成数据，未跑模型、未联网、未碰
真实 opencode.db；无 duck 格式变更（DUCKDB7），
duck_db.ml 未动。

### 语义判定：缺口，非有意语义

- instruction_fork_seed 的 lib 调用点此前只有一个：
  Session_deep.fork（lib/session_deep.ml，projector 路径，
  server_handlers / tui_wiring 走它）。run
  （Run_cmd.fork_session）与 ACP（Acp.fork_session）两条
  路径复制 settled history、记 fork boundary、调
  Session_deep.repl_fork——其头注明说 repl.fork 是为
  「不走 Session_deep.fork 的 fork 路径（run/mini、
  ACP）」补的 projector 语义——唯独 instruction seed
  没补。
- sqlite 原语义即 seed 本身：instruction_fork_seed 双
  后端共用（lib/sqlite_store.ml，头注 projector.ts
  projectFork：fork 继承 parent 的 instruction entries
  与 state），test_provider8/9 钉 epoch kept/rebased
  期望；无任何既有测试把 run/ACP 无 seed 钉为有意。
  后果：child 无 entries、无 epoch/initial，首轮
  catalog 保存（phase72 ensure）落的是当前基线，
  parent 经复制历史的 epoch/initial 保真丢失。
- 合成复现双后端亲核：修前 test_duck_phase74
  6/26 ok、20 项红（run child 行/entries/state/epoch/
  复制消息/空历史全缺，ACP 行在但 seed 全缺）。

### 修法

- ACP：server.persist 已先落 child 行，其后补
  instruction_fork_seed（copied_seq 同 repl 口径），
  再 repl_fork；空历史 copied_seq -1 照
  Session_deep.fork 一样 seed（entries + 新基线
  epoch 0）。
- run/mini：child 只在内存，先 ensure child 行再 seed
  再 repl_fork，顺序照 phase73。ensure 核心抽为
  Session_deep.ensure_child_row（db 显式版，
  ensure_forked_row 改为其包装），location 取 source
  的 directory/workspaceID/projectID/subpath。不删
  FK、不造孤儿行；ensure 失败退回旧丢弃行为并由
  seed 路径报错。
- run 主路径此前根本拿不到 db：Run_cmd.resolve_target
  内部 fork 不带 db、execute 无 db 参数。resolve_target
  / execute 新增可选 ?db 穿线，cli run 传
  Store_wiring.db；mini 路径 cli 本已传 db。无 db
  调用方（既有测试）行为不变。
- 行为变化明记：run/mini fork 的 child（含复制消息）
  自 fork 时起即落盘、出现在 session 列表，不再等
  首轮 settle，与 phase73 Session_deep.fork 的既定
  口径一致；ACP 本已 persist，无此变化。source
  projectID 为 global 时 ensure 的 project_id 取
  global（upsert 先建行），settle 的 put_session 仍可
  覆盖为 store location 的 project。

### 测试

- lib + bin/main.exe 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase74 34/34 ok：run fork 双后端
  各 12 项（父行材料、child 行/entries/state/epoch/
  复制消息、空历史 seed、resolve_target 穿线）、
  ACP fork 双后端各 5 项。
- phase19-73 基线 2094 ok 全过（逐个亲跑计数，TMPDIR
  钉工作区），加 phase74 共 2128 ok/0 fail。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite，同第二十
  七阶段 10 个清单）10/10。触及面
  test_acp/test_run_cmd/test_instructions 亦过。
- 未验证：真实二进制 fork 复验（不跑模型口径）、
  bear 真实图、断电耐久、真实 opencode.db 本体
  差分；不声称 lion 合并门槛满足。defgraph 未抽查
  （duck_db.ml 未动）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足，覆盖面同
  第七十一阶段，本阶段未动。fork 三条路径
  （deep/run+mini/ACP）instruction seed 至此齐。
- sqlite3 CLI 子进程：仍在显式 --db sqlite、
  stray/legacy SQL 读者与 v1/next legacy 源，
  未动。

## 第七十五阶段（2026-12-24，unicode61 categories/tokenchars/separators 分词器选项）

自选 (a)：(b) geopoly 本机 python sqlite3 3.45.1
亲核无此模块（no such module: geopoly），不可
差分，不选；(c) contentless detail=column/none 与
columnsize=0 信息论上丢位置/列归属/计数与空文档，
无法忠实重建（第六十七阶段已定点名降级），边际
低且易造假行，不选。(a) 此前派生点名 skip、整表
降级普通表导出，是还剩清单明记缺口，且可全差分。
只合成数据，无 duck 格式变更（DUCKDB7），未动
duck_db.ml。

### 机制（lib/sqlite_file.ml）

- 写者规格新增 Wfts_unicode61_opts（rd +
  categories 条目表 option + tokenchars/separators
  组序表），无此三参数时派生仍产旧 Wfts_unicode61
  形。声明渲染 tokenize='[porter ]unicode61
  remove_diacritics N categories ''..'' tokenchars
  ''..'' separators ''..'''，组序原样保留（后组
  逐字胜，sqlite 构造器语义亲核）。
- 分类表由逐码点差分探针生成：0..0x10FFFF
  （除代理区）每码点单独成档，分别在 30 个精确
  categories 与 categories 'XX' 下索引
  fts5vocab instance，差集即 sqlite 类别表收录
  码点及其类别（2716 区间）。语义亲核：无
  categories 参数时 token 集恰为第六十六阶段
  区间（= L* N* + 收录 Co + 全部未收录码点，
  0..0x2FFFF 独立文档集逐字相等核实）；有
  categories 时收录码点按条目匹配（'L*' 大类、
  'Lu' 精确、'XX'/'LC' 等不匹配任何收录类别），
  未收录码点（Cn/Co 大部，含私用区内部；仅
  0xE000/0xF8FF/0xF0000/0x10FFFD 四个 Co 端点
  收录）当且仅当条目表非空时为 token 字符
  （categories '' 使其亦为分隔符）。
  tokenchars/separators 按精确码点覆盖、后组胜、
  大小写敏感（separators 'A' 只切大写），折叠
  照旧。变音标记（fts_dropped_marks 25 个）不受
  overrides 影响：附着进行中 token，独立时仅当
  Mn 在 categories 集内才起 token（rd>=1 时索引
  为空词，亲核），否则分隔符；顺带修正旧行为
  独立标记 rd0 误成词（真 sqlite 不成词）。NUL
  恒分隔符。
- 派生解析保大小写、解内层引号：categories 值
  按空格/tab 切词、每词取前两字符余忽略
  （'L*,N*' 即 L*、'Lu*' 即 Lu，亲核），重复
  categories/remove_diacritics 后者胜，
  tokenchars/separators 累积保序。点名 skip：
  单字符 categories 词、构造器拒绝的条目
  （大类 C/L/M/N/P/S/Z 下非法子类，如 'Lx'；
  全字母/数字对亲核）、categories 值含换行/
  回车（解析行为过分 exotic，不镜像）、
  override 含单/双引号（tokenize 指令内不可
  携带，亲核构造器 parse error）。手动规格同
  界点名拒绝（另 rd 越界）。
- 采样差分暴露既有写者界并收紧：单 term
  doclist 不拆叶（第六十六阶段），叶头 restart/
  footer 各 16 位，叶 >65535 字节时 sqlite 读出
  垃圾 restart 报 malformed（120228 字节叶亲核；
  60KB 叶此前验过可读）。写者改为点名拒绝
  （65535-byte leaf bound），不再静默产 malformed
  文件；doclist 跨叶拆分仍未实现，明记未验清单。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase75 fixture 12 张派生 FTS（tokenchars
  '_-.'+prefix+UNINDEXED、separators 'aA' rd0、
  categories 'L*'、'Lu Ll'+tokenchars、categories
  ''+tokenchars、porter+tokenchars、'Mn L*' rd1
  空词、重复参数后胜、categories 'XX'、external
  tokenchars、contentless tokenchars、300 文档
  'L* N*'+tokenchars）：源/导出 integrity_check
  ok、FK 空，12 张 fts integrity-check 双过；
  fts5vocab instance（term/doc 映射/col/offset）
  逐项全同共 2504 行；MATCH 50/50 rowid 映射
  同序且 bm25 同分（短语/前缀/列过滤/布尔/
  中文/变音/标识符词）。
- 采样全码点分类差分：三组规格（'L* N*'+
  tokenchars/separators、'P* S* Zs' rd2、
  categories ''+tokenchars）各 30056 档
  q<cp>q（cp 每 37 取一至 0x10FFFF）手动规格
  导出 vs 真 sqlite 同档建表，vocab instance
  前两组逐项全同（30276/29556 行）；第三组
  导出叶 120228 字节触发上条 malformed 界，
  改点名拒绝后不再产出（其 docsize/averages
  与真库逐字相同，分类本身无差）。
- 往返：导出再导入表集相同、duck 快照逐格
  相等、导出 schema 再派生得同一 FTS 集与同一
  tokenizer 规格。contentless tokenchars ' '
  词含空格仍点名降级、影子普通导入。
- 旧测试随新语义更新：phase66 ft_cats 由点名
  skip 改派生（14→15 张，计数不变 16 ok）。

### 诚实界

- duck 侧 session_search 分词未动：导入的
  categories/tokenchars 表在 duck 内 MATCH 仍走
  既有 duck FTS 语义，不声称与 sqlite 同序；
  本阶段同序只在导出文件经真 sqlite 查询时成立。
  （第七十八阶段已消除：duck 内 MATCH 按派生
  spec 分词同序。）
- categories 值含换行/回车、override 含引号/
  NUL 点名 skip/拒绝，不镜像。无效 UTF-8 字节
  恒分隔符（第六十六阶段既有界）。
- 单 term doclist 叶 >65535 字节点名拒绝，
  跨叶拆分未实现：超大共词表（约 2.2 万档同
  词起）导出被拒而非降级，调用方须知。
- 真实 opencode.db 未碰，只合成 fixture；不
  声称 lion 合并门槛满足。geopoly 本机无模块
  未验；contentless detail column/none 与
  columnsize=0 维持点名降级。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase75 17/17 ok（派生规格
  exact 十形、contentless 伪文本与空格词降级、
  往返快照与再派生规格全同、手动规格、三类
  点名拒绝、oversized leaf 拒绝）。
- phase19-74 基线 2128 ok 全过，加 phase75 共
  2145 ok/0 fail（逐个亲跑计数）。显式 sqlite
  子集（OPENCODE_KV_BACKEND=sqlite，同第二十七
  阶段 10 个清单）10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、doclist 跨叶拆分、
  geopoly（本机无模块）；不声称 lion 合并门槛
  满足。defgraph 未抽查（duck_db.ml 未动）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足。原生读者/
  写者覆盖面同第七十一阶段，另 FTS5 写者现产
  unicode61 全参数（rd/categories/tokenchars/
  separators）/ascii/trigram、porter、prefix、
  detail 三形、columnsize、UNINDEXED、
  contentful/external/contentless（含
  contentless_delete），派生镜像导入计划，真
  sqlite vocab/MATCH/bm25 同序同分合成差分已钉。
  仍缺 rtree/geopoly 等虚拟表本体（rtree 已产，
  geopoly 本机无模块不可差分）、contentless
  detail column/none 与 columnsize=0 重建、
  doclist 跨叶拆分（超大共词叶点名拒绝）、真实
  opencode.db 本体差分、列级 COLLATE/UNIQUE
  原形、MATCH PARTIAL、AST 外表达式函数。
- sqlite3 CLI 子进程：仍在显式 --db sqlite、
  stray/legacy SQL 读者与 v1/next legacy 源，
  未动。

## 第七十六阶段（2026-12-24，FTS5 doclist 跨叶拆分）

收第七十五阶段残留。亲核拒绝点：导出写者单
term doclist 不拆叶、叶 >65535 字节点名拒绝；
导入侧第六十七阶段已能读 restart>=5 的拆分形，
但 sqlite 自产的另外两形仍被降级——optimize
后 restart=4（空补全区）报 bad segment leaf
header、单文档巨型条目的纯补全叶（restart=0、
footer 在叶尾）报 leaf entries do not start at
offset 4，本阶段 fixture 修前亲核两表 skipped。
只合成数据，无 duck 格式变更（DUCKDB7），未动
duck_db.ml。

### 机制（lib/sqlite_file.ml）

- 导出：doclist 改按文档条目编码（rowid +
  位置表 tail），doclist 长于一叶 body
  （4046 字节）时跨叶拆分，镜像 sqlite 形：
  叶填满至 body 界，条目可在位置表内容内任意
  字节拆分；下一叶先补全被拆条目、再接同词
  fresh doclist（首条目绝对 rowid、后接
  delta），条目恢复处 _idx 用截断分隔词（首
  条目词的最短大于被拆词的前缀，如 '0u'）。
  纯续叶无 _idx 行、footer 空；单文档巨型
  条目跨纯补全叶补全（restart=0、footer 在
  叶尾），fresh 区为空时叶头 restart 写 0
  （补全后直接接条目或叶尾，同 sqlite）。
  detail full/column/none、prefix 索引词同法
  拆分；长 term 名可独占一叶、doclist 在续叶
  fresh 区。拆分点绝不落在 rowid delta 与
  位置表 header 之间或其内部：差分亲核该形
  （补全区恰为整条 tail）sqlite 读时静默丢
  被拆文档，sqlite 自产叶亦恒把 delta 与
  header 放同叶；不够放整条目移续叶。
- 不写 doclist index 页（sqlite 超过尺寸阈值
  后为长 doclist 加的 interior 页，_idx pgno
  奇数标记）：探针删真库该页并改 pgno 偶数
  后 MATCH/bm25/integrity-check/删除/插入/
  optimize 全正常，它是寻道优化非正确性
  必需；本写者 _idx pgno 恒偶数。
- 导入：contentless 重建接受全部 sqlite 拆分
  形——restart>=4（含 4 空补全）、restart=0
  且首条目在 offset 4 之后或无条目（补全区
  至首条目/footer）。旧写者超大单叶的 32 位
  footer 读法保留。
- 仍点名拒绝：单个 term 名本身需 >65535
  字节叶（sqlite 把 token 截断到远小于此，
  本写者不截断），拒绝信息改指 term 名。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase76 fixture 5 张派生 FTS（contentful
  prefix='2' 30002 文档共词、contentless
  30000 文档、contentless optimize 后、
  contentful/contentless 单文档 common×50000）：
  源/导出 integrity_check ok、FK 空，5 张
  fts integrity-check 双过；MATCH 25/25 全量
  rowid+bm25 逐项全同（含 common 30001 行、
  前缀 co*/uni*、短语、布尔）；fts5vocab
  instance ft_big 60004 行、ft_cl_big 60000
  行逐项全同。导出叶最大 4158 字节（长
  term 手动表 5008），restart 集 {0,4,5} 与
  纯补全叶 11 张（巨型文档表）同 sqlite 形。
- 手动规格 5 表导出真 sqlite 全过
  integrity-check：prefix 共词 30000、
  detail=none 100000 文档共词、detail=column
  30000、5000 字符 term 名 2000 文档、巨型
  单文档；MATCH 计数/rowid 全对。
- 导出副本增删改：contentful 两表删
  1/15000/30000、插新词行后 MATCH 计数与
  新词 rowid 全对，5 表 integrity-check 过，
  optimize 后再过且计数不变。
- 往返：导出再导入表集相同、duck 快照逐格
  相等、导出 schema 再派生得同一 FTS 集；
  手动导出再导入快照逐格相等。
- 旧测试随新语义更新：phase75 oversized
  doclist 由点名拒绝改拆分成功（17 ok 不变）。

### 诚实界

- 单 term 名 >65535 字节叶仍点名拒绝，不
  镜像 sqlite 的 token 截断。无 doclist
  index 页：超长 doclist 在 sqlite 侧寻道
  走顺序扫续叶，正确性差分已钉、性能未测。
- duck 侧 session_search 分词与 MATCH 语义
  未动；同序只在导出文件经真 sqlite 查询与
  导入重建逻辑行时成立。（第七十八阶段已
  消除 duck 内 MATCH 同序项。）真实 opencode.db
  未碰，只合成 fixture；不声称 lion 合并
  门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase76 13/13 ok（拆分表
  导入无 skip、contentless 伪文本 exact 三形、
  派生/导出/往返快照、手动五规格、长 term
  名拒绝）。
- phase19-75 基线 2145 ok 全过，加 phase76
  共 2158 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite，
  同第二十七阶段 10 个清单）10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、geopoly（本机无
  模块）、doclist index 页性能面；不声称
  lion 合并门槛满足。defgraph 未抽查
  （duck_db.ml 未动，git diff 名单核实）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足。原生读者/
  写者覆盖面同第七十五阶段，另 FTS5 doclist
  现跨叶拆分导出、导入读全部 sqlite 拆分形，
  超大共词表不再拒绝。仍缺 geopoly 等虚拟表
  本体（rtree 已产，geopoly 本机无模块不可
  差分）、contentless detail column/none 与
  columnsize=0 重建、真实 opencode.db 本体
  差分、列级 COLLATE/UNIQUE 原形、MATCH
  PARTIAL、AST 外表达式函数。
- sqlite3 CLI 子进程：仍在显式 --db sqlite、
  stray/legacy SQL 读者与 v1/next legacy 源，
  未动。

## 第七十七阶段（2026-12-24，journal 压实延迟）

bear slope caveat：50 个改定义 rebuild-all 场景中
duck journal compaction 约 1s 同步阻塞。根因亲核：
软阈值（1024 帧/8 MiB，phase35）在带 op 的 save
里跨过时，该 save 当场整快照重写。合成复现
（32000 行 × 3 KiB、快照 97,147,595B，60 次 save
每次改 50 行约 152 KiB 帧）：优化前 save56 跨
8 MiB 用 0.6263s（普通 save 约 0.015s，约 42 倍），
journal 清零、文件由 105,513,292B 压回
97,158,345B，阻塞点确认为同步压实。

### 机制

- 跨软阈值且 save 带 op：只 append 帧，压实
  欠账（`Duck_db.compaction_pending` 可查），
  批量更新中途不再被整快照重写阻塞。优化后
  同复现 save56 约 0.032s（与普通 save 同量级），
  60 次 save 后 journal 60 帧/9,126,287B 欠账。
- 压实最终触发三路，先到先行：无 pending op 的
  idle save（phase35 no-op 语义保留）、显式
  `Duck_db.compact`/`compact_classified`（批量
  结束点调用，干净 journal 上亦可）、硬界
  4× 任一软阈值时在跨界 save 内同步压实。
- 旧 journal-outgrows-snapshot 规则退役为触发
  条件：软阈值下 idle save 保持零写（phase47
  unchanged save 零写保证不破），journal 大于
  小快照本身不再触发重写。
- 延迟帧是普通 journal 帧，压实仍是同一原子
  快照重写：phase36 批帧原子、phase42 不完整
  尾丢弃/完整无效尾报错不自动丢弃、旁车锁
  按操作持，语义不变。格式不变（DUCKDB7）。

### 诚实界

- 文件膨胀界：默认下 journal 不超过 4096 帧/
  32 MiB 加跨硬界的那一帧；重启 replay 界随之
  为硬界而非软界。永不 idle save/compact 的
  调用方每硬界区间付一次同步重写（频率为
  软界的 1/4），不是永不付。阈值调大即自愿
  放宽此界（硬界恒为所设软界 4 倍）。
- 压实本身未变快：idle/显式/硬界触发时仍是
  整快照重写（复现 idle 压实量级同优化前
  save56）；本阶段只挪时机，不做分段/增量
  压实。bear 侧若在 rebuild 结束显式 compact，
  约 1s 落在批间；不调用则落在 idle save 或
  硬界 save。
- 旧测试随新语义更新（计数不变）：phase35
  帧/字节阈值、phase47 第四帧由同步压实改
  延迟 + idle 压实；phase25 outgrow 压实改
  显式 compact。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase77 18/18 ok（批量跨软界
  不压实且最差 save 远低于压实耗时、idle 压实
  数据完好、显式 compact、帧/字节硬界同步
  压实、延迟态批帧撕裂整批丢弃/完整无效尾
  报错不丢/撕裂恢复后 idle 压实）。亲跑读数：
  快照 18,210,057B，pending_at=56，最差 bulk
  save 0.0022s，idle 压实 0.0965s，字节硬界
  第 7 次 save 压实。
- phase19-76 基线 2158 ok 全过，加 phase77
  共 2176 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集 10/10。
- defgraph 抽查（bench77，duck_db.ml 副本同步
  本阶段 lib 版；large/DAG 自 phase71 复制，
  109,996,075B/3,198,824B 逐字不变，复测后
  cmp 再核）：key1000 6 轮首轮不计中位 meta
  0.0078、全行批量 0.0140、全行单查 0.0141s
  （phase71 0.0073/0.0142/0.0145，同量级；
  校验和 3,060,878/batch100 297,151 不变）。
  full-batch 首组在机器负载下多轮慢
  （0.086–0.43s），重跑干净组中位 0.0140s，
  慢轮明记。DAG 闭包 full 冷 0.0007/热
  0.00020s、meta 冷 0.0006/热 0.00016s，
  n=136 sum=4,003,320 不变。
- 未验证：bear 真实图与 slope harness 本体
  复测、断电耐久、真实 opencode.db 本体
  差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第七十六阶段，未动。sqlite3 CLI 子进程
  仍在显式 --db sqlite、stray/legacy SQL
  读者与 v1/next legacy 源。

## 第七十八阶段（2026-12-24，duck 侧 MATCH 按规格分词同序）

收第七十五/七十六阶段诚实界：导入的
categories/tokenchars/separators 表在 duck 内
MATCH 此前仍走 session_search 固定 porter
unicode61 remove_diacritics 2 分词，不与 sqlite
同序。合成复现（14 张表：categories
'L*'/'Lu Ll'/''/'N*'/'XX'/'Mn L*'、tokenchars
'_-.'/'_'、separators 'aA'/'_'、porter+tokenchars、
remove_diacritics 0/1/2 交互、external、
contentless，89 条 MATCH）：旧 duck 分词
（session_search scan_tokens + porter 匹配、同
bm25 公式）58 条与 sqlite 同序、31 条不同序
（命中集或序不同，如 tokenchars 下 foo_bar
序反、categories 'L*' 下 abc123 序反、
separators 'aA' 下 b/n 无命中、porter+tokenchars
下 running 多命中 running_dogs 文档）。只合成
数据，无 duck 格式变更（DUCKDB7），未动
duck_db.ml 与 session_search 本体（其规格本就
无 categories/tokenchars/separators）。

### 机制（lib/sqlite_file.ml）

- 新增 `Sqlite_file.fts_match_query duck name spec
  ?weights query`：spec 取派生规格
  （write_options_of_sqlite_file 的 wo_fts5）或
  手动规格，返回 (rowid, bm25) 按 bm25 升序、
  同分 rowid 升序。文档与查询叶共用导出写者
  的 `fts_tokenize`（第七十五阶段探针钉死的
  类别表/规格解析，不另造一套）：categories
  分类、tokenchars/separators 精确码点覆盖
  后组胜、remove_diacritics 折叠、大小写折叠、
  porter 在分词后词干化（前缀叶先词干查询词
  再对词干化文档词做前缀，同 sqlite 亲核），
  含 Mn 空词、未收录码点、重复参数后胜。
- 查询语法为 session_search 已解析的 FTS5
  标准语法子集推广到 spec 列：词/前缀/短语
  （末词前缀 `"foo bar"*`）、AND/OR/二元 NOT/
  隐式 AND、NEAR（参与式 tf、同列）、`^`
  锚点、列过滤/列集/列组（嵌套取交，列名
  大小写不敏感）。裸词与引号短语按 spec 分词：
  零词叶匹配空集而非报错（categories 'L*' 下
  MATCH '123' 为空、NEAR 内零词操作数忽略，
  均 sqlite 亲核），多词成短语（separators 下
  banana 即 "b n n" 短语）。未知列点名
  `no such column: X`；detail=column/none 的
  短语/NEAR（及 detail=none 列过滤）按 sqlite
  原文拒绝。
- bm25 同 FTS5：逐叶 df/idf（下限 1e-6）、
  列权重进 tf 饱和（k1=1.2、b=0.75，权重
  参数个数须等于列数、UNINDEXED 列权重不
  影响同 sqlite 亲核）、文档长为全部索引列
  词数、语料 N/平均长在 spec 带 averages
  blob 时取 blob（contentless 死版本继续计数，
  同 sqlite）、否则取活文档。文档构建镜像
  导出写者（UNINDEXED 不索引、contentless
  pretokenized 伪文本逐词、external 取内容表
  与 content_rowid）。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- 复现集 89 条 MATCH：修前旧 duck 分词 58/89
  同序；修后 duck 内 MATCH 89/89 与 sqlite
  rowid 同序、bm25 逐项差最大 2.2e-16。
  另加 38 条语法边角（NEAR 距离 0/1/5、列集/
  列组/嵌套、锚点短语、短语末词前缀、布尔
  组合、Mn 空词短语）：合计 127/127 同序、
  bm25 差最大仍 2.2e-16。fixture
  integrity_check ok。

### 诚实界

- 第七十五/七十六阶段「duck 内 MATCH 不声称
  与 sqlite 同序」已消除（限本 API 按派生/
  手动 spec 查询）；session_search 本体仍是
  其固定规格的会话搜索，不读导入表的 spec。
- rowid 镜像导出写者：contentful/contentless
  按 duck 行序 1..N（导入时原 rowid 间隙在
  duck 内不保留），external 取 content_rowid
  列或 1..N；与源库原 rowid 逐一对照只在
  间隙不存在或 external 时成立，序本身不受
  影响。external 文档按 duck 单元格原样分词，
  导出写者的列亲和转换未镜像。
- 查询语法界同 session_search 子集：裸词字符
  集外字符（如 tokenchars '-' 须引号短语，
  同 sqlite）、`AND NOT` 等非法形报错（措辞
  可能与 sqlite 不同）、叶数/NEAR 操作数/
  距离上限点名拒绝。无效 UTF-8 恒分隔符
  （第六十六阶段既有界）。真实 opencode.db
  未碰，只合成 fixture；不声称 lion 合并
  门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase78 29/29 ok（14 表
  89 查询逐表 sqlite 序、额外 38 语法查询、
  bm25 权重与长度拒绝、列集/列组/嵌套交、
  短语末词前缀、零词叶布尔/NEAR、未知列、
  detail=column/none 拒绝、carried averages、
  ascii/trigram 手动规格、未知表）。
- phase19-77 基线 2176 ok 全过，加 phase78
  共 2205 ok/0 fail（逐个亲跑计数）。显式
  sqlite 子集（OPENCODE_KV_BACKEND=sqlite，
  同第二十七阶段 10 个清单）10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、geopoly（本机无
  模块）；不声称 lion 合并门槛满足。defgraph
  未抽查（duck_db.ml 未动，git diff 名单核实）。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足。原生读者/
  写者覆盖面同第七十六阶段，另 duck 内 MATCH
  现按派生 spec 分词与 bm25 同序同分（合成
  差分 127/127）。仍缺 geopoly 等虚拟表本体
  （rtree 已产，geopoly 本机无模块不可差分）、
  contentless detail column/none 与
  columnsize=0 重建、真实 opencode.db 本体
  差分、列级 COLLATE/UNIQUE 原形、MATCH
  PARTIAL、AST 外表达式函数。
- sqlite3 CLI 子进程：仍在显式 --db sqlite、
  stray/legacy SQL 读者与 v1/next legacy 源，
  未动。

## 第七十九阶段（2026-12-24，external FTS5 列亲和镜像 + doclist 列号修正）

选题 D（external-content FTS5 列亲和镜像）：
第七十八阶段诚实界明记 duck 内 MATCH 对
external 文档按 duck 单元格原样分词、导出
写者的列亲和转换未镜像，是现成可差分残留；
候选 C（geopoly）本机无模块不可差分，A
（压实）第七十七阶段刚做，B（contentless
detail/columnsize 界固化）边际低于 D 的真
不一致。合成 fixture：11 列内容表一列一
亲和（INTEGER/REAL/TEXT/NUMERIC/BLOB/无
类型/VARCHAR/DECIMAL/DOUBLE PRECISION/
POINT（INT 子串故 INTEGER 亲和）/BOOLEAN
（NUMERIC））6 行预亲和值（'00123'、'1e3'、
'+42'、' 42 '、'1.50'、'0x10'、'-0.0' 等），
external ft + 大小写变体声明 ft_case
（TITLE/BODY over Title INTEGER/Body REAL）
+ 五列 contentless ft_cl5。修前读数：导入
duck MATCH 34 查询 8 条与 sqlite 不同序
（REAL 值以 Text '2' 导入、词流缺 0），手工
预亲和 cell 18 条不同序，ft_case 红；导出
文件 ft_case `"2 0"` 空（fixture [1]）——
导出写者按 FTS 声明列名精确查声明类型，
TITLE 查不到 Title 的 INTEGER、BODY 查不
到 REAL，索引与内容表不一致（FTS5
integrity-check 不抓此不一致，MATCH 差分
才暴露）。十一列 fixture 还暴露第三件：
detail=full doclist 列标记后的 varint 是
绝对列号、不是增量（sqlite 段字节亲核：
词 0 在列 1/8 编码 1,1 与 1,8；我们写
1,1 与 1,7，sqlite 读作列 1/7），导出编码
与 contentless 导入解码同病；两列时增量
与绝对相等，故此前 fixture 全未暴露，导出
ft 修前仅 22/34 查询与 fixture 同。只合成
数据，无 duck 格式变更（DUCKDB7），未动
duck_db.ml。

### 机制（lib/sqlite_file.ml）

- `Sqlite_file.fts_match_query` 新增可选
  `?column_types`（派生 `wo_column_types`
  同形）：external 文档先过
  `apply_affinity (affinity_of_decl decl)`
  再分词，镜像导出写者与 sqlite rebuild；
  表名/列名查表大小写不敏感（新
  `assoc_ci`）。不传则保持原样分词旧界，
  调用方须传派生类型（同导出调用方）。
- 导出写者 external decls 查表改
  `assoc_ci`（表+列），大小写变体声明不再
  漏亲和。
- detail=full doclist 列标记后写绝对列号
  （`fts_doclist_entries`），contentless
  重建解码按绝对列号读；detail=column 的
  col+2 本就是绝对、未动。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- duck MATCH（导入路径与手工预亲和路径
  各 34 查询）均 34/34 与 sqlite 同序，
  bm25 逐项差最大 2.2e-16。导出文件 ft
  34/34 与 fixture 逐字同（rowid+bm25）、
  ft_case 5/5、ft_cl5 8/8；两文件
  integrity_check ok、三表 FTS5
  integrity-check 均过，内容表 typeof
  逐列同。

### 诚实界

- 不传 `column_types` 时 external 文档仍
  按 cell 原样分词（'00123' 命中、'123'
  不中），测试固化此界；传派生类型才与
  sqlite 同序。
- content_rowid 非整数 cell 在 MATCH 与
  导出仍点名拒绝（sqlite 会强制转换
  '7'→7、'x'→0，亲核），亲和镜像只覆盖
  索引列、不覆盖 rowid 列。
- TEXT 亲和下 Float cell 不转文本是
  第五十五阶段既有 apply_affinity 形态，
  分词同为 sqlite_float_text、无词流差。
  真实 opencode.db 未碰，只合成 fixture；
  不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase79 12/12 ok（导入/
  手工双路径 34 查询 sqlite 序、大小写
  变体 MATCH+导出再导入、五列
  contentless 重建列位、无 column_types
  旧界、content_rowid 双侧拒绝）。
- phase19-78 基线 2205 + phase79 共
  2217：逐个亲跑序列内 2216/2217，唯一
  红是 phase77 计时断言（worst bulk save
  0.148s vs 压实 0.119s，负载抖动；
  duck_db.ml 未动），单独复跑 18/18
  （worst 0.028–0.039s）。显式 sqlite
  子集 10/10。
- defgraph 无回归：bench79（duck_db.ml
  副本与 lib 逐字同），large/DAG 自
  phase77 复制 109,996,075B/3,198,824B
  逐字不变（复测后 cmp 再核）；key1000
  中位（6 轮首轮不计）meta 0.0075、
  全行批量 0.0147、全行单查 0.0144s
  （phase77 0.0078/0.0140/0.0141，同
  量级，校验和 3,060,878/297,151 不变）；
  DAG 闭包 full 冷约 0.0007–0.0010/热约
  0.00020、meta 冷约 0.0006/热约
  0.00016s，n=136/sum=4,003,320 不变。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、geopoly（本机无
  模块）；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足。原生
  读者/写者覆盖面同第七十八阶段，另
  external MATCH 现按派生声明类型做亲和
  镜像、doclist 列号绝对编码修正（十一
  列/五列差分全同）。仍缺 geopoly 等
  虚拟表本体（rtree 已产，geopoly 本机
  无模块不可差分）、contentless detail
  column/none 与 columnsize=0 重建、真实
  opencode.db 本体差分、列级
  COLLATE/UNIQUE 原形、MATCH PARTIAL、
  AST 外表达式函数。
- sqlite3 CLI 子进程：仍在显式 --db
  sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。

## 第八十阶段（2026-12-24，external FTS5 content_rowid 亲和+强制转换镜像）

选题 C（content_rowid 亲和镜像）：第七十九
阶段诚实界明记 content_rowid 非整数 cell 在
MATCH 与导出点名拒绝、sqlite 会强制转换；
第六十五阶段导入侧整表降级、派生侧跳过，
是四面一致的现成真不一致，且可在一个阶段
内合成差分钉死。候选 A（压实）第七十七
阶段刚做，B（contentless detail column/none
与 columnsize=0 重建）面更大、留后。只合成
数据，无 duck 格式变更（DUCKDB7），未动
duck_db.ml。

### sqlite 真语义（Python sqlite3 3.45.1 探针）

rebuild 时 content_rowid 存值按
sqlite3_value_int64 强制转换，不是拒绝，
也不是算术 CAST：NULL→0；REAL 向零截断
并钳制 int64（±Inf 钳制、3.9→3、-2.9→-2、
1e20→9223372036854775807）；TEXT/BLOB 按
整数前缀解析（前导空白、可选符号、只读
数字、首个非数字即停：'1e2'→1、'7.0'→7、
'0x10'/'x'/''→0、' 12 '→12、'+8'→8、
blob b'11'→11），溢出钳制 int64 上下界。
列亲和在存储时先行：'1e2' 入 INTEGER/
REAL 列存 100/100.0、索引 rowid 100；入
TEXT/BLOB 列仍是文本、rowid 1。重复强制
键 sqlite 不合并也不拒绝：两文档同 rowid
并存（averages N 计两份、docsize 后写胜、
跨对 AND 命中、短语不命中、bm25 文档长
取 docsize 后写值），触发器路径
INSERT INTO ft(rowid,...) 对 'x'/3.9 反而
报 datatype mismatch——那是 FTS 写入路径，
非 duck 现有面。

### 机制（lib/sqlite_file.ml）

- 新 `fts_rowid_of_value`/`fts_rowid_of_text`/
  `fts_rowid_of_write_value`：上述强制转换
  一处实现，四面共用。
- 导入：逻辑行按强制键排序（稳定），非
  整数键不再整表降级；内容表不可读仍点名
  降级。重复强制键逻辑行照留（同重复
  整数键，第六十五阶段口径）。
- 派生：非整数键照常派生 external spec；
  只有重复强制键仍点名跳过（逻辑表普通
  导出）。
- duck MATCH 与导出写者：content_rowid
  cell 先过声明亲和（column_types/
  wo_column_types，大小写不敏感查表，同
  第七十九阶段索引列），再强制转换；导出
  索引与导出内容表 rebuild 结果一致。
  重复强制键两面点名拒绝（duplicate
  content_rowid value N）。
- 旧期望随语义更新、计数不变：
  test_duck_phase65 badkey 改为重建、
  phase66 非整数导出改为成功、phase79
  两项拒绝改为强制转换成功。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- fixture 四张内容表（id 声明 BLOB/TEXT/
  INTEGER/REAL 各一，含 NULL、'1e2'、'x'、
  3.9、-2.9、' 12 '、'+8'、''、blob、
  ±溢出文本）+ 四张 external ft，37 条
  MATCH：导入 duck、导出文件、fixture
  三方 rowid 序全同，bm25 逐项差最大
  4.4e-16；两文件 integrity_check ok、
  四表 FTS5 integrity-check 均过；导出
  再导入无跳过、37 条同序。手工预亲和
  路径（INTEGER 声明 '1e2'/'x'/'3.9'/
  ' 12 '）MATCH rowid 100/0/3/12，导出
  文件 sqlite MATCH 同值、integrity 过。
- 导出内容表 typeof 与 fixture 不逐格同
  处均为既有表示界（float cell 以文本
  '3.8999…' 落 duck 再导出、blob b'11'
  变文本 '11'、INTEGER 列 blob b'9' 经
  亲和变整数 9），强制 rowid 与 MATCH
  不受影响；非本阶段新界。

### 诚实界

- 重复强制键（及重复整数键）MATCH/导出
  点名拒绝、派生点名跳过，不模拟 sqlite
  双文档同 rowid 的 docsize 后写胜语义；
  导入逻辑行照留。
- 不传 column_types 时 MATCH 不知亲和、
  按 cell 原样强制（INTEGER 列 '1e2' 得
  1 而非 100），测试固化此界；传派生
  类型才与 sqlite 同序（同第七十九阶段
  索引列口径）。
- sqlite 无 MATCH 的 SELECT rowid,* FROM
  ft 全表扫描对非整数键另有丢行行为
  （探针：BLOB 声明文本键全丢、TEXT 声明
  部分丢），duck 无此 SQL 面、逻辑行按
  内容真值全留，不声称镜像该扫描。
  真实 opencode.db 未碰，只合成 fixture；
  不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase80 14/14 ok（四亲和
  fixture 导入/派生/37 查询/导出/再导入、
  手工预亲和、TEXT 声明、无 column_types
  界、重复强制键 MATCH/导出拒绝/导入留行/
  派生跳过）。
- phase19-79 基线 2217 + phase80 共
  2231：逐个亲跑序列内 2230/2231，唯一
  红是 phase77 计时断言（worst bulk save
  0.078s vs 压实 0.128s，负载抖动；
  duck_db.ml 未动），单独复跑两次 18/18
  （worst 0.031/0.039s）。显式 sqlite
  子集 10/10。
- defgraph 无回归抽查：本阶段未触及
  duck_db.ml（git diff 仅 sqlite_file.ml
  与测试/docs），不跑 defgraph。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、geopoly（本机无
  模块）、重复强制键双文档语义（点名
  拒绝）、SELECT 全表扫描丢行行为；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足。原生
  读者/写者覆盖面同第七十九阶段，另
  external content_rowid 现按声明亲和+
  sqlite 强制转换镜像（四亲和 37 查询
  差分全同），重复强制键点名拒绝。仍缺
  geopoly 等虚拟表本体（rtree 已产，
  geopoly 本机无模块不可差分）、
  contentless detail column/none 与
  columnsize=0 重建、真实 opencode.db
  本体差分、列级 COLLATE/UNIQUE 原形、
  MATCH PARTIAL、AST 外表达式函数。
- sqlite3 CLI 子进程：仍在显式 --db
  sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。

## 第八十一阶段（2026-12-24，contentless detail=column/none 与 columnsize=0 重建）

选题 A：第七十九、八十阶段诚实界与剩余清单
明记 contentless detail column/none 与
columnsize=0 不重建（点名跳过、影子表普通
导入）；候选 B 增量压实第七十七阶段刚做，
C 重复强制键双文档语义面过大。只合成数据，
无 duck 格式变更（DUCKDB7），未动
duck_db.ml。

### sqlite 真语义（Python sqlite3 3.45.1 探针）

detail=column 的 doclist 每文档存列存在
（varint 列号+2、升序、每列一次），不存
次数与位置；detail=none 只存 rowid delta，
'delete' 命令条目是 delta 后跟一个 0 varint
（0 永不是合法的下一 delta，段字节亲核）；
columnsize=0 不建 _docsize、表不支持扫描，
contentless_delete=1 与 columnsize=0 在
CREATE 即被 sqlite 拒绝。bm25 两处怪癖：
contentless detail!=full 恒为 -0.0（无位置
可数 tf；contentful/external 读内容、
各 detail/columnsize 均正常计分）；
contentless columnsize=0 detail=full 以
文档长 -<索引列数> 计分（缺席 _docsize
按索引列 -1、UNINDEXED 列 0 读回，公式
逐项拟合亲核：tf/df/N/avgdl/权重/UNINDEXED
五组探针全中）。averages 在 columnsize=0
照常维护（空文档计入 N 与总量）。

### 机制（lib/sqlite_file.ml）

- reconstruct_contentless 六形全重建：
  detail=full+columnsize=0 由位置恢复伪文本
  （每列位置须恰 0..n-1）；detail=column
  恢复每列 distinct 词、detail=none 恢复
  每文档 distinct 词，columnsize 开时以
  自身重复 padding 到 _docsize 计数
  （detail=none 先按列计数分配 distinct、
  再 padding；有计数无分配词的列以首词
  padding，detail=none 下不可见）。
  导出索引、_docsize、携带 averages 与源
  逐字一致。columnsize=0 无 _docsize：
  活文档为 delete 事件后仍有 postings 者，
  影子消费只 _data/_idx/_config；同名
  _docsize 表 sqlite 本就保留名拒绝创建，
  手工文件里出现也不读不吞。
  contentless_delete+detail column/none
  同走 origin 段逻辑。校验门：distinct
  超过 docsize、计数>0 而无词、UNINDEXED
  列有计数/postings、位置不连续，一律
  点名跳过、影子普通导入（重插同 rowid
  残留两形亲核跳过）。
- duck MATCH bm25 镜像两怪癖：contentless
  detail!=full 恒 0；contentless
  columnsize=0 detail=full 文档长取
  -索引列数。contentful/external 不受影响。
- 旧期望随语义更新、计数不变：phase67
  ft_detail_col/ft_nocol 改为重建。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- fixture 十张 contentless 表（六形 +
  contentless_delete 两形 + 6000 文档
  detail=column/none split doclist +
  detail=column prefix）同批行（含重复词、
  空文档、NULL、'delete' 命令、update）：
  260 条 MATCH（词/AND/OR/NOT/前缀/列过滤/
  短语/NEAR，含 bm25 与 bm25(ft,10,1)）
  fixture 与导出文件逐项同（rowid 映射后
  序同、bm25 差最大 0），两文件
  integrity_check ok、十表 FTS5
  integrity-check 均过，averages 与
  _docsize 逐表逐字同。duck MATCH
  detail!=full bm25 恒 -0、columnsize=0
  apple -2.3838532958416456 与 sqlite 同值。
  导出再导入快照逐格同、再派生同集。

### 诚实界

- columnsize=0 的无词文档在索引中无痕，
  不重建（averages 仍计它、与 sqlite 同）；
  这是该形固有信息缺失，不是静默丢弃
  可恢复数据——其余行全恢复。
- detail=column 的词次、detail=none 的
  列归属不存储：padding 重复与列分配是
  确定性表示选择、非恢复真值；逻辑行
  伪文本不声称原文。MATCH 集、导出索引、
  docsize、averages、bm25 均与源一致。
- trigram 含空格词无伪文本形，点名跳过
  （既有界，detail=none 亲核）。
  真实 opencode.db 未碰，只合成 fixture；
  不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase81 20/20 ok（六形
  伪文本、delete/update、big split、
  prefix、trigram 跳过、残留跳过、派生
  spec、MATCH bm25 两怪癖、contentful
  对照、导出再导入）。
- phase19-80 基线 2231 + phase81 共
  2251：逐个亲跑序列内 2250/2251，唯一
  红是 phase77 计时断言（负载抖动；
  duck_db.ml 未动），单独复跑 18/18。
  显式 sqlite 子集 10/10。
- defgraph 无回归抽查：本阶段未触及
  duck_db.ml（git diff 仅 sqlite_file.ml
  与测试/docs），不跑 defgraph。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、geopoly（本机无
  模块）、重复强制键双文档语义（点名
  拒绝）；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同库互读合并门槛仍未声称满足。原生
  读者/写者覆盖面同第八十阶段，另
  contentless 六形（detail full/column/
  none × columnsize 0/1，含
  contentless_delete）现全重建、导出
  索引/docsize/averages 逐字同、duck
  MATCH bm25 镜像 contentless 两怪癖。
  仍缺 geopoly 等虚拟表本体（rtree 已产，
  geopoly 本机无模块不可差分）、真实
  opencode.db 本体差分、列级
  COLLATE/UNIQUE 原形、MATCH PARTIAL、
  AST 外表达式函数。
- sqlite3 CLI 子进程：仍在显式 --db
  sqlite、stray/legacy SQL 读者与
  v1/next legacy 源，未动。

## 第八十二阶段（2026-12-24，并发写损坏复现与修复：唯一快照 temp + append 守卫）

bear 报 duck corruption 两次复现，文件
248-282MB、index checksum 损坏，细节未回。
本阶段先合成大文件压力复现、再修。

### 复现（合成 270MB，defs/edges/sections 三表）

- 合成形态：defs 40000 行×约 2KB、edges
  80000 行×约 1KB、sections 30000 行×约
  3KB，三表各一索引，文件 270321366 字节
  （bear 区间内）。单进程：反复 save、journal
  追加 3000 帧、idle/explicit compact、churn
  200 轮，每轮重开全表计数 + 40000 个 def
  键逐个 index probe，全干净。kill -9：
  compact 中途 8 次、append 中途 8 次，文件
  每轮完整（compact 只留孤儿 temp，append
  已确认帧全在、tail clean）。
- 双进程并发 compact（两进程各插入 2000
  行不同内容、栅栏同步后同时 compact 一次）：
  10 轮里 3 轮文件损坏，报错
  `corrupt db file: index row checksum
  mismatch`，与 bear 症状一致；每轮一进程
  `save: No such file or directory`。双进程
  churn（append+idle compact 交错）与
  append+compact 并发亦见同类 ENOENT 与
  输家后续 save 的 `frame length mismatch`。

### 根因

`save_snapshot` 所有写者共用固定 temp 路径
`<path>.tmp`：两个并发快照在同一 temp 里
交错写 segment/index，先完成者把混合 temp
rename 成正式文件，后完成者继续往已成正式
文件里写自己的偏移、最后 rename 因 temp
已被移走报 ENOENT——留下的正式文件是两份
快照的混合体，index 与行对不上、checksum
损坏。文件越大快照写得越久、交错窗口越大，
与 bear 只在大文件上复现吻合。次生路径同族：
journal append 按路径重开文件写 `base_len`
偏移，并发 compact 在 stat 检查与 open 之间
rename 换文件时，journal 帧会写进新快照的
segment/index 区；懒加载表在文件被换后首次
打开按旧偏移读新文件，报假损坏甚至静默读
错行再覆盖。

### 修复（无格式变更，DUCKDB7）

- 快照 temp 唯一化：`<path>.tmp.<pid>.<计数>.
  <时间>` + O_EXCL 创建（write_atomic 同
  改）；每个写者 rename 自己的完整快照，
  kill -9 孤儿 temp 不再被下个写者截断复用。
  rename 后 best-effort fsync 父目录。
- journal append 守卫：open 后 fstat 核对
  inode（load/save 时记录 base_ino）与大小，
  不符报 `base file changed under us …
  journal retained, reload and retry` 不写；
  再对数据文件 F_TLOCK 非阻塞加锁（后端锁
  的是 `<path>.lock`、永不锁数据文件，支持
  路径不自冲突），并发直连 append 冲突报
  `concurrent writer holds the base file`、
  journal 保留可重试，不再同偏移交错帧。
- 懒加载打开守卫：snap_table 记录 st_ino，
  materialize 与 base_fd 首次打开核对 inode，
  文件已被并发 rename 换掉时报 `base file
  replaced under us … reload and retry`，
  不按旧偏移读新文件。
- index checksum 定位：directory/block/row
  三处 mismatch 错误带表名.列名或 block
  偏移、段/行字节数、期望与实际 checksum
  （hex），损坏报告可定位到段。
- 语义变化：phase21 旧期望「`.tmp` 被目录
  堵住则快照失败」随唯一 temp 失效，测试改
  为 legacy `.tmp` 目录不阻塞迁移、且不被
  动。并发直连 Duck_db 写仍不支持（后
  rename 者胜、更新会丢，Duck_backend 锁仍
  是支持的多进程路径）——只是不再损坏文件。

### 压力读数（修复后同场景重跑）

- 双进程并发 compact 10/10 文件完整、两
  进程均成功（后胜者行在、defs 40000 全在、
  index probe 全过、无 temp 残留）；修复前
  3/10 损坏。
- 双进程 churn 3 轮、append+compact 1 轮：
  文件每轮完整；输家 save 明确报
  `base file changed under us` / `replaced
  under us` 并保留 journal，不再假损坏。
- 单进程与 kill -9 读数同复现节（修复前
  已干净，修复后未回归，phase82 测试内含
  5 轮 kill-compact）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase82 24/24 ok（并发
  compact 3 轮、legacy .tmp 不阻塞、stale
  写者明确拒绝且替换文件完整、append 锁
  冲突拒绝+journal 保留重试恰落一次、
  kill -9 compact 5 轮、index row checksum
  错误定位）。phase21 更新语义后 31/31。
- phase19-81 基线 + phase82 逐个亲跑计数
  见提交说明；显式 sqlite 子集 10/10。
- 未验证：bear 真实文件/真实并发形态（细节
  未回，根因按合成复现与症状吻合判定）、
  断电耐久（目录 fsync 已加、未做断电
  试验）、真实 opencode.db 本体差分；不声称
  lion 合并门槛满足。并发直连写丢更新仍是
  已知不支持语义，bear 若确有双进程同文件
  需求应走 Duck_backend 锁或串行化。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十一阶段清单不变；本阶段只修并发
  写损坏与错误定位，无格式与覆盖面变化。

## 第八十三阶段（2026-12-24，fork 共享 snap_fd 偏移竞态：C1 确认与修复）

bear 专家轮称 C1 duck 损坏根因是 fork 共享
snap_fd 的 lseek 偏移竞态（非文件损坏），他加
drop_snap_fd + after_fork 重开后基线 3/6 损坏
变 0/8。本阶段亲核确认：结论成立，且与
第八十二阶段的并发 compact 共用固定 temp
是两个独立根因、可以并存——bear 两次损坏
可能各属其一、也可能叠加（fork 子进程并发
compact 时两条路径同时在场）。phase82 修
的是写侧真损坏（混合 temp rename 成正式
文件）；本阶段修的是读侧假损坏（文件完好、
读错位报 checksum mismatch）。

### 根因（亲核）

lib/duck_db.ml 唯一缓存 fd 是 db.snap_fd
（base_fd 按 path 复用），所有懒加载读
（index block/row、packed segment、span
读）都走 read_exact_at /
read_exact_into_at_off = Unix.lseek +
Unix.read（OCaml 4.14 Unix 无 pread）。
materialize_impl 与 save_append 每次新开
fd，不受影响。fork 后子进程继承 snap_fd，
父子共享同一 open file description 的文件
偏移：并发 lseek+read 互相挪偏移，读到
错位字节，报 index row/block checksum
mismatch 假损坏（或静默错行）。db 注释原
声明非线程安全、调用者串行，但 fork 是进
程级，调用者无从串行父子两进程。

### 复现（修前，合成数据）

defs 4000 行×2KB body（body 编码自身 id，
错行可检）、id 索引；父进程 load 后先
lookup_by 一次打开 snap_fd，再 fork 4 子
进程，5 进程并发各 2000 次伪随机 key 的
lookup_by 并逐行校验 body。修前 3 轮：
10000 次查询分别错 2684 / 2541 / 2048
次，全部是 `corrupt db file: index row/
block checksum mismatch`，父进程与子进程
同样中招（每进程错 332-662 次）；文件本
身完好（单进程重开全对）。

### 修复（无格式变更，DUCKDB7）

- snap_fd 改记 (path, 打开者 pid, fd)。
  base_fd 发现 pid 不是本进程时，先关掉继
  承来的 fd（子进程关自己的副本不影响父
  进程的 fd 与偏移），再开自己的——自动
  after-fork，调用者什么都不用做，孙进程
  同样逐代触发。
- 另导出与 bear 命名对齐的显式 API：
  Duck_db.drop_snap_fd（无条件关缓存 fd，
  下次懒加载读重开）与 Duck_db.after_fork
  （仅当 snap_fd 是别的 pid 打开的才 drop，
  在打开者进程里是 no-op，fork 后无条件调
  用安全）。
- save_snapshot 替换文件后关 snap_fd 处同
  步新类型。

### fork 后子进程写（核查固化）

journal 是内存副本、fork 后父子各自独立；
append 新开 fd 并有 phase82 inode/size +
lockf 守卫；compact 走唯一 temp + rename。
测试固化两条：子进程 append 落盘后父进程
save 走 snapshot 后 rename 胜（文件完整、
父行在、子 append 行丢——phase82 已文档
化的并发直连写丢更新界，不是损坏；要不
丢更新走 Duck_backend 锁或 reload 后再
写）；子进程 compact 后父进程仍按自己
snap_fd 读旧快照正确、父 save 明确拒绝
（replaced/changed under us）、文件完整
含子行。

### 诚实界

- 同进程多线程共用一个 db 值仍非线程安
  全（lseek+read 非原子、chunk_cache 等
  共享结构），调用者串行，口径不变；本
  阶段只解决 fork 跨进程。
- 并发直连写丢更新（后 rename 胜）仍是
  已知不支持语义，见上。
- 未在 bear 的真实 fork 形态/真实文件上
  验证；根因按合成复现与症状（checksum
  mismatch、文件完好）吻合判定，与 bear
  3/6 -> 0/8 的方向一致。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase83 14/14 ok（5 进程
  ×2000 lookup hammer 修后 0 错误、连跑
  3 轮全 0；显式 after_fork/drop_snap_fd；
  子+孙+父三代 hammer；子 append 父后胜
  文件完整；子 compact 父读旧快照+save
  明确拒绝）。修前同 hammer 3 轮错
  2684/2541/2048（见复现节）。
- phase19-82 基线 2275 全过（逐个亲跑；
  phase77 首跑撞 /tmp 被各阶段测试残留塞
  满报 No space，清理后单独复跑 18/18，
  非计时抖动）；加 phase83 共 2289。
  显式 sqlite 子集 10/10。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十二阶段清单不变；本阶段只修
  fork 读侧假损坏，无格式与覆盖面变化。

## 第八十四阶段（2026-12-24，同进程多线程共用 db：per-db 递归锁）

选题理由：四个候选中边际最高。phase82/83
刚修完并发写损坏与 fork 共享 snap_fd，
同进程多线程是同一条并发损坏线上最后一
个明记的诚实界（phase83 文档「仍非线程
安全」），且 Duck_backend 自有 state.mutex
只护 OCOC 路径，直接用 Duck_db 的 bear
defgraph 没有任何串行化；其余候选（增量
压实、重复强制键双文档、查询错误分类）
不涉及损坏风险。

### 复现（修前，合成数据）

defs 4000 行×2KB body、id 索引，load 后
4 线程各 2000 次伪随机 lookup_by 并逐行
校验：三轮分别错 946 / 940 / 580 次
（8000 次查询），全是 index row checksum
mismatch 假损坏——Unix.read 释放 runtime
锁，另一线程在 lseek+read 中间挪走共享
snap_fd 偏移，与 phase83 的 fork 竞态同
根、只是换成线程。更重的是混合场景
（4 线程各 100 次 insert+save+lookup）：
1732 次错误且文件真损坏（重开报
directory row count mismatch）——journal/
base_len 等共享状态交错写。kv_set 同键
并发本轮未触发重复行（GIL 调度下窗口
小），但其 select+delete+insert 复合形
在原理上可交错，不作已复现声称。

### 修复（无格式变更，DUCKDB7）

- db 记录加 per-db 递归锁（Mutex + owner
  thread id + depth + 创建 pid）。
  duck_db.ml 末尾把全部 db-first 入口
  （接口机械枚举 378 个，376 个包装，
  余下 with_db_lock/with_lock 是锁本身）
  重绑定为在锁内运行原实现；内部调用
  不包装——它们恒在入口临界区内（或
  load/迁移期 db 尚未共享），故整个
  操作（含 kv_set 这类复合域操作、
  snap_fd 的 lseek+read 对、read_buf 与
  各缓存）对同 db 的其他线程原子，
  每最外层调用只加锁一次。包装逐个
  eta 展开全元数（含标签/可选参数），
  部分应用语义不变，锁在最后参数落
  地时才取。新增 db-first 入口必须同
  步加包装，否则静默绕锁（代码注释
  明记生成法）。
- 锁递归：with_fk_suspended、
  update_by_key 回调等可同线程回调同
  db；异常经 Fun.protect 释放。导出
  Duck_db.with_lock 供调用者做跨多调用
  的读-改-写原子段。不同 db 值互不
  阻塞。Duck_backend 路径锁序恒为
  state.mutex 在外、db 锁在内；with_lock
  内不要反调同 state 的 backend 操作
  （反序可死锁，注释明记）。
- fork：子进程继承的 mutex 可能被不存
  在的线程持有；lock_pid 不符时
  with_db_lock 入口与 after_fork 均重置
  锁状态（fork 后仅调用线程存在，故
  安全；子进程先起线程再碰 db 应先调
  after_fork）。drop_snap_fd 改在锁内
  关 fd，不与另一线程的懒加载读竞态。

### 诚实界

- 回调内阻塞等待需要同 db 的另一线程
  会死锁（持锁跨回调的固有界）。
- 直接读写 db 记录字段、find_table 等
  返回的 table 引用绕过锁，与绕过其
  他不变量同级，不在保证内。
- fork 发生在操作中途时 db 状态本身
  可能半更新，phase84 只修锁与 fd，
  不声称 fork-during-operation 安全。
- 串行化是整操作粒度：长操作
  （compact、全表 select）期间其他线
  程等待，无读写锁并发；OCaml 4.14
  GIL 下本无真并行，损失只是等待粒度。
- 未在 bear 真实多线程形态上验证；
  真实 opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase84 15/15 ok
  （4 线程 hammer 三轮 0 错误、kv_set
  同键 1000 次并发恰一行+1000 distinct
  全落、混合 insert+save+lookup 0 错误
  且重开计数对、回调重入、异常释放锁、
  with_lock 计数器 4×100 无丢失、双 db
  独立、fork 子 after_fork+父 hammer
  干净）。修前同测试（去 with_lock 节）
  7/12，hammer 三轮错 946/940/580、
  混合场景文件真损坏。
- phase19-83 基线 2289 逐个亲跑全过
  （phase77 序列内计时红 17/18，单独
  复跑 18/18）；加 phase84 共 2304。
  显式 sqlite 子集 10/10。
- 未验证：bear 真实线程形态、断电耐
  久、真实 opencode.db 本体差分；不声
  称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十三阶段清单不变；本阶段只
  补同进程线程串行化，无格式与覆盖
  面变化。并发线至此：多进程走
  Duck_backend 锁、fork 读侧 phase83、
  直连并发写不损坏但丢更新（phase82
  界）、同进程线程 phase84。

## 第八十五阶段（2026-12-24，查询路径错误分类）

选题理由：四个候选中边际最高。增量压实要动
快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大、doclist index 页只是
sqlite 侧寻道性能；查询错误分类是 phase71
明记的诚实界（「查询路径未分类，只覆盖
打开/保存」），无格式变更、bear 直连
Duck_db 的 lookup/select 正是受众。只合成
数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

defs 200 行带 id 索引：段行字节翻转后
load 本身因 journal D 帧重放 materialize
失败，报 `corrupt db file: corrupt db
file: frame checksum mismatch`——双前缀；
懒加载后删基文件，select_all/lookup_by
报裸字符串 `load: No such file or
directory`；无表/无列报 `no such ...`。
三类失败全是字符串，调用方只能匹配英文
前缀区分文件损坏、OS 拒绝与调用形状
拒绝。且重放/index-cache 两处把
materialize 的错误消息重包成 Corrupt
异常：corrupt 双前缀，io/other（如基文件
被替换）则被误报 corrupt。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子：`select_all_
  classified`、`lookup_by_classified`、
  `lookup_meta_by_classified`、
  `lookup_many_by_classified`、
  `lookup_many_meta_by_classified`、
  `prefetch_index_classified`、
  `materialize_table_classified`，kind 复用
  phase71 的 error_kind（不新增构造子，
  标签集不变）。corrupt=段/索引校验失败，
  io=懒读 OS 拒绝，other=无表/无列/无
  声明索引/基文件被替换。分类在失败产生
  处定（with_query_classified 收
  Corrupt/Unix_error/Classified_error），
  不事后解析消息；内部 entries/batch/
  index-cache 路径同步改 classified 核，
  字符串版一律改为包装、消息逐字不变。
- journal 重放 D/R 帧与 index-cache 构建
  改透传 materialize_classified 的 kind：
  load 的双前缀消除（单
  `corrupt db file: frame checksum
  mismatch`，测试钉死逐字），io/other
  不再误报 corrupt。这是本阶段唯一旧
  消息变化，仅限此前双前缀/误分类形。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（~want_meta 标签打头的
  entries/batch 核与既有同形不包装，
  恒在入口临界区内调用）。

### 诚实界

- 域 getter（kv_get、session_* 等返回
  option/字符串的既有面）、keyed 写路径、
  sync/hash 路径（仍以 Corrupt 异常上抛）、
  sqlite_file 的 MATCH/导入导出错误未
  分类；本阶段只覆盖通用查询入口。
  journal B/E 帧的 keyed_batch 重放错误
  仍经字符串钩子重包 Corrupt（写路径
  形状拒绝与损坏同报，待 keyed 路径
  分类时一并收）。
- covering meta 查询不读行字节：行损坏
  在 meta 面仍不可见（phase29 既有语义），
  分类不改变可见性。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase85 32/32 ok（成功
  等价、无表/无列/无索引 other、段行/
  索引块/索引目录 corrupt、删基文件 io、
  基文件替换 other、重放单前缀逐字、
  4 线程 classified lookup hammer 干净；
  每形断言 kind 且 classified message 与
  字符串版逐字相同）。修前同 fixture：
  双前缀 + 三类裸字符串（见复现）。
- phase19-84 基线 2304 逐个亲跑全过
  （phase77 序列内 18/18）；加 phase85
  共 2336。显式 sqlite 子集 10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion
  合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十四阶段清单不变；本阶段只补
  查询错误分类，无格式与覆盖面变化。
  候选尾巴余：增量压实、重复强制键
  双文档语义、doclist index 页性能。

## 第八十六阶段（2026-12-24，keyed 写/sync 路径错误分类）

选题理由：四个候选中边际最高。keyed 写与
sync/hash 分类是 phase85 诚实界点名的直接
续作（双子模式成熟、无格式变更），且一并
收 journal B/E 帧重放重包；增量压实要动
快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大、doclist index 页只是
sqlite 侧寻道性能。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

defs 200 行带 id 索引：update_by_key 无表/
无行、delete_many 重复键、sync_rows 重复
候选、sync_hashes 无索引列、list_key_hashes
无表全报裸字符串；update_by_key 后 save
落 B 帧、翻转基段行字节再 load，报
`corrupt db file: corrupt db file: segment
chunk checksum mismatch`——双前缀。机制上
journal B/E 重放把 keyed_batch 的错误消息
重包成 Corrupt 异常，existing-hash 路径把
index-cache 错误同样重包：corrupt 双前缀，
io/other（如基文件被替换、形状拒绝）被
误报 corrupt。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子：`keyed_prepare_
  classified`、`keyed_batch_classified`、
  `update_many_by_key_classified`、
  `update_by_key_classified`、
  `delete_many_by_key_classified`、
  `delete_by_key_classified`、
  `sync_rows_gen_classified`、
  `sync_rows_classified`、
  `upsert_changed_rows_classified`、
  `sync_hashes_classified`、
  `list_key_hashes_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。
  corrupt=段/索引校验失败，io=懒读 OS
  拒绝，other=无表/无列/无声明索引/重复
  键/无行/列数不符/候选重复/单元格与 FK
  拒绝/基文件被替换。分类在失败产生处定，
  不事后解析消息；内部核改 classified
  （keyed_prepare 用 index_entries_for_key_
  classified、sync 小子集探针同、apply 步
  用 keyed classified 双子、insert 拒绝归
  other），字符串版一律包装、消息逐字
  不变。
- journal 重放 B/E 帧（replay hook 改
  classified 返回）与 existing-hash 的
  index-cache 构建改透传 kind：load 的双
  前缀消除（单前缀，测试钉死），io/other
  不再误报 corrupt。这是本阶段唯一旧消息
  变化，仅限此前双前缀/误分类形。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（11 个 classified 入口）。

### 诚实界

- 域 getter（kv_get、session_* 等返回
  option/字符串的既有面）、sqlite_file 的
  MATCH/导入导出错误仍未分类；insert/
  delete_where 等非 keyed 写入口仍是字符串
  面（sync apply 内 insert 拒绝归 other，
  但 insert 本身未加双子）。FK 检查与
  cascade 拒绝归 other，未单独造 FK 形
  测试（归类在产生处、消息不变）。
- clean 流式 existing-hash 路径不验索引
  块校验和（既有语义）：块损坏在该路径
  仍不可见，overlay/cache 路径才报
  corrupt；分类不改变可见性。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase86 35/35 ok（成功
  等价、无表/无列/无索引/无行/重复键/
  列数不符/重复候选 other、段行与索引块
  corrupt 单前缀、删基文件 io、基文件
  替换 other、B/E 重放单前缀、4 线程
  classified update hammer 干净；每形断言
  kind 且 classified message 与字符串版
  逐字相同）。修前同 fixture：双前缀 +
  裸字符串（见复现）。
- phase19-85 基线 2336 逐个亲跑全过
  （phase77 序列内 18/18）；加 phase86
  共 2371。显式 sqlite 子集 10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion
  合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十五阶段清单不变；本阶段只补
  keyed 写/sync 错误分类，无格式与覆盖面
  变化。候选尾巴余：增量压实、重复强制
  键双文档语义、doclist index 页性能。

## 第八十七阶段（2026-12-24，通用写/身份 getter 错误分类）

选题理由：四个候选中边际最高。域 getter/sqlite_file
分类是 phase85/86 诚实界点名的直接续作；其中身份
getter（kv/machine/account_state）把损坏/IO 吞成
None/[]、与缺失不可区分，比裸字符串更危险，先收
这一组加通用非 keyed 写（create_table/insert/
delete_where，phase86 诚实界点名），通用 Duck_db
入口分类至此收口。增量压实要动快照格式与崩溃
恢复、重复强制键双文档 phase81 已评面过大、
doclist index 页只是 sqlite 侧寻道性能。只合成
数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

kv 200 行 + machine/account_state 各一行落盘：
段行字节翻转后 kv_get 报 None、与缺失键同形，
kv_rows/kv_scan_prefix 报 0 行；删基文件后 kv_get
None、machine_all 0 行、account_state_get None；
无 kv 表 kv_get 亦 None。delete_where 损坏报裸
字符串 `corrupt db file: frame checksum mismatch`，
insert 无表/create_table 已存在同为裸字符串。
调用方无法区分文件损坏、OS 拒绝、形状拒绝与
真缺失。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子：`create_table_classified`、
  `insert_classified`、`delete_where_classified`、
  `kv_get_classified`、`kv_scan_prefix_classified`、
  `kv_rows_classified`、`machine_all_classified`、
  `account_state_get_classified`，kind 复用 phase71
  的 error_kind（不新增构造子）。corrupt=段校验
  失败，io=懒读 OS 拒绝，other=无表/已存在/界/
  列数不符/FK 拒绝/基文件被替换；kv_get 缺失键
  是 Ok None、与错误严格分开。分类在失败产生处
  定，不事后解析消息；FK 检查/cascade 与
  check_cells 同步改 classified 核（懒读父/子表
  的 corrupt/io 不再压成字符串），新增 classified
  keyed hook 双子（同 phase42 门控）。字符串/
  option/list 版一律包装、消息与吞错行为逐字
  不变。
- 新 db-first 入口按 phase84 规矩同步加 per-db
  锁包装（8 个 classified 入口）。

### 诚实界

- 其余域 getter（session_*/project_*/account_* 等
  返回 option/list 的既有面）与 sqlite_file 的
  MATCH/导入导出错误仍未分类；域写入口
  （kv_set/session_v2_upsert 等）仍是字符串面，
  其内部 insert/delete_where 拒绝消息不变但 kind
  未透传。fk_check_parent_key（map_rows_journal
  更新路径）未改 classified。
- insert 本身不 materialize 目标表（overlay 语义
  不变）：目标段损坏在 insert 面仍不可见、后续
  读/删才报 corrupt；分类不改变可见性。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase87 29/29 ok（成功等价、
  缺失键 Ok None、已存在/名界/无表/列数/FK
  other、无表 getter other 且旧面仍吞、段行
  corrupt、删基文件 io、基文件替换 other、
  4 线程 classified kv_get+insert hammer 干净；
  每形断言 kind 且 classified message 与字符串版
  逐字相同）。修前同 fixture：吞错同形 + 裸
  字符串（见复现）。
- phase19-86 基线 2371 逐个亲跑全过（phase77
  序列内 18/18）；加 phase87 共 2400。显式
  sqlite 子集 10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十六阶段清单不变；本阶段只补通用写与
  身份 getter 错误分类，无格式与覆盖面变化。
  候选尾巴余：其余域 getter/sqlite_file 分类、
  增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第八十八阶段（2026-12-24，核心域 getter 错误分类）

选题理由：四个候选中边际最高。域 getter 分类是
phase85-87 诚实界点名的直接续作，且核心域 getter
（session/project/account）把损坏/IO 吞成 None/[]/
false、与缺失不可区分，比 sqlite_file 的裸字符串
更危险；增量压实要动快照格式与崩溃恢复、重复强制
键双文档 phase81 已评面过大。本阶段收核心组 14 个
入口，其余域 getter（workspace/event/credential 等）
留待后续同法。只合成数据（账号 token 为合成串），
未碰真实 opencode.db。

### 复现（修前，合成数据）

project 200 行落盘：段行字节翻转后 project_get 报
None、与缺失同形，project_all 报 0 行（select_all
同期报 `corrupt db file: frame checksum mismatch`）；
删基文件后 project_get None、project_all/
session_v2_all/account_all 0 行；无表 project_get
None、account_list 0 行、session_v2_exists false。
调用方无法区分文件损坏、OS 拒绝、形状拒绝与真
缺失。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 14 个：`session_message_all/
  get/list_classified`、`session_v2_all/get/exists_
  classified`、`project_all/get_classified`、
  `account_all/get/list_classified`、
  `control_account_all/get/list_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。corrupt=段/
  索引校验失败，io=懒读 OS 拒绝，other=无表/基文件
  被替换；缺失行是 Ok None/[]/false、与错误严格
  分开。分类在失败产生处定，不事后解析消息；
  option/list/bool 版一律包装、吞错行为逐字不变。
- 内部核同步 classified：`keyed_first_classified`、
  `keyed_list_classified`、`scan_list_by_classified`
  （无表/无列 other、materialize kind 透传）与
  classified meta hook（同 phase42 门控，供
  session_v2_exists）。session_message_get 的索引
  构建改走 classified 扫描：classified 失败不缓存
  空索引（可重试），历史版经 cache_empty_on_error
  开关保持旧缓存语义逐字（scan 失败缓存空索引、
  keyed 失败不缓存）。
- 新 db-first 入口按 phase84 规矩同步加 per-db 锁
  包装（14 个双子 + 4 个核/hook 入口 +
  session_message_get_gen）。

### 诚实界

- 其余域 getter（workspace/project_directory/
  worktree/space/instruction_*/session_inbox/job/
  event/session_asset/artifact/automation/blob*/
  codemode_*/session_part/credential/env_secret/
  permission/event_sequence 等）与 sqlite_file 的
  MATCH/导入导出错误仍未分类；域写入口
  （session_v2_upsert/project_upsert/account_insert
  等）仍是字符串面，其内部 getter 吞错语义不变。
- session_v2_exists 的 covering meta 路径不读行
  字节：行损坏在 exists 面仍不可见（Ok true，
  phase29 既有语义，测试钉死）；索引段/基文件层
  失败才报 corrupt/io/other。
- session_message_get 在 sm_index 已构建时从内存
  回答（Ok），外部文件此后损坏不可见（既有缓存
  语义）；历史版 scan 失败缓存的空索引同样使后续
  classified get 答 Ok None——先调历史版的调用方
  须知此界，classified 先行则不缓存、可重试。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase88 36/36 ok（成功等价、缺失
  Ok None/[]/false、无表 other 且旧面仍吞、五表
  段行 corrupt、exists meta 可见性、删基文件 io、
  基文件替换 other、4 线程 classified
  project_get+exists hammer 干净）。修前同 fixture：
  吞错同形（见复现）。
- phase19-87 基线 2400 逐个亲跑全过（phase77
  序列内计时红 17/18，单独复跑 18/18）；加 phase88
  共 2436。显式 sqlite 子集 10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十七阶段清单不变；本阶段只补核心域
  getter 错误分类，无格式与覆盖面变化。候选尾巴
  余：其余域 getter/域写与 sqlite_file 分类、
  增量压实、重复强制键双文档语义、doclist index
  页性能。

## 第八十九阶段（2026-12-24，结构/身份二线域 getter 错误分类）

选题理由：四个候选中边际最高。域 getter 分类是
phase85-88 诚实界点名的直接续作；本阶段收结构/身份
二线六域，其中 credential/env_secret 把损坏吞成
「无此凭据」最危险——调用方可能据此重新登录并覆盖
存量凭据。增量压实要动快照格式与崩溃恢复、重复强制
键双文档 phase81 已评面过大、sqlite_file 分类面仍
大于本组。只合成数据（凭据/密钥值为合成串），未碰
真实 opencode.db。

### 复现（修前，合成数据）

六表各 200 行落盘：workspace 段行字节翻转后
workspace_get 报 None、workspace_all 报 0 行
（select_all 同期报 `corrupt db file: frame checksum
mismatch`）；删基文件后 credential_get None、
env_secret_all 0 行、space_get None、worktree_list
0 行；无表 workspace_get None、credential_all 0 行、
project_directory_list 0 行。调用方无法区分文件
损坏、OS 拒绝、形状拒绝与真缺失。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 17 个：`workspace_all/get_
  classified`、`project_directory_all/list/get_
  classified`、`worktree_all/list/find_classified`、
  `space_all/get/meta_rows/data_rows_classified`、
  `credential_all/get/list_integration_classified`、
  `env_secret_all/get_key_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。corrupt=段/
  索引校验失败，io=懒读 OS 拒绝，other=无表/基文件
  被替换；缺失行是 Ok None/[]、与错误严格分开。
  分类在失败产生处定，不事后解析消息；option/list
  版一律包装、吞错行为逐字不变。
- 内部核同步 classified：新增 `p15_all_classified`
  （credential/env_secret 的 all 经它；其余 p15 域
  仍走历史吞错形 p15_all，待各自双子），get/list
  复用 phase88 的 keyed_first_classified/
  keyed_list_classified，排序/过滤在 Result.map 内
  与旧面同序。
- 新 db-first 入口按 phase84 规矩同步加 per-db 锁
  包装（17 个双子 + p15_all_classified 核）。

### 诚实界

- 其余域 getter（instruction_*/session_inbox/job/
  event/session_asset/artifact/automation/blob*/
  codemode_*/session_part/permission/event_sequence
  等）与 sqlite_file 的 MATCH/导入导出错误仍未
  分类；域写入口（workspace_upsert/credential_put/
  env_secret_put 等）仍是字符串面，其内部 getter
  吞错语义不变。
- space_meta_rows 经 space="" 键控路径只读 meta 行：
  data 行损坏在 meta 面不可见（既有键控可见性，
  本阶段未单独钉此面；测试以 meta 行自身损坏钉
  corrupt 面），反之亦然。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase89 28/28 ok（成功等价、缺失
  Ok None/[]、无表 other 且旧面仍吞、六表段行
  corrupt 含 space meta 独立损坏、删基文件 io、
  基文件替换 other、4 线程 classified
  credential_get+space_get hammer 干净）。修前同
  fixture：吞错同形（见复现）。
- phase19-88 基线 2436 逐个亲跑全过（phase77 首轮
  序列内计时红 17/18，单独复跑 18/18，计数轮
  序列内亦全过）；加 phase89 共 2464。显式 sqlite
  子集 10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十八阶段清单不变；本阶段只补结构/身份
  二线域 getter 错误分类，无格式与覆盖面变化。
  候选尾巴余：其余域 getter/域写与 sqlite_file
  分类、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第九十阶段（2026-12-24，指令/收件箱/任务/事件域 getter 错误分类）

选题理由：四个候选中边际最高。域 getter 分类是
phase85-89 诚实界点名的直接续作；本阶段收指令/
收件箱/任务/事件六表，其中 instruction_entry 把损坏
吞成「无指令」会静默改变模型行为、session_inbox 吞成
「无排队消息」丢用户消息、job 吞成「无此任务」有
重跑风险、event 吞成「无事件」破重放一致性。增量
压实要动快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大、sqlite_file 分类面仍大于本组。
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

六表各 200 行落盘：instruction_entry 段行字节翻转后
instruction_entry_get 报 None、all/list 报 0 行
（select_all 同期报 `corrupt db file: frame checksum
mismatch`）；删基文件后 instruction_state_get None、
session_inbox_all 0 行、instruction_blob_get None、
job_all 0 行、event_get None；无表
instruction_entry_get None、session_inbox_list 0 行、
job_get None、event_list_aggregate 0 行。调用方无法
区分文件损坏、OS 拒绝、形状拒绝与真缺失。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 16 个：`instruction_entry_all/
  list/get_classified`、`instruction_state_all/get_
  classified`、`session_inbox_all/list/get_classified`、
  `instruction_blob_all/get_classified`、`job_all/get/
  list_session_classified`、`event_all/get/list_
  aggregate_classified`，kind 复用 phase71 的
  error_kind（不新增构造子）。corrupt=段/索引校验
  失败，io=懒读 OS 拒绝，other=无表/基文件被替换；
  缺失行是 Ok None/[]、与错误严格分开。分类在失败
  产生处定，不事后解析消息；option/list 版一律包装、
  吞错行为逐字不变。排序/过滤（inbox enqueued_seq、
  job created+notification_id、event seq+id）在
  Result.map 内与旧面同序。
- get/list 复用 phase88 的 keyed_first_classified/
  keyed_list_classified，all 走 select_all_classified，
  无新内部核。
- 新 db-first 入口按 phase84 规矩同步加 per-db 锁
  包装（16 个双子）。

### 诚实界

- 其余域 getter（session_asset/artifact/automation/
  blob*/codemode_*/session_part/permission/
  event_sequence 等）与 sqlite_file 的 MATCH/导入
  导出错误仍未分类；域写入口（instruction_entry_
  upsert/job_insert/event_insert 等）仍是字符串面，
  其内部 getter 吞错语义不变。
- event_sequence_get 仍是 option 面（event 域的
  seq/owner 读未随本阶段分类），与 event_* 双子
  并用时须知此界。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase90 25/25 ok（成功等价、缺失
  Ok None/[]、无表 other 且旧面仍吞、六表段行
  corrupt、删基文件 io、基文件替换 other、4 线程
  classified instruction_entry_get+event_get hammer
  干净）。修前同 fixture：吞错同形（见复现）。
- phase19-89 基线 2464 逐个亲跑全过（phase77 序列
  内 18/18）；加 phase90 共 2489。显式 sqlite 子集
  10/10。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第八十九阶段清单不变；本阶段只补指令/收件箱/
  任务/事件域 getter 错误分类，无格式与覆盖面变化。
  候选尾巴余：其余域 getter/域写与 sqlite_file
  分类、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第九十一阶段（2026-12-24，会话内容/权限/事件序列域 getter 错误分类）

选题理由：四个候选中边际最高。域 getter 分类是
phase85-90 诚实界点名的直接续作；本阶段收
session_part/session_asset/permission/event_sequence
四表，其中 session_part 是消息正文、损坏吞成空正文
会静默截断会话，session_asset 吞成无附件，
permission 吞成无已授权限，event_sequence 吞成
None 会令 append 序列归零、出重复 seq（phase90
诚实界点名 event_sequence_get 未随 event 域分类）。
增量压实要动快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大、sqlite_file 分类面仍大于本组。
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

四表各 200 行落盘：session_part 段行字节翻转后
session_part_get 报 None、list_message/all 报 0 行
（select_all 同期报 `corrupt db file: frame checksum
mismatch`），session_asset_get None、list_session
0 行，permission_list 0 行，event_sequence_get
None；删基文件后四表 getter 全 None/0 行；无表与
真缺失同为 None/0 行。调用方无法区分文件损坏、
OS 拒绝、形状拒绝与真缺失。session_part_count
在损坏/删基后仍报 200（表头计数，不读段）。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 11 个：`session_part_all/
  count/get/list_message/list_session/list_classified`、
  `session_asset_all/get/list_session_classified`、
  `permission_list_classified`、
  `event_sequence_get_classified`，kind 复用 phase71
  的 error_kind（不新增构造子）。corrupt=段/索引
  校验失败，io=懒读 OS 拒绝，other=无表/基文件被
  替换；缺失行是 Ok None/[]、与错误严格分开。分类
  在失败产生处定，不事后解析消息；option/list 版
  一律包装、吞错行为逐字不变（复现 fixture 修后
  重跑读数与修前逐字相同）。排序/过滤（part
  ordinal、asset seq+position+id、permission
  created）在 Result.map 内与旧面同序。
- get/list 复用 phase88 的 keyed_first_classified/
  keyed_list_classified/scan_list_by_classified，
  permission/event_sequence 复用 phase87 的
  keyed_rows_classified_opt + select_all_classified
  回退，all 走 select_all_classified/p15_all_
  classified，无新内部核。
- session_part_count_classified 只读表头 row_count：
  仅无表是 other，段损坏/删基文件仍 Ok 计数（与
  旧面同读数，测试钉死此界）。
- 新 db-first 入口按 phase84 规矩同步加 per-db 锁
  包装（11 个双子）。

### 诚实界

- 其余域 getter（artifact/automation/blob*/
  codemode_* 等）与 sqlite_file 的 MATCH/导入导出
  错误仍未分类；域写入口（session_part_insert/
  permission_insert_ignore/event_sequence_append
  等）仍是字符串面，其内部 getter 吞错语义不变
  （event_sequence_claim/release/append/upsert
  内部仍走旧面 get，损坏时仍按无行处理）。
- session_part_count 不验段：计数 Ok 不证明正文
  可读，须与 get/list 的 classified 结果并用。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase91 17/17 ok（成功等价、缺失
  Ok None/[]、无表 other 且旧面仍吞、四表段行
  corrupt 含 count 仍 Ok 200、删基文件 io、基文件
  替换 other、4 线程 classified session_part_get+
  event_sequence_get hammer 干净）。修前同
  fixture：吞错同形（见复现）。
- phase19-90 基线 2489 逐个亲跑全过（phase77 序列
  内全过）；加 phase91 共 2506。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite）。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十阶段清单不变；本阶段只补会话内容/权限/
  事件序列域 getter 错误分类，无格式与覆盖面变化。
  候选尾巴余：其余域 getter/域写与 sqlite_file
  分类、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第九十二阶段（2026-12-24，artifact/automation/blob 家族域 getter 错误分类）

选题理由：四个候选中边际最高。域 getter 分类是
phase85-91 诚实界点名的直接续作；本阶段收
artifact/automation/blob/blob_ref/blob_v2/blob_ref_v2
六表，其中 artifact 损坏吞成无此制品、automation
吞成无定时任务（漏跑/重跑风险）、blob/blob_v2 目录
吞成无此附件（重传、或 reclaim 把活字节当无引用），
blob_ref/blob_ref_v2 吞成无引用。增量压实要动快照
格式与崩溃恢复、重复强制键双文档 phase81 已评面
过大、sqlite_file 分类面仍大于本组。只合成数据，
未碰真实 opencode.db。

### 复现（修前，合成数据）

六表各 200 行落盘：逐表段行字节翻转后该表
get 报 None、all/list/list_session 报 0 行（其余表
仍 200，select_all 同期报 `corrupt db file: frame
checksum mismatch`）；删基文件后六表 getter 全
None/0 行、hash_exists/exists_blob 全 false；无表
与真缺失同为 None/0 行/false。blob_v2 行损坏时
hash_exists 仍 true、blob_ref_v2 行损坏时
exists_blob 仍 true（覆盖 meta 不读行字节）。调用
方无法区分文件损坏、OS 拒绝、形状拒绝与真缺失。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 18 个：`artifact_all/get/
  list_classified`、`automation_all/get/list_
  classified`、`blob_all/get/list_classified`、
  `blob_ref_all/list_session_classified`、`blob_v2_
  all/get/list/hash_exists_classified`、`blob_ref_v2_
  all/list_session/exists_blob_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。corrupt=段/
  索引校验失败，io=懒读 OS 拒绝，other=无表/基文件
  被替换；缺失行是 Ok None/[]/false、与错误严格
  分开。分类在失败产生处定，不事后解析消息；
  option/list/bool 版一律包装、吞错行为逐字不变。
  排序（artifact updated 降序、automation created
  升序、blob created 升序、blob_v2 created 降序、
  ref seq 升序）在 Result.map 内与旧面同序。
- get/list 复用 phase88 的 keyed_first_classified/
  keyed_list_classified/scan_list_by_classified，
  all 走 phase89 的 p15_all_classified，hash_exists/
  exists_blob 复用 phase88 的 keyed_meta_classified_
  opt + all_classified 回退，无新内部核。blob_ref
  list_session 的回退仍是全表 all（与旧面一致），
  blob_ref_v2 仍是 scan_list_by。
- hash_exists/exists_blob 覆盖 meta 不读行字节：
  行损坏仍 Ok true（phase88 session_v2_exists 可见
  性不变，测试钉死），删基文件 io、无表 other。
- 新 db-first 入口按 phase84 规矩同步加 per-db 锁
  包装（18 个双子）。

### 诚实界

- 其余域 getter（codemode_repl_* 等）与 sqlite_file
  的 MATCH/导入导出错误仍未分类；域写入口
  （artifact_put/automation_put/blob_put/blob_v2_
  update 等）仍是字符串面，其内部 getter 吞错语义
  不变（blob_v2_update 内部仍走旧面 get，损坏时
  仍按无行 Ok false 处理）。
- hash_exists/exists_blob 的 Ok true 不证明行可读，
  须与 get/list 的 classified 结果并用。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase92 20/20 ok（成功等价、缺失
  Ok None/[]/false、无表 other 且旧面仍吞、六表
  段行 corrupt 含 exists meta 仍 Ok true、删基
  文件 io、基文件替换 other、4 线程 classified
  artifact_get+hash_exists+ref_list hammer 干净）。
  修前同 fixture：吞错同形（见复现）。
- phase19-91 基线 2506 逐个亲跑全过（phase77 序列
  内 18/18）；加 phase92 共 2526。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite）。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十一阶段清单不变；本阶段只补 artifact/
  automation/blob 家族域 getter 错误分类，无格式
  与覆盖面变化。候选尾巴余：codemode_* 等其余域
  getter/域写与 sqlite_file 分类、增量压实、重复
  强制键双文档语义、doclist index 页性能。

## 第九十三阶段（2026-12-24，codemode_repl 域 getter 错误分类）

选题理由：四个候选中边际最高。codemode_repl 三表
是 phase85-92 域 getter 分类诚实界点名的最后一组
未收尾巴（全表核对：其余 *_all/_get/_list 域
getter 均已有 classified 双子）；其中
codemode_repl_session 损坏吞成无持久 REPL 状态，
后续 commit 无旧行可守 visible_seq 单调；
codemode_repl_blob_ref 损坏吞成无引用，正是
delete_unreferenced 会读成「全部 blob 皆垃圾」的
形状；codemode_repl_blob 损坏吞成无此 blob。
增量压实要动快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大、sqlite_file 分类面仍大于本组。
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

三表各 200 行落盘：逐表段行字节翻转后该表
get 报 None、all/list/list_session 报 0 行（其余表
仍 200，select_all 同期报 `corrupt db file: frame
checksum mismatch`）；删基文件后三表 getter 全
None/0 行；无表与真缺失同为 None/0 行。调用方
无法区分文件损坏、OS 拒绝、形状拒绝与真缺失。
（ref 行 hash 与 blob 行 hash 同值，fixture 翻
marker 第二处出现即 ref 段行，测试注释钉死。）

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 8 个：`codemode_repl_blob_
  all/get/list_classified`、`codemode_repl_blob_ref_
  all/list_session_classified`、`codemode_repl_
  session_all/get/list_classified`，kind 复用 phase71
  的 error_kind（不新增构造子）。corrupt=段/索引
  校验失败，io=懒读 OS 拒绝，other=无表/基文件被
  替换；缺失行是 Ok None/[]、与错误严格分开。分类
  在失败产生处定，不事后解析消息；option/list 版
  一律包装、吞错行为逐字不变。排序（blob hash 升序、
  ref hash 升序、session session_id 升序）在
  Result.map 内与旧面同序。
- get/list 复用 phase88 的 keyed_first_classified/
  keyed_list_classified，all 走 phase89 的 p15_all_
  classified，无新内部核。至此域 getter 分类收官：
  全部 *_all/_get/_list 域 getter 均有 classified
  双子。
- 新 db-first 入口按 phase84 规矩同步加 per-db 锁
  包装（8 个双子）。

### 诚实界

- sqlite_file 的 MATCH/导入导出错误仍未分类；域写
  入口（codemode_repl_blob_put/blob_ref_put/
  session_commit/copy_session/delete_unreferenced
  等）仍是字符串面，其内部 getter 吞错语义不变
  （session_commit 内部仍走旧面 get，损坏时
  visible_seq 单调仍无旧行可守；
  delete_unreferenced 内部仍走旧面 ref_all，ref
  损坏时仍按无引用处理——classified 双子已备，
  调用方改线不在本阶段）。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase93 12/12 ok（成功等价、缺失
  Ok None/[]、无表 other 且旧面仍吞、三表段行
  corrupt、删基文件 io、基文件替换 other、4 线程
  classified session_get+blob_get+ref_list hammer
  干净）。修前同 fixture：吞错同形（见复现）。
- phase19-92 基线 2526 逐个亲跑全过（phase77 计时
  断言序列内 17/18、单独复跑 18/18）；加 phase93
  共 2538。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十二阶段清单不变；本阶段只补
  codemode_repl 域 getter 错误分类，无格式与覆盖面
  变化，域 getter 分类至此收官。候选尾巴余：域写
  与 sqlite_file 分类、增量压实、重复强制键双文档
  语义、doclist index 页性能。

## 第九十四阶段（2026-12-24，codemode_repl 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase93 诚实界点名的直接续作；其中
codemode_repl 三表写入口不只是裸字符串面，
三个写入口内部吞 getter 错且会据此动手：
delete_unreferenced 在 ref 表损坏时把全部 blob
当垃圾删掉（数据丢失形），copy_session 静默拷
0 行报 Ok，blob_ref_put 重复插入已有对。
sqlite_file 分类面仍大于本组、增量压实要动快照
格式与崩溃恢复、重复强制键双文档 phase81 已评
面过大。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

三表各 200 行落盘，翻转 ref 段行字节后：
ref_all 报 0 行、blob_all 仍 200；
delete_unreferenced 报 Ok 200、blob_all 随之
0 行（200 个被引用 blob 全删）；copy_session
报 Ok ()、目标引用 0 行；blob_ref_put 已有对
报 Ok ()、ref 行数 200→201。blob 段损坏时
blob_put/blob_delete 报裸字符串 `corrupt db
file: frame checksum mismatch`，无表报
`no such table: ...`，删基文件报 `load: No
such file or directory`，三类失败调用方只能
匹配英文前缀区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 9 个：`codemode_repl_
  blob_put/delete_classified`、`codemode_repl_
  blob_ref_put/delete_session/copy_session_
  classified`、`codemode_repl_blob_delete_
  unreferenced_classified`、`codemode_repl_
  session_commit/put/delete_classified`，kind
  复用 phase71 的 error_kind（不新增构造子）。
  corrupt=段校验失败，io=懒读 OS 拒绝，
  other=无表/单元格界/FK 拒绝/基文件被替换。
  分类在失败产生处定，不事后解析消息；消息与
  旧面逐字相同（测试逐形钉死）。
- 双子内部读改走 classified getter 且失败即
  拒绝、什么都不写：GC 不再据损坏的 ref 表
  删 blob，copy 不再静默拷 0，ref_put 不再
  盲插重复对，session_commit 的 visible_seq
  单调守卫不再无旧行可守。旧面行为逐字不变
  （含吞错：旧 GC 损坏时仍删全部、旧 copy
  仍 Ok 拷 0、旧 ref_put 仍重复插入，测试
  钉死）——安全形是双子，调用方改线不在本
  阶段，不静默重定义旧面。
- 内部核同步 classified：p15_put/p15_delete
  改 classified 核（字符串版包装），并收
  phase87 诚实界的 fk_check_parent_key 与
  map_rows_journal（FK 拒绝 other、懒读子表
  corrupt/io 不再压成字符串）；其余域写经
  map_rows_journal/p15_put 的消息逐字不变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（9 个双子 + 4 个内部核）。

### 诚实界

- 其余域写入口（kv_set/session_v2_upsert/
  artifact_put 等）与 sqlite_file 的 MATCH/
  导入导出错误仍未分类；p15_insert 仍是
  字符串面。本阶段只收 codemode_repl 九个
  写入口。
- 旧面三个吞错写入口的危险形状仍在，须调用
  方改用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实 opencode.db
  未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase94 19/19 ok（成功等价
  含单调守卫与 GC 真删、九写无表 other 且
  旧面形状不变、FK/单元格界 other 且消息=
  旧面、ref 损坏双子拒绝零写而旧面三形钉死、
  blob/session 损坏 corrupt、删基文件 io、
  基文件替换 other、4 线程 classified
  blob_put+ref_put hammer 干净）。修前同
  fixture：GC 删全部 200、copy 拷 0、
  ref_put 200→201（见复现）。
- phase19-93 基线 2538 逐个亲跑全过（phase77
  计时断言序列内 17/18、单独复跑 18/18）；
  加 phase94 共 2557。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。/tmp 已满，
  本轮 TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十三阶段清单不变；本阶段只补
  codemode_repl 域写错误分类，无格式与覆盖面
  变化。候选尾巴余：其余域写与 sqlite_file
  分类、增量压实、重复强制键双文档语义、
  doclist index 页性能。

## 第九十五阶段（2026-12-24，身份域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94 诚实界点名的直接续作；本阶段收身份三表
kv/machine/account_state（phase87 getter 三件套）
的十个写入口，其中 kv_set 内部吞两个 getter 错
且会据此动手：kv 表损坏/基文件被删时读成「无此
键」，对已有键静默插重复行并重置 time_created
（静默覆盖形）；account_state_clear_active 把
损坏/无表/不可读读成「非当前账号」Ok false。
sqlite_file 分类面仍大于本组、增量压实要动快照
格式与崩溃恢复、重复强制键双文档 phase81 已评
面过大。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

kv/machine 各 200 行、account_state 单行落盘：
翻转 kv 段行字节后 kv_get 报 None，kv_set 已有
键报 Ok ()、行数 200→201（重复键）；删基文件后
kv_set 同样 Ok、201 行。account_state 段损坏、
无表、删基文件三种情形 clear_active 全报
Ok false，与真非当前账号不可区分。其余八个写
入口损坏报裸字符串 `corrupt db file: frame
checksum mismatch`、无表报 `no such table: ...`、
删基文件报 `load: No such file or directory`，
调用方只能匹配英文前缀区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 10 个：`kv_set/set_many/
  delete/delete_many_classified`、`machine_insert_
  ignore/set_key/delete_classified`、`account_state_
  set/clear/clear_active_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。corrupt=
  段校验失败，io=懒读 OS 拒绝，other=无表/单元格
  界/FK 拒绝/基文件被替换。分类在失败产生处定，
  不事后解析消息；消息与旧面逐字相同（测试逐形
  钉死），空批量 Ok ()/Ok 0 无表亦然、与旧面一致。
- kv_set/clear_active 双子内部读改走 classified
  getter 且失败即拒绝、什么都不写：kv_set 不再
  盲插重复键（且删除步失败不再被吞后照插），
  clear_active 不再把读失败报成 Ok false。旧面
  行为逐字不变（含吞错：旧 kv_set 损坏时仍 Ok
  插重复、旧 clear_active 仍 Ok false，测试钉死）
  ——安全形是双子，调用方改线不在本阶段，不静默
  重定义旧面。其余八个旧面改为双子的字符串包装，
  消息逐字不变；kv_set_many 内部 apply 改走
  kv_set_classified（预检已 materialize，成功路径
  与旧面等价）。
- 新 db-first 入口按 phase84 规矩同步加 per-db
  锁包装（10 个双子）。

### 诚实界

- 其余域写入口（session_v2_upsert/artifact_put/
  instruction_entry_*/account_*/control_account_*
  等）与 sqlite_file 的 MATCH/导入导出错误仍未
  分类；p15_insert 仍是字符串面。本阶段只收身份
  三表十个写入口。
- 旧面两个吞错写入口的危险形状仍在，须调用方
  改用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实 opencode.db
  未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase95 16/16 ok（成功等价含
  time_created 保留与 clear_active 真假、十写无表
  other 且旧面形状不变、FK/单元格界 other 且消息=
  旧面、三表段损坏双子拒绝零写而旧面吞错形钉死、
  删基文件 io、基文件替换 other、4 线程
  classified kv_set+machine_insert_ignore hammer
  干净）。修前同 fixture：kv_set 损坏/删基均 Ok
  200→201、clear_active 全 Ok false（见复现）。
- phase19-94 基线 2557 逐个亲跑全过（phase77
  计时断言首轮序列内 17/18、单独复跑 18/18，
  分段重跑序列内全过）；加 phase95 共 2573。
  显式 sqlite 子集 10/10（dune runtest 钉
  OPENCODE_KV_BACKEND=sqlite 的十个测试）。/tmp
  已满，本轮 TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十四阶段清单不变；本阶段只补身份域写
  错误分类，无格式与覆盖面变化。候选尾巴余：
  其余域写与 sqlite_file 分类、增量压实、重复
  强制键双文档语义、doclist index 页性能。

## 第九十六阶段（2026-12-24，instruction 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase95 诚实界点名的直接续作；本阶段收
instruction 三表（instruction_entry/
instruction_state/instruction_blob，phase90
getter 组）的九个写入口，其中六个内部吞
getter 错且会据此动手：
instruction_entry_copy_session 在 entry 表
损坏/无表/基文件被删时静默拷 0 行报 Ok
（fork seed 静默为空，数据丢失形），entry
upsert/insert_ignore 对已有 (session_id,key)
盲插重复行并重置 time_created，state
save_current/insert_ignore 盲插重复 session
行（epoch/initial 重置形），blob_put 盲插
重复 hash 行。sqlite_file 分类面仍大于本
组、增量压实要动快照格式与崩溃恢复、重复
强制键双文档 phase81 已评面过大。只合成
数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

三表各 200 行落盘（entry 全在 ses00001）：
翻转 entry 段行字节后 list 报 0 行、
copy_session 报 Ok ()、子会话 0 行；
upsert/insert_ignore 已有键均报 Ok ()、行数
200→201。state 段损坏时 save_current/
insert_ignore 已有 session 均 Ok、200→201；
blob 段损坏时 blob_put 已有 hash Ok、
200→201。无表时 copy_session 仍 Ok ()，
其余八个报裸字符串 `no such table: ...`；
删基文件后 copy 仍 Ok 拷 0、blob_put 仍 Ok
插重复 201，advance/delete 报裸字符串
`corrupt db file: frame checksum mismatch`
或 `load: No such file or directory`，调用
方只能匹配英文前缀区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 9 个：
  `instruction_entry_upsert/insert_ignore/
  copy_session/delete_session_classified`、
  `instruction_state_save_current/advance/
  insert_ignore/delete_session_classified`、
  `instruction_blob_put_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。
  corrupt=段校验失败，io=懒读 OS 拒绝，
  other=无表/单元格界/FK 拒绝/基文件被替换。
  分类在失败产生处定，不事后解析消息；消息
  与旧面逐字相同（测试逐形钉死，含 entry/
  blob 的 segment chunk 与 state 的 frame 两
  种损坏消息）。
- 六个吞错双子内部读改走 classified getter
  且失败即拒绝、什么都不写：copy 不再静默
  拷 0，upsert/insert_ignore/save_current/
  blob_put 不再盲插重复行。旧面行为逐字不
  变（含吞错：旧 copy 损坏/无表/删基仍 Ok
  拷 0、旧 upsert 等仍 Ok 插重复，测试钉
  死）——安全形是双子，调用方改线不在本
  阶段，不静默重定义旧面。其余三个旧面
  （entry/state delete_session、state
  advance）改为双子的字符串包装，消息逐字
  不变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（9 个双子）。

### 诚实界

- 其余域写入口（session_v2_upsert/
  artifact_put/account_*/control_account_*
  等）与 sqlite_file 的 MATCH/导入导出错误
  仍未分类；p15_insert 仍是字符串面。本阶
  段只收 instruction 三表九个写入口。
- 旧面六个吞错写入口的危险形状仍在，须调
  用方改用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实 opencode.db
  未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase96 20/20 ok（成功等价
  含 time_created/epoch/initial 保留与 copy
  真拷 201 行、九写无表 other 且旧面形状不
  变、FK/单元格界 other 且消息=旧面、三表
  段损坏双子拒绝零写而旧面吞错形钉死、删
  基文件 io、基文件替换 other、4 线程
  classified entry_upsert+blob_put hammer
  干净）。修前同 fixture：copy Ok 拷 0、
  五个盲插 200→201（见复现）。
- phase19-95 基线 2573 逐个亲跑全过（phase77
  计时断言序列内 17/18、单独复跑 18/18）；
  加 phase96 共 2593。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。TMPDIR 钉
  工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十五阶段清单不变；本阶段只补
  instruction 域写错误分类，无格式与覆盖面
  变化。候选尾巴余：其余域写与 sqlite_file
  分类、增量压实、重复强制键双文档语义、
  doclist index 页性能。

## 第九十七阶段（2026-12-24，account/control_account 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94–96 诚实界点名的直接续作；本阶段收
account/control_account 两表七个写入口，其中
五个内部吞 getter 错且会据此动手：两表
insert/upsert 在表损坏/基文件被删时盲插重复
键行（account.id、control_account
(email,url)，time_created 重置形），
control_account_set_active 静默报 Ok false
（目标行明明存在、active 切换无声丢失）。
两表带凭据列（本阶段只用合成字符串、未碰
真实凭据），重复行/重置的代价高于普通域。
session_v2 写组只有三个入口且 exists 元数据
路径部分设防，artifact_put 等已走 p15
classified 核心、无吞错；sqlite_file 分类面
仍大于本组、增量压实要动快照格式与崩溃
恢复、重复强制键双文档 phase81 已评面过大。
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

两表各 200 行落盘（合成 token 字符串）：
翻转 account 段行字节后 list 报 0 行，
insert/upsert 已有 id 均报 Ok ()、行数
200→201，delete 报裸字符串
`corrupt db file: frame checksum mismatch`。
control_account 段损坏时 insert/upsert 已有
(email,url) 均 Ok、200→201，set_active 已有
目标报 Ok false，delete 同样裸字符串。无表
时七个写入口全报裸字符串
`no such table: ...`。删基文件后 account/
control insert 与 account upsert 仍 Ok 插重复
（200→201→202）、set_active 仍 Ok false，
delete 报裸字符串
`load: No such file or directory`，调用方
只能匹配英文前缀区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 7 个：
  `account_insert/upsert/delete_classified`、
  `control_account_insert/upsert/set_active/
  delete_classified`，kind 复用 phase71 的
  error_kind（不新增构造子）。corrupt=段校验
  失败，io=懒读 OS 拒绝，other=无表/单元格
  界/UNIQUE 拒绝/基文件被替换。分类在失败
  产生处定，不事后解析消息；消息与旧面逐字
  相同（测试逐形钉死，含 UNIQUE 两条与
  delete 的 frame 损坏消息）。
- 五个吞错双子内部读改走 classified getter
  且失败即拒绝、什么都不写：insert/upsert
  不再盲插重复键行，set_active 不再静默
  Ok false。旧面行为逐字不变（含吞错：旧
  insert/upsert 损坏/删基仍 Ok 插重复、旧
  set_active 仍 Ok false，测试钉死）——安全
  形是双子，调用方改线不在本阶段，不静默
  重定义旧面。其余两个旧面（account/
  control_account delete）改为双子的字符串
  包装，消息逐字不变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（7 个双子）。

### 诚实界

- 其余域写入口（session_v2_upsert/touch、
  artifact_put/account 之外的 p15 域写、
  event_insert、job_*、session_inbox_* 等）与
  sqlite_file 的 MATCH/导入导出错误仍未
  分类；p15_insert 仍是字符串面。本阶段只收
  account/control_account 两表七个写入口。
- 旧面五个吞错写入口的危险形状仍在，须调
  用方改用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实 opencode.db
  与真实凭据未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase97 15/15 ok（成功等价
  含 time_created 保留、UNIQUE other 且消息
  =旧面、set_active 恰一 active 与缺失
  Ok false、七写无表 other 且旧面形状不变、
  单元格界 other 且消息=旧面、两表段损坏
  双子拒绝零写而旧面吞错形钉死、删基文件
  io、基文件替换 other、4 线程 classified
  account+control upsert hammer 干净）。修前
  同 fixture：四个盲插 200→201、set_active
  静默 Ok false（见复现）。
- phase19-96 基线 2593 逐个亲跑全过（phase77
  计时断言序列内 17/18、单独复跑 18/18）；
  加 phase97 共 2608。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。TMPDIR 钉
  工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十六阶段清单不变；本阶段只补
  account/control_account 域写错误分类，无
  格式与覆盖面变化。候选尾巴余：其余域写与
  sqlite_file 分类、增量压实、重复强制键双
  文档语义、doclist index 页性能。

## 第九十八阶段（2026-12-24，session_message 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94–97 诚实界点名的直接续作；本阶段收
session_message 六个写入口——核心消息内容面，
append 是 sqlite_store 真实调用路径、insert 是
v1_migration 路径。其中两个内部吞 getter/扫描
错且据此动手：insert 在消息段损坏时盲插重复
id 与重复 (session_id, seq) 行，append 无
meta 路径时 seq 重置为 0 盲插重复 id。job/
session_inbox 组同形但内容代价低一档；
sqlite_file 分类面仍大于本组、增量压实要动
快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

一会话 200 条消息落盘（seq 1–200）：翻转
msgbody00042 段行字节后 all 报 0 行。有持久
索引段时 append 已有 id 被 meta 路径拒绝、
append 新 id seq 仍 201（设防），但 insert
已有 id 与 insert 新 id 重复 seq 均报 Ok ()、
行数 200→202；update/delete/delete_session
报裸字符串 `corrupt db file: frame checksum
mismatch`。无索引段时 append 已有 id 与
append 新 id 均报 Ok 0（seq 重置）、行数
200→201。无表时六个写入口全报裸字符串
`no such table: session_message`。删基文件
后六写全报裸字符串 `load: No such file or
directory`（FK 父表读先失败、未盲插），基
文件被替换时 append 报带 inode 号的裸字符串，
调用方只能匹配英文前缀区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 6 个：
  `session_message_append/insert/
  insert_unchecked/update/delete/
  delete_session_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。
  corrupt=段校验失败，io=懒读 OS 拒绝，
  other=无表/单元格界/重复 id 与 seq/FK
  拒绝/基文件被替换。分类在失败产生处定，
  不事后解析消息；消息与旧面逐字相同（测试
  逐形钉死，含重复 id/seq 两条与 FK 一条）。
- 两个吞错双子内部读改走 classified 且失败
  即拒绝、什么都不写：insert 一次 classified
  扫描同答 id 与 (session_id, seq) 两查；
  append 探针序与旧面相同（缓存索引→meta→
  扫描），但 meta 错拒绝、不再落到吞错索引
  构建，扫描兜底走 classified 索引构建（失败
  不缓存空索引）。旧面 append/insert 行为
  逐字不变（含吞错：旧 insert 损坏仍盲插
  200→202、旧 append 无索引损坏仍 Ok 0，
  测试钉死）——安全形是双子，调用方改线
  不在本阶段，不静默重定义旧面。其余四个
  旧面改为双子的字符串包装，消息逐字不变。
- append 双子保留 meta 路径的 phase29 可见
  性：覆盖 meta 不读行字节，持久索引段下
  行损坏对 append 仍不可见（重复 id 拒绝、
  新 seq 201，测试钉死），insert 扫描则
  拒绝同一损坏。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（6 个双子）。

### 诚实界

- 其余域写入口（session_v2_upsert/touch、
  p15 域写、event_insert、job_*、
  session_inbox_* 等）与 sqlite_file 的
  MATCH/导入导出错误仍未分类；p15_insert
  仍是字符串面。本阶段只收 session_message
  六个写入口。
- 旧面 append/insert 的吞错危险形状仍在，
  须调用方改用双子才消除；本阶段不改旧面
  语义。append 双子在 meta 路径下不验行
  字节（phase29 可见性），行损坏要靠
  insert 扫描或读路径暴露。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase98 18/18 ok（成功等价
  含 append seq 201、重复 id/seq other 且
  消息=旧面、update/delete/delete_session
  计数、六写无表 other 且旧面形状不变、
  单元格界与 FK other 且消息=旧面、损坏
  有索引 insert/update/delete 拒绝零写而
  append meta 形与旧 insert 盲插钉死、损坏
  无索引 append/insert 拒绝零写而旧 append
  seq 0 钉死、删基文件 io、基文件替换
  other、4 线程 classified append hammer
  seq 201–600 唯一）。修前同 fixture：insert
  盲插 200→202、append 无索引 Ok 0（见
  复现）。
- phase19-97 基线 2608 逐个亲跑全过（本轮
  phase77 序列内亦过）；加 phase98 共 2626。
  显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。TMPDIR 钉
  工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十七阶段清单不变；本阶段只补
  session_message 域写错误分类，无格式与
  覆盖面变化。候选尾巴余：其余域写与
  sqlite_file 分类、增量压实、重复强制键
  双文档语义、doclist index 页性能。

## 第九十九阶段（2026-12-24，session_v2/project 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94–98 诚实界点名的直接续作；本阶段收
session_v2/project 两表七个写入口——核心结构
面（session 是消息/收件箱/资产的 FK 父表，
project 是 session 的 FK 父表，两者都是
sqlite_store 真实调用路径），其中五个内部吞
getter/存在性错且据此动手：session_v2_upsert
无持久索引段时对损坏段盲插重复 id 行，
session_v2_touch 对存在行静默报 Ok false（损坏/
无表/删基同形，time_updated 更新无声丢失），
project insert_ignore/upsert/ensure 盲插重复
id 行（time_created/time_active 重置形）。
job/session_inbox/event 组内容代价低一档、
p15 域写已走 classified 核心无吞错；
sqlite_file 分类面仍大于本组、增量压实要动
快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

两表各 200 行落盘（session 全挂 prj00001）：
翻转 sestitle00042 段行字节后 all 报 0 行、
exists false，touch 已有 id 报 Ok false、
upsert 已有 id 报 Ok ()、行数 200→201，
delete 报裸字符串 `corrupt db file: frame
checksum mismatch`。有持久索引段时 exists
true、upsert 被 map 物化以同一裸字符串拒绝
（设防），但 touch 仍 Ok false。翻转
prjtitle00042 后 project insert_ignore/
upsert/ensure 已有 id 均报 Ok ()、行数
200→201→202→203，delete 同样裸字符串。无表
时 touch 报 Ok false，其余六个报裸字符串
`no such table: ...`。删基文件后 touch 仍
Ok false、project 三写仍各盲插（200→203）、
session upsert 新行与两 delete 报裸字符串
`load: No such file or directory`，调用方
只能匹配英文前缀区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 7 个：
  `session_v2_upsert/delete/touch_classified`、
  `project_insert_ignore/upsert/ensure/delete_
  classified`，kind 复用 phase71 的 error_kind
  （不新增构造子）。corrupt=段校验失败，
  io=懒读 OS 拒绝，other=无表/形状/单元格
  界/FK 拒绝/基文件被替换。分类在失败产生
  处定，不事后解析消息；消息与旧面逐字相同
  （测试逐形钉死，含形状两条与 FK 一条；
  project 段损坏时 session upsert 的 FK 父表
  读亦 corrupt、消息=旧面）。
- 五个吞错双子内部读改走 classified
  exists/getter 且失败即拒绝、什么都不写：
  session upsert 不再盲插重复 id，touch 不再
  静默 Ok false（无表亦 other 拒绝，与旧面
  Ok false 形状不同、测试钉死），project 三
  写不再盲插重复 id。旧面行为逐字不变（含
  吞错：旧 touch 损坏/无表/删基仍 Ok false、
  旧 session upsert 无索引损坏仍盲插、旧
  project 三写损坏/删基仍各盲插，测试钉
  死）——安全形是双子，调用方改线不在本阶
  段，不静默重定义旧面。其余两个旧面
  （session/project delete）改为双子的字符
  串包装，消息逐字不变。
- session upsert 双子保留 meta 路径的
  phase29 可见性：覆盖 meta 答存在性不读行
  字节，持久索引段下行损坏的拒绝来自
  map-rows 物化（corrupt，测试钉死）。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（7 个双子）。

### 诚实界

- 其余域写入口（workspace/project_directory/
  worktree/space、permission/event_sequence、
  session_inbox_*、job_*、event_*、
  session_asset_*、session_part_*、p15 域写
  等）与 sqlite_file 的 MATCH/导入导出错误
  仍未分类；p15_insert 仍是字符串面。本阶
  段只收 session_v2/project 七个写入口。
- 旧面五个吞错写入口的危险形状仍在，须调
  用方改用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实 opencode.db
  未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase99 18/18 ok（成功等价
  含 replace 保位、project upsert 只动
  vcs/updated、ensure active=0、七写无表
  other 且旧面形状不变、形状/单元格界/FK
  other 且消息=旧面、session 段损坏有/无
  索引双子拒绝零写而旧面吞错形钉死、
  project 段损坏双子拒绝零写而旧三写各盲
  插钉死、FK 父表读 corrupt、删基文件 io、
  基文件替换 other、4 线程 classified
  session upsert hammer 干净）。修前同
  fixture：session 盲插 200→201、touch 静默
  Ok false、project 三写 200→203（见复现）。
- phase19-98 基线 2626 逐个亲跑全过；加
  phase99 共 2644。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。TMPDIR 钉
  工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十八阶段清单不变；本阶段只补
  session_v2/project 域写错误分类，无格式
  与覆盖面变化。候选尾巴余：其余域写与
  sqlite_file 分类、增量压实、重复强制键双
  文档语义、doclist index 页性能。

## 第一百阶段（2026-12-24，workspace/project_directory/worktree/space 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94–99 诚实界点名的直接续作；本阶段收
workspace/project_directory/worktree/space
四表十三个写入口——phase89 getter 组的写面
（pd/worktree 是 project 的 FK 子表，
space 是 epoch/floor/tombstone 的同步面），
其中九个内部吞 getter 错且据此盲插重复 PK
行，workspace_touch 对存在行静默报 Ok
false。permission/event_sequence、
session_inbox/job/event/session_asset/
session_part 组内容代价低一档、p15 域写已
走 classified 核心无吞错；sqlite_file 分类
面仍大于本组、增量压实要动快照格式与崩溃
恢复、重复强制键双文档 phase81 已评面过
大。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

四表各 200 行落盘（space 另加 3 tombstone
共 203，pd/worktree 全挂 prj00001）：翻转
wsbind00042 段行字节后 all 报 0 行、touch
已有 id 报 Ok false、upsert 已有 id 报
Ok ()、行数 200→201，delete 报裸字符串
`corrupt db file: frame checksum mismatch`。
翻转 pdtype00042 后 pd upsert/insert_ignore
已有 PK 均报 Ok ()、行数 200→201→202。
翻转 wtstrat00042 后 worktree create 已有
PK 报 Ok true、行数 200→201。翻转
spval00042 后 space upsert/insert_ignore/
set_value 已有 PK 各盲插、upsert_batch 两
已有行各盲插，行数 203→208，purge 报同
裸字符串。无表时 touch 报 Ok false，其余
十二个报裸字符串 `no such table: ...`。
删基文件后 touch 仍 Ok false，workspace/
space 五写仍各盲插（ws 200→201、space
203→208），pd/worktree 两写靠 FK 父表读
以裸字符串 `load: No such file or
directory` 拒绝，调用方只能匹配英文前缀
区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 13 个：
  `workspace_upsert/touch/delete_classified`、
  `project_directory_upsert/insert_ignore/
  delete_classified`、`worktree_create/
  delete_classified`、`space_upsert/
  upsert_batch/insert_ignore/set_value/
  purge_tombstones_classified`，kind 复用
  phase71 的 error_kind（不新增构造子）。
  corrupt=段校验失败，io=懒读 OS 拒绝，
  other=无表/单元格界/FK 拒绝/行界/基文
  件被替换。分类在失败产生处定，不事后解
  析消息；消息与旧面逐字相同（测试逐形钉
  死，含单元格界与 FK 两条）。
- 九个吞错双子内部读改走 classified
  getter 且失败即拒绝、什么都不写：不再盲
  插重复 PK 行（epoch claim 的
  insert_ignore、floor 的 set_value 同理），
  touch 不再静默 Ok false（无表亦 other
  拒绝，与旧面 Ok false 形状不同、测试钉
  死）。space batch 双子先以 classified
  getter 逐行定存在性再动任何行（旧面把已
  有行误计为新行且逐行盲插）。purge 双子
  分类 tombstone 删除与 floor 写两步。旧
  面行为逐字不变（含吞错：旧 touch 损坏/
  无表/删基仍 Ok false、旧九写损坏仍各盲
  插、删基 ws/space 仍盲插而 pd/worktree
  裸 io，测试钉死）——安全形是双子，调用
  方改线不在本阶段，不静默重定义旧面。其
  余三个旧面（ws/pd/worktree delete）改
  为双子的字符串包装，消息逐字不变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（13 个双子）。

### 诚实界

- 其余域写入口（permission/
  event_sequence、session_inbox_*、job_*、
  event_*、session_asset_*、session_part_*、
  p15 域写等）与 sqlite_file 的 MATCH/导
  入导出错误仍未分类；p15_insert 仍是字符
  串面。本阶段只收 ws/pd/worktree/space
  十三个写入口。
- 旧面九个吞错写入口与 touch 的危险形状
  仍在，须调用方改用双子才消除；本阶段不
  改旧面语义。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase100 21/21 ok（成功
  等价含 ws/pd replace 保 created_at、
  worktree create 四形、space batch 重复
  PK 后写胜、purge floor meta 与重复
  purge、十三写无表 other 且旧面形状不
  变、单元格界/FK other 且消息=旧面、四
  表段损坏双子拒绝零写而旧面吞错形钉死、
  删基文件十三双子 io、基文件替换
  other、4 线程 classified space upsert
  hammer 干净）。修前同 fixture：九写盲
  插（space 203→208）、touch 静默 Ok
  false（见复现）。
- phase19-99 基线 2644 逐个亲跑全过
  （phase77 本轮 18/18，未见计时抖动）；
  加 phase100 共 2665。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第九十九阶段清单不变；本阶段只补
  workspace/project_directory/worktree/
  space 域写错误分类，无格式与覆盖面变
  化。候选尾巴余：其余域写与 sqlite_file
  分类、增量压实、重复强制键双文档语义、
  doclist index 页性能。

## 第一百零一阶段（2026-12-24，permission/event_sequence 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94–100 诚实界点名的直接续作；本阶段收
permission/event_sequence 两表八个写入口——
phase91 getter 组的写面（permission 是已授
权面，event_sequence 是 seq/owner claim 同
步面），其中 event_sequence_release 内部吞
getter 错、把读失败报 Ok false，claim/
append/upsert 同样经吞错 getter 探针、只靠
put 先物化才没重置 seq/抢 claim。session_
inbox/job/event/session_asset/session_part
组内容代价低一档、p15 域写已走 classified
核心无吞错；sqlite_file 分类面仍大于本组、
增量压实要动快照格式与崩溃恢复、重复强制
键双文档 phase81 已评面过大。只合成数据，
未碰真实 opencode.db。

### 复现（修前，合成数据）

两表各 200 行落盘（permission 全挂
prj00001，event_sequence seq=i、owner=
own%05d）：翻转 permres00042 段行字节后
list 报 0 行，insert_ignore 已有 id、update、
delete 全报裸字符串 `corrupt db file: frame
checksum mismatch`。翻转 own00042 后 get
报 None，release 已有 owner 报 Ok false（与
真非我方 claim 不可区分），claim 外人、
append、upsert only_raise、put 全报同裸字
符串——append 的外人 owner 拒绝与损坏同
形。无表时 release 报 Ok false，其余七写
报裸字符串 `no such table: ...`。删基文件
后 release 仍 Ok false，其余报裸字符串
`load: No such file or directory`，调用方
只能匹配英文前缀区分。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 8 个：
  `permission_insert_ignore/update/delete_
  classified`、`event_sequence_put/claim/
  release/append/upsert_classified`，kind
  复用 phase71 的 error_kind（不新增构造
  子）。corrupt=段校验失败，io=懒读 OS 拒
  绝，other=无表/单元格界/FK 拒绝/行界/基
  文件被替换/append 外人 owner。分类在失败
  产生处定，不事后解析消息；消息与旧面逐
  字相同（测试逐形钉死，含单元格界、FK 与
  owned-by 三条）。
- 四个 read-modify-write 双子（claim/
  release/append/upsert）内部读改走
  classified getter 且失败即拒绝、什么都不
  写：release 不再把损坏/无表/删基报 Ok
  false（无表亦 other 拒绝，与旧面形状不
  同、测试钉死），claim/append/upsert 不再
  经吞错探针。旧面行为逐字不变（含吞错：
  旧 release 三形仍 Ok false，测试钉死）—
  —安全形是双子，调用方改线不在本阶段，
  不静默重定义旧面。其余四个旧面
  （permission 三写、event_sequence_put）
  改为双子的字符串包装，消息逐字不变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（8 个双子）。

### 诚实界

- 其余域写入口（session_inbox_*、job_*、
  event_*、session_asset_*、session_part_*、
  p15 域写等）与 sqlite_file 的 MATCH/导
  入导出错误仍未分类；p15_insert 仍是字符
  串面。本阶段只收 permission/
  event_sequence 八个写入口。
- 旧面 event_sequence_release 的吞错形状
  仍在，须调用方改用双子才消除；本阶段不
  改旧面语义。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase101 14/14 ok（成功
  等价含 insert_ignore 保旧行、update 保
  created、claim 四形、append 外人 owner
  other 且消息=旧面、release 真/假、upsert
  only_raise 三形、八写无表 other 且旧面
  形状不变、单元格界/FK other 且消息=旧
  面、两表段损坏双子拒绝零写而旧面吞错形
  钉死、删基文件八双子 io、基文件替换
  other、4 线程 classified append 同
  aggregate hammer 干净且 seq 串行化至
  399）。修前同 fixture：release 三形 Ok
  false、其余七写裸字符串（见复现）。
- phase19-100 基线 2665 逐个亲跑全过
  （phase77 本轮亦过，未见计时抖动）；
  加 phase101 共 2679。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百阶段清单不变；本阶段只补
  permission/event_sequence 域写错误分类，
  无格式与覆盖面变化。候选尾巴余：其余域
  写与 sqlite_file 分类、增量压实、重复强
  制键双文档语义、doclist index 页性能。

## 第一百零二阶段（2026-12-24，session_inbox/job 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94–101 诚实界点名的直接续作；本阶段收
session_inbox/job 两表十个写入口，其中四个内部
吞 getter 错并据此动手：session_inbox_insert_
ignore 经吞错 all 探针，段损坏读成空收件箱、
已有 id 与 (session_id, enqueued_seq) 盲插重复；
job_insert/job_upsert 经吞错 get 探针盲插重复
notification_id（段损坏与删基文件皆然，job 无
FK 拦），job_update 把读失败报 Ok false、与真
无此 job 不可区分。event/session_asset/
session_part 组内容代价低一档、p15 域写已走
classified 核心无吞错；sqlite_file 分类面仍大
于本组、增量压实要动快照格式与崩溃恢复、重
复强制键双文档 phase81 已评面过大。只合成数
据，未碰真实 opencode.db。

### 复现（修前，合成数据）

两表各 200 行落盘（inbox 全挂 ses00001、seq=i；
job notification_id=ntf%05d）：翻转 pay00042
段行字节后 all 报 0 行，insert_ignore 已有 id
报 Ok、200→201，dup seq 新 id 再 Ok、202；
delete/set_delivery/set_wake/delete_session 全
报裸字符串 `corrupt db file: frame checksum
mismatch`。翻转 ttl00042 后 get 报 None，
job_insert 已有 id 报 Ok、200→201，upsert 再
Ok、202，update 已有 id 报 Ok false，delete/
delete_session 报同裸字符串。无表十写全报裸
`no such table: ...`。删基文件后 job_insert/
upsert 仍各盲插、update 仍 Ok false，inbox
insert_ignore 靠 FK 父读报裸
`load: No such file or directory`，其余同形。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 10 个：
  `session_inbox_insert_ignore/delete/set_
  delivery/set_wake/delete_session_classified`、
  `job_insert/upsert/update/delete/delete_
  session_classified`，kind 复用 phase71 的
  error_kind（不新增构造子）。corrupt=段校验
  失败，io=懒读 OS 拒绝，other=无表/单元格
  界/FK 拒绝/UNIQUE 重复/基文件被替换。分类
  在失败产生处定，不事后解析消息；消息与旧
  面逐字相同（测试逐形钉死，含单元格界、FK
  与 UNIQUE 三条）。
- 四个吞错双子内部读改走 classified getter
  且失败即拒绝、什么都不写：insert_ignore
  不再盲插重复、job_insert/upsert 不再盲插
  重复 notification_id、job_update 不再把损
  坏/删基报 Ok false。旧面行为逐字不变（含
  吞错：旧四入口盲插/Ok false 形测试钉死）
  ——安全形是双子，调用方改线不在本阶段，
  不静默重定义旧面。其余六个旧面改为双子
  的字符串包装，消息逐字不变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（10 个双子）。

### 诚实界

- 其余域写入口（event_*、session_asset_*、
  session_part_*、p15 域写等）与 sqlite_file
  的 MATCH/导入导出错误仍未分类；p15_insert
  仍是字符串面。本阶段只收 session_inbox/job
  十个写入口。
- 旧面四个吞错入口的危险形状仍在，须调用
  方改用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase102 14/14 ok（成功等
  价含 insert_ignore 双冲突保旧行、set_wake
  只标 synthetic、job UNIQUE other 且消息=
  旧面、upsert 保 created、update 真/假、十
  写无表 other 且旧面形状不变、单元格界/FK
  other 且消息=旧面、两表段损坏双子拒绝零
  写而旧面吞错形钉死、删基文件十双子 io、
  基文件替换 other、4 线程 classified
  insert_ignore hammer 干净至 600 行）。修
  前同 fixture：四吞错形盲插/Ok false、其
  余六写裸字符串（见复现）。
- phase19-101 基线 2679 逐个亲跑全过
  （phase77 计时序列内 17/18、单独复跑
  18/18）；加 phase102 共 2693。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零一阶段清单不变；本阶段只补
  session_inbox/job 域写错误分类，无格式与
  覆盖面变化。候选尾巴余：其余域写与
  sqlite_file 分类、增量压实、重复强制键双
  文档语义、doclist index 页性能。

## 第一百零三阶段（2026-12-24，event/session_asset 域写错误分类）

选题理由：四个候选中边际最高。域写分类是
phase94–102 诚实界点名的直接续作；本阶段收
event/session_asset 两表九个写入口，其中两个内部
吞 getter 错并据此动手：event_insert 经吞错
event_get 探针，段损坏读成无此 id、已有 id 盲插
重复；session_asset_put 经吞错 session_asset_get
探针，段损坏盲插重复 id 而非替换。session_part
组与 p15_insert 内容代价低一档（p15 域写已走
classified 核心、无吞错探针）；sqlite_file 分类面
仍大于本组、增量压实要动快照格式与崩溃恢复、重
复强制键双文档 phase81 已评面过大。只合成数
据，未碰真实 opencode.db。

### 复现（修前，合成数据）

两表各 200 行落盘（event 全挂 agg00001、data=
evd%05d；session_asset 全挂 ses00001/blb00001、
name=nam%05d）：翻转 evd00042 段行字节后 all 报
0 行、get 报 None，event_insert 已有 id 报 Ok、
200→201 盲插重复；delete/delete_aggregate/
delete_all 全报裸字符串 `corrupt db file: frame
checksum mismatch`。翻转 nam00042 后 all 报 0
行、get 报 None，session_asset_put 已有 id 报
Ok、200→201 盲插重复而非替换；delete/
delete_session/delete_message/clear_blob 全报同
裸字符串。无表九写全报裸 `no such table: ...`。
删基文件后九写全报裸 `load: No such file or
directory`——两吞错入口此处靠 FK 父读拦下未盲
插，但调用方只能匹配英文前缀区分损坏/io/无表。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 9 个：
  `event_insert/delete/delete_aggregate/delete_
  all_classified`、`session_asset_put/delete/
  delete_session/delete_message/clear_blob_
  classified`，kind 复用 phase71 的 error_kind
  （不新增构造子）。corrupt=段校验失败，io=懒读
  OS 拒绝，other=无表/单元格界/FK 拒绝/UNIQUE
  重复/基文件被替换。分类在失败产生处定，不事
  后解析消息；消息与旧面逐字相同（测试逐形钉
  死，含单元格界、FK 与 UNIQUE 三条）。
- 两个吞错双子内部读改走 classified getter 且
  失败即拒绝、什么都不写：event_insert 不再盲
  插重复 id、session_asset_put 不再盲插重复 id
  而非替换。旧面行为逐字不变（含吞错：旧两入
  口段损坏盲插形测试钉死）——安全形是双子，调
  用方改线不在本阶段，不静默重定义旧面。其余
  七个旧面改为双子的字符串包装，消息逐字不
  变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（9 个双子）。

### 诚实界

- 其余域写入口（session_part_*、p15 域写等）与
  sqlite_file 的 MATCH/导入导出错误仍未分类；
  p15_insert 仍是字符串面。本阶段只收
  event/session_asset 九个写入口。
- 旧面两个吞错入口的危险形状仍在，须调用方改
  用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase103 14/14 ok（成功等价
  含 event UNIQUE other 且消息=旧面、asset
  put 替换保行数、clear_blob 计数 201→0、九
  写无表 other 且旧面形状不变、单元格界/FK
  other 且消息=旧面、两表段损坏双子拒绝零写
  而旧面盲插形钉死、删基文件九双子 io 且旧
  面九写裸 io、基文件替换 other、4 线程
  classified event_insert hammer 干净至 600
  行）。修前同 fixture：两吞错形盲插重复、其
  余七写裸字符串（见复现）。
- phase19-102 基线 2693 逐个亲跑全过
  （phase77 计时序列内 17/18、单独复跑
  18/18）；加 phase103 共 2707。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零二阶段清单不变；本阶段只补
  event/session_asset 域写错误分类，无格式与
  覆盖面变化。候选尾巴余：其余域写与
  sqlite_file 分类、增量压实、重复强制键双
  文档语义、doclist index 页性能。

## 第一百零四阶段（2026-12-24，session_part 域写错误分类）

选题理由：四个候选中边际最高。全表核对剩余域
写：p15 族（artifact/automation/blob/blob_ref/
blob_v2/blob_ref_v2/credential/env_secret 约 25
个 put/delete）已走 classified 核心、只缺域表面；
session_part 七写是会话核心数据且含两个吞错形：
insert_unchecked 不物化本表、段损坏盲追加重复
PK 仍报 Ok，replace_message 经吞错 list 计数。
本阶段收 session_part 七写并补 p15_insert
classified 核心（最后一个字符串面 p15 核心）；
sqlite_file 分类面仍大于本组、增量压实要动快照
格式与崩溃恢复、重复强制键双文档 phase81 已评
面过大。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

session_part 200 行落盘（全挂 msg00001/ses00001、
ordinal 1..200、data=prt%05d）：翻转 prt00042
段行字节后 all 报 0 行、get 报 None，
insert_unchecked 已有 PK 报 Ok 盲追加；insert/
put/delete/delete_message/delete_session/
replace_message 全报裸字符串 `corrupt db file:
frame checksum mismatch`（replace 的旧行计数经
吞错 list 读成 0，靠 delete 步才拒绝）。无表七写
报裸 `no such table: session_part`，唯
replace_message 先验 FK 父行、报裸 `FOREIGN KEY
constraint failed: session_part.message_id ->
session_message`。删基文件后七写全报裸 `load:
No such file or directory`。调用方只能匹配英文
前缀区分损坏/io/无表，unchecked 盲追加更无信号。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 7 个：
  `session_part_insert/insert_unchecked/put/
  delete/delete_message/delete_session/
  replace_message_classified`，加核心
  `p15_insert_classified`（p15_insert 改为其字符
  串包装，blob_v2_insert 等既有调用方消息逐字
  不变）。kind 复用 phase71 的 error_kind（不
  新增构造子）。corrupt=段校验失败，io=懒读 OS
  拒绝，other=无表/单元格界/FK 拒绝/UNIQUE 重
  复/message_id 不匹配/基文件被替换。分类在失
  败产生处定，不事后解析消息；消息与旧面逐字
  相同（测试逐形钉死，含单元格界、FK、UNIQUE、
  mismatch 四条）。
- 两个吞错双子内部读改走 classified 且失败即
  拒绝、什么都不写：insert_unchecked 双子先物
  化本表再追加（insert_classified 本身不物化本
  表、只进懒 overlay，故双子显式物化），段损坏
  不再盲追加重复 PK；replace_message 双子旧行
  计数走 classified list、删除/重插走 classified
  形，校验顺序与旧面一致（mismatch/重复
  ordinal/单元格界/FK 先于无表）。旧面行为逐字
  不变（含吞错：旧 unchecked 段损坏盲 Ok、旧
  replace 吞错计数形测试钉死）——安全形是双
  子，调用方改线不在本阶段，不静默重定义旧
  面。其余五个旧面改为双子的字符串包装，消息
  逐字不变。
- 新 db-first 入口按 phase84 规矩同步加
  per-db 锁包装（7 个双子 + p15_insert 核心）。

### 诚实界

- 其余域写入口（p15 族 artifact/automation/
  blob/blob_ref/blob_v2/blob_ref_v2/credential/
  env_secret 的 put/delete 等）与 sqlite_file 的
  MATCH/导入导出错误仍未分类；p15 族核心已
  classified、只缺域双子表面。本阶段只收
  session_part 七个写入口与 p15_insert 核心。
- 旧面两个吞错入口的危险形状仍在，须调用方改
  用双子才消除；本阶段不改旧面语义。
- 未在 bear 真实图上验证；真实
  opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase104 12/12 ok（成功等价
  含 UNIQUE other 且消息=旧面、put 替换保行
  数、replace 200→3、七写无表 other 且旧面形
  状不变含 replace FK 先验、单元格界/FK/
  mismatch/重复 ordinal other 且消息=旧面、段
  损坏七双子拒绝零写而旧 unchecked 盲 Ok 形钉
  死、删基文件七双子 io 且旧面七写裸 io、基
  文件替换 other、4 线程 classified insert
  hammer 干净至 600 行）。修前同 fixture：
  unchecked 盲 Ok、其余六写裸字符串（见复现）。
- phase19-103 基线 2707 逐个亲跑全过；加
  phase104 共 2719。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。TMPDIR 钉工
  作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零三阶段清单不变；本阶段只补
  session_part 域写与 p15_insert 核心错误分
  类，无格式与覆盖面变化。候选尾巴余：p15 族
  域写表面与 sqlite_file 分类、增量压实、重复
  强制键双文档语义、doclist index 页性能。

## 第一百零五阶段（2026-12-24，p15 族域写错误分类）

选题理由：四个候选中边际最高。p15 族是域写分类
（phase94–104）唯一剩下的表面：核心自
phase94/104 起已 classified、只缺域双子，一次收
完即域写分类闭合；且含一个吞错形
blob_v2_update。sqlite_file 分类面仍大于本组、增
量压实要动快照格式与崩溃恢复、重复强制键双文档
phase81 已评面过大。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

八表（artifact/automation/blob/blob_ref/blob_v2/
blob_ref_v2/credential/env_secret）各 200 行落盘：
翻转 blob_v2 段 nam00042 行字节后 all 报 0 行、
get 报 None，blob_v2_update 已有 id 报 Ok false
——损坏与无此行不可区分、更新静默丢失；
blob_v2_put/insert/delete 全报裸字符串 `corrupt
db file: frame checksum mismatch`。无表时
artifact_put 报裸 `no such table: artifact`、
blob_v2_update 仍 Ok false。删基文件后
artifact_put/credential_delete 报裸 `load: No
such file or directory`、blob_v2_update 仍 Ok
false。调用方只能匹配英文前缀区分损坏/io/无表，
update 更无任何信号。

### 机制（无格式变更，DUCKDB7）

- 新增 classified 双子 23 个：artifact/automation/
  blob/blob_ref/blob_v2/blob_ref_v2/credential/
  env_secret 的全部 put/delete/insert/update 与
  delete_session/delete_hash/delete_blob/
  delete_project，kind 复用 phase71 的 error_kind
  （不新增构造子）。corrupt=段校验失败，io=懒读
  OS 拒绝，other=无表/单元格界/FK 拒绝/UNIQUE 重
  复/基文件被替换。分类在失败产生处定，不事后解
  析消息；消息与旧面逐字相同（测试逐形钉死，含
  单元格界、FK 与 UNIQUE 三条）。
- 吞错双子 blob_v2_update_classified 内部读改走
  classified getter 且失败即拒绝、什么都不写：段
  损坏/删基文件/无表不再报 Ok false。旧面行为逐
  字不变（含吞错：旧 update 三形 Ok false 测试钉
  死）——安全形是双子，调用方改线不在本阶段，不
  静默重定义旧面。其余 22 个旧面改为双子的字符
  串包装，消息逐字不变。
- 新 db-first 入口按 phase84 规矩同步加 per-db
  锁包装（23 个双子）。

### 诚实界

- 域写分类至此闭合；sqlite_file 的 MATCH/导入导
  出错误仍未分类。本阶段只收 p15 族 23 个写入口。
- 旧面 blob_v2_update 的吞错形状仍在，须调用方改
  用双子才消除；本阶段不改旧面语义。
- FK 父行存在性仍走 covering-meta（父段行损坏时
  存在性照答，phase27/88 既有可见性口径不变），
  本阶段未动。
- 未在 bear 真实图上验证；真实 opencode.db 未
  碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase105 16/16 ok（23 双子成功
  等价含 UNIQUE other 且消息=旧面、update 改名/
  缺行 Ok false、delete_session/hash/blob/project
  计数、23 写无表 other 且旧面形状不变含 update
  Ok false、单元格界/FK other 且消息=旧面、八表
  逐表段损坏双子拒绝零写而旧面裸字符串/update
  吞错形钉死、删基文件 23 双子 io 且旧面 22 裸
  io + update Ok false、基文件替换 23 双子
  other、4 线程 classified artifact_put hammer
  干净至 600 行）。修前同 fixture：update 三形吞
  错 Ok false、其余裸字符串（见复现）。
- phase19-104 基线 2719 逐个亲跑全过（phase77
  计时序列内 17/18、单独复跑 18/18）；加
  phase105 共 2735。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。TMPDIR 钉工作
  区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满
  足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零四阶段清单不变；本阶段只补 p15 族
  域写错误分类，无格式与覆盖面变化。候选尾巴
  余：sqlite_file 分类、增量压实、重复强制键双
  文档语义、doclist index 页性能。

## 第一百零六阶段（2026-12-24，sqlite_file 错误分类）

选题理由：三个候选中边际最高、风险可控。sqlite_file
的 MATCH/导入导出错误是 phase71–105 分类主线唯一剩
下的表面，且九个公开入口共用内部 `Bad` 异常，改它
携带 kind 即可一阶段闭合；增量压实要动快照格式与
崩溃恢复、重复强制键双文档面过大。只合成数据，
未碰真实 opencode.db。

### 复现（修前，合成数据）

自有写者造的合成 sqlite 文件上：坏 magic 的
read_schema/import_to_duck 报裸字符串 `not a sqlite
database file (bad magic)`、缺文件报裸
`<path>: No such file or directory`、编码字段改 9 报
裸 `unsupported text encoding 9 ...`、-journal 在场
报裸 `rollback journal present: ...`、导出目标已存
报裸 `sqlite export target exists, ...`、导出到缺
失目录报裸 `No such file or directory`。损坏/io/
不支持/拒绝四形不可区分，调用方只能匹配英文前缀。

### 机制（无格式变更，DUCKDB7）

- 九个返回 result 的公开入口全加 classified 双子：
  read_schema/read_tables/scan_table/with_tables（内层
  scan 亦 classified）/import_to_duck/
  write_options_of_sqlite_file/write_sqlite_file/
  write_sqlite_file_with_options/fts_match_query，kind
  复用 phase71 的 error_kind（不新增构造子）。旧面改
  为双子的字符串包装，消息逐字不变（diff 核对消息
  字符串集合不变，测试逐形钉死）。
- 分类在失败产生处定：内部 `Bad` 改携带
  classified_error，读者区校验失败（坏 magic、截断、
  WAL 头校验和、btree/overflow/影子索引结构不一致
  等 87 处）标 corrupt；完整但不读的形状（未知文本
  编码、保留 serial type、直扫虚拟表、WITHOUT ROWID
  键序不可定）标 unsupported；OS 拒绝（Sys_error/
  Unix_error）标 io；诚实拒绝（-journal 在场、导出
  目标已存、写者校验/界、MATCH 语法/权重）标
  other。incomplete-tail/lock-timeout 不产生：撕裂
  WAL 尾按 sqlite 恢复口径停在最后 commit（非错
  误），本组入口不取 sidecar 锁。
- 内部重抛的 Duck_db 失败保 kind：导出/MATCH 的
  select_all 与导入的 create_table 改走 classified
  核心（损坏 duck 段经 MATCH/写者双子仍报 corrupt，
  测试钉死）；import_rows 的界/形状拒绝为 other。
  虚拟表重建失败仍降级为 import_report 的命名
  skip、派生失败仍进 sor_skipped，理由字符串不变。
- db-first 双子（write_sqlite_file(_with_options)、
  fts_match_query）按 phase84 规矩加 per-db 锁包装；
  失败拒绝零写（校验失败/损坏 duck 不落导出文件，
  测试钉死）。

### 诚实界

- sqlite_file 分类至此闭合；调用方改线不在本阶段
  （sqlite_store 存量导入仍走旧面 with_tables）。
- dump_sql 返回字符串、无错误通道，未分类；其内
  select_all 失败仍以注释行写入 dump（既有形状）。
- 未在 bear 真实图上验证；真实 opencode.db 未
  碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase106 18/18 ok（九双子成功等
  价含写者字节相同、坏 magic/截断/WAL 损坏 corrupt
  且消息=旧面逐字、缺文件 io、编码/虚拟表直扫
  unsupported 含 with_tables 内层、-journal other、
  写者目标已存/校验 other 且零写、写者缺目录 io、
  MATCH 语法/权重/无表 other、损坏 duck 段经
  MATCH+写者双子 corrupt 且零写、4 线程 classified
  写者+MATCH hammer 干净）。修前同 fixture 全裸字
  符串（见复现）。
- phase19-105 基线 2735 逐个亲跑全过（phase77
  计时序列内 17/18、单独复跑 18/18）；加
  phase106 共 2753。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite）。TMPDIR 钉工作
  区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满
  足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零五阶段清单不变；本阶段只补
  sqlite_file 错误分类，无格式与覆盖面变化。候选
  尾巴余：增量压实、重复强制键双文档语义、
  doclist index 页性能。

## 第一百零七阶段（2026-12-24，Kv/Leader_lease 调用方改线）

选题理由：四个候选中边际最高。增量压实动快照格式
与崩溃恢复、重复强制键双文档面过大、doclist index
页只是性能；classified 双子（phase87/95）已备，但
lib/kv.ml 的真实调用方仍走旧吞错面——损坏时 lease
会被抢占、Kv.set 会盲插重复键，属活的数据丢失形，
且 lease 原子语义是合并门槛相关面。只合成数据，
未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 kv + 一行 owner-a 活租约的 duck 文件，翻转
lease 值内一字节（DUCKDB7 256B 子块校验，只坏该
子块）：Leader_lease.claim（owner-b）报 true 抢占成
功并落盘——kv_get 把损坏读成无租约、kv_set 盲插
重复键。翻转 kvval00042 一字节：Kv.set 报成功并
persist，文件被改（重复键行入 journal）；get/scan
静默 miss/空，与真缺失不可区分。set_many/remove/
remove_many 旧面已报裸字符串 corrupt 拒绝。

### 机制（无格式变更，DUCKDB7）

- lib/kv.ml 全部 duck 调用改 classified 双子：
  get/set/set_many/remove/remove_many/scan 与
  Leader_lease claim/release 的读+写共十处，无一处
  再走 plain 吞错面。
- 形状不变：get 仍 option、scan 仍空表、写仍
  dropped + stderr 注记且消息逐字不变（e.message）；
  区别是损坏读现在 stderr 报失败（不再静默 miss），
  Kv.set 损坏时拒绝零写（不再盲插重复键+落盘）。
- lease claim 读到 classified Error 直接 false 并
  stderr 拒绝——不可读不等于无租约，永不抢占；
  release 读/写失败同样 stderr 拒绝、不删行。
  sqlite 路径逐字不变。

### 诚实界

- 只改 Kv 一族调用方；其余 store（codemode_repl
  GC/copy、instruction copy、blob 等）仍走旧面，
  其吞错危险形（GC 据损坏 ref 表删 blob、copy
  静默拷 0 等）须逐族改线才消除。
- get/scan 失败仍以 miss/空返回（API 形状所限），
  只是不再静默：stderr 有分类消息，调用方仍无法
  程序化区分。
- 未在 bear 真实图上验证；真实 opencode.db 未
  碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase107 20/20 ok（干净 duck
  get/set/set_many/remove/remove_many/scan 与
  lease 抢占拒绝/同主重抢/过期可抢/释放可抢；
  损坏 lease 行 claim 拒绝零写、release no-op 文件
  逐字不变；损坏 kv 行 get miss/scan 空形状不变、
  set/set_many/remove/remove_many 全 dropped 文件
  逐字不变、直载仍 classified corrupt；显式
  sqlite lease/Kv 语义不变）。修前同 fixture
  claim 抢占 true 并落盘、Kv.set 改文件（见复现）。
- phase19-106 基线 2753 逐个亲跑全过（phase77
  本轮序列内亦过）；加 phase107 共 2773。显式
  sqlite 子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录并
  清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满
  足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零六阶段清单不变；本阶段只改 Kv 调用
  方改线，无格式与覆盖面变化。候选尾巴余：其余
  store 调用方改线（codemode/instruction/blob
  等）、增量压实、重复强制键双文档语义、
  doclist index 页性能。

## 第一百零八阶段（2026-12-24，blob 家族调用方改线）

选题理由：其余 store 调用方改线中数据丢失形最重的一
族。codemode_repl 的 GC/copy 经真实调用方时先删 ref
会先报错中止（只剩内存部分删除待下次 persist 泄漏
与 ref_put 重复插入），instruction copy 是静默拷 0；
blob 家族的活路径直接删文件：blob_ref_v2 索引损坏时
blob_v2_remove 把「不可读」读成「无引用」、删掉在用
catalog 行，Blob_store.remove 随即 unlink 其文件；
blob_v2 hash 索引损坏时 hash_exists_result 报 Ok
false，reclaim unlink 仍有行的文件——正是该 result
形注释明说要防的结局。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

200 行/表 blob 家族 duck 文件。翻转 blob_ref_v2
blob_id 索引内一字节：exists 读 false、blob_v2_remove
删行落盘，Blob_store.remove 报成功并 unlink 文件。
翻转 blob_v2 hash 索引一字节：hash_exists_result 报
Ok false，reclaim unlink 文件。翻转 blob_v2 行一字
节：update 报 Ok false 静默丢更新。翻转 blob 行：
ref_put 把损坏误报 FOREIGN KEY。blob/blob_v2 delete
级联在 ref 行损坏时修前已被 raw FK 父键检查挡住
（钉住）。修前新测试 24/30，六处危险形全红。

### 机制（无格式变更，DUCKDB7）

- lib/blob_family_store.ml 全部 duck 调用改 classified
  双子（phase88/92/105）：blob/blob_ref/blob_v2/
  blob_ref_v2 的 get/list/exists/put/insert/update/
  delete/delete_session/delete_hash/delete_blob/
  hash_exists 与 blob_v2_remove，共二十余处，无一处
  再走 plain 吞错面；fk_session/fk_blob/fk_blob_v2
  改 classified 父检查（真缺失 FK 消息逐字不变，
  父表损坏报损坏本身）。
- 形状不变：get/list/exists 仍 miss/空/false、写仍
  result 且消息逐字不变（e.message）；区别是损坏读
  现在 stderr 报失败（不再静默），hash_exists_result
  损坏报 Error（reclaim 重试不 unlink），update 损坏
  报 Error（不再 Ok false）。
- blob_v2_remove 全程 classified：exists/get 失败零
  写拒绝；删行前预检 session_asset 可读与 hash_exists
  可答，任一失败零写——不可读不等于无引用，永不凭
  猜 unlink。blob/blob_v2 delete 级联同样预检 ref
  （及 session_asset）表，级联失败传播不再 ignore。
  sqlite 路径逐字不变。

### 诚实界

- 只改 blob 家族一族调用方；codemode_repl（GC/copy/
  ref_put 重复/部分删除泄漏）、instruction（copy
  静默拷 0）等仍走旧面，须逐族改线才消除。
- get/list/exists 失败仍以 miss/空/false 返回（API
  形状所限），只是不再静默：stderr 有分类消息，调用
  方仍无法程序化区分；hash_exists 的 bool 形同理，
  result 形才是可区分面。
- covering-meta 可见性不变：blob_v2/blob_ref_v2 行
  损坏时 hash_exists/exists 经 meta 仍答 true（不读
  行字节，phase88 口径），本阶段不改该可见性。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase108 30/30 ok（干净 duck
  blob/blob_ref/blob_v2/blob_ref_v2 get/list/put/
  insert/update/remove 在用拒绝/无引用删除/hash 仍
  用/缺失、delete 级联、FK 拒绝消息逐字；损坏 ref
  索引 remove 拒绝零写、Blob_store.remove 拒绝保
  文件；损坏 hash 索引 hash_exists_result 报 Error、
  reclaim 保文件；损坏 blob_v2 行 get/list 形状不变、
  update 拒绝零写、hash meta 仍 true；损坏 ref 行
  blob/blob_v2 delete 拒绝零写；损坏 blob 行 put
  拒绝、ref_put 报损坏非 FK；显式 sqlite blob/
  blob_v2 语义不变）。修前同 fixture 24/30（见复现）。
- phase19-107 基线 2773 逐个亲跑全过（ok 行计数
  2773、FAIL 0；phase77 本轮序列内亦过）；加
  phase108 共 2803。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零七阶段清单不变；本阶段只改 blob 家族
  调用方改线，无格式与覆盖面变化。候选尾巴余：其余
  store 调用方改线（codemode/instruction 等）、增量
  压实、重复强制键双文档语义、doclist index 页性能。

## 第一百零九阶段（2026-12-24，sqlite_store blob 释放调用方改线）

选题理由：其余 store 调用方改线中数据丢失形最重的一
族。phase108 改了 blob_family_store，但会话/消息删除
路径在 lib/sqlite_store.ml 里仍经三个旧吞错助手到达
同一批文件：release_blob_files 把 blob_v2 hash 索引
损坏读成「无行命名此 hash」、unlink 仍被另一会话引用
的活文件；duck_release_refs 把 session_asset 表损坏
读成「无 asset 命名此 blob」、删掉在用 catalog 行
（文件随之被 unlink）；duck_referenced_hashes 吞错
静默。codemode_repl GC/copy 的真实路径先删 ref 会先
报错中止、instruction copy 是静默拷 0，均轻于活文件
unlink；增量压实动快照格式与崩溃恢复、重复强制键双
文档面过大、doclist index 页只是性能。只合成数据，
未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 blob_v2/blob_ref_v2 duck 文件，bv200042 另被
ses00002 引用。翻转 blob_v2 hash 索引一字节后
delete_message（br2msg00042）报 Ok true 并 unlink
hash42 的活文件（catalog 行仍在、ses00002 仍引用）。
200 行 session_asset（ses00002 命名全部 blob）翻转
assetkey00042 行字节后 remove_session ses00001 报
Ok，200 行 catalog 全删、活文件 unlink。翻转
blob_ref_v2 行字节时修前已不释放（hashes 读空）。
修前新测试 11/14，三处危险形全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml 三助手全改 classified 双子
  （phase88/92/105）：release_blob_files 的 hash 检查
  走 blob_v2_hash_exists_classified，只有 classified
  Ok false 才 unlink，Error stderr 报失败并保文件；
  duck_referenced_hashes 走 blob_v2/blob_ref_v2
  all_classified，失败形状仍 []（不凭猜释放）但不再
  静默；duck_release_refs 先预检 blob_ref_v2 与
  session_asset 两表 classified，任一失败 stderr 拒绝、
  助手内零写（catalog 行全保），ref 删除走 classified
  且任一失败即不删 catalog 行，复查 refs_left 走
  classified，catalog 删除走 classified 并报失败。
- 形状不变：三助手仍 unit/hash 列表，remove_session/
  delete_message 的 Ok/Not_found 形状逐字不变；外层
  删除仍删 session 本身（refs 随 FK 级联），拒绝只保
  catalog 行与文件。sqlite 路径逐字不变。

### 诚实界

- 只改 blob 释放三助手；codemode_repl（GC/copy/
  ref_put 重复/部分删除泄漏）、instruction（copy
  静默拷 0）等仍走旧面，须逐族改线才消除。
  remove_session 外层其余 ignore 删除（session_asset/
  codemode GC 等）仍旧面，本阶段未动。
- 失败仍以 unit/[] 返回（API 形状所限），只是不再
  静默：stderr 有分类消息，调用方仍无法程序化区分；
  保文件是泄漏方向，须修复损坏后重试删除才回收。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase109 14/14 ok（干净 sole
  remove 释放行+文件、shared 保行+文件、missing
  Not_found 形状；损坏 hash 索引 delete_message 保
  活文件+行；损坏 asset remove 保行+文件且 catalog
  200 行全保；损坏 ref 不释放；显式 sqlite remove
  Ok 后 Not_found）。修前同 fixture 11/14（见复现）。
- phase19-108 基线 2803 逐个亲跑（phase77 计时序列
  内 17/18、单独复跑 18/18）；加 phase109 共 2817。
  显式 sqlite 子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零八阶段清单不变；本阶段只改 sqlite_store
  blob 释放调用方改线，无格式与覆盖面变化。候选尾巴
  余：其余 store 调用方改线（codemode/instruction
  等）、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第一百一十阶段（2026-12-24，codemode_repl 调用方改线）

选题理由：其余 store 调用方改线中数据丢失形最重的一
族。phase94 已备 classified 双子并钉住 plain 吞错形，
但真实调用方仍走 plain：sqlite_store remove_session
的 duck 清理 ignore ref 删除错误后跑 plain GC——ref
表损坏读成「无引用」、删全部活 codemode blob 并落
盘；Codemode_repl_store 的 delete_persisted/fork 以
Result.bind 串联，中途失败虽不写文件、部分删除却留
在内存泄漏进下一次成功 persist；blob_ref_put 盲插
重复键、fork copy 静默拷 0。instruction copy 只是静
默拷 0；增量压实动快照格式与崩溃恢复、重复强制键
双文档面过大、doclist index 页只是性能。只合成数
据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 codemode session/blob、refs 全归 ses00002 的
duck 文件，翻转 ref 行一字节后 remove_session
ses00001 报 Ok 并把 200 行活 blob 全删落盘。refs 归
ses00001 时 delete_persisted/fork 文件当下不变，但
随后一次无关 blob_put persist 后 ses00001 行/fork
目标行已消失（部分删除泄漏）。同 fixture blob_ref_put
已有键对报 Ok 并落盘重复行。修前新测试 17/21，四
处危险形全红。

### 机制（无格式变更，DUCKDB7）

- lib/codemode_repl_store.ml 全部 duck 调用改
  classified 双子（phase93/94）：session/blob/ref 的
  get/list/commit/put/delete/ref_put/delete_session
  与 delete_persisted/fork/release_from，共十余处，
  无一处再走 plain 吞错面；fk_session 改 classified
  父检查（真缺失 FK 消息逐字不变，父表损坏报损坏
  本身）。
- delete_persisted/fork 先预检 session/blob/ref 三
  表 classified，任一失败 stderr 拒绝、零变异——不
  写文件，也不留部分删除进下一次 persist；fork 的
  copy 走 classified，不再静默拷 0 报 Ok。
- lib/sqlite_store.ml 两处 remove 清理（duck 分支与
  sqlite 分支的 duck 块）codemode session/ref 删除与
  GC 改 classified 助手：GC 拒绝保全部 blob（泄漏
  方向），失败 stderr 不再 ignore 静默。
- 形状不变：get/list 仍 miss/空、写仍 result 且消息
  逐字不变（e.message）、delete_persisted/fork/
  release_from/remove_session 形状逐字不变；区别是
  损坏读现在 stderr 报失败。sqlite 路径逐字不变。

### 诚实界

- 只改 codemode_repl 一族调用方；instruction
  （copy 静默拷 0、state/blob 旧面，含 sqlite_store
  内联双份）等其余 store 仍走旧面，须逐族改线才
  消除。remove_session 外层其余 ignore 删除
  （instruction/inbox/job/session_asset 等）仍旧面，
  本阶段未动。
- get/list 失败仍以 miss/空返回（API 形状所限），
  只是不再静默：stderr 有分类消息，调用方仍无法
  程序化区分；GC/复合拒绝是泄漏方向，须修复损坏
  后重试删除才回收。
- 预检消除的是损坏形部分删除；预检后仍可能中途
  失败的非损坏形（如 copy 插入界）部分变异仍在
  内存，同既有复合面口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase110 21/21 ok（干净 duck
  session get/list、commit 单调+FK 消息逐字、blob
  get/list/put/delete、ref put-ignore/list、fork 拷
  快照+refs、release_from keep/drop、delete_persisted
  GC 只保共享 blob；损坏 ref remove_session 保 200
  活 blob、delete_persisted/fork 零写且无部分删除
  泄漏、ref_put 拒绝文件逐字不变、ref_list 形状不
  变；损坏 blob/session get/list 形状不变、put/
  commit 拒绝零写、release_from 不删；显式 sqlite
  codemode 语义不变）。修前同 fixture 17/21（见
  复现）。
- phase19-109 基线 2817 逐个亲跑全过（ok 行计数
  2817、FAIL 0；phase77 本轮序列内亦过）；加
  phase110 共 2838。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百零九阶段清单不变；本阶段只改
  codemode_repl 调用方改线，无格式与覆盖面变化。
  候选尾巴余：其余 store 调用方改线（instruction
  等）、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第一百一十一阶段（2026-12-24，instruction 调用方改线）

选题理由：其余 store 调用方改线中 phase110 点名的下一
族。phase90/96 已备 classified 双子并钉住 plain 吞错
形，但真实调用方仍走 plain，且有两份：Instruction_store
与 sqlite_store 内联行分发。损坏 entry 表时 fork copy
静默拷 0 报 Ok、entry upsert/state save/insert_ignore/
blob put 盲插重复行；复合 instruction_values_save 先
persist blob 再写 state、instruction_fork_seed 先拷
entry 再 seed state，中途拒绝留部分种子泄漏进下一次
persist；remove_session 两处 instruction 删除 ignore
错误静默。增量压实动快照格式与崩溃恢复、重复强制键
双文档面过大、doclist index 页只是性能。只合成数据，
未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 session/entry/blob、199 行 state 的 duck 文件，
各翻转 entry/state/blob 一行一字节：entry_put 报 Ok
落盘重复行、entries_copy 拷 0 仍 persist、fork_seed
seed 了 state 却无 entry（部分种子）、state_save/
insert_ignore/blob_put 各落盘重复行、values_save 先
persist blob 再重复 state、fork_seed 在 state 损坏时
先拷 entry 落盘。修前新测试 13/25，十二处危险形全红
（state_advance plain 本已是 classified 包装、修前已
拒绝）。

### 机制（无格式变更，DUCKDB7）

- lib/instruction_store.ml 与 lib/sqlite_store.ml 内联
  双份全部 duck 调用改 classified 双子（phase90/96）：
  entry list/upsert/copy、state get/save_current/
  advance/insert_ignore、blob get/put，共十余处双份，
  无一处再走 plain 吞错面；fk_session 改 classified
  父检查（真缺失 FK 消息逐字不变，父表损坏报损坏
  本身）。
- entries_copy 先预检 entry 全表：keyed 父 list 可经
  索引成功而另一 chunk 已损坏，部分拷贝不得报 Ok。
- 复合 instruction_values_save（blob+state+FK 父检查）
  与 instruction_fork_seed（entry+state+FK 父检查）先
  预检所触全部表，任一失败 stderr 拒绝、零变异——不
  写文件，也不留部分种子进下一次 persist。
- remove_session 两处（duck 分支与 sqlite 分支的 duck
  块）instruction entry/state 删除改 classified 助手：
  拒绝保孤儿行（泄漏方向），失败 stderr 不再 ignore
  静默。
- 形状不变：entries/state_get/blob_get/values_load 仍
  空/miss、entry_put 仍 result 且消息逐字不变
  （e.message）、unit 写 dropped 措辞逐字不变、
  remove_session 形状逐字不变；区别是损坏读现在
  stderr 报失败。sqlite 路径逐字不变。

### 诚实界

- 只改 instruction 一族调用方；inbox/job/session_
  asset/event 等其余 store 仍走旧面，须逐族改线才
  消除。remove_session 外层其余 ignore 删除
  （inbox/job/session_asset/session_message/part 等）
  仍旧面，本阶段未动。
- get/list 失败仍以 miss/空返回（API 形状所限），
  只是不再静默：stderr 有分类消息，调用方仍无法
  程序化区分；删除拒绝是泄漏方向，须修复损坏后
  重试删除才回收。
- 单行写只查 keyed 读：损坏 chunk 之外的行写入仍可
  成功（journal 追加），同既有 classified 双子口径；
  全表预检只加在多行 copy 与复合面。预检后仍可能
  中途失败的非损坏形（如插入界）部分变异仍在内存，
  同既有复合面口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase111 25/25 ok（干净 duck
  entries/entry_put 更新保 created+FK 消息逐字、
  entries_copy、state get/save/advance/insert_ignore、
  blob get/put replace、values_load/save 往返、
  fork_seed 拷 entry+state；损坏 entry entries 形状
  不变、entry_put/entries_copy/fork_seed 拒绝零写且
  无部分种子泄漏、remove_session 形状不变且 state 与
  entry segment 保全；损坏 state get/load 形状不变、
  save/insert_ignore/advance/values_save/fork_seed
  零写且无部分 entry 泄漏；损坏 blob get/load 形状
  不变、blob_put/values_save 零写且无部分 state
  泄漏；显式 sqlite instruction 语义不变）。修前同
  fixture 13/25（见复现）。
- phase19-110 基线 2838 逐个亲跑（phase77 计时序列
  内 17/18、单独复跑 18/18）；加 phase111 共 2863。
  显式 sqlite 子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十阶段清单不变；本阶段只改 instruction
  调用方改线，无格式与覆盖面变化。候选尾巴余：其余
  store 调用方改线（inbox/job 等）、增量压实、重复
  强制键双文档语义、doclist index 页性能。

## 第一百一十二阶段（2026-12-24，session_inbox 调用方改线）

选题理由：其余 store 调用方改线中数据丢失形最重的一
族。job/event/session_asset 无真实 OCaml 调用方（只有
接线点），inbox 有：session_deep 的 persist/attach 与
server_gap 的 automation_rewake。phase102 已备
classified 双子并钉住 plain 吞错形，但真实调用方仍走
plain：insert_ignore 经吞错 all 探针，损坏段读成空
inbox、已有 id/(session_id,enqueued_seq) 盲插重复行；
list_all 损坏静默 []，attach_db 载不到 pending 行且
next_seq 复位、后续 seq 复用撞唯一索引形；rewake 三读
（inbox/automation/session_v2）全吞错，损坏静默压掉
重唤醒；remove_session 两处 inbox 删除 ignore 错误。
增量压实动快照格式与崩溃恢复、重复强制键双文档面过
大、doclist index 页只是性能。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

200 行 session/inbox（seq=i）+ 1 行 automation 指向
inb00001 的 duck 文件，翻转 inbox 行一字节后：
insert_ignore 已有 id、已有 (session,seq) 换新 id、
乃至全新行三形全报 dropped 无声并落盘（盲插进损坏
表）；list_all/rewake 静默空。delete/set_delivery/
set_wake 的 plain 本已是 classified 包装、修前已拒绝
并报 stderr。修前新测试 16/19，三处盲插全红。

### 机制（无格式变更，DUCKDB7）

- lib/session_inbox_store.ml 全部 duck 调用改
  classified 双子（phase102）：list/insert_ignore/
  delete/set_delivery/set_wake，无一处再走 plain 吞错
  面；fk_session 改 classified 父检查（真缺失 FK 消
  息逐字不变，父表损坏报损坏本身）。
- lib/server_gap.ml automation_rewake 三读改
  classified：inbox/automation 失败形状仍 []、
  session_v2 失败 revert_of 仍 true，但 stderr 报分
  类消息，不再静默压掉重唤醒。
- remove_session 两处（duck 分支与 sqlite 分支的
  duck 块）inbox 删除改 classified 助手：拒绝保孤儿
  行（泄漏方向），失败 stderr 不再 ignore 静默。
- 形状不变：list_all/rewake 仍空、unit 写 dropped 措
  辞逐字不变（e.message）、remove_session 形状逐字不
  变；区别是损坏读现在 stderr 报失败、insert_ignore
  拒绝零写。sqlite 路径逐字不变。

### 诚实界

- 只改 session_inbox 一族调用方（含 rewake 三读）；
  job/session_asset/event/session_part/session_message
  等其余 store 仍走旧面，须逐族改线才消除。
  remove_session 外层其余 ignore 删除（job/
  session_asset/session_message/part/blob_ref 等）仍
  旧面，本阶段未动。
- get/list 失败仍以空返回（API 形状所限），只是不再
  静默：stderr 有分类消息，调用方仍无法程序化区分；
  attach_db 损坏时仍载不到 pending 行、next_seq 仍
  复位，只是现在有 stderr 证据。删除拒绝是泄漏方
  向，须修复损坏后重试删除才回收。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase112 19/19 ok（干净 duck
  list_all 200 按 seq 序、insert_ignore 已有 id 与
  (session,seq) 忽略/新行插入/缺父 FK 丢弃、
  set_delivery/set_wake 只动自家 synthetic 行、
  delete、rewake 找到 pending session；损坏 inbox
  list_all/rewake 形状不变、insert_ignore 三形/
  delete/set_delivery/set_wake 拒绝零写、
  remove_session 形状不变且 inbox segment 保全；显
  式 sqlite inbox 语义不变）。修前同 fixture 16/19
  （见复现）。
- phase19-111 基线 2863 逐个亲跑全过（ok 行计数
  2863、FAIL 0，phase77 本轮序列内亦过）；加
  phase112 共 2882。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）；
  test_server_gap 亦过。TMPDIR 钉工作区临时目录并
  清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十一阶段清单不变；本阶段只改
  session_inbox 调用方改线，无格式与覆盖面变化。
  候选尾巴余：其余 store 调用方改线（job/
  session_asset/event 等）、增量压实、重复强制键双
  文档语义、doclist index 页性能。

## 第一百一十三阶段（2026-12-24，project 调用方改线）

选题理由：其余 store 调用方改线中真实调用方与级联
面最重的一族。job/session_asset/event/session_part
无真实 OCaml 调用方（只有接线点），project 有：
cli/cli_wire/server_gap/v1_migration 的父行 ensure、
commands 读、迁移导入，以及 sqlite_store 的
upsert_project/get_project/exists。phase99 已备
classified 双子并钉住 plain 吞错形，但真实调用方仍
走 plain：ensure/ensure_global/ensure_owner/
insert_ignore_full/upsert 经吞错 project_get 探针，
损坏段读成无此 project、已有 id 盲插重复行（重置
time_created/time_active）；get/all 静默 miss/[]。
最重是 Project_store.remove：session_v2_all 与
permission/project_directory/worktree 列表全吞错，
损坏子段读成无子行、project 照删留孤儿
session/permission；子行删除全 ignore 错误；project
段损坏要等 sessions 已删完才发现（部分级联）。
增量压实动快照格式与崩溃恢复、重复强制键双文档面
过大、doclist index 页只是性能。只合成数据，未碰
真实 opencode.db。

### 复现（修前，合成数据）

200 行 project + prj00001 下 session/permission/
project_directory/worktree/env_secret 子行的 duck
文件，翻转 project 行一字节后：ensure_result/
ensure/ensure_global/ensure_owner/insert_ignore_full/
upsert_project 六形全报 Ok 并落盘（盲插重复 id）；
remove 先删 sessions 再发现 project 段损坏。
翻转 permission 行一字节后 remove 照删 project 与
sessions、permission 成孤儿。翻转 session_v2 行时
remove 修前已零写（persist 校验挡下）但静默、且
内存变异留待下一次 persist。修前新测试 10/18，
八处危险形全红（读形状与干净语义修前已对）。

### 机制（无格式变更，DUCKDB7）

- lib/project_store.ml 全部 duck 调用改 classified
  双子（phase99）：ensure/insert_ignore 三形/all/
  get，无一处再走 plain 吞错面。
- lib/sqlite_store.ml 内联 project 三处改 classified：
  upsert_project、get_project、exists 的 project 分支
  （workspace 分支未动）。
- remove 级联先预检所触全部表（session_v2/project/
  permission/project_directory/worktree/env_secret
  全表 classified 扫描），任一失败 stderr 拒绝、零
  变异——不删 sessions、不删 project、不留孤儿。
  子行列表与删除改 classified，失败 stderr 不再
  ignore 静默；broken 后端保持历史静默 no-op。
- 形状不变：get/all/get_project/exists 仍 miss/[]/
  Ok None/Ok false、写 result 形状与消息逐字不变
  （e.message）、remove 形状逐字不变；区别是损坏读
  现在 stderr 报失败、写与级联拒绝零写。sqlite 路径
  逐字不变。

### 诚实界

- 只改 project 一族调用方（含 remove 级联预检）；
  permission_saved/project_directory_store/env_secret
  自身写面、worktree 内联面、workspace exists 分支
  仍走旧面，须逐族改线才消除。fk_project 探针
  （permission/project_directory/env_secret/worktree/
  session_v2 写面）仍 plain，损坏父表报 FK 形。
- get/list 失败仍以 miss/空返回（API 形状所限），
  只是不再静默：stderr 有分类消息，调用方仍无法
  程序化区分。remove 拒绝是泄漏方向，须修复损坏后
  重试才回收；预检后 remove_session 逐个删除中途
  失败的非损坏形部分变异仍在，同既有复合面口径。
- 单行写只查 keyed 读：损坏 chunk 之外的行写入仍可
  成功（journal 追加），同既有 classified 双子口径；
  全表预检只加在 remove 级联面。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase113 18/18 ok（干净 duck
  all_id_worktree 200、get/commands、get_project/
  exists、ensure 已有忽略/新行插入、ensure_global/
  owner/full 已有忽略/新行插入、upsert 更新 vcs 保
  worktree/name、remove 级联删 project/sessions/
  permission/project_directory/worktree/env_secret；
  损坏 project 读形状不变、六形写与 remove 拒绝零
  写；损坏 permission/session_v2 remove 零写无孤
  儿；显式 sqlite project 语义不变）。修前同
  fixture 10/18（见复现）。
- phase19-112 基线 2882 逐个亲跑（phase77 计时项
  序列内 17/18、单独复跑 18/18 亦有 17/18，计时抖
  动）；加 phase113 共 2900。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十二阶段清单不变；本阶段只改 project
  调用方改线，无格式与覆盖面变化。候选尾巴余：其
  余 store 调用方改线（permission/env_secret/
  worktree/job/session_asset/event 等）、增量压
  实、重复强制键双文档语义、doclist index 页性能。

## 第一百一十四阶段（2026-12-24，remove_session 外层级联改线）

选题理由：其余调用方改线中数据丢失形最重的一族。
permission_saved/env_secret 有真实调用方（cli/
server_gap），但单表盲插/静默丢的面小于
remove_session 外层级联：真实调用方
store_wiring/cli/project remove 全走它，一次触
session_v2 后代树 + 13 张子表 + blob 文件释放。
phase109–112 已改 blob 释放/codemode/instruction/
inbox 助手、phase113 已改 project remove 预检，但
外层级联仍 plain：后代发现走吞错 session_v2_all
（损坏段读成无后代、删根留孤儿子会话），其余子行
删除全 ignore（session_asset/session_v2/
session_message/session_part/job/blob_ref plain
delete_session，已改线助手的拒绝也被外层继续越过）；
任一子段损坏都照删 session 树并落盘、损坏表行成
孤儿、静默报 Ok；session_v2 段损坏则内存部分变异
留待下一次 persist 泄漏。增量压实动快照格式与崩溃
恢复、重复强制键双文档面过大、doclist index 页只
是性能。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 session（ses00002 子、ses00003 孙）+ 每 session
一行 message/part/asset/job/inbox/instruction
entry+state/blob_ref/blob_ref_v2/blob_v2/codemode
session+ref+blob 的 duck 文件，逐表翻转一行一字节
后 remove_session ses00001：session_message/
session_part/session_asset/job/session_inbox/
instruction_entry/blob_v2/codemode_repl_blob/
session_v2 九形全部分级联落盘（文件字节变、session
树照删或内存变异待泄漏），project remove 在
session_message 损坏时同样照删。修前新测试 5/15，
十处危险形全红（干净级联与 sqlite 语义修前已对）。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml remove_session duck 路径收进
  单个锁段：先对级联所触全部 14 表（session_v2/
  session_message/session_part/session_asset/job/
  session_inbox/instruction_entry/instruction_state/
  blob_ref/blob_ref_v2/blob_v2/codemode_repl_session/
  codemode_repl_blob_ref/codemode_repl_blob）做
  classified 全扫预检，后代与 blob 哈希由同一批
  classified 读在锁内算出，逐 session 删除全改
  classified 双子（原顺序不变），codemode GC 同；
  instruction/inbox/codemode 助手改回传首个分类错误
  （日志逐字不变）。任一预检失败 stderr 拒绝、零
  变异——不删 session、不释放 blob 文件、不跑
  repl 钩子；broken 后端保持历史静默 no-op。
- exists 的 session_v2 分支改 classified 探针
  （remove 的 present 检查骑在它上面），损坏段不再
  静默读成 absent。
- remove_session_sqlite 的 duck 清理块同法预检 +
  classified 删除 + 日志（sqlite 脚本已提交，形状
  不变）；Project_store.remove 预检扩到
  remove_session 传递所触全部表，免得 session 级联
  拒绝零写时 project 行照删留孤儿 session。
- 形状不变：remove_session 仍 Ok ()/Not_found
  （phase109–112 已钉损坏时 Ok 形状）、exists 仍
  Ok bool、删除顺序与日志消息逐字不变；区别是损坏
  现在 stderr 报失败且整级联拒绝零写。sqlite 路径
  逐字不变。instruction_blob 与旧 blob 表从不删，
  不进预检。

### 诚实界

- 只改 remove_session 外层级联（含 exists session_v2
  分支、project remove 传递预检）；permission_saved/
  project_directory_store/env_secret 自身写面、
  worktree 内联面、workspace exists 分支、fk_project
  探针仍走旧面，须逐族改线才消除。
- 拒绝仍以 Ok () 返回（API 形状与既有钉住断言所
  限），调用方无法程序化区分，stderr 有分类消息；
  拒绝是泄漏方向，须修复损坏后重试才回收。预检后
  逐个删除中途失败的非损坏形部分变异仍在，同既有
  复合面口径；duck_release_refs 保持 unit 形（其
  自身 classified 预检在同锁下预检后不可达）。
- 全表预检只加在 remove 级联面；单行写仍只查
  keyed 读，同既有 classified 双子口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase114 15/15 ok（干净 exists
  形状、remove 根+子+孙级联删 14 表行至 197、旧
  blob 200 保留、blob 文件释放/填充文件保留、
  missing Not_found；九表损坏 remove 拒绝零写且
  session 仍在；session_message 损坏 project
  remove 零写；显式 sqlite remove 语义不变）。修前
  同 fixture 5/15（见复现）。
- phase19–113 基线 2900 ok 逐个亲跑全过（phase77
  本轮序列内亦过）；加 phase114 共 2915。显式
  sqlite 子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录并
  清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十三阶段清单不变；本阶段只改
  remove_session 外层级联调用方改线，无格式与覆盖
  面变化。候选尾巴余：其余 store 调用方改线
  （permission/env_secret/worktree/job/
  session_asset/event 等自身写面）、增量压实、
  重复强制键双文档语义、doclist index 页性能。

## 第一百一十五阶段（2026-12-24，worktree 内联面调用方改线）

选题理由：phase114 后余下候选逐个核真实调用方与数据
丢失形。project_directory_store/workspace_store 无
OCaml 调用方（只有接线点），exists 的 workspace 分支
无调用方；permission_saved/env_secret 有真实调用方
（cli/server_gap），但写面本已拒绝损坏段
（permission insert/update/delete 是 classified 包装、
env_secret put 物化整表），只剩 list 静默空——已存
权限重问、secret 从解析环境消失，都是失效安全方向。
worktree 内联面（sqlite_store worktree_list/find/
create/remove）是余下唯一带盲写形且有真实调用方的一
族：Worktree.store_*_row（Worktree_wire.make_sqlite）
与 cli 权限豁免清单全走它。phase100 已备 classified
双子，但真实调用方仍走 plain：create 经吞错
worktree_find 探针 + plain fk_project，损坏段读成无
此行、已有 owned 行盲插重复 (project_id, directory)
并报 landed（绕过永不替换他人 strategy 所有权规
则），新 directory 盲插进损坏表；list/find 静默
[]/None；project 段损坏误报普通 FK 失败。增量压实
动快照格式与崩溃恢复、重复强制键双文档面过大、
doclist index 页只是性能。只合成数据，未碰真实
opencode.db/真实密钥。

### 复现（修前，合成数据）

200 行 project + prj00001 下 200 行 worktree
（/wt00001../wt00200、strategy stratNNNNN、199 行
无主）的 duck 文件，翻转 worktree 行一字节后：
create 已有 owned 行、create replace、新 directory
三形全报 Ok true 并落盘（盲插重复行）；翻转 project
行一字节后 create 误报 FK 约束失败。list/find 形状
修前已对但静默，remove plain 本已是 classified 包
装、修前已拒绝。修前新测试 11/15，四处危险形全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml worktree 内联面全部 duck 调用
  改 classified 双子（phase100）：list/find/create/
  remove，无一处再走 plain 吞错面；fk_project 改
  classified 父检查（真缺失 FK 消息逐字不变，父表
  损坏报损坏本身）。
- 形状不变：list/find 仍 Ok []/Ok None、create/
  remove 仍 Ok bool、写失败仍 Error (Sqlite_error
  msg) 且消息逐字不变（e.message）、broken 后端
  历史消息不变；区别是损坏读现在 stderr 报分类失
  败、create 拒绝零写。sqlite 路径逐字不变。

### 诚实界

- 只改 worktree 内联面一族调用方；permission_saved/
  project_directory_store/env_secret 自身写面、
  workspace exists 分支、其余 fk_project 探针
  （permission/project_directory/env_secret/
  session_v2 写面）仍走旧面，须逐族改线才消除。
- get/list 失败仍以空/miss 返回（API 形状所限），
  只是不再静默：stderr 有分类消息，调用方仍无法
  程序化区分；create 拒绝后须修复损坏重试。
- 单行写只查 keyed 读：损坏 chunk 之外的行写入仍可
  成功（journal 追加），同既有 classified 双子口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase115 15/15 ok（干净 duck
  list 200 降序、find 已有/缺失、create owned 不替
  换所有权/认领无主行/新行落盘、缺父 FK 消息逐字、
  相对路径拒绝逐字、remove 已有/缺失；损坏
  worktree list/find 形状不变、remove/create owned/
  replace/新行拒绝零写；损坏 project create 报损坏
  本身零写；显式 sqlite worktree 语义不变）。修前
  同 fixture 11/15（见复现）。
- phase19–114 基线 2915 逐个亲跑（phase77 计时项
  序列内 17/18、单独复跑 18/18，计时抖动）；加
  phase115 共 2930。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）；
  test_worktree/test_worktree_wire 亦过。TMPDIR 钉
  工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十四阶段清单不变；本阶段只改 worktree
  内联面调用方改线，无格式与覆盖面变化。候选尾巴
  余：其余 store 调用方改线（permission/env_secret
  静默读、project_directory/workspace 接线点、其余
  fk_project 探针）、增量压实、重复强制键双文档语
  义、doclist index 页性能。

## 第一百一十六阶段（2026-12-24，permission_saved/env_secret 调用方改线）

选题理由：phase115 后余下有真实调用方的 store 族
permission_saved（cli permission list/insert、server_gap
list/update/remove）与 env_secret（cli env_secret
rows/set/remove、server_gap secret persist/delete/load）
仍走 plain 吞错面。classified 双子早已备好（permission
phase91/101、env_secret phase89/105），但调用方从未改
线：permission list 把损坏段静默读成 []（已存权限重问
且无痕），env_secret list_all 静默读成 Ok []（secret
从解析环境消失且无痕），set_preserving/set_full 的
get_key/all 探针吞掉读失败、只靠 put 物化整表兜底才
没盲插，两族 fk_project 探针把 project 段损坏误报成
普通 FK 失败。只合成数据（secret 全假值），未碰真实
opencode.db/真实密钥。

### 复现（修前，合成数据）

200 行 project + prj00001 下 200 行 permission + 200
行 env_secret（奇 global、偶 project）的 duck 文件：
翻转 permission 行一字节后 list 静默 []（stderr 无
声）；翻转 env_secret 行一字节后 list_all 静默 Ok
[]；翻转 project 行一字节后 env set_preserving/
set_full 误报 FK 约束失败、permission insert 的
stderr 同样误报 FK。写面修前本已拒绝损坏段
（permission 写是 classified 包装、env put 物化整
表），零写。修前新测试 17/22，五处危险形全红（静默
读×2、FK 误报×3，stderr 捕获断言）。

### 机制（无格式变更，DUCKDB7）

- lib/permission_saved.ml 全部 duck 调用改 classified
  双子：list/insert_ignore/update/remove，无一处再走
  plain 吞错面；fk_project 改 classified 父检查（真
  缺失 FK 消息逐字不变，父表损坏报损坏本身）。
- lib/env_secret_store.ml 同：list_all（list_for_
  project 经它）、set_preserving 的 get_key/all 探针、
  set_full 的 all 探针、put、remove、delete_project
  全改 classified 双子，探针读失败即拒绝、不再靠 put
  兜底；fk_project 改 classified 父检查；PK 冲突
  UNIQUE 消息逐字不变（Other_error 包装）。
- 形状不变：permission list 仍 []、env list_all 仍
  Ok []、unit 写 dropped 措辞逐字不变、env 写仍
  Error (Invalid msg) 且消息逐字不变、broken 后端历
  史形状不变；区别是损坏读现在 stderr 报分类失败、
  写拒绝零写。sqlite 路径逐字不变。

### 诚实界

- 只改 permission_saved/env_secret 两族调用方；
  project_directory_store/workspace 接线点（无 OCaml
  调用方）、其余 fk_project 探针（project_directory/
  session_v2 写面）仍走旧面，须逐族改线才消除。
- list 失败仍以 []/Ok [] 返回（API 形状所限），只是
  不再静默：stderr 有分类消息，调用方仍无法程序化
  区分；写拒绝后须修复损坏重试。
- 单行写只查 keyed 读：损坏 chunk 之外的行写入仍可
  成功（journal 追加），同既有 classified 双子口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase116 22/22 ok（干净 duck
  permission list 200 升序/insert 落盘与重复 id 忽
  略/缺父丢弃/update/remove、env list_all 200 排序
  与 list_for_project 过滤/set_preserving 保 id 与
  created/set_full 换 id 与 created/PK 冲突与缺父
  FK 消息逐字/remove/delete_project 范围；损坏
  permission list 形状不变且 stderr 报失败、写零
  写；损坏 env list_all Ok [] 且 stderr 报失败、
  set/remove/delete_project 拒绝零写；损坏 project
  两族报损坏本身零写；显式 sqlite 两族语义不变）。
  修前同 fixture 17/22（见复现）。
- phase19–115 基线 2930 逐个亲跑全过（phase77 计时
  项首轮红、单独复跑 18/18，次轮全量内亦过）；加
  phase116 共 2952。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）；
  test_permission/test_server_gap 亦过。TMPDIR 钉工
  作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十五阶段清单不变；本阶段只改
  permission_saved/env_secret 调用方改线，无格式与
  覆盖面变化。候选尾巴余：project_directory/
  workspace 接线点、其余 fk_project 探针、增量压
  实、重复强制键双文档语义、doclist index 页性能。

## 第一百一十七阶段（2026-12-24，artifact_automation/event_sequence 调用方改线）

选题理由：phase116 后 grep lib/ 全面核对 plain 吞错面：
project_directory_store/workspace_store 核实确无
OCaml 调用方（只有测试），但 artifact_automation_store
（server_gap artifact/automation persist/delete/load）与
event_sequence（server_gap/server_handlers latest_seq
水位、server_gap append、v1_migration upsert）仍走
plain 面。classified 双子早已备好（artifact/automation
phase92/105、event_sequence phase101），但调用方从未
改线：artifact_list/automation_list 把损坏段静默读成
[]（artifact 消失、automation 连运行状态一起消失且
无痕），latest_seq/owner 静默读成 None（事件水位重置、
owner 被遗忘），release_owner 静默答 false。写面修前
本已拒绝损坏段（plain 写是 classified 核心的字符串
包装，event_sequence 读改写靠 put 物化兜底），零写。
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 artifact + 200 行 automation + 200 行
event_sequence（aggNNNNN/seq=N/ownerNNNNN）的 duck
文件：逐表翻转一行一字节后 artifact_list 静默 []、
automation_list 静默 []、latest_seq 静默 None、owner
静默 None、release_owner 静默 false（stderr 均无声）；
put/delete/claim/append/upsert 修前已拒绝、零写。修前
新测试 18/23，五处静默形全红（stderr 捕获断言）。

### 机制（无格式变更，DUCKDB7）

- lib/artifact_automation_store.ml 全部 duck 调用改
  classified 双子：artifact/automation put/delete/list，
  无一处再走 plain 吞错面；duck_write 错误改取
  classified message（与旧字符串包装逐字相同）。
- lib/event_sequence.ml 同：latest_seq/owner 的 get、
  claim/release/append/upsert 全改 classified 双子，
  探针读失败即拒绝、不再靠 put 物化兜底，release 失败
  新增 stderr 日志（形状 false 不变）。
- 形状不变：list 仍 []、latest_seq/owner 仍 None、
  claim/release 仍 bool、写仍 Error (Invalid msg) 且
  消息逐字不变（含 foreign-owner 消息）、broken 后端
  历史形状不变；区别是损坏读现在 stderr 报分类失败、
  写拒绝零写。sqlite 路径逐字不变。

### 诚实界

- 只改 artifact_automation/event_sequence 两族调用
  方；project_directory/workspace 接线点（无 OCaml
  调用方）、其余 fk_project 探针（project_directory/
  session_v2 写面）、space/machine_link/session_search/
  v1_migration 等其余 plain 调用方仍走旧面，须逐族改
  线才消除。
- list/latest/owner 失败仍以 []/None 返回（API 形状所
  限），只是不再静默：stderr 有分类消息，调用方仍无
  法程序化区分；写拒绝后须修复损坏重试。
- 单行写只查 keyed 读：损坏 chunk 之外的行写入仍可
  成功（journal 追加），同既有 classified 双子口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase117 23/23 ok（干净 duck
  artifact list 200 updated 降序/put 替换/delete
  true-false、automation list 200 created 升序/put/
  delete、event_sequence latest/owner/claim 三形/
  append 推进与 foreign-owner 消息逐字/新 aggregate
  seq 0/release/upsert only_raise 双向；三表损坏读形
  状不变且 stderr 报失败、写零写；显式 sqlite 两族
  语义不变）。修前同 fixture 18/23（见复现）。
- phase19–116 基线 2952 逐个亲跑全过（phase77 计时
  项序列内 18/18）；加 phase117 共 2975。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，第十九阶
  段清单）；test_server_gap 亦过。TMPDIR 钉工作区临
  时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十六阶段清单不变；本阶段只改
  artifact_automation/event_sequence 调用方改线，
  无格式与覆盖面变化。候选尾巴余：project_directory/
  workspace 接线点、其余 fk_project 探针、space/
  machine_link/session_search/v1_migration 等其余
  plain 调用方、增量压实、重复强制键双文档语义、
  doclist index 页性能。

## 第一百一十八阶段（2026-12-24，credential 调用方改线）

选题理由：phase117 后 grep lib/ 全面核对 plain 吞错面：
account/job/event/workspace/project_directory 等 store
核实确无 OCaml 调用方，但 sqlite_store 内联 credential
族有真实调用方遍布（cli auth、server_gap credential
路由、migrations、store_wiring）且仍走 plain 面。
classified 双子早已备好，但调用方从未改线：
credential_all/list 把损坏段静默读成 Ok []（全部
credential 消失且无痕），get/active 静默读成 Ok None
（active credential 被遗忘），读改写探针同样吞错：
create 的重复 id/current-active 探针见 []、update/
activate/remove 静默答 Ok false（误报不存在）。写面
修前只靠 put/delete 物化兜底才没盲插。space（server_
media）、machine_link、session_search、v1_migration
等 plain 调用方边际次之（静默读为主、无误报 false
的读改写面）。增量压实动快照格式与崩溃恢复、重复强
制键双文档面过大、doclist index 页只是性能。只合成
数据（credential 全假值），未碰真实 opencode.db/
真实密钥。

### 复现（修前，合成数据）

200 行 credential（同一 integration、cred00200
active、假值）的 duck 文件，翻转 credlabel00042 一
字节后：all/list 静默 Ok []、get/active 静默 Ok
None、update/activate/remove 静默 Ok false（stderr
均无声）；create 已有/新 id 修前靠 put 物化拒绝、零
写。修前新测试 7/12，五处危险形全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml credential 族全部 duck 调用改
  classified 双子：all/list/get/active 读、
  create/activate/remove 的 all 探针（含 remove 删后
  二次读）、update 的 get 探针、put/delete、
  check_cells，无一处再走 plain 吞错面。
- 形状不变：API 本是 result 型，损坏读现回 Error
  (Sqlite_error 分类消息)（与 broken 后端、sqlite
  路径一致）并 stderr 报分类失败，不再 Ok []/Ok
  None；写探针/put/delete 失败回 Error (Invalid
  消息) 且消息逐字不变（classified message 与旧字
  符串包装相同，含 credential already exists 逐
  字），不再 Ok false 误报；broken 后端历史消息不
  变。sqlite 路径逐字不变。

### 诚实界

- 只改 credential 一族调用方；project_directory/
  workspace 接线点（无 OCaml 调用方）、其余 fk_project
  探针（project_directory/session_v2 写面）、space/
  machine_link/session_search/v1_migration、sqlite_
  store 其余内联面（session_v2/session_message 等）
  仍走旧面，须逐族改线才消除。
- 写拒绝后须修复损坏重试；单行写只查 keyed 读：损
  坏 chunk 之外的行写入仍可成功（journal 追加），
  同既有 classified 双子口径（本族 all 探针为整表
  读，create/activate/remove 实际整段校验）。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase118 12/12 ok（干净 duck
  all 200 排序/list/get/active/缺失、create 重复 id
  消息逐字与新 active 顶替、activate/update/remove
  晋升；损坏 all/list/get/active Error 且 stderr 报
  失败、create 已有/新与 update/activate/remove 拒
  绝零写；显式 sqlite 语义不变）。修前同 fixture
  7/12（见复现）。
- phase19–117 基线 2975 逐个亲跑全过（phase77 本轮
  序列内亦过）；加 phase118 共 2987。显式 sqlite 子
  集 10/10（OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）；test_server_gap 亦过。TMPDIR 钉工作区临时
  目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十七阶段清单不变；本阶段只改
  credential 调用方改线，无格式与覆盖面变化。候选
  尾巴余：project_directory/workspace 接线点、其余
  fk_project 探针、space/machine_link/session_search/
  v1_migration 等其余 plain 调用方、增量压实、重复
  强制键双文档语义、doclist index 页性能。

## 第一百一十九阶段（2026-12-24，session_v2 调用方改线）

选题理由：phase118 后 grep lib/ 核 plain 吞错面，边际
最高是 sqlite_store 内联 session_v2 族——核心会话面、
真实调用方遍布，classified 双子 phase99 已备好但调用
方从未改线：get_session/get_session_metadata 把损坏
段静默读成 Ok None（会话被遗忘、create_session 随之
在其上重建），list_sessions 静默 Ok []（全部会话消
失，parent/project keyed 探针同样吞错），
session_v2_update_columns 静默 Ok false（误报不存
在），put_session 存在探针见 None 后或误报
session_location 必填、或带 location 盲插重复 id 行
（其 fk_project 探针把 project 段损坏误报成 project
不存在）；location_rows/environment_ready/stats 扫
描/asset revert 探针/session location/append touch
等 plain 形状读同样无声吞错。space/machine_link/
session_search/v1_migration 静默读为主、无核心写面，
边际次之。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 session_v2（同一 project、title sestitleNNNNN）
的 duck 文件，翻转 sestitle00042 一字节后：get/
metadata 静默 Ok None、list（无作用域与 project 作
用域）静默 Ok []、location_rows 静默 []、put 已有/
新 id 与 update_columns 静默误报（stderr 均无声）。
修前新测试 5/12，七处损坏形全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml session_v2 族全部 duck 调用改
  classified 双子：put_session 的 get 探针/fk_project
  探针/upsert、list_session_assets 的 revert 探针、
  duck_session_location、append 的 touch、
  duck_session_row（get/metadata）、list_sessions
  （keyed 探针改 keyed_rows_classified_opt、全扫改
  all_classified）、session_v2_update_columns、
  session_v2_location_rows、session_environment_
  ready、stats_duck_sessions，无一处再走 plain 面。
- 形状不变：result 型 API 损坏读回 Error（Sqlite_
  error 分类消息）并 stderr 报分类失败，不再 Ok
  None/Ok []；写探针/upsert 失败回 Error（Invalid
  消息）逐字不变（含 FK 消息逐字），不再 Ok false
  误报、不盲插重复行，拒绝零写；plain 形状
  （location_rows/environment_ready/stats/location/
  revert 探针/touch）保留历史默认值、只加 stderr
  分类失败行；FK/列数等 caller-shape 拒绝保持历史
  静默 Error（只分类存储失败报 stderr）；broken 后
  端历史行为不变。sqlite 路径逐字不变。

### 诚实界

- 只改 sqlite_store 内 session_v2 一族调用方；
  session_search/v1_migration 的 session_v2 plain 调
  用、session_message/session_part/session_asset 内
  联面、space/machine_link、project_directory/
  workspace 接线点（无 OCaml 调用方）仍走旧面，须逐
  族改线才消除。
- 写拒绝后须修复损坏重试；keyed 读只查所涉 chunk：
  损坏 chunk 之外的行写入仍可成功（journal 追加），
  同既有 classified 双子口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase119 12/12 ok（干净 duck get/
  metadata/缺失、list 无作用域与 project 作用域顺
  序、put 新/已有与 update_columns true/false、FK
  消息逐字；损坏 get/metadata/list/project-list
  Error 且 stderr 报失败、location_rows [] 但 stderr
  报失败、put 已有/新与 update_columns 拒绝零写；
  显式 sqlite 语义不变）。修前同 fixture 5/12（见复
  现）。
- phase19–118 基线 2987 逐个亲跑全过（phase77 计时
  偶发红、单独复跑 18/18，第二轮序列内亦过）；加
  phase119 共 2999。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十八阶段清单不变；本阶段只改
  session_v2 调用方改线，无格式与覆盖面变化。候选
  尾巴余：session_search/v1_migration 的 session_v2
  plain 调用、session_message/session_part/
  session_asset 内联面、space/machine_link、
  project_directory/workspace 接线点、增量压实、重
  复强制键双文档语义、doclist index 页性能。

## 第一百二十阶段（2026-12-25，space 调用方改线）

选题理由：phase119 后 grep lib/ 核 plain 吞错面，边际
最高是 Space_store——真实调用方 server_media
（space_attach_db/space_write/space_purge），classified
双子 phase100 已备好但调用方从未改线：epoch_claim 的
insert-ignore 探针把损坏段读成不存在、盲插重复 epoch
行，读回又读成 None、调用方保留本进程 epoch；
meta_rows/data_rows 静默 []，attach 重载不到 floor 与
数据行、heads 从 0 重启，下一次 space_write 以低
revision 覆写活数据；persist_epoch/write_batch 同样
盲插重复 (space,key) 行，purge 的 floor 写亦然。
session_message/session_part/session_asset 内联面更
大、须分族推进，session_asset_store/session_part_
store 无 OCaml 调用方不优先，space 一族可完整收口。
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

epoch/floor meta 行 + 200 行 space 数据（keyNNNNN/
spvalNNNNN）的 duck 文件，翻转 spval00042 一字节后：
epoch_claim/meta_rows/data_rows 静默 None/[]/[]、
persist_epoch/write_batch/purge 盲写（stderr 均无
声）。修前新测试 7/13，六处损坏形全红。

### 机制（无格式变更，DUCKDB7）

- lib/space_store.ml 全部 duck 调用改 classified 双
  子：epoch_claim（insert-ignore + get 读回）、
  persist_epoch（set-value）、meta_rows、data_rows、
  write_batch（upsert-batch）、purge（purge-
  tombstones），无一处再走 plain 面。
- 形状不变：plain 形状保留历史默认值（None/[]/
  unit），损坏读 stderr 报分类失败，不再静默；写探
  针/upsert 失败拒绝零写、不盲插重复行，存储失败
  stderr 报分类失败，caller-shape 拒绝保留历史
  dropped 措辞逐字；broken 后端历史行为不变。
  sqlite 路径逐字不变。

### 诚实界

- 只改 Space_store 一族调用方；session_search/
  v1_migration 的 plain 调用、session_message/
  session_part/session_asset 内联面、machine_link、
  project_directory/workspace 接线点（无 OCaml 调用
  方）仍走旧面，须逐族改线才消除。
- 写拒绝后须修复损坏重试；keyed 读只查所涉 chunk：
  损坏 chunk 之外的行写入仍可成功（journal 追加），
  同既有 classified 双子口径；attach 读失败仍以空
  状态启动（形状不变），只是不再无声。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase120 13/13 ok（干净 duck
  epoch_claim 存量胜/meta/data 200 行序/write_batch
  更新+插入无重复/persist_epoch/purge 删墓碑抬
  floor；损坏 epoch_claim None、meta/data [] 均
  stderr 报失败，persist/write_batch/purge 拒绝零
  写；显式 sqlite 语义不变）。修前同 fixture 7/13
  （见复现）。
- phase19–119 基线 2999 逐个亲跑全过（phase77 计时
  偶发红 17/18、单独复跑 18/18）；加 phase120 共
  3012。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百一十九阶段清单不变；本阶段只改 space
  调用方改线，无格式与覆盖面变化。候选尾巴余：
  session_search/v1_migration 的 plain 调用、
  session_message/session_part/session_asset 内联
  面、machine_link、project_directory/workspace
  接线点、增量压实、重复强制键双文档语义、
  doclist index 页性能。

## 第一百二十一阶段（2026-12-25，v1_migration 调用方改线）

选题理由：phase120 后 grep lib/ 核 plain 吞错面，边际
最高是 V1_migration——真实调用方 cli_wire
run_v1_migration（启动路径）/v1_status_json，classified
双子早已备好但调用方从未改线：read_state 把损坏 kv 段
里的 completed 状态静默读成 None，status 误报
Required，启动 run 随之在活数据上重跑整个迁移
（event_delete_all 清事件、write_state 盲插重复状态
行、session/message 重抄），且游标状态写不落地、
session 循环永不推进（死循环盲写）；session/message
insert-ignore 探针把损坏段读成不存在、盲写覆盖已有
行。session_search 只读静默、machine_link 边际次之，
session_message/session_part/session_asset 内联面更
大须分族。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

completed 状态 + 200 行 kv filler 的 duck 文件翻转
kvval00042 一字节后：status 静默 Ok Required、
write_state 盲写 Ok（stderr 均无声），run 重跑迁移
不终止（90 秒超时杀掉，临时目录持续增长）；200 行
session_v2 翻转 sestitle00042 后 exists/insert-ignore
静默误报/盲写，200 行 session_message 翻转
msgval00042 后 insert-ignore 盲写。修前新测试干净段
3/3、损坏五处全红、run 死循环未达终局。

### 机制（无格式变更，DUCKDB7）

- lib/v1_migration.ml 全部 duck 调用改 classified 双
  子：read_state（kv_get）、write_state（kv_set）、
  duck_session_exists、duck_session_insert_ignore
  （exists 探针 + upsert）、duck_message_insert_ignore
  （get 探针 + insert）、event clear、copied session
  读、delete session messages、transformed message
  insert、session update（get + upsert），无一处再走
  plain 面。with_duck/duck_read 改收 classified
  result 并带 label。
- 形状不变：result 型 API 损坏读/写回 Error
  (Sqlite_error 分类消息) 逐字不变并 stderr 报分类
  失败（v1_migration duck backend: <label> failed:
  ...），写拒绝零写、不再重跑迁移/盲插重复行；
  caller-shape 拒绝（Other_error，含 Failed to copy
  V1 session 逐字）保留历史静默 Error；broken 后端
  历史消息不变。sqlite 路径逐字不变。

### 诚实界

- 只改 V1_migration 一族调用方；session_search/
  machine_link 的 plain 调用、session_message/
  session_part/session_asset 内联面、project_
  directory/workspace 接线点（无 OCaml 调用方）仍走
  旧面，须逐族改线才消除。
- 写拒绝后须修复损坏重试；keyed 读只查所涉 chunk：
  损坏 chunk 之外的行写入仍可成功（journal 追加），
  同既有 classified 双子口径。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase121 10/10 ok（干净 duck status
  Required→run Completed→status Completed→rerun
  no-op；损坏 kv status/write_state/run 均 Error 且
  stderr 报失败、零写；损坏 session_v2 exists/
  insert-ignore 与 session_message insert-ignore 拒
  绝零写；显式 sqlite run/status Completed）。修前
  同 fixture 干净 3/3、损坏五处全红、run 死循环
  90 秒超时（见复现）。
- phase19–120 基线 3012 逐个亲跑全过（phase77 本轮
  序列内 18/18）；加 phase121 共 3022。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，第十九阶
  段清单）；test_v1mig 显式 sqlite 过（默认 duck 下
  其 sqlite 形状断言红，属既有 sqlite 专属假设）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十阶段清单不变；本阶段只改
  v1_migration 调用方改线，无格式与覆盖面变化。候
  选尾巴余：session_search/machine_link 的 plain 调
  用、session_message/session_part/session_asset 内
  联面、project_directory/workspace 接线点、增量压
  实、重复强制键双文档语义、doclist index 页性能。

## 第一百二十二阶段（2026-12-25，machine_link 调用方改线）

选题理由：phase121 后 grep lib/ 核 plain 吞错面，边际
最高是 Machine_link——真实调用方 server_gap attach_db
与 invite/join/remove 写通，classified 双子 phase87/95
已备好但调用方从未改线：attach_db 的 machine_all/
kv_scan_prefix plain 读把损坏段静默重载成无已知机器、
无待处理邀请（配对钥被遗忘、已打印的 join 串重启后
不被 honoured），persist_invitation 的 plain kv_set
内部读吞错、损坏 kv 段上盲插重复 machine.invite 行
且无声报成功；其余写（machine insert-ignore/set_key/
delete、kv_delete）plain 形内已映射 classified 而拒
写，但 duck_persist 把一切拒绝都记 caller-shape 的
write dropped，存储失败与超界丢弃无从区分。
session_search 只读静默、event/job/account_state/
project_directory/workspace/session_asset_store/
session_part_store 无 OCaml 调用方，边际次之；
session_message/session_part/session_asset 内联面更
大须分族。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 machine（machNNNNN）翻转 mach00042 一字节后：
attach 静默重载 []、persist row/key/delete 拒写但只
记 write dropped（stderr 无 failed）；box 邀请 + 200
行 kv filler 翻转 kvval00042 后：attach 静默丢失邀
请、persist_invitation 盲写（文件变化、stderr 无
声）、invitation_remove 只记 write dropped。修前新
测试 9/16，七处损坏形全红。

### 机制（无格式变更，DUCKDB7）

- lib/machine_link.ml 全部 duck 调用改 classified 双
  子：persist_machine_row（machine_insert_ignore）、
  persist_invitation（kv_set）、persist_invitation_
  remove（kv_delete）、persist_key（machine_set_key）、
  persist_machine_delete（machine_delete）、attach_db
  两读（machine_all、kv_scan_prefix），无一处再走
  plain 面。duck_persist 改收 classified result。
- 形状不变：unit 写与 [] 重载保留历史默认值，损坏读
  stderr 报分类失败（machine duck backend:
  machine_all/invitations failed: ...），不再静默；
  写拒绝零写、不盲插重复邀请行，存储失败 stderr 报
  write failed，caller-shape 拒绝保留历史 write
  dropped 措辞逐字；broken 后端历史行为不变。
  sqlite 路径逐字不变。

### 诚实界

- 只改 Machine_link 一族调用方；session_search 的
  plain 调用、session_message/session_part/
  session_asset 内联面、event/job/account_state/
  project_directory/workspace/session_asset_store/
  session_part_store 接线点（无 OCaml 调用方）、
  video_generation 的 kv 条件更新仍走旧面，须逐族改
  线才消除。
- 写拒绝后须修复损坏重试；attach 读失败仍以空注册
  表启动（形状不变），只是不再无声；邀请丢失后 join
  仍失败，须重新 invite。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase122 16/16 ok（干净 duck invite
  落盘/重载列表/邀请 join 配对/配对钥重载/remove
  遗忘；损坏 machine 重载 [] 与 persist row/key/
  delete 均 stderr 报失败且零写；损坏 kv 邀请丢失
  报失败、persist_invitation/remove 拒绝零写；
  caller-shape 超界 write dropped 逐字；显式 sqlite
  invite/重载/join/remove 语义不变）。修前同
  fixture 9/16（见复现）。
- phase19–121 基线 3022 逐个亲跑全过（phase77 本轮
  序列内过）；加 phase122 共 3038。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite，第十九阶段清
  单）；test_machine_link/test_machine 过，
  test_attach 默认 duck 下 FK 红为既有（stash 本阶段
  改动后同红，与 machine 无关）。TMPDIR 钉工作区临
  时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十一阶段清单不变；本阶段只改
  machine_link 调用方改线，无格式与覆盖面变化。候
  选尾巴余：session_search 的 plain 调用、
  session_message/session_part/session_asset 内联
  面、event/job/account_state/project_directory/
  workspace 等接线点、video_generation kv 条件更
  新、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第一百二十三阶段（2026-12-25，session_search 调用方改线）

选题理由：phase122 后 grep lib/ 核 plain 吞错面，边际
最高是 Session_search——真实调用方 tool_namespace_wire
session_search_fts（空查询列会话、否则 FTS），
classified 双子早已备好但调用方从未改线：
duck_sessions 的 session_v2_all plain 读把损坏段静默
读成无会话（list 与 search 全空），duck_docs（scan）
与 idx_build（index）的 session_message_all /
session_part_list plain 读把损坏 message/part 段静默
读成空语料，且空 index 还会被缓存。event/job/
account_state/project_directory/workspace 等接线点无
OCaml 调用方、video_generation kv 条件更新面更小，
边际次之；session_message/session_part/session_asset
内联面更大须分族。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

200 行 session_v2（title sestitleNNNNN）翻转
sestitle00042 一字节后 list/index/scan 全静默 Ok 空；
200 行 session_message 翻转 msgval00042、200 行
session_part 翻转 partval00042 后 index/scan 静默 Ok
空（stderr 均无声）。修前新测试 7/15，干净与 sqlite
7/7、损坏八处全红。

### 机制（无格式变更，DUCKDB7）

- lib/session_search.ml 全部 duck 读改 classified 双
  子：duck_sessions（session_v2_all）、duck_docs 的
  session_part_list/session_message_all、idx_build
  三读，无一处再走 plain 面；get_duck_index 改收
  result，构建失败不入缓存、重复查询仍报错。
- 形状不变：result Json 形状保留，损坏读回 Error
  index_unavailable（本模块 broken 后端/sqlite FTS
  失败的历史消息逐字）并 stderr 报分类失败
  （session_search duck backend: <label> failed:
  ...），不再静默空 list/空语料；broken 后端历史
  行为不变。sqlite 路径逐字不变。

### 诚实界

- 只改 Session_search 一族调用方；
  session_message/session_part/session_asset 内联
  面、event/job/account_state/project_directory/
  workspace 等接线点（无 OCaml 调用方）、
  video_generation 的 kv 条件更新仍走旧面，须逐族
  改线才消除。
- list 只读 session_v2：message/part 段损坏时 list
  仍答（局部性），search 才报错；API 错误消息只
  index_unavailable，分类细节在 stderr。
- index 已缓存后同进程内磁盘再损坏不重读（只跟
  change feed）；重载为新 db 值时重建并报错。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase123 15/15 ok（干净 duck list
  顺序/index 与 scan 命中/part 文本可搜；损坏
  session_v2 list/index/重复 index/scan 均 Error
  index_unavailable 且 stderr 报失败；损坏 message
  list 仍答、index/scan Error；损坏 part index/
  scan Error；显式 sqlite search/list 语义不变）。
  修前同 fixture 7/15（见复现）。
- phase19–122 基线 3038 逐个亲跑全过（phase77 本轮
  序列内 18/18）；加 phase123 共 3053。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，第十九阶
  段清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十二阶段清单不变；本阶段只改
  session_search 调用方改线，无格式与覆盖面变化。
  候选尾巴余：session_message/session_part/
  session_asset 内联面、event/job/account_state/
  project_directory/workspace 等接线点、
  video_generation kv 条件更新、增量压实、重复强
  制键双文档语义、doclist index 页性能。

## 第一百二十四阶段（2026-12-25，video_generation 调用方改线）

选题理由：phase123 后 grep lib/ 核 plain 吞错面，
event/job/account_state/project_directory/workspace/
session_part_store/session_asset_store 无 OCaml 调用
方，session_message/session_part/session_asset 内联面
在 sqlite_store 内更大须分族；边际最高是
Video_generation——真实调用方 generate_ops 的
video create/wait/cancel/tick，load/store/remove/tick
已走 phase107 classified 的 Kv 面，唯 finish 条件更
新仍直走 plain Duck_db.kv_get/kv_set：损坏 kv 段被
plain 读成无此 job，finish 与被取消无从区分，已下载
的 completed blobs 随即被静默删除；kv_set 拒绝原因
同样无声。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 kv filler + video:jobc running 记录，翻转
kvval00042 一字节后：finish completed/error 均静默
false、completed blob 被删、stderr 无声；超界记录
（17MiB model）finish 同样静默 false 只删 blob。修
前新测试 10/14，干净与 sqlite 全过、损坏三处与
caller-shape 一处全红。

### 机制（无格式变更，DUCKDB7）

- lib/video_generation.ml finish 的 duck 条件更新改
  classified 双子：kv_get_classified/kv_set_classified，
  无一处再走 plain 面。
- 形状不变：bool 返回、取消/不存在时的 blob 清理、
  broken 后端历史行为逐字不变；classified 存储失败
  stderr 报失败（video duck backend: finish ... failed:
  ...）、零写且保留已下载 blobs（修复损坏后可再
  finish，不再当取消删掉）；caller-shape 拒绝
  （Other_error，如超界记录）stderr 报历史 write
  dropped 措辞并保留历史 blob 清理（永不可能落盘）。
  sqlite 路径逐字不变。

### 诚实界

- 只改 Video_generation 一族调用方；
  session_message/session_part/session_asset 内联面、
  event/job/account_state/project_directory/workspace
  等接线点（无 OCaml 调用方）仍走旧面，须逐族改线
  才消除。
- 存储失败保留的 blobs 在损坏修复前是孤儿（job 仍
  running、public_job 读不到）；cancel 损坏时仍回
  false（形状不变），只是 stderr 有声。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase124 14/14 ok（干净 duck
  store/load、finish completed 落盘、重复 finish 拒
  绝并清理 blob、cancel 记录 cancelled、cancel 不存
  在 false；损坏 kv finish completed/error 均 false
  且 stderr 报失败、blob 保留且文件零写，cancel 保
  持 false 且 stderr 有声；caller-shape write dropped
  逐字、历史 blob 清理、记录仍 running；显式 sqlite
  finish/重复 finish/cancel 语义不变）。修前同
  fixture 10/14（见复现）。
- phase19–123 基线 3053 逐个亲跑全过；加 phase124
  共 3067。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十三阶段清单不变；本阶段只改
  video_generation 调用方改线，无格式与覆盖面变
  化。候选尾巴余：session_message/session_part/
  session_asset 内联面、event/job/account_state/
  project_directory/workspace 等接线点、增量压实、
  重复强制键双文档语义、doclist index 页性能。

## 第一百二十五阶段（2026-12-25，session_message 读面调用方改线）

选题理由：phase124 后 grep lib/ 核 plain 吞错面，
event/job/account_state/project_directory/workspace/
session_part_store/session_asset_store 无 OCaml 调用
方（只有接线点），mcp_resilience prune 损坏时只是
漏删过期 kv、边际低；增量压实动格式与崩溃恢复风
险高，重复强制键面过大，doclist index 只是性能。
边际最高是 sqlite_store 内联 session_message 核心
历史读面：messages（真实调用方 Store_wiring.
messages）、get_message（message_owner）、
message_seq（acp/run_cmd/session_deep fork 边界）
仍直走 plain session_message_list/
session_part_list_session/session_message_get/
session_part_list_message/session_message_seq_of：
损坏段被 plain 读成 Ok [] 空历史、Ok None、无
part 消息与静默 None seq（fork 调用方随即退回
copy index），全程 stderr 无声。只合成数据，未碰
真实 opencode.db。

### 复现（修前，合成数据）

200 行 session_message（msgvalNNNNN）+ 一 session，
翻转 msgval00042 一字节后：messages 静默 Ok []、
get_message 静默 Ok None、message_seq 静默 None；
另 200 行 session_part 翻转 partval00042 一字节
后：messages 静默丢 part 仍 Ok、get_message 静
默无 part 仍 Ok。修前新测试 4/9，干净与 sqlite
全过、损坏五处全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml messages/get_message/
  message_seq 与 decode_duck_message_row 改
  classified 双子：session_part_list_session_
  classified、session_message_list_classified、
  session_message_get_classified、
  session_part_list_message_classified，无一处再走
  plain 面。
- 形状不变：messages/get_message 的 result 形、
  message_seq 的 option 形、missing 的 Not_found/
  Ok None/None、broken 后端历史默认逐字不变；
  classified 存储失败 stderr 报失败
  （session_message/session_part duck backend:
  ... failed: ...）并回 Error (Sqlite_error msg)
  （message_seq 保持 None 只加 stderr），零写。
  sqlite 路径逐字不变。

### 诚实界

- 只改 session_message 读面一族；
  append/update/delete/save_session/catch_up 等
  内联写面与 session_asset 内联面、event/job/
  account_state/project_directory/workspace 等接
  线点（无 OCaml 调用方）仍走旧面，须逐族改线才
  消除。
- message_seq 损坏时仍回 None（形状不变），fork
  调用方仍退回 copy index，只是 stderr 有声。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase125 9/9 ok（干净 duck
  messages asc 200 首尾、desc limit/type 过滤、
  missing Not_found、get_message some/missing、
  message_seq 三形；损坏 message 段 messages/
  get_message Error 且 stderr 报失败、message_seq
  None 形且 stderr 有声、文件零写；损坏 part 段
  messages/get_message Error 且 stderr 报失败、
  零写；显式 sqlite create/append/messages/get/
  seq 语义不变）。修前同 fixture 4/9（见复现）。
- phase19–124 基线 3067 逐个亲跑全过；加 phase125
  共 3076。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十四阶段清单不变；本阶段只改
  session_message 读面调用方改线，无格式与覆盖面
  变化。候选尾巴余：session_message 写面/
  session_part/session_asset 内联面、event/job/
  account_state/project_directory/workspace 等接
  线点、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第一百二十六阶段（2026-12-25，session_message 写面调用方改线）

选题理由：phase125 后 grep lib/ 核 plain 吞错面，
event/job/account_state/project_directory/workspace/
session_part_store/session_asset_store 无 OCaml 调用
方（只有接线点），mcp_resilience prune 损坏时只是
漏删过期 kv、边际低；save_session/catch_up 是更大
的同步族须单独分族；增量压实动格式与崩溃恢复风
险高，重复强制键面过大，doclist index 只是性能。
边际最高是 sqlite_store 内联 session_message 核心
历史写面：append_message（真实调用方 Store_wiring/
Session_store/cli）、update_message/delete_message
仍直走 plain session_message_get/
session_part_list_message/session_part_count/
session_message_append/update/delete/
session_part_replace_message/delete_message 与
part insert：损坏 message 段被 plain get 读成无此
消息，update/delete 静默 Ok false（编辑/删除丢失
且与 id 不存在无从区分）；损坏 part 段被读成无
part 行、计数 0，append 盲过检查进写面，delete
忽略 part 段错误、删 message 行并 persist。只合
成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 session_message + 200 行 session_part，
翻转 msgval00042 一字节后：append 静默 Error
Invalid（stderr 无声）、update/delete 静默 Ok
false；翻转 partval00042 一字节后：append/update
静默 Error Invalid、delete 静默 Ok true 且文件
被 persist 改写。修前新测试 5/11，干净与 sqlite
全过、损坏六处全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml append_message/update_message/
  delete_message 的 message+part 面改 classified 双
  子：session_part_list_message_classified、
  session_part_count_classified、
  session_message_append_classified、
  session_message_get_classified、
  session_message_update_classified、
  session_part_replace_message_classified、
  session_message_delete_classified、
  session_part_delete_message_classified 与新增
  duck_insert_parts_classified（save_session 仍用
  plain duck_insert_parts），无一处再走 plain 面；
  delete 先 preflight part 段再删。
- 形状不变：result/seq/bool 形、missing 的 Ok
  false、part 行已存在/行界的 Invalid 措辞、broken
  后端历史默认（append Error、update/delete Ok
  false）逐字不变；classified 存储失败 stderr 报
  失败（session_message/session_part duck backend:
  <op> failed: ...）并回 Error (Invalid msg)、零
  写不 persist；caller-shape 拒绝（Other_error，如
  重复 id）保留历史静默 Invalid 措辞。sqlite 路
  径逐字不变。

### 诚实界

- 只改 session_message 写面一族的 message+part
  面；update/delete 的 asset/blob_ref 第二相、
  save_session/catch_up 同步族、session_asset 内
  联面、event/job/account_state/project_directory/
  workspace 等接线点（无 OCaml 调用方）仍走旧面，
  须逐族改线才消除。
- append part insert 失败回滚 message 行（classified
  delete，失败 stderr 报 rollback failed）；delete
  preflight 后 part delete 仍失败时不 persist，但
  内存态已删 message 行，后续 persist 可能带出。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase126 11/11 ok（干净 duck
  append seq 200/get、重复 append 历史 Invalid 且
  stderr 无失败行、update true、update/delete
  missing false、delete true 后 get None；损坏
  message 段 append/update/delete 均 Error 且
  stderr 报失败、文件零写；损坏 part 段三者同；
  显式 sqlite create/append/update/delete 语义不
  变）。修前同 fixture 5/11（见复现）。
- phase19–125 基线 3076 逐个亲跑全过；加 phase126
  共 3087。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十五阶段清单不变；本阶段只改
  session_message 写面调用方改线，无格式与覆盖面
  变化。候选尾巴余：save_session/catch_up 同步族、
  update/delete asset 第二相、session_part/
  session_asset 内联面、event/job/account_state/
  project_directory/workspace 等接线点、增量压实、
  重复强制键双文档语义、doclist index 页性能。

## 第一百二十七阶段（2026-12-25，asset/blob_ref 第二相调用方改线）

选题理由：phase126 后 grep lib/ 核 plain 吞错面，
event/job/account_state/project_directory/workspace/
session_part_store/session_asset_store 无 OCaml 调用
方（只有接线点），mcp_resilience prune 损坏时只是
漏删过期 kv、边际低；save_session/catch_up 是更大
的同步族须单独分族；增量压实动格式与崩溃恢复风
险高，重复强制键面过大，doclist index 只是性能。
边际最高是 phase126 点名的 update/delete 的
asset/blob_ref 第二相（append 同享）：三写都先
persist message+part 相、再跑第二相，第二相仍直
走 plain duck_blob_refs（blob_v2_all/
blob_ref_v2_exists_blob/blob_v2_insert/
blob_ref_v2_put）、duck_asset_rows 的 plain
blob_v2_all、ignore 的 session_asset_delete_message
与 plain session_asset_put：损坏 blob_v2 段被读成
无既有 blob 而盲插重复目录行、损坏 blob_ref_v2
段被读成未引用、损坏 session_asset 段删除结果被
忽略后照样 persist 部分级联。只合成数据，未碰真
实 opencode.db。

### 复现（修前，合成数据）

200 行 session_message + 200 行 blob_v2 +
200 行 blob_ref_v2 + 200 行 session_asset，逐表翻
转一字节（bv2val00042/refmsg00042/assetval00042）
后：损坏 blob_v2/blob_ref_v2 时 append 图片静默
Error（stderr 无声）且文件已被 persist 改写（消息
相已落盘）、update/delete 静默 Ok true 且文件改
写（部分级联）；损坏 session_asset 时 append 图片
静默 Ok 200 且文件改写、update/delete Ok true 且
文件改写。修前新测试 5/14，干净、纯文本 append
与 sqlite 全过、损坏九处全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml 新增 duck_second_phase_
  preflight：append（仅当有 blob refs 或 asset
  drafts、第二相真会碰表时，prepare 前移）、
  update/delete（恒重建/级联该索引，存在性检查
  同锁内）在任何变更前 classified 预检 blob_v2/
  blob_ref_v2/session_asset 三表；纯文本 append
  不碰第二相表、历史 Ok 形不变。
- 共享助手改 classified 双子：duck_blob_refs
  （blob_v2_all/blob_ref_v2_exists_blob/
  blob_v2_insert/blob_ref_v2_put_classified，
  save_session 调用方同享）、duck_asset_rows_
  classified（blob 查找为 result，plain 包装保留
  save/catch_up 历史行形）、duck_asset_prepare_
  batch 的 preserved 扫描 classified（失败 stderr
  有声、空 preserved 形不变）、duck_message_
  indexes 与 update 第二相的 session_asset_
  delete_message/put classified，delete 第二相
  delete classified 失败 stderr 有声但保持 Ok
  true 形（消息行已删并 persist）。
- 形状不变：result/seq/bool 形、missing 的 Ok
  false、broken 后端历史默认逐字不变；classified
  存储失败 stderr 报失败（blob_v2/blob_ref_v2/
  session_asset duck backend: <op> failed: ...）
  并回 Error (Invalid msg)、零写不 persist；
  caller-shape 拒绝（Other_error）保留历史静默
  Invalid 措辞。sqlite 路径逐字不变。

### 诚实界

- 只改 append/update/delete 的 asset/blob_ref 第
  二相一族；save_session/catch_up 同步族（其
  asset 删除/put 与 catch_up 读面仍走旧面，共享
  的 duck_blob_refs 已 classified）、session_asset
  内联读面（list_session_assets/duck_session_
  assets）、event/job/account_state/
  project_directory/workspace 等接线点（无 OCaml
  调用方）仍走旧面，须逐族改线才消除。
- append 图片在 preflight 前已 externalize 暂存
  blob 文件（内容寻址、幂等），零写指 duck 文件；
  preflight 后第二相仍失败（竞态）时消息相已
  persist，update 回 Error、delete 保持 Ok true
  只加 stderr。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase127 14/14 ok（干净 duck
  append 图片 seq 200/get、update true、update/
  delete missing false、delete true 后 get None；
  损坏 blob_v2/blob_ref_v2/session_asset 三段各
  append 图片/update/delete 均 Error 且 stderr 报
  失败、文件零写；损坏 session_asset 时纯文本
  append 仍 Ok 200；显式 sqlite create/append 图
  片/update/delete 语义不变）。修前同 fixture
  5/14（见复现）。
- phase19–126 基线 3087 逐个亲跑全过（phase77
  计时偶发 17/18，单独复跑 18/18）；加 phase127
  共 3101。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十六阶段清单不变；本阶段只改
  asset/blob_ref 第二相调用方改线，无格式与覆盖
  面变化。候选尾巴余：save_session/catch_up 同步
  族、session_asset 内联读面、event/job/
  account_state/project_directory/workspace 等接
  线点、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第一百二十八阶段（2026-12-25，catch_up 同步族调用方改线）

选题理由：phase127 后 grep lib/ 核 plain 吞错面与
真实调用方，save_session 三路径（fast/slow/full，
千行量级）须单独分族、一次改完回归面过大；增量压
实动格式与崩溃恢复、风险高，重复强制键面过大，
doclist index 只是性能。边际最高是 save_session/
catch_up 同步族中可独立收口的 catch_up 一半：
catch_up_session_assets 有真实调用方（server_gap
asset follow），其读面 duck_decoded_messages 直走
plain session_message_list/session_part_list_session，
before/after 直走 plain session_asset_list_session，
写面 ignore 掉 session_asset_delete(_session) 结果、
put 直走 plain session_asset_put、行构建走 plain
duck_asset_rows；list_session_assets 内联读面同为
plain（revert 探针走 plain session_message_seq_of）。
损坏 message/part 段被读成零消息、catch_up 静默回
空 diff 且水位照常推进语义被掩盖；损坏 asset 段被
读成无资产、list 回 Ok []、删除结果被忽略后照样
persist 部分重索引；损坏 blob_v2 段资产行 blob
链接被静默丢弃。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

200 行 session_message + 200 行 session_part +
200 行 blob_v2 + 200 行 session_asset，逐表翻转一
字节（msgval00042/partval00042/assetval00042）后：
catch_up 三处均静默 Ok 空 diff（stderr 无声），
list_session_assets 静默 Ok []，
session_unchecked_message_ids 静默 []。修前新测试
5/10，干净、损坏 blob_v2 文本形与 sqlite 全过、
损坏五处全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml 新增 duck_session_assets_
  classified 与 duck_decoded_messages_classified：
  session_asset_list_session_classified、
  session_message_list_classified、
  session_part_list_session_classified，失败 stderr
  报失败（<family> duck backend: <op> failed: ...）
  并回 Error；plain 包装保留历史 list 形（broken
  后端空表、unchecked ids 空表但不再无声）。
- list_session_assets 的 asset 面与 revert 探针改
  classified（session_message_get_classified，损坏
  message 段不再静默解除 revert 隐藏）；catch_up 的
  before/decoded/after 全走 classified，任一失败回
  Error、零写、水位不推进，可重试。
- catch_up 写面前 preflight session_asset 全表
  （blob_v2 仅当 prepared draft 带 hash、真会碰表
  时），delete/delete_session/put 与行构建改
  classified 双子（session_asset_delete(_session)/
  put_classified、duck_asset_rows_classified）；
  caller-shape 拒绝（Other_error）保留历史静默
  Invalid 措辞，broken 后端历史默认不变，纯文本
  catch_up 不碰 blob_v2、历史 Ok 形不变。sqlite
  路径逐字不变。

### 诚实界

- 只改 catch_up 同步族与其内联 asset 读面；
  save_session 三路径（fast/slow/full，含其 asset
  删除/put 与 plain duck_asset_rows/duck_insert_
  parts）、event/job/account_state/project_
  directory/workspace 等接线点（无 OCaml 调用方）
  仍走旧面，须逐族改线才消除。
- catch_up 内 session_unchecked_message_ids 复读与
  duck_asset_prepare 的 preserved 扫描仍是 shape-
  bound 读（失败 stderr 有声、空形不变），竞态下
  preflight 后写面仍失败时不 persist，但内存态已
  删/put 的行可能被后续 persist 带出。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase128 10/10 ok（干净 duck
  list 200、catch_up removed 200 后 list 空、二次
  catch_up 空 diff；损坏 session_message/
  session_part/session_asset 三段 catch_up 均 Error
  且 stderr 报失败、文件零写；损坏 asset 时 list
  Error；损坏 message 时 unchecked [] 加 stderr；
  损坏 blob_v2 时纯文本 catch_up 仍 Ok removed
  200；显式 sqlite create/append 图片/catch_up/list
  语义不变）。修前同 fixture 5/10（见复现）。
- phase19–127 基线 3101 逐个亲跑全过；加 phase128
  共 3111。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十七阶段清单不变；本阶段只改 catch_up
  同步族调用方改线，无格式与覆盖面变化。候选尾巴
  余：save_session 三路径同步族、event/job/
  account_state/project_directory/workspace 等接
  线点、增量压实、重复强制键双文档语义、doclist
  index 页性能。

## 第一百二十九阶段（2026-12-25，save_session 同步族调用方改线）

选题理由：phase128 后 grep lib/ 核 plain 吞错面与
真实调用方，save_session 三路径（fast/slow/full，
真实调用方 store_wiring/session_deep）是剩余边际
最高的一族：其分类读（message list/get、part
count/list）、写面（keyed batch、delete/insert/
replace、asset delete/put、blob_ref put、seq-only
asset/ref 戳）与 plain duck_asset_rows/duck_insert_
parts、ignore 掉的 delete、只报 stderr 的 release
全走旧面。增量压实动快照格式与崩溃恢复、风险高；
重复强制键双文档面过大；doclist index 只是性能，
三者排后。本阶段三路径一次收完。只合成数据，未碰
真实 opencode.db。

### 复现（修前，合成数据）

200 行 session_message + 200 行 session_part +
200 行 blob_v2 + 400 行 blob_ref_v2 + 200 行
session_asset，逐表翻转一字节
（msgval00042/partval00042/assetval00042/
refmsg00042/bv2val00042）后以同 id 历史
save_session：损坏 session_message 静默 Ok 且
文件已写（零读分类后盲重写）；损坏 session_part
静默 Error（corrupt db file: frame checksum
mismatch，stderr 无声）且文件已写；损坏
session_asset/blob_ref_v2/blob_v2 均 Ok 且文件
已写（delete 被 ignore、release 只报 stderr、
message 相照样 persist 部分同步）。修前新测试
5/10，干净、损坏 blob_v2 纯文本新增与 sqlite
全过、损坏五处全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml 新增 save_session_write_error
  与 duck_save_second_phase_preflight：存储失败
  （kind <> Other_error）stderr 报分类失败行
  （<family> duck backend: save_session failed:
  ...）并置 store 标记，phase46 错误出口据此跳过
  persist，拒绝零写；caller-shape 拒绝
  （Other_error）保留历史静默 Invalid 措辞，
  broken 后端历史默认不变。duck_release_refs 拆出
  result 形 classified 双子（unit 形历史 stderr
  模板逐字保留）。
- save 入口在 session 行 journal 前 preflight 本
  会话 message/part 段（list_classified）；fast
  probe、slow snapshot/foreign 探针/downgrade part
  读、full 全表读改 classified（table_row_count
  是内存元数据、不载段，保留）。
- duck_save_apply（fast/slow 共用）按实际触表
  preflight 二相：deleted/changed、seq-only、
  blob refs/asset drafts 才查 asset/ref，blob_v2
  仅当 refs/带 hash draft/被释放 ref 命名 catalog
  时查，纯文本新增 save 不碰 blob 表、历史 Ok
  形不变；part 预检、keyed batch（Other_error
  仍历史 fallback、存储失败拒绝）、touched
  delete/release/part replace/insert、asset
  delete/put、duck_asset_rows_classified、
  seq-only asset/ref 列表与 put 全改 classified，
  无 ignore。full 路径 asset 准备提前到首个
  persist 前并先 preflight 二相，其余 delete/
  insert/parts/asset 面同改 classified。sqlite
  路径逐字不变。

### 诚实界

- 只改 save_session 同步族；event/job/
  account_state/project_directory/workspace 等
  接线点（无 OCaml 调用方）仍走旧面，须逐族改线
  才消除。
- 拒绝时 session 行已 journal 在内存（入口
  preflight 拒绝的 message/part 除外），可能被
  后续成功 persist 带出；文件在拒绝当下零写。
  preflight 后竞态下写面仍失败时不 persist，但
  内存态已 journal 的部分行可能被后续 persist
  带出；duck_blob_refs 与 asset prepare 的
  preserved 扫描仍是 shape-bound（失败 stderr
  有声），靠 preflight 在损坏段情形先拒绝。
- 入口 preflight 每 save 列本会话 message/part
  行（fast 路径亦然），长会话多一次线性读；
  未在 bear 真实图上验证；真实 opencode.db 未
  碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase129 10/10 ok（干净 duck
  save/fast append/slow truncation；损坏
  session_message/session_part/session_asset/
  blob_ref_v2/blob_v2 五段 save 均 Error 且
  stderr 报失败、文件零写；损坏 blob_v2 时纯
  文本新增 save 仍 Ok；显式 sqlite save/append/
  list 语义不变）。修前同 fixture 5/10（见复现）。
- phase19–128 基线 3111 逐个亲跑全过（phase77
  计时偶发 17/18，单独复跑 18/18）；加 phase129
  共 3121。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十八阶段清单不变；本阶段只改
  save_session 同步族调用方改线，无格式与覆盖
  面变化。候选尾巴余：event/job/account_state/
  project_directory/workspace 等接线点、增量
  压实、重复强制键双文档语义、doclist index
  页性能。

## 第一百三十阶段（2026-12-25，耐久 event 日志调用方改线）

选题理由：phase129 后 grep lib/ 核 plain 吞错面与真实
调用方，event/event_sequence 表虽已接线（phase5/19）、
event_sequence 自身面 phase117 已改 classified，但耐久
日志复合面仍是剩余边际最高的一族：Event_sequence.
append（真实调用方 server_gap record_durable_event）
在 duck 路径先推进并 persist duck seq、再把 event 行
INSERT 进 sqlite，而 event_log_read 读 duck 表——干净
情形下记录的事件对 session.log replay 不可见、seq
空洞已落盘；Sqlite_store 的 event_append/latest_seq/
log_read/scan_type（server_handlers/server_events
replay 与 stats）、instruction_advance_epoch_current
（cli compaction）、stats_compaction_usage 全走 plain
面，损坏段静默 Error/None/[]/epoch 重置为 0/Some
零用量。event/job/account_state 等无调用方接线点、
增量压实、重复强制键双文档、doclist index 性能均
排后。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 event（ses00130，evval00042）+ 201 行
event_sequence（ownval00042）+ instruction_state
epoch 5：干净 Event_sequence.append 返回 Ok seq 200
但 log_read 看不到该行（行进了 sqlite）；损坏 event
段时 Event_sequence.append 仍 Ok 且文件已写（seq
推进落盘、行进 sqlite）、Sqlite_store.event_append
静默 Error、log_read/scan_type 静默 []、
stats_compaction 静默 Some 零用量、
advance_epoch_current 静默把 epoch 重置为 0；损坏
event_sequence 段时 latest_seq 静默 None、两条
append 均静默 Error。修前新测试 3/13，干净 foreign
owner、干净 Sqlite_store append 与 sqlite 全过，
其余十处全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml 新增 event_append_owned
  （owner 形，event_append 签名逐字不变）：append 在
  同一 duck 锁段内 check_cells_classified 校验、
  event_all_classified preflight event 表、
  event_sequence_append_classified 推进 seq、
  event_insert_classified 插行，单次 persist；存储
  失败（kind <> Other_error）stderr 报分类失败行
  （event duck backend: append failed: ...）并拒绝
  零写、seq 不推进；caller-shape 拒绝（foreign
  owner、超界格，Other_error）保留历史静默 Invalid
  措辞逐字，broken 后端历史默认不变。
- event_latest_seq/log_read/scan_type 改 classified
  读（None/[] 形状不变、失败 stderr 有声）；
  instruction_advance_epoch_current 损坏 event 段时
  stderr 报失败、保留 0 形状但跳过 advance（不再
  重置 epoch，broken 历史默认不变）；
  stats_compaction_usage 损坏时 stderr 报失败并返
  None 走调用方内存回退，不再 Some 零用量。
- lib/event_sequence.ml append 两路径统一委托
  event_append_owned（sqlite 路径仍走原
  event_append_sqlite、owner 历史不查，逐字不变）；
  duck 路径 seq+行同段同 persist，消除 split-brain。
  其余 event_sequence 面（phase117）不变。

### 诚实界

- 只改耐久 event 日志复合面；event_store/job/
  account_state/project_directory/workspace 等无
  OCaml 调用方接线点仍走旧面，须逐族改线才消除；
  stats 其余 duck 扫描（session_message/session_part
  plain all）与 instruction_at 的 plain
  session_message_list 未动。
- append 每调用 preflight 全 event 表（event_all），
  长日志多一次线性读；preflight 后竞态下 insert
  仍失败时不 persist，但内存态已 journal 的 seq
  可能被后续成功 persist 带出。未在 bear 真实图上
  验证；真实 opencode.db 未碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase130 13/13 ok（干净
  Event_sequence.append 行对 log_read 可见、foreign
  owner 逐字、Sqlite_store append/log/scan/latest；
  损坏 event 段两条 append Error+stderr+零写+seq
  不推进、log_read/scan_type []+stderr、
  stats_compaction None+stderr、advance 0 形状+
  stderr+epoch 不重置；损坏 event_sequence 段
  latest_seq None+stderr、两条 append Error+stderr+
  零写；显式 sqlite append/log/latest 不变）。修前
  同 fixture 3/13（见复现）。
- phase19–129 基线 3121 逐个亲跑全过（phase77
  计时偶发 17/18，单独复跑 18/18）；加 phase130
  共 3134。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百二十九阶段清单不变；本阶段只改耐久
  event 日志调用方改线，无格式与覆盖面变化。候选
  尾巴余：event/job/account_state/project_directory/
  workspace 等接线点、stats 其余 plain 扫描、
  instruction_at plain 读、增量压实、重复强制键
  双文档语义、doclist index 页性能。

## 第一百三十一阶段（2026-12-25，stats/instruction_at 调用方改线）

选题理由：phase130 诚实界点名的剩余 plain 扫描是
边际最高的一族：stats_main_usage/stats_activity/
stats_models 经 plain session_message_all、
stats_tools 另经 plain session_part_all 扫描（真实
调用方 server_handlers stats），损坏段静默答 Some
零用量/Some []、绕过调用方内存回退；instruction_at
经 plain session_message_list 读 instruction
notices，损坏 session_message 段静默丢 notices 答
陈旧 epoch 基线，instruction_fork_seed 把陈旧基线
落盘进子会话。event/job/account_state/
project_directory/workspace 等无调用方接线点、
增量压实、重复强制键双文档、doclist index 性能
均排后。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行 session_message（ses00131：100 assistant 带
tokens/cost/model、99 user、seq5 system notice 带
delta k=h1，marker msgval00042）+ 200 行
session_part tool（partval00042）+ instruction_state
epoch0/through10/initial k=h0/current k=h1 + 子会话
ses00132：干净 stats 四面与 instruction_at/fork
seed 全对；翻转 message 段一字节后 stats 四面静默
Some 零/[]、instruction_at 静默 Some 陈旧基线
（at_current=k=h0）、fork seed 把陈旧基线落盘子会话；
翻转 part 段一字节后 stats_tools 静默 Some 缺工具。
修前新测试 6/13，干净与 sqlite 全过，其余七处全红。

### 机制（无格式变更，DUCKDB7）

- lib/sqlite_store.ml stats_duck_messages 改
  session_message_all_classified，存储失败 stderr
  报分类失败行（session_message duck backend:
  stats failed: ...）并返 None，stats_main/activity/
  models/tools 四面透传 None 走调用方内存回退，
  不再 Some 零用量；stats_tools 的 part 扫描改
  session_part_all_classified，同形 None+stderr。
- instruction_at 的 notice 读改
  session_message_list_classified，存储失败 stderr
  报失败并返 None，fork seed 走既有 fresh-baseline
  None 路径（epoch=copied+1、initial=current），
  不再落盘陈旧基线；broken 后端历史空表形状不变，
  sqlite 路径逐字不变。

### 诚实界

- 只改 stats 其余 plain 扫描与 instruction_at
  plain 读；event_store/job/account_state/
  project_directory/workspace/session_asset/
  session_part 等无 OCaml 调用方接线点仍走旧面，
  mcp_resilience prune 的 kv_rows/kv_delete plain
  面（损坏时静默不剪）未动，须逐族改线才消除。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase131 13/13 ok（干净 stats
  四面计数、instruction_at delta、fork seed 继承；
  损坏 message 段 stats 四面 None+stderr+零写、
  instruction_at None+stderr、fork seed fresh
  baseline；损坏 part 段 stats_tools None+stderr+
  零写、stats_main 不受影响；显式 sqlite 不变）。
  修前同 fixture 6/13（见复现）。
- phase19–130 基线 3134 逐个亲跑全过（phase77
  本轮 18/18）；加 phase131 共 3147。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，第十九
  阶段清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十阶段清单不变；本阶段只改 stats/
  instruction_at 调用方改线，无格式与覆盖面变化。
  候选尾巴余：event/job/account_state/
  project_directory/workspace 等接线点、
  mcp_resilience prune plain 面、增量压实、重复
  强制键双文档语义、doclist index 页性能。

## 第一百三十二阶段（2026-12-25，mcp_resilience prune 调用方改线）

选题理由：phase131 诚实界点名的 mcp_resilience prune
kv plain 面是边际最高的一件——本轮 grep 全仓 plain 面
调用点核实：event/job/account_state/project_directory/
workspace/session_asset/session_part/account 等接线点
只有测试调用方、无 OCaml 调用方，Sqlite_store.exists
的 workspace 分支与 Sqlite_file.dump_sql 的 select_all
同样无真实调用方；唯有 Mcp_resilience.prune 经
mcp_wiring 每池一次真实调用，损坏 kv 段时 plain
kv_rows 答 []、prune 静默不剪过期 saved tool
listings 且无任何 stderr 痕迹，plain kv_delete 失败
被 ignore 后仍 persist。增量压实（动格式与崩溃恢复）、
重复强制键双文档（面过大）、doclist index 页（纯
性能）均排后。只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

200 行过期 mcp/tools/kNNNNN（marker kvval00042，带
updated 戳但 time_updated 超 30 天 TTL）+ fresh 带戳、
recent unstamped、recent 非 JSON、future unstamped、
old 非前缀行各一：干净 prune 谓词全对；翻转 kv 段
一字节后 prune 两次均静默无 stderr、零写（过期行
永远剪不掉且无痕）。修前新测试 8/10，干净与 sqlite
全过，损坏两处全红。

### 机制（无格式变更，DUCKDB7）

- lib/mcp_resilience.ml prune 的 duck 分支改
  kv_rows_classified 读、kv_delete_many_classified
  一次删（顺序删语义与逐条 kv_delete 相同、一次
  persist 不变）；存储失败 stderr 报分类失败行
  （kv duck backend: prune failed: ...）并拒绝零写，
  不再静默不剪、也不再删失败仍 persist。
- 谓词、broken 后端历史静默、sqlite 路径逐字不变；
  无 caller-shape 拒绝面（prune 无 Other_error 形）。

### 诚实界

- 只改 prune 一处真实调用方；event/job/account_state/
  project_directory/workspace/session_asset/
  session_part/account 等无 OCaml 调用方接线点、
  exists workspace 分支、dump_sql select_all 仍走
  旧面，须有真实调用方时逐族改线才消除。
- 未在 bear 真实图上验证；真实 opencode.db 未碰，
  只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含 pty_daemon）。
- 新增 test_duck_phase132 10/10 ok（干净 prune 静默、
  剪过期/unstamped/非 JSON、留 fresh/future/非前缀、
  二次 prune 静默 no-op；损坏 kv 段 prune 两次
  stderr 分类失败行+零写、直载仍 Corrupt_file；
  显式 sqlite prune 不变）。修前同 fixture 8/10
  （见复现）。
- phase19–131 基线 3147 逐个亲跑全过（phase77 本轮
  过）；加 phase132 共 3157。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段清单）。
  TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十一阶段清单不变；本阶段只改
  mcp_resilience prune 调用方改线，无格式与覆盖面
  变化。候选尾巴余：event/job/account_state/
  project_directory/workspace 等无调用方接线点、
  增量压实、重复强制键双文档语义、doclist index
  页性能。

## 第一百三十三阶段（2026-12-25，剩余接线 store 改线）

选题理由：phase132 后 grep 全仓 plain 面核候选现状——
增量压实要动 snapshot_plan 的全表物化与段/索引重建
（未变表段帧可原样拷贝，但索引段含绝对行偏移、
前缀尺寸一变就要重建，手术深、崩溃恢复面大）；
重复强制键双文档须同时改 duck MATCH、导出写者与
派生三面（bm25 docsize 后写胜、averages 计两份），
面过大；doclist index 页纯 sqlite 侧寻道性能，
phase76 已探针删页全正常。边际最高是把 phase132
点名的剩余 plain 面一次收完：event/job/
account_state/project_directory/workspace/
session_asset/session_part/account(+control) 八个
接线 store（无 OCaml 调用方、只有测试，是上游
parity 的接线点，未来调用方不该继承静默吞错）与
Sqlite_store.exists 的 workspace 分支。八 store 的
classified 双子 phase87/92/95/105 已全齐，改线
机械、低风险，且收完后 store 层无 plain 吞错面
残留（grep 核实）。只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

每表 200 行（marker *val00042）+ FK 父行，逐表翻转
一字节后：八 store 的 get/list/all 与 exists
workspace 均静默答 None/[]/Ok false，stderr 无声，
与真缺行不可区分；损坏 project/account/
session_message 父段时 project_directory upsert、
account_state set 静默以「FOREIGN KEY constraint
failed」误报缺父行被丢、session_part put 以同一
误报拒绝。修前新测试 5/17，干净读写、真缺父行
FK 措辞与 sqlite 全过，损坏十二处全红（损坏
account_state 时 account_delete 修前已由 raw 层
FK 级联触表拒绝、零写，本阶段改由 preflight
先行拒绝并传播 clear_active 结果）。

### 机制（无格式变更，DUCKDB7）

- 八 store 全部改 classified 双子：读面形状不变
  （option/list/bool），存储失败 stderr 报分类
  失败行（<family> duck backend: <op> failed:
  ...）；写面 result/unit/bool 形状与 dropped
  措辞逐字不变，消息取 classified e.message。
  broken 后端历史默认不变，sqlite 路径逐字不变。
- FK 父查改 classified（account/project/
  event_sequence/session_message/blob_v2 父段读
  行校验，session_v2 父查走 exists_classified
  同 blob_family 口径）：损坏父段报损坏本身，
  真缺父行保留历史 FK 措辞逐字。
- Account_store.account_delete 先 preflight
  account_state 全表、再删、再传播
  account_state_clear_active_classified 结果，
  不再 ignore：拒绝零写、不 persist 部分级联。
- Sqlite_store.exists 的 workspace 分支改
  workspace_get_classified，与 project/session_v2
  分支同形（损坏答 Ok false 加 stderr）。

### 诚实界

- 八 store 仍无 OCaml 调用方，本阶段消除的是
  接线点本身的静默吞错，不声称有真实调用方
  受益；dump_sql 的 select_all 本就把 Error 写进
  dump 注释、非静默，未动。
- session_v2 父查的 covering meta 路径不读行
  字节（phase88 可见性界），session_v2 行字节
  损坏对 FK 检查仍不可见，同 blob_family 既有
  口径。
- 未在 bear 真实图上验证；真实 opencode.db 未
  碰，只合成数据。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase133 17/17 ok（干净八
  store 读写静默；损坏 account/control_account/
  account_state/workspace/project_directory/
  event/job/session_asset/session_part 九段读
  形状不变加 stderr 加零写，exists workspace
  同形；损坏 account_state 时 account_delete
  拒绝零写；损坏 project/account/message 父段
  报损坏非 FK 误报；真缺父行 FK 措辞逐字；
  显式 sqlite 八 store 语义不变）。修前同
  fixture 5/17（见复现）。
- phase19–132 基线 3157 逐个亲跑全过（phase77
  计时偶发 17/18，单独复跑 18/18）；加 phase133
  共 3174。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并门槛
  满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十二阶段清单不变；本阶段只改剩余
  接线 store 与 exists workspace 分支改线，无
  格式与覆盖面变化，store 层 plain 吞错面至此
  收完。候选尾巴余：增量压实、重复强制键双
  文档语义、doclist index 页性能。

## 第一百三十四阶段（2026-12-25，FTS5 doclist index 页导出）

选题理由：phase133 后候选尾巴余增量压实、重复
强制键双文档、doclist index 页性能三件。增量
压实要动 snapshot_plan 全表物化与段/索引重建
（索引段含绝对行偏移，前缀尺寸一变即须重建，
崩溃恢复面大）；重复强制键双文档须同改 duck
MATCH、导出写者与派生三面（bm25 docsize 后写
胜、averages 计两份），面过大。doclist index
页是三件中唯一可一阶段闭合且有真 sqlite 差分
钉死的：phase76 导出写者拆 doclist 跨叶但不写
index 页，_idx pgno 恒偶数，sqlite 在导出文件
上按 rowid 寻道长 doclist 只能顺序扫续叶。
只合成数据，未碰真实 opencode.db。

### sqlite 真语义（Python sqlite3 3.45.1 探针）

- index 页是 _data 的 interior 页：id 为
  (segid lsl 37) lor (1 lsl 36) lor start_leaf
  （start_leaf 为 doclist 条目所在叶），该叶的
  _idx pgno 为奇数 2*leaf+1。blob 为 varint 0、
  首个被索引叶 pgno、其后每叶一条 signed
  varint：该叶 fresh doclist 区首个 rowid 与
  上一被索引叶首 rowid 之差（首条为绝对值，
  负 rowid 走 signed 9 字节形）；索引开始后的
  纯补全叶记 0，首个 fresh 叶之前的纯补全叶
  跳过、pgno 指向其后（巨型首文档 30000 次
  common + 6000 小文档：interior 为
  [0,8,2,786,1349,1349,1349]；巨型末文档则
  fresh 叶后跟一串 0 至末叶）。单巨型文档无
  fresh 条目则无 index 页。
- sqlite 写者的触发带位置怪癖：doclist 跨满
  五叶且是段内末词时写 index（detail=full
  5394 文档、detail=none 16176 文档为界），
  同一 doclist 后跟另一词时要跨到第六叶才写
  （aaa6000+bbb100 无、aaa6740+bbb100 有；
  aaa bbb 各 6000 只有 bbb 有、各 6800 两者
  都有）。index 页是可选寻道优化：删页并清
  奇数位后 MATCH/bm25/integrity-check/删除/
  插入/optimize 全正常（phase76 探针），手工
  给 aaa6000+bbb100、aaa1300+common4500+zzz、
  aaa bbb 各 6000 的首词补上 index 页同样全
  正常（本阶段探针）。故本写者不镜像位置
  怪癖，按跨度统一写。

### 机制（lib/sqlite_file.ml，无 duck 格式变更）

- fts_build_segment 的 split 路径追踪每个
  doclist 的 start_leaf 与其后各叶 fresh 区
  首 rowid（start_continuation 返回途中刷掉
  的纯补全叶号与 fresh 区所在叶；fresh 区
  为空被迫整条移续叶的叶、尾随补全叶按上
  述 0/跳过口径记）。doclist 跨至少五叶且
  start_leaf 后有 fresh 条目时生成 interior
  blob，同 start_leaf 只生成一份；返回三元组
  增加 interiors，_idx 行 pgno 对 start_leaf
  置奇。fts_emit 把 interior 页写进 _data
  （id 带 bit36），结构记录 pgnoLast/nMerge
  仍只计叶。导入侧本就忽略 bit36 页，往返
  快照不变。DUCKDB7 不变，duck_db.ml 未动。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase134 fixture 八张 FTS（aaa bbb 各 6000、
  aaa1300+common4500+zzz、巨型首文档+6000、
  common4000、单巨型文档、detail=none
  20000、prefix='2' 6000、external 负 rowid
  6000）：导出文件 integrity_check ok、FK 空、
  八表 FTS5 integrity-check 全过；16 条 MATCH
  计数全对（含 co*/un* 前缀、AND）；rowid
  区间寻道 7 处全对（含负 rowid 区间）；
  interior 累计 rowid 与逐叶 fresh 区首 rowid
  亲核逐项相同（八表全部 interior）。副本删
  3 行、插 2 行后八表 optimize，integrity 与
  FTS5 integrity-check 再过，计数全对。
- 本写者叶体容量 4046B 比 sqlite 略小，续叶
  每叶 1348 文档（sqlite 1349），interior
  delta 随本写者叶形，非逐字镜像 sqlite 叶。

### 诚实界

- 只做导出侧 index 页；duck 内 MATCH 本就走
  内存倒排索引，不受影响。跨五叶但 start 后
  无 fresh 条目的 doclist（单巨型文档）不写
  index，同 sqlite。sqlite 位置怪癖不镜像：
  本写者给非末词五叶 doclist 也写 index，
  已探针证 sqlite 接受，optimize 后 sqlite
  会按自己的规则重写、可能丢掉该页，属
  正常。寻道性能未测时（正确性差分已钉，
  index 页使 sqlite 可跳叶寻道是其设计
  用途）。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称
  lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase134 12/12 ok（双大
  doclist 与 mid-leaf 起始 exact interior、
  巨型首文档自首 fresh 叶索引、小 doclist 与
  单巨型文档不索引、detail=none、prefix、
  负 rowid signed、奇数 _idx 与 interior
  一一对应、往返快照逐格相等）。修前同
  fixture 6/12，索引六处全红。
- phase19–133 基线 3174 逐个亲跑全过
  （phase77 计时偶发 17/18、单独复跑
  18/18）；加 phase134 共 3186 ok/0 fail。
  显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、index 页寻道性能
  实测；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十三阶段清单不变；本阶段只加
  FTS5 导出 doclist index 页，无格式与覆盖
  面变化。候选尾巴余：增量压实、重复强制
  键双文档语义。

## 第一百三十五阶段（2026-12-25，重复强制键双文档语义）

选题理由：phase134 后候选尾巴余增量压实与重复
强制键双文档两件。增量压实要动 snapshot_plan
全表物化与段/索引重建（索引段含绝对行偏移，
前缀尺寸一变即须重建，崩溃恢复面大），一阶段
安全闭合风险高；重复强制键虽须同改 duck
MATCH、导出写者与派生三面，但三面共用同一
合并模型、且有真 sqlite 差分钉死，本阶段闭合。
只合成数据，未碰真实 opencode.db。

### sqlite 真语义（Python sqlite3 3.45.1 探针）

- external content_rowid 强制后同 rowid 的两
  （或多）文档并存：逐词后写胜——最后含该词
  的文档（内容扫描序）整份位置表（全列）胜出，
  只在早文档出现的词保留。故 AND/列过滤跨对
  命中、短语按合并位置判（alpha zzz / zzz
  beta 同 rowid 7："alpha beta" 命中、
  "alpha zzz" 不命中、"zzz beta" 命中），
  NEAR/锚点同理；词在两文档都出现时 tf 与
  位置只算后文档。averages N 与总量计每份
  文档，_docsize 后文档胜（空后文档长 0、
  bm25 长度不垫 1），df 只计 rowid 一次。
- prefix 叶：无适用 prefix 索引时各词位置
  并集（同位置塌缩，apple apple + apricot
  ap* tf=2）；有长度不小于查询前缀的 prefix
  索引时用最小适用长度的 prefix 词自身后写
  胜 postings 并集（prefix='2' ap*/a* tf=1、
  app* 仍并集 tf=2；phrase 末词 prefix 同规）。
- bm25 需读内容行时（detail=column/none 的
  tf、columnsize=0 的长度）sqlite 按
  content_rowid 等值（列亲和下比较：TEXT 列
  比十进制文本、数值/BLOB 列比整数）查内容
  表，首个匹配行供 tf/长度——只在另一文档的
  词 tf=0（bm25 -0.0）；无匹配行（'7x'/'7y'
  双文档、乃至单个 '7x' 强制键）bm25 报
  database disk image is malformed，rowid-only
  查询与 detail=full+columnsize=1 不读内容、
  正常。detail=column 的 df 仍按索引计。

### 机制（lib/sqlite_file.ml，无 duck 格式变更）

- duck MATCH：文档按 rowid 稳定排序后合并为
  伪文档——逐词与逐 prefix 索引词的后写胜
  位置表、内容查找行（首个亲和等值匹配）、
  后文档 _docsize 长；匹配/df 走索引位置，
  detail!=full 的 tf 走查找行 token，cs0 长度
  走查找行，命中且无查找行时报 malformed
  （Other_error、消息逐字 sqlite）。averages
  仍计全部文档。无 column_types 时亲和未知、
  按 BLOB 等值查找（phase79 界延续）。
- 导出写者：external 文档不再拒绝重复键；
  段构建 postings 带文档序、doclist 逐词只留
  后文档 postings（prefix 词同），_docsize
  逐 rowid 只写后文档，averages 计全部。
- 派生：重复强制键不再点名跳过，spec 照常
  派生（内容表不可读仍点名跳过）；导入本就
  留逻辑行、稳定序不变。DUCKDB7 不变，
  duck_db.ml 未动，sqlite 路径逐字不变。
- 旧期望随语义更新、计数不变：phase65
  ft_dup 改派生（fts5 8→9、导出表 50→54、
  影子 32→36），phase66 重复导出改成功，
  phase80 重复 MATCH/导出/派生改双文档成功。

### 差分读数（Python sqlite3 3.45.1，合成 fixture）

- phase135 fixture 四张 FTS（full、detail=
  column、prefix='2'、detail=none+cs0，同
  重复键内容表）导出文件与 sqlite 自建
  fixture（full + detail=column）12 条 MATCH
  （词/短语/AND/NOT/NEAR/prefix/列过滤/OR）
  rowid 与 bm25 逐项全同，派生再导出同样
  全同；三文件 integrity_check ok、FK 空、
  FTS5 integrity-check 全过。副本四表
  optimize 后读数不变；删首文档（delete
  命令）后 alpha/red 只剩 rowid 8、beta/blue
  仍在 7、zzz 消失，插入新文档后 MATCH 与
  integrity 正常。detail=none+cs0 无查找行
  在导出文件上同样 malformed。
- duck MATCH 精确 bm25 钉死：双文档词/短语、
  common 后写 tf、prefix 并集与索引两形、
  detail=column 查找 tf（含 -0.0）、cs0 查找
  长度、空后文档长 0、三重复。

### 诚实界

- 只做 external 重复强制键（及同机制的单个
  强制键内容查找）；contentful/contentless
  rowid 本就唯一。文档序以 duck 行序/内容
  扫描序为准，导入稳定序保之；手工乱序的
  duck 行按行序后写胜。无 column_types 时
  查找亲和按 BLOB，TEXT 列 '7' 会误报
  malformed（既有界）。highlight/snippet
  duck 无此面。增量压实仍未做。真实
  opencode.db 未碰，只合成数据；不声称
  lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase135 22/22 ok（双文档
  MATCH 精确 bm25/短语/AND/NOT/NEAR、common
  后写、prefix 并集与索引、detail=column
  查找 tf、无查找 malformed 三形、cs0 查找
  长度、空后文档、三重复、导出四表/docsize/
  averages/再导入/派生、fixture 导入/派生/
  派生导出再导入）。修前同 fixture 2/22。
- phase19–134 基线 3186 逐个亲跑全过
  （phase77 本轮序列内 18/18）；
  加 phase135 共 3208 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时
  目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十四阶段清单不变；本阶段收
  重复强制键双文档语义，无格式变化。候选
  尾巴余：增量压实。

## 第一百三十六阶段（2026-12-25，增量压实第一子步：未触表帧复用）

选题理由：phase135 后候选尾巴只余增量压实。整件
（只重写变更段、物理写放大消除）要动格式与崩溃
恢复面，一阶段闭合风险高；本阶段切可独立落地
验证的子步：journal 压实的 snapshot 重写不再
物化/重编码/重建索引未触表，只把其段帧与索引帧
校验后原样拷贝。目录本就以绝对偏移指向任意帧，
故无格式变更（DUCKDB7）、旧文件照读、崩溃恢复
语义（临时文件 + fsync + rename）逐字不变。只
合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 四表（small 10 行在前、big 12000 行约
4.9MB packed、mid 3000 行、churn 200 行，snapshot
6,472,454B，各带 id 索引），冷重开后只改 small
一行、journal append 后压实：修前 big/mid/churn
全被物化，heap 71,168 → 2,527,232 words（约
19.6MB 增长，全是未触表行数据），新测试首版
16/24，复用八处全红、正确性不变量全绿。

### 机制（lib/duck_db.ml，无格式变更）

- 资格核查（reuse_candidates）：仅当重写目标就是
  本 db 的 DUCKDB7 基文件且盘上文件仍是载入时那
  个（inode、尺寸、magic、header/目录帧校验和、
  目录 snapshot_end 逐项核对）才考虑复用，任一
  存疑回退历史全量路径，其物化守卫照旧报原错
  （基文件被换、段损坏措辞不变）。表须自基
  snapshot 未触：仍懒加载、overlay 空、非 stale、
  待 journal 无该表 op、段行数合账、已声明索引
  全有基帧且在 snapshot 内、段帧在旧目录之后、
  chunk 表全无（unpacked）或全为 DUCKDB7 子块表
  （packed）。
- 布局：复用段/索引帧校验 lane64 后原样写回旧
  偏移（索引行偏移因此仍有效），变更表帧追加
  到旧 snapshot_end 之后，目录最后 seek 回填；
  被取代帧成为 snapshot 内死字节（临时文件里是
  稀疏洞）。目录将变长（新表/新索引/段数或
  chunk 数增长）、无可复用字节、或死字节过
  1MiB 且过复用字节四分之一时，回退历史连续
  全量重写并回收死字节。复用表压实后仍懒加载
  （段偏移不变、只更新 inode，payload 相对的
  解析缓存仍有效）。
- 损坏的复用帧在拷贝校验时失败，分类与措辞同
  物化它（corrupt db file: frame checksum
  mismatch），临时文件丢弃、原文件与 journal
  不动。新增 last_compaction_stats 报最近一次
  成功 snapshot 重写的复用表数/复用字节/重建
  字节/死字节；失败不记。sqlite 路径逐字不变。

### 读数（合成 fixture）

- 上述小改压实：big/mid/churn 压实后仍懒加载，
  heap 71,168 → 71,168 words（零增长）；
  stats reused_tables=3、reused=6,279,041B、
  rebuilt=214,780B（含目录内 big 的 chunk 表约
  153KB 与 small 段/索引）、dead=20,366B（旧
  small 帧）。
- churn 每轮重建约 600KB 帧追加、旧帧转死字节：
  文件 7,144,031 → 7,771,874B 两轮仍复用 big，
  第三轮死字节过阈回退全量回收至 6,474,454B，
  stats 复用清零，数据完整。

### 诚实界

- 复用字节仍要读、校验、写进临时文件：省的是
  物化（RSS）、重编码与索引重建，不是物理写
  放大；物理写消除（copy_file_range/reflink 或
  格式级段共享）是后续子步，未做。
- 只复用仍懒加载的未触表；已物化的未变表（长
  驻进程内反复压实）尚未复用，须先记录其
  snapshot 布局。目录变长的压实整轮回退全量；
  载入后新声明索引的表首轮压实不复用（域索引
  补声明的旧文件同理），次轮起复用。死字节阈
  内文件可比连续布局大至多约复用字节四分之一
  加 1MiB。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称 lion
  合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase136 28/28 ok（冷载懒、
  小改压实未触三表仍懒 + heap 零增长 + stats
  复用拆分、journal 清、lookup/重载数据完整、
  二次复用、churn 死字节阈回收、损坏复用段
  失败原文件/journal 不动且不记 stats、目录
  变长回退正确、撕裂尾压实、基文件被换拒绝）。
  修前首版同 fixture 16/24（见复现）。
- phase19–135 基线 3208 逐个亲跑全过；加
  phase136 共 3236 ok/0 fail。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite，第十九
  阶段清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十五阶段清单不变；本阶段收增量
  压实第一子步（未触懒表帧复用），无格式
  变化。候选尾巴余：增量压实后续子步（已物化
  未变表复用、物理写放大消除、目录变长时
  部分复用）。

## 第一百三十七阶段（2026-12-25，增量压实第二子步：已物化未变表帧复用）

选题理由：phase136 后候选尾巴三件中，已物化未变
表复用边际最高——长驻进程读过大表后每次 journal
压实仍全量重编码/重排索引，同进程建库保存后更是
永不复用，这是 OCOC 正常形态；copy_file_range 只
省物理写（校验仍须读）、目录变长部分复用收益窄，
均排其后。本阶段无格式变更（DUCKDB7），只合成
数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 四表（small 10 行、big 8000 行、mid/plain
各 2000 行，snapshot 4,329,957B，small/big/mid 带
id 索引）。冷重开物化 big/mid/plain 后只改 small
一行压实：修前 reused_tables=0、rebuilt
4,331,957B 全量重写；同进程建库保存后压实同样
0 复用；物化后盘上 big 段被改坏一字节，修前压实
凭内存行静默重写成功、损坏被掩盖。新测试首版
11/21，复用与损坏八处全红、正确性不变量全绿。

### 机制（lib/duck_db.ml，无格式变更）

- 每表新增 base_layout：物化时 overlay 为空（行与
  snapshot 逐字一致）保留段布局（偏移/长度/行数/
  chunk 表，解析行缓存剥空、不留副本）；每次
  snapshot 重写后按 plan 回填全部物化表布局（新
  inode/偏移/chunk 表），懒表布局仍在 snap 内。
- 布局在每个行变异点显式清除：insert（live）、
  delete_where、raw_map_rows（FK set-null 经此）、
  FK cascade、keyed_apply（live）、journal 重放
  I/D/R、reconcile_schema 改列。不只靠 snap_stale
  （重放 D/R 不设它、只清索引）。overlay 折叠的
  物化不留布局。
- reuse_candidates 资格扩到物化表：base_layout
  在、内存行数合账、其余 phase136 核查（inode/
  尺寸/magic/header/目录校验、未 stale、无待
  journal op、索引帧在 snapshot 内、chunk 表
  一致）逐字不变。复用表内存行保留、仍物化；
  损坏帧拷贝校验失败分类/措辞、临时文件丢弃、
  原文件与 journal 不动，同 phase136。sqlite
  路径逐字不变。

### 读数（合成 fixture）

- 物化未变压实：reused_tables=3、reused
  4,194,131B、rebuilt 179,560B（含目录内 chunk
  表）、dead 41,733B；同进程建库保存后压实同为
  3 表复用；同 db 值第二次压实仍 3 表（布局已
  刷新新 inode）。
- 变异排除：mid 键控更新后 small/big/plain 复用、
  mid 重建；plain insert 后 small/big/mid 复用；
  journal 重放删除 mid 后 big/plain 复用、删除
  不复活。重建 big 本身会触发 phase136 死字节
  回收阈回退全量，属既有口径。

### 诚实界

- 复用字节仍读/校验/写临时文件，物理写放大未
  消（copy_file_range/reflink 或格式级段共享仍
  是后续子步）；目录变长整轮回退全量不变（如
  带 chunk 表的表 insert 使目录长 8B）；载入后
  新声明索引的表首轮不复用不变。布局记录只加
  每段一条小记录、无行副本。未在 bear 真实图
  验证；真实 opencode.db 未碰，只合成数据；不
  声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase137 21/21 ok（同进程复用、
  物化未变复用 + 仍物化 + lookup/重载完整、二次
  复用、键控更新/insert/重放删除排除、物化后
  段损坏失败原文件/journal 不动且不记 stats）。
  修前首版同 fixture 11/21（见复现）。
- phase19–136 基线 3236 逐个亲跑全过（phase77
  18/18，无偶发）；加 phase137 共 3257 ok/0
  fail。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增量
  压实第二子步（已物化未变表复用），无格式
  变化。候选尾巴余：增量压实后续子步（物理写
  放大消除、目录变长时部分复用）。

## 第一百三十八阶段（2026-12-25，增量压实第三子步：目录变长部分复用）

选题理由：phase136/137 后候选尾巴两件中，目录
变长部分复用边际最高——往 packed（带索引）表
append 使其目录 chunk 表按 8B/256B payload
增长，OCOC 正常形态（追加消息、journal 压实）
几乎每轮目录都变长、整轮回退全量重建，复用
等于没落地；copy_file_range 只省物理写（校验
仍须读字节），且须新增 C stub，排其后。本阶段
无格式变更（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture 四表（big 8000 行居首、mid 1000、small
10、plain 2000，big/mid/small 带 id 索引，
snapshot 4,108,429B，目录 108,963B）。冷重开
往 mid append 100 行（目录长到 109,631B，
+668B）后压实：修前 reused_tables=0、rebuilt
4,130,588B 全量重写，big 被迫物化；连续三轮
append、物化后 append、新建表（目录条目增长）
同样 0 复用。新测试修前 13/20，七处红全是
目录增长下复用，正确性不变量全绿。

### 机制（lib/duck_db.ml，无格式变更）

- 连续（全量）snapshot 写在目录帧后预留 slack
  稀疏洞：目录长度的四分之一、上限 64KiB，
  目录 <8KiB 不预留（小库全量重建便宜、文件
  保持紧凑）。帧偏移本就全由目录给出，旧
  reader 读带 slack 文件不变；洞由 seek 跳过、
  不占物理块。
- preserving 复用界由「新目录不长于旧目录」
  改为「新目录帧末端不超过首个复用帧（段/
  索引）偏移」：增长可吃 slack，也可吃目录
  后的死帧头空间；越界仍整轮回退全量，回退
  写重新预留 slack。dead 字节回收阈、损坏帧
  校验失败分类/措辞、临时文件丢弃、原文件
  与 journal 不动、原子性（临时文件+fsync+
  rename），全同 phase136/137。sqlite 路径
  逐字不变。未用 slack 计入 preserving 轮
  dead 读数（既有公式）。

### 读数（合成 fixture）

- append 100 行压实：reused_tables=3、reused
  3,784,433B、rebuilt 587,731B、dead
  241,572B，big 保持懒；连续三轮 append 与
  物化后 append 均 3 表复用；新建表后 4 表
  复用。
- 一次 append 20000 行（目录增长远超 slack
  27,240B）：诚实回退全量 reused=0、数据
  完整；回退后新建表一轮 4 表复用（slack
  已重预留）。tiny 库（目录 128B）文件
  1,376B、无 slack。

### 诚实界

- slack 耗尽或 dead 字节先撞回收阈（>1MiB
  且 >复用/4）仍整轮全量；slack 使 snapshot
  逻辑长度多至多 64KiB（稀疏）。复用字节仍
  读/校验/写临时文件，物理写放大未消
  （copy_file_range/reflink 或格式级段共享
  仍是后续子步）。未在 bear 真实图验证；
  真实 opencode.db 未碰，只合成数据；不
  声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase138 20/20 ok（目录增长
  复用 + big 保持懒、三轮增长、物化复用、
  新建表、超 slack 回退与重预留、段损坏
  失败原文件/journal 不动且不记 stats、
  tiny 无 slack）。修前同 fixture 13/20
  （见复现）。
- phase19–137 基线 3257 逐个亲跑全过
  （phase77 18/18，无偶发）；加 phase138
  共 3277 ok/0 fail。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时
  目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增量
  压实第三子步（目录变长部分复用），无格式
  变化。候选尾巴余：增量压实后续子步（物理
  写放大消除）。

## 第一百三十九阶段（2026-12-25，增量压实第四子步：copy_file_range 内核拷贝消除物理写放大）

选题理由：phase136–138 后候选尾巴只余物理写放大
消除。切法评估：整文件 FICLONE 在本机
overlay/tmpfs 上一律 EPERM、克隆分支不可测，不
落地不可测分支；逐帧 copy_file_range 帧偏移未
对齐、实测走通用拷贝（物理写不减）；整段
[0, snapshot_len) copy_file_range 偏移对齐，本机
overlay（底层 btrfs）实测共享 extent（64MiB 拷贝
write_bytes 增量 245,760B，未对齐尾部循环补齐），
且无 reflink 的文件系统上仍是内核拷贝、失败回
退旧帧拷贝，故选整段内核拷贝。格式级段共享
（双目录槽/DUCKDB8）一阶段安全闭合风险过高，
不做。本阶段无格式变更（DUCKDB7），只合成
数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 同 phase138 形（big 8000 行居首、mid
1000、small 10、plain 2000，snapshot
4,135,673B）。冷重开只改 small 一行压实：修前
reused_tables=3、reused 3,979,066B、rebuilt
179,000B，但 /proc/self/io write_bytes 增量
4,169,728B——复用字节全量物理重写；二次压实、
物化后、目录变长三轮增量 4,190,208 /
4,239,360 / 4,263,936B 同病。新测试修前首版
18/22，四处红全是物理写增量，正确性不变量
（懒加载、基 inode 不变、数据完整、journal 尾
截断、损坏帧失败原文件/journal 不动、全量
回退）全绿。

### 机制（lib/duck_db.ml + lib/duck_stubs.c，无格式变更）

- preserving 布局先把基文件整段 [0, snapshot_len)
  以 copy_file_range 内核拷贝进临时文件（新 C
  stub，短拷贝循环、单次上限 256MiB）：复用帧
  本就保旧偏移，拷贝后已在位；随后只从用户态
  写 magic/header、目录与变更帧（append 区），
  reflink 文件系统上覆盖走 CoW、基 inode 不动。
  journal 尾不在拷贝范围内，不带入新文件；写
  毕截断至 snapshot_end 再 fsync+rename，原子性
  不变。
- 复用帧仍逐帧读回校验 lane64（新 verify_frame_at
  只验不物化 payload，校验/分类/措辞同
  phase136），损坏帧仍在 rename 前失败、临时
  文件丢弃、原文件与 journal 不动。内核拷贝
  任一失败/停滞（不支持、跨设备、非 Linux）：
  截断临时文件回退 phase136 逐帧校验拷贝，
  语义不变。stats 新增 cs_kernel_copied_bytes
  （复用字节中经内核拷贝携带的份额，全有或
  回退/全量时为 0）。sqlite 路径逐字不变。

### 读数（合成 fixture）

- 小改压实：kernel_copied=3,979,066B（=reused），
  物理写增量 188,416B（≈rebuilt 179,000B），
  修前 4,169,728B，降约 22 倍；二次/物化/
  目录变长三轮增量 204,800 / 204,800 /
  483,328B，kernel_copied 均等于 reused。
- 长 journal 尾（600 次 save，文件 5,359,673B）
  压实后 4,156,040B，尾不带入、数据完整、
  journal 清零；基 inode 硬链字节压实前后
  逐字不变。

### 诚实界

- 校验仍须读全部复用字节（页缓存），省的是
  物理写与用户态写拷贝，不是读。无 reflink
  的文件系统（ext4 等）上内核拷贝仍物理写
  整段，且含 dead 字节（帧拷贝时是稀疏洞）；
  有 reflink 时 dead 帧 extent 共享进新文件、
  物理空间待下次全量重建才回收——两种情形
  都由 dead 字节回收阈（>1MiB 且 >复用/4 回
  退全量）界定。物理写增量读数依赖文件系统
  reflink 支持，测试只断言 kernel_copied 份额、
  增量打印留证，不断言增量数值。格式级段共享
  未做。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称 lion
  合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase139 23/23 ok（小改/二次/
  物化/目录变长四轮 kernel_copied=reused、big
  保持懒、基 inode 不变、数据/lookup 完整、长
  journal 尾不带入、段损坏失败原文件/journal
  不动且不记 stats、全量回退与 tiny
  kernel_copied=0）。修前首版同 fixture 18/22
  （见复现）。
- phase19–138 基线 3277 逐个亲跑全过（phase77
  计时偶发 17/18 一次，单独复跑 18/18、全量
  序列内 18/18）；加 phase139 共 3300 ok/0
  fail。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite，第十九
  阶段清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统上
  的回退分支（本机内核拷贝成功，帧拷贝回退
  即 phase136 路径）；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增量
  压实第四子步（物理写放大消除，reflink 文件
  系统上），无格式变化。候选尾巴余：格式级
  段共享（双目录槽，DUCKDB8 级变更）与合并
  门槛项。

## 第一百四十阶段（2026-12-25，增量压实第五子步：校验读消除）

选题理由：phase139 后候选尾巴余格式级段共享
（DUCKDB8 级变更，一阶段安全闭合风险高）与
合并门槛项（真实 opencode.db 本机为空壳不可
做、FTS 真实语料无真实语料、断电耐久不可真
断电、全量 runtest 9 个上游测试文件归 main
不在 duck-db 修），均不可一阶段闭合；增量
压实内尚有 phase139 明示的诚实界「校验仍读
全部复用字节」——长驻进程每轮压实都把未触
大表整段读回校验，与 phase136–139 省下的
物化/重编码/物理写同量级，是边际最高可安
全闭合的一件。本阶段无格式变更（DUCKDB7），
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 同 phase138/139 形（big 8000 行居首、
mid 1000、small 10、plain 2000，big/mid/small
带 id 索引，snapshot 4,135,673B）。同进程建
库保存后只改 small 一行压实：修前
reused_tables=3、reused 3,979,066B，但
/proc/self/io rchar 增量 8,223,854B（内核拷
贝计入约 snapshot 长 + 校验读回全部复用字
节）；append 后、物化后、目录变长、冷载第
二轮四轮增量 8,246,252 / 8,272,700 /
8,114,642 / 8,246,256B 同病。新测试首版
15/20，五处红全是校验读增量，正确性不变
量（冷载首轮校验、损坏帧失败原文件/journal
不动、mtime 恢复的损坏仍失败、chmod 回退
校验成功、数据完整）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- db 值新增 verified_base 指纹（inode、尺寸、
  mtime、ctime）：本 db 值亲手写出 snapshot
  （全量帧新建、复用帧校验过、或指纹下携带）
  后记录；自身 journal append 只在 snapshot
  之后延长文件（撕裂尾截断亦在 base_len 之
  后），append 成功后刷新指纹而非作废。记录
  前先读一字节 settle relatime 的 atime/ctime
  更新，免得下个读者把指纹作废；且只记录与
  base_ino/base_len 相符的文件，窗口内被外
  来 rename 换掉的文件不借 stat。记录失败
  记 None，校验照旧。
- 冷载不记录指纹（懒帧从未校验）：冷载首轮
  压实逐帧校验同 phase136/137，成功后才记
  录。preserving 压实仅当基文件与指纹逐项
  相符（尺寸须恰为 base_len，撕裂尾/外来
  append 即作废）且内核拷贝成功时，跳过复
  用帧的校验读（帧已在位）；任一不符回退逐
  帧校验，损坏帧分类/措辞、临时文件丢弃、
  原文件与 journal 不动、原子性（临时文件
  +fsync+rename）全同 phase136。原地改写移
  mtime，utimes 恢复 mtime 移 ctime，两形
  均回退校验并失败（测试亲核）。帧拷贝回
  退路径需要字节本身，仍校验。stats 新增
  cs_verify_skipped_bytes（复用字节中跳过校
  验读的份额，全有或 0）。sqlite 路径逐字
  不变。

### 读数（合成 fixture）

- 同进程小改压实：verify_skipped=3,979,066B
  （=reused=kernel_copied），rchar 增量
  4,244,786B（内核拷贝计入 + 目录读），修
  前 8,223,854B；append 后/物化后/目录变
  长/冷载第二轮增量 4,267,186 / 4,293,633
  / 4,322,105 / 4,267,191B，verify_skipped
  均等于 reused。冷载首轮 verify_skipped=0、
  增量 8,243,950B（全校验）；chmod 后
  verify_skipped=0、校验通过；损坏与
  mtime 恢复损坏两形均校验失败、文件与
  journal 不动。

### 诚实界

- 指纹是 stat 级证据不是密码学完整性：同
  尺寸原地改写若同时把 mtime/ctime 都恢复
  到记录值（需特权或文件系统级操作，普通
  utimes 做不到，ctime 不可设定）可绕过跳
  过检查；能写文件者本就能重算 lane64 校
  验和，校验防的是位腐/撕裂/误写，不是蓄
  意篡改。mtime/ctime 经 OCaml float 表示，
  约 0.24µs 分辨率内同桶的改写不可分辨；
  粗粒度时间戳文件系统（秒级）上记录后同
  秒内的同尺寸改写同理。strictatime 挂载
  上读者移动 ctime，指纹常不命中、回退校
  验（正确性不变，只是无收益）；relatime
  靠记录前读一字节 settle。指纹核查与内核
  拷贝之间外来改写的窗口与既有校验-rename
  窗口同级，支持的多进程路径由
  Duck_backend 锁串行。每次 append 多一次
  open+读一字节+stat（相对 fsync 可忽略）。
  未在 bear 真实图验证；真实 opencode.db
  未碰，只合成数据；不声称 lion 合并门槛
  满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase140 20/20 ok（同进程/
  append 后/物化/目录变长/冷载第二轮跳过
  校验读 + verify_skipped=reused、冷载首轮
  全校验、损坏与 mtime 恢复损坏失败原文件
  /journal 不动、chmod 回退校验成功、数据
  /lookup 完整、tiny verify_skipped=0）。修
  前首版同 fixture 15/20（见复现）。
- phase19–139 基线 3300 逐个亲跑全过
  （phase77 计时偶发
  序列内 17/18，单独复跑 18/18）；加 phase140 共 3320
  ok/0 fail。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系
  统上的帧拷贝回退分支（本机内核拷贝成
  功，该分支仍校验）；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第五子步（校验读消除，指纹命中且
  内核拷贝成功时），无格式变化。候选尾巴
  余：格式级段共享（双目录槽，DUCKDB8 级
  变更）、dead 字节 hole punching 与合并门
  槛项。

## 第一百四十一阶段（2026-12-25，增量压实第六子步：dead 字节 hole punching）

选题理由：phase140 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、dead 字节 hole punching 与合并门槛
项（真实 opencode.db 本机为空壳不可做、FTS
无真实语料、断电不可真断、全量 runtest 9 个
上游错误归 main）。hole punching 是 phase139
明示的诚实界：内核拷贝把 dead 帧一并带入
临时文件，reflink 文件系统上 dead extent 共享
进新文件、物理空间待下次全量重建才回收，无
reflink 时 dead 字节被物理写一遍（帧拷贝时
是稀疏洞）。本阶段无格式变更（DUCKDB7），
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 同 phase138–140 形（big 8000 行居首、
mid 1000、small 10、plain 2000，snapshot
4,135,673B）。改 plain 一行压实：修前
reused_tables=3、reused 3,587,527B、dead
439,146B，dead plain 段字节原样留在新文件
（旧行 marker 在文件中共 2 份：dead 段 + 新
段）；第二轮 dead 累计 851,258B 同病，冷载
与目录变长两轮 dead 439,146 / 653,478B 亦然。
两轮后文件逻辑 4,960,103B、物理块
4,935,680B（st_blocks×512），dead 空间一
字节未回收。新测试修前首版 15/20（其中
一处红是测试自身基线取法问题，见下），四处
红全是 dead 字节未清零，正确性不变量（复用、
数据/lookup 完整、损坏帧失败原文件/journal
不动、全量回退、tiny）全绿。

### 机制（lib/duck_db.ml + lib/duck_stubs.c，无格式变更）

- 内核拷贝成功的 preserving 压实，在全部帧
  写毕、校验毕、截断至 snapshot_end 后、
  fsync 前，对临时文件的 dead 区间打洞
  （新 C stub，fallocate FALLOC_FL_PUNCH_HOLE
  |KEEP_SIZE）：dead 区间 = 新目录末端至旧
  snapshot 末端之间、无复用帧（段/索引）覆盖
  的间隙，≥4KiB 才打（更小的间隙打洞只会
  CoW 共享边块、回收为零）。目录从不指向
  dead 区间；共享 extent 是 CoW，打洞只动
  临时文件、基 inode 不动（硬链亲核：snapshot
  前缀逐字不变、dead marker 仍在基文件）。
- 任一打洞失败（文件系统不支持、非 Linux）：
  best-effort 保留 dead 字节，语义同 phase139，
  压实照常成功。帧拷贝回退与全量重写本就留
  稀疏洞，不打洞。损坏帧校验在打洞之前失败，
  分类/措辞、临时文件丢弃、原文件与 journal
  不动、原子性（临时文件+fsync+rename）全同
  phase136。stats 新增 cs_hole_punched_bytes
  （本轮成功打洞的 dead 区间字节，含本已是
  洞的区间；回退/全量/不支持时为 0）。sqlite
  路径逐字不变。

### 读数（合成 fixture）

- 改 plain 压实：hole_punched=439,146B
  （=dead），旧行 marker 只剩 1 份（新段）；
  第二轮 hole_punched=851,258B（=dead）、
  冷载轮 439,146B、目录变长轮 653,478B，
  均等于 dead。两轮后文件逻辑 4,960,103B、
  物理块 4,120,576B（st_blocks×512），修前
  同形 4,935,680B，回收约 815KB（≈两轮
  dead 851,258B 减边块粒度损耗）。
- 基 inode 硬链 snapshot 前缀压实前后逐字
  不变（compact 先 append journal 帧至基
  inode 是 phase136 既有行为，前缀不变）；
  数据/lookup 完整，big 冷载保持懒；段损坏
  失败原文件/journal 不动且不记 stats；
  超 slack 全量回退与 tiny hole_punched=0。

### 诚实界

- 打洞回收以块为粒度：区间边部的部分块只
  清零不释放，<4KiB 间隙不打；cs_hole_
  punched_bytes 计的是成功打洞的区间字节
  （含本已是洞者，如上轮打过的区间与未用
  slack），不是实测释放的物理字节。dead
  回收阈（>1MiB 且 >复用/4 回退全量）不变：
  打洞后逻辑 dead 仍占 snapshot 长度、后续
  内核拷贝仍遍历该区间（洞的拷贝便宜但非
  零），阈值仍界定逻辑膨胀。不支持打洞的
  文件系统上行为同 phase139。未在 bear 真实
  图验证；真实 opencode.db 未碰，只合成
  数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase141 20/20 ok（改 plain/
  第二轮/冷载/目录变长四轮 hole_punched=dead
  且 dead 字节清零、基 inode 前缀不变、数据
  /lookup 完整、big 保持懒、段损坏失败原文件
  /journal 不动、全量回退与 tiny
  hole_punched=0）。修前首版同 fixture 15/20
  （见复现；一处红为测试基线取法、已修正
  断言为前缀不变）。
- phase19–140 基线 3320 逐个亲跑全过
  （phase77 计时偶发序列内 17/18，单独复跑
  18/18）；加 phase141 共 3340 ok/0 fail。
  显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、不支持打洞文件系统
  上的 best-effort 分支（本机 btrfs 打洞
  成功，该分支即 phase139 行为）；不声称
  lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第六子步（dead 字节 hole punching），
  无格式变化。候选尾巴余：格式级段共享
  （双目录槽，DUCKDB8 级变更）与合并门槛项。

## 第一百四十二阶段（2026-12-25，增量压实第七子步：append-only 变更表前缀段复用）

选题理由：phase141 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）与合并门槛项（真实 opencode.db 本机
为空壳不可做、FTS 无真实语料、断电不可真断、
全量 runtest 9 个上游错误归 main）。增量压实
内尚有一件边际更高且可安全闭合：phase136–141
只复用未触表，而 OCOC 正常形态是新消息 append
进最大的表——该表基段是新表逐字前缀，却每轮
压实全段重编码重写。本阶段无格式变更
（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture 四表（big 8000 行、mid 3000、small 10、
plain 2000，big/mid/small 带 id 索引，snapshot
4,581,968B）。往 mid append 10 行压实：修前
reused_tables=3、reused 3,784,436B、rebuilt
1,444,816B、dead 675,540B——mid 三段约 618KB
原样重写、旧段转 dead；第二轮 append 甚至撞
dead 回收阈整轮全量回退（reused=0、rebuilt
4,586,430B）。冷载/replay append、无索引表
append 同病；wide 表（1500 行×2000B、带索引）
append 修前整轮全量（reused=0）。append 后
盘上 mid 段改坏一字节，修前凭内存行静默重写
成功、损坏被掩盖。新测试修前 11/22，红处全
是前缀未复用与损坏掩盖，正确性不变量全绿。

### 机制（lib/duck_db.ml，无格式变更）

- base_layout 不再被纯 insert 清除：live insert、
  journal 重放 I、物化 insert-only overlay 三处
  保留布局（snapshot 行仍是逐字前缀）；delete/
  replace/keyed/raw_map/FK cascade/reconcile 等
  其余变异点照旧清除。复用决策三态：整表复用
  （phase136 口径逐字不变）、前缀复用、整表
  重建。前缀资格：insert-only 懒 overlay，或
  物化表布局在且行数多于 snapshot、待 journal
  对该表只有 insert、段帧在 snapshot 内、chunk
  表一致。
- 计划期再核：packed/unpacked 决策须与基段一致
  （chunk 表随目录携带）、每基段 payload 长须
  与前缀行尺寸逐段合账、段数不得超 canonical
  分组 +8（逐行 append 轮次到界整表 regroup，
  界定碎片化）；任一存疑回 canonical 整表计划。
  前缀段保旧偏移（内核拷贝/指纹跳校验/打洞
  全同 phase139–141），append 行按原段上限新
  分段追加到旧 snapshot 末端之后，索引整表
  重建（条目含新行）；前缀行 span 偏移由行
  尺寸定死，索引需逐行 checksum 时（unpacked
  或 packed 不保证）读回校验过的前缀段字节
  填充，该读量从 verify_skipped 份额扣除。
- 小目录大 unpacked 段（无 chunk 表撑目录）
  的连续写补预留一页目录 slack：append 轮次
  目录长一个段条目，无 slack 时仅此增长就挡
  住前缀复用逼全量；真 tiny 库仍无 slack。
  stats 新增 cs_partial_reused_bytes（复用字节
  中的前缀段份额；cs_reused_tables 仍只计整表
  复用，cs_reused_bytes 含前缀段）。sqlite 路径
  逐字不变。旧期望随语义更新、计数不变：
  phase137 plain insert 改前缀复用断言，phase140
  verify_skipped 改「kernel 减 partial 至 kernel」
  区间，phase141 的 plain 变异改删行（append
  自本阶段起前缀复用、不再产生 dead 段）。

### 读数（合成 fixture）

- mid append 10 行压实（insert 尚在待 journal）：
  partial 617,923B、reused 4,402,359B、rebuilt
  208,988B、dead 57,589B（旧 mid 索引+未用
  slack），文件增长 29,379B（修前约 769KB）；
  第二轮 partial 620,000B、rebuilt 236,381B
  不再全量回退。冷载与 replay append 同
  partial、big 保持懒；plain append partial
  411,906B、rebuilt 152,623B。
- append 后 update 既有行：partial=0、rebuilt
  1,444,816B 整表重建，数据完整。逐行 append
  16 轮 partial 序列 617,923…619,707、0（第
  10 轮 regroup）、619,983…621,098，碎片有界
  且 regroup 后恢复。wide append partial
  3,011,906B、reused_tables=1、rebuilt
  74,827B、verify_skipped 2,237B（仅 small；
  wide 前缀段为填逐行 checksum 读回），重载
  lookup 旧/新行全对。append 后段损坏：指纹
  不符回退校验并失败，文件与 journal 不动。

### 诚实界

- 变更表仍物化、索引仍整表重建（排序/编码）、
  目录 chunk 表仍整帧重写：省的是段编码、段
  物理写与 chunk 表重算，不是索引与 RSS；索引
  增量合并未做。packed 决策翻转、段数超
  canonical+8、非 append 变异、待 journal 含
  非 insert op 时整表重建。逐行 append 每轮多
  一段、目录多一条目，靠 regroup 界定。需逐
  行 checksum 的前缀段每轮读回（页缓存），
  verify_skipped 已如实扣除。未在 bear 真实图
  验证；真实 opencode.db 未碰，只合成数据；
  不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase142 22/22 ok（同进程/
  二轮/冷载/replay append 前缀复用、append+
  update 整表重建、无索引 append、段损坏失败
  文件不动、16 轮碎片 regroup 与恢复、wide
  checksum 填充 lookup）。修前同 fixture
  11/22（见复现）。
- phase19–141 基线 3340 逐个亲跑全过（首轮
  序列 phase77 计时偶发一处红，单独复跑
  18/18，次轮全序列 3362 ok/0 fail 含
  phase142）。显式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第七子步（append-only 变更表前缀段
  复用），无格式变化。候选尾巴余：格式级
  段共享（双目录槽，DUCKDB8 级变更）、变更
  表索引增量合并与合并门槛项。

## 第一百四十三阶段（2026-12-25，增量压实第八子步：变更表索引增量合并）

选题理由：phase142 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、目录 chunk 表整帧重写（目录本身小、
边际低）与合并门槛项（真实 opencode.db 本机
为空壳不可做、FTS 无真实语料、断电不可真断、
全量 runtest 9 个上游错误归 main）。phase142
诚实界点名的索引增量合并边际最高且可无格式
变更闭合：append-only 表的索引仍整表重排序
重编码，而新键够不到的旧索引块与 canonical
重建的对应块逐字相同（前缀行偏移不动、块
编码只依赖块内条目）。本阶段无格式变更
（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture 三表（big 4000 行、mid 3000、small 10，
均带 id 索引，mid 索引五满块 512 条+440 条
尾块）。往 mid append 10 行压实：修前 partial
617,923B、rebuilt 144,775B、dead 44,678B，
mid 索引 3010 条全量重排序重编码，index_merged
无此口径（恒 0 桩）。append 后把盘上 mid 索引
帧改坏一字节，修前凭内存行静默重写成功、损坏
被掩盖。新测试修前 14/23，红处全是合并未发生
与损坏掩盖，正确性不变量全绿。

### 机制（lib/duck_db.ml，无格式变更）

- 前缀复用表的索引改走增量合并：旧索引帧由
  基础目录条目定位（live insert 已清 ki_snap，
  其「描述当前表」语义不动），先整帧校验——
  损坏即压实失败、文件与 journal 不动，同
  phase142 前缀段口径。目录解析失败只失去
  合并机会，复用判定不变。
- 拼接：末键 ≤ 首个 appended 键的整旧块逐字
  拷入新 payload（等键旧条目序在 appended
  之前，与 canonical (key, seq) 序一致）；其余
  旧条目解码（covering metadata 带原始编码
  字节、'U' 带逐行 checksum）与 appended 条目
  稳定归并后同形（'P'/'U'）重编码。产物与
  canonical 整表重建逐字相同：同 fixture 修后
  rebuilt/dead 与修前逐字同数（144,775/
  44,678B），文件形状、消息、sqlite 路径不变。
- 任一存疑回 canonical 整表重建：旧索引非
  'P'/'U'、模式与 canonical 决策不一致
  （packed 表 'U' 索引可能已能进 'P'、unpacked
  表 'P' 索引）、条目数/块形非 canonical 分组、
  插入点前无整块、尾条目超 packed u8 界、尾
  'U' 块超 u16 偏移界。stats 新增
  cs_index_merged_bytes（拼入的旧块字节；索引
  帧仍整帧重写，该字节仍计 rebuilt、不计
  reused；旧帧校验读不扣 verify_skipped，
  它不是 reused 字节）。

### 读数（合成 fixture）

- mid tail append 10 行：index_merged 22,945B
  （五满块拼接，只解码归并 440 条尾块+10 条
  新条目），rebuilt 144,775B、dead 44,678B 与
  修前逐字同；二轮 append、冷载 append 同
  22,945B，big 保持懒。append 2000 行跨多新块
  同 22,945B。
- 交错 append（重复键 2000–2004 落索引中段）：
  index_merged 13,740B（三块拼接），等键保持
  插入序。prepend append（键全在最前）与
  append+update：index_merged=0，canonical
  重建、数据完整。
- wide 表（'U' 索引带逐行 checksum）append：
  index_merged 20,423B（两满块），旧 checksum
  随解码尾条目携带、新行 checksum 取新段，
  verify_skipped 2,237B（仅 small，同
  phase142）。text 键单调 append index_merged
  24,684B（三块）；appended 键长 300B 超 packed
  条目界：index_merged=0 回 canonical 'U'，
  数据完整。
- append 后旧索引帧损坏：校验失败、压实报错
  frame checksum mismatch，文件逐字不动。

### 诚实界

- 省的是索引排序与拼接块的条目重编码，不是
  物理写：索引帧仍整帧重写、rebuilt/dead/文件
  增长不变，变更表仍物化、目录 chunk 表仍整
  帧重写。旧索引帧每轮多一次整帧读+校验
  （页缓存）；插入点越靠前拼接越少、无整块
  在插入点前则全量 canonical。'V'/'W' 等旧
  模式不合并。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称 lion
  合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase143 23/23 ok（tail/二轮/
  冷载/大 append 拼接、交错 append 少拼接与
  等键序、prepend 与 append+update 回退、wide
  'U' 合并、text 键合并与 packed 界溢出回退、
  旧索引损坏失败文件不动）。修前同 fixture
  14/23（见复现）。
- phase19–142 基线 3362 逐个亲跑全过，含
  phase143 合计 3385 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第八子步（变更表索引增量合并），无
  格式变化。候选尾巴余：格式级段共享（双目
  录槽，DUCKDB8 级变更）、目录 chunk 表整帧
  重写与合并门槛项。

## 第一百四十四阶段（2026-12-25，增量压实第九子步：append-only 懒表压实不物化）

选题理由：phase143 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、目录 chunk 表整帧重写（目录本身
随 chunk 表增长、边际次之）、变更表物化与合
并门槛项（真实 opencode.db 本机为空壳不可做、
FTS 无真实语料、断电不可真断、全量 runtest
9 个上游错误归 main）。变更表物化边际最高：
phase142/143 已复用前缀段、合并索引，但计划
仍先把 append-only 表整表物化，冷进程往最大
的表 append 新消息后每轮 journal 压实都付整
表行 heap，正是懒加载要省的 RSS（本项目内存
优先）。本阶段无格式变更（DUCKDB7），只合
成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 四表（big 8000 行、mid 3000、plain
2000 无索引、small 10，big/mid/small 带 id
索引）。冷重开往 big append 10 行压实：修前
partial 3,264,008B、index_merged 84,242B 均
已生效，但 big 被整表物化，heap 61,440 →
2,168,320 words（约 16.8MB 增长）；replay
append、plain append、wide append、双索引、
text 键 append 同病，逐行 append 每轮物化。
新测试修前 18/30，红处全是物化/heap/lazy
计数，正确性不变量（数据/lookup 完整、损坏
段与损坏索引失败文件不动、prepend 与 packed
界溢出回退）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- 仍懒加载的 insert-only overlay 表（冷载
  append 与 journal replay append 两形）可只
  用 overlay 行建计划：前缀段帧携带、appended
  行按 phase142 同上限分组、索引按 phase143
  合并，表压实后仍懒加载于新 snapshot（前缀
  段旧偏移、appended 段新偏移、overlay 折入、
  前缀段解析缓存携带）。计划的行数组只含
  appended 行（tp_base_rows 记前缀行数），段
  形状、目录长、分配偏移与物化计划逐字相同，
  文件形状、消息、sqlite 路径不变。
- 资格两道：packed 决策须能不用前缀行尺寸
  钉死——前缀段 payload 是 5B 头加每行 1–5B
  长度 varint 与行体，前缀总长落在窄区间内，
  区间整体落在 packed 阈值一侧且与基段 chunk
  表一致才合格；段数须在碎片界内（canonical
  段数的行上限下界 +8）。任一存疑照旧先物化。
- 索引合并失败（prepend 无整块可拼、appended
  键超 packed 界、新声明索引无旧帧等）在写时
  才物化：overlay 与基文件尚完整、appended 段
  已按计划落盘，以同一段布局建 canonical 全
  量计划重建索引（前缀 span 由物化行尺寸定、
  appended span/checksum 写时已记、前缀
  checksum 从校验过的帧读回），结果即
  phase142/143 压实，只是物化时机后移。stats
  新增 cs_lazy_append_tables（未物化完成压实
  的 append-only 表数；回退物化者不计）。

### 读数（合成 fixture）

- 冷 append big 10 行压实：lazy_append=1，
  heap 61,440 → 61,440 words 零增长；reused
  4,341,413B、rebuilt 332,919B、dead
  118,479B、partial 3,264,008B、index_merged
  84,242B 与修前逐字同数。第二轮 append、
  replay append、plain 无索引 append
  （partial 411,906B）、wide 'U' append
  （partial 3,011,906B、index_merged
  20,423B）、双索引 append、text 键 append、
  交错 append、大 append 2000 行均 lazy 完成，
  lookup/重载数据完整。
- prepend append 与 packed 界溢出 append：
  lazy_append=0、表物化、canonical 重建，数
  据完整。同进程已物化 append 不变
  （lazy_append=0、partial/index_merged 同
  phase143）。逐行 append 12 轮：11 轮 lazy、
  段数越碎片界一轮物化 regroup 后恢复 lazy。
- append 后前缀段损坏与旧索引损坏：校验失
  败、压实报错 frame checksum mismatch、文
  件逐字不动、表仍懒加载带 overlay。

### 诚实界

- 只省冷载/replay 形态的物化 RSS 与计划期全
  表扫描；已物化表压实不变，索引帧仍整帧重
  写、目录 chunk 表仍整帧重写。packed 决策区
  间跨阈值（平均行长贴近 1024B）时回退物化；
  碎片界用行上限下界，canonical 分组由字节
  上限主导的宽行表段数可能超界而回退物化
  （正确性不变，只是无收益）。索引合并资格
  不变：插入点靠前、模式翻转等仍整表重建索
  引并连带物化。appended 行 checksum 在带索
  引时恒记录（packed 保证扫描需要前缀行）。
  未在 bear 真实图验证；真实 opencode.db 未
  碰，只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase144 30/30 ok（冷 append
  不物化 + heap 零增长 + stats 与修前同数、二
  轮/replay/无索引/wide/双索引/text 键/交错/
  大 append lazy、prepend 与 packed 界溢出回
  退物化、已物化 append 不变、12 轮碎片
  regroup 与恢复、损坏段/索引失败文件不动）。
  修前同 fixture 18/30（见复现）。
- phase19–143 基线 3385 逐个亲跑全过，含
  phase144 合计 3415 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第九子步（append-only 懒表压实不物
  化），无格式变化。候选尾巴余：格式级段共
  享（双目录槽，DUCKDB8 级变更）、目录
  chunk 表整帧重写与合并门槛项。

## 第一百四十五阶段（2026-12-25，增量压实第十子步：目录帧差分 patch）

选题理由：phase144 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、目录 chunk 表整帧重写与合并门槛项
（真实 opencode.db 本机为空壳不可做、FTS 无
真实语料、断电不可真断、全量 runtest 9 个
上游错误归 main）。目录整帧重写边际最高且可
无格式变更闭合：目录由 packed chunk 表主导
（8B/256B payload），phase139 内核拷贝刚把
旧目录 extent 共享进临时文件，整帧用户态
重写随即把每个目录 extent 全部 CoW 脏掉，
而小变更下新旧目录绝大部分逐字相同。本阶段
无格式变更（DUCKDB7），只合成数据，未碰
真实 opencode.db。

### 复现（修前，合成数据）

fixture 四表（big 8000 行、mid 3000、plain
2000 无索引、small 10，big/mid/small 带 id
索引，snapshot 4,581,968B、目录帧
121,903B）。冷载只往 small append 1 行压实：
reused 4,429,288B、kernel_copied 同数，但
121,903B 目录帧整帧重写，其中 big/mid chunk
表与旧目录逐字相同；no-op 压实、mid append、
mid 大 append 目录增长同病。stats 无目录
跳过口径（恒 0 桩）。新测试修前 5/10，红处
全是目录未 patch，正确性不变量（数据/lookup
完整、损坏目录回退全量）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- reuse 检查本就整帧读回并校验旧目录，现保留
  其原始帧字节（verify_frame_at，与 read_frame_at
  同检查同消息）。内核拷贝成功的 preserving
  压实写目录时，新帧（长度前缀+payload+trailer）
  与旧帧逐字节差分，只写差异 run：相同间隙
  ≤64B 并入 run、目录增长的尾部整段写、差异
  超半帧则整帧写（与修前同）。最终文件与整帧
  写逐字相同，形状/消息/sqlite 路径不变。
- 帧拷贝回退（临时文件里没有旧目录）与全量
  重写照旧整帧写；损坏目录仍在 reuse 检查处
  被拒、回退全量，语义不变。stats 新增
  cs_directory_skipped_bytes（新目录帧中内核
  拷贝已逐字就位、未重写的字节，含前缀与
  trailer；仍计 rebuilt、不计 reused）。

### 读数（合成 fixture）

- small append 1 行压实：directory_skipped
  121,779B，目录帧只写约 144B 差异 run；
  reused/rebuilt/dead 与修前逐字同数
  （4,429,288/155,004/30,732B）。
- no-op 压实：directory_skipped 等于整帧长，
  目录帧字节在文件中不变。mid append 10 行：
  skipped 121,675B，partial 617,923B、
  index_merged 23,060B 同 phase142/143。
- mid 大 append 2000 行：目录帧 122,015 →
  134,943B（新段 chunk 表进 slack），skipped
  121,764B，只写增长尾与差异 run。small 删+
  插非 append 变更仍 skipped >100,000B。
- 目录 chunk 表区改坏一字节：reuse 检查拒绝
  preserving、回退全量重写，skipped=0，数据
  完整。重载后四表行数与 lookup 全对。

### 诚实界

- 省的是目录物理写与未变 extent 的 CoW 脏化，
  不是内存：新目录 payload 仍整串构建并算
  trailer 校验，旧目录帧在压实期间多保留一份
  （与新 payload 同量级）。帧拷贝回退与全量
  重写不 patch；目录差异超半帧（如多表同时
  大改）整帧写、skipped=0。索引帧仍整帧重写。
  未在 bear 真实图验证；真实 opencode.db 未
  碰，只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase145 10/10 ok（全量重写
  skipped=0、small 触碰 patch、no-op 整帧
  跳过且字节不变、mid append patch、目录增长
  写尾、重载完整、small 非 append 变更仍
  patch、损坏目录回退 skipped=0 与重载）。
  修前同 fixture 5/10（见复现）。
- phase19–144 基线 3415 逐个亲跑全过，含
  phase145 合计 3425 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十子步（目录帧差分 patch），无格式
  变化。候选尾巴余：格式级段共享（双目录槽，
  DUCKDB8 级变更）与合并门槛项。

## 第一百四十六阶段（2026-12-25，增量压实第十一子步：目录 payload 流式发射）

选题理由：phase145 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、合并门槛项（真实 opencode.db 本机为
空壳不可做、FTS 无真实语料、断电不可真断、
全量 runtest 9 个上游错误归 main）与两处整帧
重写。索引帧整帧重写改放置（写回旧索引槽做
差分 patch）会动 dead/rebuilt 账目与快照布局，
一阶段风险高；phase145 诚实界点名的目录
payload 整串构建边际最高且可无格式变更闭合：
目录由 packed chunk 表主导（8B/256B payload），
每轮 snapshot 重写（全量、回退、preserving 皆然）
都先把整个目录 payload 建成一串——满长
Buffer 加 Buffer.contents 拷贝，两份目录大小的
分配——再整串算 trailer 校验，phase145 省下
的物理写之外这份内存峰值还在（本项目内存
优先）。本阶段无格式变更（DUCKDB7），只合
成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 同 phase145 形（big 8000 行、mid 3000、
plain 2000 无索引、small 10，big/mid/small 带
id 索引，snapshot 4,581,968B、目录 payload
121,891B）。冷载只往 small append 1 行压实：
directory_skipped 121,779B 已生效（phase145），
但新目录 payload 仍整串构建；no-op 压实全程
分配 509,672B，其中目录 Buffer 与 contents
拷贝约 243,782B（两倍 payload）。stats 无目录
流式口径（恒 0 桩）。新测试修前 3/12，红处全
是目录未流式，正确性不变量（数据/lookup 完
整、损坏目录回退全量、tiny/empty 目录重载）
全绿。

### 机制（lib/duck_db.ml，无格式变更）

- 目录 payload 改分片发射（emit_directory_
  pieces）：小头字段累积在一个小 Buffer 里
  （每张 chunk 表前与结尾 flush），chunk 表
  本体以计划已持有的字符串原样发射、零拷贝；
  分片顺序与整串构建逐字相同，总长仍是计划
  的 pl_dir_len。trailer 改增量 lane64
  （lane64_stream）：总长预知钉死 lane 分配
  （整 32B 块内按跨步位置分 lane、尾字/尾
  字节全进 lane0，与 lane64_sub 逐字同值），
  任意分片切分结果相同。
- 内核拷贝成功的 preserving 压实：第一遍分片
  与旧目录帧逐字节差分（相同间隙 ≤64B 并入
  run、增长尾整段、差异超半帧整写，与
  phase145 同口径），第二遍重新发射只写差异
  run 切片；帧拷贝回退、全量重写与差异超半
  帧：分片顺序写。最终文件与整串构建逐字相
  同，形状/消息/sqlite 路径不变。stats 新增
  cs_directory_streamed_bytes（分片发射的目录
  payload 字节，每次成功 snapshot 重写等于
  payload 全长；仍计 rebuilt、不计 reused）。
- 增量 lane64 的 feed 须把四 lane 放局部 ref、
  字步内联进循环体（镜像 lane64_sub）：逐字走
  闭包或记录字段会让每个 int64 中间值装箱，
  实测 no-op 压实分配涨到 1,003,000B、比修前
  还高；内联后 274,168B。

### 读数（合成 fixture）

- 全量重写、small 触碰、no-op、mid append、
  mid 大 append（目录 payload 122,003 →
  134,931B 增长）、small 删+插、损坏目录回退
  全量各轮 directory_streamed 均等于当轮
  payload 全长（121,891–134,931B）；
  directory_skipped 与 phase145 逐字同数
  （small 触碰 121,779B、no-op 等于整帧长且
  帧字节不变、mid append 121,675B、增长轮
  121,764B、损坏回退 0）。
- no-op 压实全程分配 509,672 → 274,168B，省
  235,504B（约两倍目录 payload 减分片小头开
  销）。tiny 目录表名长 1–40 扫 lane64 流尾
  部对齐、empty 库最短目录：save/compact/
  reload 每轮 trailer 校验全过、streamed 等于
  payload 全长。重载后四表行数与 lookup 全对。

### 诚实界

- 省的是目录 payload 物化（两份目录大小分配
  与其间拷贝），不是校验与比较：旧目录帧仍
  整帧读回、校验并在压实期间保留一份（与目
  录同量级），分片仍逐字节算 lane64、与旧帧
  逐字节差分；preserving 路径分片发射两遍
  （差分一遍、写 run 一遍，小头字段重建两
  次，chunk 表零拷贝故开销小）。索引帧仍整帧
  重写、段/index payload 仍整串构建。未在
  bear 真实图验证；真实 opencode.db 未碰，只
  合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase146 12/12 ok（全量重写
  流式、small 触碰流式+patch、no-op 流式+整
  帧跳过且字节不变、mid append 与目录增长流
  式、重载完整、small 非 append 变更流式、损
  坏目录回退流式 skipped=0 与重载、tiny 表名
  长 1–40 与 empty 目录流式校验）。修前同
  fixture 3/12（见复现）。
- phase19–145 基线 3425 逐个亲跑全过，含
  phase146 合计 3437 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十一子步（目录 payload 流式发射），
  无格式变化。候选尾巴余：格式级段共享（双
  目录槽，DUCKDB8 级变更）、索引帧整帧重写
  与合并门槛项。

## 第一百四十七阶段（2026-12-25，增量压实第十二子步：旧目录帧流式核验/解析/差分）

选题理由：phase146 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）、段/index payload 流式构建
（段须同时喂 trailer/256B chunk 表/行校验、
索引目录在块前须 seek-back 或两遍，改动面大）
与合并门槛项（真实 opencode.db 本机为空壳不
可做、FTS 无真实语料、断电不可真断、全量
runtest 9 个上游错误归 main）。phase146 诚实
界点名的旧目录帧保留边际最高且可无格式变更
闭合：reuse 检查整帧读回旧目录（121,903B）
再 String.sub 拷出 payload 解析索引条目，帧
字符串保留整个压实供 phase145 差分——no-op
压实分配 274,168B 中约 243,794B 是这两份目
录大小分配（本项目内存优先）。本阶段无格式
变更（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture 同 phase145/146 形（big 8000 行、mid
3000、plain 2000 无索引、small 10，big/mid/
small 带 id 索引，snapshot 4,581,968B、目录
payload 121,891B、目录帧 121,903B）。冷载只
往 small append 1 行压实：directory_skipped
121,779B、directory_streamed 121,911B 已生效
（phase145/146），但旧帧仍整帧物化+sub 拷贝
+保留；no-op 压实全程分配 274,168B。stats
无旧帧流式口径（恒 0 桩）。新测试修前 5/12，
红处全是旧帧未流式，正确性不变量（数据/
lookup 完整、损坏目录回退全量、首存无旧帧）
全绿。

### 机制（lib/duck_db.ml，无格式变更）

- reuse 检查改三段有界缓冲（16KiB）流式：
  stream_verify_frame 分块喂增量 lane64 校验
  旧目录帧（长度/校验检查与消息同
  verify_frame_at），只保留帧头 9B（'G'+
  snapshot end）做原有核对；
  stream_directory_index_frames 第二遍有界缓
  冲解析索引条目、seek 跳过 chunk 表（字段
  序/界/溢出检查镜像原 cursor 解析，解析不
  净仍只清 merge 条目、reuse 判定不变）。
- 内核拷贝成功的 preserving 压实写目录时，
  phase145 差分改从 base 文件有界 refill 读
  旧帧字节逐字节比较（run 合并/增长尾/差异
  超半帧整写口径不变），不再保留帧字符串；
  短读按 Corrupt "truncated" 诚实失败、临时
  文件丢弃。最终文件与整帧保留时逐字相同，
  形状/消息/sqlite 路径不变。stats 新增
  cs_directory_old_streamed_bytes（reuse 检查
  接受的旧目录帧长，含前缀与 trailer；首存/
  外来/损坏目录未接受 reuse 时 0；仍计
  rebuilt、不计 reused）。

### 读数（合成 fixture）

- small 触碰：directory_old_streamed 121,903B
  （旧帧全长），skipped 121,779B、reused/
  rebuilt/dead 与修前逐字同数（4,429,288/
  155,004/30,732B）。no-op 压实：old_streamed
  等于整帧长、整帧跳过且帧字节不变，全程分
  配 274,168 → 81,816B，省 192,352B（三处
  16KiB 缓冲约 48KiB 抵掉一部分）。
- mid append 10 行：old_streamed 121,923B，
  index_merged 23,060B、partial 617,923B 同
  phase142/143（merge 条目来自流式解析）。
  mid 大 append 2000 行目录增长：old_streamed
  122,015B、skipped 121,764B。small 删+插非
  append 变更仍 patch。重载后四表行数与
  lookup 全对。
- 目录 chunk 表区改坏一字节：流式校验拒绝
  preserving、回退全量重写，old_streamed=0、
  skipped=0，数据完整。tiny 目录表名长
  1–40 与 empty 库：save 后 compact 均
  old_streamed 等于当轮帧长、重载校验全过。

### 诚实界

- 省的是旧目录帧物化与保留（两份目录大小分
  配），代价是旧目录字节从页缓存读两至三遍
  （校验、解析、差分）而非一遍入内存；差分
  仍逐字节比较，三处各分配一份 16KiB 缓冲。
  段/index payload 仍整串构建、索引帧仍整帧
  重写。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称 lion
  合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase147 12/12 ok（首存无旧
  帧、small 触碰流式+patch、no-op 流式+整帧
  跳过且字节不变+分配有界、mid append merge
  条目流式解析、目录增长流式、重载完整、
  small 非 append 变更流式、损坏目录流式校
  验拒绝回退与重载、tiny 表名长 1–40 与
  empty 旧帧流式）。修前同 fixture 5/12（见
  复现）。
- phase19–146 基线 3437 逐个亲跑全过，含
  phase147 合计 3449 ok/0 fail（phase77 计时
  偶发 17/18，复跑全过）。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十二子步（旧目录帧流式核验/解析/
  差分），无格式变化。候选尾巴余：格式级段
  共享（双目录槽，DUCKDB8 级变更）、索引帧
  整帧重写、段/index payload 整串构建与合并
  门槛项。

## 第一百四十八阶段（2026-12-25，增量压实第十三子步：段 payload 流式发射）

选题理由：phase147 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）、index payload 整串构建（索引
目录在块前且带块校验，流式须 seek-back 或两
遍，trailer 顺序亦须重排，改动面大）与合并
门槛项（真实 opencode.db 本机为空壳不可做、
FTS 无真实语料、断电不可真断、全量 runtest 9
个上游错误归 main）。段 payload 是余下最大
的整串物化（单段上限约 4MiB）且可无格式变
更闭合：它的三个消费者全是顺序的——帧
trailer 是 phase146 增量 lane64、packed chunk
表是逐 256B 切片 lane64、行校验是该行字节
lane64。本阶段无格式变更（DUCKDB7），只合
成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 六表（big 8000 行×400B、mid 3000×200、
plain 2000 无索引、small 10×2000 unpacked 索
引、huge 3×100000、edge 200 行文本长扫紧凑
编码边界，big/mid/small/huge/edge 带 id 索
引，段 payload 合计 4,681,448B、文件
4,955,793B）。首存每段先建成一整串 Bytes
再写出并算 trailer/chunk 表/行校验，全程分
配 14,257,168B；big append 2000 行压实分配
3,467,968B，其中新段 payload 816,010B 整串
物化。stats 无段流式口径（恒 0 桩）。新测试
修前 6/13，红处全是段未流式，正确性不变量
（数据/lookup 完整、损坏目录回退全量、no-op
与 empty）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- build_segment_payload 改 emit_segment_payload：
  行逐行编码进 16KiB staging 缓冲（行长/格头
  走小 scratch，文本体切片穿过 staging，与整
  串构建同为一次拷贝），每次 flush 喂增量
  lane64 trailer、packed chunk 表（flush 起点
  是 staging 长的倍数、亦是 256B chunk 的倍
  数，chunk 即 flush 内切片）与该范围完成或
  跨越的行校验（行在单个 flush 内就地算，跨
  flush 或大于 staging 的行走增量 lane64，
  pending 队列按行序排空）。span offset/校验
  记录与整串构建逐字相同，最终文件逐字相
  同（文件长与 reused/rebuilt/dead 读数修前
  修后同数），形状/消息/sqlite 路径不变。
- 复用段与 prefix 段不经此路、不计数；索引
  payload 仍整串构建。stats 新增
  cs_segment_streamed_bytes（本轮重建段
  payload 总长；no-op 压实为 0；仍计
  rebuilt、不计 reused）。

### 读数（合成 fixture）

- 首存 segment_streamed 4,681,448B（六表全
  部段 payload 精确值），全程分配
  14,257,168 → 9,791,776B，省 4,465,392B。
- small append 1 行：只流式新段 2,012B，
  reused/rebuilt/dead 与修前同数
  （4,800,264/157,853/31,302B）。mid append
  10 行：2,065B，index_merged 23,060B 同
  phase143。big append 2000 行：816,010B，
  压实分配 3,467,968 → 2,895,528B，省
  572,440B。no-op 压实 segment_streamed=0。
- small 删+插非 append 变更：整段流式
  22,082B（11 行精确值）。目录 chunk
  表区改坏一字节：回退全量重写，
  segment_streamed 5,503,532B（当轮全部段
  精确值），数据完整。重载后六表行数、
  edge 逐行相等与 huge lookup 全对。tiny 段
  精确值、empty 库 0。

### 诚实界

- 省的是段 payload 整串物化（单段至约
  4MiB），不是拷贝：文本体仍穿过 staging 拷
  一次（与修前同数），另加 16KiB staging 与
  pending 队列，跨 flush 行各一份增量 lane64
  状态，故分配降幅小于 payload 全长。首存
  分配仍有 9,791,776B，来自 journal batch、
  计划数组与索引 payload 等本阶段未动项。
  索引帧仍整帧重写、index payload 仍整串构
  建。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称 lion
  合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase148 13/13 ok（首存全段
  流式精确值、small/mid/big append 只流式新
  段、no-op 为 0、big append 分配有界、small
  非 append 整段流式、重载六表完整、损坏目
  录回退全段流式与重载、tiny 精确值、empty
  为 0）。修前同 fixture 6/13（见复现）。
- phase19–147 基线 3449 逐个亲跑全过，含
  phase148 合计 3462 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十三子步（段 payload 流式发射），
  无格式变化。候选尾巴余：格式级段共享（双
  目录槽，DUCKDB8 级变更）、索引帧整帧重
  写、index payload 整串构建与合并门槛项。

## 第一百四十九阶段（2026-12-25，增量压实第十四子步：index payload 流式发射）

选题理由：phase148 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）与合并门槛项（真实 opencode.db
本机为空壳不可做、FTS 无真实语料、断电不可
真断、全量 runtest 9 个上游错误归 main）。
index payload 是余下最大的整串物化且可无格
式变更闭合：它的目录在块前且带块校验、看似
须 seek-back，但条目长度在编码前已精确已知
（'P'/'U' 是 phase43 长度遍，'V'/'W' 可解析
算长），故每块可两遍编码——一遍只喂 lane64
供目录、一遍发射。本阶段无格式变更
（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture 五表（big 8000 行降序插入、mid 3000、
small 10×2000 unpacked、wide 300 行 300B 文
本键+300B 文本元数据逼出 'W'、dup 600 行
200 个重复键，big/mid/dup/wide packed 'P'、
small 'U'）。首存每份索引先建成一整串
（'P'/'U' exact-size Bytes、'W' 分块 Buffer
再拼）才写出，文件 4,499,257B、全程分配
11,360,976B；big append 2000 行合并压实分配
2,893,704B，其中合并索引 payload 110,243B
整串物化。stats 无 index 流式口径（恒 0 桩）。
新测试修前 6/14，红处全是 index 未流式，正
确性不变量（数据/lookup 完整、损坏目录回退
全量、no-op 与 empty）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- build_index_payload/merge_index_payload 改
  prepare_index_payload/prepare_merged_index：
  返回精确长度 + emit 函数。块经 16KiB staging
  缓冲两遍编码（小字段走 scratch、文本体切片
  穿过 staging，与整串构建同为一次拷贝）：第
  一遍只喂增量 lane64 得块校验，第二遍在
  header+MD5+目录（每 512 条目一目录项，远小
  于块，保留一份 exact-size 目录 Bytes）之后
  发射。'V'/'W' 条目长解析计算（W 的 span_len
  是 u32、V 是 uvarint，照旧形），模式判定与
  修前逐字相同。合并索引的 copied 块以已校验
  旧 payload 切片发射、校验沿用旧目录值，尾
  块同法两遍编码。
- 最终文件逐字相同（首存文件长与各轮
  reused/rebuilt/dead 读数修前修后同数），形
  状/消息/sqlite 路径不变；复用索引帧不经此
  路、不计数。stats 新增
  cs_index_streamed_bytes（本轮重建索引
  payload 总长，canonical 与 merged 均计；
  no-op 压实为 0；仍计 rebuilt、不计 reused）。

### 读数（合成 fixture）

- 首存 index_streamed 221,225B（五表索引
  payload 合计），全程分配 11,360,976 →
  9,802,672B，省 1,558,304B，文件长不变
  4,499,257B。
- small append 1 行：只流式 small 的 'U' 索引
  288B，其余索引复用。mid append 10 行：合并
  索引流式 27,290B、index_merged 23,060B 同
  phase143。big append 2000 行：合并索引流式
  110,243B、index_merged 84,264B；压实分配
  2,893,704 → 2,917,704B（见诚实界）。no-op
  压实 index_streamed=0。
- wide 删+插非 append 变更：'W' 索引整份流式
  >90,000B。目录 chunk 表区改坏一字节：回退
  全量重写，index_streamed 243,458B（当轮全
  部索引），数据完整。重载后五表行数、重复键
  3 行与 wide 文本键 lookup 全对。tiny 索引精
  确值 103B（header 32+MD5 16+目录 20+块
  35）、empty 索引表 48B、empty 库 0。

### 诚实界

- 省的是 index payload 整串物化与峰值保留，
  代价是块编码两遍（CPU 与小分配换保留）：
  big append 合并压实分配反升 24,000B——尾块
  第二遍编码的小分配抵掉并略超 110,243B
  payload 物化的节省；canonical 首存则净省
  1.56MB。合并索引仍保留已校验的旧索引
  payload 供 copied 块切片（phase143 既有保
  留，未扩大）。目录 Bytes 与 header/MD5 仍物
  化（每 512 条目约数十字节量级，文本键目录
  项可达键长两倍）。索引帧仍整帧重写（不写回
  旧槽）。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称 lion
  合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase149 14/14 ok（首存全索
  引流式、small 触碰只流式小索引、no-op 为
  0、mid/big append 合并索引流式、big append
  分配有界、wide 'W' 重写流式、重载五表完
  整、损坏目录回退全索引流式与重载、tiny 精
  确值、empty 索引与 empty 库）。修前同
  fixture 6/14（见复现）。
- phase19–148 基线 3462 逐个亲跑全过，含
  phase149 合计 3476 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十四子步（index payload 流式发
  射），无格式变化。候选尾巴余：格式级段共
  享（双目录槽，DUCKDB8 级变更）、索引帧整
  帧重写与合并门槛项。

## 第一百五十阶段（2026-12-25，增量压实第十五子步：journal append 帧流式发射）

选题理由：phase149 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）与合并门槛项（真实 opencode.db
本机为空壳不可做、FTS 无真实语料、断电不可
真断、全量 runtest 9 个上游错误归 main）。
phase148 诚实界点名的 journal batch 是余下最
大的整串物化且每 save 都走：append 路径把帧
整串建三遍（每 op 一份 payload 串、'A' batch
payload 拷贝全部、frame 串再拷贝 batch 加
trailer），payload 上限是 16MiB journal cap。
op payload 长度在编码前解析精确（固定 tag、
u32be 串长，cell_size 已有同形度量），故可无
格式变更闭合。本阶段无格式变更（DUCKDB7），
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture：t 表 10 行首存快照后，单 save 批量
insert 2000 行×1000B（一个 'A' batch 帧，
payload 2,056,005B）。修前 append 分配
13,185,080B（约 payload 的 6.4 倍：op 串、
batch 串、frame 串加 Buffer 增长拷贝），
stats 无 journal 流式口径（恒 0 桩）。新测试
修前 7/16，红处全是未流式/计数为 0，正确性
不变量（文件增长恰为 payload+12、重载完整、
keyed batch、torn tail 截断续写、base 被换走
快照回退、empty）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- op_payload/batch_payload 改
  op_payload_len/batch_payload_len（解析长度）
  与 emit_op_payload/emit_batch_payload（逐件
  发射）：小字段走共享 16B scratch，文本体以
  行内字符串切片穿过 16KiB staging（不小于
  staging 的文本体直接切片写），flush 时喂增
  量 lane64 并写出，最后写 trailer。追加字节
  与整串构建逐字相同（文件增长恒为
  payload+12，形状/消息/sqlite 路径不变）。
- append 计划是纯长度、guard 前算好：guard
  拒绝时仍不写一字节、journal 保留；单 op 裸
  帧、batch 超 record bound 回退逐 op 帧、
  torn tail 截断语义全不变。新增
  last_append_streamed_bytes（最近一次 append
  流式的 payload 总长，逐 op 回退为各 op 之
  和；快照保存与 idle save 不更新，初值 0）。

### 读数（合成 fixture）

- 批量 append payload 2,056,005B 精确流式，
  分配 13,185,080 → 174,624B（staging/scratch
  与计划数组量级），文件增长 2,056,017B 不变。
- 单 op append、delete+insert batch、create
  表+index+insert batch 均精确值且增长为
  payload+12；sync_rows keyed batch 流式计数
  与文件增长差恒 12；idle save 不追加、计数
  不动；torn tail 截断后流式续写、重载完整；
  base 被同尺寸新 inode 替换时走快照回退、
  计数不动、行只落一次；empty 库 0。

### 诚实界

- 省的是帧整串物化三遍拷贝，不是 journal 本
  身：待 save 的 ops（行）仍整份驻留内存，与
  修前相同；小字段仍穿过 staging 拷一次。
  batch 长度与逐 op 长度各算一遍（纯算术，
  cell 长 O(1)）。逐 op 回退分支（batch 超
  256MiB record bound）未在测试中真触发——
  须抬高压实阈值且 journal 超 cap 先溢出转快
  照，常规路径不可达，只与修前同形保留。未
  在 bear 真实图验证；真实 opencode.db 未碰，
  只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase150 16/16 ok（快照不计、
  批量 batch 精确流式与分配有界、单 op 裸帧、
  idle 不动、delete+insert 与 create/index
  batch 精确值、keyed batch 计数与增长差、
  torn tail 续写、base 替换快照回退、empty
  为 0）。修前同 fixture 7/16（见复现）。
- phase19–149 基线 3476 逐个亲跑全过，含
  phase150 合计 3492 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、逐 op 回退分支真触
  发（见诚实界）；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十五子步（journal append 帧流式发
  射），无格式变化。候选尾巴余：格式级段共
  享（双目录槽，DUCKDB8 级变更）、索引帧整
  帧重写与合并门槛项。

## 第一百五十一阶段（2026-12-25，增量压实第十六子步：旧帧校验流式）

选题理由：phase150 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）与合并门槛项（真实 opencode.db
本机为空壳不可做、FTS 无真实语料、断电不可
真断、全量 runtest 9 个上游错误归 main）。
phase146–150 流式化了压实/追加发射的全部
payload 与旧目录帧，但 preserving 压实复用前
校验的旧帧仍整帧物化：verify_frame_at 把每
份复用段/索引帧（单段上限约 4MiB）整串读回
算校验，前缀行校验从整段串里逐行 lane64，
索引合并整帧读回再 String.sub 拷出 payload。
冷载无 verified-base 指纹、phase140 跳不过
校验时，一次小触碰压实把全部复用帧各分配
一遍。本阶段无格式变更（DUCKDB7），只合
成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture 同 phase147 形（big 8000 行、mid
3000、plain 2000 无索引、small 10 unpacked，
big/mid/small 带 id 索引，文件 4,581,968B）。
冷载只往 small append 1 行压实：reused
4,429,288B 逐帧整串读回校验，全程分配
4,652,144B。stats 无旧帧流式口径（恒 0
桩）。新测试修前 10/16，红处全是旧帧未流
式，正确性不变量（数据/lookup 完整、指纹
跳过、损坏复用帧报错且文件不动、empty）
全绿。

### 机制（lib/duck_db.ml，无格式变更）

- stream_verify_frame 泛化为
  stream_verify_frame_gen（on_payload 回调看
  每块 payload，消费/拷贝后缓冲即复用）：
  复用/前缀段与复用索引帧的校验改走它，
  16KiB 有界缓冲喂增量 lane64，检查与消息
  同 verify_frame_at（已删）。帧拷贝回退在
  校验通过后以同一缓冲流式重读帧范围写
  temp（校验先于写字节，损坏帧仍在 rename
  前失败；写错误保留外层 save 分类）。
- 前缀行校验填充改 stream_frame_checksums：
  行 span 随块流过时填充，span 在单块内就
  地 lane64_sub、跨块走自己的增量 lane64
  （finish 字节即原 lane64_sub 的大端值）；
  materialized_plan 回退的第二遍填充同法。
  索引合并的旧 payload 在流式校验时逐块收
  集进一份 Bytes，不再有 raw 帧串加 sub 拷
  贝两份。最终文件逐字相同，形状/消息/
  sqlite 路径不变。stats 新增
  cs_old_frame_streamed_bytes（流式校验的旧
  帧字节，含长度前缀与 trailer，目录除外
  ——目录有 cs_directory_old_streamed_bytes；
  全量重写与指纹跳过校验时为 0；仍计
  reused/rebuilt 原账目不变）。

### 读数（合成 fixture）

- 冷载 small 触碰压实 old_frame_streamed
  4,449,655B（reused 4,429,288B 加 small
  合并尝试的旧索引帧），verify_skipped=0，
  全程分配 4,652,144 → 516,072B，省
  4,136,072B。同进程 no-op 压实指纹命中：
  old_frame_streamed=0、verify_skipped 等于
  reused 4,431,612B。
- 冷载 mid append 10 行：old_frame_streamed
  4,431,612B > reused 4,404,403B（多出旧
  mid 索引帧），index_merged 23,060B 同
  phase143。unpacked 物化表 append 的
  force-read 前缀填充在指纹命中下仍流式
  100,653B（3000B 行与 40000B 行 span 跨
  16KiB 块），verify_skipped 837,941B <
  reused 938,107B，重载 lookup 全对。lazy
  append-only unpacked 表合并不能、phase144
  回退第二遍填充流式 >120,000B。
- 复用 big 段内改坏一字节：冷压实以
  "corrupt db file: frame checksum mismatch"
  失败、文件大小不变。tiny 冷压实
  old_frame_streamed 838,344B，首存与 empty
  库为 0。重载后各表行数与 lookup 全对。

### 诚实界

- 省的是旧帧整串物化（冷压实约一遍 reused
  字节的分配与单帧至约 4MiB 的峰值保留），
  不是校验本身：每帧仍逐字节 lane64，帧拷
  贝回退多读一遍帧范围（页缓存），每遍校
  验各分配一份 16KiB 缓冲。合并索引仍保留
  一份已校验旧 payload 供 splice 切片
  （phase143 既有保留，未扩大）；全量重写
  的物化读段（read_frame_at）未动。未在
  bear 真实图验证；真实 opencode.db 未碰，
  只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase151 16/16 ok（首存为
  0、冷压实全复用帧流式+分配有界、指纹跳
  过为 0、mid append 合并帧流式、重载完
  整、force-read 前缀填充跨块校验、lazy
  回退第二遍填充、损坏复用帧报错且文件不
  动、tiny 与 empty）。修前同 fixture
  10/16（见复现）。
- phase19–150 基线 3492 逐个亲跑全过，含
  phase151 合计 3508 ok/0 fail（phase77 计
  时偶发 17/18，单独复跑 18/18 两次）。显
  式 sqlite 子集 10/10
  （OPENCODE_KV_BACKEND=sqlite，第十九阶段
  清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、无 reflink 文件系统
  上的帧拷贝回退分支（本机内核拷贝成功，
  流式拷贝与校验同缓冲代码但未真触发）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十六子步（旧帧校验流式），无格
  式变化。候选尾巴余：格式级段共享（双目
  录槽，DUCKDB8 级变更）、索引帧整帧重写
  与合并门槛项。

## 第一百五十二阶段（2026-12-25，增量压实第十七子步：journal batch 回放流式）

选题理由：phase151 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）与合并门槛项（真实 opencode.db
本机为空壳不可做、FTS 无真实语料、断电不可
真断、全量 runtest 9 个上游错误归 main）。
phase150 流式化了 journal 追加发射、phase151
流式化了压实旧帧校验，但 load 回放 journal
batch（'A'）帧仍整帧物化三遍：read_frame_at
的 raw 帧串、切出的 payload 拷贝、apply_op
逐 sub-op 的 String.sub 拷贝，payload 上限是
16MiB journal cap，每次带未压实 journal 的
重启都走。本阶段无格式变更（DUCKDB7），只
合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture：t 表 10 行首存快照后，单 save 批量
insert 2000 行×1000B（一个 'A' batch 帧，
payload 2,056,005B），冷 load 回放。修前 load
分配 9,045,408B（raw 帧 + payload 拷贝 +
sub-op 拷贝 + 行本身），stats 无回放流式口径
（恒 0 桩）。新测试修前 8/16，红处全是未流
式/计数为 0，正确性不变量（行完整、journal
账目、keyed batch、torn tail、损坏 batch 报
错且文件不动、empty）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- replay_batch_frame_streamed：batch 帧先经
  stream_verify_frame 以 16KiB 有界缓冲流式校
  验（损坏 batch 仍一条 sub-op 都不应用、报
  同一 journal offset 消息），再逐 sub-op 从文
  件直读应用；batch 结构检查与消息逐字镜像
  apply_op 的 'A' 臂（op 数、nested/empty、
  trailing、truncated、length overflow），结
  构/应用错误不带 offset 包装、与修前相同，
  校验错误带同一包装。路由只看首字节 'A'
  （lane64 格式、len>=5），首字节损坏时两条
  路都在校验处以同一消息失败。单 op 帧（含
  keyed 'B'/'E'）与 MD5 trailer 格式（format
  3）保留整帧读。最终状态逐字相同，形状/消
  息/sqlite 路径不变。新增
  load_journal_streamed_bytes（本次 load 流式
  回放的 batch payload 总长；无 batch 为 0；
  单 op 帧不计）。

### 读数（合成 fixture）

- batch payload 2,056,005B 精确流式，load 分
  配 9,045,408 → 5,186,336B，省 3,859,072B
  （raw 帧与 payload 两份拷贝消失；sub-op 串
  与行本身仍在）。journal_stats 账目不变
  （2000 ops、payload+12 字节）。
- 第二个 batch 帧累计计数；单 op 帧不计；
  delete+insert 与 create/index/insert batch
  精确累计且重载完整；sync_rows keyed 'B' 帧
  不计、数据完整；torn tail 在流式回放后照
  旧丢弃、下一 save 截断续写；batch 内改坏
  一字节 load 以 "frame checksum mismatch at
  journal offset …" 失败、文件大小不变；
  snapshot-only 与 empty 库为 0。

### 诚实界

- 省的是 batch 帧整串物化两遍拷贝，不是回放
  本身：校验与逐 op 读取是两遍文件读（页缓
  存），每个 sub-op 串仍分配一份（它就是正
  在应用的 op），行仍整份驻留。单 op 帧、
  'B'/'E' keyed batch（entries 表本来就整份
  建）与 format 3 仍整帧读；batch 内的 'B'
  sub-op 同样整份。未在 bear 真实图验证；真
  实 opencode.db 未碰，只合成数据；不声称
  lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase152 16/16 ok（snapshot
  为 0、batch 精确流式与分配有界、行完整、
  journal 账目、双 batch 累计、单 op 不计、
  delete+insert 与 create/index/insert batch、
  keyed 'B' 不计、torn tail 丢弃与续写、损坏
  batch 报错且文件不动、empty 为 0）。修前同
  fixture 8/16（见复现）。
- phase19–151 基线 3508 逐个亲跑全过，含
  phase152 合计 3524 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、format 3 旧文件真回
  放（整帧读路径未动）；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十七子步（journal batch 回放流
  式），无格式变化。候选尾巴余：格式级段共
  享（双目录槽，DUCKDB8 级变更）、索引帧整
  帧重写与合并门槛项。

## 第一百五十三阶段（2026-12-25，增量压实第十八子步：materialize 段 payload 流式）

选题理由：phase152 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）、load 目录帧与 materialize 段
payload 整串、合并门槛项（真实 opencode.db
本机为空壳不可做、FTS 无真实语料、断电不可
真断、全量 runtest 9 个上游错误归 main）。
materialize 是余下最大的整串物化且每次冷启
动触表都走：段 payload 合计可达整表大小，
单段上限约 4MiB（行数上限 1024 先绑小行
段），且可无格式变更闭合——校验已是
phase147/151 的流式校验，行解码本身顺序。
load 目录帧仅约数据量 3%（chunk 表），边际
小于段 payload。本阶段无格式变更
（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture：big 8000 行×400B 带 id 索引，段
payload 合计 3,263,912B、文件 3,480,056B。
冷载 select_all 物化时每段先整帧读回
（raw 串加 payload 拷贝两份）再解码行，
全程分配 14,979,360B。无 materialize 流式
口径（恒 0 桩）。新测试修前 5/15，红处全是
未流式/分配超界，正确性不变量（行完整、
损坏段报错且文件不动、empty）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- parse_segment_streamed：lane64 段帧先经
  stream_verify_frame 以 16KiB 有界缓冲流式
  校验（损坏段仍一行都不用、报同一
  "frame checksum mismatch"），再经同尺寸
  缓冲逐行解码（compact 'S' 与 plain 'T' 两
  形、uvarint/zigzag 边界、cell 界与行长/
  尾字节检查与消息逐字镜像 parse_segment
  及其 cursor 解码器）；span 记录与整串解
  析逐字相同，最终状态逐字相同，形状/消
  息/sqlite 路径不变。
- cached 段（st_cache 命中）与 MD5 trailer
  格式（format 3）保留整帧读、不计数。新增
  materialize_streamed_bytes db table（该表
  物化流式解析的段 payload 总长；未物化与
  未知表为 0；损坏段不计、其前已解析段照
  计且留在 cache）。

### 读数（合成 fixture）

- big 冷物化 streamed 3,263,912B（首存
  cs_segment_streamed_bytes 精确值），分配
  14,979,360 → 9,196,880B，省 5,782,480B；
  二次触表不重计。重载行数与首/中/尾行、
  lookup 全对。
- 三表（mid/plain/tiny）只物化 mid 时只计
  mid 段、其余为 0 且仍 lazy；全物化后三表
  之和等于首存段 payload 总长。overlay
  insert+keyed update 后物化折叠正确、计数
  与无 overlay 同数。edge 表（Null、int64
  极值、空/短文本、16370/16384/16400/
  100000B 跨缓冲文本）逐行相等且计数精确。
  12000 行×400B 多段表（段 payload 合计
  >4MiB）全段流式、计数精确。
  delete_where 触发物化计数与 select_all
  同数。损坏 big 段内一字节：load 仍 lazy，
  物化以同一校验消息失败、只计损坏段前
  已解析的 1,253,263B、仍 lazy、文件大小
  不变。保存后重载再物化计数与首存同数。
  empty 表/未知表为 0。

### 诚实界

- 省的是段帧整串物化两份拷贝，不是物化本
  身：行与 cell 串整份驻留（与修前相同），
  校验与解码是两遍文件读（页缓存），每段
  各分配校验与解码两份 16KiB 缓冲。load
  目录帧、index-cache 的段扫描与索引
  payload 整帧读未动。未在 bear 真实图验
  证；真实 opencode.db 未碰，只合成数据；
  不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase153 15/15 ok（lazy 为
  0、big 精确流式与分配有界、行完整、二次
  不重计、单表只计自身段、三表和等于首存
  总长、overlay 折叠、edge 逐行相等、多段
  全流式、delete_where 物化、损坏段报错与
  部分计数、往返再物化、empty/未知表）。
  修前同 fixture 5/15（见复现）。
- phase19–152 基线 3524 逐个亲跑全过，含
  phase153 合计 3539 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目
  录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、format 3 旧文件真
  物化（整帧读路径未动）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十八子步（materialize 段 payload
  流式），无格式变化。候选尾巴余：格式级
  段共享（双目录槽，DUCKDB8 级变更）、索
  引帧整帧重写、load 目录帧与 index-cache
  段扫描整串、合并门槛项。

## 第一百五十四阶段（2026-12-25，增量压实第十九子步：index-cache 段扫描流式）

选题理由：phase153 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）、load 目录帧整串、index-cache
段扫描与索引 payload 整帧读、合并门槛项（真
实 opencode.db 本机为空壳不可做、FTS 无真实
语料、断电不可真断、全量 runtest 9 个上游错
误归 main）。排位：index-cache 段扫描是余下
最大的整串物化——索引无持久段时（快照后新
声明的索引，如升级新增的 domain 索引）首次
lookup 建 hash cache 要把整表每段帧整串读两
份（raw 串加 payload 拷贝）只为抽每行一个
键格，量级是整表 payload 两倍；load 目录帧
仅约数据量 3%（chunk 表）且其大部 chunk 表
本就要驻留，边际小一档；持久索引 payload
整帧解析在现调用图近乎死路径（clean 快照走
probe、overlay 走 probe 合并，只有 'X' 旧段
与坏类型才落全解析），边际最低。段扫描可
无格式变更闭合——校验已是 phase147/151 的
流式校验，键抽取本身顺序。本阶段无格式变
更（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture：big 8000 行×400B、存盘时无索引，段
payload 合计 3,263,912B、文件 3,268,348B。
冷载后声明 id 索引，首次 lookup 建 cache 时
每段先整帧读回（raw 串加 payload 拷贝两份）
再抽键，全程分配 8,713,032B。无 index-cache
流式口径（恒 0 桩）。新测试修前 5/15，红处
全是未流式/分配超界，正确性不变量（键答
案、overlay 折叠、损坏段报错且文件不动、持
久索引 probe、empty）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- scan_segment_streamed：lane64 段帧先经
  stream_verify_frame 以 16KiB 有界缓冲流式校
  验（损坏段仍一格都不用、报同一 "frame
  checksum mismatch"），再经同尺寸缓冲逐行
  扫描：键前格跳过不分配其文本、键格解码、
  键后格不校验（与修前同），行字节 tee 进一
  份复用的行长缓冲算 MD5 前缀条目校验和；
  compact 'S' 与 plain 'T' 两形、uvarint/
  zigzag 边界、cell 界与行长/尾字节检查与消
  息逐字镜像整串扫描及其 cursor 解码器，最
  终 cache 状态逐字相同，形状/消息/sqlite
  路径不变。
- MD5 trailer 格式（format 3）保留整帧读、不
  计数。新增 index_cache_streamed_bytes db
  table column（该索引 cache 构建在本 db 值上
  累计流式扫描的段 payload 总长；未声明、未
  建 cache、整帧路径与持久索引 probe 为 0；
  损坏段不计、其前已扫段照计）。

### 读数（合成 fixture）

- big 冷建 cache streamed 3,263,912B（首存
  cs_segment_streamed_bytes 精确值），分配
  8,713,032 → 2,679,680B，省 6,033,352B；表
  仍 lazy，首/中/尾与缺键答案全对，二次
  lookup 不重计。同一表第二索引（v 列）同数
  独立计数，未知表/列为 0。
- 文本键 3000 行 100 键重复：30 条重复保插
  入序、计数精确。overlay insert 加 keyed
  update、keyed delete 均在扫描 cache 上折叠
  正确、计数与无 overlay 同数。edge 键
  （Null、int64 极值、16400/100000B 跨缓冲
  文本键、键非首列）逐个相等且计数精确。
  12000 行×400B 多段表（段 payload 合计
  >4MiB）全段流式、计数精确。损坏后段内一
  字节：lookup 以同一校验消息失败、只计损
  坏段前已扫段、cache 未建、仍 lazy、文件大
  小不变。compact 落持久索引后重载 probe
  不扫描、计数 0。empty 表计数与首存同为 0。

### 诚实界

- 省的是段帧整串物化两份拷贝，不是 cache 本
  身：键与条目整份驻留（与修前相同），校验
  与扫描是两遍文件读（页缓存），行 tee 缓冲
  按最大行长驻留至扫描结束，键后格仍不校验
  （修前同）。load 目录帧与持久索引 payload
  整帧读未动。未在 bear 真实图验证；真实
  opencode.db 未碰，只合成数据；不声称 lion
  合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase154 15/15 ok（声明未扫
  为 0、big 精确流式与分配有界、答案与 lazy、
  二次不重计、第二索引独立计数、文本键重复
  序、overlay/keyed delete 折叠、edge 键、多
  段全流式、损坏段报错与部分计数、持久索引
  probe 不扫、empty）。修前同 fixture 5/15
  （见复现）。
- phase19–153 基线 3539 逐个亲跑全过，含
  phase154 合计 3554 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目
  录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、format 3 旧文件真扫
  描（整帧读路径未动）；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第十九子步（index-cache 段扫描流
  式），无格式变化。候选尾巴余：格式级段
  共享（双目录槽，DUCKDB8 级变更）、索引
  帧整帧重写、load 目录帧整串、合并门槛项。

## 第一百五十五阶段（2026-12-25，增量压实第二十子步：load 目录帧流式）

选题理由：phase154 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（改放置写回旧索引
槽做差分 patch 会动 dead/rebuilt 账目与快照
布局，风险高）、load 目录帧整串、持久索引
payload 整帧解析与合并门槛项（真实
opencode.db 本机为空壳不可做、FTS 无真实语
料、断电不可真断、全量 runtest 9 个上游错
误归 main）。排位：load 目录帧是余下每冷启
动必走的最大整串物化——packed 表（有索引且
平均行 ≤1KiB，真实 OCOC 表的常态）的 chunk
表使目录约占数据量 3%，load 先整帧读两份
（raw 串加 payload 拷贝）再解析；持久索引
payload 全解析在现调用图近乎死路径（clean
快照走 probe、overlay 走 probe 合并，只有
'X' 旧段与坏类型才落全解析），边际最低；
journal 单 op 帧 payload 大部即驻留行本身、
batch 帧 phase152 已流式。目录解析可无格式
变更闭合——校验已是 phase147/151 的流式校
验，字段解析本身顺序。本阶段无格式变更
（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture：big 12000 行×400B 带 id 索引（packed，
chunk 表进目录），目录 payload 153,400B、文
件 5,220,220B。冷 load 时目录帧先整帧读回
（raw 串加 payload 拷贝两份）再解析，全程分
配 468,152B。无 load 目录流式口径（恒 0
桩）。新测试修前 4/10，红处全是未流式/分配
超界，正确性不变量（lazy 与行完整、多表
probe、损坏目录报错且文件不动）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- parse_directory_streamed：lane64 目录帧先经
  stream_verify_frame 以 16KiB 有界缓冲流式校
  验（损坏目录仍一点不用、报同一 "frame
  checksum mismatch"，帧长/截断检查与消息逐
  字镜像 read_frame_seq），再经同尺寸缓冲逐
  字段解析：表/列/段/chunk 表/索引的字段序、
  界与消息逐字镜像整串解析及其 cursor 解码
  器（u32/u64/str 溢出与 truncated 同序），
  chunk 表读进原驻留字符串，最终状态逐字相
  同，形状/消息/sqlite 路径不变。整串解析抽
  为 parse_directory_whole 供 MD5 trailer 格式
  （format 3）保留、不计数。新增
  load_directory_streamed_bytes db（本次 load
  流式解析的目录 payload 长；fresh db 与
  format 3 为 0）。

### 读数（合成 fixture）

- big 冷 load streamed 153,400B（目录帧长度前
  缀精确值），分配 468,152 → 196,248B，省
  271,904B；表仍 lazy，12000 行完整。journal
  尾追加后重载 streamed 同数、12001 行完整。
- 三表（alpha/beta 带持久索引、empty）目录流
  式精确，declared_indexes 与 probe 答案全
  对、未物化；compact 后往返重载 streamed 与
  新目录长同数、行完整。目录 payload 内改坏
  一字节：load 以同一校验消息失败、文件大小
  不变。empty 库目录 streamed 精确 >0，fresh
  db 为 0。

### 诚实界

- 省的是目录帧整串物化两份拷贝，不是目录本
  身：chunk 表与表/段/索引记录整份驻留（与
  修前相同），校验与解析是两遍文件读（页缓
  存），每遍各分配一份 16KiB 缓冲。无索引或
  非 packed 表目录本就小（同 fixture 去索引
  仅 287B），收益随 packed 数据量走。持久索
  引 payload 与 journal 单 op 帧整帧读未动。
  未在 bear 真实图验证；真实 opencode.db 未
  碰，只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase155 10/10 ok（fresh 为
  0、big 精确流式与分配有界、lazy 与行完整、
  journal 尾重载、多表目录与 probe、往返重
  载、损坏目录报错且文件不动、empty）。修前
  同 fixture 4/10（见复现）。
- phase19–154 基线 3554 逐个亲跑全过，含
  phase155 合计 3564 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、format 3 旧文件真
  load（整帧读路径未动）；不声称 lion 合并门
  槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第二十子步（load 目录帧流式），无格
  式变化。候选尾巴余：格式级段共享（双目录
  槽，DUCKDB8 级变更）、索引帧整帧重写、持
  久索引 payload 整帧解析、journal 单 op 帧
  整帧读与合并门槛项。

## 第一百五十六阶段（2026-12-25，增量压实第二十一子步：journal 单 op 帧流式回放）

选题理由：phase155 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（动 dead/rebuilt 账
目与快照布局，风险高）、持久索引 payload 整
帧解析（现调用图近乎死路径：clean 走 probe、
overlay 走 probe 合并，只有 'X' 旧段与坏类型
落全解析）、journal 单 op 帧整帧读与合并门
槛项（真实 opencode.db 本机为空壳不可做、
FTS 无真实语料、断电不可真断、全量 runtest
9 个上游错误归 main）。排位：journal 单 op
帧是余下每带未压实 journal 重启必走的最大
整串物化——单格上限 16MiB 的 insert/replace、
或 keyed 'B'/'E' 一帧带多行，load 先整帧读
两份（raw 串加 payload 拷贝）再解码；phase152
已流式 batch 帧，单 op 帧是其点名诚实界。
可无格式变更闭合：校验已是流式校验，op 解
码本身顺序。本阶段无格式变更（DUCKDB7），
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture：t 表 10 行快照后单 save 追加一格
2,000,000B 文本的 insert，裸 'I' 帧 payload
2,000,024B。冷 load 整帧读两份再解码，全程
分配 6,023,080B；keyed 'B' 帧（500 行全改）
payload 514,016B 同样整帧读。无单 op 流式口
径（load_journal_streamed_bytes 只计 batch）。
新测试修前 7/16，红处全是未流式/分配超界，
正确性不变量（行完整、journal 账目、损坏帧
报错且文件不动）全绿。

### 机制（lib/duck_db.ml，无格式变更）

- replay_single_frame_streamed：lane64 单 op
  帧先经 stream_verify_frame 以 16KiB 有界缓
  冲流式校验（损坏帧仍一点不应用、报同一
  journal offset 包装消息），再经同尺寸缓冲
  逐字段解码应用：'C'/'K'/'I'/'D'/'R'/'B'/'E'
  的字段序、界、检查序、变异序与消息逐字镜
  像 apply_single_op 及其 cursor 解码器
  （u32/str/cell 溢出与 truncated 同序），尾
  字节检查仍在变异后，最终状态逐字相同，形
  状/消息/sqlite 路径不变。路由只看首字节：
  'A' 且够 op 计数走 phase152 batch 流式，
  'A' 太短与 MD5 trailer 格式保留整帧读。
  load_journal_streamed_bytes 口径扩为本次
  load 流式回放的全部 journal payload（batch
  与单 op），phase152 测试期望同步更新。

### 读数（合成 fixture）

- 2MB 单 insert 冷 load streamed 精确
  2,000,024B，分配 6,023,080 → 2,074,160B，
  省 3,948,920B；行完整，journal 账目不变。
- 第二单 insert、C/K/R/D 四种裸帧逐个追加，
  streamed 累计精确、状态全对。keyed 'B'
  514,016B 与 keyed 'E' 帧 streamed 精确、
  数据完整。帧内改坏一字节：load 以同一校
  验消息失败、文件大小不变。snapshot-only
  与 empty 库 streamed 为 0。

### 诚实界

- 省的是帧整串物化两份拷贝，不是 op 本身：
  cell 串与 keyed entries 整份驻留（与修前
  相同），校验与解码是两遍文件读（页缓
  存），每遍各分配一份 16KiB 缓冲。持久索
  引 payload 整帧读未动。未在 bear 真实图
  验证；真实 opencode.db 未碰，只合成数
  据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase156 16/16 ok（snapshot
  为 0、大单 insert 精确流式与分配有界、行
  与账目、累计、C/K/R/D、keyed B/E、损坏帧
  报错且文件不动、empty）。修前同 fixture
  7/16（见复现）。
- phase19–155 基线 3564 逐个亲跑全过，含
  phase156 合计 3580 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、format 3 旧文件真
  回放（整帧读路径未动）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第二十一子步（journal 单 op 帧流
  式），无格式变化。候选尾巴余：格式级段
  共享（双目录槽，DUCKDB8 级变更）、索引
  帧整帧重写、持久索引 payload 整帧解析与
  合并门槛项。

## 第一百五十七阶段（2026-12-25，增量压实第二十二子步：索引合并旧 payload 不整份保留）

选题理由：phase156 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（动 dead/rebuilt 账
目与快照布局，风险高）、持久索引 payload 整
帧解析（现调用图近乎死路径：clean 走 probe、
overlay 走 probe 合并，只有 'X' 旧段与坏类型
落全解析）与合并门槛项（真实 opencode.db 本
机为空壳不可做、FTS 无真实语料、断电不可真
断、全量 runtest 9 个上游错误归 main）。索引
合并（phase143）是 phase149/151 点名的诚实界：
重建 payload 已流式发射、旧帧已流式校验，但
合并本身仍把校验过的旧 payload 整份收集保留，
header/目录、每块计数、后缀条目解码与 copied
块发射全读它的切片，大表尾追加时整份旧索引
（条目数级）钉在压实全程。可无格式变更闭合：
所需读取本就是分段的。本阶段无格式变更
（DUCKDB7），只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture：big 30000 行带 id 索引、small 10 行，
尾追加 10 行后 compact。旧索引 payload
270,994B 整份收集保留，合并 copied 266,933B；
compact 全程分配 9,588,176B。无合并旧 payload
流式口径。新测试修前因
cs_index_merge_old_streamed_bytes 不存在编译红；
同 fixture 探针（口径置 0）10/15，红处全是未
流式/分配超界，正确性不变量全绿。

### 机制（lib/duck_db.ml，无格式变更）

- 调用方校验旧帧后不再收集 payload；
  prepare_merged_index 改收 old_fd/old_offset/
  old_len，逐件读：mode 一字节、header+目录
  先量后 exact-size 读（同 sorted_descriptor）、
  每块一个 u32 计数、后缀块逐块读（超
  256KiB 非本构建 canonical 块形、走 fallback）、
  copied 块发射时经 16KiB 有界缓冲流式读。
  任一存疑仍 Merge_fallback canonical 重建，
  损坏旧帧仍在校验处失败、rename 前文件不动，
  形状/消息/sqlite 路径逐字不变，产物逐字相同。
- last_compaction_stats 新增
  cs_index_merge_old_streamed_bytes：成功合并的
  旧 payload 字节合计，无合并为 0。

### 读数（合成 fixture）

- 尾追加合并 copied 266,933B 不变，
  merge_old_streamed 精确 270,994B，compact
  分配 9,588,176 → 9,354,072B（省 234,104B，
  即整份保留的旧 payload 扣除逐件读缓冲）。
- 第二轮、冷载追加（big 保持 lazy）、交错追加
  （copied 更少）均流式合并且数据完整；损坏旧
  索引 compact 失败且文件逐字不动；no-op
  compact 合并与流式均为 0。

### 诚实界

- 省的是整份旧 payload 保留，不是合并本身：
  后缀条目与 appended 条目整份驻留（与修前
  相同），逐件读是多遍文件读（页缓存），
  header+目录仍 exact-size 保留（块数级）。
  持久索引 payload 整帧解析未动。未在 bear
  真实图验证；真实 opencode.db 未碰，只合成
  数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase157 15/15 ok（尾追加合并
  与流式口径、分配有界、lookup、重载、第二
  轮、冷载 lazy、交错追加、损坏失败文件不动、
  no-op 为 0）。修前同 fixture 探针 10/15。
- phase19–156 基线 3580 逐个亲跑全过，含
  phase157 合计 3595 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、format 3 旧文件真
  回放（整帧读路径未动）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收增
  量压实第二十二子步（索引合并旧 payload 流
  式），无格式变化。候选尾巴余：格式级段
  共享（双目录槽，DUCKDB8 级变更）、索引
  帧整帧重写、持久索引 payload 整帧解析与
  合并门槛项。

## 第一百五十八阶段（2026-12-25，sync 整段比较原地化：不再序列化候选行到段级缓冲）

选题理由：phase157 后候选尾巴余格式级段共享
（双目录槽，DUCKDB8 级变更，一阶段安全闭合
风险高）、索引帧整帧重写（动 dead/rebuilt 账
目与快照布局，风险高）、持久索引 payload 整
帧解析（现调用图近乎死路径：clean 走 probe、
overlay 走 probe 合并，只有 'X' 旧段与坏类型
落全解析）与合并门槛项（真实 opencode.db 本
机为空壳不可做、FTS 无真实语料、断电不可真
断、全量 runtest 9 个上游错误归 main）。代码
里余下最大整串物化是 phase43 的整段未变 sync
快路径：每次未变全量 sync 把候选行逐段序列化
进一块段级 exact-size Bytes（至约 4MiB 段上限）
再与已校验段 payload memcmp；且候选行比存量
行长时序列化写出缓冲、抛 Invalid_argument，
不落 merge。可无格式变更闭合：原地比较所需
的 canonical 紧凑编码判定已存在（packed 行
等值判定）。本阶段无格式变更（DUCKDB7），
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture：big 30000 行带 id 索引、body 200B，
段 payload 合计 6,180,022B，冷载后同集 sync。
新测试修前因 sync_segment_inplace_compare_bytes
不存在编译红；同 fixture 探针（口径置 0）第二
轮未变 sync 分配 12,662,096B、口径两处红，
随后变长候选行（body 200→300B）抛
Invalid_argument("String.blit / Bytes.blit_string")
崩溃退出（rc=2），未落 merge；其余正确性不
变量（未变计数、lazy）绿。

### 机制（lib/duck_db.ml，无格式变更）

- 快路径逐段改原地比较：段头 'S'+行数、每行
  长度前缀须等于候选行紧凑尺寸且 varint 宽度
  canonical、单元格须等于 canonical 紧凑编码
  （packed_cells_equal），合起来即与旧序列化
  逐字等价；畸形前缀按 memcmp 不等处理、落
  merge-join，不报错。任一不等仍整段落
  merge，形状/消息/sqlite 路径逐字不变。
- 新增 sync_segment_inplace_compare_bytes：原地
  证明相等的段 payload 字节累计，不等段不计。

### 读数（合成 fixture）

- 未变 sync 原地比较精确 6,180,022B/轮、累计
  两轮 12,360,044B；第二轮分配
  12,662,096 → 7,441,264B（省 5,220,832B，
  即段级序列化缓冲扣除逐行前缀解码）。
- 变长候选行现为 modified [0]、未变 29999，
  首段不等时口径不增；改回、compact 重载、
  新鲜快照重载、等计数 added/deleted、重复
  候选键报错均精确；损坏段 sync 失败且文件
  逐字不动；空表 sync 未变 0；big 全程 lazy。

### 诚实界

- 省的是段级序列化缓冲，不是段 payload 本身：
  已校验 payload 仍驻 phase43 段缓存（32MiB
  门不变），候选行仍由调用方整份持有，sync
  其余逐行分配（校验/键/尺寸数组）未动。
  持久索引 payload 整帧解析未动。未在 bear
  真实图验证；真实 opencode.db 未碰，只合成
  数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase158 17/17 ok（未变原地
  比较与口径累计、分配有界、lazy、变长行
  modified、改回、compact 重载、新鲜重载、
  added/deleted、重复键、损坏失败文件不动、
  空表）。修前探针口径/分配红且变长行崩溃。
- phase19–157 基线 3595 逐个亲跑全过，含
  phase158 合计 3612 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、format 3 旧文件真
  回放（整帧读路径未动）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收 sync
  整段比较原地化，无格式变化。候选尾巴余：
  格式级段共享（双目录槽，DUCKDB8 级变更）、
  索引帧整帧重写、持久索引 payload 整帧解析
  与合并门槛项。

## 第一百五十九阶段（2026-12-25，integrity_check API：损坏报告而非整库失败）

选题理由：用户 2026-12-25 定 DB 独立二进制、ococ
调用独立 duck、API 看齐 sqlite 语义、全量替换不
回退。审计阻断项之一是损坏无恢复：帧/段损坏整库
load 失败，无 integrity-check/salvage/导出入口。
独立 CLI 在别仓推进恢复族命令，本阶段在 ococ 仓
内把校验能力暴露到 Duck_db API 供 CLI/daemon 用，
选 integrity_check 一件闭合（salvage/export 后续
阶段在同一报告形状上续）。无格式变更（DUCKDB7），
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

fixture：alpha 2500 行带 id 索引 + journal 追加
1 行。翻转 alpha 段内一字节：load 仍 Ok（懒加载
不可见）、触 alpha 才 Error "corrupt db file:
frame checksum mismatch"，无入口能定位是哪段；
翻转 journal 帧一字节：整库 load Error（journal
offset 84791/84853），快照段是否完好无从得知。
新测试修前因 integrity_check_file 不存在编译红。

### 机制（lib/duck_db.ml，无格式变更）

- 新增 integrity_check_file：只读走完整文件、
  不改文件（legacy DUCKDB1/2 只解码不迁移）。
  依次校验 header/directory 帧、每表每段帧
  （校验和 + 行解码对目录行数 + DUCKDB6/7 chunk
  校验表）、每持久索引帧（校验和 + 记录类型）、
  journal 逐帧（校验和 + 回放到一次性 db，语义
  不可能 op 在其帧偏移报告）。
- 段/索引损坏不早停：其余段/索引/journal 照查，
  报告一次列全定位（kind 沿 phase71 六类、帧
  offset、table、segment 序号、消息）。journal
  在首个坏帧停（其后 op 回放状态已不可信，续查
  会造假问题），快照部分不受影响。
- 语义对齐 PRAGMA integrity_check：可读文件永远
  返回报告不抛错，integrity_report_to_lines 健康
  时为 ["ok"]、损坏时一行一问题；只有路径不可
  读是 Error Io_error（消息同 load_classified）。
  坏 magic 报 corrupt、未来格式报 unsupported。
  撕裂 journal 尾保持 phase42 语义：非损坏，
  ir_torn_tail_bytes 报告丢弃字节、ir_ok 仍真。
- ir_rows 为 journal 回放后逻辑行数；journal 坏
  帧停走时为快照目录行数。旧形状/消息/sqlite
  路径逐字不变，新增 API 不动旧面。

### 读数（合成 fixture）

- 健康：format 7、2 表 2512 行、段 4/索引 2/
  journal 帧全查、lines=["ok"]、文件逐字不动。
- 单段翻字节：恰 1 issue（corrupt、alpha 段 0、
  offset 定位）、其余计数全满、文件不动；双段
  损坏报 2 issue 不早停；journal 翻字节：1 issue
  定位帧 offset、快照段/索引仍全查；索引帧翻
  字节、截断快照、坏 magic、DUCKDB9、空文件均
  报告不抛；撕裂尾 ok + dropped 7B；缺失文件
  Io_error。

### 诚实界

- 只报告不修复：salvage/recover（跳坏帧抢救行）、
  export/dump、周期备份未做，是后续阶段。
- 索引帧整帧校验和 + 记录类型，未重解析块目录：
  人工重算帧校验和的伪造索引载荷不在检出范围
  （段载荷同理只靠行解码兜底）。journal 首坏帧
  之后不查；段损坏且 journal 含对该表 D/R 时回
  放可能再报一条 journal issue。legacy v1/v2 无
  段目录，失败为 offset 0 单 issue。
- 未在 bear 真实图验证；真实 opencode.db 未碰，
  只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase159 25/25 ok（健康计数与
  sqlite 形状、单/双段定位、journal 定位、索引
  损坏、撕裂尾、截断、坏 magic/未来格式/空文件/
  缺失文件、文件不动）。修前编译红 + 探针读数
  见复现节。
- phase19–158 基线 3612 逐个亲跑全过，含
  phase159 合计 3637 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、legacy v1/v2 真文件
  integrity（无真 fixture）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收恢复族
  第一件 integrity_check API，无格式变化。恢复
  族余 salvage/recover、export/dump、周期备份
  与独立 CLI 接线；候选尾巴余格式级段共享
  （DUCKDB8 级）、索引帧整帧重写、持久索引
  payload 整帧解析与合并门槛项。

## 第一百六十阶段（2026-12-25，recover API：跳坏段/坏帧抢救行）

选题理由：恢复族第二件。phase159 integrity_check
只能定位损坏，段损坏整表不可读、journal 坏帧整库
load 失败仍无抢救入口；本阶段在同一报告形状上
续 salvage/recover，对齐 sqlite3 .recover 语义
（尽力抢救、报告丢失），供独立 CLI/daemon 接线。
无格式变更（DUCKDB7），只合成数据，未碰真实
opencode.db。

### 复现（修前，合成数据）

fixture 同 phase159：alpha 2500 行（3 段，段上限
1024 行）+ beta 10 行带索引 + journal 追加 2 行。
翻转 alpha 段 0 内一字节：load 懒成功、触 alpha
才 Error、beta 可读，无入口抢救其余 1477 行；
翻转 journal 帧一字节：整库 load Error，快照行
无从取出。phase159 亲跑 25/25 确认上述行为；
新测试修前因 recover_file 不存在编译红。

### 机制（lib/duck_db.ml，无格式变更）

- 新增 recover_file src dst 与 recover_report /
  recover_dropped、recover_report_to_lines。源只读
  （不迁移、不截断、逐字不动），目标必须不存在
  （lstat 判定，src=dst 同拒），产物经唯一临时
  文件硬链接落地，目标中途出现也拒覆盖不造假。
  损坏定位复用 phase159 integrity_check_file 先
  走一遍，salvage 再解析目录、只重读已证明完好
  的段（双走是复用定位的诚实成本；文件在恢复
  期间假定静止，同 integrity 口径）。header+目录
  解析抽为 parse_header_directory 共用，integrity
  消息逐字不变（phase159 25/25 守）。
- 健康库（含撕裂 journal 尾，phase42）：流式字节
  复制干净前缀，等价复制且不物化任何行，任意
  格式（含 legacy）同路。坏段：该段行按目录行数
  计 dropped（表/段序号/帧 offset/行数定位），
  其余段与其余表照抢；坏索引帧 dropped 后由快照
  重写从抢救行重建，不丢行。
- 坏 journal 帧：整帧 dropped、长度字段仍可定位
  时续走下一帧（integrity 在首坏帧停，recover
  不停）。每帧先 checkpoint（表行/计数/overlay/
  索引声明）再回放，失败整帧回滚——delete 指向
  已丢段行的 batch 帧不半应用其余 op；依赖已丢
  帧的后续帧同法逐帧 dropped。长度不可信无法
  重同步：剩余尾部作一个 dropped 区间报告。
  撕裂尾非损坏：rr_torn_tail_bytes 报告。
- 快照截断到目录之后：目录解析新增
  tolerate_truncation（默认关，load/integrity
  逐字不变，仅 recover 开），文件内段照抢、EOF
  外段/索引作 truncated dropped、journal 视为
  已失。坏 magic/未来格式/legacy 损坏/header 或
  目录解析失败：无从定位，classified Error
  （kind 沿 phase71）且不建目标；源缺失 Io_error，
  目标已存在 Other_error，目标目录缺失/不可写
  Io_error，均不留半成品。
- 产物为源 schema 版本的 DUCKDB7 新快照（后续
  load 自行迁移，recover 本身不迁移）；外键不
  重验，丢父段可留孤儿行，同 sqlite .recover，
  产物结构完整性由 integrity_check_file 证明。
  抢救行物化内存重写（健康复制路不物化），段
  载荷仍逐段流式解析。旧形状/消息/sqlite 路径
  逐字不变。

### 读数（合成 fixture）

- 健康：dropped 空、2512 行/4 段/journal 帧全
  计数、产物与源逐字节等价、integrity ok、全行
  可读、源不动；目标已存在与 src=dst 均拒且
  不覆盖。
- alpha 段 0 翻字节：dropped 1 段 1024 行定位，
  抢救 1488 行（alpha 1477 含 journal 行、beta
  11），产物 integrity ok、首行 id 1024；keyed
  batch 帧改 salvaged 段行、journal 内建表 gamma
  均照抢。
- 三 journal 帧中间帧翻字节：load 整库失败，
  recover 抢快照 + 第 1/3 帧共 12 行、dropped
  1 帧定位；delete 指向丢段行的 batch 整帧
  dropped、同帧 beta 插入回滚不半应用。
- 撕裂尾 7B：复制干净前缀、torn 报告、dropped
  空；垃圾尾长度不可信：dropped 1 区间、2512
  行全抢。索引帧翻字节：indexes_dropped 1、100
  行全抢重建；快照截半：段+索引 truncated
  dropped、空表产物 integrity ok。
- 坏 magic/未来格式/空文件/header 损坏：分类
  Error 且目标不建；缺失源 Io_error；目标目录
  缺失 Io_error、源不动。

### 诚实界

- 双走文件（integrity 定位 + salvage 重读好段），
  非 sqlite 单遍扫描；抢救行全物化内存，大库
  损坏恢复的内存界同 materialize，未做流式写出。
- 目录本身损坏（校验和/结构）无从定位段，一律
  Error 不扫描猜测；legacy v1/v2 损坏同理（健康
  legacy 只等价复制，未做真文件验证）。段内
  行级抢救不做：坏段整段丢弃（帧校验和失败后
  行字节不可信），同 sqlite 页级丢失口径。
- journal 坏帧后靠长度字段续走：长度本身被改
  且仍 plausible 时下一帧定位错位，后续帧逐帧
  校验失败 dropped，不会误收（帧校验和兜底），
  但可能多丢。FK 不重验（见机制）。并发写者
  下恢复不取锁，调用方须保证源静止。
- 未在 bear 真实图验证；真实 opencode.db 未碰，
  只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase160 35/35 ok（健康等价
  复制、目标已存在/src=dst、单段抢救、journal
  中间坏帧续抢、batch 原子回滚、keyed 帧与
  journal 建表、撕裂尾、垃圾尾、索引重建、截断
  快照、坏 magic/未来/空/header/缺失/不可写、
  源不动、产物 integrity 回 ok 且可 load）。
  修前编译红 + phase159 读数见复现节。
- phase19–159 基线 3637 逐个亲跑全过，含
  phase160 合计 3672 ok/0 fail（phase77 计时项
  首跑 worst_save 0.096s 抖动红、重跑 18/18，
  与本阶段改动无关）。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、legacy v1/v2 真文件
  recover（无真 fixture）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收恢复族
  第二件 salvage/recover API，无格式变化。恢复
  族余 export/dump、周期备份与独立 CLI 接线；
  候选尾巴余格式级段共享（DUCKDB8 级）、索引
  帧整帧重写、持久索引 payload 整帧解析与合并
  门槛项。

## 第一百六十一阶段（2026-12-25，export/dump API：SQL 文本导出与重导入）

选题理由：恢复族第三件。phase159 integrity_check
定位损坏、phase160 recover 抢救行之后，ococ 树内
仍无 SQL 风格导出（原型只在独立 CLI）：.duck 文件
不能导出成可重导入文本做备份/检查，也无从文本
重建库的入口。本阶段在 lib/duck_db.ml 暴露正式
dump/import API，对齐 sqlite3 .dump/.read 语义，
供独立 CLI 备份接线打底。无格式变更（DUCKDB7），
只合成数据，未碰真实 opencode.db。

### 复现（修前，合成数据）

新测试 test_duck_phase161 修前编译红：
Unbound value D.dump_file——dump/import 入口在
ococ 树内不存在（独立 CLI 原型
duck-standalone/recovery.ml 的 dump/import 只作
语义参考，未改其文件）。

### 机制（lib/duck_db.ml，无格式变更）

- 新增 dump_db / dump_file 与 dump_report，
  import_dump / import_dump_file 与 import_report。
  dump 形状同 sqlite .dump：PRAGMA
  foreign_keys=OFF; PRAGMA user_version=<schema
  版本>; BEGIN TRANSACTION; 逐表 CREATE TABLE
  "t" ("a","b"); 与 INSERT INTO "t" VALUES (...);
  （建表序/插入序），声明索引最后 CREATE INDEX
  "idx_t_a" ON "t"("a");，COMMIT; 收尾。duck 列
  无声明类型，CREATE TABLE 只列裸引号列名
  （sqlite 接受无类型列）。
- 类型保真：NULL、int64 十进制（含 min/max）、
  文本单引号包裹且引号双写；含控制字节的文本格
  （<0x20 除 tab/换行、0x7f，含 CR）整格写
  X'hex' blob 字面量、import 时还原为文本，
  dump 本身不含格数据的原始控制字节；换行/tab
  在引号内字面保留（同 sqlite quote()）；高字节
  （>=0x80）字面保留，格字节逐字保真不论是否
  合法 UTF-8。标识符双引号包裹、引号双写；标识
  符含控制字节、行宽与列数不符、声明索引指向
  未知列：诚实 Other_error，不发不可导入的 dump。
  零列表示 duck 形状（CREATE TABLE "t" (); +
  VALUES ();），sqlite 无对应形，往返保真并在
  代码注释标为诚实界。
- dump_file 走非迁移加载（load 分发去掉
  migrate_file）：源只读、逐字不动，任意格式/
  schema 版本照原样导出且 user_version 携带
  该版本；撕裂 journal 尾导出干净前缀
  （phase42）；损坏即 classified load 错误，
  不发半份 dump。dump 全文一串内存、表物化后
  导出，流式写出未做（见诚实界）。dump_db 是
  db-first 入口，已加 phase84 per-db 锁重绑定。
- import_dump 严格解析上述形状，容忍手写变体：
  小写关键字、-- 注释、多行 VALUES、INSERT
  列名单按名映射（缺列 NULL、未知/重复列报错）、
  CREATE TABLE/INDEX IF NOT EXISTS、无事务包裹
  的裸语句、BEGIN IMMEDIATE、小写 x'hex'。
  其余一律 classified Other_error 并报行号：
  未知语句/未知 PRAGMA/带类型列定义/INSERT
  OR .../实数字面量/重复建表/INSERT 未知表/
  列数不符/坏或奇数 hex/字符串未终止/BEGIN
  无 COMMIT（截断）/空 dump。db 全新构建、
  任一错误整份丢弃，不返回半成品、不造行；
  user_version 高于当前版 Unsupported_file，
  缺省为当前版。插入在 FK 挂起下进行
  （foreign_keys=OFF 契约：建表序可子表在父表
  前），行/格/表/列界走既有 classified 检查；
  索引在语句后按 dump 序施加。dump→import→
  dump 逐字一致。
- import_dump_file 把导入结果落为 DUCKDB7 新
  快照，目标必须不存在（同 recover：lstat 判定、
  唯一临时文件硬链接落地、中途出现拒覆盖）；
  dump 损坏/缺失不建目标，缺失 Io_error。

### 读数（合成 fixture）

- alpha（引号/换行/tab/控制字节/CR/NULL/空文本/
  int64 极值）+ 空表 + FK 子表 session_v2 建在
  父表 project 前，快照后 journal 追加 1 行：
  dump 报告 4 表/9 行/2 索引/字节数/user_version
  全对，形状逐项核（头尾、CREATE TABLE、引号
  双写、X'00011f7f80ff'、CR 格 hex、换行字面、
  NULL 与极值、空表无 INSERT、索引形），源
  逐字不动。
- import 后 dump 逐字一致、行与索引声明与原库
  等、控制格还原为文本；import_dump_file 产物
  integrity ok 且再 dump 逐字一致；目标已存在
  拒且不覆盖。
- 坏 dump 12 形（空/截断无 COMMIT/未知语句/
  INSERT 未知表/列数不符/坏 hex/奇数 hex/
  字符串未终止/重复建表/未知 PRAGMA/索引未知
  列/尾随垃圾）全 Other_error 不造行；未来
  user_version Unsupported_file；坏 dump 文件
  不建目标、缺失 dump Io_error；dump 缺失源
  Io_error、坏 magic 源 Corrupt_file 且源不动。
- 手写 dump（小写/注释/多行 VALUES/列名单缺列
  NULL/无 user_version）与小写 x'hex' + BEGIN
  IMMEDIATE 均导入正确；引号标识符与零列表
  往返逐字一致；2500 行跨段 + journal 行
  dump→import 文件→dump 逐字一致、源不动。

### 诚实界

- dump 全文内存一串、表全物化，大库导出的内存
  界同 materialize；未做流式 dump/import，独立
  CLI 接线时再议。import 同样整份文本读入、
  逐行插入（索引后建，无逐行索引维护）。
- 只认 duck dump 形状加上述手写变体：真 sqlite
  .dump 的带类型列定义、PRIMARY KEY/约束、
  sqlite_sequence、ANALYZE 行、实数/TRUE/FALSE
  字面量一律明确报错不猜——从 sqlite 文件迁移
  走既有 sqlite 读取路，不走文本 import。
  零列表与无类型列是 duck 形状，sqlite 侧
  零列表不可导入（见机制）。
- FK 不重验（foreign_keys=OFF 契约，同 sqlite
  .dump 恢复）；孤儿行照收，结构完整性由
  integrity_check_file 证明。并发写者下 dump
  不取文件锁，调用方须保证源静止（同
  integrity/recover 口径）。
- 未在 bear 真实图验证；真实 opencode.db 未碰，
  只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase161 41/41 ok（形状与报告、
  转义与 hex、空表、索引、源不动、往返逐字
  一致、import 文件与不覆盖、坏 dump 12 形与
  分类、手写变体、引号标识符/零列表、2500 行
  规模往返）。修前编译红见复现节。
- phase19–160 基线 3672 逐个亲跑全过，含
  phase161 合计 3713 ok/0 fail（phase77 计时项
  首跑 worst_save 抖动红、单独重跑 18/18，
  与本阶段改动无关；phase159/160 在最终代码
  上复跑 25/25、35/35）。显式 sqlite 子集
  10/10（OPENCODE_KV_BACKEND=sqlite，第十九
  阶段清单）。TMPDIR 钉工作区临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、legacy v1/v2 真文件
  dump（无真 fixture，非迁移加载路与 load
  同分发）；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收恢复族
  第三件 export/dump API，无格式变化。恢复族
  余周期备份与独立 CLI 接线（integrity/recover/
  dump/import 四入口已齐）；候选尾巴余格式级段
  共享（DUCKDB8 级）、索引帧整帧重写、持久索引
  payload 整帧解析与合并门槛项。

## 第一百六十二阶段（2026-12-25，backup API：在线一致性快照与 backup-rotate 轮转）

选题理由：恢复族第四件。phase159 integrity_check
定位损坏、phase160 recover 抢救行、phase161
dump/import 文本导出之后，ococ 树内仍无在线备份
入口（原型只在独立 CLI）：已 open 的库不能把含
未 save 状态的一致性快照落成可独立打开的 .duck
文件，也没有周期备份的轮转逻辑。本阶段在
lib/duck_db.ml 暴露正式 backup API，对齐 sqlite3
.backup / Online Backup 语义，供独立 CLI/daemon
接线打底。无格式变更（DUCKDB7），只合成数据，
未碰真实 opencode.db。

### 复现（修前，合成数据）

新测试 test_duck_phase162 修前编译红：
Unbound value D.backup_db——backup 入口在 ococ
树内不存在（独立原型 duck-standalone/recovery.ml
的 backup/backup-rotate 只作语义参照，未改其
文件）。

### 机制（lib/duck_db.ml，无格式变更）

- 新增 backup_db / backup_file 与 backup_report，
  backup_rotate 与 backup_rotate_report。
  backup_db 对已 open 的 db 取在线一致性快照：
  内存表已含未 save 的 journal op，快照含之；
  backup_file 对文件状态取快照，走非迁移加载
  （同 dump_file：源只读、逐字不动，任意格式/
  schema 版本照原样，撕裂 journal 尾备份干净
  前缀 phase42），产物一律 DUCKDB7 新快照、
  schema 版本原样携带。
- 快照是状态拷贝、不是重插入：表（建表序/列/
  行，含 FK 孤儿行与零列表）、声明索引、schema
  版本逐项搬进一个临时 db 值再落 snapshot，
  故插入路径今天拒收的行也照样备份（原型
  recovery.ml 是逐行重插入、FK 挂起，本实现
  更保真）。源 db 不被扰动：base 文件、journal
  与 base 绑定全不动（懒表仅在内存物化），
  备份后 save 仍追加回源路径、备份不沾后来的
  行。backup_db 是 db-first 入口，已加 phase84
  per-db 锁重绑定。
- 目标覆盖语义同 sqlite .backup：已有目标文件
  经唯一临时文件 + rename 原子覆盖（垃圾文件、
  别的有效库都换掉）；备份失败（源缺失/损坏/
  未来格式、目标不可写）时已有目标原地保留，
  不留半成品。目标即源文件本身（同路径、符号
  链接/硬链接别名、或 open db 的 base）诚实
  Other_error 拒绝，不冒充压实。错误走 phase71
  分类：源缺失/目标不可写（父目录缺失、目标
  是目录）Io_error，源损坏 Corrupt_file，未来
  格式 Unsupported_file，不抛裸异常。
- backup_rotate 是周期备份接口：时间戳命名
  <stem>-YYYYMMDD-HHMMSS-NNN.duck 落进目录
  （不存在则建；stem 为源 basename 去 .duck
  后缀，NNN 为同秒序号使名字序即创建序——
  原型首份无序号、同秒多份排序会错位，本实现
  恒带序号），保留最近 keep_n 份、删更旧的。
  只认本 API 的确切命名模式计数与删除，目录
  里外国文件永不触碰；备份失败时一份不删；
  keep_n<1 在建/删任何文件前 Other_error；
  目录路径是文件 Io_error。调度由外部触发
  （cron/定时器调本 API），duck 不起后台线程。
  报告含新快照路径/字节/表行数与被删文件名
  （最旧在前）；删旧失败时新快照已落地、报
  Io_error 并点名未删文件。

### 读数（合成 fixture）

- alpha（引号/控制字节/NULL/int64 极值）+ 空表
  + FK 子表 session_v2 建在父表 project 前，
  快照后 journal 追加 1 行、再加 1 行未 save：
  backup_db 报告 4 表/8 行/2 索引/字节数/
  schema 版本全对，产物 integrity_check 回 ok、
  独立 load 行与索引声明与源等、含未 save 行、
  dump 与备份时刻源 dump 逐字一致，源文件
  逐字不动；备份后源再 insert+save 落回源
  路径且备份不沾新行（base 未被改绑）。
- backup_file 报告 4 表/9 行/2 索引、源不动、
  产物 integrity ok；覆盖垃圾目标成功；
  源缺失 Io_error、源损坏 Corrupt_file、未来
  格式 Unsupported_file 三形已有目标 sentinel
  全保留；目标即源/符号链接别名/open db 的
  base 三形 Other_error 且源不动；目标父目录
  缺失与目标是目录均 Io_error、目录保留。
- 空库备份 0 表/0 行 integrity ok；零列表 +
  FK 孤儿行备份后 load 逐行等；2500 行跨段 +
  journal 行备份 2501 行 integrity ok。
- rotate：目录不存在自动建、首份报告与
  integrity 对；连转 4 次 keep_n=2 后只剩最新
  2 份、被删清单逐次对、幸存两份内容为最新
  两态（同秒连转靠 NNN 排序）；外国文件
  （同前缀非模式名与 notes.txt）不计数不删；
  命名时间戳形状核；keep_n=0 Other_error 且
  不删；源损坏 Corrupt_file 且已有备份全保留；
  目录路径是文件 Io_error。

### 诚实界

- 快照全物化（表行全进内存再落盘），大库备份
  的内存界同 dump/materialize；未做流式页拷
  备份，独立 CLI 接线时再议。backup_db 的一致
  性只对本 db 值（per-db 锁内）；并发写者下
  backup_file 不取文件锁，调用方须保证源静止
  （同 integrity/recover/dump 口径）。
- rotate 用本地时钟命名、调度在外部；时钟回拨
  时名字序可能与创建序不一致，保留策略按
  名字序执行。删旧失败不回滚新快照（报告
  点名），不假装轮转全成。
- 未在 bear 真实图验证；真实 opencode.db 未碰，
  只合成数据；不声称 lion 合并门槛满足。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase162 29/29 ok（报告与
  未 save 行、源不动与不改绑、backup_file、
  覆盖语义、失败保目标、源即目标三形、目标
  不可写、空库、零列/FK 孤儿、2500 行规模、
  rotate 建目录/保留删旧/外国文件/命名/
  keep_n 界/失败不删）。修前编译红见复现节。
- phase19–161 基线 3713 逐个亲跑全过，含
  phase162 合计 3742 ok/0 fail（无 N/N 汇总行
  的 13 个早期测试按 ok 行计数复核，rc 全 0）。
  显式 sqlite 子集 10/10（OPENCODE_KV_BACKEND=
  sqlite，第十九阶段清单）。TMPDIR 钉工作区
  临时目录并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、legacy v1/v2 真文件
  备份（无真 fixture，非迁移加载路与 load
  同分发）；不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；本阶段收恢复族
  第四件 backup/backup-rotate API，无格式
  变化。恢复族五入口（integrity/recover/dump/
  import/backup）已齐，余独立 CLI 接线；
  候选尾巴余格式级段共享（DUCKDB8 级）、
  索引帧整帧重写、持久索引 payload 整帧解析
  与合并门槛项。

## 第一百六十三阶段（2026-12-25，vacuum/checkpoint API）

恢复族收官件：vacuum/checkpoint API，对齐 sqlite
VACUUM 与 PRAGMA wal_checkpoint，供独立 CLI/daemon
用。append journal 即 duck 的 WAL（同文件快照后
帧）。无格式变化（DUCKDB7），旧形状/消息/sqlite
路径逐字不变。

### 复现（修前）

- 无 vacuum/checkpoint 入口：journal 只能靠
  save/compact 副作用折叠，无回收空间读数，
  无 checkpoint 模式语义。新测试修前编译红
  （Unbound value vacuum_db）。
- 顺带暴露 phase162 backup-rotate 同秒 bug：
  轮转删掉 -000 后同秒新快照复用 -000 名，
  名字序最旧、保留 pass 把刚建的快照删掉
  （phase162 测试本轮亲跑复现 FAIL）。修法：
  序号从本 stamp 已有最大序号 +1 起，不复用。

### 机制

- vacuum_db/vacuum_file：强制快照重写（journal
  折叠、未 save 行包含同 backup 口径、死空间
  回收），报告 before/after 字节、回收字节、
  折叠 journal 帧/字节、表/行/索引计数。旧格式
  基保留 .bak-fmt 回滚副本，失败原文件不动；
  torn tail 折叠时丢弃、干净前缀保留（phase42）；
  损坏/未来格式分类拒绝且文件逐字不动。
- checkpoint_db/checkpoint_file 四模式映射：
  Passive 仅 compaction 已到期（软界）或 torn
  tail 待重写时折叠，否则 no-op 文件逐字不动；
  Full 折叠一切待折 journal（盘上帧/未 save/
  torn），干净文件 no-op；Restart 干净也强制
  新快照、journal 归零；Truncate 同 Restart 且
  文件恰止于快照大小。报告含 sqlite
  (busy, log, checkpointed) 形
  （checkpoint_report_to_row，busy 恒 0 单写者）。
- checkpoint_mode_of_string 解析 CLI 名（大小写
  不敏感，空串/wal = Passive 即 PRAGMA 默认），
  未知模式 Other_error。vacuum_db/checkpoint_db
  db-first 入 per-db 锁包装。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase163 28/28 ok（vacuum
  报告/回收/无 journal/integrity ok/dump 逐字
  不变、二次 vacuum 近零回收、未 save 行、
  vacuum_file、四模式语义与 no-op 逐字不动、
  restart/truncate 强制重写 inode 变、模式名
  往返与未知拒绝、torn tail、缺失/损坏/未来
  分类不动、空库）。phase162 rotate 连跑 3 次
  29/29（同秒 bug 修后）。
- phase19–162 基线 3742 逐个亲跑全过，含
  phase163 合计 3770 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、legacy v1/v2 真文件
  vacuum（无真 fixture）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；恢复族六入口
  （integrity/recover/dump/import/backup/
  vacuum+checkpoint）已齐，余独立 CLI 接线；
  候选尾巴余格式级段共享（DUCKDB8 级）、
  索引帧整帧重写、持久索引 payload 整帧解析
  与合并门槛项。

## 第一百六十四阶段（2026-12-25，pragma API：sqlite PRAGMA 面对齐）

pragma 映射 API，对齐 sqlite PRAGMA 面，供独立
CLI/daemon 用。`pragma db name arg` 返回 sqlite 形
单列行（pragma_value list，无行处与 sqlite 同为空）；
`pragma_file` 为文件态形。无格式版本变化（DUCKDB7）；
user_version 非零时 header 帧多一个可选 u32，未设过
的文件与旧文件逐字相同，旧读者对长 header 诚实拒绝
（trailing bytes），不误读。

### 复现（修前）

- 无 pragma 入口：page_count/journal_mode/
  synchronous/busy_timeout/foreign_keys/
  user_version 均无从询问或设置；dump 还把
  user_version 与内部 schema_version 混为一谈。
  新测试修前编译红（Unbound value D.pragma）。

### 机制（真值映射，口径写明）

- page_size=256（DUCKDB7 段 chunk 粒度，格式常量，
  写异值 unsupported）；page_count=ceil((基文件字节
  +待落 journal 字节)/256)，新库 0；freelist_count
  =vacuum/checkpoint 可回收页（快照后 journal 尾
  +torn 尾），无快照内 freelist，vacuum 后 0。
- journal_mode="append"（同文件快照后帧的真实模式，
  非 sqlite WAL，不冒充；写 wal 等 unsupported）；
  synchronous=2 FULL（每次 save fsync 文件，快照
  重写 fsync+rename+fsync 目录；写 NORMAL/OFF/
  EXTRA 拒绝，不静默降档也不冒充）。
- busy_timeout 连接态，默认 -1 无限等（历史行为，
  sqlite 默认 0 为已知差异）；设非负真限 per-db
  锁等待，超时抛 Lock_timeout 分类。foreign_keys
  连接态，默认 ON（phase24 原始行层强制，sqlite
  默认 OFF 为已知差异）；OFF 真暂停父检查/cascade/
  SET NULL 至再 ON。wal_autocheckpoint=journal
  自动压实帧界，写 N>=1 真移界，0 拒绝。
- user_version 独立应用计数（0..2^31-1），header
  可选 u32 持久化，设后下次 save 强制快照重写
  （journal append 带不了 header 变更）；与
  schema_version（只读）分离。dump 未设时逐字同
  phase161 形（user_version 带 schema），设过则
  schema_version+user_version 双行，import 按
  schema_version 行分辨新旧形，旧形未来值仍
  Unsupported_file。backup 搬运 user_version。
- integrity_check=phase159 文件走查+内存 FK 孤儿
  扫描（sqlite 同查 FK），可选整数限行；
  quick_check=浅走（header/目录/journal 帧校验和，
  不验段/索引载荷、不扫 FK，仿 sqlite 子集）；
  foreign_key_check=孤儿扫描单行每孤儿，可选表名
  过滤。pragma_file 的 integrity/quick 直走文件
  （损坏报行不先失败于 load），user_version 写
  持久化，连接态写拒绝（须 db 句柄）。
- 已知 sqlite pragma 无对应项（cache_size、
  mmap_size、application_id、encoding、
  auto_vacuum 等约五十名）诚实返回 unsupported
  Other_error，不给假值（与 sqlite 会作答的差异
  写明）；未知 pragma 名返回空行，与 sqlite 同。
  名大小写不敏感、容 main. 前缀与首尾空白。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase164 71/71 ok（默认值、未知
  空行 vs 已知 unsupported、只读/固定策略写拒绝、
  page_count 与文件大小逐式一致且 append 后增长、
  freelist append 后 >0/vacuum 后 0、user_version
  写后重开仍在/dump-import 往返/schema 不受扰、
  pragma_file 持久化与连接写拒绝、foreign_keys
  OFF 孤儿可入/ON 再拒/cascade、foreign_key_check
  定位、integrity 报 FK 而 quick 跳过、busy_timeout
  超时 Lock_timeout 与宽限等待成功、
  wal_autocheckpoint 真移界、段损坏 integrity
  定位而 quick 跳过、journal 帧损坏两者都报）。
- phase19–163 基线 3770 逐个亲跑全过，含
  phase164 合计 3841 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、sqlite_file 导出头
  user_version 字段未映射（导出仍 0）、legacy
  v1/v2 真文件 pragma（无真 fixture）；不声称
  lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；恢复族六入口与
  pragma 面已齐，余独立 CLI 接线；候选尾巴余
  格式级段共享（DUCKDB8 级）、索引帧整帧重写、
  持久索引 payload 整帧解析与合并门槛项。

## 第一百六十五阶段（2026-12-25，ATTACH/DETACH API：多库挂载与限定名）

### 缺口（盘点结论）

- 此前无 ATTACH 基础：grep 代码与本文档，attach
  命中全是 session/ACP 语义，duck 句柄只知一个
  文件，无 schema 限定名、无 detach。新测试修前
  编译红（Unbound value D.attached_databases）。

### 机制（sqlite 语义对齐，口径写明）

- attach_db/attach_db_classified（~name ~path
  ?read_only）把 .duck 文件挂为命名 schema，
  attached_databases 列挂载（名/路径/只读）；
  create/insert/delete/select 的 _qualified 形
  以 schema.table 读写挂载库，无限定与 main.table
  仍主库。schema 名大小写不敏感；main/temp 已占、
  重复挂载报 sqlite 形 "database <name> is
  already in use"，detach 未挂载报 "no such
  database: <name>"，detach main/temp 拒绝，
  同挂上限 10（SQLITE_MAX_ATTACHED 默认）。
- 挂载缺失文件按 sqlite ATTACH 新建空 duck 库；
  read_only 挂载缺失文件为 Io_error 且一切限定
  写报 "attempt to write a readonly database"；
  损坏/未来格式透传 phase71 分类
  （Corrupt_file/Unsupported_file），缺目录与
  目录路径为 Io_error；失败挂载不留 schema。
  同一文件不得二次挂载（含主库自身文件，
  realpath 比对）——两活句柄同 journal 一文件
  会互坏，此处严于 sqlite 并明记。
- 限定写 journal 在挂载句柄内，detach_db 先
  flush 落盘再卸载（flush 失败保持挂载），
  save_schema 显式 flush 不卸载；主库 save 不写
  挂载文件。detach 后限定读写一律 "no such
  schema: <name>" 拒绝。无跨 schema 原子事务，
  FK 检查只看所属 schema；表名含点者限定形
  不可达（首点切分），无限定形仍可达主库。
  挂载是连接态，不持久化（同 sqlite）。
  PRAGMA database_list 三列形与 pragma 单列
  返回不合，仍诚实 unsupported，attached_databases
  为对应面。db-first 入口全入 per-db 锁包装。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase165 49/49 ok（挂载前后
  限定访问、aux/main 同名表隔离、大小写不敏感、
  限定建表/插入/删除、重复/main/temp/空名/带点
  拒绝、同文件二次挂载与挂主库文件拒绝、detach
  flush 后独立 load 见行、detach 后拒绝、重挂、
  缺失文件新建与只读缺失 Io_error、缺目录/
  损坏/未来格式/目录分类、只读读写分界、
  save_schema flush、双 schema 并存、10 上限与
  第 11 拒绝、字符串包装）。
- phase19–164 基线 3841 逐个亲跑全过，含
  phase165 合计 3890 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、跨 schema 事务/FK
  （诚实不做，见机制）、legacy v1/v2 真文件
  attach（无真 fixture）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；恢复族六入口、
  pragma 面与 ATTACH/DETACH 已齐，独立 CLI 接线已齐；候选尾巴余格式级段共享（DUCKDB8 级）、
  索引帧整帧重写、持久索引 payload 整帧解析
  与合并门槛项。

## 第一百六十六阶段（2026-12-25，SAVEPOINT/RELEASE/ROLLBACK TO API：嵌套保存点与事务）

### 缺口（盘点结论）

- 此前无显式 transaction/savepoint API：grep
  begin/commit/rollback/savepoint 无入口，写操作
  内存态 + pending journal，save/persist 显式落盘。
  新测试修前编译红（Unbound value
  D.in_transaction）。

### 机制（sqlite 语义对齐，口径写明）

- savepoint/rollback_to/release（classified +
  字符串包装双子）+ in_transaction/savepoint_names
  观察口。savepoint 嵌套压栈、最外层开启事务；
  rollback_to 回滚到最近同名保存点并保留其本身
  与外层（可重复回滚）、其后内层作废；release
  释放最近同名者及其后内层、释放最外层结束
  事务。同名遮蔽与大小写不敏感同 sqlite（本机
  sqlite3 实测 Foo/foo 同名、rollback FOO 命中
  内层）；未知名字报 sqlite 形 "no such
  savepoint: <name>"（Other_error），空名拒绝。
- 快照覆盖全部可变主库状态：表记录（行、懒加载
  snap+overlay、列）、声明索引及缓存、schema/
  user_version、pending journal（ops/字节/overflow
  标志）、per-table mutation 计数；kv 与 FTS 影子
  表是普通表随快照，session_message 索引缓存回滚
  时丢弃重建。change feed 不回绕：回滚撤销
  feed 可见写时 seq 单调递增并作废保留窗，
  changes_since 旧水位报 Error 令 FTS 消费者
  重建，不留已回滚行。表/索引记录复制、行表
  共享不可变结构、overlay 与索引缓存 hashtbl
  复制隔离；恢复再复制一份，故同一保存点可
  反复回滚。journal 随快照截断，后续 save 的
  append 不重放已回滚写（测试钉死落盘结果）。
- persist 交互口径（本库 save 显式、与 sqlite
  不同，明记）：保存点活跃期间主库文件写者
  save/compact/vacuum/checkpoint/backup（及
  save_schema 的 main 形）一律 Other_error 拒绝，
  事务中途不落盘、回滚不需反写文件、基文件
  偏移不移动；release 最外层只结束内存事务、
  不落盘（sqlite RELEASE 即 commit，此处偏离），
  耐久仍靠显式 save，释放后 save 恢复合法。
  事务中崩溃丢事务同 sqlite；release 后 save 前
  崩溃同一切未 save 写。
- attach 作用域主库 only：挂载库不快照、限定写
  不回滚，save_schema/detach 在主保存点期间仍
  flush 挂载文件（sqlite 把事务内 ATTACH 随
  回滚撤销，此处 attach/detach 属连接态不入
  保存点作用域，同 fk/busy_timeout 连接态不
  回滚），测试钉死。db-first 入口全入 per-db
  锁包装，with_lock 内重入可用。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase166 59/59 ok（未知/空名
  拒绝与 sqlite 形错误、基本回滚可重复、嵌套/
  内层 release 合并/外层回滚、release 外层连带
  内层、rollback 丢弃内层、同名遮蔽恢复、大小写
  不敏感、建表/删行/kv/建索引/user_version
  回滚、索引查找与懒表 overlay 删除回滚、保存点
  期间五写者拒绝且文件不动、内层 release 后仍
  拒绝、最外层 release 不落盘而显式 save 落盘、
  pending journal 精确恢复、change feed 作废
  重建与无变化水位有效、attach 主库 only 与
  save_schema 中途 flush、with_lock 重入）。
- phase19–165 基线 3890 逐个亲跑全过，含
  phase166 合计 3949 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、journal overflow
  （16MiB）态回滚（代码恢复标志、无合成触发）、
  BEGIN/COMMIT/ROLLBACK 全事务入口（最外层
  savepoint 等价、未另设）、legacy v1/v2 真文件
  savepoint（无真 fixture）；不声称 lion 合并
  门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；恢复族六入口、
  pragma 面、ATTACH/DETACH 与 SAVEPOINT 事务
  已齐，余独立 CLI 接线；候选尾巴余格式级段
  共享（DUCKDB8 级）、索引帧整帧重写、持久索引
  payload 整帧解析与合并门槛项。

## 第一百六十七阶段（2026-12-25，ANALYZE/EXPLAIN QUERY PLAN API：索引统计与查询计划）

### 缺口（盘点结论）

- 此前无统计/计划面：duck_db.ml grep
  explain/analyze/stat 无入口，lookup_by 有声明
  索引走索引、无则全表扫，调用方无从得知走哪条
  路、预计多少行，也无分布统计收集。新测试修前
  编译红（Unbound record field D.plan_detail）。

### 机制（sqlite 语义对齐，口径写明）

- analyze db ?table ()：逐声明索引收集行数、
  非 NULL distinct 值数、NULL 数、每值平均行数，
  写入 sqlite_stat1 表（tbl/idx/stat 三列，同
  sqlite 的 ANALYZE 落点；stat 串为本实现
  「rows distinct nulls」，sqlite 为 nRow avgEq…
  形状不同、落点相同），随普通 journal/快照
  持久化、进 dump、随 savepoint 回滚。分析会
  物化被扫表（sqlite ANALYZE 同样全扫）。
  drop_stats 对应 sqlite 的 ANALYZE sqlite_schema
  （清统计、留表）。
- explain_query_plan db table ?column ?key ()：
  按 lookup_by 实际路径答 sqlite EXPLAIN QUERY
  PLAN 词汇：无列或列无声明索引为 SCAN（无索引
  时 detail 明说 filter 在扫后），有索引为
  SEARCH … USING INDEX idx_<表>_<列>（列=?）。
  行数估计只在统计新鲜（分析时行数仍等于当前
  行数）时用每值平均行数向上取整；无统计或
  统计过期（分析后增删行）估计全表且 detail
  明说 run ANALYZE，不编造选择率。未知表/列
  拒绝形同 sqlite（no such table/column）。
- 诚实界：新鲜度按行数判定，分析后同行数
  update 不检出（sqlite 同类过期：planner 信
  sqlite_stat1 至下次 ANALYZE）；统计只覆盖
  声明索引列，无 stat4 式直方图、无多列索引
  统计、无自动 ANALYZE（sqlite_stat1 存在时
  sqlite 亦不自动刷新）；计划只描述单表
  lookup_by 路径，不含 JOIN/排序计划（本层
  无 SQL 查询面）。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2）。
- 新增 test_duck_phase167 32/32 ok（分析前无
  统计与诚实计划、无列 SCAN、无索引 SCAN 明说、
  有索引无统计 SEARCH 估计全表、未知表/列/分析
  目标 sqlite 形拒绝、grp/id 统计值、sqlite_stat1
  落表、新鲜统计驱动估计、唯一索引估 1 行、
  save/load 持久化与载后新鲜、插入/删除使统计
  过期、单表重分析刷新、空表零行、无索引表
  无统计、NULL 计数与 distinct 排除 NULL、
  drop_stats、字符串双子、savepoint 回滚
  analyze、with_lock 重入）。
- phase19–166 基线 3949 逐个亲跑全过，含
  phase167 合计 3981 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、同行数 update 过期
  检出、stat4 直方图与多列统计；不声称 lion
  合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；恢复族六入口、
  pragma 面、ATTACH/DETACH、SAVEPOINT 事务与
  ANALYZE/EXPLAIN 已齐，余独立 CLI 接线；候选
  尾巴余格式级段共享（DUCKDB8 级）、索引帧
  整帧重写、持久索引 payload 整帧解析与合并
  门槛项。

## 第一百六十八阶段（2026-12-25，REINDEX API：索引重建与损坏帧修复）

### 缺口（盘点结论）

- 此前无 REINDEX 面：duck_db.ml grep reindex 无
  入口，持久索引帧损坏后 lookup_by 报 corrupt，
  修复只有 phase160 salvage/recover 到新文件。
  新测试修前编译红（Unbound value
  D.reindex_classified）。

### 机制（sqlite 语义对齐，口径写明）

- reindex db ?name ()（classified + 字符串双子，
  报告含重建索引名表与条目总数）：无参重建全部
  声明索引，表名重建该表全部索引，索引名
  idx_<表>_<列>（phase167 命名）重建单个；名字
  大小写不敏感同 sqlite，索引名优先于同名表
  （sqlite schema 命名空间不许重名、本库允许，
  明记）；未知/空名报 sqlite 原形 "unable to
  identify the object to be reindexed"
  （Other_error，本机 sqlite3 实测）；无索引表与
  空库重建为空报告同 sqlite。collation 形
  （REINDEX nocase）诚实不支持：duck 索引不带
  collation，无可选项，按未知名字拒绝。
- 重建单索引：丢持久索引帧指针、sorted 描述符
  与内存缓存，整表重扫（懒表段扫描、overlay
  对账，即 index_cache 构建去掉持久帧来源）计数
  条目；重建缓存计数后即丢弃，不为每个索引常驻
  全量 hash，下次 lookup 从段重建。任一目标表
  扫描失败（表段损坏等）全目标旧帧指针/描述符/
  缓存一并恢复、classified 错误透传，失败
  REINDEX 不改状态同 sqlite 事务回滚。
- 损坏修复落盘：reindex_dirty 标记（仿
  user_version_dirty）使下次 save 强制重写快照
  写新鲜索引帧，而非 journal append 越过损坏帧；
  快照写者全复用判定本就拒绝无持久帧索引的表，
  新鲜帧由行重建。标记随 savepoint 捕获/恢复，
  回滚 reindex 不留强制重写。无格式变更，旧
  形状/消息/sqlite 路径不变。
- ANALYZE 统计不动：同 sqlite REINDEX 不碰
  sqlite_stat1，数据未变、新鲜统计重建后仍新鲜
  （测试钉死估计不变）。作用域主库 only 同
  ANALYZE，挂载 schema 不经主句柄重建；声明
  索引永不 unique，sqlite REINDEX 的唯一冲突
  失败无对应面。

### 测试

- lib + bin 构建 rc=0（4.14.1，-j 2，含
  pty_daemon）。
- 新增 test_duck_phase168 33/33 ok（未知/空名
  sqlite 形拒绝、单索引/表/全库三形与条目计数、
  大小写不敏感、无索引表与空库空报告、NULL 与
  重复键全重建、统计不动且仍新鲜、健康
  save/load 与 overlay 行重建后 lookup 一致、
  损坏持久索引帧 lookup 红→未知/兄弟索引重建
  不修复→表重建修复且 lookup 与健康时逐行一致、
  普通 save 落盘修复后 reload 与 integrity ok、
  savepoint 回滚 reindex 后 lookup 与 save 健康、
  with_lock 重入）。
- phase19–167 基线 3981 逐个亲跑全过，含
  phase168 合计 4014 ok/0 fail。显式 sqlite
  子集 10/10（OPENCODE_KV_BACKEND=sqlite，
  第十九阶段清单）。TMPDIR 钉工作区临时目录
  并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、表段损坏时 reindex
  失败恢复（代码恢复旧状态、无合成触发）、
  legacy v1/v2 真文件 reindex（无真 fixture）；
  不声称 lion 合并门槛满足。

### 还剩什么才能彻底删 sqlite 依赖

- 同第一百三十六阶段清单不变；恢复族六入口、
  pragma 面、ATTACH/DETACH、SAVEPOINT 事务、
  ANALYZE/EXPLAIN 与 REINDEX 已齐，余独立 CLI
  接线；候选尾巴余格式级段共享（DUCKDB8 级）、
  索引帧整帧重写、持久索引 payload 整帧解析
  与合并门槛项。

## 第一百七十二阶段（2026-12-25，删 sqlite 回退第二刀：probe spawn 点）

盘点四类 spawn 实况：(1) 主后端子进程
Sqlite_store execvp，仅显式 --db sqlite；
(2) pre-open probe，Store_wiring.probe 在显式
sqlite 开库前 spawn sqlite3 -readonly 查表与
migration journal（duck 路径早已跳过）；
(3) v1/next 外部源，经 open_store 打开源文件，
即第 1 类子进程；(4) Zed 轮询，仓内无 sqlite
spawn（acp 只有 zed: 链接处理）。本阶段删
第 2 类：probe 改走原生只读读者 Sqlite_file
（with_tables 单次装载、WAL 重放），表过滤
（排除 sqlite_% 与下划线前缀）与 migration
completed id 语义同旧 SQL；migration 无 id
列、损坏文件统一报 cannot read database:
<path> (<原因>)，不再有 cannot execute。
显式 sqlite 开库的预检从此不依赖 sqlite3
二进制（主子进程仍在，待后续刀）。修前复现：
新测试对旧 probe ~sqlite3 签名编译红，且
foreign 库 + 不存在的 sqlite3 路径旧路径报
cannot execute、新路径达 Database_not_empty。
- 新增 test_duck_phase172 10/10 ok（migration+
  session+foreign+_hidden 过滤与 completed、
  无 migration、缺失/空/:memory:、损坏文件
  cannot-read 且无 cannot-execute、migration
  无 id 列拒绝、foreign 库 bogus sqlite3 路径
  达 Database_not_empty）；sqlite fixture 由
  phase54 原生写者生成，全程无 sqlite3 CLI。
- phase19–171 基线 4080 逐个亲跑全过，含
  phase172 合计 4090 ok/0 fail。显式 sqlite
  子集 10/10。触及的 test_store_wiring /
  test_migrations 按 test/dune 钉
  OPENCODE_KV_BACKEND=sqlite 跑 rc=0。
  lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon）。TMPDIR 钉工作区并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、WAL 未 checkpoint
  的真实库 probe（原生读者重放为既有面、
  本阶段合成 fixture 未造 WAL）；主后端子
  进程与 v1/next 源 spawn、Windows/Android
  捆绑 sqlite3 仍在，待后续逐刀；不声称
  lion 合并门槛满足。

## 第一百七十三阶段（2026-12-25，删 sqlite 回退第三刀：v1/next 外部源 spawn 点）

v1 legacy 源（duck 下主文件 session/message/part/
project/migration_v1_api_message）与 opencode-next.db
源（project/session/session_message，此前强制 sqlite
后端经 open_store spawn 子进程）改走原生只读读者
Sqlite_file（WAL 重放）：源文件装载为渲染快照
（全表 schema + 迁移所需表文本行，值渲染同旧
CAST AS TEXT，NULL 保持 None），按 path+文件/-wal
size/mtime 缓存；table_exists/table_columns/计数/
游标/逐 session 读在 duck 下走快照，显式 sqlite
主路径 SQL 不变，next 源两后端均原生。缺表/缺列
报 no such table/column 同旧 SQL；损坏源统一
cannot read database: <path> (<原因>)，不再有
cannot execute；next 缺 nullable 列 NULL 投影、
Fallback 列替代、session id DESC、session_message
seq 序语义不变；不兼容 next 跳过警告不变，源
文件不写、next 旁不落 .duck。修前复现：合成
fixture（原生写者生成两源）+ bogus sqlite3 路径
开主 store，status/run 报 cannot execute、14 红。
- 新增 test_duck_phase173 17/17 ok（bogus sqlite3
  下 status required→run completed→status
  completed、两源 digest 不变、next 旁无 .duck、
  ses_1/proj_1、ses_3 api 恢复、ses_next/
  proj_next 导入、三处消息计数、重跑无重复、
  损坏 next cannot-read 且无 cannot-execute、
  不兼容 next 跳过警告且 legacy 完成）；全程
  无 sqlite3 CLI。
- phase19–172 基线 4090 逐个亲跑全过，含
  phase173 合计 4107 ok/0 fail。显式 sqlite
  子集 10/10。触及的 test_v1mig 按
  OPENCODE_KV_BACKEND=sqlite 跑 rc=0。
  lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon）。TMPDIR 钉工作区并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、WAL 未 checkpoint 的
  真实 v1/next 源（原生读者重放为既有面、本
  阶段合成 fixture 未造 WAL）、大源快照内存
  （所需表整表渲染驻留）；主后端子进程
  （显式 --db sqlite）与 Windows/Android 捆绑
  sqlite3 仍在，待后续逐刀；不声称 lion 合并
  门槛满足。

## 第一百七十四阶段（2026-12-25，删 sqlite 回退第四刀：Windows/Android 捆绑 sqlite3）

全仓盘点（排除 _build/.git）实况：捆绑 sqlite3
二进制本就不存在，无可删条目——release/build.sh
12 个 linux/darwin/windows 目标的 stage 只放
opencode[.exe] + sqrequest[.exe]（+ web/），
package.json bin 与 windows zip 成员同此二者；
Android 无目标、无打包（lib/release.ml
all_build_targets 12 个、win32 在列、无
android）；release/install.sh 只搬 opencode 与
sqrequest、全文无 sqlite；Deps 的 sqlite3 条目
phase170 已删。打包相邻的唯一 sqlite3 引用是
CI .github/workflows/test.yml 的 apt 安装，喂
显式 --db sqlite 测试子集（保留，非捆绑）；
显式 --db sqlite 主子进程、原生导入读者、测试
fixture、docs 历史均保留不动。本阶段把「无
捆绑」钉死并加守卫：build.sh 打包前 find stage，
sqlite3/sqlite3.exe 一旦落入 stage（web 捆绑、
误 cp）即报错 exit 1，不再静默出货。修前复现：
新测试 14/16，2 红为守卫缺失，其余绿即无捆绑
证据；合成 stage 手验守卫 find：干净 stage 空、
塞 sqlite3.exe 即命中。
- 新增 test_duck_phase174 16/16 ok（build.sh
  sqlite3 提及仅守卫行、守卫拒 sqlite3 与
  .exe、stage/package.json/zip 只二二进制、
  windows 目标在列无 android、--list-targets
  真跑 12 行、install.sh 无 sqlite 只搬二者、
  CI sqlite3 仅 apt fixture 行无 windows/
  android job、windows binary_package_json
  bin=opencode.exe 无 sqlite、all_build_targets
  12 无 android、deps 无 sqlite3）。
- phase19–173 基线 4107 逐个亲跑全过，含
  phase174 合计 4123 ok/0 fail。显式 sqlite
  子集 10/10。lib+bin 构建 rc=0（4.14.1 -j2，
  含 pty_daemon）。TMPDIR 钉工作区并清理。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、Windows 真机打包
  （本机 linux，只验脚本与清单；守卫 find 为
  POSIX 形、Git Bash/MSYS 下未真跑）、Android
  真机（无目标可验）；主后端子进程（显式
  --db sqlite）仍在，待后续刀；不声称 lion
  合并门槛满足。

## 第一百七十五阶段（2026-12-25，删 sqlite 回退第五刀：主后端子进程）

主后端子进程删除：Sqlite_store 的 fork/execvp
sqlite3 spawn、run_script 请求/响应协议、connect
schema bootstrap 全删（9562→约 9200 行，子进程
字段 pid/fds/counter/lazy_pending/bootstrapped 一并
删）；raw SQL exec/query/ensure_open 明确报
backend removed 类错误（sqlite backend removed:
raw SQL exec/query is no longer available; use duck
(default)…stock opencode.db imported read-only）。
--db sqlite（extract_db_arg）与
OPENCODE_KV_BACKEND=sqlite（Duck_backend.env_error，
Cli.run 启动与 Sqlite_store.open_store 两处）明确
报错指引 duck（默认，存量 opencode.db 自动只读
导入）；--db duck 与缺省不变，help/completion/
校验只剩 duck。设计选 enabled 恒真：内部 Sqlite
枚举保留仅供既有调用方编译，set_backend
(Some Sqlite) 不再隐藏 duck 行、不再隔离；域
store 的 sqlite else SQL 路径成死代码待后续刀删，
其 exec 调用只会拿到 removed 错误。连带收口：
Session_search.ensure duck 守卫（Ready/Done，
build_all 原已 no-op）；Store_wiring 全 duck 分支
（含 :memory:，bootstrapped 按 duck 文件不存在，
legacy journal 经原生 probe 合并 unknown id，
foreign 文件作 legacy 源导入 0 行正常打开）；
Migrations.apply 改 no-op Ok []（duck schema
current by construction，78 注册表保留，legacy
文件只读导入不原地升级）。保留评估：原生导入
读者 Sqlite_file.with_tables（stock/v1/next/probe）
保留；导出写者 Sqlite_file.write_sqlite_file
保留——它是 duck->sqlite 文件互操作（导出给
外部 sqlite 工具/回滚留档），不是回退后端，
不 spawn、不读回主路径。修前复现：新测试对旧
代码 8/21（--db sqlite 被接受、env/开关关 duck、
bogus sqlite3 开库失败、exec 非 removed、源码
含 fork/execvp 等 13 红），改后 21/21。
- 新增 test_duck_phase175 21/21 ok（extract
  sqlite/=sqlite 拒、duck/缺省/bogus、env 与开关
  不关 duck、bogus sqlite3 路径开库、exec/query
  removed、开关下 kv duck 往返、无 sqlite 文件
  有 .duck、导出写者写 stock、自动只读导入且
  digest 不变、源码无 fork/execvp）。
- phase19–174 基线 4123 逐个亲跑全过、计数不变，
  含 phase175 合计 4144/4144 ok/0 fail。受影响
  26 阶段改新语义保计数：FTS 差分（20/22/61/70）
  与导入/导出差分（64–69/75/76/78–81/121/135）
  的 legacy fixture 改 test-only 系统 sqlite3 CLI
  播种（lib 无子进程，播种后重开走原生导入）；
  26/27/73/117/123/124/170/172 开关/隔离检查改
  duck 可见语义。显式 sqlite 子集 10/10 rc=0
  新语义（test/dune 去 env 钉；raw 行检查读 duck
  表、legacy 文件 fixture 播种导入；test_migrations
  assert 点 55→34，删 migration body 回放/drizzle
  播种/blob chain 升级断言，registry/credentials/
  media/apply no-op/old 导入保留，其余 9 个计数
  基本不变）。lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon）；CLI 烟测 --db sqlite rc=1、
  env sqlite rc=1、--db duck --help rc=0。
  TMPDIR 钉工作区并清理，_build-sq 未提交。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、域 store 死 else SQL
  路径删除（后续刀）、test_persistver 等主测试
  集全量（本阶段只跑 phase19–175+子集+lib/bin）、
  Windows 真机；不声称 lion 合并门槛满足。

## 第一百七十六阶段（2026-12-25，删 sqlite 回退第六刀：域 store 死 else SQL）

phase175 后 Duck_backend.enabled () 恒真，本阶段
删全部不可达 sqlite else 分支：26 个 lib 文件
（20 域 store/kv/account_state/permission_saved/
event_sequence/machine_link + migrations、
session_search、v1_migration、sqlite_store、
server_gap、cli_wire）共 250 处 enabled 提及
（if-true 213、if-false 26、if-false-unit 2、
bool 化简 5、guard-true 2、duck_enabled 别名
2）经 compiler-libs AST transform 机械删除
（取 duck 分支原文、注释保留、布尔化简
A&&enabled→A、not enabled||A→A 等），行为
不变。连带：machine_link persist SQL 回退与
duck_persist bool、server_gap 未用 exec_db/
exec_db_result/sql_*_opt、6 域文件 exec_ok 与
blob_family SQL builder/query helper 删除；
Duck_backend.backend 删 Sqlite 构造子（只剩
Duck）、enabled() 本身删除，kv backend 别名
同步；67 个 phase 测试的 set_backend
(Some Sqlite) 改 (Some Duck)（phase175 起语义
已同）、phase72/73/74 裸 Sqlite 传参改 Duck、
phase26/175 的 enabled 断言改 env_error 等价
断言，计数全不变。修前复现：新守卫对旧代码
2/30（26 文件 dispatch 红、域 raw SQL 红、
Sqlite 构造子红），改后 31/31。
- 新增 test_duck_phase176 31/31 ok（26 文件无
  Duck_backend.enabled/duck_enabled、20 域文件
  无 Sqlite_store.exec/query、duck_backend 无
  let enabled、无 Sqlite 构造子、extract sqlite
  仍拒、合成 kv duck 往返）。
- phase19–175 基线 4144 逐个亲跑全过、计数
  不变，含 phase176 合计 4175/4175 ok/0 fail。
  lib+bin 构建 rc=0（4.14.1 -j2）。
  TMPDIR 钉 .tmp-build176 并清理，_build-sq
  未提交。
- 剩余死代码（后续刀）：session_search 的
  sqlite FTS helper 图（exec/query_rows/
  query_one、ensure/build_chunk/list_sessions/
  search_sessions 等，dispatch 已删、helper
  仍在且导出）；migrations/v1_migration 的
  exec/query helper 与 migration body（apply
  已 no-op）；Sqlite_store.exec/query removed
  错误桩与 sql_text 族（导入/导出/测试仍用）；
  set_backend/override 机制保留供 cli 与测试
  （backend 只剩 Duck 值）；Worktree.Sqlite
  变体是活代码（载 duck store 句柄）未改名；
  未入 dune 的孤儿 test_duck_*.ml 仍提
  Kv.Sqlite（不构建）。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、test_persistver 等
  主测试集全量（本阶段只跑 phase19–176+
  lib/bin）、Windows 真机；不声称 lion 合并
  门槛满足。

## 第一百七十七阶段（2026-12-25，删剩余死代码：sqlite helper 图与 migration body）

phase176 删 dispatch 后 helper 图仍导出但不可达，
本阶段整图删除，行为不变：session_search 的
sqlite FTS5 索引图（source view、triggers、
ensure 探针/reset、build_chunk/reindex_batch、
kv build state、list_sessions/search_sessions 的
MATCH 查询、session_conditions/summary 行形）；
migrations 的 exec/query/query_one/exists_row/
run_statements/table_columns 与全部 78 个
migration body（70 declarative SQL + imperative
workspace-name/session-metadata/loose_psylocke/
blob_catalog/blob_hash/blob_hash_cleanup/
session_asset），migration 类型只剩 id、78 id
注册表与 apply no-op 保留（Store_wiring 报
completed、探 legacy journal 未知 id 仍靠它），
活的 import_legacy_credentials/detect_media_type/
is_blob_id 不动；v1_migration 的 exec/query/
query_one/count。session_search.state 保留
phase175 可观测语义（removed-backend 错误原文），
ensure/build_all 仍 Ready/Done no-op。
test_migrations 改 ids-only 断言、旧形 project
fixture SQL 内联，计数不变。
- Sqlite_store.exec/query/query_one 桩评估后保留：
  lib 调用方已清零，但 phase27/175 守卫与主测试集
  断言 removed-backend 错误语义，删桩是改可观测
  API 而非删死代码；exists 的 duck 分支是活代码。
  Worktree.Sqlite 变体是活代码未改名，不碰。
- 新增 test_duck_phase177 30/30 ok（修前 8/30：
  三文件 Sqlite_store.exec/query 红、死符号红；
  注册表 78/apply no-op/ensure/state/search
  list/桩错误语义合成 spot-check）。
- phase19–176 基线 4175 逐个亲跑全过、计数
  不变，含 phase177 合计 4205/4205 ok/0 fail。
  lib+bin 构建 rc=0（4.14.1 -j2），
  test_migrations ok。TMPDIR 钉 .tmp-build177
  并清理，_build-sq 未提交。
- 剩余死代码：exec/query/query_one/ensure_open
  桩（上记保留原因）；sql_text 族导入/导出/测试
  仍用；set_backend/override 机制保留供 cli 与
  测试；未入 dune 的孤儿 test_duck_*.ml 仍提
  Kv.Sqlite（不构建）。
- 未验证：bear 真实图、断电耐久、真实
  opencode.db 本体差分、test_persistver 等
  主测试集全量（本阶段只跑 phase19–177+
  test_migrations+lib/bin）、Windows 真机；
  不声称 lion 合并门槛满足。

## 第一百七十八阶段（2026-12-25，独立化 daemon serve 接线：unix socket 帧协议）

`ococ duck serve <db> <socket> [--busy-timeout-ms N]`
落地独立 duck daemon 的最小完整切片（新
lib/duck_serve.ml，duck_cli 接线），协议对齐
duck-standalone PROTOCOL.md，不造新存储语义：
每 op 薄调 Duck_db classified 入口。

- 帧：4 字节大端长度前缀 + 长度前缀字段序列，
  二进制安全；帧上限 256MiB、字段上限 16MiB+64
  （与单格界一致），超限/截断回 classified err。
  请求 `[id, op, args...]`，响应 `[id, ok, payload...]`
  或 `[id, err, kind, message]`，kind 为 classified
  六类标签原文（corrupt/incomplete-tail/lock-timeout/
  io/unsupported/other），客户端重建同一
  classified_error。
- 握手：首帧须 `hello 1`，回 `duck-daemon/1 proto=1`；
  版本不符或未握手先发 op 回 unsupported，不静默
  降级（无回退口径）。
- 通用层 op：ping、kv_get/kv_set（可带 now_ms）/
  kv_delete（回删除数）、create_table、row_put/
  row_list/row_delete（回删除数）、stats、close。
  Cell 字段编码 N / I<十进制> / T<原文>，与
  Duck_db.cell 一一对应。写 op save（journal
  append+fsync）后才 ack；save 失败重载最后 ack
  态，内存不与盘面分叉。损坏库启动即回 corrupt。
- batch 帧：`[n, (op, argc, args...)...]`，子 op 限
  通用层（生命周期/嵌套 batch 预检拒绝），内存中
  顺序执行、一次 save 后 ack，结果
  `[n, (len, payload...)...]`；任一子 op 失败整批
  回滚（重载最后 ack 态，文件逐字不变）。
- busy 语义：同文件单 serve——进程内注册表 +
  `<db>.serve.lock` advisory lockf（锁文件永不删，
  同 sqlite -wal/-shm 先例）；第二个 serve 按
  busy_timeout（默认 0，sqlite 形状）忙等，超时回
  lock-timeout、message `database is locked`。
- 薄客户端种子同在 duck_serve.ml（connect/call/
  close_client），供后续 ococ 侧改线复用；本阶段
  ococ 主路径仍内嵌直调，未改线。
- 新增 test_duck_phase178 35/35 ok（修前红：
  Duck_serve 不存在；合成数据：握手/版本拒绝、
  kv 二进制安全值、行类型格、batch 原子成功与
  失败回滚、busy lock-timeout、跨会话持久、盘面
  文件可被 Duck_db 直读、损坏库 corrupt、CLI
  help/参数）。
- phase19–177 基线 4205 逐个亲跑全过，含
  phase178 合计 4240/4240 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）。
  TMPDIR 钉 .tmp-build178 并清理，_build-sq 未提交。
- 未验证/诚实界：单连接顺序服务（accept 后串行
  处理一客户端，多客户端并发/流水线乱序响应未做，
  协议 id 已预留）；lease/claim/FTS 原子域 op、
  事务 begin/commit、pragma busy_timeout op、
  幂等键崩溃重放未入本切片；跨进程 busy 只靠
  lockf（同机口径，NFS 未验）；bear 真实图、断电
  耐久、真实 opencode.db 本体差分、Windows 真机
  未验；不声称 lion 合并门槛满足。

## 第一百七十九阶段（2026-12-25，daemon 多客户端并发）

phase178 的顺序 accept 循环改为每连接一线程，
协议帧格式与 op 语义不变：

- 锁纪律：`srv.db` 是可变共享状态、reload 会替换
  引用、dirty 共享，故触库 op 全在读写锁下执行。
  读 op（kv_get/row_list/stats）持共享锁可并发
  进入；写 op 与每个 batch 帧（只读 batch 亦然，
  免 batch 读者见撕裂对）持独占锁覆盖
  apply+save/reload，batch 原子与 save-before-ack
  不被并发破坏，独占锁释放时 dirty 恒为 false。
  回复帧在放锁后写，慢读者不占锁。写者优先：
  新读者排在等待写者之后，读流不饿死写。
  诚实口径：OCaml 4.14 systhreads 共用 runtime
  lock，CPU 段仍交错而非真并行；收益是连接 IO
  与等锁重叠，不声称多核加速。
- 上限语义：`max_clients` 保持 phase178 总连接数
  语义（CLI 传 max_int 即常驻）；新增可选参数
  `max_concurrent`（默认 128、钳制 ≥1，CLI 显式
  传 128）为同时连接上限。超限连接排队在 listen
  backlog（128）中、不被 accept 故无 hello 回复，
  槽位释放后才准入，不回拒绝帧。serve 在
  max_clients 个连接准入且全部 handler 线程结束
  后才返回，socket 与单实例锁不在活 handler 下
  拆除。
- 慢/坏客户端：连上不发帧、发半帧、ack 前消失
  只占自己线程与槽位，不堵 accept 与他人 op；
  EPIPE/ECONNRESET 只断该连接（serve 忽略
  SIGPIPE），线程退出、fd 关闭、计数回收，后续
  连接可进。写中途意外异常先 reload 回最后 ack
  态再断该连接。
- 新增 test_duck_phase179 28/28 ok（修前红
  8/17：半帧持有者堵死第二连接 hello/ping/写、
  并发 witness 失败、ack 前断开的 EPIPE 打死
  server 进程；合成数据：半帧不堵、8 写者×25
  acked 写全在、batch 对不撕裂、失败 batch 不
  泄漏、异常断开回收、cap=2 排队准入）。
- phase19–178 基线 4240 逐个亲跑全过、计数
  不变，含 phase179 合计 4268/4268 ok/0 fail。
  lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon）。TMPDIR 钉 .tmp-build179 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真多核并行（runtime lock，见
  上）；超 backlog 的连接由内核拒绝、未测；
  max_concurrent 无 CLI flag（固定 128）；
  lease/claim/FTS 原子域 op、事务
  begin/commit、幂等键崩溃重放仍未入 daemon；
  bear 真实图、断电耐久、真实 opencode.db
  本体差分、Windows 真机未验；不声称 lion
  合并门槛满足。

## 第一百八十阶段（2026-12-25，daemon 域 op 入协议）

lease/claim/FTS 原子域 op 入帧协议（独立原型
PROTOCOL.md 的 op 名与规则），全 batchable，
classified 错误原文透传；写 op 在服务端独占锁
内 read-modify-write、save 后 ack，被拒的
lease/claim 不标 dirty（不落盘、不毒化 batch）：

- lease_acquire/lease_renew key owner ttl [now]、
  lease_release key owner、lease_get key：kv 载体，
  值形同 Leader_lease JSON
  `{"owner":...,"until":<ms>}`，规则同 ococ
  （新键/同主/过期可夺，坏值永不夺，renew 与
  release 仅同主），回 [1|0]，lease_get 回
  [0] 或 [1, owner, until]；ttl/now 均 ms，
  now 可显式传作确定性测试，缺省服务端时钟。
- claim/claim_release aggregate owner、
  claim_append aggregate [owner]、claim_get
  aggregate：event_sequence owner claim 原子 op
  （classified 双子），表自动建；claim 回 [1|0]，
  append 回新 seq（首个 0），外主 append 报
  classified other 且 seq 不动；claim_get 回 [0]
  或 [1, seq, owner 单元编码 N/T<owner>]。
  并发 claim 写锁串行化，恰一胜者（已测 8 线程）。
- fts_create name table column / fts_drop name /
  fts_list / fts_search name query [limit]：
  注册表 `_duck_fts`（name, src_table,
  src_column）持久化，FTS5 建表类比；同名同定义
  幂等、异定义拒绝，源表/列不存在拒绝。
  fts_search 在同一读快照下扫描源表现建分词：
  AND 词项、`term*` 前缀、`"短语"`，tf-idf 形
  打分（(1+ln tf)·ln(1+N/df) 求和）、同分按行序，
  回 [n, ncols, (score, 整行单元编码...)...]，
  新行立即可见，batch 内 read-your-writes。
  诚实界同独立原型：每次查询 O(源表)、非 bm25、
  ASCII 折叠分词（≥128 字节留在词内、CJK 连写
  为一词）、无去音符/词干；持久 posting 索引与
  bm25 同序待后续子步。
- 新增 test_duck_phase180 46/46 ok（修前红
  5/46 unknown op；合成数据：lease 全规则与过期
  夺锁、坏值不夺、claim 并发恰一胜者、FTS
  AND/前缀/短语/排序/新行可见、batch 原子与
  失败回滚 lease、盘面直读注册表与 lease 值）。
- phase19–179 基线 4268 逐个亲跑全过、计数
  不变，含 phase180 合计 4314/4314 ok/0 fail。
  lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon）。TMPDIR 钉 .tmp-build180 并清理，
  _build-sq 未提交。
- 未验证/诚实界：FTS 大表性能/bm25、事务
  begin/commit 与幂等键崩溃重放仍未入 daemon；
  ococ 主路径仍内嵌直调、未改走 daemon 薄
  客户端；bear 真实图、断电耐久、真实
  opencode.db 本体差分、Windows 真机未验；
  不声称 lion 合并门槛满足。

## 第一百八十一阶段（2026-12-25，daemon 事务与幂等键）

begin/commit/rollback 帧 op 入 daemon（savepoint
语义）与写帧幂等键崩溃重放去重：

- begin [deferred|immediate|exclusive]：会话持独占
  写锁跨帧至 commit/rollback/断开，内层压内部
  savepoint（phase166 语义）；他人读/写排队等锁、
  看不见未提交写，ping 照常。诚实界：三种 mode
  一律按 exclusive 服务（deferred 只读事务也堵
  外部写者，sqlite 不会），且持锁无超时——空闲
  开着的事务会堵住 daemon（sqlite busy_timeout
  是报错而非排队）。嵌套 begin 拒绝（sqlite 原
  形）；无事务 commit/rollback 拒绝。
- 事务内写只标 dirty；commit 释放 savepoint 栈
  并单次 save 后 ack，rollback 恢复 savepoint 不
  落盘，断开（close 或 abrupt）未提交自动回滚
  并放锁。嵌套 savepoint/rollback_to/release
  同 sqlite 命名规则（大小写不敏感、rollback_to
  可重复）；事务外 savepoint 自动 begin，release
  最外层即 commit 并落盘。事务内失败的写/batch
  只回滚到操作前 guard savepoint，事务与先前写
  存活（不再 reload 毁事务）。
- idem key op args... 包写 op 或 batch：去重记录
  （key、请求字段原文、响应 payload）入
  _duck_idem 表，与写同一次 save 原子落盘；崩溃
  在 save 后 ack 前，客户端重放同帧得存量响应、
  不重应用（claim_append seq 不二次推进、row_put
  不重复行，重启后重放已测）。同 key 异请求拒
  绝 other；idem 包读 op 拒绝。事务内 idem 记录
  随事务回滚，回滚后重放真应用。诚实界：查表
  O(记录数) 扫描、记录永不修剪，key 生命周期归
  客户端。
- 新增 test_duck_phase181 47/47 ok（修前红
  20/47 unknown op；合成数据：commit 隔离与落
  盘、rollback、嵌套 savepoint、batch 失败只回
  滚 batch、断开回滚、idem 去重/冲突/事务回滚/
  重启重放）。
- phase19–180 基线 4314 逐个亲跑全过计数不变
  （phase77 计时项一轮 17/18 抖动、重跑 18/18），
  含 phase181 合计 4361/4361 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）。
  TMPDIR 钉 .tmp-build181 并清理，_build-sq
  未提交。
- 未验证/诚实界：deferred 真语义与事务 busy
  超时、idem 记录修剪与索引、ococ 主路径仍内嵌
  直调未改走薄客户端；bear 真实图、断电耐久、
  真实 opencode.db 本体差分、Windows 真机未验；
  不声称 lion 合并门槛满足。

## 第一百八十二阶段（2026-12-25，ococ 薄客户端 kv 族改线）

- 环境开关 OPENCODE_DUCK_DAEMON=<socket>：设置时 Kv
  全族（get/set/set_many/remove/remove_many/scan/
  Leader_lease claim/release）走 daemon 帧协议
  （kv_get/kv_set/kv_delete/batch/kv_scan/
  lease_acquire/lease_release），未设或为空仍内嵌
  直调、行为不变。env 逐调用现读，可不重启改配。
- daemon 新增 kv_scan（前缀行集）与 identify
  （回所服务 duck 文件路径）两读 op，均 batchable。
- 薄客户端：按 (socket, 期望 duck 文件) 缓存一条
  连接、互斥串行化并发调用；连接时 hello 后
  identify 核对所服务文件与本 store 的 duck 文件
  一致（父目录 realpath 规范化），服务错库的
  socket 明确拒绝、绝不写入。IO 失败丢弃缓存，
  下一调用自动重连（daemon 重启恢复）。
- daemon 不可达/拒绝：明确 stderr 报错、保持内嵌
  形状（get miss、写丢弃、lease 拒绝），绝不静默
  回退内嵌文件——回退会与 daemon 内存态形成双写
  分叉。daemon 的 classified 错误 kind/message
  透传（超 16MiB 格 set/set_many 整批丢弃已测，
  batch 原子性不变）。
- 新增 test_duck_phase182 30/30 ok（修前红：
  Kv.daemon_socket 不存在；合成数据：默认内嵌、
  daemon 读写/batch 原子/scan/lease/8 线程并发、
  不可达不回退、重启重连、错库拒绝）。
- phase19–181 基线 4361 逐个亲跑全过计数不变，
  含 phase182 合计 4391/4391 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）。
  TMPDIR 钉 .tmp-build182 并清理，_build-sq
  未提交。
- 未验证/诚实界：仅 kv 族改线，其余族
  （session/credential 等）仍内嵌直调，daemon
  服务同一文件时勿与内嵌写者混跑；daemon 启动
  竞态（socket 未就绪）只报错不重试等待；bear
  真实图、断电耐久、真实 opencode.db 本体差分、
  Windows 真机未验；不声称 lion 合并门槛满足。

## 第一百八十三阶段（2026-12-25，ococ 薄客户端 blob 与 credential/env_secret 族改线）

- 环境开关 OPENCODE_DUCK_DAEMON=<socket> 扩至三族：
  Blob_family_store 全族（blob/blob_ref/blob_v2/
  blob_ref_v2 的 put/get/list/insert/update/delete/
  hash_exists/remove，Blob_store 目录行随之）、
  Env_secret_store（list_all/list_for_project/
  set_preserving/set_full/remove/delete_project）与
  Sqlite_store credential 族（all/list/get/active/
  create/activate/update/remove）。未设或为空仍内嵌
  直调、行为不变；env 逐调用现读。
- 连接缓存从 kv 抽到共享 Duck_client（按 (socket,
  期望 duck 文件) 缓存一条连接、互斥串行化、hello
  后 identify 核对错库拒绝、IO 失败丢缓存重连），
  kv 与三族共用同一连接。daemon 不可达/错库：明确
  stderr 报错、保持内嵌形状（credential 读 Error、
  env_secret 读 Ok []、blob 读 miss、写一律拒绝、
  hash_exists_result Error 供 reclaim 重试），绝不
  静默回退内嵌文件（已测文件字节不变）；daemon 的
  classified 错误 kind/message 透传（env_secret 超
  16MiB 格拒绝且旧行保留已测）。
- 通用行 op 不够用、新增两个通用 op：row_replace
  （按 key 列集替换或插入，内嵌 p15_put 形状——
  row_delete+row_put 冒充替换会触发父行 FK 级联删
  子行）、row_delete_keys（复合 key 列集删除）；
  均 batchable/write op，表/列/格数先校验、畸形帧
  零写。复合语义（credential create/activate/
  remove 的多行 active 切换、env_secret preserving/
  pk 冲突、blob_v2_remove 的引用判定等）在 daemon
  事务（phase181 begin immediate）内读全表、客户端
  计算、单 batch 帧应用，原子性与内嵌锁内一致；
  FK 父行预检（session_v2/blob/blob_v2/project）
  沿用内嵌消息。缺表时按族已知列 create_table
  （内嵌 init_tables 对齐），损坏段 classified 原样
  透传、不触发建表。
- 新增 test_duck_phase183 52/52 ok（修前红 32/51；
  合成数据、credential/env_secret 全假值：默认内嵌、
  daemon 三族读写/复合语义/FK/pk/级联/Blob_store
  端到端、8 线程并发、不可达不回退且内嵌文件未
  触碰、错库拒绝、重启重连、通用 op 直测）。
- phase19–182 基线 4391 逐个亲跑全过计数不变，
  含 phase183 合计 4443/4443 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）。
  TMPDIR 钉 .tmp-build183 并清理，_build-sq
  未提交。
- 未验证/诚实界：仅 kv+blob+credential/env_secret
  四族改线，其余族（session/project 等，含
  project_store/session_asset_store 对 blob/env 表的
  内嵌直触）仍内嵌直调，daemon 服务同一文件时勿
  与内嵌写者混跑；读为全表 row_list 传输（无 keyed
  读 op，credential_get 等不再走 keyed 探针，损坏
  可见性按全表口径），复合写事务持 daemon 写锁
  期间阻塞其他客户端；blob 字节仍是本地文件、
  只有目录行走 daemon（同机 unix socket 前提）；
  daemon 启动竞态只报错不重试等待；bear 真实图、
  断电耐久、真实 opencode.db 本体差分、Windows
  真机未验；不声称 lion 合并门槛满足。

## 第一百八十四阶段（2026-12-25，ococ 薄客户端 instruction 与 session_v2 族改线）

- 环境开关 OPENCODE_DUCK_DAEMON=<socket> 扩至两族：
  instruction 全族（entry/state/blob 行级、
  entries/entry_put、entries_copy、values_load/save、
  advance_epoch/advance_epoch_current、instruction_at、
  fork_seed、epoch_start；Sqlite_store 本体与
  Instruction_store 镜像——镜像改为委托 Sqlite_store
  行级函数、不再手抄同步）与 session_v2 本体族
  （exists、put_session、touch_session 新增入口、
  get_session/get_session_metadata 的 session 行、
  list_sessions/children、create_session、
  session_v2_update_columns、session_v2_location_rows、
  duck_session_location、session_environment_ready、
  remove_session/delete_session 级联）。未设或为空仍
  内嵌直调、行为不变；env 逐调用现读。无新通用 op，
  复用 row_list/row_put/row_replace/row_delete_keys/
  batch 与 phase181 事务。
- 复合语义在 daemon 事务内读全表、客户端计算、单
  batch 应用：entry upsert 保 time_created、fork copy
  insert-ignore、state save-current/advance、values
  save 的 blob replace 与 state 同批（超界 blob 整批
  拒绝回滚，不再内嵌的逐写丢弃留悬空 hash）、fork
  seed 的预检/copy/notice 读/state seed 同事务（notice
  读失败整批拒绝，内嵌是 fresh-baseline 继续）、
  session put 的 37 格行计算与 project FK 预检、
  touch/update_columns 的读改写。FK 预检沿用内嵌
  消息（instruction 的 session 父行、session 的
  project 父行）；row_replace 的 daemon 侧 FK 检查
  对变更的 FK 格同样生效。缺表按族已知列
  create_table 对齐内嵌 init，损坏段 classified
  原样透传。
- remove_session 级联单事务单 batch：预检表全列、
  后代树与 blob hash 客户端计算，按内嵌顺序逐
  session 删 asset、释放 blob_ref_v2（目录行仅当无
  剩余 ref 且无剩余 asset 命名时删）、删 session_v2
  行（原始层 FK 级联带走 message/part/instruction/
  inbox/codemode/blob_ref，显式删除作幂等补偿并覆盖
  无 FK 的 job）、codemode blob GC；任一拒绝整批
  回滚、零写、不释放 blob 文件、保持 Ok () 形状加
  stderr。提交后 blob 文件仅当 daemon 目录不再命名
  该 hash 才释放，复核失败保文件。
- daemon 不可达/错库：明确 stderr 报错、保持内嵌
  形状（instruction 读 miss/Ok []、unit 写丢弃、
  entry_put/put/create/list/get Error、exists false
  故 remove 为 Not_found），绝不静默回退内嵌文件
  （已测文件字节不变）；daemon classified
  kind/message 透传（instruction blob/entry 超
  16MiB 格拒绝且旧行保留已测）。
- 新增 test_duck_phase184 58/58 ok（修前红 38/56，
  另 touch/advance_epoch_current 两项随实现补入；
  合成数据：默认内嵌、daemon 两族读写/复合/FK/
  级联 raw 子表行/8 线程并发、不可达不回退且内嵌
  文件未触碰、错库拒绝、重启重连）。
- phase19–183 基线 4443 逐个亲跑全过计数不变，
  含 phase184 合计 4501/4501 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）。
  TMPDIR 钉 .tmp-build184 并清理，_build-sq
  未提交。
- 未验证/诚实界：仅 kv+blob+credential/env_secret+
  instruction+session_v2 本体改线；子表族
  （session_message/part/asset/inbox、job、
  codemode、project 等）仍内嵌直调——save_session/
  append_message（含其内部 touch）/update_message/
  messages/get_session 的历史读、list_session_assets
  的 revert 检查、stats 的 session 扫描、
  project_store/session_search/server_gap/
  v1_migration 对 session_v2 的直触均未改线，daemon
  服务同一文件时勿与内嵌写者混跑；读为全表
  row_list 传输（无 keyed 读 op，list 的 keyed 探针
  不再走，损坏可见性按全表口径），复合写事务持
  daemon 写锁期间阻塞其他客户端；daemon 启动竞态
  只报错不重试等待；bear 真实图、断电耐久、真实
  opencode.db 本体差分、Windows 真机未验；不声称
  lion 合并门槛满足。

## 第一百八十五阶段（2026-12-25，ococ 薄客户端 session 子表族与 job 族改线）

- 环境开关 OPENCODE_DUCK_DAEMON=<socket> 扩至五族，
  公开入口盘点：session_message 本体（append_message
  含 parts 拆分/session touch/blob_ref+asset 二阶段、
  messages 顺序/limit/type 过滤、get_message、
  update_message、delete_message 级联、message_seq，
  及骑在其上的 get_session 历史读、
  catch_up_session_assets/session_unchecked_message_ids
  同步面）；session_part 行级（insert/put/get/
  list_message/list_session/list/delete/
  delete_message/delete_session/replace_message）；
  session_asset 行级（put/get/list_by_session/delete/
  delete_session/delete_message）与 Sqlite_store 读面
  （list_session_assets revert 隐藏、
  all_session_assets、duck_session_assets_classified、
  duck_asset_prepare preserved 行）；
  session_inbox（list_all/insert_ignore/delete/
  set_delivery/set_wake）；job（insert/upsert/get/
  list_by_session/update/delete）。未设或为空仍内嵌
  直调、行为不变；env 逐调用现读。无新通用 op，复用
  row_list/row_put/row_replace/row_delete_keys/batch
  与 phase181 事务；Duck_client 增 rows/fk/apply/
  apply_count 共享辅助。
- 复合语义在 daemon 单事务内读全表、客户端计算、单
  batch 应用（强于内嵌两阶段 persist、终行相同）：
  append 的二阶段预检（仅 blob refs/asset drafts
  触表时）、part 存在/行界检查、seq 分配、message+
  parts+touch+blob_ref/asset 索引同批；update 的
  既有行探针/预检/part 行界/message+parts 重写/
  asset 删/ref 释放/索引重建同批；delete 的 asset
  删/ref 释放/parts/message 删同批；catch_up 重索引
  删+put 同批。FK 预检沿用内嵌消息（part 的
  message/session 父行、asset 的 session/blob 父行、
  inbox 的 session 父行），row_put/row_replace 的
  daemon 侧 FK 检查同样生效；blob 文件仅当 daemon
  目录不再命名该 hash 才释放，不可达保文件。缺表按
  族已知列 create_table 对齐内嵌 init，损坏段
  classified 原样透传，stderr family 措辞与内嵌
  classified twins 一致。
- daemon 不可达/错库：明确 stderr 报错、保持内嵌
  形状（part/asset/job 读 miss/[]、result 写 Error、
  inbox unit 写丢弃、messages/get_message/
  list_session_assets/catch_up Error、append/update/
  delete Error、message_seq None），绝不静默回退
  内嵌文件（已测文件字节不变）。
- 新增 test_duck_phase185 56/56 ok（修前红 35/56；
  合成数据：默认内嵌、daemon 五族读写/删除/列表/
  FK/级联/媒体 blob 二阶段/8 线程并发 append+job
  不丢写 seq 唯一、不可达不回退且内嵌文件未触碰、
  错库拒绝、重启重连）。
- phase19–184 基线 4501 逐个亲跑全过计数不变
  （phase77 计时项首轮 rc=1、重跑 18/18 过），含
  phase185 合计 4557/4557 ok/0 fail。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon）；相关既有测试
  test_session_cmd/test_message/test_compaction
  rc=0（test_ut_session 构建错与 test_session_model
  sqlite-backend-removed 均为上游既有、与本阶段
  无关）。TMPDIR 钉 .tmp-build185 并清理，_build-sq
  未提交。
- 未验证/诚实界：仅 kv+blob+credential/env_secret+
  instruction+session_v2 本体+session 子表/job 改线；
  codemode/project/save_session（其 journal 批仍
  内嵌、get_session daemon 历史读不取内嵌 stamp 故
  save 快路径失效）、stats 扫描、project_store/
  session_search/v1_migration/server_gap/session_deep
  对子表/session_v2 的直触均未改线，daemon 服务
  同一文件时勿与内嵌写者混跑；读为全表 row_list
  传输（无 keyed 读 op，损坏可见性按全表口径），
  复合写事务持 daemon 写锁期间阻塞其他客户端；
  daemon 启动竞态只报错不重试等待；bear 真实图、
  断电耐久、真实 opencode.db 本体差分、Windows
  真机未验；不声称 lion 合并门槛满足。

## 第一百八十六阶段（2026-12-25，ococ 薄客户端 codemode、project 与 save_session journal 批改线）

- 环境开关 OPENCODE_DUCK_DAEMON=<socket> 扩至三件：
  codemode 全族（Codemode_repl_store session/blob/
  blob_ref 行级 get/list/commit 单调/put/delete、
  blob_ref insert-ignore、delete_persisted+GC、fork、
  release_from）；project 族（Sqlite_store
  upsert/get_project 与 exists project 分支、
  Project_store ensure/ensure_global/ensure_owner/
  insert_ignore_full/all_id_worktree/get/commands/
  remove 级联、Project_directory_store
  list/get/upsert/insert_ignore/remove）；save_session
  journal 批（session 行 + message/part/asset/
  blob_ref 同步）。未设或为空仍内嵌直调、行为不变；
  env 逐调用现读。无新通用 op，复用 row_list/
  row_put/row_replace/row_delete_keys/batch 与
  phase181 事务。
- codemode/project 复合语义在 daemon 单事务内读全表、
  客户端计算、单 batch 应用：commit 的 visible_seq
  单调、fork 的目标清理+GC+快照/引用复制、
  delete_persisted 的 GC、project upsert 冲突只改
  vcs/time_updated、ensure/insert-ignore 既有行
  no-op、project_directory upsert 保 time_created。
  FK 预检沿用内嵌消息（codemode 的 session 父行、
  project_directory 的 project 父行），row_put/
  row_replace 的 daemon 侧 FK 检查同样生效（fork
  目标 session 不存在时 daemon 拒绝、内嵌会落行，
  已注明差异）。project remove 先在 daemon 上预检
  级联全表（与内嵌同集），逐 session 走 phase184
  daemon 级联，再单 batch 删 permission/
  project_directory/worktree/env_secret/project 行。
  缺表按族已知列 create_table 对齐内嵌 init，损坏段
  classified 原样透传。
- save_session：分类/encode/asset 预备镜像内嵌 slow
  路径（cache 命中不 encode、行+part 相同降级
  unchanged/seq-only、foreign id 走 legacy wholesale
  形状），对预读快照计算；session 行与整个
  message/part/asset/blob_ref 同步在单个 daemon
  事务内以一个 batch 落地，事务内重读重验分类，
  并发变更整批重试（至多 3 次）后明确拒绝。
  deleted/changed 的 asset 删、ref 释放、part 重写、
  seq-only 的 asset/ref seq 戳、media blob 二阶段
  均在批内；blob 文件仅当 daemon 目录不再命名该
  hash 才释放。拒绝时 session 行随批回滚（强于
  内嵌 error-exit flush 的终态，已注明）；不记录
  内嵌 stamp，prepend 快路径在 daemon 下保持关闭。
  asset 预备的 location 读在 session 行落地前，
  首存 mention draft 的 directory/workspace 取
  预读值（内嵌取 journal 后行值），已注明。
- daemon 不可达/错库：明确 stderr 报错、保持内嵌
  形状（codemode/project 读 miss/[]、result 写
  Error、unit 写丢弃、exists false、save_session
  Error），绝不静默回退内嵌文件（已测文件字节
  不变）；daemon classified kind/message 透传
  （save 超 16MiB 格整批拒绝、session 行不落地
  已测）。
- 新增 test_duck_phase186 39/39 ok（修前红 18/36，
  另 media/截断/超界三项随实现补入；合成数据：
  默认内嵌、daemon 三族读写/删除/列表/FK/级联/
  GC/fork、save 增/改/删/重复 id 原子拒绝/
  foreign wholesale/media 二阶段、8 线程并发
  codemode+project+save 不丢写、不可达不回退且
  内嵌文件未触碰、错库拒绝、重启重连）。
- phase19–185 基线 4557 逐个亲跑全过计数不变，
  含 phase186 合计 4596/4596 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）；相关既有
  测试 test_session_cmd/test_codemode/test_worktree/
  test_message/test_compaction rc=0。TMPDIR
  钉 .tmp-build186 并清理，_build-sq 未提交。
- 未验证/诚实界：stats 扫描、session_search/
  v1_migration/server_gap/session_deep 直触、
  worktree_list/find 与 exists workspace 分支、
  permission_saved/env_secret 的 project 父行探针
  仍内嵌直调，daemon 服务同一文件时勿与内嵌写者
  混跑；读为全表 row_list 传输（无 keyed 读 op，
  损坏可见性按全表口径），复合写事务持 daemon
  写锁期间阻塞其他客户端；daemon 启动竞态只报错
  不重试等待；bear 真实图、断电耐久、真实
  opencode.db 本体差分、Windows 真机未验；不声称
  lion 合并门槛满足。

## 第一百八十七阶段（2026-12-25，ococ 薄客户端直触收尾：stats/session_search/v1_migration/server_gap/session_deep/worktree/exists workspace）

- 环境开关 OPENCODE_DUCK_DAEMON=<socket> 扩至直触尾巴：
  stats 扫描（stats_main_usage/activity/models/tools/
  compaction_usage）、session_search（list 与 FTS
  scan/index）、v1_migration 全部目标读写（state kv、
  session/message insert-ignore、copied session 读、
  delete+insert 投影消息、session update、event clear，
  及它依赖的 Event_sequence.upsert）、server_gap
  automation_rewake 的三表 JOIN、worktree_list/find 与
  exists workspace 分支。session_deep 无 Duck_backend
  直触，其 attach/inbox/location/fork 入口骑在已改线
  的 inbox/session_v2/project/save/codemode 族上，本
  阶段以 daemon 下 attach+admit 实测覆盖。未设或为空
  仍内嵌直调、行为不变；env 逐调用现读。无新通用 op，
  复用 row_list/row_put/row_replace/row_delete_keys/
  batch/kv_get/kv_set 与 phase181 事务。
- stats/search/rewake 改 row-source：同一聚合/扫描/
  索引/JOIN 代码内嵌走 classified twins、daemon 在单
  事务内整表 row_list（stats 只取入口所需表）后客户
  端计算；fetch 错误存入 source，各消费方保持内嵌
  优先序、stderr 标签与 None/Error 形状。search 的
  daemon 索引每查由取回行重建（帧协议无 change feed，
  内嵌保留增量缓存），duplicate-id 回退 scan 与
  OPENCODE_DUCK_FTS=scan 标签不变；part 行按内嵌
  (session_id,message_id,ordinal) 序客户端排序。
  v1 复合步（insert-ignore 探针、delete+insert、
  update、event clear、event_sequence upsert）在
  daemon 事务内读全表、客户端计算、单 batch 应用；
  message 重复 id/(session,seq) 与 session id 非文本
  沿用内嵌 Other_error 消息，check_cells 先行，FK
  父行由 daemon row_put/row_replace 检查。缺表按族
  已知列 create_table 对齐内嵌 init，损坏段
  classified 原样透传（v1 的 Other_error 静默、
  storage kind 打 stderr 口径不变）。
- daemon 不可达/错库：明确 stderr 报错、保持内嵌
  形状（stats 全 None、search Error index_unavailable、
  worktree Ok []/Ok None、exists false、rewake []、
  v1 status/run Error、event_sequence upsert Error
  Invalid），绝不静默回退内嵌文件（已测文件字节
  不变）；daemon classified kind/message 透传。
- 新增 test_duck_phase187 36/36 ok（修前红 24/36；
  合成数据：默认内嵌、daemon stats 五入口/search
  list+index+scan/worktree/exists/rewake/session_deep
  attach+admit/event_sequence set+only_raise、v1 全程
  run（legacy 合成源、event clear、state completed、
  rerun no-op）、8 线程并发 stats/search/worktree/
  rewake、不可达不回退且内嵌文件未触碰、错库拒绝、
  重启重连）。
- phase19–186 基线 4596 逐个亲跑全过计数不变
  （phase77 计时项首轮 17/18、重跑 18/18 过），含
  phase187 合计 4632/4632 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）；相关既有
  测试 test_worktree/test_server_gap/test_session_deep/
  test_stats_debug/test_worktree_wire rc=0
  （test_v1mig 的 raw SQL 失败为 phase175 后既有、
  test_duck_search 未入 test/dune，均与本阶段无关）。
  TMPDIR
  钉 .tmp-build187 并清理，_build-sq 未提交。
- 未验证/诚实界：worktree_create/remove、
  workspace_store 本体、event/event_sequence 其余
  入口（latest_seq/owner/claim/release/append）、
  account/artifact/automation/event/space/permission/
  machine 等未点名族仍内嵌直调，daemon 服务同一
  文件时勿与内嵌写者混跑；读为全表 row_list 传输
  （无 keyed 读 op，损坏可见性按全表口径，v1 的
  keyed 探针同此），search daemon 索引每查重建、
  无增量缓存，复合写事务持 daemon 写锁期间阻塞
  其他客户端；v1 无 legacy 表时 status 不触 daemon
  直接 Completed（与内嵌同形）；daemon 启动竞态只
  报错不重试等待；bear 真实图、断电耐久、真实
  opencode.db 本体差分、Windows 真机未验；不声称
  lion 合并门槛满足。

## 第一百八十八阶段（2026-12-25，ococ 薄客户端残余族：worktree_create/remove/workspace/event 其余入口/account/artifact/automation）

- 环境开关 OPENCODE_DUCK_DAEMON=<socket> 扩至残余族：
  worktree_create/remove、workspace_store 全部入口
  （get/all/upsert/touch/remove）、event/event_sequence
  其余入口（latest_seq/owner/claim/release/append/
  log_read/scan_type 与 event_store insert/get/list/
  delete/delete_aggregate）、account/control_account
  全部入口与 account_state get/set/clear、artifact/
  automation put/delete/list（server_gap persist/load
  骑 artifact_automation_store 同步改线）。未设或为空
  仍内嵌直调、行为不变；env 逐调用现读。无新通用
  op，复用 row_list/row_put/row_replace/
  row_delete_keys/batch 与 phase181 事务。
- 复合语义 daemon 事务内读全表+客户端计算+单 batch：
  worktree 认领规则（无 replace 时仅 strategy 供给且
  存量为 NULL 才更新、time_created 保留）、workspace/
  account/control upsert 保留 created、touch、
  claim/release、append（预检 event 表、seq/owner
  决策、外来 owner 沿用内嵌 Other_error 消息、sequence
  replace+event put 同批）、account_delete 预检
  account_state 并清 active、control_set_active 全表
  单 active。FK 预检沿用内嵌消息（worktree→project、
  event→event_sequence、account_state→account），
  duplicate id/(email,url) 沿用内嵌 UNIQUE 消息，
  check_cells 先行序与内嵌一致；缺表按族已知列
  create_table 对齐内嵌 init，损坏段 classified
  原样透传。读为全表 row_list 后客户端过滤/排序
  （account created、control email/url、artifact
  updated DESC、automation created、event seq/id、
  log_read limit 序与内嵌一致）。
- daemon 不可达/错库：明确 stderr 报错、保持内嵌
  形状（读 None/[]、claim/release false、写 Error
  Invalid/Sqlite_error 或 dropped），绝不静默回退
  内嵌文件（已测文件字节不变、错库零落盘）；daemon
  classified kind/message 透传。
- 新增 test_duck_phase188 35/35 ok（修前红 18/35；
  合成数据含合成 token：默认内嵌、daemon 上述各族
  全入口、8 线程并发、不可达不回退且内嵌文件未
  触碰、错库拒绝、重启重连）。
- phase19–187 基线 4632 逐个亲跑全过计数不变
  （phase77 计时项首轮 17/18、重跑 18/18 过），含
  phase188 合计 4667/4667 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）；相关既有
  测试 test_worktree/test_server_gap/
  test_worktree_wire rc=0。TMPDIR 钉 .tmp-build188
  并清理，_build-sq 未提交。
- 未验证/诚实界：space/permission/machine 等未点名
  族仍内嵌直调，daemon 服务同一文件时勿与内嵌
  写者混跑；读为全表 row_list 传输（无 keyed 读
  op，损坏可见性按全表口径，删除按原始键格匹配、
  畸形行与内嵌解析行口径可有别），复合写事务持
  daemon 写锁期间阻塞其他客户端；account/
  control_account 的 token 在 daemon 路径经帧协议
  传输（本阶段只用合成 token 验证，未碰真实密钥/
  真实库）；daemon 启动竞态只报错不重试等待；bear
  真实图、断电耐久、真实 opencode.db 本体差分、
  Windows 真机未验；不声称 lion 合并门槛满足。

## 第一百八十九阶段（2026-12-25，ococ 薄客户端未点名族收尾审计与改线）

- 审计（grep 全仓 Duck_backend.with_duck / Duck_db 直触 /
  Sqlite_store 入口）：phase182–188 后仍内嵌直调的族/入口
  清单为 space_store 全部入口（epoch_claim/persist_epoch/
  meta_rows/data_rows/write_batch/purge）、permission_saved
  全部入口（list/insert_ignore/update/remove）、
  machine_link 持久化（machine 行 insert-ignore/set-key/
  delete、kv invitation set/remove、attach_db 两路重载）、
  Mcp_resilience.prune 与 Video_generation.finish 两处
  kv 直触、Sqlite_store.transaction 外层包装、
  Sqlite_store.open_store 的遗留 sqlite 导入。其余直触点
  均为已改线族的内嵌分支、委托已改线族的调用方
  （blob_store/instruction_store/migrations/store_wiring/
  cli/server_* 等）、服务端本体（duck_serve/duck_cli）或
  显式文件格式读写（sqlite_file 导入/导出），不在客户端
  改线范围。本阶段把清单内全部改线；改线后每个
  with_duck 文件均有 Duck_client 分发。
- 环境开关 OPENCODE_DUCK_DAEMON=<socket> 扩至上述清单。
  未设或为空仍内嵌直调、行为不变；env 逐调用现读。无新
  通用 op，复用 row_list/row_put/row_replace/
  row_delete_keys/batch/kv_set/kv_delete/kv_scan 与
  phase181 事务。复合语义 daemon 事务内读全表+客户端
  计算+单 batch：space epoch claim 存量胜出/persist
  保 revision/write_batch 全批 check_cells 先行/purge
  墓碑删+floor meta 同批、permission insert-ignore
  既有 id no-op/update 保 created、machine
  insert-ignore/set-key 保 time_created、mcp prune
  谓词客户端计算后批量删、video finish running 条件
  replace 保 time_created。FK 预检沿用内嵌消息
  （permission→project），daemon 侧 FK 检查同样生效；
  缺表按族已知列 create_table 对齐内嵌 init，损坏段
  classified 原样透传。读为全表 row_list 后客户端
  过滤/排序（space data 的 space/revision 序、meta
  插入序、permission created 序与内嵌一致；replace
  写会移动行位置，meta 序在 epoch/floor 重写后可与
  内嵌有别）。
- transaction/open_store：daemon 下 transaction 先
  identify 探活（不可达/错库明确 Error 且回调不跑），
  再直接跑回调——内层族调用各自走 daemon 事务，不再
  持内嵌状态/文件锁；跨调用异常回滚在 daemon 路径不
  提供（诚实界，调用方为 worktree refresh）。daemon
  下 open_store 跳过遗留导入（daemon 拥有 duck 文件，
  客户端直导是双写者；遗留文件由 daemon 运营方在
  serve 前导入），句柄创建本身不触文件。
- daemon 不可达/错库：明确 stderr 报错、保持内嵌
  形状（space None/[]/dropped、permission []/dropped、
  machine unit 写丢弃/attach 空重载、prune 零写、
  video finish false 且按 storage failure 保 blob、
  transaction Error），绝不静默回退内嵌文件（已测
  文件字节不变、错库零落盘）；daemon classified
  kind/message 透传（permission FK、space/permission/
  machine/video 的 Other_error dropped 与 storage
  failed 措辞区分沿用内嵌口径）。
- 新增 test_duck_phase189 33/33 ok（修前红 15/33；
  合成数据含合成 machine key：默认内嵌、daemon 上述
  各族全入口含 machine invite/join/remove/attach
  重载、8 线程并发、不可达不回退且内嵌文件未触碰、
  错库拒绝、重启重连）。
- phase19–188 基线 4667 逐个亲跑全过计数不变，含
  phase189 合计 4700/4700 ok/0 fail。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon）；相关既有测试
  test_machine/test_machine_link/test_permission/
  test_worktree/test_server_gap/test_mcp_wiring rc=0。
  TMPDIR 钉 .tmp-build189 并清理，_build-sq 未提交。
- 未验证/诚实界：审计清单内族已全部改线，剩余内嵌
  直触仅已改线族的默认分支、服务端本体与显式文件
  格式读写；daemon 服务同一文件时勿与内嵌写者混跑。
  读为全表 row_list 传输（无 keyed 读 op，损坏可见性
  按全表口径，删除按原始键格匹配、畸形行与内嵌解析
  行口径可有别，replace 写移动行位置），复合写事务
  持 daemon 写锁期间阻塞其他客户端；transaction
  daemon 路径无跨调用回滚，open_store daemon 路径不
  做遗留导入；machine 配对 key 与 invitation hash 在
  daemon 路径经帧协议传输（本阶段只用合成 key 验证，
  未碰真实密钥/真实库）；daemon 启动竞态只报错不
  重试等待；bear 真实图、断电耐久、真实 opencode.db
  本体差分、Windows 真机未验；不声称 lion 合并门槛
  满足。

## 第一百九十阶段（2026-12-25，ococ daemon 默认化准备：OPENCODE_DUCK_DAEMON=auto 自动拉起）

- 开关语义：未设/为空仍内嵌直调、行为不变（默认仍关，
  为将来默认化做准备但本阶段不改默认）；显式 socket
  路径保持 phase182–189 语义原样（不可达明确报错、
  不拉起、不重试、不静默回退）；新增特殊值
  OPENCODE_DUCK_DAEMON=auto 才自动拉起。env 逐调用
  现读不变。
- socket 路径约定：<duck 文件>.sock（默认布局即
  <db>.duck.sock，OPENCODE_KV_DUCK_PATH 覆盖时随之），
  派生路径超 100 字节（unix socket 上限）明确报错；
  :memory: 无文件可 serve，auto 明确报错不回退。
  附属文件：<socket>.spawn.lock（拉起锁）、
  <duck 文件>.daemon.log（自动拉起 daemon 的
  stdout/stderr 追加日志）。
- 自动拉起机制（Duck_client.ensure_auto）：先 connect
  + hello + identify 复用已活 daemon（错库 daemon
  占据派生 socket 时拒绝、绝不在其上拉起或杀它）；
  不可达则取 spawn 锁（有界等待：就绪超时 + 5s），
  锁内复检（并发进程可能已拉起），仍无才拉起一个
  ——默认用自身可执行文件 `ococ duck serve <duck
  文件> <socket>`（OPENCODE_DUCK_DAEMON_EXE 可覆盖
  可执行文件路径；子进程 env 中 OPENCODE_DUCK_DAEMON
  清空防递归），测试可注入 spawn hook
  （Duck_client.set_auto_spawn_hook）避免依赖安装
  路径；拉起后在锁内轮询 connect/hello/identify
  直至有界超时（OPENCODE_DUCK_DAEMON_AUTO_TIMEOUT_MS，
  默认 5000ms），子进程提前退出快速失败并指
  daemon.log，超时杀掉自拉起子进程不留半成品；
  全程失败均为 classified 明确报错、保持内嵌形状、
  绝不静默回退。并发多进程同时 auto 只拉起一个
  （spawn 锁串行化 + 锁内复检，phase190 四进程实测
  spawn 计数恰 1）。
- 退出清理：本进程拉起的 daemon 登记在册，atexit
  （Duck_client.stop_auto_daemons）SIGTERM 并有界
  等待回收（2s 后 SIGKILL 升级）；复用的 daemon
  永不杀。daemon 本体（CLI serve / 自动拉起）装
  SIGTERM/SIGINT 处理器删 socket 文件，不留陈旧
  socket（Duck_serve.serve 可选
  install_signal_handlers，进程内测试 server 默认
  不装、不劫持宿主信号）。诚实界：父进程被 kill -9
  时 daemon 成孤儿继续 serve，下一个 auto 客户端
  identify 核对后直接复用；信号清理是尽力而为。
- 薄客户端全族端到端冒烟（经自动拉起 daemon）：
  kv、credential（合成假值）、instruction blob、
  project+session、space epoch/write_batch/data_rows
  抽样全过，断开重连复用同一 daemon（spawn 计数
  不增），停 daemon 后 auto 重拉读回落盘数据，
  最终关 env 内嵌读回一致。真实二进制冒烟：隔离
  HOME 下 OPENCODE_DUCK_DAEMON=auto 跑 session list
  rc=0，spawn.lock/daemon.log 落盘、退出后 socket
  已清理。
- 新增 test_duck_phase190 21/21 ok（修前红：auto 被
  当字面 socket 路径、首调用 unreachable 失败；
  合成数据：默认内嵌、auto 拉起+全族冒烟、重连
  复用、停后重拉、显式 socket 不可达不拉起不回退、
  错库占据拒绝、四进程并发只拉起一个、spawn 失败
  与启动超时有界且杀子进程、:memory: 明确报错、
  内嵌读回）。
- phase19–189 基线 4700 逐个亲跑全过计数不变，含
  phase190 合计 4721/4721 ok/0 fail。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon）；相关既有测试
  test_machine/test_permission/test_worktree rc=0。
  TMPDIR 钉 .tmp-build190 并清理，_build-sq 未提交。
- 未验证/诚实界：默认仍关（auto 为 opt-in，未做
  默认化切换）；Windows socket/信号语义未验（unix
  socket 路径约定与 SIGTERM 清理均为 POSIX 假设）；
  daemon 孤儿复用依赖 identify 核对，派生 socket
  被无关进程占用时只拒绝不处置；spawn 锁文件与
  daemon.log 不自动清理；bear 真实图、断电耐久、
  真实 opencode.db 本体差分未验；不声称 lion 合并
  门槛满足。

## 第一百九十一阶段（2026-12-25，daemon 默认化切换准备验证：演练开关与多进程/孤儿复用）

- 演练开关 OPENCODE_DUCK_DAEMON_DEFAULT：恰为 1 且
  OPENCODE_DUCK_DAEMON 未设/为空时按 phase190 auto
  语义走 daemon（派生 socket、spawn 锁、identify
  核对、atexit 清理自拉起 daemon 全不变）；非 1 值
  （0/yes/空等）不启用、不报错，诚实惰性。关闭开关
  OPENCODE_DUCK_DAEMON=off：即使 DEFAULT=1 也走内嵌
  （将来默认化后的逃生口）；显式 socket/auto 语义
  不变且优先于 DEFAULT（显式不可达 socket 在
  DEFAULT=1 下仍明确报错、不拉起不回退，显式 auto
  在 DEFAULT=0 下仍拉起）。env 逐调用现读不变，
  解析集中在 Duck_client.socket 一处、全族共用。
  无任何 env 仍内嵌直调、行为不变——这是演练开关，
  不是默认化切换本身，默认仍关。
- spawn 子进程 env 钉死 OPENCODE_DUCK_DAEMON=off 并
  清空 DEFAULT，daemon 进程永不把自己当客户端
  路由；顺带修 phase190 前缀过滤长度误（22 对
  21 字符的 OPENCODE_DUCK_DAEMON= 永不匹配，当时
  靠前置空值保内嵌，DEFAULT=1 本会 undo 之）。
- 多进程并发冒烟（合成 fixture）：6 进程并发经
  DEFAULT=1 auto daemon 各写 20 kv + 建 session +
  建 credential（合成假值），spawn 计数恰 1（无双
  daemon），父进程复用同一 daemon 读回 120 kv/
  6 session/6 credential 无丢失，停 daemon 后
  off+DEFAULT=1 内嵌读回一致。
- 孤儿 daemon 复用与清理路径：拉起父进程 kill -9
  后 daemon 成孤儿继续 serve，下个 DEFAULT=1 客户
  端 identify 核对后复用（spawn 计数不增）。新增
  明确清理路径：协议 shutdown op（仅 daemon 进程
  模式启用、进程内测试 server 明确拒绝；ack 后删
  socket 退出，已 ack 写已落盘、他连接未提交事务
  丢弃，与 SIGTERM 同口径）+ Duck_client.stop_daemon
  /stop_daemon_file 与 CLI `ococ duck stop <duck
  文件>`：连派生 socket 先 hello+identify 核对所
  服务文件恰为目标才发 shutdown，错库 daemon 拒绝
  且不杀、无 daemon 明确报错、成功以 socket 文件
  消失为准（2s 有界等待）。清理后 DEFAULT=1 重拉
  读回落盘数据。真实二进制冒烟：隔离 HOME 下
  DEFAULT=1 session list rc=0（daemon.log/spawn.lock
  落盘、退出 socket 已清理）、off+DEFAULT=1 rc=0；
  duck serve 后 duck stop 对库 rc=0 且 socket 清理、
  无 daemon rc=1、错库 rc=1 且错库 daemon 仍活。
- 新增 test_duck_phase191 28/28 ok（修前红 12/26：
  DEFAULT 不生效、off 被当字面 socket 路径；stop
  路径三项随实现补入。合成数据、credential 全假值：
  解析八形、默认/DEFAULT=0 内嵌、DEFAULT=1 拉起、
  显式优先、off 先写后 DEFAULT 接管、6 进程并发、
  孤儿复用+stop 清理+重拉、错库 stop 拒绝）。
- phase19–190 基线 4721 逐个亲跑全过计数不变，含
  phase191 合计 4749/4749 ok/0 fail。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon）；相关既有测试
  test_machine/test_permission/test_worktree rc=0。
  TMPDIR 钉 .tmp-build191 并清理，_build-sq 未提交。
- 未验证/诚实界：默认仍关（演练开关非默认化切换，
  真正翻默认未做、未获批）；shutdown 对能连 socket
  者开放（与既有写/删 op 同信任域，unix socket
  本机前提），不做优雅排空、他连接在途请求随进程
  退出丢弃；Windows socket/信号语义未验；spawn
  锁文件与 daemon.log 不自动清理；bear 真实图、
  断电耐久、真实 opencode.db 本体差分未验；不声称
  lion 合并门槛满足。

## 第一百九十二阶段（2026-12-26，daemon 真翻默认：无 env 默认 auto）

- 真翻默认（muse 94958 派）：解析仍集中在
  Duck_client.socket 一处、全族共用、env 逐调用现读。
  开关语义表：

  | OPENCODE_DUCK_DAEMON | 语义 |
  |---|---|
  | 未设 / 为空 | auto（phase190 自动拉起，**新默认**） |
  | off | 内嵌直调（逃生口，保留） |
  | auto | auto（不变） |
  | 显式 socket 路径 | 该 socket（不变：不可达明确报错、不拉起、不重试、不静默回退，优先于默认） |

  OPENCODE_DUCK_DAEMON_DEFAULT（phase191 演练开关）
  处置：**已被默认取代、惰性保留**——1/0/yes/空
  均不改变上表（无 env 一律 auto），仅为旧启动
  脚本仍设置它时不报错；不再有「DEFAULT=0 关
  默认」这回事，关默认只认 OPENCODE_DUCK_DAEMON=off。
- 机制不变、只是默认路径换了：派生 socket
  <duck 文件>.sock、spawn 锁串行化只拉起一个、
  connect+hello+identify 复用/错库拒绝、自拉起
  daemon atexit SIGTERM 清理、复用永不杀、duck stop
  identify 核对后 shutdown（phase190/191 全套）。
  spawn 子进程 env 继续钉 OPENCODE_DUCK_DAEMON=off
  并清空 DEFAULT 防递归——翻默认后这根钉是 daemon
  本体保持内嵌的唯一保障。auto 拉起仍假设自身
  可执行文件实现 `duck serve`（ococ CLI）或
  OPENCODE_DUCK_DAEMON_EXE 指向实现者；不实现
  duck serve 的嵌入方/测试二进制须显式钉 off
  （或注入 spawn hook / 设 EXE），否则首调用明确
  报错不回退。
- 默认路径（无 env）复验（合成 fixture）：6 进程
  并发各写 20 kv + 建 session + 建 credential
  （合成假值），spawn 恰 1、120 kv/6 session/
  6 credential 无丢失，停后 off 内嵌读回一致；
  拉起父进程 kill -9 后孤儿 daemon identify 复用
  （spawn 不增），duck stop 清理后无 env 重拉读回；
  错库 daemon 占据派生 socket 时无 env 调用拒绝
  （miss、不 spawn、不杀错库），duck stop 同样
  拒绝；断开重连复用同一 daemon。
- 新增 test_duck_phase192 30/30 ok（修前红 14/30：
  无 env 仍内嵌、无 socket/spawn，DEFAULT=0/yes
  仍关默认。合成数据、credential 全假值：解析
  八形、无 env 拉起读写落盘、off 无 socket 无
  spawn、显式 socket 优先且不可达不回退、auto
  不变、duck stop 后重拉、错库拒绝、6 进程并发、
  孤儿复用+stop 清理+重拉、重连复用）。
- 既有测试口径改动（默认翻转的必然项，计数全
  不变）：test/dune 加 (env (_ (env-vars
  (OPENCODE_DUCK_DAEMON off)))) 给测试执行钉内嵌
  （测试二进制不能自 serve；dune runtest 已验
  phase19 过；直跑 exe 须同样 export off，
  phase182–192 在测试内逐段 putenv 覆盖）；
  phase182–190 嵌入段 putenv "" 改钉 "off"
  （182 三处、183–186/188/189 各四处、187 五处、
  190 三处，含注释/断言名注明）；phase191 解析
  三断言改新口径（无 env=auto、DEFAULT=0/yes
  已取代仍 auto）、嵌入/种子段改钉 off，
  daemon 段不变。phase19–181 无代码改动，靠
  test/dune 钉 off（直跑 export off）。
- phase19–191 基线 4749 逐个亲跑全过计数不变
  （export OPENCODE_DUCK_DAEMON=off 直跑），含
  phase192 合计 4779/4779 ok/0 fail。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon）；相关既有测试
  test_machine/test_machine_link/test_permission/
  test_worktree/test_server_gap/test_mcp_wiring
  rc=0。真实二进制冒烟：隔离 HOME 无 env
  session list rc=0（daemon.log/spawn.lock 落盘、
  退出后 socket 已清理，连跑两次均 rc=0）、
  off 时 rc=0 且无 socket/log/lock、duck stop
  无 daemon rc=1。TMPDIR 钉 .tmp-build192 并清理，
  _build-sq 未提交。
- 未验证/诚实界：Windows socket/信号语义未验
  （unix socket 与 SIGTERM 清理均为 POSIX 假设，
  翻默认后 Windows 行为未实测）；真实
  opencode.db 本体差分、FTS 真实语料同序、断电
  耐久、bear 真实图未验；spawn 锁文件与
  daemon.log 不自动清理；daemon 孤儿靠 identify
  复用或 duck stop 清理，无自动回收；不声称
  lion 合并门槛满足。

## 第一百九十三阶段（2026-12-26，未验项能验的当段验：断电耐久等价、fsync 审计修补、33 表 daemon 差分、Windows 假设清单）

- 断电耐久等价验证（kill -9 是断电的进程级等价：
  内核页缓存仍在，所以它验的是「ack 语义与恢复
  一致性」，不验盘面落盘顺序——后者靠下面的 fsync
  审计；真断电/盘缓存重排仍未验，见诚实界）：
  daemon 已 ack 写在 kill -9 后存活；未提交事务
  （begin 后写、未 commit）kill -9 后整笔丢失、
  已 ack 的前序写完好；3000 条 batch 中途 kill -9
  daemon，恢复后 batch 全有或全无（单帧原子性）、
  种子行完好、integrity ok；客户端流式逐条 ack
  写中途被 kill -9，落盘的是连续 ack 前缀、daemon
  仍活可 ping；压实（8100 行、journal 待折叠）
  中途 kill -9 连做三次，文件恒为旧或新整份、
  8100 行不丢、integrity ok。确定性断电形状
  fixture：文件尾手工追加 15 字节撕裂帧（长度头
  承诺 500 字节、只落片段并 fsync），load 丢弃
  撕裂尾、已 ack 行存活、integrity ok 且报告
  torn_tail_bytes=15，下一次 save 截断撕裂尾后
  干净追加。
- fsync 顺序审计（save/journal/rename 全路径）：
  已覆盖且顺序正确——journal append（整帧流式写
  后 fsync 再 ack，撕裂尾丢弃）、snapshot/压实
  （同目录唯一 temp、fsync、rename、fsync 目录、
  0600；chmod 在 fsync 目录后但 temp 本就以 0600
  创建、chmod 为冗余确认，不构成缺口）、
  write_atomic（.bak-fmt 回滚副本同路径）、
  recover/import 落地（hard link + unlink temp 后
  fsync 目录，两步同被覆盖）、backup（走
  save_snapshot）。审计发现并修补四处缺口：
  (1) `duck dump <db> <file>` 原为 open_out_bin
  原地截断——跟随 symlink、无 fsync、崩溃毁旧
  dump 留撕裂新 dump；改走 write_atomic（唯一
  temp、fsync、rename 替换 symlink 本身不碰其
  目标、fsync 目录、0600）。(2) sqlite 导出写者
  （duck→sqlite 文件）fsync 了文件字节但 rename
  后未 fsync 目录，断电可复活旧导出；补 best-
  effort 目录 fsync。(3) blob/session_blob 发布
  rename 后未 fsync 目录，同补。(4) backup-rotate
  新建目录与轮转删除未 fsync 目录，断电可复活
  已轮转快照；补目录 fsync（fsync_dir 拆出
  fsync_dirname 复用）。lock/spawn-lock/serve-lock
  文件不 fsync：锁状态不需耐久，进程死锁自释。
  daemon.log/spawn 锁同理。private_executable
  暂存 rename 未补目录 fsync：可执行暂存非数据
  ack 路径，记为已审计未改。
- 33 表真实形态合成全表差分扩大：known_schema
  33 表全建（列形为真实 schema），每表 3 行合成
  数据（FK 列 NULL、首列文本 id、余列 Int/Text
  （含引号与非 ASCII）/NULL 轮转）；A 侧无 env
  默认 auto daemon（fork hook 拉起、spawn 恰 1）
  一条 batch 写 33 条 row_put（每表第 4 行）、
  daemon row_list 33 表计数全 4、duck stop 停；
  B 侧 off 内嵌同写。逐格差分 1084 格全等、
  dump 逐字相同、双侧 integrity ok。注：这是
  合成数据在真实表形上的差分，不是真实
  opencode.db 本体差分（仍未验）。
- Windows 路径/socket 假设审计与防护：能加的
  已加——显式 socket 路径与 serve socket 路径
  补 >100 字节长度守卫（sun_path：Linux/Windows
  AF_UNIX 108、macOS 104，100 留余量），classified
  明确报错（此前显式路径是泛 unreachable、serve
  是 bind 的 ENAMETOOLONG 裸异常逃逸）；stop
  派生 socket 同守卫；auto 派生 socket 守卫
  （phase190）复验；spawn 子进程 stdin 的
  /dev/null 在 Sys.win32 下改 NUL。duck 五文件
  无硬编码 "/" 路径拼接（派生路径全是后缀追加
  .duck/.sock/.lock 与 Filename.concat/dirname，
  分隔符无关）。不能实测、明记的假设清单：
  (a) PF_UNIX/ADDR_UNIX 在 Windows 10 1803+
  AF_UNIX 上的 OCaml Unix 支持与语义（socket
  文件删除、bind 覆盖既有文件、权限 ACL 继承）
  未验；serve 启动无条件 unlink 既有 socket
  文件，Windows 上删活 daemon 的 socket 行为
  未验（同库有 serve-lock 先行互斥）。(b) 信号：
  SIGTERM/SIGINT 处理器删 socket、atexit
  SIGTERM 自拉起 daemon、2s 后 SIGKILL 升级、
  waitpid WNOHANG 回收——Windows 无 POSIX 信号
  语义，Unix.kill 实际为终止进程，优雅清理
  路径（duck stop 的 shutdown op）是 Windows
  上应走的路，未验。(c) lockf 建议锁在
  Windows（_locking、强制性字节范围锁）与
  POSIX 的差异未验，多进程互斥强度未验。
  (d) fsync_dir 在 Windows 打不开目录、best-
  effort 静默跳过：rename 耐久性在 Windows
  上靠 MoveFileEx 语义，未验。(e) Unix.rename
  覆盖既有目标、Unix.link 硬链接（recover/
  import 落地，NTFS 同卷要求）、chmod
  0600/0400（Windows 只有只读位、无 POSIX
  模式，0600 的保密性不成立，靠目录 ACL）
  均未验。(f) blob mkdir_p 的 "/" 根判断、
  canon 的 realpath/盘符路径、Sys.executable_
  name 的 .exe 后缀（OPENCODE_DUCK_DAEMON_EXE
  可覆盖）未验。结论：Windows 上 daemon 默认
  路径未经实测，off 内嵌是已知的保守逃生口；
  不声称 Windows 可用。
- 新增 test_duck_phase193 36/36 ok（修前红
  31/36：dump 跟随 symlink 毁目标、目的地非
  普通文件、模式非 0600、显式/serve 长 socket
  无 classified 守卫。合成数据：dump 原子性、
  socket 长度守卫三形、kill -9 五时点、撕裂尾
  fixture、backup-rotate 回归、33 表差分
  1084 格）。
- phase19–192 基线 4779 逐个亲跑全过计数不变，
  含 phase193 合计 4815/4815 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）；相关
  既有测试 test_machine/test_permission/
  test_worktree/test_blob2 rc=0。TMPDIR 钉
  .tmp-build193 并清理，_build-sq 未提交。
- 未验证/诚实界：真断电与盘写缓存重排未验
  （kill -9 只验 ack/恢复一致性，落盘顺序靠
  fsync 审计推理）；Windows 全部未实测（假设
  清单见上，防护只是守卫与 NUL 分支）；真实
  opencode.db 本体差分、FTS 真实语料同序、
  bear 真实图未验；spawn 锁文件与 daemon.log
  不自动清理；不声称 lion 合并门槛满足。

## 第一百九十四阶段（2026-12-26，keyed 读 op 替代全表 row_list：row_get / row_get_many、薄客户端单行读族改线、读放大实测）

- daemon 协议新 op（修前红 12/31：row_get/
  row_get_many 未知 op、单行读只能全表 row_list）：
  `row_get table nkeys (col cell)...` 回 `["0"]`
  缺席（不造行）或 `["1"; ncols; cells...]` 行序
  首个全键匹配（旧 rows+find_opt 语义）；
  `row_get_many table nkeys col... ntuples
  (cell.../tuple)` 回 `[ntuples; ncols; 每 tuple
  "0" | "1" cells...]`，请求序与重复保留。
  未知表/列 classified other 且消息与既有 op
  逐字一致（`no such table: X` / `no such
  column: X`）；零键、坏 cell、截断帧 other 拒绝。
  两 op 都是读 op（共享锁）且可进 batch、事务内
  可用。服务端首键列走 lookup_by_classified
  （文件里已声明索引时索引取行、否则扫描，但
  只有匹配行过线）；row_get_many 无索引时单扫
  建哈希（避免 tuples×rows），有索引时逐 tuple
  探索引。
- 薄客户端 helper：Duck_client.get_row /
  get_rows_many（原始 cells）与 get / get_many
  （解析行），缺表建表 parity 与 list_rows 一致
  （只认精确 no-such-table 才建、corrupt/io 直通）；
  Duck_client.fk 父表预检改 row_get（父表首列），
  FK 消息与 corrupt 父表 classified 直通不变。
- 单行/少量 key 读族改线（审计全部
  Duck_client.rows/list_rows 调用点后）：workspace、
  space epoch（复合键）、account/control、
  account_state 单例、artifact/automation ensure、
  event、job、session_asset、session_inbox
  （含双键 insert-ignore 两次 row_get、wake 三键）、
  codemode session/blob/ref、permission、
  project_directory、session_part、project、
  blob/blob_ref/blob_v2/blob_ref_v2（含
  hash_exists、exists_blob、remove 的 refs 探针；
  remove 的 still_used 首匹配为他行时 keyed 定案、
  首匹配为本行时才回退全表查后续重复）、
  env_secret（scope+name 与 id 冲突两次 keyed）、
  machine、event_sequence、video kv finish，
  以及 sqlite_store 内 exists 三探针、
  daemon_session_exists、instruction entry/state/
  blob 单行与 values_save 的 blob ensure
  （row_get_many）、fork_seed 父/子 state
  （row_get_many 两 tuple）、project upsert/get、
  credential_get、worktree find/create/remove、
  event_latest_seq、event_append 的 seq 行与
  event id 存在探针、put_session 既有行、
  session FK project、remove_session 的 blob
  release 复查（row_get_many 按 hash）、
  message_seq。daemon 与内嵌双路径语义一致由
  既有 phase182–193 族测试 + 本段族差分覆盖
  （workspace get/upsert 保 created、space epoch
  存量胜、event_sequence owner、exists、FK 拒绝、
  credential_get 缺席、get_project、内嵌复读）。
- 保留 row_list 的全表扫描语义（审计后明记）：
  各族 list/list_by_*、control_set_active 的
  恰一 active 重写、credential create/activate/
  update/active/list（integration 全行语义）、
  codemode delete_persisted/fork 的 GC 预检、
  space meta/data/purge/write_batch ensure、
  session_part replace_message 的 max_rows 计数、
  account_state clear 全删、account_delete 的
  account_state 预检、project/session remove
  级联、session save/search/stats/migration/
  instruction notices、mcp kv prune、server_gap
  扫描。blob_v2_remove still_used 的回退全表
  见上。
- 读放大实测（合成 big 表 10000 行、3 列、
  payload 64B/行，daemon 本机 socket，帧字节为
  响应帧全长、耗时为均值）：row_list 全表
  908919 字节、约 13.1 ms/call（5 次均值）；
  row_get 单行（末行 id-09999）116 字节
  （约为全表的 1/7836）、约 0.63 ms/call
  （50 次均值，约 21 倍快）；row_get_many
  100 key 9615 字节（约为全表的 1/95）、
  约 5.3 ms/call（20 次均值，约 2.5 倍快；
  big 表无声明索引、服务端单扫建哈希，
  有索引时逐 tuple 探索引、未在本 fixture
  实测）。耗时随机器负载浮动，字节数确定；
  测试只断言字节比（<1/100、many <1/10），
  不断言耗时比。
- 新增 test_duck_phase194 46/46 ok（协议
  hit/缺席/复合/未知表列/畸形帧、batch、事务内、
  万行读放大、客户端 helper、族差分）。
  phase19–193 基线 4815 逐个亲跑全过计数不变，
  含 phase194 合计 4861/4861 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）；相关
  既有测试 test_machine/test_permission/
  test_worktree/test_blob2 rc=0。TMPDIR 钉
  .tmp-build194 并清理，_build-sq 未提交。
- 未验证/诚实界：服务端无声明索引时 row_get
  仍是表扫描（只是不过线全表），daemon 不主动
  声明 domain 索引（文件里已声明才走索引），
  索引路径的读放大未在本段实测；重复键下
  解析失败的首行读作缺席（旧 filter_map+find
  会跳到后续重复行，PK 族无重复键、未构造
  该形状验证）；fk 改按父表首列名 keyed，
  父表列名漂移时报 no such column（旧全表扫
  按首格比对不报），未构造漂移 fixture；
  真实 opencode.db 本体差分、FTS 真实语料
  同序、真断电、Windows 未验（同前段）；
  不声称 lion 合并门槛满足。

## 第一百九十五阶段（2026-12-26，FTS 持久索引 + bm25 daemon op：sidecar 落盘、增量 diff 更新、fts_bm25/fts_stats、薄客户端与内嵌双路径）

- 现状缺口（修前红 3/32）：phase180 daemon FTS
  每查询 O(源表) 扫描、tf-idf 形评分、无持久
  索引、无 bm25 op、无薄客户端封装。新模块
  lib/duck_fts.ml 承接注册表 `_duck_fts`
  （name/src_table/src_column）与全部 FTS 语义，
  daemon 与内嵌共用同一实现。
- 持久索引：每索引一份倒排 posting
  （term -> doc -> token 位置）落 sidecar 文件
  `<db>.ftsidx`（原子 tmp+rename+fsync 文件与
  目录），内含源行指纹（表/列 + 有序行内容
  digest）。首次使用仅当指纹与活源行逐字一致
  才加载 sidecar；损坏/截断/过期/异源一律从
  源表重建并回写，绝不静默错结果——sidecar
  是缓存，源表是真相。格式为 magic+digest 头
  + OCaml Marshal payload（256MiB 上限、digest
  校验后才 unmarshal），是同二进制缓存格式、
  非互换格式。落盘 best-effort：目录只读时
  搜索仍以内存索引正确作答、下个进程重建，
  fts_stats 的 persisted 位报告上次落盘是否
  成功。
- 增量更新：每次使用把活行与已索引 doc key
  （行内容 digest + 重复出现序）做 diff，只对
  新增/删除 doc 增删 posting（改一行 =
  一删一增），随后回写 sidecar；重复行是
  独立 doc、空 body doc 计入语料统计。事务
  回滚、batch 未提交、db 与 sidecar 落盘之间
  崩溃，都由下次使用的 diff/指纹检查自愈。
  fts_create 立即建索引落盘，fts_drop 同步
  移除 sidecar 条目。daemon 搜索走共享读锁、
  manager mutex 串行化索引同步/落盘；内嵌
  持有 Duck_fts.manager 同样增量，一次性
  search_embedded 则走 sidecar 加载/重建。
- bm25 op：新 `fts_bm25 name query [limit]`
  回 sqlite 符号 bm25 分（负数、升序即
  `ORDER BY bm25(ft)` 序）；`fts_search` 保
  phase180 payload 形、改 bm25 序 + 正的
  bm25 模长分；新 `fts_stats name` 回
  `[docs; terms; last_added; last_removed;
  source; persisted]`（source =
  sidecar/build/sync/cache）。两 op 均读 op、
  可进 batch（read-your-writes）。评分是单列
  FTS5 bm25（权重 1.0）：逐叶 df/idf（下限
  1e-6）、k1 1.2/b 0.75、tf 饱和内权重、
  文档长 token 数、语料统计 over 全部源行；
  查询形同 phase180（隐式 AND、`term*` 前缀
  叶、`"phrase"` 短语叶，重复叶逐次计分），
  同分按源行序。薄客户端 Duck_client.
  fts_search/fts_bm25/fts_create/fts_drop/
  fts_list/fts_stats 解析 payload，畸形回复
  classified other。
- bm25 同序差分：合成 12 文档语料、10 查询
  （单 term/AND/前缀/短语/高 df 词 the 与
  qui* 的 idf 下限形），期望序与分数由
  python3 sqlite3 3.45.1 FTS5 `bm25(ft)` 在
  测试侧生成并以 fixture 钉入
  test_duck_phase195（产品代码不 spawn
  sqlite3、不含 sqlite 依赖）；daemon
  fts_bm25 序与分逐项对齐（容差 1e-6 相对），
  内嵌路径同序同分。增量增/改/删后 fixture
  序不变、stats last_added/last_removed 只
  计变化 doc；损坏/截断/缺失/过期 sidecar
  四形均重建且结果正确，heal 后 stats
  source=sidecar。
- 新增 test_duck_phase195 43/43 ok。
  phase19–194 基线 4861 逐个亲跑计数不变
  （首轮 phase77 计时形
  `worst bulk save far below compaction cost`
  在负载下抖动 1 红、单独重跑 18/18），含
  phase195 合计 4904/4904 ok/0 fail。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon）。
  TMPDIR 钉 .tmp-build195 并清理，
  _build-sq 未提交。
- 未验证/诚实界：分词仍 ASCII 折叠（>=128
  字节在 token 内、CJK 连串一 token）、无
  stemming/变音折叠，bm25 差分只钉 ASCII
  语料（该面与 FTS5 unicode61 一致）；单列
  索引、权重恒 1.0，无多列/列权重/boolean
  OR/NOT/NEAR 语法（session_search 的内存
  索引与 OPENCODE_DUCK_FTS=scan 逃生口本段
  未动、未持久化）；每次使用仍读源表行做
  diff（O(源表) 行读、posting 更新只碰变化
  doc），无 change-feed 驱动的零读同步；
  前缀叶遍历词表；sidecar Marshal 格式跨
  OCaml 版本/二进制不保证（指纹/digest 不
  合即重建）；真实 opencode.db 本体差分、
  FTS 真实语料同序、真断电、Windows 未验
  （同前段）；不声称 lion 合并门槛满足。

## 第一百九十六阶段（2026-12-26，批量存在性/行哈希读 op：row_exists_many / lookup_many / list_key_hashes、薄客户端与内嵌双子、万级实测）

- 现状缺口（修前红 28/49：三 op 均未知 op，
  万级 key 存在性/哈希只能逐个 row_get 往返
  或全表 row_list；拒绝形检查因 unknown-op
  同为 other 而空过）。新模块 lib/duck_lookup.ml
  为共享核心，daemon op 与内嵌双子共用同一
  实现，daemon/off 同结果。
- daemon 协议新 op：`row_exists_many table
  nkeys col... ntuples (cell.../tuple)` 回
  `[ntuples; "0"/"1"...]`；`lookup_many` 同参
  回 `[ntuples; 每 tuple "0" | "1" hash]`；
  `list_key_hashes table nkeys col...
  [offset limit]` 回 `[total; returned; nkeys;
  每行 keycells... hash]`，行序、重复键逐行
  保留（sync 清单形），缺省 offset 0 / limit
  上限 100000，total 恒回全表行数供分页终止。
  缺席不造行/不造哈希，请求序与重复 tuple
  保留，首个全键匹配行胜（phase194 语义）；
  未知表/列 classified other 且消息与既有 op
  逐字一致（`no such table: X` / `no such
  column: X`）；零键列、坏 cell、截断帧、
  tuple 数超 100000 上限、limit 不在
  1..100000、offset 负数均 other 拒绝（零
  tuple 允许，同 row_get_many）。三 op 均读
  op（共享锁）、可进 batch、事务内可用
  （read-your-writes、回滚后缺席已验）。
  服务端首键列有声明索引时逐 tuple 探索引，
  无索引时单扫建哈希 O(rows+tuples)（不做
  tuples×rows）；list_key_hashes 每页 O(rows)
  物化计数切片，大表分页逐页重扫。
- 行哈希：MD5 hex（32 小写 hex） over 规范
  cell 编码——每 cell 为帧字段形（`N` /
  `I<decimal>` / `T<text>`）加 4 字节大端
  长度前缀、按列序，含键 cell 本身。选
  stdlib Digest MD5：跨进程/重启/OCaml 版本
  稳定（Hashtbl.hash 与 Marshal 不保证）、
  C 实现快；是 sync 变更检测哈希、非安全
  原语——蓄意 MD5 碰撞会读作「未变」，敌手
  可控行内容时勿用。长度前缀使 cell 边界
  无歧义（"ab"+"c" 与 "a"+"bc"、Int 1 与
  Text "1"、Null 与空串哈希两两不同，测试
  以独立构造的规范字节钉 known vector）。
- 薄客户端 helper：Duck_client.exists_many /
  lookup_many / list_key_hashes（解析 payload、
  畸形回复 classified other），缺表建表 parity
  与 get_rows_many 一致（只认精确
  no-such-table 才建后重试、corrupt/io 直通，
  新表读全缺席/total 0）；内嵌双子
  exists_many_embedded / lookup_many_embedded /
  list_key_hashes_embedded 直接对嵌入 db 跑
  同一 Duck_lookup 核心 + 同一缺表建表（调用
  方负责落盘），与 daemon 结果逐项相等已验
  （含 workspace 索引表路径）。
- 万级实测（合成 big 表 10000 行、3 列、
  payload 64B/行、无声明索引，daemon 本机
  socket，帧字节为响应帧全长、耗时均值）：
  row_list 全表 908919 字节、约 18.7 ms/call
  （5 次均值）；逐个 row_get ×10000 合计
  1158890 字节、约 5645 ms 总耗时；
  row_exists_many(10000) 一帧 50024 字节
  （约为全表 1/18、逐个往返合计 1/23）、
  约 14.3 ms/call（20 次均值，约为逐个往返
  1/400）；lookup_many(10000) 410024 字节
  （约为全表 45%）、约 27.7 ms/call；
  list_key_hashes 全表 490038 字节（约为
  全表 54%）、约 16.6 ms/call。无索引时
  服务端仍单扫全表建哈希，lookup/list 的
  耗时与 row_list 同量级（省的是字节与往返
  数、不是服务端扫描）；耗时随负载浮动，
  字节确定，测试只断言字节比
  （exists <1/10 全表且 <1/10 逐个合计、
  lookup/list < 全表），不断言耗时比。
- 新增 test_duck_phase196 59/59 ok（协议
  序/缺席/重复/复合/未知表列/畸形帧/超上限、
  batch、事务、行变更哈希变、万级实测、
  哈希 known vector、客户端 helper、内嵌
  双子等价）。phase19–195 基线 4904 逐个
  亲跑计数不变，含 phase196 合计
  4963/4963 ok/0 fail。lib+bin 构建 rc=0
  （4.14.1 -j2，含 pty_daemon）。TMPDIR 钉
  .tmp-build196 并清理，_build-sq 未提交。
- 未验证/诚实界：哈希是 MD5 变更检测、
  非抗碰撞安全原语（见上）；无声明索引时
  服务端 O(rows) 扫描不省（daemon 不主动
  声明 domain 索引，同 phase194），索引路径
  只在 workspace 小表验语义、万级索引读
  放大未实测；list_key_hashes 分页逐页
  O(rows) 重扫、无游标快照（分页期间并发
  写可致页间重复/漏行，total 只报当页时刻
  行数）；tuple/页上限 100000 是帧界诚实界
  （超限 other 拒绝、调用方分片），未验
  100000 满额帧的内存峰值；重复键下首行
  胜（同 phase194，PK 族无重复）；真实
  opencode.db 本体差分、FTS 真实语料同序、
  真断电、Windows 未验（同前段）；不声称
  lion 合并门槛满足。

## 第一百九十七阶段（2026-12-26，daemon 接 sealed 加密模式：DUCKDB8 信封、machine/user-key 双因子、薄客户端 env 传参）

- 缺口与红 fixture：此前 daemon 只认明文
  DUCKDB 文件，独立原型的 sealed 加密模式
  （duck-standalone ENCRYPTION.md）未接 daemon，
  加密库 daemon 打不开。先写
  test_duck_phase197（合成数据/合成口令），
  修前构建红（Unbound module Duck_sealed），
  修后 40/40 ok。
- 新模块 lib/duck_sealed.ml：与原型逐字节兼容
  的 DUCKDB8 信封——magic、模式位、PBKDF2
  迭代数（默认 120000）、salt、verifier
  （已知常量的 AES-256-GCM 密文，验钥在碰
  数据帧之前）、逐帧记录（flags
  compressed/encrypted/segment + 原长 + 存长
  + nonce/tag）。段帧先 zlib-1 压缩后
  AES-256-GCM 加密（压后不更小存原文），
  journal 帧不压但加密；unseal 逐字重建明文
  DUCKDB 字节，明文文件 unseal 为自身（旧
  明文库照读）。四模式 machine / user-key /
  machine+user-key（双因子共同派生、缺一
  不可、与单因子不等价，材料域分隔与原型
  一致）/ none（信封无加密）。本构建无任何
  内嵌密钥：因子全部由操作者经 env/密钥
  文件提供。算法全走 libcrypto/libz C stubs
  （duck_stubs.c 新增，lib/dune 链接
  -lcrypto -lz），不自研算法。
- daemon（lib/duck_serve.ml）：文件头权威。
  已有 sealed 文件以其模式打开（env 模式
  若设须与头一致，否则统一拒绝），启动时
  先验钥、失败不起 socket；已有明文文件
  即使设了 sealed 模式 env 也照旧明文服务
  （不静默转换，转换走显式 duck seal）；
  新文件仅当配置非 none 模式时创建为
  sealed。服务期间明文只落在私有临时目录
  的 work 文件（0700 目录、0600 文件、优先
  /dev/shm），每次 commit 先存 work 文件再
  整体重封（新 salt/nonce）原子 rename 覆盖
  sealed 路径，ack 仍在落盘之后；batch 失败
  reload 重新 unseal 回滚。FTS sidecar 随
  work 文件进私有目录，sealed 文件旁不落
  明文倒排索引。信号/shutdown/正常返回均
  清理临时目录。
- 因子接口（env/文件，绝不 argv）：
  OPENCODE_DUCK_SEALED_MODE（新文件模式/
  与已有头须一致）、OPENCODE_DUCK_KEY_FILE
  （0600 文件、去一个尾随换行，优先于
  OPENCODE_DUCK_KEY）、OPENCODE_DUCK_KEY、
  DUCK_MACHINE_ID（覆盖机器码，原型兼容，
  供模拟/测试；缺省读 /etc/machine-id、
  /var/lib/dbus/machine-id、hostname）。
  无 --key 参数：argv 在 /proc/<pid>/cmdline
  世界可读，env 在 /proc/<pid>/environ 仅
  同用户/root 可读，密钥文件靠文件权限；
  推荐密钥文件。真 daemon 进程读钥后清掉
  自身 env 中的 OPENCODE_DUCK_KEY，子进程
  不继承；密钥不进 daemon 日志（真进程
  冒烟亲核 cmdline 与日志均无钥）。
- 错误语义统一：错口令、错机器码、缺因子、
  模式与头不一致、篡改、信封结构损坏全部
  classified corrupt + 同一消息
  `file is not a database (incorrect key,
  passphrase, or machine binding)`，不泄露
  哪个因子错。配置错误（模式名非法、密钥
  文件不可读、新建 user-key 库未给钥）是
  other 且不回显密钥值。
- 薄客户端（lib/duck_client.ml）：auto 拉起
  daemon 的 spawn 环境抽为 spawn_env，sealed
  四变量随其余 env 透传给 daemon，argv 恒
  为 `duck serve <file> <sock>` 不带钥；
  已在跑的 daemon 经 identify 复用，其打开
  时的因子为准（客户端后续 env 变化不
  影响已开 daemon）。auto + sealed 合成
  端到端已验（fork daemon、kv 读写、落盘
  仍 sealed）。
- CLI：`duck seal <db> [dst]`（模式 env、
  缺省 machine，原地原子转换）、
  `duck unseal <db> [dst]`（导出明文，
  换机迁移路径：旧机 unseal、新机 seal；
  原型 rebind 的等价两步）、
  `duck sealed-info <db>`（无钥报
  mode/iters/frames/compressed）。错钥
  unseal 退出 1 且文件不动。
- 新增 test_duck_phase197 40/40 ok（信封
  往返逐字、明文标记不可见、三模式+双因子
  错/缺/篡改统一消息、daemon 错钥/缺钥/
  错机器码/模式不一致统一拒绝、env 与
  密钥文件开库、写后仍 sealed 且重开可读、
  明文兼容与不静默转换、新建 sealed、
  batch 回滚、FTS 无明文 sidecar、none
  信封、CLI seal/unseal/info、auto 透传、
  spawn_env）。真进程冒烟（main.exe duck
  serve 双因子新库、kv 读写、SIGTERM 退出
  0 且 socket 清理、错钥重启退出 1 统一
  消息、cmdline/日志无钥）亲跑通过。
  phase19–196 基线 4963 逐个亲跑计数不变
  （首轮 phase77 一项抖动 17/18，单独重跑
  两次均 18/18），含 phase197 合计
  5003 ok。
  lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon）。TMPDIR 钉 .tmp-build197
  并清理，_build-sq 未提交。
- 未验证/诚实界：每次 commit 整体重封
  O(文件大小)（原型同级中转限制的 daemon
  版；增量 journal 加密未做，写放大未测）；
  明文 work 文件在 daemon 存活期存在于
  私有临时目录，kill -9/断电后残留不自动
  清（/dev/shm 优先降低落盘面）；与原型
  二进制互读按信封格式逐字段对齐构造，
  未运行原型二进制交叉验证；机器码强度
  防随手拷贝、不防读到 machine-id 的针对
  性攻击；内嵌（OPENCODE_DUCK_DAEMON=off）
  路径不打开 sealed 文件（daemon 是 sealed
  的打开路径，off 下读 sealed 仍按损坏/
  不支持拒绝、不静默清空）；新增运行时
  依赖 libcrypto/libz（无此库平台 sealed
  拒绝、明文路径不受影响），Windows 未验
  （同前段）；真实 opencode.db 本体差分、
  FTS 真实语料同序、真断电未验；不声称
  lion 合并门槛满足。

## 第一百九十八阶段（2026-12-26，双二进制打包准备：独立 duck 二进制 + stage 三二进制守卫）

- 缺口与红 fixture：此前 daemon 只能经
  `opencode duck serve` 拉起，release stage 只放
  opencode + sqrequest。修前亲核：bin/duck_main.ml
  不存在、build.sh 无 duck stage 条目、bin/dune 无
  public_name duck、spawn 无同目录优先逻辑，四项
  全缺。
- 独立 duck 二进制：bin/duck_main.ml 薄壳
  （public_name duck），全部命令走同一
  Duck_cli.run（serve/stop、恢复族、
  pragma/analyze/reindex、sealed），与
  `opencode duck ...` 一份语义、不复制实现；
  前导 `duck` token 可选剥离，`duck serve` 与
  phase190 的 `<exe> duck serve` 两种 argv 形都
  可用。链接只拉 duck 相关单元（Duck_db/
  Duck_serve/Duck_client/Duck_cli/Duck_sealed/
  Duck_fts/Duck_lookup/Duck_backend/Json），不带
  ococ 全体。
- auto 拉起优先独立二进制
  （Duck_client.resolve_daemon_exe）：顺序为
  OPENCODE_DUCK_DAEMON_EXE 覆盖（argv 形不变）>
  同目录 standalone `duck`（Windows `duck.exe`，
  须为可执行普通文件，argv `<duck> serve ...`）>
  自身 `duck serve` 回退。选择不静默：
  spawn_default 在 exec 前把所选可执行文件写进
  `<duck 文件>.daemon.log`，回退时明记
  standalone 未找到；hello + identify 校验照旧，
  错的同目录二进制不能静默服务错库。显式 socket
  /off 语义不变。
- 打包与守卫：release/build.sh 构建
  bin/duck_main.exe 并 stage 为 duck[.exe]（与
  opencode、sqrequest 同 package/bin），glibc
  地板检查、strip、debug 产物、package.json bin、
  linux tar 与 windows zip 成员、checksums 全含
  duck；lib/release.ml binary_package_json 同步
  三二进制。守卫抽为 release/stage-guard.sh
  （build.sh 调用）：stage 内出现
  sqlite3/sqlite3.exe 仍报错（phase174），且
  opencode/duck/sqrequest 任一缺失或不可执行即
  明确报错 exit 1。install.sh 下载与本地两条
  路径都把同目录 duck 一并装入（旧 tarball 无
  duck 时跳过，兼容）。未发 Release、未上传。
- 体积实测（本机 linux-x64，4.14.1）：dev 构建
  duck 6,452,424 B，strip 后 3,732,680 B；
  release profile 5,891,360 B，stage 内 strip 后
  3,170,472 B（同 stage opencode strip 后
  30,493,480 B、sqrequest 1,694,600 B）。ldd
  （dev）：libcrypto.so.3、libz.so.1、libm.so.6、
  libc.so.6、ld-linux；release 另有
  libdl/libpthread/libutil（workspace 链接旗）。
  三二进制 max GLIBC 符号均为 2.29（地板 2.31
  内）。无 sqlite 链接。
- 隔离冒烟（合成数据）：release/build.sh
  --out 临时目录 rc=0，stage guard ok，tar 成员
  package/bin/{opencode,duck,sqrequest} +
  package.json 三 bin；隔离 HOME 下 stage 内
  opencode 无 env `session list` rc=0，
  daemon.log 明记 standalone duck 拉起、退出后
  socket 清理；opencode 单独拷贝（无同目录
  duck）同跑 rc=0，log 明记回退 self duck
  serve。独立 duck serve 合成库 + 薄客户端 kv
  往返、错库 stop 拒绝且 daemon 仍活、duck stop
  清理在 phase198 测试内亲跑。
- 新增 test_duck_phase198 35/35 ok（打包形状、
  stage 守卫正反例：齐全过/缺 duck 拒/不可执行
  拒/捆绑 sqlite3 拒、exe 解析五形、独立二进制
  存在/体积/ldd 只报不断言脆弱数字、standalone
  serve 往返与错库拒绝与 stop、auto 同目录优先
  与缺失回退端到端及 log 明记；独立 exe 检查须
  先构建 bin/duck_main.exe）。phase174 断言同步
  三二进制、计数不变 16/16。phase19–197 基线
  5003 逐个亲跑计数不变（phase77 计时抖动批量
  两次 17/18、单独重跑 18/18），含 phase198
  合计 5038 ok。lib+bin 构建 rc=0（4.14.1 -j2，
  含 pty_daemon 与 duck_main）；test_release2/
  test_release3 rc=0。TMPDIR 钉 .tmp-build198
  并清理，_build-sq 未提交。
- 未验证/诚实界：Windows/darwin 真机未跑
  （duck.exe 命名与 zip 成员只验脚本层）；不做
  PATH 查找（只认同目录 + env 覆盖，防误认无关
  duck）；ococ 内仍保留 `duck serve` 回退与
  内嵌路径（本阶段是打包准备，未删回退、未把
  ococ 瘦身）；install.sh 对旧 tarball 的 duck
  为可选搬运；真实 opencode.db 本体差分、FTS
  真实语料同序、真断电、bear 真实图未验；不
  声称 lion 合并门槛满足。

## 第一百九十九阶段（2026-12-26，exec/query 桩与 set_backend 残留清理审计）

phase170–177 删 sqlite 回退后残留全仓审计（lib/bin/
test 定义与调用方逐个清点），结论分三类。删死机制：
Sqlite_store.ensure_open 与 Duck_backend.override 全仓
零调用方，删除；backend 选择机制（Duck_backend 的
backend 类型/backend_override/set_backend 与 Kv 的
backend/set_backend/extract_db_arg 别名）唯一活语义是
显式 --db duck 胜 OPENCODE_KV_BACKEND=sqlite，改线为
窄标记 note_explicit_duck（extract_db_arg 返回 bool、
cli 记录、env_error 读取），不再有可选 backend 值；
64 个 phase 测试 154 处 set_backend 调用机械改
note_explicit_duck true/false，phase26/175 的 extract
期望改 bool、phase72–74 的 exercise 参数改 explicit，
计数不变。明记保留：Sqlite_store.exec/query/query_one
removed 桩 lib/bin 调用方为零，但 phase27/132/170/
175/177 守卫与主测试集 28 文件断言 removed-backend
错误语义，删桩是改可观测 API 而非删死代码（phase177
评估复核仍成立），保留并由 phase199 守卫钉住 lib
域文件零调用；Session_store.set_backend 是
Store_wiring 装懒 session 后端的活代码、非残留，
保留。--db sqlite 与 env sqlite 明确报错指引 duck、
显式 --db duck 胜 env，行为不变；不恢复 sqlite 回退。
修前复现：新守卫对旧代码 24/35（待删机制 11 红），
改后 35/35。
- 新增 test_duck_phase199 35/35 ok（死机制删除源码
  守卫、exec/query/query_one 保留与域文件零调用、
  Session_store.set_backend 活代码守卫、extract
  sqlite/=sqlite 拒/duck/缺省/bogus、env sqlite 拒、
  合成 kv duck 往返、无 sqlite 文件）。
- phase19–198 基线 5038 逐个亲跑全过、计数不变
  （phase77 首跑 18/18），含 phase199 合计 5073 ok。
  lib+bin 构建 rc=0（4.14.1 -j2，含 pty_daemon 与
  duck_main）；显式 sqlite 子集 10/10 rc=0；CLI 烟测
  --db sqlite rc=1、env sqlite rc=1、env sqlite +
  --db duck rc=0、--db duck --help rc=0。TMPDIR 钉
  .tmp-build199 并清理，_build-sq 未提交。
- 未验证/诚实界：exec/query/query_one 桩按上记保留
  理由未删（主测试集全量未跑，只跑子集 10 个与
  phase19–199）；未入 dune 的孤儿 test_duck_*.ml 仍
  提 Kv.Sqlite/set_backend（不构建，未改）；真实
  opencode.db 本体差分、FTS 真实语料同序、真断电、
  bear 真实图未验；不声称 lion 合并门槛满足。

## 第二百阶段（2026-12-26，孤儿 test_duck_*.ml 审计收尾）

phase199 未验证项收尾：test/ 下 196 个 test_duck_*.ml
中 181 个（phase19–199）在 dune，15 个 phase3–17 的
standalone 孤儿从未入 dune、仍提已删的
set_backend/Kv.Sqlite/Duck_backend.Sqlite 等旧名。
逐个处置如下（复现：新守卫对旧盘面 3/15，12 红）。

- 入 dune 复活 1 个：test_duck_db（Duck_db 有界引擎
  + kv + 持久化，phase2 起）。它不提任何已删旧名，
  只加 `open Ocaml_opencode_lib` 与 dune 条目；
  一处语义漂移更新：压实节原断言「log 超过
  snapshot 即重写」，该触发 phase47 已退役，改按
  现行规则设 set_journal_compaction 小阈值后 idle
  save 触发压实，界不变。亲跑 67/67 ok，计数单列、
  不并入 phase19–199 基线。
- 删除 14 个双后端孤儿：它们全部是 explicit
  sqlite 与 duck 双路径对照（经
  test/sqlite_store_stub.ml 把 Sqlite_store 打桩
  standalone 编译），且断言 --db sqlite 强制走
  sqlite；sqlite 回退 phase170–177 已删、
  set_backend 机制 phase199 已删、--db sqlite 现
  明确报错，复活须整份改写为 duck-only 且与后续
  phase 覆盖重复，故删除。逐个覆盖映射：
  test_duck_kv（phase3，kv 域 phase107/124/132/
  170–176/182–199 与 test_duck_db 引擎层）；
  test_duck_tables（phase4 machine/account_state，
  phase73/122/133/188/189）；
  test_duck_perm_event（phase5 permission/
  event_sequence，phase116/117/130/187–189）；
  test_duck_session_message（phase6，
  phase104/109/114/121/123–128）；
  test_duck_session_v2（phase8，phase20–24/42/46/
  53/61/64/70/72–74/88–99/102–133 等）；
  test_duck_search（phase9 降级搜索，FTS 同序
  phase61/70、搜索域 phase123/177/187）；
  test_duck_project_workspace（phase10，
  project phase113/114/186、workspace
  phase133/187/188）；
  test_duck_pd_worktree_space（phase11，
  project_directory phase133/186、worktree
  phase115/171、space phase120/189/190）；
  test_duck_instruction_inbox（phase12，
  instruction phase111/184/190、inbox
  phase112/185/187）；
  test_duck_blob_job（phase13 instruction_blob/job，
  blob 族 phase108/109/183、job phase133/185）；
  test_duck_account_event_asset（phase14，
  account/event phase133/188、asset
  phase133/185）；
  test_duck_artifact_blob（phase15，
  artifact phase117/187/188、blob 族
  phase108/109/183）；
  test_duck_codemode_repl（phase16，
  phase110/186）；
  test_duck_session_part（phase17，
  phase133/185/186）。
  --db sqlite 拒绝语义由 phase26/175/199 守卫。
- 连带删除 test/sqlite_store_stub.ml（2187 行）：
  唯一使用者就是上述 14 个孤儿，删后全仓零引用。
- 新增 test_duck_phase200 计数守卫 15/15 ok：
  test_duck_*.ml 全部入 dune 或在白名单明记
  （白名单现为空、条目须在本文档有记录）、孤儿数
  为零、dune 无幻影 duck 名、文件数 = dune duck
  数 + 白名单数、旧名（set_backend (Some、
  set_backend None、Kv.Sqlite、Duck_backend.Sqlite、
  Kv.Duck、Duck_backend.Duck、sqlite_store_stub）
  在全部 test_duck_*.ml 零残留、stub 文件已删。
- phase19–199 基线 5073 逐个亲跑全过、计数不变
  （首轮批量 phase77 计时抖动 1 红、整轮重跑全过），含 phase200 新增 15
  与复活 test_duck_db 67，duck 测试合计 5155 ok。
  lib+bin 构建 rc=0（4.14.1 -j2，含 pty_daemon
  与 duck_main）。TMPDIR 钉 .tmp-build200 并清理，
  _build-sq 未提交。
- 未验证/诚实界：删除的 14 个孤儿其 duck 半边
  断言未逐条与后续 phase 做行级对账，覆盖映射
  按域文件引用核实（上表），个别早期边界断言
  可能只在孤儿里有、随删除一并退役；主测试集
  全量未跑（只跑 phase19–200 与 test_duck_db）；
  真实 opencode.db 本体差分、FTS 真实语料同序、
  真断电、bear 真实图未验；不声称 lion 合并
  门槛满足。

## 第二百零一阶段（2026-12-26，sealed 增量 journal 加密：commit 只追加加密帧，替代每次整体重封）

- 缺口与红 fixture：phase197 每次 commit 整体
  重封 O(文件大小)（新 salt、原子 rename）。
  先写 test_duck_phase201 红 fixture（合成
  200 行 × 8KiB 不可压填充、user-key
  iters=1000）：plain 1,644,664B、sealed 基
  1,657,544B，5 次小 kv_set commit 每次
  inode 都变（整封重写约 1.66MB）、耗时
  0.662s，inode 稳定断言红（3/4）。
- 格式（DUCKDB8 信封内扩展，magic/模式位/
  PBKDF2/salt/verifier 不变）：sealed 文件 =
  信封头 + 基础段（phase197 整封的逐帧记录，
  flags bit3=0）+ 追加式 journal 帧（bit3=1；
  bit0 compressed、bit1 encrypted 语义同基础
  帧，bit2 segment 永不置）。journal 帧布局：
  flags(1) + payload 原长 u32 + 存长 u32 +
  序号 u32（1 起、压实后重置）+ 明文基长
  u64，加密时加 nonce(12)+tag(16)，然后存
  payload。payload 明文 =
  MD5(delta)(16) + 序号 u32 + 明文基长 u64 +
  delta；delta > 4KiB 时先 zlib-1（压后不更
  小存原文）再 AES-256-GCM（session 派生钥、
  每帧独立随机 nonce；内层序号/基长副本使
  GCM 一并认证它们，外层副本使 torn 尾与
  篡改在解密前可分）。帧开销加密 77B、none
  49B。基础帧后出现基础记录、序号/基长链
  断裂、MD5/GCM 不符、错钥/错机器码/缺因子
  全部同一统一错误
  `file is not a database (incorrect key,
  passphrase, or machine binding)`，验钥仍在
  碰数据帧之前（verifier 先行）。
- daemon commit 路径（lib/duck_sealed.ml
  session）：session 缓存派生钥（仅内存，与
  已持有的 passphrase 同敏感级，不进
  argv/日志/磁盘）、已提交明文长、work 文件
  inode、sealed 文件长与 journal 统计。work
  文件同 inode 增长（Duck_db journal append
  的常态）即纯追加 delta：只读 delta、追加
  一帧、fsync 后才 ack，commit IO O(delta)；
  零增长 commit 零写。压实口径（整封重写、
  新 salt、原子 rename、journal 归零）触发于
  任一：journal 已达 1024 帧或 8MiB（与明文
  journal 缺省阈值一致，提交前检查，故
  journal 至多超限一帧）、单 delta 超 8MiB、
  work 文件非追加变化（快照重写换 inode 或
  缩小）、首 commit（新库建基）。整封保留原
  iters。追加前以 fd fstat 核 sealed 长与
  session 记录一致（外部改动拒绝、reload
  重同步）；追加写失败 best-effort 截回原长
  且 session 状态不推进。
- 打开/重放/崩溃口径：验钥后按序重放
  journal 帧到 work 文件。torn 尾帧（帧头
  完整自洽但 payload 不全，或帧头本身不全：
  append 中途崩溃、ack 在整帧 fsync 之后故
  必未 ack）读时丢弃、daemon 打开/reload 时
  截断 sealed 文件到最后完整帧后才服务
  （错钥永不触发截断），与明文 DUCKDB
  journal torn 尾同口径；已 ack 写（完整帧
  已 fsync）kill -9 后存活，未 ack 完整帧
  可能重放可见（may-or-may-not，同明文
  journal）。截断进基础段是统一拒绝。
  诚实界（WAL 通例）：文件恰在帧界被截、或
  帧中截断（与崩溃不可区分）回滚到最后
  完整帧；整文件换回旧副本无外部锚不可
  检。旧 DUCKDB8 整封文件（phase197/原型）
  照读，首个追加 commit 直接在其后加
  journal 帧升级（基础段逐字保留）；旧构建
  读带 journal 的文件会以统一错误拒绝
  （flags 未知位），不静默误读。
- 兼容不变：明文文件照旧明文服务不静默
  转换；none 模式信封无加密、journal 帧靠
  MD5+序号/基长链查损坏（无钥不防伪造）；
  因子接口（OPENCODE_DUCK_SEALED_MODE /
  OPENCODE_DUCK_KEY_FILE / OPENCODE_DUCK_KEY /
  DUCK_MACHINE_ID，不走 argv）与统一错误
  不变。CLI sealed-info 增报
  journal_frames/journal_bytes/torn_bytes；
  unseal 导出重放后明文（torn 尾丢弃）；
  seal 仍产基础段整封。info_bytes 增
  journal 统计并校验序号/基长链（无钥结构
  扫描，密码学有效性仍归 unseal）。
- 新增 test_duck_phase201 30/30 ok（红
  fixture 转绿：5 小 commit 每帧增长 139B
  = 62 delta + 77 开销、inode 稳定、耗时
  0.070–0.132s；info/meta 结构与旧文件原地
  升级、错钥/帧篡改/序号篡改统一拒绝且
  daemon 不起 socket、torn 尾丢弃+截断+
  已 ack 存活+恢复后追加重放、截断进基础
  段统一拒绝、session 追加开销/零 delta
  零写/帧数与字节压实/snapshot 重写整封、
  none journal 与 MD5 查篡改、kill -9
  daemon 后 ack 写存活、CLI info/unseal、
  明文兼容）。phase197 40/40 不变。
  phase19–201 与 test_duck_db 逐个亲跑合计
  5185 ok 全过（5155 基线 + 新增 30，
  phase77 单独重跑 18/18）。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon 与
  duck_main）。真实二进制隔离 HOME 冒烟
  （duck_main serve 新 sealed 库、kv 两写
  第二写追加 142B journal 帧且 inode 稳定、
  sealed-info 报 journal_frames=1、SIGTERM
  rc=0、错钥重启 rc=1 统一错误）通过。
  TMPDIR 钉 .tmp-build201 并清理，
  _build-sq 未提交。
- 未验证/诚实界：明文 work 文件残留、
  真断电、Windows 未验等沿用 phase197；
  帧界截断回滚与整文件旧副本替换不可检
  （上记）；派生钥驻 daemon 内存（进程
  dump 面与 passphrase 同级）；压实阈值为
  固定口径（session 级 setter 供测试/调
  优，无 env 接口）；与原型互读仍未运行
  原型二进制交叉验证（原型无 journal 帧，
  带 journal 文件原型读不了、基础段文件
  互读同 phase197）；真实 opencode.db 本体
  差分、FTS 真实语料同序未验；不声称
  lion 合并门槛满足。

## 第二百零二阶段（2026-12-26，FTS 分词 CJK/unicode 扩面：unicode61 remove_diacritics 2 折叠 + CJK bigram/unigram 交错，sidecar DUCKFTS2）

- 现状缺口（修前红 50/67）：phase195 的
  Duck_fts.tokenize 只做 ASCII 折叠，>=128
  字节留在 token 内——CJK 连串是一个 token
  （子串/单字查询查不到）、变音词只能以原形
  命中（cafe 查不到 café）、非 ASCII 大小写
  不折叠。bm25 差分只钉 ASCII。本段只改
  duck_fts 的分词面（daemon fts_search/
  fts_bm25 与内嵌双子共用），session_search
  内存索引与 sqlite_file 的 MATCH/导出分词
  未动。
- 新分词：分类与折叠直接复用 phase66/74/75
  在 Sqlite_file 里的 unicode61 表
  （fts_is_token_cp 默认 categories、
  fts_fold_cp 2 即 remove_diacritics 2、
  fts_is_dropped_mark 组合记号丢弃、非法
  UTF-8 字节作分隔符逐字节重同步），即
  大小写折叠 + 拉丁变音去除（é→e、ü→u、
  ñ→n、ç→c，预组合与组合记号两形同归），
  与 sqlite `unicode61 remove_diacritics 2`
  同口径。CJK 层是 sqlite 没有的扩面：
  汉字（含扩展 A–E 与兼容区）/平假名/片
  假名（含半角）/谚文音节与字母/注音/部首
  的连串按交错 unigram+bigram 发射
  （c1, c1c2, c2, c2c3, …, cn），非 CJK
  token 字符与 CJK 互相截断连串，中英混排
  按段交替。索引侧与查询侧同一 tokenize
  函数：子串查询靠自身 bigram+unigram 隐式
  AND、单字查询靠 unigram 兜底、短语查询
  靠交错序列在连续位置上逐项对齐（跨段
  非相邻短语不命中），前缀叶照旧。bm25 的
  文档长/df/tf 随新 token 一致统计（CJK
  文档长约为字数两倍减一，纯拉丁文档长
  不变）。
- sidecar 版本：magic 由 DUCKFTS1 升
  DUCKFTS2，指纹同时带分词版本串
  tok2-unicode61rd2-cjkbigram；旧分词
  sidecar（magic 不合或指纹不合）一律忽略
  并从源表重建回写，不静默错结果，口径同
  phase195 的损坏/过期 sidecar。测试把新
  sidecar 的 magic 原地降回 DUCKFTS1（payload
  digest 仍有效）验证 source=build 重建、
  结果正确、回写后 source=sidecar。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 FTS5 tokenize='unicode61
  remove_diacritics 2' 生成、fixture 钉入
  test_duck_phase202，产品代码不 spawn
  sqlite3）：合成 17 文档中英/日/韩/变音
  混排语料。能对齐的对齐——变音/大小写/
  组合记号查询（cafe/café/CAFÉ、creme
  brulee、naive、facade、senor、uber、
  resume、zurich/ZÜRICH）命中集与序与
  sqlite 一致；纯拉丁 10 文档子语料 token
  数与 sqlite 逐文档相同，6 查询 bm25 序
  与分数逐项对齐（容差 1e-6 相对）。折叠
  边界与 sqlite 同病明记：ß 不折 ss、ø/æ
  不折 o/ae、希腊语 tonos 不去除
  （αθήνα 命中、αθηνα 不命中），三形均
  钉测试。CJK bigram 是 duck 扩面、与
  sqlite 差异明记不造假对齐：sqlite
  unicode61 连串一 token，搜索 只命中
  精确 token 文档、数据/東京/优化 命中
  集为空、中 只命中单字文档、한국 不
  命中（한국어 整词一 token）；duck 侧
  子串/单字/短语/前缀（搜*）全命中且
  缺席 bigram（搜寻、文数）不误命中。
  混排语料的 bm25 分数不与 sqlite 钉等
  （CJK token 数不同致 avg_len 不同），
  只钉命中集与序。
- 新增 test_duck_phase202 67/67 ok（修前
  17/67、红 50：分词单元形、变音/CJK/
  日韩查询、拉丁 bm25 fixture、旧 magic
  sidecar 重建、daemon 双子冒烟）。
  phase19–201 与 test_duck_db 基线 5185
  逐个亲跑计数不变（phase77 首轮 18/18、
  无计时抖动），含 phase202 合计 5252 ok
  全过。既有 FTS 测试 phase195/180 与
  phase70/74 分词相关段不回归。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon
  与 duck_main）。TMPDIR 钉 .tmp-build202
  并清理，_build-sq 未提交。
- 未验证/诚实界：无 stemming（porter 仍
  只在 session_search/sqlite 导出侧）；
  CJK 只覆盖汉字/假名/谚文/注音/部首，
  泰文/老挝文/高棉文/缅文等无空格文字
  仍连串一 token；bigram 召回带假阳性面
  （同文档内 bigram 齐备但不相邻的子串
  查询会命中，短语查询可收紧）；变音折叠
  限 unicode61 rd2 表（ß/ø/æ/希腊 tonos
  等上记）；全角拉丁按 unicode61 折为
  全角小写、不与半角互通（同 sqlite）；
  真实 opencode.db 本体差分、FTS 真实
  语料（真实中文会话）同序/召回未验；
  不声称 lion 合并门槛满足。

## 第二百零三阶段（2026-12-26，FTS 查询语法扩面 OR/NOT/NEAR/括号 + 多列 bm25 列权重）

- 现状缺口（修前红亲证）：phase195/202 的
  Duck_fts 只认隐式 AND、term* 前缀、"phrase"
  短语，单列权重恒 1.0；合成探针四形
  alpha OR zeta / alpha NOT beta /
  NEAR(alpha beta, 0) / (alpha OR zeta) AND beta
  全 0 命中（OR/NOT/NEAR 被当普通词项）。
  本段扩 Duck_fts 查询语法与注册表多列面，
  daemon fts_search/fts_bm25 与内嵌双子共用，
  session_search 内存索引与 sqlite_file 的
  MATCH/导出未动。
- 新语法（FTS5 形）：大写 AND/OR/NOT（NOT
  只有二元形，行首 NOT 报错，同 FTS5）、括号
  分组（括号组只能经显式算子连接，
  alpha (beta OR gamma) 与 (alpha) (beta)
  报错，同 FTS5）、NEAR(叶 叶 …, n)（默认
  距离 10；距离 = 最早起始叶的末尾与最晚
  起始叶的开头之间的 token 数、同列，
  重复叶可共用同一发生）、前缀短语
  "alpha bet"*；旧隐式 AND/前缀/短语不变，
  小写 and/or/not/near 仍是普通词项。
  优先级 OR < AND < NOT（左结合），隐式 AND
  只在短语形主元之间。计分结构化同 FTS5
  bm25：叶只在其所在子表达式命中时贡献
  （NOT 右侧永不贡献；未命中的 OR 分支即使
  叶在文档中也不贡献）；NEAR 叶的 tf 只算
  参与某个匹配组合的发生，idf 仍用叶的
  普通 df（差分探针亲证后实施，初版全 tf
  有三形红、修正后转绿）。
- 多列与列权重：注册表 src_column 可为逗号
  分隔列清单（title,body；未知列/重复列/空
  项拒绝，单列旧形不变），postings 带逐列
  位置，短语/NEAR 不跨列界，文档长为各索
  引列 token 总数。bm25 权重为逐列参数
  （缺省 1.0、缺位补 1.0、多余忽略、非有限
  值拒绝；加权 tf 进饱和函数，即
  bm25(ft, w1, w2, …) 形）：内嵌
  search_weighted/search_embedded_weighted、
  daemon fts_search/fts_bm25 可选第五参权重
  串、薄客户端 fts_bm25_weights/
  fts_search_weights/fts_create_columns。
  sidecar magic DUCKFTS2 → DUCKFTS3（逐列
  postings），旧 magic 忽略重建（phase202
  测试的 magic 断言同步改 DUCKFTS3，降级
  重建形保留）。
- sqlite 差分（测试侧 python3 sqlite3 3.45.1
  FTS5 tokenize='unicode61
  remove_diacritics 2' 生成、fixture 钉入
  test_duck_phase203，产品代码不 spawn
  sqlite3）：单列 14 文档 29 查询（OR/NOT/
  括号/NEAR 距离 0/1/2/3/默认/短语叶/前缀
  叶/重复叶/前缀短语/结构计分形）与多列
  8 文档 15 查询×权重形（[10,1]/[1,10]/
  [0,1]/[2.5,0.5]/缺位/多余、跨列短语与
  NEAR 不命中、加权 OR/NOT/NEAR）命中集、
  序、bm25 分数逐项对齐（容差 1e-6 相对）。
  16 形语法错误与 FTS5 同拒。CJK 结构
  （搜索 OR 索引、数据库 NOT 索引、括号
  AND、NEAR 短语距离 1 命中/0 不命中）为
  duck 期望（bigram 分词无 sqlite 对应，
  不造假对齐）。
- 新增 test_duck_phase203 85/85 ok。
  phase19–202 与 test_duck_db 基线 5252
  逐个亲跑计数不变（OPENCODE_DUCK_DAEMON=off
  基线环境；phase77 18/18 无计时抖动），含
  phase203 合计 5337 ok 全过。既有 FTS 测试
  phase195/180/202 不回归（202 仅 magic
  断言随升版）。lib+bin 构建 rc=0（4.14.1
  -j2，含 pty_daemon 与 duck_main）。
  TMPDIR 钉 .tmp-build203 并清理，_build-sq
  未提交。
- 未验证/诚实界：无列过滤语法（title: alpha
  仍按旧形 token 化为隐式 AND，与 FTS5
  不同）；无一元 NOT（同 FTS5）；空短语 ""
  报错（sqlite 返回空集）；列名含逗号不可
  表示；NEAR 组合为发生数笛卡尔积暴力枚举
  （高频叶大文档未做剪枝）；负权重按公式
  直算（同 sqlite 形，未钉 fixture）；无
  stemming；真实 opencode.db 本体差分、FTS
  真实语料同序未验；不声称 lion 合并门槛
  满足。

## 第二百零四阶段（2026-12-26，FTS 列过滤语法 title: alpha 与列集 {title body}: alpha）

- 现状缺口（修前红亲证）：phase203 明记未做
  列过滤语法，title: alpha 仍按旧形 token 化
  为 title 与 alpha 的隐式 AND（本段语料无
  文档含 title 一词，全 0 命中），命中集/序/
  bm25 与 sqlite FTS5 全不一致；新增
  test_duck_phase204 修前 18/97。本段在
  Duck_fts 查询语法上补 FTS5 列过滤，daemon
  fts_search/fts_bm25 与内嵌双子共用同一
  实现，查询串原样透传、薄客户端无需接线；
  session_search 内存索引与 sqlite_file 的
  MATCH/导出未动。
- 语义（先以 sqlite 3.45.1 FTS5 探针钉清再
  实施）：单列 title: alpha（title:alpha、
  title : alpha 同形）与列集 {title body}:
  alpha 把其下每个叶限制在命名列内的发生
  ——命中集、加权 tf、叶的 df/idf 三者同
  限（过滤叶的 idf 只数在过滤列内命中的
  文档，与 FTS5 bm25 一致）。目标可为词项/
  前缀/短语/前缀短语/NEAR 组/括号组；括号
  内嵌套过滤按交集（title: (body: alpha)
  空集、title: (alpha OR body: beta) 的
  beta 分支为空），过滤不得直接套过滤
  （title: body: alpha、title: {body}: alpha
  报错）。过滤叶/短语/NEAR 如普通形参与
  隐式 AND（title: alpha beta、gamma
  title: alpha），过滤括号组如普通括号组
  只经显式算子连接（title: (alpha OR beta)
  gamma、gamma title: (alpha OR beta) 报错，
  同 FTS5）。列名大小写不敏感、可引用
  （"title": alpha、{"title" body}: alpha），
  列集内重复名允许；bm25 列权重在过滤内
  逐列照常作用（title: alpha 配 [1,10] 不
  变、配 [10,1] 缩放）。未知列名报错
  no such column: <名>（含列集内未知、
  alpha:beta、12:30 形）；表内存在但未索引
  的列按 FTS5 UNINDEXED 形空集不报错
  （{title note}: alpha 只算 title），单列
  索引过滤非索引列同理。postings 自
  phase203 起带逐列位置，sidecar 格式不变
  （仍 DUCKFTS3，无需升 magic）。
- sqlite 差分（测试侧 python3 sqlite3 3.45.1
  FTS5 tokenize='unicode61
  remove_diacritics 2' 生成、fixture 钉入
  test_duck_phase204，产品代码不 spawn
  sqlite3）：title/body/extra 三索引列 +
  note 未索引列 10 文档，54 查询×权重形
  （单列/列集/引用名/大小写/嵌套交集/
  NEAR/短语/前缀/OR/NOT/AND/隐式 AND/
  未索引列空集、权重 [10,1,1]/[1,10,1]/
  [10,1,100]/缺位）命中集、序、bm25 分数
  逐项对齐（容差 1e-6 相对）。24 形语法
  错误与 FTS5 同拒（未知列、空列集、逗号
  列集、NEAR 内过滤、过滤套过滤、过滤括
  号组隐式连接、AND: 形等）。CJK 列过滤
  （title: 搜索、body: 搜索 空集、列集、
  括号组、短语）为 duck 期望（bigram 分词
  无 sqlite 对应，不造假对齐）。
- 新增 test_duck_phase204 97/97 ok。
  phase19–203 与 test_duck_db 基线 5337
  逐个亲跑计数不变（OPENCODE_DUCK_DAEMON=off
  基线环境），含 phase204 合计 5434 ok
  全过。既有 FTS 测试 phase70/74/180/195/
  202/203 不回归。lib+bin 构建 rc=0（4.14.1
  -j2，含 pty_daemon 与 duck_main）。
  TMPDIR 钉 .tmp-build204 并清理，_build-sq
  未提交。
- 未验证/诚实界：无 ^ 首 token 形
  （title: ^alpha 仍按普通词项，与 FTS5
  不同，phase203 亦未做）；列名含连字符等
  标点的裸形与 FTS5 切分不同（foo-bar:
  alpha 两边同拒、理由不同，引用名
  "foo-bar": alpha 本段可命中而 FTS5 亦可，
  未钉 fixture）；空短语 "" 报错（sqlite
  返回空集，沿 phase203）；NEAR 组合仍为
  发生数笛卡尔积暴力枚举；无 stemming；
  真实 opencode.db 本体差分、FTS 真实语料
  同序未验；不声称 lion 合并门槛满足。

## 第二百零五阶段（2026-12-26，FTS 首 token 形 ^term / ^"phrase" 与 snippet/highlight 辅助函数）

- 现状缺口（修前红亲证）：phase204 明记未做
  ^ 首 token 形，^alpha 按普通词项 alpha
  处理（caret 是分隔符），命中集/序/bm25 与
  sqlite FTS5 不一致；snippet/highlight
  辅助函数完全不存在。新增
  test_duck_phase205 修前编译红
  （Duck_fts.snippet_embedded 未绑定）。
  本段在 Duck_fts 查询语法上补 ^ 形并加
  snippet/highlight，daemon 新 op
  fts_snippet/fts_highlight 与内嵌双子共用
  同一实现，薄客户端 Duck_client.fts_snippet/
  fts_highlight 接线；session_search 内存
  索引与 sqlite_file 的 MATCH/导出未动。
- ^ 语义（先以 sqlite 3.45.1 FTS5 探针钉清
  再实施）：^term、^term*、^"phrase"、
  ^"phrase"* 只认列内位置 0 起始的发生
  ——命中集、加权 tf、叶的 df/idf 三者同
  限（alpha 只在列中部出现的文档不计 df，
  列内后续重复 alpha 不抬 tf，探针以
  a: ^alpha 分数反算 tf=1 亲证）。caret 后
  可有空白（^ alpha）；与列过滤组合
  title: ^alpha、{title body}: ^alpha、
  note: ^alpha（未索引列空集），参与隐式
  AND、AND/OR/NOT、括号组与 bm25 列权重。
  多 token 裸词在 caret 下按短语（^foo_bar
  同 FTS5，CJK ^搜索 同理为 bigram 短语
  首形）。caret 在算子/括号/列过滤/另一
  caret 前、行尾 caret、NEAR 内 caret 均
  报错，同 FTS5。postings 自 phase203 起
  带逐列位置，sidecar 格式不变（仍
  DUCKFTS3）。
- snippet/highlight 语义（同以探针钉清）：
  标记集为命中子表达式下各叶的发生
  （NOT 右侧永不标记、未命中的 OR 分支
  即使叶在文档中也不标记、NEAR 叶只标记
  参与匹配组合的发生、短语整段一记、
  重叠标记合并、相邻不合并、^ 叶只标记
  位置 0 发生、列过滤叶只标记过滤列内
  发生）。列号为索引列序号（bm25 权重
  序）；highlight 列号越界（含 -1）返回
  空串，同 FTS5；snippet 列号越过末索引
  列报 column index out of range，负列号
  选最佳窗口覆盖相异叶最多的列（次序：
  截断的列首窗口且首记不在首 token 者
  优先、标记实例多者、列序靠前者）。
  snippet 窗口至多 tokens 个 token（钳
  1..64），候选窗口为列首、标记发生处、
  以标记为中心三形，取覆盖相异叶最多
  者（同上优先序、再最早起始）；截断处
  加省略号，窗口触列首/列尾时保留原
  标点，无标记列从首 token 截取，无
  token 列原样返回。分词带字节 span
  （词 span 为首末 token 字符、CJK
  unigram 单字/bigram 双字），标记按原
  文字节插入。命中按 bm25 序带
  sqlite 符号分数返回，同 fts_bm25 形。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 FTS5 tokenize='unicode61
  remove_diacritics 2' 生成、fixture 钉入
  test_duck_phase205，产品代码不 spawn
  sqlite3）：title/body/extra 三索引列 +
  note 未索引列 10 文档，^ 形 31 查询×
  权重形（词项/前缀/短语/前缀短语/列
  过滤/列集/隐式 AND/OR/NOT/括号/权重
  [10,1,1]/[1,10,1]/[1,1,10]）命中集、
  序、bm25 分数逐项对齐（容差 1e-6
  相对）；snippet 21 形（列 -1/0/1/2、
  tokens 1/2/3/5/100、无标记列、^/短语/
  NEAR/OR/NOT/前缀/列过滤查询）与
  highlight 16 形（列 0/1/2/-1/5、短语/
  NEAR/结构标记）文本逐字对齐。14 形
  语法错误与 FTS5 同拒。CJK ^搜索/
  title: ^搜索/body: ^搜索 空集/^数据库
  与 highlight/snippet 为 duck 期望
  （bigram 分词无 sqlite 对应，不造假
  对齐）。
- 新增 test_duck_phase205 101/101 ok。
  phase19–204 与 test_duck_db 基线 5434
  逐个亲跑计数不变（OPENCODE_DUCK_DAEMON=off
  基线环境），含 phase205 合计 5535 ok
  全过。lib+bin 构建 rc=0（4.14.1 -j2，
  含 pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build205 并清理，
  _build-sq 未提交。
- 未验证/诚实界：snippet tokens<1 本段
  钳为 1，sqlite 3.45.1 该形窗口长随
  标记分布变化（探针见 0 token 形给出
  0–4 token 窗口），未对齐、未钉
  fixture；snippet 窗口/列选择为探针
  归纳的候选+优先序算法，已钉 fixture
  全对齐，但未证明与 FTS5 内部评分在
  所有并列/聚集形下等价；列号只认索引
  列序（FTS5 列号含 UNINDEXED 列，本段
  注册表无此对应）；空短语 "" 报错
  （sqlite 返回空集，沿 phase203）；
  NEAR 组合仍为发生数笛卡尔积暴力
  枚举；无 stemming；真实 opencode.db
  本体差分、FTS 真实语料同序未验；
  不声称 lion 合并门槛满足。

## 第二百零六阶段（2026-12-26，FTS porter stemming 可选分词器）

- 现状缺口（修前红亲证）：通用 duck FTS
  （phase195/202/203/204/205）无 stemming，
  running 查不到 run、connection 查不到
  connect，与 sqlite FTS5
  tokenize='porter unicode61
  remove_diacritics 2' 不一致。新增
  test_duck_phase206 修前编译红
  （Duck_fts.porter_stem 未绑定，rc=1）。
  本段给注册加可选分词器，daemon
  fts_create 第四参数与内嵌双子共用同一
  实现，薄客户端
  Duck_client.fts_create_tokenizer /
  fts_create_columns_tokenizer 接线；
  session_search 内存索引与 sqlite_file 的
  MATCH/导出未动（其 porter 本已存在）。
- 机制：Duck_fts.create_with_tokenizer 注册
  时指定分词器，接受 unicode61 / unicode61
  remove_diacritics 2 / porter / porter
  unicode61 / porter unicode61
  remove_diacritics 2（大小写不敏感），
  默认当时仍 phase202 unicode61 rd2 + CJK
  bigram（裸默认 rd2 已被 phase215 取代为
  sqlite rd1，旧索引保 rd2，见 phase215 节）；
  未知分词器报 no such
  tokenizer（同 FTS5），ascii/trigram 报
  unsupported（通用 FTS 无此二者），rd 非
  2 报 error in tokenizer constructor。
  stemming 为经典 Porter 算法按 sqlite
  porter 分词器口径（logi/bli 规则、
  sses/ies 须非空词干、裸 eed→e、长 ≤2
  不变），复用 Sqlite_file.fts_porter_stem
  （phase66 已对 sqlite 3.45.1 差分
  1.14M 生成词精确），对折叠后 token
  逐字节施加；索引与查询同 stemming，
  前缀叶亦然（sqlite 同：running* 词干为
  前缀 run 命中 runner，runn* 保持 runn
  只命中 runner，connecti* 无命中）。
  组合语义：unicode61 rd2 折叠先行
  （cafés 折叠后 stemming 为 cafe），
  porter 只作用非 CJK 词项，CJK
  unigram/bigram 原样通过，混合文档拉丁
  词 stemming、CJK 子串/短语行为不变。
- 注册与 sidecar：分词器选择存侧注册表
  _duck_fts_tok（无行 = unicode61，旧库
  照读，_duck_fts 三元组与 fts_list 载荷
  形状不变）；同定义同分词器重注册幂等，
  异分词器报 different definition（换
  分词器须 drop 重建），无分词器参数的
  旧 create 保留既有索引分词器，drop 连
  分词器行一并删。sidecar magic 升
  DUCKFTS4，每份 saved index 带分词器
  标识且指纹含分词器，异分词器 sidecar
  与旧 magic DUCKFTS3 sidecar 均忽略重建，
  不静默错结果。fts_stats 尾加分词器
  字段，薄客户端兼容旧六字段载荷。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 FTS5 tokenize='porter unicode61
  remove_diacritics 2' 生成、fixture 钉入
  test_duck_phase206，产品代码不 spawn
  sqlite3）：title/body/extra 三索引列 +
  id/note 未索引列 12 文档，85 查询×权重
  形（词缀族 -ing/-ed/-es/-ational/
  -iveness/-fulness/-ation/-ator/-aliti/
  -iviti/-biliti 形、查询/文档双向
  stemming、前缀 stemming、短语/NEAR/列
  过滤/列集/^ 首 token/OR/NOT/隐式
  AND、变音折叠后 stemming、bm25 列
  权重 [10,1,1]/[1,10,1]/[1,1,10]）命中
  集、序、bm25 分数逐项对齐（容差 1e-6
  相对，同分序随 bm25 序）；snippet 6
  形与 highlight 5 形文本逐字对齐；
  经典 Porter 词干对 91 形钉死。CJK
  子串/短语/混合隐式 AND/highlight 为
  duck 期望（bigram 分词无 sqlite 对应，
  不造假对齐）。
- 新增 test_duck_phase206 223/223 ok。
  phase19–205 与 test_duck_db 基线 5535
  逐个亲跑计数不变（OPENCODE_DUCK_DAEMON=off
  基线环境，含既有 FTS phase70/74/180/
  195/202/203/204/205 不回归；phase77
  计时抖动一形单独重跑 18/18 全过；
  phase202–205 的 sidecar magic 断言随
  DUCKFTS4 更新），含
  phase206 合计 5758 ok 全过。lib+bin
  构建 rc=0（4.14.1 -j2，含
  pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build206 并清理，
  _build-sq 未提交。
- 未验证/诚实界：仅 porter + unicode61
  rd2 一形，ascii/trigram 通用分词器与
  rd 0/1、categories/tokenchars 选项未做
  并明确拒绝；无空格 CJK+拉丁连写串
  sqlite unicode61 作一 token 并 stemming
  其尾，duck 切分 CJK 段与词段，属
  phase202 CJK 层既有分歧、非 stemmer
  分歧；换分词器须 drop 重建、无原地
  迁移；真实 opencode.db 本体差分、FTS
  真实语料同序未验；不声称 lion 合并
  门槛满足。

## 第二百零七阶段（2026-12-26，FTS ascii/trigram 分词器）

- 现状缺口（修前红亲证）：通用 duck FTS
  （phase195/202/203/204/205/206）只认
  unicode61 rd2 + CJK 与 porter，ascii /
  trigram 注册被明拒 unsupported，与 sqlite
  FTS5 tokenize='ascii' / 'trigram'
  不一致。新增 test_duck_phase207 修前编译
  红（Duck_fts.Ascii 未绑定）。本段沿
  phase206 的 create_with_tokenizer / daemon
  fts_create 第四参数 / 薄客户端接线把两个
  分词器做实，默认 unicode61 不变；
  session_search 与 sqlite_file 的
  MATCH/导出未动（其 ascii/trigram 本已
  存在，phase66/68）。
- ascii 机制（sqlite 3.45.1 实测）：token
  字节为 ASCII 字母数字或任意 >= 0x80
  字节，非 ASCII 串与相邻 ASCII 字母连成
  一 token（café、中文test 均为单
  token），仅 ASCII A-Z 折叠（CAFÉ 折
  cafÉ、永不等于 cafe），其余字节分隔；
  无变音折叠、无非 ASCII 大小写折叠。
  与派单草图「非 ASCII 字节作分隔」不同，
  以 sqlite 实测为准。
- trigram 机制（同实测）：每字符都计、
  分隔符亦入窗，token 为折叠后字符流的
  3 字符滑窗（默认 unicode61 rd0 大小写
  折叠；remove_diacritics 1/2 丢组合标记
  并按 rd2 折叠，丢弃标记扩展前一字符
  span 使 highlight 含标记；case_sensitive
  1 保大小写且与 remove_diacritics >= 1
  同现报 constructor error，与 sqlite
  一致）。查询同法分词：词/短语成其
  trigram 短语即子串匹配（quick 命中
  quickbrown、uickbro 跨接缝命中）；
  短于 3 字符的词项分词为空、匹配空集
  而非报错（qu OR quick 仍命中、qu AND
  quick 为空、NEAR 零 token 叶丢弃、
  NEAR(qu) 为空）；尾 * 前缀最后
  trigram（quick* 与 quick 同集、qu*
  为空）；^ 首 token、列过滤、NEAR
  （距离按 trigram 位置）、bm25（文档长
  按 trigram token 数）经既有机器组合。
  snippet 窗口按 trigram token 计、标记
  按窗裁剪（5 token 时 the [qui]...），
  与 sqlite 逐字对齐；snippet -1 选列
  tie-break 改为窗口内标记实例数 +
  窗口满度（phase205/206 fixture 不回
  归）。
- 规格解析：接受 ascii、trigram 带
  case_sensitive 0/1 与 remove_diacritics
  0/1/2 任序组合（重复选项后胜、显式
  0 归一）；porter ascii / porter
  trigram（sqlite 接受）明拒 unsupported
  fts tokenizer: porter ascii/trigram；
  未知分词器仍 no such tokenizer，其余
  选项形报 error in tokenizer
  constructor。裸词多 token 在
  ascii/trigram 下成短语叶（foo_bar =
  "foo bar"，同 sqlite）；零 token
  裸词/短语/^词在所有分词器下为永不命
  中叶（sqlite MATCH '_'、'"!!!"' 为
  空集），phase202 CJK 隐式 AND 展开不
  变。选择存侧注册表 _duck_fts_tok（无
  行 = unicode61），异分词器重注册报
  different definition、无参 create 保
  留既有分词器、drop 删分词器行；sidecar
  仍 DUCKFTS4，指纹与 saved 分词器串区
  分新分词器，异分词器/旧 magic sidecar
  忽略重建。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 FTS5 生成、fixture 钉入
  test_duck_phase207，产品代码不 spawn
  sqlite3）：tokenize='ascii' / 'trigram'
  / 'trigram case_sensitive 1' /
  'trigram remove_diacritics 1' 四形，
  title/body/extra 三索引列 + id/note
  未索引列 12 文档，查询覆盖子串/短词
  项/前缀/短语/NEAR/列过滤/列集/^/OR/
  NOT/隐式 AND/变音与大小写不折叠/CJK
  连写/bm25 列权重，命中集、序、bm25
  分数逐项对齐（容差 1e-6 相对）；
  snippet/highlight 文本逐字对齐。
  phase206 的 ascii 被拒断言随本段改
  porter ascii 被拒（计数不变）。
- 新增 test_duck_phase207 188/188 ok。
  phase19–206 与 test_duck_db 基线 5758
  逐个亲跑计数不变，含 phase207 合计
  5946 ok 全过。lib+bin 构建 rc=0
  （4.14.1 -j2，含 pty_daemon_main 与
  duck_main）。TMPDIR 钉 .tmp-build207
  并清理，_build-sq 未提交。
- 未验证/诚实界：porter ascii / porter
  trigram 未做并明拒；unicode61 的 rd
  0/1、categories/tokenchars 选项仍未
  做；换分词器须 drop 重建、无原地迁
  移；真实 opencode.db 本体差分、FTS
  真实语料同序未验；不声称 lion 合并
  门槛满足。

## 第二百零八阶段（2026-12-26，FTS unicode61 参数 remove_diacritics 0/1 与 categories/tokenchars）

- 现状缺口（修前红亲证）：通用 duck FTS
  （phase195/202–207）unicode61 只认 rd2
  （裸 unicode61 / unicode61 remove_diacritics
  2 / porter 同形），rd 0/1、categories、
  tokenchars 注册被明拒 constructor error，
  与 sqlite FTS5 tokenize='unicode61
  remove_diacritics 0' 等不一致。新增
  test_duck_phase208 修前编译红
  （Duck_fts.Unicode61_opts 未绑定，rc=1）。
  本段沿 phase206 的 create_with_tokenizer /
  daemon fts_create 第四参数 / 薄客户端接线
  把 unicode61 参数做实，默认当时仍 rd2 +
  CJK bigram（已被 phase215 取代，见下）；
  session_search 与
  sqlite_file 的 MATCH/导出未动（其
  categories/tokenchars 本已存在，phase75）。
- 规格解析：unicode61 带 remove_diacritics
  0/1/2、categories '...'、tokenchars '...'、
  separators '...' 任序组合，porter 前缀
  同样组合（porter unicode61
  remove_diacritics 0）；重复 rd/categories
  后胜，tokenchars/separators 组按序累积、
  后组逐字符胜；选项名大小写不敏感，
  categories 条目与 override 字符大小写
  敏感；值须单引号（同 sqlite tokenize
  指令，双引号/无引号/尾随垃圾报 error in
  tokenizer constructor）；rd 只认恰 0/1/2
  （01 亦拒）；空 tokenchars 组归一丢弃，
  rd2 无参数形当时归一回 Unicode61/Porter，
  旧注册表与 sidecar 规范串不变。裸
  unicode61 当时仍是 duck 默认 rd2（sqlite
  裸形默认 rd1，偏离当时保留；已被
  phase215 取代：裸形改 rd1、旧索引保
  rd2，见 phase215 节）。
- 机制（sqlite 3.45.1 实测，复用 phase66/75
  Sqlite_file 表 fts_fold_cp /
  fts_unicode61_is_token）：rd0 不去变音
  （预组合与组合标记都留在 token 内），
  大小写折叠仍在（CAFÉ=café≠cafe）；rd1
  去 Latin-1/Latin Extended 区变音（ā ą ő ş
  折、越南语 ế 与希腊 ά 不折，组合标记
  丢弃），rd2 全折。categories 条目两字符
  （L*/Lu/Co），已列码点类别匹配才为 token
  字符，未列码点（Cn/Co 内里、汉字）仅当
  条目表非空时为 token 字符（categories ''
  全分隔）；XX/l*/LC 合法但不匹配已列
  类别，L*foo 截断为 L*，一字符条目与坏
  子类（Lx/LL）报 constructor error。
  tokenchars/separators 逐确切码点 override，
  不受 categories 影响。独立组合标记仅当
  Mn 在 categories 集内才起 token：rd>=1
  时为 sqlite 索引的空词（MATCH '"标记"'
  命中、'"标记"*' 前缀全表、零 token 查询
  '_' 仍空集——零 token 叶改用 NUL 哨兵
  词，索引永不持有），rd0 时标记本身成词。
  porter 在折叠/分类后逐字节 stemming，
  tokenchars 标点一并入词干输入（同
  sqlite）。单 token 前缀短语 '"foo"*' 顺带
  对齐为前缀叶（原实现按精确词）。
- CJK 行为（duck 期望，无 sqlite 对应）：
  被参数分类为 token 字符的 CJK 码点仍出
  unigram/bigram——categories 'L* N*' 下
  （汉字在 sqlite 类别表未列、同为 token
  字符）子串搜索仍命中（sqlite 持整串一
  token）；categories '' 全无 token；
  separators 点名 CJK 字符切断 run（该字
  查询零 token 空集，剩余 run 短语仍
  命中）；tokenchars '-' 不把 CJK 段并成
  一 token（中文-搜索 为 CJK 段夹 '-' 词
  token，引号短语命中、中文 仍命中，与
  sqlite 单 token 不同）；rd0/1 下 CJK
  不变。
- 注册与 sidecar：选择以规范规格串存侧
  注册表 _duck_fts_tok（当时无行 = unicode61
  rd2；phase215 后无行是旧库 rd2 遗留形、
  新裸注册写显式 rd1 pin 行）；同规格异序
  重注册幂等，异参数报
  different definition（换参数须 drop
  重建），无参 create 保留既有分词器，
  drop 删行；sidecar 当时仍 DUCKFTS4
  （phase215 升 DUCKFTS5），指纹与
  saved 分词器串含规范规格，异参数/旧
  magic sidecar 忽略重建。daemon
  fts_create 第四参数与薄客户端同路，
  fts_stats 尾字段回规范串。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 FTS5 生成、fixture 钉入
  test_duck_phase208，产品代码不 spawn
  sqlite3；规格全带显式 rd，sqlite 的 rd1
  默认不入差分）：rd0/rd1/categories
  'L* N*'/categories 'Co'/categories
  'XX'/tokenchars '-_'/rd0+categories
  'L*'+tokenchars '-'/porter rd0/porter+
  categories+tokenchars/categories
  'L* Mn'/separators 'aeiou' 十一形，
  title/body/extra 三索引列 + id/note
  未索引列 12 文档（无 CJK，CJK 另作 duck
  期望），查询覆盖变音双向、列过滤/列集/
  ^/NEAR/OR/NOT/前缀/bm25 列权重、空词
  与空词前缀、未列码点，命中集、序、bm25
  分数逐项对齐（容差 1e-6 相对）；
  snippet/highlight 文本逐字对齐（rd0
  café、rd1 ế、tokenchars 整词、
  categories 截词 span、Mn 空词、
  separators 截词 span）。
- 新增 test_duck_phase208 274/274 ok。
  phase19–207 与 test_duck_db 基线 5946
  逐个亲跑计数不变（phase206 的 rd1 被拒
  断言随本段改 rd3 被拒、计数不变；
  phase77 计时抖动一形单独重跑 18/18
  全过），含 phase208 合计 6220 ok 全过。lib+bin 构建 rc=0（4.14.1
  -j2，含 pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build208 并清理，_build-sq
  未提交。
- 未验证/诚实界：裸 unicode61 默认 rd2 与
  sqlite rd1 的偏离当时保留（phase202
  口径，已被 phase215 取代，见 phase215
  节）；
  porter ascii / porter trigram 仍明拒；
  tokenchars 含空格/Zs categories 等使
  token 含空格的形只验分词层、未钉差分
  fixture；换参数须 drop 重建、无原地
  迁移；真实 opencode.db 本体差分、FTS
  真实语料同序未验；不声称 lion 合并
  门槛满足。

## 第二百零九阶段（2026-12-26，跨 schema 原子事务 + BEGIN/COMMIT/ROLLBACK 入口）

- 选题（清单盘点）：phase202–208 已收 FTS
  分词/语法面；余下候选里 geopoly 本机
  sqlite 无模块不可差分，格式级段共享/
  索引帧整帧重写/持久索引 payload 整帧
  解析是 DUCKDB8 级高风险格式变更，sealed
  明文 work 残留与 WAL/共享读锁属运行
  形态而非 API 面。phase165/166 明记的
  API 缺口最大一块是跨 schema 原子事务
  （挂载写不回滚、save_schema 事务中途
  flush）与 BEGIN/COMMIT/ROLLBACK 全事务
  入口未设、journal overflow 态回滚未验，
  本段一并收口。修前红：新增
  test_duck_phase209 编译红（Unbound
  value D.begin_transaction，rc=1）；
  phase166 旧断言钉死「挂载写不回滚」。
- 机制：savepoint 快照递归含每个挂载
  schema 的子快照（sp_attachments），
  rollback_to/rollback 主库与全部挂载库
  一起恢复、嵌套与重复回滚同 sqlite，
  挂载 DDL 一并撤销。事务内 attach 保留
  挂载（sqlite 实测）但写回滚到 attach
  时刻状态：attach 时把其状态注册进每
  个活跃 savepoint。事务内 detach：该
  schema 在事务内写过报 sqlite 原形
  "database <name> is locked" 且保持挂
  载，未写过可 detach 且回滚不重挂
  （写过判定对最外层子快照比 journal
  形/版本/表数，活写必 journal）。
  save_schema 挂载形事务中途拒绝（同主
  库写者 persist_refused），文件不动。
- BEGIN/COMMIT/ROLLBACK：begin_transaction
  （?mode Deferred/Immediate/Exclusive，
  单 db 值三模式同服务——per-db 锁已串
  行本连接、无第二连接可锁，daemon
  begin 同此诚实界）事务中再 begin 报
  sqlite 原形 "cannot start a transaction
  within a transaction"（含 savepoint 开
  启的事务）；commit/rollback_transaction
  无事务报 sqlite 原形 cannot commit/
  rollback - no transaction is active，
  有 savepoint 时结束整个事务。COMMIT
  不落盘、耐久仍靠显式 save/save_schema/
  detach（phase166 显式 save 映射不变，
  与 sqlite RELEASE/COMMIT 即提交的偏离
  明记）。内部事务 savepoint 名 NUL 前
  缀、savepoint_names 不列。daemon 无
  attach op，其 begin/commit/rollback
  （phase181）语义已同形、未动；内嵌与
  daemon 双子在事务面同语义，跨 schema
  面 daemon 无对应 op（诚实界）。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 实测、语义钉入
  test_duck_phase209，产品代码不 spawn
  sqlite3）：跨 schema 写/DDL 随
  savepoint 回滚、事务内 ATTACH 后回滚
  保留挂载撤销写、DETACH 未写成功/写过
  locked 且回滚不重挂、begin/commit/
  rollback 三条错误原形、commit/rollback
  连带 savepoint 全结束。journal
  overflow（16MiB cap）合成触发：18×
  1MiB 写使 journal 字节越 cap 且再写不
  累积（overflow 已触发的观察口），
  rollback 后 journal 记账恢复事务前、
  大写与挂载写全撤销、随后 save 不重放
  已回滚写——phase166 未验证项就此验掉。
- 新增 test_duck_phase209 42/42 ok。
  phase166 三条旧口径断言随本段改新语义
  （计数不变 59/59）。phase19–208 与
  test_duck_db 基线 6220 逐个亲跑不变
  （phase77 计时抖动 17/18，单独重跑
  18/18 全过），含 phase209 合计 6262
  ok 全过。lib+bin 构建 rc=0（4.14.1
  -j2，含 pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build209 并清理，
  _build-sq 未提交。
- 未验证/诚实界：跨 schema 原子性是内
  存态原子——commit 后各文件仍分别
  save，save 中途崩溃可留一新一旧（无
  跨文件两阶段提交，sqlite 靠各库
  journal+锁序、duck 显式 save 模型无
  对应物）；daemon 无 attach op、跨
  schema 事务只在内嵌面；FK 检查仍只看
  所属 schema（跨 schema FK sqlite 本
  亦不许）；真实 opencode.db 本体差分、
  FTS 真实语料同序未验；候选尾巴余格式
  级段共享（DUCKDB8 级）、索引帧整帧重
  写、持久索引 payload 整帧解析、
  geopoly（本机无模块）、sealed 明文
  work 残留；不声称 lion 合并门槛满足。

## 第二百一十阶段（2026-12-26，daemon attach op 与跨 schema 事务 daemon 路径）

- 选题：phase209 明记缺口——跨 schema
  原子事务只在内嵌面，daemon 无 attach
  op。本段给 daemon 加 attach/detach 并让
  跨 schema 事务经 daemon 路径可走。修前
  红：新增 test_duck_phase210 编译红
  （Unbound value Duck_client.attach，
  rc=1），daemon 亦无 attach op（grep
  无命中）。
- 机制：daemon 新增 attach name path
  [ro|rw] / detach name / attached /
  save_schema name 与限定行 op
  create_table_qualified /
  row_put_qualified / row_list_qualified，
  全是 phase165/209 内嵌条目的薄调用，
  sqlite 错误原形透传：重名 "database
  <name> is already in use"、detach 未挂
  载 "no such database: <name>"、detach
  main "cannot detach database main"、
  事务内 detach 写过的 schema "database
  <name> is locked"、只读写 "attempt to
  write a readonly database"、挂载上限
  10 "too many attached databases"（均
  测试侧 sqlite3 3.45.1 实测钉入，产品
  代码不 spawn sqlite3；同文件二次挂载
  与挂载被服务主文件本身沿内嵌口径拒
  绝、sqlite 本容忍同文件二次 ATTACH，
  偏离明记——两 db 值 journal 同一文件
  会互踩）。挂载住在 daemon 唯一共享
  db 值上、daemon 全局可见（sqlite 为
  per-connection，单 db daemon 模型的诚
  实界，测试钉死第二客户端可见）。
  attach/detach 是生命周期 op：不可进
  batch、不可 idem 包裹；事务外走独占
  写锁，事务内骑 session 已持锁走
  phase209 语义（事务内 attach 回滚保
  留挂载撤销写、detach 未写成功且回滚
  不重挂、save_schema 含 main 事务中途
  拒绝）。限定写可进 batch 与 idem。
- 落盘口径：save-before-ack 与 commit
  先保存每个可写挂载 schema 文件、再
  保存主库（sealed 主库仍先 work 后封
  装），跨 schema commit ack 即各文件
  落盘；挂载保存失败则主库未写、reload
  恢复各 schema 已 ack 态。失败帧的
  reload 重挂全部挂载（文件即已 ack
  态），拒绝帧不静默卸挂载；挂载文件
  被外部删走时 reload 明报 io 错误、不
  重造空库。断开（无 close）事务中途
  回滚主+挂载两边。薄客户端
  Duck_client.attach/detach/attached/
  save_schema/create_table_qualified/
  row_put_qualified/list_rows_qualified
  接线，attach 把相对路径按客户端 cwd
  绝对化（daemon 按自身 cwd 解释路径）；
  *_embedded 双子同语义、错误文案逐字
  一致（测试双侧钉死）。
- 安全边界：attach 路径只是客户端给
  的文件路径，daemon 打开/创建该 duck
  文件，不引入任意文件读写之外的能
  力；挂载库是明文库——内嵌 attach 本
  无 sealed 处理，daemon 同口径：sealed
  （DUCKDB8）挂载文件与内嵌一样拒绝
  （测试以 sealed 魔数垃圾文件钉死拒
  绝且不挂载），主库 sealed 模式不延
  伸到挂载库、不新造 sealed attach 语
  义。
- 新增 test_duck_phase210 79/79 ok。
  phase19–209 与 test_duck_db 基线
  6262 逐个亲跑计数不变全过，含
  phase210 合计 6341 ok 全过。lib+bin
  构建 rc=0（4.14.1 -j2，含
  pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build210 并清理，
  _build-sq 未提交。
- 未验证/诚实界：无跨文件两阶段提
  交——commit 保存中途崩溃可留挂载新
  主库旧（phase209 同界）；idem 包裹限
  定写时 dedup 记录在主库、写在挂载
  库，保存间崩溃窗口同上；挂载
  daemon 全局而非 per-connection；sealed
  挂载库不支持（与内嵌一致、未新造）；
  限定 op 只到 create/put/list（无限定
  row_get/delete/FTS/kv）；真实
  opencode.db 本体差分、FTS 真实语料
  同序未验；不声称 lion 合并门槛满足。

## 第二百一十一阶段（2026-12-26，限定 get/replace/delete op 补全）

- 选题（A/B 盘点）：A sealed 挂载库——
  每挂载一份 sealed session（密钥因子、
  work 文件、commit/detach/reload 各自封
  装与清理、错钥分类）横跨 attach/
  detach/save_schema/reload/commit 五条
  路径，且密钥来源口径（主库因子是否延
  伸、per-mount 因子如何给）未定，风险
  与设计面都大。B 限定 op 补全——内嵌
  已有 resolve_qualified/qualified_write
  与 delete_where_qualified，daemon 只缺
  get/replace/delete 三族接线，语义可全
  部复用既有未限定 op 的校验与原形。
  选 B 完整落地，A 在未验证里明记仍缺。
  修前红：新增 test_duck_phase211 编译红
  （Unbound value
  D.get_row_qualified_classified，rc=1）。
- 机制：内嵌新增 get_row_qualified /
  replace_qualified / delete_keys_qualified
  / delete_by_key_qualified（classified +
  字符串形，同 per-db 锁）：解析
  schema.table 到所属 db 值后跑与未限定
  daemon op 完全相同的校验（phase183/
  194 形），故内嵌/daemon/薄客户端错误
  文案逐字一致——未知表 "no such table:
  <table>"、未知列 "no such column:
  <col>"（sqlite 列形）、只读挂载写
  "attempt to write a readonly database"
  （表查找前拒）、空键/列数不符明确拒
  绝且不写。get 复合键首列走
  lookup_by（声明索引或扫描）、缺行
  None 不造行；replace 是 p15_put 形
  （键列值全等行全替换、无匹配插入，
  FK 只看所属 schema）；delete_keys 复
  合键删并回计数、FK 级联同
  delete_where；单键 delete 是 keyed 删
  （须声明索引、无索引原形拒绝、FK 级
  联），与未限定 row_delete 同界。
  daemon 新增 row_get_qualified /
  row_replace_qualified /
  row_delete_keys_qualified /
  row_delete_qualified，帧形镜像未限定
  op（qualified 代 table），只做帧形检
  查（nkeys/格解码）、语义全在内嵌条
  目；写 op 可进 batch 与 idem、事务内
  骑 session 锁、save-before-ack 与
  commit 保存挂载文件（phase210 路
  径），get 是读 op。薄客户端
  get_row_qualified / row_replace_qualified
  / row_delete_keys_qualified /
  row_delete_qualified + op 构造器 +
  *_embedded 双子。hello 版本拒绝不降
  级（测试钉死），classified 六类透传
  不变（新 op 全走既有 classified 条
  目）。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 实测、钉入
  test_duck_phase211，产品代码不 spawn
  sqlite3）：aux.notes 限定 SELECT/
  DELETE/INSERT OR REPLACE 可走，未知
  列 "no such column: nope"、只读写拒
  绝同形。偏离明记：sqlite 未知表报
  "no such table: aux.nope"、未挂载
  schema 报 "no such table: nope.notes"，
  duck 既有限定面（phase165）报
  "no such table: nope" / "no such
  schema: nope"，本段与 create/put/list
  保持一致、不按 op 分叉。
- 新增 test_duck_phase211 49/49 ok。
  phase19–210 与 test_duck_db 基线
  6341 逐个亲跑计数不变全过（phase77
  计时抖动 17/18，单独重跑 18/18），含
  phase211 合计 6390 ok 全过。lib+bin
  构建 rc=0（4.14.1 -j2，含
  pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build211 并清理，
  _build-sq 未提交。
- 未验证/诚实界：sealed 挂载库仍不支
  持（选项 A 未做：sealed 挂载文件与内
  嵌一样拒绝、主库 sealed 不延伸，密
  钥因子口径未定）；限定 op 仍无
  row_get_many/exists/lookup/FTS/kv 限
  定形；挂载 daemon 全局而非
  per-connection、无跨文件两阶段提交
  （phase209/210 同界）；真实
  opencode.db 本体差分、FTS 真实语料
  同序未验；不声称 lion 合并门槛满足。

## 第二百一十二阶段（2026-12-26，sealed 挂载库支持）

- 选题：phase210/211 明记诚实界——sealed
  （DUCKDB8）挂载文件内嵌与 daemon 两路都
  拒绝、主库 sealed 不延伸到挂载。本段给
  每挂载一份 sealed session。修前红：新增
  test_duck_phase212 行为红 9/53（sealed
  attach 双路被拒），实施后 64/64。
- 因子口径（钉死）：因子沿用主库。主库
  sealed 时挂载必须与主库同模式、用主库
  session 的同一因子（machine / user-key /
  machine+user-key 皆然），模式不符与错钥
  同为统一拒绝；主库明文时（daemon 与内
  嵌双子同口径）走同一因子来源——操作者
  配置（env / key file / machine code，因
  子不走 argv、无内嵌密钥），挂载头为准、
  声明模式（OPENCODE_DUCK_SEALED_MODE）
  设定时须与挂载头匹配，与主库
  open_session 的判定逐字同形。daemon 在
  启动时读一次配置（scrub env key 之前）
  并保留，attach 不重读环境（测试钉死启
  动后改 env 不生效）；内嵌双子在 attach
  时读配置。缺失挂载文件在主库 sealed 或
  声明非 none 模式时创建为 sealed（同模
  式同因子），否则明文创建；既有明文库
  挂到 sealed 主库仍明文、既有 sealed 库
  仍 sealed，双向不静默转换。
- 机制：Duck_sealed.attach_mount 先跑
  Duck_db.attach_validate（重名/上限/同
  文件/目录在触文件前拒，不分配 work
  dir、不探因子），sealed 文件 unseal 到
  私有 work 文件（0700 dir、0600 文件、
  /dev/shm 优先，同 phase197 主库），挂
  载 db 值住 work 文件，经
  register_attachment 注册 flush/cleanup
  钩子（Duck_db 不依赖 Duck_sealed，钩子
  是唯一接缝）；明文挂载走 phase165 原路
  径。错钥/篡改/模式不符统一 classified
  corrupt + "file is not a database
  (incorrect key, passphrase, or machine
  binding)"，不泄露细节；attach 任一步失
  败清 session、不留半挂载、同名可立即重
  试。只读 sealed 挂载不截断 torn journal
  尾（内存丢弃、文件原样），写拒绝同
  phase210 文案 "attempt to write a
  readonly database"。
- 五路封装清理：commit 与 save-before-ack
  先存每可写挂载（work 文件保存 + sealed
  commit：journal 帧或整体重封、fsync 后
  ack）再存主库；save_schema、detach 走
  同一 flush 钩子，detach 成功后清 work
  dir、再 attach 同文件可重开；reload 先
  drop 旧挂载清 work dir 再从已 ack 文件
  重挂，挂载文件外部消失明报 io 不重造空
  库；shutdown/信号/serve 返回 drop 全部
  挂载清 work dir。事务回滚与断开回滚不
  碰 sealed 文件：未提交挂载写只在挂载
  db 值里、save_schema 事务中途拒绝
  （phase209），文件不落未提交写，测试以
  字节不含合成明文串 + unseal 行集钉死。
  事务内 attach sealed、写后 detach 报
  "database <name> is locked"、回滚保留
  挂载撤销写，同 phase209 语义。限定
  put/replace/delete/batch 经 sealed 挂载
  同语义，内嵌/daemon/薄客户端错误文案
  逐字一致；hello 不降级、classified 六
  类透传不变。Duck_db.attach_db 本身仍是
  明文 attach（sealed 文件按 corrupt 拒
  绝），sealed-aware 入口是 attach_mount
  （daemon op 与 attach_embedded 双子）。
- 新增 test_duck_phase212 64/64 ok。
  phase19–211 与 test_duck_db 基线 6390
  逐个亲跑计数不变全过
  （OPENCODE_DUCK_DAEMON=off 基线环境），
  含 phase212 合计 6454 ok 全过。lib+bin
  构建 rc=0（4.14.1 -j2，含
  pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build212 并清理，
  _build-sq 未提交。
- 未验证/诚实界：per-mount 独立因子不支
  持（因子口径就是沿用主库/同一配置源，
  异钥挂载统一拒绝）；挂载 daemon 全局而
  非 per-connection、无跨文件两阶段提交
  （phase209/210 同界，commit 中途崩溃可
  留挂载新主库旧）；限定 op 仍无
  row_get_many/exists/lookup/FTS/kv 限定
  形；真实 opencode.db 本体差分、FTS 真
  实语料同序未验；不声称 lion 合并门槛
  满足。

## 第二百一十三阶段（2026-12-26，真实 opencode.db 形态全表大语料差分 + FTS 大语料同序，修多 token 裸词短语形与排除列过滤）

- 选题与现状：phase64 是 33 表/38 索引/
  session_v2 37 列小语料往返（每表个位数行、
  duck 对 duck 比），phase193 是每表 4 行
  daemon 对内嵌，phase70 是 153 会话
  session_search 同序。本段把三者扩到大语料，
  且表侧第一次拿导出 sqlite 文件与源 sqlite
  文件本体逐格差分。新增 test_duck_phase213
  首跑真红（109 ok 后 FTS 段崩）：索引名集
  一处为 phase64 已知 converted unique 形
  （源 autoindex 对导出具名 unique index，
  测试改为钉死这一处替换、其余全等）；
  FTS 三处真缺口（下）加一处 1 ulp 近 tie
  翻序（下）。实施后 130/130。
- 表侧大语料（合成、FK 合法）：33 表 +
  session_search_document/session_search
  （porter unicode61 remove_diacritics 2
  external-content 形同 phase64），240 会话
  ×37 列、1440 消息、2880 part、720 FTS
  文档，合计 9610 行/77529 格（float 格
  154），含长 JSON、5KB blob、unicode/
  引号、NULL 轮转、integral 与分数 cost。
  差分口径：导入行数逐表精确、派生
  34 表/39 索引/FK 21、导出 39 表/39 索引
  /1121 页；再导入 duck 对 duck 只差 86 格
  integral-REAL（Int 对同值 %.17g 文本，
  phase64 同形）；源对导出逐表 quote 模式
  dump 排序多重集逐格全等（35 表含
  session_search 逻辑行）；索引名/表对
  71 对 71、只差 converted unique 一处；
  导出 integrity_check ok、
  foreign_key_check 空（源亦空，fixture
  FK 合法）；10 条聚合/JOIN 查询源对导出
  输出逐字相同；session_search 10 查询
  MATCH bm25(3.0,2.0,1.5,1.0) rowid 序与
  分数源对导出逐字相同。
- FTS 大语料：900 文档四列（title/summary/
  user_text/assistant_text，session_search
  形）porter unicode61 remove_diacritics 2，
  Zipf 词频、长文档至 160 句、变音符/代码
  标识混排；Duck_fts 对 sqlite FTS5（测试
  侧 sqlite3 3.45.1 CLI 运行时差分，产品
  代码不 spawn sqlite3）63 查询×权重形：
  词/词干变体/短语/前缀/前缀短语/列过滤
  （单列/列集/引用名）/OR/NOT/AND/括号/
  NEAR 距离 0/2/4/5/默认/三叶/列过滤内
  NEAR/^首 token/变音符平写/下划线裸词/
  排除列过滤，权重以 session_search 的
  [3.0,2.0,1.5,1.0] 为主加 [1,1,1,1]/
  [10,1,1,1]/[0,0,1,1] 等变体。命中集与
  bm25 分数逐项对齐（容差 1e-6 相对）；
  序在分数差超过浮点噪声处全同——一处
  NEAR 三叶两文档分数差 1 ulp
  （-3.6782987081021361e-06 对
  -3.6782987081021356e-06）翻序，按近 tie
  处理（sqlite 无 rowid tiebreak 时 tie 序
  本未定），测试以 1e-9 相对为序判定阈。
- 修的两处 FTS 缺口（lib/duck_fts.ml）：
  (1) 多 token 裸词短语形：unicode61/porter
  下 [session_search] 旧作隐式 AND（两词
  共现即命中、相邻时 bm25 双计，900 文档
  语料命中 890 对 sqlite 751、[snake_case]
  分数恰 2 倍），FTS5 是短语
  ["session search"]；ascii/trigram
  phase207 已是短语，本段扩到 unicode61/
  porter（含前缀形 [snake_ca*] 短语前缀），
  含 CJK 的词保持 phase202 unigram/bigram
  隐式 AND 展开（与 sqlite spaceless run
  的既有偏离不变；trigram CJK 仍短语，
  phase207 回归亲证后钉死）。
  (2) 排除列过滤：[-title: alpha]/
  [-{title body}: alpha]/[-"title": alpha]
  旧作未知列名拒绝，FTS5 是「除命名列外
  的索引列」过滤；Filtered 带 exclude 位，
  命中集/tf/df 同限于补集列，嵌套交集与
  权重照常，过滤套过滤仍拒（同 FTS5）。
  [error-code]/[node.js] 类裸词标点形
  sqlite 拒（列名/语法错）、duck 仍按词
  token 化作短语——本段未对齐，见诚实界。
- 新增 test_duck_phase213 130/130 ok
  （表侧 67 + FTS 63）。phase19–212 与
  test_duck_db 基线 6454 逐个亲跑计数不变
  全过，含 phase213 合计 6584 ok/0 fail
  （OPENCODE_DUCK_DAEMON=off 基线环境；
  受影响 FTS 测试 phase64/70/180/195/
  202–208 先行复跑全过）。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon_main 与
  duck_main）。TMPDIR 钉 .tmp-build213 并
  清理，_build-sq 未提交。
- 未验证/诚实界：语料仍是合成真实形态，
  不是真实 opencode.db 本体——真实库的
  行数分布、长尾文本、历史 schema 漂移
  未验，不声称 lion 合并门槛满足；合成
  语料词表与真实会话文本的差距（真实代码
  片段、工具输出、附件文本）未覆盖。
  裸词标点形（error-code/node.js/don't）
  与 FTS5 拒绝形未对齐；[-word] 无冒号形
  两边同拒但理由不同；CJK 展开偏离同
  phase202。FTS 差分只到 900 文档量级，
  万级文档 NEAR 高频叶剪枝未验（phase203
  同界）。

## 第二百一十四阶段（2026-12-26，跨文件两阶段提交：intent 日志 + 恢复，commit 中途崩溃不再一新一旧）

- 选题与红证：phase209 跨 schema 原子性是内存态，
  phase210/212 daemon commit 把挂载与主库逐个 save，
  诚实界一直明记 save 中途崩溃可留一新一旧。先合成
  fixture 复现：主库+挂载各 v1，子进程按现行 commit
  顺序（挂载先存、主库后存）写 v2 后在两存之间
  kill -9，重开 main=[1] aux=[1,2]，红证成立。
- 机制（lib/duck_db.ml phase214 节）：新增原子提交
  入口 save_all_classified（主库 flush 由调用方给：
  明文 save 或 sealed 工作文件 save+commit_work；
  挂载走 flush_attachment，sealed 挂载以 sealed
  字节为参与文件），daemon save-before-ack 与内嵌
  双子 Duck_client.save_all_embedded 同走此路。
  脏参与文件少于两个时仍是旧顺序 save（单文件
  journal append/快照 rename/sealed 帧本身原子）；
  两个及以上时走 intent 日志两阶段：(1) 写
  <main>.duck-txn 状态 preparing（txid、参与文件
  绝对路径、存前存在标志、旧大小、copy 参与的
  备份 MD5），每参与文件旁写 <file>.duck-txn-ptr
  指向 intent（sqlite master journal 同形：打开
  任一参与文件都能找到事务）；(2) 备份各参与
  文件提交前字节到 <file>.duck2pc-<txid>.bak
  （流式拷贝+fsync+rename），可证明纯 journal
  append 的明文参与只记旧大小、回滚截断，不付
  拷贝；sealed 参与（flush 不透明）一律 copy，
  因子不进日志；(3) intent 原子改写 prepared 后
  才逐个 save 参与文件；(4) intent 改写 committed
  为原子裁决点，ack 在其后：标记前崩溃恢复全回
  旧、标记后崩溃全为新（清理未完只留孤儿
  ptr/backup，下次打开扫除）；(5) 清理先删
  intent 再删 ptr/backup。只读挂载不参与。
- 恢复：load/open_file/attach/sealed 会话打开与
  reload、文件入口读者（load_no_migrate）在读
  字节前先 recover_txn_for_path：preparing 丢弃
  （尚无 save 运行）、prepared 逐参与回滚
  （备份 MD5 先验、temp+rename、恢复中途再崩溃
  幂等；提交前不存在的参与删除、截断参与截回
  旧大小）、committed 只清理。intent 损坏或备份
  摘要不符是 Corrupt_file 拒绝且不碰任何文件。
  intent 待恢复期间直存参与文件拒绝（save/
  save_schema/detach flush/save_all 同守卫），
  参与 save 中途失败留 prepared 并明说须重开
  恢复（daemon 失败 reload 正走此路）；同 db 值
  重试拒绝，不拿已与文件脱节的内存 journal 猜。
- 差分口径：test_duck_phase214 40/40。崩溃点逐个
  kill -9 注入（preparing、backup:aux、backup:main、
  prepared、saved:aux、saved:main、committed、
  cleanup）：标记前全旧、标记后全新，恢复后无
  intent/ptr/backup 残留；挂载先重开（ptr 恢复）、
  attach 先行恢复、三文件、只读挂载不参与、新建
  主库参与（回滚删文件）、快照 save 参与走备份
  copy 而 append 参与走截断、参与失败留 prepared
  与重开恢复、事务中 save_all 拒绝、备份摘要
  篡改/intent 损坏拒绝且不碰文件、sealed 挂载+
  明文主库内嵌三崩溃点、daemon 明文与 sealed
  主库（+sealed 挂载）commit 中 kill -9 两裁决
  侧。sqlite3 3.45.1 实测钉入（测试侧 CLI，产品
  不 spawn sqlite3）：跨库 commit 两边同落、
  rollback 两边同无、事务中 kill -9 两边同无且
  重开恢复——duck 崩溃点结果集与之同为全有或
  全无，裁决点是 commit 标记。
- 验证：受影响 phase165/166/180/193/197/201/
  209–213 先行复跑全过；phase19–214 与
  test_duck_db 逐个亲跑合计 6632 ok/0 fail
  （OPENCODE_DUCK_DAEMON=off 基线环境；phase77
  计时抖动首跑 17/18、单独重跑 18/18 后计入；
  基线段复数 6592，与上阶段文档 6584 差 8，
  本阶段未改旧测试，差在环境条件计数）。lib+bin
  构建 rc=0（4.14.1 -j2，含 pty_daemon_main 与
  duck_main）。TMPDIR 钉 .tmp-build214 并清理，
  _build-sq 未提交。
- 未验证/诚实界：copy 参与（sealed、快照 save）
  每次多脏 commit 付 O(文件) 备份拷贝，append
  明文参与只付 intent；真断电（fsync 顺序之外
  的介质行为）未验，kill -9 为崩溃模型；只读
  打开参与文件仍会执行恢复写（sqlite 对 hot
  journal 只读拒绝，duck 恢复一致性并明记）；
  两进程竞态恢复同一 intent 不在单写者契约内；
  不经打开数据库的裸文件工具（seal/export 原始
  字节）不先恢复；真实 opencode.db 本体差分、
  FTS 真实语料同序未验；不声称 lion 合并门槛
  满足。

## 第二百一十五阶段（2026-12-26，裸 unicode61/porter 默认 rd2 改齐 sqlite rd1，旧索引保 rd2）

- 选题与红证：phase202–208 明记偏离——裸
  unicode61（及裸 porter）duck 默认
  remove_diacritics 2，sqlite 裸形默认 1。
  本机 sqlite3 3.45.1 实测（测试侧）：裸
  unicode61、裸 porter、porter unicode61
  三形与显式 remove_diacritics 1 逐查询同
  命中/同序/同 bm25（ā 折、越南语 ế/hồ 与
  希腊 ά 不折、组合标记丢弃），只有显式
  rd2 把 ế 折成 e；categories/tokenchars/
  separators 无显式 rd 时 sqlite 构造器同
  样取 rd1。修前红：新增
  test_duck_phase215（sqlite fixture 钉入）
  在旧代码上 264/357、93 fail、rc=1，失败
  全在裸/porter/categories/tokenchars 无
  rd 形的 ế/hồ 等区分查询、注册 pin 行、
  旧库显式 rd2 报告与 DUCKFTS5 magic；
  显式 rd0/rd2/porter-rd2 fixture 修前全过。
- 机制（lib/duck_fts.ml）：parse_u61 默认
  rd 改 1，plain rd1 形归一回
  Unicode61/Porter（规范串 unicode61 /
  porter），显式 rd2 plain 形保留
  Unicode61_opts、规范串带
  remove_diacritics 2；重复 rd 后胜、空
  tokenchars 组归一等 phase208 语义不变。
  显式 rd0/1/2、ascii、trigram 不变，CJK
  unigram/bigram 层不变（duck 期望）。
  daemon fts_create 三参/四参裸形与薄客户
  端、内嵌双子同走 Duck_fts.create /
  create_with_tokenizer；薄客户端
  fts_stats 六字段旧 payload（pre-206
  daemon 只有裸 rd2）读作显式 rd2 遗留形，
  不误读为新裸 rd1。
- 迁移口径（保旧，选一明记）：phase215 前
  注册的索引保持 rd2 查询语义，不静默改
  读。旧注册表两形在新文法下无歧义且新
  代码永不再写：_duck_fts_tok 无行（pre-
  206/裸形/显式 rd2 注册）读作显式
  unicode61 remove_diacritics 2，porter
  行（旧裸 porter/显式 rd2 porter）读作
  porter unicode61 remove_diacritics 2；
  stats 尾字段对旧索引回显式 rd2 规范串，
  用户可见。新建索引一律写带 rd 的注册
  行：裸形写显式 pin 行 unicode61
  remove_diacritics 1 / porter unicode61
  remove_diacritics 1（规范串/stats 仍回
  unicode61 / porter），其余形写规范串。
  旧索引以裸形（rd1）重注册报 different
  definition、以显式 rd2 重注册幂等、无
  参 create 保留 rd2；drop 后重建裸形即
  显式迁移到 rd1，drop 删 pin 行。理由：
  分词器是索引定义的一部分，升级不应静
  默改变既有索引的命中集；新索引与 sqlite
  对齐，旧索引迁移须用户显式 drop 重建。
  降级兼容：新 pin 行在旧代码下是显式
  rd1 opts、语义不变，旧无行/porter 行在
  旧代码下仍 rd2。
- sidecar：magic DUCKFTS4→DUCKFTS5、指纹
  分词版本串 tok2-unicode61rd2-cjkbigram
  →tok3-unicode61rd1-cjkbigram。旧 sidecar
  saved 串 unicode61/porter 当时意为 rd2，
  新代码忽略重建（按注册表解析出的新裸
  rd1 或旧保 rd2 语义），不误用旧索引；
  同 magic 异 rd 的外来 sidecar transplant
  靠指纹+saved 规范串区分、同样重建。
  phase202–208 的 magic 断言同步 DUCKFTS5，
  phase206/208 编码旧默认的断言改新语义，
  计数不变。
- sqlite 差分（测试侧 python3 sqlite3
  3.45.1 FTS5 生成、fixture 钉入
  test_duck_phase215，产品代码不 spawn
  sqlite3）：裸 unicode61/显式 rd0/显式
  rd2/裸 porter/porter rd2/categories 无
  rd/tokenchars 无 rd 七形，title/body/
  extra 三索引列 + id/note 未索引列 13
  文档（无 CJK，CJK 另作 duck 期望），
  查询覆盖 ế/e/tiếng/tieng/café/ā/hồ/
  running/éclair（预组合对组合标记）/
  İstanbul/ısparta/άlpha/ñandú/straße/
  ﬀect/列过滤/^/短语/前缀/OR/NEAR/bm25
  列权重，命中集、序、bm25 逐项对齐
  （容差 1e-6 相对）；显式 rd1 与 porter
  unicode61 索引逐查询与裸形同分同序；
  snippet/highlight 文本逐字对齐（裸形/
  porter/rd2/tokenchars，含 e 不标 ế 与
  rd2 下 e 标 [ế] 的区分形）。旧库样本：
  无行与 porter 行两形在内嵌与 daemon 两
  路保 rd2、显式 rd2 幂等、裸形重注册被
  拒、drop 重建迁 rd1、旧 magic 与外来
  rd1 sidecar 均重建不误读。
- 验证：新增 test_duck_phase215 357/357
  ok。phase19–214 与 test_duck_db 基线
  6624 逐个亲跑，含 phase215 合计
  6981 ok/0 fail
  （OPENCODE_DUCK_DAEMON=off；phase77 本轮 18/18 一次全过、无计时
  抖动；基线段与 phase214 文档 6632 差 8，
  phase214 已明记该差为环境条件计数（本轮
  基线段 = phase213 文档 6584 + phase214
  的 40），旧测试仅同步断言口径、计数
  不变）。
  lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon_main 与 duck_main）。TMPDIR
  钉 .tmp-build215 并清理，_build-sq 未
  提交。
- 未验证/诚实界：旧索引保 rd2 是有意口
  径——存量库不 drop 重建就仍与 sqlite
  裸形不一致，stats 显式 rd2 串是可见
  信号；手工伪造的 _duck_fts_tok
  unicode61 行（旧代码从未写过）读作裸
  rd1；porter ascii / porter trigram 仍
  明拒（sqlite 接受）；真实 opencode.db
  本体差分、FTS 真实语料同序未验；不声
  称 lion 合并门槛满足。

## 第二百一十六阶段（2026-12-26，geopoly：多边形 blob 格式与 geopoly_* 函数、虚拟表导入导出）

- 选题与红证：geopoly 是历阶段明记的未做
  虚拟表本体（rtree 已产、geopoly 本机无
  模块）。本机 sqlite3 3.45.1 亲核：compile_
  options 有 ENABLE_RTREE、无 GEOPOLY，
  `CREATE VIRTUAL TABLE … USING geopoly` 报
  no such module: geopoly，geopoly_area 报
  no such function——无差分 oracle。语义按
  sqlite geopoly 文档与 geopoly.c 所述口径
  实现，合成期望钉入测试，不编造差分读数；
  仅 printf %!g 形状（6 位有效数字、恒带
  小数点、-0.0 渲染 0.0）以本机 sqlite3
  printf 实测核对。修前红：新增
  test_duck_phase216 在旧代码上编译失败
  （Duck_geopoly 模块缺失，rc=1）。
- 机制（新 lib/duck_geopoly.ml）：多边形 =
  ≥3 顶点 float32 坐标、隐式闭合。blob
  格式 4 字节头（flag 0=大端/1=小端、其余
  值非法；3 字节大端顶点数）+ 2n 个
  float32 坐标，长度须精确、≥3 顶点；
  输出恒小端（与小端机 sqlite 逐字节同），
  大端输入重发小端。GeoJSON 解析取 sqlite
  宽松文法：≥4 顶点、首尾 float32 相等、
  每顶点 ≥2 数（多余数解析后丢弃）、尾逗
  号与空白接受；数字拒绝前导 +/前导零/
  裸小数/尾点。TEXT 只读 GeoJSON、BLOB
  只读二进制、其余类型非多边形（NULL）。
  函数全集：geopoly_area（带符号，CW 为
  负；边乘积 float32 中间量、和 double，
  NaN 结果为 NULL）、blob/json（%!g 6 位
  有效数字）、svg（%g、附加属性）、bbox、
  group_bbox 聚合（非法 TEXT/其他跳过，
  非法 BLOB 按 sqlite 口径贡献零包围盒、
  无贡献者为 NULL）、contains_point
  （2 内/1 边界/0 外）、overlap（0 相离/
  1 部分重叠/2 P1 在 P2 内/3 P2 在 P1
  内/4 相同，sweep-line 分类与 sqlite 同
  算法同 tie 序）、within（1 包含/2 相
  同/0 其他）、ccw、xform、regular
  （sqlite sine 近似、n 上限 1000、n<3
  或 r≤0 为 NULL）、debug（无操作）。
  数值参数按 sqlite3_value_double/int 强
  制（NULL→0、文本数字前缀、int 截 32 位）。
- 导入（lib/sqlite_file.ml）：geopoly 表按
  rtree 影子重建——_node/_rowid/_parent，
  叶格为多边形包围盒 float32 min/max，
  _rowid 的 a0 存 _shape blob、a1.. 存辅
  助列；复用 phase69 结构校验门，再逐行
  核 _shape：合法 blob 须包围盒与叶格逐
  值相等，畸形 blob 须零包围盒（sqlite
  接受畸形 blob 插入、盒为零），GeoJSON
  文本须合法且盒相等；NULL/数值 _shape、
  非法 JSON 文本、盒不一致一律具名降级、
  影子按普通表导入。逻辑行 = _shape +
  辅助列（rowid 序），rowid 本身不存
  （同 FTS5 重建口径），导出按行序重派
  1..n。无参 `USING geopoly` 与空参
  `geopoly()` 均接受；辅助列名重复或与
  _shape 重名、+ 前缀拒绝解析。
- 导出：wo_geopoly 规格（wr_geopoly_
  tables / sor_geopoly_tables 计数，派生
  自导入计划），writer 合成平衡 rtree 影
  子（fanout 51）+ CREATE VIRTUAL TABLE
  … USING geopoly(辅助列)。_shape 格按
  sqlite 插入口径：首个非空白字节为 [
  的文本作 GeoJSON 校验并转 blob 存储，
  非法报 sqlite 原文 `_shape does not
  contain a valid polygon`；其余字节作
  blob 原样存储、包围盒由多边形算（畸形
  blob 零盒）；NULL/整数同报该错。duck
  Text 分不清非法 JSON 文本与畸形 blob，
  [ 测试即分界（诚实界，见下）。规格校
  验镜像 rtree：未知/重复表、与 fts5/
  rtree 规格冲突、列不匹配、重名列、声
  明类型/WITHOUT ROWID/约束/索引冲突、
  影子名碰撞均具名拒绝。phase55–59/62
  旧测试 write_options 字面量同步新增
  wo_geopoly 字段、计数不变。
- 验证：新增 test_duck_phase216 81/81
  ok（标量语义 62 项：blob 字节钉死/大
  端重发/畸形拒绝、JSON 宽松与严格面、
  面积符号与 float32 舍入、json/svg 渲
  染、bbox/group_bbox 零盒口径、
  contains_point 内/边界/顶点/凹口/
  bowtie/强制、overlap 0–4 全码与贴边/
  贴点/共线/绕向无关、within 0–2、ccw/
  xform/regular 上限与拒绝；导入导出
  19 项：手工按 geopoly 布局造 fixture
  文件——影子表 + writable_schema 写
  schema 行，python3 sqlite3 测试侧种入
  （本机 CLI 在 writable_schema 下仍拒写
  sqlite_master、库接受，已亲核），产品
  代码不 spawn sqlite3——含辅助列/无参/
  空表/畸形 blob 行重建、盒不一致与
  NULL _shape 具名降级、派生规格、导出
  后 integrity_check ok + 影子 a0 字节核
  对 + 再导入逻辑行逐格相同、手工
  203 行（含 JSON 文本转 blob、多节点
  树）往返、五类具名拒绝）。
  phase19–215 与 test_duck_db 基线 6981
  逐个亲跑全过，含 phase216 合计
  7062 ok/0 fail（OPENCODE_DUCK_DAEMON=
  off；phase77 本轮 18/18 一次全过、无
  计时抖动）。lib+bin 构建 rc=0（4.14.1
  -j2，含 pty_daemon_main 与 duck_main）。
  TMPDIR 钉 .tmp-build216 并清理，
  _build-sq 未提交。
- 未验证/诚实界：本机无 geopoly 模块，
  全部函数语义未经真 sqlite 差分——期望
  源于文档与 geopoly.c 口径的人工推导，
  sweep-line tie 序、group_bbox 零盒、
  畸形 blob 零盒插入、within 返回 2 等
  细节均按源码语义钉住、未经 oracle 复
  核；有 geopoly 的 sqlite 上应再做一轮
  真差分。duck Text 分不清非法 JSON 与
  畸形 blob：[ 开头的畸形 blob 导出会
  被当 JSON 拒绝、非 [ 开头的非法 JSON
  文本会作 blob 原样导出，与 sqlite 按
  存储类区分的口径有此一格偏差。导出
  rowid 重派 1..n、原 rowid 不保；辅助
  列类型词不保（声明规范化为列名）。
  NaN 坐标多边形的包围盒叶格会被结构
  门降级（sqlite 插入 NaN 盒的实际结果
  无 oracle 未验）。真实 opencode.db 本
  体差分未验；不声称 lion 合并门槛满足。

## 第二百一十七阶段（2026-12-26，断电耐久等价验证收尾：torn write 注入全边界、fsync 审计补缺、Windows 路径防护）

- 选题与红证：用户定「要全部完成才用」清单最后
  一项。phase193 kill -9 五时点、phase214 崩溃点
  全协议、phase201 sealed journal 已覆盖的不重复；
  本段补 torn write 形状（部分写/截断/零填充/
  乱序落盘的目录项丢失）与 Windows 路径。先写
  test_duck_phase217 行为 fixture 在旧代码跑红
  25/55：Windows 不安全路径全可写、attach 大小写
  碰撞可挂、intent 丢失/ptr 撕裂/孤儿 backup 被
  静默扫除留一新一旧、intent 行界截断按子集事务
  恢复、sealed 基础段记录界截断静默返回部分明
  文、sidecar 可预测 temp 跟随 symlink 且模式随
  umask、sqlite 导出 temp 可预埋致 EEXIST 且模式
  随 umask。
- fsync 顺序审计（逐处复核）：journal append 整
  帧写后 fsync 再 ack、撕裂尾丢弃；snapshot/压
  实唯一 temp、fchmod、fsync、rename、fsync 目
  录；write_atomic（intent/ptr/.bak 回滚副本/
  dump/sealed 整封）同路；2PC backup 流式拷贝+
  fsync+rename、恢复截断 ftruncate+fsync、恢复
  拷贝原子、删不存在参与者 unlink+fsync 目录、
  cleanup 逐 unlink+fsync 目录；sealed journal
  帧 append+fsync、失败截回+fsync、torn 尾截断
  +fsync；FTS sidecar 与 sqlite 导出 temp+fsync+
  rename+fsync 目录；backup-rotate 建目录 fsync
  父目录、轮转删除 fsync 目录；recover/import
  hard link+unlink temp+fsync 目录；blob/
  session_blob 发布（phase193）。本段补四缺口：
  (1) chmod 原在 rename+fsync 目录之后，断电可
  丢模式元数据留 umask 剥离的 temp 模式——改
  fchmod temp 在 fsync 前（write_atomic/snapshot/
  2PC backup）。(2) FTS sidecar temp 名可预测
  （.tmp-<pid>）且 open_out_bin 跟随 symlink、模
  式随 umask——改唯一 O_EXCL temp+0600+fchmod。
  (3) sqlite 导出 temp 名可预测，预埋即 EEXIST
  全导出失败——改唯一 temp+fchmod。(4)
  sqlite_store mkdir_p 新建目录未 fsync 父目录，
  断电可丢目录连同其内已 fsync 的 duck 文件——
  补父目录 fsync。不 fsync 且明记：lock/spawn
  lock/daemon.log/socket 文件（锁与日志非 ack
  数据）、sealed work 目录/文件（临时物，耐久
  物是 sealed 文件本身）、private_executable 暂
  存（phase193 已记）。
- torn write 注入（重开要么全旧要么全新要么分
  类拒绝且不碰文件）：明文 journal 帧逐字节截
  断全丢尾回旧、零填充尾与零 payload 完整帧与
  位翻转均 Corrupt 拒绝（phase42 口径：完整但
  无效不自动丢，防静默丢已提交行）；snapshot
  各边界截断/位翻转永不静默出部分行；2PC：
  intent 丢失、ptr 撕裂、孤儿 backup 单独存在
  一律 Corrupt 拒绝不扫除——cleanup 改为先删
  ptr/backup、intent 最后删（原 phase214 先删
  intent），崩溃中途留 intent 恢复收尾，intent
  缺席而 ptr/backup 在场必是丢失/撕裂、不可猜
  裁决；intent 加完整性尾（participants 计数+
  全文 MD5 end 行），行界截断/丢参与者行拒绝
  （pre-217 intent 无尾同样拒绝，跨版本在途事
  务须人工处置）；backup 位翻转摘要拒绝；
  prepared 中参与者撕裂回滚全旧；committed 部
  分 cleanup 手工模拟恢复全新。sealed：journal
  帧逐偏移截断回旧/全新/统一拒绝，零填充/位
  翻转统一拒绝；基础段加完整性终结记录（模式
  字节 bit2 标记、末记录带明文长+MD5），记录
  界截断统一拒绝不再静默部分明文，旧文件无终
  结记录照读（其记录界截断靠内层 duck load 拒
  绝）、新文件旧读者统一拒绝，none 模式终结
  记录可伪造（与 journal MD5 同界）。sidecar
  截断/位翻转指纹重建、预埋 temp symlink 不跟
  随、模式 0600。原子写模式在 umask 0777/0 下
  恒 0600。
- Windows 路径防护（lib/duck_db.ml 纯校验器
  windows_path_error + 写入口强制
  validate_write_path）：双分隔符、盘符绝对
  C:\ 与 C:/、UNC \\server\share\file、扩展长
  \\?\C:\ 与 \\?\UNC\ 合法；盘符相对 C:foo、
  根相对 \foo、设备命名空间 \\.\、UNC 缺
  share、ADS 冒号、<>:"|?*、控制字符、尾随点/
  空格（Win32 剥离静默别名）、组件 >255B、末
  组件派生名余量（db 路径留 40B 覆盖
  .duck2pc-<txid>.bak 等最长派生名、write_
  atomic/sqlite 导出 27B、socket 11B 覆盖
  .spawn.lock、sidecar 7B）全平台拒绝并报分类
  Other 错误。强制落点：save/compact、attach
  （含大小写不敏感碰撞：挂载与主库/已有挂载
  windows_path_key 相等拒绝）、backup/recover/
  import/dump/sqlite 导出/seal/unseal 目的地、
  sealed 会话打开、serve 的 db+socket、client
  auto 派生与显式 socket 与 stop、sidecar 读写
  跳过不安全路径、write_atomic 本体（intent/
  ptr/派生名同守卫）。两类仅不兼容形只在
  Sys.win32 强制：保留设备名（CON/PRN/AUX/NUL/
  COM1-9/LPT1-9/CONIN$/CONOUT$，严格校验器全
  标）与 MAX_PATH 259B 总长——POSIX 上 aux.duck
  与深路径是合法存量名（phase165/214 语料），
  读已有文件永不被守卫拒绝；phase214 三处
  fixture 目录名含冒号同步改名、计数不变。
- 验证：新增 test_duck_phase217 106/106 ok（行
  为红 25/55 转绿 + 纯路径 fixture：合法形
  16、拒绝形 34、长路径/余量/大小写 key/保留
  名口径）。phase19–216 与 test_duck_db 基线
  7062 逐个亲跑全过，含 phase217 合计 7168
  ok/0 fail（OPENCODE_DUCK_DAEMON=off；phase77
  本轮一次全过、无计时抖动）。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon_main 与
  duck_main）。TMPDIR 钉 .tmp-build217 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真断电介质行为未验（盘写缓
  存重排、fsync 语义之外的落盘顺序靠审计推
  理，kill -9 与 torn fixture 只验 ack/恢复一
  致性）；Windows 真机未验（保留名/MAX_PATH
  的 win32 强制分支、AF_UNIX socket、信号、
  lockf、fsync_dir 打不开目录时 rename 耐久、
  rename 覆盖、chmod/ACL、realpath 盘符、.exe
  后缀均沿 phase193 假设清单，防护逻辑以合成
  路径字符串 fixture 验证）；非 ASCII 大小写
  折叠碰撞未查；孤儿 backup/intent 丢失拒绝后
  须人工删残留才可重开；真实 opencode.db 本
  体差分、FTS 真实语料同序未验；不声称 lion
  合并门槛满足。

## 第二百一十八阶段（2026-12-26，内存：点查/open 不再随表大小线性增长）

- 口径：合成表 t(id,body)，行宽约 200B（id 9B +
  body 190B），1万/5万/10万行；duck 为独立二进制
  daemon（row_get/row_list/stats，峰值 VmHWM），
  批量导入为 daemon batch row_put（2000/批）；
  sqlite3 3.45.1 同表 PRIMARY KEY(id)，点查
  SELECT ... WHERE id=、扫描 SELECT *、导入
  事务 INSERT 脚本；CLI/sqlite 峰值 fork+wait4
  ru_maxrss（C runner，避免父进程污染），每项
  3 次取中位，KiB。空跑基线 duck help 7928→8012、
  sqlite :memory: select 1 为 4388→4352。
- 基线复现（改前，导入后 journal 尾状态 fresh
  daemon）：duck 点查峰值 16384/35864/49868
  （净 8456/27936/41940，线性）；stats
  15696/35736/42968（净线性）；扫描
  29588/112564/195576；导入 17236/38240/62552。
  sqlite 点查 4548/4532/4504（净 160/144/116，
  与表大小无关）；扫描全行约 6300；导入约 6400。
  vacuum 后（快照状态）改前单次读数：stats
  10648/18780/28900、点查 16380/34960/62416，
  仍线性——两处根因：(1) open_session 判定
  sealed/明文时整文件 read_file，只为看 8B magic，
  明文 open/stats 峰值随文件大小线性；(2) 无声明
  索引的 keyed 读（lookup_by/meta/many/many_meta、
  Duck_lookup find_many/list_key_hashes、daemon
  row_get_many）走 select_all 整表物化且行驻留
  不回落。有声明索引的域表点查原本已走持久索引
  段探针，不在此列。
- 实施：(1) open_session_with 只读 8B 前缀判
  magic，明文文件不再整读，sealed 文件仍整读
  解封（attach mount 同路）；(2) Duck_db 新增流式
  行折叠 fold_rows_classified（段逐个校验解析、
  overlay 按 offset 折叠、不保留段缓存、表保持
  未物化）与 key 过滤段扫描 fold_matching_rows
  （lane64 段有界缓冲流式解码，非键 cell 只跳过
  不分配文本，命中行按 span 重读物化）；无索引
  lookup_by/lookup_meta_by/lookup_many_by/
  lookup_many_meta_by 改走 key 过滤扫描（many
  两形一次扫描分桶，不再每键整表物化），
  Duck_lookup find_many 只保留想要的元组首命中、
  list_key_hashes 只保留请求页，daemon
  row_get_many 同理。语义不变：插入序、重复键、
  缺席不造行、overlay 替换/删除/插入折叠、任一
  段损坏整查分类 corrupt 报错（即使命中在前段）、
  行数校验同 materialize。(3) duck 独立二进制
  GC 调优：space_overhead=40（同 bin/main.ml）+
  minor_heap_size 32k words（默认 256k words 的
  2MiB minor heap 给 daemon 峰值垫底，短命 key
  cell 分配促升 major heap）；嵌入式库用户不受
  影响。
- 改后读数（中位 KiB）：vacuum 快照状态点查
  9296/9412/9404（净约 1284/1400/1392，基本与
  表大小无关；改前单次 16380/34960/62416），
  stats 8772/8612/8800（净约 760/600/788）。
  journal 尾状态（导入后未 checkpoint）点查
  12196/26428/44028、stats 12048/25348/41632：
  仍随 journal 尾线性——load 重放 journal 把行
  驻留内存，这是 journal 本身的大小（默认硬界
  32MiB 触发同步压实，软界 8MiB 下一 idle save
  压实），不是表大小；sqlite WAL 同理有界但不
  驻留。扫描 row_list 28248/112244/215192
  （vacuum 后）仍线性：select_all 物化 + 整帧
  编码拷贝未改。导入 14468/30880/51400 仍线性：
  批量写行驻留 live 表未改。
- 与 sqlite 差距（诚实）：点查总峰值 duck 约
  9.4MB vs sqlite 约 4.5MB，未打平；净增量
  duck 约 1.3MB vs sqlite 约 0.15MB。差距主因
  是 OCaml 运行时/二进制基线（空跑 8.0MB vs
  4.4MB）与段扫描短命分配的堆扩张，不是表
  数据驻留。点查时间仍是无索引全段扫描
  O(表)（sqlite PRIMARY KEY 是 B-tree 探针）；
  域表有声明索引走探针，通用表要同等时间须
  声明索引或做隐式 key 索引，后续阶段。
- 留后续（明记）：list/row_list 流式帧（不物化
  不整帧拷贝）、批量导入行不驻留（二次方/驻留
  问题）、journal 重放不驻留（尾段偏移索引）、
  sealed 文件整读解封、sealed-info 整读、
  通用表隐式索引。本阶段只收 open/stats 与
  keyed 点查的内存线性项。
- 验证：新增 test_duck_phase218 30/30 ok（命中/
  缺席/重复/Null/Int 键/非首列键、meta/many/
  many_meta/find_many/list_key_hashes/fold 等价、
  overlay 插入/删除折叠、与物化 filter 等价、
  live 表、未知表/列分类、损坏末段整查 corrupt
  且文件未动、keyed 读后表保持未物化、
  open_session 明文/缺失为 None）。phase19–217
  与 test_duck_db 基线 7168 逐个亲跑全过，含
  phase218 合计 7198 ok/0 fail
  （OPENCODE_DUCK_DAEMON=off）。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon_main 与
  duck_main）。TMPDIR 钉 .tmp-mem218 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；sealed 大文件 open 峰值
  未测（整读解封未改）；嵌入式 ococ 主进程
  （bin/main.ml 未改 minor heap）点查峰值未测；
  不声称内存已打平 sqlite（总峰值仍约 2 倍，
  见上），不声称 lion 合并门槛满足。

## 第二百一十九阶段（2026-12-26，内存：list/导入/journal 重放流式化）

- 口径：同 phase218 合成表 t(id,body) 行宽约
  200B，1万/5万/10万行，3 次中位 KiB；duck
  daemon 峰值 VmHWM，sqlite3 3.45.1 峰值
  fork+wait4 ru_maxrss。空跑基线 duck help
  8164、sqlite :memory: select 1 为 4396。
  list 为 vacuum 快照状态 row_list；导入为
  daemon batch row_put 2000/批；journal 重放
  为嵌入式构造的大 journal 尾文件（阈值抬高
  不压实，尾约 2/10/20MB）fresh daemon stats。
- 基线复现（改前）：duck list
  28288/112140/215296（整表物化+整帧编码
  拷贝线性）；导入 14436/31196/50424（批量
  写行驻留 live 表）；journal 重放
  11988/25268/41644（重放行驻留 overlay）。
  sqlite 导入约 6450、扫描 SELECT * 约 6300、
  点查约 4500，均与表大小无关。
- 实施：(1) journal 重放行不再驻留：overlay
  插入行改为分块 packed 引用（每行 20B：
  文件偏移+sub-op 长+原生 int FNV 校验，
  8192 行/块增长不拷贝），取行时 pread+
  校验+完整解析（表名/列数/tag/界/无尾随），
  损坏分类 corrupt；live 插入行仍驻留 cells
  且恒在 refs 之后（插入序不变）。全部
  overlay 消费点（materialize/index/scan/
  fold/keyed 更新删除/savepoint/recover/
  sync_hashes/压实计划）适配；压实计划
  tp_rows 改访问器，lazy-append 压实大
  journal 尾按需取 ref 行不整表物化，空
  base（journal 新建表）也可 lazy-append
  流式压实；streamed 单帧重放 checksum 随
  消费增量累计，不重读 payload。legacy v2
  整文件重放仍驻留（明记）。
  (2) 批量导入不驻留：Duck_db 新增
  evict_tables（仅 journal 空+overlay 空+
  base 段行数与 row_count 一致时 materialized
  表转 lazy，绝不猜测）、checkpoint_evict
  （journal 尾超阈值才 compact+evict）、
  import_rows_batched（producer 逐行拉取、
  分批 insert+save、尾超阈值 checkpoint+
  evict；非 validate-first，中途失败已保存
  chunk 保留，明记）。daemon 明文主库 commit
  在 save 成功、ack 前 journal 尾 ≥1MiB 做
  checkpoint+evict（best-effort，失败不误报
  已耐久写、下次重试；sealed 主库跳过需
  reseal，明记）——写路径在尾跨 1MiB 时
  同步压实，类 sqlite WAL checkpoint。
  (3) list 流式：row_list/row_list_qualified
  线格式不变，daemon 两遍流式（pass1 fold
  校验+测长，pass2 fold 分片写帧），错误
  all-or-nothing 保持、pass2 分歧断连接绝
  不发截断 ok 帧；新增协议 1 additive op
  row_list_stream/row_list_qualified_stream
  （chunk 帧 ≤512 行或约 256KiB，后 ok/err
  帧，err 可在 chunk 后出现为 sqlite
  mid-scan 形；不 batchable、不可 idem
  包裹，batch 内 sub-op row_list 仍整帧）。
  薄客户端 call 对 row_list 改走 stream 组装
  历史 payload，旧 daemon unknown op 回退
  plain op 一次（版本协商）；新增
  Duck_client fold_rows/fold_rows_qualified
  与内嵌双子，逐行回调不驻留。既有
  list_rows 调用方（如 session_search 建
  索引）语义不变、仍保留其索要的 list，
  transport 已流式；流在 read lock 下进行，
  慢读者 stall writer（明记）。
- 改后读数（中位 KiB）：list row_list
  11024/11388/11248（净约 2860/3224/3084，
  与表大小无关；改前 215296@10万）；
  row_list_stream 11664/12056/11828（净约
  3500/3892/3664）；导入
  14420/14784/14708（净约 6256/6620/6544，
  恒定；改前 50424@10万；峰值由 2000 行
  batch 帧字段表/journal 编码多份拷贝决定，
  bounded by batch size）；journal 大尾重放
  9160/10156/11144（净 996/1992/2980，
  约 20B/行 refs；改前 41644@10万）；
  daemon 导入后（尾被 checkpoint 限在
  1MiB）fresh stats 9252/9132/9276 恒定。
- 与 sqlite 差距（诚实）：总峰值仍未打平
  ——list 约 11.2MB vs sqlite 扫描约 6.4MB，
  导入约 14.7MB vs 约 6.5MB，journal 重放
  约 11.1MB@10万尾。基线差 8164 vs 4396
  （约 3.8MB）是主因，本阶段未攻；扣基线
  净占用 list duck 约 3.1MB vs sqlite 约
  2.0MB，导入净约 6.5MB vs 约 2.1MB（batch
  帧拷贝），journal refs 净约 20B/行随尾
  长线性但有界（daemon checkpoint 限尾
  1MiB，嵌入式默认硬界 32MiB）。三项线性
  项已压平/有界，总峰值差距剩基线与
  batch 拷贝。
- 留后续（明记）：OCaml 运行时基线、
  batch 帧字段表拷贝（导入净占用主项）、
  sealed daemon checkpoint 与 sealed 整读
  解封、legacy v2 重放驻留、batch sub-op
  row_list 整帧、list_rows 调用方保留 list、
  声明索引 merge 失败压实 materialize、
  keyed batch 重放建 index cache 驻留、
  通用表隐式索引。
- 验证：新增 test_duck_phase219 37/37 ok
  （内嵌 fold 等价序/未物化/建缺表/空表/
  未知表分类、journal refs 重放/fold 等价/
  新建表 refs/keyed 删除 ref 行/savepoint
  回滚/压实重载、batched import 计数/evict
  lazy/序/写读回/中途失败已保存保留、
  daemon row_list 形状/stream fold 序/空表/
  batch sub-op/薄客户端 fold/qualified、
  损坏末段 mid-stream corrupt 已交付前缀与
  row_list all-or-nothing）。phase19–218
  与 test_duck_db 基线 7198 逐个亲跑全过，
  含 phase219 合计 7235 ok/0 fail
  （OPENCODE_DUCK_DAEMON=off，无计时抖动
  重跑）。
  lib+bin 构建 rc=0（4.14.1 -j2，含
  pty_daemon_main 与 duck_main）。TMPDIR 钉
  .tmp-mem219 并清理，_build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；sealed 大文件
  open/导入峰值未测；嵌入式 ococ 主进程
  峰值未测；不声称内存已打平 sqlite（总
  峰值仍高于 sqlite，见上），不声称 lion
  合并门槛满足。

## 第二百二十阶段（2026-12-26，内存：基线构成剖析、batch 帧拷贝消除、sealed 流式化）

- 口径：同 phase218/219 合成表 t(id,body) 行宽约
  200B，1万/10万行，3 次中位 KiB；duck daemon
  峰值 VmHWM，CLI/sqlite 峰值 fork+wait4
  ru_maxrss（C runner）。sealed 为 10万行明文库
  （20306067B）seal 后的 20324643B 文件，machine
  模式合成 machine id。空跑基线 duck help 改前
  8040、sqlite :memory: select 1 为 4360。
- 8.2MB 基线构成（改前实测）：空跑 daemon idle
  RSS 8284，smaps 分解为 duck 可执行文件页 4164
  （.text 1.66MB 初始化执行路径 + .data 1.61MB
  中被 45178 条 RELATIVE 重定位触碰的 frametable
  等约 1.2MB + .rela.dyn 1.09MB 装载器读取）、
  libc 1416、libcrypto 1352、libm 304、ld.so
  232、libz 80、匿名堆约 732（minor heap 256KiB
  + major heap 初块 + malloc）。对照阶梯：最小
  OCaml native 程序 2060、+unix 2964、+threads
  3072。OCAMLRUNPARAM 的 s/o/a/M/i 各档对空跑
  无可测影响（程序内 Gc.set 覆盖 s/o，其余不
  触及基线构成）；strip 不影响 RSS。结论：基线
  不是 GC 参数问题，是链接面问题——OCaml 默认
  导出全部 caml 符号（.dynsym 232KB + .dynstr
  390KB + .gnu.hash 79KB 页被装载器读入）、
  libcrypto/libz 无条件链接（仅 sealed 用）、
  PIE 重定位触碰 .data。no-pie 实测可再省约
  936KiB，但与 AGENTS「PIE kept」冲突，未取，
  明记为可选杠杆。
- 实施：(1) duck 独立二进制 Linux 下加 version
  script 本地化全部符号（bin/duck.ver，dune rule
  按 OCaml system 字符串生成 link flags，非
  Linux 不加 flag；duck 不加载插件、C 代码不按
  名查 OCaml 值），dynsym/dynstr 缩至约 9KB，
  空跑省约 700KiB。(2) libcrypto/libz 改 dlopen
  懒加载（duck_stubs.c 首次 sealed 调用时按名
  解析 22 个入口，POSIX dlopen / Windows
  LoadLibrary，无 OpenSSL/zlib 头文件依赖；
  lib/dune 去 -lcrypto -lz 改 -ldl）：明文路径
  永不加载，空跑再省约 1456KiB；无 libcrypto 的
  机器明文照常运行、sealed 分类 unsupported
  拒绝，同旧无库平台语义。(3) GC：duck 二进制
  minor heap 32k→8k words（64KiB）、
  space_overhead 40→20（A/B 见 bin/duck_main.ml
  注释，导入/扫描时间在噪声内）；checkpoint
  evict 后与 serve 加载后在 daemon 量级堆
  （<32MiB）做 Gc.compact 归还页，嵌入式大宿主
  不受扰；max_overhead 各档对 idle RSS 无效，
  未改。lib 加 -compact（常量共享，.data
  1.63→1.37MiB，空跑省约 224KiB，全库生效、
  语义中性；-inline 0 实测收益小且主程序热点
  未测，未取）。checkpoint 阈值 256KiB 实测
  导入变慢（约 2.6s→4.2s）且峰值不降，未取。
  (4) batch/帧拷贝：read_frame 直接从 payload
  Bytes 切字段（去 Bytes.to_string 整帧拷贝）、
  encode_frame 单缓冲精确预分配（去 payload+
  frame 双缓冲）、write_all 零拷贝；apply_batch
  两遍扫描字段表（先校验结构/计数/batchable
  且错误序不变，再逐 op 建参数表），不再物化
  (op,args) 列表及双重 spine 拷贝。(5) sealed
  流式化：unseal_stream/seal_stream/info_file
  逐记录处理（base 记录改为至多 64KiB 明文
  分块，读者拼接故新旧格式互读；旧文件整帧
  记录仍受 256MiB 记录上限约束），明文直写
  work 文件/原子 temp，terminator MD5 改增量
  C stub（EVP，bytes API 的 resolve 也不再整
  拷 plaintext 做 Digest）；open/reload 经
  temp+rename 落 work 文件（失败旧 work 文件
  逐字不变）、reseal/seal_file/unseal_file 经
  Duck_db.write_atomic_with 流式原子写、
  sealed-info 只读记录头；journal frame 分片
  写不再整帧拷贝；sealed daemon 在既有 reseal
  阈值（默认 journal 8MiB/1024 帧）处做
  checkpoint+evict+reseal，不增写放大，驻留
  不再随开库以来总写量增长。顺带修既有 bug：
  首个 journal 帧 torn 时 resolve_pending 双跑
  误拒可恢复文件（bytes 与 stream 两路均改
  幂等）。
- 改后读数（中位 KiB，改前→改后，sqlite 对照）：
  空跑 help 8040→5796（sqlite 4360）；点查
  9500→6756@10万、6664@1万（sqlite 4572）；
  list 11348→7652@10万、7620@1万（sqlite
  扫描 6312）；batch 导入（2000/批）
  14724→10108@10万、10052@1万（sqlite 6548；
  batch 200/500 峰值约 11.4–11.5MB、5000 约
  14.0MB，峰值在首个 1万行内到达、与表大小
  无关）。扣基线净占用：list duck 约 1856 vs
  sqlite 约 1952（已打平净占用），点查约 960
  vs 约 212，导入约 4312 vs 约 2188。
  sealed（20MB 文件）：seal CLI 111988→10824、
  daemon open+stats 191980→11328、点查
  192380→11240、导入 1万行 194188→18208、
  unseal CLI 131988→10636、sealed-info
  28280→5856。sealed 尖峰（约 9.5 倍文件大小）
  已压平到基线+记录缓冲+驻留行量级；sealed
  导入仍含开库以来驻留行（reseal 阈值内至多
  约 8MiB journal 对应行）与 PBKDF2/OpenSSL
  首次加载页。
- 与 sqlite 差距（诚实）：总峰值仍未打平——
  空跑 5796 vs 4360（差约 1.4MB），list 7652
  vs 6312，导入 10108 vs 6548，点查 6756 vs
  4572。硬下限构成：OCaml 运行时+unix/threads
  阶梯约 3072（sqlite 全进程 4360 含 libc/
  readline/libsqlite3），duck 代码面（Duck_db
  30k 行 + Sqlite_file 15k 行 + FTS/sealed/
  serve/client 的 text 与 frametable）使可执行
  文件页约 3.5MB，PIE 重定位再触碰约 1.2MB
  .data 与 1.09MB .rela.dyn。剩余可测杠杆：
  no-pie 约 -936KiB（与 PIE kept 冲突待裁）、
  把 Sqlite_file/geopoly 拆出独立二进制
  （破坏 standalone CLI 导入导出语义一致性，
  未取）、导入驻留（batch 字段表+checkpoint
  前驻留行+压实缓冲）约 2.1MB 净差。
- 留后续（明记）：no-pie 裁定、导入净占用、
  sealed 阈值内驻留行、legacy v2 重放驻留、
  batch sub-op row_list 整帧、list_rows 调用方
  保留 list、通用表隐式索引、嵌入式 ococ
  主进程峰值（-compact 与 dlopen 对主二进制
  的 RSS 收益未单独测）。
- 验证：新增 test_duck_phase220 34/34 ok
  （增量 MD5 与 Digest 等价/双 final 拒绝、
  stream-sealed 与 bytes API 互读逐字一致、
  in-place seal/unseal、错钥/篡改 corrupt 且
  dst/src 不动、已 sealed/非 duck 拒绝、明文
  passthrough、info_file 与 info_bytes 一致、
  64KiB 分块、session journal 追加与首帧
  torn 恢复、batch 两遍错误序）。phase19–219
  与 test_duck_db 基线 7235 逐个亲跑全过，
  含 phase220 合计 7269 ok/0 fail
  （OPENCODE_DUCK_DAEMON=off）。lib+bin 构建
  rc=0（4.14.1 -j2，含 pty_daemon_main 与
  duck_main；ldd 确认 duck 不再链接
  libcrypto/libz）。TMPDIR 钉 .tmp-mem220 并
  清理，_build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；dlopen 路径在
  macOS/Windows 真机未验（库名表按平台惯例，
  失败语义为 sealed unsupported、明文不受
  影响）；-compact 对 ococ 主程序性能未测；
  不声称内存已打平 sqlite（总峰值仍高约
  1.2–3.6MB，见上），不声称 lion 合并门槛
  满足。

## 第二百二十一阶段（2026-12-26，内存：导入/点查净占用、DCE 评估，保持 PIE）

- 口径：同 phase218–220 合成表 t(id,body) 行宽约
  200B，1万/5万/10万行，3 次中位 KiB；duck daemon
  峰值 VmHWM（batch row_put 2000/批导入、vacuum
  快照状态 row_get 点查/row_list），CLI/sqlite
  峰值 fork+wait4 ru_maxrss（C runner）；sqlite3
  3.45.1 同表 PRIMARY KEY(id)。净占用 = 峰值 −
  各自空跑基线（duck help、sqlite :memory:
  select 1）。用户裁定：no-pie 曾议（phase220
  实测约 −936KiB），本阶段用户明确裁定保持
  PIE、不取 no-pie，ococ 主程序链接方式亦未动；
  duck 二进制 file 核对仍为 pie executable。
- 基线复现（改前中位）：空跑 duck 5756、sqlite
  4396；导入 duck 10040/9956/10032（净
  4284/4200/4276）、sqlite 6456/6352/6424（净
  2060/1956/2028）；点查 duck 6808/6816/6648
  （净 1052/1060/892）、sqlite 4484/4620/4500
  （净 88/224/104）；list duck 7436/7628/7468
  （净 1680/1872/1712）、sqlite 扫描
  6224/6336/6332（净 1828/1940/1936，list 净
  占用已打平）。归因读数：daemon idle/open
  （stats，10万行）约 6504、空库约 6408，即点查
  净占用大头是 daemon/serve 基线而非扫描驻留，
  扫描本身只加约 300KiB；导入峰值对 batch
  大小非单调（20k 行：100/200/500/1000/2000/
  5000 每批峰值约 11072/11128/11728/11736/
  10040/13804），checkpoint 阈值 512/768KiB 与
  1.5/2MiB 均比 1MiB 差（约 10520/10584/
  10324/11616@10万），去 Gc.compact 亦差
  （10384），1MiB 阈值保持。点查扫描分配实测
  （2万行 miss，Gc.counters）：改前约 329224
  词（16.5 词/行），主因依次为每段 verify+decode
  两块 16KiB 缓冲、uvarint Int64 装箱（约 12
  词/行）、每行 key Text/variant/Some/ref。
- DCE 评估：①--gc-sections 已实施（Linux，
  bin/gen_duck_link_flags.sh 与 version script
  并列；C stubs 加 -ffunction-sections/
  -fdata-sections，lib/dune，全库 section 切分
  语义中性、ococ 主程序无 gc-sections 不丢段）。
  OCaml 每模块单一 .text/.data，gc-sections 切
  不进模块内，只能丢未引用 C section/归档成员：
  实测 .text −42KiB（叠加本阶段新代码后净
  −30KiB、.data +6KiB），空跑交错 9 轮中位
  5748→5656（gc）/5700（gc+function-sections），
  收益约 50–90KiB、在噪声内但从未更高，保留。
  ②链接面已是子集：nm 核对 duck 只含可达模块
  Duck_* 9 个 + Json + Sqlite_file + stdlib/
  unix/threads，298 模块单库中 tui/catalog/
  notty 等未链入，pty/term C stubs 未拉入，
  DT_NEEDED 仅 libm/libc；再拆 Sqlite_file/
  geopoly 会破坏 standalone CLI 导入导出语义
  一致性（phase220 已记），未取。③frametable
  合计约 856KiB（Duck_db 341KiB、Sqlite_file
  185KiB 为主），占 .data 1.37MiB 大头，PIE
  重定位（.rela.dyn 约 1.0MiB）启动触碰；
  -compact 已有，无进一步安全瘦身手段，未硬上。
- 实施：(1) batch 帧 payload 直解析
  （apply_batch_raw）：字段界校验、结构校验、
  执行三遍游标走 payload，row_put/
  row_put_qualified 的 cell 直接由 payload 切片
  构建（一次拷贝进驻留行），不再物化整批字段
  表（2000 行约 6000 字符串+list cell）且 body
  不再二次拷贝；其它 sub-op 只物化自身参数表。
  错误序与消息不变（字段界→结构→计数→
  batchable→逐 op），原子性/txn guard/保存后
  ack 共用 finish_batch 尾；idem 包裹的 batch
  仍走字段表路径（明记）。(2) 每连接复用帧
  缓冲（read_frame_raw_into），400KiB batch 帧
  不再逐批新分配 major 堆块。(3) 点查 key
  免分配比较（Key_eq matcher）：text key 在流
  缓冲内逐字节比对不物化，int/null 同理跳过/
  直比，many-key 桶扫描（Key_pred）仍物化 key
  cell；overlay 为空时跳过每行哈希探针
  （fold_matching_rows 与 fold_table_rows）。
  (4) 流式段解析 uvarint 改 native int（饱和
  哨兵保界检查消息、溢出形检查不变、段级
  scratch ref 复用），parse/scan/key 三处同改；
  verify+decode 共用 caller 16KiB 缓冲跨段复用。
  点查 miss 分配 329224→9437 词（0.47 词/行）。
  (5) duck 二进制 GC：minor heap 8k→4k words、
  space_overhead 20→10（list 扫描时间约
  0.25s→0.32s@10万，导入/点查时间噪声内）。
  语义不变：插入序、重复键、缺席不造行、错误
  分类、all-or-nothing、overlay 折叠、损坏段
  整查 corrupt 均保持；不支持形明拒不造行。
- 改后读数（中位 KiB，改前→改后，sqlite 对照）：
  空跑 5756→5640（sqlite 4396）；导入
  10040→9564@1万、9956→9440@5万、
  10032→9556@10万（sqlite 6456/6352/6424）；
  点查 6808→6472、6816→6596、6648→6560
  （sqlite 4484/4620/4500）；list
  7436→7356、7628→7448、7468→7648（sqlite
  扫描 6224/6336/6332）。扣基线净占用：导入
  duck 约 3916 vs sqlite 约 2028@10万（改前
  4276），点查约 920 vs 约 104（改前 892，
  净差在噪声内；stats 基线 6444，扫描本身只
  加约 116），list 约 2008 vs 约 1936（净占用
  基本打平，改前 1712）。导入时间约 2.9s@10万
  与改前同量级，点查约 0.04s。
- 与 sqlite 差距（诚实）：总峰值仍未打平——
  空跑差约 1.2MB、点查差约 2.1MB、list 差约
  1.3MB、导入差约 3.1MB。主因仍是 OCaml 运行时
  + duck 代码面/frametable 页 + PIE 重定位的
  基线（daemon idle 已约 6.4MB），不是数据驻留：
  点查扫描净增约 116KiB、list 净占用已打平、
  导入净占用约 1.9 倍 sqlite（驻留行至
  checkpoint 的 6000 行上限 + 帧缓冲 + journal
  编码）。剩余杠杆：no-pie（用户已裁定不取）、
  拆 Sqlite_file/geopoly 出 duck 二进制（破坏
  standalone 语义一致性）、导入驻留行转 journal
  引用（overlay refs 化，未做）、通用表隐式
  索引（点查时间仍 O(表) 扫描）。
- 留后续（明记）：导入驻留 refs 化、idem batch
  字段表路径、sealed 阈值内驻留行、legacy v2
  重放驻留、batch sub-op row_list 整帧、
  list_rows 调用方保留 list、通用表隐式索引、
  嵌入式 ococ 主进程峰值。
- 验证：新增 test_duck_phase221 40/40 ok（点查
  命中/缺席/重复/null/int/长 text key 跨缓冲/
  many 桶、miss 分配上界、overlay 插入/删除、
  batch 混合 cell/重复键/混合 sub-op/错误序与
  消息/原子性/插入序/txn 回滚与提交/qualified/
  重连持久化）。phase19–220 与 test_duck_db
  基线 7269 逐个亲跑全过，含 phase221 合计
  7309 ok/0 fail（OPENCODE_DUCK_DAEMON=off，
  无计时抖动重跑）。lib+bin 构建 rc=0
  （4.14.1 -j2，含 main/pty_daemon_main/
  duck_main）。TMPDIR 钉 .tmp-mem221 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；gc-sections 在
  macOS/Windows 未验（仅 Linux 生成 flag，其余
  平台保持默认链接）；嵌入式 ococ 主进程峰值
  未测（GC 调优只在 duck 二进制）；不声称内存
  已打平 sqlite（总峰值仍高约 1.2–3.1MB，见
  上），不声称 lion 合并门槛满足。

## 第二百二十二阶段（2026-12-26，内存深挖基线：分账、模块拆分、descriptor 阈值，保持 PIE）

- 人话：这一阶段先把空跑 5.6MB 到底花在哪算清楚，
  再砍掉两块「不该在 duck 二进制里」的代码。结论：
  基线大头不是堆，是代码页 + frametable 脏页 +
  PIE 重定位 + OCaml 运行时；GC 参数只剩小空间。
  真正的发现是 duck 二进制里躺着整个 Sqlite_file
  （15.7k 行导入/导出/geopoly），只因为 Duck_fts
  用了它十来个分词器辅助函数——daemon 从不导入
  导出 sqlite 文件。把分词器原样搬到独立模块后，
  Sqlite_file 与 Duck_geopoly 一起从 duck 消失。
  同理 Duck_cli 的 stop 命令是 duck 拉入整个
  Duck_client+Duck_backend 的唯一引用，stop 核心
  下沉到协议模块 Duck_serve 后这两块也消失。
  空跑约 5.67→5.07MB，离 sqlite 约 4.41MB 还差
  约 0.66MB；list 净占用打平，点查/导入净占用
  仍高（见下）。保持 PIE（用户裁定），no-pie
  未取；pack-relative-relocs 实测约 −1.04MB 但
  破 glibc 2.31 地板，未取、待裁定。
- 口径：同 phase218–221 合成表 t(id,body,n) 行宽约
  200B、10万行、3 次中位 KiB；duck daemon 峰值
  VmHWM（batch row_put 2000/批导入、vacuum 快照
  状态 row_get 点查/row_list），空跑/CLI/sqlite
  峰值 C runner fork+wait4 ru_maxrss；sqlite3
  3.45.1 同表 PRIMARY KEY(id)。净占用 = 峰值 −
  各自空跑（duck help、sqlite :memory: select 1）。
- 基线分账（改前，daemon idle 打开 10万行库，
  smaps_rollup）：RSS 6360 = duck_main.exe 文件页
  3384（Private_Clean 2236 代码/rodata/rela +
  Private_Dirty 1148 .data/frametable 被 PIE 重
  定位弄脏）+ libc 1596（Shared_Clean 1548）+
  heap 728 + libm 336 + ld 232 + stack 80。
  段构成（readelf）：.text 1.57MiB、.data
  1.38MiB（frametable 约 840KiB 占大头）、
  .rela.dyn 1.05MiB、.eh_frame+hdr 约 303KiB、
  .rodata 18KiB。模块符号（nm）：Duck_db 约
  900KiB、Sqlite_file 418KiB、运行时/C 约
  216KiB、CamlinternalFormat 127KiB、Duck_serve
  92、Duck_fts 90、Duck_sealed 59、Duck_client
  53、Duck_geopoly 26、Json 23、Duck_backend 18。
  运行时阶梯（同工具链 -compact 空程序）：
  hello 2152、+Printf 2708、+unix 2904、
  +threads 3100 KiB。Gc.stat（help 后）：live
  6388 词（约 51KiB）、heap/top 126976 词
  （约 992KiB，含 frame descriptor hash 表
  65536 桶×8B=512KiB），即活数据不是基线主因。
- descriptor 阈值（lion 提示，本机实测口径）：
  frametable 首词求和 = descriptor 数；4.14
  运行时 hash 桶数 = 大于 2×descriptor 的最小
  2 的幂（hello 2321→8192 桶、thread hello
  3916→8192、duck 改前 23541→65536 桶实测
  mask=65535）。降到 32768 桶（省 256KiB heap）
  需 descriptor ≤16383。改前 23541（距阈
  7158），本阶段拆分后 17366（距阈 983）。
  分布（改后）：Duck_db 9493、CamlinternalFormat
  1298（Unix 本身拉入，删 Printf 用法也去不掉，
  hello_unix 实测仍含）、Duck_serve 约 1100、
  Duck_fts 1018、Duck_sealed 629、Unix 377、
  其余 stdlib/Json/Duck_lookup/Duck_tokenizer
  各 ≤257。下一刀凑 983 的候选：Json 236
  （lease JSON，JSONC 语义风险）、Duck_fts/
  Duck_sealed 冷路径拆分、Duck_db 函数/call
  site 数本身；单靠编译选项凑不够（见矩阵）。
- 实施：(1) 分词器拆分：unicode61 分类/折叠表、
  categories/tokenchars、Porter、trigram、UTF-8
  辅助（约 2000 行）从 Sqlite_file 原样搬到新
  模块 Duck_tokenizer；Sqlite_file 保留同名别名
  与 unicode61_options 类型重导出，嵌入式导入/
  导出路径与调用点不变；Duck_fts 改引用
  Duck_tokenizer。duck 二进制 nm 核对 Sqlite_file/
  Duck_geopoly 符号 0 个；.text 3012878→2535958、
  .data 1380232→1120704，descriptor
  23541→18201。(2) stop 下沉：identify 校验连接
  与 stop 核心（hello+identify 必须恰好命名该
  文件、shutdown、2s 内 socket 消失）从
  Duck_client 搬到 Duck_serve，Duck_client 以
  before/after hook 包回缓存/spawned 簿记并注册
  wrapper；Duck_cli 改调 Duck_serve.stop_daemon_file，
  链接了 client 的进程（嵌入式 ococ）走 wrapper、
  独立 duck 走核心，一份语义。duck 中
  Duck_client/Duck_backend 符号 0 个，descriptor
  18201→17366，frametable 658→630KiB。(3) GC：
  duck 二进制 space_overhead 10→7、minor heap
  4k→2k 词（导入/点查/list 中位约
  9320/5920/6908 vs 9568/6080/6952，导入时间
  噪声内；overhead 5 导入再省约 60–200 但时间
  约 +25%，2 更慢，未取）。
- 候选矩阵（逐项实测，未取明记）：-function-sections
  尺寸/descriptor 逐字不变（frametable 重定位
  保活每个函数，gc-sections 丢不掉模块内函数）；
  -inline 0：.text −28KiB、descriptor −77、空跑
  噪声内，主程序热点性能未测未取；-noassert：
  descriptor −19、.text −2.6KiB，丢断言语义未取；
  -Oclassic 逐字不变；-nodynlink .text −10KiB、
  descriptor 不变，全库生效的 dynlink 假设未
  核完未取；flambda 本机 4.14.1 switch
  flambda:false，不可用（不装新 switch）；
  -O2/-O3 未测（方向是涨代码面，与本阶段目标
  相反，明记）。链接：-z noseparate-code 空跑
  反升约 60–100KiB 未取；--no-export-dynamic
  已由 version script 本地化覆盖；BIND_NOW 本就
  未开（懒绑定）。pack-relative-relocs（RELR）：
  .rela.dyn 1.05MiB→.relr 17KiB、空跑
  5672→约 4632（−1040KiB）、PIE 不变，但
  DT_RELR 需 glibc ≥2.36（musl ≥1.2.4），旧
  loader 不应用相对重定位会直接崩，破 release
  glibc 2.31 地板（AGENTS.md/release/build.sh），
  且符号版本检查查不出——未取，待用户裁定是否
  抬地板或双包。eh_frame+hdr 约 303KiB 是
  ocamlopt 每函数 CFI（无禁用 flag）；objcopy
  删段实测空跑约 −136KiB，但 C 展开/backtrace/
  profiling 影响未验证，未取。malloc：
  MALLOC_ARENA_MAX=1 空跑/导入无收益；
  TRIM/MMAP threshold 64KiB 导入约 −250KiB 但
  点查/list 约 +100、时间升；三者叠加导入约
  −244、点查/list 约 +100、时间升——净收益
  不成立且 glibc 专有，未取（未加 mallopt
  stub）。自定义最小运行时：运行时阶梯显示
  hello+threads 已约 3.1MB，换运行时是换语言
  运行时级风险，只评估未取。
- 改后读数（中位 KiB，改前→改后，sqlite 对照）：
  空跑 5672→5068（sqlite 4408）；导入
  10124→9404（sqlite 6532）；点查 6408→5996
  （sqlite 4556）；list 7288→6904（sqlite
  6288）；daemon stats（开库 idle）6312→5900。
  扣基线净占用：list duck 约 1836 vs sqlite 约
  1880（打平）；点查约 928 vs 约 148（stats
  基线已约 5900，即点查净差大头仍是 daemon/
  serve 基线而非扫描驻留，扫描本身只加约
  100KiB）；导入约 4336 vs 约 2124（约 2.0 倍，
  驻留行至 1MiB journal checkpoint 的 cell-list
  表示 + 帧缓冲 + journal 编码 + 压实缓冲）。
  改后 smaps（daemon idle 开库）：RSS 5800 =
  duck_main 2860（PC 1960 + PD 900）+ libc
  1592 + heap 696 + libm 336 + ld 232 + stack
  80；Private_Clean 1960、Private_Dirty 1752、
  Shared_Clean 2088。
- 与 sqlite 差距（诚实）：总峰值仍未打平——空跑
  差约 660KiB、list 差约 616、点查差约 1440、
  导入差约 2872。剩余构成：descriptor hash 表
  512KiB（距降档阈 983 个 descriptor）、
  frametable 脏页 630KiB、.rela.dyn 845KiB
  （改后）、eh_frame 约 303KiB、libc/libm/ld
  共享页约 2160KiB（sqlite 进程同样背 libc，
  但其代码面小得多）。下一刀建议排序：①凑
  descriptor 跨阈（Json/FTS 冷拆/Duck_db call
  site，省 256KiB heap）；②导入驻留行 packed
  表示（Bytes arena + int32 offset，ov_cells
  消费者仅 16 处、但 t.rows 是核心表示，须
  单独一阶段）；③RELR 裁定（−1040KiB 最大单
  项，卡 glibc 地板）；④eh_frame 删段验证
  C 展开面（约 −136KiB）。
- 留后续（明记）：descriptor 跨阈 983、导入
  packed、RELR 地板裁定、eh_frame、idem batch
  字段表路径、sealed 阈值内驻留行、legacy v2
  重放驻留、batch sub-op row_list 整帧、
  list_rows 调用方保留 list、通用表隐式索引、
  嵌入式 ococ 主进程峰值（本阶段拆分对主二进
  制只减 descriptor 计数口径，RSS 未单独测）。
- 验证：新增 test_duck_phase222 17/17 ok
  （porter/unicode61/fold/categories/override/
  utf8/trigram 双名等价、unicode61_options 别名
  同一类型、fork 真 daemon 的 wrong-db 拒绝且
  daemon 存活、dispatch wrapper stop、二次 stop
  明拒、core 直停）。phase19–221 与 test_duck_db
  基线 7309 逐个亲跑全过，含 phase222 合计
  7326 ok/0 fail（OPENCODE_DUCK_DAEMON=off）。
  lib+bin 构建 rc=0（4.14.1 -j2，含 main/
  pty_daemon_main/duck_main，duck file 核对仍
  pie executable）。TMPDIR 钉 .tmp-mem222 并
  清理，_build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；RELR 在 glibc<2.36
  的崩溃形态未实机验（按 loader 语义推断）；
  eh_frame 删段未验 C 展开面；-inline 0 对
  ococ 主程序性能未测；不声称内存已打平
  sqlite（总峰值仍高约 0.62–2.87MB，见上），
  不声称 lion 合并门槛满足。

## 第二百二十三阶段（2026-12-26，内存第六刀：descriptor 跨阈、导入 packed，保持 PIE）

- 人话：descriptor 这一刀跨过去了。办法不是抠
  函数，而是把「daemon 根本不用」的整块代码搬出
  duck 二进制：ococ 域语义（machine/session/
  project/instruction/job/account/blob/credential
  等约 5.5k 行）从 Duck_db 原样搬到新模块
  Duck_domain，嵌入式调用方改名引用，daemon 只用
  通用行 op + kv + event_sequence + FTS，这块
  代码从此不进 duck。descriptor 17367→15069，
  跌破 16383 阈值，frame descriptor hash 表从
  65536 桶降到 32768 桶（省 256KiB heap）。
  导入驻留改 packed：live overlay 行不再是 cell
  list，而是 chunked Bytes arena + int offset；
  新表从第一行就走 packed overlay；journal 插入
  op 引用 arena 切片、不再整批保留 cell list；
  压实 planner/segment writer/index merge 直接
  读 packed 切片、不解码成字符串再编码。导入
  峰值约 9.26→8.61MB，仍高于 sqlite 约
  6.39MB，没有打平（见下）。保持 PIE。
- Format 引用面（lion 首选路线核查结果）：duck
  可达模块 Printf 引用 Duck_db 51、Duck_cli 12、
  Duck_serve 7、Duck_sealed 7、Duck_lookup 2、
  Duck_fts 1、Duck_tokenizer 0、duck_main 0；
  Format.fprintf 全部为 0，Printexc 全部为 0。
  但实测 hello_unix（只用 Unix.getpid、无 Printf）
  仍含 CamlinternalFormat 1298 个 descriptor，
  与 hello_printf 相同，hello（无 unix）为 0——
  是 Unix 本身拉入，不是 Printf/Printexc。换掉
  全部 sprintf 也甩不掉这 1298，除非不用 Unix，
  故本阶段不走这条，改走域拆分（单项 −2429，
  一家过线且有余量）。Duck_fts 1018 未动，
  Json 236 未动（lease JSON 语义风险，余量已够）。
- descriptor 分布（改后）：Duck_db 7195（改前
  9493）、CamlinternalFormat 1298、Duck_serve
  1102、Duck_fts 1018、Duck_sealed 629、Unix
  377、Json 236、Duck_tokenizer 197、Duck_cli
  163，其余 stdlib 各 ≤257；Duck_domain 符号在
  duck 二进制中 0 个。段构成：.text
  1270032→1111120、.data 1076968→953064、
  .rela.dyn 844968→750216（域拆分顺带手动减
  重定位约 95KiB）、.eh_frame+hdr 约 240KiB。
  跨阈余量 1314 个 descriptor。
- 域拆分边界（语义不变）：kv、event_sequence、
  p15_* 通用 put、table_columns/table_names/
  import_rows、known_schema 用的 *_table/
  *_columns 常量、session_message_row 类型（core
  维护 sm_index）留在 Duck_db；其余域语义与
  phase-84 with_db_lock wrapper 原样搬
  Duck_domain（open Duck_db，锁可重入，内部调用
  走 wrapped core 入口同一临界区）。92 个调用方
  文件机械改名 Duck_db.<域函数>→Duck_domain.，
  含 record 字段标签限定名。嵌入式主二进制仍
  链接全部域代码，行为不变。
- 导入 packed 实施：(1) ov_cells cell list 改
  ov_arena（256KiB chunk，超 chunk 行自成一块）
  + ov_offsets int 数组（chunk<<32|pos），行编码
  u32 长度 + put_cell 形状，编码直写 arena 无
  中间 Buffer；解码按列数校验，畸形报 corrupt。
  keyed update/delete 命中 packed 行时重建 arena
  （冷路径）。(2) 新表 lazy-empty（零 segment
  snap）：插入从第一行进 packed overlay，
  materialize/fold/index 构建对 fresh 表跳过文件
  打开，压实 planner 对 fresh 表按空前缀
  lazy-append 规划、不 materialize cell list；
  table_materialized 对零 segment 表答 true
  （行数据在内存 packed overlay）。(3) journal
  JInsertPacked 引用 arena 切片（change-feed 表
  session_v2/session_message/session_part 仍走
  JInsert，feed 本就保留行），save_append emit
  直发切片字节，文件格式逐字不变。(4) 压实
  planner sizes/meta、segment writer、index
  merge key/meta、lazy-append packed 决策全部
  packed-native 直读切片：phase148/149 分配界
  实测 big-append compaction allocated
  7.79MB（朴素解码）→2.81MB（界 3MB）。
  intern 未取（低基数列收益靠合成语料重复 body
  会虚报，诚实不取）；key arena 单独索引未做
  （行本身已 packed，key 在行内）。
- checkpoint 阈值矩阵（导入峰值 KiB，10万行）：
  256KiB→约 9292、512KiB→约 9952（packed 前）
  /10980（packed 后第二次压实跳峰）、1MiB→
  8612、2MiB→10572、4MiB→14412。1MiB 仍是
  局部最优，未改。GC 矩阵：space_overhead 3
  导入约 −100KiB、15 约 +260，minor heap
  16k 词无收益，保持 7/2k（phase222 膝点）。
- eh_frame 验证（lion 顺序第二件）：objcopy 删
  .eh_frame/.eh_frame_hdr 副本功能正常（help、
  daemon 导入/点查/list 全跑通，峰值与原版同），
  但空跑中位 5072 vs 5076 KiB 无收益——eh_frame
  页平时不 fault-in。C stub grep 无 backtrace/
  pthread_cancel/unwind 引用，OCaml 展开走
  frametable，风险面小但收益为零，未取。
- RELR：本阶段不取。折中双构建方案待用户裁定：
  默认包保持 glibc 2.31 地板，另出 RELR 优化包
  （glibc≥2.36，实测约 −1040KiB，phase222），
  双包发布/选包逻辑需用户定。手动减重定位已由
  域拆分先行（.rela.dyn −95KiB）。
- 读数（同 phase218–222 合成表 t(id,body,n)
  行宽约 200B、10万行、3 次中位 KiB；改前为
  本阶段同 harness 基线，sqlite3 3.45.1 同表
  PRIMARY KEY(id) 同 harness）：空跑
  5008→4728（sqlite 4392）；导入
  9256→8612（sqlite 6392，时间中位约 2.5s，
  基线约 3.0s，噪声内）；点查 6028→5616
  （sqlite 4540）；list 6932→6456（sqlite
  6288）。扣基线净占用：list 约 1728 vs sqlite
  约 1896（净占用低于 sqlite）；点查约 888 vs
  约 148；导入约 3884 vs 约 2000。
- 与 sqlite 差距（诚实）：总峰值仍未打平——
  空跑差约 336KiB、list 差约 168、点查差约
  1076、导入差约 2220。导入剩余构成：批帧
  缓冲约 440KiB（2000 行/批，连接级复用）、
  批内瞬态 cell（解码→packed 后释放，但 heap
  页保留）、checkpoint 前 arena 约 1.23MB
  （6000 行）、压实/目录/index 瞬态、heap
  碎片与保留页。下一刀候选：batch row_put
  零中间表示（字段直编码 arena+journal，不建
  cell list）、帧缓冲分批 flush（256–1024 行）、
  Json 236 移除、RELR 双构建裁定。
- 留后续（明记）：导入总峰值打平、batch 零中间
  表示、RELR 双构建裁定、Json lease 手写解析、
  Duck_fts 冷拆、idem batch 字段表路径、sealed
  阈值内驻留行、legacy v2 重放驻留、batch
  sub-op row_list 整帧、list_rows 调用方保留
  list、通用表隐式索引、嵌入式 ococ 主进程
  峰值。
- 验证：新增 test_duck_phase223 33/33 ok（域
  round trip、kv/event_sequence 留 core、fresh
  表 packed 顺序/内容/fold、混合 cell 与超
  chunk 行、journal packed 存取、checkpoint
  evict 后 overlay、keyed delete/index over
  packed、savepoint 回滚、session_message
  change feed）。phase19–222 与 test_duck_db
  基线 7326 逐个亲跑，含 phase223 合计
  7359 ok/0 fail（OPENCODE_DUCK_DAEMON=off；
  phase77 计时界首跑抖动失败、复跑 18/18 过）。
  lib+bin 构建 rc=0（4.14.1 -j2，含 main/
  pty_daemon_main/duck_main，duck file 核对仍
  pie executable，Duck_domain 符号 0）。
  TMPDIR 钉 .tmp-mem223 并清理，_build-sq
  未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；eh_frame 删段未验
  profiling/gdb 展开面（收益为零未取）；
  RELR 双构建未实施待裁定；fresh-lazy 表在
  Windows/macOS 未验（纯逻辑路径，无平台
  分支）；不声称内存已打平 sqlite（总峰值仍高
  约 0.17–2.22MB，见上），不声称 lion 合并
  门槛满足。

## 第二百二十四阶段（2026-12-26，内存第七刀：arena 增量 flush、零中间表示、帧 spool、Json 移除，保持 PIE）

人话：导入峰值的大头不在数据本身，而在三份
重复驻留与一次误物化。先量峰值相位与批大小
曲线（下），定位到首 checkpoint 时 lazy 表被
整表物化成 cell list（小批第二 checkpoint 再
物化一次），修掉后小批峰值从约 11.4MB 降到
约 7.3–7.8MB；每批 save 落盘后 arena 里那份
已 journal 的行转成 20B/行的 journal ref、丢弃
arena 拷贝；batch row_put 字段从帧切片直写
arena，不再先造 cell list；超过 128KiB 的
batch 帧先落匿名临时文件（spool）再执行，帧
缓冲封顶约 128KiB；lease 的 JSON 改手写解析，
Json 模块退出 duck 二进制。导入 10 万行峰值
8464KiB（本机同 harness 改前 8776），仍高于
sqlite 6176，不声称打平；点查基本不动
（5432 vs sqlite 4444），差主要在代码/描述符
驻留与 open 后 heap 保留页，不在点查本身。

峰值相位（改前，batch=2000 逐批采样 RSS KiB）：
0 行 5228、2000 行 6856、4000 行 7636、6000 行
首 checkpoint 8712，之后平在约 8716 不回落——
峰值在累积/首 checkpoint 期命中，heap 页保留
不还 OS。batch=250 首 checkpoint（5000 行）
7744、第二 checkpoint（10000 行）跳到 11556。
根因：fresh 表 lazy-append plan 的 reused=0 被
拒绝后回退 No_reuse，把 packed overlay 物化成
cell list；小批首快照约 944KiB 未达 1MiB 目录
slack 门槛、无 slack 预留，第二 checkpoint
目录增长撞首个 reused frame 再次物化整表
（10000 行约 3.7MB）。改后 series（batch=2000）：
0 行 5292、6000 行 hwm 8184、10000 行 8404，
之后在 7928–8408 间锯齿（checkpoint 边界
compact 后回落约 480KiB），无单调爬升。

批大小曲线（10 万行导入峰值 KiB；改前为 3 次
中位，改后为单次，batch=2000 改后为 3 次中位
8464）：125 行/批 11380→7264、250 11596→7364、
500 11516→7820、1000 11404→7516、2000
8776→8464、4000 10312→9628。小批时间仍慢
（125 约 26s、250 约 14s，逐批 fsync/save
开销），大批帧/arena 批内驻留主导。曲线反推：
瞬态 cell 不是小批峰值主因（物化才是），零
中间表示收益主要在大批与分配量。

逐项改动与读数（10 万行、batch=2000、3 次
中位 KiB，本机 harness，行宽约 200B）：
- 空跑 4764→4752（sqlite 4248）；点查
  5448→5432（sqlite 4444）；list 6436→6284
  （sqlite 6352，已低于）；导入 8776→8464
  （sqlite 6176，差 2288）。1 万行导入 8396、
  点查 5488、list 6400；5 万行导入 8232、
  点查 5432、list 6408。导入时间中位约 2.9s
  （改前约 2.8–3.6s，噪声内）。
- reused=0 回退保留 reuse：preserving plan
  因零 reused frame 被拒时改 contiguous 重
  规划（writer 永不按旧偏移 copy frame，偏移
  精确），lazy 表保持 lazy；目录 slack 门槛
  1MiB→256KiB、预留 4096→16384B 稀疏洞
  （不占块），吸收约 800 个 appended segment
  的目录增长。其余拒绝回退不变。
- arena 增量 flush：save_append fsync 成功后，
  每表 packed 行中本次 append 已 journal 的
  最长前缀转 journal ref（20B/行，fetch 时
  checksum 校验），丢弃 arena 拷贝；只转前缀
  保 overlay 序，未 journal 的行（save 前删/
  替换、已物化表、change-feed 表）保持 packed
  到 checkpoint。留一块 ≤256KiB spare chunk
  给下批 insert 复用（实测峰值无可见收益，
  保留）。ref 的 slice 走 packed-native 压实
  （8KiB 窗口缓存 + C FNV checksum stub，
  语义逐字同 OCaml 版），checkpoint 不再
  decode refs。keyed update 命中 ref 行时
  尾部 refs+packed 转 packed 保逻辑位置
  （list 序不变，phase224 测试钉住）。
- batch row_put 零中间表示：切片校验后字段
  直写 arena 并 journal arena 切片，只抽校验
  所需长度；资格不满足（live 表、change-feed
  表、FK 子表、cached declared index）零变异
  答 fallback 走原 cell 路径。错误序/消息/
  原子性不变；idem 包裹路径仍走字段表
  apply_batch（明记）。
- 帧 spool：len>128KiB 且已 greeted 的 batch
  帧先分批落连接级匿名临时文件（O_EXCL 0600
  创建即 unlink，复用 ftruncate，连接结束
  关闭），执行时 64KiB 窗口读；非 batch 大帧
  与 spool 创建失败回退整帧读。协议/帧格式/
  校验序不变。batch=4000 峰值 10300→9628。
- Json 移除：lease 改手写 JSONC 解析/写出，
  语义逐字保留（BOM、// 与 /* */ 注释、尾
  逗号、\u 代理对、number 语法、重复键
  last-wins、512 嵌套上限、尾随内容拒绝；
  整文档校验、只捕获 owner/until）。duck
  二进制 camlJson 符号 0。descriptor
  15069→14990（Json −236，新代码 +157），
  仍在 16383 阈值下。Json 不在导入路径。
- checkpoint 边界 Gc.compact 后加 malloc_trim
  stub（glibc 真调、其余 no-op）：实测 RSS
  无变化，保留页是 OCaml heap chunk 池而非
  malloc arena，明记无实测收益。GC 参数矩阵
  （overhead 3/7/15/40 × minor 2k/8k/32k）与
  arena chunk 大小矩阵（16K–256K）峰值均在
  噪声内，保持 overhead=7、minor 2048 词、
  chunk 256KiB、checkpoint 阈值 1MiB。
- 点查驻留剖析：idle 打开 10 万行库 5264、
  空库 5048、空跑 4752；open 数据约 +430，
  其余为 serve 代码页与 heap 保留页。点查
  本身只再加约 170。本阶段未压下点查差，
  剩余构成如上，不声称打平。

剩余构成（导入差约 2288KiB）：heap churn 与
保留页（批内分配、chunk 池不还 OS）、批内
arena（batch=2000 约 400KiB 行数据）、refs
（10 万行约 2MB 中 checkpoint 前一段）、
压实/目录/index 瞬态、代码与 frametable
驻留。RELR 双构建待用户裁定未取；保持 PIE。

- 验证：新增 test_duck_phase224 44/44 ok
  （packed 资格/fallback/错误序、flush 后
  fold/point/keyed update 保序/savepoint/
  双 checkpoint/reload/keyed delete、大批
  spool 原子性与错误消息、lease JSONC 等价
  与写出字节）。lib+bin 构建 rc=0（4.14.1
  -j2，duck file 核对 pie executable）。
  全量 test_duck_* 读数见提交信息。
  TMPDIR 钉 .tmp-mem224 并清理，_build-sq
  未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；spool 在 Windows/
  macOS 未验（临时目录与 unlink 语义差异，
  创建失败有整帧回退）；malloc_trim 无实测
  收益；idem batch 仍字段表路径；change-feed/
  FK/cached-index 表 row_put 仍 cell 路径；
  不声称内存已打平 sqlite（导入仍高约
  2.29MB、点查约 0.99MB、空跑约 0.50MB，
  list 已低于），不声称 lion 合并门槛满足。

## 第二百二十五阶段（2026-12-26，内存第八刀：checkpoint 并入 save 一次 fsync、256KiB 阈值、碎片界放宽，保持 PIE）

人话：导入峰值的大头是 checkpoint 太稀。原来
journal 攒满 1MiB 才 checkpoint 驱逐驻留行，
且 checkpoint 是 append+fsync 之后再压实+
fsync，一次 ack 两次落盘刷盘，所以阈值不敢
降。lion 指出导入差过半是批大小换的，顺序
调整为先解耦批大小/checkpoint 频率/fsync。
本阶段把 checkpoint 并入 save 本身：journal
尾+待写跨过 256KiB 时直接写快照（temp+
fsync+rename+目录 fsync，沿用 save_snapshot
纪律）代替先 append 再压实，一次 ack 一次
刷盘，ack 仍等刷盘完成，耐久契约不变——
rename 前崩溃是旧文件+未 ack 批，rename 后
批已耐久。阈值 1MiB→256KiB 后驻留 refs 与
保留 heap 页每 256KiB 清一次，导入峰值
8444→6492KiB（batch=2000 中位），与 sqlite
6176 差约 316；batch=500 峰值 6160，约与
sqlite 持平，但逐批 fsync 使时间 8.7s，
fsync 实测约 33ms/次是小批慢因，未用延迟
fsync 换时间（那会改 ack 耐久契约）。不声称
总峰值打平：空跑/点查仍高于 sqlite（下）。

解耦后批曲线（10 万行、行宽约 200B、峰值
KiB/时间 s，batch=500/2000 为 3 次中位，
其余单次；改前为本机同 harness 基线）：
125 行/批 7064/24.1→6536/22.4；250
7004/11.3→6624/15.0；500 7484/7.6→
6160/8.7；1000 7576/6.2→6352/6.3；2000
8444/3.1→6492/3.6；4000 —→7592/3.2。
峰值拐点在 500–2000 批、时间拐点在 2000
批附近，交叠区取 batch=2000（峰值差
sqlite 约 316KiB、时间约 3.6s）；客户端批
大小仍由调用方定，服务端 checkpoint 频率
已与批大小解耦（按 journal 字节）。中间
实验：仅降阈值到 256KiB 不合并 fsync 时
batch=2000 峰值 6540 但时间 6.1s（每批两次
刷盘），合并后 6492/3.6s；逐 commit
Gc.compact 无收益（8524），保留页随驻留
refs 一起在 checkpoint 驱逐后才回落。

碎片界：频繁 checkpoint 每轮追加一个不满
1024 行的尾 segment，base segment 数合法地
跑到 canonical 的约 1.6 倍；旧界（1×行帽
+8）于是拒绝 lazy plan、每轮 checkpoint
整表物化——batch=250/500 配 256KiB 阈值
实测峰值 56MB。界放宽为 2×canonical
（行帽/字节帽取大者）+8，仍拒绝一行一
segment 的病态表（目录与扫描成本是该界
的用途）。放宽后小批峰值回到 6.0–6.6MB。

逐项读数（10 万行、3 次中位 KiB，本机
harness；sqlite 为任务给定同表读数
4248/4444/6352/6176）：空跑（serve 空库+
hello）5148（sqlite 4248，差约 900；与
phase224 空跑口径不同，不直接比）；导入
batch=2000 6492（sqlite 6176，差约 316，
改前本机 8444）；点查（新 daemon 打开已有
库点查一行）5536（sqlite 4444，差约
1092）；list（同）6508（sqlite 6352，差约
156，phase224 的 list 低于 sqlite 未在本
harness 复现，如实记）。open 已有库不查
5476，即 open 数据约 +328 于空跑，点查
本身再加约 60；点查差主要仍是代码/
frametable/重定位驻留，不是 open 数据，
lazy open（catalog/索引 mmap 按需解析）
本阶段未实施，留后续。

GC 矩阵（OCAMLRUNPARAM，batch=2000+
256KiB checkpoint，单次 KiB/s）：o=3
6548/6.2、o=7 基线约 6540、o=15
6896/6.7、O=50 6764/6.7、a=2（4.14
默认即 best-fit）6644/4.5、minor 32k 词
6880/6.4、minor 512 词 6592/4.7，均在
噪声内，保持 space_overhead=7、minor
2048 词、max_overhead=500。duck 二进制
现尊重 OCAMLRUNPARAM（设了则不覆盖 GC
参数），矩阵可复现。heap chunk 池不还 OS
的剩余部分随 checkpoint 驱逐+compact
回落（见批曲线），未见 GC 参数可再压。

代码页盘点（符号体积）：Duck_db 682KiB、
Stdlib 220、CamlinternalFormat 126、
Duck_serve 119、Duck_fts 89、Duck_sealed
58、Unix 28、Duck_tokenizer 19。Unix 函数
面：duck 路径共 48 个 Unix 函数/类型，
自有 C stub 替代须同时覆盖 Windows 语义
与 Unix_error 异常面，且 descriptor 总数
约 1.5 万、去掉 Unix+Format 约 1500 仍
跨不过 8191 的哈希表减半阈值，本阶段只
盘点评估、未实施。Duck_fts/Duck_sealed
冷拆同理（manager 创建本身平凡，冷页
主要不在初始化）；-inline 矩阵因 duck 与
ococ 共用一库、无法只对 duck 施加，未取
（phase222 已测 -inline 0 小收益）。fork
import worker 评估未取：daemon 本就是独立
进程，fork 只把峰值搬到子进程且引入
lease/锁复杂度。RELR 双构建待用户裁定
未取；保持 PIE。

- 验证：新增 test_duck_phase225 15/15 ok
  （阈值下 append 不 checkpoint、跨阈值
  save 内 checkpoint+驱逐、reload 等价、
  80×500 小批反复 checkpoint 后表保持
  lazy 且 fold/点查/reload 正确、savepoint
  回滚）。全量 test_duck_* 读数见提交信息。
  TMPDIR 钉 .tmp-mem225 并清理，_build-sq
  未提交。
- 未验证/诚实界：真实 opencode.db 本体
  差分、FTS 真实语料同序未验；256KiB
  checkpoint 的写放大在更大库（目录/
  索引合并随规模增长）未量；sealed 主库
  仍走 reseal 阈值、未并入本刀；lazy
  open、Unix/Format 替代、冷模块拆分未
  实施（盘点如上）；小批时间仍被逐批
  fsync 主导，未以延迟 fsync 换；不声称
  内存已打平 sqlite（导入差约 316KiB、
  点查约 1092、空跑约 900、list 约
  156），不声称 lion 合并门槛满足。

## 第二百二十六阶段（2026-12-26，内存第九刀：冷页驱逐、lazy open、reader 上限、阈值曲线，保持 PIE）

人话：点查差的大头不是数据，是 loader 故障进来的
重定位表。duck 是 PIE，.rela.dyn 有 30999 条
RELATIVE 重定位约 724KiB，loader 启动时整表读入
应用，之后再无人读（懒绑定走 .rela.plt，版本
脚本已本地化全部符号，dlopen 的库不向主程序
解析）；.eh_frame 同理（只供 C unwind，OCaml
异常走 frametable）。本阶段 duck 二进制启动即
MADV_DONTNEED 驱逐这两段的页对齐内部——映射
保留，再触碰只是从文件 refault，只影响驻留不
影响正确性，也不需要 RELR 的 glibc 地板变更
（双构建仍待用户裁定，未取）。统一 harness
（下）点查 5356→4792、空跑 5040→4636、导入
6312→5628、list 6304→5592KiB；与 sqlite 同
harness 比，导入与 list 已低于 sqlite，空跑/
open/点查仍高约 280–320KiB，不声称总峰值
打平。

统一 harness 口径（本阶段定版，后续沿用）：两边
都是长驻进程（duck serve daemon / sqlite3 CLI），
同行形 id/body190/n、10 万行、batch=2000 逐批
事务、峰值 VmHWM、5 次中位。sqlite 表为
id TEXT PRIMARY KEY（其键查方式；无索引时点查
全表扫 6356、导入 6380，另记）；duck 无
create_index op，点查走 row_get 流式键扫、导入
无索引维护——不对称明记，duck 导入占便宜。
读数 KiB（duck/sqlite）：空跑（serve 空库+
hello / 空库 select 1）4636/4320，差 316；
导入 5628/6644，duck 低 1016（时间 4.24s/
4.91s）；open 已有库 4648/4372，差 276；点查
4792/4488，差 304；list 全表 5592/6476，duck
低 884。改前同 harness duck 为 5040/6312/
5332/5356/6304。list 差已不是噪声量级问题，
是 duck 低于 sqlite，不再为 list 动刀。

四个数字（lion 排法逐项）：
1. reader 上限：临时原型只链 Duck_db + 点查
   main（同 -compact/版本脚本/gc-sections/GC
   参数），hello 3956、open 4192、点查 4372KiB
   （5 次中位），已到 sqlite 点查量级；加冷页
   驱逐后点查 3936、再加 lazy open 后索引库
   点查 4128（下）。地板（hello+Unix）2764。
   结论：slim reader 拆分是结构性解法（全量
   duck 点查 4792 与 reader 差约 700–850 在
   serve/fts/sealed/cli 代码与 frametable），
   不是运行时/libc 地板问题；本阶段只量上限，
   reader 二进制入仓与否待定夺，未实施。
   descriptor 数：duck 15044、reader 11573
   （frametable 首词求和），Duck_db 7339、
   Duck_serve 1339、CamlinternalFormat 1298、
   Duck_fts 1018、Duck_sealed 629、Unix 377。
2. lazy open 收益：open 数据真驻留是 packed
   索引表的 chunk 校验表（段字节 1/32，10 万
   行索引表约 640KiB），目录解析原先整表驻留。
   现目录解析（streamed/whole 两路）只记录
   chunk 表在目录中的绝对偏移、跳读不分配，
   seg_chunk_table 按需单段读取（一段至多
   128KiB）+ 一条目缓存，保存后段记录同样只
   指目录偏移（emit_directory_pieces 记录
   偏移）；格式不变，旧文件照读。索引库
   reader：loaded live heap 661→49KiB、open
   HWM 4492→4016、点查 4704→4128。无索引库
   open 差（约 276）主要是解析代码页
   fault-in 与堆页触碰（live 仅 +18KiB），
   mmap catalog 救不了代码页，未做。索引
   arena 首 chunk 原按整索引大小分配（一次
   点查 live +2.2MiB），现封顶 128KiB（点查
   页缓存界），phase33 散扫 bulk fill 不变；
   索引点查 live 2881→479KiB。checkpoint
   planner 仍须把全部 chunk 表读入写新目录
   （瞬态，原为常驻；目录增量写未做，明记）。
3. 便宜实验：冷页驱逐（上）为本阶段主收益，
   reader 原型点查 HWM 4444→3936、idle RSS
   −568。MADV_RANDOM 对自身 text 段：点查/
   空跑均在噪声内，未取。链接旗：-z
   noseparate-code 空跑 −80/点查 0（且弱化
   W^X），-Bsymbolic/combreloc 噪声内，
   BIND_NOW 本就存在（FLAGS_1 NOW PIE），
   均未取。热函数聚拢/链接顺序未做：冷页
   驱逐后 text 驻留约 900KiB，剩余差主要在
   frametable 脏页（.data 约 850KiB）与
   libc/ld/libm（约 2000KiB，两边共有）。
4. 导入阈值曲线（峰值 KiB/时间 s，3 次中位；
   新增 OPENCODE_DUCK_CHECKPOINT_BYTES 钮，
   默认 256KiB、[16KiB,64MiB] 外回默认）：
   batch=500：128K 5844/10.84、256K
   5352/8.06、512K 5740/8.19、1M 6660/6.40、
   4M 12960/5.22。batch=2000：128K
   5728/4.41、256K 5860/5.24、512K
   6640/3.55、1M 7556/3.15、4M 12912/2.66
   （与统一 harness 的 5628/4.24 为不同轮次，
   噪声约 ±250KiB/±1s，fsync 抖动主导时间）。
   256KiB 是峰值拐点，保持默认；batch=500
   峰值 5352 已低于 sqlite 导入，但时间 8.06s
   被逐批 fsync 主导（ack 耐久契约，不以延迟
   fsync 换）。checkpoint 成本随阈值放大而
   摊薄（每 checkpoint 约 30–40ms：fsync+
   目录重写），O(表) 的部分是目录（含 chunk
   表）重写与 planner 读表，增量目录未做；
   4M 阈值峰值 12.9MiB 是 checkpoint 间驻留
   行/refs，不是 checkpoint 本身。

Unix stub 排 reader 后（lion 排法）：48 函数面
替代收益 descriptor 约 377（Unix）+1298
（Format，若连带）=1675，duck 15044→13369、
reader 11573→9898，均跨不过 8191 的哈希表
减半阈值，收益只剩约 28KiB text 页与
frametable 页，不值得先于 reader 拆分；本阶段
只更新盘点，未实施。Duck_fts（89KiB）/
Duck_sealed（58KiB）冷拆同理排 reader 后：
reader 原型已证明整段拿掉 serve/fts/sealed/
cli 才是量级解法，单拆冷模块收益在噪声级。

- 验证：新增 test_duck_phase226 24/24 ok
  （索引表 reload 点查首/中/尾/miss、open+
  point live heap 界、checkpoint 后同进程与
  reload 点查、二次 checkpoint、integrity、
  drop_cold_pages 幂等、阈值钮解析/钳制）。
  lib+bin 构建 rc=0（4.14.1 -j2，duck file
  核对 pie executable）。全量 test_duck_*
  209 个可执行文件 7442 ok/0 fail（基线 7418 + 本阶段 24，逐个亲跑）。TMPDIR 钉 .tmp-mem226 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；冷页驱逐在
  Windows/macOS 为 no-op（未验，驻留维持
  原样）；sealed 主库 checkpoint 仍走 reseal
  阈值；目录增量写、reader 二进制入仓、
  Unix stub、fts/sealed 冷拆未实施（盘点如
  上）；batch=500 时间仍被逐批 fsync 主导；
  不声称内存已打平 sqlite（空跑差约 316KiB、
  open 约 276、点查约 304，导入/list 已低于），
  不声称 lion 合并门槛满足。

## 第二百二十七阶段（2026-12-26，内存第十刀：slim reader 入仓、冷页驱逐扩面与 ctor 提前、峰值对账、RELR 重测，保持 PIE）

人话：phase226 量出的 reader 上限本阶段入仓成真
二进制 `duck-reader`（只链 Duck_db 读路径，不链
serve/fts/sealed/cli/client/domain/tokenizer/
geopoly，测试逐符号面核对），与 duck 同包四
二进制（opencode/duck/duck-reader/sqrequest，
stage guard 第五参要求 reader 在场，build.sh
构建/拷贝/strip/debug/归档/checksums/package.json
全线带上）。统一 harness（phase226 口径不变：
长驻进程、id/body190/n、10 万行、batch=2000、
VmHWM 5 次中位、sqlite 带 PRIMARY KEY 索引而
duck 流式键扫不对称明记）五项读数 KiB
（reader 读 + duck daemon 导入 / sqlite）：
空跑 3516/4328（低 812）、导入 5796/6652
（低 856，时间中位约 4.4s/5.6s）、open
4012/4376（低 364）、点查 4112/4436（低 324）、
list 4676/6448（低 1772）。五项全 ≤ sqlite，
且都不是贴线。但口径须说清：这是「读走
reader、写走 daemon」的路由下打平；全功能
daemon 单独同 harness 为空跑 4380（高 52）、
导入 5736（低 916）、open 4648（高 272）、
点查 4804（高 368）、list 5748（低 700），
daemon 本身仍未打平，不声称 daemon 打平。

reader 语义与回退（诚实界）：打开时快照，
他人后落的写不见、重开刷新；永不写库文件、
不取 daemon 锁、不跑跨文件事务恢复（挂着的
两阶段提交留给全功能 duck，快照可能是提交前
状态）；sealed 文件由 loader 分类
[unsupported] 拒绝、写 op 与 qualified/FTS
一律 [unsupported] 拒绝，须用全功能 duck；
serve 只 speak 帧协议子集（hello/ping/identify/
stats/row_get 单键/row_list/row_list_stream/
close/shutdown），单连接串行、其余在 backlog
排队；另有一次性 open/get/list。路由：
Duck_client.resolve_reader_exe（OPENCODE_DUCK_
READER_EXE 优先，其次运行程序同目录
duck-reader），缺席返回 None、调用方回退全
功能 daemon 并记录，读正确性不变、只峰值
不同；写路径 auto-spawn 永不走 reader。本
阶段只入仓二进制 + 解析路由 + 打包守卫，
ococ 内部读路径尚未自动改走 reader（快照
语义须调用方明确接受），不声称已全员切换。

冷页驱逐扩面（逐 section 量，mask 位见
duck_stubs.c，OPENCODE_DUCK_DROP_MASK 可覆写、
0 禁用；duck daemon 空跑/点查 9 次交错中位
KiB）：mask0 5192/5516；+.rela.dyn（1）
4544/4812；+.eh_frame_hdr（3）4504/4836；
+.gnu.hash/.dynsym/.dynstr/.gnu.version(_r)
（7）4472/4800；+.rela.plt（15）4428/4820；
+.eh_frame 本体（31，默认）4344/4776。
空跑逐段增量约 −648/−40/−32/−44/−84，点查
增量多在噪声内、总增量 −740。+.rodata（63）
4416/4844 无收益、+MADV_RANDOM text（127）
4564/4828 空跑更差，两者只留 opt-in 位不进
默认。.init 与 .plt 同页、.note 与 ELF 头同
页，无页对齐内部可驱。驱逐时机提前：独立
二进制链 pre-main constructor
（bin/duck_cold_ctor.c，嵌入库不链），loader
重定位后、OCaml 模块 init 前先驱一遍，main
再驱第二遍接 init refault 的页。dlopen 路径
核对：BIND_NOW + 版本脚本本地化全部符号，
sealed 懒加载 libcrypto/libz 不向主程序解析；
即便踩到已驱逐 dynsym 页也只是从文件
refault，测试在驱逐后做 seal/unseal 往返与
异常 unwind 均正常，只影响驻留不影响正确性。
热聚拢实验：-z noseparate-code 空跑/点查
4424/4756、--sort-section=name 4456/4744，
对默认 4356/4748 均无收益（且 noseparate
弱化 W^X），未取。libc 驻留（smaps 约
1592KiB，两边共有）：LC_ALL=C/C.UTF-8、
MALLOC_ARENA_MAX=1、glibc.malloc tunables
（trim/mmap threshold、arena、top_pad）空跑/
点查全在 ±150KiB 噪声内，本机环境本就是
POSIX locale，未动。Unix stub 按 lion 排法
仍最后，未实施。

峰值对账（驱逐没藏峰值）：VmHWM 是历史峰值，
loader 在 ctor 前 fault 进来的页已计入，后续
驱逐降不掉它。ctor 报告
（OPENCODE_DUCK_DROP_REPORT=1）duck 驱逐前
瞬间 VmHWM 3560KiB、reader 2972KiB，均远低
于各自服务峰值（daemon 点查 4804、reader
4112），即 loader 阶段峰值不是总峰值、驱逐
没有把峰值藏到读数之前。ru_maxrss 独立
对账（小 launcher wait4）：reader 一次性点查
4104KiB、duck help 3888、sqlite 一次性点查
4652，与 VmHWM 量级一致。

RELR 账面更新（当前二进制实测重链
-z pack-relative-relocs，未入仓、双构建仍待
用户裁定）：.relr.dyn 11.7KiB 替 .rela.dyn
728KiB。无驱逐时 RELR 空跑/点查 4456/4820
对普通 5148/5528（省约 692/708）；有默认
驱逐时 RELR 4328/4684 对普通 4356/4748，
剩余净收益仅约 28/64KiB（噪声量级），外加
文件小约 716KiB、ctor 前峰值 3620→2860KiB。
即旧账 RELR −1040（phase220 量级）已被驱逐
拿走绝大部分，剩余主要是文件体积与
loader 阶段峰值，不是服务峰值；是否值得
glibc ≥2.36 地板/双构建，数字如上供裁定，
本阶段不取。

- 验证：新增 test_duck_phase227 36/36 ok
  （mask 0/默认/幂等/逐位、驱逐后异常与
  sealed dlopen 往返、reader 符号面与体积、
  一次性 open/get、serve 子集+写拒绝+list
  流、点查 VmHWM 4088<4608 预算与 list
  4704<5632 预算、stage guard 缺/有 reader、
  build.sh 带 reader、resolve 路由三形）。
  lib+bin 构建 rc=0（4.14.1 -j2，duck 与
  duck-reader 均核对 pie executable）。全量
  test_duck_* 210 个可执行文件 7478 ok/0 fail
  （基线 7442 + 本阶段 36，逐个亲跑；phase174/
  198 两处三二进制打包 pin 随四二进制形状
  同步更新）。TMPDIR 钉 .tmp-mem227
  并清理，_build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验；reader 快照语义
  （不见后写、sealed/qualified/FTS 拒绝、
  单连接）如上，ococ 内部读未自动改走
  reader；冷页驱逐与 ctor 在 Windows/macOS
  为 no-op（未验）；RELR 双构建待用户裁定
  未取；daemon 单独空跑/open/点查仍高于
  sqlite（+52/+272/+368），打平只在读走
  reader 的路由下成立；不声称 lion 合并
  门槛满足。

## 第二百二十八阶段（2026-12-26，内部读路由 reader、代次一致性、RSS 预算门，保持 PIE）

人话：phase227 入仓的 slim reader 本阶段接进 ococ
内部读路径。门面分类（lion 裁定）：纯快照读走
reader 长驻 worker——row_get 单键点查、row_list、
fold_rows 流式 list、stats open 检查；其余一律走
全功能 daemon——写、事务（结构性：with_txn 内层
call 不经路由）、FTS、sealed、qualified/attached、
多键与批量 lookup、一切域语义 op（session_search
等）；identify 不路由（事务探活必须到 daemon 本
体）。分类是 Duck_client.call 的 op 白名单一处，
逐族调用方无需改：kv/session/project 等族的点查
与 list 自动走 reader，其写与复合 read-modify-write
（with_txn）自动走 daemon。纯读进程不再拉起
daemon（测试钉住：stats/点查/list 后 daemon socket
不存在），首写才拉起。

一致性用代次号 min-LSN（文件粒度）：daemon
save-before-ack，每笔 ack 的提交都改变文件代次
token（inode/size/mtime/ctime：journal 追加长
size、快照重写换 inode）。本进程写后 bump
write_generation；快照读要求 worker 快照代次等于
文件当前代次，落后则重启 worker 一次等新快照
（即 min-LSN 的「等」），重启仍追不上/失败则回
退 daemon。于是 read-your-writes 成立：ack 的写
已落盘、代次已变、下一次读重启 worker 读到新
文件；外部进程的写同理下一次读可见。诚实界：
与读并发 ack 的写可能不在该读的快照内（读在代
次检查点线性化），永不读到撕裂行（loader 丢撕
裂 journal 尾）；未提交事务状态对 reader 不可见；
reader 不取锁、不跑跨文件事务恢复，挂着的两阶
段提交快照可能是提交前状态（phase227 界不变）；
missing-table 首读回退 daemon（schema init 是写
侧域语义，fresh 文件 reader 快照无表、调用方
create 会撞 daemon 已 init 的表），按代次禁用
reader 直到文件代次移动、其后自动回 reader。
sealed 文件 spawn 前查 DUCKDB8 magic，永不进
reader。worker 长驻（每 client 进程一个、非每查
询 spawn，socket 在库旁、深路径超 sun_path 时落
临时目录 pid+文件哈希名），崩溃/空闲退出
（OPENCODE_DUCK_READER_IDLE_MS，默认 60s，0 关）
后重启一次、再失败回退 daemon；reader 缺失/握手
失败/OPENCODE_DUCK_READER=off/explicit socket
（防绕过 wrong-db 拒绝）/非文件库一律回退 daemon，
原因记 Duck_client.reader_route_state 与
<duck file>.reader.log（只记迁移，不逐读刷日志）。

打平口径（定版，lion 裁定）：同 harness、同数据、
同语义、多中位数、峰值+稳态、进程树口径、冷热
注明、按生产路由量、全功能 daemon 单独列；五项
峰值全不高于 sqlite 即打平。本阶段 harness：
长驻进程、id/body190/n、10 万行、batch=2000、
VmHWM 与 VmRSS 各 5 次中位、热文件（导入后复用）、
sqlite 为 sqlite3 -batch 长驻（PRIMARY KEY 索引，
duck 键扫流式无索引不对称明记）、duck 经帧协议
（reader 读 + daemon 导入为生产路由，daemon 单独
列）。读数 KiB（路由/daemon/sqlite，VmHWM）：
空跑 3668/4400/4360、导入 5756/5756/6632、open
3900/4564/4452、点查 4032/4772/4464、list
4700/5848/6536。五项路由峰值全低于 sqlite（低
692/876/552/432/1836），按定版口径打平；稳态
VmRSS 与峰值同量级（list 路由 4648、导入 daemon
5448，其余与峰值相等）。daemon 单独空跑/open/
点查仍高于 sqlite（+40/+112/+308），不声称 daemon
打平；daemon 差约 300 本阶段按 lion 裁定不再抠，
改设预算门防回退（下）。

两个附带数：reader 路由点查延迟增量约 0（噪声
内）：10 万行点查 reader 路由中位 40.4ms vs
daemon 直查 40.7ms（增量 −0.25ms，两边都被无索
引键扫主导）；100 行小表协议层 reader 477us vs
daemon 482us。ococ 自身 RSS（session list，
ru_maxrss 5 次中位，合成 HOME）：reader 路由
58324 KiB、daemon-only 58552（ococ 自身低 228）、
embedded 58792（低 468）；但进程树口径须明记：
ococ 本体约 58MiB 主导，reader 路由另加 reader
进程（open 峰值约 3.9MiB）、daemon-only 另加
daemon（约 4.6MiB），空库小数据时进程树总和
embedded 最小——路由的收益是纯读进程不拉起全功
能 daemon、大库读峰值按 reader 计，不是 ococ 本
体瘦身；ococ 甩掉 duck 读模块的本体降幅即上述
228–468 KiB 量级。

RSS 预算门（进测试防回退）：test_duck_phase228
钉 daemon 空跑 VmHWM < 4864 KiB、reader open/点查
< 4608 KiB（约 10% 余量），/proc 不可读时跳过。
CI 跑 test_duck_* 即带此门。

- 验证：新增 test_duck_phase228 49/49 ok（路由
  走 reader 且不拉 daemon、代次相等、写走 daemon
  且 read-your-writes、事务内读不碰 reader、FTS/
  多键/批量走 daemon、外部写下读可见、missing-
  table 回退与代次禁用、sealed 不走 reader 且
  daemon 答、缺失/损坏 reader 回退并记日志、
  reader=off、explicit socket 不路由、崩重启、
  空闲退出重生、预算门三项）。lib+bin 构建 rc=0
  （4.14.1 -j2）。全量 test_duck_* 211 个可执行文件 7527 ok/0 fail
  （基线 7478 + 本阶段 49，逐个亲跑）。
  TMPDIR 钉 .tmp-mem228 并清理，_build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、FTS
  真实语料同序未验；代次 token 是文件粒度 LSN
  等价物而非格式内 LSN（同 inode+size+mtime+
  ctime 的原地同长重写理论上不可见——现行写路径
  只有 journal 追加与 rename 重写、sealed 已排除
  路由，故 ack 提交必变 token）；写后紧跟读要付
  worker 重启+重载（10 万行约 open 量级），写密
  集 read-modify-write 应走事务（daemon）；reader
  与 daemon 可同驻（首写后），进程树总和见上；
  冷页驱逐/ctor 与 reader 空闲退出在 Windows/
  macOS 未验；RELR 双构建待用户裁定未取；daemon
  单独三项仍高于 sqlite，打平只在生产路由
  （读 reader、写 daemon）口径下成立；不声称
  lion 合并门槛满足。

## 第二百二十九阶段（2026-12-26，生产路由守成、lion 切默认条件、剩余缺口推进、打包全链冒烟，保持 PIE）

人话：phase228 内部读路由默认开，本阶段补 lion
切默认条件并守成。daemon 改按需拉起+空闲退出：
auto-spawn 注入 OPENCODE_DUCK_DAEMON_IDLE_MS
默认 60000（操作者已设则透传，0=永不；显式
duck serve 未设该变量仍常驻到手动 stop）。
连接空闲到期（且无打开事务）daemon 发
idle-close 帧后半关+drain：该帧证明竞态请求
从未被 handler 读过，客户端发送前 peek 到
idle-close/干净 EOF、或写撞 EPIPE 后读到该帧，
都可安全重发一次（auto 时重拉 daemon），不
双写、流式 fold 已折行数为 0；其余 io 错误
保持不重试（ack 可能已丢、写可能已落盘）。
无连接、无 attached schema 且空闲到期后
daemon 进程退出并删 socket；attached schema
钉住 daemon（重拉会丢挂载状态）、事务钉住
连接，均明记。reader 空闲退出核对不变
（OPENCODE_DUCK_READER_IDLE_MS 默认 60s）。
稳态进程树：写不频繁时 daemon 退出、只剩
ococ+reader（测试钉 socket 消失+reader 在场
+reader VmRSS 3932-4060KiB <4608 预算）；reader
也空闲到期后只剩 ococ。进程树账：reader+
daemon 同时常驻时树比 daemon-only 多约
3.7MiB（reader open 峰值量级），daemon 空闲
退出后稳态树为 ococ+reader，纯读进程仍不拉
daemon。

三项回归（test_duck_phase229 钉住）：min-LSN
写后立刻读不读旧（连续两轮写后读均新值）；
reader 崩溃（SIGKILL）后下一请求不丢、worker
新 pid 重启；reader 缺失回退 daemon 且
.reader.log 有 fallback 记录。路由分类回归
表逐项钉白名单：row_get 单键/row_list/stats
走 reader，多键/批量/写/batch/事务 begin-
commit/FTS/qualified/identify 走 daemon，
分类翻转即红。预算门补进程树稳态一条
（上）。

RSS 预算门守成复测（同 harness：长驻进程、
id/body190/n、10 万行、batch=2000、VmHWM
5 次中位、热文件、sqlite PRIMARY KEY 索引而
duck 键扫不对称明记；sqlite open 为 count(*)
扫描、list 为全行输出消费）：读数 KiB
（路由/daemon/sqlite）空跑 3536/4340/4320、
导入 5676/5676/9816（时间中位 duck 4.35s/
sqlite 3.88s）、open 3896/4652/6484、点查
4028/4676/4436、list 4672/5804/6396。五项
路由峰值全低于 sqlite（低 784/4140/2588/
408/1724），守成；daemon 单独空跑/点查仍
高 +20/+240，不声称 daemon 打平。

剩余缺口逐项：
- 写后读 worker 重启成本：reader 新增 reload
  op 原地重载快照，客户端代次落后时先 reload
  同 pid、失败（旧 reader 无此 op/传输/分类
  拒绝）才走原重启/回退。10 万行实测 reload
  中位 0.44ms vs spawn+hello+stats 5.83ms
  （约 13 倍）；代次在 reload 前采样，期间落
  的写使 token 落后、下一读再 reload，永不
  读旧。顺带修 reader_worker_dead 二次
  waitpid ECHILD 误判存活（曾把 reload 帧发
  进死 socket）与 client SIGPIPE 忽略。
- reader 代次 token 格式内 LSN 评估：真格式内
  LSN 须改格式并处理旧 reader 兼容，本阶段
  不取；token 加强为 inode/size/mtime+头尾各
  64 字节摘要，原地同长改写触头/尾即使
  mtime 还原也可见（测试钉）；ctime 故意
  排除（读头尾触发 atime 更新会自扰 ctime）。
  诚实界：原地同长改写只触中部且在同一
  mtime tick 内仍不可见——现行写路径只有
  journal 追加与 rename、sealed 不路由。
- sealed 主库 reseal 阈值与 checkpoint 解耦：
  驻留驱逐改按 checkpoint 阈值（默认 256KiB
  已提交明文增长，OPENCODE_DUCK_CHECKPOINT_
  BYTES 可调）以 work 文件懒重载驱逐，不
  unseal、不 reseal、不动 sealed 文件；reseal
  阈值（8MiB/1024 帧）只管整文件 reseal。
  6 万行不可压缩 body 批量写后 sealed inode
  不变、数据全对、daemon VmRSS 12596KiB
  （预算 <14336；无驱逐驻留为 11.4MB 正文加
  行开销量级）。Gc.compact 改到 handler loop
  浅栈处执行（commit 内旧 db 仍被栈引用、
  compact 释放不了，曾平台 13.8MiB）。
- 真实形态差分扩面：边缘 cell sqlite 往返
  （NULL/空串/int64 两极/REAL/非空 BLOB/
  CJK+emoji/引号换行 tab/5 万字长文/复合
  主键）import->export 后 quote dump 逐格等
  （一处明记界：duck cell 无 blob 型，空
  blob X'' 往返成空 text ''），integrity ok。
- FTS 语料扩面：unicode61 非 porter 语料
  300 文档（变音 café/résumé、数字、连字符、
  重复文档、空/短文档）14 查询与 sqlite
  FTS5 bm25 同序同分（权重 2.0/1.0）；CJK
  语料单独特征化：duck unigram+bigram 分词
  （phase202 有意偏离 sqlite unicode61 整串
  一 token）使 数据库/迁移/指南 查询为
  sqlite 的超集（80/40、80/0、40/0），不声称
  CJK 同序。

打包四二进制全链冒烟：release/build.sh
--out 临时目录 rc=0，stage guard ok
（opencode/duck/duck-reader/sqrequest 在场、
无捆绑 sqlite3），checksums.txt sha256sum
-c 八项全 OK，tgz 11M、standalone tar.gz
11M、四 debug 文件齐；解包后四二进制均
pie executable stripped（opencode 28M、duck
3.0M、duck-reader 2.2M、sqrequest 1.7M），
package.json 四 bin 齐，GLIBC 最高 2.29
低于 2.31 地板。启动冒烟：opencode
--version v2.5.1、duck help、duck-reader
help、sqrequest --help 均 rc=0；隔离 HOME
stage 版 opencode session list rc=0，
.reader.log 显示走打包 sibling duck-reader、
missing-table 回退 daemon 建表后回 reader。

- 验证：新增 test_duck_phase229 68/68 ok
  （分类表、idle env 解析、min-LSN+reload
  同 pid、crash 重启、缺失回退+日志、token
  摘要、idle-close 帧+daemon 退出、respawn
  请求不丢、稳态树预算、sealed 解耦、边缘
  cell 差分、FTS 差分+CJK 超集）。lib+bin
  构建 rc=0（4.14.1 -j2，四二进制 pie）。
  全量 test_duck_* 212 个可执行文件 7594 ok
  （基线 7527 + 本阶段 68 = 7595，差 1 为
  phase77 计时检查 worst bulk save 抖动：
  全量轮红、单跑复跑 18/18 绿一次、17/18
  红一次，worst_save 0.023s/0.078s 跨阈值，
  与本阶段改动无关的 fsync 抖动；全量环境
  OPENCODE_DUCK_DAEMON=off，daemon/reader
  用例自设 auto+exe）。
  TMPDIR 钉 .tmp229 并清理，_build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分、
  FTS 真实语料同序未验（合成语料如上，CJK
  为有意超集偏离）；空 blob 类型丢失如上；
  daemon 空闲退出在 Windows/macOS 未验，
  attached schema 钉住 daemon 不退出；格式内
  LSN 未做（评估如上）；RELR 双构建待用户
  裁定未取；daemon 单独空跑/点查仍高于
  sqlite，打平只在生产路由口径下成立；不
  声称 lion 合并门槛满足。

## 第二百三十阶段（2026-12-26，剩余完成项矩阵扩面 + lion 排序三真阻塞并入，保持 PIE）

人话：内存守成与切默认条件已满足，本阶段不改
产品代码（纯测试+文档），把剩余完成项逐项扩面
量读数，并按 lion 排序并入三项真阻塞的本机可
做部分。新增 test_duck_phase230，187 项。

lion 1）真实 opencode.db 本体差分（本机可做
部分）：用产品 store API（create_session +
append_message user/assistant 轮次 + instruction
state）生成有内容库——40 会话、每会话 6 轮、
session_message 240 行、session_part 120 行、
33 表全在场——再 duck→sqlite 导出（integrity
ok、session_v2 40 行）→sqlite 回导入→duck，
33 表逐表逐格等、4414 格、回导入 skipped 为
空。诚实界：会话内容是合成真实形态数据、进程
内生成，本阶段纪律不跑免费模型、未碰真实库/
密钥，故这不是真实 opencode.db 本体差分，
该项仍未满足、仍是合并门槛缺口。

lion 2）serve 常驻孤儿清理矩阵：父进程被
kill -9、daemon 成孤儿（ppid 变 1）仍占
serve 锁与 socket 时——同文件第二 serve 被
锁拒绝（lock-timeout 口径）、新客户端
identify 核对后接管孤儿写读成功、stop 清理
孤儿（socket 消失、进程退出、锁释放）、清理
后 ack 写仍在且新 daemon 重拉、daemon 被
kill -9 后残留 stale socket 不挡下一次写
重拉且 ack 数据保留。矩阵 10 项全绿。

lion 3）Windows/macOS CI 冒烟方案：本机只验 Linux，
Windows/macOS 真机未验。CI 方案（待
CI 落地执行，本阶段只写口径）：GitHub Actions
windows-latest + macos-latest 各跑
release/build.sh 对应 target 打包、stage guard
四二进制、opencode --version / duck help /
duck-reader help / sqrequest --help、隔离 HOME
session list、test_duck_phase228/229/230 子集
（reader/daemon 空闲与崩溃、孤儿清理在
Windows 无 unix socket/ppid 语义处须先适配再
开门禁，不得直接照搬 Linux 断言）；macOS 另
验冷页驱逐/ctor 与 daemon 空闲退出。CI 红
之前不声称 Windows/macOS 可用。

其余逐项：
- 真实形态差分再扩：16 张真实形态表×160 行
  ×8 列 + FK 子表/WITHOUT ROWID 复合主键/
  AUTOINCREMENT/CHECK+DEFAULT 四表，20 表
  21480 格 sqlite 导入→duck→sqlite 导出逐表
  quote dump 逐格等，索引名集 52=52（parent/
  唯一复合/partial/表达式 lower 四类），聚合
  五项等，integrity/FK check 干净，导出后
  AUTOINCREMENT 续号 81；import skipped 仅
  sqlite_sequence 内部表一项（明记）。
- FTS 语料再扩：porter unicode61 rd2 600 文档
  20 查询 2450 hits、ascii 240 文档 6 查询
  680 hits、公开形态合成语料（news/wiki 形
  dateline/author/category，本夹具自写、无第三
  方文本）300 文档 6 查询 263 hits，三组均与
  sqlite FTS5 bm25 同序同分（权重 2.0/1.0）。
  FTS 真实语料同序仍未验（合成语料如上）。
- sealed/挂载/2PC 回归矩阵：四 seal 模式
  （none/machine/user-key/machine+user）往返
  逐字等 + 错因子统一 corrupt 拒绝 + 篡改
  统一拒绝；挂载矩阵 plain/sealed/readonly/
  错钥/篡改/缺失新建/detach 清 work dir；
  三文件 2PC 在全部十个协议点（preparing/
  backup×3/prepared/saved×3/committed/
  cleanup）kill -9 恢复一致全旧或全新；
  sealed 挂载 2PC 四点同口径。
- reader/daemon 空闲与崩溃矩阵：reader 双杀
  双重启、空闲退出重生新 pid、reader=off 走
  daemon、损坏 reader 回退 daemon 并记日志；
  daemon 双轮空闲退出重拉、attached schema
  钉住 daemon 过空闲界、detach 后退出、打开
  事务钉住连接过空闲界后 commit 成功、
  daemon kill -9 重拉写不丢。
- fsync 顺序审计：静态调用点 duck_db 57、
  duck_sealed 11、duck_serve 3、sqlite_file 7
  （含注释提及，测试钉下限防删）；顺序读码
  核对：write_atomic/write_atomic_with 为
  同目录 temp→fchmod 0600→fsync 文件→rename
  →fsync 目录；journal 追加单写+fsync 后才
  ack（daemon save-before-ack）；2PC intent
  temp+fsync+rename+目录 fsync；sealed 走
  write_atomic_with 同纪律。行为半边由矩阵
  钉住：ack 后 kill -9 daemon/孤儿清理后数据
  在。诚实界：目录 fsync 是 best-effort（错误
  吞掉），真断电耐久未验（无断电注入），
  Windows 目录 fsync 语义不同、未验。
- 多机不支持口径写明：多机共享同一库文件不
  支持。duck 是单机数据库：daemon socket 与
  serve 锁（lockf 咨询锁）均为本机语义，
  NFS/SMB/多机同时打开同一 .duck 文件不在
  支持范围，锁与代次 token 不跨机；多机场景
  应每机一份库、靠上层同步，不得共享文件。
- geopoly 实验性标注：geopoly 实验性。
  lib/duck_geopoly.ml 按 sqlite geopoly 文档
  实现，本机 sqlite3 无 geopoly 模块、无真
  geopoly 差分对照，故标注实验性：函数面
  可用但不声称与 sqlite geopoly 逐格等价，
  待有 geopoly 的 sqlite 构建差分后摘标。
- 打包与文档收口清单：测试内静态清单钉
  stage guard 四二进制+无捆绑 sqlite3、
  package.json 四 bin、duck/duck-reader ELF
  ET_DYN（PIE）、本文诚实界短语；全链冒烟
  实跑 release/build.sh --out 临时目录 rc=0，
  stage guard ok，checksums 八项全 OK，tgz
  与 standalone tar.gz 各 11M、四 debug 齐，
  解包四二进制均 pie executable stripped
  （opencode 28M、duck 3.0M、duck-reader
  2.2M、sqrequest 1.7M），GLIBC 最高 2.29
  低于 2.31 地板，--version/help/session
  list（隔离 HOME）均 rc=0。

- 验证：新增 test_duck_phase230 187/187 ok
  （打包/文档清单、fsync 审计、差分 20 表
  21480 格、FTS 三语料 1140 文档 32 查询
  3393 hits、sealed/挂载/2PC 矩阵、生成库
  差分 33 表 4414 格、reader/daemon 矩阵、
  孤儿矩阵）。lib+bin 构建 rc=0（4.14.1
  -j2，四二进制 pie）。全量 test_duck_* 213
  个可执行文件 7781 ok/7782 项（基线 7594 +
  本阶段 187 = 7781；phase77 计时项本轮过、
  phase192 一项全量轮抖动红、单跑复跑 30/30
  绿，与本阶段改动无关——本阶段未改产品
  代码）。TMPDIR 钉 .tmp230 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验；
  Windows/macOS 真机未验（只有 CI 方案）；
  全量 runtest 未跑（本地只跑 test_duck_*，
  全量归 CI）；真断电耐久未验、目录 fsync
  best-effort；geopoly 实验性、无真差分；
  多机共享同一库文件不支持；daemon 单独
  空跑/点查仍高于 sqlite，打平只在生产路由
  口径下成立；不声称 lion 合并门槛满足。

## 第二百三十一阶段（2026-12-26，差分/矩阵再扩、文档收口清单、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase231，116 项。

- 差分再扩（边缘/FK 链/大格）：四级 FK 链
  （lvl1→lvl2→lvl3→lvl4 各 60 行）+ edge 表
  306 行（NULL/空串/int64 两极/REAL 极值/
  CJK+emoji/引号换行 tab 反斜杠/20 万字长文/
  10 万字节 blob）+ DESC/COLLATE NOCASE/
  partial unique/表达式索引共 6 索引；sqlite
  import→duck→sqlite export→回导入→再导出
  两轮，逐表 quote dump 逐格等、索引名集等、
  integrity ok、foreign_key_check 空、FK 四表
  join 计数 60、大格 length 200000/100000 保
  持。一处明记界（本轮实测复现）：duck cell
  无 blob 型，合法 UTF-8 的 blob 往返成 text
  型（字节逐字保持、typeof 变，length() 对
  含 NUL 的 text 按 sqlite 语义截断计数）；
  非法 UTF-8 blob 保持 blob 型逐格等。
- 差分再扩（生成库扩规模）：store API 生成
  60 会话×8 轮（phase230 为 40×6），含一条
  12 万字长消息与 unicode/emoji 标题，
  session_message 480 行、33 表全在场；
  duck→sqlite export（integrity ok、
  session_v2 计数 60）→回导入，33 表逐格等、
  共 7934 格。诚实界不变：合成真实形态，
  未跑模型、未碰真实库，不是真实
  opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 1
  语料 400 文档 16 查询（phrase/prefix/NEAR/
  列过滤/boolean/括号/^/变音折叠/数字）与
  sqlite FTS5 bm25（权重 2.0/1.0）同序同分，
  1320 hits；trigram 语料 200 文档 5 查询
  （子串短语/OR/列过滤）同序同分，240 hits。
  CJK 超集偏离明记并钉测试：duck unicode61
  把 CJK 切 unigram+bigram，sqlite unicode61
  把 CJK 连串作一 token；查询「数据库」duck
  hits=[c1,c2]、sqlite hits=[c2]，duck 为
  严格超集——这是已知偏离，不声称 CJK 查询
  与 sqlite 同序同分。FTS 真实语料同序仍
  未验（本轮为合成/公开形态语料）。
- 矩阵再扩（未覆盖组合）：sealed 四模式
  （none/machine/user-key/machine+user）逐个
  attach 挂载、限定读、detach 清理（/dev/shm
  临时件计数回基线），非 none 三模式各错一
  因子统一拒绝且无挂载残留；machine+user
  sealed 挂载 2PC 在 prepared/saved:aux/
  saved:main/committed/cleanup 五点 kill -9
  后主库与挂载库一致（全旧或全新）、无
  .duck-txn/.duck2pc 残留；reader 与 daemon
  双空闲（各 400ms）双双退出后读重生正确；
  daemon ack 写后 kill -9，reader 路由仍读
  到 ack 行、下一写重生 daemon 不丢；孤儿
  reader（父进程不 disconnect 直接死）自行
  退出不滞留。fsync 顺序本轮以 ack-then-
  kill 行为半边复核，静态审计见 phase230；
  真断电仍未验。
- 预算守成（五项路由 vs sqlite 复测）：同
  harness 口径（长驻进程、id/body190/n、
  10 万行、batch=2000、VmHWM 5 次中位、热
  文件、sqlite PRIMARY KEY 索引而 duck 键扫
  不对称明记；本轮 harness 为每项新进程、
  sqlite list 全行输出写文件消费）。读数
  KiB（路由/daemon/sqlite）：空跑
  3632/4272/3760、导入 5544/5544/6632、
  open 3904/4576/4232、点查 3960/4632/4316、
  list 4752/5788/4228。路由绝对数与
  phase229（3536/5676/3896/4028/4672）同量
  级守成（差 −132..+96）；四项路由低于
  sqlite（低 128/1088/328/356），list 路由
  本 harness 高 sqlite 524——phase229 的
  sqlite list 为 6396、本轮新进程 harness
  sqlite list 仅 4228，口径差在 sqlite 侧，
  故本轮不以此 harness 声称五项打平，打平
  口径仍以 phase228/229 定版 harness 为准
  并明记此差。daemon 单独空跑/open/点查/
  list 仍高于 sqlite，不声称 daemon 打平。
  预算门进测试复核绿：daemon idle VmHWM
  4456<4864、reader open 3960<4608、reader
  point 4048<4608。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161729B、standalone tar.gz
  11161469B、四 debug 齐；解包四二进制均
  pie executable stripped（opencode
  28503368、duck 3089256、duck-reader
  2227848、sqrequest 1694600），四者 GLIBC
  最高 2.29 低于 2.31 地板，隔离 HOME
  --version 与 session list 均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 60 会话/33 表/7934 格逐格等，
  但内容为合成；卡在无真实内容库可碰（本机
  真实库为空壳），须有真实内容库本体才能关。
- FTS 真实语料同序：未验。合成/公开形态
  语料已扩至 unicode61/trigram/porter/ascii
  多分词器同序同分，CJK 为已知超集偏离；
  卡在无真实会话语料。
- Windows/macOS 真机：未验，只有 phase230
  的 CI 冒烟方案；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase231 116/116 ok
  （打包/文档清单、边缘差分两轮、FTS
  unicode61 400 文档 16 查询 1320 hits +
  trigram 200 文档 5 查询 240 hits + CJK
  超集、生成库差分 33 表 7934 格、sealed
  四模式挂载、machine+user 挂载 2PC 五点、
  reader/daemon 双空闲、ack-then-kill、孤儿
  reader、预算门三项）。lib+bin 构建 rc=0
  （4.14.1 -j2，四二进制 pie）。全量
  test_duck_* 214 个可执行文件 7898 ok/0 fail
  （基线 7782 项含 phase192 抖动项本轮过 +
  本阶段 116 = 7898，逐个亲跑，口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。TMPDIR 钉 .tmp231
  并清理，_build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （只有 CI 方案）；全量 runtest 未跑（本地
  只跑 test_duck_*，全量归 CI）；真断电耐久
  未验、目录 fsync best-effort；geopoly
  实验性、无真差分；多机共享同一库文件不
  支持；合法 UTF-8 blob 往返成 text 型
  （字节保持、typeof 变）；list 路由本轮
  harness 高于 sqlite、五项打平不以本轮
  harness 声称，daemon 单独仍高于 sqlite；
  不声称 lion 合并门槛满足。

## 第二百三十二阶段（2026-12-26，CI 草案入仓、差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档+CI 草案文件），
把剩余未验证项里本机可做的再扩一轮；Windows/
macOS 的 CI 冒烟方案从文档落成 workflow 草案
文件入仓，但明记未实跑。新增
test_duck_phase232，100 项。

- CI 方案落地文件（草案入仓评估）：
  .github/workflows/duck-ci-draft.yml 入仓。
  评估结论：只用 workflow_dispatch 手动触发
  （带 RUN-DRAFT 确认输入），无 push/
  pull_request 触发，入仓本身不跑任何东西、
  不影响现行 test.yml（ubuntu runtest）。
  内容：ubuntu-22.04/windows-latest/
  macos-latest 矩阵、OCaml 4.14.1、四二进制
  （opencode/duck/duck-reader/sqrequest）
  构建、--version/help 冒烟、隔离 HOME 基本
  读写（session list 两遍重开）、test_duck
  子集。文件头明记 DRAFT — NOT RUN、从未
  执行、Win/mac 未验证；首跑须定夺的未知项
  （Windows unix socket//dev/shm/目录 fsync/
  .exe 命名与 build.sh bash 依赖、macOS
  socket 路径长/F_FULLFSYNC/Gatekeeper、
  各 runner sqlite3 CLI）逐条写在草案头。
  静态测试钉死：NOT RUN 标记、无自动触发、
  三 runner、4.14.1、四二进制、冒烟与基本
  读写步骤齐。草案未实跑，不声称 Windows/
  macOS 已验。
- 差分再扩（新形）：自引用 FK 树 240 节点
  （深 5）+ 多对多 junction WITHOUT ROWID
  复合 PK 400 链（author/book 各 40，meta 含
  JSON/date/uuid 文本）+ UNIQUE 含 NULL
  （43 行 NULL code）+ CHECK + REAL 特殊值
  （0.1/1e308/最小正规/1e-320/-0.0）共
  208 行；两轮 import→export→回导入→再导出
  逐表 quote dump 逐格等、integrity ok、
  foreign_key_check 空、WITHOUT ROWID 形
  保持。一处明记形差（本轮实测）：列级
  UNIQUE 约束导出为命名唯一索引
  uniq_code_unique_idx（语义等、名异于
  sqlite_autoindex），第二轮起名字稳定；
  测试按此精确钉死，不声称索引名逐字等。
- 差分再扩（生成库扩规模）：store API 生成
  80 会话×10 轮（phase231 为 60×8），含一条
  15 万字长消息，session_message 800 行、
  33 表逐格等共 12334 格。诚实界不变：
  合成真实形态，未跑模型、未碰真实库，
  不是真实 opencode.db 本体差分。
- FTS 再扩：porter unicode61 语料 300 文档
  6 查询（词干形 run/database/migrating/
  boolean/列过滤/NOT）与 sqlite FTS5 bm25
  同序同分，420 hits；ascii 语料 200 文档
  5 查询同序同分，300 hits。CJK 超集偏离
  沿 phase231 明记；FTS 真实语料同序仍未验。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4340<4864、reader open 4004<4608、
  reader point 4092<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准，本轮不以新 harness 声称；daemon
  单独仍高于 sqlite，不声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11162644B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest
  1694600），四者 GLIBC 最高 2.29 低于
  2.31 地板，隔离 HOME --version 与
  session list 均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 80 会话/33 表/12334 格逐格等，
  但内容为合成；卡在无真实内容库可碰（本机
  真实库为空壳），须有真实内容库本体才能关。
- FTS 真实语料同序：未验。合成/公开形态
  语料已扩至 unicode61/trigram/porter/ascii
  多分词器同序同分，CJK 为已知超集偏离；
  卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（.github/workflows/duck-ci-draft.yml，
  手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase232 100/100 ok
  （CI 草案静态钉死、差分新形两轮、FTS
  porter 300 文档 420 hits + ascii 200 文档
  300 hits、生成库差分 33 表 12334 格、
  预算门三项）。lib+bin 构建 rc=0
  （4.14.1 -j2，四二进制 pie）。
  全量 test_duck_* 215 个可执行文件
  7998 ok/0 fail（基线 7898 + 本阶段 100；
  phase77 一项计时项全量负载下抖动红一次，
  单独重跑 18/18 绿，口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp232 并清理，_build-sq
  未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；列级 UNIQUE 导出为命名
  唯一索引（语义等、名异）；合法 UTF-8
  blob 往返成 text 型（字节保持、typeof
  变）；不声称 lion 合并门槛满足。

## 第二百三十三阶段（2026-12-26，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase233，129 项。

- 差分再扩（新形）：复合 FK（cparent 60 行、
  cchild 240 行含 15 行全 NULL 复合键，
  ON DELETE CASCADE / ON UPDATE SET NULL）+
  STRICT 表 120 行 + STORED 生成列 120 行
  （doubled/label）+ DEFAULT 表达式/CHECK
  IN 列表/COLLATE RTRIM 表 180 行（45 行
  全默认填充）+ 3 索引；两轮 import→export→
  回导入→再导出逐表 quote dump 逐格等、索引
  名集等、integrity ok、foreign_key_check
  空、复合 FK join 225。形差精确钉死（本轮
  实测 schema）：复合 FK 动作、CHECK IN、
  DEFAULT（括号形归一为 42/1.5）保留；
  STRICT 导出丢失、STORED 生成列导出为普通
  列（值保持、生成语义丢失）、COLLATE RTRIM
  导出丢失——三处均为已知形差，不声称
  schema 逐字等。
- 差分再扩（生成库扩规模）：store API 生成
  100 会话×12 轮（phase232 为 80×10），含
  一条 18 万字长消息，session_message
  1200 行、33 表逐格等共 17614 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：trigram 240 文档 5 查询（子串
  短语/OR/列过滤/NOT）360 hits、porter
  unicode61 250 文档 5 查询（NEAR/短语/
  前缀/列过滤 NEAR）250 hits、unicode61
  变音折叠语料 320 文档 6 查询以非默认
  bm25 权重 3.0/0.5 计 560 hits，三组均与
  sqlite FTS5 同序同分。CJK 超集偏离沿
  phase231 明记；FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 恢复族）：duck 二进制对合成
  文件逐项实跑 integrity-check ok、backup
  行保持、vacuum 行保持、checkpoint passive、
  pragma user_version、analyze、reindex、
  dump→import 行保持、seal（machine 合成
  因子）→sealed-info 报 machine→unseal 行
  保持、错 machine 因子 unseal 拒绝、stop
  无 daemon 时 rc=1 报 unreachable 不挂死
  （精确钉死）。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4328<4864、reader open 3828<4608、
  reader point 3916<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不声称
  daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11162644B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest
  1694600），四者 GLIBC 最高 2.29 低于
  2.31 地板，隔离 HOME --version
  （opencode v2.5.1）与 session list 均
  rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 100 会话/33 表/17614 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  trigram/porter NEAR/unicode61 非默认权重
  同序同分，CJK 为已知超集偏离；卡在无真实
  会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase233 129/129 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS trigram 240 文档 360 hits + porter
  NEAR 250 文档 250 hits + unicode61 权重
  3.0/0.5 320 文档 560 hits、生成库差分
  33 表 17614 格、CLI 恢复族矩阵、预算门
  三项）。lib+bin 构建 rc=0（4.14.1 -j2，
  四二进制 pie）。全量 test_duck_* 216 个可执行文件
  8127 ok/0 fail（基线 7998 + 本阶段 129，
  逐个亲跑，口径 OPENCODE_DUCK_DAEMON=off、
  隔离 HOME）。
  TMPDIR 钉 .tmp233 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；STRICT/STORED 生成列/
  COLLATE RTRIM 导出形差（值保持、形丢失，
  已钉死）；列级 UNIQUE 导出为命名唯一索引
  （语义等、名异，phase232）；合法 UTF-8
  blob 往返成 text 型（字节保持、typeof
  变，phase231）；不声称 lion 合并门槛满足。

## 第二百三十四阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase234，130 项。

- 差分再扩（新形）：AUTOINCREMENT 表 140 行
  （int64 极值 45 行、非 UTF-8 blob 全保持、
  删除后尾插 5 行）+ 部分/表达式/DESC 三
  索引表 200 行 + DEFERRABLE INITIALLY
  DEFERRED FK（ON DELETE SET DEFAULT）子表
  160 行（含 13 行 NULL）+ VIRTUAL 生成列
  表 100 行 + 引号关键字标识符表 "order"
  80 行 + view/trigger；两轮 import→export→
  回导入→再导出逐表 quote dump 逐格等
  （vgen 比 id/base）、索引名集等、integrity
  ok、foreign_key_check 空。形差精确钉死
  （本轮实测 schema）：AUTOINCREMENT、部分
  索引 WHERE、表达式索引 lower()、DEFERRABLE
  保留；VIRTUAL 生成列导出为普通列且值变
  NULL（与 phase233 STORED 值保持不同）、
  view 与 trigger 导出丢失、sqlite_sequence
  为唯一 import 跳过项（内部表）——均为已知
  形差，不声称 schema 逐字等。
- 差分再扩（生成库扩规模）：store API 生成
  120 会话×12 轮（phase233 为 100×12），含
  一条 20 万字长消息，session_message
  1440 行、33 表逐格等共 21134 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：ascii 260 文档 5 查询 390 hits、
  unicode61 remove_diacritics 0 变音敏感语料
  280 文档 5 查询 420 hits、porter unicode61
  300 文档 5 查询以非默认 bm25 权重 0.5/3.0
  计 300 hits，三组均与 sqlite FTS5 同序同分。
  CJK 超集偏离沿 phase231 明记；FTS 真实
  语料同序仍未验。
- 矩阵再扩（CLI 第二轮）：duck 二进制对合成
  文件逐项实跑 dot 形 .integrity-check ok、
  recover 行保持、pragma user_version=7 设后
  读回 7、checkpoint truncate/full、analyze
  带表参、reindex 带名参、.dump 非空、未知
  命令 rc=1、integrity-check 缺文件 rc=1、
  backup 缺参 rc=1（均精确钉死、不挂死）。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4336<4864、reader open 3840<4608、
  reader point 3928<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不声称
  daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161730B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable（opencode
  28503368、duck 3089256、duck-reader
  2227848、sqrequest 1694600），四者 GLIBC
  最高 2.29 低于 2.31 地板，隔离 HOME
  --version（opencode v2.5.1）与 session
  list 均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 120 会话/33 表/21134 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  ascii/unicode61 rd0/porter 非默认权重
  同序同分，CJK 为已知超集偏离；卡在无真实
  会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase234 130/130 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS ascii 260 文档 390 hits + unicode61
  rd0 280 文档 420 hits + porter 权重
  0.5/3.0 300 文档 300 hits、生成库差分
  33 表 21134 格、CLI 矩阵第二轮、预算门
  三项）。lib+bin 构建 rc=0（4.14.1 -j2，
  四二进制 pie）。全量 test_duck_* 217 个可执行文件
  8257 ok/0 fail（基线 8127 + 本阶段 130，
  逐个亲跑，口径 OPENCODE_DUCK_DAEMON=off、
  隔离 HOME）。
  TMPDIR 钉 .tmp234 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；VIRTUAL 生成列值导出变
  NULL、view/trigger 导出丢失（已钉死）；
  STRICT/STORED 生成列/COLLATE RTRIM 导出
  形差（phase233）；列级 UNIQUE 导出为命名
  唯一索引（phase232）；合法 UTF-8 blob
  往返成 text 型（phase231）；不声称 lion
  合并门槛满足。

## 第二百三十五阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase235，146 项。

- 差分再扩（新形）：WITHOUT ROWID 复合 PK
  父表 60 行 + 复合 FK 子表 150 行（ON UPDATE
  CASCADE / ON DELETE RESTRICT、9 行 NULL 对）
  + 复合 UNIQUE(a,b) 含 NULL 组合 120 行
  （NULL/NULL 30 行）+ 部分唯一索引 + 表达式
  默认值（6*7、'x'||'y'、1.0/4）与
  CURRENT_TIMESTAMP 默认、表 CHECK 表 90 行
  + COLLATE NOCASE 列与 NOCASE 唯一索引表
  100 行 + TEXT/BLOB/NUMERIC/REAL 亲和与
  INTEGER PRIMARY KEY DESC 表 80 行 + 复合
  DESC 索引与 ORDER BY NULLS FIRST/LAST 表
  120 行 + 嵌套 SAVEPOINT 回滚表（终局
  40 行）；两轮 import→export→回导入→再导出
  逐表 quote dump 逐格等（affinity 比类型稳
  定列 id/t/n/r）、integrity ok、
  foreign_key_check 空。形差精确钉死（本轮
  实测 schema）：WITHOUT ROWID、复合 FK、
  部分唯一 WHERE、CURRENT_TIMESTAMP 默认、
  CHECK、索引 COLLATE NOCASE、复合 DESC
  索引保留；复合 UNIQUE 导出为命名唯一索引
  compuniq_a_b_unique_idx（语义等、名异）、
  表达式默认值导出丢失（值已物化）、列级
  COLLATE NOCASE 导出丢失（等值比较回
  binary，显式 COLLATE 仍折叠）、BLOB/无
  亲和列 REAL 往返成 text 型（文本形保持、
  typeof 变）——均为已知形差，不声称
  schema 逐字等。CHECK/DEFAULT 子查询形
  sqlite 本身拒绝，已钉死。
- 差分再扩（生成库扩规模）：store API 生成
  140 会话×12 轮（phase234 为 120×12），含
  一条 25 万字长消息，session_message
  1680 行、33 表逐格等共 24654 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 tokenchars '-_' 300
  文档 5 查询 450 hits、trigram
  case_sensitive 1 280 文档 5 查询 420
  hits、porter unicode61 remove_diacritics 0
  320 文档 5 查询以等非默认 bm25 权重
  1.5/1.5 计 320 hits，三组均与 sqlite
  FTS5 同序同分。CJK 超集偏离沿 phase231
  明记；FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第三轮）：duck 二进制对合成
  文件逐项实跑 help 列命令、checkpoint
  restart、pragma page_size/journal_mode 读、
  pragma application_id 无映射 rc=1 拒绝
  （精确钉死）、dot 形 .backup/.vacuum/
  .recover、dump 到文件→import 回环行保持、
  vacuum/import/pragma/sealed-info/unseal/
  checkpoint 缺文件均 rc=1 不挂死。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4188<4864、reader open 4020<4608、
  reader point 4108<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不声称
  daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11162720B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest
  1694600），四者 GLIBC 最高 2.29 低于
  2.31 地板，隔离 HOME --version
  （opencode v2.5.1）、session list 与
  duck help 均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 140 会话/33 表/24654 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  tokenchars/trigram case_sensitive/porter
  rd0 同序同分，CJK 为已知超集偏离；卡在无
  真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase235 146/146 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS tokenchars 300 文档 450 hits + trigram
  case 280 文档 420 hits + porter rd0 权重
  1.5/1.5 320 文档 320 hits、生成库差分
  33 表 24654 格、CLI 矩阵第三轮、预算门
  三项）。lib+bin 构建 rc=0（4.14.1 -j2，
  四二进制 pie）。全量 test_duck_* 218 个可执行文件
  8403 ok/0 fail（基线 8257 + 本阶段 146，
  逐个亲跑，口径 OPENCODE_DUCK_DAEMON=off、
  隔离 HOME）。
  TMPDIR 钉 .tmp235 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；复合 UNIQUE 导出为命名唯一
  索引、表达式默认值与列级 COLLATE 导出
  丢失、BLOB/无亲和列 REAL 往返成 text 型
  （已钉死）；VIRTUAL 生成列值导出变
  NULL、view/trigger 导出丢失（phase234）；
  STRICT/STORED 生成列/COLLATE RTRIM 导出
  形差（phase233）；合法 UTF-8 blob 往返成
  text 型（phase231）；不声称 lion 合并
  门槛满足。

## 第二百三十六阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase236，155 项。

- 差分再扩（新形）：FK ON DELETE SET NULL /
  SET DEFAULT / ON UPDATE CASCADE 实触发表
  （父 37 行、子 120 行）+ 表达式唯一索引
  coalesce NULL 归一表 81 行（单 NULL/NULL
  行）+ 覆盖索引 (a,b,c) 表 100 行 + 特殊值
  表 80 行（int64 极值、Inf/-Inf、-0.0、
  1e-300、emoji/组合字符/空串/换行文本、
  zeroblob/unhex/空 blob）+ 显式负 rowid 表
  60 行 + UPSERT/OR IGNORE/REPLACE 终局表
  90 行 + CTAS 物化表 50 行 + CURRENT_DATE/
  CURRENT_TIME 默认表 60 行 + WITHOUT ROWID
  TEXT COLLATE NOCASE 主键表 60 行；两轮
  import→export→回导入→再导出逐表 quote
  dump 逐格等（special 比 id/i/t 稳定列）、
  integrity ok、foreign_key_check 空。形差
  精确钉死（本轮实测）：FK 三动作、日期默认、
  WITHOUT ROWID+NOCASE 主键、表达式唯一
  索引、覆盖索引保留；列级 UNIQUE 导出为
  命名唯一索引 fk_parent_code_unique_idx；
  NUL/空 blob 往返成 length=0 text 型（40 行）、
  Inf/-Inf 往返成 text 型（typeof=text 共
  28 行）、显式 rowid 重编号 1..60（值保持）
  ——均为已知形差，不声称 schema/rowid
  逐字等。本机 sqlite3（3.45.1 alt1）拒绝
  UNIQUE NULLS NOT DISTINCT 与索引 INCLUDE
  语法，已钉死（非 duck 侧结论）。
- 差分再扩（生成库扩规模）：store API 生成
  160 会话×12 轮（phase235 为 140×12），含
  一条 30 万字长消息，session_message
  1920 行、33 表逐格等共 28174 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 separators '-' 340
  文档 5 查询 510 hits、porter unicode61
  remove_diacritics 2 以非默认 bm25 权重
  3.0/0.5 计 300 文档 375 hits、unicode61
  remove_diacritics 2 tokenchars '_' 以权重
  0.5/3.0 计 360 文档 450 hits，三组均与
  sqlite FTS5 同序同分；porter ascii 分词器
  duck 侧拒绝已钉死。CJK 超集偏离沿
  phase231 明记；FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第四轮）：duck 二进制对合成
  文件逐项实跑 help 列 analyze/reindex、
  integrity-check（裸+dot）、analyze（全库+
  单表）、reindex、checkpoint passive/full/
  truncate、checkpoint bogus 模式 rc=1 拒绝
  （精确钉死）、pragma foreign_keys/
  user_version 读、pragma encoding 无映射
  rc=1 拒绝（精确钉死）、裸 backup 行保持、
  dump 到 stdout、integrity-check/analyze/
  reindex/backup/seal/stop 缺文件均 rc=1
  不挂死。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4256<4864、reader open 3844<4608、
  reader point 3932<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不声称
  daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11162647B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest
  1694600），四者 GLIBC 最高 2.29 低于
  2.31 地板，隔离 HOME --version
  （opencode v2.5.1）、session list 与
  duck help 均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 160 会话/33 表/28174 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  separators/porter rd2/rd2 tokenchars
  同序同分，CJK 为已知超集偏离；卡在无真实
  会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase236 155/155 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS separators 340 文档 510 hits + porter
  rd2 权重 3.0/0.5 300 文档 375 hits + rd2
  tokenchars 权重 0.5/3.0 360 文档 450 hits、
  生成库差分 33 表 28174 格、CLI 矩阵第四轮、
  预算门三项）。lib+bin 构建 rc=0（4.14.1
  -j2，四二进制 pie）。全量 test_duck_*
  219 个可执行文件 8558 ok/0 fail（基线
  8403 + 本阶段 155，逐个亲跑，口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp236 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；NUL/空 blob 与 Inf 往返成
  text 型、显式 rowid 重编号、列级 UNIQUE
  导出为命名唯一索引（已钉死）；复合 UNIQUE
  命名索引、表达式默认值与列级 COLLATE
  导出丢失、BLOB/无亲和列 REAL 往返成
  text 型（phase235）；VIRTUAL 生成列值
  导出变 NULL、view/trigger 导出丢失
  （phase234）；不声称 lion 合并门槛满足。

## 第二百三十七阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase237，177 项。

- 差分再扩（新形）：自引用 FK 树级联删子树
  （100 节点删后 60 行）+ 复合 FK（父 30、
  子 90，ON UPDATE/DELETE CASCADE 实触发后
  子 87 行）+ CHECK 约束（列级/表级/IN/
  BETWEEN）与字面/表达式默认值表 70 行 +
  DESC/部分唯一/NOCASE 索引表 100 行 +
  亲和类型名表 60 行（NUMERIC/DECIMAL(10,2)/
  VARCHAR(20)/DATE/DATETIME/BOOLEAN/DOUBLE
  PRECISION/CHAR(5)，typeof 逐格等）+ 40 列
  宽表 50 行 + 大值表 12 行（big_text 至
  170000 字、big_blob 至 64000B、zeroblob 至
  73000B）+ 空表/全 NULL 30 行/单行表 +
  INTEGER PRIMARY KEY DESC 表 40 行（非 rowid
  别名，10 行显式 id）+ ON CONFLICT REPLACE/
  IGNORE 终局表 50 行 + 递归 CTE（15! =
  1307674368000）/窗口函数物化表 100 行 +
  JSON 提取物化表 60 行 + WITHOUT ROWID BLOB
  主键表 60 行；两轮 import→export→回导入→
  再导出 17 表逐表 quote dump 逐格等（big_t
  比稳定列）、integrity ok、foreign_key_check
  空。形差精确钉死（本轮实测）：自引用/复合
  FK 动作、CHECK、字面默认值（TRUE/FALSE/
  X'deadbeef'）、DESC/部分唯一/NOCASE 索引、
  亲和类型名、IPK DESC、WITHOUT ROWID 保留；
  表达式默认值（(40+2)、('pre'||'fix')）与
  ON CONFLICT 子句导出丢失；列级 UNIQUE
  导出为命名唯一索引 conflict_t_v_unique_idx；
  zeroblob 往返成 length=0 text 型（12 行）；
  文件头 pragma 不保留（user_version 237→0、
  application_id 4242→0、page_size 8192→4096）
  ——均为已知形差，不声称 schema/文件头逐字
  等。本机 sqlite3（3.45.1 alt1）拒绝 trigram
  remove_diacritics 参数，已钉死（非 duck 侧
  结论）；CHECK/部分唯一/复合 FK/WR BLOB PK
  违规插入均被 sqlite 拒绝已钉死。
- 差分再扩（生成库扩规模）：store API 生成
  180 会话×12 轮（phase236 为 160×12），含
  一条 32 万字长消息，session_message
  2160 行、33 表逐格等共 31694 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 categories 'Lu Ll Nd'
  380 文档 5 查询 570 hits（权重 2.5/1.0）、
  porter unicode61 remove_diacritics 0
  tokenchars '_' 320 文档 400 hits（权重
  1.0/2.0）、unicode61 remove_diacritics 1
  tokenchars '_' separators '-' 400 文档
  500 hits（权重 0.25/4.0），三组均与 sqlite
  FTS5 同序同分。CJK 超集偏离沿 phase231
  明记；FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第五轮）：duck 二进制对合成
  文件逐项实跑 help 列 recover/import/vacuum/
  sealed-info、vacuum 与 dot vacuum、checkpoint
  restart、pragma user_version=7 写后读回 7、
  pragma application_id 无映射 rc=1 拒绝（精确
  钉死）、dump 到文件→import 回读行保持+
  integrity ok、recover 行保持、dot dump、
  sealed-info 明文 rc=0、unseal 明文 rc=0、
  reindex 不存在名 rc=1、analyze 不存在表
  rc=1、pragma 不知名 rc=0 空输出（精确钉死）、
  不知名命令 rc=1、recover/import/vacuum/
  unseal/sealed-info/checkpoint/dump 缺文件均
  rc=1 不挂死。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4496<4864、reader open 3836<4608、
  reader point 3924<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不声称
  daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161727B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable（opencode
  28503368、duck 3089256、duck-reader
  2227848、sqrequest 1694600），四者 GLIBC
  最高 2.29 低于 2.31 地板，隔离 HOME
  --version（opencode v2.5.1）、session list
  与 duck help 均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 180 会话/33 表/31694 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  categories/porter rd0 tokenchars/rd1
  tokenchars+separators 同序同分，CJK 为已知
  超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase237 177/177 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS categories 380 文档 570 hits + porter
  rd0 tokenchars 320 文档 400 hits + rd1
  tokenchars/separators 400 文档 500 hits、
  生成库差分 33 表 31694 格、CLI 矩阵第五轮、
  预算门三项）。lib+bin 构建 rc=0（4.14.1
  -j2，四二进制 pie）。全量 test_duck_*
  220 个可执行文件 8735 ok/0 fail（基线
  8558 + 本阶段 177，逐个亲跑，口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp237 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；表达式默认值与 ON CONFLICT
  导出丢失、文件头 pragma（user_version/
  application_id/page_size）不保留、zeroblob
  往返成空 text 型、列级 UNIQUE 导出为命名
  唯一索引（已钉死）；NUL/空 blob 与 Inf
  往返成 text 型、显式 rowid 重编号
  （phase236）；VIRTUAL 生成列值导出变
  NULL、view/trigger 导出丢失（phase234）；
  不声称 lion 合并门槛满足。

## 第二百三十八阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase238，195 项。

- 差分再扩（新形第 9 轮）：STRICT 表 60 行
  （INT/TEXT/REAL/BLOB/ANY）+ 生成列 STORED
  表 60 行（total/label）+ DEFERRABLE
  INITIALLY DEFERRED FK（子 40 行先于父 40
  行插入）+ COLLATE RTRIM 唯一索引表 50 行
  （尾随空格）+ 引用关键字标识符表
  "order details" 50 行（"select"/"from"/
  "where clause"/"group" 列、"index name"
  索引）+ AUTOINCREMENT 表 50 行（删 max 后
  新 id=51）+ 极值表 48 行（int64 上下界、
  ±1.7976931348623157e308、-0.0、次正规数、
  组合字符/emoji、内嵌 NUL 文本 hex 610062、
  控制字符）+ 表达式索引表 70 行
  （abs(a)、lower(name) 部分唯一）+ FK
  ON DELETE SET DEFAULT（父 21、子 60，删
  id=5 后子 pid=5 为 0 行）+ 12 索引表 80
  行 + WITHOUT ROWID 复合主键 DESC 表 60 行
  + rowid 表 TEXT PRIMARY KEY 50 行（显式
  负 rowid -25..24）+ CHECK GLOB 表 50 行
  + UPSERT DO UPDATE 终局表 15 行（sum(n)=
  40）；两轮 import→export→回导入→再导出
  16 表逐表 quote dump 逐格等、16 索引名集
  等、integrity ok、foreign_key_check 空，
  import 仅跳过 sqlite_sequence 内部表
  （精确钉死）。形差精确钉死（本轮实测）：
  引用标识符、DEFERRABLE INITIALLY DEFERRED、
  ON DELETE SET DEFAULT、AUTOINCREMENT 与
  sqlite_sequence seq=51、表达式索引
  （abs/lower 部分唯一）、WR DESC 主键保留；
  STRICT 子句、生成列 STORED 定义、列级
  COLLATE RTRIM、CHECK GLOB 导出丢失（值
  逐格等，不声称 schema 逐字等）；文件头
  pragma 不保留（user_version 238→0、
  application_id 777→0、page_size
  16384→4096）；TEXT 主键表显式 rowid
  重编号 -25..24→1..50。本机 sqlite3
  （3.45.1 alt1）拒绝 STRICT 类型违规、
  RTRIM 尾随空格重复、lower 唯一重复、
  GLOB CHECK 违规、生成列直插，均已钉死
  （非 duck 侧结论）。
- 差分再扩（生成库扩规模）：store API 生成
  200 会话×12 轮（phase237 为 180×12），含
  一条 36 万字长消息，session_message
  2400 行、33 表逐格等共 35214 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 categories
  'Lu Ll Nd Pc' 360 文档 5 查询 540 hits
  （权重 3.0/0.5）、porter unicode61
  remove_diacritics 2 tokenchars '-' 340
  文档 425 hits（权重 1.5/1.5）、unicode61
  remove_diacritics 0 separators '_' 420
  文档 525 hits（权重 0.5/3.0），三组均与
  sqlite FTS5 同序同分。CJK 超集偏离沿
  phase231 明记；FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第六轮）：duck 二进制对合成
  文件逐项实跑 phase237 全项加 backup 与
  dot backup 行保持、checkpoint
  truncate/full/passive rc=0、checkpoint
  不知名 mode rc=1（精确钉死）、dot
  integrity-check ok、reindex/analyze 全量
  rc=0、pragma synchronous=2、pragma
  journal_mode=append、pragma
  integrity_check=ok、无参数 rc=1、backup/
  seal 缺文件 rc=1 不挂死。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4536<4864、reader open 3832<4608、
  reader point 3920<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不声称
  daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161662B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板，
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 200 会话/33 表/35214 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  categories Pc/porter rd2 tokenchars '-'/
  rd0 separators '_' 同序同分，CJK 为已知
  超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase238 195/195 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS categories-Pc 360 文档 540 hits +
  porter rd2 tokenchars '-' 340 文档 425
  hits + rd0 separators '_' 420 文档 525
  hits、生成库差分 33 表 35214 格、CLI
  矩阵第六轮、预算门三项）。lib+bin 构建
  rc=0（4.14.1 -j2，四二进制 pie）。全量
  test_duck_* 221 个可执行文件逐个亲跑
  8929 ok/1 fail（基线 8735 + 本阶段 195
  = 8930；唯一 fail 为 test_duck_phase77
  计时断言 worst bulk save，单独重跑 3 次
  均 18/18 ok，属计时抖动，不冒充全量
  0 fail；口径 OPENCODE_DUCK_DAEMON=off、
  隔离 HOME）。TMPDIR 钉 .tmp238 并清理，
  _build-sq 未提交。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；STRICT/生成列 STORED 定义/
  列级 COLLATE RTRIM/CHECK GLOB 导出丢失、
  文件头 pragma（user_version/
  application_id/page_size）不保留、TEXT
  主键表显式 rowid 重编号（已钉死）；
  表达式默认值与 ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型、列级 UNIQUE
  导出为命名唯一索引（phase237）；NUL/空
  blob 与 Inf 往返成 text 型（phase236）；
  VIRTUAL 生成列值导出变 NULL、view/
  trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百三十九阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase239，251 项。

- 差分再扩（新形第 10 轮）：菱形 FK 链
  （dia_a 30、dia_b/dia_c 各 60、dia_d 90）+
  复合 PK 父表 40 + 复合 FK 子表 80（子表
  自身复合 PK）+ 部分唯一索引多条件表 70 行
  （a>0 AND b IS NOT NULL AND tag<>'skip'）
  + 表达式索引函数组合表 70 行
  （abs(a)+length(name)、coalesce(tag,'none')
  ||':'||lower(name) 部分唯一）+ 生成列
  VIRTUAL+STORED 同表 60 行 + 多命名 CHECK
  表 60 行（ck_pos/ck_range/ck_sum+列级
  length）+ DEFAULT 表达式与字面混合表 50 行
  （(1+2)/'lit'/-1.5/X'DEAD'/strftime 表达式/
  true/CURRENT_TIMESTAMP）+ COLLATE 组合
  索引表 60 行（NOCASE、RTRIM DESC）+
  WITHOUT ROWID 三列 PK 双 DESC 表 72 行 +
  宽表 30 列 24 行（含 20 万字大文本、
  20000 字节大 blob）+ 空表/单行/全 NULL
  30 行边界 + UPSERT DO NOTHING 与
  DO UPDATE WHERE 终局表 20 行
  （sum(n)=1980）；两轮 import→export→
  回导入→再导出 18 表逐表 quote dump 逐格
  等（genmix 排除 VIRTUAL 列、defaultmix
  以 hex(d) 比，形差另钉）、索引名集按钉死
  形差等（见下）、integrity ok、
  foreign_key_check 空，import 无跳过
  （精确钉死）。形差精确钉死（本轮实测）：
  菱形/复合 FK（含 ON DELETE/UPDATE
  CASCADE）、部分多条件唯一索引、命名多
  CHECK、COLLATE 组合索引、WR 三列 DESC
  主键、空表索引保留；表达式索引
  abs+length 保留，但 coalesce||lower 部分
  唯一索引（exprcombo_idx2）导出丢失；
  生成列 VIRTUAL+STORED 定义均丢失、
  VIRTUAL 值导出变 NULL（60/60，STORED 值
  逐格等）；DEFAULT 表达式（1+2、strftime）
  丢失、字面默认值保留；默认物化 blob
  X'DEAD'（合法 UTF-8 无 NUL）导出变 text
  型（34 行，hex 字节不变），显式 X'00FF'
  16 行仍 blob。本机 sqlite3（3.45.1 alt1）
  拒绝菱形/复合 FK 违规、部分唯一重复、
  表达式唯一重复、生成列直插、多 CHECK
  违规、WR 主键重复，均已钉死（非 duck 侧
  结论）。
- 差分再扩（生成库扩规模）：store API 生成
  220 会话×12 轮（phase238 为 200×12），含
  一条 40 万字长消息，session_message
  2640 行、33 表逐格等共 38734 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 1
  tokenchars '-' 380 文档 5 查询 570 hits
  （权重 2.5/1.0）、porter unicode61
  categories 'Lu Ll Nd Pc' 360 文档 540
  hits（权重 0.75/2.25）、unicode61
  remove_diacritics 2 separators '-'
  tokenchars '_' 400 文档 600 hits（权重
  4.0/0.25），三组均与 sqlite FTS5 同序
  同分。CJK 超集偏离沿 phase231 明记；
  FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第七轮）：duck 二进制对合成
  文件逐项实跑 phase238 全项加 pragma
  foreign_keys=1、page_size=256、
  quick_check ok、foreign_key_check 空、
  wal_checkpoint rc=0、encoding/cache_size/
  optimize rc=1 unsupported、user_version(9)
  括号形往返、synchronous=FULL 读回 2、
  journal_mode=WAL rc=1 且仍 append、
  dot checkpoint/analyze/reindex/
  sealed-info/pragma、checkpoint 无 mode
  0|0|0、analyze/reindex 指定表 t rc=0、
  integrity-check/stop 缺文件 rc=1、import
  垃圾文件 rc=1、dump 到坏目录 rc=1、
  backup 覆盖已有 rc=0、recover 覆盖已有
  rc=1、help/vacuum 多余参数 rc=1、pragma
  缺名 rc=1、seal 默认 mode=machine、
  sealed-info sealed、sealed 文件
  integrity-check rc=1（精确钉死）、unseal
  后行保留。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4412<4864、reader open 3896<4608、
  reader point 4048<4608（KiB）。五项路由
  打平口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不声称
  daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161653B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板，
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 220 会话/33 表/38734 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd1 tokenchars '-' / porter categories
  Pc / rd2 separators '-' tokenchars '_'
  同序同分，CJK 为已知超集偏离；卡在无真实
  会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase239 251/251 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd1-tokenchars-dash 380 文档 570 hits
  + porter categories-Pc 360 文档 540 hits
  + rd2 separators-dash tokenchars-underscore
  400 文档 600 hits、生成库差分 33 表
  38734 格、CLI 矩阵第七轮、预算门三项）。
  lib+bin 构建 rc=0（4.14.1 -j2，四二进制
  pie）。全量 test_duck_* 222 个可执行
  文件逐个亲跑 9181 ok/0 fail（名义基线
  8930 + 本阶段 251 = 9181，phase77 本轮
  亦绿；口径 OPENCODE_DUCK_DAEMON=off、
  隔离 HOME）。TMPDIR 钉 .tmp239 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；coalesce||lower 部分唯一
  表达式索引导出丢失、生成列定义丢失且
  VIRTUAL 值变 NULL、DEFAULT 表达式丢失、
  合法 UTF-8 blob 导出变 text 型（已钉死）；
  STRICT/列级 COLLATE RTRIM/CHECK GLOB
  导出丢失、文件头 pragma 不保留、TEXT
  主键表显式 rowid 重编号（phase238）；
  ON CONFLICT 导出丢失、zeroblob 往返成
  空 text 型、列级 UNIQUE 导出为命名唯一
  索引（phase237）；view/trigger 导出丢失
  （phase234）；不声称 lion 合并门槛满足。

## 第二百四十阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase240，348 项。

- 差分再扩（新形第 11 轮）：多级 FK 链
  （chain_a 20、chain_b 40、chain_c 80、
  chain_d 120 含 12 行 NULL 外键）+ 自引用
  树 tree_t 63 行（单根）+ 复合 PK 自引用
  node2_t 80 行（40 根 + 40 子）+ 部分唯一
  索引多条件表 80 行（status='active' AND
  n>=10 AND code IS NOT NULL）+ 表达式索引
  新组合表 70 行（substr(name,1,3)、a%7、
  CASE WHEN、upper(tag) 部分唯一）+ 生成列
  VIRTUAL 文本拼接 + STORED 实数同表 60 行
  + CHECK/DEFAULT/COLLATE 组合表 60 行
  （列级 COLLATE NOCASE UNIQUE、DEFAULT
  'anon'/'x  '、DEFAULT (abs(-5))、命名
  ck_combo 与列级 CHECK）+ WITHOUT ROWID
  四列 PK 交替 DESC 表 96 行 + WITHOUT
  ROWID 单列 TEXT DESC PK 表 50 行 + 宽表
  40 列 20 行（含 30 万字大文本、30000
  字节大 blob）+ 空 WR 表/单行 WR 表/
  全 NULL 唯一索引 30 行边界 + UPSERT 累加
  终局表 30 行（sum(n)=267）与部分索引
  目标 UPSERT 表 30 行（active sum=780、
  inactive 20 行）；两轮
  import→export→回导入→再导出 18 表逐表
  quote dump 逐格等（gen2 排除 VIRTUAL
  列，形差另钉）、索引名集按钉死形差等
  （见下）、integrity ok、
  foreign_key_check 空，import 无跳过
  （精确钉死）。形差精确钉死（本轮实测）：
  多级 FK 链（含 ON DELETE CASCADE /
  ON UPDATE CASCADE / ON DELETE SET NULL）、
  自引用树 FK、复合自引用 FK、部分多条件
  唯一索引、表达式索引 a%7 与 upper(tag)
  部分唯一、命名 CHECK 与列级 CHECK、字面
  DEFAULT、WR 四列交替 DESC 主键、WR
  TEXT DESC 主键、全 NULL 唯一索引、部分
  索引目标 UPSERT 的部分唯一索引保留；
  表达式索引 substr(name,1,3) 与 CASE WHEN
  导出丢失；生成列 VIRTUAL+STORED 定义均
  丢失、VIRTUAL 文本值导出变 NULL
  （60/60，STORED 实数值逐格等）；DEFAULT
  表达式 (abs(-5)) 丢失（物化值 5 逐格
  等）；列级 COLLATE NOCASE/RTRIM 导出
  丢失，列级 UNIQUE 导出为命名唯一索引
  combo_t_code_unique_idx。本机 sqlite3
  （3.45.1 alt1）拒绝链/树/复合自引用 FK
  违规、部分唯一重复、upper 唯一重复、
  生成列直插、NOCASE 唯一重复、CHECK
  n=13、WR 主键重复、部分唯一重复，均已
  钉死（非 duck 侧结论）。
- 差分再扩（生成库扩规模）：store API 生成
  240 会话×12 轮（phase239 为 220×12），含
  一条 50 万字长消息，session_message
  2880 行、33 表逐格等共 42254 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 0
  tokenchars '_' 380 文档 5 查询 570 hits
  （权重 1.5/3.0）、porter unicode61
  remove_diacritics 1 tokenchars '-' 360
  文档 540 hits（权重 3.5/0.5）、unicode61
  remove_diacritics 2 categories
  'Lu Ll Nd' separators '_' 400 文档 600
  hits（权重 0.5/2.0），三组均与 sqlite
  FTS5 同序同分。CJK 超集偏离沿 phase231
  明记；FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第八轮）：duck 二进制对合成
  文件逐项实跑 phase239 全项加 pragma
  schema_version 数值、data_version 空、
  busy_timeout=-1（设值 rc=1）、
  wal_autocheckpoint=1024（设值 rc=1）、
  temp_store/locking_mode/query_only/
  auto_vacuum/secure_delete/max_page_count/
  mmap_size/shrink_memory/
  incremental_vacuum/database_list/
  compile_options/function_list/module_list/
  pragma_list/recursive_triggers/
  defer_foreign_keys/ignore_check_constraints/
  trusted_schema/read_uncommitted/
  cell_size_check/count_changes/
  reverse_unordered_selects/automatic_index/
  checkpoint_fullfsync/fullfsync 共 25 项
  rc=1 unsupported、table_info(t)/
  index_list(t)/foreign_key_list(t)/
  synchronous=NORMAL/OFF/
  journal_mode=DELETE/MEMORY/
  foreign_keys=OFF/ON/encoding=UTF-16
  rc=1、user_version 上限 2147483647 往返、
  2147483648 与 -1 rc=1、backup/recover
  到坏目录 rc=1、analyze/reindex/
  checkpoint/integrity-check/sealed-info
  多余参数 rc=1、stop 无 daemon rc=1、
  serve 缺 socket rc=1、version/.help/
  --version rc=1、--help/-h rc=0。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4384<4864、reader open
  3716<4608、reader point 3804<4608
  （KiB）。五项路由打平口径仍以
  phase228/229 定版 harness 为准；daemon
  单独仍高于 sqlite，不声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11162710B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板，
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 240 会话/33 表/42254 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd0 tokenchars '_' / porter rd1
  tokenchars '-' / rd2 categories
  separators '_' 同序同分，CJK 为已知超集
  偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase240 348/348 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd0-tokenchars-underscore 380 文档
  570 hits + porter-rd1-tokenchars-dash 360
  文档 540 hits + rd2-categories-
  separators-underscore 400 文档 600 hits、
  生成库差分 33 表 42254 格、CLI 矩阵第八
  轮、预算门三项）。lib+bin 构建 rc=0
  （4.14.1 -j2，四二进制 pie）。
  全量 test_duck_* 223 个可执行文件逐个亲跑
  9529 ok/0 fail（名义基线 9181 + 本阶段
  348 = 9529，phase77 本轮亦绿；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp240 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；substr/CASE 表达式索引导出
  丢失、生成列定义丢失且 VIRTUAL 值变
  NULL、DEFAULT 表达式丢失、列级 COLLATE
  丢失且列级 UNIQUE 变命名索引（已钉死）；
  coalesce||lower 部分唯一表达式索引导出
  丢失、合法 UTF-8 blob 导出变 text 型
  （phase239）；STRICT/CHECK GLOB 导出
  丢失、文件头 pragma 不保留、TEXT 主键表
  显式 rowid 重编号（phase238）；ON
  CONFLICT 导出丢失、zeroblob 往返成空
  text 型（phase237）；view/trigger 导出
  丢失（phase234）；不声称 lion 合并门槛
  满足。

## 第二百四十一阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase241，386 项。

- 差分再扩（新形第 12 轮）：FK 指向复合
  UNIQUE（非 PK）父表 uniqp_t 30 行 +
  uniqc_t 60 行（含 5 行 NULL 外键、
  ON UPDATE CASCADE / ON DELETE RESTRICT）
  + FK 指向 WITHOUT ROWID 复合父表
  wrp_t 25 / wrc_t 50 + 自引用
  ON DELETE SET DEFAULT selfd_t 41 行 +
  部分唯一 OR 条件索引 orp_t 70 行
  （flag=1 OR n>100）+ 表达式/排序规则
  索引 expr3_t 65 行（lower/length/
  coalesce/abs/(a+b)/COLLATE NOCASE/
  COLLATE RTRIM DESC 共 7 索引）+ 链式
  生成列 gen3_t 55 行（VIRTUAL int 喂
  STORED int、VIRTUAL text）+ CHECK
  IN/BETWEEN/LIKE 与 blob/TRUE/-1.5/
  引号字面 DEFAULT combo3_t 55 行 +
  WITHOUT ROWID 五列 PK 含 REAL wr5_t
  90 行 + 实数极值 reals_t 10 行
  （Inf/-Inf/5e-324 denormal/±1e308/
  0.1/-0.0/高精度/NULL）+ 宽表 40 列
  类型序轮换 wide3_t 18 行（含 40 万字
  大文本、40000 字节大 blob）+ 空/单行
  普通表 + 复合唯一含 NULL nullcomp_t
  40 行 + UPSERT 条件 WHERE 复合目标
  upsert4_t 45 行（sum(n)=4842）与
  DO NOTHING up4n_t 20 行（sum=190）；
  两轮 import→export→回导入→再导出
  17 表逐表 quote dump 逐格等（gen3
  排除 VIRTUAL 列、reals 的 Inf 两行
  按形差钉死另核）、索引名集按钉死形差
  等（见下）、integrity ok、
  foreign_key_check 空，import 无跳过
  （精确钉死）。形差精确钉死（本轮实测）：
  复合 UNIQUE 父 FK 动作、WR 父 FK、
  自引用 SET DEFAULT、部分 OR 唯一
  索引、7 个表达式/COLLATE 索引全部
  保留、CHECK IN/BETWEEN/LIKE、字面
  DEFAULT（blob X'00ff'/TRUE/-1.5/
  'it''s'）、WR 五列 REAL 主键、复合
  唯一索引、denormal 与 ±1e308 等实数
  逐格等；复合 UNIQUE 约束导出为命名
  唯一索引 uniqp_t_a_b_unique_idx；
  生成列定义丢失、VIRTUAL 两列值导出
  变 NULL（55/55，STORED 链式值逐格
  等）；DEFAULT 表达式 (2+3) 丢失
  （物化值 5 逐格等）；Inf/-Inf 导出
  变 text 型 'inf'/'-inf'（已钉死）；
  48 列宽表 import 以 over 40 columns
  拒绝（40 列上限界，已钉死）。本机
  sqlite3（3.45.1 alt1）拒绝复合 UNIQUE
  FK/WR 父 FK/自引用 FK 违规、部分 OR
  唯一两路重复、生成列直插、CHECK
  IN/BETWEEN/LIKE、WR 主键重复、复合
  UNIQUE 重复，均已钉死（非 duck 侧
  结论）；该 sqlite 构建亦无
  NULLS NOT DISTINCT / INCLUDE 索引
  语法，本轮未用该两形。
- 差分再扩（生成库扩规模）：store API 生成
  260 会话×12 轮（phase240 为 240×12），
  含一条 60 万字长消息，session_message
  3120 行、33 表逐格等共 45774 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 1
  tokenchars '.' separators '-' 390 文档
  5 查询 586 hits（权重 2.5/1.0）、porter
  unicode61 remove_diacritics 2 categories
  'Lu Ll Nd Pc' 370 文档 556 hits（权重
  0.75/2.25）、unicode61 remove_diacritics 0
  categories 'L* N*' tokenchars '_' 410
  文档 616 hits（权重 1.25/2.75），三组均
  与 sqlite FTS5 同序同分。CJK 超集偏离
  沿 phase231 明记；FTS 真实语料同序仍
  未验。
- 矩阵再扩（CLI 第九轮）：duck 二进制对合成
  文件逐项实跑 phase240 全项加 pragma
  foreign_key_list/index_info(t)/
  table_xinfo(t)/encoding=UTF-8/
  synchronous=EXTRA/journal_mode=OFF/
  TRUNCATE/PERSIST/foreign_keys=1/0/
  cache_size=-2000/page_size=4096/
  user_version=abc/user_version=（空）/
  max_page_count=100/mmap_size=0/
  temp_store=MEMORY/locking_mode=EXCLUSIVE/
  query_only=ON/auto_vacuum=FULL 共 20 项
  rc=1、.tables/.schema/.mode 与 dump/
  seal/serve/stop/help -h/.vacuum/import/
  backup/recover 多余参数 rc=1、
  checkpoint PASSIVE 大写 rc=0 输出
  0|0|0（大小写不敏感）、pragma
  integrity_check(10) rc=0、
  user_version=+5 rc=0 设值 5。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4476<4864、reader open
  3836<4608、reader point 3924<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11162641B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板，
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 260 会话/33 表/45774 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd1 tokenchars '.' separators '-' /
  porter rd2 categories / rd0 categories
  'L* N*' tokenchars '_' 同序同分，CJK 为
  已知超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase241 386/386 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd1-tokenchars-dot-separators-dash
  390 文档 586 hits + porter-rd2-categories
  370 文档 556 hits +
  rd0-categories-wildcard-tokenchars-underscore
  410 文档 616 hits、生成库差分 33 表
  45774 格、CLI 矩阵第九轮、预算门三项）。
  lib+bin 构建 rc=0（4.14.1 -j2，四二进制
  pie）。全量 test_duck_* 224 个可执行文件逐个亲跑
  9915 ok/0 fail（名义基线 9529 + 本阶段
  386 = 9915，phase77 本轮亦绿；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME；
  中途 runtime 重启后按已完成日志续跑
  剩余 54 个，未重复已完成项）。
  TMPDIR 钉 .tmp241 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；Inf/-Inf 导出变 text 型、
  48 列 import 超 40 列界拒绝、复合 UNIQUE
  变命名唯一索引、生成列定义丢失且 VIRTUAL
  值变 NULL、DEFAULT 表达式丢失（已钉死）；
  substr/CASE 表达式索引导出丢失、列级
  COLLATE 丢失（phase240）；coalesce||lower
  部分唯一表达式索引导出丢失、合法 UTF-8
  blob 导出变 text 型（phase239）；STRICT/
  CHECK GLOB 导出丢失、文件头 pragma 不
  保留、TEXT 主键表显式 rowid 重编号
  （phase238）；ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型（phase237）；
  view/trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百四十二阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase242，428 项。

- 差分再扩（新形第 13 轮）：FK 指向复合
  UNIQUE 父表 up2_t 30 行 + uc2_t 60 行
  （含 5 行 NULL 外键、ON UPDATE CASCADE /
  ON DELETE SET NULL）+ FK 指向 WITHOUT
  ROWID DESC 主键父表 wrp2_t 25 / wrc2_t
  50 + 自引用 CASCADE 树 tree2_t 41 行 +
  部分唯一 AND/IS NOT NULL 索引 part2_t
  70 行 + 表达式索引 expr4_t 65 行
  （upper/trim/round/instr/replace/(a*2+1)/
  COLLATE BINARY DESC/a DESC+name/部分唯一
  DESC 共 9 索引）+ 生成列 gen4_t 55 行
  （STORED text、VIRTUAL real）+ 列 CHECK
  length/GLOB 与表 CHECK 取模/OR、实数下界
  combo4_t 55 行（默认 'zz'/7/0.25/
  X'00FF'）+ WITHOUT ROWID 四列 DESC/ASC
  主键含 REAL wr4_t 90 行 + int64 极值/
  unicode/空串/NULL/非法 UTF-8 blob
  ext2_t 36 行 + 关键字列名 kw2_t 30 行 +
  DEFERRABLE INITIALLY DEFERRED 外键
  def2_t 30 行 + 宽表 40 列类型序再轮换
  wide4_t 18 行（含 40 万字大文本、40000
  字节大 blob）+ 空/单行 WITHOUT ROWID 表
  + 复合唯一含 NULL nullcomp2_t 40 行 +
  UPSERT 多列 SET 条件 WHERE up5_t 15 行
  （sum(n)=4780、sum(m)=1095）与复合目标
  DO NOTHING up5n_t 60 行（sum=1770）；
  两轮 import→export→回导入→再导出 19 表
  逐表 quote dump 逐格等（gen4 排除
  VIRTUAL 列）、索引名集按钉死形差等（见
  下）、integrity ok、foreign_key_check
  空，import 无跳过（精确钉死）。形差精确
  钉死（本轮实测）：复合 UNIQUE 父 FK
  SET NULL 动作、WR DESC 父 FK、自引用
  CASCADE 双动作、部分 AND 唯一索引、
  upper/(a*2+1)/DESC/部分唯一 DESC 索引、
  表 CHECK 取模/OR 与实数下界、字面
  DEFAULT、WR 四列 DESC 主键、复合唯一
  索引、DEFERRABLE、关键字列名、int64
  ±极值与 unicode 逐格等；trim/round/
  instr/replace 表达式索引导出丢失（4 个，
  已钉死）；COLLATE BINARY 丢失、DESC
  保留；列 CHECK length/GLOB 丢失（已
  钉死）；复合 UNIQUE 约束导出为命名唯一
  索引 up2_t_a_b_unique_idx；生成列定义
  丢失、VIRTUAL 值导出变 NULL（55/55，
  STORED 文本值逐格等）；41 列宽表 import
  以 over 40 columns 拒绝（40 列上限界，
  已钉死）。本机 sqlite3（3.45.1 alt1）
  拒绝复合 UNIQUE FK/WR 父 FK/自引用 FK
  违规、部分 AND 唯一重复、部分唯一 DESC
  重复、生成列直插、CHECK GLOB/取模/实数
  下界、WR 主键重复、复合 UNIQUE 重复，
  均已钉死（非 duck 侧结论）。
- 差分再扩（生成库扩规模）：store API 生成
  280 会话×12 轮（phase241 为 260×12），
  含一条 60 万字长消息，session_message
  3360 行、33 表逐格等共 49294 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 2
  tokenchars '.' separators '_' 400 文档
  5 查询 600 hits（权重 3.0/1.0）、porter
  unicode61 remove_diacritics 0 categories
  'L*' 380 文档 570 hits（权重 1.0/2.0）、
  unicode61 remove_diacritics 1 categories
  'Lu Ll Nd' separators '.' tokenchars '-'
  420 文档 630 hits（权重 2.0/1.5），三组
  均与 sqlite FTS5 同序同分。CJK 超集偏离
  沿 phase231 明记；FTS 真实语料同序仍
  未验。
- 矩阵再扩（CLI 第十轮）：duck 二进制对合成
  文件逐项实跑 phase241 全项加 pragma
  journal_size_limit/journal_size_limit=1000/
  wal_index/synchronous=3/synchronous=0/
  schema_version=5/cache_spill/
  data_store_directory/vdbe_trace/stats/
  collation_list/index_xinfo(t)/table_list
  共 13 项 rc=1、page_count 数值/
  freelist_count=0/temp_store_directory/
  database_size rc=0、user_version(0) 设值
  0、pragma 名大小写不敏感（USER_VERSION/
  User_Version）、checkpoint Restart/FULL
  大小写不敏感 rc=0 输出 0|0|0、.tables/
  pragma/unseal/.dump/.backup 多余参数
  rc=1。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4384<4864、reader open
  3892<4608、reader point 3980<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161726B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板；
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 280 会话/33 表/49294 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd2 tokenchars '.' separators '_' /
  porter rd0 categories 'L*' / rd1
  categories separators '.' tokenchars '-'
  同序同分，CJK 为已知超集偏离；卡在无
  真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase242 428/428 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd2-tokenchars-dot-separators-underscore
  400 文档 600 hits + porter-rd0-categories-
  wildcard 380 文档 570 hits +
  rd1-categories-separators-dot-tokenchars-dash
  420 文档 630 hits、生成库差分 33 表
  49294 格、CLI 矩阵第十轮、预算门三项）。
  lib+bin 构建 rc=0（4.14.1 -j2，四二进制
  pie）。全量 test_duck_* 225 个可执行文件
  逐个亲跑 10343 ok/0 fail（名义基线
  9915 + 本阶段 428 = 10343，phase77
  本轮亦绿；口径 OPENCODE_DUCK_DAEMON=off、
  隔离 HOME）。TMPDIR 钉 .tmp242 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；trim/round/instr/replace
  表达式索引导出丢失、COLLATE BINARY 丢失、
  列 CHECK length/GLOB 丢失、41 列 import
  超 40 列界拒绝、复合 UNIQUE 变命名唯一
  索引、生成列定义丢失且 VIRTUAL 值变
  NULL（已钉死）；Inf/-Inf 导出变 text 型、
  DEFAULT 表达式丢失（phase241）；
  substr/CASE 表达式索引导出丢失、列级
  COLLATE 丢失（phase240）；coalesce||lower
  部分唯一表达式索引导出丢失、合法 UTF-8
  blob 导出变 text 型（phase239）；STRICT/
  CHECK GLOB 导出丢失、文件头 pragma 不
  保留、TEXT 主键表显式 rowid 重编号
  （phase238）；ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型（phase237）；
  view/trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百四十三阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase243，452 项。

- 差分再扩（新形第 14 轮）：FK 指向复合
  UNIQUE 父表 up3_t 30 行 + uc3_t 60 行
  （含 5 行 NULL 外键、ON UPDATE SET NULL /
  ON DELETE CASCADE）+ FK 指向 WITHOUT
  ROWID DESC 主键父表 wrp3_t 25 / wrc3_t
  50 + 自引用 SET NULL 树 tree3_t 41 行 +
  部分唯一 AND 阈值（flag=1 AND n>=0）索引
  part3_t 70 行 + 表达式索引 expr5_t 65 行
  （lower/length/abs/coalesce/(a+1)/
  COLLATE NOCASE DESC/a ASC+name DESC/部分
  唯一 ASC 共 8 索引）+ 生成列 gen5_t
  55 行（STORED int、VIRTUAL text）+ 列
  CHECK LIKE 与表 CHECK 取模/OR、实数上界
  combo5_t 55 行（默认 'qq'/8/0.5/
  X'FF00'）+ WITHOUT ROWID 三列
  DESC/DESC/ASC 主键含 REAL wr5_t 90 行 +
  int64 极值/unicode/空串/NULL/非法 UTF-8
  blob ext3_t 36 行 + 关键字列名 kw3_t
  30 行 + DEFERRABLE INITIALLY IMMEDIATE
  外键 def3_t 30 行 + 宽表 40 列类型序再
  轮换 wide5_t 18 行（含 40 万字大文本、
  40000 字节大 blob）+ 空/单行 WITHOUT
  ROWID 表 + 复合唯一含 NULL nullcomp3_t
  40 行 + UPSERT 条件增量 up6_t 15 行
  （sum(n)=810、sum(m)=1770）与复合目标
  条件更新 up6n_t 60 行（sum=1770）；两轮
  import→export→回导入→再导出 19 表逐表
  quote dump 逐格等（gen5 排除 VIRTUAL
  列）、索引名集按钉死形差等（见下）、
  integrity ok、foreign_key_check 空，
  import 无跳过（精确钉死）。形差精确钉死
  （本轮实测）：复合 UNIQUE 父 FK
  SET NULL/CASCADE 动作、WR DESC 父 FK、
  自引用 SET NULL/CASCADE 双动作、部分
  AND 阈值唯一索引、lower/length/abs/
  coalesce/(a+1)/ASC-DESC/部分唯一 ASC
  索引全部保留（本组无表达式索引丢失）、
  COLLATE NOCASE 与 DESC 保留、列 CHECK
  LIKE 与表 CHECK 取模/OR、实数上界保留、
  字面 DEFAULT、WR 三列 DESC/DESC/ASC
  主键、复合唯一索引、DEFERRABLE
  INITIALLY IMMEDIATE、关键字列名、int64
  ±极值与 unicode 逐格等；复合 UNIQUE
  约束导出为命名唯一索引
  up3_t_a_b_unique_idx；生成列定义丢失、
  VIRTUAL 文本值导出变 NULL（55/55，
  STORED 整数值逐格等）；42 列宽表 import
  以 over 40 columns 拒绝（40 列上限界，
  已钉死）。本机 sqlite3（3.45.1 alt1）
  拒绝复合 UNIQUE FK/WR 父 FK/自引用 FK
  违规、部分阈值唯一重复、部分唯一 ASC
  重复、生成列直插、CHECK LIKE/取模/实数
  上界、WR 主键重复、复合 UNIQUE 重复，
  均已钉死（非 duck 侧结论）。
- 差分再扩（生成库扩规模）：store API 生成
  300 会话×12 轮（phase242 为 280×12），
  含一条 60 万字长消息，session_message
  3600 行、33 表逐格等共 52814 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 0
  tokenchars '-' separators '.' 400 文档
  5 查询 600 hits（权重 3.0/1.0）、porter
  unicode61 remove_diacritics 2 categories
  'L* N*' 380 文档 570 hits（权重
  1.0/2.0）、unicode61 remove_diacritics 1
  tokenchars '_' separators '-' 420 文档
  630 hits（权重 2.0/1.5），三组均与
  sqlite FTS5 同序同分。CJK 超集偏离沿
  phase231 明记；FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第十一轮）：duck 二进制对
  合成文件逐项实跑 phase242 全项加 pragma
  soft_heap_limit/threads/foreign_keys=2/
  journal_mode=wal/reverse_unordered_
  selects=ON/cache_size=2000 共 6 项
  rc=1、max_spill/hard_heap_limit/
  synchronous=full/user_version=0x10
  rc=0、integrity_check(0)/quick_check(1)
  rc=0 输出 ok、user_version=007 设值 7、
  checkpoint Truncate/TRUNCATE 大小写不
  敏感 rc=0 输出 0|0|0、.pragma/
  .checkpoint/.analyze/.reindex/
  .sealed-info 多余参数 rc=1。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4372<4864、reader open
  3904<4608、reader point 3992<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11162690B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板；
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 300 会话/33 表/52814 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd0 tokenchars '-' separators '.' /
  porter rd2 categories 'L* N*' / rd1
  tokenchars '_' separators '-' 同序同分，
  CJK 为已知超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase243 452/452 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd0-tokenchars-dash-separators-dot
  400 文档 600 hits + porter-rd2-categories-
  wildcard-num 380 文档 570 hits +
  rd1-tokenchars-underscore-separators-dash
  420 文档 630 hits、生成库差分 33 表
  52814 格、CLI 矩阵第十一轮、预算门三项）。
  lib+bin 构建 rc=0（4.14.1 -j2，四二进制
  pie）。全量 test_duck_* 226 个可执行文件
  逐个亲跑 10793 ok/2 fail（名义基线
  10343 + 本阶段 452 = 10795；2 fail 为
  phase77 计时项与 phase229 sealed reopen
  项，单跑复核均绿 18/18、68/68，属计时/
  负载抖动如实记录；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp243 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；42 列 import 超 40 列界
  拒绝、复合 UNIQUE 变命名唯一索引、生成
  列定义丢失且 VIRTUAL 值变 NULL（已
  钉死）；trim/round/instr/replace 表达式
  索引导出丢失、COLLATE BINARY 丢失、列
  CHECK length/GLOB 丢失（phase242）；
  Inf/-Inf 导出变 text 型、DEFAULT 表达式
  丢失（phase241）；substr/CASE 表达式索引
  导出丢失、列级 COLLATE 丢失（phase240）；
  coalesce||lower 部分唯一表达式索引导出
  丢失、合法 UTF-8 blob 导出变 text 型
  （phase239）；STRICT/CHECK GLOB 导出
  丢失、文件头 pragma 不保留、TEXT 主键表
  显式 rowid 重编号（phase238）；ON
  CONFLICT 导出丢失、zeroblob 往返成空
  text 型（phase237）；view/trigger 导出
  丢失（phase234）；不声称 lion 合并门槛
  满足。

## 第二百四十四阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase244，475 项。

- 差分再扩（新形第 15 轮）：FK 指向复合
  UNIQUE 父表 up4_t 36 行 + uc4_t 66 行
  （含 5 行 NULL 外键、ON UPDATE CASCADE /
  ON DELETE SET NULL）+ FK 指向 WITHOUT
  ROWID DESC 主键父表 wrp4_t 30 / wrc4_t
  60 + 自引用 CASCADE-delete 树 tree4_t
  46 行 + 部分唯一 AND 阈值（flag=1 AND
  n>=10）索引 part4_t 80 行 + 表达式索引
  expr6_t 70 行（lower/length/abs DESC、
  coalesce/(a-1)/COLLATE NOCASE ASC/
  a DESC+name ASC/部分唯一 DESC 共 8
  索引）+ 生成列 gen6_t 60 行（STORED
  text、VIRTUAL int）+ 列 CHECK LIKE 与
  表 CHECK 取模 3/OR、实数上界 combo6_t
  60 行（默认 'rr'/9/0.75/X'FF01'）+
  WITHOUT ROWID 三列 ASC/DESC/DESC 主键
  含 REAL wr6_t 96 行 + int64 极值/
  unicode/空串/NULL/非法 UTF-8 blob
  ext4_t 40 行 + 关键字列名 kw4_t 35 行
  + DEFERRABLE INITIALLY DEFERRED 外键
  def4_t 35 行 + 宽表 40 列 wide6_t 20
  行（含 42 万字大文本、42000 字节大
  blob）+ 空/单行 WITHOUT ROWID 表 +
  复合唯一含 NULL nullcomp4_t 44 行 +
  UPSERT 条件增量（n=n+2）up7_t 15 行
  （sum(n)=835、sum(m)=1225）与复合目标
  条件更新 up7n_t 30 行（sum=1035）；两轮
  import→export→回导入→再导出 19 表逐表
  quote dump 逐格等（gen6 排除 VIRTUAL
  列）、索引名集按钉死形差等（见下）、
  integrity ok、foreign_key_check 空，
  import 无跳过（精确钉死）。形差精确钉死
  （本轮实测）：复合 UNIQUE 父 FK
  CASCADE/SET NULL 动作、WR DESC 父 FK、
  自引用 SET NULL/CASCADE 双动作、部分
  AND 阈值唯一索引、lower/length/abs/
  coalesce/(a-1)/DESC-ASC/部分唯一 DESC
  索引全部保留（本组无表达式索引丢失）、
  COLLATE NOCASE 保留且 ASC 为隐式（导出
  schema 不写 ASC）、列 CHECK LIKE 与表
  CHECK 取模 3/OR、实数上界保留、字面
  DEFAULT、WR 三列 ASC/DESC/DESC 主键、
  复合唯一索引、DEFERRABLE INITIALLY
  DEFERRED、关键字列名、int64 ±极值与
  unicode 逐格等；复合 UNIQUE 约束导出为
  命名唯一索引 up4_t_a_b_unique_idx；生成
  列定义丢失、VIRTUAL 整数值导出变 NULL
  （60/60，STORED 文本值逐格等）；43 列
  宽表 import 以 over 40 columns 拒绝
  （40 列上限界，已钉死）。本机 sqlite3
  （3.45.1 alt1）拒绝复合 UNIQUE FK/WR
  父 FK/自引用 FK 违规、部分阈值唯一
  重复、部分唯一 DESC 重复、生成列直插、
  CHECK LIKE/取模/实数上界、WR 主键
  重复、复合 UNIQUE 重复，均已钉死
  （非 duck 侧结论）。
- 差分再扩（生成库扩规模）：store API 生成
  320 会话×12 轮（phase243 为 300×12），
  含一条 62 万字长消息，session_message
  3840 行、33 表逐格等共 56334 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 2
  tokenchars '_' separators '.' 410 文档
  5 查询 616 hits（权重 1.5/1.0）、porter
  unicode61 remove_diacritics 0 categories
  'L*' 390 文档 586 hits（权重 2.5/1.0）、
  unicode61 remove_diacritics 0 tokenchars
  '.' separators '-' 430 文档 646 hits
  （权重 1.0/1.5），三组均与 sqlite FTS5
  同序同分。CJK 超集偏离沿 phase231 明记；
  FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第十二轮）：duck 二进制对
  合成文件逐项实跑 phase243 全项加 pragma
  analysis_limit/foreign_keys=true/
  synchronous=extra/page_size=512/
  busy_timeout=abc/soft_heap_limit=1000/
  threads=2/cache_spill=ON 共 8 项 rc=1、
  journal_mode=append rc=0 输出 append、
  data_version=1 rc=0 输出空、
  integrity_check(100)/quick_check(0)
  rc=0、user_version=0009 设值 9、
  checkpoint ReStArT 大小写不敏感 rc=0
  输出 0|0|0、.integrity-check/help/
  --help/-h 多余参数 rc=1。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4368<4864、reader open
  3908<4608、reader point 3996<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161730B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板；
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 320 会话/33 表/56334 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd2 tokenchars '_' separators '.' /
  porter rd0 categories 'L*' / rd0
  tokenchars '.' separators '-' 同序同分，
  CJK 为已知超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase244 475/475 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd2-tokenchars-underscore-separators-dot
  410 文档 616 hits + porter-rd0-categories-L
  390 文档 586 hits +
  rd0-tokenchars-dot-separators-dash
  430 文档 646 hits、生成库差分 33 表
  56334 格、CLI 矩阵第十二轮、预算门三项）。
  lib+bin 构建 rc=0（4.14.1 -j2，四二进制
  pie）。全量 test_duck_* 227 个可执行文件
  逐个亲跑 11270 ok/0 fail（名义基线
  10795 + 本阶段 475 = 11270；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp244 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；43 列 import 超 40 列界
  拒绝、复合 UNIQUE 变命名唯一索引、生成
  列定义丢失且 VIRTUAL 值变 NULL（已
  钉死）；42 列 import 超 40 列界拒绝
  （phase243）；trim/round/instr/replace
  表达式索引导出丢失、COLLATE BINARY
  丢失、列 CHECK length/GLOB 丢失
  （phase242）；Inf/-Inf 导出变 text 型、
  DEFAULT 表达式丢失（phase241）；
  substr/CASE 表达式索引导出丢失、列级
  COLLATE 丢失（phase240）；coalesce||lower
  部分唯一表达式索引导出丢失、合法 UTF-8
  blob 导出变 text 型（phase239）；STRICT/
  CHECK GLOB 导出丢失、文件头 pragma 不
  保留、TEXT 主键表显式 rowid 重编号
  （phase238）；ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型（phase237）；
  view/trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百四十五阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase245，510 项。

- 差分再扩（新形第 16 轮）：FK 指向复合
  UNIQUE 父表 up5_t 36 行 + uc5_t 66 行
  （含 5 行 NULL 外键、ON UPDATE SET NULL /
  ON DELETE CASCADE）+ FK 指向 WITHOUT
  ROWID ASC/DESC 主键父表 wrp5_t 30 /
  wrc5_t 60（SET NULL/CASCADE）+ 自引用
  SET NULL-delete 树 tree5_t 46 行 + 部分
  唯一 AND 阈值（flag=1 AND n>=12）索引
  part5_t 80 行 + 表达式索引 expr7_t 70
  行（upper/length/abs ASC、coalesce 'z'/
  (a+2)/COLLATE NOCASE DESC/a ASC+name
  DESC/部分唯一 a<0 共 8 索引）+ 生成列
  gen7_t 60 行（STORED int a*3、VIRTUAL
  text）+ 列 CHECK LIKE 与表 CHECK 取模
  4/OR、实数上界 250 combo7_t 60 行
  （默认 'ss'/8/1.25/X'FE02'）+ WITHOUT
  ROWID 三列 DESC/ASC/ASC 主键含 REAL
  wr7_t 96 行 + int64 极值/unicode/空串/
  NULL/非法 UTF-8 blob ext5_t 40 行 +
  关键字列名（where/group/order/limit）
  kw5_t 35 行 + DEFERRABLE INITIALLY
  IMMEDIATE 外键 def5_t 35 行 + 宽表 40
  列类型轮转（BLOB/REAL/INTEGER/TEXT）
  wide7_t 20 行（含 43 万字大文本 c4、
  43000 字节大 blob c1）+ 空/单行
  WITHOUT ROWID 表 + 复合唯一含 NULL
  nullcomp5_t 44 行（a NULL 15 行）+
  UPSERT 条件增量（n=n+3、m<60）up8_t
  15 行（sum(n)=900、sum(m)=1770）与复合
  目标条件更新（n=excluded.n+1、n<60）
  up8n_t 30 行（sum=1365）；两轮
  import→export→回导入→再导出 19 表逐表
  quote dump 逐格等（gen7 排除 VIRTUAL
  列）、索引名集按钉死形差等（源 11 个、
  导出 12 个，见下）、integrity ok、
  foreign_key_check 空，import 无跳过
  （精确钉死）。形差精确钉死（本轮实测）：
  复合 UNIQUE 父 FK SET NULL/CASCADE
  动作、WR ASC/DESC 父 FK、自引用
  CASCADE-update/SET NULL-delete 双动作、
  部分 AND 阈值 12 唯一索引、upper/
  length/abs/coalesce/(a+2)/ASC-DESC/
  部分唯一 a<0 索引全部保留（本组无表达
  式索引丢失，ASC 为隐式、导出 schema
  不写 ASC）、COLLATE NOCASE DESC 保留、
  列 CHECK LIKE 与表 CHECK 取模 4/OR、
  实数上界保留、字面 DEFAULT、WR 三列
  DESC/ASC/ASC 主键、复合唯一索引、
  DEFERRABLE INITIALLY IMMEDIATE、关键
  字列名、int64 ±极值与 unicode 逐格等；
  复合 UNIQUE 约束导出为命名唯一索引
  up5_t_a_b_unique_idx；生成列定义丢失、
  VIRTUAL 文本值导出变 NULL（60/60，
  STORED 整数值逐格等）；44 列宽表
  import 以 over 40 columns 拒绝（40 列
  上限界，已钉死）。本机 sqlite3（3.45.1
  alt1）拒绝复合 UNIQUE FK/WR 父 FK/
  自引用 FK 违规、部分阈值 12 唯一重复、
  部分唯一 a<0 重复、生成列直插、CHECK
  LIKE/取模/实数上界、WR 主键重复、复合
  UNIQUE 重复，均已钉死（非 duck 侧
  结论）。
- 差分再扩（生成库扩规模）：store API 生成
  340 会话×12 轮（phase244 为 320×12），
  含一条 63 万字长消息，session_message
  4080 行、33 表逐格等共 59854 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 1
  tokenchars '-' separators '_' 420 文档
  5 查询 630 hits（权重 2.0/1.0）、porter
  unicode61 remove_diacritics 1 400 文档
  600 hits（权重 1.0/2.0）、unicode61
  remove_diacritics 1 tokenchars '.'
  separators '_' 440 文档 660 hits（权重
  1.5/1.5），三组均与 sqlite FTS5 同序
  同分。CJK 超集偏离沿 phase231 明记；
  FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第十三轮）：duck 二进制对
  合成文件逐项实跑 phase244 全项加 pragma
  analysis_limit=100/foreign_keys=false/
  synchronous=1/page_size=1024/
  busy_timeout=0/optimize=0xfffe/
  wal_autocheckpoint=100/page_count=1/
  freelist_count=1/user_version=11x/
  user_version==5 共 11 项 rc=1、
  user_version=0011 设值 11、
  integrity_check(5)/quick_check(2) rc=0、
  foreign_key_check(1) rc=0 输出空、
  data_version=0 rc=0 输出空、
  max_spill=10/hard_heap_limit=1000 rc=0、
  checkpoint PaSsIvE 大小写不敏感 rc=0
  输出 0|0|0、.dump/.backup/.vacuum/
  .checkpoint/.analyze/.reindex/
  .sealed-info/.pragma 缺文件与 pragma/
  analyze/reindex 缺文件 rc=1。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4352<4864、reader open
  4016<4608、reader point 4104<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161728B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板；
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 340 会话/33 表/59854 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd1 tokenchars '-' separators '_' /
  porter rd1 / rd1 tokenchars '.'
  separators '_' 同序同分，CJK 为已知超集
  偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase245 510/510 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd1-tokenchars-dash-separators-underscore
  420 文档 630 hits + porter-rd1 400 文档
  600 hits + rd1-tokenchars-dot-separators-
  underscore 440 文档 660 hits、生成库差分
  33 表 59854 格、CLI 矩阵第十三轮、预算门
  三项）。lib+bin 构建 rc=0（4.14.1 -j2，
  四二进制 pie）。全量 test_duck_* 228
  个可执行文件逐个亲跑 11780 ok/0
  fail（名义基线 11270 + 本阶段 510 =
  11780；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp245 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；44 列 import 超 40 列界
  拒绝、复合 UNIQUE 变命名唯一索引、生成
  列定义丢失且 VIRTUAL 值变 NULL（已
  钉死）；43 列 import 超 40 列界拒绝
  （phase244）；42 列 import 超 40 列界拒绝
  （phase243）；trim/round/instr/replace
  表达式索引导出丢失、COLLATE BINARY
  丢失、列 CHECK length/GLOB 丢失
  （phase242）；Inf/-Inf 导出变 text 型、
  DEFAULT 表达式丢失（phase241）；
  substr/CASE 表达式索引导出丢失、列级
  COLLATE 丢失（phase240）；coalesce||lower
  部分唯一表达式索引导出丢失、合法 UTF-8
  blob 导出变 text 型（phase239）；STRICT/
  CHECK GLOB 导出丢失、文件头 pragma 不
  保留、TEXT 主键表显式 rowid 重编号
  （phase238）；ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型（phase237）；
  view/trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百四十六阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase246，548 项。

- 差分再扩（新形第 17 轮）：FK 指向复合
  UNIQUE 父表 up6_t 42 行 + uc6_t 72 行
  （含 6 行 NULL 外键、ON UPDATE RESTRICT /
  ON DELETE SET DEFAULT、pa/pb DEFAULT
  NULL）+ FK 指向 WITHOUT ROWID
  DESC/ASC 主键父表 wrp6_t 36 / wrc6_t
  72（CASCADE/SET NULL）+ 自引用 SET
  NULL-update/CASCADE-delete 树 tree6_t
  61 行 + 部分唯一 AND 阈值（flag=1 AND
  n>=14）索引 part6_t 88 行 + 表达式索引
  expr8_t 76 行（lower/length/abs DESC、
  coalesce 'q'/(a-3)/COLLATE NOCASE ASC/
  a DESC+name ASC/部分唯一 a>0 共 8 索引）
  + 生成列 gen8_t 64 行（STORED text
  's'||a、VIRTUAL int a*5）+ 列 CHECK
  LIKE 't%' 与表 CHECK 取模 5/OR、实数
  上界 300 combo8_t 64 行（默认
  'tt'/10/1.5/X'FD03'，默认行 22）+
  WITHOUT ROWID 三列 ASC/ASC/DESC 主键
  含 REAL wr8_t 108 行 + int64 极值/
  unicode/空串/NULL/非法 UTF-8 blob
  ext6_t 44 行 + 关键字列名（select/from/
  table/index）kw6_t 40 行 + DEFERRABLE
  INITIALLY DEFERRED 外键 def6_t 40 行
  （5 行 NULL）+ 宽表 40 列类型轮转
  （TEXT/BLOB/REAL/INTEGER）wide8_t 22
  行（含 44 万字大文本 c1、44000 字节大
  blob c2）+ 空/单行 WITHOUT ROWID 表 +
  复合唯一含 NULL nullcomp6_t 48 行
  （a NULL 16 行）+ UPSERT 条件增量
  （n=n+4、m<70）up9_t 16 行
  （sum(n)=1016、sum(m)=2415）与复合目标
  条件更新（n=excluded.n+2、n<70）up9n_t
  32 行（sum=1776）；两轮
  import→export→回导入→再导出 19 表逐表
  quote dump 逐格等（gen8 排除 VIRTUAL
  列）、索引名集按钉死形差等（源 11 个、
  导出 12 个，见下）、integrity ok、
  foreign_key_check 空，import 无跳过
  （精确钉死）。形差精确钉死（本轮实测）：
  复合 UNIQUE 父 FK RESTRICT/SET
  DEFAULT 动作、WR DESC/ASC 父 FK、自
  引用 SET NULL-update/CASCADE-delete 双
  动作、部分 AND 阈值 14 唯一索引、
  lower/length/abs/coalesce/(a-3)/
  DESC-ASC/部分唯一 a>0 索引全部保留
  （本组无表达式索引丢失，ASC 为隐式、
  导出 schema 不写 ASC）、COLLATE
  NOCASE ASC 保留（导出无 DESC）、列
  CHECK LIKE 与表 CHECK 取模 5/OR、实数
  上界保留、字面 DEFAULT、WR 三列
  ASC/ASC/DESC 主键、复合唯一索引、
  DEFERRABLE INITIALLY DEFERRED、关键
  字列名、int64 ±极值与 unicode 逐格等；
  复合 UNIQUE 约束导出为命名唯一索引
  up6_t_a_b_unique_idx；生成列定义丢失、
  VIRTUAL 整数值导出变 NULL（64/64，
  STORED 文本值逐格等）；45 列宽表
  import 以 over 40 columns 拒绝（40 列
  上限界，已钉死）。本机 sqlite3（3.45.1
  alt1）拒绝复合 UNIQUE FK/WR 父 FK/
  自引用 FK 违规、部分阈值 14 唯一重复、
  部分唯一 a>0 重复、生成列直插、CHECK
  LIKE/取模/实数上界、WR 主键重复、复合
  UNIQUE 重复，均已钉死（非 duck 侧
  结论）。
- 差分再扩（生成库扩规模）：store API 生成
  360 会话×12 轮（phase245 为 340×12），
  含一条 64 万字长消息，session_message
  4320 行、33 表逐格等共 63374 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 2
  categories 'Lu Ll Nd Pc' tokenchars '.'
  separators '-' 430 文档 5 查询 646
  hits（权重 2.5/0.5）、porter unicode61
  remove_diacritics 1 tokenchars '.'
  separators '_' 410 文档 616 hits（权重
  0.5/2.5）、unicode61 remove_diacritics
  0 categories 'L* N*' tokenchars '-'
  separators '_' 450 文档 676 hits（权重
  3.0/1.0），三组均与 sqlite FTS5 同序
  同分。CJK 超集偏离沿 phase231 明记；
  FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第十四轮）：duck 二进制对
  合成文件逐项实跑 phase245 全项加 pragma
  analysis_limit=200/foreign_keys=off/
  page_size=2048/busy_timeout=100/
  optimize=0xfffd/wal_autocheckpoint=200/
  page_count=2/freelist_count=2/
  user_version=13x/user_version==13 共
  10 项 rc=1、user_version=0013 与
  user_version=+13 均设值 13、
  integrity_check(7)/quick_check(3) rc=0、
  foreign_key_check(2) rc=0 输出空、
  data_version=2 rc=0 输出空、
  max_spill=20/hard_heap_limit=2000 rc=0、
  checkpoint FuLl 与 .checkpoint 无 mode
  大小写不敏感 rc=0 输出 0|0|0、.dump/
  checkpoint/pragma/backup/seal/recover/
  import/analyze/reindex/.vacuum 缺参
  rc=1。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4488<4864、reader open
  3924<4608、reader point 4012<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161659B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板；
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 360 会话/33 表/63374 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd2 categories tokenchars '.' separators
  '-' / porter rd1 tokenchars '.'
  separators '_' / rd0 categories
  tokenchars '-' separators '_' 同序同分，
  CJK 为已知超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase246 548/548 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd2-categories-tokenchars-dot-
  separators-dash 430 文档 646 hits +
  porter-rd1-tokenchars-dot-separators-
  underscore 410 文档 616 hits +
  rd0-categories-tokenchars-dash-separators-
  underscore 450 文档 676 hits、生成库差分
  33 表 63374 格、CLI 矩阵第十四轮、预算门
  三项）。lib+bin 构建 rc=0（4.14.1 -j2，
  四二进制 pie）。全量 test_duck_* 229
  个可执行文件逐个亲跑 12328 ok/0
  fail（名义基线 11780 + 本阶段 548 =
  12328；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp246 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；45 列 import 超 40 列界
  拒绝、复合 UNIQUE 变命名唯一索引、生成
  列定义丢失且 VIRTUAL 值变 NULL（已
  钉死）；44 列 import 超 40 列界拒绝
  （phase245）；43 列 import 超 40 列界拒绝
  （phase244）；42 列 import 超 40 列界拒绝
  （phase243）；trim/round/instr/replace
  表达式索引导出丢失、COLLATE BINARY
  丢失、列 CHECK length/GLOB 丢失
  （phase242）；Inf/-Inf 导出变 text 型、
  DEFAULT 表达式丢失（phase241）；
  substr/CASE 表达式索引导出丢失、列级
  COLLATE 丢失（phase240）；coalesce||lower
  部分唯一表达式索引导出丢失、合法 UTF-8
  blob 导出变 text 型（phase239）；STRICT/
  CHECK GLOB 导出丢失、文件头 pragma 不
  保留、TEXT 主键表显式 rowid 重编号
  （phase238）；ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型（phase237）；
  view/trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百四十七阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase247，547 项。

- 差分再扩（新形第 18 轮）：FK 指向复合
  UNIQUE 父表 up7_t 52 行 + uc7_t 78 行
  （含 6 行 NULL 外键、ON UPDATE CASCADE /
  ON DELETE RESTRICT、pa/pb DEFAULT
  NULL）+ FK 指向 WITHOUT ROWID
  ASC/DESC 主键父表 wrp7_t 42 / wrc7_t
  84（SET NULL/CASCADE）+ 自引用
  CASCADE-update/SET NULL-delete 树
  tree7_t 67 行 + 部分唯一 AND 阈值
  （flag=1 AND n>=16）索引 part7_t 96 行
  + 表达式索引 expr9_t 82 行（upper/
  length/abs ASC、coalesce 'z'/(a+4)/
  COLLATE NOCASE DESC/a ASC+name DESC/
  部分唯一 a<0 共 8 索引）+ 生成列
  gen9_t 68 行（STORED int a*6、VIRTUAL
  text 'v'||a）+ 列 CHECK LIKE 'u%' 与表
  CHECK 取模 6/OR、实数上界 350
  combo9_t 68 行（默认 'uu'/12/1.75/
  X'FC04'，默认行 23）+ WITHOUT ROWID
  三列 DESC/DESC/ASC 主键含 REAL wr9_t
  120 行 + int64 极值/unicode/空串/NULL/
  非法 UTF-8 blob ext7_t 48 行 + 关键字
  列名（join/union/case/when）kw7_t 44
  行 + DEFERRABLE INITIALLY IMMEDIATE
  外键 def7_t 44 行（4 行 NULL）+ 宽表
  40 列类型轮转（BLOB/REAL/INTEGER/
  TEXT）wide9_t 24 行（含 45 万字大文本
  c4、45000 字节大 blob c1）+ 空/单行
  WITHOUT ROWID 表 + 复合唯一含 NULL
  nullcomp7_t 52 行（a NULL 18 行）+
  UPSERT 条件增量（n=n+5、m<80）up10_t
  17 行（sum(n)=1161、sum(m)=3160）与
  复合目标条件更新（n=excluded.n+3、
  n<80）up10n_t 34 行（sum=2227）；两轮
  import→export→回导入→再导出 19 表逐表
  quote dump 逐格等（gen9 排除 VIRTUAL
  列）、索引名集按钉死形差等（源 11 个、
  导出 12 个，见下）、integrity ok、
  foreign_key_check 空，import 无跳过
  （精确钉死）。形差精确钉死（本轮实测）：
  复合 UNIQUE 父 FK CASCADE/RESTRICT
  动作、WR ASC/DESC 父 FK、自引用
  CASCADE-update/SET NULL-delete 双动作、
  部分 AND 阈值 16 唯一索引、upper/
  length/abs/coalesce/(a+4)/ASC-DESC/
  部分唯一 a<0 索引全部保留（本组无表达
  式索引丢失，ASC 为隐式、导出 schema
  不写 ASC）、COLLATE NOCASE DESC 保留、
  列 CHECK LIKE 与表 CHECK 取模 6/OR、
  实数上界保留、字面 DEFAULT、WR 三列
  DESC/DESC/ASC 主键、复合唯一索引、
  DEFERRABLE INITIALLY IMMEDIATE、关键
  字列名、int64 ±极值与 unicode 逐格等；
  复合 UNIQUE 约束导出为命名唯一索引
  up7_t_a_b_unique_idx；生成列定义丢失、
  VIRTUAL 文本值导出变 NULL（68/68，
  STORED 整数值逐格等）；46 列宽表
  import 以 over 40 columns 拒绝（40 列
  上限界，已钉死）。本机 sqlite3（3.45.1
  alt1）拒绝复合 UNIQUE FK/WR 父 FK/
  自引用 FK 违规、部分阈值 16 唯一重复、
  部分唯一 a<0 重复、生成列直插、CHECK
  LIKE/取模/实数上界、WR 主键重复、复合
  UNIQUE 重复，均已钉死（非 duck 侧
  结论）。
- 差分再扩（生成库扩规模）：store API 生成
  380 会话×12 轮（phase246 为 360×12），
  含一条 65 万字长消息，session_message
  4560 行、33 表逐格等共 66894 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 2
  categories 'Lu Ll Nd Pc' tokenchars '-'
  separators '_' 440 文档 5 查询 660
  hits（权重 1.0/3.0）、porter unicode61
  remove_diacritics 1 tokenchars '-'
  separators '.' 420 文档 630 hits（权重
  3.0/0.5）、unicode61 remove_diacritics
  1 categories 'L* N*' tokenchars '_'
  separators '.' 460 文档 690 hits（权重
  0.5/2.0），三组均与 sqlite FTS5 同序
  同分。CJK 超集偏离沿 phase231 明记；
  FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第十五轮）：duck 二进制对
  合成文件逐项实跑 phase246 全项加 pragma
  analysis_limit=300/page_size=4096/
  busy_timeout=200/optimize=0xfffc/
  wal_autocheckpoint=300/page_count=3/
  freelist_count=3/user_version=14x/
  user_version==14 共 9 项 rc=1、
  user_version=0014 与 user_version=+14
  均设值 14、integrity_check(8)/
  quick_check(4) rc=0、
  foreign_key_check(3) rc=0 输出空、
  data_version=3 rc=0 输出空、
  max_spill=30/hard_heap_limit=3000 rc=0、
  checkpoint FULL 与 .checkpoint restart
  大小写不敏感 rc=0 输出 0|0|0、dump/
  .backup/vacuum/.import/.analyze/
  .reindex/.pragma 缺参、.checkpoint/
  checkpoint bogus mode、.sealed-info
  缺参 rc=1。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4492<4864、reader open
  3780<4608、reader point 3932<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161729B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板；
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 380 会话/33 表/66894 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd2 categories tokenchars '-' separators
  '_' / porter rd1 tokenchars '-'
  separators '.' / rd1 categories
  tokenchars '_' separators '.' 同序同分，
  CJK 为已知超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase247 547/547 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd2-categories-tokenchars-dash-
  separators-underscore 440 文档 660 hits +
  porter-rd1-tokenchars-dash-separators-dot
  420 文档 630 hits + rd1-categories-
  tokenchars-underscore-separators-dot 460
  文档 690 hits、生成库差分 33 表 66894
  格、CLI 矩阵第十五轮、预算门三项）。
  lib+bin 构建 rc=0（4.14.1 -j2，四二进制
  pie）。全量 test_duck_* 230 个可执行文件
  逐个亲跑 12875 ok/0 fail（名义基线
  12328 + 本阶段 547 = 12875；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp247 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；46 列 import 超 40 列界
  拒绝、复合 UNIQUE 变命名唯一索引、生成
  列定义丢失且 VIRTUAL 值变 NULL（已
  钉死）；45 列 import 超 40 列界拒绝
  （phase246）；44 列 import 超 40 列界拒绝
  （phase245）；43 列 import 超 40 列界拒绝
  （phase244）；42 列 import 超 40 列界拒绝
  （phase243）；trim/round/instr/replace
  表达式索引导出丢失、COLLATE BINARY
  丢失、列 CHECK length/GLOB 丢失
  （phase242）；Inf/-Inf 导出变 text 型、
  DEFAULT 表达式丢失（phase241）；
  substr/CASE 表达式索引导出丢失、列级
  COLLATE 丢失（phase240）；coalesce||lower
  部分唯一表达式索引导出丢失、合法 UTF-8
  blob 导出变 text 型（phase239）；STRICT/
  CHECK GLOB 导出丢失、文件头 pragma 不
  保留、TEXT 主键表显式 rowid 重编号
  （phase238）；ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型（phase237）；
  view/trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百四十八阶段（2026-12-27，差分/矩阵再扩、文档收口、打包冒烟、预算守成，保持 PIE）

人话：不改产品代码（纯测试+文档），把剩余未
验证项里本机可做的再扩一轮并逐项量读数。
新增 test_duck_phase248，547 项。

- 差分再扩（新形第 19 轮）：FK 指向复合
  UNIQUE 父表 up8_t 56 行 + uc8_t 84 行
  （含 6 行 NULL 外键、ON UPDATE CASCADE /
  ON DELETE RESTRICT、pa/pb DEFAULT
  NULL）+ FK 指向 WITHOUT ROWID
  ASC/DESC 主键父表 wrp8_t 48 / wrc8_t
  96（SET NULL/CASCADE）+ 自引用
  CASCADE-update/SET NULL-delete 树
  tree8_t 72 行 + 部分唯一 AND 阈值
  （flag=1 AND n>=18）索引 part8_t 104 行
  + 表达式索引 expr10_t 88 行（upper/
  length/abs ASC、coalesce 'y'/(a+5)/
  COLLATE NOCASE DESC/a ASC+name DESC/
  部分唯一 a<0 共 8 索引）+ 生成列
  gen10_t 72 行（STORED int a*7、VIRTUAL
  text 'w'||a）+ 列 CHECK LIKE 'v%' 与表
  CHECK 取模 7/OR、实数上界 375
  combo10_t 72 行（默认 'vv'/14/2.25/
  X'FD05'，默认行 24）+ WITHOUT ROWID
  三列 DESC/DESC/ASC 主键含 REAL wr10_t
  132 行 + int64 极值/unicode/空串/NULL/
  非法 UTF-8 blob ext8_t 52 行 + 关键字
  列名（join/union/case/when）kw8_t 48
  行 + DEFERRABLE INITIALLY IMMEDIATE
  外键 def8_t 48 行（5 行 NULL）+ 宽表
  40 列类型轮转（BLOB/REAL/INTEGER/
  TEXT）wide10_t 26 行（含 46 万字大文本
  c4、46000 字节大 blob c1）+ 空/单行
  WITHOUT ROWID 表 + 复合唯一含 NULL
  nullcomp8_t 56 行（a NULL 19 行）+
  UPSERT 条件增量（n=n+6、m<85）up11_t
  18 行（sum(n)=1385、sum(m)=3570）与
  复合目标条件更新（n=excluded.n+4、
  n<85）up11n_t 36 行（sum=2538）；两轮
  import→export→回导入→再导出 19 表逐表
  quote dump 逐格等（gen10 排除 VIRTUAL
  列）、索引名集按钉死形差等（源 11 个、
  导出 12 个，见下）、integrity ok、
  foreign_key_check 空，import 无跳过
  （精确钉死）。形差精确钉死（本轮实测）：
  复合 UNIQUE 父 FK CASCADE/RESTRICT
  动作、WR ASC/DESC 父 FK、自引用
  CASCADE-update/SET NULL-delete 双动作、
  部分 AND 阈值 18 唯一索引、upper/
  length/abs/coalesce/(a+5)/ASC-DESC/
  部分唯一 a<0 索引全部保留（本组无表达
  式索引丢失，ASC 为隐式、导出 schema
  不写 ASC）、COLLATE NOCASE DESC 保留、
  列 CHECK LIKE 与表 CHECK 取模 7/OR、
  实数上界保留、字面 DEFAULT、WR 三列
  DESC/DESC/ASC 主键、复合唯一索引、
  DEFERRABLE INITIALLY IMMEDIATE、关键
  字列名、int64 ±极值与 unicode 逐格等；
  复合 UNIQUE 约束导出为命名唯一索引
  up8_t_a_b_unique_idx；生成列定义丢失、
  VIRTUAL 文本值导出变 NULL（72/72，
  STORED 整数值逐格等）；47 列宽表
  import 以 over 40 columns 拒绝（40 列
  上限界，已钉死）。本机 sqlite3（3.45.1
  alt1）拒绝复合 UNIQUE FK/WR 父 FK/
  自引用 FK 违规、部分阈值 18 唯一重复、
  部分唯一 a<0 重复、生成列直插、CHECK
  LIKE/取模/实数上界、WR 主键重复、复合
  UNIQUE 重复，均已钉死（非 duck 侧
  结论）。
- 差分再扩（生成库扩规模）：store API 生成
  400 会话×12 轮（phase247 为 380×12），
  含一条 67.5 万字长消息，session_message
  4800 行、33 表逐格等共 70414 格。诚实界
  不变：合成真实形态，未跑模型、未碰真实
  库，不是真实 opencode.db 本体差分。
- FTS 再扩：unicode61 remove_diacritics 2
  categories 'Lu Ll Nd Pc' tokenchars '_'
  separators '-' 460 文档 5 查询 690
  hits（权重 2.0/1.0）、porter unicode61
  remove_diacritics 2 tokenchars '.'
  separators '_' 440 文档 660 hits（权重
  0.5/3.0）、unicode61 remove_diacritics
  2 categories 'Lu Ll Nd' tokenchars '-'
  separators '.' 480 文档 720 hits（权重
  3.0/2.0），三组均与 sqlite FTS5 同序
  同分。CJK 超集偏离沿 phase231 明记；
  FTS 真实语料同序仍未验。
- 矩阵再扩（CLI 第十六轮）：duck 二进制对
  合成文件逐项实跑 phase247 全项加 pragma
  analysis_limit=400/page_size=8192/
  busy_timeout=300/optimize=0xfffb/
  wal_autocheckpoint=400/page_count=4/
  freelist_count=4/user_version=15x/
  user_version==15 共 9 项 rc=1、
  user_version=0015 与 user_version=+15
  均设值 15、integrity_check(9)/
  quick_check(5) rc=0、
  foreign_key_check(4) rc=0 输出空、
  data_version=4 rc=0 输出空、
  max_spill=40/hard_heap_limit=4000 rc=0、
  checkpoint TrUnCaTe 与 .checkpoint
  passive 大小写不敏感 rc=0 输出 0|0|0、
  dump/.backup/vacuum/.import/.analyze/
  .reindex/.pragma 缺参、.checkpoint/
  checkpoint bogus mode、.sealed-info
  缺参 rc=1。
- CI 草案复核：.github/workflows/
  duck-ci-draft.yml 静态钉死仍在（DRAFT —
  NOT RUN、仅 workflow_dispatch、三 runner、
  4.14.1、四二进制冒烟），草案未实跑，
  Windows/macOS 仍未验证。
- 预算守成：预算门复测绿，daemon idle
  VmHWM 4192<4864、reader open
  3628<4608、reader point 3844<4608
  （KiB，本轮单跑读数）。五项路由打平
  口径仍以 phase228/229 定版 harness
  为准；daemon 单独仍高于 sqlite，不
  声称 daemon 打平。
- 打包冒烟（全链实跑）：release/build.sh
  --out 临时目录 rc=0，stage guard ok（四
  二进制齐、无捆绑 sqlite3），checksums
  8/8 OK，tgz 11161726B、standalone
  tar.gz 11161469B、四 debug 齐；解包四
  二进制均 pie executable stripped
  （opencode 28503368、duck 3089256、
  duck-reader 2227848、sqrequest 1694600），
  四者 GLIBC 最高 2.29 低于 2.31 地板；
  隔离 HOME --version（opencode v2.5.1）、
  session list、duck help、duck-reader help
  均 rc=0。

剩余未验证清单（逐项现状）：
- 真实 opencode.db 本体差分：未满足。生成库
  差分已扩至 400 会话/33 表/70414 格逐格
  等，但内容为合成；卡在无真实内容库可碰
  （本机真实库为空壳），须有真实内容库本体
  才能关。
- FTS 真实语料同序：未验。合成语料已扩至
  rd2 categories tokenchars '_' separators
  '-' / porter rd2 tokenchars '.'
  separators '_' / rd2 categories
  tokenchars '-' separators '.' 同序同分，
  CJK 为已知超集偏离；卡在无真实会话语料。
- Windows/macOS 真机：未验。CI 草案文件已
  入仓（手动触发）但未实跑；本机只验 Linux。
- 真断电耐久：未验（无断电注入）；fsync
  静态审计 + ack-then-kill 行为半边已钉，
  目录 fsync best-effort，Windows 目录
  fsync 语义不同未验。
- geopoly oracle：无真差分，本机 sqlite3
  无 geopoly 模块，维持实验性标注，不声称
  与 sqlite geopoly 逐格等价。geopoly 实验性。
- 全量 runtest：本地只跑 test_duck_*，全量
  归 CI（AGENTS.md 口径）。
- 多机共享同一库文件不支持（单机数据库，
  每机一份库靠上层同步）。

- 验证：新增 test_duck_phase248 547/547 ok
  （CI 草案静态钉死、差分新形两轮+形差钉死、
  FTS rd2-categories-tokenchars-underscore-
  separators-dash 460 文档 690 hits +
  porter-rd2-tokenchars-dot-separators-
  underscore 440 文档 660 hits + rd2-
  categories-tokenchars-dash-separators-dot
  480 文档 720 hits、生成库差分 33 表 70414
  格、CLI 矩阵第十六轮、预算门三项）。
  lib+bin 构建 rc=0（4.14.1 -j2，四二进制
  pie）。全量 test_duck_* 231 个可执行文件
  逐个亲跑 13421 ok/1 fail（名义基线
  12875 + 本阶段 547 = 13422，差 1 为 phase77 计时项
  worst bulk save far below compaction
  cost（全量 worst_save 0.0745s vs idle
  compaction 0.1427s，阈值 compaction/2
  或 0.05s）；单跑复核三次依次
  fail/pass（18/18）/fail，计时抖动，
  不冒充 0 fail；口径
  OPENCODE_DUCK_DAEMON=off、隔离 HOME）。
  TMPDIR 钉 .tmp248 并清理。
- 未验证/诚实界：真实 opencode.db 本体差分
  未满足（生成库为合成真实形态、未跑模型、
  未碰真实库）；FTS 真实语料同序未验、CJK
  查询为超集偏离；Windows/macOS 真机未验
  （CI 草案已入仓但未实跑）；全量 runtest
  未跑（本地只跑 test_duck_*，全量归 CI）；
  真断电耐久未验、目录 fsync best-effort；
  geopoly 实验性、无真差分；多机共享同一
  库文件不支持；47 列 import 超 40 列界
  拒绝、复合 UNIQUE 变命名唯一索引、生成
  列定义丢失且 VIRTUAL 值变 NULL（已
  钉死）；46 列 import 超 40 列界拒绝
  （phase247）；45 列 import 超 40 列界拒绝
  （phase246）；44 列 import 超 40 列界拒绝
  （phase245）；43 列 import 超 40 列界拒绝
  （phase244）；42 列 import 超 40 列界拒绝
  （phase243）；trim/round/instr/replace
  表达式索引导出丢失、COLLATE BINARY
  丢失、列 CHECK length/GLOB 丢失
  （phase242）；Inf/-Inf 导出变 text 型、
  DEFAULT 表达式丢失（phase241）；
  substr/CASE 表达式索引导出丢失、列级
  COLLATE 丢失（phase240）；coalesce||lower
  部分唯一表达式索引导出丢失、合法 UTF-8
  blob 导出变 text 型（phase239）；STRICT/
  CHECK GLOB 导出丢失、文件头 pragma 不
  保留、TEXT 主键表显式 rowid 重编号
  （phase238）；ON CONFLICT 导出丢失、
  zeroblob 往返成空 text 型（phase237）；
  view/trigger 导出丢失（phase234）；不声称
  lion 合并门槛满足。

## 第二百四十九阶段（2026-12-27，Linux duck vs sqlite 逐项亲测对比 + 落后项补齐，保持 PIE）

方向变更：用户 2026-12-27 09:32 原话「继续完成
LINUX版本，全面超越sqlite」。本阶段停合成差分
扩面，改做同条件 duck vs sqlite 对比；落后项
当场修。harness：test/test_duck_phase249.ml
（bench249 行）+ bench/duck_vs_sqlite.py
（bench249py 行，进程内 sqlite3 模块口径）。
数据集：合成表 t(id, body, n) 20000 行，body
约 180B 确定性词序，duck 建 id 索引 + unicode61
FTS，sqlite WAL + TEXT PRIMARY KEY + FTS5；
计时为中位数（reps 见 bench 行），常规测试只
钉语义/宽松界，无硬计时断言。

逐项对比（duck / sqlite，中位数 ms）：
- 批量导入 20000+FTS+落盘：duck 185.9 /
  sqlite 进程内 501.5（CLI spawn+parse 556.2）。
- 文件大小（同数据，FTS sidecar 生成前）：
  duck 4612561B / sqlite 10342400B，ratio
  0.446；sealed（machine 模式）4717147B，
  明文对照 4616172B，加密开销约 +2.2%。
- open：duck load 0.238（reps7）/ sqlite
  进程内 open+point 0.736（reps7）；CLI
  integrity-check spawn duck 43.2 / sqlite
  87.4（reps5）。
- 点查 x1000 索引：duck 3.810 / sqlite 进程内
  10.070（reps5）。daemon row_get x200
  6.632（reps5，含 socket 往返）。
- 扫描 20000：duck select_all 0.521（懒物化
  口径，不等同逐行解码）/ sqlite count+
  sum-length 6.316、fetchall 19.877（reps5）。
- 更新 x100+落盘：duck 15.234 / sqlite
  30.554（reps5）。删除 x100+落盘：duck
  14.771 / sqlite 26.478（reps1）。
- 批量写 5000 插入+落盘+清理删除+落盘：
  duck 451.0 / sqlite 144.9（reps3）——duck
  落后，见仍落后项。
- FTS phrase "database cache" bm25 limit100
  （总命中 20000，两侧一致）：duck embedded
  新 manager 366.2、manager 复用 67.7 /
  sqlite 进程内 31.5、CLI spawn 30.8
  （reps7）——duck 落后，见仍落后项。
  daemon fts_search x20 中位数 7049.7ms
  （约 352ms/次，内存调优 GC 口径）。
- 内存峰值（20000 行文件）：reader open
  VmHWM 3988KiB、reader point 4212KiB（预算
  4608 内）；daemon idle/point 后 9520KiB
  （含 FTS 索引驻留后口径，与 phase228/229
  小文件预算口径不同，不混报；daemon 单独
  不声称打平 sqlite）。sqlite 侧 python 进程
  maxrss 35552KiB 含解释器，不作同口径对比。
- 并发：duck daemon 8 客户端 x(50 get+50
  put) 全 ack、400 写持久化，wall 12700.6ms
  （daemon 串行化 + 每写 save-before-ack）；
  sqlite WAL 8 写进程 x50 insert+commit
  wall 10670.2ms ok，busy_timeout 200ms
  竞争者 201ms 后 database is locked。
  语义不同：duck 无 BUSY 暴露面（排队），
  sqlite 暴露 BUSY；吞吐同量级、duck 略慢。
- 崩溃恢复：duck daemon ack 写后 kill -9，
  重开 7.491ms、ack 写存活、integrity ok；
  sqlite 已提交 marker 存活、未提交 absent、
  重开 2.269ms、integrity ok。
- 功能面：已对齐（前序阶段钉死）含 SQL/API
  面、FTS5 语法/bm25、pragma、ATTACH、
  savepoint、EXPLAIN、REINDEX、导入导出互读；
  duck 独有 sealed 加密（机器码/用户密钥/
  无加密三模式）、独立 daemon + slim reader、
  域 op 与幂等；仍缺/形差见未验证与诚实界
  （40 列/262144 行界、复合 UNIQUE 变命名
  索引、生成列定义丢失 VIRTUAL 变 NULL 等）。

本阶段修复：
- overlay churn 二次方（lib/duck_db.ml）：
  单键索引探针在非空 overlay 上逐行解码/取行，
  overlay 行单删 2000 行 14020.6ms、5000 行
  约 88s，journal replay 同病、daemon 起不来。
  修法：packed overlay 原地 apply（编码字节
  比较、偏移数组 blit/重指）、ref 候选原始
  payload 匹配 + 连续 span 读、key index 上
  分组 overlay 缓存（stamp 校验 + 增量维护）、
  stable-id 直达 apply、save flush packed->ref
  时 remap 缓存 id。修复后 overlay 单删
  5000 行 443.1ms、batch 428.3ms、churn
  3x5000 每轮约 0.41s；phase249 回归
  2x(2000 插入+save+2000 单删+save) wall
  331.5ms、行数恢复、reload 计数一致。
  代价：分组缓存驻留解码后 overlay 行
  （仅单键探针构建），内存换速度。
- FTS 未变更源快路径（lib/duck_fts.ml）：
  ensure_index 每次全表 select_all + 逐行
  digest 同步；改以 weak db 身份 + mutation
  stamp + 行数证明未变更时跳过。manager
  复用搜索 408ms 级降至 67.7ms；短语求值
  去 per-doc hashtable、marks 仅 snippet/
  highlight 构建、hashtable 按规模预分配。

仍落后项（不掩盖）：
- FTS 查询：manager 复用 67.7 vs sqlite
  31.5，daemon 约 352ms/次（space_overhead=7
  + minor_heap 2048 的内存调优 GC 放大分配
  成本）。根因：postings 为 OCaml list/hashtbl
  结构、每查询重建 leaf occurrence/tf 表并
  全候选打分排序。修法：postings 数组化/
  doc-id 整数化 + top-k 选择，预计数百行
  改动 + 全 FTS 差分复验，未在本阶段冒险。
- 批量写 5000+清理：451.0 vs 144.9。根因
  在 save/journal 与 delete_many 路径的常数
  成本（fsync 次数与帧编码），未定层到单一
  热点；预计需 save 路径 profile 后专项。
- churn 后 reload 1486.9ms：journal replay
  逐帧 prepare/apply 约 90us/帧；sqlite WAL
  replay 无同口径读数，不声称超越。
- materialize 后单键更新/删除 O(n) 行表
  重建（scan 后 x100 更新约 185ms 级）；
  daemon/lazy 路由不物化、为生产口径；
  行表数组化是大改，未做。
- ref replace 尾部转换在最旧优先更新序下
  仍可能二次方；daemon 单独 RSS、并发吞吐
  略逊 sqlite，如上读数。

验证：新增 test_duck_phase249 27/27 ok
（同数据计数/样本等、文件大小宽松界、FTS
limit100 + 总命中等、overlay churn 回归、
daemon 8 客户端全 ack + 持久化、reader
预算、kill -9 ack 存活 + integrity、seal
rc、41 列界与 max_columns/max_rows 钉死、
PIE 钉死）。全量 test_duck_* 232 个可执行
文件亲跑 13436 ok/12 fail：其中 phase183/
185/188 共 11 fail 为本阶段分组缓存被
packed batch insert 绕过、save flush 又把
过期缓存 restamp 为现行所致，已修
（packed insert 资格排除 ki_overlay、flush
只 remap 现行缓存）并单跑复核三者全绿
（52/56/35 ok），phase249 增 packed-insert
后 row_get 回归钉；余 1 fail 为 phase77
计时项（全量 worst_save 0.2415s vs idle
compaction 0.1977s），单跑复核 pass
（0.0630s vs 0.1310s），计时抖动不冒充
全量 0 fail。名义合计 = 13422 + 27 =
13449。TMPDIR 钉 .tmp249 并清理。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux）；真断电耐久
未验、目录 fsync best-effort；geopoly
实验性无 oracle；全量 runtest 未跑（本地
只跑 test_duck_*）；多机共享同一库文件
不支持；形差与界如功能面所列；不声称
lion 合并门槛满足，不声称全面超越 sqlite
——FTS/批量写/reload/daemon 口径仍落后，
如上逐项。

## 第二百五十阶段（2026-12-27，攻 phase249 落后项：FTS 数组化/top-k、批量删除快路径、replay 免 open、materialized 单点拼接，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段只攻 phase249 逐项对比仍落后
项，同口径亲测（20000 行 phase249 形、
bench/duck_vs_sqlite.py sqlite 侧、新增
test_duck_phase250 bench250 行），修多少算
多少、落后如实列，不冒充全面超越。

本阶段修复：
- FTS 查询（lib/duck_fts.ml）：doc-id 整数化
  （postings 条目带 did，sidecar 形状不变、
  加载时重分配，孤儿 posting 保留维持 df，
  churn 后 id 稀疏时重编号）；leaf_info 全
  数组化（tf/present/doc_ids 数组），不再每叶
  每查询建以内容摘要为键的 hashtable，plain
  search 不建 occurrence 列表；候选集数组化、
  And/Or 顺序折叠 + And 短路、单叶内联打分、
  limit<候选数时有界 max-heap top-k（排序键
  score+ord 与全排序逐字一致）、limit<=0 校验
  后直接返回。语义/bm25 同序同分不变。
- 批量写/删除（lib/duck_db.ml）：定层证据为
  lazy 态 delete_many 5000 中 prepare 约 5ms、
  apply-core 约 433ms。ov_encode_row 改精确
  大小缓冲（原每编码分配 256KiB arena chunk）；
  ref 记录 memmove 移位替代逐条 decode/
  re-encode，编码比对免解码（checksum 照验、
  mismatch 回退解析，损坏报错不变）；
  ov_batch_delete_stable：>=16 个稳定-id
  overlay 删除先全量校验再单遍压实，未知/
  重复 id 或行不符零变异回退顺序路径；
  keyed_apply 传缓存 base fd（base_path=
  st_path 守卫不弱化），replay 单删免
  open/close；materialized 单键 update/delete
  改单点拼接（零/多匹配回退原 rebuild 语义）。

逐项对比读数（中位数，合成数据）：
- FTS 短语 "database cache" bm25 limit100
  manager 复用 reps15：72.3 -> 8.0ms；
  sqlite 同机 py 29.0 / CLI 31.0ms——本项
  已反超。term/AND/OR/prefix 55.0/93.2/
  93.3/63.0 -> 6.2/7.9/9.0/9.0ms；短语
  limit20000 72.9 -> 16.7ms；daemon fts_search
  x20 936 -> 522ms（约 26ms/次，daemon GC
  调参口径，仍高于 embedded 8ms）。
- 批量写 5000 插入+save+清理删除+save
  reps3：约 449-451 -> 100-130ms（fsync
  抖动，协调员亲跑中位 117.6ms）；sqlite py
  同机读数浮动大（38.7/43.1/145.5ms 三次
  亲测），不声称本项稳定反超。
  delete_many 5000 lazy 380-386 -> 22-28ms。
- churn 后 reload（8000 帧/1.05MB journal）
  reps9：221.6 -> 102.9ms；phase250 全形
  （journal 更大）reps7 中位 300.3ms。sqlite crash reopen 8.5ms
  为不同口径，不声称超越。
- overlay churn 2x(2000 插+2000 单删)
  352 -> 164-201ms；materialized 单删+
  单插 x100 207 -> 113-152ms（仍 O(n)
  扫描+前缀重建，常数大降）。

仍落后项（不掩盖）：
- search_embedded 每调用新 manager+sidecar
  加载+sync 仍约 513-573ms，未动；生产
  daemon/manager 复用路径已反超 sqlite。
- daemon GC 调参（RSS 优先）下 FTS 约
  21-26ms/次，高于 embedded 8ms；scratch
  缓冲复用未做（重入风险）。
- reload 仍百毫秒级；materialized 单键仍
  O(n)；批量删除快路径仅覆盖稳定-id 删除，
  live 行/批量 update 仍顺序路径；daemon
  单独 RSS、并发吞吐口径同 phase249，
  本阶段未复测不声称改善。
- prefix 叶 tf 累加顺序与旧 occurrence-list
  顺序不同，非单位权重时可差最后 1 ulp
  （代码注释明记）；postings 条目多 1 word，
  FTS 索引常驻内存略增，预算内。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux）；真断电耐久
未验；geopoly 实验性无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；多机
共享同一库文件不支持；不声称 lion 合并
门槛满足，不声称全面超越 sqlite——FTS
manager 一项本阶段反超，批量写大幅缩小
但 sqlite 读数浮动不声称稳定反超，embedded
新 manager、daemon GC 口径、reload、
materialized O(n)、daemon RSS/并发仍落后
或未复测，如上逐项。

验证：新增 test_duck_phase250 25/25 ok
（FTS top5 键与分数逐字、limit0、term/AND/
OR/prefix/full-limit 计数、批量清理计数、
重复/未知键批量删除拒绝且零变异、churn
恢复、reload 样本、materialized 更新/删除、
PIE 钉死）。全量 test_duck_* 233 个可执行
文件亲跑（OPENCODE_DUCK_DAEMON=off 口径）
13473 ok/1 fail，唯一 fail 为 phase77 计时
项（worst bulk save vs compaction），单跑
复核见提交说明；名义合计 = 13449 + 25 =
13474。TMPDIR 钉 .tmp250 并清理。

## 第二百五十一阶段（2026-12-27，攻 phase250 落后项：embedded manager 缓存、daemon FTS GC 自适应、journal 滑动窗口 replay、并发三曲线，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。lion 意见并入：并发先量三组曲线再
决定优化、daemon 单独 RSS 守成不攻、reload
先看冷启动路径、bulk 多次取中位数、FTS 验
单词/AND/OR/前缀防过拟合、phase77 计时项
隔离。不冒充全面超越，落后如实列。

本阶段修复：
- embedded FTS（lib/duck_fts.ml）：search_
  embedded 等每调用新 manager，20k 行形每
  次约 550ms（sidecar 加载+全行 digest+sync）。
  改 per-db_path LRU 缓存 manager（4 路径，
  OPENCODE_DUCK_FTS_EMBEDDED_CACHE=off 恢复
  旧行为）；ensure_index 每调用仍校验表/列/
  tokenizer、mutation stamp 与 db 身份，变更
  时 diff 同步，插入/删除/同路径重载均可见
  （测试钉死唯一词出现/消失）。同指纹时
  refresh_docs 只刷 row/ord，免二次 digest。
  repeat 短语 549.9 -> 8.2ms（reps15 中位），
  单词 6.2、AND 9.5、OR 9.8、前缀 7.2ms，
  与 manager 复用同级、均低于 sqlite FTS5
  同机 29.8ms。首次调用仍约 534ms（sidecar
  加载+建索引），未攻，仍落后 sqlite 冷查询。
- daemon FTS（lib/duck_serve.ml）：daemon
  RSS 优先 GC（minor 2k、space_overhead 7）
  使 FTS 约 38-40ms/次。首个 fts_* op 时若
  进程仍是 daemon 调优签名，一次性升至
  minor 32k/space_overhead 20（host 进程
  GC 不动、非 FTS daemon RSS 不动）。daemon
  fts_search x20 中位 806 -> 297ms（约
  14.8ms/次，reps5），仍约 embedded 2 倍；
  s=64k/o=40 实验约 14ms、host 默认 GC 约
  7.8ms，未取（RSS 守成）。
- journal replay（lib/duck_db.ml）：逐帧
  streamed 约 6 次 lseek+read/帧。改 256KiB
  滑动窗口 replay，峰值额外内存为窗口+一帧，
  语义/错误消息/偏移/torn-tail 不变。churn
  reload（8000 帧形）中位约 300 -> 185-260ms
  （reps7，磁盘负载下波动）；冷启动路径核查：
  daemon serve reload 与 embedded load 同走
  deserialize journal replay，是冷启动必经，
  但 daemon commit 会压实 journal，实测
  churn 文件经 daemon 后冷 spawn-to-ping
  50.9ms；大 journal 未压实冷开仍百毫秒级，
  sqlite crash reopen 2.3ms 不同口径不声称
  超越。materialized 单键拼接去掉重复扫描
  （prepare 已证唯一）：update x100 中位
  151 -> 约 100ms，仍 O(n)。
- phase77 计时项隔离：worst 单 save 改
  median bulk save 与 compaction 对比
  （fsync 抖动不再误红，journal 帧数检查
  仍证无 bulk save 压实）。

并发三曲线（daemon，20k 行形，亲测）：
- 并发读扩展：1/2/4/8 客户端 x200 row_get
  wall 24.6/14.3/25.1/46.8ms，吞吐约
  8.1k/27.9k/31.9k/34.2k ops/s（1 客户端
  含热身）；4 客户端读延迟 p50 0.051ms、
  p95 0.126ms。读扩展到 8 仍涨，未饱和
  到串行瓶颈。
- 并发写争用：8x50 row_put wall 7401ms、
  54 ops/s，单 put 延迟 p50 101.5ms、
  p95 348.7ms、max 1204.7ms——daemon 串行
  化 + 每写 save-before-ack（fsync）是瓶颈，
  排队延迟随并发线性涨。sqlite WAL 8 写
  进程 x50 同机 wall 10059ms 且暴露 BUSY；
  duck wall 更低、无 BUSY 暴露面，但单写
  延迟分布仍差，量完结论：优化点在每写
  fsync/压实节奏，不在本阶段猜改。
- 读写混合：4 读 x200 + 2 写 x50 wall
  2308ms，读延迟 p50 0.203ms、p95 1.104ms
  （纯读 p50 0.051/p95 0.126），max
  2176ms——写确实阻塞读（排他锁+save），
  长尾来自写 save/压实期间读排队。

逐项对比（中位数，合成数据，同机）：
- FTS 短语 limit100：duck embedded repeat
  8.2 / manager 7.8 / daemon 约 14.8ms 每
  次；sqlite 进程内 29.8ms。单词/AND/OR/
  前缀 duck 6.2/9.5/9.8/7.2ms。embedded
  首次 534ms 仍落后。
- 批量写 5000 插入+save+清理删除+save：
  duck reps5 中位 93.9ms；sqlite reps3
  中位 144.1ms。fsync 主导、跨轮波动大，
  只报中位数读数，不声称稳定反超。
- reload churn 后中位 185-260ms；daemon
  冷 spawn-to-ping（journal 已压实）50.9ms。
- materialized update x100 约 100ms，仍
  O(n)；daemon/lazy 为生产口径。
- daemon 单独 RSS 守成：小 fixture idle
  VmHWM 4540KiB < 4864 预算门（测试钉死）；
  20k churn 文件 idle 12940KiB、FTS 后
  223980KiB（索引驻留+同步峰值），不声称
  daemon 单独打平 sqlite，预算门盯不回退。

仍落后项（不掩盖）：embedded 首次调用约
534ms；daemon FTS 约 14.8ms/次高于 embedded
8.2ms；大 journal reload 百毫秒级；
materialized 单键 O(n)；并发写单 put p50
101.5ms 排队延迟、混合读长尾 max 2176ms；
daemon FTS 后 RSS 224MB 级。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux）；真断电耐久
未验；geopoly 实验性无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；多机
共享同一库文件不支持；不声称 lion 合并
门槛满足，不声称全面超越 sqlite——embedded
repeat 与 daemon FTS 本阶段大幅缩小/反超
sqlite 同机读数，首次调用、reload、
materialized、并发写延迟、daemon FTS 后
RSS 仍落后，如上逐项。

验证：新增 test_duck_phase251 45/45 ok
（embedded repeat/单词/AND/OR/前缀计数与
唯一词失效、bulk 清理、reload 样本、
materialized 更新/删除、daemon FTS、并发
读扩展/写争用/读写混合全 ack、daemon 小
fixture RSS 预算门、冷 spawn-to-ping、PIE
钉死）。phase77 计时项改 median 隔离后
18/18 ok；embedded 缓存使 stats source
可为 cache，phase202/206/207/208/215
相应期望更新。全量 test_duck_* 234 个
可执行文件亲跑 13519 ok/0 fail，全绿。
TMPDIR 钉 .tmp251 并清理。

## 第二百五十二阶段（2026-12-27，攻并发写瓶颈：group commit + checkpoint 延后 + 混合读让行，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase251 量出的并发写瓶颈
（8x50 row_put wall 7401ms、单 put p50
101.5ms）与混合读长尾（max 2176ms），耐久
语义不降：ack 前数据须 fsync 落盘。

本阶段修复（lib/duck_serve.ml）：
- group commit：事务外单写 op（kv/row/qualified
  写族）先入队，首到者为 leader，排空已排队写
  为一批：每写在自己的 guard savepoint 下 apply
  （被拒写只回滚自己，同批合法写照常落地；旧
  行为是整库 reload），随后一次 commit（journal
  append + fsync）后才统一交付全部 ack——没有
  ack 先于覆盖它的 fsync。batch/idem/事务/
  lease/claim/fts/save_schema 保持旧路径。
  commit 失败时已 apply 的写全部回 error（不
  ack 未落盘写），被拒写保留自己的 error。
- 聚集暂停：无暂停时批均值不足 3/8（leader 在
  上批 ack 客户端的下一写到达前就排空，浪费
  fsync）。仅当上一批 >1（并发已证）时 leader
  排空前暂停至多 2ms 收集回程中的写；批为 1
  后永不触发，顺序单写不付任何延迟窗口（单写
  中位读数与基线同级，见下）。leader 任期上限
  16 批后交接，防 leader 自己客户端被无限任期
  饿死（其 ack 帧要等 handler 返回才写）。
- checkpoint 延后：group commit 的 ack 路径只做
  journal append + fsync（commit_gen
  defer_checkpoint，明文 main）；欠下的 checkpoint
  snapshot 由单飞后台线程在持续 idle 500ms（无
  排队写、无 rw 等待者、无活跃 writer）或 journal
  尾达 4x checkpoint 阈值硬界时在写锁内执行。
  batch/import 路径保持 ack 内 checkpoint 节奏
  （phase225 RSS 界不变）；sealed main 保持原
  eviction/reseal 节奏。驻留由 4x 硬尾界住。
- 混合读让行：rwlock 记录 readers_waiting，
  leader 批间在有读者/非 group 写者排队时让行
  2ms，写优先不再把读者饿满整个写运行（基线
  混合读 max 即整个 wall）。
- commit_stats op（可观测）：[commits; group
  writes; max batch; checkpoints; apply_ms;
  commit_ms; checkpoint_ms]，并发段 commits 与
  writes 之比即 group commit 证据。

逐项对比读数（合成 20000 行形、id 索引、同机；
本机 fsync 当日抖动大，单 commit 13-33ms 跨轮
浮动，报多轮范围与中位数）：
- 并发写 8x50 row_put：基线 median wall
  9339.8ms、p50 67-155ms、max 546-1570ms；
  改后多轮 median wall 878-1930ms（末轮
  889.8ms、p50 16.4-16.8ms、max 32-77ms），
  1200 写只用 157-162 次 commit（批均值约
  7.5、max_batch 8），apply 总计约 1-2ms、
  commit 总计约 6.8s——瓶颈纯 fsync，合并后
  fsync 次数降为约 1/7.5。sqlite WAL
  synchronous=FULL（与 duck 同为 ack 前落盘
  口径）同机 8 写进程 x50 median wall
  9922.9ms、p50 约 24ms、max 8.7s（一写者
  被饿死）；本项 duck wall 与 p50 均已反超。
  sqlite synchronous=NORMAL（WAL 常用口径，
  ack 只保进程崩溃、断电可丢末事务，弱于
  duck）wall 288.6ms，不作同口径超越声称。
- 单写延迟 3x50 顺序 row_put：基线
  median-of-medians 28.2ms；改后多轮
  13.2-29.4ms（fsync 抖动主导，聚集暂停从不
  触发）；sqlite FULL 28.0ms。单写仍 fsync
  界，与 sqlite FULL 同级。
- 混合 4 读 x200 + 2 写 x50：基线读者 p50
  0.23-0.25ms、p95 0.87-1.02ms、max
  2058-2536ms（写优先饿读）；改后读者 p50
  0.27-0.61ms、p95 16-39ms、max 18-90ms
  ——长尾 max 降两个数量级，但 p95 变差：
  读者现在排在批 commit 后等 fsync，而非
  少数读者被饿满全程。sqlite FULL 混合读者
  p50 0.016ms、max 0.2-77ms，WAL 读者不
  阻塞，本项仍落后 sqlite。混合写者 max
  仍有 300-958ms 单点停顿（同期读者 max
  低，证明非锁长持；CPU 争用/fsync 尖峰），
  未攻下，如实列。
- checkpoint 压力（阈值压到 16KiB、顺序
  x400）：基线 p50 23.3/p95 36.0/max
  259.0ms；改后 ack commit 400 次、checkpoint
  后台跑 1 次耗时 276-692ms（20k snapshot 重写+
  fsync 本身贵），压力形 max 仍见 719-783ms
  ——延后把压实移出 ack，但 idle 间隙后首写
  或硬界触发时仍可能排在压实后，不声称本项
  延迟已攻下。500ms 持续 idle 才压实后未再
  单独量压力形 max（全量测试 bench 行可见）。
- daemon RSS 守成：小 fixture idle VmHWM
  4712-4752KiB < 4864 预算门（测试钉死）；
  20k 形并发后 VmHWM 约 9.4-14.5MiB 跨轮
  浮动。

仍落后项（不掩盖）：混合读 p95/max 仍落后
sqlite WAL（读者排批 commit）；单写 fsync 界
与 sqlite FULL 同级、弱耐久 NORMAL 口径远快
于 duck；checkpoint snapshot 本身约 276-692ms、
触发时仍挡后续写；混合写者单点停顿未攻；
embedded FTS 首次约 534ms、daemon FTS 约
14.8ms/次高于 embedded 8.2ms、大 journal
reload 百毫秒级、materialized 单键 O(n)、
daemon FTS 后 RSS 224MB 级（phase251 口径，
本阶段未复测不声称改善）。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux）；真断电耐久
未验（kill-9 存活已钉死，见验证）；geopoly
实验性无 oracle；全量 runtest 未跑（本地只
跑 test_duck_*）；多机共享同一库文件不支持；
不声称 lion 合并门槛满足，不声称全面超越
sqlite——并发写 wall/p50 本阶段反超 sqlite
FULL 同机读数，混合读、单写、checkpoint
触发延迟仍落后或同级，如上逐项。

验证：新增 test_duck_phase252（单写中位、
并发写 8x50 三轮全 ack 与 median wall、
commit_stats 批均值>=4/max_batch>=4、错误
隔离（合法写 ack/非法写拒且数据完整）、混合
读写全 ack、batch/事务路径、checkpoint 压力
全 ack 且持久、ack 后 kill-9 daemon 重启
200 写全存活、daemon 小 fixture RSS 预算门、
PIE 钉死）27/27 ok。全量 test_duck_* 235 个
可执行文件亲跑（OPENCODE_DUCK_DAEMON=off
口径）13546 ok/0 fail，全绿（13519 + 27）。
TMPDIR 钉 .tmp252 并清理。

## 第二百五十三阶段（2026-12-27，攻 phase252 落后项：leader 任期与读者让行、FTS scratch 复用、materialized 单拷贝、checkpoint reload-evict，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase252 后仍落后项中可安全
落地的四件，逐项同口径亲测（合成 20000 行
phase251/252 形、id 索引、body FTS；sqlite 同机
python sqlite3 3.45.1、WAL、synchronous=FULL
口径与 duck 同为 ack 前落盘），耐久语义不降，
落后如实列，不冒充全面超越。

定层读数（改前本机亲测）：混合写者 max
569-635ms 而并发写 max 仅约 125ms——leader
任期 16 批、自己的 ack 等满任期；FTS 短语每
查询分配约 157 万 minor words + 8.5 万 major
words（term 88 万、AND 228 万），daemon 内存
调优 GC 下放大为 14.5ms/次；materialized 单键
更新 x100 约 103-123ms、分配 1103 万 words
（前缀 cons 两遍 + 每行一个 Some）；checkpoint
snapshot 在写锁内 156-291ms（整文件拷贝 +
temp fsync + rename + 目录 fsync），而重载已
ack 文件状态（目录 + journal 尾 replay）尾
92KiB 约 2.8ms、369KiB 约 10ms、1.1MiB 约
30ms。embedded FTS 首次约 457-498ms 中逐行
digest 仅约 31ms，大头在 sidecar 图物化。

本阶段修复：
- leader 任期与读者让行（lib/duck_serve.ml）：
  任期 16 批改 2 批（leader 自己的请求在首批，
  ack 延迟界约两批 commit；交接成本一次条件
  唤醒对约 20ms fsync，聚集暂停照常收批）；
  批间让行由固定 2ms 改为等排队读者/非 group
  写者实际排空（上限 25ms 防读者流饿写，仅在
  有等待者且队列还有批时付）。
- FTS scratch 复用（lib/duck_fts.ml）：tf/
  present/doc_ids/occ/短语 rest/候选数组改
  index 上的 scratch 池借用（manager mutex 内
  评估、重入回退新缓冲、按触及 did 清理、池
  上限 8）；leaf 求值改显式递归返回加权 tf
  （NaN 为无 kept occurrence，权重已校验有限，
  浮点累加顺序不变），闭包提升出 per-posting/
  per-doc 循环，prefix 检查免 String.sub 分配；
  eval 改返回 float（NaN 不匹配）+ marks 累加器
  （Or/Not 快照恢复，marks 顺序不变），top-k
  heap 改并行数组、候选循环内联。embedded
  首次：index_of_saved 预 sizing 两张 hashtable、
  terms 直接 cons 到 doc（免 key->terms 全表
  hashtable）、postings dedup 改 did stamp 单遍
  反向 pass（孤儿 key 才建 hashtable）、sidecar
  Marshal 原地 offset 解包、物化后丢弃 saved
  图（persist 时由 index 重建，不再驻留两份
  postings）。
- materialized 单拷贝拼接（lib/duck_db.ml）：
  单键 update/delete 前缀落表内可复用 scratch
  数组、只 cons 回一遍，键比较免 option 分配；
  scratch 用后清引用只留容量。仍 O(前缀) 扫描
  + 拷贝，行表表示不变。
- checkpoint reload-evict（lib/duck_serve.ml）：
  deferred checkpoint 在 4x 尾界/持续 idle 时
  改重载已 ack 文件状态换入（plain main、无
  attach、内存干净才走；失败回退 snapshot），
  snapshot 重写推迟到 16x 尾界；evict 标记防
  同一尾反复触发。代价明记：journal 尾（崩溃
  replay 量与 overlay 驻留）界由 4x 放宽到
  16x 阈值，16x 时 snapshot 仍在写锁内跑；
  batch/import 路径 in-ack checkpoint 节奏不变
  （phase225 RSS 界不变）。重载后 FTS 下一次
  搜索付一次 keyed 同步校验。

逐项对比读数（中位数，合成数据，同机；
本机 fsync 当日抖动大，报多轮范围）：
- 混合 4 读 x200 + 2 写 x50：写者 max
  569-635 -> 39-84ms，wall 2725-3616 ->
  1508-1997ms；读者 p50 0.29-0.43ms、p95
  29-44ms、max 39-82ms——p95 仍约一批 fsync
  残差（读者在 commit 期间到达仍排队），未攻
  下。sqlite WAL FULL 同形读者 p50
  0.052-0.089、p95 0.19-0.25、max 1.5-1.9ms，
  本项仍落后；sqlite 写者 max 1254-1359ms
  （一写者被饿），duck 写者分布已反超。
- 并发写 8x50：1200 写 commits 156-165 次
  （批均值约 7.3-7.7，任期缩短未伤批大小），
  wall 随 fsync 抖动与基线区间重叠，不声称
  本项再改善。
- FTS 短语 limit100：manager 7.0-7.5 ->
  4.4-4.5ms，term 6.0 -> 2.8ms，embedded
  repeat 短语 8.7 -> 4.5、AND/OR/prefix
  8.5/9.9/7.9 -> 4.4/4.4/3.9ms，daemon
  fts_search x20 290 -> 101-134ms（约 5.0-6.7ms/次，
  仍高于 embedded 4.5ms）；每查询分配短语
  157 万 -> 31 万 minor words、major 8.5 万
  -> 约 91。sqlite 同机 FTS5 短语 25.3、term
  19.4、AND 24.2、OR 23.3、prefix 20.8ms，
  本项继续反超且差距拉大。
- embedded FTS 首次（sidecar 在场、新
  manager）：457-498 -> 约 251-271ms 中位（
  phase251 形首调 491 -> 330ms）；sqlite 冷
  连接首查短语 26.0ms，本项仍大幅落后。
- materialized update_by_key x100：103-123
  -> 63-82ms，分配 1103 万 -> 336 万 words；
  sqlite 同形 UPDATE x100 单事务 40.5ms
  （无 fsync 口径），duck 仍落后且仍 O(n)；
  sqlite autocommit FULL x20 为 768ms（每写
  fsync 口径不同，不作超越声称）。
- checkpoint：snapshot 本身 156-291ms 未变
  （16x 界触发时仍挡写）；4x 界/idle 动作改
  reload-evict 后尾 92KiB-1.1MiB 挡写约
  3-31ms。压力形（阈值 16KiB）顺序写 max
  仍见约 77-79ms（fsync 尖峰主导），
  commit_stats checkpoints 已计数 evict 动作。
  sqlite wal_checkpoint(TRUNCATE) 约 26-30ms
  （约 4MB WAL、每轮首次），且真压实文件；
  duck reload-evict 不压实、尾界放宽，如上
  代价，不声称本项超越。
- daemon FTS 后 VmHWM 约 220MB 级未降
  （221088 -> 219580KiB，峰值由索引驻留 +
  同步峰值决定，scratch 复用只降每查询分配
  与 major heap churn）；小 fixture idle 预算
  门照常钉死。

仍落后项（不掩盖）：混合读 p95/max 仍落后
sqlite WAL（读者排批 commit fsync，snapshot
代次读未做）；embedded FTS 首次约 251-330ms
远高于 sqlite 冷查 26ms；daemon FTS 约
5.0-6.7ms/次高于 embedded 4.5ms；daemon FTS 后
RSS 220MB 级；大 journal reload 百毫秒级
（phase251 形 churn reload 约 437ms，sqlite
reopen+count 约 0.87ms 不同口径不声称超越，
journal replay 批量 apply 未攻）；materialized
单键仍 O(n)；checkpoint snapshot 在 16x 界
仍挡写 156-291ms、尾界放宽 4 倍为本阶段
明记代价；单写 fsync 界与 sqlite FULL 同级、
弱耐久 NORMAL 口径远快于 duck。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux）；真断电耐久
未验（kill-9 存活 phase252 已钉死，本阶段
未改 ack 前 fsync 语义）；geopoly 实验性无
oracle；全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不支持；
不声称 lion 合并门槛满足，不声称全面超越
sqlite——混合写者长尾、FTS 查询与 daemon
FTS、materialized 常数、checkpoint 挡写
本阶段大幅缩小或反超，混合读、embedded
首次、reload、daemon RSS、materialized
O(n) 仍落后，如上逐项。

验证：新增 test_duck_phase253（FTS 交错形状
复用精确性/snippet marks/NEAR/NOT、embedded
新 manager 与 repeat、materialized 两端拼接
与顺序、daemon FTS、混合读写全 ack 与写者
max 界、并发写批均值、checkpoint 压力
x1200 全 ack 且动作计数与持久、小 fixture
RSS 预算门、PIE 钉死）41/41 ok。全量
test_duck_* 236 个可执行文件亲跑
（OPENCODE_DUCK_DAEMON=off 口径）13587
ok/0 fail，全绿（13546 + 41）。TMPDIR 钉
.tmp253 并清理。

## 第二百五十四阶段（2026-12-27，攻 phase253 落后项：daemon 代次快照读、DUCKFTS6 紧凑 sidecar 与信任快路径/懒 postings、materialized 去物化、journal replay keyed 合并，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase253 后仍落后项中可安全
落地的四件，逐项同口径亲测（合成 20000 行
phase251-253 形、id 索引、body FTS；sqlite 同机
python sqlite3 3.45.1、WAL、synchronous=FULL
口径与 duck 同为 ack 前落盘），耐久语义不降
（ack 前 fsync 不变，kill-9 存活测试钉死），
落后如实列，不冒充全面超越。

定层读数（改前本机亲测）：混合读者 p95
19-36ms、max 78-116ms（排批 commit fsync；
sqlite WAL FULL 读者 p50 0.076-0.089、p95
0.27-0.28、max 约 1.0-1.1ms）；embedded FTS
首次约 252ms，其中 sidecar Marshal 图约
90ms/36MB major heap、select_all 约 22-28ms、
逐行 digest 约 31ms、index_of_saved 哈希
物化其余；materialized 单键 x100 约 65-79ms
而 lazy 同形仅约 0.7ms；churn reload（8000
子 op）约 100ms，delete 半程约 45ms（逐个
keyed prepare/维护 + grouped overlay 首探
全量解码 refs）；daemon FTS 后 VmHWM 约
82MB（本机当日口径，非 phase253 文档的
220MB 级）。

本阶段修复：
- daemon 代次快照读（lib/duck_serve.ml +
  lib/duck_db.ml refresh_snapshot_classified）：
  plain main 的点读（kv_get/kv_scan/row_get/
  row_get_many/row_exists_many/lookup_many/
  list_key_hashes/stats/lease_get/claim_get）
  不再排 rw 写锁，改读缓存的已 ack 文件代次：
  journal append 落在快照尾后不改已载代次
  指向的字节，torn 尾帧按崩溃恢复口径丢弃，
  完整帧在 fsync 途中可见（与 WAL commit 帧
  对新读者可见同口径）；代次以增量 replay
  新增帧推进（整帧原子、持代次 db 锁），
  ack 后读己之写由推进保证；checkpoint
  rename 在读途中发生则 inode 变化、结果
  丢弃重试（有界后回退加锁路径）。sealed
  main、qualified/attached、FTS（manager
  同步键于活 db）、list 流、batch 帧、事务
  会话保持原加锁路径；事务未提交写对快照
  读者不可见、commit 后可见，测试钉死。
- DUCKFTS6 紧凑 sidecar（lib/duck_fts.ml）：
  Marshal 图改二进制编码（doc 槽位含 ord、
  key 16 字节原始 digest、postings 按 did
  varint + 位置 delta、每 token 条目字节长），
  sidecar 4.64MB -> 约 2.27MB；目录先行、
  条目懒解码（短语查询只解两个 token，
  prefix 扫目录、命中才解，mutation sync/
  persist 前全量物化，stats terms 计目录）；
  信任快路径：sidecar 带源文件 stat，仅当
  同步时 db 值可证等于文件字节（mutation
  stamp 全零 + db_file_stat 一致）才记录，
  后续进程文件 stat 仍一致且 db 同样可证
  时，解码索引直接 exact、doc 行按 ord
  一次流式 fold 填充，跳过 select_all +
  逐行 digest + 指纹校验；任一存疑回退
  指纹路径（且改为从解码索引 diff 同步，
  不再从空重建）。旧 magic sidecar 忽略
  重建，phase202-208/215 magic 断言同步
  DUCKFTS6、降级形改 DUCKFTS5。
- materialized 去物化（lib/duck_db.ml）：
  keyed batch 前若物化行可证恰为基快照行
  （evict_tables 同条件：base_layout 在当前
  基文件、段行数和等于逻辑行数、overlay
  空、无 pending journal），表回 lazy
  overlay 形再 prepare，单键更新/删除由
  O(前缀) 拼接变 O(1) overlay + 索引探针；
  表 index cache 同步丢弃防 Live_row 身份
  残留。不可证形（insert 折叠前缀、pending
  journal）保持拼接路径。代价明记：select_
  all 后紧跟 keyed 写会去物化，再 select_all
  重新物化，交替形付重复物化。
- journal replay keyed 合并（lib/duck_db.ml）：
  'A' 批帧内连续同表同列 'B'/'E' 子 op 合并
  为一次 keyed batch replay（prepare 探针、
  cache 维护、stable-id 批删各跑一次），
  异 op/异表/同 key 重复出现先 flush（同
  key 连更三次顺序语义测试钉死）；replay
  首个 insert 起增量维护 grouped overlay
  cache，首探不再全量解码 refs。解码校验
  与错误消息与逐个 replay 一致，帧校验和
  仍先于任何子 op 应用。

逐项对比读数（中位数，合成数据，同机；
本机 fsync 当日抖动大，报多轮范围）：
- 混合 4 读 x200 + 2 写 x50：读者 p50
  0.04-0.13 -> 0.19-0.29ms（stat+代次推进
  +锁，略高于旧无争用读与 sqlite
  0.076-0.089），p95 19-36 -> 0.9-2.5ms，
  max 78-116 -> 4.3-22.2ms；sqlite WAL FULL
  p95 0.27-0.28、max 约 1.0-1.1ms，本项
  大幅缩小但仍落后。写者分布随 fsync
  抖动，sqlite 写者 max 846-1255ms（饿死
  一写者）duck 仍反超。
- embedded FTS 首次（sidecar 在场、新
  manager）：约 252 -> 43-79ms；sqlite 冷
  连接首查短语 26.5ms，本项仍落后约
  2-3 倍（原约 10 倍）。repeat 短语约
  4.1-5.0ms，sqlite 热查 25.6ms，继续反超。
  daemon fts_search x20 约 88-99ms（约
  4.4-5.0ms/次，与 embedded repeat 同级）；
  daemon FTS 后 VmHWM：FTS 先行形约 82MB
  -> 约 32MB（懒 postings + 无 Marshal 图
  驻留），先写后 FTS 形（sync diff + 快照
  代次缓存同驻）约 75-77MB，测试门 96MiB。
- materialized update_by_key x100：65-79
  -> 约 0.61-0.70ms；sqlite 同形 UPDATE
  x100 单事务（rollback 口径、无 fsync）
  0.58ms，同级。仍 O(n) 的不可证形如上
  明记。
- churn reload（8000 子 op、约 1.05MB
  journal 尾）：约 100 -> 约 68ms；sqlite
  reopen+count 0.88ms 不同口径（WAL 已
  checkpoint 形）不声称超越，大 journal
  reload 仍百毫秒以下但远高于 sqlite。
- checkpoint：snapshot 本身与 16x 界挡写
  未攻（156-291ms 口径不变，尾界放宽
  代价同 phase253）；压力形顺序写 max
  当日约 81-188ms（fsync 尖峰主导）。
  sqlite wal_checkpoint(TRUNCATE) 约
  26-30ms 且真压实，不声称本项超越。

仍落后项（不掩盖）：混合读 p50/p95/max
仍落后 sqlite WAL（代次推进与锁常数，
list 流/FTS/qualified 读仍排写锁）；
embedded FTS 首次 43-79ms 仍高于 sqlite
冷查 26.5ms；daemon FTS 后 RSS 约 32-77MB（口径如上）
仍高于 sqlite 进程；大 journal reload
约 68ms 仍远高于 sqlite reopen；
materialized 不可证形仍 O(n)、交替
select/keyed 形重复物化；checkpoint
snapshot 在 16x 界仍挡写、尾界放宽 4 倍；
单写 fsync 界与 sqlite FULL 同级、弱
耐久 NORMAL 口径远快于 duck。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux）；真断电耐久
未验（kill-9 存活本阶段测试钉死，ack 前
fsync 语义未改）；sealed main 快照读未做
（保持加锁路径，现有 sealed 测试覆盖）；
geopoly 实验性无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享同一库
文件不支持；不声称 lion 合并门槛满足，
不声称全面超越 sqlite——混合读长尾、
embedded 首次、daemon RSS、materialized
常数、churn reload 本阶段大幅缩小或反超，
混合读常数、embedded 首次、reload、
checkpoint 挡写仍落后，如上逐项。

验证：新增 test_duck_phase254 51/51 ok
（DUCKFTS6 magic/紧凑界、信任命中与文件
变更失效、懒 postings stats/prefix/NEAR、
materialized 去物化与顺序/持久、churn
replay 计数与同 key 连更、代次 refresh/
rename 拒绝、daemon 读己之写/事务隔离/
混合读者 p95 界/kill-9 存活、checkpoint
压力、daemon FTS RSS 与小 fixture 预算门、
PIE 钉死）。语义变更同步旧断言：phase181
外来读由阻塞改快照答 pre-txn 态、commit
后可见；phase152 replay 分配界 6.0 ->
6.6MB（保留增量 grouped overlay 索引约
0.3MB，实测 6.30MB）。全量 test_duck_*
237 个可执行文件亲跑（OPENCODE_DUCK_
DAEMON=off 口径）13638 ok/0 fail，全绿
（13587 + 51）。TMPDIR 钉 .tmp254 并清理。

## 第二百五十五阶段（2026-12-27，攻 phase254 落后项：FTS 懒 docs/行与排序目录、daemon 快照读池、journal 窗口重放、lane64 进 C、后台 checkpoint，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase254 后仍落后项中可安全
落地的五件，逐项同口径亲测（合成 20000 行
phase251-254 形、id 索引、body FTS；sqlite 同机
python sqlite3 3.45.1、WAL、synchronous=FULL
口径与 duck 同为 ack 前落盘），耐久语义不降
（ack 前 fsync 不变，kill-9 存活测试钉死），
落后如实列，不冒充全面超越。

定层读数（改前本机亲测）：embedded FTS 首次
约 67-71ms（load 仅 0.25ms；sidecar 读+MD5
约 8-10ms、docs 解码建 hash 约 9ms、目录建
hash 约 9ms、trust 全表 fold 填行约 10ms、
postings 解码+evaluate 约 11-15ms、winner 行
已在 doc 内；sqlite 冷连接首查 26.6ms）；
混合读者 4 读无写者 p50 0.22-0.31ms（单读者
0.053ms，串行化在单代次锁）、混合 p95
0.83-3.94ms（sqlite 进程内 p50 0.015、p95
0.030ms，非 IPC 口径）；churn reload 约
67-71ms（insert 半程约 30ms、delete 约
46ms、update 约 54ms，逐子 op lseek+read+
alloc 为主因）；daemon FTS 后 VmHWM 约
75MB（先写后 FTS 形）；checkpoint snapshot
在 16x 界仍持写锁 156-291ms（phase253 口径）。

本阶段修复：
- FTS 懒 docs/行与排序目录（lib/duck_fts.ml）：
  sidecar 解码不再建 docs hash（docs_by_id 为
  准，key map 首个 mutation sync 才建，dup key
  以开放寻址 hash 集拒绝）、doc 行保持占位
  （trust 只校验 ord 置换，winner 行按 ord 跳扫
  取回并缓存于 doc，snippet/highlight 同路）；
  编码器 token 排序输出，解码目录为切片数组
  二分查找（不分配 token 串、不建 hash），
  预-255 未排序目录回退 hash 形、布局与 magic
  不变；sidecar 校验改 lane64 字段（旧 MD5
  字段仍验，两者皆无钥一致性校验、非信任根）；
  非 trust 形改单趟流式 sync（fold 一次算 key/
  指纹/diff，只保留新增行，旧形全量 keyed 行
  驻留为 daemon 先写后 FTS 的 RSS 峰）。
  新增 Duck_db.rows_at_ordinals_classified
  （段整读+lane64 校验+行框跳扫，overlay
  replacement 形走原流式扫描全格校验）。
- daemon 快照读池（lib/duck_serve.ml）：代次
  池上限 4（OPENCODE_DUCK_SNAP_POOL 可调），
  读者 try-lock 选空闲代次、全忙才扩池，单
  读者只驻留一代；FTS op 前修剪空闲代次防
  FTS 峰叠加；refresh 收预读 stat，单读两次
  stat。语义逐代次同 phase254（读己之写、
  rename 丢弃重试、事务隔离）。
- journal 窗口重放（lib/duck_db.ml）：batch 帧
  子 op 经 64KiB 窗口原地解码（cursor limit
  界），不再逐子 op lseek+read+String.sub；
  超窗子 op 走原整读。帧校验和仍先于任何子
  op 应用，结构检查与错误消息不变。
- lane64 进 C（lib/duck_stubs.c）：帧校验和与
  流式 feed 的整字循环走 C stub，逐字节等价
  （测试以 OCaml 参考实现逐长钉死）；段校验、
  journal 校验、sidecar 校验同受益。
- 后台 checkpoint（lib/duck_serve.ml）：16x 界
  snapshot 不再持写锁——干净代次捕获已 ack
  文件前缀 (inode, base_len)，锁外序列化到
  temp（写者继续 append），锁内只做尾帧拷贝
  + temp fsync + rename + 目录 fsync + reload。
  已 ack 帧或在捕获前缀内、或在锁内拷贝的尾
  中，崩溃在 rename 前保旧文件、后保
  snapshot+尾。sealed/attached/dirty/任一失败
  回退原锁内 snapshot（OPENCODE_DUCK_BG_
  CHECKPOINT=off 可关）。batch/import 的 ack
  内 checkpoint 节奏不变。

逐项对比读数（中位数，合成数据，同机；
fsync 当日抖动大，报多轮范围）：
- embedded FTS 首次（sidecar 在场、新
  manager）：约 67 -> 约 35-42ms；sqlite 冷
  连接首查短语 26.6ms，本项仍落后约 1.4 倍
  （原约 2.6 倍）。repeat 短语约 4.0-4.2ms，
  sqlite 热查 25.6ms，继续反超。daemon
  fts_search x20 约 88-97ms（约 4.4-4.9ms/次）；
  daemon FTS 后 VmHWM（先写后 FTS 形）约
  75 -> 约 65-67MB，仍高于 sqlite 进程。
- 混合 4 读 x200 + 2 写 x50：读者 p50
  0.19-0.25 -> 0.14-0.21ms，p95 0.83-3.94 ->
  0.69-2.47ms，max 偶有 GC/fsync 尖峰至
  约 50ms；sqlite WAL FULL 进程内读者 p50
  0.015、p95 0.030、max 0.17-3.0ms——duck 经
  daemon socket IPC、sqlite 为进程内调用，
  口径不同，本项仍落后。写者分布随 fsync
  抖动，sqlite 写者 max 745-1555ms（饿死一
  写者）duck 仍反超。
- churn reload（8000 子 op、约 1.05MB
  journal 尾）：约 68-71 -> 约 26ms；insert
  4000 reload 约 30 -> 约 8.6ms，delete 4000
  约 46 -> 约 27ms，update 4000 约 54 ->
  约 31ms。sqlite reopen+count 0.33-0.88ms
  不同口径（WAL 已 checkpoint 形）不声称
  超越，大 journal reload 仍远高于 sqlite。
- checkpoint：16x 界 snapshot 序列化移出写
  锁，锁内只剩尾拷贝+fsync+rename+reload。
  并发压测（threshold 16KiB、4 写者 x200、
  1KB body 反复跨 16x 界）：后台形 wall 约
  7.5s、写者 p95 约 84ms、max 约 122ms、
  checkpoint 锁内累计约 264ms；同形关后台
  （锁内 snapshot）wall 约 25.2s、p95 约
  599ms、max 约 3556ms、锁内累计约 2663ms。
  sqlite wal_checkpoint(TRUNCATE) 空尾约
  0.02ms 且真压实，不声称本项超越。
- materialized update_by_key x100 约
  0.70ms，与 sqlite 同形单事务 0.58ms 同级
  （phase254 口径不变）。

仍落后项（不掩盖）：混合读 p50/p95 仍落后
sqlite WAL 进程内口径（IPC + OCaml 运行时
串行化，list 流/FTS/qualified 读仍排写锁）；
embedded FTS 首次约 35-42ms 仍高于 sqlite
冷查 26.6ms；daemon FTS 后 RSS 约 65-67MB
仍高于 sqlite 进程；大 journal reload 约
26ms 仍远高于 sqlite reopen；checkpoint
尾界仍为 16x（后台化只移锁、不收尾界），
swap 锁内 fsync 仍挡写数毫秒级；单写 fsync
界与 sqlite FULL 同级、弱耐久 NORMAL 口径
远快于 duck。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux，lane64 C stub 为
可移植 C99 形但未在 Win/mac 编译验证）；
真断电耐久未验（kill-9 存活本阶段测试钉死，
ack 前 fsync 语义未改）；sealed main 快照读
与后台 checkpoint 未做（保持加锁/锁内路径，
现有 sealed 测试覆盖）；geopoly 实验性无
oracle；全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不支持；
不声称 lion 合并门槛满足，不声称全面超越
sqlite——embedded 首次、churn reload、混合
读长尾、daemon RSS 本阶段大幅缩小，
embedded 首次、混合读常数、reload、
checkpoint 尾界仍落后，如上逐项。

验证：新增 test_duck_phase255 53/53 ok（lane64
等价、rows_at_ordinals 三形、懒行 winner/
snippet/highlight、预-255 未排序目录+MD5
header sidecar、损坏 sidecar 重建、流式 sync
增删、窗口重放含超窗子 op、读池混合与读己
之写、后台 checkpoint 并发压测与 kill-9）。
全量 test_duck_* 238 个可执行文件亲跑
（OPENCODE_DUCK_DAEMON=off 口径）13691 ok/
0 fail，全绿（13638 + 53）。TMPDIR 钉
.tmp255 并清理。

## 第二百五十六阶段（2026-12-27，lion 排序主攻 daemon FTS 后 RSS：FTS helper 进程隔离；embedded 首次/混合/reload 守成小修，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；lion 排序补充：daemon FTS 后 RSS
排第一攻，混合读 p95、embedded FTS 首次、
churn reload 本阶段守成——混合读为 daemon
IPC 地板、embedded 首次只付一次、reload
为冷启动必经但有界，不为其大动架构。
逐项同口径亲测（合成 20000 行 phase251-255
形、id 索引、body FTS；sqlite 同机 python
sqlite3 3.45.1、WAL、synchronous=FULL 口径
与 duck 同为 ack 前落盘），耐久语义不降
（ack 前 fsync 不变，kill-9 存活测试钉死），
落后如实列，不冒充全面超越。真阻塞（真实
opencode.db 本体差分、Win/mac CI）仍先于
性能，本阶段不触发 CI、不碰真实库，只在
未验证/仍落后里明记。

定层读数（改前本机亲测，机器当日抖动大，
报多轮区间）：daemon FTS 后 RSS 先量稳态
与 VmHWM 差——write-first 形（无 sidecar、
先写后首次 FTS 全量 sync/build）daemon
VmHWM 约 94.9-96.4MB 且稳态 VmRSS 与之
相等（2.5s idle 后不降），是真驻留保留
（manager 索引 docs+postings 常驻），不是
未归还页；sidecar 仅约 2.3MB，mmap 按需
fault 治不了索引构建峰，故选 helper 进程
隔离路线。embedded FTS 首次约 35-44ms
（sqlite 冷查约 30.5ms、热查约 30.2ms）；
churn reload 约 25.7-26.9ms（plain load
无尾约 0.27ms）；混合 4 读+2 写读者 p50
约 0.14-0.42ms、p95 约 0.6-1.5ms（sqlite
进程内 p50 约 0.068、p95 约 0.29ms，非
IPC 口径）；list/FTS/qualified 读仍排 rw
读锁。

本阶段修复：
- FTS helper 进程隔离（lib/duck_serve.ml、
  lib/duck_cli.ml [duck fts-serve]）：fts_
  search/bm25/snippet/highlight/stats 委托
  长驻 helper 进程（同二进制、daemon 懒
  拉起、单连接复用、idle 默认 10s 退出归还
  页，OPENCODE_DUCK_FTS_HELPER=off 可关、
  _IDLE_MS/_EXE 可调）。helper 加载 acked
  文件状态、stat 移动时 reload，与快照代次
  读同口径（acked 写读己之写；与未 ack
  写者竞态时见上一 acked 代次，WAL 形，
  原锁路径是排队等写者）。sealed 主库、
  attached schema（attach 注册表在 live db
  值）、dirty 未 ack、事务会话、batch 帧
  不委托、原路径不变；helper 拉起/连接/
  协议失败逐 op 回退进程内。helper 永不写
  db 文件（sidecar 缓存 persist 同原原子
  temp+rename，trust-stat 守跨代次竞态）。
  fts_create refresh 仍在 daemon（registry
  行 ack 保存前不在文件里），大表 create
  仍进程内构建一次，明记。daemon idle
  VmHWM 因委托代码增长约 0.1MB、屡贴
  4864KiB 旧预算线（亲测 4628-5112KiB
  抖动），重复预算断言上调至 5248KiB：
  以 idle 约 +0.1-0.25MB 换 FTS 峰约 -89MB，
  明记不掩盖。FTS 读排写锁
  由此解除（委托形）；qualified/attached
  读未攻（attach 状态在 live db 值），
  保持锁路径。
- embedded 首次守成小修：winner 填行跳段
  （rows_at_ordinals 无目标行 segment 不读
  不校验，与按偏移 index fetch 同口径，
  overlay 形仍全格校验；early100 约
  0.30ms、spread100 约 2.5-2.6ms）；lazy
  entries 解码免 cons doc.terms（materialize
  时由 postings 重建，损坏 sidecar 丢弃时
  同样重建）、一列/一二位置形免 List.rev、
  sidecar 解码 hashtable 起小、doc key hex
  查表、目录切片比较进 C memcmp
  （String.compare 等价钉死，可移植 C99）、
  scratch 池上限 8 -> 2。
- reload 守成小修：journal buffered tail 与
  snapshot refresh 中连续 keyed 'B'/'E' 单
  帧跨帧合并、连续 'D' 全行删除同表合并
  （一次 materialize + 多重集单趟过滤，重复
  行/缺行语义钉死）、单帧切片原地校验解码
  免 payload 拷贝。每帧校验先于入 run，
  flush 点与计数口径不变。
- daemon 快照读扩面：fts_list 与 row_list
  （8192 行门内）走代次快照读，门外回退
  锁路径原样。

逐项对比读数（中位数多轮区间，合成数据，
同机；抖动大）：
- daemon FTS 后 RSS（write-first 形）：
  helper 关 daemon VmHWM=稳态 VmRSS 约
  94.9-96.4MB（真驻留）；helper 开 daemon
  VmHWM 约 6.9-7.1MB、稳态 VmRSS 约
  7.0MB，helper 进程 VmRSS 约 95.2MB
  （FTS 突发期进程树合计约 102MB，诚实
  高于进程内形；idle 退出后稳态只剩
  daemon 约 7MB）。混合后 FTS 形 daemon
  VmHWM 约 27.6 -> 约 11.7-12.6MB。
  sqlite 对照：python sqlite3 进程 VmHWM
  约 23.9MB（进程内 FTS5、无索引构建峰，
  不同口径）；daemon 单独已低于该口径，
  突发期进程树仍远高于。首次全量 build
  约 2.1-2.2s 两形同级，x20 repeat 约
  130-167ms 两形同级，委托不劣化 FTS
  延迟量级。
- embedded FTS 首次：约 35-44 -> 约
  30.0-32.0ms；sqlite 冷查约 30.5ms——
  追至噪声内同级，不声称反超（只付一次，
  守成口径）。repeat 约 3.9-4.1ms，sqlite
  热查约 30.2ms，继续反超。
- churn reload（8000 子 op）：约 25.7-26.9
  -> 约 25.6-26.4ms，基本未动——删除合并
  省下的扫表被一次 materialize 全表解码
  主导（冷启动必经但有界，守成口径）。
  sqlite reopen+count 约 0.31ms 不同口径，
  大 journal reload 仍远高于 sqlite。
- 混合 4 读（1/4 为 small 表 row_list 快照
  读）+2 写：读者 p50 约 0.12-0.17ms、p95
  约 17-42ms（list 读 IPC/GC 调度长尾，
  apply 本身 <2ms；daemon IPC 地板口径）。
  sqlite 进程内 p50 约 0.068、p95 约
  0.29ms，口径不同，本项仍落后。

仍落后项（不掩盖）：FTS 突发期进程树 RSS
约 102MB 仍远高于 sqlite 进程，helper
索引本身 95MB 真驻留未缩小（隔离只搬家
+ idle 归还）；fts_create 大表 refresh 仍
进程内构建峰；embedded 首次仅同级未反超；
churn reload 约 26ms 仍远高于 sqlite
reopen；混合读 IPC 常数与 list 长尾仍落后；
qualified/attached 读仍排锁；checkpoint
尾界 16x 不变；单写 fsync 界与 sqlite
FULL 同级、弱耐久 NORMAL 口径远快于 duck。
真阻塞仍在：真实 opencode.db 本体差分、
Win/mac CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux，helper 进程拉起
与切片比较 C stub 未在 Win/mac 验证）；
真断电耐久未验（kill-9 存活本阶段测试钉
死，ack 前 fsync 语义未改）；sealed main
FTS 不委托、快照读与后台 checkpoint 未做；
geopoly 实验性无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享同一库
文件不支持；不声称 lion 合并门槛满足，不声称全面超越
sqlite——daemon RSS 稳态/峰值已隔离降至
约 7MB、embedded 首次追至同级，进程树
突发 RSS、reload、混合长尾、qualified
排锁仍落后，如上逐项。

验证：新增 test_duck_phase256 43/43 ok
（切片比较等价、rows_at_ordinals 跳段形、
FTS 首次/repeat/懒 terms 增删、churn/dup
行/keyed 重放、daemon 快照 row_list/
fts_list/门外回退/混合/kill-9、RSS
write-first helper 关/开对照与 idle 退出）。
全量 test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。TMPDIR
钉 .tmp256 并清理。

## 第二百五十七阶段（2026-12-27，lion 排序攻 helper 索引本身缩小与 fts_create 峰；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；lion 排序：真阻塞（真实
opencode.db 本体差分、Win/mac CI 实跑）
先于性能，daemon FTS RSS 次之，其余守成。
本阶段不触发 CI、不碰真实库。现状头
f8ded8c（phase256）全量 13734 ok/0 fail；
仍落后：FTS 突发期进程树 RSS 约 102MB
（helper 索引 95MB 未缩小）、fts_create
大表 refresh 进程内峰、reload 约 26ms、
混合 IPC 长尾、qualified/attached 排锁。
本阶段攻 helper 索引本身缩小与
fts_create 峰，其余守成，逐项亲测对比
sqlite（WAL + synchronous=FULL 同耐久
口径，合成 20000 行 phase251-256 形、
id 索引、body FTS），耐久不降（ack 前
fsync 不改，kill-9 存活测试钉死），落后
如实列，不冒充全面超越。

定层读数（改前本机亲测）：helper
write-first 形 VmRSS 约 95.4MB、daemon
VmHWM 约 7.0MB、进程树约 102MB；helper
关时 daemon VmHWM=稳态 VmRSS 约 94.1MB。
探针（同形、drop rows + GC bump 口径）
live 约 58.7MB、heap 约 83.8MB：postings
条目 (key, did, (col, positions) list)
三元组约 20 词/条是最大头，doc terms
list + 每 doc 一份 token 字符串约 8.8MB，
doc row 常驻约 7.2MB；compact 后 RSS
约 59MB，证明峰后未归还页也是大头。
sqlite 同机亲测（python sqlite3、WAL、
synchronous=FULL）：20000 行插入+提交
约 126ms，FTS5 create+rebuild 约 57ms，
phrase 查询中位约 25.4ms，进程 VmHWM
约 23.5MB（进程内 FTS5、无索引构建峰，
不同口径）。

本阶段修复：
- flat postings（lib/duck_fts.ml）：每
  token 一条可增长 int 缓冲，条目背靠背
  [did; entry_len; col; npos; pos...]，
  只含 token 出现的列、位置升序、条目
  插入序（最旧在前）。旧三元组约 20
  词/条降至裸 int 约 6 词/条。doc key
  不再逐条存（sidecar 本就不编码它，
  docs_by_id 可恢复；损坏 sidecar 的
  orphan did 无 key，评估/persist/删除
  本就只认 did）。sidecar 布局与字节
  不变（encode 顺序仍最旧在前）；容量
  倍增、删除/persist 后超 2 倍 live 时
  trim。phrase rest 改 (buffer, offset)
  scratch 对，prefix 合并仍造合并条目；
  加权 tf 累积序（列段序、位置升序）
  不变。
- doc terms 改 interned token 字符串
  数组（1 词/term、全 doc 共享一份
  token 字符串），rebuild_terms 两趟
  计数+游标填数组，不再 cons term list。
- daemon/helper manager 不保留 doc row
  （drop_doc_rows）：winner 行按 ordinal
  取（rows_lazy 路径）；embedded manager
  保留 row，repeat 不付 ordinal 取行。
- streaming sync 直加：fold 中即索引
  新增 doc，不再保留全部 added_rows
  到 fold 结束（全量 build 形曾在生长
  中的索引之上再压 20000 行）；删除仍
  在 fold 后 materialize 再应用。fold
  出错留部分新增 + 陈旧 fingerprint，
  ensure 不记 sync，下次调用先 re-diff
  自愈再服务（与旧形 fold 中 ord/row
  已变同一自愈口径）。
- fts_create refresh 委托（lib/
  duck_serve.ml、lib/duck_cli.ml）：
  普通写路径先保存 registry（同一
  ack 前 fsync commit，只是排在 refresh
  之前），再委托 helper 做 refresh
  build/persist（新 fts_refresh arm）；
  helper 拒绝/失败回退进程内 refresh；
  changed 的 create refresh 出错时删
  registry 行 + 二次 commit 回滚，ack
  全有全无口径不变。事务/batch/idem
  帧内 fts_create 仍进程内 build
  （registry 行非 acked 文件态）。
- helper compact-after-build：帧回复后
  heap 涨过上次 compact 尺寸 1.25 倍
  +2MB 时 Gc.compact + malloc_trim，
  突发 RSS 跟 live 索引走、不跟构建峰
  走；代价是下一帧付一次 compact
  （同形约 40-70ms）。daemon 进程内
  refresh 后置 compact_pending，loop
  头归还。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；抖动大）：
- helper 索引 live 约 58.7 -> 约
  24.6MB、heap 峰约 83.8 -> 约 47.9MB
  （探针口径）；write-first 突发 helper
  VmRSS 约 95.4 -> 首次后约 32.8MB、
  ryw 后约 37.3MB，daemon VmHWM 约
  7.0MB，进程树突发约 44MB（phase256
  约 102MB）。sqlite 进程 VmHWM 约
  23.5MB 不同口径，进程树仍高于它。
  helper 关时 daemon VmHWM 约 94.1 ->
  约 55.7-57.7MB（进程内 build 峰本身
  缩小）。x20 repeat helper 约
  51-57ms、进程内约 47-49ms，两形
  同级（compact 在首帧后、sleep 窗口
  内付掉，不再压 repeat）。
- fts_create 大表：委托形 daemon
  VmHWM 约 5.4MB（create 本身不进
  daemon 堆）、helper VmRSS 约
  37.2MB、create 约 1.89s；helper 关
  进程内形 daemon VmHWM 约 52.8MB、
  create 约 3.68s。sqlite FTS5
  create+rebuild 约 57ms 仍远快于
  duck 全量 build（约 1.7-1.9s 首查/
  create 形），此项仍落后。
- embedded FTS 首次约 31 -> 约
  18.6-19.4ms，repeat 约 4.4 -> 约
  1.7-1.9ms；sqlite phrase 约
  25.4ms——首次与 repeat 均反超该
  口径。
- churn reload 约 24-26ms 基本未动
  （守成）；sqlite reopen 不同口径
  仍远低。混合 IPC 长尾本阶段未攻
  （phase256 口径 p95 约 17-42ms，
  仍落后 sqlite 进程内约 0.29ms）。

仍落后项（不掩盖）：FTS 突发期进程树
RSS 约 44MB 仍高于 sqlite 进程约
23.5MB 口径（helper 索引已缩小但未
打平，daemon+helper 双进程常驻开销
在）；fts_create/首查全量 build 约
1.7-1.9s 仍远慢于 sqlite FTS5
rebuild 约 57ms；churn reload 约
24-26ms 仍远高于 sqlite reopen；混合
读 IPC 常数与 list 长尾仍落后；
qualified/attached 读仍排锁；事务/
batch/idem 内 fts_create 仍进程内
build 峰；checkpoint 尾界 16x 不变；
单写 fsync 界与 sqlite FULL 同级、
弱耐久 NORMAL 口径远快于 duck。
真阻塞仍在：真实 opencode.db 本体
差分、Win/mac CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，helper 进程拉起与 fts_create
委托未在 Win/mac 验证）；真断电耐久
未验（kill-9 存活本阶段测试钉死，
ack 前 fsync 语义未改，registry 保存
排在 refresh 之前不降耐久）；sealed
main FTS 不委托、attached 不委托；
geopoly 实验性无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称
lion 合并门槛满足，不声称全面超越
sqlite——helper 索引 live 与 embedded
FTS 延迟已反超/缩小，进程树突发 RSS、
reload、混合长尾、qualified 排锁仍
落后，如上逐项。

验证：新增 test_duck_phase257（flat
语义多列/phrase/prefix/NEAR/列过滤/
重复 doc/churn、sidecar 往返与损坏
重建、embedded 首次/repeat、reload
守成、fts_create 委托/helper 关/事务
内/kill-9、RSS write-first helper
关/开对照与 idle 退出）。全量
test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp257 并清理。

## 第二百五十八阶段（2026-12-27，攻 build 速度与进程树 RSS；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase257 后仍落后项中
fts_create/首查全量 build 约 1.7-1.9s
（sqlite FTS5 rebuild 约 57ms 当日口径）
与突发进程树约 44MB，其余守成，逐项亲测
对比 sqlite（WAL + synchronous=FULL 同耐久
口径，合成 20000 行 phase251-257 形、
id 索引、body FTS），耐久不降（ack 前
fsync 不改，kill-9 存活测试钉死），落后
如实列，不冒充全面超越。不触发 CI、
不碰真实库。

定层读数（改前本机亲测，探针分段）：
tokenize 全量约 1025ms，占 sync build
约 1327ms（宿主 GC）/1654ms（daemon
bumped GC 32k/20）约四分之三——每字符
跑 dropped-mark 线性扫（25 项）、token
范围二分、fold 二分三张表加一次 UTF-8
decode tuple。sqlite 同机亲测（python
sqlite3 3.45.1、WAL、synchronous=FULL，
本机当日 fsync 抖动大，多轮区间）：
20000 行插入+提交约 176-249ms，FTS5
create+rebuild+提交约 105-173ms，phrase
查询中位约 25-30ms，单写 ack 约
14-38ms，point 约 0.005ms，reopen+count
约 0.67-0.80ms，进程 VmHWM 约
23.7-26.1MB（进程内 FTS5、无索引构建
峰，不同口径）。

本阶段修复：
- ASCII run tokenizer 快路径（lib/
  duck_fts.ml tokenize_u61_gen、lib/
  duck_tokenizer.ml ASCII 守卫）：plain
  选项（默认 categories、无 tokenchars/
  separators override，即裸 unicode61/
  porter 注册形）下 ASCII alnum run 与
  separator run 整段处理——cp<128 时通用
  路径恰归约为此（marks 起于 0x300、
  token 字符恰 [0-9A-Za-z]、各 rd fold
  恰 A-Z+32、非 CJK），span 与发射序
  不变，测试以强制通用路径的 override
  形逐字对照 span。tokenizer 表函数加
  ASCII 守卫（分类/fold/mark 范围），
  override/categories 形同样受益于守卫
  但不走 run 路径。tokenize_with 改
  emit 回调收集裸 token，不再造
  (token,lo,hi) tuple 加映射遍。
  tokenize 全量约 1025 -> 约 55ms。
- add_doc 单列快路径：distinct token 以
  assoc list 分组，不再每 doc 造 positions
  表加每 distinct token 一张 per-column
  表（20k build 约 22 万张小表）；entry
  布局与 doc len 与通用路径单列结果
  逐字同，多列形保留原 hashtable 路径
  与列段序。posting cell 带 p_token 作
  canonical token 字符串，删 intern 表
  （每 token 一条目加桶份额、add_doc 每
  distinct token 少一次 hash 查找）。
- build 表 presize：fresh build 按已知
  row_count 预尺寸 docs/postings 表与
  docs_by_id、streaming sync 的 seen_base，
  不再自 64 起九次 rehash。row_key_base
  改精确尺寸 Bytes 组装（digest 输入
  字节不变，key/fingerprint/sidecar
  不变）。encode：put_varint 一/二字节
  直写、entry buffer 全 token 复用、
  put_key 手工 occurrence 解析无分配、
  单列 entry 形直写；persist 改
  write_substring 免 payload 拷贝。
  sidecar 布局与字节不变。
- 进程树 RSS：posting 初始容量 16 ->
  8 词（单次出现 entry 5 词，20k 形
  多数 token 只出现于一 doc，约省
  1.3MB live），trim 阈值 2 倍 -> 5/4
  （persist encode 每 cell 都 trim，
  build 后 buffer 近精确）。rows-lazy
  索引（daemon/helper manager、sidecar
  解码 embedded）sync 后丢弃 docs hash
  （条目加桶数组，下次 mutation sync
  presize 重建）；build 形 sync（added
  过半、>1024 doc）后 doc terms 数组
  延迟到 phase256 rebuild（首个删除
  sync 经 materialize 重建，小 sync
  保留精确 terms 不逐 sync 重建）。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist（fresh
  manager，中位 3 轮）约 303-318ms；daemon
  fts_create 委托形中位约 481-506ms（含
  registry 保存、helper 拉起、
  load、build、persist），helper 关
  进程内约 749ms；write-first 首查
  全量 build helper 开/关约 437/440ms。
  phase257 同形约 1.7-1.9s，约快 3.5-4
  倍；sqlite rebuild+提交约 105-173ms
  仍快约 2-4 倍，此项仍落后，不冒充
  打平。GC 试 o=40 可再快约 80ms 但
  helper RSS 涨约 8MB，不取（RSS 同为
  本阶段目标）。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 5.1-5.4MB + helper VmRSS
  约 29.3-29.4MB，树约 34.5-34.8MB
  （phase257 约 44MB）；write-first
  helper 首次后约 28.2MB、ryw 后约
  29.4MB、daemon 约 7.2MB，树约
  36.6MB。helper 关 daemon VmHWM 约
  46.6-48.9MB（phase257 约 52.8-
  57.7MB）。sqlite 进程 VmHWM 约
  23.7-26.1MB 不同口径，进程树仍高于
  它（双进程常驻开销在），此项仍落后。
  idle 后 helper 退出、只剩 daemon。
- embedded FTS 首次约 18.6ms、repeat
  约 1.7ms；sqlite phrase 约 25-30ms，
  继续反超该口径。daemon x20 repeat
  helper 约 46-49ms、进程内约 40-46ms
  同级。写后首查 ryw（helper sync
  diff）约 190-244ms，未攻、明记。
- churn reload 约 23.5ms 基本未动
  （守成）；sqlite reopen 约 0.7ms
  不同口径仍远低。混合 4 读（1/4
  small row_list）+2 写：读者 p50
  约 0.61-0.65ms、p95 约 28-45ms，
  写者 p50 约 49-71ms、p95 约
  70-99ms（当日 fsync 慢，sqlite 单写
  ack 同日约 14-38ms）；混合长尾仍
  落后 sqlite 进程内口径，未攻。

仍落后项（不掩盖）：fts_create/首查
全量 build 约 0.44-0.51s 仍慢于 sqlite
rebuild 约 0.11-0.17s；突发进程树
RSS 约 34.5-36.6MB 仍高于 sqlite 进程
约 23.7-26.1MB 口径；写后首查 ryw
sync 约 0.2s；churn reload 约 23.5ms
仍远高于 sqlite reopen；混合读 IPC
常数与 list 长尾、写 ack 长尾仍落后；
qualified/attached 读仍排锁；事务/
batch/idem 内 fts_create 仍进程内
build 峰；checkpoint 尾界 16x 不变；
单写 fsync 界与 sqlite FULL 同级、
弱耐久 NORMAL 口径远快于 duck。
真阻塞仍在：真实 opencode.db 本体
差分、Win/mac CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，ASCII 快路径与 terms 延迟未在
Win/mac 验证）；真断电耐久未验
（kill-9 存活本阶段测试钉死，ack 前
fsync 语义未改）；sealed main FTS
不委托、attached 不委托；geopoly
实验性无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享
同一库文件不支持；不声称 lion 合并
门槛满足，不声称全面超越 sqlite——
build 约快 3.5-4 倍、进程树约降
8-10MB，build 绝对值、进程树 RSS、
reload、混合长尾、qualified 排锁
仍落后，如上逐项。

验证：新增 test_duck_phase258（ASCII
快路径 span 对通用路径逐字等、混合
CJK/mark/override、tokenize_with 对
spans 投影多 tokenizer、row_key 框架
等价、单列语义/重复 occ>=10/sidecar
往返与损坏重建、terms 延迟与 docs
hash 丢弃后 churn、embedded build/
首次/repeat、reload 守成、fts_create
委托 x3 中位/helper 关/事务内/
kill-9、RSS write-first helper 关/开
与 idle 退出、混合守成）。全量
test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp258 并清理。

## 第二百五十九阶段（2026-12-27，攻 FTS build 绝对值与 ryw sync；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase258 后仍落后的
FTS build 绝对值（embedded 约 303-318ms、
fts_create 委托约 481-506ms，sqlite FTS5
rebuild 约 105-173ms）与读己之写 ryw sync
（约 190-244ms），其余守成，逐项亲测对比
sqlite（WAL + synchronous=FULL 同耐久
口径，合成 20000 行 phase251-258 形、
id 索引、body FTS），主库 ack 前 fsync
不改（kill-9 存活测试钉死），落后如实列，
不冒充全面超越。不触发 CI、不碰真实库。

定层读数（改前本机亲测，探针分段，宿主
GC；当日 phase258 全形复跑 embedded build
中位约 362ms、create 委托中位约 527ms、
ryw 约 233-235ms）：build+persist 约
292ms = sync 约 176ms + persist 约 85ms。
sync 内：tokenize 约 47-53ms、add_doc
分组/posting/docs 约 100ms、row_key
MD5 扫描约 25ms、seen/docs/fingerprint
约 14ms。persist 内：encode 约 47ms
（token 排序约 12ms、Buffer.add_char
逐 varint 字节约 150 万次）、payload
拷贝、写 2.3MB 约 2ms、文件 fsync 约
26ms、目录 fsync 约 17ms。ryw sync+search
约 140ms（宿主）= 全表重扫 diff 约 42ms
+ persist 约 85ms + 查询；daemon/helper
形另加 helper reload 主库与 bumped GC，
约 233ms。sqlite 同机亲测（python
sqlite3 3.45.1、WAL、synchronous=FULL，
5 轮中位）：20000 行插入+提交约 111ms，
FTS5 create+rebuild+提交约 113ms
（区间 103-154ms），content FTS5 插入
20000+提交约 171ms，phrase+bm25 排序
中位约 26ms，ryw 搜索约 0.1ms（进程内
增量索引，不同口径），reopen+count 约
1.0ms，进程 VmHWM 约 27.5MB。

本阶段修复：
- add_doc 单列 scratch 分组（lib/
  duck_fts.ml）：token 经 tokenize_emit
  流式到达（无 token list，porter 判定
  每文本解析一次），索引内复用 scratch
  （token 流、open-addressing slot 表、
  distinct token/count/cell/buffer/cursor
  数组）分组计数后一遍填 positions，
  不再每 doc 造 assoc list、position ref
  与 cons。entry 布局与 doc len 不变；
  doc terms 序改首次出现序（无人读序：
  删除遍历集合、rebuild 自行派生）。
  重入调用保留 phase258 assoc 形。
  ASCII 独立 run（后随 ASCII 分隔或
  文本尾）直接 emit substring/折叠拷贝，
  不再经 word Buffer 双拷贝；后随非
  ASCII（combining mark 可能并入）保留
  Buffer 路径，span/发射序不变。
- fresh build 跳过 docs key map：空索引
  sync 保持 docs_lazy 占位、add_doc 不
  插入 map、fold 不查 map，docs_by_id
  为准，首次 mutation sync 重建 map。
  rows-lazy 索引 add_doc 不再保留 per-doc
  terms（materialize 时自 postings 重建，
  两处删除点均先 materialize），省
  20k 数组分配与 helper live 字节。
  cell 查找改异常形 find（无 Some
  分配/distinct token）。sync 扫描：
  fingerprint buffer 按行数预尺寸、
  seen/docs 异常形 find、occurrence-0
  key 单次 concat，key/fingerprint
  字节不变。
- sidecar encode 本地 cursor 直写：
  容量按索引形估计（估计过松曾使
  helper RSS 涨约 4MB，已收紧到约
  1.4 字节/posting 词），docs/token
  entries 两热循环容量一次 ensure、
  varint 经本地 ref 直写，entries 长度
  预留回填+移位，doc key compact 形
  内联（hex 查表）。token 目录排序改
  LSD radix（bucket 0=串尾、b+1=字节
  b，与 String.compare 序逐字同，含
  内嵌零字节与前缀形；长 token>32 或
  目录<4096 回退 List.sort）。sidecar
  布局与字节不变（往返同 hits/同分
  测试钉死）。
- persist 分片写+流式校验和：目录头
  片段与 index blob 分片写、lane64
  stream 校验和，不再物化整 payload
  拷贝，落盘字节不变。sidecar 文件与
  目录不再 fsync：sidecar 是校验和
  验证的缓存、永不作信任根，每次加载
  验校验和+fingerprint/trust-stat，疑
  则 diff 重建；断电至多复活旧 sidecar
  （fingerprint 不符重 diff）或撕裂新
  sidecar（校验和不符重建），不能让
  搜索答陈旧 postings。ack 耐久边界是
  主库 fsync-before-ack，未改。两 fsync
  约占 persist 40ms。
- 小 delta 延迟 persist：大索引
  （>=1024 doc）小 sync 不再整索引
  重 encode 写 sidecar，累计 delta
  >64 doc 才 persist；stats persisted
  如实报 false，refresh（fts_create）
  强制 persist，sidecar 缺失照常 persist。
  陈旧 sidecar 下次加载 re-diff，ryw
  可见性不依赖 sidecar 新鲜度
  （kill-9 后搜索测试钉死）。
- helper compaction 改 idle 时执行：
  原回复后立即 compact 把整段压实压在
  下一帧（通常 ryw 搜索）延迟上；现
  排队帧先服务，首个 idle 切片再
  compact，RSS 守成口径不变。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist 中位
  约 245-265ms（phase258 当日复跑约
  362ms、其记录约 303-318ms）；daemon
  fts_create 委托中位约 393-456ms
  （当日复跑约 527ms、记录约
  481-506ms），helper 关约 596-695ms。
  sqlite rebuild+提交约 103-154ms
  仍快约 2-4 倍，此项仍落后，不冒充
  打平。剩余构成：tokenize 约 47ms、
  add_doc posting/docs 约 60-90ms、
  row_key MD5 扫描约 25ms、encode
  约 23-35ms、seen/fingerprint 约
  14ms，daemon 形另加 reload 与
  bumped GC。
- ryw sync：daemon create 后 ryw 约
  89-104ms（当日复跑约 233-235ms、
  记录约 190-244ms）；embedded ryw
  sync+search 探针约 42ms（改前约
  140ms）。sqlite ryw 搜索约 0.1ms
  进程内增量口径仍远低，此项仍落后。
  剩余构成：helper reload 主库、
  全表 row_key 重扫 diff 约 37-42ms、
  查询与 IPC；小 delta 已不再付整
  索引 encode+写。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 5.2-5.4MB + helper VmRSS
  约 29.0-29.2MB，树约 34.2-34.5MB
  （phase258 约 34.5-34.8MB，守成）；
  sqlite 进程约 27.5MB 不同口径，
  进程树仍高于它，此项仍落后。
- embedded FTS 首次约 18-19ms、repeat
  约 1.7-1.9ms；sqlite phrase+bm25
  约 26ms，继续反超该口径。daemon
  x20 repeat 约 43-52ms 同级。churn
  reload 约 23-24ms 基本未动（守成）；
  sqlite reopen 约 1.0ms 不同口径仍
  远低。混合 4 读+2 写读者 p50 约
  0.62-0.64ms、p95 约 25-38ms，写者
  p50 约 50-55ms（当日 fsync 慢）；
  混合长尾仍落后 sqlite 进程内口径，
  未攻。

仍落后项（不掩盖）：fts_create/首查
全量 build 约 0.39-0.46s 仍慢于 sqlite
rebuild 约 0.10-0.15s；突发进程树
RSS 约 34.2-34.5MB 仍高于 sqlite 进程
约 27.5MB 口径；写后首查 ryw sync
约 0.09-0.10s 仍远高于 sqlite 进程内
增量约 0.1ms；churn reload 约 24ms
仍远高于 sqlite reopen；混合读 IPC
常数与 list 长尾、写 ack 长尾仍落后；
qualified/attached 读仍排锁；事务/
batch/idem 内 fts_create 仍进程内
build 峰；checkpoint 尾界 16x 不变；
单写 fsync 界与 sqlite FULL 同级、
弱耐久 NORMAL 口径远快于 duck。
真阻塞仍在：真实 opencode.db 本体
差分、Win/mac CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，scratch 分组/radix 排序/延迟
persist/idle compaction 未在 Win/mac
验证）；真断电耐久未验（kill-9 存活
本阶段测试钉死，主库 ack 前 fsync
语义未改；sidecar 去 fsync 的断电
论证靠校验和+fingerprint 重建，未做
真断电介质验证）；sealed main FTS
不委托、attached 不委托；geopoly
实验性无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享
同一库文件不支持；不声称 lion 合并
门槛满足，不声称全面超越 sqlite——
build 与 ryw 绝对值下降如上逐项，
build、进程树 RSS、ryw、reload、
混合长尾、qualified 排锁仍落后。

验证：新增 test_duck_phase259（sort_tokens
radix/回退对 List.sort 逐字等含零字节
与重复、tokenize_emit 对 tokenize_with
全 tokenizer、scratch add_doc 大 doc
phrase/NEAR、encode/persist 往返同
hits 同分、撕裂/损坏 sidecar 重建、
rows-lazy terms 跳过后删除 sync、延迟
persist 可见性/persisted 如实/陈旧
sidecar re-diff/累计阈值/refresh 强制、
embedded build/首次/repeat/ryw、reload
守成、fts_create 委托 x3 中位/ryw/
kill-9 后 acked create 与 ryw 行可搜/
helper 关）。全量 test_duck_* 亲跑
读数见提交信息（OPENCODE_DUCK_DAEMON=off
口径）。TMPDIR 钉 .tmp259 并清理。

## 第二百六十阶段（2026-12-27，攻 build/ryw/reload；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase259 后仍落后的
build（embedded 约 245-269ms、fts_create
委托约 393-456ms，sqlite FTS5 rebuild 约
103-154ms）、读己之写 ryw（daemon 约
89-104ms、embedded 约 42-53ms，sqlite 进程
内增量搜索约 0.1ms）与 churn reload（约
23-24ms，sqlite reopen 约 1.0ms 不同口径），
其余守成，逐项亲测对比 sqlite（WAL +
synchronous=FULL 同耐久口径，合成 20000 行
phase251-259 形、id 索引、body FTS），主库
ack 前 fsync 不改（kill-9 存活测试钉死），
落后如实列，不冒充全面超越。不触发 CI、
不碰真实库。

定层读数（改前本机亲测，探针分段）：sync
fresh（build 不含 persist）约 208ms =
fold 约 10ms + row_key MD5 约 25ms（原始
MD5 约 14ms）+ tokenize 约 46ms + add_doc
分组/posting/docs 其余约 110ms + seen/
fingerprint；encode 约 30ms。ryw sync 约
52ms = 全表 fold+row_key 约 36ms + seen/
docs/fingerprint 约 16ms，daemon 形另加
helper 全量 reload 主库与 IPC 约 87ms。
reload 本体 load 约 0.2ms，churn 形约
25ms 全是 journal tail replay（8000
sub-op：insert replay 约 4.6ms/2000、
keyed delete replay 约 6ms/2000 含逐 key
sorted-segment probe）。sqlite 同机亲测
（python sqlite3 3.45.1、WAL、
synchronous=FULL，5 轮中位）：20000 行
插入+提交约 97-113ms，FTS5 create+
rebuild+提交约 110-113ms（区间
101-142ms），phrase+bm25 约 25.5ms，
trigger 形 ryw 插入+提交+搜索约 77ms
（fsync 主导；搜索本身约 0.01ms），
reopen+count 约 0.7-0.9ms，进程 VmHWM
约 26MB。

本阶段修复：
- watched change feed（lib/duck_db.ml）：
  phase23 feed 扩到消费者登记 watch 的表
  （FTS 源表与 registry 两表）。live 变更
  （insert/delete/replace/keyed batch/FK
  级联/packed insert 解码）与 journal
  replay 变更（refresh_snapshot 原地推进
  世代、含 coalesced delete run 与 streamed
  单帧）都记 exact old/new 行；feed 三表
  的 load 语义不变（replay 只记 watched）。
  watched 表 create/建索引使水位失效
  （changes_since 拒绝、消费者全量重同步），
  savepoint 回滚同理。packed insert 对
  watched 表走 fallback 解码路径。
- FTS 增量 sync（lib/duck_fts.ml）：索引
  记 change-feed 水位与源表列形；小 delta
  （<=64 源表变更）逐条应用——insert
  append 取 occurrence=现 base 计数、
  ordinal=现 doc 数（与全量 sync 指派逐字
  同），delete/replace 仅限唯一 base
  （重复行删除的 ordinal 不可由变更推出，
  回退全量 sync），删除 terms 由 exact
  old 行 tokenize 派生（不 materialize
  全部 postings），lazy postings 下的
  删除/替换回退全量。净计数与 row_count
  不符、水位被越过、列形变化一律回退
  streaming sync，中途 bail 的部分应用由
  全量 diff 修回 exact。fingerprint 不可
  增量维护：增量后清零、trust_stat 同清，
  落盘 sidecar 下次加载 re-diff 不被信任；
  refresh（fts_create）仍全量 sync 保
  fingerprint exact。docs key map 增量期
  保持 lazy 占位，不重建 20k hash。
- helper refresh 原地推进（lib/
  duck_cli.ml）：stat 移动时先
  refresh_snapshot_classified 推进 held
  世代（与 daemon snapshot reader 同形），
  db 值身份不变、watched replay 喂增量
  sync；替换 inode/收缩/超帽/校验错回退
  全量 load，语义不变。
- span tokenize 分组（lib/duck_fts.ml）：
  plain unicode61 独立 ASCII run 以 span
  发射、扫描同遍算 folded FNV hash，add_doc
  slot probe 就地比 span 字节，仅新 distinct
  token 物化字符串（20k 形约 11/doc 而非
  25/doc）；物化 token 同 hash 共 slot 表。
  build_toks 不再存储，rows-lazy 不再分配
  terms 数组，posting_ensure 内联检查。
  发射序/token 身份与 tokenize_with 逐字
  同（全 tokenizer 测试钉死，hash 与物化
  串一致）。
- row_key scratch + fingerprint 直写 +
  known-compact encode：framing 字节进
  复用 scratch 就地 digest（digest 输入
  字节不变，doc key/fingerprint/sidecar
  不变）；fingerprint 预尺寸 Bytes 游标
  直写就地 digest；doc 记 key_compact
  （sync/增量 add 与 compact decode 为真），
  encode 跳过 32 字符 hex 复校验，raw 形
  decode 仍走校验 bw_key，落盘字节不变。
- replay fast prepare（lib/duck_db.ml）：
  checksum 已验的 keyed 帧若每 key 恰解析
  到 grouped overlay cache 中一行
  overlay-inserted 且无 replaced 行，直接
  由 cache prepare，跳过逐 key sorted-
  segment probe/overlay merge/old 行解码。
  帧写入时已验唯一匹配，忠实 journal 不
  会另有 snapshot 同 key 行；crafted
  checksum-valid journal 若有则删/改
  overlay 行（全量 prepare 本会使 load
  失败）——与其它 replay arm 同为受信
  本地文件界，明记。live batch 不走此路，
  FK/唯一校验保持全量。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- ryw sync：embedded ryw sync+search 中位
  约 0.46-0.52ms（phase259 当日约 52ms）；
  daemon create 后 ryw 约 1.5-3.3ms
  （当日约 87-104ms），含 IPC+refresh+
  查询。sqlite 搜索本身约 0.01ms 进程内
  口径仍低、trigger 形插入+FULL 提交+
  搜索约 77ms 与 duck ack+搜索同为 fsync
  主导；ryw 已同量级但不声称反超搜索
  本身，此项仍落后于进程内口径。
- build：embedded build+persist 中位约
  229-240ms（当日约 259-269ms）；daemon
  fts_create 委托中位约 386-446ms（当日
  约 402-456ms），helper 关约 700-798ms。
  sqlite rebuild+提交约 101-142ms 仍快
  约 2-4 倍，此项仍落后，不冒充打平。
  剩余构成：tokenize/add_doc 约 140ms、
  row_key MD5 约 25ms、encode 约 30ms、
  fold 约 10ms，daemon 形另加 reload 与
  bumped GC。
- reload：churn reload 约 22-25ms（当日
  约 24.6ms，小降）；clean load 约
  0.2ms。sqlite reopen 约 0.7-0.9ms
  不同口径（WAL 页级 lazy 对 journal
  语义 replay）仍远低，此项仍落后。
  checkpoint 实测约 110ms 且其后 load
  仍约 13-16ms，未靠降 compaction 阈值
  换 reload（写放大不划算，明记）。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 5.5-5.8MB + helper VmRSS 约
  28.5-29.2MB，树约 34.2-34.9MB（守成
  微降）；sqlite 进程约 26MB 不同口径，
  进程树仍高于它，此项仍落后。
- embedded FTS 首次约 19ms、repeat 约
  1.7-1.9ms；sqlite phrase+bm25 约
  25.5ms，继续反超该口径。混合长尾与
  qualified/attached 排锁未攻，守成。

仍落后项（不掩盖）：fts_create/首查
全量 build 约 0.39-0.45s 仍慢于 sqlite
rebuild 约 0.10-0.14s；突发进程树
RSS 约 34.2-34.9MB 仍高于 sqlite 进程
约 26MB 口径；ryw 搜索约 0.5ms
embedded / 1.5-3.3ms daemon 仍高于
sqlite 进程内增量约 0.01ms；churn
reload 约 22-25ms 仍远高于 sqlite
reopen；混合读 IPC 常数与 list 长尾、
写 ack 长尾仍落后；qualified/attached
读仍排锁；事务/batch/idem 内 fts_create
仍进程内 build 峰；checkpoint 尾界 16x
不变；单写 fsync 界与 sqlite FULL 同级、
弱耐久 NORMAL 口径远快于 duck。真阻塞
仍在：真实 opencode.db 本体差分、Win/mac
CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，watched feed/增量 sync/span
分组/fast prepare 未在 Win/mac 验证）；
真断电耐久未验（kill-9 存活本阶段测试
钉死，主库 ack 前 fsync 语义未改）；
crafted checksum-valid journal 的 fast
prepare 界如上明记；sealed main FTS
不委托、attached 不委托；geopoly
实验性无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享
同一库文件不支持；不声称 lion 合并
门槛满足，不声称全面超越 sqlite——
ryw 绝对值大降、build 小降如上逐项，
build、进程树 RSS、ryw 进程内口径、
reload、混合长尾、qualified 排锁仍
落后。

验证：新增 test_duck_phase260（span emit
对 tokenize_with 全 tokenizer + hash exact、
watched feed insert/update/delete/未 watch
不记/create 失效/refresh replay 记录、
增量 insert/重复 insert/delete ordinal
移位/replace/重复 delete 回退/大 delta
回退/stats deferred/清 fingerprint
sidecar re-diff、churn reload exact 含
keyed update replay、embedded build/首次/
repeat/ryw、fts_create 委托 x3 中位/ryw/
delete ryw/kill-9 后 acked create 与 ryw
行可搜/helper 关）。全量 test_duck_*
亲跑读数见提交信息（OPENCODE_DUCK_DAEMON=off
口径）。TMPDIR 钉 .tmp260 并清理。

## 第二百六十一阶段（2026-12-28，攻 FTS build 与进程树 RSS；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase260 后仍落后的 FTS
build（embedded 约 229-240ms、fts_create
委托约 386-446ms，sqlite FTS5 rebuild 约
101-142ms）与突发进程树 RSS（约
34.2-35.1MB，daemon 约 5.5-6.5MB + helper
约 28.5-29.2MB，sqlite 进程约 25-26MB
不同口径），其余守成，逐项亲测对比 sqlite
（WAL + synchronous=FULL 同耐久口径，合成
20000 行 phase251-260 形、id 索引、body
FTS），主库 ack 前 fsync 不改（kill-9
存活测试钉死），落后如实列，不冒充全面
超越。不触发 CI、不碰真实库。

定层读数（改前本机亲测，当日复跑 phase260
探针）：embedded build+persist 中位约
247ms，fts_create 委托中位约 407ms，树
约 34.9-35.0MB（daemon VmHWM 约
6.3-6.5MB + helper VmRSS 约 28.5MB，
idle compact 后口径；helper 峰值 VmHWM
此前未测，本阶段起同测），embedded 首次
约 19.7ms/repeat 约 1.75ms，ryw embedded
约 0.47ms/daemon 约 2.9ms，churn reload
约 24.5ms。GC 定层：embedded build 在
helper 的 GC 参数（minor 32k/overhead 20）
下约 439ms、host 默认（256k/80）约
241-247ms、128k/40 约 339ms——委托与
embedded 的差基本是紧堆 GC pacing，不是
IPC。sqlite 同机亲测（python sqlite3
3.45.1、WAL、synchronous=FULL，5 轮）：
20000 行插入+提交中位约 112-142ms，FTS5
create+rebuild+提交中位约 135-161ms
（全区间 102-191ms，当日抖动大），
phrase+bm25（"database cache" limit 100）
约 25.3-25.7ms，trigger 形 ryw 插入+
提交+搜索约 24-31ms（fsync 主导），
reopen+count 约 0.9-1.1ms，进程 VmHWM
约 24.9MiB。

本阶段修复：
- packed posting headers（lib/duck_fts.ml）：
  entry 头 [did | entry_len lsl 31]、segment
  头 [col | n_pos lsl 31] 各占一 word，entry
  由 4+n_pos word 降到 2+n_pos word（20k
  形约省 3.5MB live 与同量 build 分配，
  紧堆下同时省 GC pacing）。各字段在任何
  已存在的索引里都远低于 2^31（did 受
  docs_by_id 数组界、entry_len/n_pos 受 doc
  token 数界、col 受列数界）；lazy decoder
  对 crafted 的 >=2^31 字段显式拒绝
  （Sidecar_bad）。初始容量 8->4 word
  （单次 entry 3 word）。sidecar 布局与
  字节不变。
- encode 分片 ensure + writer 增长改
  need+1/4：原 per-token ensure 整 bound
  （10*p_len）使 common token 在 blob 尾部
  把 writer buffer 翻倍（约 +2.7MB 瞬态+
  整拷贝），estimate 已覆盖 blob 时纯属
  浪费；现 per-entry ensure 自身 bound，
  bound 只定预留长度 varint 槽。estimate
  按 packed 形改 p_len+4*p_count。
  encode 不再 sub_string 整拷贝出 blob：
  writer buffer 本体以 slice（sb_len 界定
  读写）交出，落盘字节不变。
- persist 后不保留已物化索引的 sidecar
  blob：saved 只需未物化索引的 blob，
  已物化索引下次 persist 本就重 encode；
  原形状在 helper 里多驻留约 2.3MB 与
  index 重复的 live 字节。写失败同样丢弃
  （index 本体是内存真相，下次重 encode）。
- build cell cache：单列 add_doc 以分组
  已算的 hash 直映 1024 槽 token->cell，
  common token 不再每 doc 重哈希进
  postings 表。仅 lazy_postings=None 时
  读/填（lazy 解码会替换 cell），remove_doc
  清对应槽，count 归零被删的 cell 不会被
  cache 复活（测试钉死删后重加）。
- ASCII 快 span tokenize：plain unicode61
  build 路径纯 ASCII 文本零分配扫描发 span
  （原每 doc 分配 word Buffer+四 ref+flush
  闭包）；首个非 ASCII 字节把余下交给通用
  路径——分隔位时前 token 已闭合，run 尾
  时从 run 头回退，combining mark/非 ASCII
  token 字符并入该 run 的语义与通用路径
  逐字同（全 tokenizer 等价测试钉死）。
- binary-digest doc key：streaming sync 的
  seen 表以 16 字节二进制 digest 为键
  （原 32 字符 hex），doc key
  hex(digest)#occ 一次分配构造（原 to_hex
  + concat 两次）；key/fingerprint/sidecar
  字节不变（等价测试钉死 occ 0..20000）。
- helper/daemon FTS GC 32k/20 -> 64k/30
  （lib/duck_serve.ml maybe_bump_fts_gc）：
  实测三档——32k/20 委托约 410-440ms、
  树约 28.6MB、helper 峰约 34.8MB；
  64k/30 委托约 370-400ms（其后多轮
  331-384ms）、树约 29.3MB、helper 峰
  约 35.9-36.1MB、ryw 回到约 1.3-1.7ms；
  128k/40 委托约 325-355ms 但树约
  31.9MB、helper 峰约 40.6MB；256k/80
  委托约 276-293ms 但树约 40MB。取
  64k/30：build 收益不再抵突发 RSS。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist 中位约
  217-237ms（当日改前约 247ms）；daemon
  fts_create 委托中位约 335-363ms（当日
  改前约 407ms），helper 关约 652-719ms。
  sqlite rebuild+提交中位约 135-161ms
  仍快约 1.5-2.5 倍，此项仍落后，不冒充
  打平。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 6.3-6.5MB + helper VmRSS 约
  22.9-23.1MB，树约 29.3-29.6MB（当日
  改前约 34.9-35.0MB）；helper 峰值
  VmHWM 约 35.8-36.1MB，峰值树（两
  VmHWM 和，上界口径）约 42.2-42.5MB。
  sqlite 进程约 24.9MiB 不同口径，进程树
  与峰值树仍高于它，此项仍落后。
- embedded FTS 首次约 19.8-20.1ms、
  repeat 约 1.86-1.90ms；sqlite
  phrase+bm25 约 25.3-25.7ms，继续反超
  该口径。ryw embedded 约 0.50-0.54ms、
  daemon 约 1.3-2.3ms（守成微降）；
  sqlite 搜索本身进程内口径仍低、trigger
  形插入+FULL 提交+搜索约 24-31ms 与
  duck ack+搜索同为 fsync 主导。churn
  reload 约 22.0-23.0ms（守成微降）；
  sqlite reopen 约 0.9-1.1ms 不同口径仍
  远低。混合长尾与 qualified/attached
  排锁未攻，守成。

仍落后项（不掩盖）：fts_create/首查
全量 build 约 0.34-0.36s 仍慢于 sqlite
rebuild 约 0.14-0.16s；突发进程树 RSS
约 29.3-29.6MB（峰值树约 42.2-42.5MB）
仍高于 sqlite 进程约 24.9MiB 口径；ryw
搜索约 0.5ms embedded / 1.3-2.3ms daemon
仍高于 sqlite 进程内增量口径；churn
reload 约 22-23ms 仍远高于 sqlite
reopen；混合读 IPC 常数与 list 长尾、
写 ack 长尾仍落后；qualified/attached
读仍排锁；事务/batch/idem 内 fts_create
仍进程内 build 峰；checkpoint 尾界 16x
不变；单写 fsync 界与 sqlite FULL 同级、
弱耐久 NORMAL 口径远快于 duck。真阻塞
仍在：真实 opencode.db 本体差分、Win/mac
CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，packed headers/cell cache/ASCII
快扫描/GC 参数未在 Win/mac 验证）；真
断电耐久未验（kill-9 存活本阶段测试
钉死，主库 ack 前 fsync 语义未改）；
crafted sidecar 的 packed 字段界如上
明记；sealed main FTS 不委托、attached
不委托；geopoly 实验性无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite——
build 与进程树 RSS 下降如上逐项，build、
进程树/峰值树 RSS、ryw 进程内口径、
reload、混合长尾、qualified 排锁仍落后。

验证：新增 test_duck_phase261（pack_header
界往返、tokenize_emit_span 对 tokenize_with
全 tokenizer 含非 ASCII 回退形、key_of_digest
对 hex 形、packed 多列 term/phrase/prefix
phrase/NEAR/prefix、replace/delete 后
cell cache 不复活、sidecar 双索引往返与
saved-drop 后二次 persist、churn reload
守成、embedded build/首次/repeat/NEAR/
prefix phrase/ryw、fts_create 委托 x3
中位含 helper VmHWM/峰值树、ryw/delete/
kill-9 后 acked create 与 ryw 行可搜/
helper 关）。全量 test_duck_* 亲跑读数
见提交信息（OPENCODE_DUCK_DAEMON=off
口径）。TMPDIR 钉 .tmp261 并清理。

## 第二百六十二阶段（2026-12-28，攻 FTS build 与 reload/qualified；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase261 后仍落后的 FTS
build（embedded 约 217-237ms、fts_create
委托约 335-363ms，sqlite FTS5 rebuild 约
135-161ms）、churn reload 约 22-23ms
（sqlite reopen 约 0.9-1.1ms 不同口径）与
qualified/attached 读排锁，其余守成，逐项
亲测对比 sqlite（WAL + synchronous=FULL
同耐久口径，合成 20000 行 phase251-261
形、id 索引、body FTS），主库 ack 前
fsync 不改（kill-9 存活测试钉死），落后
如实列，不冒充全面超越。不触发 CI、
不碰真实库。

定层读数（改前本机亲测）：embedded
build+persist 中位约 204-220ms，fts_create
委托中位约 375ms（342-459ms），树约
29.4-29.6MB（daemon VmHWM 约 6.5MB +
helper VmRSS 约 23.0MB，helper VmHWM 约
35.9MB，峰值树约 42.4MB），churn reload
约 21.8-23.7ms。build 分解（embedded）：
tokenize-only 约 40ms、fold+digest+key+
seen 约 25ms、add_doc 直调约 99ms
（rows-lazy）、encode 约 24-25ms、persist
约 31ms。Memprof 归因：add_doc 单列分组
minor words 约 17.7M——per-token probe/
span_eq 闭包与 slot ref、scan 返回元组、
per-doc 闭包集与计数 ref、distinct token
每 doc 重物化。reload 分解：insert-only
一轮约 4.3ms、加 delete 一轮约 +7.6ms/
轮，delete replay 的 batch 验证逐行
span 重读 + checksum + encode 分配 +
slice 比较。sqlite 同机亲测（python
sqlite3 3.45.1、WAL、synchronous=FULL，
5 轮）：20000 行插入+提交中位约 206ms，
FTS5 create+rebuild+提交中位约 114ms
（全区间 106-157ms），phrase+bm25
（"database cache" limit 100）约 25.6ms，
reopen+count 约 0.9ms、churn 后 reopen
约 0.7ms，进程 VmHWM 约 26.9MiB。

本阶段修复：
- tokenize 状态机（lib/duck_fts.ml
  tokenize_ascii_span_fast）：单尾递归
  状态机替代 per-token scan 闭包 +
  (j, hash, has_upper) 元组；非 ASCII
  回退点不变（分隔位从该字节、run 尾
  从 run 头）。tokenize-only 约 40ms
  -> 约 21-22ms。
- 分组顶层化：单列 add_doc 抽为
  add_doc_single_col，grow/probe/record
  顶层尾递归（slot 作参数），计数器进
  idx scratch（build_busy 守卫同数组），
  cell_of/span_eq 顶层化，去 Fun.protect。
  add_doc minor words 约 17.7M -> 约
  1.18M，refresh minor words 约 20M ->
  约 3.3M。
- cell cache canonical 复用：span 分组
  新 distinct 先探 build cell cache，
  命中用 canonical p_token 免每 doc
  重物化 common token（约 2M minor
  words）；有效性纪律同 fill loop
  （仅 lazy_postings=None、remove_doc
  清槽，删后重加不复活，测试钉死）。
- digest 框架上提：row_key_digest_gen
  的 digits/put_* 闭包集顶层化，框架
  字节不变（独立框架重构测试钉死，
  含 Int64.min_int 与空行）。
- encode 内联：entry 循环单字节 varint
  （position delta/n_pos/col）内联写、
  prev ref 上提、ensure 内联检查；
  sidecar 字节不变（往返测试钉死）。
- reload batch-delete checksum 信任
  （lib/duck_db.ml）：仅 journal replay
  （replaying_journal）时，batch delete
  验证改为流式 FNV 校验 header+编码行
  等于 insert replay 时存下的 ref
  checksum（含长度），免 span 重读、
  encode 分配与 slice 比较；不符返回
  false 走原 sequential 路径。live
  delete 保持 span 验证不变。
- qualified main 快照读
  （lib/duck_serve.ml）：row_get_qualified/
  row_list_qualified 的 main schema
  （含裸表名）进快照池，generation
  refresh 保 read-your-writes，
  row_list_qualified 带 row_list 同款
  行数门；attached schema、attached
  本身、qualified stream 仍排锁。
  写事务持锁时 main qualified 读直答、
  未提交行不可见、attached 读排队至
  commit 后完成，测试钉死。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist 中位约
  183-212ms（改前约 204-220ms）；daemon
  fts_create 委托中位约 319-357ms（改前
  约 375ms）。sqlite rebuild+提交中位约
  114ms 仍快约 1.6-3 倍，此项仍落后，
  不冒充打平。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 5.5-6.5MB + helper VmRSS 约
  21.4-21.6MB，树约 27.0-28.0MB（改前
  约 29.4-29.6MB）；helper 峰值 VmHWM
  约 38.2-38.5MB（改前约 35.9MB，峰值
  反升如实列），峰值树约 43.9-45.0MB
  （改前约 42.4MB）。sqlite 进程约
  26.9MiB 不同口径，进程树接近、峰值
  树仍高于它，此项仍落后。
- embedded FTS 首次约 19.7-22.0ms、
  repeat 约 1.87-1.93ms；sqlite
  phrase+bm25 约 25.6ms，继续反超该
  口径。ryw embedded 约 0.48ms、daemon
  约 3.3-4.7ms（守成）；sqlite trigger
  形插入+FULL 提交+搜索与 duck ack+
  搜索同为 fsync 主导。churn reload
  约 20.0-21.2ms（改前约 21.8-23.7ms）；
  sqlite reopen 约 0.7-0.9ms 不同口径
  仍远低。qualified main get（daemon）
  中位约 0.031ms 且不排写锁；attached
  qualified 仍排锁。混合长尾未攻，守成。

仍落后项（不掩盖）：fts_create/首查
全量 build 约 0.32-0.36s 仍慢于 sqlite
rebuild 约 0.11s；峰值树 RSS 约
43.9-45.0MB 仍高于 sqlite 进程约
26.9MiB 口径（idle 树约 27.0-28.0MB
接近）；ryw 搜索约 0.48ms embedded /
3.3-4.7ms daemon 仍高于 sqlite 进程内
增量口径；churn reload 约 20-21ms 仍
远高于 sqlite reopen；混合读 IPC 常数
与 list 长尾、写 ack 长尾仍落后；
attached-schema qualified/attached 读
仍排锁（main 已解除）；事务/batch/idem
内 fts_create 仍进程内 build 峰；
checkpoint 尾界 16x 不变；单写 fsync
界与 sqlite FULL 同级、弱耐久 NORMAL
口径远快于 duck。真阻塞仍在：真实
opencode.db 本体差分、Win/mac CI 实跑
未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，tokenize 状态机/分组顶层化/
cache 复用/replay checksum 信任/
qualified 快照未在 Win/mac 验证）；
真断电耐久未验（kill-9 存活本阶段
测试钉死，主库 ack 前 fsync 语义
未改）；replay checksum 信任只在
replaying_journal 内、FNV 碰撞界同
既有 ref checksum 口径；sealed main
FTS 不委托、attached 不委托、sealed
qualified 不走快照；geopoly 实验性
无 oracle；全量 runtest 未跑（本地只
跑 test_duck_*）；多机共享同一库文件
不支持；不声称 lion 合并门槛满足，
不声称全面超越 sqlite——build、reload
下降与 qualified main 解锁如上逐项，
build、峰值树 RSS、ryw 进程内口径、
reload、混合长尾、attached 排锁仍
落后。

验证：新增 test_duck_phase262
（tokenize_emit_span 对 tokenize_with
全 tokenizer、digest 框架独立重构、
大写 span 分组/phrase/删后重加 cache
不复活、sidecar 往返、churn reload
精确 + live batch delete 精确、
embedded build/首次/repeat/ryw、
fts_create 委托 x3 中位含 helper
VmHWM/峰值树、kill-9 后 acked create
与 ryw 行可搜、qualified main ryw/裸名/
attached/未知 schema、写事务持锁下
main 直答+未提交不可见+attached 排队
至 commit、list qualified 小表与 20k
过门精确）。全量 test_duck_* 亲跑
读数见提交信息（OPENCODE_DUCK_DAEMON=
off 口径）。TMPDIR 钉 .tmp262 并清理。

## 第二百六十三阶段（2026-12-28，攻 FTS build 与峰值树 RSS；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase262 后仍落后的 FTS
build（embedded 约 183-212ms、fts_create
委托约 319-357ms，sqlite FTS5 rebuild 当日
约 114ms）与峰值树 RSS 约 43.9-45.0MB
（helper VmHWM 约 38.5MB；进程树稳态约
27-28MB），其余守成，逐项亲测对比 sqlite
（WAL + synchronous=FULL 同耐久口径，合成
20000 行 phase251-262 形、id 索引、body
FTS），主库 ack 前 fsync 不改（kill-9
存活测试钉死），落后如实列，不冒充全面
超越。不触发 CI、不碰真实库。

定层读数（改前本机亲测）：embedded
build+persist 中位约 185ms，fts_create
委托中位约 322ms，树约 27.0-27.3MB
（daemon VmHWM 约 5.7MB + helper VmRSS
约 21.4MB，helper VmHWM 约 38.1MB，
峰值树约 43.9MB），churn reload 约
19.5ms。build 分解（探针，默认 GC）：
fold-only 约 9ms/1.41M minor words、
+digest 约 27ms、+seen+key 约 43ms、
tokenize-only 约 21ms、add_doc 直调约
81ms、sync fresh 约 149ms、encode 约
10ms、persist 约 20ms。定层：fold 的
segment 整段行列表（约 6MB live 叠在
生长中的索引上）是 helper 峰值主项；
seen hashtable 保留每行 digest 串加条目
（约 280k promoted words）；digest
framing 的闭包与 Int64 装箱约 60 minor
words/行；common token posting buffer
倍增到 131072 ints（拷贝约 176k ints/
token、容量超额约 41k ints/token）；
encode 的 token list 往返约 100k minor
words；helper spawn 轮询 20ms 粒度给
首次委托加死时间。sqlite 同机亲测
（python sqlite3 3.45.1、WAL、
synchronous=FULL，5 轮，当日机器抖动
大）：20000 行插入+提交中位约 319-344ms，
FTS5 create+rebuild+提交两轮中位约
147ms 与 199ms（全区间 135-238ms；
phase262 当日约 114ms，跨日不可比、
只作同轮对照），phrase+bm25
（"database cache" limit 100）约
25.3-26.1ms，reopen+count 约 0.3ms，
进程 VmHWM 约 26.0-26.3MiB。

本阶段修复：
- 流式 segment fold（lib/duck_db.ml
  parse_segment_streamed_gen /
  fold_rows_streaming_classified）：FTS
  streaming sync 逐行解码交付，不再先
  物化整段行列表+spans；校验和仍在
  首行交付前验证，顺序/overlay 折叠/
  行数校验/错误与收集形一致（测试对
  segment 形与 overlay 形逐行钉死）。
  解码中途损坏时先交付已解码行（收集
  形整段不交付），FTS sync 的 re-diff
  自愈口径不变。其余 fold 消费者仍用
  收集形。
- seen arena（lib/duck_fts.ml
  sync_index_streaming）：occurrence
  计数改开放寻址 arena（16 字节 digest
  + occ/槽，精确字节比较，3/4 负载
  增长），不再保留每行 digest 串与
  hashtable 条目；occ 语义与 fingerprint
  字节不变（短 hint 增长、3000 重复行
  occ 键全异、fingerprint 与精确 hint
  一致，测试钉死）。
- digest framing（lib/duck_fts.ml）：
  顶层递归写出、Int64 拟合 int 时走
  int 快路径去装箱；framing 字节不变
  （独立重构测试钉死，含 Int64.min/max
  与 ±2^62 边界）。fold+digest minor
  words 约 2.67M -> 约 1.31M。
- posting 增长估计（posting_ensure_
  build + index build_hint）：build 形
  sync 已知期望 doc 数时，大 cell
  （>=1024 ints）跳到投影最终长度
  （p_len 按 hint/已加 doc 缩放 +1/8）
  而非下一次倍增；build 后 posting_
  trim_tight 在 persist encode 前收
  超额（20k 形 posting_len 940000
  精确、cap 超额约 130k ints，测试
  钉死；front-loaded token 搜索与
  sidecar 往返精确）。
- encode token 数组（sort_token_array）：
  encode 直接填数组排序迭代，省 token
  list 往返；排序序与 sort_tokens 一致
  （20k/重复/前缀/零字节/长 token
  回退/空，测试钉死）。encode minor
  words 约 530k -> 约 410k。
- helper spawn 轮询（lib/duck_cli.ml）：
  connect 轮询 1ms 起步倍增至 20ms，
  deadline 不变，省首次委托死时间。
- helper GC（lib/duck_serve.ml
  maybe_bump_fts_gc）：64k/30 ->
  64k/20。分配削减后 64k/30 的
  compact heap 目标（live x1.3）使
  helper 稳态 RSS 高约 4MB；64k/20
  同形 A/B create/树/峰值更优，
  64k/15 与 64k/25 峰值更高。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist 中位约
  160-170ms（改前约 185ms）；daemon
  fts_create 委托中位约 220-260ms
  （改前约 322ms）。sqlite rebuild+
  提交同轮两轮中位约 147-199ms：
  委托形（含 ack fsync）
  仍慢于 sqlite 中位，此项仍落后，
  不冒充打平；embedded 无 ack fsync
  口径不同、不作打平证据。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 5.6-5.8MB + helper VmRSS
  约 21.7-22.0MB，树约 27.4-27.7MB
  （改前约 27.0-27.3MB，稳态守成）；
  helper 峰值 VmHWM 约 28.0-28.4MB
  （改前约 38.1MB），峰值树约
  33.7-34.1MB（改前约 43.9MB）。
  sqlite 进程约 26.0-26.3MiB 不同口径：
  稳态树接近、峰值树仍高于它，此项
  仍落后但差距收窄。
- embedded FTS 首次约 19.8-21.0ms、
  repeat 约 1.72-1.74ms；sqlite
  phrase+bm25 约 25.3-26.1ms，继续反超该
  口径。ryw embedded 约 0.45-0.65ms、
  daemon 约 1.4-4.5ms（守成，抖动大）；
  churn reload 约 18.9-21.3ms（守成）；
  sqlite reopen 约 0.3ms 不同口径仍
  远低。混合长尾未攻，守成。

仍落后项（不掩盖）：fts_create 委托
约 0.22-0.26s 仍慢于 sqlite rebuild
同轮中位约 0.15-0.20s；峰值树 RSS
约 33.7-34.1MB 仍高于 sqlite 进程
约 26.0-26.3MiB 口径
（稳态树约 27.4-27.7MB 接近）；ryw
搜索 daemon 形仍高于 sqlite 进程内
增量口径；churn reload 约 20-21ms
仍远高于 sqlite reopen；混合读 IPC
常数与 list 长尾、写 ack 长尾仍
落后；attached-schema qualified/
attached 读仍排锁（main 已解除）；
事务/batch/idem 内 fts_create 仍
进程内 build 峰；checkpoint 尾界
16x 不变；单写 fsync 界与 sqlite
FULL 同级、弱耐久 NORMAL 口径远
快于 duck。真阻塞仍在：真实
opencode.db 本体差分、Win/mac CI
实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，流式 fold/seen arena/digest
快路径/posting 估计/encode 数组/
spawn 轮询/GC 口径未在 Win/mac
验证）；真断电耐久未验（kill-9 存活
本阶段测试钉死，主库 ack 前 fsync
语义未改）；流式 fold 解码中途损坏
先交付已解码行、靠 FTS re-diff 自愈，
其余 fold 消费者未改；sealed main
FTS 不委托、attached 不委托；
geopoly 实验性无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称
lion 合并门槛满足，不声称全面超越
sqlite——build、峰值树 RSS 下降如上
逐项，build 委托形、峰值树 RSS、
ryw 进程内口径、reload、混合长尾、
attached 排锁仍落后。

验证：新增 test_duck_phase263
（digest framing 边界、sort_token_
array 对 List.sort、流式 fold 对收集
fold segment+overlay+未知表、seen
arena 短 hint 增长/重复 occ/fingerprint、
front-loaded token、20k posting_len
精确与 cap 超额界、embedded build/
首次/repeat/ryw、churn reload 精确、
fts_create 委托 x3 中位含 helper
VmHWM/峰值树、kill-9 后 acked create
与 ryw 行可搜）。全量 test_duck_*
亲跑读数见提交信息（OPENCODE_DUCK_
DAEMON=off 口径）。TMPDIR 钉 .tmp263
并清理。

## 第二百六十四阶段（2026-12-28，攻 build 与 reload/attached；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase263 后仍落后的
fts_create 委托 build（约 220-260ms，sqlite
FTS5 rebuild 同日约 103-112ms）、churn
reload（约 19-21ms）与 attached-schema
qualified 读排写锁，其余守成，逐项亲测对比
sqlite（WAL + synchronous=FULL 同耐久口径，
合成 20000 行 phase251-263 形、id 索引、body
FTS），主库 ack 前 fsync 不改（kill-9 存活
测试钉死），落后如实列，不冒充全面超越。
不触发 CI、不碰真实库。

定层读数（改前本机亲测）：embedded
build+persist 中位约 175ms，fts_create 委托
中位约 238ms（220-246ms），churn reload 约
19.8ms，峰值树约 34.0MB。build 分解（探针）：
fold 约 8ms/0.93M minor words、fold+digest
约 25ms（其中 MD5 本身约 14ms/2 万行、
lane64 同形约 2.5ms）、tokenize 约 21ms、
add_doc 直调约 73ms、sync fresh 约 109ms/
2.61M minor words、encode 约 22ms、persist
约 20ms；helper spawn+load 约 4ms（fresh
load 本身约 0.22ms，lazy 目录），注册表
commit fsync 约 14-24ms，helper GC 64k/20 下
build+persist 约 207ms（默认 GC 约 172ms）。
reload 分解：fresh load 约 0.22ms，churn
全在 journal replay——insert2000 尾约 4.0ms、
delete2000 快照尾约 12.3-13.6ms（逐键 probe+
fetch，lookup_many 同键约 4.6-5.2ms）、
ins+del 同键尾约 10.1ms（overlay delete
apply 约 3.9ms，其中 ov_batch_delete_stable
hash 表约 2.9ms）。sqlite 同机亲测（python
sqlite3 3.45.1、WAL、synchronous=FULL）：
插入+提交中位约 99-105ms，FTS5
create+rebuild+提交中位约 103-112ms，
phrase+bm25 约 25.5-26.3ms，reopen+count
约 0.9ms，进程 VmHWM 约 26.2MiB。

本阶段修复：
- lane128 doc key（lib/duck_stubs.c
  ocaml_duck_lane128、lib/duck_db.ml
  lane128_sub、lib/duck_fts.ml）：doc key 与
  index fingerprint 的摘要由 MD5 换 128 位
  双道 lane 摘要（独立种子/素数、同 framing
  字节、16 字节输出，hex key 与 sidecar
  compact key 形不变）。doc key 是可信本地
  文件上的缓存内身份、非 MAC，128 位使偶然
  碰撞与 MD5 同级。tokenizer_version 升
  tok4-...-lane128，旧 sidecar fingerprint
  构造性不匹配、首 sync 以新 key remove+add
  重差分（trust 路径先行时旧索引照常服务、
  增量删旧行走不通时全量 sync 收 exact，
  语义不变）。fold+digest 约 25ms ->
  约 14ms。
- build 微削（lib/duck_fts.ml）：无大写 span
  与折叠 token 的相等走 C memcmp
  （span_eq_token_fold）；build_ensure_tok_d
  快检内联进 emit 回调；tokenize_emit_span3
  去每 doc wrapper 闭包；encode occ 0 快路径；
  posting 增长估计 +1/8 -> +1/32（不再必然
  跨 trim_tight 的 1/16 阈值付全拷贝，cap
  超额约 130k -> 约 47k ints）。sync minor
  words 约 2.61M -> 约 2.53M。
- helper GC 旋钮（lib/duck_serve.ml
  maybe_bump_fts_gc）：OPENCODE_DUCK_FTS_GC_
  MINOR / _OVERHEAD 可 A/B，默认仍 64k/20；
  128k/20、96k/20、64k/30、128k/30 实测
  create 无可靠收益且峰值树高约 1.8MB，
  不改默认。
- keyed batch prepare（lib/duck_db.ml
  keyed_prepare_batch_emit）：>=32 键且干净
  排序段（空 overlay、无 hash cache）时
  probe 直入 fetch 数组、旧行走 span 合并
  batch fetch，身份为快照 offset，与逐键
  prepare 相同；计数校验在 entry 序、fetch
  前，多故障时先报哪个可与顺序形不同
  （batch lookup 同等 latitude），消息/种类
  不变。其余形回逐键形。delete2000 尾
  reload 约 12.3ms -> 约 6.0ms，
  delete_many_by_key 2000 约 13.3ms ->
  约 5.9-7.5ms。
- overlay batch delete sorted merge
  （ov_batch_delete_refs_sorted）：replay 形
  ref 删除按 id 排序与 offset 序 refs 单趟
  merge 验证+压实，不建 hash 表；checksum
  header 状态只算一次、scratch 复用
  （ov_checksum_insert_header/cells）。
  缺失/重复/校验不符返回 false 且不改动，
  与原形相同；packed 与 live 删除仍走原形。
  churn reload minor words 约 1.31M ->
  约 1.17M。
- attached 快照镜像（lib/duck_db.ml
  sync_snapshot_attachments /
  qualified_table_row_count，lib/duck_serve.ml
  mounts 注册表镜像 + snapshot_read）：
  attached-schema row_get_qualified /
  row_list_qualified（同 list 行数门）改走
  快照代：daemon 侧 mounts 镜像在 attach/
  detach 成功时维护（live 注册表在 db 锁后、
  commit 持锁 fsync，读它会排回队），快照代
  把每个 mount 文件 lazy load 并以 journal
  refresh 推进，acked attached 写
  read-your-writes、未提交写不可见，与 main
  快照同口径；mount 文件与 main 同
  rename-under-read stat 纪律。sealed mount
  （工作文件私有）、mount 文件缺失/不可读、
  mount 或 main 旁有跨文件事务 intent/pointer
  （prepared 两阶段的 participant save 非已
  提交态，load 还会跑 recovery）一律回退
  锁路径 exact 语义；intent 在 sync 前后各
  查一次。未知/畸形 schema 仍锁路径报错。
  phase262 旧钉「attached 排锁」同步改为
  旁路。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist 中位约
  146-153ms（改前约 175ms）；daemon
  fts_create 委托中位约 183-202ms（改前
  约 238ms）。sqlite rebuild+提交同轮中位
  约 103-112ms：委托形（含 ack fsync）
  仍慢于 sqlite，此项仍落后，不冒充打平；
  embedded 无 ack fsync 口径不同、不作
  打平证据。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 5.6-5.8MB + helper VmRSS 约
  23.0MB，树约 28.6-28.8MB；helper 峰值
  VmHWM 约 25.8-26.2MB（改前约 28.3MB），
  峰值树约 31.5-31.9MB（改前约 34.0MB）。
  sqlite 进程约 26.2MiB 不同口径：峰值树
  仍高于它，此项仍落后但差距收窄。
- reload：fresh load 约 0.22ms；delete2000
  尾约 6.0ms（改前约 12.3ms）；ins+del
  尾约 9.8-10.3ms；churn reload 约
  19.2-20.2ms（改前约 19.8ms，overlay
  insert/delete replay 仍是主体，未打穿）；
  sqlite reopen 约 0.9ms 不同口径仍远低。
- attached：qualified attached get daemon
  中位约 0.10ms；写事务持锁时 attached
  读旁路返回、未提交 attached 行不可见、
  commit 后可见（测试钉死），不再排锁。
  sealed mount 与 intent 待决仍回退锁路径
  （排锁），stream 形 row_list_qualified_
  stream 仍锁路径。
- embedded FTS 首次/repeat、ryw、混合长尾
  未攻，守成（phase263 形同代码亲测首次
  约 19.6ms、repeat 约 1.72ms，sqlite
  phrase+bm25 约 25.5ms，继续反超该口径）。

仍落后项（不掩盖）：fts_create 委托约
0.18-0.20s 仍慢于 sqlite rebuild 同轮中位
约 0.10-0.11s；峰值树 RSS 约 31.5-31.9MB
仍高于 sqlite 进程约 26.2MiB 口径；churn
reload 约 19-20ms 仍远高于 sqlite reopen；
ryw 搜索 daemon 形仍高于 sqlite 进程内
增量口径；混合读 IPC 常数与 list 长尾、
写 ack 长尾仍落后；sealed mount / intent
待决 / qualified stream 仍排锁；事务/
batch/idem 内 fts_create 仍进程内 build
峰；checkpoint 尾界 16x 不变；单写 fsync
界与 sqlite FULL 同级、弱耐久 NORMAL
口径远快于 duck。真阻塞仍在：真实
opencode.db 本体差分、Win/mac CI 实跑
未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，lane128 C stub、batch prepare、
sorted merge、attached 镜像未在 Win/mac
验证；lane128 为 endian 显式读、便携
C99）；真断电耐久未验（kill-9 存活本
阶段测试钉死，主库 ack 前 fsync 语义
未改）；lane128 摘要非 MAC，doc key
碰撞靠 128 位偶然界、敌手可构造碰撞
（MD5 同样已破，本地可信文件界）；旧
sidecar 首 sync 全量重差分、trust 先行
时旧 key 索引照常服务至增量删行触发
全量 sync；attached 镜像只服务 plaintext
mount，sealed mount/intent 待决/stream
形回退锁路径，main 快照对两阶段 prepared
态的既有可见性界不变；geopoly 实验性
无 oracle；全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不
支持；不声称 lion 合并门槛满足，不声称
全面超越 sqlite——build、峰值树 RSS、
delete 尾 reload 下降与 attached 不排锁
如上逐项，build 委托形、峰值树 RSS、
churn reload、ryw 进程内口径、混合长尾
仍落后。

验证：新增 test_duck_phase264（docs/PIE、
lane128 形与 framing、build 分解探针、
embedded build、persist、lookup/delete
batch、GC 形、commit fsync、尾形 reload
x4、helper spawn、fts_create 委托 x3 含
helper VmHWM/峰值树、kill-9 后 acked
create 与 ryw 行可搜、attached ryw/list/
未知 schema/未知表/写锁旁路/未提交不可见/
commit 可见/detach 后错误、batch prepare
缺失/重复/更新/非唯一键 exact、sync
mirror plaintext/卸除/sealed 拒绝/intent
拒绝/清除恢复）。phase258/262/263 的
row_key 钉同步 lane128，phase262 attached
钉改旁路。全量 test_duck_* 亲跑读数见
提交信息（OPENCODE_DUCK_DAEMON=off
口径）。TMPDIR 钉 .tmp264 并清理。

## 第二百六十五阶段（2026-12-28，攻 build 与 churn reload；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase264 后仍落后的
fts_create 委托 build（约 183-202ms，sqlite
FTS5 rebuild 当日约 103-112ms）与 churn
reload（约 19-20ms），其余守成，逐项亲测
对比 sqlite（WAL + synchronous=FULL 同耐久
口径，合成 20000 行 phase251-264 形、id
索引、body FTS），主库 ack 前 fsync 不改
（kill-9 存活测试钉死），落后如实列，不
冒充全面超越。不触发 CI、不碰真实库。
当日机器负载高（load 约 1.9-2.1）、抖动
大，读数取中位/多轮区间，跨日绝对值不可
比、只作同轮与同进程 A/B 对照。

定层读数（改前本机亲测）：embedded
build+persist 中位约 142-146ms，fts_create
委托中位约 193-234ms（多轮），峰值树约
31.5-31.9MB，churn reload 约 19.7ms/
1.17M minor words。build 分解：sync fresh
约 99-101ms/2.53M minor words（add_doc
直调约 73-77ms，fold 约 7.8ms，fold+
tokenize 约 29.6ms），encode 约 20-21ms，
persist 约 18-20ms。reload 分解：
tail-insert2000 约 4.0ms、tail-delete2000
约 5.8ms、ins+del 约 10.0ms，churn 约为
两轮之和；小 body churn 约 13.6ms（行解码
占一截），无索引 churn 约 50ms（delete_
where 全行 'D' 形，不同口径）。sqlite 同机
亲测（python sqlite3 3.45.1、WAL、
synchronous=FULL，5 轮）：插入+提交中位
约 129ms，FTS5 create+rebuild+提交中位
约 142ms（全区间 134-155ms；phase264
当日约 103-112ms，跨日不可比），
phrase+bm25 约 25.4ms，reopen+count 约
1.0ms，进程 VmHWM 约 26.4MiB。

本阶段修复：
- C scan+group（lib/duck_stubs.c
  ocaml_duck_ascii_group、lib/duck_fts.ml
  add_doc_single_col）：plain unicode61 短
  doc（<=8192B）在 C 内扫描并按折叠字节
  分组 distinct、写 token->distinct 序，
  OCaml 只逐 distinct 物化/查 cell cache；
  发射、hash、非 ASCII fallback 点与
  tokenize_ascii_span_fast 逐字一致，
  fallback 前先把 grouped distinct 种进
  slot 表使后续 token 合并而非劈 posting
  entry；distinct 超 1024 或长 doc 回流式
  扫描。sync minor words 约 2.65M ->
  约 2.37M，同进程 A/B sync 中位约
  103-107ms -> 约 99-101ms（开关
  build_group_c_enabled，混合 doc 开/关
  encode blob 逐字节相同，测试钉死）。
- 廉价 grouping hash（token_hash_of_span）：
  FNV 逐字节串行乘法换 len+首 4 折叠字节
  +末字节；内部 slot/cell-cache 放置用、
  从不持久化，span/物化/C 三路同函数，
  碰撞靠 probe 比较消解。
- C encode（ocaml_duck_encode_entries +
  ocaml_duck_sort_token_radix）：单列
  posting entry 在 C 内写 varint 形（形状
  不符回通用循环、容量不足扩容重试，字节
  不变，多列形测试钉死）；token radix
  排序 pass 移 C（序与稳定性同 OCaml
  计数排序，对 List.sort 测试钉死）。
  encode 中位约 19.6-23.1ms（抖动内守成，
  common cell C encode 约 0.49ms/2 万
  entry）；token 循环与 blob 分配仍是
  encode 主体，未打穿。
- helper GC 默认 64k/20 -> 64k/40
  （lib/duck_serve.ml maybe_bump_fts_gc）：
  交错 A/B 委托 create 中位 64k/40 约
  194ms、64k/30 约 213ms、64k/20 约
  219ms，峰值树约 31.0-31.3MB 对
  64k/20 约 32.0-32.2MB（紧 overhead
  compact 更频、瞬态定峰），代价稳态树
  约 30.0MB 对约 29.1MB。build 与峰值
  是落后项，稳态付账，明记。
- 'I' run coalesce（lib/duck_db.ml
  replay_coalesce_feed/flush）：batch 帧内
  连续同表 snapshot insert 合并一 run，
  ref 批量 push、index cache 与 change
  feed 逐 run 维护一次，顺序与结果同
  顺序 replay（含 row-count 界先落前缀
  再报错）；无索引且未 watch 时行不解码
  只跳 cell（batch/单帧/streamed 三路，
  ref 校验和照算），内容 reload 精确
  测试钉死。tail-insert minor words
  约 265k -> 约 221k。
- delete replay 削 hashtable 工作：
  coalesced run 的 deduped 透传 fast
  prepare（免第二张 seen 表）、changed
  空表跳查、maintain 单例删除直接删
  entry、batch delete 已排序跳 sort、
  replay 免 removed 过滤。tail-delete
  约 5.8ms -> 约 5.3-5.4ms。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist 中位约
  147-155ms（改前约 142-146ms，抖动内
  守成）；daemon fts_create 委托多轮中位
  约 194-248ms（GC 交错 A/B 同轮
  64k/40 约 194ms 对 64k/20 约 219ms）。
  sqlite rebuild+提交同轮中位约 142ms：
  委托形（含 ack fsync）仍慢于 sqlite，
  此项仍落后，不冒充打平；embedded 无
  ack fsync 口径不同、不作打平证据。
- 进程树 RSS：create 委托形 daemon
  VmHWM 约 5.5-5.8MB + helper VmRSS 约
  24.1-24.5MB，稳态树约 29.8-30.2MB
  （GC 40 代价，改前约 28.6-28.8MB）；
  helper 峰值 VmHWM 约 24.9-25.6MB，
  峰值树约 30.6-31.2MB（改前约
  31.5-31.9MB）。sqlite 进程约 26.4MiB
  不同口径：峰值树仍高于它，此项仍落后
  但差距收窄，稳态树反升明记。
- reload：churn reload 约 17.0-17.8ms
  （改前约 19.7ms，minor words 约
  1.17M -> 约 0.97M）；tail-insert2000
  约 3.7-4.0ms、tail-delete2000 约
  5.3-5.4ms；sqlite reopen 约 1.0ms
  不同口径仍远低。
- 守成：embedded FTS 首次（fresh load
  trust 形）约 19.4-20.0ms、repeat 约
  1.84-1.90ms，sqlite phrase+bm25 约
  25.4ms，继续反超该口径；ryw embedded
  约 0.42-0.45ms、daemon 形 ryw 精确
  （kill-9 后 acked create 与 ryw 行可搜，
  测试钉死）。混合长尾、sealed/stream
  排锁未攻，守成。

仍落后项（不掩盖）：fts_create 委托约
0.19-0.25s 仍慢于 sqlite rebuild 同轮
中位约 0.14s；峰值树 RSS 约
30.6-31.2MB 仍高于 sqlite 进程约
26.4MiB 口径，稳态树约 30MB 亦高于
phase264；churn reload 约 17-18ms 仍远
高于 sqlite reopen；ryw 搜索 daemon 形
仍高于 sqlite 进程内增量口径；混合读
IPC 常数与 list 长尾、写 ack 长尾仍
落后；sealed mount / intent 待决 /
qualified stream 仍排锁；事务/batch/
idem 内 fts_create 仍进程内 build 峰；
checkpoint 尾界 16x 不变；单写 fsync
界与 sqlite FULL 同级、弱耐久 NORMAL
口径远快于 duck。真阻塞仍在：真实
opencode.db 本体差分、Win/mac CI 实跑
未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux，C group/encode/radix stub 与
replay coalesce 未在 Win/mac 验证；stub
为便携 C99、hash 63 位回绕显式掩码）；
真断电耐久未验（kill-9 存活本阶段测试
钉死，主库 ack 前 fsync 语义未改）；
grouping hash 碰撞只影响 probe 长度、
不影响正确性，敌手构造同 hash token
可拉长单 doc 分组（distinct 上限 1024
回流式扫描封顶）；'I' run 与顺序 replay
等价性靠语义测试与全量套件，非形式
证明；geopoly 实验性无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite
——churn reload、峰值树 RSS 与 sync
分配下降如上逐项，build 委托形、峰值
树 RSS、churn reload、ryw 进程内口径、
混合长尾仍落后。

验证：新增 test_duck_phase265（docs/PIE、
hash 一致、sort 对 List.sort、C group
开/关 blob 逐字节等、多列 encode、
churn/interleave/skip-rows reload 精确、
embedded build/首次/repeat/ryw、sync
C-group A/B、encode 分解探针、churn 与
尾形 reload、fts_create 委托 x5 含
helper VmHWM/峰值树、kill-9 后 acked
create 与 ryw 行可搜；DUCK265_GC_AB=1
交错 GC A/B）。全量 test_duck_* 亲跑
读数见提交信息（OPENCODE_DUCK_DAEMON=
off 口径）。TMPDIR 钉 .tmp265 并清理。

## 第二百六十六阶段（2026-12-28，攻 build 委托与混合长尾；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase265 后仍落后的
fts_create 委托 build 与混合读写长尾，其余
守成，逐项亲测对比 sqlite（WAL +
synchronous=FULL 同耐久口径，合成 20000 行
phase251-265 形、id 索引、body FTS），主库
ack 前 fsync 不改（kill-9 存活测试钉死），
落后如实列，不冒充全面超越。不触发 CI、
不碰真实库。

定层读数（改前本机亲测，当日 fsync 抖动
大）：embedded build+persist 中位约 151ms，
委托 create 中位约 214-220ms；helper 分解
exec->bind 约 3.7-4.1ms、首帧 load+ping 约
0.6ms（load 懒、host/daemon/helper 三种 GC
下约 0.2-0.3ms，GC bump 时机不是项）、
refresh build 中位约 158-186ms，余为 daemon
registry commit fsync（当日约 18-27ms/次）
与 IPC。sync 约 105ms、encode 约 19ms
（helper GC 64k/40 下约 24ms）、persist 约
17ms。helper GC 交错 A/B：64k/40 create
中位约 220ms/峰值树约 31.1MB，128k/40 约
203ms/33.1MB，256k/80 约 188ms/34.8MB，
128k/20 约 195ms/33.6MB——大 minor 换峰值
RSS，峰值本是落后项，不换。混合长尾定层：
4 读 x200 + 2 写 x50，reader p95 约
0.7-1.2ms，writer p50 约 28-57ms、max 约
70-143ms；commit_stats 300 写 300 commit、
max batch 1、commit 合计约 5.7-8.1s——
group commit 从不合批：两写者各自顺序写，
一批 drain 到一个、另一个在 fsync 期间到达，
phase252 的 last_batch>1 gather 武装条件
永不触发，writer p50 约两倍 fsync。sqlite
同机亲测（python sqlite3、WAL、
synchronous=FULL，多轮）：rebuild+提交中位
约 143-154ms（全区间约 127-174ms），
phrase+bm25 约 25-26ms，单写 p50 约
23-34ms，mixed（线程、进程内口径）reader
p95 约 0.25-0.49ms、writer p50 约
14-25ms、writer max 约 0.77-1.66s（WAL
checkpoint 长尾），进程 VmHWM 约 26.2MiB。

本阶段修复：
- group commit contention gather
  （lib/duck_serve.ml group_write）：写排在
  active leader 后即记 contention 窗口
  （500ms），gather pause 除 last_batch>1 外
  亦由此武装，pause 默认 1.5ms、旋钮
  OPENCODE_DUCK_GC_GATHER_MS（0 关、上限
  10ms）供 A/B。交错 A/B（同轮 3 reps）：
  gather0 commits 100/100 写、max batch 1、
  writer p50 约 28.6/44.2/50.6ms、wall 约
  1882/2324/2661ms；gather1.5 commits
  52-54/100、max batch 2、writer p50 约
  37.8/29.5/27.8ms、wall 约
  2013/1674/1489ms。ack 前 fsync 不改、
  合批只共享同一次 fsync；代价是 contention
  窗口内孤写每写付 1.5ms pause，明记。
- helper 预热与 commit 重叠
  （lib/duck_serve.ml fts_create dispatch、
  lib/duck_cli.ml fts_helper_call 的
  fts_prewarm）：registry commit 前只
  spawn/connect helper、不发帧，exec+bind
  与 fsync 重叠；refresh 帧仍在 commit 后
  经普通路径发，预热失败与未预热无区别，
  预热后未 bind 时 refresh 轮询其 bind
  而不重复拉起。sealed/attached/关 helper
  时不预热。
- C ascii_group distinct 本地数组
  （lib/duck_stubs.c）：probe 不再逐 token
  逐 distinct 读 Field(scratch)，distinct
  存本地数组、scratch 末尾一次写，布局与
  fallback 语义不变；开/关 encode blob
  逐字节相同（混合 doc 测试钉死）。cell
  cache 先物理等再字符串等
  （lib/duck_fts.ml add_doc_single_col）。
- 试过并撤销：encode token 数组提前到
  estimate 前合并两次 hashtable 遍历，
  encode 读数抖动内无收益、helper 稳态
  RSS 约 +0.5MB，撤销不留。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日抖动大）：
- build：embedded build+persist 中位约
  151-153ms；daemon fts_create 委托多轮
  中位约 181-201ms（改前同日约
  214-220ms），helper refresh 中位约
  150-154ms（改前约 158-186ms）。sqlite
  rebuild+提交同日中位约 143-154ms：委托
  形（含 ack fsync）仍慢于 sqlite，此项
  仍落后，不冒充打平；embedded 无 ack
  fsync 口径不同、不作打平证据。
- 进程树 RSS：稳态树约 30.0-30.3MB、
  峰值树约 31.0-31.5MB（改前同日约
  30.0/31.0-31.4MB，守成）；sqlite 进程
  约 26.2MiB 不同口径，峰值树仍高于它，
  此项仍落后。
- 混合长尾：reader p95 约 0.63-1.46ms、
  writer p50 约 17.8-42.1ms（fsync 当日
  漂移）、writer max 约 33-98ms，commits
  52/100 写 max batch 2（改前 100/100、
  batch 1）。sqlite 线程口径 reader p95
  约 0.25-0.49ms 仍低于 duck IPC 口径，
  writer p50 约 14-25ms 仍低于 duck，
  writer max 约 0.77-1.66s 高于 duck；
  口径不同（进程内线程 vs IPC 进程），
  逐项如实列、不合成胜负。
- 守成：embedded FTS 首次约 19.2-19.8ms、
  repeat 约 1.71-1.79ms，sqlite
  phrase+bm25 约 25-26ms，继续反超该
  口径；ryw embedded 约 0.39-0.48ms、
  daemon 形 ryw 精确（kill-9 后 acked
  create 与 ryw 行可搜，测试钉死）；
  churn reload 约 17.2-17.5ms，sqlite
  reopen 不同口径仍远低。sealed/stream
  排锁未攻，守成。

仍落后项（不掩盖）：fts_create 委托约
0.18-0.20s 仍慢于 sqlite rebuild 同日
中位约 0.14-0.15s；峰值树 RSS 约
31.0-31.5MB、稳态树约 30.0-30.3MB 仍
高于 sqlite 进程约 26.2MiB 口径；churn
reload 约 17-18ms 仍远高于 sqlite
reopen；混合 reader p95 与 writer p50
仍高于 sqlite 进程内口径（writer max
低于其 checkpoint 长尾）；ryw 搜索
daemon 形仍高于 sqlite 进程内增量口径；
sealed mount / intent 待决 / qualified
stream 仍排锁；事务/batch/idem 内
fts_create 仍进程内 build 峰；checkpoint
尾界 16x 不变；单写 fsync 界与 sqlite
FULL 同级、弱耐久 NORMAL 口径远快于
duck。真阻塞仍在：真实 opencode.db
本体差分、Win/mac CI 实跑未清，先于
性能。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux）；真断电耐久
未验（kill-9 存活本阶段测试钉死，主库 ack
前 fsync 语义未改）；geopoly 实验性无
oracle；全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不支持；
不声称 lion 合并门槛满足，不声称全面超越
sqlite——委托 build、峰值树 RSS、churn
reload、混合 reader/writer p50 仍落后，
gather 合批与预热重叠如上逐项。gather
窗口内孤写付 pause、contention 判定为
启发式（排队即证明并发），非形式保证；
预热 helper 在 commit 失败时闲置至 idle
退出，不写库文件。

验证：新增 test_duck_phase266（docs/PIE、
C group 开/关 blob 逐字节等、embedded
build/首次/repeat/ryw、load 三 GC 分解、
sync/encode/persist 分解、churn reload、
helper bind/ping/refresh 分解、fts_create
委托 x5 含 helper VmHWM/峰值树、kill-9 后
acked create 与 ryw 行可搜、mixed 4 读
2 写 x3 含 commit_stats 与 ryw 精确；
DUCK266_GC_AB=1 交错 GC A/B、
DUCK266_MIXED_AB=1 交错 gather A/B）。
全量 test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp266 并清理。

## 第二百六十七阶段（2026-12-28，攻 build 委托与 churn reload；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase266 后仍落后的
fts_create 委托 build 与 churn reload，其余
守成，逐项亲测对比 sqlite（WAL +
synchronous=FULL 同耐久口径，合成 20000 行
phase251-266 形、id 索引、body FTS），主库
ack 前 fsync 不改（kill-9 存活测试钉死），
落后如实列，不冒充全面超越。不触发 CI、
不碰真实库。

定层读数（改前本机亲测）：embedded
build+persist 中位约 142-150ms，sync fresh
约 99-108ms（fold 约 7.7ms、fold+digest+key
约 15.2ms，余为 add_doc/seen/fingerprint），
encode 约 19-21ms，helper refresh 中位约
153-163ms，daemon fts_create 委托中位约
199-213ms。churn reload（2000 插入+2000
keyed 删除 x2，journal 8000 帧约 1.05MB）
约 17.1-17.6ms；变体分解：insert-tail
（4000 插入）带索引约 7.9ms、无索引约
4.4ms，delete-tail（4000 基表 keyed 删除）
约 12.3-13.1ms。sqlite 同机亲测（python
sqlite3 3.45.1、WAL、synchronous=FULL）：
FTS5 create+rebuild+提交 7 轮中位约
151ms（区间约 130-210ms），phrase+bm25
约 26.3ms，churn 后 reopen+count 约
0.74ms，mixed 线程口径 reader p95 约
0.22-0.28ms、writer p50 约 26-36ms、
writer max 约 1.46-2.07s，进程 VmHWM 约
26.1MiB。

本阶段修复：
- C stubs 开 -O2（lib/dune）：dune
  foreign_stubs 的 flags 替换了编译器默认，
  stubs 一直以 -O0 构建，FTS build 扫描、
  sidecar encode、lane64/128 与 checksum
  循环全未优化。加 -O2 后 sync 约 101 ->
  约 75ms、encode 约 20 -> 约 13ms（同轮
  A/B），duck 二进制约 +39KiB，进程树 RSS
  噪声内不变。C 代码为 portable C99，
  全量 test_duck_* 亲跑验证（见提交信息）。
- add_doc distinct 与 cell 解析合并
  （lib/duck_fts.ml add_doc_single_col）：
  C grouping 后 canonical token 复用与 cell
  cache 解析原是两遍 distinct 循环，第二遍
  重探第一遍刚比过的 cache slot；现同一遍
  解析 cell 存 build_dcell，fallback 新
  distinct 仍走 header 遍。posting header
  内联 pack，build_dtok 不再逐 doc 清空
  （读界为当前 doc 的 build_nd 且用前覆写，
  保留的是 postings 已持有的 canonical
  token；build_dbuf 仍清，防 encode trim
  换下的 buffer 被 scratch 保留）。
- encode doc 段 C 化（lib/duck_stubs.c
  ocaml_duck_encode_docs、lib/duck_fts.ml
  encode_docs_c，knob
  encode_docs_c_enabled 供 A/B/回滚）：
  compact key 的 hex 解码与 len/ord varint
  在 C 写，raw key/非法形返回 -1 走原
  OCaml 循环、容量不足 -2 扩容重试；
  blob 与 OCaml 循环逐字节相同（20k 形与
  raw+compact 混合形测试钉死）。stubs
  无 -O 时每 doc 35 次函数调用曾使 C 形
  慢约 7ms，hex 表与 varint 已手工内联，
  -O2 后 direct 约 0.55ms/20k doc。
- replay 表名/键列缓存（lib/duck_db.ml
  replay_coalesce）：coalesce run 内缓存
  上一帧的表名/表记录与键列，churn 尾
  数千一帧一 op 不再逐帧分配名字串与
  扫 db.tables；每次 flush 清缓存，flush
  是非 coalesce op（drop/create/batch/
  streamed 帧）能在帧间替换表记录的唯一
  点，缓存记录不出 run。截断/未知表错误
  与顺序解码逐字同。insert run flush 的
  overlay 表按 run 长预尺寸；keyed run
  重复检测改开放寻址 arena（尾字节
  hash，顺序键不聚集；头字节采样曾使
  探针二次方，已改并明记）。
- replay offset-delete 快路径（lib/
  duck_db.ml keyed_replay_offset_delete）：
  checksum 已验的删除帧若键全经持久化
  sorted segment 解析（空 overlay、无
  hash cache 的 batch probe 形），只取
  offset 落墓碑，不再 fetch+解码每个
  old row（delete-tail 的主要成本）。
  replay 下 old row 只喂 watched 变更
  流与 session_message 索引，两者均排除
  在外；键索引的 grouped overlay 按键
  维护，其余索引 cache 直接丢弃（丢
  cache 恒安全）。计数/重复校验与消息
  同 batch prepare；live 批次不走此路。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机；当日漂移大）：
- build：embedded build+persist 中位约
  111-117ms（改前约 142-150ms）；sync
  fresh 约 70-77ms，encode 约 12-14ms
  （docsC 开约 12.0-13.7ms、关约
  13.7-13.9ms 交错 A/B），persist 约
  15.5-16.1ms。helper refresh 中位约
  120-130ms（改前约 153-163ms）；daemon
  fts_create 委托多轮中位约 147-188ms
  （定稿轮约 163ms，改前同日约
  199-213ms）。sqlite rebuild+提交同日
  中位约 151ms：委托形（含 ack fsync）
  仍慢于 sqlite 中位，此项仍落后，不
  冒充打平；embedded/helper 无 ack
  fsync 口径不同、不作打平证据。
- churn reload：约 15.7-18.4ms 多轮，
  与改前约 17.1-17.6ms 区间重叠，
  本形未见稳定改善，如实列；变体
  insert-tail 约 6.7-6.9ms（改前约
  7.9ms）、无索引约 3.9-4.4ms，
  delete-tail 约 6.7-10.4ms（改前约
  12.3-13.1ms，offset-delete 快路径）。
  sqlite reopen 约 0.74ms 不同口径
  （checkpoint 后开库 vs journal 尾
  重放）仍远低，此项仍落后。
- 进程树 RSS：稳态树约 29.8-30.2MB、
  峰值树约 31.0-31.2MB（守成，-O2
  体积代价未进树 RSS 噪声外）；sqlite
  进程约 26.1MiB 不同口径，峰值树仍
  高于它，此项仍落后。
- 守成：embedded FTS 首次约
  18.2-18.5ms、repeat 约 1.71-1.77ms，
  sqlite phrase+bm25 约 26.3ms，继续
  反超该口径；ryw embedded 约
  0.40-0.47ms，daemon 形 ryw 精确
  （kill-9 后 acked create 与 ryw 行
  可搜，测试钉死）。混合长尾 reader
  p95 约 0.54-1.39ms、writer p50 约
  16-40ms、writer max 约 33-88ms，
  commits 52-53/100 写 max batch 2；
  sqlite 线程口径 reader p95 约
  0.22-0.28ms 仍低于 duck IPC 口径，
  writer max 约 1.46-2.07s 高于 duck。
  sealed/stream 排锁未攻，守成。

仍落后项（不掩盖）：fts_create 委托
多轮中位约 0.15-0.19s 仍慢于 sqlite
rebuild 同日中位约 0.15s；峰值树 RSS
约 31.0-31.2MB、稳态树约
29.8-30.2MB 仍高于 sqlite 进程约
26.1MiB 口径；churn reload 约
16-18ms 仍远高于 sqlite reopen，
本阶段该形未稳定改善（delete-tail
变体已降）；混合 reader p95 仍高于
sqlite 进程内口径（writer max 低于
其 checkpoint 长尾）；ryw 搜索
daemon 形仍高于 sqlite 进程内增量
口径；sealed mount / intent 待决 /
qualified stream 仍排锁；事务/
batch/idem 内 fts_create 仍进程内
build 峰；checkpoint 尾界 16x 不变；
单写 fsync 界与 sqlite FULL 同级、
弱耐久 NORMAL 口径远快于 duck。
真阻塞仍在：真实 opencode.db 本体
差分、Win/mac CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序
未验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux；-O2 旗标在 MSVC 形工具链未验）；
真断电耐久未验（kill-9 存活本阶段
测试钉死，主库 ack 前 fsync 语义未
改）；geopoly 实验性无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称
lion 合并门槛满足，不声称全面超越
sqlite——委托 build、峰值树 RSS、
churn reload、混合 reader p95 仍落后，
-O2 与 offset-delete 等如上逐项。
offset-delete 只在 replay 且非 watched/
非 session_message 索引形启用，其余
形走原路径；表名缓存以 flush 为界。

验证：新增 test_duck_phase267（docs/PIE、
fold/digest/sync/encode 分解、encode
docsC 开/关 blob 逐字节等含 raw 形、
embedded build/首次/repeat/ryw、churn
与 insert/delete-tail 变体 reload 及
精确性、双表交替 churn reload、
helper bind/ping/refresh 分解、
fts_create 委托 x5 含 helper VmHWM/
峰值树、kill-9 后 acked create 与 ryw
行可搜、mixed 4 读 2 写 x3 含
commit_stats 与 ryw 精确）。全量
test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp267 并清理。

## 第二百六十八阶段（2026-12-28，攻 build 委托与 churn reload；其余守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。本阶段攻 phase267 后仍落后的
fts_create 委托 build 与 churn reload，其余
守成，逐项亲测对比 sqlite（WAL +
synchronous=FULL 同耐久口径，合成 20000 行
phase251-267 形、id 索引、body FTS），主库
ack 前 fsync 不改（kill-9 存活测试钉死），
落后如实列，不冒充全面超越。不触发 CI、
不碰真实库。

定层读数（改前本机亲测）：委托 create 中位
约 163ms，helper refresh 中位约 125ms
（ensure-sync 约 91-96ms、persist-encode
约 22-24ms，其中 token 排序段约 11ms），
daemon 单写 row_put ack 约 24-30ms（commit
fsync 本机约 23-27ms，串行在 build 之前）。
churn reload 约 17.3-17.9ms；flush 占约
9.3ms/轮（keyed run 约 7.5ms，其中 overlay
删除 checksum 验证约 5ms/轮计时口径、跳过
验证探针约省 2.1ms），帧解码+校验约 8ms。
sqlite 同机亲测（python sqlite3 3.45.1、WAL、
synchronous=FULL）：FTS5 create+rebuild+提交
7 轮中位约 129ms（区间约 103-146ms，当日
漂移大；phase267 同日中位约 151ms），
phrase+bm25 约 25.9ms，churn 后
reopen+count 约 0.63ms，进程 VmHWM 约
26.2MiB。

本阶段修复：
- build/commit 重叠（lib/duck_serve.ml
  dispatch、lib/duck_cli.ml fts_helper_call、
  lib/duck_fts.ml build_explicit/
  refresh_deferred/ensure_index_def）：新建
  索引（changed）时 daemon 先把显式定义
  build 帧发给 helper，再做 registry commit，
  build（约 115ms）与 commit fsync（约
  25ms）重叠；helper 从已 ack 的源行 sync、
  sidecar persist 抑制（registry 未落盘前
  不落 sidecar），commit 后 deferred refresh
  以 post-commit trust stat persist（delta-0
  incremental 分支升级 trust_stat，fingerprint
  精确、trust 重新证明 db=文件）。ack 仍等
  fsync 与 build+persist 两者，耐久与失败
  回滚 registry 的 all-or-nothing 不变；
  build 帧错误由 post-commit refresh 对已
  提交文件重试并以其回复为准；begin 拒绝/
  失败（helper 关、sealed、attached、spawn
  失败）回退 phase266 prewarm +
  commit-then-refresh，wait 传输失败回退
  进程内 refresh。changed=false（已存在
  索引）走原路径。helper mutex 跨 commit
  持有，其他 helper op 阻塞形态与原 refresh
  持锁一致。OPENCODE_DUCK_FTS_BUILD_OVERLAP=off
  为 A/B/回滚开关。重启后首搜约 2.8ms
  （trust 命中）与精确性、幂等重建、坏列
  错误后重建均测试钉死。
- encode token 排序 index 化（lib/
  duck_stubs.c ocaml_duck_sort_token_index、
  lib/duck_fts.ml sort_token_array，knob
  sort_index_enabled）：radix pass 只移动
  int 索引（flat 立即数数组、直写无写屏障），
  不再逐 pass 对 tuple 条目 caml_modify；
  排序后一次 permute。blob 与旧形逐字节
  相同（20k 形测试钉死）。
- row digest/key C 化（lib/duck_stubs.c
  ocaml_duck_row_digest/ocaml_duck_key_of_digest、
  lib/duck_fts.ml，knob digest_c_enabled）：
  framing+lane128 一遍 C 完成、hex key C
  生成；framing 字节、digest、key 与 OCaml
  形逐字节相同（null/int/负数/min-int/长
  文本/空行形状测试钉死，scratch 不足时
  扩容重试）。sync minor 分配约 -100k
  words/轮，时间收益在噪声内（如实列）。
- churn overlay 删除验证 C batch 化（lib/
  duck_stubs.c ocaml_duck_ov_verify_batch、
  lib/duck_db.ml ov_batch_delete_refs_sorted，
  knob ov_verify_c_enabled）：merge walk 与
  失败形状（无匹配 offset、重复 targeted、
  长度/checksum 不符、剩余未匹配）与 OCaml
  walk 逐项相同，matched 行 cell 编码入
  scratch 后四路 FNV 链交错跑 ILP；失败仍
  回退 sequential 路径、零 mutation。
- 诊断计时（DUCK268_TIMING=1，stderr，
  默认关）：ensure-sync/encode 分段/persist/
  replay flush/keyed apply 分段累计，供后续
  阶段定层；不改变语义。

逐项对比读数（亲测，中位数/多轮区间，合成
数据，同机；当日漂移大）：
- build：委托 create 交错 A/B overlap 开
  中位约 135.2ms、关约 163.9ms；定稿轮
  中位约 121.8-128.4ms。sqlite rebuild+提交
  同日中位约 129ms（区间约 103-146ms）：
  委托形已到 sqlite 中位附近、区间重叠，
  不声称稳定反超。helper refresh 中位约
  116.9-120.1ms，embedded build+persist 约
  104.4ms、sync fresh 约 72.4ms、encode 约
  11.8ms（sortIdx 交错 A/B 关约
  12.0-12.5ms、开约 11.6-11.9ms；helper 内
  encode 约 22 -> 约 19.4-20.0ms）、persist
  约 16.5ms。row_put ack 约 24-30ms 不变
  （fsync 地板，sqlite FULL 同级）。
- churn reload：约 15.9-16.4ms 多轮（改前
  约 17.3-17.9ms）；ovVerify 交错 A/B 关约
  16.9-17.3ms、开约 15.9-16.0ms。变体
  insert-tail 约 7.0ms、无索引约 4.0ms、
  delete-tail 约 9.2ms。sqlite reopen 约
  0.63ms 不同口径（checkpoint 后开库 vs
  journal 尾重放）仍远低，此项仍落后。
- 进程树 RSS：稳态树约 30.0-30.4MB、峰值
  树约 31.0-31.5MB（overlap 开略高约
  0.3-0.5MB）；sqlite 进程 VmHWM 约
  26.2MiB 不同口径，峰值树仍高于它，
  此项仍落后。
- 守成：embedded FTS 首次约 19.7ms、
  repeat 约 1.72ms，sqlite phrase+bm25 约
  25.9ms，继续反超该口径；ryw embedded 约
  0.48ms，daemon 形 ryw 精确（kill-9 后
  acked create 与 ryw 行可搜，测试钉死）。
  混合长尾 reader p95 约 0.45-0.90ms、
  writer p50 约 33.8-37.2ms、writer max 约
  79-99ms；sqlite 线程口径 reader p95 仍
  低于 duck IPC 口径。sealed/stream 排锁
  未攻，守成。

仍落后项（不掩盖）：委托 build 多轮中位约
0.12-0.14s 与 sqlite rebuild 同日中位约
0.13s 区间重叠，未稳定反超；峰值树 RSS 约
31.0-31.5MB、稳态树约 30.0-30.4MB 仍高于
sqlite 进程约 26.2MiB 口径；churn reload 约
16ms 仍远高于 sqlite reopen；混合 reader
p95 仍高于 sqlite 进程内口径（writer max
低于其 checkpoint 长尾）；ryw 搜索 daemon
形仍高于 sqlite 进程内增量口径；sealed
mount / intent 待决 / qualified stream 仍
排锁；事务/batch/idem 内 fts_create 仍
进程内 build 峰且不重叠；checkpoint 尾界
16x 不变；单写 fsync 界与 sqlite FULL
同级、弱耐久 NORMAL 口径远快于 duck。
真阻塞仍在：真实 opencode.db 本体差分、
Win/mac CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥）；FTS 真实语料同序未验、CJK 为
超集偏离；Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux；overlap 的
socket/mutex 语义与 C stub 在 MSVC 形工具链
未验）；真断电耐久未验（kill-9 存活本阶段
测试钉死，主库 ack 前 fsync 语义未改，
overlap 不提前 ack、sidecar 在 registry
落盘前抑制 persist）；geopoly 实验性无
oracle；全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不支持；
不声称 lion 合并门槛满足，不声称全面超越
sqlite——委托 build 未稳定反超、峰值树
RSS、churn reload、混合 reader p95 仍落后，
overlap 与 batch verify 等如上逐项。
overlap 只对新建索引的 plain write 路径
启用，changed=false 与事务/batch/idem 形
走原路径。

验证：新增 test_duck_phase268（docs/PIE、
fold/digest/sync/encode 分解、digest/key/
sortIdx C 开/关逐字节等、embedded build/
首次/repeat/ryw、churn 与 insert/delete-tail
变体 reload 及精确性、ovVerify 交错 A/B、
双表交替 churn reload、helper bind/ping/
refresh 分解、fts_create 委托 x5 含 helper
VmHWM/峰值树、overlap 交错 A/B
（DUCK268_OVERLAP_AB=1）、kill-9 后 acked
create 与 ryw 行可搜、重启后首搜精确/
幂等重建/坏列恢复、mixed 4 读 2 写 x3 含
commit_stats 与 ryw 精确）。全量
test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp268 并清理。

## 第二百六十九阶段（2026-12-28，lion 排序：sealed/stream 排锁与事务内 fts_create 峰、进程树 PSS；build/churn/混合守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。lion 排序并入本阶段：委托 build 已到
中位附近守成、预算门盯中位，不为稳定反超
继续抠；churn reload/混合 reader p95 守成
写明。本阶段先量 sealed/stream 排锁与事务/
batch/idem 内 fts_create 两条路径尾延迟与
峰值、确认真实路径会不会踩，再决定委托或
排锁公平/超时；进程树先量 PSS 再决定攻不
攻；checkpoint 尾界先看有没有反映到写者
max。逐项亲测对比 sqlite（WAL +
synchronous=FULL，合成 20000 行
phase251-268 形、id 索引、body FTS），主库
ack 前 fsync 不改，落后如实列，不冒充全面
超越。不触发 CI、不碰真实库。

定层读数（改前本机亲测）：sealed 主库
fts_create 中位约 214.6ms、daemon VmHWM
10.5->28.8MiB、helpers=0（helper 拒绝
sealed，build/search 全在 daemon 进程内）；
真实路径：当前 ococ 默认不设 sealed env，
明文路径不踩，但用户定调 OCOC 默认机器码
加密，启用即全踩。事务/batch/idem 内
fts_create 中位约 155.5/139.6/147.9ms，
daemon VmHWM 5.1->25.2MiB、daemon Pss 约
22.4MiB 常驻；且提交后 helper 首搜约
191-265ms、helper VmHWM 约 49.7MiB（
sidecar 无 trust stat，helper 全量 re-sync，
两代索引同驻）。真实路径：CREATE VIRTUAL
TABLE 在迁移事务/batch 内即踩。stream 排锁：
不读的慢 reader 持读锁，写者 1s 后仍阻塞、
排空后总计约 1088ms，无上界。进程树 PSS：
稳态树 Pss 约 23.4MiB（daemon 约 2.8 +
helper 约 20.6），峰值树 RSS 和约 30.4MiB
（共享页重复计约 7MiB）；sqlite 进程
VmHWM 约 23.9MiB、VmRSS 约 20.9MiB、Pss 约
18.1MiB——PSS 口径 duck 树仍高约 5.3MiB，
本阶段量清、不攻（helper 单体 Pss 已高于
sqlite 全进程）。checkpoint：混合 4 读 2 写
x3 commit_stats checkpoints=0、
checkpoint_ms=0，写者 max 约 33-90ms 来自
fsync/group commit，checkpoint 尾界未反映
到写者 max，无痛点挂着。sqlite 同日亲测
（python sqlite3 3.45.1、WAL、FULL、external
content FTS5）：create+rebuild+提交中位约
55-63ms（多轮），phrase+bm25 约 27.8ms，
churn 后 reopen+count 约 0.7-0.8ms。当日
duck 委托 create 中位约 116-151ms 多轮
漂移，与 sqlite 当日中位差距如实列（昨日
sqlite 中位约 129ms、区间 103-146ms，机器
漂移大；预算门盯中位守成）。

本阶段修复：
- sealed helper 委托（lib/duck_cli.ml
  fts_helper_call）：sealed 主库改在 session
  work file 上委托 helper（daemon 自身 FTS
  manager 本就在 work path，sidecar 落 0700
  session 目录、永不落 sealed 文件旁）；
  socket 在 work file 旁，旧 session 的残留
  helper 不可达，cleanup 删目录后 helper
  persist 失败回退进程内。spawn env 擦除
  OPENCODE_DUCK_KEY*/SEALED_MODE，helper
  不继承密钥、不重封 work file。attached
  mounts 仍拒绝（helper 看不见挂载）。
  改后 sealed create 中位约 108.6-124.2ms、
  daemon VmHWM 10.3->10.5MiB 不涨、daemon
  Pss 约 5.7MiB、首搜约 5.9ms；kill-9 后
  重启搜索精确（新 session work file 上
  helper 重建）测试钉死。
- 事务/batch/idem 提交后 trust 重落盘
  （lib/duck_serve.ml fts_built_inprocess +
  commit_gen、lib/duck_fts.ml ensure
  synced-current trust 升级、lib/duck_db.ml
  db_file_stat 证明强化）：帧内进程内 build
  的索引在提交成功后以 post-commit trust
  stat 重落 sidecar；db_file_stat 证明改为
  journal 空 + 无 overflow + 无 savepoints +
  inode/长度匹配（每次 live mutation 必
  journal、save 成功 fsync 后才清 journal
  并推进 base_len），不再要求 mutation
  stamp 为零（daemon 自身 registry 提交使
  stamp 永不为零，旧条件使 daemon 建的
  索引永远无 trust）。改后 helper 首搜约
  35ms（事务）/约 50ms（batch/idem，含
  helper spawn+load），helper VmHWM 约
  49.7->18.3MiB。事务内 build 委托不做：
  registry 未 ack、事务内 ryw 搜索靠进程内
  索引，委托需 defer 到 commit 并处理事务
  内搜索回退，峰值已量清（daemon +20MiB
  瞬态、Pss 约 22.4MiB 至 compact），挂着
  写明。
- stream 排锁发送超时（lib/duck_serve.ml
  dispatch_list）：list/stream 回复在读锁内
  写 socket，每次 write 的空闲上界
  OPENCODE_DUCK_STREAM_SEND_TIMEOUT_MS
  （默认 5000，0 关）；推进中的 reader 永不
  触发（per-syscall 非 per-stream），死
  reader 断连接（与 pass-2 分歧同形诚实
  失败）释放读锁，回复后恢复阻塞语义。
  亲测：超时关写者阻塞 >1s、排空总计约
  1112ms；超时 300ms 写者约 958ms 完成
  （含 stream 起始偏移）、不排空。
- encode pack sort（lib/duck_stubs.c
  ocaml_duck_sort_token_pack/
  sort_token_index_str、lib/duck_fts.ml
  encode 并行数组 + estimate 合并一遍、
  knob sort_pack_enabled）：token 前 8 字节
  打包 uint64 radix 排序、相邻全比较验证、
  不精确回退 index radix，blob 逐字节相同
  （20k 形测试钉死）。encode 中位约
  11.2->5.6-6.3ms（pack 交错 A/B 关约
  7.7-10.7ms、开约 5.6-5.8ms），minor words
  约 120k->100/轮。build 守成项。
- 诊断计时（DUCK269_TIMING=1，stderr，
  默认关）：sync/add_doc 分段、encode
  tokens sort、journal checksum/feed、
  batch verify/loop 累计，供后续定层；
  不改变语义。

逐项对比读数（亲测，中位数/多轮区间，合成
数据，同机；当日漂移大）：
- build 守成：委托 create 中位约
  116-151ms 多轮，sqlite rebuild 当日中位
  约 55-63ms，此项当日仍落后、预算门盯
  中位不抠。embedded build+persist 约
  105-109ms、sync fresh 约 75.6ms、encode
  约 5.6-6.3ms。sealed create 约
  108.6-124.2ms（改前约 214.6ms）；事务/
  batch/idem create 约 139.6-176.0ms 多轮
  （含提交后 trust 重落盘约 encode 一遍）。
- churn reload 守成：约 15.7-16.8ms 多轮，
  sqlite reopen 约 0.7-0.8ms 不同口径仍远
  低，此项仍落后、守成写明。
- 混合守成：reader p95 约 0.40-0.92ms、
  writer p50 约 16.1-32.5ms、writer max 约
  32.6-90.4ms，checkpoints=0/
  checkpoint_ms=0；sqlite 线程口径 reader
  p95 仍低于 duck IPC 口径。
- 进程树 PSS：稳态树 Pss 约 23.4MiB、峰值
  树 RSS 和约 30.4-30.6MiB；sqlite 进程
  Pss 约 18.1MiB、VmHWM 约 23.9MiB。PSS
  口径仍高约 5.3MiB，本阶段不攻。
- 守成：embedded FTS 首次/repeat/ryw 与
  phrase 口径见测试 bench 行，sqlite
  phrase+bm25 约 27.8ms。

仍落后项（不掩盖）：委托 build 当日中位
高于 sqlite rebuild 当日中位；进程树 PSS
约 23.4MiB 仍高于 sqlite 进程约 18.1MiB；
churn reload 约 16ms 仍远高于 sqlite
reopen；混合 reader p95 仍高于 sqlite
进程内口径；事务/batch/idem 内 fts_create
仍进程内 build（daemon 瞬态峰约 25.2MiB、
Pss 约 22.4MiB 至 compact），委托挂着；
attached mounts 的 FTS 仍进程内；qualified
stream 与 sealed mount 仍排锁（stream 发送
超时只界死 reader，慢推进 reader 仍持读锁
至 stream 结束）；intent 待决不变；
checkpoint 尾界 16x 不变（本阶段混合形未
触发）；单写 fsync 界与 sqlite FULL 同级。
真阻塞仍在：真实 opencode.db 本体差分、
Win/mac CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体差分
未满足（合成数据，未跑模型，未碰真实库/
真实密钥，sealed 用合成 machine id）；FTS
真实语料同序未验、CJK 为超集偏离；
Windows/macOS 真机未验（CI 草案未实跑，
本阶段只验 Linux；SO_SNDTIMEO 与 C stub
在 MSVC 形工具链未验）；真断电耐久未验
（sealed kill-9 重启搜索本阶段测试钉死，
主库 ack 前 fsync 语义未改，trust 重落盘
在 commit 成功后、失败只丢 helper 信任）；
geopoly 实验性无 oracle；全量 runtest 未
跑（本地只跑 test_duck_*）；多机共享同一
库文件不支持；不声称 lion 合并门槛满足，
不声称全面超越 sqlite——build 当日中位、
进程树 PSS、churn reload、混合 reader p95
仍落后，sealed/stream/事务峰如上逐项。

验证：新增 test_duck_phase269（docs/PIE、
embedded build/sync/add_doc 分解、encode
pack 交错 A/B 与 blob 逐字节等、first/
repeat/ryw、churn reload 精确、委托
create x5 含树 PSS、txn/batch/idem/sealed
create x3 含 daemon VmHWM/Pss/helper 峰与
首搜、sealed kill-9 重启搜索、stream
慢 reader 超时关/开写者阻塞、mixed 4 读
2 写 x3 含 commit_stats）。全量
test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp269 并清理。

## 第二百七十阶段（2026-12-28，lion 排序：每进程 PSS 拆分先行、attached FTS 量峰、build harness 钉死；事务内峰守成，保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。lion 排序：先做每进程 PSS 拆分
（ococ 本体/reader/daemon/helper 各多少、
heap/文件页各多少）再定招，没拆分不攻；
事务内峰挂着守成、不动 ack 语义；attached
FTS 先量峰再定；build harness 先钉（预热
轮次固定、多次取中位、loadavg 记录）否则
中位不可比。逐项亲测对比 sqlite（WAL +
synchronous=FULL，合成 20000 行
phase251-269 形、id 索引、body FTS），主库
ack 前 fsync 不改，落后如实列，不冒充全面
超越。不触发 CI、不碰真实库。

PSS 拆分定层（改前/改后同形亲测，
smaps_rollup + smaps 按映射聚合 anon/file
Pss；共享文本页的 PSS 随同驻进程数浮动，
给区间）：ococ 本体（acp 空闲、合成
HOME）Pss 约 51-64MiB、VmHWM 约 88.7MiB、
Anonymous 约 42-46MiB、file_Pss 约
26.1MiB——本体大头不在 duck 树内。
reader（row_get 后）Pss 约 2.6MiB（anon
约 0.6 + file 约 2.0）、VmHWM 约 4.3MiB。
daemon 空闲 Pss 约 2.2-2.5MiB（anon 约
0.9 + file 约 1.3-1.6）、VmHWM 约
5.1-5.5MiB。helper build 后热态 Pss 约
21.9-22.2MiB（anon 约 20.6 + file 约
1.3-1.5、Private_Dirty 约 21.6MiB），是
进程树 PSS 差距的全部来源：materialized
索引（posting cells + docs 图 + build
scratch）常驻。同一索引 sidecar lazy
解码形 helper Pss 约 14.3-15.2MiB（anon
约 13.0-13.6）；空 manager 地板约
3.2-3.6MiB（anon 约 1.9 + file 约 1.4）。
sqlite 同日同 harness（python sqlite3
3.45.1、WAL、FULL、external content
FTS5、预热 2 + 测 5 中位）：rebuild 中位
约 95.3ms、phrase+bm25 约 25.8ms、点查
约 0.005ms、reopen+count 约 0.88ms；
进程（含 python 解释器）Pss 约 17.4MiB、
VmHWM 约 23.6MiB、Anonymous 约 12.0MiB。
build harness 钉死：委托 create 预热 2
轮丢弃 + 测 5 轮取中位、loadavg 记录
（本阶段两轮 loadavg 约 1.0-1.7），中位
约 112.3/122.4ms，仍高于 sqlite rebuild
当日中位约 95.3ms，此项仍落后、守成。

attached FTS 量峰（A/B 同形）：helper 关
（旧进程内路径）create 约 237.5ms、
daemon VmHWM 约 5.1->23.5MiB、空闲后
daemon Pss 约 16.7MiB；委托后 rw/ro
create 约 109.5-159.5ms 多轮、daemon
VmHWM 涨幅约 0.3MiB、树地板 Pss 约
5.7-6.0MiB。FTS 注册表与源表皆主
schema（无 qualified FTS 形），挂载不
改变 helper 在主文件/sealed work file
上构建与搜索的内容，dirty 与事务/
batch/idem 拒绝不变。

本阶段修复：
- idle demote（lib/duck_fts.ml
  demote_idle/demote_materialized、
  lib/duck_cli.ml helper 空闲片、
  lib/duck_serve.ml 提交后）：materialized
  索引在 helper 首个空闲片（0.25s 切片）
  demote 回 sidecar lazy 形并 compact，
  只在 sidecar 已 persist 且无
  suppress/deferred persist 欠账时；
  lazy 形再空闲满
  OPENCODE_DUCK_FTS_DEMOTE_IDLE_MS
  （默认 2000，0 关）后 demote 到空
  manager 地板。daemon 事务/batch/idem
  提交后 trust 重落盘后同样 demote
  （daemon Pss 约 22.4->约 6.0MiB，余下
  为常驻 db 行与 heap 松弛），plain
  create 回退进程内 refresh 后亦 demote。
  OPENCODE_DUCK_FTS_DEMOTE=off 关
  （A/B/回滚）。代价明列：空闲 demote
  后首搜付 sidecar decode 约
  30.3-33.7ms（中位约 31.1ms），repeat
  约 3.0ms，热搜约 5.3-6.7ms；间隔超过
  2s 的搜索每次付 decode，sqlite phrase
  约 25.8ms 每次付——此形 duck 略慢。
- attached FTS 委托（lib/duck_cli.ml
  fts_helper_call 去掉 attached 拒绝）：
  rw/ro 挂载 create/search/ryw/detach
  精确，kill-9 后重启重挂搜索精确
  （测试钉死）。

逐项对比读数（亲测，中位数/多轮区间，
合成数据，同机）：
- 进程树 PSS：热态（build+search 后）
  约 24.4-24.9MiB 仍高于 sqlite 进程约
  17.4MiB；空闲 demote 后地板中位约
  5.8MiB（daemon 约 2.5 + helper 约
  3.3）；decode 搜索后 lazy 常驻树约
  17.0-17.9MiB，与 sqlite 约 17.4MiB
  同级；长空闲（>2s）回地板约
  5.7-6.5MiB，helper 空闲退出（默认
  10s）后只剩 daemon 约 2.5MiB。热态峰
  仍落后，稳态/空闲已反超，不混报。
- build 守成：委托 create 中位约
  112.3/122.4ms（钉死 harness 两轮），
  sqlite rebuild 约 95.3ms，仍落后。
- 搜索：热约 5.3-6.7ms、repeat 约
  3.0ms 反超 sqlite phrase 约 25.8ms；
  空闲后首搜 decode 约 31.1ms 略落后。
- attached：委托 create 约
  109.5-159.5ms、daemon 平；旧进程内
  约 237.5ms、daemon 峰约 23.5MiB。
- 事务内峰守成（不动 ack 语义）：txn
  create 中位约 179.0-292.3ms 多轮漂移、
  daemon VmHWM 约 24.9-25.2MiB 瞬态峰
  不变；提交后 daemon demote，树（搜
  后 lazy helper）约 20.4MiB。
- churn reload/混合守成：沿 phase269
  同形读数（reload 约 16.2ms 对 sqlite
  reopen 约 0.88ms 当日、reader p95 约
  0.63-0.92ms），本阶段未重测、仍落后。

仍落后项（不掩盖）：build 中位仍高于
sqlite rebuild 当日中位；进程树热态 PSS
约 24.4-24.9MiB 仍高于 sqlite 约
17.4MiB（空闲地板与 lazy 常驻已同级/
反超，峰未清）；空闲后首搜 decode 约
31.1ms 略高于 sqlite phrase；churn
reload 仍远高于 sqlite reopen；混合
reader p95 仍高于 sqlite 进程内口径；
事务/batch/idem 内 fts_create 仍进程内
build（daemon 瞬态峰约 25.2MiB，委托
挂着）；qualified stream 与 sealed
mount 仍排锁（stream 发送超时只界死
reader）；intent 待决不变；checkpoint
尾界 16x 不变；单写 fsync 界与 sqlite
FULL 同级。真阻塞仍在：真实
opencode.db 本体差分、Win/mac CI 实跑
未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序未
验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux）；真断电耐久未验（attached
委托 kill-9 重启搜索本阶段测试钉死，
主库 ack 前 fsync 语义未改，demote 只
丢内存副本、sidecar 已 persist 才
demote）；geopoly 实验性无 oracle；
全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不
支持；不声称 lion 合并门槛满足，不
声称全面超越 sqlite——build 中位、树
热态 PSS、空闲后首搜、churn reload、
混合 reader p95 仍落后，PSS 拆分与
attached/txn 峰如上逐项。

验证：新增 test_duck_phase270（docs/
PIE、demote 单元、reader/daemon/helper/
ococ 本体 PSS 拆分、钉死 harness 预热
2+测 5 中位含 loadavg、load-only、
attached rw/ro 委托 + helper 关 A/B +
kill-9 重启、空闲周期 hot/demoted/
lazy/lazy-demoted、txn 峰守成）。全量
test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp270 并清理。

## 第二百七十一阶段（2026-12-28，lion 排序：helper 热态峰先行——sidecar mmap 按需 fault / postings packed 不解码、权衡曲线定 demote 阈值；build 中位拆阶段第二；churn reload 守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。lion 排序调整：先攻 helper 热态峰，
sidecar mmap 按需 fault / postings packed
不解码，量峰值与首搜延迟权衡曲线定 demote
阈值，先拆 heap 索引结构与文件页各多少；
build 中位第二，先拆阶段耗时；churn
reload 守成。逐项亲测对比 sqlite（WAL +
synchronous=FULL，合成 20000 行
phase251-270 形、id 索引、body FTS，预热
2 + 测 5 中位），主库 ack 前 fsync 不改，
落后如实列，不冒充全面超越。不触发 CI、
不碰真实库。

heap/文件页拆分（亲测，合成 20000 行）：
db 本体加载 live 约 0.06MiB（分段懒加载，
行不驻留）。materialized 索引 live 约
12.38MiB、搜索后约 13.52MiB（scratch 池
约 1.14MiB），heap 约 22.51MiB；其中
posting words 940000（约 7.17MiB，容量
约 7.53MiB）为最大块，docs 记录+key+
docs_by_id 约 2.44MiB，单例 token 的
cell/buf/token/hash 开销约 1.9MiB。helper
热态 Pss 约 22.3MiB（Anonymous 约
21.2MiB、Shared_Clean 约 3.4MiB），进程树
热态约 25.4MiB；sqlite 同日同 harness
（python sqlite3 3.45.1）进程 Pss 约
19.3MiB、VmHWM 约 26.1MiB、Anonymous 约
13.4MiB。lazy 解码形 live 约 8.09MiB
（blob 约 2.18MiB + docs 约 2.44MiB +
目录数组约 0.61MiB + 已解码 postings +
scratch），空 manager 地板 live 约
0.06MiB。

本阶段修复：
- packed mmap 形（lib/duck_fts.ml
  packed_create/packed_search/
  packed_eval_leaf，lib/duck_stubs.c
  lane64_ba/lane64_ba_drop/
  madvise_dontneed_ba）：sidecar 文件
  mmap，单叶搜索（term/prefix/phrase，
  无列过滤、无 marks）直接在 packed
  varint entries 上评估，不拷贝 blob 进
  heap、不解码 docs 图、不保留解码
  postings。保留 heap 仅 token 目录
  offset 数组 + 每槽 doc len/ord int32 +
  一套评估 scratch，live 约 1.47MiB
  （materialized 的约 1/9）。创建时校验
  sidecar checksum（分块校验 + madvise
  丢已校验页）、扫 docs/token 头建 offset
  数组（扫描后 madvise 丢页），驻留回到
  按需 fault：搜索只 fault 目录二分与
  命中 token 的 entry 区间。命中条件与
  trust 证明一致（定义一致 + sidecar
  trust stat 与当前 db 文件 stat 相等 +
  sidecar stat 未变 + ord 排列校验）；
  任何疑问（trust 不符、目录未排序、
  packed 字节畸形、复杂查询形
  AND/OR/NOT/NEAR/列过滤/prefix-last
  phrase、snippet/highlight/stats）回退
  普通 ensure/解码路径，语义不分叉
  （tf 累积序、bm25 公式、(score,ord)
  序、ordinal 取行及错误与解码形逐字
  一致，差分测试钉死）。OPENCODE_DUCK_
  FTS_PACKED=off 关（A/B/回滚）。persist
  失效 packed（sidecar 已替换）。
- demote 阈值（权衡曲线定）：materialized
  索引在 8 次搜索回复后 demote 到
  packed 并 compact（helper 帧循环，
  OPENCODE_DUCK_FTS_DEMOTE_AFTER_
  SEARCHES，默认 8，0 关、1 立即），或
  首个空闲片 demote（先到者），热峰持续
  时间以搜索次数/空闲界住，稳态搜索
  突发不再无限期保留 materialized；
  空闲片 demote 同样落 packed（lazy 解码
  形亦然）；packed 形在长空闲界
  （OPENCODE_DUCK_FTS_DEMOTE_IDLE_
  MS，默认 2000）后 demote 到空地板。
  阈值取 8 的证据：立即 demote（=1）使
  紧随的写+ryw 搜索付 sidecar 解码+全量
  streaming sync，phase260/261 ryw 中位
  约 177-221ms 破 100ms 预算；阈值 8 下
  create/search/write/ryw 序列保持驻留
  增量 sync，ryw 中位约 2.6-3.8ms 复绿。
  packed 创建失败时空闲路径仍落地板，
  after-search 路径保留 materialized。
  demote 到 packed 约 2.1-2.2ms、compact
  约 6.8-8.3ms。

权衡曲线（亲测，中位，预热 2 + 测 5，
loadavg 约 0.5-0.8；A=packed 关/空闲落
地板（phase270），B=packed+首搜后立即
demote（knob=1），C=packed+仅空闲
demote）：
- create 中位：A 约 108.1ms、B 约
  114.0ms、C 约 110.7ms（轮间漂移，
  packed 不改 create 路径）；sqlite
  rebuild 当日中位约 74.4-88.3ms 多轮，
  build 仍落后。
- burst 搜索（紧跟首搜）：A 约 3.2-3.3ms、
  B 约 13.8ms（demote+compact+packed
  评估，一次性）、C 约 3.1-3.6ms；默认
  阈值 8 下 burst 与 C 同形，第 8 次搜索
  后付 B 的一次性代价。
- 空闲 1.2s 后首搜：A 约 30.5ms
  （sidecar heap 解码）、B 约 7.1ms、
  C 约 7.0ms（packed 评估）；repeat：
  A 约 2.1ms（lazy 热）、B 约 5.4ms、
  C 约 6.7ms（packed 每搜重解 entry
  流）；sqlite phrase+bm25 约
  25.5-25.8ms。packed 首搜/空闲后搜
  反超 sqlite 与解码形，repeat 慢于
  materialized/lazy 热 repeat、仍远快于
  sqlite phrase。
- 进程树 Pss 中位：热态（build+首搜，
  burst 前口径 A/C）约 25.4MiB 仍高于
  sqlite 约 19.3MiB；B burst 后（已
  demote）约 10.5MiB、空闲稳态约
  10.5MiB、搜索后约 12.0MiB；C 空闲
  稳态约 9.0MiB、搜索后约 12.0MiB；
  A 空闲地板约 7.3MiB、解码搜索后
  lazy 驻留约 19.2MiB。helper VmHWM：
  A 约 24.9MiB、B/C 约 26.4-26.5MiB
  ——demote 创建+compact 瞬态使峰值
  RSS 略升约 1.6MiB，峰值幅度未降、
  持续时间与稳态大幅降，明列不掩盖。
- load-only 首搜（新 daemon、sidecar
  已在）：packed 开约 15.7ms、树约
  10.1MiB；packed 关约 36.5ms（解码）、
  树约 7.0MiB（空闲已落地板）。
- embedded：hot 搜索约 2.2ms、packed
  首搜约 4.9-5.3ms、packed repeat 约
  5.8-6.2ms；churn reload+packed 搜索
  中位约 9.6-9.8ms（旧口径 reload 约
  16.2ms 守成改善；sqlite reopen+count
  约 1.0ms 不同口径仍远低，此项仍
  落后）。

build 阶段拆分（亲测，诊断计时
DUCK268/269_TIMING，委托 create 形）：
ensure-sync 约 88-99ms 为大头，其中
sync-pre（行 digest/key/指纹）约
8-9ms、add-group-c（C 分词分组）约
16.5-17.2ms、add-resolve（distinct
解析/cell 定位）约 19.5-20.7ms、
add-append 约 7.1-7.5ms、add-tail 约
5.0-5.6ms，余为行 fold/解码；encode
约 9.9-14.3ms（estimate 约 1.6-2.7ms、
docs 约 4.8ms 增量、token 排序约
1.65-1.85ms、entries 约 3.5ms）；
persist 总约 12.6-19.1ms（写盘+
checksum 约 2.7-4.8ms，sidecar 无
fsync）；委托往返/spawn/load 与 registry
commit fsync 与 build 重叠，余量约
5-8ms。GC knob 曲线（64k minor）：
overhead 20 create 中位约 129.6ms、
40 约 111.4ms、80 约 109.5ms（漂移
内），80 稳态树更高，保持 64k/40
默认不变。本阶段未改 build 热路径，
build 中位仍落后 sqlite rebuild。

仍落后项（不掩盖）：build 中位仍高于
sqlite rebuild 当日中位；进程树热态
PSS 约 25.4MiB 与 helper VmHWM 约
26.5MiB 仍高于 sqlite 约 19.3/26.1MiB
（稳态/空闲后/搜索后树已低于 sqlite，
峰值幅度未清）；packed repeat 慢于
materialized repeat；burst 第二搜付
demote+compact 约 13.8ms 一次性；
churn reload 仍远高于 sqlite reopen；
混合 reader p95 仍高于 sqlite 进程内
口径（本阶段未重测）；事务/batch/idem
内 fts_create 仍进程内 build（daemon
瞬态峰，提交后 demote 到 packed）；
qualified stream 与 sealed mount 仍
排锁；intent 待决不变；checkpoint
尾界 16x 不变；单写 fsync 界与 sqlite
FULL 同级。真阻塞仍在：真实
opencode.db 本体差分、Win/mac CI 实跑
未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序未
验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux；mmap/madvise 在 Windows 形未验，
madvise 为 no-op 回退、packed 创建失败
回退解码）；sealed 形 packed 命中未
专项验（trust 不符即回退解码，语义
精确性由回退保证）；sidecar 被外部
原地截断时 mmap 有 SIGBUS 界（persist
走 rename 替换不原地截断，与 sqlite
mmap 同级）；真断电耐久未验（packed
kill-9 重启搜索本阶段测试钉死，主库
ack 前 fsync 语义未改，packed 只读
cache、checksum+trust 校验后才服务）；
geopoly 实验性无 oracle；全量 runtest
未跑（本地只跑 test_duck_*）；多机
共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越
sqlite——build 中位、树热态 PSS/
VmHWM、churn reload、混合 reader p95
仍落后，packed repeat/burst 代价如上
逐项。

验证：新增 test_duck_phase271（docs/
PIE、heap 组件拆分、packed 差分
term/prefix/phrase/initial/weights/
limit 与复杂形/snippet 回退、损坏
sidecar 回退、churn reload、A/B/C
demote 权衡曲线钉死 harness 预热
2+测 5 中位含 loadavg、GC knob 曲线、
load-only packed 开/关、kill-9 重启、
attached+ryw）。全量 test_duck_* 亲跑
读数见提交信息（OPENCODE_DUCK_
DAEMON=off 口径）。TMPDIR 钉 .tmp271
并清理。

## 第二百七十二阶段（2026-12-28，lion 排序补充：先拆 ensure-sync 内部 fsync/checkpoint/落盘写/委托往返，攻 sync 与 build 重叠、增量 sync 只写变更段、fsync 合并，ack 前 fsync 不动；热态峰第二先确认持续时间与构成；packed repeat 有界热缓存；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。逐项亲测（合成 20000 行
phase251-271 形、id 索引、body FTS，预热
2 + 测 5 中位，loadavg 约 0.6-1.5），
sqlite 同日同机（python sqlite3 3.45.1，
WAL + synchronous=FULL，rebuild + 提交）。
主库 ack 前 fsync 语义未改，落后如实列，
不冒充全面超越。不触发 CI、不碰真实库。

ensure-sync 内部拆分（亲测，临时诊断
计时 create-begin/commit/wait 与
save-append-write/fsync 标签量得，
量完已撤——留在 daemon dispatch/
commit 热页会把 small idle VmHWM
推过 5248KiB 预算，phase251/252/254
亲测）：两种 create 形必须分开——
phase251-271 的 bench 文件预置 registry
行，create 的 changed=false，根本没有
registry commit：begin 约 0ms、commit
0ms（commit_stats 全 0）、wait（委托
spawn/load + helper ensure-sync +
encode/persist）约 110-122ms，fsync
次数 0。真实新建形（base 文件无
registry）：begin（spawn/connect/发
build 帧）约 3.6-3.9ms，commit 约
47-69ms，其中 journal append 写约
0.03-0.06ms、单次 fsync 约 47-69ms
（14 轮中位约 55-63ms，btrfs/overlay
当日读数，波动大），checkpoint 0 次
（journal tail 远低于 256KiB 阈值，
commit_stats checkpoints=0），wait
余量约 48-115ms。fsync 已合并到下限：
主库一次 append fsync（ack 耐久点，
不动），sidecar persist 零 fsync
（phase259 既有：cache，checksum +
trust/fingerprint 校验后才服务），
目录 fsync 只在 snapshot rename 形
（checkpoint/压缩）出现，本形不触发。
增量写段同理已是下限形：registry
commit 只 append 一帧 journal（不重写
snapshot 段），FTS 小 delta 走 change
feed 增量 sync 且 sidecar 整写延后到
累计 delta > 64 或 refresh 强刷
（phase259/260 既有）；create 全量
build 时 sidecar 2.29MB 整写是全变更，
无可增量。重叠现状：phase268 已把
helper build 与 commit fsync 重叠，
真实新建形 create 中位约 113-122ms，
关重叠（OPENCODE_DUCK_FTS_BUILD_
OVERLAP=off）约 154-189ms，重叠省
约 40-67ms，约等于被隐藏的 fsync。

本阶段修复：
- 预编码重叠（lib/duck_fts.ml
  preencoded/patch_preencoded_trust）：
  overlapped build 在 persist 被抑制期间
  先把 sidecar blob 编码进内存（不落盘，
  未 ack 的 registry 行不会有 sidecar
  落地），post-commit persist 只补丁
  trust stat 字段（长度不合或
  fingerprint 变化即整编回退）。
  OPENCODE_DUCK_FTS_PRECODE=off 关。
  诚实读数：本形中性——build CPU
  （sync 约 92ms）长于 commit fsync，
  encode 挪进 build 关键路径与留在
  commit 后串行总时长相同（newidx
  create 中位预编码前后约 121/115-122ms，
  漂移内）；只在 fsync 长于 build 的
  慢盘形省 encode 一段。保留因下限
  不劣、回退精确，明列不冒充收益。
- C resolve-hit + tail（lib/duck_stubs.c
  ocaml_duck_build_resolve/build_tail，
  lib/duck_fts.ml build_resolve_c/
  build_tail_c，knob 可关）：grouped
  distinct 的 cell-cache 命中（20k 形
  每 doc 约 10/11）在 C 内比对折叠
  span 并填 dcell/dtok/dcount/dhash，
  miss 列表回 OCaml 做 materialize +
  posting_cell_of + cache 填充，顺序
  不变；lazy index 不读 cache，保持
  OCaml 循环。tail 位置填充 C 化，
  先模拟 cursor 校验、失败不写任何
  posting 字节回退 OCaml 循环。
  posting_cell_of 改 find_opt 形
  （build 是 miss 形：每 doc 一个新
  singleton token，20k 次异常；微测
  miss+add 约 4.7ms 对异常形 6.5ms）。
  embedded build 交替 A/B 中位
  C 开约 89.5ms、关约 94.6ms（同轮
  交替、GC 清理后测，漂移仍在，
  不报稳定反超）；embedded build
  中位约 85-88ms，分配约 34.7 ->
  32.2MiB。ensure-sync 拆分中位约
  sync-pre 6.5-7.9ms、add-group-c
  14.4-16.1ms、add-resolve
  17.6-18.7ms、add-append
  7.1-7.8ms、add-tail 4.4-5.6ms，
  余为行 fold/解码约 20ms 量级，
  仍是下一刀。
- packed 有界热缓存（pk_hot）：
  (query, weights) -> 已评估 leaf 的
  doc ids + tf，条目上限默认 8、
  总缓存 doc 上限 131072、单条
  65536，FIFO 淘汰；
  OPENCODE_DUCK_FTS_PACKED_HOT=off
  关、=N 设条目上限。packed 形不可变
  且每次搜索先重证 trust stat、
  sidecar stat、定义与行数，winner
  行仍按 ordinal 现取，命中只跳过
  entry 流解码。packed repeat 中位
  约 5.7-6.5ms -> 约 1.0-1.2ms；
  空闲后首搜（未命中）约 7.0-7.8ms
  不变，materialized burst 约
  2.5-3.6ms 不变。

热态峰构成与持续时间（亲测）：热态
（build + 首搜）进程树 Pss 中位约
25.4MiB（daemon 约 3.1MiB + helper
约 22.3MiB，helper Anonymous 约
21.2MiB、Shared_Clean 约 3.5MiB），
helper VmHWM 中位约 24.8MiB。
持续时间：首搜后空闲轮询（100ms
片），树 Pss 约 25.3MiB 保持约
0.2-0.3s 后 idle demote 落到约
8.8MiB（demote + compact 瞬态使
helper VmHWM 升到约 26.3-26.5MiB，
峰值幅度未降、持续时间界在空闲片
或 8 次搜索，先到者）。稳态树中位
约 8.9MiB、搜索后约 12.1MiB，
仍低于 sqlite 进程 Pss 约 19.7MiB；
热态树与 helper VmHWM 仍高于
sqlite 约 19.7/26.8MiB 的 Pss 口径
（VmHWM 当日 sqlite 约 26.8MiB，
同量级，不报反超）。

逐项对比（中位，预热 2 + 测 5）：
create（预置 registry 形）约
115-121ms、真实新建形约 113-122ms；
sqlite rebuild 当日中位约 133-179ms
（多轮 105-188ms，fsync 当日贵且
越晚越贵，
波动大，不报 build 反超）。embedded
build 约 85-88ms。phrase 首搜
materialized 约 3.2-3.6ms、packed
空闲后首搜约 7.0-7.8ms、packed
repeat（热缓存）约 1.0-1.2ms；
sqlite phrase+bm25 约 25.8ms。
稳态/搜索后树约 8.9/12.1MiB 对
sqlite 约 19.7MiB。

仍落后项（不掩盖）：热态树 Pss 约
25.4MiB 仍高于 sqlite 约 19.7MiB，
峰值幅度未清（持续时间已界住）；
build/create 与 sqlite rebuild 当日
读数接近但 fsync 波动主导，不声称
反超；行 fold/解码约 20ms 与
add-resolve 约 18ms 仍是大头；
packed 首搜慢于 materialized；
churn reload、混合 reader p95 本
阶段未重测（phase271 口径仍落后）；
事务/batch/idem 内 fts_create 仍
进程内 build；qualified stream 与
sealed mount 仍排锁；checkpoint
尾界 16x 不变；单写 fsync 界与
sqlite FULL 同级。真阻塞仍在：
真实 opencode.db 本体差分、Win/mac
CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db
本体差分未满足（合成数据，未跑
模型，未碰真实库/真实密钥）；FTS
真实语料同序未验、CJK 为超集偏离；
Windows/macOS 真机未验（CI 草案
未实跑，本阶段只验 Linux；C
resolve/tail 为 portable C99，
mmap/madvise Windows 形未验）；
sealed 形 packed 热缓存未专项验
（trust 不符即回退解码）；真断电
耐久未验（kill-9 重启搜索本阶段
测试钉死，主库 ack 前 fsync 语义
未改，预编码 blob 只在内存、
commit 后才落盘）；geopoly 实验性
无 oracle；全量 runtest 未跑（本地
只跑 test_duck_*）；多机共享同一
库文件不支持；不声称 lion 合并
门槛满足，不声称全面超越
sqlite——热态峰幅度、fold/resolve
大头仍在，build 对比受 fsync 波动
主导不报反超。

验证：新增 test_duck_phase272
（docs/PIE、embedded build 预热
2+测 5、C resolve/tail 差分
upper/fallback/dup 与交替 A/B、
预编码 trust 补丁与 off 回退、
packed 热缓存差分/repeat/off、
daemon create 四形预热 2+测 5 含
commit_stats、热态峰持续时间轮询、
kill-9 重启）。全量 test_duck_*
亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp272 并清理。

## 第二百七十三阶段（2026-12-28，lion 排序补充：攻 fold/解码与 resolve——packed 表示直接做、少物化，resolve 用查找结构/缓存/预计算，收益用 CPU 口径量不混 fsync 漂移；热态幅度守成+预算门盯峰值与持续时长，不为压幅度牺牲 repeat/首搜；churn reload/混合 p95 一轮重测确认不回退；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。逐项亲测（合成 20000 行
phase251-272 形、id 索引、body FTS，预热
2 + 测 5 中位，loadavg 约 0.7-1.0），
sqlite 同日同机（python sqlite3 3.45.1，
WAL + synchronous=FULL，external-content
FTS5 rebuild + 提交）。build CPU 用
embedded refresh 量（无 ack fsync，
sidecar persist 为无 fsync 的 cache 写，
与委托 create 的 registry commit fsync
分开报），主库 ack 前 fsync 语义未改，
落后如实列，不冒充全面超越。不触发
CI、不碰真实库。

profile 定层（亲测，临时探针 + DUCK269_
TIMING 拆阶段）：fold-only（段校验+解码
20k 行）约 6.5ms、分配约 7.1MiB——
phase272「余为行 fold/解码约 20ms」高估，
余量大半是 encode/persist 与 GC 归属；
fold+digest+key 约 8.0ms。group-only
（C 分词分组 500k token）约 11.7ms。
resolve 约 18ms 拆开：cache 命中
200k 次在 C 约 8ms 量级，miss 20k 次
（materialize + postings hashtbl
find/add + cell/buf 分配）约 10ms 量级，
是 resolve 真大头；postings 表已按行数
预置（phase258），cell cache 1024 槽
命中形已是查找结构下限附近。append
OCaml 循环 + C tail 合计约 10-14ms
（切片受 GC 归属漂移）。两刀实测后
放弃并明列：group distinct 改 hash 探槽
比 11 项热线性扫更慢（memset + 随机
访问，group-only 约 11.7 -> 13.8ms）；
group+resolve 融合 + miss cell C 分配
净收益约零（scratch 往返与分配成本只
在切片间搬家，group+resolve 两形均约
36ms），已撤回不入仓。

本阶段修复：
- fold 窗口快解码（lib/duck_db.ml
  parse_segment_streamed_gen，
  fold_fast_decode_enabled knob）：compact
  行落在当前 16KiB 流窗口内时直接在
  buf 上以本地游标解码，省每行约十次
  byte() 闭包调用与 ref 流量；物化不变
  （同一 cell list、同一 text 拷贝）。
  任何异常（cell 越行界、坏 tag、超界
  text、尾字节）放弃快解码且
  buf_pos/cur 未动、整行走旧解码，损坏
  形错误与旧形逐字一致（测试钉死
  checksum 损坏错误两臂相等、null/
  负 int/min-int/长 text/重复行 fold
  两臂行相等）。fold-only 交替 A/B 中位
  快约 5.0-5.3ms、慢约 6.2-6.4ms，分配
  两臂同约 7.1MiB。
- fused append+tail（lib/duck_stubs.c
  ocaml_duck_append_tail，lib/duck_fts.ml
  build_append_tail_c_enabled knob）：每
  distinct 已预解析（grouped 形）时，
  posting entry 头追加 + terms 填充 +
  位置填充一次 C 调用完成，位置经本地
  游标数组前向填（旧形 OCaml append
  循环 220k 次 + C tail 双遍间接寻址）。
  buffer 需扩容的 distinct 列 grow 表回
  OCaml posting_ensure_build 扩容后
  mode-1 收尾；数组形状不符 -1 未写
  任何字节回退 OCaml 循环 + C tail
  逐字旧形；内部不变量破坏 -2 由调用方
  failwith，不回退成双追加。entry 字节、
  头打包、p_len/p_count、dbuf 清除与
  旧形逐字一致。隔离微测（20k doc x
  11 distinct）C 约 9.4ms 对 OCaml
  append + C tail 约 10.4ms。
- seen occurrence C 探（ocaml_duck_seen_
  occurrence，seen_c_enabled knob）：
  streaming sync 的 seen arena 开放寻址
  探槽移入 C，省每行递归闭包 + slice
  compare 调用；occurrence 语义逐字
  不变（首见 0、重复行后缀由差分测试
  钉死），形状不符 -1 回退 OCaml 探。
- C stale-pointer 修复（lib/duck_stubs.c
  row_digest/key_of_digest/zlib_compress）：
  phase268 的 digest/key stub 在分配结果
  字符串前缓存了 scratch/digest 原始指针，
  分配触发 minor GC 提升（移动）后读旧
  minor-heap 字节，doc key/fingerprint
  不确定——fold 快解码改变分配节奏后
  暴露（on/on 两轮 fingerprint 不同）。
  改为分配后重派生指针、zlib dst/out
  rooted；修复后六臂 fingerprint 逐字
  一致、sidecar 字节 on/off 逐字相等
  （测试钉死）。此 bug 自 phase268 起
  潜伏，旧 sidecar 的 fingerprint/key
  可能与重算不一致，靠 fingerprint
  不符重建自愈，不影响已 ack 数据。
- dtok 填充跳过（lib/duck_stubs.c
  build_resolve + lib/duck_fts.ml
  resolve_one）：无 non-ASCII fallback
  时 grouped distinct 的 build_dtok 无
  读者（append 取 cell.p_token，fallback
  探槽才读 dtok），跳过每命中一次
  caml_modify 写屏障；fallback 形照填。
  此项两臂都在，下方 A/B 不含它。

build CPU A/B（embedded refresh，交替
开关 append_tail/seen/fold 三 knob，
预热 2 + 测 5 中位，多轮 loadavg 约
0.9-1.9）：开中位约 75.5-86.7ms、关约
77.9-93.4ms（轮间漂移大，同轮交替开
臂 consistently 低约 2-7ms），分配约
32.5 对 32.2MiB。
拆阶段中位量级（DUCK269_TIMING，
append 切片含 tail）：开 group 约
16.1ms、resolve 约 14.3ms、append+tail
约 9.3ms、sync-pre 约 6.7ms、sync-add
约 55.6ms；关 group 约 16.1ms、resolve
约 16.5ms、append 约 5.1ms + tail 约
4.9ms、sync-pre 约 7.6ms、sync-add 约
59.8ms。encode 约 9-10ms、persist 总约
12-13ms 不在本阶段范围。委托 create
中位约 108-120ms（预置 registry 形，
含委托往返与 helper build；真实新建形
registry commit fsync 与 build 重叠，
phase272 口径不变）；sqlite rebuild
当日中位约 122.3ms（含 WAL FULL 提交
fsync）。两数接近但口径不同（embedded
无 ack fsync、委托 create 预置形无
registry commit、sqlite rebuild 含提交
fsync），不报 build 反超。

热态守成 + 预算门（亲测）：热态
（build + 首搜）进程树 Pss 中位约
25445-26528KiB（约 24.8-25.9MiB），
helper VmHWM 中位约 24872-26020KiB；
首搜后空闲轮询（100ms 片）约 0.30-
0.31s 落到约 8841-8937KiB（idle
demote），稳态树中位约 8960-8988KiB、
搜索后约 12100-12128KiB。预算门
入测试：热树峰 < 32MiB、空闲 3s 内
落 < 16MiB、稳态 < 16MiB、packed
repeat 中位约 1.0-1.1ms < 20ms、空闲后
首搜中位约 7.2-7.4ms < 20ms——峰值幅度
未压（仍高于 sqlite 进程 Pss 约
18812KiB），按 lion 排序守成盯峰值与
持续时长，不牺牲 repeat/首搜。burst
约 2.7-3.1ms 不变。

逐项对比（中位，预热 2 + 测 5）：
embedded build CPU 约 75.5-86.7ms
（无 ack fsync 口径）；委托 create 约
108-120ms；
sqlite rebuild 约 122.3ms（含提交
fsync）。phrase：packed 空闲后首搜约
7.2-7.4ms、repeat 约 1.0-1.1ms、burst
约 2.7-3.1ms；sqlite phrase+bm25 约 25.2ms。
点查 sqlite 约 0.0095ms/次（进程内）；
duck reader 混合 p95 见下。churn
reload（2 轮插删 2000 后 fresh load）
中位约 14.6-14.8ms，sqlite churn 后
reopen+count 约 0.73ms（不同口径：
duck load 含目录/段校验与索引元数据，
sqlite reopen 只开文件数行），此项仍
远落后；churn reload+packed search
中位约 23.7-25.7ms（load + 首搜 +
winner 取行）。混合 reader p95（4
reader x 200 row_get + 2 writer x 50
row_put，phase269 形 2 轮）中位约
0.71-1.08ms，预算门 p95 < 25ms、
writer max < 600ms（亲测 writer max
约 31-72ms），不回退。
稳态/搜索后树约 8.8/11.8MiB 对 sqlite
进程约 18.4MiB；热态树约 24.8-25.9MiB
仍高于 sqlite，helper VmHWM 约 24.3-
25.4MiB 对 sqlite 约 23.9MiB 同量级不报
反超。

仍落后项（不掩盖）：热态树 Pss 约
24.8-25.9MiB 与 helper VmHWM 仍高于 sqlite
进程口径，峰值幅度未清（持续时间约
0.31s 已界住、预算门盯住）；resolve
miss（20k 次 hashtbl + cell 分配）与
group 扫描仍是 build CPU 大头，encode/
persist 约 12-13ms 未攻；build 对比受
fsync 口径与波动主导，不声称反超；
churn reload 约 14.6-14.8ms 仍远高于 sqlite
reopen 约 0.73ms 不同口径；混合 reader
p95 仍高于 sqlite 进程内点查口径；
packed 首搜慢于 materialized burst；
事务/batch/idem 内 fts_create 仍进程内
build；qualified stream 与 sealed mount
仍排锁；checkpoint 尾界 16x 不变；单写
fsync 界与 sqlite FULL 同级。真阻塞仍
在：真实 opencode.db 本体差分、Win/mac
CI 实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序未
验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux；append_tail/seen 为 portable
C99，fold 快解码纯 OCaml）；sealed 形
append_tail/seen 未专项验（形状不符
回退旧路径，语义由回退保证）；真断电
耐久未验（kill-9 重启搜索本阶段测试
钉死，主库 ack 前 fsync 语义未改，
三刀只改内存构建与解码路径）；geopoly
实验性无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享同一
库文件不支持；不声称 lion 合并门槛
满足，不声称全面超越 sqlite——热态峰
幅度、resolve miss/group 大头、churn
reload 仍落后，build 对比口径不同不报
反超。

验证：新增 test_duck_phase273（docs/
PIE、fold-only 交替 A/B、embedded build
CPU 交替 A/B 三 knob、fingerprint 六臂
确定性、sidecar 字节 on/off 逐字相等、
small 差分 upper/fallback/
dup/big/null-int、fold 行相等、损坏段
错误相等、daemon create 预热 2+测 5
含热峰预算门与持续时长轮询、churn
reload + packed search、混合 p95 两轮、
kill-9 重启）。全量 test_duck_* 亲跑
读数见提交信息（OPENCODE_DUCK_DAEMON=
off 口径）。TMPDIR 钉 .tmp273 并清理。

## 第二百七十四阶段（2026-12-28，lion 排序补充四项：攻 resolve miss/encode persist；审计同类 C stub root 注册并加 GC 压力回归；维度补齐空值/blob/超大字段/unicode、旧格式升级链、损坏拒绝、并发写冲突；churn reload/p95/热态峰守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite。逐项亲测（合成 20000 行
phase251-273 形、id 索引、body FTS，交替
A/B、预热 2 + 测 5 中位），sqlite 同日同机
（python sqlite3 3.45.1，WAL +
synchronous=FULL，external-content FTS5
rebuild + 提交）。build CPU 用 embedded
refresh 量（无 ack fsync，sidecar persist
为无 fsync 的 cache 写，与委托 create 的
registry commit fsync 分开报），主库 ack
前 fsync 语义未改，落后如实列，不冒充
全面超越。不触发 CI、不碰真实库。

一、resolve miss / encode persist。

profile 定层（临时探针 + DUCK268/269_
TIMING，不入仓）：encode 约 5.5-8.6ms
（轮间漂移），切片量级 estimate
（Hashtbl.iter 建 token 平行数组）约
1.1ms、docs 段 C encode 约 0.6ms、token
排序约 1.0-1.3ms、token 段 OCaml 循环 +
逐 token encode_entries C 调用约
2.1-2.9ms。persist 总约 15.2-17.8ms，
非 encode 部分大半是 2.29MB sidecar 的
write+rename 系统调用约 7.5ms（同机
overlay fs 脏页节流口径，非 CPU；lane64
stream checksum 仅约 0.51ms、直算约
0.16ms），不靠少写 cache 换读数。
resolve miss 微测（20k 唯一 token，
materialize 形以 sprintf 代替、两臂同）：
现状 find_opt+add+cell 约 7.2ms、只 add
约 6.4ms（find_opt 约 0.8ms 是上限）、
hash-only 约 5.6ms。两刀试后放弃并明列：
aux 强 hash 已知新表（OCaml FNV 探槽 +
cell 表，替代 find_opt）微测约 7.8ms，
比现状慢——探槽循环 + 双数组写比省下的
一次 string hash 贵，且常驻约 0.5MiB
瞬态与「armed 期间所有 cell 创建必经
aux」的不变量风险不值约 0.6ms 上限，
未入仓；负结果缓存对 singleton 形无
重复可命中，同理不做。cell 预分配
4-int p_buf 原已存在（非本阶段新增），
本阶段只加 knob 定价：miss 微测开约
7.07ms、关约 7.62ms，预分配约值
0.55ms，默认保持开。

本阶段落地两刀：
- fused token-section encode
  （lib/duck_stubs.c ocaml_duck_encode_
  tokens，lib/duck_fts.ml encode_tokens_
  c_enabled knob）：无 lazy 条目时，排序后
  token 段一趟 C 写完（token 框 + 预留
  长度槽 + entries + backpatch 移位，
  reserve 仍为 10*p_len+16 的 varint_len，
  字节与 OCaml 循环逐字一致）；posting_
  trim（会分配）先以 OCaml 预扫同批
  cell，常驻容量不变。形状不符（多列
  entry、负 delta、坏 header）-1 回 OCaml
  循环从该 token 框首续跑；容量不足 -2
  扩容后从该 token 重写（部分字节不
  存活）。lazy 形整段保持 OCaml 循环。
  encode-only 交替 A/B 中位开约
  4.94-5.07ms、关约 5.52-5.56ms，blob
  字节 on/off 逐字相等（单列与多列
  sidecar 均钉死）。
- pack sort 11-bit digit（sort_pack11_
  enabled knob，stub 加 mode 参数）：
  64-bit pack 的 LSD radix 由 8 趟字节
  改 6 趟 11-bit，counts 仍 cache 内，
  顺序与稳定性逐字不变。sort-only 交替
  A/B 中位 11-bit 约 0.94ms、字节形约
  1.02ms，order 数组逐字相等（含
  6000 token 共享前缀形测试钉死）。

embedded build CPU 交替 A/B（两 knob
同开/同关，预热 2 + 测 5 中位）：读数见
提交信息与 test_duck_phase274 输出
（bench274 embedded build CPU），量级
与 phase273 开臂约 75.5-86.7ms 同带、
同轮交替开臂低约 0.5-1ms（encode 两刀
合计），分配不变。sqlite rebuild 当日
中位约 117.8ms（含 WAL FULL 提交
fsync）；两数口径不同（embedded 无 ack
fsync、sqlite rebuild 含提交 fsync），
不报 build 反超。

二、C stub root 审计（phase273
stale-pointer 同类逐个查）。

lib/duck_stubs.c 全部 CAMLprim 过一遍：
分配前缓存原始指针、未 rooted 值跨分配
使用两类。已修四处：zlib_uncompress、
random_bytes、pbkdf2 的结果字符串原为
未 rooted 的 C 局部量跨 caml_alloc_some
（其分配可触发 minor GC 移动结果块，
option 字段可能指向旧址），改为
CAMLlocal；md5_final 原在 caml_alloc_
string 前缓存 Data_custom_val 指针，
分配移动 custom 块后读 ctx、写 NULL 都
落在旧址，moved 块的 ctx 悬空、finaliser
二次释放，改为分配后重派生（与
phase273 row_digest/key_of_digest 同法）；
lane128 结果原未 rooted（其后无分配、
当时安全），一并 CAMLlocal 防下一次
编辑踩中。其余核查无此形：row_digest/
key_of_digest（phase273 已修）、zlib_
compress/aes_gcm_encrypt/decrypt/md5_init
已 rooted；ov_checksum/lane64/lane64_
feed/slice_compare/token_slice_compare/
ascii_group/encode_entries/encode_docs/
sort 三形/sort_token_pack/ov_verify_
batch/build_resolve/build_tail/append_
tail/seen_occurrence/copy_range/punch_
hole/malloc_trim/drop_cold_pages/lane64_
ba 两形均无 OCaml 分配（malloc/caml_
modify 不移动 OCaml 块，指针派生后无
分配点）；pty_stubs（strdup 后 fork、
result 已 rooted）与 term_stubs（无
分配）同查无此形。GC 压力回归入测试：
minor_heap_size 32768 + space_overhead
10、保留字符串环强制 promotion，300
轮 row_digest/key_of_digest/lane128/
zlib 往返/pbkdf2/aes-gcm 往返/random/
md5（与 Digest.string 等值、double-
final 干净 None）结果确定性逐轮钉死。

三、维度补齐（测试钉死，有洞已修）。

- 空值/blob/超大/unicode：Null 行、
  含 NUL 与 0xff 的 blob 文本、UTF-8
  中文、1MiB 字段、空字符串、Int
  min/max 往返逐字相等；FTS 对 unicode
  行与 1MiB 尾部词可搜、Null 行不误报、
  缺席词空结果。
- 旧格式升级链：DUCKDB1（+MD5 尾）与
  DUCKDB2 字节级手工构造（phase21 形）
  加载、插入、保存升级、重载行数 exact、
  .bak-v0 回滚副本保留；
  未来 schema version 9999 拒绝且文件
  逐字不动。
- 损坏拒绝：v7 文件中段翻字节加载
  拒绝、截断拒绝（或诚实空）、坏 magic
  拒绝；sidecar 中段损坏后搜索重建
  exact，不答陈旧 postings。
- 并发写冲突：发现并修复一洞——两个
  embedded db 值同载一文件，先写者 save
  ack 后，后写者（stale base）save 原落入
  snapshot 重写分支、静默覆盖先写者已
  ack 行（lost update，探针亲测：两 save
  均 Ok、先写行消失）。append 路径原有
  base 变更拒绝，但 appendable_base 为
  false 时绕过了它。修复（lib/duck_db.ml
  stale_base）：base_path 为本路径、格式
  >=3 且文件 inode/大小与加载 base 不符
  （torn 尾除外）时 save 分类拒绝
  「base file changed under us; journal
  retained, reload and retry」，与 append
  守卫同契约；重载重试落行、自身连续
  save、异路径 save 不受影响，测试钉死。
  多机共享同一库文件仍不支持（见下）。

四、守成（预算门，不回退）。

churn reload（2 轮插删 2000 后 fresh
load）中位约 15.1ms、预算门 <120ms；
churn reload+packed search hits exact
（中位见测试输出）；sqlite churn 后
reopen+count 约 0.90ms（不同口径：
duck load 含目录/段校验与索引元数据，
sqlite reopen 只开文件数行），此项仍
远落后。phrase sqlite 约 26.2ms
（phrase+bm25 进程内）；duck packed
首搜/repeat/burst 与热态峰、混合 p95
守成门在 phase273 测试内（全量亲跑
一并过，读数见提交信息），本阶段两刀
只改 encode 内存路径、stale-base 只加
save 前 stat，不触搜索/daemon 路由。
点查 sqlite 约 0.0088ms/次（进程内）。

仍落后项（不掩盖）：resolve miss 的
find_opt+add 双 hash 仍在（aux 刀实测
为负已放弃，miss 约 10ms 量级仍是
build 大头之一）；encode estimate 步
（Hashtbl.iter 约 1.1ms）与 token 段
剩余约 2ms 未清；persist write 系统
调用约 7.5ms 是 fs 口径、未攻；热态树
Pss 与 helper VmHWM 仍高于 sqlite 进程
口径（phase273 预算门盯住，幅度未清）；
build 对比受 fsync 口径与波动主导，
不声称反超；churn reload 约 15.1ms
仍远高于 sqlite reopen 约 0.90ms 不同
口径；混合 reader p95 仍高于 sqlite
进程内点查口径；packed 首搜慢于
materialized burst；事务/batch/idem 内
fts_create 仍进程内 build；qualified
stream 与 sealed mount 仍排锁；
checkpoint 尾界 16x 不变；单写 fsync
界与 sqlite FULL 同级。真阻塞仍在：
真实 opencode.db 本体差分、Win/mac CI
实跑未清，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未满足（合成数据，未跑模型，未碰
真实库/真实密钥）；FTS 真实语料同序未
验、CJK 为超集偏离；Windows/macOS
真机未验（CI 草案未实跑，本阶段只验
Linux；encode_tokens/pack11 为 portable
C99，stale-base 为 stat 比较）；sealed
形 encode_tokens 未专项验（lazy/多列
回退旧路径，语义由回退保证）；真断电
耐久未验（kill-9 重启搜索本阶段测试
钉死，主库 ack 前 fsync 语义未改）；
geopoly 实验性无 oracle；全量 runtest
未跑（本地只跑 test_duck_*）；多机共享
同一库文件不支持（stale-base 拒绝只
防静默覆盖，不做多机协调）；不声称
lion 合并门槛满足，不声称全面超越
sqlite——resolve miss、churn reload、
热态峰幅度仍落后，build 对比口径不同
不报反超。

验证：新增 test_duck_phase274（docs/
PIE、维度五形、旧格式 v1/v2 升级链与
未来版拒绝、损坏三形 + sidecar 重建、
并发写冲突拒绝/重载重试、GC 压力
300 轮 stub 确定性、embedded build
CPU 交替 A/B 两 knob、sidecar/blob
字节 on/off 逐字相等、pack11 order
相等、多列回退字节相等、miss 微测
cell knob A/B、churn reload +
reload/search、kill-9 重启）。全量
test_duck_* 亲跑读数见提交信息
（OPENCODE_DUCK_DAEMON=off 口径）。
TMPDIR 钉 .tmp274 并清理。

## 第二百七十五阶段（2026-12-28，lion 排序：先产 Linux 剩余项收尾清单三档；维度只做正确性——并发写冲突矩阵、stale_base 全入口、损坏拒绝、旧格式升级链；resolve miss 双 hash 最后评估；全量 flaky 定位隔离；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。
本阶段不做性能扩面，只做正确性维度与
收尾清单；合成数据，不触发 CI、不碰
真实库/真实密钥（sealed 用运行时生成的
合成口令，只在内存与子进程环境中，
不写任何文件/日志），主库 ack 前
fsync 语义未改。

### Linux 剩余项收尾清单

真阻塞（不清不报对外可用）：
- 真实 opencode.db 本体差分：本机真实库
  为空壳，33/34 表生成库为合成真实形态，
  本体全表逐格差分与 FTS 真实语料同序
  未满足。CJK 偏离范围（phase278 定界）：
  仅含 CJK 叶的查询——duck 以 unigram/
  bigram 命中无空格 CJK 串内部，sqlite
  unicode61 整串一 token、多为不命中，
  duck 为超集且序无 sqlite 等价；无 CJK
  叶的查询（含中英混排文档）bm25 分数与
  序与 sqlite 精确一致（phase278 长度
  单位），不在偏离范围。
- Win/mac CI 实跑：CI 草案已入仓仅手动
  触发，未实跑；Windows/macOS 真机未验。

守成（已胜或预算门盯住，不回退）：
- 内存生产路由（reader 读 + daemon 写）
  五项峰值低于 sqlite（phase228/229）；
  热态峰/空闲地板预算门在 phase273。
- FTS phrase 首搜/repeat、bm25 同序同分
  （phase250-271）；packed 索引与 helper
  隔离、idle demote。
- 批量导入、文件大小、点查/更新/删除、
  integrity-check spawn（phase249 起逐项
  亲测已胜项）。
- group commit 并发写同 ack 口径反超
  sqlite WAL FULL（phase255 起）；kill-9
  后 ack 写存活。
- encode 两刀（fused token encode、pack11
  radix）与 churn reload 预算门
  （phase274，<120ms 门）。
- 耐久：ack 前 fsync、sealed 信封、
  跨文件两阶段提交、恢复族六入口；
  phase296 ENOSPC fault injection 全写
  路径（journal append 失败截断回滚后
  同 db 值重试落地、snapshot/backup/
  seal/attach/daemon/sealed 报错不损坏
  且可重试）与 torn write 截断 sweep
  （journal 帧逐偏移/扇区界丢尾、sealed
  torn 尾丢弃）亲测守成；phase297
  symlink 自有路径写跟随目标（snapshot/
  vacuum/attach/daemon checkpoint/sealed
  reseal rename 先解析链接链，相对链/
  dangling/loop ELOOP 亲测），不再把链接
  本身替换成分叉副本；显式 dst（dump/
  backup/seal）保持 phase193 替换链接不
  碰目标；phase298 非普通文件对象全入口
  分类拒绝（FIFO/设备/socket/目录：
  O_NONBLOCK 打开+fstat 证明普通文件、
  rename 目标 lstat 检查、stale socket 只
  删 socket inode、lock/log 派生名拒绝或
  回退），不再挂死或静默替换节点；零字节
  文件保持 corrupt bad magic（sqlite 当空
  库打开，偏离明列不静默清空截断文件）；
  phase299 文件权限/只读（rename/append
  写保留原权限位与组、无写位或不可写
  目标分类拒绝不动原物、新文件恒 0600、
  daemon/helper socket 与 serve lock
  0600）与 lion 两界裁定落地
  （complete-invalid 尾默认拒绝带偏移 +
  显式 truncate-invalid-tail 恢复入口；
  ack 路径目录 fsync 硬失败）；EMFILE
  入口分类报错亲测；phase300
  RLIMIT_FSIZE/SIGXFSZ/EFBIG（Duck_db
  init 对仍为默认的 SIGXFSZ 改 ignore，
  越限写分类 EFBIG 不再信号杀进程，
  journal/sealed append 回滚、snapshot
  temp 清理、daemon 存活、抬限重试落地；
  sqlite 默认 disposition 同样被杀，
  偏离明列；子进程继承 ignore 界明列）；
  phase301 文件被删/移走（plaintext
  base vanished 全入口分类拒绝不复活、
  daemon reload 保留内存态、写帧预检
  重试不重复；sealed 主文件缺失重封、
  挂载缺失 io 掉落；sqlite fd 语义
  偏离明列）。

挂着（已知落后未清，如实列）：
- resolve miss 双 hash（find_opt+add）：
  本阶段评估见下。
- encode estimate 步（Hashtbl.iter 约
  1.1ms）与 token 段剩余约 2ms。
- persist write 系统调用约 7.5ms
  （overlay fs 口径）。
- 热态树 Pss/helper VmHWM 幅度仍高于
  sqlite 进程口径（预算门盯，幅度未清）；
  全功能 daemon 单独 RSS 略高于 sqlite。
- churn reload 约 15ms 量级远高于 sqlite
  reopen 约 0.9ms（不同口径）。
- 混合 reader p95 高于 sqlite 进程内
  点查口径（IPC 地板）。
- build 对比口径不同（embedded 无 ack
  fsync、sqlite rebuild 含提交 fsync），
  不报反超；委托 build 中位仍落后。
- checkpoint 尾界 16x（phase278 A/B 默认
  有据）；sealed mount 读与 row_list 流式
  读 phase280 已快照旁路（sealed main
  点读 phase279、事务/batch/idem 内
  fts_create phase277 已延期委托、
  qualified stream phase278 已 spool，
  均不在挂着内；list 界 phase281 绑行数
  上限 max_rows、无表可超界，未知 schema
  仍走锁路径，界内明记）。
- geopoly 无差分 oracle（本机 sqlite 无
  模块，期望人工推导）；真断电介质未验
  （phase296 fsync 顺序审计 + fault
  injection 补一轮；两界 phase299 经
  lion 裁定落地：complete-but-invalid
  尾帧默认拒绝打开带 journal 偏移不
  自动丢，显式 truncate-invalid-tail
  入口校验前缀 exact 后才截断，sealed
  无截断入口统一拒绝明列；ack 路径
  rename 后目录 fsync 硬失败不再
  best-effort ack，清理 unlink 的目录
  fsync 保持 best-effort 有据明列；
  FTS sidecar 无 fsync 可重建，phase259
  既有界）。
- 多机共享同一库文件不支持（stale-base
  拒绝只防静默覆盖，不做多机协调）；
  hardlink snapshot rename 断开硬链接、
  另一名字冻结为旧副本（phase297 亲测
  明列，rename 原子性固有，sqlite 原地写
  保持同 inode；append 仍共享 inode）；
  same-size 不同内容替换 phase283 起任意
  大小 base 分段全区摘要检出并拒绝（中段
  与原窗间隙在内，append 增量记录）；
  phase284 起年轻毫秒对齐指纹回退摘要
  比对（粗粒度时间戳同 tick 翻转界清掉，
  亚毫秒同 tick 与未 msync mmap 为明列界）；
  compact 系入口 phase285 起与 save 同
  stale 守卫（翻转 replaced-under-us 拒绝、
  文件不动、恢复重试落地；phase284 文档
  声称已补而代码未落，本阶段补齐并勘误）；
  phase286 写入口全扫再补五洞（sealed
  commit reseal/零增长、daemon bg checkpoint
  swap 前缀摘要、checkpoint no-fold、公开
  save_snapshot/save_append 包装、migrate
  落盘前重读比对），sealed 同尺寸原地翻转
  靠 unseal 认证拒绝、为明列界；identical
  rename over lazy-loaded base phase287 起
  摘要证明后重绑定新 inode（save/compact/
  checkpoint/vacuum 与 db 感知读入口同 db 值
  落地、不再须 reload；不同内容 rename、
  外部 append、torn tail、FULL_DIGEST=off
  仍拒绝；phase288 补齐其余 db 感知入口
  （fold/streaming fold、rows_at_ordinals、
  lookup_many/meta/many_meta 无索引扫描、
  delete_where、map_rows_journal，qualified
  委托随之覆盖）；phase289 补直接物化表的
  dump_db/backup_db/reconcile_schema；phase290
  补直接物化表的 scan_list_by（域表 list 读）、
  p15_put/p15_insert（域表写，qualified replace
  经 p15_put 覆盖）、event_sequence_put 与 FK
  核心（子表 insert 的父表检查、父键变更、
  cascade），仅表 lazy 冷时付 stat 重绑定；
  phase291 补 fk_violations（pragma
  integrity_check/foreign_key_check）与
  index_cache snap_stale 物化；phase292 补
  savepoint 活跃期重绑定后 rollback 恢复旧
  描述符一洞（restore 时对齐已证明
  base_ino，BEGIN/ROLLBACK 与 attached
  子快照同覆）；phase293 补 Duck_domain 内
  最后一个直接物化入口
  account_state_set（其余 domain 入口经已接
  线入口触 lazy 表）；phase294 公开入口首触
  全扫补钉 kv/keyed 更新删除/key-hash 同步/
  evict/qualified/import/pragma 写（经已接线
  入口 exact、无新接线）；表级内部 fold 未经任何
  db 感知入口时仍拒、为明列界）。

### 正确性维度（本阶段亲测）

并发写冲突矩阵（test_duck_phase275
71 项亲测，合成数据）：
- embedded x embedded 两进程 barrier
  同载一文件并发 save：一 ack、一
  stale-base 分类拒绝，ack 行保留、
  拒绝行 absent，重载重试双落，
  integrity clean。
- daemon 4 client x50 distinct put +
  50 same-key put：400 写全 ack，行数
  exact 401，group commit commits 约
  52-103/400（轮间波动），kill-9 后
  integrity clean。wall 读数受同机
  全量测试并发污染，只作量级记录、
  不作吞吐结论。
- daemon x 外部 embedded writer：外部
  ack 后 daemon 写被 stale_base 分类
  拒绝、外部行保留，daemon reload 后
  重试落行，双行齐。
- embedded x daemon：daemon ack 后
  embedded save 拒绝，daemon 行保留，
  重载重试落行。
- 两 daemon 同一文件：第二 daemon
  database is locked、不能 ack 写，
  第一 daemon 不受影响，无 intruder 行。
- daemon 事务 x 并发 writer：未提交行
  不在 ack 文件态；并发 writer 阻塞
  （不丢、不早拒），commit 后 ack，
  双行齐；rollback + savepoint
  rollback_to 全丢弃；kill-9 事务中途
  未提交 absent、已提交完整。
  注：事务 session 持写锁期间新连接
  hello/identify 与读 op 同样排队
  （读写锁语义），不是拒绝——客户端
  须先连接或接受阻塞，记为已知语义。
- savepoint rollback 后 stale save
  拒绝，doomed/late 行 absent。

stale_base 全入口：
- embedded save 入口：拒绝语义如上。
- daemon commit 入口：拒绝 + reload +
  重试落行如上。
- reader 入口：snapshot 打开后不静默
  移动，reload op 见新 generation，
  写 op 分类拒绝且文件不动。
- FTS helper 入口：外部 writer 落新
  文档后 daemon fts_search 新词
  hits=1（re-sync），从不静默答陈旧
  postings。

损坏拒绝：magic/header/directory/mid/
tail 五处翻字节、截断 1/3、1/2、-1、
空文件：全部分类拒绝或诚实空，
从不答错行，load 不动文件字节；
sidecar 中段损坏搜索重建 exact。
sealed：2 writer 并发全 ack、行数
exact、FTS exact、事务 rollback
丢弃、kill-9 重开完整；错误密钥与
损坏 sealed 均统一拒绝（无行 served），
拒绝后文件逐字不变，正确密钥仍可开。

旧格式升级链：DUCKDB1/DUCKDB2 字节级
构造加载、保存升级、重载 exact、
.bak-v0 回滚副本保留；未来 schema
version 9999 拒绝且文件逐字不动。

resolve miss 双 hash 评估（最后做）：
构成 profile（20k singleton 形，token
materialize 两臂同，交替 A/B 预热 4 +
测 10 中位，静默重跑）：现状
find_opt+add+cell 中位约 6.90ms；
hash-only（含 sprintf）约 3.12ms、
add-only 约 4.70ms，find_opt 的第二
次 hash 上限约 0.8ms 量级（与
phase274 一致）。单 hash 原型
（Hashtbl.hash 只算一次并存储、开放
寻址探槽、等价 cell 分配，固定
65536 容量）中位约 6.19ms，表面省
约 0.7ms；但原型未含增长/rehash、
hit 路径 cell cache、encode estimate
迭代、lazy/demote 语义，固定容量
瞬态数组约 1.5MiB，且现状臂轮间漂移
本身达 7.46→6.90ms，收益在噪声带内、
约占 build 1%。判定无净收益，明列
放弃，不入仓（phase274 aux 强 hash
为负、负结果缓存不做，两刀不重复）；
resolve miss 双 hash 保留在挂着清单。

全量 flaky 定位隔离（逐个点名）：
本阶段全量 test_duck_* 258 文件
（151 顺序 + 107 四并行，顺序段因
扩面轮单测 60-90s 切并行、如实披露；
OPENCODE_DUCK_DAEMON=off）258/258
pass、0 fail，不冒充单次顺序全量。
历史 flaky 逐个处置：
- phase253 daemon small idle VmHWM
  预算门：phase274 全量单样本
  5276KiB 超 5248KiB 预算、复跑
  4996KiB；本阶段三 rep 5132/5196/
  5180KiB，修后样本含 5232KiB——
  预算余量 <2%，分配器/页驻留方差
  致单样本误红，非驻留回归。已修：
  预算不变，改 3 次 fresh spawn 取
  中位（修后两 rep 中位 5000/5160KiB，
  41/41），真回归三样本全超仍红。
- phase77 计时项：phase250 已隔离
  （worst 单 save 改 median bulk save
  对比），本阶段全量 + 3 rep 全过，
  无新抖动。
- phase273 热态峰预算门、phase274
  churn reload 预算门：全量 + 各 3 rep
  全过，本轮未抖，继续预算门盯。
- phase275 自身矩阵一处（本阶段新发现
  并已修）：embedded x embedded barrier
  偶发拒绝码非预期——两条 stale 守卫
  措辞不同（snapshot 路径 replaced
  under us、append 路径 changed under
  us），哪条先触发是竞态，测试只认前者
  致约 1/4 误红；已放宽为同一拒绝契约
  的 under us 并留错误原文，修后 6/6。
其余文件本轮无 fail，无其他新 flaky
点名。

未验证/诚实界：真实 opencode.db 本体
差分未满足；Win/mac 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测）；geopoly
无 oracle；全量 runtest 未跑（本地只跑
test_duck_*）；不声称 lion 合并门槛满足，
不声称全面超越 sqlite。

## 第二百七十六阶段（2026-12-28，muse 103369 范围调整：主攻两阻塞本地准备——本体差分本地脚本完整可用、Win/mac CI 草案核对完善到可触发；挂着四项量清守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；muse 103361 不停线、阻塞项并行，
103369 调整为两阻塞本地准备优先、挂着项
为辅。执行方式（触发 CI / 跑本体差分）等
用户裁定，本阶段只做本地准备，不触发 CI、
不碰真实库/真实密钥（sealed 用合成 machine
id），主库 ack 前 fsync 语义未改。合成数据，
落后如实列，不声称全面超越，不声称两真
阻塞已清。

一、本体差分本地脚本（完整可用，未跑本体）。

- `scripts/duck_body_diff.py`（Python 3 标准库）：
  在持有真实 `opencode.db` 的机器上运行，原库
  从不被打开——先哈希（db + `-wal`/`-shm`）并
  复制到全新工作目录（0700，副本 0600），只对
  副本做 duck 往返与逐格对比，结束再哈希原库、
  报告 `source_unchanged`；复制期间原库变化
  直接中止（须先停 opencode）。报告只含表名与
  计数：schema 对象计数、逐表行/格数、相等/
  强制转换/差异格、缺失/多余行与表、影子表
  计数、完整性布尔；不含单元格内容、行值、
  内容哈希。可选 `--fts-term`（运行者自选、
  不回显）对 FTS 表做两侧 MATCH 命中计数。
  行匹配按主键、无主键按整行排序配对（错位
  放大 diff 的界在文档明列）。退出码 0 干净 /
  2 有差异 / 1 运行失败。
- 新 CLI（lib/duck_convert.ml，hook 注册进
  Duck_cli）：`opencode duck import-sqlite
  <src> <dst>` 与 `export-sqlite <src> <dst>
  [--schema-from <sqlite>]`，拒绝覆盖已存在
  目标，只打印计数与跳过表名/原因；导出可按
  phase64 派生携带声明类型/索引/约束/FTS 规格。
  转换只挂 opencode 本体：初版直挂 Duck_cli 使
  独立 duck 二进制拉入 Sqlite_file（约 +1MiB
  text、daemon idle VmHWM 约 4880-4992 ->
  约 5292KiB 超 5248KiB 预算，phase228/232
  亲测定位），改 hook 后独立二进制调用明确
  报错指回 opencode、idle 预算恢复。脚本以
  `--duck-cmd`（默认 `opencode duck`）驱动。
- 使用说明与安全口径：`docs/DUCK-BODY-DIFF.md`
  （含合成自测命令、真实库命令形、报告读法、
  未覆盖项）。工作目录含真实数据副本，文档
  明令不回传、看完自删。
- 合成自测亲测（test_duck_phase276 内，合成
  sqlite：50 行 session 形 + 200 行 part +
  WITHOUT ROWID kv + 索引/view/trigger + FTS5
  external content）：tables_compared=4、
  shadow_tables_skipped=4、rows 470/470、
  cells 1140 equal=1140 coerced=0 diff=0、
  FTS MATCH 两侧各 200、integrity 两侧 ok、
  clean=True、源文件逐字不变、哨兵内容不在
  stdout 与 JSON 报告中。已知形计数：
  missing_schema_objects=trigger:trg,
  view:part_count（view/trigger 不被导出选项
  派生携带，与逐格差异分开计数）。
- 本体差分本身仍未运行：执行等用户裁定，
  真阻塞未清，不声称已清。

二、Win/mac CI 草案核对完善（未触发）。

`.github/workflows/duck-ci-draft.yml` 核对至
可触发状态：仍 workflow_dispatch only +
RUN-DRAFT 确认门 + NOT RUN 头，入仓不跑
任何东西；新增 permissions: contents: read、
concurrency、timeout 60min、.exe 后缀解析、
合成 body-diff 冒烟步（python 解析 python3/
python 两形）、OPENCODE_DUCK_DAEMON=off。
触发后验什么写明：四二进制构建、--version/
help、隔离 HOME session list 两遍重开、合成
本体差分 clean、test_duck_phase232 子集
（后续 phase 测试读 /proc 为 Linux 形，不入
子集）。预期失败点逐项写明：lib/dune C stub
flags（-O2 可移植，-D_GNU_SOURCE/-fPIC/
-ffunction-sections/-lutil/-ldl 为 GCC/ELF 形，
MSVC 形 OCaml 与 macOS 无 -lutil）；bin link
flags 已由 gen_duck_link_flags.sh 按 system
门控（仅未行使、非已知坏）；duck_stubs.c
unistd.h 无条件包含与 dlopen/LoadLibrary
分工未在 Windows 编译过；SO_SNDTIMEO
（Windows 为 DWORD 毫秒、非 timeval，调用
有守卫，失败形为死 reader 不界）；FTS
sidecar mmap（Windows 映射文件 rename 替换
语义、packed 创建失败回退解码是否干净未验；
macOS F_FULLFSYNC 耐久未验）；unix socket
daemon 路径、/dev/shm sealed 临时文件、
目录 fsync、release/build.sh .exe 命名、
Gatekeeper、系统依赖 depext（test.yml 只在
Ubuntu apt 装 ffmpeg/sqlite3/ripgrep）。
触发与否等用户裁定，真阻塞未清。

三、挂着四项量清守成（不深攻，预算门）。

合成 20000 行 phase251-275 形，预热 1 丢弃 +
测 3 中位（checkpoint 3 轮、queue 单轮形），
loadavg 约 0.5-0.6；sqlite 同日同机
（python sqlite3 3.45.1，WAL +
synchronous=FULL，预热 2 + 测 5 中位）。

- txn/batch/idem 内 fts_create 进程内峰：
  create 中位 txn 约 157ms / batch 约 147ms /
  idem 约 168ms（registry 未 ack、事务内 ryw
  靠进程内索引，委托须 defer 到 commit 并处理
  事务内搜索回退，本阶段不攻、约束如实保留）；
  daemon VmHWM 中位 txn 26340KiB / batch
  28448KiB / idem 28524KiB（空闲约 5.4MiB
  起），commit 后即测 daemon Pss 中位约
  24240/26425/26585KiB（demote/compact 在
  handler loop 头、尚未落）；首搜中位约
  21/19/23ms（helper 信任 sidecar）。预算门：
  VmHWM 中位 <40MiB、首搜中位 <150ms。
  sqlite 对比：事务内 FTS5 rebuild+提交中位
  约 75.8ms、进程 ru_maxrss 约 26148KiB
  （含 python 解释器）——duck 三形 create
  仍慢于 sqlite rebuild，峰同量级不报反超；
  phrase+bm25 sqlite 约 26.2ms 对 duck 首搜
  约 19-23ms（口径不同：sqlite 每次付查询、
  duck 首搜含 helper 信任路径）。
- 排锁：事务持有者下 snapshot reader
  row_get 约 6.7ms 旁路（读已 ack 世代）、
  并发 writer 阻塞至 commit、总计约 465ms
  （含 400ms 人为持有）后 ack；qualified
  stream（main.t）慢 reader（不排空）+
  send timeout 300ms：writer 约 968ms 完成
  （含 stream 起始偏移与 fsync），死 reader
  有界、慢推进 reader 仍持读锁至 stream 结束
  （如实列）；sealed 主库无 snapshot 旁路，
  reader 排队至 commit、总计约 443ms（含
  400ms 持有）后读 exact。预算门入测试
  （旁路 <200ms、排队后 ack/读 exact、
  stream writer <3000ms）。
- checkpoint 尾界 16x：阈值钉 16KiB
  （OPENCODE_DUCK_CHECKPOINT_BYTES），
  8 writer x50 group 写 3 轮：writer p50
  约 17-30ms、p95 中位约 38ms、max 中位
  约 85ms（一轮 max 约 748ms 为 fsync
  尖峰、如实列），commit_stats 每轮
  checkpoints=1、checkpoint_ms 0/0/16
  （后台 snapshot 已移锁，swap 尾拷贝+
  fsync+reload 计入 checkpoint_ms），
  commits 约 53-55/400。journal 尾界仍为
  16x 阈值（4x reload-evict、16x snapshot，
  phase253/255 形不变），本阶段量清有界、
  不改界。sqlite 对比形不同（单进程 8 线程
  WAL 单写者串行、wal_autocheckpoint=4 页）：
  p50 约 65-83ms、p95 约 964-1105ms、
  max 约 4.1-6.1s——形状不同不作反超声称，
  只记 duck group commit 尾界有界。
- 热态峰幅度：plain 委托 create 中位约
  108-113ms、首搜约 5.5-6.0ms，树 Pss 热态
  中位 26194KiB（约 25.6MiB，与 phase273
  约 24.8-25.9MiB 同带），空闲轮询约 0.30s
  落 settled 约 10072-10169KiB。预算门：
  热树中位 <32MiB、3s 内落 <16MiB。
  sqlite 进程 ru_maxrss 约 26148KiB 同量级、
  Pss 口径仍高于 sqlite（phase273 约
  18.4MiB），幅度未清、守成。

收尾清单状态更新（phase275 三档）：真阻塞
两项本地准备就绪但均未执行——本体差分脚本
+ CLI + 文档入仓待用户裁定运行，CI 草案
可触发待用户裁定触发；守成项不变，本阶段
四挂着项预算门入 test_duck_phase276；
挂着清单其余项（resolve miss 双 hash、
encode estimate、persist write、daemon 单独
RSS、churn reload、混合 p95、build 口径、
geopoly 无 oracle、真断电、多机、same-size
替换不检出）状态不变。txn 内 fts_create
峰、排锁、checkpoint 尾界、热态峰幅度四项
由「挂着未量」转为「量清有界、预算门守成、
幅度/界本身未清」。

仍落后项（不掩盖）：txn/batch/idem create
中位约 147-168ms 仍高于 sqlite 事务内
rebuild 约 75.8ms；daemon 进程内峰约
26-29MiB VmHWM 未清；热态树 Pss 约
25.6MiB 幅度未清；qualified stream 慢推进
reader 与 sealed 读仍排锁；checkpoint 尾界
16x 不变；其余挂着项同 phase275 清单。
真阻塞仍在：真实 opencode.db 本体差分未
运行、Win/mac CI 未实跑，先于性能。

未验证/诚实界：真实 opencode.db 本体差分
未满足（脚本只用合成库自测，未碰真实库/
真实密钥，未跑模型）；FTS 真实语料同序未
验、CJK 为超集偏离；Windows/macOS 真机与
CI 实跑未清（草案未触发）；真断电耐久未验
（ack 前 fsync 语义未改）；geopoly 无
oracle；全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不支持；
不声称 lion 合并门槛满足，不声称全面超越
sqlite。

验证：新增 test_duck_phase276（33 项：docs/
脚本/CI 草案形、PIE、合成 body-diff 全程 +
哨兵不泄漏 + 源不变、CLI 拒绝覆盖 + 独立
二进制拒绝转换、txn/batch/idem 峰与首搜
中位预算门、热峰中位与 settle、排锁三形、
checkpoint 三轮尾界）。全量 test_duck_*
259 文件亲跑（OPENCODE_DUCK_DAEMON=off；
151 顺序 + 108 四并行切分披露，不冒充单次
顺序全量）：256 pass，3 fail 逐个定位——
phase251 daemon small idle 单样本 5260KiB
超 5248KiB 预算（并行驻留方差、余量 <2%，
与 phase275 的 phase253 同类；已修为 3 次
fresh spawn 取中位、预算不变，修后样本
5080/5188/5272 中位 5188KiB 过）；phase229
sealed reopen 与 phase275 embedded barrier
各一处负载下竞态、隔离顺序复跑均过，未靠
复跑改判全量读数、记为已知 flaky。TMPDIR
钉 .tmp276 并清理。

## 第二百七十七阶段（2026-12-28，挂着项继续清：txn/batch/idem 内 fts_create 延期委托清进程内峰；其余挂着项量清+预算门；FTS 多语言语料与 sealed 维度补；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥（sealed 用合成 machine
id 与运行时生成口令），主库 ack 前 fsync
语义未改。合成 20000 行 phase251-276 形，
预热 2 + 测 5 中位，loadavg 约 0.5-0.6。

一、txn/batch/idem 内 fts_create：清掉。

此前三形在帧内进程内 build（registry 未
ack、helper 读不到），daemon VmHWM 中位
26-29MiB（phase276）。本阶段改为：帧内只
建 registry 行（源表/列/tokenizer 校验仍在
帧内、错误形状不变），refresh 记 pending，
在 ack 点（commit 成功、fsync 之后，registry
已是 acked 文件态）委托 FTS helper 构建，
与 plain fts_create 同路；commit 前 prewarm
helper 与 fsync 重叠。帧内对 pending 索引的
搜索仍进程内 build（未 ack 行的
read-your-writes 不能委托），并转入
built-in-process 名单走 post-commit trust
re-persist；rollback/reload 清 pending，
batch 失败恢复帧前 pending，
savepoint 回滚掉的 create 在 flush 时按
registry 实存跳过，帧内 drop 同样跳过。
ack 点 refresh 是 best-effort 缓存构建：
registry 已耐久，构建失败（如同帧后段
drop 源表）不在 ack 上误报写失败，首搜
重同步或报同一错误。未变更 re-create
（commit 不 dirty）也在 commit/batch 尾
flush。OPENCODE_DUCK_FTS_DEFER=off 恢复
进程内 build（A/B/回滚开关）。

A/B 亲测（同二进制 defer off/on，中位）：
- txn：create+commit 171.6 -> 137.0ms，
  daemon VmHWM 25932 -> 5408KiB，
  daemon Pss 约 3100KiB，首搜约 21 -> 5.6ms。
- batch：create 157.3 -> 167.5ms（本轮
  helper 拉起波动、两轮互有高低，不报延迟
  反超），VmHWM 28132 -> 5336KiB，
  Pss 约 3081KiB，首搜约 18-31 -> 5.6ms。
- idem：create 181.0 -> 148.5ms，
  VmHWM 28192 -> 5432KiB，Pss 约 3170KiB，
  首搜约 18 -> 5.4ms。
daemon 进程内峰清掉（约 5.3MiB = 空闲量级，
预算门 <12MiB 入 test_duck_phase277）；
总延迟同量级（build 仍在 ack 前完成、
只是换进程），不声称延迟反超 sqlite
事务内 rebuild（phase276 约 75.8ms 口径
仍落后）。正确性矩阵亲测：txn 内搜索
ryw + 帧内插入可见、rollback 无 registry、
savepoint 回滚 create 跳过、batch 内
create+search、batch 失败无 registry 且
重试 exact、batch create+drop、idem 重放
与 key 复用拒绝、未变更 re-create、
helper-off 回退、defer-off、kill-9 后
重启搜索 exact、sealed batch create +
重启 exact。

附带真 bug 修复：FTS helper 由 daemon
spawn 时继承了 serve lock fd（及 listen/
accept fd），daemon kill-9 后锁被 helper
持有到其空闲退出（默认 10s），重启 daemon
排 busy-timeout、连接被 reset（本阶段
sealed 重启亲测复现）。三处 fd 加
close-on-exec，锁只归 daemon。

二、其余挂着项量清守成（预算门）。

- 热态树峰：plain 委托 create 中位
  129.7ms（一轮 1012ms 尖峰如实列）、
  首搜约 5.3-5.9ms，树 Pss 热态中位
  24883KiB（约 24.3MiB），空闲约 0.30s
  落 settled 约 8.6-8.9MiB。幅度仍高于
  sqlite 进程口径（phase273 约 18.4MiB
  Pss），未清、守成（门：热树中位
  <32MiB、3s 内落 <16MiB）。
- checkpoint 尾界 16x：阈值钉 16KiB，
  8 writer x50 五轮：p50 中位约 27.9ms、
  p95 中位 35.5ms、max 中位 68.5ms
  （五轮 max 35.7-89.2ms），每轮
  checkpoints=1、commits 54-55/400。
  尾界 16x 本身未改（收紧到 8x 换更频
  snapshot 重写、尾拷贝减半，净收益未
  亲测证明，不冒充已清），量清有界 +
  门（max 中位 <3000ms）。
- qualified stream 慢 reader：send
  timeout 300ms，五轮 writer 中位
  958.0ms（phase276 单轮 968ms 同带）。
  慢推进 reader 仍持读锁至 stream 结束
  （快照化 stream 须解 fold 按路径偏移
  读与 checkpoint rename 的竞态，本阶段
  未攻），死 reader 有界、门 <3000ms。
- sealed reader 排锁：事务持有 400ms
  下 reader 五轮全排队、总计中位
  435.7ms 后读 exact。sealed 主库无
  snapshot 旁路（work file 快照化未攻），
  约束如实保留、门入测试。

三、正确性维度补。

FTS 多语言合成语料（19 文档：英/德
ß+umlaut/法/西/俄/阿/希/中/日/韩/空/
纯标点/4001 词长文/重复词/数字/emoji
分隔/中英混排/连字符）：命中集逐项
exact（phrase/prefix/NOT/缺词空集），
bm25 重复词文档排首、分数升序。与
python sqlite3 3.45.1 FTS5
（unicode61 remove_diacritics 1）oracle
对照：zebra/café/cafe/über/uber/straße/
база/rocket/well/needleterm/phrase 十一
查询 bm25 序完全一致。偏离如实列：
日文查询 duck 命中、sqlite 空集（CJK
超集偏离）；中文/韩文两边同集同序；
中英混排文档使 database 查询序翻转
（duck 0,17 / sqlite 17,0：duck 把 CJK
串切多 token、长度归一不同，两分数
近 tie），集合同、序偏离，归 CJK
分词偏离家族，不冒充同序。

sealed 维度：四模式（none/machine/
user-key/machine+user-key）roundtrip
exact + info 模式核对；错口令/缺口令、
错 machine/缺因子统一拒绝且消息逐字
相同；header/middle/tail 翻字节、截断
1/2、-1、仅 magic 全拒绝；双重 seal
拒绝；非 sealed 输入 unseal 为文档化
明文直通（钉死防静默变义）。daemon
写后 journal 尾截断 3B 与尾翻字节：
重启均统一拒绝（refused-connect），
从不答错行。

收尾清单状态更新（phase275 三档）：真
阻塞两项不变（本体差分脚本待裁定运行、
CI 草案待裁定触发）；守成新增
txn/batch/idem fts_create 延期委托
（daemon 峰约 5.3MiB、门 <12MiB）与
serve lock close-on-exec；挂着清单中
「事务/batch/idem 内 fts_create 进程内
build」一项清掉移除，qualified stream/
sealed 排锁、checkpoint 16x、热态峰
幅度量清守成、界本身未清；其余挂着项
（resolve miss 双 hash、encode estimate、
persist write、daemon 单独 RSS、churn
reload、混合 p95、build 口径、geopoly
无 oracle、真断电、多机、same-size
替换不检出）状态不变。

仍落后项（不掩盖）：三形 create 总延迟
约 137-168ms 仍高于 sqlite 事务内
rebuild 约 75.8ms；热态树 Pss 约
24.3MiB 幅度未清；stream 慢推进与
sealed 读仍排锁；checkpoint 尾界 16x
不变；CJK 分词/bm25 序偏离在；其余
挂着项同 phase275 清单。真阻塞仍在，
先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称
lion 合并门槛满足，不声称全面超越
sqlite。

验证：新增 test_duck_phase277（88 项：
docs/PIE、三形 defer A/B 中位峰门、
延期正确性矩阵、热峰/checkpoint/
stream/sealed 排锁中位门、FTS 语料 +
oracle、sealed 四模式/拒绝/损坏/
journal 尾）。全量 test_duck_* 260 文件
亲跑（OPENCODE_DUCK_DAEMON=off，四并行，
不冒充单次顺序全量）：256 pass，4 fail
逐个隔离——phase192 respawn、phase254
idle VmHWM、phase268 writer max 计时
三处顺序复跑均过；phase253 idle VmHWM
预算门（5248KiB）并行中位 5252KiB、
顺序三跑中位 5248/5252/5240KiB 跨门
两侧，为 phase275/276 已记的余量 <2%
驻留方差 flaky，未靠复跑改判全量读数。
TMPDIR 钉 .tmp277 并清理。

## 第二百七十八阶段（2026-12-28，挂着项继续清 + lion 三项：CJK bm25 长度单位、stream spool 解排锁、checkpoint 尾界倍数 A/B、热峰拆分、spawn fd CLOEXEC 全扫、flaky 预算门修阈值；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥（sealed 用合成 machine
id），主库 ack 前 fsync 语义未改。合成
20000 行 phase251-277 形，预热 2 + 测 5
中位，loadavg 约 0.7-0.9。

一、CJK 偏离：范围收窄到含 CJK 叶的查询。

bm25 文档长度改四分之一 token 单位：词
token 计 4，CJK token 段（unigram+bigram，
bigram 为辅助词不计长）整段计 4，即 sqlite
对无空格 CJK 串计的那个 token。此前按索引
token 计数，n 字 CJK 串计 2n-1，混排文档
长度膨胀约 3 倍、非 CJK 查询序与 sqlite
翻转（phase277 语料 doc17）。改后每文档
长度/4 与 sqlite token 数逐文档相等、avg
相等：无 CJK 叶的查询分数与序与 sqlite
FTS5 unicode61 精确一致，混排文档在内；
无 CJK 语料逐位不变（均匀 x4，bm25 只用
长度比）。长串按字数/4 计的中间方案先测
后弃：长串混排文档（语料 doc19/20）在纯
拉丁查询上仍与 sqlite 翻转。tokenizer
版本升 tok5-...-lenq4，旧 sidecar 指纹
不符自动重建、不混单位。ascii/trigram
索引均匀 4/token 不变。相邻 CJK 串仅以
分隔符相隔时在 token 流中合并为一段计
（明记近似）。

亲测（23 文档语料 = phase277 十九文档 +
长/短 CJK 混排与纯 CJK 各二，python
sqlite3 FTS5 oracle 带分数）：database
序 duck=sqlite=17,0,19,20（phase277 为
翻转），zebra/café/cafe/über/uber/straße/
база/rocket/well/needleterm/phrase 十一
查询序全同。偏离范围明记：仅含 CJK 叶
的查询——中文查询 duck 命中 21,19,7,17,
22,20、sqlite 17,22,7,20（超集，序无
等价：长度按段计、tf 按 unigram/bigram
出现计，长串重复词可压过短精确文档）；
日文 duck 命中、sqlite 空集；韩文同集。
增量删改后 database 序与全量重建一致。

二、qualified/plain stream 排锁：spool 解。

大表 list/stream 回复（>4096 且 ≤262144
行、非事务会话）先在读锁内 fold 进匿名
临时文件（unlink、0600、O_CLOEXEC），
放锁后再拷 socket；慢 reader 只堵自己
连接。界明记：小表直发（socket 缓冲内
排空）、超 262144 行直发靠 send timeout、
事务会话直发（未提交行不落 spool）、
spool 建失败回退直发、fold 中途写失败
断连接不发半帧。OPENCODE_DUCK_STREAM_
SPOOL=off 为 A/B/回滚开关。亲测慢 reader
（不读、send timeout 300ms）writer 中位
938.9 -> 43.2ms（spool fold 本身量级；
复跑 957.4 -> 20.3ms）；
快 reader row_list 20000 行 exact、事务
内见未提交行 exact。

sealed reader 排锁复测：事务持有 400ms
下 reader 中位 443.4ms 后读 exact，未攻
（sealed 快照旁路未做），约束保留。

三、checkpoint 尾界：倍数旋钮 + A/B，
默认 16 不收紧有据。

OPENCODE_DUCK_CKPT_TAIL_MULT（[4,16]，
默认 16）控制 snapshot 尾界倍数。亲测
须真跨界：8 writer x50、阈值钉 16KiB、
每写 1KiB body（尾约 400KiB；phase277
小 body 尾未跨 4x、只触发 reload-evict，
本阶段勘误量法）。中位：16x writer
p50/p95/max 18.5/84.0/172.4ms、checkpoint
_ms 42、reload 1.0ms；8x 33.9/95.9/
165.9ms、127ms、0.4ms；4x 39.0/110.1/
245.0ms、172ms、0.3ms。收紧尾界换
snapshot 重写更频、writer 延迟与总
checkpoint 时间都涨，crash-replay 只省
约 0.6ms——默认保持 16，旋钮留作运维
取舍；尾界本身仍在清单挂着（量清、
默认有据，不冒充已清）。

四、热态峰：拆分量清，GC 点不动。

plain 委托 create 后树 Pss 中位 25719KiB
（约 25.1MiB，phase277 约 24.3MiB 同带），
helper VmHWM 中位 24908KiB 为主体、
daemon 约 5MiB 量级。helper GC overhead
A/B：25 -> 树 26541KiB、create 134.0ms；
40（现行）25719KiB、116.9ms；60 ->
27408KiB、114.3ms。现行 64k/40 仍在
峰/延迟前沿，不动。幅度仍高于 sqlite
进程口径（phase273 约 18.4MiB Pss），
未清、预算门 <32MiB 守成。

五、spawn fd 继承全扫（lion 项）。

duck 全部 spawn 路径（daemon 拉 helper、
client 拉 daemon/reader、helper 自身
serve）逐 fd 审计：lib/duck_*.ml 全部
46 处 Unix.openfile 加 O_CLOEXEC（锁、
日志、db/segment、sidecar、sealed work、
checkpoint 临时、spool 等，含多线程下
他线程 spawn 时正开着的瞬态 fd）；socket
四处（daemon listen/accept phase277 已修，
本阶段补 client connect、helper connect/
listen/accept）set_close_on_exec/
accept ~cloexec。C stubs 无 open/socket
自有 fd（mmap 经 OCaml fd）。open_in_bin
等 channel 为瞬态、且不跨 spawn 存活，
明记不在覆盖内。亲测：helper /proc fd
只有自身 listen/accept socket + stdio，
不继承 daemon 锁/db/daemon socket；
daemon kill-9 后重启 50.9ms ping 通，
不排 helper 持锁。源码扫描门入
test_duck_phase278 防回归。

六、flaky 预算门修阈值（lion 项）。

daemon idle VmHWM 门 5248KiB 坐在分布
中心：phase274-277 样本 4996-5276KiB，
phase277 全量 median-of-3 仍跨门
（5248/5252/5240KiB），采样法救不了。
本阶段 15 次 fresh spawn 分布：中位
5212KiB、max 5388KiB。预算抬到 5632KiB
（5.5MiB，高于见过的最高样本约 5%），
phase228-254 全部 daemon-idle 5248 门
同改（23 文件）；真驻留回归超约 350KiB
仍红。phase77 计时、phase273 热峰、
phase274 churn 门本轮全量未抖（见验证），
不预先放宽。

收尾清单状态更新（phase275 三档）：真
阻塞两项不变（本体差分脚本待裁定运行、
CI 草案待裁定触发），清单 CJK 条目已
按本阶段范围重写；守成新增 stream spool
（慢 reader writer 中位约 43ms）、CLOEXEC
全覆盖、idle 门 5632KiB；挂着清单中
「qualified stream 排锁」清掉（界内；
超界/事务直发如上明记），CJK 偏离收窄
为含 CJK 叶查询、checkpoint 尾界量清
默认有据、热态峰幅度与 sealed 排锁
仍挂；其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、build
口径、geopoly 无 oracle、真断电、多机、
same-size 替换不检出）状态不变。

仍落后项（不掩盖）：热态树 Pss 约
25.1MiB 幅度未清；sealed 读仍排锁；
checkpoint 尾界 16x 不变；含 CJK 叶
查询超集偏离在；三形 fts_create 总延迟
仍高于 sqlite 事务内 rebuild；其余
挂着项同 phase275 清单。真阻塞仍在，
先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称
lion 合并门槛满足，不声称全面超越
sqlite。

验证：新增 test_duck_phase278（43/43：
docs/PIE、CJK 语料 + oracle + 增量、
checkpoint 三倍数 A/B、stream spool
A/B + exact、热峰三 GC 点、sealed 排锁、
CLOEXEC 源码扫描 + fd 审计 + kill-9
重启、idle 分布）。全量 test_duck_*
261 文件亲跑（OPENCODE_DUCK_DAEMON=off，
四并行，不冒充单次顺序全量）：259 pass，
2 fail 均为本阶段行为变更的旧期望——
phase202 CJK 序（长度按段计后并列按
ord，期望已按新语义更新）、phase269
慢 stream 堵 writer（spool 后不堵，
该臂钉 SPOOL=off 保留直发量测）；两处
修正后顺序复跑均过。idle 门抬阈后
phase228-254 本轮无一抖红。TMPDIR 钉
.tmp278 并清理。

## 第二百七十九阶段（2026-12-28，挂着项继续清：sealed main 点读快照旁路清排锁、identify 无锁、rename 重试解锁；热峰/checkpoint/CJK 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥（sealed 用合成 machine
id），主库 ack 前 fsync 语义未改。合成
20000 行 phase251-278 形，预热 2 + 测 5
中位。

一、sealed main 读排锁：快照旁路清掉。

snapshot_read 原对 sealed main 直接回退
rw 锁路径，事务持有 400ms 下 reader 中位
443.4ms（phase278）。本阶段 sealed main
改读 session work file（0700 私有目录内
明文文件），与 plain main 读 db_path 同形：
stat ino/size、generation pool、
refresh_snapshot_classified 增量刷新、
rename-under-read 有界重试、row_list
8192 门、attached qualified 镜像 sync
全部复用。语义：事务未提交只在内存、
work file 不动，reader 答 pre-txn acked
态不排队；commit 先 save work file 再封存
fsync 后 ack，ack 后 refresh 给
read-your-writes；rollback/savepoint
回滚不写文件、快照不可见。诚实窗口与
plain 同口径：commit 在途 work file 已
append、封存 fsync 未完时快照可能见完整
未 ack 帧（WAL-like），但永不见未提交
事务行（该字节 commit save 前不存在于
文件）。work file rename（checkpoint
evict/reseal snapshot rewrite、reload
unseal rename）换 inode，靠 stat 纪律
丢弃错代结果、有界重试后回退锁路径，
不答错代。plain mount（sealed main 下）
镜像加入旁路；sealed mount 文件为 sealed
字节、镜像 load 失败回退锁路径 exact，
mount 旁 intent-pending 同样回退；fresh
sealed 无 work file 时 stat 缺失回退锁
路径。OPENCODE_DUCK_SEALED_SNAP=off
回 pre-279 锁路径（A/B/回滚开关）。

附带两件：identify 只答不变 db_path、
不碰 db 状态，原作读 op 排 rw 锁，新连接
点读仍在 connect-time identify 上等满
事务持有（实测只改 snapshot 后 fork-connect
形仍 448.5ms），改同 ping 无锁，batch/
事务内形仍走 apply_op 字节一致。
rename-under-read 重试原在 generation
锁内递归（每重试涨一 pool generation、
SNAP_POOL=1 时排自己持有的 generation
自死锁），改解锁后重试；sealed work
rename 更频，此路径更热。

亲测 A/B（fork-connect reader：connect +
identify + 2 点读，与 phase276-278 同形，
400ms 事务持有）：旁路开中位 12.7ms、
5/5 不排队、pre-txn exact、未提交行
不可见、commit 后 ryw exact；off 臂中位
447.5ms、5/5 排队后 exact。正确性全
exact：acked ryw、rollback 期内/后
不可见、savepoint rollback_to 期内仍
pre-txn、commit 后 kept exact/dropped
absent、plain mount qualified exact +
ryw + 事务期隐藏未提交、sealed mount
排队回退 exact 且 main 旁路不受影响、
并发 8 reader 事务期 exact、kill-9
重启 base/ryw/savepoint-kept exact 且
rolled-back absent。代价明记：sealed
generation 读后即丢、dispatch 回复前
compact（保留 generation 时 phase229
60k 行 sealed daemon VmRSS 15308KiB
破 <14336KiB 驱逐预算，丢弃后复测
12952KiB 复绿；下一次 sealed 读 fresh
load work file，中位仍约 12.7ms）；
sealed daemon 快照读后 Pss 约
11126KiB/VmHWM 约 14588KiB（打印未设
门）。界明记：row_list 线上走 dispatch_list
流式读锁、不进 snapshot_read，门内/门外
exact 已钉、事务期排队 plain/sealed
一致，未声称 list 旁路（generation
fold+spool 是另一阶段的活）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25654KiB（约 25.1MiB，
create 133.6ms、first 5.6ms，3 reps），
幅度仍高于 sqlite 进程口径，未清、预算门
守成。checkpoint 尾界默认倍数单 rep：
8x50 写 p50/p95/max 30.4/65.8/319.8ms、
checkpoints=16、file 4497972B、reload
1.0ms，默认 16 不变（phase278 A/B 有据）。
CJK 小样本：含 CJK 叶查询 duck
21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序 17,19,20,0 两侧一致，
偏离范围同 phase278 定界、未清。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；守成新增 sealed main 点读快照
旁路（reader 中位约 12.7ms、off 对照
约 447.5ms）与 identify 无锁；挂着清单
中「sealed 读排锁」清掉（sealed mount
读与 row_list 流式读仍走锁路径、界内
明记），热态峰幅度、checkpoint 16x、
含 CJK 叶查询超集仍挂；其余挂着项
（resolve miss 双 hash、encode estimate、
persist write、daemon 单独 RSS、churn
reload、混合 p95、build 口径、geopoly
无 oracle、真断电、多机、same-size
替换不检出）状态不变。phase276/277/278
的 sealed 排队测量改钉 SEALED_SNAP=off
保留历史口径。

仍落后项（不掩盖）：热态树 Pss 约
25.1MiB 幅度未清；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；sealed
mount 读与 row_list 流式读仍排锁；
三形 fts_create 总延迟仍高于 sqlite
事务内 rebuild；其余挂着项同 phase275
清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改；commit 在途见未 ack 帧为
设计内 WAL 口径，未做故障注入钉死）；
geopoly 无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享同一
库文件不支持；不声称 lion 合并门槛
满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase279 47/47
（docs/PIE、sealed 旁路 A/B 中位门、
rollback/savepoint/plain+sealed mount/
并发 8 reader/kill-9 exact、热峰/
checkpoint/CJK 复测）；phase276 33/33、
277 88/88、278 43/43（sealed 排队测量
钉 SEALED_SNAP=off 后）、254/255/262/
264/269 全绿。全量 test_duck_* 262 文件
亲跑（OPENCODE_DUCK_DAEMON=off，四并行，
不冒充单次顺序全量）：258 pass，4 fail
逐个定位——phase229 sealed RSS 为本阶段
generation 常驻回归，改读后丢弃 +
compact 后隔离复跑 68/68；phase267
writer max 计时隔离 34/34；phase277/278
为 /dev/shm sealed 临时目录残留填满
（244 个 kill-9 残留）致 No space，
清理后隔离复跑 88/88、43/43。最终
二进制为全量 + 隔离复跑组合证据，
不冒充单次全量全过。TMPDIR 钉 .tmp279
并清理，/dev/shm 残留已清。

## 第二百八十阶段（2026-12-28，挂着项继续清：row_list/流式读快照 generation fold+spool、sealed mount work 文件镜像；热峰/checkpoint/CJK/fts_create 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥（sealed 用合成 machine
id），主库 ack 前 fsync 语义未改。合成
20000 行 phase251-279 形，预热 2 + 测 5
中位。

一、row_list/流式读排锁：快照 fold+spool 清掉。

dispatch_list 原在 rw 读锁下 fold 活 db，
事务持有期间 plain/sealed list 同排队
（phase279 钉 parity）。本阶段非事务
list（row_list/row_list_qualified/
row_list_stream/row_list_qualified_stream）
改 fold 快照 generation（plain 读 db 文件、
sealed main 读 session work file，与点读
同源）进匿名 spool（0600、O_CLOEXEC、
先 unlink），generation 锁内 fold、stat
纪律核 main/mount inode+size、sealed
generation 读后即丢+compact 后才把 spool
拷到 socket：事务持有不排队、慢 reader
不堵 writer、答 pre-txn acked 态与点读
同语义；commit ack 后 refresh 给 ryw；
rollback 行不可见；事务 session 自身
list 仍直发见未提交行。界明记：至多
262144 行（phase278 spool 界，超界走锁
路径）、未知 schema/畸形名/主文件缺失/
spool 建失败回退锁路径 exact error，
acked generation 无此表答 generation
exact error（pre-txn 语义）；acked
generation 无表但事务内新建的表 list
同样答无表，与点读一致。
OPENCODE_DUCK_LIST_SNAP=off 回 pre-280
锁路径（A/B/回滚）。

亲测 A/B（plain main，400ms 事务持有，
reader row_list 20000 行）：旁路开中位
86.8ms、5/5 不排队、pre-txn exact
（20000 行、未提交行不可见）、commit
后 ryw exact；off 臂中位 528.2ms、5/5
排队后 exact（20001 行）。sealed main
list/stream/qualified list 事务期
pre-txn exact、stream 20000 行 exact。

二、sealed mount 读排锁：work 文件镜像清掉。

attachment 增 a_snap_path（sealed mount
的 session work 文件，0700 私有目录内
明文、acked 态构造同 phase279 sealed
main），attached_databases/mounts 镜像
携带，attach 后镜像从活注册表刷新、
reload 重挂后同样刷新（新 work 路径，
旧镜像靠 same_mount 含 snap_path 丢弃）。
sync_snapshot_attachments 改从 snap
source load/refresh（原 load sealed
字节必失败回退锁路径），intent-pending
仍盯 att_path 拒绝旁路；mount stat 纪律
改 stat snap source；sealed mount 参与
的 generation 读后即丢+compact（plain
main 下同样，保 phase279 驻留界）。
OPENCODE_DUCK_SEALED_SNAP=off 时 sealed
mount 回锁路径。

亲测：sealed main 下 sealed mount
qualified 点读/list 事务期不排队、
pre-txn exact、未提交 mount 行不可见、
commit 后 ryw exact；plain main 下
sealed mount off 臂排队后 exact（A/B）；
kill-9 重启 list/base exact、rolled-back
absent；未知表/未知 schema error exact
（no such table / no such schema）。
sealed daemon list/mount 读后 Pss
9341KiB/VmHWM 12776KiB（打印未设门）。

三、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25739KiB（约 25.1MiB，
create 中位 109.6ms、first 5.7ms，预热
1+测 5），幅度仍高于 sqlite 进程口径，
未清、预算门 <32MiB 守成。fts_create
总延迟同形对照：duck 委托 create 中位
109.6ms，sqlite external-content FTS5
rebuild（WAL+synchronous=FULL，含 commit
fsync，预热 2+测 5 中位）112.8ms——
本形基本打平、区间波动，不报稳定反超；
更早形状 duck 仍落后（phase271），
build 口径差异（sidecar vs shadow 表）
明记，挂着不摘。checkpoint 尾界默认
倍数单 rep：8x50 写 p50/p95/max
27.2/69.8/150.8ms、checkpoints=15、
file 4498029B、reload 1.1ms，默认 16
不变。CJK 小样本同 phase279：含 CJK
叶查询 duck 21,7,19,22,17,20 为 sqlite
22,17,7,20 超集，database 序两侧一致，
偏离未清。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；守成新增 list 快照 spool
（reader 中位约 86.8ms、off 对照约
528.2ms）与 sealed mount work 镜像；
挂着清单中「sealed mount 读与 row_list
流式读走锁路径」清掉（超 262144 行、
未知 schema 仍锁路径，界内明记），
热态峰幅度、checkpoint 16x、含 CJK
叶查询超集、fts_create/build 口径仍挂；
其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机、
same-size 替换不检出）状态不变。
phase279 的 list/sealed-mount 排队期望
改新语义，off 臂 A/B 由本阶段钉。

仍落后项（不掩盖）：热态树 Pss 约
25.1MiB 幅度未清；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本形打平、
旧形落后）；list 超界仍排锁；其余挂着
项同 phase275 清单。真阻塞仍在，先于
性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改；commit 在途见未 ack 帧为
设计内 WAL 口径）；geopoly 无 oracle；
全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件
不支持；不声称 lion 合并门槛满足，
不声称全面超越 sqlite。

验证：新增 test_duck_phase280 31/31
（docs/PIE、list A/B 中位门、sealed
main list/stream、sealed mount 旁路+
off 臂、rollback/ryw/error/kill-9
exact、热峰/fts_create 对照/checkpoint/
CJK 守成）；phase276 33/33、277 88/88、
278 43/43、279 47/47、269 32/32（慢
stream off 臂加钉 LIST_SNAP=off）、
264 35/35（att_snap_path 构造补齐）、
262/255/254/212/210 全绿。全量
test_duck_* 263 文件亲跑
（OPENCODE_DUCK_DAEMON=off，四并行，
中途运行时重启后补跑未完成 119 文件，
不冒充单次顺序全量）：262 pass，1 fail
为 phase268 writer max 计时（四并行
污染），隔离复跑 41/41。最终二进制为
全量 + 隔离复跑组合证据。TMPDIR 钉
.tmp280 并清理，/dev/shm 残留已清。

## 第二百八十一阶段（2026-12-28，挂着项继续清：same-size 替换头/尾摘要检出、list 界绑行数上限；热峰/checkpoint/CJK/fts_create 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行 phase251-280 形
（base 4086095B），预热 2 + 测 5 中位。

一、same-size 不同内容替换：头/尾摘要清掉
（中段界明记）。

db 值保留 base 区 [0, base_len) 首/尾各
4096B 摘要（短于 8KiB 全区），load（v2/
v3+）、snapshot save、journal append、
snapshot refresh 后刷新，salvage 清除。
stale_base 尺寸仍合时比对摘要：同尺寸
异内容替换触及头/尾（rename 或原地、
mtime 还原与否）一律分类拒绝、journal
保留、文件逐字不动；identical copy
rename 摘要相同、不被 stale_base 误拒
（resident db 照 phase150 直接落地；lazy
载入 db 重写时遇既有 segment inode 守卫
分类拒绝、重载重试落地，两形亲测钉死）。
daemon 空闲期外部同尺寸尾翻转后 row_put
分类拒绝、不 ack、文件不动。界明记：
>8KiB base 的中段同尺寸改写摘要窗不覆盖、
仍不检出（与 phase229 generation token
同界、窗更宽；现行写路径只有 append/
rename，不做中段改写），测试钉死不藏。
保存路径代价：append save 中位 23.6ms
（预热 2+测 5，fsync 主导、轮间 17-50ms
方差，摘要两读 8KiB 在噪声内），宽门
<150ms 守成。

二、list 超 262144 行排锁：界绑上限清掉。

spool/list 快照界由字面 262144 改绑
D.max_rows（表行数上限本身）：无表可超
上限，故超界锁路径回退在上限存续期间
不可达，上限放宽时界随之放宽。亲测
262144 行表（base 2909556B）事务持有期
row_list 在持有未释放时完成（约 609ms，
fold 本身耗时）、pre-txn exact 262144 行、
未提交行不可见；超上限一行 insert 分类
拒绝。未知 schema/畸形名仍锁路径 exact
error（phase280 语义不变）。

三、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 31109KiB（约 30.4MiB，
create 中位 135.8ms、first 4.9ms，预热
1+测 5）：高于 phase280 轮的 25.1MiB，
同环境重跑 phase280 亦约 30.9MiB（单 rep
25.6MiB），Pss 随页共享状态漂移、非本
阶段回归；幅度仍高于 sqlite 进程口径，
未清，守成门改宽为 <40MiB 粗回归界。
fts_create 委托中位 135.8ms 对 sqlite
external-content FTS5 rebuild 中位
137.5ms（WAL+synchronous=FULL 含 commit
fsync，预热 2+测 5）：本形基本打平、
波动不报反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 17.4/75.2/131.5ms、
checkpoints=15、file 4497971B、reload
1.1ms，默认 16 不变。CJK 小样本同
phase279/280：含 CJK 叶查询 duck
21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致，偏离未清
（CJK 子串层为 phase202 有意设计，清掉
即删功能，维护模式不动）。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；挂着清单中「same-size 不同内容
替换不检出」收窄为中段界、「list 超
262144 行排锁」清掉（界绑 max_rows）；
热态峰幅度、checkpoint 16x、含 CJK
叶查询超集、fts_create/build 口径仍挂；
其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 30.4MiB、Pss 漂移明记）；
checkpoint 尾界 16x 不变；含 CJK 叶
查询超集偏离在；fts_create/build 口径
未摘挂（本形打平、旧形落后）；same-size
中段改写界在；其余挂着项同 phase275
清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase281 24/24
（docs/PIE、same-size 头/尾/rename/mtime
还原/identical 两形/append 链/中段界/
daemon 不 ack、save 守成、list 上限、
热峰/fts_create 对照/checkpoint/CJK
守成）；相关 phase140/150/229/254/268/
274/275/276/277/279/280 全绿，phase278
相关轮 42/43（stream spool 计时项）、
全量轮内绿。全量 test_duck_* 264 文件
亲跑（OPENCODE_DUCK_DAEMON=off，四并行
披露，不冒充单次顺序全量）：264 pass、
0 fail。TMPDIR 钉 .tmp281 并清理。

## 第二百八十二阶段（2026-12-28，挂着项继续清：same-size 中段改写全区摘要清掉（≤16MiB）、超 cap 五窗收窄；热峰/checkpoint/CJK/fts_create 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行 phase251-281 形
（base 4086095B），预热 2 + 测 5 中位。

一、same-size 中段改写：全区摘要清掉。

phase281 头/尾 4096B 窗口余中段界。本阶段
base 摘要改：base 区 ≤16MiB 时全区流式
哈希（64KiB lane128 分块、块偏移入帧、
末 lane128 合并），load/snapshot save/
journal append/snapshot refresh 后刷新，
stale_base 尺寸仍合时比对——同尺寸异内容
替换触及中段任何位置（原地或 rename、
mtime 还原与否）一律分类拒绝、journal
保留、文件逐字不动；identical copy rename
摘要相同、phase150 语义不变。>16MiB 改
五窗（头/1/4/1/2/3/4/尾各 4096B），窗间隙
同尺寸改写为明列界（现行写路径只有
append/rename，不做中段改写）。
OPENCODE_DUCK_FULL_DIGEST=off 回 phase281
头/尾窗（A/B/回滚）。摘要为并发/损坏检查、
非 MAC，明记。

亲测：中段七偏移（1/8、1/4+12345、3/8、
1/2、5/8、3/4+999、7/8）原地翻转全拒绝、
文件不动、恢复 acked 字节后同一 db 值
重试落地 exact；rename+mtime 还原中段
翻转拒绝；own appends 五连后外部中段翻转
拒绝；daemon 空闲期中段翻转 row_put 不 ack、
文件不动；attached schema 中段翻转
save_schema 拒绝、attached 字节不动；
off 臂中段界钉死。超 cap 形（base
20797240B）：1/2、1/4 窗内翻转拒绝，1/8
间隙翻转不拒绝（界钉死不藏）。
代价 A/B（交替 reps，预热 2+测 5 中位）：
load 中位 off 约 0.24ms / on 约 0.99ms
（全区哈希约 +0.75ms/4MiB）。stale 检查
先比 stat 指纹（ino/size/mtime/ctime，
记录时哈希前后 stat 稳定才存）：指纹未变
免读摘要（原地写必动 mtime/ctime、utimes
还原 mtime 动 ctime、rename 动 inode），
指纹变了才全区比对（chmod/atime 类元数据
触碰走比对、内容未变照常放行）。append
save 中位 off 19.03ms / on 19.27ms（余
record 一遍全区哈希，fsync 方差内；指纹
快路径前一轮 on 34.36 对 off 28.55ms）。
compaction 后 record 回读一遍新 base
（phase140 rchar 门按 kernel copy + digest
record 口径更新，verification read 回归
仍红，20/20）。摘要 scratch 为进程级
单例复用（64KiB 分块、acc 几何增长、
lane128 直写 stub）：phase147-149/157
分配上界全绿（147 delta 110840B<160000、
157 9400992<9450000）；sealed daemon
60k 行 VmRSS 14164KiB 过 <14336KiB 门
（off 臂 12892KiB，全区哈希读使堆驻留
约 +1.3MiB、余量收窄，明记）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位两轮 31694/26370KiB
（约 30.9/25.8MiB，Pss 随页共享漂移，
同日 phase281 基线轮 31046KiB），create
中位两轮 181.6/110.6ms、first 约 5.2-
5.6ms，幅度仍高于 sqlite 进程口径，未清，
守成门 <40MiB 粗回归界。
daemon Pss 约 3.7MiB/VmHWM 约 6.0MiB
（全区摘要分块缓冲在堆内量级，
小库 idle 门不受影响、见全量）。
fts_create 委托中位两轮 181.6/110.6ms 对
sqlite external-content FTS5 rebuild 中位
110.5/106.9ms（WAL+synchronous=FULL 含
commit fsync，预热 2+测 5）：一轮落后、
一轮基本打平（同日早轮 137.3 对 108.8、
134.0 对 139.0，波动大、不报反超），
口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep 两轮：
8x50 写 p50/p95/max 30.4/106.4/225.4ms
与 18.4/123.2/1964.3ms（第二轮 loadavg
约 2.9、max 尖峰如实列）、checkpoints
均 15、file 约 4497960B、reload 约
2.1-2.4ms，默认 16 不变（phase278 A/B
有据）。
CJK 小样本同 phase279-281：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致，偏离未清
（CJK 子串层为 phase202 有意设计，清掉
即删功能，维护模式不动）。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；挂着清单中「same-size 中段改写
不检出」清掉（≤16MiB 全区；>16MiB 窗间隙
为新明列界）；热态峰幅度、checkpoint
16x、含 CJK 叶查询超集、fts_create/build
口径仍挂；其余挂着项（resolve miss 双
hash、encode estimate、persist write、
daemon 单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。phase281 中段期望改新语义，off 臂
保留旧界钉。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（两轮约 25.8-30.9MiB）；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（一轮落后、
一轮打平，波动不报反超）；>16MiB base
窗间隙同尺寸改写界在；其余挂着项同
phase275 清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase282 29/29
（docs/PIE、中段七偏移/rename+mtime/
identical/append 链/off 臂/daemon 不 ack/
attached/超 cap 五窗与间隙界、load/save
A/B、热峰/fts_create 对照/checkpoint/CJK
守成）；相关 phase140 20/20、147 12/12、
148 13/13、149 14/14、157 15/15、229
68/68、278 43/43（direct 臂补钉
LIST_SNAP=off，off 中位 952.3ms 对 spool
38.7ms；此前两臂同约 40ms 使 beats 检查
flaky）、281 25/25 全绿。全量 test_duck_*
265 文件亲跑（OPENCODE_DUCK_DAEMON=off，
四并行披露，不冒充单次顺序全量）：264
pass，1 fail 为 phase275 embedded barrier
竞态（四并行负载下，隔离顺序复跑两轮
71/71），不冒充单次全量全过。此前两轮
全量定位的 phase147-149/157 分配上界与
phase229 sealed RSS、phase278 stream
计时已逐个修后隔离全绿。TMPDIR 钉
.tmp282 并清理，/dev/shm 残留已清。

## 第二百八十三阶段（2026-12-28，挂着项继续清：>16MiB 窗间隙分段全区摘要清掉、append 增量记录；热峰/checkpoint/CJK/fts_create 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成小形 20000 行（base
4086095B）与大形（base 20797240B），预热
2 + 测 5 中位。

一、>16MiB 窗间隙：分段全区摘要清掉。

phase282 ≤16MiB 全区哈希、超 cap 五窗余
窗间隙界。本阶段 base 摘要改 1MiB 分段：
每段 64KiB lane128 分块（块偏移入帧）合
并为段摘要，保留摘要为段摘要 hex 串，
任意大小全区覆盖。记录分工：load 与
snapshot 重写全区哈希一次；journal append
与 snapshot refresh 回放只复用旧 base_len
之前完整段的摘要、从含旧尾的段起重哈希，
ack append 记录为 O(段+帧) 不随 base 增长；
stat 指纹未变仍免读（phase282），指纹变
了才全区比对（元数据触碰走比对、内容未
变照常放行；大 base 此路 O(base) 明记）。
复用段不重读：前缀若被翻转，保留摘要仍
述 acked 字节，后续指纹失配比对拒绝、
不收编翻转。OPENCODE_DUCK_FULL_DIGEST=off
回 phase281 头/尾窗（A/B/回滚，中段界钉
死）。摘要为并发/损坏检查、非 MAC，明记。
scratch 仍进程级单例（64KiB+段帧约 320B）。

亲测：大形十偏移（原窗内 1/4、1/2、原
间隙 1/8、3/8、5/8、7/8、窗后 +4096、
段界 -1/0/+1）原地翻转全拒绝、文件不
动、恢复 acked 字节后同一 db 值重试落
地；大形 append 链 30 连后旧段（1/8）与
append 尾部翻转均拒绝、恢复后重试落地；
daemon 空闲期大形间隙翻转 row_put 不 ack、
文件不动；attached 大形间隙翻转
save_schema 拒绝、attached 字节不动；小形
中段七偏移/rename+mtime/identical resident/
append 链/off 臂/daemon/attached 同
phase282 全绿。正确性维度新钉：identical
copy rename over lazy-loaded 大 base 时摘要
合（stale_base 过）但 lazy 段 fd inode 守卫
分类拒绝、journal 保留、reload 重试落地
（resident 形照常 save，phase150 语义不变；
loaded 形此语义明列、不藏）。
代价 A/B（交替 reps，预热 2+测 5 中位）：
大形 load off 约 0.26ms / on 约 4.75ms
（全区哈希 20MiB 一次性约 +4.5ms），大形
append save off 约 42.09ms / on 约 37.31ms
（fsync 方差内、增量记录不随 base 涨）；
小形 load off 约 0.23ms / on 约 1.07ms，
append save off 约 18.77ms / on 约 20.70ms。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25943KiB（约 25.3MiB，
Pss 随页共享漂移），create 中位 104.7ms、
first 约 5.7ms，幅度仍高于 sqlite 进程口
径，未清，守成门 <40MiB 粗回归界。
fts_create 委托中位 104.7ms 对 sqlite
external-content FTS5 rebuild 中位 107.8ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮基本打平，历轮波动
大、不报反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 18.9/83.4/140.9ms、checkpoints
15、file 4498021B、reload 2.2ms，默认 16
不变（phase278 A/B 有据）。
CJK 小样本同 phase279-282：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致，偏离未清
（CJK 子串层为 phase202 有意设计，清掉
即删功能，维护模式不动）。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；挂着清单中「>16MiB 窗间隙同尺寸
改写不检出」清掉（分段全区、任意大小）；
热态峰幅度、checkpoint 16x、含 CJK 叶
查询超集、fts_create/build 口径仍挂；
其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。phase282 间隙期望改新语义，off 臂
保留旧界钉。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.3MiB）；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮打平、
历轮波动不报反超）；大 base load 全区
哈希约 +4.5ms/20MiB、指纹失配比对
O(base)；identical rename over lazy-loaded
base 分类拒绝须 reload；其余挂着项同
phase275 清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase283 41/41
（docs/PIE、小形中段七偏移/rename/identical/
append 链/off 臂/daemon/attached、大形十
偏移/append 链旧段+尾/identical lazy 拒绝
reload/daemon 不 ack/attached、大形与小形
load/save A/B、热峰/fts_create 对照/
checkpoint/CJK 守成）；相关 phase140 20/20、
147 12/12、148 13/13、149 14/14、150
16/16、157 15/15、229 68/68、254 51/51、
274 40/40、281 25/25、282 29/29 全绿，
phase275 首跑 70/71（embedded barrier
竞态、已知 flaky），隔离复跑两轮 71/71。
全量 test_duck_* 266 文件亲跑
（OPENCODE_DUCK_DAEMON=off，四并行披露，
不冒充单次顺序全量）：265 pass，1 fail 为
phase275 embedded barrier 竞态（四并行负载
下；隔离复跑两轮 71/71，见上），不冒充
单次全量全过。TMPDIR 钉 .tmp283 并清理。

## 第二百八十四阶段（2026-12-29，挂着项继续清：年轻指纹信任界清掉（粗粒度时间戳同 tick 翻转）、verified_base 同规则；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成小形 20000 行（base
4086095B）与大形（base 20797240B），预热
2 + 测 5 中位。

一、年轻指纹信任界清掉（粒度感知）。

phase282 起 stat 指纹（inode/size/mtime/
ctime）未变即免读摘要。粗粒度时间戳文件
系统（FAT 2s、HFS+/ext3 1s、部分网络挂载）
上，记录同一 tick 内的原地翻转四元组全等，
跳过连摘要都不读——phase282「指纹未变证明
哈希字节仍在」在此形不成立。本阶段信任
规则改粒度感知：两时间戳均 ≥2s 旧（其后
翻转必盖新戳、不能舍入回记录值），或任一
时间戳带亚毫秒余数（证明该戳 tick 细于
1ms、翻转必盖新戳），才信任跳过；年轻且
毫秒对齐的指纹——正是粗粒度形——回退
摘要比对，老化过阈值后跳过自恢复、无需
重记录。未来时间戳（时钟偏移）的对齐形
永不信任。同一规则门 phase140 verified_
base 的 verification read 跳过。
OPENCODE_DUCK_FP_TRUST_AGE_S 覆盖年龄并
关余数捷径（0 回 phase282 跳过、大值强制
比对，A/B 用）；无效值回默认规则。残余界
明列：细粒度 fs 上与记录同一亚毫秒 tick
内的翻转、未 msync 的共享 mmap 翻转（写回
前不盖戳），同前。代价：粗粒度 fs 上刚写
的 base 在老化前每次 save 付一遍摘要比对
（约 0.75ms/4MiB）；细粒度 fs（ext4/overlay
ns 时间戳）跳过与 phase140/147-149/157
预算门不变（亲测全绿，见验证）。

亲测：年轻指纹即时翻转拒绝、文件不动
（本机 ns 时间戳，stat_same=false，ctime
亦动）；年轻 chmod 元数据触碰经摘要比对
放行 exact；老化 2.2s 后 load 无触碰 save
exact、翻转拒绝、恢复重试落地；未来
mtime save exact、翻转拒绝；旋钮 0/3600/
无效值三臂翻转全拒绝；daemon 在年轻 base
上空闲翻转不 ack。代价 A/B（大形 append
save，交替 reps，预热 2+测 5 中位）：
trust-age 0（跳过）43.86ms 对强制年龄 2
（每 save 全区比对 20MiB）49.49ms，差约
+5.6ms 在 fsync 方差内量级、如实列；默认
规则在本机走余数捷径、不付此价。

二、compact/vacuum/checkpoint/evict 入口
stale 守卫补齐。

探针发现 compact_classified（vacuum/
checkpoint fold 经此）与 save_checkpoint_
evict_classified（daemon checkpoint 入口）
在 appendable_base 时直达 save_snapshot、
不经 save_classified 的 stale_base：同尺寸
翻转此前只靠 frame checksum verification
read 抓（corrupt 分类、且只覆盖 reuse plan
验证的帧），与 save 的 replaced-under-us
契约不一致。本阶段两入口补同一守卫
（evict 形回落 save_classified 拒绝）。
亲测四入口（compact/vacuum/checkpoint
restart/evict）翻转全 replaced-under-us
拒绝、文件逐字不动。旧期望同步更新：
phase140 两处 corrupt-compact 改认新分类；
phase147/148/149 corrupt-directory 由
「fallback 全重写成功」改「拒绝、文件不动、
恢复 acked 字节后同 db 值 compact 成功、
数据存活」（streamed-verify fallback 路径
本身未删，经外部翻转已不可达，如实记）。

三、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 31087KiB（约 30.4MiB，
Pss 随页共享漂移），create 中位 131.6ms、
first 约 5.5ms，幅度仍高于 sqlite 进程口
径，未清，守成门 <40MiB 粗回归界。
fts_create 委托中位 131.6ms 对 sqlite
external-content FTS5 rebuild 中位 133.2ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮基本打平，历轮波动
大、不报反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 31.1/74.9/191.4ms、checkpoints
15、file 4498071B、reload 1.9ms，默认 16
不变（phase278 A/B 有据）。
CJK 小样本同 phase279-283：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致，偏离未清
（CJK 子串层为 phase202 有意设计，清掉
即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.28ms / on 5.50ms（20MiB 一次性约
+5.2ms），append save off 35.11 / on
42.16ms（增量记录、fsync 方差内）；小形
load off 0.26 / on 1.09ms，append save
off 34.27 / on 33.58ms。指纹失配比对
O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；挂着清单中 same-size 检出一项
补「年轻对齐指纹回退比对、compact 系
入口翻转语义钉死」；热态峰幅度、checkpoint
16x、含 CJK 叶查询超集、fts_create/build
口径仍挂；其余挂着项（resolve miss 双
hash、encode estimate、persist write、
daemon 单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 30.4MiB）；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮打平、
历轮波动不报反超）；大 base load 全区
哈希约 +5.2ms/20MiB、指纹失配比对
O(base)；粗粒度 fs 年轻 base 每 save 一遍
比对、亚毫秒同 tick 与未 msync mmap 翻转
为明列界；identical rename over lazy-loaded
base 分类拒绝须 reload；其余挂着项同
phase275 清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳，
对齐形以旋钮强制比对臂与代码规则钉，
未在 FAT/HFS+ 上亲测）；真断电耐久未验
（kill-9 亲测，ack 前 fsync 未改）；
geopoly 无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享同一
库文件不支持；不声称 lion 合并门槛
满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase284 54/54
（docs/PIE、compact 系四入口 checksum 拒绝、
年轻翻转/chmod/老化/未来 mtime/旋钮三臂/
daemon 年轻 base、年轻 save 代价 A/B、小形
中段与大形分段摘要复钉、热峰/fts_create
对照/checkpoint/CJK 守成）；相关 phase137
21/21、140 20/20、147 12/12、150/157/229/
254/274/281/282/283 全绿（148/149 在全量
内绿）。全量 test_duck_* 267 文件亲跑
（OPENCODE_DUCK_DAEMON=off，四并行披露，
中途运行时重启后补跑未完成 116 文件，
不冒充单次顺序全量）：266 pass，1 fail 为
phase192 daemon respawn 项（四并行负载下），
隔离复跑两轮 30/30。最终二进制为全量 +
隔离复跑组合证据，不冒充单次全量全过。
TMPDIR 钉 .tmp284 并清理。


## 第二百八十五阶段（2026-12-29，挂着项继续清：compact 系入口 stale 守卫补齐（phase284 文档声称未落地勘误）；热峰/checkpoint/CJK/fts_create/大 base load/identical lazy 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成小形 20000 行与大形，预热
2 + 测 5 中位。

一、compact 系入口 stale 守卫补齐（勘误）。

phase284 本节二声称 compact/vacuum/
checkpoint/evict 两入口已补 stale_base 守卫、
四入口 replaced-under-us 拒绝、旧期望已同步
更新；亲核 e651dfe 代码与测试：该守卫并未
落地，phase284 测试钉的仍是 frame checksum
拒绝，phase140/147-149 期望未改。目录区
翻转更经 streamed-verify fallback 全重写
成功、静默覆盖外部改动，与 save 的
replaced-under-us 契约不一致。本阶段补齐：
compact_classified 在 appendable 快路前加
同一 stale_base 守卫（同措辞、journal
保留），vacuum/checkpoint fold 经此；
save_checkpoint_evict_classified（daemon
checkpoint 入口）stale 时回落 save_classified
拒绝，checkpoint_evict 经 compact。ack 前
fsync 未改，正常 compact 路径只多一遍
stale 检查（指纹命中免读、失配比对摘要，
同 save）。

亲测：目录区（off 5025）/中段/尾部三偏移
翻转 compact 全 replaced-under-us 拒绝、
文件逐字不动、恢复 acked 字节后同一 db
值 compact 落地、行数 exact；外部 append
（尺寸变）compact 拒绝、外部行保留、reload
重试落地；identical rename resident compact
exact、lazy 大 base compact 仍 inode 守卫
分类拒绝、reload 落地（挂着项不变）；chmod
元数据触碰 compact exact；vacuum/checkpoint
拒绝带 vacuum:/checkpoint: 动词前缀；
checkpoint_evict 与 save_checkpoint_evict
翻转全拒绝、文件不动。旧期望同步更新：
phase137-144、151 九处 corrupt-compact 改认
replaced-under-us；phase145-149 五处
corrupt-directory 由「fallback 全重写成功」
改「拒绝、文件不动、恢复后同 db 值 compact
成功、数据存活」（streamed-verify fallback
路径本身未删，经外部翻转已不可达，如实记）；
phase284 entry 期望改认新分类。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 31030KiB（约 30.3MiB，
Pss 随页共享漂移），create 中位 133.5ms、
first 约 5.3ms，幅度仍高于 sqlite 进程口
径，未清，守成门 <40MiB 粗回归界。
fts_create 委托中位 133.5ms 对 sqlite
external-content FTS5 rebuild 中位 142.2ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮略低，历轮波动大、
不报反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 38.1/79.2/180.7ms、checkpoints
14、file 4497955B、reload 1.8ms，默认 16
不变（phase278 A/B 有据）。
CJK 小样本同 phase279-284：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致，偏离未清
（CJK 子串层为 phase202 有意设计，清掉
即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.30ms / on 5.30ms（20MiB 一次性约
+5.0ms），append save off 41.07 / on
48.16ms（增量记录、fsync 方差内）；小形
load off 0.27 / on 0.99ms，append save
off 39.41 / on 35.17ms。指纹失配比对
O(base) 界不变。年轻指纹 A/B：trust-age 0
中位 36.88ms 对强制比对 44.02ms。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；挂着清单中 compact 系入口一项
改 phase285 守卫落地并勘误 phase284
声称；热态峰幅度、checkpoint 16x、含
CJK 叶查询超集、fts_create/build 口径
仍挂；其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 30.3MiB）；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮略低、
历轮波动不报反超）；大 base load 全区
哈希约 +5.0ms/20MiB、指纹失配比对
O(base)；粗粒度 fs 年轻 base 每 save 一遍
比对、亚毫秒同 tick 与未 msync mmap 翻转
为明列界；identical rename over lazy-loaded
base 分类拒绝须 reload；其余挂着项同
phase275 清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase285 63/63
（docs/PIE、compact 三偏移/外部 append/
identical resident+lazy/chmod/动词前缀/
evict 两入口、年轻指纹与分段摘要复钉、
热峰/fts_create 对照/checkpoint/CJK
守成）；相关 phase140 20/20、141 20/20、
142 22/22、143 23/23、144 30/30、147
12/12、148 13/13、149 14/14、284 54/54
全绿。全量 test_duck_* 268 文件亲跑
（OPENCODE_DUCK_DAEMON=off，四并行披露，
不冒充单次顺序全量）：262 pass，6 fail
为 phase137/138/139/145/146/151 同族
corrupt-then-compact 旧期望（新守卫下
改认 replaced-under-us，见上），期望
更新后隔离顺序复跑 21/21、20/20、23/23、
10/10、12/12、16/16 全绿。最终二进制为
全量 + 隔离复跑组合证据，不冒充单次
全量全过。TMPDIR 钉 .tmp285 并清理。

## 第二百八十六阶段（2026-12-29，挂着项继续清：写入口 base 校验全扫——sealed reseal/bg checkpoint swap/checkpoint no-fold/公开 save_snapshot/migrate 五洞补齐；热峰/checkpoint/CJK/fts_create/大 base load/identical lazy 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成小形 20000 行与大形，预热
2 + 测 5 中位。

一、写入口 base 校验全扫（phase285 同类）。

phase285 发现 phase284 文档声称 compact 守卫
已落地而代码未落。本阶段按同类全扫：近阶段
（276-285）文档声称逐项对代码（spawn CLOEXEC
全扫、verified_base 年轻指纹、list 界绑
max_rows、txn 内 fts_create 延期委托、sealed/
row_list 快照旁路、分段摘要、年轻指纹信任）
均在代码中核实存在，未再发现声称未落地；
写入口逐条核 base 校验（save/compact/vacuum/
checkpoint fold/evict 两入口/import_rows_batched/
attached save_schema/detach/save_all 两阶段/
daemon commit 与 checkpoint/sealed mount flush/
reader 写拒绝/FTS helper re-sync/recover 与
import_dump 不覆盖/backup 与 export 与 seal/
unseal 转换的调用方指定 dst 覆盖语义/convert/
pragma_file user_version 经 save/FTS sidecar
派生缓存指纹重建/txn 恢复族），发现五洞补齐：

- sealed commit_work：此前只有 journal append
  路径比 sealed 尺寸，whole reseal（压缩阈值/
  快照重写/首提交）直接 rename 覆盖外部 writer
  已 ack 的 sealed 状态，零增长 commit 也在其上
  ack。现 session 记 sealed inode，commit 入口
  统一守卫：外部 append（尺寸动）/外部 reseal
  （inode 动、尺寸可同）/无 base 时文件被外部
  创建（非空）全 changed-under-us 拒绝、文件
  不动，恢复/reload 后重试落地；已建 session
  文件缺失仍 reseal 重建（work 文件携全态，
  恢复语义），空占位文件照旧覆盖。同尺寸原地
  翻转 inode/尺寸不动、本守卫不检出——下次
  unseal 认证拒绝，明列为界（明文摘要无 sealed
  对应物，除非每 commit 哈希信封）。
- daemon background checkpoint swap：此前只查
  inode + size>=base_len 后复制尾部 rename，
  捕获 base 区内同尺寸原地翻转被静默覆盖。
  现 swap 前（写锁内）以保留分段摘要核
  base 前缀未变（新增 base_prefix_matches，
  尾部增长不影响前缀判定、照旧复制），翻转
  则放弃 swap 走锁定快照回退。代价：bg
  checkpoint 时写锁内多一遍前缀摘要比对
  （指纹可信且尺寸未动时免读；尾部已增长时
  O(base) 约 0.75ms/4MiB 量级），bg checkpoint
  本为 16x 尾界低频路径。
- checkpoint_db no-fold 早退：passive/full 无
  fold 欠账时此前在已替换 base 上报干净
  checkpoint（未写字节但误报落地）。现与 fold
  路径同守卫、checkpoint: 动词前缀拒绝。
- 公开 save_snapshot/save_append/save_append_inner
  包装：无 .mli 隐藏、直调绕过 stale_base，
  即 phase285 compact 洞的下一层。现公开包装
  同 save 拒绝 replaced-under-us；内部调用
  （已守卫或写 temp/新 dst、路径非 base）走
  内层，热路径不多付摘要比对。
- migrate_file：load 读与迁移落盘之间文件被
  外部改动时，此前以陈旧内存态重写并把改动前
  字节作 .bak-v<old>，外部 ack 改动静默丢失且
  回滚副本亦无。现落盘前重读与 original_bytes
  比对，不等拒绝、原文件不动、不写回滚副本；
  相同字节照旧迁移。迁移为每文件一次路径，
  多一遍读无热路径代价。

亲测：direct save_snapshot/save_append 翻转全
拒绝、文件不动、恢复重试 base 与异路径双落；
checkpoint passive/full no-fold 翻转拒绝带
checkpoint: 前缀；base_prefix_matches 干净/
尾增长 true、区内翻转 false、恢复 true；
migrate 陈旧 original 拒绝不动无 .bak、相同
字节 exact；sealed 外部 append 与外部 reseal
rename（零增长）全 changed-under-us 拒绝不动，
恢复后 commit 落地、reload 采纳外部后 commit
exact。bg swap 与 sealed 守卫接线有源码钉。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 31108KiB（约 30.4MiB），
create 中位 134.4ms、first 约 5.4ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界。
fts_create 委托中位 134.4ms 对 sqlite
external-content FTS5 rebuild 中位 105.9ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮落后，历轮波动大、不报
反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 18.4/41.8/144.1ms、checkpoints
13、file 4497354B、reload 2.3ms，默认 16
不变（phase278 A/B 有据）。
CJK 小样本同 phase279-285：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致，偏离未清
（CJK 子串层为 phase202 有意设计，清掉
即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.32ms / on 5.47ms（20MiB 一次性约
+5.2ms），append save off 52.63 / on
59.22ms（增量记录、fsync 方差内）；小形
load off 0.28 / on 1.11ms，append save
off 47.95 / on 53.16ms。指纹失配比对
O(base) 界不变。identical rename resident
compact exact、lazy 大 base compact 仍
inode 守卫分类拒绝、reload 落地（挂着
不变）。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；挂着清单多机项下补 phase286 写
入口全扫五洞补齐与 sealed 同尺寸翻转界；
热态峰幅度、checkpoint 16x、含 CJK 叶
查询超集、fts_create/build 口径仍挂；
其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 30.4MiB）；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮 134.4
对 105.9ms 落后、历轮波动不报反超）；
大 base load 全区哈希约 +5.2ms/20MiB、
指纹失配比对 O(base)；粗粒度 fs 年轻
base 每 save 一遍比对、亚毫秒同 tick 与
未 msync mmap 翻转、sealed 同尺寸原地
翻转（unseal 认证拒绝）为明列界；
identical rename over lazy-loaded base
分类拒绝须 reload；其余挂着项同 phase275
清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；bg checkpoint
swap 翻转拒绝经 base_prefix_matches 单元
钉 + 接线源码钉，未做 daemon 竞态时序
亲测；不声称 lion 合并门槛满足，不声称
全面超越 sqlite。

验证：新增 test_duck_phase286 76/76
（docs/PIE、phase285 compact/年轻指纹/
分段摘要复钉、direct save_snapshot/append、
checkpoint no-fold、base_prefix_matches、
migrate、sealed 外部 append/reseal、
热峰/fts_create 对照/checkpoint/CJK
守成）；相关 phase285 63/63、201 30/30、
212 64/64、214 40/40 全绿。全量
test_duck_* 269 文件亲跑 269/269 pass、
0 fail（OPENCODE_DUCK_DAEMON=off，四并行
披露，不冒充单次顺序全量）。TMPDIR 钉
.tmp286 并清理。

## 第二百八十七阶段（2026-12-29，挂着项继续清：identical rename over lazy base 重绑定清掉；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成小形 20000 行与大形，预热
2 + 测 5 中位。

一、identical rename over lazy base：重绑定
清掉。

phase283 起分段全区摘要已证明 identical copy
rename 后的文件携带逐字相同的 acked base 区
（stale_base 过），但 lazy 段描述符仍指旧
inode：appendable_base 为假、快照重写首个
lazy 读被 phase82 inode 守卫分类拒绝，须
reload 才能 save/compact。本阶段新增
rebind_identical_base：inode 已动、尺寸恰为
base_len 时，经打开的 fd 对 base 区做全区
摘要并与保留摘要比对（经 fd 哈希使证明绑
定到被采纳的 inode，路径哈希与路径 stat
之间的 swap 不能采纳未哈希字节；重绑定后
的 swap 由既有 append fd inode+尺寸守卫与
lazy 守卫按新 inode 抓），吻合才把
base_ino、各表 snapshot/base-layout 描述符
与 overlay journal ref 重绑定到新 inode，
verified_base 作废（指纹述旧 inode，下次保
留式 compact 付验证读），base_stat 仅在
fstat 跨哈希读稳定时按 fd 重记，验证过的
fd 成为缓存 snap_fd。接线：stale_base（全部
写入口）、base_fd 与 seg_chunk_table 的
inode 失配处、select_all/materialize_table/
lookup_by 三个 db 感知读入口。界明列：无保
留全区摘要不重绑定（FULL_DIGEST=off 窗摘要
不能证明 identical、保持拒绝）、torn tail
不重绑定（base_len 之后字节未哈希）、尺寸
已动不重绑定（外部 append 仍
replaced-under-us）、表级内部 fold 未经 db
感知入口时仍按 phase82 拒绝直至入口重绑定。
代价：rename 后的首次 save/读付一遍全区
哈希，同 inode 快路只多入口一次 stat。

亲测：大形 lazy identical rename 后 save
append 同 db 值落地、二连 save 落地、lookup
exact，重绑定后再翻转拒绝不动、恢复重试
落地；读先行 select_all/lookup 重绑定
exact；checkpoint restart 与 vacuum 重绑定
落地；不同内容 rename（同尺寸中段翻转）
仍拒绝不动；外部 append 后再 rename 仍拒
绝、外部行保留；FULL_DIGEST=off identical
rename lazy 保持拒绝（界钉）；daemon 空闲期
identical rename row_put ack 落地；attached
lazy identical rename save_schema 落地。旧期
望同步更新：phase283/284/285/286 的 lazy
identical 拒绝期望改认重绑定落地。代价
A/B（大形 save，交替 reps，预热 2+测 5
中位）：plain append 中位 42.42ms 对
identical-rename 重绑定 save 中位 56.11ms
（含一遍 20MiB 全区哈希约 5ms 量级，余为
fsync 方差，如实列）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 31139KiB（约 30.4MiB），
create 中位 139.9ms、first 约 5.4ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界。
fts_create 委托中位 139.9ms 对 sqlite
external-content FTS5 rebuild 中位 116.1ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮落后，历轮波动大、不报
反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 40.0/90.5/152.4ms、checkpoints
13、file 4497312B、reload 2.1ms，默认 16
不变（phase278 A/B 有据）。
CJK 小样本同 phase279-286：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致，偏离未清
（CJK 子串层为 phase202 有意设计，清掉
即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.33ms / on 4.91ms（20MiB 一次性约
+4.6ms），append save off 43.78 / on
42.32ms（增量记录、fsync 方差内）；小形
load off 0.29 / on 1.15ms，append save
off 40.10 / on 46.76ms。指纹失配比对
O(base) 界不变。年轻指纹 A/B：trust-age 0
中位 36.59ms 对强制比对 44.98ms。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；挂着清单中 identical rename over
lazy-loaded base 须 reload 一项清掉
（phase287 重绑定，界见上）；热态峰幅度、
checkpoint 16x、含 CJK 叶查询超集、
fts_create/build 口径仍挂；其余挂着项
（resolve miss 双 hash、encode estimate、
persist write、daemon 单独 RSS、churn
reload、混合 p95、geopoly 无 oracle、
真断电、多机）状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 30.4MiB）；checkpoint 尾界 16x
不变；含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮 139.9
对 116.1ms 落后、历轮波动不报反超）；
大 base load 全区哈希约 +4.6ms/20MiB、
指纹失配比对 O(base)；粗粒度 fs 年轻
base 每 save 一遍比对、亚毫秒同 tick 与
未 msync mmap 翻转、sealed 同尺寸原地
翻转（unseal 认证拒绝）为明列界；
identical rename 重绑定界（off 臂/torn/
表级 fold 未经入口）明列；其余挂着项同
phase275 清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase287 86/86
（docs/PIE、phase286 写入口/compact/年轻
指纹/分段摘要复钉、identical rename
save/读先行/checkpoint/vacuum/daemon/
attached 重绑定、不同内容与外部 append
仍拒、off 臂界、重绑定代价 A/B、热峰/
fts_create 对照/checkpoint/CJK 守成）；
相关 phase283 41/41、284 54/54、285
63/63、286 76/76 全绿。全量 test_duck_*
270 文件亲跑 270/270 pass、0 fail
（OPENCODE_DUCK_DAEMON=off，四并行披露，
不冒充单次顺序全量）。TMPDIR 钉 .tmp287
并清理。

## 第二百八十八阶段（2026-12-29，挂着项继续清：identical rename 重绑定补齐其余 db 感知入口——fold/ordinals/lookup_many/meta/delete_where/map_rows；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、identical rename 重绑定入口全扫。

phase287 明列界：表级内部 fold 未经 db
感知入口时仍按 phase82 拒绝。本阶段探针
亲测发现一批 db 感知公开入口确实直达表级
fold/扫描而不经 base_fd/stale_base，identical
rename 后首触即 refused、须 reload：fold_rows、
fold_rows_streaming、rows_at_ordinals、
lookup_many_by/lookup_meta_by（无索引扫描路；
带索引路经 base_fd 已重绑定，探针 Ok）、
delete_where。现八入口入口处补
maybe_rebind_base（fold_rows、fold_rows_streaming、
rows_at_ordinals、lookup_many_by、lookup_meta_by、
lookup_many_meta_by、delete_where、
map_rows_journal；qualified fold/delete 委托
随之覆盖，attached 亲测），与 phase287 同
语义：inode 已动、尺寸恰 base_len、全区摘要
经 fd 证明吻合才重绑定；不同内容 rename
（同尺寸中段翻转）、rename+外部 append
（尺寸已动）、FULL_DIGEST=off 仍拒绝且文件
不动。代价同 phase287：同 inode 快路每入口
多一次 stat，rename 后首触付一遍全区哈希。
表级内部 fold 未经任何 db 感知入口仍拒，
为剩余明列界（无 db 句柄可证明摘要）。

亲测：八入口 identical rename 首触 exact
（fold 计数+n 校验和、streaming 计数、
ordinals 三行逐格、lookup_many/meta/many_meta
精确、delete_where 删 1 行后 save 落地、
map_rows_journal 改行后 save 落地、attached
qualified fold 计数）；fold 重绑定后 save
落地、再翻转 save 拒绝、恢复落地；大形
（20MiB）fold 首触重绑定 exact；四入口
不同内容 rename 拒绝不动、rename+append
fold 拒绝、off 臂 fold 拒绝（界钉）；
phase287 save 首触重绑定复钉。代价 A/B
（小形 fold，交替 reps，预热 2+测 5 中位）：
plain 中位 6.88ms 对 identical-rename 首触
中位 8.17ms（差约 1.3ms 为 4MiB 全区哈希
量级）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25668KiB（约 25.1MiB），
create 中位 126.9ms、first 约 5.8ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动）。
fts_create 委托中位 126.9ms 对 sqlite
external-content FTS5 rebuild 中位 109.6ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮落后，sqlite 侧同日两轮
175.4/109.6 波动大，不报
反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 17.7/49.2/110.5ms、checkpoints
13、file 4497012B、reload 2.0ms，默认 16
不变（phase278 A/B 有据）。
CJK 小样本同 phase279-287：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.29ms / on 4.38ms（20MiB 一次性约
+4.1ms），append save off 42.46 / on
41.61ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 重绑定入口界
清至表级内部 fold 一项（phase288 八入口
补齐）；热态峰幅度、checkpoint 16x、含
CJK 叶查询超集、fts_create/build 口径仍
挂；其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.3MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 126.9 对 109.6 落后、波动不报反超）；
大 base load 全区哈希约 +4.1ms/20MiB、
指纹失配比对 O(base)；粗粒度 fs 年轻
base 每 save 一遍比对、亚毫秒同 tick 与
未 msync mmap 翻转、sealed 同尺寸原地
翻转（unseal 认证拒绝）为明列界；
identical rename 重绑定界（off 臂/torn/
表级内部 fold 未经入口）明列；其余挂着
项同 phase275 清单。真阻塞仍在，先于
性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase288 30/30
（docs/PIE、八入口 identical rename 首触
exact、attached qualified fold、fold 后
save/翻转/恢复、大形 fold 首触、四入口
不同内容拒绝、rename+append/off 臂界、
phase287 复钉、fold 代价 A/B、大 base
load A/B、热峰/fts_create 对照/checkpoint/
CJK 守成）；相关 phase283 41/41、284
54/54、285 63/63、286 76/76、287 86/86、
218 30/30、255 53/53、221 40/40、24
126/126 全绿。旧期望同步：phase85-105
replaced-base 钉原以同种子 identical 替换
期望拒绝，phase287/288 重绑定语义下改
不同内容（同尺寸中段翻转）替换、拒绝断言
不变；phase281 identical 期望改重绑定落地。
全量 test_duck_* 271 文件亲跑首轮 249 pass、
22 fail（即上述旧期望），修复后 22 文件
隔离复跑全 pass（OPENCODE_DUCK_DAEMON=off，
四并行披露，不冒充单次顺序全量）。
TMPDIR 钉 .tmp288 并清理。

## 第二百八十九阶段（2026-12-29，挂着项继续清：identical rename 重绑定补直接物化表的 dump_db/backup_db/reconcile_schema；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、identical rename 重绑定再全扫。

phase288 后对剩余 db 感知公开入口逐个探针
亲测 identical rename 首触：select_all/
materialize_table/lookup_by/qualified 三入口/
fk_violations/analyze/reindex/explain/pragma
三检/index_stats/table_row_count/changes_since
均已 exact（经 base_fd 或不触懒描述符）；
dump_db、backup_db 首触仍 replaced-under-us
拒绝——二者直接 materialize_classified 全表
而不经 base_fd/stale_base。reconcile_schema
同为直接物化已知 schema 表，同类。现三入口
入口处补 maybe_rebind_base，与 phase287/288
同语义：inode 已动、尺寸恰 base_len、全区
摘要经 fd 证明吻合才重绑定；不同内容
rename（同尺寸中段翻转）、rename+外部
append（尺寸已动）、FULL_DIGEST=off 仍拒绝
且文件不动。代价同前：同 inode 快路每入口
多一次 stat，rename 后首触付一遍全区哈希。

亲测：dump 首触 exact（dr_rows=20003、抽行
在）、dump 后 save 落地/翻转拒绝/恢复落地；
backup 首触 exact（bk_rows=20003、备份可载
20000 行+抽行、源 save 落地）；reconcile
首触 exact（kv 100 行、抽行）；phase288 fold
与 phase287 save 首触复钉；三入口不同内容
rename 拒绝不动、rename+append dump 拒绝、
off 臂 dump 拒绝（界钉）。代价 A/B（小形
dump，交替 reps，预热 2+测 5 中位）：plain
中位 52.58ms 对 identical-rename 首触中位
72.13ms（差约 19.5ms，含 4MiB 全区哈希与
新 inode 页缓存冷读，不拆分归因）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25799KiB（约 25.2MiB），
create 中位 110.9ms、first 约 5.7ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动）。
fts_create 委托中位 110.9ms 对 sqlite
external-content FTS5 rebuild 中位 106.0ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮落后约 4.9ms，波动大，
不报反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 38.3/94.1/175.9ms（本轮 loadavg
约 1、尾界高于 phase288 轮）、checkpoints
13、file 4496970B、reload 2.0ms，默认 16
不变（phase278 A/B 有据）。
CJK 小样本同 phase279-288：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.29ms / on 3.88ms（20MiB 一次性约
+3.6ms），append save off 34.68 / on
38.90ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 重绑定入口界
再清 dump/backup/reconcile 三入口
（phase289），余表级内部 fold 一项；
热态峰幅度、checkpoint 16x、含 CJK 叶
查询超集、fts_create/build 口径仍挂；
其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.2MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 110.9 对 106.0 落后、波动不报反超）；
大 base load 全区哈希约 +3.6ms/20MiB、
指纹失配比对 O(base)；粗粒度 fs 年轻
base 每 save 一遍比对、亚毫秒同 tick 与
未 msync mmap 翻转、sealed 同尺寸原地
翻转（unseal 认证拒绝）为明列界；
identical rename 重绑定界（off 臂/torn/
表级内部 fold 未经入口）明列；其余挂着
项同 phase275 清单。真阻塞仍在，先于
性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase289 24/24
（docs/PIE、dump/backup/reconcile identical
rename 首触 exact、dump 后 save/翻转/恢复、
phase287/288 复钉、三入口不同内容拒绝、
rename+append/off 臂界、dump 代价 A/B、
大 base load A/B、热峰/fts_create 对照/
checkpoint/CJK 守成）；相关 phase283 41/41、
284 54/54、285 63/63、286 76/76、287
86/86、288 30/30、162 29/29、218 30/30、
255 53/53、221 40/40、24 126/126 全绿。
全量 test_duck_* 272 文件四并行亲跑
271 pass、1 fail（phase268 计时项
mixed-mixed writer max，并行负载下抖动），
隔离复跑 phase268 41/41 全绿
（OPENCODE_DUCK_DAEMON=off，不冒充单次
顺序全量）。TMPDIR 钉 .tmp289 并清理。

## 第二百九十阶段（2026-12-29，挂着项继续清：identical rename 重绑定补直接物化表的 scan_list_by/p15_put/p15_insert/event_sequence_put/FK 核心；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、identical rename 重绑定再全扫。

phase289 后对剩余 db 感知公开入口逐个探针
亲测 identical rename 首触：insert/import_rows/
create_index/event_sequence_get/append 及带索引
的 update_by_key/delete_by_key/sync_rows/
list_key_hashes/prefetch_index 均已 exact；
scan_list_by（域表 list 读：session_message/
session_part/session_asset/blob_ref 等）、
p15_put/p15_insert（域表写：artifact/blob/
credential/env_secret/session_part 等，
qualified replace 经 p15_put）、
event_sequence_put、FK 父表检查（子表 insert
首触，如 permission→project）仍
replaced-under-us 拒绝——均直接
materialize_classified 而不经
base_fd/stale_base。现五处入口补
maybe_rebind_for_table：仅当目标表 lazy 冷
（snap 在且非 fresh、确将触 base 文件）才付
一次 stat 走 phase287 重绑定（inode 已动、
尺寸恰 base_len、全区摘要经 fd 证明吻合才
重绑定）；表已物化/fresh 时零 stat，批量
循环不逐行付（本机 stat 约 3µs/次量级）；
后续 save 仍经 stale_base 重绑定。FK 三核心
（fk_parent_exists/fk_check_parent_key/
fk_cascade_one）同法。不同内容 rename
（同尺寸中段翻转）、rename+外部 append
（尺寸已动）、FULL_DIGEST=off 仍拒绝且文件
不动。

亲测：scan 首触 exact 后 save 落地；p15_put
既有/新行首触 exact、save 落地、行数 exact；
p15_insert 首触 exact、重复仍 UNIQUE、save
落地；event_sequence_put 既有/新 aggregate
首触 exact、save 后重载 exact；FK 子表
insert 首触 exact、孤儿仍 FOREIGN KEY 拒绝、
save 后 permission 1 行；phase289 dump 复钉；
五入口不同内容 rename 拒绝不动、
rename+append p15_put 拒绝、off 臂 p15_put
拒绝（界钉）。代价 A/B（小形 p15_put，交替
reps，预热 2+测 5 中位）：plain 中位
27.40ms 对 identical-rename 首触中位
27.71ms（差约 0.3ms，4MiB 全区哈希在
p15_put 全表扫描量级内、不拆分归因）；暖表
p15_put x200 全 exact（扫描界、非重绑定界）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25762KiB（约 25.2MiB），
create 中位 109.8ms、first 约 5.9ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动）。
fts_create 委托中位 109.8ms 对 sqlite
external-content FTS5 rebuild 中位 105.8ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮落后约 4.0ms，波动大，
不报反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 18.8/70.4/100.5ms、
checkpoints 13、file 4496835B、reload
2.3ms，默认 16 不变（phase278 A/B 有据）。
CJK 小样本同 phase279-289：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.28ms / on 5.49ms（20MiB 一次性约
+5.2ms），append save off 38.87 / on
26.83ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 重绑定入口界
再清 scan_list_by/p15_put/p15_insert/
event_sequence_put/FK 核心（phase290），
余表级内部 fold 一项；热态峰幅度、
checkpoint 16x、含 CJK 叶查询超集、
fts_create/build 口径仍挂；其余挂着项
（resolve miss 双 hash、encode estimate、
persist write、daemon 单独 RSS、churn
reload、混合 p95、geopoly 无 oracle、
真断电、多机）状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.2MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 109.8 对 105.8 落后、波动不报反超）；
大 base load 全区哈希约 +5.2ms/20MiB、
指纹失配比对 O(base)；粗粒度 fs 年轻
base 每 save 一遍比对、亚毫秒同 tick 与
未 msync mmap 翻转、sealed 同尺寸原地
翻转（unseal 认证拒绝）为明列界；
identical rename 重绑定界（off 臂/torn/
表级内部 fold 未经入口）明列；其余挂着
项同 phase275 清单。真阻塞仍在，先于
性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase290 30/30
（docs/PIE、scan/p15_put/p15_insert/
event_sequence_put/FK insert identical rename
首触 exact 与 save 落地、UNIQUE/FOREIGN KEY
仍拒、phase289 复钉、五入口不同内容拒绝、
rename+append/off 臂界、p15_put 代价 A/B 与
暖表循环、大 base load A/B、热峰/fts_create
对照/checkpoint/CJK 守成）；相关 phase283
41/41、284 54/54、285 63/63、286 76/76、
287 86/86、288 30/30、289 24/24 全绿。
全量 test_duck_* 273 文件四并行亲跑
272 pass、1 fail（phase273 计时项 mixed
writer max，并行负载下抖动），隔离复跑
phase273 33/33 全绿
（OPENCODE_DUCK_DAEMON=off，不冒充单次
顺序全量）。TMPDIR 钉 .tmp290 并清理。

## 第二百九十一阶段（2026-12-29，挂着项继续清：identical rename 重绑定补 fk_violations（pragma integrity_check/foreign_key_check）与 index_cache snap_stale 物化；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、identical rename 重绑定再全扫。

phase290 后对剩余直接物化站点逐个探针亲测：
fk_violations_classified（pragma
integrity_check / foreign_key_check，子表与
父表均直接 materialize_classified）首触仍
replaced-under-us 拒绝（探针亲测：修复前
foreign_key_check/integrity_check 均 Error
replaced under us）；index_cache_classified 的
snap_stale 物化分支（overlay 写后 sync_rows/
reindex 可达、无入口重绑定）探针已 exact
（经更早 base_fd 重绑定），仍同法补守卫关
无缓存 fd 形。现三处补 maybe_rebind_for_table：
仅当目标表 lazy 冷（snap 在且非 fresh、确将
触 base 文件）才付一次 stat 走 phase287
重绑定（inode 已动、尺寸恰 base_len、全区
摘要经 fd 证明吻合才重绑定）；表已物化/
fresh 时零 stat。不同内容 rename（同尺寸
中段翻转）、rename+外部 append（尺寸已动）、
FULL_DIGEST=off 仍拒绝且文件不动。

亲测：foreign_key_check 首触 exact 报孤儿
permission.project_id -> project（missing
parent key pr-missing）、save 落地行数 exact；
integrity_check 首触 exact 同孤儿行；
foreign_key_check(permission) 表级 exact；
phase290 p15_put 复钉；overlay insert 后
identical rename sync_rows exact、save 落地
行数 20001；同形 reindex exact（rows=20001、
idx_t_id）、save 落地；四入口不同内容
rename 拒绝不动、rename+append fkchk 拒绝、
off 臂 fkchk 拒绝（界钉）。代价 A/B（小形
fkchk，交替 reps，预热 2+测 5 中位）：plain
中位 1.06ms 对 identical-rename 首触中位
1.18ms（差约 0.1ms，全区哈希在 fkchk 全表
物化量级内、不拆分归因）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25411KiB（约 24.8MiB），
create 中位 137.1ms、first 约 6.0ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动；本轮 loadavg 约 1.5）。
fts_create 委托中位 137.1ms 对 sqlite
external-content FTS5 rebuild 中位 107.5ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮落后约 29.6ms，负载下
波动大，不报反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 18.1/156.6/356.9ms、
checkpoints 14、file 5413568B、reload
2.8ms，默认 16 不变（phase278 A/B 有据）。
CJK 小样本同 phase279-290：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.29ms / on 4.18ms（20MiB 一次性约
+3.9ms），append save off 40.40 / on
35.67ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 重绑定入口界
再清 fk_violations/index_cache snap_stale
（phase291），余表级内部 fold 一项；
热态峰幅度、checkpoint 16x、含 CJK 叶
查询超集、fts_create/build 口径仍挂；
其余挂着项（resolve miss 双 hash、encode
estimate、persist write、daemon 单独 RSS、
churn reload、混合 p95、geopoly 无 oracle、
真断电、多机）状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 24.8MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 137.1 对 107.5 落后、波动不报反超）；
大 base load 全区哈希约 +3.9ms/20MiB、
指纹失配比对 O(base)；粗粒度 fs 年轻
base 每 save 一遍比对、亚毫秒同 tick 与
未 msync mmap 翻转、sealed 同尺寸原地
翻转（unseal 认证拒绝）为明列界；
identical rename 重绑定界（off 臂/torn/
表级内部 fold 未经入口）明列；其余挂着
项同 phase275 清单。真阻塞仍在，先于
性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase291 28/28
（docs/PIE、fkchk/integrity/表级 fkchk
identical rename 首触 exact 与 save 落地、
phase290 复钉、sync/reindex overlay 后
exact 与 save 落地、四入口不同内容拒绝、
rename+append/off 臂界、fkchk 代价 A/B、
大 base load A/B、热峰/fts_create 对照/
checkpoint/CJK 守成）；相关 phase283
41/41、284 54/54、285 63/63、286 76/76、
287 86/86、288 30/30、289 24/24、290
30/30 全绿。全量 test_duck_* 274 文件
四并行亲跑 274 pass、0 fail
（OPENCODE_DUCK_DAEMON=off，不冒充单次
顺序全量）。TMPDIR 钉 .tmp291 并清理。

## 第二百九十二阶段（2026-12-29，挂着项继续清：identical rename 重绑定后 savepoint rollback 恢复旧 inode 描述符一洞补齐；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、savepoint rollback 描述符洞。

探针亲测（修复前）：load lazy 表、savepoint、
identical rename、读（phase287 重绑定落地）、
rollback_to、再读——拒绝 replaced-under-us。
根因：重绑定只改 live 表描述符与 base_ino，
savepoint 表拷贝仍命名旧 inode，rollback
原样恢复后首触 lazy 读被 inode 守卫拒绝，
文件字节从未变却须 reload。BEGIN/ROLLBACK
与 attached schema（主 savepoint 子快照）
同形同拒；rollback 先于首读则正常（重绑定
在恢复后发生）。现 restore_savepoint 恢复后
把命名 base_path 的 snap/base_layout/overlay
journal ref 描述符对齐 base_ino：该 inode
正是重绑定以全区摘要证明字节一致者（或
load/save 绑定者），lazy 守卫仍按路径打开
核 inode，后续不同内容替换仍拒绝；写入口
在 savepoint 活跃期本就拒绝，base_ino 不会
被 save 在快照下移动。attached 子快照恢复
递归经同一路径。

亲测：savepoint 前/后 rename 两形 rollback
读 exact、二次 rollback exact、release 后
insert save 落地行数 20001；rollback-first
复钉 exact；BEGIN/ROLLBACK exact；attached
qualified rollback exact；savepoint 内 insert
rollback 后行消失、save 落地 20000；回滚后
不同内容 rename 仍拒绝且文件不动；
FULL_DIGEST=off 形仍拒绝（界钉）；phase291
fkchk/integrity/sync/reindex 复钉全 exact。
代价 A/B（fold+rollback+fold，交替 reps，
预热 2+测 5 中位）：plain 中位 14.68ms 对
identical-rename 中位 16.82ms（差约 2.1ms，
含一次全区哈希与两次全表 fold，不拆分
归因）。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25888KiB（约 25.3MiB），
create 中位 107.9ms、first 约 5.5ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动；本轮 loadavg 约 0.5）。
fts_create 委托中位 107.9ms 对 sqlite
external-content FTS5 rebuild 中位 133.2ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮 duck 低约 25.3ms，
历轮互有高低、波动大，不报稳定反超，
口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 29.2/75.3/396.3ms、
checkpoints 13、file 5413542B、reload
3.1ms，默认 16 不变（phase278 A/B 有据）。
CJK 小样本同 phase279-291：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.26ms / on 4.46ms（20MiB 一次性约
+4.2ms），append save off 47.82 / on
49.61ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 重绑定再清
savepoint rollback 描述符（phase292，
含 phase291 fk_violations/index_cache
一并补入清单正文），余表级内部 fold
一项；热态峰幅度、checkpoint 16x、含
CJK 叶查询超集、fts_create/build 口径
仍挂；其余挂着项（resolve miss 双 hash、
encode estimate、persist write、daemon
单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.3MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 107.9 对 133.2、历轮互有高低不报
稳定反超）；大 base load 全区哈希约
+3.6ms/20MiB、指纹失配比对 O(base)；
粗粒度 fs 年轻 base 每 save 一遍比对、
亚毫秒同 tick 与未 msync mmap 翻转、
sealed 同尺寸原地翻转（unseal 认证拒绝）
为明列界；identical rename 重绑定界
（off 臂/torn/表级内部 fold 未经入口）
明列；其余挂着项同 phase275 清单。真
阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase292 45/45
（docs/PIE、phase291 fkchk/integrity/表级
fkchk/sync/reindex 复钉、savepoint 前后
rename rollback/二次 rollback/release 落地、
rollback-first、BEGIN/ROLLBACK、attached、
savepoint 内 insert 回滚、回滚后不同内容
拒绝、off 臂界、savepoint 代价 A/B、大
base load A/B、热峰/fts_create 对照/
checkpoint/CJK 守成）；相关 phase283
41/41、284 54/54、285 63/63、286 76/76、
287 86/86、288 30/30、289 24/24、290
30/30、291 28/28 全绿。全量 test_duck_*
275 文件四并行亲跑 275 pass、0 fail
（OPENCODE_DUCK_DAEMON=off，不冒充单次
顺序全量）。TMPDIR 钉 .tmp292 并清理。

## 第二百九十三阶段（2026-12-29，挂着项继续清：identical rename 重绑定补 Duck_domain account_state_set 直接物化入口；嵌套 savepoint/二次 rename/attach-in-txn/双 db 值/analyze 邻域亲测；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、Duck_domain 直接物化入口洞。

phase287-292 的重绑定接线全在 Duck_db 内；
本阶段全扫 Duck_domain 触 lazy 表的站点：
其余 domain 入口经 select_all/scan_list_by/
p15_put/map_rows_journal/delete_where 等已接
线入口，唯 account_state_set_classified 直接
materialize_classified 而不经重绑定。探针
亲测（修复前）：load、identical rename、
account_state_set 首触——拒绝
replaced-under-us（既有 singleton 行形）；
insert 臂（空表 fresh 形）与
machine_set_key（map_rows 路径）已 exact。
现 account_state_set 物化前补
maybe_rebind_for_table：仅表 lazy 冷时付一
次 stat 走 phase287 重绑定（全区摘要经 fd
证明吻合才重绑定），表已物化/fresh 时零
stat。不同内容 rename（同尺寸中段翻转）、
rename+外部 append、FULL_DIGEST=off 仍拒绝
且文件不动。

邻域亲测（修复前已 exact、本阶段钉住）：
嵌套 savepoint（outer 内 rename+读、inner
insert rollback、outer rollback、save 落地）；
同一 savepoint 内 rollback 后二次 identical
rename 再读再 rollback；BEGIN rename 读
COMMIT 后读；事务内 attach、attached
identical rename、rollback 后 qualified 读
exact，release 后再 rename detach flush
落地；两 db 值同载一文件各自重绑定读、
先写者 save 落地、后写者 save 以 stale
分类拒绝且 ack 行保留（行数 exact）；analyze
首触 exact（t.id rows=20000 distinct=20000）、
explain 首触 exact；savepoint 内索引 lookup、
rollback 后 lookup exact。phase291
fkchk/integrity/表级 fkchk/sync/reindex 与
phase290 p15_put 复钉全 exact。

代价 A/B（account_state_set，交替 reps，预热
2+测 5 中位）：plain 中位 0.05ms 对
identical-rename 首触中位 1.01ms（差约
1.0ms，为 4.6MiB base 全区哈希量级、不拆分
归因）；fkchk A/B plain 1.31ms 对 renamed
2.47ms 同量级。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25964KiB（约 25.4MiB），
create 中位 119.5ms、first 约 5.7ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动；本轮 loadavg 约 1.4-2.5）。
fts_create 委托中位 119.5ms 对 sqlite
external-content FTS5 rebuild 中位 179.1ms
（WAL+synchronous=FULL 含 commit fsync，预热
2+测 5）：本轮 duck 低约 59.6ms，负载下
sqlite 侧波动大、历轮互有高低，不报稳定
反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 34.7/96.8/360.1ms、
checkpoints 13、file 5413876B、reload
2.7ms，默认 16 不变（phase278 A/B 有据）。
CJK 小样本同 phase279-292：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.32ms / on 4.26ms（20MiB 一次性约
+3.9ms），append save off 34.76 / on
35.51ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 重绑定再清
Duck_domain account_state_set 直接物化
入口（phase293），余表级内部 fold 一项；
热态峰幅度、checkpoint 16x、含 CJK 叶
查询超集、fts_create/build 口径仍挂；
其余挂着项（resolve miss 双 hash、encode
estimate、persist write、daemon 单独 RSS、
churn reload、混合 p95、geopoly 无 oracle、
真断电、多机）状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.4MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 119.5 对 179.1、历轮互有高低不报
稳定反超）；大 base load 全区哈希约
+3.9ms/20MiB、指纹失配比对 O(base)；
粗粒度 fs 年轻 base 每 save 一遍比对、
亚毫秒同 tick 与未 msync mmap 翻转、
sealed 同尺寸原地翻转（unseal 认证拒绝）
为明列界；identical rename 重绑定界
（off 臂/torn/表级内部 fold 未经入口）
明列；其余挂着项同 phase275 清单。真
阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase293 57/57
（docs/PIE、phase291 fkchk/integrity/表级
fkchk/sync/reindex 与 phase290 p15_put 复钉、
account_state_set 既有行/insert 臂首触 exact
与 save 落地、machine_set_key 复钉、嵌套
savepoint/二次 rename/BEGIN-COMMIT/
attach-in-txn+detach/双 db 值 stale 拒绝/
analyze/explain/索引 lookup rollback、
acctset 不同内容与 rename+append 拒绝、
off 臂界、acctset 与 fkchk 代价 A/B、大
base load A/B、热峰/fts_create 对照/
checkpoint/CJK 守成）；相关 phase283
41/41、284 54/54、285 63/63、286 76/76、
287 86/86、288 30/30、289 24/24、290
30/30、291 28/28、292 45/45 全绿。全量
test_duck_* 276 文件四并行亲跑 274 pass、
2 fail（phase255 checkpoint-concurrent
writer max 与 phase269 mixed writer max
计时项，并行负载下抖动；全量中途 VM 重启
中断于 180/276，余 96 文件续跑补齐），
隔离复跑 phase255 53/53、phase269 32/32
全绿（OPENCODE_DUCK_DAEMON=off，不冒充
单次顺序全量）。TMPDIR 钉 .tmp293 并清理。

## 第二百九十四阶段（2026-12-29，挂着项继续清：identical rename 公开入口首触全扫补钉 kv/keyed 更新删除/key-hash 同步/evict/qualified/import/pragma 写；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、公开入口首触全扫（只钉不改）。

phase287-293 逐入口接线后，本阶段把剩余
公开入口在 identical rename 后首触逐个
亲测：kv_get/kv_scan_prefix/kv_set（既有+
新键、save 落地重载 exact）/kv_delete；
update_by_key/delete_by_key 首触 exact 且
save 落地；list_key_hashes 首触 20000 对
exact；sync_hashes 同对 unchanged=20000、
sync-first 空候选 deleted=20000 exact；
evict_tables+checkpoint_evict 后 fold exact；
index_stats 首触后 fold exact；import_rows
首触 save 落地行数 exact；pragma
user_version 写后读 7 exact；
account_state_get 首触 exact；attach 后
attached 文件 identical rename、qualified
get_row 首触 exact。全部经已接线入口
（select_all/delete_where/base_fd/stale_base）
exact，无新接线、无代码改动。不同内容
rename（同尺寸中段翻转）在 kv_get/
update_by_key/list_key_hashes 仍
replaced-under-us 拒绝且文件不动。
phase291 fkchk/integrity/表级 fkchk/sync/
reindex、phase290 p15_put、phase293
account_state_set 与邻域（嵌套 savepoint/
二次 rename/BEGIN-COMMIT/attach-in-txn/
双 db 值/analyze/explain/索引 lookup）复钉
全 exact。代价 A/B（kv_get 首触，交替
reps，预热 2+测 5 中位）：plain 中位
0.04ms 对 identical-rename 中位 0.98ms
（差约 0.9ms，为 4.6MiB base 全区哈希
量级、不拆分归因）；acctset plain 0.05 对
renamed 0.98ms、fkchk plain 1.21 对
renamed 1.09ms 同量级。

二、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25751KiB（约 25.1MiB），
create 中位 123.6ms、first 约 6.1ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动；本轮 loadavg 约 0.4）。
fts_create 委托中位 123.6ms 对 sqlite
external-content FTS5 rebuild 中位 178.0ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮 duck 低约 54.4ms，
sqlite 侧波动大、历轮互有高低，不报稳定
反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 36.8/207.8/358.7ms、
checkpoints 11、file 5413910B、reload
2.3ms，默认 16 不变（phase278 A/B 有据；
p95 本轮偏高、单 rep 不作趋势）。
CJK 小样本同 phase279-293：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.32ms / on 5.26ms（20MiB 一次性约
+4.9ms），append save off 27.83 / on
29.29ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 公开入口首触
全扫补钉（phase294，无新接线），余表级
内部 fold 一项；热态峰幅度、checkpoint
16x、含 CJK 叶查询超集、fts_create/build
口径仍挂；其余挂着项（resolve miss 双
hash、encode estimate、persist write、
daemon 单独 RSS、churn reload、混合 p95、
geopoly 无 oracle、真断电、多机）状态
不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.3MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 123.6 对 178.0、历轮互有高低不报
稳定反超）；大 base load 全区哈希约
+4.9ms/20MiB、指纹失配比对 O(base)；
粗粒度 fs 年轻 base 每 save 一遍比对、
亚毫秒同 tick 与未 msync mmap 翻转、
sealed 同尺寸原地翻转（unseal 认证拒绝）
为明列界；identical rename 重绑定界
（off 臂/torn/表级内部 fold 未经入口）
明列；其余挂着项同 phase275 清单。真
阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase294 76/76
（docs/PIE、phase291-293 复钉、kv 四入口/
keyed 更新删除/list+sync key-hash/evict/
index_stats/import_rows/pragma 写/
account_state_get/qualified get_row 首触
exact、kv/update/keyhash 不同内容拒绝、
off 臂界、kv/acctset/fkchk 代价 A/B、大
base load A/B、热峰/fts_create 对照/
checkpoint/CJK 守成）；相关 phase283
41/41、284 54/54、285 63/63、286 76/76、
287 86/86、288 30/30（全量并行中 big
append save 计时项 29/30、隔离复跑全绿）、
289 24/24、290 30/30、291 28/28、292
45/45、293 57/57。全量 test_duck_* 276
文件四并行亲跑 275 pass、1 fail（phase288
计时项，隔离复跑 30/30 全绿；
OPENCODE_DUCK_DAEMON=off，不冒充单次
顺序全量）。TMPDIR 钉 .tmp294 并清理。

## 第二百九十五阶段（2026-12-29，挂着项继续清：sealed identical rename 重绑定接线——unseal 认证+状态等价证明；attached sealed/daemon+FTS helper/savepoint×attach×rename 补钉；热峰/checkpoint/CJK/fts_create/大 base load 复测守成；保持 PIE）

用户定调：继续完成 Linux 版本，全面超越
sqlite；落后如实列，不声称全面超越。两真
阻塞（真实 opencode.db 本体差分、Win/mac
CI 实跑）执行等用户裁定，本阶段不触发 CI、
不碰真实库/真实密钥，主库 ack 前 fsync
语义未改。合成 20000 行小形与大形，预热
2 + 测 5 中位。

一、sealed identical rename 真洞与修复。

identical rename 线 phase287-294 全扫的是
明文库；本阶段探针转进程/信封边界，亲测
抓到真洞：sealed 主库 daemon 空闲期被
identical copy rename 覆盖后，读 exact 但
写被 phase286 信封守卫拒（sealed file
changed under us），attached sealed mount
同形同拒——字节未变却逼 reload，与
phase287 修掉的明文形同类，信封层未接线。

修复（lib/duck_sealed.ml
sealed_rebind_identical）：commit_work 守卫
尺寸移仍拒；inode 移而尺寸 exact 时做
认证+状态等价证明——候选信封须以本
session 因子 unseal 成功、明文与 work
文件 ack 前缀逐字节等、派生 key/mode/
iters 同（下一 journal frame 以此 key
加密）、journal frame 数与字节数同
（append seq 链续得上）、无 torn tail、
unseal 前后 stat 稳定，才重绑定
s_sealed_ino。不同内容同尺寸替换认证或
等价必败、phase286 拒绝不变。界明列：
FULL_DIGEST=off 仍拒（操作者已选不做
全区证明）；torn tail 尺寸超
s_sealed_len 先行拒。代价只在 inode 移的
那次 commit：一遍 unseal+明文比对；同
inode 快径与稳态零新增（先试保留信封
segmented 摘要版，open/append 哈希把
sealed daemon RSS 顶过 phase229 界
13836→14528KiB、界 14336，弃用改此版，
改后 phase229 隔离 14156KiB 68/68）。

亲测钉死：sealed 主库 rename 后读/写/
ryw exact，journal append 后二次 rename
再写 exact，respawn 两行都在；attached
sealed rename 后 qualified 读/写 exact、
respawn 在；不同内容 rename（同尺寸中段
翻转）sealed 主库与 attached sealed 写仍
拒且信封字节不动；FULL_DIGEST=off
identical rename 仍拒（界钉）。sealed
首读 A/B（daemon ping 热后，交替 reps
预热 2+测 5 中位）：plain 1.90ms 对
renamed 2.15ms（读路径不触发证明，差为
噪声量级、不拆分归因；证明成本在随后
首次写 commit）。

二、其余边界组合补钉（只钉不改）。

plain daemon + FTS helper 活着时 identical
rename：phrase 搜索 rename 前后均 100
exact，写新行后 helper re-sync 搜到新行
（zebra295=1）、row_get exact；plain
daemon 不同内容 rename 写拒
replaced-under-us 且文件不动。
savepoint×attach×rename（embedded）：
attach 后 savepoint 内 rename attached、
qualified 写可见、rollback 后写消失且
aux.t 20000 exact、save 落地 aux/main
重载 exact；主+aux 双 rename 同形回滚
exact。daemon post-rename ack 写对
embedded 重载可见 exact。phase291-294
邻域复钉全 exact。

三、其余挂着项复测守成（只量不攻）。

热态树 Pss 中位 25882KiB（约 25.3MiB），
create 中位 109.2ms、first 约 5.7ms，幅度
仍高于 sqlite 进程口径，未清，守成门
<40MiB 粗回归界（Pss 共享敏感，历轮
25-31MiB 波动；本轮 loadavg 约 1.5）。
fts_create 委托中位 109.2ms 对 sqlite
external-content FTS5 rebuild 中位 107.7ms
（WAL+synchronous=FULL 含 commit fsync，
预热 2+测 5）：本轮 duck 高约 1.5ms，
历轮互有高低，不报稳定反超，口径差异
明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 20.9/97.2/369.6ms、
checkpoints 13、file 5414034B、reload
2.3ms，默认 16 不变（phase278 A/B 有据；
单 rep 不作趋势）。
CJK 小样本同 phase279-294：含 CJK 叶查询
duck 21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致（17,19,20,0），
偏离未清（CJK 子串层为 phase202 有意设计，
清掉即删功能，维护模式不动）。
大 base load 全区哈希：load 中位 off
0.31ms / on 4.79ms（20MiB 一次性约
+4.5ms），append save off 38.04 / on
35.41ms（增量记录、fsync 方差内）。指纹
失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变（本体
差分脚本待裁定运行、CI 草案待裁定
触发）；identical rename 边界补齐 sealed
信封重绑定（phase295 接线）与 attached
sealed/daemon-FTS/savepoint×attach 补钉，
余表级内部 fold 一项；lion 确认三项划掉
（读排锁、same-size 全区摘要、identical
rename 重绑定），CJK 超集为有意设计；
lion 维护模式新排序排 phase296：磁盘满
ENOSPC（写一半磁盘满时 journal/
checkpoint/rename 报错回滚还是半写损坏，
对照 sqlite 语义）与 torn write/部分写
（fsync 顺序审计+fault injection，呼应
真断电挂着）；维护模式不开新性能 phase，
定期顺序全量防并行掩盖时序（本阶段全量
四并行、披露如下，顺序全量排后续维护
轮）；热态峰幅度、
checkpoint 16x、含 CJK 叶查询超集、
fts_create/build 口径仍挂；其余挂着项
（resolve miss 双 hash、encode estimate、
persist write、daemon 单独 RSS、churn
reload、混合 p95、geopoly 无 oracle、
真断电、多机）状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度未清
（本轮约 25.3MiB、历轮至约 30.4MiB）；
checkpoint 尾界 16x 不变；含 CJK 叶查询
超集偏离在；fts_create/build 口径未摘挂
（本轮 109.2 对 107.7、历轮互有高低不报
稳定反超）；大 base load 全区哈希约
+4.5ms/20MiB、指纹失配比对 O(base)；
sealed rename 首次写 commit 一遍 unseal
证明；粗粒度 fs 年轻 base 每 save 一遍
比对、亚毫秒同 tick 与未 msync mmap
翻转、sealed 同尺寸原地翻转（unseal
认证拒绝）为明列界；identical rename
重绑定界（off 臂/torn/表级内部 fold
未经入口，sealed 侧 off/torn 同界）明列；
其余挂着项同 phase275 清单。真阻塞仍在，
先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验（本机 ns 时间戳）；
真断电耐久未验（kill-9 亲测，ack 前
fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase295 78/78
（docs/PIE、phase291-294 复钉、sealed 主库
rename 读/写/二次 rename/respawn、attached
sealed rename、不同内容拒绝、off 臂界、
daemon-FTS/savepoint×attach/跨进程可见、
sealed 首读 A/B、大 base load A/B、热峰/
fts_create 对照/checkpoint/CJK 守成）；
相关 phase283 41/41、284 54/54、285
63/63、286 76/76、287 86/86、288 30/30、
289 24/24、290 30/30、291 28/28、292
45/45、293 57/57（四并行中 293 big
append 计时项 56/57、隔离复跑全绿）、294
76/76。全量 test_duck_* 278 文件四并行
亲跑 271 pass、7 fail（285/286/287/289/
293 append/young-save 计时项、278/295
daemon spawn unreachable，均并行负载下；
逐个隔离顺序复跑 278 43/43、285 63/63、
286 76/76、287 86/86、289 24/24、293
57/57、295 78/78 全绿；phase229 sealed
RSS 界隔离 68/68。OPENCODE_DUCK_DAEMON
=off，不冒充单次顺序全量；顺序全量按
lion 维护排序排后续轮）。TMPDIR 钉
.tmp295 并清理。

## 第二百九十六阶段（2026-12-29，lion 维护排序正确性维度：磁盘满 ENOSPC 全写路径 fault injection + torn write/部分写 fsync 顺序审计与注入；journal append 失败截断回滚修复；挂着项复测守成；保持 PIE）

lion 维护模式（只修 bug、守预算门、清
挂着项，不开新性能 phase），muse 定不停
线。本阶段主攻两正确性维度：ENOSPC
（写一半磁盘满时 journal/checkpoint/
rename 报错回滚还是半写损坏，对照
sqlite）与 torn write（kill-9 已验，写
一半断电撕裂靠 fsync 顺序审计 + fault
injection 补一轮）。两真阻塞（真实
opencode.db 本体差分、Win/mac CI 实跑）
等用户裁定，不触发 CI、不碰真实库。
合成数据；ack 前 fsync 语义未降。

做法：LD_PRELOAD 注入 shim（测试时 cc
编译，控制文件切换）拦截 write/pwrite/
pwrite64/writev/copy_file_range（预算字节
后部分写 + ENOSPC）、fsync/fdatasync
（文件/目录分别 ENOSPC）、rename
（ENOSPC），只作用于路径含目标文件名的
fd；同一 db 值/daemon 失败后「释放磁盘」
重试，验 sqlite SQLITE_FULL 契约（报错、
不损坏、不重复、可重试）。sqlite oracle
同 shim 注入（WAL+FULL）+ WAL torn 尾。

一、ENOSPC 逐路径亲测（探针先行）。

真洞一处已修：embedded journal append
部分写 ENOSPC（或整帧写完 fsync
ENOSPC）后半帧/整帧字节留在 base_len
之后，journal 虽保留，同 db 值重试却被
stale_base 以 replaced-under-us 拒绝
（size 过 base_len 且 base_torn 为假），
楔死至 reload，而 reload 丢弃未 ack 行
（fsync 形 reload 反而重放未 ack 整帧，
结果不确定）。修复与 sealed journal
append（phase220 既有）同形：append
失败 best-effort ftruncate 回 base_len
+ fsync，截断亦失败则标 base_torn 使
重试先截断而非拒绝；未 ack 帧移除不
丢 acked 数据，截断与断电竞态可复活
撕裂/完整字节为未 ack 结果不确定界。
修后：部分写与 fsync 两形 save 均
io/No space 分类报错、同 db 值重试
落地、reload 恰一行不重复。

其余路径探针即正确、补钉：snapshot
compaction temp 写一半 ENOSPC 与
rename ENOSPC 均原文件逐字节不动、
temp 清理、重试落地；backup dst 与
seal（write_atomic_with）写一半旧 dst
逐字节不动、重试落地；attach
save_all aux append 写一半报错且事务
left prepared，同进程重试拒绝 recovery
pending（明示 reopen），reopen 双文件
回滚、干净 save_all 落地；daemon plain
append/checkpoint snapshot（阈值 1）/
sealed journal append ENOSPC 均 error
ack，daemon commit 失败 reload resync
丢弃未 ack 行（既有设计）、下一写
落地、客户端重试失败 put 落地、
respawn/reload exact，不楔死。
零写死循环三处顺修：sealed
write_string_fd 与明文直通 copy、
daemon checkpoint tail copy 的 write
返回 0 改抛 ENOSPC/Exit（duck_db
write_all 本就 Short_write）。

sqlite 对照（同注入）：WAL+FULL commit
中 ENOSPC 报 database or disk is full，
事务自动回滚（in_transaction=False），
释放后须客户端重执行 insert 才落地，
integrity ok——与 daemon resync 同形；
embedded journal 保留同 save 重试为
更强语义。目录 fsync ENOSPC 探针：
compact 仍 ack（fsync_dir best-effort，
phase82 口径，Windows 目录打不开同路
径）；断电 rename 可回退旧一致状态、
acked 提交可丢不损坏，明列界待 lion
裁定（改口径须区分目录打不开与
fsync 失败），清单同步。

二、torn write 审计 + 注入。

fsync 顺序审计：journal append 帧写→
fsync→ack（失败截断回滚，phase296）；
snapshot/write_atomic(_with) temp 写→
fchmod 0600→fsync→rename→目录 fsync
best-effort→ack；sealed append 帧→
fsync→ack（失败截断回滚 phase220）、
reseal 走 write_atomic_with；daemon
background checkpoint swap snapshot
temp fsync→tail copy append+fsync→
rename→目录 fsync best-effort→reload，
失败清 temp 原文件不动（审计，未单独
注入时序）；跨文件两阶段 intent
preparing（write_atomic）→pointer→
backup copy_atomic→prepared→flush→
committed→cleanup intent 最后，prepare
ENOSPC 清 intent 参与文件未动、flush
ENOSPC left prepared reopen 回滚（亲
测）；backup save_snapshot temp+rename；
FTS sidecar atomic rename 无 fsync、
可重建（phase259 既有界）。

注入亲测：journal 小帧（248B）逐偏移
截断 sweep 全丢尾（tail_status 报
Incomplete_tail_dropped 精确字节）、
先行状态 exact、下一 save 截断落地；
大帧（20KB body）扇区界 ±1 截断全
丢尾；snapshot 截断（0/1/7/8/100/半/
末-1）全拒绝无部分接受；孤儿 snapshot
temp 忽略、live 文件 exact；sealed
journal 尾截断 10B respawn 丢尾先行
状态 exact。complete-but-invalid 尾
（payload 零填/0xff 填/翻 payload 字节/
翻 trailer/垃圾长度/零长度）全
Corrupt 分类拒绝、报 journal offset、
文件逐字节不动——phase42 既有口径：
扇区撕裂尺寸已扩展 payload 零/垃圾
与 acked 尾帧 bit rot 不可区分，自动
丢会静默丢 acked 行；sqlite WAL 同形
（截断/翻字节）丢尾打开、先行状态、
integrity ok（oracle 亲测）。此偏离
明列界、清单同步，改口径待 lion 裁定，
维护模式不擅自反转 phase42。sealed
complete 帧翻字节统一拒绝不 serve。

三、挂着项复测守成（只量不攻）。

热态树 Pss 中位 25875KiB（约
25.3MiB），create 中位 113.8ms、first
约 5.9ms，幅度仍高于 sqlite 进程口径，
未清，守成门 <40MiB 粗回归界（本轮
loadavg 约 0.9）。
fts_create 委托中位 113.8ms 对 sqlite
external-content FTS5 rebuild 中位
142.4ms（WAL+synchronous=FULL 含
commit fsync，预热 2+测 5）：本轮 duck
低，历轮互有高低，不报稳定反超，口径
差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50
写 p50/p95/max 27.9/65.5/360.3ms、
checkpoints 13、file 5413534B、reload
2.3ms，默认 16 不变（单 rep 不作
趋势）。
CJK 小样本同 phase279-295：含 CJK 叶
查询 duck 21,7,19,22,17,20 为 sqlite
22,17,7,20 超集，database 序两侧一致
（17,19,20,0），偏离未清（有意设计）。
大 base load 全区哈希：load 中位 off
0.30ms / on 7.49ms（20MiB 一次性约
+7.2ms），append save off 43.45 / on
43.19ms（fsync 方差内）。指纹失配比对
O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变；
ENOSPC 全写路径与 torn 截断 sweep
入守成耐久行；complete-but-invalid
尾拒绝与目录 fsync best-effort 两界
入挂着真断电行待裁定；lion 维护模式
不开新性能 phase，定期顺序全量防并行
掩盖时序（本阶段全量四并行、披露
如下，顺序全量排后续维护轮）；热态峰
幅度、checkpoint 16x、含 CJK 叶查询
超集、fts_create/build 口径仍挂；其余
挂着项状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度
未清（本轮约 25.4MiB、历轮至约
30.4MiB）；checkpoint 尾界 16x 不变；
含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮
113.8 对 142.4、历轮互有高低不报稳定
反超）；大 base load 全区哈希约
+7.2ms/20MiB、指纹失配比对 O(base)；
complete-but-invalid 尾帧拒绝打开
（sqlite 丢尾）与目录 fsync
best-effort ack 两界待裁定；identical
rename 重绑定界（off 臂/torn/表级内部
fold）明列；其余挂着项同 phase275
清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清；
粗粒度时间戳 fs 真机未验；真断电介质
未验（kill-9 与 fault injection 亲测，
ack 前 fsync 未改，complete-invalid 尾
与目录 fsync 两界如上）；daemon
background checkpoint swap ENOSPC 只
审计未单独注入时序；geopoly 无
oracle；全量 runtest 未跑（本地只跑
test_duck_*）；多机共享同一库文件不
支持；不声称 lion 合并门槛满足，不
声称全面超越 sqlite。

验证：新增 test_duck_phase296 58/58
（docs/PIE、phase295 rename 复钉、
ENOSPC child 八场景、daemon 三形、
torn sweep/扇区/complete-invalid 六形/
snapshot 截断/孤儿 temp/sealed torn+
翻字节、sqlite ENOSPC+WAL torn
oracle、热峰/fts_create 对照/
checkpoint/CJK/大 base load 守成）；
相关 phase291 28/28、292 45/45、293
57/57、294 76/76、295 78/78。全量
test_duck_* 279 文件四并行亲跑 276
pass、3 fail（258 mixed reader p95、
285/286 append/young-save 计时项，
并行负载 loadavg 约 3.7 下；逐个隔离
顺序复跑 258 46/46、285 63/63、286
76/76 全绿）。OPENCODE_DUCK_DAEMON
=off，不冒充单次顺序全量；顺序全量按
lion 维护排序排后续轮。TMPDIR 钉
.tmp296 并清理。

## 第二百九十七阶段（2026-12-29，lion 维护排序正确性维度：symlink 自有路径写跟随目标修复（显式 dst 守 phase193）；挂着项复测守成 + 顺序全量；保持 PIE）

lion 维护模式（只修 bug、守预算门、清
挂着项，不开新性能 phase），muse 定不停
线。本阶段自选正确性维度：路径别名
（symlink/hardlink）下各写入口语义，
对照 sqlite。两真阻塞（真实 opencode.db
本体差分、Win/mac CI 实跑）等用户裁定，
不触发 CI、不碰真实库。合成数据；ack 前
fsync 语义未降；phase296 待 lion 裁定两界
（complete-invalid 尾拒绝、目录 fsync
best-effort）未反转，前者本阶段复钉。

真洞一处已修：append/open 一直跟随
symlink（sqlite 形），但 db 自有路径的
rename 型写（save_snapshot/compact/
vacuum、daemon background checkpoint
swap、sealed reseal、跨文件 restore copy）
把 temp rename 到链接本身：链接变普通
文件、目标冻结在 snapshot 前状态，后续
acked 写分叉进链接路径的副本、读目标者
静默漏行。修复：Duck_db.resolve_
symlink_path 解析链接链（相对目标按其
目录、dangling 末端在内、40 层不收敛报
ELOOP 与 open 一致），temp 建在解析后
目标旁、rename 覆盖目标，链接保留、
rename 不跨文件系统；绑定名仍为用户
路径（stat 跟随链接到新 inode）。daemon
swap 解析失败（ELOOP）不 swap、落回
locked snapshot 分类报错。显式目的地
（dump/backup/seal dst 与 .bak/intent/
sidecar 派生名）不跟随：保持 phase193
口径 rename 替换链接本身、绝不碰目标，
防预埋 symlink 劫持导出——顺序全量
phase193 钉当场抓出初版全跟随的越界，
已收窄为自有路径 opt-in
（follow_symlink 参数，backup dst 显式
false、reseal/restore 显式 true）。

亲测钉：append 经链接跟随（既有）；
snapshot 后链接保留、目标 exact、再
append 落目标；相对链 sub/l2->../l1->real
snapshot 解析到目标；dangling 链接
snapshot/save 建目标保链接、backup dst
链接被替换不建目标；backup/seal dst 链接
被替换、victim 不动（phase193）、backup
dst 链接指回源仍拒绝且源完好；vacuum
经链接保链接；loop
链接 snapshot 分类 ELOOP 拒绝、链接不动；
recover dst 链接 never-clobber 拒绝、
victim 不动（既有 lstat 口径复钉）；
attach aux 链接 save_all 保链接目标
exact；sealed 信封经链接 daemon 写 ack
（reseal/append 自有路径跟随）、respawn
经目标读回；daemon plain db_path 链接 +
checkpoint 阈值 16384 三十写 ack、链接
保留目标 exact；FTS sidecar 链接被替换、
victim 不动、search exact。sqlite oracle
同形：
WAL 经链接写 + checkpoint 链接保留目标
两行。hardlink 界明列：append 共享
inode，snapshot rename 断开硬链接、另一
名字冻结旧副本（rename 原子性固有），
sqlite 原地写保持同 inode、另一名字见
新行——偏离在、清单同步，不为此放弃
原子 rename。

挂着项复测守成（只量不攻，合成 20000
行、预热 2+测 5 中位）：热态树 Pss 中位
25964KiB（约 25.4MiB），create 中位
116.2ms、first 约 5.7ms，幅度仍高于
sqlite 进程口径，未清，守成门 <40MiB
粗回归界（loadavg 约 3.1）。
fts_create 委托中位 116.2ms 对 sqlite
external-content FTS5 rebuild 中位
134.4ms（WAL+synchronous=FULL 含 commit
fsync）：本轮 duck 低，历轮互有高低，
不报稳定反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 18.4/55.1/308.0ms、
checkpoints 13、file 5413542B、reload
2.5ms，默认 16 不变（单 rep 不作趋势）。
CJK 小样本同 phase279-296：含 CJK 叶
查询 duck 21,7,19,22,17,20 为 sqlite
22,17,7,20 超集，database 序两侧一致
（17,19,20,0），偏离未清（有意设计）。
大 base load 全区哈希：load 中位 off
0.33ms / on 4.90ms（20MiB 一次性约
+4.6ms），append save off 40.74 / on
42.42ms（fsync 方差内）。指纹失配比对
O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变；
symlink 自有路径跟随入守成耐久行；
hardlink snapshot 断链界入挂着多机行；
lion 维护模式不开新性能 phase；热态峰
幅度、checkpoint 16x、含 CJK 叶查询
超集、fts_create/build 口径仍挂；其余
挂着项状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度
未清（本轮约 25.3MiB、历轮至约
30.4MiB）；checkpoint 尾界 16x 不变；
含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮
116.2 对 134.4、历轮互有高低不报稳定
反超）；大 base load 全区哈希约
+4.2ms/20MiB、指纹失配比对 O(base)；
complete-but-invalid 尾帧拒绝打开
（sqlite 丢尾，本阶段复钉）与目录
fsync best-effort ack 两界待裁定；
hardlink snapshot 断链界明列；
identical rename 重绑定界（off 臂/torn/
表级内部 fold）明列；其余挂着项同
phase275 清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清
（symlink 解析为 POSIX 形，Windows
junction/reparse 未验）；粗粒度时间戳
fs 真机未验；真断电介质未验（kill-9 与
fault injection 亲测，ack 前 fsync 未改，
complete-invalid 尾与目录 fsync 两界
如上）；geopoly 无 oracle；全量 runtest
未跑（本地只跑 test_duck_*）；多机共享
同一库文件不支持；不声称 lion 合并门槛
满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase297 33/33
（docs/PIE、
symlink 维度十九钉、sqlite link/hardlink
oracle、phase296 complete-invalid 复钉、
热峰/fts_create 对照/checkpoint/CJK/大
base load 守成）。相关 phase193 36/36、
292 45/45、293 57/57、294 76/76、295
78/78、296 58/58。顺序全量 test_duck_*
280 文件（非并行、OPENCODE_DUCK_
DAEMON=off）280 pass/0 fail（运行时
重启中断一次，分两段顺序续跑：首段
155 文件无 FAIL、续段 phase248 起 125
文件全过，合成为单次顺序口径披露）。
TMPDIR 钉 .tmp297 并清理。

## 第二百九十八阶段（2026-12-29，lion 维护排序正确性维度：非普通文件对象全入口分类拒绝（FIFO/设备/socket/目录不再挂死或被 rename 静默替换）；挂着项复测守成 + 顺序全量；保持 PIE）

lion 维护模式（只修 bug、守预算门、清
挂着项，不开新性能 phase），muse 定不停
线。本阶段自选正确性维度：路径指向非
普通文件对象（FIFO、字符/块设备、
socket、目录）时各入口语义，对照
sqlite。两真阻塞（真实 opencode.db
本体差分、Win/mac CI 实跑）等用户裁定，
不触发 CI、不碰真实库。合成数据；ack 前
fsync 语义未降；phase296 待 lion 裁定两界
（complete-invalid 尾拒绝、目录 fsync
best-effort）未反转，前者本阶段复钉。

真洞一族已修：普通 open 在 FIFO 上无限
阻塞——load/open_file/integrity/quick/
vacuum/dump/recover/attach、daemon 启动、
sealed 前缀读、FTS sidecar 读、txn intent
读、client 路由探测（file_generation/
file_is_sealed）全部挂死无分类错误，
/dev/zero 则无界读；rename 型写
（snapshot/save/backup/seal dst/FTS
sidecar/daemon checkpoint swap）把 temp
rename 到 FIFO/设备节点本身，节点被静默
替换成普通文件；serve 启动 unlink 掉
socket 路径上任何东西（普通文件被删、
目录则裸异常死）；派生 lock 名是 FIFO 时
lockf 假装 busy 直到超时，daemon/reader
log 名是 FIFO 时 spawn 挂死。sqlite 对照：
FIFO 库同样挂（oracle 亲测 timeout），
duck 改为分类拒绝、优于 oracle 不算偏离。
修复：Duck_db.open_read_regular/
open_write_regular/open_regular 以
O_NONBLOCK 打开（不等待 FIFO 对端）+
fstat 证明普通文件后清 flag（普通文件
上为 no-op），用户/派生读与 append 写
全入口接线；check_rename_target 在
write_atomic/write_atomic_with/
save_snapshot/txn_copy/FTS persist/
daemon swap rename 前 lstat 目标，
absent/普通文件/symlink 保持 phase193/
297 口径，其余分类拒绝不动；
unlink_stale_socket 只删 socket inode，
serve/reader/FTS helper/client 清理全接，
socket 路径是普通文件/symlink/目录/FIFO
时分类拒绝且原物完好，stale socket 仍
清理照常服务；serve.lock/.lock/spawn
lock 是非普通文件时即刻分类拒绝不再
假 busy；daemon/reader log 非普通文件
回退 null device 不挂 spawn。零字节文件
保持 corrupt bad magic：sqlite 当空库
打开（oracle 亲测），duck 不静默清空被
截断文件，偏离明列；save onto 空文件
照常落地。缺父目录/父为文件仍分类
拒绝不建物。

亲测钉（挂死面 fork 子进程带 5s 期限，
挂死即杀并判红）：FIFO load/open/
integrity/quick/vacuum/dump/recover/
attach/save/snapshot/backup dst 全分类
拒绝且 FIFO 完好；/dev/null、/dev/zero
字符设备拒绝；目录 load/snapshot 拒绝；
symlink-to-FIFO load/snapshot 拒绝双完好；
空文件 bad magic + save 落地 exact；
缺父目录拒绝不建物；txn intent FIFO
load 拒绝、删后 exact；seal src/dst FIFO、
sealed info FIFO 拒绝；FTS sidecar FIFO
refresh+search exact 且不替换；backend
.lock FIFO 分类拒绝；daemon log FIFO
回退不挂；daemon serve FIFO 库/空库
分类退出不建 socket；socket 路径普通
文件/symlink/目录/FIFO 拒绝原物完好；
serve.lock FIFO 即刻拒绝；stale socket
清理后照常服务；hardlink 界复钉
（append 共享、snapshot 断链）与 sqlite
oracle（空文件开空库、FIFO 挂、hardlink
保 inode）。

挂着项复测守成（只量不攻，合成 20000
行、预热 2+测 5 中位）：热态树 Pss 中位
25846KiB（约 25.2MiB），create 中位
114.6ms、first 约 5.5ms，幅度仍高于
sqlite 进程口径，未清，守成门 <40MiB
粗回归界（loadavg 约 0.6）。
fts_create 委托中位 114.6ms 对 sqlite
external-content FTS5 rebuild 中位
104.7ms（WAL+synchronous=FULL 含 commit
fsync）：本轮 duck 高，历轮互有高低，
不报稳定反超，口径差异明记，挂着不摘。
checkpoint 尾界默认倍数单 rep：8x50 写
p50/p95/max 18.2/70.3/326.2ms、
checkpoints 13、file 5413574B、reload
2.1ms，默认 16 不变（单 rep 不作趋势）。CJK 小样本同 phase279-297：含
CJK 叶查询 duck 21,7,19,22,17,20 为
sqlite 22,17,7,20 超集，database 序
两侧一致（17,19,20,0），偏离未清
（有意设计）。大 base load 全区哈希：
load 中位 off 0.32ms / on 3.94ms
（20MiB 一次性约 +3.6ms），append save
off 25.60 / on 25.19ms（fsync 方差内）。
指纹失配比对 O(base) 界不变。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变；非
普通文件对象分类拒绝入守成耐久行；
零字节文件偏离明列；lion 维护模式不
开新性能 phase；热态峰幅度、checkpoint
16x、含 CJK 叶查询超集、fts_create/
build 口径仍挂；其余挂着项状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度
未清（本轮约 25.2MiB、历轮至约
30.4MiB）；checkpoint 尾界 16x 不变
（本轮单 rep p50 18.2ms）；
含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮
114.6 对 104.7、历轮互有高低不报稳定
反超）；大 base load 全区哈希约
+4.6ms/20MiB、指纹失配比对 O(base)；
complete-but-invalid 尾帧拒绝打开
（sqlite 丢尾，本阶段复钉）与目录
fsync best-effort ack 两界待裁定；
零字节文件拒绝（sqlite 开空库）偏离
明列；hardlink snapshot 断链界明列；
identical rename 重绑定界（off 臂/torn/
表级内部 fold）明列；其余挂着项同
phase275 清单。真阻塞仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清
（O_NONBLOCK/fstat 形为 POSIX，Windows
设备名已有 phase217 路径守卫、真机未
验）；粗粒度时间戳 fs 真机未验；真断电
介质未验（kill-9 与 fault injection
亲测，ack 前 fsync 未改，complete-
invalid 尾与目录 fsync 两界如上）；
geopoly 无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享同一
库文件不支持；不声称 lion 合并门槛
满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase298 50/50
（docs/PIE、非普通文件维度四十钉、
sqlite 空文件/FIFO/hardlink oracle、
phase296 complete-invalid 复钉、热峰/
fts_create 对照/checkpoint/CJK/大 base
load 守成）。相关 phase193 36/36、292 45/45、
293 57/57、294 76/76、295 78/78、
296 58/58、297 33/33。顺序全量
test_duck_* 281 文件（非并行、
OPENCODE_DUCK_DAEMON=off）281 pass/
0 fail，单次顺序亲跑。TMPDIR 钉
.tmp298 并清理。

## 第二百九十九阶段（2026-12-29，lion 维护排序正确性维度：文件权限/只读（rename 写保留权限位、0444 分类拒绝、socket/lock 私有）+ lion 两界裁定落地（complete-invalid 显式恢复入口、目录 fsync ack 前硬失败）+ EMFILE；挂着项复测守成 + 顺序全量；保持 PIE）

lion 维护模式（只修 bug、守预算门、清
挂着项，不开新性能 phase），muse 定不停
线。本阶段自选正确性维度：文件权限/
只读语义，对照 sqlite；并入 lion 本日
两界裁定与 EMFILE 资源耗尽。两真阻塞
（真实 opencode.db 本体差分、Win/mac CI
实跑）等用户裁定，不触发 CI、不碰真实
库。合成数据；ack 前 fsync 语义未降。
本机以 root 运行，权限探针以 nobody
子进程亲测（root 绕过权限），套件内
只读目录/oracle 形同样 fork nobody。

真洞一族已修（nobody 探针 + sqlite
oracle 同条件）：rename 型写把 temp
rename 到目标本身、不看目标模式——
chmod 0444 的库被 vacuum/backup dst/
dump dst/checkpoint fold/pragma 写/seal
dst 全部 rc=0 静默替换并变回 0600，
只读保护被绕过（sqlite 一律 attempt
to write a readonly database）；0640/
0644 库每次 snapshot 被收紧为 0600，
组/其他读丢失（append 本保留，sqlite
全程保留）；daemon socket 在 umask 022
下 srwxr-xr-x 世界可连（socket 即全库
权限）、serve.lock 0644。修复：
check_rename_writable（lstat，显式
symlink dst 保持 phase193 替换链接不
碰目标）与 check_append_writable
（stat 跟随）——目标无任何写位、或本
进程 access W_OK 失败（他人 0644 在
我目录）即分类拒绝 read-only file、
原物逐字节不动，模式位检查对 root
同样生效；apply_preserved_perm 在
fsync 前把 temp 设为被替换文件的
权限位（0o777 掩码，setuid/setgid/
sticky 丢弃不带到新内容）并尽力保留
组，新文件恒 0600 不随 umask（sqlite
0644&~umask，偏离明列，私密默认）。
接线：write_atomic/write_atomic_with
（dump/seal/unseal/reseal/intent/ptr/
.bak）/save_snapshot（save/compact/
vacuum/checkpoint/backup dst）/
txn_copy_atomic（restore/跨文件）/
FTS sidecar persist（0444 跳过 persist
搜索 exact）/daemon checkpoint swap/
append save/sealed append+truncate。
daemon/helper socket bind 后 listen 前
chmod 0600，serve.lock 创建 0600。
只读目录 0555（nobody）：snapshot/
vacuum/backup 新建分类拒绝不动，
append 到可写文件照常落地（无
sidecar，sqlite 须 journal 故拒绝，
偏离明列），恢复可写后重试 exact；
daemon 在只读目录启动因 lock/socket
建不出分类退出（database is locked），
0444 库 daemon 照常服务读、写分类
拒绝文件不动。ACL/xattr 随 rename
换 inode 丢失、所有者变写者（组尽力
保留）为明列界，sqlite 原地写保留。

lion 裁定一 complete-invalid 尾：
默认 load/open 维持 Corrupt 拒绝、绝不
自动截断，报错本已带 journal offset
（六形亲测样本：log record length out
of range / frame checksum mismatch at
journal offset N (file size M)）。新增
显式恢复入口 Duck_db.truncate_
invalid_tail + CLI duck truncate-
invalid-tail <db>：仅用户显式调用才
截断；截断前校验全文件确在 journal
偏移处 complete-invalid 拒绝、且偏移
前前缀流式拷至 temp 加载 exact，valid
数据不误截；valid 尾与 torn（不完整）
尾调用均为分类 no-op 拒绝文件不动
（torn 仍由 load 丢弃）；截断后文件
fsync + 目录 fsync 硬 + 重载校验，
返回丢弃字节，后续 save 落地。六形
（零填/0xff/翻 payload/翻 trailer/
垃圾长度/零长度）默认拒绝带偏移、
显式恢复后 exact 全亲测。sealed 尾
同形维持统一拒绝、无截断入口（无
密钥不可区分篡改与损坏、截断破认证
链），明列界。

lion 裁定二目录 fsync ENOSPC：ack
路径改硬失败不再 best-effort ack。
fsync_dir_hard 接线 write_atomic/
write_atomic_with（sealed reseal/seal/
unseal/intent/ptr）/save_snapshot
（compact/vacuum/checkpoint/backup
dst）/txn_copy_atomic（restore/跨文件
参与者）/recover/import link 落地；
rename 已落地后目录 fsync 失败返回
分类 Io_error（directory fsync after
rename failed: No space left on
device; snapshot landed but rename
durability unconfirmed），内存状态
先结算到已落地文件再报错——不给
成功 ack、重试不双写（save 重试为
no-op 确认、backup 重试重写 exact）。
保持 best-effort 有据明列：txn 清理
unlink（ptr/backup/intent，恢复幂等
重跑）、backup-rotate 删除、sealed
私有 work 文件、daemon background
checkpoint swap（非 ack 路径，写已由
append fsync ack）、FTS sidecar 无
fsync 可重建（phase259）。亲测
phase296 LD_PRELOAD shim 'd' 形注入
目录 fsync ENOSPC：vacuum 与 backup
硬失败分类、落地快照 exact、重试
落地；phase296 旧 best-effort pin
同步改新裁定。sqlite 对照：目录
fsync 失败口径无同形 oracle（WAL
checkpoint 不 rename 主库），如实记。

EMFILE 并入：fork 子进程耗尽 fd
（4084 个）后 load/vacuum/write_
atomic 全分类 Io_error 不挂死不
损坏，释放后重试 exact、原文件逐
字节不动。

挂着项复测守成（只量不攻，合成 20000
行、预热 2+测 5 中位）：热态树 Pss 中位
25601KiB（约 25.0MiB），create 中位
108.3ms、first 约 5.9ms，幅度仍高于
sqlite 进程口径，未清，守成门 <40MiB
粗回归界（loadavg 约 0.9）。
fts_create 委托中位 108.3ms 对 sqlite
external-content FTS5 rebuild 中位
160.2ms（WAL+synchronous=FULL 含 commit
fsync，本轮 load 偏高）：本轮 duck 低，
历轮互有高低，不报稳定反超，口径差异
明记，挂着不摘。checkpoint 尾界默认
倍数单 rep：8x50 写 p50/p95/max
30.5/106.1/327.8ms、checkpoints 13、
file 5413585B、reload 2.8ms，默认 16
不变（单 rep 不作趋势）。CJK 小样本
同 phase279-298：含 CJK 叶查询 duck
21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致
（17,19,20,0），偏离未清（有意设计）。
大 base load 全区哈希：load 中位 off
0.30ms / on 4.38ms（20MiB 一次性约
+4.1ms），append save off 40.83 / on
41.27ms（fsync 方差内）。指纹失配比对
O(base) 界不变。hardlink 界复钉
（append 共享、snapshot 断链）。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变；文件
权限/只读、两界裁定、EMFILE 入守成
耐久行，complete-invalid 与目录 fsync
两界自挂着真断电行改为已裁定落地；
lion 维护模式不开新性能 phase；热态
峰幅度、checkpoint 16x、含 CJK 叶查询
超集、fts_create/build 口径仍挂；其余
挂着项状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度
未清（本轮约 25.0MiB、历轮至约
30.4MiB）；checkpoint 尾界 16x 不变
（本轮单 rep p50 30.5ms）；
含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮
108.3 对 160.2、历轮互有高低不报稳定
反超）；大 base load 全区哈希约
+4.6ms/20MiB、指纹失配比对 O(base)；
新文件 0600 对 sqlite umask 0644 偏离
明列；只读目录 append 落地对 sqlite
拒绝偏离明列；sealed complete-invalid
无截断入口明列；ACL/xattr rename 丢失
界明列；零字节文件拒绝（sqlite 开空
库）偏离明列；hardlink snapshot 断链
界明列；identical rename 重绑定界
（off 臂/torn/表级内部 fold）明列；
其余挂着项同 phase275 清单。真阻塞
仍在，先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清
（权限位/socket chmod 为 POSIX，
Windows ACL 形未验）；粗粒度时间戳
fs 真机未验；真断电介质未验（kill-9
与 fault injection 亲测，ack 前 fsync
未改，两界如上已裁定落地）；geopoly
无 oracle；全量 runtest 未跑（本地只
跑 test_duck_*）；多机共享同一库文件
不支持；不声称 lion 合并门槛满足，不
声称全面超越 sqlite。

验证：新增 test_duck_phase299 72/72
（docs/PIE、权限维度、complete-invalid
六形+显式恢复+CLI、目录 fsync 注入、
EMFILE、sqlite 权限 oracle、hardlink
复钉、热峰/fts_create 对照/checkpoint/
CJK/大 base load 守成）。相关 phase193
36/36、292 45/45、293 57/57、294
76/76、295 78/78、296 58/58（目录
fsync pin 改新裁定）、297 33/33、298
50/50。顺序全量 test_duck_* 282
文件（非并行、OPENCODE_DUCK_DAEMON=
off）282 pass/0 fail，单次顺序亲跑。
TMPDIR 钉 .tmp299 并清理。

## 第三百阶段（2026-12-29，lion 维护排序正确性维度：RLIMIT_FSIZE/SIGXFSZ/EFBIG 文件大小上限部分写语义；挂着项复测守成 + 顺序全量；保持 PIE）

lion 维护模式（只修 bug、守预算门、清
挂着项，不开新性能 phase），muse 定不停
线。本阶段自选正确性维度：文件大小上限
（RLIMIT_FSIZE，systemd LimitFSIZE /
ulimit -f 真实部署事故，与 ENOSPC 同族）。
两真阻塞（真实 opencode.db 本体差分、
Win/mac CI 实跑）等用户裁定，不触发 CI、
不碰真实库。合成数据；ack 前 fsync 语义
未降。

探针（合成 428KB 库、ulimit -f 64KiB）：
越限 write 先发 SIGXFSZ 再返回 EFBIG，默认
disposition 下 vacuum/backup/seal/dump/
analyze 全部被信号杀死、留 64KiB orphan
temp、原文件虽未动但无分类错误可重试；
journal append、daemon 写、sealed append
同理（daemon 直接死、ack 含糊）。对照
sqlite：libsqlite 不 ignore SIGXFSZ，sqlite3
shell 在同上限 insert 大行同样被 SIGXFSZ
杀（完整性 intact、行未落）；信号被 ignore
时 sqlite 报 disk I/O error、完整性 intact
（python oracle 亲测）。

修复：Duck_db init 时若 SIGXFSZ 仍为默认
disposition 改 ignore（ignore_sigxfsz_
if_default，公开入口），越限写以 EFBIG
进入既有分类路径——journal append 失败
截断回滚至 base_len（phase296 机制）、
snapshot/write_atomic temp 清理不 rename、
sealed append 回滚、FTS sidecar persist
失败跳过搜索 exact。宿主在 Duck_db 加载
前自设 handler/ignore 不被覆盖，加载后
亦可自行改回，后续 duck 写不重装。CLI
run 兜底 Sys_error/Unix_error：dump 重定
向 stdout 越限 exit 1 分类报错（部分文件
为重定向自身语义，同 sqlite），不再未捕
异常。界明列：duck-linked 进程 spawn 的
子进程继承 ignore（越限得 EFBIG 而非信号
死，与既有 SIGPIPE ignore 同类继承；测试
中 sqlite oracle 子进程即因此继承、须显
式重置默认才复现 stock 行为）；宿主自设
handler 时越限行为归宿主。相对 sqlite
默认被杀，duck 分类拒绝为明列偏离（优
于 sqlite，与只读目录 append 偏离同类记
账，不冒充同语义）。

亲测（子进程 ulimit -S -f 软限，父进程
prlimit 抬限）：vacuum/backup（既有 dst
哨兵保留）/seal/dump 文件/analyze/
checkpoint truncate 折叠/import/unseal
在 64KiB 下全 exit 1「File too large」、
源逐字节不动、dst 不存在、无 temp
orphan，抬限重试全落地；limit 0 vacuum
与 append 同分类不动；journal append
300KB 行 EFBIG 回滚文件不变、prlimit
抬限后同 db 值重试落地，新连接重试亦
落地；daemon 128KiB 下大写分类拒绝、
ping 存活、已 ack 行 intact、抬限重试
落地无 orphan；sealed daemon append
64KiB 同形（文件不变、存活、重试落地）；
FTS persist 64KiB 下 persisted=false、
搜索 exact、无 orphan。daemon 后台
checkpoint swap 与 CLI checkpoint 共用
save_snapshot 路径、失败 fallback 已有，
本阶段未单独强迫后台 swap 失败（上限
须介于 snapshot 与文件大小之间、构造
边际），如实记未单独亲测。

挂着项复测守成（只量不攻，合成 20000
行、预热 2+测 5 中位）：热态树 Pss 中位
25782KiB（约 25.2MiB），create 中位
116.1ms、first 约 5.4ms，幅度仍高于
sqlite 进程口径，未清，守成门 <40MiB
（loadavg 约 1.3）。fts_create 委托中位
116.1ms 对 sqlite external-content FTS5
rebuild 中位 128.1ms（WAL+synchronous=
FULL 含 commit fsync）：本轮 duck 低，
历轮互有高低（含 107.2 对 107.7 近平
一轮），不报稳定反超，口径差异明记，
挂着不摘。checkpoint 尾界默认倍数单
rep：8x50 写 p50/p95/max
21.1/81.6/348.1ms、checkpoints 14、
file 5413554B、reload 2.5ms，默认 16
不变（单 rep 不作趋势）。CJK 小样本同
phase279-299：含 CJK 叶查询 duck
21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致
（17,19,20,0），偏离未清（有意设计）。
大 base load 全区哈希：load 中位 off
0.31ms / on 5.93ms（20MiB 一次性约
+5.6ms），append save off 37.88 / on
44.60ms（fsync 方差内）。指纹失配比对
O(base) 界不变。hardlink 界复钉
（append 共享、snapshot 断链）。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变；
RLIMIT_FSIZE/SIGXFSZ/EFBIG 入守成耐久
行；lion 维护模式不开新性能 phase；
热态峰幅度、checkpoint 16x、含 CJK 叶
查询超集、fts_create/build 口径仍挂；
其余挂着项状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度
未清（本轮约 25.2MiB、历轮至约
30.4MiB）；checkpoint 尾界 16x 不变
（本轮单 rep p50 21.1ms）；
含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮
116.1 对 128.1、历轮互有高低不报稳定
反超）；大 base load 全区哈希约
+5.6ms/20MiB、指纹失配比对 O(base)；
SIGXFSZ ignore 子进程继承界与宿主
handler 界明列；新文件 0600 对 sqlite
umask 0644 偏离明列；只读目录 append
落地对 sqlite 拒绝偏离明列；sealed
complete-invalid 无截断入口明列；
ACL/xattr rename 丢失界明列；零字节
文件拒绝（sqlite 开空库）偏离明列；
hardlink snapshot 断链界明列；
identical rename 重绑定界（off 臂/
torn/表级内部 fold）明列；其余挂着项
同 phase275 清单。真阻塞仍在，先于
性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清
（SIGXFSZ/RLIMIT_FSIZE 为 POSIX，
Windows 形未验）；粗粒度时间戳 fs
真机未验；真断电介质未验（kill-9 与
fault injection 亲测，ack 前 fsync
未改）；daemon 后台 checkpoint swap
越限失败未单独强迫亲测（共用路径+
fallback 如上）；export-sqlite 越限未
单独亲测（同进程 libsqlite 在 ignore
下报 disk full/IO error 为 oracle 形）；
geopoly 无 oracle；全量 runtest 未跑
（本地只跑 test_duck_*）；多机共享同一
库文件不支持；不声称 lion 合并门槛
满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase300 34/34
（docs/PIE、SIGXFSZ disposition 纪律、
CLI 六面+checkpoint/import/unseal 越限、
limit 0、journal append 同值/新连接
重试、daemon/sealed 越限存活重试、
FTS persist、sqlite 双 oracle、hardlink
复钉、热峰/fts_create 对照/checkpoint/
CJK/大 base load 守成）。相关 phase292
45/45、293 57/57、294 76/76、295
78/78、296 58/58、297 33/33、298
50/50、299 72/72。顺序全量
test_duck_* 283 文件（非并行、
OPENCODE_DUCK_DAEMON=off）：运行时
重启中断后分两段顺序续跑披露（前段
153 文件日志无 FAIL、后段 129 pass/
1 fail），唯一 fail 为 phase268 计时门
（mixed-mixed rep1 writer max 880ms
超 600ms 门），隔离复跑 41/41 全绿
（writer max 81ms），不冒充单次全量
全过。TMPDIR 钉 .tmp300 并清理。

## 第三百零一阶段（2026-12-29，lion 维护排序正确性维度：数据库文件在活进程下被删/移走；挂着项复测守成 + 顺序全量；保持 PIE）

lion 维护模式（只修 bug、守预算门、清
挂着项，不开新性能 phase），muse 定不停
线。本阶段自选正确性维度：数据库文件在
活 db 值/daemon 下被删除或移走（rm/mv
数据文件或其目录、清理 cron、logrotate
式改名，真实部署事故）。两真阻塞（真实
opencode.db 本体差分、Win/mac CI 实跑）
等用户裁定，不触发 CI、不碰真实库。
合成数据；ack 前 fsync 语义未降。

探针（合成小库）：stale_base 对缺失文件
答 false，save 落入 snapshot 重写分支——
全 resident 的 db 值把已删数据库在原路径
静默复活（与移走副本 split-brain、已删
数据复活）；lazy db 值报误导的
load: No such file；daemon 写失败后的
reload 把内存态重置为空库（一次拒绝写
后 get 报 no such table，acked 表从内存
消失，新建表可 ack 空库覆盖损失）；
sealed 信封被删后 append 臂裸 ENOENT、
零增长 commit 在缺失上 ack（与 phase286
明定「缺失重封」合同不符）。对照 sqlite：
骑打开的 fd，删后读写照常走已 unlink
inode、路径保持缺失、acked 写在 close
后消失、重开为空库（python oracle 亲测）。

修复：plaintext base_vanished（base 已
建立且 stat ENOENT/ENOTDIR）入 stale_base，
save/compact/checkpoint/snapshot/append
全入口分类拒绝「base file vanished under
us」，journal 保留，恢复文件（改名回/
identical 副本 phase287 重绑）同 db 值
重试落地，resident 行可 save-as 恢复；
fresh db 值与异路径 save 不受影响。
daemon reload 在 base 已建立而文件缺失
时拒绝并保留内存态（不 drop 挂载），
写帧在 dispatch 预检拒绝（拒绝 op 不进
journal，恢复后重试不造重复行；已持有
applied 写的事务仍在 commit 拒绝、
journal 保留，恢复后重放其 op 可能
重复，界明列）。sealed 主文件缺失按
phase286 整文件重封（append/零增长臂
补齐，work 文件持全态）；sealed 挂载
缺失保持 phase210/212 io 报错+挂载
可见掉落（session 挂载标志区分）；
fresh pinned-mode sealed 会话无 base
时文件不存在为正常首封。相对 sqlite
fd 语义，plaintext 分类拒绝为明列偏离
（优于 ack 后 close 消失；lazy 行只在
已消失文件里，删后 lazy 读/save-as io
拒绝为界，resident 读照常）。

亲测：loaded 删/改名/目录改名+新空目录/
resident 删全分类拒绝、原路径不复活、
移走副本不动、恢复重试落地；snapshot/
compact/checkpoint/no-op save 同拒；
fresh save 正常；daemon 改名移走写拒绝
vanished、ping 存活、状态不清空（get
非 no such table）、改名回重试落地且
不重复、acked 行完整；sealed daemon
删信封下一次写重封、acked 行完整；
CLI vacuum/checkpoint 缺失文件 exit 1。

挂着项复测守成（只量不攻，合成 20000
行、预热 2+测 5 中位）：热态树 Pss 中位
25938KiB（约 25.3MiB），create 中位
136.6ms、first 约 5.5ms，幅度仍高于
sqlite 进程口径，未清，守成门 <40MiB
（loadavg 约 1.3）。fts_create 委托中位
136.6ms 对 sqlite external-content FTS5
rebuild 中位 144.4ms（WAL+synchronous=
FULL 含 commit fsync）：本轮 duck 低，
历轮互有高低，不报稳定反超，口径差异
明记，挂着不摘。checkpoint 尾界默认
倍数单 rep：8x50 写 p50/p95/max
25.3/79.5/385.6ms、checkpoints 14、
file 5413596B、reload 2.7ms，默认 16
不变（单 rep 不作趋势）。CJK 小样本同
phase279-300：含 CJK 叶查询 duck
21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致
（17,19,20,0），偏离未清（有意设计）。
大 base load 全区哈希：load 中位 off
0.33ms / on 4.34ms（20MiB 一次性约
+4.0ms），append save off 35.68 / on
30.72ms（fsync 方差内）。指纹失配比对
O(base) 界不变。hardlink 界复钉
（append 共享、snapshot 断链）。

收尾清单状态更新（phase275 三档，清单
正文同步更新）：真阻塞两项不变；
文件删/移 vanished 拒绝与 daemon 状态
保留、sealed 主文件缺失重封/挂载缺失
io 入守成耐久行；lion 维护模式不开新
性能 phase；热态峰幅度、checkpoint
16x、含 CJK 叶查询超集、fts_create/
build 口径仍挂；其余挂着项状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度
未清（本轮约 25.3MiB、历轮至约
30.4MiB）；checkpoint 尾界 16x 不变
（本轮单 rep p50 25.3ms）；
含 CJK 叶查询超集偏离在；
fts_create/build 口径未摘挂（本轮
136.6 对 144.4、历轮互有高低不报稳定
反超）；大 base load 全区哈希约
+4.0ms/20MiB、指纹失配比对 O(base)；
plaintext vanished 拒绝相对 sqlite fd
语义偏离明列，lazy 读删后 io 界明列，
事务内 applied 写 vanished 后重放可能
重复界明列；SIGXFSZ ignore 子进程继承
界与宿主 handler 界明列；新文件 0600
对 sqlite umask 0644 偏离明列；只读
目录 append 落地对 sqlite 拒绝偏离
明列；sealed complete-invalid 无截断
入口明列；ACL/xattr rename 丢失界
明列；零字节文件拒绝（sqlite 开空库）
偏离明列；hardlink snapshot 断链界
明列；identical rename 重绑定界（off
臂/torn/表级内部 fold）明列；其余
挂着项同 phase275 清单。真阻塞仍在，
先于性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清
（删/移语义为 POSIX，Windows 打开文件
删除/改名语义未验）；粗粒度时间戳 fs
真机未验；真断电介质未验（kill-9 与
fault injection 亲测，ack 前 fsync
未改）；geopoly 无 oracle；全量 runtest
未跑（本地只跑 test_duck_*）；多机共享
同一库文件不支持；不声称 lion 合并
门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase301 22/22
（docs/PIE、loaded/改名/目录/resident
vanished 拒绝与恢复重试、全入口拒绝、
fresh/lazy 界、daemon 移走拒绝存活重试
不重复、sealed 删信封重封、CLI 缺失、
sqlite fd oracle、hardlink 复钉、热峰/
fts_create 对照/checkpoint/CJK/大 base
load 守成）。相关 phase292 45/45、293
57/57、294 76/76、295 78/78、296
58/58、297 33/33、298 50/50、299
72/72、300 34/34。顺序全量 test_duck_*
284 文件（非并行、
OPENCODE_DUCK_DAEMON=off）：283 pass/
1 fail，运行时重启中断后分两段顺序
续跑披露（前段 151 文件、续跑 133
文件）；唯一 fail 为 phase192 daemon
respawn 计时项（29/30），隔离复跑
30/30 全绿，不冒充单次全量全过。
首轮全量另抓 phase197/212 两处 sealed
缺失语义回归（fresh pinned-mode 会话
与挂载 vanished），修复后隔离复跑
40/40、64/64 并入最终全量全绿。TMPDIR 钉 .tmp301 并清理。

## 第三百零二阶段（2026-12-29，lion 维护排序正确性维度：外部截断/收缩与锁文件被删；挂着项复测守成 + 顺序全量；保持 PIE）

lion 维护模式（只修 bug、守预算门、清
挂着项，不开新性能 phase），muse 定不停
线。本阶段自选正确性维度：数据库文件被
外部 truncate 到更小/零（journal 尾被截、
截入 snapshot、截到零）、.lock/serve.lock
在持有期间被删后另一进程取锁的双写风险。
两真阻塞（真实 opencode.db 本体差分、
Win/mac CI 实跑）等用户裁定，不触发 CI、
不碰真实库。合成数据；ack 前 fsync 未降。

探针（合成小库）：stale_base 尺寸信号本就
拒绝截断后的 save，但报错误称 concurrent
writer；daemon 拒绝写后的 reload 采用被截
文件——journal 尾在帧界干净截断时 load 为
旧态，acked journal 行从内存消失、后续写
在截断 base 上 ack；截入 snapshot/帧中时
reload corrupt 失败、拒绝 op 留在保留
journal 里，恢复文件重试把同一 op 再应用
一次（重复行，亲测 dm2=2）。删
<db>.serve.lock 后第二 daemon 在新 lock
inode 上取锁成功、与第一 daemon 同库双
服务（stale_base 挡第二写者 save，但读
服务旧态、socket 可被抢）。对照 sqlite：
外部 truncate 到 10B 后骑 page cache/fd
读写照常 ack、文件保持 10B、acked 写消失
（python oracle 亲测）。

修复：base_shrunk（base 已建立且文件尺寸
< base_len）入 stale_base_error 分类
「base file truncated/shrunk under us」，
save/compact/checkpoint/snapshot/no-op 全
入口同拒、journal 保留、恢复 identical
字节同 db 值重试落地恰一次；daemon reload
在 shrunk 时拒绝并保留内存态（同
phase301 vanished），写帧 dispatch 预检
拒绝 shrunk（拒绝 op 不进 journal，恢复
重试不重复；已持有 applied 写的事务仍在
commit 拒绝，恢复后重放可能重复，界同
phase301 明列）。shrunk 只认同 inode 变小：更小文件
rename 覆盖 base 仍是 replaced（phase136
合同），daemon reload 采用照旧；外部
compact 的 rename 覆盖因此可被采用，同
inode 原地收缩才保留状态拒绝。sealed 不变（work 文件持全态，信封
收缩在 reload 认证失败）。serve.lock：
daemon 持 lock fd 入 srv，写帧预检与
commit 均核 lock 路径仍指向所持 inode，
被删/替换即分类拒绝「serve lock
vanished/replaced under us」、ping/读照常、
重启 daemon 重取；try_acquire 在 lockf 后
核路径 inode，不符报 busy 重试当前路径
（关 open 与 lockf 之间删/换的竞态）。
backend .lock 同法：take_lock 后核路径
inode，不符有界重试当前路径；[f] 执行中
被删仍由 stale_base 兜底（界明列）。相对
sqlite cache/fd 语义，分类拒绝为明列偏离
（优于 ack 后消失；lazy 行只在被截区域
时读 io/corrupt 为界，恢复后同 db 值可读）。

亲测：journal 尾帧界截断/帧中截断/截零/
截 10B 全 shrunk 拒绝、文件不动、resident
行可读、恢复重试恰一次；snapshot/
compact/checkpoint/no-op 同拒；lazy 读截后
界、恢复再读；daemon journal 截断与
snapshot 截断均写拒绝、ping 存活、恢复
重试恰一次、acked 行完整；serve.lock 被
删后旧 daemon 写分类拒绝、ping 存活、新
daemon（现 lock 持有者）写正常、旧 daemon
拒绝行不落盘。

挂着项复测守成（只量不攻，合成 20000
行、预热 2+测 5 中位）：热态树 Pss 中位
25909KiB（约 25.3MiB），create 中位
116.4ms、first 约 5.4ms，幅度仍高于
sqlite 进程口径，未清，守成门 <40MiB
（loadavg 约 1.0）。fts_create 委托中位
116.4ms 对 sqlite external-content FTS5
rebuild 中位 175.4ms（WAL+synchronous=
FULL 含 commit fsync）：本轮 duck 低，
历轮互有高低，不报稳定反超，口径差异
明记，挂着不摘。checkpoint 尾界默认
倍数单 rep：8x50 写 p50/p95/max
36.7/106.6/434.3ms、checkpoints 14、
file 5413567B、reload 2.2ms，默认 16
不变（单 rep 不作趋势）。CJK 小样本同
phase279-301：含 CJK 叶查询 duck
21,7,19,22,17,20 为 sqlite 22,17,7,20
超集，database 序两侧一致
（17,19,20,0），偏离未清（有意设计）。
大 base load 全区哈希：load 中位 off
0.30ms / on 4.40ms（20MiB 一次性约
+4.1ms），append save off 61.68 / on
41.14ms（fsync 方差内）。指纹失配比对
O(base) 界不变。hardlink 界复钉
（append 共享、snapshot 断链）。

收尾清单状态更新（phase275 三档）：真
阻塞两项不变；外部截断 shrunk 拒绝与
daemon 状态保留、serve.lock/.lock inode
核验入守成耐久行；lion 维护模式不开新
性能 phase；热态峰幅度、checkpoint
16x、含 CJK 叶查询超集、fts_create/
build 口径仍挂；其余挂着项状态不变。

仍落后项（不掩盖）：热态树 Pss 幅度
未清（本轮约 25.3MiB、历轮至约
30.4MiB）；checkpoint 尾界 16x 不变
（本轮单 rep p50 36.7ms）；含 CJK 叶
查询超集偏离在；fts_create/build 口径
未摘挂（本轮 116.4 对 175.4、历轮互有
高低不报稳定反超）；大 base load 全区
哈希约 +4.1ms/20MiB、指纹失配比对
O(base)；plaintext vanished/shrunk 拒绝
相对 sqlite fd/cache 语义偏离明列，lazy
读删/截后 io 界、事务内 applied 写
vanished/shrunk 后重放可能重复界、外部
compact rename 覆盖可采用界、.lock 执行
中被删 stale_base 兜底界明列；SIGXFSZ
ignore 子进程继承界与宿主 handler 界
明列；新文件 0600 对 sqlite umask 0644
偏离明列；只读目录 append 落地对 sqlite
拒绝偏离明列；sealed complete-invalid 无
截断入口明列；ACL/xattr rename 丢失界
明列；零字节文件拒绝（sqlite 开空库）
偏离明列；hardlink snapshot 断链界
明列；identical rename 重绑定界（off
臂/torn/表级内部 fold）明列；其余挂着
项同 phase275 清单。真阻塞仍在，先于
性能。

未验证/诚实界：真实 opencode.db 本体
差分未运行；FTS 真实语料同序未验；
Windows/macOS 真机与 CI 实跑未清
（截断/锁 inode 语义为 POSIX，Windows
打开文件截断/删除语义未验）；粗粒度
时间戳 fs 真机未验；真断电介质未验
（kill-9 与 fault injection 亲测，ack
前 fsync 未改）；geopoly 无 oracle；全量
runtest 未跑（本地只跑 test_duck_*）；
多机共享同一库文件不支持；不声称 lion
合并门槛满足，不声称全面超越 sqlite。

验证：新增 test_duck_phase302 21/21
（docs/PIE、journal 尾/帧中/零/10B 截断
拒绝与恢复重试恰一次、全入口拒绝、lazy
界、daemon 两形截断拒绝存活重试不重复、
serve.lock 删后旧 daemon 拒绝新 daemon
写、sqlite truncate oracle、hardlink 复
钉、热峰/fts_create 对照/checkpoint/CJK/
大 base load 守成）。相关 phase292
45/45、293 57/57、294 76/76、295
78/78、296 58/58、297 33/33、298
50/50、299 72/72、300 34/34、301
22/22。顺序全量 test_duck_*
285 文件（非并行、
OPENCODE_DUCK_DAEMON=off）：284 pass/
1 fail，唯一 fail 为 phase136 更小文件
rename 覆盖的 replaced 文案被 shrunk
误报（27/28），shrunk 收窄为同 inode
后隔离复跑 28/28、phase302 21/21，
不冒充单次全量全过。
TMPDIR 钉 .tmp302 并清理。
