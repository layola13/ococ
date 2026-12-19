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
