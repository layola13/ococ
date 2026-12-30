import { Chip, Stack } from "@mui/material";
import AddIcon from "@mui/icons-material/Add";
import type { EgressSubscription } from "@codex-ui/shared";
import type { TranslateFn } from "../i18n";

const ALL_SUBSCRIPTIONS_ID = "all";

export interface EgressSubscriptionTabsProps {
  subscriptions: EgressSubscription[];
  activeId: string;
  t: TranslateFn;
  onSelect: (id: string) => void;
  onAdd?: () => void;
  dense?: boolean;
}

export function EgressSubscriptionTabs({ subscriptions, activeId, t, onSelect, onAdd, dense = false }: EgressSubscriptionTabsProps) {
  return (
    <Stack direction="row" spacing={dense ? 0.3 : 0.5} useFlexGap sx={{ flexWrap: "wrap", alignItems: "center" }}>
      <Chip
        size="small"
        clickable
        label={t("settings.egress.tabAll")}
        variant={activeId === ALL_SUBSCRIPTIONS_ID ? "filled" : "outlined"}
        color={activeId === ALL_SUBSCRIPTIONS_ID ? "primary" : "default"}
        onClick={() => onSelect(ALL_SUBSCRIPTIONS_ID)}
        data-testid="egress-tab-all"
      />
      {subscriptions.map((subscription) => (
        <Chip
          key={subscription.id}
          size="small"
          clickable
          label={subscription.alias}
          variant={activeId === subscription.id ? "filled" : "outlined"}
          color={activeId === subscription.id ? "primary" : "default"}
          onClick={() => onSelect(subscription.id)}
          data-testid={`egress-tab-${subscription.id}`}
        />
      ))}
      {onAdd ? (
        <Chip
          size="small"
          clickable
          icon={<AddIcon fontSize="small" />}
          label={t("settings.egress.tabAdd")}
          variant="outlined"
          onClick={onAdd}
          data-testid="egress-tab-add"
        />
      ) : null}
    </Stack>
  );
}
