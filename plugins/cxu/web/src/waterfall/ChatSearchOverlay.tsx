import { Box, Button, Chip, IconButton, Paper, Stack, TextField, Tooltip, Typography } from "@mui/material";
import CloseIcon from "@mui/icons-material/Close";
import DescriptionIcon from "@mui/icons-material/Description";
import ImageIcon from "@mui/icons-material/Image";
import KeyboardArrowDownIcon from "@mui/icons-material/KeyboardArrowDown";
import KeyboardArrowUpIcon from "@mui/icons-material/KeyboardArrowUp";
import MovieIcon from "@mui/icons-material/Movie";
import SearchIcon from "@mui/icons-material/Search";
import TextFieldsIcon from "@mui/icons-material/TextFields";
import AttachFileIcon from "@mui/icons-material/AttachFile";
import OpenInNewIcon from "@mui/icons-material/OpenInNew";
import type { TranslateFn } from "../i18n";
import type { ChatWaterfallRow } from "./types";

/* Chat-history search panel (user 2027-01-01): search the
   current conversation's text, attachments, images,
   videos and files. Extends the original transcript
   search overlay (prev/next jump + flash in the
   waterfall) with type filters, a result list with
   snippet/time/icon, and a dedicated image/video list
   view (thumbnail + filename + time, click jumps to the
   message). Media entries come only from real row data
   (item.images / item.files / previewUrl); nothing is
   invented when a conversation has no media. */

export type ChatSearchScope = "all" | "text" | "image" | "video" | "file" | "attachment";

export type ChatSearchMediaKind = "image" | "video" | "file";

export type ChatSearchMedia = {
  kind: ChatSearchMediaKind;
  name: string;
  url?: string;
  mediaType?: string;
};

export type ChatSearchResult = {
  rowIndex: number;
  row: ChatWaterfallRow;
  media?: ChatSearchMedia;
  snippet: string;
  time?: number;
};

type Props = {
  open: boolean;
  rows: ChatWaterfallRow[];
  term: string;
  scope: ChatSearchScope;
  selectedIndex: number;
  results: ChatSearchResult[];
  t: TranslateFn;
  onOpen: () => void;
  onClose: () => void;
  onTermChange: (term: string) => void;
  onScopeChange: (scope: ChatSearchScope) => void;
  onSelectIndex: (index: number) => void;
  onOpenMedia?: (url: string) => void;
};

const MAX_RENDERED_RESULTS = 200;

export function buildChatSearchResults(rows: ChatWaterfallRow[], term: string, scope: ChatSearchScope): ChatSearchResult[] {
  const needle = term.trim().toLowerCase();
  const browseMedia = !needle && scope !== "all" && scope !== "text";
  if (!needle && !browseMedia) {
    return [];
  }
  const results: ChatSearchResult[] = [];
  rows.forEach((row, rowIndex) => {
    const media = rowMedia(row);
    if (scope === "image" || scope === "video" || scope === "file" || scope === "attachment") {
      for (const entry of media) {
        if (scope !== "attachment" && entry.kind !== scope) continue;
        if (needle && !mediaMatches(entry, needle) && !rowMatchesTerm(row, needle)) continue;
        results.push({ rowIndex, row, media: entry, snippet: entry.name, time: rowTime(row) });
      }
      return;
    }
    if (scope === "text" && !isTextRow(row)) return;
    if (needle && !rowMatchesTerm(row, needle) && !media.some((entry) => mediaMatches(entry, needle))) return;
    results.push({ rowIndex, row, snippet: snippetFor(row, needle), time: rowTime(row) });
    if (scope === "all") {
      for (const entry of media) {
        if (needle && mediaMatches(entry, needle)) {
          results.push({ rowIndex, row, media: entry, snippet: entry.name, time: rowTime(row) });
        }
      }
    }
  });
  return results;
}

export function rowMedia(row: ChatWaterfallRow): ChatSearchMedia[] {
  const entries: ChatSearchMedia[] = [];
  const seen = new Set<string>();
  const push = (entry: ChatSearchMedia) => {
    const key = `${entry.kind}:${entry.url ?? ""}:${entry.name}`;
    if (seen.has(key)) return;
    seen.add(key);
    entries.push(entry);
  };
  for (const image of row.item.images ?? []) {
    if (image.url) push({ kind: "image", name: image.name || fileNameFromUrl(image.url) || "image", url: image.url, mediaType: "image/*" });
  }
  for (const file of row.item.files ?? []) {
    const kind = mediaKind(file.mediaType, file.name || file.path || file.url);
    push({ kind, name: file.name || fileNameFromUrl(file.path || file.url || "") || "attachment", url: file.url, mediaType: file.mediaType });
  }
  if (row.previewUrl) {
    const kind = mediaKind(undefined, row.previewUrl);
    if (kind !== "file") push({ kind, name: fileNameFromUrl(row.previewUrl) || kind, url: row.previewUrl });
  }
  if (row.kind === "imageGeneration" || row.kind === "imageView" || row.kind === "videoGeneration" || row.kind === "videoView") {
    const kind = row.kind.startsWith("video") ? "video" : "image";
    if (!entries.some((entry) => entry.kind === kind)) {
      push({ kind, name: row.title || kind, url: row.previewUrl });
    }
  }
  for (const grouped of row.groupedRows ?? []) {
    for (const entry of rowMedia(grouped)) push(entry);
  }
  return entries;
}

