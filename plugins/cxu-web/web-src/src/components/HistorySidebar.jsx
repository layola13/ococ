import React, { useState } from "react";
import { fmtTime } from "../lib/api.js";

// Mirrors cxu history/HistorySidebar.tsx retained surface:
// new chat, search history, thread rows with rename/archive.
// Backend/date/view-mode filters have no ococ counterpart and
// stay removed.
export default function HistorySidebar({ t, sessions, activeId, error, onNew, onRefresh, onSelect, onRename, onArchive }) {
  const [q, setQ] = useState("");
  const [showArch, setShowArch] = useState(false);
  const items = sessions.filter((s) => (showArch || !s.archived)
    && (!q || (s.title || "").toLowerCase().includes(q.toLowerCase()) || s.id.toLowerCase().includes(q.toLowerCase())));
  return (
    <aside className="left">
      <div className="left-head">
        <div className="row">
          <button className="primary" style={{ flex: 1 }} onClick={onNew} aria-label={t("newChat")}>＋ {t("newChat")}</button>
          <button title={t("refresh")} aria-label={t("refresh")} onClick={onRefresh}>↻</button>
        </div>
        <input type="search" placeholder={t("searchHistory")} aria-label={t("searchHistory")}
          value={q} onChange={(e) => setQ(e.target.value)} />
        <label className="hint">
          <input type="checkbox" checked={showArch} onChange={(e) => setShowArch(e.target.checked)} /> {t("showArchived")}
        </label>
      </div>
      <div className="session-list">
        {error ? (
          <div className="errbox"><span className="err">{error}</span>
            <button onClick={onRefresh}>{t("retry")}</button></div>
        ) : !items.length ? (
          <div className="empty">{sessions.length || q ? t("emptySearch") : t("emptyHistory")}</div>
        ) : items.map((s) => (
          <div key={s.id} role="button" tabIndex={0}
            className={"sess" + (activeId === s.id ? " active" : "")}
            onClick={() => onSelect(s.id)}
            onKeyDown={(e) => { if (e.key === "Enter") onSelect(s.id); }}>
            <span className="t" title={s.title || s.id}>{s.title || t("untitled")}</span>
            {s.archived && <span className="arch">{t("archived")}</span>}
            <span className="when">{fmtTime(s.updated)}</span>
            <span className="acts">
              <button title={t("rename")} aria-label={t("rename")}
                onClick={(e) => { e.stopPropagation(); onRename(s); }}>✎</button>
              <button title={s.archived ? t("unarchive") : t("archive")}
                aria-label={s.archived ? t("unarchive") : t("archive")}
                onClick={(e) => { e.stopPropagation(); onArchive(s); }}>{s.archived ? "↩" : "▣"}</button>
            </span>
          </div>
        ))}
      </div>
    </aside>
  );
}
