/**
 * Helpers for the waterfall message context menu.
 *
 * The menu must only appear when the user has selected text inside a single
 * message row. Selections that are collapsed or span multiple rows are ignored
 * so the shell-level context menu (split view, etc.) still behaves normally.
 */

export interface MessageSelection {
  text: string;
  rowKey: string;
}

/**
 * Read the current selection if it is a non-empty range fully contained in
 * one `data-chat-row-key` element. Returns null otherwise.
 *
 * Call this synchronously in the contextmenu handler: it snapshots the text,
 * because the virtual list may unmount the row before the menu action fires.
 */
export function readRowTextSelection(): MessageSelection | null {
  if (typeof window === "undefined") return null;
  const selection = window.getSelection();
  if (!selection || selection.isCollapsed || selection.rangeCount === 0) return null;
  const text = selection.toString();
  if (!text.trim()) return null;
  const range = selection.getRangeAt(0);
  const startEl = range.startContainer;
  const startNode = startEl.nodeType === Node.ELEMENT_NODE ? (startEl as Element) : startEl.parentElement;
  const endEl = range.endContainer;
  const endNode = endEl.nodeType === Node.ELEMENT_NODE ? (endEl as Element) : endEl.parentElement;
  if (!startNode || !endNode) return null;
  const startRow = startNode.closest<HTMLElement>("[data-chat-row-key]");
  const endRow = endNode.closest<HTMLElement>("[data-chat-row-key]");
  if (!startRow || !endRow || startRow !== endRow) return null;
  const rowKey = startRow.getAttribute("data-chat-row-key");
  if (!rowKey) return null;
  return { text, rowKey };
}

/** Quote a selected snippet for the composer reply. */
export function formatReplyQuote(text: string): string {
  const quoted = text
    .split(/\r?\n/)
    .map((line) => `> ${line}`)
    .join("\n");
  return `${quoted}\n\n`;
}
