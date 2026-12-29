import React, { useEffect, useRef, useState } from "react";
import { api, asArray, errText, pick } from "../lib/api.js";
import { markdown } from "../lib/markdown.js";
import { isImagePart, msgInfo, msgParts, partText, toolSummary } from "../lib/normalize.js";

// Mirrors cxu ChatPanel/ConversationView + composer/Composer
// retained surface: waterfall messages (markdown, reasoning,
// tool rows, image gallery), permission card, composer with
// model/agent selects, attachments, @file mention, send/stop.
function Message({ t, m, onImage }) {
  const info = msgInfo(m);
  const role = String(pick(info, "role") || pick(m, "role") || pick(m, "type") || "assistant");
  const label = role === "user" ? t("you") : role === "system" ? t("system") : t("assistant");
  const model = (info.model && (info.model.id || info.model.modelID)) || pick(info, "modelID", "modelId");
  const parts = msgParts(m);
  const plain = parts.filter((p) => ["text", "output_text", "input_text"].includes(String(p.type || "text"))).map(partText).filter(Boolean);
  const images = [];
  const [copied, setCopied] = useState(false);
  const body = [];
  parts.forEach((p, i) => {
    const type = String(p.type || "text");
    if (type === "text" || type === "output_text" || type === "input_text") {
      const txt = partText(p);
      if (txt) body.push(<div key={i} dangerouslySetInnerHTML={{ __html: markdown(txt) }} />);
    } else if (type === "reasoning" || type === "thinking") {
      const txt = partText(p);
      if (txt) body.push(<details key={i} className="part reasoning"><summary>{t("reasoning")}</summary><div className="pb">{txt}</div></details>);
    } else if (type === "tool" || type === "tool-invocation" || type === "tool-result" || p.tool) {
      const s = toolSummary(p, t("tool"));
      body.push(<details key={i} className="part"><summary>{s.bits}{s.cls && <span className={"st " + s.cls}> ●</span>}</summary><div className="pb">{s.detail || "—"}</div></details>);
    } else if (type === "file" || type === "image" || type === "attachment") {
      const url = pick(p, "url", "uri", "src") || "";
      const name = pick(p, "filename", "name") || t("file");
      if (isImagePart(p) && url) images.push({ src: url, cap: name });
      else body.push(<span key={i} className="filechip">▤ {name}</span>);
    } else {
      const txt = partText(p);
      if (txt) body.push(<details key={i} className="part"><summary>{type}</summary><div className="pb">{txt}</div></details>);
    }
  });
  const err = info.error || m.error;
  return (
    <article className={"msg" + (role === "user" ? " user" : "")}>
      <div className="role"><span>{label}</span>{model && <span>{model}</span>}
        <button className="copy" onClick={async () => {
          try { await navigator.clipboard.writeText(plain.join("\n\n")); setCopied(true); setTimeout(() => setCopied(false), 1400); }
          catch (e) { /* clipboard unavailable */ }
        }}>{copied ? t("copied") : t("copy")}</button>
      </div>
      <div className="body">
        {body.length || images.length ? body : <span className="hint">—</span>}
        {images.length > 0 && (
          <div className="gallery">
            {images.map((im, i) => <img key={i} src={im.src} alt={im.cap} loading="lazy" onClick={() => onImage(images, i)} />)}
          </div>
        )}
        {err && <div className="err">⚠ {typeof err === "string" ? err : (err.message || JSON.stringify(err))}</div>}
      </div>
    </article>
  );
}


// question/form card: fields from form.created; answer shape
// {answer:{field:value}} per session.form.reply.
function FormCard({ t, form, onReply }) {
  const [values, setValues] = useState({});
  const fields = form.fields && form.fields.length ? form.fields : [{ name: "answer", label: form.title || "" }];
  const set = (name, v) => setValues((old) => ({ ...old, [name]: v }));
  return (
    <div className="perm">
      <strong>❓ {form.title || t("permTitle")}</strong>
      {fields.map((f, i) => {
        const name = String(f.name || f.id || f.key || ("field" + i));
        const label = String(f.label || f.title || f.question || name);
        const options = Array.isArray(f.options) ? f.options : null;
        return (
          <div key={name} className="row">
            <label>{label}</label>
            {options ? (
              <select value={values[name] || ""} onChange={(e) => set(name, e.target.value)}>
                <option value="" />
                {options.map((o) => {
                  const v = String((o && (o.value ?? o.id)) ?? o);
                  return <option key={v} value={v}>{String((o && (o.label ?? o.title)) ?? o)}</option>;
                })}
              </select>
            ) : (
              <input value={values[name] || ""} onChange={(e) => set(name, e.target.value)} />
            )}
          </div>
        );
      })}
      <div className="row">
        <button className="primary" onClick={() => onReply(values)}>{t("send")}</button>
      </div>
    </div>
  );
}

