import { useEffect, useRef, useState } from "react";
import { Box, Typography } from "@mui/material";
// xterm 5 needs its stylesheet for the screen/rows/viewport layers to have any
// layout. Without it the PTY still runs and bytes still flow into the buffer,
// but nothing paints — the exact "chip says running, viewport is blank" bug.
// The standalone desktop terminal window loads this via desktop/terminal.html;
// the embedded right-panel terminal must load it in the web bundle instead.
import "xterm/css/xterm.css";
import { subscribePtyTerminal } from "../ptyDataBus";
import { createPtyLayout, fitColumnsToViewport } from "../app/terminal/ptyLayout";
import { terminalTextContrast, useTerminalTheme } from "../app/terminal/terminalTheme";
import { createBufferSearch, registerPtyTerminalHandle } from "../ptyTerminalRegistry";
import { trackReplies } from "../app/terminal/tuiReplyPositions";
import { pasteTerminalText, terminalCopyKey } from "../app/terminal/paneClipboard";
import { captureTerminalImagePaste, isBrowserTerminalPasteKey, terminalDropImageMime, terminalImagePathPaste, uploadTerminalFile, uploadTerminalImage } from "../app/terminal/terminalImagePaste";
import { bindTerminalFileDrop } from "../app/terminal/terminalFileDrop";
import { Snackbar } from "@mui/material";

type Props = {
  terminalId: string;
  cwd: string;
  exited: boolean;
  exitCode?: number;
  onWrite: (terminalId: string, data: string) => void;
  onResize: (terminalId: string, size: { cols: number; rows: number }) => void;
  onLoadTail: (terminalId: string) => Promise<string>;
  /** Mouse-reporting mode the PTY has enabled server-side, so a remount can restore it. */
  onLoadMouseMode?: (terminalId: string) => Promise<string | null>;
  hideHeader?: boolean;
  nativeTui?: boolean;
  cliBackend?: string;
  sessionToken?: string | null;
  inputEnabled?: boolean;
  windowsPty?: import("xterm").IWindowsPty;
  /** Grab the keyboard on mount. False for background split panes: only the focused pane may own input. */
  autoFocus?: boolean;
};

