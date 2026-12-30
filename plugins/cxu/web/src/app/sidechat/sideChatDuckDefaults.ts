/**
 * Side chat (command center) model/route helpers.
 *
 * The command center has no dedicated default model: a fresh tab follows the
 * main new-conversation selection, and an existing thread keeps its persisted
 * selection. The embedded duck2api free route remains available as an ordinary
 * relay entry (it is no longer forced as the default), so `applySideChatDuckDefault`
 * is used by the image-generation path, which needs a concrete text route.
 *
 * When the route is unavailable (provider/group/model missing from the relay
 * topology) the caller's selection passes through untouched.
 */

export const SIDE_CHAT_DUCK_PROVIDER_ID = "omniroute-free";
export const SIDE_CHAT_DUCK_GROUP_ID = "d2api";
export const SIDE_CHAT_DUCK_MODEL = "gpt-6-luna";
// Side chat runs on the mini agent (product direction); the duck route is
// served through the mini backend, not codex.
export const SIDE_CHAT_DUCK_CLI_BACKEND = "mini";

export interface SideChatRelayGroupLike {
  id?: string | null;
  name?: string | null;
  kind?: string | null;
  groupRatio?: number | null;
  models?: Array<string | null | undefined> | null;
}

export interface SideChatRelayProviderLike {
  id?: string | null;
  name?: string | null;
  modelDisplayNames?: Record<string, string> | null;
  groups?: Array<SideChatRelayGroupLike | null | undefined> | null;
}

export interface SideChatSelectionLike {
  providerId?: string | null;
  groupId?: string | null;
  model?: string | null;
  cliBackend?: string | null;
}

/** True when the duck2api route exists with gpt-6-luna selectable. */
export function isSideChatDuckDefaultAvailable(
  providers: Array<SideChatRelayProviderLike | null | undefined> | null | undefined
): boolean {
  const provider = (providers ?? []).find((entry) => entry?.id === SIDE_CHAT_DUCK_PROVIDER_ID);
  const group = provider?.groups?.find(
    (entry) => entry?.id === SIDE_CHAT_DUCK_GROUP_ID && entry?.kind !== "image"
  );
  return Boolean(
    group && (group.models ?? []).some((model) => model?.trim() === SIDE_CHAT_DUCK_MODEL)
  );
}

/**
 * Override a fresh (no-thread) side chat selection with the duck2api route.
 * Returns the input unchanged when the route is unavailable.
 */
export function applySideChatDuckDefault<T extends SideChatSelectionLike>(
  selection: T,
  providers: Array<SideChatRelayProviderLike | null | undefined> | null | undefined
): T {
  if (!isSideChatDuckDefaultAvailable(providers)) return selection;
  return {
    ...selection,
    providerId: SIDE_CHAT_DUCK_PROVIDER_ID,
    groupId: SIDE_CHAT_DUCK_GROUP_ID,
    model: SIDE_CHAT_DUCK_MODEL,
    cliBackend: SIDE_CHAT_DUCK_CLI_BACKEND,
  };
}

/** 编码格式：providerId\0groupId\0model（旧格式为纯 model 名，向后兼容）。 */
export const SIDE_CHAT_MODEL_OVERRIDE_SEPARATOR = "\u0000";

export function encodeSideChatModelOverride(providerId: string, groupId: string, model: string): string {
  return [providerId, groupId, model].join(SIDE_CHAT_MODEL_OVERRIDE_SEPARATOR);
}

export function parseSideChatModelOverride(
  override: string | null | undefined
): { providerId?: string; groupId?: string; model: string } | null {
  const text = override?.trim() ? override.trim() : "";
  if (!text) return null;
  if (text.includes(SIDE_CHAT_MODEL_OVERRIDE_SEPARATOR)) {
    const [providerId, groupId, model] = text.split(SIDE_CHAT_MODEL_OVERRIDE_SEPARATOR);
    if (model?.trim()) {
      return {
        ...(providerId?.trim() ? { providerId: providerId.trim() } : {}),
        ...(groupId?.trim() ? { groupId: groupId.trim() } : {}),
        model: model.trim(),
      };
    }
  }
  return { model: text };
}

export interface SideChatModelOption {
  value: string;
  label: string;
}

export interface SideChatRelayProviderLikeWithName extends SideChatRelayProviderLike {
  name?: string | null;
}

/** Model options for the side chat picker: every model in every relay
 * provider/group (the command center is not locked to a dedicated model).
 * Value encodes provider/group/model; label is "<provider> · <model>". */
