# models openai 28 条对齐清单（2026-12-28 22:05 checkpoint，静态，未构建未差分）

Muse relay 104059 派：anthropic 16 条对齐（`8f095e97`）之后同法做
openai 28 条。实现 `69520be7`（`cl_models_openai_catalog`）。
本清单不编号、不计分，累计仍 400；不报 PASS，差分待内存达
4GB 门后跑 `ab7-models-openai-env`。

校验脚本：`models_openai_alignment.py`（同目录，纯静态，不构建、
不跑 oracle）。

## 对齐结果（脚本实测）

- SLA 实现硬编码 28 条，字典序、无重复，全部在 bundled catalog
  快照 `lib/catalog_snapshot.ml` 的 openai 75 个模型内。
- 按 oracle 过滤链静态复算：`Models_catalog.prepare` 丢
  deprecated 与非文本 chat，`available_models` 留 enabled chat，
  快照过链后剩 **29 条**；实现恰为该集合减
  `omni-moderation-latest` 一条（limit.context=0、
  recommended_api=moderations），无其他多缺。
- **omni 一条未定**：静态链上它应出现，实现未列。oracle 是否
  在别处（解析层 enabled、context=0）把它滤掉，静态未证；
  差分时以 oracle 输出裁定——oracle 列则实现补行，oracle 不列
  则在此记过滤出处。不许改期望凑绿。

| # | 行 |
|---|---|
| 1 | openai/chat-latest |
| 2 | openai/gpt-5-search-api |
| 3 | openai/gpt-5.2 |
| 4 | openai/gpt-5.2-pro |
| 5 | openai/gpt-5.4 |
| 6 | openai/gpt-5.4-mini |
| 7 | openai/gpt-5.4-pro |
| 8 | openai/gpt-5.5 |
| 9 | openai/gpt-5.5-pro |
| 10 | openai/gpt-5.6 |
| 11 | openai/gpt-5.6-cyber |
| 12 | openai/gpt-5.6-luna |
| 13 | openai/gpt-5.6-sol |
| 14 | openai/gpt-5.6-terra |
| 15 | openai/gpt-6-astra |
| 16 | openai/gpt-6-astra-healthcare |
| 17 | openai/gpt-6-cyber |
| 18 | openai/gpt-6-luna |
| 19 | openai/gpt-6-sol |
| 20 | openai/gpt-6.1-sol |
| 21 | openai/gpt-6.1-sol-healthcare |
| 22 | openai/gpt-6.1-terra |
| 23 | openai/gpt-6.2-astra |
| 24 | openai/gpt-6.2-astra-healthcare |
| 25 | openai/gpt-6.2-sol |
| 26 | openai/gpt-6.2-sol-healthcare |
| 27 | openai/gpt-6.3-astra |
| 28 | openai/gpt-audio-1.5 |
| ? | openai/omni-moderation-latest（过滤链内、实现未列，待差分裁定） |

## 顺带修：oracle body 缺失（红证后补）

`ab7-models-openai-env` 此前只有 oracle setup、无 body
（`oracle_cases.ml` 中仅 1 处，anthropic 案为 setup+body 2 处），
即该案 oracle 侧从未真正跑过。本 checkpoint 按 anthropic 案
同形补 body（`Cli.run ["models"]`）；补前脚本断言红、补后绿。

## env 门与正式案（脚本实测在位）

- `cl_models_run` 读 `OPENAI_API_KEY`，`cl_len(key) > 0` 才列
  catalog（空值算未置）。
- 正式案 `ab7-models-openai-env` 两侧齐：SLA harness
  `cli_harness_seg295.sla` h_seg_544，oracle setup + body，
  同 env 同 argv（`models`）。

## 附记：anthropic deprecated 口径待差分复核

同一过滤链（prepare 丢 deprecated）静态复算 anthropic 应为
14 条，与今早 oracle 红探针实测 16 行（含 2 条 deprecated）
矛盾；`8f095e97` 清单按探针记。两案差分时一并以 oracle
输出裁定，不预设。

## 差分预备（内存达门后照此跑）

1. 构建 seg295 harness + oracle，跑 `ab7-models-openai-env` 与
   `ab7-models-anthropic-env` 单案，逐行 0 diff 为门。
2. openai 重点核 omni-moderation-latest 有无；anthropic 重点核
   deprecated 2 条有无。任一与实现不符，以 oracle 为准改实现
   并在对应清单记更正。
