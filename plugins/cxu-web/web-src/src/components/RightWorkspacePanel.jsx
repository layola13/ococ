import React, { useEffect, useState } from "react";
import { api, asArray, errText, pick, unwrap } from "../lib/api.js";
import { diffLines } from "../lib/markdown.js";
import { normRelay } from "../lib/normalize.js";

// Mirrors cxu RightWorkspacePanel retained tabs: relay
// (read-only), Git review (read-only), workspace explorer,
// settings. Write surfaces whose backend is unimplemented
// stay removed, no placeholder buttons.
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

export default function RightWorkspacePanel(props) {
  const { t, tab, setTab, onClose } = props;
  const tabs = [["relay", t("relay")], ["git", "Git"], ["explorer", t("explorer")], ["settings", t("settings")]];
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
          : <SettingsTab {...props} />}
      </section>
    </aside>
  );
}
