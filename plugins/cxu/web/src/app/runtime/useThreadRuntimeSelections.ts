import { useCallback, useEffect, useRef, useState } from "react";
import { applyReasoningEffortAgentDefaults, createDefaultSaVmPolicyConfig, parseAgentRuntimeOverride as parseSharedAgentRuntimeOverride, type AgentRuntimeOverride, type CompactMode, type PermissionPresetId, type ProviderConfig, type SaVmPolicyConfig, type CliBackend, type ThreadDisplayMode } from "@codex-ui/shared";
import { isTuiDisplayBackend, normalizeThreadDisplayMode } from "./threadDisplayMode";
export { agentRuntimeThreadConfig as buildAgentThreadConfig } from "@codex-ui/shared";
import {
  fetchThreadRuntimeMetadata,
  updateThreadRuntimeMetadata,
  type ThreadEntry
} from "../../state/codexClient";
import {
  DEFAULT_IMAGE_RUNTIME_SELECTION,
  parseImageRuntimeSelections,
  type ImageRuntimeSelection
} from "../../imageRuntime";
import {
  restoreThreadRuntimePermission,
  THREAD_RUNTIME_PERMISSION_SCHEMA_VERSION
} from "../../threadRuntimePermission";
import {
  FREE_COMPACT_GROUP_ID,
  FREE_COMPACT_PROVIDER_ID
} from "../../../frontends/free-mode/src/free/freeCompactionReadiness";
import { isOpencodeCliBackend, isOpencodeV2CliBackend, normalizeThreadCliBackend } from "../cli/cliBackendKind";

// Managed free-relay ids (keep in sync with backends/relay-config omniRouteFree).
// Duplicated as literals here to avoid a web -> backend cross-package import.
const OMNIROUTE_FREE_PROVIDER_ID = "omniroute-free";
const KILOCODE_GROUP_ID = "kilocode";

export const NEW_CONVERSATION_SELECTION_KEY = "__new__";

/**
 * SA-VM tools, JEV and the VM security policy are Mini-only now: current
 * external CLIs pair with strong models that do not need this toolchain,
 * and their MCP injection is revoked. Every non-Mini selection is forced
 * vm-off with JEV compress modes disabled at each normalization boundary
 * (load, local-prefs parse, patch application, persist payload).
 */
export function gateSaVmSelectionForBackend<T extends ThreadRuntimeSelection>(selection: T): T {
  if (selection.cliBackend === "mini") return selection;
  const compactMode = selection.compactMode === "jev-sub" || selection.compactMode === "jev-token"
    ? "off" as const
    : selection.compactMode;
  if (!selection.vmEnabled && !selection.vmPolicy && compactMode === selection.compactMode) return selection;
  return { ...selection, vmEnabled: false, vmPolicy: undefined, compactMode };
}

/**
 * External-CLI WEB mode gate (Layout setting / top CLI list switch,
 * default off): while disabled, every non-Mini/Freehand selection is
 * forced to its native TUI display. Mini/Freehand keep WEB untouched.
 * Applied at the same normalization boundaries as the SA-VM gate.
 */
export function gateExternalCliDisplayMode<T extends ThreadRuntimeSelection>(selection: T, externalCliWebModeEnabled: boolean): T {
  if (externalCliWebModeEnabled || !isTuiDisplayBackend(selection.cliBackend)) return selection;
  if (selection.displayMode === "tui" || selection.displayMode === "terminal") return selection;
  return { ...selection, displayMode: "tui" as const };
}
const CODEX_RUNTIME_SELECTIONS_STORAGE_KEY = "codex-ultra.thread-runtime-selections";
const MINI_RUNTIME_SELECTIONS_STORAGE_KEY = "codex-ultra.mini-thread-runtime-selections";

export interface ThreadRuntimeSelection {
  providerId: string | null;
  groupId: string | null;
  model: string;
  reasoningEffort: string;
  freeAutoCompactEnabled: boolean;
  freeAutoCompactThreshold: number;
  freeAutoCompactModel: string | null;
  freeAutoCompactProviderId: string | null;
  freeAutoCompactGroupId: string | null;
  compactMode: CompactMode;
  jevCompressThreshold: number;
  permission: PermissionPresetId;
  permissionSchemaVersion: number;
  dangerBypassConfirmed: boolean;
  fastModeEnabled: boolean;
  planModeEnabled: boolean;
  vmEnabled: boolean;
  vmPolicy?: SaVmPolicyConfig;
  agents: AgentRuntimeOverride;
  cliBackend: CliBackend;
  /** Center-panel display: web waterfall (default) or native CLI TUI in a PTY. */
  displayMode: ThreadDisplayMode;
}

export const DEFAULT_AGENT_RUNTIME_OVERRIDE: AgentRuntimeOverride = {
  mode: "inherit",
  childCount: null,
  model: "",
  reasoningEffort: "",
  roles: []
};

export const DEFAULT_RUNTIME_SELECTION: ThreadRuntimeSelection = {
  providerId: null,
  groupId: null,
  model: "",
  reasoningEffort: "medium",
  freeAutoCompactEnabled: false,
  freeAutoCompactThreshold: 80,
  freeAutoCompactModel: null,
  freeAutoCompactProviderId: null,
  freeAutoCompactGroupId: null,
  compactMode: "off",
  jevCompressThreshold: 85,
  permission: "workspaceAsk",
  permissionSchemaVersion: THREAD_RUNTIME_PERMISSION_SCHEMA_VERSION,
  dangerBypassConfirmed: false,
  fastModeEnabled: false,
  planModeEnabled: false,
  vmEnabled: false,
  agents: DEFAULT_AGENT_RUNTIME_OVERRIDE,
  cliBackend: "mini",
  displayMode: "web"
};

export interface PersistedThreadRuntimeSelection {
  threadId: string;
  providerId: string | null;
  groupId: string | null;
  model: string;
  reasoningEffort: string;
  freeAutoCompactEnabled?: boolean;
  freeAutoCompactThreshold?: number;
  freeAutoCompactModel?: string | null;
  freeAutoCompactProviderId?: string | null;
  freeAutoCompactGroupId?: string | null;
  compactMode?: CompactMode;
  jevCompressThreshold?: number;
  permission: PermissionPresetId;
  agents?: AgentRuntimeOverride;
  cwd?: string;
  additionalRoots?: string[];
  workspaceFilePath?: string;
  cliBackend?: CliBackend;
  displayMode?: ThreadDisplayMode;
  fastModeEnabled?: boolean;
  planModeEnabled?: boolean;
  vmEnabled?: boolean;
  vmPolicy?: SaVmPolicyConfig;
}

