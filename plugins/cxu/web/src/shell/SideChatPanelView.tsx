import { lazy } from "react";
import type { ComponentProps, Dispatch, SetStateAction } from "react";
import { stripModelContextVariant, type PermissionPresetId } from "@codex-ui/shared";
import type { ModelEntry, ThreadEntry, WorkbenchTurn } from "../state/codexClient";
import {
  resolveSideChatEffectiveSelection,
  resolveSideChatReasoningEffort,
  sideChatModelsForSelection,
} from "../app/sidechat/sideChatDuckDefaults";
import { reasoningOptionsForModel } from "../modelReasoning";
import { TopicTranscriptBoundary } from "../app/transcripts/TopicTranscriptBoundary";
import type { PanelTranscriptProjection } from "../app/transcripts/transcriptProjection";
import type { SideChatTab } from "../components/SideChatPanel";
import type { ThreadRuntimeSelection } from "../app/runtime/useThreadRuntimeSelections";
import type { TranslateFn } from "../i18n";
import type { ClientState } from "../state/codexClient";
import type { CommandCenterGroupState } from "../app/sidechat/useCommandCenterGroup";

const SideChatPanel = lazy(async () => {
  const module = await import("../components/SideChatPanel");
  return { default: module.SideChatPanel };
});

type TopicStore = ComponentProps<typeof TopicTranscriptBoundary>["store"];

export interface SideChatPanelViewProps {
  sideChatTabs: SideChatTab[];
  activeSideChatId: string;
  selectedModel: string;
  state: Pick<ClientState, "providers" | "connected" | "engine">;
  topicTranscriptStore: TopicStore;
  composerModels: ModelEntry[];
  /** 主界面全局权限预设（页签未显式设置权限时跟随）。 */
  permission: PermissionPresetId;
  selectionForThread: (threadId: string | null | undefined) => ThreadRuntimeSelection;
  sideChatError: string | null;
  setActiveSideChatId: Dispatch<SetStateAction<string>>;
  addSideChatTab: () => void;
  closeSideChatTab: (tabId: string) => void;
  closeRightWorkspace: () => void;
  changeSideChatDraft: (tabId: string, draft: string) => void;
  changeSideChatModel: (tabId: string, model: string) => void;
  changeSideChatReasoning: (tabId: string, effort: string) => void;
  changeSideChatPermission: (tabId: string, permission: PermissionPresetId) => void;
  toggleSideChatWebSearch: (tabId: string) => void;
  attachSideChatFiles: (tabId: string, files: File[]) => Promise<unknown>;
  removeSideChatAttachment: (tabId: string, attachmentId: string) => void;
  createSideChatImage: (tabId: string) => void;
  t: TranslateFn;
  sendSideChatPrompt: (tabId: string, text: string) => Promise<unknown>;
  stopSideChatPrompt: (tabId: string) => Promise<unknown>;
  settingAssistantToken?: string | null;
  onSettingAssistantApplied?: () => void;
  onSettingAssistantThemeMode?: (themeMode: string) => void;
  /** 当前激活主对话 id（群聊候选标记「当前打开」与一键拉入当前对话用）。 */
  activeThreadId?: string | null;
  activeThreadSummary?: string | null;
  activeThreadCliBackend?: string | null;
  activeThreadDisplayMode?: string | null;
  /** 当前激活主对话的回合（接管页瀑布流渲染源）。 */
  activeThreadTurns?: WorkbenchTurn[];
  /** 停止当前激活主对话的运行回合（接管页停止按钮）。 */
  stopActiveTurn?: () => void;
  /** 当前激活主对话的运行选择（接管时底部栏只读展示目标的模型/推理/权限）。 */
  activeThreadSelection?: { providerId?: string | null; groupId?: string | null; model?: string; reasoningEffort?: string; permission?: PermissionPresetId } | null;
  cliBackendOptions?: Array<{ value: string; label: string; enabled: boolean }>;
  onTabCliBackendChange?: (tabId: string, backend: string | null) => void;
  onInjectActiveThreadContext?: () => string | null;
  onForwardToActiveThread?: (text: string, attachments?: import("../state/codexClient").ComposerImageAttachment[], targetThreadId?: string | null) => Promise<boolean> | void;
  /** 当前主对话的子代理页（rail 子代理入口的数据源）。 */
  railChildPages?: Array<{ threadId: string; label: string; cliBackend: string; status?: string; model?: string; reasoningEffort?: string; permission?: PermissionPresetId; providerId?: string | null; groupId?: string | null; turns: WorkbenchTurn[] }>;
  /** 中断指定线程的运行回合（子代理页停止按钮）。 */
  onStopThread?: (threadId: string, turnId: string) => void;
  commandCenterGroup: CommandCenterGroupState;
  openTaskTabs: ThreadEntry[];
  currentUserIsAdmin: boolean;
  onOpenTaskThread: (threadId: string) => void;
}

