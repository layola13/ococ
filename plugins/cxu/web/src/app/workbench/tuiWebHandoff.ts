/**
 * TUI -> WEB switch handoff for one conversation pane.
 *
 * The native CLI owns the transcript while its PTY runs; the web waterfall
 * only shows web turns it loaded itself. Switching therefore must, in order:
 *   1. stop the PTY server-side and wait until the CLI has flushed its
 *      transcript to disk (thread/tui/stop settles the process exit),
 *   2. flip the pane's displayMode back to "web",
 *   3. force-reload the thread history from the server (bypassing the stale
 *      pre-TUI snapshot), or adopt the diverged native session when a fresh
 *      Codex TUI minted a session id different from the web threadId.
 * Flipping the display mode without the reload left the user staring at an
 * empty conversation.
 */
export interface TuiStopResult {
  /** Diverged native session id minted by a fresh Codex TUI, if any. */
  nativeThreadId: string | null;
  /** Rollout path of the native session (diverged or resumed Codex). */
  nativeThreadPath?: string | null;
}

export interface TuiWebHandoffDeps {
  targetThreadId: string | null;
  terminalId?: string | null;
  /** Stops the PTY (awaiting transcript flush) and reports native session info. */
  stopTui: (threadId: string, terminalId: string) => Promise<TuiStopResult>;
  killPty: (terminalId: string) => Promise<void>;
  unregisterTuiSession: (threadId: string, terminalId: string) => void;
  flipToWeb: (threadId: string | null) => void;
  adoptNativeThread: (targetThreadId: string, nativeThreadId: string, nativeThreadPath?: string | null) => Promise<void>;
  /** Reloads a thread into the app-server from its on-disk rollout (best-effort). */
  resumeThreadPath?: (threadId: string, path: string) => Promise<void>;
  reloadThread: (threadId: string) => Promise<void>;
}

export async function switchThreadTuiToWeb(deps: TuiWebHandoffDeps): Promise<void> {
  const { targetThreadId, terminalId } = deps;
  let stopped: TuiStopResult | null = null;
  if (terminalId) {
    if (targetThreadId) {
      try {
        stopped = await deps.stopTui(targetThreadId, terminalId);
      } catch {
        await deps.killPty(terminalId).catch(() => undefined);
      }
      deps.unregisterTuiSession(targetThreadId, terminalId);
    } else {
      await deps.killPty(terminalId).catch(() => undefined);
    }
  }
  deps.flipToWeb(targetThreadId);
  const nativeThreadId = stopped?.nativeThreadId ?? null;
  if (targetThreadId && nativeThreadId && nativeThreadId !== targetThreadId) {
    await deps.adoptNativeThread(targetThreadId, nativeThreadId, stopped?.nativeThreadPath ?? null);
    return;
  }
  if (targetThreadId) {
    // A resumed Codex thread stays loaded in the app-server with its
    // pre-TUI snapshot; reloading it from the rollout path first makes
    // the web history read include the turns the TUI appended.
    const nativeThreadPath = stopped?.nativeThreadPath;
    if (nativeThreadPath && deps.resumeThreadPath) {
      await deps.resumeThreadPath(targetThreadId, nativeThreadPath).catch(() => undefined);
    }
    await deps.reloadThread(targetThreadId);
  }
}