export interface LoadedThreadRuntimeSelection extends ThreadRuntimeSelection {
  cwd?: string;
  additionalRoots?: string[];
  workspaceFilePath?: string;
}

export interface ThreadRuntimeSelectionsDomain {
  threadRuntimeSelections: Record<string, ThreadRuntimeSelection>;
  imageRuntimeSelections: Record<string, ImageRuntimeSelection>;
  runtimeSelectionKey: string;
  runtimeSelection: ThreadRuntimeSelection;
  imageRuntimeSelection: ImageRuntimeSelection;
  selectedModelRef: React.MutableRefObject<string>;
  selectionForThread(threadId: string | null | undefined): ThreadRuntimeSelection;
  historySelectionForThread(threadId: string): ThreadRuntimeSelection;
  hydratePreferences(threadSelections: unknown, imageSelections: unknown): void;
  updateRuntimeSelection(patch: Partial<ThreadRuntimeSelection>): void;
  updateRuntimeSelectionAndPersist(patch: Partial<ThreadRuntimeSelection>): void;
  updateRuntimeSelectionForKey(selectionKey: string, patch: Partial<ThreadRuntimeSelection>): void;
  updateNewConversationRuntimeSelection(patch: Partial<ThreadRuntimeSelection>): void;
  patchThreadRuntimeSelection(threadId: string, patch: Partial<ThreadRuntimeSelection>): void;
  seedThreadRuntimeSelection(threadId: string): void;
  setSelectedModel(model: string): void;
  setReasoningEffort(effort: string): void;
  setActiveProviderId(providerId: string | null): void;
  setActiveGroupId(groupId: string | null): void;
  setRuntimePermission(permission: PermissionPresetId, confirmed?: boolean): void;
  updateImageRuntimeSelection(patch: Partial<ImageRuntimeSelection>, threadId?: string): void;
  loadPersistedThreadRuntimeSelection(threadId: string, fallback?: ThreadRuntimeSelection): Promise<LoadedThreadRuntimeSelection>;
  persistThreadRuntimeSelection(input: PersistedThreadRuntimeSelection, options?: { bypassPause?: boolean }): Promise<void>;
  awaitThreadRuntimePersistence(threadId: string): Promise<void>;
  setThreadRuntimePersistencePaused(threadId: string, paused: boolean): void;
  applyDefaultNewChatSelection(providers: ProviderConfig[]): boolean;
}

export interface ThreadRuntimeSelectionState {
  selections: Record<string, ThreadRuntimeSelection>;
  revisions: Record<string, number>;
}

export interface ThreadRuntimePersistenceRequest {
  token: string;
  selection: PersistedThreadRuntimeSelection;
}

/**
 * Owns the per-topic model, relay, effort and permission selections. App may
 * coordinate when a topic becomes active, but it must not mutate the backing
 * dictionaries itself.
 */
