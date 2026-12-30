import { useEffect, useRef, useState } from "react";
import { Box, Button, CircularProgress, Stack, Typography } from "@mui/material";
import RestartAltIcon from "@mui/icons-material/RestartAlt";
import WebAssetIcon from "@mui/icons-material/WebAsset";

import { PtyTerminalView } from "./PtyTerminalView";
import { subscribePtyTerminal } from "../ptyDataBus";
import { loadTerminalPreferences, saveTerminalPreferences } from "../app/terminal/terminalPreferences";
import { forgetStandaloneTerminalPtyId, getStandaloneTerminalPtyId, setStandaloneTerminalPtyId } from "../app/terminal/standaloneTerminalTabs";
import { useTerminalTheme } from "../app/terminal/terminalTheme";
import { formatErrorText } from "../app/workbench/appUtils";
import type { CodexSocketClient } from "../state/codexClient";
import type { TranslateFn } from "../i18n";

type Phase =
  | { phase: "waiting-workspace" }
  | { phase: "launching" }
  | { phase: "error"; message: string }
  | { phase: "running" | "exited"; terminalId: string; exitCode?: number };

export interface ThreadTerminalViewProps {
  sessionToken?: string | null;
  /** Owning thread when toggled onto an existing conversation; null for a standalone terminal. */
  threadId: string | null;
  /**
   * Navigation-tab identity of a standalone empty terminal. Each tab owns
   * exactly one shell: reattaching is keyed by tab id, never by cwd, so two
   * empty terminals in the same workspace never share a PTY.
   */
  standaloneTabId?: string | null;
  cwd: string;
  /** False while a workspace is unconfirmed: no PTY may be created yet. */
  readyToStart: boolean;
  /** False for background split panes: renders and streams, never grabs the keyboard. */
  focused?: boolean;
  client: CodexSocketClient;
  t: TranslateFn;
  onWritePty: (terminalId: string, data: string) => void;
  onResizePty: (terminalId: string, size: { cols: number; rows: number }) => void;
  onLoadPtyTail: (terminalId: string) => Promise<string>;
  onLoadPtyMouseMode?: (terminalId: string) => Promise<string | null>;
  onKillPty: (terminalId: string) => void;
  /** Leave the terminal: back to the web waterfall (standalone: a fresh new-chat draft). */
  onSwitchToWeb: (threadId: string | null) => void | Promise<void>;
}

function asRecord(value: unknown): Record<string, unknown> {
  return value && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : {};
}

/**
 * Standalone plain-shell terminal for the center panel. It is NOT a
 * conversation: no thread is created, nothing is persisted to history,
 * and no CLI is loaded — `terminal/create` is called with no `command`
 * argv (and no threadId for the standalone case), so the server spawns
 * its default login shell only. The shell stays resident server-side
 * across unmounts; a client-side registry keyed by navigation tab id
 * lets reopening that tab reattach to its own shell, while every new
 * tab spawns a fresh PTY (never a global one-per-cwd singleton). When
 * toggled onto an existing thread it binds by threadId (terminal/list
 * reattach) but still creates no new conversation.
 */
const standaloneTerminalIds = new Map<string, string>();

