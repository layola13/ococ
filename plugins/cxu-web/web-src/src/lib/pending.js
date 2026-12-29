// Pending permission/form resync (GET /api/session/:id/
// permission|form). The cards live in pane.perms/forms keyed
// by id; SSE adds/removes them live, but a page refresh, a
// session switch, or an SSE drop misses the ask event while
// execution stays suspended server-side, so every path that
// shows a session refetches the pending list (App loadPending:
// boot/select via selectSession, SSE reconnect).
//
// Backend shapes (server_handlers session_permission_list /
// session_form_list): {data:[{id, sessionID, action,
// resources:[string], ...}]} and {data:[{id, sessionID,
// title, fields:[...]}]}; only still-pending entries list.
import { asArray, pick } from "./api.js";

const entrySession = (r) => pick(r, "sessionID", "sessionId");

// Rows for another session never land in this pane (stale or
// misrouted payload); rows without a session field are the
// queried session's by construction of the route.
function rowsFor(data, sessionId) {
  return asArray(data).filter((r) => {
    if (!r || typeof r !== "object") return false;
    const sid = entrySession(r);
    return sid == null || String(sid) === String(sessionId);
  });
}

export function normPendingPerms(data, sessionId) {
  const perms = {};
  for (const r of rowsFor(data, sessionId)) {
    const id = String(pick(r, "id", "requestID", "requestId") || "");
    if (!id) continue;
    const resources = asArray(r.resources || [])
      .map((x) => String((x && (x.path || x.name)) || x)).filter(Boolean).join(", ");
    const label = [pick(r, "permission", "title", "action", "message"), resources]
      .filter(Boolean).join(" — ") || id;
    perms[id] = { id, sessionId, label: String(label) };
  }
  return perms;
}

export function normPendingForms(data, sessionId) {
  const forms = {};
  for (const f of rowsFor(data, sessionId)) {
    const id = String(pick(f, "id") || "");
    if (!id) continue;
    forms[id] = { id, sessionId, title: f.title || "",
      fields: asArray(f.fields || []) };
  }
  return forms;
}

// One tracker per pane per kind. begin() starts a fetch and
// supersedes any earlier in-flight fetch for that pane/kind
// (rapid session switch A->B->A, select racing reconnect);
// note() records live add/remove (SSE ask/replied, local
// reply) landing while a fetch is in flight, so merge()
// never resurrects a card answered during the fetch nor
// drops one asked during it -- the fetched snapshot alone
// is stale by exactly those events. Untouched cards absent
// from the snapshot are gone (answered elsewhere) and drop,
// which is the point of resyncing.
export function createPendingTracker() {
  let seq = 0;
  let sessionId = null;
  let touched = new Map();
  return {
    begin(id) {
      seq += 1;
      sessionId = id || null;
      touched = new Map();
      return { seq, sessionId };
    },
    invalidate() {
      seq += 1;
      sessionId = null;
      touched = new Map();
    },
    note(id, action) {
      if (id) touched.set(String(id), action);
    },
    // token: from begin(); paneSessionId: the pane's session
    // at apply time. Returns the merged table, or null when
    // this fetch was superseded or the pane moved on.
    merge(token, paneSessionId, current, fetched) {
      if (!token || token.seq !== seq) return null;
      if (!token.sessionId || token.sessionId !== sessionId) return null;
      if (String(paneSessionId || "") !== String(token.sessionId)) return null;
      const out = { ...(fetched || {}) };
      for (const [id, action] of touched) {
        if (action === "removed") delete out[id];
        else if (current && current[id]) out[id] = current[id];
        else delete out[id];
      }
      return out;
    },
  };
}
