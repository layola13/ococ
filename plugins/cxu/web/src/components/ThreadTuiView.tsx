import { useEffect, useRef, useState, type ReactNode } from "react";
import { Box, Button, CircularProgress, Stack, Typography } from "@mui/material";
import RestartAltIcon from "@mui/icons-material/RestartAlt";
import PushPinIcon from "@mui/icons-material/PushPin";
import PushPinOutlinedIcon from "@mui/icons-material/PushPinOutlined";
import WebAssetIcon from "@mui/icons-material/WebAsset";

import { PtyTerminalView } from "./PtyTerminalView";
import { subscribePtyTerminal } from "../ptyDataBus";
import { registerPendingThreadTuiLaunchCancel, registerThreadTuiSession, requiresHistoryTuiResume, setHistoryTuiResume, unregisterThreadTuiSession } from "../threadTuiRegistry";
import { loadTerminalPreferences, saveTerminalPreferences } from "../app/terminal/terminalPreferences";
import { terminalColorScheme, useTerminalTheme } from "../app/terminal/terminalTheme";
import { formatErrorText } from "../app/workbench/appUtils";
import type { CodexSocketClient } from "../state/codexClient";
import type { TranslateFn } from "../i18n";

type TuiPhase =
  | { phase: "waiting-workspace" }
  | { phase: "launching" }
  | { phase: "missing-session" }
  | ({ phase: "running" | "exited" } & ThreadTuiMeta)
  | { phase: "error"; message: string };

interface ThreadTuiMeta {
  exitCode?: number;
  features: boolean;
  windowsPty?: import("xterm").IWindowsPty;
  threadId: string;
  terminalId: string;
  tuiMode: string;
  cliBackend: string;
  commandLabel: string;
}

export interface ThreadTuiViewProps {
  sessionToken?: string | null;
  threadId: string | null;
  cwd: string;
  /** Selected external CLI backend; changing it restarts the native TUI. */
  cliBackend?: string;
  providerId?: string | null;
  groupId?: string | null;
  model?: string;
  reasoningEffort?: string;
  permission?: string;
  /** False while the workspace is unconfirmed: no thread may be created yet. */
  readyToStart: boolean;
  /** False while this TUI sits in a background split pane: it renders and streams but never grabs the keyboard. */
  focused?: boolean;
  ensureThread: () => Promise<string>;
  client: CodexSocketClient;
  t: TranslateFn;
  runtimeControls?: ReactNode;
  onWritePty: (terminalId: string, data: string) => void;
  onResizePty: (terminalId: string, size: { cols: number; rows: number }) => void;
  onLoadPtyTail: (terminalId: string) => Promise<string>;
  /** Mouse-reporting mode tracked server-side, restored after a reattach replay. */
  onLoadPtyMouseMode?: (terminalId: string) => Promise<string | null>;
  onKillPty: (terminalId: string) => void;
  /**
   * User chose the web waterfall. The parent owns the handoff: it stops the
   * PTY server-side (awaiting transcript flush), flips the display mode and
   * reloads the thread history — or adopts a diverged native session id.
   * Null threadId = no thread created yet.
   */
  onSwitchToWeb: (threadId: string | null, terminalId?: string | null) => void | Promise<void>;
}

function asRecord(value: unknown): Record<string, unknown> {
  return value && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : {};
}

/**
 * Center-panel replacement for the waterfall in "tui" display mode: the
 * thread's native CLI (codex/claude/...) running interactively in a server
 * PTY, resumed onto the same conversation when the backend recorded a native
 * session. The composer dock stays mounted below — permission, model,
 * thinking and every other composer control keep working, and while the TUI
 * PTY is alive composer sends are typed into it (see threadTuiRegistry).
 */