const ALT_ENTER_RE = /\x1b\[\?(47|1047|1049)h|\x9b\?(47|1049|1047)h/g;
const ALT_EXIT_RE = /\x1b\[\?(47|1047|1049)l|\x9b\?(47|1049|1047)l/g;
// A tail slice is byte-blind: it may cut a sequence in half. Strip a trailing
// fragment so the fresh emulator never prints half a CSI/OSC literally.
const TRAILING_PARTIAL_RES = [
  /\x1b$/,
  /\x9b$/,
  /\x1b\[[0-9;?]*$/,
  /\x9b[0-9;?]*$/,
  /\x1b\][^\x07\x1b]*$/,
  /\x9b\][^\x07\x1b]*$/,
  /\x1b[#()%][0-9A-Z]?$/,
];

/** Drop a trailing incomplete escape sequence (repeat: `\x1b` + `\x1b[` can split twice). */
function cutTrailingPartialEscape(text: string): string {
  let current = text;
  for (let i = 0; i < 3; i += 1) {
    const next = TRAILING_PARTIAL_RES.reduce((acc, re) => acc.replace(re, ""), current);
    if (next === current) return current;
    current = next;
  }
  return current;
}

export interface SanitizedPtyTail {
  /** Replay-safe bytes for a fresh emulator. */
  text: string;
  /** True when dead fullscreen residue was cut: force the normal buffer after replay. */
  exitAltScreen: boolean;
}

/**
 * Make a scrollback tail safe to replay into a fresh xterm (remounts, tab
 * switches). Two hazards, both observed in production:
 * 1. The slice can cut an escape sequence in half; the orphaned continuation
 *    then prints as literal garbage (e.g. a `0MMMM…` line).
 * 2. A killed fullscreen app (top/vim/codex) leaves an alt-screen enter
 *    without its exit; replaying it parks the fresh emulator in the alt
 *    buffer, so the normal screen stays blank and the cursor looks frozen.
 *    Shell output *after* the unmatched enter proves the TUI is dead — cut
 *    the residue and force the normal buffer. A tail that *ends* inside the
 *    frame (no trailing newline) is a still-running TUI: replay it as-is so
 *    the emulator rejoins the alt-screen and live bytes keep working.
 */
export function sanitizePtyTailForReplay(tail: string, liveTui = false): SanitizedPtyTail {
  if (!tail) return { text: "", exitAltScreen: false };
  if (liveTui) return { text: tail, exitAltScreen: false };
  const text = cutTrailingPartialEscape(tail);
  const enters = [...text.matchAll(ALT_ENTER_RE)];
  if (enters.length === 0) return { text, exitAltScreen: false };
  const exits = [...text.matchAll(ALT_EXIT_RE)].length;
  if (enters.length <= exits) return { text, exitAltScreen: false };
  const firstUnmatched = enters[exits]!;
  const after = text.slice(firstUnmatched.index + firstUnmatched[0].length);
  if (!after.includes("\n")) {
    // Still-running TUI: keep the frame, the emulator rejoins alt-screen.
    return { text, exitAltScreen: false };
  }
  // Dead fullscreen residue: cut it and pin the normal buffer afterwards.
  return { text: cutTrailingPartialEscape(text.slice(0, firstUnmatched.index)), exitAltScreen: true };
}

const FORCE_NORMAL_BUFFER = "\x1b[?1049l\x1b[?1047l\x1b[?47l";

/**
 * Mouse-reporting modes a full-screen TUI enables once at startup
 * (`CSI ? 1000h`, `1002h`, `1003h`, `1005h`, `1006h`, `1015h`).
 *
 * xterm only forwards clicks and wheel events to the PTY while one of these is
 * active (Terminal.bindMouse -> CoreMouseService), so a fresh emulator that
 * replays only a scrollback tail can still *render* the TUI while every click
 * is swallowed: the tail slice taken on remount usually no longer contains the
 * startup `h` sequence. Typing keeps working because keyboard input does not
 * depend on this mode, which is exactly the reported "buttons do nothing, text
 * still works" symptom.
 */
const MOUSE_MODE_RE = /\x1b\[\?([\d;]+)([hl])/g;
const MOUSE_MODES = new Set(["1000", "1002", "1003", "1005", "1006", "1015"]);

/**
 * Apply every mouse-mode set/reset in `text` to `modes`.
 * TUIs emit combined forms like `CSI ? 1003;1006h` (motion tracking + SGR
 * encoding), so a single mode id is not enough. Returns true when the text
 * said anything about the mouse at all.
 */
function applyMouseModes(modes: Set<string>, text: string): boolean {
  let touched = false;
  for (const match of text.matchAll(MOUSE_MODE_RE)) {
    const ids = match[1]!.split(";").filter((id) => MOUSE_MODES.has(id));
    if (!ids.length) continue;
    touched = true;
    for (const id of ids) {
      if (match[2] === "h") modes.add(id);
      else modes.delete(id);
    }
  }
  return touched;
}

const joinModes = (modes: Set<string>): string | null => modes.size ? [...modes].sort().join(";") : null;

/**
 * Last mouse-reporting state in a byte stream.
 * Returns e.g. `"1003;1006"` when enabled, `null` when the stream explicitly
 * disabled the mouse, and `undefined` when the stream says nothing about it.
 */
export function lastMouseMode(text: string): string | null | undefined {
  const modes = new Set<string>();
  return applyMouseModes(modes, text) ? joinModes(modes) : undefined;
}

/**
 * Mouse mode a fresh emulator must re-enter after replaying `tail`.
 * `liveChunks` arrived after the tail snapshot, so they win over it.
 */
export function resolveReplayMouseMode(tail: string, liveChunks: readonly string[] = []): string | null {
  const modes = new Set<string>();
  applyMouseModes(modes, tail);
  for (const chunk of liveChunks) applyMouseModes(modes, chunk);
  return joinModes(modes);
}

/** Re-enter a mouse mode recorded earlier (the tail replay may have cut it). */
export function mouseModeSequence(mode: string | null): string {
  return mode ? `\x1b[?${mode}h` : "";
}

/**
 * Resident-terminal view (orca-style): a real xterm.js emulator bound to a
 * server-owned PTY. Raw bytes flow straight into the emulator — colors,
 * cursor movement, alt-screen (top/vim) all render natively.
 * Keystrokes (including Ctrl+C) go straight to the PTY; the kernel's job
 * control delivers SIGINT, so no special-case interrupt handling is needed.
 *
 * xterm is dynamically imported so SSR / static render stays a placeholder.
 */
export function PtyTerminalView({ terminalId, cwd, exited, exitCode, onWrite, onResize, onLoadTail, onLoadMouseMode, hideHeader = false, nativeTui = false, cliBackend, sessionToken, inputEnabled = true, windowsPty, autoFocus = true, fontSize = 12, scrollback = 5000 }: Props & { fontSize?: number; scrollback?: number }) {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const { colors, mode } = useTerminalTheme();
  const paletteRef = useRef({ colors, mode });
  paletteRef.current = { colors, mode };
  const terminalRef = useRef<import("xterm").Terminal | null>(null);
  useEffect(() => {
    const term = terminalRef.current;
    if (term) {
      term.options.theme = colors;
      term.options.minimumContrastRatio = terminalTextContrast(mode, cliBackend);
      term.refresh(0, term.rows - 1);
    }
  }, [colors, mode, cliBackend]);
  const [loadError, setLoadError] = useState(false);
  const [copyError, setCopyError] = useState("");
  const exitedRef = useRef(exited);
  exitedRef.current = exited;
  const callbacksRef = useRef({ onWrite, onResize, onLoadTail, onLoadMouseMode, sessionToken, inputEnabled });
  callbacksRef.current = { onWrite, onResize, onLoadTail, onLoadMouseMode, sessionToken, inputEnabled };
  const fontSizeRef = useRef(fontSize);
  const autoFocusRef = useRef(autoFocus);
  autoFocusRef.current = autoFocus;
  const applyFontSize = useRef<((size: number) => void) | null>(null);
  useEffect(() => {
    fontSizeRef.current = fontSize;
    applyFontSize.current?.(fontSize);
  }, [fontSize]);

  useEffect(() => {
    let disposed = false;
    let unsubscribe: (() => void) | null = null;
    let unregisterHandle: (() => void) | null = null;
    let layout: ReturnType<typeof createPtyLayout> | undefined;
    let removeImagePaste: (() => void) | undefined;
    let removeFileDrop: (() => void) | undefined;
    const imageUploads = new AbortController();

    (async () => {
      const [{ Terminal }, { FitAddon }] = await Promise.all([import("xterm"), import("@xterm/addon-fit")]);
      if (disposed || !hostRef.current) return;
      const term = new Terminal({
        cursorBlink: true,
        cursorStyle: "block",
        cursorInactiveStyle: "outline",
        fontSize: fontSizeRef.current,
        ...(windowsPty ? { windowsPty } : {}),
        lineHeight: 1,
        fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Consolas, "Cascadia Mono", "JetBrains Mono", "Fira Code", monospace, "Segoe UI Emoji", "Noto Color Emoji"',
        scrollback,
        // A bold placeholder must stay its own (muted) color instead of being
        // promoted to the bright palette, which rendered it as white text on
        // top of the caret.
        drawBoldTextInBrightColors: false,
        minimumContrastRatio: terminalTextContrast(paletteRef.current.mode, cliBackend),
        theme: paletteRef.current.colors
      });
      const fit = new FitAddon();
      term.loadAddon(fit);
      term.open(hostRef.current);
      term.attachCustomKeyEventHandler((event) => nativeTui && isBrowserTerminalPasteKey(event) ? false : terminalCopyKey(event, () => term.getSelection(), setCopyError));
      terminalRef.current = term;
      layout = createPtyLayout(term, hostRef.current, () => {
        const proposed = fit.proposeDimensions();
        // FitAddon assumes a 14px scrollbar; measure the real viewport instead so
        // the canvas never covers the scrollbar and no dead strip is left over.
        // `_core` is xterm's internal surface (the FitAddon reads it the same way).
        const cellWidth = (term as unknown as { _core?: { _renderService?: { dimensions?: { css?: { cell?: { width?: number } } } } } })
          ._core?._renderService?.dimensions?.css?.cell?.width ?? 0;
        return fitColumnsToViewport(proposed, term.element?.querySelector<HTMLElement>(".xterm-viewport"), cellWidth);
      }, (grid) => callbacksRef.current.onResize(terminalId, grid));
      applyFontSize.current = (size) => {
        term.options.fontSize = size;
        layout?.schedule();
      };
      try {
        // VSCode 形态：挂载即聚焦，键盘直接进 shell，不经过底部输入行。
        // 分屏的后台窗格不得抢焦点，否则两个 TUI 会争同一份键盘输入。
        if (autoFocusRef.current) term.focus();
      } catch {
        // 无头/测试环境没有焦点概念，忽略。
      }
      // Subscribe BEFORE loading the tail. Any live bytes that arrive while
      // the scrollback RPC is in flight are buffered, then flushed in order
      // right after the replay — otherwise a fast shell's prompt/output is
      // silently dropped and the viewport stays blank.
      let replaying = true;
      const pendingChunks: string[] = [];
      let exitedDuringReplay = false;
      let replayExitCode: number | undefined;
      // The tail is only the last 64KB of a long-running TUI. Mouse-reporting
      // modes are enabled once at startup, so the replay usually misses them and
      // xterm stops forwarding clicks/wheel while keyboard input keeps working.
      // The pending live chunks are kept until after the replay, so their mode
      // sequences can be restored together with the tail's.
      const flushPending = (): void => {
        if (replaying) return;
        for (const chunk of pendingChunks) {
          try {
            term.write(chunk);
          } catch {
            // Ignore writes racing disposal.
          }
        }
        pendingChunks.length = 0;
      };
      unsubscribe = subscribePtyTerminal(
        terminalId,
        (chunk) => {
          if (replaying) {
            pendingChunks.push(chunk);
            return;
          }
          try {
            term.write(chunk);
          } catch {
            // Ignore writes racing disposal.
          }
        },
        (code) => {
          exitedDuringReplay = true;
          replayExitCode = code;
          if (replaying) return;
          try {
            term.write(`\r\n— shell exited (code ${replayExitCode}) —\r\n`);
          } catch {
            // Ignore writes racing disposal.
          }
        }
      );
      try {
        const tail = await callbacksRef.current.onLoadTail(terminalId);
        // Authoritative server-side mode: the tail may predate the startup
        // sequence. Undefined means "unknown", so fall back to the byte stream.
        const servedMouseMode = await callbacksRef.current.onLoadMouseMode?.(terminalId).catch(() => undefined);
        if (!disposed && tail) {
          const replay = sanitizePtyTailForReplay(tail, nativeTui && !exited && !exitedDuringReplay);
          if (replay.text) term.write(replay.text);
          // Dead fullscreen residue was cut above; make sure the fresh
          // emulator sits in the normal buffer instead of a stale alt-screen.
          if (replay.exitAltScreen) term.write(FORCE_NORMAL_BUFFER);
          // Re-enter the mouse mode the TUI had enabled, otherwise clicks and
          // wheel stop reaching it once the replay no longer contains the
          // startup sequence (typing keeps working, which hides the cause).
          const mouseMode = servedMouseMode === undefined ? resolveReplayMouseMode(replay.text, pendingChunks) : servedMouseMode;
          if (!exitedDuringReplay) term.write(mouseModeSequence(mouseMode));
        }
      } catch {
        // Scrollback is best-effort; live bytes still stream in.
      }
      if (disposed) return;
      replaying = false;
      flushPending();
      try { if (autoFocusRef.current) term.focus(); } catch { /* ignore */ }
      layout.schedule();
      if (exitedDuringReplay) {
        try {
          term.write(`\r\n— shell exited (code ${replayExitCode}) —\r\n`);
        } catch {
          // Ignore writes racing disposal.
        }
      }
      term.onData((data) => {
        callbacksRef.current.onWrite(terminalId, data);
      });
      const search = createBufferSearch(term);
      const writable = () => !disposed && !exitedDuringReplay && !exitedRef.current && callbacksRef.current.inputEnabled;
      const insertAttachments = async (entries: Array<{ file: File; clipboard?: boolean } | { path: string; image: boolean }>, stillCurrent: () => boolean) => {
        const token = callbacksRef.current.sessionToken;
        const canPaste = () => writable() && autoFocusRef.current && stillCurrent() && callbacksRef.current.sessionToken === token;
        if (!token || !canPaste()) throw new Error("终端不可用，未添加附件。");
        if (entries.length > 4) throw new Error("终端一次最多添加 4 个附件。");
        const saved: { path: string; image: boolean }[] = [];
        for (const entry of entries) {
          if (!canPaste()) throw new Error("终端或会话已变化，已取消添加附件。");
          if ("path" in entry) { saved.push(entry); continue; }
          const mime = terminalDropImageMime(entry.file);
          const file = mime && mime !== entry.file.type ? new File([entry.file], entry.file.name, { type: mime }) : entry.file;
          const path = await (entry.clipboard ? uploadTerminalImage(file, token, imageUploads.signal) : uploadTerminalFile(file, token, imageUploads.signal));
          saved.push({ path, image: Boolean(mime) });
        }
        if (!canPaste()) throw new Error("终端或会话已变化，已取消添加附件。");
        let fileReference = false;
        const pastes = saved.map(({ path, image }) => terminalImagePathPaste(cliBackend, path, term.modes.bracketedPasteMode, image));
        for (const paste of pastes) {
          pasteTerminalText(term, paste.text);
          fileReference ||= paste.fileReference;
        }
        if (fileReference) setCopyError("已插入附件的文件路径。若 CLI 没有显示附件，请在提示词中让它读取该文件。");
      };
      const pasteImages = nativeTui ? (images: File[], stillCurrent = () => true) => insertAttachments(images.map((file) => ({ file, clipboard: true })), stillCurrent) : undefined;
      const host = hostRef.current!;
      if (pasteImages) {
        const hasFocus = () => term.element?.contains(host.ownerDocument.activeElement) === true;
        const reportError = (error: unknown) => {
          if (!disposed) setCopyError(error instanceof Error ? error.message : String(error));
        };
        const onPaste = (event: ClipboardEvent) => captureTerminalImagePaste(event, (images) => {
          void pasteImages(images, hasFocus).catch(reportError);
        });
        host.addEventListener("paste", onPaste, true);
        removeImagePaste = () => host.removeEventListener("paste", onPaste, true);
        removeFileDrop = bindTerminalFileDrop(host, {
          writable: () => writable() && autoFocusRef.current && Boolean(callbacksRef.current.sessionToken),
          highlight: (active) => { host.toggleAttribute("data-terminal-drop-active", active); },
          drop: ({ files, workspace }) => {
            term.focus();
            void insertAttachments(workspace ? [{ path: workspace.path, image: workspace.kind === "image" }] : files.map((file) => ({ file })), hasFocus).catch(reportError);
          },
          error: reportError
        });
      }
      unregisterHandle = registerPtyTerminalHandle(terminalId, {
        trackReplies: (replies, update) => trackReplies(term, hostRef.current!, replies, update),
        selection: () => term.getSelection(),
        writable,
        paste: (text) => pasteTerminalText(term, text),
        pasteImages,
        findNext: search.findNext,
        findPrevious: search.findPrevious,
        clearSearchDecorations: () => term.clearSelection(),
        clear: () => term.clear(),
        focus: () => {
          try {
            term.focus();
          } catch {
            // Headless/test environments have no focus concept.
          }
        }
      });
    })().catch((error) => {
      // Surface load failures instead of silently leaving a blank viewport.
      console.error("[PtyTerminalView] failed to initialize xterm:", error);
      if (!disposed) setLoadError(true);
    });

    return () => {
      disposed = true;
      imageUploads.abort();
      removeImagePaste?.();
      removeFileDrop?.();
      applyFontSize.current = null;
      layout?.dispose();
      unsubscribe?.();
      unregisterHandle?.();
      terminalRef.current?.dispose();
      terminalRef.current = null;
    };
  }, [terminalId, scrollback, nativeTui, cliBackend, windowsPty?.backend, windowsPty?.buildNumber]);

  return (
    <Box
      sx={{
        height: "100%",
        minHeight: 160,
        overflow: "hidden",
        bgcolor: colors.background,
        borderRadius: 1,
        p: 1,
        cursor: "text"
      }}
      onClick={() => hostRef.current?.querySelector("textarea")?.focus()}
    >
      {!hideHeader && (
        <Typography
          variant="caption"
          sx={{ display: "block", color: colors.brightBlack, fontFamily: "monospace", mb: 0.5 }}
        >
          {exited ? `— shell exited${exitCode === undefined ? "" : ` (code ${exitCode})`} —` : cwd}
        </Typography>
      )}
      {loadError ? (
        <Typography variant="body2" sx={{ color: colors.red ?? "#ff8a80", fontFamily: "monospace", p: 1 }}>
          Terminal failed to load. Rebuild the web assets and reload.
        </Typography>
      ) : null}
      <Snackbar open={!!copyError} message={copyError} onClose={() => setCopyError("")} autoHideDuration={5000} />
      <Box ref={hostRef} data-testid="pty-terminal-view" data-terminal-id={terminalId} sx={{
        height: hideHeader ? "100%" : "calc(100% - 22px)",
        minHeight: 120,
        "&[data-terminal-drop-active]": { outline: "2px solid", outlineColor: "primary.main", outlineOffset: -2 },
        // xterm.css sizes `.xterm` to its content, not to the host: the leftover
        // of the integer row division then leaves the viewport/scrollbar track
        // short of the container bottom.
        "& .xterm": { width: "100%", height: "100%" },
        // The global 8px scrollbar (2px border => ~4px grab area) is too thin to
        // drag reliably inside a terminal, and the canvas sits above it.
        "& .xterm .xterm-viewport": {
          scrollbarWidth: "auto",
          scrollbarColor: `${colors.brightBlack} ${colors.background}`,
          "&::-webkit-scrollbar": { width: 14, height: 14 },
          "&::-webkit-scrollbar-thumb": { backgroundColor: colors.brightBlack, borderRadius: 999, border: `2px solid ${colors.background}` },
          "&::-webkit-scrollbar-track": { backgroundColor: colors.background }
        }
      }} />
    </Box>
  );
}