export function sideChatModelOptions(
  providers: Array<SideChatRelayProviderLikeWithName | null | undefined> | null | undefined
): SideChatModelOption[] {
  const seen = new Set<string>();
  const options: SideChatModelOption[] = [];
  for (const provider of providers ?? []) {
    if (!provider?.id) continue;
    const providerLabel = provider.name?.trim() || provider.id;
    for (const group of provider.groups ?? []) {
      if (!group?.id || group.kind === "image") continue;
      for (const model of group.models ?? []) {
        if (typeof model !== "string" || !model.trim()) continue;
        const value = encodeSideChatModelOverride(provider.id, group.id, model.trim());
        if (seen.has(value)) continue;
        seen.add(value);
        options.push({ value, label: `${providerLabel} · ${model.trim()}` });
      }
    }
    if (options.length >= 400) break;
  }
  return options;
}

export interface SideChatRelayCatalogGroup {
  groupId: string;
  label: string;
  models: string[];
}

export interface SideChatRelayCatalogProvider {
  providerId: string;
  label: string;
  groups: SideChatRelayCatalogGroup[];
}

function formatSideChatGroupRatio(value: number | null | undefined): string {
  const ratio = typeof value === "number" && Number.isFinite(value) ? value : 1;
  return ratio.toLocaleString(undefined, { minimumFractionDigits: 0, maximumFractionDigits: 3 });
}

/**
 * Structured relay catalog for the command-center picker, mirroring the web
 * composer's channel → group → model hierarchy (image groups excluded,
 * providers without text groups dropped). Group labels carry the xN ratio
 * like the web group chip.
 */
export function sideChatRelayCatalog(
  providers: Array<SideChatRelayProviderLike | null | undefined> | null | undefined
): SideChatRelayCatalogProvider[] {
  const catalog: SideChatRelayCatalogProvider[] = [];
  for (const provider of providers ?? []) {
    if (!provider?.id) continue;
    const groups: SideChatRelayCatalogGroup[] = [];
    for (const group of provider.groups ?? []) {
      if (!group?.id || group.kind === "image") continue;
      const seen = new Set<string>();
      const models: string[] = [];
      for (const model of group.models ?? []) {
        if (typeof model !== "string" || !model.trim() || seen.has(model.trim())) continue;
        seen.add(model.trim());
        models.push(model.trim());
      }
      if (models.length === 0) continue;
      const groupName = group.name?.trim() || group.id;
      groups.push({ groupId: group.id, label: `${groupName} x${formatSideChatGroupRatio(group.groupRatio)}`, models });
    }
    if (groups.length > 0) {
      catalog.push({ providerId: provider.id, label: provider.name?.trim() || provider.id, groups });
    }
  }
  return catalog;
}

export interface SideChatEffectiveSelection {
  providerId: string | null;
  groupId: string | null;
  model: string;
}

function findCatalogGroupWithModel(
  catalog: SideChatRelayCatalogProvider[],
  providerId: string | null | undefined,
  model: string | null | undefined
): { providerId: string; groupId: string } | null {
  if (!model?.trim()) return null;
  const providers = providerId ? catalog.filter((entry) => entry.providerId === providerId) : catalog;
  for (const provider of providers) {
    const group = provider.groups.find((entry) => entry.models.includes(model.trim()!));
    if (group) return { providerId: provider.providerId, groupId: group.groupId };
  }
  return null;
}

/**
 * The provider/group/model a command-center turn will actually send with:
 * explicit per-tab override first, then the fallback selection (persisted
 * thread selection, or the new-conversation selection for fresh tabs),
 * validated against the relay catalog so the picker always shows a real
 * channel/group pair for the displayed model.
 */
