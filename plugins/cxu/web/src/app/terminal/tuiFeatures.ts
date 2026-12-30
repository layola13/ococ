import { dispatchJevTurnCompleted } from "../../../frontends/jev/src/jev/jevAutoJudge";
import { loadJevConfig } from "../../../frontends/jev/src/jev/jevConfig";

export type TuiPreferences = { sa: boolean; jev: boolean };
export type TuiReply = { id: string; text: string; prompt: string; sequence: number };
export type TuiSnapshot = {
  tools: "unsupported" | "off" | "waiting" | "restart" | "missing" | "active";
  repliesSupported: boolean; ready: boolean; sequence: number; replies: TuiReply[]; pending: string[]; autoNudge: boolean;
};
const key = (thread: string) => `codex-ultra.thread-tui.features.${thread}`;

export function tuiPreferences(thread: string): TuiPreferences {
  try {
    const saved = JSON.parse(window.localStorage.getItem(key(thread)) || "{}");
    return { sa: saved.sa === true, jev: saved.jev === true };
  } catch { return { sa: false, jev: false }; }
}

export function saveTuiPreferences(thread: string, preferences: TuiPreferences) {
  window.localStorage.setItem(key(thread), JSON.stringify(preferences));
}

export function configuredReview() {
  const config = loadJevConfig();
  return Boolean(config.enabled && config.model.trim() && (config.providerId?.trim() || (config.apiKey.trim() && config.baseUrl.trim())));
}

export function launchPreferences(thread: string) {
  const prefs = tuiPreferences(thread);
  return { sa: prefs.sa, jev: prefs.jev && configuredReview() };
}

export async function reviewTuiReplies(threadId: string, sessionToken: string | null | undefined, pending: string[], history: TuiReply[],
  current: () => boolean, claim: (id: string) => Promise<boolean>) {
  const enabled = () => current() && configuredReview() && tuiPreferences(threadId).jev;
  for (const id of pending) {
    const reply = history.find((item) => item.id === id);
    if (!enabled()) break;
    if (!reply || !await claim(id) || !enabled()) continue;
    dispatchJevTurnCompleted({ threadId, turnId: id, sessionToken, items: [
      { type: "userMessage", text: reply.prompt }, { type: "agentMessage", text: reply.text }
    ] });
  }
}

const nudges = new Map<string, (id: string, message: string) => void>();
export function bindTuiNudge(thread: string, send: (id: string, message: string) => void) {
  nudges.set(thread, send);
  return () => { if (nudges.get(thread) === send) nudges.delete(thread); };
}
export function nudgeTui(thread: string, id: string, message: string) {
  nudges.get(thread)?.(id, message);
}
