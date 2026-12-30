import { CONTROL_PLANE_INSTRUCTIONS, controlPlaneDynamicToolSpec, type JsonValue } from "@codex-ui/shared";

export { CONTROL_PLANE_INSTRUCTIONS };

/**
 * Append the unified control-plane tool to the dynamic tool list handed to the
 * CLI on thread start / resume / send. Kept here so the four composer hooks
 * stay one-line composition changes.
 */
export function dynamicToolsWithControlPlane(existing: JsonValue[]): JsonValue {
  const base = Array.isArray(existing) ? [...existing] : [];
  if (!base.some((tool) => (tool as { name?: unknown } | null)?.name === "control_plane")) {
    base.push(controlPlaneDynamicToolSpec());
  }
  return base as unknown as JsonValue;
}