export function resolveSideChatEffectiveSelection(input: {
  override?: string | null;
  fallback?: SideChatSelectionLike | null;
  providers?: Array<SideChatRelayProviderLike | null | undefined> | null;
}): SideChatEffectiveSelection {
  const catalog = sideChatRelayCatalog(input.providers);
  const fallback = input.fallback ?? {};
  const parsed = parseSideChatModelOverride(input.override);
  if (parsed) {
    if (parsed.providerId) {
      const provider = catalog.find((entry) => entry.providerId === parsed.providerId);
      const group = provider?.groups.find((entry) => entry.groupId === parsed.groupId)
        ?? provider?.groups.find((entry) => entry.models.includes(parsed.model))
        ?? provider?.groups[0];
      return {
        providerId: parsed.providerId,
        groupId: group?.groupId ?? parsed.groupId ?? null,
        model: parsed.model,
      };
    }
    const located = findCatalogGroupWithModel(catalog, fallback.providerId, parsed.model);
    if (located) return { providerId: located.providerId, groupId: located.groupId, model: parsed.model };
    return { providerId: fallback.providerId ?? null, groupId: fallback.groupId ?? null, model: parsed.model };
  }
  const fallbackProvider = fallback.providerId ? catalog.find((entry) => entry.providerId === fallback.providerId) : undefined;
  if (fallbackProvider) {
    const group = fallbackProvider.groups.find((entry) => entry.groupId === fallback.groupId)
      ?? fallbackProvider.groups.find((entry) => fallback.model && entry.models.includes(fallback.model.trim()))
      ?? fallbackProvider.groups[0];
    if (!group) {
      return { providerId: fallbackProvider.providerId, groupId: fallback.groupId ?? null, model: fallback.model?.trim() ?? "" };
    }
    const model = fallback.model && group.models.includes(fallback.model.trim())
      ? fallback.model.trim()
      : group.models[0] ?? (fallback.model ?? "");
    return { providerId: fallbackProvider.providerId, groupId: group.groupId, model };
  }
  const located = findCatalogGroupWithModel(catalog, null, fallback.model);
  if (located && fallback.model) return { providerId: located.providerId, groupId: located.groupId, model: fallback.model.trim() };
  if (fallback.model?.trim()) {
    return { providerId: fallback.providerId ?? null, groupId: fallback.groupId ?? null, model: fallback.model.trim() };
  }
  const first = catalog[0]?.groups[0];
  return {
    providerId: catalog[0]?.providerId ?? fallback.providerId ?? null,
    groupId: first?.groupId ?? null,
    model: first?.models[0] ?? "",
  };
}

/** Model entries (for ComposerModelSelect) of one catalog provider/group. */
export function sideChatModelsForSelection(
  providers: Array<SideChatRelayProviderLike | null | undefined> | null | undefined,
  selection: SideChatEffectiveSelection
): Array<{ model: string; id: string; displayName: string }> {
  const provider = (providers ?? []).find((entry) => entry?.id === selection.providerId);
  const group = provider?.groups?.find((entry) => entry?.id === selection.groupId && entry.kind !== "image")
    ?? provider?.groups?.find((entry) => entry?.kind !== "image");
  const seen = new Set<string>();
  const models: Array<{ model: string; id: string; displayName: string }> = [];
  for (const model of group?.models ?? []) {
    if (typeof model !== "string" || !model.trim() || seen.has(model.trim())) continue;
    seen.add(model.trim());
    const trimmed = model.trim();
    models.push({ model: trimmed, id: trimmed, displayName: provider?.modelDisplayNames?.[trimmed] ?? trimmed });
  }
  return models;
}

/** Command-center turns default to high reasoning effort. */
export const SIDE_CHAT_DEFAULT_REASONING_EFFORT = "high";

/**
 * Effective reasoning effort for a command-center turn: per-tab override,
 * then the persisted thread effort, then the high default — each validated
 * against the model's supported options when known.
 */
export function resolveSideChatReasoningEffort(input: {
  override?: string | null;
  persisted?: string | null;
  options?: Array<{ value: string } | string> | null;
}): string {
  const values = (input.options ?? []).map((entry) => (typeof entry === "string" ? entry : entry.value)).filter(Boolean);
  const candidates = [input.override, input.persisted, SIDE_CHAT_DEFAULT_REASONING_EFFORT]
    .map((entry) => entry?.trim() ?? "")
    .filter(Boolean);
  if (values.length === 0) return candidates[0] ?? SIDE_CHAT_DEFAULT_REASONING_EFFORT;
  for (const candidate of candidates) {
    if (values.includes(candidate)) return candidate;
  }
  return values[Math.min(2, values.length - 1)] ?? SIDE_CHAT_DEFAULT_REASONING_EFFORT;
}

/**
 * Whether a side chat turn may carry `web_search`: only the duck2api route
 * understands it end-to-end (gateway canonical passthrough → embedded
 * channel). Other backends would receive an unknown param, so never send it
 * there.
 */
export function shouldSendSideChatWebSearch(
  tabWebSearch: boolean | null | undefined,
  selection: SideChatSelectionLike | null | undefined
): boolean {
  return tabWebSearch === true
    && selection?.providerId === SIDE_CHAT_DUCK_PROVIDER_ID
    && selection?.groupId === SIDE_CHAT_DUCK_GROUP_ID;
}
