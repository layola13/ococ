// Pure terminal logic for the PTY tab: ANSI/VT parsing into a
// cell grid, SGR colors, keyboard mapping, and the /api/pty
// websocket frame contract. Frame contract mirrors the
// existing web bundle (web/assets/app.js): text frames are
// output, binary frames starting with \0 carry {cursor} JSON
// meta, input is raw keys sent verbatim. No DOM here; the
// component renders termLines() spans.

const PALETTE = [
  "#3f3f46", "#ef4444", "#22c55e", "#eab308",
  "#3b82f6", "#d946ef", "#06b6d4", "#e4e4e7",
  "#71717a", "#f87171", "#4ade80", "#facc15",
  "#60a5fa", "#e879f9", "#22d3ee", "#fafafa",
];
export function color256(n) {
  n = Math.max(0, Math.min(255, n | 0));
  if (n < 16) return PALETTE[n];
  if (n >= 232) { const v = 8 + (n - 232) * 10; return `rgb(${v},${v},${v})`; }
  const c = n - 16, step = (v) => (v === 0 ? 0 : 55 + v * 40);
  return `rgb(${step(Math.floor(c / 36))},${step(Math.floor(c / 6) % 6)},${step(c % 6)})`;
}

const blankStyle = () => ({ fg: null, bg: null, bold: false, dim: false, italic: false, underline: false });
export function styleCss(st) {
  if (!st) return undefined;
  const css = {};
  if (st.fg) css.color = st.fg;
  if (st.bg) css.backgroundColor = st.bg;
  if (st.bold) css.fontWeight = 700;
  if (st.dim) css.opacity = 0.65;
  if (st.italic) css.fontStyle = "italic";
  if (st.underline) css.textDecoration = "underline";
  return Object.keys(css).length ? css : undefined;
}

