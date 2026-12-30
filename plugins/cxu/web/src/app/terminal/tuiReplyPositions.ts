import type { Terminal } from "xterm";
import type { TuiReply } from "./tuiFeatures";

export type ReplyPosition = { index: number; top: number; left: number; first: number; last: number };
const normalize = (value: string) => value.replace(/[\s`*_~│┃╎]/gu, "");

export function locateReplies(lines: string[], replies: TuiReply[]) {
  const rows: number[] = [];
  const starts = new Set<number>();
  const ends = new Set<number>();
  let content = "";
  lines.forEach((line, row) => {
    const value = normalize(line.replace(/^\s*[•●⏺◆]\s+/u, ""));
    if (!value) return;
    starts.add(content.length);
    content += value;
    ends.add(content.length);
    for (let i = 0; i < value.length; i++) rows.push(row);
  });
  const needles = replies.map(({ text }) => normalize(text.replace(/^\s*```[^\n]*$/gm, "")));
  return needles.flatMap((needle, index) => {
    if (!needle || needles.indexOf(needle) !== needles.lastIndexOf(needle)) return [];
    const offset = content.indexOf(needle);
    const end = offset + needle.length;
    if (offset < 0 || !starts.has(offset) || !ends.has(end) || offset !== content.lastIndexOf(needle)) return [];
    return [{ index, first: rows[offset]!, last: rows[end - 1]! }];
  });
}

export function trackReplies(term: Terminal, host: HTMLElement, replies: TuiReply[], update: (positions: ReplyPosition[]) => void) {
  let frame = 0;
  let previous = "";
  const refresh = () => {
    frame = 0;
    const root = host.closest<HTMLElement>("[data-tui-terminal]");
    const screen = host.querySelector<HTMLElement>(".xterm-screen");
    if (!root || !screen) return;
    const rect = screen.getBoundingClientRect();
    const outer = root.getBoundingClientRect();
    const height = rect.height / term.rows;
    const buffer = term.buffer.active;
    const lines = Array.from({ length: term.rows }, (_, row) => buffer.getLine(buffer.viewportY + row)?.translateToString(true) ?? "");
    const positions = locateReplies(lines, replies).map((match) => ({ ...match,
      top: Math.max(0, rect.top - outer.top + (match.last + 0.5) * height - 11),
      left: rect.right - outer.left - 24
    })).filter(({ last, top, left }) => {
      if (left < 0 || top + 22 > outer.height || !height) return false;
      const column = Math.max(0, term.cols - Math.ceil(26 * term.cols / rect.width));
      for (let row = Math.max(0, last - Math.ceil(11 / height)); row <= Math.min(term.rows - 1, last + Math.ceil(11 / height)); row++) {
        if (buffer.getLine(buffer.viewportY + row)?.translateToString(true, column).trim()) return false;
      }
      return true;
    });
    const key = JSON.stringify(positions);
    if (previous !== key) { previous = key; update(positions); }
  };
  const schedule = () => { if (!frame) frame = requestAnimationFrame(refresh); };
  const subscriptions = [term.onScroll(schedule), term.onRender(schedule), term.onResize(schedule)];
  schedule();
  return () => { cancelAnimationFrame(frame); subscriptions.forEach((subscription) => subscription.dispose()); };
}