export function useThreadRuntimeSelections(input: {
  token: string | null;
  activeThreadId: string | null;
  externalCliWebModeEnabled?: boolean;
}): ThreadRuntimeSelectionsDomain {
  const externalCliWebModeEnabledRef = useRef(input.externalCliWebModeEnabled === true);
  externalCliWebModeEnabledRef.current = input.externalCliWebModeEnabled === true;
  const [threadRuntimeSelections, setThreadRuntimeSelections] = useState<Record<string, ThreadRuntimeSelection>>(() => readThreadRuntimeSelections(input.externalCliWebModeEnabled === true));
  const [imageRuntimeSelections, setImageRuntimeSelections] = useState<Record<string, ImageRuntimeSelection>>(readImageRuntimeSelections);
  const tokenRef = useRef(input.token);
  const selectionKeyRef = useRef(input.activeThreadId ?? NEW_CONVERSATION_SELECTION_KEY);
  const threadSelectionsRef = useRef(threadRuntimeSelections);
  // A metadata/preferences request may outlive a user interaction. Keep a
  // per-thread revision so late responses cannot put an older relay/model/
  // reasoning selection back into the active conversation.
  const selectionRevisionRef = useRef<Record<string, number>>({});
  const persistenceQueuesRef = useRef(new Map<string, Promise<void>>());
  const enqueuedPersistenceRevisionRef = useRef<Record<string, number>>({});
  const pausedPersistenceThreadIdsRef = useRef(new Set<string>());
  const deferredPersistenceThreadIdsRef = useRef(new Set<string>());
  // Per-thread marker: the user explicitly changed this thread's permission in
  // the current session. History reloads must keep that choice instead of
  // overwriting it with the persisted value (which may still be the old one).
  const permissionTouchedRef = useRef<Record<string, boolean>>({});
  const displayTouchedRef = useRef<Record<string, boolean>>({});

  tokenRef.current = input.token;
  selectionKeyRef.current = input.activeThreadId ?? NEW_CONVERSATION_SELECTION_KEY;
  threadSelectionsRef.current = threadRuntimeSelections;

  const runtimeSelectionKey = selectionKeyRef.current;
  const runtimeSelection = selectionForKey(threadRuntimeSelections, runtimeSelectionKey);
  const imageRuntimeSelection = imageRuntimeSelections[runtimeSelectionKey]
    ?? imageRuntimeSelections[NEW_CONVERSATION_SELECTION_KEY]
    ?? DEFAULT_IMAGE_RUNTIME_SELECTION;
  const selectedModelRef = useRef(runtimeSelection.model);
  selectedModelRef.current = runtimeSelection.model;

  // Turning the external-CLI WEB mode off re-gates live selections so an
  // open WEB waterfall flips to that CLI's native TUI immediately.
  useEffect(() => {
    if (input.externalCliWebModeEnabled === true) return;
    setThreadRuntimeSelections((current) => {
      let changed = false;
      const next = { ...current };
      for (const [key, selection] of Object.entries(current)) {
        const gated = gateExternalCliDisplayMode(selection, false);
        if (gated !== selection) { next[key] = gated; changed = true; }
      }
      if (changed) threadSelectionsRef.current = next;
      return changed ? next : current;
    });
  }, [input.externalCliWebModeEnabled]);

  const updateRuntimeSelection = useCallback((patch: Partial<ThreadRuntimeSelection>) => {
    const key = selectionKeyRef.current;
    const next = applyThreadRuntimeSelectionPatch(
      threadSelectionsRef.current,
      selectionRevisionRef.current,
      key,
      patch,
      externalCliWebModeEnabledRef.current
    );
    if (next.selections === threadSelectionsRef.current) return;
    if (patch.displayMode !== undefined) displayTouchedRef.current[key] = true;
    selectionRevisionRef.current = next.revisions;
    threadSelectionsRef.current = next.selections;
    setThreadRuntimeSelections(next.selections);
  }, []);

  const updateNewConversationRuntimeSelection = useCallback((patch: Partial<ThreadRuntimeSelection>) => {
    const next = applyThreadRuntimeSelectionPatch(
      threadSelectionsRef.current,
      selectionRevisionRef.current,
      NEW_CONVERSATION_SELECTION_KEY,
      patch,
      externalCliWebModeEnabledRef.current
    );
    if (next.selections === threadSelectionsRef.current) return;
    selectionRevisionRef.current = next.revisions;
    threadSelectionsRef.current = next.selections;
    setThreadRuntimeSelections(next.selections);
  }, []);

  const updateRuntimeSelectionForKey = useCallback((selectionKey: string, patch: Partial<ThreadRuntimeSelection>) => {
    const next = applyThreadRuntimeSelectionPatch(
      threadSelectionsRef.current,
      selectionRevisionRef.current,
      selectionKey,
      patch,
      externalCliWebModeEnabledRef.current
    );
    if (next.selections === threadSelectionsRef.current) return;
    if (patch.displayMode !== undefined) displayTouchedRef.current[selectionKey] = true;
    selectionRevisionRef.current = next.revisions;
    threadSelectionsRef.current = next.selections;
    setThreadRuntimeSelections(next.selections);
  }, []);

  const patchThreadRuntimeSelection = useCallback((threadId: string, patch: Partial<ThreadRuntimeSelection>) => {
    updateRuntimeSelectionForKey(threadId, patch);
  }, [updateRuntimeSelectionForKey]);

  const seedThreadRuntimeSelection = useCallback((threadId: string) => {
    if (threadSelectionsRef.current[threadId]) return;
    const next = { ...threadSelectionsRef.current, [threadId]: defaultHistorySelection() };
    threadSelectionsRef.current = next;
    setThreadRuntimeSelections(next);
  }, []);

  const selectionForThread = useCallback((threadId: string | null | undefined) => {
    return selectionForKey(threadSelectionsRef.current, threadId ?? NEW_CONVERSATION_SELECTION_KEY);
  }, []);

  const historySelectionForThread = useCallback((threadId: string) => {
    const current = threadSelectionsRef.current;
    const existing = current[threadId];
    if (existing) return existing;
    return defaultHistorySelection();
  }, []);

  const hydratePreferences = useCallback((threadSelections: unknown, imageSelections: unknown) => {
    const parsedThreads = parseThreadRuntimeSelections(threadSelections, externalCliWebModeEnabledRef.current);
    if (Object.keys(parsedThreads).length > 0) {
      const next = mergeHydratedThreadRuntimeSelections(threadSelectionsRef.current, parsedThreads, selectionRevisionRef.current);
      threadSelectionsRef.current = next;
      setThreadRuntimeSelections(next);
    }
    const parsedImages = parseImageRuntimeSelections(imageSelections);
    if (Object.keys(parsedImages).length > 0) setImageRuntimeSelections(parsedImages);
  }, []);

  const updateImageRuntimeSelection = useCallback((patch: Partial<ImageRuntimeSelection>, threadId?: string) => {
    setImageRuntimeSelections((current) => {
      const key = threadId ?? selectionKeyRef.current;
      const base = current[key] ?? current[NEW_CONVERSATION_SELECTION_KEY] ?? DEFAULT_IMAGE_RUNTIME_SELECTION;
      return { ...current, [key]: { ...base, ...patch } };
    });
  }, []);

  const loadPersistedThreadRuntimeSelection = useCallback(async (
    threadId: string,
    fallback = historySelectionForThread(threadId)
  ): Promise<LoadedThreadRuntimeSelection> => {
    const revision = selectionRevisionRef.current[threadId] ?? 0;
    // A local selection change is authoritative for this thread. Do not
    // reload an older server snapshot on send and overwrite the relay, model,
    // or reasoning effort the user just selected.
    const token = tokenRef.current;
    if (!token) {
      if ((selectionRevisionRef.current[threadId] ?? 0) === revision) {
        const next = applyPersistedThreadRuntimeSelection(
          threadSelectionsRef.current,
          selectionRevisionRef.current,
          threadId,
          revision,
          fallback,
          false
        );
        threadSelectionsRef.current = next;
        setThreadRuntimeSelections(next);
      }
      return selectionForKey(threadSelectionsRef.current, threadId);
    }
    try {
      const persisted = await fetchThreadRuntimeMetadata(token, threadId);
      if ((selectionRevisionRef.current[threadId] ?? 0) !== revision) {
        const current = selectionForKey(threadSelectionsRef.current, threadId);
        // The revision moved (e.g. a system cliBackend patch during open), but
        // if the route is still empty it was never really chosen by the user —
        // fill it from persisted so history doesn't fall back to "Default
        // relay". Non-empty user choices are preserved.
        const restoredCurrent = persisted
          ? mergeHistoryRouteSelection(current, {
            ...current,
            providerId: persisted.providerId ?? null,
            groupId: persisted.groupId ?? null,
            model: persisted.model || "",
            reasoningEffort: persisted.reasoningEffort || ""
          })
          : current;
        // Restore the saved permission even when the revision moved. Without
        // this, a history reopen that raced a system patch kept the seeded low
        // permission -> per-tool approval prompts and a downgrade on next send.
        const permissionRestored = restoreHistoryPermissionSelection(
          restoredCurrent,
          persisted?.permission,
          Boolean(permissionTouchedRef.current[threadId])
        );
        const displayRestored = displayTouchedRef.current[threadId]
          ? restoredCurrent.displayMode
          : persisted
            ? normalizeThreadDisplayMode(persisted.displayMode)
            : restoredCurrent.displayMode;
        return {
          ...permissionRestored,
          displayMode: displayRestored,
          cwd: persisted?.cwd,
          additionalRoots: persisted?.additionalRoots,
          workspaceFilePath: persisted?.workspaceFilePath
        };
      }
      if (!persisted) {
        // No server metadata row (common for older history threads). Seed only
        // placed an empty default selection for this thread; let the history-
        // derived fallback (modelProvider/model/cliBackend) fill those empty
        // route fields. Respect any explicit user change (revision > 0).
        const current = selectionForKey(threadSelectionsRef.current, threadId);
        const merged = revision === 0
          ? mergeHistoryRouteSelection(current, fallback)
          : current;
        // Older threads without a metadata row still get their history-derived
        // permission restored (unless the user changed it in this session).
        const permissionRestored = restoreHistoryPermissionSelection(
          merged,
          fallback.permission,
          Boolean(permissionTouchedRef.current[threadId])
        );
        const next = applyPersistedThreadRuntimeSelection(
          threadSelectionsRef.current,
          selectionRevisionRef.current,
          threadId,
          revision,
          permissionRestored,
          true
        );
        threadSelectionsRef.current = next;
        setThreadRuntimeSelections(next);
        return selectionForKey(threadSelectionsRef.current, threadId);
      }
      if (revision > 0) {
        const current = selectionForKey(threadSelectionsRef.current, threadId);
        // Same as above: fill only empty route fields from persisted metadata.
        const restoredCurrent = mergeHistoryRouteSelection(current, {
          ...current,
          providerId: persisted.providerId ?? null,
          groupId: persisted.groupId ?? null,
          model: persisted.model || "",
          reasoningEffort: persisted.reasoningEffort || ""
        });
        const permissionRestored = restoreHistoryPermissionSelection(
          restoredCurrent,
          persisted.permission,
          Boolean(permissionTouchedRef.current[threadId])
        );
        return {
          ...permissionRestored,
          displayMode: displayTouchedRef.current[threadId]
            ? restoredCurrent.displayMode
            : normalizeThreadDisplayMode(persisted.displayMode),
          cwd: persisted.cwd,
          additionalRoots: persisted.additionalRoots,
          workspaceFilePath: persisted.workspaceFilePath
        };
      }
      const restoredFreeAutoCompactModel = normalizeFreeAutoCompactModel(persisted.freeAutoCompactModel);
      const persistedFreeAutoCompactProviderId = normalizeFreeAutoCompactRoutePart(persisted.freeAutoCompactProviderId);
      const persistedFreeAutoCompactGroupId = normalizeFreeAutoCompactRoutePart(persisted.freeAutoCompactGroupId);
      const upgradesLegacyFreeModelSelection = Boolean(
        restoredFreeAutoCompactModel
        && !persistedFreeAutoCompactProviderId
        && !persistedFreeAutoCompactGroupId
      );
      const restoredRoute = mergePersistedRuntimeRouteSelection(fallback, persisted);
      const restored: ThreadRuntimeSelection = {
        ...fallback,
        ...restoredRoute,
        reasoningEffort: persisted.reasoningEffort || fallback.reasoningEffort,
        freeAutoCompactEnabled: persisted.freeAutoCompactEnabled === true,
        freeAutoCompactThreshold: normalizeFreeAutoCompactThreshold(persisted.freeAutoCompactThreshold),
        freeAutoCompactModel: restoredFreeAutoCompactModel,
        freeAutoCompactProviderId: upgradesLegacyFreeModelSelection ? FREE_COMPACT_PROVIDER_ID : persistedFreeAutoCompactProviderId,
        freeAutoCompactGroupId: upgradesLegacyFreeModelSelection ? FREE_COMPACT_GROUP_ID : persistedFreeAutoCompactGroupId,
        compactMode: normalizeCompactMode(persisted.compactMode ?? (persisted.freeAutoCompactEnabled === true ? "cheap" : "off")),
        jevCompressThreshold: normalizeJevCompressThreshold(persisted.jevCompressThreshold),
        permission: persisted.permission ?? fallback.permission,
        permissionSchemaVersion: THREAD_RUNTIME_PERMISSION_SCHEMA_VERSION,
        dangerBypassConfirmed: (persisted.permission ?? fallback.permission) === "dangerBypass",
        fastModeEnabled: persisted.fastModeEnabled === true,
        planModeEnabled: persisted.planModeEnabled === true,
        vmEnabled: persisted.vmEnabled === true,
        vmPolicy: persisted.vmPolicy ?? (persisted.vmEnabled ? createDefaultSaVmPolicyConfig() : undefined),
        agents: persisted.agents ?? fallback.agents,
        cliBackend: persisted.cliBackend ? normalizeThreadCliBackend(persisted.cliBackend) : (fallback.cliBackend ?? "mini"),
        displayMode: normalizeThreadDisplayMode(persisted.displayMode)
      };
      const gatedRestored = gateExternalCliDisplayMode(gateSaVmSelectionForBackend(restored), externalCliWebModeEnabledRef.current);
      if ((selectionRevisionRef.current[threadId] ?? 0) !== revision) {
        return selectionForKey(threadSelectionsRef.current, threadId);
      }
      const next = applyPersistedThreadRuntimeSelection(
        threadSelectionsRef.current,
        selectionRevisionRef.current,
        threadId,
        revision,
        gatedRestored,
        true
      );
      threadSelectionsRef.current = next;
      setThreadRuntimeSelections(next);
      if ((!persisted.permission || upgradesLegacyFreeModelSelection || (persisted.vmEnabled && !persisted.vmPolicy)) && (selectionRevisionRef.current[threadId] ?? 0) === revision) {
        await updateThreadRuntimeMetadata(token, {
          threadId,
          providerId: gatedRestored.providerId,
          groupId: gatedRestored.groupId,
            model: gatedRestored.model,
            reasoningEffort: gatedRestored.reasoningEffort,
            freeAutoCompactEnabled: gatedRestored.freeAutoCompactEnabled,
            freeAutoCompactThreshold: gatedRestored.freeAutoCompactThreshold,
            freeAutoCompactModel: gatedRestored.freeAutoCompactModel,
            freeAutoCompactProviderId: gatedRestored.freeAutoCompactProviderId,
            freeAutoCompactGroupId: gatedRestored.freeAutoCompactGroupId,
            compactMode: gatedRestored.compactMode,
            jevCompressThreshold: gatedRestored.jevCompressThreshold,
            permission: gatedRestored.permission,
            agents: gatedRestored.agents,
            displayMode: gatedRestored.displayMode,
            fastModeEnabled: gatedRestored.fastModeEnabled,
            planModeEnabled: gatedRestored.planModeEnabled,
            vmEnabled: gatedRestored.vmEnabled,
            vmPolicy: gatedRestored.vmPolicy
        });
      }
      return {
        ...gatedRestored,
        cwd: persisted.cwd,
        additionalRoots: persisted.additionalRoots,
        workspaceFilePath: persisted.workspaceFilePath
      };
    } catch (error) {
      console.warn("[thread runtime] failed to load persisted selection", { threadId, error });
      if ((selectionRevisionRef.current[threadId] ?? 0) === revision) {
        const next = applyPersistedThreadRuntimeSelection(
          threadSelectionsRef.current,
          selectionRevisionRef.current,
          threadId,
          revision,
          fallback,
          false
        );
        threadSelectionsRef.current = next;
        setThreadRuntimeSelections(next);
      }
      return selectionForKey(threadSelectionsRef.current, threadId);
    }
  }, [historySelectionForThread]);

  const persistThreadRuntimeSelection = useCallback(async (
    selection: PersistedThreadRuntimeSelection,
    options?: { bypassPause?: boolean }
  ) => {
    const token = tokenRef.current;
    if (!token) throw new Error("An active session is required to save conversation runtime metadata");
    const threadId = selection.threadId;
    if (!options?.bypassPause && pausedPersistenceThreadIdsRef.current.has(threadId)) {
      deferredPersistenceThreadIdsRef.current.add(threadId);
      return;
    }
    const previous = persistenceQueuesRef.current.get(threadId) ?? Promise.resolve();
    let task!: Promise<void>;
    task = previous.catch(() => undefined).then(() => updateThreadRuntimeMetadata(token, selection)).then(() => undefined).finally(() => {
      if (persistenceQueuesRef.current.get(threadId) === task) persistenceQueuesRef.current.delete(threadId);
    });
    persistenceQueuesRef.current.set(threadId, task);
    await task;
  }, []);

  const awaitThreadRuntimePersistence = useCallback(async (threadId: string) => {
    await (persistenceQueuesRef.current.get(threadId) ?? Promise.resolve()).catch(() => undefined);
  }, []);

  // Relay / model / effort setters persist immediately for the active thread so a
  // refresh or close cannot lose the per-conversation route. For the
  // new-conversation key they stay memory-only, same as before.
  const enqueueLatestThreadRuntimeSelection = useCallback((threadId: string) => {
    if (pausedPersistenceThreadIdsRef.current.has(threadId)) {
      deferredPersistenceThreadIdsRef.current.add(threadId);
      return false;
    }
    void enqueueLatestThreadRuntimePersistence(
      persistenceQueuesRef.current,
      threadId,
      () => {
        const token = tokenRef.current;
        const rawSelection = threadSelectionsRef.current[threadId];
        if (!token || !rawSelection) return null;
        const selection = gateExternalCliDisplayMode(gateSaVmSelectionForBackend(rawSelection), externalCliWebModeEnabledRef.current);
        return {
          token,
          selection: {
            threadId,
            providerId: selection.providerId,
            groupId: selection.groupId,
            model: selection.model,
            reasoningEffort: selection.reasoningEffort,
            freeAutoCompactEnabled: selection.freeAutoCompactEnabled,
            freeAutoCompactThreshold: selection.freeAutoCompactThreshold,
            freeAutoCompactModel: selection.freeAutoCompactModel,
            freeAutoCompactProviderId: selection.freeAutoCompactProviderId,
            freeAutoCompactGroupId: selection.freeAutoCompactGroupId,
            compactMode: selection.compactMode,
            jevCompressThreshold: selection.jevCompressThreshold,
            permission: selection.permission,
            agents: selection.agents,
            cliBackend: selection.cliBackend,
            displayMode: selection.displayMode,
            fastModeEnabled: selection.fastModeEnabled,
            planModeEnabled: selection.planModeEnabled,
            vmEnabled: selection.vmEnabled,
            vmPolicy: selection.vmPolicy
          }
        };
      },
      ({ token, selection }) => updateThreadRuntimeMetadata(token, selection),
      (error) => console.warn("[thread runtime] failed to save selection", { threadId, error })
    );
    return true;
  }, []);

  const updateRuntimeSelectionAndPersist = useCallback((patch: Partial<ThreadRuntimeSelection>) => {
    const threadId = selectionKeyRef.current;
    updateRuntimeSelection(patch);
    if (threadId !== NEW_CONVERSATION_SELECTION_KEY && enqueueLatestThreadRuntimeSelection(threadId)) {
      enqueuedPersistenceRevisionRef.current[threadId] = selectionRevisionRef.current[threadId] ?? 0;
    }
  }, [enqueueLatestThreadRuntimeSelection, updateRuntimeSelection]);

  const setSelectedModel = useCallback((model: string) => updateRuntimeSelectionAndPersist({ model }), [updateRuntimeSelectionAndPersist]);
  const setReasoningEffort = useCallback((reasoningEffort: string) => {
    const defaults = applyReasoningEffortAgentDefaults(reasoningEffort, selectionForThread(selectionKeyRef.current).agents);
    updateRuntimeSelectionAndPersist(defaults);
  }, [selectionForThread, updateRuntimeSelectionAndPersist]);
  const setActiveProviderId = useCallback((providerId: string | null) => updateRuntimeSelectionAndPersist({ providerId }), [updateRuntimeSelectionAndPersist]);
  const setActiveGroupId = useCallback((groupId: string | null) => updateRuntimeSelectionAndPersist({ groupId }), [updateRuntimeSelectionAndPersist]);
  const setRuntimePermission = useCallback((permission: PermissionPresetId, confirmed = false) => {
    permissionTouchedRef.current[selectionKeyRef.current] = true;
    updateRuntimeSelection({
      permission,
      dangerBypassConfirmed: permission === "dangerBypass" ? confirmed : false
    });
  }, [updateRuntimeSelection]);

  const applyDefaultNewChatSelection = useCallback((providers: ProviderConfig[]) => {
    // For non-opencode backends the default relay is the managed free channel
    // (CodexUltraFree / omniroute-free, KiloCode group), matching the top-bar
    // default. opencode backends keep their previous deepkey-first default.
    const pendingSelection = threadSelectionsRef.current[NEW_CONVERSATION_SELECTION_KEY];
    if (pendingSelection?.cliBackend === "kiro") return true;
    if (pendingSelection?.displayMode === "tui" && pendingSelection.providerId && pendingSelection.model) return true;
    const newChatCliBackend = pendingSelection?.cliBackend;
    const isOpencode = isOpencodeCliBackend(newChatCliBackend) || isOpencodeV2CliBackend(newChatCliBackend);
    const freeProvider = providers.find((provider) => provider.id === OMNIROUTE_FREE_PROVIDER_ID);
    const defaultProvider = !isOpencode && freeProvider
      ? freeProvider
      : providers.find((provider) => /deepkey/i.test(provider.id) || /deepkey/i.test(provider.name)) ?? providers[0];
    if (!defaultProvider) return false;
    const groups = defaultProvider.groups ?? [];
    const isFreeChannel = defaultProvider.id === OMNIROUTE_FREE_PROVIDER_ID;
    const defaultGroup = isFreeChannel
      ? groups.find((group) => group.id === KILOCODE_GROUP_ID)
        ?? groups.find((group) => group.id !== "image" && group.kind !== "image")
        ?? groups[0]
        ?? null
      : groups.find((group) => group.id === "codex" || /codex/i.test(group.id) || /codex/i.test(group.name))
        ?? groups.find((group) => group.kind !== "image")
        ?? groups[0]
        ?? null;
    const models = defaultGroup?.models ?? defaultProvider.nativeModels ?? [];
    const preferredModel = isFreeChannel
      ? (models.find((model) => /kilo-auto\/free$/i.test(model)) ?? models.find((model) => /kilo-auto/i.test(model)) ?? models[0] ?? "")
      : (models.find((model) => model === "gpt-5.5") ?? models[0] ?? "");
    setThreadRuntimeSelections((current) => {
      const next = patchSelection(current, NEW_CONVERSATION_SELECTION_KEY, {
        providerId: defaultProvider.id,
        groupId: defaultGroup?.id ?? null,
        model: preferredModel,
        vmEnabled: false,
        vmPolicy: undefined
      }, externalCliWebModeEnabledRef.current);
      threadSelectionsRef.current = next;
      return next;
    });
    return true;
  }, []);

  const setThreadRuntimePersistencePaused = useCallback((threadId: string, paused: boolean) => {
    if (paused) {
      pausedPersistenceThreadIdsRef.current.add(threadId);
      return;
    }
    pausedPersistenceThreadIdsRef.current.delete(threadId);
    if (!deferredPersistenceThreadIdsRef.current.delete(threadId)) return;
    const revision = selectionRevisionRef.current[threadId] ?? 0;
    if (enqueueLatestThreadRuntimeSelection(threadId)) {
      enqueuedPersistenceRevisionRef.current[threadId] = revision;
    }
  }, [enqueueLatestThreadRuntimeSelection]);

  useEffect(() => {
    const token = input.token;
    if (!token) return;
    for (const [threadId, selection] of Object.entries(threadRuntimeSelections)) {
      if (threadId === NEW_CONVERSATION_SELECTION_KEY || !selection) continue;
      const revision = selectionRevisionRef.current[threadId] ?? 0;
      if (revision === 0 || (enqueuedPersistenceRevisionRef.current[threadId] ?? 0) >= revision) continue;
      if (enqueueLatestThreadRuntimeSelection(threadId)) {
        enqueuedPersistenceRevisionRef.current[threadId] = revision;
      }
    }
  }, [enqueueLatestThreadRuntimeSelection, input.token, threadRuntimeSelections]);

  useEffect(() => {
    seedThreadRuntimeSelection(runtimeSelectionKey);
  }, [runtimeSelectionKey, seedThreadRuntimeSelection]);

  return {
    threadRuntimeSelections,
    imageRuntimeSelections,
    runtimeSelectionKey,
    runtimeSelection,
    imageRuntimeSelection,
    selectedModelRef,
    selectionForThread,
    historySelectionForThread,
    hydratePreferences,
    updateRuntimeSelection,
    updateRuntimeSelectionAndPersist,
    updateRuntimeSelectionForKey,
    updateNewConversationRuntimeSelection,
    patchThreadRuntimeSelection,
    seedThreadRuntimeSelection,
    setSelectedModel,
    setReasoningEffort,
    setActiveProviderId,
    setActiveGroupId,
    setRuntimePermission,
    updateImageRuntimeSelection,
    loadPersistedThreadRuntimeSelection,
    persistThreadRuntimeSelection,
    awaitThreadRuntimePersistence,
    setThreadRuntimePersistencePaused,
    applyDefaultNewChatSelection
  };
}