const MAX_ROWS = 2000;
export function createTerm() {
  return { rows: [[]], row: 0, col: 0, style: blankStyle(), saved: null, pending: "" };
}
function ensureRow(term, r) { while (term.rows.length <= r) term.rows.push([]); }
function putChar(term, ch) {
  ensureRow(term, term.row);
  const line = term.rows[term.row];
  const wide = isWide(ch);
  while (line.length < term.col) line.push({ ch: " ", st: null });
  line[term.col] = { ch, st: { ...term.style } };
  if (wide) line[term.col + 1] = { ch: "", st: { ...term.style } };
  term.col += wide ? 2 : 1;
}
export function isWide(ch) {
  const cp = ch.codePointAt(0);
  return (cp >= 0x1100 && cp <= 0x115f) || (cp >= 0x2e80 && cp <= 0xa4cf)
    || (cp >= 0xac00 && cp <= 0xd7a3) || (cp >= 0xf900 && cp <= 0xfaff)
    || (cp >= 0xfe30 && cp <= 0xfe6f) || (cp >= 0xff00 && cp <= 0xff60)
    || (cp >= 0x20000 && cp <= 0x3fffd);
}
function applySgr(term, params) {
  const ps = params.length ? params : [0];
  for (let i = 0; i < ps.length; i++) {
    const p = ps[i];
    if (p === 0) term.style = blankStyle();
    else if (p === 1) term.style.bold = true;
    else if (p === 2) term.style.dim = true;
    else if (p === 3) term.style.italic = true;
    else if (p === 4) term.style.underline = true;
    else if (p === 22) { term.style.bold = false; term.style.dim = false; }
    else if (p === 23) term.style.italic = false;
    else if (p === 24) term.style.underline = false;
    else if (p >= 30 && p <= 37) term.style.fg = PALETTE[p - 30];
    else if (p >= 90 && p <= 97) term.style.fg = PALETTE[p - 90 + 8];
    else if (p >= 40 && p <= 47) term.style.bg = PALETTE[p - 40];
    else if (p >= 100 && p <= 107) term.style.bg = PALETTE[p - 100 + 8];
    else if (p === 39) term.style.fg = null;
    else if (p === 49) term.style.bg = null;
    else if ((p === 38 || p === 48) && ps[i + 1] === 5 && ps[i + 2] != null) {
      term.style[p === 38 ? "fg" : "bg"] = color256(ps[i + 2]); i += 2;
    } else if ((p === 38 || p === 48) && ps[i + 1] === 2 && ps[i + 4] != null) {
      term.style[p === 38 ? "fg" : "bg"] = `rgb(${ps[i + 2]},${ps[i + 3]},${ps[i + 4]})`; i += 4;
    }
  }
}
function applyCsi(term, params, priv, final) {
  const n = (i, d) => (params[i] == null || params[i] === 0 ? d : params[i]);
  ensureRow(term, term.row);
  const line = term.rows[term.row];
  switch (final) {
    case "m": if (!priv) applySgr(term, params); break;
    case "J": {
      const mode = params[0] || 0;
      if (mode === 2 || mode === 3) { term.rows = [[]]; term.row = 0; term.col = 0; }
      else if (mode === 0) { line.length = Math.min(line.length, term.col); term.rows.length = term.row + 1; }
      else if (mode === 1) {
        for (let r = 0; r < term.row; r++) term.rows[r] = [];
        for (let c = 0; c <= term.col && c < line.length; c++) line[c] = { ch: " ", st: null };
      }
      break;
    }
    case "K": {
      const mode = params[0] || 0;
      if (mode === 0) line.length = Math.min(line.length, term.col);
      else if (mode === 1) for (let c = 0; c <= term.col && c < line.length; c++) line[c] = { ch: " ", st: null };
      else if (mode === 2) term.rows[term.row] = [];
      break;
    }
    case "H": case "f": term.row = n(0, 1) - 1; term.col = n(1, 1) - 1; ensureRow(term, term.row); break;
    case "A": term.row = Math.max(0, term.row - n(0, 1)); break;
    case "B": term.row += n(0, 1); ensureRow(term, term.row); break;
    case "C": term.col += n(0, 1); break;
    case "D": term.col = Math.max(0, term.col - n(0, 1)); break;
    case "E": term.row += n(0, 1); term.col = 0; ensureRow(term, term.row); break;
    case "F": term.row = Math.max(0, term.row - n(0, 1)); term.col = 0; break;
    case "G": term.col = n(0, 1) - 1; break;
    case "d": term.row = n(0, 1) - 1; ensureRow(term, term.row); break;
    case "s": term.saved = { row: term.row, col: term.col }; break;
    case "u": if (term.saved) { term.row = term.saved.row; term.col = term.saved.col; } break;
    case "X": for (let c = term.col; c < term.col + n(0, 1) && c < line.length; c++) line[c] = { ch: " ", st: null }; break;
    case "P": line.splice(term.col, n(0, 1)); break;
    case "@": for (let k = 0; k < n(0, 1); k++) line.splice(term.col, 0, { ch: " ", st: null }); break;
    case "L": for (let k = 0; k < n(0, 1); k++) term.rows.splice(term.row, 0, []); break;
    case "M": term.rows.splice(term.row, n(0, 1)); if (!term.rows.length) term.rows = [[]]; break;
    default: break; // modes (?…h/l alt-screen etc.), scroll region: ignored
  }
}

