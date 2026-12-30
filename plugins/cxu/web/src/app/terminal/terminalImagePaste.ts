const extensions: Record<string, string> = { "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "image/webp": "webp" };
const imageMimes: Record<string, string> = { png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp" };
const MAX_BYTES = 20 * 1024 * 1024;
const NATIVE_IMAGE_PATH_BACKENDS = new Set(["kiro", "codex", "opencode", "opencode-v2"]);

export function clipboardImageFiles(data: DataTransfer | null): File[] {
  if (!data) return [];
  const images = Array.from(data.files).filter((file) => file.type.startsWith("image/"));
  if (images.length) return images;
  return Array.from(data.items).filter((item) => item.kind === "file" && item.type.startsWith("image/"))
    .map((item) => item.getAsFile()).filter((file): file is File => file !== null);
}

export async function readClipboardImages(clipboard: Pick<Clipboard, "read">): Promise<File[]> {
  if (typeof clipboard?.read !== "function") return [];
  const items = await clipboard.read();
  const images: File[] = [];
  for (const item of items) {
    const type = item.types.find((value) => Object.hasOwn(extensions, value)) ?? item.types.find((value) => value.startsWith("image/"));
    if (!type) continue;
    images.push(new File([await item.getType(type)], "clipboard", { type }));
  }
  return images;
}

/** Store the image on the CLI host; never put the raw bitmap into the PTY. */
export async function uploadTerminalImage(file: File, token: string, signal?: AbortSignal): Promise<string> {
  const extension = Object.hasOwn(extensions, file.type) ? extensions[file.type] : undefined;
  if (!extension) throw new Error("终端图片支持 PNG、JPEG、GIF 和 WebP。");
  if (!file.size) throw new Error("不能添加空图片。");
  return uploadTerminalFile(new File([file], `clipboard.${extension}`, { type: file.type }), token, signal);
}

export function terminalDropImageMime(file: File): string | undefined {
  if (Object.hasOwn(extensions, file.type)) return file.type;
  const extension = file.name.split(".").at(-1)?.toLowerCase() ?? "";
  return Object.hasOwn(imageMimes, extension) ? imageMimes[extension] : undefined;
}

export async function uploadTerminalFile(file: File, token: string, signal?: AbortSignal): Promise<string> {
  if (file.size > MAX_BYTES) throw new Error("终端附件每个不能超过 20 MiB。");
  const form = new FormData();
  form.set("file", file);
  const response = await fetch("/api/attachments/upload", { method: "POST", headers: { "x-codex-ui-token": token }, body: form, signal });
  const body = await response.json().catch(() => null) as { path?: unknown; error?: string } | null;
  if (!response.ok) throw new Error(body?.error ?? `附件上传失败（HTTP ${response.status}）。`);
  const path = body?.path;
  if (typeof path !== "string" || !isTerminalFilePath(path)) throw new Error("服务器未返回有效的附件路径。");
  return path;
}

function isTerminalFilePath(path: string): boolean {
  return /^(?:\/|[A-Za-z]:[\\/]|\\\\[^\\/]+[\\/][^\\/]+)/.test(path) && !/[\x00-\x1f\x7f-\x9f]/.test(path);
}

/**
 * Kiro, Codex and OpenCode recognize a standalone image path in a bracketed paste.
 * Other CLIs receive a delimited file reference that can be read from disk.
 * Never send a newline, command, or raw shell metacharacters as a fallback.
 */
export function terminalImagePathPaste(backend: string | undefined, path: string, bracketedPasteMode: boolean, isImage = true): { text: string; fileReference: boolean } {
  if (!isTerminalFilePath(path)) throw new Error("无效的终端附件路径。");
  if (isImage && bracketedPasteMode && backend && NATIVE_IMAGE_PATH_BACKENDS.has(backend)) return { text: path, fileReference: false };
  // With no bracket markers xterm sends literal keys. Avoid shell expansion
  // even if the terminal is currently in a workspace trust or shell prompt.
  if (/["`$%!]/.test(path) || path.endsWith("\\") || (!bracketedPasteMode && /[;&|<>^]/.test(path))) {
    throw new Error("附件路径含终端特殊字符，无法安全插入。");
  }
  return { text: ` "${path}" `, fileReference: true };
}

export function captureTerminalImagePaste(event: ClipboardEvent, paste?: (images: File[]) => void): boolean {
  const images = clipboardImageFiles(event.clipboardData);
  if (!images.length) return false;
  event.preventDefault();
  event.stopPropagation();
  paste?.(images);
  return true;
}

/** Let the browser dispatch its paste event instead of writing Ctrl+V to a remote CLI. */
export function isBrowserTerminalPasteKey(event: KeyboardEvent): boolean {
  return event.type === "keydown" && !event.altKey && (
    (event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "v" ||
    event.shiftKey && !event.ctrlKey && !event.metaKey && event.key === "Insert"
  );
}