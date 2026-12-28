# models-env-gap-inventory（2026-12-28 晚，静态盘点，未构建未差分）

Muse relay 103490 派的小节。基线：`cat-sla-kit-s144` 尖端 `69520be7`，
工作区仅未跟踪 `probe_models_anthropic.sla`。本盘点不编号、不计分，
累计仍 400；两面已落盘待差分状态不变。

## 已实现（cli.sla `cl_models_run`，空值算未置）

- anthropic：`ANTHROPIC_API_KEY` → 硬编码 16 条（`d7e82331`，S395）
- openai：`OPENAI_API_KEY` → 硬编码 28 条（`69520be7`）
- opencode free：无条件硬编码 12 条（不是 env 面）
- config provider 路径：`cl_models_provider_entry` 只对 openai 特判
  catalog，其余 provider 只列 config 里写明的 models——anthropic 等
  config 路径同样未核，是 env 面之外的另一条缺口线。

## 未核面（provider_env.ml known_env_names 共 24 家，未核 22 家）

快照列 = catalog_snapshot 里该 provider 的模型总数 / chat-enabled 数，
只是上限：oracle `models` 还过 `Free_models.available_catalog` +
`Models_catalog.available_models`（enabled chat、speed、prefer-free
过滤），确切行数必须逐家跑 oracle 红探针，不许拿快照数猜名单
（openai 快照 chat-enabled 48，实际 oracle 面是 28，就是证据）。

| provider | env 名 | 快照/ chat |
|---|---|---|
| opencode | OPENCODE_API_KEY | 188 / 154 |
| google | GOOGLE_API_KEY, GOOGLE_GENERATIVE_AI_API_KEY, GEMINI_API_KEY | 54 / 24 |
| google-vertex | GOOGLE_VERTEX_API_KEY | 72 / 50 |
| github-copilot | COPILOT_GITHUB_TOKEN | 33 / 33 |
| azure | AZURE_API_KEY, AZURE_COGNITIVE_SERVICES_API_KEY, AZURE_OPENAI_API_KEY | 105 / 87 |
| amazon-bedrock | AWS_BEARER_TOKEN_BEDROCK | 252 / 220 |
| cloudflare-ai-gateway | CLOUDFLARE_API_TOKEN, CF_AIG_TOKEN | 213 / 88 |
| alibaba | DASHSCOPE_API_KEY, ALIBABA_API_KEY | 104 / 58 |
| openrouter | OPENROUTER_API_KEY | 624 / 352 |
| groq | GROQ_API_KEY | 13 / 9 |
| mistral | MISTRAL_API_KEY | 34 / 25 |
| xai | XAI_API_KEY | 15 / 7 |
| meta | META_API_KEY | 9 / 8 |
| deepseek | DEEPSEEK_API_KEY | 4 / 4 |
| bifrost | BIFROST_API_KEY | 快照无此 provider |
| kong | KONG_API_KEY | 快照无此 provider |
| litellm | LITELLM_API_KEY, LITELLM_PROXY_API_KEY | 快照无此 provider |
| portkey | PORTKEY_API_KEY | 快照无此 provider |
| databricks | DATABRICKS_TOKEN | 68 / 62 |
| neon | NEON_AI_GATEWAY_TOKEN | 60 / 57 |
| cloudflare-workers-ai | CLOUDFLARE_API_KEY, CLOUDFLARE_WORKERS_AI_TOKEN, CLOUDFLARE_API_TOKEN | 41 / 20 |
| snowflake-cortex | SNOWFLAKE_CORTEX_TOKEN, SNOWFLAKE_CORTEX_PAT | 25 / 25 |

注意 env 名以 known_env_names 为准，与快照自带 env 字段有出入
（如 meta 快照写 META_MODEL_API_KEY、google-vertex 快照写
GOOGLE_VERTEX_PROJECT 等设置项）；探针用 known_env_names 的名字，
别名逐个探（google/azure/cloudflare-workers-ai 各 3 个）。

## 红探针骨架（内存达门后逐家跑，先红才开面）

每家一探针：oracle 无 env 跑 `models` 基线，置该 env（任一非空值）
再跑，diff 只应多出该 provider 的行；SLA 侧同 env 跑 native，
与 oracle 不符即红、开面落硬编码 catalog + 正式案。
建议序（小面先行、名单短好核）：deepseek → xai → meta → groq →
mistral → google → 其余；bifrost/kong/litellm/portkey 快照无
provider，预期绿（env 不加行），探一确认即可、不编号；
opencode（OPENCODE_API_KEY）单独探，可能牵动 free/paid 过滤。

## 自检

`models_env_gap_inventory.py`（同目录）静态复算上表并断言：
known 24 家、cli.sla env 键恰 [ANTHROPIC, OPENAI]、
硬编码行数 anthropic 16 / openai 28 / opencode 12、未核 22 家。
2026-12-28 晚实跑 SELF-CHECK OK。脚本与本文件已放进 sla/crates/cli/tests/ 待提交，
提交推送后报 Muse 号（本盘点尚未提交、未推送）。