export function SideChatPanelView({
  sideChatTabs,
  activeSideChatId,
  selectedModel,
  state,
  topicTranscriptStore,
  composerModels,
  permission,
  selectionForThread,
  sideChatError,
  setActiveSideChatId,
  addSideChatTab,
  closeSideChatTab,
  closeRightWorkspace,
  changeSideChatDraft,
  changeSideChatModel,
  changeSideChatReasoning,
  changeSideChatPermission,
  toggleSideChatWebSearch,
  attachSideChatFiles,
  removeSideChatAttachment,
  createSideChatImage,
  t,
  sendSideChatPrompt,
  stopSideChatPrompt,
  settingAssistantToken,
  onSettingAssistantApplied,
  onSettingAssistantThemeMode,
  activeThreadId,
  activeThreadSummary,
  activeThreadCliBackend,
  activeThreadDisplayMode,
  activeThreadTurns,
  stopActiveTurn,
  activeThreadSelection,
  cliBackendOptions,
  onTabCliBackendChange,
  onInjectActiveThreadContext,
  onForwardToActiveThread,
  railChildPages,
  onStopThread,
  commandCenterGroup,
  openTaskTabs,
  currentUserIsAdmin,
  onOpenTaskThread,
}: SideChatPanelViewProps) {

    const activeSideChat = sideChatTabs.find((tab) => tab.id === activeSideChatId) ?? sideChatTabs[0];
    // 与发送路径共用同一回退链：存量线程用其持久化选择，新页签跟随新对话选择；页签覆盖优先。
    const baseSelection = activeSideChat?.threadId
      ? selectionForThread(activeSideChat.threadId)
      : selectionForThread(null);
    const effectiveSelection = resolveSideChatEffectiveSelection({
      override: activeSideChat?.modelOverride,
      fallback: {
        providerId: baseSelection.providerId ?? null,
        groupId: baseSelection.groupId ?? null,
        model: baseSelection.model || selectedModel,
      },
      providers: state.providers,
    });
    const selectionModels: ModelEntry[] = sideChatModelsForSelection(state.providers, effectiveSelection).map((entry) => {
      const catalogEntry = composerModels.find((candidate) => (candidate.model ?? candidate.id ?? "") === entry.model);
      return catalogEntry?.supportedReasoningEfforts
        ? { ...entry, supportedReasoningEfforts: catalogEntry.supportedReasoningEfforts }
        : entry;
    });
    // 推理档位与网页版主 composer 同源（reasoningOptionsForModel），按当前有效渠道/分组/模型计算。
    const effectiveBackend = (activeSideChat?.cliBackendOverride ?? baseSelection.cliBackend ?? "mini") as string;
    const effectiveProvider = state.providers.find((entry) => entry.id === effectiveSelection.providerId);
    const effectiveGroup = effectiveProvider?.groups?.find((entry) => entry.id === effectiveSelection.groupId);
    const baseModelName = stripModelContextVariant(effectiveSelection.model).baseModel;
    const catalogModel = effectiveProvider?.capabilityCatalog?.data.find(
      (entry) => entry.model_name === effectiveSelection.model || entry.model_name === baseModelName
    );
    const modelEntry = selectionModels.find((entry) => (entry.model ?? entry.id ?? "") === effectiveSelection.model)
      ?? composerModels.find((entry) => (entry.model ?? entry.id ?? "") === effectiveSelection.model || (entry.model ?? entry.id ?? "") === baseModelName);
    const nativeBackend = ["grok", "kiro", "agy", "command-code", "auggie"].includes(effectiveBackend) ? effectiveBackend : undefined;
    const reasoningOptions = effectiveSelection.model
      ? reasoningOptionsForModel({
          model: effectiveSelection.model,
          modelEntry,
          group: effectiveGroup,
          catalogModel,
          cliBackend: nativeBackend,
          relay: Boolean(effectiveSelection.providerId && !effectiveSelection.providerId.endsWith("-official") && effectiveProvider?.kind !== "chatgpt"),
        })
      : [];
    const effectiveReasoning = resolveSideChatReasoningEffort({
      override: activeSideChat?.reasoningOverride,
      persisted: activeSideChat?.threadId ? baseSelection.reasoningEffort : null,
      options: reasoningOptions,
    });
    const effectivePermission = activeSideChat?.permissionOverride ?? permission;
    // 指挥中心自身（非接管时）的后端：页签换脑覆盖 > 本页签存量线程持久化后端 > 默认 mini。
    // 接管进出不改动它，退出接管后据此原样回退显示，与发送路径一致。
    const sideChatCliBackend = activeSideChat?.cliBackendOverride
      ?? (activeSideChat?.threadId ? (baseSelection.cliBackend ?? null) : null)
      ?? "mini";
    return (
      <TopicTranscriptBoundary store={topicTranscriptStore} topicId={activeSideChat?.threadId ?? null}>
        {(projection: PanelTranscriptProjection) => (
      <SideChatPanel
        tabs={sideChatTabs}
        activeTabId={activeSideChatId}
        turns={(() => {
          if (!activeSideChat?.threadId) return [];
          // 同一对话原地换脑：合并各后端绑定线程的回合（Codex adopt 后按 startedAt 交错回同一瀑布流）。
          const ids = [activeSideChat.threadId, ...Object.values(activeSideChat.backendThreadIds ?? {})];
          const merged = [...new Set(ids)].flatMap((id) => projection.turnsByThreadId.get(id) ?? []);
          return merged.sort((a, b) => (Number(a.startedAt ?? 0) - Number(b.startedAt ?? 0)));
        })()}
        models={composerModels}
        relayProviders={state.providers}
        effectiveSelection={effectiveSelection}
        selectionModels={selectionModels}
        reasoningOptions={reasoningOptions}
        reasoningEffort={effectiveReasoning}
        permission={effectivePermission}
        onReasoningChange={changeSideChatReasoning}
        onPermissionChange={changeSideChatPermission}
        onStop={(tabId) => void stopSideChatPrompt(tabId)}
        connected={state.connected}
        engineReady={state.engine.phase === "ready"}
        error={sideChatError}
        onDraftChange={changeSideChatDraft}
        onModelChange={changeSideChatModel}
        onToggleWebSearch={toggleSideChatWebSearch}
        onAttachFiles={(tabId: string, files: File[]) => void attachSideChatFiles(tabId, files).catch(() => undefined)}
        onRemoveAttachment={removeSideChatAttachment}
        onCreateImage={(tabId: string) => void createSideChatImage(tabId)}
        t={t}
        onSend={(tabId: string, text: string) => void sendSideChatPrompt(tabId, text)}
        settingAssistantToken={settingAssistantToken}
        onSettingAssistantApplied={onSettingAssistantApplied}
        onSettingAssistantThemeMode={onSettingAssistantThemeMode}
        activeThreadId={activeThreadId ?? null}
        activeThreadSummary={activeThreadSummary}
        activeThreadCliBackend={activeThreadCliBackend}
        activeThreadDisplayMode={activeThreadDisplayMode}
        cliBackendOptions={cliBackendOptions}
        onTabCliBackendChange={onTabCliBackendChange}
        onInjectActiveThreadContext={onInjectActiveThreadContext}
        onForwardToActiveThread={onForwardToActiveThread}
        sideChatCliBackend={sideChatCliBackend}
        takeoverTargetSelection={activeThreadSelection ?? null}
        activeThreadTurns={activeThreadTurns ?? []}
        onStopActiveThread={stopActiveTurn}
        railChildPages={railChildPages ?? []}
        onStopThread={onStopThread}
        commandCenterGroup={commandCenterGroup}
        openTaskTabs={openTaskTabs}
        currentUserIsAdmin={currentUserIsAdmin}
        onOpenTaskThread={onOpenTaskThread}
      />
      )}
      </TopicTranscriptBoundary>
    );
}
