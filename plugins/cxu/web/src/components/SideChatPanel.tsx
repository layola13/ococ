import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { alpha } from "@mui/material/styles";
import {
  Box,
  Button,
  ButtonBase,
  Chip,
  FormControl,
  IconButton,
  MenuItem,
  Paper,
  Popover,
  Select,
  Slider,
  Switch,
  Stack,
  TextField,
  Tooltip,
  Typography
} from "@mui/material";
import { TUI_NATIVE_PROVIDERS, type CliBackend, type PermissionPresetId, type ProviderConfig } from "@codex-ui/shared";
import { permissionPresets } from "@codex-ui/shared";
import AttachFileIcon from "@mui/icons-material/AttachFile";
import ImageIcon from "@mui/icons-material/Image";
import ChatBubbleOutlineIcon from "@mui/icons-material/ChatBubbleOutline";
import CloseIcon from "@mui/icons-material/Close";
import HelpOutlineIcon from "@mui/icons-material/HelpOutline";
import DashboardIcon from "@mui/icons-material/Dashboard";
import ArrowDropDownIcon from "@mui/icons-material/ArrowDropDown";
import PanToolAltIcon from "@mui/icons-material/PanToolAlt";
import PublicIcon from "@mui/icons-material/Public";
import ArrowUpwardIcon from "@mui/icons-material/ArrowUpward";
import StopIcon from "@mui/icons-material/Stop";
import TerminalIcon from "@mui/icons-material/Terminal";
import TuneIcon from "@mui/icons-material/Tune";
import type { ComposerImageAttachment, ModelEntry, WorkbenchTurn } from "../state/codexClient";
import { permissionPresetDisplayDescription, permissionPresetDisplayLabel } from "../permissionPresetDisplay";
import { TopBarRelayTreeSelector } from "./TopBarRelayTreeSelector";
import { ComposerModelSelect } from "../composer/ComposerModelSelect";
import { encodeSideChatModelOverride, type SideChatEffectiveSelection } from "../app/sidechat/sideChatDuckDefaults";
import { isRunningTurnStatus } from "../app/transcripts/topicRuntimeIndex";
import type { ReasoningOption } from "../settings/SettingsDrawer";
import { sendSettingAssistantMessage } from "../state/codexClient";
import { ChatWaterfall } from "../waterfall/ChatWaterfall";
import { buildChatRows } from "../waterfall/chatRows";
import type { TranslateFn } from "../i18n";
import { CliBackendIcon } from "./CliBackendIcon";
import GroupsIcon from "@mui/icons-material/Groups";
import { CommandCenterGroupChat } from "./CommandCenterGroupChat";
import type { CommandCenterGroupState } from "../app/sidechat/useCommandCenterGroup";
import type { ThreadEntry } from "../state/codexClient";
import {
  COMMAND_CENTER_EXAMPLES,
  COMMAND_CENTER_HELP_TEXT,
  formatSideChatBoardText,
  formatSideChatTaskList,
  parseSideChatSlashCommand,
  type SideChatBoardEntry,
} from "../app/sidechat/sideChatSlashCommands";

type DispatchFleetItem = {
  id: string;
  threadId: string | null;
  cliBackend: string;
  model: string | null;
  status: string;
  kind: string;
  createdAt: number;
};

/** 渲染窗口：只渲染近 7 天且最近 1000 行，更早记录留在服务端线程与全局记忆中，不进瀑布流。 */
export const SIDECHAT_RENDER_WINDOW_MS = 7 * 24 * 3600 * 1000;
export const SIDECHAT_RENDER_MAX_ROWS = 1000;

export function applySideChatRenderWindow(turns: WorkbenchTurn[]): ReturnType<typeof buildChatRows> {
  const cutoffSec = (Date.now() - SIDECHAT_RENDER_WINDOW_MS) / 1000;
  const recent = turns.filter((turn) => !turn.startedAt || turn.startedAt >= cutoffSec);
  const rows = buildChatRows(recent);
  // 兜底去重：相邻重复的用户提示词只渲染一次（echo 与服务端回合可能双写同一提示词）。
  const deduped = rows.filter((row, index) => {
    if (row.kind !== "userMessage") return true;
    const prev = rows[index - 1];
    return !(prev?.kind === "userMessage" && prev.text.trim() && prev.text.trim() === row.text.trim());
  });
  return deduped.length > SIDECHAT_RENDER_MAX_ROWS ? deduped.slice(-SIDECHAT_RENDER_MAX_ROWS) : deduped;
}

export type SideChatTab = {
  id: string;
  title: string;
  threadId: string | null;
  draft: string;
  sending: boolean;
  userMessages: Array<{ id: string; text: string }>;
  /** Per-tab model override; empty means follow the duck default / global. */
  modelOverride?: string | null;
  /** Per-tab CLI backend override（指挥中心换脑；null=默认 mini）。同一对话原地切换，不新建。 */
  cliBackendOverride?: string | null;
  /** Per-tab reasoning effort override; null = persisted effort（存量线程）/ 默认 high（新页签）。 */
  reasoningOverride?: string | null;
  /** Per-tab permission preset override; null = 跟随主界面权限。 */
  permissionOverride?: PermissionPresetId | null;
  /** backend → threadId 映射：bridge 后端共用 threadId，Codex 走 adopt 的原生 id，往返切换凭此找回。 */
  backendThreadIds?: Record<string, string>;
  /** Duck.ai-style server-side web search toggle. */
  webSearch?: boolean;
  /** Pending attachments (uploaded to disk, path-only at send). */
  attachments?: ComposerImageAttachment[];
  /** Generated images rendered under the transcript. */
  generatedImages?: Array<{ id: string; url: string; prompt?: string }>;
  /** Image generation in flight. */
  imageBusy?: boolean;
};

type Props = {
  tabs: SideChatTab[];
  activeTabId: string | null;
  turns: WorkbenchTurn[];
  models: ModelEntry[];
  /** 全部中转渠道（WEB 版渠道/分组树选择器的数据源）。 */
  relayProviders: ProviderConfig[];
  /** 当前页签实际发送的渠道/分组/模型（覆盖值 > 存量线程选择 > 新对话选择）。 */
  effectiveSelection: SideChatEffectiveSelection;
  /** 当前渠道/分组下的模型条目（WEB 版 ComposerModelSelect 数据源）。 */
  selectionModels: ModelEntry[];
  /** 当前模型支持的推理强度档位（WEB 版推理滑杆数据源）。 */
  reasoningOptions: ReasoningOption[];
  /** 当前页签生效推理强度（默认 high）。 */
  reasoningEffort: string;
  /** 当前页签生效权限预设。 */
  permission: PermissionPresetId;
  onReasoningChange?: (tabId: string, effort: string) => void;
  onPermissionChange?: (tabId: string, permission: PermissionPresetId) => void;
  /** 停止当前页签正在运行的回合（WEB 版停止按钮）。 */
  onStop?: (tabId: string) => void;
  connected: boolean;
  engineReady: boolean;
  error: string | null;
  t: TranslateFn;
  onDraftChange: (tabId: string, draft: string) => void;
  onModelChange: (tabId: string, model: string) => void;
  onToggleWebSearch: (tabId: string) => void;
  onAttachFiles: (tabId: string, files: File[]) => void;
  onRemoveAttachment: (tabId: string, attachmentId: string) => void;
  onCreateImage: (tabId: string) => void;
  onSend: (tabId: string, text: string) => void;
  /** 设置助手模式：对话调用设置 API（开关 CLI / 加中转 / 改偏好），为空时禁用该模式。 */
  settingAssistantToken?: string | null;
  onSettingAssistantApplied?: () => void;
  /** set_theme 成功后把新主题模式实时应用到当前界面。 */
  onSettingAssistantThemeMode?: (themeMode: string) => void;
  /** 当前激活主对话 id（群聊候选标记「当前打开」与一键拉入当前对话用）。 */
  activeThreadId?: string | null;
  /** 当前激活主对话摘要（指挥中心状态栏）；null 时不显示。 */
  activeThreadSummary?: string | null;
  /** 当前激活主对话的 CLI 后端（状态栏图标，实时跟随切换）。 */
  activeThreadCliBackend?: string | null;
  /** 注入当前主对话上下文到设置助手历史，返回摘要文本。 */
  onInjectActiveThreadContext?: () => string | null;
  /** 当前激活主对话的显示模式（"tui" 时状态栏出现接管按钮）。 */
  activeThreadDisplayMode?: string | null;
  /** 指挥中心换脑选项（同顶部 CLI 列表的后端清单与启用状态）。 */
  cliBackendOptions?: Array<{ value: string; label: string; enabled: boolean }>;
  onTabCliBackendChange?: (tabId: string, backend: string | null) => void;
  /** 把输入框内容转发给当前激活的主对话（TUI 时纯文本打进 PTY；带图片以路径并入文本，不升 WEB）；返回 false 表示失败且不应清稿。 */
  onForwardToActiveThread?: (text: string, attachments?: ComposerImageAttachment[], targetThreadId?: string | null) => Promise<boolean> | void;
  /** 指挥中心自身后端（页签覆盖 > 本页签线程持久化后端 > mini）；接管不改动它，退出接管后原样回退到它。 */
  sideChatCliBackend?: string | null;
  /** 当前主对话的子代理页（rail 子代理入口；含各自的回合与运行选择）。 */
  railChildPages?: Array<{ threadId: string; label: string; cliBackend: string; status?: string; model?: string; reasoningEffort?: string; permission?: PermissionPresetId; providerId?: string | null; groupId?: string | null; turns: WorkbenchTurn[] }>;
  /** 中断指定线程的运行回合（子代理页停止按钮）。 */
  onStopThread?: (threadId: string, turnId: string) => void;
  /** 当前激活主对话的回合（接管页瀑布流的渲染源，与网页版 subagent 页同理）。 */
  activeThreadTurns?: WorkbenchTurn[];
  /** 停止当前激活主对话的运行回合（接管页的停止按钮）。 */
  onStopActiveThread?: () => void;
  /** 接管目标（当前主对话）的运行选择；接管时底部栏只读展示它的模型/推理/权限，与 CLI 图标同理。 */
  takeoverTargetSelection?: { providerId?: string | null; groupId?: string | null; model?: string; reasoningEffort?: string; permission?: PermissionPresetId } | null;
  commandCenterGroup?: CommandCenterGroupState;
  openTaskTabs: ThreadEntry[];
  currentUserIsAdmin: boolean;
  onOpenTaskThread: (threadId: string) => void;
};

