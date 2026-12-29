import React, { useEffect, useState } from "react";
import { api, asArray, errText, pick, unwrap, uploadTermFile } from "../lib/api.js";
import { diffLines } from "../lib/markdown.js";
import { normRelay } from "../lib/normalize.js";
import { termLines, styleCss, keyToPty, keyReleaseToPty, parsePtyFrame, ptyConnectUrl, clampSize, estimateSize, createTermTabs, addTermTab, findTermTab, activeTermTab, isTabLive, setTabSession, failTermTab, restartTermTab, tabFrame, planTermReconnect, planTermRetry, markTabConnected, selectTermTab, closeTermTab, termTabTitle, resizeTerm, takeTermReplies, takeTermClipboard, writeClipboardTexts, setTermCellSize, setTermWindowGeometry, expireSyncOutput, syncDeadline, termPresentation, presentedScrollTop, setPresentedScrollTop, pasteText, focusEvent, mouseTracking, createMouseGate, alternateScrollActive, createAlternateScrollGate, termPasteFiles, termDropFiles, uploadTermFiles } from "../lib/terminal.js";

// Mirrors cxu RightWorkspacePanel retained tabs: relay
// (read-only), Git review (read-only), workspace explorer,
// terminal (PTY, backend /api/pty implemented), settings.
// Write surfaces whose backend is unimplemented stay
// removed, no placeholder buttons.
const Raw = ({ data }) => (
  <details className="raw"><summary>JSON</summary>
    <pre>{JSON.stringify(data, null, 2).slice(0, 20000)}</pre></details>
);
const Pill = ({ st }) => {
  if (st == null || st === "") return null;
  const s = String(st);
  const cls = /ok|active|online|ready|success|healthy|enabled|on$/i.test(s) ? "ok"
    : /error|fail|down|offline|disabled/i.test(s) ? "bad" : "warn";
  return <span className={"pill " + cls}>{s}</span>;
};
function useTabData(path, deps) {
  const [state, setState] = useState({ data: null, error: null, loading: true });
  const [nonce, setNonce] = useState(0);
  useEffect(() => {
    let live = true;
    setState((s) => ({ ...s, loading: true, error: null }));
    api(path).then((data) => { if (live) setState({ data, error: null, loading: false }); })
      .catch((e) => { if (live) setState({ data: null, error: errText(e), loading: false }); });
    return () => { live = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [path, nonce, ...(deps || [])]);
  return { ...state, refresh: () => setNonce((n) => n + 1) };
}
function TabShell({ t, title, refresh, children }) {
  return (<>
    <div className="tab-head"><h3>{title}</h3><span className="spacer" />
      {refresh && <button onClick={refresh}>↻ {t("refresh")}</button>}</div>
    {children}
  </>);
}
const ErrBox = ({ t, error, retry }) => (
  <div className="errbox"><span className="err">{error}</span><button onClick={retry}>{t("retry")}</button></div>
);

function RelayTab({ t }) {
  const { data, error, loading, refresh } = useTabData("/cxu-web/api/relay");
  const [q, setQ] = useState("");
  if (loading && !data) return <TabShell t={t} title={t("relay")} refresh={refresh}><div className="empty">{t("loading")}</div></TabShell>;
  if (error) return <TabShell t={t} title={t("relay")} refresh={refresh}><ErrBox t={t} error={error} retry={refresh} /></TabShell>;
  const relays = normRelay(data);
  const needle = q.toLowerCase();
  let shown = 0;
  const cards = relays.map((r, ri) => {
    const groups = r.groups.filter((g) => !needle || (r.name + " " + g.name + " " + g.models.join(" ")).toLowerCase().includes(needle));
    shown += groups.length;
    if (!groups.length && needle) return null;
    return (
      <div key={ri} className="card">
        <h4>{r.name}{r.active && <span className="pill ok">{t("active")}</span>}<Pill st={r.status} /></h4>
        {r.baseUrl && <div className="kv">{r.baseUrl}</div>}
        {groups.map((g, gi) => (
          <div key={gi} className="card" style={{ background: "var(--paper)" }}>
            <h4>{g.name}{g.active && <span className="pill ok">{t("active")}</span>}<Pill st={g.status} />
              {g.protocol && <span className="pill">{g.protocol}</span>}
              <span className={"pill " + (g.hasKey ? "ok" : "warn")}>{g.hasKey ? t("keySet") : t("noKey")}</span></h4>
            {g.baseUrl && <div className="kv">{g.baseUrl}</div>}
            {g.useModel && <div className="kv">{t("model")}: {g.useModel}</div>}
            {g.models.length
              ? <div className="model-chips">{g.models.map((m) => <span key={m}>{m}</span>)}</div>
              : <div className="hint">{t("models")}: 0</div>}
          </div>
        ))}
      </div>
    );
  });
  return (
    <TabShell t={t} title={t("relay")} refresh={refresh}>
      <input type="search" placeholder={t("searchRelay")} value={q} onChange={(e) => setQ(e.target.value)} />
      {shown ? cards : <div className="empty">{relays.length ? t("noMatch") : t("noRelay")}</div>}
      <Raw data={data} />
    </TabShell>
  );
}

function Diff({ text }) {
  return <pre className="diff">{diffLines(text).map((l, i) => <span key={i} className={l.cls}>{l.text}</span>)}</pre>;
}
function GitTab({ t }) {
  const { data, error, loading, refresh } = useTabData("/cxu-web/api/git/status");
  if (loading && !data) return <TabShell t={t} title="Git" refresh={refresh}><div className="empty">{t("loading")}</div></TabShell>;
  if (error) return <TabShell t={t} title="Git" refresh={refresh}><ErrBox t={t} error={error} retry={refresh} /></TabShell>;
  const g = unwrap(data) || {};
  const files = asArray(g.files || g.changes || g.entries || [], ["files"]);
  const branch = pick(g, "branch", "head", "ref") || "";
  const diff = pick(g, "diff", "patch") || "";
  const statusText = typeof g.status === "string" ? g.status : "";
  return (
    <TabShell t={t} title="Git" refresh={refresh}>
      {!branch && !files.length && !diff && !statusText
        ? <div className="empty">{t("noGit")}</div>
        : <>
          <div className="card">
            <h4>{t("branch")}: {branch || "—"}
              {g.ahead != null && <span className="pill">↑{g.ahead}</span>}
              {g.behind != null && <span className="pill">↓{g.behind}</span>}</h4>
            <div className="kv">{files.length ? files.length + " " + t("changed") : t("gitClean")}</div>
            {g.cwd && <div className="kv">{g.cwd}</div>}
          </div>
          {statusText && <div className="card"><pre className="fileview">{statusText}</pre></div>}
          {files.length > 0 && (
            <div className="card">{files.map((f, i) => {
              const p = typeof f === "string" ? f : String(pick(f, "path", "file", "name") || "");
              const st = typeof f === "string" ? "" : String(pick(f, "status", "state", "change") || "");
              return <div key={i} className="frow"><span className="st">{st}</span><span className="path" title={p}>{p}</span></div>;
            })}</div>
          )}
          {files.filter((f) => f && typeof f === "object" && (f.diff || f.patch)).map((f, i) => (
            <div key={i} className="card"><h4>{pick(f, "path", "file", "name") || ""}</h4><Diff text={f.diff || f.patch} /></div>
          ))}
          {diff && <div className="card"><h4>diff</h4><Diff text={diff} /></div>}
          {typeof g.diffStat === "string" && g.diffStat && <div className="card"><pre className="fileview">{g.diffStat}</pre></div>}
          {typeof g.log === "string" && g.log && <div className="card"><pre className="fileview">{g.log}</pre></div>}
        </>}
      <Raw data={data} />
    </TabShell>
  );
}

function ExplorerTab({ t, toast }) {
  const [dir, setDir] = useState("");
  const [view, setView] = useState(null);
  const { data, error, loading, refresh } = useTabData("/api/fs/list" + (dir ? "?path=" + encodeURIComponent(dir) : ""), [dir]);
  const entries = data ? asArray(data, ["entries", "files"]).map((x) => (typeof x === "string"
    ? { name: x, path: x, dir: false }
    : { name: String(pick(x, "name") || pick(x, "path") || ""), path: String(pick(x, "path") || pick(x, "name") || ""),
        dir: !!(x.isDirectory || x.directory || /dir|folder/i.test(String(pick(x, "type", "kind") || ""))) }))
    .filter((x) => x.name).sort((a, b) => (b.dir - a.dir) || a.name.localeCompare(b.name)) : [];
  const up = () => { const parts = dir.split("/").filter(Boolean); parts.pop(); setDir(parts.join("/")); };
  const openFile = async (path) => {
    setView({ path, text: t("loading") });
    try {
      const d = await api("/api/fs/read/" + path.split("/").map(encodeURIComponent).join("/"));
      const text = typeof d === "string" ? d : String(pick(unwrap(d) || {}, "content", "text", "data") ?? JSON.stringify(d, null, 2));
      setView({ path, text: text.slice(0, 200000) });
    } catch (e) { setView({ path, text: "", error: errText(e) }); }
  };
  return (
    <TabShell t={t} title={t("explorer")} refresh={refresh}>
      <div className="crumbs"><button onClick={up}>↑ {t("up")}</button><span>/{dir}</span></div>
      {loading && !data ? <div className="empty">{t("loading")}</div>
        : error ? <ErrBox t={t} error={error} retry={refresh} />
        : <div className="card">
            {entries.length ? entries.map((en) => (
              <button key={en.path} className="frow" onClick={() => (en.dir ? setDir(en.path.replace(/\/$/, "")) : openFile(en.path))}>
                <span className="kind">{en.dir ? "▸ dir" : "· file"}</span>
                <span className="path" title={en.path}>{en.name}</span>
              </button>
            )) : <div className="empty">{t("emptyDir")}</div>}
          </div>}
      {view && (
        <div className="card"><h4>{view.path}</h4>
          {view.error ? <div className="err">{view.error}</div> : <pre className="fileview">{view.text}</pre>}
        </div>
      )}
    </TabShell>
  );
}

function SettingsTab({ t, theme, themes, setTheme, lang, setLang, split, setSplit, rightOpen, setRight, info, toast, onPassword }) {
  const [pw, setPw] = useState(() => sessionStorage.getItem("cxu-web.password") || "");
  const cfg = useTabData("/api/config");
  const Switch = ({ label, on, onChange }) => (
    <div className="set-row"><label>{label}</label>
      <button className="switch" role="switch" aria-checked={!!on} onClick={() => onChange(!on)} /></div>
  );
  return (
    <TabShell t={t} title={t("settings")} refresh={cfg.refresh}>
      <div className="card">
        <div className="set-row"><label>{t("theme")}</label>
          <select value={theme} onChange={(e) => setTheme(e.target.value)}>
            {themes.map((th) => <option key={th.id} value={th.id}>{th.name}</option>)}
          </select></div>
        <div className="set-row"><label>{t("language")}</label>
          <select value={lang} onChange={(e) => setLang(e.target.value)}>
            <option value="zh">简体中文</option><option value="en">English</option>
          </select></div>
        <Switch label={t("splitview")} on={split} onChange={setSplit} />
        <Switch label={t("rightPanel")} on={rightOpen} onChange={setRight} />
      </div>
      <div className="card">
        <h4>{t("password")}</h4><div className="hint">{t("passwordHint")}</div>
        <input type="password" autoComplete="current-password" value={pw} onChange={(e) => setPw(e.target.value)} />
        <div className="crow">
          <button className="primary" onClick={() => { sessionStorage.setItem("cxu-web.password", pw); toast(t("settingsSaved") + " · " + t("onlyLocal"), "ok"); onPassword(); }}>{t("save")}</button>
          <button onClick={() => { sessionStorage.removeItem("cxu-web.password"); setPw(""); toast(t("clear"), "ok"); }}>{t("clear")}</button>
        </div>
      </div>
      <div className="card"><h4>{t("serverInfo")}</h4>
        <div className="kv">{[info && info.version ? "version " + info.version : "",
          info && (pick(info, "directory", "cwd") || (Array.isArray(info.urls) && info.urls[0]))
            ? t("directory") + " " + (pick(info, "directory", "cwd") || info.urls[0]) : ""]
          .filter(Boolean).join(" · ") || "—"}</div></div>
      {cfg.error ? <ErrBox t={t} error={cfg.error} retry={cfg.refresh} />
        : cfg.data ? <div className="card"><h4>{t("config")}</h4><Raw data={cfg.data} /></div>
        : <div className="empty">{t("loading")}</div>}
    </TabShell>
  );
}


// Terminal tab: real PTY sessions over the ococ serve
// contract (same flow as web/assets/app.js): POST /api/pty
// {size}, POST /api/pty/:id/connect-token
// (x-opencode-ticket: 1), WS /api/pty/:id/connect?ticket=
// &cursor=, PUT resize, DELETE. Multiple independent tabs:
// the pure state machine (lib/terminal.js) owns per-tab
// buffer/status/cursor; this holder owns sockets, reconnect
// timers and generations keyed by tab key. Switching
// right-panel tabs or terminal tabs kills nothing; background
// tabs keep buffering. A dropped socket auto-reconnects to
// the SAME session with the tab's byte cursor (backend
// replays only output missed while disconnected, per-tab, no
// crosstalk); only a dead session is DELETEd and recreated on
// retry, so shells never leak. Closing a tab cancels its
// timer, closes only its socket and DELETEs only its session.
const termHolder = { state: createTermTabs(), sockets: new Map(),
  timers: new Map(), syncTimers: new Map(), gens: new Map(),
  listeners: new Set(), raf: 0,
  upload: null }; // {key, busy, error} paste/drop upload status
function termNotify() {
  if (termHolder.raf) return;
  const fire = () => { termHolder.raf = 0; termHolder.listeners.forEach((fn) => fn()); };
  termHolder.raf = typeof requestAnimationFrame === "function" ? requestAnimationFrame(fire) : setTimeout(fire, 16);
}
const termGen = (key) => termHolder.gens.get(key) || 0;
function termBumpGen(key) {
  const gen = termGen(key) + 1;
  termHolder.gens.set(key, gen);
  return gen;
}
function termClearTimer(key) {
  const timer = termHolder.timers.get(key);
  if (timer) { clearTimeout(timer); termHolder.timers.delete(key); }
}
// Synchronized output (?2026): while a tab's program holds
// a frame, presentation is the BSU snapshot (lib/terminal
// termLines/termPresentation); this timer force-ends the
// hold at its deadline (expireSyncOutput) and re-renders,
// so a crashed/hung program cannot freeze the tab. Armed
// after every frame for that tab only (background tabs
// expire too, so switching to one never shows a stale
// hold); a stale firing for an earlier frame re-arms for
// the current hold instead of ending it early, and ESU /
// resize / close simply leave nothing to expire.
function termClearSyncTimer(key) {
  const timer = termHolder.syncTimers.get(key);
  if (timer) { clearTimeout(timer); termHolder.syncTimers.delete(key); }
}
function termSyncTimer(key) {
  termClearSyncTimer(key);
  const tab = findTermTab(termHolder.state, key);
  const deadline = tab ? syncDeadline(tab.term) : null;
  if (deadline == null) return;
  termHolder.syncTimers.set(key, setTimeout(() => {
    termHolder.syncTimers.delete(key);
    const tabNow = findTermTab(termHolder.state, key);
    if (tabNow && expireSyncOutput(tabNow.term)) termNotify();
    termSyncTimer(key); // a newer hold may need its own timer
  }, Math.max(0, deadline - Date.now())));
}
const termDelete = (id) => {
  if (id) api(`/api/pty/${encodeURIComponent(id)}`, { method: "DELETE" }).catch(() => {});
};
// Plan + schedule one reconnect cycle for this tab only.
// Dead/give-up parks the tab in "closed" (id kept) so manual
// retry can DELETE-or-reattach without leaking.
function termScheduleReconnect(t, key, gen, closeCode) {
  const h = termHolder;
  const plan = planTermReconnect(h.state, key, closeCode);
  if (plan.action === "reconnect") {
    termClearTimer(key);
    h.timers.set(key, setTimeout(() => {
      h.timers.delete(key);
      if (termGen(key) === gen) termAttach(t, key, gen);
    }, plan.delay));
  } else if (plan.action !== "gone") {
    const tab = findTermTab(h.state, key);
    if (tab) tab.error = t("termClosed");
  }
  termNotify();
  return plan;
}
async function termAttach(t, key, gen) {
  const h = termHolder;
  const tab = findTermTab(h.state, key);
  if (!tab || !tab.id || termGen(key) !== gen) return;
  const id = tab.id;
  const size = tab.size;
  let token;
  try {
    token = unwrap(await api(`/api/pty/${encodeURIComponent(id)}/connect-token`,
      { method: "POST", headers: { "x-opencode-ticket": "1" }, body: "{}" }));
    if (!token || !token.ticket) throw new Error(t("termNoId"));
  } catch (e) {
    if (termGen(key) !== gen || !findTermTab(h.state, key)) return;
    // 404: session vanished -> dead. Anything else (network,
    // 5xx, auth) is transient: same-session reconnect cycle.
    termScheduleReconnect(t, key, gen, e && e.status === 404 ? 4404 : 1006);
    return;
  }
  if (termGen(key) !== gen || !findTermTab(h.state, key)) return;
  const ws = new WebSocket(ptyConnectUrl(location, id, token.ticket, tab.cursor));
  ws.binaryType = "arraybuffer";
  h.sockets.set(key, ws);
  ws.onopen = () => {
    if (termGen(key) !== gen || !findTermTab(h.state, key)) {
      try { ws.close(); } catch { /* stale socket */ }
      return;
    }
    markTabConnected(h.state, key);
    // Backend pty.create ignores size (spawns 80x24); force
    // the measured size once (re)connected or grids misalign
    // until the container happens to resize.
    if (size) api(`/api/pty/${encodeURIComponent(id)}`,
      { method: "PUT", body: JSON.stringify({ size }) }).catch(() => {});
    termNotify();
  };
  ws.onmessage = (msg) => {
    if (h.sockets.get(key) !== ws) return; // stale socket, drop
    const tabNow = tabFrame(h.state, key, parsePtyFrame(msg.data));
    if (tabNow) {
      // DSR/DA/DECRQM replies go back on this tab's own
      // socket, the same channel keyboard input uses.
      const replies = takeTermReplies(tabNow.term);
      if (replies && ws.readyState === WebSocket.OPEN) ws.send(replies);
      // OSC 52 clipboard writes from this tab, in order;
      // async and failure-silent (permission/focus gated,
      // absent on insecure contexts) so it never blocks
      // rendering or input.
      const clips = takeTermClipboard(tabNow.term);
      if (clips.length) writeClipboardTexts(clips,
        typeof navigator !== "undefined" ? navigator.clipboard : null);
      termSyncTimer(key); // ?2026 hold deadline for this tab
      termNotify();
    }
  };
  ws.onerror = () => { /* onclose decides reconnect vs dead */ };
  ws.onclose = (ev) => {
    if (h.sockets.get(key) === ws) h.sockets.delete(key);
    if (termGen(key) !== gen || !findTermTab(h.state, key)) return;
    termScheduleReconnect(t, key, gen, ev && ev.code);
  };
}
async function termCreate(t, key, size, gen) {
  const h = termHolder;
  try {
    const created = unwrap(await api("/api/pty", { method: "POST", body: JSON.stringify({ size }) }));
    const id = created && created.id;
    if (!id) throw new Error(t("termNoId"));
    if (termGen(key) !== gen || !findTermTab(h.state, key)) {
      termDelete(id); // tab closed/replaced while starting: no leak
      return;
    }
    setTabSession(h.state, key, { id, cwd: created.cwd, command: created.command,
      title: created.title, size });
    termNotify();
    termAttach(t, key, gen);
  } catch (e) {
    const tab = findTermTab(h.state, key);
    if (tab && termGen(key) === gen) {
      termDelete(tab.id);
      failTermTab(h.state, key, errText(e)); // only this tab; others untouched
      termNotify();
    }
  }
}
function termNew(t, size) {
  const tab = addTermTab(termHolder.state, size);
  const gen = termBumpGen(tab.key);
  termNotify();
  termCreate(t, tab.key, size, gen);
  return tab;
}
function termRetry(t, key, size) {
  const h = termHolder;
  const plan = planTermRetry(h.state, key);
  if (plan.action === "gone" || plan.action === "live") return;
  const gen = termBumpGen(key);
  termClearTimer(key);
  termClearSyncTimer(key);
  const ws = h.sockets.get(key);
  h.sockets.delete(key);
  try { ws && ws.close(); } catch { /* already closed */ }
  if (plan.action === "reattach") {
    // Same session, buffer and cursor kept: replay fills only
    // what was missed. Adopt the measured size for the PUT.
    const tab = findTermTab(h.state, key);
    if (tab && size) { tab.size = size; resizeTerm(tab.term, size.cols, size.rows); }
    termNotify();
    termAttach(t, key, gen);
    return;
  }
  // Dead or never-created: DELETE the old session (no leak),
  // then a fresh one in the same tab slot.
  restartTermTab(h.state, key, size);
  termNotify();
  termDelete(plan.deleteId);
  termCreate(t, key, size, gen);
}
function termClose(key) {
  const h = termHolder;
  const removed = closeTermTab(h.state, key); // first: late frames drop
  if (!removed) return;
  termBumpGen(key); // pending attach/reconnect for this tab dies
  termClearTimer(key);
  termClearSyncTimer(key);
  const ws = h.sockets.get(key);
  h.sockets.delete(key);
  try { ws && ws.close(); } catch { /* already closed */ }
  termDelete(removed.id);
  termNotify();
}
// Paste/drop files: upload through the authed route, then
// insert the quoted server paths into the tab the paste
// started on (no newline). Any failure is shown in the
// terminal area and inserts nothing (no partial paths).
async function termUpload(t, key, files) {
  const h = termHolder;
  if (!files.length || (h.upload && h.upload.busy)) return;
  h.upload = { key, busy: true, error: null };
  termNotify();
  const r = await uploadTermFiles(files, uploadTermFile);
  if (r.error) {
    h.upload = { key, busy: false, error: t("termUploadFailed") + ": " + r.error };
    termNotify();
    return;
  }
  const tab = findTermTab(h.state, key);
  const ws = h.sockets.get(key);
  if (!tab || !ws || ws.readyState !== WebSocket.OPEN) {
    h.upload = { key, busy: false, error: t("termUploadFailed") + ": " + t("termClosed") };
    termNotify();
    return;
  }
  ws.send(pasteText(tab.term, r.insert));
  h.upload = null;
  termNotify();
}
function measureTermPx(el) {
  let charPx = 7.23, linePx = 17.4;
  try {
    const cs = getComputedStyle(el);
    const canvas = measureTerm.canvas || (measureTerm.canvas = document.createElement("canvas"));
    const ctx = canvas.getContext("2d");
    ctx.font = cs.font;
    charPx = ctx.measureText("M").width || charPx;
    linePx = parseFloat(cs.lineHeight) || linePx;
  } catch { /* fallback metrics */ }
  return { charPx, linePx };
}
function measureTerm(el) {
  if (!el) return clampSize(80, 24);
  const { charPx, linePx } = measureTermPx(el);
  return estimateSize(el.clientWidth - 24, el.clientHeight - 20, charPx, linePx);
}
function syncTermSize(el) {
  const tab = activeTermTab(termHolder.state);
  if (!el || !tab || !tab.id || tab.status !== "connected") return;
  const size = measureTerm(el);
  const px = measureTermPx(el);
  setTermCellSize(tab.term, px.charPx, px.linePx); // XTWINOPS 14t/16t
  // XTWINOPS 13t/13;2t/15t/14;2t: real browser geometry,
  // measured here at the existing cell-measurement point
  // (tab switch / connect / container resize; no extra
  // listener or polling, so a pure window move with no
  // resize refreshes only at the next such point). All
  // values are CSS pixels, the same unit as cellPx/14t/
  // 16t (no devicePixelRatio scaling). window.screenX/Y
  // is the outer window position; the text-area position
  // adds the terminal element's viewport rect, which
  // cannot account for browser chrome between the outer
  // window edge and the viewport, so it is approximate.
  // Geometry is window-level and every tab shares this
  // element, so feed every tab: a background tab's
  // program gets the same truthful values. Anything the
  // browser does not report stays unmeasured and the
  // corresponding report is simply not answered.
  try {
    const rect = el.getBoundingClientRect();
    const geo = {
      windowX: window.screenX, windowY: window.screenY,
      textX: window.screenX + rect.left,
      textY: window.screenY + rect.top,
      windowWidth: window.innerWidth,
      windowHeight: window.innerHeight,
      screenWidth: window.screen && window.screen.width,
      screenHeight: window.screen && window.screen.height,
    };
    for (const tb of termHolder.state.tabs)
      setTermWindowGeometry(tb.term, geo);
  } catch { /* geometry stays unmeasured: reports unanswered */ }
  if (tab.size && size.cols === tab.size.cols && size.rows === tab.size.rows) return;
  tab.size = size;
  resizeTerm(tab.term, size.cols, size.rows); // breaks any ?2026 hold
  termSyncTimer(tab.key);
  api(`/api/pty/${encodeURIComponent(tab.id)}`,
    { method: "PUT", body: JSON.stringify({ size }) }).catch(() => {});
  termNotify();
}
function TerminalTab({ t }) {
  const [, setTick] = useState(0);
  const preRef = React.useRef(null);
  const stickRef = React.useRef(true);
  const altRef = React.useRef(null);
  const h = termHolder;
  const active = activeTermTab(h.state);
  const activeKey = active ? active.key : null;
  useEffect(() => {
    const fn = () => setTick((n) => n + 1);
    h.listeners.add(fn);
    return () => h.listeners.delete(fn);
  }, [h]);
  // On switch: restore that tab's scroll (or stick to bottom),
  // focus it, and resize its PTY to the current container.
  useEffect(() => {
    const el = preRef.current;
    if (!el || !activeKey || !active) return;
    // Presented frame, not the live grid: during a ?2026
    // hold the snapshot's alt/scroll are what is on screen.
    const saved = presentedScrollTop(active.term);
    stickRef.current = saved == null && !termPresentation(active.term).alt;
    altRef.current = termPresentation(active.term).alt;
    el.scrollTop = saved == null
      ? (termPresentation(active.term).alt ? 0 : el.scrollHeight) : saved;
    el.focus();
    syncTermSize(el);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeKey]);
  useEffect(() => {
    const el = preRef.current;
    if (!el || !active) return;
    const presentedAlt = termPresentation(active.term).alt;
    if (altRef.current !== presentedAlt) {
      // Alt-screen switch (presented: a ?2026 hold defers
      // this until ESU/timeout): main scroll position was
      // stashed on enter and restored on exit (terminal.js).
      altRef.current = presentedAlt;
      const saved = presentedScrollTop(active.term);
      stickRef.current = saved == null && !presentedAlt;
      el.scrollTop = saved == null ? (presentedAlt ? 0 : el.scrollHeight) : saved;
    } else if (stickRef.current && !presentedAlt) el.scrollTop = el.scrollHeight;
  });
  // A tab created from the empty state starts at the default
  // size; fit its PTY to the container once it connects.
  const activeStatus = active ? active.status : null;
  useEffect(() => { if (activeStatus === "connected") syncTermSize(preRef.current); },
    [activeKey, activeStatus]);
  useEffect(() => {
    const el = preRef.current;
    if (!el || typeof ResizeObserver !== "function") return undefined;
    let timer = 0;
    const ro = new ResizeObserver(() => {
      clearTimeout(timer);
      timer = setTimeout(() => syncTermSize(el), 180);
    });
    ro.observe(el);
    return () => { clearTimeout(timer); ro.disconnect(); };
  }, [h, activeKey]);
  const statusText = (tab) => tab.status === "starting" ? t("termStarting")
    : tab.status === "reconnecting" ? t("termReconnecting")
    : tab.status === "connected" ? t("termConnected")
    : tab.status === "closed" ? t("termClosed")
    : tab.status === "error" ? t("termFailed") : "";
  const sendActive = (data) => {
    const ws = activeKey && h.sockets.get(activeKey);
    if (ws && ws.readyState === WebSocket.OPEN) { ws.send(data); return true; }
    return false;
  };
  // Mouse reporting (DECSET 1000/1002/1003 tracking,
  // encodings 1005/1006/1015/1016): only while the
  // program enabled tracking; otherwise every handler
  // below is inert and click-to-focus, text selection,
  // paste, drop and scrolling behave exactly as before.
  // Shift held bypasses reporting entirely (xterm
  // convention: Shift+drag selects text, Shift+
  // right-click gets the browser menu); touch pointers
  // never report (scroll/selection stay native). Reports
  // ride the same PTY websocket as keyboard input, via
  // the pure gate in lib/terminal.js (motion deduped per
  // cell, per pixel under 1016, so pointermove cannot
  // flood). Cell and pixel coordinates share one origin
  // (border + padding subtracted); pixels are 1-based
  // and clamped to the grid's pixel extent, cells to
  // the grid, so captured drags outside still report
  // the edge.
  const mouseGateRef = React.useRef(null);
  if (!mouseGateRef.current) mouseGateRef.current = createMouseGate();
  const altScrollGateRef = React.useRef(null);
  if (!altScrollGateRef.current)
    altScrollGateRef.current = createAlternateScrollGate();
  const mouseHeldRef = React.useRef(new Set()); // buttons whose press reported
  const mouseTabRef = React.useRef(null);
  if (mouseTabRef.current !== activeKey) {
    mouseTabRef.current = activeKey;
    mouseGateRef.current.reset();
    altScrollGateRef.current.reset();
    mouseHeldRef.current.clear();
  }
  const mouseCell = (el, clientX, clientY) => {
    const rect = el.getBoundingClientRect();
    const cs = getComputedStyle(el);
    const { charPx, linePx } = measureTermPx(el);
    const padL = parseFloat(cs.paddingLeft) || 0;
    const padT = parseFloat(cs.paddingTop) || 0;
    const cols = active.term.cols, rows = active.term.screenRows;
    const offX = clientX - rect.left - el.clientLeft - padL;
    const offY = clientY - rect.top - el.clientTop - padT;
    return {
      x: Math.max(1, Math.min(cols, Math.floor(offX / charPx) + 1)),
      y: Math.max(1, Math.min(rows, Math.floor(offY / linePx) + 1)),
      px: Math.max(1, Math.min(Math.round(cols * charPx),
        Math.floor(offX) + 1)),
      py: Math.max(1, Math.min(Math.round(rows * linePx),
        Math.floor(offY) + 1)),
    };
  };
  const mouseReport = (el, e, type, button, extra) => {
    if (!active || !mouseTracking(active.term)) return false;
    if (e.pointerType === "touch") return false;
    // Shift bypasses new reports, but the release of a
    // press that did report always goes out (force), or
    // the program is left thinking the button is held.
    const force = !!(extra && extra.force);
    if (e.shiftKey && !force) return false;
    const out = mouseGateRef.current.report(active.term, {
      type, button, ...mouseCell(el, e.clientX, e.clientY),
      shift: !!e.shiftKey, meta: !!e.altKey, ctrl: !!e.ctrlKey,
    });
    return out ? sendActive(out) : false;
  };
  // Wheel needs a non-passive native listener so a
  // reported wheel can preventDefault (no page/terminal
  // scroll under the program); React onWheel is passive
  // at the root in some browsers. Reads the holder at
  // event time, so no stale tab/socket closure. Ctrl+
  // wheel stays browser zoom, Shift+wheel stays native
  // scroll/selection bypass (both also break any
  // alternate-scroll sub-line accumulation). Priority:
  // mouse tracking reports the wheel; only with no
  // tracking does alternate scroll (?1007, alt buffer)
  // turn it into cursor keys; otherwise untouched.
  useEffect(() => {
    const el = preRef.current;
    if (!el) return undefined;
    const onWheel = (e) => {
      const tab = activeTermTab(termHolder.state);
      if (!tab) return;
      if (e.shiftKey || e.ctrlKey) {
        altScrollGateRef.current.reset();
        return;
      }
      const ws = termHolder.sockets.get(tab.key);
      if (!ws || ws.readyState !== WebSocket.OPEN) return;
      if (!mouseTracking(tab.term)) {
        // Alternate scroll, or a plain native scroll:
        // the gate returns null (and clears its remainder)
        // whenever ?1007/alt is not in effect, leaving
        // main-buffer and ?1007-off scrolling untouched.
        // While active the gesture is consumed even when
        // the delta is still sub-line and nothing is sent
        // yet, so scrollback never moves under the program.
        if (!e.deltaY) return; // horizontal: never converted
        const active = alternateScrollActive(tab.term);
        const out = altScrollGateRef.current.report(tab.term, {
          deltaY: e.deltaY, deltaMode: e.deltaMode,
          linePx: measureTermPx(el).linePx,
        });
        if (!active) return;
        if (out) ws.send(out);
        e.preventDefault();
        return;
      }
      altScrollGateRef.current.reset(); // tracking owns the wheel
      const rect = el.getBoundingClientRect();
      const cs = getComputedStyle(el);
      const { charPx, linePx } = measureTermPx(el);
      const offX = e.clientX - rect.left - el.clientLeft
        - (parseFloat(cs.paddingLeft) || 0);
      const offY = e.clientY - rect.top - el.clientTop
        - (parseFloat(cs.paddingTop) || 0);
      const cell = {
        x: Math.max(1, Math.min(tab.term.cols,
          Math.floor(offX / charPx) + 1)),
        y: Math.max(1, Math.min(tab.term.screenRows,
          Math.floor(offY / linePx) + 1)),
        px: Math.max(1, Math.min(Math.round(tab.term.cols * charPx),
          Math.floor(offX) + 1)),
        py: Math.max(1, Math.min(
          Math.round(tab.term.screenRows * linePx),
          Math.floor(offY) + 1)),
      };
      const gate = mouseGateRef.current;
      let sent = false;
      for (const delta of [{ deltaY: e.deltaY }, { deltaX: e.deltaX }]) {
        if (!delta.deltaY && !delta.deltaX) continue;
        const out = gate.report(tab.term, { type: "wheel", button: null,
          ...cell, meta: !!e.altKey, ...delta });
        if (out) { ws.send(out); sent = true; }
      }
      if (sent) e.preventDefault();
    };
    el.addEventListener("wheel", onWheel, { passive: false });
    return () => el.removeEventListener("wheel", onWheel);
  }, [activeKey]);
  const lines = active ? termLines(active.term) : [];
  // Painted colors/cursor come from the presented frame
  // (BSU snapshot during a ?2026 hold); input paths below
  // keep reading the live term modes. Span styles resolve
  // SGR inverse against the same presented defaults and
  // reverse-video flag (XOR), never the live ones.
  const presented = active ? termPresentation(active.term) : null;
  const spanOpts = presented
    ? { fg: presented.fg, bg: presented.bg, reverseVideo: presented.reverseVideo }
    : undefined;
  return (
    <TabShell t={t} title={t("terminal")}>
      <div className="term-tabs" role="tablist" aria-label={t("termTabs")}>
        {h.state.tabs.map((tab) => {
          const title = termTabTitle(tab, t("terminal"));
          return (
            <span key={tab.key} className={"term-tab" + (tab.key === activeKey ? " active" : "")}>
              <button role="tab" aria-selected={tab.key === activeKey} className="term-tab-main"
                title={tab.cwd || tab.command || title}
                onClick={() => { selectTermTab(h.state, tab.key); termNotify(); }}>
                <span className={"term-dot " + tab.status} aria-hidden="true" />
                {title}
              </button>
              <button className="term-tab-close" title={t("closeTerminal") + " " + title}
                aria-label={t("closeTerminal") + " " + title}
                onClick={() => termClose(tab.key)}>✕</button>
            </span>
          );
        })}
        <button className="term-tab-new" title={t("newTerminal")} aria-label={t("newTerminal")}
          onClick={() => termNew(t, measureTerm(preRef.current))}>＋ {t("newTerminal")}</button>
      </div>
      {!active
        ? <div className="empty">{t("termEmpty")}</div>
        : <>
          <div className="term-bar">
            <span className={"pill " + (active.status === "connected" ? "ok" : active.status === "starting" || active.status === "reconnecting" ? "warn" : "bad")}>
              {statusText(active)}</span>
            {active.size && isTabLive(active) && <span className="pill">{active.size.cols}×{active.size.rows}</span>}
            <span className="hint">{t("termHint")}</span>
          </div>
          {active.error && <div className="errbox"><span className="err">{active.error}</span>
            {!isTabLive(active) && <button onClick={() => termRetry(t, active.key, measureTerm(preRef.current))}>{t("retry")}</button>}</div>}
          {active.status === "closed" && !active.error && <div className="errbox">
            <span className="err">{t("termClosed")}</span>
            <button onClick={() => termRetry(t, active.key, measureTerm(preRef.current))}>{t("retry")}</button></div>}
          {h.upload && h.upload.key === active.key && (h.upload.busy
            ? <div className="term-bar"><span className="pill warn">{t("termUploading")}</span></div>
            : h.upload.error && <div className="errbox"><span className="err">{h.upload.error}</span>
                <button onClick={() => { h.upload = null; termNotify(); }}>{t("close")}</button></div>)}
          <pre key={active.key} ref={preRef} className="term" tabIndex={0}
            aria-label={termTabTitle(active, t("terminal"))}
            onScroll={(e) => {
              const el = e.currentTarget;
              stickRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 40;
              setPresentedScrollTop(active.term,
                stickRef.current && !presented.alt ? null : el.scrollTop);
            }}
            onClick={() => preRef.current && preRef.current.focus()}
            onFocus={() => { const d = focusEvent(active.term, true); if (d) sendActive(d); }}
            onBlur={() => { const d = focusEvent(active.term, false); if (d) sendActive(d); }}
            onPointerDown={(e) => {
              if (e.button > 2) return;
              if (mouseReport(e.currentTarget, e, "press", e.button)) {
                mouseHeldRef.current.add(e.button);
                // Keep drag/release flowing outside the
                // element; focus explicitly since
                // preventDefault would otherwise skip it.
                try { e.currentTarget.setPointerCapture(e.pointerId); } catch { /* no capture */ }
                e.currentTarget.focus();
                e.preventDefault(); // no text selection / autoscroll
              }
            }}
            onPointerMove={(e) => {
              // buttons bitmask: 1 left, 2 right, 4 middle.
              const held = e.buttons & 1 ? 0 : e.buttons & 4 ? 1
                : e.buttons & 2 ? 2 : null;
              // A drag whose press was bypassed (Shift) or
              // never reported stays unreported, never a
              // phantom drag or no-button motion.
              if (held !== null && !mouseHeldRef.current.has(held)) return;
              if (mouseReport(e.currentTarget, e, "motion", held)) e.preventDefault();
            }}
            onPointerUp={(e) => {
              if (e.button > 2 || !mouseHeldRef.current.has(e.button)) return;
              mouseHeldRef.current.delete(e.button);
              if (mouseReport(e.currentTarget, e, "release", e.button, { force: true })) e.preventDefault();
            }}
            onPointerCancel={(e) => {
              // Capture lost mid-drag: release every button
              // whose press reported so the program is not
              // left thinking it is still held.
              for (const b of [...mouseHeldRef.current]) {
                mouseHeldRef.current.delete(b);
                mouseReport(e.currentTarget, e, "release", b, { force: true });
              }
              mouseGateRef.current.reset();
            }}
            onContextMenu={(e) => {
              // Right-click belongs to the program while
              // tracking; Shift+right-click keeps the menu.
              if (mouseTracking(active.term) && !e.shiftKey) e.preventDefault();
            }}
            style={{ ...(presented.reverseVideo
              ? { background: presented.fg, color: presented.bg }
              : { background: presented.bg, color: presented.fg }),
              ...(mouseTracking(active.term) ? { cursor: "default" } : {}) }}
            onPaste={(e) => {
              const files = termPasteFiles(e.clipboardData);
              if (files.length) { e.preventDefault(); termUpload(t, active.key, files); return; }
              const text = e.clipboardData && e.clipboardData.getData("text");
              if (text && sendActive(pasteText(active.term, text))) e.preventDefault();
            }}
            onDragOver={(e) => { e.preventDefault(); e.currentTarget.classList.add("drag"); }}
            onDragLeave={(e) => e.currentTarget.classList.remove("drag")}
            onDrop={(e) => {
              e.preventDefault();
              e.currentTarget.classList.remove("drag");
              const files = termDropFiles(e.dataTransfer);
              if (files.length) termUpload(t, active.key, files);
            }}
            onKeyDown={(e) => {
              const data = keyToPty(e, active.term);
              if (data !== null && sendActive(data)) e.preventDefault();
            }}
            onKeyUp={(e) => {
              // Kitty flag 2 release reporting; encodes
              // nothing unless the program asked for it.
              const data = keyReleaseToPty(e, active.term);
              if (data !== null && sendActive(data)) e.preventDefault();
            }}>{lines.map((spans, li) => (
              <span key={li}>{spans.map((s, si) => <span key={si} style={s.cursor
                ? { ...styleCss(s.style, spanOpts),
                    ...(presented.cursorStyle === 3 || presented.cursorStyle === 4
                      ? { boxShadow: `inset 0 -2px 0 ${presented.cursorColor || presented.fg}` }
                      : presented.cursorStyle === 5 || presented.cursorStyle === 6
                        ? { boxShadow: `inset 2px 0 0 ${presented.cursorColor || presented.fg}` }
                        : { background: presented.cursorColor || presented.fg, color: presented.bg }) }
                : styleCss(s.style, spanOpts)}>{s.text}</span>)}{"\n"}</span>
            ))}</pre>
        </>}
    </TabShell>
  );
}

export default function RightWorkspacePanel(props) {
  const { t, tab, setTab, onClose } = props;
  const tabs = [["relay", t("relay")], ["git", "Git"], ["explorer", t("explorer")], ["terminal", t("terminal")], ["settings", t("settings")]];
  return (
    <aside className="right">
      <nav className="tabs">
        {tabs.map(([id, label]) => (
          <button key={id} className={tab === id ? "active" : ""} onClick={() => setTab(id)}>{label}</button>
        ))}
        <span className="spacer" />
        <button title={t("close")} aria-label={t("close")} onClick={onClose}>✕</button>
      </nav>
      <section className="tab-body">
        {tab === "relay" ? <RelayTab t={t} />
          : tab === "git" ? <GitTab t={t} />
          : tab === "explorer" ? <ExplorerTab t={t} toast={props.toast} />
          : tab === "terminal" ? <TerminalTab t={t} />
          : <SettingsTab {...props} />}
      </section>
    </aside>
  );
}
