import { useEffect, useMemo, useRef, useState } from "react";
import type { ReactNode } from "react";
import {
  Alert,
  Box,
  Button,
  Chip,
  CircularProgress,
  Divider,
  Paper,
  Stack,
  TextField,
  Typography,
} from "@mui/material";
import PublicIcon from "@mui/icons-material/Public";
import RefreshIcon from "@mui/icons-material/Refresh";
import NetworkCheckIcon from "@mui/icons-material/NetworkCheck";
import SettingsOutlinedIcon from "@mui/icons-material/SettingsOutlined";
import UploadFileIcon from "@mui/icons-material/UploadFile";
import { useEgressRuntime } from "../app/workbench/useEgressRuntime";
import { clearFailedEgressNodes, importEgressClashFile, pullEgressSubscription, testEgressExit, updateEgressSettings } from "../state/codexClient";
import type { EgressProbeResult, EgressSubscription } from "@codex-ui/shared";
import { EgressSubscriptionTabs } from "../components/EgressSubscriptionTabs";
import { EgressSubscriptionDialog } from "./EgressSubscriptionDialog";
import type { TranslateFn } from "../i18n";

export interface EgressSettingsPanelProps {
  token: string | null | undefined;
  t: TranslateFn;
}

export function EgressSettingsPanel({ token, t }: EgressSettingsPanelProps) {
  const egress = useEgressRuntime(token);
  const [subscriptionUrl, setSubscriptionUrl] = useState("");
  const [binaryPath, setBinaryPath] = useState("");
  const [dialogOpen, setDialogOpen] = useState(false);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const [showAll, setShowAll] = useState(false);
  const [sortBy, setSortBy] = useState<"latency" | "ip" | "region">("latency");
  const [actionError, setActionError] = useState<string | null>(null);
  const [testResult, setTestResult] = useState<{ ip: string; latencyMs: number } | null>(null);

  useEffect(() => {
    if (!egress.view) return;
    const active = egress.view.subscriptions.find((subscription) => subscription.id === egress.view?.activeSubscriptionId);
    setSubscriptionUrl(active?.url ?? "");
    setBinaryPath(egress.view.binaryPath ?? "");
  }, [egress.view?.activeSubscriptionId, egress.view?.subscriptions, egress.view?.binaryPath]);

  const view = egress.view;
  const rows = useMemo(() => {
    const source = showAll ? (view?.nodes ?? []) : (view?.exits ?? []);
    const sorted = [...source];
    if (sortBy === "latency") sorted.sort((a, b) => a.latencyMs - b.latencyMs);
    else if (sortBy === "ip") sorted.sort((a, b) => a.ip.localeCompare(b.ip));
    else sorted.sort((a, b) => `${a.country ?? ""}${a.region ?? ""}`.localeCompare(`${b.country ?? ""}${b.region ?? ""}`));
    return sorted;
  }, [view?.nodes, view?.exits, showAll, sortBy]);
  const run = async (work: () => Promise<unknown>): Promise<void> => {
    setBusy(true);
    setActionError(null);
    try {
      await work();
      await egress.refresh();
    } catch (cause) {
      setActionError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  };

  const save = async (patch: Record<string, unknown>): Promise<void> => {
    await run(() => updateEgressSettings(token ?? "", patch));
  };

  const renderRow = (result: EgressProbeResult): ReactNode => {
    const selected = result.nodeId === view?.selectedNodeId || result.ip === view?.currentIp;
    const ok = result.status === "ok";
    return (
      <Stack
        key={`${result.nodeId}-${result.ip || result.nodeName}`}
        direction="row"
        alignItems="center"
        spacing={1}
        sx={{ px: 1.5, py: 0.75, borderBottom: "1px solid", borderColor: "divider", opacity: ok ? 1 : 0.55 }}
      >
        <PublicIcon fontSize="small" color={selected ? "primary" : "disabled"} />
        <Box sx={{ flex: 1, minWidth: 0 }}>
          <Typography variant="body2" fontWeight={selected ? 800 : 600} noWrap>
            {result.ip || result.nodeName}
          </Typography>
          <Typography variant="caption" color="text.secondary" noWrap display="block">
            {`[${result.subscriptionAlias || "-"}${result.link ? ` · ${result.link.split("://")[0]}` : ""}] `}
            {[result.city, result.country, result.org].filter(Boolean).join(" · ") || result.nodeName}
            {result.failure ? ` — ${result.failure}` : ""}
          </Typography>
        </Box>
        <Typography variant="caption" color="text.secondary" sx={{ whiteSpace: "nowrap" }}>
          {ok ? `${result.latencyMs}ms` : t("settings.egress.failed")}
        </Typography>
        {selected ? (
          <Chip size="small" color="primary" label={t("settings.egress.inUse")} />
        ) : ok ? (
          <Button size="small" disabled={busy} onClick={() => void run(() => egress.select(result.nodeId))}>
            {t("settings.egress.switch")}
          </Button>
        ) : null}
      </Stack>
    );
  };

  return (
    <Stack spacing={2} data-testid="egress-settings-panel">
      <Paper variant="outlined" sx={{ p: 2 }}>
        <Stack spacing={2}>
          <Stack direction="row" alignItems="center" spacing={1}>
            <Typography variant="h6" fontWeight={800}>{t("settings.egress.title")}</Typography>
            {busy || egress.busy ? <CircularProgress size={16} /> : null}
          </Stack>
          <Typography variant="body2" color="text.secondary">
            {t("settings.egress.description")}
          </Typography>
          <Stack direction="row" alignItems="center" spacing={1}>
            <Typography variant="body2" sx={{ minWidth: 120 }}>{t("settings.egress.enable")}</Typography>
            <Button
              size="small"
              variant={view?.enabled ? "contained" : "outlined"}
              color={view?.enabled ? "primary" : "inherit"}
              disabled={busy}
              onClick={() => void save({ enabled: !view?.enabled })}
              data-testid="egress-enable-toggle"
            >
              {view?.enabled ? t("settings.egress.turnOff") : t("settings.egress.turnOn")}
            </Button>
            <Chip
              size="small"
              label={view?.processStatus ?? "idle"}
              color={view?.processStatus === "running" ? "success" : view?.processStatus === "error" ? "error" : "default"}
            />
          </Stack>
          <Divider />
          <EgressSubscriptionTabs
            subscriptions={view?.subscriptions ?? []}
            activeId={view?.activeSubscriptionId ?? "all"}
            t={t}
            onSelect={(id) => void run(() => updateEgressSettings(token ?? "", { activeSubscriptionId: id }))}
            onAdd={() => setDialogOpen(true)}
          />
          <Typography variant="caption" color="text.secondary">
            {t("settings.egress.manualHint")}
          </Typography>
          <TextField
            size="small"
            fullWidth
            label={t("settings.egress.subscriptionUrl")}
            value={subscriptionUrl}
            onChange={(event) => setSubscriptionUrl(event.target.value)}
            placeholder={t("settings.egress.subscriptionPlaceholder")}
            data-testid="egress-subscription-url"
          />
          <TextField
            size="small"
            fullWidth
            label={t("settings.egress.binaryPath")}
            value={binaryPath}
            onChange={(event) => setBinaryPath(event.target.value)}
            onBlur={() => {
              if (binaryPath !== (view?.binaryPath ?? "")) void save({ binaryPath });
            }}
            placeholder={t("settings.egress.binaryPathPlaceholder")}
            helperText={t("settings.egress.binaryPathHint")}
            data-testid="egress-binary-path"
          />
          <Stack direction="row" spacing={1}>
            <Button
              size="small"
              variant="contained"
              startIcon={<RefreshIcon />}
              disabled={busy || !subscriptionUrl.trim()}
              onClick={() => void run(async () => {
                const subs = view?.subscriptions ?? [];
                const activeId = view?.activeSubscriptionId ?? "all";
                const url = subscriptionUrl.trim();
                let subscriptions: EgressSubscription[];
                let targetId: string | undefined;
                if (activeId !== "all") {
                  subscriptions = subs.map((sub) => sub.id === activeId ? { ...sub, url } : sub);
                  targetId = activeId;
                } else if (subs.length === 1) {
                  subscriptions = subs.map((sub) => ({ ...sub, url }));
                  targetId = subs[0]!.id;
                } else {
                  targetId = `sub-${Date.now().toString(36)}`;
                  subscriptions = [...subs, {
                    id: targetId,
                    alias: `订阅 ${subs.length + 1}`,
                    url,
                    autoUpdate: false,
                    intervalMinutes: 0,
                    userAgent: "",
                    sortOrder: subs.length + 1,
                  }];
                }
                await updateEgressSettings(token ?? "", { subscriptions, binaryPath: binaryPath.trim() });
                await pullEgressSubscription(token ?? "", targetId);
              })}
              data-testid="egress-pull-button"
            >
              {t("settings.egress.pull")}
            </Button>
            <Button
              size="small"
              startIcon={<NetworkCheckIcon />}
              disabled={busy || !view?.enabled}
              onClick={() => void run(async () => {
                const result = await testEgressExit(token ?? "");
                setTestResult(result);
              })}
              data-testid="egress-test-button"
            >
              {t("settings.egress.test")}
            </Button>
            <Button
              size="small"
              startIcon={<SettingsOutlinedIcon />}
              onClick={() => setDialogOpen(true)}
              data-testid="egress-subscription-settings"
            >
              {t("settings.egress.subscriptionSettings")}
            </Button>
            <Button
              size="small"
              startIcon={<UploadFileIcon />}
              disabled={busy}
              onClick={() => fileInputRef.current?.click()}
              data-testid="egress-import-clash"
            >
              {t("settings.egress.importClash")}
            </Button>
            <input
              ref={fileInputRef}
              type="file"
              accept=".yaml,.yml,.txt"
              hidden
              data-testid="egress-import-clash-input"
              onChange={(event) => {
                const file = event.target.files?.[0];
                event.target.value = "";
                if (!file) return;
                void run(async () => {
                  await importEgressClashFile(token ?? "", file);
                  setActionError(null);
                });
              }}
            />
          </Stack>
          <Typography variant="caption" color="text.secondary">
            {t("settings.egress.importHint")}
          </Typography>
          <Typography variant="caption" color="text.secondary">
            {t("settings.egress.autoDetails", { port: String(view?.proxyPort ?? 18089) })}
          </Typography>
          {testResult ? (
            <Alert severity="success">
              {t("settings.egress.testResult", { ip: testResult.ip, ms: String(testResult.latencyMs) })}
            </Alert>
          ) : null}
          {actionError || egress.error ? (
            <Alert severity="error">{actionError || egress.error}</Alert>
          ) : null}

          {view?.processError ? <Alert severity="warning">{view.processError}</Alert> : null}
          {view?.portNotice ? <Alert severity="info">{view.portNotice}</Alert> : null}
        </Stack>
      </Paper>
      <Paper variant="outlined">
        <Stack direction="row" alignItems="center" justifyContent="space-between" spacing={1} useFlexGap sx={{ px: 2, pt: 1.5, flexWrap: "wrap" }}>
          <Typography variant="subtitle2" fontWeight={800}>
            {t("settings.egress.pool", { exits: String(view?.exits.length ?? 0), nodes: String(view?.nodes.length ?? 0) })}
          </Typography>
          {view?.probedAt ? (
            <Typography variant="caption" color="text.secondary">
              {new Date(view.probedAt).toLocaleString()}
            </Typography>
          ) : null}
        </Stack>
        <Stack direction="row" spacing={1} useFlexGap sx={{ px: 2, pt: 1, pb: 0.5, flexWrap: "wrap" }}>
          <Button size="small" variant={sortBy === "latency" ? "contained" : "outlined"} onClick={() => setSortBy("latency")} data-testid="egress-sort-latency">
            {t("settings.egress.sortLatency")}
          </Button>
          <Button size="small" variant={sortBy === "ip" ? "contained" : "outlined"} onClick={() => setSortBy("ip")} data-testid="egress-sort-ip">
            {t("settings.egress.sortIp")}
          </Button>
          <Button size="small" variant={sortBy === "region" ? "contained" : "outlined"} onClick={() => setSortBy("region")} data-testid="egress-sort-region">
            {t("settings.egress.sortRegion")}
          </Button>
          <Button size="small" variant={showAll ? "contained" : "outlined"} onClick={() => setShowAll((value) => !value)} data-testid="egress-show-all">
            {showAll ? t("settings.egress.showAvailable") : t("settings.egress.showAll")}
          </Button>
          <Button
            size="small"
            color="warning"
            disabled={busy || !(view?.nodes ?? []).some((node) => node.status === "failed")}
            onClick={() => void run(() => clearFailedEgressNodes(token ?? ""))}
            data-testid="egress-clear-failed"
          >
            {t("settings.egress.clearFailed")}
          </Button>
        </Stack>
        <Box sx={{ mt: 1, maxHeight: 420, overflowY: "auto" }}>
          {rows.map(renderRow)}
          {rows.length === 0 ? (
            <Typography variant="body2" color="text.secondary" sx={{ p: 2 }}>
              {t("settings.egress.empty")}
            </Typography>
          ) : null}
        </Box>
      </Paper>
      <EgressSubscriptionDialog
        open={dialogOpen}
        subscriptions={view?.subscriptions ?? []}
        t={t}
        onClose={() => setDialogOpen(false)}
        onChange={(subscriptions) => void run(() => updateEgressSettings(token ?? "", { subscriptions }))}
      />
    </Stack>
  );
}