export default function ChatPane({ t, pane, sessions, models, agents, modelSel, setModelSel, agentSel, setAgentSel,
  toast, onSelectSession, onLoadOlder, onSend, onInterrupt, onCompact, onPermReply, onFormReply, onImage, updatePane }) {
  const scrollRef = useRef(null);
  const taRef = useRef(null);
  const fileRef = useRef(null);
  const [text, setText] = useState("");
  const [sending, setSending] = useState(false);
  const [mention, setMention] = useState({ items: [], idx: 0, at: -1 });
  const mentionTimer = useRef(null);
  const sess = sessions.find((s) => s.id === pane.sessionId);
  const title = pane.sessionId ? ((sess && sess.title) || t("untitled")) : t("pickSession");

  useEffect(() => {
    const sc = scrollRef.current;
    if (sc && sc.scrollHeight - sc.scrollTop - sc.clientHeight < 260) sc.scrollTop = sc.scrollHeight;
  }, [pane.messages, pane.liveSegments, pane.running]);

  const addFiles = (files) => {
    for (const f of files) {
      if (f.size > 12 * 1024 * 1024) { toast(t("attachTooBig") + ": " + f.name, "error"); continue; }
      const r = new FileReader();
      r.onload = () => updatePane((p) => ({ ...p, attachments: [...p.attachments, { uri: String(r.result), name: f.name, mime: f.type }] }));
      r.onerror = () => toast(t("error") + ": " + f.name, "error");
      r.readAsDataURL(f);
    }
  };
  const pickMention = (i) => {
    const item = mention.items[i];
    const path = item && item.path;
    if (!path || !taRef.current) return;
    const ta = taRef.current;
    const before = text.slice(0, mention.at), after = text.slice(ta.selectionStart);
    const next = before + "@" + path + " " + after;
    setText(next);
    // Keep the fs/find workspace root with the relative path:
    // send joins them into an absolute file:// URI (mention.js).
    updatePane((p) => ({ ...p, mentioned: p.mentioned.some((m) =>
      (typeof m === "string" ? m : m.path) === path
      && (typeof m === "string" ? "" : m.directory || "") === (item.directory || ""))
      ? p.mentioned : [...p.mentioned, { path, directory: item.directory || "" }] }));
    setMention({ items: [], idx: 0, at: -1 });
    requestAnimationFrame(() => { const pos = (before + "@" + path + " ").length; ta.focus(); ta.setSelectionRange(pos, pos); });
  };
  const onInput = (e) => {
    const v = e.target.value;
    setText(v);
    const upto = v.slice(0, e.target.selectionStart);
    const m = upto.match(/(^|\s)@([^\s@]*)$/);
    if (!m) { setMention({ items: [], idx: 0, at: -1 }); return; }
    const at = upto.length - m[2].length - 1;
    clearTimeout(mentionTimer.current);
    mentionTimer.current = setTimeout(async () => {
      try {
        const data = await api("/api/fs/find?query=" + encodeURIComponent(m[2]));
        // fs/find paths are relative to location.directory
        // (original autocomplete rootDir); carry it per item.
        const directory = String((data && data.location && data.location.directory) || "");
        const items = asArray(data, ["files", "matches"])
          .map((x) => ({ path: typeof x === "string" ? x : String(pick(x, "path", "name") || ""), directory }))
          .filter((x) => x.path).slice(0, 12);
        setMention({ items, idx: 0, at });
      } catch (err) { setMention({ items: [], idx: 0, at: -1 }); toast(t("error") + ": " + errText(err), "error"); }
    }, 180);
  };
  const send = async () => {
    const value = text.trim();
    if ((!value && !pane.attachments.length) || sending) return;
    setSending(true);
    const ok = await onSend(pane, value);
    if (ok) setText("");
    setSending(false);
    if (taRef.current) taRef.current.focus();
  };
  return (
    <section className="pane">
      <div className="pane-head">
        {pane.idx > 0 && (
          <select title={t("sessionForPane")} value={pane.sessionId || ""} onChange={(e) => onSelectSession(pane, e.target.value || null)}>
            <option value="">— {t("sessionForPane")} —</option>
            {sessions.filter((s) => !s.archived).map((s) => <option key={s.id} value={s.id}>{s.title || t("untitled")}</option>)}
          </select>
        )}
        <span className="title" title={pane.sessionId || ""}>{title}</span>
        <button title={t("compact")} onClick={() => onCompact(pane)}>{t("compact").split(" ")[0]}</button>
        {pane.running && <button onClick={() => onInterrupt(pane)}>■ {t("stop")}</button>}
      </div>
      <div className="messages" ref={scrollRef}>
        <div className="messages-inner">
          {pane.hasOlder && <button className="load-older ghost" onClick={() => onLoadOlder(pane)}>↑ {t("loadOlder")}</button>}
          {!pane.sessionId ? (
            <div className="empty"><div style={{ fontSize: 30 }}>⚡</div><div>{t("pickSession")}</div></div>
          ) : !pane.messages.length && !pane.running ? (
            <div className="empty">{t("noMessages")}</div>
          ) : null}
          {pane.messages.map((m, i) => <Message key={i} t={t} m={m} onImage={onImage} />)}
          {Object.values(pane.perms || {}).map((perm) => (
            <div key={perm.id} className="perm">
              <strong>⚠ {t("permTitle")}</strong><code>{perm.label}</code>
              <div className="row">
                {["allow", "always", "deny"].map((d) => (
                  <button key={d} className={d === "allow" ? "primary" : ""} onClick={() => onPermReply(pane, perm, d)}>{t(d)}</button>
                ))}
              </div>
            </div>
          ))}

          {Object.values(pane.forms || {}).map((form) => (
            <FormCard key={form.id} t={t} form={form} onReply={(answer) => onFormReply && onFormReply(pane, form, answer)} />
          ))}
          {pane.running && (
            <article className="msg live">
              <div className="role"><span>{t("assistant")}</span><span>{t("running")}…</span></div>
              {(pane.liveSegments || []).map((seg) => seg.kind === "reasoning" ? (
                seg.text ? <details key={seg.key} className="part reasoning"><summary>{t("reasoning")}</summary><div className="pb">{seg.text}</div></details> : null
              ) : seg.kind === "tool" ? (
                <details key={seg.key} className="part"><summary>{seg.label}</summary></details>
              ) : seg.text ? (
                <div key={seg.key} className="body"><div dangerouslySetInnerHTML={{ __html: markdown(seg.text) }} /></div>
              ) : null)}
              <span className="cursor-blink" />
            </article>
          )}
        </div>
      </div>
      <div className="composer">
        <div className="composer-inner">
          <div className="chips">
            {pane.attachments.map((a, i) => (
              <span key={i} className="achip">
                {a.mime && a.mime.startsWith("image/") ? <img src={a.uri} alt="" /> : "▤"}
                <span className="name">{a.name}</span>
                <button title="✕" onClick={() => updatePane((p) => ({ ...p, attachments: p.attachments.filter((_, j) => j !== i) }))}>✕</button>
              </span>
            ))}
            {pane.mentioned.map((entry) => {
              const path = typeof entry === "string" ? entry : entry.path;
              return (
              <span key={(typeof entry === "string" ? "" : entry.directory || "") + "\0" + path} className="achip"><span className="name">@{path}</span>
                <button title="✕" onClick={() => updatePane((p) => ({ ...p, mentioned: p.mentioned.filter((x) => x !== entry) }))}>✕</button>
              </span>
              );
            })}
          </div>
          <div className="mention-wrap">
            {mention.items.length > 0 && (
              <div className="mention-list">
                {mention.items.map((item, i) => (
                  <button key={item.path} className={"mention-item" + (i === mention.idx ? " active" : "")}
                    onMouseDown={(e) => { e.preventDefault(); pickMention(i); }}>@{item.path}</button>
                ))}
              </div>
            )}
            <textarea ref={taRef} rows={2} value={text} placeholder={t("placeholder")}
              onChange={onInput}
              onKeyDown={(e) => {
                if (mention.items.length) {
                  if (e.key === "ArrowDown") { e.preventDefault(); setMention((m) => ({ ...m, idx: (m.idx + 1) % m.items.length })); return; }
                  if (e.key === "ArrowUp") { e.preventDefault(); setMention((m) => ({ ...m, idx: (m.idx - 1 + m.items.length) % m.items.length })); return; }
                  if (e.key === "Enter" || e.key === "Tab") { e.preventDefault(); pickMention(mention.idx); return; }
                  if (e.key === "Escape") { setMention({ items: [], idx: 0, at: -1 }); return; }
                }
                if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); send(); }
              }}
              onPaste={(e) => { const files = [...((e.clipboardData || {}).files || [])]; if (files.length) { e.preventDefault(); addFiles(files); } }}
              onDragOver={(e) => { e.preventDefault(); e.currentTarget.classList.add("drag"); }}
              onDragLeave={(e) => e.currentTarget.classList.remove("drag")}
              onDrop={(e) => { e.preventDefault(); e.currentTarget.classList.remove("drag"); if (e.dataTransfer) addFiles([...e.dataTransfer.files]); }} />
          </div>
          <div className="crow">
            {pane.idx === 0 && (
              <>
                <select title={t("model")} aria-label={t("model")} value={modelSel} onChange={(e) => setModelSel(e.target.value)}>
                  {models.length ? models.map((m) => (
                    <option key={m.providerID + "/" + m.id} value={m.providerID + "\u0000" + m.id}>{(m.providerID ? m.providerID + "/" : "") + m.name}</option>
                  )) : <option value="">{t("noModels")}</option>}
                </select>
                <select title={t("agent")} aria-label={t("agent")} value={agentSel} onChange={(e) => setAgentSel(e.target.value)}>
                  {agents.length ? agents.map((a) => <option key={a.id || a.name} value={a.id || a.name} title={a.desc}>{a.name}</option>)
                    : <option value="">{t("noAgents")}</option>}
                </select>
              </>
            )}
            <button title={t("file")} onClick={() => fileRef.current && fileRef.current.click()}>▤ {t("file")}</button>
            <input ref={fileRef} type="file" multiple hidden onChange={(e) => { addFiles([...e.target.files]); e.target.value = ""; }} />
            <span className="hint">{t("shortcuts")}</span>
            <span className="spacer" />
            <button className="primary" disabled={sending} onClick={send}>{t("send")}</button>
          </div>
        </div>
      </div>
    </section>
  );
}
