/**
 * 指挥中心快速指令（仅设置模式拦截；普通模式是 Mini 线程，/ 留给原生 Skill 菜单）：
 * - /help   本地帮助（能力清单 + 示例 + 指令表），不经模型、零延迟；
 * - /tasks  编排任务/派工列表（取状态端点快照）；
 * - /inbox  peek 收件箱待确认消息（不消费；已投递未确认也会显示）；
 * - /board 查看共同看板；`/board <一句话>` 记一笔；
 * - /takeover 开/关接管模式（开启后输入默认直传当前对话，直到关闭）；
 * - /release  关闭接管模式；
 * - /clear  清空设置模式对话历史。
 * 纯函数模块：解析与文案可单测，面板只负责执行副作用。
 */

export type SideChatSlashCommand =
  | { name: "help" }
  | { name: "tasks" }
  | { name: "inbox" }
  | { name: "takeover" }
  | { name: "release" }
  | { name: "board"; note: string }
  | { name: "clear" }
  | { name: "unknown"; raw: string };

const KNOWN = new Set(["help", "tasks", "inbox", "takeover", "release", "board", "clear"]);

/** 单 token 的 `/xxx`（可带尾随空白/参数时仅首词匹配已知指令）才被拦截；其余文本原样发给模型。 */
export function parseSideChatSlashCommand(text: string): SideChatSlashCommand | null {
  const trimmed = text.trim();
  if (!trimmed.startsWith("/")) return null;
  const head = trimmed.split(/\s+/)[0]!.toLowerCase();
  if (!/^\/[a-z]+$/.test(head)) return null;
  const name = head.slice(1);
  if (name === "board") return { name: "board", note: trimmed.slice(head.length).trim() };
  if (KNOWN.has(name)) return { name: name as "help" | "tasks" | "inbox" | "takeover" | "release" | "clear" };
  // 仅当整条消息就是这一个未知斜杠 token 时提示，避免误伤以 / 开头让模型处理的长文本。
  return trimmed.toLowerCase() === head ? { name: "unknown", raw: head } : null;
}

/** 空状态与帮助面板共用的示例提示（点击即以当前模式发送）。 */
export const COMMAND_CENTER_EXAMPLES: string[] = [
  "用最省钱的免费模型扫描这个仓库还有哪些 TODO 和未完成的标记",
  "赛马：让 Claude 和一个便宜模型各修一遍这个问题，对比谁先完成",
  "新建一个对话：用 Codex 把最近的报错修到测试通过",
  "盯着刚才那个长任务，它停了就催它继续，完成了告诉我",
  "打开我桌面上的报告 Markdown 给我看看",
  "现在有哪些任务在跑？收件箱有没有未读消息？",
  "打开外部 CLI 的 WEB 模式",
  "记住：以后修复默认先用免费模型扫，验证不过再升级强模型",
];