const EMPTY_COMMAND_CENTER_GROUP: CommandCenterGroupState = {
  members: [],
  messages: [],
  loading: false,
  busy: false,
  error: null,
  refresh: async () => undefined,
  addMember: async () => undefined,
  removeMember: async () => undefined,
  renameMember: async () => undefined,
  setBroadcastAdmin: async () => undefined,
  send: async () => false,
};

export function SideChatPanel({
  tabs,
  activeTabId,
  turns,
  models,
  relayProviders,
  effectiveSelection,
  selectionModels,
  reasoningOptions,
  reasoningEffort,
  permission,
  onReasoningChange,
  onPermissionChange,
  onStop,
  connected,
  engineReady,
  error,
  onDraftChange,
  onModelChange,
  onToggleWebSearch,
  onAttachFiles,
  onRemoveAttachment,
  onCreateImage,
  onSend,
  settingAssistantToken,
  onSettingAssistantApplied,
  onSettingAssistantThemeMode,
  activeThreadId,
  activeThreadSummary,
  activeThreadCliBackend,
  activeThreadDisplayMode,
  cliBackendOptions,
  onTabCliBackendChange,
  onInjectActiveThreadContext,
  onForwardToActiveThread,
  sideChatCliBackend,
  takeoverTargetSelection,
  activeThreadTurns,
  onStopActiveThread,
  railChildPages,
  onStopThread,
  commandCenterGroup: commandCenterGroupProp,
  openTaskTabs,
  currentUserIsAdmin,
  onOpenTaskThread,
  t
}: Props) {
  // Defensive default: mounts that predate the group feature (and tests)
  // may omit the group state; the rail badge and group page then render
  // empty instead of crashing the whole panel.
  const commandCenterGroup = commandCenterGroupProp ?? EMPTY_COMMAND_CENTER_GROUP;
  const activeTab = tabs.find((tab) => tab.id === activeTabId) ?? tabs[0];
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const forwardInFlightRef = useRef(false);

  const visibleTurns = useMemo(() => {
    if (!activeTab?.threadId) return [];
    // 换脑后实际回合落在 backendThreadIds 映射的线程上（tab.threadId 可能仍指旧线程）：
    // 按 threadId + 全部映射线程一起过滤，否则切回已访问后端时回复被过滤掉。
    const ids = new Set([activeTab.threadId, ...Object.values(activeTab.backendThreadIds ?? {})]);
    return turns.filter((turn) => ids.has(turn.threadId));
  }, [activeTab?.threadId, activeTab?.backendThreadIds, turns]);
  // 设置助手模式：同一 SideChat 界面，发送改为调用设置 API 的对话端点，
  // 回复与执行结果以合成回合渲染在同一瀑布流里。
  const [settingsMode, setSettingsMode] = useState(() => {
    try { return window.localStorage.getItem("cxu.sidechat.settingsMode") === "1"; } catch { return false; }
  });
  // 接管模式：开启后本面板输入默认直传当前激活对话（关掉才恢复助手/自身线程模式）。
  const [takeoverMode, setTakeoverMode] = useState(() => {
    try {
      if (window.localStorage.getItem("cxu.sidechat.settingsMode") === "1") return false;
      return window.localStorage.getItem("cxu.sidechat.takeover") === "1";
    } catch { return false; }
  });
  const setTakeoverModePersisted = (next: boolean) => {
    setTakeoverMode(next);
    try { window.localStorage.setItem("cxu.sidechat.takeover", next ? "1" : "0"); } catch { /* ignore */ }
    // Takeover and settings mode are mutually exclusive: the settings transcript
    // renders on the command-center page and would hide the takeover view.
    if (next) {
      settingsModeRef.current = false;
      setSettingsMode(false);
      try { window.localStorage.setItem("cxu.sidechat.settingsMode", "0"); } catch { /* ignore */ }
    }
  };
  // rail 页面：null = 激活主对话页（takeoverMode 控制），非空 = 对应子代理页。与网页版 agent rail 同构。
  const [railChildThreadId, setRailChildThreadId] = useState<string | null>(null);
  const [groupChatActive, setGroupChatActive] = useState(false);
  const childPage = railChildThreadId && !groupChatActive ? (railChildPages ?? []).find((page) => page.threadId === railChildThreadId) ?? null : null;
  const groupMemberPage = groupChatActive ? commandCenterGroup.members.find((member) => member.threadId === railChildThreadId) ?? null : null;
  const takeoverPage = !groupChatActive && (takeoverMode || Boolean(childPage));
  const targetTurns = childPage ? childPage.turns : (activeThreadTurns ?? []);
  const [settingsBusy, setSettingsBusy] = useState(false);
  const settingsBusyRef = useRef(false);
  const setSettingsBusyGuarded = (next: boolean) => { settingsBusyRef.current = next; setSettingsBusy(next); };
  const settingsModeRef = useRef(settingsMode);
  const setSettingsModeBoth = (next: boolean) => {
    settingsModeRef.current = next; setSettingsMode(next);
    try { window.localStorage.setItem("cxu.sidechat.settingsMode", next ? "1" : "0"); } catch { /* ignore */ }
    // 开启设置模式即退出接管页：设置对话渲染在指挥中心自身页，接管瀑布流会把它遮住。
    if (next) { setTakeoverModePersisted(false); setRailChildThreadId(null); }
  };
  // 设置模式对话原本只存内存，刷新即丢；持久化最近 N 条，重启后原样恢复渲染。
  const [settingsTurns, setSettingsTurns] = useState<WorkbenchTurn[]>(() => {
    try {
      const parsed = JSON.parse(window.localStorage.getItem("cxu.sidechat.settingsTurns.v1") ?? "[]");
      return Array.isArray(parsed) ? parsed.slice(-100) : [];
    } catch { return []; }
  });
  const [settingsHistory, setSettingsHistory] = useState<Array<{ role: string; content: string }>>(() => {
    try {
      const parsed = JSON.parse(window.localStorage.getItem("cxu.sidechat.settingsHistory.v1") ?? "[]");
      return Array.isArray(parsed) ? parsed.slice(-100) : [];
    } catch { return []; }
  });
  const settingsSeqRef = useRef(settingsTurns.length * 2 + 10);
  useEffect(() => {
    try { window.localStorage.setItem("cxu.sidechat.settingsTurns.v1", JSON.stringify(settingsTurns.slice(-100))); } catch { /* ignore quota */ }
  }, [settingsTurns]);
  useEffect(() => {
    try { window.localStorage.setItem("cxu.sidechat.settingsHistory.v1", JSON.stringify(settingsHistory.slice(-100))); } catch { /* ignore quota */ }
  }, [settingsHistory]);

  const submitSettingAssistant = async (rawText: string) => {
    const text = rawText.trim();
    if (!text || !settingAssistantToken || settingsBusyRef.current) return;
    // 快速指令（设置模式专属，不经模型）：/help /tasks /inbox 本地回复，/clear 清历史。
    const slash = parseSideChatSlashCommand(text);
    if (slash) {
      if (activeTab) onDraftChange(activeTab.id, "");
      if (slash.name === "clear") {
        setSettingsTurns([]);
        setSettingsHistory([]);
        return;
      }
      const appendLocal = (assistantText: string) => {
        const userSeq = settingsSeqRef.current++;
        const replySeq = settingsSeqRef.current++;
        setSettingsTurns((current) => [...current,
          { id: `setting-assistant-user-${userSeq}`, threadId: "setting-assistant", status: "completed", items: [{ id: `setting-assistant-user-item-${userSeq}`, type: "userMessage", text } as WorkbenchTurn["items"][number]] },
          { id: `setting-assistant-reply-${replySeq}`, threadId: "setting-assistant", status: "completed", items: [{ id: `setting-assistant-reply-item-${replySeq}`, type: "agentMessage", text: assistantText } as WorkbenchTurn["items"][number]] },
        ]);
        setSettingsHistory((current) => [...current, { role: "user", content: text }, { role: "assistant", content: assistantText }]);
      };
      if (slash.name === "help") appendLocal(COMMAND_CENTER_HELP_TEXT);
      else if (slash.name === "board") {
        if (slash.note) {
          try {
            const response = await fetch("/api/codex/orchestration/board", {
              method: "POST",
              headers: { "content-type": "application/json", "x-codex-ui-token": settingAssistantToken },
              body: JSON.stringify({ threadId: activeTab?.threadId ?? null, authorBackend: takeoverPage ? (childPage?.cliBackend ?? activeThreadCliBackend ?? "mini") : "指挥中心", kind: "note", title: slash.note.slice(0, 80), body: slash.note })
            });
            appendLocal(response.ok ? t("sidechat.boardWritten", { note: slash.note }) : t("sidechat.boardWriteFailed"));
            if (response.ok) {
              const status = await fetchOrchestrationStatus().catch(() => null);
              if (status) setBoardEntries(status.board);
            }
          } catch {
            appendLocal(t("sidechat.boardWriteFailedOffline"));
          }
        } else {
          const status = await fetchOrchestrationStatus();
          appendLocal(status ? formatSideChatBoardText(status.board) : t("sidechat.boardUnavailable"));
          if (status) setBoardEntries(status.board);
        }
      }
      else if (slash.name === "takeover") {
        const next = !takeoverPage;
        setTakeoverModePersisted(next);
        setRailChildThreadId(null);
        appendLocal(next
          ? (activeThreadDisplayMode === "tui" ? t("sidechat.takeoverOnTui") : t("sidechat.takeoverOn"))
          : t("sidechat.takeoverOff"));
      }
      else if (slash.name === "release") {
        setTakeoverModePersisted(false);
        setRailChildThreadId(null);
        appendLocal(t("sidechat.takeoverOff"));
      }
      else if (slash.name === "unknown") appendLocal(t("sidechat.unknownSlash", { raw: slash.raw }));
      else if (slash.name === "tasks" || slash.name === "inbox") {
        setSettingsBusyGuarded(true);
        try {
          const status = await fetchOrchestrationStatus();
          appendLocal(slash.name === "tasks"
            ? (status ? formatSideChatTaskList(status.dispatches) : t("sidechat.tasksUnavailable"))
            : (status ? (status.inboxPeek || "No messages.") : t("sidechat.inboxUnavailable")));
          if (status) setDispatchFleet(status.dispatches);
        } finally {
          setSettingsBusyGuarded(false);
        }
      }
      return;
    }
    const userSeq = settingsSeqRef.current++;
    const userTurn: WorkbenchTurn = {
      id: `setting-assistant-user-${userSeq}`,
      threadId: "setting-assistant",
      status: "completed",
      items: [{ id: `setting-assistant-user-item-${userSeq}`, type: "userMessage", text } as WorkbenchTurn["items"][number]],
    };
    const nextHistory = [...settingsHistory, { role: "user", content: text }];
    setSettingsTurns((current) => [...current, userTurn]);
    setSettingsHistory(nextHistory);
    const submittedTabId = activeTab?.id;
    if (activeTab) onDraftChange(activeTab.id, "");
    setSettingsBusyGuarded(true);
    const appendAssistant = (content: string) => {
      const seq = settingsSeqRef.current++;
      setSettingsTurns((current) => [...current, {
        id: `setting-assistant-reply-${seq}`,
        threadId: "setting-assistant",
        status: "completed",
        items: [{ id: `setting-assistant-reply-item-${seq}`, type: "agentMessage", text: content } as WorkbenchTurn["items"][number]],
      }]);
    };
    try {
      // 面板底部选择的渠道/模型即设置助手自身模型：不传则服务端只能回落到
      // 设置抽屉里单独配置的 settingAssistantProviderId，未配置时整个派工通道 400。
      const result = await sendSettingAssistantMessage(settingAssistantToken, nextHistory, {
        providerId: effectiveSelection.providerId ?? undefined,
        model: effectiveSelection.model || undefined,
      });
      // 与主界面同一瀑布流：回复是普通助手消息，每个动作是一行 toolCall 卡片（可展开看详情）。
      const seq = settingsSeqRef.current++;
      const actionItems = result.actions.map((entry, index) => ({
        id: `setting-assistant-action-${seq}-${index}`,
        type: "toolCall",
        title: entry.action,
        text: entry.status === "ok" ? (entry.detail ?? "") : (entry.error ?? "failed"),
        status: entry.status === "ok" ? "completed" : "failed",
      })) as WorkbenchTurn["items"];
      setSettingsTurns((current) => [...current, {
        id: `setting-assistant-reply-${seq}`,
        threadId: "setting-assistant",
        status: "completed",
        items: [
          { id: `setting-assistant-reply-item-${seq}`, type: "agentMessage", text: result.reply } as WorkbenchTurn["items"][number],
          ...actionItems,
        ],
      }]);
      setSettingsHistory((current) => [...current, { role: "assistant", content: result.reply }]);
      if (result.actions.some((entry) => entry.status === "ok")) onSettingAssistantApplied?.();
      for (const entry of result.actions) {
        if (entry.action === "set_theme" && entry.status === "ok" && entry.detail) onSettingAssistantThemeMode?.(entry.detail);
      }
    } catch (error) {
      appendAssistant(t("sidechat.settingsFailed", { error: error instanceof Error ? error.message : String(error) }));
      if (submittedTabId) onDraftChange(submittedTabId, text);
    } finally {
      setSettingsBusyGuarded(false);
    }
  };

  const handleInjectActiveThreadContext = () => {
    const summary = onInjectActiveThreadContext?.();
    if (!summary || !settingAssistantToken) return;
    // 注入的上下文回执在设置助手页：退出接管页才能看到。
    setTakeoverModePersisted(false);
    setRailChildThreadId(null);
    setSettingsModeBoth(true);
    const userSeq = settingsSeqRef.current++;
    const ackSeq = settingsSeqRef.current++;
    setSettingsTurns((current) => [...current,
      {
        id: `setting-assistant-user-${userSeq}`,
        threadId: "setting-assistant",
        status: "completed",
        items: [{ id: `setting-assistant-user-item-${userSeq}`, type: "userMessage", text: `${t("sidechat.contextPrefix")}\n${summary}` } as WorkbenchTurn["items"][number]],
      },
      {
        id: `setting-assistant-reply-${ackSeq}`,
        threadId: "setting-assistant",
        status: "completed",
        items: [{ id: `setting-assistant-reply-item-${ackSeq}`, type: "agentMessage", text: t("sidechat.contextReady") } as WorkbenchTurn["items"][number]],
      },
    ]);
    setSettingsHistory((current) => [
      ...current,
      { role: "user", content: `${t("sidechat.contextPrefix")}\n${summary}` },
      { role: "assistant", content: t("sidechat.contextReadyShort") },
    ]);
  };

  /** 直传当前对话：仅发送成功（或未显式返回 false）才清稿；无目标通道时不吞输入。 */
  const forwardDraftToActive = async (text: string, attachments: ComposerImageAttachment[]): Promise<boolean> => {
    if (!activeTab || !onForwardToActiveThread || !activeThreadSummary) return false;
    if (forwardInFlightRef.current) return false;
    const tabId = activeTab.id;
    forwardInFlightRef.current = true;
    try {
      const result = await onForwardToActiveThread(text, attachments, railChildThreadId);
      if (result === false) return false;
      onDraftChange(tabId, "");
      for (const attachment of attachments) onRemoveAttachment(tabId, attachment.id);
      return true;
    } finally {
      forwardInFlightRef.current = false;
    }
  };

  /** 示例提示一键发送：接管模式直传当前对话，其余按当前面板模式。 */
  const sendExamplePrompt = (example: string) => {
    setHelpAnchorEl(null);
    if (takeoverPage) void forwardDraftToActive(example, []);
    else if (settingsMode) void submitSettingAssistant(example);
    else if (activeTab) onSend(activeTab.id, example);
  };

  const submitDraft = () => {
    if (!activeTab) return;
    // 已知快速指令在任何模式下都本地拦截（进入设置模式视图处理），未知斜杠仍留给模型/技能菜单。
    const anySlash = parseSideChatSlashCommand(activeTab.draft);
    if (anySlash?.name === "takeover" || anySlash?.name === "release") {
      setTakeoverModePersisted(anySlash.name === "takeover" ? !takeoverPage : false);
      setRailChildThreadId(null);
      onDraftChange(activeTab.id, "");
      return;
    }
    if (anySlash && anySlash.name !== "unknown" && !takeoverPage) {
      setSettingsModeBoth(true);
      void submitSettingAssistant(activeTab.draft);
      return;
    }
    if (takeoverPage) {
      // 接管/子代理页下输入直传页面对应的对话（已知斜杠已在上方统一拦截）。
      const text = activeTab.draft.trim();
      const attachments = activeTab.attachments ?? [];
      if ((text || attachments.length > 0) && onForwardToActiveThread && activeThreadSummary) {
        void forwardDraftToActive(text, attachments);
      }
      return;
    }
    if (settingsMode) {
      void submitSettingAssistant(activeTab.draft);
    } else {
      onSend(activeTab.id, activeTab.draft);
    }
  };
  // Unified waterfall: same row builder as the main window. In-flight local
  // echoes become synthetic user turns so the whole transcript shares one
  // format; echoes already reflected in a server turn are dropped.
  // 接管模式恢复后可能没有激活对话作为目标：自动退出接管，避免输入框可用却静默无响应。
  useEffect(() => {
    if (takeoverMode && !childPage && !activeThreadSummary) setTakeoverModePersisted(false);
  }, [takeoverMode, childPage, activeThreadSummary]);

  const sideRows = useMemo(() => {
    // 子代理页优先（显式 rail 页）；设置模式次之（指挥中心自身对话必须渲染，
    // 不能被残留的接管开关遮住）；最后才是接管页瀑布流。
    if (groupChatActive) return [];
    if (childPage) return applySideChatRenderWindow(targetTurns);
    if (settingsMode) return applySideChatRenderWindow(settingsTurns);
    if (takeoverPage) return applySideChatRenderWindow(targetTurns);
    const echoTexts = (activeTab?.userMessages ?? []).map((message) => message.text.trim()).filter(Boolean);
    const serverUserTexts = visibleTurns.flatMap((turn) => turn.items ?? [])
      .filter((item) => item?.type === "userMessage" && typeof item?.text === "string")
      .map((item) => (item.text as string).trim());
    // 服务端回合可能带注入前缀（换脑交接摘要/压缩指令），用户提示词在尾部：
    // 按包含关系判定已落库的 echo 并丢弃（避免同一提示词渲染两次），
    // 同时把该回合的用户项显示文本替换为用户原文（提示词不被前缀淹没）。
    const matchesEcho = (serverText: string, echo: string): boolean => {
      if (serverText === echo) return true;
      if (!serverText.endsWith(echo)) return false;
      // 仅当服务端文本以交接分隔符 || 注入前缀+原提示词 结构结尾时才认领，
      // 避免服务端消息恰好以某条旧提示词结尾时被误改写。
      const prefix = serverText.slice(0, serverText.length - echo.length);
      return /(?:^|\n)\s*---\s*$/.test(prefix);
    };
    const matchEchoText = (serverText: string): string | undefined =>
      echoTexts.find((echo) => matchesEcho(serverText, echo));
    const displayTurns = visibleTurns.map((turn) => ({
      ...turn,
      items: (turn.items ?? []).map((item) => {
        if (item?.type !== "userMessage" || typeof item.text !== "string") return item;
        const echo = matchEchoText(item.text.trim());
        return echo && echo !== item.text.trim() ? { ...item, text: echo } : item;
      }),
    }));
    const echoTurns: WorkbenchTurn[] = (activeTab?.userMessages ?? [])
      .filter((message) => {
        const text = message.text.trim();
        return !serverUserTexts.some((serverText) => matchesEcho(serverText, text));
      })
      .map((message) => ({
        id: `sidechat-echo-${message.id}`,
        threadId: activeTab?.threadId ?? "",
        status: "inProgress",
        items: [{ id: message.id, type: "userMessage", text: message.text } as WorkbenchTurn["items"][number]],
      }));
    return applySideChatRenderWindow([...echoTurns, ...displayTurns]);
  }, [activeTab?.id, activeTab?.threadId, activeTab?.userMessages, visibleTurns, settingsMode, settingsTurns, takeoverPage, targetTurns, childPage, groupChatActive]);
  const runningTurn = [...visibleTurns].reverse().find((turn) => isRunningTurnStatus(turn.status)) ?? null;
  const targetRunningTurn = [...targetTurns].reverse().find((turn) => isRunningTurnStatus(turn.status)) ?? null;
  // 与网页版 Composer 一致：回合运行中显示停止按钮（设置模式无可中断回合，输入直传当前对话时由主界面停止）。
  const running = !settingsMode && !takeoverPage && Boolean(runningTurn || (activeTab?.sending && activeTab.threadId));
  const busy = settingsMode ? settingsBusy : (Boolean(activeTab?.sending) || Boolean(runningTurn));
  const canSend = takeoverPage
    ? Boolean(activeTab && (activeTab.draft.trim() || activeTab.attachments?.length) && connected && engineReady && (childPage || activeThreadSummary))
    : settingsMode
      ? Boolean(activeTab?.draft.trim()) && Boolean(settingAssistantToken) && !busy
      : Boolean(activeTab?.draft.trim()) && connected && engineReady && !busy;
  const [reasoningAnchorEl, setReasoningAnchorEl] = useState<HTMLElement | null>(null);
  const selectedReasoning = reasoningOptions.find((option) => option.value === reasoningEffort);
  const reasoningIndex = Math.max(0, reasoningOptions.findIndex((option) => option.value === reasoningEffort));
  const hasRelayCatalog = relayProviders.some((provider) => (provider.groups ?? []).some((group) => group.kind !== "image" && (group.models?.length ?? 0) > 0));
  const controlsDisabled = settingsMode || takeoverPage || groupChatActive;
  // 接管时切换器显示接管目标 CLI；非接管时显示并回退到指挥中心自身后端（页签覆盖/持久化后端/mini），
  // 不借用当前主对话的后端——接管的进出不改动页签自身选择。
  const ownCliBackend = activeTab?.cliBackendOverride ?? sideChatCliBackend ?? "mini";
  const switcherBackend = takeoverPage ? (childPage?.cliBackend ?? activeThreadCliBackend ?? "mini") : ownCliBackend;
  const effectiveCliBackend = switcherBackend;
  // 接管/子代理页时底部栏展示目标对话的模型/推理/权限（只读，与 CLI 图标一致）；退出后全部回退到页签自身值。
  const displaySelection = takeoverPage
    ? (childPage
      ? { providerId: childPage.providerId ?? null, groupId: childPage.groupId ?? null, model: childPage.model ?? "" }
      : takeoverTargetSelection?.model
        ? { providerId: takeoverTargetSelection.providerId ?? null, groupId: takeoverTargetSelection.groupId ?? null, model: takeoverTargetSelection.model }
        : effectiveSelection)
    : effectiveSelection;
  const displayReasoningEffort = takeoverPage
    ? (childPage?.reasoningEffort || takeoverTargetSelection?.reasoningEffort || reasoningEffort)
    : reasoningEffort;
  const displayReasoningLabel = reasoningOptions.find((option) => option.value === displayReasoningEffort)?.label ?? displayReasoningEffort;
  const displayPermission = takeoverPage
    ? (childPage?.permission || takeoverTargetSelection?.permission || permission)
    : permission;
  const modelLabel = models.find((model) => (model.model ?? model.id ?? "") === displaySelection.model)?.displayName ?? displaySelection.model;
  const applySelection = (providerId: string, groupId: string | null | undefined, model: string) => {
    if (!activeTab || (!providerId && !model)) return;
    onModelChange(activeTab.id, encodeSideChatModelOverride(providerId, groupId ?? "", model));
  };
  const selectProviderGroup = (providerId: string, groupId?: string) => {
    const provider = relayProviders.find((entry) => entry.id === providerId);
    const groups = (provider?.groups ?? []).filter((group) => group.kind !== "image");
    const group = groups.find((entry) => entry.id === groupId) ?? groups[0];
    if (!provider) { applySelection(providerId, groupId, effectiveSelection.model); return; }
    const model = group?.models?.includes(effectiveSelection.model)
      ? effectiveSelection.model
      : (group?.models?.[0] ?? effectiveSelection.model);
    applySelection(providerId, group?.id ?? groupId, model);
  };

  // 完成自动回执：服务端巡检完成/催促/停滞事件经 window 事件送达，追加为一条助手回合。
  useEffect(() => {
    const handler = (event: Event) => {
      if (!settingsModeRef.current) return; // 普通模式不污染助手历史，回执仍由服务端收件箱留存
      const detail = (event as CustomEvent<{ threadId?: string; kind?: string; detail?: string }>).detail;
      if (!detail?.detail) return;
      const seq = settingsSeqRef.current++;
      setSettingsTurns((current) => [...current, {
        id: `setting-assistant-receipt-${seq}`,
        threadId: "setting-assistant",
        status: "completed",
        items: [{ id: `setting-assistant-receipt-item-${seq}`, type: "agentMessage", text: detail.detail } as WorkbenchTurn["items"][number]],
      }]);
      setSettingsHistory((current) => [...current, { role: "assistant", content: detail.detail ?? "" }]);
    };
    window.addEventListener("cxu:setting-assistant-receipt", handler);
    return () => window.removeEventListener("cxu:setting-assistant-receipt", handler);
  }, []);

  // 实时舰队行：轮询编排派工状态（运行中在前），回执事件到达时立即刷新一拍。
  const [dispatchFleet, setDispatchFleet] = useState<DispatchFleetItem[]>([]);
  const [boardEntries, setBoardEntries] = useState<SideChatBoardEntry[]>([]);
  const [helpAnchorEl, setHelpAnchorEl] = useState<HTMLElement | null>(null);
  const [cliAnchorEl, setCliAnchorEl] = useState<HTMLElement | null>(null);
  const [boardAnchorEl, setBoardAnchorEl] = useState<HTMLElement | null>(null);
  const [boardHandoffOnly, setBoardHandoffOnly] = useState(() => {
    try { return window.localStorage.getItem("cxu.sidechat.boardHandoffOnly") === "1"; } catch { return false; }
  });
  const setBoardHandoffOnlyPersisted = (next: boolean) => {
    setBoardHandoffOnly(next);
    try { window.localStorage.setItem("cxu.sidechat.boardHandoffOnly", next ? "1" : "0"); } catch { /* ignore */ }
  };
  const fetchOrchestrationStatus = async (): Promise<{ dispatches: DispatchFleetItem[]; inboxPeek: string; board: SideChatBoardEntry[] } | null> => {
    if (!settingAssistantToken) return null;
    try {
      const response = await fetch("/api/codex/orchestration/status", { headers: { "x-codex-ui-token": settingAssistantToken } });
      if (!response.ok) return null;
      const body = (await response.json().catch(() => null)) as { data?: { dispatches?: DispatchFleetItem[]; inboxPeek?: string; board?: SideChatBoardEntry[] } } | null;
      if (!body?.data) return null;
      return { dispatches: Array.isArray(body.data.dispatches) ? body.data.dispatches : [], inboxPeek: typeof body.data.inboxPeek === "string" ? body.data.inboxPeek : "", board: Array.isArray(body.data.board) ? body.data.board : [] };
    } catch {
      return null; // 状态轮询失败静默，下个周期重试
    }
  };
  useEffect(() => {
    if (!settingAssistantToken) { setDispatchFleet([]); setBoardEntries([]); return; }
    let cancelled = false;
    let inFlight = false;
    const refresh = async () => {
      if (inFlight) return;
      inFlight = true;
      try {
        const status = await fetchOrchestrationStatus();
        if (!cancelled && status) { setDispatchFleet(status.dispatches); setBoardEntries(status.board); }
      } finally {
        inFlight = false;
      }
    };
    void refresh();
    const timer = setInterval(() => { void refresh(); }, 4000);
    const onReceipt = () => { void refresh(); };
    window.addEventListener("cxu:setting-assistant-receipt", onReceipt);
    return () => { cancelled = true; clearInterval(timer); window.removeEventListener("cxu:setting-assistant-receipt", onReceipt); };
    // fetchOrchestrationStatus 随 token 变化即可，不列入依赖避免轮询重建。
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [settingAssistantToken]);

  return (
    <Box
      data-testid="sidechat-panel"
      sx={{
        height: "100%",
        minWidth: 0,
        minHeight: 0,
        display: "flex",
        flexDirection: "row",
        borderLeft: "1px solid",
        borderColor: "divider",
        bgcolor: (theme) => alpha(theme.palette.background.default, theme.palette.mode === "dark" ? 0.7 : 0.96)
      }}
    >
      {activeTab ? (
        <Box
          data-testid="sidechat-agent-rail"
          sx={{
            width: 54,
            flex: "0 0 54px",
            minHeight: 0,
            borderRight: "1px solid",
            borderColor: "divider",
            display: "flex",
            flexDirection: "column",
            alignItems: "center",
            gap: 0.75,
            py: 1,
            overflowY: "auto"
          }}
        >
          <Tooltip title={t("sidechat.ownPage")} placement="right">
            <ButtonBase
              data-testid="sidechat-rail-own"
              aria-label={t("sidechat.ownLabel")}
              aria-pressed={!takeoverPage && !groupChatActive}
              onClick={() => { setGroupChatActive(false); setTakeoverModePersisted(false); setRailChildThreadId(null); }}
              sx={{
                width: 44,
                py: 0.75,
                borderRadius: 2,
                display: "flex",
                flexDirection: "column",
                alignItems: "center",
                gap: 0.25,
                bgcolor: !takeoverPage && !groupChatActive ? "action.selected" : "transparent",
                color: "text.secondary",
                "&:hover": { bgcolor: "action.hover" }
              }}
            >
              <CliBackendIcon cliBackend={ownCliBackend} size={20} />
              <Typography variant="caption" sx={{ fontSize: 10, lineHeight: 1.2 }}>{t("sidechat.title")}</Typography>
            </ButtonBase>
          </Tooltip>
          <Tooltip title={t("sidechat.groupTitle")} placement="right">
            <ButtonBase
              data-testid="sidechat-rail-group"
              aria-label={t("sidechat.groupTitle")}
              aria-pressed={groupChatActive}
              onClick={() => { setGroupChatActive(true); setTakeoverModePersisted(false); setSettingsModeBoth(false); setRailChildThreadId(null); }}
              sx={{ width: 44, py: 0.75, borderRadius: 2, display: "flex", flexDirection: "column", alignItems: "center", gap: 0.25, bgcolor: groupChatActive ? "action.selected" : "transparent", color: "text.secondary", "&:hover": { bgcolor: "action.hover" } }}
            >
              <Box sx={{ position: "relative", display: "inline-flex" }}>
                <GroupsIcon sx={{ fontSize: 21 }} />
                {commandCenterGroup.members.length > 0 ? <Box component="span" sx={{ position: "absolute", right: -5, top: -4, minWidth: 13, height: 13, borderRadius: "50%", px: 0.25, bgcolor: "primary.main", color: "primary.contrastText", fontSize: 9, lineHeight: "13px", textAlign: "center" }}>{commandCenterGroup.members.length}</Box> : null}
              </Box>
              <Typography variant="caption" sx={{ fontSize: 9, lineHeight: 1.2 }}>{t("sidechat.groupShort")}</Typography>
            </ButtonBase>
          </Tooltip>
          {activeThreadSummary ? (
            <Tooltip title={t("sidechat.takeoverTooltip", { backend: activeThreadCliBackend ?? "" })} placement="right">
              <ButtonBase
                data-testid="sidechat-rail-takeover"
                aria-label={t("sidechat.takeoverLabel")}
                aria-pressed={takeoverMode && !childPage}
                onClick={() => { setGroupChatActive(false); setSettingsModeBoth(false); setTakeoverModePersisted(true); setRailChildThreadId(null); }}
                sx={{
                  width: 44,
                  py: 0.75,
                  borderRadius: 2,
                  display: "flex",
                  flexDirection: "column",
                  alignItems: "center",
                  gap: 0.25,
                  bgcolor: takeoverMode && !childPage ? "action.selected" : "transparent",
                  color: "text.secondary",
                  "&:hover": { bgcolor: "action.hover" }
                }}
              >
                <Box sx={{ position: "relative", display: "inline-flex" }}>
                  <CliBackendIcon cliBackend={activeThreadCliBackend ?? "mini"} size={20} />
                  {targetRunningTurn ? (
                    <Box component="span" sx={{ position: "absolute", right: -3, top: -3, width: 7, height: 7, borderRadius: "50%", bgcolor: "success.main", animation: "sidechat-rail-pulse 1.6s ease-in-out infinite", "@keyframes sidechat-rail-pulse": { "0%, 100%": { opacity: 1 }, "50%": { opacity: 0.25 } } }} />
                  ) : null}
                </Box>
                <Typography variant="caption" sx={{ fontSize: 10, lineHeight: 1.2 }}>{t("sidechat.takeover")}</Typography>
              </ButtonBase>
            </Tooltip>
          ) : null}
          {(railChildPages ?? []).map((page) => {
            const selected = railChildThreadId === page.threadId;
            const pageRunning = [...page.turns].reverse().some((turn) => isRunningTurnStatus(turn.status));
            return (
              <Tooltip key={page.threadId} title={t("sidechat.childAgentTooltip", { label: page.label, backend: page.cliBackend })} placement="right">
                <ButtonBase
                  data-testid={`sidechat-rail-child-${page.threadId}`}
                  aria-label={t("sidechat.childAgentLabel", { label: page.label })}
                  aria-pressed={selected}
                  onClick={() => { setGroupChatActive(false); setRailChildThreadId(page.threadId); }}
                  sx={{
                    width: 44,
                    py: 0.75,
                    borderRadius: 2,
                    display: "flex",
                    flexDirection: "column",
                    alignItems: "center",
                    gap: 0.25,
                    bgcolor: selected ? "action.selected" : "transparent",
                    color: "text.secondary",
                    "&:hover": { bgcolor: "action.hover" }
                  }}
                >
                  <Box sx={{ position: "relative", display: "inline-flex" }}>
                    <CliBackendIcon cliBackend={page.cliBackend} size={20} />
                    {pageRunning ? (
                      <Box component="span" sx={{ position: "absolute", right: -3, top: -3, width: 7, height: 7, borderRadius: "50%", bgcolor: "success.main" }} />
                    ) : null}
                  </Box>
                  <Typography variant="caption" noWrap sx={{ fontSize: 10, lineHeight: 1.2, maxWidth: 44 }}>{page.label}</Typography>
                </ButtonBase>
              </Tooltip>
            );
          })}
          {commandCenterGroup.members.map((member) => {
            const memberPage = railChildPages?.find((page) => page.threadId === member.threadId);
            const running = memberPage ? [...memberPage.turns].reverse().some((turn) => isRunningTurnStatus(turn.status)) : false;
            const selected = groupChatActive && groupMemberPage?.id === member.id;
            return (
              <Tooltip key={member.id} title={t("sidechat.groupMemberTooltip", { name: member.name, backend: member.cliBackend })} placement="right">
                <ButtonBase
                  data-testid={`sidechat-rail-group-member-${member.id}`}
                  aria-label={member.name}
                  aria-pressed={selected}
                  onClick={() => { setGroupChatActive(true); setRailChildThreadId(member.threadId); onOpenTaskThread(member.threadId); }}
                  sx={{ width: 44, py: 0.5, borderRadius: 2, display: "flex", flexDirection: "column", alignItems: "center", gap: 0.2, bgcolor: selected ? "action.selected" : "transparent", color: "text.secondary", "&:hover": { bgcolor: "action.hover" } }}
                >
                  <Box sx={{ position: "relative", display: "inline-flex" }}>
                    <CliBackendIcon cliBackend={member.cliBackend} size={20} />
                    {running ? <Box component="span" sx={{ position: "absolute", right: -3, top: -3, width: 7, height: 7, borderRadius: "50%", bgcolor: "success.main" }} /> : null}
                  </Box>
                  <Typography variant="caption" noWrap sx={{ fontSize: 9, lineHeight: 1.2, maxWidth: 44 }}>{member.name}</Typography>
                </ButtonBase>
              </Tooltip>
            );
          })}
          {/* 左侧 rail 只显示当前指挥中心对话（自身/接管/子代理，见上方）与本对话历史交流过的后端；
              未用过的后端不在此常显，切换统一走 composer 底部的 CLI 切换器。 */}
          {cliBackendOptions?.some((option) => option.value !== ownCliBackend && Object.prototype.hasOwnProperty.call(activeTab.backendThreadIds ?? {}, option.value)) ? (
            <>
              <Box sx={{ width: 32, borderTop: "1px solid", borderColor: "divider", my: 0.25 }} />
              {cliBackendOptions.map((option) => {
                const visited = Object.prototype.hasOwnProperty.call(activeTab.backendThreadIds ?? {}, option.value);
                const isOwn = option.value === ownCliBackend;
                if (isOwn || !visited) return null;
                return (
                  <Tooltip
                    key={option.value}
                    title={option.enabled ? t("sidechat.visitedBackend", { label: option.label }) : t("sidechat.backendDisabled", { label: option.label })}
                    placement="right"
                  >
                    <span>
                      <ButtonBase
                        data-testid={`sidechat-rail-backend-${option.value}`}
                        aria-label={option.label}
                        disabled={!option.enabled}
                        onClick={() => { setTakeoverModePersisted(false); setRailChildThreadId(null); onTabCliBackendChange?.(activeTab.id, option.value); }}
                        sx={{
                          width: 44,
                          py: 0.5,
                          borderRadius: 2,
                          display: "flex",
                          flexDirection: "column",
                          alignItems: "center",
                          gap: 0.25,
                          opacity: option.enabled ? 1 : 0.3,
                          color: "text.secondary",
                          "&:hover": { bgcolor: "action.hover" }
                        }}
                      >
                        <CliBackendIcon cliBackend={option.value} size={18} />
                        <Typography variant="caption" noWrap sx={{ fontSize: 9, lineHeight: 1.2, maxWidth: 44 }}>{option.label}</Typography>
                      </ButtonBase>
                    </span>
                  </Tooltip>
                );
              })}
            </>
          ) : null}
        </Box>
      ) : null}
      <Box
        sx={{
          flex: 1,
          minWidth: 0,
          minHeight: 0,
          display: "grid",
          gridTemplateRows: activeTab ? "minmax(0, 1fr) auto" : "minmax(0, 1fr)"
        }}
      >
      <Box
        data-testid="sidechat-transcript"
        sx={{
          minHeight: 0,
          overflow: "hidden",
          display: "flex",
          flexDirection: "column",
          bgcolor: (theme) => alpha(theme.palette.background.default, theme.palette.mode === "dark" ? 0.2 : 0.1)
        }}
      >
        {groupChatActive ? (
          <CommandCenterGroupChat
            group={commandCenterGroup}
            openThreads={openTaskTabs}
            currentUserIsAdmin={currentUserIsAdmin}
            activeThreadId={activeThreadId ?? null}
            activeMemberId={groupMemberPage?.id}
            t={t}
            onOpenThread={onOpenTaskThread}
          />
        ) : !activeTab ? null : sideRows.length === 0 && !error ? (
          <Box sx={{ display: "grid", placeItems: "center", minHeight: 220, textAlign: "center" }}>
            <Stack spacing={1} alignItems="center">
              <ChatBubbleOutlineIcon sx={{ fontSize: 30, color: "text.disabled" }} />
              <Typography variant="body2" color="text.secondary" sx={{ whiteSpace: "pre-line" }}>
                {takeoverPage
                  ? (childPage ? t("sidechat.emptyChild") : t("sidechat.emptyTakeover"))
                  : settingsMode
                    ? t("sidechat.emptySettings")
                    : t("sidechat.emptyOwn")}
              </Typography>
              <Stack direction="row" spacing={0.75} flexWrap="wrap" useFlexGap justifyContent="center" sx={{ maxWidth: 560 }} data-testid="sidechat-example-chips">
                {COMMAND_CENTER_EXAMPLES.slice(0, 5).map((example) => (
                  <Chip key={example} label={example} variant="outlined" clickable onClick={() => sendExamplePrompt(example)} sx={{ maxWidth: 520, height: "auto", py: 0.5, "& .MuiChip-label": { whiteSpace: "normal" } }} />
                ))}
              </Stack>
              <Typography variant="caption" color="text.secondary">{t("sidechat.helpHint")}</Typography>
            </Stack>
          </Box>
        ) : (
          <ChatWaterfall
            rows={sideRows}
            t={t}
            resetKey={`${activeTab.id}:${childPage ? `child:${childPage.threadId}` : takeoverMode ? "takeover" : settingsMode ? "settings" : "own"}`}
            before={error ? (
              <Paper variant="outlined" sx={{ p: 1.25, borderColor: "error.main", color: "error.main" }}>
                <Typography variant="body2">{error}</Typography>
              </Paper>
            ) : undefined}
          />
        )}
      </Box>

      {activeTab && !groupChatActive && (
        <Box
          sx={{
            px: { xs: 1, sm: 2 },
            pb: { xs: 1, sm: 1.75 },
            pt: 1,
            bgcolor: (theme) => alpha(theme.palette.background.default, theme.palette.mode === "dark" ? 0.24 : 0.1)
          }}
        >
          {dispatchFleet.length > 0 ? (
            <Stack direction="row" spacing={0.5} alignItems="center" flexWrap="wrap" useFlexGap sx={{ width: "min(860px, 100%)", mx: "auto", mb: 1 }} data-testid="sidechat-dispatch-fleet">
              <Typography variant="caption" color="text.secondary" sx={{ mr: 0.25 }}>{t("sidechat.fleetWorking")}</Typography>
              {[...dispatchFleet].sort((a, b) => (a.status === "dispatched" ? 0 : 1) - (b.status === "dispatched" ? 0 : 1) || b.createdAt - a.createdAt).slice(0, 8).map((d) => {
                const running = d.status === "dispatched";
                const modelShort = (d.model ?? "").split("/").pop() ?? "";
                return (
                  <Tooltip key={d.id} title={`${d.cliBackend} · ${d.model ?? "?"} · ${d.status}${d.threadId ? `\n${d.threadId}` : ""}`}>
                    <Chip
                      size="small"
                      variant="outlined"
                      data-testid={`sidechat-dispatch-${d.id}`}
                      icon={<CliBackendIcon cliBackend={d.cliBackend} size={14} />}
                      label={`${d.cliBackend}${modelShort ? ` · ${modelShort}` : ""}`}
                      sx={{
                        opacity: running ? 1 : 0.55,
                        "& .MuiChip-icon": { ml: 0.5, mr: -0.25 },
                        ...(running ? { "& .MuiChip-label": { fontWeight: 600 } } : {}),
                      }}
                    />
                  </Tooltip>
                );
              })}
              {dispatchFleet.some((d) => d.status === "dispatched") ? (
                <Box component="span" sx={{ width: 7, height: 7, borderRadius: "50%", bgcolor: "success.main", animation: "sidechat-fleet-pulse 1.6s ease-in-out infinite", "@keyframes sidechat-fleet-pulse": { "0%, 100%": { opacity: 1 }, "50%": { opacity: 0.25 } } }} data-testid="sidechat-dispatch-running-dot" />
              ) : null}
            </Stack>
          ) : null}
          {activeThreadSummary ? (
            <Stack direction="row" spacing={0.75} alignItems="center" flexWrap="wrap" useFlexGap sx={{ width: "min(860px, 100%)", mx: "auto", mb: 1 }}>
              {activeThreadCliBackend ? <CliBackendIcon cliBackend={activeThreadCliBackend} size={16} label={`CLI: ${activeThreadCliBackend}`} /> : null}
              <Chip size="small" variant="outlined" label={`${t("sidechat.currentThread")} · ${activeThreadSummary}`} data-testid="sidechat-active-thread-chip" />
              <ButtonBase
                data-testid="sidechat-inject-context"
                onClick={handleInjectActiveThreadContext}
                sx={{ fontSize: 12, color: "primary.main", px: 0.75 }}
              >
                {t("sidechat.injectContext")}
              </ButtonBase>
              <ButtonBase
                data-testid="sidechat-forward-to-active"
                disabled={(!activeTab.draft.trim() && !(activeTab.attachments?.length)) || !onForwardToActiveThread}
                onClick={() => {
                  const text = activeTab.draft.trim();
                  const attachments = activeTab.attachments ?? [];
                  if (!text && attachments.length === 0) return;
                  void forwardDraftToActive(text, attachments);
                }}
                sx={{ fontSize: 12, color: "primary.main", px: 0.75, opacity: (activeTab.draft.trim() || activeTab.attachments?.length) ? 1 : 0.4 }}
              >
                {t("sidechat.forwardToActive")}
              </ButtonBase>
              {takeoverPage ? (
                <>
                  <Chip
                    size="small"
                    color="primary"
                    data-testid="sidechat-takeover-active-chip"
                    label={childPage ? `子代理 · ${childPage.label}` : activeThreadDisplayMode === "tui" ? t("sidechat.takeoverChipTui") : t("sidechat.takeoverChip")}
                    onDelete={() => { setTakeoverModePersisted(false); setRailChildThreadId(null); }}
                    deleteIcon={<CloseIcon data-testid="sidechat-takeover-release" />}
                    title={t("sidechat.takeoverChipTitle")}
                  />
                </>
              ) : (
                <ButtonBase
                  data-testid="sidechat-takeover-toggle"
                  disabled={!onForwardToActiveThread}
                  onClick={() => { setTakeoverModePersisted(true); setRailChildThreadId(null); }}
                  title={t("sidechat.takeoverToggleTitle")}
                  sx={{ fontSize: 12, color: "primary.main", px: 0.75, fontWeight: 600 }}
                >
                  {t("sidechat.takeoverToggle")}
                </ButtonBase>
              )}
            </Stack>
          ) : null}
          <Paper
            variant="outlined"
            sx={{
              width: "min(860px, 100%)",
              mx: "auto",
              minHeight: 146,
              display: "grid",
              gridTemplateRows: "minmax(76px, 1fr) auto auto",
              borderRadius: 3,
              overflow: "hidden",
              bgcolor: "background.paper",
              boxShadow: (theme) => theme.customShadows?.z8
            }}
          >
            <TextField
              fullWidth
              multiline
              variant="standard"
              minRows={2}
              maxRows={6}
              value={activeTab.draft}
              disabled={settingsMode ? !settingAssistantToken : (!connected || !engineReady)}
              placeholder={takeoverPage
                ? (childPage ? t("sidechat.placeholderChild") : activeThreadDisplayMode === "tui" ? t("sidechat.placeholderTakeoverTui") : t("sidechat.placeholderTakeover"))
                : settingsMode
                  ? t("sidechat.placeholderSettings")
                  : t("sidechat.placeholderOwn")}
              inputProps={{ "aria-label": t("sidechat.input") }}
              InputProps={{ disableUnderline: true }}
              onChange={(event) => onDraftChange(activeTab.id, event.target.value)}
              onPaste={(event) => {
                if (settingsMode && !takeoverPage) return; // 设置模式不接收附件（助手通道无附件），避免孤儿附件
                const files = Array.from(event.clipboardData.files);
                if (files.length > 0) {
                  event.preventDefault();
                  onAttachFiles(activeTab.id, files);
                }
              }}
              onKeyDown={(event) => {
                // 与网页版 Composer 一致：运行中按 Escape 停止当前回合（接管页停的是目标对话的回合）。
                if (event.key === "Escape" && takeoverPage && targetRunningTurn) {
                  event.preventDefault();
                  if (childPage) onStopThread?.(childPage.threadId, targetRunningTurn.id);
                  else onStopActiveThread?.();
                  return;
                }
                if (event.key === "Escape" && running && activeTab && onStop) {
                  event.preventDefault();
                  onStop(activeTab.id);
                  return;
                }
                // 回车发送（Shift+回车换行；Ctrl/Cmd+回车同样发送）。
                if (event.key === "Enter" && !event.shiftKey && canSend) {
                  event.preventDefault();
                  submitDraft();
                }
              }}
              sx={{
                px: 2,
                pt: 1.75,
                "& textarea": { fontSize: 15, lineHeight: 1.55 }
              }}
            />
            {(activeTab.attachments?.length || activeTab.generatedImages?.length) ? (
              <Stack direction="row" spacing={0.75} sx={{ px: 2, pb: 1, flexWrap: "wrap", rowGap: 0.75 }}>
                {(activeTab.attachments ?? []).map((attachment) => (
                  <Chip
                    key={attachment.id}
                    size="small"
                    icon={<AttachFileIcon />}
                    label={attachment.name}
                    onDelete={() => onRemoveAttachment(activeTab.id, attachment.id)}
                  />
                ))}
                {(activeTab.generatedImages ?? []).map((image) => (
                  <Box
                    key={image.id}
                    component="img"
                    src={image.url}
                    alt={image.prompt ?? "generated image"}
                    sx={{ width: 96, height: 96, objectFit: "cover", borderRadius: 1.5, border: "1px solid", borderColor: "divider" }}
                  />
                ))}
              </Stack>
            ) : null}
            <Stack direction="row" alignItems="center" spacing={0.75} sx={{ px: 1.25, py: 1 }}>
              <Tooltip title={settingsMode ? t("sidechat.settingsModeOn") : t("sidechat.settingsModeOff")}>
                <span>
                  <IconButton
                    size="small"
                    aria-label="Setting assistant mode"
                    data-testid="sidechat-settings-toggle"
                    disabled={!settingAssistantToken || settingsBusy}
                    onClick={() => setSettingsModeBoth(!settingsModeRef.current)}
                    sx={settingsMode ? { color: "primary.main", bgcolor: "action.selected" } : undefined}
                  >
                    <TuneIcon fontSize="small" />
                  </IconButton>
                </span>
              </Tooltip>
              <Tooltip title={t("sidechat.webSearch")}>
                <span>
                  <IconButton
                    size="small"
                    aria-label="Web search"
                    data-testid="sidechat-websearch-toggle"
                    disabled={!activeTab || settingsMode || takeoverPage}
                    onClick={() => activeTab && onToggleWebSearch?.(activeTab.id)}
                    sx={activeTab?.webSearch ? { color: "primary.main", bgcolor: "action.selected" } : undefined}
                  >
                    <PublicIcon fontSize="small" />
                  </IconButton>
                </span>
              </Tooltip>
              <Tooltip title={t("sidechat.createImage")}>
                <span>
                  <IconButton
                    size="small"
                    aria-label="Create image"
                    data-testid="sidechat-create-image"
                    disabled={!activeTab || !activeTab.draft.trim() || Boolean(activeTab.imageBusy) || settingsMode}
                    onClick={() => activeTab && onCreateImage?.(activeTab.id)}
                  >
                    <ImageIcon fontSize="small" />
                  </IconButton>
                </span>
              </Tooltip>
              <Tooltip title={t("sidechat.helpTooltip")}>
                <IconButton
                  size="small"
                  aria-label="Command center help"
                  data-testid="sidechat-help-button"
                  onClick={(event) => setHelpAnchorEl(event.currentTarget)}
                >
                  <HelpOutlineIcon fontSize="small" />
                </IconButton>
              </Tooltip>
              <Popover
                open={Boolean(helpAnchorEl)}
                anchorEl={helpAnchorEl}
                onClose={() => setHelpAnchorEl(null)}
                anchorOrigin={{ vertical: "top", horizontal: "left" }}
                transformOrigin={{ vertical: "bottom", horizontal: "left" }}
              >
                <Box sx={{ p: 2, width: 360, maxWidth: "90vw", maxHeight: "70vh", overflow: "auto" }} data-testid="sidechat-help-popover">
                  <Typography variant="subtitle2" sx={{ mb: 1 }}>{t("sidechat.helpTitle")}</Typography>
                  <Stack spacing={0.75} sx={{ mb: 1.5 }}>
                    {COMMAND_CENTER_EXAMPLES.map((example) => (
                      <Chip key={example} label={example} variant="outlined" clickable onClick={() => sendExamplePrompt(example)} sx={{ justifyContent: "flex-start", height: "auto", py: 0.5, "& .MuiChip-label": { whiteSpace: "normal" } }} />
                    ))}
                  </Stack>
                  <Typography variant="body2" color="text.secondary" sx={{ whiteSpace: "pre-line" }}>{COMMAND_CENTER_HELP_TEXT}</Typography>
                </Box>
              </Popover>
              <Tooltip title={t("sidechat.boardTooltip")}>
                <IconButton
                  size="small"
                  aria-label="Command center board"
                  data-testid="sidechat-board-button"
                  onClick={(event) => setBoardAnchorEl(event.currentTarget)}
                >
                  <DashboardIcon fontSize="small" />
                </IconButton>
              </Tooltip>
              <Popover
                open={Boolean(boardAnchorEl)}
                anchorEl={boardAnchorEl}
                onClose={() => setBoardAnchorEl(null)}
                anchorOrigin={{ vertical: "top", horizontal: "left" }}
                transformOrigin={{ vertical: "bottom", horizontal: "left" }}
              >
                <Box sx={{ p: 2, width: 420, maxWidth: "92vw", maxHeight: "70vh", overflow: "auto" }} data-testid="sidechat-board-popover">
                  <Typography variant="subtitle2" sx={{ mb: 1 }}>{t("sidechat.boardTitle")}</Typography>
                  {boardEntries.length === 0 ? (
                    <Typography variant="body2" color="text.secondary">{t("sidechat.boardEmpty")}</Typography>
                  ) : (
                    <Stack spacing={1}>
                      {boardEntries.map((entry) => (
                        <Stack key={entry.id} direction="row" spacing={1} alignItems="flex-start">
                          <CliBackendIcon cliBackend={entry.authorBackend === "指挥中心" ? "mini" : entry.authorBackend} size={16} />
                          <Box sx={{ minWidth: 0 }}>
                            <Typography variant="body2" sx={{ fontWeight: 600 }}>{entry.title}</Typography>
                            <Typography variant="caption" color="text.secondary">{entry.kind} · {entry.authorBackend}{entry.threadId ? ` · thread=${entry.threadId.slice(0, 8)}…` : ""} · {new Date(entry.createdAt).toLocaleString()}</Typography>
                            {entry.body ? <Typography variant="body2" color="text.secondary" sx={{ whiteSpace: "pre-line" }}>{entry.body}</Typography> : null}
                          </Box>
                        </Stack>
                      ))}
                    </Stack>
                  )}
                </Box>
              </Popover>
              <Tooltip title="Attach file">
                <IconButton
                  size="small"
                  aria-label="Attach file"
                  data-testid="sidechat-attach"
                  disabled={!connected || (settingsMode && !takeoverPage)}
                  onClick={() => { fileInputRef.current?.click(); }}
                >
                  <AttachFileIcon fontSize="small" />
                </IconButton>
              </Tooltip>
              <input
                ref={fileInputRef}
                type="file"
                multiple
                hidden
                aria-label={t("sidechat.attach")}
                onChange={(event) => {
                  const files = event.target.files ? Array.from(event.target.files) : [];
                  event.target.value = "";
                  if (activeTab && files.length > 0) onAttachFiles(activeTab.id, files);
                }}
              />
              {/* 与网页版 Composer 相同的权限按钮：圆形图标选择器，长提示只在悬停/下拉里出现。 */}
              <Tooltip
                disableInteractive
                title={[permissionPresetDisplayLabel(displayPermission, t), permissionPresetDisplayDescription(displayPermission, t)].filter(Boolean).join(" - ")}
              >
                <FormControl
                  size="small"
                  sx={{
                    flex: "0 0 36px",
                    width: 36,
                    "& .MuiOutlinedInput-root": {
                      width: 36,
                      height: 36,
                      borderRadius: "50%",
                      bgcolor: (theme) => alpha(theme.palette.background.paper, 0.94),
                      boxShadow: "0 6px 16px rgba(15, 23, 42, 0.08)",
                      "& fieldset": {
                        borderColor: (theme) => alpha(theme.palette.text.primary, theme.palette.mode === "dark" ? 0.22 : 0.16)
                      }
                    },
                    "& .MuiSelect-select": {
                      display: "flex",
                      alignItems: "center",
                      justifyContent: "center",
                      p: "0 !important"
                    },
                    "& .MuiSelect-icon": { display: "none" }
                  }}
                >
                  <Select
                    value={displayPermission}
                    data-testid="sidechat-permission-select"
                    aria-label={t("settings.session.permissionPreset")}
                    disabled={controlsDisabled || !connected || !onPermissionChange}
                    onChange={(event) => {
                      if (activeTab) onPermissionChange?.(activeTab.id, event.target.value as PermissionPresetId);
                    }}
                    renderValue={(value) => {
                      const preset = permissionPresets.find((entry) => entry.id === value);
                      return (
                        <PanToolAltIcon
                          aria-label={preset?.label ?? value}
                          sx={{
                            fontSize: 18,
                            color: preset?.id === "dangerBypass" ? "text.secondary" : preset?.severity === "warning" ? "warning.main" : "text.secondary"
                          }}
                        />
                      );
                    }}
                  >
                    {permissionPresets.map((preset) => (
                      <MenuItem key={preset.id} value={preset.id} data-testid={`sidechat-permission-option-${preset.id}`}>
                        <Stack spacing={0.25} sx={{ minWidth: 0 }}>
                          <Typography variant="body2" sx={{ fontWeight: 800 }}>
                            {permissionPresetDisplayLabel(preset.id, t)}
                          </Typography>
                          <Typography variant="caption" color="text.secondary" sx={{ whiteSpace: "normal" }}>
                            {permissionPresetDisplayDescription(preset.id, t)}
                          </Typography>
                        </Stack>
                      </MenuItem>
                    ))}
                  </Select>
                </FormControl>
              </Tooltip>
              <Box sx={{ flex: 1, minWidth: 8 }} />
              {cliBackendOptions && cliBackendOptions.length > 0 ? (
                <>
                  <Tooltip title={takeoverPage ? t("sidechat.cliTooltipTakeover") : t("sidechat.cliTooltip")}>
                    <ButtonBase
                      data-testid="sidechat-cli-switcher-button"
                      disabled={takeoverPage}
                      onClick={(event) => setCliAnchorEl(event.currentTarget)}
                      sx={{ display: "inline-flex", alignItems: "center", gap: 0.5, px: 0.75, py: 0.5, color: "text.secondary" }}
                    >
                      {/* 接管时输入发往当前对话，图标/名称显示接管目标 CLI，避免误以为在对指挥中心自己的 CLI 说话。 */}
                      <CliBackendIcon cliBackend={switcherBackend} size={16} />
                      <Typography variant="caption" noWrap sx={{ maxWidth: { xs: 64, sm: 110 } }}>
                        {cliBackendOptions.find((o) => o.value === switcherBackend)?.label ?? switcherBackend}
                      </Typography>
                      {!takeoverPage ? <ArrowDropDownIcon fontSize="small" sx={{ ml: -0.5 }} /> : null}
                    </ButtonBase>
                  </Tooltip>
                  <Popover
                    open={Boolean(cliAnchorEl)}
                    anchorEl={cliAnchorEl}
                    onClose={() => setCliAnchorEl(null)}
                    anchorOrigin={{ vertical: "top", horizontal: "right" }}
                    transformOrigin={{ vertical: "bottom", horizontal: "right" }}
                  >
                    <Box sx={{ p: 1, width: 260, maxWidth: "92vw", maxHeight: "60vh", overflow: "auto" }} data-testid="sidechat-cli-switcher-popover">
                      <Typography variant="subtitle2" sx={{ px: 1, py: 0.5 }}>{t("sidechat.cliSwitcherTitle")}</Typography>
                      {cliBackendOptions.map((option) => {
                        const selected = switcherBackend === option.value;
                        return (
                          <ButtonBase
                            key={option.value}
                            data-testid={`sidechat-cli-option-${option.value}`}
                            disabled={!option.enabled}
                            onClick={() => { onTabCliBackendChange?.(activeTab.id, option.value); setCliAnchorEl(null); }}
                            title={option.enabled ? t("sidechat.cliSwitchTo", { label: option.label }) : t("sidechat.cliDisabledInTopBar", { label: option.label })}
                            sx={{ display: "flex", alignItems: "center", gap: 1, width: "100%", px: 1, py: 0.75, borderRadius: 1, justifyContent: "flex-start", opacity: option.enabled ? (selected ? 1 : 0.85) : 0.4, bgcolor: selected ? "action.selected" : "transparent", fontWeight: selected ? 700 : 400 }}
                          >
                            <CliBackendIcon cliBackend={option.value} size={16} />
                            <Typography variant="body2" sx={{ flex: 1, textAlign: "left" }}>{option.label}</Typography>
                            {selected ? <Typography variant="caption" color="primary.main">{t("sidechat.cliCurrent")}</Typography> : null}
                          </ButtonBase>
                        );
                      })}
                      <Stack direction="row" alignItems="center" spacing={0.75} sx={{ px: 1, pt: 0.75 }}>
                        <Switch size="small" checked={boardHandoffOnly} onChange={(event) => setBoardHandoffOnlyPersisted(event.target.checked)} inputProps={{ "aria-label": t("sidechat.handoffOnlyLabel") }} />
                        <Typography variant="caption" color="text.secondary">{t("sidechat.handoffOnlyHint")}</Typography>
                      </Stack>
                      <Typography variant="caption" color="text.secondary" sx={{ display: "block", px: 1, pt: 0.5 }}>
                        {t("sidechat.handoffDigestHint")}
                      </Typography>
                    </Box>
                  </Popover>
                </>
              ) : null}
            </Stack>
            {/* 网页版 RuntimeControlSet 精简版：渠道/分组树 + 模型 + 推理强度；隐藏安全设置、SA-VM、JEV、省钱、群组等无关按钮。 */}
            <Stack
              direction="row"
              alignItems="center"
              spacing={0.75}
              flexWrap="wrap"
              useFlexGap
              sx={{ px: 1.25, pb: 1 }}
              data-testid="sidechat-runtime-controls"
            >
              {hasRelayCatalog ? (
                <>
                  <Box sx={controlsDisabled ? { opacity: 0.45, pointerEvents: "none" } : undefined}>
                    <TopBarRelayTreeSelector
                      providers={relayProviders}
                      activeProviderId={displaySelection.providerId}
                      activeGroupId={displaySelection.groupId}
                      cliBackend={effectiveCliBackend as CliBackend}
                      kiro={effectiveCliBackend === "kiro"}
                      t={t}
                      onActivateProvider={async (providerId) => { selectProviderGroup(providerId); }}
                      onSelectGroup={async (providerId, groupId) => { selectProviderGroup(providerId, groupId); }}
                      onSelectOfficialAgy={() => applySelection("agy-official", "default", effectiveSelection.model || "gemini-4-neon")}
                      onSelectOfficialGrok={() => selectProviderGroup("grok-official")}
                      onSelectAgyLaunch={() => selectProviderGroup("agy-launch", "default")}
                    />
                  </Box>
                  {!(effectiveCliBackend === "kiro" && (!displaySelection.providerId || displaySelection.providerId === TUI_NATIVE_PROVIDERS.kiro)) ? (
                    <Box sx={controlsDisabled ? { opacity: 0.45, pointerEvents: "none" } : undefined}>
                      <ComposerModelSelect
                        selectedModel={displaySelection.model}
                        models={selectionModels}
                        activeGroupId={displaySelection.groupId}
                        freebuffSession={null}
                        t={t}
                        onChange={(model) => applySelection(effectiveSelection.providerId ?? "", effectiveSelection.groupId, model)}
                      />
                    </Box>
                  ) : null}
                </>
              ) : (
                <Typography variant="caption" color="text.secondary" noWrap sx={{ maxWidth: { xs: 116, sm: 210 } }}>
                  {modelLabel || "Model"}
                </Typography>
              )}
              <Button
                size="small"
                variant="outlined"
                startIcon={<TuneIcon />}
                aria-label={t("app.reasoningStrength")}
                data-testid="sidechat-reasoning-button"
                disabled={controlsDisabled || !connected}
                onClick={(event) => setReasoningAnchorEl(event.currentTarget)}
                sx={{ height: 32, minWidth: 98, px: 1, whiteSpace: "nowrap" }}
              >
                {displayReasoningLabel}
              </Button>
              <Popover
                open={Boolean(reasoningAnchorEl)}
                anchorEl={reasoningAnchorEl}
                onClose={() => setReasoningAnchorEl(null)}
                anchorOrigin={{ vertical: "top", horizontal: "left" }}
                transformOrigin={{ vertical: "bottom", horizontal: "left" }}
                PaperProps={{ sx: { width: 320, p: 2, mb: 0.75 } }}
              >
                <Stack spacing={1.5} data-testid="sidechat-reasoning-popover">
                  <Stack direction="row" alignItems="center" spacing={1}>
                    <TuneIcon fontSize="small" />
                    <Box sx={{ flex: 1 }}>
                      <Typography variant="subtitle2" sx={{ fontWeight: 800 }}>
                        {t("app.reasoningStrength")}
                      </Typography>
                      <Typography variant="caption" color="text.secondary">
                        {t(reasoningOptions.length === 0 ? "app.reasoningModelManagedHint" : "app.reasoningSentAs")}
                      </Typography>
                    </Box>
                    <Chip size="small" label={displayReasoningLabel} />
                  </Stack>
                  {reasoningOptions.length > 0 && (
                    <Slider
                      value={reasoningIndex}
                      min={0}
                      max={Math.max(0, reasoningOptions.length - 1)}
                      step={1}
                      marks={reasoningOptions.map((option, index) => {
                        const translationKey = `settings.codex.option.${option.value.trim().toLowerCase()}`;
                        const translatedLabel = t(translationKey);
                        return { value: index, label: translatedLabel === translationKey ? option.label : translatedLabel };
                      })}
                      onChange={(_: Event, value: number | number[]) => {
                        const index = Array.isArray(value) ? value[0] : value;
                        const next = reasoningOptions[index ?? 0];
                        if (next && activeTab) onReasoningChange?.(activeTab.id, next.value);
                      }}
                      sx={{ mx: 1 }}
                    />
                  )}
                  <Typography variant="body2" color="text.secondary">
                    {selectedReasoning?.description ?? t("app.reasoningDescription")}
                  </Typography>
                </Stack>
              </Popover>
              <Box sx={{ flex: 1, minWidth: 8 }} />
              {(running || (takeoverPage && targetRunningTurn)) ? (
                <Tooltip title={t("composer.stop")}>
                  <span>
                    <IconButton
                      color="error"
                      aria-label={t("composer.stop")}
                      data-testid="sidechat-stop-button"
                      disabled={childPage ? !onStopThread : takeoverPage ? !onStopActiveThread : !onStop}
                      onClick={() => {
                        if (childPage) onStopThread?.(childPage.threadId, targetRunningTurn?.id ?? "");
                        else if (takeoverPage) onStopActiveThread?.();
                        else if (activeTab) onStop?.(activeTab.id);
                      }}
                      sx={{
                        width: 40,
                        height: 40,
                        bgcolor: (theme) => alpha(theme.palette.error.main, theme.palette.mode === "dark" ? 0.24 : 0.12),
                        color: "error.main",
                        border: "1px solid",
                        borderColor: (theme) => alpha(theme.palette.error.main, 0.38),
                        "&:hover": {
                          bgcolor: (theme) => alpha(theme.palette.error.main, theme.palette.mode === "dark" ? 0.32 : 0.18)
                        }
                      }}
                    >
                      <StopIcon fontSize="small" />
                    </IconButton>
                  </span>
                </Tooltip>
              ) : null}
              <Tooltip title={t("sidechat.send")}>
                <span>
                  <IconButton
                    color="primary"
                    aria-label={t("sidechat.send")}
                    data-testid="sidechat-send-button"
                    disabled={!canSend}
                    onClick={submitDraft}
                    sx={{
                      width: 40,
                      height: 40,
                      bgcolor: (theme) => theme.palette.mode === "dark" ? theme.palette.primary.main : "#111827",
                      color: "#fff",
                      boxShadow: "0 8px 18px rgba(15, 23, 42, 0.18)",
                      "&:hover": {
                        bgcolor: (theme) => theme.palette.mode === "dark" ? theme.palette.primary.dark : "#020617"
                      },
                      "&.Mui-disabled": {
                        bgcolor: "action.disabledBackground",
                        color: "action.disabled"
                      }
                    }}
                  >
                    <ArrowUpwardIcon fontSize="small" />
                  </IconButton>
                </span>
              </Tooltip>
            </Stack>
          </Paper>
        </Box>
      )}
      </Box>
    </Box>
  );
}

