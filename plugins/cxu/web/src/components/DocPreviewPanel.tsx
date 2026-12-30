import { useEffect, useState } from "react";
import { Alert, Box, Button, CircularProgress, Paper, Stack, TextField, Typography } from "@mui/material";
import { fetchWorkspaceFile } from "../state/codexClient";
import { MarkdownMessage } from "./MarkdownMessage";
import type { TranslateFn } from "../i18n";

type Props = {
  path: string | null;
  token: string | null;
  t: TranslateFn;
};

function decodeBase64Text(dataBase64: string): string {
  const binary = atob(dataBase64);
  const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
  return new TextDecoder("utf-8").decode(bytes);
}

/** 文档预览：Markdown 渲染、PDF 内嵌、文本直读。路径可由指挥中心推送打开，也可手动输入。 */
export function DocPreviewPanel({ path, token, t }: Props) {
  const [draftPath, setDraftPath] = useState(path ?? "");
  const [activePath, setActivePath] = useState(path ?? "");
  const [markdown, setMarkdown] = useState<string | null>(null);
  const [pdfUrl, setPdfUrl] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    if (path) {
      setDraftPath(path);
      setActivePath(path);
    }
  }, [path]);

  const [reloadNonce, setReloadNonce] = useState(0);
  const openPath = (next: string) => {
    // 同一路径再次回车/点击也要重新加载（activePath 不变时 effect 不会重跑，用 nonce 强制）。
    if (next.trim() === activePath.trim()) setReloadNonce((n) => n + 1);
    else setActivePath(next);
  };

  useEffect(() => {
    setMarkdown(null);
    setPdfUrl(null);
    setError(null);
    if (!activePath.trim()) { setLoading(false); return; }
    const target = activePath.trim();
    const lower = target.toLowerCase();
    const controller = new AbortController();
    setLoading(true);
    void (async () => {
      try {
        if (lower.endsWith(".pdf")) {
          if (!token) throw new Error("Session token unavailable");
          const response = await fetch("/api/workspace/pdf", {
            method: "POST",
            headers: { "content-type": "application/json", "x-codex-ui-token": token },
            body: JSON.stringify({ path: target }),
            signal: controller.signal,
          });
          if (!response.ok) {
            const body = await response.json().catch(() => ({})) as { error?: string };
            throw new Error(body.error ?? `PDF preview failed (${response.status})`);
          }
          const blob = await response.blob();
          if (!controller.signal.aborted) setPdfUrl(URL.createObjectURL(blob));
        } else {
          if (!token) throw new Error("Session token unavailable");
          const { dataBase64 } = await fetchWorkspaceFile(token, target);
          if (!controller.signal.aborted) setMarkdown(decodeBase64Text(dataBase64));
        }
      } catch (err) {
        if (!controller.signal.aborted) setError(err instanceof Error ? err.message : String(err));
      } finally {
        if (!controller.signal.aborted) setLoading(false);
      }
    })();
    return () => {
      controller.abort();
      setLoading(false);
      setPdfUrl((current) => {
        if (current) URL.revokeObjectURL(current);
        return null;
      });
    };
  }, [activePath, token, reloadNonce]);

  const isPdf = activePath.trim().toLowerCase().endsWith(".pdf");

  return (
    <Box sx={{ height: "100%", minHeight: 0, display: "grid", gridTemplateRows: "auto minmax(0, 1fr)", p: 1 }} data-testid="doc-preview-panel">
      <Paper variant="outlined" sx={{ p: 1, mb: 1 }}>
        <Stack direction={{ xs: "column", sm: "row" }} spacing={1}>
          <TextField
            size="small"
            label={t("sidechat.preview")}
            value={draftPath}
            onChange={(event) => setDraftPath(event.target.value)}
            onKeyDown={(event) => { if (event.key === "Enter") openPath(draftPath); }}
            placeholder="D:/path/to/report.md 或 report.pdf"
            sx={{ flex: 1 }}
          />
          <Button size="small" disabled={!draftPath.trim() || loading} onClick={() => openPath(draftPath)}>
            {loading ? <CircularProgress size={14} /> : t("sidechat.send")}
          </Button>
        </Stack>
      </Paper>
      <Paper variant="outlined" sx={{ minHeight: 0, overflow: "auto", p: isPdf ? 0 : 2 }}>
        {!activePath.trim() ? (
          <Box sx={{ display: "grid", placeItems: "center", minHeight: 200, color: "text.secondary", p: 2, textAlign: "center" }}>
            <Typography variant="body2">{t("sidechat.previewEmpty")}</Typography>
          </Box>
        ) : error ? (
          <Alert severity="warning" sx={{ m: 1 }}>{error}</Alert>
        ) : isPdf ? (
          pdfUrl ? (
            <Box component="iframe" title={activePath} src={pdfUrl} sx={{ width: "100%", height: "100%", minHeight: 400, border: 0, display: "block" }} />
          ) : (
            <Box sx={{ display: "grid", placeItems: "center", p: 3 }}><CircularProgress size={20} /></Box>
          )
        ) : markdown !== null ? (
          <MarkdownMessage text={markdown} />
        ) : (
          <Box sx={{ display: "grid", placeItems: "center", p: 3 }}><CircularProgress size={20} /></Box>
        )}
      </Paper>
    </Box>
  );
}
