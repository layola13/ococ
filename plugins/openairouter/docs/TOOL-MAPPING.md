# openairouter 工具 1:1 语义映射表

状态:规格文档(实现前定版)。工具必须 1:1 语义映射、不能漏、不能偷工减料;
无对应者必须给出合成方案,合成不了的明列残留并返回结构化错误,绝不静默丢弃、
绝不用假实现冒充。

## 架构与方向

- occx(codex 复刻,Responses-only)把请求发给 router 的 Responses 端点
  (`base_url` + `experimental_bearer_token` + `requires_openai_auth=false`)。
- router 剥掉 occx 的 developer message instructions 与 occx 工具清单,
  注入 opencode 系统提示词与 opencode 工具清单,发往 cxu relay 分组
  (经 cxu 网关协议翻译)或 opencode free 模型(经 sqrequest)。
- 上游模型发出的是 **opencode 工具调用**;router 按本表翻译成 occx 工具调用
  (`function_call` / `custom_tool_call`)回给 occx,**在 occx 内执行**
  (occx 的审批与沙箱说了算),结果以 `function_call_output` /
  `custom_tool_call_output` 回到 router,再翻译成 opencode 工具结果进下一轮上游请求。
- occx 独有能力(goals、multi_agent 全量、permissions 等)以**桥接工具**
  `occx_<namespace>_<leaf>` 追加注入上游工具清单,模型可达、occx 执行;
  桥接工具描述只进工具清单,不改写 opencode 系统提示词正文。
- **free 渠道例外**:opencode free 网关按提示词形状判定,free 模型绝不能换
  系统提示词/工具描述。因此 `free:` 模型只注入与 opencode 完全一致的工具集,
  不注入桥接工具;occx 独有能力在 free 渠道仅能经 opencode 等价工具到达
  (如 subagent→spawn_agent、todowrite→update_plan),纯桥接行在 free 渠道为残留,
  模型调用不到、不会被伪造。relay 渠道注入桥接工具。
- router 持有会话状态机:call_id 映射表、shell session↔occx session_id、
  子代理 id、plan/todo priority、cwd、异步提问待答表、tool_search 目录。
  状态机只做翻译与登记,不执行文件/命令类动作(宿主类工具除外,见 A3)。

## 通用约定(每行引用代码)

错误转换:
- `E1` occx 执行错误:occx 原始错误文本原样进 opencode 工具结果(is_error),
  不改写、不吞;审批拒绝同样原样,模型据此改道。
- `E2` router 状态机错误:结构化文本 `openairouter: <原因>`,与工具结果同通道回模型。
- `E3` 宿主/残留错误:结构化 `unsupported`/`unavailable` 文本,列明缺什么
  (未配搜索后端、无 opencode serve、无生图渠道),不伪造成功。

流式/并行:
- `S1` 普通 function_call:上游工具调用增量翻译为 Responses
  `response.output_item.added` + `response.function_call_arguments.delta/done`;
  并行多调用保序、call_id 一一映射,结果按 call_id 配对回填,互不串话。
- `S2` custom freeform(apply_patch / code-mode exec):`custom_tool_call`
  + `response.custom_tool_call_input.delta/done`,输入原文增量透传不重排。

审批/沙箱归属:
- `A1` occx:执行在 occx,occx 审批策略与沙箱裁决;router 合成的 exec/apply_patch
  必须带 `justification` 注明原 opencode 工具与目标,不绕过审批、不预批。
- `A2` router 状态:无外部执行,无审批;涉及用户输入的走 occx 提问 UI。
- `A3` router 宿主:router 作为 opencode 宿主执行(web/生图/分类/转发),
  不经 occx 沙箱;安全边界见 README(loopback、token、SSRF、key 不落盘)。

类别:直=两边等价直译;桥=桥接工具注入上游、occx 执行;合=router 状态机或
exec/apply_patch 合成;宿=router 宿主执行;残=残留(结构化 unsupported)。

## 表一:occx → opencode(模型如何到达每个 occx 工具,共 59 行)

