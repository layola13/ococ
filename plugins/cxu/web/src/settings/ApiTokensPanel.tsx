import { useCallback, useEffect, useState } from "react";
import {
  Alert,
  Box,
  Button,
  Checkbox,
  Chip,
  CircularProgress,
  Dialog,
  DialogActions,
  DialogContent,
  DialogTitle,
  Divider,
  FormControlLabel,
  IconButton,
  MenuItem,
  Paper,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  TextField,
  Tooltip,
  Typography
} from "@mui/material";
import ContentCopyIcon from "@mui/icons-material/ContentCopy";
import DeleteOutlineIcon from "@mui/icons-material/DeleteOutline";
import KeyIcon from "@mui/icons-material/Key";
import RefreshIcon from "@mui/icons-material/Refresh";
import type { TranslateFn } from "../i18n";
import {
  createApiToken,
  deleteApiToken,
  fetchAgentPermissionCatalogue,
  listApiTokens,
  type ApiTokenRecord,
  type CreatedApiToken
} from "../state/codexClient";

export interface ApiTokensPanelProps {
  token: string | null | undefined;
  t: TranslateFn;
}

const ALL = "*";

export function ApiTokensPanel({ token, t }: ApiTokensPanelProps) {
  const [tokens, setTokens] = useState<ApiTokenRecord[]>([]);
  const [scopes, setScopes] = useState<string[]>([]);
  const [catalogue, setCatalogue] = useState<Record<string, string>>({});
  const [enabled, setEnabled] = useState(true);
  const [disabledReason, setDisabledReason] = useState<string | null>(null);
  const [selected, setSelected] = useState<string[]>([]);
  const [allScopes, setAllScopes] = useState(false);
  const [name, setName] = useState("");
  const [expiresInDays, setExpiresInDays] = useState<number | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [created, setCreated] = useState<CreatedApiToken | null>(null);
  const [copied, setCopied] = useState(false);

  const load = useCallback(async () => {
    if (!token) return;
    setBusy(true);
    setError(null);
    try {
      // Capabilities carries the platform gate flag; read it first so a disabled
      // server shows a clean notice instead of a 403 error from the token list.
      const meta = await fetchAgentPermissionCatalogue(token);
      setEnabled(meta.enabled);
      setDisabledReason(meta.reason ?? null);
      setScopes(meta.scopes);
      setCatalogue(meta.catalogue);
      if (!meta.enabled) {
        setTokens([]);
        return;
      }
      setTokens(await listApiTokens(token));
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  }, [token]);

  useEffect(() => {
    void load();
  }, [load]);

  const toggleScope = (scope: string) => {
    setAllScopes(false);
    setSelected((current) =>
      current.includes(scope) ? current.filter((s) => s !== scope) : [...current, scope]
    );
  };

  const handleCreate = async () => {
    if (!token || busy) return;
    if (!name.trim()) {
      setError(t("settings.apiTokens.nameRequired"));
      return;
    }
    if (!allScopes && selected.length === 0) {
      setError(t("settings.apiTokens.scopeRequired"));
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const made = await createApiToken(token, name.trim(), allScopes ? [ALL] : selected, expiresInDays);
      setCreated(made);
      setName("");
      setSelected([]);
      setAllScopes(false);
      setExpiresInDays(null);
      setCopied(false);
      await load();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async (id: string) => {
    if (!token || busy) return;
    setBusy(true);
    setError(null);
    try {
      await deleteApiToken(token, id);
      await load();
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  };

  const handleCopy = async () => {
    if (!created) return;
    try {
      await navigator.clipboard.writeText(created.key);
      setCopied(true);
    } catch {
      setCopied(false);
    }
  };

  const sortedScopes = [...scopes].sort((a, b) => a.localeCompare(b));
  const formatDate = (ms: number | null): string => {
    if (ms === null) return t("settings.apiTokens.never");
    const date = new Date(ms);
    if (Number.isNaN(date.getTime())) return "-";
    return date.toLocaleString();
  };
  const isExpired = (expiresAt: number | null): boolean => expiresAt !== null && expiresAt <= Date.now();

  return (
    <Stack spacing={2} data-testid="api-tokens-panel">
      <Paper variant="outlined" sx={{ p: 2 }}>
        <Stack spacing={1.5}>
          <Stack direction="row" alignItems="center" spacing={1}>
            <KeyIcon fontSize="small" />
            <Typography variant="h6" fontWeight={800}>{t("settings.apiTokens.title")}</Typography>
            {busy ? <CircularProgress size={16} /> : null}
            <Tooltip title={t("settings.apiTokens.refresh")}>
              <IconButton size="small" onClick={() => void load()} data-testid="api-tokens-refresh">
                <RefreshIcon fontSize="small" />
              </IconButton>
            </Tooltip>
          </Stack>
          <Typography variant="body2" color="text.secondary">
            {t("settings.apiTokens.description")}
          </Typography>
          {!enabled ? (
            <Alert severity="info" variant="outlined" data-testid="api-tokens-disabled">
              {disabledReason ?? t("settings.apiTokens.disabled")}
            </Alert>
          ) : (
            <>
              <Alert severity="warning" variant="outlined">
                {t("settings.apiTokens.onceHint")}
              </Alert>
            </>
          )}
          {error ? <Alert severity="error">{error}</Alert> : null}

          {enabled ? (
          <>
          <Divider />
          <Typography variant="subtitle2" fontWeight={700}>{t("settings.apiTokens.createTitle")}</Typography>
          <TextField
            size="small"
            fullWidth
            label={t("settings.apiTokens.name")}
            value={name}
            onChange={(event) => setName(event.target.value)}
            inputProps={{ maxLength: 120 }}
            data-testid="api-token-name"
          />
          <TextField
            select
            size="small"
            fullWidth
            label={t("settings.apiTokens.expiry")}
            value={expiresInDays === null ? "never" : String(expiresInDays)}
            onChange={(event) => setExpiresInDays(event.target.value === "never" ? null : Number(event.target.value))}
            data-testid="api-token-expiry"
          >
            <MenuItem value="never">{t("settings.apiTokens.expiryNever")}</MenuItem>
            <MenuItem value={30}>{t("settings.apiTokens.expiryDays", { days: 30 })}</MenuItem>
            <MenuItem value={90}>{t("settings.apiTokens.expiryDays", { days: 90 })}</MenuItem>
            <MenuItem value={365}>{t("settings.apiTokens.expiryDays", { days: 365 })}</MenuItem>
          </TextField>
          <FormControlLabel
            control={
              <Checkbox
                checked={allScopes}
                onChange={(event) => {
                  setAllScopes(event.target.checked);
                  if (event.target.checked) setSelected([]);
                }}
                data-testid="api-token-all-scopes"
              />
            }
            label={<Typography variant="body2" fontWeight={700}>{t("settings.apiTokens.allScopes")}</Typography>}
          />
          <Typography variant="caption" color="text.secondary">
            {t("settings.apiTokens.allScopesHint")}
          </Typography>
          <Box
            sx={{
              maxHeight: 220,
              overflow: "auto",
              border: "1px solid",
              borderColor: "divider",
              borderRadius: 1,
              p: 1,
              opacity: allScopes ? 0.5 : 1
            }}
          >
            <Stack>
              {sortedScopes.map((scope) => (
                <FormControlLabel
                  key={scope}
                  control={
                    <Checkbox
                      size="small"
                      checked={allScopes || selected.includes(scope)}
                      disabled={allScopes}
                      onChange={() => toggleScope(scope)}
                      data-testid={`api-token-scope-${scope}`}
                    />
                  }
                  label={
                    <Stack>
                      <Typography variant="body2" fontFamily="monospace">{scope}</Typography>
                      <Typography variant="caption" color="text.secondary">
                        {catalogue[scope] ?? scope}
                      </Typography>
                    </Stack>
                  }
                />
              ))}
            </Stack>
          </Box>
          <Button
            variant="contained"
            onClick={() => void handleCreate()}
            disabled={busy || (!allScopes && selected.length === 0) || !name.trim()}
            data-testid="api-token-create"
          >
            {t("settings.apiTokens.create")}
          </Button>
          </>
          ) : null}
        </Stack>
      </Paper>

      <Paper variant="outlined" sx={{ p: 2 }}>
        <Typography variant="subtitle2" fontWeight={700} sx={{ mb: 1 }}>
          {t("settings.apiTokens.existing")} ({tokens.length})
        </Typography>
        {tokens.length === 0 ? (
          <Typography variant="body2" color="text.secondary">{t("settings.apiTokens.empty")}</Typography>
        ) : (
          <TableContainer>
            <Table size="small">
              <TableHead>
                <TableRow>
                  <TableCell>{t("settings.apiTokens.name")}</TableCell>
                  <TableCell>{t("settings.apiTokens.token")}</TableCell>
                  <TableCell>{t("settings.apiTokens.scopes")}</TableCell>
                  <TableCell>{t("settings.apiTokens.lastUsed")}</TableCell>
                  <TableCell>{t("settings.apiTokens.expires")}</TableCell>
                  <TableCell align="right">{t("settings.apiTokens.actions")}</TableCell>
                </TableRow>
              </TableHead>
              <TableBody>
                {tokens.map((entry) => (
                  <TableRow key={entry.id} data-testid={`api-token-row-${entry.id}`}>
                    <TableCell>{entry.name}</TableCell>
                    <TableCell>
                      <Typography variant="body2" fontFamily="monospace">{entry.keyPreview}</Typography>
                    </TableCell>
                    <TableCell>
                      {entry.allScopes ? (
                        <Chip size="small" color="primary" label={t("settings.apiTokens.allScopes")} />
                      ) : (
                        <Typography variant="caption" fontFamily="monospace" color="text.secondary">
                          {entry.scopes.join(", ")}
                        </Typography>
                      )}
                    </TableCell>
                    <TableCell>
                      <Typography variant="caption" color="text.secondary">{formatDate(entry.lastUsedAt)}</Typography>
                    </TableCell>
                    <TableCell>
                      {isExpired(entry.expiresAt) ? (
                        <Chip size="small" color="error" label={t("settings.apiTokens.expired")} />
                      ) : (
                        <Typography variant="caption" color="text.secondary">{formatDate(entry.expiresAt)}</Typography>
                      )}
                    </TableCell>
                    <TableCell align="right">
                      <Tooltip title={t("settings.apiTokens.delete")}>
                        <IconButton
                          size="small"
                          color="error"
                          disabled={busy}
                          onClick={() => void handleDelete(entry.id)}
                          data-testid={`api-token-delete-${entry.id}`}
                        >
                          <DeleteOutlineIcon fontSize="small" />
                        </IconButton>
                      </Tooltip>
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </TableContainer>
        )}
      </Paper>

      <Dialog
        open={created !== null}
        onClose={() => setCreated(null)}
        maxWidth="sm"
        fullWidth
        data-testid="api-token-reveal-dialog"
      >
        <DialogTitle>{t("settings.apiTokens.createdTitle")}</DialogTitle>
        <DialogContent>
          <Stack spacing={2} sx={{ mt: 0.5 }}>
            <Alert severity="warning" variant="filled">
              {t("settings.apiTokens.onceWarning")}
            </Alert>
            <Typography
              component="code"
              sx={{
                display: "block",
                p: 1.5,
                borderRadius: 1,
                bgcolor: "action.hover",
                fontFamily: "monospace",
                wordBreak: "break-all",
                fontSize: "0.9rem"
              }}
              data-testid="api-token-secret"
            >
              {created?.key}
            </Typography>
          </Stack>
        </DialogContent>
        <DialogActions>
          <Button onClick={() => void handleCopy()} startIcon={<ContentCopyIcon />} data-testid="api-token-copy">
            {copied ? t("settings.apiTokens.copied") : t("settings.apiTokens.copy")}
          </Button>
          <Button
            variant="contained"
            onClick={() => setCreated(null)}
            data-testid="api-token-done"
          >
            {t("settings.apiTokens.done")}
          </Button>
        </DialogActions>
      </Dialog>
    </Stack>
  );
}
