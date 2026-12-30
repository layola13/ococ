// Monaco 0.55 needs a web worker for editor features (tokenization, folding,
// bracket matching, diff). In a bundled SPA there is no CDN loader, so we must
// publish the worker as its own asset and point MonacoEnvironment at it.
// Without this, Monaco dispatches a native ErrorEvent ("isTrusted: true") that
// the global StartupErrorBoundary surfaces as UI-RUNTIME-*, and the editor can
// render only a sliver because its layout never settles.
type WorkerLabel = "json" | "css" | "html" | "typescript" | "javascript" | string;

declare global {
  interface Window {
    MonacoEnvironment?: {
      getWorker(_workerId: string, label: WorkerLabel): Worker;
    };
  }
}

const editorWorkerUrl = "/assets/editor.worker.js";
const languageWorkerUrls: Record<string, string> = {
  typescript: "/assets/ts.worker.js",
  javascript: "/assets/ts.worker.js",
  css: "/assets/css.worker.js",
  scss: "/assets/css.worker.js",
  less: "/assets/css.worker.js",
  html: "/assets/html.worker.js",
  handlebars: "/assets/html.worker.js",
  razor: "/assets/html.worker.js",
  json: "/assets/json.worker.js"
};

if (typeof window !== "undefined" && !window.MonacoEnvironment) {
  window.MonacoEnvironment = {
    // Monaco bundles language services into dedicated workers. A TS model asks
    // for getDocumentHighlights, CSS for getColors, etc.; the generic editor
    // worker has none of those handlers and throws "Missing requestHandler or
    // method" (surfaced as UI-RUNTIME-*). Route each label to its real worker,
    // falling back to the editor worker for tokenization/diff-only labels.
    getWorker(_workerId: string, label: WorkerLabel) {
      return new Worker(languageWorkerUrls[label] ?? editorWorkerUrl, { type: "module" });
    }
  };
}

export {};