| # | 工具 | 类别 | 参数转换 | 结果转换 | 错误/流式/审批 | 合成方案/残留 |
|---|---|---|---|---|---|---|
| 1 | `exec_command` | 直→shell | cmd→command; workdir→workdir; yield_time_ms→timeout(向上取整秒,下限1); tty=true→shell background+router PTY会话表; shell/login/environment_id 无 opencode 对应→桥接参数透传(见下) | output→stdout+stderr合并文本; session_id→router 会话表登记为 shell 后台 id; exit_code 非0不算工具错误,原样进结果尾注 | E1/S1/A1 | tty/login/environment_id/sandbox_permissions/additional_permissions/justification/prefix_rule 经桥接变体 occx_exec_command 全量暴露;纯 shell 路径丢弃这些字段并在结果尾注声明,不静默吞 |
| 2 | `write_stdin` | 合(状态机) | session_id→router 会话表查 occx session; chars→stdin 写入; yield_time_ms→轮询等待 | output 增量→wait 结果; 进程退出→exit_code 进尾注 | E1/S1/A1 | opencode 无 stdin 工具:模型经 shell(background)+wait/cancel 间接驱动;交互式输入经桥接 occx_write_stdin 暴露 |
| 3 | `apply_patch (custom)` | 直→patch/edit/write | freeform 输入 *** Begin Patch…*** End Patch; router 解析 Add/Update/Delete/Move File 段 | 成功→受影响文件清单; 失败→occx 原始报错文本 | E1/S2/A1 | patch(patchText) 格式转换见反向表;edit/write 合成为 Update/Add 段 |
| 4 | `message_user.request_user_input` | 直→question | questions[{id,header,question,options[{label,description}],isOther,isSecret}]→question.questions[] 同构;isSecret→router 掩码登记 | answers{id:[label]}→question 结果数组;自由文本进 custom 字段 | E2/S1/A2 | isSecret 答案不进日志/不回显,仅透传模型上下文 |
| 5 | `view_image` | 合(exec+附件) | path→exec 读取并校验为图片; detail(low/high/original)→附件 detail 字段 | 图片以 input_image 附件回模型;非图片→错误文本 | E1/S1/A1 | opencode 无 view_image:桥接 occx_view_image 注入;或 read 读到图片时 router 自动转附件(与 opencode read 图片行为一致) |
| 6 | `multi_agent_v1.spawn_agent` | 桥 | agent_type/message/items/fork_context/model/reasoning_effort/service_tier 全量透传;items 中的图片/文本附件原样 | agent_id+nickname→桥接结果;同时登记 router 子代理表供 subagent 合成复用 | E1/S1/A1 | opencode subagent 只是其同步子集(见反向表);完整语义靠桥接工具 |
| 7 | `multi_agent_v1.send_input` | 桥 | target/message/items/interrupt 全量透传 | submission_id 原样 | E1/S1/A1 | opencode 无对应;桥接注入 |
| 8 | `multi_agent_v1.resume_agent` | 桥 | id 全量透传 | status 原样 | E1/S1/A1 | 同上 |
| 9 | `multi_agent_v1.wait_agent` | 桥/合 | targets[]/timeout_ms 全量;subagent 合成时 router 自动发出 | status{completed/errored/not_found}→subagent 结果文本;超时→仍在运行声明 | E1/S1/A1 | wait(opencode) 按 id 命名空间分发到此处或 write_stdin 轮询 |
| 10 | `multi_agent_v1.close_agent` | 桥/合 | target 全量;cancel(ids) 合成时 router 自动发出 | previous_status 原样 | E1/S1/A1 | cancel 的子代理 id 走此处 |
| 11 | `goals.get_goal` | 桥 | 无参 | goal{objective,status,token_budget,tokens_used,time_used_seconds} 原样 | E2/S1/A2 | opencode 无 goal 概念;桥接注入,执行在 occx,router 只镜像状态供 todowrite 互转 |
| 12 | `goals.create_goal` | 桥 | objective/token_budget 全量 | 新建 goal 原样;已有未完成 goal→occx 错误原样 | E1/S1/A2 | 同上 |
| 13 | `goals.update_goal` | 桥 | status(complete/blocked) 全量 | 更新后 goal 原样 | E1/S1/A2 | 同上;complete 需 occx 侧审计语义不由 router 代判 |
| 14 | `web_search (hosted)` | 宿/桥 | query 类参数按 hosted 形状;router 转 opencode websearch 语义 | 搜索结果文本+引用 URL 列表 | E3/S1/A3 | hosted 工具 occx 本地不执行:router 作为 opencode 宿主执行 websearch;无搜索后端配置时结构化错误,不伪造结果 |
| 15 | `update_plan` | 直→todowrite | plan[{step,status}]+explanation→todos[{content,status,priority}] 互转;explanation 进结果头注 | Plan updated→todowrite 成功文本 | E2/S1/A2 | priority 无 occx 对应:router 状态机保存并在反向转换时恢复;status 枚举 pending/in_progress/completed 两边同名直通 |
| 16 | `permissions.request_permissions` | 桥 | permissions{network,file_system}+reason 全量 | granted 权限集原样;拒绝→occx 拒绝文本 | E1/S1/A1 | opencode 权限是宿主配置非工具;桥接注入,审批归 occx 用户 |
| 17 | `list_mcp_resources` | 直→opencode_list_mcp_resources | server/cursor→同名;namespace 工具展平名 opencode_list_mcp_resources | resources[]+next_cursor 原样;server 字段逐项保留 | E1/S1/A1 | 两边同名同义,仅命名空间展平差异 |
| 18 | `list_mcp_resource_templates` | 桥 | server/cursor 全量 | resourceTemplates[] 原样 | E1/S1/A1 | opencode namespace 无 templates 工具;桥接注入 |
| 19 | `read_mcp_resource` | 直→opencode_read_mcp_resource | server/uri→同名 | contents[](text/blob) 原样;blob 以附件/截断声明回模型 | E1/S1/A1 | 同 list_mcp_resources |
| 20 | `mcp__<server>.<tool>` | 直→MCP 动态工具 | 参数 JSON 原样透传;工具名 server/tool 双向登记映射表防重名 | MCP content[] 原样;isError→E1 | E1/S1/A1 | opencode 侧 MCP 工具命名与 occx mcp__ 前缀互转;schema 以 occx 宣告为准注入上游,不改写 |
| 21 | `tool_search` | 合(状态机) | query/limit→router 在已注入工具目录(核心+namespace+browser+桥接+MCP)内检索 | 命中工具名+描述;deferred 工具命中后下一轮注入完整 schema | E2/S1/A2 | opencode 无 tool_search:router 状态机实现;未命中返回空清单不报错 |
| 22 | `collaboration.spawn_agent (v2)` | 桥 | task_name/message/agent_type/model/reasoning_effort/fork_turns 全量 | agent 路径/状态原样;登记子代理表 | E1/S1/A1 | v2 与 v1 并存时以 occx 宣告的版本为准注入,不双注入同名 |
| 23 | `collaboration.send_message (v2)` | 桥 | target/message 全量 | 投递确认原样 | E1/S1/A1 | opencode 无对应 |
| 24 | `collaboration.followup_task (v2)` | 桥 | target/message 全量 | 投递确认原样 | E1/S1/A1 | 同上 |
| 25 | `collaboration.wait_agent (v2)` | 桥 | timeout_ms 全量 | 等待结果/超时声明原样 | E1/S1/A1 | 同上 |
| 26 | `collaboration.list_agents (v2)` | 桥 | path_prefix 可选全量 | agents[] 状态清单原样 | E1/S1/A1 | 同上 |
| 27 | `collaboration.interrupt_agent (v2)` | 桥/合 | target 全量;cancel 合成可走此处 | previous_status 原样 | E1/S1/A1 | cancel 优先 v1 close 或 v2 interrupt,按 occx 宣告版本 |
| 28 | `shell_command` | 直→shell | command/workdir/timeout_ms→shell 同名字段(timeout_ms→timeout 秒);login/sandbox_permissions/justification/prefix_rule 桥接透传 | output+exit_code;超时→occx 超时文本 | E1/S1/A1 | 与 exec_command 的区别(一次性、无 session)保留:router 不把 shell_command 合成为带 session 的调用 |
| 29 | `exec (one-shot 变体)` | 直→shell | cmd/workdir/yield_time_ms 同 exec_command 但无 session 返回 | output+exit_code | E1/S1/A1 | 按 occx 宣告区分 exec_command 与 one-shot exec,不混名 |
| 30 | `get_context_remaining` | 合(状态机) | 无参;router 按上游模型 contextWindow 与已用 token 估算 | tokens_left/估算口径声明(估算非 occx 精确值时明示) | E2/S1/A2 | 上游 usage 缺失时返回 unknown 声明,不编造数字 |
| 31 | `new_context` | 合(状态机) | 无参;router 标记下一轮压缩/新上下文并通知 occx 侧语义 | 确认文本;历史摘要由 router 生成并声明 | E2/S1/A2 | 与 opencode 压缩语义对齐;摘要失败→错误不静默丢历史 |
| 32 | `clock.curr_time` | 合(状态机) | 无参;router 本地时钟 | ISO 时间+时区 | E2/S1/A2 | router 执行,无 occx 往返 |
| 33 | `clock.sleep` | 合(状态机) | duration_ms;上限钳制并声明 | 睡满确认;被取消→取消声明 | E2/S1/A2 | 长睡分段响应取消,不阻塞流式心跳 |
| 34 | `environment_info` | 合(状态机) | 无参;router 汇总 occx 宣告的 cwd/shell/平台+上游模型信息 | 结构化文本;未知字段标 unknown | E2/S1/A2 | 不探 occx 未宣告的环境信息 |
| 35 | `additional_context.get_additional_context` | 桥 | 无参/按宣告 | occx 返回的附加上下文原样 | E1/S1/A2 | 内容由 occx 决定,router 不改写 |
| 36 | `wait_for_environment` | 桥 | environment_id/timeout 全量 | 就绪/超时原样 | E1/S1/A1 | opencode 无对应 |
| 37 | `list_agent_models` | 合(状态机) | 无参;router 用 /v1/relays 目录回答 | 模型清单(relay:/free: 命名) | E2/S1/A2 | 与 OCCX-PLUGIN-SPEC 发现协议同源 |
| 38 | `codex_settings.list` | 桥 | 无参 | occx 设置清单原样 | E1/S1/A2 | router 不缓存设置值 |
| 39 | `codex_settings.update` | 桥 | key/value 全量 | 更新确认/occx 校验错误原样 | E1/S1/A1 | 写设置归 occx 审批语义,router 不代批 |
| 40 | `list_available_plugins_to_install` | 桥 | 无参 | 可装插件清单原样 | E1/S1/A2 | opencode 无对应 |
| 41 | `request_plugin_install` | 桥 | plugin_id 全量 | 安装请求结果原样 | E1/S1/A1 | 安装动作在 occx,router 不执行安装 |
| 42 | `exec (code-mode)` | 桥/残 | code freeform;内含 tools.* 回调语义 | 执行结果+回调轨迹 | E1/S2/A1 | 与 opencode execute(code) 互转:回调工具名经本表双向映射;occx 未宣告 code-mode 时 execute 走 exec_command 合成(见反向表残留) |
| 43 | `wait (cell)` | 桥/合 | cell_id/yield_time_ms 全量 | cell 输出增量/完成状态 | E1/S1/A1 | opencode wait 按 id 命名空间可分发至此 |
| 44 | `stop_agent` | 桥/合 | target 全量 | 停止确认原样 | E1/S1/A1 | cancel 的另一种落点,按宣告版本选一 |
| 45 | `test_sync_tool` | 桥 | 按宣告透传 | 原样 | E1/S1/A2 | 测试工具不特殊处理,不吞 |
| 46 | `image_generation (hosted)` | 宿→generate_image | prompt/size/quality 等→generate_image 参数;不支持的字段声明丢弃 | 图片附件+保存路径声明 | E3/S1/A3 | hosted 执行归 router 宿主(上游生图渠道);无渠道→结构化错误 |
| 47 | `imagegen` | 宿→generate_image | 同上,按宣告字段映射 | 同上 | E3/S1/A3 | 与 image_generation 同落点,名义保留 |
| 48 | `web.run` | 宿→websearch/webfetch | open/search/find 等子命令→webfetch(url)/websearch(query) 分解;click/scroll 等交互子命令无对应 | 页面文本/搜索结果+引用 | E3/S1/A3 | 交互子命令残留:结构化错误列明支持子集,不假装浏览 |
| 49 | `message_user.request_user_input_async` | 合(状态机) | questions 同 request_user_input;router 异步登记待答 | 立即返回 pending id;答案到达后以新一轮上下文注入并声明 | E2/S1/A2 | opencode question 是同步的:异步语义由 router 状态机补,答案不丢 |
| 50 | `message_user.send_message_to_user_async` | 合(状态机) | message 全量;router 转 occx 侧消息通道 | 投递确认 | E2/S1/A2 | 不进模型上下文冒充用户发言 |
| 51 | `literature_search_query` | 合(宿) | query→websearch 学术向查询合成 | 结果+引用;声明为 web 合成非文献库直连 | E3/S1/A3 | 残留:无文献库后端时语义降级明示,不冒充 |
| 52 | `notes` | 桥 | 按宣告透传 | 原样 | E1/S1/A2 | opencode 无对应;桥接注入 |
| 53 | `history` | 桥 | 按宣告透传 | 原样 | E1/S1/A2 | 同上 |
| 54 | `read_item` | 桥 | 按宣告透传 | 原样 | E1/S1/A2 | 同上 |
| 55 | `list_items` | 桥 | 按宣告透传 | 原样 | E1/S1/A2 | 同上 |
| 56 | `search_contents` | 桥 | 按宣告透传 | 原样 | E1/S1/A2 | 同上 |
| 57 | `dynamic/extension 工具` | 桥 | occx 宣告的动态工具名/schema 原样注入上游(加 occx_ 前缀防撞名) | 原样透传 | E1/S1/A1 | 未宣告 schema 的动态工具不注入并在目录中声明缺口 |
| 58 | `background_agent` | 桥 | 按宣告透传;登记子代理表 | 原样 | E1/S1/A1 | wait/cancel 可按 id 分发 |
| 59 | `remain_silent` | 合(状态机) | 无参;router 抑制本轮可见输出 | 空确认 | E2/S1/A2 | 不产生伪造的用户可见文本 |

