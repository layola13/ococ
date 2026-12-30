import { Button, Stack, Tooltip, Typography } from "@mui/material";
import TuneIcon from "@mui/icons-material/Tune";
import type { Dispatch, MouseEvent as ReactMouseEvent, MutableRefObject, SetStateAction } from "react";
import { TUI_NATIVE_PROVIDERS, type CompactMode, type PermissionPresetId, type ProviderConfig } from "@codex-ui/shared";
import { TopBarRelayTreeSelector } from "../components/TopBarRelayTreeSelector";
import { ComposerModelSelect } from "../composer/ComposerModelSelect";
import { ComposerQuotaChip } from "../composer/ComposerQuotaChip";
import { ComposerEgressChip } from "../components/ComposerEgressChip";
import { useEgressRuntime } from "../app/workbench/useEgressRuntime";
import type { ClineBalanceInfo } from "../state/codexClient";
import { DEFAULT_CLI_BACKEND } from "../app/cli/cliPlugins";
import type { SettingsSectionId } from "../settings/SettingsDrawer";
import type { CodexPluginSettingsTab } from "../components/CodexPluginSettingsPanel";
import type { ThreadRuntimeSelection } from "../app/runtime/useThreadRuntimeSelections";
import { resolveTextRuntimeGroupId } from "../app/workbench/modelSelectionUtils";
import type { ClientState, FreebuffSessionStatus, ModelEntry, WorkbenchTurn } from "../state/codexClient";
import type { TranslateFn } from "../i18n";

export interface RuntimeControlSetProps {
  t: TranslateFn;
  activeRunningTurn: WorkbenchTurn | null;
  state: Pick<ClientState, "providers" | "token">;
  activeProviderId: string | null;
  activeGroupId: string | null;
  runtimeSelection: ThreadRuntimeSelection;
  selectProviderForCurrentThread: (providerId: string, groupId?: string) => Promise<void>;
  updateImageRuntimeSelection: (patch: Partial<import("../imageRuntime").ImageRuntimeSelection>, threadId?: string) => void;
  setOfficialLoginOpen: Dispatch<SetStateAction<boolean>>;
  openSettings: (section?: SettingsSectionId, pluginTab?: CodexPluginSettingsTab, relayTarget?: { providerId?: string; groupId?: string }) => void;
  selectedModel: string;
  composerModels: ModelEntry[];
  freebuffSession: FreebuffSessionStatus | null;
  setFreebuffSwitchTargetModel: Dispatch<SetStateAction<string>>;
  setFreebuffSwitchDialogOpen: Dispatch<SetStateAction<boolean>>;
  activeThreadIdRef: MutableRefObject<string | null>;
  setSelectedModel: (model: string) => void;
  updateNewConversationRuntimeSelection: (patch: Partial<ThreadRuntimeSelection>) => void;
  clineBalance: ClineBalanceInfo | null;
  refreshFreebuffSession: (token?: string | null) => Promise<FreebuffSessionStatus | null>;
  refreshClineBalance: () => Promise<unknown>;
  handleReleaseFreebuffSlotFromChip: () => Promise<unknown>;
  freebuffAutoFailover: boolean;
  setFreebuffAutoFailover: Dispatch<SetStateAction<boolean>>;
  showReasoningGlow: boolean;
  setRuntimeConfigAnchor: Dispatch<SetStateAction<HTMLElement | null>>;
  setReasoningAnchor: Dispatch<SetStateAction<HTMLElement | null>>;
  selectedReasoningLabel: string;
}

