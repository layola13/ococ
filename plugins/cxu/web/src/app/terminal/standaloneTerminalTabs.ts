import { useSyncExternalStore } from "react";

/**
 * Standalone empty-terminal tabs (navigation bar), mirroring how every CLI
 * conversation gets its own task tab.
 *
 * An empty terminal deliberately creates NO conversation/thread, so it
 * cannot ride the thread-driven task-tab strip. This store gives each one
 * its own client-side tab identity instead: every "new empty terminal"
 * appends a distinct tab (same cwd included) and activates it, tabs stay
 * resident across conversation switches, and closing a tab kills its PTY.
 * The PTY id per tab lives in a side map (not in the tab snapshot) so the
 * strip does not re-render when a shell finishes spawning.
 */
export interface StandaloneTerminalTab {
  id: string;
  cwd: string;
  createdAt: number;
}

export interface StandaloneTerminalTabsSnapshot {
  tabs: readonly StandaloneTerminalTab[];
  activeTabId: string | null;
}

let snapshot: StandaloneTerminalTabsSnapshot = { tabs: [], activeTabId: null };
const listeners = new Set<() => void>();
const ptyIdByTabId = new Map<string, string>();
let sequence = 0;

function emit(): void {
  for (const listener of listeners) listener();
}

function setSnapshot(next: StandaloneTerminalTabsSnapshot): void {
  snapshot = next;
  emit();
}

export function subscribeStandaloneTerminalTabs(listener: () => void): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

export function getStandaloneTerminalTabsSnapshot(): StandaloneTerminalTabsSnapshot {
  return snapshot;
}

export function useStandaloneTerminalTabs(): StandaloneTerminalTabsSnapshot {
  return useSyncExternalStore(subscribeStandaloneTerminalTabs, getStandaloneTerminalTabsSnapshot, getStandaloneTerminalTabsSnapshot);
}

export function createStandaloneTerminalTabId(now: number = Date.now()): string {
  sequence += 1;
  const random = Math.random().toString(36).slice(2, 8);
  return `terminal-tab-${now.toString(36)}-${sequence.toString(36)}-${random}`;
}

/** Append a fresh tab for a new empty terminal and activate it. Never reuses an existing tab/PTY. */
export function openStandaloneTerminalTab(cwd: string, now: number = Date.now()): StandaloneTerminalTab {
  const tab: StandaloneTerminalTab = { id: createStandaloneTerminalTabId(now), cwd, createdAt: now };
  setSnapshot({ tabs: [...snapshot.tabs, tab], activeTabId: tab.id });
  return tab;
}

export function selectStandaloneTerminalTab(tabId: string): StandaloneTerminalTab | null {
  const tab = snapshot.tabs.find((entry) => entry.id === tabId) ?? null;
  if (!tab) return null;
  if (snapshot.activeTabId !== tabId) setSnapshot({ tabs: snapshot.tabs, activeTabId: tabId });
  return tab;
}

/** Stop showing the standalone terminal without removing its tab/shell (e.g. back to WEB or a new chat draft). */
export function deactivateStandaloneTerminalTab(): void {
  if (snapshot.activeTabId !== null) setSnapshot({ tabs: snapshot.tabs, activeTabId: null });
}

export interface CloseStandaloneTerminalTabResult {
  closedTab: StandaloneTerminalTab;
  /** Tab that became active after closing the active one; null when none remains or the closed tab was not active. */
  nextActiveTab: StandaloneTerminalTab | null;
  wasActive: boolean;
}

export function closeStandaloneTerminalTab(tabId: string): CloseStandaloneTerminalTabResult | null {
  const index = snapshot.tabs.findIndex((entry) => entry.id === tabId);
  if (index < 0) return null;
  const closedTab = snapshot.tabs[index]!;
  const wasActive = snapshot.activeTabId === tabId;
  const tabs = snapshot.tabs.filter((entry) => entry.id !== tabId);
  ptyIdByTabId.delete(tabId);
  let nextActiveTab: StandaloneTerminalTab | null = null;
  let activeTabId: string | null = snapshot.activeTabId;
  if (wasActive) {
    // Prefer the tab that slid into the closed slot, else the previous one.
    nextActiveTab = tabs[index] ?? tabs[tabs.length - 1] ?? null;
    activeTabId = nextActiveTab?.id ?? null;
  }
  setSnapshot({ tabs, activeTabId });
  return { closedTab, nextActiveTab, wasActive };
}

export function setStandaloneTerminalPtyId(tabId: string, terminalId: string): void {
  if (tabId && terminalId) ptyIdByTabId.set(tabId, terminalId);
}

export function getStandaloneTerminalPtyId(tabId: string): string | null {
  return ptyIdByTabId.get(tabId) ?? null;
}

export function forgetStandaloneTerminalPtyId(tabId: string, terminalId?: string): void {
  if (!terminalId || ptyIdByTabId.get(tabId) === terminalId) ptyIdByTabId.delete(tabId);
}

/** "Terminal 2" style numbering by position among live tabs; a lone tab stays unnumbered. */
export function standaloneTerminalTabLabel(
  tab: StandaloneTerminalTab,
  tabs: readonly StandaloneTerminalTab[],
  baseLabel: string
): string {
  if (tabs.length <= 1) return baseLabel;
  const index = tabs.findIndex((entry) => entry.id === tab.id);
  return index >= 0 ? `${baseLabel} ${index + 1}` : baseLabel;
}

/** Test/shutdown helper: drop every tab and PTY binding. */
export function resetStandaloneTerminalTabsForTests(): void {
  ptyIdByTabId.clear();
  setSnapshot({ tabs: [], activeTabId: null });
}