export function ThreadTuiView(props: ThreadTuiViewProps) {
  const {
    threadId, cwd, readyToStart, t, cliBackend, runtimeControls, focused = true,
    onWritePty, onResizePty, onLoadPtyTail, onKillPty, onSwitchToWeb
  } = props;
  const [phase, setPhase] = useState<TuiPhase>({ phase: "launching" });
  const { colors, mode } = useTerminalTheme();
  // Grok reads the mode on PTY launch; toggling themes must not respawn it.
  const followWebThemeRef = useRef(false);
  followWebThemeRef.current = mode === "web";
  const [mappingEnabled, setMappingEnabled] = useState(() => {
    try { return window.localStorage.getItem("codex-ultra.thread-tui.effort-alias-mapping") !== "0"; } catch { return true; }
  });
  const mappingEnabledRef = useRef(mappingEnabled);
  mappingEnabledRef.current = mappingEnabled;
  const toggleMapping = () => setMappingEnabled((current) => {
    try { window.localStorage.setItem("codex-ultra.thread-tui.effort-alias-mapping", current ? "0" : "1"); } catch { /* ignore */ }
    return !current;
  });
  const [controlsPinned, setControlsPinned] = useState(() => {
    try { return window.localStorage.getItem("codex-ultra.thread-tui.controls-pinned") === "1"; } catch { return false; }
  });
  const [controlsHover, setControlsHover] = useState(false);
  const [fontSize, setFontSize] = useState(() => loadTerminalPreferences().fontSize);
  const [launchNonce, setLaunchNonce] = useState(0);
  const [switchingToWeb, setSwitchingToWeb] = useState(false);
  const [restartRequired, setRestartRequired] = useState(false);
  const [modelMapping, setModelMapping] = useState<{ cliModel: string; model: string; effort?: string; mapped: boolean } | null>(null);
  const restartIdRef = useRef<string | null>(null);
  const terminalTheme = cliBackend === "kiro" ? terminalColorScheme(colors.background) : undefined;
  const selectionKey = threadId ? JSON.stringify([threadId, cliBackend, cwd, props.providerId, props.groupId, props.model, props.reasoningEffort, props.permission, launchNonce, terminalTheme]) : "";
  const [appliedSelection, setAppliedSelection] = useState<string | null>(null);
  const launchCancelledRef = useRef(false);
  const launchTargetThreadIdRef = useRef<string | null>(null);
  const launchPromiseRef = useRef<Promise<unknown> | null>(null);
  const pendingKillAttachedRef = useRef(false);
  const resolvedThreadIdRef = useRef<string | null>(threadId);
  const callbacksRef = useRef(props);
  callbacksRef.current = props;

  useEffect(() => {
    resolvedThreadIdRef.current = threadId;
    if (!threadId && !readyToStart) {
      cancelPendingLaunch(null);
      setPhase({ phase: "waiting-workspace" });
      return;
    }
    let cancelled = false;
    launchCancelledRef.current = false;
    launchTargetThreadIdRef.current = null;
    pendingKillAttachedRef.current = false;
    let cleanup: (() => void) | null = null;
    let launchedThreadId: string | null = null;
    let launchedTerminalId: string | null = null;
    let unregisterPendingCancel: (() => void) | null = null;

    (async () => {
      setPhase((current) => current.phase === "running" && current.threadId === threadId ? current : { phase: "launching" });
      setAppliedSelection(null);
      setRestartRequired(false);
      try {
        const targetThreadId = threadId ?? await callbacksRef.current.ensureThread();
        if (cancelled || launchCancelledRef.current) return;
        launchedThreadId = targetThreadId;
        resolvedThreadIdRef.current = targetThreadId;
        launchTargetThreadIdRef.current = targetThreadId;
        unregisterPendingCancel = registerPendingThreadTuiLaunchCancel(targetThreadId, () => cancelPendingLaunch(targetThreadId));
        const active = callbacksRef.current;
        const restartTerminalId = restartIdRef.current;
        restartIdRef.current = null;
        const launchPromise = active.client.rpc("thread/tui/start", {
          // SA-VM/JEV tooling is Mini-only now; native TUIs never get it.
          sa: false,
          jev: false,
          threadId: targetThreadId,
          ...(requiresHistoryTuiResume(targetThreadId) ? { resumeOnly: true } : {}),
          cwd: active.cwd,
          ...(restartTerminalId ? { restartTerminalId } : {}),
          ...(active.providerId !== undefined ? { providerId: active.providerId } : {}),
          ...(active.groupId !== undefined ? { groupId: active.groupId } : {}),
          ...(active.model !== undefined ? { model: active.model } : {}),
          ...(active.cliBackend ? { cliBackend: active.cliBackend } : {}),
          ...(terminalTheme ? { terminalTheme } : {}),
          ...(active.cliBackend === "kiro" || active.cliBackend === "agy" ? { effortAliasMapping: mappingEnabledRef.current } : {}),
          ...(active.cliBackend === "grok" ? { followWebTheme: followWebThemeRef.current } : {}),
          ...(active.reasoningEffort !== undefined ? { reasoningEffort: active.reasoningEffort } : {}),
          ...(active.permission ? { permission: active.permission } : {}),
          cols: 120,
          rows: 36
        });
        launchPromiseRef.current = launchPromise;
        let launchResult: unknown;
        try {
          launchResult = await launchPromise;
        } finally {
          if (launchPromiseRef.current === launchPromise) {
            launchPromiseRef.current = null;
            pendingKillAttachedRef.current = false;
          }
          unregisterPendingCancel?.();
          unregisterPendingCancel = null;
        }
        if (cancelled || launchCancelledRef.current) return;
        const result = asRecord(launchResult);
        if (result.resumeUnavailable === true) {
          setPhase({ phase: "missing-session" });
          return;
        }
        const terminalId = typeof result.id === "string" ? result.id : null;
        if (!terminalId) {
          throw new Error("Native TUI backend did not return a terminal id");
        }
        launchedTerminalId = terminalId;
        const meta: ThreadTuiMeta = {
          exitCode: typeof result.exitCode === "number" ? result.exitCode : undefined,
          features: result.tuiFeatures === true,
          windowsPty: result.windowsPty as ThreadTuiMeta["windowsPty"],
          threadId: targetThreadId,
          terminalId,
          tuiMode: typeof result.tuiMode === "string" ? result.tuiMode : "fresh",
          cliBackend: typeof result.cliBackend === "string" ? result.cliBackend : "",
          commandLabel: typeof result.commandLabel === "string" ? result.commandLabel : ""
        };
        if (result.status === "exited") {
          setPhase({ phase: "exited", ...meta });
          return;
        }
        setRestartRequired(result.restartRequired === true);
        if (result.restartRequired !== true) {
          setAppliedSelection(selectionKey);
          registerThreadTuiSession(targetThreadId, { terminalId });
        }
        setPhase({ phase: "running", ...meta });
        cleanup = subscribePtyTerminal(terminalId, () => undefined, (exitCode) => {
          if (cancelled) return;
          unregisterThreadTuiSession(targetThreadId, terminalId);
          setPhase({ phase: "exited", ...meta, exitCode });
        });
      } catch (error) {
        if (cancelled || launchCancelledRef.current) return;
        setPhase({ phase: "error", message: formatErrorText(error) });
      }
    })();

    return () => {
      cancelled = true;
      unregisterPendingCancel?.();
      cleanup?.();
      // Unmount/switch keeps the PTY resident server-side (like the right
      // terminal); a remount re-attaches via the server-side dedupe in
      // thread/tui/start. Only the composer routing entry is dropped.
      if (launchedThreadId && launchedTerminalId) {
        unregisterThreadTuiSession(launchedThreadId, launchedTerminalId);
      }
    };
  }, [threadId, readyToStart, launchNonce, cwd, cliBackend, selectionKey, terminalTheme]);

  const meta: ThreadTuiMeta | null = phase.phase === "running" || phase.phase === "exited"
    ? phase
    : null;

  const currentThreadId = threadId ?? resolvedThreadIdRef.current;

  useEffect(() => {
    // Only AGY/Kiro can substitute a CLI-facing id; other terminals have nothing
    // to poll and must not add background RPC traffic.
    if (phase.phase !== "running" || !meta || (meta.cliBackend !== "agy" && meta.cliBackend !== "kiro")) { setModelMapping(null); return; }
    let stopped = false;
    const sync = async () => {
      const result = await props.client.rpc("thread/tui/features", { threadId: meta.threadId, terminalId: meta.terminalId, op: "mapping", model: props.model ?? "" })
        .catch(() => null) as { mapping?: typeof modelMapping } | null;
      if (!stopped) setModelMapping(result?.mapping ?? null);
      if (!stopped) timer = window.setTimeout(sync, 4000);
    };
    let timer: number;
    void sync();
    return () => { stopped = true; window.clearTimeout(timer); };
  }, [meta?.terminalId, meta?.threadId, phase.phase, props.model, props.client]);

  const handleRestart = () => {
    const targetThreadId = currentThreadId;
    if (meta && meta.threadId === targetThreadId && (phase.phase === "running" || phase.phase === "exited")) {
      restartIdRef.current = meta.terminalId;
      unregisterThreadTuiSession(meta.threadId, meta.terminalId);
    }
    setLaunchNonce((nonce) => nonce + 1);
  };

  const cancelPendingLaunch = (targetThreadId?: string | null) => {
    if (launchTargetThreadIdRef.current && targetThreadId && launchTargetThreadIdRef.current !== targetThreadId) return;
    launchCancelledRef.current = true;
    const pendingLaunch = launchPromiseRef.current;
    if (!pendingLaunch || pendingKillAttachedRef.current) return;
    pendingKillAttachedRef.current = true;
    void pendingLaunch.then((launchResult) => {
      const result = asRecord(launchResult);
      const terminalId = typeof result.id === "string" ? result.id : null;
      if (terminalId) callbacksRef.current.onKillPty(terminalId);
    }).catch(() => undefined);
  };

  const handleSwitchToWeb = async () => {
    if (switchingToWeb) return;
    setSwitchingToWeb(true);
    const targetThreadId = currentThreadId;
    cancelPendingLaunch(targetThreadId);
    const terminalId = meta && meta.threadId === targetThreadId ? meta.terminalId : null;
    if (meta && meta.threadId === targetThreadId) {
      // Drop composer routing into the dying PTY immediately; the parent
      // still stops the server-side PTY by terminalId and awaits its exit
      // before flipping the display and reloading the web transcript.
      unregisterThreadTuiSession(meta.threadId, meta.terminalId);
    }
    try {
      await onSwitchToWeb(targetThreadId, terminalId);
    } catch {
      // The parent handoff is best-effort by contract; never strand the
      // user in the TUI because a reload failed.
    }
  };

  const changeFontSize = (delta: number) => {
    setFontSize((current) => {
      const next = Math.min(32, Math.max(8, current + delta));
      if (next !== current) saveTerminalPreferences({ ...loadTerminalPreferences(), fontSize: next });
      return next;
    });
  };

  const toggleControlsPinned = () => {
    setControlsPinned((current) => {
      const next = !current;
      try { window.localStorage.setItem("codex-ultra.thread-tui.controls-pinned", next ? "1" : "0"); } catch { /* ignore */ }
      return next;
    });
  };

  const focusTerminal = () => {
    if (!meta) return;
    (document.querySelector(`[data-terminal-id="${meta.terminalId}"] textarea`) as HTMLElement | null)?.focus();
  };

  return (
    <Box
      data-testid="thread-tui-view"
      data-tui-terminal={meta?.terminalId ?? ""}
      onMouseEnter={focusTerminal}
      sx={{ position: "relative", width: "100%", height: "100%", minWidth: 0, minHeight: 0, containerType: "inline-size", containerName: "tui" }}
    >
      <Box sx={{ height: "100%", minHeight: 0 }}>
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
            <Typography variant="body2" sx={{ color: colors.brightBlack }}>{t("threadTui.waitingWorkspace")}</Typography>
          )}
          {phase.phase === "launching" && (
            <Stack direction="row" spacing={1} alignItems="center" sx={{ color: colors.brightBlack }}>
              <CircularProgress size={16} />
              <Typography variant="body2">{t("threadTui.launching")}</Typography>
            </Stack>
          )}
          {phase.phase === "missing-session" && (
            <Stack spacing={1.5} sx={{ p: 2 }}>
              <Typography variant="body2">{t("threadTui.resumeUnavailable")}</Typography>
              <Stack direction="row" spacing={1}>
                <Button variant="contained" disabled={switchingToWeb} onClick={() => void handleSwitchToWeb()}>{t("threadTui.switchToWeb")}</Button>
                <Button variant="outlined" onClick={() => { setHistoryTuiResume(null); handleRestart(); }}>{t("threadTui.fresh")}</Button>
              </Stack>
            </Stack>
          )}
          {phase.phase === "error" && (
            <Stack spacing={1.5}>
              <Typography variant="body2" color="error">{phase.message}</Typography>
              <Stack direction="row" spacing={1}>
                <Button size="small" variant="outlined" onClick={handleRestart}>{t("threadTui.retry")}</Button>
                <Button size="small" variant="contained" startIcon={<WebAssetIcon />} disabled={switchingToWeb} onClick={() => void handleSwitchToWeb()}>
                  {t("threadTui.switchToWeb")}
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
              nativeTui
              cliBackend={meta.cliBackend}
              sessionToken={props.sessionToken}
              inputEnabled={phase.phase === "running" && appliedSelection === selectionKey}
              windowsPty={meta.windowsPty}
              autoFocus={focused}
              fontSize={fontSize}
              exited={phase.phase === "exited"}
              exitCode={meta.exitCode}
              onWrite={phase.phase === "running" && appliedSelection === selectionKey ? onWritePty : () => undefined}
              onResize={onResizePty}
              onLoadTail={onLoadPtyTail}
              onLoadMouseMode={props.onLoadPtyMouseMode}
            />
          )}
        </Box>
      </Box>
      {phase.phase === "exited" && (
        <Typography role="status" variant="caption" sx={{ position: "absolute", bottom: 4, left: 4, px: 1, bgcolor: "background.paper" }}>
          {`— TUI exited${phase.exitCode === undefined ? "" : ` (code ${phase.exitCode})`} —`}
        </Typography>
      )}
      {meta && modelMapping?.mapped && phase.phase === "running" && (
        <Typography role="status" variant="caption" data-testid="tui-model-mapping"
          title={`${modelMapping.cliModel} → ${modelMapping.model}${modelMapping.effort ? ` · ${modelMapping.effort}` : ""}`}
          sx={{ position: "absolute", bottom: 4, right: 4, px: 1, bgcolor: "background.paper", zIndex: 5, maxWidth: "60%", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
          {`${modelMapping.cliModel} → ${modelMapping.model}${modelMapping.effort ? ` · ${modelMapping.effort}` : ""}`}
        </Typography>
      )}
      {restartRequired && phase.phase === "running" && (
        <Stack direction="row" alignItems="center" spacing={1} sx={{ position: "absolute", bottom: 4, left: 4, right: 4, p: 1, bgcolor: "background.paper", zIndex: 5 }}>
          <Typography variant="body2">{t("threadTui.restartRequired")}</Typography>
          <Button size="small" variant="contained" onClick={handleRestart}>{t("threadTui.restart")}</Button>
        </Stack>
      )}
      <Box
        onMouseEnter={() => setControlsHover(true)}
        sx={{ position: "absolute", top: 0, right: 18, width: 240, height: 56, zIndex: 4 }}
      />
      <Stack
        direction="row"
        spacing={0.75}
        alignItems="center"
        flexWrap="wrap"
        justifyContent="flex-end"
        onMouseEnter={() => setControlsHover(true)}
        onMouseLeave={() => setControlsHover(false)}
        onFocus={() => setControlsHover(true)}
        sx={{
          position: "absolute",
          top: 8,
          right: 8,
          zIndex: 5,
          maxWidth: "calc(100% - 16px)",
          rowGap: 0.75,
          opacity: controlsPinned || controlsHover ? 1 : 0,
          pointerEvents: controlsPinned || controlsHover ? "auto" : "none",
          transition: "opacity 150ms ease"
        }}
      >
        <Button
          size="small"
          variant="contained"
          onClick={toggleControlsPinned}
          aria-label={controlsPinned ? t("threadTui.unpinControls") : t("threadTui.pinControls")}
          aria-pressed={controlsPinned}
          title={controlsPinned ? t("threadTui.unpinControls") : t("threadTui.pinControls")}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: controlsPinned ? "#7dd3a8" : "#e7edf2", backdropFilter: "blur(6px)", minWidth: 36, px: 0.75 }}
        >
          {controlsPinned ? <PushPinIcon fontSize="small" /> : <PushPinOutlinedIcon fontSize="small" />}
        </Button>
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
        {runtimeControls && (
          <Box
            sx={{
              bgcolor: "rgba(16,20,24,0.88)",
              minWidth: 0, maxWidth: "100%", overflowX: "auto",
              border: "1px solid rgba(255,255,255,0.16)",
              borderRadius: 2,
              px: 0.75,
              py: 0.5,
              backdropFilter: "blur(8px)",
              color: "#e7edf2",
              "& .MuiButton-root": { color: "#e7edf2" }
            }}
          >
            {runtimeControls}
          </Box>
        )}
        <Button
          size="small"
          variant="contained"
          aria-label={t("threadTui.mappingToggle")}
          aria-pressed={mappingEnabled}
          data-testid="tui-mapping-toggle"
          onClick={toggleMapping}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: mappingEnabled ? "#7dd3a8" : "#e7edf2", minWidth: 36, px: 0.75 }}
        >
          {mappingEnabled ? t("threadTui.mappingOn") : t("threadTui.mappingOff")}
        </Button>
        <Button
          size="small"
          variant="contained"
          startIcon={<RestartAltIcon />}
          onClick={handleRestart}
          disabled={phase.phase === "launching"}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: "#e7edf2", backdropFilter: "blur(6px)" }}
        >
          {t("threadTui.restart")}
        </Button>
        <Button
          size="small"
          variant="contained"
          startIcon={<WebAssetIcon />}
          disabled={switchingToWeb}
          onClick={() => void handleSwitchToWeb()}
          sx={{ bgcolor: "rgba(16,20,24,0.82)", color: "#e7edf2", backdropFilter: "blur(6px)" }}
        >
          {t("threadTui.switchToWeb")}
        </Button>
      </Stack>
    </Box>
  );
}