export function parseThreadRuntimeSelections(value: unknown, externalCliWebModeEnabled = false): Record<string, ThreadRuntimeSelection> {
  const parsed = record(value);
  if (!parsed) return {};
  return Object.fromEntries(Object.entries(parsed).flatMap(([key, entry]) => {
    const selection = record(entry) as Partial<ThreadRuntimeSelection> | null;
    if (!selection || typeof selection.model !== "string" || typeof selection.reasoningEffort !== "string") return [];
    if (selection.providerId !== null && typeof selection.providerId !== "string") return [];
    if (selection.groupId !== null && typeof selection.groupId !== "string") return [];
    const restoredPermission = restoreThreadRuntimePermission({
      isNewConversation: key === NEW_CONVERSATION_SELECTION_KEY,
      permission: selection.permission,
      permissionSchemaVersion: selection.permissionSchemaVersion,
      dangerBypassConfirmed: selection.dangerBypassConfirmed
    });
    const freeAutoCompactModel = normalizeFreeAutoCompactModel(selection.freeAutoCompactModel);
    const storedFreeAutoCompactProviderId = normalizeFreeAutoCompactRoutePart(selection.freeAutoCompactProviderId);
    const storedFreeAutoCompactGroupId = normalizeFreeAutoCompactRoutePart(selection.freeAutoCompactGroupId);
    const upgradesLegacyFreeModelSelection = Boolean(
      freeAutoCompactModel
      && !storedFreeAutoCompactProviderId
      && !storedFreeAutoCompactGroupId
    );
    return [[key, gateExternalCliDisplayMode(gateSaVmSelectionForBackend({
      providerId: selection.providerId ?? null,
      groupId: selection.groupId ?? null,
      model: selection.model,
      reasoningEffort: selection.reasoningEffort,
      freeAutoCompactEnabled: selection.freeAutoCompactEnabled === true,
      freeAutoCompactThreshold: normalizeFreeAutoCompactThreshold(selection.freeAutoCompactThreshold),
      freeAutoCompactModel,
      freeAutoCompactProviderId: upgradesLegacyFreeModelSelection ? FREE_COMPACT_PROVIDER_ID : storedFreeAutoCompactProviderId,
      freeAutoCompactGroupId: upgradesLegacyFreeModelSelection ? FREE_COMPACT_GROUP_ID : storedFreeAutoCompactGroupId,
      compactMode: normalizeCompactMode(selection.compactMode ?? (selection.freeAutoCompactEnabled === true ? "cheap" : "off")),
      jevCompressThreshold: normalizeJevCompressThreshold(selection.jevCompressThreshold),
      fastModeEnabled: selection.fastModeEnabled === true,
      planModeEnabled: selection.planModeEnabled === true,
      vmEnabled: key === NEW_CONVERSATION_SELECTION_KEY ? false : selection.vmEnabled === true,
      vmPolicy: key === NEW_CONVERSATION_SELECTION_KEY ? undefined : selection.vmPolicy ?? (selection.vmEnabled ? createDefaultSaVmPolicyConfig() : undefined),
      agents: parseAgentRuntimeOverride(selection.agents),
      cliBackend: normalizeThreadCliBackend(selection.cliBackend),
      displayMode: normalizeThreadDisplayMode(selection.displayMode),
      ...restoredPermission
    } satisfies ThreadRuntimeSelection), externalCliWebModeEnabled)]];
  }));
}

