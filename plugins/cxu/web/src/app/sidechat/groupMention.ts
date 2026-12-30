/** 群聊输入框 @ 提及选择：纯函数（解析光标前的 @ 片段、生成候选、回填文本），便于单测。 */

export type GroupMentionOption = { kind: "all" | "member"; name: string };

const MENTION_TAIL = /@([^\s@,，。!！?？]*)$/;

/**
 * 从光标前的文本里找正在输入的 @ 片段：@ 必须位于开头或空白之后
 * （与服务端 namedMentions 路由规则一致），片段后不能已出现空白。
 * 返回 @ 的下标与已输入的查询串；没有正在输入的提及时返回 null。
 */
export function parseGroupMention(textBeforeCaret: string): { start: number; query: string } | null {
  const match = MENTION_TAIL.exec(textBeforeCaret);
  if (!match) return null;
  const start = textBeforeCaret.length - match[0].length;
  if (start > 0 && !/\s/.test(textBeforeCaret[start - 1]!)) return null;
  return { start, query: match[1] ?? "" };
}

/** 候选列表：@all 始终在列首（查询为 "all" 子串时也保留），其后是名称包含查询的成员。 */
export function groupMentionOptions(members: ReadonlyArray<{ name: string }>, query: string): GroupMentionOption[] {
  const needle = query.toLocaleLowerCase();
  const options: GroupMentionOption[] = [];
  if (!needle || "all".includes(needle)) options.push({ kind: "all", name: "all" });
  for (const member of members) {
    if (!needle || member.name.toLocaleLowerCase().includes(needle)) {
      options.push({ kind: "member", name: member.name });
    }
  }
  return options;
}

/** 把 [start, caret) 的半成品提及替换为 `@名称 `，返回新文本与新光标位置。 */
export function applyGroupMention(
  text: string,
  start: number,
  caret: number,
  name: string,
): { text: string; caret: number } {
  const insertion = `@${name} `;
  // 光标后紧跟空格时由回填自带的尾随空格充当分隔，避免双空格。
  const rest = text.slice(caret).replace(/^ /, "");
  return {
    text: text.slice(0, start) + insertion + rest,
    caret: start + insertion.length,
  };
}
