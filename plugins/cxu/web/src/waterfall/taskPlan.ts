import type { WorkbenchTurn } from "../state/codexClient";
import { orderWorkbenchItems, orderWorkbenchTurns } from "../state/workbenchTimeline";

export type TaskPlanStepStatus = "pending" | "inProgress" | "completed";

export type TaskPlanStep = {
  id: string;
  text: string;
  status: TaskPlanStepStatus;
};

export type TaskPlan = {
  sourceKey: string;
  explanation?: string;
  steps: TaskPlanStep[];
};

export function latestTaskPlan(turns: WorkbenchTurn[], threadId: string | null): TaskPlan | null {
  if (!threadId) {
    return null;
  }

  const orderedTurns = orderWorkbenchTurns(turns.filter((turn) => turn.threadId === threadId));
  for (let turnIndex = orderedTurns.length - 1; turnIndex >= 0; turnIndex -= 1) {
    const turn = orderedTurns[turnIndex];
    if (!turn) continue;
    const items = orderWorkbenchItems(turn.items);
    for (let itemIndex = items.length - 1; itemIndex >= 0; itemIndex -= 1) {
      const item = items[itemIndex];
      if (!item || item.type !== "plan") continue;
      const payload = isRecord(item.payload) ? item.payload : null;
      const rawPlan = payload && Array.isArray(payload.plan) ? payload.plan : null;
      const steps = rawPlan
        ? rawPlan
          .map((entry, stepIndex) => {
            const record = isRecord(entry) ? entry : null;
            const text = record ? stringValue(record.step) ?? stringValue(record.text) : undefined;
            return text
              ? { id: `${item.id}:${stepIndex}`, text, status: normalizeTaskPlanStatus(record?.status) } satisfies TaskPlanStep
              : null;
          })
          .filter((step): step is TaskPlanStep => Boolean(step))
        // History-loaded Codex plan items only carry their rendered text, not
        // the structured plan array. Parse the checklist back so reopening a
        // conversation keeps the todo panel populated instead of empty.
        : parsePlanStepsFromText(item.text).map((step, stepIndex) => ({
          id: `${item.id}:${stepIndex}`,
          text: step.text,
          status: step.status
        }));
      if (steps.length > 0) {
        return {
          sourceKey: `${threadId}:${turn.id}:${item.id}`,
          explanation: stringValue(payload?.explanation),
          steps
        };
      }
    }
  }
  return null;
}

/**
 * Parse a rendered plan checklist ("- [x] done", "- [ ] next _(in progress)_").
 * Shared by the todo panel and the waterfall plan row so both agree on what a
 * plan means when only its Markdown text is available.
 */
export function parsePlanStepsFromText(text: string): Array<{ text: string; status: TaskPlanStepStatus }> {
  const steps: Array<{ text: string; status: TaskPlanStepStatus }> = [];
  for (const line of text.split(/\r?\n/)) {
    const match = line.match(/^\s*[-*]\s+\[([ xX])\]\s+(.*)$/);
    if (!match) continue;
    const label = match[2]!.replace(/\s*_\((in progress)\)_$/i, "").trim();
    if (!label) continue;
    if (match[1] !== " ") {
      steps.push({ text: label, status: "completed" });
    } else {
      steps.push({ text: label, status: /in progress/i.test(line) ? "inProgress" : "pending" });
    }
  }
  return steps;
}

function normalizeTaskPlanStatus(value: unknown): TaskPlanStepStatus {
  const normalized = typeof value === "string" ? value.replace(/[_-]+/g, "").toLowerCase() : "";
  if (normalized === "completed" || normalized === "complete" || normalized === "done") {
    return "completed";
  }
  if (normalized === "inprogress" || normalized === "running" || normalized === "started") {
    return "inProgress";
  }
  return "pending";
}

function stringValue(value: unknown): string | undefined {
  return typeof value === "string" && value.trim() ? value.trim() : undefined;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}