export function mergePersistedRuntimeRouteSelection(
  fallback: Pick<ThreadRuntimeSelection, "providerId" | "groupId" | "model">,
  persisted: Partial<Pick<ThreadRuntimeSelection, "providerId" | "groupId" | "model">>
): Pick<ThreadRuntimeSelection, "providerId" | "groupId" | "model"> {
  return {
    providerId: persisted.providerId || fallback.providerId,
    groupId: persisted.groupId || fallback.groupId,
    model: persisted.model || fallback.model
  };
}

export function threadRuntimeSelectionsForPreferences(
  selections: Record<string, ThreadRuntimeSelection>
): Record<string, ThreadRuntimeSelection> {
  const newConversationSelection = selections[NEW_CONVERSATION_SELECTION_KEY];
  return newConversationSelection
    ? { [NEW_CONVERSATION_SELECTION_KEY]: { ...newConversationSelection, vmEnabled: false, vmPolicy: undefined } }
    : {};
}

export function parseAgentRuntimeOverride(value: unknown): AgentRuntimeOverride {
  return parseSharedAgentRuntimeOverride(value);
}

export function applyThreadRuntimeSelectionPatch(
  selections: Record<string, ThreadRuntimeSelection>,
  revisions: Record<string, number>,
  key: string,
  patch: Partial<ThreadRuntimeSelection>,
  externalCliWebModeEnabled = false
): ThreadRuntimeSelectionState {
  const nextSelections = patchSelection(selections, key, patch, externalCliWebModeEnabled);
  if (nextSelections === selections) return { selections, revisions };
  return {
    selections: nextSelections,
    revisions: { ...revisions, [key]: (revisions[key] ?? 0) + 1 }
  };
}

