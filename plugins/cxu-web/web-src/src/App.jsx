import React, { useCallback, useEffect, useRef, useState } from "react";
import TopBar from "./components/TopBar.jsx";
import HistorySidebar from "./components/HistorySidebar.jsx";
import ChatPane from "./components/ChatPane.jsx";
import RightWorkspacePanel from "./components/RightWorkspacePanel.jsx";
import Lightbox from "./components/Lightbox.jsx";
import { api, asArray, errText, pick, post, unwrap } from "./lib/api.js";
import { I18N, store } from "./lib/i18n.js";
import { THEMES, applyTheme, themeById } from "./lib/theme.js";
import { classifyEvent, normModels, normSession } from "./lib/normalize.js";
import { mentionFiles, mergeMentioned } from "./lib/mention.js";
import { createPendingTracker, normPendingForms, normPendingPerms } from "./lib/pending.js";
import { historyPath, parseHistoryPage } from "./lib/history.js";
import { applyLiveEvent } from "./lib/live.js";

// Workbench composition mirroring cxu shell/: top bar,
// history sidebar, conversation panes (split), right
// workspace panel. Backend is ococ serve only.
const emptyPane = (idx) => ({ idx, sessionId: null, messages: [], cursor: null, hasOlder: false,
  running: false, attachments: [], mentioned: [], liveSegments: [], perms: {}, forms: {} });

