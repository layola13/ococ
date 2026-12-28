import React, { useEffect, useState } from "react";
import { api, asArray, errText, pick, unwrap } from "../lib/api.js";
import { diffLines } from "../lib/markdown.js";
import { normRelay } from "../lib/normalize.js";
import { createTerm, feedTerm, termLines, styleCss, keyToPty, parsePtyFrame, ptyConnectUrl, clampSize, estimateSize } from "../lib/terminal.js";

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
          info && pick(info, "directory", "cwd") ? t("directory") + " " + pick(info, "directory", "cwd") : ""]
          .filter(Boolean).join(" · ") || "—"}</div></div>
      {cfg.error ? <ErrBox t={t} error={cfg.error} retry={cfg.refresh} />
        : cfg.data ? <div className="card"><h4>{t("config")}</h4><Raw data={cfg.data} /></div>
        : <div className="empty">{t("loading")}</div>}
    </TabShell>
  );
}


// Terminal tab: real PTY over the ococ serve contract (same
// flow as web/assets/app.js): POST /api/pty {size}, POST
// /api/pty/:id/connect-token (x-opencode-ticket: 1), WS
// /api/pty/:id/connect?ticket=&cursor=, PUT resize, DELETE.
// The session lives in a module holder so switching right-
// panel tabs does not kill the shell; output keeps buffering.
const termHolder = { id: null, ws: null, term: null, status: "idle", error: null,
  cursor: 0, size: null, intentional: false, listeners: new Set(), raf: 0 };
