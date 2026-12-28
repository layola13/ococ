# models oracle 14 对 16 差分判读表 + 达门后第一批命令（2026-12-29 01:00 checkpoint，静态）

Muse relay 104505 派：内存门下低内存静态小节。基线
`cat-sla-kit-s144` 尖端 `e3047644`。本清单不编号、不计分，
累计仍 400；未构建、未差分、不报 PASS、不猜名单——下表只用
已落仓材料：`models-anthropic-alignment.md`（16 条逐条表）、
`models-filter-chain-resolution.md`（过滤链裁定）、
`models_filter_chain_resolution.py`（静态复算）。

## 已知事实（静态，非差分结论）

- 实现 `d7e82331`：`ANTHROPIC_API_KEY` 非空时列 anthropic 16 条，
  与 bundled 快照 `lib/catalog_snapshot.ml` 的 16 个模型集合相等。
- 其中 `claude-opus-4-5`、`claude-opus-4-5-20251101` 在快照里
  status=deprecated；`Models_catalog.prepare` 无条件丢 deprecated，
  故 bundled 口径 oracle 应为 14 条，实现多恰此 2 条。
- 2026-12-28 上午红探针：oracle 无 key 59 行、置 key 75 行、
  anthropic/* 16 行——与 bundled 口径矛盾，静态裁定为当时命中
  cache/file catalog（populate 优先级 file > pending > cache >
  bundled > fetch），不是过滤链有例外。
- 对照组 openai：`omni-moderation-latest` 解码层丢弃，bundled
  口径 oracle 28 条 = 实现 28 条，预期 0 diff。
- 正式案两侧齐：`ab7-models-anthropic-env`（oracle_cases.ml
  setup+body、cli_harness_seg295.sla）、`ab7-models-openai-env`
  同法。两案均隔离 home 目录，oracle 侧预期走 bundled。

## 判读表（差分跑完后逐行对号，只许落一格）

判读对象是 `ab7-models-anthropic-env` 案块内的 anthropic/* 行集，
不是整份 oracle.txt（其他案也有 anthropic 行）；总行数
（59→75 之类）只作辅记，基线漂移时不单独作判据。

| # | oracle 案块结果 | 判读 | 处置 |
|---|---|---|---|
| A | anthropic 14 条，缺恰 deprecated 2 条，其余 14 条与实现逐条同序 | 静态裁定成立：bundled+prepare 口径，今早 16 行为 cache/file catalog | 实现删此 2 行，`models-anthropic-alignment.md` 记更正，重跑本案至 0 diff 后再报；不改期望凑绿 |
| B | anthropic 16 条，含 deprecated 2 条，与实现逐条相等 | 与 bundled 口径矛盾：harness 侧种了 cache/file catalog，或 populate 未走 bundled | 先查隔离 home/cwd/tmp 内 catalog 文件出处并记录，再决定实现去留；出处未明前不报 PASS、不宣称 bundled 口径通过 |
| C | anthropic 14 条，但缺的不是（或不全是）deprecated 2 条 | 静态链有未追到的过滤/解码分支 | 停：列对称差逐条报 Muse，不猜、不预改实现 |
| D | anthropic 条数非 14/16，或 16 条但集合与实现不等 | catalog 来源或实现名单已漂移 | 停：报实际条数与对称差，核快照/缓存版本后再定，不续点数 |
| E | oracle 或 SLA 侧构建/运行失败、输出截断、exit≠0 | 本轮无判读资格（oracle 截断史见台账） | 修 harness/内存后整案重跑；截断输出不作任何一格的证据 |
| F | anthropic 落 A/B，但 openai 对照案出现 omni 或非 28 条 | 过滤链裁定整体可疑（解码层结论动摇） | anthropic 处置暂停，两案对称差一起报 Muse 再定 |

## 内存达门后第一批命令（照序跑，任一步红即停）

门：`MemAvailable >= 4GB`。当前（2026-12-29 01:0x）约 0.55GB，
未达门，以下命令本轮未执行。

```sh
# 0. 门与基线
grep MemAvailable /proc/meminfo          # 须 >= 4194304 kB
cd ~/workspace/ococ-s144
git log --oneline -1                     # 须为 e3047644 或其后 checkpoint
git status --short                       # probe_models_anthropic.sla 未跟踪属已知，不入提交

# 1. 静态复算复核（低内存，先于任何构建）
python3 sla/crates/cli/tests/models_anthropic_alignment.py
python3 sla/crates/cli/tests/models_openai_alignment.py
python3 sla/crates/cli/tests/models_filter_chain_resolution.py
# 三脚本任一 assert 红 = 快照/实现已漂移，停，先报 Muse

# 2. 构建前核 runner 指向的 harness
grep -n "cli_harness" sla/crates/cli/tests/run_cli_diff.sh
# 注意：该脚本现指向 cli_harness.sla，而两正式案在
# cli_harness_seg295.sla；指向未对齐前不要整跑，先对齐或
# 按 seg295 载体等价构建，改动单独 checkpoint 说明。

# 3. oracle + SLA 两侧构建与运行（对齐后）
bash sla/crates/cli/tests/run_cli_diff.sh
# 构建/运行任一失败或截断 -> 判读表 E 格，整案重跑

# 4. 只抽两案案块判读，不看整份文件计数
#    从 .work-cli/oracle.txt 与 sla.txt 分别抽
#    ab7-models-anthropic-env、ab7-models-openai-env 案块，
#    案块内数 anthropic/*、openai/* 行并逐条 diff，
#    按上表 A-F 落格后报 Muse（条数+对称差+落格）。
```

## 红线

- 不在静态证据上预改实现（删 2 行须等 A 格实测）。
- 不改期望凑绿；B 格未查明 catalog 出处不报 PASS。
- 本清单与后续处置均不编号、不计分，累计仍 400。