function mediaKind(mediaType: string | undefined, name: string | undefined): ChatSearchMediaKind {
  const mime = (mediaType ?? "").toLowerCase();
  if (mime.startsWith("image/")) return "image";
  if (mime.startsWith("video/")) return "video";
  const lower = (name ?? "").toLowerCase().split(/[?#]/)[0];
  if (/\.(png|jpe?g|gif|webp|bmp|svg|avif|heic)$/.test(lower)) return "image";
  if (/\.(mp4|webm|mov|m4v|mkv|avi)$/.test(lower)) return "video";
  return "file";
}

function fileNameFromUrl(url: string): string {
  if (!url || url.startsWith("data:")) return "";
  const clean = url.split(/[?#]/)[0];
  const name = clean.split("/").filter(Boolean).at(-1) ?? "";
  try { return decodeURIComponent(name); } catch { return name; }
}

function mediaMatches(entry: ChatSearchMedia, needle: string): boolean {
  return entry.name.toLowerCase().includes(needle)
    || (entry.mediaType ?? "").toLowerCase().includes(needle)
    || entry.kind.includes(needle);
}

function isTextRow(row: ChatWaterfallRow): boolean {
  return row.kind === "userMessage" || row.kind === "assistantMessage" || row.kind === "reasoningPreview" || row.kind === "plan";
}

function rowTime(row: ChatWaterfallRow): number | undefined {
  return row.startedAt ?? row.turnStartedAt ?? row.completedAt ?? row.updatedAt;
}

function snippetFor(row: ChatWaterfallRow, needle: string): string {
  const text = (row.text || row.title || "").replace(/\s+/g, " ").trim();
  if (!text) return row.title || "";
  if (!needle) return text.slice(0, 160);
  const index = text.toLowerCase().indexOf(needle);
  if (index < 0) return text.slice(0, 160);
  const start = Math.max(0, index - 60);
  const end = Math.min(text.length, index + needle.length + 100);
  return `${start > 0 ? "…" : ""}${text.slice(start, end)}${end < text.length ? "…" : ""}`;
}

const payloadSearchTextCache = new WeakMap<object, string>();

function rowMatchesTerm(row: ChatWaterfallRow, needle: string): boolean {
  if (row.searchText.includes(needle)) return true;
  if (row.groupedRows?.some((groupedRow) => rowMatchesTerm(groupedRow, needle))) return true;
  return payloadSearchText(row.item.payload).includes(needle);
}

function payloadSearchText(payload: unknown): string {
  if (payload == null) return "";
  if (typeof payload === "string") return payload.length > 200_000 ? "" : payload.toLowerCase();
  if (typeof payload !== "object") return String(payload).toLowerCase();
  const cached = payloadSearchTextCache.get(payload);
  if (cached !== undefined) return cached;
  let text = "";
  try {
    const json = JSON.stringify(payload);
    /* never scan multi-MB data URIs on the main thread */
    text = json.length > 500_000 ? "" : json.toLowerCase();
  } catch {
    text = "";
  }
  payloadSearchTextCache.set(payload, text);
  return text;
}

function formatTime(time: number | undefined): string {
  if (!time) return "";
  const ms = time < 10_000_000_000 ? time * 1000 : time;
  const date = new Date(ms);
  if (Number.isNaN(date.getTime())) return "";
  return date.toLocaleString(undefined, { month: "numeric", day: "numeric", hour: "2-digit", minute: "2-digit" });
}

function resultIcon(result: ChatSearchResult) {
  if (result.media?.kind === "image") return <ImageIcon fontSize="small" color="disabled" />;
  if (result.media?.kind === "video") return <MovieIcon fontSize="small" color="disabled" />;
  if (result.media) return <AttachFileIcon fontSize="small" color="disabled" />;
  if (result.row.kind === "fileChange" || result.row.kind === "fileChangeGroup") return <DescriptionIcon fontSize="small" color="disabled" />;
  return <TextFieldsIcon fontSize="small" color="disabled" />;
}

export function ChatSearchOverlay({
  open, rows, term, scope, selectedIndex, results, t,
  onOpen, onClose, onTermChange, onScopeChange, onSelectIndex, onOpenMedia
}: Props) {
  if (!open) {
    return (
      <Tooltip title={t("chat.search.title")}>
        <IconButton
          data-testid="chat-search-open"
          aria-label={t("chat.search.title")}
          size="small"
          onClick={onOpen}
          sx={{
            bgcolor: "background.paper",
            border: "1px solid",
            borderColor: "divider",
            boxShadow: (theme) => theme.customShadows?.z4,
            "&:hover": { bgcolor: "action.hover" }
          }}
        >
          <SearchIcon fontSize="small" />
        </IconButton>
      </Tooltip>
    );
  }

  const hasResults = results.length > 0;
  const currentResult = hasResults ? selectedIndex + 1 : 0;
  const mediaScope = scope === "image" || scope === "video";
  const rendered = results.slice(0, MAX_RENDERED_RESULTS);
  const scopes: Array<{ value: ChatSearchScope; label: string }> = [
    { value: "all", label: t("chat.search.scope.all") },
    { value: "text", label: t("chat.search.scope.text") },
    { value: "image", label: t("chat.search.scope.image") },
    { value: "video", label: t("chat.search.scope.video") },
    { value: "file", label: t("chat.search.scope.file") },
    { value: "attachment", label: t("chat.search.scope.attachment") }
  ];

  function selectPrevious() {
    if (hasResults) onSelectIndex((selectedIndex - 1 + results.length) % results.length);
  }
  function selectNext() {
    if (hasResults) onSelectIndex((selectedIndex + 1) % results.length);
  }

  const emptyText = term.trim()
    ? t("chat.search.empty.noMatch")
    : scope === "image" ? t("chat.search.empty.noImage")
    : scope === "video" ? t("chat.search.empty.noVideo")
    : scope === "file" || scope === "attachment" ? t("chat.search.empty.noFile")
    : t("chat.search.empty.hint");

  return (
    <Paper
      data-testid="chat-search-overlay"
      variant="outlined"
      sx={{
        width: { xs: "calc(100vw - 32px)", sm: 600 },
        maxWidth: "100%",
        boxSizing: "border-box",
        p: 1,
        borderRadius: 1,
        bgcolor: "background.paper",
        boxShadow: (theme) => theme.customShadows?.z8
      }}
    >
      <Stack spacing={0.75} sx={{ minWidth: 0 }}>
        <Stack direction="row" spacing={0.75} alignItems="center" sx={{ minWidth: 0 }}>
          <SearchIcon fontSize="small" color="disabled" />
          <TextField
            autoFocus
            fullWidth
            size="small"
            value={term}
            onChange={(event) => onTermChange(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === "Enter" && event.shiftKey) { event.preventDefault(); selectPrevious(); }
              else if (event.key === "Enter") { event.preventDefault(); selectNext(); }
              else if (event.key === "Escape") { event.preventDefault(); onClose(); }
            }}
            placeholder={t("chat.search.placeholder")}
            inputProps={{ "aria-label": t("chat.search.title"), "data-testid": "chat-search-input" }}
          />
          <IconButton aria-label={t("chat.search.close")} size="small" onClick={onClose}>
            <CloseIcon fontSize="small" />
          </IconButton>
        </Stack>
        <Stack direction="row" spacing={0.5} sx={{ flexWrap: "wrap" }} useFlexGap data-testid="chat-search-scopes">
          {scopes.map((entry) => (
            <Chip
              key={entry.value}
              size="small"
              label={entry.label}
              color={scope === entry.value ? "primary" : "default"}
              variant={scope === entry.value ? "filled" : "outlined"}
              onClick={() => onScopeChange(entry.value)}
              data-testid={`chat-search-scope-${entry.value}`}
            />
          ))}
        </Stack>
        <Stack direction="row" spacing={0.75} alignItems="center" sx={{ flexWrap: "wrap" }} useFlexGap>
          <Typography variant="caption" color="text.secondary" sx={{ minWidth: 0, flex: 1 }}>
            {hasResults
              ? t("chat.search.count", { current: currentResult, total: results.length, rows: rows.length })
              : t("chat.search.rows", { rows: rows.length })}
            {results.length > rendered.length ? ` · ${t("chat.search.showingFirst", { count: rendered.length })}` : ""}
          </Typography>
          <Button size="small" startIcon={<KeyboardArrowUpIcon />} disabled={!hasResults} onClick={selectPrevious}>
            {t("chat.search.previous")}
          </Button>
          <Button size="small" endIcon={<KeyboardArrowDownIcon />} disabled={!hasResults} onClick={selectNext}>
            {t("chat.search.next")}
          </Button>
        </Stack>
        {!hasResults && (
          <Box sx={{ px: 0.5 }} data-testid="chat-search-empty">
            <Typography variant="caption" color="text.secondary">{emptyText}</Typography>
          </Box>
        )}
        {hasResults && mediaScope && (
          <Box
            data-testid="chat-search-media-list"
            sx={{
              display: "grid",
              gridTemplateColumns: "repeat(auto-fill, minmax(128px, 1fr))",
              gap: 0.75,
              maxHeight: 360,
              overflowY: "auto",
              pr: 0.25
            }}
          >
            {rendered.map((result, index) => (
              <Box
                key={`${result.row.key}:${result.media?.url ?? result.media?.name}:${index}`}
                data-testid="chat-search-media-item"
                onClick={() => onSelectIndex(index)}
                sx={{
                  cursor: "pointer",
                  border: "1px solid",
                  borderColor: index === selectedIndex ? "primary.main" : "divider",
                  borderRadius: 1,
                  overflow: "hidden",
                  bgcolor: index === selectedIndex ? "action.selected" : "transparent",
                  "&:hover": { borderColor: "primary.main" }
                }}
              >
                <Box sx={{ height: 88, display: "grid", placeItems: "center", bgcolor: "action.hover", overflow: "hidden" }}>
                  {result.media?.url && result.media.kind === "image" ? (
                    <img src={result.media.url} alt={result.media.name} loading="lazy" style={{ width: "100%", height: "100%", objectFit: "cover" }} />
                  ) : result.media?.url && result.media.kind === "video" ? (
                    <video src={result.media.url} preload="metadata" muted playsInline style={{ width: "100%", height: "100%", objectFit: "cover" }} />
                  ) : result.media?.kind === "video" ? (
                    <MovieIcon color="disabled" />
                  ) : (
                    <ImageIcon color="disabled" />
                  )}
                </Box>
                <Stack direction="row" spacing={0.25} alignItems="center" sx={{ px: 0.5, py: 0.25, minWidth: 0 }}>
                  <Box sx={{ minWidth: 0, flex: 1 }}>
                    <Typography variant="caption" noWrap sx={{ display: "block", fontWeight: 700 }}>{result.media?.name}</Typography>
                    <Typography variant="caption" color="text.secondary" noWrap sx={{ display: "block" }}>{formatTime(result.time)}</Typography>
                  </Box>
                  {result.media?.url && onOpenMedia && (
                    <IconButton
                      size="small"
                      aria-label={t("chat.search.openMedia")}
                      onClick={(event) => { event.stopPropagation(); onOpenMedia(result.media!.url!); }}
                    >
                      <OpenInNewIcon sx={{ fontSize: 14 }} />
                    </IconButton>
                  )}
                </Stack>
              </Box>
            ))}
          </Box>
        )}
        {hasResults && !mediaScope && (
          <Stack data-testid="chat-search-results" sx={{ maxHeight: 360, overflowY: "auto", pr: 0.25 }}>
            {rendered.map((result, index) => (
              <Stack
                key={`${result.row.key}:${result.media?.url ?? "row"}:${index}`}
                data-testid="chat-search-result"
                direction="row"
                spacing={0.75}
                alignItems="flex-start"
                onClick={() => onSelectIndex(index)}
                sx={{
                  cursor: "pointer",
                  px: 0.5,
                  py: 0.5,
                  borderRadius: 1,
                  bgcolor: index === selectedIndex ? "action.selected" : "transparent",
                  "&:hover": { bgcolor: "action.hover" }
                }}
              >
                {result.media?.url && result.media.kind === "image" ? (
                  <img src={result.media.url} alt={result.media.name} loading="lazy" style={{ width: 44, height: 44, objectFit: "cover", borderRadius: 6, flex: "0 0 auto" }} />
                ) : result.media?.url && result.media.kind === "video" ? (
                  <video src={result.media.url} preload="metadata" muted playsInline style={{ width: 56, height: 44, objectFit: "cover", borderRadius: 6, flex: "0 0 auto" }} />
                ) : (
                  <Box sx={{ pt: 0.25 }}>{resultIcon(result)}</Box>
                )}
                <Box sx={{ minWidth: 0, flex: 1 }}>
                  <Typography variant="body2" sx={{ overflowWrap: "anywhere", display: "-webkit-box", WebkitLineClamp: 2, WebkitBoxOrient: "vertical", overflow: "hidden" }}>
                    {result.snippet || result.row.title}
                  </Typography>
                  <Typography variant="caption" color="text.secondary">
                    {[result.media?.mediaType, formatTime(result.time)].filter(Boolean).join(" · ")}
                  </Typography>
                </Box>
              </Stack>
            ))}
          </Stack>
        )}
      </Stack>
    </Paper>
  );
}
