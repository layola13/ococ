# models anthropic 16 条对齐清单（2026-12-28 22:00 checkpoint，静态，未构建未差分）

Muse relay 104059 派：内存门只挡构建/差分，先落 anthropic 16 条
对齐清单 checkpoint（openai 28 条随后）。基线 `cat-sla-kit-s144`
尖端 `29d6f765`（远端 ls-remote 核一致）；实现 `d7e82331`
（AB7-S395）。本清单不编号、不计分，累计仍 400；不报 PASS，
差分待内存达 4GB 门后跑 `ab7-models-anthropic-env`。

校验脚本：`models_anthropic_alignment.py`（同目录，纯静态，
不构建、不跑 oracle），实跑输出 `ALIGNMENT OK`。

## 对齐结果（脚本实测）

- SLA 实现 `cl_models_anthropic_catalog`（cli.sla）硬编码 16 条，
  与 bundled catalog 快照 `lib/catalog_snapshot.ml` 里 anthropic
  的 16 个模型**集合完全相等**，无多无缺；实现内已按字典序、
  无重复（`cl_models_run` 末尾还有 insertion sort + dedup）。
- 16 条全为 chat / enabled；其中 `claude-opus-4-5`、
  `claude-opus-4-5-20251101` 在快照里 status=deprecated，
  实现照样列入——与今早 oracle 红探针实测一致（置
  `ANTHROPIC_API_KEY` 时 oracle `models` 59→75 行，
  anthropic/* 恰 16 行，含此 2 条），故不按 deprecated 过滤。
  差分时以 oracle 输出为准复核这一条。

| # | 行 | 快照 status |
|---|---|---|
| 1 | anthropic/claude-fable-5 | - |
| 2 | anthropic/claude-fable-5-1 | - |
| 3 | anthropic/claude-fable-5-2 | - |
| 4 | anthropic/claude-haiku-4-5 | - |
| 5 | anthropic/claude-haiku-4-5-20251001 | - |
| 6 | anthropic/claude-haiku-5-5 | - |
| 7 | anthropic/claude-opus-4-5 | deprecated |
| 8 | anthropic/claude-opus-4-5-20251101 | deprecated |
| 9 | anthropic/claude-opus-4-6 | - |
| 10 | anthropic/claude-opus-4-7 | - |
| 11 | anthropic/claude-opus-4-8 | - |
| 12 | anthropic/claude-opus-5 | - |
| 13 | anthropic/claude-opus-5-5 | - |
| 14 | anthropic/claude-sonnet-4-6 | - |
| 15 | anthropic/claude-sonnet-5 | - |
| 16 | anthropic/claude-sonnet-5-5 | - |

## env 门与正式案（脚本实测在位）

- `cl_models_run` 读 `ANTHROPIC_API_KEY`，`cl_len(key) > 0`
  才列 catalog（空值算未置，与 provider_env.ml lookup 一致）。
- 正式案 `ab7-models-anthropic-env` 两侧齐：SLA harness
  `cli_harness_seg295.sla` h_seg_543（env
  `ANTHROPIC_API_KEY=sk-ant-test`，argv `opencode models`）；
  oracle `oracle_cases.ml` setup + body 各一处，同 env 同 argv。

## 差分预备（内存达门后照此跑）

1. 构建 seg295 harness + oracle，跑 `ab7-models-anthropic-env`
   单案，逐行 0 diff 为门；预期 oracle 75 行、anthropic/* 16 行
   且与上表逐条同序（排序后）。
2. 若 deprecated 2 条在 oracle 侧被过滤（与今早探针矛盾），
   以 oracle 为准改实现并在此清单记更正，不许改期望凑绿。
3. 随后同法做 openai 28 条对齐清单（`69520be7`）。
