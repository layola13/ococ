export const PERFORMANCE_PRESSURE_EVENT = "codex-ultra:performance-pressure";

export type PerformancePressureDetail = { pressured: boolean };

let performancePressured = false;
const pressureSources = new Map<string, boolean>();

export function prefersReducedMotion(): boolean {
  if (typeof window === "undefined") return false;
  return window.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches ?? false;
}

export function addPerformancePressureListener(listener: (pressured: boolean) => void): () => void {
  if (typeof window === "undefined") {
    listener(performancePressured);
    return () => {};
  }
  const handler = (event: Event) => {
    listener(Boolean((event as CustomEvent<PerformancePressureDetail>).detail?.pressured));
  };
  window.addEventListener(PERFORMANCE_PRESSURE_EVENT, handler);
  listener(performancePressured);
  return () => window.removeEventListener(PERFORMANCE_PRESSURE_EVENT, handler);
}

export function announcePerformancePressure(pressured: boolean): void {
  setPerformancePressureSource("fps", pressured);
}

export function setPerformancePressureSource(source: string, pressured: boolean): void {
  if (pressured) pressureSources.set(source, true);
  else pressureSources.delete(source);
  const next = pressureSources.size > 0;
  if (performancePressured === next) return;
  // Commit state before dispatching so a throwing listener or a runtime that
  // rejects the event can never leave `performancePressured` inconsistent with
  // `pressureSources`, and never propagate out of this setter.
  performancePressured = next;
  if (typeof document === "undefined" || typeof window === "undefined") return;
  document.documentElement.dataset.performancePressure = String(next);
  // Construct the event with the window's own constructor when available; the
  // global `CustomEvent` may not produce an Event the window accepts.
  const CustomEventCtor = typeof window.CustomEvent === "function"
    ? window.CustomEvent
    : (typeof CustomEvent === "function" ? CustomEvent : null);
  if (!CustomEventCtor) return;
  let event: Event;
  try {
    event = new CustomEventCtor(PERFORMANCE_PRESSURE_EVENT, { detail: { pressured: next } }) as Event;
  } catch {
    return;
  }
  try {
    window.dispatchEvent(event);
  } catch {
    /* dispatch must not break pressure state or the caller */
  }
}

/** Test-only: clear every pressure source and reset the flag without dispatching. */
export function resetPerformancePressureSourcesForTest(): void {
  pressureSources.clear();
  performancePressured = false;
  if (typeof document !== "undefined") delete document.documentElement.dataset.performancePressure;
}

export function isPerformancePressured(): boolean {
  return performancePressured;
}
