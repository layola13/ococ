import { useCallback, useEffect, useRef, useState, type Dispatch, type SetStateAction } from "react";
import type { PermissionPresetId, ProviderConfig } from "@codex-ui/shared";
import type { SideChatTab } from "../../components/SideChatPanel";
import type { RightWorkspaceTab } from "../../components/RightWorkspacePanel";
import { generateProviderImage, type ComposerImageAttachment } from "../../state/codexClient";
import { applySideChatDuckDefault, parseSideChatModelOverride } from "../sidechat/sideChatDuckDefaults";
import type { ThreadRuntimeSelection } from "../runtime/useThreadRuntimeSelections";

export function useSideChatTabs(input: {
  token: string | null;
  activeWorkspaceCwd: string;
  providers: ProviderConfig[];
  activeProviderId: string | null;
  activeGroupId: string | null;
  selectedModel: string;
  selectionForThread: (threadId: string | null | undefined) => ThreadRuntimeSelection;
  setRightWorkspaceTab: Dispatch<SetStateAction<RightWorkspaceTab>>;
  setRightWorkspaceVisible: Dispatch<SetStateAction<boolean>>;
}) {
  const {
    token,
    activeWorkspaceCwd,
    providers,
    activeProviderId,
    activeGroupId,
    selectedModel,
    selectionForThread,
    setRightWorkspaceTab,
    setRightWorkspaceVisible,
  } = input;
  const state = { token, providers };
  const [sideChatTabs, setSideChatTabs] = useState<SideChatTab[]>(() => [
    {
      id: "sidechat-1",
      title: "Side chat",
      threadId: null,
      draft: "",
      sending: false,
      userMessages: []
    }
  ]);
  const [activeSideChatId, setActiveSideChatId] = useState("sidechat-1");
  const [sideChatError, setSideChatError] = useState<string | null>(null);
  const sideChatSequenceRef = useRef(2);
  const sideChatInFlightRef = useRef(new Set<string>());

  // 指挥中心只有一个常驻对话：没有新建对话入口，重复"新建"只聚焦既有那一个。
  const addSideChatTab = useCallback(() => {
    // updater 必须是纯函数：在外读取当前页签决定聚焦目标，不在 updater 内再 setState。
    const only = sideChatTabs[0];
    if (only) setActiveSideChatId(only.id);
    else setSideChatTabs([{ id: "sidechat-1", title: "Side chat", threadId: null, draft: "", sending: false, userMessages: [] }]);
    setRightWorkspaceTab("sidechat");
    setRightWorkspaceVisible(true);
  }, [sideChatTabs, setRightWorkspaceTab, setRightWorkspaceVisible]);

  // Ctrl+Alt+S 开启指挥中心面板（启动器标注的快捷键）。
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.ctrlKey && event.altKey && !event.metaKey && (event.key === "s" || event.key === "S")) {
        event.preventDefault();
        addSideChatTab();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [addSideChatTab]);

  // 单对话不关闭：关闭动作只清忙碌状态，保留线程与记忆（全局记忆在服务端）。
  const closeSideChatTab = useCallback((tabId: string) => {
    sideChatInFlightRef.current.delete(tabId);
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => (tab.id === tabId ? { ...tab, sending: false } : tab)));
    setActiveSideChatId(tabId);
  }, []);

  const changeSideChatDraft = useCallback((tabId: string, draft: string) => {
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => (tab.id === tabId ? { ...tab, draft } : tab)));
  }, []);

  // Per-tab model override; applies on the next send (send path persists it).
  // 换到不同模型时清掉页签思考强度覆盖（新模型档位可能不支持旧值，回落默认 high/存量值）。
  const changeSideChatModel = useCallback((tabId: string, model: string) => {
    const next = model.trim();
    const nextModel = parseSideChatModelOverride(next)?.model ?? "";
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => {
      if (tab.id !== tabId) return tab;
      const prevModel = parseSideChatModelOverride(tab.modelOverride)?.model ?? "";
      return {
        ...tab,
        modelOverride: next || null,
        reasoningOverride: nextModel && nextModel !== prevModel ? null : tab.reasoningOverride,
      };
    }));
  }, []);

  const changeSideChatReasoning = useCallback((tabId: string, effort: string) => {
    const next = effort.trim();
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => (tab.id === tabId ? { ...tab, reasoningOverride: next || null } : tab)));
  }, []);

  const changeSideChatPermission = useCallback((tabId: string, next: PermissionPresetId) => {
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => (tab.id === tabId ? { ...tab, permissionOverride: next } : tab)));
  }, []);

  const toggleSideChatWebSearch = useCallback((tabId: string) => {
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => (tab.id === tabId ? { ...tab, webSearch: !tab.webSearch } : tab)));
  }, []);

  const removeSideChatAttachment = useCallback((tabId: string, attachmentId: string) => {
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => {
      if (tab.id !== tabId) return tab;
      const remaining = (tab.attachments ?? []).filter((entry) => entry.id !== attachmentId);
      return { ...tab, attachments: remaining };
    }));
  }, []);

  const attachSideChatFiles = useCallback(async (tabId: string, files: File[]) => {
    if (files.length === 0) return;
    const token = state.token;
    const cwd = activeWorkspaceCwd;
    const uploaded: ComposerImageAttachment[] = [];
    for (const file of files) {
      const mediaType = file.type || "application/octet-stream";
      const isImage = mediaType.startsWith("image/");
      let path: string | undefined;
      try {
      if (token) {
        const form = new FormData();
        form.set("file", file);
        form.set("cwd", cwd);
        const response = await fetch("/api/attachments/upload", {
          method: "POST",
          headers: { "x-codex-ui-token": token },
          body: form
        });
        if (!response.ok) {
          throw new Error(`Attachment upload failed (${response.status})`);
        }
        const body = await response.json().catch(() => ({})) as { path?: string };
        path = body.path;
      }
      uploaded.push({
        id: typeof crypto.randomUUID === "function" ? crypto.randomUUID() : `${file.name}-${Date.now()}-${Math.random()}`,
        name: file.name,
        url: path ?? "",
        size: file.size,
        mediaType,
        kind: isImage ? "image" : "file",
        path
      });
      } catch (error) {
        setSideChatError(`附件上传失败：${file.name}（${error instanceof Error ? error.message : String(error)}）`);
      }
    }
    setSideChatTabs((current: SideChatTab[]) => current.map((tab: SideChatTab) => (
      tab.id === tabId ? { ...tab, attachments: [...(tab.attachments ?? []), ...uploaded] } : tab
    )));
  }, [state.token, activeWorkspaceCwd]);

  const createSideChatImage = useCallback(async (tabId: string) => {
    const tab = sideChatTabs.find((entry: SideChatTab) => entry.id === tabId);
    if (!tab) return;
    const prompt = tab.draft.trim();
    if (!prompt || tab.imageBusy) return;
    const token = state.token;
    if (!token) return;
    setSideChatTabs((current: SideChatTab[]) => current.map((entry: SideChatTab) => (entry.id === tabId ? { ...entry, imageBusy: true } : entry)));
    try {
      const baseSelection = tab.threadId ? selectionForThread(tab.threadId) : selectionForThread(null);
      const duckSelected = tab.threadId ? baseSelection : applySideChatDuckDefault(baseSelection, state.providers);
      const parsedOverride = parseSideChatModelOverride(tab.modelOverride);
      const providerId = parsedOverride?.providerId ?? duckSelected.providerId ?? activeProviderId ?? "";
      const groupId = parsedOverride?.groupId ?? duckSelected.groupId ?? activeGroupId ?? "";
      const model = parsedOverride?.model ?? duckSelected.model ?? selectedModel;
      const result = await generateProviderImage(token, {
        providerId, groupId, prompt, model,
        requestId: `sidechat-${tabId}-${Date.now()}`
      });
      const images = (result.data ?? []).map((entry, index) => ({
        id: `sidechat-img-${Date.now()}-${index}`,
        url: entry.url ?? entry.savedPath ?? (entry.b64Json ? `data:${entry.mediaType ?? "image/png"};base64,${entry.b64Json}` : ""),
        prompt
      })).filter((entry) => Boolean(entry.url));
      setSideChatTabs((current: SideChatTab[]) => current.map((entry: SideChatTab) => (
        entry.id === tabId ? { ...entry, imageBusy: false, generatedImages: [...(entry.generatedImages ?? []), ...images] } : entry
      )));
    } catch (error) {
      setSideChatTabs((current: SideChatTab[]) => current.map((entry: SideChatTab) => (entry.id === tabId ? { ...entry, imageBusy: false } : entry)));
      setSideChatError(`图片生成失败：${error instanceof Error ? error.message : String(error)}`);
    }
  }, [sideChatTabs, state.providers, state.token, activeProviderId, activeGroupId, selectedModel, selectionForThread]);
  return {
    sideChatTabs,
    setSideChatTabs,
    activeSideChatId,
    setActiveSideChatId,
    sideChatError,
    setSideChatError,
    sideChatSequenceRef,
    sideChatInFlightRef,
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
  };
}