function termNotify() {
  if (termHolder.raf) return;
  const fire = () => { termHolder.raf = 0; termHolder.listeners.forEach((fn) => fn()); };
  termHolder.raf = typeof requestAnimationFrame === "function" ? requestAnimationFrame(fire) : setTimeout(fire, 16);
}
async function termStart(t, size) {
  const h = termHolder;
  if (h.status === "starting" || h.status === "connected") return;
  h.status = "starting"; h.error = null; h.intentional = false; h.term = createTerm(); termNotify();
  try {
    const created = unwrap(await api("/api/pty", { method: "POST", body: JSON.stringify({ size }) }));
    const id = created && created.id;
    if (!id) throw new Error(t("termNoId"));
    const token = unwrap(await api(`/api/pty/${encodeURIComponent(id)}/connect-token`,
      { method: "POST", headers: { "x-opencode-ticket": "1" }, body: "{}" }));
    if (!token || !token.ticket) throw new Error(t("termNoId"));
    const ws = new WebSocket(ptyConnectUrl(location, id, token.ticket, 0));
    ws.binaryType = "arraybuffer";
    h.id = id; h.ws = ws; h.size = size; h.cursor = 0;
    ws.onopen = () => { h.status = "connected"; termNotify(); };
    ws.onmessage = (msg) => {
      const frame = parsePtyFrame(msg.data);
      if (frame.kind === "meta") { if (frame.cursor != null) h.cursor = frame.cursor; return; }
      feedTerm(h.term, frame.text); termNotify();
    };
    ws.onerror = () => { if (h.status !== "closed") { h.error = t("termClosed"); } termNotify(); };
    ws.onclose = () => {
      if (h.ws === ws) { h.ws = null; h.id = null; }
      h.status = "closed"; termNotify();
    };
  } catch (e) {
    h.status = "error"; h.error = errText(e); h.id = null; h.ws = null; termNotify();
  }
}
function termStop() {
  const h = termHolder;
  h.intentional = true;
  const { id, ws } = h;
  h.id = null; h.ws = null; h.status = "idle"; h.error = null;
  try { ws && ws.close(); } catch { /* already closed */ }
  if (id) api(`/api/pty/${encodeURIComponent(id)}`, { method: "DELETE" }).catch(() => {});
  termNotify();
}
function measureTerm(el) {
  if (!el) return clampSize(80, 24);
  let charPx = 7.23, linePx = 17.4;
  try {
    const cs = getComputedStyle(el);
    const canvas = measureTerm.canvas || (measureTerm.canvas = document.createElement("canvas"));
    const ctx = canvas.getContext("2d");
    ctx.font = cs.font;
    charPx = ctx.measureText("M").width || charPx;
    linePx = parseFloat(cs.lineHeight) || linePx;
  } catch { /* fallback metrics */ }
  return estimateSize(el.clientWidth - 24, el.clientHeight - 20, charPx, linePx);
}
function TerminalTab({ t }) {
  const [, setTick] = useState(0);
  const preRef = React.useRef(null);
  const stickRef = React.useRef(true);
  const h = termHolder;
  useEffect(() => {
    const fn = () => setTick((n) => n + 1);
    h.listeners.add(fn);
    return () => h.listeners.delete(fn);
  }, [h]);
  useEffect(() => {
    const el = preRef.current;
    if (el && stickRef.current) el.scrollTop = el.scrollHeight;
  });
  useEffect(() => {
    const el = preRef.current;
    if (!el || typeof ResizeObserver !== "function") return undefined;
    let timer = 0;
    const ro = new ResizeObserver(() => {
      clearTimeout(timer);
      timer = setTimeout(() => {
        if (!h.id || h.status !== "connected") return;
        const size = measureTerm(el);
        if (h.size && size.cols === h.size.cols && size.rows === h.size.rows) return;
        h.size = size;
        api(`/api/pty/${encodeURIComponent(h.id)}`,
          { method: "PUT", body: JSON.stringify({ size }) }).catch(() => {});
      }, 180);
    });
    ro.observe(el);
    return () => { clearTimeout(timer); ro.disconnect(); };
  }, [h]);
  const start = async () => { await termStart(t, measureTerm(preRef.current)); preRef.current && preRef.current.focus(); };
  const live = h.status === "connected" || h.status === "starting";
  const statusText = h.status === "starting" ? t("termStarting")
    : h.status === "connected" ? t("termConnected")
    : h.status === "closed" ? t("termClosed")
    : h.status === "error" ? t("termFailed") : "";
  const lines = h.term ? termLines(h.term) : [];
  return (
    <TabShell t={t} title={t("terminal")}>
      <div className="term-bar">
        {live
          ? <button onClick={termStop}>{t("closeTerminal")}</button>
          : <button className="primary" onClick={start}>{t("newTerminal")}</button>}
        {statusText && <span className={"pill " + (h.status === "connected" ? "ok" : h.status === "starting" ? "warn" : "bad")}>{statusText}</span>}
        {h.size && live && <span className="pill">{h.size.cols}×{h.size.rows}</span>}
        <span className="hint">{t("termHint")}</span>
      </div>
      {h.error && <div className="errbox"><span className="err">{h.error}</span>
        {!live && <button onClick={start}>{t("retry")}</button>}</div>}
      {!h.term && h.status === "idle"
        ? <div className="empty">{t("termEmpty")}</div>
        : <pre ref={preRef} className="term" tabIndex={0} aria-label={t("terminal")}
            onScroll={(e) => { const el = e.currentTarget; stickRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 40; }}
            onClick={() => preRef.current && preRef.current.focus()}
            onPaste={(e) => {
              const text = e.clipboardData && e.clipboardData.getData("text");
              if (text && h.ws && h.ws.readyState === WebSocket.OPEN) { e.preventDefault(); h.ws.send(text); }
            }}
            onKeyDown={(e) => {
              if (!h.ws || h.ws.readyState !== WebSocket.OPEN) return;
              const data = keyToPty(e);
              if (data !== null) { e.preventDefault(); h.ws.send(data); }
            }}>{lines.map((spans, li) => (
              <span key={li}>{spans.map((s, si) => <span key={si} style={styleCss(s.style)}>{s.text}</span>)}{"\n"}</span>
            ))}</pre>}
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
