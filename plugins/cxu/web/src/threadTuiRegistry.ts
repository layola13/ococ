/**
 * Live native-TUI sessions by web thread id.
 *
 * The center panel in "tui" display mode hosts the thread's native CLI in a
 * server PTY (see ThreadTuiView). While that PTY is running, composer sends
 * are routed into the same PTY instead of a web `turn/start`: the TUI runs
 * on the CLI's own login/config, so a parallel web turn would be a second,
 * divergent agent writing the same conversation. Slash commands keep their
 * normal web handling; image attachments require WEB display when TUI is active.
 */
export interface ThreadTuiSessionHandle {
  terminalId: string;
}

const sessions = new Map<string, ThreadTuiSessionHandle>();
const pendingLaunchCancels = new Map<string, () => void>();
let historyResumeThreadId: string | null = null;

// 会话集合变化通知（任务栏运行态需把 PTY 存活的线程与 WEB 运行中回合统一显示）。
const sessionListeners = new Set<() => void>();
let sessionIdsSnapshot = "";
function refreshSessionSnapshot(): void {
  sessionIdsSnapshot = [...sessions.keys()].sort().join("\u0000");
  for (const listener of sessionListeners) listener();
}
export function subscribeThreadTuiSessions(listener: () => void): () => void {
  sessionListeners.add(listener);
  return () => { sessionListeners.delete(listener); };
}
/** 稳定快照（仅在集合变化时更新引用），供 useSyncExternalStore 使用。 */
export function getThreadTuiSessionIdsSnapshot(): string {
  return sessionIdsSnapshot;
}

export function setHistoryTuiResume(threadId: string | null) {
  historyResumeThreadId = threadId;
}

export function requiresHistoryTuiResume(threadId: string) {
  return threadId === historyResumeThreadId;
}

export function registerThreadTuiSession(threadId: string, handle: ThreadTuiSessionHandle): void {
  if (historyResumeThreadId === threadId) historyResumeThreadId = null;
  const changed = sessions.get(threadId)?.terminalId !== handle.terminalId;
  sessions.set(threadId, handle);
  if (changed) refreshSessionSnapshot();
}

export function unregisterThreadTuiSession(threadId: string, terminalId?: string): void {
  if (!terminalId || sessions.get(threadId)?.terminalId === terminalId) {
    if (sessions.delete(threadId)) refreshSessionSnapshot();
  }
}

export function getThreadTuiSession(threadId: string): ThreadTuiSessionHandle | undefined {
  return sessions.get(threadId);
}

export function registerPendingThreadTuiLaunchCancel(threadId: string, cancel: () => void): () => void {
  pendingLaunchCancels.delete(threadId);
  pendingLaunchCancels.set(threadId, cancel);
  return () => {
    if (pendingLaunchCancels.get(threadId) === cancel) pendingLaunchCancels.delete(threadId);
  };
}

export function hasPendingThreadTuiLaunch(threadId: string): boolean {
  return pendingLaunchCancels.has(threadId);
}

export function cancelPendingThreadTuiLaunch(threadId?: string): void {
  if (!threadId) {
    const cancels = [...pendingLaunchCancels.values()];
    cancels[cancels.length - 1]?.();
    return;
  }
  pendingLaunchCancels.get(threadId)?.();
}

const BRACKETED_PASTE_START = "\x1b[200~";
const BRACKETED_PASTE_END = "\x1b[201~";
const AGENT_PROMPT_SUBMIT_SETTLE_MS = 500;

export function sanitizeComposerTextForTuiPaste(text: string): string {
  return text.replace(/\r\n/g, "\n").replace(/\r/g, "\n").replace(/\x1b/g, "<ESC>");
}

export function formatComposerTextForTui(text: string): string {
  return `${BRACKETED_PASTE_START}${sanitizeComposerTextForTuiPaste(text)}${BRACKETED_PASTE_END}`;
}

export interface TuiAttachmentRef {
  path?: string;
  url?: string;
  name?: string;
}

/**
 * 接管 TUI 时附件不能走 PTY 图片协议、也不能为此把对话升 WEB；改为把已落盘的
 * 附件绝对路径写进同一条纯文本提示，原生 CLI 读取路径即可查看图片/文件，
 * 对话保持 TUI 会话不变。无可用路径的附件跳过（不编造路径）。
 */
export function formatAttachmentsForTui(text: string, attachments: TuiAttachmentRef[]): string {
  const refs = attachments
    .map((entry) => entry.path?.trim() || entry.url?.trim() || "")
    .filter(Boolean);
  if (refs.length === 0) return text;
  const lines = refs.map((ref) => `- ${ref}`);
  const block = `附件文件（图片请直接读取以下路径）：\n${lines.join("\n")}`;
  return text.trim() ? `${text.trim()}\n\n${block}` : block;
}

export function ttyPasteIngestMs(byteLength: number, isWindows: boolean): number {
  if (!Number.isFinite(byteLength) || byteLength <= 0) return 0;
  return Math.ceil(byteLength / (isWindows ? 64 : 4096));
}

export function composerTextToTuiSubmitDelayMs(byteLength: number, isWindows: boolean): number {
  return AGENT_PROMPT_SUBMIT_SETTLE_MS + ttyPasteIngestMs(byteLength, isWindows);
}

export function composerTextToTuiSubmitDelay(text: string, isWindows: boolean): number {
  return composerTextToTuiSubmitDelayMs(new TextEncoder().encode(text).length, isWindows);
}