export function RuntimeControlSet(props: RuntimeControlSetProps) {
  const {
    t,
    activeRunningTurn,
    state,
    activeProviderId,
    activeGroupId,
    runtimeSelection,
    selectProviderForCurrentThread,
    updateImageRuntimeSelection,
    setOfficialLoginOpen,
    openSettings,
    selectedModel,
    composerModels,
    freebuffSession,
    setFreebuffSwitchTargetModel,
    setFreebuffSwitchDialogOpen,
    activeThreadIdRef,
    setSelectedModel,
    updateNewConversationRuntimeSelection,
    clineBalance,
    refreshFreebuffSession,
    refreshClineBalance,
    handleReleaseFreebuffSlotFromChip,
    freebuffAutoFailover,
    setFreebuffAutoFailover,
    showReasoningGlow,
    setRuntimeConfigAnchor,
    setReasoningAnchor,
    selectedReasoningLabel,
  } = props;
  const kiro = runtimeSelection.cliBackend === "kiro";
  const kiroOfficial = kiro && (!activeProviderId || activeProviderId === TUI_NATIVE_PROVIDERS.kiro);
  const egress = useEgressRuntime(state.token, !kiroOfficial);
  return (

    <Tooltip title={activeRunningTurn ? t("app.runtimeChangesNextTurn") : ""} disableHoverListener={!activeRunningTurn}>
      <Stack data-testid="composer-runtime-controls" direction="row" alignItems="center" spacing={0.5} useFlexGap sx={{ width: { xs: "100%", md: "max-content" }, minWidth: 0, flexWrap: "wrap" }}>
        <TopBarRelayTreeSelector
          providers={state.providers}
          activeProviderId={activeProviderId}
          activeGroupId={activeGroupId}
          cliBackend={runtimeSelection.cliBackend ?? DEFAULT_CLI_BACKEND}
          kiro={kiro}
          t={t}
          onActivateProvider={(providerId: string) => selectProviderForCurrentThread(providerId)}
          onSelectGroup={(providerId: string, groupId: string) => selectProviderForCurrentThread(providerId, groupId)}
          onSelectImageGroup={(providerId: string, groupId: string, model: string) => updateImageRuntimeSelection({ providerId, groupId, model })}
          onOpenOfficialLogin={() => setOfficialLoginOpen(true)}
          onOpenCreateRelay={() => openSettings("relay")}
          onSelectOfficialAgy={() => selectProviderForCurrentThread("agy-official", undefined)}
          onSelectOfficialGrok={() => selectProviderForCurrentThread("grok-official", undefined)}
          onSelectAgyLaunch={() => selectProviderForCurrentThread("agy-launch", "default")}
        />
        {kiroOfficial ? <Typography variant="body2" color="text.secondary">{t(runtimeSelection.displayMode === "tui" ? "threadTui.kiroOfficial" : "kiro.webOfficial")}</Typography> : <>
        <ComposerEgressChip
          view={egress.view}
          t={t}
          busy={egress.busy}
          onSelect={egress.select}
          onSwitchSubscription={egress.switchSubscription}
          onToggle={egress.toggle}
          onOpenSettings={() => openSettings("egress")}
        />
        <ComposerModelSelect
          selectedModel={selectedModel}
          models={composerModels}
          activeGroupId={activeGroupId}
          freebuffSession={freebuffSession}
          t={t}
          onChange={(model: string) => {
            if (activeGroupId === "freebuff" && freebuffSession?.active && freebuffSession.model && model !== freebuffSession.model) {
              setFreebuffSwitchTargetModel(model);
              setFreebuffSwitchDialogOpen(true);
              return;
            }
            if (activeThreadIdRef.current) {
              setSelectedModel(model);
              return;
            }
            // Bind the chosen model to its owning provider/group so a TUI PTY
            // starts with a gateway that can actually serve this model.
            const groupId = resolveTextRuntimeGroupId(state.providers, activeProviderId, activeGroupId, model);
            updateNewConversationRuntimeSelection({ model, providerId: activeProviderId, groupId });
          }}
        />
        <ComposerQuotaChip
          activeGroupId={activeGroupId}
          selectedModel={selectedModel}
          freebuffSession={freebuffSession}
          clineBalance={clineBalance}
          onRefreshFreebuff={refreshFreebuffSession}
          onRefreshCline={refreshClineBalance}
          onReleaseFreebuffSlot={handleReleaseFreebuffSlotFromChip}
          freebuffAutoFailover={freebuffAutoFailover}
          onToggleFreebuffAutoFailover={setFreebuffAutoFailover}
        />
        </>}
        <Button
          size="small"
          variant={showReasoningGlow ? "contained" : "outlined"}
          startIcon={<TuneIcon />}
          aria-label={t("app.reasoningStrength")}
          data-testid="composer-reasoning-button"
          onClick={(event: ReactMouseEvent<HTMLButtonElement>) => {
            setRuntimeConfigAnchor(null);
            setReasoningAnchor(event.currentTarget);
          }}
          sx={{ height: 32, minWidth: 98, px: 1, whiteSpace: "nowrap" }}
        >
          {selectedReasoningLabel}
        </Button>
      </Stack>
    </Tooltip>
  
  );
}
