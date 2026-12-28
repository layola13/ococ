# models 过滤链静态裁定（2026-12-28 22:1x checkpoint，未构建未差分）

Muse relay 104098 派：不等内存门，静态 checkpoint 小节 22:30 前报号。
前两节已落：anthropic 对齐 `8f095e97`、openai 对齐 `9a561aa1`。
本节裁定那两节留下的两个未定 delta，纯源码静态追链 + 快照复算，
不编号、不计分，累计仍 400；不报 PASS。

校验脚本：`models_filter_chain_resolution.py`（同目录），实跑
`RESOLUTION OK`。

## oracle `models` 全链（源码追踪）

1. `load_context`：`load_catalog` 取 raw catalog，populate 优先级
   file > pending > cache > bundled > fetch（`lib/catalog_fetch.ml`）。
2. 解码 `decode_source_model`（`lib/models_catalog.ml`）：chat 模型
   若所有 api 条目都无 eligible 路由（`decode_route` 的
   `package_of` 全为 None，即 sdk 里既无 opencodeai 也无 aisdk），
   解码为 None，根本不进 catalog。
3. `Models_catalog.prepare`：丢 `status=deprecated` 与非文本 chat。
4. `apply_config` → discover → finalize（`Free_models.prepare`
   只动 opencode provider）。
5. models 命令（`lib/cli.ml`）：`Free_models.available_catalog`
   （provider_available 查 env 凭证）|> `available_models`
   （enabled && type=chat && speed_offered），sort_uniq +
   configured_models。

## 裁定一：openai omni-moderation-latest —— 解码层丢弃，实现无缺行

omni 唯一 api 条目是 `moderations` 且 `sdk={}`，`package_of=None`，
不 eligible，解码层即丢弃，早于 prepare。`9a561aa1` 的
prepare+available 复算 29 条因此多算恰这一条；bundled 口径
oracle = 28 条，与实现 `69520be7` 逐条相等。omni 未定项关闭，
差分时只作复核，不预备补行。

## 裁定二：anthropic deprecated 2 条 —— bundled 口径 oracle 应为 14 条

`claude-opus-4-5`、`claude-opus-4-5-20251101` 在 bundled 快照里
status=deprecated，prepare 无条件丢弃；bundled 口径 oracle =
14 条，实现 `d7e82331` 列 16 条，多恰此 2 条。今早红探针
59→75、anthropic/* 16 行与 bundled 口径矛盾，只能是探针当时
命中了 cache/file catalog（其中此 2 条未标 deprecated 或另有行），
不是过滤链有例外。正式案 `ab7-models-anthropic-env` 用隔离
home 目录，oracle 侧预期走 bundled，差分大概率现 2 行 diff。

处置：不在静态证据上预改实现。内存达门差分时以 oracle 输出
裁定——若 14 条，实现删此 2 行并在本文件记更正；若仍 16 条，
查 harness 是否种了 catalog cache 并记出处。不许改期望凑绿。

## 差分预备更新（内存达门后）

1. 跑 `ab7-models-openai-env`：预期 0 diff（omni 不出现）。
2. 跑 `ab7-models-anthropic-env`：重点核 deprecated 2 条，
   按上处置。
