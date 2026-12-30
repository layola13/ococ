import { stripModelContextVariant } from "./modelCapabilities.js";

const grok = ["none", "minimal", "low", "medium", "high", "xhigh", "max"] as const;
const kiro = ["low", "medium", "high", "xhigh", "max"] as const;
const agy = ["none", "low", "medium", "high", "xhigh", "max"] as const;

export function agyModelHasEffort(model: string): boolean {
  return /(?:^|\/)(?:gemini-|gpt-oss-).*-(?:none|minimal|low|medium|high|xhigh|max)$/i.test(stripModelContextVariant(model).baseModel);
}

/**
 * AGY's effort flag is validated against its own model list, but our relay is
 * served by a local gateway. Advertise a model id AGY already knows as a
 * "family-level" alias and carry the requested level in the suffix; the TUI
 * route maps the alias back to the real relay model. Never rename official
 * models or invent a family AGY does not list.
 */
export function agyRelayAlias(realModel: string, effort: string | undefined, families: readonly string[]): string {
  const base = stripModelContextVariant(realModel).baseModel;
  const level = effort?.trim().toLowerCase();
  if (!base || !level || agyModelHasEffort(base) || !/^(?:none|minimal|low|medium|high|xhigh|max)$/.test(level)) return base;
  const family = families
    .map((id) => stripModelContextVariant(id).baseModel)
    .filter((id) => /^(?:gemini-|gpt-oss-)/i.test(id) && !agyModelHasEffort(id))
    .sort((left, right) => right.length - left.length)[0];
  return family ? `${family}-${level}` : base;
}

/**
 * The Kiro client only lets effort be changed on models with a level schema.
 * Official builds put the level in some model ids; a relay model keeps its real
 * id and our own schema. A family id is only a fallback: never claim a level a
 * listed family does not offer.
 */
export function kiroRelayEffortAlias(realModel: string, effort: string | undefined, families: readonly string[]): string {
  const base = stripModelContextVariant(realModel).baseModel;
  const level = effort?.trim().toLowerCase();
  if (!base || !level) return base;
  const family = families
    .map((id) => stripModelContextVariant(id).baseModel)
    .find((id) => id.toLowerCase().split(/[-:]/).includes(level));
  return family ?? base;
}
export function parseAgyRelayAlias(alias: string, relayModels: readonly string[]): { model: string; effort?: string } | null {
  const match = /^(.*)-(none|minimal|low|medium|high|xhigh|max)$/i.exec(alias.trim());
  const family = match?.[1] ?? alias.trim();
  if (!match || !/^(?:gemini-|gpt-oss-)/i.test(family)) return null;
  const relay = relayModels.map((id) => stripModelContextVariant(id).baseModel)
    .find((id) => id && !agyModelHasEffort(id) && !/^(?:gemini-|gpt-oss-)/i.test(id));
  return relay ? { model: relay, effort: match[2]!.toLowerCase() } : null;
}

/** Undefined means use the normal model catalog policy; [] means no independent control. */
export function nativeCliReasoningEfforts(backend: string | undefined, model: string, relay: boolean): readonly string[] | undefined {
  if (backend === "agy" && agyModelHasEffort(model)) return [];
  if (relay) return undefined;
  if (backend === "grok") return grok;
  if (backend === "kiro") return kiro;
  if (backend === "command-code") return kiro;
  // AGY CLI rejects --effort for gemini-4+ official models (effort is encoded in
  // the model id itself, verified live against agy 1.5.30); older gemini base
  // models still accept the flag.
  if (backend === "agy") {
    const base = stripModelContextVariant(model).baseModel;
    const major = /^gemini-(\d+)/i.exec(base)?.[1];
    return /^gemini-/i.test(base) && !(major !== undefined && Number(major) >= 4) ? agy : [];
  }
  return undefined;
}

export function nativeCliReasoningEffort(backend: string, model: string, effort: string | null | undefined): string | undefined {
  const normalized = effort?.trim().toLowerCase();
  return normalized && nativeCliReasoningEfforts(backend, model, false)?.includes(normalized) ? normalized : undefined;
}