export const COMMAND_CENTER_HELP_TEXT = [
  "**指挥中心怎么用**",
  "",
  "本面板有几种工作方式：默认直接和本对话（Mini）聊天；点输入框旁的调音台图标开启「设置助手模式」后，下面的派工/设置类说法和快速指令（`/help` 等）才生效；点左侧 rail 图标可在自身对话、当前对话的子代理页、群聊页之间切换。",
  "直接说目标就行，不需要记命令。常用说法：",
  "- **派工**：「新建一个对话，用 Codex 把 XX 修好」/「给刚才那个对话发一句：继续把测试跑完」",
  "- **盯梢**：「盯着这个长任务，它停了就催它继续」——巡检会静默记录进度，停滞两次自动停并回报；「5 分钟后提醒我 …」是定时任务",
  "- **串联**：「A 做完把输出给 B 继续」；**赛马**：「同一个问题让两个模型各试一遍，谁先完成用谁」；**分工**：「三件事并行分给不同 CLI 做」",
  "- **群聊**：点 rail 群聊图标进入，把已打开的任务页签对话加为成员（同一工作区、最多 12 个）；发消息默认广播给全员，`@成员名` 只发给他，`@all` 是广播（成员身份需先在成员行授权）；加急用 `@成员名 @steer 内容`（或勾选输入框旁的 @steer 加急）：对方正在忙时直接注入其当前回合，空闲时照常排队派发（同样需要授权）；成员回复会回流到群聊时间线，点成员芯片打开其真实对话",
  "- **决策门**：助手需要你拍板的问题会进收件箱，在对话里直接回复你的选择（如「第一个门选 A」），裁决落盘后收件箱会收到通知",
  "- **接管助手**：状态栏「注入上下文」把当前对话摘要填进输入框；「转发」把本页消息发到当前对话（或选定的子代理页）",
  "- **查进度**：「现在有哪些任务在跑」或输入 `/tasks`；「收件箱有什么消息」或 `/inbox`",
  "- **设置**：「关闭 Claude」「打开外部 CLI 的 WEB 模式」「换成樱花粉主题」「新增中转站 …」",
  "- **文档**：「打开 D:\\path\\报告.md 看看」会在右侧预览页签打开",
  "- **记忆**：「记住：……」长期偏好会写入全局记忆，之后每次对话都生效",
  "",
  "**快速指令**（输入即触发，不经模型）",
  "- `/help` — 本帮助",
  "- `/tasks` — 当前派工/任务列表",
  "- `/inbox` — 收件箱待确认消息（peek 不消费；已投递未确认也会显示）",
  "- `/board` — 查看共同看板（历次 CLI 决策/交接/结果）；`/board <一句话>` 记一笔",
  "- 状态栏的「当前对话」旁可随时换本对话的 CLI 后端（默认 Mini），换脑前会自动写交接记录，换任何 CLI 都会先看这块看板",
  "- `/takeover` — 开关接管模式：开启后这里的输入默认直传到当前对话（TUI 里是打进终端、WEB 里是正常发送，粘贴的图片以路径形式发给它读取（保持 TUI，不升 WEB）），直到再输 `/takeover`、`/release` 或点状态栏退出",
  "- `/release` — 关闭接管模式",
  "- `/clear` — 清空本对话历史",
  "",
  "**小贴士**",
  "- 派工默认完全访问（dangerBypass）、high 推理；想只读就明说「只读分析不要改文件」。",
  "- 不确定选哪个模型时直接说目标，助手会按经济优先自动选型并在回复里说明理由。",
  "- 编排状态（任务/派工/收件箱/决策门）重启不丢，回来问一句「接着上次的任务」即可。",
].join("\n");

export type SideChatFleetDispatch = {
  id: string;
  threadId: string | null;
  cliBackend: string;
  model: string | null;
  status: string;
  kind: string;
  createdAt: number;
};

export type SideChatBoardEntry = {
  id: string;
  threadId?: string | null;
  authorBackend: string;
  authorModel?: string | null;
  kind: string;
  title: string;
  body: string;
  createdAt: number;
};

/** `/board` 本地回复文本（服务端已最新在前）。 */
export function formatSideChatBoardText(entries: SideChatBoardEntry[]): string {
  if (entries.length === 0) return "看板是空的：派工/选型决策、换脑交接和任务结果都会按时间记在这里，换任何 CLI 接管本对话前都会先读它。用 `/board <一句话>` 记第一笔。";
  const lines = entries.slice(0, 15).map((e) => `- [${e.kind}·${e.authorBackend}] ${e.title}${e.body ? `：${e.body.slice(0, 200)}` : ""}`);
  return `共同看板（最近 ${Math.min(15, entries.length)} 条）：\n${lines.join("\n")}`;
}

/** `/tasks` 本地回复文本：运行中优先、同毫秒按列表序（服务端已倒序）。 */
export function formatSideChatTaskList(dispatches: SideChatFleetDispatch[]): string {
  if (dispatches.length === 0) return "暂无派工记录。用一句话告诉我目标，我来派发第一个任务。";
  const sorted = [...dispatches].sort((a, b) => (a.status === "dispatched" ? 0 : 1) - (b.status === "dispatched" ? 0 : 1) || b.createdAt - a.createdAt);
  const lines = sorted.slice(0, 12).map((d) => `- [${d.status}] ${d.cliBackend} · ${d.model ?? "?"} · ${d.kind}${d.threadId ? ` · thread=${d.threadId}` : ""} · dispatch=${d.id}`);
  return `当前派工（共 ${dispatches.length} 条，显示 ${Math.min(12, dispatches.length)}）：\n${lines.join("\n")}`;
}
