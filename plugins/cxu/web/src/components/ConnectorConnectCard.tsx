import { useCallback, useEffect, useState } from "react";
import { Alert, Box, Button, Chip, Dialog, DialogActions, DialogContent, DialogTitle, Paper, Stack, TextField, Typography } from "@mui/material";
import { connectConnector, respondConnectorApproval, type CodexSocketClient } from "../state/codexClient";
import { asRecord, stringValue } from "../app/workbench/appUtils";

type KeyRequest = {
  requestId: string | number;
  connectorId: string;
  title: string;
  apiHosts: string[];
};

type ApprovalRequest = {
  requestId: string | number;
  connectorId: string;
  operation: string;
  title: string;
  display: Record<string, string>;
};

/**
 * In-chat secure connector card. The server emits `connector/key_requested`
 * with safe metadata only. The API key stays in this component's local input
 * state and is POSTed directly to the Vault-backed connect endpoint — it never
 * enters the chat composer, the transcript, or the model context.
 */
export function ConnectorConnectCard({ client, token }: { client: CodexSocketClient; token: string | null }) {
  const [request, setRequest] = useState<KeyRequest | null>(null);
  const [dialogOpen, setDialogOpen] = useState(false);
  const [keyInput, setKeyInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [approval, setApproval] = useState<ApprovalRequest | null>(null);
  const [approvalBusy, setApprovalBusy] = useState(false);
  const [approvalError, setApprovalError] = useState<string | null>(null);

  useEffect(() => {
    function onMessage(event: Event) {
      const detail = (event as CustomEvent<{ type?: string; message?: { method?: string; params?: unknown } }>).detail;
      if (detail?.type !== "codex.notification") return;
      const method = detail.message?.method ?? "";
      const params = asRecord(detail.message?.params);
      if (method === "connector/key_requested") {
        const connectorId = stringValue(params.connectorId);
        if (!connectorId) return;
        setRequest({
          requestId: (params.requestId as string | number) ?? "",
          connectorId,
          title: stringValue(params.title) || connectorId,
          apiHosts: Array.isArray(params.apiHosts) ? params.apiHosts.map(String) : [],
        });
        setKeyInput("");
        setError(null);
        setNotice(null);
        return;
      }
      if (method === "connector/approval_required") {
        const connectorId = stringValue(params.connectorId);
        if (!connectorId) return;
        setApproval({
          requestId: (params.requestId as string | number) ?? "",
          connectorId,
          operation: stringValue(params.operation) ?? "",
          title: stringValue(params.title) || connectorId,
          display: Object.fromEntries(Object.entries(asRecord(params.display)).map(([key, value]) => [key, String(value)])),
        });
        setApprovalError(null);
        return;
      }
      if (method === "connector/approval_resolved") {
        setApproval(null);
        setApprovalBusy(false);
        return;
      }
      if (method === "connector/key_saved") {
        setRequest(null);
        setDialogOpen(false);
        setKeyInput("");
        setNotice(params.connected === true
          ? "Connector connected and verified. You can now use it in this conversation."
          : `Connector key entry did not complete: ${stringValue(params.error) ?? (params.expired === true ? "expired" : "failed")}`);
      }
    }
    client.addEventListener("server-message", onMessage);
    return () => client.removeEventListener("server-message", onMessage);
  }, [client]);

  const saveKey = useCallback(async () => {
    if (!request || !token || !keyInput.trim() || busy) return;
    setBusy(true);
    setError(null);
    const key = keyInput;
    setKeyInput("");
    try {
      const result = await connectConnector(token, request.connectorId, key, request.requestId);
      if (!result.connected) throw new Error("Connector did not report a connected state");
      setDialogOpen(false);
      setRequest(null);
      setNotice("Connector connected and verified. You can now use it in this conversation.");
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setBusy(false);
    }
  }, [request, token, keyInput, busy]);

  const decide = useCallback(async (decision: "approve" | "deny") => {
    if (!approval || !token || approvalBusy) return;
    setApprovalBusy(true);
    setApprovalError(null);
    try {
      await respondConnectorApproval(token, approval.requestId, decision);
      setApproval(null);
      setNotice(decision === "approve" ? "Operation approved and executed." : "Operation denied.");
    } catch (cause) {
      setApprovalError(cause instanceof Error ? cause.message : String(cause));
    } finally {
      setApprovalBusy(false);
    }
  }, [approval, token, approvalBusy]);

  if (!request && !notice && !approval) return null;
  return (
    <Stack spacing={1.25} data-testid="connector-connect-card">
      {notice && <Alert severity="success" onClose={() => setNotice(null)}>{notice}</Alert>}
      {approval && (
        <Paper variant="outlined" sx={{ p: 1.5, borderRadius: 2 }} data-testid="connector-approval-card">
          <Stack spacing={1}>
            <Typography variant="subtitle2" sx={{ fontWeight: 850 }}>
              Approve {approval.operation} on {approval.title}?
            </Typography>
            {Object.entries(approval.display).map(([key, value]) => (
              <Typography key={key} variant="body2" sx={{ overflowWrap: "anywhere" }}>
                <strong>{key}:</strong> {value}
              </Typography>
            ))}
            {approvalError && <Alert severity="error">{approvalError}</Alert>}
            <Stack direction="row" spacing={1}>
              <Button
                data-testid="connector-approval-deny"
                size="small"
                color="error"
                disabled={approvalBusy}
                onClick={() => void decide("deny")}
              >
                Deny
              </Button>
              <Button
                data-testid="connector-approval-approve"
                size="small"
                variant="contained"
                disabled={approvalBusy || !token}
                onClick={() => void decide("approve")}
              >
                {approvalBusy ? "Working…" : "Approve"}
              </Button>
            </Stack>
          </Stack>
        </Paper>
      )}
      {request && (
        <Paper variant="outlined" sx={{ p: 1.5, borderRadius: 2 }}>
          <Stack spacing={1}>
            <Stack direction="row" alignItems="center" spacing={1}>
              <Typography variant="subtitle2" sx={{ fontWeight: 850 }}>{request.title}</Typography>
              <Chip size="small" label="Connector" />
            </Stack>
            <Typography variant="caption" color="text.secondary">
              {request.apiHosts.length > 0 ? `Allowed host: ${request.apiHosts.join(", ")}` : "Secure API key entry"}
            </Typography>
            <Button
              data-testid="connector-connect-button"
              variant="contained"
              size="small"
              onClick={() => setDialogOpen(true)}
              sx={{ alignSelf: "flex-start", borderRadius: 2 }}
            >
              Connect
            </Button>
          </Stack>
        </Paper>
      )}
      <Dialog
        open={dialogOpen}
        onClose={() => { if (!busy) { setDialogOpen(false); setKeyInput(""); } }}
        fullWidth
        maxWidth="xs"
        data-testid="connector-key-dialog"
      >
        <DialogTitle>Add custom connector</DialogTitle>
        <DialogContent>
          <Stack spacing={1.5} sx={{ mt: 0.5 }}>
            <Typography variant="body2" color="text.secondary">
              {request?.title}. The key is saved directly into the OS credential vault and never passes through the chat.
            </Typography>
            {request?.apiHosts.length ? (
              <Typography variant="caption" color="text.secondary">Allowed host: {request.apiHosts.join(", ")}</Typography>
            ) : null}
            <TextField
              autoFocus
              fullWidth
              type="password"
              label="API key"
              value={keyInput}
              onChange={(event) => setKeyInput(event.target.value)}
              onKeyDown={(event) => { if (event.key === "Enter") void saveKey(); }}
              inputProps={{ "data-testid": "connector-key-input", autoComplete: "off" }}
              disabled={busy}
            />
            {error && <Alert severity="error">{error}</Alert>}
          </Stack>
        </DialogContent>
        <DialogActions>
          <Button onClick={() => { setDialogOpen(false); setKeyInput(""); }} disabled={busy}>Cancel</Button>
          <Button
            data-testid="connector-save-key"
            variant="contained"
            onClick={() => void saveKey()}
            disabled={busy || !keyInput.trim() || !token}
          >
            {busy ? "Saving…" : "Add"}
          </Button>
        </DialogActions>
      </Dialog>
    </Stack>
  );
}
