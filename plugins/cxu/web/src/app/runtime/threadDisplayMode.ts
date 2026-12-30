import type { CliBackend, ThreadDisplayMode } from "@codex-ui/shared";

export function isTuiDisplayBackend(backend: CliBackend | string | null | undefined): boolean {
  return typeof backend === "string" && backend.length > 0 && backend !== "mini" && backend !== "freehand";
}

export function normalizeThreadDisplayMode(value: unknown): ThreadDisplayMode {
  return value === "tui" ? "tui" : value === "terminal" ? "terminal" : "web";
}

/** Plain-shell terminal conversations (no CLI loaded) also own the input. */
export function isTerminalDisplayMode(value: unknown): boolean {
  return value === "terminal";
}

export function effectiveThreadDisplayMode(input: {
  displayMode?: ThreadDisplayMode | string | null;
  cliBackend?: CliBackend | string | null;
  workspaceMode?: string | null;
  /**
   * External-CLI WEB mode availability (Layout setting + top CLI list
   * switch, default off). When off, external CLIs are forced to their
   * native TUI; Mini/Freehand keep WEB, SSH stays WEB.
   */
  externalCliWebModeEnabled?: boolean;
}): ThreadDisplayMode {
  if (input.workspaceMode === "ssh") return "web";
  // Plain-shell terminal: local only, any backend, never forced to TUI and
  // never loads a CLI — the PTY runs the login shell and nothing else.
  if (input.displayMode === "terminal") return "terminal";
  if (!isTuiDisplayBackend(input.cliBackend)) return "web";
  if (input.externalCliWebModeEnabled !== true) return "tui";
  return normalizeThreadDisplayMode(input.displayMode);
}

/**
 * Whether the center panel should hide its composer dock because the
 * conversation area is entirely native TUIs.
 *
 * A single TUI pane always hides it (the TUI owns the input, its runtime
 * controls float in the corner). In split view there is only ONE dock for all
 * panes, so it is ambiguous as soon as two TUIs are shown: hide it when every
 * visible pane is a TUI. A mixed pane setup keeps it, because a web pane still
 * needs the composer.
 */
export function shouldHideComposerForTuiPanes(paneThreadIds: readonly (string | null | undefined)[], isTuiThread: (threadId: string | null | undefined) => boolean): boolean {
  if (paneThreadIds.length === 0) return false;
  return paneThreadIds.every((threadId) => isTuiThread(threadId));
}
