import type { JsonValue } from "@codex-ui/shared";

/**
 * Dynamic tool spec for the runtime task scheduler. The model calls
 * `schedule_task` from conversation context; the server intercepts it and
 * persists the task. Available on all platforms.
 */
export function scheduleTaskDynamicToolSpec(): JsonValue {
  return {
    type: "function",
    name: "schedule_task",
    description:
      "Create, list, enable/disable, run-now, update, inspect runs, or delete a timed task from the conversation. " +
      "Use 'create' with ONE of: everySeconds (interval, e.g. 3600), a 5-field cron 'minute hour day month weekday' (e.g. '0 9 * * *', optional timezone), " +
      "or a ONE-SHOT time via atMs (epoch ms) / at (ISO string) / delaySeconds — one-shots fire once then disable themselves; never use everySeconds=3600 to mean 'in 1 hour'. " +
      "Plus 'prompt' (what the agent should do when it fires) and optional 'name', 'threadId', 'maxRuns', 'timeoutMs'. " +
      "Fired turns run in a fresh isolated thread; results are published as scheduled_task/completed|failed events (owner-scoped) and stored in run history (action=runs).",
    inputSchema: {
      type: "object",
      additionalProperties: false,
      required: ["action"],
      properties: {
        action: {
          type: "string",
          enum: ["create", "list", "enable", "disable", "run", "delete", "update", "runs"],
          description: "Operation to perform"
        },
        name: { type: "string", description: "Short task name (for create/update)" },
        prompt: { type: "string", description: "Instruction to execute when the task fires (for create/update)" },
        everySeconds: { type: "number", description: "Interval in seconds (30..2592000); alternative to cron/atMs" },
        cron: { type: "string", description: "5-field cron expression, e.g. '0 9 * * *'; alternative to everySeconds; ranges/steps/?/JAN/MON names supported, DOM+DOW both restricted = OR" },
        atMs: { type: "number", description: "One-shot fire time as epoch ms (must be future)" },
        at: { type: "string", description: "One-shot fire time as ISO string" },
        delaySeconds: { type: "number", description: "One-shot delay from now in seconds (1..2592000)" },
        timezone: { type: "string", description: "IANA timezone for cron (default server local time)" },
        maxRuns: { type: "number", description: "Stop after this many runs" },
        timeoutMs: { type: "number", description: "Per-fire turn timeout in ms (1000..3600000)" },
        enabled: { type: "boolean", description: "update: enable/disable" },
        threadId: { type: "string", description: "Optional source/event thread id (must belong to caller; fired turns run in a fresh isolated thread)" },
        route: { type: "object", description: "Optional complete route override { cliBackend, providerId, groupId, model, cwd? } for create/update; update route=null clears override", additionalProperties: true },
        taskId: { type: "string", description: "Task id (for enable/disable/run/delete/update/runs)" }
      }
    }
  } as unknown as JsonValue;
}

export const SCHEDULE_TASK_INSTRUCTIONS =
  "TIMED TASKS: you can create background timed tasks with the `schedule_task` tool when the user asks to be reminded, to do something periodically, or at a specific time. " +
  "For a specific time use atMs/at/delaySeconds (one-shot, fires once then disables) — do NOT use everySeconds=3600 for 'in 1 hour'. " +
  "Prefer `everySeconds` for simple intervals (e.g. 3600 = hourly) and cron for wall-clock schedules (optional timezone). " +
  "List tasks with action=list; inspect history with action=runs; edit with action=update; cancel with action=delete. Results arrive as scheduled_task/completed|failed events.";

/** Merge schedule_task into an existing dynamicTools array (or create one). */
export function withScheduleTask(existing: JsonValue[] | undefined): JsonValue {
  const base = Array.isArray(existing) ? [...existing] : [];
  if (!base.some((t) => (t as any)?.name === "schedule_task")) {
    base.push(scheduleTaskDynamicToolSpec());
  }
  const devSuffix = `\n\n${SCHEDULE_TASK_INSTRUCTIONS}`;
  return { tools: base, developerInstructions: devSuffix } as unknown as JsonValue;
}
