# models meta 对齐清单（2026-12-29 03:02，静态，未构建未差分）

Muse relay 104603 派的低内存静态小节：xai 清单入账后，
续下一未核 provider。按 `models-env-gap-inventory.md` 建议序
（deepseek → xai → meta → groq …）选 meta。基线
`cat-sla-kit-s144` 尖端 `f4f56d1a`，工作区仅未跟踪
`probe_models_anthropic.sla`。不编号、不计分，累计仍 400；
不重跑 oracle、不猜 16 名单、不续 import 点数。

## 静态事实（`models_meta_alignment.py` 实跑断言）

- **env 名分裂（meta 特有）**：`lib/provider_env.ml`
  known_env_names `meta -> [META_API_KEY]`，
  `lib/provider_meta.ml` env_var 同为 `META_API_KEY`；但快照
  env 字段是 `["META_MODEL_API_KEY"]`，`lib/cli.ml` auth 登录
  面也用 `META_MODEL_API_KEY`。`credential_env_names` 以
  known 名单覆盖 catalog 名单，故凭证路径有效名是
  `META_API_KEY`；models 列表到底由哪个名门控，静态不能定，
  红探针须两名都测（META_API_KEY 主测、META_MODEL_API_KEY
  对照），不预设。
- SLA 侧缺口确认：`cli.sla` `cl_models_run` 无 META_API_KEY /
  META_MODEL_API_KEY 任一 env 门、无硬编码 `meta/*` catalog
  行——置任一 env 时 SLA 侧现加 0 行（anthropic/openai 两门
  在位作对照断言）。
- 快照 meta 共 9 条，全部 decode-eligible
  （api 条目带 aisdk+opencodeai sdk 名）、无 speed 变体、
  无 `status=deprecated`；8 条 type=chat，1 条 type=image
  （muse-image-1.0）；muse-wonder-1.0 带 `status=beta`，
  与盘点表「9 / 8」一致。
- 按已追全的 oracle 过滤链（decode → prepare 丢 deprecated →
  available_models enabled chat，见
  `models_filter_chain_resolution.py`）对 bundled 快照复算，
  **预测** oracle-on-bundled = 8 行（beta 非 deprecated，
  muse-wonder-1.0 在预测内）：
  `meta/muse-ember-1.0`、`meta/muse-ember-1.1`、
  `meta/muse-spark-1.1`、`meta/muse-spark-1.2`、
  `meta/muse-spark-1.2-contributor`、`meta/muse-spark-1.3`、
  `meta/muse-spark-1.3-contributor`、`meta/muse-wonder-1.0`。
- 正式案尚无：`cli_harness_seg295.sla` 无 meta/META 字样；
  `oracle_cases.ml` 的 meta 只出现在无关案名
  ab7-upgrade-buildmeta 里。

## 判读表（内存达 4GB 门后红探针用）

预测只是探针靶子，不是名单：catalog populate 优先序
file > pending > cache > bundled，cache/file 目录可使 oracle
行数偏离 bundled 预测（anthropic 14v16 即前例）。不许凭本
清单直接硬编码落实现。

| 探针结果（隔离 home、分别置两 env 名前后 diff） | 判读 |
|---|---|
| A：置 META_API_KEY 恰多预测 8 行，置 META_MODEL_API_KEY 多 0 行 | 红成立（SLA 多 0 行）：开面，硬编码 8 行 + META_API_KEY env 门（空值算未置）+ 正式案 ab7-models-meta-env 两侧，差分 0 diff 后报审 |
| B：反之 META_MODEL_API_KEY 多行、META_API_KEY 多 0 行 | 门控名与 credential 路径不一致：以探针为准落门，env 名分裂另报 Muse 登记，不静默选边 |
| C：多 7 行、恰缺 muse-wonder-1.0 | beta 在过滤链外被滤：停报 Muse 查出处，不按 7 或 8 任一集合先落实现 |
| D：多行含 muse-image-1.0 或集合漂移（增删/改名） | 疑命中 cache/file catalog 或过滤链理解有误：先查出处、隔离 home 复跑，不报 PASS、不按该集合落实现 |
| E：两名都多 0 行 | 绿：env 不加行，本面不编号，换下一 provider（groq） |
| F：oracle 输出截断/非零退出 | 无判读资格，修探针重跑，不下结论 |

## 内存达门后第一批命令

1. 门检：MemAvailable ≥ 4GB 才跑（本清单落盘时约 0.52GB，未达门）。
2. 静态复核：`python3 sla/crates/cli/tests/models_meta_alignment.py`
   应出 ALIGNMENT OK；同跑 anthropic/openai/deepseek/xai/
   filter-chain 脚本防漂移。
3. 红探针：隔离 home 下 oracle 无 env 跑 `models` 存基线，
   分别置 `META_API_KEY=sk-test`、`META_MODEL_API_KEY=sk-test`
   各跑一轮，diff 存 workspace 按上表判读；SLA native 同 env
   跑作对照（预期多 0 行）。deepseek/xai 探针同批。
4. 判读 A/B 才开面落实现+正式案；其余分支照表走，不续 import 点数。

## 自检

`models_meta_alignment.py` 2026-12-29 03:02 实跑 ALIGNMENT OK
（静态）：快照 9 条、非 chat 1 条、deprecated 0 条、beta 1 条、
bundled 预测 8 行、impl 0 行、无 env 门、无正式案、
env 名分裂已登记待探针裁定。未构建、未差分、不报 PASS。
