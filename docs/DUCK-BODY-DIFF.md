# 本体差分本地脚本（duck_body_diff）

状态：**本地准备已就绪，尚未在真实 `opencode.db` 本体上运行。**
是否运行、何时运行、由谁运行，等用户裁定（phase276 记录）。
在此之前，真实本体差分仍是真阻塞，不声称已清。

## 用途

在持有真实 `opencode.db` 的机器上，把该库经 duck 往返一遍
（sqlite → duck → sqlite），逐表逐格与原库对比，**只回传计数**：
表数、行数、格数、相等/强制转换/差异格数、缺失/多余行与表、
schema 对象计数。报告不含任何单元格内容、行值、内容哈希或
查询词，整份报告可直接贴回给维护者。

## 安全口径

- 原库**从不被打开**：脚本先对原文件（及 `-wal`/`-shm` 兄弟
  文件）做 SHA-256 并复制到一个全新的工作目录，之后所有读取
  （duck import、sqlite 对比）只发生在副本上；结束时再次哈希
  原文件，报告 `source_unchanged` 必须为 `True`。
- 复制期间原文件若变化（哈希不一致）脚本直接中止：请先停掉
  opencode（或至少确认无写入）再跑，保证副本是单一世代。
  `-wal` 非空时副本包含 wal，`source_wal_bytes` 会报出其大小。
- 工作目录必须不存在或为空，脚本将其设为 `0700`，副本与
  报告文件 `0600`。往返文件（`body.duck`、`roundtrip.db`）
  含真实数据副本，**不要回传、不要上传**；看完计数后请自行
  删除整个工作目录。
- `opencode duck import-sqlite` / `export-sqlite` 拒绝覆盖
  已存在的目标文件，只打印计数与被跳过的表名/原因，不打印
  内容。转换只在 opencode 本体里：独立 `duck` daemon 二进制
  为守 idle RSS 预算不带 sqlite 转换器（phase276 实测带上
  约 +1MiB text、idle VmHWM 约 +300KiB 超预算），在独立
  二进制上调用会明确报错指回 `opencode duck`。
- 脚本只用 Python 3 标准库（`sqlite3`），不联网。

## 运行

需要：Python 3、opencode 二进制（转换命令在
`opencode duck ...` 下；`--duck-cmd` 可指定命令前缀，
默认 `opencode duck`）。

先用合成库自测（不碰真实库）：

```sh
python3 scripts/duck_body_diff.py --make-synthetic /tmp/synth.db
python3 scripts/duck_body_diff.py --sqlite /tmp/synth.db \
    --duck-cmd "./opencode duck" --workdir /tmp/body-diff-work \
    --report /tmp/body-diff-report.json
```

对真实库（路径按本机实际位置；先停 opencode）：

```sh
python3 scripts/duck_body_diff.py \
    --sqlite ~/.local/share/opencode/opencode.db \
    --duck-cmd "./opencode duck" \
    --workdir ~/duck-body-diff-work \
    --report ~/duck-body-diff-report.json
```

可选：`--fts-term 词`（可重复）对每个 FTS 虚拟表在两侧做
`MATCH` 命中计数对比；词由运行者自选，报告不回显该词。
不带此项时 FTS 只比逻辑行内容，不比真实语料命中序——
FTS 真实语料同序仍是未验项，见 `docs/DUCK-DB.md`。

退出码：`0` 无差异格/缺失行（强制转换格可非零，单独计数）；
`2` 有差异（看计数定位到表）；`1` 运行本身失败。

## 报告怎么读

- `totals ... cells=N equal=.. coerced=.. diff=..`：`coerced`
  是已文档化的 duck 强制转换（FLOAT 以 `%.17g` 文本落地、
  BLOB 以文本字节落地、整值 float 与 int、int 与其十进制
  文本）且数值/字节相等，不算差异；带 `--schema-from` 的
  导出通常把它们按列亲和性还原，多为 `equal`。
- `missing_tables` / `extra_tables`、逐表 `missing/extra` 行、
  `col_mismatch`：真差异，逐表列出（仅表名与计数）。
- `shadow_tables_skipped`：FTS/rtree 影子表计数，duck 重建
  虚拟表本身、不重建影子，影子不参与逐格对比。
- `missing_schema_objects`：往返后缺失的 schema 对象
  （类型:名称）。已知形：view 与 trigger 目前不被导出选项
  派生携带，会在此列出——这是已知缺口计数，与逐格差异分开。
- `import_lines` 里的 `skipped <表>: <原因>`：import 跳过的
  表（不支持的虚拟表形等），原因只含 schema 信息。
- 行匹配：有主键的表按主键配对；无主键表按整行排序配对，
  插入/删除一行可能使后续配对错位而放大 `diff` 计数，
  此时以 `rows_missing/rows_extra` 为准、逐格数作上限读。

## 未覆盖

- FTS 真实语料命中同序（除非自带 `--fts-term` 抽查计数，
  仍不比顺序与 bm25 分数）。
- view/trigger 的语义等价（只计数缺失）。
- 性能与内存：本体差分只答内容等价，不答快慢。
