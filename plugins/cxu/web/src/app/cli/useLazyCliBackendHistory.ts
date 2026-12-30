import { useCallback, useRef } from "react";
import type { CliBackend } from "@codex-ui/shared";
import type { HistoryBackendFilter } from "../../history/HistorySidebar";

/**
 * Backends whose history listing loads lazily on first history panel activation.
 */
export type LazyCliHistoryBackend = HistoryBackendFilter;

export const LAZY_CLI_HISTORY_BACKENDS: readonly LazyCliHistoryBackend[] = [
  "mini",
  "codex",
  "claude",
  "codebuddy",
  "agy",
  "auggie",
  "cline",
  "command-code",
  "grok",
  "muse",
  "pi",
  "freehand",
  "opencode",
  "opencode-v2",
  "kilo",
  "kiro",
  "copilot",
];


export function isLazyCliHistoryBackend(value: unknown): value is LazyCliHistoryBackend {
  return typeof value === "string" && (LAZY_CLI_HISTORY_BACKENDS as readonly string[]).includes(value);
}

/**
 * Decides whether the lazy history effect should trigger a backend-scoped load.
 * Keeps startup idle while the history panel is closed and avoids duplicate
 * requests while a backend is loaded, in-flight, or already searched for the query.
 */
export function shouldLazyLoadHistoryBackend(input: {
  historyPanelOpen: boolean;
  connected: boolean;
  historyLoading: boolean;
  backend: HistoryBackendFilter;
  searchTerm: string;
  isLoaded: (backend: HistoryBackendFilter) => boolean;
  isInFlight: (backend: HistoryBackendFilter) => boolean;
  lastSearchedTerm: (backend: HistoryBackendFilter) => string | undefined;
}): boolean {
  if (!input.historyPanelOpen || !input.connected || input.historyLoading) {
    return false;
  }
  const { backend } = input;
  if (input.isLoaded(backend) || input.isInFlight(backend)) {
    return false;
  }
  const trimmedSearch = input.searchTerm.trim();
  if (trimmedSearch && input.lastSearchedTerm(backend) === trimmedSearch) {
    return false;
  }
  return true;
}

/**
 * Owns loaded/in-flight/search tracking per lazily-listed backend.
 * Nothing loads until the user opens the history list, at which point only the
 * active CLI backend's first page is fetched.
 */
export function useLazyCliBackendHistory() {
  const loadedBackendsRef = useRef(new Set<HistoryBackendFilter>());
  const inFlightBackendsRef = useRef(new Set<HistoryBackendFilter>());
  const lastAttemptAtByBackendRef = useRef<Partial<Record<HistoryBackendFilter, number>>>({});
  const searchedTermsByBackendRef = useRef<Partial<Record<HistoryBackendFilter, string>>>({});

  const isHistoryBackendLoaded = useCallback((backend: HistoryBackendFilter): boolean => {
    return loadedBackendsRef.current.has(backend);
  }, []);

  const markHistoryBackendLoaded = useCallback((backend: CliBackend | string | null | undefined) => {
    if (isLazyCliHistoryBackend(backend)) {
      loadedBackendsRef.current.add(backend);
    }
  }, []);

  const getLastSearchedTerm = useCallback((backend: HistoryBackendFilter): string | undefined => {
    return searchedTermsByBackendRef.current[backend];
  }, []);

  const markHistoryBackendSearched = useCallback((backend: CliBackend | string | null | undefined, searchTerm: string) => {
    const trimmed = searchTerm.trim();
    if (trimmed && isLazyCliHistoryBackend(backend)) {
      searchedTermsByBackendRef.current[backend] = trimmed;
    }
  }, []);

  return {
    loadedBackendsRef,
    inFlightBackendsRef,
    lastAttemptAtByBackendRef,
    isHistoryBackendLoaded,
    markHistoryBackendLoaded,
    getLastSearchedTerm,
    markHistoryBackendSearched,
  };
}
