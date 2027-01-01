import { useCallback, useEffect, useRef, useState, type Dispatch, type MutableRefObject, type SetStateAction } from "react";
import type { ComposerImageAttachment, ComposerMention } from "../../state/codexClient";
import type { StartCodexTurnOptions } from "./appConstants";
import {
  FREE_MODEL_LICENSE_ENFORCEMENT_ENABLED,
  hasEnhanceToolsEnabled,
  permissionToTurnOverrides,
  type JsonValue,
  type ProviderConfig,
} from "@codex-ui/shared";
import {
  composerInputToUserInput,
  fetchFreeModelAccessStatus,
  fetchWorkspaceGit,
  importOmniRouteFreeRelay,
  reviewStartTurnToWorkbenchTurn,
  saveImageHistory,
  type ClientState,
  type ModelEntry,
  type PendingServerRequest,
  type ThreadEntry,
  type WorkbenchTurn,
} from "../../state/codexClient";
import {
  asRecord,
  debugLog,
  errorMessage,
  formatDiffNotice,
  formatErrorText,
  parseReviewCommand,
  reviewTargetLabel,
  sideChatTitle,
  stringValue,
  turnContainsCompletedImplementationPlan,
  waitForNextPaint,
  withTimeout,
} from "./appUtils";
import { buildSaVmThreadConfig, enhanceDeveloperInstructions, enhanceDynamicToolSpec, saVmDeveloperInstructions, saVmDynamicToolSpec } from "../cli/saVmExecutionSpec";
import { scheduleTaskDynamicToolSpec, SCHEDULE_TASK_INSTRUCTIONS } from "../cli/scheduleTaskSpec";
import { dynamicToolsWithControlPlane, CONTROL_PLANE_INSTRUCTIONS } from "../cli/controlPlaneSpec";
import { addWorkspaceRpcMetadata } from "./sshUtils";
import { buildFailedImageThreadItems, buildImageThreadItems, buildLocalImageThreadTurns, buildPendingImageThreadItems } from "../../imageThreadHistory";
import { buildServerRequestDecisionResponse } from "../../serverRequests";
import { checkFreeCompactionReadiness, describeFreeCompactionUnready, shouldRefreshFreeCompactionModels } from "../../../frontends/free-mode/src/free/freeCompactionReadiness";
import { FREE_AUTOCOMPACT_COOLDOWN_MS } from "../../../frontends/free-mode/src/free/freeAutoCompactPreferences";
import { executeImageCommandRequest } from "../../imageCommand";
import { isThreadWriterConflict } from "../threadWriterConflict";
import { latestActionableRunningTurn, runningTurnsForThread } from "../transcripts/topicRuntimeIndex";
import { interruptTurnWithRetry } from "../turnInterruptRetry";
import { normalizeWorkspaceCwd, normalizeWorkspaceRoots } from "../../workspacePaths";
import { parseComposerSlashCommand, type ComposerSlashCommand } from "../../composer/composerSlashCommands";
import { parseGoalObjectiveWithBudget } from "../goals/goalState";
import { renameThreadAcrossCatalogs } from "../threads/threadCatalog";
import { contextUsageMetrics, resolveDisplayedContextWindow } from "../../contextUsage";
import { resolveEffectiveTurnCliBackend } from "../cli/resolveEffectiveTurnCliBackend";
import { resolveImageRuntime } from "../../imageRuntime";
import { isLikelyImageModelId, resolveProviderSelectionId, resolveSelectedModel, resolveSelectedModelProvider, resolveTextRuntimeGroupId } from "./modelSelectionUtils";
import { resolveThreadWorkspace } from "../threads/editConversation";
import { PLAN_CONTINUATION_PROMPT, shouldAutomaticallyContinuePlan } from "../../planContinuation";
import { AGY_OFFICIAL_MODELS } from "./appConstants";
import { DEFAULT_CLI_BACKEND } from "../cli/cliPlugins";
import { parseSideChatModelOverride, resolveSideChatReasoningEffort, SIDE_CHAT_DUCK_GROUP_ID, SIDE_CHAT_DUCK_PROVIDER_ID, shouldSendSideChatWebSearch } from "../sidechat/sideChatDuckDefaults";
import { reasoningOptionsForModel } from "../../modelReasoning";
import { buildAgentThreadConfig } from "../runtime/useThreadRuntimeSelections";
import { composerTextToTuiSubmitDelay, formatComposerTextForTui, getThreadTuiSession, hasPendingThreadTuiLaunch } from "../../threadTuiRegistry";
import { effectiveThreadDisplayMode } from "../runtime/threadDisplayMode";
import type { SideChatTab } from "../../components/SideChatPanel";
import type { CliBackend } from "@codex-ui/shared";

import type { ComposerCoreInput } from "./composerCoreContext";
import type { useComposerAssists } from "./useComposerAssists";
import type { RightWorkspaceTab } from "../../components/RightWorkspacePanel";
import type { ThreadTokenUsageState } from "../../components/ChatPanel";
import type { useTopicTranscriptRuntime } from "../transcripts/useTopicTranscriptRuntime";

type TuiComposerSendResult = "sent" | "paste-failed" | "submit-failed";

function isWindowsClient(): boolean {
  if (typeof navigator === "undefined") return false;
  return /win/i.test(navigator.platform ?? "") || /Windows/i.test(navigator.userAgent ?? "");
}

