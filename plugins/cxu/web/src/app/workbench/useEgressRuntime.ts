import { useCallback, useEffect, useRef, useState } from "react";
import type { EgressSettingsView } from "@codex-ui/shared";
import {
  fetchEgressSettings,
  selectEgressExit,
  updateEgressSettings,
} from "../../state/codexClient";

export interface EgressRuntime {
  view: EgressSettingsView | null;
  busy: boolean;
  error: string | null;
  refresh: () => Promise<void>;
  select: (ip: string) => Promise<void>;
  switchSubscription: (id: string) => Promise<void>;
  toggle: (enabled: boolean) => Promise<void>;
}

export function useEgressRuntime(token: string | null | undefined, enabled = true): EgressRuntime {
  const [view, setView] = useState<EgressSettingsView | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const tokenRef = useRef(token);
  tokenRef.current = token;

  const refresh = useCallback(async () => {
    try {
      const next = await fetchEgressSettings(tokenRef.current ?? "");
      setView(next);
      setError(null);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause));
    }
  }, []);

  useEffect(() => {
    if (!enabled) return;
    void refresh();
    const timer = setInterval(() => void refresh(), 10_000);
    return () => clearInterval(timer);
  }, [enabled, refresh]);

  const run = useCallback(async (work: () => Promise<EgressSettingsView>) => {
    setBusy(true);
    try {
      setView(await work());
      setError(null);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause));
      throw cause;
    } finally {
      setBusy(false);
    }
  }, []);

  const select = useCallback(async (ip: string) => {
    await run(() => selectEgressExit(tokenRef.current ?? "", ip));
  }, [run]);

  const toggle = useCallback(async (nextEnabled: boolean) => {
    await run(() => updateEgressSettings(tokenRef.current ?? "", { enabled: nextEnabled }));
  }, [run]);

  const switchSubscription = useCallback(async (id: string) => {
    await run(() => updateEgressSettings(tokenRef.current ?? "", { activeSubscriptionId: id }));
  }, [run]);

  return { view, busy, error, refresh, select, switchSubscription, toggle };
}
