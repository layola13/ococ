# models deepseek 对齐清单（2026-12-29 02:00，静态，未构建未差分）

Muse relay 104540 派、104589 催的低内存静态小节：自选下一未核
provider 对齐清单 checkpoint。按 `models-env-gap-inventory.md` 建议序
（小面先行）选 deepseek。基线 `cat-sla-kit-s144` 尖端 `0108f6e9`，
工作区仅未跟踪 `probe_models_anthropic.sla`。不编号、不计分，
累计仍 400；不重跑 oracle、不猜 16 名单、不续 import 点数。

## 静态事实（`models_deepseek_alignment.py` 实跑断言）

- env 名单源一致：`lib/provider_env.ml` known_env_names
  `deepseek -> [DEEPSEEK_API_KEY]`，快照 env 字段同为
  `["DEEPSEEK_API_KEY"]`，单名无别名（不像 google/azure 各 3 名）。
- SLA 侧缺口确认：`cli.sla` `cl_models_run` 无 DEEPSEEK_API_KEY
  env 门、无硬编码 `deepseek/*` catalog 行——置该 env 时 SLA 侧
  现加 0 行（anthropic/openai 两门在位作对照断言）。
  注：`cli.sla` 里另有 provider 名表 `deepseek`/`DeepSeek` 与
  opencode free 行 `deepseek-v4.1-flash-free`，与本 env 面无关。
- 快照 deepseek 共 4 条，全部 chat、全部 decode-eligible
  （api 条目带 aisdk+opencodeai sdk 名）、全部 text 进出、
  无 speed 变体；其中 2 条 `status=deprecated`：
  `deepseek-v4-flash`、`deepseek-v4-flash-vision-exp`。
- 按已追全的 oracle 过滤链（decode → prepare 丢 deprecated →
  available_models enabled chat，见
  `models_filter_chain_resolution.py`）对 bundled 快照复算，
  **预测** oracle-on-bundled = 2 行：
  `deepseek/deepseek-flash`、`deepseek/deepseek-v4-pro`。
- 正式案尚无：`cli_harness_seg295.sla` 与 `oracle_cases.ml`
  均无 deepseek/DEEPSEEK 字样。

## 判读表（内存达 4GB 门后红探针用）

预测只是探针靶子，不是名单：catalog populate 优先序
file > pending > cache > bundled，cache/file 目录可使 oracle 行数
偏离 bundled 预测（anthropic 14v16 即前例）。不许凭本清单直接
硬编码落实现。

| 探针结果（隔离 home、置 DEEPSEEK_API_KEY 前后 diff） | 判读 |
|---|---|
| A：oracle 恰多预测 2 行 | 红成立（SLA 多 0 行）：开面，硬编码 2 行 + env 门（空值算未置）+ 正式案 ab7-models-deepseek-env 两侧，差分 0 diff 后报审 |
| B：oracle 多 4 行（含 deprecated 2 条） | 疑命中 cache/file catalog：先查出处、隔离 home 复跑，不报 PASS、不按 4 行落实现 |
| C：oracle 多行集合与预测漂移（增删/改名） | 停报 Muse，名单存 workspace 再议，不猜 |
| D：oracle 多 0 行 | 绿：env 不加行，本面不编号，换下一 provider（xai） |
| E：oracle 输出截断/非零退出 | 无判读资格，修探针重跑，不下结论 |

## 内存达门后第一批命令

1. 门检：MemAvailable ≥ 4GB 才跑（本清单落盘时约 1.5GB，未达门）。
2. 静态复核：`python3 sla/crates/cli/tests/models_deepseek_alignment.py`
   应出 ALIGNMENT OK；同跑 anthropic/openai/filter-chain 三脚本防漂移。
3. 红探针：隔离 home 下 oracle 无 env 跑 `models` 存基线，置
   `DEEPSEEK_API_KEY=sk-test` 再跑，diff 存 workspace 按上表判读；
   SLA native 同 env 跑作对照（预期多 0 行）。
4. 判读 A 才开面落实现+正式案；其余分支照表走，不续 import 点数。

## 自检

`models_deepseek_alignment.py` 2026-12-29 02:0x 实跑 ALIGNMENT OK
（静态）：快照 4 条、deprecated 2 条、bundled 预测 2 行、impl 0 行、
无 env 门、无正式案。未构建、未差分、不报 PASS。
