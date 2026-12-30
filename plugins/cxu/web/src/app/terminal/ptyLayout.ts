import { PTY_GRID_LIMITS } from "@codex-ui/shared";
import type { Terminal } from "xterm";

type Grid = { cols: number; rows: number };

export function fitPtyGrid(proposed: Grid | undefined): Grid | undefined {
  if (!proposed || !Number.isFinite(proposed.cols) || !Number.isFinite(proposed.rows)) return;
  return {
    cols: Math.max(PTY_GRID_LIMITS.minCols, Math.min(PTY_GRID_LIMITS.maxCols, Math.floor(proposed.cols))),
    rows: Math.max(PTY_GRID_LIMITS.minRows, Math.min(PTY_GRID_LIMITS.maxRows, Math.floor(proposed.rows)))
  };
}

/**
 * FitAddon always subtracts a fixed 14px for the scrollbar, but browsers do not
 * agree on that number: a classic GTK/Firefox scrollbar is ~17px (the canvas
 * then paints over it, and since `.xterm-screen` comes after `.xterm-viewport`
 * in the DOM the scrollbar becomes unclickable), while a thin or overlay
 * scrollbar is narrower (leaving a dead strip on the right that looks like the
 * terminal "doesn't fill" the container).
 *
 * `.xterm-viewport` is the element that actually owns the scrollbar, so its
 * clientWidth is the exact content width left for the grid. Deriving the
 * column count from it keeps the canvas off the scrollbar and fills the
 * remaining width, on every platform and for both classic and overlay bars.
 */
export function fitColumnsToViewport(proposed: Grid | undefined, viewport: { clientWidth: number } | null | undefined, cellWidth: number): Grid | undefined {
  if (!proposed || !viewport || !(cellWidth > 0) || !Number.isFinite(viewport.clientWidth)) return proposed;
  const cols = Math.floor(viewport.clientWidth / cellWidth);
  // A hidden/collapsed viewport measures 0: keep the addon's proposal.
  return cols >= 2 ? { cols, rows: proposed.rows } : proposed;
}

export function syncPtyCursor(term: Pick<Terminal, "element" | "textarea">) {
  const screen = term.element?.querySelector<HTMLElement>(".xterm-screen");
  const cursor = screen?.querySelector<HTMLElement>(".xterm-cursor");
  if (!screen || !cursor || !term.textarea || screen.querySelector(".composition-view.active")) return;
  const bounds = screen.getBoundingClientRect();
  const cell = cursor.getBoundingClientRect();
  if (!cell.height || !cell.width) return;
  term.textarea.style.left = `${cell.left - bounds.left}px`;
  term.textarea.style.top = `${cell.top - bounds.top}px`;
  term.textarea.style.height = term.textarea.style.lineHeight = `${cell.height}px`;
  term.textarea.style.width = `${cell.width}px`;
}

export function createPtyLayout(term: Terminal, host: HTMLElement, propose: () => Grid | undefined, send: (grid: Grid) => void) {
  let last: Grid | undefined;
  let disposed = false;
  let resizeTimer: ReturnType<typeof setTimeout> | undefined;
  let redrawTimer: ReturnType<typeof setTimeout> | undefined;
  let afterRender: ReturnType<Terminal["onRender"]> | undefined;
  let resizing = false;
  const redraw = () => {
    clearTimeout(redrawTimer);
    redrawTimer = setTimeout(() => {
      resizing = false;
      afterRender?.dispose();
      afterRender = term.onRender(() => {
        afterRender?.dispose();
        syncPtyCursor(term);
      });
      term.refresh(0, term.rows - 1);
    }, 80);
  };
  const parsed = term.onWriteParsed(() => { if (resizing) redraw(); });
  const fit = () => {
    if (disposed || host.ownerDocument.hidden || host.clientWidth < 50 || host.clientHeight < 50) return;
    const grid = fitPtyGrid(propose());
    if (!grid) return;
    const active = term.buffer.active;
    const atBottom = active.viewportY === active.baseY;
    if (term.cols !== grid.cols || term.rows !== grid.rows) {
      term.resize(grid.cols, grid.rows);
      if (atBottom && active.viewportY !== active.baseY) term.scrollToBottom();
    }
    if (!last || last.cols !== grid.cols || last.rows !== grid.rows) {
      last = grid;
      send(grid);
    }
    resizing = true;
    redraw();
  };
  const schedule = () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(() => {
      if (!disposed) term.write("", fit);
    }, 60);
  };
  const observer = typeof ResizeObserver === "undefined" ? undefined : new ResizeObserver(schedule);
  observer?.observe(host);
  host.ownerDocument.addEventListener("visibilitychange", schedule);
  fit();
  return {
    schedule,
    dispose() {
      disposed = true;
      clearTimeout(resizeTimer);
      clearTimeout(redrawTimer);
      parsed.dispose();
      afterRender?.dispose();
      observer?.disconnect();
      host.ownerDocument.removeEventListener("visibilitychange", schedule);
    }
  };
}
