# occx 侧插件规格:获取 openairouter 全部 relay

状态:规格文档。**本规格由大雄在 occx 仓实现;lion 不接 occx 代码**,
只保证 router 侧按本协议供数。openairouter 是独立插件,代码可复用;
occx 侧插件同样独立,不进 occx 核心。

## 目的

occx(codex 复刻,Responses-only)通过一个 model_provider 接入
openairouter:router 剥 occx 提示词/工具、注入 opencode 提示词/工具,
发往 cxu relay 分组或 opencode free 模型;工具 1:1 语义映射见
`TOOL-MAPPING.md`。occx 侧插件的职责只有三件:**发现**(拿到全部
relay 与模型)、**配置**(生成/还原 `config.toml`)、**健康检查**。
推理流量本身走 Responses 协议,occx 核心不改。

## 连接参数

- router 默认监听 loopback:`http://127.0.0.1:<port>/v1`
  (端口由 router 配置决定,插件从 router 的发现文件或用户输入取得,
  不写死猜测;见 README 的 `config` 子命令输出)。
- 鉴权:`experimental_bearer_token` 传 router 本地 token;
  `requires_openai_auth = false`(不走 OpenAI 登录)。
- token 只存 occx 配置/环境,不进日志、不回显全量(掩码显示)。

## 发现协议:GET /v1/relays

请求:`GET /v1/relays`,头 `Authorization: Bearer <token>`。

响应 `200 application/json`:

```json
{
  "relays": [
    {
      "provider": "myrelay",
      "group": "default",
      "protocol": "openai-response",
      "models": [
        {
          "id": "some-model",
          "contextWindow": 200000,
          "maxOutputTokens": 64000,
          "maxMessageTokens": 200000
        }
      ]
    }
  ],
  "free": [
    {
      "id": "iceman",
      "contextWindow": 200000,
      "maxOutputTokens": 64000,
      "maxMessageTokens": 200000
    }
  ]
}
```

字段约定:

- `relays[]`:cxu 全部已启用分组,一组一条;`provider`/`group` 为 cxu
  原名(不改写、不转义丢失);`protocol` 为 cxu 分组协议枚举
  (`openai-response` / `openai` / `anthropic` / `gemini` /
  `mistral` / `cohere`),仅供 occx 展示,occx 侧永远说 Responses。
- `models[].id`:上游模型原名,绝不限制、绝不写死白名单;
  拉到列表不保证上游有渠道,上游错误原样透传。
- **元数据必须为正数**:`contextWindow`、`maxOutputTokens`、
  `maxMessageTokens` 三者恒 > 0。router 拿不到真值时给保守正数默认值
  并在同级加 `"metadataEstimated": true`;**绝不发 0**——0 会让 occx
  侧目录校验拒绝模型(agy maxMessageTokens=0 事故同类,不重犯)。
- `free[]`:opencode free 模型清单,形状同 `models[]`。
- 分组无模型时 `models: []` 照发,不删分组;occx 插件展示为空组。
- 响应可带 `"generatedAt"`(ISO 时间)与 `"routerVersion"`,occx 忽略未知字段。

## 模型目录:GET /v1/models

OpenAI 兼容形状,供 occx 模型选择器与目录校验:

```json
{
  "object": "list",
  "data": [
    {
      "id": "relay:myrelay/default/some-model",
      "object": "model",
      "owned_by": "openairouter",
      "contextWindow": 200000,
      "maxOutputTokens": 64000,
      "maxMessageTokens": 200000
    },
    {
      "id": "free:iceman",
      "object": "model",
      "owned_by": "openairouter",
      "contextWindow": 200000,
      "maxOutputTokens": 64000,
      "maxMessageTokens": 200000
    }
  ]
}
```

- `id` 即 occx 侧要选的模型名(命名见下节);元数据正数规则同上。
- `/v1/models` 与 `/v1/relays` 必须同源一致:models 里每个
  `relay:` id 都能在 relays 里找到对应 provider/group/model。

## 模型命名

- relay 模型:`relay:<provider>/<group>/<model>`
  (model 本身可含 `/`,解析时只切前两个分隔段:
  provider、group,其余整体为 model)。
- free 模型:`free:<model>`。
- 名字不做大小写折叠、不做别名映射;router 按名精确路由,
  找不到返回错误形状(见下),不静默改投默认模型。

## config.toml 生成

插件 `on` 时在 occx `config.toml` 写入(或更新)一个 provider 段
并把当前模型切到所选 router 模型;示例:

```toml
model = "relay:myrelay/default/some-model"
model_provider = "openairouter"

[model_providers.openairouter]
name = "openairouter"
base_url = "http://127.0.0.1:<port>/v1"
experimental_bearer_token = "<router-local-token>"
requires_openai_auth = false
wire_api = "responses"
```

- 只动 `model`、`model_provider` 两键与
  `[model_providers.openairouter]` 一段;用户其他配置原样保留。
- `wire_api = "responses"`:occx 只说 Responses,协议翻译全在 router/cxu。

## on/off 字节还原

- `on` 前:把 `config.toml` 原始字节备份到同目录
  `config.toml.openairouter.bak`(已存在备份时不覆盖,先提示)。
- `off`:用备份**字节级还原** `config.toml`(不是重新序列化),
  还原后删除备份;无备份时只删 router 段与两键并明示为非字节还原。
- 还原后 occx 恢复原版启动方式:不留 alias、env 注入或残留段
  (cxu-relay off 残留事故同类,不重犯)。
- on/off 幂等:重复 on 不叠段,重复 off 不报错、不动文件。
- router 升级/重启后端口或 token 变化:插件重跑发现并更新段内
  `base_url`/token,不要求用户手改;旧 router 进程不得继续供旧目录
  (router 侧以二进制戳自检重启,见 README)。

## 健康检查

- `GET /v1/health` → `200 {"status":"ok","routerVersion":"…","relays":<分组数>,"free":<free模型数>}`。
- 插件在 `on`、切换模型前做一次 health + relays 拉取;
  失败时不写配置,报错列明:连不上(端口/进程)、401(token 不符)、
  目录为空(无启用分组且无 free)。
- 推理中 router 断开:occx 按原版网络错误呈现,插件不吞错误、
  不自动改投其他 provider。

## 错误形状

所有非 2xx 响应统一 OpenAI 风格:

```json
{
  "error": {
    "message": "model not found: relay:myrelay/default/nope",
    "type": "invalid_request_error",
    "code": "model_not_found",
    "param": "model"
  }
}
```

- `401` token 缺失/不符:`code: "invalid_token"`。
- `404` 模型名不存在:`code: "model_not_found"`,message 含原名。
- `502` 上游 relay/free 失败:message **原样透传上游错误文本**
  (含状态码),`code: "upstream_error"`;不改写、不掩盖。
- `503` router 未就绪(目录未加载):`code: "router_not_ready"`,
  插件应稍后重试发现,不写空配置。
- 流式中途错误:以 Responses `error` 事件发出,形状同上。

## 责任边界

- lion/router 侧:发现协议供数、正数元数据、协议翻译、工具映射、
  free 渠道 sqrequest、token 校验、loopback 监听。
- 大雄/occx 侧:本插件的发现客户端、config.toml on/off 字节还原、
  模型选择 UI、健康检查呈现。lion 不接 occx 代码,只对协议负责;
  协议变更先改本文档再改两边实现。
