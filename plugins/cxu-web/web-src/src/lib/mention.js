// @file mention -> PromptInput.FileAttachment, original
// opencode caliber (tui prompt/autocomplete.tsx +
// prompt/reference-completion.ts): fs/find returns paths
// relative to result.location.directory, the client joins
// them onto that directory and sends an absolute file:// URL
// (serverFileURL). A bare "file:" + relative path resolves
// against the filesystem root in the backend
// (new URL + fileURLToPath) and always fails to read.

// The path flavor for a server's paths, inferred from one of
// its absolute paths (reference-completion.ts).
export function serverPathIsWindows(directory) {
  return /^(?:[a-z]:[\\/]|\\\\|\/\/[^/])/i.test(directory || "");
}

function isAbsoluteServerPath(p) {
  return p.startsWith("/") || /^[a-z]:[\\/]/i.test(p) || p.startsWith("\\\\");
}

// Joins `directory` and `relativePath` using the server's
// path flavor (joinServerPath; fs/find paths are clean
// relative paths, dot segments are normalized away).
export function joinServerPath(directory, relativePath) {
  if (isAbsoluteServerPath(relativePath)) return relativePath;
  const win = serverPathIsWindows(directory);
  const sep = win ? "\\" : "/";
  const base = String(directory).replace(/[\\/]+$/, "");
  const parts = String(relativePath).split(win ? /[\\/]+/ : /\/+/)
    .filter((s) => s && s !== ".");
  const out = [];
  for (const s of parts) {
    if (s === "..") { if (out.length) out.pop(); }
    else out.push(s);
  }
  return base + sep + out.join(sep);
}

function escapeURLPath(value) {
  return value.replaceAll("%", "%25").replaceAll("\t", "%09")
    .replaceAll("\n", "%0A").replaceAll("\r", "%0D");
}

// Builds a `file://` URL for an absolute POSIX, Windows
// drive, or UNC path on the server (serverFileURL). The URL
// pathname setter percent-encodes #, ?, spaces and non-ASCII;
// % is pre-escaped so a literal %41 in a name stays %2541.
export function serverFileURL(file) {
  const url = new URL("file:///");
  if (serverPathIsWindows(file)) {
    const normalized = file.replaceAll("\\", "/");
    if (normalized.startsWith("//")) {
      const rest = normalized.slice(2);
      const slash = rest.indexOf("/");
      url.hostname = slash === -1 ? rest : rest.slice(0, slash);
      url.pathname = escapeURLPath(slash === -1 ? "/" : rest.slice(slash));
      return url;
    }
    url.pathname = `/${escapeURLPath(normalized)}`;
    return url;
  }
  url.pathname = escapeURLPath(file).replaceAll("\\", "%5C");
  return url;
}

// One mentioned entry ({path, directory} captured from the
// fs/find response; a bare string is a legacy relative path
// with no known root) -> attachment, or null when the path
// is relative and no workspace root is known: sending it
// would resolve against "/" and fail, so the caller must
// surface the error instead of dropping the chip.
export function mentionFile(entry, text) {
  const path = typeof entry === "string" ? entry : entry && entry.path;
  const directory = typeof entry === "string" ? "" : (entry && entry.directory) || "";
  if (!path) return null;
  if (!isAbsoluteServerPath(path) && !directory) return null;
  const absolute = isAbsoluteServerPath(path) ? path : joinServerPath(directory, path);
  // Backend Prompt.Mention requires {start,end,text}.
  const tag = "@" + path;
  const at = text.indexOf(tag);
  const start = at >= 0 ? at : text.length;
  return { uri: serverFileURL(absolute).href, name: path,
    mention: { start, end: start + tag.length, text: tag } };
}

// All mentioned entries -> {files} or {error: path} for the
// first entry that cannot be resolved to an absolute URI.
export function mentionFiles(mentioned, text) {
  const files = [];
  for (const entry of mentioned || []) {
    const file = mentionFile(entry, text);
    if (!file) return { error: typeof entry === "string" ? entry : (entry && entry.path) || "" };
    files.push(file);
  }
  return { files };
}

const mentionKey = (e) => (typeof e === "string" ? "\0" + e : (e.directory || "") + "\0" + e.path);

// Send-failure restore: sent chips come back without
// clobbering or duplicating any picked while in flight.
export function mergeMentioned(sent, current) {
  const seen = new Set();
  const out = [];
  for (const e of [...(sent || []), ...(current || [])]) {
    const k = mentionKey(e);
    if (!seen.has(k)) { seen.add(k); out.push(e); }
  }
  return out;
}
