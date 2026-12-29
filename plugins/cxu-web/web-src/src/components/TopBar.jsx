import React from "react";
import SystemMetricsBadge from "./SystemMetricsBadge.jsx";

// Mirrors cxu shell/WorkbenchTopBar.tsx: dense AppBar,
// title button, fast chip, New Chat, right-workspace toggle,
// theme quick switcher, language select, status chip.
// Backend-unimplemented cxu controls (immersive, Discord,
// session stats, CLI switcher) stay removed; system
// metrics badge restored 2026-12-29 (backend landed).
export default function TopBar({ t, lang, setLang, theme, themes, setTheme, conn, version,
  split, setSplit, rightOpen, setRight, onLeft, onNew, onSettings }) {
  return (
    <header className="topbar" data-testid="primary-app-bar">
      <button className="icon-btn" title={t("sessions")} aria-label={t("sessions")} onClick={onLeft}>☰</button>
      <div className="logo">OPEN<span className="fast">FAST</span><span className="badge">cxu-web</span></div>
      <span className="chip warn" data-testid="topbar-fast-badge" title="fast">⚡ {lang === "zh" ? "快速" : "Fast"}</span>
      <button onClick={onNew} aria-label={t("newChat")}>＋ {t("newChat")}</button>
      <div className="conn">
        <span className={"dot" + (conn === "on" ? " on" : conn === "wait" ? " wait" : "")} />
        <span className="conn-text">{conn === "on" ? t("connected") : conn === "wait" ? t("connecting") : t("disconnected")}</span>
        {version && <span className="ver">v{version}</span>}
      </div>
      <SystemMetricsBadge lang={lang} />
      <div className="spacer" />
      <button className={split ? "on" : ""} onClick={() => setSplit(!split)}>{t("split")}</button>
      <button className={"icon-btn" + (rightOpen ? " on" : "")}
        title={rightOpen ? t("hideWorkspace") : t("openWorkspace")}
        aria-label={rightOpen ? t("hideWorkspace") : t("openWorkspace")}
        onClick={() => setRight(!rightOpen)}>▦</button>
      <select className="lang-sel" aria-label={t("theme")} title={t("theme")} value={theme}
        onChange={(e) => setTheme(e.target.value)}>
        {themes.map((th) => <option key={th.id} value={th.id}>{th.name}</option>)}
      </select>
      <select className="lang-sel" aria-label={t("language")} value={lang} onChange={(e) => setLang(e.target.value)}>
        <option value="zh">简体中文</option>
        <option value="en">English</option>
      </select>
      <span className="chip" data-testid="topbar-conversation-status">{conn === "on" ? t("connected") : t("connecting")}</span>
      <button className="icon-btn" title={t("settings")} aria-label={t("settings")} onClick={onSettings}>⚙</button>
    </header>
  );
}
