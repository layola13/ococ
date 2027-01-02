import Editor, { loader, type EditorProps } from "@monaco-editor/react";
import * as monaco from "monaco-editor";
import "./monacoSetup";
import { registerExtraMonacoLanguages, useMonacoEditorTheme } from "./monacoSupport";

loader.config({ monaco });
registerExtraMonacoLanguages();

export function MonacoEditor(props: EditorProps) {
  const theme = useMonacoEditorTheme();
  return <Editor theme={theme} {...props} />;
}
