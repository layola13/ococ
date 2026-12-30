import { useCallback, useEffect, useState } from "react";
import {
  Alert, Box, Button, Chip, CircularProgress, Dialog, DialogActions, DialogContent, DialogTitle,
  Paper, Stack, TextField, Typography
} from "@mui/material";
import type { TranslateFn } from "../i18n";
import {
  connectConnector, disconnectConnector, invokeConnector, listConnectors,
  type ConnectorView, type ConnectorInvokeResult
} from "../state/codexClient";

type Props = { token: string; t: TranslateFn };

/**
 * Connector management settings panel (whitepaper stages 0-3).
 *
 * SECURITY: the API key is entered in this dedicated dialog and sent directly
 * to the backend Vault. It is never placed in the chat composer, never stored
 * in React state longer than the input, and never echoed after submission.
 */
export function ConnectorSettingsPanel({ token, t }: Props) {
  const [connectors, setConnectors] = useState<ConnectorView[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [keyTarget, setKeyTarget] = useState<ConnectorView | null>(null);
  const [keyInput, setKeyInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [testing, setTesting] = useState<string | null>(null);
  const [testResult, setTestResult] = useState<{ id: string; ok: boolean; message: string } | null>(null);

  const refresh = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      setConnectors(await listConnectors(token));
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setLoading(false);
    }
  }, [token]);

  useEffect(() => { void refresh(); }, [refresh]);

  const onConnect = async () => {
    if (!keyTarget) return;
    setBusy(true);
    setError(null);
    try {
      await connectConnector(token, keyTarget.id, keyInput);
      setKeyInput("");
      setKeyTarget(null);
      await refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  const onDisconnect = async (id: string) => {
    setBusy(true);
    setError(null);
    try {
      await disconnectConnector(token, id);
      await refresh();
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  /** First-call verification: harmless read (models-list) after connecting. */
  const onVerify = async (c: ConnectorView) => {
    const readOp = c.operations.find((o) => o.level === "L0" && o.id.includes("list")) ?? c.operations.find((o) => o.level === "L0");
    if (!readOp) return;
    setTesting(c.id);
    setTestResult(null);
    try {
      const params: Record<string, unknown> = {};
      for (const p of readOp.params) if (p.required === false) continue;
      const result: ConnectorInvokeResult = await invokeConnector(token, c.id, readOp.id, params);
      if (result.ok) {
        const data = result.data as { data?: unknown[] } | null;
        const count = Array.isArray(data?.data) ? data.data.length : undefined;
        setTestResult({ id: c.id, ok: true, message: count !== undefined ? `Verified — ${count} models returned` : "Verified — read succeeded" });
      } else {
        setTestResult({ id: c.id, ok: false, message: `${result.category}: ${result.message}` });
      }
    } catch (e) {
      setTestResult({ id: c.id, ok: false, message: e instanceof Error ? e.message : String(e) });
    } finally {
      setTesting(null);
    }
  };

  return (
    <Stack spacing={2} sx={{ p: 1 }}>
      <Typography variant="h6">{t("Connectors" as never) || "Connectors"}</Typography>
      <Typography variant="body2" color="text.secondary">
        {t("connectors.intro" as never) || "Connect external services so the AI can use them. Keys are stored in a secure Vault and never appear in chat."}
      </Typography>
      {error && <Alert severity="error">{error}</Alert>}
      {loading ? (
        <Box sx={{ display: "flex", justifyContent: "center", p: 3 }}><CircularProgress size={24} /></Box>
      ) : (
        <Stack spacing={1.5}>
          {connectors.map((c) => (
            <Paper key={c.id} variant="outlined" sx={{ p: 1.5 }}>
              <Stack direction="row" spacing={1} alignItems="center" flexWrap="wrap">
                <Typography variant="subtitle2">{c.title}</Typography>
                <Chip size="small" label={c.connection.connected ? `Connected ····${c.connection.fingerprint ?? ""}` : "Not connected"} color={c.connection.connected ? "success" : "default"} />
                <Box sx={{ flex: 1 }} />
                {c.connection.connected ? (
                  <>
                    <Button size="small" onClick={() => void onVerify(c)} disabled={testing === c.id || busy}>
                      {testing === c.id ? <CircularProgress size={16} /> : "Verify"}
                    </Button>
                    <Button size="small" color="error" onClick={() => void onDisconnect(c.id)} disabled={busy}>Disconnect</Button>
                  </>
                ) : (
                  <Button size="small" variant="contained" onClick={() => { setKeyTarget(c); setKeyInput(""); }}>Connect</Button>
                )}
              </Stack>
              <Typography variant="caption" color="text.secondary" sx={{ mt: 0.5, display: "block" }}>{c.description}</Typography>
              <Stack direction="row" spacing={0.5} sx={{ mt: 0.75 }} flexWrap="wrap">
                {c.operations.map((op) => (
                  <Chip key={op.id} size="small" variant="outlined" label={`${op.title} · ${op.level}`} />
                ))}
              </Stack>
              {testResult?.id === c.id && (
                <Alert severity={testResult.ok ? "success" : "warning"} sx={{ mt: 1 }}>{testResult.message}</Alert>
              )}
            </Paper>
          ))}
        </Stack>
      )}

      <Dialog open={Boolean(keyTarget)} onClose={() => { setKeyTarget(null); setKeyInput(""); }} fullWidth maxWidth="xs">
        <DialogTitle>Connect {keyTarget?.title ?? ""}</DialogTitle>
        <DialogContent>
          <Typography variant="body2" color="text.secondary" sx={{ mb: 1.5 }}>
            Paste your API key below. It is sent directly to the secure credential Vault — it is never stored in chat history or shown again.
          </Typography>
          <Typography variant="caption" color="text.secondary">
            Allowed host: {keyTarget?.apiHosts.join(", ") ?? ""}
          </Typography>
          <TextField
            autoFocus
            fullWidth
            type="password"
            label="API Key"
            value={keyInput}
            onChange={(e) => setKeyInput(e.target.value)}
            onKeyDown={(e) => { if (e.key === "Enter" && keyInput.trim() && !busy) void onConnect(); }}
            sx={{ mt: 1 }}
          />
        </DialogContent>
        <DialogActions>
          <Button onClick={() => { setKeyTarget(null); setKeyInput(""); }}>Cancel</Button>
          <Button variant="contained" onClick={() => void onConnect()} disabled={!keyInput.trim() || busy}>
            {busy ? <CircularProgress size={16} /> : "Save to Vault"}
          </Button>
        </DialogActions>
      </Dialog>
    </Stack>
  );
}
