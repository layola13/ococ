// Monaco extras for cxu-web code surfaces: Monarch tokenizers for the
// common languages Monaco 0.55 does not bundle (toml, diff, makefile,
// cmake, haskell, erlang) and an editor theme that follows the cxu-web
// appearance instead of Monaco's default light "vs" theme.
//
// Imported only from modules that already import monaco-editor, so the
// lazy Monaco chunk keeps owning this code.
import { useEffect } from "react";
import { useTheme } from "@mui/material/styles";
import * as monaco from "monaco-editor";
import { EXTRA_MONACO_LANGUAGES } from "./monacoLanguage";


let registered = false;

export function registerExtraMonacoLanguages() {
  if (registered) return;
  registered = true;
  const known = new Set(monaco.languages.getLanguages().map((language) => language.id));
  for (const [id, monarch] of Object.entries(EXTRA_MONACO_LANGUAGES)) {
    if (known.has(id)) continue;
    monaco.languages.register({ id });
    monaco.languages.setMonarchTokensProvider(id, monarch);
  }
}

export const CXU_MONACO_THEME = "cxu-editor";

/**
 * Editor theme following the cxu-web appearance: vs-dark base in dark
 * mode, vs base in light mode, with editor surface colors taken from
 * the active MUI palette so custom theme plugins recolor the editor
 * too. Returns the theme name to pass to <Editor theme={...} />.
 */
export function useMonacoEditorTheme(): string {
  const { palette } = useTheme();
  const dark = palette.mode === "dark";
  const background = palette.background.paper;
  const foreground = palette.text.primary;
  useEffect(() => {
    registerExtraMonacoLanguages();
    monaco.editor.defineTheme(CXU_MONACO_THEME, {
      base: dark ? "vs-dark" : "vs",
      inherit: true,
      rules: [],
      colors: {
        "editor.background": background,
        "editor.foreground": foreground,
        "editorLineNumber.foreground": palette.text.secondary,
        "editorLineNumber.activeForeground": foreground,
        "editor.lineHighlightBackground": dark ? "#ffffff14" : "#0000000d",
        "editorCursor.foreground": palette.primary.main,
        "editor.selectionBackground": dark ? "#264f78" : "#add6ff",
        "editorWidget.background": background,
        "editorWidget.foreground": foreground
      }
    });
    monaco.editor.setTheme(CXU_MONACO_THEME);
  }, [dark, background, foreground, palette.text.secondary, palette.primary.main]);
  return CXU_MONACO_THEME;
}