export default function App() {
  const [lang, setLangState] = useState(() => store.get("lang", navigator.language.startsWith("zh") ? "zh" : "en"));
  const [theme, setThemeState] = useState(() => themeById(store.get("theme", matchMedia("(prefers-color-scheme: light)").matches ? "codex-light" : "codex-dark")).id);
  const [split, setSplitState] = useState(() => !!store.get("split", false));
  const [rightOpen, setRightState] = useState(() => store.get("rightOpen", true));
  // cxu history is an overlay Drawer (closed by default),
  // not a permanent column: WorkbenchShellExtras.
  const [leftOpen, setLeftOpen] = useState(() => store.get("leftDrawerOpen", false));
  const [mobileLeft, setMobileLeft] = useState(false);
  const [tab, setTabState] = useState(() => store.get("tab", "relay"));
  const [sessions, setSessions] = useState([]);
  const [sessError, setSessError] = useState(null);
  const [models, setModels] = useState([]);
  const [agents, setAgents] = useState([]);
  const [modelSel, setModelSel] = useState("");
  const [agentSel, setAgentSel] = useState("");
  const [info, setInfo] = useState(null);
  const [conn, setConn] = useState("wait");
  const [panes, setPanes] = useState([emptyPane(0), emptyPane(1)]);
  const [toasts, setToasts] = useState([]);
  const [lightbox, setLightbox] = useState(null);
  const panesRef = useRef(panes);
  panesRef.current = panes;
  // Per-pane pending permission/form fetch guards (lib/pending.js):
  // superseded fetches and cards added/answered mid-fetch must
  // not resurrect or vanish when the snapshot lands.
  const pendingRef = useRef(null);
  if (!pendingRef.current)
    pendingRef.current = [0, 1].map(() => ({ perms: createPendingTracker(), forms: createPendingTracker() }));
  const settingsTimer = useRef(null);
  const t = useCallback((k) => (I18N[lang] && I18N[lang][k]) || I18N.en[k] || k, [lang]);

  const toast = useCallback((msg, kind = "") => {
    const id = Date.now() + Math.random();
    setToasts((ts) => [...ts, { id, msg, kind }]);
    setTimeout(() => setToasts((ts) => ts.filter((x) => x.id !== id)), kind === "error" ? 9000 : 4200);
  }, []);

  const persist = useCallback((patch) => {
    for (const [k, v] of Object.entries(patch)) store.set(k, v);
    clearTimeout(settingsTimer.current);
    settingsTimer.current = setTimeout(async () => {
      try {
        await post("/cxu-web/api/settings", { theme: patch.theme ?? theme, lang: patch.lang ?? lang,
          splitview: patch.split ?? split, rightPanel: patch.rightOpen ?? rightOpen, tab: patch.tab ?? tab });
      } catch (e) { /* local copy kept; settings tab surfaces backend errors */ }
    }, 350);
  }, [theme, lang, split, rightOpen, tab]);

  const setTheme = (id) => { const th = applyTheme(id); setThemeState(th.id); persist({ theme: th.id }); };
  const setLang = (v) => { setLangState(v); document.documentElement.lang = v === "zh" ? "zh-CN" : "en"; persist({ lang: v }); };
  const setTab = (v) => { setTabState(v); persist({ tab: v }); };
  const setRight = (on) => { setRightState(!!on); persist({ rightOpen: !!on }); };
  const setSplit = (on) => {
    setSplitState(!!on); persist({ split: !!on });
    if (on && !panesRef.current[1].sessionId) {
      const other = sessions.find((s) => !s.archived && s.id !== panesRef.current[0].sessionId);
      if (other) selectSession(panesRef.current[1], other.id);
    } else if (on && panesRef.current[1].sessionId) {
      // Pane kept its session while split was off; its pending
      // cards may have changed unseen.
      loadPending(1, panesRef.current[1].sessionId, { toastOnError: true });
    }
  };

  const updatePane = useCallback((idx, fn) => {
    setPanes((ps) => ps.map((p, i) => (i === idx ? (typeof fn === "function" ? fn(p) : { ...p, ...fn }) : p)));
  }, []);

  const loadSessions = useCallback(async (quiet) => {
    try {
      const data = await api("/api/session?limit=200&parentID=null");
      const list = asArray(data, ["sessions"]).map(normSession).filter((s) => s.id)
        .sort((a, b) => (b.updated || 0) - (a.updated || 0));
      setSessions(list); setSessError(null);
      return list;
    } catch (e) {
      if (!quiet) toast(t("error") + ": " + errText(e), "error");
      setSessError(errText(e));
      return null;
    }
  }, [t, toast]);

  const loadHistory = useCallback(async (pane, older) => {
    if (!pane.sessionId) return;
    const prevCursor = older ? pane.cursor : null;
    try {
      const data = await api(historyPath(pane.sessionId, prevCursor));
      // Backend cursor.next is non-empty on every non-empty
      // page, so hasOlder must come from page fullness, not
      // cursor presence (lib/history.js).
      const { items, cursor, hasOlder } = parseHistoryPage(data, prevCursor);
      updatePane(pane.idx, (p) => ({ ...p, messages: older ? [...items, ...p.messages] : items,
        cursor, hasOlder }));
    } catch (e) { toast(t("historyFailed") + ": " + errText(e), "error"); }
  }, [t, toast, updatePane]);

  // Refetch still-pending permission/form cards for a pane's
  // session. Runs on first open and every session switch (via
  // selectSession, which boot also routes through) and on SSE
  // reconnect: a refresh/switch/drop misses the ask event
  // while execution stays suspended server-side, so without
  // this the card is invisible and the run hangs silently.
  // Merge is guarded per pane/kind (lib/pending.js): a fetch
  // superseded by a newer switch/reconnect, or landing after
  // the pane moved to another session, is dropped; cards
  // asked/answered while it was in flight win over the
  // snapshot. Failure keeps existing cards and, on the
  // user-visible paths, toasts instead of failing silently.
  const loadPending = useCallback(async (idx, sessionId, opts = {}) => {
    const trackers = pendingRef.current[idx];
    if (!sessionId) { trackers.perms.invalidate(); trackers.forms.invalidate(); return; }
    const jobs = [
      ["perms", "/permission", normPendingPerms],
      ["forms", "/form", normPendingForms],
    ].map(async ([kind, suffix, norm]) => {
      const token = trackers[kind].begin(sessionId);
      const data = await api("/api/session/" + encodeURIComponent(sessionId) + suffix);
      const fetched = norm(data, sessionId);
      updatePane(idx, (p) => {
        const merged = trackers[kind].merge(token, p.sessionId, p[kind], fetched);
        return merged ? { ...p, [kind]: merged } : p;
      });
    });
    const results = await Promise.allSettled(jobs);
    const failed = results.find((r) => r.status === "rejected");
    if (failed && opts.toastOnError)
      toast(t("pendingFailed") + ": " + errText(failed.reason), "error");
  }, [t, toast, updatePane]);

  const selectSession = useCallback(async (pane, id) => {
    updatePane(pane.idx, { ...emptyPane(pane.idx), sessionId: id || null });
    if (id) await Promise.all([
      loadHistory({ ...pane, sessionId: id, cursor: null }, false),
      loadPending(pane.idx, id, { toastOnError: true }),
    ]);
    else await loadPending(pane.idx, null);
  }, [loadHistory, loadPending, updatePane]);

  const selectedModel = () => {
    if (!modelSel) return null;
    const [providerID, id] = modelSel.split("\u0000");
    return id ? { providerID, id } : null;
  };
  const createSession = async (pane) => {
    const body = {};
    const m = selectedModel();
    if (m) body.model = { providerID: m.providerID, id: m.id };
    if (agentSel) body.agent = agentSel;
    const data = unwrap(await post("/api/session", body));
    const id = String(pick(data, "id", "sessionID", "sessionId") || pick((data && data.session) || {}, "id") || "");
    if (!id) throw new Error("POST /api/session: no session id in response");
    await loadSessions(true);
    await selectSession(pane, id);
    return id;
  };
  const onNew = async () => {
    try { await createSession(panesRef.current[0]); toast(t("created"), "ok"); setMobileLeft(false); }
    catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };
  const onSend = async (pane, text) => {
    try {
      let sessionId = pane.sessionId;
      if (!sessionId) sessionId = await createSession(pane);
      const cur = panesRef.current[pane.idx];
      // Mentioned paths are relative to the fs/find workspace
      // root captured at pick time; mentionFiles joins them
      // into absolute file:// URIs (original caliber). An
      // unresolvable mention fails visibly here, before any
      // chip is cleared, instead of as a backend 400.
      const mentioned = mentionFiles(cur.mentioned, text);
      if (mentioned.error !== undefined) {
        toast(t("sendFailed") + ": @" + mentioned.error, "error");
        return false;
      }
      const files = [...cur.attachments.map((a) => ({ uri: a.uri, name: a.name })),
        ...mentioned.files];
      const sentAttachments = cur.attachments;
      const sentMentioned = cur.mentioned;
      updatePane(pane.idx, (p) => ({ ...p, sessionId, running: true, liveSegments: [],
        attachments: [], mentioned: [],
        messages: [...p.messages, { role: "user", parts: [...(text ? [{ type: "text", text }] : []),
          ...sentAttachments.map((a) => ({ type: "file", url: a.uri, filename: a.name, mime: a.mime }))] }] }));
      try {
        await post("/api/session/" + encodeURIComponent(sessionId) + "/prompt", files.length ? { text, files } : { text });
        return true;
      } catch (e) {
        // Restore chips (attachments and mentioned) so a
        // failed send loses nothing; merge keeps anything
        // picked while the send was in flight.
        updatePane(pane.idx, (p) => ({ ...p, running: false,
          attachments: [...sentAttachments, ...p.attachments],
          mentioned: mergeMentioned(sentMentioned, p.mentioned) }));
        toast(t("sendFailed") + ": " + errText(e), "error");
        return false;
      }
    } catch (e) { toast(t("sendFailed") + ": " + errText(e), "error"); return false; }
  };
  const onInterrupt = async (pane) => {
    if (!pane.sessionId) return;
    try { await post("/api/session/" + encodeURIComponent(pane.sessionId) + "/interrupt", {}); toast(t("interruptSent")); }
    catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };
  const onCompact = async (pane) => {
    if (!pane.sessionId) { toast(t("pickSession"), "error"); return; }
    try { await post("/api/session/" + encodeURIComponent(pane.sessionId) + "/compact", {}); toast(t("compactSent")); }
    catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };
  const onPermReply = async (pane, perm, decision) => {
    // Backend enum is once/always/reject (server_handlers);
    // UI labels stay allow/always/deny.
    const wire = { allow: "once", always: "always", deny: "reject" }[decision] || decision;
    try {
      await post("/api/session/" + encodeURIComponent(perm.sessionId || pane.sessionId) + "/permission/" + encodeURIComponent(perm.id) + "/reply", { decision: wire });
      pendingRef.current[pane.idx].perms.note(perm.id, "removed");
      updatePane(pane.idx, (p) => { const perms = { ...p.perms }; delete perms[perm.id]; return { ...p, perms }; });
    } catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };
  const onFormReply = async (pane, form, answer) => {
    try {
      await post("/api/session/" + encodeURIComponent(form.sessionId || pane.sessionId) + "/form/" + encodeURIComponent(form.id) + "/reply", { answer });
      pendingRef.current[pane.idx].forms.note(form.id, "removed");
      updatePane(pane.idx, (p) => { const forms = { ...p.forms }; delete forms[form.id]; return { ...p, forms }; });
    } catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };
  const switchModel = async (value) => {
    setModelSel(value);
    const pane = panesRef.current[0];
    const [providerID, id] = value.split("\u0000");
    if (!id || !pane.sessionId) return;
    try { await post("/api/session/" + encodeURIComponent(pane.sessionId) + "/model", { model: { providerID, id } }); toast(t("model") + ": " + id, "ok"); }
    catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };
  const switchAgent = async (value) => {
    setAgentSel(value);
    const pane = panesRef.current[0];
    if (!value || !pane.sessionId) return;
    try { await post("/api/session/" + encodeURIComponent(pane.sessionId) + "/agent", { agent: value }); toast(t("agent") + ": " + value, "ok"); }
    catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };

  // SSE event stream
  useEffect(() => {
    let es = null, retry = null, closed = false;
    const handle = (raw) => {
      const ev = classifyEvent(raw);
      if (!ev) return;
      const ps = panesRef.current;
      let pane = ev.sid ? ps.find((x) => x.sessionId === ev.sid) : null;
      if (!pane && ev.sid && ev.kind !== "sessions") {
        // Event for a session no pane shows: do not pollute the
        // visible pane (subagent/other-client traffic).
        if (ev.kind === "done") loadSessions(true);
        return;
      }
      if (!pane) pane = ps.find((x) => x.running) || ps[0];
      // Live content segments by step/ordinal (lib/live.js):
      // text/reasoning/tool keep true interleave order and
      // ended full text reconciles missed deltas.
      if (ev.kind === "reasoning" || ev.kind === "text")
        updatePane(pane.idx, (p) => ({ ...p, running: true, liveSegments: applyLiveEvent(p.liveSegments, ev) }));
      else if (ev.kind === "tool") {
        const part = ev.p.part || ev.p;
        const name = pick(part, "tool", "name") || pick(ev.p, "tool", "name") || null;
        const st = pick(part.state || {}, "status") || pick(part, "status") || pick(ev.p, "status")
          || (/tool\.success/.test(ev.type) ? "done" : /tool\.failed/.test(ev.type) ? "failed"
            : /tool\.called/.test(ev.type) ? "running" : "");
        const key = String(pick(part, "id", "callID") || name || "tool");
        updatePane(pane.idx, (p) => {
          const prev = [...p.liveSegments].reverse().find((x) => x.kind === "tool" && x.toolKey === key
            && (!x.assistantMessageID || !ev.assistantMessageID || x.assistantMessageID === ev.assistantMessageID));
          const prevName = prev ? String(prev.label).split(" · ")[0] : null;
          const label = (name || prevName || "tool") + (st ? " · " + st : "");
          return { ...p, running: true,
            liveSegments: applyLiveEvent(p.liveSegments, { ...ev, toolKey: key, toolLabel: label }) };
        });
      } else if (ev.kind === "permission") {
        const id = String(pick(ev.p, "id", "requestID", "requestId") || Date.now());
        const resources = asArray(ev.p.resources || []).map((r) => String(r.path || r.name || r)).join(", ");
        const label = [pick(ev.p, "permission", "title", "action", "message"), resources]
          .filter(Boolean).join(" — ") || JSON.stringify(ev.p).slice(0, 240);
        pendingRef.current[pane.idx].perms.note(id, "added");
        updatePane(pane.idx, (p) => ({ ...p, perms: { ...p.perms,
          [id]: { id, label: String(label), sessionId: ev.sid } } }));
      } else if (ev.kind === "permission-done") {
        const id = String(pick(ev.p, "requestID", "id") || "");
        pendingRef.current[pane.idx].perms.note(id, "removed");
        updatePane(pane.idx, (p) => { const perms = { ...p.perms }; delete perms[id]; return { ...p, perms }; });
      } else if (ev.kind === "form") {
        const form = ev.p.form || ev.p;
        const id = String(pick(form, "id") || Date.now());
        pendingRef.current[pane.idx].forms.note(id, "added");
        updatePane(pane.idx, (p) => ({ ...p, running: true, forms: { ...p.forms,
          [id]: { id, sessionId: ev.sid, title: form.title || "", fields: asArray(form.fields || []) } } }));
      } else if (ev.kind === "form-done") {
        const id = String(pick(ev.p, "id") || "");
        pendingRef.current[pane.idx].forms.note(id, "removed");
        updatePane(pane.idx, (p) => { const forms = { ...p.forms }; delete forms[id]; return { ...p, forms }; });
      } else if (ev.kind === "started") {
        updatePane(pane.idx, (p) => ({ ...p, running: true }));
      } else if (ev.kind === "done") {
        updatePane(pane.idx, (p) => ({ ...p, running: false, liveSegments: [] }));
        if (/failed/.test(ev.type)) {
          const err = ev.p.error;
          const msg = (err && typeof err === "object" ? (err.message || err.type) : err) || pick(ev.p, "message") || ev.type;
          toast(t("failed") + ": " + msg, "error");
        }
        if (pane.sessionId) loadHistory(pane, false);
        loadSessions(true);
      } else if (ev.kind === "sessions") loadSessions(true);
    };
    let openedOnce = false;
    const connect = () => {
      setConn("wait");
      // EventSource cannot set Authorization; serve accepts
      // auth_token query (http_server auth) for this channel.
      const pw = sessionStorage.getItem("cxu-web.password");
      const url = "/api/event" + (pw ? "?auth_token=" + encodeURIComponent(pw) : "");
      try { es = new EventSource(url); } catch (e) { setConn("off"); toast(t("error") + ": " + errText(e), "error"); return; }
      es.onopen = () => {
        setConn("on");
        if (openedOnce) {
          // No replay on the wire: resync after a drop so
          // missed execution/permission/form events heal.
          loadSessions(true);
          for (const pane of panesRef.current) {
            if (!pane.sessionId) continue;
            loadHistory(pane, false);
            // Same guarded resync as select/boot; silent here
            // (next reconnect retries, select path toasts).
            loadPending(pane.idx, pane.sessionId);
          }
        }
        openedOnce = true;
      };
      es.onmessage = (e) => handle(e.data);
      for (const name of ["session.text.started", "session.text.delta", "session.text.ended",
        "session.reasoning.started", "session.reasoning.delta", "session.reasoning.ended",
        "session.tool.called", "session.tool.progress", "session.tool.success", "session.tool.failed",
        "session.message.content.updated", "session.execution.succeeded", "session.execution.failed",
        "session.execution.interrupted", "permission.asked", "session.created", "session.updated"])
        es.addEventListener(name, (e) => handle(e.data));
      es.onerror = () => {
        // 401 (password set/changed) closes the source for
        // good; always schedule a fresh connect so a saved
        // password heals the stream without a page reload.
        setConn("off");
        if (!closed) { try { es.close(); } catch {} clearTimeout(retry); retry = setTimeout(connect, 3000); }
      };
    };
    connect();
    return () => { closed = true; clearTimeout(retry); if (es) es.close(); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const boot = useCallback(async (soft) => {
    try {
      const inf = unwrap(await api("/api/info")) || {};
      setInfo(inf);
    } catch (e) { if (!soft) toast(t("error") + ": " + errText(e), "error"); }
    try {
      const list = normModels(await api("/api/model"));
      setModels(list);
      let def = null;
      try { const d = unwrap(await api("/api/model/default")); def = d && (pick(d, "id", "modelID") || pick(d.model || {}, "id")); } catch {}
      const chosen = list.find((m) => m.id === def) || list[0];
      if (chosen) setModelSel(chosen.providerID + "\u0000" + chosen.id);
    } catch (e) { toast(t("error") + ": " + errText(e), "error"); }
    try {
      const list = asArray(await api("/api/agent"), ["agents"])
        // Value must be the agent id (build/plan), not the
        // display name (Build/Plan); hidden/subagent agents
        // are not user-selectable.
        .filter((a) => typeof a === "string" || (!a.hidden && a.mode !== "subagent"))
        .map((a) => (typeof a === "string" ? { name: a, id: a }
          : { name: String(pick(a, "name", "id") || ""), id: String(pick(a, "id", "name") || ""),
              desc: pick(a, "description", "desc") || "" }))
        .filter((a) => a.id);
      setAgents(list);
      if (list[0]) setAgentSel(list[0].id);
    } catch (e) { toast(t("error") + ": " + errText(e), "error"); }
    const list = await loadSessions();
    if (list && !panesRef.current[0].sessionId) {
      const first = list.find((s) => !s.archived);
      if (first) await selectSession(panesRef.current[0], first.id);
    } else if (panesRef.current[0].sessionId) {
      // Re-boot with a session already shown (password just
      // saved): its pending cards were never fetched under
      // the old credentials, so resync them now.
      await loadPending(0, panesRef.current[0].sessionId, { toastOnError: true });
    }
    if (split && list) {
      const other = list.find((s) => !s.archived && s.id !== panesRef.current[0].sessionId);
      if (other && !panesRef.current[1].sessionId) await selectSession(panesRef.current[1], other.id);
      else if (panesRef.current[1].sessionId)
        await loadPending(1, panesRef.current[1].sessionId, { toastOnError: true });
    }
  }, [t, toast, loadSessions, selectSession, loadPending, split]);

  useEffect(() => { applyTheme(theme); document.documentElement.lang = lang === "zh" ? "zh-CN" : "en"; boot(false); /* once */ // eslint-disable-next-line
  }, []);

  const onRename = async (s) => {
    const title = prompt(t("rename"), s.title || "");
    if (title == null || !title.trim()) return;
    try { await api("/api/session/" + encodeURIComponent(s.id), { method: "PATCH", body: JSON.stringify({ title: title.trim() }) }); await loadSessions(true); }
    catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };
  const onArchive = async (s) => {
    try { await api("/api/session/" + encodeURIComponent(s.id), { method: "PATCH", body: JSON.stringify({ archived: !s.archived }) }); await loadSessions(true); }
    catch (e) { toast(t("error") + ": " + errText(e), "error"); }
  };

  const wsClass = "workspace" + (rightOpen ? "" : " no-right");
  return (
    <div className={"app" + (leftOpen || mobileLeft ? " left-open" : "")}>
      <TopBar t={t} lang={lang} setLang={setLang} theme={theme} themes={THEMES} setTheme={setTheme}
        conn={conn} version={info && pick(info, "version")} split={split} setSplit={setSplit}
        rightOpen={rightOpen} setRight={setRight}
        onLeft={() => { if (innerWidth <= 820) setMobileLeft((v) => !v); else { setLeftOpen((v) => { store.set("leftDrawerOpen", !v); return !v; }); } }}
        onNew={onNew}
        onSettings={() => { setTab("settings"); setRight(true); }} />
      <div className={wsClass}>
        <HistorySidebar t={t} sessions={sessions} activeId={panes[0].sessionId} error={sessError}
          onNew={onNew} onRefresh={() => loadSessions()}
          onSelect={(id) => { selectSession(panesRef.current[0], id); setMobileLeft(false); setLeftOpen(false); store.set("leftDrawerOpen", false); }}
          onRename={onRename} onArchive={onArchive} />
        <main className={"panes" + (split ? " split" : "")}>
          {panes.slice(0, split ? 2 : 1).map((pane) => (
            <ChatPane key={pane.idx} t={t} pane={pane} sessions={sessions} models={models} agents={agents}
              modelSel={modelSel} setModelSel={switchModel} agentSel={agentSel} setAgentSel={switchAgent}
              toast={toast}
              onSelectSession={selectSession}
              onLoadOlder={(p) => loadHistory(p, true)}
              onSend={onSend} onInterrupt={onInterrupt} onCompact={onCompact} onPermReply={onPermReply} onFormReply={onFormReply}
              onImage={(images, i) => setLightbox({ images, start: i })}
              updatePane={(fn) => updatePane(pane.idx, fn)} />
          ))}
        </main>
        {rightOpen && (
          <RightWorkspacePanel t={t} tab={tab} setTab={setTab} onClose={() => setRight(false)}
            theme={theme} themes={THEMES} setTheme={setTheme} lang={lang} setLang={setLang}
            split={split} setSplit={setSplit} rightOpen={rightOpen} setRight={setRight}
            info={info} toast={toast} onPassword={() => boot(true)} />
        )}
      </div>
      <div className="scrim" onClick={() => { setMobileLeft(false); setLeftOpen(false); store.set("leftDrawerOpen", false); }} />
      <div className="toasts" aria-live="polite">
        {toasts.map((x) => <div key={x.id} className={"toast " + x.kind}>{x.msg}</div>)}
      </div>
      {lightbox && <Lightbox t={t} images={lightbox.images} start={lightbox.start} onClose={() => setLightbox(null)} />}
    </div>
  );
}
