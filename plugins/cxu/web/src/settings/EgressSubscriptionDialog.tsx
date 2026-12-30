import { useEffect, useState } from "react";
import {
  Button,
  Checkbox,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableRow,
  TextField,
  Tooltip,
} from "@mui/material";
import AddIcon from "@mui/icons-material/Add";
import DeleteOutlineIcon from "@mui/icons-material/DeleteOutline";
import ContentCopyIcon from "@mui/icons-material/ContentCopy";
import CloseIcon from "@mui/icons-material/Close";
import type { EgressSubscription } from "@codex-ui/shared";
import type { TranslateFn } from "../i18n";

export interface EgressSubscriptionDialogProps {
  open: boolean;
  subscriptions: EgressSubscription[];
  t: TranslateFn;
  onClose: () => void;
  onChange: (subscriptions: EgressSubscription[]) => void;
}

export function EgressSubscriptionDialog({ open, subscriptions, t, onClose, onChange }: EgressSubscriptionDialogProps) {
  const [selected, setSelected] = useState<string | null>(null);
  const [draft, setDraft] = useState<EgressSubscription[]>(subscriptions);

  useEffect(() => {
    if (!open) return;
    setDraft(subscriptions);
    setSelected(null);
  }, [open, subscriptions]);

  const sync = (next: EgressSubscription[]): void => {
    setDraft(next);
  };
  const save = (): void => {
    onChange(draft);
    onClose();
  };
  const update = (id: string, patch: Partial<EgressSubscription>): void => {
    sync(draft.map((subscription) => subscription.id === id ? { ...subscription, ...patch } : subscription));
  };
  const add = (): void => {
    const id = `sub-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 6)}`;
    sync([...draft, { id, alias: `订阅 ${draft.length + 1}`, url: "", autoUpdate: false, intervalMinutes: 0, userAgent: "", sortOrder: draft.length + 1 }]);
    setSelected(id);
  };
  const remove = (): void => {
    if (!selected) return;
    sync(draft.filter((subscription) => subscription.id !== selected));
    setSelected(null);
  };
  const share = (): void => {
    void navigator.clipboard?.writeText(JSON.stringify(draft, null, 2));
  };

  return (
    <Dialog open={open} onClose={onClose} fullWidth maxWidth="lg" data-testid="egress-subscription-dialog">
      <DialogTitle>{t("settings.egress.subscriptionDialogTitle")}</DialogTitle>
      <DialogContent>
        <Stack direction="row" spacing={1} sx={{ mb: 1.5 }}>
          <Button size="small" startIcon={<AddIcon />} onClick={add} data-testid="egress-sub-add">{t("settings.egress.add")}</Button>
          <Button size="small" color="error" startIcon={<DeleteOutlineIcon />} disabled={!selected} onClick={remove} data-testid="egress-sub-delete">{t("settings.egress.delete")}</Button>
          <Tooltip title={t("settings.egress.editHint")}>
            <span>{t("settings.egress.editHint")}</span>
          </Tooltip>
          <Button size="small" startIcon={<ContentCopyIcon />} onClick={share} data-testid="egress-sub-share">{t("settings.egress.share")}</Button>
          <Button size="small" startIcon={<CloseIcon />} onClick={save} data-testid="egress-sub-close">{t("settings.egress.close")}</Button>
        </Stack>
        <Table size="small">
          <TableHead>
            <TableRow>
              <TableCell padding="checkbox" />
              <TableCell>{t("settings.egress.colAlias")}</TableCell>
              <TableCell>{t("settings.egress.colUrl")}</TableCell>
              <TableCell>{t("settings.egress.colAutoUpdate")}</TableCell>
              <TableCell>{t("settings.egress.colInterval")}</TableCell>
              <TableCell>{t("settings.egress.colUserAgent")}</TableCell>
              <TableCell>{t("settings.egress.colSort")}</TableCell>
            </TableRow>
          </TableHead>
          <TableBody>
            {draft.map((subscription) => (
              <TableRow key={subscription.id} selected={selected === subscription.id} hover onClick={() => setSelected(subscription.id)}>
                <TableCell padding="checkbox">
                  <Checkbox size="small" checked={selected === subscription.id} onChange={() => setSelected(subscription.id)} />
                </TableCell>
                <TableCell sx={{ minWidth: 100 }}>
                  <TextField size="small" fullWidth value={subscription.alias} onClick={(event) => event.stopPropagation()} onChange={(event) => update(subscription.id, { alias: event.target.value })} />
                </TableCell>
                <TableCell sx={{ minWidth: 220 }}>
                  <TextField size="small" fullWidth value={subscription.url} placeholder="https://..." onClick={(event) => event.stopPropagation()} onChange={(event) => update(subscription.id, { url: event.target.value })} />
                </TableCell>
                <TableCell>
                  <Checkbox size="small" checked={subscription.autoUpdate} onClick={(event) => event.stopPropagation()} onChange={(event) => update(subscription.id, { autoUpdate: event.target.checked })} />
                </TableCell>
                <TableCell sx={{ width: 110 }}>
                  <TextField size="small" type="number" value={subscription.intervalMinutes} onClick={(event) => event.stopPropagation()} onChange={(event) => update(subscription.id, { intervalMinutes: Math.max(0, Number(event.target.value) || 0) })} />
                </TableCell>
                <TableCell sx={{ minWidth: 140 }}>
                  <TextField size="small" fullWidth value={subscription.userAgent} onClick={(event) => event.stopPropagation()} onChange={(event) => update(subscription.id, { userAgent: event.target.value })} />
                </TableCell>
                <TableCell sx={{ width: 90 }}>
                  <TextField size="small" type="number" value={subscription.sortOrder} onClick={(event) => event.stopPropagation()} onChange={(event) => update(subscription.id, { sortOrder: Number(event.target.value) || 0 })} />
                </TableCell>
              </TableRow>
            ))}
            {draft.length === 0 ? (
              <TableRow>
                <TableCell colSpan={7}>{t("settings.egress.noSubscriptions")}</TableCell>
              </TableRow>
            ) : null}
          </TableBody>
        </Table>
      </DialogContent>
      <DialogActions>
        <Button onClick={save} data-testid="egress-sub-done">{t("settings.egress.close")}</Button>
      </DialogActions>
    </Dialog>
  );
}
