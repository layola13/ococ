import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type Dispatch, type ReactNode, type SetStateAction } from "react";
import { CenterPanelView } from "../../shell/CenterPanelView";
import { ComposerDockView } from "../../shell/ComposerDockView";
import { DisplayModeToggle } from "../../components/DisplayModeToggle";
import { isTuiDisplayBackend } from "../runtime/threadDisplayMode";
import { RightWorkspacePanelView } from "../../shell/RightWorkspacePanelView";
import { SideChatPanelView } from "../../shell/SideChatPanelView";
import { WorkspaceLayoutView, WorkspaceNodeView } from "../../shell/WorkspaceNodeView";
import { type ThreadEntry, setRemoteThreadForeground } from "../../state/codexClient";
import { type WorkspaceLayoutNode } from "../../taskTabs";
import { saveWorkspaceVmPolicy } from "../../utils/recentWorkspaces";
import { catalogForOpenedThreads, displayThreadTitle, filterThreadsByDateRange, mergeThreadLists } from "../threads/threadCatalog";
import { cliPlugin, cliPluginId } from "../cli/cliPlugins";
import { reconcileOpenedTaskTabOrder } from "../../taskTabs";
import { DISCORD_INVITE_URL, OFFICIAL_WEBSITE_URL } from "./appConstants";
import { formatErrorText } from "./appUtils";
import { effectiveThreadDisplayMode, shouldHideComposerForTuiPanes } from "../runtime/threadDisplayMode";
import { runtimeSelectionFallbackForThread } from "../runtime/useThreadRuntimeSelections";
import { formatAttachmentsForTui, getThreadTuiSession, setHistoryTuiResume, unregisterThreadTuiSession } from "../../threadTuiRegistry";
import type { ThreadDisplayMode } from "@codex-ui/shared";
import { useCommandCenterGroup } from "../sidechat/useCommandCenterGroup";

import { useSplitReconcileEffects, useTaskTabsSplit } from "./useTaskTabsSplit";
import { ComposerBackgroundControl } from "../../shell/ComposerChromeActions";
import type { ThreadCatalog } from "../threads/threadCatalog";
import type { ComposerWorkingStatus } from "../../composer/Composer";
import type { AppProps } from "./appConstants";
import type { appReducer } from "../../app/appReducer";
import type { ClientState, CodexSocketClient } from "../../state/codexClient";
import type { useAccessRuntime } from "./useAccessRuntime";
import type { useTaskTabsRuntime } from "./useTaskTabsRuntime";
import type { useThreadWorkspaceRuntime } from "./useThreadWorkspaceRuntime";
import type { useSelectionRuntime } from "./useSelectionRuntime";
import type { useGoalRuntime } from "./useGoalRuntime";
import type { useComposerRuntime } from "./useComposerRuntime";
import type { useSettingsRuntime } from "./useSettingsRuntime";