export function mergeHydratedThreadRuntimeSelections(
  current: Record<string, ThreadRuntimeSelection>,
  hydrated: Record<string, ThreadRuntimeSelection>,
  revisions: Record<string, number>
): Record<string, ThreadRuntimeSelection> {
  const next = { ...current };
  for (const [key, selection] of Object.entries(hydrated)) {
    // Preferences are an initial snapshot. Preserve anything the user changed
    // while that snapshot was being fetched or applied.
    if ((revisions[key] ?? 0) === 0) next[key] = selection;
  }
  return next;
}

/**
 * Restore a history thread's permission from an authoritative source (server
 * metadata when present, otherwise the history-derived fallback). The metadata
 * branches that only fill relay/model route fields previously left the seeded
 * permission in place. That is both user-facing (a low permission makes
 * `permissionToTurnOverrides` emit approvalPolicy "on-request", so opencode
 * fires a `permission.asked` for every tool -> stacked approval cards) and
 * destructive (the send path persists the loaded permission back to the
 * server, permanently downgrading the saved value).
 *
 * `touched` protects an explicit in-session user choice; otherwise the saved
 * permission wins. Mirrors the normal metadata branch (lines ~378-380).
 */
export function restoreHistoryPermissionSelection(
  existing: ThreadRuntimeSelection,
  savedPermission: PermissionPresetId | null | undefined,
  touched: boolean
): ThreadRuntimeSelection {
  if (touched || !savedPermission) return existing;
  if (existing.permission === savedPermission
    && existing.dangerBypassConfirmed === (savedPermission === "dangerBypass")) {
    return existing;
  }
  return {
    ...existing,
    permission: savedPermission,
    permissionSchemaVersion: THREAD_RUNTIME_PERMISSION_SCHEMA_VERSION,
    dangerBypassConfirmed: savedPermission === "dangerBypass"
  };
}

