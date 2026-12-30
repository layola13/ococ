import { useState } from "react";
import {
  Button,
  Chip,
  CircularProgress,
  Divider,
  List,
  ListItemButton,
  ListItemText,
  Popover,
  Stack,
  Typography,
} from "@mui/material";
import KeyboardArrowDownIcon from "@mui/icons-material/KeyboardArrowDown";
import PublicIcon from "@mui/icons-material/Public";
import SettingsOutlinedIcon from "@mui/icons-material/SettingsOutlined";
import type { EgressSettingsView } from "@codex-ui/shared";
import type { TranslateFn } from "../i18n";
import { EgressSubscriptionTabs } from "./EgressSubscriptionTabs";

export interface ComposerEgressChipProps {
  view: EgressSettingsView | null;
  t: TranslateFn;
  busy?: boolean;
  onSelect: (ip: string) => Promise<void>;
  onSwitchSubscription: (id: string) => Promise<void>;
  onToggle: (enabled: boolean) => Promise<void>;
  onOpenSettings: () => void;
}

export function ComposerEgressChip({ view, t, busy = false, onSelect, onSwitchSubscription, onToggle, onOpenSettings }: ComposerEgressChipProps) {
  const [anchor, setAnchor] = useState<HTMLElement | null>(null);
  const enabled = Boolean(view?.enabled);
  const selectedIp = view?.currentIp ?? view?.selectedIp ?? null;
  const label = enabled ? (selectedIp ?? t("settings.egress.noExit")) : t("settings.egress.direct");

  return (
    <>
      <Chip
        size="small"
        clickable
        icon={<PublicIcon fontSize="small" />}
        label={
          <Stack direction="row" spacing={0.5} alignItems="center">
            <Typography variant="caption" sx={{ fontWeight: 800 }}>{label}</Typography>
            <KeyboardArrowDownIcon fontSize="small" />
          </Stack>
        }
        onClick={(event) => setAnchor(event.currentTarget)}
        data-testid="composer-egress-chip"
        sx={{
          maxWidth: { xs: 150, sm: 220 },
          display: "inline-flex",
          bgcolor: enabled ? "background.paper" : "action.hover",
          border: "1px solid",
          borderColor: "divider",
          color: enabled ? "text.primary" : "text.secondary",
          "& .MuiChip-icon": { color: "inherit" },
          "& .MuiChip-label": { overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" },
        }}
      />
      <Popover
        open={Boolean(anchor)}
        anchorEl={anchor}
        onClose={() => setAnchor(null)}
        anchorOrigin={{ vertical: "bottom", horizontal: "left" }}
        transformOrigin={{ vertical: "top", horizontal: "left" }}
        PaperProps={{ sx: { width: { xs: 300, sm: 360 }, maxHeight: 460, p: 1.5, borderRadius: 2.5 } }}
      >
        <Stack spacing={1}>
          <Stack direction="row" justifyContent="space-between" alignItems="center">
            <Typography variant="subtitle2" fontWeight={800}>{t("settings.egress.title")}</Typography>
            {busy ? <CircularProgress size={16} /> : null}
          </Stack>
          <Typography variant="caption" color="text.secondary">
            {enabled
              ? t("settings.egress.currentExit", { ip: selectedIp ?? "-" })
              : t("settings.egress.disabledHint")}
          </Typography>
          <EgressSubscriptionTabs
            subscriptions={view?.subscriptions ?? []}
            activeId={view?.activeSubscriptionId ?? "all"}
            t={t}
            dense
            onSelect={(id) => void onSwitchSubscription(id)}
          />
          <Divider />
          <List dense disablePadding sx={{ maxHeight: 280, overflowY: "auto" }}>
            {(view?.exits ?? []).map((exit) => (
              <ListItemButton
                key={exit.nodeId}
                selected={exit.nodeId === view?.selectedNodeId || exit.ip === selectedIp}
                disabled={busy}
                onClick={() => void onSelect(exit.nodeId)}
                data-testid={`composer-egress-exit-${exit.ip}`}
              >
                <ListItemText
                  primary={`${exit.ip}  ·  ${exit.latencyMs}ms`}
                  secondary={[exit.city, exit.country].filter(Boolean).join(" / ") || exit.nodeName}
                  primaryTypographyProps={{ variant: "body2", fontWeight: 700 }}
                  secondaryTypographyProps={{ variant: "caption" }}
                />
              </ListItemButton>
            ))}
            {(view?.exits ?? []).length === 0 ? (
              <Typography variant="caption" color="text.secondary" sx={{ px: 1, py: 1 }}>
                {t("settings.egress.noExits")}
              </Typography>
            ) : null}
          </List>
          <Divider />
          <Stack direction="row" spacing={1}>
            <Button
              size="small"
              variant={enabled ? "outlined" : "contained"}
              disabled={busy}
              onClick={() => void onToggle(!enabled)}
              data-testid="composer-egress-toggle"
            >
              {enabled ? t("settings.egress.turnOff") : t("settings.egress.turnOn")}
            </Button>
            <Button size="small" startIcon={<SettingsOutlinedIcon />} onClick={onOpenSettings}>
              {t("settings.egress.settings")}
            </Button>
          </Stack>
        </Stack>
      </Popover>
    </>
  );
}
