// Monaco TypeScript/JavaScript language worker. Loaded by monacoSetup.ts for
// the `typescript` and `javascript` labels. Without a dedicated worker, Monaco
// sends TS language-service requests (e.g. getDocumentHighlights) to the generic
// editor.worker.js, which has no handler and throws UI-RUNTIME-* errors.
import "monaco-editor/esm/vs/language/typescript/ts.worker.js";