/**
 * Fill empty route fields of an existing (seeded) selection from a history-
 * derived fallback. Only fields that are currently empty/default are replaced;
 * any real value already present is kept. This lets old history threads whose
 * modelProvider/model live in the history catalog (but have no server metadata
 * row) restore their relay instead of showing "Default relay".
 *
 * `attempted` is preserved (not reset) so a stale snapshot can still be rejected.
 */
export function mergeHistoryRouteSelection(
  existing: ThreadRuntimeSelection,
  fallback: ThreadRuntimeSelection
): ThreadRuntimeSelection {
  const next: ThreadRuntimeSelection = { ...existing };
  if (!next.providerId && fallback.providerId) next.providerId = fallback.providerId;
  if (!next.groupId && fallback.groupId) next.groupId = fallback.groupId;
  if (!next.model && fallback.model) next.model = fallback.model;
  if (!next.reasoningEffort && fallback.reasoningEffort) next.reasoningEffort = fallback.reasoningEffort;
  return next;
}

export function applyPersistedThreadRuntimeSelection(
  selections: Record<string, ThreadRuntimeSelection>,
  revisions: Record<string, number>,
  threadId: string,
  requestRevision: number,
  persisted: ThreadRuntimeSelection,
  replaceExisting: boolean
): Record<string, ThreadRuntimeSelection> {
  if ((revisions[threadId] ?? 0) !== requestRevision) return selections;
  const existing = selections[threadId];
  if (!replaceExisting && existing) return selections;
  if (existing && threadRuntimeSelectionsEqual(existing, persisted)) return selections;
  return { ...selections, [threadId]: persisted };
}

