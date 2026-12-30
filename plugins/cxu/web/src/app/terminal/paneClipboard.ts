import { getPtyTerminalHandle } from "../../ptyTerminalRegistry";
import { getThreadTuiSession } from "../../threadTuiRegistry";
import { readClipboardImages } from "./terminalImagePaste";

type Source = { text: string; quote?: () => void };
type Editor = { input: HTMLTextAreaElement; insert: (text: string) => void };
const editors = new Map<string, Editor>();
const sources = new WeakMap<Event, Source>();

export function bindComposer(thread: string, editor: Editor) {
  editors.set(thread, editor);
  return () => { if (editors.get(thread) === editor) editors.delete(thread); };
}

export function setClipboardSource(event: Event, source: Source) {
  sources.set(event, source);
}

export async function copyText(text: string) {
  if (!text) return;
  try { await navigator.clipboard.writeText(text); }
  catch { throw new Error("复制失败，请允许此站点访问剪贴板后重试。"); }
}

export function terminalCopyKey(event: KeyboardEvent, selection: () => string, error: (message: string) => void) {
  if (event.type !== "keydown" || event.altKey || !(event.ctrlKey || event.metaKey) || event.key.toLowerCase() !== "c") return true;
  const text = selection();
  if (!text) return true;
  event.preventDefault();
  event.stopPropagation();
  void copyText(text).catch((reason: Error) => error(reason.message));
  return false;
}

export function pasteTerminalText(term: { modes: { bracketedPasteMode: boolean }; paste(text: string): void }, text: string) {
  if (/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]/.test(text)) throw new Error("请先移除文本中的终端控制字符。");
  if (/[\r\n\t]/.test(text) && !term.modes.bracketedPasteMode) throw new Error("当前 CLI 未开启安全粘贴，请改用底部输入框。");
  term.paste(text);
}

const histories = new Map<string, () => void>();
export function bindReplyHistory(terminalId: string, open: () => void) {
  histories.set(terminalId, open);
  return () => { if (histories.get(terminalId) === open) histories.delete(terminalId); };
}
export type PaneClipboard = Source & { paste?: () => Promise<void>; history?: () => void; selectionOnly?: boolean };

export function capturePaneMenu(event: React.MouseEvent<HTMLElement>, paneId: string, threadId: string) {
  event.preventDefault();
  window.codexUltraDesktop?.claimContextMenu();
  const pane = event.currentTarget;
  const target = event.target as HTMLElement;
  const tui = target.closest<HTMLElement>("[data-tui-terminal]");
  const terminalId = tui?.dataset.tuiTerminal;
  const handle = terminalId ? getPtyTerminalHandle(terminalId) : null;
  const session = getThreadTuiSession(threadId);
  const selection = window.getSelection();
  const selected = selection?.anchorNode && selection.focusNode && pane.contains(selection.anchorNode) && pane.contains(selection.focusNode)
    ? selection.toString() : "";
  const source = sources.get(event.nativeEvent);
  const clipboard: PaneClipboard = {
    text: tui ? handle?.selection?.() || source?.text || selected : selected || source?.text || "",
    quote: source?.quote,
    history: terminalId ? histories.get(terminalId) : undefined,
    selectionOnly: !!terminalId && !histories.has(terminalId)
  };
  const editor = editors.get(threadId);
  const input = editor?.input;
  const start = input?.selectionStart ?? 0;
  const end = input?.selectionEnd ?? 0;
  const draft = input?.value;
  const writable = () => pane.isConnected && pane.dataset.threadId === threadId && pane.dataset.focused !== "false" && Boolean(tui
    ? !!terminalId && tui.isConnected && session?.terminalId === terminalId && getThreadTuiSession(threadId) === session
      && getPtyTerminalHandle(terminalId) === handle && !!handle?.paste && handle.writable?.()
    : editor && editors.get(threadId) === editor && input?.isConnected && !input.disabled && !input.readOnly && input.value === draft);
  if (writable()) clipboard.paste = async () => {
    if (tui && handle?.pasteImages) {
      const images = await readClipboardImages(navigator.clipboard).catch(() => []);
      if (!writable()) throw new Error("会话或终端已变化，已取消粘贴。请重新右键粘贴。");
      if (images.length) {
        await handle.pasteImages(images, writable);
        if (writable()) handle.focus();
        return;
      }
    }
    let text: string;
    try { text = await navigator.clipboard.readText(); }
    catch { throw new Error("粘贴失败，请允许此站点读取剪贴板后重试。"); }
    if (!writable()) throw new Error("会话、终端或草稿已变化，已取消粘贴。请重新右键粘贴。");
    if (!text) return;
    if (tui) {
      handle!.paste!(text);
      handle!.focus();
    } else if (input && editor) {
      const insertion = text.replace(/\r\n?/g, "\n");
      input.setRangeText(insertion, start, end, "end");
      editor.insert(input.value);
      input.focus();
      input.setSelectionRange(start + insertion.length, start + insertion.length);
    }
  };
  return { paneId, threadId, mouseX: event.clientX, mouseY: event.clientY, clipboard };
}