## 表二:opencode → occx(每个 opencode 工具如何执行,共 100 行)

核心 20 + execute + structured_output + namespace 33
(实枚举 `lib/tool_namespace.ml`)+ browser 44(实枚举 `lib/browser_rpc.ml`
operations)+ MCP 动态工具模板 1。

| # | 工具 | 类别 | 参数转换 | 结果转换 | 错误/流式/审批 | 合成方案/残留 |
|---|---|---|---|---|---|---|
| 1 | `read` | 合(exec) | path/offset/limit→exec_command 只读命令(定界标记+base64 防污染);目录→列目录;图片→附件 | 带行号文本/目录清单/图片附件;截断声明与 opencode 一致 | E1/S1/A1 | exec 合成:justification 注明 read 及路径,走 occx 沙箱/审批;二进制文件拒绝并声明 |
| 2 | `glob` | 合(exec) | pattern/path/hidden/limit→exec 查找命令(排序/上限与 opencode 一致) | 路径清单;无命中空清单 | E1/S1/A1 | 同上;hidden 语义显式传参不靠默认 |
| 3 | `grep` | 合(exec) | pattern/path/include/literal/caseSensitive/limit→exec 搜索命令;literal 转义 | file:line:content 清单;截断声明 | E1/S1/A1 | 正则方言差异在结果尾注声明;不静默改 pattern |
| 4 | `edit` | 合(apply_patch) | path/oldString/newString/replaceAll→Update File 段;replaceAll 展开多 hunk;oldString 多处命中且非 replaceAll→先 exec 计数报错 | 成功文件清单;未命中/多命中错误文本与 opencode 语义一致 | E1/S2/A1 | 走 apply_patch 审批,不用 exec sed 绕过文件编辑审批 |
| 5 | `write` | 合(apply_patch) | path/content→Add File 段;已存在→Update 全量替换段(先 read 校验) | 成功确认 | E1/S2/A1 | 同上;大文件分段声明 |
| 6 | `patch` | 直→apply_patch | patchText(opencode 格式)→router 转 codex *** Begin Patch 格式;Move/rename 段对应转换 | 受影响文件清单 | E1/S2/A1 | 二进制补丁/模式变更残留:结构化错误列明不支持段,不部分应用 |
| 7 | `shell` | 直→exec_command/shell_command | command/workdir/timeout/background→exec_command(cmd/workdir/yield_time_ms);background→tty=false 长会话+router id | 合并输出+exit_code;background 返回 id 供 wait/cancel | E1/S1/A1 | 审批/沙箱归 occx;prefix_rule 由 router 按 command 首词生成建议,最终 occx 用户裁决 |
| 8 | `question` | 直→request_user_input | questions[] 同构;multiple→isOther/多选语义按宣告映射 | answers 数组;用户取消→取消声明进结果 | E2/S1/A2 | isSecret 仅桥接变体有;question 答案不落日志 |
| 9 | `subagent` | 合(状态机) | agent/description/prompt/model/sessionID→spawn_agent(agent_type=agent,message=prompt,model)+wait_agent;sessionID 续聊→send_input | 子代理最终文本;失败→errored 状态文本 | E1/S1/A1 | 同步语义由 router 等待补齐;超时返回仍在运行+id,不假装完成 |
| 10 | `todowrite` | 直→update_plan | todos[{content,status,priority}]→plan[{step,status}];priority 存 router 状态 | Plan updated | E2/S1/A2 | occx 未宣告 update_plan 时 router 状态机自持并声明 |
| 11 | `webfetch` | 宿 | url/format(text/markdown/html)/timeout→router 宿主抓取转换 | 正文文本;非 2xx→状态码错误文本 | E3/S1/A3 | router 作为 opencode 宿主执行;不经 occx 沙箱,SSRF 防护见 README 安全节 |
| 12 | `websearch` | 宿 | query→router 搜索后端 | 结果清单+引用 | E3/S1/A3 | 无后端配置→结构化错误;结果不伪造 |
| 13 | `skill` | 合(exec) | id→exec 读取技能目录 SKILL.md(路径由 router 配置的技能根解析) | 技能正文注入结果 | E1/S1/A1 | 技能不存在→错误列明已装技能;不执行技能内脚本 |
| 14 | `wait` | 合(状态机) | ids[] 按命名空间分发: shell→write_stdin 空 chars 轮询;子代理→wait_agent;cell→wait(cell) | 各 id 状态/增量输出汇总 | E1/S1/A1 | 未知 id→逐项 not_found,不整批失败 |
| 15 | `cancel` | 合(状态机) | ids[] 分发: shell→write_stdin Ctrl-C/关会话;子代理→close_agent/interrupt_agent/stop_agent | 逐项取消确认 | E1/S1/A1 | 已结束 id 返回 already_finished,不报错整批 |
| 16 | `request_secret` | 合(question) | name/reason/scope→request_user_input isSecret=true 合成提问 | 密钥仅进模型上下文,掩码登记不落盘/不日志 | E2/S1/A2 | 残留:scope 的持久化语义无 occx 对应,仅本会话有效并明示 |
| 17 | `generate_image` | 宿 | prompt 等→router 生图渠道(或 hosted image_generation) | 图片附件+路径声明 | E3/S1/A3 | 无渠道→结构化错误 |
| 18 | `generate_video` | 残/宿 | prompt 等→router 视频渠道 | 视频附件/任务 id+轮询声明 | E3/S1/A3 | 残留:occx 无视频工具;无渠道时结构化错误,不降级冒充图片 |
| 19 | `cd` | 合(状态机) | path→router 会话 cwd 状态;后续 exec 合成默认 workdir 随之;校验目录存在经 exec | 新 cwd 确认 | E1/S1/A2 | 不改 occx 进程 cwd 本身;跨轮保持,重启声明丢失 |
| 20 | `classify` | 宿 | 输入→router 决策模型渠道(Jev 类)或上游模型分类 | 分类结果结构化文本 | E3/S1/A3 | 无决策渠道→结构化错误;不用规则/正则冒充模型分类 |
| 21 | `execute (code)` | 桥/合 | code→occx exec(code-mode) 若宣告;回调 tools.* 名经本表映射 | 执行结果+轨迹 | E1/S2/A1 | 残留:occx 未宣告 code-mode 时降级为 exec_command 跑脚本且无工具回调,明示降级 |
| 22 | `structured_output` | 合(状态机) | schema 校验 router 本地完成;结果作为最终结构化输出回 occx | 校验通过确认;不通过→校验错误回模型重试 | E2/S1/A2 | 不进 occx 工具执行通道 |
| 23 | `opencode.session.rename (opencode_session_rename)` | 残/宿转发 | title/sessionID | 重命名确认 | E3/S1/A3 | occx 无会话管理工具:配置了 opencode serve 时转发,否则结构化 unsupported |
| 24 | `opencode.session.move (opencode_session_move)` | 残/宿转发 | directory/sessionID | 移动确认 | E3/S1/A3 | 同上;cd 只改 router cwd 不冒充 session move |
| 25 | `opencode.worktree_create` | 合(exec) | name→exec git worktree add(路径按 opencode 约定) | worktree 目录 | E1/S1/A1 | git 不可用/非仓库→错误原样 |
| 26 | `opencode.worktree_list` | 合(exec) | 无参→exec git worktree list --porcelain 解析 | worktree 清单 | E1/S1/A1 | 同上 |
| 27 | `opencode.worktree_remove` | 合(exec) | directory→exec git worktree remove;脏 worktree 拒绝 | 移除确认 | E1/S1/A1 | 不加 --force 绕过脏检查 |
| 28 | `opencode.models (opencode_models)` | 合(状态机) | query→router 目录检索(relay:+free:) | 模型清单含正数元数据 | E2/S1/A2 | 与 /v1/models 同源 |
| 29 | `opencode.session.create` | 合(状态机) | title/agent/model→spawn_agent 或 router 新会话登记 | 新会话/agent id | E1/S1/A1 | 语义近似子代理创建,差异在结果声明;真跨会话需 opencode serve 转发 |
| 30 | `opencode.session.prompt` | 合(状态机) | sessionID/prompt→send_input/followup_task | 投递确认 | E1/S1/A1 | 同上 |
| 31 | `opencode.session.search` | 残/宿转发 | query | 命中会话清单 | E3/S1/A3 | occx 历史检索走 history 桥接时可近似;默认 unsupported 明示 |
| 32 | `opencode.session.read` | 残/宿转发 | sessionID | 会话内容 | E3/S1/A3 | 同上 |
| 33 | `opencode.session.interrupt` | 合(状态机) | sessionID→interrupt_agent/close_agent | 中断确认 | E1/S1/A1 | 按 id 命名空间分发 |
| 34 | `opencode.artifact_create` | 残/宿转发 | title/content/type 等 | artifact id/链接 | E3/S1/A3 | occx 无 artifact 宿主:opencode serve 转发或 unsupported |
| 35 | `opencode.artifact_read` | 残/宿转发 | id | artifact 内容 | E3/S1/A3 | 同上 |
| 36 | `opencode.artifact_update` | 残/宿转发 | id/content | 更新确认 | E3/S1/A3 | 同上 |
| 37 | `opencode.artifact_delete` | 残/宿转发 | id | 删除确认 | E3/S1/A3 | 同上 |
| 38 | `opencode.list_mcp_resources` | 直 | server/cursor 同名 | resources[] 原样 | E1/S1/A1 | 见 occx 表同名行 |
| 39 | `opencode.read_mcp_resource` | 直 | server/uri 同名 | contents[] 原样 | E1/S1/A1 | 同上 |
| 40 | `opencode.list_mcp_events` | 残/宿转发 | server/cursor | events[] | E3/S1/A3 | occx 无 MCP 事件流工具;unsupported 明示 |
| 41 | `machine.list` | 残/宿转发 | 无参 | 机器清单 | E3/S1/A3 | occx 无机器编排;opencode serve 转发或 unsupported |
| 42 | `machine.copy` | 残/宿转发 | source/destination | 拷贝确认 | E3/S1/A3 | 不用 exec scp 冒充(凭据/审批语义不同) |
| 43 | `machine.move` | 残/宿转发 | source/destination | 移动确认 | E3/S1/A3 | 同上 |
| 44 | `machine.forward` | 残/宿转发 | machine/port | 转发确认 | E3/S1/A3 | 同上 |
| 45 | `machine.unforward` | 残/宿转发 | machine/port | 取消确认 | E3/S1/A3 | 同上 |
| 46 | `automation.create` | 残/宿转发 | schedule/prompt 等 | automation id | E3/S1/A3 | occx 无定时宿主;不用 cron exec 冒充(持久化语义不同) |
| 47 | `automation.update` | 残/宿转发 | id/字段 | 更新确认 | E3/S1/A3 | 同上 |
| 48 | `automation.list` | 残/宿转发 | 无参 | 清单 | E3/S1/A3 | 同上 |
| 49 | `automation.pause` | 残/宿转发 | id | 暂停确认 | E3/S1/A3 | 同上 |
| 50 | `automation.resume` | 残/宿转发 | id | 恢复确认 | E3/S1/A3 | 同上 |
| 51 | `automation.delete` | 残/宿转发 | id | 删除确认 | E3/S1/A3 | 同上 |
| 52 | `console_watch.watch` | 残/宿转发 | pattern 等 | watch id | E3/S1/A3 | occx 无 Console 宿主;unsupported 明示 |
| 53 | `console_watch.unwatch` | 残/宿转发 | id | 取消确认 | E3/S1/A3 | 同上 |
| 54 | `console_watch.watches` | 残/宿转发 | 无参 | 清单 | E3/S1/A3 | 同上 |
| 55 | `console_watch.events` | 残/宿转发 | id/cursor | events[] | E3/S1/A3 | 同上 |
| 56 | `browser.tabs.list` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 57 | `browser.tabs.open` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 58 | `browser.tabs.focus` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 59 | `browser.tabs.close` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 60 | `browser.navigate` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 61 | `browser.back` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 62 | `browser.forward` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 63 | `browser.reload` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 64 | `browser.stop` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 65 | `browser.frames` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 66 | `browser.snapshot` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 67 | `browser.find` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 68 | `browser.click` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 69 | `browser.fill` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 70 | `browser.fill_form` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 71 | `browser.check` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 72 | `browser.select` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 73 | `browser.press` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 74 | `browser.hover` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 75 | `browser.drag` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 76 | `browser.scroll` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 77 | `browser.wait` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 78 | `browser.dialog` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 79 | `browser.evaluate` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 80 | `browser.console` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 81 | `browser.screenshot` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 82 | `browser.network.list` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 83 | `browser.network.get` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 84 | `browser.files.list` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 85 | `browser.files.get` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 86 | `browser.files.upload` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 87 | `browser.files.drop` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 88 | `browser.trace.start` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 89 | `browser.trace.stop` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 90 | `browser.trace.analyze` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 91 | `browser.cpu.start` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 92 | `browser.cpu.stop` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 93 | `browser.cpu.analyze` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 94 | `browser.heap.snapshot` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 95 | `browser.heap.summary` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 96 | `browser.heap.query` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 97 | `browser.heap.object` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 98 | `browser.heap.compare` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 99 | `browser.lighthouse` | 残/宿转发 | tabID 及该操作 schema 字段原样转发 | 操作输出原样;failure code 原样 | E3/S1/A3 | occx 无桌面浏览器宿主:配置 opencode serve 浏览器 RPC 时转发执行,否则结构化 unsupported;不用 exec curl/无头脚本冒充真浏览器语义 |
| 100 | `MCP 动态工具 (<server>_<tool>)` | 直→mcp__<server>.<tool> | 参数 JSON 原样;名映射登记表双向 | content[] 原样;isError→E1 | E1/S1/A1 | schema 以 occx 宣告为准 |