export async function sendComposerTextToTui(
  client: ComposerCoreInput["client"],
  terminalId: string,
  text: string
): Promise<TuiComposerSendResult> {
  const paste = formatComposerTextForTui(text);
  try {
    await client.rpc("terminal/write", { terminalId, data: paste });
  } catch {
    return "paste-failed";
  }
  await new Promise((resolve) => setTimeout(resolve, composerTextToTuiSubmitDelay(paste, isWindowsClient())));
  try {
    await client.rpc("terminal/write", { terminalId, data: "\r" });
  } catch {
    return "submit-failed";
  }
  return "sent";
}

export function useComposerSend(input: ComposerCoreInput & {
  startCodexTurn: (text: string, images: ComposerImageAttachment[], mentions: ComposerMention[], options?: StartCodexTurnOptions) => Promise<string | null>;
  ensureActiveThread: () => Promise<string>;
  planModeEnabled: boolean;
  isMiniBackend: boolean;
  resumeThreadFromSlash: ReturnType<typeof useComposerAssists>["resumeThreadFromSlash"];
  compactActiveThread: ReturnType<typeof useComposerAssists>["compactActiveThread"];
  startReview: ReturnType<typeof useComposerAssists>["startReview"];
  runImageCommand: ReturnType<typeof useComposerAssists>["runImageCommand"];
  renameActiveThread: ReturnType<typeof useComposerAssists>["renameActiveThread"];
  setGoalForActiveThread: ReturnType<typeof useComposerAssists>["setGoalForActiveThread"];
  showDiffToRemote: ReturnType<typeof useComposerAssists>["showDiffToRemote"];
  sideChatTabs: SideChatTab[];
  setSideChatTabs: Dispatch<SetStateAction<SideChatTab[]>>;
  setSideChatError: Dispatch<SetStateAction<string | null>>;
  sideChatInFlightRef: MutableRefObject<Set<string>>;
  setRightWorkspaceTab: Dispatch<SetStateAction<RightWorkspaceTab>>;
  setRightWorkspaceVisible: Dispatch<SetStateAction<boolean>>;
  threadTokenUsage: Record<string, ThreadTokenUsageState>;
  transcriptRuntime: ReturnType<typeof useTopicTranscriptRuntime>;
  setActiveGoalStatus: import("../goals/useGoalLifecycle").GoalLifecycle["setGoalStatus"];
  disablePlanAutoContinuation: (threadId?: string) => void;
  threadGoals: Record<string, import("../../components/ChatPanel").GoalBannerState>;
  setWelcomeDismissed: Dispatch<SetStateAction<boolean>>;
  setStatsPanelScope: Dispatch<SetStateAction<"status" | "stats" | null>>;
  requestNewSession: (permission: import("@codex-ui/shared").PermissionPresetId) => void;
  openSettings: (section?: import("../../settings/SettingsDrawer").SettingsSectionId, pluginTab?: import("../../components/CodexPluginSettingsPanel").CodexPluginSettingsTab, relayTarget?: { providerId?: string; groupId?: string }) => void;
  clearActiveGoal: import("../goals/useGoalLifecycle").GoalLifecycle["clearActiveGoal"];
  providersRef: MutableRefObject<ProviderConfig[]>;
  freeCompactBarrierRef: MutableRefObject<(() => Promise<void>) | null>;
  jevCompressDirectiveRef: MutableRefObject<((options?: { threadId?: string }) => Promise<string | void>) | null>;
}) {
  const {
    state, dispatch, client, t, runtimeSelection, workspaceMode, cwd, sshCommand,
    additionalRoots, workspaceFilePath, workspaceSelectionPending, localWorkspaceDefaultPath,
    activeProviderId, activeGroupId, selectedModel, reasoningEffort, reasoningOptions,
    permission, isClaudeBackend, isAgyBackend, isGrokBackend, isPiBackend, isOpencodeBackend, isOpencodeV2Backend,
    fastModeEnabled, dangerBypassPermissionConfirmed, enablePlanAutoContinuation, codexConfig,
    freebuffSession, freebuffAutoFailover, refreshFreebuffSession, ensureRuntimeProviderActivated,
    refreshProviders, applyHistoryThreads, loadAuditEvents, resumeThreadAutoNudge, cwdForThread,
    activeThreadIdRef, allHistoryThreadsRef, turnsRef, activatedProviderSelectionRef,
    pendingSendGateRef, interruptTurnGateRef, startCodexTurnInFlightRef, planContinuationTimersRef,
    writerConflictThreadIdsRef, contextWindowByTurnIdRef, pendingContextWindowByThreadRef,
    optimisticThreadIdsRef, splitMutationEpochRef, topicTranscriptStore, setPendingAppends,
    setPendingAcceptedThreads, setClosedTaskTabIds, setTaskTabOrder, setSplitView,
    setWorkspaceLayout, setComposerSuggestion, setDangerDialogAcknowledged, setDangerDialogIntent,
    setFreebuffFallbackSuggestion, setFreebuffSwitchDialogOpen, setFreebuffSwitchTargetModel,
    setNewChatSetupOpen, setOfficialLoginNotice, setOfficialLoginOpen, setPendingNewConversationCount,
    setSlashNotice, setSshInstallConfirming, setSshInstallError, setSshPreflightIssue,
    selectionForThread, patchThreadRuntimeSelection, persistThreadRuntimeSelection,
    loadPersistedThreadRuntimeSelection, updateNewConversationRuntimeSelection, setSelectedModel, suppressThreadAutoNudge,
  } = input;
  const { authSession, imageRuntimeSelection, historySelectionForThread, updateRuntimeSelection, updateImageRuntimeSelection, setThreadRuntimePersistencePaused, awaitThreadRuntimePersistence } = input;
  const {
    startCodexTurn, ensureActiveThread, planModeEnabled, isMiniBackend, resumeThreadFromSlash,
    compactActiveThread, startReview, runImageCommand, renameActiveThread, setGoalForActiveThread,
    showDiffToRemote, sideChatTabs, setSideChatTabs, setSideChatError, sideChatInFlightRef,
    setRightWorkspaceTab, setRightWorkspaceVisible, threadTokenUsage, transcriptRuntime,
    setActiveGoalStatus, disablePlanAutoContinuation, threadGoals, setWelcomeDismissed,
    setStatsPanelScope, requestNewSession, openSettings, clearActiveGoal, providersRef,
    freeCompactBarrierRef, jevCompressDirectiveRef,
  } = input;
  const handleComposerSlashCommand = useCallback(
    async (command: ComposerSlashCommand, images: ComposerImageAttachment[], mentions: ComposerMention[]) => {
      switch (command.type) {
        case "image":
          await runImageCommand(command, images);
          return;
        case "fast":
          updateRuntimeSelection({ fastModeEnabled: command.enabled ?? !fastModeEnabled });
          return;
        case "stats":
          setStatsPanelScope(command.scope);
          return;
        case "assistantTurn":
          await startCodexTurn(command.prompt, images, mentions);
          return;
        case "plan":
          if (command.action === "toggle") {
            if (planModeEnabled) disablePlanAutoContinuation();
            updateRuntimeSelection({ planModeEnabled: !planModeEnabled });
            return;
          }
          if (command.action === "on") {
            updateRuntimeSelection({ planModeEnabled: true });
            return;
          }
          if (command.action === "off") {
            disablePlanAutoContinuation();
            updateRuntimeSelection({ planModeEnabled: false });
            return;
          }
          updateRuntimeSelection({ planModeEnabled: true });
          await startCodexTurn(command.prompt, images, mentions, {
            collaborationMode: "plan",
            enablePlanAutoContinuation: true
          });
          return;
        case "goal":
          if (command.action === "set") {
            await setGoalForActiveThread(command.objective);
            return;
          }
          if (command.action === "clear") {
            await clearActiveGoal();
            return;
          }
          if (command.action === "pause") {
            await setActiveGoalStatus("paused");
            return;
          }
          if (command.action === "resume") {
            await setActiveGoalStatus("active");
            return;
          }
          if (command.action === "complete") {
            await setActiveGoalStatus("complete");
            return;
          }
          if (command.action === "edit") {
            const existing = state.activeThreadId ? threadGoals[state.activeThreadId] : null;
            setComposerSuggestion({ id: `goal-edit-${Date.now()}`, text: existing ? `/goal ${existing.objective}` : "/goal " });
            return;
          }
          setStatsPanelScope("status");
          return;
        case "rename":
          await renameActiveThread(command.name);
          return;
        case "review": {
          const review = parseReviewCommand(command.value);
          await startReview(review.target, review.delivery);
          return;
        }
        case "diff":
          await showDiffToRemote();
          return;
        case "compact":
          await compactActiveThread();
          return;
        case "swarm":
          if (isAgyBackend) {
            // agy implements /swarm internally (coordinator + worker conversations,
            // board.jsonl state). Forward the raw slash text so the CLI expands it
            // instead of the Web layer silently dropping the task.
            await startCodexTurn(`/swarm ${command.task}`, images, mentions);
            return;
          }
          setSlashNotice({
            id: `swarm-slash-${Date.now()}`,
            title: "/swarm requires the Antigravity (agy) backend",
            message: "Switch the CLI backend to agy to run a swarm, or use the multi-agent settings for Codex.",
            severity: "warning"
          });
          return;
        case "resumeThread":
          await resumeThreadFromSlash(command.threadId);
          return;
        case "newConversation":
          requestNewSession(command.permission ?? permission);
          return;
        case "openSettings":
          openSettings(command.section, command.pluginTab);
          return;
        case "openWorkspace":
          setRightWorkspaceTab(command.tab);
          setRightWorkspaceVisible(true);
          return;
        case "backend":
          // ococ slash dispatch lives in the back-end adapter
          // (turn/start intercepts /name): exec commands run,
          // server commands go through session.command, panel
          // commands answer where they live, unknown names
          // error explicitly. External CLIs keep their own
          // native slash handling via the raw turn.
          await startCodexTurn(`/${command.name}${command.rest ? ` ${command.rest}` : ""}`, images, mentions);
          return;
        case "unsupported":
          if (isClaudeBackend || isAgyBackend || isGrokBackend || isPiBackend || isOpencodeBackend || isOpencodeV2Backend) {
            // The Claude/AGY CLI interprets some slash commands through its own
            // native handling; forward the raw text as a normal turn so the
            // CLI can process it instead of dropping it on a notice.
            await startCodexTurn(`/${command.name}`, images, mentions);
            return;
          }
          setSlashNotice({
            id: `unsupported-slash-${Date.now()}`,
            title: `/${command.name} is not available in Web`,
            message: "This Codex command requires a TUI-only workflow or a Web equivalent that is not implemented yet.",
            severity: "warning"
          });
          return;
      }
    },
    [
      clearActiveGoal,
      compactActiveThread,
      disablePlanAutoContinuation,
      isClaudeBackend,
      openSettings,
      permission,
      renameActiveThread,
      requestNewSession,
      resumeThreadFromSlash,
      runImageCommand,
      setActiveGoalStatus,
      setGoalForActiveThread,
      showDiffToRemote,
      startReview,
      startCodexTurn,
      state.activeThreadId,
      threadGoals
    ]
  );

  const sendToNativeTui = useCallback(async (text: string, images: ComposerImageAttachment[]): Promise<boolean | undefined> => {
    const activeThreadId = state.activeThreadId;
    // 同一异步流程里刚翻转 displayMode 时，闭包里的 runtimeSelection 仍是旧值；
    // selectionForThread 读同步更新的 ref，取它判断才不会把刚升 WEB 的线程又打回已下线的 TUI。
    const freshSelection = activeThreadId ? selectionForThread(activeThreadId) : runtimeSelection;
    const effectiveMode = effectiveThreadDisplayMode({ displayMode: freshSelection.displayMode, cliBackend: freshSelection.cliBackend, workspaceMode, externalCliWebModeEnabled: input.externalCliWebModeEnabled });
    if (effectiveMode === "terminal") {
      // Standalone terminal owns the keyboard; there is no composer turn
      // to send and nothing may be typed into the shell on the user's behalf.
      setSlashNotice({
        id: `terminal-no-composer-${Date.now()}`,
        title: t("threadTerminal.composerHidden"),
        message: t("threadTerminal.composerHiddenMessage"),
        severity: "info"
      });
      return false;
    }
    if (effectiveMode !== "tui") return undefined;
    const session = activeThreadId ? getThreadTuiSession(activeThreadId) : undefined;
    // 同帧内刚手动把线程升 WEB：全局 WEB 模式开关可能刚翻转、闭包里仍是旧值，
    // 有效模式会误判回 TUI；但 PTY 已停、会话已注销，此时必须放行到网页管道而非假装 TUI 未就绪。
    // （接管带图不再自动升 WEB，见 useWorkbenchRuntime 的路径并入文本处理。）
    if (!session && activeThreadId && !hasPendingThreadTuiLaunch(activeThreadId) && (images.length > 0 || freshSelection.displayMode === "web")) return undefined;
    if (!session) {
      const pending = !activeThreadId || hasPendingThreadTuiLaunch(activeThreadId);
      setSlashNotice({
        id: `tui-not-ready-${Date.now()}`,
        title: pending ? "Native TUI is starting" : "Native TUI is not ready",
        message: pending ? "Wait for the TUI to become ready, or switch to WEB before sending." : "Check the TUI settings, restart the TUI or switch to WEB before sending.",
        severity: pending ? "info" : "warning"
      });
      return false;
    }
    if (images.length > 0) {
      setSlashNotice({
        id: `tui-image-requires-web-${Date.now()}`, title: "Image attachments need WEB display",
        message: "Switch to WEB to send images, or send plain text to the native TUI.", severity: "warning"
      });
      return false;
    }
    const result = await sendComposerTextToTui(client, session.terminalId, text);
    if (result === "sent") {
      // Auto-name a TUI conversation from its first prompt (the equivalent
      // of running /rename): TUI turns bypass the web turn pipeline, so
      // bridge previews never get set and the thread would keep its
      // date-based fallback title. Best-effort: backends without
      // thread/name/set simply ignore the RPC failure.
      const title = text.replace(/\s+/g, " ").trim().slice(0, 80);
      const entry = activeThreadId ? state.threads.find((thread) => thread.id === activeThreadId) : undefined;
      const hasPriorTurn = activeThreadId
        ? state.turns.some((turn) => turn.threadId === activeThreadId && turn.items.length > 0)
        : false;
      if (title && activeThreadId && !hasPriorTurn && !entry?.name && !entry?.title && !entry?.preview?.trim()) {
        void client.rpc("thread/name/set", { threadId: activeThreadId, name: title })
          .then(() => {
            applyHistoryThreads(renameThreadAcrossCatalogs(allHistoryThreadsRef.current, state.threads, activeThreadId, title, entry?.cliBackend));
          })
          .catch(() => undefined);
      }
      return true;
    }
    setSlashNotice({
      id: `tui-${result}-${Date.now()}`,
      title: result === "submit-failed" ? "Sent to TUI, but submit failed" : "Native TUI write failed",
      message: result === "submit-failed" ? "The text was pasted into the native TUI, but Enter did not reach it. Press Enter in the TUI to run it." : "Check the terminal before retrying. No WEB turn was started.",
      severity: "warning"
    });
    return false;
  }, [applyHistoryThreads, client, runtimeSelection, selectionForThread, state.activeThreadId, state.threads, state.turns, workspaceMode, setSlashNotice]);

  const sendPrompt = useCallback(
    async (text: string, images: ComposerImageAttachment[], mentions: ComposerMention[], threadIdOverride?: string) => {
      setWelcomeDismissed(true);
      const slashCommand = parseComposerSlashCommand(text, images, mentions);
      if (slashCommand) {
        await handleComposerSlashCommand(slashCommand, images, mentions);
        return true;
      }
      // 定向发送到非激活线程（指挥中心 rail 的子代理页）：子代理是网页线程，直接按目标线程起回合，
      // 不走激活线程的 TUI 直输分支（那会把消息发错对话）。
      if (threadIdOverride) {
        const threadId = await startCodexTurn(text, images, mentions, { threadIdOverride });
        return Boolean(threadId);
      }
      // TUI display mode: while the thread's native CLI runs in the center
      // PTY, plain composer sends are typed into that same session instead of
      // starting a parallel web turn on a different provider/config. Image
      // attachments require WEB display rather than creating a second agent.
      // Slash commands above keep their web handling either way.
      const tuiResult = await sendToNativeTui(text, images);
      if (tuiResult !== undefined) return tuiResult;
      try { await freeCompactBarrierRef.current?.(); } catch (error) { console.warn("[free-auto-compact] barrier threw:", error); }
      let compressDirective = "";
      try { compressDirective = (await jevCompressDirectiveRef.current?.()) ?? ""; } catch (error) { console.warn("[jev-compress] directive threw:", error); }
      const activeTurn = state.activeThreadId ? latestActionableRunningTurn(state.turns, state.activeThreadId) : null;
      if (state.activeThreadId && activeTurn) {
        const threadId = await startCodexTurn(text, images, mentions, { steerOnly: true });
        return Boolean(threadId);
      }
      const threadId = await startCodexTurn(
        compressDirective ? `${text}\n\n${compressDirective}` : text,
        images,
        mentions,
        planModeEnabled
          ? { collaborationMode: "plan", enablePlanAutoContinuation: true, ...(compressDirective ? { displayText: text } : {}) }
          : (compressDirective ? { displayText: text } : {})
      );
      return Boolean(threadId);
    },
    [handleComposerSlashCommand, planModeEnabled, sendToNativeTui, startCodexTurn, state.activeThreadId, state.turns]
  );

  const steerPrompt = useCallback(
    async (text: string, images: ComposerImageAttachment[], mentions: ComposerMention[]) => {
      setWelcomeDismissed(true);
      const tuiResult = await sendToNativeTui(text, images);
      if (tuiResult !== undefined) return tuiResult;
      const threadId = await startCodexTurn(text, images, mentions, { steerOnly: true });
      return Boolean(threadId);
    },
    [sendToNativeTui, startCodexTurn]
  );

  const sendSideChatPrompt = useCallback(
    async (tabId: string, text: string) => {
      const commandText = text;
      const titleText = commandText.trim();
      if (!titleText || sideChatInFlightRef.current.has(tabId)) {
        return;
      }
      const tab = sideChatTabs.find((entry: SideChatTab) => entry.id === tabId);
      if (!tab || tab.sending) {
        return;
      }
      // 页签权限覆盖优先（与权限按钮一致）；危险绕过门禁按生效权限判断，不能只看主界面权限。
      const sidePermission = tab.permissionOverride ?? permission;
      if (sidePermission === "dangerBypass" && !dangerBypassPermissionConfirmed) {
        setDangerDialogIntent({ source: "permission", nextPermission: "dangerBypass" });
        setDangerDialogAcknowledged(false);
        return;
      }
      const localMessage = {
        id: `sidechat-message-${Date.now()}-${Math.random().toString(36).slice(2)}`,
        text: commandText
      };
      sideChatInFlightRef.current.add(tabId);
      setSideChatError(null);
    setSideChatTabs((current: SideChatTab[]) =>
        current.map((entry: SideChatTab) =>
          entry.id === tabId
            ? {
                ...entry,
                title: entry.userMessages.length === 0 ? sideChatTitle(titleText, current.filter((candidate: SideChatTab) => candidate.id !== entry.id).length + 1) : entry.title,
                draft: "",
                sending: true,
                userMessages: [...entry.userMessages, localMessage]
              }
            : entry
        )
      );
      try {
        let threadId = tab.threadId;
        const originalThreadId = threadId;
        const tabBackend = tab.cliBackendOverride as CliBackend | null | undefined;
        const previousBackend = threadId ? selectionForThread(threadId).cliBackend : null;
        // 往返找回：该后端先前在本对话用过的 threadId（Codex adopt 后切回原后端凭此回原线程）。
        const mappedThreadId = threadId && tabBackend ? tab.backendThreadIds?.[tabBackend] : undefined;
        if (mappedThreadId && mappedThreadId !== threadId) threadId = mappedThreadId;
        let turnCwd = cwdForThread(threadId);
        const existingSideThread = threadId
          ? state.threads.find((entry: ClientState["threads"][number]) => entry.id === threadId)
            ?? allHistoryThreadsRef.current.find((entry: ThreadEntry) => entry.id === threadId)
          : undefined;
        const sideWorkspace = resolveThreadWorkspace(existingSideThread, {
          workspaceMode,
          sshCommand,
          localCwd: localWorkspaceDefaultPath,
          sshCwd: turnCwd
        });
        const sideAdditionalRoots = sideWorkspace.workspaceMode === "local"
          ? normalizeWorkspaceRoots(sideWorkspace.cwd, existingSideThread ? sideWorkspace.additionalRoots : additionalRoots)
          : [];
        // SideChat is the command center (mini agent): fresh tabs follow the
        // main new-conversation selection (relay/group/model), existing
        // threads keep their persisted selection. No dedicated default model.
        const baseSideSelection = threadId ? selectionForThread(threadId) : selectionForThread(null);
        // Per-tab picker override encodes provider/group/model (legacy plain
        // model names keep the base provider/group).
        const parsedOverride = parseSideChatModelOverride(tab.modelOverride);
        const sideThreadSelection = parsedOverride
          ? {
              ...baseSideSelection,
              ...(parsedOverride.providerId ? { providerId: parsedOverride.providerId } : {}),
              ...(parsedOverride.groupId ? { groupId: parsedOverride.groupId } : {}),
              model: parsedOverride.model,
            }
          : baseSideSelection;
        // 指挥中心换脑：页签后端选择优先（同一对话原地切换，不新建对话）；未选时新页签默认 mini，
        // 存量线程走既有有效后端解析。主 composer 的后端选择不覆盖页签显式选择。
        const sideRequestedProviderId = sideThreadSelection.providerId ?? activeProviderId;
        const sideResolvedProviderId = resolveProviderSelectionId(state.providers, sideRequestedProviderId, codexConfig?.modelProvider);
        const sideEffectiveCliBackend = (tabBackend ?? (!threadId
          ? "mini"
          : resolveEffectiveTurnCliBackend({
          currentBackend: runtimeSelection.cliBackend,
          threadBackend: sideThreadSelection.cliBackend,
          resolvedProviderId: sideResolvedProviderId,
          fallback: sideThreadSelection.cliBackend ?? runtimeSelection.cliBackend ?? DEFAULT_CLI_BACKEND,
          includeMini: true,
        }))) as CliBackend;
        const backendSwitching = Boolean(originalThreadId) && tabBackend != null && previousBackend !== null && tabBackend !== previousBackend;
        // Codex 原生 id 例外：存量非 Codex 线程切入 Codex 且无映射记录时，按新建原生线程采纳（页签映射保持同一对话窗）。
        const needsCodexAdopt = backendSwitching && sideEffectiveCliBackend === "codex" && previousBackend !== "codex" && !mappedThreadId;
        // 换脑交接已在切换下拉时落板（见运行时 onTabCliBackendChange）；这里只取 digest 注入首回合。
        let effectiveCommandText = commandText;
        if (backendSwitching && state.token) {
          try {
            const digestParams = new URLSearchParams({ threadId: originalThreadId ?? "" });
            let handoffOnly = false;
            try { handoffOnly = window.localStorage.getItem("cxu.sidechat.boardHandoffOnly") === "1"; } catch { /* ignore */ }
            if (handoffOnly) digestParams.set("kinds", "handoff");
            const statusResponse = await fetch(`/api/codex/orchestration/status?${digestParams.toString()}`, { headers: { "x-codex-ui-token": state.token } }).catch(() => null);
            const statusBody = statusResponse?.ok ? await statusResponse.json().catch(() => null) as { data?: { boardDigest?: string } } | null : null;
            const digest = statusBody?.data?.boardDigest ?? "";
            if (digest) effectiveCommandText = `${digest}\n\n---\n${commandText}`;
          } catch { /* 看板不可用时按原提示发送 */ }
        }

        let effectiveProviderId = sideResolvedProviderId;
        if (sideEffectiveCliBackend === "agy" && !effectiveProviderId) {
          effectiveProviderId = (activeProviderId && activeProviderId !== "agy-official" && state.providers.some((p: ProviderConfig) => p.id === activeProviderId))
            ? activeProviderId
            : "agy-official";
        }
        const isOfficialAgy = sideEffectiveCliBackend === "agy" && effectiveProviderId === "agy-official";
        const effectiveModel = isOfficialAgy
          ? (sideThreadSelection.model && AGY_OFFICIAL_MODELS.some((m: ModelEntry & { model: string; id: string; displayName: string }) => m.model === sideThreadSelection.model) ? sideThreadSelection.model : "gemini-4-neon")
          : resolveSelectedModel(state.providers, effectiveProviderId, sideThreadSelection.model || selectedModel, sideThreadSelection.groupId ?? activeGroupId);
        const effectiveModelProvider = resolveSelectedModelProvider(state.providers, effectiveProviderId, codexConfig?.modelProvider);
        const effectiveGroupId = isOfficialAgy
          ? null
          : resolveTextRuntimeGroupId(state.providers, effectiveProviderId, sideThreadSelection.groupId ?? activeGroupId, effectiveModel);
        let permissionOverrides = permissionToTurnOverrides(sidePermission, turnCwd, sideAdditionalRoots);
        // 思考强度：与界面同一解析口径（覆盖值按当前模型支持档位校验回落），避免显示与发送不一致。
        const sideEffortGroup = state.providers.find((entry) => entry.id === effectiveProviderId)?.groups?.find((entry) => entry.id === effectiveGroupId);
        const sideEffortProvider = state.providers.find((entry) => entry.id === effectiveProviderId);
        const sideEffort = effectiveModel ? resolveSideChatReasoningEffort({
          override: tab.reasoningOverride,
          persisted: threadId ? baseSideSelection.reasoningEffort : null,
          options: reasoningOptionsForModel({
            model: effectiveModel,
            group: sideEffortGroup,
            cliBackend: ["grok", "kiro", "agy", "command-code", "auggie"].includes(sideEffectiveCliBackend) ? sideEffectiveCliBackend : undefined,
            relay: Boolean(effectiveProviderId && !effectiveProviderId.endsWith("-official") && sideEffortProvider?.kind !== "chatgpt"),
          }),
        }) : (tab.reasoningOverride?.trim() || "high");
        if (!threadId || needsCodexAdopt) {
          if (effectiveProviderId && sideEffectiveCliBackend === "codex" && effectiveProviderId !== "agy-official" && effectiveProviderId !== "grok-official" && effectiveProviderId !== "pi-relay" && effectiveProviderId !== "opencode-local") {
            const sideActivationKey = `${effectiveProviderId}:${effectiveGroupId ?? ""}:${effectiveModel || ""}`;
            if (activatedProviderSelectionRef.current !== sideActivationKey) {
              await client.activateProvider(effectiveProviderId, effectiveModel || undefined, effectiveGroupId ?? undefined);
              activatedProviderSelectionRef.current = sideActivationKey;
            }
          }
          const startParams: Record<string, JsonValue> = {
            cwd: turnCwd,
            sandbox: permissionOverrides.sandbox,
            approvalPolicy: permissionOverrides.approvalPolicy,
            sessionStartSource: "startup",
            historyMode: "legacy",
            cliBackend: sideEffectiveCliBackend
          };
          // Pure-conversation side chat (duck route): no agent tools, no
          // developer instructions, no thread config — plain dialogue only.
          // Route-matched (not just fresh tabs) so existing duck threads
          // stay pure too.
          const sidePureChat = sideThreadSelection.providerId === SIDE_CHAT_DUCK_PROVIDER_ID
            && sideThreadSelection.groupId === SIDE_CHAT_DUCK_GROUP_ID;
          if (sidePureChat) {
            startParams.pureChat = true;
          } else if (runtimeSelection.vmEnabled) {
            startParams.dynamicTools = dynamicToolsWithControlPlane([saVmDynamicToolSpec(runtimeSelection.vmPolicy), scheduleTaskDynamicToolSpec()]);
            startParams.developerInstructions = `${saVmDeveloperInstructions(runtimeSelection.vmPolicy, sideEffectiveCliBackend)}\n\n${SCHEDULE_TASK_INSTRUCTIONS}\n\n${CONTROL_PLANE_INSTRUCTIONS}`;
          } else if (hasEnhanceToolsEnabled(runtimeSelection.vmPolicy?.tools)) {
            startParams.dynamicTools = dynamicToolsWithControlPlane([enhanceDynamicToolSpec(runtimeSelection.vmPolicy), scheduleTaskDynamicToolSpec()]);
            startParams.developerInstructions = `${enhanceDeveloperInstructions(runtimeSelection.vmPolicy)}\n\n${SCHEDULE_TASK_INSTRUCTIONS}\n\n${CONTROL_PLANE_INSTRUCTIONS}`;
          } else {
            startParams.dynamicTools = dynamicToolsWithControlPlane([scheduleTaskDynamicToolSpec()]);
            startParams.developerInstructions = `${SCHEDULE_TASK_INSTRUCTIONS}\n\n${CONTROL_PLANE_INSTRUCTIONS}`;
          }
          const threadConfig = buildSaVmThreadConfig(buildAgentThreadConfig(runtimeSelection.agents), runtimeSelection.vmEnabled);
          if (threadConfig && !sidePureChat) startParams.config = threadConfig;
          addWorkspaceRpcMetadata(startParams, workspaceMode, sshCommand, turnCwd, effectiveProviderId, effectiveGroupId, additionalRoots);
          if (effectiveModel) {
            startParams.model = effectiveModel;
          }
          if (effectiveModelProvider) {
            startParams.modelProvider = effectiveModelProvider;
          }
          if (effectiveProviderId) {
            startParams.providerId = effectiveProviderId;
          }
          if (isOfficialAgy) {
            startParams.groupId = null;
          } else if (effectiveGroupId) {
            startParams.groupId = effectiveGroupId;
          }
          const threadResult = await client.rpc("thread/start", startParams);
          const thread = asRecord(asRecord(threadResult).thread);
          threadId = typeof thread.id === "string" ? thread.id : null;
          if (!threadId) {
            throw new Error("Codex did not return a sidechat thread id");
          }
          const nextThreadId = threadId;
          setSideChatTabs((current: SideChatTab[]) => current.map((entry: SideChatTab) => (entry.id === tabId ? { ...entry, threadId: nextThreadId, backendThreadIds: { ...entry.backendThreadIds, [sideEffectiveCliBackend]: nextThreadId } } : entry)));
        } else {
          turnCwd = cwdForThread(threadId);
          permissionOverrides = permissionToTurnOverrides(sidePermission, turnCwd, sideAdditionalRoots);
        }
        const turnParams: Record<string, JsonValue> = {
          threadId,
          input: composerInputToUserInput(effectiveCommandText, tab.attachments ?? [], [], { preserveText: true }),
          cwd: turnCwd,
          sandboxPolicy: permissionOverrides.sandboxPolicy,
          approvalPolicy: permissionOverrides.approvalPolicy,
          effort: sideEffort,
          cliBackend: sideEffectiveCliBackend,
          ...(effectiveProviderId ? { providerId: effectiveProviderId } : {}),
          ...(isOfficialAgy ? { groupId: null } : effectiveGroupId ? { groupId: effectiveGroupId } : {})
        };
        // Duck.ai-style server-side web search (relayed end-to-end to the
        // embedded channel when set). Duck route only — other backends
        // would receive an unknown param.
        if (shouldSendSideChatWebSearch(tab.webSearch, sideThreadSelection)) {
          turnParams.web_search = true;
        }
        // Pure-conversation side chat travels on the turn too (miniBridge
        // gates tools/MCP/skills/memory off it).
        if (sideThreadSelection.providerId === SIDE_CHAT_DUCK_PROVIDER_ID
          && sideThreadSelection.groupId === SIDE_CHAT_DUCK_GROUP_ID) {
          turnParams.pureChat = true;
        }
        addWorkspaceRpcMetadata(turnParams, sideWorkspace.workspaceMode, sideWorkspace.sshCommand, turnCwd, effectiveProviderId, effectiveGroupId, sideAdditionalRoots);
        if (effectiveModel) {
          turnParams.model = effectiveModel;
        }
        await persistThreadRuntimeSelection({
          threadId,
          providerId: effectiveProviderId,
          groupId: effectiveGroupId,
          model: effectiveModel,
          reasoningEffort: sideEffort,
          freeAutoCompactEnabled: runtimeSelection.freeAutoCompactEnabled,
          freeAutoCompactThreshold: runtimeSelection.freeAutoCompactThreshold,
          freeAutoCompactModel: runtimeSelection.freeAutoCompactModel,
          freeAutoCompactProviderId: runtimeSelection.freeAutoCompactProviderId,
          freeAutoCompactGroupId: runtimeSelection.freeAutoCompactGroupId,
          permission: sidePermission,
          agents: runtimeSelection.agents,
          cwd: turnCwd,
          additionalRoots: sideAdditionalRoots,
          cliBackend: sideEffectiveCliBackend,
           fastModeEnabled: runtimeSelection.fastModeEnabled,
           planModeEnabled: runtimeSelection.planModeEnabled,
           vmEnabled: runtimeSelection.vmEnabled,
           vmPolicy: runtimeSelection.vmPolicy
        });
        await client.rpc("turn/start", turnParams);
        if (sidePermission === "dangerBypass") {
          await loadAuditEvents();
        }
        setSideChatTabs((current: SideChatTab[]) => current.map((entry: SideChatTab) => (entry.id === tabId ? { ...entry, threadId, sending: false, attachments: [], backendThreadIds: { ...entry.backendThreadIds, [sideEffectiveCliBackend]: threadId } } : entry)));
      } catch (error) {
        setSideChatError(formatErrorText(error));
        setSideChatTabs((current: SideChatTab[]) =>
          current.map((entry: SideChatTab) =>
            entry.id === tabId
              ? { ...entry, draft: commandText, sending: false, userMessages: entry.userMessages.filter((message: { id: string; text: string }) => message.id !== localMessage.id) }
              : entry
          )
        );
      } finally {
        sideChatInFlightRef.current.delete(tabId);
      }
    },
    [
      activeProviderId,
      activeGroupId,
      client,
      codexConfig?.modelProvider,
      cwdForThread,
      dangerBypassPermissionConfirmed,
      isAgyBackend,
      isClaudeBackend,
      isGrokBackend,
      isOpencodeBackend,
      isPiBackend,
      loadAuditEvents,
      permission,
      persistThreadRuntimeSelection,
      reasoningEffort,
      runtimeSelection.agents,
      runtimeSelection.cliBackend,
      runtimeSelection.fastModeEnabled,
      runtimeSelection.groupId,
      runtimeSelection.model,
      runtimeSelection.planModeEnabled,
      runtimeSelection.providerId,
      runtimeSelection.vmEnabled,
      runtimeSelection.vmPolicy,
      selectedModel,
      selectionForThread,
      sideChatTabs,
      sshCommand,
      state.providers,
      state.threads,
      state.token,
      workspaceMode
    ]
  );
  // 与网页版停止按钮一致：中断页签当前线程的运行中回合，并乐观合并为已中断状态。
  const stopSideChatPrompt = useCallback(async (tabId: string) => {
    const tab = sideChatTabs.find((entry: SideChatTab) => entry.id === tabId);
    if (!tab) return;
    const threadIds = [...new Set([tab.threadId, ...Object.values(tab.backendThreadIds ?? {})].filter((entry): entry is string => Boolean(entry)))];
    for (const threadId of threadIds) {
      const running = latestActionableRunningTurn(topicTranscriptStore.getThreadTurns(threadId), threadId);
      if (!running) continue;
      suppressThreadAutoNudge(threadId);
      try {
        const backend = selectionForThread(threadId).cliBackend ?? tab.cliBackendOverride ?? undefined;
        await interruptTurnGateRef.current.run(threadId, running.id, () => interruptTurnWithRetry({
          rpc: (method: string, params: JsonValue | undefined, options: { timeoutMs?: number | null } | undefined) => client.rpc(method, params, options),
          threadId,
          turnId: running.id,
          cliBackend: backend,
        }));
        const interruptedTurn = {
          ...running,
          status: "interrupted",
          completedAt: Math.floor(Date.now() / 1000)
        };
        transcriptRuntime.mergeTurn(interruptedTurn);
        dispatch({ type: "threadTurnMerged", turn: interruptedTurn });
      } catch (error) {
        dispatch({ type: "error", message: errorMessage("Stop turn", error) });
      }
    }
  }, [client, dispatch, selectionForThread, sideChatTabs, suppressThreadAutoNudge, topicTranscriptStore, transcriptRuntime]);

  return {
    handleComposerSlashCommand,
    sendPrompt,
    steerPrompt,
    sendSideChatPrompt,
    stopSideChatPrompt,
  };
}
