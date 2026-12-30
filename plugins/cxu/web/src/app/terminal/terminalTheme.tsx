import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from "react";
import { alpha, darken, getContrastRatio, lighten, useTheme, type Palette } from "@mui/material/styles";
import type { ITheme } from "xterm";
import { STORAGE_PREFIX } from "../../storageNamespace";

type TerminalMode = "cli" | "web";
const storageKey = `${STORAGE_PREFIX}terminal.themeMode`;
const cliTheme = {
  background: "#101418", foreground: "#e7edf2", cursor: "#4cc38a", cursorAccent: "#101418",
  brightBlack: "#5b6570", selectionBackground: "rgba(76, 195, 138, 0.3)"
} satisfies ITheme;

export function terminalColorScheme(background: string): "light" | "dark" {
  return getContrastRatio(background, "#ffffff") > getContrastRatio(background, "#000000") ? "dark" : "light";
}

/** xterm corrects explicit ANSI/RGB foregrounds against the rendered cell background. */
export function terminalTextContrast(mode: TerminalMode, backend?: string): number {
  return mode === "web" || backend === "kiro" ? 4.5 : 1;
}

export function terminalTheme(mode: TerminalMode, palette: Palette): ITheme & typeof cliTheme {
  if (mode === "cli") return cliTheme;
  const background = palette.background.default;
  const dark = terminalColorScheme(background) === "dark";
  const shade = dark ? lighten : darken;
  const readable = (color: string, minimum = 3) => {
    for (const amount of [0, 0.2, 0.4, 0.6, 0.8, 1]) {
      const adjusted = amount ? shade(color, amount) : color;
      if (getContrastRatio(adjusted, background) >= minimum) return adjusted;
    }
    return dark ? "#ffffff" : "#000000";
  };
  const foreground = readable(palette.text.primary, 4.5);
  const cursor = readable(palette.primary.main);
  const accent = (color: string) => readable(shade(color, 0.2));
  return {
    background, foreground, cursor, cursorAccent: background, selectionBackground: alpha(cursor, 0.3),
    black: dark ? "#17191d" : foreground, brightBlack: readable(palette.text.secondary),
    red: readable(palette.error.main), brightRed: accent(palette.error.main),
    green: readable(palette.success.main), brightGreen: accent(palette.success.main),
    yellow: readable(palette.warning.main), brightYellow: accent(palette.warning.main),
    blue: cursor, brightBlue: accent(palette.primary.main),
    magenta: readable(palette.secondary.main), brightMagenta: accent(palette.secondary.main),
    cyan: readable(palette.info.main), brightCyan: accent(palette.info.main),
    white: foreground, brightWhite: dark ? "#ffffff" : foreground
  };
}

function loadMode(): TerminalMode {
  try { return window.localStorage.getItem(storageKey) === "web" ? "web" : "cli"; }
  catch { return "cli"; }
}

const TerminalThemeContext = createContext<{ mode: TerminalMode; setMode: (mode: TerminalMode) => void; colors: ITheme & typeof cliTheme }>({
  mode: "cli", setMode: () => {}, colors: cliTheme
});

export function TerminalThemeProvider({ children }: { children: ReactNode }) {
  const { palette } = useTheme();
  const [mode, setMode] = useState(loadMode);
  useEffect(() => {
    const sync = (event: StorageEvent) => {
      if (event.key === storageKey || event.key === null) setMode(loadMode());
    };
    window.addEventListener("storage", sync);
    return () => window.removeEventListener("storage", sync);
  }, []);
  const value = useMemo(() => ({
    mode, colors: terminalTheme(mode, palette),
    setMode(next: TerminalMode) {
      setMode(next);
      try { window.localStorage.setItem(storageKey, next); } catch {}
    }
  }), [mode, palette]);
  return <TerminalThemeContext.Provider value={value}>{children}</TerminalThemeContext.Provider>;
}

export const useTerminalTheme = () => useContext(TerminalThemeContext);