// Feed one output chunk; incomplete escape sequences at the
// chunk tail are held in term.pending for the next chunk.
export function feedTerm(term, chunk) {
  const s = term.pending + String(chunk ?? "");
  term.pending = "";
  let i = 0;
  while (i < s.length) {
    const ch = s[i];
    if (ch === "\x1b") {
      const rest = s.slice(i);
      if (rest.length < 2) { term.pending = rest; break; }
      const kind = rest[1];
      if (kind === "[") {
        const m = rest.match(/^\x1b\[([0-9;?]*)([ -/]*)([@-~])/);
        if (!m) { if (rest.length < 32) { term.pending = rest; break; } i += 2; continue; }
        const priv = m[1].startsWith("?");
        const params = m[1].replace("?", "").split(";").map((x) => (x === "" ? null : parseInt(x, 10)));
        applyCsi(term, params.length === 1 && params[0] === null ? [] : params, priv, m[3]);
        i += m[0].length; continue;
      }
      if (kind === "]") { // OSC: title/hyperlink, ends BEL or ST
        const end = rest.search(/\x07|\x1b\\/);
        if (end === -1) { if (rest.length < 4096) { term.pending = rest; break; } i = s.length; continue; }
        i += end + (rest[end] === "\x07" ? 1 : 2); continue;
      }
      if (kind === "(" || kind === ")" || kind === "#" || kind === "%") {
        if (rest.length < 3) { term.pending = rest; break; }
        i += 3; continue;
      }
      if (kind === "7") term.saved = { row: term.row, col: term.col };
      else if (kind === "8" && term.saved) { term.row = term.saved.row; term.col = term.saved.col; }
      else if (kind === "c") { term.rows = [[]]; term.row = 0; term.col = 0; term.style = blankStyle(); }
      i += 2; continue;
    }
    if (ch === "\r") term.col = 0;
    else if (ch === "\n" || ch === "\x0b" || ch === "\x0c") { term.row++; ensureRow(term, term.row); }
    else if (ch === "\b" || ch === "\x7f") term.col = Math.max(0, term.col - 1);
    else if (ch === "\t") term.col = (Math.floor(term.col / 8) + 1) * 8;
    else if (ch >= " ") { const cp = String.fromCodePoint(s.codePointAt(i)); putChar(term, cp); i += cp.length; continue; }
    i++;
  }
  if (term.rows.length > MAX_ROWS) {
    const drop = term.rows.length - MAX_ROWS;
    term.rows.splice(0, drop); term.row = Math.max(0, term.row - drop);
  }
  return term;
}

// Render model: lines of {text, style} spans, trailing blanks
// trimmed, adjacent same-style cells merged.
export function termLines(term) {
  return term.rows.map((line) => {
    let end = line.length;
    while (end > 0 && (line[end - 1].ch === " " || line[end - 1].ch === "") && !line[end - 1].st?.bg) end--;
    const spans = [];
    for (let c = 0; c < end; c++) {
      const cell = line[c];
      if (cell.ch === "") continue; // wide-char continuation
      const key = cell.st ? JSON.stringify(cell.st) : "";
      const last = spans[spans.length - 1];
      if (last && last.key === key) last.text += cell.ch;
      else spans.push({ text: cell.ch, style: cell.st, key });
    }
    return spans.map(({ text, style }) => ({ text, style }));
  });
}
export const termText = (term) => termLines(term).map((l) => l.map((s) => s.text).join("")).join("\n");

// KeyboardEvent-like -> raw PTY input, or null to let the
// browser handle it (meta shortcuts, IME/dead keys).
const KEYMAP = {
  Enter: "\r", Backspace: "\x7f", Tab: "\t", Escape: "\x1b",
  ArrowUp: "\x1b[A", ArrowDown: "\x1b[B", ArrowRight: "\x1b[C", ArrowLeft: "\x1b[D",
  Home: "\x1b[H", End: "\x1b[F", PageUp: "\x1b[5~", PageDown: "\x1b[6~",
  Delete: "\x1b[3~", Insert: "\x1b[2~",
  F1: "\x1bOP", F2: "\x1bOQ", F3: "\x1bOR", F4: "\x1bOS",
  F5: "\x1b[15~", F6: "\x1b[17~", F7: "\x1b[18~", F8: "\x1b[19~",
  F9: "\x1b[20~", F10: "\x1b[21~", F11: "\x1b[23~", F12: "\x1b[24~",
};
export function keyToPty(e) {
  if (!e || e.metaKey || e.isComposing) return null;
  const key = e.key;
  if (key === "Tab" && e.shiftKey) return "\x1b[Z";
  if (KEYMAP[key]) return KEYMAP[key];
  if (e.ctrlKey && key.length === 1) {
    const up = key.toUpperCase();
    if (up >= "@" && up <= "_") return String.fromCharCode(up.charCodeAt(0) - 64);
    if (key === " ") return "\0";
    return null;
  }
  if (key.length === 1) return (e.altKey ? "\x1b" : "") + key;
  return null;
}

// WS frame -> {kind:"output",text} | {kind:"meta",cursor}.
// Accepts string, ArrayBuffer, or Uint8Array (tests).
export function parsePtyFrame(data) {
  if (typeof data === "string") return { kind: "output", text: data };
  const bytes = data instanceof Uint8Array ? data : new Uint8Array(data);
  if (bytes[0] === 0) {
    try { return { kind: "meta", cursor: JSON.parse(new TextDecoder().decode(bytes.slice(1))).cursor }; }
    catch { return { kind: "meta", cursor: null }; }
  }
  return { kind: "output", text: new TextDecoder().decode(bytes) };
}
export function ptyConnectUrl(loc, id, ticket, cursor) {
  const scheme = loc.protocol === "https:" ? "wss:" : "ws:";
  return `${scheme}//${loc.host}/api/pty/${encodeURIComponent(id)}/connect`
    + `?ticket=${encodeURIComponent(ticket)}&cursor=${cursor || 0}`;
}
export const clampSize = (cols, rows) => ({
  cols: Math.max(20, Math.min(500, Math.floor(cols) || 80)),
  rows: Math.max(5, Math.min(200, Math.floor(rows) || 24)),
});
export function estimateSize(widthPx, heightPx, charPx, linePx) {
  if (!widthPx || !heightPx || !charPx || !linePx) return clampSize(80, 24);
  return clampSize(Math.floor(widthPx / charPx), Math.floor(heightPx / linePx));
}

// --- Multi-tab terminal state machine (pure, no DOM/WS) ---
// Each tab owns an independent PTY session id, output buffer
// (createTerm), status and cursor; switching only changes
// activeKey, background tabs keep buffering. The component
// owns sockets keyed by tab.key and DELETEs only the closed
// tab's own id. Seq numbers are never reused, so titles stay
// distinguishable after closes.
export function createTermTabs() {
  return { tabs: [], activeKey: null, nextSeq: 1 };
}
export function addTermTab(state) {
  const seq = state.nextSeq++;
  const tab = {
    key: "term-" + seq, seq, id: null, term: createTerm(),
    status: "starting", error: null, cursor: 0, size: null,
    cwd: "", command: "", title: "",
  };
  state.tabs.push(tab);
  state.activeKey = tab.key;
  return tab;
}
export const findTermTab = (state, key) => state.tabs.find((x) => x.key === key) || null;
export const activeTermTab = (state) => findTermTab(state, state.activeKey);
export const isTabLive = (tab) => !!tab && (tab.status === "starting" || tab.status === "connected");
export function setTabSession(state, key, session) {
  const tab = findTermTab(state, key);
  if (!tab || !session) return null;
  tab.id = session.id || null;
  tab.cwd = session.cwd || "";
  tab.command = session.command || "";
  tab.title = session.title || "";
  if (session.size) tab.size = session.size;
  return tab;
}
export function setTabStatus(state, key, status, error) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  tab.status = status;
  if (error !== undefined) tab.error = error;
  return tab;
}
// A failed create/connect marks only its own tab; existing
// tabs keep their sessions, buffers and status.
export function failTermTab(state, key, error) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  tab.status = "error"; tab.error = error || null; tab.id = null;
  return tab;
}
// Retry reuses the same tab (same seq/title slot) with a
// fresh buffer; other tabs are untouched.
export function restartTermTab(state, key) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  tab.term = createTerm(); tab.status = "starting"; tab.error = null;
  tab.id = null; tab.cursor = 0; tab.cwd = ""; tab.command = ""; tab.title = "";
  state.activeKey = tab.key;
  return tab;
}
// Output routes strictly by tab key; frames for a closed
// (removed) tab are dropped, never resurrect it.
export function feedTab(state, key, text) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  feedTerm(tab.term, text);
  return tab;
}
export function tabFrame(state, key, frame) {
  const tab = findTermTab(state, key);
  if (!tab || !frame) return null;
  if (frame.kind === "meta") { if (frame.cursor != null) tab.cursor = frame.cursor; }
  else feedTerm(tab.term, frame.text);
  return tab;
}
export function selectTermTab(state, key) {
  if (!findTermTab(state, key)) return activeTermTab(state);
  state.activeKey = key;
  return activeTermTab(state);
}
// Removes and returns the tab (component closes its socket
// and DELETEs tab.id). Closing the active tab activates the
// right neighbor, else the left, else the empty state.
export function closeTermTab(state, key) {
  const idx = state.tabs.findIndex((x) => x.key === key);
  if (idx === -1) return null;
  const [removed] = state.tabs.splice(idx, 1);
  if (state.activeKey === key) {
    const next = state.tabs[idx] || state.tabs[idx - 1] || null;
    state.activeKey = next ? next.key : null;
  }
  return removed;
}
const baseName = (p) => {
  const parts = String(p || "").split(/[\\/]/).filter(Boolean);
  return parts.length ? parts[parts.length - 1] : "";
};
// Title from what the backend actually returned: seq plus
// cwd basename, else command basename, else seq alone.
export function termTabTitle(tab, label) {
  const suffix = baseName(tab && tab.cwd) || baseName(tab && tab.command);
  return label + " " + (tab ? tab.seq : "") + (suffix ? " · " + suffix : "");
}