export function enqueueLatestThreadRuntimePersistence(
  queues: Map<string, Promise<void>>,
  threadId: string,
  readLatest: () => ThreadRuntimePersistenceRequest | null,
  persist: (request: ThreadRuntimePersistenceRequest) => Promise<unknown>,
  onError: (error: unknown) => void = () => undefined
): Promise<void> {
  const previous = queues.get(threadId) ?? Promise.resolve();
  const task = previous.catch(() => undefined).then(async () => {
    const latest = readLatest();
    if (latest) await persist(latest);
  }).catch(onError).finally(() => {
    if (queues.get(threadId) === task) queues.delete(threadId);
  });
  queues.set(threadId, task);
  return task;
}

function patchSelection(
  current: Record<string, ThreadRuntimeSelection>,
  key: string,
  patch: Partial<ThreadRuntimeSelection>,
  externalCliWebModeEnabled = false
): Record<string, ThreadRuntimeSelection> {
  const base = selectionForKey(current, key);
  const next = gateExternalCliDisplayMode(gateSaVmSelectionForBackend({ ...base, ...patch }), externalCliWebModeEnabled);
  if (patch.permission) next.permissionSchemaVersion = THREAD_RUNTIME_PERMISSION_SCHEMA_VERSION;
  if (patch.permission && patch.permission !== "dangerBypass" && patch.dangerBypassConfirmed === undefined) {
    next.dangerBypassConfirmed = false;
  }
  if (threadRuntimeSelectionsEqual(base, next)) return current;
  return { ...current, [key]: next };
}

function threadRuntimeSelectionsEqual(left: ThreadRuntimeSelection, right: ThreadRuntimeSelection): boolean {
  return left.providerId === right.providerId
    && left.groupId === right.groupId
    && left.model === right.model
    && left.reasoningEffort === right.reasoningEffort
    && left.freeAutoCompactEnabled === right.freeAutoCompactEnabled
    && left.freeAutoCompactThreshold === right.freeAutoCompactThreshold
    && left.freeAutoCompactModel === right.freeAutoCompactModel
    && left.freeAutoCompactProviderId === right.freeAutoCompactProviderId
    && left.freeAutoCompactGroupId === right.freeAutoCompactGroupId
    && left.compactMode === right.compactMode
    && left.jevCompressThreshold === right.jevCompressThreshold
    && left.permission === right.permission
    && left.permissionSchemaVersion === right.permissionSchemaVersion
    && left.dangerBypassConfirmed === right.dangerBypassConfirmed
    && left.fastModeEnabled === right.fastModeEnabled
    && left.planModeEnabled === right.planModeEnabled
    && left.vmEnabled === right.vmEnabled
    && JSON.stringify(left.vmPolicy) === JSON.stringify(right.vmPolicy)
    && left.agents === right.agents
    && left.cliBackend === right.cliBackend
    && left.displayMode === right.displayMode;
}

function normalizeFreeAutoCompactThreshold(value: unknown): number {
  const numeric = typeof value === "number" ? value : Number(value);
  if (!Number.isFinite(numeric)) return 80;
  return Math.min(95, Math.max(50, Math.round(numeric)));
}

function normalizeCompactMode(value: unknown): CompactMode {
  return value === "cheap" || value === "jev-sub" || value === "jev-token" ? value : "off";
}

function normalizeJevCompressThreshold(value: unknown): number {
  const numeric = typeof value === "number" ? value : Number(value);
  if (!Number.isFinite(numeric)) return 85;
  return Math.min(95, Math.max(50, Math.round(numeric)));
}

function normalizeFreeAutoCompactModel(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed.length > 0 && trimmed.length <= 512 ? trimmed : null;
}

function normalizeFreeAutoCompactRoutePart(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  return trimmed.length > 0 && trimmed.length <= 512 ? trimmed : null;
}

function selectionForKey(selections: Record<string, ThreadRuntimeSelection>, key: string): ThreadRuntimeSelection {
  if (key === NEW_CONVERSATION_SELECTION_KEY) {
    return selections[key] ?? DEFAULT_RUNTIME_SELECTION;
  }
  return selections[key] ?? defaultHistorySelection();
}

export function defaultHistorySelection(): ThreadRuntimeSelection {
  return {
    ...DEFAULT_RUNTIME_SELECTION,
    // Unknown history threads default to codex, not mini: codex is the native
    // default everywhere else (normalizeThreadCliBackend, sidebar `?? "codex"`,
    // server default route), while mini threads always self-identify via file,
    // session or persisted metadata. Inheriting the new-conversation default
    // ("mini") here mislabeled metadata-less codex threads as mini on reopen
    // and misrouted their next turn (param cliBackend=mini short-circuits the
    // server's mini file-check). New-conversation default stays mini.
    cliBackend: "mini",
    permission: "dangerBypass",
    permissionSchemaVersion: THREAD_RUNTIME_PERMISSION_SCHEMA_VERSION,
    dangerBypassConfirmed: true
  };
}

function readThreadRuntimeSelections(externalCliWebModeEnabled = false): Record<string, ThreadRuntimeSelection> {
  try {
    const codex = parseThreadRuntimeSelections(JSON.parse(localStorage.getItem(CODEX_RUNTIME_SELECTIONS_STORAGE_KEY) ?? "{}"), externalCliWebModeEnabled);
    const mini = parseThreadRuntimeSelections(JSON.parse(localStorage.getItem(MINI_RUNTIME_SELECTIONS_STORAGE_KEY) ?? "{}"), externalCliWebModeEnabled);
    return { ...codex, ...mini };
  } catch {
    return {};
  }
}

function readImageRuntimeSelections(): Record<string, ImageRuntimeSelection> {
  try {
    return parseImageRuntimeSelections(JSON.parse(localStorage.getItem("codex-ultra.image-runtime-selections") ?? "{}"));
  } catch {
    return {};
  }
}

function record(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : null;
}

export function runtimeSelectionFallbackForThread(
  thread: ThreadEntry | undefined,
  fallback: ThreadRuntimeSelection
): ThreadRuntimeSelection {
  if (!thread) return fallback;
  return {
    ...fallback,
    // Session model truth (decoded relay provider/group by
    // the ococ adapter) wins over a stale web selection so
    // TUI and web composer agree on the same session.
    providerId: thread.providerId?.trim() || thread.modelProvider?.trim() || fallback.providerId,
    groupId: thread.groupId?.trim() || fallback.groupId,
    model: thread.model?.trim() || fallback.model,
    reasoningEffort: thread.reasoningEffort?.trim() || fallback.reasoningEffort || "medium",
    cliBackend: thread.cliBackend
      ? normalizeThreadCliBackend(thread.cliBackend)
      : (fallback.cliBackend ?? "mini")
  };
}