function existingTerminal(entries: readonly unknown[], threadId: string | null, cwd: string, standaloneTabId?: string | null): string | null {
  const isPlainRunningShell = (entry: unknown) => {
    const record = asRecord(entry);
    return record.status === "running" && !record.commandBackend && !record.commandLabel && typeof record.id === "string";
  };
  if (threadId) {
    const hit = entries.find((entry) => asRecord(entry).threadId === threadId && isPlainRunningShell(entry));
    return hit ? (asRecord(hit).id as string) : null;
  }
  if (standaloneTabId) {
    const registeredId = getStandaloneTerminalPtyId(standaloneTabId);
    if (!registeredId) return null;
    const hit = entries.find((entry) => asRecord(entry).id === registeredId && isPlainRunningShell(entry));
    if (!hit) {
      forgetStandaloneTerminalPtyId(standaloneTabId, registeredId);
      return null;
    }
    return registeredId;
  }
  const registeredId = standaloneTerminalIds.get(cwd);
  if (!registeredId) return null;
  const hit = entries.find((entry) => asRecord(entry).id === registeredId && isPlainRunningShell(entry));
  if (!hit) {
    standaloneTerminalIds.delete(cwd);
    return null;
  }
  return registeredId;
}
export function ThreadTerminalView(props: ThreadTerminalViewProps) {
  const { threadId, standaloneTabId = null, cwd, readyToStart, t, focused = true, onWritePty, onResizePty, onLoadPtyTail, onKillPty, onSwitchToWeb } = props;
  const [phase, setPhase] = useState<Phase>({ phase: "launching" });
  const { colors } = useTerminalTheme();
  const [fontSize, setFontSize] = useState(() => loadTerminalPreferences().fontSize);
  const [launchNonce, setLaunchNonce] = useState(0);
  const [switchingToWeb, setSwitchingToWeb] = useState(false);
  const restartIdRef = useRef<string | null>(null);
  const callbacksRef = useRef(props);
  callbacksRef.current = props;

  useEffect(() => {
    if (!threadId && !readyToStart) {
      setPhase({ phase: "waiting-workspace" });
      return;
    }
    let cancelled = false;
    let cleanup: (() => void) | null = null;

    (async () => {
      setPhase((current) => current.phase === "running" && threadId ? current : { phase: "launching" });
      try {
        const active = callbacksRef.current;
        const restartTerminalId = restartIdRef.current;
        restartIdRef.current = null;
        if (restartTerminalId) {
          active.onKillPty(restartTerminalId);
          if (standaloneTerminalIds.get(active.cwd) === restartTerminalId) standaloneTerminalIds.delete(active.cwd);
          if (active.standaloneTabId) forgetStandaloneTerminalPtyId(active.standaloneTabId, restartTerminalId);
        }
        // Reattach: the shell survives unmounts/tab switches server-side.
        // Thread-bound: find by threadId. Standalone: find by this tab's
        // own registered PTY id (unbound shells cannot be told apart from
        // right-panel terminals via terminal/list, and cwd must never be
        // the identity — two tabs may share a workspace).
        // Plain shells only — commandBackend/commandLabel mark CLI TUI
        // PTYs, which must never be reused as an empty terminal.
        let terminalId: string | null = null;
        if (!restartTerminalId) {
          const listed = await active.client.rpc("terminal/list", {}).catch(() => null);
          const entries = Array.isArray(listed) ? listed : [];
          terminalId = existingTerminal(entries, threadId, active.cwd, active.standaloneTabId);
        }
        if (cancelled) return;
        if (!terminalId) {
          // No `command` argv, no threadId (standalone): the server spawns
          // its default login shell only. This is the whole point of the
          // mode — no conversation, no CLI loaded.
          const result = asRecord(await active.client.rpc("terminal/create", {
            ...(threadId ? { threadId } : {}),
            cwd: active.cwd,
            cols: 120,
            rows: 36
          }));
          terminalId = typeof result.id === "string" ? result.id : null;
          if (!terminalId) throw new Error("Terminal backend did not return a terminal id");
          if (!threadId && active.standaloneTabId) setStandaloneTerminalPtyId(active.standaloneTabId, terminalId);
          else if (!threadId) standaloneTerminalIds.set(active.cwd, terminalId);
        }
        if (cancelled) return;
        const launchedTerminalId = terminalId;
        setPhase({ phase: "running", terminalId: launchedTerminalId });
        cleanup = subscribePtyTerminal(launchedTerminalId, () => undefined, (exitCode) => {
          if (cancelled) return;
          setPhase((current) => current.phase === "running" && current.terminalId === launchedTerminalId
            ? { phase: "exited", terminalId: launchedTerminalId, exitCode }
            : current);
        });
      } catch (error) {
        if (cancelled) return;
        setPhase({ phase: "error", message: formatErrorText(error) });
      }
    })();

    return () => {
      cancelled = true;
      cleanup?.();
      // Unmount/switch keeps the shell resident server-side; a remount
      // reattaches through terminal/list above. Kill happens only on
      // explicit restart or thread deletion (server-side cleanup).
    };
  }, [threadId, standaloneTabId, readyToStart, launchNonce, cwd]);

  const meta = phase.phase === "running" || phase.phase === "exited" ? phase : null;

  const handleRestart = () => {
    if (meta) restartIdRef.current = meta.terminalId;
    setLaunchNonce((nonce) => nonce + 1);
  };

  const handleSwitchToWeb = async () => {
    if (switchingToWeb) return;
    setSwitchingToWeb(true);
    try {
      await onSwitchToWeb(threadId);
    } catch {
      // Best-effort: never strand the user because a flip failed.
    } finally {
      setSwitchingToWeb(false);
    }
  };

  const changeFontSize = (delta: number) => {
    setFontSize((current) => {
      const next = Math.min(32, Math.max(8, current + delta));
      if (next !== current) saveTerminalPreferences({ ...loadTerminalPreferences(), fontSize: next });
      return next;
    });
  };

  return (
    <Box
      data-testid="thread-terminal-view"
      data-terminal-id={meta?.terminalId ?? ""}
      sx={{ position: "relative", width: "100%", height: "100%", minWidth: 0, minHeight: 0 }}
    >
      <Box
        sx={{
          height: "100%",
          minHeight: 0,
          bgcolor: colors.background,
          color: colors.foreground,
          borderRadius: 1,
          fontFamily: "monospace",
          fontSize: 12
        }}
      >
        {phase.phase === "waiting-workspace" && (
          <Typography variant="body2" sx={{ color: colors.brightBlack }}>{t("threadTerminal.waitingWorkspace")}</Typography>
        )}
        {phase.phase === "launching" && (
          <Stack direction="row" spacing={1} alignItems="center" sx={{ color: colors.brightBlack }}>
            <CircularProgress size={16} />
            <Typography variant="body2">{t("threadTerminal.launching")}</Typography>
          </Stack>
        )}
        {phase.phase === "error" && (
          <Stack spacing={1.5} sx={{ p: 2 }}>
            <Typography variant="body2" color="error">{phase.message}</Typography>
            <Stack direction="row" spacing={1}>
              <Button size="small" variant="outlined" onClick={handleRestart}>{t("threadTerminal.retry")}</Button>
              <Button size="small" variant="contained" startIcon={<WebAssetIcon />} disabled={switchingToWeb} onClick={() => void handleSwitchToWeb()}>
                {t("threadTerminal.switchToWeb")}
              </Button>
            </Stack>
          </Stack>
        )}
        {meta && (
          <PtyTerminalView
            key={meta.terminalId}
            terminalId={meta.terminalId}
            cwd={cwd}
            hideHeader
            sessionToken={props.sessionToken}
            inputEnabled={phase.phase === "running"}
            autoFocus={focused}
            fontSize={fontSize}
            exited={phase.phase === "exited"}
            exitCode={meta.exitCode}
            onWrite={phase.phase === "running" ? onWritePty : () => undefined}
            onResize={onResizePty}
            onLoadTail={onLoadPtyTail}
            onLoadMouseMode={props.onLoadPtyMouseMode}
          />
        )}
      </Box>
      {phase.phase === "exited" && (
        <Typography role="status" variant="caption" sx={{ position: "absolute", bottom: 4, left: 4, px: 1, bgcolor: "background.paper" }}>
          {t("threadTerminal.exited")}{phase.exitCode === undefined ? "" : ` (code ${phase.exitCode})`}
        </Typography>
      )}
      <Stack
        direction="row"
        spacing={0.75}
        alignItems="center"
        flexWrap="wrap"
        justifyContent="flex-end"
        sx={{
          position: "absolute",
          top: 8,
          right: 8,
          zIndex: 5,
          maxWidth: "calc(100% - 16px)",
          rowGap: 0.75,
          opacity: 0.35,
          "&:hover": { opacity: 1 },
          transition: "opacity 150ms ease"
        }}
      >
        <Button
          size="small"
          variant="contained"
          onClick={() => changeFontSize(-2)}
          disabled={fontSize <= 8}
          aria-label={t("threadTui.fontSizeDecrease")}
          title={`${t("threadTui.fontSizeDecrease")} (${fontSize}px)`}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: "#e7edf2", backdropFilter: "blur(6px)", minWidth: 36, px: 0.75 }}
        >
          A-
        </Button>
        <Button
          size="small"
          variant="contained"
          onClick={() => changeFontSize(2)}
          disabled={fontSize >= 32}
          aria-label={t("threadTui.fontSizeIncrease")}
          title={`${t("threadTui.fontSizeIncrease")} (${fontSize}px)`}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: "#e7edf2", backdropFilter: "blur(6px)", minWidth: 36, px: 0.75 }}
        >
          A+
        </Button>
        <Button
          size="small"
          variant="contained"
          startIcon={<RestartAltIcon />}
          onClick={handleRestart}
          disabled={phase.phase === "launching"}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: "#e7edf2", backdropFilter: "blur(6px)" }}
        >
          {t("threadTerminal.restart")}
        </Button>
        <Button
          size="small"
          variant="contained"
          startIcon={<WebAssetIcon />}
          disabled={switchingToWeb}
          onClick={() => void handleSwitchToWeb()}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: "#e7edf2", backdropFilter: "blur(6px)" }}
        >
          {t("threadTerminal.switchToWeb")}
        </Button>
      </Stack>
    </Box>
  );
}
