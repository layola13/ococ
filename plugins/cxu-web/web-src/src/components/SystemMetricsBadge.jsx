import React, { useEffect, useRef, useState } from "react";
import { api } from "../lib/api.js";
import { formatBytes, formatPercent, formatUptime, progressColor, fpsColor } from "../lib/hostmetrics.js";

// Mirrors cxu SystemMetricsTopBarBadge (user 2026-12-29):
// pulsing dot, CPU / GPU? / APP cpu+memory+FPS / RAM / Disk
// chips, hover panel with host, application, CPU, memory and
// disk detail. Metrics poll 1Hz while visible+focused (cxu
// polls 15s; the ococ backend caches sampling at 1Hz), FPS is
// a 1s requestAnimationFrame window sampled every 2s, cxu
// caliber. Null readings render as an em dash.
export default function SystemMetricsBadge({ lang }) {
  const [metrics, setMetrics] = useState(null);
  const [fps, setFps] = useState(0);
  const [open, setOpen] = useState(false);
  const closeTimer = useRef(0);

  useEffect(() => {
    let active = true;
    let interval = 0;
    const fetchMetrics = async () => {
      try {
        const data = await api("/cxu-web/api/system/metrics");
        if (active && data) setMetrics(data);
      } catch { /* ignore transient errors */ }
    };
    const start = () => {
      window.clearInterval(interval);
      if (document.visibilityState !== "visible" || !document.hasFocus()) return;
      void fetchMetrics();
      interval = window.setInterval(fetchMetrics, 1000);
    };
    const stop = () => window.clearInterval(interval);
    const onVis = () => (document.visibilityState === "visible" ? start() : stop());
    start();
    window.addEventListener("focus", start);
    window.addEventListener("blur", stop);
    document.addEventListener("visibilitychange", onVis);
    return () => {
      active = false;
      stop();
      window.removeEventListener("focus", start);
      window.removeEventListener("blur", stop);
      document.removeEventListener("visibilitychange", onVis);
    };
  }, []);

  useEffect(() => {
    let active = true;
    let raf = 0;
    let timer = 0;
    const sample = () => {
      if (!active) return;
      if (document.visibilityState !== "visible" || !document.hasFocus()) {
        timer = window.setTimeout(sample, 2000);
        return;
      }
      let frames = 0;
      const started = performance.now();
      const measure = (now) => {
        if (!active || document.visibilityState !== "visible" || !document.hasFocus()) {
          timer = window.setTimeout(sample, 2000);
          return;
        }
        frames += 1;
        const elapsed = now - started;
        if (elapsed >= 1000) {
          const measured = Math.round((frames * 1000) / elapsed);
          setFps((cur) => (Math.abs(cur - measured) >= 2 || measured === 0 ? measured : cur));
          timer = window.setTimeout(sample, 1000);
          return;
        }
        raf = window.requestAnimationFrame(measure);
      };
      raf = window.requestAnimationFrame(measure);
    };
    sample();
    return () => {
      active = false;
      window.cancelAnimationFrame(raf);
      window.clearTimeout(timer);
    };
  }, []);

  if (!metrics) return null;
  const zh = lang === "zh";
  const scheduleClose = () => {
    window.clearTimeout(closeTimer.current);
    closeTimer.current = window.setTimeout(() => setOpen(false), 260);
  };
  const bar = (percent) => (
    <div className="hm-bar"><div className={"hm-fill " + progressColor(percent)}
      style={{ width: `${Math.min(100, Math.max(0, percent ?? 0))}%` }} /></div>
  );
  const row = (label, value, percent, detail) => (
    <div className="hm-sec">
      <div className="hm-row"><span className="hm-label">{label}</span>
        <span className={"hm-value " + progressColor(percent)}>{value}</span></div>
      {bar(percent)}
      {detail && <div className="hm-detail">{detail}</div>}
    </div>
  );
  return (
    <div className="hm-wrap" data-testid="system-metrics-badge"
      onMouseEnter={() => { window.clearTimeout(closeTimer.current); setOpen(true); }}
      onMouseLeave={scheduleClose}>
      <span className="hm-dot" />
      <span className={"chip hm-chip " + progressColor(metrics.cpu.usagePercent)}>
        CPU {formatPercent(metrics.cpu.usagePercent)}</span>
      <span className="chip hm-chip" data-testid="render-mode-badge">GPU?</span>
      <span className={"chip hm-chip " + progressColor(metrics.application.cpuUsagePercent)}>
        APP {formatPercent(metrics.application.cpuUsagePercent)} · {formatBytes(metrics.application.memoryBytes)} · {fps} FPS</span>
      <span className={"chip hm-chip " + progressColor(metrics.memory.usagePercent)}>
        RAM {formatPercent(metrics.memory.usagePercent)}</span>
      <span className={"chip hm-chip " + progressColor(metrics.disk.usagePercent)}>
        Disk {formatPercent(metrics.disk.usagePercent)}</span>
      {open && (
        <div className="hm-panel" data-testid="system-metrics-panel">
          <div className="hm-row">
            <span className="hm-host">{metrics.host.hostname || "Host"}</span>
            <span className="hm-detail">{formatUptime(metrics.host.uptimeSec)}</span>
          </div>
          <div className="hm-detail">{metrics.host.platform} ({metrics.host.arch})</div>
          <div className="hm-divider" />
          {row(zh ? "程序占用" : "Application",
            `${formatPercent(metrics.application.cpuUsagePercent)} CPU`,
            metrics.application.cpuUsagePercent,
            `${zh ? "内存" : "Memory"} ${formatBytes(metrics.application.memoryBytes)} · ${metrics.application.processCount} ${zh ? "个进程" : "process"}`)}
          <div className="hm-row">
            <span className="hm-detail">{zh ? "浏览器渲染帧率" : "Browser render FPS"}</span>
            <span className={"chip hm-chip " + fpsColor(fps)}>{fps} FPS</span>
          </div>
          <div className="hm-row">
            <span className="hm-detail">{zh ? "渲染模式" : "Render mode"}</span>
            <span className="hm-detail">{zh ? "浏览器模式 / 待读取" : "Browser mode / unread"}</span>
          </div>
          <div className="hm-divider" />
          {row(zh ? "CPU 处理器" : "CPU", formatPercent(metrics.cpu.usagePercent),
            metrics.cpu.usagePercent,
            `${metrics.cpu.cores ?? "—"} ${zh ? "核心" : "cores"} · ${(metrics.cpu.model || "—").slice(0, 24)}` +
            (metrics.cpu.loadAvg ? ` · Load: ${metrics.cpu.loadAvg.join(" / ")}` : ""))}
          {row(zh ? "RAM 内存占用" : "RAM", formatPercent(metrics.memory.usagePercent),
            metrics.memory.usagePercent,
            `${zh ? "已用" : "Used"} ${formatBytes(metrics.memory.usedBytes)} / ${formatBytes(metrics.memory.totalBytes)} · ${zh ? "可用" : "Free"} ${formatBytes(metrics.memory.freeBytes)}`)}
          {metrics.memory.swapTotalBytes > 0 && (
            <div className="hm-detail">Swap {formatBytes(metrics.memory.swapUsedBytes)} / {formatBytes(metrics.memory.swapTotalBytes)} ({formatPercent(metrics.memory.swapUsagePercent)})</div>
          )}
          {row(`${zh ? "Disk 磁盘使用" : "Disk"} (${metrics.disk.mountPoint})`,
            formatPercent(metrics.disk.usagePercent), metrics.disk.usagePercent,
            `${zh ? "已用" : "Used"} ${formatBytes(metrics.disk.usedBytes)} / ${formatBytes(metrics.disk.totalBytes)} · ${zh ? "剩余" : "Free"} ${formatBytes(metrics.disk.freeBytes)}`)}
        </div>
      )}
    </div>
  );
}
