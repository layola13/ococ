// Theme palettes mirror cxu web apps/web/src/theme
// (theme-config.ts plugin list + core/palette.ts values).
// Only themes whose surfaces this front-end can render are
// offered; background-media/Pet/Three themes stay removed
// with the rest of the backend-unimplemented surfaces.
// `divider` is palette.dividerBase: create-theme.ts renders
// it as alpha(dividerBase, dark ? 0.14 : 0.24), never solid.
export const THEMES = [
  { id: "official-light", name: "Official Light", dark: false, primary: "#1877F2", bg: "#F4F6F8", paper: "#FFFFFF", panel: "#FFFFFF", text: "#1C252E", muted: "#637381", divider: "#919EAB" },
  { id: "codex", name: "Codex", dark: false, primary: "#339CFF", bg: "#FFFFFF", paper: "#FFFFFF", panel: "#F1F5F9", text: "#1A1C1F", muted: "#62676D", divider: "#B8BEC5" },
  { id: "codex-light", name: "Codex Light", dark: false, primary: "#339CFF", bg: "#FFFFFF", paper: "#FFFFFF", panel: "#F5F5F5", text: "#1A1C1F", muted: "#62676D", divider: "#D8D8D8" },
  { id: "codex-dark", name: "Codex Dark", dark: true, primary: "#339CFF", bg: "#181818", paper: "#202020", panel: "#242424", text: "#FFFFFF", muted: "#A6A6A6", divider: "#3A3A3A" },
  { id: "official-black", name: "Official Black", dark: true, primary: "#61F3F3", bg: "#070A0E", paper: "#10161D", panel: "#0D1218", text: "#F9FAFB", muted: "#A8B3BF", divider: "#FFFFFF", onPrimary: "#06202A" },
  { id: "violet-night", name: "Violet Night", dark: true, primary: "#8B5CF6", bg: "#121215", paper: "#1A1A20", panel: "#22222A", text: "#F2F2F7", muted: "#B9B9CD", divider: "#4A4A58" },
  { id: "midnight-cyan", name: "Midnight Cyan", dark: true, primary: "#38BDF8", bg: "#161B22", paper: "#1C212A", panel: "#252B36", text: "#DCE5F1", muted: "#A8B2C2", divider: "#3D4654", onPrimary: "#082F49" },
  { id: "neon-terminal", name: "Neon Terminal", dark: true, primary: "#FF0080", bg: "#030305", paper: "#0A0A10", panel: "#141420", text: "#FFFFFF", muted: "#B8B8CE", divider: "#3C1A4D" },
  { id: "clean-dawn", name: "Clean Dawn", dark: false, primary: "#2563EB", bg: "#FFFFFF", paper: "#FFFFFF", panel: "#F8FAFC", text: "#212529", muted: "#495057", divider: "#DEE2E6" },
  { id: "claude-warm", name: "Claude Warm", dark: false, primary: "#C15F3C", bg: "#F7F6F2", paper: "#FEFDFB", panel: "#F0EEE9", text: "#2F2925", muted: "#756B63", divider: "#9A8E84" },
  { id: "chatgpt", name: "ChatGPT", dark: false, primary: "#10a37f", bg: "#ffffff", paper: "#ffffff", panel: "#f7f7f8", text: "#0d0d0d", muted: "#6e6f80", divider: "#e3e3e3" },
  { id: "sakura-pink", name: "Sakura Pink", dark: false, primary: "#d46b7a", bg: "#fbf2f4", paper: "#ffffff", panel: "#faf0f2", text: "#3d2b2d", muted: "#414942", divider: "#c1c9bf" },
  { id: "atmospheric-codex", name: "Atmospheric Codex", dark: false, primary: "#00361a", bg: "#f8faf5", paper: "#ffffff", panel: "#f3f4ef", text: "#191c19", muted: "#414942", divider: "#c1c9bf" },
  { id: "cursor-minimal", name: "Cursor Minimal", dark: false, primary: "#C58A2A", bg: "#F3F2EE", paper: "#FAFAF8", panel: "#F7F6F2", text: "#1E1D1A", muted: "#817B73", divider: "#B8B3AB" },
  { id: "developer-leaf", name: "Developer Leaf", dark: true, primary: "#d97736", bg: "#12100e", paper: "#1a1715", panel: "#24201c", text: "#e4e4e4", muted: "#9ca3af", divider: "#4b5563" },
  { id: "dream-rose", name: "Dream Rose", dark: false, primary: "#D84F7A", bg: "#FFF7F8", paper: "#FFFFFF", panel: "#FFFDFD", text: "#2F2028", muted: "#7B5F68", divider: "#D9A4B4" },
  { id: "studio-black-gold", name: "Studio Black Gold", dark: true, primary: "#D6A85D", bg: "#080706", paper: "#15110D", panel: "#1B1510", text: "#FFF7E8", muted: "#C8B89C", divider: "#F1D29A", onPrimary: "#15110D" },
  { id: "glass-blue", name: "Glass Blue", dark: false, primary: "#0284C7", bg: "#EEF8FF", paper: "#FFFFFF", panel: "#F8FCFF", text: "#102033", muted: "#52677D", divider: "#93C5FD" },
  { id: "dollar-green", name: "Dollar Green", dark: false, primary: "#35704A", bg: "#E9EEE5", paper: "#FAFBF6", panel: "#F2F4EC", text: "#22301F", muted: "#5F6F60", divider: "#BCC8B4" },
];
export function themeById(id) {
  if (id === "dark") id = "codex-dark";
  if (id === "light") id = "codex-light";
  return THEMES.find((t) => t.id === id) || THEMES[3];
}
// MUI alpha() equivalent for hex colors.
export function alpha(hex, a) {
  const raw = String(hex).replace("#", "");
  const n = raw.length === 3 ? raw.split("").map((c) => c + c).join("") : raw;
  const r = parseInt(n.slice(0, 2), 16), g = parseInt(n.slice(2, 4), 16), b = parseInt(n.slice(4, 6), 16);
  return `rgba(${r},${g},${b},${a})`;
}
function mix(hex, target, amount) {
  const p = (h) => [0, 2, 4].map((i) => parseInt(h.replace("#", "").slice(i, i + 2), 16));
  const f = p(hex), t = p(target);
  return "#" + f.map((c, i) => Math.round(c + (t[i] - c) * amount).toString(16).padStart(2, "0")).join("");
}
export function applyTheme(id) {
  const t = themeById(id);
  const r = document.documentElement;
  r.dataset.theme = t.id;
  r.dataset.colorScheme = t.id;
  const vars = { "--bg": t.bg, "--paper": t.paper, "--panel": t.panel, "--text": t.text,
    "--muted": t.muted, "--primary": t.primary,
    // create-theme.ts: divider = alpha(dividerBase, dark .14 / light .24)
    "--divider": alpha(t.divider, t.dark ? 0.14 : 0.24),
    "--divider-solid": t.divider,
    "--input-border": alpha(t.divider, 0.16),
    // visual-tuning STANDARD_SURFACE_TUNING: panel .82 / workspace .72
    "--paper-a82": alpha(t.paper, 0.82), "--paper-a72": alpha(t.paper, 0.72),
    "--paper-a96": alpha(t.paper, 0.96), "--panel-a40": alpha(t.panel, 0.4),
    "--panel-a85": alpha(t.panel, 0.85),
    "--primary-dark": mix(t.primary, "#000000", 0.28),
    "--primary-a12": alpha(t.primary, 0.12),
    "--primary-a24": alpha(t.primary, t.dark ? 0.24 : 0.11),
    "--primary-border": alpha(t.primary, t.dark ? 0.46 : 0.28),
    "--selected": alpha(t.primary, t.dark ? 0.18 : 0.08),
    "--selected-hover": alpha(t.primary, t.dark ? 0.24 : 0.14),
    "--hover": t.dark ? "rgba(255,255,255,.08)" : "rgba(0,0,0,.04)",
    "--on-primary": t.onPrimary || "#FFFFFF",
    "--assistant-bg": alpha(t.paper, t.dark ? 0.18 : 0.58),
    "--drawer-bg": alpha(t.bg, t.dark ? 0.46 : 0.36),
    "--scroll-thumb": alpha(t.dark ? "#FFFFFF" : "#637381", 0.16),
    "--scroll-thumb-hover": alpha(t.dark ? "#FFFFFF" : "#637381", 0.28),
    "--bg-glow": t.dark ? "rgba(97,243,243,.05)" : "rgba(0,54,26,.03)",
    "--shadow-card": t.dark
      ? "0 0 2px 0 rgba(0,0,0,.4),0 12px 24px -4px rgba(0,0,0,.24)"
      : "0 0 2px 0 rgba(145,158,171,.2),0 12px 24px -4px rgba(145,158,171,.12)",
    "--user": t.dark ? "rgba(255,255,255,.06)" : "rgba(0,0,0,.05)",
    "--code": t.dark ? "rgba(0,0,0,.35)" : "rgba(0,0,0,.04)" };
  for (const [k, v] of Object.entries(vars)) r.style.setProperty(k, v);
  return t;
}
