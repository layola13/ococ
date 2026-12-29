// Tolerant API layer over ococ serve (/api/*) and the
// cxu-web plugin endpoints (/cxu-web/api/*). Same contract as
// the previous single-file front-end: bare arrays, {data:…},
// {items:…} and friends are all accepted; errors surface.
export const errText = (e) => (e && e.message ? e.message : String(e));
function authHeaders() {
  const pw = sessionStorage.getItem("cxu-web.password");
  return pw ? { Authorization: "Basic " + btoa("opencode:" + pw) } : {};
}
export async function api(path, opts = {}) {
  let res;
  try {
    res = await fetch(path, { ...opts, headers: { ...(opts.raw ? {} : { "Content-Type": "application/json" }), ...authHeaders(), ...(opts.headers || {}) } });
  } catch (e) { throw new Error(path + " → " + errText(e)); }
  const text = await res.text();
  let body = null;
  if (text) { try { body = JSON.parse(text); } catch { body = text; } }
  if (!res.ok) {
    const detail = typeof body === "string" ? body : (body && (body.message || body.error || JSON.stringify(body))) || "";
    const err = new Error(path + " → HTTP " + res.status + (detail ? " " + String(detail).slice(0, 300) : ""));
    err.status = res.status; // callers distinguish 404 (gone) from transient
    throw err;
  }
  return body;
}
export const post = (p, b) => api(p, { method: "POST", body: JSON.stringify(b ?? {}) });
// Terminal paste/drop upload: raw bytes to the authed
// cxu-web route (same Basic/session gate as every api
// call); resolves to the stored server path.
export async function uploadTermFile(file) {
  const data = unwrap(await api(
    "/cxu-web/api/terminal/upload?name=" + encodeURIComponent(file.name || "file"),
    { method: "POST", raw: true, body: file,
      headers: { "Content-Type": file.type || "application/octet-stream" } }));
  return data && data.path;
}
export const unwrap = (v) => (v && typeof v === "object" && !Array.isArray(v) && "data" in v ? v.data : v);
export function asArray(v, keys = []) {
  v = unwrap(v);
  if (Array.isArray(v)) return v;
  if (v && typeof v === "object") {
    for (const k of [...keys, "items", "results", "list", "entries", "sessions", "messages", "models", "agents", "relays", "groups", "files"])
      if (Array.isArray(v[k])) return v[k];
    return Object.values(v).filter((x) => x && typeof x === "object");
  }
  return [];
}
export const pick = (o, ...ks) => { for (const k of ks) if (o && o[k] != null && o[k] !== "") return o[k]; return null; };
export function fmtTime(ms) {
  if (!ms) return "";
  const d = new Date(typeof ms === "number" && ms < 1e12 ? ms * 1000 : ms);
  if (isNaN(d)) return "";
  const now = new Date();
  return d.toDateString() === now.toDateString()
    ? d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })
    : d.toLocaleDateString([], { month: "numeric", day: "numeric" });
}
