import { useCallback, useEffect, type Dispatch, type MutableRefObject, type SetStateAction } from "react";
import type { SplitViewState, WorkspaceLayoutState } from "../../taskTabs";
import { shouldLazyLoadHistoryBackend, useLazyCliBackendHistory } from "../cli/useLazyCliBackendHistory";
import type { HistoryBackendFilter } from "../../history/HistorySidebar";
import type { CliBackend } from "@codex-ui/shared";
import { loadAllThreads, loadHistoryThreadById, mergeListedThreadsWithOptimistic, mergeThreadLists, renameThreadAcrossCatalogs } from "../threads/threadCatalog";
import { extractThreadIdSearch, filterHistoryThreads } from "../../historySearch";
import { errorMessage } from "./appUtils";
import type { ThreadEntry } from "../../state/codexClient";
import type { appReducer } from "../../app/appReducer";
import type { ClientState, CodexSocketClient } from "../../state/codexClient";
import type { TranslateFn } from "../../i18n";

const LAZY_HISTORY_RETRY_COOLDOWN_MS = 5000;

export function useThreadsHistory(input: {
  state: ClientState;
  dispatch: Dispatch<Parameters<typeof appReducer>[1]>;
  client: CodexSocketClient;
  t: TranslateFn;
  historyPanelOpen: boolean;
  historySearchTerm: string;
  historySearchTermRef: MutableRefObject<string>;
  historyLoadRequestRef: MutableRefObject<number>;
  historyFullyLoadedRef: MutableRefObject<boolean>;
  initialHistoryListStartedRef: MutableRefObject<boolean>;
  allHistoryThreadsRef: MutableRefObject<ClientState["threads"]>;
  includeAutomationHistoryRef: MutableRefObject<boolean>;
  historyLoading: boolean;
  historyBackendFilter: HistoryBackendFilter;
  setHistoryLoading: Dispatch<SetStateAction<boolean>>;
  setHistoryInitialized: Dispatch<SetStateAction<boolean>>;
  setHistoryLoadProgress: Dispatch<SetStateAction<{ value: number; label: string } | null>>;
  setSplitView: Dispatch<SetStateAction<SplitViewState | null>>;
  setWorkspaceLayout: Dispatch<SetStateAction<WorkspaceLayoutState | null>>;
  setWelcomeDismissed: Dispatch<SetStateAction<boolean>>;
  discardThreadGoal: (threadId: string) => void;
  optimisticThreadIdsRef: MutableRefObject<Set<string>>;
  splitMutationEpochRef: MutableRefObject<number>;
}) {
  const {
    state,
    dispatch,
    client,
    t,
    historyPanelOpen,
    historySearchTerm,
    historySearchTermRef,
    historyLoadRequestRef,
    historyFullyLoadedRef,
    initialHistoryListStartedRef,
    allHistoryThreadsRef,
    includeAutomationHistoryRef,
    historyLoading,
    historyBackendFilter,
    setHistoryLoading,
    setHistoryInitialized,
    setHistoryLoadProgress,
    setSplitView,
    setWorkspaceLayout,
    setWelcomeDismissed,
    discardThreadGoal,
    optimisticThreadIdsRef,
    splitMutationEpochRef,
  } = input;
  const {
    inFlightBackendsRef,
    lastAttemptAtByBackendRef,
    isHistoryBackendLoaded,
    markHistoryBackendLoaded,
    getLastSearchedTerm,
    markHistoryBackendSearched,
  } = useLazyCliBackendHistory();
  const loadHistory = useCallback(
    async (searchTerm: string = historySearchTermRef.current, options: { cliBackend?: HistoryBackendFilter } = {}) => {
      const requestId = ++historyLoadRequestRef.current;
      initialHistoryListStartedRef.current = true;
      let listedPages = 0;
      const setProgress = (value: number, label: string) => {
        if (requestId === historyLoadRequestRef.current) {
          setHistoryLoadProgress({ value, label });
        }
      };
      setHistoryLoading(true);
      setProgress(6, t("history.progressStarting"));
      try {
        const trimmedSearch = searchTerm.trim();
        const cachedThreads = allHistoryThreadsRef.current;
        const incAuto = includeAutomationHistoryRef.current;
        const directThreadId = extractThreadIdSearch(trimmedSearch);
        const onListPage = () => {
          listedPages += 1;
          setProgress(Math.min(72, 18 + listedPages * 6), t("history.progressListing"));
        };
        // When searching, load all pages to ensure search results are complete.
        // When no search term, load only first page for fast lazy load.
        // A lazy backend scope loads just that backend; its results merge into
        // whatever other backends already have instead of replacing them.
        const [loadedThreads, directThread] = await Promise.all([
          loadAllThreads(client, {
            includeAutomationHistory: incAuto,
            onProgress: onListPage,
            firstPageOnly: !trimmedSearch,
            searchTerm: trimmedSearch,
            ...(options.cliBackend ? { cliBackend: options.cliBackend } : {})
          }),
          directThreadId ? loadHistoryThreadById(client, directThreadId) : Promise.resolve<ClientState["threads"][number] | null>(null)
        ]);
        if (requestId !== historyLoadRequestRef.current) return;
        const allThreads = options.cliBackend ? mergeThreadLists(cachedThreads, loadedThreads) : loadedThreads;
        setProgress(84, t("history.progressMerging"));
        // Mark as fully loaded if we loaded with search term (all pages).
        // A backend-scoped load only covers one tab, never the whole history.
        if (trimmedSearch && !options.cliBackend) {
          historyFullyLoadedRef.current = true;
        }
        if (options.cliBackend) {
          if (trimmedSearch) {
            markHistoryBackendSearched(options.cliBackend, trimmedSearch);
          } else {
            markHistoryBackendLoaded(options.cliBackend);
          }
        }
        if (!trimmedSearch) {
          const reconciledThreads = mergeListedThreadsWithOptimistic(allThreads, allHistoryThreadsRef.current, optimisticThreadIdsRef.current);
          allHistoryThreadsRef.current = reconciledThreads;
          dispatch({ type: "threads", threads: reconciledThreads });
          return;
        }
        const directThreads = directThread ? [directThread] : [];
        allHistoryThreadsRef.current = mergeListedThreadsWithOptimistic(
          mergeThreadLists(allThreads, directThreads),
          allHistoryThreadsRef.current,
          optimisticThreadIdsRef.current
        );
        dispatch({
          type: "threads",
          threads: mergeThreadLists(
            directThreads,
            filterHistoryThreads(allHistoryThreadsRef.current, trimmedSearch),
            allHistoryThreadsRef.current.filter((thread: ClientState["threads"][number]) => optimisticThreadIdsRef.current.has(thread.id))
          )
        });
      } finally {
        if (requestId === historyLoadRequestRef.current) {
          setHistoryInitialized(true);
          setHistoryLoadProgress({ value: 100, label: t("history.progressDone") });
          setHistoryLoading(false);
          window.setTimeout(() => {
            if (requestId === historyLoadRequestRef.current) {
              setHistoryLoadProgress(null);
            }
          }, 320);
        }
      }
    },
    [client, markHistoryBackendLoaded, markHistoryBackendSearched, t]
  );

  // Lazy per-CLI history: nothing loads at startup until the user opens the
  // history panel. When opened (or when switching backend tabs while open),
  // fetch only the active CLI backend's first page.
  const trimmedHistorySearch = historySearchTerm.trim();
  useEffect(() => {
    const backend = historyBackendFilter;
    if (!shouldLazyLoadHistoryBackend({
      historyPanelOpen,
      connected: state.connected,
      historyLoading,
      backend,
      searchTerm: trimmedHistorySearch,
      isLoaded: isHistoryBackendLoaded,
      isInFlight: (target) => inFlightBackendsRef.current.has(target),
      lastSearchedTerm: getLastSearchedTerm,
    })) {
      return;
    }
    const attempt = () => {
      if (!shouldLazyLoadHistoryBackend({
        historyPanelOpen,
        connected: state.connected,
        historyLoading: false,
        backend,
        searchTerm: historySearchTermRef.current,
        isLoaded: isHistoryBackendLoaded,
        isInFlight: (target) => inFlightBackendsRef.current.has(target),
        lastSearchedTerm: getLastSearchedTerm,
      })) {
        return;
      }
      lastAttemptAtByBackendRef.current[backend] = Date.now();
      inFlightBackendsRef.current.add(backend);
      void loadHistory(historySearchTermRef.current, { cliBackend: backend })
        .catch((error: unknown) => console.warn(`[history] ${backend} listing failed`, error))
        .finally(() => {
          inFlightBackendsRef.current.delete(backend);
        });
    };
    const sinceLastAttempt = Date.now() - (lastAttemptAtByBackendRef.current[backend] ?? 0);
    if (sinceLastAttempt < LAZY_HISTORY_RETRY_COOLDOWN_MS) {
      const timer = window.setTimeout(attempt, LAZY_HISTORY_RETRY_COOLDOWN_MS - sinceLastAttempt);
      return () => window.clearTimeout(timer);
    }
    attempt();
    return undefined;
  }, [
    getLastSearchedTerm,
    historyBackendFilter,
    historyLoading,
    historyPanelOpen,
    isHistoryBackendLoaded,
    loadHistory,
    state.connected,
    trimmedHistorySearch,
  ]);

  const applyHistoryThreads = useCallback((threads: ClientState["threads"]) => {
    allHistoryThreadsRef.current = threads;
    const searchTerm = historySearchTermRef.current;
    dispatch({ type: "threads", threads: searchTerm.trim() ? filterHistoryThreads(threads, searchTerm) : threads });
  }, []);

  const renameCliBackendFor = useCallback(
    (threadId: string): CliBackend | undefined => {
      const existing = [...allHistoryThreadsRef.current, ...state.threads].find((thread: ClientState["threads"][number]) => thread.id === threadId);
      return existing?.cliBackend;
    },
    [state.threads]
  );

  const renameHistoryThread = useCallback(
    async (threadId: string, name: string) => {
      const normalized = name.trim();
      if (!normalized) {
        return;
      }
      try {
        await client.rpc("thread/name/set", { threadId, name: normalized });
        applyHistoryThreads(renameThreadAcrossCatalogs(allHistoryThreadsRef.current, state.threads, threadId, normalized, renameCliBackendFor(threadId)));
      } catch (error) {
        dispatch({ type: "error", message: errorMessage("Rename history thread", error) });
        throw error;
      }
    },
    [applyHistoryThreads, client, renameCliBackendFor, state.threads]
  );

  const archiveHistoryThread = useCallback(
    async (threadId: string) => {
      try {
        await client.rpc("thread/archive", { threadId });
        applyHistoryThreads(allHistoryThreadsRef.current.filter((thread: ThreadEntry) => thread.id !== threadId));
        if (state.activeThreadId === threadId) {
          splitMutationEpochRef.current += 1;
          setWorkspaceLayout(null);
          setSplitView(null);
          setWelcomeDismissed(false);
          dispatch({ type: "newConversation" });
        }
      } catch (error) {
        dispatch({ type: "error", message: errorMessage("Archive history thread", error) });
        throw error;
      }
    },
    [applyHistoryThreads, client, state.activeThreadId]
  );

  const deleteHistoryThread = useCallback(
    async (threadId: string) => {
      try {
        await client.rpc("thread/delete", { threadId });
        applyHistoryThreads(allHistoryThreadsRef.current.filter((thread: ThreadEntry) => thread.id !== threadId));
        discardThreadGoal(threadId);
        if (state.activeThreadId === threadId) {
          splitMutationEpochRef.current += 1;
          setWorkspaceLayout(null);
          setSplitView(null);
          setWelcomeDismissed(false);
          dispatch({ type: "newConversation" });
        }
      } catch (error) {
        dispatch({ type: "error", message: errorMessage("Delete history thread", error) });
        throw error;
      }
    },
    [applyHistoryThreads, client, discardThreadGoal, state.activeThreadId]
  );

  return {
    renameCliBackendFor,
    loadHistory,
    applyHistoryThreads,
    renameHistoryThread,
    archiveHistoryThread,
    deleteHistoryThread,
    isHistoryBackendLoaded,
    markHistoryBackendLoaded,
  };
}
