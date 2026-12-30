export type CommandCenterCursor = { updatedAt: number; sequence: number };

export type CommandCenterCursorSnapshot = {
  messages: Array<{ sequence: number; updatedAt: number }>;
  hasMore?: boolean;
  latestSequence?: number;
  latestUpdatedAt?: number;
};

/** 合并所需的字段：够排序、够识别乐观消息即可，不依赖具体的消息类型。 */
export type CommandCenterMergeMessage = { id: string; sequence: number };

const OPTIMISTIC_PREFIX = "group-";

function bySequence<T extends { sequence: number }>(messages: T[]): T[] {
  return [...messages].sort((a, b) => a.sequence - b.sequence);
}

/**
 * 增量拉取的合并：服务端返回的是**更新后的**消息，用它们替换同 id 的本地副本，
 * 其余本地消息（含还在流式更新的）保持不变。
 */
export function mergeCommandCenterDelta<T extends CommandCenterMergeMessage>(current: T[], delta: T[]): T[] {
  if (delta.length === 0) return current;
  const deltaIds = new Set(delta.map((message) => message.id));
  return bySequence(current.filter((message) => !deltaIds.has(message.id)).concat(delta));
}

/**
 * 全量快照的合并：快照里的消息统一由 concat 替换（先按 id 剔除，避免重复），
 * 快照之外保留两类本地消息：
 * - 未落地的乐观消息（`group-`）：发送还在途或失败后等待用户点气泡重发，
 *   不能在每 20 次轮询的强制全量里被静默清掉；
 * - 服务端尚未裁剪的旧消息（sequence >= oldestSequence）：否则长挂载页签只增不减。
 * 旧服务端不返回 oldestSequence 时按 0 处理，即不裁剪。
 */
export function reconcileCommandCenterSnapshot<T extends CommandCenterMergeMessage>(
  current: T[],
  snapshot: { messages: T[]; oldestSequence?: number }
): T[] {
  const snapshotIds = new Set(snapshot.messages.map((message) => message.id));
  const oldestSequence = Math.max(0, snapshot.oldestSequence ?? 0);
  const kept = current.filter((message) => !snapshotIds.has(message.id)
    && (message.id.startsWith(OPTIMISTIC_PREFIX) || message.sequence >= oldestSequence));
  return bySequence(kept.concat(snapshot.messages));
}

/**
 * 增量游标推进（(updated_at, sequence) 字典序对）。
 *
 * 截断（hasMore）时必须停在**最后一行**的两个分量上：
 * - 不能各自取 max，否则得到不存在的 (u, s) 组合并跳过中间消息；
 * - 不能因为最后一行早于旧水位就原地不动，否则同一页会被永久重复拉取。
 * 未截断时所有游标之后的行都已返回，可以安全推进到全局水位。
 */
export function nextCommandCenterCursor(prev: CommandCenterCursor, snapshot: CommandCenterCursorSnapshot): CommandCenterCursor {
  if (snapshot.hasMore && snapshot.messages.length > 0) {
    const last = snapshot.messages[snapshot.messages.length - 1]!;
    return { updatedAt: last.updatedAt, sequence: last.sequence };
  }
  let updatedAt = Math.max(prev.updatedAt, snapshot.latestUpdatedAt ?? 0);
  let sequence = Math.max(prev.sequence, snapshot.latestSequence ?? 0);
  for (const message of snapshot.messages) {
    updatedAt = Math.max(updatedAt, message.updatedAt);
    sequence = Math.max(sequence, message.sequence);
  }
  return { updatedAt, sequence };
}