## 覆盖计数汇总

- occx 具名工具 59 个:A 层默认叶子 14 + 条件层 13
  (update_plan、permissions、MCP 资源 3、mcp__ 模板、tool_search、
  collaboration v2 六件)+ B 层 18 + C 层 14。类别分布:合 13、宿 3、宿/桥 1、桥 27、桥/合 5、桥/残 1、直 9。
- opencode 具名工具 100 个:核心 20 + execute/structured_output 2 +
  namespace 33 + browser 44 + MCP 动态模板 1。类别分布:合 19、宿 4、桥/合 1、残/宿 1、残/宿转发 68、直 7。
- 双向合计 159 行,逐行有参数/结果/错误/流式并行/审批归属/合成或残留。

## 残留清单(明列,不藏)

1. browser 44:occx 无桌面浏览器宿主。未配置 opencode serve 浏览器 RPC 转发时
   全部结构化 unsupported;不用 curl/无头脚本冒充真浏览器。
2. namespace 宿主类(session rename/move/search/read、artifact 4、
   list_mcp_events、machine 5、automation 6、console_watch 4,共 24):
   同上,转发或 unsupported;不用 exec cron/scp 冒充。
3. generate_video、literature_search_query、web.run 交互子命令、
   request_secret 的 scope 持久化、patch 二进制段、execute 在 occx 未宣告
   code-mode 时的工具回调:按表内声明降级或结构化错误。
4. free 渠道不注入桥接工具(提示词形状铁律):纯桥接行在 free 渠道不可达,
   仅 relay 渠道全量可达。此为已知取舍,不是遗漏。
5. get_context_remaining 为 router 估算口径;上游 usage 缺失时报 unknown。
6. subagent/session.create 的语义近似(spawn_agent)与 opencode 真跨会话
   不完全等价,结果中声明;真等价需 opencode serve 转发。
