import { useSyncExternalStore, type ReactNode } from "react";
import { createPortal } from "react-dom";

type TuiToolbar = {
  host: HTMLElement;
  sa: string;
  jev: string;
  open: (kind: "sa" | "jev", anchor: HTMLElement) => void;
};

const slots = new Map<string, TuiToolbar>();
const listeners = new Set<() => void>();
const notify = () => listeners.forEach((listener) => listener());
function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => { listeners.delete(listener); };
}

export function bindTuiToolbar(threadId: string, slot: TuiToolbar) {
  slots.set(threadId, slot);
  notify();
  return () => {
    if (slots.get(threadId) !== slot) return;
    slots.delete(threadId);
    notify();
  };
}

export function useTuiToolbar(threadId?: string | null) {
  return useSyncExternalStore(subscribe, () => threadId ? slots.get(threadId) : undefined, () => undefined);
}

export function renderSessionTools(slot: TuiToolbar | undefined, controls: ReactNode) {
  return slot ? createPortal(controls, slot.host) : controls;
}