export function useWorkbenchRuntime(input: {
  state: ClientState;
  dispatch: Dispatch<Parameters<typeof appReducer>[1]>;
  themeMode: AppProps["themeMode"];
  customThemePlugins: AppProps["customThemePlugins"];
  onThemeModeChange: AppProps["onThemeModeChange"];
  onCustomThemePluginsChange: AppProps["onCustomThemePluginsChange"];
  detachedThreadId: string | null;
  renderConversation: (threadId: string | null, focused: boolean) => ReactNode;
  renderSplitPane: (threadId: string, side: "left" | "right", paneId?: string) => ReactNode;
  activeConversationReadOnly: boolean;
  activeProviderLabel: string;
  composerAgentsAction: ReactNode;
  composerCliBackendAction: ReactNode;
  composerFreeSavingsAction: ReactNode;
  runtimeControlSet: ReactNode;
  composerConnected: boolean;
  composerWorkingStatus: ComposerWorkingStatus | null;
  connectionNotice: string;
  conversationStatus: string;
  conversationStatusLabel: string;
  conversationWorking: boolean;
  imageChannels: import("../../shell/ComposerDockView").ComposerDockViewProps["imageChannels"];
  modeState: import("../../shell/ComposerDockView").ComposerDockViewProps["modeState"];
  newChatSetupDialogOpen: boolean;
  reactivateThreadSubscription: () => void;
  workspaceSetupBusy: boolean;
  focusSplitThread: (threadId: string) => void;
  access: ReturnType<typeof useAccessRuntime>;
  taskTabs: ReturnType<typeof useTaskTabsRuntime>;
  threadWorkspace: ReturnType<typeof useThreadWorkspaceRuntime>;
  selection: ReturnType<typeof useSelectionRuntime>;
  goals: ReturnType<typeof useGoalRuntime>;
  composer: ReturnType<typeof useComposerRuntime>;
  settings: ReturnType<typeof useSettingsRuntime>;
}) {
  const { state, dispatch, themeMode, customThemePlugins, onThemeModeChange, onCustomThemePluginsChange, detachedThreadId } = input;
  const {
    renderConversation, renderSplitPane, activeConversationReadOnly, activeProviderLabel,
    composerAgentsAction, composerCliBackendAction,
    composerFreeSavingsAction, runtimeControlSet, composerConnected, composerWorkingStatus,
    connectionNotice, conversationStatus, conversationStatusLabel, conversationWorking, imageChannels,
    modeState, newChatSetupDialogOpen, reactivateThreadSubscription,
    workspaceSetupBusy, focusSplitThread,
  } = input;
  const {
    connectionStatus,
    dangerDialogIntent,
    workspaceMode,
    setWorkspaceMode,
    cwd,
    setCwd,
    additionalRoots,
    setAdditionalRoots,
    setWorkspaceFilePath,
    workspaceSelectionPending,
    setWorkspaceSelectionPending,
    sshCommand,
    setSshCommand,
    sshCwd,
    setSshCwd,
    planImplementationPrompt,
    setSlashNotice,
    threadTokenUsage,
    usageStore,
    historyDateRange,
    setThreadHistoryPages,
    allHistoryThreadsRef,
    threadHistoryPagesRef,
  } = input.access;
  const {
    closedTaskTabIds,
    setClosedTaskTabIds,
    taskTabOrder,
    setTaskTabOrder,
    pendingPaneSplit,
    setPendingPaneSplit,
    setSplitViewMenuAnchor,
    setSplitViewMenuPosition,
    splitViewSearch,
    setSplitViewSearch,
    splitViewBaseThreadId,
    setSplitViewBaseThreadId,
    splitView,
    setSplitView,
    workspaceLayout,
    setWorkspaceLayout,
    detachedTaskIds,
    setDetachedTaskIds,
    splitMutationEpochRef,
    setRemoteLifecycleOverrides,
    remoteLifecyclePendingIds,
    setRemoteLifecyclePendingIds,
    setOpenWithMenuPosition,
    openWithTarget,
    setOpenWithTarget,
    windowsWorkspaceHost,
    immersiveView,
    immersiveComposerCompact,
    setImmersiveComposerCompact,
    setImmersiveComposerHintOpen,
    immersiveComposerDockRef,
    resetImmersiveComposerOffset,
    beginImmersiveComposerDrag,
    moveImmersiveComposer,
    endImmersiveComposerDrag,
    chatTypography,
    rightWorkspaceTab,
    setRightWorkspaceTab,
    setRightWorkspaceVisible,
    docPreviewPath,
    setDocPreviewPath,
    codexCliEnabled,
    claudeCliEnabled,
    codebuddyCliEnabled,
    agyCliEnabled,
    auggieCliEnabled,
    clineCliEnabled,
    commandCodeCliEnabled,
    grokCliEnabled,
    museCliEnabled,
    piCliEnabled,
    opencodeCliEnabled,
    opencodeV2CliEnabled,
    kiloCliEnabled,
    kiroCliEnabled,
    copilotCliEnabled,
    externalCliWebModeEnabled,
    setRuntimeConfigAnchor,

    pendingMention,
    setPendingMention,
    composerSuggestion,
    setComposerSuggestion,
    setWelcomeDismissed,
    remoteLifecycleOverrides,
    remoteBackgroundStarting,
  } = input.taskTabs;
  const {
    fileTabs,
    openFile,
    activeThreadIdRef,
    webPreview,
    closeWebPreview,
    topicTranscriptStore,
  } = input.threadWorkspace;
  const {
    runtimeSelection,
    imageRuntimeSelection,
    selectionForThread,
    historySelectionForThread,
    updateRuntimeSelection,
    updateNewConversationRuntimeSelection,
    setSelectedModel,
    updateImageRuntimeSelection,
    loadPersistedThreadRuntimeSelection,
    persistThreadRuntimeSelection,
    vmEnabled,
    selectedModel,
    handleNewConversationCliBackend,
    handleNewConversationDisplayMode,
    planModeEnabled,
    permission,
    dangerBypassPermissionConfirmed,
    freebuffFallbackSuggestion,
    setFreebuffFallbackSuggestion,
    refreshFreebuffSession,
    desktopLayout,
    isMobile,
    t,
    allowedPermissions,
  } = input.selection;
  const {
    client,
    goalResumePrompt,
    goalResumeSubmitting,
    confirmGoalResume,
    pauseGoalResume,
    cwdForThread,
    activeWorkspaceCwd,
    sideChatTabs,
    setSideChatTabs,
    activeSideChatId,
    setActiveSideChatId,
    sideChatError,
    addSideChatTab,
    closeSideChatTab,
    changeSideChatDraft,
    changeSideChatModel,
    changeSideChatReasoning,
    changeSideChatPermission,
    toggleSideChatWebSearch,
    removeSideChatAttachment,
    attachSideChatFiles,
    createSideChatImage,
    activeWorkspaceMode,
    activeWorkspaceSshCommand,
    activeWorkspaceAdditionalRoots,
    activeWorkspaceSshCwd,
    changeOpenFileContent,
    activeWorkspaceDirectories,
    terminalSessions,
    ptyTerminals,
    ptyFocusTerminalId,
    setPtyFocusTerminalId,
    createPtyTerminal,
    runTerminalCommand,
    writeTerminalInput,
    terminateTerminal,
    resizeTerminal,
    writePtyTerminal,
    killPtyTerminal,
    forgetPtyTerminal,
    resizePtyTerminal,
    loadPtyTail,
    loadPtyMouseMode,
    composerModels,
  } = input.goals;
  const {
    stayInPlanMode,
    implementApprovedPlan,
    sendPrompt,
    steerPrompt,
    sendSideChatPrompt,
    stopSideChatPrompt,
    interruptTurn,
    configuredContextWindow,
    displayedContextModel,
    displayedContextGroup,
    displayedThreadContextWindow,
    activeComposerThreadUsage,
    composerGitBranch,
    composerGitDirtyCount,
    readActiveWorkspaceDirectory,
    workspaceGitRpc,
    readActiveWorkspaceFile,
    saveActiveWorkspaceFile,
    workspaceFileMutations,
    closeRightWorkspace,
    reviewWaterfallFileChanges,
    openWorkspacePicker,
    windowsDesktop,
    activeThemePlugin,
    composerBackgroundImage,
    themeTuning,
    petImage,
    showThemePet,
    activeRunningTurn,
    stopActiveTurn,
    runningThreadIds,
    startRemoteBackgroundConversation,
  } = input.composer;
  const {
    openSettings,
    handleRelayShareText,
    loadTooling,
    loadThreadIntoCache,
    handleSelectRecentWorkspace,
    openExistingThread,
    persistWorkspaceForActiveThread,
    requestPermissionChange,
    confirmWorkspaceSelection,
    selectTaskTab,
  } = input.settings;
  const commandCenterGroup = useCommandCenterGroup({ token: state.token });
  // 与服务端一致：无 auth 本地模式 user 为 null，按管理员上下文渲染管理控件。
  const currentUserIsAdmin = !input.access.authSession?.user || input.access.authSession.user.role === "admin";

  const renderWorkspaceNode = (node: WorkspaceLayoutNode): ReactNode => (
    <WorkspaceNodeView node={node} workspaceLayout={workspaceLayout} renderSplitPane={renderSplitPane} />
  );

  const renderWorkspaceLayout = () => (
    <WorkspaceLayoutView workspaceLayout={workspaceLayout} renderSplitPane={renderSplitPane} />
  );


  const renderComposerDock = (official: boolean = false) => (
    <ComposerDockView
      composerBackendName={cliPlugin(runtimeSelection.cliBackend).label}
      official={official}
      showThemePet={showThemePet}
      petImage={petImage}
      themeTuning={themeTuning}
      immersiveComposerDockRef={immersiveComposerDockRef}
      immersiveView={immersiveView}
      isMobile={isMobile}
      beginImmersiveComposerDrag={beginImmersiveComposerDrag}
      reactivateThreadSubscription={reactivateThreadSubscription}
      moveImmersiveComposer={moveImmersiveComposer}
      endImmersiveComposerDrag={endImmersiveComposerDrag}
      immersiveComposerCompact={immersiveComposerCompact}
      freebuffFallbackSuggestion={freebuffFallbackSuggestion}
      setFreebuffFallbackSuggestion={setFreebuffFallbackSuggestion}
      state={state}
      activeThreadIdRef={activeThreadIdRef}
      setSelectedModel={setSelectedModel}
      updateNewConversationRuntimeSelection={updateNewConversationRuntimeSelection}
      refreshFreebuffSession={refreshFreebuffSession}
      setSlashNotice={setSlashNotice}
      activeWorkspaceCwd={activeWorkspaceCwd}
      activeProviderLabel={activeProviderLabel}
      selectedModel={selectedModel}
      setRuntimeConfigAnchor={setRuntimeConfigAnchor}
      activeConversationReadOnly={activeConversationReadOnly}
      t={t}
      openWorkspacePicker={openWorkspacePicker}
      activeWorkspaceAdditionalRoots={activeWorkspaceAdditionalRoots}
      additionalRoots={additionalRoots}
      setAdditionalRoots={setAdditionalRoots}
      persistWorkspaceForActiveThread={persistWorkspaceForActiveThread}
      permission={permission}
      composerConnected={composerConnected}
      connectionStatus={connectionStatus}
      connectionNotice={connectionNotice}
      pendingMention={pendingMention}
      composerSuggestion={composerSuggestion}
      activeThemePlugin={activeThemePlugin}
      composerBackgroundImage={composerBackgroundImage}
      modeState={modeState}
      dangerBypassPermissionConfirmed={dangerBypassPermissionConfirmed}
      conversationWorking={conversationWorking}
      composerWorkingStatus={composerWorkingStatus}
      conversationStatus={conversationStatus}
      conversationStatusLabel={conversationStatusLabel}
      composerBackgroundControl={composerBackgroundControl}
      desktopLayout={desktopLayout}
      runtimeControlSet={runtimeControlSet}
      displayModeToggle={externalCliWebModeEnabled ? (
        <DisplayModeToggle
          value={runtimeSelection.displayMode}
          onChange={handleNewConversationDisplayMode}
          tuiDisabled={!isTuiDisplayBackend(runtimeSelection.cliBackend) || workspaceMode === "ssh"}
          terminalDisabled={workspaceMode === "ssh"}
          t={t}
        />
      ) : undefined}
      setImmersiveComposerCompact={setImmersiveComposerCompact}
      resetImmersiveComposerOffset={resetImmersiveComposerOffset}
      setImmersiveComposerHintOpen={setImmersiveComposerHintOpen}
      imageChannels={imageChannels}
      imageRuntimeSelection={imageRuntimeSelection}
      updateImageRuntimeSelection={updateImageRuntimeSelection}
      activeComposerThreadUsage={activeComposerThreadUsage}
      threadTokenUsage={threadTokenUsage}
      displayedThreadContextWindow={displayedThreadContextWindow}
      configuredContextWindow={configuredContextWindow}
      displayedContextGroup={displayedContextGroup}
      displayedContextModel={displayedContextModel}
      composerCliBackendAction={composerCliBackendAction}
      composerFreeSavingsAction={composerFreeSavingsAction}
      composerAgentsAction={composerAgentsAction}
      composerGitBranch={composerGitBranch}
      composerGitDirtyCount={composerGitDirtyCount}
      reviewWaterfallFileChanges={reviewWaterfallFileChanges}
      vmEnabled={vmEnabled}
      runtimeSelection={runtimeSelection}
      updateRuntimeSelection={updateRuntimeSelection}
      selectionForThread={selectionForThread}
      persistThreadRuntimeSelection={persistThreadRuntimeSelection}
      saveWorkspaceVmPolicy={saveWorkspaceVmPolicy}
      loadTooling={loadTooling}
      allowedPermissions={allowedPermissions}
      requestPermissionChange={requestPermissionChange}
      activeRunningTurn={activeRunningTurn}
      stopActiveTurn={stopActiveTurn}
      handleRelayShareText={handleRelayShareText}
      mainThreads={mainThreads}
      openSettings={openSettings}
      setPendingMention={setPendingMention}
      setWelcomeDismissed={setWelcomeDismissed}
      setComposerSuggestion={setComposerSuggestion}
      planModeEnabled={planModeEnabled}
      sendPrompt={sendPrompt}
      steerPrompt={steerPrompt}
      cwd={cwd}
    />
  );

  const renderCenterPanel = () => (
    <CenterPanelView
      chatTypography={chatTypography}
      immersiveView={immersiveView}
      themeTuning={themeTuning}
      state={state}
      t={t}
      workspaceSelectionPending={workspaceSelectionPending}
      newChatSetupDialogOpen={newChatSetupDialogOpen}
      dangerDialogIntent={dangerDialogIntent}
      windowsWorkspaceHost={windowsWorkspaceHost}
      cwd={cwd}
      setCwd={setCwd}
      workspaceMode={workspaceMode}
      workspaceSetupBusy={workspaceSetupBusy}
      openWorkspacePicker={openWorkspacePicker}
      confirmWorkspaceSelection={confirmWorkspaceSelection}
      runtimeSelection={runtimeSelection}
      externalCliWebModeEnabled={externalCliWebModeEnabled}
      handleNewConversationCliBackend={handleNewConversationCliBackend}
      handleNewConversationDisplayMode={handleNewConversationDisplayMode}
      codexCliEnabled={codexCliEnabled}
      claudeCliEnabled={claudeCliEnabled}
      codebuddyCliEnabled={codebuddyCliEnabled}
      agyCliEnabled={agyCliEnabled}
      auggieCliEnabled={auggieCliEnabled}
      clineCliEnabled={clineCliEnabled}
      commandCodeCliEnabled={commandCodeCliEnabled}
      grokCliEnabled={grokCliEnabled}
      museCliEnabled={museCliEnabled}
      piCliEnabled={piCliEnabled}
      opencodeCliEnabled={opencodeCliEnabled}
      opencodeV2CliEnabled={opencodeV2CliEnabled}
      kiloCliEnabled={kiloCliEnabled}
      kiroCliEnabled={kiroCliEnabled}
      copilotCliEnabled={copilotCliEnabled}

      handleSelectRecentWorkspace={handleSelectRecentWorkspace}
      workspaceLayout={workspaceLayout}
      desktopLayout={desktopLayout}
      renderWorkspaceLayout={renderWorkspaceLayout}
      renderConversation={renderConversation}
      conversationIsTui={(() => {
        const tuiFor = (threadId: string | null | undefined) => {
          const entry = threadId ? state.threads.find((item: ThreadEntry) => item.id === threadId) : undefined;
          const paneSelection = selectionForThread(threadId ?? null);
          const effective = effectiveThreadDisplayMode({
            displayMode: paneSelection.displayMode,
            cliBackend: paneSelection.cliBackend,
            workspaceMode: entry?.workspaceMode ?? workspaceMode,
            externalCliWebModeEnabled
          });
          // Plain-shell terminal panes own the keyboard just like TUIs.
          return effective === "tui" || effective === "terminal";
        };
        // Split view: there is only ONE composer dock for all panes, so it is
        // hidden once every visible pane is a TUI container. A mixed setup keeps
        // it for the web pane.
        if (workspaceLayout && desktopLayout) return shouldHideComposerForTuiPanes(workspaceLayout.panes.map((pane) => pane.threadId), tuiFor);
        return shouldHideComposerForTuiPanes([state.activeThreadId], tuiFor);
      })()}
      planImplementationPrompt={planImplementationPrompt}
      stayInPlanMode={stayInPlanMode}
      implementApprovedPlan={implementApprovedPlan}
      goalResumePrompt={goalResumePrompt}
      goalResumeSubmitting={goalResumeSubmitting}
      pauseGoalResume={pauseGoalResume}
      confirmGoalResume={confirmGoalResume}
      themeMode={themeMode}
      renderComposerDock={renderComposerDock}
    />
  );

  const renderSideChatPanel = () => {
    return (
    <SideChatPanelView
      sideChatTabs={sideChatTabs}
      activeSideChatId={activeSideChatId}
      selectedModel={selectedModel}
      state={state}
      topicTranscriptStore={topicTranscriptStore}
      composerModels={composerModels}
      permission={permission}
      selectionForThread={selectionForThread}
      sideChatError={sideChatError}
      setActiveSideChatId={setActiveSideChatId}
      addSideChatTab={addSideChatTab}
      closeSideChatTab={closeSideChatTab}
      closeRightWorkspace={closeRightWorkspace}
      changeSideChatDraft={changeSideChatDraft}
      changeSideChatModel={changeSideChatModel}
      changeSideChatReasoning={changeSideChatReasoning}
      changeSideChatPermission={changeSideChatPermission}
      toggleSideChatWebSearch={toggleSideChatWebSearch}
      attachSideChatFiles={attachSideChatFiles}
      removeSideChatAttachment={removeSideChatAttachment}
      createSideChatImage={createSideChatImage}
      t={t}
      sendSideChatPrompt={sendSideChatPrompt}
      stopSideChatPrompt={stopSideChatPrompt}
      settingAssistantToken={state.token}
      onSettingAssistantApplied={() => { if (state.token) void input.composer.composerCore.refreshProviders(state.token, { force: true }).catch(() => undefined); }}
      onSettingAssistantThemeMode={(mode) => onThemeModeChange(mode as Parameters<typeof onThemeModeChange>[0])}
      activeThreadId={state.activeThreadId}
      activeThreadSummary={(() => {
        const activeId = state.activeThreadId;
        if (!activeId) return null;
        const sel = selectionForThread(activeId);
        return `${sel.cliBackend} · ${sel.model || "—"} · ${sel.reasoningEffort || "high"} · ${sel.permission}`;
      })()}
      activeThreadCliBackend={(() => {
        const activeId = state.activeThreadId;
        if (!activeId) return null;
        return selectionForThread(activeId).cliBackend ?? null;
      })()}
      activeThreadDisplayMode={(() => {
        const activeId = state.activeThreadId;
        if (!activeId) return null;
        return selectionForThread(activeId).displayMode ?? null;
      })()}
      activeThreadTurns={(() => {
        const activeId = state.activeThreadId;
        return activeId ? topicTranscriptStore.getThreadTurns(activeId) : [];
      })()}
      railChildPages={(() => {
        const activeId = state.activeThreadId;
        if (!activeId) return [];
        return state.threads
          .filter((thread) => thread.parentThreadId === activeId)
          .slice(0, 16)
          .map((thread) => {
            const sel = selectionForThread(thread.id);
            return {
              threadId: thread.id,
              label: thread.name ?? thread.title ?? thread.agentRole ?? thread.cliBackend ?? thread.id.slice(0, 8),
              cliBackend: thread.cliBackend ?? sel.cliBackend ?? "mini",
              status: thread.status,
              model: sel.model ?? "",
              reasoningEffort: sel.reasoningEffort || "high",
              permission: sel.permission,
              providerId: sel.providerId ?? null,
              groupId: sel.groupId ?? null,
              turns: topicTranscriptStore.getThreadTurns(thread.id),
            };
          });
      })()}
      onStopThread={(threadId, turnId) => void interruptTurn(threadId, turnId).catch(() => undefined)}
      commandCenterGroup={commandCenterGroup}
      openTaskTabs={openTaskTabs}
      currentUserIsAdmin={currentUserIsAdmin}
      onOpenTaskThread={selectTaskTab}
      stopActiveTurn={stopActiveTurn}
      activeThreadSelection={(() => {
        const activeId = state.activeThreadId;
        if (!activeId) return null;
        const sel = selectionForThread(activeId);
        return {
          providerId: sel.providerId ?? null,
          groupId: sel.groupId ?? null,
          model: sel.model ?? "",
          reasoningEffort: sel.reasoningEffort || "high",
          permission: sel.permission,
        };
      })()}
      cliBackendOptions={(() => {
        const enabledMap: Record<string, boolean> = {
          mini: true, freehand: true,
          codex: codexCliEnabled, claude: claudeCliEnabled, codebuddy: codebuddyCliEnabled,
          agy: agyCliEnabled, auggie: auggieCliEnabled, cline: clineCliEnabled,
          "command-code": commandCodeCliEnabled, grok: grokCliEnabled, muse: museCliEnabled,
          pi: piCliEnabled, opencode: opencodeCliEnabled, "opencode-v2": opencodeV2CliEnabled,
          kilo: kiloCliEnabled, kiro: kiroCliEnabled, copilot: copilotCliEnabled,
        };
        return Object.keys(enabledMap).map((value) => ({
          value,
          label: cliPlugin(cliPluginId(value as Parameters<typeof cliPluginId>[0])).label,
          enabled: enabledMap[value] === true,
        }));
      })()}
      onTabCliBackendChange={(tabId, backend) => {
        // 换后端清掉页签推理覆盖：新后端的原生档位可能不支持旧值（与换模型同理，回落默认 high/存量值）。
        setSideChatTabs((current) => current.map((entry) => (entry.id === tabId ? { ...entry, cliBackendOverride: backend, reasoningOverride: null } : entry)));
        // 一切换就留痕：以旧后端为作者写 handoff 条目（不发送也会落板，之后任何接管先看板）。
        const tab = sideChatTabs.find((entry) => entry.id === tabId);
        const previousBackend = tab?.cliBackendOverride ?? (tab?.threadId ? selectionForThread(tab.threadId).cliBackend : null) ?? "mini";
        if (backend && backend !== previousBackend && tab?.threadId && state.token) {
          const lastUser = (tab.userMessages ?? []).slice(-2).map((m) => m.text.trim()).filter(Boolean).join(" / ").slice(0, 300);
          void fetch("/api/codex/orchestration/board", {
            method: "POST",
            headers: { "content-type": "application/json", "x-codex-ui-token": state.token },
            body: JSON.stringify({ threadId: tab.threadId, authorBackend: previousBackend, kind: "handoff", title: `切换到 ${backend}`, body: lastUser })
          }).catch(() => undefined);
        }
      }}
      onInjectActiveThreadContext={() => {
        const activeId = state.activeThreadId;
        if (!activeId) return null;
        const sel = selectionForThread(activeId);
        const turns = topicTranscriptStore.getThreadTurns(activeId);
        const lines: string[] = [`当前对话 ${activeId}（${sel.cliBackend} · ${sel.model || "—"} · effort=${sel.reasoningEffort || "high"} · permission=${sel.permission}）`];
        for (const turn of turns.slice(-4)) {
          for (const item of (turn.items ?? []).slice(-6)) {
            const text = (item as { text?: unknown }).text;
            if (typeof text === "string" && text.trim()) lines.push(`${item.type}: ${text.trim().slice(0, 500)}`);
          }
        }
        return lines.join("\n").slice(0, 3000);
      }}
      onForwardToActiveThread={async (text, attachments, targetThreadId) => {
        try {
          const images = attachments ?? [];
          const activeId = state.activeThreadId;
          if (!activeId) return false;
          // 子代理页定向发送：目标不是激活线程时直接按目标线程起网页回合（无 PTY、不翻转）。
          if (targetThreadId && targetThreadId !== activeId) {
            return await sendPrompt(text, images, [], targetThreadId);
          }
          // 接管直传（含图片/附件）：图片走不了 PTY，但绝不因此把 TUI 对话升 WEB。
          // TUI 有效模式下改为把已落盘附件的绝对路径并入同一条纯文本提示打进 PTY，
          // 原生 CLI 直接读取路径查看，对话保持 TUI 会话不变；WEB 有效模式照常带图发送。
          const activeSelection = selectionForThread(activeId);
          const effectiveMode = effectiveThreadDisplayMode({
            displayMode: activeSelection.displayMode,
            cliBackend: activeSelection.cliBackend,
            workspaceMode,
            externalCliWebModeEnabled,
          });
          if (images.length > 0 && effectiveMode === "tui") {
            return await sendPrompt(formatAttachmentsForTui(text, images), [], []);
          }
          return await sendPrompt(text, images, []);
        } catch {
          return false;
        }
      }}
    />
    );
  };

  const renderRightWorkspacePanel = () => (
    <RightWorkspacePanelView
      t={t}
      docPreviewPath={docPreviewPath}
      sessionToken={state.token}
      rightWorkspaceTab={rightWorkspaceTab}
      setRightWorkspaceTab={setRightWorkspaceTab}
      renderSideChatPanel={renderSideChatPanel}
      activeWorkspaceCwd={activeWorkspaceCwd}
      activeWorkspaceDirectories={activeWorkspaceDirectories}
      openFile={openFile}
      webPreview={webPreview}
      terminalSessions={terminalSessions}
      ptyTerminals={ptyTerminals}
      createPtyTerminal={createPtyTerminal}
      writePtyTerminal={writePtyTerminal}
      killPtyTerminal={killPtyTerminal}
      forgetPtyTerminal={forgetPtyTerminal}
      resizePtyTerminal={resizePtyTerminal}
      loadPtyTail={loadPtyTail}
      ptyFocusTerminalId={ptyFocusTerminalId}
      setPtyFocusTerminalId={setPtyFocusTerminalId}
      closeWebPreview={closeWebPreview}
      closeRightWorkspace={closeRightWorkspace}
      readActiveWorkspaceDirectory={readActiveWorkspaceDirectory}
      readActiveWorkspaceFile={readActiveWorkspaceFile}
      changeOpenFileContent={changeOpenFileContent}
      saveActiveWorkspaceFile={saveActiveWorkspaceFile}
      fileTabs={fileTabs}
      workspaceFileMutations={workspaceFileMutations}
      runTerminalCommand={runTerminalCommand}
      writeTerminalInput={writeTerminalInput}
      terminateTerminal={terminateTerminal}
      resizeTerminal={resizeTerminal}
      workspaceGitRpc={workspaceGitRpc}
      activeWorkspaceSshCommand={activeWorkspaceSshCommand}
      activeWorkspaceSshCwd={activeWorkspaceSshCwd}
      windowsDesktop={windowsDesktop}
    />
  );

  const openOfficialWebsite = useCallback(() => {
    if (window.codexUltraDesktop) {
      void window.codexUltraDesktop.openExternal(OFFICIAL_WEBSITE_URL);
      return;
    }
    window.open(OFFICIAL_WEBSITE_URL, "_blank", "noopener,noreferrer");
  }, []);

  const openDiscordInvite = useCallback(() => {
    if (window.codexUltraDesktop) {
      void window.codexUltraDesktop.openExternal(DISCORD_INVITE_URL);
      return;
    }
    window.open(DISCORD_INVITE_URL, "_blank", "noopener,noreferrer");
  }, []);

  const openWorkspaceInVscode = useCallback(() => {
    void window.codexUltraDesktop?.openVscode({
      cwd: activeWorkspaceCwd,
      sshCommand: activeWorkspaceSshCommand,
      sshCwd: activeWorkspaceSshCwd
    });
  }, [activeWorkspaceCwd, activeWorkspaceSshCommand, activeWorkspaceSshCwd]);
  const openWorkspaceWith = useCallback((appId: string) => {
    const target = openWithTarget ?? { cwd: activeWorkspaceCwd, workspaceMode: activeWorkspaceMode, sshCommand: activeWorkspaceSshCommand, sshCwd: activeWorkspaceSshCwd };
    const payload = {
      cwd: target.cwd,
      sshCommand: target.workspaceMode === "ssh" ? target.sshCommand : "",
      sshCwd: target.workspaceMode === "ssh" ? target.sshCwd : ""
    };
    if (appId === "terminal") { void window.codexUltraDesktop?.openTerminal(payload); return; }
    void window.codexUltraDesktop?.openWith({ appId, ...payload });
  }, [activeWorkspaceCwd, activeWorkspaceMode, activeWorkspaceSshCommand, activeWorkspaceSshCwd, openWithTarget]);
  const closeOpenWithMenu = useCallback(() => {
    setOpenWithMenuPosition(null);
    setOpenWithTarget(null);
  }, []);







  const sideChatThreadIds = useMemo(
    () => new Set(sideChatTabs.map((tab) => tab.threadId).filter((threadId): threadId is string => Boolean(threadId))),
    [sideChatTabs]
  );
  const openedThreadCatalog = useMemo(() => catalogForOpenedThreads(
    state.threads,
    allHistoryThreadsRef.current,
    [state.activeThreadId, ...taskTabOrder, ...(workspaceLayout?.panes.map((pane) => pane.threadId) ?? [])]
  ), [state.activeThreadId, state.threads, taskTabOrder, workspaceLayout]);
  const unfilteredMainThreads = useMemo(
    () => openedThreadCatalog.filter((thread) => !sideChatThreadIds.has(thread.id) && !thread.parentThreadId),
    [openedThreadCatalog, sideChatThreadIds]
  );
  const mainThreads = useMemo(
    () => filterThreadsByDateRange(unfilteredMainThreads, historyDateRange),
    [historyDateRange, unfilteredMainThreads]
  );
  const orderedMainThreads = useMemo(() => {
    const threadById = new Map(unfilteredMainThreads.map((thread) => [thread.id, thread]));
    return reconcileOpenedTaskTabOrder(taskTabOrder, unfilteredMainThreads)
      .map((id) => threadById.get(id))
      .filter((thread): thread is ThreadEntry => Boolean(thread));
  }, [taskTabOrder, unfilteredMainThreads]);

  // 指挥中心 open_preview：切到预览页签并打开指定文档。
  useEffect(() => {
    const handler = (event: Event) => {
      const detail = (event as CustomEvent<{ path?: string }>).detail;
      if (!detail?.path) return;
      setDocPreviewPath(detail.path);
      setRightWorkspaceTab("preview");
      setRightWorkspaceVisible(true);
    };
    window.addEventListener("cxu:setting-assistant-open-preview", handler);
    return () => window.removeEventListener("cxu:setting-assistant-open-preview", handler);
  }, [setDocPreviewPath, setRightWorkspaceTab, setRightWorkspaceVisible]);

  useEffect(() => {
    setTaskTabOrder((current) => {
      const next = reconcileOpenedTaskTabOrder(current, unfilteredMainThreads);
      return next.length === current.length && next.every((id, index) => id === current[index]) ? current : next;
    });
  }, [unfilteredMainThreads]);



  const openTaskTabs = orderedMainThreads.filter((thread) =>
    !closedTaskTabIds.includes(thread.id) &&
    (detachedThreadId ? thread.id === detachedThreadId : !detachedTaskIds.has(thread.id))
  );
  const taskTabs = openTaskTabs;
  // The split dialog searches chat history, so it must draw from the full
  // history catalog (the same one the history sidebar groups by CLI), not just
  // the opened task tabs — otherwise every recent candidate is the same
  // backend and every CLI icon looks identical. Opened threads come first so
  // the active conversation stays at the top.
  const splitCandidateCatalog = input.taskTabs.splitViewMenuAnchor || input.taskTabs.splitViewMenuPosition
    ? mergeThreadLists(allHistoryThreadsRef.current, mainThreads) : [];
  const splitViewCandidates = [...splitCandidateCatalog]
    .filter((thread: ThreadEntry) => pendingPaneSplit
      ? !workspaceLayout?.panes.some((pane) => pane.threadId === thread.id)
      : thread.id !== (splitViewBaseThreadId ?? state.activeThreadId))
    .filter((thread: ThreadEntry) => {
      const query = splitViewSearch.trim().toLowerCase();
      return !query || `${displayThreadTitle(thread)} ${thread.preview ?? ""} ${thread.cwd ?? ""}`.toLowerCase().includes(query);
    })
    .sort((left: ThreadEntry, right: ThreadEntry) => Number(runningThreadIds.has(right.id)) - Number(runningThreadIds.has(left.id))
      || ((right.recencyAt ?? right.updatedAt ?? 0) - (left.recencyAt ?? left.updatedAt ?? 0)));
  const { beginSplitView, splitPaneWithThread, applyWorkspacePreset, separateSplitView, reverseCurrentSplitView, closeSplitSide, selectVisibleTaskTab, placeTaskInSplitSide, closeTaskTabs, closeTaskTab, setRemoteThreadMode, detachTaskTab, moveVisibleTaskTab } = useTaskTabsSplit({ state, dispatch, client, t, splitView, setSplitView, workspaceLayout, setWorkspaceLayout, splitMutationEpochRef, setClosedTaskTabIds, setTaskTabOrder, setSplitViewMenuAnchor, setSplitViewMenuPosition, setSplitViewSearch, splitViewBaseThreadId, setSplitViewBaseThreadId, pendingPaneSplit, setPendingPaneSplit, detachedTaskIds, setDetachedTaskIds, mainThreads, orderedMainThreads, openTaskTabs, runningThreadIds, desktopLayout, detachedThreadId, activeThreadIdRef, allHistoryThreadsRef, threadHistoryPagesRef, setThreadHistoryPages, topicTranscriptStore, usageStore, loadThreadIntoCache, selectTaskTab, openExistingThread, cwdForThread, setRemoteLifecycleOverrides, setRemoteLifecyclePendingIds, remoteLifecyclePendingIds, setWorkspaceSelectionPending, setWorkspaceMode, setWorkspaceFilePath, setCwd, setAdditionalRoots, setSshCommand, setSshCwd, historySelectionForThread, loadPersistedThreadRuntimeSelection, focusSplitThread });
  const historyOpenEpoch = useRef(0);
  const selectHistoryThread = (threadId: string, mode?: ThreadDisplayMode) => {
    const epoch = ++historyOpenEpoch.current;
    const thread = mainThreads.find((entry) => entry.id === threadId);
    if (mode && thread && thread.workspaceMode !== "ssh" && thread.remoteExecutionMode !== "autonomous") {
      const startThreadId = activeThreadIdRef.current;
      const fallback = runtimeSelectionFallbackForThread(thread, historySelectionForThread(threadId));
      void loadPersistedThreadRuntimeSelection(threadId, fallback).then(async (selection) => {
        if (historyOpenEpoch.current !== epoch || startThreadId !== activeThreadIdRef.current) return;
        const cliBackend = thread.cliBackend ?? selection.cliBackend;
        const displayMode = effectiveThreadDisplayMode({ displayMode: mode, cliBackend, workspaceMode: thread.workspaceMode, externalCliWebModeEnabled });
        setHistoryTuiResume(displayMode === "tui" ? threadId : null);
        // TUI -> WEB for a non-active thread: stop the native PTY and let it
        // flush before flipping, then force-reload so the waterfall shows
        // the TUI turns instead of the stale pre-TUI snapshot. (Same-thread
        // switches delegate to handleNewConversationDisplayMode, which does
        // the same handoff.)
        const runningTui = displayMode === "web" && threadId !== startThreadId ? getThreadTuiSession(threadId) : undefined;
        if (runningTui) {
          const client = input.threadWorkspace.clientRef.current;
          try {
            if (client) await client.rpc("thread/tui/stop", { threadId, terminalId: runningTui.terminalId });
          } catch {
            try { await client?.rpc("terminal/kill", { terminalId: runningTui.terminalId }); } catch { /* best-effort */ }
          }
          unregisterThreadTuiSession(threadId, runningTui.terminalId);
          if (historyOpenEpoch.current !== epoch) return;
        }
        if (threadId === startThreadId) handleNewConversationDisplayMode(displayMode);
        else input.selection.patchThreadRuntimeSelection(threadId, { displayMode, cliBackend });
        selectHistoryThreadAfterAttach(threadId);
        if (runningTui) void loadThreadIntoCache(threadId, { silent: true });
      }).catch((error) => dispatch({ type: "error", message: formatErrorText(error) }));
      return;
    }
    if (thread?.remoteExecutionMode === "autonomous" && state.token) {
      void setRemoteThreadForeground(state.token, threadId, true)
        .then(() => {
          setRemoteLifecycleOverrides((current) => ({ ...current, [threadId]: "foreground" }));
          if (epoch !== historyOpenEpoch.current) return;
          selectHistoryThreadAfterAttach(threadId);
        })
        .catch((error) => dispatch({ type: "error", message: formatErrorText(error) }));
      return;
    }
    selectHistoryThreadAfterAttach(threadId);
  };

  const selectHistoryThreadAfterAttach = (threadId: string) => {
    if (workspaceLayout || splitView) {
      selectVisibleTaskTab(threadId);
      return;
    }
    splitMutationEpochRef.current += 1;
    // History selection must use the same tab activation path as the top
    // strip. This clears a stale closed-tab marker before loading the topic.
    selectTaskTab(threadId);
  };

  useSplitReconcileEffects({ workspaceLayout, splitView, mainThreads, setWorkspaceLayout, setSplitView, setTaskTabOrder, topicTranscriptStore, loadThreadIntoCache, state, focusSplitThread });

  const composerRemoteThread = state.activeThreadId ? mainThreads.find((thread) => thread.id === state.activeThreadId) ?? null : null;
  const composerRemoteLifecycle = composerRemoteThread
    ? remoteLifecycleOverrides[composerRemoteThread.id] ?? composerRemoteThread.remoteLifecycleMode
    : undefined;
  const composerRemoteAutonomous = composerRemoteThread?.remoteExecutionMode === "autonomous";
  const composerRemotePending = Boolean(composerRemoteThread && remoteLifecyclePendingIds.has(composerRemoteThread.id));
  const composerBackgroundControl = (
    <ComposerBackgroundControl
        t={t}
        composerRemoteAutonomous={composerRemoteAutonomous}
        composerRemotePending={composerRemotePending}
        composerRemoteThread={composerRemoteThread}
        composerRemoteLifecycle={composerRemoteLifecycle}
        setRemoteThreadMode={setRemoteThreadMode}
        dispatch={dispatch}
        workspaceMode={workspaceMode}
        sshCommand={sshCommand}
        remoteBackgroundStarting={remoteBackgroundStarting}
        startRemoteBackgroundConversation={startRemoteBackgroundConversation}
    />
  );

  return {
    renderWorkspaceNode,
    renderWorkspaceLayout,
    renderComposerDock,
    renderCenterPanel,
    renderSideChatPanel,
    renderRightWorkspacePanel,
    openOfficialWebsite,
    openDiscordInvite,
    openWorkspaceInVscode,
    openWorkspaceWith,
    closeOpenWithMenu,
    sideChatThreadIds,
    openedThreadCatalog,
    unfilteredMainThreads,
    mainThreads,
    orderedMainThreads,
    openTaskTabs,
    taskTabs,
    splitViewCandidates,
    beginSplitView,
    splitPaneWithThread,
    applyWorkspacePreset,
    separateSplitView,
    reverseCurrentSplitView,
    closeSplitSide,
    selectVisibleTaskTab,
    placeTaskInSplitSide,
    closeTaskTabs,
    closeTaskTab,
    setRemoteThreadMode,
    detachTaskTab,
    moveVisibleTaskTab,
    selectHistoryThread,
    selectHistoryThreadAfterAttach,
  };
}
