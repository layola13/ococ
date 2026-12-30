import { TUI_NATIVE_PROVIDERS, TUI_RELAY_BACKENDS, type CliBackend, type ProviderConfig, type ThreadDisplayMode } from "@codex-ui/shared";

export interface CliBackendSelectionInput {
  value: CliBackend;
  currentProviderId: string | null;
  currentGroupId: string | null;
  currentModel: string;
  providers: ProviderConfig[];
  displayMode?: ThreadDisplayMode;
}

export interface CliBackendSelectionPatch {
  cliBackend: CliBackend;
  providerId: string | null;
  groupId?: string | null;
  model: string;
  /** External CLIs default to TUI display; mini/freehand force web (no native TUI). */
  displayMode?: ThreadDisplayMode;
}

/** Normalize the Kiro route without silently replacing a stale relay. */
export function resolveKiroSelection(providerId: string | null | undefined, groupId: string | null | undefined, model: string | undefined, providers: ProviderConfig[]) {
  const official = TUI_NATIVE_PROVIDERS.kiro!;
  if (providerId && providerId !== "openai" && providerId !== official
    && !providers.some((provider) => provider.id === providerId && provider.kind === "chatgpt")) {
    return { providerId, groupId: groupId ?? null, model: model?.trim() ?? "" };
  }
  return { providerId: official, groupId: null, model: providerId === official ? model?.trim() ?? "" : "" };
}

/**
 * Pure selection rule for switching the new-conversation CLI backend.
 * Keeps the provider/group/model linkage in one place so App.tsx only
 * forwards the current runtime selection and applies the returned patch.
 */
export function resolveCliBackendSelection(input: CliBackendSelectionInput): CliBackendSelectionPatch {
  const { value, providers } = input;
  let { currentProviderId, currentGroupId, currentModel } = input;
  if (value === "kiro") {
    return { cliBackend: value, ...resolveKiroSelection(currentProviderId, currentGroupId, currentModel, providers), displayMode: "tui" };
  }
  if (input.displayMode === "tui" && TUI_RELAY_BACKENDS.has(value) && currentProviderId) {
    const nativeId = TUI_NATIVE_PROVIDERS[value];
    const isChatGpt = currentProviderId === "openai" || providers.some((entry) => entry.id === currentProviderId && entry.kind === "chatgpt");
    const isNative = isChatGpt || Object.values(TUI_NATIVE_PROVIDERS).includes(currentProviderId);
    if (!isNative || (currentProviderId === nativeId && currentModel && nativeId !== "opencode-local")) {
      return { cliBackend: value, providerId: currentProviderId, groupId: currentGroupId, model: currentModel, displayMode: "tui" };
    }
    if (currentProviderId !== nativeId && !(value === "codex" && isChatGpt)) {
      currentProviderId = null;
      currentGroupId = null;
      currentModel = "";
    }
  }
  const isAgyRelay = Boolean(
    currentProviderId &&
      currentProviderId !== "agy-official" &&
      currentProviderId !== "grok-official" &&
      currentProviderId !== "pi-relay" &&
      currentProviderId !== "opencode-local" &&
      providers.some((provider) => provider.id === currentProviderId)
  );
  if (value === "agy") {
    const relayProvider = isAgyRelay ? providers.find((p) => p.id === currentProviderId) : null;
    const relayGroup = relayProvider?.groups?.find((g: any) => g.id === currentGroupId);
    const fallbackModel = relayGroup?.models?.[0] || relayProvider?.defaultModel || "gemini-4-neon";
    return {
      cliBackend: "agy",
      providerId: isAgyRelay ? currentProviderId! : "agy-official",
      groupId: isAgyRelay ? (currentGroupId ?? null) : null,
      model: isAgyRelay && currentModel ? currentModel : fallbackModel,
      displayMode: "tui",
    };
  }
  if (value === "grok") {
    return { cliBackend: "grok", providerId: "grok-official", groupId: null, model: "grok-4.6", displayMode: "tui" };
  }
  if (value === "pi") {
    return { cliBackend: "pi", providerId: "pi-relay", groupId: null, model: "pi-relay/default", displayMode: "tui" };
  }
  if (value === "opencode" || value === "opencode-v2") {

    const provider = providers.find((entry) => entry.id === "opencode-local");
    const wantGroupId = value === "opencode-v2" ? "v2" : "v1";
    const group = provider?.groups?.find((entry) => entry.id === wantGroupId) ?? provider?.groups?.[0];
    if (input.displayMode === "tui" && currentProviderId === "opencode-local" && currentGroupId === wantGroupId && group?.models?.includes(currentModel)) {
      return { cliBackend: value, providerId: currentProviderId, groupId: wantGroupId, model: currentModel, displayMode: "tui" };
    }
    const model =
      group?.models?.find((entry: string) => entry && entry !== "default") ||
      (provider?.defaultModel && provider.defaultModel !== "default" ? provider.defaultModel : null) ||
      "opencode/big-pickle";
    return { cliBackend: value, providerId: "opencode-local", groupId: group?.id ?? wantGroupId, model, displayMode: "tui" };
  }
  const managedProvider =
    currentProviderId === "agy-official" ||
    currentProviderId === "grok-official" ||
    currentProviderId === "pi-relay" ||
    currentProviderId === "opencode-local" ||
    currentProviderId === TUI_NATIVE_PROVIDERS.kiro;

  return {
    cliBackend: value,
    providerId: managedProvider ? null : currentProviderId,
    ...(input.displayMode === "tui" ? { groupId: managedProvider ? null : currentGroupId } : {}),
    model: managedProvider ? "" : currentModel,
    displayMode: (value === "mini" || value === "freehand" ? "web" : "tui") as ThreadDisplayMode
  };
}
