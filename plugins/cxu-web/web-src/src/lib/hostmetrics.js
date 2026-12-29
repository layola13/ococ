// Host metrics formatting, mirroring cxu
// SystemMetricsTopBarBadge helpers. Null readings (platform
// has no sampler) render as an em dash, never invented.
export function formatBytes(bytes) {
  if (bytes == null) return "—";
  if (!bytes || bytes <= 0) return "0 B";
  const units = ["B", "KB", "MB", "GB", "TB"];
  const i = Math.min(4, Math.floor(Math.log(bytes) / Math.log(1024)));
  return `${(bytes / Math.pow(1024, i)).toFixed(1)} ${units[i]}`;
}
export function formatPercent(value) {
  return value == null ? "—" : `${Math.round(value)}%`;
}
export function formatUptime(seconds) {
  if (seconds == null) return "—";
  if (!seconds || seconds <= 0) return "0s";
  const days = Math.floor(seconds / 86400);
  const hours = Math.floor((seconds % 86400) / 3600);
  const mins = Math.floor((seconds % 3600) / 60);
  if (days > 0) return `${days}天 ${hours}小时`;
  if (hours > 0) return `${hours}小时 ${mins}分`;
  return `${mins}分钟`;
}
// cxu getProgressColor thresholds.
export function progressColor(percent) {
  if (percent == null) return "";
  if (percent >= 85) return "bad";
  if (percent >= 65) return "warn";
  return "ok";
}
export function fpsColor(fps) {
  return fps >= 50 ? "ok" : fps >= 30 ? "warn" : "bad";
}
