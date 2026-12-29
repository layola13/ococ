// Theme palettes mirror cxu web apps/web/src/theme
// (theme-config.ts plugin list + core/palette.ts values).
// Only themes whose surfaces this front-end can render are
// offered; background-media/Pet/Three themes stay removed
// with the rest of the backend-unimplemented surfaces.
export const THEMES = [
  { id: "official-light", name: "Official Light", dark: false, primary: "#1877F2", bg: "#F4F6F8", paper: "#FFFFFF", panel: "#FFFFFF", text: "#1C252E", muted: "#637381", divider: "#919EAB" },
  { id: "codex", name: "Codex", dark: false, primary: "#339CFF", bg: "#FFFFFF", paper: "#FFFFFF", panel: "#F1F5F9", text: "#1A1C1F", muted: "#62676D", divider: "#B8BEC5" },
  { id: "codex-light", name: "Codex Light", dark: false, primary: "#339CFF", bg: "#FFFFFF", paper: "#FFFFFF", panel: "#F5F5F5", text: "#1A1C1F", muted: "#62676D", divider: "#D8D8D8" },
  { id: "codex-dark", name: "Codex Dark", dark: true, primary: "#339CFF", bg: "#181818", paper: "#202020", panel: "#242424", text: "#FFFFFF", muted: "#A6A6A6", divider: "#3A3A3A" },
  { id: "official-black", name: "Official Black", dark: true, primary: "#61F3F3", bg: "#070A0E", paper: "#10161D", panel: "#0D1218", text: "#F9FAFB", muted: "#A8B3BF", divider: "#2A3644" },
  { id: "violet-night", name: "Violet Night", dark: true, primary: "#8B5CF6", bg: "#121215", paper: "#1A1A20", panel: "#22222A", text: "#F2F2F7", muted: "#B9B9CD", divider: "#4A4A58" },
  { id: "midnight-cyan", name: "Midnight Cyan", dark: true, primary: "#38BDF8", bg: "#161B22", paper: "#1C212A", panel: "#252B36", text: "#DCE5F1", muted: "#A8B2C2", divider: "#3D4654" },
  { id: "neon-terminal", name: "Neon Terminal", dark: true, primary: "#FF0080", bg: "#030305", paper: "#0A0A10", panel: "#141420", text: "#FFFFFF", muted: "#B8B8CE", divider: "#3C1A4D" },
  { id: "clean-dawn", name: "Clean Dawn", dark: false, primary: "#2563EB", bg: "#FFFFFF", paper: "#FFFFFF", panel: "#F8FAFC", text: "#212529", muted: "#495057", divider: "#DEE2E6" },
  { id: "claude-warm", name: "Claude Warm", dark: false, primary: "#C15F3C", bg: "#F7F6F2", paper: "#FEFDFB", panel: "#F0EEE9", text: "#2F2925", muted: "#756B63", divider: "#9A8E84" },
  { id: "chatgpt", name: "ChatGPT", dark: false, primary: "#10a37f", bg: "#ffffff", paper: "#ffffff", panel: "#f7f7f8", text: "#0d0d0d", muted: "#6e6f80", divider: "#e3e3e3" },
  { id: "sakura-pink", name: "Sakura Pink", dark: false, primary: "#d46b7a", bg: "#fbf2f4", paper: "#ffffff", panel: "#faf0f2", text: "#3d2b2d", muted: "#756B63", divider: "#c1c9bf" },
];
export function themeById(id) {
  if (id === "dark") id = "codex-dark";
  if (id === "light") id = "codex-light";
  return THEMES.find((t) => t.id === id) || THEMES[3];
}
export function applyTheme(id) {
  const t = themeById(id);
  const r = document.documentElement;
  r.dataset.theme = t.id;
  r.dataset.colorScheme = t.id;
  const vars = { "--bg": t.bg, "--paper": t.paper, "--panel": t.panel, "--text": t.text,
    "--muted": t.muted, "--divider": t.divider, "--primary": t.primary,
    "--user": t.dark ? "rgba(255,255,255,.06)" : "rgba(0,0,0,.05)",
    "--code": t.dark ? "rgba(0,0,0,.35)" : "rgba(0,0,0,.04)" };
  for (const [k, v] of Object.entries(vars)) r.style.setProperty(k, v);
  return t;
}
