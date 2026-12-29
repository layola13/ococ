// Response-shape normalization, same tolerant parsing as the
// previous front-end. Pure functions, unit-tested.
import { asArray, pick, unwrap } from "./api.js";

export const msgInfo = (m) => (m && m.info) || m || {};
export function msgParts(m) {
  const info = msgInfo(m);
  let parts = m.parts || info.parts || m.content || info.content;
  if (typeof parts === "string") return [{ type: "text", text: parts }];
  if (!Array.isArray(parts)) {
    const out = [];
    const txt = pick(m, "text", "body") || pick(info, "text", "body");
    if (txt) out.push({ type: "text", text: String(txt) });
    for (const f of asArray(m.files || info.files || []))
      out.push({ type: "file", url: pick(f, "url", "uri", "src") || "",
        filename: pick(f, "filename", "name") || "", mime: pick(f, "mime", "mimeType") || "" });
    return out;
  }
  return parts.map((p) => (typeof p === "string" ? { type: "text", text: p } : p));
}
export const partText = (p) => String(pick(p, "text", "content", "value") ?? "");
export function isImagePart(p) {
  const mime = pick(p, "mime", "mimeType", "mediaType") || "", url = pick(p, "url", "uri", "src") || "";
  return p.type === "image" || String(mime).startsWith("image/") || /^data:image\//.test(url) || /\.(png|jpe?g|gif|webp|svg)(\?|$)/i.test(url);
}
export function toolSummary(p, toolLabel) {
  const st = p.state || {};
  const name = pick(p, "tool", "name", "toolName") || toolLabel;
  const status = pick(st, "status") || pick(p, "status") || "";
  const title = pick(st, "title") || pick(p, "title") || "";
  const cls = /error|fail/i.test(status) ? "bad" : /complete|done|success/i.test(status) ? "ok" : "";
  const bits = [name, title, status].filter(Boolean).join(" · ");
  let detail = "";
  const input = pick(st, "input") ?? p.input;
  let output = pick(st, "output", "result") ?? pick(p, "output", "result");
  if (output == null && Array.isArray(st.content))
    output = st.content.map((c) => (typeof c === "string" ? c : String(pick(c, "text") || ""))).filter(Boolean).join("\n");
  const error = pick(st, "error") ?? p.error;
  const show = (v) => (typeof v === "string" ? v : JSON.stringify(v, null, 2));
  if (input != null && input !== "") detail += "▸ input\n" + show(input) + "\n";
  if (output != null && output !== "") detail += "▸ output\n" + show(output) + "\n";
  if (error) detail += "▸ error\n" + show(error) + "\n";
  if (!detail) detail = partText(p);
  return { bits, cls, detail: detail.trim() };
}
export const normSession = (s) => ({
  id: String(pick(s, "id", "sessionID", "sessionId") || ""),
  title: pick(s, "title", "name") || "",
  archived: !!(s.archived || (s.time && s.time.archived)),
  updated: pick(s.time || {}, "updated", "created") || pick(s, "updated", "timeUpdated", "createdAt") || 0,
});
export function normModels(data) {
  const out = [];
  const push = (providerID, id, name) => { if (id) out.push({ providerID: String(providerID || ""), id: String(id), name: name || String(id) }); };
  for (const m of asArray(data, ["models"])) {
    if (m && typeof m === "object" && m.models && typeof m.models === "object" && !Array.isArray(m.models))
      for (const [id, mm] of Object.entries(m.models)) push(m.id, id, mm && mm.name);
    else if (m && typeof m === "object")
      push(pick(m, "providerID", "providerId", "provider"), pick(m, "id", "modelID", "modelId", "name"), pick(m, "name", "id"));
  }
  const seen = new Set();
  return out.filter((m) => { const k = m.providerID + "/" + m.id; if (seen.has(k)) return false; seen.add(k); return true; });
}
export function normRelay(data) {
  const relays = [];
  const root = unwrap(data);
  const groupOf = (g) => ({
    name: String(pick(g, "name", "id", "group") || "—"),
    protocol: pick(g, "responseProtocol", "protocol", "type", "apiType") || "",
    status: pick(g, "status", "state"),
    active: !!(g.active || g.current || g.selected),
    baseUrl: pick(g, "baseUrl", "baseURL", "url") || "",
    hasKey: !!(g.hasKey || g.keySet || g.apiKey || g.key || (Array.isArray(g.keys) && g.keys.length)),
    models: asArray(g.models || g.modelList || [], ["models"]).map((m) => (typeof m === "string" ? m : String(pick(m, "id", "name", "model") || ""))).filter(Boolean),
    useModel: pick(g, "useModel", "activeModel", "currentModel", "model") || "",
  });
  for (const r of asArray(root, ["relays", "providers"])) {
    if (!r || typeof r !== "object") continue;
    const groups = asArray(r.groups || r.groupList || [], ["groups"]).map(groupOf);
    if (groups.length || r.name || r.id)
      relays.push({ name: String(pick(r, "name", "id") || "relay"), baseUrl: pick(r, "baseUrl", "baseURL", "url") || "",
        status: pick(r, "status", "state"), active: !!(r.active || r.current), groups: groups.length ? groups : [groupOf(r)] });
  }
  if (!relays.length && root && typeof root === "object" && Array.isArray(root.groups))
    relays.push({ name: "relay", baseUrl: "", status: null, active: false, groups: root.groups.map(groupOf) });
  return relays;
}
// SSE event classification (session.text.delta etc.), pure.
export function classifyEvent(raw) {
  let ev;
  try { ev = JSON.parse(raw); } catch { return null; }
  const type = String(ev.type || ev.event || "");
  const p = ev.properties || ev.data || ev.payload || ev;
  const sid = pick(p, "sessionID", "sessionId", "session_id") || pick(p.info || {}, "sessionID", "sessionId")
    || pick(p.part || {}, "sessionID", "sessionId") || pick(p.message || {}, "sessionID", "sessionId")
    || pick(p.properties || {}, "sessionID", "sessionId")
    || pick(p.form || {}, "sessionID", "sessionId") || null;
  // Streaming segment identity (server_events.ml): every step
  // rotates assistantMessageID and resets ordinal (text and
  // reasoning counted separately); started/delta/ended carry
  // it, ended carries the full text. Expose all of it so the
  // live view can segment by step instead of gluing every
  // delta into one string. delta is chunk-only; the ended
  // full text rides in `text`, never in `delta`, so no caller
  // can append the whole block a second time.
  const assistantMessageID = pick(p, "assistantMessageID", "assistantMessageId")
    || pick(p.part || {}, "assistantMessageID") || pick(p.message || {}, "assistantMessageID") || null;
  const ordinalRaw = pick(p, "ordinal");
  const ordinal = typeof ordinalRaw === "number" && Number.isFinite(ordinalRaw) ? ordinalRaw : null;
  let phase = null;
  const phaseMatch = type.match(/\.(started|delta|ended)$/);
  if (phaseMatch) phase = phaseMatch[1];
  let kind = "other";
  if (/reasoning\.(started|delta|ended)|thinking\.(started|delta|ended)/.test(type)) kind = "reasoning";
  else if (/text\.(started|delta|ended)|message\.delta|content\.delta/.test(type)) kind = "text";
  else if (/permission\.(asked|requested|request)/.test(type)) kind = "permission";
  else if (/permission\.replied/.test(type)) kind = "permission-done";
  else if (/form\.created/.test(type)) kind = "form";
  else if (/form\.(replied|cancelled)/.test(type)) kind = "form-done";
  else if (/execution\.started|session\.status/.test(type)) kind = "started";
  else if (/tool/.test(type)) kind = "tool";
  else if (/execution\.(succeeded|failed|interrupted)|session\.idle|turn\.(ended|complete)/.test(type)) kind = "done";
  else if (/session\.(created|updated|deleted|renamed|archived|unarchived|agent\.selected|model\.selected)/.test(type)) kind = "sessions";
  const delta = phase === "ended" || phase === "started" ? ""
    : pick(p, "delta") || pick(p.part || {}, "delta") || (kind === "text" || kind === "reasoning" ? pick(p, "text") || pick(p.part || {}, "text") || "" : "");
  const text = phase === "ended" ? String(pick(p, "text") ?? pick(p.part || {}, "text") ?? "") : "";
  return { type, p, sid: sid ? String(sid) : null, delta, text, phase,
    assistantMessageID: assistantMessageID ? String(assistantMessageID) : null, ordinal, kind };
}
